"""Art set `test` (Step 05): the pipeline demo used by GameState.ART_TEST.

- fx/test_orb/bounce_0..7   bouncing necro-green orb, 16x16, loop @10 fps, hit/land on frame 0
- tile/test_<family>/base   8 tileable 16x16 tiles, one per ramp family; grass has 4 season variants
- humanoid/test_cloak/idle_down_0  hooded robe in the tint-grey ramp (tint slot cloth_primary), named anchors
- fx/test_arrow/right + left       left = mirror_of right (mirrored-frame path)
"""
from __future__ import annotations

import math

import numpy as np

from atlas import Anim, Frame
from canvas import (Canvas, blit, dither, ellipse, ellipse_mask, line, outline, polygon_mask, quantize, rect,
                    shade_by_normal, sphere_height, value_noise)
from palette import Palette

SET = {"name": "test", "group": "test", "preload": True, "version": 1, "tint_slots": ["cloth_primary"]}

SEASONS = {"spring": "grass_spring", "summer": "grass_summer", "autumn": "grass_autumn", "winter": "grass_winter"}

DEFINITIONS = [
    {"id": "fx/test_orb", "kind": "orb", "ramp": "necro_green", "frames": 8, "fps": 10, "height": 6},
    {"id": "tile/test_grass", "kind": "tile", "style": "grass", "variant_group": "season", "variants": SEASONS},
    {"id": "tile/test_dirt", "kind": "tile", "style": "dirt", "ramp": "dirt"},
    {"id": "tile/test_stone", "kind": "tile", "style": "stone", "ramp": "stone"},
    {"id": "tile/test_sand", "kind": "tile", "style": "sand", "ramp": "sand"},
    {"id": "tile/test_water", "kind": "tile", "style": "water", "ramp": "water"},
    {"id": "tile/test_snow", "kind": "tile", "style": "snow", "ramp": "snow_ice"},
    {"id": "tile/test_lava", "kind": "tile", "style": "lava", "ramp": "lava"},
    {"id": "tile/test_wood", "kind": "tile", "style": "wood", "ramp": "wood"},
    {"id": "humanoid/test_cloak", "kind": "cloak", "tint": "cloth_primary"},
    {"id": "fx/test_arrow", "kind": "arrow"},
]


def generate(d: dict, rng: np.random.Generator, pal: Palette) -> tuple[list[Frame], list[Anim]]:
    kind = d["kind"]
    if kind == "orb":
        return orb(d, pal)
    if kind == "tile":
        if "variants" in d:
            frames = []
            for var, ramp in d["variants"].items():          # declared order: first = default variant
                sub = np.random.Generator(np.random.PCG64(int(rng.integers(0, 2 ** 32))))
                cv = TILE_STYLES[d["style"]](sub, pal.ramp(ramp))
                frames.append(Frame(f"{d['id']}/base", cv, 0, 0, variant_group=d["variant_group"], variant=var))
            return frames, []
        return [Frame(f"{d['id']}/base", TILE_STYLES[d["style"]](rng, pal.ramp(d["ramp"])), 0, 0)], []
    if kind == "cloak":
        return cloak(d, pal)
    if kind == "arrow":
        return arrow(d, pal)
    raise ValueError(f"unknown kind {kind}")


# ------------------------------------------------------------------------------------------- orb

BOUNCE = [0, 3, 5, 6, 6, 6, 5, 3]                     # parabola 4h t(1-t), rounded


