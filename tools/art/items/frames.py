"""frames.py - the six rarity frames (28x28, the Step 17 slot size) and the shimmer overlay (Step 30).
Ornament escalates with rarity; the middle stays transparent for the 24x24 icon."""
from __future__ import annotations

from canvas import Canvas
from palette import Palette

SIZE = 28
RARITIES = {"common": "bone", "uncommon": "necro_green", "rare": "ghost_blue", "epic": "void_purple",
            "legendary": "holy_gold", "relic": "fire"}
SHINE = ("legendary", "relic")


def _ring(cv: Canvas, inset: int, c: int) -> None:
    n = SIZE - 1 - inset
    for i in range(inset, n + 1):
        for x, y in ((i, inset), (i, n), (inset, i), (n, i)):
            cv.set(x, y, c)


def _sym(cv: Canvas, pts, c: int) -> None:
    """Points given for the top-left half of the top edge, repeated on all four sides."""
    n = SIZE - 1
    for x, y in pts:
        for px, py in ((x, y), (n - x, y), (x, n - y), (n - x, n - y), (y, x), (y, n - x), (n - y, x), (n - y, n - x)):
            cv.set(px, py, c)


def frame(cv: Canvas, pal: Palette, rarity: str) -> None:
    r = pal.ramp(RARITIES[rarity])
    o = pal.idx("outline")
    if rarity == "common":
        _ring(cv, 1, r[0])
        _sym(cv, [(1, 1)], o)
        return
    _ring(cv, 0, o)
    _ring(cv, 1, r[1] if rarity == "uncommon" else r[2])
    if rarity == "uncommon":                   # small corner studs
        _sym(cv, [(1, 1), (2, 1), (2, 2)], r[3])
    elif rarity == "rare":                     # corner brackets
        _sym(cv, [(1, 1), (2, 1), (3, 1), (4, 1), (5, 1), (6, 1)], r[3])
        _sym(cv, [(2, 2), (3, 2), (4, 2)], r[1])
    elif rarity == "epic":                     # inner ring, corner spikes, side studs
        _ring(cv, 2, r[0])
        _sym(cv, [(0, 0), (1, 0), (2, 0), (1, 1), (2, 2), (3, 3), (4, 4)], r[3])
        _sym(cv, [(12, 0), (13, 0), (13, 2), (12, 1)], r[3])
    elif rarity == "legendary":                # double border, corner diamonds, crests
        _ring(cv, 3, r[1])
        _sym(cv, [(3, 0), (2, 1), (3, 1), (4, 1), (2, 2), (3, 2), (4, 2), (5, 2), (3, 3), (4, 3), (4, 4)], r[3])
        _sym(cv, [(11, 0), (12, 0), (13, 0), (12, 2), (13, 2), (13, 3), (10, 1)], r[3])
    else:                                      # relic: flames licking inwards from the whole border
        for x, h in ((5, 2), (8, 4), (11, 2), (13, 4)):
            for d in range(h):
                _sym(cv, [(x, 2 + d)], r[3] if d == h - 1 else r[2] if d else r[1])
            _sym(cv, [(x + 1, 2), (x - 1, 2)], r[1])
        _sym(cv, [(0, 0), (1, 0), (1, 1), (2, 2), (3, 3), (4, 4), (3, 2), (4, 3)], r[3])


def shine(cv: Canvas, pal: Palette, rarity: str, phase: int) -> None:
    r = pal.ramp(RARITIES[rarity])
    white = pal.idx("cool_6")
    spots = ([(6, 1), (26, 9), (19, 26), (1, 18)], [(20, 1), (26, 19), (7, 26), (1, 8)])[phase]
    for x, y in spots:
        cv.set(x, y, white)
        for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
            cv.set(x + dx, y + dy, r[3])
