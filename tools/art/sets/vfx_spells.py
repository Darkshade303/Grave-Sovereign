"""Art set `vfx_spells` (Step 23): the nine starter spells' effects.

Keys (animations `vfx/<name>/<anim>`, frames `<anim key>_<n>`). Directional art points RIGHT (angle 0); the game
rotates it. Cast circles are tint frames (tinted per school); everything else uses the master palette with a bright
core. Analytic masks + the per-asset seeded generator: deterministic. Contract: docs/systems/vfx.md.
"""
from __future__ import annotations

import math

import numpy as np

from atlas import Anim, Frame
from canvas import Canvas, ellipse_mask, line, outline, polygon
from palette import Palette

SET = {"name": "vfx_spells", "group": "vfx_spells", "preload": True, "version": 1, "tint_slots": ["school"]}

# animation key -> (frames, width, height, fps, loop)
SPECS = {
    "vfx/cast_circle/spin": (6, 48, 48, 10, True),
    "vfx/bone_shard/fly": (4, 16, 8, 16, True),
    "vfx/bone_shard/trail": (6, 8, 8, 24, False),
    "vfx/bone_shard/impact": (5, 24, 24, 20, False),
    "vfx/life_drain/beam": (4, 16, 16, 12, True),
    "vfx/life_drain/cap": (4, 12, 12, 12, True),
    "vfx/life_drain/heal": (4, 12, 12, 12, False),
    "vfx/curse/sigil": (4, 24, 24, 6, True),
    "vfx/bone_spike/telegraph": (2, 16, 16, 8, True),
    "vfx/bone_spike/erupt": (6, 16, 32, 16, False),
    "vfx/corpse_explosion/blast": (8, 64, 64, 18, False),
    "vfx/corpse_explosion/shrapnel": (4, 8, 8, 14, True),
    "vfx/grave_chill/mist": (6, 32, 32, 12, False),
    "vfx/spectral_ward/bubble": (4, 40, 40, 8, True),
    "vfx/spectral_ward/break": (5, 40, 40, 16, False),
    "vfx/soul/wisp": (4, 12, 12, 8, True),
    # Step 54: fire on buildings and ground
    "fx/flame_s/loop": (4, 10, 14, 10, True),
    "fx/flame_m/loop": (4, 14, 20, 10, True),
    "fx/flame_l/loop": (4, 20, 28, 10, True),
    "fx/smoke/loop": (4, 18, 22, 6, True),
}

DEFINITIONS = [{"id": k.rsplit("/", 1)[0] + "/" + k.rsplit("/", 1)[1], "key": k} for k in sorted(SPECS)]


def _grid(w: int, h: int, cx: float, cy: float):
    ys, xs = np.mgrid[0:h, 0:w].astype(np.float64)
    dx, dy = xs + 0.5 - cx, ys + 0.5 - cy
    return np.sqrt(dx * dx + dy * dy), np.degrees(np.arctan2(dy, dx)) % 360.0


def _ring(cv: Canvas, cx: float, cy: float, r: float, thick: float, c: int, squash: float = 1.0,
          keep=None) -> None:
    ys, xs = np.mgrid[0:cv.h, 0:cv.w].astype(np.float64)
    dx, dy = xs + 0.5 - cx, (ys + 0.5 - cy) / squash
    m = np.abs(np.sqrt(dx * dx + dy * dy) - r) <= thick / 2
    if keep is not None:
        m &= keep(np.degrees(np.arctan2(dy, dx)) % 360.0)
    cv.px[m] = c


def _cross(cv: Canvas, x: int, y: int, core: int, arm: int) -> None:
    for ox, oy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
        cv.set(x + ox, y + oy, arm)
    cv.set(x, y, core)


# ------------------------------------------------------------------------------------------- painters

def cast_circle(cv: Canvas, f: int, n: int, pal: Palette, rng) -> None:
    """Flat ground circle (squashed), two rings and six runes that turn. Tint indices: 0 dark .. 4 white."""
    sq = 0.6
    _ring(cv, 24, 24, 22, 3.0, 1, sq)
    _ring(cv, 24, 24, 22, 1.4, 3, sq)
    _ring(cv, 24, 24, 15, 1.4, 2, sq, keep=lambda a: ((a + f * 10) % 60) < 44)
    for i in range(6):
        a = math.radians(i * 60 + f * 10)
        x, y = int(24 + math.cos(a) * 18.5), int(24 + math.sin(a) * 18.5 * sq)
        _cross(cv, x, y, 4, 3 if i % 2 == 0 else 2)


