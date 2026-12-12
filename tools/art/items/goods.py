"""goods.py - consumables, food, materials, keys, tomes, soul gems, bags and trophies (Step 30). Each template is
fn(cv, pal, variant). No blood and no organs (ART_BIBLE §1)."""
from __future__ import annotations

from canvas import Canvas
from palette import Palette

from .parts import box, disc, dots, flat, paint, poly, ramp, stroke, texture

POTION_COLOURS = {"red": "red", "blue": "ghost", "green": "necro", "purple": "void", "gold": "gold"}


def _cork(cv: Canvas, pal: Palette, x: int, y: int, w: int) -> None:
    paint(cv, box(x, y, w, 3), ramp(pal, "wood"))


def potion_small(cv: Canvas, pal: Palette, c: str) -> None:
    glass, liq = ramp(pal, "frost"), ramp(pal, POTION_COLOURS[c])
    paint(cv, poly((10, 6), (15, 6), (16, 19), (14, 22), (11, 22), (9, 19)), glass)
    paint(cv, poly((10, 11), (15, 11), (15, 19), (14, 21), (11, 21), (10, 19)), liq)
    _cork(cv, pal, 10, 3, 5)


def potion_medium(cv: Canvas, pal: Palette, c: str) -> None:
    glass, liq = ramp(pal, "frost"), ramp(pal, POTION_COLOURS[c])
    paint(cv, disc(12, 15, 8, 7.5) | box(10, 5, 5, 6), glass)
    paint(cv, disc(12, 15.5, 6.5, 6) & box(0, 12, 24, 12), liq)
    dots(cv, [(8, 11), (9, 10), (8, 12)], pal.idx("cool_6"))
    _cork(cv, pal, 10, 2, 5)
    paint(cv, box(9, 5, 7, 2), ramp(pal, "brass"))


def potion_large(cv: Canvas, pal: Palette, c: str) -> None:
    glass, liq = ramp(pal, "frost"), ramp(pal, POTION_COLOURS[c])
    paint(cv, poly((9, 6), (15, 6), (21, 12), (21, 22), (3, 22), (3, 12)), glass)
    paint(cv, poly((5, 12), (19, 12), (19, 21), (5, 21)), liq)
    paint(cv, box(8, 14, 9, 6), ramp(pal, "linen"))
    paint(cv, disc(12.5, 17, 2), liq, False)
    paint(cv, box(10, 3, 5, 4), glass)
    _cork(cv, pal, 9, 1, 7)


def scroll(cv: Canvas, pal: Palette, c: str) -> None:
    paper = ramp(pal, "linen")
    seal = ramp(pal, {"linen": "red", "purple": "void", "green": "necro", "gold": "gold"}[c])
    paint(cv, box(6, 5, 12, 14), paper)
    for y in (8, 11):
        flat(cv, stroke([(8, y), (15, y)]), paper[0])
    paint(cv, box(3, 2, 18, 4), paper)
    paint(cv, box(3, 18, 18, 4), paper)
    paint(cv, disc(14, 15, 3.2), seal)
    paint(cv, stroke([(14, 18), (17, 22)], 2), seal, False)


