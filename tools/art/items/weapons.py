"""weapons.py - 8 weapon kinds x 6 materials, and 6 tools x 3 tiers (Step 30)."""
from __future__ import annotations

from canvas import Canvas
from palette import Palette

from .parts import box, disc, dots, flat, paint, poly, ramp, stroke

WEAPON_MATERIALS = ("wood", "bone", "iron", "steel", "silver", "darksteel",
                    "mythril", "ashiron", "voidglass")
TIERS = ("wood", "iron", "steel")
ACCENT = {"wood": "necro", "bone": "necro", "iron": "red", "steel": "blue", "silver": "gold", "darksteel": "void",
          "mythril": "ghost", "ashiron": "fire", "voidglass": "necro"}


def _haft(m: str) -> str:
    return "bone" if m == "bone" else "wood"


def staff(cv: Canvas, pal: Palette, m: str) -> None:
    r, a = ramp(pal, m), ramp(pal, ACCENT[m])
    paint(cv, stroke([(3, 21), (14, 10)], 2), ramp(pal, _haft(m)))
    paint(cv, poly((11, 9), (13, 2), (15, 7), (20, 2), (22, 6), (17, 12), (14, 13)), r)
    paint(cv, disc(17, 6.5, 2.8), a)
    paint(cv, stroke([(11, 11), (14, 14)]), r)


def dagger(cv: Canvas, pal: Palette, m: str) -> None:
    """Short curved blade, long wrapped grip, a ring pommel (not a small sword)."""
    r = ramp(pal, m)
    paint(cv, disc(5, 19, 3.4) & ~disc(5, 19, 1.4), ramp(pal, "brass"))
    paint(cv, stroke([(7, 17), (11, 13)], 3), ramp(pal, "leather"))
    dots(cv, [(8, 16), (10, 14)], pal.idx("linen_2"))
    paint(cv, poly((9, 10), (13, 7), (19, 6), (22, 2), (22, 8), (19, 13), (13, 15)), r)
    flat(cv, stroke([(13, 11), (18, 9), (20, 6)]), r[0])
    dots(cv, [(11, 9), (12, 14)], ramp(pal, ACCENT[m])[2])


def sword(cv: Canvas, pal: Palette, m: str) -> None:
    r = ramp(pal, m)
    paint(cv, stroke([(3, 20), (6, 17)], 2), ramp(pal, "leather"))
    paint(cv, disc(3, 21, 1.8), ramp(pal, ACCENT[m]))
    paint(cv, poly((6, 16), (17, 3), (22, 2), (21, 7), (9, 19)), r)
    flat(cv, stroke([(9, 15), (19, 5)]), r[3])
    paint(cv, stroke([(3, 12), (12, 21)], 3), ramp(pal, "brass" if m != "darksteel" else "void"))


def mace(cv: Canvas, pal: Palette, m: str) -> None:
    """A big spiked ball: eight long spikes."""
    r = ramp(pal, m)
    paint(cv, stroke([(3, 21), (12, 12)], 2), ramp(pal, _haft(m)))
    for pts in (((15, 0), (17, 5), (13, 5)), ((23, 8), (18, 10), (18, 6)), ((7, 8), (12, 6), (12, 10)),
                ((15, 17), (13, 11), (17, 11)), ((21, 2), (19, 7), (16, 4)), ((9, 2), (14, 4), (11, 7)),
                ((21, 14), (16, 12), (19, 9))):
        paint(cv, poly(*pts), r)
    paint(cv, disc(15, 8, 4.4), r)
    paint(cv, disc(15, 8, 1.8), ramp(pal, ACCENT[m]))
    paint(cv, stroke([(4, 18), (7, 21)], 2), ramp(pal, "leather"))


def bow(cv: Canvas, pal: Palette, m: str) -> None:
    r = ramp(pal, m)
    flat(cv, stroke([(5, 3), (20, 18)]), pal.idx("linen_3"))
    paint(cv, stroke([(4, 2), (11, 3), (16, 5), (19, 8), (21, 13), (21, 19)], 2), r, False)
    paint(cv, poly((14, 5), (19, 10), (17, 12), (12, 7)), ramp(pal, "leather"))
    paint(cv, disc(4, 2.5, 1.5), ramp(pal, ACCENT[m]))
    paint(cv, disc(21, 20, 1.5), ramp(pal, ACCENT[m]))


def wand(cv: Canvas, pal: Palette, m: str) -> None:
    r, a = ramp(pal, m), ramp(pal, ACCENT[m])
    paint(cv, stroke([(5, 19), (15, 9)], 2), r)
    paint(cv, stroke([(4, 21), (7, 18)], 3), ramp(pal, "leather"))
    paint(cv, poly((17, 2), (19, 6), (22, 7), (18, 11), (15, 8)), a)
    dots(cv, [(12, 4), (21, 13), (13, 1), (22, 2)], a[2])


