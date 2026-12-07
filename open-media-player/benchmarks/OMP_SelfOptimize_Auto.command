#!/bin/bash
# OMP one-click launcher V12
# OMP_ONECLICK_WORKER_PROTOCOL=1
# Fixed supervisor; the active launcher, controller and runner are fetched per SHA.
set -u
umask 077
[ "$(uname -s)" = Darwin ] || { echo 'Launcher dành cho macOS.' >&2; exit 1; }
REPO='https://github.com/trisanghy/open-media-player.git'
REF='refs/heads/experiment/open-media-player-self-optimize'
ROOT='open-media-player/benchmarks'
STATE_DIR="$HOME/Library/Application Support/Open Media Player/BenchmarkSelfOptimize"
head_sha(){
  local s
  s=$(/usr/bin/perl -e 'alarm shift; exec @ARGV or die "exec: $!"' 8 /usr/bin/git ls-remote --exit-code "$REPO" "$REF" | /usr/bin/awk -v ref="$REF" '$2==ref{print $1}') || return 1
  [[ "$s" =~ ^[0-9a-f]{40}$ ]] || return 1
  printf '%s\n' "$s"
}
fetch_script(){
  local sha="$1" path="$2" dest="$3" marker="$4"
  [[ "$sha" =~ ^[0-9a-f]{40}$ ]] || return 1
  /usr/bin/curl --proto '=https' --proto-redir '=https' -fsSL --connect-timeout 8 --max-time 30 "https://raw.githubusercontent.com/trisanghy/open-media-player/$sha/$ROOT/$path" -o "$dest.tmp.$$" || { rm -f "$dest.tmp.$$"; return 1; }
  if ! /bin/bash -n "$dest.tmp.$$" || ! /usr/bin/grep -Fxq "$marker" "$dest.tmp.$$" || ! /usr/bin/grep -Fq "$REF" "$dest.tmp.$$"; then
    rm -f "$dest.tmp.$$"; echo "Không xác minh được $path tại $sha" >&2; return 1
  fi
  mv -f "$dest.tmp.$$" "$dest"
}
# The worker is the actual, freshly downloaded .command. No recursion.
if [ "${OMP_ONECLICK_WORKER:-0}" = 1 ]; then
  SHA="${OMP_ONECLICK_GENERATION_SHA:-}"
  WORK="${OMP_ONECLICK_SESSION:-}"
  [[ "$SHA" =~ ^[0-9a-f]{40}$ ]] && [ -d "$WORK" ] && [ -O "$WORK" ] || exit 1
  NOW=$(head_sha) || exit 45
  [ "$NOW" = "$SHA" ] || exit 46
  AUTO="$WORK/oneclick-auto-$SHA.sh"
  fetch_script "$SHA" auto.sh "$AUTO" '# OMP_ONECLICK_CONTROLLER_PROTOCOL=1' || exit 45
  NOW=$(head_sha) || exit 45
  [ "$NOW" = "$SHA" ] || exit 46
  printf '%s Active launcher SHA: %s (V12 worker protocol 1)\n' "$(date +%FT%T)" "$SHA" >> "$STATE_DIR/launcher-events.log"
  export OMP_GIT_LAUNCH_LOCKED=1 OMP_CHROME_SINGLE_TAB=1
  exec /bin/bash "$AUTO" "$@"
fi
mkdir -p "$STATE_DIR" || exit 1
# Acquire once. During V10 migration the existing parent already owns this lock.
ADOPT=0
if [ "${OMP_ONECLICK_ADOPT_EXISTING:-0}" = 1 ]; then
  WORK="${OMP_SUPERVISOR_DIR:-}"
  case "$WORK" in /tmp/OMP-AutoGit-*) ;; *) echo 'Không xác minh được phiên V10.' >&2; exit 130;; esac
  [ -d "$WORK" ] && [ -O "$WORK" ] || exit 130
  ADOPT=1
elif [ "${OMP_ONECLICK_LOCKED:-0}" != 1 ]; then
  export OMP_ONECLICK_LOCKED=1
  exec /usr/bin/perl -MFcntl=:flock -e '
    my $path=shift;open my $lock,">>",$path or die "Cannot open lock: $!\n";
    flock($lock,LOCK_EX|LOCK_NB) or die "OMP auto test already running; do not start a second copy.\n";
    my $s=system {"/bin/bash"} "/bin/bash", @ARGV;
    exit($s==-1?1:($s&127?128+($s&127):$s>>8));
  ' "$STATE_DIR/auto-git.lock" "$0" "$@"
else
  WORK=$(mktemp -d /tmp/OMP-OneClick-XXXXXX) || exit 1