def food(cv: Canvas, pal: Palette, kind: str) -> None:
    if kind == "bread":
        paint(cv, disc(12, 14, 10, 6.5), ramp(pal, "tan"))
        for x in (6, 11, 16):
            paint(cv, stroke([(x, 13), (x + 3, 9)]), ramp(pal, "linen"), False)
    elif kind == "cheese":
        r = ramp(pal, "gold")
        paint(cv, poly((2, 11), (21, 6), (22, 17), (2, 20)), r)
        paint(cv, poly((2, 11), (14, 5), (21, 6)), [r[1], r[2], r[3], r[3]])
        for x, y in ((7, 15), (14, 12), (17, 16)):
            flat(cv, disc(x, y, 1.6), r[0])
    elif kind == "apple":
        paint(cv, disc(9, 14, 6, 7) | disc(15, 14, 6, 7), ramp(pal, "red"))
        paint(cv, stroke([(12, 8), (13, 3)]), ramp(pal, "wood"))
        paint(cv, poly((13, 5), (18, 2), (20, 5), (16, 6)), ramp(pal, "grass"))
    elif kind in ("meat_raw", "meat_cooked"):
        raw = kind == "meat_raw"
        paint(cv, stroke([(4, 20), (10, 14)], 3), ramp(pal, "bone"))
        paint(cv, disc(3.5, 18.5, 2) | disc(6, 21, 2), ramp(pal, "bone"))
        paint(cv, disc(14, 10, 8, 7), ramp(pal, "red" if raw else "brown"))
        paint(cv, stroke([(11, 12), (15, 7)]) | stroke([(15, 13), (19, 9)]), ramp(pal, "linen" if raw else "tan"), False)
    elif kind in ("fish_raw", "fish_cooked"):
        r = ramp(pal, "steel" if kind == "fish_raw" else "tan")
        paint(cv, disc(10, 12, 9, 5.5), r)
        paint(cv, poly((17, 12), (23, 6), (21, 12), (23, 18)), r)
        flat(cv, box(4, 10, 2, 2), pal.idx("outline"))
        for x in (9, 13):
            flat(cv, stroke([(x, 9), (x + 2, 12), (x, 15)]), r[0] if kind == "fish_raw" else pal.idx("brown_0"))
    elif kind == "stew":
        paint(cv, disc(12, 12, 10, 9) & box(0, 12, 24, 12), ramp(pal, "wood"))
        paint(cv, disc(12, 12, 10, 3.5), ramp(pal, "wood"))
        paint(cv, disc(12, 12, 8, 2.4), ramp(pal, "brown"))
        dots(cv, [(8, 11), (13, 12), (16, 11)], pal.idx("fire_3"))
        flat(cv, stroke([(9, 7), (10, 5), (9, 2)]) | stroke([(14, 7), (15, 5), (14, 2)]), pal.idx("linen_2"))
    elif kind == "mushroom":
        paint(cv, poly((9, 11), (15, 11), (16, 21), (8, 21)), ramp(pal, "linen"))
        paint(cv, disc(12, 11, 10, 8) & box(0, 0, 24, 13), ramp(pal, "brown"))
        dots(cv, [(7, 8), (8, 8), (13, 6), (17, 10)], pal.idx("linen_3"))
    elif kind == "turnip":
        paint(cv, disc(12, 15, 7, 6) | poly((9, 18), (15, 18), (12, 23)), ramp(pal, "linen"))
        paint(cv, disc(12, 11, 6, 3), ramp(pal, "purple"))
        paint(cv, poly((11, 9), (5, 2), (10, 4), (12, 1), (14, 4), (19, 2), (13, 9)), ramp(pal, "grass"))
    elif kind == "carrot":
        r = ramp(pal, "copper")
        paint(cv, poly((13, 7), (18, 11), (4, 22), (3, 21)), r)
        for x, y in ((11, 13), (8, 17)):
            flat(cv, stroke([(x, y), (x + 2, y + 1)]), r[0])
        paint(cv, poly((14, 9), (13, 2), (16, 5), (19, 1), (19, 5), (23, 4), (17, 10)), ramp(pal, "grass"))
    elif kind == "egg":
        paint(cv, disc(9, 13, 5.5, 7.5), ramp(pal, "linen"))
        paint(cv, disc(16, 16, 5, 6.5), ramp(pal, "tan"))
        dots(cv, [(15, 15), (18, 18), (7, 15)], pal.idx("brown_2"))


def bandage(cv: Canvas, pal: Palette, kind: str) -> None:
    if kind == "linen":
        r = ramp(pal, "linen")
        paint(cv, poly((9, 13), (20, 18), (22, 22), (18, 22), (7, 18)), r)
        paint(cv, disc(10, 11, 8, 8), r)
        for rr in (5, 2):
            flat(cv, disc(10, 11, rr) & ~disc(10, 11, rr - 1), r[0])
    else:                       # salve jar
        paint(cv, poly((5, 9), (19, 9), (20, 12), (19, 21), (5, 21), (4, 12)), ramp(pal, "tan"))
        paint(cv, box(4, 5, 17, 5), ramp(pal, "wood"))
        paint(cv, disc(12, 15.5, 4), ramp(pal, "necro"))
        flat(cv, box(11, 13, 2, 6) | box(9, 15, 6, 2), pal.idx("linen_3"))


