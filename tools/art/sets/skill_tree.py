"""Art set `skill_tree` (Step 26): the skill tree screen art, fully deterministic (no randomness).

- `ui/tree_frame/<state>`   32x32 node frames: locked, available, learned, maxed, excluded, planned. The states differ by SHAPE
                         (octagon, rounded square, chamfered double, spiked gold, dashed hexagon, dashed square) and by the
                         overlay icon, never by colour alone.
- `ui/tree_over/<kind>`     10x10 overlay icons: lock, plus, check, star, cross, gear (check and cross also mark tooltip rows).
- `ui/tree_pip/<state>`     5x5 rank pips (empty, full).
- `ui/tree_emblem/<branch>` 16x16 branch emblems (tab / header).
- `icons/tree/<branch>/<glyph>` 24x24 glyph-template icons, 25 glyphs x 7 branches (ground and ring tinted per branch).
"""
from __future__ import annotations

import math

import numpy as np

from atlas import Anim, Frame
from canvas import Canvas, ellipse_mask, line, outline, polygon, rect
from palette import Palette

SET = {"name": "skill_tree", "group": "skill_tree", "preload": True, "version": 1, "tint_slots": []}

# branch (spell school id, Step 22) -> palette ramp of its tint
BRANCH_RAMP = {"reanimation": "holy_gold", "death_magic": "necro_green", "blood_life": "cloth_red", "curses_hexes": "void_purple",
               "spirit_shadow": "ghost_blue", "survival_craft": "wood", "dominion": "metal"}
STATES = ["locked", "available", "learned", "maxed", "excluded", "planned"]
OVERLAYS = ["lock", "plus", "check", "star", "cross", "gear"]
GLYPHS = ["crown", "skull", "chain", "bone", "heart", "fang", "star", "gem", "link", "clock", "drop", "scythe", "flask", "scroll",
          "hand", "anvil", "tomb", "mask", "vessel", "door", "wing", "shield", "eye", "bolt", "moon"]

DEFINITIONS = (
    [{"id": f"ui/tree_frame/{s}", "kind": "frame", "state": s} for s in STATES]
    + [{"id": f"ui/tree_over/{o}", "kind": "over", "over": o} for o in OVERLAYS]
    + [{"id": f"ui/tree_pip/{p}", "kind": "pip", "pip": p} for p in ("empty", "full")]
    + [{"id": f"ui/tree_emblem/{b}", "kind": "emblem", "branch": b} for b in sorted(BRANCH_RAMP)]
    + [{"id": f"icons/tree_{b}/{g}", "kind": "glyph", "branch": b, "glyph": g} for b in sorted(BRANCH_RAMP) for g in GLYPHS]
)


# ------------------------------------------------------------------------------------------- helpers

def _disc(cv: Canvas, cx: float, cy: float, rx: float, ry: float, c: int) -> None:
    cv.px[ellipse_mask(cv.w, cv.h, cx, cy, rx, ry)] = c


def _ring(cv: Canvas, cx: float, cy: float, rx: float, ry: float, thick: float, c: int) -> None:
    m = ellipse_mask(cv.w, cv.h, cx, cy, rx, ry) & ~ellipse_mask(cv.w, cv.h, cx, cy, rx - thick, ry - thick)
    cv.px[m] = c


def _border(mask: np.ndarray, width: int) -> np.ndarray:
    """Pixels of the mask within `width` of its edge (4-neighbour erosion, no SciPy)."""
    inner = mask.copy()
    for _ in range(width):
        e = inner.copy()
        e[1:, :] &= inner[:-1, :]
        e[:-1, :] &= inner[1:, :]
        e[:, 1:] &= inner[:, :-1]
        e[:, :-1] &= inner[:, 1:]
        e[0, :] = False
        e[-1, :] = False
        e[:, 0] = False
        e[:, -1] = False
        inner = e
    return mask & ~inner


