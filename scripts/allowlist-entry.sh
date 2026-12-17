#!/usr/bin/env bash
#
# allowlist-entry.sh SOURCE_CLONE TAG [VERSION SNAPSHOT_DIR]
#
# Prints the JSON entry to add under "releases" in releases/<target>.json
# (shell lane, two arguments) or releases/data-<target>.json (release lane,
# four arguments). TAG must be an annotated tag on a commit; the three hashes
# pin it. Read-only.

set -euo pipefail
if [ "$#" -ne 2 ] && [ "$#" -ne 4 ]; then
  echo "usage: $0 SOURCE_CLONE TAG [VERSION SNAPSHOT_DIR]" >&2
  exit 2
fi
SRC=$1
TAG=$2
[[ "$TAG" =~ ^v[0-9]+\.[0-9]+\.[0-9]+(-rc\.[0-9]+)?$ ]] || { echo "bad tag" >&2; exit 2; }
[ "$(git -C "$SRC" cat-file -t "refs/tags/$TAG")" = tag ] || { echo "$TAG is not an annotated tag" >&2; exit 1; }

ENTRY=$(jq -n --arg o "$(git -C "$SRC" rev-parse "refs/tags/$TAG")" \
  --arg c "$(git -C "$SRC" rev-parse "$TAG^{commit}")" --arg t "$(git -C "$SRC" rev-parse "$TAG^{tree}")" \
  '{tag_object: $o, commit: $c, tree: $t}')
if [ "$#" -eq 4 ]; then
  ENTRY=$(jq --arg v "$3" --arg s "$4" '. + {version: $v, snapshot_dir: $s}' <<<"$ENTRY")
fi
jq -n --arg tag "$TAG" --argjson e "$ENTRY" '{($tag): $e}'
