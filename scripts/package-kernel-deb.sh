#!/usr/bin/env bash
set -euo pipefail

: "${MAKE_ARGS:?MAKE_ARGS must be set}"
OUT_DIR=${1:?usage: package-kernel-deb.sh <artifact-dir>}

KVER=5.4.302
PKG="linux-image-${KVER}-s681ln"
VERSION="5.4.302+furios1"
ARCH=arm64

export PATH="$PATH:/usr/sbin:/sbin"

kver=$(make $MAKE_ARGS -s kernelrelease)
if [[ "$kver" != "$KVER" ]]; then
  echo "error: unexpected kernelrelease: $kver" >&2
  exit 1
fi

stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
mkdir -p "$stage/root/DEBIAN" "$OUT_DIR"

# The vendor modules contain dependency cycles that depmod rejects; modules
# are loaded by name from the vendor ramdisk modules.load.
make $MAKE_ARGS -j"$(nproc)" INSTALL_MOD_STRIP=1 \
  INSTALL_MOD_PATH="$stage/root" DEPMOD=true modules_install

rm -f "$stage/root/lib/modules/$KVER/build" \
      "$stage/root/lib/modules/$KVER/source"
install -Dm644 out/arch/arm64/boot/Image "$stage/root/boot/Image-$KVER"

cat > "$stage/root/DEBIAN/control" <<EOF
Package: $PKG
Version: $VERSION
Architecture: $ARCH
Maintainer: nopvi <nopnophelo@gmail.com>
Section: kernel
Priority: optional
Description: Linux $KVER kernel for itel S23+ (S681LN)
 Linux $KVER built for the itel S23+ (S681LN) on the Unisoc UMS9230/T616
 platform, with modules for the Android 13 vendor image.
EOF

deb="$OUT_DIR/${PKG}_${VERSION}_${ARCH}.deb"
dpkg-deb --root-owner-group --build "$stage/root" "$deb"
install -m644 out/arch/arm64/boot/Image "$OUT_DIR/Image"

sha256sum "$deb" "$OUT_DIR/Image"
ls -lh "$deb" "$OUT_DIR/Image"
