"""wardrobe.py - townspeople layers (Step 44 part B), rendered by the same rig into the lazy set `npc_wardrobe`.

- `outfit_wear_<garment>_<body>` (dye_a) + `..._trim` (dye_b): 8 garments x 3 bodies (slim, robust, elder).
- `outfit_npc_<overlay>`: culture trims and job overlays, one shape for every body, coloured per layer at run time.
- `headgear_kerchief`, `headgear_hat`, `headgear_mitre`; 4 more beards; `main_hand_hammer`, `main_hand_axe`, `off_hand_log` (Step 51b: woodcutters).
Hair, the other headgear and the weapons are the layers the hero already has. Which of these a person wears is data
(datafiles/data/wardrobe.json, tables in tools/npc/build_npc_data.py). Geometry rules: rig/render.py.
"""
from __future__ import annotations

from rig.creator import _band, _boots, _cuffs, _hem, _legs, _line, _poly, _rect, _skirt, _sleeves, _torso, _tpl, _vee
from rig.gear import _collar, _pauldrons, _rings, _seam

# the clips a townsperson can play; the layers have no frames for the hero-only ones (fishing, dodge ...)
CLIPS = ["idle", "walk", "attack_melee", "attack_ranged", "cast", "hurt", "death", "interact", "pickup", "kneel",
         "lying"]
BODIES = ("slim", "robust", "elder")
GARMENTS = ("rags", "tunic", "dress", "leathers", "robe", "coat", "mail", "plate")
OVERLAYS = ("patches", "apron", "tabard", "fur", "scarf", "toolbelt", "satchel", "surcoat")

# (shoulder half width, waist half width, hip half width, sleeve radius, leg radius)
SHAPE = {"slim": (3.0, 2.2, 2.6, 1.0, 1.0), "robust": (4.8, 4.0, 3.8, 1.6, 1.4), "elder": (3.2, 2.9, 3.1, 1.1, 1.0)}


def _hump():
    """The elder's rounded back: seen from the side it sticks out behind the shoulders."""
    return [{"name": "hump", "shape": "ellipse", "joint": "chest", "c": [-1.6, 2.2], "r": [2.4, 2.6], "z": 2,
             "group": "body", "dirs": ["right"]},
            {"name": "slope", "shape": "ellipse", "joint": "chest", "c": [0, 1.8], "r": [4.4, 1.6], "z": 2,
             "group": "body", "dirs": ["down", "up"]}]


def _garment(kind: str, body: str) -> tuple[list[dict], list[dict]]:
    sw, ww, hw, sleeve, leg = SHAPE[body]
    torso = _torso(sw, ww, hw) + (_hump() if body == "elder" else [])
    waist = ww * 2 + 2
    belt = _band("belt", "pelvis", -2, waist)
    if kind == "rags":
        teeth = [_rect("tear%d" % i, j, (dx, -3), (1, 3), "d", 3)
                 for i, (j, dx) in enumerate([("knee_r", -2), ("knee_r", 1), ("knee_l", -1)])]
        return (_legs(leg) + torso + _skirt("knee", hw, 0.2, -2) + _sleeves(sleeve, upper_only=True),
                [_line("rope", ("pelvis", -ww, -1), ("pelvis", ww, -2), "h"), _vee(3)] + teeth)
    if kind == "tunic":
        return (_legs(leg) + torso + _skirt("knee", hw, 0.6, -1) + _sleeves(sleeve),
                [belt, _vee()] + _cuffs() + _hem("knee", -1) + _boots())
    if kind == "dress":
        return (torso + _skirt("hem", hw, 1.4) + _sleeves(sleeve, sleeve + 0.2),
                [belt, _line("neckline", ("chest", -2, 1), ("chest", 2, 1), "h", dirs=["down"])] + _hem("hem"))
    if kind == "leathers":
        return (_legs(leg) + torso + _sleeves(sleeve, upper_only=True),
                [belt, _line("strap", ("chest", -sw, 0), ("pelvis", ww, -2), "l", dirs=["down", "up"]),
                 _band("chest_band", "chest", 2, sw * 2, "m")] + _cuffs("h") + _boots("l"))
    if kind == "robe":
        return (torso + _skirt("hem", hw, 0.3) + _sleeves(sleeve + 0.2, sleeve + 0.9) + [_collar(sw + 0.4, 1.2)],
                [belt, _band("sash_fall", "pelvis", -1, 2, "l", h=5), _vee(3)] + _cuffs() + _hem("hem"))
    if kind == "coat":
        front = [_poly("front_" + s, [("chest", x, 1), ("chest", x + 1, 1), ("pelvis", x + 1, 4), ("pelvis", x, 4)], z=3,
                       shade="flat", tone="l", dirs=["down"]) for s, x in (("l", -2), ("r", 1))]
        return (_legs(leg) + torso + _skirt("knee", hw, 1.2, 1) + _sleeves(sleeve + 0.1, sleeve + 0.4)
                + [_collar(sw + 0.6, 1.5)],
                front + [_collar(sw + 0.6, 0.7, 0.3), _band("sash", "pelvis", -3, waist, "h")] + _cuffs("h")
                + _hem("knee", 1) + _boots("l"))
    if kind == "mail":
        return (_legs(leg) + torso + _skirt("knee", hw, 0.4, -1) + _sleeves(sleeve + 0.3, sleeve + 0.1) + _rings(7),
                [belt, _collar(2.6, 0.8, 0.5)] + _cuffs() + _boots("l"))
    return (_legs(leg + 0.2) + torso + _skirt("knee", hw, 0.2, -2) + _sleeves(sleeve + 0.1, sleeve + 0.3)
            + _pauldrons(sleeve + 1.0, sleeve + 0.6) + [_seam("ridge", ("chest", 0, 1), ("pelvis", 0, -1))],
            [belt, _collar(2.6, 0.9, 0.3)] + _cuffs() + _boots("h"))


