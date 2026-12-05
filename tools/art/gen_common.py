"""gen_common.py — shared driver of the Step 17 generators (gen_ui.py, gen_font.py): build one registered set,
optional determinism run, then the set module's manifest checks (check_<slot>_doc) on what was written."""
from __future__ import annotations

import argparse
import json
import platform
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import build  # noqa: E402

BUDGET_S = 30.0


def check_committed(set_name: str, slot: str) -> int:
    """Runs the set's check_<slot>_doc on the committed manifest + pages. Returns the error count (printed)."""
    import numpy as np
    from PIL import Image
    mod = build.load_set_module(set_name)
    man_path = build.OUT_ART / f"{set_name}_manifest.json"
    if not man_path.exists():
        print(f"ERROR {man_path.name} missing (run tools/art/gen_{set_name}.py)")
        return 1
    doc = json.loads(man_path.read_text(encoding="utf-8-sig"))
    pages = []
    for p in doc.get("pages", []):
        f = build.ROOT / "datafiles" / p["file"]
        pages.append(np.asarray(Image.open(f).convert("RGBA")) if f.exists() else None)
    fn = getattr(mod, f"check_{slot}_doc")
    errs = fn(doc, pages) if slot == "font" else fn(doc)
    for e in errs[:40]:
        print(f"ERROR {set_name}: {e}")
    return len(errs)


def main(set_name: str, slot: str, argv: list[str]) -> int:
    ap = argparse.ArgumentParser(description=f"build the `{set_name}` art set")
    ap.add_argument("--determinism", action="store_true", help="build twice and compare the file hashes")
    ap.add_argument("--check", action="store_true", help="only check the committed manifest")
    a = ap.parse_args(argv)
    if a.check:
        n = check_committed(set_name, slot)
        print(f"gen_{set_name} --check: {'OK' if n == 0 else f'{n} errors'}")
        return 1 if n else 0
    import numpy
    import PIL
    print(f"gen_{set_name}: Python {platform.python_version()}, NumPy {numpy.__version__}, Pillow {PIL.__version__}")
    t0 = time.perf_counter()
    try:
        first = build.run([set_name], build.DEFAULT_SEED)
        bad = []
        if a.determinism:
            second = build.run([set_name], build.DEFAULT_SEED, out_preview=None, quiet=True)
            bad = sorted(k for k in set(first) | set(second) if first.get(k) != second.get(k))
            for k in bad:
                print(f"ERROR determinism: {k} differs between two runs")
            print(f"gen_{set_name}: determinism {'OK' if not bad else 'FAILED'} ({len(first)} files hashed twice)")
    except (build.BuildError, ValueError) as ex:
        print(f"ERROR art build: {ex}")
        return 1
    errs = check_committed(set_name, slot)
    dt = time.perf_counter() - t0
    over = dt > BUDGET_S
    if over:
        print(f"ERROR gen_{set_name} took {dt:.1f} s (budget {BUDGET_S:.0f} s)")
    print(f"gen_{set_name}: {len(first)} files, checks {'0 errors' if not errs else f'{errs} errors'}, {dt:.1f} s")
    return 1 if (errs or bad or over) else 0