def _poly_mask(w: int, h: int, pts: list[tuple[float, float]]) -> np.ndarray:
    cv = Canvas.new(w, h)
    polygon(cv, pts, 1)
    return cv.px == 1


# ------------------------------------------------------------------------------------------- node frames

def _frame_shape(state: str) -> np.ndarray:
    s = 32
    if state == "locked":                       # octagon, big cut corners
        c = 7
        return _poly_mask(s, s, [(c, 0), (s - c, 0), (s, c), (s, s - c), (s - c, s), (c, s), (0, s - c), (0, c)])
    if state == "available":                    # rounded square
        m = np.ones((s, s), dtype=bool)
        for (x, y) in ((0, 0), (s - 1, 0), (0, s - 1), (s - 1, s - 1)):
            for dx in range(3):
                for dy in range(3):
                    if dx + dy < 2:
                        m[y + (dy if y == 0 else -dy), x + (dx if x == 0 else -dx)] = False
        return m
    if state == "learned":                      # chamfered square
        c = 4
        return _poly_mask(s, s, [(c, 0), (s - c, 0), (s, c), (s, s - c), (s - c, s), (c, s), (0, s - c), (0, c)])
    if state == "maxed":                        # square with a spike on every side and corner cuts
        c = 5
        return _poly_mask(s, s, [(c, 2), (13, 2), (16, 0), (19, 2), (s - c, 2), (s - 2, c), (s - 2, 13), (s, 16), (s - 2, 19), (s - 2, s - c),
                                 (s - c, s - 2), (19, s - 2), (16, s), (13, s - 2), (c, s - 2), (2, s - c), (2, 19), (0, 16), (2, 13), (2, c)])
    if state == "excluded":                     # hexagon (pointy left / right)
        return _poly_mask(s, s, [(8, 0), (s - 8, 0), (s, 16), (s - 8, s), (8, s), (0, 16)])
    return np.ones((s, s), dtype=bool)          # planned: plain square