fi
unset OMP_ONECLICK_ADOPT_EXISTING OMP_GIT_LAUNCH_LOCKED
export OMP_ONECLICK_SESSION="$WORK"
export OMP_ONECLICK_SUPERVISOR=1
cleanup(){ [ "$ADOPT" = 1 ] || rm -rf "$WORK"; }
trap cleanup EXIT
trap 'exit 130' INT TERM
if [ "$#" -eq 0 ]; then set -- --loop --reuse-first; fi
CONTINUOUS=0
[ "${1:-}" != --loop ] || CONTINUOUS=1
LAST_SHA=""
FIRST=1
# Keep compact rows during supervisor download/retry, including Codex detail.
launcher_stage(){
  local stage="$1" target="$2" ver app rnd header
  ver=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$HOME/Applications/Open Media Player.app/Contents/Info.plist" 2>/dev/null) || ver="?"
  app=$(/usr/libexec/PlistBuddy -c 'Print :OMPSourceSHA' "$HOME/Applications/Open Media Player.app/Contents/Info.plist" 2>/dev/null) || app="?"
  [[ "$ver" =~ ^[0-9]+(\.[0-9]+){1,3}$ ]] || ver="?"
  [[ "$app" =~ ^[0-9a-f]{40}$ ]] || app="?"
  [[ "$target" =~ ^[0-9a-f]{40}$ ]] || target="?"
  rnd=1
  if [ -s "$WORK/round-count" ]; then rnd=$(cat "$WORK/round-count"); fi
  [[ "$rnd" =~ ^[0-9]{1,8}$ ]] || rnd=1
  header="Open Media Player v$ver | App ${app:0:8}"
  [ "$app" = "$target" ] || header="$header | HEAD ${target:0:8}"
  printf '%s %s %s\n' "$(date +%FT%T)" "$stage" "$target" >> "$STATE_DIR/launcher-events.log"
  if [ "${OMP_VERBOSE:-0}" = 1 ]; then printf '%s\n' "$header" "Vòng lặp: $rnd" "$stage | 0%"; return; fi
  if [ "${OMP_CODEX_MODE:-0}" = 1 ]; then
    { printf '\033[H\033[2K%s\033[2;1H\033[2K%s\033[3;1H\033[2K%s\033[4;1H\033[2K%s\033[5;1H' "$header" "Vòng lặp: $rnd" "Đang xử lý | 0%" "$stage | 00:00" > /dev/tty; } 2>/dev/null || true
  else
    { printf '\033[H\033[2K%s\033[2;1H\033[2K%s\033[3;1H\033[2K%s\033[4;1H' "$header" "Vòng lặp: $rnd" "$stage | 0%" > /dev/tty; } 2>/dev/null || true
  fi
}
while :; do
  SHA=$(head_sha 2>>"$STATE_DIR/launcher-events.log") || { launcher_stage 'Mất kết nối - tự thử lại' "$LAST_SHA"; sleep 2; continue; }
  LAUNCHER="$WORK/oneclick-launcher-$SHA.command"
  launcher_stage "Đang tải launcher" "$SHA"
  if ! fetch_script "$SHA" OMP_SelfOptimize_Auto.command "$LAUNCHER" '# OMP_ONECLICK_WORKER_PROTOCOL=1' >>"$STATE_DIR/launcher-events.log" 2>&1; then launcher_stage "Lỗi tải launcher - tự thử lại" "$SHA"; sleep 2; continue; fi
  NOW=$(head_sha) || { sleep 2; continue; }
  [ "$NOW" = "$SHA" ] || continue
  launcher_stage "Đang nạp controller và runner" "$SHA"
  if [ "$FIRST" = 0 ] && [ "$CONTINUOUS" = 1 ]; then set -- --loop --reuse-first; fi
  OMP_ONECLICK_WORKER=1 OMP_ONECLICK_GENERATION_SHA="$SHA" /bin/bash "$LAUNCHER" "$@"
  RC=$?
  rm -f "$LAUNCHER" "$WORK/oneclick-auto-$SHA.sh"
  LAST_SHA="$SHA"; FIRST=0
  case "$RC" in
    130|143) exit 130;;
    44|46) launcher_stage "Đang chuyển sang vòng mới" "$SHA"; continue;;
  esac
  [ "$CONTINUOUS" = 1 ] || exit "$RC"
  launcher_stage "Gặp lỗi - tự thử lại" "$SHA"
  # Keep listening during retries; do not blindly sleep for a full minute.
  deadline=$((SECONDS+10))
  while [ "$SECONDS" -lt "$deadline" ]; do
    NOW=$(head_sha) || NOW=""
    [ -z "$NOW" ] || [ "$NOW" = "$LAST_SHA" ] || break
    sleep 2
  done
done
