"""Art set `guild` (Step 56): the guild card icon in 7 rank frames (24x24), rank badges (12x12) and the 11 quest-type
icons (12x12, reused by Steps 57-58). Built with `python tools/art/gen_guild.py` (or build.py --set guild).
Step 56 follow-up: the building signs too (shop signs and the guild's door banners, 16x16, hung on a south wall tile)
and the matching map icons (12x12) the minimap / world map show on service buildings.

Keys (rank in lower case): icons/guild/card_<rank> (origin 0,0), status/guild_rank/<rank>, status/guild_type/<kind> (origin 0,0),
ui/sign/<kind> + ui/sign/guild_banner (origin bottom-left 0,16: drawn at the wall tile's bottom), status/map_bld/<kind> (origin 0,0).
Rank colours: F iron-grey, E copper, D bronze, C silver, B gold, A platinum-blue, S obsidian-violet.
Deterministic: fixed pixel shapes only. Contract: docs/systems/guild.md.
"""
from __future__ import annotations

import numpy as np

from atlas import Anim, Frame
from canvas import Canvas, line, outline, rect
from palette import Palette

SET = {"name": "guild", "group": "guild", "preload": True, "version": 1, "tint_slots": []}

RANKS = ("F", "E", "D", "C", "B", "A", "S")
TYPES = ("slay", "hunt", "clear_nest", "gather", "deliver", "escort", "investigate", "rescue", "defend", "bounty", "trial")
# dark -> light colour names per rank
RANK_RAMP = {
    "F": ["shade_1", "shade_2", "shade_3", "shade_4"],
    "E": ["brown_0", "rust", "fire_1", "fire_2"],
    "D": ["brown_1", "brown_3", "gold_1", "gold_2"],
    "C": ["shade_2", "shade_4", "shade_5", "linen_3"],
    "B": ["gold_0", "gold_2", "gold_3", "gold_4"],
    "A": ["cool_1", "cool_3", "cool_5", "cool_6"],
    "S": ["outline", "void_0", "void_1", "void_3"],
}
# 3 x 5 letters, rows top to bottom
GLYPHS = {
    "F": ["###", "#..", "##.", "#..", "#.."], "E": ["###", "#..", "##.", "#..", "###"],
    "D": ["##.", "#.#", "#.#", "#.#", "##."], "C": [".##", "#..", "#..", "#..", ".##"],
    "B": ["##.", "#.#", "##.", "#.#", "##."], "A": [".#.", "#.#", "###", "#.#", "#.#"],
    "S": [".##", "#..", ".#.", "..#", "##."],
}

# building signs: the pictogram of each kind (town_catalogue.SIGN_OF_KIND maps building kinds onto these)
SIGNS = ("guild", "smithy", "store", "inn", "alchemist", "bank", "temple", "mage", "library", "guard", "arena")

DEFINITIONS = (
    [{"id": f"ui/sign/{k}", "kind": "sign", "sign": k} for k in SIGNS]
    + [{"id": "ui/sign/guild_banner", "kind": "banner"}]
    + [{"id": f"status/map_bld/{k}", "kind": "map", "sign": k} for k in SIGNS]
    + [{"id": f"icons/guild/card_{r.lower()}", "kind": "card", "rank": r} for r in RANKS]
    + [{"id": f"status/guild_rank/{r.lower()}", "kind": "badge", "rank": r} for r in RANKS]
    + [{"id": f"status/guild_type/{t}", "kind": "type", "type": t} for t in TYPES]
)


def ramp(pal: Palette, rank: str) -> list[int]:
    return [pal.idx(n) for n in RANK_RAMP[rank]]


def glyph(cv: Canvas, rank: str, x: int, y: int, c: int, scale: int = 1) -> None:
    for j, row in enumerate(GLYPHS[rank]):
        for i, ch in enumerate(row):
            if ch == "#":
                rect(cv, x + i * scale, y + j * scale, scale, scale, c)


def card(pal: Palette, rank: str) -> Canvas:
    """A parchment card in a rank-coloured frame: the guild's sword-and-quill, the rank letter."""
    cv = Canvas.new(24, 24)
    r = ramp(pal, rank)
    linen = [pal.idx(n) for n in ("linen_0", "linen_1", "linen_2", "linen_3")]
    rect(cv, 2, 3, 20, 18, r[1])                     # frame
    rect(cv, 2, 3, 20, 1, r[3])
    rect(cv, 2, 3, 1, 18, r[2])
    rect(cv, 4, 5, 16, 14, linen[2])                 # parchment
    rect(cv, 4, 5, 16, 1, linen[3])
    rect(cv, 4, 18, 16, 1, linen[1])
    line(cv, 6, 7, 11, 13, pal.idx("shade_3"))       # sword
    rect(cv, 6, 9, 3, 1, pal.idx("gold_2"))
    line(cv, 11, 7, 6, 13, pal.idx("brown_1"))       # quill
    for y in (15, 17):                               # text lines
        rect(cv, 6, y, 7, 1, linen[0])
    rect(cv, 14, 8, 5, 8, r[0])                      # rank plate
    glyph(cv, rank, 15, 9, r[3])
    if rank == "S":                                  # obsidian sparkle
        cv.set(19, 4, pal.idx("void_3"))
        cv.set(3, 19, pal.idx("void_3"))
    outline(cv, pal)
    return cv


