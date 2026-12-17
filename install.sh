#!/bin/sh
# SPDX-License-Identifier: 0BSD
#
# Install the runit-curve files, service directories, rsv/svlog/runsvdir-user
# tools, and symbolic links into DESTDIR (ADR 0003, ADR 0017, ADR 0038).
set -eu

[ $# -eq 1 ] || { echo "usage: install.sh DESTDIR" >&2; exit 2; }
dest=$1
here=$(cd "$(dirname "$0")" && pwd)

install -dm755 \
	"$dest/usr/bin" \
	"$dest/usr/sbin" \
	"$dest/usr/share/man/man8" \
	"$dest/usr/share/licenses/runit-curve" \
	"$dest/etc/runit/runsvdir/default" \
	"$dest/etc/runit/runsvdir/single" \
	"$dest/etc/user-sv" \
	"$dest/etc/sv/mdevd/log" \
	"$dest/etc/sv/syslogd/log" \
	"$dest/etc/sv/klogd/log" \
	"$dest/var/log/sv"

install -m644 "$here/COPYING" "$dest/usr/share/licenses/runit-curve/COPYING"
install -m644 "$here/mdev.conf" "$dest/etc/mdev.conf"
install -m644 "$here/syslog.conf" "$dest/etc/syslog.conf"
install -m644 "$here/issue" "$dest/etc/issue"

install -m755 "$here/rsv" "$dest/usr/bin/rsv"
ln -sf rsv "$dest/usr/bin/svlog"
install -m755 "$here/runsvdir-user" "$dest/usr/bin/runsvdir-user"
install -m644 "$here/rsv.8" "$dest/usr/share/man/man8/rsv.8"
install -m644 "$here/svlog.8" "$dest/usr/share/man/man8/svlog.8"

for w in halt poweroff reboot shutdown; do
	install -m755 "$here/$w" "$dest/usr/sbin/$w"
	install -m644 "$here/$w.8" "$dest/usr/share/man/man8/$w.8"
done
ln -sf runit-init "$dest/usr/sbin/init"

install -m755 "$here/runit-1" "$dest/etc/runit/1"
install -m755 "$here/runit-2" "$dest/etc/runit/2"
install -m755 "$here/runit-3" "$dest/etc/runit/3"
install -m755 "$here/ctrlaltdel" "$dest/etc/runit/ctrlaltdel"
ln -sf /run/runit/stopit "$dest/etc/runit/stopit"
ln -sf /run/runit/reboot "$dest/etc/runit/reboot"

install -m755 "$here/sv-mdevd-run" "$dest/etc/sv/mdevd/run"
install -m755 "$here/sv-mdevd-check" "$dest/etc/sv/mdevd/check"
install -m755 "$here/sv-mdevd-log-run" "$dest/etc/sv/mdevd/log/run"
ln -sf /run/runit/supervise.mdevd "$dest/etc/sv/mdevd/supervise"
ln -sf /run/runit/supervise.mdevd-log "$dest/etc/sv/mdevd/log/supervise"

install -m755 "$here/sv-syslogd-run" "$dest/etc/sv/syslogd/run"
install -m755 "$here/sv-syslogd-log-run" "$dest/etc/sv/syslogd/log/run"
ln -sf /run/runit/supervise.syslogd "$dest/etc/sv/syslogd/supervise"
ln -sf /run/runit/supervise.syslogd-log "$dest/etc/sv/syslogd/log/supervise"

install -m755 "$here/sv-klogd-run" "$dest/etc/sv/klogd/run"
install -m755 "$here/sv-klogd-log-run" "$dest/etc/sv/klogd/log/run"
ln -sf /run/runit/supervise.klogd "$dest/etc/sv/klogd/supervise"
ln -sf /run/runit/supervise.klogd-log "$dest/etc/sv/klogd/log/supervise"

for n in 1 2 3 4 5 6; do
	svdir=$dest/etc/sv/getty-tty$n
	install -dm755 "$svdir"
	cat >"$svdir/run" <<EOF
#!/bin/sh
# SPDX-License-Identifier: 0BSD
# Description: Virtual console login prompt (tty$n)
[ -r ./conf ] && . ./conf
if [ -e /var/service/ly/run ] && [ ! -e /var/service/ly/down ]; then
	_ly_tty=tty1
	if [ -r /etc/sv/ly/conf ]; then
		_ly_tty=\$(. /etc/sv/ly/conf; printf '%s' "\${TTY:-tty1}")
	fi
	if [ "\$_ly_tty" = "tty$n" ]; then
		exec sleep 3600
	fi
fi
[ -c /dev/tty$n ] || { sleep 5; exit 1; }
exec /usr/sbin/getty 38400 tty$n linux
EOF
	cat >"$svdir/finish" <<EOF
#!/bin/sh
# SPDX-License-Identifier: 0BSD
exec /usr/sbin/utmpset -w tty$n
EOF
	chmod 755 "$svdir/run" "$svdir/finish"
	ln -sf "/run/runit/supervise.getty-tty$n" "$svdir/supervise"
done

svs0=$dest/etc/sv/getty-ttyS0
install -dm755 "$svs0"
cat >"$svs0/run" <<'EOF'
#!/bin/sh
# SPDX-License-Identifier: 0BSD
# Description: Serial console login prompt (ttyS0)
[ -r ./conf ] && . ./conf
[ -c /dev/ttyS0 ] || { sleep 5; exit 1; }
exec /usr/sbin/getty -L 115200 ttyS0 vt100
EOF
cat >"$svs0/finish" <<'EOF'
#!/bin/sh
# SPDX-License-Identifier: 0BSD
exec /usr/sbin/utmpset -w ttyS0
EOF
chmod 755 "$svs0/run" "$svs0/finish"
ln -sf /run/runit/supervise.getty-ttyS0 "$svs0/supervise"

for svc in mdevd syslogd klogd getty-tty1 getty-tty2 getty-tty3 getty-tty4 getty-tty5 getty-tty6; do
	ln -sf "/etc/sv/$svc" "$dest/etc/runit/runsvdir/default/$svc"
done
ln -sf /etc/sv/getty-tty1 "$dest/etc/runit/runsvdir/single/getty-tty1"

ln -sf default "$dest/etc/runit/runsvdir/current"
ln -sf /etc/runit/runsvdir/current "$dest/var/service"
ln -sf /var/service "$dest/service"
