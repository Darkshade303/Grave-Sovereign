"""tile_render.py — reference terrain compositor (Step 07). Python mirror of the blend rules Step 08 implements in
GML (docs/systems/terrain_art.md "Draw rules"); used by the previews and the selftests. Works on RGBA frames read
back from the built atlas pages, so previews show exactly what the game will draw.

Per cell, in this order:
  1. base variant: weighted pick by a position hash (Step 08 uses its own hash; any stable pick is valid);
  2. foam (only on shallow_water): mask of neighbours in FOAM.neighbours, tile mask_to_tile[mask], frame = phase;
  3. for each higher-priority terrain H among the 8 neighbours, ascending priority: mask = neighbours whose terrain
     has priority >= H (Step 08 rule, same as the GML renderer); tile = mask_to_tile[mask]; tile 0 draws nothing.
Animated terrains (frames > 1) use frame `phase` = floor(time * fps) mod 4 for both base and overlay.
"""
from __future__ import annotations

import numpy as np

import blob47
import core_ref

M2T = blob47.mask_to_tile()


def frames_rgba(built) -> dict[str, np.ndarray]:
    """key -> RGBA array from a BuiltSet's manifest + page arrays."""
    out = {}
    for fr in built.manifest["frames"]:
        arr = built.pages[fr["page"]][fr["y"]:fr["y"] + fr["h"], fr["x"]:fr["x"] + fr["w"]]
        if fr.get("flip"):
            arr = arr[:, ::-1]
        out[fr["key"]] = (arr, (fr["ox"], fr["oy"]))
    return out


def _over(dst: np.ndarray, src: np.ndarray, x: int, y: int) -> None:
    h, w = src.shape[:2]
    x0, y0 = max(0, x), max(0, y)
    x1, y1 = min(dst.shape[1], x + w), min(dst.shape[0], y + h)
    if x0 >= x1 or y0 >= y1:
        return
    s = src[y0 - y:y1 - y, x0 - x:x1 - x]
    m = s[:, :, 3] == 255
    d = dst[y0:y1, x0:x1]
    d[m] = s[m]


def pick_variant(weights: list[float], x: int, y: int, salt: int = 0) -> int:
    r = core_ref.rng_hash(x & 0xFFFFFFFF, y & 0xFFFFFFFF, salt) / 4294967296.0
    acc = 0.0
    for i, w in enumerate(weights):
        acc += w
        if r < acc:
            return i
    return len(weights) - 1


def render(grid: list[list[str]], fr: dict, tiles: dict, phase: int = 0, salt: int = 0,
           variants: list[list[int]] | None = None) -> np.ndarray:
    """grid[y][x] = terrain id. Neighbours outside the grid repeat the nearest cell. Returns RGBA."""
    terr = tiles["terrains"]
    keys = tiles["keys"]
    prio = {t: i for i, t in enumerate(tiles["blend_priority"])}
    foam = tiles["foam"]
    H, W = len(grid), len(grid[0])
    out = np.zeros((H * 16, W * 16, 4), dtype=np.uint8)

    def at(x, y):
        return grid[min(max(y, 0), H - 1)][min(max(x, 0), W - 1)]

    def key(pattern, tid, n_frames, **kw):
        k = pattern.replace("{id}", tid)
        for a, b in kw.items():
            k = k.replace("{" + a + "}", str(b))
        return k

    for y in range(H):
        for x in range(W):
            tid = grid[y][x]
            info = terr[tid]
            nf = info["frames"]
            f = phase % nf
            v = variants[y][x] if variants else pick_variant(info["weights"], x, y, salt)
            bk = key(keys["base_anim"] if nf > 1 else keys["base"], tid, nf, v=v, f=f)
            _over(out, fr[bk][0], x * 16, y * 16)
            if tid == foam["on"]:
                m = blob47.mask_of(lambda dx, dy: at(x + dx, y + dy) in foam["neighbours"])
                t = M2T[m]
                if t:
                    _over(out, fr[key(keys["foam"], "foam", 4, t=t, f=phase % foam["frames"])][0], x * 16, y * 16)
            higher = sorted({at(x + dx, y + dy) for dx in (-1, 0, 1) for dy in (-1, 0, 1)
                             if prio[at(x + dx, y + dy)] > prio[tid]}, key=lambda h: prio[h])
            for h in higher:
                m = blob47.mask_of(lambda dx, dy: prio[at(x + dx, y + dy)] >= prio[h])
                t = M2T[m]
                if t == 0:
                    continue
                hn = terr[h]["frames"]
                ek = key(keys["edge_anim"] if hn > 1 else keys["edge"], h, hn, t=t, f=phase % hn)
                _over(out, fr[ek][0], x * 16, y * 16)
    return out
