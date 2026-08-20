#!/usr/bin/env python3
"""
generate_icon.py — renders the BatteryAlarm app icon (a horizontal battery
glyph on a rounded macOS-style background) at 1024x1024, then downsamples
it into every size Apple's iconutil expects inside an .iconset folder.

Run once (already run to produce the PNGs checked into Resources/AppIcon.iconset).
Requires: Pillow, numpy.
"""

import numpy as np
from PIL import Image, ImageDraw

SIZE = 1024
OUT_DIR = "Resources/AppIcon.iconset"

# ---- background: vertical gradient, clipped to a macOS-style rounded square ----
top_color = np.array([32, 40, 54])      # slate blue-gray
bottom_color = np.array([14, 18, 26])   # near-black

t = np.linspace(0, 1, SIZE).reshape(SIZE, 1, 1)
gradient = (top_color * (1 - t) + bottom_color * t).astype(np.uint8)
gradient = np.repeat(gradient, SIZE, axis=1)
bg = Image.fromarray(gradient, mode="RGB").convert("RGBA")

mask = Image.new("L", (SIZE, SIZE), 0)
mdraw = ImageDraw.Draw(mask)
corner_radius = int(SIZE * 0.225)  # approximates macOS "squircle" rounding
mdraw.rounded_rectangle([0, 0, SIZE - 1, SIZE - 1], radius=corner_radius, fill=255)

canvas = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
canvas.paste(bg, (0, 0), mask)
draw = ImageDraw.Draw(canvas)

# ---- battery glyph ----
body_w, body_h = 620, 340
nub_w, nub_h = 56, 150
gap = 16
total_w = body_w + gap + nub_w

start_x = (SIZE - total_w) // 2
start_y = (SIZE - body_h) // 2

body_rect = [start_x, start_y, start_x + body_w, start_y + body_h]
nub_x0 = start_x + body_w + gap
nub_y0 = start_y + (body_h - nub_h) // 2
nub_rect = [nub_x0, nub_y0, nub_x0 + nub_w, nub_y0 + nub_h]

outline_width = 30
outline_color = (255, 255, 255, 255)

draw.rounded_rectangle(body_rect, radius=64, outline=outline_color, width=outline_width)
draw.rounded_rectangle(nub_rect, radius=22, fill=outline_color)

# green fill showing a healthy charge level, inset from the outline
pad = outline_width + 22
fill_level = 0.74
fx0 = body_rect[0] + pad
fy0 = body_rect[1] + pad
fy1 = body_rect[3] - pad
inner_w = (body_rect[2] - pad) - fx0
fx1 = fx0 + inner_w * fill_level

green = (52, 199, 89, 255)  # systemGreen
draw.rounded_rectangle([fx0, fy0, fx1, fy1], radius=40, fill=green)

canvas.save(f"/tmp/icon_master.png")

# ---- export every size iconutil expects ----
sizes = {
    "icon_16x16.png": 16,
    "icon_16x16@2x.png": 32,
    "icon_32x32.png": 32,
    "icon_32x32@2x.png": 64,
    "icon_128x128.png": 128,
    "icon_128x128@2x.png": 256,
    "icon_256x256.png": 256,
    "icon_256x256@2x.png": 512,
    "icon_512x512.png": 512,
    "icon_512x512@2x.png": 1024,
}

for filename, px in sizes.items():
    resized = canvas.resize((px, px), Image.LANCZOS)
    resized.save(f"{OUT_DIR}/{filename}")

print(f"Wrote {len(sizes)} PNGs to {OUT_DIR}")
