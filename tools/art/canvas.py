"""canvas.py — indexed canvas and drawing primitives (Step 05). Pillow + NumPy only.

A Canvas holds uint8 palette indices with TRANSPARENT (255) for empty pixels. A *tint* canvas holds indices into
the palette's tint_grey ramp instead (0 = darkest/outline ... last = white = tint at full strength).
Every primitive is deterministic: randomness only comes from a numpy Generator passed in by the caller.
Light comes from the top-left (ART_BIBLE section 3).
"""
from __future__ import annotations

from dataclasses import dataclass

import numpy as np

from palette import Palette

TRANSPARENT = 255

BAYER4 = np.array([[0, 8, 2, 10],
                   [12, 4, 14, 6],
                   [3, 11, 1, 9],
                   [15, 7, 13, 5]], dtype=np.float64)

LIGHT_DIR = np.array([-0.55, -0.65, 0.52])           # top-left, slightly towards the viewer
LIGHT_DIR = LIGHT_DIR / np.linalg.norm(LIGHT_DIR)


@dataclass
class Canvas:
    w: int
    h: int
    px: np.ndarray                     # (h, w) uint8
    tint: bool = False

    @staticmethod
    def new(w: int, h: int, tint: bool = False) -> "Canvas":
        return Canvas(w, h, np.full((h, w), TRANSPARENT, dtype=np.uint8), tint)

    def copy(self) -> "Canvas":
        return Canvas(self.w, self.h, self.px.copy(), self.tint)

    def mask(self) -> np.ndarray:
        return self.px != TRANSPARENT

    def set(self, x: int, y: int, c: int) -> None:
        if 0 <= x < self.w and 0 <= y < self.h:
            self.px[y, x] = c

    def to_rgba(self, pal: Palette) -> np.ndarray:
        out = np.zeros((self.h, self.w, 4), dtype=np.uint8)
        m = self.mask()
        src = pal.tint_grey if self.tint else pal.rgb
        idx = self.px.astype(np.int32)
        if m.any():
            if int(idx[m].max()) >= len(src):
                raise ValueError("canvas index outside its palette")
            out[m, :3] = src[idx[m]]
            out[m, 3] = 255
        return out


# ------------------------------------------------------------------------------------------- shapes

def rect(cv: Canvas, x0: int, y0: int, w: int, h: int, c: int) -> None:
    xa, ya = max(0, x0), max(0, y0)
    xb, yb = min(cv.w, x0 + w), min(cv.h, y0 + h)
    if xa < xb and ya < yb:
        cv.px[ya:yb, xa:xb] = c


def ellipse_mask(w: int, h: int, cx: float, cy: float, rx: float, ry: float) -> np.ndarray:
    """Pixel-centre test: (x+0.5-cx)^2/rx^2 + (y+0.5-cy)^2/ry^2 <= 1."""
    ys, xs = np.mgrid[0:h, 0:w].astype(np.float64)
    rx = max(rx, 0.5)
    ry = max(ry, 0.5)
    return ((xs + 0.5 - cx) / rx) ** 2 + ((ys + 0.5 - cy) / ry) ** 2 <= 1.0


def ellipse(cv: Canvas, cx: float, cy: float, rx: float, ry: float, c: int) -> np.ndarray:
    m = ellipse_mask(cv.w, cv.h, cx, cy, rx, ry)
    cv.px[m] = c
    return m


def line(cv: Canvas, x0: int, y0: int, x1: int, y1: int, c: int) -> None:
    """Bresenham, both ends inclusive."""
    dx, dy = abs(x1 - x0), -abs(y1 - y0)
    sx, sy = (1 if x0 < x1 else -1), (1 if y0 < y1 else -1)
    err = dx + dy
    while True:
        cv.set(x0, y0, c)
        if x0 == x1 and y0 == y1:
            return
        e2 = 2 * err
        if e2 >= dy:
            err += dy
            x0 += sx
        if e2 <= dx:
            err += dx
            y0 += sy


def polygon_mask(w: int, h: int, pts: list[tuple[float, float]]) -> np.ndarray:
    """Even-odd fill at pixel centres."""
    ys, xs = np.mgrid[0:h, 0:w].astype(np.float64)
    px, py = xs + 0.5, ys + 0.5
    inside = np.zeros((h, w), dtype=bool)
    n = len(pts)
    for i in range(n):
        x1, y1 = pts[i]
        x2, y2 = pts[(i + 1) % n]
        if y1 == y2:
            continue
        cond = (py >= min(y1, y2)) & (py < max(y1, y2))
        xint = x1 + (py - y1) * (x2 - x1) / (y2 - y1)
        inside ^= cond & (px < xint)
    return inside


