#!/bin/bash
# Build current experimental source, run from a temporary bundle, clean on exit.
set -euo pipefail
export LC_ALL=C
printf '%s\n' 'Open Media Player — LOCAL SOURCE BUILD ONLY / launcher v18 / Fast Build — try or install from source'
mode="${1:-try}"
echo "Requested mode: $mode"
[[ "$mode" == try || "$mode" == install || "$mode" == list ]] || { echo "Usage: build-latest-mac.sh [try|install|list] [commit|latest] [installed-app-path]" >&2; exit 2; }
revision="${2:-latest}"
destination="${3:-$HOME/Applications/Open Media Player.app}"
[[ "$revision" == latest || "$revision" =~ ^[0-9a-f]{40}$ ]] || { echo "Invalid source revision." >&2; exit 2; }
lock=""
export GIT_TERMINAL_PROMPT=0
unset CI MEDIA_SMOKE_FILE MEDIA_SMOKE_REPORT
[[ "$(uname -s)" == Darwin ]] || { echo "Requires macOS." >&2; exit 1; }
case "$(uname -m)" in arm64|x86_64) ;; *) echo "Unsupported macOS CPU" >&2; exit 1;; esac
if [[ "$(sysctl -in hw.optional.arm64 2>/dev/null || true)" == 1 && "$(uname -m)" != arm64 ]]; then echo "Use a native Terminal, not Rosetta." >&2; exit 1; fi
work="$(mktemp -d "${TMPDIR:-/tmp}/omp-source.XXXXXXXX")"
marker=/tmp/.com.apple.dt.CommandLineTools.installondemand.in-progress
own_marker=0
cached_source=""
cleanup() {
  if [[ -n "$cached_source" ]]; then rm -rf "$cached_source/open-media-player/dist" "$cached_source/media-player-demo/dist"; fi
  if [[ "$own_marker" == 1 ]]; then rm -f "$marker"; fi
  rm -rf "$work"
  if [[ -n "$lock" ]]; then rmdir "$lock" 2>/dev/null || true; fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
if [[ "$mode" == install ]]; then
  case "$destination" in
    "$HOME/Applications/Open Media Player.app"|"/Applications/Open Media Player.app") ;;
    *) echo "Unsupported application destination." >&2; exit 2 ;;
  esac
  cache_root="$HOME/Library/Caches/org.openprojects.mediaplayer.preview"
  mkdir -p "$cache_root"
  candidate_lock="$cache_root/update.lock"
  # Kernel advisory lock survives normal subprocesses and is released when
  # the last descriptor closes, even after SIGKILL. Never unlink this file.
  exec 9>>"$cache_root/update.flock"
  if ! /usr/bin/perl -e 'exit(flock(STDIN, 6) ? 0 : 75)' <&9; then
    echo "OMP_UPDATE_BUSY: another installer holds the kernel lock." >&2
    exit 75
  fi
  # Keep the directory marker for compatibility with older installers.
  # An old empty marker is recoverable only after a grace period and a
  # conservative process check. Never recursively delete an unknown lock.
  if ! mkdir "$candidate_lock" 2>/dev/null; then
    if [[ ! -d "$candidate_lock" || -L "$candidate_lock" ]]; then
      echo "OMP_UPDATE_LOCK_INVALID: $candidate_lock" >&2; exit 1
    fi
    lock_mtime="$(/usr/bin/stat -f %m "$candidate_lock")"
    now="$(/bin/date +%s)"
    if [[ ! "$lock_mtime" =~ ^[0-9]+$ ]] || (( now - lock_mtime < 30 )); then
      echo "OMP_UPDATE_BUSY: legacy lock is recent; retry later." >&2; exit 75
    fi
    process_snapshot="$(/bin/ps -axo pid=,ppid=,command=)" || exit 75
    # Our pre-build process tree has no active compiler yet. Ignore only
    # this installer and its snapshot children/ancestors, not other builds.
    if blocking_pids="$(printf '%s\n' "$process_snapshot" | /usr/bin/awk -v me="$$" '
      { pid=$1; parent[pid]=$2; $1=$2=""; commands[pid]=$0 }
      END {
        p=me; while (p>0 && !ignored[p]) { ignored[p]=1; p=parent[p]+0 }
        for (pid in commands) {
          if (ignored[pid]) continue
          p=pid; while (p>0 && p!=me) p=parent[p]+0
          if (p==me) continue
          cmd=commands[pid]
          if (cmd ~ /(^|[[:space:]\/])build-latest-mac[.]sh([[:space:]]|$)/ || cmd ~ /omp-source[.]|fast-build-self-optimize|OpenMediaPlayer[.]swift|OMP-Benchmark-[^ ]+\/launcher/) {print pid; found=1}
        }
        exit !found
      }')"; then
      echo "OMP_UPDATE_BUSY: a possible legacy build is still active; lock preserved. PIDs: $blocking_pids" >&2; exit 75
    else
      filter_rc=$?
      if [[ "$filter_rc" != 1 ]]; then
        echo "OMP_UPDATE_BUSY: process scan failed; lock preserved." >&2; exit 75
      fi
    fi
    if ! rmdir "$candidate_lock" 2>/dev/null; then
      echo "OMP_UPDATE_LOCK_INVALID: nonempty or inaccessible legacy marker; preserved." >&2; exit 1
    fi
    echo "OMP_UPDATE_STALE_LOCK_RECOVERED: removed abandoned empty legacy marker."
    mkdir "$candidate_lock" 2>/dev/null || { echo "OMP_UPDATE_BUSY: legacy installer acquired lock." >&2; exit 75; }
  fi
  lock="$candidate_lock"
  echo "OMP_UPDATE_LOCK_ACQUIRED: kernel lock + legacy marker"
