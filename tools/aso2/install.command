#!/bin/bash
# One-command ASO2 install/update; verified download branch, published releases or the pinned CI artifact, never OMP/ASO.
set -euo pipefail
umask 077
export PATH="/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin"
fail(){ printf 'ASO2: %s\n' "$*" >&2; exit 1; }
progress(){
    printf '[Tổng %3d%%] %s\n' "$1" "$2"
}

[[ "$(uname -s)" == Darwin ]] || fail 'Chỉ hỗ trợ macOS.'
[[ "$(sw_vers -productVersion | cut -d. -f1)" -ge 13 ]] || fail 'Cần macOS 13 trở lên.'
arch="$(uname -m)"
if [[ "$(sysctl -n hw.optional.arm64 2>/dev/null || true)" == 1 ]]; then arch=arm64; fi
[[ "$arch" == arm64 || "$arch" == x86_64 ]] || fail 'Kiến trúc không hỗ trợ.'
repo=trisanghy/open-media-player
id=com.trisanghy.aso2
userapp="$HOME/Applications/ASO2.app"
systemapp="/Applications/ASO2.app"
target="$userapp"
if [[ -e "$systemapp" || -L "$systemapp" ]]; then
    [[ ! -e "$userapp" && ! -L "$userapp" ]] || fail 'Có hai bản ASO2 tại Applications. Giữ một bản trước khi cập nhật.'
    target="$systemapp"
fi
parent="$(dirname "$target")"
mkdir -p "$parent"
[[ -w "$parent" ]] || fail "Không có quyền ghi vào $parent."
mkdir -p "$HOME/Library/Caches"
lock="$HOME/Library/Caches/com.trisanghy.aso2-install.lock"
mkdir "$lock" 2>/dev/null || fail 'Đang có trình cài ASO2 khác chạy. Nếu đã tắt, xóa thư mục khóa trong Library/Caches.'
work=""
stage=""
backup=""
mountpoint=""
mounted=0
old_stopped=0
committed=0
cleanup(){
    rc=$?
    trap - EXIT
    if [[ "$committed" == 0 && -n "$backup" && -d "$backup" ]]; then
        if [[ -d "$target" ]]; then mv "$target" "$stage/failed.app" || true; fi
        if [[ ! -e "$target" ]]; then mv "$backup" "$target" || true; fi
    fi
    if [[ "$committed" == 0 && "$old_stopped" == 1 && -d "$target" ]]; then open "$target" || true; fi
    if [[ "$mounted" == 1 ]]; then hdiutil detach "$mountpoint" -quiet || true; fi
    if [[ -n "$stage" && -d "$stage" && ( -z "$backup" || ! -d "$backup" ) ]]; then rm -rf "$stage"; fi
    if [[ -n "$work" && -d "$work" ]]; then rm -rf "$work"; fi
    rmdir "$lock" 2>/dev/null || true
    exit "$rc"
}
trap cleanup EXIT
trap 'exit 130' INT TERM HUP
work="$(mktemp -d "$parent/.aso2-download.XXXXXXXX")"
curl_get(){ /usr/bin/curl --proto '=https' --proto-redir '=https' -fsSL --retry 3 --connect-timeout 15 --max-time 600 "$1" -o "$2"; }
curl_download(){
    # Native curl meter: real percentage, received bytes, speed and remaining time.
    /usr/bin/curl --proto '=https' --proto-redir '=https' --fail --show-error --location --retry 3 --connect-timeout 15 --max-time 600 "$1" -o "$2"
}

plist(){ /usr/libexec/PlistBuddy -c "Print $2" "$1/Contents/Info.plist" 2>/dev/null; }
checkapp(){
    [[ -d "$1" && ! -L "$1" && "$(plist "$1" CFBundleIdentifier)" == "$id" ]] &&
        /usr/bin/codesign --verify --deep --strict "$1"
}
if [[ -e "$target" || -L "$target" ]]; then
    [[ ! -L "$target" && "$(plist "$target" CFBundleIdentifier)" == "$id" ]] || fail 'Đường dẫn đích không phải ASO2; không ghi đè.'
