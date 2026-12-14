#!/bin/bash
# DotAss bootstrap. Keep this source in sync with config/reshala.conf.
set -euo pipefail
[[ $EUID == 0 ]] || { echo "Запусти установщик через sudo." >&2; exit 1; }
repo=aaaaaaaantonio/DotAss
branch=main
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
mkdir "$tmp/src"
echo "DotAss: $repo ($branch)"
curl -fsSL --proto '=https' --connect-timeout 15 --max-time 180 \
    "https://github.com/$repo/archive/refs/heads/$branch.tar.gz" -o "$tmp/source.tar.gz"
tar -xzf "$tmp/source.tar.gz" --no-same-owner --strip-components=1 -C "$tmp/src"
# A stale archive from the original fork must never launch its old installer.
[[ -f "$tmp/src/modules/core/deploy.sh" ]] || { echo "Архив DotAss неполный." >&2; exit 1; }
bash "$tmp/src/modules/core/deploy.sh" "${1:-}"
if [[ ${DOTASS_NO_AUTOSTART:-${RESHALA_NO_AUTOSTART:-0}} != 1 ]]; then
    rm -rf -- "$tmp"
    trap - EXIT
    exec /usr/local/bin/dotass
fi
