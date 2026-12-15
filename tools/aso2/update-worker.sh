#!/bin/bash
# Owner-requested ASO2 update handoff; existing installer verifies before shutdown.
set -euo pipefail
umask 077
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
root="$1"; owner="$2"
[[ "$owner" =~ ^[0-9]{1,20}$ ]] || exit 2
lock="$root/update-worker.lock"
mkdir "$lock" || exit 1
work=""; result=0
finish(){
    rc=$?
    trap - EXIT
    if [[ "$rc" == 0 && "$result" == 1 ]];then message='Đã chạy cập nhật ASO2 thành công hoặc đang ở bản mới nhất. Xem /status để kiểm tra quyền ghi màn hình.'
    else message='Cập nhật ASO2 chưa thành công. Xem nhật ký update-worker.log trên Mac.';fi
    tmp=$(mktemp "$root/.update-result.XXXXXX")
    printf '{"owner":%s,"message":"%s"}\n' "$owner" "$message" > "$tmp"
    mv "$tmp" "$root/update-result.json"
    [[ -z "$work" ]] || rm -rf "$work"
    rmdir "$lock" || true
    exit "$rc"
}
trap finish EXIT
trap 'exit 130' INT TERM HUP
work=$(mktemp -d)
repo=trisanghy/open-media-player
ref=refs/heads/tools/aso2
sha=$(git ls-remote --exit-code "https://github.com/$repo.git" "$ref" | awk -v ref="$ref" '$2==ref{print $1}')
[[ "$sha" =~ ^[0-9a-f]{40}$ ]]
curl --proto '=https' --proto-redir '=https' -fsSL --retry 2 --connect-timeout 15 --max-time 120 "https://raw.githubusercontent.com/$repo/$sha/tools/aso2/install.command" -o "$work/install.command"
bash -n "$work/install.command"
bash "$work/install.command"
result=1
