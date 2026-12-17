#!/bin/bash
# ============================================================ #
# ==       МОДУЛЬ УСТАНОВКИ, ОБНОВЛЕНИЯ И УДАЛЕНИЯ          == #
# ============================================================ #
#
# Управляет жизненным циклом самого "HAST".
#
[[ "${BASH_SOURCE[0]}" == "${0}" ]] && exit 1 # Защита от прямого запуска

uninstall_script() {
    warn "Удалить HAST, журнал и базу серверов Skynet?"
    if ! ask_yes_no "(y/n): " "n"; then info "Отмена удаления. HAST остаётся."; return; fi
    info "Начинаю самоликвидацию (удаляю бинарь, каталог /opt/hast, лог и базу флота)..."
    local old
    if [[ $(readlink /opt/reshala) == /opt/hast ]]; then
        for old in /usr/local/bin/{reshala,dotass}; do
            if [[ $(readlink "$old") == /opt/reshala/reshala.sh ]] ||
               grep -Fxq 'exec /opt/reshala/reshala.sh "$@"' "$old" 2>/dev/null; then
                run_cmd rm -f "$old"
            fi
        done
        run_cmd unlink /opt/reshala
    fi
    for old in hast.conf updater.conf; do
        if [[ $(readlink "/etc/hast/$old") == "/opt/hast/config/$old" ]]; then
            run_cmd unlink "/etc/hast/$old"
        fi
    done
    run_cmd rm -f "$INSTALL_PATH"
    run_cmd rm -rf "/opt/hast"
    # Сносим лог и базу флота, если есть
    if [ -n "${LOGFILE:-}" ]; then run_cmd rm -f "$LOGFILE" 2>/dev/null || true; fi
    if [ -n "${FLEET_DATABASE_FILE:-}" ]; then run_cmd rm -f "$FLEET_DATABASE_FILE" 2>/dev/null || true; fi
    if [ -f "/root/.bashrc" ]; then run_cmd sed -i "/alias reshala='sudo reshala'/d" /root/.bashrc; fi
    ok "Самоликвидация завершена. Переподключись к серверу, чтобы очистить alias/окружение."
    exit 0
}

# Нормализация версии: убираем префикс v/V
_self_update_normalize_version() {
    printf '%s\n' "${1#[vV]}"
}

# Возвращает 0 (успех), если remote > local в терминах sort -V
_self_update_is_remote_newer() {
    local local_v remote_v
    local_v=$(_self_update_normalize_version "$1")
    remote_v=$(_self_update_normalize_version "$2")

    # Если одинаковые после нормализации — обновления нет
    if [[ "$local_v" == "$remote_v" ]]; then
        return 1
    fi

    # sort -V отсортирует версии по возрастанию; берём последнюю
    local top
    top=$(printf '%s\n%s\n' "$local_v" "$remote_v" | sort -V | tail -n1)
    if [[ "$top" == "$remote_v" ]]; then
        return 0
    fi
    return 1
}

_hast_remote_version() {
    curl -fsSL --proto '=https' --connect-timeout 5 --max-time 12 "$1" 2>/dev/null |
        awk -F'"' '/^readonly PROJECT_NAME=/ { project=$2 }
                    /^readonly VERSION=/ { version=$2 }
                    END { if (project=="HAST") print version }'
}

check_for_updates() {
    UPDATE_AVAILABLE=0; LATEST_VERSION=""; LATEST_SHA=""
    local remote_ver sha api="https://api.github.com/repos/$REPO_OWNER/$REPO_NAME/commits/$REPO_BRANCH"
    UPDATE_ERROR="Не удалось проверить версию на GitHub."
    # Only startup uses the inexpensive branch lookup. Manual checks go straight to the commit.
    if [[ ${1:-auto} != manual ]]; then
        remote_ver=$(_hast_remote_version "$SCRIPT_URL_RAW?cb=$(date +%s)") || return 1
        [[ $remote_ver =~ ^v[0-9]+[.][0-9]{3}$ ]] || return 1
        if ! _self_update_is_remote_newer "$VERSION" "$remote_ver"; then
            UPDATE_ERROR=""
            return 0
        fi
    fi
    UPDATE_ERROR="Не удалось получить коммит через api.github.com. Проверь доступ к GitHub и лимит API."
    sha=$(curl -fsS --proto '=https' --connect-timeout 5 --max-time 12 \
        -H 'Accept: application/vnd.github.sha' "$api" 2>/dev/null) || return 1
    [[ $sha =~ ^[a-f0-9]{40}$ ]] || return 1
    UPDATE_ERROR="Не удалось подтвердить версию HAST на raw.githubusercontent.com."
    remote_ver=$(_hast_remote_version "https://raw.githubusercontent.com/$REPO_OWNER/$REPO_NAME/$sha/hast.sh") || return 1
    [[ $remote_ver =~ ^v[0-9]+[.][0-9]{3}$ ]] || return 1
    # Read by hast.sh.
    # shellcheck disable=SC2034
    UPDATE_ERROR=""
    if _self_update_is_remote_newer "$VERSION" "$remote_ver"; then
        LATEST_SHA=$sha
        LATEST_VERSION=$remote_ver
        # Read by hast.sh.
        # shellcheck disable=SC2034
        UPDATE_AVAILABLE=1
        log "[ОБНОВЛЕНИЕ] Доступно: $VERSION -> $remote_ver ($sha)" || true
    fi
    return 0
}

run_update() {
    if RESHALA_NO_AUTOSTART=1 bash "$SCRIPT_DIR/install.sh" "${LATEST_VERSION:?}" "${LATEST_SHA:?}"; then
        log "Скрипт успешно обновлён до версии ${LATEST_VERSION}."
        ok "Обновление завершено. Теперь у тебя версия ${LATEST_VERSION}."
        info "Перезапускаю HAST, чтобы все модули подхватили новую версию..."
        sleep 2
        cd / || true
        exec "$INSTALL_PATH"
    else
        err "Не удалось обновить HAST."
        return 1
    fi
}
