"""armour.py - 6 armour slots x 4 classes x 3 colourways, and rings / amulets x 6 gems (Step 30)."""
from __future__ import annotations

from canvas import Canvas
from palette import Palette

from .parts import box, disc, dots, empty, flat, paint, poly, ramp, stroke, texture

CLASSES = ("cloth", "leather", "mail", "plate")
NEW = ("mythril", "ashiron", "voidglass")           # Step 33: tiers 8-10
COLOURWAYS = {"cloth": ("linen", "black", "purple") + NEW, "leather": ("leather", "tan", "ichor") + NEW,
              "mail": ("iron", "steel", "darksteel") + NEW, "plate": ("iron", "silver", "darksteel") + NEW}
TRIM = {"linen": "brown", "black": "purple", "purple": "gold", "leather": "linen", "tan": "leather", "ichor": "bone",
        "iron": "leather", "steel": "blue", "darksteel": "void", "silver": "gold", "mythril": "gold",
        "ashiron": "fire", "voidglass": "necro"}
GEMS = {"ruby": "red", "sapphire": "ghost", "emerald": "necro", "amethyst": "void", "topaz": "gold", "onyx": "black"}


def _body(cv: Canvas, r, mask, cls: str) -> None:
    paint(cv, mask, r)
    texture(cv, mask, r, cls)


def head(cv: Canvas, pal: Palette, cls: str, c: str) -> None:
    r, t = ramp(pal, c), ramp(pal, TRIM[c])
    if cls == "cloth":          # pointed hood
        _body(cv, r, poly((12, 1), (19, 7), (21, 15), (20, 21), (4, 21), (3, 15), (5, 7)), cls)
        flat(cv, poly((12, 7), (16, 11), (16, 19), (8, 19), (8, 11)), pal.idx("outline"))
        paint(cv, box(4, 21, 17, 2), t)
    elif cls == "leather":      # cap with ear flaps
        _body(cv, r, disc(12, 11, 9, 8) & box(0, 0, 24, 13), cls)
        _body(cv, r, poly((3, 12), (8, 12), (7, 20), (4, 18)), cls)
        _body(cv, r, poly((16, 12), (21, 12), (20, 18), (17, 20)), cls)
        paint(cv, box(2, 11, 20, 3), t)
    elif cls == "mail":         # coif with a face opening and a skirt
        _body(cv, r, disc(12, 10, 8, 8) | poly((4, 10), (20, 10), (22, 21), (2, 21)), cls)
        flat(cv, disc(12, 11, 4, 5), pal.idx("outline"))
        paint(cv, stroke([(7, 5), (17, 5)]), t)
    else:                       # great helm with a visor slit and crest
        _body(cv, r, disc(12, 9, 8, 7) | box(4, 9, 17, 12), cls)
        flat(cv, box(6, 10, 13, 2), pal.idx("outline"))
        flat(cv, box(11, 12, 2, 7), pal.idx("outline"))
        paint(cv, poly((9, 2), (12, 1), (16, 2), (13, 8), (11, 8)), t)


def chest(cv: Canvas, pal: Palette, cls: str, c: str) -> None:
    r, t = ramp(pal, c), ramp(pal, TRIM[c])
    sleeves = poly((8, 2), (3, 5), (1, 14), (5, 15), (7, 9)) | poly((16, 2), (21, 5), (23, 14), (19, 15), (17, 9))
    if cls == "cloth":          # long robe
        _body(cv, r, poly((8, 2), (16, 2), (17, 10), (20, 22), (4, 22), (7, 10)) | sleeves, cls)
        paint(cv, stroke([(12, 6), (12, 21)]), t, False)
        paint(cv, box(7, 12, 11, 2), t)
    elif cls == "leather":      # laced jerkin, no sleeves
        _body(cv, r, poly((6, 3), (10, 2), (12, 6), (14, 2), (18, 3), (17, 9), (19, 20), (5, 20), (7, 9)), cls)
        dots(cv, [(11, 8), (13, 10), (11, 12), (13, 14), (11, 16)], t[3])
        paint(cv, box(5, 17, 15, 2), t)
    elif cls == "mail":         # hauberk: short sleeves, zig-zag hem
        _body(cv, r, poly((7, 2), (17, 2), (19, 20), (16, 22), (14, 20), (12, 22), (10, 20), (8, 22), (5, 20))
              | poly((8, 2), (3, 5), (3, 11), (8, 11)) | poly((16, 2), (21, 5), (21, 11), (16, 11)), cls)
        paint(cv, stroke([(9, 2), (12, 5), (15, 2)]), t, False)
        paint(cv, box(6, 14, 13, 2), t)
    else:                       # breastplate with pauldrons
        _body(cv, r, poly((7, 4), (17, 4), (19, 11), (16, 20), (8, 20), (5, 11)), cls)
        paint(cv, disc(5, 6, 4, 3.5), r)
        paint(cv, disc(19, 6, 4, 3.5), r)
        paint(cv, stroke([(12, 7), (12, 18)]), t, False)
        paint(cv, box(8, 19, 9, 3), t)


