r"""gen_spell_icons.py (Step 23). Usage: python toolsrt\gen_spell_icons.py [--determinism|--check]"""
from __future__ import annotations

import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import gen_common  # noqa: E402

if __name__ == "__main__":
    sys.exit(gen_common.main("spell_icons", "icons", sys.argv[1:]))
