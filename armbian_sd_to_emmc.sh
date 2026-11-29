#!/usr/bin/env bash

# Install the currently running Armbian system (booted from micro SD) to eMMC.
#
# Usage:
#     ./armbian_sd_to_emmc.sh          # re-runs itself with sudo if not root
#     sudo ./armbian_sd_to_emmc.sh
#
# WARNING: /dev/mmcblk2 will be completely erased!
#
# Layout:
#     micro SD: /dev/mmcblk0  (p1 = /boot, p2 = /)
#     eMMC    : /dev/mmcblk2  (p1 = boot,   p2 = root)

set -Eeuo pipefail

SRC_BOOT=/dev/mmcblk0p1
SRC_ROOT=/dev/mmcblk0p2
DST_DISK=/dev/mmcblk2
DST_BOOT=/dev/mmcblk2p1
DST_ROOT=/dev/mmcblk2p2
MNT=/mnt/emmc

die() {
  echo "ERROR: $*" >&2
  exit 1
}

# Stop immediately on any failure and report which line failed
on_error() {
  local rc=$?
  echo "ERROR: command failed (exit $rc)" >&2
  echo "       line ${BASH_LINENO[0]}: ${BASH_COMMAND}" >&2
  exit "$rc"
}
trap on_error ERR

# Normalize a device name: resolve /dev/disk/by-* symlinks and strip the
# "[subdir]" suffix that bind mounts add to the source field
resolve_dev() {
  local d=${1%%\[*}
  if [[ -n $d && -e $d ]]; then
    readlink -f "$d"
  else
    printf '%s\n' "$d"
  fi
}

# ============================================================================
# 1. Root privileges
# ============================================================================

if [[ ${EUID} -ne 0 ]]; then
  echo "This script must run as root. Re-running with sudo ..."
  exec sudo -- bash "$(readlink -f "${BASH_SOURCE[0]}")" "$@"
fi

echo "============================================================"
echo " Armbian: micro SD -> eMMC installer"
echo "   Source     : /dev/mmcblk0 (micro SD)"
echo "   Destination: /dev/mmcblk2 (eMMC)"
echo "============================================================"
echo "WARNING: all data on /dev/mmcblk2 will be destroyed!"
echo

# ============================================================================
# 2. Verify the mount layout
# ============================================================================

echo "[1/3] Checking mounts ..."

# (1) mmcblk0p1 must be mounted at /boot
findmnt -rn -S "$SRC_BOOT" -o TARGET | grep -qx '/boot' \
  || die "/dev/mmcblk0p1 is not mounted at /boot; make sure you booted from the micro SD card"
[[ $(resolve_dev "$(findmnt -rn -o SOURCE --target /boot)") == "$SRC_BOOT" ]] \
  || die "/boot is currently not on /dev/mmcblk0p1"

# (2) mmcblk0p2 must be mounted at /
findmnt -rn -S "$SRC_ROOT" -o TARGET | grep -qx '/' \
  || die "/dev/mmcblk0p2 is not mounted at /; make sure you booted from the micro SD card"
[[ $(resolve_dev "$(findmnt -rn -o SOURCE --target /)") == "$SRC_ROOT" ]] \
  || die "/ is currently not on /dev/mmcblk0p2"

# (3) No other partition may be mounted at /boot or /
while read -r src tgt; do
  case $tgt in
    /boot)
      [[ $(resolve_dev "$src") == "$SRC_BOOT" ]] \
        || die "/boot is mounted from another partition ($src, expected /dev/mmcblk0p1)"
      ;;
    /)
      [[ $(resolve_dev "$src") == "$SRC_ROOT" ]] \
        || die "/ is mounted from another partition ($src, expected /dev/mmcblk0p2)"
      ;;
  esac
done < <(findmnt -rn -o SOURCE,TARGET)

echo "Mount layout OK: /dev/mmcblk0p1 -> /boot, /dev/mmcblk0p2 -> /"

# ============================================================================
# 3. Required tools: gdisk / rsync
# ============================================================================

echo
echo "[2/3] Checking required tools ..."

missing=()
command -v gdisk >/dev/null 2>&1 || missing+=(gdisk)
command -v rsync >/dev/null 2>&1 || missing+=(rsync)

