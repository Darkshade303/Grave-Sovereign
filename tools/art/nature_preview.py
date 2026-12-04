"""nature_preview.py — Step 07 nature previews into tools/out/ (git-ignored, not part of the determinism contract).

nature_props.png    every prop on a grass tile patch: base, composite (base + above), depleted, burnt; footprint
                    outlined, origin marked; 4x
nature_seasons.png  seasonal props (trees, bushes, flowers, grass, reeds) in the four season atlases over their
                    season's grass, 4x
nature_ripples.gif  fishing ripples over shallow water, 4x
"""
from __future__ import annotations

from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw

import terrain_defs as TD
import tile_render
from preview import _font

S = 4
BG = (24, 20, 30, 255)
FG = (230, 223, 203, 255)
DIM = (150, 140, 160, 255)
FOOT = (255, 210, 80, 255)
ORIGIN = (255, 60, 200, 255)


def _ground(ftiles: dict, tid: str, w_t: int, h_t: int) -> np.ndarray:
    a = np.zeros((h_t * 16, w_t * 16, 4), dtype=np.uint8)
    for ty in range(h_t):
        for tx in range(w_t):
            a[ty * 16:(ty + 1) * 16, tx * 16:(tx + 1) * 16] = ftiles[f"tile/{tid}/base_{(tx * 3 + ty * 5) % 4}"][0]
    return a


def _place(dst: np.ndarray, fr: dict, key: str, bx: int, by: int, dy: int = 0) -> None:
    arr, (ox, oy) = fr[key]
    tile_render._over(dst, arr, bx - ox, by - oy + dy)