def _flat(name, pts, tone="m", z=4, **kw):
    return _poly(name, pts, z, shade="flat", tone=tone, **kw)


def _overlay_parts() -> dict[str, list[dict]]:
    side = ["right"]
    both = ["down", "up"]
    return {
        "patches": [_rect("p_chest", "chest", (-2, 2), (2, 2), "l", dirs=["down", "right"]),
                    _rect("p_back", "chest", (0, 3), (2, 2), "l", dirs=["up"]),
                    _rect("p_hip", "pelvis", (0, 1), (2, 2), "d")],
        "apron": [_flat("bib", [("chest", -2, 2), ("chest", 2, 2), ("pelvis", 2, -1), ("pelvis", -2, -1)], "l",
                        dirs=["down"]),
                  _flat("skirt", [("pelvis", -3, -1), ("pelvis", 3, -1), ("knee_l", 1, 1), ("knee_r", -1, 1)], "m",
                        dirs=["down"]),
                  _band("tie", "pelvis", -2, 7, "d", 5, dirs=both),
                  _flat("side", [("chest", 1, 2), ("chest", 3, 2), ("knee_r", 3, 1), ("knee_r", 1, 1)], "m", dirs=side)],
        "tabard": [_flat("front", [("chest", -1.5, 1), ("chest", 1.5, 1), ("pelvis", 1.5, 2), ("pelvis", -1.5, 2)], "m",
                         dirs=both),
                   _rect("emblem", "chest", (-1, 3), (2, 2), "h", 5, dirs=both),
                   _flat("side", [("chest", 0, 1), ("chest", 2, 1), ("pelvis", 2, 2), ("pelvis", 0, 2)], "m",
                         dirs=side)],
        "fur": [{"name": "ruff", "shape": "ellipse", "joint": "chest", "c": [0, 0.8], "r": [4.6, 1.5], "shade": "pillow",
                 "z": 4, "by_dir": {"right": {"c": [-1, 0.8], "r": [3.0, 1.5]}}},
                _band("tuft_r", "hand_r", -3, 3, "h", 5), _band("tuft_l", "hand_l", -3, 3, "l", 5)],
        "scarf": [_band("wrap", "chest", -1, 6, "l", 4, h=2),
                  _flat("tail", [("chest", 1, 1), ("chest", 3, 1), ("chest", 3, 5), ("chest", 2, 5)], "m",
                        dirs=["down"]),
                  _flat("tail_back", [("chest", -3, 0), ("chest", -1, 0), ("pelvis", -3, 0), ("pelvis", -5, 0)], "m",
                        dirs=side)],
        "toolbelt": [_band("belt", "pelvis", -1, 8, "m", 4),
                     _rect("pouch", "pelvis", (2, 0), (2, 3), "l", 5, dirs=["down", "right"]),
                     _rect("tool", "pelvis", (-4, 0), (1, 4), "h", 5, dirs=["down", "right"]),
                     _rect("pouch_back", "pelvis", (-3, 0), (3, 2), "l", 5, dirs=["up"])],
        "satchel": [_line("strap", ("chest", -3, 0), ("pelvis", 3, 0), "d", 4, dirs=both),
                    _rect("bag", "pelvis", (2, -1), (4, 4), "m", 5, dirs=["down"]),
                    _rect("bag_back", "pelvis", (-6, -1), (4, 4), "m", 5, dirs=["up"]),
                    _line("strap_side", ("chest", 1, 0), ("pelvis", -2, 0), "d", 4, dirs=side),
                    _rect("bag_side", "pelvis", (-4, -1), (4, 4), "m", 5, dirs=side)],
        "surcoat": [_flat("front", [("chest", -3, 0), ("chest", 3, 0), ("pelvis", 3, 5), ("pelvis", -3, 5)], "m",
                          dirs=both),
                    _rect("cross_v", "chest", (-1, 1), (2, 6), "h", 5, dirs=both),
                    _rect("cross_h", "chest", (-3, 3), (6, 2), "h", 5, dirs=both),
                    _flat("side", [("chest", -1, 0), ("chest", 2, 0), ("pelvis", 2, 5), ("pelvis", -1, 5)], "m",
                          dirs=side),
                    _band("belt", "pelvis", -1, 6, "d", 6)],
    }


