#!/bin/sh
# SPDX-License-Identifier: 0BSD
#
# Fake-sysfs unit test for reset_usb_audio_devices in runit-1 (stage-1 USB
# audio re-enumeration / warm-reboot replug emulation).
set -eu

here=$(cd "$(dirname "$0")" && pwd)
stage1=${1:-$here/../runit-1}
tmp=$(mktemp -d)
trap 'chmod -R u+w "$tmp" 2>/dev/null; rm -rf "$tmp"' EXIT INT TERM

fail=0
pass=0
ok() {
	pass=$((pass + 1))
	printf 'ok %s - %s\n' "$pass" "$1"
}
bad() {
	fail=$((fail + 1))
	printf 'not ok - %s\n' "$1"
}
# eq LABEL ACTUAL EXPECTED
eq() {
	if [ "$2" = "$3" ]; then ok "$1"; else bad "$1 (got '$2', want '$3')"; fi
}
# has LABEL PATTERN FILE
has() {
	if grep -q -- "$2" "$3"; then ok "$1"; else bad "$1 (no '$2' in $3)"; fi
}
val() {
	cat "$1" 2>/dev/null || :
}

# Pull msg() and reset_usb_audio_devices() out of runit-1 without running
# the rest of stage 1.
awk '
	/^msg\(\) \{$/ || /^reset_usb_audio_devices\(\) \{$/ { on = 1 }
	on { print }
	on && /^\}$/ { on = 0 }
' "$stage1" >"$tmp/funcs.sh"
grep -q '^reset_usb_audio_devices() {$' "$tmp/funcs.sh" || {
	echo "reset_usb_audio_devices not found in $stage1" >&2
	exit 1
}
# shellcheck disable=SC1091
. "$tmp/funcs.sh"

# mk_dev ROOT NAME PORTDIR IFCLASS...: fake USB device with a hub port link.
mk_dev() {
	_root=$1 _name=$2 _port=$3
	shift 3
	mkdir -p "$_root/devices/$_name" "$_port"
	printf '1\n' >"$_root/devices/$_name/authorized"
	printf 'x\n' >"$_port/disable"
	ln -s "$_port" "$_root/devices/$_name/port"
	_n=0
	for _cls in "$@"; do
		mkdir -p "$_root/devices/$_name/$_name:1.$_n"
		printf '%s\n' "$_cls" >"$_root/devices/$_name/$_name:1.$_n/bInterfaceClass"
		_n=$((_n + 1))
	done
	ln -s "../devices/$_name" "$_root/bus/$_name"
}
mk_card() {
	mkdir -p "$1/devices/$2/$2:1.0/sound/card$3/controlC$3"
}

setup() {
	r=$tmp/$1
	mkdir -p "$r/bus" "$r/hub"
	# root hub (skipped by name), Wave:3-like audio device, NEMESIS-like
	# webcam with audio on interface 2, HID keyboard, audio+storage combo.
	mkdir -p "$r/devices/usb3/3-0:1.0"
	printf '09\n' >"$r/devices/usb3/3-0:1.0/bInterfaceClass"
	printf '1\n' >"$r/devices/usb3/authorized"
	ln -s ../devices/usb3 "$r/bus/usb3"
	ln -s "../devices/usb3/3-0:1.0" "$r/bus/3-0:1.0"
	mk_dev "$r" 3-3 "$r/hub/usb3-port3" 01 01 01 ff fe
	mk_card "$r" 3-3 2
	mk_dev "$r" 1-2 "$r/hub/usb1-port2" 0e 0e 01
	mkdir -p "$r/devices/1-2/1-2:1.2/sound/card3/controlC3"
	mk_dev "$r" 1-4 "$r/hub/usb1-port4" 03 03
	mk_dev "$r" 2-1.3 "$r/hub/2-1-port3" 01 08
	mk_card "$r" 2-1.3 4
	printf 'root=UUID=x rw quiet\n' >"$r/cmdline"
}

run() {
	USB_AUDIO_RESET_SYS_USB=$r/bus \
	USB_AUDIO_RESET_PROC_CMDLINE=$r/cmdline \
	USB_AUDIO_RESET_OFF_TENTHS=0 \
	USB_AUDIO_RESET_SETTLE_TENTHS=${SETTLE:-3} \
		reset_usb_audio_devices >"$r/log" 2>&1
}

# 1. default: audio devices power-cycled through port/disable (ends at 0),
#    non-audio and storage composites untouched, return 0.
setup t1
rc=0
run || rc=$?
eq "default run returns 0" "$rc" 0
eq "Wave:3 port disable written back to 0" "$(val "$r/hub/usb3-port3/disable")" 0
eq "webcam audio port disable written back to 0" "$(val "$r/hub/usb1-port2/disable")" 0
eq "keyboard port untouched" "$(val "$r/hub/usb1-port4/disable")" x
eq "audio+storage composite port untouched" "$(val "$r/hub/2-1-port3/disable")" x
has "storage composite skip logged" "2-1.3 also exposes mass storage" "$r/log"
has "Wave:3 power-cycle logged" "power-cycled USB audio device 3-3 via port disable" "$r/log"
has "settled message logged" "USB audio devices re-enumerated after" "$r/log"
eq "authorized untouched on port path" "$(val "$r/devices/3-3/authorized")" 1

# 2. port/disable not writable: fall back to authorized 0 -> 1.
setup t2
chmod a-w "$r/hub/usb3-port3/disable"
printf '1\n' >"$r/devices/3-3/authorized"
rc=0
run || rc=$?
eq "fallback run returns 0" "$rc" 0
eq "fallback re-authorized (ends at 1)" "$(val "$r/devices/3-3/authorized")" 1
has "fallback logged" "re-authorized USB audio device 3-3" "$r/log"
eq "read-only port file unchanged" "$(val "$r/hub/usb3-port3/disable")" x

# 3. kernel cmdline opt-out: nothing touched, return 1.
for v in 0 off no false; do
	setup "t3$v"
	printf 'root=UUID=x curve.usb_audio_reset=%s rw\n' "$v" >"$r/cmdline"
	rc=0
	run || rc=$?
	eq "opt-out curve.usb_audio_reset=$v returns 1" "$rc" 1
	eq "opt-out $v leaves Wave:3 port untouched" "$(val "$r/hub/usb3-port3/disable")" x
	has "opt-out $v logged" "re-enumeration disabled" "$r/log"
done
setup t3on
printf 'root=UUID=x curve.usb_audio_reset=1\n' >"$r/cmdline"
rc=0
run || rc=$?
eq "curve.usb_audio_reset=1 returns 0" "$rc" 0
eq "curve.usb_audio_reset=1 still resets" "$(val "$r/hub/usb3-port3/disable")" 0

# 4. no audio devices: return 1 so stage 1 skips the third coldplug.
setup t4
rm -rf "$r/bus/3-3" "$r/bus/1-2" "$r/bus/2-1.3"
rc=0
run || rc=$?
eq "no audio devices returns 1" "$rc" 1
eq "no audio devices: quiet log" "$(val "$r/log")" ""

# 5. device does not come back with an ALSA card: bounded settle warns.
setup t5
rm -rf "$r/devices/3-3/3-3:1.0/sound"
SETTLE=2
rc=0
run || rc=$?
SETTLE=3
eq "unsettled run still returns 0" "$rc" 0
has "unsettled warning logged" "not settled after 200 ms" "$r/log"

# 6. ordering: during the off window the port is disabled (1) and the
#    deauthorized fallback device reads 0; both are restored afterwards.
#    sleep is shadowed by a shell function that snapshots sysfs state.
setup t6
chmod a-w "$r/hub/usb1-port2/disable"
# shellcheck disable=SC2317
sleep() {
	printf '%s %s\n' "$(val "$r/hub/usb3-port3/disable")" \
		"$(val "$r/devices/1-2/authorized")" >>"$r/snap"
}
rc=0
USB_AUDIO_RESET_SYS_USB=$r/bus \
USB_AUDIO_RESET_PROC_CMDLINE=$r/cmdline \
USB_AUDIO_RESET_OFF_TENTHS=2 \
USB_AUDIO_RESET_SETTLE_TENTHS=4 \
	reset_usb_audio_devices >"$r/log" 2>&1 || rc=$?
unset -f sleep
eq "ordered run returns 0" "$rc" 0
eq "off window: port disabled and fallback deauthorized" "$(sed -n 1p "$r/snap")" "1 0"
eq "off window lasts OFF_TENTHS ticks" "$(wc -l <"$r/snap" | tr -d ' ')" 2
eq "after: port re-enabled" "$(val "$r/hub/usb3-port3/disable")" 0
eq "after: fallback re-authorized" "$(val "$r/devices/1-2/authorized")" 1

# 7. stage-1 wiring: called between coldplug pass 2 and the mdevd kill,
#    followed by a conditional third coldplug barrier.
order=$(awk '
	/coldplug pass 2/ { p2 = NR }
	/^\t\tif reset_usb_audio_devices; then$/ { r = NR }
	/coldplug pass 3/ { p3 = NR }
	/kill -TERM "\$mpid"/ { k = NR }
	END { print (p2 && r && p3 && k && p2 < r && r < p3 && p3 < k) ? "ok" : "bad" }
' "$stage1")
eq "runit-1 wiring: pass 2 < reset < pass 3 < mdevd kill" "$order" ok

printf '1..%s\n' "$((pass + fail))"
if [ "$fail" -ne 0 ]; then
	printf '%s test(s) failed\n' "$fail"
	exit 1
fi
printf 'all %s tests passed\n' "$pass"
