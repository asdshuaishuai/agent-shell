#!/usr/bin/env python3
"""Generate the Agent Shell app icon and write every platform icon size.

The mark matches the in-app ShellMark: a violet-to-cyan field with three
nested white rounded rectangles and a small highlight.
"""

from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parents[1]
SUPERSAMPLE = 3
BASE = 1024
SIZE = BASE * SUPERSAMPLE

VIOLET = np.array([124, 58, 237], dtype=np.float32)
INDIGO = np.array([79, 70, 229], dtype=np.float32)
CYAN = np.array([34, 211, 238], dtype=np.float32)


def _background() -> Image.Image:
    coords = np.linspace(0.0, 1.0, SIZE, dtype=np.float32)
    x = coords[None, :]
    y = coords[:, None]
    t = np.clip(0.45 * x + 0.65 * y, 0.0, 1.0)

    rgb = np.empty((SIZE, SIZE, 3), dtype=np.float32)
    first = t <= 0.5
    local = np.where(first, t / 0.5, (t - 0.5) / 0.5)[..., None]
    low = VIOLET[None, None, :] * (1 - local) + INDIGO[None, None, :] * local
    high = INDIGO[None, None, :] * (1 - local) + CYAN[None, None, :] * local
    rgb[:] = np.where(first[..., None], low, high)

    # Soft light from the top-left corner.
    cx, cy = 0.24 * SIZE, 0.16 * SIZE
    dist = np.sqrt((np.arange(SIZE)[None, :] - cx) ** 2 + (np.arange(SIZE)[:, None] - cy) ** 2)
    glow = np.clip(1.0 - dist / (0.62 * SIZE), 0.0, 1.0)[..., None] ** 2 * 46
    rgb = rgb + (255 - rgb) * (glow / 255.0)

    return Image.fromarray(np.clip(rgb, 0, 255).astype(np.uint8), "RGB")


def _mark() -> Image.Image:
    image = _background().convert("RGBA")
    overlay = Image.new("RGBA", image.size, (0, 0, 0, 0))
    draw = ImageDraw.Draw(overlay)

    # Three nested rounded rectangles, like ShellMark.
    for index, (inset, alpha) in enumerate(((0.15, 235), (0.29, 180), (0.43, 125))):
        rect = SIZE * inset
        width = SIZE - rect * 2
        radius = width * 0.26
        draw.rounded_rectangle(
            (rect, rect, SIZE - rect, SIZE - rect),
            radius=radius,
            outline=(255, 255, 255, alpha),
            width=int(SIZE * 0.045),
        )

    image = Image.alpha_composite(image, overlay)
    return image.convert("RGB")


def _resize(image: Image.Image, size: int) -> Image.Image:
    return image.resize((size, size), Image.LANCZOS)


def _write_ios(master: Image.Image) -> None:
    folder = ROOT / "ios/Runner/Assets.xcassets/AppIcon.appiconset"
    sizes = {
        "Icon-App-20x20@1x.png": 20,
        "Icon-App-20x20@2x.png": 40,
        "Icon-App-20x20@3x.png": 60,
        "Icon-App-29x29@1x.png": 29,
        "Icon-App-29x29@2x.png": 58,
        "Icon-App-29x29@3x.png": 87,
        "Icon-App-40x40@1x.png": 40,
        "Icon-App-40x40@2x.png": 80,
        "Icon-App-40x40@3x.png": 120,
        "Icon-App-60x60@2x.png": 120,
        "Icon-App-60x60@3x.png": 180,
        "Icon-App-76x76@1x.png": 76,
        "Icon-App-76x76@2x.png": 152,
        "Icon-App-83.5x83.5@2x.png": 167,
        "Icon-App-1024x1024@1x.png": 1024,
    }
    for name, size in sizes.items():
        _resize(master, size).save(folder / name)


def _write_android(master: Image.Image) -> None:
    folder = ROOT / "android/app/src/main/res"
    sizes = {
        "mipmap-mdpi": 48,
        "mipmap-hdpi": 72,
        "mipmap-xhdpi": 96,
        "mipmap-xxhdpi": 144,
        "mipmap-xxxhdpi": 192,
    }
    for name, size in sizes.items():
        _resize(master, size).save(folder / name / "ic_launcher.png")


def _write_macos(master: Image.Image) -> None:
    folder = ROOT / "macos/Runner/Assets.xcassets/AppIcon.appiconset"
    sizes = {
        "app_icon_16.png": 16,
        "app_icon_32.png": 32,
        "app_icon_64.png": 64,
        "app_icon_128.png": 128,
        "app_icon_256.png": 256,
        "app_icon_512.png": 512,
        "app_icon_1024.png": 1024,
    }
    base = 1024
    inset = int(base * 0.08)
    radius = int(base * 0.22)
    macOS = Image.new("RGBA", (base, base), (0, 0, 0, 0))
    tile = _resize(master, base - inset * 2).convert("RGBA")
    mask = Image.new("L", tile.size, 0)
    ImageDraw.Draw(mask).rounded_rectangle(
        (0, 0, tile.size[0], tile.size[1]), radius=radius, fill=255
    )
    macOS.paste(tile, (inset, inset), mask)
    for name, size in sizes.items():
        macOS.resize((size, size), Image.LANCZOS).save(folder / name)


def main() -> None:
    master = _mark()
    _write_ios(master)
    _write_android(master)
    _write_macos(master)
    _resize(master, BASE).save(Path("/tmp/agent_shell_icon_1024.png"))
    print("icons written: ios, android, macos")


if __name__ == "__main__":
    main()