def shard_fly(cv: Canvas, f: int, n: int, pal: Palette, rng) -> None:
    b, g = pal.ramp("bone"), pal.ramp("necro_green")
    polygon(cv, [(5, 2), (16, 4), (5, 6)], b[2])
    line(cv, 3, 4, 14, 4, b[3])
    line(cv, 6, 5, 10, 5, b[1])
    line(cv, 3, 2, 5, 3, b[2])
    line(cv, 3, 6, 5, 5, b[1])
    outline(cv, pal, pal.idx("outline"))
    for x, y in (((1, 3), (0, 5)), ((0, 4), (1, 6)), ((1, 5), (0, 2)), ((0, 4), (1, 1)))[f]:
        cv.set(x, y, g[3])


def shard_trail(cv: Canvas, f: int, n: int, pal: Palette, rng) -> None:
    g = pal.ramp("necro_green")
    r = 2.6 - f * 0.4
    cv.px[ellipse_mask(8, 8, 4, 4, r, r)] = g[2] if f < 3 else g[1]
    if f < 2:
        _cross(cv, 4, 4, g[3], g[3])
    if f >= 4:
        cv.px[:] = 255
        cv.set(3, 4, g[1])
        cv.set(5, 3 + (f - 4), g[1])


def shard_impact(cv: Canvas, f: int, n: int, pal: Palette, rng) -> None:
    b, g = pal.ramp("bone"), pal.ramp("necro_green")
    reach = 3 + f * 2.2
    for i in range(8):
        a = math.radians(i * 45 + 12)
        r0, r1 = reach * (0.25 + 0.13 * f), reach * (1.0 if i % 2 == 0 else 0.7)
        line(cv, int(12 + math.cos(a) * r0), int(12 + math.sin(a) * r0),
             int(12 + math.cos(a) * r1), int(12 + math.sin(a) * r1), b[3] if f < 2 else (b[2] if f < 4 else b[1]))
    if f < 3:
        r = 3.5 - f
        cv.px[ellipse_mask(24, 24, 12, 12, r, r)] = g[3]
        _ring(cv, 12, 12, r + 1, 1.2, g[2])


def drain_beam(cv: Canvas, f: int, n: int, pal: Palette, rng) -> None:
    """A tile that repeats along +x; the wave moves toward the caster (-x)."""
    red, g = pal.ramp("cloth_red"), pal.ramp("necro_green")
    for x in range(16):
        ph = (x + f * 4) / 16.0 * 2 * math.pi
        y = int(round(7.5 + math.sin(ph) * 3.0))
        for dy, c in ((-1, red[1]), (0, red[3]), (1, red[1])):
            cv.set(x, y + dy, c)
        y2 = int(round(7.5 - math.sin(ph) * 3.0))
        cv.set(x, y2, g[2] if x % 4 else g[3])


def drain_cap(cv: Canvas, f: int, n: int, pal: Palette, rng) -> None:
    red, b = pal.ramp("cloth_red"), pal.ramp("bone")
    r = (4.5, 5.2, 4.8, 4.0)[f]
    cv.px[ellipse_mask(12, 12, 6, 6, r, r)] = red[1]
    cv.px[ellipse_mask(12, 12, 6, 6, r - 1.5, r - 1.5)] = red[3]
    _cross(cv, 6, 6, b[3], b[2])


def drain_heal(cv: Canvas, f: int, n: int, pal: Palette, rng) -> None:
    g = pal.ramp("necro_green")
    y = 8 - f * 2
    for dx in range(-2, 3):
        cv.set(6 + dx, y, g[2])
    for dy in range(-2, 3):
        cv.set(6, y + dy, g[2])
    _cross(cv, 6, y, g[3], g[3] if f < 3 else g[2])
    outline(cv, pal, pal.idx("outline"))


