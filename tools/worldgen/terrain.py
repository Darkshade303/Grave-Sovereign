"""terrain.py — Part A of the world generator (Step 10): regions, fields, sea, hydrology, lakes, rivers, biomes,
coasts, cliffs, border band, connectivity repair. Each stage is a function of the World arrays + its own RNG stream.
Design: docs/systems/worldgen.md.
"""
from __future__ import annotations

import numpy as np
from PIL import Image, ImageDraw

import cc
import hydro
import noise
from common import TerrainTable, WorldGenError, rng_hash_v, stage_rng

COARSE = 4


class World:
    """All generator state. Arrays are (size, size), row = y (north at 0), column = x."""

    def __init__(self, bp: dict, terrains: TerrainTable, seed: int) -> None:
        self.bp = bp
        self.T = terrains
        self.seed = int(seed)
        self.size = int(bp["size"])
        self.regions = bp["regions"]
        self.nreg = len(self.regions)
        self.region_index = {r["id"]: i + 1 for i, r in enumerate(self.regions)}
        self.warnings: list[str] = []
        self.stats: dict = {}
        S = self.size
        self.region = np.zeros((S, S), dtype=np.uint8)
        self.terrain = np.zeros((S, S), dtype=np.uint8)
        self.object = np.zeros((S, S), dtype=np.uint16)
        self.above = np.zeros((S, S), dtype=np.uint16)
        self.rivers: list[dict] = []
        self.lakes: list[dict] = []

    def rng(self, stage: str) -> np.random.Generator:
        return stage_rng(self.seed, stage)

    def tid(self, name: str) -> int:
        return self.T.id(name, "world_blueprint.json")

    def per_region(self, key: str, default: float = 0.0) -> np.ndarray:
        """Lookup table index -> region field (index 0 = no region)."""
        lut = np.full(self.nreg + 1, default, dtype=np.float32)
        for i, r in enumerate(self.regions):
            lut[i + 1] = float(r.get(key, default))
        return lut


# ------------------------------------------------------------------------------------------- regions

def _raster_polygon(S: int, poly: list) -> np.ndarray:
    img = Image.new("L", (S, S), 0)
    ImageDraw.Draw(img).polygon([(float(x), float(y)) for x, y in poly], fill=1, outline=1)
    return np.asarray(img).astype(bool)


def stage_regions(W: World) -> None:
    S = W.size
    cfg = W.bp["regions_cfg"]
    base = np.zeros((S, S), dtype=np.uint8)
    for i, r in enumerate(W.regions):
        if "polygon" not in r:
            continue
        m = _raster_polygon(S, r["polygon"])
        overlap = int((m & (base > 0)).sum())
        if overlap:
            others = sorted({int(v) for v in np.unique(base[m & (base > 0)])})
            names = ", ".join(W.regions[o - 1]["id"] for o in others)
            W.warnings.append(f"region {r['id']}: polygon overlaps {names} on {overlap} tiles (earlier region kept)")
        base[m & (base == 0)] = i + 1
    # unpainted tiles -> weighted nearest seed (distance / weight)
    un = base == 0
    if un.any():
        ys, xs = np.nonzero(un)
        best = np.full(ys.size, np.inf, dtype=np.float32)
        arg = np.zeros(ys.size, dtype=np.uint8)
        xs_f = xs.astype(np.float32)
        ys_f = ys.astype(np.float32)
        for i, r in enumerate(W.regions):
            for sx, sy, sw in r["seeds"]:
                d = np.hypot(xs_f - np.float32(sx), ys_f - np.float32(sy)) / np.float32(sw)
                better = d < best
                best[better] = d[better]
                arg[better] = i + 1
        base[ys, xs] = arg
    # noise-warped borders
    rng = W.rng("regions")
    amp = float(cfg["border_warp"])
    mamp = float(cfg["macro_warp"])
    wx = noise.fbm(S, S, cfg["border_warp_cell"], 3, 0.5, rng) * np.float32(2.0 * amp)
    wy = noise.fbm(S, S, cfg["border_warp_cell"], 3, 0.5, rng) * np.float32(2.0 * amp)
    wx += noise.fbm(S, S, cfg["macro_warp_cell"], 3, 0.6, rng) * np.float32(2.0 * mamp)
    wy += noise.fbm(S, S, cfg["macro_warp_cell"], 3, 0.6, rng) * np.float32(2.0 * mamp)
    X, Y = noise.grid_coords(S, S)
    W.region = noise.nearest(base, X + wx, Y + wy).astype(np.uint8)
    area = np.bincount(W.region.ravel(), minlength=W.nreg + 1)
    W.stats["region_area"] = area
    for i, r in enumerate(W.regions):
        if area[i + 1] == 0:
            raise WorldGenError(f"world_blueprint.json :: {r['id']} :: polygon/seeds :: region has no tiles")
        if area[i + 1] < cfg["min_area"]:
            raise WorldGenError(f"world_blueprint.json :: {r['id']} :: polygon/seeds :: region too small: "
                                f"{int(area[i + 1])} tiles < regions_cfg.min_area {int(cfg['min_area'])}")


