#!/usr/bin/env bash
# ──────────────────────────────────────────────────────────────────────────────
# Mount an SSD (e.g. on a USB-to-SATA adapter) at /mnt/ssd on every boot.
# This script never formats or erases anything.
#
# Usage (on the Pi):
#   bash scripts/mount-ssd.sh             # list drives so you can pick one
#   bash scripts/mount-ssd.sh /dev/sda1   # mount that partition at /mnt/ssd
#
# Supported filesystems: exFAT (easiest — copy ROMs on a Windows PC first),
# FAT32, ext4.
# ──────────────────────────────────────────────────────────────────────────────
set -euo pipefail

MOUNT=/mnt/ssd

if [ $# -eq 0 ]; then
    echo "Drives found (the SD card is mmcblk0 — not that one):"
    echo
    lsblk -o NAME,SIZE,FSTYPE,LABEL,MOUNTPOINT,MODEL -e7
    echo
    echo "Run again with your SSD's partition, for example:"
    echo "  bash $0 /dev/sda1"
    exit 0
fi

DEV="$1"
if [ ! -b "$DEV" ]; then
    echo "Error: $DEV is not a drive partition. Run without arguments to list drives."
    exit 1
fi
case "$DEV" in
    /dev/mmcblk*) echo "Error: $DEV is the SD card the Pi boots from."; exit 1 ;;
esac
if [ "$(lsblk -no TYPE "$DEV")" != "part" ]; then
    echo "Error: $DEV is a whole disk. Use one of its partitions (e.g. ${DEV}1)."
    exit 1
fi

UUID=$(sudo blkid -s UUID -o value "$DEV" || true)
FSTYPE=$(sudo blkid -s TYPE -o value "$DEV" || true)
if [ -z "$UUID" ] || [ -z "$FSTYPE" ]; then
    echo "Error: $DEV has no filesystem yet. Format it first (exFAT is easiest:"
    echo "do it on your Windows PC, then copy your ROMs onto it)."
    exit 1
fi

# nofail + a short timeout: if the SSD is unplugged the Pi still boots.
OPTS="defaults,nofail,x-systemd.device-timeout=10s"
PASS=0
case "$FSTYPE" in
    exfat|vfat)
        # No Linux permissions on these: make everything owned by this user.
        OPTS="$OPTS,uid=$(id -u),gid=$(id -g),umask=022" ;;
    ext4|ext3|ext2)
        PASS=2 ;;
    *)
        echo "Error: $FSTYPE isn't supported here. Use exFAT, FAT32 or ext4."
        exit 1 ;;
esac

sudo mkdir -p "$MOUNT"
if grep -q "UUID=$UUID" /etc/fstab; then
    echo "$DEV is already in /etc/fstab."
else
    sudo cp /etc/fstab /etc/fstab.bak-240mwii
    echo "UUID=$UUID  $MOUNT  $FSTYPE  $OPTS  0  $PASS" | sudo tee -a /etc/fstab >/dev/null
    echo "Added to /etc/fstab (backup: /etc/fstab.bak-240mwii)."
fi
sudo systemctl daemon-reload
mountpoint -q "$MOUNT" || sudo mount "$MOUNT"

if [ "$PASS" = 2 ]; then
    sudo chown "$(id -un):" "$MOUNT"
fi
mkdir -p "$MOUNT/roms"

echo
echo "SSD mounted at $MOUNT. ROMs go in $MOUNT/roms."
echo "Point RetroArch at it with:"
echo "  bash scripts/setup-retroarch.sh $MOUNT/roms"
