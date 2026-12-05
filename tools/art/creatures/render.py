"""render.py — part list -> indexed Canvas (Step 20), plus the undead, corpse and bone-pile passes.

Uses the Step 14 raster library (no-AA supersampled shapes, ramp shading, selective outline). Colours are palette
ramps only; variants are ramp swaps.
"""
from __future__ import annotations

import numpy as np

from canvas import TRANSPARENT, Canvas
from palette import Palette
from rig import raster as R

DEFAULT_RAMPS = {"beak": "bone", "comb": "cloth_red", "belly": "cloth_linen", "dark": "cloth_black", "skin": "skin_tan",
                 "mark": "cloth_red", "leg": "stone", "wing": "cloth_black", "eye": "cloth_black"}
UNDEAD_RAMP = {"body": "frost", "belly": "frost", "wing": "frost", "leg": "stone", "dark": "cloth_black",
               "skin": "bone", "mark": "necro_green", "beak": "bone", "comb": "frost"}
FROST = (1, 47, 4, 5)                # shade_1, frost_moss, shade_4, shade_5: the cold desaturated undead ramp


def ramp_of(pal: Palette, ramps: dict, role: str) -> list[int]:
    name = ramps.get(role, DEFAULT_RAMPS.get(role, "cloth_black"))
    return list(FROST) if name == "frost" else list(pal.ramp(name))


def _boxed(g: R.Grid, x0: float, x1: float, y0: float, y1: float, fn) -> np.ndarray:
    """Rasterises one shape on the sub-grid that covers its bounding box only (same samples, same pixels)."""
    full = np.zeros((g.h, g.w), dtype=bool)
    a, b = max(0, int(x0 + g.ox) - 1), min(g.w, int(x1 + g.ox) + 3)
    c, d = max(0, int(y0 + g.oy) - 1), min(g.h, int(y1 + g.oy) + 3)
    if a >= b or c >= d:
        return full
    sub = R.Grid.__new__(R.Grid)
    sub.w, sub.h, sub.ox, sub.oy = b - a, d - c, g.ox - a, g.oy - c
    sub.sx, sub.sy = g.sx[c * R.SS:d * R.SS, a * R.SS:b * R.SS], g.sy[c * R.SS:d * R.SS, a * R.SS:b * R.SS]
    full[c:d, a:b] = fn(sub)
    return full


def _mask(g: R.Grid, kind: str, geo) -> np.ndarray:
    if kind == "ell":
        cx, cy, rx, ry = geo
        r = max(rx, ry, 0.25)
        return _boxed(g, cx - r, cx + r, cy - r, cy + r, lambda s: R.ellipse(s, *geo))
    if kind == "cap":
        ax, ay, bx, by, ra, rb = geo
        r = max(ra, rb)
        return _boxed(g, min(ax, bx) - r, max(ax, bx) + r, min(ay, by) - r, max(ay, by) + r, lambda s: R.capsule(s, *geo))
    if kind == "poly":
        xs, ys = [p[0] for p in geo], [p[1] for p in geo]
        return _boxed(g, min(xs), max(xs), min(ys), max(ys), lambda s: R.poly(s, geo))
    if kind == "line":
        return R.line(g, *geo)
    m = np.zeros((g.h, g.w), dtype=bool)
    x, y = g.to_px(*geo)
    if 0 <= x < g.w and 0 <= y < g.h:
        m[y, x] = True
    return m


def render(g: R.Grid, parts: list, ramps: dict, pal: Palette) -> tuple[Canvas, np.ndarray, list]:
    """Returns (canvas, interior mask, eye pixel list)."""
    cv = Canvas.new(g.w, g.h)
    dark = np.zeros((g.h, g.w), dtype=np.uint8)
    mask = np.zeros((g.h, g.w), dtype=bool)
    details = []
    eyes: list[tuple[int, int]] = []
    for n, (kind, role, geo, fl) in enumerate(parts):
        if fl.get("d"):
            details.append((kind, role, geo, fl))
            continue
        if fl.get("group"):
            continue
        m = _mask(g, kind, geo)
        if n + 1 < len(parts) and parts[n + 1][3].get("group"):
            m = m | _mask(g, parts[n + 1][0], parts[n + 1][2])
        if kind not in ("line", "px"):
            m = R.cleanup(m)
        if not m.any():
            continue
        ramp = ramp_of(pal, ramps, role)
        if kind in ("line", "px"):
            idx = np.full(m.shape, ramp[fl.get("t", 1)], dtype=np.uint8)
        else:
            idx = np.array(ramp, dtype=np.uint8)[np.clip(R.shade(m, "pillow", "m", 0.0), 0, 3)]
        if fl.get("edge"):
            cast = (R._shift(m, -1, 0) | R._shift(m, 0, -1)) & mask & ~m
            cv.px[cast] = dark[cast]
        cv.px[m] = idx[m]
        dark[m] = ramp[0]
        mask |= m
    for kind, role, geo, fl in details:
        m = _mask(g, kind, geo)
        if not fl.get("eye"):
            m &= mask
        ramp = ramp_of(pal, ramps, role)
        cv.px[m] = ramp[fl.get("t", 1)]
        mask |= m
        if fl.get("eye"):
            eyes += [(int(x), int(y)) for y, x in np.argwhere(m)]
    stray = R.orphans(mask)
    cv.px[stray] = TRANSPARENT
    mask &= ~stray
    lit, shadow = R.outline_pixels(mask)
    nb_dark = np.where(R._shift(mask, 1, 0), R._shift(dark, 1, 0), R._shift(dark, 0, 1))
    cv.px[lit] = nb_dark[lit]
    cv.px[shadow] = 0
    return cv, mask, eyes


