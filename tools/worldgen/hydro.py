"""hydro.py — hydrology on the coarse (4×) grid for the world generator (Step 10): priority-flood depression filling,
steepest-descent flow, accumulation, river tracing, and full-resolution river rasterisation with fords.
"""
from __future__ import annotations

import heapq
import math

import numpy as np
from PIL import Image, ImageDraw

EPS = 1e-5
# 8 neighbours: (dx, dy, distance)
NB8 = [(1, 0, 1.0), (-1, 0, 1.0), (0, 1, 1.0), (0, -1, 1.0),
       (1, 1, math.sqrt(2)), (-1, 1, math.sqrt(2)), (1, -1, math.sqrt(2)), (-1, -1, math.sqrt(2))]


def priority_flood(hc: np.ndarray, ocean: np.ndarray) -> np.ndarray:
    """Depression-filled heights (+ε per step so every land cell drains). Ocean cells are the outlets."""
    h, w = hc.shape
    W = w + 2
    filled = np.full((h + 2) * W, np.inf, dtype=np.float64)
    base = np.full((h + 2) * W, np.inf, dtype=np.float64)
    base.reshape(h + 2, W)[1:-1, 1:-1] = hc
    closed = np.ones((h + 2) * W, dtype=bool)
    closed.reshape(h + 2, W)[1:-1, 1:-1] = False
    oc = np.zeros((h + 2, W), dtype=bool)
    oc[1:-1, 1:-1] = ocean
    oflat = np.flatnonzero(oc.ravel())
    filled[oflat] = base[oflat]
    closed[oflat] = True
    offs = [dy * W + dx for dx, dy, _ in NB8]
    heap: list[tuple[float, int]] = [(float(filled[i]), int(i)) for i in oflat]
    heapq.heapify(heap)
    if not heap:        # no ocean: drain to the lowest cell
        i = int(np.argmin(base))
        filled[i] = base[i]
        closed[i] = True
        heap = [(float(base[i]), i)]
    fl = filled
    bs = base
    cl = closed
    pop = heapq.heappop
    push = heapq.heappush
    while heap:
        z, i = pop(heap)
        zn = z + EPS
        for o in offs:
            n = i + o
            if cl[n]:
                continue
            cl[n] = True
            b = bs[n]
            v = b if b > zn else zn
            fl[n] = v
            push(heap, (v, n))
    return filled.reshape(h + 2, W)[1:-1, 1:-1].copy()


def flow_down(filled: np.ndarray, ocean: np.ndarray) -> np.ndarray:
    """Index (flat) of the steepest-descent neighbour per cell; -1 for ocean / no lower neighbour."""
    h, w = filled.shape
    P = np.pad(filled, 1, mode="constant", constant_values=np.inf)
    best = np.zeros((h, w), dtype=np.float64)
    arg = np.full((h, w), -1, dtype=np.int64)
    ys, xs = np.mgrid[0:h, 0:w]
    for dx, dy, dist in NB8:
        nb = P[1 + dy:1 + dy + h, 1 + dx:1 + dx + w]
        drop = (filled - nb) / dist
        better = drop > best
        best = np.where(better, drop, best)
        arg = np.where(better, (ys + dy) * w + (xs + dx), arg)
    arg[ocean] = -1
    return arg.ravel()


def accumulate(filled: np.ndarray, down: np.ndarray) -> np.ndarray:
    order = np.argsort(-filled.ravel(), kind="stable")
    acc = np.ones(filled.size, dtype=np.float64)
    dn = down
    for i in order.tolist():
        d = dn[i]
        if d >= 0:
            acc[d] += acc[i]
    return acc.reshape(filled.shape)


