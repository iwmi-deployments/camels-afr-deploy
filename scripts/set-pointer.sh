#!/usr/bin/env bash
#
# set-pointer.sh TARGET SITE_URL VERSION TAG COMMIT MANIFEST
#
# Moves the "latest" pointer, and runs only after verify-cdn.sh has passed.
# Writes <prefix>pointers/latest.json (prefix "" production, "staging/" staging):
#   {"version", "tag", "commit", "manifest_sha256", "published_at"}
# with Cache-Control no-cache, then reads it back through CloudFront until it
# names VERSION (6 tries, POINTER_RETRY_SECONDS apart, default 10).
# Rolling back = running the release lane again for an older allow-listed
# release: its objects already exist (412) and verify, and the pointer moves back.
# Env: S3_BUCKET, AWS_REGION; AWS credentials from the OIDC role.
# Prints "pointer: ok" or "pointer: FAIL <code>".

fail() {
  printf 'pointer: FAIL %s\n' "$1"
  exit 1
}

[ "$#" -eq 6 ] || fail usage
TARGET=$1
SITE_URL=$2
VERSION=$3
TAG=$4
COMMIT=$5
MANIFEST=$6

case "$TARGET" in
  production) PREFIX= ;;
  staging) PREFIX=staging/ ;;
  *) fail usage ;;
esac
bash "$(dirname "$0")/check-url.sh" "$SITE_URL" >/dev/null || fail url-invalid
[[ "$VERSION" =~ ^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$ ]] || fail version-invalid
[[ "$COMMIT" =~ ^[0-9a-f]{40}$ ]] || fail commit-invalid
[ -s "$MANIFEST" ] || fail no-manifest

DOC=$(mktemp)
trap 'rm -f "$DOC"' EXIT
SUM=$(sha256sum < "$MANIFEST")
jq -n --arg v "$VERSION" --arg t "$TAG" --arg c "$COMMIT" --arg m "${SUM%% *}" \
  --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
  '{version: $v, tag: $t, commit: $c, manifest_sha256: $m, published_at: $at}' > "$DOC" || fail json

aws s3api put-object --bucket "$S3_BUCKET" --key "${PREFIX}pointers/latest.json" --body "$DOC" \
  --content-type application/json --cache-control 'no-cache' >/dev/null 2>&1 || fail put-object

for attempt in 1 2 3 4 5 6; do
  GOT=$(curl -fsS --proto '=https' "$SITE_URL/pointers/latest.json" 2>/dev/null | jq -r '.version // empty' 2>/dev/null)
  if [ "$GOT" = "$VERSION" ]; then
    printf 'pointer: ok\n'
    exit 0
  fi
  [ "$attempt" -eq 6 ] || sleep "${POINTER_RETRY_SECONDS:-10}"
done
fail not-served
