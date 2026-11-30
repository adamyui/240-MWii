#!/usr/bin/env bash
# Started by 240-MP (Scripts module, takeover mode). RetroArch gets the whole
# screen; 240-MP comes back when you quit RetroArch
# (Main Menu > Quit RetroArch). Installed by scripts/setup-retroarch.sh.
if ! command -v retroarch >/dev/null 2>&1; then
    echo "RetroArch is not installed." >&2
    echo "Run: cd ~/240-MWii && bash scripts/setup-retroarch.sh" >&2
    exit 1
fi
exec retroarch "$@"
