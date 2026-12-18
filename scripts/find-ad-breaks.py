#!/usr/bin/env python3
"""Find where each episode originally cut to commercial, for the TV Guide.

    python3 find-ad-breaks.py "D:/Media/TV Shows"            # writes ad_breaks.json there
    python3 find-ad-breaks.py FOLDER -o OUT.json --jobs 3     # elsewhere / in parallel

An ad break in a broadcast episode is a fade to black with silence at the
same moment. The script listens to each episode's soundtrack for silences
(fast: audio only), then looks at the picture only around those spots (and
around chapter marks) for black frames. Spots that are both black and silent
become break points; the strongest ones are kept, spread out through the
episode. Videos under 12 minutes are skipped (the guide airs those in shorts
blocks, without breaks).

Output, read by the TV Guide (see FORK.md, "Real break points"):
    { "episodes": { "<path under FOLDER>": { "duration": s, "breaks": [s, ...] } } }
An episode with no clear break points is listed with "breaks": [] (so a
re-run skips it); the guide gives it evenly spaced breaks. Re-running only
checks files that are new or changed length; --force checks everything.
Needs ffmpeg and ffprobe on the PATH.
"""
import argparse
import json
import os
import re
import subprocess
import sys
import threading
import time
from concurrent.futures import ThreadPoolExecutor, as_completed

VIDEO_EXT = {".mkv", ".mp4", ".avi", ".m4v", ".mov", ".wmv", ".mpg", ".mpeg",
             ".ts", ".m2ts", ".webm", ".flv", ".ogm", ".divx"}
MIN_VIDEO_S = 12 * 60          # shorter videos air in shorts blocks
HEAD_GUARD_S = 60              # no break in the first minute...
TAIL_GUARD_S = 75              # ...or over the end credits
SILENCE_DB = -45               # quieter than this counts as silence
SILENCE_MIN_S = 0.25
CANDIDATE_SILENCE_S = 0.35     # silences this long get their picture checked
MAX_PROBES = 30                # picture checks per episode at most
CHAPTER_NEAR_S = 3.0           # a break this close to a chapter mark scores extra

NO_WINDOW = getattr(subprocess, "CREATE_NO_WINDOW", 0)


def run(cmd, timeout=None):
    p = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                       timeout=timeout, creationflags=NO_WINDOW)
    return p.stdout.decode("utf-8", "replace"), p.stderr.decode("utf-8", "replace")


def probe(path):
    out, _ = run(["ffprobe", "-v", "error", "-show_entries", "format=duration:stream=codec_type",
                  "-show_chapters", "-of", "json", path], timeout=120)
    info = json.loads(out or "{}")
    dur = float(info.get("format", {}).get("duration") or 0)
    kinds = {s.get("codec_type") for s in info.get("streams", [])}
    chapters = sorted({round(float(c.get("start_time", 0)), 3) for c in info.get("chapters", [])})
    return dur, "audio" in kinds, "video" in kinds, chapters


def silences(path):
    _, err = run(["ffmpeg", "-hide_banner", "-nostats", "-vn", "-sn", "-dn", "-i", path,
                  "-map", "0:a:0", "-af", f"silencedetect=n={SILENCE_DB}dB:d={SILENCE_MIN_S}",
                  "-f", "null", "-"], timeout=3600)
    out, start = [], None
    for line in err.splitlines():
        m = re.search(r"silence_start: (-?[\d.]+)", line)
        if m:
            start = float(m.group(1))
            continue
        m = re.search(r"silence_end: (-?[\d.]+)", line)
        if m and start is not None:
            out.append((max(0.0, start), float(m.group(1))))
            start = None
    return out


def blacks(path, t0, length):
    """Black stretches (absolute seconds) in [t0, t0 + length]."""
    _, err = run(["ffmpeg", "-hide_banner", "-nostats", "-ss", f"{t0:.3f}", "-i", path,
                  "-t", f"{length:.3f}", "-map", "0:v:0", "-an", "-sn",
                  "-vf", "scale=128:72,blackdetect=d=0.1:pix_th=0.10:pic_th=0.95",
                  "-f", "null", "-"], timeout=300)
    out = []
    for m in re.finditer(r"black_start:(-?[\d.]+) black_end:(-?[\d.]+)", err):
        out.append((t0 + float(m.group(1)), t0 + float(m.group(2))))
    return out


def overlap(a, b):
    return max(0.0, min(a[1], b[1]) - max(a[0], b[0]))