fi
# Retain the exact existing signing identity when its private key is available.
# Only use an explicit identity or the certificate of a known installed app.
# Never import trust, create certificates, or modify macOS privacy settings.
identity=""
previous_requirement=""
existing_adhoc=0
certificate_fingerprint(){
    local app="$1" tmp="$work/cert-$(uuidgen)"
    mkdir "$tmp"
    /usr/bin/codesign -d --extract-certificates="$tmp/cert-" "$app" >/dev/null 2>&1 || true
    if [[ ! -s "$tmp/cert-0" ]]; then
        (cd "$tmp" && /usr/bin/codesign -d --extract-certificates "$app") >/dev/null 2>&1 || true
        [[ -s "$tmp/cert0" ]] && mv "$tmp/cert0" "$tmp/cert-0"
    fi
    [[ -s "$tmp/cert-0" ]] || return 1
    /usr/bin/shasum -a 1 "$tmp/cert-0" | awk '{print toupper($1)}'
}
identity_available(){
    [[ "$1" =~ ^[A-F0-9]{40}$ ]] &&
        /usr/bin/security find-identity -v -p codesigning 2>/dev/null | awk -v wanted="$1" '$2==wanted{found=1} END{exit !found}'
}
requested="$(printf '%s' "${ASO2_SIGN_IDENTITY:-}" | tr '[:lower:]' '[:upper:]')"
if [[ -n "$requested" ]]; then
    identity_available "$requested" || fail 'Chứng chỉ ASO2_SIGN_IDENTITY không khả dụng trong Keychain.'
fi
if [[ -d "$target" ]]; then
    if checkapp "$target"; then
        identity="$(certificate_fingerprint "$target" || true)"
        if [[ -n "$identity" ]]; then
            identity_available "$identity" || fail 'Không tìm thấy khóa ký của ASO2 đang cài. Giữ nguyên ứng dụng và quyền hiện tại.'
            [[ -z "$requested" || "$requested" == "$identity" ]] || fail 'Không tự đổi chứng chỉ của ASO2 đang cài.'
            previous_requirement="$(/usr/bin/codesign -d -r- "$target" 2>&1 | sed -n 's/^designated => //p')"
            [[ -n "$previous_requirement" ]] || fail 'Không đọc được định danh chữ ký cũ.'
        elif /usr/bin/codesign -dv "$target" 2>&1 | grep -q 'Signature=adhoc'; then
            existing_adhoc=1
        else
            fail 'Không xác định được chữ ký ASO2 đang cài; giữ nguyên ứng dụng.'
        fi
    else
        fail 'Chữ ký ASO2 đang cài không hợp lệ; không tự thay thế.'
    fi
fi
if [[ -z "$identity" && -n "$requested" ]]; then identity="$requested"; fi
if [[ -z "$identity" ]]; then
    # ASO uses this same local Keychain certificate on the user's own Mac.
    # Verify the source app before reading its public certificate.
    for refapp in "$HOME/Applications/All Self Web.app" "/Applications/All Self Web.app" "$HOME/Applications/Open Media Player.app" "/Applications/Open Media Player.app"; do
        [[ -d "$refapp" && ! -L "$refapp" ]] || continue
        /usr/bin/codesign --verify --strict "$refapp" >/dev/null 2>&1 || continue
        candidate="$(certificate_fingerprint "$refapp" || true)"
        if identity_available "$candidate"; then identity="$candidate"; break; fi
    done
fi
if [[ -n "$identity" ]]; then
    echo 'Chữ ký: sử dụng chứng chỉ ổn định có sẵn trong Keychain.'
    if [[ "$existing_adhoc" == 1 ]]; then echo 'Chuyển từ ad-hoc: macOS có thể cần cấp quyền lại một lần.'; fi
