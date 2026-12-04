"""structures_preview.py — Step 09 previews (eyes only, git-ignored, not part of the determinism contract):
  art_structures_kit_<culture>.png   every frame of the culture set (contact sheet, 4x)
  art_furniture_contact.png / art_props_outdoor_contact.png
  art_structures_houses.png          each definition assembled on grass at 4x: roof off | roof on | mirrored
  art_structures_ruin_strip.png      each definition: intact (roof off) | ruin | burnt
Assembly follows tools/structure_defs.py stamp_plan (the same rules as the GML runtime)."""
from __future__ import annotations

from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw

import core_ref
import structure_defs as SD
from preview import _font, contact_sheet

S = 4


def _frames(built: list) -> tuple[dict, dict]:
    fr, props = {}, {}
    for b in built:
        for f in b.manifest["frames"]:
            a = b.pages[f["page"]][f["y"]:f["y"] + f["h"], f["x"]:f["x"] + f["w"]]
            fr[f["key"]] = (a, f["ox"], f["oy"])
        props.update((b.manifest.get("tiles") or {}).get("props") or {})
    return fr, props


def _blit(dst: np.ndarray, src: np.ndarray, x: int, y: int, flip: bool = False, alpha: float = 1.0) -> None:
    if flip:
        src = src[:, ::-1]
    h, w = src.shape[:2]
    H, W = dst.shape[:2]
    x0, y0 = max(0, x), max(0, y)
    x1, y1 = min(W, x + w), min(H, y + h)
    if x0 >= x1 or y0 >= y1:
        return
    s = src[y0 - y:y1 - y, x0 - x:x1 - x]
    m = s[:, :, 3] == 255
    d = dst[y0:y1, x0:x1]
    if alpha >= 1.0:
        d[m] = s[m]
    else:
        d[m, :3] = (d[m, :3].astype(np.float64) * (1 - alpha) + s[m, :3] * alpha).astype(np.uint8)


def _grass(w: int, h: int, pal) -> np.ndarray:
    ys, xs = np.mgrid[0:h, 0:w]
    hv = np.vectorize(lambda x, y: core_ref.rng_hash(int(x), int(y), 77) % 7)(xs, ys)
    out = np.zeros((h, w, 4), dtype=np.uint8)
    out[:, :, 3] = 255
    cols = [pal.rgb[pal.idx(n)] for n in ("green_2", "green_3", "green_1")]
    out[:, :, :3] = cols[0]
    out[hv == 0, :3] = cols[1]
    out[hv == 1, :3] = cols[2]
    return out


def assemble(row: dict, fr: dict, props: dict, pal, *, mirror=False, style=None, roof=False, x0=0, y0=0) -> np.ndarray:
    g = SD.grid_of(row, mirror)
    M = 1
    W, H = (g.w + 2 * M) * 16, (g.h + 2 * M + 1) * 16
    img = _grass(W, H, pal)
    ox, oy = M * 16, (M + 1) * 16                       # footprint top-left in the image
    plan = SD.stamp_plan(row, x0, y0, mirror, props, style)
    cul = row.get("culture", "peasant")
    for (x, y), e in sorted(plan.items(), key=lambda kv: (kv[0][1], kv[0][0])):
        if e["floor"]:
            v = core_ref.rng_hash(x0 + x, y0 + y, 31) % 2
            t = fr.get(f"tile/{e['floor']}/base_{v}")
            if t:
                _blit(img, t[0], ox + x * 16, oy + y * 16)
    items = []
    for (x, y), e in plan.items():
        for nm in (e["wall"], e["furniture"]):
            if nm:
                fp = (props.get(nm) or {}).get("footprint", [1, 1])
                items.append(((y, x), nm, x, y, fp))
    for _, nm, x, y, fp in sorted(items, key=lambda t: t[0]):
        f = fr.get(f"prop/{nm}/base")
        if f is None:
            continue
        a, fox, foy = f
        bx, by = ox + x * 16 + fp[0] * 8, oy + (y + 1) * 16
        _blit(img, a, bx - fox, by - foy)
    for (x, y), e in plan.items():
        if e["door"]:
            d = SD.door_at(row, x, y, mirror, g.w) or {}
            dc, _ = SD.split_key(str(d.get("style", "door")), cul)
            k = "locked" if d.get("locked") else "0"
            f = fr.get(f"structure/{dc}_door/{e['door']}_{k}")
            if f:
                _blit(img, f[0], ox + x * 16 - f[1], oy + (y + 1) * 16 - f[2])
    if roof and style is None:
        f = fr.get(f"structure/{row['id']}/roof" + ("_m" if mirror else ""))
        if f:
            a, rox, roy = f
            _blit(img, a, ox - rox, oy + g.h * 16 - roy)
    return img


