#!/usr/bin/env python3
"""Rotary knob -> keyboard keys for 240-MP.
Turn = Up/Down, short press = Enter (select), long press = Esc (back).
Keep holding for 8 seconds = reboot on the other display (CRT <-> HDMI),
via `240mp-display toggle`. Works with no picture, so it gets you back when
the Pi has booted to a screen you can't see.

Each turn sends F24 first, then Up/Down. F24 marks the Up/Down as the knob's:
in the 240-MWii tile interface the app then steps through the tiles left to
right (and on to buttons like SETTINGS) instead of moving a row. Everything
else ignores F24, so lists, mpv and RetroArch see the same Up/Down as ever."""
import os
import subprocess
import threading
from signal import pause

from gpiozero import RotaryEncoder, Button
from evdev import UInput, ecodes as e

PIN_A, PIN_B = 17, 27
PIN_SW = 22
CW_KEY, CCW_KEY = e.KEY_DOWN, e.KEY_UP
KNOB_MARK = e.KEY_F24     # sent before each turn's key (see above)
HOLD_SECONDS = 0.8         # hold this long for "Back"
TOGGLE_SECONDS = 8.0       # keep holding this long to switch CRT <-> HDMI

# Advertise a full set of keys so the system treats this as a real keyboard
ui = UInput({e.EV_KEY: list(range(1, 128)) + [KNOB_MARK]}, name="240mp-knob")


def tap(key):
    ui.write(e.EV_KEY, key, 1); ui.syn()
    ui.write(e.EV_KEY, key, 0); ui.syn()


def turn(key):
    tap(KNOB_MARK)
    tap(key)


knob = RotaryEncoder(PIN_A, PIN_B, max_steps=0)
knob.when_rotated_clockwise = lambda: turn(CW_KEY)
knob.when_rotated_counter_clockwise = lambda: turn(CCW_KEY)

button = Button(PIN_SW, hold_time=HOLD_SECONDS, bounce_time=0.05)
held = False
toggle_timer = None


def toggle_display():
    # 240mp-display edits /boot/firmware/config.txt and reboots, so it needs root.
    print("240mp-knob: button held 8 s, switching display", flush=True)
    cmd = ["/usr/local/bin/240mp-display", "toggle"]
    if os.geteuid() != 0:
        cmd = ["sudo", "-n"] + cmd
    try:
        rc = subprocess.run(cmd).returncode
        if rc != 0:
            print("240mp-knob: 240mp-display failed (exit %d)" % rc, flush=True)
    except OSError as err:
        print("240mp-knob: can't run 240mp-display: %s" % err, flush=True)


def on_pressed():
    global toggle_timer
    toggle_timer = threading.Timer(TOGGLE_SECONDS, toggle_display)
    toggle_timer.daemon = True
    toggle_timer.start()


def on_held():
    global held
    held = True
    tap(e.KEY_ESC)


def on_released():
    global held, toggle_timer
    if toggle_timer:              # let go before 8 s: no display switch
        toggle_timer.cancel()
        toggle_timer = None
    if not held:
        tap(e.KEY_ENTER)
    held = False


button.when_pressed = on_pressed
button.when_held = on_held
button.when_released = on_released
pause()
