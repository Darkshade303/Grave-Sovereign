"""Art sets `structures_<culture>` (imperial, peasant, frontier, bandit, crypt, cathedral), `furniture` and
`props_outdoor` (Step 09). Built with `python tools/art/build.py --set structures`.

Keys (docs/systems/structures.md):
  prop/<c>_wall_m<0..15>/base        top-view wall cell, bits N1 E2 S4 W8 = wall-like neighbours   (category prop)
  prop/<c>_face_m<0..7>/base         facade wall cell (south side visible), bits N1 E2 W4
  prop/<c>_win_face|win_face_lit|win_h|win_v/base   windows (lit = night variant for Step 12)
  prop/<c>_foundation/base           stone plinth (walkable)
  prop/<piece>_ruin|_burnt/base      state pieces (operations on the base piece; separate props)
  structure/<c>_door/<face|h|v>_<0|1|2|locked>   door leaf frames, drawn by bld per frame (origin bottom-left)
  structure/<c>_chimney/base         chimney (composited into roofs; kit sheet)
  structure/<def id>/roof[_m]        pre-composed roof per structures.json row (+ _m: mirrored footprint, rows
                                     with mirror: true); origin = footprint bottom-left
  tile/<c>_<floor>/base_<0|1>        floor terrains (+ _ruin, _burnt); appended to the terrain registry at runtime
  prop/<name>/base (+ _ruin, _burnt) furniture / outdoor props (origin = base point, bottom centre of the footprint)
Every set's manifest carries tiles.kind "structures" with props / floors / roofs / doors metadata.
"""
from __future__ import annotations

import sys
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent.parent.parent))   # tools/ (structure_defs, core_ref)

import gen_structures as GS  # noqa: E402
import structure_defs as SD  # noqa: E402
from atlas import Frame  # noqa: E402
from canvas import Canvas  # noqa: E402

SAME_LAYOUT = False            # build.py: the sets of this module do not share keys (unlike season atlases)
TILES_VERSION = 1
FOOTSTEPS_EXTRA = ["wood", "cloth"]

CULTURE_SETS = [f"structures_{c}" for c in SD.CULTURES]
SETS = ([{"name": n, "group": n, "preload": True, "version": 1, "tint_slots": []} for n in CULTURE_SETS]
        + [{"name": "furniture", "group": "furniture", "preload": True, "version": 1, "tint_slots": []},
           {"name": "props_outdoor", "group": "props_outdoor", "preload": True, "version": 1, "tint_slots": []}])

BROWN = ["brown_0", "brown_1", "brown_2", "brown_3"]
DIRT = ["brown_0", "brown_1", "brown_2", "sand_0"]
STONE = ["shade_2", "shade_3", "shade_4", "shade_5"]

