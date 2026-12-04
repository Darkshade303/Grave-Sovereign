"""read_world.py — reference reader CLI for overworld.bin (Step 10). Module API: binfile.WorldFile.

Usage (PowerShell, any folder):
    python tools\\worldgen\\read_world.py                      header + terrain/region statistics
    python tools\\worldgen\\read_world.py --chunk 3 5          dump chunk (3, 5): terrain ids as a 32×32 grid + legend
    python tools\\worldgen\\read_world.py --chunk 3 5 --layer region
    python tools\\worldgen\\read_world.py --file <path>        read another file
    python tools\\worldgen\\read_world.py --write-test         (re)write datafiles/world/world_test.bin (known contents)
    python tools\\worldgen\\read_world.py --check-test         verify world_test.bin against its formulas
"""
from __future__ import annotations

import argparse
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import numpy as np  # noqa: E402

import binfile  # noqa: E402
from common import BIN_PATH, GENERATOR_VERSION, TEST_BIN_PATH, TerrainTable, WorldGenError  # noqa: E402


def test_layers(w: int = 64, h: int = 32) -> dict[str, np.ndarray]:
    """Known contents of world_test.bin (formulas in docs/schemas/world_bin.md)."""
    ys, xs = np.mgrid[0:h, 0:w].astype(np.int64)
    return {
        "terrain": ((xs + 2 * ys) % 23).astype(np.uint8),
        "object": (xs * 64 + ys).astype(np.uint16),
        "above": (65535 - xs - ys * 64).astype(np.uint16),
        "variant": ((xs * 7 + ys * 13) % 256).astype(np.uint8),
        "region": (1 + (xs >> 5)).astype(np.uint8),
        "height": ((xs * 4 + ys) % 256).astype(np.uint8),
    }


def write_test(path: Path = TEST_BIN_PATH) -> bytes:
    return binfile.write_world(path, test_layers(), 7, GENERATOR_VERSION, bytes(32), 0)


def check_test(path: Path = TEST_BIN_PATH) -> list[str]:
    errs = []
    wf = binfile.WorldFile(path)
    if (wf.width, wf.height, wf.seed) != (64, 32, 7):
        errs.append(f"header {wf.width}x{wf.height} seed {wf.seed} != 64x32 seed 7")
    got = wf.full_layers()
    for name, arr in test_layers().items():
        if not np.array_equal(got[name], arr):
            errs.append(f"layer {name} differs from its formula")
    c = wf.chunk(1, 0)
    pinned = {"terrain": 22, "object": 2245, "above": 65180, "variant": 54, "region": 2, "height": 145}
    for k, v in pinned.items():
        if int(c[k][5, 3]) != v:
            errs.append(f"pinned chunk (1,0) tile (3,5) {k} = {int(c[k][5, 3])}, expected {v}")
    return errs


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description="overworld.bin reader (Step 10)")
    ap.add_argument("--file", type=Path, default=None)
    ap.add_argument("--chunk", type=int, nargs=2, metavar=("CX", "CY"))
    ap.add_argument("--layer", default="terrain", choices=[n for n, _, _ in binfile.LAYERS])
    ap.add_argument("--write-test", action="store_true")
    ap.add_argument("--check-test", action="store_true")
    args = ap.parse_args(argv)
    try:
        if args.write_test:
            data = write_test()
            print(f"wrote {TEST_BIN_PATH} ({len(data)} bytes)")
            errs = check_test()
            print("test file OK" if not errs else "\n".join(errs))
            return 0 if not errs else 1
        if args.check_test:
            errs = check_test(args.file or TEST_BIN_PATH)
            for e in errs:
                print(f"FAIL {e}")
            print("world_test.bin OK" if not errs else f"world_test.bin FAILED ({len(errs)})")
            return 0 if not errs else 1
        path = args.file or BIN_PATH
        wf = binfile.WorldFile(path)
        print(f"{path.name}: NMWB v{wf.format_version}, {wf.width}x{wf.height} tiles, {wf.chunks_x}x{wf.chunks_y} "
              f"chunks, gen v{wf.generator_version}, seed {wf.seed}, flags {wf.flags}, blueprint {wf.blueprint_sha[:16]}…")
        try:
            names = TerrainTable().names
        except WorldGenError:
            names = []
        if args.chunk:
            cx, cy = args.chunk
            c = wf.chunk(cx, cy)
            a = c[args.layer]
            print(f"chunk ({cx}, {cy}) = tiles x {cx * 32}..{cx * 32 + 31}, y {cy * 32}..{cy * 32 + 31}; "
                  f"layer {args.layer} (rows = ly 0..31)")
            wdt = max(2, len(str(int(a.max()))))
            for row in a:
                print(" ".join(f"{int(v):>{wdt}}" for v in row))
            if args.layer == "terrain" and names:
                ids = sorted({int(v) for v in np.unique(a)})
                print("legend: " + ", ".join(f"{i}={names[i] if i < len(names) else '?'}" for i in ids))
            return 0
        L = wf.full_layers()
        t = np.bincount(L["terrain"].ravel(), minlength=max(len(names), 1))
        print("terrain: " + ", ".join(f"{names[i] if i < len(names) else i} {int(n):,}" for i, n in enumerate(t) if n))
        r = np.bincount(L["region"].ravel())
        print("regions: " + ", ".join(f"{i}:{int(n):,}" for i, n in enumerate(r) if n))
        print(f"objects: {int((L['object'] > 0).sum()):,}; above: {int((L['above'] > 0).sum()):,}")
        return 0
    except (binfile.WorldFileError, OSError) as ex:
        print(f"READ FAILED: {ex}")
        return 1


if __name__ == "__main__":
    sys.exit(main())
