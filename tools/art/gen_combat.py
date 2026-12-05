r"""gen_combat.py — the combat art (Step 19): slash arcs, impact sparks, hit puffs, death puff, test bolt, status icons.

Usage (PowerShell, any folder):
    python tools\art\gen_combat.py                 build the `combat` set (datafiles/art/combat_*), contact sheet, checks
    python tools\art\gen_combat.py --determinism   build twice and compare the SHA-256 of every written file
    python tools\art\gen_combat.py --check         only check the committed manifest (used by check_all)
Definitions: tools/art/sets/combat.py. Previews: tools/out/art_combat_contact.png (4x, labelled) + one GIF per
animation (tools/out/art_combat_*.gif). Contract: docs/systems/combat.md §12.
Summary line: `gen_combat: F files, checks E errors, T s` (exit 1 on any error).
"""
from __future__ import annotations

import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import gen_common  # noqa: E402

if __name__ == "__main__":
    sys.exit(gen_common.main("combat", "combat", sys.argv[1:]))
