#!/usr/bin/env python3
"""Generates MRX's own red-and-black wallpapers (original artwork, drawn in code).

    python3 scripts/make-wallpapers.py            # writes assets/wallpapers/*.jpg and the two built-in .png
Needs Pillow and NumPy. Output is deterministic (fixed seeds)."""
import math, os, random
import numpy as np
from PIL import Image, ImageDraw, ImageFilter

W, H = 2560, 1440
RED = (214, 40, 48)
DEEP = (92, 10, 18)
INK = (9, 9, 11)
OUT = os.path.join(os.path.dirname(__file__), "..", "assets", "wallpapers")

def lerp(a, b, t): return tuple(int(a[i] + (b[i] - a[i]) * t) for i in range(3))
def vgrad(top, bottom):
    t = np.linspace(0, 1, H)[:, None, None]
    a = np.array(top, float)[None, None, :]; b = np.array(bottom, float)[None, None, :]
    return Image.fromarray((a + (b - a) * t).repeat(W, 1).astype(np.uint8))
def glow(img, cx, cy, r, color, strength=1.0):
    y, x = np.ogrid[:H, :W]
    d = np.sqrt((x - cx) ** 2 + (y - cy) ** 2) / r
    k = np.clip(1 - d, 0, 1) ** 2.2 * strength
    arr = np.asarray(img).astype(float)
    arr += k[..., None] * np.array(color, float)[None, None, :]
    return Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8))
def grain(img, amount=5, seed=1):
    rng = np.random.default_rng(seed)
    arr = np.asarray(img).astype(float) + rng.normal(0, amount, (H, W, 1))
    return Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8))
def save(img, name):
    img = grain(img)
    img.convert("RGB").save(os.path.join(OUT, name + ".jpg"), quality=86, optimize=True, progressive=True)
    print("wrote", name)

def eclipse():
    img = vgrad((14, 6, 8), INK)
    img = glow(img, W * .5, H * .46, 900, (170, 20, 30), 1.0)
    d = ImageDraw.Draw(img)
    cx, cy, r = W // 2, int(H * .46), 270
    for i in range(1, 7):
        d.ellipse([cx - r - i * 46, cy - r - i * 46, cx + r + i * 46, cy + r + i * 46], outline=lerp(RED, INK, i / 7), width=2)
    d.ellipse([cx - r - 6, cy - r - 6, cx + r + 6, cy + r + 6], fill=RED)
    d.ellipse([cx - r + 34, cy - r + 6, cx + r + 34, cy + r + 6], fill=(8, 8, 10))
    return img

def mountains():
    img = vgrad((24, 6, 10), (60, 8, 14))
    img = glow(img, W * .68, H * .55, 760, (200, 40, 40), .9)
    d = ImageDraw.Draw(img)
    sx, sy, sr = int(W * .68), int(H * .5), 200
    d.ellipse([sx - sr, sy - sr, sx + sr, sy + sr], fill=RED)
    rnd = random.Random(7)
    for layer in range(5):
        base = H * (.55 + layer * .09)
        amp = 220 - layer * 30
        col = lerp((70, 10, 18), (6, 6, 8), layer / 4)
        pts = [(0, H)]
        x = 0
        y = base
        while x <= W + 80:
            y = base - abs(math.sin(x / (260 + layer * 40) + layer)) * amp * (0.5 + rnd.random() * .5)
            pts.append((x, y)); x += 40
        pts.append((W, H))
        d.polygon(pts, fill=col)
    return img.filter(ImageFilter.GaussianBlur(.6))

