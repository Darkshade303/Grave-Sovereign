r"""town_planner.py - Step 43: one plot plan per settlement (deterministic, offline).

Usage (PowerShell, any folder):
    python tools\worldgen\town_planner.py              write datafiles\world\town_plans\ + previews + report
    python tools\worldgen\town_planner.py --check      re-plan in memory, fail when the committed plans differ
    python tools\worldgen\town_planner.py --no-previews
Inputs: overworld.bin, world_meta.json, towns.json, plot_types.json, structures.json (+ markers / containers /
station places / greymoor, which are kept clear). Schema: docs/schemas/town_plan.md. Design: docs/systems/towns.md.
The planner validates every plan (overlaps, buildable ground, capacity per tier, door reachability) and fails loudly.
"""
from __future__ import annotations

import hashlib
import heapq
import json
import math
import platform
import sys
from collections import deque
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path.insert(0, str(HERE))
sys.path.insert(0, str(HERE.parent))
from binfile import WorldFile  # noqa: E402
from common import TerrainTable  # noqa: E402

DATA = ROOT / "datafiles" / "data"
WORLD = ROOT / "datafiles" / "world"
PLANS = WORLD / "town_plans"
OUT = ROOT / "tools" / "out"

KEEPOUT_RECTS = {"mournvale": [(364, 1611, 10, 9)]}     # Gallows Hill platform (Step 41)
SURFACE_BY_TIER = ["road_dirt", "road_dirt", "road_cobble", "road_cobble", "road_cobble"]
WALL_BY_TIER = {3: "frontier", 4: "imperial", 5: "imperial"}
BIG_AREA = 90                 # placed before the side streets are reserved
BLOCK = 15                    # side street spacing
# how many of each type a settlement gets, by the tier that unlocks it (homes and wells are computed)
UNLOCKS = {
    1: [("stall", 1), ("granary", 1), ("field", 2), ("graveyard", 1), ("banner", 1)],
    2: [("smithy", 1), ("inn", 1), ("chapel", 1), ("general_store", 1), ("mill", 1), ("guard_post", 1),
        ("watchtower", 2), ("stall", 1), ("field", 1), ("guild_hall", 1)],          # Step 56: guild outpost from tier 2
    3: [("temple", 1), ("alchemist", 1), ("manor", 1), ("market_square", 1), ("stall", 3),
        ("field", 2), ("banner", 2)],
    4: [("barracks", 1), ("mage_tower", 1), ("bank", 1), ("watchtower", 2), ("stall", 2), ("barracks", 1)],
    5: [("cathedral", 1), ("arena", 1), ("university", 1), ("manor", 2), ("barracks", 1), ("inn", 1)],
}


class PlanError(Exception):
    pass


def guild_cfg() -> tuple[str, set[str]]:
    """Step 56: (HQ town id, cultures without a hall) from guild.json; the HQ town's hall plot is a `guild_hq`."""
    p = DATA / "guild.json"
    if not p.exists():
        return "", {"outlaw"}
    h = json.loads(p.read_text(encoding="utf-8-sig")).get("halls", {})
    return str(h.get("hq_town", "")), set(h.get("no_hall_cultures", ["outlaw"]))


def read_json(p: Path) -> dict:
    return json.loads(p.read_text(encoding="utf-8-sig"))


def rng_for(seed: int, key: str) -> np.random.Generator:
    s = int.from_bytes(hashlib.sha256(f"{seed}:{key}".encode("utf-8")).digest()[:8], "little")
    return np.random.Generator(np.random.PCG64(s))


class World:
    def __init__(self) -> None:
        self.meta_bytes = (WORLD / "world_meta.json").read_bytes()
        self.meta = read_json(WORLD / "world_meta.json")
        layers = WorldFile(WORLD / "overworld.bin").full_layers()
        self.terrain = layers["terrain"]
        self.object = layers["object"]
        self.T = TerrainTable()
        names = self.meta["terrain_ids"]
        self.name_of = names
        t = self.terrain
        self.road = np.isin(t, [names.index("road_dirt"), names.index("road_cobble")])
        self.rock = np.isin(t, [names.index("rock"), names.index("cliff")])
        self.solid = self.T.solid[t]
        self.water = self.T.water_depth[t]
        self.size = t.shape[0]
        self.structures = {r["id"]: r for r in read_json(DATA / "structures.json")["rows"]}
        self.types = {r["id"]: r for r in read_json(DATA / "plot_types.json")["rows"]}
        self.fallback = read_json(DATA / "plot_types.json")["fallback"]
        self.balance = read_json(DATA / "balance.json")["town"]
        self.keep_points = self._keep_points()

    def _keep_points(self) -> list[tuple[int, int]]:
        pts: list[tuple[int, int]] = []

        def walk(v) -> None:
            if isinstance(v, dict):
                if str(v.get("map", "overworld")) == "overworld":
                    at = v.get("at") or v.get("pos")
                    if isinstance(at, list) and len(at) >= 2 and all(isinstance(c, (int, float)) for c in at[:2]):
                        pts.append((int(at[0]), int(at[1])))
                    elif isinstance(v.get("x"), (int, float)) and isinstance(v.get("y"), (int, float)):
                        pts.append((int(v["x"]), int(v["y"])))
                    elif isinstance(v.get("tx"), (int, float)) and isinstance(v.get("ty"), (int, float)):
                        pts.append((int(v["tx"]), int(v["ty"])))
                for x in v.values():
                    walk(x)
            elif isinstance(v, list):
                for x in v:
                    walk(x)

        for n in ("markers.json", "containers.json", "station_places.json", "greymoor.json"):
            p = DATA / n
            if p.exists():
                walk(read_json(p))
        for k in ("entrances", "shrines", "pois"):
            walk(self.meta.get(k, []))
        for p in self.meta.get("portals", []):
            pts.append((p["rect"][0], p["rect"][1]))
        return pts

    def neighbours(self) -> dict[str, list[dict]]:
        graph: dict[str, list[tuple[str, int]]] = {}
        for e in self.meta["roads"]["edges"]:
            graph.setdefault(e["a"], []).append((e["b"], e["length"]))
            graph.setdefault(e["b"], []).append((e["a"], e["length"]))
        towns = {s["id"] for s in self.meta["settlements"]}
        out = {}
        for src in sorted(towns):
            best = {src: 0}
            q = [(0, src)]
            found = {}
            while q:
                d, n = heapq.heappop(q)
                if d > best.get(n, 1 << 30):
                    continue
                if n != src and n in towns:
                    found[n] = d
                    continue
                for m, ln in sorted(graph.get(n, [])):
                    if d + ln < best.get(m, 1 << 30):
                        best[m] = d + ln
                        heapq.heappush(q, (d + ln, m))
            out[src] = [{"id": k, "dist": int(v)} for k, v in sorted(found.items(), key=lambda kv: (kv[1], kv[0]))]
        return out


