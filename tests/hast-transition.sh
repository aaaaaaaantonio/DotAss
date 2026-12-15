#!/bin/bash
# Test the previous release and rollback in an unprivileged temporary tree.
set -euo pipefail
(( EUID != 0 )) || exit 1
cd "$(dirname "$0")/.."
root=$(mktemp -d)
trap 'rm -rf -- "$root"' EXIT
mkdir "$root"/{old,new,bin,etc,home}
git archive v0.007 | tar x -C "$root/old"
cp -R modules config hast.sh install.sh "$root/new/"
cd "$root"
export HOME="$root/home" root
for script in {old,new}/modules/core/deploy.sh; do
    sed -i -e 's/\$EUID == 0/1 == 1/' -e "s|/opt|$root/opt|g;s|/usr/local/bin|$root/bin|g;s|/etc/|$root/etc/|g" "$script"
done
bash old/modules/core/deploy.sh v0.007
[[ $(bin/dotass --version) == 'DotAss v0.007' ]]
mkdir etc/reshala
echo saved > etc/reshala/state
echo node > "$HOME/.reshala_fleet"
sed -i 's/^DEBUG_MODE=.*/DEBUG_MODE="on"/' opt/reshala/config/reshala.conf
mv() {
    if [[ "${!#}" == "$root/bin/hast" ]]; then return 1; fi
    command mv "$@"
}
export -f mv
if bash new/modules/core/deploy.sh v0.008; then exit 1; fi
[[ ! -L etc/reshala && ! -e opt/hast && ! -e etc/hast ]]
[[ $(bin/dotass --version) == 'DotAss v0.007' ]]
unset -f mv
bash new/modules/core/deploy.sh v0.008
[[ $(bin/hast --version) == 'HAST v0.008' ]]
[[ $(bin/dotass --version) == 'HAST v0.008' ]]
grep -Fxq 'DEBUG_MODE="on"' etc/hast/hast.conf
grep -Fxq saved etc/reshala/state
grep -Fxq node "$HOME/.reshala_fleet"
bash new/modules/core/deploy.sh v0.008
[[ $(bin/dotass --version) == 'HAST v0.008' ]]
echo 'PASS: DotAss v0.007 rollback, transition, legacy launcher and repeat install'