def ore(cv: Canvas, pal: Palette, m: str) -> None:
    rock = ramp(pal, "coal" if m == "coal" else "grey")
    vein = ramp(pal, "iron" if m == "coal" else "steel" if m == "iron" else "void" if m == "darksteel" else m)
    paint(cv, poly((3, 14), (7, 7), (13, 5), (19, 9), (22, 16), (18, 21), (6, 21)), rock)
    for pts in (((7, 10), (11, 8), (12, 12), (8, 13)), ((14, 12), (18, 11), (19, 15), (15, 16)),
                ((9, 16), (13, 15), (13, 19), (10, 19))):
        paint(cv, poly(*pts), vein)


def ingot(cv: Canvas, pal: Palette, m: str) -> None:
    r = ramp(pal, m)
    paint(cv, poly((2, 15), (8, 9), (22, 9), (17, 15)), [r[1], r[2], r[3], r[3]])
    paint(cv, poly((2, 15), (17, 15), (17, 20), (3, 20)), r)
    paint(cv, poly((17, 15), (22, 9), (22, 13), (17, 20)), [r[0], r[0], r[1], r[2]], False)


def hide(cv: Canvas, pal: Palette, kind: str) -> None:
    if kind == "scrap":
        paint(cv, poly((3, 6), (11, 4), (14, 8), (12, 13), (5, 14)), ramp(pal, "leather"))
        paint(cv, poly((11, 12), (21, 10), (20, 20), (14, 18), (9, 21)), ramp(pal, "tan"))
        dots(cv, [(6, 7), (8, 11), (17, 13), (14, 16)], pal.idx("linen_2"))
        return
    r = ramp(pal, {"plain": "tan", "thick": "brown", "scaled": "green"}[kind])
    m = poly((4, 2), (9, 5), (15, 5), (20, 2), (22, 7), (18, 10), (18, 15), (22, 20), (18, 22), (14, 19), (10, 19),
             (6, 22), (2, 20), (6, 15), (6, 10), (2, 7))
    paint(cv, m, r)
    texture(cv, m, r, {"plain": "leather", "thick": "cloth", "scaled": "mail"}[kind])


def bone(cv: Canvas, pal: Palette, kind: str) -> None:
    r = ramp(pal, "bone")
    if kind == "fragment":
        paint(cv, stroke([(4, 16), (11, 9)], 3), r)
        paint(cv, disc(3.5, 15, 2.2) | disc(5.5, 18, 2.2), r)
        paint(cv, poly((12, 14), (20, 12), (17, 16), (21, 20), (13, 18)), r)
    elif kind == "long":
        paint(cv, stroke([(6, 18), (17, 7)], 3), r)
        paint(cv, disc(4.5, 17, 2.8) | disc(7.5, 20, 2.8) | disc(17, 4.5, 2.8) | disc(20, 7.5, 2.8), r)
    elif kind == "skull":
        paint(cv, disc(12, 10, 9, 8) | box(8, 14, 9, 7), r)
        flat(cv, disc(8.5, 11, 2.8) | disc(15.5, 11, 2.8), pal.idx("outline"))
        flat(cv, poly((12, 13), (14, 16), (10, 16)), pal.idx("outline"))
        for x in (10, 12, 14):
            flat(cv, box(x, 19, 1, 2), pal.idx("outline"))
    else:                       # rib: three curved ribs on a spine
        paint(cv, box(3, 3, 3, 18), r)
        for y in (4, 10, 16):
            paint(cv, stroke([(6, y + 1), (11, y), (17, y + 1), (20, y + 4)], 2), r, False)


