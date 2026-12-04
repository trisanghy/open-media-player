#!/bin/bash
set -euo pipefail
printf '%s\n' 'Open Media Player Lab — latest source build'
p="$(mktemp "${TMPDIR:-/tmp}/omp-lab-launch.XXXXXXXX")"
trap 'rm -f "$p"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
if /usr/bin/curl -fsSL --retry 3 -H 'Cache-Control: no-cache' "https://raw.githubusercontent.com/trisanghy/open-media-player/experiment/open-media-player-lab/open-media-player/build-latest-mac.sh?ts=$(date +%s)" -o "$p"; then
    /bin/bash "$p" try latest
else
    echo "Cannot download the Lab launcher; no old demo fallback." >&2
    exit 1
fi
