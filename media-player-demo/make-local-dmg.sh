#!/bin/bash
# Assemble the experimental first-party application with VideoLAN's official
# dependency locally. Does not install developer tools or change macOS settings.
set -euo pipefail
test "$(uname -s)" = Darwin && test "$(uname -m)" = arm64 || { echo "Apple Silicon macOS required." >&2; exit 1; }
SHA="${1:?Pass the full commit SHA of the archived local-test build}"
[[ "$SHA" =~ ^[a-f0-9]{40}$ ]] || { echo "Invalid commit SHA" >&2; exit 1; }
ROOT="https://raw.githubusercontent.com/trisanghy/open-media-player/experiment/open-media-player-demo/media-player-demo"
BASE="$ROOT/previews-local/$SHA"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
cd "$WORK"
for f in OpenMediaPlayer-mac-app.zip APP-SHA256.txt VLCKIT-ARCHIVE-SHA256.txt MAC-PLAYBACK-TEST-STATUS.txt source-sha.txt; do
  curl --proto '=https' -fL --retry 3 "$BASE/$f" -o "$f"
done
test "$(cat source-sha.txt)" = "$SHA"
echo "Playback CI status: $(cat MAC-PLAYBACK-TEST-STATUS.txt). Experimental local test only."
verify() {
  local expected
  expected="$(tr -d '\r\n' < "$2")"
  [[ "$expected" =~ ^[a-fA-F0-9]{64}$ ]]
  test "$(shasum -a 256 "$1" | awk '{print $1}')" = "$expected"
}
verify OpenMediaPlayer-mac-app.zip APP-SHA256.txt
ditto -x -k OpenMediaPlayer-mac-app.zip "$WORK/app"
APP="$WORK/app/Open Media Player.app"
test -x "$APP/Contents/MacOS/OpenMediaPlayer"
curl --proto '=https' -fL --retry 3 'https://download.videolan.org/pub/cocoapods/prod/VLCKit-3.7.3-319ed2c0-79128878.tar.xz' -o vlckit.tar.xz
test "$(stat -f %z vlckit.tar.xz)" = 88186488
verify vlckit.tar.xz VLCKIT-ARCHIVE-SHA256.txt
mkdir -p "$WORK/upstream" "$APP/Contents/Frameworks"
tar -xf vlckit.tar.xz -C "$WORK/upstream"
FRAMEWORK="$(find "$WORK/upstream" -type d -name VLCKit.framework -print -quit)"
test -n "$FRAMEWORK"
ditto "$FRAMEWORK" "$APP/Contents/Frameworks/VLCKit.framework"
codesign --force --deep --sign - "$APP/Contents/Frameworks/VLCKit.framework"
codesign --force --sign - "$APP"
codesign --verify --deep --strict "$APP"
curl --proto '=https' -fL --retry 3 "https://raw.githubusercontent.com/trisanghy/open-media-player/2d0d5bb23498161c961aba977e0991f6613684e3/media-player-demo/package-dmg.sh" -o "$WORK/package-dmg.sh"
DEST="$HOME/Desktop/OpenMediaPlayer-local-test-${SHA:0:8}-arm64.dmg"
/bin/bash "$WORK/package-dmg.sh" "$APP" "$WORK/OpenMediaPlayer-mac-arm64.dmg"
mv -f "$WORK/OpenMediaPlayer-mac-arm64.dmg" "$DEST"
echo "Created: $DEST"
open "$DEST"
