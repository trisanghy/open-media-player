#!/bin/bash
# Verify GitHub's documented workflow-tree restriction before spending build time.
set -euo pipefail
repo="${GH_REPO:-${GITHUB_REPOSITORY:?repository}}"
sha="${GITHUB_SHA:?source}"
default_branch="$(gh api "repos/$repo" --jq .default_branch)"
git fetch --no-tags --depth=1 origin "$default_branch"
if ! git diff --quiet "$sha" FETCH_HEAD -- .github/workflows; then
  echo "::error::Nightly publication blocked: exact source $sha has workflow files different from default branch $default_branch. The built-in token cannot publish this target. No release or manifest will be fabricated."
  exit 1
fi
case "${GITHUB_REF_NAME:?branch}" in
  experiment/open-media-player-lab) channel=lab ;;
  experiment/open-media-player-self-optimize) channel=self-optimize ;;
  *) echo "::error::Unexpected Nightly source branch"; exit 1 ;;
esac
# Check the channel exists and the token can read its current update pointer.
gh api "repos/$repo/contents/update-release.json?ref=updates/omp-$channel" --jq .sha | grep -Eq '^[0-9a-f]{40}$'
echo "Nightly workflow-tree preflight passed for $channel ($sha); write permission still verified by actual publication."
