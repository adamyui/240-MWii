#!/usr/bin/env bash
# ──────────────────────────────────────────────────────────────────────────────
# Switch between the 240-MWii interface (pointer + icon tiles) and the
# original 240-MP interface, from SSH. It does the same thing as
# Settings > Interface in the app.
#
# Usage:
#   bash scripts/switch-ui.sh            # show the current interface
#   bash scripts/switch-ui.sh mwii       # pointer + icon tiles
#   bash scripts/switch-ui.sh original   # classic 240-MP menus
# ──────────────────────────────────────────────────────────────────────────────
set -euo pipefail

DATA_DIR="${DATA_ROOT:-${XDG_DATA_HOME:-$HOME/.local/share}/240-MP}"
CONFIG="$DATA_DIR/config.json"

case "${1:-}" in
    "")                       STYLE="" ;;
    mwii|240-mwii|MWII)       STYLE="240-MWII" ;;
    original|ORIGINAL|orig)   STYLE="ORIGINAL" ;;
    *) echo "Usage: $0 [mwii|original]"; exit 1 ;;
esac

if [ -z "$STYLE" ]; then
    CURRENT=$(python3 - "$CONFIG" <<'PY' 2>/dev/null || echo "240-MWII"
import json, sys
try:
    print(json.load(open(sys.argv[1])).get("app", {}).get("ui_style", "240-MWII"))
except FileNotFoundError:
    print("240-MWII")
PY
)
    echo "Current interface: $CURRENT"
    echo "Switch with: $0 mwii   or   $0 original"
    exit 0
fi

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

# Stop the app first so it can't overwrite config.json on exit.
SERVICE_WAS_ACTIVE=0
if systemctl is-active --quiet 240mp 2>/dev/null; then
    SERVICE_WAS_ACTIVE=1
    stop_240mp_safely
fi

mkdir -p "$DATA_DIR"
python3 - "$CONFIG" "$STYLE" <<'PY'
import json, os, sys
path, style = sys.argv[1], sys.argv[2]
try:
    cfg = json.load(open(path))
except FileNotFoundError:
    cfg = {}
cfg.setdefault("app", {})["ui_style"] = style
tmp = path + ".tmp"
with open(tmp, "w") as f:
    json.dump(cfg, f, indent=4)
os.replace(tmp, path)
PY
echo "Interface set to $STYLE"

if [ "$SERVICE_WAS_ACTIVE" = 1 ]; then
    restore_240mp_poweroff_hook
    sudo systemctl start 240mp
    echo "240mp restarted."
fi
