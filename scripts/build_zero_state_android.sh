#!/usr/bin/env bash
# Build the three Smart Meters zero-state Android App Bundles.
# This script is deliberately fail-closed: it never sources .env.local and it
# requires an exact allowlisted Production Supabase project plus release signing.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ENV_FILE="${ZERO_STATE_ENV_FILE:-$ROOT/.env.production.local}"
VERSION_NAME="1.0.0"
VERSION_CODE="11"

if [[ ! -f "$ENV_FILE" ]]; then
  echo "Missing production environment file: $ENV_FILE" >&2
  echo "Copy .env.production.example to .env.production.local and fill it from the dedicated Smart Meters Production project." >&2
  exit 1
fi

set -a
# shellcheck disable=SC1090
source "$ENV_FILE"
set +a

if [[ -z "${SUPABASE_URL:-}" || -z "${SUPABASE_ANON_KEY:-}" ]]; then
  echo "SUPABASE_URL and SUPABASE_ANON_KEY are required." >&2
  exit 1
fi
if [[ "${APP_ENV:-}" != "production" ]]; then
  echo "APP_ENV must be exactly production for a zero-state release." >&2
  exit 1
fi
if [[ -z "${SMART_METERS_PRODUCTION_PROJECT_REF:-}" ]]; then
  echo "SMART_METERS_PRODUCTION_PROJECT_REF is required for Production." >&2
  exit 1
fi

python3 - "$SUPABASE_URL" "$SMART_METERS_PRODUCTION_PROJECT_REF" <<'PY'
import re
import sys
from urllib.parse import urlparse

url = sys.argv[1].strip()
expected = sys.argv[2].strip().lower()
known_nonprod = {
    "iqcxgtpcfhoapnklxdyl",
    "xhdpyiklhouqwrtdwztn",
}

if not re.fullmatch(r"[a-z0-9]{20}", expected):
    raise SystemExit(
        "Refusing zero-state release: invalid SMART_METERS_PRODUCTION_PROJECT_REF."
    )
if expected in known_nonprod:
    raise SystemExit(
        "Refusing zero-state release: a known non-production project is allowlisted."
    )

parsed = urlparse(url)
host = (parsed.hostname or "").lower()
expected_host = f"{expected}.supabase.co"
if (
    parsed.scheme.lower() != "https"
    or parsed.username is not None
    or parsed.password is not None
    or parsed.query
    or parsed.fragment
    or host != expected_host
):
    raise SystemExit(
        "Refusing zero-state release: SUPABASE_URL does not match the exact "
        "allowlisted Production Supabase project."
    )
PY

python3 "$ROOT/scripts/check_zero_state_release.py"

APPS=(entry_app admin_app dashboard_app)
for app in "${APPS[@]}"; do
  key_properties="$ROOT/apps/$app/android/key.properties"
  if [[ ! -f "$key_properties" ]]; then
    echo "Missing release signing file: $key_properties" >&2
    exit 1
  fi
done

OUT="$ROOT/dist/zero-state/android"
rm -rf "$OUT"
mkdir -p "$OUT"

for app in "${APPS[@]}"; do
  echo "=== Building $app $VERSION_NAME+$VERSION_CODE ==="
  pushd "$ROOT/apps/$app" >/dev/null
  flutter pub get
  flutter build appbundle --release \
    --build-name="$VERSION_NAME" \
    --build-number="$VERSION_CODE" \
    --dart-define=SUPABASE_URL="$SUPABASE_URL" \
    --dart-define=SUPABASE_ANON_KEY="$SUPABASE_ANON_KEY" \
    --dart-define=SMART_METERS_PRODUCTION_PROJECT_REF="$SMART_METERS_PRODUCTION_PROJECT_REF" \
    --dart-define=APP_ENV=production
  src="build/app/outputs/bundle/release/app-release.aab"
  dst="$OUT/$app-$VERSION_NAME+$VERSION_CODE.aab"
  cp "$src" "$dst"
  shasum -a 256 "$dst"
  popd >/dev/null
done

echo "ZERO_STATE_ANDROID_BUILD=PASS"
echo "Artifacts: $OUT"
