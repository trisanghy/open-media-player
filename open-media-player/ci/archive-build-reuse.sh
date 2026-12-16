#!/bin/bash
# Save only source-owned generated build resources, not third-party runtimes.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
case "${GITHUB_REF_NAME:-}" in
  main|experiment/open-media-player-lab|experiment/open-media-player-self-optimize|experiment/codex-omp-repair-20261212|experiment/omp-codex-ag-combined-20261212|experiment/omp-all-self-rebuild|experiment/omp-local-agent) ;;
  *) exit 0 ;;
esac
branch="$GITHUB_REF_NAME"
staged="open-media-player/dist/build-reuse"
target="open-media-player/previews-local/build-reuse"
[[ -d "$staged" ]] || exit 0
git fetch --no-tags origin "$branch"
remote="$(git rev-parse FETCH_HEAD)"
if ! git diff --quiet "$GITHUB_SHA" "$remote" -- open-media-player .github/workflows/open-media-player.yml global.json ':(exclude)open-media-player/previews/**' ':(exclude)open-media-player/previews-local/**' ':(exclude)open-media-player/dist/**'; then
  echo "Source changed; not archiving stale build components."
  exit 0
fi
git checkout --detach "$remote"
mkdir -p "$target"
for resource in frame-output fixtures-v2; do
  [[ -d "$staged/$resource" ]] || continue
  mkdir -p "$target/$resource"
  cp -R "$staged/$resource/." "$target/$resource/"
  git add -f "$target/$resource"
done
git diff --cached --quiet && exit 0
git -c user.name='github-actions[bot]' -c user.email='41898282+github-actions[bot]@users.noreply.github.com' commit -m 'build: persist verified reusable OMP resources [skip ci]'
if ! git push origin "HEAD:refs/heads/$branch"; then
  echo "Remote advanced; retaining build outputs and Actions cache, no forced push." >&2
  exit 1
fi