def _layer(lid, slot, parts, tint="dye_a", sub=0, **kw):
    d = {"id": lid, "slot": slot, "sub": sub, "tint": tint, "clips": list(CLIPS), "despeckle": True, "parts": parts}
    d.update(kw)
    return d


def _hat(lid, rows, at, hides_hair="partial"):
    part = {"name": "hat", "shape": "template", "joint": "head", "rows": rows["down"], "at": list(at), "rotate": True,
            "z": 1, "by_dir": {d: {"rows": r} for d, r in rows.items()}}
    return _layer("headgear_" + lid, "headgear", [part], hides=[], hides_hair=hides_hair)


def _headgear() -> list[dict]:
    return [
        _hat("kerchief", {
            "down": ["..hllm..", ".hllmmm.", "llmmmmmd", "l,,,,,,d", "m,,,,,,d"],
            "up": ["..hllm..", ".hllmmm.", "llmmmmmd", "lmmmmmdd", ".mmmmdd.", "...md...", "...dd..."],
            "right": ["..hllm..", ".hllmmm.", "llmmmmmd", "mm,,,,,.", "md,,,,,.", "d.......", "........"]}, (4, 4)),
        _hat("hat", {
            "down": ["...hllm...", "..hllmmd..", "..dddddd..", "hhllllmmmd", ".dddddddd."],
            "up": ["...hllm...", "..hllmmd..", "..dddddd..", "hhllllmmmd", ".dddddddd."],
            "right": ["...hllm...", "..hllmmd..", "..dddddd..", "hhllllmmmd", ".dddddddd."]}, (5, 5)),
        _hat("mitre", {
            "down": ["...hl...", "..hhll..", "..hhll..", ".hlhhmm.", ".hhhhmm.", ".dddddd."],
            "up": ["...hl...", "..hhll..", "..hlmm..", ".hllmmm.", ".hllmmm.", ".dddddd."],
            "right": ["....hl..", "...hhl..", "..hhll..", ".hllhhm.", ".hlllmm.", ".dddddd."]}, (4, 7)),
    ]


def _beards() -> list[dict]:
    blank = ["........"] * 5
    rows = {
        "goatee": {"down": ["...mm...", "...ll...", "...dd...", "........"],
                   "right": ["......m.", ".....ll.", "......d.", "........"]},
        "moustache": {"down": ["..mllm..", ".d....d.", "........", "........"],
                      "right": ["....mll.", "....d...", "........", "........"]},
        "long": {"down": [".m....m.", ".mlddlm.", ".mllllm.", "..mllm..", "..mllm..", "...ll...", "...dd..."],
                 "right": ["..dm..m.", "..mllmm.", "...mlll.", "....mll.", "....mm..", ".....m..", "........"]},
        "braided": {"down": [".m....m.", ".mmddmm.", "..mllm..", "...ld...", "...ml...", "...ld...", "...mm..."],
                    "right": ["..dm..m.", "..mllmm.", "....mll.", "....ld..", "....ml..", "....ld..", "........"]},
    }
    out = []
    for name, r in rows.items():
        full = {"down": blank + r["down"], "up": blank + [".m....d.", "........"], "right": blank + r["right"]}
        out.append(_layer("hair_beard_" + name, "hair", _tpl(full), "hair", 1))
    return out


def _hammer() -> dict:
    parts = [_line("haft", ("hand_r", 0, 2), ("hand_r", 0, -5), "d", 1),
             _rect("head", "hand_r", (-3, -8), (6, 3), "l", 2, shade="cyl")]
    return _layer("main_hand_hammer", "main_hand", parts)


def _axe() -> dict:
    """Woodcutters and foresters: a felling axe in the right hand (the swing is the existing attack_melee clip)."""
    parts = [_line("haft", ("hand_r", 0, 2), ("hand_r", 0, -8), "d", 1),
             _rect("blade", "hand_r", (-1, -9), (4, 4), "l", 2, shade="cyl"),
             _rect("edge", "hand_r", (3, -9), (1, 4), "h", 2)]
    return _layer("main_hand_axe", "main_hand", parts)


