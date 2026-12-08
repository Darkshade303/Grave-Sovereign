r"""build_mournvale.py - the Step 41 village: world overrides and story markers.

Usage (PowerShell, any folder):
    python tools\worldgen\scenes\build_mournvale.py           rewrite the Mournvale block of design\world_overrides.json
    python tools\worldgen\scenes\build_mournvale.py --check   fail when the committed file differs
Then rebuild the world (python tools\worldgen\generate.py) and the markers (build_prologue.py, which imports
marks() from here). Entries without "village": "mournvale" in world_overrides.json are kept. Deterministic.
"""
from __future__ import annotations

import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
OVERRIDES = ROOT / "design" / "world_overrides.json"
TAG = "mournvale"

# what the generator's tier-2 dressing put there (x, y, w, h): repainted, then dropped from the registry
OLD = [(381, 1605, 7, 5), (353, 1628, 5, 4), (398, 1614, 2, 2), (390, 1628, 2, 1), (389, 1605, 2, 1),
       (394, 1618, 5, 4), (402, 1614, 5, 4), (393, 1625, 5, 4)]

# 17 buildings: (structure id, x, y). Doors face south.
BUILDINGS = [
    ("peasant_hut", 350, 1629), ("peasant_house", 357, 1628), ("butcher_shop", 366, 1628),
    ("peasant_house", 375, 1630), ("peasant_hut", 383, 1631),                                   # north of the street
    ("peasant_hut", 350, 1642), ("peasant_house", 357, 1642), ("peasant_house", 366, 1642),
    ("bakery", 377, 1643), ("barn", 386, 1643),                                                 # south of it
    ("peasant_house", 394, 1627), ("peasant_hut", 394, 1635),                                   # east lane
    ("chapel", 383, 1607), ("peasant_hut", 394, 1619), ("peasant_house", 361, 1602),
    ("peasant_hut", 353, 1611), ("peasant_hut", 353, 1620),
]

SQUARE_PROPS = [("well", 384, 1628), ("market_stall", 372, 1620), ("market_stall", 383, 1620),
                ("haystack", 396, 1643), ("haystack", 348, 1625), ("signpost", 349, 1633)]

# street rectangles (x0, y0, x1, y1 inclusive), dirt
STREETS = [(345, 1635, 374, 1637), (372, 1637, 391, 1639), (389, 1617, 391, 1639), (367, 1622, 391, 1624),
           (367, 1618, 369, 1624)]
FIELDS = [(340, 1646, 8, 9), (396, 1648, 11, 6), (344, 1598, 10, 8)]

PLATFORM = (365, 1612, 7, 5)          # Gallows Hill: x, y, w, h

# the walk of the gauntlet: centre line of the street from the west gate to the steps
ROUTE = [("mournvale_gate_w", 348, 1636), ("gauntlet_1", 357, 1636), ("gauntlet_2", 364, 1636),
         ("gauntlet_3", 371, 1636), ("mv_bend_1", 374, 1638), ("gauntlet_4", 382, 1638), ("mv_bend_2", 390, 1638),
         ("gauntlet_5", 390, 1630), ("mv_bend_3", 390, 1623), ("gauntlet_6", 378, 1623), ("mv_bend_4", 368, 1623),
         ("gallows_steps", 368, 1619)]

# villagers two tiles off the centre line
CROWD = [(353, 1634), (355, 1638), (359, 1634), (362, 1638), (366, 1634), (368, 1638), (376, 1640), (379, 1636),
         (385, 1640), (386, 1636), (392, 1637), (388, 1634), (392, 1631), (388, 1627), (392, 1625), (386, 1621),
         (385, 1625), (381, 1625), (375, 1625), (372, 1621), (365, 1625), (364, 1621)]
MILITIA = [(351, 1634), (351, 1638), (369, 1634), (377, 1636), (388, 1632), (392, 1621), (371, 1625), (366, 1620)]


def entries() -> list[dict]:
    out: list[dict] = []

    def add(e: dict) -> None:
        e["village"] = TAG
        out.append(e)

    def paint(x: int, y: int, w: int, h: int, terrain: str) -> None:
        add({"rect": [x, y, w, h], "terrain": terrain})

    for x, y, w, h in OLD:
        paint(x, y, w, h, "grass_lush")
    paint(344, 1626, 60, 24, "grass_lush")                # the village green (no rock, no boulders on the street)
    paint(350, 1600, 52, 26, "grass_lush")
    for x, y, w, h in FIELDS:
        paint(x, y, w, h, "farmland")
    for dy in range(-7, 8):                               # the rise of Gallows Hill
        half = 8 - abs(dy) // 2
        paint(368 - half, 1614 + dy, half * 2 + 1, 1, "grass_dry")
    paint(363, 1611, 11, 8, "dirt")
    for x0, y0, x1, y1 in STREETS:
        paint(x0, y0, x1 - x0 + 1, y1 - y0 + 1, "road_dirt")
    for x0, y0, x1, y1 in ((373, 1605, 375, 1612), (375, 1612, 377, 1616), (377, 1616, 379, 1619),
                           (379, 1617, 391, 1619)):      # the generator's roads through the square stay roads
        paint(x0, y0, x1 - x0 + 1, y1 - y0 + 1, "road_dirt")
    px, py, pw, ph = PLATFORM
    paint(px, py, pw, ph, "peasant_floor_a")
    paint(367, py + ph, 3, 1, "peasant_floor_a")          # the steps
    for sid, x, y in BUILDINGS:
        add({"structure": sid, "at": [x, y], "source": "scene:mournvale"})
    for sid, x, y in SQUARE_PROPS:
        add({"structure": sid, "at": [x, y], "source": "scene:mournvale"})
    add({"object": "gallows_frame", "at": [367, 1612]})
    add({"object": "headsman_block", "at": [368, 1614]})
    for y in range(py, py + ph):
        add({"object": "fence_v", "at": [px - 1, y]})
        add({"object": "fence_v", "at": [px + pw, y]})
    for x, y in ((365, 1618), (371, 1618), (346, 1634), (346, 1638)):
        add({"object": "torch_pole", "at": [x, y]})
    return out


