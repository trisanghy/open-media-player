#!/bin/bash
set -euo pipefail
umask 077
[[ "$(uname -s)" == Darwin && "$(uname -m)" == arm64 ]] || { echo "Cần Mac Apple Silicon"; exit 1; }
export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
ROOT="$HOME/Library/Application Support/OMP Local AI Studio"
REPO="$ROOT/source"
BRANCH=experiment/omp-local-agent
REMOTE=https://github.com/trisanghy/open-media-player.git
mkdir -p "$ROOT" "$HOME/Applications"
if ! xcode-select -p >/dev/null 2>&1; then xcode-select --install || true; echo "Xác nhận cài CLT rồi chạy lại."; exit 1; fi
python3 -c 'import fcntl, urllib.request'
if [[ ! -d "$REPO/.git" ]]; then git clone --single-branch --branch "$BRANCH" --filter=blob:none "$REMOTE" "$REPO"; fi
[[ "$(git -C "$REPO" remote get-url origin)" == "$REMOTE" && "$(git -C "$REPO" branch --show-current)" == "$BRANCH" ]]
git -C "$REPO" pull --ff-only origin "$BRANCH"
if ! command -v gh >/dev/null && command -v brew >/dev/null; then brew install gh; fi
if command -v gh >/dev/null; then
  if ! gh auth status --hostname github.com; then gh auth login --hostname github.com --git-protocol https --web; fi
  gh auth setup-git --hostname github.com
  if ! git -C "$REPO" config user.name >/dev/null; then git -C "$REPO" config user.name "$(gh api user --jq .login)"; fi
  if ! git -C "$REPO" config user.email >/dev/null; then git -C "$REPO" config user.email "$(gh api user --jq '(.id|tostring)+"+"+.login+"@users.noreply.github.com"')"; fi
else
  echo "Dùng thông tin xác thực Git hiện có; nếu chưa có, cần đăng nhập GitHub CLI."
fi
git -C "$REPO" config user.name >/dev/null || { echo "Cần cấu hình git user.name"; exit 1; }
git -C "$REPO" config user.email >/dev/null || { echo "Cần cấu hình git user.email"; exit 1; }
if ! curl -fsS --max-time 3 http://127.0.0.1:11434/api/tags >/dev/null; then
  OLLAMA=""
  for p in "$HOME/Applications/Ollama.app/Contents/Resources/ollama" /Applications/Ollama.app/Contents/Resources/ollama /opt/homebrew/bin/ollama /usr/local/bin/ollama; do
    if [[ -x "$p" ]]; then OLLAMA="$p"; break; fi
  done
  if [[ -z "$OLLAMA" ]]; then
    WORK="$(mktemp -d)"
    cleanup(){ hdiutil detach "$WORK/mount" >/dev/null 2>&1 || true; rm -rf "$WORK"; }
    trap cleanup EXIT
    curl -fL --retry 3 https://ollama.com/download/Ollama.dmg -o "$WORK/Ollama.dmg"
    mkdir "$WORK/mount"
    hdiutil attach "$WORK/Ollama.dmg" -readonly -nobrowse -mountpoint "$WORK/mount"
    codesign --verify --deep --strict "$WORK/mount/Ollama.app"
    spctl --assess --type execute "$WORK/mount/Ollama.app"
    [[ ! -e "$HOME/Applications/Ollama.app" ]]
    ditto "$WORK/mount/Ollama.app" "$HOME/Applications/Ollama.app"
    OLLAMA="$HOME/Applications/Ollama.app/Contents/Resources/ollama"
  fi
  [[ -x "$OLLAMA" ]]
  nohup env OLLAMA_HOST=127.0.0.1:11434 OLLAMA_MAX_LOADED_MODELS=1 OLLAMA_NUM_PARALLEL=1 OLLAMA_KEEP_ALIVE=0 "$OLLAMA" serve >"$ROOT/ollama.log" 2>&1 </dev/null &
  for i in {1..60}; do curl -fsS --max-time 2 http://127.0.0.1:11434/api/tags >/dev/null && break; sleep 1; done
fi
curl -fsS --max-time 5 http://127.0.0.1:11434/api/tags >/dev/null
echo "Tải Qwen3 4B (nếu chưa có)..."
curl -fsS --max-time 7200 -H 'Content-Type: application/json' -d '{"model":"qwen3:4b","stream":false}' http://127.0.0.1:11434/api/pull | python3 -c 'import json,sys; assert json.load(sys.stdin)["status"]=="success"'
APP="$HOME/Applications/OMP Local AI Studio.app"
STAGEDIR="$(mktemp -d "$HOME/Applications/.omp-studio.XXXXXX")"
STAGE="$STAGEDIR/OMP Local AI Studio.app"
mkdir -p "$STAGE/Contents/MacOS" "$STAGE/Contents/Resources"
SRC="$REPO/local-ai-studio"
python3 -m py_compile "$SRC/worker.py"
xcrun swiftc -swift-version 5 -parse-as-library -O "$SRC/Studio.swift" -o "$STAGE/Contents/MacOS/Studio"
cp "$SRC/worker.py" "$STAGE/Contents/Resources/worker.py"
cat > "$STAGE/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>CFBundleExecutable</key><string>Studio</string><key>CFBundleIdentifier</key><string>org.openprojects.omp.localstudio</string><key>CFBundleName</key><string>OMP Local AI Studio</string><key>CFBundlePackageType</key><string>APPL</string><key>CFBundleShortVersionString</key><string>0.1.1</string><key>CFBundleVersion</key><string>2</string><key>NSHighResolutionCapable</key><true/></dict></plist>
PLIST
codesign --force --sign - "$STAGE"
codesign --verify --strict "$STAGE"
if [[ -e "$APP" ]]; then echo "App đã có; đóng và đổi tên app cũ trước khi cập nhật."; exit 1; fi
mv "$STAGE" "$APP"
rmdir "$STAGEDIR"
open "$APP"
echo "Đã cài Studio. Không cần mở ChatGPT trên Mac."
