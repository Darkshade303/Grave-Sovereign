"""Step 54 preview: a house going through smoke, flames, collapse and burnt shell, with the flame and smoke frames of the
built `vfx_spells` set. Writes tools/out/fire_house_burn.gif. Preview only: nothing under datafiles/ is written."""
from __future__ import annotations

import json
from pathlib import Path

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parents[2]
ART = ROOT / "datafiles" / "art"


def frames_of() -> dict[str, list[Image.Image]]:
    doc = json.loads((ART / "vfx_spells_manifest.json").read_text(encoding="utf-8-sig"))
    pages = [Image.open(ROOT / "datafiles" / p["file"]).convert("RGBA") for p in doc["pages"]]
    by = {f["key"]: f for f in doc["frames"]}
    out = {}
    for a in doc["animations"]:
        if a["key"].startswith("fx/"):
            out[a["key"]] = [pages[by[k].get("page", 0)].crop((by[k]["x"], by[k]["y"], by[k]["x"] + by[k]["w"],
                             by[k]["y"] + by[k]["h"])) for k in a["frames"]]
    return out


def house(stage: int) -> Image.Image:
    im = Image.new("RGBA", (112, 112), (52, 68, 46, 255))
    d = ImageDraw.Draw(im)
    wall = (107, 74, 45, 255) if stage < 3 else (30, 26, 37, 255)
    roof = (147, 104, 61, 255) if stage < 2 else (69, 48, 31, 255)
    d.rectangle((24, 54, 88, 92), fill=wall, outline=(13, 10, 17, 255))
    if stage < 3:
        d.polygon(((18, 56), (56, 28), (94, 56)), fill=roof, outline=(13, 10, 17, 255))
        d.rectangle((50, 72, 62, 92), fill=(38, 26, 21, 255))
    else:
        for x in (28, 44, 66, 82):
            d.line((x, 54, x + 3, 40), fill=(30, 26, 37, 255), width=3)
    return im


def main() -> int:
    fx = frames_of()
    plan = [(0, 0, 0), (1, 0, 2), (2, 4, 3), (2, 6, 3), (3, 2, 3), (3, 0, 0)]     # stage, flames, smoke
    out = []
    spots = [(40, 70), (72, 66), (56, 50), (30, 88), (80, 90), (58, 86)]
    t = 0
    for stage, flames, smoke in plan:
        for _ in range(8):
            im = house(stage)
            for i in range(flames):
                f = fx["fx/flame_m/loop" if i % 2 else "fx/flame_l/loop"][(t + i) % 4]
                im.alpha_composite(f, (spots[i][0] - f.width // 2, spots[i][1] - f.height + 1))
            for i in range(smoke):
                f = fx["fx/smoke/loop"][(t // 2 + i) % 4]
                im.alpha_composite(f, (28 + i * 22, 18))
            out.append(im.resize((448, 448), Image.Resampling.NEAREST).convert("RGB"))
            t += 1
    path = ROOT / "tools" / "out" / "fire_house_burn.gif"
    path.parent.mkdir(exist_ok=True)
    out[0].save(path, save_all=True, append_images=out[1:], duration=120, loop=0)
    out[20].save(path.with_suffix(".png"))
    print(f"fire_preview: {len(out)} frames -> {path.name}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
