#!/usr/bin/env bash
#
# Offline tests for scripts/ and the workflow structure. Builds fixtures under
# mktemp -d and stubs aws and curl on PATH; nothing leaves the machine.
# Prints PASS/FAIL per case and exits non-zero if any case fails.

# shellcheck disable=SC2016 # literal ${{ }} and $d in patterns and fixture names
set -u

ROOT=$(cd "$(dirname "$0")/.." && pwd)
S="$ROOT/scripts"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
export CONTROLLER_TEST_MODE=1 SITE_RETRY_SECONDS=0 POINTER_RETRY_SECONDS=0

PASS=0
FAILS=0
ok() { printf 'PASS %s\n' "$1"; PASS=$((PASS + 1)); }
bad() { printf 'FAIL %s: %s\n' "$1" "$2"; FAILS=$((FAILS + 1)); }
# expect NAME EXPECTED_EXIT EXPECTED_LAST_LINE CMD...
expect() {
  local name=$1 want_exit=$2 want_out=$3
  shift 3
  OUT=$("$@" 2>&1)
  local got=$?
  local last
  last=$(printf '%s\n' "$OUT" | tail -n 1)
  if [ "$got" -eq "$want_exit" ] && [ "$last" = "$want_out" ]; then ok "$name"; else bad "$name" "exit $got, last line '$last'"; fi
}

# ---------------------------------------------------------------- stubs
mkdir -p "$WORK/bin" "$WORK/cdn"
cat > "$WORK/bin/aws" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$AWS_LOG"
if [ "$1 $2" = "s3api put-object" ]; then
  while [ "$#" -gt 0 ]; do
    case "$1" in --key) KEY=$2 ;; --body) BODY=$2 ;; esac
    shift
  done
  if [ -n "${AWS_412_KEY:-}" ] && [ "$KEY" = "$AWS_412_KEY" ]; then
    echo 'An error occurred (PreconditionFailed) when calling the PutObject operation' >&2; exit 254
  fi
  if [ -n "${AWS_FAIL_KEY:-}" ] && [ "$KEY" = "$AWS_FAIL_KEY" ]; then
    echo 'An error occurred (AccessDenied)' >&2; exit 254
  fi
  REL=${KEY#staging/}
  mkdir -p "$(dirname "$CDN_ROOT/$REL")"
  cp "$BODY" "$CDN_ROOT/$REL"
  exit 0
fi
[ "$1 $2" = "cloudfront create-invalidation" ] && { echo I2ABCDEF; exit 0; }
exit 0
STUB
cat > "$WORK/bin/curl" <<'STUB'
#!/usr/bin/env bash
HDR='' OUTF='' URL=''
while [ "$#" -gt 0 ]; do
  case "$1" in
    -D) HDR=$2; shift ;;
    -o) OUTF=$2; shift ;;
    https://*) URL=$1 ;;
  esac
  shift
done
P=${URL#https://*/}
[ "$P" = "$URL" ] && P=
case "$P" in '' | */) P="${P}index.html" ;; esac
[ -f "$CDN_ROOT/$P" ] || exit 22
[ -z "$HDR" ] || cp "$CURL_HEADERS" "$HDR"
if [ -n "$OUTF" ]; then cp "$CDN_ROOT/$P" "$OUTF"; else cat "$CDN_ROOT/$P"; fi
STUB
chmod +x "$WORK/bin/aws" "$WORK/bin/curl"
export PATH="$WORK/bin:$PATH" AWS_LOG="$WORK/aws.log" CDN_ROOT="$WORK/cdn" CURL_HEADERS="$WORK/headers"
export S3_BUCKET=example-bucket AWS_REGION=af-south-1 CLOUDFRONT_DISTRIBUTION_ID=E1EXAMPLE00
SITE=https://d111111abcdef8.cloudfront.net

