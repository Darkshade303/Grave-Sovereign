r"""gen_craft.py (Step 34): station props, working overlays, recipe category icons.
Usage: python tools\art\gen_craft.py [--determinism|--check]"""
from __future__ import annotations

import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import gen_common  # noqa: E402

if __name__ == "__main__":
    sys.exit(gen_common.main("craft", "craft", sys.argv[1:]))
