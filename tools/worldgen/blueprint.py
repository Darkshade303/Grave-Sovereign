"""blueprint.py — load and validate design/world_blueprint.json and design/world_overrides.json (Step 10).

Every problem is reported as `file :: region-or-block :: field :: message`; all problems are collected, then a
WorldGenError lists them (the build exits 1). Schema: docs/schemas/world_blueprint.md.
"""
from __future__ import annotations

import json
import re
from pathlib import Path
from typing import Any

from common import BLUEPRINT_PATH, OVERRIDES_PATH, TerrainTable, WorldGenError

ID_RE = re.compile(r"^[a-z][a-z0-9_]*$")
TIER_KEYS = {"capital": 5, "city": 4, "town": 3, "village": 2, "hamlet": 1}
TIER_TOTALS = {"capital": 1, "city": 5, "town": 9, "village": 12, "hamlet": 8}
COUNT_KEYS = list(TIER_KEYS) + ["dungeons", "camps", "shrines", "nests", "spawn_zones"]
BIOME_VARS = ("h", "m", "p", "d")
BORDER_KINDS = {"cliff", "void"}
REGION_MAX = 254


class Problems:
    def __init__(self, file: str) -> None:
        self.file = file
        self.items: list[str] = []

    def add(self, where: str, field: str, msg: str) -> None:
        self.items.append(f"{self.file} :: {where} :: {field} :: {msg}")

    def raise_if_any(self) -> None:
        if self.items:
            raise WorldGenError("invalid input:\n  " + "\n  ".join(self.items))


def _load(path: Path, probs: Problems) -> Any:
    try:
        with open(path, "r", encoding="utf-8-sig") as fh:
            return json.load(fh)
    except FileNotFoundError:
        probs.add("-", "-", f"file not found: {path}")
    except json.JSONDecodeError as ex:
        probs.add("-", f"line {ex.lineno} col {ex.colno}", f"JSON syntax error: {ex.msg}")
    return None


def _num(probs: Problems, where: str, obj: dict, key: str, lo: float | None = None, hi: float | None = None,
         integer: bool = False, required: bool = True, default: float = 0.0) -> float:
    if key not in obj:
        if required:
            probs.add(where, key, "missing")
        return default
    v = obj[key]
    if isinstance(v, bool) or not isinstance(v, (int, float)):
        probs.add(where, key, f"must be a number, got {type(v).__name__}")
        return default
    if integer and int(v) != v:
        probs.add(where, key, f"must be an integer, got {v}")
    if lo is not None and v < lo:
        probs.add(where, key, f"{v} is below the minimum {lo}")
    if hi is not None and v > hi:
        probs.add(where, key, f"{v} is above the maximum {hi}")
    return float(v)


def _block(probs: Problems, doc: dict, key: str) -> dict:
    b = doc.get(key)
    if not isinstance(b, dict):
        probs.add(key, "-", "missing or not an object")
        return {}
    return b


def _polygon(probs: Problems, where: str, field: str, poly: Any, size: int) -> None:
    if not isinstance(poly, list) or len(poly) < 3:
        probs.add(where, field, "must be a list of ≥ 3 [x, y] points")
        return
    for i, pt in enumerate(poly):
        if (not isinstance(pt, list) or len(pt) != 2
                or not all(isinstance(c, (int, float)) and not isinstance(c, bool) for c in pt)):
            probs.add(where, f"{field}[{i}]", "must be [x, y] numbers")
        elif not (0 <= pt[0] <= size and 0 <= pt[1] <= size):
            probs.add(where, f"{field}[{i}]", f"point {pt} is outside the map 0..{size}")