else
    echo 'CẢNH BÁO: Không có chứng chỉ ký ổn định khả dụng. Dùng chữ ký CI ad-hoc; macOS có thể hỏi lại quyền khi cập nhật.'
fi
echo 'ASO2 installer r10 — % tải thực tế + % tổng theo các bước hoàn thành'
progress 0 'Đang kiểm tra bản mới nhất...'
version=""
source=release
download_base=""
download_sha=""
# Resolve current remote commit rather than a possibly cached branch URL.
if command -v git >/dev/null 2>&1; then
    download_sha="$(git ls-remote "https://github.com/$repo.git" refs/heads/tools/aso2-downloads 2>/dev/null | awk '$2=="refs/heads/tools/aso2-downloads" {print $1}')" || download_sha=""
fi
if [[ ! "$download_sha" =~ ^[0-9a-f]{40}$ ]] && curl_get "https://api.github.com/repos/$repo/git/ref/heads/tools/aso2-downloads?ts=$(date +%s)" "$work/download-ref.json"; then
    download_sha="$(/usr/bin/osascript -l JavaScript - "$work/download-ref.json" <<'JXA'
ObjC.import('Foundation')
function run(argv) {
    var raw=$.NSString.stringWithContentsOfFileEncodingError(argv[0],$.NSUTF8StringEncoding,null)
    var ref=JSON.parse(ObjC.unwrap(raw))
    return ref.ref==='refs/heads/tools/aso2-downloads' && ref.object.type==='commit' ? ref.object.sha : ''
}
JXA
)" || download_sha=""
fi
if [[ "$download_sha" =~ ^[0-9a-f]{40}$ ]]; then
    download_base="https://raw.githubusercontent.com/$repo/$download_sha/downloads"
    if curl_get "$download_base/version-$arch.txt" "$work/version.txt" 2>/dev/null || curl_get "$download_base/version.txt" "$work/version.txt" 2>/dev/null; then
        version="$(cat "$work/version.txt")"
        if [[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then source=download; else version=""; fi
    fi
fi
if [[ "$source" != download ]]; then
for page in $(seq 1 10); do
    curl_get "https://api.github.com/repos/$repo/releases?per_page=100&page=$page" "$work/releases.json" || break
    version="$(/usr/bin/osascript -l JavaScript - "$work/releases.json" <<'JXA'
ObjC.import('Foundation')
function run(argv) {
    var raw = $.NSString.stringWithContentsOfFileEncodingError(argv[0], $.NSUTF8StringEncoding, null)
    var releases = JSON.parse(ObjC.unwrap(raw))
    if (!Array.isArray(releases)) throw Error('Invalid release list')
    var valid = releases.filter(function(r) {
        return !r.draft && !r.prerelease && /^aso2-v[0-9]+\.[0-9]+\.[0-9]+$/.test(r.tag_name) &&
          ['arm64','x86_64'].every(function(a) {return r.assets.some(function(x){return x.name === 'ASO2-'+r.tag_name.slice(6)+'-'+a+'.dmg'})}) &&
          r.assets.some(function(x){return x.name==='SHA256SUMS'})
    })
    valid.sort(function(a,b){
        var x=a.tag_name.slice(6).split('.').map(Number), y=b.tag_name.slice(6).split('.').map(Number)
        return y[0]-x[0] || y[1]-x[1] || y[2]-x[2]
    })
    return valid.length ? valid[0].tag_name.slice(6) : ''
}
JXA
)"
    [[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] && break
done
fi
if [[ ! "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    version=1.0.1
    source=artifact
    echo 'Release chưa công bố; dùng đúng bản CI 1.0.1 đã vượt kiểm thử.'
fi
if [[ -d "$target" ]]; then
    installed="$(plist "$target" CFBundleShortVersionString || true)"
    if [[ "$installed" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
        IFS=. read -r a b c <<<"$installed"
        IFS=. read -r x y z <<<"$version"
        if (( 10#$a > 10#$x || (10#$a == 10#$x && 10#$b > 10#$y) || (10#$a == 10#$x && 10#$b == 10#$y && 10#$c >= 10#$z) )); then
            if [[ "$installed" != "$version" || "$existing_adhoc" != 1 || -z "$identity" ]]; then
                if checkapp "$target"; then open "$target"; progress 100 "ASO2 $installed đã là bản mới nhất và đã gửi lệnh mở."; echo ASO2_UPDATE_OUTCOME=current; exit 0; fi
                [[ "$installed" == "$version" ]] || fail 'Bản đang cài mới hơn bản phát hành nhưng chữ ký không hợp lệ; không hạ cấp.'
            fi
        fi
    fi
fi
name="ASO2-$version-$arch.dmg"
base="https://github.com/$repo/releases/download/aso2-v$version"
progress 10 "Đã chọn ASO2 $version ($arch). Đang tải DMG — xem cột % Received bên dưới:"

if [[ "$source" == download ]]; then
    curl_get "$download_base/SHA256SUMS" "$work/SHA256SUMS"
    curl_download "$download_base/$name" "$work/$name"
elif [[ "$source" == release ]]; then
    curl_get "$base/SHA256SUMS" "$work/SHA256SUMS"
    curl_download "$base/$name" "$work/$name"
else
    if [[ "$arch" == arm64 ]]; then
        artifact=16840926551
        zipsha=68da57783d17be06b0f57187ff224bf4c421c214fa5103fbd0f5585fb63b14d0
    else
        artifact=16841250947
        zipsha=f8ef44e2706ffdee175805821376b47c32a5fe0c3a4f28480fde2fffde03e18f
    fi
    if command -v gh >/dev/null && gh auth status --hostname github.com >/dev/null 2>&1; then
        echo 'Đang tải artifact CI (tiến trình theo dung lượng đã nhận)...'
        gh api "repos/$repo/actions/artifacts/$artifact/zip" > "$work/artifact.zip" &
        download_pid=$!
        while kill -0 "$download_pid" 2>/dev/null; do
            bytes="$(wc -c < "$work/artifact.zip" | tr -d ' ')"
            printf '\rĐã tải %s MiB...' "$((bytes / 1048576))" >&2
            sleep 1
        done
        printf '\n' >&2
        wait "$download_pid"
    else
        # A release may have appeared during discovery. Try the public exact tag.
        if curl_get "$base/SHA256SUMS" "$work/SHA256SUMS" && curl_download "$base/$name" "$work/$name"; then
            source=release
        else
            fail 'Release công khai chưa có; GitHub yêu cầu đăng nhập để tải artifact CI. Không tải từ nguồn không xác minh.'
        fi
    fi
    if [[ "$source" == artifact ]]; then
        [[ "$(shasum -a 256 "$work/artifact.zip" | awk '{print $1}')" == "$zipsha" ]] || fail 'Checksum artifact CI không khớp.'
        unzip -p "$work/artifact.zip" SHA256SUMS > "$work/SHA256SUMS"
        unzip -p "$work/artifact.zip" "$name" > "$work/$name"
    fi
fi
progress 65 'Tải hoàn tất. Đang kiểm tra SHA-256...'
expected="$(awk -v n="$name" '$2==n {print $1}' "$work/SHA256SUMS")"
[[ "$expected" =~ ^[a-fA-F0-9]{64}$ ]] || fail 'Thiếu checksum hợp lệ.'
actual="$(shasum -a 256 "$work/$name" | awk '{print $1}')"
[[ "$actual" == "$expected" ]] || fail 'Checksum không khớp; giữ nguyên app cũ.'
progress 70 'SHA-256 hợp lệ. Đang mở DMG...'
mountpoint="$work/mount"; mkdir "$mountpoint"
hdiutil attach "$work/$name" -nobrowse -readonly -mountpoint "$mountpoint" -quiet
mounted=1
stage="$(mktemp -d "$parent/.aso2-stage.XXXXXXXX")"
progress 75 'Đã mở DMG. Đang sao chép ứng dụng...'
ditto "$mountpoint/ASO2.app" "$stage/ASO2.app"
progress 85 'Đã sao chép. Đang xác minh chữ ký ứng dụng...'
checkapp "$stage/ASO2.app" || fail 'Chữ ký hoặc định danh không hợp lệ.'
[[ "$(plist "$stage/ASO2.app" CFBundleShortVersionString)" == "$version" ]] || fail 'Phiên bản DMG không khớp.'
file "$stage/ASO2.app/Contents/MacOS/ASO2" | grep -q "$arch" || fail 'DMG không đúng kiến trúc.'
if [[ -n "$identity" ]]; then
    progress 87 'Đang ký ứng dụng bằng chứng chỉ ổn định của máy Mac...'
    /usr/bin/codesign --force --deep --sign "$identity" "$stage/ASO2.app" || fail 'Không ký được bằng chứng chỉ đã chọn; giữ nguyên bản cũ.'
    checkapp "$stage/ASO2.app" || fail 'Chữ ký sau khi ký lại không hợp lệ.'
    [[ "$(certificate_fingerprint "$stage/ASO2.app" || true)" == "$identity" ]] || fail 'Chứng chỉ mới không đúng định danh đã chọn.'
    if [[ -n "$previous_requirement" ]]; then
        /usr/bin/codesign --verify --strict -R="$previous_requirement" "$stage/ASO2.app" || fail 'Bản mới không thỏa định danh chữ ký cũ; không thay thế.'
        echo 'Định danh chữ ký cũ đã được xác minh.'
    fi
fi
progress 90 'Ứng dụng hợp lệ. Đang cài đặt hoặc thay thế ASO2...'
if [[ -d "$target" ]]; then
    # Match the installed executable path exactly, not an app registration or a name.
    running_pids(){
        /bin/ps -axww -o pid= -o comm= | /usr/bin/awk -v exe="$target/Contents/MacOS/ASO2" '
            { pid=$1; sub(/^[[:space:]]*[0-9]+[[:space:]]+/, ""); if ($0==exe) print pid }
        '
    }
    pids="$(running_pids)"
    if [[ -n "$pids" ]]; then
        echo '    Đang yêu cầu ASO2 cũ thoát...'
        # Request a normal AppKit quit for only the matching process IDs.
        /usr/bin/osascript -l JavaScript - $pids <<'JXA'
ObjC.import('AppKit')
function run(argv) {
    argv.forEach(function(pid) {
        var app=$.NSRunningApplication.runningApplicationWithProcessIdentifier(Number(pid))
        if (app && ObjC.unwrap(app.bundleIdentifier)==='com.trisanghy.aso2') app.terminate
    })
}
JXA
        for ((i=0;i<180;i++)); do
            [[ -z "$(running_pids)" ]] && break
            sleep 0.25
        done
        [[ -z "$(running_pids)" ]] || fail 'Tiến trình ASO2 cũ vẫn chạy; không ghi đè.'
        old_stopped=1
        echo '    ASO2 cũ đã thoát.'
    else
        echo '    ASO2 cũ không chạy; bỏ qua bước thoát.'
    fi
    backup="$stage/old.app"
    mv "$target" "$backup"
else
    echo '    Cài lần đầu; không cần thoát ứng dụng cũ.'
fi
mv "$stage/ASO2.app" "$target"
progress 95 'Đã cài ứng dụng. Đang mở ASO2 mới...'
if ! open "$target"; then
    if [[ -z "$backup" ]]; then mv "$target" "$stage/failed.app"; fi
    fail 'Không mở được bản mới; khôi phục bản cũ nếu có.'
fi
committed=1
if [[ -n "$backup" && -d "$backup" ]]; then rm -rf "$backup"; fi
progress 100 "Đã cài ASO2 $version và gửi lệnh mở. Cấu hình được giữ nguyên."
echo "Vị trí: $target"
echo ASO2_UPDATE_OUTCOME=installed
