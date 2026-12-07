"""previews.py — hero preview images (Step 14), written to tools/out/previews/hero/ (git-ignored, for eyes only).

    layer_<id>.png          4x labelled contact sheet per layer (rows clip x direction, columns frames; raw grey)
    composite_default.png   the same for the default look (appearance.json default)
    gif/<clip>_<dir>.gif    animated GIF per clip per direction (default look, 4x)
    grid_idle_down.png      idle_down frame 0: 4 skins x 4 hair styles (rows) x 6 hair colours (columns)
    mirror_check.png        per clip: right frames next to the mirrored left frames
    silhouettes.png         1-colour silhouettes of every clip (hood up + staff), one row per direction
"""
from __future__ import annotations

import json
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw

from palette import ROOT, Palette
from preview import _font, anim_gif
from rig.look import compose, rig_file_doc
from rig.model import Clip, Rig
from rig.render import LayerSet, Renderer

SCALE = 4
BG = (46, 40, 54, 255)
TEXT = (230, 223, 203, 255)
TOOL_LAYERS = ["main_hand_fishing_rod", "main_hand_pick", "outfit_shackles"]
APPEARANCE = ROOT / "datafiles" / "data" / "appearance.json"


def hex_rgb(h: str) -> tuple[int, int, int]:
    h = h.lstrip("#")
    return int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16)


def load_appearance() -> dict:
    return json.loads(APPEARANCE.read_text(encoding="utf-8-sig"))


def default_look(app: dict) -> tuple[list[str], dict[str, tuple[int, int, int]]]:
    d = app["default"]
    by = lambda lst, i: next(x for x in app[lst] if x["id"] == i)
    robe = by("robe_presets", d["robe"])
    layers = list(d["layers"]) + [by("hair_styles", d["hair_style_male"])["layer"]]
    tints = {"skin": hex_rgb(by("skins", d["skin"])["hex"]), "hair": hex_rgb(by("hair_colours", d["hair_colour"])["hex"]),
             "dye_a": hex_rgb(by("dyes", robe["dye_a"])["hex"]), "dye_b": hex_rgb(by("dyes", robe["dye_b"])["hex"])}
    return layers, tints


def _big(a: np.ndarray, s: int = SCALE) -> Image.Image:
    return Image.fromarray(a).resize((a.shape[1] * s, a.shape[0] * s), Image.Resampling.NEAREST)


def _grid_sheet(rows: list[tuple[str, list[np.ndarray]]], title: str, path: Path, s: int = SCALE) -> None:
    font = _font()
    lab_w, pad = 170, 4
    fw, fh = rows[0][1][0].shape[1] * s, rows[0][1][0].shape[0] * s
    ncol = max(len(r[1]) for r in rows)
    W = lab_w + ncol * (fw + pad) + pad
    H = 22 + len(rows) * (fh + pad) + pad
    img = Image.new("RGBA", (W, H), BG)
    d = ImageDraw.Draw(img)
    d.text((6, 4), title, fill=TEXT, font=font)
    for i, (label, frames) in enumerate(rows):
        y = 22 + i * (fh + pad)
        d.text((6, y + fh // 2 - 6), label, fill=TEXT, font=font)
        for j, a in enumerate(frames):
            x = lab_w + j * (fw + pad)
            d.rectangle([x - 1, y - 1, x + fw, y + fh], outline=(70, 64, 80, 255))
            img.alpha_composite(_big(a, s).convert("RGBA"), (x, y))
    path.parent.mkdir(parents=True, exist_ok=True)
    img.convert("RGB").save(path, format="PNG")


def hero_previews(rig: Rig, clips: dict[str, Clip], layers: LayerSet, R: Renderer, pal: Palette, out: Path) -> None:
    out.mkdir(parents=True, exist_ok=True)
    doc = rig_file_doc(rig, clips, layers, R, "body")
    app = load_appearance()
    look, tints = default_look(app)
    # tools appear only in the clips that list them (rod: fishing, pick: gather_swing, shackles: prologue)
    look = look + [t for t in TOOL_LAYERS if t not in look]
    dirs = rig.all_directions
    # per-layer sheets (raw grey / fixed colours, left = mirrored right)
    for l in sorted(layers.layers, key=lambda l: l.id):
        rows = []
        for cname in l.clips:
            for d in dirs:
                fr = []
                for f in range(clips[cname].frames):
                    if d in rig.directions or l.native_left:
                        fr.append(R.render(l.id, cname, d, f).canvas.to_rgba(pal))
                    else:
                        fr.append(R.render(l.id, cname, rig.mirror[d], f).canvas.to_rgba(pal)[:, ::-1])
                rows.append((f"{cname} {d}", fr))
        _grid_sheet(rows, f"layer {l.id} (slot {l.slot}, tint {l.tint}) - 4x, rows clip x direction", out / f"layer_{l.id}.png")
    # default composite sheet + GIFs
    rows = []
    for cname in sorted(clips):
        for d in dirs:
            fr = [compose(R, doc, look, tints, cname, d, f, pal) for f in range(clips[cname].frames)]
            rows.append((f"{cname} {d}", fr))
            c = clips[cname]
            anim_gif(fr, c.fps, out / "gif" / f"{cname}_{d}.gif", [(rig.ox, rig.oy)] * len(fr))
    _grid_sheet(rows, "default look (appearance.json default) + rod, pick, shackles - 4x", out / "composite_default.png")
    # appearance grid: idle_down frame 0
    rows = []
    for sk in app["skins"][:1]:                      # one skin: every style is a row
        for st in app["hair_styles"]:
            lk = [x for x in look if not x.startswith("hair_")] + [st["layer"]]
            fr = []
            for hc in app["hair_colours"]:
                t = dict(tints, skin=hex_rgb(sk["hex"]), hair=hex_rgb(hc["hex"]))
                fr.append(compose(R, doc, lk, t, "idle", "down", 0, pal))
            rows.append((f"{sk['id']} / {st['id']}", fr))
    _grid_sheet(rows, "idle_down: skins x hair styles (rows) x hair colours " +
                ", ".join(h["id"] for h in app["hair_colours"]) + " (columns)", out / "grid_idle_down.png")
    # right next to mirrored left
    rows = []
    for cname in sorted(clips):
        n = clips[cname].frames
        fr = [compose(R, doc, look, tints, cname, "right", f, pal) for f in range(n)]
        fr += [compose(R, doc, look, tints, cname, "left", f, pal) for f in range(n)]
        rows.append((f"{cname}: right | left", fr))
    _grid_sheet(rows, "right (first half) next to mirrored left (second half)", out / "mirror_check.png")
    # silhouettes (hood up + staff)
    hood = look + ["headgear_hood_up"]
    rows = []
    for d in dirs:
        fr = []
        for cname in sorted(clips):
            for f in range(clips[cname].frames):
                a = compose(R, doc, hood, tints, cname, d, f, pal)
                sil = np.zeros_like(a)
                m = a[:, :, 3] == 255
                sil[m] = (13, 10, 17, 255)
                sil[~m] = (190, 184, 170, 255)
                fr.append(sil)
        rows.append((d, fr))
    _grid_sheet(rows, "silhouettes, hood up + staff: every clip in name order (" + ", ".join(sorted(clips)) + ")",
                out / "silhouettes.png", s=2)
