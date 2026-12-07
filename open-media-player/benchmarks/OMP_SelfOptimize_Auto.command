#!/bin/bash
# OMP one-click launcher V10. All behavior lives in Git-managed auto.sh.
set -u
umask 077
if [ "$(uname -s)" != Darwin ]; then echo 'Launcher dành cho macOS.' >&2; exit 1; fi
REPO='https://github.com/trisanghy/open-media-player.git'
REF='refs/heads/experiment/open-media-player-self-optimize'
PATH_IN_REPO='open-media-player/benchmarks/auto.sh'
WORK=$(mktemp -d /tmp/OMP-SelfOptimize-Bootstrap-XXXXXX) || exit 1
trap 'rm -rf "$WORK"' EXIT
trap 'exit 130' INT TERM
head_sha(){
  local sha
  sha=$(/usr/bin/perl -e 'alarm shift; exec @ARGV or die "exec: $!"' 8 /usr/bin/git ls-remote --exit-code "$REPO" "$REF" | /usr/bin/awk -v ref="$REF" '$2==ref{print $1}') || return 1
  [[ "$sha" =~ ^[0-9a-f]{40}$ ]] || return 1
  printf '%s\n' "$sha"
}
echo 'OMP Self-Optimize | One-click launcher V10'
while :; do
  SHA=$(head_sha) || { echo 'Không lấy được HEAD, tự thử lại.'; sleep 2; continue; }
  echo "Đang tải controller tại ${SHA:0:12}"
  if ! /usr/bin/curl --proto '=https' --proto-redir '=https' -fsSL --connect-timeout 8 --max-time 30 "https://raw.githubusercontent.com/trisanghy/open-media-player/$SHA/$PATH_IN_REPO" -o "$WORK/auto.sh.tmp"; then sleep 2; continue; fi
  if ! /bin/bash -n "$WORK/auto.sh.tmp" || ! grep -Fq "REF='$REF'" "$WORK/auto.sh.tmp" || ! grep -Fq 'OMP persistent Git bootstrap' "$WORK/auto.sh.tmp"; then echo 'Controller không hợp lệ.' >&2; sleep 2; continue; fi
  NOW=$(head_sha) || { sleep 2; continue; }
  [ "$NOW" = "$SHA" ] || continue
  mv "$WORK/auto.sh.tmp" "$WORK/auto.sh" || exit 1
  break
done
if [ "$#" -eq 0 ]; then set -- --loop --reuse-first; fi
/bin/bash "$WORK/auto.sh" "$@"
exit $?
