"""dressing.py — Step 11 world dressing, run after the Part B features and before the overrides:

- settlement names for the generic settlements (pools per region in design/world_dressing.json) + the
  `datafiles/data/text/en_world.json` text keys the runtime shows (`world.region.<id>`, `world.settlement.<id>`);
- settlement buildings and walls BAKED into the bin (terrain floors + object pieces with the Step 09 stamp rules of
  tools/structure_defs.py, the same rules as scr_bld), recorded in world_meta `structures` with `baked: true` so the
  runtime registers them as structure instances (roof fade, doors, ruin/burn) without stamping them again;
- the overworld `placements` of datafiles/data/maps.json (test portals near the start), resolved to tiles: structure
  placements are baked like buildings (their doors' target_map make portals at runtime), prop placements write the
  prop and a meta `portals` row; every placement adds a meta `entrances` row (the free tile in front);
- nature scatter (trees, bushes, boulders, flowers, reeds, gravestones…) in the object layer: one candidate per
  3×3 block, anchors only in the block's first two rows/columns, so the last row and column of every block stay free
  (walkable lanes; connectivity is re-checked by final_checks anyway).

Determinism: stage RNG streams (names, buildings) + rng_hash_v for the scatter. Docs: docs/systems/worldgen.md
(Step 11 section), docs/schemas/world_dressing.md.
"""
from __future__ import annotations

import hashlib
import math
import sys

import numpy as np

from common import ROOT, TOOLS, WorldGenError, read_json, rng_hash_v, write_json

sys.path.insert(0, str(TOOLS))
import core_ref  # noqa: E402
import structure_defs as SD  # noqa: E402

DRESSING_PATH = ROOT / "design" / "world_dressing.json"
MAPS_PATH = ROOT / "datafiles" / "data" / "maps.json"
TEXT_PATH = ROOT / "datafiles" / "data" / "text" / "en_world.json"


def _err(field: str, msg: str, file: str = "world_dressing.json") -> WorldGenError:
    return WorldGenError(f"{file} :: {field} :: {msg}")


# ------------------------------------------------------------------------------------------- loading

def load(W) -> dict:
    """design/world_dressing.json, validated against the world (regions, structure ids, prop names, terrains)."""
    if not DRESSING_PATH.exists():
        raise _err("-", "missing (design/world_dressing.json)")
    D = read_json(DRESSING_PATH)
    if not isinstance(D, dict) or D.get("schema") != 1:
        raise _err("schema", "must be 1")
    for k in ("names", "buildings", "walls", "portals", "scatter"):
        if not isinstance(D.get(k), dict):
            raise _err(k, "missing block")
    nm = D["names"]
    pools = nm.get("pools", {})
    for r in W.regions:
        p = nm.get("pool_of_region", {}).get(r["id"])
        if p not in pools:
            raise _err(f"names.pool_of_region.{r['id']}", f"unknown pool '{p}'")
    rows = SD.rows_by_id(SD.load())
    for t, tb in sorted(D["buildings"].get("tiers", {}).items()):
        for i, e in enumerate(tb.get("defs", [])):
            if not isinstance(e, list) or len(e) < 2 or e[0] not in rows:
                raise _err(f"buildings.tiers.{t}.defs[{i}]", f"must be [structure id, weight, max?] (got {e!r})")
    for c in D["walls"].get("culture", {}).values():
        if not any(n.startswith(c + "_wall_m") for n in W.props):
            raise _err("walls.culture", f"no wall pieces for culture '{c}'")
    for tname, e in sorted(D["scatter"].get("terrains", {}).items()):
        if tname not in W.T.index:
            raise _err(f"scatter.terrains.{tname}", "unknown terrain")
        for j, pe in enumerate(e.get("props", [])):
            if pe[0] not in W.props:
                raise _err(f"scatter.terrains.{tname}.props[{j}]", f"unknown prop '{pe[0]}'")
            fw, fh = W.prop_meta[pe[0]].get("footprint", [1, 1])
            if fw > 2 or fh > 2:
                raise _err(f"scatter.terrains.{tname}.props[{j}]", f"'{pe[0]}' footprint {fw}x{fh} > 2x2 (block lanes)")
    D["_sha256"] = hashlib.sha256(DRESSING_PATH.read_bytes()).hexdigest()
    return D


# ------------------------------------------------------------------------------------------- names + text

