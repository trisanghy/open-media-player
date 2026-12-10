#!/bin/bash
# OMP_ONECLICK_CONTROLLER_PROTOCOL=1
# Compatibility for older local launchers; all implementation lives in unified command.
REF=refs/heads/experiment/open-media-player-self-optimize
SHA="${OMP_ONECLICK_GENERATION_SHA:-${OMP_RUNNER_SHA:-}}"
if ! [[ "$SHA" =~ ^[0-9a-f]{40}$ ]]; then
  SHA=$(git ls-remote https://github.com/trisanghy/open-media-player.git "$REF" | awk -v ref="$REF" '$2==ref{print $1}')
fi
[[ "$SHA" =~ ^[0-9a-f]{40}$ ]] || exit 45
tmp=$(mktemp /tmp/OMP-unified-XXXXXX) || exit 45
trap 'rm -f "$tmp"' EXIT
curl --proto '=https' --proto-redir '=https' -fsSL --connect-timeout 8 --max-time 60 "https://raw.githubusercontent.com/trisanghy/open-media-player/$SHA/open-media-player/benchmarks/OMP_SelfOptimize_Auto.command" -o "$tmp" || exit 45
grep -Fxq '# OMP_UNIFIED_PROTOCOL=1' "$tmp" && /bin/bash -n "$tmp" && /bin/bash "$tmp" --verify-unified || exit 45
# Old controller already owns the lock; the runner's existing adoption path handles it.
if [ "${OMP_ONECLICK_WORKER:-0}" = 1 ]; then
  OMP_ONECLICK_GENERATION_SHA="$SHA" /bin/bash "$tmp" "$@"
else
  OMP_ONECLICK_WORKER=0 OMP_ONECLICK_ADOPT_EXISTING=1 /bin/bash "$tmp" "$@"
fi
