#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
test "$(uname -s)" = Darwin
test "$(uname -m)" = arm64
mkdir -p dist
SOURCE_SHA="${GITHUB_SHA:-$(git rev-parse HEAD)}"
[[ "$SOURCE_SHA" =~ ^[0-9a-f]{40}$ ]]
APP_VERSION="$(/bin/bash ./version.sh "$SOURCE_SHA")"
echo "Building Open Media Player $APP_VERSION ($SOURCE_SHA)"
# Parse first-party Swift sources before extracting dependencies.
# Catch compact enum comparisons that the Swift parser can accept but type checking rejects.
if grep -nE '(==|!=)\.[A-Za-z_]' MediaLibrary.swift MediaEnrichment.swift Localization.swift OpenMediaPlayer.swift; then
  echo "ERROR: Swift enum comparisons require spaces around == or !=." >&2
  exit 1
fi
echo "Checking Swift source syntax..."
xcrun swiftc -frontend -parse -swift-version 5 MediaLibrary.swift MediaEnrichment.swift Localization.swift OpenMediaPlayer.swift

# Fail early with the compiler/SDK information, before downloading VLCKit.
xcrun swiftc --version
xcrun --sdk macosx --show-sdk-path
PROBE="$(mktemp -d)"
cat > "$PROBE/StateProbe.swift" <<'SWIFT'
import SwiftUI
private typealias OMPState<Value> = SwiftUI.State<Value>
struct StateProbe: View {
    @OMPState private var value = false
    @OMPState private var optional: String?
    var body: some View {
        Toggle("State", isOn: $value).onAppear { optional = "ready" }
    }
}
SWIFT
if ! xcrun swiftc -swift-version 5 -typecheck "$PROBE/StateProbe.swift"; then
  rm -rf "$PROBE"
  echo "SwiftUI property wrapper compatibility check failed; see compiler and SDK above." >&2
  exit 1
fi
rm -rf "$PROBE"
APP="$PWD/dist/Open Media Player.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
# The official archive is verified against the fixed digest recorded by previous CI.
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
if [[ "${CI:-false}" == true ]]; then
  cache_dir="$WORK"
else
  cache_dir="$HOME/Downloads"
fi
ARCHIVE="$(/bin/bash ./prepare-vlckit.sh "$cache_dir")"
shasum -a 256 "$ARCHIVE" | awk '{print $1}' > dist/VLCKIT-ARCHIVE-SHA256.txt
tar -xf "$ARCHIVE" -C "$WORK"
FRAMEWORK="$(find "$WORK" -type d -name VLCKit.framework -print -quit)"
test -n "$FRAMEWORK"
mkdir -p "$APP/Contents/Frameworks"
ditto "$FRAMEWORK" "$APP/Contents/Frameworks/VLCKit.framework"
VLCBIN="$APP/Contents/Frameworks/VLCKit.framework/Versions/A/VLCKit"
lipo "$VLCBIN" -verify_arch arm64
if [[ "$(lipo -archs "$VLCBIN")" != arm64 ]]; then
  lipo "$VLCBIN" -thin arm64 -output "$WORK/VLCKit-arm64"
  chmod +x "$WORK/VLCKit-arm64"
  mv "$WORK/VLCKit-arm64" "$VLCBIN"