def name_settlements(W, D: dict) -> None:
    rng = W.rng("names")
    nm = D["names"]
    used = {s["name"] for s in W.settlements if s["name"]}
    every = sorted({n for p in nm["pools"].values() for n in p})
    for s in W.settlements:
        if not s["name"]:
            pool = nm["pools"][nm["pool_of_region"][s["region"]]]
            avail = [n for n in pool if n not in used] or [n for n in every if n not in used]
            if not avail:
                raise _err("names.pools", "not enough names for every settlement")
            s["name"] = avail[int(rng.integers(len(avail)))]
            used.add(s["name"])
        s["name_key"] = f"world.settlement.{s['id']}"


def write_text(W) -> None:
    """datafiles/data/text/en_world.json: region + settlement names (runtime T() keys)."""
    doc = {"schema": 1, "world": {
        "region": {r["id"]: r["name"] for r in W.regions},
        "settlement": {s["id"]: s["name"] for s in W.settlements},
    }}
    write_json(TEXT_PATH, doc)


# ------------------------------------------------------------------------------------------- baking structures

class Baker:
    """Writes a structure's intact stamp (structure_defs.stamp_plan = scr_bld bld__stamp) into the world layers."""

    def __init__(self, W) -> None:
        self.W = W
        self.rows = SD.rows_by_id(SD.load())
        self.closed = W.props.get("doorway_closed", 0)
        if not self.closed:
            raise WorldGenError("props_outdoor :: doorway_closed :: missing (build the structure art, Step 09)")

    def grid(self, sid: str, mirror: bool):
        return SD.grid_of(self.rows[sid], mirror)

    def doors(self, sid: str, mirror: bool) -> list[tuple[int, int, str]]:
        g = self.grid(sid, mirror)
        out = []
        for d in self.rows[sid].get("doors") or []:
            x, y = d["at"]
            if mirror:
                x = g.w - 1 - x
            out.append((x, y, SD.facing_of(d.get("facing", "down"), mirror)))
        return out

    def cells(self, sid: str, mirror: bool) -> list[tuple[int, int]]:
        g = self.grid(sid, mirror)
        return [(x, y) for y in range(g.h) for x in range(g.w) if g.at(x, y) is not None]

    def bake(self, sid: str, x0: int, y0: int, mirror: bool, source: str, extra: dict | None = None) -> dict:
        W = self.W
        S = W.size
        row = self.rows[sid]
        plan = SD.stamp_plan(row, x0, y0, mirror, W.prop_meta)
        for (cx, cy) in plan:
            wx, wy = x0 + cx, y0 + cy
            if not (0 <= wx < S and 0 <= wy < S):
                raise WorldGenError(f"structure {sid} at ({x0}, {y0}) :: cell ({wx}, {wy}) outside the map ({source})")
            W.object[wy, wx] = 0
        for (cx, cy), e in plan.items():
            wx, wy = x0 + cx, y0 + cy
            if e["floor"]:
                W.terrain[wy, wx] = W.T.id(e["floor"], f"structure {sid} floor")
            if e["wall"]:
                W.object[wy, wx] = self._pid(e["wall"], sid)
            elif e["door"]:
                W.object[wy, wx] = self.closed
        for (cx, cy), e in plan.items():
            if e["furniture"]:
                W.object[y0 + cy, x0 + cx] = self._pid(e["furniture"], sid)
        rec = {"id": sid, "x": int(x0), "y": int(y0), "mirror": bool(mirror), "source": source, "baked": True}
        if extra:
            rec.update(extra)
        W.structures.append(rec)
        return rec

    def _pid(self, name: str, sid: str) -> int:
        if name not in self.W.props:
            raise WorldGenError(f"structure {sid} :: prop '{name}' not in the art manifests (build the structure art)")
        return self.W.props[name]


def _dilate(m: np.ndarray, r: int) -> np.ndarray:
    out = m.copy()
    for _ in range(r):
        n = out.copy()
        n[1:, :] |= out[:-1, :]
        n[:-1, :] |= out[1:, :]
        n[:, 1:] |= out[:, :-1]
        n[:, :-1] |= out[:, 1:]
        out = n
    return out


def _free_ground(W) -> np.ndarray:
    """Dry, non-solid, buildable terrain with no object."""
    t = W.terrain
    return W.T.buildable[t] & ~W.T.solid[t] & (W.T.water_depth[t] == 0) & (W.object == 0)


