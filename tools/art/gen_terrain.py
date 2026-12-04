"""gen_terrain.py — terrain kit generator (Step 07): base fills, blob-47 overlays, shoreline foam, animation frames
and season remaps. Config: terrain_defs.py. Contract: docs/systems/terrain_art.md.

Seamless rule (validated by tile_checks.py):
  * every terrain has ONE shared toroidal field F (value noise on a wrapping lattice + periodic patterns);
  * variant v = F on the 1-px border ring, blended into its own toroidal field G_v towards the interior;
  * interior details never touch the ring.
  => the ring is identical in every variant and wraps, so any variant sits next to any other without a seam.
Overlays use the higher terrain's base_0 texture at the same tile coordinates, so they continue its base tiles.
"""
from __future__ import annotations

from dataclasses import dataclass, field

import numpy as np

import blob47
import terrain_defs as TD
from canvas import BAYER4, TRANSPARENT, Canvas, value_noise
from palette import Palette

SIZE = 16
YS, XS = np.mgrid[0:SIZE, 0:SIZE]
RING = np.minimum(np.minimum(XS, SIZE - 1 - XS), np.minimum(YS, SIZE - 1 - YS))     # distance to the border
WINDOW = np.select([RING == 0, RING == 1, RING == 2], [0.0, 0.5, 0.85], 1.0)        # 0 on the ring -> 1 inside
TAU = 2.0 * np.pi
VARIANT_AMP = (0.8, 1.25)                    # interior noise amplitude, variant 0 .. last variant


@dataclass
class TerrainArt:
    tid: str
    frames: int                                     # 1 or ANIM_FRAMES
    bases: list[list[Canvas]]                       # [variant][frame]
    edges: list[list[Canvas]]                       # [tile 0..46][frame]
    profile: list[int] = field(default_factory=list)


@dataclass
class KitArt:
    terrains: dict[str, TerrainArt]
    foam: list[list[Canvas]]                        # [tile][frame]


# ------------------------------------------------------------------------------------------- helpers

def _rng(seed_fn, asset_id: str) -> np.random.Generator:
    return np.random.Generator(np.random.PCG64(seed_fn(asset_id)))


def _dither_levels(fieldv: np.ndarray, levels: list[int], sharp: float = 3.0) -> np.ndarray:
    """Ordered dither onto `levels` with a narrowed dither band: `sharp` > 1 squeezes the transition between two
    levels so most pixels are solid tones and the Bayer checker only appears along the band (less noise)."""
    thr = (BAYER4[YS % 4, XS % 4] + 0.5) / 16.0
    n = len(levels)
    v = np.clip(fieldv, 0, 1) * (n - 1)
    i = np.floor(v)
    t = np.clip((v - i - 0.5) * sharp + 0.5, 0, 1)
    lvl = np.clip(np.floor(i + t + thr).astype(np.int64), 0, n - 1)
    return np.array(levels, dtype=np.uint8)[lvl]


def _shared_field(rng, f: dict, n_tones: int) -> np.ndarray:
    """The field every variant shares on its border ring: the terrain's dominant tone (the level nearest 0.5 + bias,
    at the level centre so it never dithers) plus a fine toroidal grain. Featureless on purpose: anything with a
    shape here would repeat on every tile and read as a 16-px lattice."""
    lvl = round(min(max(0.5 + float(f["bias"]), 0.0), 1.0) * (n_tones - 1))
    base = lvl / max(n_tones - 1, 1)
    grain = value_noise(SIZE, SIZE, 4, rng, tileable=True, octaves=1) - 0.5
    return np.clip(base + float(f.get("grain", 0.75)) / max(n_tones - 1, 1) * grain, 0, 1)


def _noise(rng, f: dict) -> np.ndarray:
    n = value_noise(SIZE, SIZE, int(f["cell"]), rng, tileable=True, octaves=int(f["octaves"]))
    return np.clip((n - 0.5) * float(f["contrast"]) + 0.5 + float(f["bias"]), 0, 1)


def _toroidal_dist(px: np.ndarray, py: np.ndarray, sx: float, sy: float) -> np.ndarray:
    dx = np.abs(px - sx)
    dy = np.abs(py - sy)
    dx = np.minimum(dx, SIZE - dx)
    dy = np.minimum(dy, SIZE - dy)
    return np.sqrt(dx * dx + dy * dy)


