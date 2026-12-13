r"""gen_guild.py (Step 56): guild card icons (7 rank frames), rank badges, quest-type icons.
Usage: python tools\art\gen_guild.py [--determinism|--check]"""
from __future__ import annotations

import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import gen_common  # noqa: E402

if __name__ == "__main__":
    sys.exit(gen_common.main("guild", "guild", sys.argv[1:]))
