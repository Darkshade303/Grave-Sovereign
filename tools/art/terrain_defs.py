"""terrain_defs.py — declarative terrain + season config for the `terrain` art sets (Step 07).

Everything tunable lives here (Step 07 req 3, 4, 5, 7): blend priority, the 8 metadata fields per terrain, base-fill
recipes, edge styles, animation fps, foam, variant weights and the season remap tables. ids are final once listed
(docs/systems/terrain_art.md): never rename one, append new terrains only after agreeing a new priority slot.
"""
from __future__ import annotations

SEASONS = ["spring", "summer", "autumn", "winter"]          # declared order = variant order (first = default)
CANONICAL_SEASON = "summer"                                 # art is drawn in summer colours, then remapped

VARIANTS = 8
VARIANT_WEIGHTS = [0.30, 0.20, 0.15, 0.12, 0.08, 0.07, 0.05, 0.03]     # sum 1.0; variant 0 = plainest, commonest
ANIM_FRAMES = 4
ANIM_FPS = {"deep_water": 3, "shallow_water": 3, "lava": 4}            # global phase floor(t * fps) mod 4 (Step 08)
FOOTSTEPS = ["grass", "dirt", "stone", "sand", "water", "snow", "mud", "gravel", "bone", "ash"]
HARVEST_TAGS = ["", "wood", "herb", "bone", "ore_copper", "ore_iron", "ore_silver", "ore_gold", "ore_mythril",
                "ore_ash_iron"]

# Shoreline foam: a blob-47 overlay x 4 frames drawn on shallow_water where a neighbour is one of these terrains
FOAM = {"on": "shallow_water", "neighbours": ["sand", "dirt", "grass_lush", "grass_dry", "meadow"],
        "frames": ANIM_FRAMES, "fps": 3}

# Edge character per family: quadrant profile D[u] (u = 0 at the tile corner .. 7 at the edge middle) is drawn
# per terrain from these ranges; d0 = depth at the tile corner (shared by every tile of the set).
EDGE_STYLES = {
    #          d0  min max  smooth  fillet  scatter  rim role
    "tufts":   {"d0": 3, "lo": 2, "hi": 6, "smooth": 0, "fillet": 2, "scatter": 0.35, "rim": "dark", "tips": True},
    "ripples": {"d0": 2, "lo": 2, "hi": 4, "smooth": 2, "fillet": 3, "scatter": 0.0, "rim": "dark", "tips": False},
    "drifts":  {"d0": 3, "lo": 3, "hi": 6, "smooth": 2, "fillet": 3, "scatter": 0.0, "rim": "shadow", "tips": False},
    "chips":   {"d0": 3, "lo": 1, "hi": 5, "smooth": 0, "fillet": 1, "scatter": 0.45, "rim": "outline", "tips": False},
}

# ------------------------------------------------------------------------------------------- terrains
# Listed low -> high blend priority. Fields: the 8 metadata fields (Step 07 req 7) + art recipe.
#   field:   tones (palette names, dark -> light), cell (noise lattice: 4|8|16), octaves, contrast, bias,
#            optional sharp (dither band narrowing, default 3.0; 1 = plain Bayer), grain (ring grain, 0.75), gcell (per-variant noise lattice, default = cell)
#   pattern: shared periodic structure (part of the toroidal field): none|waves|lava|ripples|furrows|cobbles|strata
#   details: interior features per variant: (type, colours, n at variant 0, n at variant 7)
#   edge:    edge style (EDGE_STYLES); season: "grass" (seasonal remap) | None; snow: winter snow cover

def _t(tid, *, solid=False, move_cost=1.0, flammable=0.0, footstep="dirt", harvestable="", water_depth=0,
       buildable=False, edge="ripples", season=None, snow=True, field=None, pattern="none", details=()):
    return {"id": tid, "solid": solid, "move_cost": move_cost, "flammable": flammable, "footstep": footstep,
            "harvestable": harvestable, "water_depth": water_depth, "buildable": buildable, "edge": edge,
            "season": season, "snow": snow, "field": field, "pattern": pattern, "details": list(details)}