def _voronoi_field(rng, n_seeds: int) -> np.ndarray:
    """Distance to the nearest seed on the torus, normalised to [0, 1] (0 = seed)."""
    seeds = rng.random((n_seeds, 2)) * SIZE
    d = np.full((SIZE, SIZE), 99.0)
    for sx, sy in seeds:
        d = np.minimum(d, _toroidal_dist(XS + 0.5, YS + 0.5, sx, sy))
    return np.clip(d / max(float(d.max()), 1e-6), 0, 1)


# ------------------------------------------------------------------------------------------- shared patterns
# Each returns (field_add, override) for frame k: field_add is added to the field before quantising; override holds
# palette indices (TRANSPARENT = keep). Both are periodic in 16 px (toroidal), identical for every variant.

def _pattern(t: dict, pal: Palette, rng, k: int, n_frames: int) -> tuple[np.ndarray, np.ndarray]:
    add = np.zeros((SIZE, SIZE))
    ovr = np.full((SIZE, SIZE), TRANSPARENT, dtype=np.uint8)
    p = t["pattern"]
    if p == "waves":
        sh = 4 * k                                                   # 4 px per frame, 4 frames = one period
        w1 = np.sin(TAU * ((XS + sh) / SIZE + 2 * YS / SIZE))
        w2 = np.sin(TAU * (XS / SIZE - (YS + sh) / SIZE))
        add = 0.10 * w1 + 0.06 * w2
        mod = value_noise(SIZE, SIZE, 8, rng, tileable=True, octaves=1)   # same draw every frame (re-seeded)
        mod = np.roll(mod, sh, axis=1)
        crest = (w1 > 0.80) & (mod > 0.48)
        glint = "cool_2" if t["id"] == "deep_water" else "cool_4"
        ovr[crest] = pal.idx(glint)
    elif p == "ripples":
        warp = value_noise(SIZE, SIZE, 8, rng, tileable=True, octaves=1)
        r = np.sin(TAU * ((XS + 2 * YS) / SIZE * 1.0) * 2 + 2.0 * warp)
        add = 0.10 * r
        ovr[(r > 0.86)] = pal.idx("sand_0")
    elif p == "furrows":
        ovr[YS % 4 == 3] = pal.idx("brown_1")
        add = np.where(YS % 4 == 0, 0.35, np.where(YS % 4 == 2, -0.15, 0.0))
    elif p == "cobbles":
        row = YS // 4
        cx = (XS + (row % 2) * 2) % SIZE
        mortar = (YS % 4 == 3) | (cx % 4 == 3)
        ovr[mortar] = pal.idx("shade_2")
        lx, ly = cx % 4, YS % 4
        add = np.where((lx == 0) & (ly == 0), 0.35, np.where((lx == 2) | (ly == 2), -0.25, 0.0))
        add = np.where(mortar, 0.0, add)
    elif p == "strata":
        warp = value_noise(SIZE, SIZE, 8, rng, tileable=True, octaves=1)
        add = 0.22 * np.sin(TAU * 3 * XS / SIZE + 3.0 * warp)
        ovr[(YS % 8 == 7) & (np.sin(TAU * XS / SIZE + 6 * warp) > 0.55)] = pal.idx("shade_1")
    elif p not in ("none", "lava"):
        raise ValueError(f"{t['id']}: unknown pattern '{p}'")
    return add, ovr


# ------------------------------------------------------------------------------------------- details (interior)

def _put(px: np.ndarray, x: int, y: int, c: int) -> None:
    """Sets a pixel only off the border ring (ring stays identical across variants)."""
    if 0 <= x < SIZE and 0 <= y < SIZE and RING[y, x] >= 1:
        px[y, x] = c


def _anchor(rng) -> tuple[int, int]:
    return int(rng.integers(2, SIZE - 2)), int(rng.integers(2, SIZE - 2))


def _walk(px, rng, c, length):
    x, y = _anchor(rng)
    dx, dy = [(1, 0), (0, 1), (1, 1), (1, -1)][int(rng.integers(0, 4))]
    for _ in range(length):
        _put(px, x, y, c)
        if rng.random() < 0.4:
            x += dx
        else:
            y += dy if dy else 0
            x += 0 if dy else dx
        if rng.random() < 0.25:
            x += int(rng.integers(-1, 2))


