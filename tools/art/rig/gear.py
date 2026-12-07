"""gear.py - visible-equipment layer definitions (Step 33 part B), as Python dicts for the Step 14 rig renderer.

Layer id = <slot>_<style> (the `visual` block of an item names slot and style). Every layer is tint grey and is
coloured per item at run time. Outfits are two layers (`outfit_<class>_<silhouette>` dye_a + `..._trim` dye_b); legs,
gloves and boots recolour three small shared layers (`outfit_gear_legs` dye_b, `outfit_gear_hands` /
`outfit_gear_feet` dye_c). The hero's base layers stay in defs/hero_layers.json; all gear ships as one set,
`gear_layers`. Geometry rules: rig/render.py.
"""
from __future__ import annotations

NOT_HELD = ["fishing_cast", "fishing_wait", "fishing_reel", "gather_swing", "shackled_walk", "kneel", "lying"]
HELD = {"except": NOT_HELD}
SIDE_Z = {"down": 3, "up": 3, "right": 0}


# ------------------------------------------------------------------------------------------- small builders

def _cap(name, a, b, r, z, group=None, **kw):
    p = {"name": name, "shape": "capsule", "a": list(a), "b": list(b), "r": r, "shade": "cyl", "z": z}
    if group:
        p["group"] = group
    p.update(kw)
    return p


def _poly(name, pts, z=2, **kw):
    p = {"name": name, "shape": "poly", "pts": [list(q) for q in pts], "shade": "cyl", "z": z}
    p.update(kw)
    return p


def _rect(name, joint, xy, wh, tone="m", z=2, **kw):
    p = {"name": name, "shape": "rect", "joint": joint, "xy": list(xy), "wh": list(wh), "shade": "flat",
         "tone": tone, "z": z}
    p.update(kw)
    return p


def _line(name, a, b, tone="m", z=1, **kw):
    p = {"name": name, "shape": "line", "a": list(a), "b": list(b), "shade": "flat", "tone": tone, "z": z}
    p.update(kw)
    return p


def _tpl(name, joint, rows, at, z=2, **kw):
    p = {"name": name, "shape": "template", "joint": joint, "rows": rows, "at": list(at), "rotate": True, "z": z}
    p.update(kw)
    return p


def _layer(lid, slot, parts, tint="dye_a", sub=0, clips="*", **kw):
    d = {"id": lid, "slot": slot, "sub": sub, "tint": tint, "clips": clips, "despeckle": True, "parts": parts}
    d.update(kw)
    return d


# ------------------------------------------------------------------------------------------- outfits

def _torso(w):
    return _poly("torso", [("chest", -w, 0), ("chest", w, 0), ("pelvis", w - 1, 1), ("pelvis", -w + 1, 1)],
                 group="body", by_dir={"right": {"pts": [["chest", -2, 0], ["chest", 2, 0], ["pelvis", 2, 1],
                                                         ["pelvis", -2, 1]]}})


def _skirt(joint, flare, drop=0):
    """Skirt from the pelvis to the knees ('knee') or the hems ('hem')."""
    j = "knee" if joint == "knee" else "hem"
    out = [_poly("skirt", [("pelvis", -3, 0), ("pelvis", 3, 0), (j + "_l", flare, drop), (j + "_r", -flare, drop)],
                 group="body", dirs=["down", "up"])]
    for side in ("r", "l"):
        out.append(_poly("skirt_" + side, [("pelvis", -3, 0), ("pelvis", 2, 0), (j + "_" + side, 2 + flare, drop),
                                           (j + "_" + side, -2 - flare, drop)], group="body", dirs=["right"]))
    return out


def _legs(r):
    out = []
    for s, z in (("l", {"down": 1, "up": 1, "right": 0.5}), ("r", 1)):
        out.append(_cap("thigh_" + s, ("hip_" + s, 0, 0), ("knee_" + s, 0, 0), r, z, group="leg_" + s, tone="d"))
        out.append(_cap("shin_" + s, ("knee_" + s, 0, 0), ("foot_" + s, 0, -1), r, z, group="leg_" + s))
    return out


