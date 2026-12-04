"""Art sets `nature_spring|summer|autumn|winter` (Step 07): nature props, one atlas per season.

Built with `python tools/art/build.py --set nature`. Same season rule as `terrain`: every frame is variant_group
"season", identical keys and layout in all four atlases.
Keys (ART_BIBLE section 7, category `prop`, origin = base point at the bottom centre of the footprint):
  prop/<id>/base       the prop (trunk for trees: y-sorted with entities)
  prop/<id>/above      canopy / mushroom cap, drawn after entities at (x, y + above_offset[1])
  prop/<id>/depleted   harvested / chopped / mined (generator operation on base)
  prop/<id>/burnt      charred (generator operation on base)
  prop/fishing_ripple_<n>/base_<k>   4-frame ripple (animation prop/fishing_ripple_<n>/base, declared in
                                     nature_summer only: animation keys are global, see validate.cross_set_errors)
Metadata per prop: manifest tiles.props (docs/systems/terrain_art.md).
"""
from __future__ import annotations

import numpy as np

import gen_nature as GN
import terrain_defs as TD
from atlas import Anim, Frame

SETS = [{"name": f"nature_{s}", "group": "nature", "preload": True, "version": 1, "tint_slots": []}
        for s in TD.SEASONS]
TILES_VERSION = 1
RIPPLE_FPS = 6

# state operations (gen_nature.apply_ops) per family
TREE = {"depleted": [("drop_above",), ("cut", 6)], "burnt": [("drop_above",), ("char",), ("erode", 0.10, 1)]}
DEAD = {"depleted": [("cut", 6)], "burnt": [("char",), ("erode", 0.15, 1)]}
SHROOM = {"depleted": [("drop_above",), ("cut", 5)], "burnt": [("drop_above",), ("char",)]}
BUSH = {"depleted": [("accent", "leaf"), ("erode", 0.35, 2)], "burnt": [("char",), ("erode", 0.30, 2)]}
ROCK = {"depleted": [("erode", 0.35, 3), ("cut", 0.6)], "burnt": [("char",)]}
ORE = {"depleted": [("accent", "stone")], "burnt": [("char",)]}
PLANT = {"depleted": [("accent", "clear"), ("cut", 0.35)], "burnt": [("char",), ("cut", 0.5)]}
THORN = {"depleted": [("cut", 0.4)], "burnt": [("char",), ("erode", 0.2, 1)]}
WOOD = {"depleted": [("erode", 0.30, 2)], "burnt": [("char",)]}
STUMP = {"depleted": [("cut", 0.5)], "burnt": [("char",)]}
BONE = {"depleted": [("erode", 0.40, 2)], "burnt": [("char",)]}
GRAVE = {"depleted": [("cut", 0.55)], "burnt": [("char",)]}

OAK_LEAF = ["green_1", "green_2", "green_3", "green_4"]
WOOD_RAMP = ["brown_0", "brown_1", "brown_2", "brown_3"]


def P(pid, family, kind, size, *, footprint=(1, 1), solid=False, sway=False, harvestable="", flammable=0.0,
      season="none", ops=None, **kw):
    d = {"id": pid, "family": family, "kind": kind, "size": tuple(size), "footprint": list(footprint), "solid": solid,
         "outline": kind != "plants",              # 1 px stems/blades stay unoutlined (an outline would swallow them)
         "sway": sway, "harvestable": harvestable, "flammable": flammable, "season": season, "ops": ops or {}}
    d.update(kw)
    return d


ORES = {
    "copper": ["brown_1", "rust", "fire_2", "fire_3"],
    "iron": ["red_0", "red_1", "rust", "shade_4"],
    "silver": ["shade_3", "shade_5", "cool_5", "cool_6"],
    "gold": ["gold_1", "gold_2", "gold_3", "gold_4"],
    "mythril": ["cool_2", "cool_3", "cool_4", "cool_6"],
    "ash_iron": ["outline", "shade_1", "fire_1", "fire_3"],
}
FLOWERS = {"red": ["red_2", "gold_3"], "yellow": ["gold_3", "fire_3"], "white": ["linen_3", "gold_3"],
           "blue": ["cool_3", "linen_3"], "purple": ["void_3", "gold_3"], "orange": ["fire_3", "linen_3"]}

