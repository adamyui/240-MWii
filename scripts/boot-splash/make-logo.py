#!/usr/bin/env python3
"""Draws the boot-splash images: 240-MP's tape logo (assets/images/logo.svg,
the screensaver's bouncing logo) in each blink color, with a soft glow.

    python3 make-logo.py        (needs Pillow)

The PNGs are committed, so this is only needed to change the design.
Two sizes per color: 'sd' for a 720-wide CRT and 'hd' for a 1920-wide
screen, each 1/12 of the screen width (a bit under twice the screensaver's).
"""
import os
import re
from PIL import Image, ImageDraw, ImageFilter, ImageChops

HERE = os.path.dirname(os.path.abspath(__file__))
SVG = os.path.join(HERE, "..", "..", "assets", "images", "logo.svg")

COLORS = {                      # the order they blink in
    "white": (255, 255, 255),
    "blue":  (40, 150, 255),    # neon blue
    "green": (57, 255, 20),     # neon green
    "peach": (255, 160, 120),   # neon peach
}
SIZES = {"sd": 60, "hd": 160}   # logo width in pixels
SS = 8                          # supersampling for smooth edges
GLOW = 0.025                    # glow radius, as a share of the logo width


def subpaths():
    """The logo's path as polygons (it uses only M, L and Z, fill even-odd)."""
    d = re.search(r'\bd="([^"]+)"', open(SVG, encoding="utf-8").read()).group(1)
    vb = re.search(r'viewBox="([^"]+)"', open(SVG, encoding="utf-8").read()).group(1)
    vw, vh = (float(v) for v in vb.split()[2:])
    polys = []
    for part in re.findall(r"M[^MZ]*Z", d):
        nums = [float(n) for n in re.findall(r"-?\d+(?:\.\d+)?", part)]
        polys.append(list(zip(nums[0::2], nums[1::2])))
    return polys, vw, vh


def logo_masks(width, polys, vw, vh):
    """(logo, outline): the logo itself, and its outer edge filled in."""
    s = width * SS / vw
    w, h = round(vw * s), round(vh * s)
    mask = Image.new("L", (w, h), 0)
    outline = None
    for poly in polys:                 # even-odd: each ring flips the inside
        ring = Image.new("L", (w, h), 0)
        ImageDraw.Draw(ring).polygon([(x * s, y * s) for x, y in poly], fill=255)
        if outline is None:
            outline = ring             # the first ring is the outer edge
        mask = ImageChops.logical_xor(mask.convert("1"), ring.convert("1")).convert("L")
    size = (width, round(vh * width / vw))
    # Hard edges inside: a pixel is either logo or cut out (true black),
    # never a dim in-between line.
    logo = mask.resize(size, Image.BOX).point(lambda v: 255 if v >= 128 else 0)
    return logo, outline.resize(size, Image.BOX).point(lambda v: 255 if v >= 128 else 0)


def colored(masks, rgb, width):
    mask, outline = masks
    pad = round(width * GLOW * 3)
    m = Image.new("L", (mask.width + 2 * pad, mask.height + 2 * pad), 0)
    m.paste(mask, (pad, pad))
    o = Image.new("L", m.size, 0)
    o.paste(outline, (pad, pad))
    glow = o.filter(ImageFilter.GaussianBlur(width * GLOW)).point(lambda v: min(255, int(v * 1.1)))
    # The glow only outside the logo's outer edge: the cut-outs stay black.
    glow = ImageChops.subtract(glow.point(lambda v: v * 0.3), o)
    alpha = ImageChops.lighter(m, glow)
    # Glow in the color; the logo itself a little brighter (toward white).
    core = tuple(min(255, c + (255 - c) * 12 // 100) for c in rgb)
    img = Image.new("RGBA", m.size, rgb + (0,))
    img.paste(Image.new("RGBA", m.size, core + (255,)), (0, 0), m)
    img.putalpha(alpha)
    return img


def main():
    for f in os.listdir(HERE):
        if f.endswith(".png"):
            os.remove(os.path.join(HERE, f))
    polys, vw, vh = subpaths()
    for size, width in SIZES.items():
        mask = logo_masks(width, polys, vw, vh)
        for name, rgb in COLORS.items():
            colored(mask, rgb, width).save(os.path.join(HERE, f"logo-{name}-{size}.png"), optimize=True)
    print("wrote", ", ".join(f"logo-{c}-{s}.png" for s in SIZES for c in COLORS))


if __name__ == "__main__":
    main()
