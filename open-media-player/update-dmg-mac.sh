#!/bin/bash
# Download verified CI DMGs only. Never build, reset TCC or disable Gatekeeper.
set -euo pipefail
export LC_ALL=C
repo=trisanghy/open-media-player
prefix=nightly-self-optimize-
id=org.openprojects.mediaplayer.preview
mode="${1:-list}"; channel="${2:-nightly}"; requested="${3:-latest}"; dest="${4:-$HOME/Applications/Open Media Player.app}"
[[ "$mode" == list || "$mode" == install ]] || { echo "Usage: update-dmg-mac.sh list|install stable|nightly [sha|latest] [app path]" >&2; exit 2; }
[[ "$channel" == stable || "$channel" == nightly ]] || exit 2
[[ "$(uname -s)" == Darwin && "$(uname -m)" == arm64 ]] || { echo "Verified DMG updates currently require native Apple Silicon macOS." >&2; exit 1; }
work="$(mktemp -d "${TMPDIR:-/tmp}/omp-dmg.XXXXXXXX")"
mount="$work/mount"; mounted=0; stage=""; backup=""; replaced=0; committed=0; reopen=0
cleanup(){
  if [[ "$committed" == 0 && -n "$backup" && -e "$backup" ]]; then
    if [[ "$replaced" == 1 && -d "$dest" ]]; then rm -rf -- "$dest"; fi
    if [[ ! -e "$dest" ]]; then mv "$backup" "$dest" || { echo "Previous app retained at $backup" >&2; stage=""; }; fi
    if [[ -e "$backup" ]]; then stage=""; fi
  fi
  if [[ "$committed" == 0 && "$reopen" == 1 && -d "$dest" ]]; then /usr/bin/open -n "$dest" || true; fi
  [[ -z "$stage" ]] || rm -rf -- "$stage"
  if [[ "$mounted" == 1 ]]; then /usr/bin/hdiutil detach "$mount" >/dev/null 2>&1 || { echo "Unable to detach $mount" >&2; return; }; fi
  rm -rf -- "$work"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
download(){ /usr/bin/curl -fsSL --retry 3 --connect-timeout 15 --proto '=https' --proto-redir '=https' "$1" -o "$2"; }
api="https://api.github.com/repos/$repo/releases"
if [[ "$channel" == stable ]]; then
  api_url="$api/latest"; manifest_channel=stable
else
  api_url="$api?per_page=100"
  case "$prefix" in
    nightly-lab-) manifest_channel=lab ;;
    nightly-self-optimize-) manifest_channel=self-optimize ;;
    *) echo "Unknown Nightly channel" >&2; exit 1 ;;
  esac
fi
# Public static manifests are maintained only after the release publish gate.
# No GitHub token or git installation is needed on the user's Mac.
# Prefer the API when available to detect releases published outside this workflow.
if ! /usr/bin/curl -fsSL --connect-timeout 5 --max-time 12 --proto '=https' --proto-redir '=https' "$api_url" -o "$work/releases.json"; then
  echo "GitHub Releases API unavailable; checking published $manifest_channel manifest." >&2
  /usr/bin/curl -fsSL --connect-timeout 8 --max-time 20 --proto '=https' --proto-redir '=https' "https://raw.githubusercontent.com/$repo/updates/omp-$manifest_channel/update-release.json" -o "$work/releases.json" || { echo "No verified update metadata available. Existing app retained." >&2; exit 1; }
