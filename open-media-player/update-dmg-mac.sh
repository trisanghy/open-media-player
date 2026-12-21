#!/bin/bash
# Download verified CI DMGs only. Never build, reset TCC or disable Gatekeeper.
# Prefer the old signing identity, otherwise install the verified release with a warning.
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
  if [[ "$committed" == 0 ]]; then
    if [[ "$replaced" == 1 && -d "$dest" ]]; then rm -rf -- "$dest"; fi
    if [[ -n "$backup" && -e "$backup" && ! -e "$dest" ]]; then
      mv "$backup" "$dest" || { echo "Previous app retained at $backup" >&2; stage=""; }
    fi
    if [[ -n "$backup" && -e "$backup" ]]; then stage=""; fi
  fi
  if [[ "$committed" == 0 && "$reopen" == 1 && -d "$dest" ]]; then /usr/bin/open -n "$dest" || true; fi
  [[ -z "$stage" ]] || rm -rf -- "$stage"
  if [[ "$mounted" == 1 ]]; then /usr/bin/hdiutil detach "$mount" >/dev/null 2>&1 || { echo "Unable to detach $mount" >&2; return; }; fi
  rm -rf -- "$work"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
download(){ /usr/bin/curl -fsSL --retry 3 --connect-timeout 15 --max-time 600 -H 'Cache-Control: no-cache' --proto '=https' --proto-redir '=https' "$1" -o "$2"; }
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
# The published channel manifest is authoritative; the general Releases list
# may be cached, paginated or contain older releases even when HTTP succeeds.
manifest_url="https://raw.githubusercontent.com/$repo/updates/omp-$manifest_channel/update-release.json"
scan_nonce="$(date +%s)"
fetch_metadata(){ /usr/bin/curl -fsSL --connect-timeout 5 --max-time 12 -H 'Cache-Control: no-cache, no-store, max-age=0' -H 'Pragma: no-cache' --proto '=https' --proto-redir '=https' "$1" -o "$2"; }
cat > "$work/parse.js" <<'JXA'
ObjC.import('Foundation');
function run(argv) {
  var raw=$.NSString.stringWithContentsOfFileEncodingError(argv[0], $.NSUTF8StringEncoding, null);
  var payload=JSON.parse(ObjC.unwrap(raw)), channel=argv[1], prefix=argv[2];
  var releases=Array.isArray(payload)?payload:[payload], requested=argv[3]||'latest';
  // The fallback listing may contain releases out of publication order.
  releases.sort(function(a,b){return String(b.published_at||'').localeCompare(String(a.published_at||''));});
  for(var i=0;i<releases.length;i++){
    var r=releases[i], sha=String(r.target_commitish||''), tag=String(r.tag_name||'');
    if(r.draft || !/^[0-9a-f]{40}$/.test(sha) || !/^[A-Za-z0-9._-]+$/.test(tag))continue;
    if(channel==='stable' ? r.prerelease : (!r.prerelease || tag!==prefix+sha))continue;
    if(requested!=='latest' && requested!==sha)continue;
    var base='https://github.com/trisanghy/open-media-player/releases/download/'+tag+'/';
    var assets=r.assets||[], checksum=null, dmg=null, version='';
    for(var j=0;j<assets.length;j++){
      var a=assets[j], name=String(a.name||''), url=String(a.browser_download_url||'');
      if(url!==base+name || a.state!=='uploaded' || !(a.size>0))continue;
      if(name==='SHA256SUMS.txt')checksum=url;
      var m=/^OpenMediaPlayer-([0-9]+\.[0-9]+\.[0-9]+(?:\.[0-9]+)?)-mac-arm64-([0-9a-f]{8})\.dmg$/.exec(name);
      if(m && m[2]===sha.slice(0,8)){dmg=a;version=m[1];}
    }
    if(dmg && checksum)return [version,sha,String(r.published_at||''),dmg.browser_download_url,checksum,dmg.name,tag].join('\t');
  }
  throw Error('No verified '+channel+' DMG is available for this channel.');
}
JXA
# Compare both sources, including a valid but stale manifest.
record=""; manifest_record=""; api_record=""
[[ "$requested" == latest || "$requested" =~ ^[0-9a-f]{40}$ ]] || { echo "Invalid requested revision." >&2; exit 2; }
if fetch_metadata "$manifest_url?omp_scan=$scan_nonce" "$work/manifest.json"; then
  manifest_record="$(/usr/bin/osascript -l JavaScript "$work/parse.js" "$work/manifest.json" "$channel" "$prefix" "$requested" 2>"$work/manifest-error.txt")" || manifest_record=""
fi
if [[ "$channel" == nightly && "$requested" != latest ]]; then api_url="$api/tags/$prefix$requested"; fi
case "$api_url" in *\?*) api_scan="$api_url&omp_scan=$scan_nonce";; *) api_scan="$api_url?omp_scan=$scan_nonce";; esac
if fetch_metadata "$api_scan" "$work/releases.json"; then
  api_record="$(/usr/bin/osascript -l JavaScript "$work/parse.js" "$work/releases.json" "$channel" "$prefix" "$requested" 2>"$work/api-error.txt")" || api_record=""