def _fits(W, baker: Baker, sid: str, mirror: bool, x0: int, y0: int, ok: np.ndarray) -> bool:
    S = W.size
    for cx, cy in baker.cells(sid, mirror):
        x, y = x0 + cx, y0 + cy
        if not (0 <= x < S and 0 <= y < S) or not ok[y, x]:
            return False
    for dx, dy, fac in baker.doors(sid, mirror):
        ox, oy = SD.DIRS[fac]
        x, y = x0 + dx + ox, y0 + dy + oy
        if not (0 <= x < S and 0 <= y < S):
            return False
        t = W.terrain[y, x]
        if W.T.solid[t] or W.T.water_depth[t] > 0 or W.object[y, x] != 0:
            return False
    return True


def place_buildings(W, D: dict, baker: Baker) -> None:
    cfg = D["buildings"]
    if not cfg.get("bake", True):          # Step 43: town buildings come from the town plans at run time
        for s in W.settlements:
            s["buildings"] = 0
        W.stats["buildings"] = 0
        return
    rng = W.rng("buildings")
    S = W.size
    road1 = _dilate(W.road, 1)
    occ = np.zeros((S, S), dtype=bool)
    sp = int(cfg.get("spacing", 2))
    total = 0
    for s in W.settlements:
        tb = cfg["tiers"].get(str(s["tier"]))
        if not tb:
            continue
        want = int(tb["count"])
        defs = tb["defs"]
        cnt = {e[0]: 0 for e in defs}
        rad = s["radius"] - int(cfg.get("inner_margin", 6))
        qx, qy, qw, qh = s["square_rect"]
        x0b, y0b = max(0, s["x"] - rad), max(0, s["y"] - rad)
        x1b, y1b = min(S, s["x"] + rad + 1), min(S, s["y"] + rad + 1)
        ok = np.zeros((S, S), dtype=bool)
        yy, xx = np.mgrid[y0b:y1b, x0b:x1b]
        inside = (xx - s["x"]) ** 2 + (yy - s["y"]) ** 2 <= rad * rad
        ok[y0b:y1b, x0b:x1b] = inside
        area = ok.copy()
        area[max(0, qy - 2):qy + qh + 2, max(0, qx - 2):qx + qw + 2] = False
        ok = area & _free_ground(W) & ~road1 & ~occ
        placed = 0
        tries = want * int(cfg.get("attempts_per_building", 60))
        for _a in range(2 * tries):
            if placed >= want:
                break
            if _a == tries and placed < want * float(cfg.get("min_fraction", 0.5)):
                # marsh / rock / snow sites: fall back to any dry, walkable ground without objects
                t = W.terrain
                ok = area & ~W.T.solid[t] & (W.T.water_depth[t] == 0) & (W.object == 0) & ~road1 & ~occ
            elif _a == tries:
                break
            pool = [e for e in defs if len(e) < 3 or cnt[e[0]] < int(e[2])]
            if not pool:
                break
            wts = np.array([float(e[1]) for e in pool])
            sid = pool[int(rng.choice(len(pool), p=wts / wts.sum()))][0]
            row = baker.rows[sid]
            mirror = bool(row.get("mirror", False)) and bool(rng.random() < 0.5)
            g = baker.grid(sid, mirror)
            ang = rng.random() * 2 * math.pi
            dist = math.sqrt(rng.random()) * rad
            x0 = int(round(s["x"] + dist * math.cos(ang) - g.w / 2))
            y0 = int(round(s["y"] + dist * math.sin(ang) - g.h / 2))
            if not _fits(W, baker, sid, mirror, x0, y0, ok):
                continue
            baker.bake(sid, x0, y0, mirror, f"settlement:{s['id']}")
            bx0, by0 = max(0, x0 - sp), max(0, y0 - sp)
            occ[by0:y0 + g.h + sp, bx0:x0 + g.w + sp] = True
            ok[by0:y0 + g.h + sp, bx0:x0 + g.w + sp] = False
            cnt[sid] += 1
            placed += 1
        s["buildings"] = placed
        total += placed
        if placed < want * float(cfg.get("min_fraction", 0.5)):
            W.warnings.append(f"settlement {s['id']}: only {placed} of {want} buildings fit")
    W.stats["buildings"] = total


