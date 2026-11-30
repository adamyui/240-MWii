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
UUID=$(sudo blkid -s UUID -o value "$DEV" || true)
FSTYPE=$(sudo blkid -s TYPE -o value "$DEV" || true)

# A whole disk is fine only when Windows formatted it without a partition
# table (the filesystem then sits on the disk itself).
if [ "$(lsblk -dno TYPE "$DEV")" != "part" ] && [ -z "$FSTYPE" ]; then
    echo "Error: $DEV is a whole disk. Use the partition that holds your files:"
    lsblk -o NAME,SIZE,FSTYPE,LABEL "$DEV"
    exit 1
fi

if [ -z "$UUID" ] || [ -z "$FSTYPE" ]; then
    echo "Error: $DEV has no filesystem."
    # Windows puts a small hidden "Microsoft reserved" partition first on GPT
    # disks, so the data is usually on the next partition. Point at it.
    PARENT=$(lsblk -no PKNAME "$DEV" | head -n1)
    if [ -n "$PARENT" ]; then
        echo "Partitions on /dev/$PARENT:"
        lsblk -o NAME,SIZE,FSTYPE,LABEL "/dev/$PARENT"
        CANDIDATE=$(lsblk -lnpo NAME,FSTYPE "/dev/$PARENT" \
                    | awk '$2=="exfat"||$2=="vfat"||$2=="ext4"{print $1; exit}')
        if [ -n "$CANDIDATE" ]; then
            echo
            echo "Your files are probably on $CANDIDATE. Run:"
            echo "  bash $0 $CANDIDATE"
            exit 1
        fi
    fi
    echo "If none shows a filesystem, format the drive (exFAT is easiest: do it"
    echo "on your Windows PC, then copy your ROMs onto it)."
    exit 1
fi

# Hot-swap friendly:
#   x-systemd.automount         mounts the SSD the moment anything uses
#                               /mnt/ssd (RetroArch browsing ROMs, a tile
#                               starting), including after it's plugged back in
#   x-systemd.idle-timeout=60   unmounts it after 60 s unused, so pulling it
#                               when idle is safe
#   nofail + device-timeout     the Pi boots fine with the SSD unplugged, and a
#                               look in /mnt/ssd gives up after 10 s
OPTS="defaults,nofail,x-systemd.automount,x-systemd.idle-timeout=60,x-systemd.device-timeout=10s"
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

LINE="UUID=$UUID  $MOUNT  $FSTYPE  $OPTS  0  $PASS"
sudo mkdir -p "$MOUNT"
sudo cp /etc/fstab /etc/fstab.bak-240mwii
if grep -q "^UUID=$UUID[[:space:]]" /etc/fstab; then
    # Already set up (e.g. by an older version of this script): replace the
    # line so it gets the hot-swap options.
    sudo sed -i "s|^UUID=$UUID[[:space:]].*|$LINE|" /etc/fstab
    echo "Updated the existing /etc/fstab entry (backup: /etc/fstab.bak-240mwii)."
else
    echo "$LINE" | sudo tee -a /etc/fstab >/dev/null
    echo "Added to /etc/fstab (backup: /etc/fstab.bak-240mwii)."
fi

# Switch over now without a reboot: drop a plain mount from before, then let
# systemd's automount own the folder.
if mountpoint -q "$MOUNT"; then
    sudo umount "$MOUNT" || {
        echo "Could not unmount $MOUNT (something is using it). Quit RetroArch and"
        echo "run this again, or just reboot: the new settings apply at boot."
        exit 1
    }
fi
sudo systemctl daemon-reload
AUTOMOUNT_UNIT="$(systemd-escape -p --suffix=automount "$MOUNT")"
sudo systemctl restart "$AUTOMOUNT_UNIT"

ls "$MOUNT" >/dev/null   # first use mounts it
if [ "$PASS" = 2 ]; then
    sudo chown "$(id -un):" "$MOUNT"
fi
mkdir -p "$MOUNT/roms"

echo
echo "SSD ready at $MOUNT. ROMs go in $MOUNT/roms."
echo "It mounts by itself when used and unmounts after 60 s idle:"
echo "  • to unplug: quit RetroArch, wait a minute, then pull it"
echo "  • to plug back in: just plug it in"
echo "Point RetroArch at it with:"
echo "  bash scripts/setup-retroarch.sh $MOUNT/roms"