PROPS = (
    [P(f"oak_{i}", "tree", "tree", s, solid=True, sway=True, harvestable="wood", flammable=0.6, season="foliage",
       ops=TREE, trunk_ramp=WOOD_RAMP, leaf_ramp=OAK_LEAF, trunk=t, blobs=b)
     for i, (s, t, b) in enumerate([((48, 64), 5, 7), ((44, 60), 4, 6), ((40, 54), 4, 5)], 1)]
    + [P(f"pine_{i}", "tree", "pine", s, solid=True, sway=True, harvestable="wood", flammable=0.7, season="evergreen",
         ops=TREE, trunk_ramp=WOOD_RAMP, leaf_ramp=["green_0", "green_1", "green_2", "green_3"], trunk=3,
         trunk_top=0.55, tiers=n, branches=2)
       for i, (s, n) in enumerate([((32, 56), 4), ((36, 62), 5), ((28, 48), 3)], 1)]
    + [P(f"birch_{i}", "tree", "tree", s, solid=True, sway=True, harvestable="wood", flammable=0.6, season="foliage",
         ops=TREE, trunk_ramp=["linen_1", "linen_2", "linen_3", "shade_1"], marks=7,
         leaf_ramp=["green_2", "green_3", "green_4", "green_5"], trunk=3, trunk_top=0.5, canopy_ry=0.24, blobs=5)
       for i, s in enumerate([(32, 52), (36, 58)], 1)]
    + [P(f"dead_tree_{i}", "tree", "dead", s, solid=True, harvestable="wood", flammable=0.8, ops=DEAD,
         trunk_ramp=["brown_0", "linen_0", "linen_1", "linen_2"])
       for i, s in enumerate([(32, 48), (40, 52)], 1)]
    + [P(f"swamp_willow_{i}", "tree", "willow", s, solid=True, sway=True, harvestable="wood", flammable=0.4,
         season="foliage", ops=TREE, trunk_ramp=["brown_0", "brown_0", "brown_1", "brown_2"],
         leaf_ramp=["green_0", "green_1", "green_2", "green_3"], trunk=5, trunk_top=0.45, blobs=b)
       for i, (s, b) in enumerate([((48, 56), 8), ((44, 52), 7)], 1)]
    + [P(f"giant_mushroom_{i}", "tree", "mushroom", s, solid=True, harvestable="herb", flammable=0.2, ops=SHROOM,
         cap_ramp=cr, spot=sp, spots=n)
       for i, (s, cr, sp, n) in enumerate([((32, 40), ["red_0", "red_1", "red_2", "red_3"], "linen_3", 6),
                                            ((36, 48), ["void_0", "void_1", "void_2", "void_3"], "necro_3", 7)], 1)]
    + [P("bush_1", "bush", "bush", (20, 16), flammable=0.6, season="foliage", ops=BUSH, leaf_ramp=OAK_LEAF, blobs=3),
       P("bush_2", "bush", "bush", (28, 20), flammable=0.6, season="foliage", ops=BUSH, leaf_ramp=OAK_LEAF, blobs=4),
       P("berry_bush", "bush", "bush", (20, 18), harvestable="herb", flammable=0.6, season="foliage", ops=BUSH,
         leaf_ramp=["green_0", "green_1", "green_2", "green_3"], blobs=3, berries=7)]
    + [P("boulder_small", "boulder", "boulder", (16, 16), solid=True, ops=ROCK),
       P("boulder_medium", "boulder", "boulder", (32, 32), footprint=(2, 2), solid=True, ops=ROCK, moss=True),
       P("boulder_large", "boulder", "boulder", (48, 48), footprint=(3, 3), solid=True, ops=ROCK, moss=True)]
    + [P(f"flowers_{c}", "flowers", "plants", (16, 16), sway=True, flammable=0.3, season="foliage", ops=PLANT,
         stems=5, head=cols, min_h=0.4, max_h=0.75, leaves=True)
       for c, cols in FLOWERS.items()]
    + [P(f"reeds_{i}", "reeds", "plants", (16, 24), sway=True, flammable=0.4, season="grass", ops=PLANT,
         stems=n, stem_ramp=["green_1", "green_2", "gold_1", "gold_2"], head=["brown_1", "brown_2"],
         head_shape="cattail", head_chance=0.5, min_h=0.55, max_h=0.95, bend=False)
       for i, n in enumerate([7, 5], 1)]
    + [P(f"tall_grass_{i}", "tall_grass", "plants", (16, 20), sway=True, flammable=0.8, season="grass", ops=PLANT,
         stems=n, stem_ramp=["green_1", "green_2", "green_3", "green_4"], min_h=0.5, max_h=0.95)
       for i, n in enumerate([9, 7], 1)]
    + [P(f"thorn_plant_{i}", "thorn_plant", "thorn", s, solid=True, flammable=0.3, ops=THORN)
       for i, s in enumerate([(16, 24), (20, 28)], 1)]
    + [P("log_1", "log", "log", (32, 16), footprint=(2, 1), solid=True, harvestable="wood", flammable=0.5, ops=WOOD),
       P("log_2", "log", "log", (24, 14), footprint=(2, 1), solid=True, harvestable="wood", flammable=0.5, ops=WOOD,
         stub=True),
       P("stump_1", "stump", "stump", (16, 16), solid=True, harvestable="wood", flammable=0.5, ops=STUMP)]
    + [P(f"ore_{o}_{i}", "ore", "ore", s, solid=True, harvestable=f"ore_{o}", ops=ORE, ore_ramp=r, veins=v)
       for o, r in ORES.items() for i, (s, v) in enumerate([((16, 16), 5), ((20, 18), 8)], 1)]
    + [P(f"herb_patch_{i}", "herb", "plants", (16, 16), harvestable="herb", flammable=0.4, season="foliage", ops=PLANT,
         stems=n, head=h, head_shape="leaf", min_h=0.4, max_h=0.7, rosette=True)
       for i, (n, h) in enumerate([(5, ["green_3", "linen_3"]), (6, ["void_2", "void_3"]), (5, ["gold_2", "gold_3"])], 1)]
    + [P("bones_1", "bones", "bones", (16, 16), harvestable="bone", ops=BONE, count=4),
       P("bones_2", "bones", "bones", (20, 16), harvestable="bone", ops=BONE, count=2, ribs=True),
       P("skull_1", "bones", "skull", (16, 16), harvestable="bone", ops=BONE, pile=True)]
    + [P(f"gravestone_{i}", "gravestone", "grave", (16, 24), solid=True, ops=GRAVE, shape=sh, moss=i % 2 == 0)
       for i, sh in enumerate(["round", "cross", "obelisk", "slab"], 1)]
    + [P(f"fishing_ripple_{i}", "ripple", "ripple", (16, 16), rings=r)
       for i, r in enumerate([[(8, 9)], [(6, 8), (11, 11)]], 1)]
)


