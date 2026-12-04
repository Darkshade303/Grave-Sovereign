"""validate.py — checks for the generated world (Step 10).

Usage (PowerShell, any folder):
    python tools\\worldgen\\validate.py              full: committed-output checks + regenerate in memory (temp folder)
                                                    and compare every chunk read back by the Python reader
    python tools\\worldgen\\validate.py --fast       committed outputs only: header, hashes, meta schema (check_all)
    python tools\\worldgen\\validate.py --file X     read X with the reader (e.g. a truncated copy -> fails loudly)
    python tools\\worldgen\\validate.py --truncate-demo   write a truncated copy to tools/out and show the failure
Exit 0 only if everything passes.
"""
from __future__ import annotations

import argparse
import hashlib
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import numpy as np  # noqa: E402

import binfile  # noqa: E402
import navgraph  # noqa: E402
from common import (BIN_PATH, BLUEPRINT_PATH, GENERATOR_VERSION, META_PATH, OUT_DIR, TEST_BIN_PATH,  # noqa: E402
                    TerrainTable, read_json)
from read_world import check_test  # noqa: E402

META_KEYS = {"schema": int, "generator_version": int, "seed": int, "size": int, "parts": list, "hashes": dict,
             "versions": dict, "terrain_ids": list, "start": dict, "regions": list, "rivers": list, "lakes": list,
             "settlements": list, "roads": dict, "pois": list, "shrines": list, "resource_zones": list,
             "spawn_zones": list, "structures": list, "overrides": list, "checks": list}
SETTLEMENT_KEYS = {"id", "name", "tier", "tier_name", "region", "x", "y", "radius", "reserved_rect", "square_rect",
                   "gates", "road_entries", "walls", "named"}
ZONE_KEYS = {"id", "region", "x", "y", "r", "shape", "level", "levels", "families", "cap", "density", "nest", "ambient"}
POI_KEYS = {"id", "kind", "subkind", "x", "y", "region", "isolated"}
REGION_KEYS = {"index", "id", "name", "macro", "theme", "levels", "climate", "area", "passable", "reachable",
               "centroid", "bbox", "counts", "start", "ambient_monsters"}


def check_meta(meta, errs: list[str], bp: dict | None = None, T: TerrainTable | None = None) -> None:
    f = "world_meta.json"
    if not isinstance(meta, dict):
        errs.append(f"{f} :: - :: top level must be an object")
        return
    for k, typ in META_KEYS.items():
        if k not in meta:
            errs.append(f"{f} :: - :: {k} :: missing")
        elif not isinstance(meta[k], typ) or (typ is int and isinstance(meta[k], bool)):
            errs.append(f"{f} :: - :: {k} :: must be {typ.__name__}")
    if errs:
        return
    if meta["schema"] != 1:
        errs.append(f"{f} :: - :: schema :: {meta['schema']} not supported")
    for i, r in enumerate(meta["regions"]):
        miss = REGION_KEYS - set(r)
        if miss:
            errs.append(f"{f} :: regions[{i}] :: {sorted(miss)} :: missing")
        elif r["index"] != i + 1:
            errs.append(f"{f} :: {r['id']} :: index :: {r['index']} != {i + 1}")
    if bp is not None:
        ids = [r["id"] for r in bp["regions"]]
        if [r.get("id") for r in meta["regions"]] != ids:
            errs.append(f"{f} :: regions :: id :: order/ids differ from the blueprint (regenerate)")
    if T is not None and meta["terrain_ids"] != T.names:
        errs.append(f"{f} :: terrain_ids :: - :: differ from the terrain manifest blend_priority (regenerate)")
    for i, rv in enumerate(meta["rivers"]):
        for k in ("id", "length", "width_max", "mouth", "points", "fords"):
            if k not in rv:
                errs.append(f"{f} :: rivers[{i}] :: {k} :: missing")
    if "b" in meta["parts"]:
        tiers = sorted(s.get("tier") for s in meta["settlements"])
        want = [1] * 8 + [2] * 12 + [3] * 9 + [4] * 5 + [5]
        if tiers != want:
            errs.append(f"{f} :: settlements :: tier :: counts by tier differ from 8/12/9/5/1")
        ids = set()
        for lst, keys, name in ((meta["settlements"], SETTLEMENT_KEYS, "settlements"),
                                (meta["spawn_zones"], ZONE_KEYS, "spawn_zones"),
                                (meta["pois"], POI_KEYS, "pois"), (meta["shrines"], POI_KEYS, "shrines")):
            for i, row in enumerate(lst):
                miss = keys - set(row)
                if miss:
                    errs.append(f"{f} :: {name}[{i}] :: {sorted(miss)} :: missing")
                    break
                if row["id"] in ids:
                    errs.append(f"{f} :: {row['id']} :: id :: duplicate")
                ids.add(row["id"])
        nodes = {n.get("id") for n in meta["roads"].get("nodes", [])}
        for i, e in enumerate(meta["roads"].get("edges", [])):
            if e.get("a") not in nodes or e.get("b") not in nodes:
                errs.append(f"{f} :: roads.edges[{i}] :: a/b :: unknown node")
                break
            if e.get("class") not in ("dirt", "cobble"):
                errs.append(f"{f} :: roads.edges[{i}] :: class :: must be dirt or cobble")
                break
        bad = [c["check"] for c in meta["checks"] if not c.get("pass")]
        if bad:
            errs.append(f"{f} :: checks :: pass :: failing checks recorded: {bad}")
    for i, lk in enumerate(meta["lakes"]):
        for k in ("id", "area", "centroid", "bbox", "region"):
            if k not in lk:
                errs.append(f"{f} :: lakes[{i}] :: {k} :: missing")