def parts_for_undead(parts: list, seed_notch: int) -> list:
    """Exposed bone on flagged parts, torn notches decided once per part index (never flickers between frames)."""
    out = []
    ribs = []
    for i, (kind, role, geo, fl) in enumerate(parts):
        if fl.get("rib"):
            ribs.append(("line", "beak", (geo[0], geo[1] - 1, geo[0], geo[1] + 2), {"d": True, "t": 2}))
            continue
        if fl.get("bone"):
            role = "skin"
        out.append((kind, role, geo, fl))
    return out + ribs


def tear(cv: Canvas, mask: np.ndarray, anchor: tuple[int, int], offsets: list[tuple[int, int]]) -> None:
    """Removes notches at fixed offsets from the body anchor, only on the silhouette edge, then re-outlines them."""
    inner = mask & (R.neighbours(mask, R.N4) == 4)
    edge = mask & ~inner
    ys, xs = np.nonzero(edge)
    if len(xs) == 0:
        return
    for dx, dy in offsets:
        tx, ty = anchor[0] + dx, anchor[1] + dy
        i = int(np.argmin((xs - tx) ** 2 * 1000 + (ys - ty) ** 2 * 1000 + np.arange(len(xs))))
        x, y = int(xs[i]), int(ys[i])
        cv.px[y, x] = 0
        mask[y, x] = False


def glow_eyes(cv: Canvas, eyes: list, pal: Palette, ramp: str, bright: bool) -> None:
    r = pal.ramp(ramp)
    for x, y in eyes:
        cv.px[y, x] = r[3 if bright else 2]
        if x + 1 < cv.w and cv.px[y, x + 1] != TRANSPARENT:
            cv.px[y, x + 1] = r[2 if bright else 1]


def rise_frame(cv: Canvas, ground_row: int, depth: int, pal: Palette) -> Canvas:
    """The body sunk `depth` px into the ground, clipped at the feet row, with a dirt mound."""
    out = Canvas.new(cv.w, cv.h)
    if depth < cv.h:
        out.px[depth:ground_row + 1] = cv.px[0:max(0, ground_row + 1 - depth)] if depth else cv.px[0:ground_row + 1]
    if depth > 0:
        d = pal.ramp("dirt")
        half = max(3, cv.w // 3)
        c = cv.w // 2
        out.px[ground_row, c - half:c + half] = d[1]
        out.px[ground_row - 1, c - half + 2:c + half - 2] = d[2]
        out.px[ground_row - 1, c - half + 1] = 0
        out.px[ground_row - 1, c + half - 2] = 0
    return out


def rot_frame(cv: Canvas, pal: Palette, rng: np.random.Generator) -> Canvas:
    """Rotting corpse: every ramp colour one step darker (via luminance) and a stain dither."""
    rgb = pal.rgb.astype(np.int32)
    lum = rgb @ np.array([3, 6, 1])
    darker = np.arange(len(rgb), dtype=np.uint8)
    for ramp_name in sorted(pal_ramps(pal)):
        r = pal.ramp(ramp_name)
        for i in range(1, 4):
            if lum[r[i - 1]] < lum[darker[r[i]]]:
                darker[r[i]] = r[i - 1]
    out = cv.copy()
    m = out.mask()
    out.px[m] = darker[out.px[m]]
    stain = m & (rng.random(m.shape) < 0.22) & (R.neighbours(m, R.N4) == 4)
    ys, xs = np.mgrid[0:cv.h, 0:cv.w]
    stain &= (xs + ys) % 2 == 0
    out.px[stain] = pal.ramp("grass_autumn")[0]
    return out


def pal_ramps(pal: Palette) -> list[str]:
    return sorted(pal.ramps)


BONES = {
    "tiny": {"skull": (-3, -3, 1.8), "lines": [(0, -2, 4, -1), (1, -4, 3, -2)]},
    "small": {"skull": (-4, -3, 2.2), "lines": [(-1, -2, 6, -1), (0, -4, 5, -2), (2, -5, 2, -1), (4, -4, 4, -1)]},
    "medium": {"skull": (-7, -4, 3.0), "lines": [(-3, -2, 9, -2), (-1, -6, -1, -1), (2, -7, 2, -1), (5, -6, 5, -1), (-4, -1, 8, -4)]},
    "large": {"skull": (-10, -5, 4.0), "lines": [(-5, -3, 13, -2), (-3, -9, -3, -1), (1, -10, 1, -1), (5, -9, 5, -1), (9, -7, 9, -1),
                                                (-6, -1, 10, -5), (3, -2, 14, -6)]},
}


def bone_pile(g: R.Grid, size: str, pal: Palette) -> Canvas:
    b = BONES[size]
    sx, sy, r = b["skull"]
    parts = [("line", "beak", ln, {"t": 2}) for ln in b["lines"]]
    parts.append(("ell", "beak", (sx, sy, r, r * 0.9), {}))
    parts.append(("px", "dark", (sx - r * 0.4, sy - 0.2), {"d": True, "t": 0}))
    parts.append(("px", "dark", (sx + r * 0.4, sy - 0.2), {"d": True, "t": 0}))
    return render(g, parts, {"beak": "bone", "dark": "cloth_black"}, pal)[0]
