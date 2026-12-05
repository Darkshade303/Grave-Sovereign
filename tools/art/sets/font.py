"""Art set `font` (Step 17): the UI bitmap font, three sizes, glyph frames + metrics in the manifest's `font` slot.

Frames: `font/<size>/c<code>` (code = decimal Unicode code point, 5 digits), tint canvases (white = full tint, the
text colour comes from the draw colour). The space has no frame (advance only). Contract: docs/schemas/font_manifest.md.

  small  3x5 caps, line 8, tooltips / feed / key labels
  body   5x7 caps (cap height 7), line 10, everything else
  title  body at 2x, line 20, headings

Glyph tables: tools/art/font_glyphs.py (hand-authored, data only). Accents are composed from base + mark.
"""
from __future__ import annotations

from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw

from atlas import Frame
from canvas import Canvas
from palette import Palette
import font_glyphs as G

SAME_LAYOUT = False
SET = {"name": "font", "group": "font", "preload": True, "version": 1, "tint_slots": ["text"]}
WHITE = 4                                   # tint_grey index of #ffffff

# size -> table, canvas rows above the cap top, cell rows, line height, ascent (line top -> baseline), space advance,
# letter spacing, integer scale, cap height, x-height
SIZES = {
    "small": {"table": "SMALL", "above": 2, "rows": 8, "line_h": 8, "ascent": 6, "space": 2, "spacing": 1, "scale": 1,
              "cap_h": 5, "x_h": 4, "baseline_row": 5},
    "body": {"table": "BODY", "above": 2, "rows": 11, "line_h": 10, "ascent": 8, "space": 3, "spacing": 1, "scale": 1,
             "cap_h": 7, "x_h": 5, "baseline_row": 7},
    "title": {"table": "BODY", "above": 2, "rows": 11, "line_h": 20, "ascent": 16, "space": 6, "spacing": 2, "scale": 2,
              "cap_h": 14, "x_h": 10, "baseline_row": 7},
}
SIZE_ORDER = ["small", "body", "title"]


def _parse(top: int, rows: str) -> dict[tuple[int, int], bool]:
    """(top, 'rows') -> {(x, y): True} with y counted from the cap top."""
    out = {}
    lines = rows.split("/")
    w = len(lines[0])
    for r, line in enumerate(lines):
        if len(line) != w:
            raise ValueError(f"glyph rows of unequal width: {rows!r}")
        for x, ch in enumerate(line):
            if ch == "#":
                out[(x, top + r)] = True
            elif ch != ".":
                raise ValueError(f"bad glyph character {ch!r} in {rows!r}")
    return out


def _width(rows: str) -> int:
    return len(rows.split("/")[0])


def glyph_pixels(size: str, ch: str) -> tuple[dict[tuple[int, int], bool], int] | None:
    """Ink pixels (x, y from the cap top, unscaled) and width of one character, composed if accented."""
    table = getattr(G, SIZES[size]["table"])
    if ch in table:
        top, rows = table[ch]
        return _parse(top, rows), _width(rows)
    if ch not in G.COMPOSED:
        return None
    base, mark = G.COMPOSED[ch]
    btop, brows = table[base]
    pix = _parse(btop, brows)
    bw = _width(brows)
    marks = G.MARKS_SMALL if size == "small" else G.MARKS_BODY
    mrows = marks[mark].split("/")
    mh, mw = len(mrows), len(mrows[0])
    ink_top = min(y for (_, y) in pix)
    if mark == "cedilla":
        mtop = SIZES[size]["baseline_row"]                       # first row under the baseline
    elif size == "small":
        mtop = -mh                                                # rows -2..-1 or -1
    elif mark == "ring" and ink_top == 0:
        mtop = 1 - mh                                             # capital ring merges with the letter's top row
    elif ink_top == 0:
        mtop = -mh                                                # capitals: directly on top
    else:
        mtop = ink_top - 1 - mh                                   # lowercase: one gap row
    mx = (bw - mw) // 2
    for r, line in enumerate(mrows):
        for c, chh in enumerate(line):
            if chh == "#":
                pix[(mx + c, mtop + r)] = True
    xs = [x for (x, _) in pix]
    x0 = min(0, min(xs))
    if x0 < 0:                                                    # mark wider than the base: shift right
        pix = {(x - x0, y): True for (x, y) in pix}
    w = max(bw - x0, max(x for (x, _) in pix) + 1)
    return pix, w


