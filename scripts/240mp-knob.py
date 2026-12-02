#!/usr/bin/env python3
"""Rotary knob -> keyboard keys for 240-MP.
Turn = Up/Down, short press = Enter (select), long press = Esc (back).
Push in and turn counterclockwise at least 45 degrees = OLED brightness
mode: turning then changes the screen's brightness instead of scrolling.
A click, a long press, or a few seconds without turning goes back to normal."""
import math
import socket
import threading
from signal import pause

from gpiozero import RotaryEncoder, Button
from evdev import UInput, ecodes as e

PIN_A, PIN_B = 17, 27
PIN_SW = 22
CW_KEY, CCW_KEY = e.KEY_DOWN, e.KEY_UP
HOLD_SECONDS = 0.8         # hold this long (without turning) for "Back"
DETENTS_PER_TURN = 20      # clicks in one full turn of the knob (KY-040: 20)
BRIGHTNESS_ANGLE = 45      # push in + turn left this far = brightness mode
MODE_TIMEOUT = 3.0         # brightness mode ends after this long without turning
OLED_SOCKET = "/tmp/240mp-oled.sock"   # the OLED clock listens here

STEPS_TO_ENTER = max(1, math.ceil(BRIGHTNESS_ANGLE * DETENTS_PER_TURN / 360))

# Advertise a full set of keys so the system treats this as a real keyboard
ui = UInput({e.EV_KEY: list(range(1, 128))}, name="240mp-knob")
ui_lock = threading.Lock()     # keys come from GPIO and timer threads
oled = socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM)

state = threading.Lock()
pressed = False
turned_while_pressed = False   # this press is a push-and-turn, not a click
held = False                   # this press already sent Back
ccw_steps = 0                  # net left turns during this press
brightness_mode = False
mode_timer = None


def tap(key):
    with ui_lock:
        ui.write(e.EV_KEY, key, 1); ui.syn()
        ui.write(e.EV_KEY, key, 0); ui.syn()


def tell_oled(cmd):
    try:
        oled.sendto(cmd.encode(), OLED_SOCKET)
    except OSError:
        pass                # clock not running: nothing to do


# ── Brightness mode (call with `state` held) ─────────────────────────────────
def restart_mode_timer():
    global mode_timer
    if mode_timer:
        mode_timer.cancel()
    mode_timer = threading.Timer(MODE_TIMEOUT, mode_timed_out)
    mode_timer.daemon = True
    mode_timer.start()


def enter_mode():
    global brightness_mode
    brightness_mode = True
    tell_oled("show")
    restart_mode_timer()


def exit_mode():
    global brightness_mode, mode_timer
    brightness_mode = False
    if mode_timer:
        mode_timer.cancel()
        mode_timer = None
    tell_oled("hide")


def mode_timed_out():
    with state:
        if brightness_mode and not pressed:
            exit_mode()
        elif brightness_mode:
            restart_mode_timer()       # still holding the knob: keep it open


# ── Knob ─────────────────────────────────────────────────────────────────────
def turned(clockwise):
    global turned_while_pressed, ccw_steps
    with state:
        if brightness_mode:
            tell_oled("up" if clockwise else "down")
            restart_mode_timer()
            if pressed:
                turned_while_pressed = True
            return
        if pressed:
            # Pushed in: never scroll. Far enough left starts brightness mode.
            turned_while_pressed = True
            ccw_steps = max(0, ccw_steps + (-1 if clockwise else 1))
            if ccw_steps >= STEPS_TO_ENTER:
                enter_mode()
            return
    tap(CW_KEY if clockwise else CCW_KEY)


knob = RotaryEncoder(PIN_A, PIN_B, max_steps=0)
knob.when_rotated_clockwise = lambda: turned(True)
knob.when_rotated_counter_clockwise = lambda: turned(False)


# ── Button ───────────────────────────────────────────────────────────────────
def on_pressed():
    global pressed, turned_while_pressed, held, ccw_steps
    with state:
        pressed = True
        turned_while_pressed = False
        held = False
        ccw_steps = 0


def on_held():
    global held
    with state:
        if turned_while_pressed:           # push-and-turn, not a long press
            return
        held = True
        if brightness_mode:                # long press just leaves brightness mode
            exit_mode()
            return
    tap(e.KEY_ESC)


def on_released():
    global pressed
    with state:
        pressed = False
        if turned_while_pressed or held:   # gesture already handled
            if brightness_mode:
                restart_mode_timer()
            return
        if brightness_mode:                # a click leaves brightness mode
            exit_mode()
            return
    tap(e.KEY_ENTER)


button = Button(PIN_SW, hold_time=HOLD_SECONDS, bounce_time=0.05)
button.when_pressed = on_pressed
button.when_held = on_held
button.when_released = on_released
pause()
