#!/usr/bin/env bash
# Build Dashboard, Entry, and Admin Flutter web apps for GitHub Pages hosting.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
DEPLOY_INPUT="${WEB_DEPLOY_DIR:-$ROOT/web_deploy}"
OUTPUT_MARKER=".smart-meters-web-output"
STAGING_DIR=""
BACKUP_DIR=""

fail() {
  echo "Error: $*" >&2
  exit 1
}

has_symlink_component() {
  local path="$1"
  local component
  local current=""
  local remaining="${path#/}"

  while [[ -n "$remaining" ]]; do
    component="${remaining%%/*}"
    if [[ "$remaining" == */* ]]; then
      remaining="${remaining#*/}"
    else
      remaining=""
    fi
    current="$current/$component"
    if [[ -L "$current" ]]; then
      return 0
    fi
  done
  return 1
}

is_same_or_ancestor() {
  local candidate="$1"
  local protected="$2"
  [[ "$candidate" == "$protected" || "$protected" == "$candidate/"* ]]
}

is_complete_portal() {
  local portal="$1"
  local slug

  [[ -s "$portal/index.html" && ! -L "$portal/index.html" ]] || return 1
  for slug in dashboard entry admin; do
    [[ -s "$portal/$slug/index.html" && ! -L "$portal/$slug/index.html" ]] || return 1
  done
}

is_empty_directory() {
  local directory="$1"
  local entries

  entries="$(
    shopt -s nullglob dotglob
    local items=("$directory"/*)
    printf '%s' "${#items[@]}"
  )"
  [[ "$entries" == "0" ]]
}

validate_deploy_destination() {
  local caller_dir
  local deploy_parent_input
  local deploy_name
  local protected
  local home_dir=""

  caller_dir="$(pwd -P)"
  [[ -n "$DEPLOY_INPUT" ]] || fail "WEB_DEPLOY_DIR must name a dedicated output directory."
  [[ "$DEPLOY_INPUT" != */ ]] || fail "WEB_DEPLOY_DIR must not be a filesystem root or end with '/'."

  if [[ "$DEPLOY_INPUT" == /* ]]; then
    DEPLOY_PATH="$DEPLOY_INPUT"
  else
    DEPLOY_PATH="$caller_dir/$DEPLOY_INPUT"
  fi

  case "$DEPLOY_PATH/" in
    *"//"*|*"/./"*|*"/../"*)
      fail "WEB_DEPLOY_DIR must be a normalized path without empty, '.' or '..' components."
      ;;
  esac

  has_symlink_component "$DEPLOY_PATH" &&
    fail "WEB_DEPLOY_DIR must not contain symlink components."

  deploy_parent_input="${DEPLOY_PATH%/*}"
  deploy_name="${DEPLOY_PATH##*/}"
  [[ -n "$deploy_parent_input" ]] || deploy_parent_input="/"
  [[ -n "$deploy_name" && "$deploy_name" != "." && "$deploy_name" != ".." ]] ||
    fail "WEB_DEPLOY_DIR must name a dedicated output directory."
  [[ -d "$deploy_parent_input" ]] || fail "WEB_DEPLOY_DIR parent must already exist."

  DEPLOY_PARENT="$(cd "$deploy_parent_input" && pwd -P)"
  DEPLOY_NAME="$deploy_name"
  DEPLOY_DIR="$DEPLOY_PARENT/$DEPLOY_NAME"

  if [[ -n "${HOME:-}" && -d "$HOME" ]]; then
    home_dir="$(cd "$HOME" && pwd -P)"
  fi
  for protected in "/" "$ROOT" "$home_dir"; do
    [[ -n "$protected" ]] || continue
    if is_same_or_ancestor "$DEPLOY_DIR" "$protected"; then
      fail "Refusing unsafe WEB_DEPLOY_DIR: $DEPLOY_DIR"
    fi
  done

  if [[ -e "$DEPLOY_DIR" || -L "$DEPLOY_DIR" ]]; then
    [[ -d "$DEPLOY_DIR" && ! -L "$DEPLOY_DIR" ]] ||
      fail "WEB_DEPLOY_DIR must be a real directory, not a file or symlink."

    if is_empty_directory "$DEPLOY_DIR"; then
      return
    fi
    if [[ -f "$DEPLOY_DIR/$OUTPUT_MARKER" && ! -L "$DEPLOY_DIR/$OUTPUT_MARKER" ]] &&
      [[ "$(cat "$DEPLOY_DIR/$OUTPUT_MARKER")" == "smart-meters-web-output-v1" ]]; then
      return
    fi
    is_complete_portal "$DEPLOY_DIR" ||
      fail "Existing WEB_DEPLOY_DIR is not an empty or recognized Smart Meters web output directory."
  fi
}

cleanup_generated_dir() {
  local path="$1"
  [[ -n "$path" ]] || return 0
  [[ "$path" == "$DEPLOY_PARENT/.${DEPLOY_NAME}.stage."* ||
     "$path" == "$DEPLOY_PARENT/.${DEPLOY_NAME}.backup."* ]] || return 0
  [[ -d "$path" && ! -L "$path" ]] || return 0
  rm -rf -- "$path"
}

cleanup_work_dirs() {
  cleanup_generated_dir "$STAGING_DIR" || true

  if [[ -n "$BACKUP_DIR" && -d "$BACKUP_DIR" && ! -L "$BACKUP_DIR" ]]; then
    if [[ -e "$BACKUP_DIR/previous" && ! -e "$DEPLOY_DIR" ]]; then
      mv -- "$BACKUP_DIR/previous" "$DEPLOY_DIR" ||
        echo "Error: could not restore the previous portal from $BACKUP_DIR/previous" >&2
    fi
    if [[ ! -e "$BACKUP_DIR/previous" || -e "$DEPLOY_DIR" ]]; then
      cleanup_generated_dir "$BACKUP_DIR" || true
    fi
  fi
}

validate_deploy_destination
trap cleanup_work_dirs EXIT

SUPABASE_URL="${SUPABASE_URL:-}"
SUPABASE_ANON_KEY="${SUPABASE_ANON_KEY:-}"
APP_ENV="${APP_ENV:-production}"

if [[ -z "$SUPABASE_URL" || -z "$SUPABASE_ANON_KEY" ]]; then
  echo "Set SUPABASE_URL and SUPABASE_ANON_KEY before building web apps." >&2
  exit 1
fi

# GITHUB_* are only set inside Actions; default them so the script also runs
# locally under `set -u`.
REPO_NAME="${GITHUB_REPOSITORY_NAME:-${GITHUB_REPOSITORY:-smart-meters-platform}}"
REPO_NAME="${REPO_NAME##*/}"
REPO_NAME="${REPO_NAME:-smart-meters-platform}"
PAGES_BASE="${GITHUB_PAGES_BASE:-https://${GITHUB_REPOSITORY_OWNER:-example}.github.io}"

# Base path the apps are served under.
#
# On a custom domain the site is the origin root, so the prefix must be empty
# and each app resolves at /dashboard/, /entry/, /admin/. On the project Pages
# URL the site lives under /<repo>/, which is the default kept here so an
# unconfigured build still behaves exactly as before.
#
# Set WEB_BASE_HREF="" (or "/") for a root-served custom domain.
if [[ -n "${WEB_BASE_HREF+x}" ]]; then
  BASE_HREF="${WEB_BASE_HREF%/}"        # tolerate a trailing slash
else
  BASE_HREF="/${REPO_NAME}"
fi

# Written into the published output so GitHub Pages keeps the custom domain.
# peaceiris/actions-gh-pages force-pushes the publish directory, so a CNAME
# created from the repository settings alone would be wiped on the next deploy.
PAGES_CNAME="${PAGES_CNAME:-}"
WEB_DASHBOARD_URL="${WEB_DASHBOARD_URL:-${PAGES_BASE}${BASE_HREF}/dashboard/}"
WEB_ENTRY_URL="${WEB_ENTRY_URL:-${PAGES_BASE}${BASE_HREF}/entry/}"
WEB_ADMIN_URL="${WEB_ADMIN_URL:-${PAGES_BASE}${BASE_HREF}/admin/}"

DART_DEFINES=(
  --dart-define=SUPABASE_URL="$SUPABASE_URL"
  --dart-define=SUPABASE_ANON_KEY="$SUPABASE_ANON_KEY"
  --dart-define=APP_ENV="$APP_ENV"
  --dart-define=SMART_METERS_PRODUCTION_PROJECT_REF="${SMART_METERS_PRODUCTION_PROJECT_REF:-}"
  --dart-define=SMART_METERS_PRODUCTION_SUPABASE_URL="${SMART_METERS_PRODUCTION_SUPABASE_URL:-}"
  --dart-define=WEB_DASHBOARD_URL="$WEB_DASHBOARD_URL"
  --dart-define=WEB_ENTRY_URL="$WEB_ENTRY_URL"
  --dart-define=WEB_ADMIN_URL="$WEB_ADMIN_URL"
)

STAGING_DIR="$(mktemp -d "$DEPLOY_PARENT/.${DEPLOY_NAME}.stage.XXXXXX")"
printf '%s\n' 'smart-meters-web-output-v1' >"$STAGING_DIR/$OUTPUT_MARKER"

if [[ -n "$PAGES_CNAME" ]]; then
  printf '%s\n' "$PAGES_CNAME" >"$STAGING_DIR/CNAME"
  echo "CNAME: $PAGES_CNAME"
fi

build_app() {
  local folder="$1"
  local slug="$2"
  local title="$3"

  echo "=== Building web: $title ==="
  cd "$ROOT/apps/$folder"
  flutter pub get
  flutter build web --release --no-wasm-dry-run \
    --base-href="${BASE_HREF}/${slug}/" \
    "${DART_DEFINES[@]}"
  mkdir -p "$STAGING_DIR/$slug"
  cp -R build/web/. "$STAGING_DIR/$slug/"
}

build_app dashboard_app dashboard "Smart Meters Dashboard"
build_app entry_app entry "Smart Meters Entry"
build_app admin_app admin "Smart Meters Admin"

# Polished portal (intro + apps gateway + downloads).
PORTAL_DIR="$ROOT/web_portal"
if [[ -d "$PORTAL_DIR" ]]; then
  # Copy portal shell without clobbering Flutter app folders.
  # Exclude binary downloads/ (APKs/zips) — they exceed GitHub Pages soft
  # limits. Android APKs are published via GitHub Releases instead.
  rsync -a --exclude 'dashboard' --exclude 'entry' --exclude 'admin' \
    --exclude 'downloads' "$PORTAL_DIR/" "$STAGING_DIR/"
else
  cat >"$STAGING_DIR/index.html" <<EOF
<!DOCTYPE html>
<html lang="ar" dir="rtl">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1" />
  <title>Smart Meters Platform</title>
  <style>
    :root { color-scheme: light dark; font-family: system-ui, sans-serif; }
    body { margin: 0; min-height: 100vh; display: grid; place-items: center; background: #0f1419; color: #e8edf5; }
    main { width: min(720px, 92vw); padding: 2rem; }
    h1 { margin: 0 0 0.5rem; font-size: 1.75rem; }
    p { opacity: 0.85; line-height: 1.6; }
    .grid { display: grid; gap: 1rem; margin-top: 1.5rem; }
  </style>
</head>
<body>
  <main>
    <h1>منصة العدادات الذكية</h1>
    <p>اختر التطبيق للمتابعة. جميع الصفحات متصلة بـ Supabase staging وتدعم الانتقال بين العرض والإدخال والإدارة.</p>
    <div class="grid">
      <a href="./dashboard/">لوحة العرض (Dashboard)</a>
      <a href="./entry/">إدخال القراءات (Entry)</a>
      <a href="./admin/">الإدارة (Admin)</a>
    </div>
  </main>
</body>
</html>
EOF
fi

is_complete_portal "$STAGING_DIR" ||
  fail "Staged portal is incomplete; root and all three app indexes are required."

if [[ -n "$(find "$STAGING_DIR" -type l -print)" ]]; then
  fail "Staged portal contains symlinks and will not be published."
fi

for slug in dashboard entry admin; do
  grep -Fq "href=\"./$slug/\"" "$STAGING_DIR/index.html" ||
    fail "Staged portal index is missing the $slug app link."
  grep -Fq "<base href=\"${BASE_HREF}/${slug}/\">" "$STAGING_DIR/$slug/index.html" ||
    fail "Staged $slug index has an invalid base href."
done

if [[ -n "$PAGES_CNAME" ]] &&
   [[ ! -f "$STAGING_DIR/CNAME" || "$(cat "$STAGING_DIR/CNAME")" != "$PAGES_CNAME" ]]; then
  fail "Staged portal CNAME is missing or invalid."
fi

BACKUP_DIR="$(mktemp -d "$DEPLOY_PARENT/.${DEPLOY_NAME}.backup.XXXXXX")"
if [[ -e "$DEPLOY_DIR" ]]; then
  mv -- "$DEPLOY_DIR" "$BACKUP_DIR/previous"
fi

if ! mv -- "$STAGING_DIR" "$DEPLOY_DIR"; then
  if [[ -e "$BACKUP_DIR/previous" && ! -e "$DEPLOY_DIR" ]]; then
    mv -- "$BACKUP_DIR/previous" "$DEPLOY_DIR" || true
  fi
  fail "Could not publish the staged web portal."
fi
STAGING_DIR=""
cleanup_generated_dir "$BACKUP_DIR"
BACKUP_DIR=""

echo "Web bundle ready at: $DEPLOY_DIR"
echo "Dashboard: $WEB_DASHBOARD_URL"
echo "Entry:     $WEB_ENTRY_URL"
echo "Admin:     $WEB_ADMIN_URL"
