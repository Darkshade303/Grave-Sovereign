"""catalog.py - every item icon as (group, name, paint) (Step 30). Name = <template>_<material>."""
from __future__ import annotations

from .armour import ACCESSORIES, ARMOUR, CLASSES, COLOURWAYS, GEMS
from .goods import GOODS
from .weapons import TIERS, TOOLS, WEAPON_MATERIALS, WEAPONS

GOODS_GROUP = {"potion_small": "consumables", "potion_medium": "consumables", "potion_large": "consumables",
               "scroll": "consumables", "food": "consumables", "bandage": "consumables", "key": "keys tomes gems bags",
               "tome": "keys tomes gems bags", "soulgem": "keys tomes gems bags", "bag": "keys tomes gems bags",
               "trophy": "trophies"}


def _bind(fn, *args):
    def paint(cv, pal):
        fn(cv, pal, *args)
    return paint


def entries() -> list[tuple[str, str, object]]:
    out: list[tuple[str, str, object]] = []
    for t, fn in WEAPONS.items():
        out += [("weapons", f"{t}_{m}", _bind(fn, m)) for m in WEAPON_MATERIALS]
    for t, fn in ARMOUR.items():
        out += [("armour", f"{t}_{cls}_{c}", _bind(fn, cls, c)) for cls in CLASSES for c in COLOURWAYS[cls]]
    for t, fn in ACCESSORIES.items():
        out += [("accessories", f"{t}_{g}", _bind(fn, g)) for g in GEMS]
    for t, fn in TOOLS.items():
        out += [("tools", f"{t}_{m}", _bind(fn, m)) for m in TIERS]
    for t, (fn, variants) in GOODS.items():
        out += [(GOODS_GROUP.get(t, "materials"), f"{t}_{v}", _bind(fn, v)) for v in variants]
    return out
