r"""gen_portrait.py: the character creation portrait, plus a sheet of composed examples.
Usage: python tools\art\gen_portrait.py [--determinism|--check]  ->  tools/out/portrait_{faces,hair}_<sex>.png, portrait_makeup.png"""
from __future__ import annotations

import json
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import gen_common  # noqa: E402

ROOT = HERE.parents[1]


def compose_sheet() -> Path:
    """Contact sheets tinted the way the game does it: every face, every hair style, every make-up (x3)."""
    import numpy as np
    from PIL import Image
    art = ROOT / "datafiles" / "art"
    man = json.loads((art / "portrait_manifest.json").read_text(encoding="utf-8-sig"))
    pages = [Image.open(ROOT / "datafiles" / p["file"]).convert("RGBA") for p in man["pages"]]
    frames = {f["key"]: pages[f["page"]].crop((f["x"], f["y"], f["x"] + f["w"], f["y"] + f["h"])) for f in man["frames"]}
    look = json.loads((ROOT / "datafiles" / "data" / "appearance.json").read_text(encoding="utf-8-sig"))

    def hexes(name: str) -> dict[str, str]:
        return {r["id"]: r["hex"] for r in look[name]}

    dyes, skins, hairs, eyes = hexes("dyes"), hexes("skins"), hexes("hair_colours"), hexes("eye_colours")

    def tinted(key: str, colour: str | None):
        im = frames[f"ui/portrait/{key}"]
        if colour is None:
            return im
        a = np.asarray(im).astype(np.uint32)
        rgb = np.array([int(colour[i:i + 2], 16) for i in (1, 3, 5)], dtype=np.uint32)
        out = a.copy()
        out[:, :, :3] = a[:, :, :3] * rgb // 255
        return Image.fromarray(out.astype(np.uint8))

    faces = {r["id"]: r for r in look["faces"]}
    makeups = {r["id"]: r for r in look["makeups"]}

    def portrait(sex: str, face: str, hair: str, n: int, makeup: str = "none", beauty: str = "none", beard: str = "none"):
        f = faces[face]
        skin = list(skins.values())[n % len(skins)]
        hc = list(hairs.values())[n % len(hairs)]
        outfit = [o["id"] for o in look["outfits"] if o["sex"] == sex][n % 3]
        build = ("slim", "average", "broad")[n % 3]
        m = makeups[makeup]
        parts = [(f"back_{hair}", hc), (f"body_{outfit}_{build}", dyes[list(dyes)[n % len(dyes)]]),
                 (f"trim_{outfit}_{build}", dyes[list(dyes)[(n + 3) % len(dyes)]]),
                 (f"neck_{sex}_{build}", skin), (f"head_{face}", skin)]
        if m["blush"]:
            parts.append(("blush", None))
        if m["shadow"]:
            parts.append((f"shadow_{m['shadow']}", None))
        parts.append((f"eyes_{f['eyes']}_{sex}", None))
        if m["liner"]:
            parts.append(("liner", None))
        parts += [(f"iris_{f['eyes']}", list(eyes.values())[n % len(eyes)]), (f"mouth_{sex}_calm", None)]
        if m["lips"]:
            parts.append((f"lips_{m['lips']}_calm", None))
        if beauty != "none":
            parts.append((f"beauty_{beauty}", None))
        if beard != "none":
            parts.append((f"beard_{beard}", hc))
        parts += [(f"brows_{f['brows']}_{sex}", hc), (f"hair_{hair}", hc)]
        cell = Image.new("RGBA", (72, 80), (38, 44, 62, 255))
        for key, colour in parts:
            cell.alpha_composite(tinted(key, colour), (4, 4))
        return cell

    def save(cells, cols: int, name: str):
        rows = (len(cells) + cols - 1) // cols
        im = Image.new("RGBA", (cols * 72, rows * 80), (38, 44, 62, 255))
        for i, c in enumerate(cells):
            im.alpha_composite(c, ((i % cols) * 72, (i // cols) * 80))
        path = ROOT / "tools" / "out" / name
        im.resize((im.width * 3, im.height * 3), Image.NEAREST).save(path)
        return path

    beards = ("none", "stubble", "short", "full")
    for sex in ("male", "female"):
        styles = [h["id"] for h in look["hair_styles"] if h["sex"] == sex]
        mine = [f for f in faces if faces[f]["sex"] == sex]
        save([portrait(sex, face, styles[0 if sex == "male" else 1], 0) for face in mine], 6, f"portrait_faces_{sex}.png")
        save([portrait(sex, mine[0], h, i, beard=beards[i % 4] if sex == "male" else "none") for i, h in enumerate(styles)], 7,
             f"portrait_hair_{sex}.png")
    names = list(makeups)
    spots = ("none", "cheek", "lip", "eye", "chin", "pair", "gem")
    sheet = save([portrait("female", "f_oval", "bun", 0, makeup=m, beauty=spots[i % 7]) for i, m in enumerate(names)], 7,
                 "portrait_makeup.png")
    return sheet

if __name__ == "__main__":
    code = gen_common.main("portrait", "portrait", sys.argv[1:])
    if code == 0 and "--check" not in sys.argv:
        print("composed examples:", compose_sheet().name)
    sys.exit(code)