# ---------------------------------------------------------------- check-target.sh
expect target-shell-staging 0 'target: ok' env STAGING_ENABLED=true bash "$S/check-target.sh" shell staging v1.0.0-rc.1
expect target-staging-off 1 'verify: FAIL staging-not-configured' env -u STAGING_ENABLED bash "$S/check-target.sh" shell staging v1.0.0-rc.1
expect target-prod-rc 1 'verify: FAIL tag-not-for-target' bash "$S/check-target.sh" shell production v1.0.0-rc.1
expect target-staging-plain 1 'verify: FAIL tag-not-for-target' env STAGING_ENABLED=true bash "$S/check-target.sh" shell staging v1.0.0
expect target-bad-lane 1 'verify: FAIL invalid-target' bash "$S/check-target.sh" web production v1.0.0
expect target-data-off 1 'verify: FAIL release-lane-disabled' env -u RELEASE_LANE_TARGETS bash "$S/check-target.sh" data production v1.0.0
expect target-data-pre-g8 1 'verify: FAIL release-lane-disabled' env RELEASE_LANE_TARGETS=staging bash "$S/check-target.sh" data production v1.0.0
expect target-data-substring 1 'verify: FAIL release-lane-disabled' env RELEASE_LANE_TARGETS=productions bash "$S/check-target.sh" data production v1.0.0
expect target-data-on 0 'target: ok' env STAGING_ENABLED=true RELEASE_LANE_TARGETS='staging production' bash "$S/check-target.sh" data staging v1.0.0-rc.2

# ---------------------------------------------------------------- check-config.sh
SENTINEL='sentinel-secret-value-9f8e7d'
expect config-missing 1 'config: FAIL SHELL_ROLE_ARN missing (see docs/SETUP.md)' env -u SHELL_ROLE_ARN bash "$S/check-config.sh" SHELL_ROLE_ARN
expect config-bad-arn 1 'config: FAIL SHELL_ROLE_ARN invalid (see docs/SETUP.md)' env SHELL_ROLE_ARN="$SENTINEL" bash "$S/check-config.sh" SHELL_ROLE_ARN
if printf '%s' "$OUT" | grep -q "$SENTINEL"; then bad config-no-echo 'value printed'; else ok config-no-echo; fi
expect config-ok 0 'config: ok' env SHELL_ROLE_ARN=arn:aws:iam::123456789012:role/camels-shell-staging \
  SITE_URL="$SITE" SOURCE_DEPLOY_KEY="$SENTINEL" bash "$S/check-config.sh" SHELL_ROLE_ARN S3_BUCKET AWS_REGION CLOUDFRONT_DISTRIBUTION_ID SITE_URL SOURCE_DEPLOY_KEY
expect config-bad-url 1 'config: FAIL SITE_URL invalid (see docs/SETUP.md)' env SITE_URL=https://x.example/path bash "$S/check-config.sh" SITE_URL
expect config-bad-dist 1 'config: FAIL CLOUDFRONT_DISTRIBUTION_ID invalid (see docs/SETUP.md)' env CLOUDFRONT_DISTRIBUTION_ID=d111111abcdef8 bash "$S/check-config.sh" CLOUDFRONT_DISTRIBUTION_ID

# ---------------------------------------------------------------- check-url.sh
expect url-ok 0 'url: ok' bash "$S/check-url.sh" "$SITE"
expect url-slash 1 'verify: FAIL production-url-invalid' bash "$S/check-url.sh" "$SITE/"
expect url-http 1 'verify: FAIL production-url-invalid' bash "$S/check-url.sh" http://example.org

