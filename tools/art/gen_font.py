r"""gen_font.py — the UI bitmap font (Step 17): sizes small / body / title, glyph frames + metrics.

Usage (PowerShell, any folder):
    python tools\art\gen_font.py                 build the `font` set (datafiles/art/font_*), specimens, checks
    python tools\art\gen_font.py --determinism   build twice and compare the SHA-256 of every written file
    python tools\art\gen_font.py --check         only check the committed manifest (used by check_all)
Glyph tables: tools/art/font_glyphs.py; set: tools/art/sets/font.py. Previews: tools/out/font_specimen_1x.png and
font_specimen_4x.png (all glyphs, pangram, digits, accented words). Contract: docs/schemas/font_manifest.md.
Summary line: `gen_font: F files, checks E errors, T s` (exit 1 on any error).
"""
from __future__ import annotations

import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import gen_common  # noqa: E402

if __name__ == "__main__":
    sys.exit(gen_common.main("font", "font", sys.argv[1:]))
