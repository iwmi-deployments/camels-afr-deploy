#!/usr/bin/env bash
#
# check-config.sh NAME...
#
# Fail-closed configuration gate. Each NAME is an environment variable the job
# was given from a GitHub secret or variable. It checks that each one is set
# and well formed, and never prints a value. Each problem is one line:
#   config: FAIL NAME missing|invalid (see docs/SETUP.md)
# Exits 1 if any NAME fails, else prints "config: ok" and exits 0.

ARN_RE='^arn:aws:iam::[0-9]{12}:role/[A-Za-z0-9+=,.@_/-]+$'
BUCKET_RE='^[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]$'
REGION_RE='^[a-z]{2}(-[a-z]+)+-[0-9]$'
DIST_RE='^E[A-Z0-9]{7,20}$'
URL_RE='^https://[a-z0-9-]+(\.[a-z0-9-]+)+$'

[ "$#" -gt 0 ] || { printf 'config: FAIL no-names\n'; exit 1; }

BAD=0
for NAME in "$@"; do
  [[ "$NAME" =~ ^[A-Z_][A-Z0-9_]*$ ]] || { printf 'config: FAIL %s invalid-name\n' "$NAME"; BAD=1; continue; }
  VALUE=${!NAME:-}
  if [ -z "$VALUE" ]; then
    printf 'config: FAIL %s missing (see docs/SETUP.md)\n' "$NAME"
    BAD=1
    continue
  fi
  case "$NAME" in
    *_ROLE_ARN) RE=$ARN_RE ;;
    S3_BUCKET) RE=$BUCKET_RE ;;
    AWS_REGION) RE=$REGION_RE ;;
    CLOUDFRONT_DISTRIBUTION_ID) RE=$DIST_RE ;;
    SITE_URL) RE=$URL_RE ;;
    *) RE='' ;; # secrets such as SOURCE_DEPLOY_KEY: presence only
  esac
  if [ -n "$RE" ] && ! [[ "$VALUE" =~ $RE ]]; then
    printf 'config: FAIL %s invalid (see docs/SETUP.md)\n' "$NAME"
    BAD=1
  fi
done

[ "$BAD" -eq 0 ] || exit 1
printf 'config: ok\n'
exit 0