else
  lock=""
fi
# Probe all installed developer directories without altering global xcode-select.
tools_ready() {
  local developer="$1"
  [[ -d "$developer" ]] || return 1
  DEVELOPER_DIR="$developer" /usr/bin/xcrun --find swiftc >/dev/null 2>&1 &&
    DEVELOPER_DIR="$developer" /usr/bin/xcrun --find clang >/dev/null 2>&1 &&
    DEVELOPER_DIR="$developer" /usr/bin/xcrun --sdk macosx --show-sdk-path >/dev/null 2>&1 &&
    DEVELOPER_DIR="$developer" /usr/bin/xcrun --find git >/dev/null 2>&1
}
find_tools() {
  local candidate
  for candidate in "${DEVELOPER_DIR:-}" "$(/usr/bin/xcode-select -p 2>/dev/null || true)" /Library/Developer/CommandLineTools /Applications/Xcode.app/Contents/Developer /Applications/Xcode-beta.app/Contents/Developer /Applications/Xcode*.app/Contents/Developer "$HOME"/Applications/Xcode*.app/Contents/Developer; do
    [[ -n "$candidate" ]] || continue
    if tools_ready "$candidate"; then
      export DEVELOPER_DIR="$candidate"
      return 0
    fi
  done
  return 1
}
if ! find_tools; then
  if [[ "${OMP_GUI_UPDATE:-0}" == 1 ]]; then
    echo "Apple developer tools are missing. Run the Terminal installer first." >&2; exit 1
  fi
  echo "Checking Apple Command Line Tools; installing only if needed."
  # Request administrator authorization once, before checking/downloading Apple tools.
  if [[ "$(id -u)" != 0 ]]; then
    echo "Administrator authorization for Apple's developer tools (one initial prompt)."
    /usr/bin/sudo -v || { echo "Authorization declined; build stopped." >&2; exit 1; }
  fi
  if [[ ! -e "$marker" ]]; then
    if (set -o noclobber; : > "$marker") 2>/dev/null; then own_marker=1; fi
  fi
  /usr/sbin/softwareupdate --list > "$work/updates.txt" 2>&1 || true
  label="$(awk '/^[[:space:]]*\\*([[:space:]]+Label:)?[[:space:]]+Command Line Tools/{sub(/^[[:space:]]*\\*([[:space:]]+Label:)?[[:space:]]+/,"");print}' "$work/updates.txt" | tail -n 1)"
  if [[ -n "$label" ]]; then
    echo "Installing Apple package: $label"
    if [[ "$(id -u)" == 0 ]]; then
      /usr/sbin/softwareupdate --install "$label" </dev/null || true
    else
      /usr/bin/sudo -n /usr/sbin/softwareupdate --install "$label" </dev/null || true
    fi
  fi
  if ! find_tools; then
    # The supported Apple installer can require the user's system confirmation.
    # Request it once, then resume the same command automatically after installation.
    echo "Requesting Apple's Command Line Tools installer..."
    /usr/bin/xcode-select --install 2>&1 || true
    echo "If macOS displays its installer, approve it once. The script resumes automatically when the tools are ready."
    for ((i=0;i<180;i++)); do
      if find_tools; then break; fi
      sleep 10
    done
  fi
  if [[ "$own_marker" == 1 ]]; then rm -f "$marker";own_marker=0;fi
fi
if ! find_tools; then
  echo "Apple developer tools unavailable; cannot compile branch HEAD." >&2
  if [[ -s "$work/updates.txt" ]]; then cat "$work/updates.txt" >&2; fi
  exit 1
fi
echo "Using developer tools: $DEVELOPER_DIR"
install_total_started=$SECONDS
source_started=$SECONDS
echo "OMP_BUILD_STAGE 25 Đồng bộ mã nguồn"
echo "Fetching latest experimental source (not a release)..."
repo=https://github.com/trisanghy/open-media-player.git
branch=experiment/open-media-player-self-optimize
# Install-only cache; try/list keep their previous temporary source behavior.
# The existing update lock serializes all use of this private cache.
source_dir="$work/source"
if [[ "$mode" == install && "${OMP_FAST_BUILD:-1}" == 1 ]]; then
  umask 077
  fast_root="$HOME/Library/Caches/org.openprojects.mediaplayer.preview/fast-build-self-optimize-v1"
  mkdir -p "$fast_root"
  export OMP_FAST_BUILD_CACHE="$fast_root"
  source_dir="$fast_root/source"
  if [[ -d "$source_dir/.git" ]]; then
    test "$(/usr/bin/git -C "$source_dir" remote get-url origin)" = "$repo"
    echo "CACHE HIT: Git source; fetching only new objects"
    /usr/bin/git -C "$source_dir" -c protocol.version=2 fetch --filter=blob:none --no-tags origin "+refs/heads/$branch:refs/remotes/origin/$branch"
  else
    test ! -e "$source_dir"
    /usr/bin/git -c protocol.version=2 clone --no-checkout --filter=blob:none --single-branch --no-tags --branch "$branch" "$repo" "$work/source-cache-new"
    mv "$work/source-cache-new" "$source_dir"
  fi
  cached_source="$source_dir"
