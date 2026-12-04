"""cc.py — 4-connected component labelling of a boolean grid with NumPy only (Step 10).

Run-length method: runs of True per row, overlaps between runs of neighbouring rows become graph edges, labels are
merged by vectorised min-propagation with pointer jumping, then painted back. Deterministic: label 1 = the component
of the first run in row-major order, labels numbered in order of first appearance.
"""
from __future__ import annotations

import numpy as np


def _runs(mask: np.ndarray):
    h, w = mask.shape
    p = np.zeros((h, w + 2), dtype=np.int8)
    p[:, 1:-1] = mask
    d = np.diff(p, axis=1)
    sr, sc = np.nonzero(d == 1)           # run starts (row, col)
    er, ec = np.nonzero(d == -1)          # run ends (exclusive col)
    return sr, sc, ec


def label(mask: np.ndarray) -> tuple[np.ndarray, int]:
    """Return (labels int32 with 0 = background, count)."""
    mask = np.ascontiguousarray(mask, dtype=bool)
    h, w = mask.shape
    sr, sc, ec = _runs(mask)
    n = sr.size
    out = np.zeros((h, w), dtype=np.int32)
    if n == 0:
        return out, 0
    row_start = np.searchsorted(sr, np.arange(h + 1), side="left")
    ea, eb = [], []
    for r in range(h - 1):
        a0, a1 = row_start[r], row_start[r + 1]
        b0, b1 = row_start[r + 1], row_start[r + 2]
        if a0 == a1 or b0 == b1:
            continue
        s_a, e_a = sc[a0:a1], ec[a0:a1]
        s_b, e_b = sc[b0:b1], ec[b0:b1]
        lo = np.searchsorted(e_a, s_b, side="right")       # first run in a ending after b starts
        hi = np.searchsorted(s_a, e_b, side="left")        # runs in a starting before b ends
        cnt = np.maximum(hi - lo, 0)
        if cnt.sum() == 0:
            continue
        bi = np.repeat(np.arange(b0, b1), cnt)
        offs = np.arange(cnt.sum()) - np.repeat(np.cumsum(cnt) - cnt, cnt)
        ai = np.repeat(lo, cnt) + offs + a0
        ea.append(ai)
        eb.append(bi)
    lab = np.arange(n, dtype=np.int64)
    if ea:
        A = np.concatenate(ea)
        B = np.concatenate(eb)
        while True:
            m = np.minimum(lab[A], lab[B])
            new = lab.copy()
            np.minimum.at(new, A, m)
            np.minimum.at(new, B, m)
            new = new[new]
            new = new[new]
            if np.array_equal(new, lab):
                break
            lab = new
    roots, inv = np.unique(lab, return_inverse=True)        # roots ascending = order of first run
    comp = (inv + 1).astype(np.int32)
    out[mask] = np.repeat(comp, ec - sc)
    return out, int(roots.size)


def sizes(labels: np.ndarray, count: int) -> np.ndarray:
    """Tile count per label (index 0 = background)."""
    return np.bincount(labels.ravel(), minlength=count + 1)
