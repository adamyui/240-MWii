#!/usr/bin/env python3
"""OLED status for 240-MP.
Idle: clock and date.  Video playing: VHS tape with spinning reels and a VCR counter.
Tape moves from the left reel to the right reel as the video progresses.
After boot it shows the video output the Pi started on (CRT or HDMI) for a
few seconds; while `240mp-display` switches outputs it shows the new one.
Brightness: set in 240-MP under Settings > VCR Display Brightness, which saves
app.oled_brightness (1-16) to 240-MP's config.json; this script watches that
file and applies changes right away. Commands on CONTROL_SOCKET work too:
    python3 -c 'import socket;s=socket.socket(socket.AF_UNIX,socket.SOCK_DGRAM);s.sendto(b"down","/tmp/240mp-oled.sock")'
"""
import glob
import json
import math
import os
import re
import signal
import socket
import sys
import threading
import time
from datetime import datetime

from PIL import ImageFont

MPV_SOCKET = "/tmp/240mp-mpv.sock"   # control socket 240-MP gives each mpv it launches
FPS = 12                             # animation frame rate
POLL_SECONDS = 0.5                   # how often to ask mpv what it's doing
SPIN_PER_FRAME = math.radians(24)    # reel rotation per frame while playing

VCR_FONT = os.environ.get("VCR_FONT", os.path.expanduser("~/oled/vcr.ttf"))       # 240-MP's VCR OSD Mono font
FALLBACK_FONT = "/usr/share/fonts/truetype/dejavu/DejaVuSansMono-Bold.ttf"

# Brightness commands, one per datagram:
#   "up" / "down"  one step brighter / dimmer (and show the bar)
#   "show" / "hide"  brightness mode on / off: the bar stays up while on
#   "toggle"       screen off / on
#   "switch crt" / "switch hdmi"  240mp-display is rebooting onto that output
CONTROL_SOCKET = "/tmp/240mp-oled.sock"
LEVELS = 16                          # brightness steps, 1..LEVELS
BRIGHTNESS_FILE = os.path.expanduser("~/oled/brightness")
OVERLAY_SECONDS = 1.5                # bar stays up this long after a step outside brightness mode
CONFIG_POLL_SECONDS = 0.1            # how often to check 240-MP's config.json
BOOT_BANNER_SECONDS = 5              # output mode shown this long after start-up
SWITCH_BANNER_SECONDS = 60           # "switching to" stays up until the reboot


def find_config():
    """240-MP's config.json (it lives in the home of whoever runs 240-MP,
    which may not be the user running this script)."""
    env = os.environ.get("CONFIG_240MP")
    if env:
        return env
    candidates = [os.path.expanduser("~/.local/share/240-MP/config.json")]
    candidates += sorted(glob.glob("/home/*/.local/share/240-MP/config.json"))
    candidates.append("/root/.local/share/240-MP/config.json")
    for c in candidates:
        if os.path.exists(c):
            return c
    return candidates[0]


def font(size):
    for path in (VCR_FONT, FALLBACK_FONT):
        try:
            return ImageFont.truetype(path, size)
        except OSError:
            continue
    return ImageFont.load_default()


TIME_FONT = font(26)       # "12:59"
AMPM_FONT = font(12)
DATE_FONT = font(16)       # "WED DEC 02"
STATUS_FONT = font(12)     # "PLAY" / "PAUSE" / "BRIGHTNESS"
COUNTER_FONT = font(16)    # "1:02:05"
BANNER_FONT = font(34)     # "HDMI" / "CRT"

# Screen layout (128x64). The panel's yellow strip is 16 rows along one long
# edge; which edge ends up at the bottom depends on how the box sits, set in
# 240-MP under Settings > VCR Display Orientation (app.oled_orientation):
#   NORMAL   panel turned 180 degrees: blue rows 0-47 on top, yellow 48-63 below
#   FLIPPED  panel as-is: yellow rows 0-15 on top, blue 16-63 below
WIDTH, HEIGHT = 128, 64
ORIENTATIONS = {
    #          rotate, yellow rows, blue rows
    "NORMAL": (2, (48, 63), (0, 47)),
    "FLIPPED": (0, (0, 15), (16, 63)),
}
DEFAULT_ORIENTATION = "NORMAL"
YELLOW, BLUE_TOP, BLUE_BOTTOM = None, 0, 0


def set_layout(name):
    """Point the drawing code at one orientation; returns its luma rotation."""
    global YELLOW, BLUE_TOP, BLUE_BOTTOM
    rotate, YELLOW, (BLUE_TOP, BLUE_BOTTOM) = ORIENTATIONS.get(name, ORIENTATIONS[DEFAULT_ORIENTATION])
    return rotate