def trace_rivers(cfg: dict, f: int, hc: np.ndarray, mc: np.ndarray, allow: np.ndarray, water_c: np.ndarray,
                 down: np.ndarray, rng: np.random.Generator, margin_c: int) -> list[dict]:
    """Pick sources (high, wet, river-allowed coarse cells), follow `down` until water or another river."""
    h, w = hc.shape
    cand = (hc > cfg["source_h_min"]) & (mc > cfg["source_m_min"]) & allow & ~water_c
    cand[:margin_c, :] = False
    cand[-margin_c:, :] = False
    cand[:, :margin_c] = False
    cand[:, -margin_c:] = False
    idx = np.flatnonzero(cand.ravel())
    if idx.size == 0:
        return []
    score = hc.ravel()[idx] * mc.ravel()[idx] * rng.random(idx.size)
    order = idx[np.argsort(-score, kind="stable")]
    occupied = np.full(h * w, -1, dtype=np.int64)            # river id per coarse cell
    rlen = np.zeros(h * w, dtype=np.int64)                   # upstream river length (coarse steps)
    spacing_c = cfg["spacing"] / f
    min_steps = int(math.ceil(cfg["min_length"] / f))
    rivers: list[dict] = []
    sources: list[tuple[int, int]] = []
    wflat = water_c.ravel()
    tries = 0
    for s in order.tolist():
        if len(rivers) >= cfg["count"] or tries > 4000:
            break
        tries += 1
        sy, sx = divmod(s, w)
        if any((sx - qx) ** 2 + (sy - qy) ** 2 < spacing_c ** 2 for qx, qy in sources):
            continue
        path = [s]
        end = "none"
        cur = s
        seen = {s}
        while True:
            d = int(down[cur])
            if d < 0:
                end = "none"            # no lower neighbour on land (cannot happen after the ε fill)
                break
            if wflat[d]:
                path.append(d)
                end = "water"
                break
            if occupied[d] >= 0:
                path.append(d)
                end = "river"
                break
            if d in seen:
                end = "none"
                break
            seen.add(d)
            path.append(d)
            cur = d
        if end == "none" or len(path) < min_steps:
            continue
        rid = len(rivers)
        join = -1
        body = path[:-1] if end in ("river", "water") else path
        for k, c in enumerate(body):
            occupied[c] = rid
            rlen[c] = max(rlen[c], k + 1)
        if end == "river":
            join = int(occupied[path[-1]])
            add = len(body)
            c = path[-1]
            guard = 0
            while c >= 0 and not wflat[c] and guard < h * w:
                rlen[c] += add
                d = int(down[c])
                c = d
                guard += 1
        sources.append((sx, sy))
        rivers.append({"id": rid, "cells": path, "end": end, "join": join})
    for r in rivers:
        r["lens"] = [int(rlen[c]) if occupied[c] >= 0 else 0 for c in r["cells"]]
    return rivers


def _chaikin(pts: np.ndarray, n: int) -> np.ndarray:
    for _ in range(n):
        if len(pts) < 3:
            return pts
        q = 0.75 * pts[:-1] + 0.25 * pts[1:]
        r = 0.25 * pts[:-1] + 0.75 * pts[1:]
        mid = np.empty((2 * len(q), pts.shape[1]), dtype=np.float64)
        mid[0::2] = q
        mid[1::2] = r
        pts = np.vstack([pts[:1], mid, pts[-1:]])
    return pts