def _sleeves(r_up, r_lo, upper_only=False):
    out = []
    for s, z, kw in (("l", SIDE_Z, {}), ("r", 3, {"edge": True})):
        out.append(_cap("sleeve_%s_up" % s, ("shoulder_" + s, 0, 0), ("elbow_" + s, 0, 0), r_up, z,
                        group="sleeve_" + s, **kw))
        if not upper_only:
            out.append(_cap("sleeve_%s_lo" % s, ("elbow_" + s, 0, 0), ("hand_" + s, 0, -0.6), [r_up, r_lo], z,
                            group="sleeve_" + s, **kw))
    return out


def _pauldrons(rx, ry):
    out = []
    for s, z, dx in (("l", {"down": 4, "up": 4, "right": 0.2}, 0.7), ("r", 4, -0.7)):
        out.append({"name": "pauldron_" + s, "shape": "ellipse", "joint": "shoulder_" + s, "c": [dx, 0],
                    "r": [rx, ry], "z": z, "edge": True, "lift": 1, "by_dir": {"right": {"c": [0, 0]}}})
    return out


def _collar(rx, ry, y=0.8):
    return {"name": "collar", "shape": "ellipse", "joint": "chest", "c": [0, y], "r": [rx, ry], "z": 4, "edge": True,
            "by_dir": {"right": {"c": [-1, y], "r": [rx - 1.2, ry]}}}


def _seam(name, a, b, dirs=("down", "up")):
    return {"name": name, "detail": True, "shape": "line", "a": list(a), "b": list(b), "tone": "d",
            "dirs": list(dirs)}


def _rings(joint_y):
    """Mail texture: dark pixels in a loose grid."""
    return [{"name": "ring%d" % i, "detail": True, "shape": "template", "joint": "chest", "off": [x, y], "at": [0, 0],
             "rows": ["d"]} for i, (x, y) in enumerate(
                 [(-2, 1), (0, 1), (2, 1), (-1, 3), (1, 3), (-2, 5), (0, 5), (2, 5), (-1, joint_y), (1, joint_y)])]


def _band(name, joint, dy, tone="m", z=2, w=10, **kw):
    return _rect(name, joint, (-w / 2, dy), (w, 1), tone, z, **kw)


def _cuffs(dy=-2):
    return [_rect("cuff_r", "hand_r", (-2, dy), (4, 1), "l", 3), _rect("cuff_l", "hand_l", (-2, dy), (4, 1), "m", 3)]


def _hem(joint, drop=0):
    return [_band("hem_r", joint + "_r", -1 + drop, w=8), _band("hem_l", joint + "_l", -1 + drop, w=8)]


def _stripe(name, top, bottom, x=-1, w=2, dirs=("down",)):
    return _poly(name, [(top[0], x, top[1]), (top[0], x + w, top[1]), (bottom[0], x + w, bottom[1]),
                        (bottom[0], x, bottom[1])], z=3, shade="flat", tone="l", dirs=list(dirs))