def cloth(cv: Canvas, pal: Palette, kind: str) -> None:
    r = ramp(pal, {"linen": "linen", "wool": "brown", "silk": "frost", "shadow": "purple"}[kind])
    paint(cv, poly((3, 9), (17, 5), (22, 10), (22, 16), (8, 21), (3, 15)), r)
    paint(cv, poly((3, 9), (17, 5), (22, 10), (8, 15)), [r[1], r[2], r[3], r[3]])
    flat(cv, stroke([(8, 15), (8, 20)]), r[0])
    flat(cv, stroke([(9, 18), (21, 13)]), r[0])


def herb(cv: Canvas, pal: Palette, kind: str) -> None:
    g = ramp(pal, "grass")
    if kind == "root":
        paint(cv, poly((9, 8), (15, 8), (14, 14), (20, 20), (13, 17), (12, 23), (10, 16), (4, 19), (10, 13)), ramp(pal, "tan"))
        paint(cv, poly((11, 8), (7, 2), (12, 4), (17, 2), (13, 8)), g)
        return
    if kind == "mooncap":
        for x, y, s in ((8, 10, 6), (17, 15, 4)):
            paint(cv, box(x - 1, y, 3, 22 - y), ramp(pal, "linen"))
            paint(cv, disc(x, y, s, s - 1) & box(0, 0, 24, y + 1), ramp(pal, "ghost"))
        return
    paint(cv, stroke([(11, 22), (12, 8)], 2), g, False)
    paint(cv, poly((11, 18), (4, 17), (2, 11), (8, 13)), g)
    paint(cv, poly((13, 15), (19, 14), (22, 8), (16, 10)), g)
    if kind == "leaf":
        paint(cv, poly((12, 1), (17, 7), (12, 13), (8, 7)), g)
    elif kind == "nightshade":
        for x, y in ((9, 6), (15, 7), (12, 3)):
            paint(cv, disc(x, y, 2.8), ramp(pal, "void"))
    elif kind == "frostbell":
        paint(cv, poly((8, 3), (16, 3), (18, 11), (14, 9), (12, 11), (10, 9), (6, 11)), ramp(pal, "ghost"))
    else:                       # a flower head in the variant colour
        f = ramp(pal, {"bloodwort": "red", "sunpetal": "gold", "gravebloom": "linen"}[kind])
        for x, y in ((12, 3), (8, 6), (16, 6), (10, 10), (14, 10)):
            paint(cv, disc(x, y, 2.8), f)
        paint(cv, disc(12, 7, 2.2), ramp(pal, "brown" if kind == "sunpetal" else "gold"))


def essence(cv: Canvas, pal: Palette, kind: str) -> None:
    r = ramp(pal, {"death": "necro", "frost": "frost", "fire": "fire", "void": "void", "holy": "gold"}[kind])
    paint(cv, poly((12, 2), (15, 8), (20, 11), (21, 17), (16, 21), (8, 21), (4, 16), (5, 11), (9, 12)), r)
    paint(cv, disc(12, 15.5, 4.2), [r[1], r[2], r[3], r[3]])
    dots(cv, [(4, 5), (19, 4), (21, 8), (3, 21)], r[2])


def gel(cv: Canvas, pal: Palette, c: str) -> None:
    r = ramp(pal, {"green": "necro", "blue": "ghost", "red": "red", "purple": "void"}[c])
    paint(cv, disc(12, 15, 10, 7) | disc(10, 10, 5, 5) | disc(19, 20, 3, 2), r)
    dots(cv, [(7, 9), (8, 8), (7, 10), (15, 14)], pal.idx("linen_3"))


def key(cv: Canvas, pal: Palette, m: str) -> None:
    r = ramp(pal, m)
    paint(cv, stroke([(9, 15), (19, 5)], 2), r)
    paint(cv, disc(7, 17, 5.5) & ~disc(7, 17, 2.2), r)
    paint(cv, poly((15, 9), (19, 13), (21, 11), (17, 7)), r)
    paint(cv, poly((18, 6), (21, 9), (23, 7), (20, 4)), r)


