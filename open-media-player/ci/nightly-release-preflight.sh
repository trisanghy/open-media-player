#!/bin/bash
# Reserve an immutable, exact source tag while the authorized workflow tree is current.
# A tag alone is not a release and is never advertised by the updater.
set -euo pipefail
repo="${GH_REPO:-${GITHUB_REPOSITORY:?repository}}"
sha="${GITHUB_SHA:?source}"
[[ "$sha" =~ ^[0-9a-f]{40}$ ]]
case "${GITHUB_REF_NAME:?branch}" in
  experiment/open-media-player-lab) channel=lab ;;
  experiment/open-media-player-self-optimize) channel=self-optimize ;;
  *) echo "::error::Unexpected Nightly source branch"; exit 1 ;;
esac
tag="nightly-$channel-$sha"
# Read the actual remote ref. A missing ref is the only reason to create one.
remote_tag() {
  git ls-remote --tags origin "refs/tags/$tag" "refs/tags/$tag^{}"
}
tag_source() {
  awk -v direct="refs/tags/$tag" -v peeled="refs/tags/$tag^{}" '$2==direct {d=$1} $2==peeled {p=$1} END {print (p!=""?p:d)}'
}
refs="$(remote_tag)"
actual="$(printf '%s\n' "$refs" | tag_source)"
if [[ -z "$actual" ]]; then
  default_branch="$(gh api "repos/$repo" --jq .default_branch)"
  git fetch --no-tags --depth=1 origin "$default_branch"
  if ! git diff --quiet "$sha" FETCH_HEAD -- .github/workflows; then
    echo "::error::Nightly tag reservation blocked: source workflow tree differs from default branch. Retain existing artifacts; do not create an unauthorized historical tag."
    exit 1
  fi
  if ! gh api --method POST "repos/$repo/git/refs" -f ref="refs/tags/$tag" -f sha="$sha" >/dev/null; then
    echo "::warning::Tag creation failed; checking whether a concurrent authorized run reserved the exact same ref."
  fi
  refs="$(remote_tag)"
  actual="$(printf '%s\n' "$refs" | tag_source)"
fi
[[ "$actual" == "$sha" ]] || { echo "::error::Nightly source tag missing or mismatched: $tag"; exit 1; }
gh api "repos/$repo/contents/update-release.json?ref=updates/omp-$channel" --jq .sha | grep -Eq '^[0-9a-f]{40}$'
echo "NIGHTLY_SOURCE_RESERVED: $channel $tag $sha (not yet published)"
