#!/usr/bin/env python3
"""Build the Ling iOS app icon.

One set of numbers drives both outputs, so the editable vector source and the
shipped raster can never drift apart:

    design/AppIcon.svg                                   (editable source)
    LingIOS/Assets.xcassets/AppIcon.appiconset/AppIcon.png  (1024x1024, opaque)

Run from anywhere:  python3 design/make_app_icon.py
Requires Pillow.  The raster is drawn at 4x and downsampled for clean edges.
"""

from __future__ import annotations

import os
import sys

CANVAS = 1024
SUPERSAMPLE = 4

PAPER = (244, 239, 230)   # warm light background, #F4EFE6
INK = (35, 32, 30)        # Ling ink, #23201E

# --- Wind chime geometry, in 1024x1024 icon units -------------------------
LOOP = dict(cx=512, cy=200, r=34, w=19)           # hanging loop at the top
CORD = dict(x=512, y0=234, y1=292, w=14)          # loop down to the canopy
CANOPY = dict(x0=270, x1=754, y=300, w=28)        # horizontal canopy bar
TUBE_W = 30
TUBES = [                                          # x, bottom y
    (322, 622),
    (418, 700),
    (606, 700),
    (702, 622),
]
STRIKER_CORD = dict(x=512, y0=314, y1=728, w=12)  # centre cord to the striker
STRIKER = dict(cx=512, cy=786, r=62, w=21)        # striker disc

TUBE_TOP = 314


def build_svg() -> str:
    parts = [
        f'<svg xmlns="http://www.w3.org/2000/svg" width="{CANVAS}" height="{CANVAS}" '
        f'viewBox="0 0 {CANVAS} {CANVAS}">',
        '  <title>Ling wind chime</title>',
        f'  <rect width="{CANVAS}" height="{CANVAS}" fill="rgb{PAPER}"/>',
        f'  <g fill="none" stroke="rgb{INK}" stroke-linecap="round">',
        f'    <circle cx="{LOOP["cx"]}" cy="{LOOP["cy"]}" r="{LOOP["r"]}" stroke-width="{LOOP["w"]}"/>',
        f'    <line x1="{CORD["x"]}" y1="{CORD["y0"]}" x2="{CORD["x"]}" y2="{CORD["y1"]}" stroke-width="{CORD["w"]}"/>',
        f'    <line x1="{CANOPY["x0"]}" y1="{CANOPY["y"]}" x2="{CANOPY["x1"]}" y2="{CANOPY["y"]}" stroke-width="{CANOPY["w"]}"/>',
    ]
    for x, bottom in TUBES:
        parts.append(
            f'    <line x1="{x}" y1="{TUBE_TOP}" x2="{x}" y2="{bottom}" stroke-width="{TUBE_W}"/>'
        )
    parts.append(
        f'    <line x1="{STRIKER_CORD["x"]}" y1="{STRIKER_CORD["y0"]}" '
        f'x2="{STRIKER_CORD["x"]}" y2="{STRIKER_CORD["y1"]}" stroke-width="{STRIKER_CORD["w"]}"/>'
    )
    parts.append(
        f'    <circle cx="{STRIKER["cx"]}" cy="{STRIKER["cy"]}" r="{STRIKER["r"]}" stroke-width="{STRIKER["w"]}"/>'
    )
    parts.append('  </g>')
    parts.append('</svg>')
    return "\n".join(parts) + "\n"


def build_png(path: str) -> None:
    from PIL import Image, ImageDraw

    s = SUPERSAMPLE
    image = Image.new("RGB", (CANVAS * s, CANVAS * s), PAPER)
    draw = ImageDraw.Draw(image)

    def ring(cx, cy, r, w):
        outer = (r + w / 2) * s
        inner = (r - w / 2) * s
        draw.ellipse(
            [cx * s - outer, cy * s - outer, cx * s + outer, cy * s + outer], fill=INK
        )
        draw.ellipse(
            [cx * s - inner, cy * s - inner, cx * s + inner, cy * s + inner], fill=PAPER
        )

    def capsule(x0, y0, x1, y1, w):
        half = w * s / 2
        draw.line([x0 * s, y0 * s, x1 * s, y1 * s], fill=INK, width=int(round(w * s)))
        for px, py in ((x0, y0), (x1, y1)):
            draw.ellipse(
                [px * s - half, py * s - half, px * s + half, py * s + half], fill=INK
            )

    ring(LOOP["cx"], LOOP["cy"], LOOP["r"], LOOP["w"])
    capsule(CORD["x"], CORD["y0"], CORD["x"], CORD["y1"], CORD["w"])
    capsule(CANOPY["x0"], CANOPY["y"], CANOPY["x1"], CANOPY["y"], CANOPY["w"])
    for x, bottom in TUBES:
        capsule(x, TUBE_TOP, x, bottom, TUBE_W)
    capsule(
        STRIKER_CORD["x"], STRIKER_CORD["y0"],
        STRIKER_CORD["x"], STRIKER_CORD["y1"], STRIKER_CORD["w"],
    )
    ring(STRIKER["cx"], STRIKER["cy"], STRIKER["r"], STRIKER["w"])

    image.resize((CANVAS, CANVAS), Image.LANCZOS).save(path, "PNG", optimize=True)


def main() -> int:
    here = os.path.dirname(os.path.abspath(__file__))
    root = os.path.dirname(here)
    svg_path = os.path.join(here, "AppIcon.svg")
    png_path = os.path.join(
        root, "LingIOS", "Assets.xcassets", "AppIcon.appiconset", "AppIcon.png"
    )
    with open(svg_path, "w", encoding="utf-8", newline="\n") as handle:
        handle.write(build_svg())
    build_png(png_path)
    print("wrote", svg_path)
    print("wrote", png_path)
    return 0


if __name__ == "__main__":
    sys.exit(main())
