#!/bin/bash
# Owner-requested ASO2 update handoff; existing installer verifies before shutdown.
set -euo pipefail
umask 077
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
root="$1"; owner="$2"
[[ "$owner" =~ ^[0-9]{1,20}$ ]] || exit 2
lock="$root/update-worker-v2.lock"
mkdir "$lock" || exit 1
printf "%s\n" "$$" > "$lock/pid"
work=""; result=0; phase="kiểm tra bộ cài"; outcome=""
finish(){
    rc=$?
    trap - EXIT
    if [[ "$rc" == 0 && "$result" == 1 ]];then
        if [[ "$outcome" == current ]]; then message='ASO2 đã ở phiên bản mới nhất.'
        else message='Đã cài ASO2 và gửi lệnh mở bản mới. Dùng /status kiểm tra phiên bản.';fi
    else
        # Fixed labels only; never forward raw logs or credentials.
        last="$(grep -a '^\[Tổng' "$root/update-worker.log" 2>/dev/null | tail -1 || true)"
        case "$last" in
            *' 10%'*) phase='tải DMG';;
            *' 65%'*) phase='kiểm tra checksum';;
            *' 70%'*) phase='mở DMG';;
            *' 75%'*|*' 85%'*) phase='xác minh ứng dụng';;
            *' 87%'*) phase='ký bằng chứng chỉ Keychain';;
            *' 90%'*) phase='thoát và thay thế ứng dụng cũ';;
            *' 95%'*) phase='mở ứng dụng mới';;
        esac
        message="Cập nhật chưa thành công ở bước: $phase (mã $rc). Giữ hoặc khôi phục bản cũ nếu có."
    fi
    tmp=$(mktemp "$root/.update-result.XXXXXX")
    printf '{"owner":%s,"message":"%s"}\n' "$owner" "$message" > "$tmp"
    mv "$tmp" "$root/update-result.json"
    [[ -z "$work" ]] || rm -rf "$work"
    rm -f "$lock/pid"
    rmdir "$lock" || true
    exit "$rc"
}
trap finish EXIT
trap 'exit 130' INT TERM HUP
work=$(mktemp -d)
repo=trisanghy/open-media-player
ref=refs/heads/experiment/aso2-swift-native
sha=$(git ls-remote --exit-code "https://github.com/$repo.git" "$ref" | awk -v ref="$ref" '$2==ref{print $1}')
[[ "$sha" =~ ^[0-9a-f]{40}$ ]]
curl --proto '=https' --proto-redir '=https' -fsSL --retry 2 --connect-timeout 15 --max-time 120 "https://raw.githubusercontent.com/$repo/$sha/tools/aso2/install-native.command" -o "$work/install.command"
bash -n "$work/install.command"
phase="chạy trình cài"
bash "$work/install.command"
if grep -aq '^ASO2_UPDATE_OUTCOME=current$' "$root/update-worker.log"; then outcome=current; fi
result=1
