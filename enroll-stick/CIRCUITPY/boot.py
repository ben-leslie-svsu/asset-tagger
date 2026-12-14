# Enrollment stick - runs once at plug-in, before code.py.
#
# With hide_drive = yes in enroll.txt, the CIRCUITPY drive and the serial
# console are switched off unless button A is held while plugging in. Then
# someone who plugs the stick into a computer can't just open enroll.txt.
# To edit it: hold A, plug in, let go once the drive appears.
#
# This stops casual reading only: anyone with the stick and the right tools
# can still read its memory. Never put an account on it that can do more
# than enroll devices.

import time
import board
import digitalio
import storage
import usb_cdc

import enroll_script as es

# hide_drive = yes hides the drive even when enroll.txt has mistakes: a typo
# must not leave the file (and any password in it) readable. Holding A still
# brings the drive back to fix it. The drive is left showing only when A could
# NOT bring it back: the file can't be read at all, or A's pin doesn't exist.
hide = False
pin = None
try:
    with open('/enroll.txt') as f:
        cfg = es.parse(f.read())
    if cfg.setting_bool('hide_drive'):
        pin = getattr(board, es.hardware(cfg)['buttons'][0][1])
        hide = True
except Exception:
    hide = False          # no readable config or no button A: keep the drive so it can be fixed

if hide:
    btn = digitalio.DigitalInOut(pin)
    btn.direction = digitalio.Direction.INPUT
    btn.pull = digitalio.Pull.UP
    time.sleep(0.05)
    held = not btn.value
    btn.deinit()
    if not held:
        storage.disable_usb_drive()
        usb_cdc.disable()
