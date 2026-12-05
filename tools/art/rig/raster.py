"""raster.py — no-AA rasterisation, shading and outlines for rig parts (Step 14).

Every shape is sampled on an SS x SS grid per pixel and majority-voted down (coverage >= 1/2), so rotated parts
never produce partial alpha. cleanup() removes orphan pixels (no 8-neighbour) and fills 1-px holes. Shading works on
one part's mask with tone indices 0..3 (dark, mid, light, highlight) that the caller maps onto a ramp; light from the
top-left (ART_BIBLE section 3). All functions are pure NumPy, deterministic.
"""
from __future__ import annotations

import math

import numpy as np

SS = 8
TONE = {"d": 0, "m": 1, "l": 2, "h": 3}
LIGHT = np.array([-0.55, -0.65, 0.52])
LIGHT = LIGHT / np.linalg.norm(LIGHT)


class Grid:
    """Sample grid of one frame: world coordinates of the SS x SS sub-samples and of the pixel centres."""

    def __init__(self, w: int, h: int, ox: int, oy: int) -> None:
        self.w, self.h, self.ox, self.oy = w, h, ox, oy
        sub = (np.arange(SS) + 0.5) / SS
        xs = (np.arange(w)[:, None] + sub[None, :]).reshape(-1) - ox
        ys = (np.arange(h)[:, None] + sub[None, :]).reshape(-1) - oy
        self.sx, self.sy = np.meshgrid(xs, ys)          # (h*SS, w*SS)
        self.cx, self.cy = np.meshgrid(np.arange(w) + 0.5 - ox, np.arange(h) + 0.5 - oy)

    def vote(self, samples: np.ndarray) -> np.ndarray:
        cov = samples.reshape(self.h, SS, self.w, SS).sum(axis=(1, 3))
        return cov * 2 >= SS * SS

    def to_px(self, x: float, y: float) -> tuple[int, int]:
        return int(math.floor(x + self.ox)), int(math.floor(y + self.oy))


# ------------------------------------------------------------------------------------------- shapes

def ellipse(g: Grid, cx: float, cy: float, rx: float, ry: float, ang: float = 0.0) -> np.ndarray:
    dx, dy = g.sx - cx, g.sy - cy
    if ang:
        c, s = math.cos(-ang), math.sin(-ang)
        dx, dy = dx * c - dy * s, dx * s + dy * c
    return g.vote((dx / max(rx, 0.25)) ** 2 + (dy / max(ry, 0.25)) ** 2 <= 1.0)


def capsule(g: Grid, ax: float, ay: float, bx: float, by: float, ra: float, rb: float | None = None) -> np.ndarray:
    """Segment a-b swept by a radius that goes linearly from ra to rb (tapered limbs)."""
    rb = ra if rb is None else rb
    vx, vy = bx - ax, by - ay
    ll = vx * vx + vy * vy
    if ll <= 1e-12:
        return g.vote((g.sx - ax) ** 2 + (g.sy - ay) ** 2 <= ra * ra)
    t = np.clip(((g.sx - ax) * vx + (g.sy - ay) * vy) / ll, 0.0, 1.0)
    qx, qy = ax + t * vx, ay + t * vy
    r = ra + (rb - ra) * t
    return g.vote((g.sx - qx) ** 2 + (g.sy - qy) ** 2 <= r * r)


def poly(g: Grid, pts: list[tuple[float, float]]) -> np.ndarray:
    """Even-odd polygon fill on the sub-sample grid."""
    inside = np.zeros(g.sx.shape, dtype=bool)
    n = len(pts)
    for i in range(n):
        x1, y1 = pts[i]
        x2, y2 = pts[(i + 1) % n]
        if y1 == y2:
            continue
        cond = (g.sy >= min(y1, y2)) & (g.sy < max(y1, y2))
        xint = x1 + (g.sy - y1) * (x2 - x1) / (y2 - y1)
        inside ^= cond & (g.sx < xint)
    return g.vote(inside)


