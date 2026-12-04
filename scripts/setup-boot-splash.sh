#!/bin/bash
# 240-MWii boot splash: replaces the scrolling boot text with the VCR
# display's VHS cassette in glowing blue neon, its reels spinning and the
# tape winding across as the Pi boots (Plymouth theme in scripts/boot-splash/).
#
#   ./scripts/setup-boot-splash.sh          install / update
#   ./scripts/setup-boot-splash.sh --undo   back to the normal boot text
#
# What it changes:
#   - installs plymouth and the 240mwii theme, rebuilds the initramfs
#   - cmdline.txt: quiet splash, no kernel logo, no blinking cursor
#     (a backup is kept as cmdline.txt.240mwii-backup)
#   - config.txt: disable_splash=1 (no rainbow square)
#   - the splash stays on screen until 240-MP draws, so no text in between
# Takes effect on the next reboot.
set -e

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="$HERE/boot-splash"
THEME=240mwii
THEME_DIR=/usr/share/plymouth/themes/$THEME
BOOT=/boot/firmware
[ -f "$BOOT/cmdline.txt" ] || BOOT=/boot
CMDLINE="$BOOT/cmdline.txt"
CONFIG="$BOOT/config.txt"
DROPIN_DIR=/etc/systemd/system/plymouth-quit.service.d
DROPIN="$DROPIN_DIR/240mwii.conf"
TOKENS="quiet splash plymouth.ignore-serial-consoles logo.nologo vt.global_cursor_default=0 loglevel=3"

if [ ! -f "$CMDLINE" ]; then
    echo "Can't find cmdline.txt in /boot/firmware or /boot." >&2
    exit 1
fi

# ── Undo ─────────────────────────────────────────────────────────────────────
if [ "$1" = "--undo" ]; then
    line=$(cat "$CMDLINE")
    for tok in $TOKENS; do
        line=$(echo " $line " | sed "s/ $(printf '%s' "$tok" | sed 's/[.]/\\./g') / /g")
    done
    echo "$line" | xargs | sudo tee "$CMDLINE" > /dev/null
    sudo rm -f "$DROPIN"
    sudo systemctl daemon-reload
    if command -v plymouth-set-default-theme > /dev/null; then
        sudo plymouth-set-default-theme -R text 2>/dev/null \
            || sudo plymouth-set-default-theme -R details
    fi
    echo "Boot text restored (disable_splash=1 left in config.txt). Reboot to see it."
    exit 0
fi

# ── Install ──────────────────────────────────────────────────────────────────
echo "== Installing Plymouth"
sudo apt-get install -y plymouth plymouth-themes

echo "== Installing the 240-MWii theme"
sudo mkdir -p "$THEME_DIR"
sudo rm -f "$THEME_DIR"/*.png                  # images from an older version
sudo cp "$SRC/$THEME.plymouth" "$SRC/$THEME.script" "$SRC"/*.png "$THEME_DIR/"

echo "== Quiet boot ($CMDLINE)"
[ -f "$CMDLINE.240mwii-backup" ] || sudo cp "$CMDLINE" "$CMDLINE.240mwii-backup"
line=$(head -n 1 "$CMDLINE")
for tok in $TOKENS; do
    case " $line " in
        *" $tok "*) ;;                 # already there
        *) line="$line $tok" ;;
    esac
done
echo "$line" | sudo tee "$CMDLINE" > /dev/null   # cmdline.txt must stay one line

if ! grep -q '^disable_splash=1' "$CONFIG"; then
    printf '\n[all]\ndisable_splash=1\n' | sudo tee -a "$CONFIG" > /dev/null
fi

echo "== Keeping the splash up until 240-MP starts"
sudo mkdir -p "$DROPIN_DIR"
printf '[Service]\nExecStart=\nExecStart=-/usr/bin/plymouth quit --retain-splash\n' \
    | sudo tee "$DROPIN" > /dev/null
sudo systemctl daemon-reload

echo "== Setting the theme (rebuilds the initramfs, takes a minute)"
sudo plymouth-set-default-theme -R "$THEME"

echo
echo "Done. Reboot to see it:  sudo reboot"
echo "To go back to the boot text:  $0 --undo"
