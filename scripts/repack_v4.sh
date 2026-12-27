#!/usr/bin/env bash
set -euo pipefail

die() {
  echo "error: $*" >&2
  exit 1
}

usage() {
  echo "usage: $0 <Image> <initrd> <modules_root> <stock_vendor_boot.img> <outdir>" >&2
  exit 1
}

[[ $# -eq 5 ]] || usage

IMAGE=$1
INITRD=$2
MODULES_ROOT=$3
STOCK_VENDOR_BOOT=$4
OUTDIR=$5

KVER=5.4.302
BOOT_LIMIT=$((64 * 1024 * 1024))
VENDOR_BOOT_LIMIT=$((100 * 1024 * 1024))

for f in "$IMAGE" "$INITRD" "$STOCK_VENDOR_BOOT"; do
  [[ -f "$f" && -s "$f" ]] || die "missing or empty input: $f"
done
[[ -d "$MODULES_ROOT" ]] || die "missing modules directory: $MODULES_ROOT"

for tool in mkbootimg unpack_bootimg lz4 cpio diff find sort modinfo cmp sha256sum; do
  command -v "$tool" >/dev/null || die "missing tool: $tool"
done

mkdir -p "$OUTDIR"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/repack-v4.XXXXXX")
trap 'rm -rf "$WORK"' EXIT

echo "Building boot.img"
mkbootimg \
  --header_version 4 \
  --os_version 13.0.0 \
  --os_patch_level 2025-07 \
  --kernel "$IMAGE" \
  --ramdisk "$INITRD" \
  --cmdline '' \
  --output "$OUTDIR/boot.img"

echo "Unpacking stock vendor_boot image"
mkdir -p "$WORK/vb"
unpack_bootimg --boot_img "$STOCK_VENDOR_BOOT" --out "$WORK/vb" > "$WORK/vendor.info"
grep -qx 'vendor boot image header version: 4' "$WORK/vendor.info" ||
  die "stock vendor_boot is not header version 4"
grep -qx 'vendor command line args: console=ttyS1,115200n8 buildvariant=user' "$WORK/vendor.info" ||
  die "unexpected stock vendor command line"
grep -qx 'vendor bootconfig size: 0' "$WORK/vendor.info" ||
  die "unexpected stock vendor bootconfig size"
[[ -s "$WORK/vb/vendor_ramdisk00" ]] || die "missing stock vendor ramdisk"
[[ -s "$WORK/vb/dtb" ]] || die "missing stock vendor dtb"
[[ -f "$WORK/vb/bootconfig" ]] || die "missing stock vendor bootconfig"

echo "Indexing built modules"
declare -A BUILT_MODULES=()
while IFS= read -r -d '' ko; do
  name=${ko##*/}
  [[ -z ${BUILT_MODULES[$name]+x} ]] || die "duplicate built module basename: $name"
  vermagic=$(modinfo -F vermagic "$ko")
  [[ "${vermagic%% *}" == "$KVER" ]] ||
    die "built module $name has unexpected vermagic: $vermagic"
  BUILT_MODULES[$name]=$ko
done < <(find "$MODULES_ROOT" -type f -name '*.ko' -print0 | LC_ALL=C sort -z)
(( ${#BUILT_MODULES[@]} > 0 )) || die "no built modules found under $MODULES_ROOT"
echo "Found ${#BUILT_MODULES[@]} built modules"

echo "Extracting stock vendor ramdisk"
mkdir -p "$WORK/ramdisk"
lz4 -dc "$WORK/vb/vendor_ramdisk00" |
  (cd "$WORK/ramdisk" && cpio -idm --quiet --no-preserve-owner --no-absolute-filenames)

[[ -f "$WORK/ramdisk/lib/modules/modules.load" ]] ||
  die "stock vendor ramdisk has no lib/modules/modules.load"
modules_load_before=$(sha256sum "$WORK/ramdisk/lib/modules/modules.load" | awk '{print $1}')

replaced=0
while IFS= read -r -d '' stock_ko; do
  name=${stock_ko##*/}
  [[ -n ${BUILT_MODULES[$name]+x} ]] || continue
  install -m 0644 "${BUILT_MODULES[$name]}" "$stock_ko"
  vermagic=$(modinfo -F vermagic "$stock_ko")
  [[ "${vermagic%% *}" == "$KVER" ]] ||
    die "replaced module $name has unexpected vermagic: $vermagic"
  replaced=$((replaced + 1))
done < <(find "$WORK/ramdisk/lib/modules" -type f -name '*.ko' -print0 | LC_ALL=C sort -z)

(( replaced > 0 )) || die "no vendor ramdisk modules matched built modules"
modules_load_after=$(sha256sum "$WORK/ramdisk/lib/modules/modules.load" | awk '{print $1}')
[[ "$modules_load_before" == "$modules_load_after" ]] ||
  die "modules.load changed while replacing modules"
echo "Replaced $replaced stock modules with $KVER modules"

echo "Repacking vendor ramdisk"
(
  cd "$WORK/ramdisk"
  find . -mindepth 1 -printf '%P\0' | LC_ALL=C sort -z |
    cpio --null -o -H newc -R 0:0 --quiet
) > "$WORK/vendor_ramdisk.cpio"
# Match the stock ramdisk compression level (LZ4 HC, level 12).
lz4 -l -12 -c "$WORK/vendor_ramdisk.cpio" > "$WORK/vendor_ramdisk00"
rm -f "$WORK/vendor_ramdisk.cpio"

echo "Building vendor_boot.img"
mkbootimg \
  --header_version 4 \
  --pagesize 0x1000 \
  --base 0 \
  --kernel_offset 0x8000 \
  --ramdisk_offset 0x5400000 \
  --tags_offset 0x100 \
  --dtb_offset 0x1f00000 \
  --vendor_cmdline 'console=ttyS1,115200n8 buildvariant=user' \
  --board '' \
  --dtb "$WORK/vb/dtb" \
  --vendor_bootconfig "$WORK/vb/bootconfig" \
  --ramdisk_type 1 \
  --ramdisk_name '' \
  --vendor_ramdisk_fragment "$WORK/vendor_ramdisk00" \
  --vendor_boot "$OUTDIR/vendor_boot.img"

echo "Verifying output images"
mkdir -p "$WORK/verify_boot"
unpack_bootimg --boot_img "$OUTDIR/boot.img" --out "$WORK/verify_boot" > "$WORK/boot.info"
grep -qx 'boot image header version: 4' "$WORK/boot.info" ||
  die "boot.img is not header version 4"
grep -qx 'os version: 13.0.0' "$WORK/boot.info" ||
  die "boot.img has wrong OS version"
grep -qx 'os patch level: 2025-07' "$WORK/boot.info" ||
  die "boot.img has wrong OS patch level"
grep -q '^command line args:[[:space:]]*$' "$WORK/boot.info" ||
  die "boot.img has a non-empty command line"
grep -qx 'boot.img signature size: 0' "$WORK/boot.info" ||
  die "boot.img has unexpected signature"
cmp -s "$IMAGE" "$WORK/verify_boot/kernel" || die "boot.img kernel mismatch"
cmp -s "$INITRD" "$WORK/verify_boot/ramdisk" || die "boot.img ramdisk mismatch"

mkdir -p "$WORK/verify_vb"
unpack_bootimg --boot_img "$OUTDIR/vendor_boot.img" --out "$WORK/verify_vb" > "$WORK/vendor.out"
grep -qx 'vendor boot image header version: 4' "$WORK/vendor.out" ||
  die "vendor_boot.img is not header version 4"
grep -qx 'page size: 0x00001000' "$WORK/vendor.out" ||
  die "vendor_boot.img has wrong page size"
grep -qx 'vendor command line args: console=ttyS1,115200n8 buildvariant=user' "$WORK/vendor.out" ||
  die "vendor_boot.img changed vendor command line"
grep -qx 'vendor bootconfig size: 0' "$WORK/vendor.out" ||
  die "vendor_boot.img bootconfig size changed"
grep -q 'type: 0x1' "$WORK/vendor.out" ||
  die "vendor_boot.img ramdisk fragment type changed"
cmp -s "$WORK/vb/dtb" "$WORK/verify_vb/dtb" || die "vendor_boot.img dtb changed"
cmp -s "$WORK/vb/bootconfig" "$WORK/verify_vb/bootconfig" ||
  die "vendor_boot.img bootconfig changed"
cmp -s "$WORK/vendor_ramdisk00" "$WORK/verify_vb/vendor_ramdisk00" ||
  die "vendor_boot.img vendor ramdisk mismatch"

echo "Verifying stock recovery and non-module ramdisk contents"
extract_ramdisk() {
  local archive=$1 dest=$2
  rm -rf "$dest"
  mkdir -p "$dest"
  lz4 -dc "$archive" |
    (cd "$dest" && cpio -idm --quiet --no-preserve-owner --no-absolute-filenames)
}
extract_ramdisk "$WORK/vb/vendor_ramdisk00" "$WORK/stock_ramdisk"
extract_ramdisk "$WORK/verify_vb/vendor_ramdisk00" "$WORK/out_ramdisk"

for path in \
  init.recovery.common.rc \
  postinstall \
  res/images/erasing_text.png \
  res/images/loop00090.png \
  system/bin/recovery \
  system/etc/recovery.fstab \
  first_stage_ramdisk/fstab.S681LN \
  lib/modules/modules.load \
  lib/modules/modules.load.recovery; do
  [[ -e "$WORK/stock_ramdisk/$path" ]] ||
    die "stock vendor ramdisk is missing expected path: $path"
  [[ -e "$WORK/out_ramdisk/$path" ]] ||
    die "repacked vendor ramdisk lost recovery path: $path"
done

(cd "$WORK/stock_ramdisk" &&
  find . -path './lib/modules/*.ko' -prune -o -printf '%P %y %m %l\n' |
    LC_ALL=C sort) > "$WORK/stock_ramdisk.meta"
(cd "$WORK/out_ramdisk" &&
  find . -path './lib/modules/*.ko' -prune -o -printf '%P %y %m %l\n' |
    LC_ALL=C sort) > "$WORK/out_ramdisk.meta"
cmp -s "$WORK/stock_ramdisk.meta" "$WORK/out_ramdisk.meta" ||
  die "non-module vendor ramdisk entries or permissions changed"
diff -r --no-dereference -x '*.ko' \
  "$WORK/stock_ramdisk" "$WORK/out_ramdisk" >/dev/null ||
  die "non-module vendor ramdisk contents changed"

ramdisk_entries=$(find "$WORK/out_ramdisk" -mindepth 1 | wc -l)
echo "Verified $ramdisk_entries vendor ramdisk entries; recovery files unchanged"

boot_size=$(stat -c %s "$OUTDIR/boot.img")
vendor_size=$(stat -c %s "$OUTDIR/vendor_boot.img")
(( boot_size <= BOOT_LIMIT )) || die "boot.img exceeds 64 MiB partition"
(( vendor_size <= VENDOR_BOOT_LIMIT )) || die "vendor_boot.img exceeds 100 MiB partition"

ls -lh "$OUTDIR/boot.img" "$OUTDIR/vendor_boot.img"
stat -c '%n: %s bytes' "$OUTDIR/boot.img" "$OUTDIR/vendor_boot.img"
echo "Repacked boot and vendor_boot images with $KVER modules"
