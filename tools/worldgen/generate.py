"""generate.py — build the overworld from design/world_blueprint.json (Step 10).

Usage (PowerShell, any folder):
    python tools\\worldgen\\generate.py --seed 1337 --part a        Part A: terrain, regions, rivers, lakes
    python tools\\worldgen\\generate.py                             seed from the blueprint, part a
    python tools\\worldgen\\generate.py --out tools\\out\\try        write everything to another folder
    python tools\\worldgen\\generate.py --big                       also write a 2048² overview
Outputs: datafiles/world/overworld.bin, datafiles/world/world_meta.json, tools/out/world_overview.png,
tools/out/world_report.md. Prints the SHA-256 of overworld.bin. Exit 1 with a clear message on any failure.
"""
from __future__ import annotations

import argparse
import hashlib
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import binfile  # noqa: E402
import overview  # noqa: E402
import report  # noqa: E402
import terrain  # noqa: E402
from blueprint import load_blueprint, load_overrides  # noqa: E402
from common import (BIN_PATH, BLUEPRINT_PATH, GENERATOR_VERSION, META_PATH, OUT_DIR, TerrainTable,  # noqa: E402
                    Timer, WorldGenError, versions, write_json, write_text)


def build(seed: int | None = None, part: str = "a", out: Path | None = None, big: bool = False,
          quiet: bool = False, png: bool = True) -> dict:
    """Run the generator; returns {bin_sha, meta_sha, world, paths}. Raises WorldGenError."""
    timer = Timer(quiet)
    T = TerrainTable()
    bp = load_blueprint(T)
    load_overrides()                        # Part A: shape check only (applied in Part B)
    if part != "a":
        raise WorldGenError("--part b/all: Part B (roads, settlements, POIs, zones, overrides) is not built yet "
                            "(TODO(step-10b))")
    seed = int(bp["seed"] if seed is None else seed)
    bp_bytes = BLUEPRINT_PATH.read_bytes()
    bp_sha = hashlib.sha256(bp_bytes).digest()
    timer.lap("load")
    W = terrain.World(bp, T, seed)
    layers = terrain.run_part_a(W, timer)
    if W.stats["connect_fail"]:
        raise WorldGenError("connectivity failed:\n  " + "\n  ".join(W.stats["connect_fail"]))
    bin_path = (out / "overworld.bin") if out else BIN_PATH
    meta_path = (out / "world_meta.json") if out else META_PATH
    out_dir = out if out else OUT_DIR
    data = binfile.write_world(bin_path, layers, seed, GENERATOR_VERSION, bp_sha, binfile.FLAG_TERRAIN)
    bin_sha = hashlib.sha256(data).hexdigest()
    timer.lap("write bin")
    vers = versions()
    meta = report.build_meta(W, part, bin_sha, bp_sha.hex(), vers, GENERATOR_VERSION)
    write_json(meta_path, meta)
    meta_sha = hashlib.sha256(meta_path.read_bytes()).hexdigest()
    paths = {"bin": bin_path, "meta": meta_path}
    if png:
        paths["png"] = overview.render(W, out_dir / "world_overview.png", 2)
        if big:
            paths["png_big"] = overview.render(W, out_dir / "world_overview_2048.png", 1)
        timer.lap("overview")
    sizes = {"overworld.bin": len(data), "world_meta.json": meta_path.stat().st_size}
    rep = report.build_report(W, part, bin_sha, bp_sha.hex(), vers, timer, sizes)
    paths["report"] = out_dir / "world_report.md"
    write_text(paths["report"], rep)
    return {"bin_sha": bin_sha, "meta_sha": meta_sha, "world": W, "paths": paths, "sizes": sizes,
            "seconds": timer.total(), "layers": layers}


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description="Grave Sovereign world generator (Step 10)")
    ap.add_argument("--seed", type=int, default=None, help="terrain seed (default: blueprint seed)")
    ap.add_argument("--part", choices=["a", "b", "all"], default="a")
    ap.add_argument("--out", type=Path, default=None, help="write all outputs to this folder instead")
    ap.add_argument("--big", action="store_true", help="also write a 2048x2048 overview")
    ap.add_argument("--quiet", action="store_true")
    args = ap.parse_args(argv)
    try:
        res = build(args.seed, args.part, args.out, args.big, args.quiet)
    except WorldGenError as ex:
        print(f"WORLDGEN FAILED: {ex}")
        return 1
    for k, p in res["paths"].items():
        print(f"  {k:<8} {p}")
    for k, v in res["sizes"].items():
        print(f"  size     {k} {v:,} bytes")
    print(f"overworld.bin SHA-256 {res['bin_sha']}")
    print(f"world_meta.json SHA-256 {res['meta_sha']}")
    print(f"WORLDGEN OK part {args.part} seed {res['world'].seed} in {res['seconds']:.1f} s")
    return 0


if __name__ == "__main__":
    sys.exit(main())
