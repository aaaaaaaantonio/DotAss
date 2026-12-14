#!/bin/bash
# ============================================================ #
# ==       МОДУЛЬ УСТАНОВКИ, ОБНОВЛЕНИЯ И УДАЛЕНИЯ          == #
# ============================================================ #
#
# Управляет жизненным циклом самого "DotAss".
#
[[ "${BASH_SOURCE[0]}" == "${0}" ]] && exit 1 # Защита от прямого запуска

uninstall_script() {
    warn "Удалить DotAss, журнал и базу серверов Skynet?"
    if ! ask_yes_no "(y/n): " "n"; then info "Отмена удаления. DotAss остаётся."; return; fi
    info "Начинаю самоликвидацию (удаляю бинарь, каталог /opt/reshala, лог и базу флота)..."
    local old=/usr/local/bin/reshala
    if [[ $(readlink "$old") == /opt/reshala/reshala.sh ]] ||
       grep -Fq '/opt/reshala/reshala.sh' "$old" 2>/dev/null; then
        run_cmd rm -f "$old"
    fi
    run_cmd rm -f "$INSTALL_PATH"
    run_cmd rm -rf "/opt/reshala"
    # Сносим лог и базу флота, если есть
    if [ -n "${LOGFILE:-}" ]; then run_cmd rm -f "$LOGFILE" 2>/dev/null || true; fi
    if [ -n "${FLEET_DATABASE_FILE:-}" ]; then run_cmd rm -f "$FLEET_DATABASE_FILE" 2>/dev/null || true; fi
    if [ -f "/root/.bashrc" ]; then run_cmd sed -i "/alias reshala='sudo reshala'/d" /root/.bashrc; fi
    ok "Самоликвидация завершена. Переподключись к серверу, чтобы очистить alias/окружение."
    exit 0
}

# Нормализация версии: убираем префикс v/V
_self_update_normalize_version() {
    echo "$1" | sed 's/^[vV]//' 2>/dev/null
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

check_for_updates() {
    UPDATE_AVAILABLE=0; LATEST_VERSION=""; LATEST_COMMIT_MESSAGE=""; LATEST_SHA=""
    local remote_version_url="${SCRIPT_URL_RAW}?cb=$(date +%s)"
    local remote_ver
    remote_ver=$(curl -fsSL --proto "=https" --connect-timeout 8 --max-time 12 "$remote_version_url" 2>/dev/null \
        | awk -F'"' '/^readonly PROJECT_NAME=/ { project=$2 }
                     /^readonly VERSION=/ { version=$2 }
                     END { if (project=="DotAss") print version }') || remote_ver=""

    if [[ ! $remote_ver =~ ^v[0-9]+[.][0-9]{3}$ ]]; then
        debug_log "check_for_updates: не удалось получить версию с GitHub (branch=${REPO_BRANCH})"
        UPDATE_AVAILABLE=0; LATEST_VERSION=""
        return
    fi

    debug_log "check_for_updates: local=${VERSION} remote=${remote_ver}"

    if _self_update_is_remote_newer "$VERSION" "$remote_ver"; then
        local api="https://api.github.com/repos/$REPO_OWNER/$REPO_NAME/commits/$REPO_BRANCH"
        local sha
        sha=$(curl -fsS --proto '=https' --connect-timeout 8 --max-time 15 \
            -H 'Accept: application/vnd.github.sha' "$api") || return 0
        [[ "$sha" =~ ^[a-f0-9]{40}$ ]] || return 0
        local pinned="https://raw.githubusercontent.com/$REPO_OWNER/$REPO_NAME/$sha/reshala.sh"
        local entry
        entry=$(curl -fsS --proto '=https' --connect-timeout 8 --max-time 15 "$pinned") || return 0
        grep -Fxq 'readonly PROJECT_NAME="DotAss"' <<< "$entry" || return 0
        grep -Fxq "readonly VERSION=\"$remote_ver\"" <<< "$entry" || return 0
        LATEST_SHA=$sha
        LATEST_VERSION=$remote_ver
        LATEST_COMMIT_MESSAGE="DotAss $remote_ver · $sha"
        UPDATE_AVAILABLE=1
        log "[ОБНОВЛЕНИЕ] Доступно: $VERSION -> $remote_ver ($sha)"
    else
        UPDATE_AVAILABLE=0; LATEST_VERSION=""; LATEST_COMMIT_MESSAGE=""
    fi
}

run_update() {
    if RESHALA_NO_AUTOSTART=1 bash "$SCRIPT_DIR/install.sh" "${LATEST_VERSION:?}" "${LATEST_SHA:?}"; then
        log "Скрипт успешно обновлён до версии ${LATEST_VERSION}."
        ok "Обновление завершено. Теперь у тебя версия ${LATEST_VERSION}."
        info "Перезапускаю DotAss, чтобы все модули подхватили новую версию..."
        sleep 2
        cd / || true
        exec "$INSTALL_PATH"
    else
        err "Не удалось обновить DotAss."
        return 1
    fi
}