def badge(pal: Palette, rank: str) -> Canvas:
    """A small shield in the rank colour with the letter."""
    cv = Canvas.new(12, 12)
    r = ramp(pal, rank)
    rect(cv, 2, 1, 8, 7, r[1])
    rect(cv, 3, 8, 6, 1, r[1])
    rect(cv, 4, 9, 4, 1, r[1])
    rect(cv, 5, 10, 2, 1, r[1])
    rect(cv, 2, 1, 8, 1, r[2])
    rect(cv, 2, 1, 1, 7, r[2])
    glyph(cv, rank, 5, 2, pal.idx("outline") if rank in ("C", "B", "A") else pal.idx("linen_3"))   # light metals: dark letter
    outline(cv, pal)
    return cv


def qtype(pal: Palette, t: str) -> Canvas:
    cv = Canvas.new(12, 12)
    metal, wood, bone = pal.ramp("metal"), pal.ramp("wood"), pal.ramp("bone")
    red, green, gold = pal.ramp("cloth_red"), pal.ramp("grass_summer"), pal.ramp("holy_gold")
    if t == "slay":                                  # a sword
        for i in range(7):
            rect(cv, 9 - i, 1 + i, 2, 1, metal[-1])
        rect(cv, 2, 6, 4, 1, gold[2])
        rect(cv, 1, 9, 2, 2, wood[2])
        rect(cv, 3, 7, 1, 2, wood[2])
    elif t == "hunt":                                # bow and arrow
        for y in range(1, 11):
            x = 2 + abs(y - 5.5) // 2
            cv.set(int(x), y, wood[2])
        line(cv, 3, 1, 3, 10, bone[1])
        line(cv, 3, 6, 10, 6, wood[1])
        rect(cv, 9, 5, 2, 3, metal[-1])
    elif t == "clear_nest":                          # a nest with an egg
        rect(cv, 1, 7, 10, 3, wood[1])
        rect(cv, 2, 6, 8, 1, wood[2])
        rect(cv, 4, 3, 4, 4, bone[2])
        rect(cv, 4, 3, 2, 1, bone[-1])
        cv.set(7, 5, red[1])
    elif t == "gather":                              # a leaf on a stem
        rect(cv, 4, 2, 5, 6, green[2])
        rect(cv, 3, 3, 1, 4, green[2])
        line(cv, 4, 7, 8, 3, green[-1])
        line(cv, 3, 10, 5, 7, wood[1])
    elif t == "deliver":                             # a corded parcel
        rect(cv, 2, 3, 8, 7, wood[2])
        rect(cv, 2, 3, 8, 1, wood[-1])
        rect(cv, 5, 3, 2, 7, bone[1])
        rect(cv, 2, 6, 8, 1, bone[1])
    elif t == "escort":                              # two heads, one taller
        rect(cv, 2, 2, 3, 3, bone[2])
        rect(cv, 1, 5, 5, 6, metal[1])
        rect(cv, 7, 4, 3, 3, bone[2])
        rect(cv, 6, 7, 5, 4, red[2])
    elif t == "investigate":                         # a magnifying glass
        rect(cv, 2, 1, 6, 6, metal[2])
        rect(cv, 3, 2, 4, 4, pal.ramp("ghost_blue")[2])
        cv.set(3, 2, pal.idx("linen_3"))
        line(cv, 7, 7, 10, 10, wood[1])
        line(cv, 7, 8, 9, 10, wood[1])
    elif t == "rescue":                              # a heart
        rect(cv, 2, 3, 3, 3, red[2])
        rect(cv, 7, 3, 3, 3, red[2])
        rect(cv, 1, 4, 10, 3, red[2])
        rect(cv, 2, 7, 8, 1, red[2])
        rect(cv, 3, 8, 6, 1, red[2])
        rect(cv, 4, 9, 4, 1, red[2])
        rect(cv, 5, 10, 2, 1, red[2])
        cv.set(3, 4, red[-1])
    elif t == "defend":                              # a shield
        rect(cv, 2, 1, 8, 6, metal[2])
        rect(cv, 3, 7, 6, 2, metal[2])
        rect(cv, 4, 9, 4, 1, metal[2])
        rect(cv, 5, 10, 2, 1, metal[2])
        rect(cv, 5, 2, 2, 7, red[2])
        rect(cv, 3, 4, 6, 2, red[2])
    elif t == "bounty":                              # a wanted poster with a coin
        rect(cv, 1, 1, 8, 10, pal.idx("linen_2"))
        rect(cv, 3, 3, 4, 3, pal.idx("shade_2"))
        rect(cv, 2, 7, 6, 1, pal.idx("linen_0"))
        rect(cv, 2, 9, 4, 1, pal.idx("linen_0"))
        rect(cv, 7, 7, 4, 4, gold[2])
        cv.set(8, 8, gold[-1])
    else:                                            # trial: a star over crossed lines
        line(cv, 1, 10, 10, 1, metal[2])
        line(cv, 1, 1, 10, 10, metal[2])
        rect(cv, 4, 4, 4, 4, gold[2])
        rect(cv, 5, 2, 2, 8, gold[2])
        rect(cv, 2, 5, 8, 2, gold[2])
        cv.set(5, 5, gold[-1])
    outline(cv, pal)
    return cv


