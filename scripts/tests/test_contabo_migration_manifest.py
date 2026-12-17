"""Synthetic-fixture tests for scripts/contabo_migration_manifest.py.

All fixtures are generated in temporary directories. No repository data,
network, credentials or live services are used.

Run: python3 -m unittest scripts/tests/test_contabo_migration_manifest.py -v
  or python3 -m pytest scripts/tests/test_contabo_migration_manifest.py -q
"""
from __future__ import annotations

import contextlib
import importlib.util
import io
import json
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

_SCRIPT = Path(__file__).resolve().parents[1] / "contabo_migration_manifest.py"
_spec = importlib.util.spec_from_file_location("contabo_migration_manifest", _SCRIPT)
cmm = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(cmm)

SQL_SENTINEL = "SYNTHETIC_SQL_BODY_MUST_NOT_LEAK_7f3a"
SECRET_SENTINEL = "SYNTHETIC_SECRET_VALUE_MUST_NOT_LEAK_91bc"

SAFE_CONFIG = """\
project_id = "synthetic"
[api]
enabled = true
[db]
major_version = 17
[realtime]
enabled = false
[storage]
enabled = true
[auth]
enabled = true
[auth.external.apple]
enabled = false
secret = "env(SYNTHETIC_APPLE_SECRET)"
[edge_runtime]
enabled = true
"""

BASE_MIGRATIONS = {
    "001_schema.sql": f"create extension if not exists pgcrypto;\n-- {SQL_SENTINEL}\n"
                      f"create table t (id int); select '{SQL_SENTINEL}';\n",
    "002_storage.sql": "insert into storage.buckets (id) values ('b');\n",
    "010_policies.sql": "create policy p on t using (auth.uid() is not null);\n",
}
BASE_FUNCTIONS = {"hello/index.ts": "export default () => new Response('ok');\n",
                  "_shared/util.ts": "export const x = 1;\n"}


def make_bundle(root: Path, migrations=None, functions=None, config=SAFE_CONFIG,
                extra=None, reverse=False) -> Path:
    migrations = BASE_MIGRATIONS if migrations is None else migrations
    functions = BASE_FUNCTIONS if functions is None else functions
    items = [(f"supabase/migrations/{k}", v) for k, v in migrations.items()]
    items += [(f"supabase/functions/{k}", v) for k, v in functions.items()]
    if config is not None:
        items.append(("supabase/config.toml", config))
    items += list((extra or {}).items())
    if reverse:
        items.reverse()
    for rel, content in items:
        p = root / rel
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(content, encoding="utf-8")
    (root / "supabase/migrations").mkdir(parents=True, exist_ok=True)
    return root


def run_cli(*argv) -> tuple[int, str]:
    buf = io.StringIO()
    with contextlib.redirect_stdout(buf):
        code = cmm.main(list(argv))
    return code, buf.getvalue()


def codes(findings):
    return {f["code"] for f in findings}


class Base(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(prefix="cmm-test-")).resolve()

    def tearDown(self):
        shutil.rmtree(self.tmp, ignore_errors=True)

    def bundle(self, name="src", **kw) -> Path:
        return make_bundle(self.tmp / name, **kw)

    def manifest(self, root, **kw):
        m, f = cmm.build_manifest(root, "dir", **kw)
        self.assertEqual(f, [], f)
        return m