def tome(cv: Canvas, pal: Palette, c: str) -> None:
    """A closed book seen from the front, with a ribbon (the open grimoire is the weapon)."""
    r = ramp(pal, c)
    paint(cv, box(18, 4, 3, 18), ramp(pal, "linen"))
    paint(cv, box(4, 2, 15, 20), r)
    paint(cv, box(4, 2, 3, 20), [r[0], r[0], r[1], r[2]], False)
    paint(cv, disc(13, 10, 4), ramp(pal, "red" if c == "gold" else "gold"))
    flat(cv, box(12, 9, 2, 2), pal.idx("outline"))
    for y in (3, 19):
        paint(cv, box(15, y, 4, 2), ramp(pal, "brass"))
    paint(cv, poly((9, 17), (12, 17), (12, 23), (10, 21), (9, 23)), ramp(pal, "linen" if c == "red" else "red"))


def soulgem(cv: Canvas, pal: Palette, size: str) -> None:
    g, glow = ramp(pal, "ghost"), ramp(pal, "necro")
    shape = {
        "chip": poly((11, 8), (17, 13), (13, 19), (8, 15)),
        "shard": poly((13, 2), (17, 10), (13, 22), (8, 14)),
        "stone": poly((8, 5), (16, 5), (20, 12), (16, 20), (8, 20), (4, 12)),
        "prism": poly((12, 1), (19, 8), (19, 17), (12, 23), (5, 17), (5, 8)),
        "heart": poly((12, 6), (16, 2), (22, 6), (22, 11), (12, 22), (2, 11), (2, 6), (8, 2)),
    }[size]
    paint(cv, shape, g)
    paint(cv, disc(12.5, 12.5, {"chip": 1.6, "shard": 2.0, "stone": 3.2, "prism": 3.8, "heart": 4.2}[size]), glow)
    flat(cv, stroke([(8, 11), (11, 8)]) & shape, pal.idx("cool_6"))
    if size in ("prism", "heart"):
        dots(cv, [(2, 2), (21, 20), (3, 20), (21, 2)], glow[3])


def bag(cv: Canvas, pal: Palette, kind: str) -> None:
    if kind == "pouch":
        r = ramp(pal, "tan")
        paint(cv, disc(12, 15, 8, 7), r)
        paint(cv, poly((7, 4), (10, 6), (12, 3), (14, 6), (17, 4), (15, 10), (9, 10)), r)
        paint(cv, box(8, 9, 9, 2), ramp(pal, "red"))
    elif kind == "satchel":
        r = ramp(pal, "leather")
        flat(cv, stroke([(4, 10), (8, 3), (16, 3), (20, 10)]), r[2])
        paint(cv, box(3, 9, 18, 12), r)
        paint(cv, poly((3, 9), (21, 9), (18, 15), (6, 15)), ramp(pal, "tan"))
        paint(cv, box(11, 14, 3, 4), ramp(pal, "brass"))
    elif kind == "backpack":
        paint(cv, disc(12, 8, 8, 6) | box(4, 8, 17, 14), ramp(pal, "green"))
        paint(cv, box(7, 13, 11, 7), ramp(pal, "leather"))
        paint(cv, box(2, 12, 2, 8) | box(21, 12, 2, 8), ramp(pal, "leather"))
        paint(cv, box(6, 2, 13, 4), ramp(pal, "tan"))
    else:                       # grave sack
        r = ramp(pal, "black")
        paint(cv, poly((9, 7), (15, 7), (21, 14), (21, 22), (3, 22), (3, 14)), r)
        paint(cv, poly((8, 2), (12, 4), (16, 2), (14, 8), (10, 8)), r)
        paint(cv, box(9, 6, 7, 2), ramp(pal, "bone"))
        paint(cv, disc(12, 15, 3.5), ramp(pal, "bone"))
        dots(cv, [(10, 15), (13, 15)], pal.idx("necro_3"))


