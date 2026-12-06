r"""gen_skill_tree.py (Step 26). Usage: python tools\art\gen_skill_tree.py [--determinism|--check]
Builds the `skill_tree` set (node frames per state, overlays, rank pips, branch emblems, 25 glyph icons x 7 branches).
Preview: python tools\art\skill_tree_preview.py -> tools/out/skill_tree_states_4x.png."""
from __future__ import annotations

import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import gen_common  # noqa: E402

if __name__ == "__main__":
    sys.exit(gen_common.main("skill_tree", "tree", sys.argv[1:]))