# ---------------------------------------------------------------- verify-release.sh + fetch-source.sh
SRC="$WORK/source"
git init -q -b main "$SRC"
g() { git -C "$SRC" -c user.name=Fixture -c user.email=fixture -c tag.gpgSign=false -c commit.gpgSign=false "$@"; }
echo one > "$SRC/a" && g add a && g commit -q -m one && g tag -a v1.0.0 -m v1.0.0 && g tag v1.0.1
g checkout -q -b side && echo two > "$SRC/a" && g commit -q -am two && g tag -a v1.0.2 -m v1.0.2 && g checkout -q main
allow() { # file tag tagobj commit tree
  jq -n --arg t "$2" --arg o "$3" --arg c "$4" --arg r "$5" \
    '{source_repository: "acme/example", releases: {($t): {tag_object: $o, commit: $c, tree: $r}}}' > "$1"
}
entry() { allow "$WORK/allow-$1.json" "$1" "$(g rev-parse "refs/tags/$1")" "$(g rev-parse "$1^{commit}")" "$(g rev-parse "$1^{tree}")"; }
fetch() { # tag -> prints dest
  local d
  d=$(mktemp -d "$WORK/fetch.XXXXXX")
  rmdir "$d"
  SOURCE_REPOSITORY=acme/example FETCH_URL_OVERRIDE="$SRC" bash "$S/fetch-source.sh" "$WORK/allow-$1.json" "$1" "$d" >/dev/null 2>&1
  printf '%s' "$d"
}
entry v1.0.0
expect allow-lookup 0 'allowlist: ok' bash "$S/verify-release.sh" "$WORK/allow-v1.0.0.json" v1.0.0
expect allow-missing 1 'verify: FAIL not-allowlisted' bash "$S/verify-release.sh" "$WORK/allow-v1.0.0.json" v9.9.9
expect fetch-not-allowlisted 1 'verify: FAIL not-allowlisted' env SOURCE_REPOSITORY=acme/example FETCH_URL_OVERRIDE="$SRC" \
  bash "$S/fetch-source.sh" "$WORK/allow-v1.0.0.json" v9.9.9 "$WORK/never"
D=$(fetch v1.0.0)
expect verify-ok 0 'verify: ok' bash "$S/verify-release.sh" "$WORK/allow-v1.0.0.json" v1.0.0 "$D"
allow "$WORK/allow-bad.json" v1.0.0 "$(g rev-parse refs/tags/v1.0.0)" "$(g rev-parse "v1.0.0^{commit}")" 0000000000000000000000000000000000000000
expect verify-tree-mismatch 1 'verify: FAIL tree-mismatch' bash "$S/verify-release.sh" "$WORK/allow-bad.json" v1.0.0 "$D"
allow "$WORK/allow-v1.0.1.json" v1.0.1 "$(g rev-parse "v1.0.1^{commit}")" "$(g rev-parse "v1.0.1^{commit}")" "$(g rev-parse "v1.0.1^{tree}")"
D=$(fetch v1.0.1)
expect verify-lightweight 1 'verify: FAIL not-annotated' bash "$S/verify-release.sh" "$WORK/allow-v1.0.1.json" v1.0.1 "$D"
entry v1.0.2
D=$(fetch v1.0.2)
expect verify-not-on-main 1 'verify: FAIL not-on-main' bash "$S/verify-release.sh" "$WORK/allow-v1.0.2.json" v1.0.2 "$D"

# allowlist-entry.sh output is accepted by verify-release.sh
jq -n --argjson r "$(bash "$S/allowlist-entry.sh" "$SRC" v1.0.0)" '{source_repository: "acme/example", releases: $r}' > "$WORK/allow-gen.json"
D=$(fetch v1.0.0)
expect allowlist-entry-roundtrip 0 'verify: ok' bash "$S/verify-release.sh" "$WORK/allow-gen.json" v1.0.0 "$D"
expect allowlist-entry-lightweight 1 'v1.0.1 is not an annotated tag' bash "$S/allowlist-entry.sh" "$SRC" v1.0.1
if bash "$S/allowlist-entry.sh" "$SRC" v1.0.0 v1 platform/snapshot/x | jq -e '.["v1.0.0"].version == "v1"' >/dev/null; then
  ok allowlist-entry-data
else bad allowlist-entry-data 'version missing'; fi