set_layout(DEFAULT_ORIENTATION)


# --------------------------------------------------------------------------
# Brightness: changed from the knob's threads, sent to the display by the
# main loop (only one thread ever talks to the screen).
# --------------------------------------------------------------------------
class Brightness:
    def __init__(self):
        self.lock = threading.Lock()
        self.wake = threading.Event()    # wakes the main loop right away
        self.level = self._load()
        self.screen_on = True
        self.shown_until = 0.0           # brightness bar visible until (monotonic)
        self.mode = False                # brightness mode: bar stays up
        self.dirty = True               # needs sending to the display

    def _load(self):
        try:
            with open(BRIGHTNESS_FILE) as f:
                return min(max(int(f.read().strip()), 1), LEVELS)
        except (OSError, ValueError):
            return LEVELS

    def _save(self, level):
        try:
            with open(BRIGHTNESS_FILE, "w") as f:
                f.write(str(level))
        except OSError:
            pass

    def step(self, delta):
        with self.lock:
            self.level = min(max(self.level + delta, 1), LEVELS)
            self.screen_on = True        # turning the knob also wakes the screen
            self.shown_until = time.monotonic() + OVERLAY_SECONDS
            self.dirty = True
        self.wake.set()

    def toggle(self):
        with self.lock:
            self.screen_on = not self.screen_on
            self.shown_until = 0.0
            self.dirty = True
        self.wake.set()

    def apply(self, device):
        """Send the current level to the display (main loop only)."""
        with self.lock:
            if not self.dirty:
                return
            self.dirty = False
            level, on = self.level, self.screen_on
        if not on:
            device.hide()
            return
        device.show()
        device.contrast(round((level - 1) * 255 / (LEVELS - 1)))
        # Contrast alone barely dims an SSD1306; on the bottom few steps also
        # lower the pixel drive voltage (VCOMH) for a properly dark screen.
        device.command(0xDB, 0x00 if level <= 4 else 0x40)
        self._save(level)


    def set_level(self, level, show=True):
        """Jump to `level` (from the 240-MP setting); shows the bar if it changed."""
        level = min(max(level, 1), LEVELS)
        with self.lock:
            if level == self.level:
                return
            self.level = level
            self.screen_on = True
            if show:
                self.shown_until = time.monotonic() + OVERLAY_SECONDS
            self.dirty = True
        self.wake.set()

    def set_mode(self, on):
        with self.lock:
            self.mode = on
            if on:
                self.screen_on = True
                self.dirty = True
        self.wake.set()

    def screen_on_now(self):
        with self.lock:
            if not self.screen_on:
                self.screen_on = True
                self.dirty = True
        self.wake.set()

    def showing(self):
        return self.screen_on and (self.mode or time.monotonic() < self.shown_until)


# --------------------------------------------------------------------------
# Video output banner: "CRT" / "HDMI" after boot and while switching
# --------------------------------------------------------------------------
def booted_output():
    """CRT or HDMI: the output the Pi booted on (same test as 240mp-display)."""
    try:
        with open("/proc/cmdline") as f:
            cmdline = f.read()
    except OSError:
        cmdline = ""
    if re.search(r"video=Composite-1:[0-9]", cmdline):
        return "CRT"
    if re.search(r"video=HDMI-A-[0-9]+:[0-9n]", cmdline):
        return "HDMI"
    for path in glob.glob("/sys/class/drm/card*-HDMI-A-*/status"):
        try:
            with open(path) as f:
                if f.read().strip() == "connected":
                    return "HDMI"
        except OSError:
            pass
    return "CRT"


class Banner:
    def __init__(self, wake):
        self.lock = threading.Lock()
        self.wake = wake
        self.text, self.switching, self.until = "", False, 0.0

    def show(self, text, seconds, switching=False):
        with self.lock:
            self.text, self.switching = text, switching
            self.until = time.monotonic() + seconds
        self.wake.set()

    def current(self):
        """(text, switching) while the banner is up, else None."""
        with self.lock:
            if self.text and time.monotonic() < self.until:
                return self.text, self.switching
            return None


class Orientation:
    """Settings > VCR Display Orientation, read by the main loop."""
    def __init__(self, wake):
        self.wake = wake
        self.name = DEFAULT_ORIENTATION

    def set(self, name):
        name = name if name in ORIENTATIONS else DEFAULT_ORIENTATION
        if name != self.name:
            self.name = name
            self.wake.set()


