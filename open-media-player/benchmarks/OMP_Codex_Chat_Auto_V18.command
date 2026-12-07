#!/bin/bash
# OMP Codex + ChatGPT: bootstrap latest Git-managed self-optimize launcher.
set -u
umask 077
[ "$(uname -s)" = Darwin ] || { echo 'Chỉ hỗ trợ macOS.' >&2; exit 1; }
export OMP_CODEX_MODE=1
export OMP_CPU_REGRESSION=0
export OMP_FULL_DIAGNOSTICS=0
export OMP_UI_RETEST_ALL=1
export OMP_CHROME_SINGLE_TAB=1
export PATH="/opt/homebrew/bin:/usr/local/bin:$HOME/.local/bin:$PATH"
REPO=https://github.com/trisanghy/open-media-player.git
REF=refs/heads/experiment/open-media-player-self-optimize
WORK=$(mktemp -d /tmp/OMP-CodexLaunch-XXXXXX) || exit 1
trap 'rm -rf "$WORK"' EXIT
trap 'exit 130' INT TERM
head_sha(){
  local sha
  sha=$(/usr/bin/perl -e 'alarm shift; exec @ARGV or die "exec: $!"' 8 /usr/bin/git ls-remote --exit-code "$REPO" "$REF" | /usr/bin/awk -v ref="$REF" '$2==ref{print $1}') || return 1
  [[ "$sha" =~ ^[0-9a-f]{40}$ ]] || return 1
  printf '%s\n' "$sha"
}
if ! command -v codex >/dev/null 2>&1; then
  echo 'Chưa tìm thấy Codex CLI. Runner vẫn gửi benchmark cho ChatGPT; khi cài và đăng nhập Codex, vòng mới sẽ tự dùng Codex.'
fi
while :; do
  SHA=$(head_sha) || { sleep 2; continue; }
  LAUNCHER="$WORK/launcher.command"
  if /usr/bin/curl --proto '=https' --proto-redir '=https' -fsSL --connect-timeout 8 --max-time 45 --retry 2 "https://raw.githubusercontent.com/trisanghy/open-media-player/$SHA/open-media-player/benchmarks/OMP_SelfOptimize_Auto.command" -o "$LAUNCHER" && /bin/bash -n "$LAUNCHER" && grep -Fxq '# OMP_ONECLICK_WORKER_PROTOCOL=1' "$LAUNCHER" && grep -Fq "$REF" "$LAUNCHER" && [ "$(head_sha)" = "$SHA" ]; then
    break
  fi
  sleep 2
done
if [ "${OMP_VERBOSE:-0}" = 1 ]; then printf 'OMP Codex + ChatGPT | HEAD %s | UI-only\n' "$SHA"; fi
if [ "$#" -eq 0 ]; then set -- --loop --reuse-first; fi
# The upstream launcher owns the existing shared benchmark lock and handles all hot reloads.
/bin/bash "$LAUNCHER" "$@"
exit $?