# per culture: material ramps / textures (gen_structures.TEXTURES), floors (texture, ramp, footstep, flammable)
KITS = {
    "peasant": {"cap": "grain", "cap_ramp": ["brown_1", "brown_2", "brown_3", "brown_4"], "face": "logs",
                "face_ramp": BROWN, "trim_ramp": ["brown_0", "brown_1", "brown_3", "brown_4"], "door_ramp": BROWN,
                "chimney_ramp": STONE, "flammable": 0.8,
                "floors": {"floor_a": ("planks", BROWN, "wood", 0.6), "floor_b": ("dirt", DIRT, "dirt", 0.0)}},
    "imperial": {"cap": "slab", "cap_ramp": ["shade_3", "shade_4", "shade_5", "linen_3"], "face": "blocks",
                 "face_ramp": STONE, "trim_ramp": BROWN, "door_ramp": BROWN, "band": 10,
                 "chimney_ramp": ["red_0", "red_1", "red_2", "red_3"], "flammable": 0.2,
                 "floors": {"floor_a": ("flag", STONE, "stone", 0.0),
                            "floor_b": ("planks", ["brown_1", "brown_2", "brown_3", "brown_4"], "wood", 0.6)}},
    "frontier": {"cap": "grain", "cap_ramp": ["outline", "brown_0", "brown_1", "brown_2"], "face": "stakes",
                 "face_ramp": ["outline", "brown_0", "brown_1", "brown_2"], "trim_ramp": BROWN, "door_ramp": BROWN,
                 "chimney_ramp": STONE, "flammable": 0.8,
                 "floors": {"floor_a": ("planks", ["outline", "brown_0", "brown_1", "brown_2"], "wood", 0.6),
                            "floor_b": ("dirt", DIRT, "dirt", 0.0)}},
    "bandit": {"cap": "canvas", "cap_ramp": ["linen_0", "linen_1", "linen_2", "linen_3"], "face": "canvas",
               "face_ramp": ["brown_1", "linen_0", "linen_1", "linen_2"], "trim_ramp": BROWN,
               "door_ramp": ["brown_1", "linen_0", "linen_1", "linen_2"], "chimney_ramp": STONE, "flammable": 0.9,
               "floors": {"floor_a": ("dirt", DIRT, "dirt", 0.0),
                          "floor_b": ("rug", ["red_0", "red_1", "red_2", "gold_2"], "cloth", 0.7)}},
    "crypt": {"cap": "rubble", "cap_ramp": ["outline", "shade_1", "shade_2", "shade_3"], "face": "rubble",
              "face_ramp": ["outline", "shade_1", "shade_2", "shade_3"], "trim_ramp": ["shade_1", "shade_2", "shade_3", "shade_4"],
              "door_ramp": ["outline", "shade_1", "shade_2", "shade_3"], "chimney_ramp": STONE, "flammable": 0.0,
              "floors": {"floor_a": ("flag", ["outline", "shade_1", "shade_2", "shade_3"], "stone", 0.0),
                         "floor_b": ("dirt", ["shade_1", "shade_2", "linen_0", "linen_1"], "bone", 0.0)}},
    "cathedral": {"cap": "slab", "cap_ramp": ["shade_4", "shade_5", "linen_2", "linen_3"], "face": "blocks",
                  "face_ramp": ["shade_3", "shade_5", "linen_2", "linen_3"], "trim_ramp": ["gold_0", "gold_1", "gold_2", "gold_3"],
                  "door_ramp": BROWN, "band": 7, "chimney_ramp": STONE, "flammable": 0.1,
                  "floors": {"floor_a": ("checker", ["shade_3", "shade_4", "linen_2", "linen_3"], "stone", 0.0),
                             "floor_b": ("flag", STONE, "stone", 0.0)}},
}

ROOFS = {
    "thatch": {"pattern": "thatch", "ramp": ["brown_1", "gold_0", "gold_1", "gold_2"], "pitch": 1.2, "flammable": 1.0},
    "clay_tile": {"pattern": "tile", "ramp": ["red_0", "red_1", "red_2", "red_3"], "pitch": 1.0, "flammable": 0.1},
    "slate": {"pattern": "slate", "ramp": ["shade_1", "shade_2", "shade_3", "shade_4"], "pitch": 1.0, "flammable": 0.0},
    "shingle": {"pattern": "shingle", "ramp": BROWN, "pitch": 1.0, "flammable": 0.8},
    "canvas": {"pattern": "canvas", "ramp": ["linen_0", "linen_1", "linen_2", "linen_3"], "pitch": 0.8, "flammable": 0.9},
    "slate_dark": {"pattern": "slate", "ramp": ["outline", "shade_1", "shade_2", "shade_3"], "pitch": 1.0, "flammable": 0.0},
    "slate_blue": {"pattern": "slate", "ramp": ["cool_0", "cool_1", "cool_2", "cool_3"], "pitch": 1.2, "flammable": 0.0},
}


def F(pid, kind, footprint, size_h, *, solid=True, walkable=False, flammable=0.5, states=True, **kw):
    d = {"id": pid, "kind": kind, "footprint": list(footprint), "size": size_h, "solid": solid and not walkable,
         "walkable": walkable, "flammable": flammable, "states": states}
    d.update(kw)
    return d