def picto(cv: Canvas, pal: Palette, k: str, x: int, y: int) -> None:
    """An 8x8 pictogram of a building kind at (x, y), no outline (the caller outlines the whole canvas)."""
    metal, wood, bone = pal.ramp("metal"), pal.ramp("wood"), pal.ramp("bone")
    red, gold, blue = pal.ramp("cloth_red"), pal.ramp("holy_gold"), pal.ramp("cloth_blue")
    green, purple = pal.ramp("cloth_green"), pal.ramp("cloth_purple")
    o = pal.idx("outline")

    def r(dx, dy, w, h, c):
        rect(cv, x + dx, y + dy, w, h, c)
    if k == "guild":                                 # sword over a quill, crossed
        line(cv, x + 1, y + 1, x + 6, y + 6, metal[-1])
        line(cv, x + 6, y + 1, x + 1, y + 6, gold[2])
        r(1, 5, 3, 1, gold[1])
        cv.set(x + 7, y + 7, wood[1])
    elif k == "smithy":                              # an anvil
        r(0, 2, 7, 2, metal[2])
        r(0, 2, 7, 1, metal[-1])
        r(6, 2, 2, 1, metal[1])
        r(2, 4, 3, 2, metal[1])
        r(1, 6, 5, 2, metal[1])
    elif k == "store":                               # a tied sack
        r(1, 3, 6, 5, wood[2])
        r(2, 2, 4, 1, wood[2])
        r(3, 0, 2, 2, wood[1])
        r(2, 1, 4, 1, red[2])
        r(2, 4, 2, 2, wood[3])
    elif k == "inn":                                 # a foaming mug
        r(1, 2, 5, 6, wood[2])
        r(1, 0, 5, 2, bone[3])
        r(6, 3, 2, 1, wood[1])
        r(7, 3, 1, 4, wood[1])
        r(6, 6, 2, 1, wood[1])
        r(2, 3, 1, 4, wood[3])
    elif k == "alchemist":                           # a round flask
        r(3, 0, 2, 3, bone[2])
        r(1, 3, 6, 5, green[2])
        r(2, 2, 4, 1, green[2])
        r(2, 4, 2, 1, green[3])
        cv.set(x + 3, y, o)
    elif k == "bank":                                # a stack of coins
        for i, yy in enumerate((5, 3, 1)):
            r(1 + (i % 2), yy, 5, 2, gold[1])
            r(1 + (i % 2), yy, 5, 1, gold[3])
        cv.set(x + 6, y + 6, gold[0])
    elif k == "temple":                              # the sun of the Empire
        r(2, 2, 4, 4, gold[2])
        r(3, 0, 2, 8, gold[1])
        r(0, 3, 8, 2, gold[1])
        r(3, 3, 2, 2, gold[3])
    elif k == "mage":                                # a four-point star
        r(3, 0, 2, 8, blue[3])
        r(0, 3, 8, 2, blue[3])
        r(2, 2, 4, 4, purple[2])
        r(3, 3, 2, 2, pal.idx("linen_3"))
    elif k == "library":                             # an open book
        r(0, 2, 4, 5, bone[2])
        r(4, 2, 4, 5, bone[3])
        r(0, 7, 8, 1, red[1])
        line(cv, x + 1, y + 3, x + 2, y + 3, bone[0])
        line(cv, x + 5, y + 4, x + 6, y + 4, bone[0])
    elif k == "guard":                               # a shield with a stripe
        r(1, 0, 6, 5, metal[2])
        r(2, 5, 4, 2, metal[2])
        r(3, 7, 2, 1, metal[2])
        r(3, 0, 2, 7, red[2])
    else:                                            # arena: crossed swords
        line(cv, x, y, x + 7, y + 7, metal[-1])
        line(cv, x + 7, y, x, y + 7, metal[-1])
        r(1, 5, 2, 2, wood[1])
        r(5, 5, 2, 2, wood[1])


