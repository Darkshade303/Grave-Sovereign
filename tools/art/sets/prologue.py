"""Art set `prologue` (Step 40): what the Halvern crowd throws, and what it leaves.

  fx/pelt/cabbage, fx/pelt/turnip, fx/pelt/rock    8x8 projectiles (origin: centre 4,4)
  fx/pelt_splat/play                               4 frames, 16x12, origin 8,8: rotten vegetable bursting
  fx/pelt_dust/play                                3 frames, 16x12, origin 8,8: a stone's puff of dust
  prop/summon_circle/{holy,necro}   4 frames, 80x48, origin 40,2 (the top edge, so everyone standing on it draws over it)
  prop/class_stone/{idle,necro}     4 frames, 20x28, origin 10,26: the Testing Stone on its plinth
  fx/fire_arrow/{fly,stuck}         2 frames, 20x14, origin 4,8 (the head): Step 41's flaming arrow
  fx/flame_small|flame_large/play   4 frames, origin at the foot of the fire (Step 41 part B)
  fx/smoke_puff/play                4 frames, 14x14, origin 7,7
  fx/ember/play                     3 frames, 4x4, origin 1,1
Deterministic: declarative pixel maps and analytic masks; no random numbers.
"""
from __future__ import annotations

import numpy as np

from atlas import Anim, Frame
from canvas import Canvas, outline
from palette import Palette

SET = {"name": "prologue", "group": "prologue", "preload": True, "version": 1, "tint_slots": []}

DEFINITIONS = [
    {"id": "fx/pelt/cabbage", "kind": "item", "ramp": "cloth_green",
     "rows": ["........", "..2332..", ".231221.", ".312132.", ".213211.", ".121121.", "..1111..", "........"]},
    {"id": "fx/pelt/turnip", "kind": "item", "ramp": "cloth_purple",
     "rows": ["........", "...00...", "..0220..", ".223321.", ".223221.", "..2221..", "...11...", "........"]},
    {"id": "fx/pelt/rock", "kind": "item", "ramp": "stone",
     "rows": ["........", "........", "..233...", ".233221.", ".222111.", "..1110..", "........", "........"]},
    {"id": "fx/pelt_splat", "kind": "burst", "ramp": "cloth_green", "fps": 12,
     "frames": [[(8, 7), (7, 7), (9, 7), (8, 6), (7, 8), (8, 8), (9, 8)],
                [(5, 7), (6, 7), (8, 5), (8, 6), (10, 8), (11, 8), (7, 9), (8, 9), (9, 9), (7, 8), (9, 8)],
                [(3, 6), (4, 6), (11, 5), (12, 5), (6, 9), (7, 9), (8, 9), (9, 9), (10, 9), (13, 9), (12, 9)],
                [(5, 9), (6, 9), (7, 9), (9, 9), (10, 9), (11, 9)]]},
    {"id": "fx/pelt_dust", "kind": "burst", "ramp": "dirt", "fps": 10,
     "frames": [[(7, 8), (8, 8), (9, 8), (8, 7), (8, 9), (7, 7)],
                [(5, 8), (6, 8), (5, 7), (6, 7), (10, 6), (11, 6), (10, 7), (11, 7), (8, 5), (8, 4)],
                [(3, 7), (4, 7), (12, 5), (13, 5), (8, 2), (9, 2)]]},
]


DEFINITIONS += [
    {"id": "prop/summon_circle/holy", "kind": "circle", "ramp": "holy_gold"},
    {"id": "prop/summon_circle/necro", "kind": "circle", "ramp": "necro_green"},
    {"id": "prop/class_stone/idle", "kind": "stone", "ramp": "ghost_blue"},
    {"id": "prop/class_stone/necro", "kind": "stone", "ramp": "necro_green"},
]


DEFINITIONS += [
    {"id": "fx/fire_arrow/fly", "kind": "arrow", "ramp": "dirt", "tilt": 0.45},
    {"id": "fx/fire_arrow/stuck", "kind": "arrow", "ramp": "dirt", "tilt": 0.45},
]


