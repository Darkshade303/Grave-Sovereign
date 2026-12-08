"""Art module `hero` (Step 14): the necromancer hero as tintable 16x24 layer sheets, rendered by the rig.

Data (never one-off code): tools/art/rig/defs/humanoid.json (skeleton, anchors, slot order), humanoid_clips.json
(clips), hero_layers.json (layers and parts). One set per layer, `hero_<layer>` (group `hero`, preloaded), so a
missing PNG only affects its own layer. Keys `humanoid/<layer>/<clip>_<dir>_<n>`; `left` frames are mirror frames of
`right` unless the layer is native_left. The `body` layer is the timeline: only it carries animations (events,
hit-frames) and anchors. Also writes datafiles/art/rig_humanoid.json (schema art_rig, listed in index.json `rigs`).
Step 33 B: the gear layers (rig/gear.py) are rendered by the same rig into ONE extra set, `gear_layers`, and listed
in the same rig file. Their previews are tools/out/gear_visual_matrix.png and tools/out/previews/gear/.
Step 44 B: the townsfolk wardrobe (rig/wardrobe.py) is a third, lazy set `npc_wardrobe` in the same rig file.
Previews: tools/out/previews/hero/ (rig/previews.py). Entry point for humans: python tools\\art\\gen_hero.py
"""
from __future__ import annotations

import numpy as np

from atlas import Anim, Frame
from canvas import Canvas
from palette import Palette, load_palette
from rig.look import anim_key, frame_key, rig_file_doc
from rig.creator import creator_layers
from rig.gear import gear_layers
from rig.prologue import prologue_layers
from rig.wardrobe import wardrobe_layers
from rig.model import load_clips, load_rig
from rig.render import LayerSet, Renderer, load_layers

SAME_LAYOUT = False                    # independent sets (one per layer)
RIG_ID = "humanoid"
LAYER_FILE = "hero"
TIMELINE = "body"
RIG_FILE = f"art/rig_{RIG_ID}.json"
GEAR_SET = "gear_layers"
GEAR_META = {"name": GEAR_SET, "group": "hero", "preload": True, "version": 1,
             "tint_slots": ["hair", "dye_a", "dye_b", "dye_c"]}
NPC_SET = "npc_wardrobe"               # Step 44: townspeople, resident only while NPC actors exist
NPC_META = {"name": NPC_SET, "group": NPC_SET, "preload": False, "version": 1,
            "tint_slots": ["hair", "dye_a", "dye_b"]}
PAD = 8                                # gear renders on a bigger frame, then crops: clipped pixels are counted

_cache: dict = {}


def _load(pal: Palette):
    if "r" not in _cache:
        rig = load_rig(RIG_ID)
        clips = load_clips(rig)
        layers = load_layers(LAYER_FILE, rig, clips, pal)
        gear = load_layers("gear", rig, clips, pal, doc={"schema": "art_layer_defs", "rig": rig.id,
                           "set_prefix": "gear", "group": "hero",
                           "layers": [dict(d, set=GEAR_SET) for d in gear_layers() + creator_layers() + prologue_layers()]})
        npc = load_layers("npc", rig, clips, pal, doc={"schema": "art_layer_defs", "rig": rig.id, "set_prefix": "npc",
                          "group": NPC_SET, "layers": [dict(d, set=NPC_SET) for d in wardrobe_layers()]})
        both = LayerSet(rig.id, layers.set_prefix, layers.group, layers.preload, layers.version,
                        layers.layers + gear.layers + npc.layers)
        _cache["r"] = (rig, clips, layers, Renderer(rig, clips, both, pal))
        _cache["both"] = both
        _cache["gear"] = gear
        _cache["npc"] = npc
    return _cache["r"]


def _meta(layers: LayerSet, lid: str) -> dict:
    l = layers.by_id()[lid]
    return {"name": f"{layers.set_prefix}_{lid}", "group": layers.group, "preload": layers.preload,
            "version": layers.version, "tint_slots": [l.tint] if l.tint != "none" else []}


def _sets() -> list[dict]:
    pal = load_palette()
    _, _, layers, _ = _load(pal)
    return [_meta(layers, l.id) for l in sorted(layers.layers, key=lambda l: l.id)] + [GEAR_META, NPC_META]


SETS = _sets()