def line(g: Grid, ax: float, ay: float, bx: float, by: float) -> np.ndarray:
    """1-px Bresenham line between the pixels that contain a and b (no AA by construction)."""
    m = np.zeros((g.h, g.w), dtype=bool)
    x0, y0 = g.to_px(ax, ay)
    x1, y1 = g.to_px(bx, by)
    dx, dy = abs(x1 - x0), -abs(y1 - y0)
    sx, sy = (1 if x0 < x1 else -1), (1 if y0 < y1 else -1)
    err = dx + dy
    while True:
        if 0 <= x0 < g.w and 0 <= y0 < g.h:
            m[y0, x0] = True
        if x0 == x1 and y0 == y1:
            break
        e2 = 2 * err
        if e2 >= dy:
            err += dy
            x0 += sx
        if e2 <= dx:
            err += dx
            y0 += sy
    return m


def template(g: Grid, rows: list[str], jx: float, jy: float, ax: int, ay: int, ang: float = 0.0,
             flip: bool = False) -> tuple[np.ndarray, np.ndarray]:
    """Small pixel template (chars: '.' empty, ',' empty and kept clear of outlines (tone -3), d/m/l/h tones,
    'o' = outline tone -1). Template pixel (ax, ay) sits
    on the joint's pixel. Unrotated: exact copy. Rotated: nearest sampling at SS x SS, majority vote on coverage,
    tone = most common tone among the covering samples. Returns (mask, tones) with tones in -1..3."""
    th, tw = len(rows), max(len(r) for r in rows)
    lut = {".": -2, " ": -2, ",": -3, "o": -1, "d": 0, "m": 1, "l": 2, "h": 3}
    t = np.full((th, tw), -2, dtype=np.int8)
    for y, r in enumerate(rows):
        for x, ch in enumerate(r):
            if ch not in lut:
                raise ValueError(f"template char '{ch}' (use . o d m l h)")
            t[y, x] = lut[ch]
    if flip:
        t = t[:, ::-1]
        ax = tw - 1 - ax
    mask = np.zeros((g.h, g.w), dtype=bool)
    tones = np.full((g.h, g.w), -2, dtype=np.int8)
    if not ang:
        px0, py0 = g.to_px(jx, jy)
        for y in range(th):
            for x in range(tw):
                v = t[y, x]
                tx, ty = px0 + x - ax, py0 + y - ay
                if v != -2 and 0 <= tx < g.w and 0 <= ty < g.h:
                    mask[ty, tx] = v != -3          # ',' = transparent and kept clear of outlines
                    tones[ty, tx] = v
        return mask, tones
    # rotated: inverse-map every sub-sample into template space (template pixel (ax, ay) centre on the joint pixel)
    pcx, pcy = math.floor(jx) + 0.5, math.floor(jy) + 0.5
    c, s = math.cos(-ang), math.sin(-ang)
    dx, dy = g.sx - pcx, g.sy - pcy
    ux = dx * c - dy * s + ax + 0.5
    uy = dx * s + dy * c + ay + 0.5
    ix, iy = np.floor(ux).astype(np.int64), np.floor(uy).astype(np.int64)
    t = np.where(t == -3, -2, t).astype(np.int8)     # rotated templates: ',' behaves like '.'
    ok = (ix >= 0) & (ix < tw) & (iy >= 0) & (iy < th)
    samp = np.full(ix.shape, -2, dtype=np.int8)
    samp[ok] = t[iy[ok], ix[ok]]
    on = samp != -2
    mask = g.vote(on)
    blk = samp.reshape(g.h, SS, g.w, SS).transpose(0, 2, 1, 3).reshape(g.h, g.w, SS * SS)
    vals = np.array([-1, 0, 1, 2, 3], dtype=np.int8)
    counts = np.stack([(blk == tv).sum(axis=2) for tv in vals], axis=-1)
    tones = np.where(mask, vals[np.argmax(counts, axis=-1)], -2).astype(np.int8)
    return mask, tones


# ------------------------------------------------------------------------------------------- cleanup

def _shift(m: np.ndarray, dx: int, dy: int) -> np.ndarray:
    """out[y, x] = m[y + dy, x + dx] (False outside)."""
    h, w = m.shape
    out = np.zeros_like(m)
    ys0, ys1 = max(0, -dy), min(h, h - dy)
    xs0, xs1 = max(0, -dx), min(w, w - dx)
    if ys0 < ys1 and xs0 < xs1:
        out[ys0:ys1, xs0:xs1] = m[ys0 + dy:ys1 + dy, xs0 + dx:xs1 + dx]
    return out


