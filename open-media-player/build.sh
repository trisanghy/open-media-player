#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
test "$(uname -s)" = Darwin
HOST_ARCH="$(uname -m)"
BUILD_ARCH="${OMP_BUILD_ARCH:-$HOST_ARCH}"
case "$HOST_ARCH" in arm64|x86_64) ;; *) echo "Unsupported macOS host" >&2; exit 1;; esac
case "$BUILD_ARCH" in arm64|x86_64) TARGET_ARCHS=("$BUILD_ARCH");; universal) TARGET_ARCHS=(arm64 x86_64);; *) echo "Invalid OMP_BUILD_ARCH" >&2; exit 2;; esac
mkdir -p dist
SOURCE_SHA="${GITHUB_SHA:-$(git rev-parse HEAD)}"
[[ "$SOURCE_SHA" =~ ^[0-9a-f]{40}$ ]]
APP_VERSION="$(/bin/bash ./version.sh "$SOURCE_SHA")"
echo "Building Open Media Player $APP_VERSION ($SOURCE_SHA)"
# Parse first-party Swift sources before extracting dependencies.
# Catch compact enum comparisons that the Swift parser can accept but type checking rejects.
if grep -nE '(==|!=)\.[A-Za-z_]' MediaLibrary.swift MediaEnrichment.swift Localization.swift Spectrum.swift OpenMediaPlayer.swift; then
  echo "ERROR: Swift enum comparisons require spaces around == or !=." >&2
  exit 1
fi
echo "Checking Swift source syntax..."
xcrun swiftc -frontend -parse -swift-version 5 MediaLibrary.swift MediaEnrichment.swift Localization.swift Spectrum.swift OpenMediaPlayer.swift

# Fail early with the compiler/SDK information, before downloading VLCKit.
xcrun swiftc --version
xcrun --sdk macosx --show-sdk-path
SDK="$(xcrun --sdk macosx --show-sdk-path)"
fast="${OMP_FAST_BUILD_CACHE:-}"
if [[ "${CI:-false}" == true || "$BUILD_ARCH" == universal || "${OMP_FAST_BUILD:-1}" != 1 ]]; then fast=""; fi
if [[ -n "$fast" ]]; then
  mkdir -p "$fast"
  # Exactly one compiler generation; SDK/compiler/arch/build flags invalidate it.
  key="$({ xcrun swiftc --version; xcrun clang --version; printf '%s\n' "$SDK" "$BUILD_ARCH" "${DEVELOPER_DIR:-}"; xcrun --sdk macosx --show-sdk-build-version 2>/dev/null || true; shasum -a 256 build.sh prepare-vlckit.sh FrameOutput.h FrameOutput.m; } | shasum -a 256 | awk '{print $1}')"
  compiler="$fast/compiler"
  if [[ ! -f "$compiler/key" || "$(cat "$compiler/key")" != "$key" ]]; then
    rm -rf "$compiler"
    mkdir -p "$compiler"
    printf '%s\n' "$key" > "$compiler/key"
  fi
fi
if [[ -n "$fast" && -f "$compiler/state-probe.ok" ]]; then
  echo "CACHE HIT: SwiftUI SDK compatibility probe"
else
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
  if [[ -n "$fast" ]]; then touch "$compiler/state-probe.ok"; fi
fi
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
digest="$(cat dist/VLCKIT-ARCHIVE-SHA256.txt)"
FRAMEWORK=""
if [[ -n "$fast" ]]; then
  vlc_cache="$fast/vlckit"
  candidate="$vlc_cache/VLCKit.framework"
  if [[ -f "$vlc_cache/key" && "$(cat "$vlc_cache/key")" == "$digest:$BUILD_ARCH" ]] &&
     [[ -f "$candidate/Versions/A/VLCKit" ]] &&
     lipo "$candidate/Versions/A/VLCKit" -verify_arch "${TARGET_ARCHS[@]}" &&
     codesign --verify --deep --strict "$candidate" >/dev/null 2>&1; then
    FRAMEWORK="$candidate"
    echo "CACHE HIT: extracted and verified VLCKit framework"
  fi
