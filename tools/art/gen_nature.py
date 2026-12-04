"""gen_nature.py — nature prop generator (Step 07): trees (trunk `base` + canopy `above`), bushes, boulders, flowers,
reeds, tall grass, thorn plants, logs, stumps, ore veins, herbs, fishing ripples, bones, gravestones.
Config (ids, footprints, flags, colours, state operations): sets/nature.py PROPS. Contract: terrain_art.md.

Pipeline per prop: draw raw layers (palette indices, no outline) on a W x H canvas whose base point is the bottom
centre (W // 2, H) -> derive states by operations (drop_above, cut, erode, char, accent remap) -> selective outline ->
crop to the opaque box (bottom edge kept, so the origin is the base point) -> season remap per prop table.
No state is drawn by hand: depleted/burnt are always operations on the base drawing.
"""
from __future__ import annotations

from dataclasses import dataclass

import numpy as np

from canvas import (TRANSPARENT, Canvas, ellipse_mask, line, outline, polygon_mask, shade_by_normal, sphere_height,
                    value_noise)
from palette import Palette


@dataclass
class Raw:
    base: Canvas
    above: Canvas | None
    accent: np.ndarray            # bool mask on the base canvas (ore crystals, berries, petals, cap spots ...)
    accent_above: np.ndarray | None = None


# ------------------------------------------------------------------------------------------- helpers

def _ramp(pal: Palette, names: list[str]) -> list[int]:
    return [pal.idx(n) for n in names]


def _clump(cv: Canvas, mask: np.ndarray, ramp: list[int], rng, cell: int = 4, amount: float = 0.28) -> None:
    """Breaks a shaded surface into clumps: noise nudges a pixel one tone up or down its ramp."""
    if not mask.any():
        return
    n = value_noise(cv.w, cv.h, cell, rng, tileable=False, octaves=2)
    lut = {c: i for i, c in enumerate(ramp)}
    ys, xs = np.nonzero(mask)
    for y, x in zip(ys.tolist(), xs.tolist()):
        i = lut.get(int(cv.px[y, x]))
        if i is None:
            continue
        if n[y, x] > 1 - amount and i < len(ramp) - 1:
            cv.px[y, x] = ramp[i + 1]
        elif n[y, x] < amount and i > 0:
            cv.px[y, x] = ramp[i - 1]


def _shadow(cv: Canvas, pal: Palette, cx: float, w: float) -> None:
    """Flat contact shadow (ART_BIBLE 3): 2 rows of shade_2 at the base."""
    m = ellipse_mask(cv.w, cv.h, cx, cv.h - 1, w, 1.6)
    cv.px[m & (cv.px == TRANSPARENT)] = pal.idx("shade_2")


def _blob_union(w: int, h: int, centres: list[tuple[float, float, float, float]]) -> tuple[np.ndarray, np.ndarray]:
    mask = np.zeros((h, w), dtype=bool)
    height = np.zeros((h, w))
    for cx, cy, rx, ry in centres:
        mask |= ellipse_mask(w, h, cx, cy, rx, ry)
        height = np.maximum(height, sphere_height(w, h, cx, cy, rx, ry))
    return mask, height


def _thick_line(cv: Canvas, x0, y0, x1, y1, c, t=1):
    for d in range(t):
        line(cv, int(round(x0 + d)), int(round(y0)), int(round(x1 + d)), int(round(y1)), c)


