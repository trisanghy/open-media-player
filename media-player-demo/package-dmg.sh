#!/bin/bash
# Build and validate a disk image from an already assembled and signed app.
set -euo pipefail
APP="${1:?Usage: package-dmg.sh /path/to/app /path/to/output.dmg}"
OUT="${2:?Output DMG required}"
APP="$(cd "$(dirname "$APP")" && pwd)/$(basename "$APP")"
OUT="$(cd "$(dirname "$OUT")" && pwd)/$(basename "$OUT")"
test "$(uname -s)" = Darwin
test -x "$APP/Contents/MacOS/OpenMediaPlayer"
test -d "$APP/Contents/Frameworks/VLCKit.framework"
codesign --verify --deep --strict "$APP"
WORK="$(mktemp -d)"
MOUNT="$WORK/mount"
TEMP="$WORK/OpenMediaPlayer.dmg"
cleanup() {
  hdiutil detach "$MOUNT" >/dev/null 2>&1 || true
  rm -rf "$WORK"
}
trap cleanup EXIT
mkdir -p "$WORK/stage" "$MOUNT"
ditto "$APP" "$WORK/stage/Open Media Player.app"
ln -s /Applications "$WORK/stage/Applications"
SIZE_KB="$(du -sk "$WORK/stage" | awk '{print $1}')"
SIZE_MB=$((SIZE_KB / 1024 * 2 + 128))
hdiutil create -ov -size "${SIZE_MB}m" -fs HFS+ -format UDZO -volname "Open Media Player Preview" -srcfolder "$WORK/stage" "$TEMP"
hdiutil verify "$TEMP"
hdiutil attach "$TEMP" -readonly -nobrowse -mountpoint "$MOUNT"
test -x "$MOUNT/Open Media Player.app/Contents/MacOS/OpenMediaPlayer"
codesign --verify --deep --strict "$MOUNT/Open Media Player.app"
hdiutil detach "$MOUNT"
mv -f "$TEMP" "$OUT"
(cd "$(dirname "$OUT")" && shasum -a 256 "$(basename "$OUT")" > SHA256SUMS.txt && shasum -a 256 -c SHA256SUMS.txt)
