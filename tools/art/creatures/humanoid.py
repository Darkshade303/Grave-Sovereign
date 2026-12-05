"""humanoid.py (Step 20 part B) — humanoid monsters: Step 14 rig + hero layers + monster layers, composited per species
into one indexed creature frame. Tint layers are mapped from the tint greys onto the species' ramp for that layer,
so variants are pure ramp swaps. Goblins are the same rig with torso and leg rows removed."""
from __future__ import annotations

import copy
import dataclasses

import numpy as np

from canvas import TRANSPARENT, Canvas
from creatures import render as CR
from rig import raster as R
from rig import render as RR
from rig.model import load_clips, load_rig

# creature clip -> rig clip
CLIP_MAP = {"idle": "idle", "move": "walk", "attack": "attack_melee", "hurt": "hurt", "death": "death",
            "shoot": "cast", "cast": "cast"}
SQUASH_ROWS = (18, 14)                          # rows removed for short species (legs, torso)
_CACHE: dict = {}


def _kit(pal):
    if "kit" not in _CACHE:
        rig = load_rig("humanoid")
        clips = load_clips(rig)
        hero = RR.load_layers("hero", rig, clips, pal)
        extra = RR.load_layers("monster", rig, clips, pal)
        layers = hero.layers + [dataclasses.replace(l, clips=sorted(clips)) for l in extra.layers]
        layers = [dataclasses.replace(l, clips=sorted(clips)) if l.id.startswith(("body", "outfit_robe", "cloak", "hair",
                  "headgear", "main_hand_bone")) else l for l in layers]
        merged = dataclasses.replace(hero, layers=layers)
        _CACHE["kit"] = (rig, clips, merged)
    return _CACHE["kit"]


def clips_for(sp: dict, pal) -> dict[str, dict]:
    rig, clips, _ = _kit(pal)
    names = ["idle", "move", "attack", "hurt", "death"] + [s for s in sp.get("specials", [])]
    out = {}
    for name in names:
        c = clips[CLIP_MAP[name]]
        events = [(e["frame"], "footstep") for e in c.events if e["name"] == "footstep"]
        out[name] = {"fps": c.fps, "loop": c.loop, "hit": list(c.hit_frames) or ([2] if name == "shoot" else []),
                     "events": events, "poses": [{"rig": CLIP_MAP[name], "f": i, "flat": 0.0, "eyes": name != "death" or i < 1}
                                                 for i in range(c.frames)]}
    return out


def _layer_variant(layer, ramp: str):
    """A fixed-colour layer with every part moved onto one ramp (variant swaps)."""
    out = copy.copy(layer)
    out.parts = [dict(p, ramp=ramp) if "ramp" in p else p for p in layer.parts]
    return out