def curse_sigil(cv: Canvas, f: int, n: int, pal: Palette, rng) -> None:
    """A downward triangle with an eye inside a broken ring: reads as a hex at 1x."""
    v = pal.ramp("void_purple")
    bright = v[3]
    _ring(cv, 12, 12, 10, 1.6, v[2], keep=lambda a: ((a + f * 22) % 90) < 66)
    pts = [(5, 8), (19, 8), (12, 19)]
    for i in range(3):
        a, b = pts[i], pts[(i + 1) % 3]
        line(cv, a[0], a[1], b[0], b[1], bright)
    cv.px[ellipse_mask(24, 24, 12, 11.5, 2.6, 1.8)] = pal.idx("linen_3")
    cv.set(12, 11, pal.idx("outline"))
    if f % 2 == 0:
        cv.set(11, 11, pal.idx("linen_3"))
    outline(cv, pal, pal.idx("outline"))


def spike_telegraph(cv: Canvas, f: int, n: int, pal: Palette, rng) -> None:
    g = pal.ramp("necro_green")
    c = g[3] if f == 0 else g[2]
    _ring(cv, 8, 8, 6.5 if f == 0 else 5.5, 1.2, c, 0.6)
    for x0, y0, x1, y1 in ((4, 8, 7, 7), (8, 8, 12, 9), (7, 6, 8, 10)):
        line(cv, x0, y0, x1, y1, g[1] if f == 0 else g[2])


def spike_erupt(cv: Canvas, f: int, n: int, pal: Palette, rng) -> None:
    """Rise, hold, crumble. Feet at y = 29."""
    b = pal.ramp("bone")
    height = (9, 22, 26, 24, 16, 7)[f]
    base = 29
    for x, hmul, half in ((4, 0.55, 2.0), (12, 0.65, 2.0), (8, 1.0, 3.5)):
        h = height * hmul
        polygon(cv, [(x - half, base), (x + 0.5, base - h), (x + half + 0.5, base)], b[2])
        polygon(cv, [(x - half, base), (x + 0.5, base - h), (x - 0.2, base)], b[3])
        line(cv, int(x + half - 1), base - 1, x, int(base - h * 0.7), b[1])
    outline(cv, pal, pal.idx("outline"))
    dirt = pal.ramp("dirt")
    for x in (1, 3, 6, 10, 13, 15):
        cv.set(x, base + (x % 2), dirt[2])
        if f < 3:
            cv.set(x, base - 3 - f * 2 - (x % 3), dirt[1])


def blast(cv: Canvas, f: int, n: int, pal: Palette, rng) -> None:
    g, v = pal.ramp("necro_green"), pal.ramp("void_purple")
    r = (9, 17, 23, 26, 28, 29, 30, 31)[f]
    rr, ang = _grid(64, 64, 32, 32)
    wob = np.sin(np.radians(ang * 7 + f * 40)) * 2.0
    d = rr - wob
    if f < 4:
        cv.px[d <= r] = v[1]
        cv.px[d <= r * 0.82] = g[1]
        cv.px[d <= r * 0.62] = g[2]
        cv.px[d <= r * (0.45 - f * 0.08)] = g[3]
        if f < 2:
            cv.px[rr <= r * 0.25] = pal.idx("linen_3")
    else:
        hole = r * (0.45 + (f - 4) * 0.14)
        ring = (d <= r) & (d >= hole)
        if f >= 6:
            ring &= ((ang + f * 13) % 40) < (28 - (f - 6) * 12)
        cv.px[ring] = v[2] if f < 6 else v[1]
        cv.px[ring & (d >= r - 2.5)] = g[2] if f < 6 else g[1]
        if f < 6:
            cv.px[ring & (d >= r - 1.2)] = g[3]
            cv.px[ring & (d < hole + 2.0)] = v[1]
        for i in range(7):
            a = math.radians(i * 51 + f * 9)
            rad = hole * 0.75
            _cross(cv, int(32 + math.cos(a) * rad), int(32 + math.sin(a) * rad), g[3] if f < 6 else g[2], g[1])