FURNITURE = [
    F("bed", "bed", (1, 2), 32, flammable=0.7, cloth=["red_0", "red_1", "red_2", "red_3"]),
    F("bedroll", "bedroll", (1, 2), 28, walkable=True, flammable=0.8, cloth=["green_0", "green_1", "green_2", "green_3"]),
    F("table", "table", (1, 1), 16),
    F("table_long", "table", (2, 1), 16, items=True),
    F("chair", "chair", (1, 1), 18, solid=False, walkable=True),
    F("bench", "bench", (2, 1), 12, solid=False, walkable=True),
    F("barrel", "barrel", (1, 1), 16),
    F("crate", "crate", (1, 1), 16),
    F("shelf", "shelf", (1, 1), 26),
    F("bookshelf", "bookshelf", (1, 1), 28, flammable=0.8),
    F("forge", "forge", (2, 1), 24, flammable=0.0),
    F("anvil", "anvil", (1, 1), 14, flammable=0.0),
    F("alchemy_table", "alchemy_table", (2, 1), 22),
    F("altar", "altar", (2, 1), 22, flammable=0.0, cloth=["red_0", "red_1", "red_2", "red_3"]),
    F("cauldron", "cauldron", (1, 1), 16, flammable=0.0),
    F("stove", "stove", (1, 1), 24, flammable=0.0),
    F("counter", "counter", (2, 1), 16),
    F("notice_board", "notice_board", (1, 1), 24),
    F("notice_board_empty", "notice_board", (1, 1), 24, fill=0),         # Step 56: the guild board's fill states
    F("notice_board_few", "notice_board", (1, 1), 24, fill=1),
    F("guild_banner", "guild_banner", (1, 1), 32, cloth=["cool_0", "cool_1", "cool_2", "cool_3"]),
    F("roster_wall", "roster_wall", (1, 1), 26),
    F("vault_chest", "vault_chest", (1, 1), 16, flammable=0.2),
    F("training_dummy", "training_dummy", (1, 1), 26, flammable=0.9, cloth=["brown_0", "brown_1", "brown_2", "brown_3"]),
    F("arena_mat", "arena_mat", (1, 1), 12, walkable=True, flammable=0.0),
    F("cell_bars", "cell_bars", (1, 1), 24, flammable=0.0),
    F("weapon_rack", "weapon_rack", (1, 1), 22),
    F("shackles", "shackles", (1, 1), 8, walkable=True, flammable=0.0),
    F("tool_rack", "tool_rack", (1, 1), 22),
    F("rug", "rug", (2, 1), 16, walkable=True, flammable=0.9, cloth=["red_0", "red_1", "red_2", "red_3"]),
    F("candle_stand", "candle_stand", (1, 1), 20, flammable=0.0),
    F("sarcophagus", "sarcophagus", (2, 1), 18, flammable=0.0),
]

OUTDOOR = [
    F("well", "well", (2, 2), 36, flammable=0.1),
    F("stall", "stall", (2, 1), 34, flammable=0.8),
    F("signpost", "signpost", (1, 1), 24),
    F("fence_h", "fence_h", (1, 1), 14, flammable=0.7),
    F("fence_v", "fence_v", (1, 1), 16, flammable=0.7),
    F("torch_pole", "torch_pole", (1, 1), 28),
    F("lamppost", "lamppost", (1, 1), 34, flammable=0.0),
    F("haystack", "haystack", (2, 1), 20, flammable=1.0),
    F("grave_plot", "grave_plot", (1, 1), 18, solid=False, walkable=True, flammable=0.1),
    F("saint_statue", "saint_statue", (1, 1), 34, flammable=0.0),
    F("banner", "banner", (1, 1), 32, cloth=["red_0", "red_1", "red_2", "red_3"]),
    F("banner_holy", "banner", (1, 1), 32, cloth=["linen_0", "linen_1", "linen_2", "linen_3"]),
    F("banner_commoners", "banner", (1, 1), 32, cloth=["green_0", "green_1", "green_2", "green_3"]),
    F("banner_outlaws", "banner", (1, 1), 32, cloth=["shade_1", "shade_2", "shade_3", "shade_4"]),
    F("scaffold", "scaffold", (1, 1), 30, flammable=0.9, states=False),
    F("stairs_down", "stairs_down", (1, 1), 16, walkable=True, flammable=0.0),
    F("gallows_frame", "gallows", (3, 1), 48, flammable=0.7),
    F("headsman_block", "block", (1, 1), 14, flammable=0.5),
    F("axe_stump", "axe_stump", (1, 1), 22, flammable=0.5),
    F("log_pile", "log_pile", (2, 1), 20, flammable=0.9),
    F("ore_pile", "ore_pile", (2, 1), 18, flammable=0.0),
    F("ore_seam", "ore_seam", (1, 1), 22, flammable=0.0),
]
OUTDOOR += [F(f"rubble_stone_{i}", "rubble", (1, 1), 10, walkable=True, flammable=0.0, states=False, material="stone",
              count=c) for i, c in enumerate([4, 6, 8], 1)]
OUTDOOR += [F(f"rubble_wood_{i}", "rubble", (1, 1), 10, walkable=True, flammable=0.4, states=False, material="wood",
              count=c) for i, c in enumerate([4, 6], 1)]
OUTDOOR += [F(f"beam_burnt_{i}", "beam", (1, 1), 12, walkable=True, flammable=0.0, states=False, variant=i)
            for i in (1, 2)]
OUTDOOR += [F("doorway_closed", "doorway", (1, 1), 8, solid=True, flammable=0.0, states=False),
            F("doorway_open", "doorway", (1, 1), 8, solid=False, walkable=True, flammable=0.0, states=False)]


