"""creator.py - hero layers for the character creator, rendered with the gear layers into the `gear_layers` set.

- `outfit_start_<outfit>_<build>` (dye_a) + `..._trim` (dye_b): six starting outfits (three male, three female) in
  three builds. Armour that is equipped later replaces them (one shared shape for everyone).
- the parameter-built styles of appearance.json (rig/hairgen.py);
- `hair_long`, `hair_bun`, `hair_braid`, `hair_mohawk` and the beards `hair_beard_short`, `hair_beard_full`.
- `face_eyes`: two-pixel eyes, coloured per character (the look holds a colour under the layer id).
The widths below are what makes a build and a sex readable at 16x24: shoulders, waist, hips, limb thickness.
"""
from __future__ import annotations

from rig import hairgen

OUTFITS = ("m_tunic", "m_jerkin", "m_robe", "f_dress", "f_leathers", "f_robe")
BUILDS = ("slim", "average", "broad")

# (shoulder half width, waist half width, hip half width, sleeve radius, leg radius)
SHAPE = {
    ("m", "slim"): (3.0, 2.2, 2.4, 1.0, 1.0), ("m", "average"): (3.8, 3.0, 3.0, 1.3, 1.15),
    ("m", "broad"): (5.0, 4.0, 3.6, 1.7, 1.4),
    ("f", "slim"): (2.8, 1.4, 2.8, 0.95, 0.95), ("f", "average"): (3.1, 1.9, 3.6, 1.15, 1.1),
    ("f", "broad"): (3.8, 2.9, 4.4, 1.5, 1.35),
}
SIDE_Z = {"down": 3, "up": 3, "right": 0}


def _poly(name, pts, z=2, **kw):
    p = {"name": name, "shape": "poly", "pts": [list(q) for q in pts], "shade": "cyl", "z": z, "group": "body"}
    p.update(kw)
    return p


def _rect(name, joint, xy, wh, tone="m", z=2, **kw):
    p = {"name": name, "shape": "rect", "joint": joint, "xy": list(xy), "wh": list(wh), "shade": "flat", "tone": tone, "z": z}
    p.update(kw)
    return p


def _cap(name, a, b, r, z, group, **kw):
    p = {"name": name, "shape": "capsule", "a": list(a), "b": list(b), "r": r, "shade": "cyl", "z": z, "group": group}
    p.update(kw)
    return p


def _torso(sw, ww, hw):
    """Shoulders -> waist -> hips; the side view is narrower."""
    return [
        _poly("chest", [("chest", -sw, 0), ("chest", sw, 0), ("pelvis", ww, -2), ("pelvis", -ww, -2)],
              by_dir={"right": {"pts": [["chest", -sw + 1.2, 0], ["chest", sw - 1.2, 0], ["pelvis", ww - 0.6, -2],
                                        ["pelvis", -ww + 0.6, -2]]}}),
        _poly("hips", [("pelvis", -ww, -2.4), ("pelvis", ww, -2.4), ("pelvis", hw, 1), ("pelvis", -hw, 1)],
              by_dir={"right": {"pts": [["pelvis", -ww + 0.6, -2.4], ["pelvis", ww - 0.6, -2.4], ["pelvis", hw - 1, 1],
                                        ["pelvis", -hw + 0.8, 1]]}}),
    ]


def _skirt(joint, hw, flare, drop=0):
    out = [_poly("skirt", [("pelvis", -hw, 0), ("pelvis", hw, 0), (joint + "_l", flare, drop), (joint + "_r", -flare, drop)],
                 dirs=["down", "up"])]
    for s in ("r", "l"):
        out.append(_poly("skirt_" + s, [("pelvis", -hw + 0.5, 0), ("pelvis", hw - 1, 0), (joint + "_" + s, 1.8 + flare, drop),
                                        (joint + "_" + s, -1.8 - flare, drop)], dirs=["right"]))
    return out


def _legs(r, tone="d"):
    out = []
    for s, z in (("l", {"down": 1, "up": 1, "right": 0.5}), ("r", 1)):
        out.append(_cap("thigh_" + s, ("hip_" + s, 0, 0), ("knee_" + s, 0, 0), r, z, "leg_" + s, tone=tone))
        out.append(_cap("shin_" + s, ("knee_" + s, 0, 0), ("foot_" + s, 0, -1), r, z, "leg_" + s, tone=tone))
    return out


def _sleeves(r, cuff=None, upper_only=False):
    out = []
    for s, z, kw in (("l", SIDE_Z, {}), ("r", 3, {"edge": True})):
        out.append(_cap("sleeve_%s_up" % s, ("shoulder_" + s, 0, 0), ("elbow_" + s, 0, 0), r, z, "sleeve_" + s, **kw))
        if not upper_only:
            out.append(_cap("sleeve_%s_lo" % s, ("elbow_" + s, 0, 0), ("hand_" + s, 0, -0.6), [r, cuff or r], z,
                            "sleeve_" + s, **kw))
    return out


