#!/usr/bin/env python3
"""Renders Wayfare's original app icon: a location arrow on a soft gradient (1024x1024 PNG)."""
import sys
from PIL import Image, ImageDraw, ImageFilter

SIZE = 1024
out = sys.argv[1] if len(sys.argv) > 1 else "Wayfare/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png"

# Diagonal gradient: teal (top-left) to deep indigo (bottom-right).
top, bottom = (56, 214, 196), (54, 72, 196)
grad = Image.new("RGB", (SIZE, SIZE))
px = grad.load()
for y in range(SIZE):
    for x in range(SIZE):
        t = (x + y) / (2 * (SIZE - 1))
        t = t * t * (3 - 2 * t)
        px[x, y] = tuple(int(top[i] + (bottom[i] - top[i]) * t) for i in range(3))

# Soft highlight glow at the top.
glow = Image.new("L", (SIZE, SIZE), 0)
ImageDraw.Draw(glow).ellipse((-200, -520, 1224, 520), fill=90)
glow = glow.filter(ImageFilter.GaussianBlur(120))
grad = Image.composite(Image.new("RGB", (SIZE, SIZE), (255, 255, 255)), grad, glow)

# Location arrow (navigation glyph) pointing up-right, centred.
s = SIZE / 1024
arrow = [(745, 279), (300, 470), (498, 528), (556, 726)]
arrow = [(x * s, y * s) for x, y in arrow]

shadow = Image.new("L", (SIZE, SIZE), 0)
ImageDraw.Draw(shadow).polygon([(x + 10, y + 22) for x, y in arrow], fill=110)
shadow = shadow.filter(ImageFilter.GaussianBlur(26))
grad = Image.composite(Image.new("RGB", (SIZE, SIZE), (20, 30, 80)), grad, shadow)

mask = Image.new("L", (SIZE * 4, SIZE * 4), 0)
ImageDraw.Draw(mask).polygon([(x * 4, y * 4) for x, y in arrow], fill=255)
mask = mask.resize((SIZE, SIZE), Image.LANCZOS)
grad = Image.composite(Image.new("RGB", (SIZE, SIZE), (255, 255, 255)), grad, mask)

grad.save(out, "PNG")
print("wrote", out)