N4 = ((1, 0), (0, 1), (-1, 0), (0, -1))
N8 = N4 + ((1, 1), (-1, 1), (1, -1), (-1, -1))


def neighbours(m: np.ndarray, dirs=N8) -> np.ndarray:
    cnt = np.zeros(m.shape, dtype=np.int32)
    for dx, dy in dirs:
        cnt += _shift(m, dx, dy)
    return cnt


def cleanup(m: np.ndarray, keep_small: int = 2) -> np.ndarray:
    """Removes orphan pixels (no 8-neighbour) unless the whole mask is tiny, fills 1-px holes (4 neighbours set)."""
    if int(m.sum()) <= keep_small:
        return m
    out = m & (neighbours(m) > 0)
    hole = ~out & (neighbours(out, N4) == 4)
    return out | hole


def orphans(m: np.ndarray) -> np.ndarray:
    return m & (neighbours(m) == 0)


# ------------------------------------------------------------------------------------------- shading

def chamfer(m: np.ndarray) -> np.ndarray:
    """Chessboard distance from each inside pixel to the outside (1 = edge pixel)."""
    d = np.zeros(m.shape, dtype=np.float64)
    cur = m.copy()
    k = 0
    while cur.any():
        k += 1
        d[cur] = k
        cur = cur & (neighbours(cur, N8) == 8)
    return d


def shade(m: np.ndarray, mode: str = "pillow", tone: str = "m", bias: float = 0.0) -> np.ndarray:
    """Tone indices (0 dark .. 3 highlight) for the pixels of one part. Modes:
    pillow  rounded height from the distance to the edge, lit from the top-left (default); bias brightens (+) or
            darkens (-) the whole part
    cyl     horizontal cylinder: per row, left third light, right third dark (limbs, sleeves, robes)
    vcyl    vertical cylinder: per column, top third light, bottom third dark (horizontal limbs)
    flat    one tone (`tone`)"""
    out = np.full(m.shape, TONE.get(tone, 1), dtype=np.int8)
    if not m.any() or mode == "flat":
        return out
    if mode in ("cyl", "vcyl"):
        mm = m if mode == "cyl" else m.T
        res = np.full(mm.shape, 1, dtype=np.int8)
        for y in range(mm.shape[0]):
            xs = np.nonzero(mm[y])[0]
            if len(xs) == 0:
                continue
            # runs in this row
            runs = np.split(xs, np.nonzero(np.diff(xs) > 1)[0] + 1)
            for r in runs:
                n = len(r)
                if n == 1:
                    res[y, r[0]] = 1
                elif n == 2:
                    res[y, r[0]], res[y, r[1]] = 2, 1
                else:
                    for i, x in enumerate(r):
                        t = (i + 0.5) / n
                        res[y, x] = 2 if t < 0.34 else (0 if t > 0.75 else 1)
        return res if mode == "cyl" else res.T
    d = chamfer(m)
    dmax = max(float(d.max()), 1.0)
    t = np.clip(d / dmax, 0, 1)
    height = np.sqrt(1.0 - (1.0 - t) ** 2) * dmax
    gy, gx = np.gradient(height)
    nx, ny, nz = -gx, -gy, np.ones_like(height)
    ln = np.sqrt(nx * nx + ny * ny + nz * nz)
    lam = (nx * LIGHT[0] + ny * LIGHT[1] + nz * LIGHT[2]) / ln + bias
    out[:] = 1
    out[lam < 0.45] = 0
    out[lam >= 0.78] = 2
    out[lam >= 0.93] = 3
    return out


# ------------------------------------------------------------------------------------------- outline

def outline_pixels(m: np.ndarray) -> tuple[np.ndarray, np.ndarray]:
    """Transparent pixels 4-adjacent to the mask, split into (lit side, shadow side). A pixel is on the lit
    (top/left) side when it touches the shape only from its right or below."""
    r, d, l, u = _shift(m, 1, 0), _shift(m, 0, 1), _shift(m, -1, 0), _shift(m, 0, -1)
    cand = ~m & (r | d | l | u)
    lit = cand & ~(l | u)
    return lit, cand & ~lit