def _band(name, joint, dy, w, tone="l", z=2, h=1, **kw):
    return _rect(name, joint, (-w / 2, dy), (w, h), tone, z, **kw)


def _boots(tone="m"):
    return [_rect("boot_r", "foot_r", (-2, -3), (4, 3), tone), _rect("boot_l", "foot_l", (-2, -3), (4, 3), tone)]


def _cuffs(tone="l"):
    return [_rect("cuff_r", "hand_r", (-2, -2), (4, 1), tone, 3), _rect("cuff_l", "hand_l", (-2, -2), (4, 1), "m", 3)]


def _hem(joint, drop=0):
    return [_band("hem_r", joint + "_r", -1 + drop, 10, "m"), _band("hem_l", joint + "_l", -1 + drop, 10, "m")]


def _vee(depth=2):
    return {"name": "vee", "shape": "poly", "pts": [["chest", -1.6, 0], ["chest", 1.6, 0], ["chest", 0, depth + 1]],
            "shade": "flat", "tone": "h", "z": 4, "dirs": ["down"]}


def _line(name, a, b, tone="l", z=3, **kw):
    p = {"name": name, "shape": "line", "a": list(a), "b": list(b), "shade": "flat", "tone": tone, "z": z}
    p.update(kw)
    return p


def outfit_parts(outfit: str, build: str) -> tuple[list[dict], list[dict]]:
    sex = outfit[0]
    sw, ww, hw, sleeve, leg = SHAPE[(sex, build)]
    torso = _torso(sw, ww, hw)
    waist_w = ww * 2 + 2
    belt = _band("belt", "pelvis", -2, waist_w)
    if outfit == "m_tunic":
        return (_legs(leg) + torso + _skirt("knee", hw, 0.6, -2) + _sleeves(sleeve),
                [belt, _vee(), _cuffs()[0], _cuffs()[1]] + _hem("knee", -2) + _boots())
    if outfit == "m_jerkin":
        pad = {"name": "pad", "shape": "ellipse", "joint": "shoulder_l", "c": [0.4, 0], "r": [sleeve + 0.9, sleeve + 0.5],
               "z": 4, "edge": True, "by_dir": {"right": {"c": [0, 0]}}}
        return (_legs(leg) + torso + _sleeves(sleeve, upper_only=True) + [pad],
                [belt, _line("strap", ("chest", -sw, 0), ("pelvis", ww, -2), dirs=["down", "up"]),
                 _band("shoulder_band", "shoulder_l", 0, 6, "h", 5), _cuffs("h")[0], _cuffs("h")[1]] + _boots("l"))
    if outfit == "m_robe":
        collar = {"name": "collar", "shape": "ellipse", "joint": "chest", "c": [0, 2.2], "r": [sw + 0.2, 1.0], "z": 4,
                  "edge": True, "by_dir": {"right": {"c": [-1.2, 2.2], "r": [sw - 1.6, 1.0]}}}
        return (torso + _skirt("hem", hw, 0.2) + _sleeves(sleeve + 0.1, sleeve + 0.5) + [collar],
                [belt, _band("sash_fall", "pelvis", -1, 2, "m", h=5), _vee(3), _cuffs()[0], _cuffs()[1]] + _hem("hem"))
    if outfit == "f_dress":
        return (torso + _skirt("hem", hw, 1.6) + _sleeves(sleeve, sleeve + 0.2),
                [belt, _line("neckline", ("chest", -2, 1), ("chest", 2, 1), "h", dirs=["down"]),
                 _line("lacing", ("chest", 0, 3), ("pelvis", 0, -3), "m", dirs=["down"])] + _hem("hem"))
    if outfit == "f_leathers":
        return (_legs(leg) + torso + _skirt("knee", hw, 0.4, -3) + _sleeves(sleeve, upper_only=True),
                [_band("corset", "pelvis", -4, waist_w, "l", h=3), _band("belt_low", "pelvis", 0, hw * 2 + 1, "h"),
                 _vee(), _cuffs("h")[0], _cuffs("h")[1]] + _boots("l"))
    collar = {"name": "collar", "shape": "ellipse", "joint": "chest", "c": [0, 2.2], "r": [sw + 0.3, 0.9], "z": 4,
              "edge": True, "by_dir": {"right": {"c": [-1.2, 2.2], "r": [sw - 1.4, 0.9]}}}
    return (torso + _skirt("hem", hw, 0.9) + _sleeves(sleeve, sleeve + 0.9) + [collar],
            [_band("sash", "pelvis", -3, waist_w, "l", h=2), _line("trail", ("pelvis", 1, -1), ("pelvis", 2, 4), "m"),
             _cuffs()[0], _cuffs()[1]] + _hem("hem"))


def _layer(lid, slot, parts, tint, sub=0, **kw):
    d = {"id": lid, "slot": slot, "sub": sub, "tint": tint, "clips": "*", "despeckle": True, "parts": parts}
    d.update(kw)
    return d


