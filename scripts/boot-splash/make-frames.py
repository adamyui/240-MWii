#!/usr/bin/env python3
"""Draws the boot-splash images: the VCR display's VHS cassette
(scripts/oled-clock.py, draw_vhs) as big pixel art in glowing blue neon.

    python3 make-frames.py        (needs Pillow)

The PNGs are committed, so this is only needed to change the design.

The cassette is split into layers the Plymouth script stacks:
    cassette.png      body, top stripe and label (never changes)
    tape-NN.png       tape wound on a reel, one image per pixel size
    hub-N.png         the reel hub and its three spokes, one per angle
Everything is drawn at the OLED's own resolution and then enlarged SCALE
times with hard edges, so it keeps the OLED's pixels; the glow is added
after enlarging. The reel offsets it prints go in 240mwii.script.
"""
import math
import os
from PIL import Image, ImageDraw, ImageFilter, ImageChops

HERE = os.path.dirname(os.path.abspath(__file__))

SCALE = 6            # 80-pixel-wide cassette -> 480 pixels (2/3 of a CRT)
PAD = 11             # room around each layer for the glow to fade out (OLED pixels)
CORE = (215, 240, 255)     # the lit tube: near-white blue
MID = (40, 120, 255)       # filled areas (wound tape, label): mid blue
GLOW = (0, 110, 255)       # the halo
GLOW_NEAR, GLOW_FAR = 1.2, 4.0   # blur radii, in OLED pixels

# Same geometry as oled-clock.py
W, H = 79, 43
R_HUB, R_EMPTY, R_FULL = 5, 6, 11
REEL_Y = 26
REEL_XS = (16, W - 16)
RADII = [R_EMPTY + 0.5 * k for k in range(int((R_FULL - R_EMPTY) * 2) + 1)]   # 6 .. 11
ANGLES = 6           # hub images across 120 degrees (three spokes repeat)


def neon(bright, mid=None):
    """bright / mid: 'L' masks at OLED size. Returns the enlarged RGBA layer."""
    size = (bright.width * SCALE, bright.height * SCALE)
    b = bright.resize(size, Image.NEAREST)
    m = mid.resize(size, Image.NEAREST) if mid else Image.new("L", size, 0)
    lit = ImageChops.lighter(b, m)
    near = lit.filter(ImageFilter.GaussianBlur(GLOW_NEAR * SCALE))
    far = lit.filter(ImageFilter.GaussianBlur(GLOW_FAR * SCALE))
    out = Image.new("RGBA", size)
    bp, mp, np_, fp = b.load(), m.load(), near.load(), far.load()
    op = out.load()
    for y in range(size[1]):
        for x in range(size[0]):
            g = min(1.0, np_[x, y] / 255 * 0.9 + fp[x, y] / 255 * 0.8)
            if bp[x, y]:
                c, a = CORE, 255
            elif mp[x, y]:
                c, a = MID, 255
            else:
                c, a = GLOW, int(255 * g)
                if a == 0:
                    continue
            op[x, y] = c + (a,)
    return out


def canvas(w, h):
    return Image.new("L", (w + 2 * PAD, h + 2 * PAD), 0)


def make_cassette():
    bright, mid = canvas(W + 1, H + 1), canvas(W + 1, H + 1)
    d, dm = ImageDraw.Draw(bright), ImageDraw.Draw(mid)
    o = PAD
    d.rounded_rectangle((o, o, o + W, o + H), radius=4, outline=255)       # body
    d.line((o + 5, o + 5, o + W - 5, o + 5), fill=255)                    # top stripe
    dm.rounded_rectangle((o + 30, o + 13, o + W - 30, o + 39), radius=2, fill=255)   # label
    for y in (18, 23, 28, 33):                                            # its lines
        dm.line((o + 33, o + y, o + W - 33, o + y), fill=0)
    d.rounded_rectangle((o + 30, o + 13, o + W - 30, o + 39), radius=2, outline=255)
    return neon(bright, mid)


REEL_BOX = 2 * R_FULL + 1     # one reel layer is this square (+ padding)


def make_tape(r):
    """The tape wound on a reel: a disc of radius r, hub hole left black."""
    bright, mid = canvas(REEL_BOX, REEL_BOX), canvas(REEL_BOX, REEL_BOX)
    c = PAD + R_FULL
    ImageDraw.Draw(mid).ellipse((c - r, c - r, c + r, c + r), fill=255)
    ImageDraw.Draw(bright).ellipse((c - r, c - r, c + r, c + r), outline=255)
    for img in (bright, mid):
        ImageDraw.Draw(img).ellipse((c - R_HUB, c - R_HUB, c + R_HUB, c + R_HUB), fill=0)
    return neon(bright, mid)


def make_hub(angle):
    """Three spokes (as the OLED draws them) inside the hub hole."""
    bright = canvas(REEL_BOX, REEL_BOX)
    d = ImageDraw.Draw(bright)
    c = PAD + R_FULL
    for k in range(3):
        a = angle + k * 2 * math.pi / 3
        d.line((c, c, round(c + R_HUB * math.cos(a)), round(c + R_HUB * math.sin(a))),
               fill=255, width=2)
    return neon(bright)


def main():
    for f in os.listdir(HERE):
        if f.endswith(".png"):
            os.remove(os.path.join(HERE, f))
    make_cassette().save(os.path.join(HERE, "cassette.png"), optimize=True)
    for i, r in enumerate(RADII):
        make_tape(r).save(os.path.join(HERE, f"tape-{i:02d}.png"), optimize=True)
    for k in range(ANGLES):
        make_hub(k * (2 * math.pi / 3) / ANGLES).save(
            os.path.join(HERE, f"hub-{k}.png"), optimize=True)
    print(f"wrote cassette.png, {len(RADII)} tape and {ANGLES} hub images")
    print("reel offsets:", [((x - R_FULL) * SCALE, (REEL_Y - R_FULL) * SCALE) for x in REEL_XS])


if __name__ == "__main__":
    main()
