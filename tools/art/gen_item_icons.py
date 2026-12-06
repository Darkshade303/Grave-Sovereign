r"""gen_item_icons.py (Step 30). Usage: python tools\art\gen_item_icons.py [--determinism|--check]"""
from __future__ import annotations

import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import gen_common  # noqa: E402

if __name__ == "__main__":
    sys.exit(gen_common.main("item_icons", "items", sys.argv[1:]))
