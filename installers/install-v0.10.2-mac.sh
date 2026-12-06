#!/bin/bash
# Install the published OMP 0.10.2 Apple Silicon DMG; no build tools required.
set -euo pipefail
[[ "$(uname -s)" == Darwin ]] || { echo "macOS is required." >&2; exit 1; }
host="$(uname -m)"
if [[ "$(sysctl -in hw.optional.arm64 2>/dev/null || true)" == 1 ]]; then host=arm64; fi
choice="${1:-auto}"
case "$choice" in auto) choice="$host";; arm64|x86_64|universal) ;; *) echo "Usage: $0 [auto|arm64|x86_64|universal]" >&2; exit 2;; esac
case "$host:$choice" in arm64:arm64|arm64:universal|x86_64:x86_64|x86_64:universal) ;; *) echo "Incompatible architecture." >&2; exit 1;; esac
base=https://github.com/trisanghy/open-media-player/releases/download/v0.10.2
asset="OpenMediaPlayer-0.10.2-mac-$choice-abddbed0.dmg"
work="$(mktemp -d)"
mount="$work/mount"
dest="$HOME/Applications/Open Media Player.app"
if [[ ! -e "$dest" && -d "/Applications/Open Media Player.app" ]]; then dest="/Applications/Open Media Player.app"; fi
parent="$(dirname "$dest")"
stage=""
backup=""
mounted=0
cleanup() {
  if [[ -n "$backup" && -d "$backup" && ! -e "$dest" ]]; then mv "$backup" "$dest" || { echo "Restore manually from $backup" >&2; stage=""; }; fi
  if [[ -n "$stage" ]]; then rm -rf "$stage"; fi
  if [[ "$mounted" == 1 ]]; then hdiutil detach "$mount" >/dev/null 2>&1 || { echo "Could not detach $mount" >&2; return; }; fi
  rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
curl -fLS --retry 3 "$base/$asset" -o "$work/$asset"
curl -fLS --retry 3 "$base/SHA256SUMS.txt" -o "$work/SHA256SUMS.txt"
expected="$(awk -v f="$asset" '$2==f || $2=="*"f {print $1}' "$work/SHA256SUMS.txt")"
[[ "$expected" =~ ^[0-9a-fA-F]{64}$ ]] && [[ "$(shasum -a 256 "$work/$asset" | awk '{print $1}')" == "$expected" ]] || { echo "SHA-256 verification failed." >&2; exit 1; }
mkdir -p "$mount" "$parent"
[[ -w "$parent" ]] || { echo "Existing installation location is not writable: $parent" >&2; exit 1; }
if [[ -e "$dest" || -L "$dest" ]]; then
  [[ ! -L "$dest" && -d "$dest" ]] && [[ "$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$dest/Contents/Info.plist")" == org.openprojects.mediaplayer.preview ]] || { echo "Unexpected destination; installation stopped." >&2; exit 1; }
fi
hdiutil attach "$work/$asset" -readonly -nobrowse -mountpoint "$mount" >/dev/null
mounted=1
stage="$(mktemp -d "$parent/.omp-stable.XXXXXXXX")"
backup="$stage/previous.app"
new="$stage/Open Media Player.app"
ditto "$mount/Open Media Player.app" "$new"
codesign --verify --deep --strict "$new"
if [[ "$choice" == universal ]]; then
  for bin in "$new/Contents/MacOS/OpenMediaPlayer" "$new/Contents/Frameworks/VLCKit.framework/Versions/A/VLCKit"; do
    info="$(file "$bin")"
    [[ "$info" == *arm64* && "$info" == *x86_64* ]]
  done
else
  # file is supplied by macOS; avoid requiring Xcode Command Line Tools for lipo.
  file "$new/Contents/MacOS/OpenMediaPlayer" | grep -q "$host"
fi
[[ "$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$new/Contents/Info.plist")" == 0.10.2 ]]
# Quit the old process before touching its bundle. Do not force-kill a busy app.
if pgrep -x OpenMediaPlayer >/dev/null; then
  pkill -TERM -x OpenMediaPlayer || true
  for i in {1..40}; do pgrep -x OpenMediaPlayer >/dev/null || break; sleep 0.25; done
  if pgrep -x OpenMediaPlayer >/dev/null; then echo "Quit Open Media Player and retry." >&2; exit 1; fi
fi
if [[ -d "$dest" ]]; then mv "$dest" "$backup"; fi
mv "$new" "$dest"
if ! codesign --verify --deep --strict "$dest" || ! open -n "$dest"; then
  rm -rf "$dest"
  echo "Installation/launch failed; previous app will be restored if present." >&2
  exit 1
fi
echo "Installed Open Media Player 0.10.2 at $dest"
