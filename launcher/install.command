#!/bin/bash
set -euo pipefail
umask 077
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
repo=trisanghy/open-media-player
id=com.trisanghy.aso2.launcher
name="ASO2 Launcher.app"
target="$HOME/Applications/$name"
if [[ -e "/Applications/$name" ]];then
  [[ ! -e "$target" ]] || { echo 'Hai bản launcher; giữ một bản trước.' >&2;exit 1; }
  target="/Applications/$name"
fi
parent=$(dirname "$target")
mkdir -p "$parent" "$HOME/Library/Caches"
lock="$HOME/Library/Caches/com.trisanghy.aso2.launcher-install.lock"
mkdir "$lock" || { echo 'Trình cài Launcher đang chạy.' >&2;exit 1; }
work="";stage="";mount="";mounted=0;backup="";done_install=0;stopped=0
progress(){ printf '[Tổng %3d%%] %s\n' "$1" "$2"; }
fail(){ echo "Launcher: $*" >&2;exit 1; }
cleanup(){
  rc=$?;trap - EXIT
  if [[ "$done_install" == 0 && -n "$backup" && -d "$backup" ]];then
    [[ ! -e "$target" ]] || mv "$target" "$stage/failed.app" || true
    [[ -e "$target" ]] || mv "$backup" "$target" || true
  fi
  if [[ "$done_install" == 0 && "$stopped" == 1 && -d "$target" ]];then open "$target" || true;fi
  if [[ "$mounted" == 1 ]];then hdiutil detach "$mount" -quiet || true;fi
  [[ -z "$work" ]] || rm -rf "$work"
  if [[ -n "$stage" && ( -z "$backup" || ! -d "$backup" ) ]];then rm -rf "$stage";fi
  rmdir "$lock" 2>/dev/null || true
  exit "$rc"
}
trap cleanup EXIT
trap 'exit 130' INT TERM HUP
[[ "$(uname -s)" == Darwin ]] || fail 'Chỉ hỗ trợ macOS.'
[[ "$(sw_vers -productVersion | cut -d. -f1)" -ge 13 ]] || fail 'Cần macOS 13.'
[[ -w "$parent" ]] || fail 'Không có quyền ghi thư mục ứng dụng.'
plist(){ /usr/libexec/PlistBuddy -c "Print $2" "$1/Contents/Info.plist" 2>/dev/null; }
checkapp(){ [[ -d "$1" && ! -L "$1" && "$(plist "$1" CFBundleIdentifier)" == "$id" ]] && codesign --verify --deep --strict "$1"; }
if [[ -e "$target" || -L "$target" ]];then
  [[ ! -L "$target" && "$(plist "$target" CFBundleIdentifier)" == "$id" ]] || fail 'Không ghi đè ứng dụng khác.'
fi
work=$(mktemp -d)
fetch(){ curl --proto '=https' --proto-redir '=https' -fsSL --retry 2 --connect-timeout 15 --max-time 180 "$1" -o "$2"; }
progress 0 'Kiểm tra Launcher mới nhất…'
sha=$(git ls-remote --exit-code "https://github.com/$repo.git" refs/heads/tools/aso2-launcher-downloads | awk '$2=="refs/heads/tools/aso2-launcher-downloads"{print $1}')
[[ "$sha" =~ ^[0-9a-f]{40}$ ]] || fail 'Không xác minh được nhánh tải.'
base="https://raw.githubusercontent.com/$repo/$sha/launcher-downloads"
fetch "$base/version.txt" "$work/version"
version=$(cat "$work/version")
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail 'Phiên bản không hợp lệ.'
if checkapp "$target";then
  old=$(plist "$target" CFBundleShortVersionString)
  if [[ "$old" == "$version" ]];then open "$target";progress 100 'Launcher đã mới nhất.';exit 0;fi
  if [[ "$old" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]];then
    IFS=. read -r a b c <<<"$old";IFS=. read -r x y z <<<"$version"
    if ((10#$a>10#$x || (10#$a==10#$x && 10#$b>10#$y) || (10#$a==10#$x && 10#$b==10#$y && 10#$c>10#$z)));then fail 'Không hạ cấp Launcher.';fi
  fi
fi
dmg="ASO2-Launcher-$version-universal.dmg"
progress 10 'Đang tải Launcher…'
fetch "$base/SHA256SUMS" "$work/SHA256SUMS"
curl --proto '=https' --proto-redir '=https' -fSL --retry 2 --connect-timeout 15 --max-time 180 "$base/$dmg" -o "$work/$dmg"
expected=$(awk -v n="$dmg" '$2==n{print $1}' "$work/SHA256SUMS")
[[ "$expected" =~ ^[a-f0-9]{64}$ ]] || fail 'Thiếu checksum.'
[[ "$(shasum -a 256 "$work/$dmg" | awk '{print $1}')" == "$expected" ]] || fail 'Checksum không khớp.'
progress 65 'Đã tải và xác minh. Đang mở DMG…'
mount="$work/mount";mkdir "$mount";hdiutil attach "$work/$dmg" -nobrowse -readonly -mountpoint "$mount" -quiet;mounted=1
stage=$(mktemp -d "$parent/.aso2-launcher.XXXXXXXX")
ditto "$mount/$name" "$stage/$name"
checkapp "$stage/$name" || fail 'Chữ ký Launcher không hợp lệ.'
[[ "$(plist "$stage/$name" CFBundleShortVersionString)" == "$version" ]] || fail 'Sai phiên bản.'
progress 85 'Đã kiểm tra ứng dụng. Đang thay Launcher…'
if [[ -d "$target" ]];then
  pids(){ ps -axww -o pid= -o comm= | awk -v exe="$target/Contents/MacOS/ASO2Launcher" '{pid=$1;sub(/^[[:space:]]*[0-9]+[[:space:]]+/,"");if($0==exe)print pid}'; }
  for pid in $(pids);do kill -TERM "$pid";done
  for ((i=0;i<80;i++));do [[ -z "$(pids)" ]] && break;sleep .25;done
  [[ -z "$(pids)" ]] || fail 'Launcher cũ chưa thoát.'
  stopped=1
  backup="$stage/old.app";mv "$target" "$backup"
fi
mv "$stage/$name" "$target"
progress 95 'Đang mở Launcher mới…'
if ! open "$target";then [[ -n "$backup" ]] || mv "$target" "$stage/failed.app";fail 'Không mở được Launcher.';fi
done_install=1
[[ -z "$backup" ]] || rm -rf "$backup"
progress 100 "Launcher $version đã cài. ASO2 không bị thay đổi."