def grow_rect(W: World, s: dict) -> tuple[int, int, int, int]:
    """The reserved rect, grown by up to 25 % into land no other settlement owns."""
    x, y, w, h = s["reserved_rect"]
    gx, gy = int(w * 0.125), int(h * 0.125)
    others = [o["reserved_rect"] for o in W.meta["settlements"] if o["id"] != s["id"]]
    while gx > 0:
        r = (max(30, x - gx), max(30, y - gy), w + 2 * gx, h + 2 * gy)
        if all(r[0] + r[2] <= ox or ox + ow <= r[0] or r[1] + r[3] <= oy or oy + oh <= r[1] for ox, oy, ow, oh in others):
            return r
        gx, gy = gx - 1, gy - 1
    return (x, y, w, h)


DOOR_APRON = 2     # rows kept clear of props in front of a door, 3 tiles wide (door x - 1 .. x + 1)
PROP_AREA = 4      # a plot this small or smaller is a free-standing prop (stall, well, banner, lamp): it keeps off door fronts


def is_prop(w: int, h: int) -> bool:
    return w * h <= PROP_AREA


def apron_cells(door: tuple[int, int]) -> tuple[slice, slice]:
    """The clear patch in front of a door (the door tile itself is the first row)."""
    dx, dy = door
    return slice(max(0, dy), dy + DOOR_APRON), slice(max(0, dx - 1), dx + 2)


def box_sum(m: np.ndarray, w: int, h: int) -> np.ndarray:
    """Sum of m over every w x h window (top-left indexed)."""
    c = np.zeros((m.shape[0] + 1, m.shape[1] + 1), dtype=np.int32)
    c[1:, 1:] = np.cumsum(np.cumsum(m.astype(np.int32), axis=0), axis=1)
    return c[h:, w:] - c[:-h, w:] - c[h:, :-w] + c[:-h, :-w]


def bfs(walk: np.ndarray, sources: np.ndarray) -> tuple[np.ndarray, np.ndarray]:
    """4-neighbour BFS: (distance, parent cell index); -1 = unreached."""
    h, w = walk.shape
    dist = np.full(h * w, -1, dtype=np.int32)
    par = np.full(h * w, -1, dtype=np.int32)
    flat = walk.ravel()
    q = deque(np.flatnonzero((sources & walk).ravel()).tolist())
    dist[list(q)] = 0
    while q:
        i = q.popleft()
        y, x = divmod(i, w)
        for j, ok in ((i - w, y > 0), (i + w, y < h - 1), (i - 1, x > 0), (i + 1, x < w - 1)):
            if ok and flat[j] and dist[j] < 0:
                dist[j] = dist[i] + 1
                par[j] = i
                q.append(j)
    return dist.reshape(h, w), par


def dilate(m: np.ndarray, r: int) -> np.ndarray:
    pad = np.pad(m, r)
    return box_sum(pad, 2 * r + 1, 2 * r + 1) > 0


def bfs01(walk: np.ndarray, sources: np.ndarray, free: np.ndarray) -> tuple[np.ndarray, np.ndarray]:
    """BFS where stepping onto a `free` cell (an existing street) costs 0, so paths follow streets."""
    h, w = walk.shape
    big = 1 << 30
    dist = [big] * (h * w)
    par = np.full(h * w, -1, dtype=np.int32)
    flat = walk.ravel().tolist()
    cheap = free.ravel().tolist()
    q = deque(np.flatnonzero((sources & walk).ravel()).tolist())
    for i in q:
        dist[i] = 0
    while q:
        i = q.popleft()
        y, x = divmod(i, w)
        for j, ok in ((i - w, y > 0), (i + w, y < h - 1), (i - 1, x > 0), (i + 1, x < w - 1)):
            if ok and flat[j]:
                d = dist[i] + (0 if cheap[j] else 1)
                if d < dist[j]:
                    dist[j] = d
                    par[j] = i
                    if cheap[j]:
                        q.appendleft(j)
                    else:
                        q.append(j)
    out = np.array([-1 if d == big else d for d in dist], dtype=np.int32)
    return out.reshape(h, w), par


