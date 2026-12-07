"""parts.py - shared drawing helpers of the item icons (Step 30). Every part is a boolean mask painted with one ramp
[dark, mid, light, highlight]: lit edges (top / left) get the light tone, shadow edges (bottom / right) the dark one,
so all icons share the same top-left light. The 1 px outline is added once per icon by the set module."""
from __future__ import annotations

import numpy as np

from canvas import Canvas, ellipse_mask, line, polygon_mask
from palette import Palette

N = 24

# material -> ramp name or an explicit [dark, mid, light, highlight] of palette colour names
MATERIALS: dict[str, object] = {
    "wood": "wood", "bone": "bone", "iron": "stone", "steel": ["shade_3", "shade_4", "cool_4", "cool_6"],
    "silver": ["shade_4", "shade_5", "cool_5", "cool_6"], "darksteel": ["shade_1", "shade_2", "shade_3", "void_3"],
    "mythril": ["cool_1", "cool_3", "cool_4", "cool_6"], "ashiron": ["red_0", "shade_3", "red_2", "fire_3"],
    "voidglass": ["void_0", "void_2", "void_3", "cool_6"],
    "copper": ["fire_0", "rust", "fire_2", "fire_3"], "gold": "holy_gold", "coal": "cloth_black", "brass": "cloth_ochre",
    "linen": "cloth_linen", "black": "cloth_black", "purple": "cloth_purple", "red": "cloth_red", "blue": "cloth_blue",
    "green": "cloth_green", "brown": "cloth_brown", "leather": "leather", "tan": ["brown_2", "brown_3", "brown_4", "sand_0"],
    "ichor": "ichor", "necro": "necro_green", "ghost": "ghost_blue", "void": "void_purple", "fire": "fire", "frost": "snow_ice",
    "holy": "holy_gold", "poison": "poison", "metal": "metal", "water": "water", "grey": "stone", "grass": "grass_spring",
}


def ramp(pal: Palette, name: str) -> list[int]:
    spec = MATERIALS.get(name, name)
    if isinstance(spec, str):
        return pal.ramp(spec)
    return [pal.idx(c) for c in spec]


def empty() -> np.ndarray:
    return np.zeros((N, N), dtype=bool)


def poly(*pts) -> np.ndarray:
    return polygon_mask(N, N, [(float(x), float(y)) for x, y in pts])


def box(x: int, y: int, w: int, h: int) -> np.ndarray:
    m = empty()
    m[max(0, y):min(N, y + h), max(0, x):min(N, x + w)] = True
    return m


def disc(cx: float, cy: float, rx: float, ry: float | None = None) -> np.ndarray:
    return ellipse_mask(N, N, cx, cy, rx, rx if ry is None else ry)


def stroke(pts, width: int = 1) -> np.ndarray:
    """Polyline mask. width 2 / 3 thickens to the right (then upwards), staying pixel clean."""
    cv = Canvas.new(N, N)
    offs = [(0, 0), (1, 0), (0, -1)][:width]
    for i in range(len(pts) - 1):
        for dx, dy in offs:
            line(cv, int(pts[i][0]) + dx, int(pts[i][1]) + dy, int(pts[i + 1][0]) + dx, int(pts[i + 1][1]) + dy, 1)
    return cv.mask()


def paint(cv: Canvas, mask: np.ndarray, r: list[int], shine: bool = True) -> None:
    """3-tone shading + highlight of one part."""
    if not mask.any():
        return
    pad = np.pad(mask, 1)
    up, left = pad[:-2, 1:-1], pad[1:-1, :-2]
    down, right = pad[2:, 1:-1], pad[1:-1, 2:]
    lit = mask & (~up | ~left)
    shade = mask & (~down | ~right) & ~lit
    cv.px[mask] = r[1]
    cv.px[shade] = r[0]
    cv.px[lit] = r[2]
    if shine:
        spot = np.argwhere(mask & ~up & ~left)
        if len(spot):
            y, x = spot[0]
            cv.px[y, x] = r[3]


def flat(cv: Canvas, mask: np.ndarray, colour: int) -> None:
    cv.px[mask] = colour


def dots(cv: Canvas, pts, colour: int) -> None:
    for x, y in pts:
        cv.set(int(x), int(y), colour)


def texture(cv: Canvas, mask: np.ndarray, r: list[int], kind: str) -> None:
    """Armour class texture inside a painted part: cloth folds, leather stitches, mail rings, plate bands."""
    ys, xs = np.mgrid[0:N, 0:N]
    pad = np.pad(mask, 1)
    inner = mask & pad[:-2, 1:-1] & pad[2:, 1:-1] & pad[1:-1, :-2] & pad[1:-1, 2:]
    if kind == "cloth":
        cv.px[inner & (xs % 5 == 2) & (ys % 7 != 0)] = r[0]
    elif kind == "leather":
        cv.px[inner & ((xs + ys * 3) % 11 == 0)] = r[3]
        cv.px[inner & (ys % 8 == 4) & (xs % 2 == 0)] = r[0]
    elif kind == "mail":
        cv.px[inner & ((xs + ys) % 2 == 0)] = r[0]
        cv.px[inner & ((xs % 4 == 1) & (ys % 4 == 1))] = r[2]
    elif kind == "plate":
        cv.px[inner & (ys % 5 == 3)] = r[0]
        cv.px[inner & (ys % 5 == 4)] = r[2]
        cv.px[inner & (xs % 6 == 3) & (ys % 5 == 1)] = r[3]
