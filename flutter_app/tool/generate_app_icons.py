#!/usr/bin/env python3
"""Generate Btmus 4.0 alternate app icons (12: 6 dark + 6 bright).

Mark: alpha silhouette of the brand fluid mark
(~/workspace/bt-rebranding/icons/fluid-85-15/btmus-fluid-85-15-mark.png),
recoloured white on dark / #141413 on bright, with a faint blend of the
original mark's internal currents so the spirit survives the recolour.
Backgrounds: btbg55-spirit liquid — dominant BT-palette colour, soft
blurred currents of the other palette colours, one thin Nintendo-red
current. Deterministic (seeded per icon).

Outputs (all local, regenerated in place):
  assets/icons/icon_<id>.png                 512 preview (Settings grid)
  ios/Runner/Assets.xcassets/AppIcon<Name>.appiconset/  1024 + Contents
  ios AppIcon dark + tinted variants (iOS 18 appearances)
  android mipmap-<density>/ic_launcher_<id>.png
  android mipmap-night-<density>/ic_launcher.png  (default, system dark)
  ../screenshots/btmus-4.0-icons-12.png      contact sheet
"""
import json
import math
import os
import random

from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MARK = os.path.expanduser(
    "~/workspace/bt-rebranding/icons/fluid-85-15/btmus-fluid-85-15-mark.png")

# BT palette
IVORY = (0xFA, 0xF9, 0xF5)
BLACK = (0x14, 0x14, 0x13)
BLUE = (0x00, 0x64, 0x91)
TERRA = (0xC0, 0x4D, 0x36)
WARM = (0xE5, 0xE1, 0xD6)
STONE = (0x9E, 0x96, 0x88)
RED = (0xE6, 0x00, 0x12)


def shade(c, f):
    return tuple(max(0, min(255, round(v * f))) for v in c)


def tint(c, f):
    """Mix toward ivory by f (0..1)."""
    return tuple(round(v + (IVORY[i] - v) * f) for i, v in enumerate(c))


# id, display name, dark?, dominant, current colours (excluding red ribbon)
ICONS = [
    ("obsidian", "Obsidian", True, BLACK, [BLUE, TERRA, STONE]),
    ("deep_harbour", "Deep Harbour", True, shade(BLUE, 0.42),
     [BLUE, BLACK, TERRA]),
    ("bt_blue", "BT Blue", True, BLUE, [shade(BLUE, 0.45), TERRA, WARM]),
    ("ember", "Ember", True, shade(TERRA, 0.62),
     [TERRA, BLACK, BLUE]),
    ("crimson", "Crimson", True, shade(RED, 0.58),
     [RED, BLACK, TERRA]),
    ("umber", "Umber", True, shade(STONE, 0.48),
     [STONE, BLACK, BLUE]),
    ("ivory", "Ivory", False, IVORY, [BLUE, TERRA, STONE]),
    ("warm_neutral", "Warm Neutral", False, WARM,
     [STONE, TERRA, BLUE]),
    ("pale_harbour", "Pale Harbour", False, tint(BLUE, 0.78),
     [BLUE, WARM, TERRA]),
    ("pale_terracotta", "Pale Terracotta", False, tint(TERRA, 0.76),
     [TERRA, WARM, BLUE]),
    ("pale_rose", "Pale Rose", False, tint(RED, 0.84),
     [RED, WARM, STONE]),
    ("stone_mist", "Stone Mist", False, tint(STONE, 0.52),
     [STONE, BLUE, TERRA]),
]

S = 1024


