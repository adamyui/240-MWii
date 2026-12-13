#!/usr/bin/env bash
# ──────────────────────────────────────────────────────────────────────────────
# Install RetroArch for 240-MWii and put it on the home screen.
#
#   • installs RetroArch and the emulator cores Debian packages, and downloads
#     the PlayStation and N64 cores from libretro when Debian has none
#   • creates ROM folders (one per system)
#   • configures RetroArch for a headless Pi (KMS video, udev input) with the
#     ROM folder as its file browser start, and Start+Select for its menu
#   • installs the launcher into 240-MP's Scripts folder as a home-screen tile
#     and enables the Scripts module
#
# Usage (on the Pi, from the 240-MWii folder):
#   bash scripts/setup-retroarch.sh                 # ROMs in ~/roms
#   bash scripts/setup-retroarch.sh /mnt/ssd/roms   # ROMs on an SSD
# Safe to run again (e.g. to point at a different ROM folder).
# ──────────────────────────────────────────────────────────────────────────────
set -euo pipefail
cd "$(dirname "$0")/.."

ROMS_DIR="${1:-$HOME/roms}"
DATA_DIR="${DATA_ROOT:-${XDG_DATA_HOME:-$HOME/.local/share}/240-MP}"
SCRIPTS_DIR="$DATA_DIR/user_scripts"
CONFIG="$DATA_DIR/config.json"
RA_CFG="$HOME/.config/retroarch/retroarch.cfg"

# ── RetroArch + cores ─────────────────────────────────────────────────────────
echo "Installing RetroArch..."
sudo apt-get update -qq
sudo apt-get install -y retroarch curl unzip

# Cores Debian packages for common systems. Each is installed only if this
# Debian release has it, so a missing one never stops the script.
CORES=(
    libretro-core-info
    libretro-nestopia          # NES
    libretro-snes9x            # SNES
    libretro-gambatte          # Game Boy / Color
    libretro-mgba              # Game Boy Advance
    libretro-genesisplusgx     # Genesis / Mega Drive, Master System, Game Gear
    libretro-beetle-pce-fast   # PC Engine / TurboGrafx-16
    libretro-beetle-psx        # PlayStation (needs BIOS files)
    libretro-mupen64plus       # Nintendo 64 (heavy on a Pi 4)
    libretro-desmume           # Nintendo DS (heavy on a Pi 4)
)
AVAILABLE=()
for c in "${CORES[@]}"; do
    if apt-cache show "$c" >/dev/null 2>&1; then AVAILABLE+=("$c"); fi
done
if [ ${#AVAILABLE[@]} -gt 0 ]; then
    sudo apt-get install -y "${AVAILABLE[@]}"
fi
echo "Emulator cores installed: ${AVAILABLE[*]:-none}"

# Debian's arm64 release lacks some cores (PlayStation and N64 on Trixie).
# For those, fetch libretro's own nightly build into the same folder,
# unless a core for that system is already there.
case "$(uname -m)" in
    aarch64) BB_ARCH=aarch64; MULTIARCH=aarch64-linux-gnu ;;
    armv7l)  BB_ARCH=armhf;   MULTIARCH=arm-linux-gnueabihf ;;
    x86_64)  BB_ARCH=x86_64;  MULTIARCH=x86_64-linux-gnu ;;
    *)       BB_ARCH="" ;;
esac
if [ -n "$BB_ARCH" ]; then
    CORE_DIR="/usr/lib/$MULTIARCH/libretro"
    sudo mkdir -p "$CORE_DIR"
    fetch_core() {   # fetch_core NAME SYSTEM ALREADY-HAVE-PATTERN...
        local name="$1" system="$2" tmp p
        shift 2
        for p in "$@"; do
            if compgen -G "$CORE_DIR/$p" >/dev/null; then
                echo "  $system: already have $(basename "$(compgen -G "$CORE_DIR/$p" | head -1)")"
                return 0
            fi
        done
        tmp=$(mktemp -d)
        if curl -fsSL --retry 2 -o "$tmp/core.zip" \
                "https://buildbot.libretro.com/nightly/linux/$BB_ARCH/latest/${name}_libretro.so.zip" \
            && unzip -oq "$tmp/core.zip" -d "$tmp"; then
            sudo install -m 644 "$tmp/${name}_libretro.so" "$CORE_DIR/"
            echo "  $system: downloaded $name"
        else
            echo "  $system: could not download $name (skipped; check the network and run again)"
        fi
        rm -rf "$tmp"
    }
    echo "Checking for PlayStation and N64 cores..."
    fetch_core pcsx_rearmed    PlayStation 'pcsx_rearmed_libretro.so' 'mednafen_psx*_libretro.so'
    fetch_core mupen64plus_next N64        'mupen64plus*_libretro.so' 'parallel_n64_libretro.so'
fi

# RetroArch reads controllers and keyboards straight from /dev/input.
sudo usermod -aG input "$(id -un)"

# ── ROM folders ───────────────────────────────────────────────────────────────
SYSTEMS=(nes snes gb gbc gba genesis mastersystem gamegear pce psx n64 nds 240p)
if ! mkdir -p "$ROMS_DIR" 2>/dev/null; then
    sudo mkdir -p "$ROMS_DIR"
    sudo chown "$(id -un):" "$ROMS_DIR"
fi
for s in "${SYSTEMS[@]}"; do mkdir -p "$ROMS_DIR/$s"; done
mkdir -p "$HOME/.config/retroarch/system"   # BIOS files go here
echo "ROM folders ready in $ROMS_DIR"

