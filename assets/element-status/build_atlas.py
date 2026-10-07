"""Rebuild the precisely specified UI glyph atlas. Requires Pillow only."""
from pathlib import Path
import json
from PIL import Image, ImageDraw, ImageFont, PngImagePlugin

ROOT = Path(__file__).resolve().parent
OUTLINE = (28, 26, 22)
COLORS = {"Fire": (255, 107, 40), "Dark": (169, 121, 219),
          "Water": (69, 207, 255), "Nature": (214, 230, 92)}
DIM = round(255 * .38)
atlas = Image.new("RGBA", (512, 64))
cells = []


def symbol(kind):
    # Supersampling only geometric paths; no generated image is edited.
    scale = 8
    image = Image.new("RGBA", (64 * scale, 32 * scale))
    draw = ImageDraw.Draw(image)

    def stroke(points, width, rgb):
        pts = [(round(x * scale), round(y * scale)) for x, y in points]
        draw.line(pts, fill=(*rgb, 255), width=round(width * scale), joint="curve")
        radius = width * scale / 2
        for x, y in pts:
            draw.ellipse((x-radius, y-radius, x+radius-1, y+radius-1), fill=(*rgb, 255))

    if kind == "Water":
        # Three rounded horizontal bars, as specified by the request's prompt.
        for length, y in [(36, 8), (24, 16), (36, 24)]:
            pts = [(32-(length-3)/2, y), (32+(length-3)/2, y)]
            stroke(pts, 5, OUTLINE)
            stroke(pts, 3, COLORS[kind])
    else:
        # Two connected segments: upright stem with a downward-drooping tip.
        pts = [(23, 25), (29, 8), (42, 19)]
        stroke(pts, 7, OUTLINE)
        stroke(pts, 5, COLORS[kind])
    # BOX keeps antialiasing confined to covered pixels (no ringing/halos).
    return image.resize((64, 32), Image.Resampling.BOX)


# Fire keeps only the lit squares. 12px marks with a 1px gap fill the 64px cell.
FIRE_SIZE = 12
FIRE_GAP = 1
FIRE_Y = (32 - FIRE_SIZE) // 2


def fire_cell(stage):
    image = Image.new("RGBA", (64, 32))
    draw = ImageDraw.Draw(image)
    edge, fill = (*OUTLINE, 255), (*COLORS["Fire"], 255)
    for index in range(stage):
        x = index * (FIRE_SIZE + FIRE_GAP)
        draw.rectangle((x, FIRE_Y, x + FIRE_SIZE - 1, FIRE_Y + FIRE_SIZE - 1), fill=edge)
        draw.rectangle((x + 1, FIRE_Y + 1, x + FIRE_SIZE - 2, FIRE_Y + FIRE_SIZE - 2), fill=fill)
    return image


for stage in range(1, 6):
    x, y = (stage - 1) * 64, 0
    atlas.paste(fire_cell(stage), (x, y))
    cells.append({"name": f"Fire{stage}", "status": "Fire", "stage": stage,
                  "offset": [x, y], "size": [64, 32]})
# Dark diamonds use the same 12px box and 1px gap as the fire squares.
DARK_SIZE = FIRE_SIZE
DARK_GAP = FIRE_GAP
DARK_Y = FIRE_Y


def dark_mark(active):
    image = Image.new("RGBA", (DARK_SIZE, DARK_SIZE))
    draw = ImageDraw.Draw(image)
    alpha = 255 if active else DIM
    edge, fill = (*OUTLINE, alpha), (*COLORS["Dark"], alpha)
    for y in range(DARK_SIZE):
        dist = y if y < DARK_SIZE // 2 else DARK_SIZE - 1 - y
        left = DARK_SIZE // 2 - 1 - dist
        right = DARK_SIZE // 2 + dist
        draw.line((left, y, right, y), fill=edge)
        if 0 < y < DARK_SIZE - 1 and left + 1 <= right - 1:
            draw.line((left + 1, y, right - 1, y), fill=fill)
    return image


for stage in range(1, 6):
    x, y = (stage - 1) * 64, 32
    cell = Image.new("RGBA", (64, 32))
    for index in range(5):
        cell.paste(dark_mark(index < stage), (index * (DARK_SIZE + DARK_GAP), DARK_Y))
    atlas.paste(cell, (x, y))
    cells.append({"name": f"Dark{stage}", "status": "Dark", "stage": stage,
                  "offset": [x, y], "size": [64, 32]})
for kind, y in [("Water", 0), ("Nature", 32)]:
    atlas.paste(symbol(kind), (320, y))
    cells.append({"name": kind, "status": kind, "stage": 1,
                  "offset": [320, y], "size": [64, 32]})

pnginfo = PngImagePlugin.PngInfo()
pnginfo.add(b"sRGB", b"\x00")
atlas.save(ROOT / "ElementStatusRibbonAtlas.png", pnginfo=pnginfo, optimize=True)
manifest = {"image": "ElementStatusRibbonAtlas.png", "size": [512, 64],
            "colorSpace": "sRGB", "inactiveAlpha": DIM, "cells": cells}