def _details(px: np.ndarray, t: dict, pal: Palette, rng, v: int) -> None:
    for kind, colours, lo, hi in t["details"]:
        n = int(round(lo + (hi - lo) * v / (TD.VARIANTS - 1)))
        cs = [pal.idx(c) for c in colours]
        for _ in range(n):
            x, y = _anchor(rng)
            if kind == "specks":
                _put(px, x, y, cs[int(rng.integers(0, len(cs)))])
            elif kind in ("pebbles", "pebbles_wet"):
                _put(px, x, y, cs[1]); _put(px, x + 1, y, cs[1])
                _put(px, x, y + 1, cs[0]); _put(px, x + 1, y + 1, cs[0])
            elif kind == "tufts":
                _put(px, x - 1, y, cs[1]); _put(px, x + 1, y, cs[1]); _put(px, x, y + 1, cs[0])
                _put(px, x, y, cs[0])
            elif kind == "flowers":
                c = cs[int(rng.integers(0, len(cs)))]
                _put(px, x, y, c)
                if rng.random() < 0.5:
                    _put(px, x + 1, y, c)
                _put(px, x, y + 1, pal.idx("green_2"))
            elif kind == "leaves":
                c = cs[int(rng.integers(0, len(cs)))]
                _put(px, x, y, c); _put(px, x + 1, y + (1 if rng.random() < 0.5 else 0), c)
            elif kind == "heather":
                _put(px, x - 1, y + 1, cs[0]); _put(px, x, y + 1, cs[1]); _put(px, x + 1, y + 1, cs[0])
                _put(px, x, y, cs[2]); _put(px, x - 1, y, cs[1])
            elif kind == "sprouts":
                yy = y - (y % 4) + 1                                    # on the ridge rows (furrows pattern)
                _put(px, x, yy, cs[2]); _put(px, x, yy + 1, cs[1])
                if rng.random() < 0.5:
                    _put(px, x + 1, yy + 1, cs[0])
            elif kind == "puddle":
                for dx in range(-1, 3):
                    _put(px, x + dx, y, cs[0])
                for dx in range(0, 2):
                    _put(px, x + dx, y + 1, cs[0])
                _put(px, x, y, cs[1])
            elif kind == "bones":
                if rng.random() < 0.5:
                    _put(px, x - 1, y, cs[0]); _put(px, x, y, cs[1]); _put(px, x + 1, y, cs[0])
                else:
                    _put(px, x, y, cs[1]); _put(px, x + 1, y, cs[1]); _put(px, x, y + 1, cs[0]); _put(px, x + 1, y + 1, pal.idx("shade_1"))
            elif kind == "drift":
                for dx in range(-1, 3):
                    _put(px, x + dx, y, cs[1])
                    _put(px, x + dx, y + 1, cs[0])
            elif kind == "glints":
                _put(px, x, y, cs[0])
                if rng.random() < 0.5:
                    _put(px, x + 1, y - 1, cs[0])
            elif kind == "crust":                                       # cooled plate on lava
                for dx in range(0, 2):
                    _put(px, x + dx, y, cs[1])
                    _put(px, x + dx, y + 2, cs[0])
                for dx in range(-1, 3):
                    _put(px, x + dx, y + 1, cs[0])
            elif kind == "cracklines":
                _walk(px, rng, cs[0], int(rng.integers(3, 7)))
            elif kind == "veins":
                _walk(px, rng, cs[0], int(rng.integers(4, 8)))
                _put(px, x, y, cs[-1])
            else:
                raise ValueError(f"{t['id']}: unknown detail '{kind}'")


# ------------------------------------------------------------------------------------------- base fills

