"""Art set `item_icons` (Step 30): 24x24 item icons `icons/item/<template>_<material>`, the six 28x28 rarity frames
`ui/rarity/<id>` and the 2-frame shimmer `ui/rarity/<id>_shine` (legendary, relic). Library: tools/art/items/.
Deterministic (no randomness). Previews: tools/out/item_icons_sheet.png and item_rarity_frames.png."""
from __future__ import annotations

from atlas import Anim, Frame
from canvas import Canvas, outline
from items.catalog import entries
from items.frames import RARITIES, SHINE, SIZE, frame, shine
from palette import Palette

SET = {"name": "item_icons", "group": "item_icons", "preload": True, "version": 1, "tint_slots": []}

ENTRIES = {name: (group, paint) for group, name, paint in entries()}
DEFINITIONS = ([{"id": f"icons/item/{n}", "name": n, "kind": "icon"} for n in sorted(ENTRIES)]
               + [{"id": f"ui/rarity/{r}", "name": r, "kind": "frame"} for r in sorted(RARITIES)])
SHINE_FPS = 3


def generate(d: dict, rng, pal: Palette) -> tuple[list[Frame], list[Anim]]:
    name = d["name"]
    if d["kind"] == "icon":
        cv = Canvas.new(24, 24)
        ENTRIES[name][1](cv, pal)
        outline(cv, pal, pal.idx("outline"))
        return [Frame(d["id"], cv, 0, 0)], []
    cv = Canvas.new(SIZE, SIZE)
    frame(cv, pal, name)
    frames, anims = [Frame(d["id"], cv, 0, 0)], []
    if name in SHINE:
        keys = []
        for i in range(2):
            s = Canvas.new(SIZE, SIZE)
            shine(s, pal, name, i)
            keys.append(f"ui/rarity/{name}_shine_{i}")
            frames.append(Frame(keys[-1], s, 0, 0))
        anims.append(Anim(f"ui/rarity/{name}_shine", keys, SHINE_FPS, True))
    return frames, anims


def check_items_doc(doc: dict) -> list[str]:
    errs = []
    frames = {f["key"]: f for f in doc.get("frames", [])}
    for d in DEFINITIONS:
        size = 24 if d["kind"] == "icon" else SIZE
        f = frames.get(d["id"])
        if f is None or (f["w"], f["h"]) != (size, size):
            errs.append(f"{d['id']}: missing or not {size}x{size}")
    for r in SHINE:
        if not any(a["key"] == f"ui/rarity/{r}_shine" for a in doc.get("animations", [])):
            errs.append(f"ui/rarity/{r}_shine: animation missing")
    n = sum(1 for k in frames if k.startswith("icons/item/"))
    if not 324 <= n <= 396:
        errs.append(f"{n} item icons (target 360 +-10 %, Step 33 added three materials)")
    return errs


def previews(built: list, pal: Palette, out) -> None:
    """4x labelled sheet grouped by kind, and the rarity strip."""
    from PIL import Image, ImageDraw
    frames = {f.key: f.canvas for b in built for f in b.frames}
    out.mkdir(parents=True, exist_ok=True)
    bg, cols, cw, ch = (54, 49, 63), 12, 108, 116
    groups: dict[str, list[str]] = {}
    for group, name, _ in entries():
        groups.setdefault(group, []).append(name)
    height = sum(24 + ((len(v) + cols - 1) // cols) * ch for v in groups.values())
    sheet = Image.new("RGB", (cols * cw, height), bg)
    dr = ImageDraw.Draw(sheet)
    y = 0
    for group, names in groups.items():
        dr.text((6, y + 6), f"{group.upper()} ({len(names)})", fill=(251, 238, 160))
        y += 24
        for i, name in enumerate(names):
            x0, y0 = (i % cols) * cw, y + (i // cols) * ch
            im = Image.fromarray(frames[f"icons/item/{name}"].to_rgba(pal)).resize((96, 96), Image.Resampling.NEAREST)
            sheet.paste(im, (x0 + 6, y0), im)
            dr.text((x0 + 4, y0 + 99), name[:17], fill=(230, 223, 203))
        y += ((len(names) + cols - 1) // cols) * ch
    sheet.save(out / "item_icons_sheet.png")
    strip = Image.new("RGB", (len(RARITIES) * 128, 270), (30, 26, 37))
    dr = ImageDraw.Draw(strip)
    for i, name in enumerate(RARITIES):
        for row, icon in enumerate((None, "icons/item/sword_steel")):
            base = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
            if icon:
                ic = Image.fromarray(frames[icon].to_rgba(pal))
                base.paste(ic, (2, 2), ic)
            base.alpha_composite(Image.fromarray(frames[f"ui/rarity/{name}"].to_rgba(pal)))
            if icon and name in SHINE:
                base.alpha_composite(Image.fromarray(frames[f"ui/rarity/{name}_shine_0"].to_rgba(pal)))
            big = base.resize((112, 112), Image.Resampling.NEAREST)
            strip.paste(big, (i * 128 + 8, 8 + row * 124), big)
        dr.text((i * 128 + 8, 252), name, fill=(230, 223, 203))
    strip.save(out / "item_rarity_frames.png")
