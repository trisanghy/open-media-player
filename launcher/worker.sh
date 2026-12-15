#!/bin/bash
set -euo pipefail
umask 077
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
repo=trisanghy/open-media-player
resolve(){ /usr/bin/git ls-remote --exit-code "https://github.com/$repo.git" "refs/heads/$1" | awk -v r="refs/heads/$1" '$2==r{print $1}'; }
fetch(){ /usr/bin/curl --proto '=https' --proto-redir '=https' -fsSL --retry 2 --connect-timeout 15 --max-time 120 "$1" -o "$2"; }
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
version(){
  local sha
  sha=$(resolve "$1")
  [[ "$sha" =~ ^[0-9a-f]{40}$ ]]
  fetch "https://raw.githubusercontent.com/$repo/$sha/$2/version.txt" "$tmp/version"
  cat "$tmp/version"
}
case "$1" in
  check)
    a=$(version tools/aso2-downloads downloads)
    l=$(version tools/aso2-launcher-downloads launcher-downloads)
    printf 'ASO2_AVAILABLE=%s\nLAUNCHER_AVAILABLE=%s\n' "$a" "$l"
    ;;
  app|launcher)
    if [[ "$1" == app ]];then branch=tools/aso2;path=tools/aso2/install.command
    else branch=tools/aso2-launcher;path=launcher/install.command;fi
    sha=$(resolve "$branch")
    [[ "$sha" =~ ^[0-9a-f]{40}$ ]]
    fetch "https://raw.githubusercontent.com/$repo/$sha/$path" "$tmp/install"
    /bin/bash -n "$tmp/install"
    /bin/bash "$tmp/install"
    ;;
  *) exit 2;;
esac
