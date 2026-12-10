#!/bin/bash
# All Self Web: stable one-command installer/update entry point.
set -euo pipefail
umask 077
export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:$PATH"
repo='https://github.com/trisanghy/open-media-player.git'
ref='refs/heads/tools/allself-web'
sha=$(/usr/bin/git ls-remote --exit-code "$repo" "$ref" | /usr/bin/awk -v ref="$ref" '$2==ref {print $1}')
[[ "$sha" =~ ^[0-9a-f]{40}$ ]] || { echo 'Không xác minh được phiên bản GitHub.' >&2;exit 1; }
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
fetch() {
  /usr/bin/curl --proto '=https' --proto-redir '=https' -fsSL --retry 2 --connect-timeout 15 --max-time 120 "https://raw.githubusercontent.com/trisanghy/open-media-player/$sha/tools/allself/$1" -o "$tmp/$2"
  /bin/bash -n "$tmp/$2"
}
echo "All Self Web · GitHub $sha"
# Prefer an exact-revision precompiled installer when the authenticated
# GitHub CLI can download a successful private/public Actions artifact.
# The original verified source installer remains the fallback.
if [[ "$#" == 0 && "$(uname -s)" == Darwin && "$(uname -m)" == arm64 && "${ALLSELF_FAST_UPDATE:-1}" == 1 ]] && command -v gh >/dev/null; then
  run="$(gh run list -R trisanghy/open-media-player --workflow allself-fast-preview.yml --commit "$sha" --status success --limit 1 --json databaseId,headSha --jq '.[] | select(.headSha=="'"$sha"'") | .databaseId' 2>/dev/null || true)"
  if [[ "$run" =~ ^[0-9]+$ ]] &&
     gh run download "$run" -R trisanghy/open-media-player -n "allself-fast-$sha-arm64" -D "$tmp/fast" &&
     (cd "$tmp/fast" && /usr/bin/shasum -a 256 -c SHA256SUMS) &&
     [[ "$(cat "$tmp/fast/source-sha.txt")" == "$sha" ]] &&
     /bin/bash -n "$tmp/fast/fast-install.command"; then
    echo "ALLSELF_FAST_PAYLOAD_OK: $sha"
    /bin/bash "$tmp/fast/fast-install.command"
    exit 0
  fi
  echo 'Fast payload unavailable; using verified source installer.'
fi

fetch 'base/Install_AllSelf_V2_OMP_LocalAI_V4.56.command' base.command
fetch 'base/Fix_AllSelf_V4.57.command' patch57.command
fetch 'update.command' update.command
/bin/bash "$tmp/patch57.command" "$tmp/base.command" --build-only
/bin/bash "$tmp/update.command" "$HOME/Downloads/Install_AllSelf_V2_OMP_LocalAI_V4.57.command" "$@"
