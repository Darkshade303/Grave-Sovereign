"""gen_hero.py — the necromancer hero art (Step 14): rig renderer -> tintable 16x24 layer sheets, then the rig checks.

Usage (PowerShell, any folder):
    python tools\\art\\gen_hero.py                 build the hero sets (datafiles/art/hero_*), rig file, previews,
                                                  then run the rig checks (tools/art/rig/checks.py)
    python tools\\art\\gen_hero.py --determinism   build twice and compare the SHA-256 of every written file
    python tools\\art\\gen_hero.py --no-checks     build only
Definitions (data, not code): tools/art/rig/defs/humanoid.json (skeleton, anchors, slot order),
humanoid_clips.json (clips), hero_layers.json (layers). Contract: docs/systems/rig.md.
Previews: tools/out/previews/hero/ (contact sheets, GIF per clip x direction, appearance grid, mirror check,
silhouettes). Budget: the whole run (build + checks) must stay under 600 s; the summary line prints the time.
Summary line: `gen_hero: S sets, F files, checks E errors, T s` (exit 1 on any error or a determinism mismatch).
"""
from __future__ import annotations

import argparse
import platform
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import build  # noqa: E402
from rig import checks  # noqa: E402

BUDGET_S = 600.0                       # the gear and character-creator layers are part of this build


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--determinism", action="store_true", help="build twice and compare the file hashes")
    ap.add_argument("--no-checks", action="store_true", help="skip the rig checks")
    a = ap.parse_args(argv)
    import numpy
    import PIL
    print(f"gen_hero: Python {platform.python_version()}, NumPy {numpy.__version__}, Pillow {PIL.__version__}")
    t0 = time.perf_counter()
    try:
        first = build.run(["hero"], build.DEFAULT_SEED)
        bad = []
        if a.determinism:
            second = build.run(["hero"], build.DEFAULT_SEED, out_preview=None, quiet=True)
            bad = sorted(k for k in set(first) | set(second) if first.get(k) != second.get(k))
            for k in bad:
                print(f"ERROR determinism: {k} differs between two runs")
            print(f"gen_hero: determinism {'OK' if not bad else 'FAILED'} ({len(first)} files hashed twice)")
    except build.BuildError as ex:
        print(f"ERROR art build: {ex}")
        return 1
    errs = 0 if a.no_checks else checks.run()
    dt = time.perf_counter() - t0
    over = dt > BUDGET_S * (2 if a.determinism else 1)
    if over:
        print(f"ERROR gen_hero took {dt:.1f} s (budget {BUDGET_S:.0f} s)")
    sets = sum(1 for k in first if k.endswith("_manifest.json"))
    print(f"gen_hero: {sets} sets, {len(first)} files, checks {'skipped' if a.no_checks else ('0 errors' if not errs else 'FAILED')}, {dt:.1f} s")
    return 1 if (errs or bad or over) else 0


if __name__ == "__main__":
    sys.exit(main())
