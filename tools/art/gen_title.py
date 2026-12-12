"""gen_title.py — the main menu (title screen) art, cut from the owner's painted key art.

Input:  tools/art/title_src/key_art.webp (owner-supplied painting, 1344x756, logo + 4 baked menu buttons).
Output: datafiles/art/title/title_bg.png        the painting with the 4 baked buttons erased (filled from around)
        datafiles/art/title/title_ui.png        atlas: 3 button frames (normal / hover / disabled, text removed),
                                                a hover glow, 4 label masks, a soft dot and a fog strip
        datafiles/art/title/title_manifest.json frame rects + anchors, button centres, focus rect, ambient fx
        tools/out/title_preview_*.png, tools/out/title_report.txt

The painting is hand-made art (CLAUDE.md §3 "replaceable by hand-made art"): it is not palette-checked and is
loaded by scr_ui_title with sprite_add (like world_map.png), not through the atlas index. The button geometry
below was measured on the painting; replacing the painting with a new one needs new measurements.

Usage (PowerShell, any folder):
    python tools\\art\\gen_title.py
Deterministic: the same input gives byte-identical outputs (the fog noise uses a fixed seed).
"""
from __future__ import annotations

import hashlib
import json
import platform
import sys
from pathlib import Path

import numpy as np
import PIL
from PIL import Image, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parents[2]
SRC = ROOT / "tools" / "art" / "title_src" / "key_art.webp"
OUT = ROOT / "datafiles" / "art" / "title"
OUT_PREVIEW = ROOT / "tools" / "out"
SEED = 1009 ^ 0x7171E              # fog noise
REL = "art/title/"                 # paths inside datafiles, as the game reads them

IMAGE_W, IMAGE_H = 1344, 756

# --- measured on the painting (image px) -------------------------------------------------------------------
# Button centres. 'look' = the state the painting shows for that button; it decides which outline is erased.
BUTTONS = [
    {"id": "start",    "cx": 335.5, "cy": 429.0, "look": "hover"},
    {"id": "continue", "cx": 335.5, "cy": 499.0, "look": "disabled"},
    {"id": "options",  "cx": 335.5, "cy": 568.0, "look": "normal"},
    {"id": "exit",     "cx": 335.5, "cy": 636.0, "look": "normal"},
]
# Which painted button each master frame is cut from.
MASTER_FROM = {"normal": "options", "hover": "start", "disabled": "continue"}
HIT_W, HIT_H = 322, 60             # clickable box (body + end caps), centred on the button

# Outline of one button relative to its centre (pixel centres). The hover look adds a crown on top and a gem below.
_SIDE = [(-161.5, 0.0), (-140.0, -28.0), (-117.5, -31.0), (-115.5, -28.0)]
_NOTCH_TOP = [(-10.0, -28.0), (0.0, -33.0), (10.0, -28.0)]
_CROWN_TOP = [(-34.0, -28.0), (-20.0, -36.5), (-11.0, -31.0), (0.0, -42.5), (11.0, -31.0), (20.0, -36.5), (34.0, -28.0)]
_NOTCH_BOT = [(10.0, 27.5), (0.0, 33.0), (-10.0, 27.5)]
_CROWN_BOT = [(28.0, 27.5), (14.0, 31.5), (0.0, 34.5), (-14.0, 31.5), (-28.0, 27.5)]


def outline(look: str) -> list[tuple[float, float]]:
    """Clockwise polygon: left tip, top-left cap, top edge (+ notch / crown), right cap, bottom edge, back."""
    top = _CROWN_TOP if look == "hover" else _NOTCH_TOP
    bot = _CROWN_BOT if look == "hover" else _NOTCH_BOT
    left_top = _SIDE
    right_top = [(-x, y) for (x, y) in reversed(_SIDE)]
    right_bot = [(-x, -y) for (x, y) in _SIDE]
    left_bot = [(x, -y) for (x, y) in reversed(_SIDE)]
    return left_top + top + right_top + right_bot[1:] + bot + left_bot[:-1]


# Text area searched for the baked label (relative to the centre); runes sit outside it.
TEXT_BOX = (-98, -17, 98, 17)

# Image area kept on screen when the window is not 16:9 (logo, buttons, the necromancer).
FOCUS = {"x0": 70, "y0": 24, "x1": 1120, "y1": 744}