TERRAINS = [
    _t("void_abyss", solid=True, footstep="stone", edge="chips", snow=False,
       field={"tones": ["outline", "void_0", "shade_1"], "cell": 8, "octaves": 2, "contrast": 1.1, "bias": -0.15},
       details=[("specks", ["void_1"], 1, 5), ("specks", ["void_2"], 0, 2)]),
    _t("deep_water", solid=True, footstep="water", water_depth=2, edge="ripples", snow=False,
       field={"tones": ["cool_0", "cool_1"], "cell": 8, "octaves": 2, "contrast": 1.0, "bias": -0.1},
       pattern="waves", details=[("specks", ["cool_2"], 0, 3)]),
    _t("shallow_water", move_cost=1.5, footstep="water", water_depth=1, edge="ripples", snow=False,
       field={"tones": ["cool_1", "cool_2", "cool_3"], "cell": 8, "octaves": 2, "contrast": 1.1, "bias": 0.05},
       pattern="waves", details=[("pebbles_wet", ["cool_1", "cool_3"], 0, 3)]),
    _t("lava", solid=True, footstep="ash", edge="chips", snow=False,
       field={"tones": ["fire_0", "fire_1", "fire_2", "fire_3"], "cell": 8, "octaves": 2, "contrast": 1.3, "bias": 0.0},
       pattern="lava", details=[("crust", ["shade_1", "fire_0"], 1, 3)]),
    _t("mud_swamp", move_cost=1.6, footstep="mud", edge="ripples",
       field={"tones": ["brown_0", "brown_1", "frost_moss"], "cell": 8, "octaves": 2, "contrast": 1.2, "bias": 0.0},
       details=[("puddle", ["cool_0", "cool_1"], 0, 2), ("tufts", ["green_1", "frost_moss"], 1, 4)]),
    _t("sand", move_cost=1.25, footstep="sand", buildable=True, edge="ripples",
       field={"tones": ["sand_0", "sand_1"], "cell": 8, "octaves": 2, "contrast": 1.0, "bias": 0.1},
       pattern="ripples", details=[("pebbles", ["brown_3", "linen_3"], 0, 3), ("specks", ["linen_2"], 1, 4)]),
    _t("dirt", footstep="dirt", buildable=True, edge="ripples",
       field={"tones": ["brown_1", "brown_2", "brown_3"], "cell": 8, "octaves": 2, "contrast": 0.85, "bias": 0.0},
       details=[("pebbles", ["shade_2", "shade_4"], 1, 4), ("specks", ["brown_0"], 1, 5), ("specks", ["brown_3"], 1, 3)]),
    _t("ash", move_cost=1.1, footstep="ash", buildable=True, edge="ripples",
       field={"tones": ["shade_2", "shade_3", "shade_4"], "cell": 8, "octaves": 2, "contrast": 0.8, "bias": 0.05},
       details=[("specks", ["linen_0"], 1, 5), ("specks", ["fire_1"], 0, 2), ("specks", ["shade_4"], 1, 3)]),
    _t("scorched", footstep="ash", buildable=True, edge="chips",
       field={"tones": ["shade_1", "brown_0", "shade_2"], "cell": 8, "octaves": 2, "contrast": 1.2, "bias": 0.0},
       details=[("specks", ["fire_1"], 0, 3), ("specks", ["shade_3"], 1, 4), ("cracklines", ["outline"], 0, 2)]),
    _t("cursed_ground", footstep="bone", edge="chips",
       field={"tones": ["void_0", "shade_1", "shade_2"], "cell": 8, "octaves": 2, "contrast": 1.2, "bias": 0.0},
       details=[("specks", ["necro_2"], 0, 3), ("bones", ["linen_1", "linen_2"], 0, 2),
                ("veins", ["necro_1", "necro_2"], 0, 2)]),
    _t("graveyard", footstep="dirt", harvestable="bone", edge="tufts",
       field={"tones": ["brown_0", "brown_1", "green_1"], "cell": 8, "octaves": 2, "contrast": 1.2, "bias": 0.05},
       details=[("tufts", ["green_1", "green_2"], 2, 5), ("bones", ["linen_1", "linen_2"], 0, 2),
                ("pebbles", ["shade_2", "shade_3"], 0, 2)]),
    _t("farmland", flammable=0.5, footstep="dirt", buildable=True, edge="tufts", season="grass",
       field={"tones": ["brown_1", "brown_2", "brown_3"], "cell": 8, "octaves": 1, "contrast": 1.0, "bias": 0.0},
       pattern="furrows", details=[("sprouts", ["green_2", "green_3", "green_4"], 2, 6)]),
    _t("forest_floor", flammable=0.6, footstep="grass", buildable=True, edge="tufts", season="grass",
       field={"tones": ["green_0", "green_1", "brown_1", "green_2"], "cell": 8, "octaves": 2, "contrast": 1.2, "bias": 0.0},
       details=[("leaves", ["brown_2", "gold_1", "rust"], 2, 6), ("pebbles", ["shade_2", "shade_3"], 0, 2)]),
    _t("grass_dry", flammable=0.8, footstep="grass", buildable=True, edge="tufts", season="grass",
       field={"tones": ["gold_1", "green_2", "gold_2"], "cell": 8, "octaves": 2, "contrast": 1.1, "bias": 0.0},
       details=[("tufts", ["gold_1", "gold_3"], 2, 6), ("specks", ["brown_2"], 0, 3)]),
    _t("moor_heather", flammable=0.7, footstep="grass", buildable=True, edge="tufts", season="grass",
       field={"tones": ["green_0", "green_1", "brown_1", "green_2"], "cell": 8, "octaves": 2, "contrast": 1.2, "bias": 0.0},
       details=[("heather", ["void_1", "void_2", "void_3"], 3, 7)]),
    _t("grass_lush", footstep="grass", buildable=True, edge="tufts", season="grass",
       field={"tones": ["green_2", "green_3", "green_4"], "cell": 8, "octaves": 2, "contrast": 1.1, "bias": 0.0},
       details=[("tufts", ["green_2", "green_5"], 2, 6)]),
    _t("meadow", flammable=0.5, footstep="grass", buildable=True, edge="tufts", season="grass",
       field={"tones": ["green_2", "green_3", "green_4"], "cell": 8, "octaves": 2, "contrast": 1.1, "bias": 0.05},
       details=[("tufts", ["green_2", "green_5"], 1, 3),
                ("flowers", ["gold_3", "red_3", "linen_3", "cool_4", "void_3"], 3, 8)]),
    _t("snow", move_cost=1.3, footstep="snow", buildable=True, edge="drifts", snow=False,
       field={"tones": ["cool_4", "cool_5", "cool_6"], "cell": 8, "octaves": 2, "contrast": 1.0, "bias": 0.1},
       details=[("specks", ["cool_3"], 0, 3), ("drift", ["cool_4", "cool_6"], 0, 2)]),
    _t("ice", footstep="snow", edge="drifts", snow=False,
       field={"tones": ["cool_3", "cool_4", "cool_5"], "cell": 16, "octaves": 2, "contrast": 1.0, "bias": 0.0},
       details=[("glints", ["cool_6"], 1, 4), ("cracklines", ["cool_2"], 0, 2)]),
    _t("rock", footstep="gravel", edge="chips",
       field={"tones": ["shade_2", "shade_3", "shade_4"], "cell": 8, "octaves": 2, "contrast": 1.2, "bias": 0.05},
       details=[("pebbles", ["shade_2", "shade_5"], 1, 4), ("cracklines", ["shade_1"], 0, 2)]),
    _t("cliff", solid=True, footstep="stone", edge="chips",
       field={"tones": ["shade_1", "shade_2", "shade_3"], "cell": 8, "octaves": 2, "contrast": 1.1, "bias": 0.0},
       pattern="strata", details=[("specks", ["shade_4"], 1, 4), ("cracklines", ["outline"], 0, 2)]),
    _t("road_dirt", move_cost=0.8, footstep="dirt", edge="ripples",
       field={"tones": ["brown_2", "brown_3", "brown_4"], "cell": 8, "octaves": 2, "contrast": 0.9, "bias": 0.05},
       details=[("pebbles", ["brown_1", "linen_1"], 1, 4), ("specks", ["brown_1"], 1, 4)]),
    _t("road_cobble", move_cost=0.8, footstep="stone", edge="chips",
       field={"tones": ["shade_3", "shade_4", "shade_5"], "cell": 4, "octaves": 1, "contrast": 1.0, "bias": 0.0},
       pattern="cobbles", details=[("tufts", ["green_2", "green_3"], 0, 2)]),
]

