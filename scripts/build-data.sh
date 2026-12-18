#!/usr/bin/env bash
#
# build-data.sh SRC SNAPSHOT_DIR VERSION TARGET OUT
#
# Prepares one data release from the fetched, verified source SRC:
#   - SNAPSHOT_DIR (from the allow-list) is a relative path inside SRC, with no
#     "..", that resolves to a real directory inside SRC;
#   - the source's own validators accept it (platform/tools/validate-snapshot.mjs
#     and validate-narrative.mjs: schema, component hashes, narrative);
#   - snapshot.json release.version equals VERSION (the allow-listed version);
#   - production refuses a snapshot marked "synthetic": true.
# Then copies the snapshot to OUT. Runs in the build job (no AWS credential).
# Prints "data-build: ok" or "data-build: FAIL <code>".

fail() {
  printf 'data-build: FAIL %s\n' "$1"
  exit 1
}

[ "$#" -eq 5 ] || fail usage
SRC=$1
SNAP=$2
VERSION=$3
TARGET=$4
OUT=$5
QUIET="$(cd "$(dirname "$0")" && pwd)/quiet.sh"

case "$TARGET" in staging | production) ;; *) fail usage ;; esac
[[ "$VERSION" =~ ^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$ ]] || fail version-invalid
[[ "$SNAP" =~ ^[A-Za-z0-9._-]+(/[A-Za-z0-9._-]+)*$ ]] || fail snapshot-dir-invalid
[[ "/$SNAP/" != */../* && "/$SNAP/" != */./* ]] || fail snapshot-dir-invalid
[ ! -e "$OUT" ] || fail out-exists

SRC_REAL=$(cd "$SRC" && pwd -P) || fail no-source
if [ ! -d "$SRC/$SNAP" ] || [ -L "$SRC/$SNAP" ]; then fail snapshot-dir-missing; fi
SNAP_REAL=$(cd "$SRC/$SNAP" && pwd -P) || fail snapshot-dir-missing
case "$SNAP_REAL/" in "$SRC_REAL"/*) ;; *) fail snapshot-dir-outside ;; esac

(cd "$SRC/platform/tools" && bash "$QUIET" tools-install npm ci --ignore-scripts --no-audit --no-fund) || fail install
(cd "$SRC" && bash "$QUIET" validate-snapshot node platform/tools/validate-snapshot.mjs "$SNAP") || fail snapshot-invalid
(cd "$SRC" && bash "$QUIET" validate-narrative node platform/tools/validate-narrative.mjs "$SNAP") || fail narrative-invalid

GOT=$(jq -r '.release.version // empty' "$SNAP_REAL/snapshot.json" 2>/dev/null)
[ "$GOT" = "$VERSION" ] || fail version-mismatch
if [ "$TARGET" = "production" ] \
  && [ "$(jq -r '.release.synthetic // false' "$SNAP_REAL/snapshot.json" 2>/dev/null)" != "false" ]; then
  fail synthetic-in-production
fi

mkdir -p "$(dirname "$OUT")" || fail copy
cp -R "$SNAP_REAL" "$OUT" || fail copy
printf 'data-build: ok\n'
exit 0