# Ambient effects, drawn by scr_ui_title over the painting (image px, colours as hex).
FX = {
    "glows": [   # additive soft lights: steady pulse or flicker
        {"id": "moon", "x": 1018, "y": 152, "r": 150, "col": "#b8c6ff", "a0": 0.05, "a1": 0.11, "hz": 0.12, "flicker": 0.0},
        {"id": "staff_flame", "x": 776, "y": 222, "r": 64, "col": "#b071ff", "a0": 0.14, "a1": 0.32, "hz": 0.9, "flicker": 0.5},
        {"id": "lantern_l", "x": 661, "y": 313, "r": 36, "col": "#9c86ff", "a0": 0.16, "a1": 0.30, "hz": 1.3, "flicker": 0.6},
        {"id": "lantern_r", "x": 1190, "y": 243, "r": 36, "col": "#9c86ff", "a0": 0.16, "a1": 0.30, "hz": 1.1, "flicker": 0.6},
        {"id": "logo_gem_top", "x": 338, "y": 118, "r": 24, "col": "#c58cff", "a0": 0.10, "a1": 0.34, "hz": 0.35, "flicker": 0.0},
        {"id": "logo_gem_bot", "x": 338, "y": 323, "r": 20, "col": "#c58cff", "a0": 0.08, "a1": 0.30, "hz": 0.30, "flicker": 0.0},
        {"id": "wisp_1", "x": 116, "y": 160, "r": 22, "col": "#7fd8ff", "a0": 0.10, "a1": 0.28, "hz": 0.8, "flicker": 0.4},
        {"id": "wisp_2", "x": 686, "y": 198, "r": 22, "col": "#7fd8ff", "a0": 0.10, "a1": 0.28, "hz": 0.7, "flicker": 0.4},
        {"id": "wisp_3", "x": 1143, "y": 212, "r": 20, "col": "#7fd8ff", "a0": 0.10, "a1": 0.26, "hz": 0.9, "flicker": 0.4},
        {"id": "wisp_4", "x": 26, "y": 366, "r": 22, "col": "#7fd8ff", "a0": 0.10, "a1": 0.26, "hz": 0.6, "flicker": 0.4},
    ],
    "wisps": {   # rising spirit motes
        "count": 26, "area": [0, 330, 1344, 756], "cols": ["#7fd8ff", "#a98bff", "#c9a8ff"],
        "speed": [7, 18], "life": [4.0, 8.0], "size": [5, 12], "sway": [6, 16], "alpha": 0.55,
    },
    "sparkles": {   # twinkling stars in the sky
        "count": 14, "area": [0, 0, 1344, 420], "col": "#e6ddff", "life": [1.2, 2.6], "size": [3, 7], "alpha": 0.8,
    },
    "fog": [   # drifting fog bands (fx_fog, tiled horizontally)
        {"y": 560, "h": 210, "speed": 9.0, "alpha": 0.20, "col": "#b4c4d8", "xscale": 1.8},
        {"y": 640, "h": 140, "speed": -14.0, "alpha": 0.14, "col": "#c8d4e4", "xscale": 1.3},
    ],
    "hover": {"glow_col": "#a86bff", "glow_alpha": 0.85, "pulse_hz": 0.6, "label": "#ffffff", "label_glow": "#b98cff"},
    "label_normal": "#e4e0ec",
    "label_disabled": "#86828f",
    "fade_in_s": 0.9,
}


# =====================================================================================================
# helpers
# =====================================================================================================

def lum(a: np.ndarray) -> np.ndarray:
    return a[..., 0] * 0.299 + a[..., 1] * 0.587 + a[..., 2] * 0.114


def poly_coverage(points: list[tuple[float, float]], cx: float, cy: float, w: int, h: int, ss: int = 4) -> np.ndarray:
    """Anti-aliased coverage (0..1) of a polygon given relative to (cx, cy), on a w x h image (4x supersampled)."""
    im = Image.new("L", (w * ss, h * ss), 0)
    pts = [((cx + px + 0.5) * ss, (cy + py + 0.5) * ss) for (px, py) in points]
    ImageDraw.Draw(im).polygon(pts, fill=255)
    im = im.resize((w, h), Image.BOX)
    return np.asarray(im, dtype=np.float32) / 255.0


def grow(mask: np.ndarray, px: int) -> np.ndarray:
    """Dilates a 0..1 mask by px pixels (max filter)."""
    if px <= 0:
        return mask
    im = Image.fromarray(np.round(mask * 255).astype(np.uint8))
    im = im.filter(ImageFilter.MaxFilter(px * 2 + 1))
    return np.asarray(im, dtype=np.float32) / 255.0


