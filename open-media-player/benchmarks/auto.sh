#!/bin/bash
# OMP persistent Git bootstrap v12.1 — one-click generation handoff, compact identity, progress and Codex detail, full disk log.
# OMP_ONECLICK_CONTROLLER_PROTOCOL=1
set -u
umask 077
REPO='https://github.com/trisanghy/open-media-player.git'
REF='refs/heads/experiment/open-media-player-self-optimize'
RUNNER_PATH='open-media-player/benchmarks/self-optimize-runner.sh'
STATE_DIR="$HOME/Library/Application Support/Open Media Player/BenchmarkSelfOptimize"
if [ "$(uname -s)" != Darwin ]; then echo 'Launcher dành cho macOS.' >&2; exit 1; fi
# Preserve the exact installed leaf certificate. codesign takes its optional
# certificate prefix with an equals sign, not a separate positional argument.
mkdir -p "$STATE_DIR" || exit 1
SIGN_LOG="$STATE_DIR/launcher-signing.log"
resolve_installed_identity(){
  local app="$HOME/Applications/Open Media Player.app" cert_dir fingerprint
  [ -d "$app" ] && [ ! -L "$app" ] || { echo 'Installed app missing or unexpected path' >> "$SIGN_LOG"; return 1; }
  (
    umask 077
    cert_dir=$(mktemp -d) || exit 1
    trap 'rm -rf "$cert_dir"' EXIT
    # Record diagnostic output privately; never dump identities into Terminal.
    printf '\n%s certificate extraction\n' "$(date +%FT%T)" >> "$SIGN_LOG"
    /usr/bin/codesign -d --extract-certificates="$cert_dir/cert" "$app" >> "$SIGN_LOG" 2>&1 || true
    if [ ! -s "$cert_dir/cert0" ]; then
      # Compatible alternative: default cert0 in an isolated directory.
      (cd "$cert_dir" && /usr/bin/codesign -d --extract-certificates "$app") >> "$SIGN_LOG" 2>&1 || true
    fi
    [ -s "$cert_dir/cert0" ] || { echo 'No leaf certificate extracted' >> "$SIGN_LOG"; exit 1; }
    fingerprint=$(/usr/bin/shasum -a 1 "$cert_dir/cert0" | /usr/bin/awk '{print toupper($1)}')
    [[ "$fingerprint" =~ ^[A-F0-9]{40}$ ]] || exit 1
    printf '%s\n' "$fingerprint"
  )
}
if [ -z "${OMP_SIGN_IDENTITY:-}" ]; then
  OMP_SIGN_IDENTITY=$(resolve_installed_identity) || { echo 'SIGNING_CERTIFICATE_UNAVAILABLE: không đọc được chứng chỉ app; không thay đổi chữ ký.' >&2; exit 1; }
fi
export OMP_SIGN_IDENTITY
# Both launch modes use the same verified single-tab cleanup in the runner.
export OMP_CHROME_SINGLE_TAB=1

case "${1:-}" in
  ''|--check|--once|--status|--installed-only|--force-build|--resend|--resend-latest|--loop) ;;
  *) echo 'Dùng: --check | --once | --loop [--reuse-first|--force-build] | --status | --installed-only | --resend-latest | --resend FILE' >&2; exit 2;;
esac
mkdir -p "$STATE_DIR/console" || exit 1
if [ "${OMP_GIT_LAUNCH_LOCKED:-0}" != 1 ]; then
  export OMP_GIT_LAUNCH_LOCKED=1
  exec /usr/bin/perl -MFcntl=:flock -e '
    my $path=shift @ARGV;
    open my $lock, ">>", $path or die "Cannot open benchmark lock: $!\n";
    flock($lock, LOCK_EX|LOCK_NB) or die "Another Git Auto Test is running. Stop it before starting a new one.\n";
    my $status=system { "/bin/bash" } "/bin/bash", @ARGV;
    exit($status == -1 ? 1 : ($status & 127 ? 128+($status & 127) : $status >> 8));
  ' "$STATE_DIR/auto-git.lock" "$0" "$@"
