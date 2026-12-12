#!/usr/bin/env bash
# Started by 240-MP (Scripts module, takeover mode). RetroArch gets the whole
# screen; 240-MP comes back when you quit RetroArch
# (Main Menu > Quit RetroArch). Installed by scripts/setup-retroarch.sh.
if ! command -v retroarch >/dev/null 2>&1; then
    echo "RetroArch is not installed." >&2
    echo "Run: cd ~/240-MWii && bash scripts/setup-retroarch.sh" >&2
    exit 1
fi

# Screen mode for the output the Pi booted on (240mp-display crt / hdmi),
# passed as an extra config so retroarch.cfg never has to change:
#   composite  the TV's own 480i, no integer scaling (720 wide, tall pixels)
#   HDMI       640x480 when the screen has it (line-doubled 240p games on a
#              VGA CRT), else the screen's own mode; integer scaling
output_config() {
    local cfg="$HOME/.config/retroarch/240mp-output.cfg" out=crt w=0 h=0 int=false s
    if grep -q 'video=Composite-1:d' /proc/cmdline; then out=hdmi
    elif grep -q 'video=HDMI-A-1:d' /proc/cmdline; then out=crt
    else
        for s in /sys/class/drm/card*-HDMI-A-*/status; do
            [ "$(cat "$s" 2>/dev/null)" = connected ] && out=hdmi
        done
    fi
    if [ "$out" = hdmi ]; then
        int=true
        if grep -qs '^640x480$' /sys/class/drm/card*-HDMI-A-1/modes; then w=640; h=480; fi
    fi
    mkdir -p "$(dirname "$cfg")"
    printf 'video_fullscreen_x = "%s"\nvideo_fullscreen_y = "%s"\nvideo_scale_integer = "%s"\n' \
        "$w" "$h" "$int" > "$cfg"
    echo "--appendconfig=$cfg"
}

exec retroarch "$(output_config)" "$@"
