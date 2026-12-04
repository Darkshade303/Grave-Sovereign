"""terrain_preview.py — Step 07 previews into tools/out/ (git-ignored, not part of the determinism contract).

terrain_tiles.png        labelled tile sheet: every terrain, its variants (+ animation frames), 4x
terrain_edges.png        every terrain's 47 overlay tiles on a checker, 2x
terrain_transitions.png  transition matrix: every terrain over every lower one (4x4-tile scene per cell), 4x
terrain_seamless.png     4x4 weighted-random variants per terrain, 4x
terrain_seasons.png      seasonal strip: seasonal terrains + snow cover in four seasons, 4x
terrain_<id>.gif         deep_water / shallow_water / lava animation (with foam coast), 4x
"""
from __future__ import annotations

from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw

import terrain_defs as TD
import tile_render
from preview import _checker, _font

S = 4
BG = (24, 20, 30, 255)
FG = (230, 223, 203, 255)
DIM = (150, 140, 160, 255)


def _img(a: np.ndarray, s: int = S) -> Image.Image:
    return Image.fromarray(a).resize((a.shape[1] * s, a.shape[0] * s), Image.Resampling.NEAREST)


def _sheet(w: int, h: int) -> tuple[Image.Image, ImageDraw.ImageDraw]:
    im = Image.new("RGBA", (w, h), BG)
    return im, ImageDraw.Draw(im)


def _season_built(built: list) -> dict:
    return {b.manifest["tiles"]["season"]: b for b in built}


def tile_sheet(fr: dict, tiles: dict, path: Path, title: str) -> None:
    font = _font()
    rows = TD.TERRAIN_IDS
    cell = 16 * S + 4
    label_w = 120
    max_cols = TD.VARIANTS + TD.ANIM_FRAMES - 1
    W = label_w + max_cols * cell + 8
    H = 24 + len(rows) * (cell + 4) + 8
    im, d = _sheet(W, H)
    d.text((8, 5), title, fill=FG, font=font)
    for r, tid in enumerate(rows):
        info = tiles["terrains"][tid]
        y = 24 + r * (cell + 4)
        d.text((6, y + 8), tid, fill=FG, font=font)
        d.text((6, y + 22), f"p{info['priority']} {info['footstep']}", fill=DIM, font=font)
        d.text((6, y + 36), ("solid " if info["solid"] else "") + f"x{info['move_cost']:g}", fill=DIM, font=font)
        nf = info["frames"]
        for v in range(info["variants"]):
            k = f"tile/{tid}/base_{v}" + ("_f0" if nf > 1 else "")
            im.alpha_composite(_img(fr[k][0]), (label_w + v * cell, y))
        for f in range(1, nf):
            im.alpha_composite(_img(fr[f"tile/{tid}/base_0_f{f}"][0]), (label_w + (info["variants"] + f - 1) * cell, y))
    path.parent.mkdir(parents=True, exist_ok=True)
    im.convert("RGB").save(path)


def edges_sheet(fr: dict, tiles: dict, path: Path) -> None:
    font = _font()
    s = 2
    cell = 16 * s + 2
    label_w = 110
    W = label_w + 47 * cell + 8
    rows = TD.TERRAIN_IDS + ["foam"]
    H = 24 + len(rows) * (cell + 2) + 8
    im, d = _sheet(W, H)
    d.text((8, 5), "blob-47 overlays (2x, on checker), tiles 0..46 left to right", fill=FG, font=font)
    chk = _checker(16 * s, 16 * s, 4).convert("RGBA")
    for r, tid in enumerate(rows):
        y = 24 + r * (cell + 2)
        d.text((6, y + 8), tid, fill=FG, font=font)
        anim = tid == "foam" or tiles["terrains"][tid]["frames"] > 1
        for t in range(47):
            k = f"tile/{tid}/edge_{t}" + ("_f0" if anim else "")
            x = label_w + t * cell
            im.alpha_composite(chk, (x, y))
            im.alpha_composite(_img(fr[k][0], s), (x, y))
    im.convert("RGB").save(path)


SCENE = ["HHH.",
         "HH..",
         "H..H",
         "..H."]


