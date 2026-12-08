"""prologue.py - the Step 40 layers, rendered into the `gear_layers` set with the same rig.

- `outfit_prisoner_rags` (+ `_trim`): a torn, short tunic with a rope belt (the hero until Step 41).
- `outfit_injured_bruise`, `outfit_injured_bandage`: bruised skin tone and bandages. No blood.
- `outfit_cassock` (+ `_trim`: rope girdle, keyring): Brother Corwin.
- `outfit_inquisitor` (+ `_trim`) and `headgear_inquisitor_hat`: Inquisitor Vane.
Every layer is tint grey; the colours come from the actor def or, for the hero, from story_prologue_look.
"""
from __future__ import annotations

from rig.creator import (_band, _cuffs, _hem, _layer, _legs, _line, _rect, _skirt, _sleeves, _torso, _tpl)

SW, WW, HW, SLEEVE, LEG = 3.6, 2.8, 3.0, 1.25, 1.1


def _px(name, joint, off, rows, dirs, z=3):
    return {"name": name, "shape": "template", "joint": joint, "rows": rows, "at": [0, 0], "off": list(off),
            "dirs": list(dirs), "rotate": True, "z": z}


def rags() -> tuple[list[dict], list[dict]]:
    body = _legs(LEG * 0.8, "m") + _torso(SW - 0.5, WW - 0.3, HW - 0.3) + _skirt("knee", HW - 0.6, 0.4, -3) \
        + _sleeves(SLEEVE - 0.1, upper_only=True)
    trim = [_band("rope", "pelvis", -2, WW * 2 + 1, "d"),
            _line("tear", ("chest", 1, 2), ("pelvis", 2, -3), "d", dirs=["down"]),
            _line("patch", ("chest", -2, 3), ("chest", -1, 3), "h", dirs=["down", "up"])]
    return body, trim


def bruise() -> list[dict]:
    return [_px("cheek", "head", (-2, 0), ["mm"], ["down"]), _px("brow", "head", (1, -2), ["dd"], ["down"]),
            _px("cheek_side", "head", (1, 0), ["mm"], ["right"]), _px("arm", "elbow_r", (0, 0), ["m", "d"], ["down", "right", "up"])]


def bandage() -> list[dict]:
    return [_rect("wrap_head", "head", (-3, -3), (6, 1), "l", 3, dirs=["down", "up"]),
            _rect("wrap_head_s", "head", (-2, -3), (5, 1), "l", 3, dirs=["right"]),
            _rect("wrap_arm", "hand_r", (-2, -3), (4, 2), "l", 3)]


def cassock() -> tuple[list[dict], list[dict]]:
    body = _torso(SW + 0.3, WW + 0.4, HW + 0.2) + _skirt("hem", HW + 0.2, 0.5) + _sleeves(SLEEVE + 0.2, SLEEVE + 0.7)
    trim = [_band("girdle", "pelvis", -2, WW * 2 + 3, "l"),
            _line("cord", ("pelvis", -1, -1), ("pelvis", -2, 5), "h", dirs=["down"]),
            _rect("keys", "pelvis", (1, 0), (2, 3), "h", 4, dirs=["down", "right"])] + _hem("hem")
    return body, trim


def inquisitor() -> tuple[list[dict], list[dict]]:
    body = _legs(LEG, "d") + _torso(SW + 0.6, WW, HW) + _skirt("hem", HW, 0.8, -2) + _sleeves(SLEEVE, SLEEVE + 0.3)
    trim = [_line("placket_a", ("chest", -1, 1), ("pelvis", -1, 3), "h", dirs=["down"]),
            _line("placket_b", ("chest", 1, 1), ("pelvis", 1, 3), "h", dirs=["down"]),
            _band("sword_belt", "pelvis", -2, WW * 2 + 2, "m"), _cuffs("h")[0], _cuffs("h")[1]] + _hem("hem", -2)
    return body, trim


def hat() -> list[dict]:
    rows = {"down": ["...mm...", "..mllm..", "..mmmm..", "llmmmmmm", "........"],
            "up": ["...mm...", "..mllm..", "..mmmm..", "llmmmmmm", "........"],
            "right": ["..mm....", ".mllm...", ".mmmmm..", "llmmmmmm", "........"]}
    return _tpl(rows, (4, 6))


def hood() -> list[dict]:
    """Step 41: the headsman's hood, closed over the face but for the eye slits."""
    front = ["..mmmm..", ".mllmmm.", ".lmmmmm.", "mmmmmmmm", "mmmmmmmm", "mmdmmdmm", "mmmmmmmm", ".mmmmmm."]
    rows = {"down": front,
            "up": [r.replace("d", "m") for r in front],
            "right": ["..mmm...", ".mllmm..", ".lmmmmm.", "mmmmmmmm", "mmmmmmmm", "mmmmmdmm", "mmmmmmmm", ".mmmmm.."]}
    return _tpl(rows, (4, 6))


def prologue_layers() -> list[dict]:
    out = []
    for lid, fn in (("outfit_prisoner_rags", rags), ("outfit_cassock", cassock), ("outfit_inquisitor", inquisitor)):
        body, trim = fn()
        out.append(_layer(lid, "outfit", body, "dye_a"))
        out.append(_layer(lid + "_trim", "outfit", trim, "dye_b", 1, clip_to=lid, outline=False))
    out.append(_layer("outfit_injured_bruise", "outfit", bruise(), "dye_a", 3, outline=False, despeckle=False))
    out.append(_layer("outfit_injured_bandage", "outfit", bandage(), "dye_b", 4, outline=False, despeckle=False))
    out.append(_layer("headgear_inquisitor_hat", "headgear", hat(), "dye_a", hides=["hair"]))
    out.append(_layer("headgear_executioner_hood", "headgear", hood(), "dye_a", hides=["hair"]))
    return out
