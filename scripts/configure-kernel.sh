#!/usr/bin/env bash
set -euo pipefail

: "${MAKE_ARGS:?MAKE_ARGS must be set}"

# Configure the kernel for FuriOS with a clean 5.4.302 release string.
make $MAKE_ARGS mikasa_defconfig

scripts/config --file out/.config \
  --set-str LOCALVERSION "" \
  --disable LOCALVERSION_AUTO \
  --enable SECURITY_APPARMOR

# Keep scripts/setlocalversion from appending a git suffix.
: > .scmversion

make $MAKE_ARGS olddefconfig
make $MAKE_ARGS syncconfig

grep -qx 'CONFIG_LOCALVERSION=""' out/.config
grep -qx 'CONFIG_LOCALVERSION=""' out/include/config/auto.conf
grep -qx '# CONFIG_LOCALVERSION_AUTO is not set' out/.config
grep -qx 'CONFIG_SECURITY_APPARMOR=y' out/.config

kver=$(make $MAKE_ARGS -s kernelrelease)
if [[ "$kver" != "5.4.302" ]]; then
  echo "error: unexpected kernelrelease: $kver" >&2
  exit 1
fi

echo "Configured kernel release $kver"
