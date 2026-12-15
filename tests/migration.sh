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
test "$(bin/hast --version)" = "HAST v0.008"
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
test "$(bin/reshala --version)" = "HAST v0.008"
grep -Fxq 'TG_TOKEN="sample"' "$conf"
grep -Fxq 'DEBUG_MODE="on"' "$conf"
grep -Fxq 'TG_CHAT_ID=""' "$conf"
grep -Fxq '# saved' "$app/config/updater.conf"
grep -Fxq marker opt/.hast.*/previous/custom
test "$(stat -c %a "$conf")" = 600
version=$(grep '^readonly VERSION=' src/hast.sh | cut -d'"' -f2)
probe=$(sed -n "s/.*local remote_ver_cmd='\(.*\)'/\1/p" src/modules/skynet/menu.sh)
test "$(bash -c "${probe//\/opt/$root\/opt}")" = "$version"
bash src/install.sh "$version"
test "$(bin/reshala --version)" = "HAST v0.008"
grep -Fxq 'TG_TOKEN="sample"' "$conf"
echo unchanged > "$app/custom"
if bash src/install.sh "$version" deadbeef; then exit 1; fi
if bash src/install.sh "$version" 0000000000000000000000000000000000000000; then exit 1; fi
test -f "$app/custom"
if bash src/install.sh v0; then exit 1; fi
test -f "$app/custom"
sed -i 's/^readonly VERSION=.*/readonly VERSION="v0.009"/' src/hast.sh
bash src/install.sh v0.009
sed -i 's/^readonly VERSION=.*/readonly VERSION="v0.008"/' src/hast.sh
if bash src/install.sh; then exit 1; fi
grep -Fxq 'readonly VERSION="v0.009"' "$app/hast.sh"
sed -i 's/^readonly VERSION=.*/readonly VERSION="v0.009"/' src/hast.sh
echo unchanged > "$app/custom"
# Fail the last rename and check rollback.
mv() {
    if [[ "${!#}" == "$root/bin/hast" ]]; then return 1; fi
    command mv "$@"
}
export root
export -f mv
if bash src/install.sh; then exit 1; fi
test -f "$app/custom"
test -x bin/hast
test "$(stat -c %a "$conf")" = 600
(
    SCRIPT_DIR="$root/$app"
    source "$conf"
    [[ $INSTALLER_URL_RAW == https://raw.githubusercontent.com/aaaaaaaantonio/HAST/main/install.sh ]]
    source "$app/modules/core/self_update.sh"
    VERSION=v0.008
    remote=v0.009
    version=v0.009
    curl() {
        case "${!#}" in
            https://raw.githubusercontent.com/aaaaaaaantonio/HAST/main/hast.sh\?cb=*) sed "s/$version/$remote/g" "$app/hast.sh" ;;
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
echo 'PASS: fresh, migration, agent probe, update, mismatch, rollback'
