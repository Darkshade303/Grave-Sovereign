"""Art set `spell_icons` (Step 23): 24x24 spell icons `icons/spell/<id>`: nine starter spells + one dev icon.
Each has a 1 px frame in its school colour, a dark ground and one big silhouette. Deterministic (no randomness).
"""
from __future__ import annotations

import math

import numpy as np

from atlas import Anim, Frame
from canvas import Canvas, ellipse_mask, line, outline, polygon, rect
from palette import Palette

SET = {"name": "spell_icons", "group": "spell_icons", "preload": True, "version": 1, "tint_slots": []}

# id -> school ramp of the frame
SCHOOL_RAMP = {
    "bone_shard": "necro_green", "life_drain": "cloth_red", "curse_of_weakness": "void_purple",
    "bone_spike": "necro_green", "corpse_explosion": "necro_green", "grave_chill": "necro_green",
    "spectral_ward": "ghost_blue", "soul_harvest": "holy_gold", "raise_dead": "holy_gold", "dev": "metal",
}
DEFINITIONS = [{"id": f"icons/spell/{k}", "name": k} for k in sorted(SCHOOL_RAMP)]


def _disc(cv: Canvas, cx, cy, rx, ry, c) -> None:
    cv.px[ellipse_mask(cv.w, cv.h, cx, cy, rx, ry)] = c


def _skull(cv: Canvas, pal: Palette, cx: int, cy: int, eyes: int) -> None:
    b, o = pal.ramp("bone"), pal.idx("outline")
    _disc(cv, cx, cy, 5, 4.5, b[2])
    _disc(cv, cx - 1, cy - 1, 3, 2.5, b[3])
    rect(cv, cx - 3, cy + 3, 6, 3, b[2])
    for x in (cx - 3, cx + 1):
        rect(cv, x, cy, 2, 2, o)
        cv.set(x, cy, eyes)
    cv.set(cx - 1, cy + 2, o)
    for x in (cx - 2, cx, cx + 2):
        cv.set(x, cy + 5, o)


def bone_shard(cv: Canvas, pal: Palette) -> None:
    b, g = pal.ramp("bone"), pal.ramp("necro_green")
    for off, c in ((0, g[2]), (4, g[1]), (-4, g[1])):                 # speed lines
        line(cv, 3 + max(0, off), 20 + min(0, off), 9 + max(0, off), 14 + min(0, off), c)
    polygon(cv, [(8, 12), (20, 3), (13, 17), (9, 16)], b[2])
    polygon(cv, [(8, 12), (20, 3), (10, 14)], b[3])
    line(cv, 13, 15, 18, 6, b[1])


def life_drain(cv: Canvas, pal: Palette) -> None:
    red = pal.ramp("cloth_red")
    _disc(cv, 8.5, 9, 4.5, 4.5, red[2])
    _disc(cv, 15.5, 9, 4.5, 4.5, red[2])
    polygon(cv, [(4, 10.5), (20, 10.5), (12, 20)], red[2])
    _disc(cv, 8, 8, 2, 2, red[3])
    line(cv, 12, 6, 10, 11, pal.idx("outline"))                       # the crack that drains
    line(cv, 10, 11, 14, 13, pal.idx("outline"))
    line(cv, 14, 13, 11, 19, pal.idx("outline"))


def curse_of_weakness(cv: Canvas, pal: Palette) -> None:
    v, w = pal.ramp("void_purple"), pal.idx("linen_3")
    polygon(cv, [(2.5, 12), (12, 5), (21.5, 12), (12, 19)], v[2])
    polygon(cv, [(6, 12), (12, 8), (18, 12), (12, 16)], w)
    _disc(cv, 12, 12, 2.6, 2.6, v[3])
    rect(cv, 11, 10, 2, 5, pal.idx("outline"))
    for x in (7, 12, 17):                                             # drips
        line(cv, x, 18 if x == 12 else 16, x, 21 if x == 12 else 19, v[3])


def bone_spike(cv: Canvas, pal: Palette) -> None:
    b, d = pal.ramp("bone"), pal.ramp("dirt")
    for x, top, half in ((6, 11, 3), (18, 9, 3), (12, 2, 4)):
        polygon(cv, [(x - half, 19), (x + 0.5, top), (x + half + 1, 19)], b[2])
        polygon(cv, [(x - half, 19), (x + 0.5, top), (x, 19)], b[3])
    rect(cv, 2, 19, 20, 3, d[1])
    for x in (3, 8, 15, 20):
        cv.set(x, 19, d[2])


def corpse_explosion(cv: Canvas, pal: Palette) -> None:
    g, v = pal.ramp("necro_green"), pal.ramp("void_purple")
    pts = []
    for i in range(16):
        a = math.radians(i * 22.5)
        r = 10.5 if i % 2 == 0 else 6.0
        pts.append((12 + math.cos(a) * r, 12 + math.sin(a) * r))
    polygon(cv, pts, g[2])
    _disc(cv, 12, 12, 6, 6, g[3])
    _skull(cv, pal, 12, 10, v[3])


