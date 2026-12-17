#!/bin/bash
# ============================================================ #
# ==      HAST v0.009                                     == #
# ============================================================ #
#
# Точка входа. Этот скрипт — прораб. Он только отдаёт команды
# модулям и отрисовывает главное меню.
#
# @menu.manifest
#
# @item( main | d | Удалить HAST | _hast_uninstall_wrapper | 90 | 90 | Удаление программы, журнала и базы Skynet с подтверждением. )
#

set -uo pipefail

# Определяем РЕАЛЬНОЕ местоположение скрипта, даже если он запущен через симлинк
SOURCE="${BASH_SOURCE[0]}"
while [ -h "$SOURCE" ]; do
  DIR="$( cd -P "$( dirname "$SOURCE" )" && pwd )"
  SOURCE="$(readlink "$SOURCE")"
  [[ $SOURCE != /* ]] && SOURCE="$DIR/$SOURCE"
done
SCRIPT_DIR="$( cd -P "$( dirname "$SOURCE" )" && pwd )" || exit 1
export SCRIPT_DIR

# Гарантируем валидный CWD — после self-update старая директория может быть удалена,
# что приводит к "chdir: error: getcwd: cannot access parent directories"
cd "$SCRIPT_DIR" 2>/dev/null || cd / || true

readonly PROJECT_NAME="HAST"
readonly VERSION="v0.009"
if [[ ${1:-} == --version ]]; then
    echo "$PROJECT_NAME $VERSION"
    exit 0
fi

# ============================================================ #
#              ПОДГОТОВКА И ЗАГРУЗКА КОМПОНЕНТОВ               #
# ============================================================ #

# Загружаем конфигурацию
if [ -f "${SCRIPT_DIR}/config/hast.conf" ]; then
    # Outside the eight core audit inputs.
    # shellcheck source=config/hast.conf disable=SC1091
    source "${SCRIPT_DIR}/config/hast.conf"
else
    echo "[FATAL ERROR] Configuration file config/hast.conf not found."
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
    # Outside the eight core audit inputs.
    # shellcheck source=modules/utils/migrations.sh disable=SC1091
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
_hast_uninstall_wrapper() {
    run_module core/self_update uninstall_script
}

# ============================================================ #
#                     ГЛАВНАЯ ЛОГИКА                           #
# ============================================================ #

# Универсальный загрузчик и запускатор модулей
declare -A HAST_LOADED=()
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
    if [[ -z ${HAST_LOADED[$module_name]:-} ]]; then
        # Menu selection determines the module at runtime.
        # shellcheck disable=SC1090
        source "$module_path" || { printf_error "Ошибка загрузки: $module_name"; return 1; }
        case "$module_name" in
            ui/dashboard|core/state_scanner) HAST_LOADED[$module_name]=1 ;;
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
    trap 'printf "\n%b\n" "Для выхода из HAST используй [q]." >&2' SIGINT

    _scan_and_build_menu_cache || return 1
    while true; do
        run_module ui/dashboard show || printf_error "Не удалось обновить панель HAST."
        
        render_menu_items main
        local pending_mig=0
        if declare -F get_pending_migrations_count >/dev/null; then
            pending_mig=$(get_pending_migrations_count) || pending_mig=0
            [[ $pending_mig =~ ^[0-9]+$ ]] || pending_mig=0
        fi
        _ui_rule
        if [[ ${UPDATE_AVAILABLE:-0} == 1 ]]; then
            printf_menu_option U "Обновить HAST до $LATEST_VERSION" "$C_GREEN"
        elif [[ -n ${UPDATE_ERROR:-} ]]; then
            printf_menu_option U "Повторить проверку обновлений" "$C_YELLOW"
        else
            printf_menu_option U "Проверить обновления HAST"
        fi
        if (( pending_mig > 0 )); then
            printf_menu_option M "Исправления безопасности · $pending_mig" "$C_YELLOW"
        fi
        local quit="Выход"
        [[ ${SKYNET_MODE:-0} == 1 ]] && quit="К флоту"
        printf '  %b[R]%b Метрики   %b[?]%b Справка' "$C_CYAN" "$C_RESET" "$C_CYAN" "$C_RESET"
        if (( UI_WIDTH < 68 )); then printf '\n  '; else printf '   '; fi
        printf '%b[Q]%b %s   %b[D] Удалить HAST%b\n' "$C_CYAN" "$C_RESET" "$quit" "$C_RED" "$C_RESET"

        local choice
        choice=$(safe_read "  › Команда") || {
            [[ -t 0 ]] || return 0
            continue
        }
        choice=${choice,,}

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
                "?")
                    clear
                    menu_header "Справка по командам"
                    render_menu_items main help
                    printf_menu_option R "Обновить показатели сервера"
                    printf_menu_option Q "Закрыть меню"
                    wait_for_enter
                    ;;
                r|R)
                    # Read by ui/dashboard.sh.
                    # shellcheck disable=SC2034
                    DASHBOARD_CACHE_TS=0 DASHBOARD_NET_NEXT=0 DASHBOARD_PING_NEXT=0
                    # Read by core/state_scanner.sh.
                    # shellcheck disable=SC2034
                    REMNA_STATE_SCANNED=0
                    ;;
                m|M)
                    if command -v show_critical_updates_wizard &>/dev/null; then
                        show_critical_updates_wizard
                    fi
                    ;;
                u|U)
                    info "Проверяю обновления HAST…"
                    if ! run_module core/self_update check_for_updates manual; then
                        warn "${UPDATE_ERROR:-Ошибка проверки обновлений.}"
                        wait_for_enter
                    elif [[ $UPDATE_AVAILABLE == 1 ]]; then
                        clear
                        menu_header "Обновление HAST"
                        print_key_value "Версия" "$VERSION → $LATEST_VERSION" 9
                        print_key_value "Источник" "$REPO_OWNER/$REPO_NAME" 9
                        print_key_value "Коммит" "${LATEST_SHA:-}" 9
                        _ui_rule
                        ask_yes_no "Установить обновление?" n || continue
                        run_module core/self_update run_update || wait_for_enter
                    else
                        info "Для HAST $VERSION новых версий нет."
                        wait_for_enter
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

    init_logger || { echo "Не удалось защитить журнал HAST." >&2; exit 1; }
    if [[ -e "$FLEET_DATABASE_FILE" || -L "$FLEET_DATABASE_FILE" ]]; then
        _private_file "$FLEET_DATABASE_FILE" || { echo "Проверь владельца и тип файла базы Skynet." >&2; exit 1; }
    fi
    if [[ "${1:-}" == "install" ]]; then
        bash "$SCRIPT_DIR/modules/core/deploy.sh" || exit 1
        [[ ${HAST_NO_AUTOSTART:-${RESHALA_NO_AUTOSTART:-0}} == 1 ]] || exec "$INSTALL_PATH"
        exit 0
    fi

    log "Запуск фреймворка HAST ${VERSION}"
    run_module core/self_update check_for_updates || log "[ОБНОВЛЕНИЕ] ${UPDATE_ERROR:-Ошибка проверки}"

    # Автоматическое восстановление конфига и сертификатов Bedolaga при запуске / после обновлений
    if [[ -f "${SCRIPT_DIR}/modules/vpn_gateway/menu.sh" ]]; then
        run_module vpn_gateway/menu _vgw_auto_restore_on_boot 2>/dev/null || true
    fi

    show_main_menu
}

main "$@"