def sign(pal: Palette, k: str) -> Canvas:
    """A hanging shop sign on a 16x16 wall tile: an iron bracket from the wall, a framed board with the pictogram.
    The top 3 px stay empty (the roof eave covers them)."""
    cv = Canvas.new(16, 16)
    wood, metal = pal.ramp("wood"), pal.ramp("metal")
    rect(cv, 1, 3, 14, 1, metal[1])                  # bracket arm
    rect(cv, 1, 3, 1, 3, metal[1])
    rect(cv, 3, 4, 1, 1, metal[2])                   # chains
    rect(cv, 12, 4, 1, 1, metal[2])
    rect(cv, 2, 5, 12, 10, wood[1])                  # board + frame
    rect(cv, 2, 5, 12, 1, wood[3])
    rect(cv, 2, 5, 1, 10, wood[2])
    rect(cv, 3, 6, 10, 8, pal.idx("linen_1") if k in ("smithy", "guard", "arena") else wood[0])
    picto(cv, pal, k, 4, 6)
    outline(cv, pal)
    return cv


def banner(pal: Palette) -> Canvas:
    """The guild's door banner: a blue cloth on a gilded rod, a gold border and the guild's crossed sword and quill,
    a swallow-tail hem. Hung on both sides of a guild door."""
    cv = Canvas.new(16, 16)
    blue, gold = pal.ramp("cloth_blue"), pal.ramp("holy_gold")
    rect(cv, 2, 3, 12, 1, gold[1])                   # rod
    rect(cv, 2, 3, 1, 1, gold[3])
    rect(cv, 3, 4, 10, 10, blue[1])                  # cloth
    rect(cv, 3, 4, 1, 10, blue[2])
    rect(cv, 3, 4, 10, 1, gold[2])                   # gold border
    rect(cv, 3, 13, 10, 1, gold[1])
    rect(cv, 3, 14, 4, 1, blue[1])                   # swallow tail
    rect(cv, 9, 14, 4, 1, blue[1])
    rect(cv, 3, 15, 2, 1, blue[0])
    rect(cv, 11, 15, 2, 1, blue[0])
    picto(cv, pal, "guild", 4, 5)
    outline(cv, pal)
    return cv


def map_icon(pal: Palette, k: str) -> Canvas:
    """12x12 map marker: a dark round plate with a light rim and the pictogram."""
    cv = Canvas.new(12, 12)
    plate, rim = pal.idx("shade_1"), pal.idx("linen_2")
    rect(cv, 1, 2, 10, 8, rim)
    rect(cv, 2, 1, 8, 10, rim)
    rect(cv, 2, 2, 8, 8, plate)
    picto(cv, pal, k, 2, 2)
    outline(cv, pal)
    return cv


def generate(d: dict, rng: np.random.Generator, pal: Palette) -> tuple[list[Frame], list[Anim]]:
    k = d["kind"]
    if k == "sign":
        return [Frame(d["id"], sign(pal, d["sign"]), 0, 16)], []
    if k == "banner":
        return [Frame(d["id"], banner(pal), 0, 16)], []
    if k == "map":
        return [Frame(d["id"], map_icon(pal, d["sign"]), 0, 0)], []
    if k == "card":
        return [Frame(d["id"], card(pal, d["rank"]), 0, 0)], []
    if k == "badge":
        return [Frame(d["id"], badge(pal, d["rank"]), 0, 0)], []
    return [Frame(d["id"], qtype(pal, d["type"]), 0, 0)], []


def check_guild_doc(doc: dict) -> list[str]:
    """7 cards (24x24), 7 badges and 11 type icons (12x12)."""
    errs = []
    frames = {f["key"]: f for f in doc.get("frames", [])}
    for r in RANKS:
        for key, size in ((f"icons/guild/card_{r.lower()}", 24), (f"status/guild_rank/{r.lower()}", 12)):
            f = frames.get(key)
            if f is None or (f["w"], f["h"]) != (size, size):
                errs.append(f"{key}: missing or not {size}x{size}")
    for t in TYPES:
        f = frames.get(f"status/guild_type/{t}")
        if f is None or (f["w"], f["h"]) != (12, 12):
            errs.append(f"status/guild_type/{t}: missing or not 12x12")
    for k in SIGNS:
        for key, size in ((f"ui/sign/{k}", 16), (f"status/map_bld/{k}", 12)):
            f = frames.get(key)
            if f is None or (f["w"], f["h"]) != (size, size):
                errs.append(f"{key}: missing or not {size}x{size}")
    if "ui/sign/guild_banner" not in frames:
        errs.append("ui/sign/guild_banner: missing")
    return errs
