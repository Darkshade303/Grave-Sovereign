"""Art module `hero` (Step 14): the necromancer hero as tintable 16x24 layer sheets, rendered by the rig.

Data (never one-off code): tools/art/rig/defs/humanoid.json (skeleton, anchors, slot order), humanoid_clips.json
(clips), hero_layers.json (layers and parts). One set per layer, `hero_<layer>` (group `hero`, preloaded), so a
missing PNG only affects its own layer. Keys `humanoid/<layer>/<clip>_<dir>_<n>`; `left` frames are mirror frames of
`right` unless the layer is native_left. The `body` layer is the timeline: only it carries animations (events,
hit-frames) and anchors. Also writes datafiles/art/rig_humanoid.json (schema art_rig, listed in index.json `rigs`).
Previews: tools/out/previews/hero/ (rig/previews.py). Entry point for humans: python tools\\art\\gen_hero.py
"""
from __future__ import annotations

from atlas import Anim, Frame
from palette import Palette, load_palette
from rig.look import anim_key, frame_key, rig_file_doc
from rig.model import load_clips, load_rig
from rig.render import LayerSet, Renderer, load_layers

SAME_LAYOUT = False                    # independent sets (one per layer)
RIG_ID = "humanoid"
LAYER_FILE = "hero"
TIMELINE = "body"
RIG_FILE = f"art/rig_{RIG_ID}.json"

_cache: dict = {}


def _load(pal: Palette):
    if "r" not in _cache:
        rig = load_rig(RIG_ID)
        clips = load_clips(rig)
        layers = load_layers(LAYER_FILE, rig, clips, pal)
        _cache["r"] = (rig, clips, layers, Renderer(rig, clips, layers, pal))
    return _cache["r"]


def _meta(layers: LayerSet, lid: str) -> dict:
    l = layers.by_id()[lid]
    return {"name": f"{layers.set_prefix}_{lid}", "group": layers.group, "preload": layers.preload,
            "version": layers.version, "tint_slots": [l.tint] if l.tint != "none" else []}


def _sets() -> list[dict]:
    pal = load_palette()
    _, _, layers, _ = _load(pal)
    return [_meta(layers, l.id) for l in sorted(layers.layers, key=lambda l: l.id)]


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
    return out


def extra_files(built, pal: Palette) -> dict[str, bytes]:
    """datafiles/art/rig_humanoid.json (written with the sets)."""
    from atlas import json_bytes
    rig, clips, layers, R = _load(pal)
    return {RIG_FILE: json_bytes(rig_file_doc(rig, clips, layers, R, TIMELINE))}


def previews(built, pal: Palette, out) -> None:
    from rig.previews import hero_previews
    rig, clips, layers, R = _load(pal)
    hero_previews(rig, clips, layers, R, pal, out / "previews" / "hero")