def read_settings(path):
    """(app.oled_brightness or None, app.oled_orientation or None) from
    240-MP's config.json; (None, None) if it can't be read."""
    try:
        with open(path) as f:
            app = json.load(f).get("app", {})
    except (OSError, ValueError, AttributeError):
        return None, None
    if not isinstance(app, dict):
        return None, None
    try:
        level = int(app.get("oled_brightness"))
    except (ValueError, TypeError):
        level = None
    orient = app.get("oled_orientation")
    return level, (str(orient).upper() if orient else None)


def read_setting(path):
    """app.oled_brightness from 240-MP's config.json, or None."""
    return read_settings(path)[0]


def start_config_watch(bright, orientation):
    """Follow the Settings > VCR Display Brightness and Orientation values
    (background thread)."""
    path = find_config()
    level, orient = read_settings(path)
    if level is not None:
        bright.set_level(level, show=False)   # the setting wins over the saved file
    orientation.set(orient)

    def loop():
        last = None
        while True:
            try:
                st = os.stat(path)
                stamp = (st.st_mtime_ns, st.st_size)
            except OSError:
                stamp = None
            if stamp != last:
                last = stamp
                v, orient = read_settings(path)
                if v is not None:
                    bright.set_level(v)
                if v is not None or orient is not None:
                    orientation.set(orient)
                elif stamp is not None:
                    last = None      # maybe caught mid-write: read again next time
            time.sleep(CONFIG_POLL_SECONDS)

    threading.Thread(target=loop, daemon=True).start()


def start_control(bright, banner):
    """Listen for brightness commands from the knob script (background thread)."""
    try:
        os.unlink(CONTROL_SOCKET)
    except OSError:
        pass
    sock = socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM)
    sock.bind(CONTROL_SOCKET)
    os.chmod(CONTROL_SOCKET, 0o666)   # the knob script may run as another user
    actions = {
        b"up": lambda: bright.step(+1),
        b"down": lambda: bright.step(-1),
        b"show": lambda: bright.set_mode(True),
        b"hide": lambda: bright.set_mode(False),
        b"toggle": bright.toggle,
    }

    def loop():
        while True:
            try:
                msg = sock.recv(64).strip().lower()
            except OSError:
                return
            act = actions.get(msg)
            if act:
                act()
            elif msg in (b"switch crt", b"switch hdmi"):
                bright.set_mode(False)
                bright.screen_on_now()
                banner.show(msg.split()[1].decode().upper(), SWITCH_BANNER_SECONDS, switching=True)

    threading.Thread(target=loop, daemon=True).start()
    return sock


# --------------------------------------------------------------------------
# Ask mpv (via 240-MP's socket) whether something is playing
# --------------------------------------------------------------------------
PROPS = ["idle-active", "pause", "percent-pos", "time-pos"]


def player_status():
    """None when no video is playing, else {'paused', 'percent', 'time'}."""
    got = {}
    try:
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as s:
            s.settimeout(0.3)
            s.connect(MPV_SOCKET)
            for i, prop in enumerate(PROPS, 1):
                cmd = {"command": ["get_property", prop], "request_id": i}
                s.sendall((json.dumps(cmd) + "\n").encode())
            buf = b""
            while len(got) < len(PROPS):
                chunk = s.recv(4096)
                if not chunk:
                    break
                buf += chunk
                *lines, buf = buf.split(b"\n")
                for line in lines:
                    try:
                        msg = json.loads(line)
                    except ValueError:
                        continue
                    rid = msg.get("request_id")
                    if isinstance(rid, int) and 1 <= rid <= len(PROPS):
                        got[PROPS[rid - 1]] = msg.get("data")
    except OSError:          # no socket / refused / timeout -> nothing playing
        return None
    if got.get("idle-active") or got.get("time-pos") is None:
        return None
    return {
        "paused": bool(got.get("pause")),
        "percent": float(got.get("percent-pos") or 0.0),
        "time": float(got.get("time-pos") or 0.0),
    }


# --------------------------------------------------------------------------
# Drawing
# --------------------------------------------------------------------------
R_HUB, R_EMPTY, R_FULL = 5, 6, 11    # reel radii in pixels


def tape_radius(fraction):
    """Radius of tape wound on a reel holding `fraction` (0..1) of the tape.
    Area-based, so it changes like a real spool."""
    fraction = min(max(fraction, 0.0), 1.0)
    return math.sqrt(R_EMPTY ** 2 + (R_FULL ** 2 - R_EMPTY ** 2) * fraction)