def transitions(fr: dict, tiles: dict, path: Path) -> None:
    font = _font()
    ids = TD.TERRAIN_IDS
    higher = ids[1:]
    lower = ids[:-1]
    n = len(SCENE)
    cell = n * 16 * S
    gap = 6
    left, top = 110, 40
    W = left + len(lower) * (cell + gap)
    H = top + len(higher) * (cell + gap)
    im, d = _sheet(W, H)
    d.text((8, 5), "transition matrix: row = higher terrain drawn over column = lower terrain (4x)", fill=FG, font=font)
    for c, lo in enumerate(lower):
        d.text((left + c * (cell + gap) + 4, 24), lo, fill=FG, font=font)
    for r, hi in enumerate(higher):
        y = top + r * (cell + gap)
        d.text((6, y + cell // 2), hi, fill=FG, font=font)
        for c, lo in enumerate(lower):
            if ids.index(lo) >= ids.index(hi):
                continue
            grid = [[hi if ch == "H" else lo for ch in row] for row in SCENE]
            a = tile_render.render(grid, fr, tiles, salt=r * 31 + c)
            im.alpha_composite(_img(a), (left + c * (cell + gap), y))
    im.convert("RGB").save(path, compress_level=3)


def seamless(fr: dict, tiles: dict, path: Path) -> None:
    font = _font()
    ids = TD.TERRAIN_IDS
    cols = 6
    cell = 4 * 16 * S
    gap, lab = 10, 16
    rows = -(-len(ids) // cols)
    W = cols * (cell + gap) + gap
    H = 24 + rows * (cell + lab + gap)
    im, d = _sheet(W, H)
    d.text((8, 5), "seamless test: 4x4 tiles, weighted random variants (4x)", fill=FG, font=font)
    for i, tid in enumerate(ids):
        x = gap + (i % cols) * (cell + gap)
        y = 24 + (i // cols) * (cell + lab + gap)
        d.text((x, y), tid, fill=FG, font=font)
        a = tile_render.render([[tid] * 4 for _ in range(4)], fr, tiles, salt=7 + i)
        im.alpha_composite(_img(a), (x, y + lab))
    im.convert("RGB").save(path)


SEASON_ROWS = ["grass_lush", "meadow", "grass_dry", "forest_floor", "moor_heather", "farmland", "dirt", "rock",
               "sand", "road_cobble", "graveyard"]
SEASON_SCENE = ["LLLD",
                "LLDD",
                "LDDD"]


def seasons_strip(by_season: dict, path: Path) -> None:
    font = _font()
    n_w, n_h = len(SEASON_SCENE[0]), len(SEASON_SCENE)
    cw, ch = n_w * 16 * S, n_h * 16 * S
    gap, left, top = 8, 110, 24
    W = left + 4 * (cw + gap)
    H = top + 16 + len(SEASON_ROWS) * (ch + gap)
    im, d = _sheet(W, H)
    d.text((8, 5), "seasons (remap only): terrain over dirt / rock base; winter adds snow cover", fill=FG, font=font)
    for c, s in enumerate(TD.SEASONS):
        d.text((left + c * (cw + gap) + 4, top), s, fill=FG, font=font)
    for r, tid in enumerate(SEASON_ROWS):
        y = top + 16 + r * (ch + gap)
        d.text((6, y + ch // 2), tid, fill=FG, font=font)
        other = "dirt" if tid != "dirt" else "road_cobble"
        grid = [[tid if c_ == "L" else other for c_ in row] for row in SEASON_SCENE]
        for c, s in enumerate(TD.SEASONS):
            b = by_season[s]
            a = tile_render.render(grid, tile_render.frames_rgba(b), b.manifest["tiles"], salt=r)
            im.alpha_composite(_img(a), (left + c * (cw + gap), y))
    im.convert("RGB").save(path)


ANIM_SCENES = {
    "deep_water": ["DDDDD", "DDDDD", "DDSSD", "DDSGD", "DDDDD"],
    "shallow_water": ["GGGGG", "GSSSG", "SWWWS", "SWDWS", "SWWWS"],
    "lava": ["RRRRR", "RLLLR", "RLLLR", "RLLRR", "RRRRR"],
}
CODES = {"D": "deep_water", "W": "shallow_water", "S": "sand", "G": "grass_lush", "L": "lava", "R": "rock"}


def gifs(fr: dict, tiles: dict, out: Path) -> None:
    for name, scene in ANIM_SCENES.items():
        if name == "deep_water":
            scene = ["DDDDDD", "DWWWDD", "DWSSWD", "DWSGWD", "DDWWDD", "DDDDDD"]
        grid = [[CODES[c] for c in row] for row in scene]
        fps = tiles["terrains"][name]["fps"]
        frames = [_img(tile_render.render(grid, fr, tiles, phase=k, salt=3)).convert("RGB") for k in range(4)]
        frames[0].save(out / f"terrain_{name}.gif", format="GIF", save_all=True, append_images=frames[1:],
                       duration=int(round(1000 / fps)), loop=0)


def write_terrain_previews(built: list, pal, out: Path) -> None:
    by = _season_built(built)
    canon = by.get(TD.CANONICAL_SEASON) or built[0]
    fr = tile_render.frames_rgba(canon)
    tiles = canon.manifest["tiles"]
    out.mkdir(parents=True, exist_ok=True)
    tile_sheet(fr, tiles, out / "terrain_tiles.png", f"terrain tiles ({canon.name}): variants 0..7 (+ frames 1..3), 4x")
    edges_sheet(fr, tiles, out / "terrain_edges.png")
    transitions(fr, tiles, out / "terrain_transitions.png")
    seamless(fr, tiles, out / "terrain_seamless.png")
    if len(by) == 4:
        seasons_strip(by, out / "terrain_seasons.png")
    gifs(fr, tiles, out)