else
  unset OMP_FAST_BUILD_CACHE
  /usr/bin/git -c protocol.version=2 clone --no-checkout --filter=blob:none --single-branch --no-tags --branch "$branch" "$repo" "$source_dir"
fi
/usr/bin/git -C "$source_dir" sparse-checkout set --no-cone '/LICENSE' '/open-media-player/**' '/media-player-demo/**' '!/media-player-demo/previews/**' '!/media-player-demo/previews-local/**' '!/media-player-demo/dist/**' '!/open-media-player/previews/**' '!/open-media-player/previews-local/**' '!/open-media-player/dist/**' '!*.dmg' '!*.zip' '!*.app/**' '/open-media-player/previews-local/build-reuse/frame-output/**'
anchor=53e581a48cc49a4ba9f6e51c8aa4ea5360308052
cd "$source_dir"
tip="$(/usr/bin/git rev-parse "refs/remotes/origin/$branch")"
/usr/bin/git merge-base --is-ancestor "$anchor" "$tip" || { echo "Version anchor missing." >&2; exit 1; }
paths=(open-media-player .github/workflows/open-media-player.yml media-player-demo .github/workflows/open-media-player-demo.yml ':(exclude)open-media-player/previews/**' ':(exclude)open-media-player/previews-local/**' ':(exclude)open-media-player/dist/**' ':(exclude)media-player-demo/previews/**' ':(exclude)media-player-demo/previews-local/**' ':(exclude)media-player-demo/dist/**')
if [[ "$mode" == list ]]; then
  count="$(/usr/bin/git rev-list --first-parent --full-history --count "$anchor..$tip" -- "${paths[@]}")"
  count=$((count+223))
  # Read the explicit version marker at each revision; old history retains 0.9.x.
  emit_version() {
    local hash="$1" legacy="$2" selected
    selected="$({ /usr/bin/git show "$hash:open-media-player/version.sh" 2>/dev/null || true; } | sed -nE 's/^release_version=([0-9]+\.[0-9]+\.[0-9]+(\.[0-9]+)?)$/\1/p')"
    /usr/bin/git log -1 --format="OMP_VERSION%x09${selected:-0.9.$legacy}%x09%H%x09%cs%x09%s" "$hash"
  }
  emit_version "$tip" "$count"
  i="$count"
  while IFS= read -r hash; do
    if [[ "$hash" != "$tip" ]]; then emit_version "$hash" "$i"; fi
    i=$((i-1))
  done < <(/usr/bin/git rev-list --first-parent --full-history --max-count=40 "$anchor..$tip" -- "${paths[@]}")
  exit 0
fi
if [[ "$revision" != latest ]]; then
  /usr/bin/git merge-base --is-ancestor "$anchor" "$revision" && /usr/bin/git merge-base --is-ancestor "$revision" "$tip" || { echo "Revision is outside the experimental history." >&2; exit 1; }
  /usr/bin/git checkout --detach "$revision"
else
  /usr/bin/git checkout --detach "$tip"
fi

sha="$(/usr/bin/git -C "$source_dir" rev-parse HEAD)"
[[ "$sha" =~ ^[0-9a-f]{40}$ ]]
if [[ -d "$source_dir/open-media-player" ]]; then
  cd "$source_dir/open-media-player"
else
  cd "$source_dir/media-player-demo"
