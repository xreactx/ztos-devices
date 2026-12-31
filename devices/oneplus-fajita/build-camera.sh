#!/bin/sh
# Build the 6T's cameras into this device's overlay:
#   libcamera  0.7.2 with libcamera/*.patch (the 6T's sensors: the imx519 rear
#              camera, and the imx371 front camera's Quad Bayer readout),
#              its simple pipeline and IPA, and the `cam` tool; Arch Linux
#              ARM's libcamera is another version and has neither sensor
#   ztcamera   the GSI's Camera app built again against it: the GSI's own is
#              built without libcamera, and finds no camera on the 6T
# They are compiled inside the ztOS GSI the image is made from (under qemu,
# in a user namespace: no sudo), so that ztcamera links the same libraries
# the phone has; libcamera goes to /usr/local (found through
# /etc/ld.so.conf.d/ztos-local.conf), ztcamera over the GSI's.
#
# Run it again after each new GSI, before ztConflo builds the 6T's image.
#
# usage: build-camera.sh [ztos-gsi.tar.zst [ztOSMobile checkout]]
#        (default: /work/upstream/build/ztos/gsi/ztos-gsi-*-aarch64.tar.zst, /work/upstream)
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=${2:-/work/upstream}
GSI=${1:-$(ls "$SRC"/build/ztos/gsi/ztos-gsi-*-aarch64.tar.zst | tail -1)}
WORK=${HELPERS_WORK:-$HOME/.cache/ztos-helpers}
OVERLAY=$HERE/overlay
LIBCAMERA=v0.7.2

[ -f "$GSI" ] || { echo "no GSI at $GSI" >&2; exit 1; }
[ -d "$SRC/ztmetro/camera" ] || { echo "no ztmetro sources in $SRC" >&2; exit 1; }
mkdir -p "$WORK"
cat > "$WORK/camera-inner.sh" <<EOF
set -eu
R=$WORK/gsi-root
# a new GSI: a new root
if [ "\$(cat \$R/.gsi 2>/dev/null)" != "\$(stat -c %s.%Y "$GSI")" ]; then
	rm -rf \$R; mkdir -p \$R
	bsdtar -xpf "$GSI" -C \$R
	stat -c %s.%Y "$GSI" > \$R/.gsi
fi
mount --bind \$R \$R
mount --rbind /dev \$R/dev
mount -t proc proc \$R/proc
mount -t tmpfs tmpfs \$R/tmp
rm -f \$R/etc/resolv.conf; cp -L /etc/resolv.conf \$R/etc/resolv.conf
rm -rf \$R/src; mkdir -p \$R/src
cp "$HERE"/libcamera/*.patch \$R/tmp/
cp -a "$SRC/ztmetro" \$R/src/ztmetro; rm -rf \$R/src/ztmetro/ref
ch() { chroot \$R /usr/bin/env -i PATH=/usr/local/sbin:/usr/local/bin:/usr/bin HOME=/root LANG=C.UTF-8 "\$@"; }
# (the GSI's own package lists, not newer ones: what is built here links
# what the image has)
ch pacman --disable-sandbox --noconfirm --needed -S base-devel git meson ninja python-yaml python-ply python-jinja libyaml >/dev/null
cat > \$R/tmp/build.sh <<'IN'
set -eu
rm -rf /out; mkdir -p /out
git clone -q --depth 1 -b $LIBCAMERA https://git.libcamera.org/libcamera/libcamera.git /src/libcamera
cd /src/libcamera
for p in /tmp/*.patch; do git apply "\$p"; done
meson setup b --prefix=/usr/local --buildtype=release -Dwerror=false -Dpipelines=simple -Dipas=simple \\
	-Dcam=enabled -Dgstreamer=disabled -Dqcam=disabled -Ddocumentation=disabled -Dtest=false -Dv4l2=disabled \\
	-Dpycamera=disabled -Dlc-compliance=disabled -Dtracing=disabled >/dev/null
ninja -C b >/dev/null
ninja -C b install >/dev/null
DESTDIR=/out ninja -C b install >/dev/null
echo /usr/local/lib > /etc/ld.so.conf.d/ztos-local.conf; ldconfig
cd /src/ztmetro
PKG_CONFIG_PATH=/usr/local/lib/pkgconfig make -j"\$(nproc)" camera/ztcamera >/dev/null
ldd camera/ztcamera | grep -q libcamera.so || { echo "ztcamera did not link libcamera" >&2; exit 1; }
install -Dm755 camera/ztcamera /out/usr/local/bin/ztcamera
IN
ch sh /tmp/build.sh
EOF
unshare --map-auto --map-root-user --mount --fork --pid sh "$WORK/camera-inner.sh"

OUT=$WORK/gsi-root/out/usr/local
rm -rf "$OVERLAY/usr/local/lib/libcamera" "$OVERLAY/usr/local/libexec/libcamera" "$OVERLAY/usr/local/share/libcamera" \
	"$OVERLAY/usr/local/include/libcamera"
rm -f "$OVERLAY"/usr/local/lib/libcamera*.so* "$OVERLAY"/usr/local/lib/pkgconfig/libcamera*.pc
mkdir -p "$OVERLAY/usr/local/bin" "$OVERLAY/usr/local/lib" "$OVERLAY/usr/local/libexec" "$OVERLAY/usr/local/share" \
	"$OVERLAY/usr/local/include" "$OVERLAY/usr/local/lib/pkgconfig" "$OVERLAY/etc/ld.so.conf.d"
cp -a "$OUT"/lib/libcamera*.so* "$OUT/lib/libcamera" "$OVERLAY/usr/local/lib/"
cp -a "$OUT"/lib/pkgconfig/libcamera*.pc "$OVERLAY/usr/local/lib/pkgconfig/"
cp -a "$OUT/libexec/libcamera" "$OVERLAY/usr/local/libexec/"
cp -a "$OUT/share/libcamera" "$OVERLAY/usr/local/share/"
# (the headers: ztcamera built on the phone itself finds libcamera too)
cp -a "$OUT/include/libcamera" "$OVERLAY/usr/local/include/"
install -m755 "$OUT/bin/cam" "$OUT/bin/ztcamera" "$OVERLAY/usr/local/bin/"
echo /usr/local/lib > "$OVERLAY/etc/ld.so.conf.d/ztos-local.conf"
echo "cameras in $OVERLAY: $(cd "$OVERLAY/usr/local" && ls lib/libcamera*.so.*.* bin/cam bin/ztcamera | tr '\n' ' ')"