fi
if [[ -z "$FRAMEWORK" ]]; then
  tar -xf "$ARCHIVE" -C "$WORK"
  FRAMEWORK="$(find "$WORK" -type d -name VLCKit.framework -print -quit)"
  test -n "$FRAMEWORK"
  if [[ -n "$fast" ]]; then
    rm -rf "$vlc_cache"
    mkdir -p "$vlc_cache"
    ditto "$FRAMEWORK" "$candidate"
    FRAMEWORK="$candidate"
  fi
  VLCBIN="$FRAMEWORK/Versions/A/VLCKit"
  lipo "$VLCBIN" -verify_arch "${TARGET_ARCHS[@]}"
  if [[ "$BUILD_ARCH" != universal && "$(lipo -archs "$VLCBIN")" != "$BUILD_ARCH" ]]; then
    lipo "$VLCBIN" -thin "$BUILD_ARCH" -output "$WORK/VLCKit-$BUILD_ARCH"
    chmod +x "$WORK/VLCKit-$BUILD_ARCH"
    mv "$WORK/VLCKit-$BUILD_ARCH" "$VLCBIN"
  fi
  if [[ -n "$fast" ]]; then
    codesign --force --deep --sign - "$FRAMEWORK"
    codesign --verify --deep --strict "$FRAMEWORK"
    printf '%s\n' "$digest:$BUILD_ARCH" > "$vlc_cache/key"
  fi
fi
mkdir -p "$APP/Contents/Frameworks"
ditto "$FRAMEWORK" "$APP/Contents/Frameworks/VLCKit.framework"
rm -rf "$WORK"
du -sh "$APP"
df -h .
# Keep separate objects and Swift executables for each architecture. The
# same source, deployment target and pinned VLC framework are used for both.
if [[ -n "$fast" ]]; then
  # Stable source paths and mtimes are required by Swift's incremental driver.
  # Keep only one generation of five Swift files and the Objective-C bridge.
  compile_dir="$compiler/inputs"
  mkdir -p "$compile_dir"
  for file in MediaLibrary.swift MediaEnrichment.swift Localization.swift Spectrum.swift OpenMediaPlayer.swift FrameOutput.h FrameOutput.m; do
    if ! cmp -s "$file" "$compile_dir/$file"; then cp "$file" "$compile_dir/$file"; fi
  done
  # The framework and C object paths are stable too.
  arch="$BUILD_ARCH"
  target="$arch-apple-macos13.0"
  if [[ ! -f "$compile_dir/FrameOutput.o" ]]; then
    (cd "$compile_dir" && xcrun clang -target "$target" -isysroot "$SDK" -fobjc-arc -O2 -c FrameOutput.m -o FrameOutput.o)
  else
    echo "CACHE HIT: FrameOutput.o"
  fi
  cat > "$compile_dir/output-map.json" <<'OMP_MAP'
{
  "": {"swift-dependencies":"master.swiftdeps"},
  "MediaLibrary.swift":{"object":"MediaLibrary.o","swift-dependencies":"MediaLibrary.swiftdeps"},
  "MediaEnrichment.swift":{"object":"MediaEnrichment.o","swift-dependencies":"MediaEnrichment.swiftdeps"},
  "Localization.swift":{"object":"Localization.o","swift-dependencies":"Localization.swiftdeps"},
  "Spectrum.swift":{"object":"Spectrum.o","swift-dependencies":"Spectrum.swiftdeps"},
  "OpenMediaPlayer.swift":{"object":"OpenMediaPlayer.o","swift-dependencies":"OpenMediaPlayer.swiftdeps"}
}
OMP_MAP
  echo "FAST BUILD: Swift -O incremental, 2 jobs, $target"
  swift_started=$SECONDS
  if ! (cd "$compile_dir" && xcrun swiftc -target "$target" -sdk "$SDK" -swift-version 5 -O -incremental -driver-show-incremental -j 2 -output-file-map output-map.json -module-cache-path "$compiler/modules" -parse-as-library -import-objc-header FrameOutput.h FrameOutput.o -framework QuartzCore -framework IOKit -F "$vlc_cache" -framework VLCKit -Xlinker -rpath -Xlinker @executable_path/../Frameworks MediaLibrary.swift MediaEnrichment.swift Localization.swift Spectrum.swift OpenMediaPlayer.swift -o OpenMediaPlayer) 2>&1 | tee "$compile_dir/swift-build.log"; then
    echo "===== SWIFT COMPILER ERRORS (before cache invalidation) =====" >&2
    grep -n -m 12 -A 3 -E "(^|[[:space:]])(fatal )?error:" "$compile_dir/swift-build.log" >&2 || true
    rm -rf "$compile_dir"
    echo "Incremental compile failed; cache invalidated. Existing installed app unchanged." >&2
    exit 1
  fi
  echo "BUILD_TIMING swift_compile_seconds=$((SECONDS-swift_started))"
  cp "$compile_dir/OpenMediaPlayer" "dist/OpenMediaPlayer-$arch"