def waves():
    img = Image.new("RGB", (W, H), INK)
    d = ImageDraw.Draw(img)
    r = 96
    for row in range(-1, H // (r // 2) + 2):
        for col in range(-1, W // (2 * r) + 2):
            cx = col * 2 * r + (r if row % 2 else 0)
            cy = row * (r // 2) + r
            for k in range(5, 0, -1):
                rr = r * k / 5
                shade = lerp(DEEP, (40, 6, 10), k / 5)
                d.pieslice([cx - rr, cy - rr, cx + rr, cy + rr], 180, 360, fill=shade, outline=(150, 22, 30), width=2)
    vign = glow(Image.new("RGB", (W, H), (0, 0, 0)), W / 2, H / 2, 1500, (255, 255, 255), 1.0)
    arr = np.asarray(img).astype(float) * (0.15 + 0.85 * np.asarray(vign).astype(float) / 255)
    return Image.fromarray(arr.astype(np.uint8))

def blossoms():
    img = vgrad((12, 6, 8), (28, 6, 10))
    d = ImageDraw.Draw(img, "RGBA")
    rnd = random.Random(21)
    def branch(x, y, ang, length, width, depth):
        if depth == 0 or length < 14: return
        x2 = x + math.cos(ang) * length; y2 = y + math.sin(ang) * length
        d.line([x, y, x2, y2], fill=(78, 22, 28, 255), width=max(2, int(width)))
        if depth <= 3:
            for _ in range(3):
                bx = x2 + rnd.uniform(-26, 26); by = y2 + rnd.uniform(-26, 26)
                br = rnd.uniform(5, 11)
                d.ellipse([bx - br, by - br, bx + br, by + br], fill=(214, 40, 48, rnd.randint(150, 235)))
        branch(x2, y2, ang + rnd.uniform(.2, .6), length * .74, width * .7, depth - 1)
        branch(x2, y2, ang - rnd.uniform(.25, .7), length * .72, width * .7, depth - 1)
    branch(-40, H * .9, -0.55, 300, 20, 8)
    branch(W + 40, H * .1, math.pi - .6, 260, 18, 8)
    for _ in range(70):
        px, py, pr = rnd.randint(0, W), rnd.randint(0, H), rnd.uniform(3, 7)
        d.ellipse([px - pr, py - pr, px + pr, py + pr], fill=(214, 40, 48, rnd.randint(60, 150)))
    return glow(img, W * .5, H * .5, 1100, (90, 10, 16), .55)

def grid():
    img = vgrad(INK, (30, 6, 10))
    img = glow(img, W / 2, H * .6, 900, (150, 18, 28), .8)
    d = ImageDraw.Draw(img)
    hor = int(H * .58)
    for i in range(1, 22):
        y = hor + (i / 21) ** 2.1 * (H - hor)
        d.line([0, y, W, y], fill=lerp(DEEP, RED, i / 21), width=2)
    for i in range(-30, 31):
        d.line([W / 2 + i * 26, hor, W / 2 + i * 190, H], fill=lerp(DEEP, RED, .35), width=2)
    d.ellipse([W // 2 - 190, hor - 190, W // 2 + 190, hor + 190], fill=RED)
    return img

def smoke():
    rng = np.random.default_rng(3)
    base = np.zeros((H // 8, W // 8))
    for o in range(5):
        s = 2 ** o
        small = rng.random((max(2, H // (8 * 16) * s), max(2, W // (8 * 16) * s)))
        layer = np.asarray(Image.fromarray((small * 255).astype(np.uint8)).resize((W // 8, H // 8), Image.BICUBIC)) / 255
        base += layer / (1.7 ** o)
    base = (base - base.min()) / (base.max() - base.min())
    n = np.asarray(Image.fromarray((base * 255).astype(np.uint8)).resize((W, H), Image.BICUBIC)).astype(float) / 255
    k = np.clip((n - .35) * 2.2, 0, 1) ** 1.6
    arr = np.zeros((H, W, 3))
    arr += np.array(INK) + k[..., None] * (np.array(RED) - np.array(INK)) * .85
    return Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(2))

def slats():
    img = vgrad(INK, (24, 5, 9))
    d = ImageDraw.Draw(img)
    n = 28
    for i in range(n):
        x = int(W * i / n)
        t = abs(i - n * .5) / (n * .5)
        d.rectangle([x, 0, x + W // n - 10, H], fill=lerp(RED, (14, 6, 8), min(1, t * 1.25)))
    img = glow(img, W / 2, H / 2, 1100, (60, 6, 12), .6)
    arr = np.asarray(img).astype(float)
    y = np.linspace(0, 1, H)[:, None, None]
    arr *= 0.25 + 0.75 * np.sin(y * math.pi)
    return Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8))

def mrx_dark():
    """The built-in dark wallpaper: black field, red disc, concentric rings."""
    img = vgrad((12, 8, 9), (4, 4, 5))
    img = glow(img, W * .5, H * .5, 1000, (150, 16, 26), .75)
    d = ImageDraw.Draw(img)
    cx, cy, r = W // 2, H // 2, 150
    for i in range(1, 9):
        rr = r + i * 70
        d.ellipse([cx - rr, cy - rr, cx + rr, cy + rr], outline=lerp(RED, INK, i / 9), width=2)
    d.ellipse([cx - r, cy - r, cx + r, cy + r], fill=RED)
    return img

def mrx_light():
    """The built-in light wallpaper: off-white field, red disc, grey rings."""
    img = vgrad((236, 236, 234), (214, 214, 212))
    d = ImageDraw.Draw(img)
    cx, cy, r = W // 2, H // 2, 150
    for i in range(1, 9):
        rr = r + i * 70
        d.ellipse([cx - rr, cy - rr, cx + rr, cy + rr], outline=lerp((120, 120, 120), (230, 230, 228), i / 9), width=2)
    d.ellipse([cx - r, cy - r, cx + r, cy + r], fill=RED)
    return img

def save_png(img, name):
    img = grain(img, 2).convert("RGB").resize((1920, 1080), Image.LANCZOS)
    img.save(os.path.join(OUT, name + ".png"), optimize=True)
    print("wrote", name)

if __name__ == "__main__":
    os.makedirs(OUT, exist_ok=True)
    for name, fn in [("eclipse", eclipse), ("ridge-sun", mountains), ("tide", waves), ("blossom-night", blossoms),
                     ("horizon-grid", grid), ("ember-smoke", smoke), ("slats", slats)]:
        save(fn(), name)
    # Built-in wallpapers (compiled into the shell under the ids manga-dark / manga-light).
    save_png(mrx_dark(), "manga-dark")
    save_png(mrx_light(), "manga-light")