def blur(mask: np.ndarray, r: float) -> np.ndarray:
    im = Image.fromarray(np.round(np.clip(mask, 0, 1) * 255).astype(np.uint8))
    return np.asarray(im.filter(ImageFilter.GaussianBlur(r)), dtype=np.float32) / 255.0


def pull_push(img: np.ndarray, known: np.ndarray) -> np.ndarray:
    """Fills unknown pixels from their surroundings (pull-push pyramid). img float HxWx3, known bool HxW."""
    w = known.astype(np.float64)
    c = img.astype(np.float64) * w[..., None]
    levels = [(c, w)]
    while min(c.shape[0], c.shape[1]) > 2:
        h2, w2 = (c.shape[0] + 1) // 2, (c.shape[1] + 1) // 2
        cp = np.zeros((h2 * 2, w2 * 2, 3)); cp[:c.shape[0], :c.shape[1]] = c
        wp = np.zeros((h2 * 2, w2 * 2)); wp[:w.shape[0], :w.shape[1]] = w
        c = cp.reshape(h2, 2, w2, 2, 3).sum(axis=(1, 3))
        w = wp.reshape(h2, 2, w2, 2).sum(axis=(1, 3))
        s = np.minimum(w, 1.0) / np.maximum(w, 1e-9)       # clamp weight to 1, keep the average colour
        c = c * s[..., None]
        w = np.minimum(w, 1.0)
        levels.append((c, w))
    est = levels[-1][0] / np.maximum(levels[-1][1], 1e-9)[..., None]
    for c, w in reversed(levels[:-1]):
        H, W = w.shape
        up = np.zeros((H, W, 3))
        for ch in range(3):
            im = Image.fromarray(est[..., ch].astype(np.float32), mode="F")
            up[..., ch] = np.asarray(im.resize((W, H), Image.BILINEAR), dtype=np.float64)
        avg = c / np.maximum(w, 1e-9)[..., None]
        wc = np.clip(w, 0.0, 1.0)[..., None]
        est = avg * wc + up * (1.0 - wc)
    return est


def text_bbox(L: np.ndarray, cx: float, cy: float) -> tuple[int, int, int, int]:
    """Bounding box (x0, y0, x1, y1 inclusive, image px) of the bright label inside TEXT_BOX."""
    x0, y0 = int(cx + TEXT_BOX[0]), int(cy + TEXT_BOX[1])
    x1, y1 = int(cx + TEXT_BOX[2]), int(cy + TEXT_BOX[3])
    reg = L[y0:y1 + 1, x0:x1 + 1]
    base = float(np.median(reg))
    top = float(np.percentile(reg, 99.5))
    hot = reg > base + 0.42 * (top - base)
    ys, xs = np.nonzero(hot)
    if len(xs) == 0:
        raise SystemExit(f"no label found near ({cx},{cy})")
    return x0 + int(xs.min()) - 3, y0 + int(ys.min()) - 3, x0 + int(xs.max()) + 3, y0 + int(ys.max()) + 3


def erase_text(img: np.ndarray, box: tuple[int, int, int, int]) -> np.ndarray:
    """Row by row linear fill between the pixels left and right of the box (keeps horizontal light streaks)."""
    out = img.copy()
    x0, y0, x1, y1 = box
    n = x1 - x0 + 2
    t = (np.arange(1, n) / n)[:, None]
    for y in range(y0, y1 + 1):
        a = img[y, x0 - 3:x0].mean(axis=0)
        b = img[y, x1 + 1:x1 + 4].mean(axis=0)
        out[y, x0:x1 + 1] = a * (1 - t) + b * t
    # soften the seams between rows a little (vertical 3-tap blur inside the box only)
    seg = out[y0 - 1:y1 + 2, x0:x1 + 1].copy()
    out[y0:y1 + 1, x0:x1 + 1] = (seg[:-2] + seg[1:-1] * 2 + seg[2:]) / 4
    return out


def tile_noise(rng: np.random.Generator, w: int, h: int, cells: int) -> np.ndarray:
    """Smooth value noise, tileable horizontally (cells across w)."""
    cy = max(2, int(round(cells * h / w)))
    grid = rng.random((cy + 1, cells))
    xs = np.arange(w) / w * cells
    ys = np.arange(h) / h * cy
    xi = np.floor(xs).astype(np.int64); xf = xs - xi
    yi = np.floor(ys).astype(np.int64); yf = ys - yi
    sx = xf * xf * (3 - 2 * xf); sy = yf * yf * (3 - 2 * yf)
    x0 = xi % cells; x1 = (xi + 1) % cells
    y0 = np.minimum(yi, cy); y1 = np.minimum(yi + 1, cy)
    g00 = grid[y0][:, x0]; g01 = grid[y0][:, x1]; g10 = grid[y1][:, x0]; g11 = grid[y1][:, x1]
    top = g00 * (1 - sx) + g01 * sx
    bot = g10 * (1 - sx) + g11 * sx
    return top * (1 - sy[:, None]) + bot * sy[:, None]


