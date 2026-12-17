#!/usr/bin/env bash
set -euo pipefail

TEST_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/build-web-apps-test.XXXXXX")"
TEST_ROOT="$(cd "$TEST_ROOT" && pwd -P)"
FIXTURE_REPO="$TEST_ROOT/repo"
STUB_BIN="$TEST_ROOT/bin"

cleanup() {
  rm -rf -- "$TEST_ROOT"
}
trap cleanup EXIT

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

assert_file_contains() {
  local file="$1"
  local expected="$2"
  grep -Fq "$expected" "$file" || fail "$file does not contain: $expected"
}

assert_no_work_dirs() {
  local parent="$1"
  local output_name="$2"
  local leftovers

  leftovers="$(
    shopt -s nullglob
    local paths=(
      "$parent/.${output_name}.stage."*
      "$parent/.${output_name}.backup."*
    )
    printf '%s' "${#paths[@]}"
  )"
  [[ "$leftovers" == "0" ]] || fail "temporary stage or backup was not cleaned up"
}

make_valid_portal() {
  local target="$1"
  local slug

  mkdir -p "$target/dashboard" "$target/entry" "$target/admin"
  printf '%s\n' \
    '<a href="./dashboard/">dashboard</a>' \
    '<a href="./entry/">entry</a>' \
    '<a href="./admin/">admin</a>' >"$target/index.html"
  for slug in dashboard entry admin; do
    printf '<html>old-%s</html>\n' "$slug" >"$target/$slug/index.html"
  done
  printf '%s\n' 'previous-complete-portal' >"$target/previous.txt"
  printf '%s\n' 'old.example.test' >"$target/CNAME"
}

run_fixture_build() {
  local target="$1"
  local fail_app="${2:-}"

  env \
    PATH="$STUB_BIN:/usr/bin:/bin" \
    HOME="$TEST_ROOT/fake-home" \
    SUPABASE_URL="https://fixture.invalid" \
    SUPABASE_ANON_KEY="fixture-anon-key" \
    WEB_DEPLOY_DIR="$target" \
    WEB_BASE_HREF="/meters" \
    PAGES_CNAME="meters.example.test" \
    STUB_FAIL_APP="$fail_app" \
    EXPECT_STAGE_PARENT="${target%/*}" \
    bash "$FIXTURE_REPO/scripts/build_web_apps.sh"
}

mkdir -p \
  "$FIXTURE_REPO/scripts" \
  "$FIXTURE_REPO/apps/dashboard_app" \
  "$FIXTURE_REPO/apps/entry_app" \
  "$FIXTURE_REPO/apps/admin_app" \
  "$FIXTURE_REPO/web_portal" \
  "$STUB_BIN" \
  "$TEST_ROOT/fake-home"
cp "$(cd "$(dirname "$0")/.." && pwd -P)/build_web_apps.sh" \
  "$FIXTURE_REPO/scripts/build_web_apps.sh"

printf '%s\n' \
  '<a href="./dashboard/">dashboard</a>' \
  '<a href="./entry/">entry</a>' \
  '<a href="./admin/">admin</a>' >"$FIXTURE_REPO/web_portal/index.html"
printf '%s\n' 'fixture portal asset' >"$FIXTURE_REPO/web_portal/portal.txt"

cat >"$STUB_BIN/flutter" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail

app="${PWD##*/}"
if [[ "$1" == "pub" && "$2" == "get" ]]; then
  exit 0
fi

if [[ "$1" == "build" && "$2" == "web" ]]; then
  if [[ -n "${STUB_FAIL_APP:-}" && "$app" == "$STUB_FAIL_APP" ]]; then
    echo "synthetic build failure: $app" >&2
    exit 23
  fi

  base_href=""
  for argument in "$@"; do
    case "$argument" in
      --base-href=*) base_href="${argument#--base-href=}" ;;
    esac
  done
  [[ -n "$base_href" ]] || exit 24
  mkdir -p build/web
  printf '<html><head><base href="%s"></head><body>%s</body></html>\n' \
    "$base_href" "$app" >build/web/index.html
  exit 0
fi

exit 25
STUB

cat >"$STUB_BIN/rsync" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail

source_dir=""
destination=""
while (($#)); do
  case "$1" in
    -a)
      shift
      ;;
    --exclude)
      shift 2
      ;;
    *)
      if [[ -z "$source_dir" ]]; then
        source_dir="$1"
      else
        destination="$1"
      fi
      shift
      ;;
  esac
done

[[ -n "$source_dir" && -n "$destination" ]]
case "$destination" in
  "$EXPECT_STAGE_PARENT"/.web_deploy.stage.*) ;;
  *)
    echo "stage is not beside the destination: $destination" >&2
    exit 31
    ;;
