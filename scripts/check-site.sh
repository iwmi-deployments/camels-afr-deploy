#!/usr/bin/env bash
#
# check-site.sh TARGET SITE_URL MANIFEST
#
# Post-deploy checks of the shell through CloudFront:
#   1. SITE_URL/ serves exactly the index.html just published (sha256 equals
#      MANIFEST's entry); retried 6 times, SITE_RETRY_SECONDS apart (default 10);
#   2. one hashed asset from MANIFEST (_next/static/...) serves with its sha256;
#   3. security headers on /: X-Content-Type-Options nosniff,
#      Strict-Transport-Security, and X-Frame-Options or a CSP frame-ancestors;
#   4. staging only: noindex, as an X-Robots-Tag header or a robots meta tag
#      (public-preview rule STG-04).
# Prints "site: ok", or "site: FAIL <code>" and exits 1.

fail() {
  printf 'site: FAIL %s\n' "$1"
  exit 1
}

[ "$#" -eq 3 ] || fail usage
TARGET=$1
SITE_URL=$2
MANIFEST=$3
case "$TARGET" in staging | production) ;; *) fail usage ;; esac
bash "$(dirname "$0")/check-url.sh" "$SITE_URL" >/dev/null || fail url-invalid
[ -s "$MANIFEST" ] || fail no-manifest

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
want() { awk -v p="$1" '{ h = $1; sub(/^[^ ]+  /, ""); if ($0 == p) { print h; exit } }' "$MANIFEST"; }
WANT_INDEX=$(want index.html)
[ -n "$WANT_INDEX" ] || fail no-index-in-manifest

OK=0
for attempt in 1 2 3 4 5 6; do
  if curl -fsS --proto '=https' -D "$TMP/headers" -o "$TMP/index.html" "$SITE_URL/" 2>/dev/null; then
    GOT=$(sha256sum < "$TMP/index.html")
    if [ "${GOT%% *}" = "$WANT_INDEX" ]; then OK=1; break; fi
  fi
  [ "$attempt" -eq 6 ] || sleep "${SITE_RETRY_SECONDS:-10}"
done
[ "$OK" -eq 1 ] || fail index-not-served

ASSET=$(awk '{ sub(/^[^ ]+  /, ""); if ($0 ~ /^_next\/static\//) { print; exit } }' "$MANIFEST")
if [ -n "$ASSET" ]; then
  GOT=$(curl -fsS --proto '=https' "$SITE_URL/$ASSET" 2>/dev/null | sha256sum)
  [ "${GOT%% *}" = "$(want "$ASSET")" ] || fail asset-not-served
fi

H=$(tr '[:upper:]' '[:lower:]' < "$TMP/headers" | tr -d '\r')
grep -q '^x-content-type-options: *nosniff' <<<"$H" || fail header-nosniff
grep -q '^strict-transport-security: ' <<<"$H" || fail header-hsts
grep -q '^x-frame-options: ' <<<"$H" || grep -q '^content-security-policy: .*frame-ancestors' <<<"$H" \
  || fail header-frame

if [ "$TARGET" = "staging" ]; then
  grep -q '^x-robots-tag: .*noindex' <<<"$H" \
    || grep -Eqi '<meta[^>]+name="robots"[^>]+noindex' "$TMP/index.html" \
    || fail staging-not-noindex
fi

printf 'site: ok\n'
exit 0