class Town:
    def __init__(self, W: World, row: dict, s: dict) -> None:
        self.W, self.row, self.s = W, row, s
        self.id = row["id"]
        self.art = W.fallback.get(row["culture"], row["culture"])
        self.rng = rng_for(W.meta["seed"], f"town:{self.id}")
        self.x0, self.y0, self.w, self.h = grow_rect(W, s)
        win = (slice(self.y0, self.y0 + self.h), slice(self.x0, self.x0 + self.w))
        self.world_road = W.road[win].copy()
        self.rock = W.rock[win]
        self.water = W.water[win].copy()
        self.land = ~W.solid[win] & (W.water[win] == 0) & (W.object[win] == 0)
        self.passable = ~W.solid[win] & (W.water[win] <= 1) & (W.object[win] == 0)
        self.cx, self.cy = s["x"] - self.x0, s["y"] - self.y0
        self.plots: list[dict] = []
        self.built = np.zeros((self.h, self.w), dtype=bool)        # plot footprints
        self.street = np.zeros((self.h, self.w), dtype=np.int8)    # min tier of a street tile (0 = none)
        self.keep = np.zeros((self.h, self.w), dtype=bool)
        self.apron = np.zeros((self.h, self.w), dtype=bool)        # door fronts (DOOR_APRON): no prop on or right under
        self.props = np.zeros((self.h, self.w), dtype=bool)        # footprints of props (is_prop)
        for px, py in W.keep_points:
            lx, ly = px - self.x0, py - self.y0
            if 0 <= lx < self.w and 0 <= ly < self.h:
                self.keep[max(0, ly - 1):ly + 2, max(0, lx - 1):lx + 2] = True
        for rx, ry, rw, rh in KEEPOUT_RECTS.get(self.id, []):
            self.keep[max(0, ry - self.y0):ry - self.y0 + rh, max(0, rx - self.x0):rx - self.x0 + rw] = True
        edge = np.ones((self.h, self.w), dtype=bool)
        edge[2:-2, 2:-2] = False
        self.edge = edge
        self.wet_ok = False
        self.pinned = False
        self.notes: list[str] = []
        self.max_tier = int(row["max_tier"])
        self.dist_street: np.ndarray | None = None

    # ---------------------------------------------------------------- pinned content (hand-built villages)
    def import_pinned(self) -> None:
        recs = [r for r in self.W.meta["structures"] if r["source"] == f"scene:{self.id}"]
        if not recs:
            return
        self.pinned = True
        kind = {"peasant_hut": "home", "peasant_house": "home", "well": "well", "market_stall": "stall",
                "chapel": "chapel"}
        for r in recs:
            fp = self.W.structures[r["id"]]["footprint"]
            w, h = len(fp[0]), len(fp)
            x, y = r["x"] - self.x0, r["y"] - self.y0
            if not (0 <= x and x + w <= self.w and 0 <= y and y + h < self.h):
                raise PlanError(f"{self.id}: pinned {r['id']} at ({r['x']}, {r['y']}) outside the town rect")
            doors = self.W.structures[r["id"]].get("doors") or []
            door = (x + doors[0]["at"][0], y + h) if doors else None
            self.plots.append({"type": kind.get(r["id"], "pinned"), "x": x, "y": y, "w": w, "h": h, "door": door,
                               "min_tier": 1, "pinned": True, "chain": [{"tier": 1, "structure": r["id"], "dx": 0, "dy": 0}]})
            self.built[y:y + h, x:x + w] = True
            if door is not None:
                self.apron[apron_cells(door)] = True
            elif is_prop(w, h):
                self.props[y:y + h, x:x + w] = True

    # ---------------------------------------------------------------- streets
    def lay_main_streets(self) -> None:
        free = self.land & ~self.built & ~self.keep
        self.street[self.world_road & free] = 1
        if self.pinned:                     # the village keeps its own authored streets
            return
        cx, cy = self.cx, self.cy
        half = int(min(self.w, self.h) * 0.36)
        for off in (-1, 0, 1):
            self._line([(x, cy + off) for x in range(cx - half, cx + half + 1)], 1)
            self._line([(cx + off, y) for y in range(cy - half, cy + half + 1)], 1)
        q = 4 if self.s["tier"] <= 2 else 5
        for y in range(cy - q, cy + q + 1):
            self._line([(x, y) for x in range(cx - q, cx + q + 1)], 1)

    def _line(self, pts: list[tuple[int, int]], tier: int) -> None:
        for x, y in pts:
            if 2 <= x < self.w - 2 and 2 <= y < self.h - 2 and self.land[y, x] and not self.built[y, x] \
                    and not self.keep[y, x] and self.street[y, x] == 0:
                self.street[y, x] = tier

    def lay_side_streets(self) -> None:
        if self.pinned:
            return
        layout = self.row["layout"]
        cx, cy = self.cx, self.cy
        half = int(min(self.w, self.h) * 0.36)
        tier = min(2, self.max_tier)
        if layout == "radial":
            for r in range(BLOCK, half + 1, BLOCK):
                for a in range(-r, r + 1):
                    for o in (0, 1):
                        self._line([(cx + a, cy - r + o), (cx + a, cy + r + o), (cx - r + o, cy + a),
                                    (cx + r + o, cy + a)], tier)
            return
        for k in range(1, half // BLOCK + 1):
            for sign in (-1, 1):
                base = sign * k * BLOCK
                wob = 0
                for a in range(-half, half + 1):
                    if layout == "organic" and a % 6 == 0:
                        wob = int(np.clip(wob + int(self.rng.integers(-1, 2)), -2, 2))
                    self._line([(cx + a, cy + base + wob), (cx + a, cy + base + wob + 1)], tier)
                    self._line([(cx + base + wob, cy + a), (cx + base + wob + 1, cy + a)], tier)

    # ---------------------------------------------------------------- plots
    def anchor(self, district: str, n: int) -> tuple[float, float]:
        r = min(self.w, self.h)
        table = {"civic": (0.0, 0.0), "residential": (0.0, 0.0), "craft": (0.16, 0.04), "farms": (-0.34, 0.30),
                 "outskirts": (0.34, -0.30), "docks": (0.3, 0.3)}
        if district == "perimeter":
            ax, ay = [(-0.36, -0.36), (0.36, 0.36), (-0.36, 0.36), (0.36, -0.36)][n % 4]
        else:
            ax, ay = table[district]
        return self.cx + ax * r, self.cy + ay * r

    def place(self, ptype: str, min_tier: int) -> dict | None:
        t = self.W.types[ptype]
        chain = [c for c in t["chain"][self.art] if c["tier"] <= self.max_tier]
        if not chain:
            raise PlanError(f"{self.id}: {ptype} has no building for tier <= {self.max_tier}")
        w = max(c["w"] for c in chain)
        h = max(c["h"] for c in chain)
        gap = 1
        usable = self.land | (self.water == 1) & self.passable if self.wet_ok else self.land
        prop = is_prop(w, h)
        hard = ~usable | self.built | self.keep | self.edge | (self.street > 0)
        if prop:
            hard = hard | self.apron_reach()
        if self.h - h - 2 < 1 or self.w - w - 2 < 1:
            return None
        ok = box_sum(hard, w, h) == 0                                   # footprint cells
        ok &= box_sum(np.pad(self.built, 1), w + 2 * gap, h + 2 * gap)[1 - gap:1 - gap + ok.shape[0],
                                                                        1 - gap:1 - gap + ok.shape[1]] == 0
        dc = w // 2
        # own door: the door tile is open ground, and no prop stands in the 3-wide patch in front of it or in the row
        # after it (a stall's awning or a well drawn one tile up would cover the doorway)
        ok &= self.door_window(~usable | self.keep | self.built, 1, 1, h, dc, ok.shape)
        if not prop:
            ok &= self.door_window(self.props, 3, DOOR_APRON + 1, h, dc, ok.shape)
        if ptype == "lumberyard" and self.dist_street is not None:        # best effort: never on an island of its own
            ok &= self.dist_street[np.minimum(np.arange(ok.shape[0]) + h, self.h - 1)[:, None],
                                   np.minimum(np.arange(ok.shape[1]) + dc, self.w - 1)[None, :]] >= 0
        ys, xs = np.nonzero(ok)
        if ys.size == 0:
            return None
        ax, ay = self.anchor(t["district"], len(self.plots))
        if ptype == "graveyard" and self.row["culture"] == "imperial":
            ax, ay = self.cx - 8, self.cy - 8
        score = np.hypot(xs + w / 2 - ax, ys + h / 2 - ay)
        if self.dist_street is not None:
            d = self.dist_street[np.minimum(ys + h, self.h - 1), xs + dc]
            score += np.where(d < 0, 1000.0, np.minimum(d, 60) * 1.5)
        score += self.rng.random(score.size) * 2.5
        i = int(np.argmin(score))
        x, y = int(xs[i]), int(ys[i])
        steps = []
        for c in chain:
            st = {"tier": c["tier"], "dx": (w - c["w"]) // 2, "dy": h - c["h"]}
            if "paint" in c:
                st.update(paint=c["paint"], w=c["w"], h=c["h"], props=c["props"])
            else:
                st["structure"] = c["structure"]
            steps.append(st)
        p = {"type": ptype, "x": x, "y": y, "w": w, "h": h, "door": (x + dc, y + h), "min_tier": min_tier,
             "pinned": False, "chain": steps}
        self.plots.append(p)
        self.built[y:y + h, x:x + w] = True
        if prop:
            self.props[y:y + h, x:x + w] = True
        else:
            self.apron[apron_cells(p["door"])] = True
        return p

    def apron_reach(self) -> np.ndarray:
        """Cells a footprint may not use: a door front, or the row right under one (tall props draw a tile upwards)."""
        m = self.apron.copy()
        m[1:] |= self.apron[:-1]
        return m

    @staticmethod
    def door_window(bad: np.ndarray, ww: int, rows: int, h: int, dc: int, shape: tuple[int, int]) -> np.ndarray:
        """For every candidate top-left (y, x): no bad cell in the ww x rows window whose top row is the door row y + h,
        centred on the door column x + dc. Outside the town counts as bad."""
        side = ww // 2
        P = np.pad(bad, ((0, rows), (side, side)), constant_values=True)
        S = box_sum(P, ww, rows)
        return S[h:h + shape[0], dc:dc + shape[1]] == 0

    def place_pier(self, min_tier: int) -> None:
        shore = (self.water > 0)
        best = None
        for y in range(3, self.h - 10):
            for x in range(3, self.w - 10):
                for w, h, lx, ly in ((2, 7, x, y - 1), (7, 2, x - 1, y)):
                    if not shore[y:y + h, x:x + w].all() or self.built[y - 1:y + h + 1, x - 1:x + w + 1].any():
                        continue
                    if not (0 <= ly and self.land[ly, lx] and not self.built[ly, lx]):
                        continue
                    d = math.hypot(x - self.cx, y - self.cy)
                    if best is None or d < best[0]:
                        best = (d, x, y, w, h, lx, ly)
        if best is None:
            self.notes.append("fishing town without open water in reach: no pier")
            return
        _, x, y, w, h, lx, ly = best
        step = {"tier": 2, "paint": "peasant_floor_a", "w": w, "h": h, "props": [], "dx": 0, "dy": 0}
        self.plots.append({"type": "pier", "x": x, "y": y, "w": w, "h": h, "door": (lx, ly), "min_tier": min_tier,
                           "pinned": False, "chain": [step]})
        self.built[y:y + h, x:x + w] = True

    def level(self, p: dict, tier: int) -> dict | None:
        if p["min_tier"] > tier and not p["pinned"]:
            return None
        best = None
        for c in p["chain"]:
            if c["tier"] <= tier or p["pinned"]:
                best = c
        return best or p["chain"][0]

    def capacity(self, tier: int) -> tuple[int, int]:
        beds = shelter = 0
        for p in self.plots:
            c = self.level(p, tier)
            if c is None or "structure" not in c:
                continue
            beds += sum(1 for a in self.W.structures[c["structure"]]["anchors"] if a["type"] == "bed")
            shelter += self.W.types[p["type"]]["shelter"] if p["type"] in self.W.types else 0
        return beds, shelter

    def wanted(self) -> list[tuple[str, int]]:
        """Unlock buildings, then homes and wells until every tier holds its population."""
        first = int(self.row["start_tier"]) + 1 if self.pinned else 1
        out: list[tuple[str, int]] = []
        for tier in range(1, self.max_tier + 1):
            for ptype, n in UNLOCKS[tier]:
                if ptype == "guild_hall":                                    # Step 56
                    hq, no_hall = guild_cfg()
                    if self.row["culture"] in no_hall:
                        continue
                    if self.id == hq:
                        ptype = "guild_hq"
                have = sum(1 for p in self.plots if p["type"] == ptype and p["pinned"])
                if self.pinned and have >= n and ptype in ("chapel", "stall"):
                    continue
                out += [(ptype, max(tier, first))] * n
        if "mining" in self.row["specialisations"] and self.max_tier >= 2:
            out.append(("mine", max(2, first)))
        if "forestry" in self.row["specialisations"]:                  # Step 51c: only wooded towns have a lumberyard
            out.append(("lumberyard", max(1, first)))
            out.append(("grove", max(1, first)))
        tiers = self.W.balance["tiers"]
        for tier in range(1, self.max_tier + 1):
            beds = self.capacity(tier)[0]
            for ptype, mt in out:
                if mt <= tier:
                    beds += self._type_beds(ptype, tier)
            while beds < tiers[tier - 1]["population"][1]:
                if tier < first:
                    raise PlanError(f"{self.id}: pinned village has {beds} beds, tier {tier} needs "
                                    f"{tiers[tier - 1]['population'][1]}")
                out.append(("home", tier))
                beds = self.capacity(tier)[0] + sum(self._type_beds(p, tier) for p, mt in out if mt <= tier)
            wells = sum(1 for p in self.plots if p["type"] == "well") + sum(1 for p, mt in out if p == "well" and mt <= tier)
            need = max(1, math.ceil(beds / 40))
            out += [("well", max(tier, first))] * max(0, need - wells)
            if tier >= 3:
                out += [("lamp", max(tier, first))] * 6
        return out

    def _type_beds(self, ptype: str, tier: int) -> int:
        best = 0
        for c in self.W.types[ptype]["chain"][self.art]:
            if c["tier"] <= tier:
                best = c["beds"]
        return best

    def solve(self) -> None:
        self.import_pinned()
        self.lay_main_streets()
        want = self.wanted()

        def area(item: tuple[str, int]) -> int:
            c = [c for c in self.W.types[item[0]]["chain"][self.art] if c["tier"] <= self.max_tier]
            return max(x["w"] for x in c) * max(x["h"] for x in c)

        big = sorted([i for i in want if area(i) >= BIG_AREA and i[0] != "home"], key=lambda i: (-area(i), i[1], i[0]))
        rest = [i for i in want if i not in big]
        order = {"home": 1, "field": 3, "graveyard": 2, "lamp": 4, "banner": 4, "lumberyard": 0.5, "grove": 1.6, "granary": 2.5}
        rest.sort(key=lambda i: (order.get(i[0], 0), i[1], -area(i), i[0]))
        for ptype, mt in big:
            self._must(ptype, mt)
        self.lay_side_streets()
        walk = self.passable & ~self.built
        self.dist_street = bfs(walk, self.street > 0)[0] if (self.street > 0).any() else None
        if "fishing" in self.row["specialisations"] and self.max_tier >= 2:
            self.place_pier(max(2, int(self.row["start_tier"]) + 1 if self.pinned else 2))
        for ptype, mt in rest:
            if ptype == "lamp":
                self._lamp(mt)
            else:
                self._must(ptype, mt)

    def _must(self, ptype: str, mt: int) -> None:
        if self.place(ptype, mt) is not None:
            return
        saved = self.street.copy()
        self.street[(self.street > 1) & ~self.world_road] = 0          # give up side streets first
        if self.place(ptype, mt) is not None:
            return
        self.street = saved
        self.wet_ok = True                                             # then build over shallow water (stilts)
        self.street[(self.street > 1) & ~self.world_road] = 0
        if self.place(ptype, mt) is not None:
            self.notes.append(f"{ptype} built over shallow water")
            return
        if ptype in ("field", "graveyard", "lumberyard", "grove", "granary"):                # decoration or best effort (no yard: timber comes by trade)
            self.notes.append(f"no room for a {ptype}")
            return
        raise PlanError(f"{self.id}: no room for a '{ptype}' (tier {mt}); {len(self.plots)} plots placed, "
                        f"land {int(self.land.sum())} tiles in {self.w}x{self.h}")

    def _lamp(self, mt: int) -> None:
        doors = np.zeros_like(self.built)
        for p in self.plots:
            if p["door"] is not None:
                doors[max(0, p["door"][1] - 1):p["door"][1] + 2, max(0, p["door"][0] - 1):p["door"][0] + 2] = True
        near = self.built.copy()
        near[1:] |= self.built[:-1]
        near[:-1] |= self.built[1:]
        near[:, 1:] |= self.built[:, :-1]
        near[:, :-1] |= self.built[:, 1:]
        ys, xs = np.nonzero((self.street == 1) & ~near & ~doors & ~self.keep & ~self.world_road & ~self.apron_reach())
        if ys.size == 0:
            return
        i = int(self.rng.integers(ys.size))
        x, y = int(xs[i]), int(ys[i])
        # only on a street edge, never in the middle of it
        if self.street[y - 1, x] and self.street[y + 1, x] and self.street[y, x - 1] and self.street[y, x + 1]:
            return
        self.plots.append({"type": "lamp", "x": x, "y": y, "w": 1, "h": 1, "door": None, "min_tier": mt,
                           "pinned": False, "chain": [{"tier": 3, "structure": "lamppost", "dx": 0, "dy": 0}]})
        self.built[y, x] = True
        self.props[y, x] = True
        self.street[y, x] = 0

    # ---------------------------------------------------------------- paths, walls, anchors
    def trim_streets(self) -> None:
        """Side streets exist only next to buildings, from the tier of those buildings."""
        tier_of = np.zeros_like(self.street)
        near = np.zeros_like(self.built)
        for tier in range(1, self.max_tier + 1):
            m = np.zeros_like(self.built)
            for p in self.plots:
                if p["min_tier"] <= tier and p["type"] not in ("field", "pier", "watchtower", "lamp"):
                    m[p["y"]:p["y"] + p["h"], p["x"]:p["x"] + p["w"]] = True
            if m.any():
                grown = dilate(m, 4)
                tier_of[grown & ~near] = tier
                near |= grown
        side = self.street > 1
        self.street[side] = tier_of[side]

    def paths(self) -> list[tuple[int, int]]:
        """Every door reaches the street network; returns the gates (street ends that leave the town)."""
        walk = self.passable & ~self.built
        src = self.street > 0
        if self.pinned or not src.any():
            src = self.world_road & walk
        if not src.any():
            raise PlanError(f"{self.id}: no street reaches the town")
        self.trim_streets()
        start = np.zeros_like(src)
        roads = self.world_road & walk
        if roads.any():
            start = roads
        else:
            ys, xs = np.nonzero(src)
            i = int(np.argmin(np.hypot(xs - self.cx, ys - self.cy)))
            start[ys[i], xs[i]] = True
        dist, par = bfs01(walk, start, (self.street > 0) | self.world_road)

        def connect(x: int, y: int, tier: int, what: str) -> None:
            i = y * self.w + x
            if dist[y, x] < 0:
                raise PlanError(f"{self.id}: {what} at ({x + self.x0}, {y + self.y0}) cannot reach a road")
            while i >= 0:
                py, px = divmod(i, self.w)
                if not self.pinned and (self.street[py, px] == 0 or self.street[py, px] > tier):
                    self.street[py, px] = tier
                i = int(par[i])

        for p in sorted(self.plots, key=lambda p: p["min_tier"]):
            if p["type"] in ("lumberyard", "graveyard", "grove", "field", "granary") and not p["pinned"] and dist[p["door"][1], p["door"][0]] < 0:
                self.plots.remove(p)                                   # best effort: nothing on an island of its own
                self.built[p["y"]:p["y"] + p["h"], p["x"]:p["x"] + p["w"]] = False
                self.notes.append(f"no reachable spot for a {p['type']}")
                continue
            if p["door"] is not None and not (p["pinned"]):
                connect(p["door"][0], p["door"][1], p["min_tier"], p["type"])
        net = (self.street > 0) | self.world_road
        self.street[bfs(net, start)[0] < 0] = 0                        # loose street ends go
        gates = []
        for gx, gy in self.s["gates"]:
            lx = int(np.clip(gx - self.x0, 0, self.w - 1))
            ly = int(np.clip(gy - self.y0, 0, self.h - 1))
            ys, xs = np.nonzero(walk & (dist >= 0))
            k = int(np.argmin(np.hypot(xs - lx, ys - ly)))
            gates.append((int(xs[k]), int(ys[k])))
        return gates

    def walls(self) -> list[tuple[int, int]]:
        if self.max_tier < 3:
            return []
        inner = [p for p in self.plots if self.W.types.get(p["type"], {}).get("district") not in
                 ("farms", "outskirts", "docks", "perimeter")]
        x0 = max(2, min(p["x"] for p in inner) - 3)
        y0 = max(2, min(p["y"] for p in inner) - 3)
        x1 = min(self.w - 3, max(p["x"] + p["w"] for p in inner) + 3)
        y1 = min(self.h - 3, max(p["y"] + p["h"] for p in inner) + 3)
        ring = [(x, y0) for x in range(x0, x1 + 1)] + [(x, y1) for x in range(x0, x1 + 1)] \
            + [(x0, y) for y in range(y0 + 1, y1)] + [(x1, y) for y in range(y0 + 1, y1)]
        gap = self.world_road | (self.street > 0)
        for p in self.plots:
            if p["door"] is not None:
                gap[min(p["door"][1], self.h - 1), p["door"][0]] = True
        wide = gap.copy()
        wide[1:] |= gap[:-1]
        wide[:-1] |= gap[1:]
        wide[:, 1:] |= gap[:, :-1]
        wide[:, :-1] |= gap[:, 1:]
        return sorted({(x, y) for x, y in ring if self.land[y, x] and not self.built[y, x] and not self.keep[y, x]
                       and not wide[y, x]}, key=lambda c: (c[1], c[0]))

    def repair(self, walls: list[tuple[int, int]]) -> list[tuple[int, int]]:
        """Opens wall tiles until every door is reachable again."""
        walls_set = set(walls)
        while True:
            walk = self.passable & ~self.built
            for x, y in walls_set:
                walk[y, x] = False
            start = self.world_road & walk
            if not start.any():
                start = (self.street > 0) & walk
            dist = bfs(walk, start)[0]
            bad = [p for p in self.plots if p["door"] is not None and not p["pinned"] and dist[p["door"][1], p["door"][0]] < 0]
            if not bad:
                return sorted(walls_set, key=lambda c: (c[1], c[0]))
            dx, dy = bad[0]["door"]
            if not walls_set:
                raise PlanError(f"{self.id}: door of a {bad[0]['type']} cannot reach a road")
            near = sorted(walls_set, key=lambda c: (abs(c[0] - dx) + abs(c[1] - dy), c))[:3]
            walls_set.difference_update(near)

    def anchors(self, gates: list[tuple[int, int]]) -> list[dict]:
        out: list[dict] = []

        def add(kind: str, x: int, y: int, mt: int) -> None:
            out.append({"id": f"{self.id}_a{len(out):03d}", "kind": kind, "pos": [x + self.x0, y + self.y0],
                        "facing": "down", "min_tier": mt})

        for x, y in gates:
            add("gate_post", x, y, 1)
        ys, xs = np.nonzero(((self.street > 0) | self.world_road) & ~self.built)
        order = np.argsort(self.rng.random(ys.size), kind="stable")
        tiers = self.W.balance["tiers"]
        have = len(gates)
        k = 0
        for tier in range(1, self.max_tier + 1):
            need = tiers[tier - 1]["guard_posts"]
            while have < need and k < order.size:
                i = int(order[k])
                add("patrol_post", int(xs[i]), int(ys[i]), tier)
                have += 1
                k += 1
            if have < need:
                raise PlanError(f"{self.id}: only {have} guard posts for tier {tier} (need {need})")
        for p in self.plots:
            mt = p["min_tier"]
            if p["door"] is None:
                continue
            if p["type"] in ("well", "stall", "field"):
                add({"well": "well", "stall": "stall", "field": "field"}[p["type"]], p["door"][0], p["door"][1], mt)
            if p["type"] == "pier":
                add("dock", p["door"][0], p["door"][1], mt)
            if p["type"] in ("chapel", "temple", "cathedral", "barracks", "inn"):
                add("shelter", p["door"][0], p["door"][1], mt)
            if p["type"] in ("inn", "well", "market_square"):
                add("bench", min(p["door"][0] + 1, self.w - 1), p["door"][1], mt)
        for p in self.plots:
            if p["type"] == "lamp":
                add("lamp", p["x"], p["y"], p["min_tier"])
        return out

    # ---------------------------------------------------------------- output + checks
    def runs(self, cells: list[tuple[int, int]]) -> list[list[int]]:
        out: list[list[int]] = []
        for x, y in sorted(cells, key=lambda c: (c[1], c[0])):
            wx, wy = x + self.x0, y + self.y0
            if out and out[-1][1] == wy and out[-1][0] + out[-1][2] == wx:
                out[-1][2] += 1
            else:
                out.append([wx, wy, 1])
        return out

    def plan(self) -> dict:
        self.solve()
        gates = self.paths()
        walls = self.repair(self.walls())
        anchors = self.anchors(gates)
        self.validate(walls)
        plots = []
        self.plots.sort(key=lambda p: (p["min_tier"], p["y"], p["x"]))
        for i, p in enumerate(self.plots):
            district = self.W.types.get(p["type"], {}).get("district", "civic")
            plots.append({"id": f"{self.id}_p{i:03d}", "type": p["type"], "pos": [p["x"] + self.x0, p["y"] + self.y0],
                          "w": p["w"], "h": p["h"], "facing": "down",
                          "door": None if p["door"] is None else [p["door"][0] + self.x0, p["door"][1] + self.y0],
                          "district": district, "min_tier": p["min_tier"], "pinned": p["pinned"], "chain": p["chain"]})
        roads = []
        if not self.pinned:
            for tier in range(1, self.max_tier + 1):
                ys, xs = np.nonzero(self.street == tier)
                if ys.size:
                    roads.append({"id": f"{self.id}_r{tier}", "min_tier": tier, "surface_by_tier": SURFACE_BY_TIER,
                                  "runs": self.runs(list(zip(xs.tolist(), ys.tolist())))})
        wl = []
        if walls:
            wl.append({"min_tier": 3, "style_by_tier": {str(k): v for k, v in sorted(WALL_BY_TIER.items())},
                       "runs": self.runs(walls), "gates": [[x + self.x0, y + self.y0] for x, y in gates]})
        return {"schema": 1, "id": self.id, "art_culture": self.art, "rect": [self.x0, self.y0, self.w, self.h],
                "centre": [self.s["x"], self.s["y"]], "gates": [[x + self.x0, y + self.y0] for x, y in gates],
                "roads": roads, "walls": wl, "plots": plots, "anchors": anchors}

    def validate(self, walls: list[tuple[int, int]]) -> None:
        seen = np.zeros_like(self.built)
        usable = self.land | (self.water == 1) & self.passable if self.wet_ok else self.land
        for p in self.plots:
            sl = (slice(p["y"], p["y"] + p["h"]), slice(p["x"], p["x"] + p["w"]))
            if seen[sl].any():
                raise PlanError(f"{self.id}: plot overlap at ({p['x'] + self.x0}, {p['y'] + self.y0})")
            seen[sl] = True
            if not p["pinned"] and p["type"] != "pier" and not usable[sl].all():
                raise PlanError(f"{self.id}: {p['type']} on unbuildable ground")
        for p in self.plots:                                        # door fronts stay clear of props (DOOR_APRON)
            if p["door"] is None or is_prop(p["w"], p["h"]):
                continue
            ys, xs = apron_cells(p["door"])
            reach = slice(ys.start, ys.stop + 1)                   # + the row under it: tall props draw a tile up
            for q in self.plots:
                if q is p or not is_prop(q["w"], q["h"]) or (p["pinned"] and q["pinned"]):
                    continue
                if q["y"] < reach.stop and reach.start < q["y"] + q["h"] and q["x"] < xs.stop and xs.start < q["x"] + q["w"]:
                    raise PlanError(f"{self.id}: {q['type']} at ({q['x'] + self.x0}, {q['y'] + self.y0}) blocks the door of "
                                    f"a {p['type']} at ({p['door'][0] + self.x0}, {p['door'][1] + self.y0})")
        tiers = self.W.balance["tiers"]
        frac = self.W.balance["shelter_fraction"]
        for tier in range(1, self.max_tier + 1):
            beds, shelter = self.capacity(tier)
            pop = tiers[tier - 1]["population"][1]
            wells = sum(1 for p in self.plots if p["type"] == "well" and (p["min_tier"] <= tier or p["pinned"]))
            if beds < pop:
                raise PlanError(f"{self.id}: tier {tier} has {beds} beds, needs {pop}")
            if shelter < math.ceil(pop * frac):
                raise PlanError(f"{self.id}: tier {tier} shelter {shelter} < {math.ceil(pop * frac)}")
            if wells < 1:
                raise PlanError(f"{self.id}: tier {tier} has no well")
        del walls


def preview(W: World, T: Town, plan: dict, tier: int, path: Path) -> None:
    from PIL import Image
    x0, y0, w, h = plan["rect"]
    img = W.T.colours[W.terrain[y0:y0 + h, x0:x0 + w]].copy()
    img[W.object[y0:y0 + h, x0:x0 + w] > 0] = (60, 52, 46)
    for r in plan["roads"]:
        if r["min_tier"] <= tier:
            col = (150, 150, 160) if r["surface_by_tier"][tier - 1] == "road_cobble" else (150, 110, 70)
            for rx, ry, n in r["runs"]:
                img[ry - y0, rx - x0:rx - x0 + n] = col
    for wl in plan["walls"]:
        if wl["min_tier"] <= tier:
            col = (200, 200, 210) if wl["style_by_tier"][str(tier)] == "imperial" else (110, 70, 30)
            for rx, ry, n in wl["runs"]:
                img[ry - y0, rx - x0:rx - x0 + n] = col
    colours = {"home": (190, 80, 60), "field": (200, 180, 60), "well": (60, 160, 220), "graveyard": (110, 110, 130),
               "pier": (170, 130, 80), "chapel": (240, 240, 250), "temple": (240, 240, 250),
               "cathedral": (255, 255, 255), "smithy": (40, 40, 40), "inn": (230, 140, 40), "stall": (240, 90, 160),
               "watchtower": (90, 200, 200), "barracks": (120, 40, 40), "mine": (90, 60, 120)}
    for p in plan["plots"]:
        if p["min_tier"] > tier and not p["pinned"]:
            continue
        px, py = p["pos"][0] - x0, p["pos"][1] - y0
        col = np.array(colours.get(p["type"], (80, 150, 90)), dtype=np.uint8)
        img[py:py + p["h"], px:px + p["w"]] = col
        img[py:py + p["h"], px] = img[py, px:px + p["w"]] = col // 2
    path.parent.mkdir(parents=True, exist_ok=True)
    Image.fromarray(np.repeat(np.repeat(img, 4, axis=0), 4, axis=1)).save(path)


def build_all(previews: bool) -> tuple[dict[str, str], list[str]]:
    """-> {file name: text}, report lines."""
    W = World()
    rows = read_json(DATA / "towns.json")["rows"]
    meta_s = {s["id"]: s for s in W.meta["settlements"]}
    if sorted(r["world_id"] for r in rows) != sorted(meta_s):
        raise PlanError("towns.json rows do not match world_meta settlements (town_catalogue.py --towns)")
    neigh = W.neighbours()
    files: dict[str, str] = {}
    index = []
    errors = []
    report = ["# Town plans", "", f"Python {platform.python_version()}, NumPy {np.__version__}, "
              f"Pillow {__import__('PIL').__version__}", "", "| town | tier / max | plots per tier | beds per tier | notes |",
              "|---|---|---|---|---|"]
    for row in sorted(rows, key=lambda r: r["id"]):
        s = meta_s[row["world_id"]]
        if row["pos"] != [s["x"], s["y"]]:
            errors.append(f"{row['id']}: pos {row['pos']} no longer matches world_meta")
            continue
        T = Town(W, row, s)
        try:
            plan = T.plan()
        except PlanError as ex:
            errors.append(str(ex))
            continue
        plan["neighbours"] = neigh[row["id"]]
        text = json.dumps(plan, ensure_ascii=False, separators=(",", ":"), sort_keys=True) + "\n"
        files[f"{row['id']}.json"] = text
        per = [sum(1 for p in plan["plots"] if p["min_tier"] <= t or p["pinned"]) for t in range(1, 6)]
        index.append({"id": row["id"], "sha256": hashlib.sha256(text.encode("utf-8")).hexdigest(),
                      "plots_by_tier": per[:T.max_tier]})
        report.append(f"| {row['id']} | {row['start_tier']} / {T.max_tier} | {per[:T.max_tier]} | "
                      f"{[T.capacity(t)[0] for t in range(1, T.max_tier + 1)]} | {'; '.join(sorted(set(T.notes)))} |")
        if previews:
            for t in range(1, T.max_tier + 1):
                preview(W, T, plan, t, OUT / "towns" / f"{row['id']}_t{t}.png")
    report += ["", f"{len(index)} towns, {len(errors)} errors"] + errors
    if errors:
        raise PlanError("\n".join(errors))
    doc = {"schema": 1, "world_meta_sha256": hashlib.sha256(W.meta_bytes.replace(b"\r\n", b"\n")).hexdigest(),
           "towns": index}
    files["index.json"] = json.dumps(doc, ensure_ascii=False, indent=1) + "\n"
    return files, report


def main(argv: list[str]) -> int:
    check = "--check" in argv
    try:
        files, report = build_all(previews=not check and "--no-previews" not in argv)
    except PlanError as ex:
        print(f"{ex}\ntown planner FAIL")
        return 1
    if check:
        bad = [n for n, t in files.items()
               if not (PLANS / n).exists() or (PLANS / n).read_text(encoding="utf-8-sig") != t]
        if bad:
            print(f"town planner FAIL: {len(bad)} plan file(s) stale, e.g. {bad[:3]} (run tools\\worldgen\\town_planner.py)")
            return 1
    else:
        PLANS.mkdir(parents=True, exist_ok=True)
        for n, t in files.items():
            (PLANS / n).write_text(t, encoding="utf-8", newline="\n")
        OUT.mkdir(parents=True, exist_ok=True)
        (OUT / "town_report.md").write_text("\n".join(report) + "\n", encoding="utf-8", newline="\n")
    print(f"town planner OK: {len(files) - 1} towns, {sum(len(t) for t in files.values()) // 1024} KB of plans")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