def polygon(cv: Canvas, pts: list[tuple[float, float]], c: int) -> np.ndarray:
    m = polygon_mask(cv.w, cv.h, pts)
    cv.px[m] = c
    return m


def flood_fill(cv: Canvas, x: int, y: int, c: int) -> int:
    """4-connected fill of the region that has the colour at (x, y). Returns pixels filled."""
    if not (0 <= x < cv.w and 0 <= y < cv.h):
        return 0
    target = int(cv.px[y, x])
    if target == c:
        return 0
    stack = [(x, y)]
    n = 0
    while stack:
        px, py = stack.pop()
        if not (0 <= px < cv.w and 0 <= py < cv.h) or int(cv.px[py, px]) != target:
            continue
        cv.px[py, px] = c
        n += 1
        stack.extend(((px + 1, py), (px - 1, py), (px, py + 1), (px, py - 1)))
    return n


def mirror(cv: Canvas) -> Canvas:
    return Canvas(cv.w, cv.h, cv.px[:, ::-1].copy(), cv.tint)


def blit(dst: Canvas, src: Canvas, x0: int, y0: int) -> None:
    """Copies the opaque pixels of src onto dst at (x0, y0)."""
    for sy in range(src.h):
        ty = y0 + sy
        if not 0 <= ty < dst.h:
            continue
        for sx in range(src.w):
            tx = x0 + sx
            v = src.px[sy, sx]
            if v != TRANSPARENT and 0 <= tx < dst.w:
                dst.px[ty, tx] = v


# ------------------------------------------------------------------------------------------- outline

def outline(cv: Canvas, pal: Palette | None = None, colour: int = 0, selective: bool = True) -> None:
    """1-px outline around the opaque pixels (4-neighbourhood, drawn on transparent pixels only).
    Selective: on the lit top/left sides the outline is the neighbour's darker ramp tone, on the shadow sides the
    outline colour. Tint canvases always use tint index 0."""
    m = cv.mask()
    h, w = m.shape
    new = cv.px.copy()
    for y in range(h):
        for x in range(w):
            if m[y, x]:
                continue
            # neighbours: right / below are the *lit side* of this pixel's shape (pixel is above/left of it)
            nb_lit = None
            nb_any = False
            for dx, dy, lit in ((1, 0, True), (0, 1, True), (-1, 0, False), (0, -1, False)):
                nx, ny = x + dx, y + dy
                if 0 <= nx < w and 0 <= ny < h and m[ny, nx]:
                    nb_any = True
                    if lit and nb_lit is None:
                        nb_lit = int(cv.px[ny, nx])
            if not nb_any:
                continue
            if cv.tint:
                new[y, x] = 0
            elif selective and pal is not None and nb_lit is not None and not _touches_shadow(m, x, y):
                new[y, x] = pal.darker(nb_lit)
            else:
                new[y, x] = colour
    cv.px[:] = new


def _touches_shadow(m: np.ndarray, x: int, y: int) -> bool:
    h, w = m.shape
    return (x - 1 >= 0 and m[y, x - 1]) or (y - 1 >= 0 and m[y - 1, x])


# ------------------------------------------------------------------------------------------- shading

def distance_inside(mask: np.ndarray) -> np.ndarray:
    """Chamfer distance (3-4) from each inside pixel to the nearest outside pixel, in pixels."""
    h, w = mask.shape
    big = 10 ** 6
    d = np.where(mask, big, 0).astype(np.int64)
    pad = np.zeros((h + 2, w + 2), dtype=np.int64)
    pad[1:-1, 1:-1] = d
    for y in range(1, h + 1):
        for x in range(1, w + 1):
            if pad[y, x]:
                pad[y, x] = min(pad[y, x], pad[y - 1, x] + 3, pad[y, x - 1] + 3, pad[y - 1, x - 1] + 4, pad[y - 1, x + 1] + 4)
    for y in range(h, 0, -1):
        for x in range(w, 0, -1):
            if pad[y, x]:
                pad[y, x] = min(pad[y, x], pad[y + 1, x] + 3, pad[y, x + 1] + 3, pad[y + 1, x + 1] + 4, pad[y + 1, x - 1] + 4)
    return pad[1:-1, 1:-1].astype(np.float64) / 3.0


