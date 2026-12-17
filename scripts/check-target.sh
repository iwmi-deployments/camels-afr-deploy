#!/usr/bin/env bash
#
# check-target.sh LANE TARGET TAG
#
# Refuses a tag that may not go to TARGET on LANE, before any credential is used:
#   - LANE must be "shell" or "data", TARGET "production" or "staging",
#     else "verify: FAIL invalid-target";
#   - staging needs STAGING_ENABLED=true (repository variable), else
#     "verify: FAIL staging-not-configured";
#   - the data lane needs TARGET listed in RELEASE_LANE_TARGETS (repository
#     variable, space-separated, e.g. "staging" before gate G8 and
#     "staging production" after it), else "verify: FAIL release-lane-disabled";
#   - production takes only plain vX.Y.Z tags and staging only vX.Y.Z-rc.N
#     tags, else "verify: FAIL tag-not-for-target".
# Prints exactly "target: ok" and exits 0 on success.

fail() {
  printf 'verify: FAIL %s\n' "$1"
  exit 1
}

[ "$#" -eq 3 ] || fail invalid-target
LANE=$1
TARGET=$2
TAG=$3

case "$LANE" in
  shell | data) ;;
  *) fail invalid-target ;;
esac

case "$TARGET" in
  production) TAG_RE='^v[0-9]+\.[0-9]+\.[0-9]+$' ;;
  staging)
    [ "${STAGING_ENABLED:-}" = "true" ] || fail staging-not-configured
    TAG_RE='^v[0-9]+\.[0-9]+\.[0-9]+-rc\.[0-9]+$'
    ;;
  *) fail invalid-target ;;
esac

if [ "$LANE" = "data" ]; then
  case " ${RELEASE_LANE_TARGETS:-} " in
    *" $TARGET "*) ;;
    *) fail release-lane-disabled ;;
  esac
fi

[[ "$TAG" =~ $TAG_RE ]] || fail tag-not-for-target

printf 'target: ok\n'
exit 0