def trophy(cv: Canvas, pal: Palette, kind: str) -> None:
    b = ramp(pal, "bone")
    if kind == "rat_tail":
        paint(cv, stroke([(3, 5), (5, 4), (12, 6), (14, 11), (9, 15), (8, 19), (13, 21), (21, 18)], 2),
              ramp(pal, "skin_tan"), False)
        paint(cv, disc(3.5, 5.5, 2.6), ramp(pal, "grey"))
    elif kind == "bat_wing":
        r = ramp(pal, "purple")
        paint(cv, poly((2, 4), (12, 5), (22, 11), (18, 12), (19, 19), (14, 15), (12, 21), (9, 14), (3, 17), (5, 10)), r)
        paint(cv, stroke([(2, 4), (12, 6), (21, 11)]), ramp(pal, "brown"), False)
        flat(cv, stroke([(12, 6), (12, 18)]) | stroke([(8, 6), (5, 15)]), r[0])
    elif kind == "feather":
        r = ramp(pal, "black")
        paint(cv, poly((20, 2), (22, 7), (18, 14), (11, 19), (6, 18), (7, 12), (13, 5)), r)
        flat(cv, stroke([(3, 22), (19, 4)]), pal.idx("linen_2"))
        for x, y in ((9, 15), (13, 11), (17, 7)):
            flat(cv, stroke([(x, y), (x - 3, y - 1)]), r[0])
    elif kind == "wolf_pelt":
        r = ramp(pal, "grey")
        m = poly((12, 1), (15, 5), (20, 4), (19, 9), (22, 14), (18, 14), (20, 21), (15, 18), (12, 23), (9, 18), (4, 21),
                 (6, 14), (2, 14), (5, 9), (4, 4), (9, 5))
        paint(cv, m, r)
        texture(cv, m, r, "cloth")
        dots(cv, [(10, 5), (14, 5)], pal.idx("outline"))
        flat(cv, stroke([(12, 8), (12, 18)]), r[3])
    elif kind == "tusk":
        paint(cv, poly((4, 19), (10, 15), (15, 10), (17, 2), (21, 8), (19, 15), (13, 20), (7, 23)), b)
        paint(cv, poly((3, 18), (8, 15), (12, 20), (7, 23)), ramp(pal, "brown"))
    elif kind == "silk":
        r = ramp(pal, "frost")
        paint(cv, disc(12, 12, 9, 7), r)
        for x in (5, 9, 13, 17):
            flat(cv, stroke([(x, 7), (x + 3, 17)]), r[0])
        paint(cv, box(10, 3, 5, 3) | box(10, 18, 5, 3), ramp(pal, "wood"))
        flat(cv, stroke([(20, 13), (22, 18), (20, 22)]), r[3])
    elif kind == "flesh":       # a rotting scrap wrapped in a rag
        paint(cv, poly((4, 12), (9, 5), (17, 6), (21, 13), (17, 20), (8, 20)), ramp(pal, "poison"))
        paint(cv, poly((3, 13), (21, 9), (22, 14), (5, 19)), ramp(pal, "linen"))
        dots(cv, [(9, 8), (14, 9), (13, 18), (2, 21), (21, 3)], pal.idx("outline"))
    elif kind == "trinket":
        flat(cv, stroke([(5, 2), (12, 8), (19, 2)]), pal.idx("brown_3"))
        paint(cv, disc(12, 12, 4) & ~disc(12, 12, 1.5), ramp(pal, "brass"))
        paint(cv, poly((8, 15), (11, 15), (9, 22)), b)
        paint(cv, poly((13, 15), (17, 15), (16, 22)), ramp(pal, "red"))
    elif kind == "badge":
        paint(cv, poly((4, 3), (20, 3), (20, 12), (12, 22), (4, 12)), ramp(pal, "copper"))
        paint(cv, stroke([(7, 6), (16, 15)], 2), ramp(pal, "iron"))
        paint(cv, stroke([(16, 6), (7, 15)], 2), ramp(pal, "iron"))
    elif kind == "dust":
        r = ramp(pal, "grey")
        paint(cv, poly((2, 20), (8, 13), (12, 10), (16, 14), (22, 20), (18, 22), (6, 22)), r)
        dots(cv, [(9, 16), (14, 15), (11, 19), (17, 19), (7, 20)], r[3])
        dots(cv, [(8, 6), (14, 3), (17, 8), (11, 7)], pal.idx("necro_3"))
    elif kind == "fang":
        paint(cv, poly((4, 3), (11, 3), (12, 10), (9, 21), (6, 12)), b)
        paint(cv, poly((13, 5), (20, 5), (18, 13), (14, 19), (13, 11)), b)
    elif kind == "claw":
        for dx in (0, 6, 12):
            paint(cv, poly((3 + dx, 6), (7 + dx, 4), (9 + dx, 12), (7 + dx, 21), (6 + dx, 13)), ramp(pal, "coal"))
        paint(cv, box(3, 3, 17, 4), ramp(pal, "brown"))
    elif kind == "horn":
        paint(cv, poly((3, 5), (8, 3), (16, 7), (21, 14), (21, 22), (16, 16), (11, 13), (4, 11)), ramp(pal, "tan"))
        for x, y in ((8, 5), (12, 7), (16, 10)):
            flat(cv, stroke([(x, y), (x - 2, y + 5)]), pal.idx("brown_1"))
    elif kind == "ichor_vial":
        paint(cv, poly((9, 6), (15, 6), (17, 10), (17, 22), (7, 22), (7, 10)), ramp(pal, "grey"))
        paint(cv, box(9, 12, 7, 9), ramp(pal, "ichor"))
        paint(cv, box(8, 2, 9, 4), ramp(pal, "coal"))
        dots(cv, [(8, 11), (8, 12)], pal.idx("linen_3"))
    elif kind == "scale":      # one large ridged scale with growth rings
        r = ramp(pal, "necro")
        m = poly((12, 2), (19, 6), (21, 13), (17, 19), (12, 23), (7, 19), (3, 13), (5, 6))
        paint(cv, m, [r[0], r[1], r[2], r[3]])
        for w, y in ((7, 17), (5, 13), (3, 9)):
            flat(cv, stroke([(12 - w, y - 3), (12, y), (12 + w, y - 3)]) & m, r[0])
        flat(cv, stroke([(12, 4), (12, 20)]), r[3])