# ------------------------------------------------------------------------------------------- fields + sea

def _region_field(W: World, key: str, default: float = 0.0, f: int = 8) -> np.ndarray:
    """Per-region value painted, blurred across borders (radius noise.region_blur) on a 1/f grid, upsampled."""
    lut = W.per_region(key, default)
    small = lut[W.region[f // 2::f, f // 2::f]]
    r = max(1, int(W.bp["noise"]["region_blur"]) // f)
    small = noise.blur(small, r)
    return noise.upsample(small, f)


def stage_fields(W: World) -> None:
    S = W.size
    nz = W.bp["noise"]
    rng = W.rng("fields")
    X, Y = noise.grid_coords(S, S)
    wamp = np.float32(2.0 * nz["warp_amp"])
    wx = noise.fbm(S, S, nz["warp_cell"], 3, 0.5, rng) * wamp
    wy = noise.fbm(S, S, nz["warp_cell"], 3, 0.5, rng) * wamp
    hn = noise.fbm(S, S, nz["height_cell"], nz["height_octaves"], nz["height_persistence"], rng)
    hn = noise.bilinear(hn, X + wx, Y + wy)
    del wx, wy
    # ridge term for mountains: 1 - |n| sharpened, weighted by relief
    rn = noise.fbm(S, S, nz["height_cell"] * 0.5, 4, 0.5, rng)
    ridge = (np.float32(0.5) - np.abs(rn)) * np.float32(2.0)       # ~[0,1]
    elev = _region_field(W, "elevation")
    relief = _region_field(W, "relief")
    h = elev + relief * (hn * np.float32(2.0) + np.float32(0.6) * ridge * ridge - np.float32(0.25))
    del hn, rn, ridge
    mn = noise.fbm(S, S, nz["moisture_cell"], nz["moisture_octaves"], 0.5, rng)
    W.m = np.clip(noise.to01(mn, 0.45) + _region_field(W, "moisture"), 0.0, 1.0).astype(np.float32)
    del mn
    W.p = noise.rank01(noise.fbm(S, S, nz["patch_cell"], nz["patch_octaves"], 0.55, rng))
    W.d = noise.rank01(noise.fbm(S, S, nz["detail_cell"], nz["detail_octaves"], 0.6, rng))
    # sea: warped polygons pull the height down to -depth
    sea = W.bp["sea"]
    srng = W.rng("sea")
    sm = np.zeros((S, S), dtype=np.float32)
    for poly in sea.get("polygons", []):
        sm = np.maximum(sm, _raster_polygon(S, poly).astype(np.float32))
    camp = np.float32(2.0 * sea["coast_warp"])
    cwx = noise.fbm(S, S, sea["coast_warp_cell"], 4, 0.55, srng) * camp
    cwy = noise.fbm(S, S, sea["coast_warp_cell"], 4, 0.55, srng) * camp
    sm = noise.bilinear(sm, X + cwx, Y + cwy)
    del cwx, cwy, X, Y
    g = 16
    prox = noise.blur(noise.downsample_mean(sm, g), max(1, int(nz["drain_radius"]) // g))
    prox = prox / np.float32(max(float(prox.max()), 1e-6))
    h = h + np.float32(nz["drain_rise"]) * (np.float32(1.0) - noise.upsample(prox, g))
    del prox
    sm = noise.blur(sm, int(sea["coast_blur"]) // 3 + 1)
    W.sea_core = sm > 0.5
    lvl = np.float32(sea["level"])
    W.h = (h * (np.float32(1.0) - sm) + sm * (lvl - np.float32(sea["depth"]))).astype(np.float32)
    W.stats["h_range"] = (float(W.h.min()), float(W.h.max()))


# ------------------------------------------------------------------------------------------- water

def stage_water(W: World) -> None:
    S = W.size
    lvl = float(W.bp["sea"]["level"])
    below = W.h < lvl
    lab, n = cc.label(below)
    touch = np.unique(lab[W.sea_core & below])
    touch = touch[touch > 0]
    W.ocean = np.isin(lab, touch)
    del lab
    # coarse hydrology
    f = COARSE
    hc = noise.downsample_mean(W.h, f)
    oc = noise.downsample_mean(W.ocean.astype(np.float32), f) > 0.5
    filled = hydro.priority_flood(hc.astype(np.float64), oc)
    depth_c = (filled - hc).astype(np.float32)
    depth_c[oc] = 0.0
    lk = W.bp["lakes"]
    lake_c = depth_c > lk["min_depth"]
    lab_c, nc = cc.label(lake_c)
    sz = cc.sizes(lab_c, nc)
    keep = (sz >= max(1.0, lk["min_area"] / (f * f))) & (sz <= lk["max_area"] / (f * f))
    keep[0] = False
    # at most max_count lakes: keep the deepest (ties: larger, then lower label -> deterministic)
    cand = np.flatnonzero(keep)
    if cand.size > lk["max_count"]:
        dmax = np.zeros(nc + 1, dtype=np.float64)
        np.maximum.at(dmax, lab_c.ravel(), depth_c.ravel().astype(np.float64))
        rank = sorted(cand.tolist(), key=lambda k: (-round(float(dmax[k]), 6), -int(sz[k]), k))
        keep[:] = False
        keep[rank[:int(lk["max_count"])]] = True
    lake_c = keep[lab_c]
    depth_up = noise.upsample(np.where(lake_c, depth_c, 0.0).astype(np.float32), f)
    lake = (depth_up > lk["min_depth"]) & ~W.ocean
    lab, n = cc.label(lake)
    sz = cc.sizes(lab, n)
    big = sz >= lk["min_area"]
    big[0] = False
    lake = big[lab]
    W.lake = lake
    W.lake_deep = lake & (depth_up > lk["deep_depth"])
    W.lake_depth = depth_up
    # lake records
    lab, n = cc.label(lake)
    if n:
        ys, xs = np.nonzero(lab)
        ids = lab[ys, xs]
        cnt = np.bincount(ids, minlength=n + 1)
        sx = np.bincount(ids, weights=xs, minlength=n + 1)
        sy = np.bincount(ids, weights=ys, minlength=n + 1)
        x0 = np.full(n + 1, S)
        y0 = np.full(n + 1, S)
        x1 = np.zeros(n + 1, dtype=np.int64)
        y1 = np.zeros(n + 1, dtype=np.int64)
        np.minimum.at(x0, ids, xs)
        np.minimum.at(y0, ids, ys)
        np.maximum.at(x1, ids, xs)
        np.maximum.at(y1, ids, ys)
        for k in range(1, n + 1):
            cxk, cyk = int(round(sx[k] / cnt[k])), int(round(sy[k] / cnt[k]))
            W.lakes.append({"id": f"lake_{k:02d}", "area": int(cnt[k]), "centroid": [cxk, cyk],
                            "bbox": [int(x0[k]), int(y0[k]), int(x1[k] - x0[k] + 1), int(y1[k] - y0[k] + 1)],
                            "region": W.regions[int(W.region[cyk, cxk]) - 1]["id"]})
    W.lake_label = lab
    # rivers
    rv = W.bp["rivers"]
    down = hydro.flow_down(filled, oc)
    mc = noise.downsample_mean(W.m, f)
    allow_lut = np.array([False] + [bool(r.get("rivers", True)) for r in W.regions])
    allow_c = allow_lut[W.region[f // 2::f, f // 2::f]]
    water_c = oc | (noise.downsample_mean(lake.astype(np.float32), f) > 0.3)
    margin_c = (int(W.bp["border"]["width"]) + int(W.bp["border"]["jitter"]) + 16) // f + 1
    rng = W.rng("rivers")
    traced = hydro.trace_rivers(rv, f, hc, mc, allow_c, water_c, down, rng, margin_c)
    W.river, W.ford, metas = hydro.rasterise_rivers(traced, rv, f, hc.shape[1], S, rng)
    W.river &= ~W.ocean
    W.ford &= W.river
    for m in metas:
        if m["mouth"] == "water":
            x, y = m["points"][-1]
            x = min(max(x, 0), S - 1)
            y = min(max(y, 0), S - 1)
            m["mouth"] = "sea" if W.ocean[max(0, y - 3):y + 4, max(0, x - 3):x + 4].any() else "lake"
    W.rivers = metas


# ------------------------------------------------------------------------------------------- biomes, coast

def _dilate(m: np.ndarray, n: int = 1) -> np.ndarray:
    out = m.copy()
    for _ in range(n):
        o = out.copy()
        o[1:, :] |= out[:-1, :]
        o[:-1, :] |= out[1:, :]
        o[:, 1:] |= out[:, :-1]
        o[:, :-1] |= out[:, 1:]
        out = o
    return out


def stage_biomes(W: World) -> None:
    S = W.size
    terr = np.zeros(S * S, dtype=np.uint8)
    reg = W.region.ravel()
    order = np.argsort(reg, kind="stable")
    bounds = np.searchsorted(reg[order], np.arange(W.nreg + 2))
    hf, mf, pf, df = W.h.ravel(), W.m.ravel(), W.p.ravel(), W.d.ravel()
    for i, r in enumerate(W.regions):
        idx = order[bounds[i + 1]:bounds[i + 2]]
        if idx.size == 0:
            continue
        vals = {"h": hf[idx], "m": mf[idx], "p": pf[idx], "d": df[idx]}
        t = np.full(idx.size, W.tid(r["biome"][-1]["t"]), dtype=np.uint8)
        for rule in reversed(r["biome"][:-1]):
            sel = np.ones(idx.size, dtype=bool)
            for k in ("h", "m", "p", "d"):
                if k in rule:
                    lo, hi = rule[k]
                    sel &= (vals[k] >= lo) & (vals[k] < hi)
            t[sel] = W.tid(rule["t"])
        terr[idx] = t
    W.terrain = terr.reshape(S, S)
    # coast: land within 3 tiles of the ocean and low -> region coast terrain
    near = _dilate(W.ocean, 3) & ~W.ocean
    low = W.h < np.float32(W.bp["sea"]["level"] + 0.05)
    coast_lut = np.array([0] + [W.tid(r["coast"]) for r in W.regions], dtype=np.uint8)
    cm = near & low
    W.terrain[cm] = coast_lut[W.region[cm]]
    # water bodies
    deep, shallow = W.tid("deep_water"), W.tid("shallow_water")
    sd = np.float32(W.bp["sea"]["level"] - W.bp["sea"]["shallow_depth"])
    W.terrain[W.ocean] = np.where(W.h[W.ocean] < sd, deep, shallow).astype(np.uint8)
    W.terrain[W.lake] = shallow
    W.terrain[W.lake_deep] = deep
    W.terrain[W.river] = deep
    W.terrain[W.ford] = shallow
    # banks: lake/river edges that face land become shallow so shores read well and lakes stay enterable
    land = ~(W.ocean | W.lake | W.river)
    bank = W.lake_deep & _dilate(land, 1)
    W.terrain[bank] = shallow


# ------------------------------------------------------------------------------------------- cliffs, border

def stage_cliffs(W: World) -> None:
    S = W.size
    cl = W.bp["cliffs"]
    h = W.h
    water = W.ocean | W.lake | W.river
    step = np.float32(cl["terrace_step"])
    T = np.floor(h / step).astype(np.int32)
    gx = np.zeros_like(h)
    gy = np.zeros_like(h)
    gx[:, :-1] = np.abs(h[:, 1:] - h[:, :-1])
    gy[:-1, :] = np.abs(h[1:, :] - h[:-1, :])
    slope = np.maximum(gx, gy)
    del gx, gy
    thr = np.float32(cl["slope"]) * _region_field(W, "cliff_scale", 1.0)
    edge = np.zeros((S, S), dtype=bool)
    edge[:, :-1] |= T[:, 1:] != T[:, :-1]
    edge[:-1, :] |= T[1:, :] != T[:-1, :]
    cliff = edge & (slope > thr) & (h > np.float32(cl["min_height"])) & ~water & ~_dilate(water, 1)
    # ramps: a noise-warped lattice of `ramp_width`-wide cuts every `ramp_spacing` tiles in both axes
    rng = W.rng("cliffs")
    X, Y = noise.grid_coords(S, S)
    ra = np.float32(2.0 * cl["ramp_warp"])
    xr = X + noise.fbm(S, S, 96, 2, 0.5, rng) * ra
    yr = Y + noise.fbm(S, S, 96, 2, 0.5, rng) * ra
    sp = np.float32(cl["ramp_spacing"])
    rw = np.float32(cl["ramp_width"])
    ramp = (np.mod(xr, sp) < rw) | (np.mod(yr, sp) < rw)
    W.stats["cliff_raw"] = int(cliff.sum())
    cliff &= ~ramp
    W.cliff = cliff
    W.terrain[cliff] = W.tid("cliff")
    W.stats["cliff_tiles"] = int(cliff.sum())


def stage_border(W: World) -> None:
    S = W.size
    bd = W.bp["border"]
    rng = W.rng("border")
    jit = noise.to01(noise.fbm(S, S, 40, 2, 0.5, rng), 0.4) * np.float32(bd["jitter"])
    ys, xs = np.mgrid[0:S, 0:S]
    dist = np.minimum(np.minimum(xs, ys), np.minimum(S - 1 - xs, S - 1 - ys)).astype(np.float32)
    band = dist < np.float32(bd["width"]) + jit
    rim = (dist < np.float32(bd["width"]) + jit + 2) & ~band
    W.band = band
    void_lut = np.array([False] + [r.get("border") == "void" for r in W.regions])
    is_void = void_lut[W.region]
    wet = W.ocean | (W.h < np.float32(W.bp["sea"]["level"]))
    t = W.terrain
    t[band & wet] = W.tid("deep_water")
    t[band & ~wet & is_void] = W.tid("void_abyss")
    t[band & ~wet & ~is_void] = W.tid("cliff")
    solid = W.T.solid[t]
    t[rim & ~wet & ~solid & ~is_void] = W.tid("rock")


# ------------------------------------------------------------------------------------------- connectivity

def start_point(W: World) -> tuple[int, int]:
    for r in W.regions:
        if r.get("start"):
            sx, sy, _ = r["seeds"][0]
            return int(sx), int(sy)
    raise WorldGenError("world_blueprint.json :: regions :: start :: no start region")


def _nearest_passable(passable: np.ndarray, x: int, y: int, radius: int = 64) -> tuple[int, int]:
    S = passable.shape[0]
    y0, y1 = max(0, y - radius), min(S, y + radius + 1)
    x0, x1 = max(0, x - radius), min(S, x + radius + 1)
    sub = passable[y0:y1, x0:x1]
    ys, xs = np.nonzero(sub)
    if ys.size == 0:
        raise WorldGenError(f"connectivity :: start :: no passable tile within {radius} of ({x}, {y})")
    d = (xs + x0 - x) ** 2 + (ys + y0 - y) ** 2
    k = int(np.argmin(d))
    return int(xs[k] + x0), int(ys[k] + y0)


def stage_connect(W: World, max_rounds: int = 6) -> None:
    """Breach solid land (cliff, void, lava) between land pockets and the main component; report the rest."""
    S = W.size
    cn = W.bp["connect"]
    breach_t = W.tid(cn["breach_terrain"])
    water_ids = np.flatnonzero(W.T.water_depth > 0)
    breachable_t = W.T.solid.copy()
    breachable_t[water_ids] = False
    breached = 0
    for rnd in range(max_rounds):
        passable = ~W.T.solid[W.terrain]
        lab, n = cc.label(passable)
        sz = cc.sizes(lab, n)
        sx, sy = _nearest_passable(passable, *start_point(W))
        main = int(lab[sy, sx])
        pockets = np.flatnonzero(sz >= cn["min_pocket"])
        pockets = pockets[(pockets != 0) & (pockets != main)]
        if pockets.size == 0:
            break
        breachable = breachable_t[W.terrain] & ~W.band
        made = _breach(W, lab, pockets, breachable, breach_t)
        breached += made
        if made == 0:
            break
    passable = ~W.T.solid[W.terrain]
    lab, n = cc.label(passable)
    sz = cc.sizes(lab, n)
    sx, sy = _nearest_passable(passable, *start_point(W))
    main = int(lab[sy, sx])
    W.main_label = lab == main
    W.start_xy = (sx, sy)
    reach = np.bincount(W.region[W.main_label].ravel(), minlength=W.nreg + 1)
    land = np.bincount(W.region[passable].ravel(), minlength=W.nreg + 1)
    W.stats["reach"] = reach
    W.stats["passable"] = land
    W.stats["breached"] = breached
    others = sz.copy()
    others[0] = 0
    others[main] = 0
    W.stats["pockets"] = int((others >= cn["min_pocket"]).sum())
    W.stats["pocket_tiles"] = int(others.sum())
    W.stats["components"] = n
    fails = []
    for i, r in enumerate(W.regions):
        frac = reach[i + 1] / land[i + 1] if land[i + 1] else 0.0
        if frac < cn["min_reachable"]:
            fails.append(f"world_blueprint.json :: {r['id']} :: connect.min_reachable :: only {frac:.1%} of its "
                         f"passable land is reachable from the start (need {cn['min_reachable']:.0%})")
    W.stats["connect_fail"] = fails


def _breach(W: World, lab: np.ndarray, pockets: np.ndarray, breachable: np.ndarray, breach_t: int,
            max_len: int = 8) -> int:
    """For each pocket, BFS through breachable tiles (≤ max_len) from its boundary to any other component."""
    from collections import deque
    S = W.size
    is_pocket = np.zeros(int(lab.max()) + 1, dtype=bool)
    is_pocket[pockets] = True
    # boundary tiles of pockets touching breachable tiles
    pk = is_pocket[lab]
    bnd = pk & _dilate(breachable, 1)
    ys, xs = np.nonzero(bnd)
    ids = lab[ys, xs]
    order = np.lexsort((xs, ys, ids))
    ys, xs, ids = ys[order], xs[order], ids[order]
    splits = np.flatnonzero(np.diff(ids)) + 1
    made = 0
    done_pairs: set[int] = set()
    lab_l = lab
    for grp in np.split(np.arange(ids.size), splits):
        if grp.size == 0:
            continue
        pid = int(ids[grp[0]])
        if pid in done_pairs:
            continue
        # multi-source BFS limited to max_len steps
        prev: dict[int, int] = {}
        q = deque()
        for k in grp.tolist():
            q.append((int(xs[k]), int(ys[k]), 0))
            prev[int(ys[k]) * S + int(xs[k])] = -1
        hit = -1
        while q:
            x, y, dist = q.popleft()
            for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
                nx, ny = x + dx, y + dy
                if not (0 <= nx < S and 0 <= ny < S):
                    continue
                key = ny * S + nx
                if key in prev:
                    continue
                li = int(lab_l[ny, nx])
                if li != 0 and li != pid:
                    prev[key] = y * S + x
                    hit = key
                    break
                if breachable[ny, nx] and dist < max_len:
                    prev[key] = y * S + x
                    q.append((nx, ny, dist + 1))
            if hit >= 0:
                break
        if hit < 0:
            continue
        c = prev[hit]
        while c >= 0:                       # walk back to the pocket boundary (prev = -1 there)
            cy, cx = divmod(c, S)
            if lab_l[cy, cx] == 0:
                W.terrain[cy, cx] = breach_t
                made += 1
            c = prev[c]
        done_pairs.add(pid)
    return made


# ------------------------------------------------------------------------------------------- output layers

def finish_layers(W: World) -> dict[str, np.ndarray]:
    S = W.size
    ys, xs = np.mgrid[0:S, 0:S]
    variant = (rng_hash_v(xs >> 2, ys >> 2, W.seed) & np.uint64(0xFF)).astype(np.uint8)
    height = np.clip((W.h + np.float32(0.35)) / np.float32(1.35), 0.0, 1.0)
    height = np.round(height * 255.0).astype(np.uint8)
    W.height_u8 = height
    return {"terrain": W.terrain, "object": W.object, "above": W.above, "variant": variant,
            "region": W.region, "height": height}


def run_part_a(W: World, timer) -> dict[str, np.ndarray]:
    stage_regions(W)
    timer.lap("regions")
    stage_fields(W)
    timer.lap("fields+sea")
    stage_water(W)
    timer.lap("water")
    stage_biomes(W)
    timer.lap("biomes")
    stage_cliffs(W)
    timer.lap("cliffs")
    stage_border(W)
    timer.lap("border")
    stage_connect(W)
    timer.lap("connect")
    layers = finish_layers(W)
    timer.lap("layers")
    return layers
