#!/bin/bash
# ============================================================ #
# ==      DotAss v0.004                                     == #
# ============================================================ #
#
# Точка входа. Этот скрипт — прораб. Он только отдаёт команды
# модулям и отрисовывает главное меню.
#
# @menu.manifest
#
# @item( main | d | 🗑️  Удалить DotAss | _reshala_uninstall_wrapper | 90 | 90 | Удаляет все файлы и конфигурацию DotAss. )
#

set -uo pipefail

# Определяем РЕАЛЬНОЕ местоположение скрипта, даже если он запущен через симлинк
SOURCE="${BASH_SOURCE[0]}"
while [ -h "$SOURCE" ]; do
  DIR="$( cd -P "$( dirname "$SOURCE" )" && pwd )"
  SOURCE="$(readlink "$SOURCE")"
  [[ $SOURCE != /* ]] && SOURCE="$DIR/$SOURCE"
done
export SCRIPT_DIR="$( cd -P "$( dirname "$SOURCE" )" && pwd )"

# Гарантируем валидный CWD — после self-update старая директория может быть удалена,
# что приводит к "chdir: error: getcwd: cannot access parent directories"
cd "$SCRIPT_DIR" 2>/dev/null || cd / || true

readonly PROJECT_NAME="DotAss"
readonly VERSION="v0.004"
if [[ ${1:-} == --version ]]; then
    echo "$PROJECT_NAME $VERSION"
    exit 0
fi

# ============================================================ #
#              ПОДГОТОВКА И ЗАГРУЗКА КОМПОНЕНТОВ               #
# ============================================================ #

# Загружаем конфигурацию
if [ -f "${SCRIPT_DIR}/config/reshala.conf" ]; then
    source "${SCRIPT_DIR}/config/reshala.conf"
else
    echo "[FATAL ERROR] Configuration file config/reshala.conf not found."
    exit 1
fi

# Загружаем общие инструменты
if [ -f "${SCRIPT_DIR}/modules/core/common.sh" ]; then
    source "${SCRIPT_DIR}/modules/core/common.sh"
else
    echo "[FATAL ERROR] Common tools module modules/core/common.sh not found."
    exit 1
fi

# Загружаем систему миграций
if [ -f "${SCRIPT_DIR}/modules/utils/migrations.sh" ]; then
    source "${SCRIPT_DIR}/modules/utils/migrations.sh"
fi

# Загружаем НОВЫЙ генератор меню
debug_log "Загрузка menu_generator.sh..."
source "${SCRIPT_DIR}/modules/core/menu_generator.sh"
source_exit_code=$?
debug_log "Загрузка menu_generator.sh завершена с кодом: $source_exit_code"
if [[ $source_exit_code -ne 0 ]]; then
    echo -e "\n\n[FATAL] КРИТИЧЕСКАЯ ОШИБКА: Не удалось загрузить ядро меню (menu_generator.sh). Скрипт не может продолжаться."
    exit 1
fi
if ! command -v render_menu_items &>/dev/null; then
    echo -e "\n\n[FATAL] КРИТИЧЕСКАЯ ОШИБКА: Функция render_menu_items не определена даже после загрузки. Проблема в файле menu_generator.sh."
    exit 1
fi

# ============================================================ #
#                     ДЕЙСТВИЯ ГЛАВНОГО МЕНЮ                   #
# ============================================================ #

# Это функции-обертки для действий, определенных в манифесте
# этого файла. Они позволяют вызывать логику из других модулей.
_reshala_uninstall_wrapper() {
    run_module core/self_update uninstall_script
}

# ============================================================ #
#                     ГЛАВНАЯ ЛОГИКА                           #
# ============================================================ #

# Универсальный загрузчик и запускатор модулей
declare -A DOTASS_LOADED=()
run_module() {
    (( $# >= 2 )) || { printf_error "Не указан модуль или функция."; return 2; }
    local module_name="$1" module_path="$SCRIPT_DIR/modules/$1.sh"
    shift
    if [[ ! -r "$module_path" ]]; then
        printf_error "Модуль недоступен: $module_name"
        return 1
    fi

    # Only these two modules maintain per-session state. Other modules may
    # depend on fresh initialization or reuse function names.
    if [[ -z ${DOTASS_LOADED[$module_name]:-} ]]; then
        source "$module_path" || { printf_error "Ошибка загрузки: $module_name"; return 1; }
        case "$module_name" in
            ui/dashboard|core/state_scanner) DOTASS_LOADED[$module_name]=1 ;;
        esac
    fi
    if ! declare -F -- "$1" >/dev/null; then
        printf_error "Нет функции $1 в модуле $module_name."
        return 1
    fi
    "$@"
}

show_main_menu() {
    # Перехватываем Ctrl+C только в главном меню, чтобы вывести сообщение
    trap 'printf "\n%b\n" "Для выхода из DotAss используй [q]." >&2' SIGINT

    _scan_and_build_menu_cache || return 1
    while true; do
        run_module ui/dashboard show || printf_error "Не удалось обновить панель DotAss."
        
        if [[ ${UPDATE_AVAILABLE:-0} -eq 1 ]]; then
            printf_critical_warning "ДОСТУПНО ОБНОВЛЕНИЕ! ${VERSION} -> ${LATEST_VERSION}"
        fi

        # Проверка критических миграций (Professional Docker Fix и др.)
        local pending_mig=0
        if declare -F get_pending_migrations_count >/dev/null; then
            pending_mig=$(get_pending_migrations_count) || pending_mig=0
            [[ $pending_mig =~ ^[0-9]+$ ]] || pending_mig=0
            if [[ $pending_mig -gt 0 ]]; then
                printf_critical_warning "🔥 ЕСТЬ КРИТИЧЕСКИЕ ОБНОВЛЕНИЯ БЕЗОПАСНОСТИ ($pending_mig)!"
            fi
        fi
        
        printf "\n%s\n\n" "Чё делать будем, босс?"
        
        # 1. Рендерим все пункты меню из 'main'
        render_menu_items "main"

        echo ""

        # 3. Обрабатываем специальные, контекстно-зависимые пункты
        if [[ ${UPDATE_AVAILABLE:-0} -eq 1 ]]; then
            printf_menu_option "u" "‼️ ОБНОВИТЬ DotAss ‼️" "${C_BOLD}${C_YELLOW}"
        fi

        printf_menu_option "r" "Обновить показатели панели" "${C_CYAN}"

        # Пункт меню для миграций (динамический)
        if (( pending_mig > 0 )); then
            printf_menu_option "m" "🚀 ПРИМЕНИТЬ КРИТИЧЕСКИЕ ПАТЧИ 🚀" "${C_BOLD}${C_RED}"
        fi
        
        if [ "${SKYNET_MODE:-0}" -eq 1 ]; then
            printf_menu_option "q" "🔙 ВЕРНУТЬСЯ В ЦУП" "${C_CYAN}"
        else
            printf_menu_option "q" "🚪 Выйти из DotAss" "${C_CYAN}"
        fi

        print_separator "-" 60

        local choice
        choice=$(safe_read "Выбери действие") || {
            _LAST_CTRLC_SIGNALED=0;
            printf "\r\033[K%b" "${C_RED}🛑 Жми [q], чтобы выйти из главного меню!${C_RESET}\n";
            continue;
        }
        
        # --- ОБРАБОТЧИК НАЖАТИЙ ---
        local action
        # Сначала ищем действие в основных пунктах
        action=$(get_menu_action "main" "$choice")
        
        if [[ -n "$action" ]]; then
            # Спец-обработка для Skynet (запрет вложенности)
            if [[ "$choice" == "0" && "${SKYNET_MODE:-0}" -eq 1 ]]; then
                printf_error "Ты уже в матрице."
            else
                # Выполняем команду, собранную генератором
                eval "$action"
                REMNA_STATE_SCANNED=0
            fi
        else
            # Если действие не найдено в манифестах, проверяем специальные случаи
            case "$choice" in
                r|R)
                    DASHBOARD_CACHE_TS=0
                    DASHBOARD_NET_NEXT=0
                    DASHBOARD_PING_NEXT=0
                    REMNA_STATE_SCANNED=0
                    ;;
                m|M)
                    if command -v show_critical_updates_wizard &>/dev/null; then
                        show_critical_updates_wizard
                    fi
                    ;;
                u|U)
                    if [[ ${UPDATE_AVAILABLE:-0} -eq 1 ]]; then
                        if [[ -n "${LATEST_COMMIT_MESSAGE:-}" ]]; then
                            clear
                            local CW=54   # ширина текста в символах (НЕ байтах)
                            local BW=58   # внутренняя ширина рамки (CW + 4 для отступов)
                            local _leq; _leq=$(printf '═%.0s' $(seq 1 $BW))
                            local _ldsh; _ldsh=$(printf '─%.0s' $(seq 1 $BW))

                            # Печатает строку внутри рамки с правильным правым бордером
                            _bbox() {
                                local color="${1}" text="${2:-}"
                                # Обрезаем до CW символов если длиннее
                                if [[ ${#text} -gt $CW ]]; then text="${text:0:$CW}"; fi
                                local rpad=$(( BW - ${#text} - 2 ))
                                printf "  ${C_CYAN}║${C_RESET}  ${color}%s${C_RESET}%${rpad}s${C_CYAN}║${C_RESET}\n" "$text" ""
                            }

                            # UTF-8 перенос слов — bash ${#var} считает символы, не байты
                            _bwrap() {
                                local color="${1}" indent="${2}" text="${3}"
                                local -a words; read -ra words <<< "$text"
                                local line="$indent"
                                for word in "${words[@]}"; do
                                    local cand="${line}${line:+ }${word}"
                                    if [[ ${#cand} -le $CW ]]; then
                                        line="$cand"
                                    else
                                        _bbox "$color" "$line"
                                        line="${indent}${word}"
                                    fi
                                done
                                [[ -n "$line" ]] && _bbox "$color" "$line"
                            }

                            echo ""
                            echo -e "  ${C_CYAN}╔${_leq}╗${C_RESET}"
                            _bbox "${C_YELLOW}${C_BOLD}" "⚡  ИСТОЧНИК ОБНОВЛЕНИЯ ${LATEST_VERSION}"
                            echo -e "  ${C_CYAN}╠${_ldsh}╣${C_RESET}"
                            _bbox "" ""

                            local _skip_first=1
                            while IFS= read -r raw_line; do
                                # Первая строка (subject коммита) — показываем как подзаголовок
                                if [[ $_skip_first -eq 1 ]]; then
                                    _skip_first=0
                                    _bwrap "${C_WHITE}${C_BOLD}" "" "$raw_line"
                                    continue
                                fi

                                # Пустая строка
                                if [[ -z "${raw_line// /}" ]]; then
                                    _bbox "" ""
                                    continue
                                fi

                                # Строки-разделители (━━━ ═══ ───) → рамочный делитель
                                local _stripped; _stripped=$(echo "$raw_line" | tr -d '━─═ \t')
                                if [[ -z "$_stripped" ]]; then
                                    echo -e "  ${C_CYAN}╠${_ldsh}╣${C_RESET}"
                                    continue
                                fi

                                # Заголовок секции с эмодзи
                                if [[ "$raw_line" =~ ^[[:space:]]*(🚀|🔧|🐛|✨|🛠|💡|⚡|🔒|🧹|📦|🗑️|♻️|🌐|💾|🎯|🆕|⚙️|🔥|✅|📋|🏎️|🛡️|🔍|🗑|🌐|⚠️) ]]; then
                                    _bwrap "${C_CYAN}${C_BOLD}" "" "${raw_line#"${raw_line%%[! ]*}"}"
                                    continue
                                fi

                                # Строки с отступом (sub-items, имена файлов)
                                if [[ "$raw_line" =~ ^[[:space:]]+ ]]; then
                                    _bwrap "${C_GRAY}" "  " "${raw_line#"${raw_line%%[! ]*}"}"
                                    continue
                                fi

                                # Обычный текст — перенос слов с учётом Unicode
                                _bwrap "${C_WHITE}" "" "$raw_line"

                            done <<< "$LATEST_COMMIT_MESSAGE"

                            _bbox "" ""
                            echo -e "  ${C_CYAN}╚${_leq}╝${C_RESET}"
                            echo ""
                            echo -e "  👇 Нажми ${C_BOLD}[Enter]${C_RESET}, чтобы подтвердить и начать обновление..."
                            read -r _
                        fi

                        run_module core/self_update run_update
                    else
                        printf_error "Нет такого пункта."
                    fi
                    ;;
                q|Q)
                    if [ "${SKYNET_MODE:-0}" -eq 1 ]; then
                        exit 0
                    else
                        echo "До встречи!"
                        exit 0
                    fi
                    ;;
                *)
                    printf_error "Нет такого пункта."
                    ;;
            esac
        fi
    done
}

# ============================================================ #
#                       ТОЧКА ВХОДА                            #
# ============================================================ #
main() {

    if [[ $EUID -ne 0 ]]; then
        printf_error "Этот скрипт должен быть запущен от имени root или через sudo."
        exit 1
    fi

    init_logger || { echo "Не удалось защитить журнал DotAss." >&2; exit 1; }
    if [[ -e "$FLEET_DATABASE_FILE" || -L "$FLEET_DATABASE_FILE" ]]; then
        _private_file "$FLEET_DATABASE_FILE" || { echo "Проверь владельца и тип файла базы Skynet." >&2; exit 1; }
    fi
    if [[ "${1:-}" == "install" ]]; then
        bash "$SCRIPT_DIR/modules/core/deploy.sh" || exit 1
        [[ ${DOTASS_NO_AUTOSTART:-${RESHALA_NO_AUTOSTART:-0}} == 1 ]] || exec "$INSTALL_PATH"
        exit 0
    fi

    log "Запуск фреймворка DotAss ${VERSION}"
    run_module core/self_update check_for_updates

    # Автоматическое восстановление конфига и сертификатов Bedolaga при запуске / после обновлений
    if [[ -f "${SCRIPT_DIR}/modules/vpn_gateway/menu.sh" ]]; then
        run_module vpn_gateway/menu _vgw_auto_restore_on_boot 2>/dev/null || true
    fi

    show_main_menu
}

main "$@"