# ---------------------------------------------------------------- check-files.sh
mkfiles() { # dir paths...
  local d=$1
  shift
  for p in "$@"; do mkdir -p "$(dirname "$d/$p")" && printf '%s\n' "$p" > "$d/$p"; done
}
SH="$WORK/site"
mkfiles "$SH" index.html index.txt 404.html 404/index.html favicon.ico file.svg __next._tree.txt \
  _next/static/chunks/a.js _next/static/build1/_buildManifest.js _not-found/index.html \
  'releases/v0-synthetic/catalogue/syn-001/__next.releases.$d$version.catalogue.$d$id.__PAGE__.txt' \
  releases/v0-synthetic/catalogue/index.html
expect files-shell-ok 0 'files: ok (12)' bash "$S/check-files.sh" shell "$SH" "$WORK/m.sha256"
if (cd "$SH" && sha256sum -c --quiet "$WORK/m.sha256" >/dev/null 2>&1); then ok files-manifest-format; else bad files-manifest-format 'sha256sum -c failed'; fi
for p in parquet/L1.parquet csv/a.csv pointers/latest.json staging/index.html releases/v1/data/x.json \
  releases/v1/catalogue/data/index.html metadata/x.json app.js 'a b.html'; do
  rm -rf "$WORK/one" && mkfiles "$WORK/one" index.html "$p"
  expect "files-shell-refuses:$p" 1 'files: FAIL 1-not-allowed' bash "$S/check-files.sh" shell "$WORK/one" "$WORK/m1"
done
rm -rf "$WORK/one" && mkfiles "$WORK/one" index.html && ln -s /etc/passwd "$WORK/one/link.svg"
expect files-symlink 1 'files: FAIL special-file' bash "$S/check-files.sh" shell "$WORK/one" "$WORK/m1"
mkdir -p "$WORK/empty"
expect files-empty 1 'files: FAIL empty' bash "$S/check-files.sh" data "$WORK/empty" "$WORK/m1"
DATA="$WORK/data"
mkfiles "$DATA" snapshot.json catalogue.json narrative/overview.mdx parquet/L1_static.parquet
expect files-data-ok 0 'files: ok (4)' bash "$S/check-files.sh" data "$DATA" "$WORK/data.sha256"
rm -rf "$WORK/one" && mkfiles "$WORK/one" snapshot.json catalogue/index.html
expect files-data-catalogue 1 'files: FAIL 1-not-allowed' bash "$S/check-files.sh" data "$WORK/one" "$WORK/m1"

# ---------------------------------------------------------------- publish-shell.sh
: > "$AWS_LOG"
expect publish-shell-staging 0 'publish: ok' bash "$S/publish-shell.sh" staging "$SH"
if grep -q -- '--delete' "$AWS_LOG"; then bad publish-shell-no-delete 'sync --delete used'; else ok publish-shell-no-delete; fi
if [ "$(grep -n 's3 cp' "$AWS_LOG" | head -1 | grep -c '_next/static')" = 1 ] \
  && grep 's3 cp' "$AWS_LOG" | tail -1 | grep -q 's3://example-bucket/staging/index.html'; then
  ok publish-shell-order
else bad publish-shell-order "$(cat "$AWS_LOG")"; fi
if grep -q 'create-invalidation --distribution-id E1EXAMPLE00 --paths / /index.html /sw.js ' "$AWS_LOG"; then
  ok publish-shell-invalidation-paths
else bad publish-shell-invalidation-paths "$(grep invalidation "$AWS_LOG")"; fi
if grep 's3 cp' "$AWS_LOG" | grep -v -q 's3://example-bucket/staging/'; then bad publish-shell-prefix 'write outside staging/'; else ok publish-shell-prefix; fi
: > "$AWS_LOG"
expect publish-shell-production 0 'publish: ok' bash "$S/publish-shell.sh" production "$SH"
if grep -q 's3://example-bucket/staging' "$AWS_LOG"; then bad publish-shell-prod-root 'wrote staging/'; else ok publish-shell-prod-root; fi
expect publish-shell-bad-target 1 'publish: FAIL usage' bash "$S/publish-shell.sh" dev "$SH"