def fluid_background(dominant, currents, dark, seed):
    rng = random.Random(seed)
    img = Image.new("RGB", (S, S), dominant)
    layer = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    # Large soft liquid blobs entering from the edges (btbg55 spirit:
    # dominant stays the majority, currents pool at the corners).
    corners = [(-0.25, -0.2), (1.2, -0.15), (-0.2, 1.15), (1.15, 1.2),
               (0.5, -0.45), (0.55, 1.45)]
    rng.shuffle(corners)
    for i, col in enumerate(currents * 2):
        cx, cy = corners[i % len(corners)]
        r = S * rng.uniform(0.34, 0.52)
        alpha = rng.randint(95, 150) if dark else rng.randint(70, 115)
        # Wobbly blob: polygon with radial noise.
        pts = []
        phase = rng.uniform(0, 6.28)
        for k in range(48):
            a = k / 48 * 6.283
            rr = r * (1 + 0.22 * math.sin(3 * a + phase)
                      + 0.12 * math.sin(5 * a + phase * 2))
            pts.append((cx * S + rr * math.cos(a), cy * S + rr * math.sin(a)))
        d.polygon(pts, fill=col + (alpha,))
    layer = layer.filter(ImageFilter.GaussianBlur(90))
    img = Image.alpha_composite(img.convert("RGBA"), layer)

    # One thin Nintendo-red current ribbon (~5% spirit).
    ribbon = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    rd = ImageDraw.Draw(ribbon)
    y0 = S * rng.uniform(0.08, 0.3) if rng.random() < 0.5 else S * rng.uniform(0.72, 0.92)
    pts = []
    for k in range(61):
        x = -60 + k / 60 * (S + 120)
        y = y0 + S * 0.07 * math.sin(k / 60 * 6.28 * rng.uniform(0.9, 1.1)
                                     + seed)
        pts.append((x, y))
    rd.line(pts, fill=RED + (150 if dark else 85,), width=22,
            joint="curve")
    ribbon = ribbon.filter(ImageFilter.GaussianBlur(16))
    img = Image.alpha_composite(img, ribbon)
    return img


def load_mark():
    mark = Image.open(MARK).convert("RGBA")
    alpha = mark.getchannel("A")
    bbox = alpha.getbbox()
    return mark.crop(bbox)


