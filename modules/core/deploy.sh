#!/bin/bash
# Called in a separate process so errors cannot be swallowed by a menu's if.
set -euo pipefail
[[ $EUID == 0 ]] || exit 1
src=$(cd "$(dirname "$0")/../.." && pwd -P)
dest=/opt/hast
launcher=/usr/local/bin/hast
legacy=/opt/reshala
etc=/etc/hast
oldetc=/etc/reshala
prior=$dest
prior_entry=hast.sh
prior_conf=config/hast.conf
legacy_link=0
etc_moved=0
etc_created=0
created_links=()
mkdir -p /opt /usr/local/bin
exec 9>/opt/.hast.lock
flock -n 9 || { echo "Установка уже выполняется." >&2; exit 1; }
[[ ! -L "$dest" && "$src" != "$dest" ]] || exit 1
if [[ -e "$legacy" || -L "$legacy" ]]; then
    if [[ -L "$legacy" ]]; then
        [[ $(readlink "$legacy") == "$dest" && -d "$dest" ]] || exit 1
    else
        [[ ! -e "$dest" && -d "$legacy" ]] || { echo "Конфликт каталогов установки." >&2; exit 1; }
        prior=$legacy
        prior_entry=reshala.sh
        prior_conf=config/reshala.conf
    fi
fi
[[ ! -L "$etc" ]] || exit 1
if [[ -L "$oldetc" ]]; then
    [[ $(readlink "$oldetc") == "$etc" ]] || exit 1
elif [[ -e "$oldetc" ]]; then
    [[ "$prior" == "$legacy" && -d "$oldetc" && ! -e "$etc" ]] || {
        echo "Конфликт каталогов настроек. Существующие данные не изменены." >&2; exit 1;
    }
