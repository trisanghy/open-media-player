#!/bin/bash
# Build current experimental source, run from a temporary bundle, clean on exit.
set -euo pipefail
export LC_ALL=C
printf '%s\n' 'Open Media Player — LOCAL SOURCE BUILD ONLY / launcher v15 — try or install from source'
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
cleanup() {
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
  mkdir -p "$HOME/Library/Caches/org.openprojects.mediaplayer.preview"
  candidate_lock="$HOME/Library/Caches/org.openprojects.mediaplayer.preview/update.lock"
  mkdir "$candidate_lock" 2>/dev/null || { echo "Another update is running (or a stale update lock exists)." >&2; exit 1; }
  lock="$candidate_lock"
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
echo "Fetching latest experimental source (not a release)..."
repo=https://github.com/trisanghy/open-media-player.git
branch=experiment/open-media-player-lab
# Do not populate even the repository root until source-only exclusions are installed.
/usr/bin/git -c protocol.version=2 clone --no-checkout --filter=blob:none --single-branch --no-tags --branch "$branch" "$repo" "$work/source"
/usr/bin/git -C "$work/source" sparse-checkout set --no-cone '/LICENSE' '/open-media-player/**' '/media-player-demo/**' '!/media-player-demo/previews/**' '!/media-player-demo/previews-local/**' '!/media-player-demo/dist/**' '!/open-media-player/previews/**' '!/open-media-player/previews-local/**' '!/open-media-player/dist/**' '!*.dmg' '!*.zip' '!*.app/**'
anchor=53e581a48cc49a4ba9f6e51c8aa4ea5360308052
cd "$work/source"
/usr/bin/git merge-base --is-ancestor "$anchor" HEAD || { echo "Version anchor missing." >&2; exit 1; }
paths=(open-media-player .github/workflows/open-media-player.yml media-player-demo .github/workflows/open-media-player-demo.yml ':(exclude)open-media-player/previews/**' ':(exclude)open-media-player/previews-local/**' ':(exclude)open-media-player/dist/**' ':(exclude)media-player-demo/previews/**' ':(exclude)media-player-demo/previews-local/**' ':(exclude)media-player-demo/dist/**')
if [[ "$mode" == list ]]; then
  count="$(/usr/bin/git rev-list --first-parent --full-history --count "$anchor..HEAD" -- "${paths[@]}")"
  count=$((count+223))
  tip="$(/usr/bin/git rev-parse HEAD)"
  # Read the explicit version marker at each revision; old history retains 0.9.x.
  emit_version() {
    local hash="$1" legacy="$2" selected
    selected="$({ /usr/bin/git show "$hash:open-media-player/version.sh" 2>/dev/null || true; } | sed -n 's/^release_version=\([0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*\)$/\1/p')"
    /usr/bin/git log -1 --format="OMP_VERSION%x09${selected:-0.9.$legacy}%x09%H%x09%cs%x09%s" "$hash"
  }
  emit_version "$tip" "$count"
  i="$count"
  while IFS= read -r hash; do
    if [[ "$hash" != "$tip" ]]; then emit_version "$hash" "$i"; fi
    i=$((i-1))
  done < <(/usr/bin/git rev-list --first-parent --full-history --max-count=40 "$anchor..HEAD" -- "${paths[@]}")
  exit 0
fi
if [[ "$revision" != latest ]]; then
  /usr/bin/git merge-base --is-ancestor "$anchor" "$revision" && /usr/bin/git merge-base --is-ancestor "$revision" HEAD || { echo "Revision is outside the experimental history." >&2; exit 1; }
  /usr/bin/git checkout --detach "$revision"
else
  /usr/bin/git checkout --detach HEAD
fi

sha="$(/usr/bin/git -C "$work/source" rev-parse HEAD)"
[[ "$sha" =~ ^[0-9a-f]{40}$ ]]
if [[ -d "$work/source/open-media-player" ]]; then
  cd "$work/source/open-media-player"
else
  cd "$work/source/media-player-demo"
fi
test -f build.sh
test ! -e dist
printf '%s\n' "Compiling source $sha on this Mac. No prebuilt APP, ZIP or DMG."
# The shared build script downloads VLCKit, compiles Swift/Obj-C, signs the bundle.
# No DMG, Homebrew, full Xcode or GitHub Actions result is needed.
GITHUB_SHA="$sha" OMP_SKIP_DMG=1 /bin/bash ./build.sh
test ! -e "dist/OpenMediaPlayer-mac-arm64.dmg"
test ! -e "dist/OpenMediaPlayer-mac-x86_64.dmg"
app="$PWD/dist/Open Media Player.app"
test -x "$app/Contents/MacOS/OpenMediaPlayer"
test "$(/usr/libexec/PlistBuddy -c 'Print OMPSourceSHA' "$app/Contents/Info.plist")" = "$sha"
/usr/bin/codesign --verify --deep --strict "$app"
version="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$app/Contents/Info.plist")"
# Preserve the local signing identity across updates. Never change system
# trust settings, create a certificate silently, or reset TCC permissions.
if [[ "$mode" == install ]]; then
  identity="${OMP_SIGN_IDENTITY:-}"
  previous_identity=""
  previous_requirement=""
  identities="$(/usr/bin/security find-identity -v -p codesigning 2>/dev/null || true)"
  if [[ -e "$destination" ]]; then
    [[ ! -L "$destination" && -d "$destination" ]] || { echo "Unexpected destination." >&2; exit 1; }
    [[ "$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$destination/Contents/Info.plist")" == org.openprojects.mediaplayer.preview ]] || { echo "Different application at destination." >&2; exit 1; }
    /usr/bin/codesign --verify --deep --strict "$destination" || { echo "Installed signature invalid; not replacing." >&2; exit 1; }
    /usr/bin/codesign -d --extract-certificates "$work/previous-cert-" "$destination" >/dev/null 2>&1 || true
    if [[ -s "$work/previous-cert-0" ]]; then
      previous_identity="$(/usr/bin/shasum -a 1 "$work/previous-cert-0" | awk '{print toupper($1)}')"
      previous_requirement="$(/usr/bin/codesign -d -r- "$destination" 2>&1 | sed -n 's/^designated => //p')"
    fi
  fi
  if [[ -z "$identity" && -n "$previous_identity" ]]; then
    identity="$previous_identity"
  fi
  if [[ -z "$identity" ]]; then
    # Only auto-select the dedicated OMP certificate if exactly one valid
    # matching identity exists in the user's keychain.
    matches="$(printf '%s\n' "$identities" | awk '/"Open Media Player Local"$/ {print $2}')"
    if [[ "$(printf '%s\n' "$matches" | grep -c '^[A-Fa-f0-9]\{40\}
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
  echo "Installed Open Media Player $version ($sha) at $dest"
  echo "The app stays installed after quitting; temporary files are removed."
fi
 || true)" == 1 ]]; then
      identity="$matches"
    fi
  fi
  if [[ -n "$identity" ]]; then
    [[ "$identity" =~ ^[A-Fa-f0-9]{40}$ ]] || { echo "OMP_SIGN_IDENTITY must be a SHA-1 certificate fingerprint." >&2; exit 1; }
    identity="$(printf '%s' "$identity" | tr '[:lower:]' '[:upper:]')"
    printf '%s\n' "$identities" | awk -v id="$identity" '$2==id{found=1} END{exit !found}' || {
      echo "Previous/requested signing identity unavailable. Existing app left unchanged; no ad-hoc downgrade." >&2; exit 1;
    }
    if [[ -n "$previous_identity" && "$identity" != "$previous_identity" ]]; then
      echo "Signing identity change refused; existing app left unchanged." >&2; exit 1
    fi
    echo "Signing local app with persistent Keychain identity: $identity"
    /usr/bin/codesign --force --deep --sign "$identity" "$app/Contents/Frameworks/VLCKit.framework"
    /usr/bin/codesign --force --sign "$identity" "$app"
    /usr/bin/codesign --verify --deep --strict "$app"
    if [[ -n "$previous_identity" ]]; then
      [[ -n "$previous_requirement" ]] || { echo "Unable to read previous designated requirement." >&2; exit 1; }
      /usr/bin/codesign --verify --strict -R="$previous_requirement" "$app" || {
        echo "New build does not satisfy previous app identity; existing app left unchanged." >&2; exit 1;
      }
      echo "Previous designated requirement verified; signing identity preserved."
    else
      echo "First persistent signature: macOS may request permissions once more."
    fi
  else
    echo "WARNING: ad-hoc signature; macOS may ask for permissions again. Create the dedicated Open Media Player Local code-signing identity to preserve permissions."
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
  echo "Installed Open Media Player $version ($sha) at $dest"
  echo "The app stays installed after quitting; temporary files are removed."
fi