class DeterminismTests(Base):
    def test_identical_content_yields_identical_bytes(self):
        a = self.bundle("a")
        b = self.bundle("b", reverse=True)
        ma, mb = self.manifest(a), self.manifest(b)
        self.assertEqual(cmm.dumps_manifest(ma), cmm.dumps_manifest(mb))
        self.assertEqual(cmm.dumps_manifest(ma), cmm.dumps_manifest(self.manifest(a)))
        self.assertRegex(ma["bundle_sha256"], r"^[0-9a-f]{64}$")

    def test_inventory_and_ordering(self):
        m = self.manifest(self.bundle(
            migrations={**BASE_MIGRATIONS, "100_late.sql": "select 1;\n", "9_early.sql": "select 1;\n"}))
        self.assertEqual([e["version"] for e in m["migrations"]], ["001", "002", "9", "010", "100"])
        self.assertEqual(m["migrations"][0]["name"], "schema")
        rs = m["required_services"]
        self.assertEqual(rs["config_services"], ["api", "auth", "db", "edge_runtime", "storage"])
        self.assertEqual(rs["postgres_major_version"], 17)
        self.assertEqual(rs["postgres_extensions"], ["pgcrypto"])
        self.assertTrue(rs["migration_references"]["storage_schema"])
        self.assertTrue(rs["migration_references"]["auth_schema"])
        self.assertFalse(rs["migration_references"]["pg_cron"])
        self.assertEqual(rs["edge_functions"], ["hello"])
        self.assertEqual(m["claims"], {"hosted_service_compatibility": False,
                                       "live_transfer_performed": False, "release_ready": False})
        self.assertIn("storage_object_transfer", m["separate_supervisor_steps"])

    def test_out_of_scope_files_never_included(self):
        root = self.bundle(extra={
            "supabase/seed/001_seed.sql": f"insert into readings values ('{SQL_SENTINEL}');",
            "supabase/tests/x_test.sql": "select 1;",
            "supabase/.branches/_current_branch": "main",
            ".env": f"KEY={SECRET_SENTINEL}",
        })
        m = self.manifest(root)
        paths = [e["path"] for e in cmm._all_entries(m)]
        self.assertTrue(all(p.startswith(("supabase/migrations/", "supabase/functions/"))
                            or p == "supabase/config.toml" for p in paths), paths)

    def test_no_sql_or_secret_content_in_output(self):
        root = self.bundle()
        code, out = run_cli("generate", "--root", str(root), "--mode", "dir")
        self.assertEqual(code, 0, out)
        self.assertNotIn(SQL_SENTINEL, out)
        self.assertNotIn("create table", out)
        self.assertNotIn("SYNTHETIC_APPLE_SECRET", out)
        self.assertEqual(json.loads(out)["schema"], cmm.SCHEMA)


class CompareTests(Base):
    def _write(self, m, name):
        p = self.tmp / name
        p.write_text(cmm.dumps_manifest(m), encoding="utf-8")
        return str(p)

    def test_identical_bundles_pass(self):
        src = self._write(self.manifest(self.bundle("s")), "s.json")
        code, out = run_cli("verify", "--root", str(self.bundle("d")), "--manifest", src)
        self.assertEqual(code, 0, out)
        self.assertTrue(json.loads(out)["identical"])

    def test_missing_migration_detected(self):
        src = self.manifest(self.bundle("s"))
        migs = dict(BASE_MIGRATIONS)
        del migs["010_policies.sql"]
        dst = self.manifest(self.bundle("d", migrations=migs))
        r = cmm.compare_manifests(src, dst)
        self.assertFalse(r["identical"])
        self.assertEqual(r["missing_in_dest"], ["supabase/migrations/010_policies.sql"])
        self.assertEqual(r["migration_version_mismatch"], ["010"])

    def test_changed_file_detected(self):
        src = self.manifest(self.bundle("s"))
        migs = dict(BASE_MIGRATIONS)
        migs["002_storage.sql"] += "-- drift\n"
        dst = self.manifest(self.bundle("d", migrations=migs))
        r = cmm.compare_manifests(src, dst)
        self.assertEqual(r["changed"], ["supabase/migrations/002_storage.sql"])
        self.assertFalse(r["identical"])

    def test_changed_config_and_function_detected(self):
        src = self.manifest(self.bundle("s"))
        dst = self.manifest(self.bundle(
            "d", config=SAFE_CONFIG.replace("[realtime]\nenabled = false", "[realtime]\nenabled = true"),
            functions={**BASE_FUNCTIONS, "hello/index.ts": "export default 1;\n"}))
        r = cmm.compare_manifests(src, dst)
        self.assertEqual(r["changed"], ["supabase/config.toml", "supabase/functions/hello/index.ts"])
        self.assertIn("config_services", r["required_services_mismatch"])

    def test_unexpected_and_renamed_detected(self):
        src = self.manifest(self.bundle("s"))
        migs = dict(BASE_MIGRATIONS)
        migs["010_policies_renamed.sql"] = migs.pop("010_policies.sql")
        migs["011_extra.sql"] = "select 1;\n"
        r = cmm.compare_manifests(src, self.manifest(self.bundle("d", migrations=migs)))
        self.assertEqual(r["missing_in_dest"], ["supabase/migrations/010_policies.sql"])
        self.assertEqual(r["unexpected_in_dest"], ["supabase/migrations/010_policies_renamed.sql",
                                                   "supabase/migrations/011_extra.sql"])
        self.assertEqual(r["migration_version_mismatch"], ["010", "011"])

    def test_cli_verify_mismatch_exit_1(self):
        src = self._write(self.manifest(self.bundle("s")), "s.json")
        migs = dict(BASE_MIGRATIONS)
        migs["001_schema.sql"] = "select 2;\n"
        code, out = run_cli("verify", "--root", str(self.bundle("d", migrations=migs)), "--manifest", src)
        self.assertEqual(code, 1)
        self.assertEqual(json.loads(out)["changed"], ["supabase/migrations/001_schema.sql"])
        self.assertNotIn(SQL_SENTINEL, out)