esac
cp -R "$source_dir/." "$destination/"
STUB
chmod +x "$STUB_BIN/flutter" "$STUB_BIN/rsync"

echo "test: unsafe destinations are rejected without deleting fixtures"
printf '%s\n' 'keep-repository' >"$FIXTURE_REPO/keep.txt"
if run_fixture_build "$FIXTURE_REPO" >"$TEST_ROOT/reject-repo.log" 2>&1; then
  fail "repository root destination was accepted"
fi
assert_file_contains "$TEST_ROOT/reject-repo.log" 'Refusing unsafe WEB_DEPLOY_DIR'
assert_file_contains "$FIXTURE_REPO/keep.txt" 'keep-repository'

printf '%s\n' 'keep-home' >"$TEST_ROOT/fake-home/keep.txt"
if run_fixture_build "$TEST_ROOT/fake-home" >"$TEST_ROOT/reject-home.log" 2>&1; then
  fail "home destination was accepted"
fi
assert_file_contains "$TEST_ROOT/reject-home.log" 'Refusing unsafe WEB_DEPLOY_DIR'
assert_file_contains "$TEST_ROOT/fake-home/keep.txt" 'keep-home'

mkdir -p "$TEST_ROOT/outside"
printf '%s\n' 'keep-symlink-target' >"$TEST_ROOT/outside/keep.txt"
ln -s "$TEST_ROOT/outside" "$TEST_ROOT/output-link"
if run_fixture_build "$TEST_ROOT/output-link" >"$TEST_ROOT/reject-link.log" 2>&1; then
  fail "symlink destination was accepted"
fi
assert_file_contains "$TEST_ROOT/reject-link.log" 'must not contain symlink components'
assert_file_contains "$TEST_ROOT/outside/keep.txt" 'keep-symlink-target'
[[ -L "$TEST_ROOT/output-link" ]] || fail "symlink fixture was removed"

mkdir -p "$TEST_ROOT/unrelated-output"
printf '%s\n' 'keep-unrelated' >"$TEST_ROOT/unrelated-output/keep.txt"
if run_fixture_build "$TEST_ROOT/unrelated-output" >"$TEST_ROOT/reject-unrelated.log" 2>&1; then
  fail "non-dedicated populated destination was accepted"
fi
assert_file_contains "$TEST_ROOT/reject-unrelated.log" 'not an empty or recognized Smart Meters web output directory'
assert_file_contains "$TEST_ROOT/unrelated-output/keep.txt" 'keep-unrelated'

echo "test: failed app build retains the previous complete portal"
OUTPUT_PARENT="$TEST_ROOT/publish"
OUTPUT_DIR="$OUTPUT_PARENT/web_deploy"
mkdir -p "$OUTPUT_PARENT"
make_valid_portal "$OUTPUT_DIR"
if run_fixture_build "$OUTPUT_DIR" "entry_app" >/dev/null 2>&1; then
  fail "synthetic app failure unexpectedly succeeded"
fi
assert_file_contains "$OUTPUT_DIR/previous.txt" 'previous-complete-portal'
assert_file_contains "$OUTPUT_DIR/dashboard/index.html" 'old-dashboard'
assert_file_contains "$OUTPUT_DIR/entry/index.html" 'old-entry'
assert_file_contains "$OUTPUT_DIR/admin/index.html" 'old-admin'
assert_file_contains "$OUTPUT_DIR/CNAME" 'old.example.test'
assert_no_work_dirs "$OUTPUT_PARENT" 'web_deploy'

echo "test: successful three-app portal is published intact"
run_fixture_build "$OUTPUT_DIR" >/dev/null
[[ ! -e "$OUTPUT_DIR/previous.txt" ]] || fail "previous portal was not replaced"
assert_file_contains "$OUTPUT_DIR/.smart-meters-web-output" 'smart-meters-web-output-v1'
assert_file_contains "$OUTPUT_DIR/CNAME" 'meters.example.test'
assert_file_contains "$OUTPUT_DIR/dashboard/index.html" '<base href="/meters/dashboard/">'
assert_file_contains "$OUTPUT_DIR/entry/index.html" '<base href="/meters/entry/">'
assert_file_contains "$OUTPUT_DIR/admin/index.html" '<base href="/meters/admin/">'
assert_file_contains "$OUTPUT_DIR/index.html" 'href="./dashboard/"'
assert_file_contains "$OUTPUT_DIR/index.html" 'href="./entry/"'
assert_file_contains "$OUTPUT_DIR/index.html" 'href="./admin/"'
assert_file_contains "$OUTPUT_DIR/portal.txt" 'fixture portal asset'
assert_no_work_dirs "$OUTPUT_PARENT" 'web_deploy'

echo "PASS: build_web_apps staged-output fixtures"