def node_frame(state: str, pal: Palette) -> Canvas:
    cv = Canvas.new(32, 32)
    m = _frame_shape(state)
    fill = {"locked": "shade_1", "available": "shade_2", "learned": "necro_0", "maxed": "gold_0", "excluded": "red_0", "planned": "shade_1"}[state]
    edge = {"locked": "shade_3", "available": "linen_3", "learned": "necro_2", "maxed": "gold_3", "excluded": "red_3", "planned": "cool_3"}[state]
    inner = {"locked": "shade_2", "available": "linen_1", "learned": "necro_3", "maxed": "gold_2", "excluded": "red_1", "planned": "shade_2"}[state]
    cv.px[m] = pal.idx(fill)
    b = _border(m, 1)
    b2 = _border(m, 3) & ~b
    width2 = state in ("available", "learned", "maxed")
    cv.px[b] = pal.idx(edge)
    if width2:
        cv.px[_border(m, 2) & ~b] = pal.idx(edge)
    if state in ("learned", "maxed"):                         # second inner line = "completed" double border
        cv.px[b2 & _border(m, 3)] = pal.idx(inner)
    if state in ("excluded", "planned"):                      # dashed border
        yy, xx = np.indices(m.shape)
        dash = ((xx + yy) // 3) % 2 == 0
        cv.px[b & ~dash] = pal.idx("shade_2")
    if state == "available":                                  # soft inner glow ring
        cv.px[b2 & ~_border(m, 2)] = pal.idx(inner)
    outline(cv, pal, pal.idx("outline"))
    return cv


# ------------------------------------------------------------------------------------------- overlays 10x10

def over_icon(kind: str, pal: Palette) -> Canvas:
    cv = Canvas.new(10, 10)
    o = pal.idx("outline")
    if kind == "lock":
        g = pal.ramp("metal")
        rect(cv, 2, 4, 6, 5, g[2])
        rect(cv, 2, 4, 6, 1, g[3])
        for x, y0, y1 in ((3, 1, 4), (6, 1, 4)):
            line(cv, x, y0, x, y1, g[3])
        line(cv, 3, 1, 6, 1, g[3])
        cv.set(4, 6, o); cv.set(5, 6, o); cv.set(4, 7, o); cv.set(5, 7, o)
    elif kind == "plus":
        c = pal.idx("linen_3")
        rect(cv, 4, 1, 2, 8, c)
        rect(cv, 1, 4, 8, 2, c)
    elif kind == "check":
        c = pal.idx("necro_2")
        for (x0, y0, x1, y1) in ((1, 5, 3, 7), (3, 7, 8, 2)):
            line(cv, x0, y0, x1, y1, c)
            line(cv, x0, y0 + 1, x1, y1 + 1, c)
    elif kind == "star":
        g = pal.ramp("holy_gold")
        polygon(cv, [(5 + 4.6 * math.cos(math.radians(-90 + 36 * i)) * (1 if i % 2 == 0 else 0.45),
                      5 + 4.6 * math.sin(math.radians(-90 + 36 * i)) * (1 if i % 2 == 0 else 0.45)) for i in range(10)], g[3])
    elif kind == "cross":
        c = pal.idx("red_2")
        for (x0, y0, x1, y1) in ((1, 1, 8, 8), (1, 8, 8, 1)):
            line(cv, x0, y0, x1, y1, c)
            line(cv, x0 + 1, y0, x1 + 1, y1, c)
    elif kind == "gear":
        g = pal.ramp("metal")
        _disc(cv, 4.5, 4.5, 3, 3, g[2])
        for (x, y) in ((4, 0), (4, 8), (0, 4), (8, 4)):
            rect(cv, x, y, 2, 2, g[2])
        cv.set(4, 4, o); cv.set(5, 4, o); cv.set(4, 5, o); cv.set(5, 5, o)
    outline(cv, pal, o)
    return cv


# ------------------------------------------------------------------------------------------- pips 5x5

def pip(kind: str, pal: Palette) -> Canvas:
    cv = Canvas.new(5, 5)
    o = pal.idx("outline")
    m = ellipse_mask(5, 5, 2, 2, 2.0, 2.0)
    if kind == "full":
        g = pal.ramp("holy_gold")
        cv.px[m] = g[2]
        cv.set(1, 1, g[3])
        cv.set(2, 1, g[3])
        cv.set(3, 3, g[1])
    else:
        cv.px[m] = pal.idx("shade_2")
        cv.set(2, 2, pal.idx("shade_1"))
    outline(cv, pal, o)
    return cv


# ------------------------------------------------------------------------------------------- emblems 16x16

def emblem(branch: str, pal: Palette) -> Canvas:
    cv = Canvas.new(16, 16)
    r = pal.ramp(BRANCH_RAMP[branch])
    if branch == "reanimation":                                   # an ankh: the loop of life over a cross
        _ring(cv, 8, 5, 3.6, 3.6, 1.6, r[3])
        rect(cv, 7, 8, 2, 7, r[2])
        rect(cv, 3, 9, 10, 2, r[2])
    elif branch == "death_magic":                                 # skull
        _disc(cv, 8, 6.5, 5, 4.5, r[2])
        rect(cv, 5, 9, 6, 4, r[2])
        rect(cv, 5, 6, 2, 2, pal.idx("outline")); rect(cv, 9, 6, 2, 2, pal.idx("outline"))
        cv.set(7, 9, pal.idx("outline")); cv.set(9, 9, pal.idx("outline"))
        rect(cv, 6, 4, 3, 1, r[3])
    elif branch == "blood_life":                                  # drop
        polygon(cv, [(8, 1), (12.5, 8), (3.5, 8)], r[2])
        _disc(cv, 8, 10, 4.5, 4.5, r[2])
        cv.set(6, 10, r[3]); cv.set(6, 9, r[3])
    elif branch == "curses_hexes":                                # eye
        polygon(cv, [(1, 8), (5, 4), (11, 4), (15, 8), (11, 12), (5, 12)], r[2])
        _disc(cv, 8, 8, 2.8, 2.8, r[3])
        cv.set(8, 8, pal.idx("outline")); cv.set(9, 8, pal.idx("outline"))
    elif branch == "spirit_shadow":                               # crescent
        _disc(cv, 8, 8, 6, 6, r[2])
        _disc(cv, 11, 6.5, 5, 5, 255)
        cv.set(4, 6, r[3]); cv.set(4, 7, r[3])
    elif branch == "survival_craft":                              # leaf
        polygon(cv, [(2, 13), (3, 6), (9, 2), (14, 3), (13, 9), (8, 13)], r[2])
        line(cv, 3, 13, 12, 4, r[3])
    else:                                                         # dominion: crown
        polygon(cv, [(2, 12), (14, 12), (14, 7), (11, 9), (8, 4), (5, 9), (2, 7)], r[2])
        rect(cv, 2, 12, 12, 2, r[1])
        cv.set(8, 9, r[3])
    outline(cv, pal, pal.idx("outline"))
    return cv


# ------------------------------------------------------------------------------------------- glyphs 24x24

def _star_pts(cx: float, cy: float, r1: float, r2: float, n: int = 5) -> list[tuple[float, float]]:
    pts = []
    for i in range(n * 2):
        a = math.radians(-90 + 180 * i / n)
        r = r1 if i % 2 == 0 else r2
        pts.append((cx + r * math.cos(a), cy + r * math.sin(a)))
    return pts


def glyph_art(g: str, r: list[int], pal: Palette) -> Canvas:
    """The 24x24 glyph in the branch ramp r = [dark, mid, light, highlight]; ground and outline are added by the caller."""
    cv = Canvas.new(24, 24)
    o = pal.idx("outline")
    if g == "crown":
        polygon(cv, [(5, 17), (19, 17), (19, 9), (15.5, 12.5), (12, 6), (8.5, 12.5), (5, 9)], r[2])
        rect(cv, 5, 17, 14, 3, r[1])
        for x in (5, 12, 19):
            cv.set(x if x < 19 else 18, 7 if x == 12 else 8, r[3])
        cv.set(12, 14, r[3])
    elif g == "skull":
        _disc(cv, 12, 10, 6, 5.5, r[2])
        rect(cv, 8, 13, 8, 6, r[2])
        rect(cv, 8, 9, 3, 3, o); rect(cv, 13, 9, 3, 3, o)
        rect(cv, 11, 13, 2, 2, o)
        for x in (9, 11, 13, 15):
            line(cv, x, 17, x, 18, o)
        rect(cv, 8, 6, 4, 2, r[3])
    elif g == "chain":
        _ring(cv, 8.5, 12, 6, 4, 2, r[2])
        _ring(cv, 15.5, 12, 6, 4, 2, r[3])
    elif g == "bone":
        rect(cv, 7, 11, 10, 2, r[2])
        for (x, y) in ((6, 10), (6, 13), (17, 10), (17, 13)):
            _disc(cv, x + 0.5, y + 0.5, 1.8, 1.8, r[3])
        rect(cv, 8, 11, 8, 1, r[3])
    elif g == "heart":
        _disc(cv, 8.5, 9.5, 4, 4, r[2]); _disc(cv, 15.5, 9.5, 4, 4, r[2])
        polygon(cv, [(4.5, 11), (19.5, 11), (12, 20)], r[2])
        cv.set(7, 8, r[3]); cv.set(8, 7, r[3]); cv.set(7, 7, r[3])
    elif g == "fang":
        rect(cv, 5, 3, 14, 3, r[1])                                   # gum line
        polygon(cv, [(7, 5), (17, 5), (16, 10), (14, 15), (11, 21), (10, 15), (8, 10)], r[3])
        polygon(cv, [(7, 5), (11, 5), (10, 15), (8, 10)], r[2])
        cv.set(9, 7, r[3]); cv.set(9, 8, r[3])
    elif g == "star":
        polygon(cv, _star_pts(12, 12.5, 9, 4), r[2])
        polygon(cv, _star_pts(12, 12.5, 5, 2.2), r[3])
    elif g == "gem":
        polygon(cv, [(12, 4), (19, 10), (12, 20), (5, 10)], r[2])
        polygon(cv, [(12, 4), (19, 10), (5, 10)], r[3])
        line(cv, 12, 10, 12, 19, r[1])
    elif g == "link":                                              # two links of a chain on the diagonal
        _ring(cv, 9, 9, 4, 6, 2, r[3])
        _ring(cv, 15, 15, 6, 4, 2, r[2])
    elif g == "clock":
        _ring(cv, 12, 12, 8, 8, 2, r[2])
        line(cv, 12, 12, 12, 7, r[3]); line(cv, 12, 12, 16, 13, r[3])
        _disc(cv, 12, 12, 1.2, 1.2, r[3])
    elif g == "drop":
        polygon(cv, [(12, 4), (17.5, 13), (6.5, 13)], r[2])
        _disc(cv, 12, 14.5, 5.5, 5.5, r[2])
        cv.set(9, 13, r[3]); cv.set(9, 14, r[3]); cv.set(10, 12, r[3])
    elif g == "scythe":
        line(cv, 6, 21, 16, 5, r[1]); line(cv, 7, 21, 17, 5, r[1])
        polygon(cv, [(17, 4), (9, 3), (4, 8), (3, 13), (7, 8.5), (12, 7), (16, 7)], r[3])
    elif g == "flask":
        polygon(cv, [(10, 5), (14, 5), (14, 10), (19, 19), (5, 19), (10, 10)], r[2])
        polygon(cv, [(7, 15), (17, 15), (19, 19), (5, 19)], r[3])
        rect(cv, 9, 3, 6, 2, r[1])
    elif g == "scroll":
        rect(cv, 6, 7, 12, 11, r[3])
        _disc(cv, 6, 12.5, 2, 6, r[2]); _disc(cv, 18, 12.5, 2, 6, r[2])
        for y in (10, 12, 14):
            line(cv, 9, y, 15, y, r[1])
    elif g == "hand":                                              # four separate fingers, palm, thumb
        rect(cv, 8, 13, 11, 7, r[2])
        for x, top, hh in ((8, 6, 8), (11, 4, 10), (14, 5, 9), (17, 8, 6)):
            rect(cv, x, top, 2, hh, r[3])
        polygon(cv, [(4, 15), (8, 12), (8, 18)], r[3])
        rect(cv, 8, 13, 11, 1, r[1])
    elif g == "anvil":
        rect(cv, 5, 8, 14, 4, r[2])
        polygon(cv, [(5, 8), (1, 10), (5, 12)], r[2])
        polygon(cv, [(9, 12), (15, 12), (16, 17), (8, 17)], r[1])
        rect(cv, 6, 17, 12, 3, r[2])
        rect(cv, 5, 8, 14, 1, r[3])
    elif g == "tomb":
        rect(cv, 7, 10, 10, 10, r[2]); _disc(cv, 12, 10, 5, 5, r[2])
        rect(cv, 11, 8, 2, 8, r[1]); rect(cv, 9, 10, 6, 2, r[1])
        rect(cv, 4, 19, 16, 2, r[1])
    elif g == "mask":
        polygon(cv, [(5, 5), (19, 5), (18, 14), (12, 20), (6, 14)], r[2])
        rect(cv, 7, 9, 4, 2, o); rect(cv, 13, 9, 4, 2, o)
        line(cv, 9, 15, 15, 15, o)
        rect(cv, 6, 5, 12, 1, r[3])
    elif g == "vessel":
        _disc(cv, 12, 14, 6, 6.5, r[2])
        rect(cv, 10, 6, 4, 4, r[2]); rect(cv, 9, 4, 6, 2, r[3])
        _disc(cv, 12, 14, 2.5, 2.5, r[3])
    elif g == "door":                                              # arched doorway: stone frame, dark opening, planks
        rect(cv, 5, 7, 14, 13, r[2]); _disc(cv, 12, 8, 7, 5, r[2])
        rect(cv, 8, 9, 8, 11, o); _disc(cv, 12, 9, 4, 3.5, o)
        rect(cv, 9, 11, 6, 9, r[1])
        for x in (10, 12, 14):
            line(cv, x, 11, x, 19, o)
        _disc(cv, 14, 15.5, 1, 1, r[3])
        rect(cv, 4, 20, 16, 2, r[3])
    elif g == "wing":
        polygon(cv, [(4, 17), (8, 8), (15, 5), (20, 6), (17, 9), (19, 11), (15, 12), (16, 14), (11, 14), (10, 18)], r[2])
        line(cv, 8, 14, 17, 7, r[3])
    elif g == "shield":
        polygon(cv, [(5, 5), (19, 5), (19, 12), (12, 20), (5, 12)], r[2])
        polygon(cv, [(5, 5), (12, 5), (12, 20), (5, 12)], r[3])
        line(cv, 12, 6, 12, 18, r[1])
    elif g == "eye":
        polygon(cv, [(3, 12), (8, 7), (16, 7), (21, 12), (16, 17), (8, 17)], r[2])
        _disc(cv, 12, 12, 4, 4, r[3])
        _disc(cv, 12, 12, 1.5, 1.5, o)
    elif g == "bolt":
        polygon(cv, [(14, 3), (6, 13), (11, 13), (9, 21), (18, 10), (13, 10), (16, 3)], r[3])
        line(cv, 13, 6, 9, 12, r[2])
    elif g == "moon":
        _disc(cv, 12, 12, 8, 8, r[2])
        _disc(cv, 15.5, 10, 7, 7, 255)
        cv.set(7, 10, r[3]); cv.set(7, 11, r[3])
    else:
        raise KeyError(g)
    return cv


def glyph_icon(branch: str, g: str, pal: Palette) -> Canvas:
    r = pal.ramp(BRANCH_RAMP[branch])
    art = glyph_art(g, r, pal)
    outline(art, pal, pal.idx("outline"))
    cv = Canvas.new(24, 24)
    cv.px[:] = pal.idx("shade_1")
    cv.px[ellipse_mask(24, 24, 12, 12, 10.5, 10.5)] = r[0]
    for a in (0, 23):
        cv.px[a, :] = r[2]
        cv.px[:, a] = r[2]
    m = art.mask()
    cv.px[m] = art.px[m]
    return cv


# ------------------------------------------------------------------------------------------- generator interface

def generate(d: dict, rng: np.random.Generator, pal: Palette) -> tuple[list[Frame], list[Anim]]:
    k = d["kind"]
    if k == "frame":
        cv = node_frame(d["state"], pal)
    elif k == "over":
        cv = over_icon(d["over"], pal)
    elif k == "pip":
        cv = pip(d["pip"], pal)
    elif k == "emblem":
        cv = emblem(d["branch"], pal)
    else:
        cv = glyph_icon(d["branch"], d["glyph"], pal)
    return [Frame(d["id"], cv, 0, 0)], []


def check_tree_doc(doc: dict) -> list[str]:
    errs = []
    frames = {f["key"]: f for f in doc.get("frames", [])}
    want = {"frame": (32, 32), "over": (10, 10), "pip": (5, 5), "emblem": (16, 16), "glyph": (24, 24)}
    for d in DEFINITIONS:
        f = frames.get(d["id"])
        if f is None or (f["w"], f["h"]) != want[d["kind"]]:
            errs.append(f"{d['id']}: missing or not {want[d['kind']][0]}x{want[d['kind']][1]}")
    return errs