def scythe(cv: Canvas, pal: Palette, m: str) -> None:
    r = ramp(pal, m)
    paint(cv, stroke([(6, 22), (17, 4)], 2), ramp(pal, _haft(m)))
    paint(cv, poly((19, 3), (11, 1), (5, 4), (2, 9), (1, 15), (5, 10), (9, 8), (13, 7), (18, 8)), r)
    flat(cv, stroke([(5, 8), (10, 5), (15, 4)]), r[3])
    paint(cv, box(15, 4, 5, 4), ramp(pal, ACCENT[m]))


def grimoire(cv: Canvas, pal: Palette, m: str) -> None:
    """An open book (the focus): two pages, covers in the material, a glowing mark above."""
    r, page, a = ramp(pal, m), ramp(pal, "linen"), ramp(pal, ACCENT[m])
    paint(cv, poly((1, 9), (12, 12), (23, 9), (23, 19), (12, 22), (1, 19)), r)
    paint(cv, poly((3, 7), (11, 10), (11, 19), (3, 16)), page)
    paint(cv, poly((13, 10), (21, 7), (21, 16), (13, 19)), page)
    for y in (11, 14):
        flat(cv, stroke([(4, y - 1), (9, y + 1)]), page[0])
        flat(cv, stroke([(15, y + 1), (19, y - 1)]), page[0])
    paint(cv, disc(12, 4.5, 2.6), a)
    dots(cv, [(8, 3), (16, 3), (12, 1)], a[2])


def shield(cv: Canvas, pal: Palette, m: str) -> None:
    """Heater shield with a rim and a boss (Step 33)."""
    r, a = ramp(pal, m), ramp(pal, ACCENT[m])
    paint(cv, poly((3, 3), (12, 1), (21, 3), (20, 13), (12, 22), (4, 13)), r)
    flat(cv, stroke([(6, 6), (12, 4), (18, 6)]), r[3])
    paint(cv, stroke([(12, 5), (12, 18)]), a, False)
    paint(cv, disc(12, 10, 3), a)


WEAPONS = {"shield": shield, "staff": staff, "dagger": dagger, "sword": sword, "mace": mace, "bow": bow, "wand": wand, "scythe": scythe,
           "grimoire": grimoire}


# ---------------------------------------------------------------- tools (head material = tier)

def _head(pal: Palette, m: str) -> list[int]:
    return ramp(pal, "copper" if m == "wood" else m)


def pickaxe(cv: Canvas, pal: Palette, m: str) -> None:
    paint(cv, stroke([(5, 21), (14, 9)], 2), ramp(pal, "wood"))
    paint(cv, poly((3, 8), (8, 3), (15, 3), (21, 9), (22, 17), (18, 11), (13, 8), (8, 7)), _head(pal, m))


def axe(cv: Canvas, pal: Palette, m: str) -> None:
    r = _head(pal, m)
    paint(cv, stroke([(6, 22), (16, 5)], 2), ramp(pal, "wood"))
    paint(cv, poly((13, 5), (5, 3), (2, 9), (5, 15), (9, 12), (13, 11)), r)
    flat(cv, stroke([(4, 7), (4, 12)]), r[3])


def sickle(cv: Canvas, pal: Palette, m: str) -> None:
    paint(cv, stroke([(6, 22), (10, 16)], 3), ramp(pal, "wood"))
    paint(cv, poly((9, 16), (16, 13), (19, 9), (18, 5), (12, 3), (6, 5), (13, 1), (20, 3), (23, 9), (20, 15), (11, 19)),
          _head(pal, m))


def rod(cv: Canvas, pal: Palette, m: str) -> None:
    paint(cv, stroke([(3, 21), (20, 3)]), ramp(pal, "wood"), False)
    paint(cv, stroke([(3, 21), (8, 16)], 2), ramp(pal, "leather"))
    flat(cv, stroke([(20, 3), (21, 14), (19, 18)]), pal.idx("linen_2"))
    paint(cv, disc(18.5, 19.5, 2.4), ramp(pal, "red"))
    paint(cv, disc(9, 18, 2.4), _head(pal, m))


def torch(cv: Canvas, pal: Palette, m: str) -> None:
    flame = ramp(pal, {"wood": "fire", "iron": "necro", "steel": "ghost"}[m])
    paint(cv, poly((10, 12), (15, 12), (13, 23), (11, 23)), ramp(pal, "wood"))
    paint(cv, box(9, 10, 7, 4), ramp(pal, "linen" if m == "wood" else m))
    paint(cv, poly((12, 1), (16, 5), (17, 8), (15, 10), (9, 10), (7, 7), (9, 4), (10, 6)), flame)
    paint(cv, disc(12, 7.5, 2), [flame[1], flame[2], flame[3], flame[3]], False)


def shovel(cv: Canvas, pal: Palette, m: str) -> None:
    paint(cv, stroke([(9, 14), (18, 5)], 2), ramp(pal, "wood"))
    paint(cv, stroke([(15, 2), (21, 8)], 2), ramp(pal, "wood"))
    paint(cv, poly((6, 11), (13, 18), (8, 22), (2, 22), (2, 16)), _head(pal, m))


TOOLS = {"pickaxe": pickaxe, "axe": axe, "sickle": sickle, "rod": rod, "torch": torch, "shovel": shovel}
