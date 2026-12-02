#!/usr/bin/env python3
"""Rotary knob -> keyboard keys for 240-MP.
Turn = Up/Down, short press = Enter (select), long press = Esc (back).
Keep holding for 6 seconds = shut the Pi down."""
import subprocess
import threading
from signal import pause

from gpiozero import RotaryEncoder, Button
from evdev import UInput, ecodes as e

PIN_A, PIN_B = 17, 27
PIN_SW = 22
CW_KEY, CCW_KEY = e.KEY_DOWN, e.KEY_UP
HOLD_SECONDS = 0.8         # hold this long for "Back"
SHUTDOWN_SECONDS = 6.0     # keep holding this long to power off

# Advertise a full set of keys so the system treats this as a real keyboard
ui = UInput({e.EV_KEY: list(range(1, 128))}, name="240mp-knob")


def tap(key):
    ui.write(e.EV_KEY, key, 1); ui.syn()
    ui.write(e.EV_KEY, key, 0); ui.syn()


knob = RotaryEncoder(PIN_A, PIN_B, max_steps=0)
knob.when_rotated_clockwise = lambda: tap(CW_KEY)
knob.when_rotated_counter_clockwise = lambda: tap(CCW_KEY)

button = Button(PIN_SW, hold_time=HOLD_SECONDS, bounce_time=0.05)
held = False
shutdown_timer = None


def shut_down():
    # systemd stops 240-MP and everything else cleanly first.
    print("240mp-knob: button held, shutting down", flush=True)
    for cmd in (["systemctl", "poweroff"], ["sudo", "-n", "systemctl", "poweroff"]):
        try:
            if subprocess.run(cmd).returncode == 0:
                return
        except OSError:
            pass


def on_pressed():
    global shutdown_timer
    shutdown_timer = threading.Timer(SHUTDOWN_SECONDS, shut_down)
    shutdown_timer.daemon = True
    shutdown_timer.start()


def on_held():
    global held
    held = True
    tap(e.KEY_ESC)


def on_released():
    global held, shutdown_timer
    if shutdown_timer:            # let go before 6 s: no shutdown
        shutdown_timer.cancel()
        shutdown_timer = None
    if not held:
        tap(e.KEY_ENTER)
    held = False


button.when_pressed = on_pressed
button.when_held = on_held
button.when_released = on_released
pause()