def make_bases(t: dict, pal: Palette, seed_fn) -> list[list[Canvas]]:
    tid = t["id"]
    n_frames = TD.ANIM_FRAMES if tid in TD.ANIM_FPS else 1
    f = t["field"]
    tones = [pal.idx(c) for c in f["tones"]]
    sharp = float(f.get("sharp", 3.0))
    lava = t["pattern"] == "lava"
    shared = _rng(seed_fn, f"tile/{tid}/field")
    F = _shared_field(shared, f, len(tones))
    phase = value_noise(SIZE, SIZE, 8, shared, tileable=True, octaves=1) if lava else None
    pat_seed = seed_fn(f"tile/{tid}/pattern")
    out: list[list[Canvas]] = []
    for v in range(TD.VARIANTS):
        vr = _rng(seed_fn, f"tile/{tid}/variant_{v}")
        G = _noise(vr, {**f, "cell": int(f.get("gcell", f["cell"]))})
        amp = VARIANT_AMP[0] + (VARIANT_AMP[1] - VARIANT_AMP[0]) * v / (TD.VARIANTS - 1)
        G = F + amp * (G - float(G.mean()))            # rare variants carry bigger shapes; variant 0 is near plain
        mix = F * (1 - WINDOW) + G * WINDOW
        det_seed = int(vr.integers(0, 2 ** 32))
        frames = []
        for k in range(n_frames):
            prng = np.random.Generator(np.random.PCG64(pat_seed))      # identical pattern draw for every variant
            add, ovr = _pattern(t, pal, prng, k, n_frames)
            fv = mix + add
            if lava:                                                 # molten flow: field drifts 4 px per frame
                flow = np.roll(F, 4 * k, axis=1) * (1 - WINDOW) + np.roll(G, 4 * k, axis=1) * WINDOW
                fv = flow + 0.12 * np.sin(TAU * (k / n_frames + phase))
            px = _dither_levels(fv, tones, sharp)
            px = np.where(ovr != TRANSPARENT, ovr, px).astype(np.uint8)
            if lava:
                hot = (fv > 0.86) & (BAYER4[YS % 4, XS % 4] < 5)
                px[hot] = pal.idx("gold_3")
            _details(px, t, pal, np.random.Generator(np.random.PCG64(det_seed)), v)
            frames.append(Canvas(SIZE, SIZE, px.astype(np.uint8)))
        out.append(frames)
    return out


# ------------------------------------------------------------------------------------------- overlays (blob-47)

def edge_profile(t: dict, rng) -> tuple[np.ndarray, np.ndarray]:
    """Depth profile D[u] (u = 0 tile corner .. 7 edge middle) and scatter flags S[u] for one terrain."""
    st = TD.EDGE_STYLES[t["edge"]]
    d = rng.integers(st["lo"], st["hi"] + 1, size=8).astype(np.float64)
    d[0] = st["d0"]
    for _ in range(int(st["smooth"])):
        d[1:-1] = (d[:-2] + d[1:-1] + d[2:]) / 3.0
        d[0] = st["d0"]
    D = np.clip(np.round(d), 1, 6).astype(np.int64)
    D[0] = st["d0"]
    S = rng.random(8) < st["scatter"]
    S[0] = False
    S &= (D + 1) <= 7
    return D, S


def quadrant_roles(D: np.ndarray, S: np.ndarray, fillet: int):
    """The ONE shape definition: NE quadrant roles (0 none, 1 fill, 2 scatter) from (sh, sv, c)."""
    u, v = blob47.local_uv()
    # corner bit: round off the lower terrain's convex corner = fill the `fillet` diagonals of uncovered pixels
    # nearest the tile corner (always >= 1 pixel, so the corner bit always changes the shape: 47 distinct)
    open_ = ~((v < D[u]) | (u < D[v]) | ((v == D[u] + 1) & S[u]) | ((u == D[v] + 1) & S[v]))
    s = u + v
    s0 = int(s[open_].min()) if open_.any() else 0
    corner_fill = open_ & (s <= s0 + max(1, fillet) - 1)

    def q(sh: bool, sv: bool, c: bool) -> np.ndarray:
        fill = np.zeros((8, 8), dtype=bool)
        scat = np.zeros((8, 8), dtype=bool)
        if sh:
            fill |= v < D[u]
            scat |= (v == D[u] + 1) & S[u]
        if sv:
            fill |= u < D[v]
            scat |= (u == D[v] + 1) & S[v]
        if sh and sv and c:
            fill |= corner_fill
        out = np.zeros((8, 8), dtype=np.uint8)
        out[scat] = 2
        out[fill] = 1
        return out
    return q


def overlay_roles(t: dict, rng) -> tuple[list[np.ndarray], list[int]]:
    D, S = edge_profile(t, rng)
    q = quadrant_roles(D, S, TD.EDGE_STYLES[t["edge"]]["fillet"])
    return [blob47.assemble(m, q) for m in blob47.tile_masks()], [int(x) for x in D]


