r"""skill_tree_preview.py (Step 26): labelled 4x contact sheet of the skill tree art, read from the committed atlas.

Usage (PowerShell, any folder):  python tools\art\skill_tree_preview.py
Output: tools/out/skill_tree_states_4x.png (every node state with its overlay and pips, at 4x and the real 1x size, plus the
emblems) and tools/out/skill_tree_icons_4x.png (every Reanimation icon used by a node, then all 25 glyphs in all 7 tints).
"""
from __future__ import annotations

import json
from pathlib import Path

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parents[2]
STATES = ["locked", "available", "learned", "maxed", "excluded", "planned"]
OVER = {"locked": "lock", "available": "plus", "learned": "check", "maxed": "star", "excluded": "cross", "planned": "gear"}
BG = (34, 30, 42, 255)


def load():
    man = json.loads((ROOT / "datafiles" / "art" / "skill_tree_manifest.json").read_text(encoding="utf-8-sig"))
    frames = {f["key"]: f for f in man["frames"]}
    page = Image.open(ROOT / "datafiles" / "art" / "skill_tree_atlas_0.png").convert("RGBA")
    return frames, page


def crop(frames, page, key):
    f = frames[key]
    return page.crop((f["x"], f["y"], f["x"] + f["w"], f["y"] + f["h"]))


def main() -> int:
    frames, page = load()
    out = ROOT / "tools" / "out"
    out.mkdir(parents=True, exist_ok=True)
    S = 4
    # ---- states
    w = 12 + len(STATES) * (32 * S + 16)
    sheet = Image.new("RGBA", (w, 32 * S + 150), BG)
    d = ImageDraw.Draw(sheet)
    for i, st in enumerate(STATES):
        x = 12 + i * (32 * S + 16)
        fr = crop(frames, page, f"ui/tree_frame/{st}")
        ic = crop(frames, page, "icons/tree_reanimation/skull")
        ov = crop(frames, page, f"ui/tree_over/{OVER[st]}")
        tile = fr.copy()
        a = ic.copy()
        if st in ("locked", "excluded", "planned"):
            a = Image.eval(a, lambda v: int(v * 0.5))
            a.putalpha(ic.getchannel("A").point(lambda v: int(v * 0.45)))
        tile.alpha_composite(a, (4, 4))
        tile.alpha_composite(ov, (32 - 9, -1 if False else 0))
        sheet.alpha_composite(tile.resize((32 * S, 32 * S), Image.NEAREST), (x, 8))
        sheet.alpha_composite(tile, (x, 32 * S + 20))
        d.text((x, 32 * S + 60), st, fill=(230, 230, 230, 255))
        # pips under a rank-2-of-3 node
        for p in range(3):
            pp = crop(frames, page, "ui/tree_pip/full" if p < 2 else "ui/tree_pip/empty")
            sheet.alpha_composite(pp.resize((5 * S, 5 * S), Image.NEAREST), (x + 8 + p * 5 * S, 32 * S + 78))
    ex = 12
    for b in ["reanimation", "death_magic", "blood_life", "curses_hexes", "spirit_shadow", "survival_craft", "dominion"]:
        em = crop(frames, page, f"ui/tree_emblem/{b}")
        sheet.alpha_composite(em.resize((16 * 2, 16 * 2), Image.NEAREST), (ex, 32 * S + 112))
        ex += 16 * 2 + 12
    sheet.convert("RGB").save(out / "skill_tree_states_4x.png")
    # ---- icons
    data = json.loads((ROOT / "datafiles" / "data" / "skill_tree.json").read_text(encoding="utf-8-sig"))
    used = []
    for n in data["nodes"]:
        if n["icon"] not in used and n["icon"] in frames:          # the two spell nodes use the spell_icons atlas
            used.append(n["icon"])
    cols = 9
    rows1 = (len(used) + cols - 1) // cols
    branches = ["reanimation", "death_magic", "blood_life", "curses_hexes", "spirit_shadow", "survival_craft", "dominion"]
    glyphs = sorted({k.split("/")[-1] for k in frames if k.startswith("icons/tree_reanimation/")})
    gcols = 13
    sheet2 = Image.new("RGBA", (12 + cols * (24 * S + 12), 12 + rows1 * (24 * S + 24) + 30 + len(branches) * (24 * 2 + 8) * 2 + 20), BG)
    d2 = ImageDraw.Draw(sheet2)
    for i, key in enumerate(used):
        x = 12 + (i % cols) * (24 * S + 12)
        y = 8 + (i // cols) * (24 * S + 24)
        sheet2.alpha_composite(crop(frames, page, key).resize((24 * S, 24 * S), Image.NEAREST), (x, y))
        d2.text((x, y + 24 * S + 4), key.split("/")[-1][:14], fill=(230, 230, 230, 255))
    y0 = 8 + rows1 * (24 * S + 24) + 12
    d2.text((12, y0), "all glyphs x 7 tints (2x)", fill=(200, 200, 200, 255))
    y0 += 16
    for bi, b in enumerate(branches):
        for gi, g in enumerate(glyphs):
            x = 12 + (gi % gcols) * (24 * 2 + 4)
            y = y0 + (bi * 2 + gi // gcols) * (24 * 2 + 8)
            if x + 48 > sheet2.width:
                continue
            sheet2.alpha_composite(crop(frames, page, f"icons/tree_{b}/{g}").resize((48, 48), Image.NEAREST), (x, y))
    sheet2.convert("RGB").save(out / "skill_tree_icons_4x.png")
    print("skill_tree_preview: tools/out/skill_tree_states_4x.png, tools/out/skill_tree_icons_4x.png")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