else
SDK="$(xcrun --sdk macosx --show-sdk-path)"
for arch in "${TARGET_ARCHS[@]}"; do
  target="$arch-apple-macos13.0"
  echo "LOCAL COMPILE: $target"
  xcrun clang -target "$target" -isysroot "$SDK" -fobjc-arc -O2 -c FrameOutput.m -o "dist/FrameOutput-$arch.o"
  xcrun swiftc -target "$target" -sdk "$SDK" -swift-version 5 -O -parse-as-library -import-objc-header FrameOutput.h "dist/FrameOutput-$arch.o" -framework QuartzCore -framework IOKit -F "$APP/Contents/Frameworks" -framework VLCKit -Xlinker -rpath -Xlinker @executable_path/../Frameworks MediaLibrary.swift MediaEnrichment.swift Localization.swift Spectrum.swift OpenMediaPlayer.swift -o "dist/OpenMediaPlayer-$arch"
done
fi
if [[ "$BUILD_ARCH" == universal ]]; then
  lipo -create dist/OpenMediaPlayer-arm64 dist/OpenMediaPlayer-x86_64 -output "$APP/Contents/MacOS/OpenMediaPlayer"
else
  cp "dist/OpenMediaPlayer-$BUILD_ARCH" "$APP/Contents/MacOS/OpenMediaPlayer"
fi
chmod +x "$APP/Contents/MacOS/OpenMediaPlayer"
lipo "$APP/Contents/MacOS/OpenMediaPlayer" -verify_arch "${TARGET_ARCHS[@]}"
cp THIRD_PARTY.md "$APP/Contents/Resources/"
mkdir -p "$APP/Contents/Resources/licenses"
cp ../LICENSE "$APP/Contents/Resources/licenses/OpenMediaPlayer-GPL-3.0.txt"
cp licenses/*.txt "$APP/Contents/Resources/licenses/"
cp localization/catalog.json "$APP/Contents/Resources/catalog.json"
cp build-latest-mac.sh "$APP/Contents/Resources/omp-updater.sh"
cp assets/OpenMediaPlayer.icns "$APP/Contents/Resources/OpenMediaPlayer.icns"
cp assets/DJCat.png "$APP/Contents/Resources/DJCat.png"
test -s "$APP/Contents/Resources/DJCat.png"
test -s "$APP/Contents/Resources/OpenMediaPlayer.icns"
cp dist/VLCKIT-ARCHIVE-SHA256.txt "$APP/Contents/Resources/"
otool -L "$APP/Contents/MacOS/OpenMediaPlayer" | grep VLCKit
if ! codesign --verify --deep --strict "$APP/Contents/Frameworks/VLCKit.framework" >/dev/null 2>&1; then
  codesign --force --deep --sign - "$APP/Contents/Frameworks/VLCKit.framework"
fi
BUILD_VERSION="$APP_VERSION"
# Use three-component bundle build number for local self-optimize.
if [[ "$APP_VERSION" =~ ^0\.10\.2\.([0-9]+)$ ]]; then BUILD_VERSION="0.10.$((2000 + BASH_REMATCH[1]))"; fi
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
file "$APP/Contents/MacOS/OpenMediaPlayer"
lipo "$APP/Contents/MacOS/OpenMediaPlayer" -verify_arch "${TARGET_ARCHS[@]}"
# Preserve the signed native app independently of disk image staging.
if [[ "${OMP_SKIP_DMG:-0}" == 1 ]]; then echo "Local APP ready; DMG creation skipped."; exit 0; fi
# Use the same mount, signature and checksum validation as the local-test assembler.
bash package-dmg.sh "$APP" "$PWD/dist/OpenMediaPlayer-mac-$BUILD_ARCH.dmg"