def rgba_u8(rgb: np.ndarray, alpha: np.ndarray) -> np.ndarray:
    out = np.zeros(alpha.shape + (4,), dtype=np.uint8)
    out[..., :3] = np.clip(np.round(rgb), 0, 255).astype(np.uint8)
    out[..., 3] = np.clip(np.round(alpha * 255), 0, 255).astype(np.uint8)
    out[out[..., 3] == 0, :3] = 0                    # clean transparent pixels (stable bytes, no colour bleed)
    return out


def crop_to_alpha(arr: np.ndarray, pad: int = 1) -> tuple[np.ndarray, int, int]:
    ys, xs = np.nonzero(arr[..., 3] > 0)
    y0, y1 = max(0, ys.min() - pad), min(arr.shape[0], ys.max() + 1 + pad)
    x0, x1 = max(0, xs.min() - pad), min(arr.shape[1], xs.max() + 1 + pad)
    return arr[y0:y1, x0:x1], int(x0), int(y0)


def png_bytes(arr: np.ndarray) -> bytes:
    import io
    buf = io.BytesIO()
    Image.fromarray(arr).save(buf, format="PNG", optimize=False, compress_level=9)
    return buf.getvalue()


def write(path: Path, data: bytes) -> str:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data)
    return hashlib.sha256(data).hexdigest()


def shelf_pack(items: list[tuple[str, int, int]], page_w: int, pad: int) -> tuple[dict[str, tuple[int, int]], int]:
    """Simple shelf packer (tallest first, then by name for stable output). Returns positions and page height."""
    order = sorted(items, key=lambda t: (-t[2], -t[1], t[0]))
    pos: dict[str, tuple[int, int]] = {}
    x = pad; y = pad; shelf_h = 0
    for name, w, h in order:
        if x + w + pad > page_w:
            x = pad; y += shelf_h + pad; shelf_h = 0
        pos[name] = (x, y)
        x += w + pad
        shelf_h = max(shelf_h, h)
    height = y + shelf_h + pad
    p2 = 1
    while p2 < height:
        p2 *= 2
    return pos, p2


# =====================================================================================================
# build
# =====================================================================================================