# ---------------------------------------------------------------- publish-data.sh / verify-cdn.sh / set-pointer.sh
rm -rf "$CDN_ROOT" && mkdir -p "$CDN_ROOT"
: > "$AWS_LOG"
expect publish-data-staging 0 'data: uploaded 5, existing 0' bash "$S/publish-data.sh" staging v1 "$DATA" "$WORK/data.sha256"
if [ "$(grep -c 'put-object' "$AWS_LOG")" = 5 ] && [ "$(grep -c -- "--if-none-match \*" "$AWS_LOG")" = 5 ]; then
  ok publish-data-create-only
else bad publish-data-create-only "$(cat "$AWS_LOG")"; fi
if grep 'put-object' "$AWS_LOG" | grep -v -q -- '--key staging/releases/v1/data/'; then bad publish-data-prefix 'key outside release'; else ok publish-data-prefix; fi
expect publish-data-existing 0 'data: uploaded 4, existing 1' env AWS_412_KEY=releases/v1/data/catalogue.json \
  bash "$S/publish-data.sh" production v1 "$DATA" "$WORK/data.sha256"
expect publish-data-denied 1 'data: FAIL put-object' env AWS_FAIL_KEY=releases/v1/data/catalogue.json \
  bash "$S/publish-data.sh" production v1 "$DATA" "$WORK/data.sha256"
expect publish-data-bad-version 1 'data: FAIL version-invalid' bash "$S/publish-data.sh" production ../v1 "$DATA" "$WORK/data.sha256"
expect verify-cdn-ok 0 'cdn: ok (5)' bash "$S/verify-cdn.sh" "$SITE" v1 "$WORK/data.sha256"
echo tampered > "$CDN_ROOT/releases/v1/data/catalogue.json"
expect verify-cdn-mismatch 1 'cdn: FAIL 1-mismatched' bash "$S/verify-cdn.sh" "$SITE" v1 "$WORK/data.sha256"
C40=0123456789abcdef0123456789abcdef01234567
expect pointer-ok 0 'pointer: ok' bash "$S/set-pointer.sh" staging "$SITE" v1 v1.0.0-rc.1 "$C40" "$WORK/data.sha256"
if grep 'pointers/latest.json' "$AWS_LOG" | grep -q -- '--key staging/pointers/latest.json'; then ok pointer-staging-key; else bad pointer-staging-key 'wrong key'; fi
if [ "$(jq -r .commit "$CDN_ROOT/pointers/latest.json")" = "$C40" ]; then ok pointer-content; else bad pointer-content 'commit missing'; fi
expect pointer-bad-commit 1 'pointer: FAIL commit-invalid' bash "$S/set-pointer.sh" staging "$SITE" v1 v1.0.0-rc.1 abc "$WORK/data.sha256"

# ---------------------------------------------------------------- check-site.sh
rm -rf "$CDN_ROOT" && cp -R "$SH" "$CDN_ROOT"
printf 'HTTP/2 200\r\nX-Content-Type-Options: nosniff\r\nStrict-Transport-Security: max-age=63072000\r\nX-Frame-Options: DENY\r\n' > "$CURL_HEADERS"
expect site-prod-ok 0 'site: ok' bash "$S/check-site.sh" production "$SITE" "$WORK/m.sha256"
expect site-staging-no-noindex 1 'site: FAIL staging-not-noindex' bash "$S/check-site.sh" staging "$SITE" "$WORK/m.sha256"
printf 'X-Robots-Tag: noindex, nofollow\r\n' >> "$CURL_HEADERS"
expect site-staging-ok 0 'site: ok' bash "$S/check-site.sh" staging "$SITE" "$WORK/m.sha256"
printf 'HTTP/2 200\r\nStrict-Transport-Security: max-age=1\r\nX-Frame-Options: DENY\r\n' > "$CURL_HEADERS"
expect site-no-nosniff 1 'site: FAIL header-nosniff' bash "$S/check-site.sh" production "$SITE" "$WORK/m.sha256"
echo old > "$CDN_ROOT/index.html"
expect site-old-index 1 'site: FAIL index-not-served' bash "$S/check-site.sh" production "$SITE" "$WORK/m.sha256"