def shrapnel(cv: Canvas, f: int, n: int, pal: Palette, rng) -> None:
    b = pal.ramp("bone")
    a = math.radians(f * 45)
    dx, dy = math.cos(a) * 2.5, math.sin(a) * 2.5
    line(cv, int(round(4 - dx)), int(round(4 - dy)), int(round(4 + dx)), int(round(4 + dy)), b[3])
    cv.set(4, 4, b[2])
    outline(cv, pal, pal.idx("outline"))


def mist(cv: Canvas, f: int, n: int, pal: Palette, rng) -> None:
    s = pal.ramp("snow_ice")
    grow = 0.55 + f * 0.12
    for i, (ox, oy, r) in enumerate(((-6, 2, 6), (2, -4, 7), (7, 3, 5), (-1, 5, 5), (0, 0, 6))):
        if f >= 4 and i % 2 == f % 2:
            continue
        r = r - max(0, f - 2) * 1.2
        cx, cy = 16 + ox * grow, 16 + oy * grow
        m = ellipse_mask(32, 32, cx, cy, r * grow, r * grow * 0.75)
        cv.px[m] = s[0] if f >= 4 else s[1]
        cv.px[ellipse_mask(32, 32, cx - 1, cy - 1, r * grow * 0.55, r * grow * 0.4) & m] = s[1] if f >= 4 else s[2]
    for i in range(5):
        a = math.radians(i * 72 + f * 17)
        _cross(cv, int(16 + math.cos(a) * (4 + f * 2)), int(16 + math.sin(a) * (3 + f * 1.5)), s[3], s[2])


def bubble(cv: Canvas, f: int, n: int, pal: Palette, rng) -> None:
    gb = pal.ramp("ghost_blue")
    _ring(cv, 20, 20, 17.5, 1.6, gb[1])
    _ring(cv, 20, 20, 16.2, 1.2, gb[2], keep=lambda a: ((a + f * 30) % 120) < 70)
    _ring(cv, 20, 20, 13.5, 1.4, gb[3], keep=lambda a: (a > 195) & (a < 255))
    for i in range(3):
        a = math.radians(i * 120 + f * 30)
        _cross(cv, int(20 + math.cos(a) * 17), int(20 + math.sin(a) * 17), gb[3], gb[2])


def bubble_break(cv: Canvas, f: int, n: int, pal: Palette, rng) -> None:
    gb = pal.ramp("ghost_blue")
    for i in range(10):
        a = math.radians(i * 36 + 9)
        r = 13 + f * 1.3
        ln = max(1.0, 5.0 - f)
        x, y = 20 + math.cos(a) * r, 20 + math.sin(a) * r + f * f * 0.2
        tx, ty = -math.sin(a) * ln, math.cos(a) * ln
        line(cv, int(x - tx / 2), int(y - ty / 2), int(x + tx / 2), int(y + ty / 2), gb[3] if f < 2 else gb[2])
        if f < 3:
            line(cv, int(x - tx / 2), int(y - ty / 2) + 1, int(x + tx / 2), int(y + ty / 2) + 1, gb[2])
            cv.set(int(x), int(y), pal.idx("cool_6"))


def wisp(cv: Canvas, f: int, n: int, pal: Palette, rng) -> None:
    gb = pal.ramp("ghost_blue")
    cv.px[ellipse_mask(12, 12, 6, 5, 3, 3)] = gb[2]
    cv.px[ellipse_mask(12, 12, 5.6, 4.6, 1.5, 1.5)] = gb[3]
    sway = (0, 1, 0, -1)[f]
    for i, (dx, dy) in enumerate(((0, 8), (sway, 9), (sway, 10))):
        cv.set(6 + dx, dy, gb[2] if i == 0 else gb[1])
    outline(cv, pal, pal.idx("outline"))


