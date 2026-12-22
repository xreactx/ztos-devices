#!/bin/sh
# Build the Qualcomm remote-processor helpers the OnePlus 6T needs for Wi-Fi,
# the modem and the audio DSP, which Arch Linux ARM does not package:
#   qmic       the QMI code generator rmtfs and pd-mapper's Makefiles may call
#   qrtr       libqrtr (static) and qrtr-lookup/qrtr-cfg for debugging; the
#              name service itself is in the kernel since 5.7
#   rmtfs      the modem's file system (modemst1/2, fsg, fsc partitions)
#   pd-mapper  protection domains: where the ADSP's and modem's services live
#   tqftpserv  the modem reads its configuration from us over QRTR TFTP
#   qbootctl   A/B slot control: marks each boot successful, or the bootloader
#              counts it as a failed try and gives up on the slot after 7
#   81voltd    the IMS data service: brings up the carrier's "ims" connection
#              when the modem asks for it, which VoLTE needs (postmarketOS)
#   hexagonrpcd  gives the sensor processor its settings and calibration files
#   ModemManager 1.24.2 (Arch's version) with upstream's fix for a
#              use-after-free in its netlink code (modemmanager/*.patch,
#              9317cbc4, not in a 1.24 release): it crashed now and then when
#              mobile data was connected again. Started instead of Arch's by
#              /usr/local/lib/ztos/modemmanager-start, only over Arch's 1.24.2.
# They are compiled from pinned commits in a throwaway Arch Linux
# ARM root (under qemu, in a user namespace: no sudo), and installed into
# this device's overlay under /usr/local, with their systemd units.
#
# usage: build-helpers.sh [alarm.tar.gz]   (default: ztOS's build/alarm.tar.gz)
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
ALARM=${1:-/work/upstream/build/alarm.tar.gz}
WORK=${HELPERS_WORK:-$HOME/.cache/ztos-helpers}
OVERLAY=$HERE/overlay

QMIC=4574736afce7
QRTR=29e36ae16438
RMTFS=b30a3eb38f9a
PD_MAPPER=34ae9570a7ab
TQFTPSERV=eb4b9a04ff92
QBOOTCTL=39a6e6daaf02
VOLTD=41925112e607
HEXAGONRPC=3702396f3ef6
MM=1.24.2

mkdir -p "$WORK"
cat > "$WORK/inner.sh" <<EOF
set -eu
R=$WORK/root
if [ ! -e \$R/.unpacked ]; then
	rm -rf \$R; mkdir -p \$R
	bsdtar -xpf "$ALARM" -C \$R
	touch \$R/.unpacked