def _arrow(d: dict, pal: Palette) -> tuple[list[Frame], list[Anim]]:
    """Head at (4, 8), shaft rising to the right; a two-frame flame behind the head."""
    wood = pal.ramp(d["ramp"])
    frames, keys = [], []
    flames = [[(5, 6, 2), (6, 6, 3), (6, 5, 2), (7, 4, 1), (5, 5, 3), (8, 5, 1)],
              [(5, 6, 3), (6, 6, 2), (6, 4, 3), (7, 5, 2), (5, 4, 1), (7, 2, 1)]]
    fire = [pal.idx(f"fire_{i}") for i in range(4)]
    for f in range(2):
        cv = Canvas.new(20, 14)
        for x in range(4, 18):
            cv.set(x, 8 - int(round((x - 4) * d["tilt"])), wood[3 if x < 6 else 2])
        for x, y in ((17, 1), (18, 1), (16, 4), (17, 3)):         # fletching
            cv.set(x, y, pal.idx("linen_2"))
        for x, y, c in flames[f]:
            cv.set(x, y, fire[c])
        key = f"{d['id']}_{f}"
        frames.append(Frame(key, cv, 4, 8))
        keys.append(key)
    return frames, [Anim(d["id"], keys, 10, loop=True)]


DEFINITIONS += [
    {"id": "fx/flame_small", "kind": "flame", "ramp": "dirt", "w": 9, "h": 13},
    {"id": "fx/flame_large", "kind": "flame", "ramp": "dirt", "w": 17, "h": 23},
    {"id": "fx/smoke_puff", "kind": "smoke", "ramp": "stone"},
    {"id": "fx/ember", "kind": "ember", "ramp": "dirt"},
]