# ------------------------------------------------------------------------------------------- metadata

def _pmeta(family, culture, solid, flammable, footprint=(1, 1), state="base", base_of=""):
    return {"family": family, "culture": culture, "footprint": list(footprint), "solid": bool(solid),
            "walkable": not solid, "flammable": float(flammable), "state": state, "base_of": base_of,
            "states": ["base"], "above": False, "frames": 1, "fps": 0}


def wall_piece_names(c: str) -> list[tuple[str, str]]:
    """(name, family) of every base wall piece of a culture."""
    out = [(f"{c}_wall_m{m}", "wall") for m in range(16)] + [(f"{c}_face_m{m}", "wall") for m in range(8)]
    out += [(f"{c}_win_face", "window"), (f"{c}_win_h", "window"), (f"{c}_win_v", "window")]
    return out


# ------------------------------------------------------------------------------------------- build

def _full(a: np.ndarray) -> Canvas:
    return Canvas(GS.T, GS.T, a.astype(np.uint8))


def culture_set(c: str, pal, seed_fn, rows: list[dict]) -> dict:
    cfg = KITS[c]
    kit = GS.Kit(c, cfg, pal, seed_fn)
    frames: list[Frame] = []
    props: dict[str, dict] = {}
    flam = cfg["flammable"]
    pieces: dict[str, np.ndarray] = {}
    for m in range(16):
        pieces[f"{c}_wall_m{m}"] = kit.cap_piece(bool(m & 1), bool(m & 2), bool(m & 4), bool(m & 8))
    for m in range(8):
        pieces[f"{c}_face_m{m}"] = kit.face_piece(bool(m & 1), bool(m & 2), bool(m & 4))
    pieces[f"{c}_win_face"] = kit.window_face(False)
    pieces[f"{c}_win_h"] = kit.window_top(False)
    pieces[f"{c}_win_v"] = kit.window_top(True)
    for name, fam in wall_piece_names(c):
        base = pieces[name]
        frames.append(Frame(f"prop/{name}/base", _full(base), 8, 16))
        props[name] = _pmeta(fam, c, True, flam)
        face = "_face" in name
        r1 = GS.rng_of(seed_fn, f"prop/{name}_ruin")
        ruin = GS.op_ruin_face(base, pal, r1) if face else GS.op_ruin_cap(base, pal, r1)
        frames.append(Frame(f"prop/{name}_ruin/base", _full(ruin), 8, 16))
        props[f"{name}_ruin"] = _pmeta(fam, c, True, flam * 0.5, state="ruin", base_of=name)
        burnt = GS.op_burn(base, pal, GS.rng_of(seed_fn, f"prop/{name}_burnt"), face)
        frames.append(Frame(f"prop/{name}_burnt/base", _full(burnt), 8, 16))
        props[f"{name}_burnt"] = _pmeta(fam, c, True, 0.0, state="burnt", base_of=name)
    frames.append(Frame(f"prop/{c}_win_face_lit/base", _full(kit.window_face(True)), 8, 16))
    props[f"{c}_win_face_lit"] = _pmeta("window", c, True, flam, base_of=f"{c}_win_face")
    frames.append(Frame(f"prop/{c}_foundation/base", _full(kit.foundation()), 8, 16))
    props[f"{c}_foundation"] = _pmeta("foundation", c, False, 0.0)
    # doors, chimney
    for k, a in sorted(kit.door_frames().items()):
        frames.append(Frame(f"structure/{c}_door/{k}", _full(a), 0, 16))
    ch = kit.chimney()
    chf = Canvas.new(16, 16)
    chf.px[1:16, 3:13] = ch.px
    frames.append(Frame(f"structure/{c}_chimney/base", chf, 3, 16))
    # floors (+ states)
    floors: dict[str, dict] = {}
    for fk, (tex, ramp, step, fl) in sorted(cfg["floors"].items()):
        name = f"{c}_{fk}"
        tiles = GS.floor_tiles(tex, ramp, pal, seed_fn, name)
        for st in ("", "_ruin", "_burnt"):
            for v, a in enumerate(tiles):
                rng = GS.rng_of(seed_fn, f"tile/{name}{st}/base_{v}")
                img = a if st == "" else (GS.floor_ruin(a, pal, rng) if st == "_ruin" else GS.floor_burnt(a, pal, rng))
                frames.append(Frame(f"tile/{name}{st}/base_{v}", _full(img), 0, 0))
            floors[name + st] = {"culture": c, "variants": 2, "weights": [1, 1], "interior": True, "solid": False,
                                 "buildable": False, "move_cost": 1.0, "footstep": "ash" if st == "_burnt" else step,
                                 "flammable": 0.0 if st else float(fl), "state": st[1:] or "base",
                                 "base_of": name if st else ""}
    # roofs of this culture's definitions
    for row in rows:
        if row.get("culture") != c or row.get("roof_id", "none") == "none":
            continue
        style = ROOFS.get(row["roof_id"])
        if style is None:
            continue                      # validate_data reports the unknown roof_id
        for sfx, mir in (("", False), ("_m", True)):
            if mir and not row.get("mirror"):
                continue
            rcv, ox, oy = GS.roof_canvas(row, style, pal, GS.rng_of(seed_fn, f"structure/{row['id']}/roof"),
                                         ch if row.get("chimney") else None, mir)
            frames.append(Frame(f"structure/{row['id']}/roof{sfx}", rcv, ox, oy))
    tiles = {"kind": "structures", "version": TILES_VERSION, "culture": c,
             "origin": "props: base point = bottom centre of the footprint; structure/*: footprint bottom-left",
             "props": props, "floors": floors, "roofs": ROOFS,
             "doors": {f"{c}_door": {"styles": ["face", "h", "v"], "frames": ["0", "1", "2", "locked"]}}}
    return {"frames": frames, "tiles": tiles}