(ROOT / "ElementStatusRibbonAtlas.json").write_text(json.dumps(manifest, indent=2)+"\n", encoding="utf-8")

# Validate the saved deliverable, not only the in-memory drawing.
saved = Image.open(ROOT / "ElementStatusRibbonAtlas.png")
assert saved.size == (512, 64) and saved.mode == "RGBA"
assert saved.info.get("srgb") == 0
assert saved.getchannel("A").crop((384, 0, 512, 64)).getbbox() is None
for cell in cells:
    x, y = cell["offset"]
    alpha = saved.getchannel("A").crop((x, y, x+64, y+32))
    box = alpha.getbbox()
    assert box is not None
    if cell["status"] == "Fire":
        expected_right = cell["stage"] * (FIRE_SIZE + FIRE_GAP) - FIRE_GAP
        assert box == (0, FIRE_Y, expected_right, FIRE_Y + FIRE_SIZE)
        for i in range(5):
            mark_x = i * (FIRE_SIZE + FIRE_GAP)
            crop = alpha.crop((mark_x, FIRE_Y, mark_x + FIRE_SIZE, FIRE_Y + FIRE_SIZE))
            if i < cell["stage"]:
                assert saved.getpixel((x + mark_x, y + FIRE_Y)) == (*OUTLINE, 255)
                assert saved.getpixel((x + mark_x + FIRE_SIZE // 2, y + FIRE_Y + FIRE_SIZE // 2)) == (*COLORS["Fire"], 255)
            else:
                assert set(crop.getdata()) == {0}
    elif cell["status"] == "Dark":
        assert box == (0, DARK_Y, 64, DARK_Y + DARK_SIZE)
        for i in range(5):
            expected = 255 if i < cell["stage"] else DIM
            mark_x = i * (DARK_SIZE + DARK_GAP)
            assert saved.getpixel((x + mark_x + 5, y + DARK_Y)) == (*OUTLINE, expected)
            assert saved.getpixel((x + mark_x + DARK_SIZE // 2, y + DARK_Y + DARK_SIZE // 2)) == (*COLORS["Dark"], expected)
    else:
        assert box[0] >= 2 and box[1] >= 2 and box[2] <= 62 and box[3] <= 30

# Review-only contact sheet. It is deliberately separate from the upload PNG.
preview = Image.new("RGB", (1120, 710), (18, 22, 29))
draw = ImageDraw.Draw(preview)
font_path = Path("C:/Windows/Fonts/segoeui.ttf")
font = ImageFont.truetype(str(font_path), 19) if font_path.exists() else ImageFont.load_default()
small = ImageFont.truetype(str(font_path), 14) if font_path.exists() else font
draw.text((28, 20), "GHOSTRUSH  /  ELEMENT STATUS RIBBON", font=font, fill="white")
draw.text((28, 51), "Production atlas: 512 x 64 RGBA  /  Fixed palette  /  No glow or animation", font=small, fill="#a7b3c4")
for col in range(6):
    draw.text((28+col*176, 87), f"Stage {col+1}" if col < 5 else "Water / Nature", font=small, fill="#a7b3c4")
for row in range(2):
    for col in range(6):
        tile = saved.crop((col*64, row*32, col*64+64, row*32+32)).resize((160, 80), Image.Resampling.NEAREST)
        x, y = 28+col*176, 114+row*100
        draw.rounded_rectangle((x, y, x+160, y+80), radius=8, fill="#272e38")
        preview.paste(tile, (x, y), tile)
draw.text((28, 327), "ON LIGHT SAND  /  same assets", font=small, fill="#a7b3c4")
strip = saved.crop((0, 0, 384, 64)).resize((960, 160), Image.Resampling.NEAREST)
draw.rectangle((28, 356, 988, 516), fill="#c4b88b")
preview.paste(strip, (28, 356), strip)

draw.text((28, 539), "SIZE CHECK  /  left: native pixels, right: 4x enlargement (approximate filtering)", font=small, fill="#a7b3c4")
for width, y in [(72, 580), (96, 638)]:
    ribbon = Image.new("RGBA", (width, 8))
    simple = 16 if width >= 90 else 12
    stack = (width-simple*2-6)//2
    x = 0
    for offset, w in [((256, 0), stack), ((320, 0), simple), ((320, 32), simple), ((256, 32), stack)]:
        ox, oy = offset
        glyph = saved.crop((ox, oy, ox+64, oy+32)).resize((w, 8), Image.Resampling.BILINEAR)
        ribbon.paste(glyph, (x, 0))
        x += w+2
    draw.text((28, y-1), f"{width} x 8", font=small, fill="white")
    preview.paste(ribbon, (130, y+5), ribbon)
    enlarged = ribbon.resize((width*4, 32), Image.Resampling.NEAREST)
    preview.paste(enlarged, (300, y-7), enlarged)
preview.save(ROOT / "ElementStatusRibbonAtlas-Preview.png")
print("PASS: size, RGBA, sRGB, 12 cell bounds, stage colors/alpha, transparent unused area.")
print(ROOT / "ElementStatusRibbonAtlas.png")