def grave_chill(cv: Canvas, pal: Palette) -> None:
    s = pal.ramp("snow_ice")
    for i in range(6):
        a = math.radians(i * 60 + 90)
        ex, ey = int(round(12 + math.cos(a) * 9)), int(round(12 + math.sin(a) * 9))
        line(cv, 12, 12, ex, ey, s[3])
        mx, my = 12 + math.cos(a) * 5.5, 12 + math.sin(a) * 5.5
        for side in (-50, 50):
            b = a + math.radians(side)
            line(cv, int(round(mx)), int(round(my)), int(round(mx + math.cos(b) * 3.5)), int(round(my + math.sin(b) * 3.5)), s[2])
    _disc(cv, 12, 12, 2.5, 2.5, s[3])


def spectral_ward(cv: Canvas, pal: Palette) -> None:
    gb = pal.ramp("ghost_blue")
    polygon(cv, [(4, 4), (20, 4), (20, 12), (12, 21), (4, 12)], gb[1])
    polygon(cv, [(6, 6), (18, 6), (18, 11.5), (12, 18.5), (6, 11.5)], gb[2])
    polygon(cv, [(6, 6), (12, 6), (12, 18.5), (6, 11.5)], gb[3])
    rect(cv, 11, 8, 2, 8, pal.idx("linen_3"))
    rect(cv, 8, 10, 8, 2, pal.idx("linen_3"))


def soul_harvest(cv: Canvas, pal: Palette) -> None:
    b, gb = pal.ramp("bone"), pal.ramp("ghost_blue")
    wood = pal.ramp("wood")
    line(cv, 6, 21, 16, 5, wood[2])
    line(cv, 7, 21, 17, 5, wood[1])
    polygon(cv, [(17, 4), (9, 3), (4, 8), (3, 13), (7, 8.5), (12, 7), (16, 7)], b[3])
    _disc(cv, 17, 16, 3.5, 3.5, gb[2])
    _disc(cv, 16.5, 15.5, 1.8, 1.8, gb[3])
    line(cv, 18, 19, 16, 21, gb[2])


def raise_dead(cv: Canvas, pal: Palette) -> None:
    """A bony hand bursting out of a grave mound."""
    b, d, g = pal.ramp("bone"), pal.ramp("dirt"), pal.ramp("necro_green")
    rect(cv, 10, 14, 5, 6, b[2])
    for x0, y0, x1, y1 in ((9, 13, 4, 7), (11, 12, 9, 3), (13, 12, 15, 3), (15, 14, 19, 8)):
        line(cv, x0, y0, x1, y1, b[3])
        line(cv, x0 + 1, y0, x1 + 1, y1, b[2])
        cv.set((x0 + x1) // 2, (y0 + y1) // 2, b[1])
    _disc(cv, 12, 22, 10, 4, d[1])
    for x in (5, 9, 15, 19):
        cv.set(x, 19, d[2])
    for x, y in ((4, 10), (20, 12), (5, 4), (19, 3)):
        cv.set(x, y, g[3])
        cv.set(x, y + 1, g[2])


def dev(cv: Canvas, pal: Palette) -> None:
    m, w = pal.ramp("metal"), pal.idx("linen_3")
    rect(cv, 8, 5, 8, 3, w)
    rect(cv, 14, 7, 3, 5, w)
    rect(cv, 11, 11, 4, 3, w)
    rect(cv, 11, 13, 3, 3, m[3])
    rect(cv, 11, 18, 3, 3, w)


PAINT = {
    "bone_shard": bone_shard, "life_drain": life_drain, "curse_of_weakness": curse_of_weakness,
    "bone_spike": bone_spike, "corpse_explosion": corpse_explosion, "grave_chill": grave_chill,
    "spectral_ward": spectral_ward, "soul_harvest": soul_harvest, "raise_dead": raise_dead, "dev": dev,
}


def generate(d: dict, rng: np.random.Generator, pal: Palette) -> tuple[list[Frame], list[Anim]]:
    name = d["name"]
    ramp = pal.ramp(SCHOOL_RAMP[name])
    art = Canvas.new(24, 24)
    PAINT[name](art, pal)
    outline(art, pal, pal.idx("outline"))
    cv = Canvas.new(24, 24)
    cv.px[:] = pal.idx("shade_1")
    cv.px[ellipse_mask(24, 24, 12, 12, 10, 10)] = pal.idx("shade_2") if SCHOOL_RAMP[name] == "holy_gold" else ramp[0]
    m = art.mask()
    cv.px[m] = art.px[m]
    for a, b in ((0, 24), (23, 24)):
        cv.px[a, :b] = ramp[2]
        cv.px[:b, a] = ramp[2]
    return [Frame(d["id"], cv, 0, 0)], []


def check_icons_doc(doc: dict) -> list[str]:
    errs = []
    frames = {f["key"]: f for f in doc.get("frames", [])}
    for d in DEFINITIONS:
        f = frames.get(d["id"])
        if f is None or (f["w"], f["h"]) != (24, 24):
            errs.append(f"{d['id']}: missing or not 24x24")
    return errs