# ── RetroArch settings ────────────────────────────────────────────────────────
mkdir -p "$(dirname "$RA_CFG")"
if [ ! -f "$RA_CFG" ] && [ -f /etc/retroarch.cfg ]; then
    cp /etc/retroarch.cfg "$RA_CFG"   # start from Debian's defaults
fi
touch "$RA_CFG"

set_key() {   # set_key KEY VALUE — replace or append  KEY = "VALUE"
    local key="$1" value="$2"
    if grep -q "^${key}[[:space:]]*=" "$RA_CFG"; then
        sed -i "s|^${key}[[:space:]]*=.*|${key} = \"${value}\"|" "$RA_CFG"
    else
        printf '%s = "%s"\n' "$key" "$value" >> "$RA_CFG"
    fi
}

CORE_SO=$(find /usr/lib -name '*_libretro.so' -print -quit 2>/dev/null || true)
[ -n "$CORE_SO" ] && set_key libretro_directory "$(dirname "$CORE_SO")"
[ -d /usr/share/libretro/info ] && set_key libretro_info_path /usr/share/libretro/info

set_key video_driver gl
set_key video_context_driver kms      # no desktop: draw straight to the screen
set_key video_fullscreen true
set_key input_driver udev
set_key input_joypad_driver udev
set_key menu_driver rgui              # low-res menu that suits a CRT
set_key rgui_browser_directory "$ROMS_DIR"
set_key system_directory "$HOME/.config/retroarch/system"
set_key input_menu_toggle_gamepad_combo 4   # Start + Select opens the menu
set_key config_save_on_exit true

# N64 at its native 320x240 instead of the core's 640x480: about twice as
# fast on a Pi 4, and a CRT shows no more than that anyway. Only set if you
# haven't picked a size yourself.
CORE_OPTS="$(dirname "$RA_CFG")/retroarch-core-options.cfg"
touch "$CORE_OPTS"
grep -q '^mupen64plus-43screensize' "$CORE_OPTS" \
    || echo 'mupen64plus-43screensize = "320x240"' >> "$CORE_OPTS"

# ── Controller profiles + game databases ──────────────────────────────────────
# What RetroArch's Online Updater would download; Debian's package lacks them.
#   autoconfig    button layouts per controller model — without one RetroArch
#                 sees a pad (e.g. an 8BitDo 2.4 GHz receiver) but ignores it
#   database-rdb  game checksums — "Scan Directory" needs them to recognise
#                 ROMs and build per-system playlists
RA_HOME="$HOME/.config/retroarch"
sudo apt-get install -y curl unzip >/dev/null
fetch_asset() {   # fetch_asset NAME DEST
    local url="https://buildbot.libretro.com/assets/frontend/$1.zip" tmp
    tmp=$(mktemp -d)
    if curl -fsSL --retry 2 -o "$tmp/asset.zip" "$url"; then
        mkdir -p "$2"
        unzip -oq "$tmp/asset.zip" -d "$2"
        echo "  downloaded $1"
    else
        echo "  could not download $1 (skipped; check the network and run again)"
    fi
    rm -rf "$tmp"
}
echo "Downloading controller profiles and game databases..."
fetch_asset autoconfig   "$RA_HOME/autoconfig"
fetch_asset database-rdb "$RA_HOME/database/rdb"
set_key joypad_autoconfig_dir "$RA_HOME/autoconfig"
set_key input_autodetect_enable true
set_key content_database_path "$RA_HOME/database/rdb"
set_key playlist_directory "$RA_HOME/playlists"
mkdir -p "$RA_HOME/playlists"

# ── Home-screen tile ──────────────────────────────────────────────────────────
mkdir -p "$SCRIPTS_DIR"
cp scripts/retroarch/retroarch.sh  "$SCRIPTS_DIR/retroarch.sh"
cp scripts/retroarch/retroarch.txt "$SCRIPTS_DIR/retroarch.txt"
cp scripts/retroarch/retroarch.svg "$SCRIPTS_DIR/retroarch.svg"
chmod +x "$SCRIPTS_DIR/retroarch.sh"
# 240p Test Suite tile: launches the suite ROM from $ROMS_DIR/240p directly.
cp scripts/retroarch/240p-test-suite.sh  "$SCRIPTS_DIR/240p-test-suite.sh"
cp scripts/retroarch/240p-test-suite.txt "$SCRIPTS_DIR/240p-test-suite.txt"
cp scripts/retroarch/240p-test-suite.svg "$SCRIPTS_DIR/240p-test-suite.svg"
chmod +x "$SCRIPTS_DIR/240p-test-suite.sh"

# Enable the Scripts module (the home screen re-reads this when you return to it).
python3 - "$CONFIG" <<'PY'
import json, os, sys
path = sys.argv[1]
try:
    cfg = json.load(open(path))
except FileNotFoundError:
    cfg = {}
cfg.setdefault("modules", {}).setdefault("com.240mp.scripts", {})["enabled"] = True
tmp = path + ".tmp"
with open(tmp, "w") as f:
    json.dump(cfg, f, indent=4)
os.replace(tmp, path)
PY

echo
echo "Done. RetroArch is on the 240-MP home screen."
echo "  • Put ROMs in: $ROMS_DIR/<system>   (e.g. $ROMS_DIR/snes)"
echo "  • PlayStation BIOS files go in: $HOME/.config/retroarch/system"
echo "  • 240p Test Suite: put its ROM (e.g. the Genesis .bin) in $ROMS_DIR/240p"
echo "    (download: https://artemiourbina.itch.io/240p-test-suite)"
echo "  • In RetroArch: Load Content → Start Directory picks a game;"
echo "    Start + Select opens the menu; Main Menu → Quit RetroArch returns to 240-MP."
echo "  • Log out and back in (or reboot) once so the 'input' group applies."