def _flame(d: dict, pal: Palette) -> tuple[list[Frame], list[Anim]]:
    """Three nested tongues whose tips sway with the frame; no random numbers."""
    w, h = d["w"], d["h"]
    fire = [pal.idx(f"fire_{i}") for i in range(4)]
    frames, keys = [], []
    sway = [0.0, 0.9, -0.3, -1.0]
    reach = [1.0, 0.86, 0.95, 0.8]
    for f in range(4):
        cv = Canvas.new(w, h)
        for layer, (wide, tall) in enumerate(((1.0, 1.0), (0.68, 0.72), (0.36, 0.44))):
            for y in range(h):
                up = (h - 1 - y) / max(1.0, (h - 2) * tall * reach[(f + layer) % 4])
                if up > 1.0:
                    continue
                half = (w / 2 - 0.5) * wide * (1.0 - up ** 1.6) * (0.75 + 0.25 * min(1.0, up * 4))
                mid = (w - 1) / 2 + sway[(f + layer) % 4] * up * w * 0.16
                for x in range(w):
                    if abs(x - mid) <= half:
                        cv.set(x, y, fire[layer + 1])
        outline(cv, pal, fire[0])
        key = f"{d['id']}/play_{f}"
        frames.append(Frame(key, cv, w // 2, h - 1))
        keys.append(key)
    return frames, [Anim(f"{d['id']}/play", keys, 9, loop=True)]


def _smoke(d: dict, pal: Palette) -> tuple[list[Frame], list[Anim]]:
    st = pal.ramp(d["ramp"])
    frames, keys = [], []
    for f, r in enumerate((2.5, 3.8, 5.0, 6.2)):
        cv = Canvas.new(14, 14)
        for y in range(14):
            for x in range(14):
                dist = ((x - 6.5) ** 2 + (y - 6.5) ** 2) ** 0.5
                if dist <= r and (f < 2 or (x + y + f) % 2 == 0):     # later puffs thin out by dither
                    cv.set(x, y, st[2] if x + y < 12 else st[1])
        key = f"{d['id']}/play_{f}"
        frames.append(Frame(key, cv, 7, 7))
        keys.append(key)
    return frames, [Anim(f"{d['id']}/play", keys, 3, loop=False)]


def _ember(d: dict, pal: Palette) -> tuple[list[Frame], list[Anim]]:
    frames, keys = [], []
    for f, pts in enumerate((((1, 1, 3), (1, 0, 2)), ((1, 1, 2), (0, 1, 1)), ((1, 1, 1),))):
        cv = Canvas.new(4, 4)
        for x, y, c in pts:
            cv.set(x, y, pal.idx(f"fire_{c}"))
        key = f"{d['id']}/play_{f}"
        frames.append(Frame(key, cv, 1, 1))
        keys.append(key)
    return frames, [Anim(f"{d['id']}/play", keys, 3, loop=False)]


def _ring(cv: Canvas, rx: float, ry: float, steps: int, colour, gap: int, phase: int) -> None:
    for i in range(steps):
        if gap and ((i + phase) // 3) % gap == 0:
            continue
        a = 2.0 * np.pi * i / steps
        cv.set(int(round(39.5 + rx * np.cos(a))), int(round(23.5 + ry * np.sin(a))), colour)


def _circle(d: dict, ramp, pal: Palette) -> tuple[list[Frame], list[Anim]]:
    frames, keys = [], []
    for f in range(4):
        cv = Canvas.new(80, 48)
        bright = ramp[3] if f % 2 == 0 else ramp[2]
        _ring(cv, 38, 22, 220, ramp[2], 0, 0)
        _ring(cv, 34, 19, 200, ramp[1], 5, f * 3)
        _ring(cv, 22, 12, 140, bright, 0, 0)
        for k in range(8):                                  # runes between the rings
            a = 2.0 * np.pi * (k + f / 4.0) / 8
            x, y = int(round(39.5 + 28 * np.cos(a))), int(round(23.5 + 15.5 * np.sin(a)))
            for dx, dy in ((0, 0), (1, 0), (0, 1), (-1, 0), (0, -1)):
                cv.set(x + dx, y + dy, bright)
        key = f"{d['id']}_{f}"
        frames.append(Frame(key, cv, 40, 2))
        keys.append(key)
    return frames, [Anim(d["id"], keys, 6, loop=True)]


def _stone(d: dict, ramp, pal: Palette) -> tuple[list[Frame], list[Anim]]:
    st = pal.ramp("stone")
    crystal = ["....33....", "...3221...", "..322221..", ".32222111.", ".32222111.", ".32221111.", "..221111..",
               "...2111...", "....11...."]
    frames, keys = [], []
    for f in range(4):
        cv = Canvas.new(20, 28)
        for x0, y0, w, h in ((4, 23, 12, 4), (6, 16, 8, 7), (4, 14, 12, 2)):     # plinth
            for y in range(y0, y0 + h):
                for x in range(x0, x0 + w):
                    cv.set(x, y, st[3] if y == y0 else (st[2] if x < 10 else st[1]))
        for y, row in enumerate(crystal):
            for x, ch in enumerate(row):
                if ch != ".":
                    cv.set(5 + x, 4 + y, ramp[int(ch)])
        for sx, sy in (((3, 6), (16, 9)), ((4, 3), (15, 4)), ((10, 1), (2, 10)), ((16, 6), (6, 2)))[f]:
            cv.set(sx, sy, ramp[3])
        outline(cv, pal, pal.idx("outline"))
        key = f"{d['id']}_{f}"
        frames.append(Frame(key, cv, 10, 26))
        keys.append(key)
    return frames, [Anim(d["id"], keys, 5, loop=True)]


def generate(d: dict, rng: np.random.Generator, pal: Palette) -> tuple[list[Frame], list[Anim]]:
    ramp = pal.ramp(d["ramp"])
    if d["kind"] == "flame":
        return _flame(d, pal)
    if d["kind"] == "smoke":
        return _smoke(d, pal)
    if d["kind"] == "ember":
        return _ember(d, pal)
    if d["kind"] == "arrow":
        return _arrow(d, pal)
    if d["kind"] == "circle":
        return _circle(d, ramp, pal)
    if d["kind"] == "stone":
        return _stone(d, ramp, pal)
    if d["kind"] == "item":
        cv = Canvas.new(8, 8)
        for y, row in enumerate(d["rows"]):
            for x, ch in enumerate(row):
                if ch != ".":
                    cv.set(x, y, ramp[int(ch)])
        outline(cv, pal, pal.idx("outline"))
        return [Frame(d["id"], cv, 4, 4)], []
    frames, keys = [], []
    for i, pts in enumerate(d["frames"]):
        cv = Canvas.new(16, 12)
        for k, (x, y) in enumerate(pts):
            cv.set(x, y, ramp[2 if (k % 3) else 3] if i < 2 else ramp[1 + (k % 2)])
        key = f"{d['id']}/play_{i}"
        frames.append(Frame(key, cv, 8, 8))
        keys.append(key)
    return frames, [Anim(f"{d['id']}/play", keys, d["fps"], loop=False)]