def flame(cv: Canvas, f: int, n: int, pal: Palette, rng) -> None:
    """A licking flame standing on the bottom row: dark outer tongue, bright core, a spark that breaks away."""
    r = pal.ramp("fire")
    w, h = cv.w, cv.h
    cx = w / 2.0
    sway = (0.0, 1.0, 0.0, -1.0)[f]
    ys, xs = np.mgrid[0:h, 0:w].astype(np.float64)
    for k, (scale, colour) in enumerate(((1.0, r[0]), (0.74, r[1]), (0.48, r[2]), (0.24, r[3]))):
        top = h - (h - 2) * (scale * (0.92 if (f + k) % 2 else 1.0))
        t = np.clip((ys + 0.5 - top) / max(1.0, h - top), 0.0, 1.0)          # 0 tip .. 1 base
        half = (w / 2.0 - 1.0) * scale * np.sin(t * 2.3).clip(0.0, 1.0)
        mid = cx + sway * (1.0 - t) * (1.5 + k * 0.3) + np.sin(t * 6.0 + f * 1.6 + k) * 0.6
        cv.px[(ys + 0.5 >= top) & (np.abs(xs + 0.5 - mid) <= half)] = colour
    cv.set(int(cx + sway * 2), max(0, 3 - f), r[2])


def smoke(cv: Canvas, f: int, n: int, pal: Palette, rng) -> None:
    """Three puffs rising and spreading; a checker dither keeps it see-through."""
    dark, mid = pal.idx("shade_2"), pal.idx("shade_3")
    ys, xs = np.mgrid[0:cv.h, 0:cv.w]
    for i in range(3):
        a = (f + i * n / 3.0) % n / n                                       # 0 fresh .. 1 old
        px = 9 + math.sin((i + a) * 2.4) * 3.0
        py = cv.h - 4 - a * (cv.h - 9)
        rad = 2.5 + a * 3.5
        m = ellipse_mask(cv.w, cv.h, px, py, rad, rad)
        if a > 0.4:
            m &= ((xs + ys + f) % 2) == 0
        cv.px[m] = mid if i % 2 else dark


PAINT = {
    "vfx/cast_circle/spin": cast_circle, "vfx/bone_shard/fly": shard_fly, "vfx/bone_shard/trail": shard_trail,
    "vfx/bone_shard/impact": shard_impact, "vfx/life_drain/beam": drain_beam, "vfx/life_drain/cap": drain_cap,
    "vfx/life_drain/heal": drain_heal, "vfx/curse/sigil": curse_sigil, "vfx/bone_spike/telegraph": spike_telegraph,
    "vfx/bone_spike/erupt": spike_erupt, "vfx/corpse_explosion/blast": blast,
    "vfx/corpse_explosion/shrapnel": shrapnel, "vfx/grave_chill/mist": mist, "vfx/spectral_ward/bubble": bubble,
    "vfx/spectral_ward/break": bubble_break, "vfx/soul/wisp": wisp,
    "fx/flame_s/loop": flame, "fx/flame_m/loop": flame, "fx/flame_l/loop": flame, "fx/smoke/loop": smoke,
}
ORIGINS = {"vfx/bone_spike/erupt": (8, 29), "fx/flame_s/loop": (5, 13), "fx/flame_m/loop": (7, 19),
           "fx/flame_l/loop": (10, 27), "fx/smoke/loop": (9, 21)}                    # everything else: the centre


def generate(d: dict, rng: np.random.Generator, pal: Palette) -> tuple[list[Frame], list[Anim]]:
    key = d["key"]
    n, w, h, fps, loop = SPECS[key]
    tint = key == "vfx/cast_circle/spin"
    ox, oy = ORIGINS.get(key, (w // 2, h // 2))
    frames, keys = [], []
    for f in range(n):
        cv = Canvas.new(w, h, tint)
        PAINT[key](cv, f, n, pal, rng)
        fk = f"{key}_{f}"
        frames.append(Frame(fk, cv, ox, oy, tint="school" if tint else None))
        keys.append(fk)
    return frames, [Anim(key, keys, fps, loop=loop)]


def check_vfx_doc(doc: dict) -> list[str]:
    """Frame counts and sizes per animation, no empty animation."""
    errs = []
    frames = {f["key"]: f for f in doc.get("frames", [])}
    anims = {a["key"]: a for a in doc.get("animations", [])}
    for key, (n, w, h, _fps, _loop) in sorted(SPECS.items()):
        a = anims.get(key)
        if a is None or len(a["frames"]) != n:
            errs.append(f"{key}: missing or not {n} frames")
            continue
        for fk in a["frames"]:
            f = frames.get(fk)
            if f is None or (f["w"], f["h"]) != (w, h):
                errs.append(f"{fk}: missing or not {w}x{h}")
    return errs
