r"""gen_ui.py — the UI kit art (Step 17): 9-slice panels, buttons, slots, bars, scrollbar, tabs, cursors, icons.

Usage (PowerShell, any folder):
    python tools\art\gen_ui.py                 build the `ui` set (datafiles/art/ui_*), contact sheet, checks
    python tools\art\gen_ui.py --determinism   build twice and compare the SHA-256 of every written file
    python tools\art\gen_ui.py --check         only check the committed manifest (used by check_all)
Definitions: tools/art/sets/ui.py. Preview: tools/out/ui_contact_4x.png (each panel at 3 sizes, button / slot
states, bars at 0/25/50/100 %, scrollbar, tabs, cursors, labelled icons). Contract: docs/systems/ui.md.
Summary line: `gen_ui: F files, checks E errors, T s` (exit 1 on any error).
"""
from __future__ import annotations

import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import gen_common  # noqa: E402

if __name__ == "__main__":
    sys.exit(gen_common.main("ui", "ui", sys.argv[1:]))