def build_sets(seed: int, pal: Palette, seed_fn) -> list[dict]:
    rig, clips, layers, R = _load(pal)
    cat = rig.category
    out = []
    for l in sorted(layers.layers, key=lambda l: l.id):
        frames: list[Frame] = []
        anims: list[Anim] = []
        for cname in l.clips:
            c = clips[cname]
            for d in rig.all_directions:
                keys = []
                for f in range(c.frames):
                    key = frame_key(cat, l.id, cname, d, f)
                    keys.append(key)
                    native = d in rig.directions or l.native_left
                    anchors = {}
                    if l.id == TIMELINE and native:
                        from rig.model import anchors_of
                        anchors = anchors_of(rig, R.pose(cname, d, f))
                    if native:
                        cv = R.render(l.id, cname, d, f).canvas
                        frames.append(Frame(key, cv, rig.ox, rig.oy, anchors, l.tint if l.tint != "none" else None))
                    else:
                        src = frame_key(cat, l.id, cname, rig.mirror[d], f)
                        frames.append(Frame(key, None, 0, 0, mirror_of=src))
                if l.id == TIMELINE:
                    anims.append(Anim(anim_key(cat, l.id, cname, d), keys, c.fps, c.loop, list(c.hit_frames),
                                      [(e["frame"], e["name"]) for e in c.events]))
        rig_slot = {"kind": "humanoid_layer", "version": 1, "rig": rig.id, "rig_file": RIG_FILE, "layer": l.id,
                    "slot": l.slot, "sub": l.sub, "tint": l.tint, "clips": list(l.clips), "hides": list(l.hides),
                    "native_left": l.native_left, "outline": l.outline and l.clip_to is None,
                    "clip_to": l.clip_to, "timeline": l.id == TIMELINE}
        out.append({"set": _meta(layers, l.id), "frames": frames, "anims": anims, "extra": {"rig": rig_slot}})
    out.append(_build_shared(rig, clips, pal, _cache["gear"], GEAR_META))
    out.append(_build_shared(rig, clips, pal, _cache["npc"], NPC_META))
    return out


def clipped_gear() -> dict[str, int]:
    """Layer id -> the most pixels any one frame loses to the 16x24 frame (filled by build_sets)."""
    return dict(_cache.get("clipped", {}))


def _build_shared(rig, clips, pal: Palette, gear: LayerSet, meta: dict) -> dict:
    """Many layers in one set (gear, townsfolk wardrobe)."""
    from dataclasses import replace
    big = replace(rig, w=rig.w + 2 * PAD, h=rig.h + 2 * PAD, ox=rig.ox + PAD, oy=rig.oy + PAD)
    R = Renderer(big, clips, gear, pal)
    frames: list[Frame] = []
    layers_doc = {}
    clipped = _cache.setdefault("clipped", {})
    for l in sorted(gear.layers, key=lambda l: l.id):
        for cname in l.clips:
            c = clips[cname]
            for d in rig.all_directions:
                for f in range(c.frames):
                    key = frame_key(rig.category, l.id, cname, d, f)
                    if d not in rig.directions:
                        frames.append(Frame(key, None, 0, 0, mirror_of=frame_key(rig.category, l.id, cname, rig.mirror[d], f)))
                        continue
                    cv = R.render(l.id, cname, d, f).canvas
                    cut = cv.px[PAD:PAD + rig.h, PAD:PAD + rig.w].copy()
                    # the one row under the frame only holds the outline under the feet
                    lost = int((cv.px != 255).sum() - (cut != 255).sum() - (cv.px[PAD + rig.h, :] != 255).sum())
                    if lost > clipped.get(l.id, 0):
                        clipped[l.id] = lost
                    out_cv = Canvas.new(rig.w, rig.h, tint=cv.tint)
                    out_cv.px[:] = cut
                    _despeckle(out_cv)
                    frames.append(Frame(key, out_cv, rig.ox, rig.oy, {}, l.tint if l.tint != "none" else None))
        layers_doc[l.id] = {"slot": l.slot, "sub": l.sub, "tint": l.tint, "clips": list(l.clips),
                            "hides": list(l.hides), "native_left": False, "outline": l.outline and l.clip_to is None}
    extra = {"rig": {"kind": "humanoid_layers", "version": 1, "rig": rig.id, "rig_file": RIG_FILE, "layers": layers_doc}}
    return {"set": meta, "frames": frames, "anims": [], "extra": extra}


def _despeckle(cv) -> None:
    """Cropping can leave an outline pixel whose fill was cut off, or a single pixel with no neighbour (the checks
    forbid both). Outline = index 0 in tint and palette canvases."""
    fill = np.pad((cv.px != 255) & (cv.px != 0), 1)
    h, w = cv.px.shape
    touch = fill[0:h, 1:w + 1] | fill[2:h + 2, 1:w + 1] | fill[1:h + 1, 0:w] | fill[1:h + 1, 2:w + 2]
    cv.px[(cv.px == 0) & ~touch] = 255
    m = cv.px != 255
    p = np.pad(m, 1)
    n = sum(p[1 + dy:1 + dy + m.shape[0], 1 + dx:1 + dx + m.shape[1]].astype(np.int32)
            for dy in (-1, 0, 1) for dx in (-1, 0, 1) if dx or dy)
    cv.px[m & (n == 0)] = 255


def extra_files(built, pal: Palette) -> dict[str, bytes]:
    """datafiles/art/rig_humanoid.json (written with the sets)."""
    from atlas import json_bytes
    rig, clips, layers, R = _load(pal)
    return {RIG_FILE: json_bytes(rig_file_doc(rig, clips, _cache["both"], R, TIMELINE))}


def previews(built, pal: Palette, out) -> None:
    from rig.previews import hero_previews
    rig, clips, layers, R = _load(pal)
    hero_previews(rig, clips, layers, R, pal, out / "previews" / "hero")
    from rig.gear_previews import gear_previews
    gear_previews(rig, clips, _cache["both"], R, pal, out)
    from rig.wardrobe_previews import wardrobe_previews
    wardrobe_previews(rig, clips, _cache["both"], R, pal, out)
