#!/usr/bin/env bash
#
# publish-data.sh TARGET VERSION DIR MANIFEST
#
# Create-only upload of one data release: every file listed in MANIFEST
# (check-files.sh data output, relative to DIR) goes to
#   <prefix>releases/VERSION/data/<path>     (prefix: "" production, "staging/" staging)
# and MANIFEST itself to releases/VERSION/data/MANIFEST.sha256. Each PutObject
# carries If-None-Match: * (S3 conditional write), and the release role's IAM
# policy refuses a PutObject under releases/ without it, so an existing object
# is never overwritten. An object that already exists (HTTP 412) is counted
# and left alone. verify-cdn.sh then proves every object's bytes match
# MANIFEST, so a rerun after a partial upload resumes, and a conflicting older
# object stops the run before the pointer moves.
# ponytail: single PutObject per file (5 GB limit); switch to a conditional
# multipart upload when a release holds bigger files.
#
# Env: S3_BUCKET, AWS_REGION; AWS credentials from the OIDC role.
# Prints "data: uploaded <n>, existing <m>" or "data: FAIL <code>".

fail() {
  printf 'data: FAIL %s\n' "$1"
  exit 1
}

[ "$#" -eq 4 ] || fail usage
TARGET=$1
VERSION=$2
DIR=$3
MANIFEST=$4

case "$TARGET" in
  production) PREFIX= ;;
  staging) PREFIX=staging/ ;;
  *) fail usage ;;
esac
[[ "$VERSION" =~ ^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$ ]] || fail version-invalid
[ -s "$MANIFEST" ] || fail no-manifest
BASE="${PREFIX}releases/$VERSION/data"
ERR=$(mktemp)
trap 'rm -f "$ERR"' EXIT

content_type() {
  case "$1" in
    *.json) printf 'application/json' ;;
    *.parquet) printf 'application/vnd.apache.parquet' ;;
    *.pmtiles) printf 'application/vnd.pmtiles' ;;
    *.csv) printf 'text/csv; charset=utf-8' ;;
    *.md | *.mdx) printf 'text/markdown; charset=utf-8' ;;
    *.sha256 | *.txt) printf 'text/plain; charset=utf-8' ;;
    *.zip) printf 'application/zip' ;;
    *) printf 'application/octet-stream' ;;
  esac
}

UPLOADED=0
EXISTING=0
put() {
  # $1 local file, $2 key
  if aws s3api put-object --bucket "$S3_BUCKET" --key "$2" --body "$1" --if-none-match '*' \
    --content-type "$(content_type "$2")" --cache-control 'public, max-age=31536000, immutable' \
    >/dev/null 2>"$ERR"; then
    UPLOADED=$((UPLOADED + 1))
  elif grep -q 'PreconditionFailed' "$ERR"; then
    EXISTING=$((EXISTING + 1))
  else
    fail put-object
  fi
}

while IFS= read -r LINE; do
  P=${LINE#*  }
  if [ -z "$P" ] || [ "$P" = "$LINE" ]; then fail manifest-invalid; fi
  [ -f "$DIR/$P" ] || fail manifest-invalid
  put "$DIR/$P" "$BASE/$P"
done < "$MANIFEST"
put "$MANIFEST" "$BASE/MANIFEST.sha256"

printf 'data: uploaded %s, existing %s\n' "$UPLOADED" "$EXISTING"
exit 0
