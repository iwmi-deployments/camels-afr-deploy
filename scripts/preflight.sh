#!/usr/bin/env bash
# shellcheck disable=SC2015  # ok() always succeeds, so A && ok || bad is safe here
#
# preflight.sh SOURCE_CLONE TAG
#
# Local go/no-go before tagging a CAMELS-Afr release. Run it on the
# maintainer's machine against an up-to-date clone of the private source
# (s19835/camels-afr). Read-only: it never tags, pushes, uploads or deploys.
#   scripts/preflight.sh ~/src/camels-afr v0.1.0-rc.1   # staging candidate
#   scripts/preflight.sh ~/src/camels-afr v0.1.0        # production release
# Exit 0 = every automated gate passed; then work through
# docs/RELEASE-CHECKLIST.md and add the allow-list entry printed by
# scripts/allowlist-entry.sh once the tag is pushed.
set -euo pipefail

src=${1:-}
tag=${2:-}
if [[ -z $src || ! $tag =~ ^v[0-9]+\.[0-9]+\.[0-9]+(-rc\.[0-9]+)?$ ]]; then
  echo "usage: $0 SOURCE_CLONE vX.Y.Z | vX.Y.Z-rc.N" >&2
  exit 2
fi
[[ $tag == *-rc.* ]] && target=staging || target=production
cd "$(git -C "$src" rev-parse --show-toplevel)"

fails=0
step() { printf '%-48s' "$1"; }
ok() { echo ok; }
bad() { echo "FAIL${1:+ ($1)}"; fails=$((fails + 1)); }
run() { local name=$1; shift; step "$name"; if "$@" >/dev/null 2>&1; then ok; else bad; fi; }

echo "preflight $tag -> $target ($(pwd))"

step 'working tree clean'
[[ -z $(git status --porcelain) ]] && ok || bad 'commit or stash first'

git fetch -q origin main
step 'HEAD is origin/main'
[[ $(git rev-parse HEAD) == "$(git rev-parse origin/main)" ]] && ok || bad 'release from an up-to-date main'

step "tag $tag not taken"
if git rev-parse -q --verify "refs/tags/$tag" >/dev/null || git ls-remote -q --exit-code --tags origin "refs/tags/$tag" >/dev/null 2>&1; then bad 'pick a new version'; else ok; fi

step 'no env or key files tracked'
if git ls-files | grep -v '\.env\.example$' | grep -Eq '(^|/)\.env($|\.)|\.pem$|\.key$|id_(rsa|ed25519)'; then bad; else ok; fi

# IWMI/CGIAR policy: the iwmi-cgiar-compliance checker is the single source of
# truth (staging = preview stage, production = public stage). Exceptions go only
# in .compliance/exceptions.yml, confirmed by the RG Lead.
compliance=$HOME/.claude/skills/iwmi-cgiar-compliance/assets/compliance_check.py
[[ $target == production ]] && stage=public || stage=preview
step "IWMI/CGIAR compliance ($stage stage)"
if [[ ! -f $compliance ]]; then bad "checker not found at $compliance"
elif python3 "$compliance" . --stage "$stage" >/dev/null 2>&1; then ok
else bad "run: python3 $compliance . --stage $stage"; fi

step 'Node 22 (matches the controller build)'
[[ $(node -p 'process.versions.node.split(".")[0]' 2>/dev/null) == 22 ]] && ok || bad "node $(node -v 2>/dev/null)"

run 'platform/tools: npm ci' npm ci --prefix platform/tools --ignore-scripts
run 'platform/tools: tests' npm test --prefix platform/tools
run 'platform/web: npm ci' npm ci --prefix platform/web --ignore-scripts
run 'generated types fresh' node platform/tools/generate-types.mjs --check
run 'snapshot fixtures render' node platform/ci/render-fixtures.mjs
[[ $target == staging ]] && export NEXT_PUBLIC_RELEASE_STAGE=preview
run "platform/web: build ($target)" env NEXT_TELEMETRY_DISABLED=1 npm run build --prefix platform/web
run 'static export only (no server runtime)' node platform/ci/verify-static-export.mjs
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
run 'export matches shell allow-list' bash "$here/check-files.sh" shell platform/web/out "$(mktemp)"
if [[ $target == staging ]]; then
  step 'preview build emits noindex (STG-04)'
  grep -Eqi '<meta[^>]+name="robots"[^>]+noindex' platform/web/out/index.html && ok || bad 'add the preview banner and noindex'
fi
run 'npm audit platform/web (high, prod deps)' npm audit --prefix platform/web --omit=dev --audit-level=high

step 'secret scan (git history)'
if command -v gitleaks >/dev/null; then
  gitleaks git --redact --no-banner . >/dev/null 2>&1 && ok || bad 'run: gitleaks git --redact .'
else
  bad 'install gitleaks'
fi

echo
if ((fails)); then
  echo "NO-GO: $fails check(s) failed."
  exit 1
fi
echo "GO. Next: docs/RELEASE-CHECKLIST.md (tag, allow-list PR, dispatch, approve)."
