#!/usr/bin/env bash
#
# publish-shell.sh TARGET DIR
#
# Uploads the checked static export DIR (check-files.sh shell has passed) to
# the TARGET root of S3_BUCKET: "" for production, "staging/" for staging.
# Order: hashed assets (_next/static/, immutable), then every other file
# (revalidate on each request), then index.html last, so no page ever
# references an asset that is not there yet. Nothing is deleted: old hashed
# assets stay for clients holding old HTML, and data prefixes are never touched.
# Then invalidates only /, /index.html and /sw.js on CLOUDFRONT_DISTRIBUTION_ID
# and waits for it. Other HTML is uploaded with max-age=0, so it needs no
# invalidation.
# ponytail: no --delete; orphaned hashed assets accumulate (a few MB per
# release). Add a reviewed cleanup job for _next/static/ if storage matters.
#
# Env: S3_BUCKET, AWS_REGION, CLOUDFRONT_DISTRIBUTION_ID (check-config.sh has
# checked them); AWS credentials from the OIDC role.
# Prints "stage <name>: ok|FAIL" lines and "publish: ok" or "publish: FAIL <code>".

fail() {
  printf 'publish: FAIL %s\n' "$1"
  exit 1
}

[ "$#" -eq 2 ] || fail usage
TARGET=$1
DIR=$2
QUIET="$(cd "$(dirname "$0")" && pwd)/quiet.sh"

case "$TARGET" in
  production) PREFIX= ;;
  staging) PREFIX=staging/ ;;
  *) fail usage ;;
esac
[ -f "$DIR/index.html" ] || fail no-index
DEST="s3://$S3_BUCKET/$PREFIX"
IMMUTABLE='public, max-age=31536000, immutable'
REVALIDATE='public, max-age=0, must-revalidate'

if [ -d "$DIR/_next/static" ]; then
  bash "$QUIET" upload-assets aws s3 cp "$DIR/_next/static" "${DEST}_next/static" \
    --recursive --only-show-errors --no-follow-symlinks --cache-control "$IMMUTABLE" || fail upload-assets
fi
bash "$QUIET" upload-pages aws s3 cp "$DIR" "$DEST" --recursive --only-show-errors --no-follow-symlinks \
  --exclude '_next/static/*' --exclude 'index.html' --cache-control "$REVALIDATE" || fail upload-pages
bash "$QUIET" upload-index aws s3 cp "$DIR/index.html" "${DEST}index.html" --only-show-errors \
  --content-type 'text/html; charset=utf-8' --cache-control "$REVALIDATE" || fail upload-index

INV_FILE="${RUNNER_TEMP:-$(mktemp -d)}/invalidation-id"
# shellcheck disable=SC2016 # expanded by the inner bash
bash "$QUIET" invalidate bash -c 'out=$1; shift; "$@" > "$out"' _ "$INV_FILE" \
  aws cloudfront create-invalidation --distribution-id "$CLOUDFRONT_DISTRIBUTION_ID" \
  --paths / /index.html /sw.js --query Invalidation.Id --output text || fail invalidate
INV_ID=$(tr -d '[:space:]' < "$INV_FILE")
[[ "$INV_ID" =~ ^[A-Z0-9]+$ ]] || fail invalidate
bash "$QUIET" invalidate-wait aws cloudfront wait invalidation-completed \
  --distribution-id "$CLOUDFRONT_DISTRIBUTION_ID" --id "$INV_ID" || fail invalidate-wait

printf 'publish: ok\n'
exit 0