def compose(dominant, currents, dark, seed, mark_src):
    img = fluid_background(dominant, currents, dark, seed)
    # Mark at ~82% width, centred.
    target_w = int(S * 0.82)
    scale = target_w / mark_src.width
    mw, mh = target_w, round(mark_src.height * scale)
    mark = mark_src.resize((mw, mh), Image.LANCZOS)
    alpha = mark.getchannel("A")
    fill = (255, 255, 255) if dark else BLACK
    solid = Image.new("RGBA", (mw, mh), fill + (255,))
    # Faint original currents inside the solid mark.
    ghost = mark.copy()
    ghost.putalpha(alpha.point(lambda a: int(a * (0.20 if dark else 0.38))))
    solid.alpha_composite(ghost)
    solid.putalpha(alpha)
    img.alpha_composite(solid, ((S - mw) // 2, (S - mh) // 2))
    return img.convert("RGB")


def pascal(icon_id):
    return "".join(p.capitalize() for p in icon_id.split("_"))


def main():
    mark_src = load_mark()
    previews = []
    densities = {"mdpi": 48, "hdpi": 72, "xhdpi": 96,
                 "xxhdpi": 144, "xxxhdpi": 192}

    for i, (icon_id, name, dark, dominant, currents) in enumerate(ICONS):
        img = compose(dominant, currents, dark, seed=1000 + i * 37,
                      mark_src=mark_src)
        previews.append((icon_id, name, dark, img))

        # Settings preview (512).
        prev_dir = os.path.join(ROOT, "assets/icons")
        os.makedirs(prev_dir, exist_ok=True)
        img.resize((512, 512), Image.LANCZOS).save(
            os.path.join(prev_dir, f"icon_{icon_id}.png"), optimize=True)

        # iOS alternate icon set (1024).
        set_dir = os.path.join(
            ROOT, "ios/Runner/Assets.xcassets",
            f"AppIcon{pascal(icon_id)}.appiconset")
        os.makedirs(set_dir, exist_ok=True)
        img.save(os.path.join(set_dir, "icon-1024.png"), optimize=True)
        with open(os.path.join(set_dir, "Contents.json"), "w") as f:
            json.dump({
                "images": [{
                    "filename": "icon-1024.png",
                    "idiom": "universal",
                    "platform": "ios",
                    "size": "1024x1024",
                }],
                "info": {"author": "xcode", "version": 1},
            }, f, indent=2)

        # Android mipmaps.
        for density, px in densities.items():
            d = os.path.join(ROOT, "android/app/src/main/res",
                             f"mipmap-{density}")
            os.makedirs(d, exist_ok=True)
            img.resize((px, px), Image.LANCZOS).save(
                os.path.join(d, f"ic_launcher_{icon_id}.png"),
                optimize=True)

    # iOS default AppIcon: dark + tinted appearance variants.
    appicon_dir = os.path.join(
        ROOT, "ios/Runner/Assets.xcassets/AppIcon.appiconset")
    dark_default = compose(BLACK, [BLUE, TERRA, STONE], True, seed=77,
                           mark_src=mark_src)
    dark_default.save(os.path.join(appicon_dir, "AppIcon-dark.png"),
                      optimize=True)
    # Tinted: grayscale, black ground, white mark (system applies tint).
    tinted = compose((0, 0, 0), [(70, 70, 70), (45, 45, 45), (95, 95, 95)],
                     True, seed=78, mark_src=mark_src).convert("L").convert("RGB")
    tinted.save(os.path.join(appicon_dir, "AppIcon-tinted.png"),
                optimize=True)
    with open(os.path.join(appicon_dir, "Contents.json"), "w") as f:
        json.dump({
            "images": [
                {"filename": "AppIcon-512@2x.png", "idiom": "universal",
                 "platform": "ios", "size": "1024x1024"},
                {"appearances": [{"appearance": "luminosity",
                                  "value": "dark"}],
                 "filename": "AppIcon-dark.png", "idiom": "universal",
                 "platform": "ios", "size": "1024x1024"},
                {"appearances": [{"appearance": "luminosity",
                                  "value": "tinted"}],
                 "filename": "AppIcon-tinted.png", "idiom": "universal",
                 "platform": "ios", "size": "1024x1024"},
            ],
            "info": {"author": "xcode", "version": 1},
        }, f, indent=2)

    # Android night-qualified default icon (system dark -> dark default).
    for density, px in densities.items():
        d = os.path.join(ROOT, "android/app/src/main/res",
                         f"mipmap-night-{density}")
        os.makedirs(d, exist_ok=True)
        dark_default.resize((px, px), Image.LANCZOS).save(
            os.path.join(d, "ic_launcher.png"), optimize=True)

    # Contact sheet 4x3 with labels.
    cell, label_h, pad = 360, 44, 18
    sheet = Image.new("RGB", (4 * cell + 5 * pad,
                              3 * (cell + label_h) + 4 * pad),
                      (24, 24, 23))
    d = ImageDraw.Draw(sheet)
    try:
        font = ImageFont.truetype(
            "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf", 26)
    except OSError:
        font = ImageFont.load_default()
    for i, (icon_id, name, dark, img) in enumerate(previews):
        col, row = i % 4, i // 4
        x = pad + col * (cell + pad)
        y = pad + row * (cell + label_h + pad)
        thumb = img.resize((cell, cell), Image.LANCZOS)
        mask = Image.new("L", (cell, cell), 0)
        ImageDraw.Draw(mask).rounded_rectangle(
            [0, 0, cell, cell], radius=80, fill=255)
        sheet.paste(thumb, (x, y), mask)
        d.text((x + 6, y + cell + 8),
               f"{name} · {'dark' if dark else 'bright'}",
               fill=(250, 249, 245), font=font)
    out = os.path.join(ROOT, "../screenshots/btmus-4.0-icons-12.png")
    os.makedirs(os.path.dirname(out), exist_ok=True)
    sheet.save(out, optimize=True)
    print(f"wrote 12 icons + dark/tinted defaults; sheet: {out}")


if __name__ == "__main__":
    main()