def _tpl(rows_by_dir, at=(4, 4)):
    return [{"name": "t", "shape": "template", "joint": "head", "rows": rows_by_dir["down"], "at": list(at),
             "rotate": True, "z": 1, "by_dir": {d: {"rows": r} for d, r in rows_by_dir.items()}}]


def hair_layers() -> list[dict]:
    styles = {
        "long": {
            "down": ["..mhhm..", ".mhllmm.", "mlm,,mlm", "ml,,,,md", "ml,,,,md", "ml,,,,md", "ml,,,,md", "mm,,,,dd", "md,,,,dd",
                     "d......d"],
            "up": ["..mhhm..", ".mhllmm.", "mhllllmd", "mlllllmd", "mllllmmd", "mllmmmmd", "mlmmmmmd", "mmmmmmdd", "mmmmmddd",
                   ".dddddd."],
            "right": ["..mhhm..", ".mhllmm.", "mhlll,,.", "mlll,,,.", "mlll,,,.", "mllm,,,.", "mlmd,,,.", "mmmd,,..",
                      "mmdd....", ".dd....."]},
        "bun": {
            "down": ["...mm...", "..mhlm..", ".mllllm.", ".m,,,,m.", ".m,,,,m.", "........"],
            "up": ["..mhlm..", ".mhllmm.", ".mmmmmm.", ".mllllm.", ".mmmmmd.", ".mmmmdd.", "..dddd.."],
            "right": ["........", ".mm.....", "mhlmmm..", "mllllmm.", ".mmm,,,.", ".md,,,,.", "..d,,,,."]},
        "braid": {
            "down": ["..mhhm..", ".mhllmm.", "mlm,,mlm", "m,,,,,,d", ".,,,,,,d", ".,,,,,,m", ".,,,,,,d", "......m.", "......l.",
                     "......d."],
            "up": ["..mhhm..", ".mhllmm.", ".mllllm.", ".mmmmmd.", ".mmlmmd.", "...ld...", "...ml...", "...ld...", "...ml...",
                   "...dd..."],
            "right": ["..mhhm..", ".mhllmm.", "mhlll,,.", "mll,,,,.", "ml,,,,,.", "ld,,,,,.", "ml,,,,..", "ld......",
                      "ml......", "dd......"]},
        "mohawk": {
            "down": ["...hh...", "...ll...", "..dllm..", "...mm...", "........", "........"],
            "up": ["...hh...", "...ll...", "..dlld..", "...ll...", "...mm...", "...mm...", "...dd..."],
            "right": ["..hhhh..", ".hllllm.", "mlm.....", "md......", "........", "........"]},
    }
    out = [_layer("hair_" + n, "hair", _tpl(rows), "hair") for n, rows in styles.items()]
    # beards: rows 5.. of the head box (the eyes sit on row 4); nothing shows from behind
    short = {"down": ["........", "........", "........", "........", "........", ".d....d.", ".mmddmm.", "..mmmm..", "........"],
             "up": ["........", "........", "........", "........", "........", ".m....d.", "........", "........", "........"],
             "right": ["........", "........", "........", "........", "........", "...d..m.", "...mmmm.", "....mm..", "........"]}
    full = {"down": ["........", "........", "........", "........", "........", ".m....m.", ".mlddlm.", ".mllllm.", "..mllm..",
                     "...dd..."],
            "up": ["........", "........", "........", "........", "........", "m......d", "m......d", "........", "........",
                   "........"],
            "right": ["........", "........", "........", "........", "........", "..dm..m.", "..mllmm.", "...mlll.", "....mm..",
                      "........"]}
    out.append(_layer("hair_beard_short", "hair", _tpl(short), "hair", 1))
    out.append(_layer("hair_beard_full", "hair", _tpl(full), "hair", 1))
    return out


def eye_layer() -> dict:
    parts = []
    for name, off, dirs in (("eye_r", [-2, -1], ["down"]), ("eye_l", [1, -1], ["down"]), ("eye_side", [1, -1], ["right"])):
        parts.append({"name": name, "shape": "template", "joint": "head", "rows": ["d", "l"], "at": [0, 0], "off": off,
                      "dirs": dirs, "rotate": True, "z": 1})
    return _layer("face_eyes", "body", parts, "dye_c", 2, outline=False, despeckle=False)


def creator_layers() -> list[dict]:
    out = []
    for outfit in OUTFITS:
        for build in BUILDS:
            body, trim = outfit_parts(outfit, build)
            lid = f"outfit_start_{outfit}_{build}"
            out.append(_layer(lid, "outfit", body, "dye_a"))
            out.append(_layer(lid + "_trim", "outfit", trim, "dye_b", 1, clip_to=lid, outline=False))
    # the styles described by parameters in appearance.json (two rows of headroom above the head box)
    made = [_layer(s["layer"], "hair", _tpl({"down": hairgen.down(s), "up": hairgen.up(s), "right": hairgen.right(s)}, (4, 6)),
                   "hair") for s in hairgen.styles()]
    return out + hair_layers() + made + [eye_layer()]
