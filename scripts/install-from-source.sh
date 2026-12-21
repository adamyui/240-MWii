#!/usr/bin/env bash
# ──────────────────────────────────────────────────────────────────────────────
# Build THIS checkout on the Raspberry Pi and install it over an existing
# 240-MP install (/opt/240mp), keeping the launcher and autostart service that
# the official install.sh created.
#
# Usage (on the Pi, from the repo folder):
#   bash scripts/install-from-source.sh
# ──────────────────────────────────────────────────────────────────────────────
set -euo pipefail
cd "$(dirname "$0")/.."

INSTALL_DIR="/opt/240mp"
if [ ! -d "$INSTALL_DIR" ]; then
    echo "Error: $INSTALL_DIR not found. Run the official install.sh once first"
    echo "(it installs the launcher, runtime packages and autostart service)."
    exit 1
fi

echo "Installing build dependencies..."
sudo apt-get update -qq
sudo apt-get install -y \
    build-essential cmake \
    qt6-base-dev qt6-declarative-dev \
    qml6-module-qtquick qml6-module-qtquick-controls \
    qml6-module-qtquick-window qml6-module-qtquick-effects \
    libqt6svg6 qt6-svg-dev qt6-svg-plugins qt6-wayland \
    libdrm-dev libxkbcommon-dev libssl-dev \
    libsdl2-dev \
    ffmpeg \
    mpv \
    bluez

# One compile job per ~1.5 GB of RAM (Qt/C++ files can each need close to
# 1 GB), capped at the CPU count. A 1 GB Pi builds one file at a time instead
# of running out of memory and stalling. Override with JOBS=n.
MEM_MB=$(awk '/MemTotal/ {print int($2/1024)}' /proc/meminfo)
JOBS="${JOBS:-$(( MEM_MB / 1500 ))}"
[ "$JOBS" -lt 1 ] && JOBS=1
[ "$JOBS" -gt "$(nproc)" ] && JOBS=$(nproc)

echo "Building with $JOBS job(s) for ${MEM_MB} MB RAM (this takes a while on a Pi)..."
cmake -B build -DCMAKE_BUILD_TYPE=Release
cmake --build build -j"$JOBS"

# ── Stopping the app without powering the Pi off ─────────────────────────────
# The official autostart service runs /usr/local/bin/240mp-stop after the app
# exits, and that powers the Pi off for a normal stop. While we stop the
# service here, a RUNTIME drop-in clears ExecStopPost. It lives in /run, so a
# reboot removes it even if this script dies part way through.
DROPIN_DIR=/run/systemd/system/240mp.service.d
DROPIN="$DROPIN_DIR/no-poweroff.conf"

stop_240mp_safely() {
    sudo mkdir -p "$DROPIN_DIR"
    printf '[Service]\nExecStopPost=\n' | sudo tee "$DROPIN" > /dev/null
    sudo systemctl daemon-reload
    sudo systemctl stop 240mp
}

restore_240mp_poweroff_hook() {
    if [ -f "$DROPIN" ]; then
        sudo rm -f "$DROPIN"
        sudo systemctl daemon-reload
    fi
}
trap restore_240mp_poweroff_hook EXIT

SERVICE_WAS_ACTIVE=0
if systemctl is-active --quiet 240mp 2>/dev/null; then
    SERVICE_WAS_ACTIVE=1
    echo "Stopping the 240mp service (the Pi stays on)..."
    stop_240mp_safely
fi

echo "Installing to $INSTALL_DIR..."
sudo cmake --install build --prefix "$INSTALL_DIR"
sudo chown -R "$(id -un):" "$INSTALL_DIR"

# Refresh the service's after-exit helper (it decides power off / reboot /
# nothing when the app stops). install.sh wrote the first copy.
if [ -f /usr/local/bin/240mp-stop ]; then
    sudo install -m 755 scripts/240mp-stop /usr/local/bin/240mp-stop
fi

# CRT / HDMI switch: `240mp-display crt|hdmi|status` (see the script).
sudo install -m 755 scripts/240mp-display /usr/local/bin/240mp-display

# Front-panel knob: its service (knob-keys) runs a copy of 240mp-knob.py from
# /usr/local/bin, so refresh that copy and restart it. Only a copy of ours
# (it names itself 240mp-knob) is replaced; a different script is left alone.
KNOB_COPY=/usr/local/bin/knob-keys.py
if [ -f "$KNOB_COPY" ] && grep -q "240mp-knob" "$KNOB_COPY"; then
    if ! cmp -s scripts/240mp-knob.py "$KNOB_COPY"; then
        sudo install -m 755 scripts/240mp-knob.py "$KNOB_COPY"
        if systemctl list-unit-files knob-keys.service >/dev/null 2>&1; then
            sudo systemctl restart knob-keys.service || true
        fi
        echo "Knob script updated ($KNOB_COPY)."
    fi
elif [ -f "$KNOB_COPY" ]; then
    echo "Note: $KNOB_COPY isn't 240mp-knob.py; left as is. The 240-MWii"
    echo "tile stepping needs the knob to send F24 before each turn (see"
    echo "scripts/240mp-knob.py)."
fi

