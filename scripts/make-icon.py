#!/usr/bin/env python3
"""Draw the MP4 to MP3 app icon and the disk-image background.

Run from the repo root: python3 scripts/make-icon.py
"""

from __future__ import annotations

import json
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = Path(__file__).resolve().parents[1]
ICONSET = ROOT / "Assets.xcassets" / "AppIcon.appiconset"
ACCENT = ROOT / "Assets.xcassets" / "AccentColor.colorset"
FONT = Path("/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf")
FONT_BOLD = Path("/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf")

# Deep orange that stays readable with white button text in light and dark mode.
ACCENT_RGB = (0.761, 0.255, 0.047)  # #C2410C


def gradient(size: int) -> Image.Image:
    top = (255, 186, 96)
    bottom = (188, 54, 22)
    img = Image.new("RGBA", (size, size))
    px = img.load()
    last = max(1, size - 1)
    for y in range(size):
        for x in range(size):
            t = (0.12 * x + 0.88 * y) / last
            t = t * t * (3 - 2 * t)
            px[x, y] = (
                int(top[0] + (bottom[0] - top[0]) * t),
                int(top[1] + (bottom[1] - top[1]) * t),
                int(top[2] + (bottom[2] - top[2]) * t),
                255,
            )
    return img


def gloss(img: Image.Image) -> Image.Image:
    size = img.size[0]
    overlay = Image.new("RGBA", img.size, (0, 0, 0, 0))
    draw = ImageDraw.Draw(overlay)
    draw.ellipse(
        [-size * 0.15, -size * 0.42, size * 0.92, size * 0.58],
        fill=(255, 255, 255, 46),
    )
    overlay = overlay.filter(ImageFilter.GaussianBlur(radius=max(1, size * 0.035)))
    return Image.alpha_composite(img, overlay)


def draw_icon(size: int) -> Image.Image:
    img = gloss(gradient(size))
    draw = ImageDraw.Draw(img)
    font = ImageFont.truetype(str(FONT), int(size * 0.72))
    glyph = "♪"
    bbox = draw.textbbox((0, 0), glyph, font=font)
    width = bbox[2] - bbox[0]
    height = bbox[3] - bbox[1]
    x = (size - width) / 2 - bbox[0]
    y = (size - height) / 2 - bbox[1] - size * 0.03
    shadow = Image.new("RGBA", img.size, (0, 0, 0, 0))
    ImageDraw.Draw(shadow).text((x, y + size * 0.018), glyph, font=font, fill=(90, 24, 0, 110))
    shadow = shadow.filter(ImageFilter.GaussianBlur(radius=max(1, size * 0.012)))
    img = Image.alpha_composite(img, shadow)
    ImageDraw.Draw(img).text((x, y), glyph, font=font, fill=(255, 252, 248, 255))
    return img


def write_icons() -> None:
    ICONSET.mkdir(parents=True, exist_ok=True)
    specs = [
        ("icon_16x16.png", 16, "16x16", "1x"),
        ("icon_16x16@2x.png", 32, "16x16", "2x"),
        ("icon_32x32.png", 32, "32x32", "1x"),
        ("icon_32x32@2x.png", 64, "32x32", "2x"),
        ("icon_128x128.png", 128, "128x128", "1x"),
        ("icon_128x128@2x.png", 256, "128x128", "2x"),
        ("icon_256x256.png", 256, "256x256", "1x"),
        ("icon_256x256@2x.png", 512, "256x256", "2x"),
        ("icon_512x512.png", 512, "512x512", "1x"),
        ("icon_512x512@2x.png", 1024, "512x512", "2x"),
    ]
    images = []
    for filename, pixels, point, scale in specs:
        icon = draw_icon(pixels).convert("RGB")
        icon.save(ICONSET / filename, "PNG")
        images.append(
            {
                "filename": filename,
                "idiom": "mac",
                "scale": scale,
                "size": point,
            }
        )
    contents = {"images": images, "info": {"author": "xcode", "version": 1}}
    (ICONSET / "Contents.json").write_text(json.dumps(contents, indent=2) + "\n")



def write_accent() -> None:
    ACCENT.mkdir(parents=True, exist_ok=True)
    red, green, blue = (f"{channel:.3f}" for channel in ACCENT_RGB)
    color = {
        "colors": [
            {
                "color": {
                    "color-space": "srgb",
                    "components": {
                        "alpha": "1.000",
                        "blue": blue,
                        "green": green,
                        "red": red,
                    },
                },
                "idiom": "universal",
            }
        ],
        "info": {"author": "xcode", "version": 1},
    }
    (ACCENT / "Contents.json").write_text(json.dumps(color, indent=2) + "\n")
    (ROOT / "Assets.xcassets" / "Contents.json").write_text(
        json.dumps({"info": {"author": "xcode", "version": 1}}, indent=2) + "\n"
    )


def write_dmg_background() -> None:
    width, height = 640, 420
    img = Image.new("RGB", (width, height), (246, 243, 239))
    draw = ImageDraw.Draw(img)
    title_font = ImageFont.truetype(str(FONT_BOLD), 22)
    body_font = ImageFont.truetype(str(FONT), 15)
    title = "Drag the app into Applications"
    body = "Then open MP4 to MP3 from your Applications folder."
    ink = (62, 44, 38)
    accent = (194, 65, 12)

    def centered(text: str, font: ImageFont.FreeTypeFont, y: int, fill: tuple[int, int, int]) -> None:
        bbox = draw.textbbox((0, 0), text, font=font)
        x = (width - (bbox[2] - bbox[0])) / 2
        draw.text((x, y), text, font=font, fill=fill)

    centered(title, title_font, 32, ink)
    centered(body, body_font, 64, (110, 90, 82))

    # Sits in the gap between the app icon (center x=160) and Applications (center x=480).
    y = 214
    draw.line([(248, y), (368, y)], fill=accent, width=6)
    draw.polygon([(364, y - 14), (396, y), (364, y + 14)], fill=accent)
    out = ROOT / "packaging" / "dmg-background.png"
    out.parent.mkdir(parents=True, exist_ok=True)
    img.save(out, "PNG")


def main() -> None:
    write_icons()
    write_accent()
    write_dmg_background()
    print("Wrote icon, accent color, and disk-image background.")


if __name__ == "__main__":
    main()
