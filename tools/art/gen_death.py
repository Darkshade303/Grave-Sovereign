r"""gen_death.py — the death art (Step 19): slash arcs, impact sparks, hit puffs, death puff, test bolt, status icons.

Usage (PowerShell, any folder):
    python tools\art\gen_death.py                 build the `death` set (datafiles/art/death_*), contact sheet, checks
    python tools\art\gen_death.py --determinism   build twice and compare the SHA-256 of every written file
    python tools\art\gen_death.py --check         only check the committed manifest (used by check_all)
Definitions: tools/art/sets/death.py. Previews: tools/out/art_death_contact.png (4x, labelled) + one GIF per
animation (tools/out/art_death_*.gif). Contract: docs/systems/death_and_rules.md.
Summary line: `gen_death: F files, checks E errors, T s` (exit 1 on any error).
"""
from __future__ import annotations

import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import gen_common  # noqa: E402

if __name__ == "__main__":
    sys.exit(gen_common.main("death", "death", sys.argv[1:]))
