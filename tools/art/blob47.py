"""blob47.py — blob-47 autotile maths (Step 07). Pure functions, NumPy only; no palette, no drawing.

Contract (docs/systems/terrain_art.md): 8-bit neighbour mask N=1, NE=2, E=4, SE=8, S=16, SW=32, W=64, NW=128.
A corner bit counts only when both edge bits beside it are set (reduce()). The 47 distinct reduced masks, sorted
ascending, are the tile indices 0..46 (index 0 = mask 0 = "draw nothing").

Every overlay shape is assembled from ONE quadrant definition: a function q(sh, sv, c) -> 8x8 array giving the
north-east quadrant for "horizontal edge set", "vertical edge set" and "corner set", in local coordinates
(u = distance from the vertical tile border, v = distance from the horizontal tile border). The other three quadrants
are mirror images, so all 47 shapes share their borders by construction. border_report() proves it.
"""
from __future__ import annotations

from typing import Callable

import numpy as np

N, NE, E, SE, S, SW, W, NW = 1, 2, 4, 8, 16, 32, 64, 128
BITS = {"N": N, "NE": NE, "E": E, "SE": SE, "S": S, "SW": SW, "W": W, "NW": NW}
# (dx, dy) of each bit's neighbour; y grows downwards
OFFSETS = {N: (0, -1), NE: (1, -1), E: (1, 0), SE: (1, 1), S: (0, 1), SW: (-1, 1), W: (-1, 0), NW: (-1, -1)}
# corner bit -> its two edge bits
CORNERS = {NE: (N, E), SE: (S, E), SW: (S, W), NW: (N, W)}

TRANSPARENT = 255
HALF = 8


def reduce(mask: int) -> int:
    """Drops each corner bit whose two adjacent edge bits are not both set."""
    m = mask & 0xFF
    for c, (a, b) in CORNERS.items():
        if (m & c) and not ((m & a) and (m & b)):
            m &= ~c
    return m


def tile_masks() -> list[int]:
    """The 47 distinct reduced masks, ascending (index = tile number)."""
    return sorted({reduce(m) for m in range(256)})


def mask_to_tile() -> list[int]:
    """256 raw masks -> tile index 0..46."""
    order = {m: i for i, m in enumerate(tile_masks())}
    return [order[reduce(m)] for m in range(256)]


def mask_of(neigh: Callable[[int, int], bool]) -> int:
    """Raw mask from a predicate neigh(dx, dy) -> 'this neighbour is the overlay terrain'."""
    m = 0
    for bit, (dx, dy) in OFFSETS.items():
        if neigh(dx, dy):
            m |= bit
    return m


# ------------------------------------------------------------------------------------------- assembly

# quadrant -> (horizontal edge bit, vertical edge bit, corner bit, flip_x, flip_y)
# the canonical quadrant is NE: u = 15 - x (from the east border), v = y (from the north border)
QUADRANTS = {
    "NE": (N, E, NE, False, False),
    "NW": (N, W, NW, True, False),
    "SE": (S, E, SE, False, True),
    "SW": (S, W, SW, True, True),
}


def local_uv() -> tuple[np.ndarray, np.ndarray]:
    """(u, v) grids of the canonical NE quadrant in *array* layout [row, col] for rows y=0..7, cols x=8..15."""
    ys, xs = np.mgrid[0:HALF, HALF:2 * HALF]
    return 15 - xs, ys


def assemble(mask: int, quadrant: Callable[[bool, bool, bool], np.ndarray]) -> np.ndarray:
    """16x16 array from the quadrant definition. quadrant(sh, sv, c) returns the NE quadrant as an 8x8 array laid
    out like tile rows 0..7, cols 8..15 (any dtype); the others are mirrored copies."""
    m = reduce(mask)
    q0 = quadrant(False, False, False)
    out = np.empty((16, 16), dtype=q0.dtype)
    for name, (hb, vb, cb, fx, fy) in QUADRANTS.items():
        q = quadrant(bool(m & hb), bool(m & vb), bool(m & cb))
        if fx:
            q = q[:, ::-1]
        if fy:
            q = q[::-1, :]
        r0 = HALF if fy else 0
        c0 = 0 if fx else HALF
        out[r0:r0 + HALF, c0:c0 + HALF] = q
    return out