def outfits() -> list[dict]:
    shapes = {
        # cloth: robes
        "cloth_light": ([_torso(3)] + _skirt("knee", 1, 1) + _sleeves(1.2, 1.2),
                        _hem("knee", 1) + [_band("sash", "pelvis", -1, "l")]),
        "cloth_medium": ([_torso(3)] + _skirt("hem", 0) + _sleeves(1.4, 1.7) + [_collar(3.6, 1.4)],
                         _hem("hem") + _cuffs() + [_stripe("front", ("chest", 1), ("pelvis", 5))]),
        "cloth_ornate": ([_torso(3)] + _skirt("hem", 1) + _sleeves(1.4, 2.2) + [_collar(4.6, 1.8)],
                         _hem("hem") + _cuffs() + [_collar(4.6, 0.8, 0.4),
                                                   _stripe("front_l", ("chest", 1), ("pelvis", 5), -3, 1),
                                                   _stripe("front_r", ("chest", 1), ("pelvis", 5), 2, 1)]),
        # leather: trousers and jerkins
        "leather_light": (_legs(1.1) + [_torso(3)] + _sleeves(1.2, 1.2, True),
                          [_band("belt", "pelvis", -1, "l"), _line("strap", ("chest", -3, 0), ("pelvis", 2, -1),
                                                                    "l", 3, dirs=["down", "up"])]),
        "leather_medium": (_legs(1.1) + [_torso(3)] + _skirt("knee", 0, -1) + _sleeves(1.3, 1.3),
                           [_band("belt", "pelvis", -1, "l")] + _cuffs() + _hem("knee", -1)),
        "leather_ornate": (_legs(1.1) + [_torso(3)] + _skirt("knee", 1, 2) + _sleeves(1.4, 1.4)
                           + _pauldrons(1.8, 1.4) + [_collar(3.2, 1.2)],
                           [_stripe("front", ("chest", 1), ("pelvis", 5)), _band("belt", "pelvis", -1, "l")]
                           + _hem("knee", 2)),
        # mail: hauberks
        "mail_light": (_legs(1.1) + [_torso(3)] + _skirt("knee", 0, -2) + _sleeves(1.4, 1.2) + _rings(7),
                       [_band("belt", "pelvis", -1, "l"), _collar(2.6, 0.8, 0.5)]),
        "mail_medium": (_legs(1.1) + [_torso(4)] + _skirt("knee", 1, 0) + _sleeves(1.5, 1.4) + _rings(7),
                        [_band("belt", "pelvis", -1, "l")] + _hem("knee") + _cuffs()),
        "mail_ornate": (_legs(1.2) + [_torso(4)] + _skirt("knee", 1, 1) + _sleeves(1.5, 1.4) + _pauldrons(2.0, 1.5)
                        + _rings(7),
                        [_stripe("tabard", ("chest", 1), ("pelvis", 5), -2, 4),
                         _stripe("tabard_back", ("chest", 1), ("pelvis", 5), -2, 4, ("up",))] + _hem("knee", 1)),
        # plate
        "plate_light": (_legs(1.2) + [_torso(4)] + _sleeves(1.2, 1.4) + _pauldrons(1.9, 1.6)
                        + [_seam("ridge", ("chest", 0, 1), ("pelvis", 0, -1))],
                        [_band("belt", "pelvis", -1, "l"), _collar(2.4, 0.8, 0.3)]),
        "plate_medium": (_legs(1.3) + [_torso(4)] + _skirt("knee", 0, -2) + _sleeves(1.4, 1.5)
                         + _pauldrons(2.3, 1.9) + [_seam("ridge", ("chest", 0, 1), ("pelvis", 0, -1)),
                                                   _seam("fauld", ("pelvis", -3, 1), ("pelvis", 3, 1))],
                         [_band("belt", "pelvis", -1, "l"), _collar(2.6, 0.9, 0.3)] + _cuffs()),
        "plate_ornate": (_legs(1.4) + [_torso(4)] + _skirt("knee", 1, -1) + _sleeves(1.5, 1.7)
                         + _pauldrons(2.6, 2.3) + [_collar(3.0, 1.4, 0),
                                                   _seam("fauld", ("pelvis", -3, 1), ("pelvis", 3, 1))],
                         [_stripe("tabard", ("pelvis", 0), ("pelvis", 5), -1, 2), _collar(3.0, 0.8, -0.2),
                          _band("belt", "pelvis", -1, "l")] + _hem("knee", -1)),
    }
    out = []
    for key, (body, trim) in shapes.items():
        lid = "outfit_" + key
        out.append(_layer(lid, "outfit", body))
        out.append(_layer(lid + "_trim", "outfit", trim, "dye_b", 1, clip_to=lid, outline=False))
    # the legs / gloves / boots recolours, shared by every outfit (and by the base robe)
    out.append(_layer("outfit_gear_legs", "outfit",
                      [_band("belt", "pelvis", 0, "m", w=6, by_dir={"right": {"xy": [-2, 0], "wh": [5, 1]}}),
                       _rect("shin_r", "foot_r", (-1, -4), (2, 2), "l"),
                       _rect("shin_l", "foot_l", (-1, -4), (2, 2), "m", dirs=["down", "up"])],
                      "dye_b", 3, outline=False))
    out.append(_layer("outfit_gear_hands", "outfit",
                      [_rect("glove_r", "hand_r", (-1, -1), (2, 2), "l"),
                       _rect("glove_l", "hand_l", (-1, -1), (2, 2), "m", dirs=["down", "up"])],
                      "dye_c", 4, outline=False))
    out.append(_layer("outfit_gear_feet", "outfit",
                      [_rect("boot_r", "foot_r", (-1, -2), (2, 2), "l",
                             by_dir={"right": {"xy": [-1, -2], "wh": [3, 2]}}),
                       _rect("boot_l", "foot_l", (-1, -2), (2, 2), "m",
                             by_dir={"right": {"xy": [-1, -2], "wh": [3, 2]}})],
                      "dye_c", 5, outline=False))
    return out


