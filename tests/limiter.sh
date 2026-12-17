#!/bin/bash
set -euo pipefail
(( EUID != 0 )) || exit 1
cd "$(dirname "$0")/.."
SCRIPT_DIR=$PWD
root=$(mktemp -d)
trap 'rm -rf -- "$root"' EXIT
sed "s|/etc/hast/traffic_limiter|$root|g;s|/etc/systemd/system|$root|g" modules/local/traffic_limiter.sh > "$root/module"
source "$root/module"
echo 'IFACE="test0"' > "$root/ebpf_config.conf"
info() { :; }
err() { :; }
which() { echo "/usr/bin/$1"; }
dpkg() { echo 'Status: install ok installed'; }
apt-get() { return 1; }
sysctl() { touch "$root/policy"; }
ensure_dependency() { [[ $1 != "${missing:-}" ]]; }
systemctl() { return 1; }
sleep() { :; }
_tl_compile_bpf() { return 1; }
_tl_cleanup_old_system() { touch "$root/cleaned"; [[ ${1:-} == replacing ]]; }
errors=0
fail() { echo "FAIL: $*" >&2; (( ++errors )); }
_tl_ensure_ebpf_deps
[[ ! -e $root/policy ]] || fail 'changed kernel policy'
_tl_generate_ebpf_service_file > "$root/unit"
grep -q 'prog loadall' "$root/unit"
if grep -q 'unprivileged_bpf_disabled' "$root/unit"; then fail 'unit changes kernel policy'; fi
if missing=clang _tl_ensure_ebpf_deps; then fail 'ignored missing compiler'; fi
if _tl_ensure_engine_ready >/dev/null; then fail 'ignored failed compilation'; fi
[[ ! -e $root/cleaned ]] || fail 'removed rules before compilation'
echo previous > "$TL_SERVICE_PATH"
echo 'IFACE=""' > "$root/ebpf_config.conf"
if _tl_replace_service; then fail 'accepted missing interface'; fi
[[ ! -e $root/cleaned && $(cat "$TL_SERVICE_PATH") == previous ]] || fail 'lost prior service'
echo 'IFACE="test0"' > "$root/ebpf_config.conf"
mv() { return 1; }
if _tl_replace_service; then fail 'ignored failed unit replacement'; fi
unset -f mv
[[ ! -e $root/cleaned && $(cat "$TL_SERVICE_PATH") == previous ]] || fail 'cleanup before unit replacement'
_tl_replace_service
grep -q 'qdisc add dev test0' "$TL_SERVICE_PATH"
(( errors == 0 ))
echo 'PASS: preserve kernel policy and existing rules on preflight failure'
