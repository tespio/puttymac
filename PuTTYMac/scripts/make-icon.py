#!/usr/bin/env python3
"""Render the PuTTYMac app icon.

The icon deliberately keeps the two-monitor PuTTY silhouette, then gives it a
macOS treatment: a squircle, traffic-light window dots, and a gold key whose bow
is a Command symbol.
"""
from __future__ import annotations

import math
import os
import subprocess
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageChops, ImageDraw, ImageFilter, ImageFont

W = 1024
SS = 2
N = W * SS
OUT = Path(__file__).resolve().parent.parent
RES = OUT / "Sources/PuTTYMac/Resources"
EVIDENCE = OUT / "dist"


def px(value: float) -> int:
    return int(round(value * SS))


def rgba(hex_color: str, alpha: int = 255) -> tuple[int, int, int, int]:
    value = hex_color.lstrip("#")
    return tuple(int(value[i : i + 2], 16) for i in (0, 2, 4)) + (alpha,)


def rounded_mask(size: tuple[int, int], radius: int) -> Image.Image:
    mask = Image.new("L", size, 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, size[0] - 1, size[1] - 1), radius=radius, fill=255)
    return mask


def gradient(size: tuple[int, int], top: str, bottom: str, angle: float = 90.0) -> Image.Image:
    width, height = size
    yy, xx = np.mgrid[0:height, 0:width]
    radians = math.radians(angle)
    projection = xx * math.cos(radians) + yy * math.sin(radians)
    lo = float(projection.min())
    hi = float(projection.max()) or 1.0
    t = (projection - lo) / (hi - lo)
    a = np.array(rgba(top)[:3], dtype=float)
    b = np.array(rgba(bottom)[:3], dtype=float)
    rgb = a[None, None, :] * (1 - t[:, :, None]) + b[None, None, :] * t[:, :, None]
    arr = np.zeros((height, width, 4), dtype=np.uint8)
    arr[:, :, :3] = np.clip(rgb, 0, 255).astype(np.uint8)
    arr[:, :, 3] = 255
    return Image.fromarray(arr, "RGBA")


def rounded_gradient(box: tuple[int, int, int, int], radius: int, top: str, bottom: str, angle: float = 90.0) -> Image.Image:
    x0, y0, x1, y1 = box
    layer = gradient((x1 - x0, y1 - y0), top, bottom, angle)
    layer.putalpha(rounded_mask(layer.size, radius))
    return layer


def paste_rounded(base: Image.Image, box: tuple[int, int, int, int], radius: int, top: str, bottom: str, angle: float = 90.0, outline: str | None = None, width: int = 0) -> None:
    layer = rounded_gradient(box, radius, top, bottom, angle)
    base.alpha_composite(layer, (box[0], box[1]))
    if outline:
        draw = ImageDraw.Draw(base)
        draw.rounded_rectangle(box, radius=radius, outline=rgba(outline), width=width)


def paste_shadow(base: Image.Image, box: tuple[int, int, int, int], radius: int, blur: int, alpha: int = 90) -> None:
    shadow = Image.new("RGBA", base.size, (0, 0, 0, 0))
    draw = ImageDraw.Draw(shadow)
    draw.rounded_rectangle(box, radius=radius, fill=(0, 0, 0, alpha))
    shadow = shadow.filter(ImageFilter.GaussianBlur(blur))
    base.alpha_composite(shadow)


def font(path: str, size: int) -> ImageFont.FreeTypeFont:
    return ImageFont.truetype(path, px(size))