fi
unset OMP_GIT_LAUNCH_LOCKED
CONSOLE="$STATE_DIR/console/$(date +%Y%m%d-%H%M%S)-$$.log"
# Installed metadata is distinct from the runner/target HEAD.
APP_PLIST="$HOME/Applications/Open Media Player.app/Contents/Info.plist"
DISPLAY_VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP_PLIST" 2>/dev/null) || DISPLAY_VERSION=-
DISPLAY_APP_SHA=$(/usr/libexec/PlistBuddy -c 'Print :OMPSourceSHA' "$APP_PLIST" 2>/dev/null) || DISPLAY_APP_SHA=-
DISPLAY_HEAD="${OMP_ONECLICK_GENERATION_SHA:--}"
DISPLAY_ROUND=1
if [ -n "${OMP_ONECLICK_SESSION:-}" ] && [ -s "$OMP_ONECLICK_SESSION/round-count" ]; then DISPLAY_ROUND=$(cat "$OMP_ONECLICK_SESSION/round-count"); fi
# Keep all diagnostics in the log, never expose raw cache/build output by default.
# Percentages refer to overall stage milestones, not elapsed-time estimates.
if [ "${OMP_VERBOSE:-0}" != 1 ]; then
  exec > >(/usr/bin/perl -e '
    use strict; use warnings; use utf8;
    use IO::Select; use Time::HiRes qw(clock_gettime CLOCK_MONOTONIC);
    my ($path,$version,$appsha,$headsha,$round)=@ARGV;
    my $codex=($ENV{OMP_CODEX_MODE}//"0") eq "1";
    my $since=clock_gettime(CLOCK_MONOTONIC);
    $version="?" unless $version=~/^\d+(?:\.\d+){1,3}$/;
    $appsha="?" unless $appsha=~/^[0-9a-f]{40}$/;
    $headsha="?" unless $headsha=~/^[0-9a-f]{40}$/;
    $round=1 unless $round=~/^\d{1,8}$/ && $round>0;
    my $reload=0;
    open my $log, ">>:raw", $path or die "Cannot write console log: $!\n";
    select((select($log), $|=1)[0]);
    binmode STDIN, ":raw";
    my $screen;
    # Use the controlling terminal, even if the parent stdout is redirected.
    # Without a terminal, keep a full disk log; never dump raw output.
    if (open($screen, ">", "/dev/tty") || (-t STDOUT && open($screen, ">&", \*STDOUT))) {
      binmode $screen, ":encoding(UTF-8)";
      select((select($screen), $|=1)[0]);
    } else { undef $screen; }
    my ($buf,$last,$pct,$stage)=("","",0,"Đang tìm commit hoặc runner");
    my $draw=sub {
      return unless $screen;
      my $header="Open Media Player v$version | App ".substr($appsha,0,8);
      $header.=" | HEAD ".substr($headsha,0,8) if $headsha ne $appsha;
      my $elapsed=int(clock_gettime(CLOCK_MONOTONIC)-$since);
      my $status=$stage=~/^Đang chờ/?"Đang chờ":$stage=~/^Gặp lỗi|^Báo cáo chờ/?"Chờ thử lại":$stage eq "Đã dừng"?"Đã dừng":"Đang xử lý";
      my @lines=($header,"Vòng lặp: $round",$codex?"$status | $pct%":"$stage | $pct%");
      push @lines,sprintf("%s | %02d:%02d",$stage,int($elapsed/60),$elapsed%60) if $codex;
      my $width=$ENV{COLUMNS}//80;
      $width=80 unless $width=~/^\d+$/ && $width>1;
      @lines=map{substr($_,0,$width-1)}@lines;
      my $display=join("\n",@lines);
      return if $display eq $last;
      my $first=($last eq ""); $last=$display;
      print $screen "\e[2J" if $first;
      for my $i(0..$#lines){printf $screen "\e[%d;1H\e[2K%s",$i+1,$lines[$i];}
    };
    my $show=sub {
      my ($p,$m)=@_;
      $p=0 if $p<0; $p=100 if $p>100;
      $since=clock_gettime(CLOCK_MONOTONIC) if $p!=$pct || $m ne $stage;
      ($pct,$stage)=($p,$m); $draw->();
    };
    my $handle=sub {
      my ($l)=@_;
      if($l=~/^OMP_IDENTITY\s+(\d+(?:\.\d+){1,3}|-)\s+([0-9a-f]{40}|-)\s+([0-9a-f]{40}|-)\s*$/){
        ($version,$appsha,$headsha)=map{$_ eq "-"?"?":$_}($1,$2,$3);$draw->();return;
      }
      if($l=~/^OMP_TARGET_SHA\s+([0-9a-f]{40})\s*$/){$headsha=$1;$draw->();return;}
      if($l=~/^OMP_RELOAD\s*$/){$reload=1;$show->(0,"Đang nạp launcher mới");return;}
      if($l=~/^OMP_ROUND\s+(\d+)\s*$/){
        my $n=$1; if($n>0 && $n!=$round){$round=$n; $show->(0,"Đang bắt đầu vòng mới");} return;
      }
      if($l=~/^OMP_PROGRESS\s+(\d+)\s+(.+)$/){
        my ($p,$m)=($1,$2);
        if($m=~/cho commit|theo doi HEAD/){$show->(100,"Đang chờ commit hoặc runner mới");return;}
        if($m=~/tim commit/){$show->(0,"Đang tìm commit hoặc runner") unless $pct==100;return;}
        if($m=~/chuyen commit hoac runner/){$show->(0,"Đang chuyển sang vòng mới");return;}
        if($m=~/dung vong cu/){$show->(0,"Đang dừng vòng cũ an toàn");return;}
        if($m=~/thu lai UI/){$show->($p,"Đang thử lại UI");return;}
        if($m=~/tai runner/){$show->($p,"Đang tải runner");return;}
        if($m=~/kiem tra chu ky/){$show->($p,"Đang kiểm tra bản cài");return;}
        if($m=~/kiem tra ket qua/){$show->($p,"Đang kiểm tra kết quả");return;}
        if($m=~/mo chat OMP/){$show->($p,"Đang mở chat OMP");return;}
        if($m=~/kiem tra runner/){$show->($p,"Đang kiểm tra runner");return;}
        if($m=~/cai dat/){$show->($p,"Đang cài đặt");return;}
        if($m=~/test Full UI|do Full UI/){$show->($p,"Đang test Full UI");return;}
        if($m=~/kiem tra he thong/){$show->($p,"Đang kiểm tra hệ thống và media");return;}
        if($m=~/test UI baseline/){$show->($p,"Đang test UI baseline");return;}
        if($m=~/dung phat/){$show->($p,"Đang dừng phát và ẩn OMP");return;}
        if($m=~/Codex dang phan tich/){$show->($p,"Codex chuẩn bị mã nguồn");return;}
        if($m=~/gui/){$show->($p,"Đang gửi báo cáo ChatGPT");return;}
        if($m=~/trang thai/){$show->($p,"Đang kiểm tra trạng thái");return;}
        $show->($p,"Đang xử lý");return;
      }
      if($l=~/^OMP_CODEX_STAGE clone$/){$show->(93,"Codex tải mã nguồn");return;}
      if($l=~/^OMP_CODEX_STAGE analyze$/){$show->(93,"Codex phân tích UI và tạo patch");return;}
      if($l=~/^OMP_CODEX_STAGE validate$/){$show->(93,"Codex kiểm tra patch");return;}
      if($l=~/^OMP_CODEX_STAGE fallback$/){$show->(93,"Codex lỗi - chuyển sang ChatGPT");return;}
      if($l=~/Build:\s*(\d+)%/){$show->(10+int($1*0.30),"Đang cài đặt");return;}
      if($l=~/HEAD moi|HEAD changed|HEAD vua doi|HEAD da thay doi/){$show->(0,"Đang tìm commit hoặc runner");return;}
      if($l=~/Dang tai bai test GitHub/){$show->(5,"Đang tải runner");return;}
      if($l=~/Da xac minh cu phap runner/){$show->(8,"Đang kiểm tra runner");return;}
      if($l=~/Dang cho commit (?:moi|hoac runner moi)/){$show->(100,"Đang chờ commit hoặc runner mới");return;}
      if($l=~/Checking delivery|Report submitted/){$show->(95,"Đang gửi báo cáo");return;}
      if($l=~/SIGNING_CERTIFICATE_UNAVAILABLE|Runner loi|Runner ket thuc|Khong lay duoc HEAD|Khong tai duoc runner|RUNNER_EXIT_ERROR|BUILD FAILED/){$show->($pct,"Gặp lỗi - tự thử lại");return;}
      if($l=~/QUOTA_OR_RATE_LIMIT|DRAFT_EXISTS|NO_EDITOR|EDITOR_DISABLED/){$show->($pct,"Báo cáo chờ gửi");return;}
      # Raw cache, signatures, IPC, build and benchmark output are log-only.
    };
    $draw->();
    my $select=IO::Select->new(\*STDIN);
    while(1){
      if(!$select->can_read(1)){ $draw->() if $codex; next; }
      my $n=sysread(STDIN,my $chunk,4096);
      last unless defined($n) && $n>0;
      print $log $chunk; $buf.=$chunk;
      while($buf=~s/^(.*?)[\r\n]//s){$handle->($1);}
    }
    $handle->($buf) if length($buf);
    $show->($pct,"Đã dừng") unless $reload;
    printf $screen "\e[%d;1H\e[0m",$codex?5:4 if $screen;
  ' "$CONSOLE" "$DISPLAY_VERSION" "$DISPLAY_APP_SHA" "$DISPLAY_HEAD" "$DISPLAY_ROUND") 2>&1
else
  exec > >(/usr/bin/tee -a "$CONSOLE") 2>&1
fi
bounded(){ local seconds="$1"; shift; /usr/bin/perl -e 'alarm shift; exec @ARGV or die "exec: $!"' "$seconds" "$@"; }
head_sha(){
  local sha
  sha=$(bounded 20 /usr/bin/git ls-remote --exit-code "$REPO" "$REF" | /usr/bin/awk -v ref="$REF" '$2==ref{print $1}') || return 1
  [[ "$sha" =~ ^[0-9a-f]{40}$ ]] || return 1
  printf '%s\n' "$sha"
}
GENERATION="${OMP_ONECLICK_GENERATION_SHA:-}"
OWN_WORK=1
if [ -n "$GENERATION" ]; then
  [[ "$GENERATION" =~ ^[0-9a-f]{40}$ ]] || exit 1
  WORK="${OMP_ONECLICK_SESSION:-}"
  [ -d "$WORK" ] && [ -O "$WORK" ] || exit 1
  OWN_WORK=0
else
  WORK=$(mktemp -d /tmp/OMP-AutoGit-XXXXXX) || exit 1
fi
trap 'if [ "$OWN_WORK" = 1 ]; then rm -rf "$WORK"; fi' EXIT
trap 'exit 130' INT TERM
export OMP_SUPERVISOR_DIR="$WORK"
export OMP_BOOTSTRAP_ERROR_LOG="$STATE_DIR/launcher-errors.log"
record_boot_error(){
  printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S %z')" "$*" >> "$OMP_BOOTSTRAP_ERROR_LOG" 2>/dev/null || true
  if [ -s "$OMP_BOOTSTRAP_ERROR_LOG" ]; then
    tail -100 "$OMP_BOOTSTRAP_ERROR_LOG" > "$WORK/launcher-errors.tmp" && mv "$WORK/launcher-errors.tmp" "$OMP_BOOTSTRAP_ERROR_LOG" || true
  fi
}
RUNNER="$WORK/runner.sh"
CONTINUOUS=0
case "${1:-}" in ''|--loop) CONTINUOUS=1;; esac
FIRST=1
FAILURES=0
fetch_runner(){
  local now attempt
  for attempt in 1 2 3; do
    echo 'OMP_PROGRESS 0 Dang tim commit hoac runner moi'
    SHA=$(head_sha) || { record_boot_error 'HEAD_LOOKUP_FAILED'; return 1; }
    if [ -n "$GENERATION" ] && [ "$SHA" != "$GENERATION" ]; then return 46; fi
    echo "OMP_TARGET_SHA $SHA"
    echo "Dang tai bai test GitHub: $SHA"
    rm -f "$RUNNER.tmp"
    if ! /usr/bin/curl --proto '=https' --proto-redir '=https' -fsSL --retry 2 --connect-timeout 10 --max-time 60 "https://raw.githubusercontent.com/trisanghy/open-media-player/$SHA/$RUNNER_PATH" -o "$RUNNER.tmp"; then
      record_boot_error "RUNNER_DOWNLOAD_FAILED sha=$SHA"; return 1
    fi
    if ! /usr/bin/grep -Fxq '# OMP_REMOTE_RUNNER_PROTOCOL=1' "$RUNNER.tmp" || ! /bin/bash -n "$RUNNER.tmp"; then
      record_boot_error "RUNNER_VALIDATION_FAILED sha=$SHA"; return 1
    fi
    now=$(head_sha) || { record_boot_error 'HEAD_RECHECK_FAILED'; return 1; }
    if [ "$now" = "$SHA" ]; then
      mv "$RUNNER.tmp" "$RUNNER" || return 1
      export OMP_RUNNER_SHA="$SHA"
      echo "Da xac minh cu phap runner; commit: $SHA"
      return 0
    fi
    if [ -n "$GENERATION" ]; then return 46; fi
    echo 'HEAD vua doi, tai lai runner...'
  done
  return 1
}
while :; do
  if fetch_runner; then
    if [ "${1:-}" = --check ]; then echo 'OMP_PROGRESS 100 Da kiem tra runner'; exit 0; fi
    if [ "$CONTINUOUS" = 1 ]; then
      if [ "$FIRST" = 1 ] && [ "${2:-}" = --force-build ]; then
        /bin/bash "$RUNNER" --loop --force-build
      else
        /bin/bash "$RUNNER" --loop --reuse-first
      fi
    else
      case "${1:-}" in
        --status) echo 'OMP_PROGRESS 0 Dang kiem tra trang thai';;
        --resend|--resend-latest) echo 'OMP_PROGRESS 95 Dang gui bao cao';;
        *) echo 'OMP_ROUND 1';;
      esac
      /bin/bash "$RUNNER" "$@"
    fi
    RC=$?; FIRST=0
  else
    RC=$?
  fi
  if [ -n "$GENERATION" ] && { [ "$RC" = 44 ] || [ "$RC" = 46 ]; }; then echo OMP_RELOAD; exit 46; fi
  [ "$CONTINUOUS" = 1 ] || exit "$RC"
  case "$RC" in
    130|143) exit 130;;
    46|44) FAILURES=0; echo 'HEAD moi; tai lai controller ngay.'; continue;;
    0) FAILURES=0;;
    *) record_boot_error "CONTROLLER_EXIT rc=$RC";;
  esac
  FAILURES=$((FAILURES+1)); DELAY=$((FAILURES*10)); [ "$DELAY" -le 60 ] || DELAY=60
  echo "Runner ket thuc (ma $RC). Quet HEAD va tai lai sau ${DELAY}s."
  deadline=$((SECONDS+DELAY))
  while [ "$SECONDS" -lt "$deadline" ]; do
    next=$(head_sha 2>/dev/null) || next=""
    if [ -n "$next" ] && [ "$next" != "${SHA:-}" ]; then
      echo "HEAD moi trong backoff: $next"
      if [ -n "$GENERATION" ]; then echo OMP_RELOAD; exit 46; fi
      break
    fi
    /bin/sleep 2
  done
done
