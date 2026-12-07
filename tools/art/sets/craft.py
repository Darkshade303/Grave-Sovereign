"""Art set `craft` (Step 34): the station props the structure sets do not have (workbench, bone loom, campfire),
a 4-frame "working" overlay per station type and eight 12x12 recipe category icons. The anvil, alchemy table and altar
come from the `furniture` set.

Keys: prop/craft_workbench/base, prop/craft_bone_loom/base, prop/craft_campfire/base (origin = bottom centre),
fx/craft_work/<station>_<0..3> + animation fx/craft_work/<station>, status/craft_cat/<category> (origin 0,0).
Deterministic: fixed pixel shapes only. Contract: docs/systems/crafting.md.
"""
from __future__ import annotations

import numpy as np

from atlas import Anim, Frame
from canvas import Canvas, outline, rect
from palette import Palette

SET = {"name": "craft", "group": "craft", "preload": True, "version": 1, "tint_slots": []}

STATIONS = ("anvil_forge", "alchemy_table", "cooking_fire", "workbench", "enchanting_altar", "bone_loom")
CATEGORIES = ("medicine", "armor", "weapon", "potion", "food", "tool", "bone", "magic")

DEFINITIONS = (
    [{"id": f"prop/craft_{n}", "kind": n} for n in ("workbench", "bone_loom", "campfire")]
    + [{"id": f"fx/craft_work_{s}", "kind": "work", "station": s} for s in STATIONS]
    + [{"id": f"status/craft_cat_{c}", "kind": "cat", "category": c} for c in CATEGORIES]
)


def workbench(pal: Palette) -> Canvas:
    wood, metal = pal.ramp("wood"), pal.ramp("metal")
    cv = Canvas.new(18, 16)
    rect(cv, 1, 6, 16, 3, wood[2])                  # top
    rect(cv, 1, 8, 16, 1, wood[1])
    for x in (2, 14):                               # legs
        rect(cv, x, 9, 2, 6, wood[1])
        rect(cv, x, 9, 1, 6, wood[2])
    rect(cv, 4, 11, 10, 1, wood[0])                 # brace
    rect(cv, 3, 4, 5, 2, metal[2])                  # saw blade and handle
    rect(cv, 8, 3, 2, 3, wood[0])
    rect(cv, 12, 2, 4, 2, metal[1])                 # hammer
    rect(cv, 13, 4, 1, 2, wood[0])
    outline(cv, pal)
    return cv


def bone_loom(pal: Palette) -> Canvas:
    bone, wood = pal.ramp("bone"), pal.ramp("wood")
    cv = Canvas.new(16, 22)
    for x in (1, 13):                               # uprights: long bones
        rect(cv, x, 2, 2, 18, bone[2])
        rect(cv, x - 1, 1, 4, 2, bone[1])
        rect(cv, x - 1, 19, 4, 2, bone[1])
    rect(cv, 2, 4, 12, 2, wood[1])
    rect(cv, 2, 15, 12, 2, wood[1])
    for x in (4, 6, 8, 10, 12):                     # threads
        rect(cv, x, 6, 1, 9, bone[1])
    rect(cv, 3, 11, 11, 2, pal.ramp("cloth_purple")[2])
    outline(cv, pal)
    return cv