def _log() -> dict:
    """A log carried on the shoulder, held by the left hand: switched on while a woodcutter hauls timber to the yard store (off_hand slot).
    Side views: the log lies along the shoulder; front and back: its end, a ring, shows beside the neck."""
    side = ["left", "right"]
    end = ["down", "up"]
    parts = [_rect("log", "shoulder_l", (-8, -6), (15, 4), "m", 3, shade="cyl", dirs=side),
             _rect("cut", "shoulder_l", (-8, -6), (2, 4), "h", 3, dirs=side),
             _rect("bark", "shoulder_l", (-4, -6), (9, 1), "d", 3, dirs=side),
             _rect("end", "shoulder_l", (-3, -7), (5, 5), "m", 3, shade="cyl", dirs=end),
             _rect("ring", "shoulder_l", (-2, -6), (3, 3), "h", 3, dirs=end),
             _line("grip", ("hand_l", 0, 0), ("shoulder_l", 0, -2), "d", 3)]
    return _layer("off_hand_log", "off_hand", parts)


def _pick() -> dict:
    """Miners: a pickaxe in the right hand (the swing is the existing attack_melee clip)."""
    parts = [_line("haft", ("hand_r", 0, 2), ("hand_r", 0, -8), "d", 1),
             _rect("head", "hand_r", (-4, -9), (9, 2), "l", 2, shade="cyl"),
             _rect("tip_l", "hand_r", (-5, -8), (1, 2), "h", 2), _rect("tip_r", "hand_r", (4, -8), (1, 2), "h", 2)]
    return _layer("main_hand_pickaxe", "main_hand", parts)


def _ore() -> dict:
    """An ore basket carried across both hands (off_hand slot): switched on while a miner hauls ore to the yard store."""
    parts = [_rect("basket", "hand_l", (-5, -4), (10, 4), "m", 3, shade="cyl"),
             _rect("rim", "hand_l", (-5, -4), (10, 1), "d", 3),
             _rect("lump_a", "hand_l", (-3, -6), (3, 2), "h", 3), _rect("lump_b", "hand_l", (1, -6), (3, 2), "l", 3)]
    return _layer("off_hand_ore", "off_hand", parts)


def _scythe() -> dict:
    """Farmers: a scythe in the right hand (the swing is the existing attack_melee clip)."""
    parts = [_line("snath", ("hand_r", 0, 2), ("hand_r", 0, -9), "d", 1),
             _rect("blade", "hand_r", (-4, -11), (6, 2), "h", 2), _rect("blade_tip", "hand_r", (-5, -10), (1, 2), "h", 2)]
    return _layer("main_hand_scythe", "main_hand", parts)


def _sheaf() -> dict:
    """A bundle of cut grain carried across both hands (off_hand slot) from the field to the granary."""
    parts = [_rect("sheaf", "hand_l", (-5, -5), (10, 5), "h", 3, shade="cyl"),
             _rect("band", "hand_l", (-1, -5), (2, 5), "d", 3),
             _rect("ears_a", "hand_l", (-5, -7), (3, 2), "l", 3), _rect("ears_b", "hand_l", (2, -7), (3, 2), "l", 3)]
    return _layer("off_hand_sheaf", "off_hand", parts)


def _sack() -> dict:
    """A sack of grain or flour carried across both hands (off_hand slot): the miller's load."""
    parts = [_rect("sack", "hand_l", (-4, -6), (8, 6), "l", 3, shade="cyl"),
             _rect("neck", "hand_l", (-2, -8), (4, 2), "m", 3), _rect("tie", "hand_l", (-2, -7), (4, 1), "d", 3)]
    return _layer("off_hand_sack", "off_hand", parts)


def wardrobe_layers() -> list[dict]:
    out = []
    for kind in GARMENTS:
        for body in BODIES:
            base, trim = _garment(kind, body)
            lid = f"outfit_wear_{kind}_{body}"
            out.append(_layer(lid, "outfit", base, "dye_a"))
            out.append(_layer(lid + "_trim", "outfit", trim, "dye_b", 1, clip_to=lid, outline=False))
    parts = _overlay_parts()
    for i, name in enumerate(OVERLAYS):
        out.append(_layer("outfit_npc_" + name, "outfit", parts[name], "dye_b", 6 + i, outline=False))
    return out + _headgear() + _beards() + [_hammer(), _axe(), _log(), _pick(), _ore(), _scythe(), _sheaf(), _sack()]
