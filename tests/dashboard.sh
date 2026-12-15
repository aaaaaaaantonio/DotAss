#!/bin/bash
# Benchmark two dashboard + menu renders without live external services.
set -eo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
if [[ -n ${1:-} ]]; then
    git archive "$1" | tar -x -C "$tmp"
else
    cp -R modules config hast.sh "$tmp/"
fi
cd "$tmp"
export HOME=$tmp XDG_CACHE_HOME=$tmp/cache TERM=xterm
entry=hast.sh
[[ -f $entry ]] || entry=reshala.sh
sed -i '/^main "\$@"/d' "$entry"
sed -i "s|/tmp/reshala_widgets_cache|$tmp/widgets|g" modules/ui/dashboard.sh
source "./$entry"
clear(){ :; }
curl(){
    echo request >> "$tmp/requests"
    [[ ${offline:-0} == 0 ]] || return 1
    sleep 0.05
    case "$*" in
        */json*) echo '{"ip":"192.0.2.1","country":"FR","org":"Demo"}';;
        *country*) echo FR;;
        *org*) echo Demo;;
        *) echo 192.0.2.1;;
    esac
}
ping(){ echo ping >> "$tmp/pings"; echo 'time=10 ms'; }
run_cmd(){ echo scan >> "$tmp/scans"; return 1; }
systemctl(){ return 1; }
docker(){ return 1; }
for i in 1 2; do
    start=$(date +%s%N)
    run_module ui/dashboard show > "$tmp/frame$i" || exit 1
    render_menu_items main > "$tmp/menu$i"
    echo "frame $i: $(( ($(date +%s%N) - start)/1000000 )) ms, cumulative HTTP $(wc -l < "$tmp/requests"), ping $(wc -l < "$tmp/pings")"
    grep -q '192.0.2.1' "$tmp/frame$i"
    grep -q 'Demo' "$tmp/frame$i"
    test -s "$tmp/menu$i"
done
cmp "$tmp/menu1" "$tmp/menu2"
echo "menu entries: ${#_MENU_ITEMS_ACTION[@]}"

[[ -z ${1:-} ]] || exit 0
[[ $(wc -l < requests) == 1 && $(wc -l < pings) == 1 && $(wc -l < scans) == 1 ]]
[[ -n $(get_menu_action main 0) && -n $(get_menu_action main w) ]]
offline=1
SECONDS=$((SECONDS + 301))
run_module ui/dashboard show > offline-frame || exit 1
grep -q '192.0.2.1' offline-frame
run_module ui/dashboard show > /dev/null || exit 1
[[ $(wc -l < requests) == 2 && $(wc -l < pings) == 2 ]]
offline=0
SECONDS=$((SECONDS + 31))
run_module ui/dashboard show > /dev/null || exit 1
[[ $(wc -l < requests) == 3 ]]
if run_module ui/dashboard missing_function >/dev/null; then exit 1; fi
if run_module ui/missing show >/dev/null; then exit 1; fi
printf 'echo demo\n' > sample.sh
_hast_refresh_widget sample.sh sample.cache
grep -Fxq demo sample.cache
printf 'exit 1\n' > sample.sh
if _hast_refresh_widget sample.sh sample.cache; then exit 1; fi
grep -Fxq demo sample.cache
# Simulate one explicit refresh and exit without changing the host.
get_pending_migrations_count(){ echo check >> "$tmp/checks"; echo 0; }
safe_read(){ read -r answer; echo "$answer"; }
( show_main_menu ) > session <<< $'r\nq'
[[ $(wc -l < checks) == 2 && $(wc -l < requests) == 4 ]]
grep -q 'До встречи!' session
echo 'PASS: cache, retry, widgets, menu refresh and exit'

# Keyboard navigation, explicit monochrome mode, layout changes and remote mode.
(
    export NO_COLOR=1 COLUMNS=80 LINES=30
    source modules/core/common.sh
    HOSTNAME=demo-node
    run_module ui/dashboard show > wide || exit 1
    render_menu_items main >> wide
    grep -Fq "Host Audit & Security Toolkit" wide
    grep -q '\[0\].*\[6\]' wide
    if grep -qE '%%|\x1b' wide || grep -q $'\e' wide; then exit 1; fi
    COLUMNS=40
    run_module ui/dashboard show > narrow || exit 1
    render_menu_items main >> narrow
    grep -q '192.0.2.1' narrow
    if grep -q '\[0\].*\[6\]' narrow; then exit 1; fi
    for view in wide narrow; do
        grep -A1 -F '[0]  Серверы Skynet' "$view" | grep -q 'Подключения по SSH'
        grep -A1 -F '[6]  Очистка диска' "$view" | grep -q 'Анализ места'
        grep -q 'журналов.' "$view"
    done
    SKYNET_MODE=1
    ( show_main_menu ) > agent <<< $'?\n\nQ'
    grep -q 'Справка по командам' agent
    grep -q 'К флоту' agent
    if grep -Eq 'Серверы Skynet|Подключения по SSH' agent; then exit 1; fi
)
echo 'PASS: layout, help, uppercase Q, monochrome and Skynet'

(
    log(){ :; }
    wait_for_enter(){ :; }
    curl(){
        case "${!#}" in
            https://api.github.com/*) echo api >> "$tmp/api"; printf '%040d' 1 ;;
            */0000000000000000000000000000000000000001/hast.sh)
                sed "s/$VERSION/$release/g" hast.sh ;;
            *) return 28 ;;
        esac
    }
    if run_module core/self_update check_for_updates; then exit 1; fi
    [[ -n $UPDATE_ERROR && $UPDATE_AVAILABLE == 0 ]]
    release=$VERSION
    ( show_main_menu ) > current <<< $'U\nq'
    grep -Fq '[U]  Повторить проверку' current
    grep -q 'новых версий нет' current
    grep -Fq '[U]  Проверить обновления' current
    release=v9.999
    ( show_main_menu ) > newer <<< $'u\nn\nq'
    grep -Fq '[U]  Обновить HAST до v9.999' newer
    [[ $(wc -l < "$tmp/api") == 2 ]]
    curl(){ return 28; }
    ( show_main_menu ) > failure <<< $'U\nq'
    grep -q 'api.github.com' failure
    if grep -q 'новых версий нет' failure; then exit 1; fi
)
echo 'PASS: manual U after timeout, current, newer, cancel and API failure'