def campfire(pal: Palette) -> Canvas:
    stone, wood, fire = pal.ramp("stone"), pal.ramp("wood"), pal.ramp("fire")
    cv = Canvas.new(16, 12)
    for x, y in ((1, 7), (3, 9), (7, 9), (11, 9), (13, 7)):
        rect(cv, x, y, 3, 2, stone[2])
        rect(cv, x + 1, y + 1, 2, 1, stone[0])
    for i in range(8):                              # crossed logs
        rect(cv, 3 + i, 5 + i // 2, 2, 2, wood[1])
        rect(cv, 11 - i, 5 + i // 2, 2, 2, wood[2])
    rect(cv, 6, 6, 4, 2, fire[1])                   # embers
    outline(cv, pal)
    return cv


def flame(cv: Canvas, pal: Palette, x: int, base: int, f: int) -> None:
    r = pal.ramp("fire")
    h = (7, 9, 6, 8)[f]
    lean = (0, 1, 0, -1)[f]
    for i in range(h):
        w = max(1, 5 - i * 5 // h)
        rect(cv, x - w // 2 + (lean if i > h // 2 else 0), base - i, w, 1, r[1] if i > h * 2 // 3 else r[2])
    rect(cv, x - 1, base - 2, 2, 3, r[-1])


def work(pal: Palette, station: str, f: int) -> Canvas:
    """One frame of the overlay drawn above a busy station (origin = the station's origin)."""
    cv = Canvas.new(18, 28)
    base = 27
    if station == "cooking_fire":
        flame(cv, pal, 9, base - 5, f)
        grey = pal.ramp("stone")
        cv.set(8 + (f % 3), base - 16 - f, grey[-1])
        cv.set(11 - (f % 2), base - 20 - f, grey[-1])
    elif station == "anvil_forge":
        spark = pal.ramp("fire")
        for dx, dy in (((-4, -2), (3, -4), (1, -7)), ((-6, -4), (5, -2)), ((-2, -8), (6, -5), (-5, -6)), ((2, -3),))[f]:
            cv.set(9 + dx, base - 11 + dy, spark[-1])
            cv.set(9 + dx // 2, base - 11 + dy // 2, spark[2])
    elif station == "alchemy_table":
        green = pal.ramp("necro_green")
        for x, off in ((6, 0), (11, 2), (9, 1)):
            y = base - 14 - ((f + off) % 4) * 3
            rect(cv, x, y, 2, 2, green[2])
            cv.set(x, y, green[-1])
    elif station == "enchanting_altar":
        void = pal.ramp("void_purple")
        for k in range(4):
            x, y = ((3, 12), (9, 7), (15, 12), (9, 16))[(k + f) % 4]
            cv.set(x, base - y, void[-1])
            if k % 2 == 0:
                for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
                    cv.set(x + dx, base - y + dy, void[2])
    elif station == "workbench":
        chip = pal.ramp("wood")
        for dx, dy in (((-5, -9), (4, -8)), ((-6, -11), (6, -10)), ((-7, -9), (7, -8)), ((-3, -12), (2, -11)))[f]:
            rect(cv, 9 + dx, base + dy, 2, 1, chip[-1])
    else:                                           # bone loom: a shuttle running across with a purple thread
        purple = pal.ramp("cloth_purple")
        x = (4, 7, 11, 7)[f]
        rect(cv, x, base - 9, 3, 2, pal.ramp("bone")[-1])
        rect(cv, 4, base - 8, max(1, x - 4), 1, purple[-1])
    return cv


def category(pal: Palette, c: str) -> Canvas:
    cv = Canvas.new(12, 12)
    bone, metal, wood = pal.ramp("bone"), pal.ramp("metal"), pal.ramp("wood")
    if c == "medicine":
        red = pal.ramp("cloth_red")
        rect(cv, 4, 1, 4, 10, red[2])
        rect(cv, 1, 4, 10, 4, red[2])
        rect(cv, 4, 1, 1, 3, red[-1])
    elif c == "armor":
        rect(cv, 2, 1, 8, 6, metal[2])
        rect(cv, 3, 7, 6, 2, metal[2])
        rect(cv, 5, 9, 2, 2, metal[1])
        rect(cv, 5, 2, 2, 6, metal[-1])
    elif c == "weapon":
        for i in range(8):
            rect(cv, 9 - i, 1 + i, 2, 2, metal[-1] if i < 6 else wood[2])
        rect(cv, 2, 6, 2, 2, metal[1])
        rect(cv, 4, 8, 2, 2, metal[1])
    elif c == "potion":
        blue = pal.ramp("ghost_blue")
        rect(cv, 4, 1, 4, 2, wood[2])
        rect(cv, 5, 3, 2, 2, bone[-1])
        rect(cv, 3, 5, 6, 6, blue[2])
        rect(cv, 2, 6, 8, 4, blue[2])
        rect(cv, 3, 6, 1, 4, blue[-1])
    elif c == "food":
        meat = pal.ramp("leather")
        rect(cv, 2, 2, 6, 6, meat[2])
        rect(cv, 3, 1, 4, 8, meat[2])
        rect(cv, 3, 2, 2, 2, meat[-1])
        rect(cv, 7, 7, 3, 3, bone[2])
        rect(cv, 9, 9, 2, 2, bone[-1])
    elif c == "tool":
        rect(cv, 2, 1, 8, 4, metal[2])
        rect(cv, 2, 1, 8, 1, metal[-1])
        rect(cv, 5, 5, 2, 6, wood[2])
    elif c == "bone":
        for i in range(6):
            rect(cv, 3 + i, 3 + i, 2, 2, bone[2])
        for x, y in ((1, 2), (2, 1), (9, 8), (8, 9)):
            rect(cv, x, y, 2, 2, bone[-1])
    else:                                           # magic: a four-point star
        void = pal.ramp("void_purple")
        rect(cv, 5, 1, 2, 10, void[2])
        rect(cv, 1, 5, 10, 2, void[2])
        rect(cv, 4, 4, 4, 4, void[-1])
    outline(cv, pal)
    return cv


def generate(d: dict, rng: np.random.Generator, pal: Palette) -> tuple[list[Frame], list[Anim]]:
    kind = d["kind"]
    if kind in ("workbench", "bone_loom", "campfire"):
        cv = {"workbench": workbench, "bone_loom": bone_loom, "campfire": campfire}[kind](pal)
        return [Frame(f"{d['id']}/base", cv, cv.w // 2, cv.h)], []
    if kind == "work":
        s = d["station"]
        frames = [Frame(f"fx/craft_work/{s}_{f}", work(pal, s, f), 9, 28) for f in range(4)]
        return frames, [Anim(f"fx/craft_work/{s}", [fr.key for fr in frames], 8, True)]
    return [Frame(f"status/craft_cat/{d['category']}", category(pal, d["category"]), 0, 0)], []


def check_craft_doc(doc: dict) -> list[str]:
    """Every prop, category icon (12x12) and 4-frame working animation is present."""
    errs = []
    frames = {f["key"]: f for f in doc.get("frames", [])}
    anims = {a["key"]: a for a in doc.get("animations", [])}
    for n in ("workbench", "bone_loom", "campfire"):
        if f"prop/craft_{n}/base" not in frames:
            errs.append(f"prop/craft_{n}/base missing")
    for c in CATEGORIES:
        f = frames.get(f"status/craft_cat/{c}")
        if f is None or (f["w"], f["h"]) != (12, 12):
            errs.append(f"status/craft_cat/{c}: missing or not 12x12")
    for s in STATIONS:
        a = anims.get(f"fx/craft_work/{s}")
        if a is None or len(a["frames"]) != 4:
            errs.append(f"fx/craft_work/{s}: needs a 4-frame animation")
    return errs
