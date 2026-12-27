# FuriOS for itel S23+ (S681LN)

Builds FuriOS images for the itel S23+ (S681LN, Unisoc UMS9230/T616) on
GitHub Actions:

- Linux 5.4.302 from
  [`nopvi/mikasa_kernel_s681ln`](https://github.com/nopvi/mikasa_kernel_s681ln)
  (branch `mikasa`), packaged as a kernel `.deb` with its modules.
- The [`adaptation-itel-s681ln`](https://github.com/nopvi/adaptation-itel-s681ln)
  device package.
- A FuriOS forky root filesystem with Phosh, phone packages, extras, the
  Android 13 GSI 33 image, and the adaptation package.
- Android boot image header v4 `boot.img` and `vendor_boot.img` images.

## Workflow

Trigger `build-furios.yml` manually:

```sh
gh workflow run build-furios.yml -R nopvi/furios-s681ln-build
gh run watch -R nopvi/furios-s681ln-build
```

When the run succeeds, download the three image artifacts from the workflow
run or with:

```sh
gh run download -R nopvi/furios-s681ln-build -n furios-s681ln-boot
gh run download -R nopvi/furios-s681ln-build -n furios-s681ln-vendor-boot
gh run download -R nopvi/furios-s681ln-build -n furios-s681ln-rootfs
```

The artifacts contain:

- `furios-s681ln-boot` - `boot.img`: kernel `Image` plus the FuriOS Halium
  generic initramfs.
- `furios-s681ln-vendor-boot` - `vendor_boot.img`: stock vendor_boot v4 data
  with matching kernel modules replaced by the newly built 5.4.302 modules.
  Stock recovery files and `modules.load.recovery` are preserved unchanged.
- `furios-s681ln-rootfs` - `rootfs.img`: ext4 FuriOS root filesystem.

The workflow uses the stock slot A images from
[`nopsgsi/s681ln`](https://sourceforge.net/projects/nopsgsi/files/s681ln/) as
the `vendor_boot.img` base, so it is tied to the S681LN Android 13 firmware.

### Repacking boot images only

To regenerate `boot.img` and `vendor_boot.img` without rebuilding the kernel,
packages, or root filesystem, run `repack-images.yml` with the ID of a previous
successful `build-furios.yml` run:

```sh
gh workflow run repack-images.yml -R nopvi/furios-s681ln-build -f run_id=<run-id>
```

The workflow reuses the kernel artifact from that run and uploads updated
`furios-s681ln-boot` and `furios-s681ln-vendor-boot` artifacts. It does not
rebuild the kernel, packages, or `rootfs.img`.

## Flashing

Back up at least the stock `boot_a`, `vendor_boot_a`, `dtbo_a`, and `vbmeta_a`
partitions before changing anything. Keep a copy of the stock firmware images
as a recovery reference.

Unlocking the bootloader and allowing AVB to accept the unsigned
`boot`/`vendor_boot` images is required. The build does not modify `dtbo` or
`vbmeta`.

With the device in fastboot mode and slot A active, flash both images:

```sh
fastboot getvar current-slot
fastboot flash boot_a boot.img
fastboot flash vendor_boot_a vendor_boot.img
```

Replace `boot_a`/`vendor_boot_a` with `boot_b`/`vendor_boot_b` only if you
intentionally target slot B and understand that the vendor base was made from
slot A. Do not flash `rootfs.img`.

## Installing rootfs.img

`rootfs.img` is an ext4 filesystem image, not a partition image. The Halium
initramfs looks for it at the root of the userdata filesystem:

```text
/data/rootfs.img
```

The file must be at the top level of the userdata partition, not under
`/sdcard` or `/data/media/0`. Boot into TWRP (or another recovery with `/data`
mounted and decrypted; wiping/formatting data first is fine if you do not need
the old Android data), then push it directly to `/data/rootfs.img`:

```sh
adb push rootfs.img /data/rootfs.img
```

Alternatively, in a TWRP terminal or from a root shell with `/data` mounted:

```sh
cp /path/to/rootfs.img /data/rootfs.img
sync
```

Make sure `/data` has enough free space for the full `rootfs.img` size (it is
several GiB). After rebooting, the initramfs mounts `/data/rootfs.img` as the
FuriOS root filesystem. First boot can take several minutes.

Default desktop user credentials:

- Username: `furios`
- Password: `1234`

Change the password after the first boot, and use `itel-S23-Plus` as the
preferred hostname (the image uses `furios` initially).

If booting fails, restore the backed-up `boot_a` and `vendor_boot_a` images,
for example with `fastboot flash boot_a stock/boot_a.img` and
`fastboot flash vendor_boot_a stock/vendor_boot_a.img`.