def supply(cv: Canvas, pal: Palette, kind: str) -> None:
    """Step 34 crafting supplies: wood, fat, vial, campfire kit, bone charm; Step 54: oil flask, fire bomb."""
    wood = ramp(pal, "wood")
    if kind == "wood":
        for y in (6, 13):
            paint(cv, box(3, y, 15, 6), wood)
            paint(cv, disc(18, y + 2.5, 3, 3), ramp(pal, "tan"))
            dots(cv, [(18, y + 2)], pal.idx("brown_2"))
    elif kind == "fat":
        r = ramp(pal, "linen")           # a pale slab with two pink streaks of meat and a rind
        paint(cv, poly((3, 10), (16, 6), (21, 10), (21, 17), (8, 21), (3, 17)), r)
        paint(cv, poly((3, 10), (16, 6), (21, 10), (8, 14)), [r[1], r[2], r[3], r[3]])
        for y in (16, 19):
            flat(cv, stroke([(9, y), (20, y - 4)]), pal.idx("red_2"))
        flat(cv, stroke([(3, 10), (8, 14), (21, 10)]), pal.idx("brown_2"))
    elif kind == "vial":
        r = ramp(pal, "frost")
        paint(cv, box(10, 7, 5, 4), r)
        paint(cv, poly((9, 10), (16, 10), (18, 14), (18, 19), (15, 22), (10, 22), (7, 19), (7, 14)), r)
        flat(cv, stroke([(9, 14), (9, 19)]), r[3])
        paint(cv, box(9, 4, 7, 4), wood)
    elif kind == "campfire":
        for x, y in ((5, 19), (9, 21), (15, 21), (19, 19)):
            paint(cv, disc(x, y, 2.8, 2.2), ramp(pal, "grey"))
        paint(cv, stroke([(4, 13), (19, 19)], 3), wood)
        paint(cv, stroke([(20, 13), (5, 19)], 3), wood)
        paint(cv, poly((12, 2), (16, 9), (15, 13), (9, 13), (8, 8), (11, 9)), ramp(pal, "gold"))
    elif kind == "oilflask":     # a stoppered clay flask with a rag wick
        paint(cv, poly((10, 7), (15, 7), (16, 10), (19, 14), (18, 20), (15, 22), (9, 22), (6, 20), (5, 14), (9, 10)), ramp(pal, "tan"))
        paint(cv, box(9, 5, 7, 3), wood)
        paint(cv, stroke([(12, 5), (16, 2), (19, 3)], 2), ramp(pal, "linen"))
        flat(cv, stroke([(7, 16), (17, 16)]), pal.idx("brown_2"))
    elif kind == "firebomb":     # a tarred ball with a lit fuse
        paint(cv, disc(11, 15, 7, 7), ramp(pal, "grey"))
        flat(cv, stroke([(5, 14), (17, 17)]), pal.idx("brown_2"))
        flat(cv, stroke([(9, 9), (13, 21)]), pal.idx("brown_2"))
        paint(cv, stroke([(14, 9), (17, 6), (19, 6)], 2), ramp(pal, "linen"))
        paint(cv, poly((19, 1), (22, 5), (20, 8), (18, 5)), ramp(pal, "gold"))
    else:                       # bone charm on a cord
        flat(cv, stroke([(5, 2), (12, 9), (19, 2)]), pal.idx("brown_2"))
        r = ramp(pal, "bone")
        paint(cv, disc(12, 14, 6, 6), r)
        flat(cv, box(8, 12, 3, 3) | box(14, 12, 3, 3), pal.idx("outline"))
        flat(cv, box(12, 16, 1, 2), pal.idx("outline"))
        paint(cv, poly((9, 19), (11, 23), (12, 19)), r)
        paint(cv, poly((13, 19), (14, 23), (16, 19)), r)