def build_walls(W, D: dict) -> None:
    """Palisade / stone ring just inside the settlement radius; gaps where roads cross (+ gate_clear), water, cliffs."""
    cfg = D["walls"]
    S = W.size
    road = _dilate(W.road, int(cfg.get("gate_clear", 1)))
    n_tiles = 0
    for s in W.settlements:
        cul = cfg["culture"].get(s["walls"]) if cfg.get("bake", True) else None
        if not cul:
            s["wall_tiles"] = 0
            continue
        R = s["radius"] - int(cfg.get("inset", 2))
        x0, y0 = s["x"] - R - 1, s["y"] - R - 1
        n = 2 * R + 3
        yy, xx = np.mgrid[y0:y0 + n, x0:x0 + n]
        disc = (xx - s["x"]) ** 2 + (yy - s["y"]) ** 2 <= R * R
        inner = disc.copy()
        for dy in (-1, 0, 1):
            for dx in (-1, 0, 1):
                inner &= np.roll(np.roll(disc, dy, axis=0), dx, axis=1)
        ring = disc & ~inner
        ys, xs = np.nonzero(ring)
        keep = np.zeros_like(ring)
        for y, x in zip(ys.tolist(), xs.tolist()):
            wx, wy = x0 + x, y0 + y
            if not (0 <= wx < S and 0 <= wy < S):
                continue
            t = W.terrain[wy, wx]
            if W.T.solid[t] or W.T.water_depth[t] > 0 or road[wy, wx] or W.object[wy, wx] != 0:
                continue
            keep[y, x] = True
        rows = ["".join("W" if keep[y, x] else " " for x in range(n)) for y in range(n)]
        row = {"id": f"wall_{s['id']}", "culture": cul, "footprint": rows, "legend": {"W": {"wall": "wall"}}}
        plan = SD.stamp_plan(row, x0, y0, False, W.prop_meta)
        for (cx, cy), e in plan.items():
            if e["wall"]:
                if e["wall"] not in W.props:
                    raise WorldGenError(f"walls :: {s['id']} :: piece '{e['wall']}' missing from the art")
                W.object[y0 + cy, x0 + cx] = W.props[e["wall"]]
        s["wall_tiles"] = int(keep.sum())
        n_tiles += s["wall_tiles"]
    W.stats["wall_tiles"] = n_tiles


# ------------------------------------------------------------------------------------------- portals (maps.json)