fi
mount --bind \$R \$R
mount --rbind /dev \$R/dev
mount -t proc proc \$R/proc
mount -t tmpfs tmpfs \$R/tmp
cp "$HERE"/modemmanager/*.patch \$R/tmp/
rm -f \$R/etc/resolv.conf; cp -L /etc/resolv.conf \$R/etc/resolv.conf
ch() { chroot \$R /usr/bin/env -i PATH=/usr/local/sbin:/usr/local/bin:/usr/bin HOME=/root LANG=C.UTF-8 "\$@"; }
if [ ! -e \$R/.keyring ]; then
	ch pacman-key --init >/dev/null
	ch pacman-key --populate archlinuxarm >/dev/null
	touch \$R/.keyring
fi
ch pacman --disable-sandbox --noconfirm --needed -Syu base-devel git meson ninja xz zstd zlib systemd-libs modemmanager libqmi glib2-devel >/dev/null
cat > \$R/tmp/build.sh <<'IN'
set -eu
# in the environment, not on make's command line: the Makefiles add -lqrtr to them
export CFLAGS="-O2 -I/usr/local/include" LDFLAGS="-L/usr/local/lib"
rm -rf /out /src; mkdir -p /out /src; cd /src
get() { git clone -q https://github.com/linux-msm/\$1.git && git -C \$1 checkout -q \$2; }
get qmic $QMIC; get qrtr $QRTR; get rmtfs $RMTFS; get pd-mapper $PD_MAPPER; get tqftpserv $TQFTPSERV; get qbootctl $QBOOTCTL
cd /src/qmic && make -s prefix=/usr/local install
cd /src/qrtr && meson setup b --prefix=/usr/local -Ddefault_library=static >/dev/null && ninja -C b >/dev/null && ninja -C b install >/dev/null && DESTDIR=/out ninja -C b install >/dev/null
cd /src/rmtfs && make -s prefix=/usr/local && make -s prefix=/usr/local DESTDIR=/out install
cd /src/pd-mapper && make -s prefix=/usr/local && make -s prefix=/usr/local DESTDIR=/out install
cd /src/tqftpserv && meson setup b --prefix=/usr/local -Dsystemd-unit-prefix=/usr/local/lib/systemd/system >/dev/null && ninja -C b >/dev/null && DESTDIR=/out ninja -C b install >/dev/null
cd /src/qbootctl && meson setup b --prefix=/usr/local >/dev/null && ninja -C b >/dev/null && install -Dm755 b/qbootctl /out/usr/local/bin/qbootctl
git clone -q https://gitlab.postmarketos.org/modem/81voltd.git /src/81voltd && cd /src/81voltd && git checkout -q $VOLTD
PKG_CONFIG_PATH=/usr/local/lib/pkgconfig meson setup b --prefix=/usr/local >/dev/null && ninja -C b >/dev/null && install -Dm755 b/81voltd /out/usr/local/bin/81voltd
git clone -q https://github.com/linux-msm/hexagonrpc.git /src/hexagonrpc && cd /src/hexagonrpc && git checkout -q $HEXAGONRPC
LDFLAGS="\$LDFLAGS -Wl,-rpath,/usr/local/lib" meson setup b --prefix=/usr/local >/dev/null && ninja -C b >/dev/null
install -Dm755 b/hexagonrpcd/hexagonrpcd /out/usr/local/bin/hexagonrpcd; install -Dm755 b/libhexagonrpc/libhexagonrpc.so.0.5 /out/usr/local/lib/libhexagonrpc.so.0.5
git clone -q https://gitlab.freedesktop.org/mobile-broadband/ModemManager.git /src/ModemManager && cd /src/ModemManager && git checkout -q $MM
for p in /tmp/*.patch; do git apply "\$p"; done
meson setup b --prefix=/usr --libexecdir=lib --sbindir=bin --buildtype=plain -Dc_args=-O2 -Db_pie=true \\
	-Ddbus_policy_dir=/usr/share/dbus-1/system.d -Dpolkit=permissive -Dgtk_doc=false -Dintrospection=false \\
	-Dvapi=false -Dbash_completion=false -Dman=false -Dtests=false >/dev/null && ninja -C b src/ModemManager >/dev/null
install -Dm755 -s b/src/ModemManager /out/usr/local/sbin/ModemManager
IN
ch sh /tmp/build.sh
EOF
unshare --map-auto --map-root-user --mount --fork --pid sh "$WORK/inner.sh"

OUT=$WORK/root/out
mkdir -p "$OVERLAY/usr/local/bin" "$OVERLAY/etc/systemd/system"
for b in rmtfs pd-mapper tqftpserv qbootctl 81voltd qrtr-lookup qrtr-cfg hexagonrpcd; do
	f=$(find "$OUT" -type f -name "$b" | head -1)
	[ -n "$f" ] || { echo "no $b built" >&2; exit 1; }
	install -m755 "$f" "$OVERLAY/usr/local/bin/$b"
done
install -Dm755 "$OUT/usr/local/lib/libhexagonrpc.so.0.5" "$OVERLAY/usr/local/lib/libhexagonrpc.so.0.5"
install -Dm755 "$OUT/usr/local/sbin/ModemManager" "$OVERLAY/usr/local/sbin/ModemManager"
# the units, as the sources write them, with /usr/local paths
find "$OUT" -name '*.service' | while read -r u; do
	install -m644 "$u" "$OVERLAY/etc/systemd/system/$(basename "$u")"
done
for s in rmtfs pd-mapper; do
	[ -f "$OVERLAY/etc/systemd/system/$s.service" ] || sed "s|@prefix@|/usr/local|g" "$WORK/root/src/$s/$s.service.in" > "$OVERLAY/etc/systemd/system/$s.service"
done
# udev does not read /usr/local
mkdir -p "$OVERLAY/etc/udev/rules.d"
find "$OUT" -name '*.rules' -exec install -m644 {} "$OVERLAY/etc/udev/rules.d/" \;
sed -i 's|/usr/bin/|/usr/local/bin/|g' "$OVERLAY"/etc/systemd/system/*.service
echo "helpers in $OVERLAY: $(ls "$OVERLAY/usr/local/bin" | tr '\n' ' ')"
# not used here: rmtfs's directory mode (the 6T has modemst1/2, fsg and fsc
# partitions, which -P uses) and tqftpserv's persist copier (its script is not installed)
rm -f "$OVERLAY/etc/systemd/system/rmtfs-dir.service" "$OVERLAY/etc/systemd/system/tqftpserv-populate-readwrite.service"
