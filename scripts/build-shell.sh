#!/usr/bin/env bash
#
# build-shell.sh SRC TARGET OUT
#
# Builds the rendering application (SRC/platform/web, Next.js static export)
# for TARGET and copies the export to OUT. Runs in the build job, which holds
# no AWS credential and cannot request one (no id-token permission).
# Staging builds get NEXT_PUBLIC_RELEASE_STAGE=preview: the app must then show
# the preview banner and emit noindex (STG-04); check-site.sh refuses a
# staging site without noindex.
# Prints "stage <name>: ok|FAIL" lines (logs stay on the runner) and
# "build: ok" or "build: FAIL <code>".

fail() {
  printf 'build: FAIL %s\n' "$1"
  exit 1
}

[ "$#" -eq 3 ] || fail usage
SRC=$1
TARGET=$2
OUT=$3
QUIET="$(cd "$(dirname "$0")" && pwd)/quiet.sh"
WEB="$SRC/platform/web"

case "$TARGET" in
  staging) STAGE=preview ;;
  production) STAGE= ;;
  *) fail usage ;;
esac

[ -f "$WEB/package-lock.json" ] || fail no-web-app
[ ! -e "$OUT" ] || fail out-exists

export NEXT_TELEMETRY_DISABLED=1
export NEXT_PUBLIC_RELEASE_STAGE="$STAGE"

(cd "$WEB" && bash "$QUIET" web-install npm ci --ignore-scripts --no-audit --no-fund) || fail install
(cd "$WEB" && bash "$QUIET" web-build npm run build) || fail build
# The source's own export-purity gate (spec section 3): no server runtime.
(cd "$SRC" && bash "$QUIET" verify-static-export node platform/ci/verify-static-export.mjs) || fail not-static
[ -d "$WEB/out" ] || fail no-export
cp -R "$WEB/out" "$OUT" || fail copy

printf 'build: ok\n'
exit 0