def orb(d: dict, pal: Palette) -> tuple[list[Frame], list[Anim]]:
    ramp = pal.ramp(d["ramp"])
    n = d["frames"]
    keys = []
    frames = []
    for k in range(n):
        hgt = round(BOUNCE[k % len(BOUNCE)] * d["height"] / 6)
        if k == 0:
            rx, ry, ri = 4.45, 2.45, 2                # squash on landing (8 x 4 px)
        elif k in (1, n - 1):
            rx, ry, ri = 2.45, 3.95, 4                # stretch leaving / arriving (4 x 8 px)
        else:
            rx, ry, ri = 3.45, 3.45, 3                # round (6 x 6 px)
        cv = Canvas.new(16, 16)
        # flat contact shadow: shorter when the orb is high
        sw = max(2, 8 - hgt) // 2 * 2
        rect(cv, 8 - sw // 2, 15, sw, 1, pal.idx("shade_2"))
        if sw >= 6:
            rect(cv, 8 - sw // 2 + 1, 14, sw - 2, 1, pal.idx("shade_2"))
        ball = Canvas.new(16, 16)
        cy = 14 - hgt - ri                            # integer centre: symmetric pixel circle
        m = ellipse_mask(16, 16, 8, cy, rx, ry)
        shade_by_normal(ball, m, ramp, height=sphere_height(16, 16, 8, cy, rx, ry), bias=0.12, highlight=0.97)
        gx, gy = 7, cy - 1                            # specular glint: walk from the centre towards the light
        while m[gy - 1, gx - 1] and m[gy - 2, gx - 2]:
            gx, gy = gx - 1, gy - 1
        ball.set(gx, gy, ramp[3])
        outline(ball, pal, pal.idx("outline"))
        blit(cv, ball, 0, 0)
        key = f"{d['id']}/bounce_{k}"
        keys.append(key)
        frames.append(Frame(key, cv, 8, 15))
    anim = Anim(f"{d['id']}/bounce", keys, d["fps"], loop=True, hit_frames=[0], events=[(0, "land")])
    return frames, [anim]


# ------------------------------------------------------------------------------------------- tiles (16x16, tileable)

def _wrap_set(cv: Canvas, x: int, y: int, c: int) -> None:
    cv.px[y % cv.h, x % cv.w] = c


def tile_grass(rng, r):
    cv = Canvas.new(16, 16)
    full = np.ones((16, 16), dtype=bool)
    n = value_noise(16, 16, 8, rng, tileable=True, octaves=2)
    dither(cv, full, np.clip((n - 0.05) * 1.25, 0, 1), [r[0], r[1], r[2]])
    for _ in range(7):                                   # blades: highlight tip, body, dark root
        x, y = int(rng.integers(0, 16)), int(rng.integers(0, 16))
        _wrap_set(cv, x, y, r[3])
        _wrap_set(cv, x, y + 1, r[2])
        _wrap_set(cv, x, y + 2, r[0])
    return cv


def tile_dirt(rng, r):
    cv = Canvas.new(16, 16)
    full = np.ones((16, 16), dtype=bool)
    n = value_noise(16, 16, 8, rng, tileable=True, octaves=2)
    dither(cv, full, np.clip((n - 0.2) * 1.4, 0, 1), [r[0], r[1], r[2]])
    for _ in range(4):                                   # pebbles lit from the top-left
        x, y = int(rng.integers(0, 16)), int(rng.integers(0, 16))
        _wrap_set(cv, x, y, r[3])
        _wrap_set(cv, x + 1, y, r[2])
        _wrap_set(cv, x, y + 1, r[0])
        _wrap_set(cv, x + 1, y + 1, r[0])
    return cv


def tile_stone(rng, r):
    cv = Canvas.new(16, 16)
    cv.px[:, :] = r[0]                                   # mortar
    for row in range(4):
        y0 = row * 4
        off = int(rng.integers(0, 16)) if row else 0
        x = 0
        while x < 16:
            w = int(rng.integers(5, 9))
            w = min(w, 16 - x) if 16 - x - w < 4 else w
            for yy in range(y0, y0 + 3):
                for xx in range(x, x + w - 1):
                    c = r[1] if (yy == y0 + 2 or xx == x + w - 2) else r[2]
                    if yy == y0 and xx < x + w - 2:
                        c = r[3]
                    _wrap_set(cv, xx + off, yy, c)
            x += w
    return cv


def tile_sand(rng, r):
    cv = Canvas.new(16, 16)
    full = np.ones((16, 16), dtype=bool)
    ys, xs = np.mgrid[0:16, 0:16].astype(np.float64)
    phase = float(rng.random()) * 2 * math.pi
    ripple = 0.5 + 0.35 * np.sin((xs + 2 * ys) * 2 * math.pi / 8 + phase)   # period 8 along x and y -> tiles
    n = value_noise(16, 16, 8, rng, tileable=True)
    dither(cv, full, np.clip(ripple * 0.7 + n * 0.3, 0, 1), [r[1], r[2]])
    for _ in range(3):
        _wrap_set(cv, int(rng.integers(0, 16)), int(rng.integers(0, 16)), r[0])
    for _ in range(3):
        _wrap_set(cv, int(rng.integers(0, 16)), int(rng.integers(0, 16)), r[3])
    return cv


def tile_water(rng, r):
    cv = Canvas.new(16, 16)
    full = np.ones((16, 16), dtype=bool)
    n = value_noise(16, 16, 8, rng, tileable=True, octaves=2)
    dither(cv, full, np.clip((n - 0.3) * 1.5, 0, 1), [r[0], r[1]])
    for _ in range(4):                                   # wave crests
        x, y = int(rng.integers(0, 16)), int(rng.integers(0, 16))
        ln = int(rng.integers(2, 5))
        for i in range(ln):
            _wrap_set(cv, x + i, y, r[2])
        _wrap_set(cv, x + 1, y - 1, r[3])
    return cv


def tile_snow(rng, r):
    cv = Canvas.new(16, 16)
    full = np.ones((16, 16), dtype=bool)
    n = value_noise(16, 16, 8, rng, tileable=True, octaves=2)
    dither(cv, full, np.clip((n - 0.15) * 1.6, 0, 1), [r[1], r[2]])
    for _ in range(4):
        _wrap_set(cv, int(rng.integers(0, 16)), int(rng.integers(0, 16)), r[3])
    return cv


def tile_lava(rng, r):
    cv = Canvas.new(16, 16)
    full = np.ones((16, 16), dtype=bool)
    n = value_noise(16, 16, 8, rng, tileable=True, octaves=3)
    m = value_noise(16, 16, 4, rng, tileable=True, octaves=1)
    ridge = 1.0 - np.abs(2.0 * n - 1.0)                  # bright cracks where the noise crosses 0.5
    quantize(cv, full, ridge * 0.85 + m * 0.15, [r[0], r[1], r[2], r[3]], [0.5, 0.68, 0.84])
    return cv


def tile_wood(rng, r):
    cv = Canvas.new(16, 16)
    for p in range(4):                                   # 4 horizontal planks, 4 px each
        y0 = p * 4
        base = r[1] if p % 2 else r[2]
        cv.px[y0:y0 + 3, :] = base
        cv.px[y0, :] = r[3] if base == r[2] else r[2]    # lit top edge
        cv.px[y0 + 3, :] = r[0]                          # seam
        gx = int(rng.integers(0, 16))
        for i in range(int(rng.integers(3, 7))):         # grain
            _wrap_set(cv, gx + i, y0 + 1 + (i // 3) % 2, r[0] if base == r[1] else r[1])
        jx = int(rng.integers(0, 16))                    # joint
        for yy in range(y0, y0 + 3):
            _wrap_set(cv, jx, yy, r[0])
    return cv


TILE_STYLES = {"grass": tile_grass, "dirt": tile_dirt, "stone": tile_stone, "sand": tile_sand,
               "water": tile_water, "snow": tile_snow, "lava": tile_lava, "wood": tile_wood}


# ------------------------------------------------------------------------------------------- tint demo (16x24)

def cloak(d: dict, pal: Palette) -> tuple[list[Frame], list[Anim]]:
    cv = Canvas.new(16, 24, tint=True)
    hood = ellipse_mask(16, 24, 8, 6.5, 4.2, 4.6)
    robe = polygon_mask(16, 24, [(4.2, 8.5), (11.8, 8.5), (13.6, 23.0), (2.4, 23.0)])
    body = hood | robe
    shade_by_normal(cv, body, [1, 2, 3, 4], highlight=0.9)
    face = ellipse_mask(16, 24, 8.4, 7.6, 2.2, 2.4)
    cv.px[face] = 1
    cv.px[ellipse_mask(16, 24, 8.6, 8.2, 1.3, 1.5)] = 0
    for yy in range(12, 22):                             # centre fold
        if body[yy, 8]:
            cv.px[yy, 8] = 2 if yy % 3 else 1
    cv.px[22, 3:13] = np.where(body[22, 3:13], 1, cv.px[22, 3:13])   # hem shadow
    outline(cv)
    anchors = {"head": (0, -17), "hand_main": (4, -9), "hand_off": (-5, -9), "cast_point": (5, -11), "feet": (0, 0)}
    return [Frame(f"{d['id']}/idle_down_0", cv, 8, 23, anchors=anchors, tint=d["tint"])], []


# ------------------------------------------------------------------------------------------- mirror demo

def arrow(d: dict, pal: Palette) -> tuple[list[Frame], list[Anim]]:
    cv = Canvas.new(16, 16)
    wood = pal.ramp("wood")
    metal = pal.ramp("metal")
    red = pal.ramp("cloth_red")
    line(cv, 2, 8, 10, 8, wood[2])
    line(cv, 3, 9, 10, 9, wood[0])
    head = polygon_mask(16, 16, [(10.0, 5.0), (15.0, 9.0), (10.0, 13.0)])
    shade_by_normal(cv, head, metal, highlight=0.9)
    for x, y in ((2, 6), (3, 7), (2, 10), (3, 10), (1, 7), (1, 10)):
        cv.set(x, y, red[2])
    cv.set(2, 7, red[3])
    cv.set(1, 11, red[1])
    rect(cv, 1, 8, 1, 2, red[1])
    outline(cv, pal, pal.idx("outline"))
    anchors = {"cast_point": (7, 1)}
    return [Frame(f"{d['id']}/right", cv, 8, 8, anchors=anchors),
            Frame(f"{d['id']}/left", None, 0, 0, mirror_of=f"{d['id']}/right")], []