def validate_blueprint(doc: Any, terrains: TerrainTable, file: str = "world_blueprint.json") -> dict:
    probs = Problems(file)
    if not isinstance(doc, dict):
        probs.add("-", "-", "top level must be an object")
        probs.raise_if_any()
    _num(probs, "-", doc, "schema", 1, 1, integer=True)
    _num(probs, "-", doc, "seed", 0, 2 ** 32 - 1, integer=True)
    size = int(_num(probs, "-", doc, "size", 256, 4096, integer=True, default=2048))
    if size % 32:
        probs.add("-", "size", "must be a multiple of 32")
    rc = _block(probs, doc, "regions_cfg")
    _num(probs, "regions_cfg", rc, "border_warp", 0, 64)
    _num(probs, "regions_cfg", rc, "border_warp_cell", 4, 1024)
    _num(probs, "regions_cfg", rc, "macro_warp", 0, 256)
    _num(probs, "regions_cfg", rc, "macro_warp_cell", 16, 4096)
    _num(probs, "regions_cfg", rc, "min_area", 0)
    nz = _block(probs, doc, "noise")
    for k in ("height_cell", "moisture_cell", "patch_cell", "detail_cell", "warp_cell"):
        _num(probs, "noise", nz, k, 2, size)
    for k in ("height_octaves", "moisture_octaves", "patch_octaves", "detail_octaves"):
        _num(probs, "noise", nz, k, 1, 10, integer=True)
    _num(probs, "noise", nz, "height_persistence", 0.05, 0.95)
    _num(probs, "noise", nz, "warp_amp", 0, 256)
    _num(probs, "noise", nz, "region_blur", 1, 512, integer=True)
    _num(probs, "noise", nz, "drain_rise", 0, 2)
    _num(probs, "noise", nz, "drain_radius", 16, 4096)
    sea = _block(probs, doc, "sea")
    for k in ("level", "shallow_depth", "depth", "coast_warp", "coast_warp_cell", "coast_blur"):
        _num(probs, "sea", sea, k)
    polys = sea.get("polygons", [])
    if not isinstance(polys, list):
        probs.add("sea", "polygons", "must be a list of polygons")
    else:
        for i, p in enumerate(polys):
            _polygon(probs, "sea", f"polygons[{i}]", p, size)
    lk = _block(probs, doc, "lakes")
    for k in ("min_depth", "deep_depth", "min_area", "max_area"):
        _num(probs, "lakes", lk, k, 0)
    _num(probs, "lakes", lk, "max_count", 0, 250, integer=True)
    rv = _block(probs, doc, "rivers")
    _num(probs, "rivers", rv, "count", 0, 200, integer=True)
    for k in ("min_length", "source_h_min", "source_m_min", "spacing", "width2_after", "width3_after", "jitter"):
        _num(probs, "rivers", rv, k, 0)
    _num(probs, "rivers", rv, "ford_spacing", 8, 40)
    _num(probs, "rivers", rv, "ford_len", 1, 8, integer=True)
    cl = _block(probs, doc, "cliffs")
    _num(probs, "cliffs", cl, "slope", 0)
    _num(probs, "cliffs", cl, "terrace_step", 0.005)
    _num(probs, "cliffs", cl, "ramp_spacing", 8, 24, integer=True)
    _num(probs, "cliffs", cl, "ramp_width", 1, 8, integer=True)
    _num(probs, "cliffs", cl, "ramp_warp", 0, 64)
    _num(probs, "cliffs", cl, "min_height", -1, 2)
    bd = _block(probs, doc, "border")
    _num(probs, "border", bd, "width", 1, 128, integer=True)
    _num(probs, "border", bd, "jitter", 0, 32, integer=True)
    cn = _block(probs, doc, "connect")
    if "breach_terrain" in cn:
        try:
            terrains.id(str(cn["breach_terrain"]), f"{file} :: connect :: breach_terrain")
        except WorldGenError as ex:
            probs.items.append(str(ex))
    _num(probs, "connect", cn, "min_pocket", 1)
    _num(probs, "connect", cn, "min_reachable", 0, 1)
    tiers = _block(probs, doc, "tiers")
    for t in ("1", "2", "3", "4", "5"):
        tb = tiers.get(t)
        if not isinstance(tb, dict):
            probs.add("tiers", t, "missing tier block")
            continue
        _num(probs, f"tiers.{t}", tb, "radius", 4, 256)
        _num(probs, f"tiers.{t}", tb, "spacing", 0, 2048)

    rd = _block(probs, doc, "roads")
    for k, lo, hi in (("k_near_small", 1, 8), ("k_near_large", 1, 8), ("corridor", 2, 64), ("coarse", 2, 16),
                      ("slope_cost", 0, 10000), ("shallow_factor", 1, 100), ("road_factor", 0.05, 1),
                      ("heuristic", 0.05, 2), ("cobble_min_tier", 1, 5), ("cobble_width", 1, 3),
                      ("dirt_width", 1, 3)):
        _num(probs, "roads", rd, k, lo, hi)
    if size % int(rd.get("coarse", 4) or 4):
        probs.add("roads", "coarse", "must divide size")
    ft = _block(probs, doc, "features")
    for k in ("edge_margin", "settlement_margin", "poi_spacing", "ruins_per_region", "ruin_spacing",
              "camp_spacing", "camp_settlement_min", "shrine_spacing", "shrine_road_max", "nest_spacing",
              "zone_spacing", "zone_level_spread", "zone_nest_link", "resource_radius", "site_buildable_min",
              "site_water_bonus", "site_noise"):
        _num(probs, "features", ft, k, 0)
    for k in ("camp_road", "zone_radius"):
        rg = ft.get(k)
        if not isinstance(rg, list) or len(rg) != 2 or not all(isinstance(c, (int, float)) for c in rg)                 or rg[0] > rg[1]:
            probs.add("features", k, "must be [lo, hi] with lo ≤ hi")
    obl = ft.get("ore_by_level")
    if (not isinstance(obl, list) or not obl
            or not all(isinstance(e, list) and len(e) == 2 and isinstance(e[0], int) and isinstance(e[1], str)
                       for e in obl) or obl[-1][0] < 100):
        probs.add("features", "ore_by_level", "must be [[max_level, ore], …] ending at level ≥ 100")
    rdef = ft.get("resources_default")
    if not isinstance(rdef, dict) or any(k not in rdef for k in ("ore", "herbs", "fishing")):
        probs.add("features", "resources_default", "must be {ore, herbs, fishing}")

    regions = doc.get("regions")
    if not isinstance(regions, list) or not regions:
        probs.add("regions", "-", "missing or empty list")
        probs.raise_if_any()
    if len(regions) > REGION_MAX:
        probs.add("regions", "-", f"at most {REGION_MAX} regions")
    seen: set[str] = set()
    totals = {k: 0 for k in COUNT_KEYS}
    starts = 0
    for ri, r in enumerate(regions):
        where = f"regions[{ri}]"
        if not isinstance(r, dict):
            probs.add(where, "-", "must be an object")
            continue
        rid = r.get("id")
        if not isinstance(rid, str) or not ID_RE.match(rid):
            probs.add(where, "id", "must be a snake_case id")
        else:
            where = rid
            if rid in seen:
                probs.add(where, "id", "duplicate region id")
            seen.add(rid)
        for k in ("name", "macro", "theme", "climate"):
            if not isinstance(r.get(k), str) or not r.get(k):
                probs.add(where, k, "must be a non-empty string")
        lv = r.get("levels")
        if (not isinstance(lv, list) or len(lv) != 2 or not all(isinstance(v, int) for v in lv)
                or not (1 <= lv[0] <= lv[1] <= 100)):
            probs.add(where, "levels", "must be [lo, hi] integers with 1 ≤ lo ≤ hi ≤ 100")
        _num(probs, where, r, "elevation", -0.5, 1.5)
        _num(probs, where, r, "relief", 0, 1)
        _num(probs, where, r, "moisture", -1, 1)
        _num(probs, where, r, "cliff_scale", 0.05, 20)
        if not isinstance(r.get("rivers"), bool):
            probs.add(where, "rivers", "must be true or false")
        for k in ("coast",):
            if k in r:
                try:
                    terrains.id(str(r[k]), f"{file} :: {where} :: {k}")
                except WorldGenError as ex:
                    probs.items.append(str(ex))
            else:
                probs.add(where, k, "missing")
        if r.get("border") not in BORDER_KINDS:
            probs.add(where, "border", f"must be one of {sorted(BORDER_KINDS)}")
        if r.get("start") is True:
            starts += 1
        if "polygon" in r:
            _polygon(probs, where, "polygon", r["polygon"], size)
        seeds = r.get("seeds")
        if not isinstance(seeds, list) or not seeds:
            probs.add(where, "seeds", "must be a non-empty list of [x, y, weight]")
        else:
            for si, s in enumerate(seeds):
                if (not isinstance(s, list) or len(s) != 3
                        or not all(isinstance(c, (int, float)) and not isinstance(c, bool) for c in s)):
                    probs.add(where, f"seeds[{si}]", "must be [x, y, weight] numbers")
                elif not (0 <= s[0] < size and 0 <= s[1] < size) or s[2] <= 0:
                    probs.add(where, f"seeds[{si}]", f"{s}: x, y inside the map and weight > 0")
        biome = r.get("biome")
        if not isinstance(biome, list) or not biome:
            probs.add(where, "biome", "must be a non-empty list of rules")
        else:
            for bi, rule in enumerate(biome):
                f = f"biome[{bi}]"
                if not isinstance(rule, dict) or "t" not in rule:
                    probs.add(where, f, "each rule needs a terrain 't'")
                    continue
                try:
                    terrains.id(str(rule["t"]), f"{file} :: {where} :: {f}.t")
                except WorldGenError as ex:
                    probs.items.append(str(ex))
                for k in rule:
                    if k == "t":
                        continue
                    if k not in BIOME_VARS:
                        probs.add(where, f"{f}.{k}", f"unknown variable (use {', '.join(BIOME_VARS)})")
                        continue
                    rg = rule[k]
                    if (not isinstance(rg, list) or len(rg) != 2
                            or not all(isinstance(c, (int, float)) for c in rg) or rg[0] >= rg[1]):
                        probs.add(where, f"{f}.{k}", "must be [lo, hi] with lo < hi")
            last = biome[-1]
            if isinstance(last, dict) and any(k in last for k in BIOME_VARS):
                probs.add(where, f"biome[{len(biome) - 1}]", "the last rule must be a default (terrain only)")
        for k in ("families", "dungeon_kinds", "nest_kinds"):
            v = r.get(k)
            if not isinstance(v, list) or not v or not all(isinstance(e, str) and ID_RE.match(e) for e in v):
                probs.add(where, k, "must be a non-empty list of snake_case ids")
        res = r.get("resources", {})
        if not isinstance(res, dict):
            probs.add(where, "resources", "must be an object {ore, herbs, fishing}")
        else:
            for k in res:
                if k not in ("ore", "herbs", "fishing"):
                    probs.add(where, f"resources.{k}", "unknown resource (ore, herbs, fishing)")
                else:
                    _num(probs, f"{where}.resources", res, k, 0, 50, integer=True)
        counts = r.get("counts")
        if not isinstance(counts, dict):
            probs.add(where, "counts", "missing")
        else:
            for k in COUNT_KEYS:
                v = _num(probs, f"{where}.counts", counts, k, 0, 1000, integer=True)
                totals[k] += int(v)
    if starts != 1:
        probs.add("regions", "start", f"exactly one region must have \"start\": true (found {starts})")
    for k, want in TIER_TOTALS.items():
        if totals[k] != want:
            probs.add("regions", f"counts.{k}", f"total {totals[k]} ≠ required {want} (design bible §4)")

    rids = {r.get("id") for r in regions if isinstance(r, dict)}
    named = doc.get("named_settlements", [])
    if not isinstance(named, list):
        probs.add("named_settlements", "-", "must be a list")
        named = []
    for ni, ns in enumerate(named):
        w = f"named_settlements[{ni}]"
        if not isinstance(ns, dict):
            probs.add(w, "-", "must be an object")
            continue
        if ns.get("region") not in rids:
            probs.add(w, "region", f"unknown region '{ns.get('region')}'")
        if ns.get("tier") not in (1, 2, 3, 4, 5):
            probs.add(w, "tier", "must be 1..5")
        if not isinstance(ns.get("id"), str) or not ID_RE.match(ns.get("id", "")):
            probs.add(w, "id", "must be a snake_case id")
        nr = ns.get("near")
        if nr is not None and (not isinstance(nr, list) or len(nr) != 2
                               or not all(isinstance(c, (int, float)) and 0 <= c < size for c in nr)):
            probs.add(w, "near", "must be [x, y] inside the map (preferred site)")
    st = doc.get("start")
    if not isinstance(st, dict):
        probs.add("start", "-", "missing block")
    else:
        names = {ns.get("id") for ns in named if isinstance(ns, dict)}
        for k in ("mournvale", "halvern"):
            if st.get(k) not in names:
                probs.add("start", k, f"must name a named_settlements id (got '{st.get(k)}')")
        for k in ("gallows_hill_dist", "hollow_crypt_dist", "halvern_road_dist", "first_zone_dist",
                  "first_zone_levels"):
            rg = st.get(k)
            if not isinstance(rg, list) or len(rg) != 2 or not all(isinstance(c, (int, float)) for c in rg) \
                    or rg[0] > rg[1]:
                probs.add("start", k, "must be [lo, hi] with lo ≤ hi")
        _num(probs, "start", st, "halvern_min_straight", 0)
    probs.raise_if_any()
    return doc


def load_blueprint(terrains: TerrainTable, path: Path = BLUEPRINT_PATH) -> dict:
    probs = Problems(path.name)
    doc = _load(path, probs)
    probs.raise_if_any()
    return validate_blueprint(doc, terrains, path.name)


def load_overrides(path: Path = OVERRIDES_PATH) -> dict:
    """Read and shape-check the overrides file; overrides.apply checks each entry and applies it."""
    probs = Problems(path.name)
    if not path.exists():
        return {"schema": 1, "overrides": []}
    doc = _load(path, probs)
    probs.raise_if_any()
    if not isinstance(doc, dict) or not isinstance(doc.get("overrides", []), list):
        probs.add("-", "overrides", "must be an object with an 'overrides' list")
    probs.raise_if_any()
    return doc
