#!/usr/bin/env bash
set -euo pipefail

REPO="trisanghy/open-media-player"
RAW_HOST="https://raw.githubusercontent.com"
MANIFEST_URL="$RAW_HOST/$REPO/updates/omp-lab/update-release.json"
DMG="/tmp/omp-lab.dmg"
MNT=$(mktemp -d /tmp/omp-mnt.XXXXXX)
APP="/Applications/Open Media Player.app"

cleanup() {
  hdiutil detach "$MNT" -quiet 2>/dev/null || true
  rmdir "$MNT" 2>/dev/null || true
  rm -f "$DMG" /tmp/omp-manifest.json
}
trap cleanup EXIT

if curl -fsSL "$MANIFEST_URL" -o /tmp/omp-manifest.json 2>/dev/null; then
  TAG=$(python3 -c 'import json; d=json.load(open("/tmp/omp-manifest.json")); print(d["tag_name"])')
  URL=$(python3 -c 'import json; d=json.load(open("/tmp/omp-manifest.json")); print(next(a["browser_download_url"] for a in d["assets"] if a["name"].endswith(".dmg")))')
  echo "Đang tải $TAG..."
  curl -fL "$URL" -o "$DMG"
elif command -v gh >/dev/null 2>&1; then
  TAG=$(gh api "repos/$REPO/contents/update-release.json?ref=updates/omp-lab" -H "Accept: application/vnd.github.raw" --jq .tag_name)
  echo "Đang tải $TAG qua gh..."
  gh release download "$TAG" -R "$REPO" -p "*.dmg" -D /tmp --clobber
  mv /tmp/OpenMediaPlayer-*.dmg "$DMG"
else
  echo "Không tải được manifest (nếu repo private, hãy chạy: gh auth login)" >&2
  exit 1
fi

killall "OpenMediaPlayer" 2>/dev/null || true
hdiutil attach "$DMG" -mountpoint "$MNT" -nobrowse -quiet
rm -rf "$APP"
ditto "$MNT/Open Media Player.app" "$APP"
xattr -dr com.apple.quarantine "$APP"
VER=$(defaults read "$APP/Contents/Info.plist" CFBundleShortVersionString)
echo "Đã cài Open Media Player $VER (kênh lab)."
open "$APP"
