#!/bin/bash
set -euo pipefail
test "$(uname -s)" = Darwin && test "$(uname -m)" = arm64 || { echo "Requires Apple Silicon macOS."; exit 1; }
mode="${1:-try}"
[[ "$mode" == try || "$mode" == install ]] || exit 2
# Legacy launchers must not open an archived test build while Lab has newer source.
if [[ "$mode" == try ]]; then
  launcher="$(mktemp "${TMPDIR:-/tmp}/omp-lab-source.XXXXXXXX")"
  trap 'rm -f "$launcher"' EXIT
  /usr/bin/curl -fsSL --retry 3 -H 'Cache-Control: no-cache' "https://raw.githubusercontent.com/trisanghy/open-media-player/experiment/open-media-player-lab/open-media-player/build-latest-mac.sh?ts=$(date +%s)" -o "$launcher"
  /bin/bash "$launcher" try latest
  exit $?
fi
base="https://raw.githubusercontent.com/trisanghy/open-media-player/experiment/open-media-player-lab/open-media-player/previews"
d="$(mktemp -d)"
trap 'rm -rf "$d"' EXIT
# Explicit try mode prefers the latest archived Mac local-test build, even
# when the graphics smoke test is red. Installation remains verified-only.
local_test=false
local_base="https://raw.githubusercontent.com/trisanghy/open-media-player/experiment/open-media-player-lab/open-media-player/previews-local"
if [[ "$mode" == try ]]; then
  if ! curl -fsSL --retry 3 -H 'Cache-Control: no-cache' "$local_base/mac-local-current.txt?ts=$(date +%s)" -o "$d/current"; then
    echo "Latest local-test manifest unavailable; cannot determine newest downloadable build." >&2
    exit 1
  fi
  base="$local_base"
  local_test=true
else
  if ! curl -fsSL --retry 3 -H 'Cache-Control: no-cache' "$base/mac-current.txt?ts=$(date +%s)" -o "$d/current" 2>/dev/null; then
    echo "No verified libVLC macOS preview yet. Use try for the unverified local-test build." >&2
    exit 1
  fi
fi
{ read -r sha; read -r version; read -r apphash; read -r vlchash; } < "$d/current"
[[ "$sha" =~ ^[0-9a-f]{40}$ && "$apphash" =~ ^[0-9a-f]{64}$ && "$vlchash" =~ ^[0-9a-f]{64}$ && "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Invalid preview manifest"; exit 1; }
[[ "$version" != 0.1.0 ]] || { echo "Old AVFoundation build rejected"; exit 1; }
# Always open the newest archived preview, even while a newer build is queued.
if [[ "$local_test" == true ]]; then
  curl -fsSL --retry 3 "$base/$sha/source-sha.txt" -o "$d/source-sha"
  test "$(cat "$d/source-sha")" = "$sha"
  curl -fsSL --retry 3 "$base/$sha/MAC-PLAYBACK-TEST-STATUS.txt" -o "$d/test-status"
  echo "Downloading latest available Open Media Player $version ($sha); playback test: $(cat "$d/test-status"). Local test only."
else
  echo "Downloading verified Open Media Player $version ($sha)"
fi
curl -fL --retry 3 "$base/$sha/OpenMediaPlayer-mac-app.zip" -o "$d/app.zip"
printf '%s  %s\n' "$apphash" "$d/app.zip" | shasum -a 256 -c -
curl -fL --retry 3 "https://download.videolan.org/pub/cocoapods/prod/VLCKit-3.7.3-319ed2c0-79128878.tar.xz" -o "$d/vlc.tar.xz"
printf '%s  %s\n' "$vlchash" "$d/vlc.tar.xz" | shasum -a 256 -c -
ditto -x -k "$d/app.zip" "$d"
app="$d/Open Media Player.app"
test "$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$app/Contents/Info.plist")" = "$version"
if [[ "$version" != 0.7.* ]]; then
  test "$(/usr/libexec/PlistBuddy -c 'Print OMPSourceSHA' "$app/Contents/Info.plist")" = "$sha"
fi
mkdir -p "$d/vlc" "$app/Contents/Frameworks"
tar -xf "$d/vlc.tar.xz" -C "$d/vlc"
framework="$(find "$d/vlc" -type d -name VLCKit.framework -print -quit)"
test -n "$framework"
ditto "$framework" "$app/Contents/Frameworks/VLCKit.framework"
codesign --force --deep --sign - "$app/Contents/Frameworks/VLCKit.framework"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
if [[ "$mode" == install ]]; then
  mkdir -p "$HOME/Applications"
  dest="$HOME/Applications/Open Media Player.app"
  if [[ -e "$dest" ]]; then
    echo "Existing application at $dest; quit and move it aside before installing." >&2
    exit 1
  fi
  ditto "$app" "$dest"
  open "$dest"
else
  echo "Launching version $version, source $sha; temporary files will be removed on exit."
  open -n -W "$app"
fi
