#!/bin/bash
# Offline failure cases. Only the temporary deploy copy can write files.
set -euo pipefail
(( EUID != 0 )) || exit 1
cd "$(dirname "$0")/.."
root=$(mktemp -d)
trap 'rm -rf -- "$root"' EXIT
failures=0
fail() { echo "FAIL: $*" >&2; (( ++failures )); }
source modules/core/dependencies.sh
ensure_dependency() { [[ $1 != missing ]]; }
if ensure_dependencies missing present; then fail "lost dependency error"; fi

source modules/core/self_update.sh
REPO_OWNER=fixture REPO_NAME=HAST REPO_BRANCH=main VERSION=v0.008
log() { :; }
curl() {
    if [[ ${!#} == https://api.github.com/* ]]; then
        printf '%040d\n' 1
    else
        printf '%s\n' 'readonly PROJECT_NAME="HAST"' 'readonly VERSION="v0.009"'
        return "$status"
    fi
}
status=0
check_for_updates manual
[[ $UPDATE_AVAILABLE == 1 && $LATEST_VERSION == v0.009 && -n $LATEST_SHA ]] || {
    fail "successful update check did not establish the test state"
    exit 1
}
status=18
if check_for_updates manual; then fail "incomplete download"; fi
[[ $UPDATE_AVAILABLE == 0 ]] || fail "interrupted update check still reports an available update"
[[ -z $LATEST_SHA ]] || fail "interrupted update check left a stale SHA"
[[ -z $LATEST_VERSION ]] || fail "interrupted update check left a stale version"
[[ -n $UPDATE_ERROR ]] || fail "interrupted update check did not report an error"

mkdir "$root"/{src,etc,bin}
cp -R modules config hast.sh install.sh "$root/src/"
cd "$root"
deploy=src/modules/core/deploy.sh
sed -i -e 's/\$EUID == 0/1 == 1/' -e "s|/opt|$root/opt|g;s|/usr/local/bin|$root/bin|g;s|/etc/|$root/etc/|g" "$deploy"
bash "$deploy"
before=$(bin/hast --version)
echo marker > opt/hast/local-data
reject() {
    if bash "$deploy" >log 2>&1; then fail "$1 accepted"; fi
    [[ $(bin/hast --version) == "$before" && -f opt/hast/local-data ]] || fail "$1 changed installation"
}
(
    exec 8>opt/.hast.lock
    flock -n 8
    if bash "$deploy" >log 2>&1; then exit 1; fi
    grep -q 'Установка уже выполняется' log
)
cp() {
    if [[ ${!#} == "$root"/opt/.hast.*/new/ ]]; then
        echo 'simulated write failure' >&2
        return 1
    fi
    command cp "$@"
}
export root
export -f cp
reject "failed copy"
grep -Fq 'simulated write failure' log
unset -f cp
mv src/modules/ui/dashboard.sh dashboard
reject "missing dashboard"
grep -Fq 'modules/ui/dashboard.sh' log
mv dashboard src/modules/ui/dashboard.sh
echo 'if then' >> src/modules/core/dependencies.sh
reject "broken dependency module"
grep -Fq 'modules/core/dependencies.sh' log
(( failures == 0 ))
echo 'PASS: dependency errors, partial download, lock and incomplete deployment'
