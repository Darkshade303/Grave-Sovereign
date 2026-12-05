r"""gen_monsters.py — creature art (Step 20): monsters and animals with elite / mutant / undead variants and corpses.

Usage (PowerShell, any folder):
    python tools\art\gen_monsters.py                 build the sets (datafiles/art/monsters*), previews, checks
    python tools\art\gen_monsters.py --determinism   build twice and compare the SHA-256 of every written file
    python tools\art\gen_monsters.py --check         only check the committed files (used by check_all)
Species: tools/art/rig/defs/creature_species.json. Previews: tools/out/previews/monsters/.
"""
from __future__ import annotations

import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
sys.path.insert(0, str(HERE.parent))

import build  # noqa: E402
from creatures import checks  # noqa: E402


def main(argv: list[str]) -> int:
    t0 = time.perf_counter()
    bad: list[str] = []
    if "--check" not in argv:
        try:
            first = build.run(["creatures"], build.DEFAULT_SEED)
            if "--determinism" in argv:
                second = build.run(["creatures"], build.DEFAULT_SEED, out_preview=None, quiet=True)
                bad = sorted(k for k in set(first) | set(second) if first.get(k) != second.get(k))
                for k in bad:
                    print(f"ERROR determinism: {k} differs between two runs")
                print(f"gen_monsters: determinism {'OK' if not bad else 'FAILED'} ({len(first)} files)")
        except (build.BuildError, ValueError) as ex:
            print(f"ERROR art build: {ex}")
            return 1
    errs = checks.run()
    print(f"gen_monsters: {errs} errors, {time.perf_counter() - t0:.1f} s")
    return 1 if (errs or bad) else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
