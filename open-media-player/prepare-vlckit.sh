#!/bin/bash
# Print the verified archive path on stdout; send progress to stderr.
set -euo pipefail
name=VLCKit-3.7.3-319ed2c0-79128878.tar.xz
url="https://download.videolan.org/pub/cocoapods/prod/$name"
sha=019afdae4e2e2d0f3ac325fac8f7ba0af25dca70b9d157df7d60db88e0be8e5d
size=88186488
dir="${1:-$HOME/Downloads}"
mkdir -p "$dir"
file="$dir/$name"
valid() {
  [[ -f "$1" ]] && [[ "$(stat -f %z "$1")" == "$size" ]] &&
    [[ "$(shasum -a 256 "$1" | awk '{print $1}')" == "$sha" ]]
}
if valid "$file"; then
  echo "CACHE HIT: Reusing verified VLCKit: $file" >&2
  printf '%s\n' "$file"
  exit 0
fi
if [[ -e "$file" ]]; then echo "Existing VLCKit archive failed verification; downloading a clean copy." >&2; fi
tmp="$(mktemp "$dir/.VLCKit-download.XXXXXXXX")"
trap 'rm -f "$tmp"' EXIT
echo "CACHE MISS: Downloading official VLCKit once (84.1 MiB)..." >&2
curl --proto '=https' -fL --retry 3 "$url" -o "$tmp" >&2
valid "$tmp" || { echo "VLCKit SHA-256 or size mismatch; refusing to build." >&2; exit 1; }
mv -f "$tmp" "$file"
echo "Saved verified VLCKit for future builds: $file" >&2
printf '%s\n' "$file"