def legs(cv: Canvas, pal: Palette, cls: str, c: str) -> None:
    r, t = ramp(pal, c), ramp(pal, TRIM[c])
    if cls == "cloth":          # loose trousers tied at the ankle
        _body(cv, r, poly((7, 3), (17, 3), (21, 18), (17, 20), (14, 18), (12, 9), (10, 18), (7, 20), (3, 18)), cls)
        paint(cv, box(4, 19, 5, 3), t)
        paint(cv, box(15, 19, 5, 3), t)
    elif cls == "leather":
        _body(cv, r, poly((7, 3), (17, 3), (18, 22), (14, 22), (12, 10), (10, 22), (6, 22)), cls)
        paint(cv, box(6, 14, 5, 3), t)
        paint(cv, box(14, 14, 5, 3), t)
    elif cls == "mail":         # chausses with a wide skirt on top
        _body(cv, r, box(6, 8, 5, 14) | box(14, 8, 5, 14), cls)
        _body(cv, r, poly((7, 2), (18, 2), (21, 12), (4, 12)), cls)
    else:                       # greaves with round knee guards
        _body(cv, r, poly((5, 3), (10, 3), (10, 22), (6, 22)) | poly((14, 3), (19, 3), (18, 22), (14, 22)), cls)
        paint(cv, disc(8, 11.5, 3.4), t)
        paint(cv, disc(16.5, 11.5, 3.4), t)
    paint(cv, box(7, 2, 11, 2), t)


def boots(cv: Canvas, pal: Palette, cls: str, c: str) -> None:
    r, t = ramp(pal, c), ramp(pal, TRIM[c])
    top = {"cloth": 10, "leather": 5, "mail": 7, "plate": 3}[cls]
    toe = 2 if cls != "cloth" else 3
    for dx, dy in ((9, 0), (0, 3)):
        m = poly((6 + dx, top + dy), (12 + dx, top + dy), (12 + dx, 19 + dy), (toe + dx, 19 + dy), (toe + dx, 16 + dy),
                 (6 + dx, 14 + dy))
        _body(cv, r, m, cls)
        paint(cv, box(toe + dx, 18 + dy, 12 - toe, 2), t, False)
        if cls != "cloth":
            paint(cv, box(5 + dx, top + dy, 8, 2), t)
        if cls == "plate":
            flat(cv, stroke([(7 + dx, 10 + dy), (11 + dx, 10 + dy)]), r[3])


def gloves(cv: Canvas, pal: Palette, cls: str, c: str) -> None:
    r, t = ramp(pal, c), ramp(pal, TRIM[c])
    hand = box(7, 8, 11, 8) | poly((7, 13), (2, 8), (4, 6), (9, 10))
    fingers = empty()
    for i, h in enumerate((5, 3, 3, 5)):
        fingers |= box(7 + i * 3, h, 2 if cls != "plate" else 3, 9 - h)
    if cls == "cloth":          # fingerless wraps
        _body(cv, r, hand | box(7, 6, 11, 3), cls)
        for y in (11, 14):
            flat(cv, stroke([(7, y), (17, y - 2)]), r[3])
    else:
        _body(cv, r, hand | fingers, cls)
    cuff = {"cloth": box(8, 16, 9, 4), "leather": box(7, 16, 11, 5), "mail": box(6, 16, 13, 6),
            "plate": poly((7, 15), (18, 15), (21, 22), (4, 22))}[cls]
    _body(cv, r if cls != "leather" else t, cuff, cls)
    paint(cv, box(7, 16, 11, 2), t)


def cloak(cv: Canvas, pal: Palette, cls: str, c: str) -> None:
    r, t = ramp(pal, c), ramp(pal, TRIM[c])
    m = poly((8, 3), (16, 3), (20, 9), (23, 20), (18, 19), (15, 22), (12, 19), (9, 22), (6, 19), (1, 20), (4, 9))
    _body(cv, r, m, cls)
    flat(cv, stroke([(9, 8), (7, 18)]), r[0])
    flat(cv, stroke([(15, 8), (17, 18)]), r[0])
    if cls == "leather":        # fur collar
        paint(cv, poly((5, 3), (19, 3), (21, 8), (17, 7), (15, 10), (12, 7), (9, 10), (7, 7), (3, 8)), ramp(pal, "brown"))
    elif cls == "mail":         # mantle
        paint(cv, poly((6, 3), (18, 3), (20, 8), (12, 11), (4, 8)), t)
    elif cls == "plate":        # pauldron clasps
        paint(cv, disc(6, 5, 3.6), r)
        paint(cv, disc(18, 5, 3.6), r)
    paint(cv, box(8, 2, 9, 2), t)
    paint(cv, disc(12, 5, 1.8), ramp(pal, "gold"))


ARMOUR = {"head": head, "chest": chest, "legs": legs, "boots": boots, "gloves": gloves, "cloak": cloak}


def ring(cv: Canvas, pal: Palette, gem: str) -> None:
    g = ramp(pal, GEMS[gem])
    band = ramp(pal, "gold" if gem != "onyx" else "silver")
    paint(cv, disc(12, 15, 7.5) & ~disc(12, 15, 4.5), band)
    paint(cv, box(8, 7, 9, 3), band)
    paint(cv, poly((9, 2), (15, 2), (18, 5), (12, 10), (6, 5)), g)
    dots(cv, [(9, 4), (10, 3)], pal.idx("linen_3"))


def amulet(cv: Canvas, pal: Palette, gem: str) -> None:
    g = ramp(pal, GEMS[gem])
    chain = ramp(pal, "gold" if gem != "onyx" else "silver")
    flat(cv, stroke([(3, 2), (5, 8), (9, 12)]), chain[2])
    flat(cv, stroke([(21, 2), (19, 8), (15, 12)]), chain[1])
    dots(cv, [(3, 1), (21, 1), (4, 5), (20, 5), (7, 10), (17, 10)], chain[3])
    paint(cv, disc(12, 16.5, 6, 6), chain)
    paint(cv, disc(12, 16.5, 3.6), g)
    dots(cv, [(11, 15), (10, 16)], pal.idx("linen_3"))


ACCESSORIES = {"ring": ring, "amulet": amulet}