class RejectionTests(Base):
    def test_duplicate_version_rejected_unless_explicitly_accepted(self):
        migs = {**BASE_MIGRATIONS, "010_policies_VERIFY.sql": "select 1;\n"}
        root = self.bundle(migrations=migs)
        _, f = cmm.build_manifest(root, "dir")
        dup = [x for x in f if x["code"] == "duplicate_migration_version"]
        self.assertEqual(dup[0]["version"], "010")
        self.assertEqual(len(dup[0]["paths"]), 2)
        code, _ = run_cli("generate", "--root", str(root), "--mode", "dir")
        self.assertEqual(code, 2)
        m, f2 = cmm.build_manifest(root, "dir", accept_duplicate_versions=["010"])
        self.assertEqual(f2, [])
        self.assertEqual(m["accepted_exceptions"][0]["version"], "010")
        # Accepting a duplicate that does not exist is itself a finding.
        _, f3 = cmm.build_manifest(self.bundle("clean"), "dir", accept_duplicate_versions=["999"])
        self.assertIn("accepted_duplicate_not_present", codes(f3))

    def test_invalid_migration_filename_rejected(self):
        root = self.bundle(migrations={**BASE_MIGRATIONS, "notes.sql": "x", "README.md": "x"})
        _, f = cmm.build_manifest(root, "dir")
        self.assertEqual(sorted(x["path"] for x in f if x["code"] == "invalid_migration_filename"),
                         ["supabase/migrations/README.md", "supabase/migrations/notes.sql"])

    def test_empty_bundle_rejected(self):
        _, f = cmm.build_manifest(self.bundle(migrations={}, functions={}), "dir")
        self.assertIn("no_migrations_found", codes(f))

    def test_symlinked_file_rejected(self):
        root = self.bundle()
        outside = self.tmp / "outside.sql"
        outside.write_text(f"select '{SQL_SENTINEL}';", encoding="utf-8")
        os.symlink(outside, root / "supabase/migrations/020_link.sql")
        _, f = cmm.build_manifest(root, "dir")
        self.assertIn({"code": "symlink_rejected", "path": "supabase/migrations/020_link.sql"}, f)

    def test_symlinked_directory_rejected_not_followed(self):
        root = self.bundle()
        ext = self.tmp / "ext_fn"
        ext.mkdir()
        (ext / "index.ts").write_text("x", encoding="utf-8")
        os.symlink(ext, root / "supabase/functions/linked", target_is_directory=True)
        m, f = cmm.build_manifest(root, "dir")
        self.assertIn({"code": "symlink_rejected", "path": "supabase/functions/linked"}, f)
        self.assertNotIn("linked", m["required_services"]["edge_functions"])

    def test_symlinked_scope_dir_rejected(self):
        root = self.tmp / "r"
        real = self.bundle("real")
        (root / "supabase").mkdir(parents=True)
        os.symlink(real / "supabase/migrations", root / "supabase/migrations")
        _, f = cmm.build_manifest(root, "dir")
        self.assertIn({"code": "symlink_rejected", "path": "supabase/migrations"}, f)

    def test_secret_and_data_files_rejected_without_leak(self):
        root = self.bundle(functions={**BASE_FUNCTIONS,
                                      ".env": f"K={SECRET_SENTINEL}",
                                      "hello/key.pem": SECRET_SENTINEL,
                                      "hello/readings.csv": "meter,value\n1,2\n"})
        code, out = run_cli("generate", "--root", str(root), "--mode", "dir")
        self.assertEqual(code, 2)
        found = json.loads(out)["findings"]
        self.assertIn({"code": "secret_file_rejected", "path": "supabase/functions/.env"}, found)
        self.assertIn({"code": "secret_file_rejected", "path": "supabase/functions/hello/key.pem"}, found)
        self.assertIn({"code": "data_file_rejected", "path": "supabase/functions/hello/readings.csv"}, found)
        self.assertNotIn(SECRET_SENTINEL, out)

    def test_literal_config_secret_rejected_without_leak(self):
        cfg = SAFE_CONFIG + f'[edge_runtime.secrets]\nmy_key = "{SECRET_SENTINEL}"\n' \
                            f'[auth.sms.twilio]\nauth_token = "{SECRET_SENTINEL}"\naccount_sid = ""\n'
        code, out = run_cli("generate", "--root", str(self.bundle(config=cfg)), "--mode", "dir")
        self.assertEqual(code, 2)
        keys = {f.get("key") for f in json.loads(out)["findings"]}
        self.assertEqual(keys, {"edge_runtime.secrets.my_key", "auth.sms.twilio.auth_token"})
        self.assertNotIn(SECRET_SENTINEL, out)


