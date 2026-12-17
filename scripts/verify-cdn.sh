#!/usr/bin/env bash
#
# verify-cdn.sh SITE_URL VERSION MANIFEST
#
# Post-upload verification through CloudFront, before the pointer moves: every
# file in MANIFEST, and MANIFEST itself, is fetched from
#   SITE_URL/releases/VERSION/data/<path>
# (the staging distribution's origin path is /staging, so no prefix here) and
# its sha256 must equal the manifest's. Prints "cdn: ok (<n>)", or one
# "mismatch: <path>" line per failure (paths only, at most 20) then
# "cdn: FAIL <n>-mismatched", and exits 1.
# ponytail: sequential GETs count against the plan's transfer allowance; fine
# for today's snapshot sizes, revisit (HEAD + S3 checksums) for multi-GB releases.

fail() {
  printf 'cdn: FAIL %s\n' "$1"
  exit 1
}

[ "$#" -eq 3 ] || fail usage
SITE_URL=$1
VERSION=$2
MANIFEST=$3
bash "$(dirname "$0")/check-url.sh" "$SITE_URL" >/dev/null || fail url-invalid
[[ "$VERSION" =~ ^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$ ]] || fail version-invalid
[ -s "$MANIFEST" ] || fail no-manifest

BASE="$SITE_URL/releases/$VERSION/data"
remote_sha() {
  local s
  s=$(curl -fsS --proto '=https' --retry 3 --retry-delay 5 "$1" 2>/dev/null | sha256sum) || return 1
  printf '%s' "${s%% *}"
}

BAD=0
N=0
check() {
  # $1 expected sha256, $2 path
  N=$((N + 1))
  if [ "$(remote_sha "$BASE/$2")" != "$1" ]; then
    BAD=$((BAD + 1))
    [ "$BAD" -gt 20 ] || printf 'mismatch: %s\n' "$2"
  fi
}

while IFS= read -r LINE; do
  check "${LINE%%  *}" "${LINE#*  }"
done < "$MANIFEST"
LOCAL=$(sha256sum < "$MANIFEST")
check "${LOCAL%% *}" MANIFEST.sha256

[ "$BAD" -eq 0 ] || fail "$BAD-mismatched"
printf 'cdn: ok (%s)\n' "$N"
exit 0