# template -> (function, variants). Frame name = <template>_<variant>.
GOODS = {
    "potion_small": (potion_small, tuple(POTION_COLOURS)), "potion_medium": (potion_medium, tuple(POTION_COLOURS)),
    "potion_large": (potion_large, tuple(POTION_COLOURS)), "scroll": (scroll, ("linen", "purple", "green", "gold")),
    "food": (food, ("bread", "cheese", "apple", "meat_raw", "meat_cooked", "fish_raw", "fish_cooked", "stew", "mushroom",
                    "turnip", "carrot", "egg")),
    "bandage": (bandage, ("linen", "salve")),
    "supply": (supply, ("wood", "fat", "vial", "campfire", "charm", "oilflask", "firebomb")),
    "ore": (ore, ("iron", "copper", "silver", "gold", "darksteel", "coal")),
    "ingot": (ingot, ("iron", "copper", "silver", "gold", "steel", "darksteel")),
    "hide": (hide, ("scrap", "plain", "thick", "scaled")), "bone": (bone, ("fragment", "long", "skull", "rib")),
    "cloth": (cloth, ("linen", "wool", "silk", "shadow")),
    "herb": (herb, ("leaf", "bloodwort", "frostbell", "sunpetal", "gravebloom", "nightshade", "mooncap", "root")),
    "essence": (essence, ("death", "frost", "fire", "void", "holy")), "gel": (gel, ("green", "blue", "red", "purple")),
    "key": (key, ("iron", "brass", "silver", "bone")), "tome": (tome, ("black", "red", "green", "blue", "gold")),
    "soulgem": (soulgem, ("chip", "shard", "stone", "prism", "heart")),
    "bag": (bag, ("pouch", "satchel", "backpack", "gravesack")),
    "trophy": (trophy, ("rat_tail", "bat_wing", "feather", "wolf_pelt", "tusk", "silk", "flesh", "trinket", "badge",
                        "dust", "fang", "claw", "horn", "ichor_vial", "scale")),
}