class ManifestValidationTests(Base):
    def _src(self):
        return self.manifest(self.bundle())

    def _reseal(self, m):
        m["bundle_sha256"] = cmm._bundle_digest(m)
        return m

    def test_path_escapes_rejected(self):
        for bad in ("../evil.sql", "/etc/passwd", "supabase/migrations/../../x.sql",
                    "supabase/migrations/./001_a.sql", "supabase\\migrations\\001_a.sql",
                    "supabase/seed/001_seed.sql", ".env"):
            m = self._src()
            m["function_files"].append({"path": bad, "sha256": "0" * 64, "size": 1})
            self._reseal(m)
            got = codes(cmm.validate_manifest(m))
            self.assertTrue(got & {"path_escape", "invalid_path", "out_of_scope_path"}, (bad, got))

    def test_duplicate_path_rejected(self):
        m = self._src()
        m["function_files"].append(dict(m["function_files"][0]))
        self._reseal(m)
        self.assertIn("duplicate_path", codes(cmm.validate_manifest(m)))

    def test_tampered_hash_without_reseal_rejected(self):
        m = self._src()
        m["migrations"][0]["sha256"] = "f" * 64
        self.assertIn("bundle_sha256_mismatch", codes(cmm.validate_manifest(m)))

    def test_inconsistent_migration_entry_rejected(self):
        m = self._src()
        m["migrations"][0]["version"] = "999"
        self._reseal(m)
        self.assertIn("invalid_migration_entry", codes(cmm.validate_manifest(m)))

    def test_bad_schema_and_load_errors(self):
        self.assertIn("invalid_manifest_schema", codes(cmm.validate_manifest({"schema": "x"})))
        bad = self.tmp / "bad.json"
        bad.write_text("{not json", encoding="utf-8")
        code, out = run_cli("compare", str(bad), str(bad))
        self.assertEqual(code, 2)
        good = self.tmp / "good.json"
        good.write_text(cmm.dumps_manifest(self._src()), encoding="utf-8")
        link = self.tmp / "link.json"
        os.symlink(good, link)
        with self.assertRaises(cmm.ManifestError):
            cmm.load_manifest(link)
        code, out = run_cli("compare", str(good), str(good))
        self.assertEqual(code, 0, out)


@unittest.skipUnless(shutil.which("git"), "git not available")
class GitModeTests(Base):
    def test_only_tracked_files_and_symlink_blobs(self):
        root = self.bundle()
        env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
        run = lambda *a: subprocess.run(["git", "-C", str(root), *a], check=True,
                                        capture_output=True, env=env)
        run("init", "-q")
        run("add", "supabase")
        (root / "supabase/migrations/050_untracked.sql").write_text("select 1;", encoding="utf-8")
        m, f = cmm.build_manifest(root, "git")
        self.assertEqual(f, [])
        paths = [e["path"] for e in m["migrations"]]
        self.assertNotIn("supabase/migrations/050_untracked.sql", paths)
        dir_m, _ = cmm.build_manifest(self.bundle("plain"), "dir")
        self.assertTrue(cmm.compare_manifests(m, dir_m)["identical"])

        os.symlink(root / "supabase/migrations/001_schema.sql", root / "supabase/migrations/060_link.sql")
        run("add", "supabase/migrations/060_link.sql")
        _, f2 = cmm.build_manifest(root, "git")
        self.assertIn({"code": "symlink_rejected", "path": "supabase/migrations/060_link.sql"}, f2)


if __name__ == "__main__":
    unittest.main()