# ------------------------------------------------------------------------------------------- headgear

def _head(lid, rows, at=(4, 4), hides_hair="partial", **kw):
    part = _tpl("hat", "head", rows["down"], at, 1, by_dir={d: {"rows": r} for d, r in rows.items()})
    hides = ["hair"] if hides_hair == "full" else []
    return _layer("headgear_" + lid, "headgear", [part], hides=hides, hides_hair=hides_hair, **kw)


def headgear() -> list[dict]:
    return [
        _head("cap", {
            "down": ["..hlmm..", ".hllmmm.", "llllmmmd", "dddddddd"],
            "up": ["..hlmm..", ".hllmmm.", "llllmmmd", "lmmmmmdd", ".dddddd."],
            "right": ["..hlm...", ".hllmm..", "lllmmmm.", "ddddmmmm"]}, (4, 4)),
        _head("circlet", {
            "down": ["...hh...", "lllhhmmm"],
            "up": ["........", "llllmmmm"],
            "right": [".....hh.", "llllmhh."]}, (4, 2), "none", outline=False),
        _head("helm", {
            "down": ["..hhmm..", ".hhllmm.", "hlllmmmd", "lm,,,,dd", "lm,,,,md", "lm,,,,dd", "md,,,,dd"],
            "up": ["..hhmm..", ".hhllmm.", "hlllmmmd", "llmmmmdd", "llmmmddd", "lmmmmddd", ".mmdddd."],
            "right": [".hhmm...", "hhllmm..", "hlllmmm.", "llmmmmmd", "lmmmd,,,", "mmmdd,,,", "mmdd,,,."]}, (4, 4), "full"),
        _head("great_helm", {
            "down": [".hhhlmm.", "hhllmmmd", "hlllmmmd", "llmmmmdd", "dddddddd", "lmmddmmd", "lmmddmdd", "mmmmmddd"],
            "up": [".hhhlmm.", "hhllmmmd", "hlllmmmd", "llmmmmdd", "llmmmmdd", "lmmmmmdd", "lmmmmddd", "mmmmmddd"],
            "right": [".hhhlm..", "hhllmmm.", "hlllmmmm", "llmmmmmm", "lmmmdddd", "lmmmmmdd", "mmmmmmdd", "mmmmddd."]}, (4, 4), "full"),
        _head("bone_crown", {
            "down": ["h..hh..h", "l.hll.hl", "llllmmmm", "dmmmmmmd"],
            "up": ["h..hh..h", "l.hll.hl", "llllmmmm", "dmmmmmmd"],
            "right": ["h..h..h.", "l.hl.hl.", "lllmmmm.", "dmmmmmd."]}, (4, 5)),
        _head("skull_mask", {
            "down": [".hhhllm.", "hhllllmm", "hddllddm", "hddllddm", ".llmmmm.", "..ldlm.."],
            "up": ["........", "llllmmmm", "mmmmdddd"],
            "right": ["....hhl.", "...hhllm", "llllhddm", "...hhddm", "....llm.", ".....lm."]}, (4, 4)),
        _head("mage_hat", {
            "down": [".....hlm..", "....hlmm..", "...hllmd..", "..hllmmmd.", "hhlllmmmdd"],
            "up": ["..hlm.....", "..hlmm....", "..hllmd...", ".hllmmmd..", "hhlllmmmdd"],
            "right": ["..hlm.....", "...hlm....", "..hllmm...", ".hllmmmm..", "hhlllmmmdd"]}, (5, 5)),
    ]


