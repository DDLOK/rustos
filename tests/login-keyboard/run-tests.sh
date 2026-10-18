#!/usr/bin/env bash
# shellcheck disable=SC2034  # "out" is read inside the eval strings
# Tests for rustos-login-keyboard on a fake /etc (no SDDM needed).   bash tests/login-keyboard/run-tests.sh
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
TOOL=$HERE/../../overlay/airootfs/usr/local/bin/rustos-login-keyboard
SHIPPED=$HERE/../../overlay/airootfs/etc/sddm.conf.d/rustos-touch.conf
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
P=0; F=0
chk() { if eval "$2"; then P=$((P + 1)); else F=$((F + 1)); echo "  FAIL: $1"; fi; }
run() { RUSTOS_LOGINKB_ROOT=$T RUSTOS_LOGINKB_ARCH=${ARCH:-x86_64} RUSTOS_LOGINKB_TOUCH=${TOUCH:-0} bash "$TOOL" "$@"; }
D=$T/etc/sddm.conf.d/zz-rustos-login-keyboard.conf
echo "rustos-login-keyboard tests"

chk "shipped config turns the keyboard off" "grep -qx 'InputMethod=' '$SHIPPED'"
TOUCH=0 run boot;  chk "laptop without touchscreen: no keyboard" "[ ! -e '$D' ]"
out=$(TOUCH=0 run status); chk "status says off" "grep -q 'off (no touchscreen)' <<<\"\$out\""
TOUCH=1 run boot;  chk "touchscreen: keyboard on" "grep -qx 'InputMethod=qtvirtualkeyboard' '$D'"
TOUCH=0 run boot;  chk "touchscreen gone: keyboard off again" "[ ! -e '$D' ]"
ARCH=aarch64 TOUCH=0 run boot; chk "iPad / ARM edition: keyboard on" "[ -e '$D' ]"
TOUCH=1 run off >/dev/null; chk "off by hand wins over a touchscreen" "[ ! -e '$D' ]"
TOUCH=1 run boot;  chk "off stays off after a restart" "[ ! -e '$D' ]"
TOUCH=0 run on >/dev/null;  chk "on by hand without touchscreen" "[ -e '$D' ]"
TOUCH=0 run auto >/dev/null; chk "back to auto" "[ ! -e '$D' ] && [ \"\$(cat '$T/etc/rustos/login-keyboard')\" = auto ]"
out=$(run bogus 2>&1); chk "bad option is refused" "grep -q 'Use:' <<<\"\$out\""
echo "$P passed, $F failed"
[ "$F" = 0 ]
