#!/usr/bin/env bash
set -euo pipefail

rootdir=${ROOTDIR:?ROOTDIR is not set}
artifactdir=${ARTIFACTDIR:?ARTIFACTDIR is not set}
out="$artifactdir/rootfs.img"

mkdir -p "$artifactdir"

# Size the image from the apparent size of the rootfs plus headroom for
# ext4 metadata and future updates.
used_kb=$(du -sk --apparent-size "$rootdir" | awk '{print $1}')
size_kb=$(( used_kb * 125 / 100 + 512 * 1024 ))
size_kb=$(( (size_kb + 3) / 4 * 4 ))

rm -f "$out"
truncate -s "${size_kb}K" "$out"
mke2fs -q -t ext4 -F -b 4096 -m 0 -L furios \
  -O ^orphan_file,^metadata_csum_seed \
  -d "$rootdir" "$out"
e2fsck -fn "$out"
sync
ls -lh "$out"
echo "Created rootfs.img (${size_kb} KiB; rootfs used ${used_kb} KiB)"