def draw_reel(d, cx, cy, fraction, angle):
    r = tape_radius(fraction)
    d.ellipse((cx - r, cy - r, cx + r, cy + r), fill="white")                  # wound tape
    d.ellipse((cx - R_HUB, cy - R_HUB, cx + R_HUB, cy + R_HUB), fill="black")  # hub
    for k in range(3):                                                        # 3 spokes
        a = angle + k * 2 * math.pi / 3
        d.line((cx, cy, round(cx + R_HUB * math.cos(a)), round(cy + R_HUB * math.sin(a))),
               fill="white", width=2)


def draw_vhs(d, x0, y0, percent, angle):
    """80x44 cassette with its top-left corner at (x0, y0)."""
    w, h = 79, 43
    d.rounded_rectangle((x0, y0, x0 + w, y0 + h), radius=4, outline="white", fill="black")
    d.line((x0 + 5, y0 + 5, x0 + w - 5, y0 + 5), fill="white")                 # top stripe
    p = percent / 100.0
    cy = y0 + 26
    draw_reel(d, x0 + 16, cy, 1.0 - p, angle)                                 # supply reel
    draw_reel(d, x0 + w - 16, cy, p, angle)                                   # take-up reel
    d.rounded_rectangle((x0 + 30, y0 + 13, x0 + w - 30, y0 + 39), radius=2, fill="white")  # label
    for y in (18, 23, 28, 33):
        d.line((x0 + 33, y0 + y, x0 + w - 33, y0 + y), fill="black")


def centered_text(d, text, fnt, cx, top=None, box=None):
    """Draw text centred on x=cx; vertically either at `top` or centred in box=(y1, y2)."""
    l, t, r, b = d.textbbox((0, 0), text, font=fnt)
    x = cx - (r - l) / 2 - l
    y = top - t if box is None else (box[0] + box[1] + 1 - (b - t)) / 2 - t
    d.text((round(x), round(y)), text, font=fnt, fill="white")


