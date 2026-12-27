"""Draws the app icon: Slieve Donard's real contours from the terrain data, with a summit mark."""
import sys
from pathlib import Path
import numpy as np
from PIL import Image, ImageDraw

root = Path(__file__).resolve().parent.parent
raw = (root / "MapData/mourne10.nit").read_bytes()
cols, rows, e0, n0, cell = np.frombuffer(raw, "<i4", 5, 4)
grid = np.frombuffer(raw, "<i2", cols * rows, 24).reshape(rows, cols) / 10

# Smoothed, because an icon is read at a glance.
grid = np.where(grid < -100, 0, grid)
for _ in range(4):
    for ax in (0, 1):
        grid = sum(np.roll(grid, k, ax) for k in range(-4, 5)) / 9

# About 1.9 km either side of the summit, at Irish Grid J 358 277.
c, r, half = (335796 - e0) / cell, (327693 - n0) / cell, 190
S = 2048
ys, xs = np.mgrid[0:S, 0:S].astype(float)
gx, gy = c + (xs / S - 0.5) * 2 * half, r - (ys / S - 0.5) * 2 * half
i, j = np.floor(gx).astype(int), np.floor(gy).astype(int)
fx, fy = gx - i, gy - j
i, j = np.clip(i, 0, cols - 2), np.clip(j, 0, rows - 2)
h = (grid[j, i] * (1 - fx) + grid[j, i + 1] * fx) * (1 - fy) + (grid[j + 1, i] * (1 - fx) + grid[j + 1, i + 1] * fx) * fy
h = np.where(h < -100, 0, h)
slope = np.maximum(np.hypot(*np.gradient(h)), 1e-3)
step = 90
near = np.abs((h / step + 0.5) % 1 - 0.5) * step / slope
line = np.clip(11 - near, 0, 1)[..., None]
bg, ink = np.array([0x1D, 0x6B, 0x41]), np.array([0xDC, 0xEB, 0xDD])
img = Image.fromarray((bg * (1 - line) + ink * line).astype("uint8"))
d = ImageDraw.Draw(img)
m = S / 2
d.polygon([(m, m - 190), (m + 190, m + 140), (m - 190, m + 140)], fill="#C7401B", outline="#1D6B41", width=30)
img.resize((1024, 1024), Image.LANCZOS).save(root / "App/Assets.xcassets/AppIcon.appiconset/icon.png")