def raster(size: str, ch: str) -> tuple[Canvas, int] | None:
    """Tint canvas of one glyph (cell rows high, glyph wide, scaled) + unscaled width."""
    spec = SIZES[size]
    g = glyph_pixels(size, ch)
    if g is None:
        return None
    pix, w = g
    s = spec["scale"]
    cv = Canvas.new(w * s, spec["rows"] * s, tint=True)
    for (x, y) in pix:
        cy = y + spec["above"]
        if not 0 <= cy < spec["rows"]:
            raise ValueError(f"font {size}: glyph U+{ord(ch):04X} row {y} is outside the cell")
        cv.px[cy * s:(cy + 1) * s, x * s:(x + 1) * s] = WHITE
    return cv, w


def chars() -> list[str]:
    out = sorted(set(G.REQUIRED) | set(G.BODY) | set(G.COMPOSED), key=ord)
    return [c for c in out if c != " "]


def frame_key(size: str, code: int) -> str:
    return f"font/{size}/c{code:05d}"


def build_sets(global_seed: int, pal: Palette, seed_fn) -> list[dict]:
    frames: list[Frame] = []
    sizes = {}
    missing = []
    for size in SIZE_ORDER:
        spec = SIZES[size]
        s = spec["scale"]
        oy = (spec["above"] + spec["baseline_row"]) * s
        glyphs = {}
        for ch in chars():
            r = raster(size, ch)
            if r is None:
                if ch in G.REQUIRED:
                    missing.append(f"{size}:U+{ord(ch):04X}")
                continue
            cv, w = r
            frames.append(Frame(frame_key(size, ord(ch)), cv, 0, oy, tint="text"))
            glyphs[str(ord(ch))] = {"w": w * s, "adv": w * s + spec["spacing"]}
        sizes[size] = {"line_h": spec["line_h"], "ascent": spec["ascent"], "cap_h": spec["cap_h"], "x_h": spec["x_h"],
                       "space": spec["space"], "spacing": spec["spacing"], "oy": oy, "cell_h": spec["rows"] * s,
                       "fallback": ord("?"), "glyphs": glyphs}
    if missing:
        raise ValueError("font: required characters missing: " + ", ".join(missing[:20]))
    slot = {"schema": "font", "version": 1, "sizes": sizes, "order": SIZE_ORDER}
    return [{"set": SET, "frames": frames, "anims": [], "extra": {"font": slot}}]


# ------------------------------------------------------------------------------------------- checks

def check_font_doc(doc: dict, pages: list[np.ndarray] | None = None) -> list[str]:
    """Checks the `font` slot against the frames: every required glyph per size, frame width == metric width, frame
    height == cell height, advance >= width, origin == oy, no ink outside the glyph's own rect (page gutter clean)."""
    errs = []
    slot = doc.get("font")
    if not isinstance(slot, dict) or not isinstance(slot.get("sizes"), dict):
        return ["manifest has no `font` slot"]
    frames = {f["key"]: f for f in doc.get("frames", [])}
    for size, spec in sorted(slot["sizes"].items()):
        gl = spec.get("glyphs", {})
        for ch in G.REQUIRED:
            if ch != " " and str(ord(ch)) not in gl:
                errs.append(f"{size}: required glyph U+{ord(ch):04X} has no metrics")
        for code, m in sorted(gl.items(), key=lambda kv: int(kv[0])):
            key = frame_key(size, int(code))
            f = frames.get(key)
            if f is None:
                errs.append(f"{size}: {key} listed in metrics but not a frame")
                continue
            if f["w"] != m["w"]:
                errs.append(f"{size}: {key} frame width {f['w']} != metric width {m['w']}")
            if f["h"] != spec["cell_h"]:
                errs.append(f"{size}: {key} frame height {f['h']} != cell height {spec['cell_h']}")
            if m["adv"] < m["w"]:
                errs.append(f"{size}: {key} advance {m['adv']} < width {m['w']}")
            if f["oy"] != spec["oy"] or f["ox"] != 0:
                errs.append(f"{size}: {key} origin ({f['ox']},{f['oy']}) != (0,{spec['oy']})")
            if pages is not None:
                pg = pages[f["page"]]
                x, y, w, h = f["x"], f["y"], f["w"], f["h"]
                ring = np.zeros(pg.shape[:2], dtype=bool)
                ring[max(0, y - 1):y + h + 1, max(0, x - 1):x + w + 1] = True
                ring[y:y + h, x:x + w] = False
                if (pg[:, :, 3][ring] != 0).any():
                    errs.append(f"{size}: {key} has ink in the 1-px gutter around its rect")
        if spec.get("fallback") is not None and str(spec["fallback"]) not in gl:
            errs.append(f"{size}: fallback glyph {spec['fallback']} missing")
    return errs