def prop_set(defs: list[dict], family: str, pal, seed_fn) -> dict:
    frames: list[Frame] = []
    props: dict[str, dict] = {}
    for d in defs:
        rng = GS.rng_of(seed_fn, f"prop/{d['id']}")
        raw = GS.draw_prop(d, pal, rng)
        cv, ox, oy = GS.finish_prop(raw, pal)
        frames.append(Frame(f"prop/{d['id']}/base", cv, ox, oy))
        fam = family if d["kind"] not in ("rubble", "beam", "doorway") else d["kind"]
        props[d["id"]] = _pmeta(fam, "", d["solid"], d["flammable"], d["footprint"])
        if d["kind"] == "stall":
            # the awning is drawn again over the characters, so a person behind the stall is behind it
            px = cv.px.copy()
            px[oy - 23:] = 255          # canvas.TRANSPARENT (0 is a colour)
            frames.append(Frame(f"prop/{d['id']}/above", Canvas(cv.w, cv.h, px), ox, oy))
            props[d["id"]]["above"] = True
            props[d["id"]]["above_offset"] = [0, 0]
        if not d["states"]:
            continue
        r1 = GS.rng_of(seed_fn, f"prop/{d['id']}_ruin")
        cv, ox, oy = GS.finish_prop(GS.prop_ruin(raw, r1), pal)
        frames.append(Frame(f"prop/{d['id']}_ruin/base", cv, ox, oy))
        props[f"{d['id']}_ruin"] = _pmeta(fam, "", d["solid"], d["flammable"] * 0.5, d["footprint"], "ruin", d["id"])
        r2 = GS.rng_of(seed_fn, f"prop/{d['id']}_burnt")
        cv, ox, oy = GS.finish_prop(GS.prop_burnt(raw, pal, r2), pal)
        frames.append(Frame(f"prop/{d['id']}_burnt/base", cv, ox, oy))
        props[f"{d['id']}_burnt"] = _pmeta(fam, "", d["solid"], 0.0, d["footprint"], "burnt", d["id"])
    tiles = {"kind": "structures", "version": TILES_VERSION, "culture": "",
             "origin": "props: base point = bottom centre of the footprint", "props": props, "floors": {},
             "roofs": {}, "doors": {}}
    return {"frames": frames, "tiles": tiles}


def build_sets(global_seed: int, pal, seed_fn) -> list[dict]:
    doc = SD.load() if SD.STRUCTURES_JSON.exists() else {"rows": []}
    rows = sorted([r for r in doc.get("rows", []) if isinstance(r, dict) and isinstance(r.get("id"), str)],
                  key=lambda r: r["id"])
    out = []
    for meta in SETS:
        n = meta["name"]
        if n.startswith("structures_"):
            o = culture_set(n[len("structures_"):], pal, seed_fn, rows)
        elif n == "furniture":
            o = prop_set(FURNITURE, "furniture", pal, seed_fn)
        else:
            o = prop_set(OUTDOOR, "outdoor", pal, seed_fn)
        out.append({"set": meta, "frames": o["frames"], "anims": [], "tiles": o["tiles"]})
    return out


def previews(built: list, pal, out_dir) -> None:
    import structures_preview
    structures_preview.write_previews(built, pal, out_dir)
