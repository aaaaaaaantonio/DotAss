#!/bin/bash
# Called in a separate process so errors cannot be swallowed by a menu's if.
set -euo pipefail
[[ $EUID == 0 ]] || exit 1
src=$(cd "$(dirname "$0")/../.." && pwd -P)
dest=/opt/reshala
launcher=/usr/local/bin/dotass
mkdir -p /opt /usr/local/bin
exec 9>/opt/.dotass.lock
flock -n 9 || { echo "Установка уже выполняется." >&2; exit 1; }
[[ ! -L "$dest" && "$src" != "$dest" ]] || exit 1
work=$(mktemp -d /opt/.dotass.XXXXXXXX)
stage=$work/new
previous=$work/previous
wrapper=
committed=0
cleanup() {
    local rc=$?
    trap - EXIT
    if (( ! committed )) && [[ -d "$previous" || -f "$work/fresh" ]]; then
        if [[ -d "$dest" && ! -d "$stage" ]]; then
            mv -T "$dest" "$stage" || exit 1
        fi
        if [[ -d "$previous" ]]; then
            mv -T "$previous" "$dest" || { echo "Восстанови $previous вручную" >&2; exit 1; }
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
conf=config/reshala.conf
cd "$stage"
for f in reshala.sh install.sh modules/core/{common,menu_generator,self_update,deploy}.sh "$conf"; do
    [[ -s "$f" && ! -L "$f" ]] || { echo "Отсутствует $f" >&2; exit 1; }
    bash -n "$f"
done
grep -Fxq 'readonly REPO_OWNER="aaaaaaaantonio"' "$conf"
grep -Fxq 'readonly REPO_NAME="DotAss"' "$conf"
grep -Fxq 'readonly REPO_BRANCH="main"' "$conf"
grep -Fxq 'readonly PROJECT_NAME="DotAss"' reshala.sh
version=$(sed -n 's/^readonly VERSION="\([^"]*\)"$/\1/p' reshala.sh)
[[ $version =~ ^v[0-9]+[.][0-9]{3}$ && ( -z ${1:-} || $version == "$1" ) ]] || {
    echo "Версия архива изменилась. Повтори проверку обновлений." >&2; exit 1;
}
if [[ -e "$launcher" || -L "$launcher" ]]; then
    if [[ ! -d "$dest" || -L "$launcher" || ! -f "$launcher" ]] ||
       ! grep -Fxq 'exec /opt/reshala/reshala.sh "$@"' "$launcher"; then
        echo "Команда $launcher уже занята." >&2; exit 1
    fi
fi
if [[ -e "$dest" ]]; then
    [[ -s "$dest/reshala.sh" && -s "$dest/$conf" && ! -L "$dest/$conf" ]] || {
        echo "Неизвестная установка в $dest. Файлы оставлены на месте." >&2; exit 1;
    }
    if grep -q '^readonly PROJECT_NAME=' "$dest/reshala.sh"; then
        grep -Fxq 'readonly PROJECT_NAME="DotAss"' "$dest/reshala.sh" || {
            echo "Неизвестный проект в $dest" >&2; exit 1;
        }
        installed=$(sed -n 's/^readonly VERSION="\([^"]*\)"$/\1/p' "$dest/reshala.sh")
        [[ $installed =~ ^v[0-9]+[.][0-9]{3}$ ]] || exit 1
        if [[ $(printf '%s\n' "$installed" "$version" | sort -V | tail -1) != "$version" ]]; then
            echo "Понижение версии DotAss с $installed до $version запрещено." >&2
            exit 1
        fi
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
    ' "$dest/$conf" "$conf" > "$work/merged"
    mv "$work/merged" "$conf"
    if [[ -f "$dest/config/updater.conf" && ! -L "$dest/config/updater.conf" ]]; then
        cp "$dest/config/updater.conf" config/updater.conf
    fi
    [[ -s "$conf" ]]
    bash -n "$conf"
    echo "Перенос настроек в DotAss $version"
fi
chmod -R go-w .
chmod 600 "$conf" config/updater.conf
chmod 755 . reshala.sh
wrapper=$(mktemp "$launcher.XXXXXXXX")
cat > "$wrapper" <<'LAUNCH'
#!/bin/bash
if (( EUID )) && [[ ${1:-} != --version ]]; then
    exec sudo /opt/reshala/reshala.sh "$@"
fi
exec /opt/reshala/reshala.sh "$@"
LAUNCH
chmod 755 "$wrapper"
cd /opt
if [[ -d "$dest" ]]; then
    if [[ -f "$launcher" || -L "$launcher" ]]; then
        cp -a "$launcher" "$work/launcher"
    fi
    mv -T "$dest" "$previous"
else
    touch "$work/fresh"
fi
mv -T "$stage" "$dest"
mv -Tf "$wrapper" "$launcher"
committed=1
echo "DotAss $version установлен. Команда запуска: dotass"