fi
rm -rf "$WORK"
du -sh "$APP"
df -h .
echo "LOCAL COMPILE: Objective-C frame renderer"
xcrun clang -fobjc-arc -O2 -c FrameOutput.m -o dist/FrameOutput.o
echo "LOCAL COMPILE: Swift application executable"
xcrun swiftc -swift-version 5 -O -parse-as-library -import-objc-header FrameOutput.h dist/FrameOutput.o -framework QuartzCore -framework IOKit -F "$APP/Contents/Frameworks" -framework VLCKit -Xlinker -rpath -Xlinker @executable_path/../Frameworks MediaLibrary.swift MediaEnrichment.swift Localization.swift OpenMediaPlayer.swift -o "$APP/Contents/MacOS/OpenMediaPlayer"
cp THIRD_PARTY.md "$APP/Contents/Resources/"
mkdir -p "$APP/Contents/Resources/licenses"
cp ../LICENSE "$APP/Contents/Resources/licenses/OpenMediaPlayer-GPL-3.0.txt"
cp licenses/*.txt "$APP/Contents/Resources/licenses/"
cp localization/catalog.json "$APP/Contents/Resources/catalog.json"
cp build-latest-mac.sh "$APP/Contents/Resources/omp-updater.sh"
cp assets/OpenMediaPlayer.icns "$APP/Contents/Resources/OpenMediaPlayer.icns"
test -s "$APP/Contents/Resources/OpenMediaPlayer.icns"
cp dist/VLCKIT-ARCHIVE-SHA256.txt "$APP/Contents/Resources/"
otool -L "$APP/Contents/MacOS/OpenMediaPlayer" | grep VLCKit
codesign --force --deep --sign - "$APP/Contents/Frameworks/VLCKit.framework"
BUILD_VERSION="$APP_VERSION"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Open Media Player</string>
<key>CFBundleExecutable</key><string>OpenMediaPlayer</string>
<key>CFBundleIdentifier</key><string>org.openprojects.mediaplayer.preview</string>
<key>CFBundleVersion</key><string>$BUILD_VERSION</string>
<key>CFBundleShortVersionString</key><string>$APP_VERSION</string>
<key>OMPSourceSHA</key><string>$SOURCE_SHA</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleIconFile</key><string>OpenMediaPlayer.icns</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSAppleEventsUsageDescription</key><string>Request a normal Mac shutdown only when you explicitly schedule it in the sleep timer.</string>
<key>NSLocalNetworkUsageDescription</key><string>Find and play media on Cast devices on your local network.</string>
<key>NSBonjourServices</key><array><string>_googlecast._tcp</string><string>_airplay._tcp</string></array>
<key>CFBundleDocumentTypes</key><array>
<dict><key>CFBundleTypeName</key><string>Video files (group)</string><key>CFBundleTypeRole</key><string>Viewer</string><key>LSHandlerRank</key><string>Alternate</string><key>LSItemContentTypes</key><array><string>public.movie</string></array></dict>
<dict><key>CFBundleTypeName</key><string>Video files</string><key>CFBundleTypeRole</key><string>Viewer</string><key>LSHandlerRank</key><string>Alternate</string><key>CFBundleTypeExtensions</key><array><string>mp4</string><string>mkv</string><string>mov</string><string>avi</string><string>webm</string><string>m4v</string><string>ts</string><string>mpeg</string><string>mpg</string><string>wmv</string><string>flv</string><string>vob</string><string>m2ts</string><string>3gp</string><string>ogv</string></array></dict>
<dict><key>CFBundleTypeName</key><string>Audio files (group)</string><key>CFBundleTypeRole</key><string>Viewer</string><key>LSHandlerRank</key><string>Alternate</string><key>LSItemContentTypes</key><array><string>public.audio</string></array></dict>
<dict><key>CFBundleTypeName</key><string>Audio files</string><key>CFBundleTypeRole</key><string>Viewer</string><key>LSHandlerRank</key><string>Alternate</string><key>CFBundleTypeExtensions</key><array><string>mp3</string><string>flac</string><string>wav</string><string>aac</string><string>m4a</string><string>ogg</string><string>opus</string><string>aiff</string><string>aif</string><string>wma</string><string>alac</string><string>ape</string><string>mka</string><string>mid</string><string>wv</string><string>tta</string><string>tak</string><string>aifc</string><string>caf</string><string>w64</string><string>dsf</string><string>dff</string><string>thd</string><string>oga</string></array></dict>
<dict><key>CFBundleTypeName</key><string>Image files (group)</string><key>CFBundleTypeRole</key><string>Viewer</string><key>LSHandlerRank</key><string>Alternate</string><key>LSItemContentTypes</key><array><string>public.image</string></array></dict>
<dict><key>CFBundleTypeName</key><string>Image files</string><key>CFBundleTypeRole</key><string>Viewer</string><key>LSHandlerRank</key><string>Alternate</string><key>CFBundleTypeExtensions</key><array><string>jpg</string><string>jpeg</string><string>png</string><string>heic</string><string>heif</string><string>gif</string><string>tiff</string><string>tif</string><string>bmp</string><string>webp</string></array></dict>
<dict><key>CFBundleTypeName</key><string>M3U playlists (group)</string><key>CFBundleTypeRole</key><string>Viewer</string><key>LSHandlerRank</key><string>Alternate</string><key>LSItemContentTypes</key><array><string>public.m3u-playlist</string></array></dict>
<dict><key>CFBundleTypeName</key><string>M3U playlists</string><key>CFBundleTypeRole</key><string>Viewer</string><key>LSHandlerRank</key><string>Alternate</string><key>CFBundleTypeExtensions</key><array><string>m3u</string><string>m3u8</string></array></dict>
</array>
</dict></plist>
PLIST
codesign --force --sign - "$APP"
codesign --verify --strict "$APP"
file "$APP/Contents/MacOS/OpenMediaPlayer" | grep arm64
# Preserve the signed native app independently of disk image staging.
if [[ "${OMP_SKIP_DMG:-0}" == 1 ]]; then echo "Local APP ready; DMG creation skipped."; exit 0; fi
# Use the same mount, signature and checksum validation as the local-test assembler.
bash package-dmg.sh "$APP" "$PWD/dist/OpenMediaPlayer-mac-arm64.dmg"