def main() -> int:
    base = Image.new("RGBA", (N, N), (0, 0, 0, 0))

    # macOS-style squircle with a deep navy-to-teal gradient.
    squircle = (px(60), px(60), px(964), px(964))
    paste_shadow(base, (px(68), px(86), px(956), px(982)), px(210), px(34), 110)
    bg = rounded_gradient(squircle, px(214), "#14375D", "#0A6A77", 118)
    base.alpha_composite(bg, (squircle[0], squircle[1]))

    # Soft top-left light and bottom-right warmth.
    light = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    ld = ImageDraw.Draw(light)
    ld.ellipse((px(-240), px(-310), px(780), px(650)), fill=(105, 192, 220, 70))
    light = light.filter(ImageFilter.GaussianBlur(px(110)))
    mask = Image.new("L", (N, N), 0)
    ImageDraw.Draw(mask).rounded_rectangle(squircle, radius=px(214), fill=255)
    light.putalpha(Image.composite(light.getchannel("A"), Image.new("L", (N, N), 0), mask))
    base.alpha_composite(light)

    # Fine grid, visible only at large sizes.
    grid = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    gd = ImageDraw.Draw(grid)
    for x in range(px(100), px(950), px(48)):
        gd.line((x, px(70), x, px(950)), fill=(255, 255, 255, 10), width=1)
    for y in range(px(100), px(950), px(48)):
        gd.line((px(70), y, px(950), y), fill=(255, 255, 255, 10), width=1)
    grid.putalpha(ImageChops.multiply(grid.getchannel("A"), mask))
    base.alpha_composite(grid)

    # Back monitor.
    paste_shadow(base, (px(380), px(222), px(872), px(562)), px(34), px(26), 90)
    paste_rounded(base, (px(388), px(230), px(862), px(550)), px(32), "#476A84", "#1D3B51", 105, "#A9C4D8", px(3))
    paste_rounded(base, (px(422), px(266), px(828), px(514)), px(19), "#0B2A3D", "#061723", 115, "#06121D", px(5))
    # Dim monitor scan lines.
    back = ImageDraw.Draw(base)
    for y in range(px(292), px(500), px(18)):
        back.line((px(450), y, px(798), y), fill=(91, 175, 180, 22), width=px(2))

    # Front monitor stand.
    paste_shadow(base, (px(440), px(816), px(568), px(918)), px(20), px(16), 100)
    paste_rounded(base, (px(446), px(824), px(562), px(900)), px(16), "#DDE9F3", "#7B94AA", 90, "#F7FBFF", px(2))
    paste_rounded(base, (px(360), px(886), px(646), px(936)), px(22), "#E7F0F7", "#7C95AB", 90, "#F8FCFF", px(2))

    # Front monitor.
    paste_shadow(base, (px(150), px(374), px(858), px(842)), px(48), px(34), 120)
    paste_rounded(base, (px(154), px(378), px(846), px(828)), px(48), "#F1F7FC", "#819BB2", 96, "#FFFFFF", px(4))
    paste_rounded(base, (px(178), px(402), px(822), px(806)), px(38), "#B4C8D8", "#5C748A", 96, "#FFFFFF", px(2))
    paste_rounded(base, (px(198), px(422), px(802), px(784)), px(30), "#0A2032", "#04111D", 112, "#020A12", px(5))

    # Screen glow and traffic lights.
    glow = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    gd = ImageDraw.Draw(glow)
    gd.ellipse((px(250), px(430), px(760), px(760)), fill=(35, 162, 166, 34))
    glow = glow.filter(ImageFilter.GaussianBlur(px(50)))
    base.alpha_composite(glow)

    screen = ImageDraw.Draw(base)
    dot_y = px(466)
    for index, color in enumerate(("#FF5F57", "#FEBC2E", "#28C840")):
        cx = px(242 + index * 38)
        screen.ellipse((cx - px(12), dot_y - px(12), cx + px(12), dot_y + px(12)), fill=rgba(color), outline=(0, 0, 0, 55), width=px(1))
        screen.ellipse((cx - px(7), dot_y - px(9), cx + px(2), dot_y - px(3)), fill=(255, 255, 255, 90))

    # Terminal prompt.
    prompt_font = font("/System/Library/Fonts/SFNSMono.ttf", 148)
    screen.text((px(250), px(514)), ">_", font=prompt_font, fill=rgba("#FFD76A"))
    # A few dim terminal strokes, kept simple so the icon survives at 16 px.
    for i, width in enumerate((150, 220, 110)):
        screen.rounded_rectangle((px(258), px(690 + i * 22), px(258 + width), px(700 + i * 22)), radius=px(5), fill=(119, 210, 204, 44))

    # Command-key bow.
    key_center = (px(824), px(720))
    key_radius = px(104)
    paste_shadow(base, (key_center[0] - key_radius, key_center[1] - key_radius, key_center[0] + key_radius, key_center[1] + key_radius), key_radius, px(22), 100)

    # Shaft and teeth.
    shaft = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    sd = ImageDraw.Draw(shaft)
    sd.line((px(780), px(790), px(650), px(910)), fill=rgba("#F6C54F"), width=px(42), joint="curve")
    sd.line((px(780), px(790), px(650), px(910)), fill=rgba("#FFE49A"), width=px(18), joint="curve")
    sd.rounded_rectangle((px(638), px(866), px(690), px(904)), radius=px(10), fill=rgba("#F6C54F"))
    sd.rounded_rectangle((px(636), px(896), px(704), px(930)), radius=px(10), fill=rgba("#F6C54F"))
    sd.rounded_rectangle((px(646), px(874), px(678), px(894)), radius=px(6), fill=rgba("#FFE49A"))
    base.alpha_composite(shaft)

    # Gold bow with a Command symbol.
    bow = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    bd = ImageDraw.Draw(bow)
    bd.ellipse((key_center[0] - key_radius, key_center[1] - key_radius, key_center[0] + key_radius, key_center[1] + key_radius), fill=rgba("#F4BE45"))
    # Inner highlight and lower shade.
    bd.arc((key_center[0] - key_radius + px(10), key_center[1] - key_radius + px(10), key_center[0] + key_radius - px(10), key_center[1] + key_radius - px(10)), 200, 345, fill=rgba("#FFE9A0"), width=px(10))
    bd.arc((key_center[0] - key_radius + px(10), key_center[1] - key_radius + px(10), key_center[0] + key_radius - px(10), key_center[1] + key_radius - px(10)), 20, 165, fill=rgba("#C9881E"), width=px(8))
    command_font = font("/System/Library/Fonts/SFNS.ttf", 130)
    command = "\u2318"
    bbox = bd.textbbox((0, 0), command, font=command_font)
    tx = key_center[0] - (bbox[2] - bbox[0]) / 2 - bbox[0]
    ty = key_center[1] - (bbox[3] - bbox[1]) / 2 - bbox[1] - px(2)
    bd.text((tx, ty), command, font=command_font, fill=rgba("#0A2A3B"))
    base.alpha_composite(bow)

    # Inner rim around the whole icon.
    rim = ImageDraw.Draw(base)
    rim.rounded_rectangle(squircle, radius=px(214), outline=(255, 255, 255, 55), width=px(3))

    # Export.
    RES.mkdir(parents=True, exist_ok=True)
    EVIDENCE.mkdir(parents=True, exist_ok=True)
    final = base.resize((W, W), Image.Resampling.LANCZOS)
    final.save(EVIDENCE / "app-icon-1024.png")

    iconset = OUT / "dist/AppIcon.iconset"
    if iconset.exists():
        import shutil

        shutil.rmtree(iconset)
    iconset.mkdir(parents=True)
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
    for name, size in sizes.items():
        final.resize((size, size), Image.Resampling.LANCZOS).save(iconset / name)

    icns = RES / "AppIcon.icns"
    subprocess.run(["iconutil", "-c", "icns", str(iconset), "-o", str(icns)], check=True)
    print(icns)
    print(EVIDENCE / "app-icon-1024.png")
    return 0


if __name__ == "__main__":
    sys.exit(main())
