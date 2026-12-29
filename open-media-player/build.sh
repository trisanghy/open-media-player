#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
test "$(uname -s)" = Darwin
HOST_ARCH="$(uname -m)"
BUILD_ARCH="${OMP_BUILD_ARCH:-$HOST_ARCH}"
case "$HOST_ARCH" in arm64|x86_64) ;; *) echo "Unsupported macOS host" >&2; exit 1;; esac
case "$BUILD_ARCH" in arm64|x86_64) TARGET_ARCHS=("$BUILD_ARCH");; universal) TARGET_ARCHS=(arm64 x86_64);; *) echo "Invalid OMP_BUILD_ARCH" >&2; exit 2;; esac
mkdir -p dist
build_total_started=$SECONDS
phase_started=$SECONDS
SOURCE_SHA="${GITHUB_SHA:-$(git rev-parse HEAD)}"
[[ "$SOURCE_SHA" =~ ^[0-9a-f]{40}$ ]]
APP_VERSION="$(/bin/bash ./version.sh "$SOURCE_SHA")"
echo "Building Open Media Player $APP_VERSION ($SOURCE_SHA)"
# Parse first-party Swift sources before extracting dependencies.
# Catch compact enum comparisons that the Swift parser can accept but type checking rejects.
if grep -nE '(==|!=)\.[A-Za-z_]' MediaLibrary.swift MediaEnrichment.swift Localization.swift Spectrum.swift PopupTheme.swift NativeScroll.swift SettingsPresentation.swift VersionUpdater.swift LyricsPresentation.swift MusicLayout.swift MusicArtwork.swift MetadataTools.swift PlayerShellLayout.swift SystemVolume.swift ThumbnailCache.swift LibraryGrid.swift PlaybackTransport.swift SystemPlaybackControls.swift PhotoPresentation.swift KeyboardShortcuts.swift PlaybackPersistence.swift SongEditorState.swift DeviceStorage.swift OpenMediaPlayer.swift PlayerArtworkState.swift PlayerBenchmark.swift PlayerCredits.swift PlayerInputBridge.swift PlayerLocalLyrics.swift PlayerLyricsCommunity.swift PlayerMediaGestures.swift PlayerNativeVideo.swift PlayerPiP.swift PlayerState.swift PlayerStateAudio.swift PlayerStateEnrichment.swift PlayerStateFiles.swift PlayerStateLibrary.swift PlayerStateMetadata.swift PlayerStatePhotos.swift PlayerStatePlayback.swift PlayerStateStartup.swift PlayerStateVideo.swift PlayerTVOutput.swift PlayerView.swift PlayerViewBenchmarkA.swift PlayerViewBenchmarkB.swift PlayerViewDevices.swift PlayerViewFullscreen.swift PlayerViewGestures.swift PlayerViewLibrary.swift PlayerViewLibraryActions.swift PlayerViewLifecycle.swift PlayerViewMenus.swift PlayerViewNavigation.swift PlayerViewPreferences.swift PlayerViewPresentation.swift PlayerViewShell.swift PlayerViewSongEditor.swift PlayerViewSupport.swift PlayerViewTransportSettings.swift PlayerWindowSupport.swift; then
  echo "ERROR: Swift enum comparisons require spaces around == or !=." >&2
  exit 1
fi
echo "OMP_BUILD_STAGE 47 Kiểm tra cú pháp Swift"
echo "Checking Swift source syntax..."
xcrun swiftc -frontend -parse -swift-version 5 MediaLibrary.swift MediaEnrichment.swift Localization.swift Spectrum.swift PopupTheme.swift NativeScroll.swift SettingsPresentation.swift VersionUpdater.swift LyricsPresentation.swift MusicLayout.swift MusicArtwork.swift MetadataTools.swift PlayerShellLayout.swift SystemVolume.swift ThumbnailCache.swift LibraryGrid.swift PlaybackTransport.swift SystemPlaybackControls.swift PhotoPresentation.swift KeyboardShortcuts.swift PlaybackPersistence.swift SongEditorState.swift DeviceStorage.swift OpenMediaPlayer.swift PlayerArtworkState.swift PlayerBenchmark.swift PlayerCredits.swift PlayerInputBridge.swift PlayerLocalLyrics.swift PlayerLyricsCommunity.swift PlayerMediaGestures.swift PlayerNativeVideo.swift PlayerPiP.swift PlayerState.swift PlayerStateAudio.swift PlayerStateEnrichment.swift PlayerStateFiles.swift PlayerStateLibrary.swift PlayerStateMetadata.swift PlayerStatePhotos.swift PlayerStatePlayback.swift PlayerStateStartup.swift PlayerStateVideo.swift PlayerTVOutput.swift PlayerView.swift PlayerViewBenchmarkA.swift PlayerViewBenchmarkB.swift PlayerViewDevices.swift PlayerViewFullscreen.swift PlayerViewGestures.swift PlayerViewLibrary.swift PlayerViewLibraryActions.swift PlayerViewLifecycle.swift PlayerViewMenus.swift PlayerViewNavigation.swift PlayerViewPreferences.swift PlayerViewPresentation.swift PlayerViewShell.swift PlayerViewSongEditor.swift PlayerViewSupport.swift PlayerViewTransportSettings.swift PlayerWindowSupport.swift
echo "BUILD_TIMING swift_parse_seconds=$((SECONDS-phase_started))"
phase_started=$SECONDS

# Fail early with the compiler/SDK information, before downloading VLCKit.
xcrun swiftc --version
xcrun --sdk macosx --show-sdk-path
SDK="$(xcrun --sdk macosx --show-sdk-path)"
fast="${OMP_FAST_BUILD_CACHE:-}"
if [[ ( "${CI:-false}" == true && "${OMP_CI_FAST_BUILD:-0}" != 1 ) || "$BUILD_ARCH" == universal || "${OMP_FAST_BUILD:-1}" != 1 ]]; then fast=""; fi
if [[ -n "$fast" ]]; then
  mkdir -p "$fast"
  # Exactly one compiler generation; SDK/compiler/arch/build flags invalidate it.
  key="$({ xcrun swiftc --version; xcrun clang --version; printf '%s\n' "$SDK" "$BUILD_ARCH" "${DEVELOPER_DIR:-}"; xcrun --sdk macosx --show-sdk-build-version 2>/dev/null || true; shasum -a 256 build.sh prepare-vlckit.sh FrameOutput.h FrameOutput.m RustSearchCore.rs RustSearchBenchmark.swift; } | shasum -a 256 | awk '{print $1}')"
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
echo "BUILD_TIMING compiler_setup_seconds=$((SECONDS-phase_started))"
phase_started=$SECONDS
echo "OMP_BUILD_STAGE 50 Chuẩn bị framework VLC"
APP="$PWD/dist/Open Media Player.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
# The official archive is verified against the fixed digest recorded by previous CI.
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
# Bound each VLC sub-operation and emit progress even while a command is quiet.
# stdout is inherited: prepare-vlckit stdout remains a single archive path.
vlc_step(){
  local limit="$1" label="$2"; shift 2
  python3 -u - "$limit" "$label" "$@" <<'OMP_VLC_STEP_PY'
import os, signal, subprocess, sys, time
limit, label = int(sys.argv[1]), sys.argv[2]
started = time.monotonic()
print("OMP_VLC_STAGE " + label, file=sys.stderr, flush=True)
p = subprocess.Popen(sys.argv[3:], stdin=subprocess.DEVNULL, start_new_session=True)
def stop(sig):
    try:
        os.killpg(p.pid, sig)
    except ProcessLookupError:
        pass
def terminate(code):
    stop(signal.SIGTERM)
    try:
        p.wait(timeout=5)
    except subprocess.TimeoutExpired:
        stop(signal.SIGKILL)
        p.wait()
    raise SystemExit(code)
signal.signal(signal.SIGTERM, lambda *_: terminate(143))
signal.signal(signal.SIGINT, lambda *_: terminate(130))
while True:
    elapsed = time.monotonic() - started
    try:
        rc = p.wait(timeout=max(0.1, min(15, limit-elapsed)))
        if rc:
            print("OMP_VLC_STAGE ERROR %s rc=%s" % (label, rc), file=sys.stderr, flush=True)
        raise SystemExit(rc if rc >= 0 else 128-rc)
    except subprocess.TimeoutExpired:
        elapsed = time.monotonic() - started
        if elapsed >= limit:
            print("OMP_VLC_STAGE TIMEOUT %s after %ds" % (label, limit), file=sys.stderr, flush=True)
            terminate(124)
        print("OMP_VLC_STAGE %s (%ds / %ds)" % (label, elapsed, limit), file=sys.stderr, flush=True)
OMP_VLC_STEP_PY
}
if [[ "${CI:-false}" == true ]]; then
  cache_dir="${OMP_CI_VLC_CACHE:-$WORK}"