# ------------------------------------------------------------------------------------------- previews

SPECIMEN_LINES = [
    ("title", "Grave Sovereign"),
    ("body", "Crème brûlée, señor, Zoë, über, Ångström"),
    ("body", "The quick brown fox jumps over the lazy dog."),
    ("body", "THE QUICK BROWN FOX JUMPS OVER THE LAZY DOG"),
    ("body", "0123456789  +5 XP ×3  100/250  « Ça va? » — ¿Qué? ¡Sí!"),
    ("body", "àáâäãåæçèéêëìíîïñòóôöõøùúûüýÿß œ"),
    ("body", "ÀÁÂÄÃÅÆÇÈÉÊËÌÍÎÏÑÒÓÔÖÕØÙÚÛÜÝŸ Œ"),
    ("small", "Crème brûlée, señor, Zoë, über, Ångström"),
    ("small", "The quick brown fox jumps over the lazy dog. 0123456789"),
    ("small", "àáâäãåæçèéêëìíîïñòóôöõøùúûüýÿß œ ÀÁÂÄÃÅÆÇÈÉÊËÌÍÎÏÑÒÓÔÖÕØÙÚÛÜÝŸŒ"),
]


def render_text(size: str, text: str, cache: dict) -> np.ndarray:
    """RGBA strip of one line rendered with the glyph canvases (same metrics as the game)."""
    spec = SIZES[size]
    s = spec["scale"]
    pen = 0
    parts = []
    for ch in text:
        if ch == " ":
            pen += spec["space"]
            continue
        k = (size, ch)
        if k not in cache:
            cache[k] = raster(size, ch) or raster(size, "?")
        cv, w = cache[k]
        parts.append((pen, cv))
        pen += w * s + spec["spacing"]
    h = spec["rows"] * s
    out = np.zeros((h, max(1, pen), 4), dtype=np.uint8)
    for x, cv in parts:
        m = cv.mask()
        sub = out[:, x:x + cv.w]
        sub[m[:, :sub.shape[1]]] = (230, 223, 203, 255)
    return out


def previews(built: list, pal: Palette, out_dir) -> None:
    out = Path(out_dir)
    out.mkdir(parents=True, exist_ok=True)
    cache: dict = {}
    rows = []
    for size, text in SPECIMEN_LINES:
        rows.append(render_text(size, text, cache))
    # every glyph of every size, 32 per row
    allc = chars()
    for size in SIZE_ORDER:
        for i in range(0, len(allc), 32):
            rows.append(render_text(size, " ".join(allc[i:i + 32]), cache))
    W = max(r.shape[1] for r in rows) + 8
    H = sum(r.shape[0] + 3 for r in rows) + 8
    sheet = np.zeros((H, W, 4), dtype=np.uint8)
    sheet[:, :] = (30, 26, 37, 255)
    y = 4
    for r in rows:
        a = r[:, :, 3] > 0
        sheet[y:y + r.shape[0], 4:4 + r.shape[1]][a] = r[a]
        y += r.shape[0] + 3
    img = Image.fromarray(sheet)
    img.save(out / "font_specimen_1x.png")
    big = img.resize((W * 4, H * 4), Image.Resampling.NEAREST)
    d = ImageDraw.Draw(big)
    d.text((W * 4 - 220, 6), "font specimen 4x", fill=(220, 183, 68, 255))
    big.save(out / "font_specimen_4x.png")
