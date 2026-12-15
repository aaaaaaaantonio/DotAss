#!/bin/bash
# HAST bootstrap. Keep this source in sync with config/hast.conf.
set -euo pipefail
[[ $EUID == 0 ]] || { echo "Запусти установщик через sudo." >&2; exit 1; }
repo=aaaaaaaantonio/HAST
branch=main
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
mkdir "$tmp/src"
revision=${2:-}
if [[ -z "$revision" ]]; then
    revision=$(curl -fsS --proto '=https' --connect-timeout 10 --max-time 30 \
        -H 'Accept: application/vnd.github.sha' "https://api.github.com/repos/$repo/commits/$branch")
fi
[[ "$revision" =~ ^[a-f0-9]{40}$ ]] || { echo "Не удалось определить SHA HAST." >&2; exit 1; }
echo "HAST: $repo ($revision)"
curl -fsSL --proto '=https' --connect-timeout 15 --max-time 180 \
    "https://github.com/$repo/archive/$revision.tar.gz" -o "$tmp/source.tar.gz"
tar -tzf "$tmp/source.tar.gz" | awk -v prefix="HAST-$revision/" '
    index($0, prefix) != 1 || /(^|\/)\.\.(\/|$)/ { exit 1 }
    END { if (!NR) exit 1 }
' || { echo "Архив не соответствует коммиту HAST." >&2; exit 1; }
tar -xzf "$tmp/source.tar.gz" --no-same-owner --strip-components=1 -C "$tmp/src"
# A stale archive from the original fork must never launch its old installer.
[[ -f "$tmp/src/modules/core/deploy.sh" ]] || { echo "Архив HAST неполный." >&2; exit 1; }
bash "$tmp/src/modules/core/deploy.sh" "${1:-}"
if [[ ${HAST_NO_AUTOSTART:-${DOTASS_NO_AUTOSTART:-${RESHALA_NO_AUTOSTART:-0}}} != 1 ]]; then
    rm -rf -- "$tmp"
    trap - EXIT
    exec /usr/local/bin/hast
fi