def build() -> int:
    if not SRC.exists():
        print(f"FAIL: missing {SRC}")
        return 1
    src = np.asarray(Image.open(SRC).convert("RGB"), dtype=np.float64)
    if src.shape[:2] != (IMAGE_H, IMAGE_W):
        print(f"FAIL: {SRC.name} is {src.shape[1]}x{src.shape[0]}, expected {IMAGE_W}x{IMAGE_H} (geometry was measured on it)")
        return 1
    L = lum(src)
    by_id = {b["id"]: b for b in BUTTONS}

    # 1. labels: find, mask and erase the baked text of every button
    clean = src.copy()
    labels: dict[str, tuple[np.ndarray, int, int]] = {}
    report_lines: list[str] = []
    for b in BUTTONS:
        box = text_bbox(L, b["cx"], b["cy"])
        before = clean.copy()
        clean = erase_text(clean, box)
        x0, y0, x1, y1 = box
        diff = lum(before[y0:y1 + 1, x0:x1 + 1]) - lum(clean[y0:y1 + 1, x0:x1 + 1])
        norm = max(1.0, float(np.percentile(diff[diff > 0], 97)) if (diff > 0).any() else 1.0)
        a = np.clip(diff / norm, 0.0, 1.0) ** 0.85
        a[a < 0.04] = 0.0
        lab = rgba_u8(np.full(a.shape + (3,), 255.0), a)
        lab, ox, oy = crop_to_alpha(lab, 1)
        labels["lbl_" + b["id"]] = (lab, x0 + ox, y0 + oy)
        report_lines.append(f"label {b['id']}: text box {box}, {lab.shape[1]}x{lab.shape[0]}")

    # 2. master frames (text removed) with anti-aliased outlines, cut from the painted buttons
    frames: dict[str, tuple[np.ndarray, float, float]] = {}       # name -> (rgba, anchor x, anchor y)
    for look, bid in MASTER_FROM.items():
        b = by_id[bid]
        cov = grow(poly_coverage(outline(look), b["cx"], b["cy"], IMAGE_W, IMAGE_H), 1)
        rgba = rgba_u8(clean, cov)
        rgba, ox, oy = crop_to_alpha(rgba, 1)
        frames["btn_" + look] = (rgba, b["cx"] - ox, b["cy"] - oy)
        report_lines.append(f"frame {look} from {bid}: {rgba.shape[1]}x{rgba.shape[0]}")

    # 3. hover glow: blurred, grown hover outline (white; tinted and added in game)
    gpad = 30
    gw, gh = 330 + gpad * 2, 90 + gpad * 2
    gcx, gcy = gw / 2 - 0.5, gh / 2 - 0.5
    gcov = poly_coverage(outline("hover"), gcx, gcy, gw, gh)
    glow = blur(grow(gcov, 3), 10.0)
    glow = glow / max(1e-6, float(glow.max()))
    glow = np.clip(glow * 1.15, 0, 1) ** 1.3
    garr = rgba_u8(np.full(glow.shape + (3,), 255.0), glow)
    garr, gox, goy = crop_to_alpha(garr, 1)
    frames["btn_glow"] = (garr, gcx - gox, gcy - goy)

    # 4. labels as frames, anchored on their button centre
    for name, (lab, lx, ly) in labels.items():
        b = by_id[name[4:]]
        frames[name] = (lab, b["cx"] - lx, b["cy"] - ly)

    # 5. ambient sprites: soft dot, fog strip
    n = 64
    yy, xx = np.mgrid[0:n, 0:n]
    r = np.hypot(xx - (n - 1) / 2, yy - (n - 1) / 2) / (n / 2)
    dot = np.clip(1 - r, 0, 1) ** 2.2
    frames["fx_dot"] = (rgba_u8(np.full(dot.shape + (3,), 255.0), dot), (n - 1) / 2, (n - 1) / 2)
    rng = np.random.Generator(np.random.PCG64(SEED))
    fw, fh = 512, 128
    fog = (tile_noise(rng, fw, fh, 4) * 0.55 + tile_noise(rng, fw, fh, 9) * 0.30 + tile_noise(rng, fw, fh, 21) * 0.15)
    fog = np.clip((fog - 0.30) / 0.45, 0, 1)
    v = np.sin(np.linspace(0, np.pi, fh)) ** 1.6
    fog = fog * v[:, None]
    frames["fx_fog"] = (rgba_u8(np.full(fog.shape + (3,), 255.0), fog), 0.0, 0.0)

    # 6. background: erase every painted button (its own outline, grown) and fill from around
    hole = np.zeros((IMAGE_H, IMAGE_W), dtype=np.float32)
    for b in BUTTONS:
        cov = poly_coverage(outline(b["look"]), b["cx"], b["cy"], IMAGE_W, IMAGE_H)
        hole = np.maximum(hole, grow(cov, 6 if b["look"] == "hover" else 3))
    known = hole < 0.01
    filled = pull_push(src, known)
    soft = blur(hole, 1.5)
    bg = src * (1 - soft[..., None]) + filled * soft[..., None]
    bg = np.where(known[..., None] & (soft[..., None] < 0.01), src, bg)
    bg_u8 = np.clip(np.round(bg), 0, 255).astype(np.uint8)

    # 7. atlas page
    pad = 3
    items = [(k, v[0].shape[1], v[0].shape[0]) for k, v in frames.items()]
    pos, page_h = shelf_pack(items, 1024, pad)
    page = np.zeros((page_h, 1024, 4), dtype=np.uint8)
    man_frames = {}
    for name in sorted(frames):
        arr, ax, ay = frames[name]
        x, y = pos[name]
        page[y:y + arr.shape[0], x:x + arr.shape[1]] = arr
        man_frames[name] = {"x": x, "y": y, "w": int(arr.shape[1]), "h": int(arr.shape[0]),
                            "ax": round(float(ax), 2), "ay": round(float(ay), 2)}

    manifest = {
        "schema": "title_art",
        "version": 1,
        "source": "tools/art/title_src/key_art.webp",
        "image": {"w": IMAGE_W, "h": IMAGE_H},
        "bg": REL + "title_bg.png",
        "atlas": REL + "title_ui.png",
        "atlas_size": {"w": 1024, "h": page_h},
        "focus": FOCUS,
        "frames": man_frames,
        "buttons": [{"id": b["id"], "cx": b["cx"], "cy": b["cy"], "w": HIT_W, "h": HIT_H, "label": "lbl_" + b["id"]}
                    for b in BUTTONS],
        "fx": FX,
    }

    hashes = {
        "title_bg.png": write(OUT / "title_bg.png", png_bytes(bg_u8)),
        "title_ui.png": write(OUT / "title_ui.png", png_bytes(page)),
        "title_manifest.json": write(OUT / "title_manifest.json",
                                     (json.dumps(manifest, indent=1, sort_keys=True) + "\n").encode("utf-8")),
    }

    # previews: every state on the cleaned painting, and the atlas on grey
    previews(bg_u8, frames, manifest)
    Image.fromarray(page).save(OUT_PREVIEW / "title_atlas.png")

    rep = [
        "gen_title report",
        f"python {platform.python_version()}, numpy {np.__version__}, pillow {PIL.__version__}",
        f"source {SRC.name} {IMAGE_W}x{IMAGE_H}, atlas 1024x{page_h}",
        *report_lines,
        *[f"{k} sha256 {v}" for k, v in sorted(hashes.items())],
    ]
    (OUT_PREVIEW / "title_report.txt").write_text("\n".join(rep) + "\n", encoding="utf-8", newline="\n")
    print("\n".join(rep))
    return 0


