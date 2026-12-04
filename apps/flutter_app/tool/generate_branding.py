#!/usr/bin/env python3
"""Render the Pet Monitor brand mark and install it as the app icon on every platform.

Usage:
    python3 tool/generate_branding.py

Requires Pillow and numpy. The master artwork is drawn procedurally so the
launcher icons, adaptive-icon layers and the branding PNGs always stay in sync.
"""

from __future__ import annotations

import math
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parents[1]

BASE = 1024
SS = 3  # supersampling factor

GREEN = (55, 103, 85)        # #376755
GREEN_LIGHT = (74, 126, 106)  # #4A7E6A
GREEN_DARK = (40, 78, 64)    # #284E40
CREAM = (248, 247, 242)      # #F8F7F2
DEEP = (22, 37, 30)          # #16251E
AMBER = (255, 222, 183)      # #FFDEB7

HEAD_CENTER = (512, 560)
HEAD_RADIUS = 268
MARK_SCALE = 1.12


def _scale_point(p: tuple[float, float], scale: float) -> tuple[float, float]:
    half = BASE / 2
    return (half + (p[0] - half) * scale, half + (p[1] - half) * scale)


def _draw_mark(
    img: Image.Image,
    scale: float,
    *,
    cream: tuple[int, int, int] = CREAM,
    deep: tuple[int, int, int] = DEEP,
    amber: tuple[int, int, int] = AMBER,
    ring: tuple[int, int, int] = GREEN,
    lens_hole: bool = False,
) -> None:
    d = ImageDraw.Draw(img)

    def sc(v: float) -> int:
        return int(round(v * SS))

    def pt(p: tuple[float, float]) -> tuple[int, int]:
        x, y = _scale_point(p, scale)
        return (sc(x), sc(y))

    def circle(center, radius, fill=None, outline=None, width=1):
        c = _scale_point(center, scale)
        r = radius * scale
        box = [sc(c[0] - r), sc(c[1] - r), sc(c[0] + r), sc(c[1] + r)]
        d.ellipse(box, fill=fill, outline=outline, width=sc(width * scale))

    hc = HEAD_CENTER
    hr = HEAD_RADIUS

    # Ears: triangles anchored on the head circle so they blend into the silhouette.
    for side in (-1, 1):
        a_out = math.radians(135 if side < 0 else 45)
        a_in = math.radians(100 if side < 0 else 80)
        p_out = (hc[0] + side * hr * abs(math.cos(a_out)),
                 hc[1] - hr * math.sin(a_out))
        p_in = (hc[0] + side * hr * abs(math.cos(a_in)),
                hc[1] - hr * math.sin(a_in))
        mid = ((p_out[0] + p_in[0]) / 2, (p_out[1] + p_in[1]) / 2)
        vx, vy = mid[0] - hc[0], mid[1] - hc[1]
        n = math.hypot(vx, vy)
        apex = (mid[0] + 150 * vx / n, mid[1] + 150 * vy / n)
        d.polygon([pt(apex), pt(p_out), pt(p_in)], fill=cream)

    circle(hc, hr, fill=cream)

    lens_c = (hc[0], hc[1] - 8)
    ring_r = 134
    ring_w = 44

    if lens_hole:
        circle(lens_c, ring_r + ring_w / 2, fill=(0, 0, 0, 0))
        return

    # Camera lens ring.
    lc = _scale_point(lens_c, scale)
    rr = ring_r * scale
    d.ellipse([sc(lc[0] - rr), sc(lc[1] - rr), sc(lc[0] + rr), sc(lc[1] + rr)],
              outline=ring, width=sc(ring_w * scale))

    lens_r = ring_r - ring_w // 2 - 2
    circle(lens_c, lens_r, fill=deep)

    # Glass glare.
    hl_r = (lens_r - 26) * scale
    d.arc([sc(lc[0] - hl_r), sc(lc[1] - hl_r),
           sc(lc[0] + hl_r), sc(lc[1] + hl_r)],
          start=192, end=248, fill=(139, 178, 160), width=sc(15 * scale))

    # Recording indicator.
    ang = math.radians(-40)
    dot = (lens_c[0] + ring_r * math.cos(ang), lens_c[1] + ring_r * math.sin(ang))
    circle(dot, 26, fill=cream)
    circle(dot, 17, fill=amber)


def render(
    *,
    rounded: bool = True,
    scale: float = MARK_SCALE,
    background: bool = True,
    pad: float = 0.0,
    circle: bool = False,
    monochrome: bool = False,
) -> Image.Image:
    """Render the mark at BASE resolution."""
    w = BASE * SS
    if background:
        yy, xx = np.mgrid[0:w, 0:w]
        cx, cy = w * 0.30, w * 0.16
        dist = np.sqrt((xx - cx) ** 2 + (yy - cy) ** 2) / (w * 0.95)
        t = np.clip(dist, 0, 1)[..., None]
        bg = np.array(GREEN_LIGHT) * (1 - t) + np.array(GREEN_DARK) * t
        img = Image.fromarray(bg.astype(np.uint8), "RGB").convert("RGBA")
    else:
        img = Image.new("RGBA", (w, w), (0, 0, 0, 0))

    if monochrome:
        # White silhouette with the lens punched out; the system tints it.
        tmp = Image.new("RGBA", (w, w), (0, 0, 0, 0))
        _draw_mark(tmp, scale, cream=(255, 255, 255), deep=(255, 255, 255),
                   amber=(255, 255, 255), ring=(255, 255, 255), lens_hole=True)
        return tmp.resize((BASE, BASE), Image.LANCZOS)

    _draw_mark(img, scale)

    # Apply the icon mask before adding padding so the body keeps its corners.
    if circle or rounded:
        mask = Image.new("L", (w, w), 0)
        md = ImageDraw.Draw(mask)
        if circle:
            md.ellipse([0, 0, w - 1, w - 1], fill=255)
        else:
            md.rounded_rectangle([0, 0, w - 1, w - 1],
                                 radius=int(round(w * 0.219)), fill=255)
        img.putalpha(Image.composite(img.getchannel("A"),
                                     Image.new("L", (w, w), 0), mask))

    img = img.resize((BASE, BASE), Image.LANCZOS)

    if pad:
        size = int(round(BASE * (1 - 2 * pad)))
        body = img.resize((size, size), Image.LANCZOS)
        padded = Image.new("RGBA", (BASE, BASE), (0, 0, 0, 0))
        off = (BASE - size) // 2
        padded.paste(body, (off, off), body)
        img = padded

    return img


