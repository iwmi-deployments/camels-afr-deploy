#!/usr/bin/env bash
#
# check-files.sh LANE DIR MANIFEST
#
# Checks every file under DIR before anything is uploaded, and writes MANIFEST
# ("<sha256>  <path>" per file, sorted, in sha256sum -c format, relative to DIR).
#   - Only regular files and directories are allowed: a symlink, socket or
#     other special file fails.
#   - Every path segment uses only [A-Za-z0-9._$-], and "." and ".." are
#     refused.
#   - shell: each path must match a line of config/shell-paths.txt, and no
#     releases/ path may have a "data" segment (IAM denies releases/*/data/*
#     to the shell role).
#   - data: no path may have a "catalogue" segment (IAM denies
#     releases/*/catalogue/* to the release role).
#   - DIR must hold at least one file.
# Prints each refused path as "refused: <path>" (paths only; at most 20), then
# "files: FAIL <reason>" and exits 1. On success prints "files: ok (<n>)".

fail() {
  printf 'files: FAIL %s\n' "$1"
  exit 1
}

[ "$#" -eq 3 ] || fail usage
LANE=$1
DIR=$2
MANIFEST=$3
HERE=$(cd "$(dirname "$0")" && pwd)
PATTERNS="$HERE/../config/shell-paths.txt"

case "$LANE" in shell | data) ;; *) fail usage ;; esac
if [ ! -d "$DIR" ] || [ -L "$DIR" ]; then fail no-dir; fi

if [ -n "$(find "$DIR" -mindepth 1 ! -type f ! -type d -print -quit)" ]; then
  fail special-file
fi

LIST=$(cd "$DIR" && find . -type f | sed 's|^\./||' | LC_ALL=C sort)
[ -n "$LIST" ] || fail empty

PAT_FILE=$(mktemp)
trap 'rm -f "$PAT_FILE"' EXIT
grep -v -e '^#' -e '^$' "$PATTERNS" > "$PAT_FILE" || fail no-patterns

SEG_RE='^[A-Za-z0-9._$-]+$'
REFUSED=0
refuse() {
  REFUSED=$((REFUSED + 1))
  [ "$REFUSED" -gt 20 ] || printf 'refused: %s\n' "$1"
}

while IFS= read -r P; do
  OK=1
  IFS=/ read -r -a SEGS <<<"$P"
  for S in "${SEGS[@]}"; do
    if ! [[ "$S" =~ $SEG_RE ]] || [ "$S" = "." ] || [ "$S" = ".." ]; then OK=0; fi
  done
  if [ "$OK" -eq 1 ] && [ "$LANE" = "shell" ]; then
    grep -Eq -f "$PAT_FILE" <<<"$P" || OK=0
    [[ "$P" == releases/* && "/$P/" == */data/* ]] && OK=0
  fi
  if [ "$OK" -eq 1 ] && [ "$LANE" = "data" ]; then
    [[ "/$P/" == */catalogue/* ]] && OK=0
  fi
  [ "$OK" -eq 1 ] || refuse "$P"
done <<<"$LIST"

[ "$REFUSED" -eq 0 ] || fail "$REFUSED-not-allowed"

(cd "$DIR" && while IFS= read -r P; do sha256sum -- "$P"; done <<<"$LIST") > "$MANIFEST" || fail manifest
printf 'files: ok (%s)\n' "$(wc -l < "$MANIFEST" | tr -d ' ')"
exit 0
