#!/bin/bash
# ============================================================ #
# ==             МОДУЛЬ ИНФОРМАЦИОННОЙ ПАНЕЛИ               == #
# ============================================================ #
#
# Этот модуль — твои глаза. Он собирает всю инфу о системе
# и красиво её отрисовывает. Теперь с поддержкой виджетов!
#
[[ "${BASH_SOURCE[0]}" == "${0}" ]] && exit 1 # Защита от прямого запуска

# ============================================================ #
#          БЛОК СБОРА ИНФОРМАЦИИ О СИСТЕМЕ И ЖЕЛЕЗЕ           #
# ============================================================ #
# Здесь собраны все функции, которые выдёргивают сырые данные
# о системе и железе для дашборда. Не трогаем поведение без
# серьёзной причины: на них завязаны почти все экраны.

_get_os_ver() { grep -oP 'PRETTY_NAME="\K[^\"]+' /etc/os-release 2>/dev/null || echo "Linux"; }
_get_kernel() { uname -r | cut -d'-' -f1; }
_get_uptime() { uptime -p | sed 's/up //;s/ hours\?,/ч/;s/ minutes\?/мин/;s/ days\?,/д/;s/ weeks\?,/нед/'; }
_get_virt_type() {
    local virt_output; virt_output=$(systemd-detect-virt 2>/dev/null || echo "unknown")
    local virt_type_clean; virt_type_clean=$(echo "$virt_output" | head -n1 | tr -d '\n' | xargs)
    local result=""

    case "$virt_type_clean" in
        none) result="Физический сервер" ;;
        unknown) result="Тип неизвестен" ;;
        *) result="${virt_type_clean^^}" ;;
    esac
    echo "$result" | tr -d '\n' | xargs # Ensure final output is single line
}
# One response for all three fields. Never render control characters from the network.
_hast_network_info() {
    local json
    json=$(curl -4fsS --connect-timeout 2 --max-time 3 https://ipinfo.io/json 2>/dev/null) || return 1
    if command -v jq >/dev/null; then
        jq -er '[.ip, .country, .org] | @tsv' <<< "$json" 2>/dev/null
    elif command -v python3 >/dev/null; then
        python3 -c 'import json,sys; d=json.load(sys.stdin); print(*(d.get(k) or "-" for k in ("ip","country","org")),sep="\t")' <<< "$json" 2>/dev/null
    else
        return 1
    fi
}

_get_active_users() { who | cut -d' ' -f1 | sort -u | wc -l; }
_get_ping_google() {
    local p; p=$(ping -c 1 -W 1 8.8.8.8 2>/dev/null | grep 'time=' | awk -F'time=' '{print $2}' | cut -d' ' -f1)
    [[ -z "$p" ]] && echo "нет ответа" || echo "${p} мс"
}

_get_cpu_info_clean() {
    local model; model=$(grep -m1 "model name" /proc/cpuinfo | cut -d: -f2 | sed 's/(R)//g; s/(TM)//g; s/ @.*//g; s/CPU//g' | xargs)
    [[ -z "$model" ]] && model=$(lscpu | grep "Model name" | sed -r 's/.*:\s+//' | sed 's/ @.*//')
    echo "$model" | cut -c 1-35 # Обрезаем, чтобы не ломать вёрстку
}

_draw_bar() {
    local perc=$1; local size=$(( UI_WIDTH >= 68 ? 18 : (UI_WIDTH < 46 ? 5 : 10) ))
    local bar_perc=$perc; [[ "$bar_perc" -gt 100 ]] && bar_perc=100
    local color="${C_GREEN}"; [[ "$perc" -ge 70 ]] && color="${C_YELLOW}"; [[ "$perc" -ge 90 ]] && color="${C_RED}"
    # Use the new helper to get the bar string
    get_progress_bar_string "$bar_perc" "$size" "$color" "${C_GRAY}"
}

_get_cpu_load_visual() {
    # Для локального запуска считаем по /proc/stat, для SKYNET-агента — по loadavg, чтобы не мешать панели.
    local cores; cores=$(nproc 2>/dev/null || echo 1)

    # В режиме SKYNET_MODE=1 (агент на удалённом сервере) берём 1-минутный loadavg
    # и приводим его к процентам относительно числа vCore.
    if [ "${SKYNET_MODE:-0}" -eq 1 ]; then
        local load1
        load1=$(awk '{print $1}' /proc/loadavg 2>/dev/null || echo 0)
        local perc
        perc=$(awk -v l="$load1" -v c="$cores" 'BEGIN {
            if (c <= 0) c = 1;
            p = (l / c) * 100;
            if (p < 0) p = 0;
            if (p > 100) p = 100;
            printf "%.0f", p;
        }')
        local bar; bar=$(_draw_bar "$perc")
        echo "$bar  ${cores} vCPU"
        return
    fi

    # Локальный режим: более честная оценка загрузки CPU через /proc/stat
    local cpu_line1 cpu_line2
    cpu_line1=$(grep '^cpu ' /proc/stat 2>/dev/null)
    sleep 0.2
    cpu_line2=$(grep '^cpu ' /proc/stat 2>/dev/null)

    if [[ -z "$cpu_line1" || -z "$cpu_line2" ]]; then
        echo "N/A"
        return
    fi

    local _ user1 nice1 system1 idle1 iowait1 irq1 softirq1 steal1 guest1 guest_nice1
    local user2 nice2 system2 idle2 iowait2 irq2 softirq2 steal2 guest2 guest_nice2

    read -r _ user1 nice1 system1 idle1 iowait1 irq1 softirq1 steal1 guest1 guest_nice1 <<<"$cpu_line1"
    read -r _ user2 nice2 system2 idle2 iowait2 irq2 softirq2 steal2 guest2 guest_nice2 <<<"$cpu_line2"

    local idle_all1 idle_all2 non_idle1 non_idle2 total1 total2 total_delta idle_delta
    idle_all1=$((idle1 + iowait1))
    idle_all2=$((idle2 + iowait2))
    non_idle1=$((user1 + nice1 + system1 + irq1 + softirq1 + steal1))
    non_idle2=$((user2 + nice2 + system2 + irq2 + softirq2 + steal2))
    total1=$((idle_all1 + non_idle1))
    total2=$((idle_all2 + non_idle2))

    total_delta=$((total2 - total1))
    idle_delta=$((idle_all2 - idle_all1))

    local perc=0
    if (( total_delta > 0 )); then
        perc=$(awk "BEGIN {printf \"%.0f\", (1 - $idle_delta / $total_delta) * 100}")
    fi

    if [[ "$perc" -lt 0 ]]; then perc=0; fi
    if [[ "$perc" -gt 100 ]]; then perc=100; fi

    local bar; bar=$(_draw_bar "$perc")
    echo "$bar  ${cores} vCPU"
}

_get_ram_visual() {
    local ram_info; ram_info=$(free -m | grep Mem)
    local ram_used; ram_used=$(echo "$ram_info" | awk '{print $3}')
    local ram_total; ram_total=$(echo "$ram_info" | awk '{print $2}')
    if [ "$ram_total" -eq 0 ]; then echo "N/A"; return; fi
    local perc=$(( 100 * ram_used / ram_total ))
    local bar; bar=$(_draw_bar "$perc")
    local used_str; local total_str
    if [ "$ram_total" -gt 1024 ]; then
        used_str=$(awk "BEGIN {printf \"%.1fG\", $ram_used/1024}")
        total_str=$(awk "BEGIN {printf \"%.1fG\", $ram_total/1024}")
    else
        used_str="${ram_used}M"; total_str="${ram_total}M"
    fi
    echo "$bar  $used_str / $total_str"
}

_get_disk_visual() {
    local main_disk; main_disk=$(df / | awk 'NR==2 {print $1}' | sed 's|/dev/||' | sed 's/[0-9]*$//' | sed 's/p[0-9]*$//')
    local disk_type="HDD"
    if [ -f "/sys/block/$main_disk/queue/rotational" ] && [ "$(cat "/sys/block/$main_disk/queue/rotational")" -eq 0 ]; then
        disk_type="SSD"; elif [[ "$main_disk" == *"nvme"* ]]; then disk_type="SSD"; fi
    local usage_stats; usage_stats=$(df -h / | awk 'NR==2 {print $3 "/" $2}')
    local perc_str; perc_str=$(df / | awk 'NR==2 {print $5}' | tr -d '%')
    local bar; bar=$(_draw_bar "$perc_str")
    echo "$disk_type|$bar  $usage_stats"
}

_get_port_speed() {
    local iface; iface=$(ip route | grep default | head -n1 | awk '{print $5}')
    local speed=""

    if [ -n "$iface" ] && [ -f "/sys/class/net/$iface/speed" ]; then
        local raw; raw=$(cat "/sys/class/net/$iface/speed" 2>/dev/null)
        if [[ "$raw" =~ ^[0-9]+$ ]] && [ "$raw" -gt 0 ]; then
            speed="${raw}Mbps"
        fi
    fi

    if [ -z "$speed" ] && command -v ethtool &>/dev/null && [ -n "$iface" ]; then
        speed=$(ethtool "$iface" 2>/dev/null | grep "Speed:" | awk '{print $2}')
    fi

    if [[ -z "$speed" ]] || [[ "$speed" == "Unknown!" ]]; then
        return
    fi

    if [ "$speed" == "1000Mbps" ];  then speed="1 Gbps";  fi
    if [ "$speed" == "10000Mbps" ]; then speed="10 Gbps"; fi
    if [ "$speed" == "2500Mbps" ];  then speed="2.5 Gbps"; fi

    echo "$speed"
}


_get_traffic_limiter_status_string() {
    local config_dir="/etc/hast/traffic_limiter"
    if ! ls -A "${config_dir}"/*.conf >/dev/null 2>&1; then
        echo ""
        return
    fi
    local status_string=""
    while IFS= read -r file; do
        if [[ -f "$file" ]]; then
            local port; port=$(grep '^PORT=' "$file" | cut -d'=' -f2 | tr -d '"')
            local down; down=$(grep '^DOWN_LIMIT=' "$file" | cut -d'=' -f2 | tr -d '"' | sed 's/mbit//')
            local up; up=$(grep '^UP_LIMIT=' "$file" | cut -d'=' -f2 | tr -d '"' | sed 's/mbit//')
            if [[ -n "$port" && -n "$down" && -n "$up" ]]; then
                status_string+="${port} (${down}/${up}); "
            fi
        fi
    done < <(find "${config_dir}" -name "port-*.conf")
    echo "${status_string%; }"
}

DASHBOARD_CACHE_TS=0
DASHBOARD_NET_NEXT=0
DASHBOARD_PING_NEXT=0

_hast_refresh_widget() (
    local widget="$1" cache="$2" temp
    exec 8>"$cache.lock" || exit 1
    flock -n 8 || exit 0
    temp=$(mktemp "$cache.XXXXXXXX") || exit 1
    trap 'rm -f -- "$temp"' EXIT
    timeout 20 bash "$widget" > "$temp" && [[ -s "$temp" ]] && mv -f "$temp" "$cache"
)

# Wrap plain data separately from styled labels. Keep terminal escapes out of metrics.
_dashboard_field() {
    local label=$1 text=$2 width=$((UI_WIDTH - 14)) part head
    (( width > 0 )) || width=12
    text=${text//[[:cntrl:]]/ }
    printf '  %b%s%b%*s' "$C_GRAY" "$label" "$C_RESET" "$((11 - ${#label}))" ''
    while (( ${#text} > width )); do
        part=${text:0:width}
        head=${part% *}
        [[ -n $head ]] || head=$part
        printf '%s\n             ' "$head"
        text=${text:${#head}}
        text=${text# }
        text=${text#· }
    done
    printf '%s\n' "$text"
}

show() {
    [[ -t 1 && ${TERM:-dumb} != dumb ]] && clear
    _ui_resize
    if [[ ${DASHBOARD_WIDTH:-0} != "$UI_WIDTH" ]]; then
        DASHBOARD_WIDTH=$UI_WIDTH
        DASHBOARD_CACHE_TS=0
    fi
    local factor=1 profile=normal capacity_display="" enabled_widgets="" key value
    # Refresh the three live settings in a single pass, without sourcing shell code.
    while IFS='=' read -r key value; do
        case "$key" in
            DASHBOARD_LOAD_PROFILE) profile=${value//\"/} ;;
            LAST_VPN_CAPACITY) capacity_display=${value//\"/} ;;
            ENABLED_WIDGETS) enabled_widgets=${value//\"/} ;;
        esac
    done < "$SCRIPT_DIR/config/hast.conf"
    case "$profile" in
        light) factor=2 ;;
        ultra_light) factor=4 ;;
    esac
    local metrics_ttl=$(( ${DASHBOARD_CACHE_TTL:-25} * factor ))
    local widget_ttl=$(( ${DASHBOARD_WIDGET_CACHE_TTL:-60} * factor ))
    local WIDGET_CACHE_DIR="${HAST_WIDGET_CACHE:-$HOME/.cache/hast/widgets}"
    local net_fd
    # Overlap the bounded network request with local CPU sampling.
    if (( SECONDS >= DASHBOARD_NET_NEXT )); then
        exec {net_fd}< <(_hast_network_info)
    fi

    # Обновляем картину мира Remnawave/бота перед отрисовкой панели
    # (модуль state_scanner портирован из старого монолита)
    if command -v run_module &>/dev/null; then
        run_module core/state_scanner scan_remnawave_state || return 1
    fi

    # --- Сбор данных ---
    local now_ts=${EPOCHSECONDS:-$(date +%s)}

    # Если кэш протух или ещё не заполнялся — обновляем метрики
    if (( ! DASHBOARD_CACHE_TS || now_ts < DASHBOARD_CACHE_TS || now_ts - DASHBOARD_CACHE_TS >= metrics_ttl )); then
        DASHBOARD_CACHE_OS=$(_get_os_ver)
        DASHBOARD_CACHE_KERNEL=$(_get_kernel)
        DASHBOARD_CACHE_UPTIME=$(_get_uptime)
        DASHBOARD_CACHE_USERS=$(_get_active_users)
        DASHBOARD_CACHE_VIRT=$(_get_virt_type)
        DASHBOARD_CACHE_CPUINFO=$(_get_cpu_info_clean)
        DASHBOARD_CACHE_CPULOAD=$(_get_cpu_load_visual)
        DASHBOARD_CACHE_RAMVIZ=$(_get_ram_visual)
        DASHBOARD_CACHE_DISKRAW=$(_get_disk_visual)
        DASHBOARD_PORT_SPEED=$(_get_port_speed)
        DASHBOARD_CACHE_TS=$now_ts
    fi

    local os_ver="$DASHBOARD_CACHE_OS"; local kernel="$DASHBOARD_CACHE_KERNEL"
    local uptime="$DASHBOARD_CACHE_UPTIME"; local users_online="$DASHBOARD_CACHE_USERS"
    local virt="$DASHBOARD_CACHE_VIRT"

    if [[ -n ${net_fd:-} ]]; then
        local ip country org
        if IFS=$'\t' read -r ip country org <&"$net_fd" &&
           [[ $ip =~ ^[0-9.]+$ && $country =~ ^[A-Z]{2}$ ]]; then
            DASHBOARD_IP_ADDR=$ip
            DASHBOARD_LOCATION=$country
            DASHBOARD_HOSTER_INFO=${org//[[:cntrl:]]/}
            DASHBOARD_NET_NEXT=$((SECONDS + 300))
        else
            DASHBOARD_NET_NEXT=$((SECONDS + 30))
        fi
        exec {net_fd}<&-
    fi
    if (( SECONDS >= DASHBOARD_PING_NEXT )); then
        DASHBOARD_PING=$(_get_ping_google)
        DASHBOARD_PING_NEXT=$((SECONDS + 15))
    fi
    local ip_addr="${DASHBOARD_IP_ADDR:-н/д}" location="${DASHBOARD_LOCATION:-??}"
    local hoster_info="${DASHBOARD_HOSTER_INFO:-Не определён}" ping="$DASHBOARD_PING"

    local cpu_info="$DASHBOARD_CACHE_CPUINFO"
    local cpu_load_viz="$DASHBOARD_CACHE_CPULOAD"
    local ram_viz="$DASHBOARD_CACHE_RAMVIZ"
    local disk_type disk_viz
    IFS="|" read -r disk_type disk_viz <<< "$DASHBOARD_CACHE_DISKRAW"
    local port_speed="$DASHBOARD_PORT_SPEED"

    local mode="Локально" accent=$C_CYAN
    if [[ ${SKYNET_MODE:-0} == 1 ]]; then
        mode="Skynet · удалённо"
        accent=$C_YELLOW
    fi
    local host="${HOSTNAME:-localhost}"
    if (( UI_WIDTH >= 68 && ${LINES:-30} >= 28 )); then
        printf '  %b╻ ╻┏━┓┏━┓╺┳╸%b   %bHAST %s%b\n' "$C_CYAN" "$C_RESET" "$C_WHITE" "$VERSION" "$C_RESET"
        printf '  %b┣━┫┣━┫┗━┓ ┃ %b   Host Audit & Security Toolkit\n' "$C_CYAN" "$C_RESET"
        printf '  %b╹ ╹╹ ╹┗━┛ ╹ %b   %b%s%b · %s\n' "$C_CYAN" "$C_RESET" "$accent" "$mode" "$C_RESET" "${host:0:28}"
    else
        printf '  %b◆ HAST%b  %b%s%b  %b%s%b' "$C_CYAN$C_BOLD" "$C_RESET" "$C_GRAY" "$VERSION" "$C_RESET" "$accent" "$mode" "$C_RESET"
        if (( UI_WIDTH < 68 )); then printf '\n '; fi
        printf '  %b%s%b\n' "$C_WHITE" "${host:0:32}" "$C_RESET"
    fi
    _ui_rule
    local system="$os_ver · $kernel · $virt"
    local online="$uptime · пользователей: $users_online"
    local network="$ip_addr · $location · $ping${port_speed:+ · $port_speed}"
    _dashboard_field "Система" "$system"
    _dashboard_field "В работе" "$online"
    _dashboard_field "Сеть" "$network"
    _dashboard_field "Провайдер" "$hoster_info"
    if (( UI_WIDTH < 68 )); then
        _dashboard_field "Процессор" "$cpu_info"
    else
        printf '  %bРЕСУРСЫ%b    %b%s%b\n' "$C_CYAN$C_BOLD" "$C_RESET" "$C_GRAY" "$cpu_info" "$C_RESET"
    fi
    print_key_value "CPU" "$cpu_load_viz" 9
    print_key_value "RAM" "$ram_viz" 9
    print_key_value "Диск /" "$disk_viz" 9

    local services=""
    case "$SERVER_TYPE" in
        *Панель*) services="Панель ${PANEL_VERSION:-—}" ;;
    esac
    case "$SERVER_TYPE" in
        *Нода*) services+="${services:+ · }Узел ${NODE_VERSION:-—}" ;;
    esac
    case "$SERVER_TYPE" in
        *Sub-page*) services+="${services:+ · }Sub-page ${SUBPAGE_VERSION:-—}" ;;
    esac
    if [[ ${BOT_DETECTED:-0} == 1 ]]; then
        services+="${services:+ · }Bedolaga ${BOT_VERSION:-—}"
    fi
    if [[ $WEB_SERVER != "Не определён" ]]; then
        services+="${services:+ · }$WEB_SERVER"
    fi
    _dashboard_field "Сервисы" "${services:-Remnawave не обнаружена}"
    if [[ -n "$capacity_display" ]]; then
        _dashboard_field "Ёмкость" "$capacity_display"
    fi
    local shaper_status; shaper_status=$(_get_traffic_limiter_status_string)
    if [[ -n "$shaper_status" ]]; then
        _dashboard_field "Лимиты" "$shaper_status"
    fi

    local WIDGETS_DIR="${SCRIPT_DIR}/plugins/dashboard_widgets"
    # Получаем список ВКЛЮЧЕННЫХ виджетов из конфига

    if [[ -d "$WIDGETS_DIR" && -n "$enabled_widgets" ]] && mkdir -p -m 700 "$WIDGET_CACHE_DIR"; then
        local has_visible_widgets=0

        # Сначала собираем все строки виджетов, чтобы вычислить максимальную ширину лейбла
        local -a widget_labels=()
        local -a widget_values=()
        
        # Проходим по всем файлам в папке виджетов (не требуем +x, запускаем через bash)
        for widget_file in "$WIDGETS_DIR"/*.sh; do
            if [ -f "$widget_file" ]; then
                local widget_name; widget_name=$(basename "$widget_file")
                
                # Проверяем, есть ли имя этого виджета в списке включенных
                if [[ ",$enabled_widgets," == *",$widget_name,"* ]]; then
                    has_visible_widgets=1

                    # Человеко-читаемый заголовок виджета из # TITLE
                    local widget_title
                    widget_title=$(grep -m1 '^# TITLE:' "$widget_file" 2>/dev/null | sed 's/^# TITLE:[[:space:]]*//')
                    if [[ -z "$widget_title" ]]; then
                        widget_title="$widget_name"
                    fi

                    local widget_output=""
                    local cache_file="$WIDGET_CACHE_DIR/${widget_name}.cache"
                    local mtime=0
                    widget_output="$widget_title: загрузка..."
                    if [[ -s "$cache_file" ]]; then
                        widget_output=$(<"$cache_file")
                        mtime=$(stat -c %Y "$cache_file" 2>/dev/null || echo 0)
                    fi
                    if (( now_ts - mtime >= widget_ttl )); then
                        _hast_refresh_widget "$widget_file" "$cache_file" </dev/null >/dev/null 2>&1 &
                    fi

                    # Разбираем вывод и накапливаем строки для дальнейшей отрисовки
                    while IFS= read -r line; do
                        # Убираем возможные символы CR (\r), чтобы не было артефактов вида "rn" при копипасте
                        line=${line%$'\r'}

                        # Пропускаем полностью пустые строки, чтобы не плодить "║                    :"
                        if [[ -z "$line" ]]; then
                            continue
                        fi

                        local label value
                        if [[ "$line" == *:* ]]; then
                            label=$(echo "$line" | cut -d':' -f1 | xargs)
                            value=$(echo "$line" | cut -d':' -f2- | xargs)
                        else
                            # Если двоеточий нет — считаем, что label = заголовок, value = вся строка
                            label="$widget_title"
                            value="$line"
                        fi

                        if [[ -z "$label" && -z "$value" ]]; then
                            continue
                        fi

                        widget_labels+=("$label")
                        widget_values+=("$value")

                    done <<< "$widget_output"
                fi
            fi
        done

        # Если есть хоть один виджет/строка — отрисовываем блок с автоподбором ширины
        if [ $has_visible_widgets -eq 1 ] && [ ${#widget_labels[@]} -gt 0 ]; then
            if (( ${#widget_labels[@]} > 1 )); then print_section_title "ВИДЖЕТЫ"; fi

            local idx
            for idx in "${!widget_labels[@]}"; do
                local label="${widget_labels[$idx]}"
                local value="${widget_values[$idx]}"

                if (( ${#label} <= 9 )); then
                    _dashboard_field "$label" "$value"
                else
                    _dashboard_field "Виджет" "$label · $value"
                fi
            done
        fi
    fi
    # ======================================================= #
    # === КОНЕЦ БЛОКА ВИДЖЕТОВ ================================ #
    # ======================================================= #

    menu_footer 64 "${C_CYAN}"
}
