#!/usr/bin/env python3
"""Normalize an icon source into macOS's 1024pt icon grid.

Trim transparent padding, scale the artwork onto an 824pt body centred in a
1024pt canvas, and add the soft contact shadow macOS Big Sur icons carry.
Output feeds Scripts/make-icon.swift (iconset) and then iconutil (.icns).
"""
from pathlib import Path
import sys

from PIL import Image, ImageFilter

# Pillow 10+ moved the resampling enums; keep the icon chain working on any
# version instead of aborting the whole bundle build on an AttributeError.
RESAMPLE = getattr(getattr(Image, "Resampling", Image), "LANCZOS")

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "Resources" / "AppIcon-source.png"
OUTPUT = ROOT / "Resources" / "AppIcon.png"

CANVAS = 1024
BODY = 824
SHADOW_OFFSET = 12
SHADOW_BLUR = 18
SHADOW_ALPHA = 0.22


def main() -> None:
    source = Path(sys.argv[1]) if len(sys.argv) > 1 else SOURCE
    artwork = Image.open(source).convert("RGBA")
    bounds = artwork.getchannel("A").getbbox()
    if bounds is None:
        raise SystemExit("icon source is fully transparent")
    artwork = artwork.crop(bounds)

    scale = BODY / max(artwork.size)
    size = (max(1, round(artwork.width * scale)), max(1, round(artwork.height * scale)))
    artwork = artwork.resize(size, RESAMPLE)

    x = (CANVAS - size[0]) // 2
    y = (CANVAS - size[1]) // 2

    shadow_mask = Image.new("L", (CANVAS, CANVAS), 0)
    shadow_mask.paste(artwork.getchannel("A"), (x, y + SHADOW_OFFSET))
    shadow_mask = shadow_mask.filter(ImageFilter.GaussianBlur(SHADOW_BLUR))
    shadow_mask = shadow_mask.point(lambda value: round(value * SHADOW_ALPHA))
    shadow = Image.new("RGBA", (CANVAS, CANVAS), (0, 0, 0, 0))
    shadow.putalpha(shadow_mask)

    layer = Image.new("RGBA", (CANVAS, CANVAS), (0, 0, 0, 0))
    layer.paste(artwork, (x, y), artwork)

    canvas = Image.alpha_composite(shadow, layer)
    canvas.save(OUTPUT)
    print(f"{OUTPUT.relative_to(ROOT)}  {canvas.size[0]}x{canvas.size[1]}  body {size[0]}x{size[1]} at ({x},{y})")


if __name__ == "__main__":
    main()
