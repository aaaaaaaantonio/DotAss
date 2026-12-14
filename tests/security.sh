#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
SCRIPT_DIR=$PWD
root=$(mktemp -d)
trap 'rm -rf -- "$root"' EXIT
export HOME=$root
LOGFILE=$root/log
FLEET_DATABASE_FILE=$root/fleet
source modules/core/common.sh
source modules/skynet/db.sh
source modules/skynet/keys.sh
umask 000
init_logger
_secure_fleet
for f in "$LOGFILE" "$FLEET_DATABASE_FILE"; do
    [[ $(stat -c %a "$f") == 600 ]]
done
touch "$root/other"
ln -s "$root/other" "$root/link"
if _private_file "$root/link"; then exit 1; fi
[[ $(stat -c %a "$root/other") == 666 ]]
printf '%s\n' 'demo|user|host|22|key|old-value' > "$FLEET_DATABASE_FILE"
chmod 644 "$FLEET_DATABASE_FILE"
warn(){ :; }
ask_yes_no(){ return 1; }
if _secure_fleet; then exit 1; fi
grep -q 'old-value' "$FLEET_DATABASE_FILE"
[[ $(stat -c %a "$FLEET_DATABASE_FILE") == 600 ]]
ask_yes_no(){ return 0; }
_secure_fleet
grep -Fxq 'demo|user|host|22|key|' "$FLEET_DATABASE_FILE"
[[ $(stat -c %a "$FLEET_DATABASE_FILE") == 600 ]]
ssh(){ [[ "$*" == *StrictHostKeyChecking=yes* ]] || exit 1; return 1; }
ssh-copy-id(){ [[ "$*" == *StrictHostKeyChecking=ask* ]] || exit 1; touch "$root/asked"; }
ssh-keygen(){ exit 1; }
_deploy_key_to_host host 22 user key >/dev/null
test -f "$root/asked"
umask 077
if grep -En 'StrictHostKeyChecking=no|ssh-keygen -R|echo .*sudo -S' modules/skynet/*.sh; then exit 1; fi
echo 'PASS: private files, password purge consent, SSH host verification'

source modules/skynet/executor.sh
ssh(){ echo /tmp/dotass.AbC123456789; }
[[ $(_skynet_tempfile key 22 user@host) == /tmp/dotass.AbC123456789 ]]
ssh(){ echo unexpected; }
if _skynet_tempfile key 22 user@host; then exit 1; fi
curl(){
    while [[ $1 != -o ]]; do shift; done
    printf '%s\n' 'touch "$HOME/ran"' > "$2"
}
ask_yes_no(){ return 1; }
_dotass_review_script https://example.invalid/check >/dev/null
test ! -e "$HOME/ran"
ask_yes_no(){ return 0; }
if _dotass_review_script http://example.invalid/check; then exit 1; fi
test ! -e "$HOME/ran"
_dotass_review_script https://example.invalid/check >/dev/null
test -f "$HOME/ran"
echo 'PASS: private SSH temp path, HTTPS and explicit approval'