fi
test -f build.sh
if [[ -n "$cached_source" ]]; then rm -rf dist; fi
test ! -e dist
# Refuse tracked source modifications in the cache.
/usr/bin/git diff --quiet HEAD --
echo "BUILD_TIMING source_sync_seconds=$((SECONDS-source_started))"
printf '%s\n' "Compiling source $sha on this Mac. No prebuilt APP, ZIP or DMG."
# The shared build script downloads VLCKit, compiles Swift/Obj-C, signs the bundle.
# No DMG, Homebrew, full Xcode or GitHub Actions result is needed.
# Resolve the installed identity before compiling. Certificate extraction is
# advisory; verify candidate leaf hashes against the actual installed signature.
resolve_install_identity(){
  identity="${OMP_SIGN_IDENTITY:-}"
  previous_identity=""
  previous_requirement=""
  previous_adhoc=0
  identities="$(/usr/bin/security find-identity -v -p codesigning 2>/dev/null || true)"
  if [[ -e "$destination" || -L "$destination" ]]; then
    [[ ! -L "$destination" && -d "$destination" ]] || { echo "Unexpected destination." >&2; exit 1; }
    [[ "$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$destination/Contents/Info.plist")" == org.openprojects.mediaplayer.preview ]] || { echo "Different application at destination." >&2; exit 1; }
    /usr/bin/codesign --verify --deep --strict "$destination" || { echo "Installed signature invalid; not replacing." >&2; exit 1; }
    previous_requirement="$(/usr/bin/codesign -d -r- "$destination" 2>&1 | sed -n 's/^designated => //p')"
    details="$(/usr/bin/codesign -d --verbose=4 "$destination" 2>&1)"
    if printf '%s\n' "$details" | grep -q '^Signature=adhoc'; then
      previous_adhoc=1
    else
      # Match the actual leaf against usable Keychain identities. No reliance
      # on version-dependent --extract-certificates output filenames.
      while IFS= read -r candidate; do
        [[ "$candidate" =~ ^[A-Fa-f0-9]{40}$ ]] || continue
        if /usr/bin/codesign --verify --strict -R="certificate leaf = H\"$candidate\"" "$destination" >/dev/null 2>&1; then
          previous_identity="$(printf '%s' "$candidate" | tr '[:lower:]' '[:upper:]')"
          break
        fi
      done < <(printf '%s\n' "$identities" | awk '{print $2}')
      if [[ -z "$previous_identity" ]]; then
        echo "SIGNING_CERTIFICATE_UNAVAILABLE: installed app is certificate-signed but its matching usable Keychain identity was not found. Existing app unchanged." >&2
        exit 1
      fi
      [[ -n "$previous_requirement" ]] || { echo "Unable to read previous designated requirement." >&2; exit 1; }
      echo "OMP_SIGNING_IDENTITY_RESOLVED: verified installed leaf against Keychain"
    fi
  fi
  if [[ -z "$identity" && -n "$previous_identity" ]]; then identity="$previous_identity"; fi
  if [[ "$previous_adhoc" == 1 && "${OMP_ALLOW_SIGNING_MIGRATION:-0}" != 1 ]]; then
    echo "SIGNING_MIGRATION_REQUIRED: installed app is ad-hoc. To migrate once to a persistent signing certificate, explicitly set OMP_ALLOW_SIGNING_MIGRATION=1. macOS may ask for permission once." >&2
    exit 1
  fi
  if [[ -z "$identity" ]]; then
    matches="$(printf '%s\n' "$identities" | awk '/"Open Media Player Local"$/ {print $2}')"
    if [[ "$(printf '%s\n' "$matches" | grep -c '^[A-Fa-f0-9]\{40\}"$sha" OMP_SKIP_DMG=1 /bin/bash ./build.sh
echo "BUILD_TIMING compile_and_package_seconds=$((SECONDS-build_started))"
sign_started=$SECONDS
test ! -e "dist/OpenMediaPlayer-mac-arm64.dmg"
test ! -e "dist/OpenMediaPlayer-mac-x86_64.dmg"
app="$PWD/dist/Open Media Player.app"
test -x "$app/Contents/MacOS/OpenMediaPlayer"
test "$(/usr/libexec/PlistBuddy -c 'Print OMPSourceSHA' "$app/Contents/Info.plist")" = "$sha"
/usr/bin/codesign --verify --deep --strict "$app"
version="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$app/Contents/Info.plist")"
# Sign only with the preflight-selected persistent identity.
if [[ "$mode" == install ]]; then
  if [[ -n "$identity" ]]; then
    echo "OMP_BUILD_STAGE 85 Ký Apple Development"
    echo "Signing local app with persistent Keychain identity: $identity"
    /usr/bin/codesign --force --deep --sign "$identity" "$app/Contents/Frameworks/VLCKit.framework"
    /usr/bin/codesign --force --sign "$identity" "$app"
    /usr/bin/codesign --verify --deep --strict "$app"
    if [[ -n "$previous_identity" ]]; then
      [[ -n "$previous_requirement" ]] || { echo "Unable to read previous designated requirement." >&2; exit 1; }
      /usr/bin/codesign --verify --strict -R="$previous_requirement" "$app" || {
        echo "New build does not satisfy previous app identity; existing app left unchanged." >&2; exit 1;
      }
      new_requirement="$(/usr/bin/codesign -d -r- "$app" 2>&1 | sed -n 's/^designated => //p')"
      [[ -n "$new_requirement" ]] && /usr/bin/codesign --verify --strict -R="$new_requirement" "$destination" || {
        echo "New designated requirement rejects installed app; refusing identity migration." >&2; exit 1;
      }
      echo "Previous designated requirement verified; signing identity preserved."
    else
      echo "First persistent signature: macOS may request permissions once more."
    fi
  else
    if [[ -e "$destination" ]]; then
      echo "SIGNING_IDENTITY_REQUIRED: existing app left unchanged; no ad-hoc update that could reset macOS permissions." >&2; exit 1
    fi
    echo "WARNING: first installation is ad-hoc; macOS permissions may not survive updates."
  fi
fi
# Verify the actual OS process state instead of relying on a retained
# NSRunningApplication.isTerminated value (which can lag during self-update).
cat > "$work/quit-player.swift" <<'SWIFT'
import AppKit
import Foundation
import Darwin

let excluded = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ""
let identifier = "org.openprojects.mediaplayer.preview"
func live(_ pid: pid_t) -> Bool {
    if Darwin.kill(pid, 0) != 0 {
        return errno != ESRCH
    }
    // A zombie has already exited and cannot use the old application bundle.
    // ps reports kernel state even if Launch Services has not caught up.
    let ps = Process()
    let output = Pipe()
    ps.executableURL = URL(fileURLWithPath: "/bin/ps")
    ps.arguments = ["-p", String(pid), "-o", "state="]
    ps.standardOutput = output
    ps.standardError = FileHandle.nullDevice
    do {
        try ps.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        ps.waitUntilExit()
        if ps.terminationStatus == 0,
           let state = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
           state.first == "Z" { return false }
    } catch {}
    // The process may have exited while ps was running.
    if Darwin.kill(pid, 0) != 0 && errno == ESRCH { return false }
    return true
}
func matchingApps() -> [NSRunningApplication] {
    NSWorkspace.shared.runningApplications.filter {
        $0.bundleIdentifier == identifier &&
        $0.executableURL?.lastPathComponent == "OpenMediaPlayer" &&
        (excluded.isEmpty || $0.bundleURL?.resolvingSymlinksInPath().standardizedFileURL.path != excluded)
    }
}
var tracked: [pid_t: NSRunningApplication] = [:]
var gracefulRequested = Set<pid_t>()
var forceRequested = Set<pid_t>()
func refresh() -> [pid_t] {
    for app in matchingApps() where live(app.processIdentifier) {
        tracked[app.processIdentifier] = app
    }
    for pid in Array(tracked.keys) where !live(pid) {
        tracked.removeValue(forKey: pid)
    }
    return tracked.keys.sorted()
}
func waitForExit(seconds: TimeInterval, force: Bool) -> [pid_t] {
    let deadline = Date().addingTimeInterval(seconds)
    repeat {
        let remaining = refresh()
        if remaining.isEmpty { return [] }
        for pid in remaining {
            guard let app = tracked[pid] else { continue }
            if force {
                if forceRequested.insert(pid).inserted { _ = app.forceTerminate() }
            } else if gracefulRequested.insert(pid).inserted {
                _ = app.terminate()
            }
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
    } while Date() < deadline
    return refresh()
}
let initial = refresh()
var remaining = waitForExit(seconds: 8, force: false)
if !remaining.isEmpty { remaining = waitForExit(seconds: 8, force: true) }
if !remaining.isEmpty {
    fputs("Existing Open Media Player process still alive (PID: " + remaining.map { String($0) }.joined(separator: ", ") + "); installation left unchanged.\n", stderr)
    exit(1)
}
print("Previous Open Media Player instances closed: \(initial.count); no live matching process remains.")
SWIFT
if [[ "$mode" == try ]]; then
  echo "New build verified. Closing previous Open Media Player preview copies..."
  /usr/bin/xcrun swift "$work/quit-player.swift" "$app"
  echo "Launching local source build $version ($sha). Quit with Command-Q to clean all temporary build files."
  /usr/bin/open -n -W "$app"
  echo "Application exited; removing temporary source and app."
else
  echo "BUILD_TIMING identity_verify_seconds=$((SECONDS-sign_started))"
  install_started=$SECONDS
  echo "OMP_BUILD_STAGE 92 Cài đặt app đã xác minh"
  # Stage the verified app beside the destination, without administrator rights.
  # Do not touch existing installations until a new build has succeeded.
  dest="$destination"
  install_dir="$(dirname "$dest")"
  mkdir -p "$install_dir"
  [[ -w "$install_dir" ]] || { echo "Application directory is not writable; install in ~/Applications." >&2; exit 1; }
  stage="$(mktemp -d "$install_dir/.omp-install.XXXXXXXX")"
  backup="$stage/previous.app"
  staged="$stage/Open Media Player.app"
  install_cleanup() {
    # Restore the previous application if interrupted during replacement.
    if [[ -e "$backup" && ! -e "$dest" ]]; then
      mv "$backup" "$dest" || { echo "Previous app retained at $backup" >&2; cleanup; return; }
    fi
    rm -rf "$stage"
    cleanup
  }
  trap install_cleanup EXIT
  /usr/bin/ditto "$app" "$staged"
  /usr/bin/codesign --verify --deep --strict "$staged"
  if [[ -e "$dest" || -L "$dest" ]]; then
    [[ ! -L "$dest" && -d "$dest" ]] || { echo "Unexpected destination; refusing to replace $dest" >&2; exit 1; }
    [[ "$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$dest/Contents/Info.plist")" == org.openprojects.mediaplayer.preview ]] || { echo "Different app at destination; not replaced." >&2; exit 1; }
  fi
  /usr/bin/xcrun swift "$work/quit-player.swift"
  if [[ -e "$dest" ]]; then mv "$dest" "$backup"; fi
  mv "$staged" "$dest"
  if ! /usr/bin/codesign --verify --deep --strict "$dest" || ! /usr/bin/open -n "$dest"; then
    rm -rf "$dest"
    echo "Installation or launch failed; restoring previous app if present." >&2
    exit 1
  fi
  echo "BUILD_TIMING install_launch_seconds=$((SECONDS-install_started)) total_install_seconds=$((SECONDS-install_total_started))"
  echo "Installed Open Media Player $version ($sha) at $dest"
  echo "The app stays installed after quitting; temporary files are removed."
fi
 || true)" == 1 ]]; then
      identity="$matches"
    elif [[ "$previous_adhoc" == 1 && "${OMP_ALLOW_SIGNING_MIGRATION:-0}" == 1 ]]; then
      matches="$(printf '%s\n' "$identities" | awk '/"Apple Development:/ {print $2}')"
      if [[ "$(printf '%s\n' "$matches" | grep -c '^[A-Fa-f0-9]\{40\}"$sha" OMP_SKIP_DMG=1 /bin/bash ./build.sh
echo "BUILD_TIMING compile_and_package_seconds=$((SECONDS-build_started))"
sign_started=$SECONDS
test ! -e "dist/OpenMediaPlayer-mac-arm64.dmg"
test ! -e "dist/OpenMediaPlayer-mac-x86_64.dmg"
app="$PWD/dist/Open Media Player.app"
test -x "$app/Contents/MacOS/OpenMediaPlayer"
test "$(/usr/libexec/PlistBuddy -c 'Print OMPSourceSHA' "$app/Contents/Info.plist")" = "$sha"
/usr/bin/codesign --verify --deep --strict "$app"
version="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$app/Contents/Info.plist")"
# Sign only with the preflight-selected persistent identity.
if [[ "$mode" == install ]]; then
  if [[ -n "$identity" ]]; then
    echo "OMP_BUILD_STAGE 85 Ký Apple Development"
    echo "Signing local app with persistent Keychain identity: $identity"
    /usr/bin/codesign --force --deep --sign "$identity" "$app/Contents/Frameworks/VLCKit.framework"
    /usr/bin/codesign --force --sign "$identity" "$app"
    /usr/bin/codesign --verify --deep --strict "$app"
    if [[ -n "$previous_identity" ]]; then
      [[ -n "$previous_requirement" ]] || { echo "Unable to read previous designated requirement." >&2; exit 1; }
      /usr/bin/codesign --verify --strict -R="$previous_requirement" "$app" || {
        echo "New build does not satisfy previous app identity; existing app left unchanged." >&2; exit 1;
      }
      new_requirement="$(/usr/bin/codesign -d -r- "$app" 2>&1 | sed -n 's/^designated => //p')"
      [[ -n "$new_requirement" ]] && /usr/bin/codesign --verify --strict -R="$new_requirement" "$destination" || {
        echo "New designated requirement rejects installed app; refusing identity migration." >&2; exit 1;
      }
      echo "Previous designated requirement verified; signing identity preserved."
    else
      echo "First persistent signature: macOS may request permissions once more."
    fi
  else
    if [[ -e "$destination" ]]; then
      echo "SIGNING_IDENTITY_REQUIRED: existing app left unchanged; no ad-hoc update that could reset macOS permissions." >&2; exit 1
    fi
    echo "WARNING: first installation is ad-hoc; macOS permissions may not survive updates."
  fi
fi
# Verify the actual OS process state instead of relying on a retained
# NSRunningApplication.isTerminated value (which can lag during self-update).
cat > "$work/quit-player.swift" <<'SWIFT'
import AppKit
import Foundation
import Darwin

let excluded = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ""
let identifier = "org.openprojects.mediaplayer.preview"
func live(_ pid: pid_t) -> Bool {
    if Darwin.kill(pid, 0) != 0 {
        return errno != ESRCH
    }
    // A zombie has already exited and cannot use the old application bundle.
    // ps reports kernel state even if Launch Services has not caught up.
    let ps = Process()
    let output = Pipe()
    ps.executableURL = URL(fileURLWithPath: "/bin/ps")
    ps.arguments = ["-p", String(pid), "-o", "state="]
    ps.standardOutput = output
    ps.standardError = FileHandle.nullDevice
    do {
        try ps.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        ps.waitUntilExit()
        if ps.terminationStatus == 0,
           let state = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
           state.first == "Z" { return false }
    } catch {}
    // The process may have exited while ps was running.
    if Darwin.kill(pid, 0) != 0 && errno == ESRCH { return false }
    return true
}
func matchingApps() -> [NSRunningApplication] {
    NSWorkspace.shared.runningApplications.filter {
        $0.bundleIdentifier == identifier &&
        $0.executableURL?.lastPathComponent == "OpenMediaPlayer" &&
        (excluded.isEmpty || $0.bundleURL?.resolvingSymlinksInPath().standardizedFileURL.path != excluded)
    }
}
var tracked: [pid_t: NSRunningApplication] = [:]
var gracefulRequested = Set<pid_t>()
var forceRequested = Set<pid_t>()
func refresh() -> [pid_t] {
    for app in matchingApps() where live(app.processIdentifier) {
        tracked[app.processIdentifier] = app
    }
    for pid in Array(tracked.keys) where !live(pid) {
        tracked.removeValue(forKey: pid)
    }
    return tracked.keys.sorted()
}
func waitForExit(seconds: TimeInterval, force: Bool) -> [pid_t] {
    let deadline = Date().addingTimeInterval(seconds)
    repeat {
        let remaining = refresh()
        if remaining.isEmpty { return [] }
        for pid in remaining {
            guard let app = tracked[pid] else { continue }
            if force {
                if forceRequested.insert(pid).inserted { _ = app.forceTerminate() }
            } else if gracefulRequested.insert(pid).inserted {
                _ = app.terminate()
            }
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
    } while Date() < deadline
    return refresh()
}
let initial = refresh()
var remaining = waitForExit(seconds: 8, force: false)
if !remaining.isEmpty { remaining = waitForExit(seconds: 8, force: true) }
if !remaining.isEmpty {
    fputs("Existing Open Media Player process still alive (PID: " + remaining.map { String($0) }.joined(separator: ", ") + "); installation left unchanged.\n", stderr)
    exit(1)
}
print("Previous Open Media Player instances closed: \(initial.count); no live matching process remains.")
SWIFT
if [[ "$mode" == try ]]; then
  echo "New build verified. Closing previous Open Media Player preview copies..."
  /usr/bin/xcrun swift "$work/quit-player.swift" "$app"
  echo "Launching local source build $version ($sha). Quit with Command-Q to clean all temporary build files."
  /usr/bin/open -n -W "$app"
  echo "Application exited; removing temporary source and app."
else
  echo "BUILD_TIMING identity_verify_seconds=$((SECONDS-sign_started))"
  install_started=$SECONDS
  echo "OMP_BUILD_STAGE 92 Cài đặt app đã xác minh"
  # Stage the verified app beside the destination, without administrator rights.
  # Do not touch existing installations until a new build has succeeded.
  dest="$destination"
  install_dir="$(dirname "$dest")"
  mkdir -p "$install_dir"
  [[ -w "$install_dir" ]] || { echo "Application directory is not writable; install in ~/Applications." >&2; exit 1; }
  stage="$(mktemp -d "$install_dir/.omp-install.XXXXXXXX")"
  backup="$stage/previous.app"
  staged="$stage/Open Media Player.app"
  install_cleanup() {
    # Restore the previous application if interrupted during replacement.
    if [[ -e "$backup" && ! -e "$dest" ]]; then
      mv "$backup" "$dest" || { echo "Previous app retained at $backup" >&2; cleanup; return; }
    fi
    rm -rf "$stage"
    cleanup
  }
  trap install_cleanup EXIT
  /usr/bin/ditto "$app" "$staged"
  /usr/bin/codesign --verify --deep --strict "$staged"
  if [[ -e "$dest" || -L "$dest" ]]; then
    [[ ! -L "$dest" && -d "$dest" ]] || { echo "Unexpected destination; refusing to replace $dest" >&2; exit 1; }
    [[ "$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$dest/Contents/Info.plist")" == org.openprojects.mediaplayer.preview ]] || { echo "Different app at destination; not replaced." >&2; exit 1; }
  fi
  /usr/bin/xcrun swift "$work/quit-player.swift"
  if [[ -e "$dest" ]]; then mv "$dest" "$backup"; fi
  mv "$staged" "$dest"
  if ! /usr/bin/codesign --verify --deep --strict "$dest" || ! /usr/bin/open -n "$dest"; then
    rm -rf "$dest"
    echo "Installation or launch failed; restoring previous app if present." >&2
    exit 1
  fi
  echo "BUILD_TIMING install_launch_seconds=$((SECONDS-install_started)) total_install_seconds=$((SECONDS-install_total_started))"
  echo "Installed Open Media Player $version ($sha) at $dest"
  echo "The app stays installed after quitting; temporary files are removed."
fi
 || true)" == 1 ]]; then identity="$matches"; fi
    fi
  fi
  if [[ -n "$identity" ]]; then
    [[ "$identity" =~ ^[A-Fa-f0-9]{40}$ ]] || { echo "OMP_SIGN_IDENTITY must be a SHA-1 certificate fingerprint." >&2; exit 1; }
    identity="$(printf '%s' "$identity" | tr '[:lower:]' '[:upper:]')"
    printf '%s\n' "$identities" | awk -v id="$identity" '$2==id{found=1} END{exit !found}' || { echo "Requested signing identity unavailable; existing app unchanged." >&2; exit 1; }
    if [[ -n "$previous_identity" && "$identity" != "$previous_identity" ]]; then
      echo "Signing identity change refused; existing app unchanged." >&2; exit 1
    fi
  elif [[ -e "$destination" ]]; then
    echo "SIGNING_IDENTITY_REQUIRED: no unique persistent signing identity; select OMP_SIGN_IDENTITY from security find-identity -v -p codesigning." >&2; exit 1
  fi
}
if [[ "$mode" == install ]]; then resolve_install_identity; fi
build_started=$SECONDS
GITHUB_SHA="$sha" OMP_SKIP_DMG=1 /bin/bash ./build.sh
echo "BUILD_TIMING compile_and_package_seconds=$((SECONDS-build_started))"
sign_started=$SECONDS
test ! -e "dist/OpenMediaPlayer-mac-arm64.dmg"
test ! -e "dist/OpenMediaPlayer-mac-x86_64.dmg"
app="$PWD/dist/Open Media Player.app"
test -x "$app/Contents/MacOS/OpenMediaPlayer"
test "$(/usr/libexec/PlistBuddy -c 'Print OMPSourceSHA' "$app/Contents/Info.plist")" = "$sha"
/usr/bin/codesign --verify --deep --strict "$app"
version="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$app/Contents/Info.plist")"
# Sign only with the preflight-selected persistent identity.
if [[ "$mode" == install ]]; then
  if [[ -n "$identity" ]]; then
    echo "OMP_BUILD_STAGE 85 Ký Apple Development"
    echo "Signing local app with persistent Keychain identity: $identity"
    /usr/bin/codesign --force --deep --sign "$identity" "$app/Contents/Frameworks/VLCKit.framework"
    /usr/bin/codesign --force --sign "$identity" "$app"
    /usr/bin/codesign --verify --deep --strict "$app"
    if [[ -n "$previous_identity" ]]; then
      [[ -n "$previous_requirement" ]] || { echo "Unable to read previous designated requirement." >&2; exit 1; }
      /usr/bin/codesign --verify --strict -R="$previous_requirement" "$app" || {
        echo "New build does not satisfy previous app identity; existing app left unchanged." >&2; exit 1;
      }
      new_requirement="$(/usr/bin/codesign -d -r- "$app" 2>&1 | sed -n 's/^designated => //p')"
      [[ -n "$new_requirement" ]] && /usr/bin/codesign --verify --strict -R="$new_requirement" "$destination" || {
        echo "New designated requirement rejects installed app; refusing identity migration." >&2; exit 1;
      }
      echo "Previous designated requirement verified; signing identity preserved."
    else
      echo "First persistent signature: macOS may request permissions once more."
    fi
  else
    if [[ -e "$destination" ]]; then
      echo "SIGNING_IDENTITY_REQUIRED: existing app left unchanged; no ad-hoc update that could reset macOS permissions." >&2; exit 1
    fi
    echo "WARNING: first installation is ad-hoc; macOS permissions may not survive updates."
  fi
fi
# Verify the actual OS process state instead of relying on a retained
# NSRunningApplication.isTerminated value (which can lag during self-update).
cat > "$work/quit-player.swift" <<'SWIFT'
import AppKit
import Foundation
import Darwin

let excluded = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ""
let identifier = "org.openprojects.mediaplayer.preview"
func live(_ pid: pid_t) -> Bool {
    if Darwin.kill(pid, 0) != 0 {
        return errno != ESRCH
    }
    // A zombie has already exited and cannot use the old application bundle.
    // ps reports kernel state even if Launch Services has not caught up.
    let ps = Process()
    let output = Pipe()
    ps.executableURL = URL(fileURLWithPath: "/bin/ps")
    ps.arguments = ["-p", String(pid), "-o", "state="]
    ps.standardOutput = output
    ps.standardError = FileHandle.nullDevice
    do {
        try ps.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        ps.waitUntilExit()
        if ps.terminationStatus == 0,
           let state = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
           state.first == "Z" { return false }
    } catch {}
    // The process may have exited while ps was running.
    if Darwin.kill(pid, 0) != 0 && errno == ESRCH { return false }
    return true
}
func matchingApps() -> [NSRunningApplication] {
    NSWorkspace.shared.runningApplications.filter {
        $0.bundleIdentifier == identifier &&
        $0.executableURL?.lastPathComponent == "OpenMediaPlayer" &&
        (excluded.isEmpty || $0.bundleURL?.resolvingSymlinksInPath().standardizedFileURL.path != excluded)
    }
}
var tracked: [pid_t: NSRunningApplication] = [:]
var gracefulRequested = Set<pid_t>()
var forceRequested = Set<pid_t>()
func refresh() -> [pid_t] {
    for app in matchingApps() where live(app.processIdentifier) {
        tracked[app.processIdentifier] = app
    }
    for pid in Array(tracked.keys) where !live(pid) {
        tracked.removeValue(forKey: pid)
    }
    return tracked.keys.sorted()
}
func waitForExit(seconds: TimeInterval, force: Bool) -> [pid_t] {
    let deadline = Date().addingTimeInterval(seconds)
    repeat {
        let remaining = refresh()
        if remaining.isEmpty { return [] }
        for pid in remaining {
            guard let app = tracked[pid] else { continue }
            if force {
                if forceRequested.insert(pid).inserted { _ = app.forceTerminate() }
            } else if gracefulRequested.insert(pid).inserted {
                _ = app.terminate()
            }
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
    } while Date() < deadline
    return refresh()
}
let initial = refresh()
var remaining = waitForExit(seconds: 8, force: false)
if !remaining.isEmpty { remaining = waitForExit(seconds: 8, force: true) }
if !remaining.isEmpty {
    fputs("Existing Open Media Player process still alive (PID: " + remaining.map { String($0) }.joined(separator: ", ") + "); installation left unchanged.\n", stderr)
    exit(1)
}
print("Previous Open Media Player instances closed: \(initial.count); no live matching process remains.")
SWIFT
if [[ "$mode" == try ]]; then
  echo "New build verified. Closing previous Open Media Player preview copies..."
  /usr/bin/xcrun swift "$work/quit-player.swift" "$app"
  echo "Launching local source build $version ($sha). Quit with Command-Q to clean all temporary build files."
  /usr/bin/open -n -W "$app"
  echo "Application exited; removing temporary source and app."
else
  echo "BUILD_TIMING identity_verify_seconds=$((SECONDS-sign_started))"
  install_started=$SECONDS
  echo "OMP_BUILD_STAGE 92 Cài đặt app đã xác minh"
  # Stage the verified app beside the destination, without administrator rights.
  # Do not touch existing installations until a new build has succeeded.
  dest="$destination"
  install_dir="$(dirname "$dest")"
  mkdir -p "$install_dir"
  [[ -w "$install_dir" ]] || { echo "Application directory is not writable; install in ~/Applications." >&2; exit 1; }
  stage="$(mktemp -d "$install_dir/.omp-install.XXXXXXXX")"
  backup="$stage/previous.app"
  staged="$stage/Open Media Player.app"
  install_cleanup() {
    # Restore the previous application if interrupted during replacement.
    if [[ -e "$backup" && ! -e "$dest" ]]; then
      mv "$backup" "$dest" || { echo "Previous app retained at $backup" >&2; cleanup; return; }
    fi
    rm -rf "$stage"
    cleanup
  }
  trap install_cleanup EXIT
  /usr/bin/ditto "$app" "$staged"
  /usr/bin/codesign --verify --deep --strict "$staged"
  if [[ -e "$dest" || -L "$dest" ]]; then
    [[ ! -L "$dest" && -d "$dest" ]] || { echo "Unexpected destination; refusing to replace $dest" >&2; exit 1; }
    [[ "$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$dest/Contents/Info.plist")" == org.openprojects.mediaplayer.preview ]] || { echo "Different app at destination; not replaced." >&2; exit 1; }
  fi
  /usr/bin/xcrun swift "$work/quit-player.swift"
  if [[ -e "$dest" ]]; then mv "$dest" "$backup"; fi
  mv "$staged" "$dest"
  if ! /usr/bin/codesign --verify --deep --strict "$dest" || ! /usr/bin/open -n "$dest"; then
    rm -rf "$dest"
    echo "Installation or launch failed; restoring previous app if present." >&2
    exit 1
  fi
  echo "BUILD_TIMING install_launch_seconds=$((SECONDS-install_started)) total_install_seconds=$((SECONDS-install_total_started))"
  echo "Installed Open Media Player $version ($sha) at $dest"
  echo "The app stays installed after quitting; temporary files are removed."
fi