# ------------------------------------------------------------------------------------------- cloaks

def _cloak(lid, w, drop, extra=()):
    parts = [_poly("cloak", [("chest", -w, -1), ("chest", w, -1), ("hem_l", w - 3, drop), ("hem_r", 3 - w, drop)],
                   group="cloak", dirs=["down", "up"])]
    for s in ("r", "l"):
        parts.append(_poly("cape_" + s, [("chest", -3, -1), ("chest", 1, -1), ("hem_" + s, 0, drop),
                                         ("hem_" + s, -w - 1, drop)], group="cloak", dirs=["right"]))
    parts += [_seam("fold_%d" % i, ("chest", x, 2), ("hem_%s" % s, x // 2, drop), ("up",))
              for i, (x, s) in enumerate([(-2, "r"), (2, "l")])]
    return _layer("cloak_" + lid, "cloak", parts + list(extra))


def cloaks() -> list[dict]:
    teeth = [_rect("tear%d" % i, "hem_r" if x < 0 else "hem_l", (dx, -4), (1, 3), "d", 2, dirs=["down", "up"])
             for i, (x, dx) in enumerate([(-1, -3), (-1, 0), (1, -1), (1, 2)])]
    tattered = _cloak("tattered", 6, -3, teeth)
    travel = _cloak("travel", 6, -1)
    mantle = _layer("cloak_mantle", "cloak", [
        _poly("mantle", [("chest", -4, -1), ("chest", 4, -1), ("pelvis", 7, 1), ("pelvis", -7, 1)], dirs=["down", "up"]),
        _poly("mantle_side", [("chest", -3, -1), ("chest", 1, -1), ("pelvis", -1, 2), ("pelvis", -6, 2)], dirs=["right"]),
        _band("fur", "chest", -1, "h", 3, 8, dirs=["down", "up"]),
        _seam("fold", ("chest", 0, 1), ("pelvis", 0, 1), ("up",))])
    regal = _cloak("regal", 7, 1, [
        _tpl("point_r", "chest", ["h..", "hl.", "llm"], (4, 2), 3, dirs=["down", "up"]),
        _tpl("point_l", "chest", ["..h", ".lm", "lmm"], (-2, 2), 3, dirs=["down", "up"])])
    return [tattered, travel, mantle, regal]


# ------------------------------------------------------------------------------------------- weapons

def _weapon(lid, parts, **kw):
    return _layer("main_hand_" + lid, "main_hand", parts, clips=HELD, **kw)


def _two_hander(lid, head_parts):
    """Two-handed weapons stand in hand_r; whenever a pose brings hand_l close enough (swings, casts), the grip
    reaches across to it so both hands hold the weapon."""
    shaft = [_line("shaft", ("staff_butt", 0, 0), ("staff_top", 0, 1), "m", 1),
             _line("grip_l", ("hand_l", 0, 0), ("hand_r", 0, 0), "d", 0, max_span=7)]
    return _weapon(lid, shaft + head_parts, two_handed=True)


def _top(name, rows, at, **kw):
    return _tpl(name, "staff_top", rows, at, 2, **kw)


def _blade(rows, at, off=(0, 0), **kw):
    return _tpl("blade", "hand_r", rows, at, 2, off=list(off), **kw)


def weapons() -> list[dict]:
    mirror = lambda rows: [r[::-1] for r in rows]
    scythe = [".hhhhl.", "m.mmmll", "m....ml", "......m"]
    wicked = ["hhhhhl..", "lmmmmll.", "d.d..mll", ".....mml", "......m."]
    out = [
        _two_hander("staff_wood", [_top("knob", [".hl.", "hllm", ".mm."], (2, 2))]),
        _two_hander("staff_crystal", [_top("gem", [".h.", "hhl", "hlm", "d.d", ".d."], (1, 3))]),
        _two_hander("staff_skull", [_top("skull", ["h...h", "lhllm", ".dld.", ".lmd."], (2, 2))]),
        _two_hander("scythe_plain", [_top("blade", scythe, (1, 1))]),
        _two_hander("scythe_wicked", [_top("blade", wicked, (1, 2))]),
        _weapon("wand_plain", [_line("rod", ("hand_r", 0, 2), ("hand_r", 0, -4), "m"),
                               _blade([".h.", "hhl", ".l."], (1, 1), (0, -5))]),
        _weapon("wand_skull", [_line("rod", ("hand_r", 0, 2), ("hand_r", 0, -4), "m"),
                               _blade(["hhll", "dldl", ".mm."], (2, 1), (0, -6))]),
        _weapon("dagger_straight", [_line("blade", ("hand_r", 0, -1), ("hand_r", 0, -5), "h", 2),
                                    _rect("guard", "hand_r", (-1.5, -1), (3, 1), "m", 3),
                                    _line("grip", ("hand_r", 0, 0), ("hand_r", 0, 2), "d")]),
        _weapon("dagger_curved", [_blade(["hh.", ".hl", ".hm", "hm."], (1, 4), (0, -1)),
                                  _rect("guard", "hand_r", (-1.5, -1), (3, 1), "d", 3),
                                  _line("grip", ("hand_r", 0, 0), ("hand_r", 0, 2), "d")]),
        _weapon("dagger_spike", [_line("blade", ("hand_r", 0, -1), ("hand_r", 0, -6), "h", 2),
                                 _blade(["h...h", "lhhhm"], (2, 1), (0, -1)),
                                 _line("grip", ("hand_r", 0, 0), ("hand_r", 0, 2), "d")]),
        _weapon("sword_short", [_rect("blade", "hand_r", (-1, -7), (2, 6), "l", 2),
                                _rect("guard", "hand_r", (-2, -1), (4, 1), "m", 3),
                                _line("grip", ("hand_r", 0, 0), ("hand_r", 0, 2), "d")]),
        _weapon("sword_long", [_line("blade", ("hand_r", 0, -1), ("hand_r", 0, -11), "h", 2),
                               _rect("guard", "hand_r", (-2, -1), (4, 1), "m", 3),
                               _line("grip", ("hand_r", 0, 0), ("hand_r", 0, 2), "d")]),
        _weapon("sword_broad", [_blade([".h.", "hlm", "hlm", "hlm", "hlm", "hlm", "hlm", "hlm", "hlm"], (1, 10)),
                                _rect("guard", "hand_r", (-3, -1), (6, 1), "m", 3),
                                _line("grip", ("hand_r", 0, 0), ("hand_r", 0, 2), "d")]),
        _weapon("mace_knob", [_line("haft", ("hand_r", 0, 2), ("hand_r", 0, -5), "d"),
                              _blade([".hl.", "hllm", "llmd", ".md."], (2, 2), (0, -6))]),
        _weapon("mace_flanged", [_line("haft", ("hand_r", 0, 2), ("hand_r", 0, -5), "d"),
                                 _blade(["h.h.h", ".hlm.", "hlllm", ".lmd.", "m.m.d"], (2, 2), (0, -7))]),
        _weapon("bow_short", [_line("string", ("hand_r", 2, -5), ("hand_r", 2, 5), "d", 0),
                              _line("limb_up", ("hand_r", 2, -5), ("hand_r", 0, -2), "l"),
                              _line("grip", ("hand_r", 0, -2), ("hand_r", 0, 2), "m"),
                              _line("limb_dn", ("hand_r", 0, 2), ("hand_r", 2, 5), "l")], two_handed=True),
        _weapon("bow_recurve", [_line("string", ("hand_r", 1, -8), ("hand_r", 1, 6), "d", 0),
                                _line("tip_up", ("hand_r", 1, -8), ("hand_r", -1, -7), "h"),
                                _line("limb_up", ("hand_r", 1, -8), ("hand_r", -1, -3), "l"),
                                _line("grip", ("hand_r", -1, -3), ("hand_r", -1, 2), "m"),
                                _line("limb_dn", ("hand_r", -1, 2), ("hand_r", 1, 6), "l")], two_handed=True),
    ]
    return out


# ------------------------------------------------------------------------------------------- off hands

def _off(lid, parts, **kw):
    return _layer("off_hand_" + lid, "off_hand", parts, clips=HELD, **kw)


def _book(lid, w, h, deco):
    closed = _rect("closed", "hand_l", (-w // 2, -h + 1), (w, h), "m", 1, unless="book_open", shade="cyl")
    parts = [closed,
             _rect("cover", "hand_l", (-3, -3), (6, 3), "m", 1, when="book_open"),
             {"name": "pages", "detail": True, "shape": "rect", "joint": "hand_l", "xy": [-2, -3], "wh": [4, 2],
              "tone": "h", "when": "book_open"},
             {"name": "spine", "detail": True, "shape": "line", "a": ["hand_l", 0, -3], "b": ["hand_l", 0, -2],
              "tone": "d", "when": "book_open"},
             {"name": "deco", "detail": True, "shape": "template", "joint": "hand_l", "rows": deco[0],
              "off": list(deco[1]), "at": [0, 0], "unless": "book_open"}]
    return _off(lid, parts)


def _shield(lid, rows, at):
    return _off(lid, [_tpl("shield", "hand_l", rows, at, 1, by_dir={"right": {"off": [3, 0]}})])


def off_hands() -> list[dict]:
    return [
        _book("book_plain", 4, 5, (["hh"], (-1, -2))),
        _book("book_bound", 5, 5, (["ddddd", ".....", "ddddd"], (-2, -3))),
        _book("book_skull", 5, 6, ([".hh.", "dhhd", ".hh."], (-2, -4))),
        _off("orb", [{"name": "orb", "shape": "ellipse", "joint": "hand_l", "c": [0, -2], "r": [2.4, 2.4], "z": 1},
                     {"name": "shine", "detail": True, "shape": "template", "joint": "hand_l", "rows": ["h"],
                      "off": [-1, -3], "at": [0, 0]}]),
        _shield("shield_round", [".hhll.", "hllmmm", "hlhhmd", "llhmmd", "lmmmdd", ".mddd."], (3, 4)),
        _shield("shield_kite", ["hhllmm", "hllmmd", "lhhhhd", "llhhmd", "llhmmd", ".lhmd.", ".lmmd.", "..md.."], (3, 5)),
        _off("torch", [_line("haft", ("hand_l", 0, 2), ("hand_l", 0, -4), "l", 1, ramp="wood"),
                       _tpl("flame", "hand_l", [".h.", "hhl", "lmm"], (1, 2), 2, off=[0, -6], ramp="fire")],
             tint="none"),
    ]


def gear_layers() -> list[dict]:
    return outfits() + headgear() + cloaks() + weapons() + off_hands()