fi
cat > "$work/parse.js" <<'JXA'
ObjC.import('Foundation');
function run(argv) {
  var raw=$.NSString.stringWithContentsOfFileEncodingError(argv[0], $.NSUTF8StringEncoding, null);
  var payload=JSON.parse(ObjC.unwrap(raw)), channel=argv[1], prefix=argv[2];
  var releases=Array.isArray(payload)?payload:[payload];
  releases.sort(function(a,b){return String(b.published_at||'').localeCompare(String(a.published_at||''));});
  for(var i=0;i<releases.length;i++){
    var r=releases[i], sha=String(r.target_commitish||''), tag=String(r.tag_name||'');
    if(r.draft || !/^[0-9a-f]{40}$/.test(sha) || !/^[A-Za-z0-9._-]+$/.test(tag))continue;
    if(channel==='stable' ? r.prerelease : (!r.prerelease || tag!==prefix+sha))continue;
    var base='https://github.com/trisanghy/open-media-player/releases/download/'+tag+'/';
    var assets=r.assets||[], checksum=null, dmg=null, version='';
    for(var j=0;j<assets.length;j++){
      var a=assets[j], name=String(a.name||''), url=String(a.browser_download_url||'');
      if(url!==base+name || a.state!=='uploaded' || !(a.size>0))continue;
      if(name==='SHA256SUMS.txt')checksum=url;
      var m=/^OpenMediaPlayer-([0-9]+\.[0-9]+\.[0-9]+(?:\.[0-9]+)?)-mac-arm64-([0-9a-f]{8})\.dmg$/.exec(name);
      if(m && m[2]===sha.slice(0,8)){dmg=a;version=m[1];}
    }
    if(dmg && checksum)return [version,sha,String(r.published_at||'').slice(0,10),dmg.browser_download_url,checksum,dmg.name,tag].join('\t');
  }
  throw Error('No verified '+channel+' DMG is available for this channel.');
}
JXA
record="$(/usr/bin/osascript -l JavaScript "$work/parse.js" "$work/releases.json" "$channel" "$prefix")"
IFS=$'\t' read -r version sha date dmg_url checksum_url dmg_name tag <<< "$record"
[[ -n "$version" && "$sha" =~ ^[0-9a-f]{40}$ && -n "$tag" && -n "$dmg_url" && -n "$checksum_url" ]] || exit 1
if [[ "$mode" == list ]]; then printf 'OMP_VERSION\t%s\t%s\t%s\t%s DMG\n' "$version" "$sha" "$date" "$channel"; exit 0; fi
[[ "$requested" == latest || "$requested" == "$sha" ]] || { echo "Release changed; scan again before installing." >&2; exit 1; }
# With no explicit destination, locate the single installed copy.
if [[ $# -lt 4 ]]; then
  home_app="$HOME/Applications/Open Media Player.app"
  system_app="/Applications/Open Media Player.app"
  if [[ -d "$home_app" && -d "$system_app" ]]; then
    echo "Two OMP installations found; specify the desired app path as argument 4." >&2; exit 1
  elif [[ -d "$system_app" ]]; then dest="$system_app"
  fi
fi
case "$dest" in "$HOME/Applications/Open Media Player.app"|"/Applications/Open Media Player.app") ;; *) echo "Unsupported application location." >&2; exit 1;; esac
[[ -d "$dest" && ! -L "$dest" ]] || { echo "Installed OMP app not found at $dest" >&2; exit 1; }
plist(){ /usr/libexec/PlistBuddy -c "Print $2" "$1/Contents/Info.plist"; }
[[ "$(plist "$dest" CFBundleIdentifier)" == "$id" ]] || exit 1
if [[ "$(plist "$dest" OMPSourceSHA)" == "$sha" ]]; then echo "Already installed: $channel $version ($sha)."; exit 0; fi
parent="$(dirname "$dest")"
[[ -w "$parent" ]] || { echo "Application directory is not writable; no sudo attempted." >&2; exit 1; }
lockdir="$HOME/Library/Caches/org.openprojects.mediaplayer.preview"; mkdir -p "$lockdir"
exec 9>>"$lockdir/update.flock"
/usr/bin/perl -e 'exit(flock(STDIN, 6) ? 0 : 75)' <&9 || { echo "Another OMP updater is running." >&2; exit 1; }
/usr/bin/codesign --verify --deep --strict "$dest"
# codesign prints an implicit designated requirement with a leading "# ".
# Parse both forms before downloading, and verify against the installed app.
requirement_output="$(/usr/bin/codesign -d -r- "$dest" 2>&1)"
requirement="$(printf '%s\n' "$requirement_output" | sed -nE 's/^[[:space:]]*(#[[:space:]]*)?designated[[:space:]]*=>[[:space:]]*(.+)$/\2/p')"
[[ -n "$requirement" && "$requirement" != *
download "$checksum_url" "$work/SHA256SUMS.txt"
expected="$(awk -v f="$dmg_name" '($2==f || $2=="*"f) && length($1)==64 && $1 !~ /[^0-9a-fA-F]/ {print tolower($1)}' "$work/SHA256SUMS.txt")"
[[ "$expected" =~ ^[0-9a-f]{64}$ ]] || { echo "Missing or ambiguous DMG checksum." >&2; exit 1; }
download "$dmg_url" "$work/$dmg_name"
actual="$(/usr/bin/shasum -a 256 "$work/$dmg_name" | awk '{print $1}')"
[[ "$actual" == "$expected" ]] || { echo "DMG SHA-256 mismatch." >&2; exit 1; }
/usr/bin/hdiutil verify "$work/$dmg_name" >/dev/null
mkdir "$mount"
/usr/bin/hdiutil attach "$work/$dmg_name" -readonly -nobrowse -mountpoint "$mount" >/dev/null
mounted=1
incoming="$mount/Open Media Player.app"
[[ -d "$incoming" && ! -L "$incoming" && "$(plist "$incoming" CFBundleIdentifier)" == "$id" && "$(plist "$incoming" OMPSourceSHA)" == "$sha" && "$(plist "$incoming" CFBundleShortVersionString)" == "$version" ]] || { echo "DMG app identity/version does not match release." >&2; exit 1; }
/usr/bin/codesign --verify --deep --strict "$incoming"
stage="$(mktemp -d "$parent/.omp-dmg-install.XXXXXXXX")"; backup="$stage/previous.app"; staged="$stage/Open Media Player.app"
/usr/bin/ditto "$incoming" "$staged"
/usr/bin/hdiutil detach "$mount" >/dev/null
mounted=0
rm -f -- "$work/$dmg_name"
[[ ! -e "$work/$dmg_name" ]] || exit 1
if ! /usr/bin/codesign --verify --strict -R="$requirement" "$staged" >/dev/null 2>&1; then
  /usr/bin/codesign -d --extract-certificates="$work/previous-cert-" "$dest" >/dev/null 2>&1 || true
  identity=""
  if [[ -s "$work/previous-cert-0" ]]; then
    identity="$(/usr/bin/shasum -a 1 "$work/previous-cert-0" | awk '{print toupper($1)}')"
  elif [[ "${OMP_ALLOW_IDENTITY_MIGRATION:-0}" == 1 ]]; then
    identity="${OMP_SIGN_IDENTITY:-}"
    if [[ -z "$identity" ]]; then identity="$(/usr/bin/security find-identity -v -p codesigning | awk '/"Open Media Player Local"$/ {print $2}')"; fi
    echo "Explicit one-time signing migration: macOS may ask for permissions again."
  else
    echo "Existing app is ad-hoc signed. Permissions cannot be guaranteed; explicit migration to a persistent identity is required." >&2; exit 1
  fi
  [[ "$identity" =~ ^[A-Fa-f0-9]{40}$ ]] || { echo "No unique persistent signing identity available." >&2; exit 1; }
  identity="$(printf '%s' "$identity" | tr '[:lower:]' '[:upper:]')"
  /usr/bin/security find-identity -v -p codesigning | awk -v id="$identity" '$2==id{found=1} END{exit !found}' || { echo "Existing signing private key unavailable; app left unchanged." >&2; exit 1; }
  /usr/bin/codesign --force --deep --sign "$identity" "$staged/Contents/Frameworks/VLCKit.framework"
  /usr/bin/codesign --force --sign "$identity" "$staged"
  if [[ -s "$work/previous-cert-0" ]]; then /usr/bin/codesign --verify --strict -R="$requirement" "$staged" || { echo "Previous signing requirement not satisfied." >&2; exit 1; }; fi
fi
/usr/bin/codesign --verify --deep --strict "$staged"
[[ "$(plist "$staged" CFBundleIdentifier)" == "$id" && "$(plist "$staged" OMPSourceSHA)" == "$sha" ]] || exit 1
echo "DMG and staged app verified; ready to replace."
if [[ -n "${OMP_GUI_PID:-}" && -n "${OMP_UPDATE_READY:-}" ]]; then
  [[ "$OMP_GUI_PID" =~ ^[0-9]+$ && "$OMP_GUI_PID" -gt 1 ]] || exit 1
  others="$(/usr/bin/pgrep -x OpenMediaPlayer | awk -v pid="$OMP_GUI_PID" '$1!=pid' || true)"
  [[ -z "$others" ]] || { echo "Close other OMP instances before updating." >&2; exit 1; }
  : > "$OMP_UPDATE_READY"
  for ((i=0;i<150;i++)); do if ! kill -0 "$OMP_GUI_PID" 2>/dev/null; then break; fi; sleep 0.2; done
  if kill -0 "$OMP_GUI_PID" 2>/dev/null; then echo "App did not quit; update stopped." >&2; exit 1; fi
  reopen=1
else
  # Ask Launch Services to quit the exact installed bundle normally.
  # No Apple Events permission, forced termination, or compiler needed.
  cat > "$work/quit.js" <<'JXA'
ObjC.import('AppKit');
function run(argv) {
  var id=argv[0], target=ObjC.unwrap($.NSURL.fileURLWithPath(argv[1]).URLByResolvingSymlinksInPath.path);
  function matching() {
    var apps=$.NSRunningApplication.runningApplicationsWithBundleIdentifier(id), found=[];
    for(var i=0;i<Number(apps.count);i++){
      var app=apps.objectAtIndex(i);
      if(app.terminated)continue;
      var path=ObjC.unwrap(app.bundleURL.URLByResolvingSymlinksInPath.path);
      if(path!==target)throw Error('Another OMP installation is running: '+path);
      found.push(app);
    }
    return found;
  }
  var apps=matching();
  for(var i=0;i<apps.length;i++) {
    if(!apps[i].terminate && !apps[i].terminated)throw Error('OMP refused normal termination.');
  }
  for(var n=0;n<150;n++){
    if(matching().length===0)return 'OMP closed normally.';
    $.NSThread.sleepForTimeInterval(0.2);
  }
  throw Error('OMP did not quit; no application files were replaced.');
}
JXA
  /usr/bin/osascript -l JavaScript "$work/quit.js" "$id" "$dest"
  reopen=1
fi
mv "$dest" "$backup"
mv "$staged" "$dest"
replaced=1
/usr/bin/codesign --verify --deep --strict "$dest"
/usr/bin/open -n "$dest"
committed=1
echo "Installed $channel $version ($sha) from verified DMG. No source build."
\n'* ]] || { echo "Cannot read a unique installed signing requirement; no DMG downloaded." >&2; exit 1; }
/usr/bin/codesign --verify --strict -R="$requirement" "$dest"
signature_info="$(/usr/bin/codesign -d --verbose=4 "$dest" 2>&1)"
if printf '%s\n' "$signature_info" | grep -q '^Signature=adhoc
download "$checksum_url" "$work/SHA256SUMS.txt"
expected="$(awk -v f="$dmg_name" '($2==f || $2=="*"f) && length($1)==64 && $1 !~ /[^0-9a-fA-F]/ {print tolower($1)}' "$work/SHA256SUMS.txt")"
[[ "$expected" =~ ^[0-9a-f]{64}$ ]] || { echo "Missing or ambiguous DMG checksum." >&2; exit 1; }
download "$dmg_url" "$work/$dmg_name"
actual="$(/usr/bin/shasum -a 256 "$work/$dmg_name" | awk '{print $1}')"
[[ "$actual" == "$expected" ]] || { echo "DMG SHA-256 mismatch." >&2; exit 1; }
/usr/bin/hdiutil verify "$work/$dmg_name" >/dev/null
mkdir "$mount"
/usr/bin/hdiutil attach "$work/$dmg_name" -readonly -nobrowse -mountpoint "$mount" >/dev/null
mounted=1
incoming="$mount/Open Media Player.app"
[[ -d "$incoming" && ! -L "$incoming" && "$(plist "$incoming" CFBundleIdentifier)" == "$id" && "$(plist "$incoming" OMPSourceSHA)" == "$sha" && "$(plist "$incoming" CFBundleShortVersionString)" == "$version" ]] || { echo "DMG app identity/version does not match release." >&2; exit 1; }
/usr/bin/codesign --verify --deep --strict "$incoming"
stage="$(mktemp -d "$parent/.omp-dmg-install.XXXXXXXX")"; backup="$stage/previous.app"; staged="$stage/Open Media Player.app"
/usr/bin/ditto "$incoming" "$staged"
/usr/bin/hdiutil detach "$mount" >/dev/null
mounted=0
rm -f -- "$work/$dmg_name"
[[ ! -e "$work/$dmg_name" ]] || exit 1
if ! /usr/bin/codesign --verify --strict -R="$requirement" "$staged" >/dev/null 2>&1; then
  /usr/bin/codesign -d --extract-certificates="$work/previous-cert-" "$dest" >/dev/null 2>&1 || true
  identity=""
  if [[ -s "$work/previous-cert-0" ]]; then
    identity="$(/usr/bin/shasum -a 1 "$work/previous-cert-0" | awk '{print toupper($1)}')"
  elif [[ "${OMP_ALLOW_IDENTITY_MIGRATION:-0}" == 1 ]]; then
    identity="${OMP_SIGN_IDENTITY:-}"
    if [[ -z "$identity" ]]; then identity="$(/usr/bin/security find-identity -v -p codesigning | awk '/"Open Media Player Local"$/ {print $2}')"; fi
    echo "Explicit one-time signing migration: macOS may ask for permissions again."
  else
    echo "Existing app is ad-hoc signed. Permissions cannot be guaranteed; explicit migration to a persistent identity is required." >&2; exit 1
  fi
  [[ "$identity" =~ ^[A-Fa-f0-9]{40}$ ]] || { echo "No unique persistent signing identity available." >&2; exit 1; }
  identity="$(printf '%s' "$identity" | tr '[:lower:]' '[:upper:]')"
  /usr/bin/security find-identity -v -p codesigning | awk -v id="$identity" '$2==id{found=1} END{exit !found}' || { echo "Existing signing private key unavailable; app left unchanged." >&2; exit 1; }
  /usr/bin/codesign --force --deep --sign "$identity" "$staged/Contents/Frameworks/VLCKit.framework"
  /usr/bin/codesign --force --sign "$identity" "$staged"
  if [[ -s "$work/previous-cert-0" ]]; then /usr/bin/codesign --verify --strict -R="$requirement" "$staged" || { echo "Previous signing requirement not satisfied." >&2; exit 1; }; fi
fi
/usr/bin/codesign --verify --deep --strict "$staged"
[[ "$(plist "$staged" CFBundleIdentifier)" == "$id" && "$(plist "$staged" OMPSourceSHA)" == "$sha" ]] || exit 1
echo "DMG and staged app verified; ready to replace."
if [[ -n "${OMP_GUI_PID:-}" && -n "${OMP_UPDATE_READY:-}" ]]; then
  [[ "$OMP_GUI_PID" =~ ^[0-9]+$ && "$OMP_GUI_PID" -gt 1 ]] || exit 1
  others="$(/usr/bin/pgrep -x OpenMediaPlayer | awk -v pid="$OMP_GUI_PID" '$1!=pid' || true)"
  [[ -z "$others" ]] || { echo "Close other OMP instances before updating." >&2; exit 1; }
  : > "$OMP_UPDATE_READY"
  for ((i=0;i<150;i++)); do if ! kill -0 "$OMP_GUI_PID" 2>/dev/null; then break; fi; sleep 0.2; done
  if kill -0 "$OMP_GUI_PID" 2>/dev/null; then echo "App did not quit; update stopped." >&2; exit 1; fi
  reopen=1
else
  # Ask Launch Services to quit the exact installed bundle normally.
  # No Apple Events permission, forced termination, or compiler needed.
  cat > "$work/quit.js" <<'JXA'
ObjC.import('AppKit');
function run(argv) {
  var id=argv[0], target=ObjC.unwrap($.NSURL.fileURLWithPath(argv[1]).URLByResolvingSymlinksInPath.path);
  function matching() {
    var apps=$.NSRunningApplication.runningApplicationsWithBundleIdentifier(id), found=[];
    for(var i=0;i<Number(apps.count);i++){
      var app=apps.objectAtIndex(i);
      if(app.terminated)continue;
      var path=ObjC.unwrap(app.bundleURL.URLByResolvingSymlinksInPath.path);
      if(path!==target)throw Error('Another OMP installation is running: '+path);
      found.push(app);
    }
    return found;
  }
  var apps=matching();
  for(var i=0;i<apps.length;i++) {
    if(!apps[i].terminate && !apps[i].terminated)throw Error('OMP refused normal termination.');
  }
  for(var n=0;n<150;n++){
    if(matching().length===0)return 'OMP closed normally.';
    $.NSThread.sleepForTimeInterval(0.2);
  }
  throw Error('OMP did not quit; no application files were replaced.');
}
JXA
  /usr/bin/osascript -l JavaScript "$work/quit.js" "$id" "$dest"
  reopen=1
fi
mv "$dest" "$backup"
mv "$staged" "$dest"
replaced=1
/usr/bin/codesign --verify --deep --strict "$dest"
/usr/bin/open -n "$dest"
committed=1
echo "Installed $channel $version ($sha) from verified DMG. No source build."
 && [[ "${OMP_ALLOW_IDENTITY_MIGRATION:-0}" != 1 ]]; then
  echo "Existing app is ad-hoc signed. A different build cannot guarantee existing macOS permissions. Explicit persistent signing migration required; no DMG downloaded." >&2
  exit 1
fi
echo "Downloading $channel DMG $version ($sha)"
download "$checksum_url" "$work/SHA256SUMS.txt"
expected="$(awk -v f="$dmg_name" '($2==f || $2=="*"f) && length($1)==64 && $1 !~ /[^0-9a-fA-F]/ {print tolower($1)}' "$work/SHA256SUMS.txt")"
[[ "$expected" =~ ^[0-9a-f]{64}$ ]] || { echo "Missing or ambiguous DMG checksum." >&2; exit 1; }
download "$dmg_url" "$work/$dmg_name"
actual="$(/usr/bin/shasum -a 256 "$work/$dmg_name" | awk '{print $1}')"
[[ "$actual" == "$expected" ]] || { echo "DMG SHA-256 mismatch." >&2; exit 1; }
/usr/bin/hdiutil verify "$work/$dmg_name" >/dev/null
mkdir "$mount"
/usr/bin/hdiutil attach "$work/$dmg_name" -readonly -nobrowse -mountpoint "$mount" >/dev/null
mounted=1
incoming="$mount/Open Media Player.app"
[[ -d "$incoming" && ! -L "$incoming" && "$(plist "$incoming" CFBundleIdentifier)" == "$id" && "$(plist "$incoming" OMPSourceSHA)" == "$sha" && "$(plist "$incoming" CFBundleShortVersionString)" == "$version" ]] || { echo "DMG app identity/version does not match release." >&2; exit 1; }
/usr/bin/codesign --verify --deep --strict "$incoming"
stage="$(mktemp -d "$parent/.omp-dmg-install.XXXXXXXX")"; backup="$stage/previous.app"; staged="$stage/Open Media Player.app"
/usr/bin/ditto "$incoming" "$staged"
/usr/bin/hdiutil detach "$mount" >/dev/null
mounted=0
rm -f -- "$work/$dmg_name"
[[ ! -e "$work/$dmg_name" ]] || exit 1
if ! /usr/bin/codesign --verify --strict -R="$requirement" "$staged" >/dev/null 2>&1; then
  /usr/bin/codesign -d --extract-certificates="$work/previous-cert-" "$dest" >/dev/null 2>&1 || true
  identity=""
  if [[ -s "$work/previous-cert-0" ]]; then
    identity="$(/usr/bin/shasum -a 1 "$work/previous-cert-0" | awk '{print toupper($1)}')"
  elif [[ "${OMP_ALLOW_IDENTITY_MIGRATION:-0}" == 1 ]]; then
    identity="${OMP_SIGN_IDENTITY:-}"
    if [[ -z "$identity" ]]; then identity="$(/usr/bin/security find-identity -v -p codesigning | awk '/"Open Media Player Local"$/ {print $2}')"; fi
    echo "Explicit one-time signing migration: macOS may ask for permissions again."
  else
    echo "Existing app is ad-hoc signed. Permissions cannot be guaranteed; explicit migration to a persistent identity is required." >&2; exit 1
  fi
  [[ "$identity" =~ ^[A-Fa-f0-9]{40}$ ]] || { echo "No unique persistent signing identity available." >&2; exit 1; }
  identity="$(printf '%s' "$identity" | tr '[:lower:]' '[:upper:]')"
  /usr/bin/security find-identity -v -p codesigning | awk -v id="$identity" '$2==id{found=1} END{exit !found}' || { echo "Existing signing private key unavailable; app left unchanged." >&2; exit 1; }
  /usr/bin/codesign --force --deep --sign "$identity" "$staged/Contents/Frameworks/VLCKit.framework"
  /usr/bin/codesign --force --sign "$identity" "$staged"
  if [[ -s "$work/previous-cert-0" ]]; then /usr/bin/codesign --verify --strict -R="$requirement" "$staged" || { echo "Previous signing requirement not satisfied." >&2; exit 1; }; fi
fi
/usr/bin/codesign --verify --deep --strict "$staged"
[[ "$(plist "$staged" CFBundleIdentifier)" == "$id" && "$(plist "$staged" OMPSourceSHA)" == "$sha" ]] || exit 1
echo "DMG and staged app verified; ready to replace."
if [[ -n "${OMP_GUI_PID:-}" && -n "${OMP_UPDATE_READY:-}" ]]; then
  [[ "$OMP_GUI_PID" =~ ^[0-9]+$ && "$OMP_GUI_PID" -gt 1 ]] || exit 1
  others="$(/usr/bin/pgrep -x OpenMediaPlayer | awk -v pid="$OMP_GUI_PID" '$1!=pid' || true)"
  [[ -z "$others" ]] || { echo "Close other OMP instances before updating." >&2; exit 1; }
  : > "$OMP_UPDATE_READY"
  for ((i=0;i<150;i++)); do if ! kill -0 "$OMP_GUI_PID" 2>/dev/null; then break; fi; sleep 0.2; done
  if kill -0 "$OMP_GUI_PID" 2>/dev/null; then echo "App did not quit; update stopped." >&2; exit 1; fi
  reopen=1
else
  # Ask Launch Services to quit the exact installed bundle normally.
  # No Apple Events permission, forced termination, or compiler needed.
  cat > "$work/quit.js" <<'JXA'
ObjC.import('AppKit');
function run(argv) {
  var id=argv[0], target=ObjC.unwrap($.NSURL.fileURLWithPath(argv[1]).URLByResolvingSymlinksInPath.path);
  function matching() {
    var apps=$.NSRunningApplication.runningApplicationsWithBundleIdentifier(id), found=[];
    for(var i=0;i<Number(apps.count);i++){
      var app=apps.objectAtIndex(i);
      if(app.terminated)continue;
      var path=ObjC.unwrap(app.bundleURL.URLByResolvingSymlinksInPath.path);
      if(path!==target)throw Error('Another OMP installation is running: '+path);
      found.push(app);
    }
    return found;
  }
  var apps=matching();
  for(var i=0;i<apps.length;i++) {
    if(!apps[i].terminate && !apps[i].terminated)throw Error('OMP refused normal termination.');
  }
  for(var n=0;n<150;n++){
    if(matching().length===0)return 'OMP closed normally.';
    $.NSThread.sleepForTimeInterval(0.2);
  }
  throw Error('OMP did not quit; no application files were replaced.');
}
JXA
  /usr/bin/osascript -l JavaScript "$work/quit.js" "$id" "$dest"
  reopen=1
fi
mv "$dest" "$backup"
mv "$staged" "$dest"
replaced=1
/usr/bin/codesign --verify --deep --strict "$dest"
/usr/bin/open -n "$dest"
committed=1
echo "Installed $channel $version ($sha) from verified DMG. No source build."