def find_breaks(path):
    dur, has_audio, has_video, chapters = probe(path)
    if dur < MIN_VIDEO_S or not has_video:
        return dur, None
    lo, hi = HEAD_GUARD_S, dur - TAIL_GUARD_S
    sil = silences(path) if has_audio else []
    inner = [s for s in sil if lo <= (s[0] + s[1]) / 2 <= hi]
    marks = [c for c in chapters if lo <= c <= hi]

    # Spots to look at: the longest silences, and every chapter mark.
    spots = [(s[0], s[1]) for s in sorted(inner, key=lambda s: s[0] - s[1])
             if s[1] - s[0] >= CANDIDATE_SILENCE_S][:MAX_PROBES]
    spots += [(c - 4.0, c + 4.0) for c in marks]
    spots.sort()
    windows = []
    for a, b in spots:
        a, b = a - 1.0, min(b + 1.0, a + 1.0 + 12.0)
        if windows and a <= windows[-1][1] + 2.0:
            windows[-1][1] = max(windows[-1][1], b)
        else:
            windows.append([a, b])

    cands = []   # (score, time)
    for a, b in windows:
        a = max(0.0, a)
        for blk in blacks(path, a, b - a):
            bd = blk[1] - blk[0]
            best = max(inner, key=lambda s: overlap(s, blk), default=None)
            ov = overlap(best, blk) if best else 0.0
            near = any(abs(c - blk[0]) <= CHAPTER_NEAR_S or abs(c - blk[1]) <= CHAPTER_NEAR_S
                       for c in marks)
            if ov >= 0.15:
                t = (max(best[0], blk[0]) + min(best[1], blk[1])) / 2
                score = min(bd, 3.0) + min(best[1] - best[0], 3.0) + (2.0 if near else 0.0)
            elif near and bd >= 0.4:
                t = (blk[0] + blk[1]) / 2
                score = min(bd, 3.0) + 1.0
            else:
                continue
            if bd >= 0.2 and lo <= t <= hi:
                cands.append((score, t))

    # Keep the strongest, spread out: about one per 7 minutes at most.
    n_max = max(1, min(8, round(dur / 420.0) - 1))
    gap = 0.5 * dur / (n_max + 1)
    picked = []
    for score, t in sorted(cands, reverse=True):
        if len(picked) >= n_max:
            break
        if all(abs(t - p) >= gap for p in picked):
            picked.append(t)
    return dur, sorted(round(t, 2) for t in picked)


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("folder")
    ap.add_argument("-o", "--output", help="default: FOLDER/ad_breaks.json")
    ap.add_argument("--jobs", type=int, default=3, help="episodes at once (default 3)")
    ap.add_argument("--force", action="store_true", help="check every file again")
    args = ap.parse_args()

    folder = os.path.abspath(args.folder)
    out_path = args.output or os.path.join(folder, "ad_breaks.json")
    try:
        with open(out_path, encoding="utf-8") as f:
            episodes = json.load(f).get("episodes", {})
    except (OSError, ValueError):
        episodes = {}

    files = []
    for dirpath, dirnames, names in os.walk(folder):
        dirnames.sort()
        for n in sorted(names):
            if os.path.splitext(n)[1].lower() in VIDEO_EXT:
                full = os.path.join(dirpath, n)
                files.append((os.path.relpath(full, folder).replace(os.sep, "/"), full))

    lock = threading.Lock()
    state = {"done": 0, "found": 0, "since_save": 0}
    todo = [(rel, full) for rel, full in files if args.force or rel not in episodes]
    print(f"{len(files)} videos, {len(todo)} to check", flush=True)

    def save():
        tmp = out_path + ".tmp"
        with open(tmp, "w", encoding="utf-8") as f:
            json.dump({"episodes": dict(sorted(episodes.items()))}, f, indent=1)
        os.replace(tmp, out_path)

    def work(rel, full):
        t = time.monotonic()
        try:
            dur, breaks = find_breaks(full)
        except Exception as e:          # one bad file shouldn't stop the run
            return rel, None, None, f"error: {e}", time.monotonic() - t
        return rel, dur, breaks, None, time.monotonic() - t

    with ThreadPoolExecutor(max_workers=max(1, args.jobs)) as pool:
        futs = [pool.submit(work, rel, full) for rel, full in todo]
        for fut in as_completed(futs):
            rel, dur, breaks, err, secs = fut.result()
            with lock:
                state["done"] += 1
                if err:
                    msg = err
                elif breaks is None:
                    msg = "skipped (short)"
                else:
                    episodes[rel] = {"duration": round(dur, 3), "breaks": breaks}
                    if breaks:
                        state["found"] += 1
                    msg = ", ".join(f"{int(b // 60)}:{b % 60:04.1f}" for b in breaks) or "none found"
                    state["since_save"] += 1
                    if state["since_save"] >= 5:
                        save()
                        state["since_save"] = 0
                print(f"[{state['done']}/{len(todo)}] {rel}: {msg} ({secs:.0f}s)", flush=True)
    save()
    print(f"Done: break points for {state['found']} of {len(todo)} checked. Wrote {out_path}",
          flush=True)


if __name__ == "__main__":
    sys.exit(main())