TERRAIN_IDS = [t["id"] for t in TERRAINS]
BLEND_PRIORITY = list(TERRAIN_IDS)                   # index = priority (0 = lowest)
ANIMATED = sorted(ANIM_FPS)

# ------------------------------------------------------------------------------------------- seasons
# One tone index -> one tone index (palette names). Applied to the canonical (summer) art. Tables:
#   grass:     seasonal terrains (Step 07 req 5 list) and grass-like props (tall grass, reeds, herbs)
#   foliage:   deciduous leaves / canopies / bushes / flowers' leaves
#   evergreen: pine needles (green all year, snow-laden in winter)
#   snow:      winter partial remap of the light tones toward the snow ramp, for every non-seasonal terrain with
#              snow=True (not water, lava, void; snow + ice are already white). Seasonal terrains carry their snow
#              cover in their own winter row. Tables are never composed: each tone is remapped at most once.
SEASON_REMAP = {
    "grass": {
        "spring": {"green_1": "green_2", "green_2": "green_3", "green_3": "green_4", "green_4": "green_5",
                   "gold_1": "green_2", "gold_2": "green_4"},
        "summer": {},
        "autumn": {"green_0": "brown_0", "green_2": "gold_1", "green_3": "gold_2", "green_4": "gold_3",
                   "green_5": "gold_4", "void_2": "red_1", "void_3": "red_2"},
        "winter": {"green_0": "shade_1", "green_1": "shade_2", "green_2": "frost_moss", "green_3": "cool_5",
                   "green_4": "cool_6", "green_5": "cool_6", "gold_1": "frost_moss", "gold_2": "cool_5",
                   "gold_3": "cool_6", "red_3": "cool_4", "cool_4": "cool_5", "void_2": "shade_3",
                   "void_3": "shade_4", "rust": "brown_1", "brown_3": "cool_5", "brown_4": "cool_6"},
    },
    "foliage": {
        "spring": {"green_1": "green_2", "green_2": "green_3", "green_3": "green_4", "green_4": "green_5"},
        "summer": {},
        "autumn": {"green_0": "brown_0", "green_1": "brown_1", "green_2": "rust", "green_3": "fire_2",
                   "green_4": "gold_3", "green_5": "gold_4"},
        "winter": {"green_0": "shade_2", "green_1": "shade_3", "green_2": "frost_moss", "green_3": "shade_4",
                   "green_4": "cool_5", "green_5": "cool_6"},
    },
    "evergreen": {
        "spring": {}, "summer": {}, "autumn": {},
        "winter": {"green_2": "frost_moss", "green_3": "cool_5", "green_4": "cool_6", "green_5": "cool_6"},
    },
    "snow": {
        "spring": {}, "summer": {}, "autumn": {},
        "winter": {"brown_3": "cool_5", "brown_4": "cool_6", "sand_0": "cool_5", "sand_1": "cool_6",
                   "linen_1": "cool_4", "linen_2": "cool_5", "linen_3": "cool_6", "shade_4": "cool_5",
                   "shade_5": "cool_6", "gold_2": "cool_5", "gold_3": "cool_6", "frost_moss": "cool_4",
                   "green_2": "frost_moss", "green_3": "cool_5", "green_4": "cool_6"},
    },
}


def check_config() -> list[str]:
    """Static sanity of this file (run by tile_checks)."""
    errs = []
    if abs(sum(VARIANT_WEIGHTS) - 1.0) > 1e-9 or len(VARIANT_WEIGHTS) != VARIANTS:
        errs.append("VARIANT_WEIGHTS must have VARIANTS entries summing to 1")
    if len(set(TERRAIN_IDS)) != len(TERRAIN_IDS):
        errs.append("duplicate terrain id")
    for t in TERRAINS:
        if t["footstep"] not in FOOTSTEPS:
            errs.append(f"{t['id']}: footstep '{t['footstep']}' not in {FOOTSTEPS}")
        if t["harvestable"] not in HARVEST_TAGS:
            errs.append(f"{t['id']}: harvestable '{t['harvestable']}' not a known tag")
        if t["edge"] not in EDGE_STYLES:
            errs.append(f"{t['id']}: unknown edge style '{t['edge']}'")
        if t["season"] not in (None, "grass"):
            errs.append(f"{t['id']}: season table must be 'grass' or None")
    for name in FOAM["neighbours"] + [FOAM["on"]]:
        if name not in TERRAIN_IDS:
            errs.append(f"FOAM: unknown terrain '{name}'")
    return errs