def _tint(arr: np.ndarray, hex_col: str) -> np.ndarray:
    c = np.array([int(hex_col[i:i + 2], 16) for i in (1, 3, 5)], dtype=np.float64) / 255.0
    out = arr.astype(np.float64)
    out[..., :3] *= c
    return out


def _blit(canvas: np.ndarray, arr: np.ndarray, x: float, y: float, add: bool = False, alpha: float = 1.0) -> None:
    """Draws an RGBA (float or u8) onto a float RGB canvas at the integer-rounded position."""
    x0, y0 = int(round(x)), int(round(y))
    h, w = arr.shape[:2]
    cx0, cy0 = max(0, x0), max(0, y0)
    cx1, cy1 = min(canvas.shape[1], x0 + w), min(canvas.shape[0], y0 + h)
    if cx1 <= cx0 or cy1 <= cy0:
        return
    sub = arr[cy0 - y0:cy1 - y0, cx0 - x0:cx1 - x0].astype(np.float64)
    a = sub[..., 3:4] / 255.0 * alpha
    if add:
        canvas[cy0:cy1, cx0:cx1] += sub[..., :3] * a
    else:
        canvas[cy0:cy1, cx0:cx1] = canvas[cy0:cy1, cx0:cx1] * (1 - a) + sub[..., :3] * a


def compose(bg: np.ndarray, frames: dict, manifest: dict, hover_id: str, disabled: set[str]) -> np.ndarray:
    """What the game draws at scale 1 (no ambient fx): used for the previews."""
    can = bg.astype(np.float64).copy()
    fx = manifest["fx"]
    for b in manifest["buttons"]:
        look = "disabled" if b["id"] in disabled else ("hover" if b["id"] == hover_id else "normal")
        if look == "hover":
            g, gx, gy = frames["btn_glow"]
            _blit(can, _tint(g, fx["hover"]["glow_col"]), b["cx"] - gx, b["cy"] - gy, add=True, alpha=fx["hover"]["glow_alpha"])
        fr, ax, ay = frames["btn_" + look]
        _blit(can, fr, b["cx"] - ax, b["cy"] - ay)
        lab, lx, ly = frames[b["label"]]
        col = fx["label_disabled"] if look == "disabled" else (fx["hover"]["label"] if look == "hover" else fx["label_normal"])
        _blit(can, _tint(lab, "#000000"), b["cx"] - lx + 1, b["cy"] - ly + 2, alpha=0.55)
        _blit(can, _tint(lab, col), b["cx"] - lx, b["cy"] - ly)
    return np.clip(np.round(can), 0, 255).astype(np.uint8)


def previews(bg: np.ndarray, frames: dict, manifest: dict) -> None:
    OUT_PREVIEW.mkdir(parents=True, exist_ok=True)
    Image.fromarray(bg).save(OUT_PREVIEW / "title_preview_bg.png")
    Image.fromarray(compose(bg, frames, manifest, "start", {"continue"})).save(OUT_PREVIEW / "title_preview_start.png")
    Image.fromarray(compose(bg, frames, manifest, "options", set())).save(OUT_PREVIEW / "title_preview_options.png")


if __name__ == "__main__":
    sys.exit(build())