def place_portals(W, D: dict, baker: Baker) -> None:
    """maps.json overworld `placements` near a settlement: first free spot on rings outside its radius, south first."""
    W.portals, W.entrances = [], []
    if not MAPS_PATH.exists():
        return
    doc = read_json(MAPS_PATH)
    ow = next((r for r in doc.get("rows", []) if isinstance(r, dict) and r.get("kind") == "overworld"), None)
    if ow is None:
        return
    by = {s["id"]: s for s in W.settlements}
    lo, hi = D["portals"]["ring"]
    spacing = float(D["portals"].get("spacing", 8))
    S = W.size
    taken: list[tuple[int, int]] = []
    free = _free_ground(W) & ~_dilate(W.road, 1) & ~W.reserved
    walk = ~W.T.solid[W.terrain] & (W.T.water_depth[W.terrain] == 0) & (W.object == 0) & ~W.road
    angles = sorted(range(0, 360, 5), key=lambda a: (min(abs(a - 90), 360 - abs(a - 90)), a))
    for i, p in enumerate(ow.get("placements", [])):
        where = f"placements[{i}]"
        s = by.get(p.get("near"))
        if s is None:
            raise _err(f"{where}.near", f"unknown settlement '{p.get('near')}'", "maps.json")
        sid, prop = p.get("structure"), p.get("prop")
        if sid is not None and sid not in baker.rows:
            raise _err(f"{where}.structure", f"unknown structure '{sid}'", "maps.json")
        if prop is not None and prop not in W.props:
            raise _err(f"{where}.prop", f"unknown prop '{prop}'", "maps.json")
        spot = None
        for d in range(s["radius"] + int(lo), s["radius"] + int(hi) + 1):
            for a in angles:
                cx = int(round(s["x"] + d * math.cos(math.radians(a))))
                cy = int(round(s["y"] + d * math.sin(math.radians(a))))
                if not (4 <= cx < S - 4 and 4 <= cy < S - 4) or W.region[cy, cx] != W.region_index[s["region"]]:
                    continue
                if any(math.hypot(cx - tx, cy - ty) < spacing for tx, ty in taken):
                    continue
                if sid is not None:
                    g = baker.grid(sid, False)
                    x0, y0 = cx - g.w // 2, cy - g.h // 2
                    if _fits(W, baker, sid, False, x0, y0, free):
                        spot = (x0, y0)
                elif free[cy, cx] and walk[cy + 1, cx]:
                    spot = (cx, cy)
                if spot:
                    break
            if spot:
                break
        if spot is None:
            raise _err(f"{where}", f"no free spot {lo}-{hi} tiles outside {s['id']}", "maps.json")
        x0, y0 = spot
        if sid is not None:
            g = baker.grid(sid, False)
            baker.bake(sid, x0, y0, False, f"placement:{p['id']}", {"placement": p["id"]})
            dx, dy, fac = baker.doors(sid, False)[0]
            ox, oy = SD.DIRS[fac]
            ex, ey = x0 + dx + ox, y0 + dy + oy
            taken.append((x0 + g.w // 2, y0 + g.h // 2))
            occ_rect = (x0 - 1, y0 - 1, g.w + 2, g.h + 3)
        else:
            W.object[y0, x0] = W.props[prop]
            ex, ey, fac = x0, y0 + 1, "down"
            W.portals.append({"id": p["id"], "kind": str(p.get("kind", "stairs")), "rect": [x0, y0, 1, 1],
                              "target_map": str(p.get("target_map", "")),
                              "target_entrance": str(p.get("target_entrance", "")), "auto": True})
            taken.append((x0, y0))
            occ_rect = (x0 - 1, y0 - 1, 3, 4)
        rx, ry, rw, rh = occ_rect
        free[max(0, ry):ry + rh, max(0, rx):rx + rw] = False
        W.entrances.append({"id": p["id"], "x": int(ex), "y": int(ey), "facing": fac})


# ------------------------------------------------------------------------------------------- nature scatter

def scatter_nature(W, D: dict) -> None:
    cfg = D["scatter"]
    B = int(cfg.get("block", 3))
    S = W.size
    t = W.terrain
    water = W.T.water_depth[t] > 0
    nogo = _dilate(W.road, int(cfg.get("road_clear", 1))) | W.reserved
    cliff = W.T.index.get("cliff")
    if cliff is not None:
        nogo |= _dilate(t == cliff, 2)           # never block a cliff ramp
    pc = int(cfg.get("poi_clear", 5))
    pts = [(p["x"], p["y"]) for p in W.pois + W.shrines] + [(e["x"], e["y"]) for e in W.entrances]
    for x, y in pts:
        nogo[max(0, y - pc):y + pc + 1, max(0, x - pc):x + pc + 1] = True
    dens = np.zeros(len(W.T.names), dtype=np.float64)
    for name, e in cfg["terrains"].items():
        dens[W.T.index[name]] = float(e["density"])
    base = (W.object == 0) & ~nogo & ~W.T.solid[t] & (dens[t] > 0)
    land_ok = base & ~water
    water_ok = base & water
    nb = S // B
    by, bx = np.mgrid[0:nb, 0:nb]
    salt = core_ref.string_hash("scatter") ^ (int(W.seed) & 0xFFFFFFFF)
    h1 = rng_hash_v(bx, by, salt)
    h2 = rng_hash_v(bx, by, salt ^ 0x9E3779B9)
    lx = (h1 & np.uint64(1)).astype(np.int64)
    ly = ((h1 >> np.uint64(1)) & np.uint64(1)).astype(np.int64)
    u = (h1 >> np.uint64(8)).astype(np.float64) / 16777216.0
    v = (h2 >> np.uint64(8)).astype(np.float64) / 16777216.0
    ax0 = bx * B + lx
    ay0 = by * B + ly
    t_anchor = t[ay0, ax0]
    placed = 0
    for name in sorted(cfg["terrains"]):
        e = cfg["terrains"][name]
        sel = (t_anchor == W.T.index[name]) & (u < float(e["density"]))
        if not sel.any():
            continue
        props = e["props"]
        w = np.array([float(p[1]) for p in props])
        cum = np.cumsum(w / w.sum())
        pick = np.searchsorted(cum, v, side="right")
        ok_mask = water_ok if e.get("water") else land_ok
        for k, (pname, _w) in enumerate(props):
            m = sel & (pick == k)
            if not m.any():
                continue
            fw, fh = (int(c) for c in W.prop_meta[pname].get("footprint", [1, 1]))
            ax = np.where(fw == 2, bx * B, ax0)[m]
            ay = np.where(fh == 2, by * B + 1, ay0)[m]
            good = np.ones(ax.size, dtype=bool)
            for dy in range(fh):
                for dx in range(fw):
                    good &= ok_mask[ay - dy, ax + dx]
            ax, ay = ax[good], ay[good]
            W.object[ay, ax] = W.props[pname]
            for dy in range(fh):
                for dx in range(fw):
                    land_ok[ay - dy, ax + dx] = False
                    water_ok[ay - dy, ax + dx] = False
            placed += int(ax.size)
    W.stats["scatter_props"] = placed


# ------------------------------------------------------------------------------------------- haystacks

HAYSTACK_HOMES = ("barn", "peasant_house", "peasant_hut")


def tidy_haystacks(W, baker: Baker) -> None:
    """Moves every settlement haystack next to a house or barn (place_buildings drops it anywhere in the radius).
    Runs after all other dressing and draws no random numbers, so nothing else in the world changes."""
    def size(sid: str, mirror: bool) -> tuple[int, int]:
        g = baker.grid(sid, mirror)
        return g.w, g.h

    road = _dilate(W.road, 1)
    moved = stayed = 0
    homes_used: set[tuple[int, int]] = set()
    for rec in W.structures:
        if rec["id"] != "haystack" or not rec["source"].startswith("settlement:"):
            continue
        homes = [o for o in W.structures if o["source"] == rec["source"] and o["id"] in HAYSTACK_HOMES]
        old_x, old_y, mirror = rec["x"], rec["y"], rec["mirror"]
        w, h = size("haystack", mirror)
        was = W.object[old_y:old_y + h, old_x:old_x + w].copy()
        W.object[old_y:old_y + h, old_x:old_x + w] = 0
        taken = np.zeros_like(road)                         # every other structure plus one tile around it
        for o in W.structures:
            if o is rec:
                continue
            ow, oh = size(o["id"], o["mirror"])
            taken[max(0, o["y"] - 1):o["y"] + oh + 1, max(0, o["x"] - 1):o["x"] + ow + 1] = True
            for dx, dy, fac in baker.doors(o["id"], o["mirror"]):      # keep doorsteps clear
                ox, oy = SD.DIRS[fac]
                for step in (1, 2):
                    ax, ay = o["x"] + dx + ox * step, o["y"] + dy + oy * step
                    taken[ay, max(0, ax - 1):ax + 2] = True
        t = W.terrain
        ok = ~W.T.solid[t] & (W.T.water_depth[t] == 0) & (W.object == 0) & ~road & ~taken
        best = None
        for home in homes:
            hw, hh = size(home["id"], home["mirror"])
            hx, hy = home["x"], home["y"]
            penalty = 4 if (hx, hy) in homes_used else 0    # spread haystacks over different houses
            penalty += 0 if home["id"] == "barn" else 1
            for gap in (1, 2, 3):
                for x, y in ([(hx - w - gap, hy + k) for k in range(hh - 1, -1, -1)]        # left side
                             + [(hx + hw + gap, hy + k) for k in range(hh - 1, -1, -1)]     # right side
                             + [(hx + k, hy - h - gap) for k in range(hw - w + 1)]):        # behind
                    if not (1 <= x and x + w < W.size and 1 <= y and y + h < W.size):
                        continue
                    if not ok[y:y + h, x:x + w].all():
                        continue
                    key = (gap * 3 + penalty, (x - old_x) ** 2 + (y - old_y) ** 2, y, x)
                    if best is None or key < best[0]:
                        best = (key, x, y, (hx, hy))
        if best is None:
            W.object[old_y:old_y + h, old_x:old_x + w] = was
            stayed += 1
            continue
        _key, x, y, home_at = best
        homes_used.add(home_at)
        for (cx, cy), e in SD.stamp_plan(baker.rows["haystack"], x, y, mirror, W.prop_meta).items():
            if e["furniture"]:
                W.object[y + cy, x + cx] = baker._pid(e["furniture"], "haystack")
        rec["x"], rec["y"] = int(x), int(y)
        moved += 1
    W.stats["haystacks_moved"] = moved
    if stayed:
        W.warnings.append(f"{stayed} haystack(s) found no spot next to a house")


# ------------------------------------------------------------------------------------------- stage entry

def run(W) -> dict:
    """All dressing stages in order; returns the loaded dressing doc (meta records its SHA-256)."""
    D = load(W)
    name_settlements(W, D)
    baker = Baker(W)
    W.baker = baker
    place_buildings(W, D, baker)
    build_walls(W, D)
    place_portals(W, D, baker)
    scatter_nature(W, D)
    tidy_haystacks(W, baker)
    return D
