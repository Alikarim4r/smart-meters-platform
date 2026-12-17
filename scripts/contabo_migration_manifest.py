#!/usr/bin/env python3
"""Offline Supabase migration-bundle manifest generator / verifier (Contabo prep).

Scope (only these paths are ever read):
  supabase/migrations/**   (versioned SQL migrations)
  supabase/functions/**    (Edge Function sources, if present)
  supabase/config.toml     (service/feature metadata only)

Never read: supabase/seed, supabase/tests, supabase/.branches, supabase/.temp,
.env files, keys, data exports, or anything outside the scope above.

Output contains only relative paths, versions, names, sizes, SHA-256 digests and
a derived service inventory. No SQL text, config values or secrets are emitted.

This tool performs NO network access, NO database connection and NO transfer.
It does not establish compatibility with any hosted or self-hosted service.
Roles/schema/data export+import, storage object transfer, Edge Function deploy
and auth provider configuration remain separate supervised steps.

Exit codes: 0 = ok/identical, 1 = bundles differ, 2 = unsafe/invalid input.

Usage:
  contabo_migration_manifest.py generate --root DIR [--mode git|dir]
        [--accept-duplicate-version V ...] [--output FILE]
  contabo_migration_manifest.py compare SOURCE_MANIFEST DEST_MANIFEST
  contabo_migration_manifest.py verify --root DEST_DIR --manifest SOURCE_MANIFEST
        [--mode git|dir] [--accept-duplicate-version V ...]
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import stat
import subprocess
import sys
from pathlib import Path, PurePosixPath

SCHEMA = "smart-meters.contabo-migration-manifest/v1"
MIGRATIONS_DIR = "supabase/migrations"
FUNCTIONS_DIR = "supabase/functions"
CONFIG_PATH = "supabase/config.toml"
SCOPE_DIRS = (MIGRATIONS_DIR, FUNCTIONS_DIR)

MIGRATION_RE = re.compile(r"^(\d+)_([A-Za-z0-9][A-Za-z0-9_\-]*)\.sql$")
SHA256_RE = re.compile(r"^[0-9a-f]{64}$")
IDENT_RE = re.compile(r"^[a-z0-9_\-]{1,63}$")
FUNCTION_NAME_RE = re.compile(r"^[A-Za-z0-9_\-]{1,128}$")

SECRET_FILE_RE = re.compile(
    r"^(\.env.*|.*\.(pem|key|p12|pfx|jks|keystore|crt|cer|der)|signing_keys\.json"
    r"|id_(rsa|ed25519|ecdsa)(\.pub)?|service[-_]?account.*\.json|credentials.*\.json"
    r"|\.npmrc|\.netrc)$",
    re.IGNORECASE,
)
DATA_FILE_RE = re.compile(
    r".*\.(csv|tsv|xlsx|xls|dump|backup|bak|parquet|sqlite|sqlite3|db|gz|zip|tar|tgz|7z)$",
    re.IGNORECASE,
)
CONFIG_SECRET_KEY_RE = re.compile(
    r"(^|_)(secret|secret_key|password|pass|token|auth_token|api_key|access_key|private_key)$"
)
ENV_REF_RE = re.compile(r"^env\([A-Z0-9_]+\)$")
CONFIG_SECRET_SECTIONS = ("edge_runtime.secrets", "db.vault")
KNOWN_SERVICE_SECTIONS = (
    "api", "realtime", "studio", "local_smtp", "inbucket", "storage", "auth",
    "edge_runtime", "analytics",
)

SEPARATE_SUPERVISOR_STEPS = (
    "roles_export_import",
    "schema_export_import",
    "data_export_import",
    "storage_object_transfer",
    "edge_functions_deploy",
    "auth_provider_and_secret_configuration",
)


class ManifestError(Exception):
    """Invalid or unsafe manifest input."""


# --------------------------------------------------------------------------- paths

def validate_rel_path(rel: str) -> str | None:
    """Return a finding code if rel is not a safe in-scope POSIX relative path."""
    if not isinstance(rel, str) or not rel:
        return "invalid_path"
    if "\x00" in rel or "\\" in rel:
        return "invalid_path"
    p = PurePosixPath(rel)
    if p.is_absolute() or rel.startswith("/"):
        return "path_escape"
    if any(part in ("..", ".", "") for part in rel.split("/")):
        return "path_escape"
    if rel == CONFIG_PATH:
        return None
    if not any(rel.startswith(d + "/") for d in SCOPE_DIRS):
        return "out_of_scope_path"
    return None


def _check_fs_path(root: Path, rel: str) -> str | None:
    """Reject symlinks in any component below root and resolved escapes."""
    cur = root
    for part in rel.split("/"):
        cur = cur / part
        try:
            st = os.lstat(cur)
        except FileNotFoundError:
            return "missing_file"
        if stat.S_ISLNK(st.st_mode):
            return "symlink_rejected"
    if not stat.S_ISREG(st.st_mode):
        return "not_regular_file"
    try:
        cur.resolve(strict=True).relative_to(root)
    except (ValueError, OSError):
        return "path_escape"
    return None


def _excluded_name_code(rel: str) -> str | None:
    name = rel.rsplit("/", 1)[-1]
    if SECRET_FILE_RE.match(name):
        return "secret_file_rejected"
    if DATA_FILE_RE.match(name):
        return "data_file_rejected"
    return None


def _list_dir_mode(root: Path, findings: list) -> list[str]:
    rels: list[str] = []
    sup = root / "supabase"
    if os.path.islink(sup):
        findings.append({"code": "symlink_rejected", "path": "supabase"})
        return rels
    for d in SCOPE_DIRS:
        top = root / d
        if os.path.islink(top):
            findings.append({"code": "symlink_rejected", "path": d})
            continue
        if not top.is_dir():
            continue
        for dirpath, dirnames, filenames in os.walk(top, followlinks=False):
            base = Path(dirpath).relative_to(root).as_posix()
            for dn in sorted(dirnames):
                if os.path.islink(os.path.join(dirpath, dn)):
                    findings.append({"code": "symlink_rejected", "path": f"{base}/{dn}"})
            dirnames[:] = sorted(
                dn for dn in dirnames if not os.path.islink(os.path.join(dirpath, dn))
            )
            for fn in sorted(filenames):
                rels.append(f"{base}/{fn}")
    if os.path.lexists(root / CONFIG_PATH):
        rels.append(CONFIG_PATH)
    return rels


def _list_git_mode(root: Path, findings: list) -> list[str]:
    cmd = [
        "git", "-C", str(root), "ls-files", "-s", "-z", "--",
        MIGRATIONS_DIR, FUNCTIONS_DIR, CONFIG_PATH,
    ]
    env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
    env["GIT_OPTIONAL_LOCKS"] = "0"
    try:
        out = subprocess.run(cmd, check=True, capture_output=True, env=env).stdout
    except (OSError, subprocess.CalledProcessError) as exc:
        raise ManifestError(f"git ls-files failed: {type(exc).__name__}") from None
    rels: list[str] = []
    for rec in out.split(b"\x00"):
        if not rec:
            continue
        meta, _, path_b = rec.partition(b"\t")
        rel = path_b.decode("utf-8", "surrogateescape")
        mode = meta.split(b" ", 1)[0]
        if mode == b"120000":
            findings.append({"code": "symlink_rejected", "path": rel})
            continue
        if mode == b"160000":
            findings.append({"code": "submodule_rejected", "path": rel})
            continue
        rels.append(rel)
    return sorted(set(rels))


# --------------------------------------------------------------------------- content

def _sha256_file(path: Path) -> tuple[str, int]:
    h = hashlib.sha256()
    size = 0
    with open(path, "rb") as fh:
        for chunk in iter(lambda: fh.read(65536), b""):
            h.update(chunk)
            size += len(chunk)
    return h.hexdigest(), size


def _parse_config(data: bytes, findings: list) -> dict:
    """Minimal TOML metadata scan: section names, enabled flags, db major version,
    and literal-secret detection. Values are never returned."""
    section = ""
    enabled: set[str] = set()
    major_version = None
    for raw in data.decode("utf-8", "replace").splitlines():
        s = raw.strip()
        if not s or s.startswith("#"):
            continue
        m = re.match(r"^\[([^\[\]]+)\]$", s)
        if m:
            section = m.group(1).strip()
            continue
        m = re.match(r"^([A-Za-z0-9_\-]+)\s*=\s*(.*)$", s)
        if not m:
            continue
        key, val = m.group(1), m.group(2).strip()
        quoted = None
        if val.startswith('"'):
            end = val.find('"', 1)
            quoted = val[1:end] if end > 0 else val[1:]
        else:
            val = val.split("#", 1)[0].strip()
        if key == "enabled" and val == "true":
            enabled.add(section)
        if section == "db" and key == "major_version" and val.isdigit():
            major_version = int(val)
        is_secret_ctx = section in CONFIG_SECRET_SECTIONS or CONFIG_SECRET_KEY_RE.search(key)
        if is_secret_ctx and quoted is not None and quoted and not ENV_REF_RE.match(quoted):
            findings.append({
                "code": "literal_secret_in_config",
                "path": CONFIG_PATH,
                "key": f"{section}.{key}" if section else key,
            })
    services = {"db"} | {s for s in enabled if s in KNOWN_SERVICE_SECTIONS}
    return {
        "enabled_sections": sorted(enabled),
        "services": sorted(services),
        "postgres_major_version": major_version,
    }


_REFS = {
    "auth_schema": re.compile(r"\bauth\.(users|uid\s*\(|jwt\s*\(|role\s*\()"),
    "storage_schema": re.compile(r"\bstorage\.(buckets|objects|foldername)\b"),
    "realtime_publication": re.compile(r"\bsupabase_realtime\b"),
    "pg_cron": re.compile(r"\bcron\.(schedule|job)\b"),
    "pg_net": re.compile(r"\bnet\.http_"),
    "vault": re.compile(r"\bvault\.(secrets|decrypted_secrets|create_secret)\b"),
}
_EXT_RE = re.compile(r'create\s+extension\s+(?:if\s+not\s+exists\s+)?"?([a-z0-9_\-]+)"?')


def _scan_sql(data: bytes, refs: dict, extensions: set) -> None:
    text = re.sub(r"--[^\n]*", "", data.decode("utf-8", "replace").lower())
    for name, rx in _REFS.items():
        if not refs[name] and rx.search(text):
            refs[name] = True
    for ext in _EXT_RE.findall(text):
        if IDENT_RE.match(ext):
            extensions.add(ext)


# --------------------------------------------------------------------------- manifest

def _bundle_digest(manifest: dict) -> str:
    entries = [[e["path"], e["sha256"], e["size"]] for e in _all_entries(manifest)]
    payload = {
        "entries": sorted(entries),
        "accepted_exceptions": manifest.get("accepted_exceptions", []),
        "required_services": manifest.get("required_services", {}),
    }
    blob = json.dumps(payload, sort_keys=True, separators=(",", ":")).encode()
    return hashlib.sha256(blob).hexdigest()


def _all_entries(manifest: dict) -> list[dict]:
    out = list(manifest.get("migrations", [])) + list(manifest.get("function_files", []))
    if manifest.get("config"):
        out.append(manifest["config"])
    return out


def build_manifest(root, mode: str = "dir", accept_duplicate_versions=()) -> tuple[dict, list]:
    """Build manifest for bundle root (directory containing supabase/).
    Returns (manifest, findings). Findings non-empty => bundle unsafe/invalid."""
    root = Path(root).resolve(strict=True)
    findings: list[dict] = []
    if mode == "git":
        rels = _list_git_mode(root, findings)
    elif mode == "dir":
        rels = _list_dir_mode(root, findings)
    else:
        raise ManifestError("mode must be 'git' or 'dir'")

    migrations, function_files, config = [], [], None
    refs = {k: False for k in _REFS}
    extensions: set[str] = set()
    functions: set[str] = set()
    config_meta = {"enabled_sections": [], "services": [], "postgres_major_version": None}

    for rel in sorted(set(rels)):
        code = validate_rel_path(rel) or _check_fs_path(root, rel)
        if code:
            findings.append({"code": code, "path": rel})
            continue
        code = _excluded_name_code(rel)
        if code:
            findings.append({"code": code, "path": rel})
            continue
        full = root / rel
        digest, size = _sha256_file(full)
        entry = {"path": rel, "sha256": digest, "size": size}
        if rel == CONFIG_PATH:
            config = entry
            config_meta = _parse_config(full.read_bytes(), findings)
        elif rel.startswith(MIGRATIONS_DIR + "/"):
            name = rel[len(MIGRATIONS_DIR) + 1:]
            m = MIGRATION_RE.match(name) if "/" not in name else None
            if not m:
                findings.append({"code": "invalid_migration_filename", "path": rel})
                continue
            entry = {"version": m.group(1), "name": m.group(2), **entry}
            migrations.append(entry)
            _scan_sql(full.read_bytes(), refs, extensions)
        else:
            sub = rel[len(FUNCTIONS_DIR) + 1:]
            fn = sub.split("/", 1)[0] if "/" in sub else None
            if fn and not fn.startswith("_") and FUNCTION_NAME_RE.match(fn):
                functions.add(fn)
            function_files.append(entry)

    migrations.sort(key=lambda e: (int(e["version"]), e["path"]))
    function_files.sort(key=lambda e: e["path"])

    accept = {str(v) for v in accept_duplicate_versions}
    accepted: list[dict] = []
    by_version: dict[str, list[str]] = {}
    for e in migrations:
        by_version.setdefault(e["version"], []).append(e["path"])
    for version, paths in sorted(by_version.items(), key=lambda kv: int(kv[0])):
        if len(paths) > 1:
            item = {"code": "duplicate_migration_version", "version": version, "paths": sorted(paths)}
            (accepted if version in accept else findings).append(item)
    for v in sorted(accept - {a["version"] for a in accepted}):
        findings.append({"code": "accepted_duplicate_not_present", "version": v})

    if not migrations:
        findings.append({"code": "no_migrations_found", "path": MIGRATIONS_DIR})

    manifest = {
        "schema": SCHEMA,
        "scope": {
            "included": [MIGRATIONS_DIR + "/**", FUNCTIONS_DIR + "/**", CONFIG_PATH],
            "excluded": ["supabase/seed/**", "supabase/tests/**", "supabase/.branches/**",
                         "supabase/.temp/**", "secrets", "data exports", "customer records"],
        },
        "migrations": migrations,
        "function_files": function_files,
        "config": config,
        "accepted_exceptions": accepted,
        "required_services": {
            "config_services": config_meta["services"],
            "config_enabled_sections": config_meta["enabled_sections"],
            "postgres_major_version": config_meta["postgres_major_version"],
            "migration_references": refs,
            "postgres_extensions": sorted(extensions),
            "edge_functions": sorted(functions),
        },
        "separate_supervisor_steps": list(SEPARATE_SUPERVISOR_STEPS),
        "claims": {
            "hosted_service_compatibility": False,
            "live_transfer_performed": False,
            "release_ready": False,
        },
    }
    manifest["bundle_sha256"] = _bundle_digest(manifest)
    findings.sort(key=lambda f: json.dumps(f, sort_keys=True))
    return manifest, findings


def dumps_manifest(manifest: dict) -> str:
    return json.dumps(manifest, sort_keys=True, indent=2) + "\n"


def validate_manifest(manifest) -> list[dict]:
    """Structural + safety validation of a loaded manifest. Returns findings."""
    if not isinstance(manifest, dict) or manifest.get("schema") != SCHEMA:
        return [{"code": "invalid_manifest_schema"}]
    findings: list[dict] = []
    for key in ("migrations", "function_files"):
        if not isinstance(manifest.get(key), list):
            return [{"code": "invalid_manifest_structure", "field": key}]
    if manifest.get("config") is not None and not isinstance(manifest["config"], dict):
        return [{"code": "invalid_manifest_structure", "field": "config"}]
    seen: set[str] = set()
    for e in _all_entries(manifest):
        if not isinstance(e, dict):
            return [{"code": "invalid_manifest_structure", "field": "entry"}]
        rel = e.get("path")
        code = validate_rel_path(rel)
        if code:
            findings.append({"code": code, "path": str(rel)[:200]})
            continue
        if rel in seen:
            findings.append({"code": "duplicate_path", "path": rel})
        seen.add(rel)
        if not isinstance(e.get("sha256"), str) or not SHA256_RE.match(e["sha256"]):
            findings.append({"code": "invalid_sha256", "path": rel})
        if not isinstance(e.get("size"), int) or e["size"] < 0:
            findings.append({"code": "invalid_size", "path": rel})
        if _excluded_name_code(rel):
            findings.append({"code": _excluded_name_code(rel), "path": rel})
    for e in manifest["migrations"]:
        if isinstance(e, dict) and isinstance(e.get("path"), str):
            name = e["path"].rsplit("/", 1)[-1]
            m = MIGRATION_RE.match(name)
            if (not e["path"].startswith(MIGRATIONS_DIR + "/") or not m
                    or m.group(1) != e.get("version") or m.group(2) != e.get("name")):
                findings.append({"code": "invalid_migration_entry", "path": e["path"]})
    cfg = manifest.get("config")
    if cfg and cfg.get("path") != CONFIG_PATH:
        findings.append({"code": "invalid_config_entry"})
    if not findings:
        try:
            if _bundle_digest(manifest) != manifest.get("bundle_sha256"):
                findings.append({"code": "bundle_sha256_mismatch"})
        except (KeyError, TypeError):
            findings.append({"code": "invalid_manifest_structure", "field": "entries"})
    return findings


def load_manifest(path) -> dict:
    p = Path(path)
    if os.path.islink(p):
        raise ManifestError("manifest path is a symlink")
    try:
        manifest = json.loads(p.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        raise ManifestError("manifest unreadable or not valid JSON") from None
    findings = validate_manifest(manifest)
    if findings:
        raise ManifestError(json.dumps(findings, sort_keys=True))
    return manifest


def compare_manifests(source: dict, dest: dict) -> dict:
    """Exact comparison. Both manifests must already be valid."""
    src = {e["path"]: e for e in _all_entries(source)}
    dst = {e["path"]: e for e in _all_entries(dest)}
    missing = sorted(set(src) - set(dst))
    unexpected = sorted(set(dst) - set(src))
    changed = sorted(p for p in set(src) & set(dst)
                     if (src[p]["sha256"], src[p]["size"]) != (dst[p]["sha256"], dst[p]["size"]))

    def vmap(m):
        out: dict[str, list[str]] = {}
        for e in m["migrations"]:
            out.setdefault(e["version"], []).append(e["path"])
        return {k: sorted(v) for k, v in out.items()}

    sv, dv = vmap(source), vmap(dest)
    version_mismatch = sorted(
        (v for v in set(sv) | set(dv) if sv.get(v) != dv.get(v)), key=int
    )
    src_rs, dst_rs = source.get("required_services", {}), dest.get("required_services", {})
    services_mismatch = sorted(k for k in set(src_rs) | set(dst_rs) if src_rs.get(k) != dst_rs.get(k))
    exceptions_mismatch = source.get("accepted_exceptions") != dest.get("accepted_exceptions")
    identical = not (missing or unexpected or changed or version_mismatch
                     or services_mismatch or exceptions_mismatch)
    return {
        "identical": identical,
        "source_bundle_sha256": source["bundle_sha256"],
        "dest_bundle_sha256": dest["bundle_sha256"],
        "missing_in_dest": missing,
        "unexpected_in_dest": unexpected,
        "changed": changed,
        "migration_version_mismatch": version_mismatch,
        "required_services_mismatch": services_mismatch,
        "accepted_exceptions_mismatch": exceptions_mismatch,
        "claims": {"hosted_service_compatibility": False, "live_transfer_performed": False,
                   "release_ready": False},
    }


# --------------------------------------------------------------------------- CLI

def _emit(obj) -> None:
    sys.stdout.write(json.dumps(obj, sort_keys=True, indent=2) + "\n")


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description="Offline Supabase migration bundle manifest.")
    sub = ap.add_subparsers(dest="cmd", required=True)
    g = sub.add_parser("generate")
    g.add_argument("--root", required=True)
    g.add_argument("--mode", choices=("git", "dir"), default="git")
    g.add_argument("--accept-duplicate-version", action="append", default=[])
    g.add_argument("--output")
    c = sub.add_parser("compare")
    c.add_argument("source")
    c.add_argument("dest")
    v = sub.add_parser("verify")
    v.add_argument("--root", required=True)
    v.add_argument("--manifest", required=True)
    v.add_argument("--mode", choices=("git", "dir"), default="dir")
    v.add_argument("--accept-duplicate-version", action="append", default=[])
    args = ap.parse_args(argv)

    try:
        if args.cmd == "generate":
            manifest, findings = build_manifest(args.root, args.mode, args.accept_duplicate_version)
            if findings:
                _emit({"ok": False, "findings": findings})
                return 2
            text = dumps_manifest(manifest)
            if args.output:
                out = Path(args.output)
                if os.path.islink(out):
                    raise ManifestError("output path is a symlink")
                out.write_text(text, encoding="utf-8")
                _emit({"ok": True, "bundle_sha256": manifest["bundle_sha256"],
                       "output": str(out)})
            else:
                sys.stdout.write(text)
            return 0
        if args.cmd == "compare":
            report = compare_manifests(load_manifest(args.source), load_manifest(args.dest))
            _emit(report)
            return 0 if report["identical"] else 1
        # verify
        source = load_manifest(args.manifest)
        dest, findings = build_manifest(args.root, args.mode, args.accept_duplicate_version)
        if findings:
            _emit({"ok": False, "findings": findings})
            return 2
        report = compare_manifests(source, dest)
        _emit(report)
        return 0 if report["identical"] else 1
    except (ManifestError, FileNotFoundError) as exc:
        _emit({"ok": False, "error": str(exc)[:2000]})
        return 2


if __name__ == "__main__":
    sys.exit(main())
