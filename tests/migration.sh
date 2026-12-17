#!/bin/bash
# Non-root, offline integration test. Rewrite only the disposable checkout.
set -euo pipefail
(( EUID != 0 )) || { echo "Run without sudo"; exit 1; }
cd "$(dirname "$0")/.."
root=$(mktemp -d)
trap 'rm -rf -- "$root"' EXIT
mkdir "$root/etc" "$root/src" "$root/bin"
cp -R config modules hast.sh install.sh "$root/src/"
if git cat-file -e 87df7e7:config/reshala.conf 2>/dev/null; then
    git show 87df7e7:config/reshala.conf > "$root/legacy.conf"
    git show 87df7e7:reshala.sh > "$root/legacy.sh"
fi
cd "$root"
sed -i -e 's/\$EUID == 0/1 == 1/' -e "s|/etc/|$root/etc/|g;s|/opt|$root/opt|g;s|/usr/local/bin|$root/bin|g" src/{install.sh,modules/core/deploy.sh}
export RESHALA_NO_AUTOSTART=1
export test_sha=1234567890123456789012345678901234567890
curl() {
    case ${fault:-} in
        offline) return 6 ;;
        interrupted|corrupt)
            if [[ ${!#} != https://api.github.com/* ]]; then
                printf 'incomplete' > "${!#}"
                [[ $fault == corrupt ]] || return 18
                return 0
            fi ;;
    esac
    if [[ "${!#}" == https://api.github.com/* ]]; then echo "$test_sha"; return; fi
    [[ "$*" == *"https://github.com/aaaaaaaantonio/HAST/archive/$test_sha.tar.gz"* ]] || return 1
    tar --transform="s,^src,HAST-$test_sha," -czf "${!#}" src
}
export -f curl
echo unrelated > bin/hast
if bash src/install.sh; then exit 1; fi
grep -Fxq unrelated bin/hast
rm bin/hast
bash src/install.sh
app=opt/hast
conf=$app/config/hast.conf
test -x bin/hast
test -x "$app/hast.sh"
test ! -e bin/reshala
version=$(sed -n 's/^readonly VERSION="\([^"]*\)"$/\1/p' src/hast.sh)
[[ $version =~ ^v[0-9]+[.][0-9]{3}$ ]]
test "$(bin/hast --version)" = "HAST $version"
if [[ -f legacy.conf ]]; then
    rm bin/hast etc/hast/{hast,updater}.conf
    rmdir etc/hast
    mv opt/hast opt/reshala
    mkdir etc/reshala
    echo saved > etc/reshala/sample
    mv legacy.conf opt/reshala/config/reshala.conf
    mv legacy.sh opt/reshala/reshala.sh
    rm opt/reshala/hast.sh opt/reshala/config/hast.conf
    ln -s "$root/opt/reshala/reshala.sh" bin/reshala
    conf=opt/reshala/config/reshala.conf
    app=opt/reshala
else
    ln -s "$root/$app/hast.sh" bin/reshala
fi
sed -i 's/REPO_NAME="HAST"/REPO_NAME="Legacy"/;s/REPO_OWNER=".*"/REPO_OWNER="old"/;s/TG_TOKEN=""/TG_TOKEN="sample"/;s/DEBUG_MODE="off"/DEBUG_MODE="on"/' "$conf"
echo '# saved' >> "$app/config/updater.conf"
echo 'TG_CHAT_ID="$(touch /never-run)"' >> "$conf"
echo marker > "$app/custom"
fixture="$root/custom-widget.sh"
marker="$root/widget-executed"
printf 'touch %q\n' "$marker" > "$fixture"
mkdir -p "$app/plugins/dashboard_widgets"
cp "$fixture" "$app/plugins/dashboard_widgets/custom.sh"
bash src/install.sh
if [[ $app == opt/reshala ]]; then
    grep -Fxq saved etc/hast/sample
    grep -Fxq saved etc/reshala/sample
fi
app=opt/hast
conf=$app/config/hast.conf
cmp "$conf" etc/hast/hast.conf
grep -Fxq 'readonly REPO_OWNER="aaaaaaaantonio"' "$conf"
grep -Fxq 'readonly REPO_NAME="HAST"' "$conf"
test "$(bin/reshala --version)" = "HAST $version"
grep -Fxq 'TG_TOKEN="sample"' "$conf"
grep -Fxq 'DEBUG_MODE="on"' "$conf"
grep -Fxq 'TG_CHAT_ID=""' "$conf"
grep -Fxq '# saved' "$app/config/updater.conf"
grep -Fxq marker opt/.hast.*/previous/custom
cmp "$fixture" opt/.hast.*/previous/plugins/dashboard_widgets/custom.sh
[[ ! -e $marker ]]
test "$(stat -c %a "$conf")" = 600
probe=$(sed -n "s/.*local remote_ver_cmd='\(.*\)'/\1/p" src/modules/skynet/menu.sh)
test "$(bash -c "${probe//\/opt/$root\/opt}")" = "$version"
bash src/install.sh "$version"
test "$(bin/reshala --version)" = "HAST $version"
grep -Fxq 'TG_TOKEN="sample"' "$conf"
echo unchanged > "$app/custom"
for scenario in offline interrupted corrupt; do
    if fault=$scenario bash src/install.sh; then exit 1; fi
    grep -Fxq unchanged "$app/custom"
    [[ $(bin/hast --version) == "HAST $version" ]]
done
if bash src/install.sh "$version" deadbeef; then exit 1; fi
if bash src/install.sh "$version" 0000000000000000000000000000000000000000; then exit 1; fi
test -f "$app/custom"
if bash src/install.sh v0; then exit 1; fi
test -f "$app/custom"
major=${version%.*}
next="v$((10#${major#v} + 1)).000"
sed -i "s/^readonly VERSION=.*/readonly VERSION=\"$next\"/" src/hast.sh
install_output=$(bash src/install.sh "$next")
printf '%s\n' "$install_output"
previous=$(sed -n 's/^Резервная копия: //p' <<< "$install_output")
[[ $previous == "$root"/opt/.hast.*/previous && -d $previous ]]
sed -i "s/^readonly VERSION=.*/readonly VERSION=\"$version\"/" src/hast.sh
if bash src/install.sh; then exit 1; fi
[[ $(bin/hast --version) == "HAST $next" ]]
sed -i "s/^readonly VERSION=.*/readonly VERSION=\"$next\"/" src/hast.sh
echo unchanged > "$app/custom"
# Fail each rename independently and check rollback.
cp "$conf" before.conf
cp bin/hast before.launcher
readlink etc/hast/hast.conf > before.link
mv() {
    local source=${@: -2:1} target=${!#}
    if [[ -e "$root/rename-fault-reached" ]]; then
        command mv "$@"
        return $?
    fi
    case "${rename_fault:-}" in
        save) [[ $source == "$root/opt/hast" && $target == */previous ]] || { command mv "$@"; return $?; } ;;
        replace) [[ $source == */new && $target == "$root/opt/hast" ]] || { command mv "$@"; return $?; } ;;
        launcher) [[ $target == "$root/bin/hast" ]] || { command mv "$@"; return $?; } ;;
        *) command mv "$@"; return $? ;;
    esac
    printf '%s\n' "$rename_fault" > "$root/rename-fault-reached"
    return 1
}
export root
export -f mv
for rename_fault in save replace launcher; do
    rm -f rename-fault-reached
    if rename_fault=$rename_fault bash src/install.sh; then
        printf 'FAIL: expected rename failure at %s\n' "$rename_fault" >&2
        exit 1
    fi
    grep -Fxq "$rename_fault" rename-fault-reached
    grep -Fxq unchanged "$app/custom"
    [[ $(bin/hast --version) == "HAST $next" ]]
    cmp before.conf "$conf"
    cmp before.conf etc/hast/hast.conf
    cmp before.launcher bin/hast
    [[ $(readlink etc/hast/hast.conf) == "$(cat before.link)" ]]
    test "$(stat -c %a "$conf")" = 600
done
unset -f mv
# Simulate a partial write in the first staged copy, before any live rename.
find opt -maxdepth 1 -name '.hast.*' -print | sort > before.staging
cp() {
    local target=${!#}
    if [[ $target == "$root"/opt/.hast.*/new/ ]]; then
        printf 'partial data\n' > "${target}partial-copy"
        printf 'simulated ENOSPC during staging\n' >&2
        return 1
    fi
    command cp "$@"
}
export -f cp
if bash src/install.sh > staging-failure.log 2>&1; then
    printf 'FAIL: expected staging copy failure\n' >&2
    exit 1
fi
unset -f cp
grep -Fxq 'simulated ENOSPC during staging' staging-failure.log
find opt -maxdepth 1 -name '.hast.*' -print | sort > after.staging
cmp before.staging after.staging
[[ $(bin/hast --version) == "HAST $next" ]]
cmp before.conf "$conf"
cmp before.launcher bin/hast
[[ $(readlink etc/hast/hast.conf) == "$(cat before.link)" ]]
test "$(stat -c %a "$conf")" = 600
grep -Fxq unchanged "$app/custom"
echo 'PASS: simulated ENOSPC preserves the live installation and removes partial staging'
(
    SCRIPT_DIR="$root/$app"
    source "$conf"
    [[ $INSTALLER_URL_RAW == https://raw.githubusercontent.com/aaaaaaaantonio/HAST/main/install.sh ]]
    source "$app/modules/core/self_update.sh"
    VERSION=$version
    remote=$next
    curl() {
        case "${!#}" in
            https://raw.githubusercontent.com/aaaaaaaantonio/HAST/main/hast.sh\?cb=*) cat "$app/hast.sh" ;;
            https://api.github.com/repos/aaaaaaaantonio/HAST/commits/main) echo "$test_sha" ;;
            https://raw.githubusercontent.com/aaaaaaaantonio/HAST/"$test_sha"/hast.sh) cat "$app/hast.sh" ;;
            *) return 1 ;;
        esac
    }
    debug_log() { :; }
    log() { :; }

    _self_update_is_remote_newer v0.009 v0.010
    check_for_updates
    [[ $UPDATE_AVAILABLE == 1 && $LATEST_VERSION == "$remote" && $LATEST_SHA == "$test_sha" ]]
)
# Simulate a first-launch failure after commit and perform the documented manual return.
printf '#!/bin/bash\nexit 42\n' > "$app/hast.sh"
launch_status=0
bin/hast --version || launch_status=$?
[[ $launch_status == 42 ]]
mv -T "$app" opt/failed-hast
mv -T "$previous" "$app"
cp -a "${previous%/previous}/launcher" bin/hast
[[ $(bin/hast --version) == "HAST $version" ]]
cmp "$conf" etc/hast/hast.conf
grep -Fxq 'TG_TOKEN="sample"' "$conf"
test "$(stat -c %a "$conf")" = 600
echo 'PASS: fresh, migration, update, backup, automatic and manual rollback'
