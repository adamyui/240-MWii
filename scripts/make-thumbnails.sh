#!/usr/bin/env bash
# ──────────────────────────────────────────────────────────────────────────────
# Make tile thumbnails for Local Files: grabs one frame (about 10% in) from
# every video that has no artwork yet and saves it beside the video as
# "<video>-thumb.jpg", the Kodi name 240-MWii looks for.
#
# Skipped: videos that already have <video>-thumb.jpg / <video>.jpg /
# <video>-poster.jpg, and movie folders (one video) that have a poster.jpg.
# Safe to run again after adding files: only new videos are processed.
#
# Usage (on the Pi):
#   bash scripts/make-thumbnails.sh                     # /mnt/ssd/media
#   bash scripts/make-thumbnails.sh "/mnt/ssd/media/TV Shows"
# ──────────────────────────────────────────────────────────────────────────────
set -uo pipefail

MEDIA="${1:-/mnt/ssd/media}"
if [ ! -d "$MEDIA" ]; then
    echo "Error: $MEDIA not found."
    exit 1
fi

if ! command -v ffmpeg >/dev/null 2>&1 || ! command -v ffprobe >/dev/null 2>&1; then
    echo "Installing ffmpeg (one time)..."
    sudo apt-get update -qq && sudo apt-get install -y ffmpeg
fi

has_art() {   # has_art DIR STEM...
    local dir="$1"; shift
    local stem ext
    for stem in "$@"; do
        for ext in jpg jpeg png; do
            [ -f "$dir/$stem.$ext" ] && return 0
        done
    done
    return 1
}

made=0; skipped=0; failed=0
while IFS= read -r -d '' video; do
    dir=$(dirname "$video")
    name=$(basename "$video")
    stem="${name%.*}"

    if has_art "$dir" "$stem-thumb" "$stem" "$stem-poster"; then
        skipped=$((skipped + 1)); continue
    fi
    # Movie folder with a poster: the poster is better than a frame.
    videos_here=$(find "$dir" -maxdepth 1 -type f \( -iname '*.mp4' -o -iname '*.mkv' \
        -o -iname '*.avi' -o -iname '*.mov' -o -iname '*.m4v' -o -iname '*.webm' \
        -o -iname '*.wmv' -o -iname '*.mpg' -o -iname '*.mpeg' \) | wc -l)
    if [ "$videos_here" -eq 1 ] && has_art "$dir" poster folder cover; then
        skipped=$((skipped + 1)); continue
    fi

    dur=$(ffprobe -v error -show_entries format=duration -of default=nw=1:nk=1 "$video" 2>/dev/null)
    # 10% in (past intros and black frames), at most 5 minutes in, default 30 s.
    at=$(awk -v d="${dur:-0}" 'BEGIN { t = d * 0.10; if (t > 300) t = 300; if (t < 1) t = 30; printf "%.0f", t }')

    out="$dir/$stem-thumb.jpg"
    echo "• $name"
    if ffmpeg -nostdin -v error -ss "$at" -i "$video" -frames:v 1 \
              -vf "scale=480:-2" -q:v 4 -y "$out" \
       && [ -s "$out" ]; then
        made=$((made + 1))
    else
        rm -f "$out"
        echo "  (could not read a frame — skipped)"
        failed=$((failed + 1))
    fi
done < <(find "$MEDIA" -type f \( -iname '*.mp4' -o -iname '*.mkv' -o -iname '*.avi' \
           -o -iname '*.mov' -o -iname '*.m4v' -o -iname '*.webm' -o -iname '*.wmv' \
           -o -iname '*.mpg' -o -iname '*.mpeg' \) -print0 | sort -z)

echo
echo "Thumbnails made: $made   already had art: $skipped   failed: $failed"
