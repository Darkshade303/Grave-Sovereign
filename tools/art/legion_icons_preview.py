r"""legion_icons_preview.py — 4x contact sheet of the Step 25 part B legion icons (stances, hold, recall, focus mark,
bond, evolve) next to a 1x strip, read from the committed `ui` atlas.

Usage (PowerShell, any folder):  python tools\art\legion_icons_preview.py
Output: tools/out/legion_icons_4x.png
"""
from __future__ import annotations

import json
from pathlib import Path

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parents[2]
NAMES = ["stance_aggressive", "stance_defensive", "stance_support", "stance_passive",
         "hold", "recall", "focus", "bond", "evolve"]


def main() -> int:
    man = json.loads((ROOT / "datafiles" / "art" / "ui_manifest.json").read_text(encoding="utf-8-sig"))
    frames = {f["key"]: f for f in man["frames"]}
    page = Image.open(ROOT / "datafiles" / "art" / "ui_atlas_0.png").convert("RGBA")
    scale, cell = 4, 12
    sheet = Image.new("RGBA", (len(NAMES) * (cell * scale + 12) + 12, cell * scale + 56), (40, 36, 46, 255))
    draw = ImageDraw.Draw(sheet)
    for i, nm in enumerate(NAMES):
        f = frames[f"ui/icon/{nm}"]
        icon = page.crop((f["x"], f["y"], f["x"] + f["w"], f["y"] + f["h"]))
        x = 12 + i * (cell * scale + 12)
        sheet.alpha_composite(icon.resize((cell * scale, cell * scale), Image.NEAREST), (x, 8))
        sheet.alpha_composite(icon, (x, cell * scale + 16))                      # the real 1x size
        draw.text((x, cell * scale + 32), nm.replace("stance_", "")[:9], fill=(220, 220, 220, 255))
    out = ROOT / "tools" / "out"
    out.mkdir(parents=True, exist_ok=True)
    sheet.convert("RGB").save(out / "legion_icons_4x.png")
    print("legion_icons_preview: tools/out/legion_icons_4x.png")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
