#!/usr/bin/env python3
"""Rasterise the system's distro logo (CachyOS) onto a fastfetch dot grid.

Usage: mrx-fetch-logo.py OUTPUT_TXT [SVG_OR_PNG]
Without a second argument the logo named by LOGO= in /etc/os-release is used.
Lit dots are $1, unlit dots $2 (the fastfetch config colours them white and
near-black). Needs python-pillow and ImageMagick (magick) or rsvg-convert.
"""
import os, shutil, subprocess, sys, tempfile
from PIL import Image

COLS = ROWS = 15

def find_logo():
    name = "cachyos"
    try:
        for line in open("/etc/os-release", encoding="utf-8"):
            if line.startswith("LOGO="):
                name = line.split("=", 1)[1].strip().strip('"') or name
    except OSError:
        pass
    for pattern in ("/usr/share/icons/hicolor/scalable/apps/%s.svg", "/usr/share/pixmaps/%s.svg",
                    "/usr/share/pixmaps/%s-logo.svg", "/usr/share/icons/hicolor/256x256/apps/%s.png",
                    "/usr/share/pixmaps/%s.png"):
        path = pattern % name
        if os.path.exists(path):
            return path
    return None

def render(path, out):
    if path.endswith(".svg") and shutil.which("rsvg-convert"):
        subprocess.run(["rsvg-convert", "-w", "600", "-h", "600", "--keep-aspect-ratio", "-o", out, path], check=True)
    else:
        subprocess.run(["magick", "-background", "none", "-density", "600", path, "-resize", "600x600", out], check=True)

def main():
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    out_txt = sys.argv[1]
    source = sys.argv[2] if len(sys.argv) > 2 else find_logo()
    if not source:
        sys.exit("no distro logo found; pass an SVG or PNG path")
    tmp = tempfile.mkdtemp(prefix="mrxlogo.")
    png = os.path.join(tmp, "logo.png")
    render(source, png)
    im = Image.open(png).convert("RGBA")
    # Lit where the logo has ink: opaque and not close to the page background.
    mask = im.getchannel("A").point(lambda v: 255 if v > 100 else 0)
    box = mask.getbbox()
    if not box:
        sys.exit("the logo rendered empty")
    mask = mask.crop(box)
    side = max(mask.size)
    square = Image.new("L", (side, side), 0)
    square.paste(mask, ((side - mask.size[0]) // 2, (side - mask.size[1]) // 2))
    # BOX is an area average: a dot is lit by how much of it the shape covers.
    small = square.resize((COLS, ROWS), Image.BOX)
    rows = [[small.getpixel((x, y)) > 110 for x in range(COLS)] for y in range(ROWS)]
    art = "\n".join(" ".join("$1●" if c else "$2●" for c in row) for row in rows)
    os.makedirs(os.path.dirname(os.path.abspath(out_txt)), exist_ok=True)
    open(out_txt, "w", encoding="utf-8").write(art + "\n")
    shutil.rmtree(tmp, ignore_errors=True)
    print("wrote", out_txt, "from", source)

main()
