#!/bin/bash
# Save verified first-party resources and the exact pinned upstream VLC archive.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
case "${GITHUB_REF_NAME:-}" in
  main|experiment/open-media-player-lab|experiment/open-media-player-self-optimize|experiment/codex-omp-repair-20261212|experiment/omp-codex-ag-combined-20261212|experiment/omp-all-self-rebuild|experiment/omp-local-agent) ;;
  *) exit 0 ;;
esac
branch="$GITHUB_REF_NAME"
staged="open-media-player/dist/build-reuse"
target="open-media-player/previews-local/build-reuse"

git fetch --no-tags origin "$branch"
remote="$(git rev-parse FETCH_HEAD)"
if ! git diff --quiet "$GITHUB_SHA" "$remote" -- open-media-player .github/workflows/open-media-player.yml global.json ':(exclude)open-media-player/previews/**' ':(exclude)open-media-player/previews-local/**' ':(exclude)open-media-player/dist/**'; then
  echo "Source changed; not archiving stale build components."
  exit 0
fi
git checkout --detach "$remote"
mkdir -p "$target"
for resource in frame-output fixtures-v2 rust-hybrid-arm64 rust-hybrid-x86_64; do
  [[ -d "$staged/$resource" ]] || continue
  mkdir -p "$target/$resource"
  cp -R "$staged/$resource/." "$target/$resource/"
  git add -f "$target/$resource"
done
# The CI build already downloaded and checked this exact upstream artifact.
# Keep original compressed bytes; never commit a thinned/re-signed library as upstream.
name=VLCKit-3.7.3-319ed2c0-79128878.tar.xz
sha=019afdae4e2e2d0f3ac325fac8f7ba0af25dca70b9d157df7d60db88e0be8e5d
archive="${OMP_CI_VLC_CACHE:-${RUNNER_TEMP:-/tmp}/omp-vlc-cache}/$name"
vendor=open-media-player/vendor
if [[ -f "$archive" && "$(wc -c < "$archive" | tr -d ' ')" == 88186488 &&
      "$(shasum -a 256 "$archive" | awk '{print $1}')" == "$sha" ]]; then
  mkdir -p "$vendor"
  cp "$archive" "$vendor/$name"
  printf '%s  %s\n' "$sha" "$name" > "$vendor/SHA256SUMS-VLCKit.txt"
  git add -f "$vendor/$name" "$vendor/SHA256SUMS-VLCKit.txt"
fi
git diff --cached --quiet && exit 0
git -c user.name='github-actions[bot]' -c user.email='41898282+github-actions[bot]@users.noreply.github.com' commit -m 'build: persist verified reusable OMP resources [skip ci]'
if ! git push origin "HEAD:refs/heads/$branch"; then
  echo "Remote advanced; retaining build outputs and Actions cache, no forced push." >&2
  exit 1
fi