elif [[ -n "$fast" ]]; then
  # The independent launchd worker should not need protected Downloads access.
  cache_dir="$fast/archives"
else
  cache_dir="$HOME/Downloads"
fi
mkdir -p "$cache_dir"
echo "OMP_VLC_STAGE Cache archive: $cache_dir"
ARCHIVE="$(vlc_step 600 "Chuẩn bị archive VLC" /bin/bash ./prepare-vlckit.sh "$cache_dir")"
vlc_step 90 "Tính SHA256 archive VLC" shasum -a 256 "$ARCHIVE" | awk '{print $1}' > dist/VLCKIT-ARCHIVE-SHA256.txt
digest="$(cat dist/VLCKIT-ARCHIVE-SHA256.txt)"
FRAMEWORK=""
if [[ -n "$fast" ]]; then
  vlc_cache="$fast/vlckit"
  candidate="$vlc_cache/VLCKit.framework"
  if [[ -f "$vlc_cache/key" && "$(cat "$vlc_cache/key")" == "$digest:$BUILD_ARCH" ]] &&
     [[ -f "$candidate/Versions/A/VLCKit" ]] &&
     lipo "$candidate/Versions/A/VLCKit" -verify_arch "${TARGET_ARCHS[@]}" &&
     vlc_step 180 "Xác minh chữ ký cache VLC" codesign --verify --deep --strict "$candidate" >/dev/null; then
    FRAMEWORK="$candidate"
    echo "CACHE HIT: extracted and verified VLCKit framework"
  fi
fi
if [[ -z "$FRAMEWORK" ]]; then
  vlc_step 300 "Giải nén framework VLC" tar -xf "$ARCHIVE" -C "$WORK"
  FRAMEWORK="$(find "$WORK" -type d -name VLCKit.framework -print -quit)"
  test -n "$FRAMEWORK"
  if [[ -n "$fast" ]]; then
    rm -rf "$vlc_cache"
    mkdir -p "$vlc_cache"
    vlc_step 180 "Sao chép framework vào cache" ditto "$FRAMEWORK" "$candidate"
    FRAMEWORK="$candidate"
  fi
  VLCBIN="$FRAMEWORK/Versions/A/VLCKit"
  lipo "$VLCBIN" -verify_arch "${TARGET_ARCHS[@]}"
  if [[ "$BUILD_ARCH" != universal && "$(lipo -archs "$VLCBIN")" != "$BUILD_ARCH" ]]; then
    vlc_step 120 "Tách kiến trúc VLC" lipo "$VLCBIN" -thin "$BUILD_ARCH" -output "$WORK/VLCKit-$BUILD_ARCH"
    chmod +x "$WORK/VLCKit-$BUILD_ARCH"
    mv "$WORK/VLCKit-$BUILD_ARCH" "$VLCBIN"
  fi
  if [[ -n "$fast" ]]; then
    vlc_step 180 "Ký framework VLC" codesign --force --deep --sign - "$FRAMEWORK"
    vlc_step 180 "Xác minh framework VLC" codesign --verify --deep --strict "$FRAMEWORK"
    printf '%s\n' "$digest:$BUILD_ARCH" > "$vlc_cache/key"
  fi