def draw_playing(d, status, angle):
    # Yellow strip: VCR counter
    t = int(status["time"])
    counter = f"{t // 3600}:{t % 3600 // 60:02d}:{t % 60:02d}"
    centered_text(d, counter, COUNTER_FONT, WIDTH // 2, box=YELLOW)
    # Blue area: tape on the left, big play/pause icon on the right
    y = BLUE_TOP
    draw_vhs(d, 0, y + 2, status["percent"], angle)
    cx = 106
    if status["paused"]:
        d.rectangle((cx - 9, y + 6, cx - 4, y + 27), fill="white")
        d.rectangle((cx + 4, y + 6, cx + 9, y + 27), fill="white")
        centered_text(d, "PAUSE", STATUS_FONT, cx, top=y + 33)
    else:
        d.polygon([(cx - 8, y + 6), (cx - 8, y + 27), (cx + 11, y + 16)], fill="white")
        centered_text(d, "PLAY", STATUS_FONT, cx, top=y + 33)


def draw_analog(d, cx, cy, r, now):
    """Small analog clock face with hour and minute hands."""
    d.ellipse((cx - r, cy - r, cx + r, cy + r), outline="white", width=2)
    for k in range(12):                                   # hour ticks, longer at 12/3/6/9
        a = math.radians(k * 30)
        inner = r - (5 if k % 3 == 0 else 3)
        d.line((round(cx + inner * math.sin(a)), round(cy - inner * math.cos(a)),
                round(cx + (r - 2) * math.sin(a)), round(cy - (r - 2) * math.cos(a))),
               fill="white")
    minute_a = math.radians(now.minute * 6)
    hour_a = math.radians((now.hour % 12) * 30 + now.minute * 0.5)
    d.line((cx, cy, round(cx + r * 0.75 * math.sin(minute_a)), round(cy - r * 0.75 * math.cos(minute_a))),
           fill="white", width=2)                         # minute hand
    d.line((cx, cy, round(cx + r * 0.5 * math.sin(hour_a)), round(cy - r * 0.5 * math.cos(hour_a))),
           fill="white", width=3)                         # hour hand
    d.ellipse((cx - 2, cy - 2, cx + 2, cy + 2), fill="white")


def draw_clock(d, now):
    # Yellow strip: date.  Blue area below: analog clock icon + 12-hour time.
    centered_text(d, now.strftime("%a %b %d").upper(), DATE_FONT, WIDTH // 2, box=YELLOW)
    y = BLUE_TOP
    draw_analog(d, 22, y + 24, 20, now)
    hour12 = now.hour % 12 or 12
    centered_text(d, f"{hour12}:{now.minute:02d}", TIME_FONT, 87, top=y + 7)
    centered_text(d, "AM" if now.hour < 12 else "PM", AMPM_FONT, 87, top=y + 33)


def draw_banner(d, text, switching):
    """The video output, big: after boot, or while switching (then rebooting)."""
    if switching and YELLOW[0] > BLUE_TOP:       # yellow strip at the bottom
        centered_text(d, "SWITCHING TO", STATUS_FONT, WIDTH // 2, top=BLUE_TOP + 1)
        centered_text(d, text, BANNER_FONT, WIDTH // 2, box=(BLUE_TOP + 14, BLUE_BOTTOM))
        centered_text(d, "REBOOTING", DATE_FONT, WIDTH // 2, box=YELLOW)
    elif switching:                             # yellow strip on top
        centered_text(d, "SWITCHING TO", DATE_FONT, WIDTH // 2, box=YELLOW)
        centered_text(d, text, BANNER_FONT, WIDTH // 2, box=(BLUE_TOP, BLUE_BOTTOM - 13))
        centered_text(d, "REBOOTING", STATUS_FONT, WIDTH // 2, box=(BLUE_BOTTOM - 12, BLUE_BOTTOM))
    else:
        centered_text(d, "VIDEO OUTPUT", DATE_FONT, WIDTH // 2, box=YELLOW)
        centered_text(d, text, BANNER_FONT, WIDTH // 2, box=(BLUE_TOP, BLUE_BOTTOM))


def draw_brightness(d, level):
    """Brightness bar over the blue area while the knob is being turned."""
    d.rectangle((0, BLUE_TOP, WIDTH - 1, BLUE_BOTTOM), fill="black")
    centered_text(d, "BRIGHTNESS", STATUS_FONT, WIDTH // 2, top=BLUE_TOP + 4)
    x0, x1, y0, y1 = 4, WIDTH - 5, BLUE_TOP + 22, BLUE_TOP + 40
    d.rectangle((x0, y0, x1, y1), outline="white")
    inner = x1 - x0 - 3                                   # usable width inside the frame
    for i in range(level):                                # one block per step
        sx = x0 + 2 + i * inner // LEVELS
        ex = x0 + 2 + (i + 1) * inner // LEVELS - 2
        d.rectangle((sx, y0 + 3, ex, y1 - 3), fill="white")


# --------------------------------------------------------------------------
# Main loop
# --------------------------------------------------------------------------
def main():
    from luma.core.interface.serial import i2c
    from luma.core.render import canvas
    from luma.oled.device import ssd1306

    signal.signal(signal.SIGTERM, lambda *a: sys.exit(0))   # clean exit clears screen
    device = ssd1306(i2c(port=1, address=0x3C), width=WIDTH, height=HEIGHT, rotate=set_layout(DEFAULT_ORIENTATION))

    bright = Brightness()
    banner = Banner(bright.wake)
    banner.show(booted_output(), BOOT_BANNER_SECONDS)
    orientation = Orientation(bright.wake)
    start_config_watch(bright, orientation)
    shown_orientation = DEFAULT_ORIENTATION
    try:
        control = start_control(bright, banner)   # noqa: F841 -- keep the socket open
    except OSError as e:
        print(f"oled-clock: control socket disabled ({e})", file=sys.stderr, flush=True)

    status, last_poll, angle = None, 0.0, 0.0
    while True:
        start = time.monotonic()
        bright.apply(device)
        if start - last_poll >= POLL_SECONDS:
            status, last_poll = player_status(), start
        if orientation.name != shown_orientation:     # Settings > VCR Display Orientation
            shown_orientation = orientation.name
            device.rotate = set_layout(shown_orientation)   # luma rotates each frame by this
        overlay = bright.showing()
        shown = banner.current()
        if bright.screen_on:
            with canvas(device) as d:
                if shown:
                    draw_banner(d, *shown)
                elif status:
                    if not status["paused"]:
                        angle = (angle + SPIN_PER_FRAME) % (2 * math.pi)
                        status["time"] += 1.0 / FPS      # keep the counter smooth between polls
                    draw_playing(d, status, angle)
                else:
                    draw_clock(d, datetime.now())
                if overlay:
                    draw_brightness(d, bright.level)
        if status or overlay:
            wait = max(0.0, 1.0 / FPS - (time.monotonic() - start))
        else:
            wait = POLL_SECONDS                          # idle: check for playback twice a second
        bright.wake.wait(wait)                           # a knob turn cuts the wait short
        bright.wake.clear()


if __name__ == "__main__":
    main()
