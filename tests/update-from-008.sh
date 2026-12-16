#!/bin/bash
# Run the published updater against a local candidate without network or sudo.
set -euo pipefail
(( EUID != 0 )) || exit 1
cd "$(dirname "$0")/.."
root=$(mktemp -d)
trap 'rm -rf -- "$root"' EXIT
mkdir "$root"/{old,src,etc,bin}
git archive v0.008 | tar x -C "$root/old"
cp -R modules config hast.sh install.sh "$root/src/"
cd "$root"
export root
for f in {old,src}/{install.sh,modules/core/deploy.sh}; do
    sed -i -e 's/\$EUID == 0/1 == 1/' -e "s|/etc/|$root/etc/|g;s|/opt|$root/opt|g;s|/usr/local/bin|$root/bin|g" "$f"
done
bash old/modules/core/deploy.sh v0.008
[[ $(bin/hast --version) == 'HAST v0.008' ]]
sed -i 's/^DEBUG_MODE=.*/DEBUG_MODE="on"/' opt/hast/config/hast.conf
sed -i 's/^readonly VERSION="v0.008"$/readonly VERSION="v0.009"/' src/hast.sh
target=$(sed -n 's/^readonly VERSION="\([^"]*\)"$/\1/p' src/hast.sh)
export fixture_sha=1234567890123456789012345678901234567890
curl() {
    case "${!#}" in
        https://api.github.com/repos/aaaaaaaantonio/HAST/commits/main) echo "$fixture_sha" ;;
        https://raw.githubusercontent.com/aaaaaaaantonio/HAST/"$fixture_sha"/hast.sh) cat "$root/src/hast.sh" ;;
        */source.tar.gz)
            [[ "$*" == *"https://github.com/aaaaaaaantonio/HAST/archive/$fixture_sha.tar.gz"* ]] || return 1
            tar --transform="s,^src,HAST-$fixture_sha," -czf "${!#}" -C "$root" src ;;
        *) return 1 ;;
    esac
}
export -f curl
# Replace only the interactive restart with a version probe.
printf '%s\n' '#!/bin/bash' 'exec "$root/bin/hast" --version' > restart
chmod +x restart
(
    SCRIPT_DIR="$root/opt/hast"
    INSTALL_PATH="$root/restart"
    VERSION=v0.008 REPO_OWNER=aaaaaaaantonio REPO_NAME=HAST REPO_BRANCH=main
    source "$SCRIPT_DIR/modules/core/self_update.sh"
    log() { :; }
    ok() { :; }
    info() { :; }
    err() { echo "$*" >&2; }
    check_for_updates manual
    [[ $UPDATE_AVAILABLE == 1 && $LATEST_VERSION == "$target" && $LATEST_SHA == "$fixture_sha" ]]
    run_update
) > result
[[ $(tail -1 result) == "HAST $target" ]]
grep -Fxq 'DEBUG_MODE="on"' etc/hast/hast.conf
[[ -L etc/hast/hast.conf ]]
cmp old/hast.sh opt/.hast.*/previous/hast.sh
echo "PASS: published v0.008 updater to $target, restart, settings and backup"