def _cell_tiles(info: dict, size: tuple[int, int]) -> tuple[int, int]:
    fw, fh = info["footprint"]
    return max(fw, -(-size[0] // 16)) + 2, max(fh, -(-size[1] // 16)) + 1


def _cell(fr: dict, ftiles: dict, info: dict, pid: str, state: str, ground: str, wt: int, ht: int) -> np.ndarray:
    """One preview cell: ground patch with the prop's base point at the bottom-centre of its footprint."""
    g = _ground(ftiles, ground, wt, ht)
    bx, by = (wt * 16) // 2, ht * 16 - 8
    if info["frames"] > 1:
        _place(g, fr, f"prop/{pid}/base_0", bx, by)
        return g
    _place(g, fr, f"prop/{pid}/{'base' if state == 'comp' else state}", bx, by)
    if state == "comp" and info["above"]:
        _place(g, fr, f"prop/{pid}/above", bx, by, info["above_offset"][1])
    return g


def _prop_size(fr: dict, pid: str, info: dict) -> tuple[int, int]:
    arr, (ox, oy) = fr[f"prop/{pid}/base" if info["frames"] == 1 else f"prop/{pid}/base_0"]
    w, h = arr.shape[1], oy
    if info["above"]:
        aa, (aox, aoy) = fr[f"prop/{pid}/above"]
        w = max(w, aa.shape[1])
        h = max(h, aoy - info["above_offset"][1])
    return w + 8, h + 8


def props_sheet(fr: dict, ftiles: dict, props: dict, path: Path, max_w: int = 3000) -> None:
    font = _font()
    ftiles = dict(ftiles)
    for v in range(4):
        ftiles[f"tile/shallow_water/base_{v}"] = ftiles[f"tile/shallow_water/base_{v}_f0"]
    ids = sorted(props, key=lambda p: (props[p]["family"], p))
    states = ["base", "comp", "depleted", "burnt"]
    label_h, gap = 30, 10
    blocks = []
    for pid in ids:
        info = props[pid]
        wt, ht = _cell_tiles(info, _prop_size(fr, pid, info))
        sts = [st for st in states if (st != "comp" or info["above"]) and (st in ("base", "comp") or st in info["states"])]
        blocks.append((pid, wt, ht, sts, len(sts) * (wt * 16 * S + 4) + gap, ht * 16 * S + label_h + gap))
    rows, cur, cw = [], [], 10
    for bl in blocks:
        if cur and cw + bl[4] > max_w:
            rows.append(cur); cur, cw = [], 10
        cur.append(bl); cw += bl[4]
    rows.append(cur)
    W = max(10 + sum(b[4] for b in r) for r in rows)
    H = 24 + sum(max(b[5] for b in r) for r in rows)
    im = Image.new("RGBA", (W, H), BG)
    d = ImageDraw.Draw(im)
    d.text((8, 5), "nature props (4x): base / base+above / depleted / burnt; yellow = footprint, magenta = origin",
           fill=FG, font=font)
    y0 = 24
    for r in rows:
        x0 = 10
        for pid, wt, ht, sts, bw, bh in r:
            info = props[pid]
            flags = " ".join(f for f, on in (("solid", info["solid"]), ("sway", info["sway"])) if on)
            d.text((x0, y0), f"{pid} [{info['family']}] {info['footprint'][0]}x{info['footprint'][1]} {flags}",
                   fill=FG, font=font)
            d.text((x0, y0 + 13), f"{info['harvestable'] or '-'} fl{info['flammable']:g} {info['season']}", fill=DIM,
                   font=font)
            ground = ("shallow_water" if info["family"] == "ripple" else
                      "rock" if info["family"] == "ore" else "grass_lush")
            for j, st in enumerate(sts):
                a = _cell(fr, ftiles, info, pid, st, ground, wt, ht)
                img = Image.fromarray(a).resize((a.shape[1] * S, a.shape[0] * S), Image.Resampling.NEAREST)
                cx, cy = x0 + j * (wt * 16 * S + 4), y0 + label_h
                im.alpha_composite(img, (cx, cy))
                fw, fh = info["footprint"]
                bx, by = cx + (wt * 16 // 2) * S, cy + (ht * 16 - 8) * S
                d.rectangle([bx - fw * 8 * S, by - fh * 16 * S, bx + fw * 8 * S - 1, by - 1], outline=FOOT)
                d.rectangle([bx - 2, by - 2, bx + 1, by + 1], fill=ORIGIN)
                d.text((cx + 3, cy + 2), st, fill=FG, font=font)
            x0 += bw
        y0 += max(b[5] for b in r)
    im.convert("RGB").save(path)


SEASON_PROPS = ["oak_1", "birch_1", "pine_1", "swamp_willow_1", "bush_2", "berry_bush", "flowers_red", "tall_grass_1",
                "reeds_1", "herb_patch_1"]


def seasons_strip(by: dict, props: dict, path: Path) -> None:
    font = _font()
    ids = [p for p in SEASON_PROPS if p in props]
    cw = 4 * 16 * S
    ch = 5 * 16 * S
    left, top, gap = 120, 24, 6
    W = left + 4 * (cw + gap)
    H = top + 16 + len(ids) * (ch + gap)
    im = Image.new("RGBA", (W, H), BG)
    d = ImageDraw.Draw(im)
    d.text((8, 5), "seasonal props (remap only) over their season's grass_lush (4x)", fill=FG, font=font)
    for c, s in enumerate(TD.SEASONS):
        d.text((left + c * (cw + gap) + 4, top), s, fill=FG, font=font)
    for r, pid in enumerate(ids):
        y = top + 16 + r * (ch + gap)
        d.text((6, y + ch // 2), pid, fill=FG, font=font)
        for c, s in enumerate(TD.SEASONS):
            nat, ter = by[s]
            g = _ground(ter, "grass_lush", 4, 5)
            bx, by_ = 32, 64
            _place(g, nat, f"prop/{pid}/base", bx, by_)
            if props[pid]["above"]:
                _place(g, nat, f"prop/{pid}/above", bx, by_, props[pid]["above_offset"][1])
            img = Image.fromarray(g).resize((g.shape[1] * S, g.shape[0] * S), Image.Resampling.NEAREST)
            im.alpha_composite(img, (left + c * (cw + gap), y))
    im.convert("RGB").save(path)


def ripples_gif(fr: dict, ftiles: dict, props: dict, out: Path) -> None:
    ids = [p for p in props if props[p]["frames"] > 1]
    fps = max(props[p]["fps"] for p in ids)
    frames = []
    for k in range(4):
        a = np.zeros((32, 16 * (len(ids) * 2 + 1), 4), dtype=np.uint8)
        for ty in range(2):
            for tx in range(a.shape[1] // 16):
                a[ty * 16:(ty + 1) * 16, tx * 16:(tx + 1) * 16] = ftiles[f"tile/shallow_water/base_{(tx + ty) % 4}_f{k}"][0]
        for i, pid in enumerate(ids):
            _place(a, fr, f"prop/{pid}/base_{k}", 16 + i * 32 + 8, 28)
        frames.append(Image.fromarray(a).resize((a.shape[1] * S, a.shape[0] * S), Image.Resampling.NEAREST)
                      .convert("RGB"))
    frames[0].save(out / "nature_ripples.gif", format="GIF", save_all=True, append_images=frames[1:],
                   duration=int(round(1000 / fps)), loop=0)


def _terrain_frames(pal, season: str) -> dict:
    """RGBA terrain frames for previews: built in memory by the terrain module (grass + shallow water only)."""
    import build
    from sets import terrain as T
    seed_fn = lambda aid: build.asset_seed(build.DEFAULT_SEED, aid)
    return T.preview_frames(pal, seed_fn, season, ["shallow_water", "grass_lush", "rock"])


def write_nature_previews(built: list, pal, out: Path) -> None:
    by_s = {b.manifest["tiles"]["season"]: b for b in built}
    canon = by_s.get(TD.CANONICAL_SEASON) or built[0]
    props = canon.manifest["tiles"]["props"]
    out.mkdir(parents=True, exist_ok=True)
    ter = {s: _terrain_frames(pal, s) for s in by_s}
    fr = tile_render.frames_rgba(canon)
    props_sheet(fr, ter[canon.manifest["tiles"]["season"]], props, out / "nature_props.png")
    if len(by_s) == 4:
        seasons_strip({s: (tile_render.frames_rgba(b), ter[s]) for s, b in by_s.items()}, props, out / "nature_seasons.png")
    if any(p["frames"] > 1 for p in props.values()):
        ripples_gif(fr, ter[canon.manifest["tiles"]["season"]], props, out)
