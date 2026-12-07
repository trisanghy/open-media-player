#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
base=53e581a48cc49a4ba9f6e51c8aa4ea5360308052
ref="${1:-HEAD}"
# Explicit release series, read from the selected source revision (historical previews keep 0.9.x).
release_version=0.10.2.115
selected_version="$({ git show "$ref:open-media-player/version.sh" 2>/dev/null || true; } | sed -nE 's/^release_version=([0-9]+\.[0-9]+\.[0-9]+(\.[0-9]+)?)$/\1/p' | head -n 1)"
if [[ -n "$selected_version" ]]; then printf '%s\n' "$selected_version"; exit 0; fi
# Older desktop launchers used --depth 1. Fetch commit/tree history only;
# do not checkout another revision or fetch any archived app/DMG blobs.
if [[ "$(git rev-parse --is-shallow-repository)" == true ]]; then
  echo "Expanding shallow Git history to calculate the preview version..." >&2
  git -c protocol.version=2 fetch --unshallow --filter=blob:none --no-tags origin refs/heads/experiment/open-media-player-self-optimize >&2
fi
git merge-base --is-ancestor "$base" "$ref" || { echo "Version anchor is not an ancestor of the selected source commit." >&2; exit 1; }
cd "$(git rev-parse --show-toplevel)"
patch="$(git rev-list --first-parent --full-history --count "$base..$ref" -- open-media-player .github/workflows/open-media-player.yml media-player-demo .github/workflows/open-media-player-demo.yml ':(exclude)open-media-player/previews/**' ':(exclude)open-media-player/previews-local/**' ':(exclude)open-media-player/dist/**' ':(exclude)media-player-demo/previews/**' ':(exclude)media-player-demo/previews-local/**' ':(exclude)media-player-demo/dist/**')"
[[ "$patch" =~ ^[0-9]+$ ]]
patch=$((patch+223))
printf '0.9.%s\n' "$patch"