# ------------------------------------------------------------------------------------------- checks

def completeness_errors(shapes: list[np.ndarray]) -> list[str]:
    """47 shapes, all distinct (compared by opacity)."""
    errs = []
    if len(shapes) != 47:
        errs.append(f"expected 47 shapes, got {len(shapes)}")
    seen: dict[bytes, int] = {}
    for i, s in enumerate(shapes):
        b = np.ascontiguousarray(s.astype(bool)).tobytes()
        if b in seen:
            errs.append(f"shape {i} is identical to shape {seen[b]}")
        else:
            seen[b] = i
    return errs


def border_report(opaque: list[np.ndarray], limit: int = 20) -> list[str]:
    """Border consistency of an overlay set (opaque[i] = bool 16x16 of tile i).

    Enumerates every 3x4 / 4x3 neighbourhood of two adjacent lower tiles A, B (both not the overlay terrain) and the
    10 surrounding cells, so only masks that can really meet are compared ("compatible pairs"):
      1. an edge bit makes that whole tile border opaque (the overlay meets the higher tile's base without a gap);
      2. on the shared border of A and B, each half must have identical opacity on both sides when the edge that
         runs along that half has the same state for A and B (continuous band, no step, no square gap).
    Returns error lines (empty = consistent)."""
    m2t = mask_to_tile()
    errs: list[str] = []
    for i, op in enumerate(opaque):
        m = tile_masks()[i]
        for bit, sl in ((N, (0, slice(None))), (S, (15, slice(None))), (W, (slice(None), 0)), (E, (slice(None), 15))):
            if (m & bit) and not op[sl].all():
                errs.append(f"tile {i} (mask {m}): edge bit {bit} set but that border is not fully opaque")
    seen = set()
    # horizontal pairs: grid 4 wide x 3 high, A=(1,1), B=(2,1)
    for horizontal in (True, False):
        gw, gh = (4, 3) if horizontal else (3, 4)
        a_pos, b_pos = ((1, 1), (2, 1)) if horizontal else ((1, 1), (1, 2))
        cells = [(x, y) for y in range(gh) for x in range(gw) if (x, y) not in (a_pos, b_pos)]
        for bits in range(1 << len(cells)):
            on = {c for k, c in enumerate(cells) if bits >> k & 1}

            def mk(p):
                return mask_of(lambda dx, dy: (p[0] + dx, p[1] + dy) in on)
            ma, mb = mk(a_pos), mk(b_pos)
            key = (horizontal, reduce(ma), reduce(mb))
            if key in seen:
                continue
            seen.add(key)
            ta, tb = m2t[ma], m2t[mb]
            A, B = opaque[ta], opaque[tb]
            ra, rb = reduce(ma), reduce(mb)
            if horizontal:      # A west of B: A col 15 vs B col 0; halves follow N (rows 0-7) and S (rows 8-15)
                halves = ((N, slice(0, 8)), (S, slice(8, 16)))
                for bit, rows in halves:
                    if bool(ra & bit) == bool(rb & bit) and not np.array_equal(A[rows, 15], B[rows, 0]):
                        errs.append(f"horizontal seam: tile {ta} (mask {ra}) | tile {tb} (mask {rb}) differ on rows {rows.start}-{rows.stop - 1}")
            else:               # A north of B: A row 15 vs B row 0; halves follow W (cols 0-7) and E (cols 8-15)
                halves = ((W, slice(0, 8)), (E, slice(8, 16)))
                for bit, cols in halves:
                    if bool(ra & bit) == bool(rb & bit) and not np.array_equal(A[15, cols], B[0, cols]):
                        errs.append(f"vertical seam: tile {ta} (mask {ra}) over tile {tb} (mask {rb}) differ on cols {cols.start}-{cols.stop - 1}")
            if len(errs) >= limit:
                return errs
    return errs


if __name__ == "__main__":
    t = mask_to_tile()
    print(f"blob47: {len(set(t))} distinct tiles; E+S -> mask {reduce(E | S)} (tile {t[E | S]}), "
          f"E+S+SE -> {reduce(E | S | SE)}, S+SE -> {reduce(S | SE)}")
