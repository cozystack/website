#!/usr/bin/env python3
"""Build the /brand/ downloads in static/downloads/brand/: logo files as SVG,
PNG and EPS, the PDF logo usage guide and one ZIP with everything.

    python3 hack/generate_brand_assets.py [--logos LOGO_DIR] [--spreads SPREADS_DIR]

LOGO_DIR is the logo export folder (the one with Logo/ and Icon/ inside,
exported from the Figma page "UI Cozy NEW!"). With it, the SVGs are copied in
under their public names; without it, the SVGs already in
static/downloads/brand/ are the source and only PNG, EPS and the ZIP are
rebuilt.

SPREADS_DIR holds the brand book spreads for the PDF guide as 1920x1080 PNGs
named in page order (01.png, 02.png, ...), exported from the Cozystack brand
book 2026: cover, 06 Monochrome on purpose, 07 The 2026 logo, 08 Logo family,
09 Clear space and size, 10 Colour versions, 11 Misuse, 13 Palette, 14 One
accent, 16 Circuit pattern, 18 Typography, 31 Voice and naming. Without it the
existing PDF is kept.

Needs rsvg-convert (brew install librsvg) and Pillow.
"""
import argparse
import glob
import os
import re
import subprocess
import zipfile

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
OUT = os.path.join(ROOT, "static", "downloads", "brand")

# Source file (relative to LOGO_DIR) -> public name. "white-on-black" and the
# like carry their own background; "black" and "white" are transparent. Every
# file keeps the clear space it was exported with.
LOGOS = {
    "Logo/cozy logo with space b&w.svg": "cozystack-horizontal-white-on-black",
    "Logo/cozy logo with space w&b.svg": "cozystack-horizontal-black-on-white",
    "Logo/cozy logo with space g&w.svg": "cozystack-horizontal-white-on-charcoal",
    "Logo/cozy logo with space w&b__no_BG.svg": "cozystack-horizontal-black",
    "Logo/cozy logo with space b&w__no_BG.svg": "cozystack-horizontal-white",
    "Logo/cozy_logo_center_b&w.svg": "cozystack-stacked-white-on-black",
    "Logo/cozy_logo_center_w&b.svg": "cozystack-stacked-black-on-white",
    "Logo/cozy_logo_center_g&w.svg": "cozystack-stacked-white-on-charcoal",
    "Logo/cozy_logo_center_w&b__no_BG.svg": "cozystack-stacked-black",
    "Logo/cozy_logo_center_b&w__no_BG.svg": "cozystack-stacked-white",
    "Icon/Icon b&w.svg": "cozystack-icon-white-on-black",
    "Icon/Icon w&b.svg": "cozystack-icon-black-on-white",
    "Icon/Icon g&w.svg": "cozystack-icon-white-on-charcoal",
    "Icon/Icon_w&b_no_BG.svg": "cozystack-icon-black",
    "Icon/Icon_b&w__no_BG.svg": "cozystack-icon-white",
}
# PNG width per lockup: twice the SVG size, three times for the icon.
PNG_WIDTH = {"horizontal": 2704, "stacked": 1800, "icon": 1200}

parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
parser.add_argument("--logos", help="logo export folder with Logo/ and Icon/")
parser.add_argument("--spreads", help="folder of brand book spreads (01.png, 02.png, ...)")
args = parser.parse_args()
os.makedirs(OUT, exist_ok=True)

if args.logos:
    for src, name in LOGOS.items():
        with open(os.path.join(args.logos, src)) as f:
            svg = f.read().strip()
        # An accessible name, so the file reads as "Cozystack logo" when it is
        # placed with <img> or opened on its own.
        svg = re.sub(r"<svg ([^>]*)>", r'<svg \1 role="img"><title>Cozystack</title>', svg, count=1)
        with open(os.path.join(OUT, name + ".svg"), "w") as f:
            f.write(svg + "\n")

names = list(LOGOS.values())
for name in names:
    base = os.path.join(OUT, name)
    width = PNG_WIDTH[name.split("-")[1]]
    subprocess.run(["rsvg-convert", "-w", str(width), "-o", base + ".png", base + ".svg"], check=True)
    subprocess.run(["rsvg-convert", "-f", "eps", "-o", base + ".eps", base + ".svg"], check=True)

pdf = os.path.join(OUT, "cozystack-logo-guide.pdf")
if args.spreads:
    from PIL import Image

    spreads = sorted(glob.glob(os.path.join(args.spreads, "*.png")))
    pages = [Image.open(p).convert("RGB") for p in spreads]
    pages[0].save(pdf, save_all=True, append_images=pages[1:], resolution=144, quality=88,
                  title="Cozystack logo usage guide", author="Cozystack",
                  subject="Logo, colour, pattern and typeface rules from the Cozystack brand book 2026")

# One ZIP: svg/, png/, eps/ and the PDF guide.
with zipfile.ZipFile(os.path.join(OUT, "cozystack-logo-pack.zip"), "w", zipfile.ZIP_DEFLATED) as z:
    for name in names:
        for ext in ("svg", "png", "eps"):
            z.write(os.path.join(OUT, f"{name}.{ext}"), f"cozystack-logo-pack/{ext}/{name}.{ext}")
    z.write(pdf, "cozystack-logo-pack/cozystack-logo-guide.pdf")

for f in sorted(os.listdir(OUT)):
    print(f"{os.path.getsize(os.path.join(OUT, f)):>9}  {f}")
