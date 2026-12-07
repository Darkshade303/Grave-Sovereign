"""Art set `loot` (Step 32): chests (4 tiers, closed / open), breakables (closed / break), gold piles, rarity glows
and light beams.

Keys: loot/chest_t<1-4>/{closed,open}, loot/{barrel,crate,urn}/{closed,break} (16x16, origin 0,0),
loot/gold/{0,1,2} (16x16), loot/glow/<rarity> (16x16), loot/beam/<rarity> (8x48, dithered).
Deterministic: fixed pixel shapes only. Light from the top-left. Contract: docs/systems/loot.md.
"""
from __future__ import annotations

import numpy as np

from atlas import Anim, Frame
from canvas import Canvas, outline, rect
from palette import Palette

SET = {"name": "loot", "group": "loot", "preload": True, "version": 1, "tint_slots": []}

RARITY_RAMP = {"common": "bone", "uncommon": "necro_green", "rare": "ghost_blue", "epic": "void_purple",
               "legendary": "holy_gold", "relic": "fire"}
CHEST_RAMPS = {1: ("wood", "stone"), 2: ("wood", "stone"), 3: ("wood", "holy_gold"), 4: ("stone", "void_purple")}

DEFINITIONS = (
    [{"id": f"prop/loot_chest_t{t}", "kind": "chest", "tier": t} for t in (1, 2, 3, 4)]
    + [{"id": f"prop/loot_{n}", "kind": n} for n in ("barrel", "crate", "urn")]
    + [{"id": "fx/loot_gold", "kind": "gold"}]
    + [{"id": "fx/loot_glow", "kind": "glow"}, {"id": "fx/loot_beam", "kind": "beam"}]
)


def chest(pal: Palette, tier: int, opened: bool) -> Canvas:
    body, trim = (pal.ramp(n) for n in CHEST_RAMPS[tier])
    cv = Canvas.new(16, 16)
    rect(cv, 2, 8, 12, 7, body[1])
    rect(cv, 2, 8, 1, 7, body[2])
    rect(cv, 13, 8, 1, 7, body[0])
    rect(cv, 2, 14, 12, 1, body[0])
    if opened:
        rect(cv, 2, 2, 12, 3, body[0])
        rect(cv, 3, 3, 10, 1, body[1])
        rect(cv, 3, 6, 10, 3, pal.idx("outline"))
    else:
        rect(cv, 2, 5, 12, 3, body[2])
        rect(cv, 3, 4, 10, 1, body[2])
        rect(cv, 2, 8, 12, 1, pal.idx("outline"))
    if tier >= 2:                                  # iron bands / gold corners
        for x in (4, 11):
            rect(cv, x, 9, 1, 6, trim[2])
            if not opened:
                rect(cv, x, 4, 1, 4, trim[2])
    rect(cv, 7, 9, 2, 2, trim[-1])                 # lock plate
    outline(cv, pal)
    return cv


def barrel(pal: Palette) -> Canvas:
    wood, iron = pal.ramp("wood"), pal.ramp("stone")
    cv = Canvas.new(16, 16)
    rect(cv, 4, 3, 8, 12, wood[1])
    rect(cv, 3, 5, 10, 8, wood[1])
    rect(cv, 4, 5, 2, 8, wood[2])
    rect(cv, 11, 5, 2, 8, wood[0])
    rect(cv, 4, 3, 8, 1, wood[2])
    for y in (5, 11):
        rect(cv, 3, y, 10, 1, iron[1])
    outline(cv, pal)
    return cv


def crate(pal: Palette) -> Canvas:
    wood = pal.ramp("wood")
    cv = Canvas.new(16, 16)
    rect(cv, 2, 4, 12, 11, wood[1])
    rect(cv, 2, 4, 12, 2, wood[2])
    rect(cv, 2, 4, 2, 11, wood[2])
    rect(cv, 12, 6, 2, 9, wood[0])
    for i in range(8):
        cv.set(4 + i, 6 + i, wood[0])
    outline(cv, pal)
    return cv


def urn(pal: Palette) -> Canvas:
    st = pal.ramp("stone")
    cv = Canvas.new(16, 16)
    rect(cv, 6, 3, 4, 2, st[2])
    rect(cv, 5, 5, 6, 1, st[1])
    rect(cv, 4, 6, 8, 7, st[1])
    rect(cv, 4, 6, 2, 7, st[2])
    rect(cv, 10, 6, 2, 7, st[0])
    rect(cv, 5, 13, 6, 2, st[0])
    outline(cv, pal)
    return cv


def debris(pal: Palette, ramp: str) -> Canvas:
    r = pal.ramp(ramp)
    cv = Canvas.new(16, 16)
    for x, y, w, h, c in ((2, 12, 4, 2, 1), (7, 13, 5, 2, 0), (11, 10, 3, 2, 2), (5, 9, 2, 3, 2), (9, 7, 2, 2, 1)):
        rect(cv, x, y, w, h, r[c])
    outline(cv, pal)
    return cv


def gold_pile(pal: Palette, size: int) -> Canvas:
    g = pal.ramp("holy_gold")
    cv = Canvas.new(16, 16)
    coins = [(6, 11), (9, 12), (4, 12), (7, 9), (11, 11), (8, 10), (5, 10), (10, 9), (7, 7)]
    for x, y in coins[: (2, 5, 9)[size]]:
        rect(cv, x, y, 3, 2, g[1])
        cv.set(x, y, g[-1])
    outline(cv, pal)
    return cv


def glow(pal: Palette, ramp: str) -> Canvas:
    r = pal.ramp(ramp)
    cv = Canvas.new(16, 16)
    for y in range(7, 15):
        for x in range(1, 15):
            d = ((x - 7.5) / 7.0) ** 2 + ((y - 11) / 3.5) ** 2
            if d <= 1.0 and (x + y) % 2 == 0:
                cv.set(x, y, r[-1] if d < 0.4 else r[1])
    return cv


def beam(pal: Palette, ramp: str) -> Canvas:
    r = pal.ramp(ramp)
    cv = Canvas.new(8, 48)
    for y in range(48):
        for x in range(2, 6):
            if (x + y) % 2 == 0 and (y > 16 or (x + y) % 4 == 0):
                cv.set(x, y, r[-1] if x in (3, 4) else r[1])
    return cv


def generate(d: dict, rng: np.random.Generator, pal: Palette) -> tuple[list[Frame], list[Anim]]:
    k, key = d["kind"], d["id"]
    if k == "chest":
        return [Frame(f"{key}/closed", chest(pal, d["tier"], False), 0, 0),
                Frame(f"{key}/open", chest(pal, d["tier"], True), 0, 0)], []
    if k in ("barrel", "crate", "urn"):
        draw = {"barrel": barrel, "crate": crate, "urn": urn}[k]
        return [Frame(f"{key}/closed", draw(pal), 0, 0),
                Frame(f"{key}/break", debris(pal, "stone" if k == "urn" else "wood"), 0, 0)], []
    if k == "gold":
        return [Frame(f"{key}/{i}", gold_pile(pal, i), 0, 0) for i in range(3)], []
    if k == "glow":
        return [Frame(f"{key}/{n}", glow(pal, r), 0, 0) for n, r in RARITY_RAMP.items()], []
    return [Frame(f"{key}/{n}", beam(pal, r), 0, 0) for n, r in RARITY_RAMP.items()], []
