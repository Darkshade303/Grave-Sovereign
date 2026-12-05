"""previews.py — Step 20 creature previews: one sheet and GIFs per species, overview, variants, silhouettes."""
from __future__ import annotations

from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw

BG = (74, 92, 62)
VARIANTS = ("", "elite_", "mutant_", "undead_")


def _collect(built):
    frames, anims, info = {}, {}, {}
    for b in built:
        for f in b.manifest["frames"]:
            frames[f["key"]] = b.pages[f["page"]][f["y"]:f["y"] + f["h"], f["x"]:f["x"] + f["w"]]
        for a in b.manifest["animations"]:
            anims[a["key"]] = a
        info.update(b.manifest["creatures"])
    return frames, anims, info


def _tile(arr, w=40, h=32, scale=4, silhouette=False):
    base = Image.new("RGBA", (w, h), (235, 235, 235, 255) if silhouette else BG + (255,))
    a = arr
    if silhouette:
        a = arr.copy()
        a[a[:, :, 3] == 255, :3] = 0
    im = Image.fromarray(a)
    base.alpha_composite(im, ((w - im.width) // 2, h - im.height))
    return base.resize((w * scale, h * scale), Image.NEAREST)


def _grid(rows, path: Path, scale=4):
    """rows: [(label, [array|None])]."""
    cols = max(len(r[1]) for r in rows)
    cw, ch, lw = 40 * scale + 4, 32 * scale + 4, 150
    im = Image.new("RGB", (lw + cols * cw, len(rows) * ch), (30, 28, 34))
    d = ImageDraw.Draw(im)
    for y, (label, cells) in enumerate(rows):
        d.text((4, y * ch + ch // 2 - 6), label, fill=(230, 223, 203))
        for x, a in enumerate(cells):
            if a is not None:
                im.paste(_tile(a, scale=scale).convert("RGB"), (lw + x * cw, y * ch))
    im.save(path)


def write(built, out: Path) -> None:
    out.mkdir(parents=True, exist_ok=True)
    frames, anims, info = _collect(built)
    ids = sorted(info)
    for cid in ids:
        rows = []
        for clip in info[cid]["clips"]:
            for d in info[cid]["directions"]:
                a = anims[f"creature/{cid}/{clip}_{d}"]
                rows.append((f"{clip}_{d}", [frames[k] for k in a["frames"]]))
            seq = [_tile(frames[k]).convert("P", palette=Image.ADAPTIVE) for d in ("down", "up", "right")
                   for k in anims[f"creature/{cid}/{clip}_{d}"]["frames"]]
            fps = anims[f"creature/{cid}/{clip}_down"]["fps"]
            seq[0].save(out / f"{cid}_{clip}.gif", save_all=True, append_images=seq[1:], duration=int(1000 / fps), loop=0)
        _grid(rows, out / f"{cid}_sheet.png")
    normal = [c for c in ids if not c.startswith(("elite_", "mutant_", "undead_"))]
    _grid([(c, [frames[f"creature/{c}/idle_{d}_0"] for d in ("down", "right", "up")]
            + [frames[f"creature/{c}/move_right_1"], frames[f"creature/{c}/attack_right_2"]]) for c in normal],
          out / "bestiary_overview.png")
    rows = []
    for c in normal:
        cells = [frames.get(f"creature/{v}{c}/idle_right_0") for v in VARIANTS]
        cells += [frames.get(f"creature/{v}{c}/idle_down_0") for v in VARIANTS]
        cells += [frames[f"creature/{c}/corpse_{s}"] for s in ("fresh", "rotting", "bones")]
        rows.append((c, cells))
    _grid(rows, out / "variants.png", scale=3)
    strip = Image.new("RGB", (len(normal) * 124, 100), (235, 235, 235))
    for i, c in enumerate(normal):
        strip.paste(_tile(frames[f"creature/{c}/idle_right_0"], scale=3, silhouette=True).convert("RGB"), (i * 124, 0))
    strip.save(out / "silhouettes.png")
