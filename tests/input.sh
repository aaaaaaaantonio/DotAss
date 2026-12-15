#!/bin/bash
set -eo pipefail
cd "$(dirname "$0")/.."
SCRIPT_DIR=$PWD
source modules/core/common.sh

errors=$(mktemp)
trap 'rm -f -- "$errors"' EXIT
failed=0
fail() {
    printf 'FAIL %s\n' "$1" >&2
    failed=1
}

check_line() {
    local reader=$1 scenario=$2 input=$3 expected=$4 actual rest
    {
        actual=$("$reader" prompt fallback 2>"$errors") || fail "$reader $scenario status"
        [[ $actual == "$expected" ]] || fail "$reader $scenario value"
        if ! IFS= read -r rest || [[ $rest != next ]]; then
            fail "$reader $scenario second line"
        fi
        if [[ $reader == ask_password ]]; then
            [[ -z $(cat "$errors") ]] || fail "$reader $scenario stderr"
        fi
    } <<< "$input"$'\nnext'
}

for reader in safe_read ask_password ask_non_empty; do
    check_line "$reader" backslash 'a\b' 'a\b'
    check_line "$reader" trailing "end\\" "end\\"
    check_line "$reader" dash-n -n -n
    check_line "$reader" dash-e -e -e
    status=0
    "$reader" prompt </dev/null >/dev/null 2>"$errors" || status=$?
    [[ $status == 130 ]] || fail "$reader EOF"
done

check_line safe_read trim '  choice  ' choice
check_line safe_read CRLF $'choice\r' choice
check_line safe_read default '' fallback
check_line safe_read empty-CRLF $'\r' fallback
check_line ask_password spaces '  sample  ' '  sample  '
check_line ask_password empty '' ''
exit "$failed"
