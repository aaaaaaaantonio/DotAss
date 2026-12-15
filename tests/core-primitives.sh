#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
SCRIPT_DIR=$PWD
export TRAP_STACK='result=unexpected'
source modules/core/common.sh
source modules/core/self_update.sh

fail() { echo "FAIL: $*" >&2; exit 1; }

validate_ip 0.0.0.0 || fail 'zero IPv4'
validate_ip 255.255.255.255 || fail 'maximum IPv4'
if validate_ip 256.0.0.1; then fail 'IPv4 overflow'; fi
if validate_ip 01.2.3.4; then fail 'IPv4 leading zero'; fi
for version in v0.009 V0.009 0.009; do
    [[ $(_self_update_normalize_version "$version") == 0.009 ]] || fail "$version"
done

trap - INT
[[ ${#TRAP_STACK[@]} == 0 ]] || fail 'inherited trap command'
push_trap "result='outer handler'"
outer=$(trap -p INT)
push_trap 'result=inner'
source modules/core/common.sh
kill -INT "$$"
[[ $result == inner ]] || fail 'inner INT'
pop_trap
[[ $(trap -p INT) == "$outer" ]] || fail 'quoted outer INT'
kill -INT "$$"
[[ $result == 'outer handler' ]] || fail 'outer INT'
pop_trap
[[ -z $(trap -p INT) ]] || fail 'default INT'

trap '' INT
ignored=$(trap -p INT)
push_trap 'result=unexpected'
pop_trap
[[ $(trap -p INT) == "$ignored" ]] || fail 'ignored INT'
echo 'Core primitives OK'