def rasterise_rivers(rivers: list[dict], cfg: dict, f: int, wc: int, size: int,
                     rng: np.random.Generator) -> tuple[np.ndarray, np.ndarray, list[dict]]:
    """Draw rivers at full resolution. Returns (river mask, ford mask, river meta list)."""
    img = Image.new("L", (size, size), 0)
    dr = ImageDraw.Draw(img)
    fords = np.zeros((size, size), dtype=bool)
    metas = []
    for r in rivers:
        cells = np.array(r["cells"], dtype=np.int64)
        cy, cx = np.divmod(cells, wc)
        pts = np.stack([cx * f + f / 2.0, cy * f + f / 2.0], axis=1).astype(np.float64)
        jit = rng.normal(0.0, cfg["jitter"], size=pts.shape)
        jit[0] = 0
        jit[-1] = 0
        pts = pts + jit
        lens = np.array(r["lens"], dtype=np.float64) * f
        pts = _chaikin(pts, 2)
        lens = np.interp(np.linspace(0, 1, len(pts)), np.linspace(0, 1, len(lens)), lens)
        widths = 1 + (lens >= cfg["width2_after"]).astype(int) + (lens >= cfg["width3_after"]).astype(int)
        # dense resampling at ~1 tile for fords and stats
        seg = np.hypot(np.diff(pts[:, 0]), np.diff(pts[:, 1]))
        total = float(seg.sum())
        for k in range(len(pts) - 1):
            wdt = int(widths[k])
            x0, y0 = pts[k]
            x1, y1 = pts[k + 1]
            dr.line([(x0, y0), (x1, y1)], fill=255, width=wdt)
            if wdt > 1:
                rad = wdt / 2.0
                dr.ellipse([x1 - rad, y1 - rad, x1 + rad - 1, y1 + rad - 1], fill=255)
        # fords along the polyline
        cum = np.concatenate([[0.0], np.cumsum(seg)])
        ford_pts = []
        nxt = cfg["ford_spacing"] * (0.5 + 0.4 * rng.random())
        while nxt < total - 4:
            k = int(np.searchsorted(cum, nxt) - 1)
            k = max(0, min(k, len(seg) - 1))
            t = (nxt - cum[k]) / seg[k] if seg[k] > 0 else 0.0
            fx = pts[k, 0] + (pts[k + 1, 0] - pts[k, 0]) * t
            fy = pts[k, 1] + (pts[k + 1, 1] - pts[k, 1]) * t
            ford_pts.append((float(fx), float(fy), int(widths[k])))
            nxt += cfg["ford_spacing"] - 4.0 * rng.random()
        half = cfg["ford_len"]
        for fx, fy, wdt in ford_pts:
            rad = wdt / 2.0 + half
            x0, x1 = int(max(0, math.floor(fx - rad))), int(min(size - 1, math.ceil(fx + rad)))
            y0, y1 = int(max(0, math.floor(fy - rad))), int(min(size - 1, math.ceil(fy + rad)))
            yy, xx = np.mgrid[y0:y1 + 1, x0:x1 + 1]
            fords[y0:y1 + 1, x0:x1 + 1] |= (xx + 0.5 - fx) ** 2 + (yy + 0.5 - fy) ** 2 <= rad * rad
        step = max(1, len(pts) // 64)
        keep = list(range(0, len(pts), step))
        if keep[-1] != len(pts) - 1:
            keep.append(len(pts) - 1)
        metas.append({
            "id": f"river_{r['id'] + 1:02d}",
            "length": int(round(total)),
            "width_max": int(widths.max()),
            "mouth": {"sea": "sea", "water": "water", "river": "river"}[r["end"]],
            "joins": f"river_{r['join'] + 1:02d}" if r["join"] >= 0 else "",
            "points": [[int(round(pts[i, 0])), int(round(pts[i, 1]))] for i in keep],
            "fords": [[int(round(x)), int(round(y))] for x, y, _ in ford_pts],
        })
    mask = np.asarray(img) > 0
    mask = fix_diagonals(mask)
    return mask, fords & mask, metas


def fix_diagonals(mask: np.ndarray) -> np.ndarray:
    """Make a thin mask 4-connected: where two cells touch only by a corner, fill one side cell."""
    m = mask.copy()
    a = m[:-1, :-1]
    b = m[1:, 1:]
    c = m[:-1, 1:]
    d = m[1:, :-1]
    gap1 = a & b & ~c & ~d          # \ diagonal
    m[:-1, 1:] |= gap1
    a = m[:-1, 1:]
    b = m[1:, :-1]
    c = m[:-1, :-1]
    d = m[1:, 1:]
    gap2 = a & b & ~c & ~d          # / diagonal
    m[:-1, :-1] |= gap2
    return m