def _trunk(cv: Canvas, pal: Palette, ramp: list[int], cx: int, top: int, bottom: int, w0: int, w1: int, rng,
           lean: float = 0.0, marks: int | None = None) -> None:
    """Tapered trunk lit from the left: light / mid / dark columns + bark marks + root flare."""
    for y in range(top, bottom + 1):
        t = (y - top) / max(bottom - top, 1)
        w = int(round(w1 + (w0 - w1) * t))
        off = int(round(lean * (1 - t)))
        x0 = cx - w // 2 + off
        for i in range(w):
            c = ramp[2] if i == 0 else (ramp[0] if i == w - 1 else ramp[1])
            cv.set(x0 + i, y, c)
    for dx in (-1, 1):                                          # root flare
        cv.set(cx + dx * (w0 // 2 + 1) - (1 if dx < 0 else 0), bottom, ramp[1] if dx < 0 else ramp[0])
    n = marks if marks is not None else max(2, (bottom - top) // 4)
    for _ in range(n):
        y = int(rng.integers(top + 1, bottom))
        t = (y - top) / max(bottom - top, 1)
        w = int(round(w1 + (w0 - w1) * t))
        x = cx - w // 2 + int(round(lean * (1 - t))) + int(rng.integers(1, max(2, w - 1)))
        cv.set(x, y, ramp[0] if marks is None else ramp[3])


def _canopy(W: int, H: int, pal: Palette, ramp: list[int], cx: float, cy: float, rx: float, ry: float, n: int,
            rng) -> Canvas:
    cents = [(cx, cy, rx * 0.8, ry * 0.8)]
    for _ in range(n):
        a = rng.random() * 2 * np.pi
        d = 0.45 + 0.35 * rng.random()
        cents.append((cx + np.cos(a) * rx * d, cy + np.sin(a) * ry * d * 0.9,
                      rx * (0.38 + 0.18 * rng.random()), ry * (0.38 + 0.18 * rng.random())))
    mask, height = _blob_union(W, H, cents)
    cv = Canvas.new(W, H)
    shade_by_normal(cv, mask, ramp, height=height, bias=0.05)
    _clump(cv, mask, ramp, rng)
    return cv


# ------------------------------------------------------------------------------------------- drawers

def draw_tree(d: dict, pal: Palette, rng) -> Raw:
    W, H = d["size"]
    cx = W // 2
    base = Canvas.new(W, H)
    _shadow(base, pal, cx, d.get("trunk", 4) + 3)
    tr = _ramp(pal, d["trunk_ramp"])
    lr = _ramp(pal, d["leaf_ramp"])
    tw = d.get("trunk", 4)
    top = int(H * d.get("trunk_top", 0.42))
    lean = float(rng.integers(-1, 2))
    _trunk(base, pal, tr, cx, top, H - 2, tw, max(2, tw - 2), rng, lean, marks=d.get("marks"))
    side0 = 1 if rng.random() < 0.5 else -1
    for i in range(d.get("branches", 3)):                       # hidden under the canopy, visible when burnt
        side = side0 * (-1) ** i
        sx = cx + int(round(lean))
        sy = top + int(rng.integers(0, 3)) + 2 * i
        ex = sx + side * int(rng.integers(max(2, W // 6), max(3, W // 3)))
        ey = max(2, sy - int(rng.integers(max(3, top // 3), max(4, (2 * top) // 3))))
        _thick_line(base, sx, sy, ex, ey, tr[1])
        for da in (-1, 1):                                       # twig fork
            line(base, ex, ey, ex + side * int(rng.integers(1, 4)) + da, ey - int(rng.integers(2, 4)), tr[1])
    above = None
    if d["kind"] == "tree":
        above = _canopy(W, H, pal, lr, cx + lean, H * d.get("canopy_y", 0.32), W * 0.42, H * d.get("canopy_ry", 0.27),
                        d.get("blobs", 6), rng)
    elif d["kind"] == "pine":
        above = Canvas.new(W, H)
        tiers = d.get("tiers", 4)
        top_y = 1
        bot_y = int(H * 0.78)
        for k in range(tiers):
            ty = top_y + (bot_y - top_y) * k / tiers
            by = top_y + (bot_y - top_y) * (k + 1.6) / tiers
            hw = (W / 2 - 1) * (0.35 + 0.65 * (k + 1) / tiers)
            m = polygon_mask(W, H, [(cx, ty), (cx + hw, by), (cx - hw, by)])
            xs = np.mgrid[0:H, 0:W][1]
            tone = np.where(xs < cx - hw * 0.25, lr[2], np.where(xs > cx + hw * 0.35, lr[0], lr[1]))
            above.px[m] = tone[m]
            edge = m & ~np.roll(m, -1, axis=0)
            above.px[edge] = lr[0]
            hl = m & ~np.roll(m, 1, axis=1) & (xs < cx)
            above.px[hl] = lr[3]
        _clump(above, above.mask(), lr, rng, amount=0.18)
    elif d["kind"] == "willow":
        above = _canopy(W, H, pal, lr, cx, H * 0.30, W * 0.46, H * 0.22, d.get("blobs", 7), rng)
        m = above.mask()
        cols = np.nonzero(m.any(axis=0))[0]
        for x in cols[::2]:
            yb = int(np.nonzero(m[:, x])[0].max())
            L = int(rng.integers(4, max(5, int(H * 0.3))))
            for y in range(yb, min(H - 6, yb + L)):
                above.set(int(x), y, lr[1] if (y - yb) % 3 else lr[2])
    return Raw(base, above, np.zeros((H, W), dtype=bool))


def draw_dead(d: dict, pal: Palette, rng) -> Raw:
    W, H = d["size"]
    cx = W // 2
    cv = Canvas.new(W, H)
    _shadow(cv, pal, cx, 5)
    tr = _ramp(pal, d["trunk_ramp"])
    top = int(H * 0.25)
    _trunk(cv, pal, tr, cx, top, H - 2, 5, 2, rng)

    def branch(x, y, ang, length, depth):
        ex = x + np.cos(ang) * length
        ey = y - np.sin(ang) * length
        _thick_line(cv, x, y, ex, ey, tr[1] if depth else tr[2], 2 if depth == 0 else 1)
        if depth < 2:
            for da in (-0.5, 0.45):
                branch(ex, ey, ang + da + rng.uniform(-0.15, 0.15), length * 0.6, depth + 1)
    for ang in (np.pi / 2 - 0.6, np.pi / 2 + 0.55, np.pi / 2 + rng.uniform(-0.1, 0.1)):
        branch(cx, top + 4, ang, H * 0.22, 0)
    return Raw(cv, None, np.zeros((H, W), dtype=bool))


def draw_mushroom(d: dict, pal: Palette, rng) -> Raw:
    W, H = d["size"]
    cx = W // 2
    base = Canvas.new(W, H)
    _shadow(base, pal, cx, 5)
    st = _ramp(pal, ["linen_0", "linen_1", "linen_2", "linen_3"])
    cap_y = int(H * 0.38)
    _trunk(base, pal, st, cx, cap_y, H - 2, 6, 4, rng, lean=float(rng.integers(-1, 2)), marks=0)
    cr = _ramp(pal, d["cap_ramp"])
    above = Canvas.new(W, H)
    m = ellipse_mask(W, H, cx, cap_y + 1, W * 0.47, H * 0.3) & (np.mgrid[0:H, 0:W][0] <= cap_y + 1)
    shade_by_normal(above, m, cr, height=sphere_height(W, H, cx, cap_y + 1, W * 0.47, H * 0.3), bias=0.1)
    gill = m & ~np.roll(m, -1, axis=0)
    above.px[gill] = st[0]
    accent = np.zeros((H, W), dtype=bool)
    ys, xs = np.nonzero(m & ~gill)
    for i in rng.choice(len(ys), size=min(len(ys), d.get("spots", 6)), replace=False):
        y, x = int(ys[i]), int(xs[i])
        for dx, dy in ((0, 0), (1, 0)):
            if 0 <= x + dx < W and m[y + dy, x + dx]:
                above.px[y + dy, x + dx] = pal.idx(d["spot"])
                accent[y + dy, x + dx] = True
    return Raw(base, above, np.zeros((H, W), dtype=bool), accent)


def draw_bush(d: dict, pal: Palette, rng) -> Raw:
    W, H = d["size"]
    cx = W / 2
    lr = _ramp(pal, d["leaf_ramp"])
    cv = Canvas.new(W, H)
    _shadow(cv, pal, cx, W * 0.42)
    cents = [(cx, H * 0.58, W * 0.4, H * 0.38)]
    for _ in range(d.get("blobs", 3)):
        cents.append((cx + rng.uniform(-W * 0.25, W * 0.25), H * rng.uniform(0.42, 0.65), W * 0.26, H * 0.3))
    mask, height = _blob_union(W, H, cents)
    mask &= np.mgrid[0:H, 0:W][0] < H - 1
    shade_by_normal(cv, mask, lr, height=height, bias=0.05)
    _clump(cv, mask, lr, rng)
    accent = np.zeros((H, W), dtype=bool)
    if d.get("berries"):
        ys, xs = np.nonzero(mask)
        for i in rng.choice(len(ys), size=min(len(ys), d["berries"]), replace=False):
            y, x = int(ys[i]), int(xs[i])
            cv.px[y, x] = pal.idx("red_3")
            accent[y, x] = True
            if y + 1 < H and mask[y + 1, x]:
                cv.px[y + 1, x] = pal.idx("red_1")
                accent[y + 1, x] = True
    return Raw(cv, None, accent)


def draw_boulder(d: dict, pal: Palette, rng) -> Raw:
    W, H = d["size"]
    cx, cy = W / 2, H * 0.58
    sr = _ramp(pal, ["shade_2", "shade_3", "shade_4", "shade_5"])
    cv = Canvas.new(W, H)
    ys, xs = np.mgrid[0:H, 0:W].astype(np.float64)
    ang = np.arctan2(ys + 0.5 - cy, xs + 0.5 - cx)
    k = rng.uniform(0, 2 * np.pi, 3)
    wob = 1 + 0.12 * np.sin(3 * ang + k[0]) + 0.08 * np.sin(5 * ang + k[1])
    rx, ry = W * 0.47, H * 0.42
    m = (((xs + 0.5 - cx) / rx) ** 2 + ((ys + 0.5 - cy) / ry) ** 2) <= wob ** 2
    m &= ys < H - 1
    _shadow(cv, pal, cx, W * 0.45)
    hgt = sphere_height(W, H, cx, cy, rx, ry) + 1.2 * value_noise(W, H, max(4, W // 4), rng, tileable=False, octaves=2)
    shade_by_normal(cv, m, sr, height=hgt, bias=0.02)
    for _ in range(max(1, W // 16)):                            # cracks
        x0 = int(rng.integers(int(W * 0.3), int(W * 0.7)))
        y0 = int(rng.integers(int(H * 0.35), int(H * 0.7)))
        line(cv, x0, y0, x0 + int(rng.integers(-3, 4)), y0 + int(rng.integers(2, 5)), pal.idx("shade_1"))
    cv.px[~m & (cv.px != pal.idx("shade_2"))] = TRANSPARENT
    if d.get("moss"):
        top = m & ~np.roll(m, 1, axis=0) & (xs < cx)
        cv.px[top] = pal.idx("green_2")
    return Raw(cv, None, np.zeros((H, W), dtype=bool))


def draw_ore(d: dict, pal: Palette, rng) -> Raw:
    raw = draw_boulder({"size": d["size"]}, pal, rng)
    cv = raw.base
    orr = _ramp(pal, d["ore_ramp"])
    m = cv.mask() & (cv.px != pal.idx("shade_2"))
    ys, xs = np.nonzero(m)
    accent = np.zeros((cv.h, cv.w), dtype=bool)
    for i in rng.choice(len(ys), size=min(len(ys), d.get("veins", 4)), replace=False):
        y, x = int(ys[i]), int(xs[i])
        for dx, dy, c in ((0, 0, orr[2]), (1, 0, orr[1]), (0, 1, orr[0]), (1, 1, orr[0]), (-1, 0, orr[3])):
            xx, yy = x + dx, y + dy
            if 0 <= xx < cv.w and 0 <= yy < cv.h and m[yy, xx]:
                cv.px[yy, xx] = c
                accent[yy, xx] = True
    return Raw(cv, None, accent)


def draw_plants(d: dict, pal: Palette, rng) -> Raw:
    """Flowers, herbs, tall grass, reeds: stems/blades from the base line, optional heads (accent)."""
    W, H = d["size"]
    cv = Canvas.new(W, H)
    accent = np.zeros((H, W), dtype=bool)
    stem = _ramp(pal, d.get("stem_ramp", ["green_1", "green_2", "green_3", "green_4"]))
    n = d.get("stems", 6)
    head = d.get("head")
    if d.get("rosette"):                                         # low leaf clump, outlined on its own
        rm = ellipse_mask(W, H, W / 2, H - 3, W * 0.36, 2.8)
        shade_by_normal(cv, rm, stem, height=sphere_height(W, H, W / 2, H - 3, W * 0.36, 2.8), bias=0.05)
        outline(cv, pal, pal.idx("outline"))
    for i in range(n):
        x0 = int(round((i + 0.5) * (W - 2) / n)) + 1 + int(rng.integers(-1, 2))
        hgt = int(rng.integers(int(H * d.get("min_h", 0.45)), int(H * d.get("max_h", 0.95)) + 1))
        bend = int(rng.integers(-2, 3)) if d.get("bend", True) else 0
        c = stem[min(len(stem) - 1, 1 + (i % 3))]
        line(cv, x0, H - 1, x0 + bend, H - hgt, c)
        if d.get("leaves") and hgt > 5:
            ly = H - hgt // 2
            cv.set(x0 - 1, ly, stem[2]); cv.set(x0 + 1, ly + 1, stem[1])
        if head:
            hx, hy = x0 + bend, H - hgt
            cols = [pal.idx(c) for c in head]
            if d.get("head_shape") == "cattail":
                for dy in range(3):
                    cv.set(hx, hy + dy, cols[0] if dy else cols[1]); accent[min(H - 1, hy + dy), min(W - 1, max(0, hx))] = True
            elif d.get("head_shape") == "leaf":
                for dx, dy, k in ((0, 0, 1), (-1, 1, 0), (1, 1, 0), (0, 1, 1)):
                    if 0 <= hx + dx < W and 0 <= hy + dy < H:
                        cv.px[hy + dy, hx + dx] = cols[k]
                        accent[hy + dy, hx + dx] = True
            elif rng.random() < d.get("head_chance", 1.0):
                for dx, dy, k in ((0, -1, 0), (-1, 0, 0), (1, 0, 0), (0, 1, 0), (0, 0, 1)):
                    if 0 <= hx + dx < W and 0 <= hy + dy < H:
                        cv.px[hy + dy, hx + dx] = cols[min(k, len(cols) - 1)]
                        accent[hy + dy, hx + dx] = True
    return Raw(cv, None, accent)


def draw_thorn(d: dict, pal: Palette, rng) -> Raw:
    W, H = d["size"]
    cx = W // 2
    gr = _ramp(pal, ["green_1", "green_2", "poison_0", "poison_1"])
    cv = Canvas.new(W, H)
    _shadow(cv, pal, cx, 4)
    cents = [(cx, H * 0.55, 3.2, H * 0.43)]
    for side in (-1, 1):
        ay = H * rng.uniform(0.35, 0.6)
        cents.append((cx + side * 5, ay, 2.2, 4.5))
        cents.append((cx + side * 3, ay + 3, 2.6, 1.6))
    mask, height = _blob_union(W, H, cents)
    mask &= np.mgrid[0:H, 0:W][0] < H - 1
    shade_by_normal(cv, mask, gr, height=height, bias=0.05)
    rim = mask & ~(np.roll(mask, 1, 0) & np.roll(mask, -1, 0) & np.roll(mask, 1, 1) & np.roll(mask, -1, 1))
    ys, xs = np.nonzero(rim)
    for i in range(0, len(ys), 3):
        y, x = int(ys[i]), int(xs[i])
        dx = -1 if x < cx else 1
        cv.set(x + dx, y, pal.idx("linen_2"))
    return Raw(cv, None, np.zeros((H, W), dtype=bool))


def draw_log(d: dict, pal: Palette, rng) -> Raw:
    W, H = d["size"]
    wr = _ramp(pal, ["brown_0", "brown_1", "brown_2", "brown_3"])
    cv = Canvas.new(W, H)
    _shadow(cv, pal, W / 2, W * 0.45)
    if d["kind"] == "stump":
        cx = W // 2
        top_y = int(H * 0.45)
        for y in range(top_y, H - 1):
            for x in range(cx - 5, cx + 5):
                cv.set(x, y, wr[2] if x < cx - 2 else (wr[0] if x > cx + 2 else wr[1]))
        m = ellipse_mask(W, H, cx, top_y, 5, 2.5)
        cv.px[m] = pal.idx("brown_4")
        cv.px[ellipse_mask(W, H, cx, top_y, 3, 1.5)] = pal.idx("brown_3")
        cv.set(cx, top_y, wr[1])
        for dx in (-6, 5):
            cv.set(cx + dx, H - 2, wr[1])
        return Raw(cv, None, np.zeros((H, W), dtype=bool))
    y0, y1 = int(H * 0.3), H - 2
    for y in range(y0, y1 + 1):
        t = (y - y0) / max(y1 - y0, 1)
        c = wr[3] if t < 0.2 else (wr[2] if t < 0.55 else (wr[1] if t < 0.85 else wr[0]))
        for x in range(2, W - 4):
            cv.set(x, y, c)
    for _ in range(W // 4):
        x = int(rng.integers(3, W - 5))
        y = int(rng.integers(y0 + 1, y1))
        cv.set(x, y, wr[0]); cv.set(x + 1, y, wr[0])
    ecx, ecy = W - 4, (y0 + y1) / 2
    cv.px[ellipse_mask(W, H, ecx, ecy + 0.5, 2.6, (y1 - y0) / 2 + 0.6)] = pal.idx("brown_4")
    cv.px[ellipse_mask(W, H, ecx, ecy + 0.5, 1.3, (y1 - y0) / 4 + 0.3)] = pal.idx("brown_3")
    if d.get("stub"):
        line(cv, W // 3, y0, W // 3 - 2, y0 - 3, wr[2])
    return Raw(cv, None, np.zeros((H, W), dtype=bool))


def draw_bones(d: dict, pal: Palette, rng) -> Raw:
    W, H = d["size"]
    br = _ramp(pal, ["linen_0", "linen_1", "linen_2", "linen_3"])
    cv = Canvas.new(W, H)
    if d["kind"] == "skull":
        cx, cy = W / 2, H * 0.5
        m = ellipse_mask(W, H, cx, cy, 4.2, 3.6)
        shade_by_normal(cv, m, br, height=sphere_height(W, H, cx, cy, 4.2, 3.6))
        for x in range(int(cx) - 2, int(cx) + 3):                # jaw
            cv.set(x, int(cy + 4), br[1])
        cv.set(int(cx) - 2, int(cy), pal.idx("shade_1")); cv.set(int(cx) + 1, int(cy), pal.idx("shade_1"))
        cv.set(int(cx) - 2, int(cy) + 1, pal.idx("shade_1")); cv.set(int(cx) + 1, int(cy) + 1, pal.idx("shade_1"))
        cv.set(int(cx), int(cy) + 2, pal.idx("shade_2"))
        if d.get("pile"):
            line(cv, 2, H - 2, W - 3, H - 4, br[2]); line(cv, 3, H - 1, W - 4, H - 2, br[1])
        return Raw(cv, None, np.zeros((H, W), dtype=bool))
    for _ in range(d.get("count", 4)):
        x0 = int(rng.integers(2, W - 6))
        y0 = int(rng.integers(3, H - 2))
        L = int(rng.integers(3, 6))
        dy = int(rng.integers(-1, 2))
        line(cv, x0, y0, x0 + L, y0 + dy, br[2])
        for ex, ey in ((x0, y0), (x0 + L, y0 + dy)):
            cv.set(ex, ey - 1, br[3]); cv.set(ex, ey + 1, br[1])
    if d.get("ribs"):
        for i in range(4):
            x = 4 + i * 3
            line(cv, x, H - 8, x + 1, H - 3, br[2])
        line(cv, 3, H - 8, W - 4, H - 8, br[3])
    return Raw(cv, None, np.zeros((H, W), dtype=bool))


def draw_grave(d: dict, pal: Palette, rng) -> Raw:
    W, H = d["size"]
    sr = _ramp(pal, ["shade_2", "shade_3", "shade_4", "shade_5"])
    cv = Canvas.new(W, H)
    _shadow(cv, pal, W / 2, 6)
    ys, xs = np.mgrid[0:H, 0:W]
    cx = W / 2
    shape = d["shape"]
    if shape == "round":
        m = (np.abs(xs + 0.5 - cx) <= 5) & (ys >= 7) & (ys < H - 1) | ellipse_mask(W, H, cx, 8, 5.2, 4.5)
    elif shape == "cross":
        m = ((np.abs(xs + 0.5 - cx) <= 1.5) & (ys >= 2) & (ys < H - 1)) | ((np.abs(ys + 0.5 - 8) <= 1.5) & (np.abs(xs + 0.5 - cx) <= 5.5))
    elif shape == "obelisk":
        m = polygon_mask(W, H, [(cx - 1, 1), (cx + 1, 1), (cx + 3.5, 5), (cx + 3.5, H - 1), (cx - 3.5, H - 1), (cx - 3.5, 5)])
    else:                                                        # slab
        m = (np.abs(xs + 0.5 - cx) <= 6) & (ys >= 10) & (ys < H - 1)
    m &= ys < H - 1
    hgt = np.zeros((H, W))
    hgt[m] = 2.0
    cv.px[m] = sr[1]
    left = m & ~np.roll(m, 1, axis=1)
    right = m & ~np.roll(m, -1, axis=1)
    top = m & ~np.roll(m, 1, axis=0)
    cv.px[right] = sr[0]
    cv.px[left] = sr[2]
    cv.px[top & ~right] = sr[3]
    if shape in ("round", "slab"):                               # carved lines
        y = 10 if shape == "round" else 13
        line(cv, int(cx) - 2, y, int(cx) + 2, y, sr[0])
        line(cv, int(cx) - 2, y + 2, int(cx) + 1, y + 2, sr[0])
    if d.get("moss"):
        n = value_noise(W, H, 4, rng, tileable=False, octaves=1)
        cv.px[m & (n > 0.72) & (ys > H * 0.5)] = pal.idx("green_2")
    return Raw(cv, None, np.zeros((H, W), dtype=bool))


def draw_ripple(d: dict, pal: Palette, rng, k: int) -> Canvas:
    W, H = d["size"]
    cv = Canvas.new(W, H)
    rings = d.get("rings", [(W / 2, H * 0.55)])
    for j, (cx, cy) in enumerate(rings):
        r = 1.5 + ((k + 2 * j) % 4) * 1.6
        outer = ellipse_mask(W, H, cx, cy, r + 0.9, (r + 0.9) * 0.55)
        inner = ellipse_mask(W, H, cx, cy, max(0.3, r - 0.4), max(0.3, (r - 0.4) * 0.55))
        ring = outer & ~inner
        c = pal.idx("cool_6") if (k + 2 * j) % 4 < 2 else pal.idx("cool_4")
        cv.px[ring] = c
    return cv


DRAWERS = {"tree": draw_tree, "pine": draw_tree, "willow": draw_tree, "dead": draw_dead, "mushroom": draw_mushroom,
           "bush": draw_bush, "boulder": draw_boulder, "ore": draw_ore, "plants": draw_plants, "thorn": draw_thorn,
           "log": draw_log, "stump": draw_log, "bones": draw_bones, "skull": draw_bones, "grave": draw_grave}


# ------------------------------------------------------------------------------------------- state operations

def op_cut(cv: Canvas, rng, keep: float | int) -> Canvas:
    """Keeps the bottom rows (keep = rows if int >= 1 else fraction of the opaque height); jagged break."""
    out = cv.copy()
    m = out.mask()
    rows = np.nonzero(m.any(axis=1))[0]
    if len(rows) == 0:
        return out
    top, bot = int(rows.min()), int(rows.max())
    k = int(keep) if isinstance(keep, int) else max(2, int(round((bot - top + 1) * keep)))
    cut_y = bot - k + 1
    out.px[:cut_y, :] = TRANSPARENT
    for x in range(out.w):
        if m[cut_y, x] and rng.random() < 0.45:
            out.px[cut_y, x] = TRANSPARENT
    return out


def op_erode(cv: Canvas, rng, frac: float, passes: int, keep_rows: int = 2) -> Canvas:
    """Removes a random share of the edge pixels, `passes` times (bottom rows stay so the prop keeps its base)."""
    out = cv.copy()
    for _ in range(passes):
        m = out.mask()
        pad = np.pad(m, 1, constant_values=False)
        inner = pad[:-2, 1:-1] & pad[2:, 1:-1] & pad[1:-1, :-2] & pad[1:-1, 2:]
        edge = m & ~inner
        edge[-keep_rows:, :] = False
        kill = edge & (rng.random(m.shape) < frac)
        out.px[kill] = TRANSPARENT
    return out


def op_char(cv: Canvas, pal: Palette, rng, embers: float = 0.04) -> Canvas:
    """Burnt: every tone by brightness rank onto outline/shade_1/shade_2/shade_3, a few ember pixels."""
    out = cv.copy()
    m = out.mask()
    if not m.any():
        return out
    lum = (pal.rgb.astype(np.float64) @ np.array([0.299, 0.587, 0.114]))
    used = sorted({int(v) for v in np.unique(out.px[m])}, key=lambda i: lum[i])
    char = [pal.idx(n) for n in ("outline", "shade_1", "shade_2", "shade_3")]
    lut = {c: char[min(3, int(i * 4 / max(len(used), 1)))] for i, c in enumerate(used)}
    for c, nc in lut.items():
        out.px[cv.px == c] = nc
    ys, xs = np.nonzero(m)
    n = int(len(ys) * embers)
    if n:
        for i in rng.choice(len(ys), size=n, replace=False):
            out.px[ys[i], xs[i]] = pal.idx("fire_1") if rng.random() < 0.6 else pal.idx("fire_2")
    return out


def op_accent(cv: Canvas, accent: np.ndarray, pal: Palette, to: str) -> Canvas:
    """Remaps the accent pixels (ore, berries, petals): `stone` = dull rock tones, `leaf` = green, `clear` = removed."""
    out = cv.copy()
    if to == "clear":
        out.px[accent] = TRANSPARENT
    elif to == "stone":
        out.px[accent] = np.where(np.arange(accent.sum()) % 2 == 0, pal.idx("shade_3"), pal.idx("shade_2"))
    elif to == "leaf":
        out.px[accent] = pal.idx("green_2")
    return out


def apply_ops(raw: Raw, ops: list[tuple], pal: Palette, rng) -> tuple[Canvas, Canvas | None]:
    base, above = raw.base, raw.above
    for op in ops:
        name = op[0]
        if name == "drop_above":
            above = None
        elif name == "cut":
            base = op_cut(base, rng, op[1])
        elif name == "erode":
            base = op_erode(base, rng, op[1], op[2])
            if above is not None:
                above = op_erode(above, rng, op[1], op[2], keep_rows=0)
        elif name == "char":
            base = op_char(base, pal, rng)
            if above is not None:
                above = op_char(above, pal, rng)
        elif name == "accent":
            base = op_accent(base, raw.accent, pal, op[1])
            if above is not None and raw.accent_above is not None:
                above = op_accent(above, raw.accent_above, pal, op[1])
        else:
            raise ValueError(f"unknown state op '{name}'")
    return base, above


# ------------------------------------------------------------------------------------------- finishing

def finish(cv: Canvas, pal: Palette, with_outline: bool = True) -> Canvas:
    out = cv.copy()
    if with_outline:
        outline(out, pal, pal.idx("outline"))
    return out


def crop_base(cv: Canvas, px: int, min_side: int = 8) -> tuple[Canvas, int, int]:
    """Crop to the opaque columns/rows but keep the bottom edge; returns (canvas, ox, oy) with the origin at the base
    point (px, H). Frames are at least min_side px per side (ART_BIBLE category `prop`)."""
    m = cv.mask()
    if not m.any():
        m = np.zeros_like(m)
        m[-1, px] = True
    cols = np.nonzero(m.any(axis=0))[0]
    rows = np.nonzero(m.any(axis=1))[0]
    x0, x1 = min(int(cols.min()), px), max(int(cols.max()) + 1, px + 1)
    y0, y1 = int(rows.min()), cv.h
    while x1 - x0 < min_side:
        if x0 > 0:
            x0 -= 1
        if x1 - x0 < min_side and x1 < cv.w:
            x1 += 1
    while y1 - y0 < min_side and y0 > 0:
        y0 -= 1
    sub = Canvas(x1 - x0, y1 - y0, cv.px[y0:y1, x0:x1].copy(), cv.tint)
    return sub, px - x0, cv.h - y0


def crop_above(cv: Canvas, px: int, base_h: int, min_side: int = 8) -> tuple[Canvas, int, int, int]:
    """Crop the canopy; origin at its bottom edge on the trunk's column. Returns (canvas, ox, oy, offset_y) where
    offset_y = (canopy origin y) - (base point y) <= 0: draw at (x, y + offset_y) with the same x as the base."""
    m = cv.mask()
    cols = np.nonzero(m.any(axis=0))[0]
    rows = np.nonzero(m.any(axis=1))[0]
    x0, x1 = min(int(cols.min()), px), max(int(cols.max()) + 1, px + 1)
    y0, y1 = int(rows.min()), int(rows.max()) + 1
    while y1 - y0 < min_side and y0 > 0:
        y0 -= 1
    while x1 - x0 < min_side and x0 > 0:
        x0 -= 1
    sub = Canvas(x1 - x0, y1 - y0, cv.px[y0:y1, x0:x1].copy(), cv.tint)
    return sub, px - x0, y1 - y0, y1 - base_h