def _season_lut(pal, table: str, season: str) -> np.ndarray:
    lut = np.arange(256, dtype=np.uint8)
    if table != "none":
        for a, b in TD.SEASON_REMAP[table][season].items():
            lut[pal.idx(a)] = pal.idx(b)
    lut[GN.TRANSPARENT] = GN.TRANSPARENT
    return lut


def canonical(pal, seed_fn, ids: list[str] | None = None) -> dict[str, dict]:
    """Per prop: {state: (canvas, ox, oy)} + 'above' + metadata (summer colours)."""
    out = {}
    for d in PROPS:
        if ids is not None and d["id"] not in ids:
            continue
        rng = np.random.Generator(np.random.PCG64(seed_fn(f"prop/{d['id']}")))
        rec = {"frames": {}, "above": None, "above_offset": None}
        if d["kind"] == "ripple":
            for k in range(4):
                cv = GN.draw_ripple(d, pal, rng, k)
                rec["frames"][f"base_{k}"] = GN.crop_base(cv, d["size"][0] // 2)
            rec["states"] = ["base"]
            out[d["id"]] = rec
            continue
        raw = GN.DRAWERS[d["kind"]](d, pal, rng)
        px = d["size"][0] // 2
        H = d["size"][1]
        rec["frames"]["base"] = GN.crop_base(GN.finish(raw.base, pal, d["outline"]), px)
        if raw.above is not None:
            cv, ox, oy, dy = GN.crop_above(GN.finish(raw.above, pal), px, H)
            rec["above"] = (cv, ox, oy)
            rec["above_offset"] = [0, int(dy)]
        for st in ("depleted", "burnt"):
            srng = np.random.Generator(np.random.PCG64(seed_fn(f"prop/{d['id']}/{st}")))
            b, a = GN.apply_ops(raw, d["ops"][st], pal, srng)
            rec["frames"][st] = GN.crop_base(GN.finish(b, pal, d["outline"]), px)
            if a is not None:
                raise ValueError(f"{d['id']}: state '{st}' must drop or keep no above layer")
        rec["states"] = ["base", "depleted", "burnt"]
        out[d["id"]] = rec
    return out


def props_doc() -> dict:
    props = {}
    for d in PROPS:
        anim = d["kind"] == "ripple"
        rec = {"family": d["family"], "footprint": list(d["footprint"]), "solid": bool(d["solid"]),
               "sway": bool(d["sway"]), "harvestable": d["harvestable"], "flammable": float(d["flammable"]),
               "season": d["season"], "states": ["base"] if anim else ["base", "depleted", "burnt"],
               "above": d["kind"] in ("tree", "pine", "willow", "mushroom"),
               "frames": 4 if anim else 1, "fps": RIPPLE_FPS if anim else 0}
        props[d["id"]] = rec
    return props


def build_sets(global_seed: int, pal, seed_fn, ids: list[str] | None = None) -> list[dict]:
    can = canonical(pal, seed_fn, ids)
    meta = props_doc()
    for pid, rec in can.items():
        meta[pid]["above"] = rec["above"] is not None
        if rec["above"] is not None:
            meta[pid]["above_offset"] = rec["above_offset"]
    if ids is not None:
        meta = {k: v for k, v in meta.items() if k in ids}
    season_of = {d["id"]: d["season"] for d in PROPS}
    out = []
    for s, set_meta in zip(TD.SEASONS, SETS):
        frames: list[Frame] = []
        anims: list[Anim] = []
        for pid, rec in can.items():
            lut = _season_lut(pal, season_of[pid], s)
            for st, (cv, ox, oy) in rec["frames"].items():
                frames.append(Frame(f"prop/{pid}/{st}", GN.Canvas(cv.w, cv.h, lut[cv.px]), ox, oy,
                                    variant_group="season", variant=s))
            if rec["above"] is not None:
                cv, ox, oy = rec["above"]
                frames.append(Frame(f"prop/{pid}/above", GN.Canvas(cv.w, cv.h, lut[cv.px]), ox, oy,
                                    variant_group="season", variant=s))
            if meta[pid]["frames"] > 1 and s == TD.CANONICAL_SEASON:
                # animation keys are global in the runtime (frame keys are per season variant): declare each
                # animation once, in the canonical season's set; its frame keys resolve to the active season
                anims.append(Anim(f"prop/{pid}/base", [f"prop/{pid}/base_{k}" for k in range(4)], RIPPLE_FPS, loop=True))
        tiles = {"kind": "nature", "version": TILES_VERSION, "season": s, "seasons": list(TD.SEASONS),
                 "origin": "base point = bottom centre of the footprint", "props": meta}
        out.append({"set": set_meta, "frames": frames, "anims": anims, "tiles": tiles,
                    "variant_groups": {"season": list(TD.SEASONS)}})
    return out


def previews(built: list, pal, out_dir) -> None:
    import nature_preview
    nature_preview.write_nature_previews(built, pal, out_dir)