# Front-panel OLED: the oled-clock service runs ~/oled/clock.py, a copy of
# scripts/oled-clock.py. Refresh it if it's ours (it names itself 240-MP).
OLED_COPY="$(eval echo "~${SUDO_USER:-$USER}")/oled/clock.py"
if [ -f "$OLED_COPY" ] && grep -q "OLED status for 240-MP" "$OLED_COPY"; then
    if ! cmp -s scripts/oled-clock.py "$OLED_COPY"; then
        cp scripts/oled-clock.py "$OLED_COPY"
        if systemctl list-unit-files oled-clock.service >/dev/null 2>&1; then
            sudo systemctl restart oled-clock.service || true
        fi
        echo "OLED clock updated ($OLED_COPY)."
    fi
fi

# Settings > Wi-Fi drives NetworkManager (nmcli) from the 240mp service,
# which polkit only allows for a desktop session by default: allow it for
# this user.
if command -v nmcli >/dev/null 2>&1; then
    NM_USER="${SUDO_USER:-$USER}"
    NM_RULE=/etc/polkit-1/rules.d/50-240mp-networkmanager.rules
    NM_WANT="// 240-MP: Settings > Wi-Fi (install-from-source.sh)
polkit.addRule(function(action, subject) {
    if (action.id.indexOf(\"org.freedesktop.NetworkManager.\") === 0 &&
        subject.user === \"$NM_USER\") {
        return polkit.Result.YES;
    }
});"
    if [ "$(sudo cat "$NM_RULE" 2>/dev/null)" != "$NM_WANT" ]; then
        sudo mkdir -p /etc/polkit-1/rules.d
        printf '%s\n' "$NM_WANT" | sudo tee "$NM_RULE" > /dev/null
        echo "Wi-Fi settings: allowed $NM_USER to manage networks ($NM_RULE)."
    fi
fi

# Settings > Bluetooth drives BlueZ (bluetoothctl) from the 240mp service:
# BlueZ only takes orders from the "bluetooth" group, so add this user to it
# (the service picks it up when it restarts below). Also make sure the
# Bluetooth service runs and the radio isn't switched off (rfkill), which
# Raspberry Pi OS can leave it as.
if command -v bluetoothctl >/dev/null 2>&1; then
    BT_USER="${SUDO_USER:-$USER}"
    if getent group bluetooth >/dev/null && ! id -nG "$BT_USER" | grep -qw bluetooth; then
        sudo usermod -aG bluetooth "$BT_USER"
        echo "Bluetooth settings: added $BT_USER to the bluetooth group."
    fi
    if ! systemctl is-enabled --quiet bluetooth.service 2>/dev/null; then
        sudo systemctl enable --now bluetooth.service 2>/dev/null || true
    fi
    if command -v rfkill >/dev/null 2>&1; then
        sudo rfkill unblock bluetooth 2>/dev/null || true
    fi
fi

# Wi-Fi power saving makes the Pi's Wi-Fi doze between packets, which on a
# weaker signal means slow, stuttering streams. Turn it off for every Wi-Fi
# connection (NetworkManager reads this when a connection comes up), and
# right now for the current one.
if command -v nmcli >/dev/null 2>&1; then
    PS_CONF=/etc/NetworkManager/conf.d/240mp-wifi-powersave.conf
    PS_WANT="# 240-MP (install-from-source.sh): Wi-Fi power saving off
[connection]
wifi.powersave = 2"
    if [ "$(sudo cat "$PS_CONF" 2>/dev/null)" != "$PS_WANT" ]; then
        sudo mkdir -p /etc/NetworkManager/conf.d
        printf '%s\n' "$PS_WANT" | sudo tee "$PS_CONF" > /dev/null
        echo "Wi-Fi power saving: off from the next connection ($PS_CONF)."
    fi
    if command -v iw >/dev/null 2>&1; then
        for dev in $(nmcli -t -f DEVICE,TYPE device status | awk -F: '$2=="wifi"{print $1}'); do
            sudo iw dev "$dev" set power_save off 2>/dev/null || true
        done
    fi
fi

# RetroArch / 240p Test Suite home tiles: setup-retroarch.sh copied their
# launcher, description and icon into the user scripts folder, so refresh
# those copies (only for tiles already set up) to pick up repo changes.
USER_SCRIPTS="${DATA_ROOT:-${XDG_DATA_HOME:-$HOME/.local/share}/240-MP}/user_scripts"
for tile in retroarch 240p-test-suite; do
    if [ -f "$USER_SCRIPTS/$tile.sh" ]; then
        for ext in sh txt svg; do
            cp "scripts/retroarch/$tile.$ext" "$USER_SCRIPTS/$tile.$ext"
        done
        chmod +x "$USER_SCRIPTS/$tile.sh"
    fi
done

if [ "$SERVICE_WAS_ACTIVE" = 1 ]; then
    restore_240mp_poweroff_hook
    echo "Starting the 240mp service..."
    sudo systemctl start 240mp
else
    echo "Done. Run '240mp' to start it."
fi

echo
echo "Note: Settings > Software Update installs the OFFICIAL release and would"
echo "replace this build. Re-run this script after 'git pull' instead."