def _sheet(rows_imgs: list[tuple[str, list[np.ndarray]]], path: Path, title: str) -> None:
    font = _font()
    pad, lab = 10, 14
    blocks = []
    for label, imgs in rows_imgs:
        big = [Image.fromarray(i).resize((i.shape[1] * S, i.shape[0] * S), Image.Resampling.NEAREST) for i in imgs]
        w = sum(b.width for b in big) + pad * (len(big) - 1)
        h = max(b.height for b in big)
        blocks.append((label, big, w, h))
    cols_w = 2400
    x = y = 0
    pos = []
    row_h = 0
    for label, big, w, h in blocks:
        if x and x + w > cols_w:
            x, y = 0, y + row_h + lab + pad
            row_h = 0
        pos.append((x, y))
        x += w + pad * 3
        row_h = max(row_h, h)
    W = max(p[0] + b[2] for p, b in zip(pos, blocks)) + pad * 2
    H = y + row_h + lab + pad * 2 + 24
    sheet = Image.new("RGB", (W, H), (28, 24, 32))
    d = ImageDraw.Draw(sheet)
    d.text((pad, 4), title, fill=(230, 223, 203), font=font)
    for (px, py), (label, big, w, h) in zip(pos, blocks):
        cx = px + pad
        for b in big:
            sheet.paste(b, (cx, py + 24))
            cx += b.width + pad
        d.text((px + pad, py + 24 + h + 2), label, fill=(230, 223, 203), font=font)
    path.parent.mkdir(parents=True, exist_ok=True)
    sheet.save(path, format="PNG")


def write_previews(built: list, pal, out: Path) -> None:
    out = Path(out)
    for b in built:
        items = []
        for f in b.manifest["frames"]:
            a = b.pages[f["page"]][f["y"]:f["y"] + f["h"], f["x"]:f["x"] + f["w"]]
            items.append((f["key"].replace("prop/", "").replace("/base", "").replace("structure/", "s/"), a, False,
                          (f["ox"], f["oy"])))
        name = b.name.replace("structures_", "structures_kit_")
        contact_sheet(items, out / f"art_{name}_contact.png", f"{b.name}: {len(items)} frames (4x, magenta + = origin)")
    fr, props = _frames(built)
    if not SD.STRUCTURES_JSON.exists():
        return
    doc = SD.load()
    styles = SD.styles_by_id(doc)
    rows = [r for r in doc.get("rows", []) if isinstance(r, dict)]
    houses, strip = [], []
    for r in rows:
        imgs = [assemble(r, fr, props, pal), assemble(r, fr, props, pal, roof=True)]
        if r.get("mirror"):
            imgs.append(assemble(r, fr, props, pal, mirror=True, roof=True))
        houses.append((r["id"], imgs))
        st = [assemble(r, fr, props, pal)]
        for sid in (r.get("ruin_id"), r.get("burnt_id")):
            if sid in styles:
                st.append(assemble(r, fr, props, pal, style=styles[sid], x0=100, y0=200))
        strip.append((r["id"], st))
    _sheet(houses, out / "art_structures_houses.png", "structures assembled (4x): roof off | roof on | mirrored")
    _sheet(strip, out / "art_structures_ruin_strip.png", "structures (4x): intact | ruin | burnt")
