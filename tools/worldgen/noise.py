"""noise.py — NumPy field helpers for the world generator (Step 10): separable value-noise fBm, bilinear and
nearest resampling (domain warp), box blur, down/upsampling. All float maths in float32, fixed operation order.
"""
from __future__ import annotations

import math

import numpy as np


def _smooth(t: np.ndarray) -> np.ndarray:
    return t * t * (3.0 - 2.0 * t)


def value_noise(h: int, w: int, cell: float, rng: np.random.Generator) -> np.ndarray:
    """One octave of value noise in [-1, 1] (float32), lattice spacing `cell` tiles, random lattice offset."""
    cell = max(2.0, float(cell))
    ly = int(math.ceil(h / cell)) + 3
    lx = int(math.ceil(w / cell)) + 3
    lat = (rng.random((ly, lx), dtype=np.float32) * 2.0 - 1.0).astype(np.float32)
    ox, oy = rng.random(2) * cell
    u = (np.arange(w, dtype=np.float64) + ox) / cell
    v = (np.arange(h, dtype=np.float64) + oy) / cell
    i0 = np.floor(u).astype(np.int64)
    j0 = np.floor(v).astype(np.int64)
    fx = _smooth((u - i0).astype(np.float32))
    fy = _smooth((v - j0).astype(np.float32))
    rows = lat[:, i0] * (1.0 - fx)[None, :] + lat[:, i0 + 1] * fx[None, :]          # (ly, w)
    out = rows[j0, :] * (1.0 - fy)[:, None] + rows[j0 + 1, :] * fy[:, None]          # (h, w)
    return out.astype(np.float32)


def fbm(h: int, w: int, cell: float, octaves: int, persistence: float, rng: np.random.Generator) -> np.ndarray:
    """Fractal sum of value-noise octaves (cell halves per octave), normalised to roughly [-1, 1]."""
    out = np.zeros((h, w), dtype=np.float32)
    amp, total, c = 1.0, 0.0, float(cell)
    for _ in range(int(octaves)):
        out += np.float32(amp) * value_noise(h, w, c, rng)
        total += amp
        amp *= persistence
        c = max(2.0, c / 2.0)
    out /= np.float32(total)
    return out


def to01(a: np.ndarray, spread: float = 0.5) -> np.ndarray:
    """Map fBm ~[-spread, spread] (its typical range) to [0, 1], clipped."""
    return np.clip(a / np.float32(2.0 * spread) + np.float32(0.5), 0.0, 1.0).astype(np.float32)


def rank01(a: np.ndarray) -> np.ndarray:
    """Exact uniform [0, 1) remap by rank (histogram equalisation), so biome thresholds read as area fractions."""
    flat = a.ravel()
    order = np.argsort(flat, kind="stable")
    r = np.empty(flat.size, dtype=np.float32)
    r[order] = np.arange(flat.size, dtype=np.float32) / np.float32(flat.size)
    return r.reshape(a.shape)


def grid_coords(h: int, w: int) -> tuple[np.ndarray, np.ndarray]:
    ys, xs = np.mgrid[0:h, 0:w]
    return xs.astype(np.float32), ys.astype(np.float32)


def bilinear(a: np.ndarray, xs: np.ndarray, ys: np.ndarray) -> np.ndarray:
    """Sample 2-D array a at float coordinates (clamped to the edges)."""
    h, w = a.shape
    xs = np.clip(xs, 0.0, w - 1.001)
    ys = np.clip(ys, 0.0, h - 1.001)
    x0 = xs.astype(np.int64)
    y0 = ys.astype(np.int64)
    fx = (xs - x0).astype(np.float32)
    fy = (ys - y0).astype(np.float32)
    flat = a.ravel()
    i = y0 * w + x0
    top = flat[i] * (1.0 - fx) + flat[i + 1] * fx
    bot = flat[i + w] * (1.0 - fx) + flat[i + w + 1] * fx
    return (top * (1.0 - fy) + bot * fy).astype(np.float32)


def nearest(a: np.ndarray, xs: np.ndarray, ys: np.ndarray) -> np.ndarray:
    h, w = a.shape
    xi = np.clip(np.rint(xs).astype(np.int64), 0, w - 1)
    yi = np.clip(np.rint(ys).astype(np.int64), 0, h - 1)
    return a.ravel()[yi * w + xi]


def _box1(a: np.ndarray, r: int, axis: int) -> np.ndarray:
    pad = [(0, 0), (0, 0)]
    pad[axis] = (r + 1, r)
    p = np.pad(a, pad, mode="edge").astype(np.float64)
    c = np.cumsum(p, axis=axis)
    n = a.shape[axis]
    if axis == 0:
        out = c[2 * r + 1:2 * r + 1 + n, :] - c[0:n, :]
    else:
        out = c[:, 2 * r + 1:2 * r + 1 + n] - c[:, 0:n]
    return (out / (2 * r + 1)).astype(np.float32)


def blur(a: np.ndarray, r: int, passes: int = 3) -> np.ndarray:
    """Separable box blur, `passes` times (≈ gaussian with sigma ≈ r·sqrt(passes/3))."""
    r = int(r)
    out = a.astype(np.float32)
    if r <= 0:
        return out
    for _ in range(passes):
        out = _box1(_box1(out, r, 0), r, 1)
    return out


def downsample_mean(a: np.ndarray, f: int) -> np.ndarray:
    h, w = a.shape
    return a.reshape(h // f, f, w // f, f).mean(axis=(1, 3)).astype(np.float32)


def upsample(a: np.ndarray, f: int) -> np.ndarray:
    """Bilinear upsample of a coarse grid by integer factor f (cell centres aligned)."""
    h, w = a.shape
    xs = (np.arange(w * f, dtype=np.float32) + 0.5) / f - 0.5
    ys = (np.arange(h * f, dtype=np.float32) + 0.5) / f - 0.5
    X, Y = np.meshgrid(xs, ys)
    return bilinear(a, X, Y)
