#!/usr/bin/env bash
# Started by 240-MP (Scripts module, takeover mode): runs the 240p Test Suite
# (Artemio Urbina, GPL-2.0) in RetroArch, straight into the suite.
#
# Put the suite's ROM in <ROM folder>/240p/. Any of these versions works; the
# emulator is picked from the file extension:
#   Genesis / Mega Drive  .bin .md .gen   → Genesis Plus GX
#   SNES                  .sfc .smc       → Snes9x
#   NES                   .nes            → Nestopia
#   PC Engine             .pce            → Beetle PCE Fast
# Quit RetroArch (Start+Select → Quit) to return to 240-MP.
set -u

RA_CFG="$HOME/.config/retroarch/retroarch.cfg"

cfg_value() {   # value of KEY in retroarch.cfg, quotes stripped
    [ -f "$RA_CFG" ] || return 0
    sed -n "s/^$1[[:space:]]*=[[:space:]]*\"\{0,1\}\([^\"]*\)\"\{0,1\}.*/\1/p" "$RA_CFG" | head -n1
}

if ! command -v retroarch >/dev/null 2>&1; then
    echo "RetroArch is not installed. Run: cd ~/240-MWii && bash scripts/setup-retroarch.sh" >&2
    exit 1
fi

ROMS_DIR=$(cfg_value rgui_browser_directory)
ROMS_DIR="${ROMS_DIR:-$HOME/roms}"
CORE_DIR=$(cfg_value libretro_directory)

ROM=$(find "$ROMS_DIR/240p" -maxdepth 1 -type f \
        \( -iname '*.bin' -o -iname '*.md' -o -iname '*.gen' -o -iname '*.sfc' \
           -o -iname '*.smc' -o -iname '*.nes' -o -iname '*.pce' \) 2>/dev/null \
      | sort | head -n1)
if [ -z "$ROM" ]; then
    echo "No 240p Test Suite ROM found in $ROMS_DIR/240p" >&2
    echo "Download it from https://artemiourbina.itch.io/240p-test-suite" >&2
    exit 1
fi

case "${ROM,,}" in
    *.bin|*.md|*.gen) CORE=genesis_plus_gx_libretro.so ;;
    *.sfc|*.smc)      CORE=snes9x_libretro.so ;;
    *.nes)            CORE=nestopia_libretro.so ;;
    *.pce)            CORE=mednafen_pce_fast_libretro.so ;;
esac

CORE_PATH=""
for dir in "$CORE_DIR" /usr/lib/*/libretro /usr/lib/libretro "$HOME/.config/retroarch/cores"; do
    if [ -n "$dir" ] && [ -f "$dir/$CORE" ]; then CORE_PATH="$dir/$CORE"; break; fi
done
if [ -z "$CORE_PATH" ]; then
    echo "Emulator core $CORE is not installed (needed for $(basename "$ROM"))." >&2
    exit 1
fi

# Sound through ALSA (no desktop, so no PulseAudio/PipeWire to talk to).
# HDMI only when the screen says it takes audio (an HDMI-to-VGA converter
# usually doesn't); otherwise the Pi's headphone jack. /etc/asound.conf, if
# present, wins: "default" then follows it, like mpv does.
audio_device() {
    local e
    if [ -f /etc/asound.conf ]; then echo default; return; fi
    for e in /proc/asound/vc4hdmi*/eld*; do
        if grep -qs 'monitor_present.*1' "$e" && grep -qs 'eld_valid.*1' "$e"; then
            echo "hdmi:CARD=$(basename "$(dirname "$e")"),DEV=0"; return
        fi
    done
    echo "plughw:CARD=Headphones,DEV=0"
}

# Screen mode for the output the Pi booted on: same as retroarch.sh.
output_config() {
    local cfg="$HOME/.config/retroarch/240mp-output.cfg" out=crt w=0 h=0 int=false s
    if grep -q 'video=Composite-1:d' /proc/cmdline; then out=hdmi
    elif grep -qE 'video=HDMI-A-[0-9]+:d' /proc/cmdline; then out=crt
    else
        for s in /sys/class/drm/card*-HDMI-A-*/status; do
            [ "$(cat "$s" 2>/dev/null)" = connected ] && out=hdmi
        done
    fi
    if [ "$out" = hdmi ]; then
        int=true
        # the modes of whichever HDMI port has the screen
        for s in /sys/class/drm/card*-HDMI-A-*/status; do
            [ "$(cat "$s" 2>/dev/null)" = connected ] || continue
            if grep -qs '^640x480$' "$(dirname "$s")/modes"; then w=640; h=480; fi
        done
    fi
    mkdir -p "$(dirname "$cfg")"
    printf 'video_fullscreen_x = "%s"\nvideo_fullscreen_y = "%s"\nvideo_scale_integer = "%s"\n' \
        "$w" "$h" "$int" > "$cfg"
    printf 'audio_driver = "alsa"\naudio_device = "%s"\n' "$(audio_device)" >> "$cfg"
    echo "--appendconfig=$cfg"
}

exec retroarch "$(output_config)" -L "$CORE_PATH" "$ROM"
