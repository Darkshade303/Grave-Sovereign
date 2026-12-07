"""look.py — the shared rig description (datafiles/art/rig_<rig>.json) and look compositing (Step 14).

The rig file is what the GML `anim_` helper reads: slots, draw order per direction (left included), per-frame z
flags of the z slots, clips (frames, fps, loop, hold, events), anchor names, and the layer registry. Python previews
and checks composite through the same rules as the runtime, so what the previews show is what the game draws:
  1. slots in the direction's order; inside a slot, layers by `sub`;
  2. a z slot whose frame flag is `behind` is drawn just before `body`, `front` after every other slot;
  3. a slot listed in any visible layer's `hides` is skipped (the hood hides hair);
  4. tint layers are multiplied by their own colour when the look has one under the layer id (gear), else by their
     slot colour (white = the colour at full strength).
"""
from __future__ import annotations

import numpy as np

from rig.model import Clip, Rig
from rig.render import LayerSet, Renderer

ART_RIG_SCHEMA = "art_rig"
Z_CODE = {"": 0, "behind": 1, "front": 2}


def frame_key(category: str, layer: str, clip: str, direction: str, f: int) -> str:
    return f"{category}/{layer}/{clip}_{direction}_{f}"


def anim_key(category: str, layer: str, clip: str, direction: str) -> str:
    return f"{category}/{layer}/{clip}_{direction}"


def rig_file_doc(rig: Rig, clips: dict[str, Clip], layers: LayerSet, renderer: Renderer, timeline: str) -> dict:
    dirs = rig.all_directions
    order = {d: list(rig.order[d if d in rig.order else rig.mirror[d]]) for d in dirs}
    frame_z: dict[str, dict[str, list[int]]] = {}
    for s in rig.z_slots:
        tab = {}
        for cname in sorted(clips):
            c = clips[cname]
            for d in dirs:
                codes = [Z_CODE[renderer.pose(cname, d, f).z.get(s, "")] for f in range(c.frames)]
                if any(codes):
                    tab[f"{cname}_{d}"] = codes
        frame_z[s] = tab
    clip_doc = {}
    for cname in sorted(clips):
        c = clips[cname]
        clip_doc[cname] = {"frames": c.frames, "fps": c.fps, "loop": c.loop, "hold": c.hold,
                           "hit_frames": list(c.hit_frames), "events": [dict(e) for e in c.events],
                           "tags": list(c.tags)}
    lay = {}
    for l in sorted(layers.layers, key=lambda l: l.id):
        lay[l.id] = {"set": l.doc.get("set", f"{layers.set_prefix}_{l.id}"), "slot": l.slot, "sub": l.sub, "tint": l.tint,
                     "clips": list(l.clips), "hides": list(l.hides), "native_left": l.native_left}
        for k in ("hides_hair", "two_handed"):
            if k in l.doc:
                lay[l.id][k] = l.doc[k]
    return {
        "schema": ART_RIG_SCHEMA, "version": 1, "rig": rig.id, "category": rig.category,
        "frame": [rig.w, rig.h], "origin": [rig.ox, rig.oy], "directions": dirs, "mirror": dict(rig.mirror),
        "slots": list(rig.slots), "order": order, "z_slots": list(rig.z_slots), "frame_z": frame_z,
        "timeline_layer": timeline, "anchors": sorted(rig.anchors), "clips": clip_doc, "layers": lay,
        "tint_slots": sorted({l.tint for l in layers.layers if l.tint != "none"}),
        "key_format": f"{rig.category}/{{layer}}/{{clip}}_{{dir}}_{{frame}}",
    }


def draw_list(rig_doc: dict, look: list[str], direction: str, clip: str, f: int) -> list[str]:
    """Layer ids of a look in draw order for one frame (runtime rules 1-3). Layers that do not support the clip are
    skipped."""
    lay = rig_doc["layers"]
    vis = [lid for lid in look if lid in lay and clip in lay[lid]["clips"]]
    hidden = {s for lid in vis for s in lay[lid]["hides"]}
    order = rig_doc["order"][direction]
    zs = rig_doc["z_slots"]
    before, normal, after = [], [], []
    for slot in order:
        if slot in hidden:
            continue
        members = sorted((lid for lid in vis if lay[lid]["slot"] == slot), key=lambda l: (lay[l]["sub"], l))
        code = 0
        if slot in zs:
            codes = rig_doc["frame_z"].get(slot, {}).get(f"{clip}_{direction}")
            code = codes[f] if codes else 0
        (before if code == 1 else after if code == 2 else normal).extend(members)
    # `behind` goes right before the body slot's layers
    out = []
    for lid in normal:
        if lay[lid]["slot"] == "body" and before:
            out.extend(before)
            before = []
        out.append(lid)
    return before + out + after


def compose(renderer: Renderer, rig_doc: dict, look: list[str], tints: dict[str, tuple[int, int, int]],
            clip: str, direction: str, f: int, pal) -> np.ndarray:
    """RGBA composite of one frame (left frames = mirrored right unless the layer is native_left)."""
    rig = renderer.rig
    out = np.zeros((rig.h, rig.w, 4), dtype=np.uint8)
    for lid in draw_list(rig_doc, look, direction, clip, f):
        info = rig_doc["layers"][lid]
        if direction in rig.directions or info["native_left"]:
            cv = renderer.render(lid, clip, direction, f).canvas
            rgba = cv.to_rgba(pal)
        else:
            cv = renderer.render(lid, clip, rig.mirror[direction], f).canvas
            rgba = cv.to_rgba(pal)[:, ::-1]
        if info["tint"] != "none":
            col = tints.get(lid, tints.get(info["tint"], (255, 255, 255)))   # a per-layer colour wins (gear)
            rgba = rgba.copy()
            for c in range(3):
                rgba[:, :, c] = (rgba[:, :, c].astype(np.uint32) * col[c] // 255).astype(np.uint8)
        a = rgba[:, :, 3] == 255
        out[a] = rgba[a]
    return out