fi
work=$(mktemp -d /opt/.hast.XXXXXXXX)
stage=$work/new
previous=$work/previous
wrapper=
committed=0
cleanup() {
    local rc=$?
    trap - EXIT
    if (( ! committed )); then
        for link in "${created_links[@]}"; do unlink "$link"; done
        if (( legacy_link )); then unlink "$legacy"; fi
        if (( etc_moved )); then
            [[ ! -L "$oldetc" ]] || unlink "$oldetc"
            mv -T "$etc" "$oldetc"
        elif (( etc_created )); then
            rmdir "$etc" || true
        fi
    fi
    if (( ! committed )) && [[ -d "$previous" || -f "$work/fresh" ]]; then
        if [[ -d "$dest" && ! -d "$stage" ]]; then
            mv -T "$dest" "$stage" || exit 1
        fi
        if [[ -d "$previous" ]]; then
            mv -T "$previous" "$prior" || { echo "Восстанови $previous вручную" >&2; exit 1; }
        fi
    fi
    [[ -z "$wrapper" ]] || rm -f -- "$wrapper"
    if [[ -d "$previous" ]]; then
        echo "Резервная копия: $previous"
    else
        rm -rf -- "$work"
    fi
    exit "$rc"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
mkdir "$stage"
for item in "$src"/*; do
    cp -R "$item" "$stage/"
done
conf=config/hast.conf
cd "$stage"
# Validate the startup and update paths before touching the live installation.
for f in hast.sh install.sh modules/core/{common,dependencies,menu_generator,self_update,deploy,state_scanner}.sh \
         modules/ui/{dashboard,widget_manager}.sh modules/utils/migrations.sh "$conf"; do
    [[ -f "$f" && -s "$f" && ! -L "$f" ]] || { echo "Отсутствует или повреждён $f" >&2; exit 1; }
    bash -n "$f"
done
grep -Fxq 'readonly REPO_OWNER="aaaaaaaantonio"' "$conf"
grep -Fxq 'readonly REPO_NAME="HAST"' "$conf"
grep -Fxq 'readonly REPO_BRANCH="main"' "$conf"
grep -Fxq 'readonly PROJECT_NAME="HAST"' hast.sh
version=$(sed -n 's/^readonly VERSION="\([^"]*\)"$/\1/p' hast.sh)
[[ $version =~ ^v[0-9]+[.][0-9]{3}$ && ( -z ${1:-} || $version == "$1" ) ]] || {
    echo "Версия архива изменилась. Повтори проверку обновлений." >&2; exit 1;
}
if [[ -e "$launcher" || -L "$launcher" ]]; then
    if [[ ! -d "$dest" || -L "$launcher" || ! -f "$launcher" ]] ||
       ! grep -Fxq 'exec /opt/hast/hast.sh "$@"' "$launcher"; then
        echo "Команда $launcher уже занята." >&2; exit 1
    fi
fi
if [[ -e "$prior" ]]; then
    [[ -s "$prior/$prior_entry" && -s "$prior/$prior_conf" && ! -L "$prior/$prior_conf" ]] || {
        echo "Неизвестная установка в $prior. Файлы оставлены на месте." >&2; exit 1;
    }
    [[ ! -L "$prior/$prior_entry" && ! -L "$prior/config" ]] || exit 1
    if grep -q '^readonly PROJECT_NAME=' "$prior/$prior_entry"; then
        expected=HAST
        [[ $prior != "$legacy" ]] || expected=DotAss
        grep -Fxq "readonly PROJECT_NAME=\"$expected\"" "$prior/$prior_entry" || {
            echo "Неизвестный проект в $prior" >&2; exit 1;
        }
        installed=$(sed -n 's/^readonly VERSION="\([^"]*\)"$/\1/p' "$prior/$prior_entry")
        [[ $installed =~ ^v[0-9]+[.][0-9]{3}$ ]] || exit 1
        if [[ $(printf '%s\n' "$installed" "$version" | sort -V | tail -1) != "$version" ]]; then
            echo "Понижение версии HAST с $installed до $version запрещено." >&2
            exit 1
        fi
    elif [[ $prior != "$legacy" ]] || ! grep -Eq '^readonly VERSION="v[0-9.]+"' "$prior/$prior_entry"; then
        echo "Неизвестный проект в $prior" >&2; exit 1
    fi
    # Import literal settings only. Never source the old shell configuration.
    awk '
    function key(s) { sub(/^readonly /,"",s); sub(/=.*/,"",s); return s }
    FILENAME==ARGV[1] {
        k=key($0)
        if (k ~ /^(SKYNET_|SPEEDTEST_|DASHBOARD_|TG_|F2B_|LAST_|ENABLED_WIDGETS$|DEBUG_MODE$|VPN_GATEWAY_MODULE_)/ &&
            $0 ~ /^(readonly )?[A-Z0-9_]+=("[^"$`\\]*"|[0-9]+)$/) old[k]=$0
        next
    }
    { k=key($0); print (k in old ? old[k] : $0) }
    ' "$prior/$prior_conf" "$conf" > "$work/merged"
    mv "$work/merged" "$conf"
    if [[ -f "$prior/config/updater.conf" && ! -L "$prior/config/updater.conf" ]]; then
        cp "$prior/config/updater.conf" config/updater.conf
    fi
    [[ -s "$conf" ]]
    bash -n "$conf"
    echo "Перенос настроек в HAST $version"
fi
chmod -R go-w .
chmod 600 "$conf" config/updater.conf
chmod 755 . hast.sh
wrapper=$(mktemp "$launcher.XXXXXXXX")
cat > "$wrapper" <<'LAUNCH'
#!/bin/bash
if (( EUID )) && [[ ${1:-} != --version ]]; then
    exec sudo /opt/hast/hast.sh "$@"
fi
exec /opt/hast/hast.sh "$@"
LAUNCH
chmod 755 "$wrapper"
cd /opt
if [[ -d "$oldetc" && ! -L "$oldetc" ]]; then
    mv -T "$oldetc" "$etc"
    etc_moved=1
    ln -sT "$etc" "$oldetc"
elif [[ ! -e "$etc" ]]; then
    mkdir -m 755 "$etc"
    etc_created=1
fi
for name in hast.conf updater.conf; do
    target="$dest/config/$name"
    if [[ -L "$etc/$name" && $(readlink "$etc/$name") == "$target" ]]; then continue; fi
    ln -sT "$target" "$etc/$name"
    created_links+=("$etc/$name")
done
if [[ "$prior" == "$legacy" || -L "$legacy" ]]; then
    ln -s hast.sh "$stage/reshala.sh"
    ln -s hast.conf "$stage/config/reshala.conf"
fi
if [[ -d "$prior" ]]; then
    if [[ -f "$launcher" || -L "$launcher" ]]; then
        cp -a "$launcher" "$work/launcher"
    fi
    mv -T "$prior" "$previous"
else
    touch "$work/fresh"
fi
mv -T "$stage" "$dest"
if [[ $prior == "$legacy" ]]; then
    ln -sT "$dest" "$legacy"
    legacy_link=1
fi
mv -Tf "$wrapper" "$launcher"
committed=1
echo "HAST $version установлен. Команда запуска: hast"