def draw(sp: dict, variant: str, d: str, pose: dict, fi: int, pal) -> Canvas:
    rig, clips, merged = _kit(pal)
    spec = {k: v for k, v in sp["layers"]}
    if variant in ("elite", "mutant"):
        spec.update(sp.get(variant, {}))
    if variant == "undead":
        spec.update(sp.get("undead_layers", {}))
    key = (sp["id"], variant)
    if key not in _CACHE:
        layers = [(_layer_variant(l, spec[l.id]) if l.id in spec and not l.is_tint and spec[l.id] else l) for l in merged.layers]
        _CACHE[key] = RR.Renderer(rig, clips, dataclasses.replace(merged, layers=layers), pal)
    ren = _CACHE[key]
    by = ren.layers.by_id()
    clip, f = pose["rig"], pose["f"]
    p = ren.pose(clip, d, f)
    order = list(rig.order[d])
    for slot, z in sorted(p.z.items()):
        order.remove(slot)
        order.insert(order.index("body") if z == "behind" else len(order), slot)
    cv = Canvas.new(rig.w, rig.h)
    for slot in order:
        for layer in sorted((by[i] for i in spec if by[i].slot == slot), key=lambda l: (l.sub, l.id)):
            r = ren.render(layer.id, clip, d, f).canvas
            m = r.px != TRANSPARENT
            if layer.is_tint:
                ramp = CR.ramp_of(pal, {"x": spec[layer.id]}, "x")
                lut = np.array([0] + ramp, dtype=np.uint8)
                cv.px[m] = lut[r.px[m]]
            else:
                cv.px[m] = r.px[m]
    # eyes (glowing for the living dead and the elites)
    eye_ramp = {"normal": sp.get("eye"), "elite": "fire", "mutant": "necro_green",
                "undead": "necro_green" if sp.get("undead_native") else "ghost_blue"}[variant]
    if eye_ramp and pose.get("eyes", True) and d != "up":
        r4 = pal.ramp(eye_ramp)
        hx, hy = p.pos["head"]
        for dx in ((-2, 1) if d == "down" else (1,)):
            x, y = hx + dx + rig.ox, hy + rig.oy
            if 0 <= x < cv.w and 0 <= y < cv.h:
                cv.px[y, x] = r4[3 if fi % 2 == 0 else 2]
    if pose.get("eyes", True) and d != "up" and not pose["rig"].startswith("death"):
        hx, hy = p.pos["head"]

        def dab(x: int, y: int, colour: int) -> None:
            xx, yy = x + rig.ox, y + rig.oy
            if 0 <= xx < cv.w and 0 <= yy < cv.h and cv.px[yy, xx] != TRANSPARENT:
                cv.px[yy, xx] = colour

        xs = (-2, 1) if d == "down" else (1,)
        if not eye_ramp:                           # the living: dark eyes under a shadowed brow
            for dx in xs:
                dab(hx + dx, hy, 0)
        for dx in xs:
            dab(hx + dx, hy - 1, pal.ramp("cloth_black")[1])
        face = sp.get("face")
        if face == "fangs":
            mouth = (-1, 0) if d == "down" else (1, 2)
            for dx in mouth:
                dab(hx + dx, hy + 2, 0)
            dab(hx + mouth[0] - 1, hy + 2, pal.ramp("bone")[3])
            dab(hx + mouth[1] + (1 if d == "down" else 0), hy + 2, pal.ramp("bone")[3])
        elif face == "slack":
            for dx, dy in (((-1, 2), (0, 2), (-1, 3)) if d == "down" else ((1, 2), (2, 2))):
                dab(hx + dx, hy + dy, 0)
            dab(hx + (2 if d == "down" else 0), hy - 2, pal.ramp("ichor")[2])
    if sp.get("ragged"):                           # torn cloth: skin showing and loose threads, fixed to the chest
        cx_, cy_ = p.pos["chest"]
        skin = CR.ramp_of(pal, {"x": spec["body"]}, "x")
        for dx, dy, tone in ((-2, 1, 1), (-1, 2, 2), (-2, 2, 0), (1, 5, 1), (2, 6, 0), (0, 8, 0)):
            xx, yy = cx_ + dx + rig.ox, cy_ + dy + rig.oy
            if 0 <= xx < cv.w and 0 <= yy < cv.h and cv.px[yy, xx] != TRANSPARENT and d != "up":
                cv.px[yy, xx] = skin[tone]
    elif "jerkin" in spec and d != "up":           # strap and buckle
        cx_, cy_ = p.pos["chest"]
        for dx, dy, colour in ((-2, 0, 13), (-1, 1, 13), (0, 2, 13), (1, 3, 13), (0, 5, 39)):
            xx, yy = cx_ + (dx if d == "down" else dx // 2) + rig.ox, cy_ + dy + rig.oy
            if 0 <= xx < cv.w and 0 <= yy < cv.h and cv.px[yy, xx] != TRANSPARENT:
                cv.px[yy, xx] = colour
    if variant == "elite":                         # two bone horns above the head: readable by silhouette
        bone = pal.ramp("bone")
        hx, hy = p.pos["head"]
        for sx, tip in ((-3, -4), (2, 3)):
            for x, y in ((hx + sx, hy - 3), (hx + sx, hy - 4), (hx + tip, hy - 5)):
                px_, py_ = x + rig.ox, y + rig.oy
                if 0 <= px_ < cv.w and 0 <= py_ < cv.h:
                    cv.px[py_, px_] = bone[2]
    if variant == "undead" and not sp.get("undead_native"):
        CR.tear(cv, cv.mask(), (rig.ox, rig.oy - 10), [(-8, -2), (8, 3), (3, 8)])
    if sp.get("short"):
        keep = [y for y in range(rig.h) if y not in SQUASH_ROWS]
        small = Canvas.new(rig.w, rig.h)
        small.px[rig.h - len(keep):] = cv.px[keep]
        cv = small
    cv.px[R.orphans(cv.mask())] = TRANSPARENT
    return cv