if ((${#missing[@]} > 0)); then
  echo "Missing: ${missing[*]}; installing ..."
  export DEBIAN_FRONTEND=noninteractive
  apt update
  apt install -y "${missing[@]}"
fi

command -v gdisk >/dev/null 2>&1 || die "failed to install gdisk; run manually: apt install gdisk"
command -v rsync >/dev/null 2>&1 || die "failed to install rsync; run manually: apt install rsync"
echo "Required tools are ready"

# ============================================================================
# 4. Write to eMMC
# ============================================================================

echo
echo "[3/3] Writing to /dev/mmcblk2 ..."

SRC_BOOT_START=$(cat /sys/block/mmcblk0/mmcblk0p1/start)
[[ $SRC_BOOT_START -ge 64 ]] || die "unexpected boot partition start sector: $SRC_BOOT_START"

echo "-- Rebuilding the GPT partition table ..."
sgdisk --zap-all /dev/mmcblk2

sgdisk --clear \
  --new=1:32768:+512M \
  --typecode=1:8300 \
  --change-name=1:boot \
  --new=2:0:0 \
  --typecode=2:8300 \
  --change-name=2:root \
  /dev/mmcblk2

echo "-- Reloading the partition table ..."
partprobe /dev/mmcblk2
udevadm settle

# Make sure the kernel really picked up the new partition table. If the old GPT
# was corrupt, the kernel can keep the old partition sizes, and the dd below
# would fail with "No space left on device".
SRC_BOOT_SIZE=$(blockdev --getsize64 /dev/mmcblk0p1)
DST_BOOT_SIZE=$(blockdev --getsize64 /dev/mmcblk2p1)
if (( DST_BOOT_SIZE < SRC_BOOT_SIZE )); then
  die "kernel still uses the old partition table for /dev/mmcblk2p1: ${DST_BOOT_SIZE} bytes, expected ${SRC_BOOT_SIZE}. Run 'partprobe /dev/mmcblk2' or reboot, then retry."
fi

echo "-- Copying the raw bootloader area ..."
dd if=/dev/mmcblk0 of=/dev/mmcblk2 \
  bs=512 \
  skip=64 \
  seek=64 \
  count=$((SRC_BOOT_START - 64)) \
  conv=fsync \
  status=progress

echo "-- Cloning the /boot partition ..."
dd if=/dev/mmcblk0p1 of=/dev/mmcblk2p1 \
  bs=4M \
  conv=fsync \
  status=progress

echo "-- Creating the ext4 root filesystem ..."
mkfs.ext4 -F -L armbi_root /dev/mmcblk2p2

echo "-- Mounting the eMMC partitions ..."
mkdir -p /mnt/emmc
mount /dev/mmcblk2p2 /mnt/emmc
mkdir -p /mnt/emmc/boot
mount /dev/mmcblk2p1 /mnt/emmc/boot

echo "-- Copying the root filesystem ..."
rsync -aHAXx --numeric-ids --delete --info=progress2 \
  --exclude='/proc/*' \
  --exclude='/sys/*' \
  --exclude='/dev/*' \
  --exclude='/run/*' \
  --exclude='/tmp/*' \
  --exclude='/mnt/*' \
  --exclude='/media/*' \
  --exclude='/boot/*' \
  --exclude='/var/log.hdd/*' \
  --exclude='/lost+found' \
  / /mnt/emmc/

echo "-- Recreating the excluded system directories ..."
install -d -m 0755 \
  /mnt/emmc/proc \
  /mnt/emmc/sys \
  /mnt/emmc/dev \
  /mnt/emmc/run \
  /mnt/emmc/tmp \
  /mnt/emmc/mnt \
  /mnt/emmc/media \
  /mnt/emmc/var/log.hdd

chmod 1777 /mnt/emmc/tmp

echo "-- Updating root UUID / PARTUUID references ..."
OLD_ROOT_UUID=$(blkid -s UUID -o value /dev/mmcblk0p2)
NEW_ROOT_UUID=$(blkid -s UUID -o value /dev/mmcblk2p2)
OLD_ROOT_PARTUUID=$(blkid -s PARTUUID -o value /dev/mmcblk0p2)
NEW_ROOT_PARTUUID=$(blkid -s PARTUUID -o value /dev/mmcblk2p2)

[[ -n $OLD_ROOT_UUID && -n $NEW_ROOT_UUID && -n $OLD_ROOT_PARTUUID && -n $NEW_ROOT_PARTUUID ]] \
  || die "unable to read the root partition UUID/PARTUUID"

# grep returns 1 when nothing matches, which is not an error here,
# hence the trailing "|| true"
while IFS= read -r -d '' f; do
  echo "Updating: $f"
  sed -i \
    -e "s/${OLD_ROOT_UUID}/${NEW_ROOT_UUID}/g" \
    -e "s/${OLD_ROOT_PARTUUID}/${NEW_ROOT_PARTUUID}/g" \
    -e 's/mmcblk0p2/mmcblk2p2/g' \
    "$f"
done < <(grep -RIlZ -E -- "${OLD_ROOT_UUID}|${OLD_ROOT_PARTUUID}|mmcblk0p2" \
  /mnt/emmc/boot /mnt/emmc/etc 2>/dev/null || true)

echo "-- Syncing and unmounting ..."
sync
umount /mnt/emmc/boot
umount /mnt/emmc
sync

# ============================================================================
# 5. Done
# ============================================================================

echo
echo "============================================================"
echo " Installation completed successfully. You can power off now."
echo " Remove the micro SD card after shutdown, then boot from eMMC."
echo "============================================================"