fi
mkdir -p "$APP/Contents/Frameworks"
vlc_step 180 "Sao chép VLC vào app" ditto "$FRAMEWORK" "$APP/Contents/Frameworks/VLCKit.framework"
rm -rf "$WORK"
echo "BUILD_TIMING framework_prepare_seconds=$((SECONDS-phase_started))"
du -sh "$APP"
df -h .
# ARM64 Rust/Swift hybrid experiment. Never download or mutate a toolchain
# implicitly. The original Swift engine remains the safe fallback.
rust_flags=()
rust_engine=swift
prepare_rust_search(){
  local arch="$1" candidate rustc_path="" archive native_log native_libs report target
  local rust_cache="" rust_key="" rust_started=$SECONDS stage_dir="" phase_start rust_s=0 swift_s=0 ab_s=0 cache_hit=false
  local rust_version="" rust_libdir="" cache_manifest=""
  rust_flags=(); rust_engine=swift
  report="$PWD/$APP/Contents/Resources/omp-rust-search-$arch.json"
  # APP is normally a relative dist path; also accept an absolute path.
  case "$APP" in /*) report="$APP/Contents/Resources/omp-rust-search-$arch.json";; esac
  mkdir -p "$(dirname "$report")"
  printf '%s\n' '{"status":"SWIFT_FALLBACK"}' > "$report"
  if [[ "$arch" != "$HOST_ARCH" || "${OMP_RUST_SEARCH_BUILD:-1}" != 1 ]]; then
    echo "OMP_RUST_SEARCH: SWIFT_FALLBACK (non-native build or explicitly disabled)"
    return 0
  fi
  case "$arch" in arm64) target=aarch64-apple-darwin;; x86_64) target=x86_64-apple-darwin;; *) return 0;; esac
  for candidate in "$(command -v rustc || true)" "$HOME/.cargo/bin/rustc" "$HOME"/.rustup/toolchains/*"$target"/bin/rustc "$HOME"/Library/Application\ Support/AllSelfOptimize/profiles/iptv/toolchains/rust/rustup/toolchains/*"$target"/bin/rustc; do
    if [[ -n "$candidate" && -x "$candidate" ]] && "$candidate" --version >/dev/null 2>&1; then rustc_path="$candidate"; break; fi
  done
  if [[ -z "$rustc_path" ]]; then
    printf '%s\n' '{"status":"RUST_TOOLCHAIN_MISSING"}' > "$report"
    echo "OMP_RUST_SEARCH: RUST_TOOLCHAIN_MISSING; using Swift"
    return 0
  fi
  echo "OMP_BUILD_STAGE 53 Kiểm tra cache Rust"
  archive="$PWD/dist/libomp_rust_search.a"
  native_log="$PWD/dist/rust-search-build.log"
  # Installer's fast cache is private and already serialized by its update
  # lock. A cache entry is valid only for the exact compiler, SDK, target,
  # flags, and complete set of source inputs to the parity executable.
  if [[ -n "$fast" ]]; then
    rust_version="$("$rustc_path" -vV)" || rust_version=""
    rust_libdir="$("$rustc_path" --print target-libdir --target "$target")" || rust_libdir=""
    if [[ -n "$rust_version" && -d "$rust_libdir" ]]; then
      rust_key="$({ printf '%s\n' 'omp-rust-hybrid-cache-v5' "$rustc_path" "$rust_version" "$rust_libdir" "$SDK" "$target" 'macos13.0 opt-level=3 panic=abort swift5 -O' "${DEVELOPER_DIR:-}"; xcrun swiftc --version; xcrun clang --version; xcrun --sdk macosx --show-sdk-build-version 2>/dev/null || true; shasum -a 256 build.sh validate-rust-report.py RustSearchCore.rs RustSearchBenchmark.swift MediaLibrary.swift MediaEnrichment.swift FrameOutput.h; } | shasum -a 256 | awk '{print $1}')" || rust_key=""
      if [[ "$rust_key" =~ ^[a-f0-9]{64}$ ]]; then
        rust_cache="$fast/rust-hybrid-$arch"
        if [[ -f "$rust_cache/key" && "$(cat "$rust_cache/key")" == "$rust_key" &&
              -s "$rust_cache/libomp_rust_search.a" && -s "$rust_cache/report.json" &&
              -s "$rust_cache/native-libs.txt" && -s "$rust_cache/SHA256SUMS" ]] &&
           (cd "$rust_cache" && shasum -a 256 -c SHA256SUMS >/dev/null 2>&1) &&
           python3 validate-rust-report.py "$rust_cache/report.json"; then
          archive="$rust_cache/libomp_rust_search.a"
          native_libs="$(cat "$rust_cache/native-libs.txt")"
          cp "$rust_cache/report.json" "$report"
          cache_hit=true
          echo "CACHE HIT: validated Rust archive and parity report"
        else
          # Stage privately. Failed builds never publish a partial cache.
          # The regular installer work directory is removed on exit.
          stage_dir="$(mktemp -d "$PWD/dist/rust-search-stage.XXXXXX")"
          archive="$stage_dir/libomp_rust_search.a"
        fi
      fi
    fi
  fi
  if [[ "$cache_hit" != true ]]; then
  echo "OMP_BUILD_STAGE 55 Biên dịch Rust native"
  # Run actual Rust unit tests on the same native target before linking.
  # On failure, keep the existing Swift application path, never cache failure.
  phase_start=$SECONDS
  if ! MACOSX_DEPLOYMENT_TARGET=13.0 "$rustc_path" --edition=2021 --test --target "$target" -C opt-level=2 RustSearchCore.rs -o dist/omp-rust-unit-check > "$native_log.tests" 2>&1 ||
     ! dist/omp-rust-unit-check --test-threads=1 >> "$native_log.tests" 2>&1; then
    printf '%s\n' '{"status":"RUST_UNIT_TEST_FAILED"}' > "$report"
    echo "OMP_RUST_CORE: RUST_UNIT_TEST_FAILED; using Swift"
    tail -30 "$native_log.tests" || true
    return 0
  fi
  echo "BUILD_TIMING rust_unit_test_seconds=$((SECONDS-phase_start))"
  echo "OMP_RUST_CORE: UNIT_TEST_PASS (fresh)"
  phase_start=$SECONDS
  if ! MACOSX_DEPLOYMENT_TARGET=13.0 "$rustc_path" --edition=2021 --crate-type staticlib --target "$target" -C opt-level=3 -C panic=abort --print native-static-libs RustSearchCore.rs -o "$archive" > "$native_log" 2>&1 || [[ ! -s "$archive" ]]; then
    printf '%s\n' '{"status":"RUST_COMPILE_FAILED"}' > "$report"
    echo "OMP_RUST_SEARCH: RUST_COMPILE_FAILED; using Swift"
    tail -20 "$native_log" || true
    return 0
  fi
  rust_s=$((SECONDS-phase_start))
  native_libs="$(sed -n 's/^.*native-static-libs: //p' "$native_log" | tail -1)"
  fi
  local -a link_flags
  link_flags=("$archive")
  local flag
  # rustc's documented native-static-libs output contains linker arguments.
  for flag in $native_libs; do link_flags+=(-Xlinker "$flag"); done
  if [[ "$cache_hit" != true ]]; then
  echo "OMP_BUILD_STAGE 58 Biên dịch kiểm tra Swift/Rust"
  phase_start=$SECONDS
  if ! xcrun swiftc -target "$arch-apple-macos13.0" -sdk "$SDK" -swift-version 5 -O -parse-as-library -D OMP_RUST_SEARCH -import-objc-header FrameOutput.h MediaLibrary.swift MediaEnrichment.swift RustSearchBenchmark.swift "${link_flags[@]}" -o dist/omp-rust-search-check > "$native_log.swift" 2>&1; then
    printf '%s\n' '{"status":"RUST_SWIFT_LINK_FAILED"}' > "$report"
    echo "OMP_RUST_SEARCH: RUST_SWIFT_LINK_FAILED; using Swift"
    tail -80 "$native_log.swift" || true
    return 0
  fi
  swift_s=$((SECONDS-phase_start))
  echo "OMP_BUILD_STAGE 61 Đối chiếu Rust và Swift A/B"
  phase_start=$SECONDS
  if ! dist/omp-rust-search-check "$report" > "$native_log.ab" 2>&1; then
    tail -80 "$native_log.ab" || true
    printf '%s\n' '{"status":"PARITY_FAILED"}' > "$report"
    echo "OMP_RUST_SEARCH: PARITY_FAILED; using Swift"
    return 0
  fi
  cat "$native_log.ab"
  if ! python3 validate-rust-report.py "$report"; then
    printf '%s\n' '{"status":"PARITY_REPORT_INVALID"}' > "$report"
    echo "OMP_RUST_SEARCH: PARITY_REPORT_INVALID; using Swift"
    return 0
  fi
  ab_s=$((SECONDS-phase_start))
  if [[ -n "$stage_dir" && -n "$rust_cache" ]]; then
    cp "$report" "$stage_dir/report.json"
    printf '%s\n' "$native_libs" > "$stage_dir/native-libs.txt"
    printf '%s\n' "$rust_key" > "$stage_dir/key"
    (cd "$stage_dir" && shasum -a 256 libomp_rust_search.a report.json native-libs.txt > SHA256SUMS)
    # Only the serialized local installer publishes this fixed cache path.
    rm -rf "$rust_cache"
    mv "$stage_dir" "$rust_cache"
    archive="$rust_cache/libomp_rust_search.a"
    link_flags[0]="$archive"
  fi
  fi
  if grep -Eq '"decision"[[:space:]]*:[[:space:]]*"ENABLE"' "$report"; then
    rust_flags=(-D OMP_RUST_SEARCH "${link_flags[@]}")
    rust_engine=rust
  else
    echo "OMP_RUST_CORE: no module met A/B policy; Swift-only executable"
  fi
  # Keep the cached parity data immutable. Add current-build provenance and
  # timing only to the installed report. Never present cached timing as new.
  local total_s=$((SECONDS-rust_started))
  if command -v python3 >/dev/null 2>&1; then
    python3 - "$report" "$cache_hit" "$rust_s" "$swift_s" "$ab_s" "$total_s" <<'OMP_RUST_REPORT' || true
import json,sys,os
p,hit,r,s,a,t=sys.argv[1:]
with open(p,encoding="utf-8") as f: d=json.load(f)
d.update({"cacheHit":hit=="true","parityMeasuredThisBuild":hit!="true","buildTimingSeconds":{"rustCompile":int(r),"swiftParityCompile":int(s),"parityAB":int(a),"totalPrepare":int(t)}})
with open(p+".tmp", "w",encoding="utf-8") as f: json.dump(d,f,sort_keys=True)
os.replace(p+".tmp",p)
OMP_RUST_REPORT
  fi
  if [[ "$cache_hit" == true ]]; then echo "OMP_RUST_CORE: UNIT_TEST_CACHED (historical)"; fi
  echo "BUILD_TIMING rust_search_cache=$cache_hit rust_compile_seconds=$rust_s swift_parity_compile_seconds=$swift_s parity_ab_seconds=$ab_s rust_prepare_total_seconds=$total_s"
  echo "OMP_RUST_SEARCH: Native Rust modules A/B evaluated (cache=$cache_hit, link=$rust_engine)"
}
# Native Self Optimize CI must prove the benchmark completed before compiling
# the app. Local installs retain Swift fallback; a valid report may reject
# individual Rust modules for parity or performance without failing CI.
require_rust_report(){
  local arch="$1" report="$APP/Contents/Resources/omp-rust-search-$1.json"
  [[ "$arch" == "$HOST_ARCH" ]] || return 0
  if [[ "${OMP_REQUIRE_RUST_AB:-0}" != 1 && ( "${CI:-false}" != true || "${GITHUB_REF:-}" != refs/heads/experiment/open-media-player-self-optimize ) ]]; then
    return 0
  fi
  if ! python3 validate-rust-report.py "$report"; then
    echo "ERROR: Native Self Optimize CI requires a completed Rust A/B report; refusing preview." >&2
    return 1
  fi
  echo "OMP_RUST_GATE: complete validated A/B report"
}
# Reuse a first-party object only for an exact source/toolchain/architecture key.
compile_frame_output(){
  local arch="$1" target="$2" out="$3" key dir obj expected actual reusable
  key="$({ printf '%s\n' 'omp-frame-output-v1' "$target" "$SDK" '-fobjc-arc -O2'; xcrun clang --version; xcrun --sdk macosx --show-sdk-build-version; shasum -a 256 FrameOutput.h FrameOutput.m; } | shasum -a 256 | awk '{print $1}')"
  reusable="dist/build-reuse/frame-output/$arch"
  if [[ "${OMP_REUSE_COMPONENTS:-1}" == 1 ]]; then
    for dir in "previews-local/build-reuse/frame-output/$arch" "${OMP_CI_COMPONENT_CACHE:-$WORK}/frame-output/$arch"; do
      obj="$dir/FrameOutput.o"
      [[ -s "$obj" && "$(cat "$dir/component.key" 2>/dev/null || true)" == "$key" && -s "$dir/component.sha256" ]] || continue
      expected="$(cat "$dir/component.sha256")"
      actual="$(shasum -a 256 "$obj" | awk '{print $1}')"
      if [[ "$expected" == "$actual" ]] && lipo "$obj" -verify_arch "$arch" >/dev/null 2>&1; then
        cp "$obj" "$out"
        echo "CACHE HIT: exact first-party FrameOutput.o ($dir)"
        break
      fi
    done
  fi
  if [[ ! -s "$out" ]]; then xcrun clang -target "$target" -isysroot "$SDK" -fobjc-arc -O2 -c FrameOutput.m -o "$out"; fi
  mkdir -p "$reusable"
  cp "$out" "$reusable/FrameOutput.o"
  printf '%s\n' "$key" > "$reusable/component.key"
  shasum -a 256 "$out" | awk '{print $1}' > "$reusable/component.sha256"
  if [[ -n "${OMP_CI_COMPONENT_CACHE:-}" ]]; then
    dir="$OMP_CI_COMPONENT_CACHE/frame-output/$arch"
    mkdir -p "$dir"
    cp "$reusable/FrameOutput.o" "$reusable/component.key" "$reusable/component.sha256" "$dir/"
  fi
}
# Compile and cache the standalone native macOS IOKit MTP helper (android-file-transfer-linux, LGPL-2.1).
compile_mtp_helper(){
  local arch="$1" target="$2" out="$3" key dir bin expected actual reusable mtp_dir
  mtp_dir="vendor/aft-mtp"
  key="$({ printf '%s\n' 'omp-mtp-helper-v1' "$target" "$SDK" '-std=c++17 -O2'; xcrun clang++ --version; xcrun --sdk macosx --show-sdk-build-version; find "$mtp_dir" -type f \( -name '*.cpp' -o -name '*.h' \) | sort | xargs shasum -a 256; } | shasum -a 256 | awk '{print $1}')"
  reusable="dist/build-reuse/mtp-helper/$arch"
  if [[ "${OMP_REUSE_COMPONENTS:-1}" == 1 ]]; then
    for dir in "previews-local/build-reuse/mtp-helper/$arch" "${OMP_CI_COMPONENT_CACHE:-$WORK}/mtp-helper/$arch"; do
      bin="$dir/omp-mtp-helper"
      [[ -x "$bin" && "$(cat "$dir/component.key" 2>/dev/null || true)" == "$key" && -s "$dir/component.sha256" ]] || continue
      expected="$(cat "$dir/component.sha256")"
      actual="$(shasum -a 256 "$bin" | awk '{print $1}')"
      if [[ "$expected" == "$actual" ]] && lipo "$bin" -verify_arch "$arch" >/dev/null 2>&1; then
        cp "$bin" "$out"
        chmod +x "$out"
        echo "CACHE HIT: exact omp-mtp-helper ($dir)"
        break
      fi
    done
  fi
  if [[ ! -x "$out" ]]; then
    echo "OMP_BUILD_STAGE 62 Biên dịch MTP native (IOKit)"
    xcrun clang++ -target "$target" -isysroot "$SDK" -std=c++17 -O2 -pthread \
      -D_LARGEFILE_SOURCE=1 -D_FILE_OFFSET_BITS=64 \
      -I"$mtp_dir" -I"$mtp_dir/mtp/backend/darwin" -I"$mtp_dir/mtp/backend/posix" \
      -framework IOKit -framework CoreFoundation \
      "$mtp_dir/omp_mtp_helper.cpp" \
      "$mtp_dir/mtp/ByteArray.cpp" \
      "$mtp_dir/mtp/log.cpp" \
      "$mtp_dir/mtp/version.cpp" \
      "$mtp_dir/mtp/ptp/DataTypeCode.cpp" \
      "$mtp_dir/mtp/ptp/Device.cpp" \
      "$mtp_dir/mtp/ptp/DeviceProperty.cpp" \
      "$mtp_dir/mtp/ptp/EventCode.cpp" \
      "$mtp_dir/mtp/ptp/Messages.cpp" \
      "$mtp_dir/mtp/ptp/ObjectFormat.cpp" \
      "$mtp_dir/mtp/ptp/ObjectProperty.cpp" \
      "$mtp_dir/mtp/ptp/OperationCode.cpp" \
      "$mtp_dir/mtp/ptp/PipePacketer.cpp" \
      "$mtp_dir/mtp/ptp/Response.cpp" \
      "$mtp_dir/mtp/ptp/Session.cpp" \
      "$mtp_dir/mtp/usb/DeviceBusyException.cpp" \
      "$mtp_dir/mtp/usb/BulkPipe.cpp" \
      "$mtp_dir/mtp/usb/Request.cpp" \
      "$mtp_dir/mtp/backend/posix/FileHandler.cpp" \
      "$mtp_dir/mtp/backend/posix/Exception.cpp" \
      "$mtp_dir/mtp/backend/darwin/usb/Context.cpp" \
      "$mtp_dir/mtp/backend/darwin/usb/Device.cpp" \
      "$mtp_dir/mtp/backend/darwin/usb/DeviceDescriptor.cpp" \
      "$mtp_dir/mtp/backend/darwin/usb/Exception.cpp" \
      "$mtp_dir/mtp/backend/darwin/usb/Interface.cpp" \
      -o "$out"
    chmod +x "$out"
  fi
  mkdir -p "$reusable"
  cp "$out" "$reusable/omp-mtp-helper"
  printf '%s\n' "$key" > "$reusable/component.key"
  shasum -a 256 "$out" | awk '{print $1}' > "$reusable/component.sha256"
  if [[ -n "${OMP_CI_COMPONENT_CACHE:-}" ]]; then
    dir="$OMP_CI_COMPONENT_CACHE/mtp-helper/$arch"
    mkdir -p "$dir"
    cp "$reusable/omp-mtp-helper" "$reusable/component.key" "$reusable/component.sha256" "$dir/"
  fi
}
# Keep separate objects and Swift executables for each architecture.
if [[ -n "$fast" ]]; then
  # Stable source paths and mtimes are required by Swift's incremental driver.
  # Keep only one generation of five Swift files and the Objective-C bridge.
  prepare_rust_search "$BUILD_ARCH"
  require_rust_report "$BUILD_ARCH"
  compile_dir="$compiler/inputs"
  # Link inputs are part of executable identity. Do not trust Swift's
  # incremental driver to notice an independently rebuilt static archive.
  link_key="$({ printf '%s\n' "$rust_engine" "$digest" "${rust_flags[@]+"${rust_flags[@]}"}"; if [[ "$rust_engine" == rust ]]; then shasum -a 256 "${rust_flags[2]}"; fi; } | shasum -a 256 | awk '{print $1}')"
  if [[ -d "$compile_dir" && "$(cat "$compile_dir/link-key" 2>/dev/null || true)" != "$link_key" ]]; then rm -rf "$compile_dir"; fi
  mkdir -p "$compile_dir"
  printf '%s\n' "$rust_engine" > "$compile_dir/rust-engine"
  printf '%s\n' "$link_key" > "$compile_dir/link-key"
  for file in MediaLibrary.swift MediaEnrichment.swift Localization.swift Spectrum.swift PopupTheme.swift NativeScroll.swift SettingsPresentation.swift VersionUpdater.swift LyricsPresentation.swift MusicLayout.swift MusicArtwork.swift MetadataTools.swift PlayerShellLayout.swift SystemVolume.swift ThumbnailCache.swift LibraryGrid.swift PlaybackTransport.swift SystemPlaybackControls.swift PhotoPresentation.swift KeyboardShortcuts.swift PlaybackPersistence.swift SongEditorState.swift DeviceStorage.swift OpenMediaPlayer.swift PlayerArtworkState.swift PlayerBenchmark.swift PlayerCredits.swift PlayerInputBridge.swift PlayerLocalLyrics.swift PlayerLyricsCommunity.swift PlayerMediaGestures.swift PlayerNativeVideo.swift PlayerPiP.swift PlayerState.swift PlayerStateAudio.swift PlayerStateEnrichment.swift PlayerStateFiles.swift PlayerStateLibrary.swift PlayerStateMetadata.swift PlayerStatePhotos.swift PlayerStatePlayback.swift PlayerStateStartup.swift PlayerStateVideo.swift PlayerTVOutput.swift PlayerView.swift PlayerViewBenchmarkA.swift PlayerViewBenchmarkB.swift PlayerViewDevices.swift PlayerViewFullscreen.swift PlayerViewGestures.swift PlayerViewLibrary.swift PlayerViewLibraryActions.swift PlayerViewLifecycle.swift PlayerViewMenus.swift PlayerViewNavigation.swift PlayerViewPreferences.swift PlayerViewPresentation.swift PlayerViewShell.swift PlayerViewSongEditor.swift PlayerViewSupport.swift PlayerViewTransportSettings.swift PlayerWindowSupport.swift FrameOutput.h FrameOutput.m; do
    if ! cmp -s "$file" "$compile_dir/$file"; then cp "$file" "$compile_dir/$file"; fi
  done
  # The framework and C object paths are stable too.
  arch="$BUILD_ARCH"
  target="$arch-apple-macos13.0"
  compile_frame_output "$arch" "$target" "$compile_dir/FrameOutput.o"
  compile_mtp_helper "$arch" "$target" "dist/omp-mtp-helper-$arch"
  cat > "$compile_dir/output-map.json" <<'OMP_MAP'
{
  "": {"swift-dependencies":"master.swiftdeps"},
  "MediaLibrary.swift":{"object":"MediaLibrary.o","swift-dependencies":"MediaLibrary.swiftdeps"},
  "MediaEnrichment.swift":{"object":"MediaEnrichment.o","swift-dependencies":"MediaEnrichment.swiftdeps"},
  "Localization.swift":{"object":"Localization.o","swift-dependencies":"Localization.swiftdeps"},
  "Spectrum.swift":{"object":"Spectrum.o","swift-dependencies":"Spectrum.swiftdeps"},
  "PopupTheme.swift":{"object":"PopupTheme.o","swift-dependencies":"PopupTheme.swiftdeps"},
  "NativeScroll.swift":{"object":"NativeScroll.o","swift-dependencies":"NativeScroll.swiftdeps"},
  "SettingsPresentation.swift":{"object":"SettingsPresentation.o","swift-dependencies":"SettingsPresentation.swiftdeps"},
  "VersionUpdater.swift":{"object":"VersionUpdater.o","swift-dependencies":"VersionUpdater.swiftdeps"},
  "LyricsPresentation.swift":{"object":"LyricsPresentation.o","swift-dependencies":"LyricsPresentation.swiftdeps"},
  "MusicLayout.swift":{"object":"MusicLayout.o","swift-dependencies":"MusicLayout.swiftdeps"},
  "MusicArtwork.swift":{"object":"MusicArtwork.o","swift-dependencies":"MusicArtwork.swiftdeps"},
  "MetadataTools.swift":{"object":"MetadataTools.o","swift-dependencies":"MetadataTools.swiftdeps"},
  "PlayerShellLayout.swift":{"object":"PlayerShellLayout.o","swift-dependencies":"PlayerShellLayout.swiftdeps"},
  "SystemVolume.swift":{"object":"SystemVolume.o","swift-dependencies":"SystemVolume.swiftdeps"},
  "ThumbnailCache.swift":{"object":"ThumbnailCache.o","swift-dependencies":"ThumbnailCache.swiftdeps"},
  "LibraryGrid.swift":{"object":"LibraryGrid.o","swift-dependencies":"LibraryGrid.swiftdeps"},
  "PlaybackTransport.swift":{"object":"PlaybackTransport.o","swift-dependencies":"PlaybackTransport.swiftdeps"},
  "SystemPlaybackControls.swift":{"object":"SystemPlaybackControls.o","swift-dependencies":"SystemPlaybackControls.swiftdeps"},
  "PhotoPresentation.swift":{"object":"PhotoPresentation.o","swift-dependencies":"PhotoPresentation.swiftdeps"},
  "KeyboardShortcuts.swift":{"object":"KeyboardShortcuts.o","swift-dependencies":"KeyboardShortcuts.swiftdeps"},
  "PlaybackPersistence.swift":{"object":"PlaybackPersistence.o","swift-dependencies":"PlaybackPersistence.swiftdeps"},
  "SongEditorState.swift":{"object":"SongEditorState.o","swift-dependencies":"SongEditorState.swiftdeps"},
  "DeviceStorage.swift":{"object":"DeviceStorage.o","swift-dependencies":"DeviceStorage.swiftdeps"},
  "OpenMediaPlayer.swift":{"object":"OpenMediaPlayer.o","swift-dependencies":"OpenMediaPlayer.swiftdeps"},
  "PlayerArtworkState.swift":{"object":"PlayerArtworkState.o","swift-dependencies":"PlayerArtworkState.swiftdeps"},
  "PlayerBenchmark.swift":{"object":"PlayerBenchmark.o","swift-dependencies":"PlayerBenchmark.swiftdeps"},
  "PlayerCredits.swift":{"object":"PlayerCredits.o","swift-dependencies":"PlayerCredits.swiftdeps"},
  "PlayerInputBridge.swift":{"object":"PlayerInputBridge.o","swift-dependencies":"PlayerInputBridge.swiftdeps"},
  "PlayerLocalLyrics.swift":{"object":"PlayerLocalLyrics.o","swift-dependencies":"PlayerLocalLyrics.swiftdeps"},
  "PlayerLyricsCommunity.swift":{"object":"PlayerLyricsCommunity.o","swift-dependencies":"PlayerLyricsCommunity.swiftdeps"},
  "PlayerMediaGestures.swift":{"object":"PlayerMediaGestures.o","swift-dependencies":"PlayerMediaGestures.swiftdeps"},
  "PlayerNativeVideo.swift":{"object":"PlayerNativeVideo.o","swift-dependencies":"PlayerNativeVideo.swiftdeps"},
  "PlayerPiP.swift":{"object":"PlayerPiP.o","swift-dependencies":"PlayerPiP.swiftdeps"},
  "PlayerState.swift":{"object":"PlayerState.o","swift-dependencies":"PlayerState.swiftdeps"},
  "PlayerStateAudio.swift":{"object":"PlayerStateAudio.o","swift-dependencies":"PlayerStateAudio.swiftdeps"},
  "PlayerStateEnrichment.swift":{"object":"PlayerStateEnrichment.o","swift-dependencies":"PlayerStateEnrichment.swiftdeps"},
  "PlayerStateFiles.swift":{"object":"PlayerStateFiles.o","swift-dependencies":"PlayerStateFiles.swiftdeps"},
  "PlayerStateLibrary.swift":{"object":"PlayerStateLibrary.o","swift-dependencies":"PlayerStateLibrary.swiftdeps"},
  "PlayerStateMetadata.swift":{"object":"PlayerStateMetadata.o","swift-dependencies":"PlayerStateMetadata.swiftdeps"},
  "PlayerStatePhotos.swift":{"object":"PlayerStatePhotos.o","swift-dependencies":"PlayerStatePhotos.swiftdeps"},
  "PlayerStatePlayback.swift":{"object":"PlayerStatePlayback.o","swift-dependencies":"PlayerStatePlayback.swiftdeps"},
  "PlayerStateStartup.swift":{"object":"PlayerStateStartup.o","swift-dependencies":"PlayerStateStartup.swiftdeps"},
  "PlayerStateVideo.swift":{"object":"PlayerStateVideo.o","swift-dependencies":"PlayerStateVideo.swiftdeps"},
  "PlayerTVOutput.swift":{"object":"PlayerTVOutput.o","swift-dependencies":"PlayerTVOutput.swiftdeps"},
  "PlayerView.swift":{"object":"PlayerView.o","swift-dependencies":"PlayerView.swiftdeps"},
  "PlayerViewBenchmarkA.swift":{"object":"PlayerViewBenchmarkA.o","swift-dependencies":"PlayerViewBenchmarkA.swiftdeps"},
  "PlayerViewBenchmarkB.swift":{"object":"PlayerViewBenchmarkB.o","swift-dependencies":"PlayerViewBenchmarkB.swiftdeps"},
  "PlayerViewDevices.swift":{"object":"PlayerViewDevices.o","swift-dependencies":"PlayerViewDevices.swiftdeps"},
  "PlayerViewFullscreen.swift":{"object":"PlayerViewFullscreen.o","swift-dependencies":"PlayerViewFullscreen.swiftdeps"},
  "PlayerViewGestures.swift":{"object":"PlayerViewGestures.o","swift-dependencies":"PlayerViewGestures.swiftdeps"},
  "PlayerViewLibrary.swift":{"object":"PlayerViewLibrary.o","swift-dependencies":"PlayerViewLibrary.swiftdeps"},
  "PlayerViewLibraryActions.swift":{"object":"PlayerViewLibraryActions.o","swift-dependencies":"PlayerViewLibraryActions.swiftdeps"},
  "PlayerViewLifecycle.swift":{"object":"PlayerViewLifecycle.o","swift-dependencies":"PlayerViewLifecycle.swiftdeps"},
  "PlayerViewMenus.swift":{"object":"PlayerViewMenus.o","swift-dependencies":"PlayerViewMenus.swiftdeps"},
  "PlayerViewNavigation.swift":{"object":"PlayerViewNavigation.o","swift-dependencies":"PlayerViewNavigation.swiftdeps"},
  "PlayerViewPreferences.swift":{"object":"PlayerViewPreferences.o","swift-dependencies":"PlayerViewPreferences.swiftdeps"},
  "PlayerViewPresentation.swift":{"object":"PlayerViewPresentation.o","swift-dependencies":"PlayerViewPresentation.swiftdeps"},
  "PlayerViewShell.swift":{"object":"PlayerViewShell.o","swift-dependencies":"PlayerViewShell.swiftdeps"},
  "PlayerViewSongEditor.swift":{"object":"PlayerViewSongEditor.o","swift-dependencies":"PlayerViewSongEditor.swiftdeps"},
  "PlayerViewSupport.swift":{"object":"PlayerViewSupport.o","swift-dependencies":"PlayerViewSupport.swiftdeps"},
  "PlayerViewTransportSettings.swift":{"object":"PlayerViewTransportSettings.o","swift-dependencies":"PlayerViewTransportSettings.swiftdeps"},
  "PlayerWindowSupport.swift":{"object":"PlayerWindowSupport.o","swift-dependencies":"PlayerWindowSupport.swiftdeps"}
}
OMP_MAP
  # Only reuse an exact, locally compiled executable with a verified digest.
  # Preserve -O, ABI, target, compiler/SDK, and all link/source inputs.
  # Bound parallel primary-file jobs by CPU and available physical RAM.
  swift_cpu="$(sysctl -n hw.logicalcpu 2>/dev/null || echo 2)"
  swift_mem="$(sysctl -n hw.memsize 2>/dev/null || echo 8589934592)"
  [[ "$swift_cpu" =~ ^[0-9]+$ ]] || swift_cpu=2
  [[ "$swift_mem" =~ ^[0-9]+$ ]] || swift_mem=8589934592
  swift_ram_jobs=$(( (swift_mem - 2147483648) / 2147483648 ))
  (( swift_ram_jobs >= 1 )) || swift_ram_jobs=1
  swift_limit=$swift_cpu
  (( swift_limit <= swift_ram_jobs )) || swift_limit=$swift_ram_jobs
  (( swift_limit <= 12 )) || swift_limit=12
  (( swift_limit >= 1 )) || swift_limit=1
  swift_jobs="${OMP_SWIFT_BUILD_JOBS:-auto}"
  if [[ "$swift_jobs" == auto ]]; then swift_jobs="$swift_limit"; fi
  if [[ ! "$swift_jobs" =~ ^([1-9]|1[0-2])$ ]]; then swift_jobs="$swift_limit"; fi
  (( swift_jobs <= swift_limit )) || swift_jobs="$swift_limit"
  echo "OMP_SWIFT_JOBS cpu=$swift_cpu ram_bytes=$swift_mem ram_limit=$swift_ram_jobs selected=$swift_jobs"
  swift_key="$({ printf '%s\n' 'omp-swift-executable-v1' "$key" "$link_key" "$target" "$swift_jobs"; shasum -a 256 MediaLibrary.swift MediaEnrichment.swift Localization.swift Spectrum.swift PopupTheme.swift NativeScroll.swift SettingsPresentation.swift VersionUpdater.swift LyricsPresentation.swift MusicLayout.swift MusicArtwork.swift MetadataTools.swift PlayerShellLayout.swift SystemVolume.swift ThumbnailCache.swift LibraryGrid.swift PlaybackTransport.swift SystemPlaybackControls.swift PhotoPresentation.swift KeyboardShortcuts.swift PlaybackPersistence.swift SongEditorState.swift DeviceStorage.swift OpenMediaPlayer.swift PlayerArtworkState.swift PlayerBenchmark.swift PlayerCredits.swift PlayerInputBridge.swift PlayerLocalLyrics.swift PlayerLyricsCommunity.swift PlayerMediaGestures.swift PlayerNativeVideo.swift PlayerPiP.swift PlayerState.swift PlayerStateAudio.swift PlayerStateEnrichment.swift PlayerStateFiles.swift PlayerStateLibrary.swift PlayerStateMetadata.swift PlayerStatePhotos.swift PlayerStatePlayback.swift PlayerStateStartup.swift PlayerStateVideo.swift PlayerTVOutput.swift PlayerView.swift PlayerViewBenchmarkA.swift PlayerViewBenchmarkB.swift PlayerViewDevices.swift PlayerViewFullscreen.swift PlayerViewGestures.swift PlayerViewLibrary.swift PlayerViewLibraryActions.swift PlayerViewLifecycle.swift PlayerViewMenus.swift PlayerViewNavigation.swift PlayerViewPreferences.swift PlayerViewPresentation.swift PlayerViewShell.swift PlayerViewSongEditor.swift PlayerViewSupport.swift PlayerViewTransportSettings.swift PlayerWindowSupport.swift FrameOutput.h FrameOutput.m; } | shasum -a 256 | awk '{print $1}')"
  swift_started=$SECONDS
  swift_cache_hit=false
  if [[ "${OMP_FORCE_RECOMPILE:-0}" != 1 && -x "$compile_dir/OpenMediaPlayer" &&
        -f "$compile_dir/executable.key" && "$(cat "$compile_dir/executable.key")" == "$swift_key" &&
        -s "$compile_dir/executable.sha256" ]] &&
     (cd "$compile_dir" && shasum -a 256 -c executable.sha256 >/dev/null 2>&1) &&
     lipo "$compile_dir/OpenMediaPlayer" -verify_arch "$arch"; then
    swift_cache_hit=true
    echo "OMP_BUILD_STAGE 80 Dùng executable đã xác minh"
    echo "CACHE HIT: exact locally compiled Swift executable"
  else
    if [[ "${OMP_FORCE_RECOMPILE:-0}" == 1 || "$(cat "$compile_dir/executable.key" 2>/dev/null || true)" == "$swift_key" ]]; then
      rm -f "$compile_dir"/*.o "$compile_dir"/*.swiftdeps "$compile_dir"/*.swiftdeps~ "$compile_dir/OpenMediaPlayer"
      (cd "$compile_dir" && xcrun clang -target "$target" -isysroot "$SDK" -fobjc-arc -O2 -c FrameOutput.m -o FrameOutput.o)
    fi
    rm -f "$compile_dir/executable.key" "$compile_dir/executable.sha256"
    echo "OMP_BUILD_STAGE 65 Biên dịch Swift Release"
    echo "FAST BUILD: Swift -O incremental, $swift_jobs jobs, $target"
  if ! (cd "$compile_dir" && xcrun swiftc -target "$target" -sdk "$SDK" -swift-version 5 -O -incremental -j "$swift_jobs" -output-file-map output-map.json -module-cache-path "$compiler/modules" -parse-as-library -import-objc-header FrameOutput.h FrameOutput.o ${rust_flags[@]+"${rust_flags[@]}"} -framework QuartzCore -framework IOKit -F "$vlc_cache" -framework VLCKit -Xlinker -rpath -Xlinker @executable_path/../Frameworks MediaLibrary.swift MediaEnrichment.swift Localization.swift Spectrum.swift PopupTheme.swift NativeScroll.swift SettingsPresentation.swift VersionUpdater.swift LyricsPresentation.swift MusicLayout.swift MusicArtwork.swift MetadataTools.swift PlayerShellLayout.swift SystemVolume.swift ThumbnailCache.swift LibraryGrid.swift PlaybackTransport.swift SystemPlaybackControls.swift PhotoPresentation.swift KeyboardShortcuts.swift PlaybackPersistence.swift SongEditorState.swift DeviceStorage.swift OpenMediaPlayer.swift PlayerArtworkState.swift PlayerBenchmark.swift PlayerCredits.swift PlayerInputBridge.swift PlayerLocalLyrics.swift PlayerLyricsCommunity.swift PlayerMediaGestures.swift PlayerNativeVideo.swift PlayerPiP.swift PlayerState.swift PlayerStateAudio.swift PlayerStateEnrichment.swift PlayerStateFiles.swift PlayerStateLibrary.swift PlayerStateMetadata.swift PlayerStatePhotos.swift PlayerStatePlayback.swift PlayerStateStartup.swift PlayerStateVideo.swift PlayerTVOutput.swift PlayerView.swift PlayerViewBenchmarkA.swift PlayerViewBenchmarkB.swift PlayerViewDevices.swift PlayerViewFullscreen.swift PlayerViewGestures.swift PlayerViewLibrary.swift PlayerViewLibraryActions.swift PlayerViewLifecycle.swift PlayerViewMenus.swift PlayerViewNavigation.swift PlayerViewPreferences.swift PlayerViewPresentation.swift PlayerViewShell.swift PlayerViewSongEditor.swift PlayerViewSupport.swift PlayerViewTransportSettings.swift PlayerWindowSupport.swift -o OpenMediaPlayer) 2>&1 | tee "$compile_dir/swift-build.log"; then
    echo "===== SWIFT COMPILER ERRORS (before cache invalidation) =====" >&2
    grep -n -m 12 -A 3 -E "(^|[[:space:]])(fatal )?error:" "$compile_dir/swift-build.log" >&2 || true
    rm -rf "$compile_dir"
    echo "Incremental compile failed; cache invalidated. Existing installed app unchanged." >&2
    exit 1
  fi
    (cd "$compile_dir" && shasum -a 256 OpenMediaPlayer > executable.sha256)
    printf '%s\n' "$swift_key" > "$compile_dir/executable.key"
  fi
  echo "BUILD_TIMING swift_compile_seconds=$((SECONDS-swift_started)) swift_cache=$swift_cache_hit"
  cp "$compile_dir/OpenMediaPlayer" "dist/OpenMediaPlayer-$arch"
else
SDK="$(xcrun --sdk macosx --show-sdk-path)"
for arch in "${TARGET_ARCHS[@]}"; do
  target="$arch-apple-macos13.0"
  echo "LOCAL COMPILE: $target"
  prepare_rust_search "$arch"
  require_rust_report "$arch"
  echo "OMP_BUILD_STAGE 65 Biên dịch Swift Release"
  rm -f "dist/FrameOutput-$arch.o"
  compile_frame_output "$arch" "$target" "dist/FrameOutput-$arch.o"
  compile_mtp_helper "$arch" "$target" "dist/omp-mtp-helper-$arch"
  xcrun swiftc -target "$target" -sdk "$SDK" -swift-version 5 -O -parse-as-library -import-objc-header FrameOutput.h "dist/FrameOutput-$arch.o" ${rust_flags[@]+"${rust_flags[@]}"} -framework QuartzCore -framework IOKit -F "$APP/Contents/Frameworks" -framework VLCKit -Xlinker -rpath -Xlinker @executable_path/../Frameworks MediaLibrary.swift MediaEnrichment.swift Localization.swift Spectrum.swift PopupTheme.swift NativeScroll.swift SettingsPresentation.swift VersionUpdater.swift LyricsPresentation.swift MusicLayout.swift MusicArtwork.swift MetadataTools.swift PlayerShellLayout.swift SystemVolume.swift ThumbnailCache.swift LibraryGrid.swift PlaybackTransport.swift SystemPlaybackControls.swift PhotoPresentation.swift KeyboardShortcuts.swift PlaybackPersistence.swift SongEditorState.swift DeviceStorage.swift OpenMediaPlayer.swift PlayerArtworkState.swift PlayerBenchmark.swift PlayerCredits.swift PlayerInputBridge.swift PlayerLocalLyrics.swift PlayerLyricsCommunity.swift PlayerMediaGestures.swift PlayerNativeVideo.swift PlayerPiP.swift PlayerState.swift PlayerStateAudio.swift PlayerStateEnrichment.swift PlayerStateFiles.swift PlayerStateLibrary.swift PlayerStateMetadata.swift PlayerStatePhotos.swift PlayerStatePlayback.swift PlayerStateStartup.swift PlayerStateVideo.swift PlayerTVOutput.swift PlayerView.swift PlayerViewBenchmarkA.swift PlayerViewBenchmarkB.swift PlayerViewDevices.swift PlayerViewFullscreen.swift PlayerViewGestures.swift PlayerViewLibrary.swift PlayerViewLibraryActions.swift PlayerViewLifecycle.swift PlayerViewMenus.swift PlayerViewNavigation.swift PlayerViewPreferences.swift PlayerViewPresentation.swift PlayerViewShell.swift PlayerViewSongEditor.swift PlayerViewSupport.swift PlayerViewTransportSettings.swift PlayerWindowSupport.swift -o "dist/OpenMediaPlayer-$arch"
done
fi
phase_started=$SECONDS
echo "OMP_BUILD_STAGE 81 Đóng gói ứng dụng"
if [[ "$BUILD_ARCH" == universal ]]; then
  lipo -create dist/OpenMediaPlayer-arm64 dist/OpenMediaPlayer-x86_64 -output "$APP/Contents/MacOS/OpenMediaPlayer"
  lipo -create dist/omp-mtp-helper-arm64 dist/omp-mtp-helper-x86_64 -output "$APP/Contents/MacOS/omp-mtp-helper"
else
  cp "dist/OpenMediaPlayer-$BUILD_ARCH" "$APP/Contents/MacOS/OpenMediaPlayer"
  cp "dist/omp-mtp-helper-$BUILD_ARCH" "$APP/Contents/MacOS/omp-mtp-helper"
fi
chmod +x "$APP/Contents/MacOS/OpenMediaPlayer" "$APP/Contents/MacOS/omp-mtp-helper"
lipo "$APP/Contents/MacOS/OpenMediaPlayer" -verify_arch "${TARGET_ARCHS[@]}"
lipo "$APP/Contents/MacOS/omp-mtp-helper" -verify_arch "${TARGET_ARCHS[@]}"
if [[ "$BUILD_ARCH" == "$HOST_ARCH" || "$BUILD_ARCH" == universal ]]; then
  "$APP/Contents/MacOS/omp-mtp-helper" --version
fi
cp THIRD_PARTY.md "$APP/Contents/Resources/"
mkdir -p "$APP/Contents/Resources/licenses"
cp ../LICENSE "$APP/Contents/Resources/licenses/OpenMediaPlayer-GPL-3.0.txt"
cp licenses/*.txt "$APP/Contents/Resources/licenses/"
cp localization/catalog.json "$APP/Contents/Resources/catalog.json"
cp update-dmg-mac.sh "$APP/Contents/Resources/omp-updater.sh"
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
<key>NSLocalNetworkUsageDescription</key><string>Find Cast devices and LAN/SMB media shares on your local network.</string>
<key>NSBonjourServices</key><array><string>_googlecast._tcp</string><string>_airplay._tcp</string><string>_smb._tcp</string><string>_afpovertcp._tcp</string></array>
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
echo "OMP_BUILD_STAGE 83 Ký và kiểm tra app"
codesign --force --sign - "$APP/Contents/MacOS/omp-mtp-helper"
codesign --force --sign - "$APP"
codesign --verify --strict "$APP"
file "$APP/Contents/MacOS/OpenMediaPlayer"
lipo "$APP/Contents/MacOS/OpenMediaPlayer" -verify_arch "${TARGET_ARCHS[@]}"
echo "BUILD_TIMING package_sign_seconds=$((SECONDS-phase_started)) total_build_seconds=$((SECONDS-build_total_started))"
# Preserve the signed native app independently of disk image staging.
if [[ "${OMP_SKIP_DMG:-0}" == 1 ]]; then echo "Local APP ready; DMG creation skipped."; exit 0; fi
# Use the same mount, signature and checksum validation as the local-test assembler.
bash package-dmg.sh "$APP" "$PWD/dist/OpenMediaPlayer-mac-$BUILD_ARCH.dmg"