fi
record="$manifest_record"
if [[ -n "$api_record" ]]; then
  api_date="$(printf '%s\n' "$api_record" | cut -f3)"
  manifest_date="$(printf '%s\n' "$manifest_record" | cut -f3)"
  if [[ -z "$record" || "$api_date" > "$manifest_date" ]]; then record="$api_record"; fi
fi
[[ -n "$record" ]] || { echo "No verified $manifest_channel DMG metadata available. Existing app retained." >&2; exit 1; }
IFS=$'\t' read -r version sha date dmg_url checksum_url dmg_name tag <<< "$record"
[[ -n "$version" && "$sha" =~ ^[0-9a-f]{40}$ && -n "$tag" && -n "$dmg_url" && -n "$checksum_url" ]] || exit 1
if [[ "$mode" == list ]]; then
  printf 'OMP_VERSION\t%s\t%s\t%s\t%s DMG\n' "$version" "$sha" "${date:0:10}" "$channel"
  # Equal-version automatic upgrades require confirmed ancestry.
  current_sha="${OMP_CURRENT_SHA:-}"; current_version="${OMP_CURRENT_VERSION:-}"
  if [[ "$current_sha" =~ ^[0-9a-f]{40}$ && "$current_sha" != "$sha" && "$version" == "$current_version" ]]; then
    compare_url="https://api.github.com/repos/$repo/compare/$current_sha...$sha?omp_scan=$scan_nonce"
    if fetch_metadata "$compare_url" "$work/compare.json"; then
      compare_status="$(/usr/bin/osascript -l JavaScript -e 'function run(a){ObjC.import("Foundation");return JSON.parse(ObjC.unwrap($.NSString.stringWithContentsOfFileEncodingError(a[0],4,null))).status;}' "$work/compare.json" 2>/dev/null || true)"
      if [[ "$compare_status" == ahead ]]; then printf 'OMP_FORWARD_SHA\t%s\n' "$sha"; fi
    fi
  fi
  if [[ "$channel" == nightly ]]; then
    case "$prefix" in
      nightly-lab-) source_branch=experiment/open-media-player-lab ;;
      nightly-self-optimize-) source_branch=experiment/open-media-player-self-optimize ;;
      nightly-main-) source_branch=main ;;
      *) source_branch="" ;;
    esac
    if [[ -n "$source_branch" ]] && /usr/bin/curl -fsSL --connect-timeout 8 --max-time 15 -H 'Cache-Control: no-cache' "https://api.github.com/repos/$repo/commits/$source_branch" -o "$work/head.json"; then
      head_sha="$(/usr/bin/osascript -l JavaScript -e 'function run(a){ObjC.import("Foundation");return JSON.parse(ObjC.unwrap($.NSString.stringWithContentsOfFileEncodingError(a[0],4,null))).sha;}' "$work/head.json" 2>/dev/null || true)"
      if [[ "$head_sha" =~ ^[0-9a-f]{40}$ ]]; then printf 'OMP_SOURCE_HEAD\t%s\n' "$head_sha"; fi
    fi
  fi
  exit 0
fi
[[ "$requested" == latest || "$requested" == "$sha" ]] || { echo "Release changed; scan again before installing." >&2; exit 1; }
# Explicit path wins. Otherwise prefer the one running eligible app, then home.
plist(){ /usr/libexec/PlistBuddy -c "Print $2" "$1/Contents/Info.plist"; }
valid_install(){
  [[ -d "$1" && ! -L "$1" ]] && [[ "$(plist "$1" CFBundleIdentifier 2>/dev/null || true)" == "$id" ]]
}
home_app="$HOME/Applications/Open Media Player.app"
system_app="/Applications/Open Media Player.app"
if [[ $# -lt 4 ]]; then
  running="$(/usr/bin/osascript -l JavaScript -e 'ObjC.import("AppKit"); function run(a){var apps=$.NSRunningApplication.runningApplicationsWithBundleIdentifier(a[0]);var p=[];for(var i=0;i<Number(apps.count);i++){var x=apps.objectAtIndex(i);if(!x.terminated&&x.bundleURL)p.push(ObjC.unwrap(x.bundleURL.path));}return p.length===1?p[0]:"";}' "$id" 2>/dev/null || true)"
  if [[ "$running" == "$home_app" || "$running" == "$system_app" ]] && valid_install "$running" && [[ -w "$(dirname "$running")" ]]; then dest="$running"
  elif valid_install "$home_app"; then dest="$home_app"
  elif valid_install "$system_app" && [[ -w /Applications ]]; then dest="$system_app"
  else dest="$home_app"; fi
  if valid_install "$home_app" && valid_install "$system_app"; then echo "Two OMP installations found; updating $dest only."; fi
fi
case "$dest" in "$home_app"|"$system_app") ;; *) echo "Unsupported application location." >&2; exit 1;; esac
existing=0
if [[ -e "$dest" || -L "$dest" ]]; then
  valid_install "$dest" || { echo "Unexpected app or symbolic link at $dest; refusing replacement." >&2; exit 1; }
  existing=1