def save(img: Image.Image, path: Path, size: int, *, opaque: bool = False) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    out = img.resize((size, size), Image.LANCZOS)
    if opaque:
        flat = Image.new("RGB", out.size, GREEN)
        flat.paste(out, mask=out.getchannel("A"))
        flat.save(path, "PNG")
    else:
        out.save(path, "PNG")


def main() -> None:
    branding = ROOT / "assets" / "branding"
    android_res = ROOT / "android" / "app" / "src" / "main" / "res"

    rounded = render(rounded=True)
    round_icon = render(rounded=True, circle=True)
    square = render(rounded=False)
    mac_icon = render(rounded=True, pad=0.098)
    foreground = render(rounded=False, background=False, scale=0.9)
    monochrome = render(background=False, scale=0.9, monochrome=True)

    # Branding exports.
    save(rounded, branding / "app_logo.png", 1024)
    save(rounded, branding / "app_logo_192.png", 192)
    save(rounded, branding / "app_logo_48.png", 48)
    save(square, branding / "app_logo_square.png", 1024)

    # Android legacy launcher icons.
    densities = {"mdpi": 48, "hdpi": 72, "xhdpi": 96, "xxhdpi": 144, "xxxhdpi": 192}
    for dpi, size in densities.items():
        save(rounded, android_res / f"mipmap-{dpi}" / "ic_launcher.png", size)
        save(round_icon, android_res / f"mipmap-{dpi}" / "ic_launcher_round.png", size)

    # Android adaptive icon layers (108dp canvas, mark inside the safe zone).
    adaptive = {"mdpi": 108, "hdpi": 162, "xhdpi": 216, "xxhdpi": 324, "xxxhdpi": 432}
    for dpi, size in adaptive.items():
        save(foreground, android_res / f"drawable-{dpi}" / "ic_launcher_foreground.png", size)
        save(monochrome, android_res / f"drawable-{dpi}" / "ic_launcher_monochrome.png", size)

    adaptive_xml = """<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@drawable/ic_launcher_background" />
    <foreground android:drawable="@drawable/ic_launcher_foreground" />
    <monochrome android:drawable="@drawable/ic_launcher_monochrome" />
</adaptive-icon>
"""
    for name in ("ic_launcher", "ic_launcher_round"):
        target = android_res / "mipmap-anydpi-v26" / f"{name}.xml"
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(adaptive_xml, encoding="utf-8")

    (android_res / "drawable" / "ic_launcher_background.xml").write_text(
        """<?xml version="1.0" encoding="utf-8"?>
<shape xmlns:android="http://schemas.android.com/apk/res/android" android:shape="rectangle">
    <gradient
        android:type="radial"
        android:centerX="0.30"
        android:centerY="0.16"
        android:gradientRadius="96dp"
        android:startColor="#4A7E6A"
        android:endColor="#284E40" />
</shape>
""",
        encoding="utf-8",
    )

    # iOS: opaque, square; the system applies the mask.
    ios_dir = ROOT / "ios" / "Runner" / "Assets.xcassets" / "AppIcon.appiconset"
    ios_sizes = {
        "Icon-App-20x20@1x.png": 20, "Icon-App-20x20@2x.png": 40,
        "Icon-App-20x20@3x.png": 60, "Icon-App-29x29@1x.png": 29,
        "Icon-App-29x29@2x.png": 58, "Icon-App-29x29@3x.png": 87,
        "Icon-App-40x40@1x.png": 40, "Icon-App-40x40@2x.png": 80,
        "Icon-App-40x40@3x.png": 120, "Icon-App-60x60@2x.png": 120,
        "Icon-App-60x60@3x.png": 180, "Icon-App-76x76@1x.png": 76,
        "Icon-App-76x76@2x.png": 152, "Icon-App-83.5x83.5@2x.png": 167,
        "Icon-App-1024x1024@1x.png": 1024,
    }
    for name, size in ios_sizes.items():
        save(square, ios_dir / name, size, opaque=True)

    # macOS: rounded body with transparent padding, per Apple's icon grid.
    macos_dir = ROOT / "macos" / "Runner" / "Assets.xcassets" / "AppIcon.appiconset"
    for size in (16, 32, 64, 128, 256, 512, 1024):
        save(mac_icon, macos_dir / f"app_icon_{size}.png", size)

    # Windows .ico.
    ico = rounded.resize((256, 256), Image.LANCZOS)
    ico.save(ROOT / "windows" / "runner" / "resources" / "app_icon.ico",
             format="ICO", sizes=[(16, 16), (24, 24), (32, 32), (48, 48),
                                  (64, 64), (128, 128), (256, 256)])

    print("branding + platform icons written")


if __name__ == "__main__":
    main()