def check_committed(errs: list[str]) -> dict:
    """Header, hashes and schema of the committed outputs (no regeneration)."""
    T = TerrainTable()
    bp = read_json(BLUEPRINT_PATH)
    if not BIN_PATH.exists() or not META_PATH.exists():
        errs.append("overworld.bin / world_meta.json missing: run tools\\worldgen\\generate.py")
        return {}
    data = BIN_PATH.read_bytes()
    try:
        wf = binfile.WorldFile(data=data)
    except binfile.WorldFileError as ex:
        errs.append(f"overworld.bin :: header :: {ex}")
        return {}
    meta = read_json(META_PATH)
    check_meta(meta, errs, bp, T)
    sha = hashlib.sha256(data).hexdigest()
    bp_sha = hashlib.sha256(BLUEPRINT_PATH.read_bytes()).hexdigest()
    if isinstance(meta, dict) and isinstance(meta.get("hashes"), dict):
        if meta["hashes"].get("overworld_bin_sha256") != sha:
            errs.append("world_meta.json :: hashes.overworld_bin_sha256 :: does not match overworld.bin")
        if meta["hashes"].get("blueprint_sha256") != wf.blueprint_sha:
            errs.append("world_meta.json :: hashes.blueprint_sha256 :: does not match the bin header")
        if meta.get("seed") != wf.seed:
            errs.append("world_meta.json :: seed :: does not match the bin header")
    if wf.blueprint_sha != bp_sha:
        errs.append("overworld.bin :: blueprint_sha256 :: design/world_blueprint.json changed since the world was "
                    "built: regenerate (tools\\worldgen\\generate.py) or revert the blueprint")
    if wf.generator_version != GENERATOR_VERSION:
        errs.append(f"overworld.bin :: generator_version :: {wf.generator_version} != {GENERATOR_VERSION}")
    if (wf.width, wf.height) != (bp.get("size"), bp.get("size")):
        errs.append(f"overworld.bin :: width/height :: {wf.width}x{wf.height} != blueprint size {bp.get('size')}")
    navgraph.check(errs)                                     # Step 13: nav_graph.bin matches world_meta
    if TEST_BIN_PATH.exists():
        errs.extend(f"world_test.bin :: {e}" for e in check_test())
    else:
        errs.append("world_test.bin missing: python tools\\worldgen\\read_world.py --write-test")
    return {"wf": wf, "sha": sha}


def roundtrip(errs: list[str], seed: int | None = None) -> str:
    """Regenerate into a temp folder, read every chunk back, compare with the in-memory layers."""
    import generate
    with tempfile.TemporaryDirectory() as td:
        res = generate.build(seed, "all", Path(td), quiet=True, png=False, nav=False)
        wf = binfile.WorldFile(res["paths"]["bin"])
        for cy in range(wf.chunks_y):
            for cx in range(wf.chunks_x):
                c = wf.chunk(cx, cy)
                for name, arr in res["layers"].items():
                    ref = arr[cy * 32:(cy + 1) * 32, cx * 32:(cx + 1) * 32]
                    if not np.array_equal(c[name], ref.astype(c[name].dtype)):
                        errs.append(f"round trip :: chunk ({cx}, {cy}) :: layer {name} differs")
                        return res["bin_sha"]
        return res["bin_sha"]


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description="world output checks (Step 10)")
    ap.add_argument("--fast", action="store_true")
    ap.add_argument("--file", type=Path, default=None)
    ap.add_argument("--truncate-demo", action="store_true")
    args = ap.parse_args(argv)
    if args.file or args.truncate_demo:
        path = args.file
        if args.truncate_demo:
            path = OUT_DIR / "overworld_truncated.bin"
            data = BIN_PATH.read_bytes()
            OUT_DIR.mkdir(parents=True, exist_ok=True)
            path.write_bytes(data[:len(data) // 2])
            print(f"wrote {path} ({len(data) // 2:,} of {len(data):,} bytes)")
        try:
            wf = binfile.WorldFile(path)
            for cy in range(wf.chunks_y):
                for cx in range(wf.chunks_x):
                    wf.chunk(cx, cy)
        except binfile.WorldFileError as ex:
            print(f"READ FAILED (as expected for a damaged file): {ex}")
            return 1
        print(f"{path.name}: all {wf.chunks_x * wf.chunks_y} chunks read OK")
        return 0
    errs: list[str] = []
    info = check_committed(errs)
    if not args.fast and not errs:
        sha = roundtrip(errs, info["wf"].seed)
        if not errs:
            print(f"round trip: all chunks equal the in-memory layers (rebuilt SHA-256 {sha[:16]}…)")
            if sha != info["sha"]:
                errs.append("regenerated overworld.bin differs from the committed one (blueprint, code or library "
                            "versions changed since the build)")
    for e in errs:
        print(f"ERROR {e}")
    print(f"worldgen validate: {'OK' if not errs else f'{len(errs)} error(s)'}"
          + (" (fast)" if args.fast else ""))
    return 0 if not errs else 1


if __name__ == "__main__":
    sys.exit(main())
