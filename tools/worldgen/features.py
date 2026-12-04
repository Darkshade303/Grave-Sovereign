"""features.py — Part B features of the world generator (Step 10): settlements (site scoring, blue-noise spacing,
footprints, plot plans), start POIs, shrines, dungeons, camps, ruins, nests/dens/graveyards, resource zones, spawn
zones, and the start-area / connectivity / count checks. Roads: roads.py. Overrides: overrides.py.
"""
from __future__ import annotations

import math

import numpy as np

import cc
import noise
import roads
from blueprint import TIER_KEYS
from common import WorldGenError, prop_ids, runtime_tables

TIER_NAME = {v: k for k, v in TIER_KEYS.items()}          # 5 -> capital …
SQUARE = {1: 5, 2: 7, 3: 11, 4: 15, 5: 21}                 # central square side (tiles)
WALLS = {1: "none", 2: "none", 3: "palisade", 4: "stone", 5: "stone"}
F = 4                                                      # coarse factor for site/candidate grids


# ------------------------------------------------------------------------------------------- helpers

class Spacer:
    """Greedy blue-noise acceptance with a bucket grid (points with a minimum distance)."""

    def __init__(self, cell: float) -> None:
        self.cell = max(8.0, float(cell))
        self.b: dict[tuple[int, int], list[tuple[float, float, float]]] = {}

    def ok(self, x: float, y: float, dmin: float) -> bool:
        c = self.cell
        r = int(math.ceil(dmin / c))
        bx, by = int(x // c), int(y // c)
        for j in range(by - r, by + r + 1):
            for i in range(bx - r, bx + r + 1):
                for px, py, pd in self.b.get((i, j), ()):
                    lim = max(dmin, pd)
                    if (px - x) ** 2 + (py - y) ** 2 < lim * lim:
                        return False
        return True

    def add(self, x: float, y: float, dkeep: float = 0.0) -> None:
        self.b.setdefault((int(x // self.cell), int(y // self.cell)), []).append((x, y, dkeep))


def _dist(a, b) -> float:
    return math.hypot(a[0] - b[0], a[1] - b[1])


def prep(W) -> None:
    """Derived grids used by every Part B stage."""
    T = W.T
    h = W.h
    gx = np.zeros_like(h)
    gy = np.zeros_like(h)
    gx[:, :-1] = np.abs(h[:, 1:] - h[:, :-1])
    gy[:-1, :] = np.abs(h[1:, :] - h[:-1, :])
    W.slope = np.maximum(gx, gy)
    if not prop_ids():
        raise WorldGenError("nature_summer_manifest.json missing: build the nature art first (Step 07)")
    # Step 11: the full runtime table (nature props first, ids unchanged; then structure pieces / furniture / outdoor)
    _terr, W.object_names, _floors, W.prop_meta = runtime_tables()
    W.props = {n: i for i, n in enumerate(W.object_names) if i > 0}
    W.prop_solid = np.zeros(len(W.object_names), dtype=bool)
    for n, i in W.props.items():
        W.prop_solid[i] = bool(W.prop_meta[n].get("solid", False))
    W.T_obj_solid = W.prop_solid[W.object]
    W.settlements, W.pois, W.shrines, W.resource_zones, W.spawn_zones, W.structures = [], [], [], [], [], []
    W.start_rows, W.overrides_applied = [], []
    W.road = np.zeros_like(W.region, dtype=bool)
    W.reserved = np.zeros_like(W.region, dtype=bool)


def passable(W) -> np.ndarray:
    return ~W.T.solid[W.terrain] & ~W.prop_solid[W.object]


def _region_by_id(W, rid: str) -> int:
    return W.region_index[rid]


def _paint_disc(mask: np.ndarray, x: int, y: int, r: float) -> None:
    S = mask.shape[0]
    x0, x1 = max(0, int(x - r)), min(S, int(x + r) + 1)
    y0, y1 = max(0, int(y - r)), min(S, int(y + r) + 1)
    yy, xx = np.mgrid[y0:y1, x0:x1]
    mask[y0:y1, x0:x1] |= (xx - x) ** 2 + (yy - y) ** 2 <= r * r


# ------------------------------------------------------------------------------------------- settlements

def place_settlements(W) -> None:
    bp = W.bp
    ft = bp["features"]
    tiers = bp["tiers"]
    S = W.size
    rng = W.rng("settlements")
    pas = passable(W) & W.main_label
    build = W.T.buildable[W.terrain] & pas
    water = W.T.water_depth[W.terrain] > 0
    bc = noise.downsample_mean(build.astype(np.float32), F)
    dc = noise.downsample_mean((pas & (W.T.water_depth[W.terrain] == 0)).astype(np.float32), F)
    sc = noise.downsample_mean(W.slope, F)
    wc = noise.downsample_mean(water.astype(np.float32), F)
    reg_c = W.region[F // 2::F, F // 2::F]
    pas_c = pas[F // 2::F, F // 2::F]
    n = S // F
    ys_c, xs_c = np.mgrid[0:n, 0:n]
    cx_t = xs_c * F + F // 2
    cy_t = ys_c * F + F // 2
    margin = ft["edge_margin"]
    sscale = float(np.percentile(sc[pas_c], 90)) + 1e-6
    jitter = rng.random((n, n)).astype(np.float32)
    cache: dict = {}

    def score_grid(tier: int, k: int, near=None) -> np.ndarray:
        r = float(tiers[str(tier)]["radius"])
        key = (tier, k)
        if key not in cache:
            rc = max(1, int(round(r / F)))
            frac = noise.blur(bc, rc, 1)
            dry = noise.blur(dc, rc, 1)
            flat = noise.blur(sc, rc, 1)
            inreg = noise.blur((reg_c == k).astype(np.float32), rc, 1)
            near_w = noise.blur(wc, rc + int(60 / F), 1)
            in_w = noise.blur(wc, rc, 1)
            valid = (dry >= ft["site_buildable_min"]) & (inreg >= 0.92) & pas_c & (reg_c == k)
            valid &= (cx_t >= r + margin) & (cy_t >= r + margin) & (cx_t < S - r - margin) & (cy_t < S - r - margin)
            sc_ = (1.0 - np.clip(flat / sscale, 0, 2)) + ft["site_water_bonus"] * ((near_w > 0.004) & (in_w < 0.08))
            sc_ = sc_ + frac * 0.5 + ft["site_noise"] * jitter
            cache[key] = np.where(valid, sc_, -np.inf).astype(np.float64)
        g = cache[key]
        if near is not None:
            d = np.hypot(cx_t - near[0], cy_t - near[1]) / 400.0
            g = g - d * 1.5
        return g

    spacer = Spacer(120)
    placed: list[dict] = []

    def place(sid: str, name: str, tier: int, k: int, named: bool, near=None, accept=None) -> dict:
        r = float(tiers[str(tier)]["radius"])
        sp = float(tiers[str(tier)]["spacing"])
        g = score_grid(tier, k, near)
        flat = g.ravel()
        order = np.argsort(-flat, kind="stable")
        relax = 1.0
        for _attempt in range(6):
            for ci in order[:6000].tolist():
                if not np.isfinite(flat[ci]):
                    break
                x, y = int(cx_t.flat[ci]), int(cy_t.flat[ci])
                ok = True
                for s in placed:
                    need = max(r + s["radius"] + ft["settlement_margin"], min(sp, s["spacing"]) * relax)
                    if _dist((x, y), (s["x"], s["y"])) < need:
                        ok = False
                        break
                if not ok:
                    continue
                if accept is not None and not accept(x, y):
                    continue
                # generic settlements get name "" here; dressing.py (Step 11) names them from design/world_dressing.json
                s = {"id": sid, "name": name, "tier": tier, "tier_name": TIER_NAME[tier],
                     "region": W.regions[k - 1]["id"], "x": x, "y": y, "radius": int(r), "spacing": sp,
                     "named": named}
                placed.append(s)
                return s
            relax *= 0.85
            W.warnings.append(f"settlement {sid}: spacing relaxed to {relax:.2f}× to fit in {W.regions[k - 1]['id']}")
        raise WorldGenError(f"world_blueprint.json :: {W.regions[k - 1]['id']} :: counts.{TIER_NAME[tier]} :: "
                            f"no valid site for {sid} (tier {tier}, radius {r:.0f}); lower tiers.{tier}.radius, "
                            "features.site_buildable_min or move the region's settlements")

    named = {ns["id"]: ns for ns in bp["named_settlements"]}
    st = bp["start"]
    used: dict[tuple[int, int], int] = {}
    mv = named[st["mournvale"]]
    mourn = place(mv["id"], mv["name"], mv["tier"], _region_by_id(W, mv["region"]), True, mv.get("near"))
    used[(mourn["tier"], _region_by_id(W, mv["region"]))] = 1
    for nid in sorted(named, key=lambda i: (-named[i]["tier"], i)):
        if nid in (st["mournvale"], st["halvern"]):
            continue
        ns = named[nid]
        k = _region_by_id(W, ns["region"])
        place(ns["id"], ns["name"], ns["tier"], k, True, ns.get("near"))
        used[(ns["tier"], k)] = used.get((ns["tier"], k), 0) + 1
    hv = named[st["halvern"]]
    kh = _region_by_id(W, hv["region"])
    lo_r, hi_r = st["halvern_road_dist"]
    rb_probe = None

    def halvern_ok(x: int, y: int) -> bool:
        nonlocal rb_probe
        d = _dist((x, y), (mourn["x"], mourn["y"]))
        if d < st["halvern_min_straight"] or d > hi_r:
            return False
        if rb_probe is None:
            rb_probe = roads.RoadBuilder(W)
        p = rb_probe.route((mourn["x"], mourn["y"]), (x, y))
        pa = np.array(p)
        length = float(np.hypot(np.diff(pa % S), np.diff(pa // S)).sum())
        # leave margin for the final network route (junction snapping can lengthen it)
        return lo_r * 1.05 <= length <= hi_r * 0.9
    place(hv["id"], hv["name"], hv["tier"], kh, True, hv.get("near"), halvern_ok)
    used[(hv["tier"], kh)] = used.get((hv["tier"], kh), 0) + 1
    for tier in (5, 4, 3, 2, 1):
        for k, r in enumerate(W.regions, start=1):
            want = int(r["counts"][TIER_NAME[tier]]) - used.get((tier, k), 0)
            if want < 0:
                raise WorldGenError(f"world_blueprint.json :: {r['id']} :: counts.{TIER_NAME[tier]} :: "
                                    "fewer than the named settlements placed there")
            for i in range(want):
                sid = f"{TIER_NAME[tier]}_{r['id']}_{i + 1}"
                place(sid, "", tier, k, False)
    W.settlements = placed
    for s in placed:
        _paint_disc(W.reserved, s["x"], s["y"], s["radius"])
        spacer.add(s["x"], s["y"])


def stamp_settlements(W) -> None:
    """Central square terrain + plot plan placeholder (Step 43 refines)."""
    cob, dirt = W.tid("road_cobble"), W.tid("road_dirt")
    for s in W.settlements:
        q = SQUARE[s["tier"]]
        x0, y0 = s["x"] - q // 2, s["y"] - q // 2
        sub = W.terrain[y0:y0 + q, x0:x0 + q]
        dry = ~W.T.solid[sub] & (W.T.water_depth[sub] == 0)
        sub[dry] = cob if s["tier"] >= 3 else dirt
        r = s["radius"]
        s["reserved_rect"] = [s["x"] - r, s["y"] - r, 2 * r, 2 * r]
        s["square_rect"] = [x0, y0, q, q]
        s["walls"] = WALLS[s["tier"]]


def plot_gates(W, graph: dict) -> None:
    S = W.size
    by = {s["id"]: s for s in W.settlements}
    for s in W.settlements:
        s["gates"] = []
    for e in graph["edges"]:
        for end, pts in ((e["a"], e["polyline"]), (e["b"], list(reversed(e["polyline"])))):
            s = by.get(end)
            if s is None:
                continue
            for x, y in pts:
                if _dist((x, y), (s["x"], s["y"])) >= s["radius"]:
                    g = [int(x), int(y)]
                    if g not in s["gates"]:
                        s["gates"].append(g)
                    break
    for s in W.settlements:
        s["gates"].sort()
        s["road_entries"] = [list(g) for g in s["gates"]]
        del s["spacing"]
    _ = S


# ------------------------------------------------------------------------------------------- POIs and zones

class Picker:
    """Candidate tiles on a 4-tile lattice, filtered by masks, visited in a seeded random order."""

    def __init__(self, W, stage: str) -> None:
        self.W = W
        self.rng = W.rng(stage)
        S = W.size
        ft = W.bp["features"]
        pas = passable(W) & W.main_label
        water = W.T.water_depth[W.terrain] > 0
        res = W.reserved.copy()
        free = pas & ~water & ~W.road
        m = ft["edge_margin"]
        free[:m, :] = False
        free[-m:, :] = False
        free[:, :m] = False
        free[:, -m:] = False
        self.free = free
        self.res = res
        ys, xs = np.nonzero(free[F // 2::F, F // 2::F])
        self.xs = xs * F + F // 2
        self.ys = ys * F + F // 2
        self.reg = W.region[self.ys, self.xs]

    def candidates(self, k: int | None, extra=None) -> list[tuple[int, int]]:
        sel = np.ones(self.xs.size, dtype=bool) if k is None else (self.reg == k)
        if extra is not None:
            sel &= extra(self.xs, self.ys)
        idx = np.flatnonzero(sel)
        idx = idx[self.rng.permutation(idx.size)]
        return list(zip(self.xs[idx].tolist(), self.ys[idx].tolist()))


def _settle_clear(W, x: int, y: int, margin: float) -> bool:
    for s in W.settlements:
        if _dist((x, y), (s["x"], s["y"])) < s["radius"] + margin:
            return False
    return True


def _road_dist_grid(W, max_tiles: int) -> np.ndarray:
    """Approximate distance to the nearest road tile in tiles (coarse dilation), capped at max_tiles + F."""
    rc = noise.downsample_mean(W.road.astype(np.float32), F) > 0
    dist = np.full(rc.shape, np.inf, dtype=np.float32)
    dist[rc] = 0
    cur = rc.copy()
    for step in range(1, int(max_tiles / F) + 2):
        nxt = cur.copy()
        nxt[1:, :] |= cur[:-1, :]
        nxt[:-1, :] |= cur[1:, :]
        nxt[:, 1:] |= cur[:, :-1]
        nxt[:, :-1] |= cur[:, 1:]
        dist[nxt & ~cur] = step * F
        cur = nxt
    return dist


def place_features(W) -> None:
    # only resource props here; nature scatter (trees, boulders, ...) is added by dressing.py (Step 11)
    bp = W.bp
    ft = bp["features"]
    st = bp["start"]
    S = W.size
    by_id = {s["id"]: s for s in W.settlements}
    mourn = by_id[st["mournvale"]]
    pk = Picker(W, "pois")
    rdist = _road_dist_grid(W, max(ft["camp_road"][1], ft["shrine_road_max"]) + 16)

    def road_d(xs, ys):
        return rdist[np.clip(ys // F, 0, rdist.shape[0] - 1), np.clip(xs // F, 0, rdist.shape[1] - 1)]

    all_sp = Spacer(64)
    kind_sp: dict[str, Spacer] = {}
    pois: list[dict] = []

    def take(kind: str, sub: str, k: int, n: int, spacing: float, extra=None, accept=None,
             other_min: float = 30.0, margin: float | None = None) -> list[dict]:
        sp = kind_sp.setdefault(kind, Spacer(max(32.0, spacing)))
        out = []
        mg = ft["settlement_margin"] if margin is None else margin
        if n <= 0:
            return out
        for x, y in pk.candidates(k, extra):
            if not _settle_clear(W, x, y, mg):
                continue
            if not sp.ok(x, y, spacing) or not all_sp.ok(x, y, other_min):
                continue
            if accept is not None and not accept(x, y):
                continue
            sp.add(x, y)
            all_sp.add(x, y)
            out.append({"kind": kind, "subkind": sub, "x": int(x), "y": int(y),
                        "region": W.regions[int(W.region[y, x]) - 1]["id"], "isolated": False})
            if len(out) >= n:
                break
        if len(out) < n:
            ex = WorldGenError(f"world_blueprint.json :: {W.regions[k - 1]['id'] if k else '-'} :: {kind} :: "
                                f"placed only {len(out)} of {n} (spacing {spacing:.0f}); lower the count or the "
                                "features spacing")
            ex.partial = out            # accepted points stay placed (spacers keep them); callers may continue
            raise ex
        return out

    kg = _region_by_id(W, mourn["region"])
    # --- start POIs -------------------------------------------------------------------------------
    ring = st["gallows_hill_dist"]
    best = None
    pas = passable(W)
    for d in range(int(ring[0]), int(ring[1]) + 1):
        for a in range(0, 360, 6):
            x = int(round(mourn["x"] + d * math.cos(math.radians(a))))
            y = int(round(mourn["y"] + d * math.sin(math.radians(a))))
            if not pas[y, x] or W.road[y, x] or not (ring[0] <= _dist((x, y), (mourn["x"], mourn["y"])) <= ring[1]):
                continue
            v = float(W.h[y, x])
            if best is None or v > best[0]:
                best = (v, x, y)
    if best is None:
        raise WorldGenError("start :: gallows_hill_dist :: no passable tile in the ring around Mournvale")
    _, gx, gy = best
    # raise a hill so Gallows Hill is a strict local height maximum whatever the slope around it
    # (height/minimap layer only; terrain ids are not touched): a cone peaking just above the
    # highest tile within 6, only ever raising heights
    R = 12
    yy, xx = np.mgrid[gy - R:gy + R + 1, gx - R:gx + R + 1]
    dist = np.sqrt((xx - gx) ** 2 + (yy - gy) ** 2).astype(np.float32)
    win = W.h[gy - R:gy + R + 1, gx - R:gx + R + 1]
    peak = np.float32(max(float(win[dist <= 6].max()), float(W.h[gy, gx]) + 0.04) + 0.01)
    cone = np.where(dist <= R, peak - np.float32(0.004) * dist, np.float32(-1.0)).astype(np.float32)
    W.h[gy - R:gy + R + 1, gx - R:gx + R + 1] = np.maximum(win, cone)
    gallows = {"id": "gallows_hill", "kind": "start", "subkind": "gallows", "x": gx, "y": gy,
               "region": mourn["region"], "isolated": False, "start": True}
    all_sp.add(gx, gy)
    lo_c, hi_c = st["hollow_crypt_dist"]

    def crypt_ok(x, y):
        return lo_c <= _dist((x, y), (mourn["x"], mourn["y"])) <= hi_c
    crypt = take("dungeon", "crypt", kg, 1, ft["poi_spacing"], accept=crypt_ok)[0]
    crypt.update({"id": "hollow_crypt", "start": True})
    pois += [gallows, crypt]
    # --- shrines (≥ 1 per region, ≥ shrine_spacing apart, near roads) ------------------------------
    shrines = []
    for k, r in enumerate(W.regions, start=1):
        n = int(r["counts"]["shrines"])
        near = None if not W.road.any() else (lambda xs, ys: road_d(xs, ys) <= ft["shrine_road_max"])
        try:
            got = take("shrine", "grave_shrine", k, n, ft["shrine_spacing"], extra=near)
        except WorldGenError:
            got = take("shrine", "grave_shrine", k, n, ft["shrine_spacing"])      # region without roads
        shrines += got
    for i, s in enumerate(shrines, start=1):
        s["id"] = f"shrine_{i:02d}"
    W.shrines = shrines
    # --- dungeons, camps, ruins, nests --------------------------------------------------------------
    for k, r in enumerate(W.regions, start=1):
        kinds = r["dungeon_kinds"]
        n = int(r["counts"]["dungeons"]) - (1 if k == kg else 0)
        got = take("dungeon", "", k, n, ft["poi_spacing"])
        for i, p in enumerate(got):
            p["subkind"] = kinds[i % len(kinds)]
        pois += got
    for k, r in enumerate(W.regions, start=1):
        lo, hi = ft["camp_road"]
        n = int(r["counts"]["camps"])
        near_road = (lambda xs, ys: (road_d(xs, ys) >= lo) & (road_d(xs, ys) <= hi))
        got = []
        for extra, margin, note in ((near_road, ft["camp_settlement_min"] - 40, ""),
                                    (None, ft["camp_settlement_min"] - 40, "without the road-distance rule"),
                                    (None, 60, "with a 60-tile settlement margin")):
            try:
                got = take("camp", "outlaw_camp", k, n - len(got), ft["camp_spacing"], extra=extra,
                           margin=margin) + got
                if note:
                    W.warnings.append(f"{r['id']}: camps placed {note}")
                break
            except WorldGenError as ex:
                partial = getattr(ex, "partial", [])
                got += partial
        else:
            raise WorldGenError(f"world_blueprint.json :: {r['id']} :: counts.camps :: could not place {n} camps")
        pois += got
    for k, r in enumerate(W.regions, start=1):
        pois += take("ruin", "ruin", k, int(ft["ruins_per_region"]), ft["ruin_spacing"])
    nests = []
    for k, r in enumerate(W.regions, start=1):
        nk = r["nest_kinds"]
        got = take("nest", "", k, int(r["counts"]["nests"]), ft["nest_spacing"], margin=60)
        for i, p in enumerate(got):
            p["subkind"] = nk[i % len(nk)]
            p["families"] = [r["families"][i % len(r["families"])]]
        nests += got
    pois += nests
    # ids per kind, in placement order
    cnt: dict[str, int] = {}
    for p in pois:
        if "id" in p:
            continue
        cnt[p["kind"]] = cnt.get(p["kind"], 0) + 1
        p["id"] = f"{p['kind']}_{cnt[p['kind']]:02d}"
    W.pois = pois
    _graveyards(W, [p for p in pois if p["kind"] == "nest" and p["subkind"] == "graveyard"])
    _levels(W, pois + shrines)
    _resources(W, pk, kind_sp, all_sp)
    _spawn_zones(W, nests)


def _region_entrances(W) -> dict[int, tuple[int, int]]:
    """Entrance of each region = its tile nearest to Mournvale (start region: Mournvale itself)."""
    st = W.bp["start"]
    m = next(s for s in W.settlements if s["id"] == st["mournvale"])
    reg8 = W.region[4::8, 4::8]
    ys, xs = np.mgrid[4:W.size:8, 4:W.size:8]
    out = {}
    for k in range(1, W.nreg + 1):
        sel = reg8 == k
        d = np.where(sel, np.hypot(xs - m["x"], ys - m["y"]), np.inf)
        i = int(np.argmin(d))
        out[k] = (int(xs.flat[i]), int(ys.flat[i]))
    out[W.region_index[m["region"]]] = (m["x"], m["y"])
    return out


def _levels(W, items: list[dict]) -> None:
    ent = _region_entrances(W)
    rng = W.rng("poi_levels")
    for k, r in enumerate(W.regions, start=1):
        lo, hi = r["levels"]
        its = [p for p in items if p["region"] == r["id"]]
        if not its:
            continue
        ex, ey = ent[k]
        dist = [(_dist((p["x"], p["y"]), (ex, ey)) * (1.0 + 0.15 * (rng.random() - 0.5)), i)
                for i, p in enumerate(its)]
        dist.sort()
        for rank, (_, i) in enumerate(dist):
            t = (rank + 0.5) / len(its)
            its[i]["level"] = int(min(hi, max(lo, round(lo + (hi - lo) * t))))


def _graveyards(W, gys: list[dict]) -> None:
    gy_t = W.tid("graveyard")
    stones = [W.props[f"gravestone_{i}"] for i in range(1, 5) if f"gravestone_{i}" in W.props]
    rng = W.rng("graveyards")
    for g in gys:
        m = np.zeros_like(W.reserved)
        _paint_disc(m, g["x"], g["y"], 7)
        ok = m & ~W.T.solid[W.terrain] & (W.T.water_depth[W.terrain] == 0) & ~W.road & ~W.reserved
        W.terrain[ok] = gy_t
        ys, xs = np.nonzero(ok)
        pick = rng.permutation(ys.size)[:8]
        for j in pick.tolist():
            x, y = int(xs[j]), int(ys[j])
            if (x, y) == (g["x"], g["y"]) or not stones:
                continue
            if abs(x - g["x"]) <= 1 and abs(y - g["y"]) <= 1:
                continue
            W.object[y, x] = stones[j % len(stones)]


def _ore_for(W, levels) -> str:
    mid = (levels[0] + levels[1]) / 2
    for lv, ore in W.bp["features"]["ore_by_level"]:
        if mid <= lv:
            return ore
    return W.bp["features"]["ore_by_level"][-1][1]


def _resources(W, pk: Picker, kind_sp: dict, all_sp: Spacer) -> None:
    ft = W.bp["features"]
    rng = W.rng("resources")
    rad = float(ft["resource_radius"])
    water = W.T.water_depth[W.terrain] > 0
    shallow = W.T.water_depth[W.terrain] == 1
    shore = water.copy()
    for _ in range(3):
        s2 = shore.copy()
        s2[1:, :] |= shore[:-1, :]
        s2[:-1, :] |= shore[1:, :]
        s2[:, 1:] |= shore[:, :-1]
        s2[:, :-1] |= shore[:, 1:]
        shore = s2
    rock = W.terrain == W.tid("rock")
    rock_near = noise.blur(rock.astype(np.float32), 6, 1) > 0.05
    zones = []
    sp = kind_sp.setdefault("resource", Spacer(64))
    for k, r in enumerate(W.regions, start=1):
        want = dict(ft["resources_default"])
        want.update(r.get("resources", {}))
        for kind in ("ore", "herbs", "fishing"):
            n = int(want[kind])
            got = 0
            if kind == "fishing":
                extra = (lambda xs, ys: shore[ys, xs])
            elif kind == "ore":
                extra = (lambda xs, ys: rock_near[ys, xs])
            else:
                extra = None
            cands = pk.candidates(k, extra)
            if kind == "ore" and len(cands) < n * 4:
                cands += pk.candidates(k)
            for x, y in cands:
                if got >= n:
                    break
                if not _settle_clear(W, x, y, 10) or not sp.ok(x, y, 70) or not all_sp.ok(x, y, 24):
                    continue
                props = _resource_props(W, kind, x, y, rad, r, rng, water, shallow)
                if not props:
                    continue
                sp.add(x, y)
                all_sp.add(x, y)
                sub = _ore_for(W, r["levels"]) if kind == "ore" else ("herb" if kind == "herbs" else "fish")
                zones.append({"id": "", "kind": kind, "subkind": sub, "x": int(x), "y": int(y), "r": int(rad),
                              "region": r["id"], "props": len(props)})
                got += 1
            if got < n:
                W.warnings.append(f"{r['id']}: placed {got} of {n} {kind} resource zones")
    for i, z in enumerate(zones, start=1):
        z["id"] = f"res_{i:03d}"
    W.resource_zones = zones


def _resource_props(W, kind, x, y, rad, r, rng, water, shallow) -> list[tuple[int, int]]:
    S = W.size
    m = np.zeros((S, S), dtype=bool)
    _paint_disc(m, x, y, rad)
    if kind == "fishing":
        free = ~W.road & ~W.reserved & (W.object == 0)       # never on fords or inside settlements
        cand = m & shallow & free
        if not cand.any():
            cand = m & water & free
        names = ["fishing_ripple_1", "fishing_ripple_2"]
        n = 2
    else:
        cand = m & ~W.T.solid[W.terrain] & ~water & ~W.road & ~W.reserved & (W.object == 0)
        if kind == "ore":
            ore = _ore_for(W, r["levels"])
            names = [f"ore_{ore}_1", f"ore_{ore}_2"]
            n = int(rng.integers(3, 7))
        else:
            names = ["herb_patch_1", "herb_patch_2", "herb_patch_3"]
            n = int(rng.integers(4, 8))
    ids = [W.props[nm] for nm in names if nm in W.props]
    ys, xs = np.nonzero(cand)
    if ys.size < n or not ids:
        return []
    out = []
    for j in rng.permutation(ys.size)[:n].tolist():
        px, py = int(xs[j]), int(ys[j])
        W.object[py, px] = ids[len(out) % len(ids)]
        out.append((px, py))
    return out


def _spawn_zones(W, nests: list[dict]) -> None:
    ft = W.bp["features"]
    st = W.bp["start"]
    rng = W.rng("spawn_zones")
    mourn = next(s for s in W.settlements if s["id"] == st["mournvale"])
    kg = W.region_index[mourn["region"]]
    pk = Picker(W, "spawn_zone_sites")
    r_lo, r_hi = ft["zone_radius"]
    zones = []
    sp = Spacer(ft["zone_spacing"])
    ent = _region_entrances(W)
    fz_lo, fz_hi = st["first_zone_dist"]
    for k, r in enumerate(W.regions, start=1):
        n = int(r["counts"]["spawn_zones"])
        lo, hi = r["levels"]
        mine = []
        cands = pk.candidates(k)
        if k == kg:
            # first zones (levels 1–3) in the 60–150 ring; no Greymoor zone closer than the ring
            span = max(1, hi - lo + 1)
            need_first = int(math.ceil(n * (st["first_zone_levels"][1] - lo + 1) / span))
            ring = [(x, y) for x, y in cands if fz_lo + 8 <= _dist((x, y), (mourn["x"], mourn["y"])) <= fz_hi - 8]
            rest = [(x, y) for x, y in cands if _dist((x, y), (mourn["x"], mourn["y"])) > fz_hi + 8]
            phases = [(ring, need_first), (rest, n - need_first)]
        else:
            phases = [(cands, n)]
        for pool, want in phases:
            got = 0
            for x, y in pool:
                if got >= want:
                    break
                zr = float(r_lo + (r_hi - r_lo) * rng.random())
                if not _settle_clear(W, x, y, zr + 4) or not sp.ok(x, y, ft["zone_spacing"]):
                    continue
                sp.add(x, y)
                mine.append({"x": int(x), "y": int(y), "r": int(round(zr))})
                got += 1
            if got < want:
                raise WorldGenError(f"world_blueprint.json :: {r['id']} :: counts.spawn_zones :: placed {got} "
                                    f"of {want}; lower the count or features.zone_spacing")
        ex, ey = ent[k]
        order = sorted(range(len(mine)), key=lambda i: (_dist((mine[i]["x"], mine[i]["y"]), (ex, ey))
                                                         * (1.0 + (0.0 if k == kg else 0.15 * (rng.random() - 0.5))), i))
        spread = int(ft["zone_level_spread"])
        fams = r["families"]
        rnests = [p for p in nests if p["region"] == r["id"]]
        for rank, i in enumerate(order):
            z = mine[i]
            t = (rank + 0.5) / len(mine)
            lvl = int(min(hi, max(lo, round(lo + (hi - lo) * t))))
            fa = [fams[int(rng.integers(len(fams)))]]
            if len(fams) > 1 and rng.random() < 0.5:
                f2 = fams[int(rng.integers(len(fams)))]
                if f2 != fa[0]:
                    fa.append(f2)
            near = sorted(rnests, key=lambda p: (_dist((p["x"], p["y"]), (z["x"], z["y"])), p["id"]))
            nest = near[0]["id"] if near and _dist((near[0]["x"], near[0]["y"]), (z["x"], z["y"])) \
                <= ft["zone_nest_link"] else ""
            cap = int(3 + round(z["r"] / 10) + (1 if nest else 0))
            z.update({"region": r["id"], "shape": "circle", "level": lvl,
                      "levels": [max(lo, lvl - spread), min(hi, lvl + spread)],
                      "families": sorted(fa), "ambient": bool(r.get("ambient_monsters", True)),
                      "cap": cap, "density": round(cap / (math.pi * z["r"] ** 2) * 1000.0, 3), "nest": nest})
            zones.append(z)
    for i, z in enumerate(zones, start=1):
        z["id"] = f"zone_{i:03d}"
    W.spawn_zones = zones


# ------------------------------------------------------------------------------------------- checks

def level_histogram(W) -> np.ndarray:
    hist = np.zeros(101, dtype=np.int64)
    for z in W.spawn_zones:
        hist[z["levels"][0]:z["levels"][1] + 1] += 1
    return hist


def final_checks(W) -> list[str]:
    """Counts, coverage, start-area guarantees, connectivity, roads. Returns failure messages; fills W.start_rows."""
    bp = W.bp
    st = bp["start"]
    S = W.size
    fails: list[str] = []
    rows: list[tuple[str, str, str, bool]] = []
    by = {s["id"]: s for s in W.settlements}
    pois = {p["id"]: p for p in W.pois}
    # counts by tier
    for name, want in (("capital", 1), ("city", 5), ("town", 9), ("village", 12), ("hamlet", 8)):
        got = sum(1 for s in W.settlements if s["tier_name"] == name)
        rows.append((f"settlements: {name}", str(got), f"= {want}", got == want))
    for nid in ("solenne", st["halvern"], st["mournvale"]):
        rows.append((f"named settlement {nid}", "present" if nid in by else "missing", "present", nid in by))
    tot = {"spawn zones": (len(W.spawn_zones), 400), "shrines": (len(W.shrines), 40),
           "dungeons": (sum(1 for p in W.pois if p["kind"] == "dungeon"), 60),
           "camps": (sum(1 for p in W.pois if p["kind"] == "camp"), 12)}
    for name, (got, want) in tot.items():
        rows.append((f"total {name}", str(got), f"≈ {want} ±10%", abs(got - want) <= 0.1 * want + 1e-9))
    hist = level_histogram(W)
    low = [lv for lv in range(1, 101) if hist[lv] < 3]
    rows.append(("levels 1–100 with ≥ 3 zones", f"min {int(hist[1:].min())}",
                 "every level ≥ 3", not low))
    per_region_ok = all(sum(1 for s in W.shrines if s["region"] == r["id"]) >= 1 for r in W.regions)
    rows.append(("shrines ≥ 1 per region", "yes" if per_region_ok else "no", "yes", per_region_ok))
    sh = W.shrines
    mind = min((_dist((a["x"], a["y"]), (b["x"], b["y"])) for i, a in enumerate(sh) for b in sh[i + 1:]),
               default=1e9)
    rows.append(("shrine spacing", f"{mind:.0f}", f"≥ {bp['features']['shrine_spacing']}",
                 mind >= bp["features"]["shrine_spacing"] - 1e-6))
    # safe zones
    bad = [z["id"] for z in W.spawn_zones for s in W.settlements
           if _dist((z["x"], z["y"]), (s["x"], s["y"])) < s["radius"] + z["r"]]
    rows.append(("no spawn zone inside a settlement radius", str(len(bad)), "0", not bad))
    # start area
    m = by.get(st["mournvale"])
    if m:
        rows.append(("Mournvale tier 1–2 in Greymoor", f"tier {m['tier']}, {m['region']}", "tier 1–2, start region",
                     m["tier"] in (1, 2) and W.regions[W.region_index[m["region"]] - 1].get("start", False)))
        g = pois.get("gallows_hill")
        if g:
            d = _dist((g["x"], g["y"]), (m["x"], m["y"]))
            lo, hi = st["gallows_hill_dist"]
            hwin = W.h[g["y"] - 4:g["y"] + 5, g["x"] - 4:g["x"] + 5]
            local = float(W.h[g["y"], g["x"]]) >= float(hwin.max()) - 1e-7
            rows.append(("Gallows Hill distance", f"{d:.1f}", f"{lo}–{hi}", lo <= d <= hi))
            rows.append(("Gallows Hill on a local height maximum", "yes" if local else "no", "yes", local))
        c = pois.get("hollow_crypt")
        if c:
            d = _dist((c["x"], c["y"]), (m["x"], m["y"]))
            lo, hi = st["hollow_crypt_dist"]
            rows.append(("Hollow Crypt distance (in Greymoor)", f"{d:.1f}, {c['region']}", f"{lo}–{hi}",
                         lo <= d <= hi and c["region"] == m["region"]))
        h = by.get(st["halvern"])
        if h:
            rd = roads.graph_distance(W.roads, m["id"], h["id"])
            lo, hi = st["halvern_road_dist"]
            sd = _dist((h["x"], h["y"]), (m["x"], m["y"]))
            rows.append(("Halvern tier 3", f"tier {h['tier']}, {h['region']}", "3", h["tier"] == 3))
            rows.append(("Halvern road distance", f"{rd:.0f}", f"{lo}–{hi}", lo <= rd <= hi))
            rows.append(("Halvern straight distance", f"{sd:.0f}", f"≥ {st['halvern_min_straight']}",
                         sd >= st["halvern_min_straight"]))
        flo, fhi = st["first_zone_levels"][1], st["first_zone_dist"]
        first = [z for z in W.spawn_zones if z["level"] <= flo]
        far = [z["id"] for z in first if not (fhi[0] <= _dist((z["x"], z["y"]), (m["x"], m["y"])) <= fhi[1])]
        rows.append((f"first zones (levels ≤ {flo}) {fhi[0]}–{fhi[1]} from Mournvale",
                     f"{len(first)} zones, {len(far)} outside", "≥ 3 zones, 0 outside", len(first) >= 3 and not far))
    # connectivity from Mournvale over non-solid tiles (terrain + solid props)
    pas = passable(W)
    lab, _ = cc.label(pas)
    if m and pas[m["y"], m["x"]]:
        main = int(lab[m["y"], m["x"]])
        targets = ([("settlement", s["id"], s["x"], s["y"], False) for s in W.settlements]
                   + [("shrine", s["id"], s["x"], s["y"], s.get("isolated", False)) for s in W.shrines]
                   + [(p["kind"], p["id"], p["x"], p["y"], p.get("isolated", False)) for p in W.pois
                      if p["kind"] in ("dungeon", "start") or p.get("start")])
        unreach = [f"{k} {i} ({x},{y})" for k, i, x, y, iso in targets
                   if not iso and int(lab[y, x]) != main]
        rows.append(("connectivity from Mournvale", f"{len(unreach)} unreachable", "0", not unreach))
        for u in unreach[:12]:
            fails.append(f"connectivity :: {u} is not reachable from Mournvale over non-solid tiles")
    else:
        rows.append(("connectivity from Mournvale", "Mournvale tile is solid", "passable", False))
        fails.append("connectivity :: Mournvale's centre tile is solid (walled off or overwritten)")
    ncomp = roads.graph_components(W.roads, [s["id"] for s in W.settlements])
    rows.append(("roads connect all settlements", f"{ncomp} network(s)", "1", ncomp == 1))
    for name, val, rule, ok in rows:
        if not ok and not name.startswith("connectivity"):
            fails.append(f"check :: {name} :: {val} (rule {rule})")
    W.start_rows = rows
    W.level_hist = hist
    _ = S
    return fails