fi
parent="$(dirname "$dest")"
mkdir -p "$parent"
[[ -w "$parent" ]] || { echo "Application directory is not writable: $parent" >&2; exit 1; }
lockdir="$HOME/Library/Caches/org.openprojects.mediaplayer.preview"; mkdir -p "$lockdir"
exec 9>>"$lockdir/update.flock"
/usr/bin/perl -e 'exit(flock(STDIN, 6) ? 0 : 75)' <&9 || { echo "Another OMP updater is running." >&2; exit 1; }
requirement=""; identity=""; old_identity=""
strict="${OMP_REQUIRE_SAME_IDENTITY:-0}"
if [[ "${OMP_ALLOW_IDENTITY_MIGRATION:-1}" == 0 ]]; then strict=1; fi
available_identity(){
  [[ "$1" =~ ^[A-Fa-f0-9]{40}$ ]] &&
  /usr/bin/security find-identity -v -p codesigning 2>/dev/null | awk -v id="$1" 'toupper($2)==toupper(id){found=1} END{exit !found}'
}
if [[ "$existing" == 1 ]]; then
  if /usr/bin/codesign --verify --deep --strict "$dest" >/dev/null 2>&1; then
    if [[ "$(plist "$dest" OMPSourceSHA 2>/dev/null || true)" == "$sha" ]]; then
      echo "Already installed: $channel $version ($sha)."
      /usr/bin/open "$dest"
      exit 0
    fi
    requirement_output="$(/usr/bin/codesign -d -r- "$dest" 2>&1)" || requirement_output=""
    requirement="$(printf '%s\n' "$requirement_output" | sed -nE 's/^[[:space:]]*(#[[:space:]]*)?designated[[:space:]]*=>[[:space:]]*//p')"
    if [[ -z "$requirement" || "$(printf '%s\n' "$requirement" | awk 'END{print NR}')" != 1 ]] ||
       ! /usr/bin/codesign --verify --strict -R="$requirement" "$dest" >/dev/null 2>&1; then requirement=""; fi
    /usr/bin/codesign -d --extract-certificates="$work/previous-cert-" "$dest" >/dev/null 2>&1 || true
    if [[ -s "$work/previous-cert-0" ]]; then
      old_identity="$(/usr/bin/shasum -a 1 "$work/previous-cert-0" | awk '{print toupper($1)}')"
      if available_identity "$old_identity"; then identity="$old_identity"; fi
    fi
  else
    echo "Installed OMP signature is invalid; repairing from verified DMG." >&2
  fi
  if [[ "$strict" == 1 && -z "$requirement" ]]; then
    echo "Cannot verify previous signing requirement; strict mode stopped before downloading." >&2
    exit 1
  fi
fi
if [[ -z "$identity" && "$strict" != 1 ]]; then
  candidate="${OMP_SIGN_IDENTITY:-}"
  if [[ -z "$candidate" ]]; then candidate="$(/usr/bin/security find-identity -v -p codesigning 2>/dev/null | awk '/"Open Media Player Local"$/ {print $2}' || true)"; fi
  if available_identity "$candidate"; then identity="$candidate"; fi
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
# Keep an untouched verified DMG copy if re-signing is unavailable.
preserved=0
if [[ -n "$requirement" ]] && /usr/bin/codesign --verify --strict -R="$requirement" "$staged" >/dev/null 2>&1; then
  preserved=1
elif [[ -n "$identity" ]]; then
  signed="$stage/resigned.app"
  if /usr/bin/ditto "$staged" "$signed" &&
     /usr/bin/codesign --force --deep --sign "$identity" "$signed/Contents/Frameworks/VLCKit.framework" &&
     /usr/bin/codesign --force --sign "$identity" "$signed" &&
     /usr/bin/codesign --verify --deep --strict "$signed"; then
    if [[ -n "$requirement" ]] && /usr/bin/codesign --verify --strict -R="$requirement" "$signed" >/dev/null 2>&1; then preserved=1; fi
    if [[ "$preserved" == 1 || "$strict" != 1 ]]; then staged="$signed"; fi
  else
    echo "Local re-sign unavailable; retaining original verified DMG signature." >&2
  fi
fi
if [[ "$existing" == 1 && "$preserved" != 1 ]]; then
  if [[ "$strict" == 1 ]]; then echo "Previous signing requirement cannot be preserved. Existing app retained." >&2; exit 1; fi
  echo "WARNING: signing identity may change; macOS may require permissions again. No TCC reset." >&2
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
      if(path===target || path===argv[2] || path===argv[3])found.push(app);
      else throw Error('OMP is running from an unexpected location: '+path);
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
  /usr/bin/osascript -l JavaScript "$work/quit.js" "$id" "$dest" "$home_app" "$system_app"
  reopen=1
fi
if [[ "$existing" == 1 ]]; then mv "$dest" "$backup"; fi
mv "$staged" "$dest"
replaced=1
/usr/bin/codesign --verify --deep --strict "$dest"
/usr/bin/open -n "$dest"
committed=1
echo "Installed $channel $version ($sha) from verified DMG at $dest. No source build."