def marks() -> list[tuple[str, int, int, str]]:
    """Overworld markers of Step 41 (id, x, y, facing)."""
    out = []
    for i, (name, x, y) in enumerate(ROUTE):
        nx, ny = ROUTE[min(i + 1, len(ROUTE) - 1)][1:]
        face = "right" if nx > x else ("left" if nx < x else "up")
        out.append((name, x, y, face))
    for i, (x, y) in enumerate(CROWD, 1):
        out.append((f"mv_v{i}", x, y, "down" if y < 1623 else "up"))
    for i, (x, y) in enumerate(MILITIA, 1):
        out.append((f"mv_m{i}", x, y, "down"))
    out += [
        ("mv_firstrock", 360, 1638, "up"), ("mv_butcher", 370, 1634, "down"), ("mv_baker", 383, 1636, "down"),
        ("mv_turned", 392, 1628, "left"),
        ("gallows_platform", 368, 1616, "up"), ("block", 368, 1615, "up"),
        ("mv_marek", 369, 1614, "down"), ("mv_vane", 366, 1615, "right"), ("mv_haldane", 370, 1616, "left"),
        ("mv_ring_1", 365, 1613, "right"), ("mv_ring_2", 371, 1613, "left"), ("mv_ring_3", 365, 1616, "right"),
        ("mv_ring_4", 371, 1616, "left"), ("mv_ring_5", 366, 1619, "up"), ("mv_ring_6", 370, 1619, "up"),
        ("mv_arrow", 369, 1612, "down"),
        # Part B
        ("raid_ridge", 352, 1597, "down"), ("key_guard", 373, 1621, "down"), ("key_drop", 369, 1615, "down"), ("axe_stump", 362, 1617, "down"),
        ("escape_west", 342, 1636, "left"), ("cairn", 322, 1639, "left"), ("awakening", 304, 1646, "down"),
        ("mv_vane_flee", 375, 1607, "up"), ("mv_marek_flee", 359, 1609, "up"), ("mv_thug", 357, 1625, "right"),
        ("mv_p1", 326, 1637, "left"), ("mv_p2", 326, 1641, "left"), ("mv_p3", 327, 1639, "left"),
        ("mv_ob1", 355, 1636, "down"), ("mv_ob2", 349, 1635, "down"), ("mv_ob3", 360, 1626, "down"),
        ("mv_flee_1", 388, 1626, "right"), ("mv_flee_2", 358, 1627, "left"), ("mv_flee_3", 380, 1627, "down"),
    ]
    for i, x in enumerate((347, 349, 351, 353, 355, 357), 1):
        out.append((f"mv_a{i}", x, 1597 + i % 2, "down"))
    # the raid: two clashes in the open square (x 358..381, y 1621..1627 has nothing solid in it)
    for i, (x, y) in enumerate(((359, 1621), (360, 1622), (359, 1623), (360, 1625), (359, 1626),
                                (379, 1621), (378, 1622), (379, 1623), (378, 1625), (379, 1626)), 1):
        out.append((f"mv_th{i}", x, y, "right" if x < 368 else "left"))
    for i, (x, y) in enumerate(((365, 1621), (366, 1622), (371, 1621), (372, 1622)), 1):
        out.append((f"mv_gr{i}", x, y, "left" if x < 368 else "right"))
    for i, (x, y) in enumerate(((365, 1623), (366, 1624), (365, 1625), (366, 1626), (371, 1623), (372, 1624),
                                (371, 1625), (372, 1626)), 1):
        out.append((f"mv_mr{i}", x, y, "left" if x < 368 else "right"))
    out.append(("mv_fight", 368, 1620, "down"))
    return out


def text() -> str:
    doc = json.loads(OVERRIDES.read_text(encoding="utf-8-sig"))
    kept = [e for e in doc.get("overrides", []) if e.get("village") != TAG]
    rows = ",\n".join("    " + json.dumps(e) for e in kept + entries())
    head = {k: v for k, v in doc.items() if k not in ("overrides", "_examples")}
    ex = ",\n".join("    " + json.dumps(e) for e in doc.get("_examples", []))
    lines = ["{"] + [f"  {json.dumps(k)}: {json.dumps(v)}," for k, v in head.items()]
    lines += ['  "_examples": [', ex, "  ],", '  "overrides": [', rows, "  ]", "}"]
    return "\n".join(lines) + "\n"


def main(argv: list[str]) -> int:
    new = text()
    if "--check" in argv:
        if OVERRIDES.read_text(encoding="utf-8-sig") != new:
            print("ERROR world_overrides.json differs from build_mournvale.py")
            return 1
    else:
        OVERRIDES.write_text(new, encoding="utf-8", newline="\n")
    print(f"build_mournvale: {len(entries())} overrides, {len(BUILDINGS)} buildings, {len(marks())} markers")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