def _rim(roles: np.ndarray) -> np.ndarray:
    """Fill pixels with a transparent 4-neighbour inside the tile (the outside of the tile counts as filled)."""
    filled = roles == 1
    empty = roles == 0
    pad = np.pad(empty, 1, constant_values=False)
    nb = pad[:-2, 1:-1] | pad[2:, 1:-1] | pad[1:-1, :-2] | pad[1:-1, 2:]
    return filled & nb


def colourise_overlay(roles: np.ndarray, texture: np.ndarray, t: dict, pal: Palette) -> Canvas:
    st = TD.EDGE_STYLES[t["edge"]]
    tones = [pal.idx(c) for c in t["field"]["tones"]]
    rim_c = tones[0] if st["rim"] == "dark" else pal.darker(tones[0])
    px = np.full((SIZE, SIZE), TRANSPARENT, dtype=np.uint8)
    on = roles > 0
    px[on] = texture[on]
    px[_rim(roles)] = rim_c
    px[roles == 2] = tones[-1] if st["tips"] else rim_c
    return Canvas(SIZE, SIZE, px)


# ------------------------------------------------------------------------------------------- foam

FOAM_WAVE = [0, 1, 2, 1]


def foam_tiles(pal: Palette, seed_fn) -> list[list[Canvas]]:
    rng = _rng(seed_fn, "tile/foam")
    P = rng.integers(0, 2, size=8)
    P[0] = 0
    gaps = rng.random(8) < 0.3
    gaps[0] = False
    u, v = blob47.local_uv()
    hi, lo = pal.idx("cool_6"), pal.idx("cool_4")
    tiles: list[list[Canvas]] = []
    for m in blob47.tile_masks():
        frames = []
        for k in range(TD.ANIM_FRAMES):
            a = 4 + FOAM_WAVE[k]

            def q(sh: bool, sv: bool, c: bool) -> np.ndarray:
                big = 99
                dn = np.where(sh, v - P[u], big)
                de = np.where(sv, u - P[v], big)
                dist = np.minimum(dn, de)
                along_gap = np.where(dn <= de, gaps[u], gaps[v])
                if sh and sv and c:
                    dist = dist - ((np.abs(u - v) <= 1) & (u >= 2)).astype(np.int64)
                out = np.full((8, 8), TRANSPARENT, dtype=np.uint8)
                out[(dist == a) & ~along_gap] = hi
                out[(dist == a - 2) & along_gap] = lo
                out[(dist == a - 2) & ~along_gap & ((u + v) % 3 == 0)] = lo
                return out
            frames.append(Canvas(SIZE, SIZE, blob47.assemble(m, q)))
        tiles.append(frames)
    return tiles


# ------------------------------------------------------------------------------------------- whole kit

def build_kit(pal: Palette, seed_fn, terrain_ids: list[str] | None = None) -> KitArt:
    """Canonical (summer) art for every terrain (or a subset, for selftests). seed_fn(asset_id) -> int."""
    out: dict[str, TerrainArt] = {}
    for t in TD.TERRAINS:
        if terrain_ids is not None and t["id"] not in terrain_ids:
            continue
        bases = make_bases(t, pal, seed_fn)
        roles, prof = overlay_roles(t, _rng(seed_fn, f"tile/{t['id']}/edge"))
        n_frames = len(bases[0])
        edges = [[colourise_overlay(r, bases[0][k].px, t, pal) for k in range(n_frames)] for r in roles]
        out[t["id"]] = TerrainArt(t["id"], n_frames, bases, edges, prof)
    return KitArt(out, foam_tiles(pal, seed_fn))


def season_lut(pal: Palette, t: dict, season: str) -> np.ndarray:
    """256-entry index LUT (TRANSPARENT maps to itself) for terrain t in a season. Seasonal terrains use their season
    table only (its winter row already holds their snow cover); other terrains with snow=True use the snow table.
    One table, never composed: a tone is remapped at most once (no double shifts)."""
    lut = np.arange(256, dtype=np.uint8)
    if t.get("season"):
        tab = TD.SEASON_REMAP[t["season"]][season]
    elif t.get("snow"):
        tab = TD.SEASON_REMAP["snow"][season]
    else:
        tab = {}
    for a, b in tab.items():
        lut[pal.idx(a)] = pal.idx(b)
    lut[TRANSPARENT] = TRANSPARENT
    return lut


def remap(cv: Canvas, lut: np.ndarray) -> Canvas:
    return Canvas(cv.w, cv.h, lut[cv.px], cv.tint)
