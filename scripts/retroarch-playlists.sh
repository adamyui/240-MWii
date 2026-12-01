#!/usr/bin/env bash
# ──────────────────────────────────────────────────────────────────────────────
# Build one RetroArch playlist per system folder, straight from your ROM
# folders. Unlike Scan Directory it needs no database match, so hacks,
# translations and oddly named ROMs are listed too. Each playlist is set to
# the right emulator core and uses the official system name, so RetroArch
# shows the system's icon and can fetch box art for it.
#
# Usage (on the Pi; quit RetroArch first):
#   bash scripts/retroarch-playlists.sh                  # ROM folder from RetroArch's settings
#   bash scripts/retroarch-playlists.sh /mnt/ssd/roms
# Run it again after adding games. Playlists with the same names are replaced.
# ──────────────────────────────────────────────────────────────────────────────
set -euo pipefail

RA_CFG="$HOME/.config/retroarch/retroarch.cfg"
cfg_value() {
    [ -f "$RA_CFG" ] || return 0
    sed -n "s/^$1[[:space:]]*=[[:space:]]*\"\{0,1\}\([^\"]*\)\"\{0,1\}.*/\1/p" "$RA_CFG" | head -n1
}

ROMS_DIR="${1:-$(cfg_value rgui_browser_directory)}"
ROMS_DIR="${ROMS_DIR:-$HOME/roms}"
PLAYLIST_DIR="$(cfg_value playlist_directory)"
PLAYLIST_DIR="${PLAYLIST_DIR:-$HOME/.config/retroarch/playlists}"
CORE_DIR="$(cfg_value libretro_directory)"

if [ ! -d "$ROMS_DIR" ]; then
    echo "Error: ROM folder $ROMS_DIR not found."
    exit 1
fi
if pgrep -x retroarch >/dev/null 2>&1; then
    echo "Please quit RetroArch first (it rewrites playlists when it exits)."
    exit 1
fi
mkdir -p "$PLAYLIST_DIR"

python3 - "$ROMS_DIR" "$PLAYLIST_DIR" "$CORE_DIR" <<'PY'
import json, os, sys, glob

roms_dir, playlist_dir, core_dir = sys.argv[1], sys.argv[2], sys.argv[3]

# folder names (lower-case) → (official system / playlist name, cores to try, extensions)
SYSTEMS = [
    (("nes", "famicom"), "Nintendo - Nintendo Entertainment System",
     ["nestopia", "fceumm", "mesen"], "nes fds unf unif zip 7z"),
    (("snes", "sfc", "superfamicom", "super nintendo"), "Nintendo - Super Nintendo Entertainment System",
     ["snes9x", "snes9x2010", "bsnes_mercury_balanced", "bsnes"], "sfc smc fig swc bs zip 7z"),
    (("gb", "gameboy", "game boy"), "Nintendo - Game Boy",
     ["gambatte", "mgba", "sameboy"], "gb zip 7z"),
    (("gbc", "gameboy color", "game boy color"), "Nintendo - Game Boy Color",
     ["gambatte", "mgba", "sameboy"], "gbc gb zip 7z"),
    (("gba", "gameboy advance", "game boy advance"), "Nintendo - Game Boy Advance",
     ["mgba", "vba_next", "gpsp"], "gba zip 7z"),
    (("genesis", "megadrive", "mega drive", "md"), "Sega - Mega Drive - Genesis",
     ["genesis_plus_gx", "picodrive"], "md gen bin smd zip 7z"),
    (("mastersystem", "master system", "sms"), "Sega - Master System - Mark III",
     ["genesis_plus_gx", "picodrive"], "sms zip 7z"),
    (("gamegear", "game gear", "gg"), "Sega - Game Gear",
     ["genesis_plus_gx"], "gg zip 7z"),
    (("pce", "pcengine", "pc engine", "turbografx", "tg16", "turbografx16"), "NEC - PC Engine - TurboGrafx 16",
     ["mednafen_pce_fast", "mednafen_pce"], "pce sgx cue chd zip 7z"),
    (("psx", "ps1", "playstation"), "Sony - PlayStation",
     ["mednafen_psx", "mednafen_psx_hw", "pcsx_rearmed"], "cue chd pbp m3u"),
    (("n64", "nintendo64", "nintendo 64"), "Nintendo - Nintendo 64",
     ["mupen64plus_next", "mupen64plus", "parallel_n64"], "n64 z64 v64 zip 7z"),
    (("nds", "ds", "nintendods", "nintendo ds"), "Nintendo - Nintendo DS",
     ["desmume", "melonds"], "nds zip 7z"),
]

core_dirs = [d for d in [core_dir] + glob.glob("/usr/lib/*/libretro") + ["/usr/lib/libretro",
             os.path.expanduser("~/.config/retroarch/cores")] if d and os.path.isdir(d)]

def find_core(names):
    for n in names:
        for d in core_dirs:
            p = os.path.join(d, n + "_libretro.so")
            if os.path.isfile(p):
                return p, n
    return "", ""

made = 0
for entry in sorted(os.listdir(roms_dir)):
    folder = os.path.join(roms_dir, entry)
    if not os.path.isdir(folder) or entry.lower() == "240p":
        continue
    match = next((s for s in SYSTEMS if entry.lower() in s[0]), None)
    if not match:
        print(f"  skipped '{entry}': not a system folder name this script knows")
        continue
    _, system, cores, exts = match
    exts = set(exts.split())
    games = []
    for dirpath, _, files in os.walk(folder):
        for f in files:
            if f.rsplit(".", 1)[-1].lower() in exts and not f.startswith("."):
                games.append(os.path.join(dirpath, f))
    if not games:
        print(f"  {entry}: no games found")
        continue
    games.sort(key=lambda p: os.path.basename(p).lower())
    core_path, core_name = find_core(cores)
    playlist = {
        "version": "1.5",
        "default_core_path": core_path,
        "default_core_name": core_name,
        "label_display_mode": 0,
        "right_thumbnail_mode": 0,
        "left_thumbnail_mode": 0,
        "sort_mode": 0,
        "items": [{
            "path": g,
            "label": os.path.splitext(os.path.basename(g))[0],
            "core_path": "DETECT",
            "core_name": "DETECT",
            "crc32": "DETECT",
            "db_name": system + ".lpl",
        } for g in games],
    }
    out = os.path.join(playlist_dir, system + ".lpl")
    with open(out + ".tmp", "w") as fh:
        json.dump(playlist, fh, indent=2)
    os.replace(out + ".tmp", out)
    note = f" (core: {core_name})" if core_name else " (no core installed for it yet)"
    print(f"  {system}: {len(games)} games{note}")
    made += 1

print(f"\n{made} playlists written to {playlist_dir}")
PY