def shade_by_normal(cv: Canvas, mask: np.ndarray, ramp: list[int], height: np.ndarray | None = None,
                    bias: float = 0.0, highlight: float = 0.93) -> None:
    """Fills `mask` with a 3-tone ramp + highlight by lighting a height field (default: rounded pillow from the
    distance to the edge). ramp = [dark, mid, light, highlight]; light from the top-left."""
    if not mask.any():
        return
    if height is None:
        d = distance_inside(mask)
        dmax = max(float(d.max()), 1.0)
        t = np.clip(d / dmax, 0, 1)
        height = np.sqrt(1.0 - (1.0 - t) ** 2) * dmax
    gy, gx = np.gradient(height)
    nx, ny, nz = -gx, -gy, np.ones_like(height)
    ln = np.sqrt(nx * nx + ny * ny + nz * nz)
    lam = (nx * LIGHT_DIR[0] + ny * LIGHT_DIR[1] + nz * LIGHT_DIR[2]) / ln + bias
    out = np.full(mask.shape, ramp[1], dtype=np.uint8)
    out[lam < 0.45] = ramp[0]
    out[lam >= 0.78] = ramp[2]
    out[lam >= highlight] = ramp[3]
    cv.px[mask] = out[mask]


def sphere_height(w: int, h: int, cx: float, cy: float, rx: float, ry: float) -> np.ndarray:
    ys, xs = np.mgrid[0:h, 0:w].astype(np.float64)
    u = (xs + 0.5 - cx) / max(rx, 0.5)
    v = (ys + 0.5 - cy) / max(ry, 0.5)
    return np.sqrt(np.clip(1.0 - u * u - v * v, 0, 1)) * max(rx, ry)


def dither(cv: Canvas, mask: np.ndarray, field: np.ndarray, levels: list[int], ox: int = 0, oy: int = 0) -> None:
    """Ordered (Bayer 4x4) dither of a float field in [0, 1] onto len(levels) palette indices."""
    h, w = field.shape
    ys, xs = np.mgrid[0:h, 0:w]
    thr = (BAYER4[(ys + oy) % 4, (xs + ox) % 4] + 0.5) / 16.0
    n = len(levels)
    v = np.clip(field, 0, 1) * (n - 1)
    lvl = np.clip(np.floor(v + thr).astype(np.int64), 0, n - 1)
    lut = np.array(levels, dtype=np.uint8)
    cv.px[mask] = lut[lvl][mask]


def quantize(cv: Canvas, mask: np.ndarray, field: np.ndarray, levels: list[int], cuts: list[float]) -> None:
    """Hard bands (no dither): field < cuts[0] -> levels[0], ... len(cuts) == len(levels) - 1."""
    out = np.full(field.shape, levels[-1], dtype=np.uint8)
    for i in range(len(cuts) - 1, -1, -1):
        out[field < cuts[i]] = levels[i]
    cv.px[mask] = out[mask]


# ------------------------------------------------------------------------------------------- noise

def value_noise(w: int, h: int, cell: int, rng: np.random.Generator, tileable: bool = True, octaves: int = 1) -> np.ndarray:
    """Smooth value noise in [0, 1]. tileable=True wraps the lattice so the result tiles seamlessly when w and h
    are multiples of cell (and of cell / 2^k for the extra octaves)."""
    total = np.zeros((h, w), dtype=np.float64)
    amp_sum = 0.0
    amp = 1.0
    c = cell
    for _ in range(max(1, octaves)):
        c = max(1, c)
        gw, gh = -(-w // c), -(-h // c)
        lat = rng.random((gh + 1, gw + 1))
        if tileable:
            lat[gh, :] = lat[0, :]
            lat[:, gw] = lat[:, 0]
        ys, xs = np.mgrid[0:h, 0:w].astype(np.float64)
        fx, fy = xs / c, ys / c
        x0, y0 = np.floor(fx).astype(np.int64), np.floor(fy).astype(np.int64)
        tx, ty = fx - x0, fy - y0
        tx = tx * tx * (3 - 2 * tx)
        ty = ty * ty * (3 - 2 * ty)
        a = lat[y0, x0]
        b = lat[y0, x0 + 1]
        cc = lat[y0 + 1, x0]
        d = lat[y0 + 1, x0 + 1]
        total += amp * ((a * (1 - tx) + b * tx) * (1 - ty) + (cc * (1 - tx) + d * tx) * ty)
        amp_sum += amp
        amp *= 0.5
        c //= 2
    return total / amp_sum


def recolour(cv: Canvas, src_ramp: list[int], dst_ramp: list[int]) -> Canvas:
    """Ramp remap: every pixel equal to src_ramp[i] becomes dst_ramp[i]."""
    out = cv.copy()
    for s, d in zip(src_ramp, dst_ramp):
        out.px[cv.px == s] = d
    return out
