"""preview.py — 4x labelled contact sheets and animated GIFs into tools/out/ (Step 05). Previews are for eyes
only (git-ignored); they are not part of the determinism contract."""
from __future__ import annotations

from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFont

SCALE = 4
TINT_SAMPLES = [(198, 90, 67), (83, 140, 179), (123, 168, 69), (220, 183, 68)]   # red_3, cool_3, green_4, gold_3


def _checker(w: int, h: int, cell: int = 8) -> Image.Image:
    ys, xs = np.mgrid[0:h, 0:w]
    v = np.where(((xs // cell) + (ys // cell)) % 2 == 0, 52, 64).astype(np.uint8)
    return Image.fromarray(np.dstack([v, v, v + 6]))


def _font() -> ImageFont.ImageFont:
    try:
        return ImageFont.load_default(size=11)
    except TypeError:
        return ImageFont.load_default()


def _tinted(rgba: np.ndarray, rgb: tuple[int, int, int]) -> np.ndarray:
    out = rgba.copy()
    for c in range(3):
        out[:, :, c] = (rgba[:, :, c].astype(np.uint32) * rgb[c] // 255).astype(np.uint8)
    return out


def contact_sheet(items: list[tuple[str, np.ndarray, bool, tuple[int, int]]], path: Path, title: str) -> None:
    """items: (label, rgba frame, is_tint, origin). Tint frames also show 4 tinted samples. Origins are marked."""
    font = _font()
    tiles: list[tuple[str, Image.Image]] = []
    for label, rgba, is_tint, (ox, oy) in items:
        arrs = [rgba] + ([_tinted(rgba, c) for c in TINT_SAMPLES] if is_tint else [])
        h, w = rgba.shape[:2]
        strip = Image.new("RGBA", ((w * SCALE + 4) * len(arrs), h * SCALE), (0, 0, 0, 0))
        for i, a in enumerate(arrs):
            big = Image.fromarray(a).resize((w * SCALE, h * SCALE), Image.Resampling.NEAREST)
            strip.alpha_composite(big, (i * (w * SCALE + 4), 0))
        d = ImageDraw.Draw(strip)
        mx, my = ox * SCALE, oy * SCALE
        d.line([(mx - 3, my), (mx + 3, my)], fill=(255, 0, 255, 255))
        d.line([(mx, my - 3), (mx, my + 3)], fill=(255, 0, 255, 255))
        tiles.append((label, strip))
    pad, lab_h = 8, 14
    col_w = max(max(t.width for _, t in tiles), max(int(font.getlength(lbl)) for lbl, _ in tiles)) + pad
    cols = max(1, min(6, 1100 // col_w))
    rows = -(-len(tiles) // cols)
    row_h = [0] * rows
    for i, (_, t) in enumerate(tiles):
        row_h[i // cols] = max(row_h[i // cols], t.height + lab_h + pad)
    W = cols * col_w + pad
    H = 24 + sum(row_h) + pad
    sheet = _checker(W, H).convert("RGBA")
    d = ImageDraw.Draw(sheet)
    d.rectangle([0, 0, W, 20], fill=(20, 16, 26, 255))
    d.text((pad, 4), title, fill=(230, 223, 203, 255), font=font)
    y = 24
    for r in range(rows):
        for c in range(cols):
            i = r * cols + c
            if i >= len(tiles):
                break
            label, t = tiles[i]
            x = pad + c * col_w
            sheet.alpha_composite(t, (x, y))
            d.text((x, y + t.height + 2), label, fill=(230, 223, 203, 255), font=font)
        y += row_h[r]
    path.parent.mkdir(parents=True, exist_ok=True)
    sheet.convert("RGB").save(path, format="PNG")


def anim_gif(frames: list[np.ndarray], fps: float, path: Path, origins: list[tuple[int, int]] | None = None) -> None:
    """Animated GIF at 4x on a dark background. Frames of different sizes are aligned by their origins."""
    if origins is None:
        origins = [(0, 0)] * len(frames)
    left = max(ox for ox, _ in origins)
    top = max(oy for _, oy in origins)
    right = max(f.shape[1] - ox for f, (ox, _) in zip(frames, origins))
    bottom = max(f.shape[0] - oy for f, (_, oy) in zip(frames, origins))
    W, H = (left + right + 4) * SCALE, (top + bottom + 4) * SCALE
    out = []
    for f, (ox, oy) in zip(frames, origins):
        bg = Image.new("RGBA", (W, H), (40, 34, 48, 255))
        big = Image.fromarray(f).resize((f.shape[1] * SCALE, f.shape[0] * SCALE), Image.Resampling.NEAREST)
        bg.alpha_composite(big, ((left - ox + 2) * SCALE, (top - oy + 2) * SCALE))
        out.append(bg.convert("RGB"))
    path.parent.mkdir(parents=True, exist_ok=True)
    out[0].save(path, format="GIF", save_all=True, append_images=out[1:], duration=int(round(1000 / fps)), loop=0)