# ---------------------------------------------------------------- build-data.sh (checks before any npm)
expect data-build-traversal 1 'data-build: FAIL snapshot-dir-invalid' bash "$S/build-data.sh" "$SRC" ../etc v1 staging "$WORK/o1"
expect data-build-absolute 1 'data-build: FAIL snapshot-dir-invalid' bash "$S/build-data.sh" "$SRC" /etc v1 staging "$WORK/o1"
expect data-build-version 1 'data-build: FAIL version-invalid' bash "$S/build-data.sh" "$SRC" snap 'v1/../x' staging "$WORK/o1"
ln -s / "$SRC/escape"
expect data-build-symlink 1 'data-build: FAIL snapshot-dir-missing' bash "$S/build-data.sh" "$SRC" escape v1 staging "$WORK/o1"

# ---------------------------------------------------------------- quiet.sh
expect quiet-ok 0 'stage demo: ok' env RUNNER_TEMP="$WORK" bash "$S/quiet.sh" demo echo hidden
expect quiet-fail 3 'stage demo: FAIL (exit 3)' env RUNNER_TEMP="$WORK" bash "$S/quiet.sh" demo bash -c 'echo hidden; exit 3'

# ---------------------------------------------------------------- workflows and allow-lists
W="$ROOT/.github/workflows"
if grep -hE '^\s*-?\s*uses:' "$W"/*.yml | grep -vqE 'uses: [^@]+@[0-9a-f]{40} # v'; then
  bad actions-pinned "$(grep -hE 'uses:' "$W"/*.yml | grep -vE '@[0-9a-f]{40} # v')"
else ok actions-pinned; fi
for f in shell-lane release-lane; do
  Y="$W/$f.yml"
  # build job: between "  build:" and "  publish:"
  BUILD=$(awk '/^  build:/{p=1} /^  publish:/{p=0} p' "$Y")
  PUB=$(awk '/^  publish:/{p=1} p' "$Y")
  if grep -q 'id-token' <<<"$BUILD" || grep -q 'ROLE_ARN' <<<"$BUILD"; then bad "$f-build-no-aws" 'build job can reach AWS'; else ok "$f-build-no-aws"; fi
  if grep -q 'id-token: write' <<<"$PUB" && grep -q 'environment: ${{ inputs.target }}-publish' <<<"$PUB"; then ok "$f-publish-oidc"; else bad "$f-publish-oidc" 'publish job shape'; fi
  if grep -q 'secrets\.' <<<"$PUB" || grep -qE 'npm|node ' <<<"$PUB"; then bad "$f-publish-no-app" 'secrets or app code in publish'; else ok "$f-publish-no-app"; fi
  if grep -q 'environment: ${{ inputs.target }}$' <<<"$BUILD"; then ok "$f-build-approval"; else bad "$f-build-approval" 'build job not in approval environment'; fi
  if grep -q '^permissions: {}' "$Y"; then ok "$f-default-permissions"; else bad "$f-default-permissions" 'top-level permissions'; fi
done
for j in "$ROOT"/releases/*.json; do
  if jq -e '(.source_repository | test("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$")) and (.releases | type == "object")' "$j" >/dev/null 2>&1; then
    ok "allowlist-shape:$(basename "$j")"
  else bad "allowlist-shape:$(basename "$j")" 'invalid'; fi
done
for j in "$ROOT"/releases/data-*.json; do
  if jq -e '[.releases[] | (.version | test("^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$")) and (.snapshot_dir | type == "string")] | all' "$j" >/dev/null 2>&1; then
    ok "data-allowlist-fields:$(basename "$j")"
  else bad "data-allowlist-fields:$(basename "$j")" 'entry needs version and snapshot_dir'; fi
done
for p in "$ROOT"/iam/*.json; do
  if jq empty "$p" >/dev/null 2>&1; then ok "iam-json:$(basename "$p")"; else bad "iam-json:$(basename "$p")" 'invalid JSON'; fi
done

printf '\n%s passed, %s failed\n' "$PASS" "$FAILS"
[ "$FAILS" -eq 0 ]
