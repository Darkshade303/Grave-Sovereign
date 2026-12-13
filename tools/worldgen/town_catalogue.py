r"""town_catalogue.py - Step 43: the building catalogue of the towns.

Writes the `tw_*` structure rows into datafiles/data/structures.json, datafiles/data/plot_types.json and (only the
first time, or with --towns) datafiles/data/towns.json. One declarative table drives all three, so a plot's declared
capacity can never disagree with the anchors of its buildings.

Usage (PowerShell, any folder):
    python tools\worldgen\town_catalogue.py            rewrite structure rows + plot_types.json
    python tools\worldgen\town_catalogue.py --towns    also rewrite towns.json from world_meta
    python tools\worldgen\town_catalogue.py --check    fail when the committed files differ
Then rebuild the structure art (tools\art\build.py), the world and the town plans (docs/systems/towns.md).
"""
from __future__ import annotations

import hashlib
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
DATA = ROOT / "datafiles" / "data"
STRUCTURES = DATA / "structures.json"
PLOT_TYPES = DATA / "plot_types.json"
TOWNS = DATA / "towns.json"
META = ROOT / "datafiles" / "world" / "world_meta.json"

PEASANT = {"culture": "peasant", "floor": "floor_a", "material": "wood", "flam": 0.8, "roof": "thatch",
           "ruin": "ruin_wood", "burnt": "burnt_wood"}
IMPERIAL = {"culture": "imperial", "floor": "floor_a", "material": "stone", "flam": 0.15, "roof": "clay_tile",
            "ruin": "ruin_stone", "burnt": "burnt_stone"}
STYLES = {"peasant": PEASANT, "imperial": IMPERIAL}

# kind: (w, h, furniture [(prop, footprint w, footprint h)], beds, seats, work jobs, roof override)
BUILDINGS = {
    "hut": (5, 4, [("bed", 1, 2)], 2, 0, [], None),
    "house": (7, 5, [("bed", 1, 2), ("stove", 1, 1), ("table", 1, 1)], 3, 1, ["cook"], None),
    "house_large": (9, 6, [("bed", 1, 2), ("bed", 1, 2), ("stove", 1, 1), ("table_long", 2, 1)], 5, 3, ["cook"], None),
    "smithy": (8, 6, [("forge", 2, 1), ("anvil", 1, 1), ("tool_rack", 1, 1), ("crate", 1, 1)], 0, 0, ["smith", "smith"], "slate"),
    "inn": (11, 8, [("counter", 2, 1), ("barrel", 1, 1), ("table_long", 2, 1), ("table_long", 2, 1), ("stove", 1, 1),
                    ("bed", 1, 2)], 6, 8, ["innkeeper", "cook", "barmaid"], "shingle"),
    "chapel": (7, 8, [("altar", 2, 1), ("candle_stand", 1, 1), ("bench", 2, 1), ("bench", 2, 1)], 0, 8, ["priest"], "slate_blue"),
    "store": (7, 5, [("counter", 2, 1), ("shelf", 1, 1), ("shelf", 1, 1), ("crate", 1, 1)], 0, 1, ["merchant"], "shingle"),
    "mill": (7, 7, [("barrel", 1, 1), ("crate", 1, 1), ("table", 1, 1), ("crate", 1, 1)], 0, 0, ["miller", "miller"], "shingle"),
    "guard_post": (5, 4, [("weapon_rack", 1, 1)], 2, 1, ["guard"], "shingle"),
    "watchtower": (4, 4, [("weapon_rack", 1, 1)], 0, 0, ["guard"], "slate"),
    "mine": (6, 5, [("crate", 1, 1), ("tool_rack", 1, 1), ("barrel", 1, 1)], 0, 0, ["miner", "miner", "miner", "miner"], "shingle"),
    "lumberyard": (8, 5, [("crate", 1, 1), ("crate", 1, 1), ("tool_rack", 1, 1), ("barrel", 1, 1)], 0, 0,
                   ["woodcutter", "woodcutter", "forester"], "shingle"),
    "granary": (8, 5, [], 0, 0, [], "none"),
    # Step 56: the guild halls have hand-placed layouts (GUILD_LAYOUTS below); sizes / jobs here only for reference
    "guild_outpost": (9, 6, [], 0, 2, ["guild_clerk"], "shingle"),
    "guild_hall": (13, 9, [], 0, 2, ["guild_clerk", "guild_master", "guild_instructor", "guild_instructor"], "slate"),
    "guild_hq": (15, 10, [], 0, 4, ["guild_clerk", "guild_clerk", "guild_master", "guild_instructor", "guild_instructor",
                                    "guild_instructor"], "slate_dark"),
    "temple": (11, 10, [("altar", 2, 1), ("candle_stand", 1, 1), ("candle_stand", 1, 1), ("bench", 2, 1),
                        ("bench", 2, 1), ("bench", 2, 1)], 0, 12, ["priest", "priest"], "slate_blue"),
    "alchemist": (7, 6, [("alchemy_table", 2, 1), ("cauldron", 1, 1), ("bookshelf", 1, 1), ("shelf", 1, 1)], 0, 0, ["alchemist"], "slate"),
    "manor": (12, 8, [("bed", 1, 2), ("bed", 1, 2), ("table_long", 2, 1), ("bookshelf", 1, 1), ("rug", 2, 1)], 6, 4, ["steward", "servant"], "slate"),
    "barracks": (12, 8, [("bed", 1, 2), ("bed", 1, 2), ("bed", 1, 2), ("bed", 1, 2), ("weapon_rack", 1, 1), ("table_long", 2, 1)], 12, 6, ["guard", "guard", "captain"], "slate"),
    "mage_tower": (7, 7, [("bookshelf", 1, 1), ("alchemy_table", 2, 1), ("candle_stand", 1, 1), ("bed", 1, 2)], 2, 1, ["mage"], "slate_blue"),
    "bank": (9, 7, [("counter", 2, 1), ("counter", 2, 1), ("crate", 1, 1), ("bookshelf", 1, 1)], 0, 2, ["banker", "teller"], "slate_dark"),
    "cathedral": (15, 13, [("altar", 2, 1), ("candle_stand", 1, 1), ("candle_stand", 1, 1), ("bench", 2, 1), ("bench", 2, 1),
                           ("bench", 2, 1), ("bench", 2, 1), ("bench", 2, 1), ("bench", 2, 1)], 0, 24, ["priest", "priest", "bishop"], "slate_blue"),
    "arena": (15, 11, [("weapon_rack", 1, 1), ("weapon_rack", 1, 1), ("bench", 2, 1), ("bench", 2, 1), ("bench", 2, 1),
                       ("bench", 2, 1)], 0, 24, ["arena_master", "fighter"], "none"),
    "university": (13, 9, [("bookshelf", 1, 1), ("bookshelf", 1, 1), ("bookshelf", 1, 1), ("table_long", 2, 1),
                           ("table_long", 2, 1), ("alchemy_table", 2, 1)], 0, 10, ["scholar", "scholar", "scholar"], "slate"),
}
# Step 56 follow-up: service buildings hang a sign on the south wall, right of the door (art set `guild`: ui/sign/<k>,
# map icon status/map_bld/<k>); guild halls hang a banner on both sides instead. The plot type carries the sign kind
# (plot_types.json "sign") for the map markers. The wall tiles next to the door stay plain wall (no window).
SIGN_OF_KIND = {"store": "store", "smithy": "smithy", "inn": "inn", "chapel": "temple", "temple": "temple",
                "cathedral": "temple", "alchemist": "alchemist", "bank": "bank", "mage_tower": "mage",
                "university": "library", "barracks": "guard", "guard_post": "guard", "arena": "arena",
                "guild_outpost": "guild", "guild_hall": "guild", "guild_hq": "guild"}


def _signs(kind: str, door_x: int, h: int) -> list[dict]:
    k = SIGN_OF_KIND.get(kind)
    if k is None:
        return []
    if k == "guild":
        return [{"at": [door_x - 1, h - 1], "frame": "ui/sign/guild_banner"},
                {"at": [door_x + 1, h - 1], "frame": "ui/sign/guild_banner"}]
    return [{"at": [door_x + 1, h - 1], "frame": f"ui/sign/{k}"}]


# existing Step 09 rows used as a chain step instead of a generated one
REUSE = {("peasant", "hut"): "peasant_hut", ("peasant", "house"): "peasant_house",
         ("imperial", "house"): "imperial_house"}
EXTRA_BEDS = {"peasant_hut": 2, "peasant_house": 3, "imperial_house": 3}

OUTDOOR_ROWS = [("banner_holy", "banner_holy"), ("banner_commoners", "banner_commoners"),
                ("banner_outlaws", "banner_outlaws")]

# plot type: (district, min_tier, shelter, chain [(tier, building kind)])
TYPES = {
    "home": ("residential", 1, 1, [(1, "hut"), (2, "house"), (3, "house_large")]),
    "smithy": ("craft", 2, 0, [(2, "smithy")]),
    "inn": ("civic", 2, 10, [(2, "inn")]),
    "chapel": ("civic", 2, 20, [(2, "chapel")]),
    "general_store": ("civic", 2, 0, [(2, "store")]),
    "mill": ("farms", 2, 0, [(2, "mill")]),
    "guard_post": ("civic", 2, 0, [(2, "guard_post")]),
    "watchtower": ("perimeter", 2, 0, [(2, "watchtower")]),
    "mine": ("outskirts", 2, 0, [(2, "mine")]),
    "lumberyard": ("outskirts", 1, 0, [(1, "lumberyard")]),
    "granary": ("farms", 1, 0, [(1, "granary")]),
    "guild_hall": ("civic", 2, 0, [(2, "guild_outpost"), (3, "guild_hall")]),          # Step 56: outpost T2 -> branch T3+
    "guild_hq": ("civic", 2, 0, [(2, "guild_outpost"), (3, "guild_hall"), (4, "guild_hq")]),   # only the HQ town (guild.json)
    "temple": ("civic", 3, 40, [(3, "temple")]),
    "alchemist": ("craft", 3, 0, [(3, "alchemist")]),
    "manor": ("residential", 3, 6, [(3, "manor")]),
    "barracks": ("civic", 4, 20, [(4, "barracks")]),
    "mage_tower": ("craft", 4, 0, [(4, "mage_tower")]),
    "bank": ("civic", 4, 0, [(4, "bank")]),
    "cathedral": ("civic", 5, 80, [(5, "cathedral")]),
    "arena": ("outskirts", 5, 0, [(5, "arena")]),
    "university": ("craft", 5, 0, [(5, "university")]),
}
# plot types without a building: (district, min_tier, paint terrain, w, h, scattered props, jobs)
PAINTED = {
    "field": ("farms", 1, "farmland", 8, 6, [], ["farmer", "farmer"]),
    "graveyard": ("outskirts", 1, "graveyard", 7, 5, ["gravestone_1", "gravestone_2", "gravestone_3"], []),
    "market_square": ("civic", 3, "road_cobble", 9, 7, [], []),
    "pier": ("docks", 2, "peasant_floor_a", 2, 7, [], ["fisher", "fisher"]),
    "grove": ("outskirts", 1, "grass_lush", 10, 7, [], ["forester", "forester"]),     # Step 51c: planted trees (town_forest)
}
# single outdoor structures as plot types: (district, min_tier, structure, jobs)
PROPS = {
    "well": ("civic", 1, "well", []),
    "stall": ("civic", 1, "market_stall", ["vendor"]),
    "lamp": ("civic", 3, "lamppost", []),
    "banner": ("civic", 1, "", []),
}


def structure_id(culture: str, kind: str) -> str:
    return REUSE.get((culture, kind), f"tw_{culture}_{kind}")


def _row(culture: str, kind: str) -> dict:
    """Composes one building: walls, windows, a south door, furniture along the walls, anchors."""
    st = STYLES[culture]
    w, h, furn, beds, seats, jobs, roof = BUILDINGS[kind]
    g = [["." for _ in range(w)] for _ in range(h)]
    for x in range(w):
        g[0][x] = g[h - 1][x] = "W"
    for y in range(h):
        g[y][0] = g[y][w - 1] = "W"
    door_x = w // 2
    g[h - 1][door_x] = "D"
    for x in range(2, w - 2, 3):
        if abs(x - door_x) > (1 if kind in SIGN_OF_KIND else 0):
            g[h - 1][x] = "O"
    for y in range(2, h - 2, 3):
        g[y][0] = g[y][w - 1] = "O"
    legend = {"W": {"wall": "wall"}, "O": {"wall": "window"}, "D": {"door": "door"},
              ".": {"floor": st["floor"], "interior": True}}
    # furniture: back wall, then side columns, then the middle rows; the door column stays free
    spots = [(x, y) for y in [1] + list(range(3, h - 2, 2)) for x in
             sorted(range(1, w - 1), key=lambda x: (min(x - 1, w - 2 - x), x))]
    used: set[tuple[int, int]] = set()
    letters = iter("abcdefghijklmnopqrstuvxyz")
    key_of: dict[str, str] = {}
    for prop, fw, fh in furn:
        for x, y in spots:
            # footprint is anchored at its bottom-left cell: the character marks the anchor
            cells = [(x + i, y + j) for i in range(fw) for j in range(fh)]
            if any(not (1 <= cx <= w - 2 and 1 <= cy <= h - 2) or (cx, cy) in used or cx == door_x and cy > 1
                   for cx, cy in cells):
                continue
            used.update(cells)
            if prop not in key_of:
                key_of[prop] = next(letters)
                legend[key_of[prop]] = {"floor": st["floor"], "furniture": prop, "interior": True}
            g[y + fh - 1][x] = key_of[prop]
            break
    inside = [(x, y) for y in range(1, h - 1) for x in range(1, w - 1)]
    anchors = []
    for i in range(beds):
        x, y = inside[i % len(inside)]
        anchors.append({"type": "bed", "at": [x, y], "facing": "down"})
    rev = list(reversed(inside))
    for i in range(seats):
        x, y = rev[i % len(rev)]
        anchors.append({"type": "seat", "at": [x, y], "facing": "up"})
    for i, job in enumerate(jobs):
        x, y = rev[(i * 3 + 1) % len(rev)]
        anchors.append({"type": "work", "at": [x, y], "facing": "up", "job": job})
    if "altar" in key_of:
        anchors.append({"type": "altar", "at": [min(w - 2, 2), 2], "facing": "up", "job": "priest"})
    anchors.append({"type": "storage", "at": [w - 2, 1], "facing": "down"})
    anchors.append({"type": "door_in", "at": [door_x, h - 2], "facing": "down"})
    anchors.append({"type": "door_out", "at": [door_x, h], "facing": "down"})
    lights = [{"type": "lamp", "at": [door_x, 2], "radius": 44, "colour": "#f2d48a", "flicker": 0.2}]
    return {"id": f"tw_{culture}_{kind}", "culture": culture, "tier": 1, "roof_id": roof or st["roof"],
            "mirror": False, "material": st["material"], "flammability": st["flam"], "hp": 300 + w * h * 8,
            "ruin_id": st["ruin"], "burnt_id": st["burnt"], "footprint": ["".join(r) for r in g], "legend": legend,
            "doors": [{"at": [door_x, h - 1], "facing": "down", "locked": False, "key_id": ""}],
            "anchors": anchors, "lights": lights, **({"signs": _signs(kind, door_x, h)} if kind in SIGN_OF_KIND else {})}


def _yard_row(culture: str) -> dict:
    """Step 51b: the lumberyard is an open, fenced yard (no roof): log piles at the back (the store, `storage` anchors),
    two axe stumps where the woodcutters work (8 x 5, like the old shed), a tool rack, a crate and a gate in the south fence."""
    w, h = 8, 5
    g = [["."] * w for _ in range(h)]            # "." = boarded yard floor (interior flag: anchors must stand on it, no roof)
    for x in range(w):
        g[0][x] = g[h - 1][x] = "f"
    for y in range(1, h - 1):
        g[y][0] = g[y][w - 1] = "v"
    g[h - 1][w // 2] = "#"                       # the gate
    g[1][1] = "L"
    g[1][5] = "L"
    g[1][3] = "T"
    g[1][4] = "c"
    g[2][2] = "S"
    g[2][5] = "S"
    fl = STYLES[culture]["floor"]
    legend = {"f": {"furniture": "fence_h"}, "v": {"furniture": "fence_v"}, "#": {}, ".": {"floor": fl, "interior": True},
              "L": {"floor": fl, "furniture": "log_pile", "interior": True},
              "T": {"floor": fl, "furniture": "tool_rack", "interior": True},
              "c": {"floor": fl, "furniture": "crate", "interior": True},
              "S": {"floor": fl, "furniture": "axe_stump", "interior": True}}
    anchors = [{"type": "work", "at": [2, 3], "facing": "up", "job": "woodcutter"},
               {"type": "work", "at": [5, 3], "facing": "up", "job": "woodcutter"},
               {"type": "work", "at": [3, 2], "facing": "up", "job": "forester"},
               {"type": "storage", "at": [1, 2], "facing": "up"},
               {"type": "storage", "at": [6, 2], "facing": "up"}]
    return {"id": f"tw_{culture}_lumberyard", "culture": culture, "tier": 1, "roof_id": "none", "mirror": False,
            "material": "wood", "flammability": 0.9, "hp": 420, "ruin_id": "ruin_prop", "burnt_id": "burnt_prop",
            "footprint": ["".join(r) for r in g], "legend": legend, "doors": [], "anchors": anchors, "lights": []}


def _mine_row(culture: str) -> dict:
    """Step 51d: the mine is an open, fenced quarry yard (8 x 5): ore piles at the back (the store, `storage` anchors), four rock
    faces where the miners swing their picks, a tool rack, a crate and a gate in the south fence."""
    w, h = 8, 5
    g = [["."] * w for _ in range(h)]
    for x in range(w):
        g[0][x] = g[h - 1][x] = "f"
    for y in range(1, h - 1):
        g[y][0] = g[y][w - 1] = "v"
    g[h - 1][w // 2] = "#"
    g[1][1] = "P"
    g[1][5] = "P"
    g[1][3] = "T"
    g[1][4] = "c"
    for x in (1, 2, 5, 6):
        g[2][x] = "S"
    fl = STYLES[culture]["floor"]
    legend = {"f": {"furniture": "fence_h"}, "v": {"furniture": "fence_v"}, "#": {}, ".": {"floor": fl, "interior": True},
              "P": {"floor": fl, "furniture": "ore_pile", "interior": True},
              "T": {"floor": fl, "furniture": "tool_rack", "interior": True},
              "c": {"floor": fl, "furniture": "crate", "interior": True},
              "S": {"floor": fl, "furniture": "ore_seam", "interior": True}}
    anchors = [{"type": "work", "at": [x, 3], "facing": "up", "job": "miner"} for x in (1, 2, 5, 6)]
    anchors += [{"type": "storage", "at": [3, 2], "facing": "up"}, {"type": "storage", "at": [4, 2], "facing": "up"}]
    return {"id": f"tw_{culture}_mine", "culture": culture, "tier": 1, "roof_id": "none", "mirror": False,
            "material": "stone", "flammability": 0.1, "hp": 600, "ruin_id": "ruin_prop", "burnt_id": "burnt_prop",
            "footprint": ["".join(r) for r in g], "legend": legend, "doors": [], "anchors": anchors, "lights": []}


def _granary_row(culture: str) -> dict:
    """Step 51d: the granary is an open, fenced store yard (8 x 5): two grain stacks (the town's grain store: `storage` anchors),
    barrels and a crate, a gate in the south fence. Farmers bring the harvest here; the miller fetches sacks from it."""
    w, h = 8, 5
    g = [["."] * w for _ in range(h)]
    for x in range(w):
        g[0][x] = g[h - 1][x] = "f"
    for y in range(1, h - 1):
        g[y][0] = g[y][w - 1] = "v"
    g[h - 1][w // 2] = "#"
    g[1][1] = "H"
    g[1][5] = "H"
    g[1][3] = "b"
    g[2][6] = "b"
    g[2][1] = "c"
    fl = STYLES[culture]["floor"]
    legend = {"f": {"furniture": "fence_h"}, "v": {"furniture": "fence_v"}, "#": {}, ".": {"floor": fl, "interior": True},
              "H": {"floor": fl, "furniture": "haystack", "interior": True},
              "b": {"floor": fl, "furniture": "barrel", "interior": True},
              "c": {"floor": fl, "furniture": "crate", "interior": True}}
    anchors = [{"type": "storage", "at": [2, 3], "facing": "up"}, {"type": "storage", "at": [5, 3], "facing": "up"}]
    return {"id": f"tw_{culture}_granary", "culture": culture, "tier": 1, "roof_id": "none", "mirror": False,
            "material": "wood", "flammability": 1.0, "hp": 420, "ruin_id": "ruin_prop", "burnt_id": "burnt_prop",
            "footprint": ["".join(r) for r in g], "legend": legend, "doors": [], "anchors": anchors, "lights": []}


# Step 56: guild halls. Props: (piece, x, y) anchored at the bottom-left cell of their footprint; yard = floor_b rect
# (x0, y0, x1, y1) inclusive; anchors (type, x, y, facing[, job]). The runtime finds the board, counter, vault, dummies
# and rug by their furniture ids (scr_guild_halls), so keep those names.
GUILD_LAYOUTS = {
    "guild_outpost": {
        "size": (9, 6), "roof": "shingle", "yard": None,
        "props": [("notice_board", 1, 1), ("guild_banner", 7, 1), ("counter", 2, 2), ("crate", 6, 2), ("bench", 5, 4)],
        "anchors": [("work", 2, 1, "down", "guild_clerk"), ("seat", 5, 4, "up"), ("seat", 6, 4, "up"),
                    ("storage", 6, 1, "down")],
    },
    "guild_hall": {
        "size": (13, 9), "roof": "slate", "yard": (8, 1, 11, 3),
        "props": [("notice_board", 1, 1), ("roster_wall", 3, 1), ("guild_banner", 4, 1), ("vault_chest", 5, 1),
                  ("training_dummy", 9, 1), ("training_dummy", 11, 1), ("arena_mat", 10, 3), ("counter", 2, 3),
                  ("table", 9, 6), ("bookshelf", 11, 5), ("bench", 2, 6)],
        "anchors": [("work", 2, 2, "down", "guild_clerk"), ("work", 10, 6, "left", "guild_master"),
                    ("work", 9, 2, "up", "guild_instructor"), ("work", 11, 2, "up", "guild_instructor"),
                    ("seat", 2, 6, "up"), ("seat", 3, 6, "up"), ("storage", 7, 1, "down")],
    },
    "guild_hq": {
        "size": (15, 10), "roof": "slate_dark", "yard": (9, 1, 13, 4),
        "props": [("notice_board", 1, 1), ("roster_wall", 3, 1), ("guild_banner", 4, 1), ("vault_chest", 5, 1),
                  ("rug", 6, 1), ("training_dummy", 9, 1), ("training_dummy", 11, 1), ("training_dummy", 13, 1),
                  ("arena_mat", 11, 4), ("counter", 2, 3), ("counter", 4, 3), ("table", 11, 7), ("bookshelf", 13, 6),
                  ("bench", 2, 7), ("bench", 4, 7)],
        "anchors": [("work", 2, 2, "down", "guild_clerk"), ("work", 4, 2, "down", "guild_clerk"),
                    ("work", 12, 7, "left", "guild_master"), ("work", 9, 2, "up", "guild_instructor"),
                    ("work", 11, 2, "up", "guild_instructor"), ("work", 13, 2, "up", "guild_instructor"),
                    ("seat", 2, 7, "up"), ("seat", 3, 7, "up"), ("seat", 4, 7, "up"), ("seat", 5, 7, "up"),
                    ("storage", 8, 1, "down")],
    },
}
GUILD_FOOT = {"counter": (2, 1), "bench": (2, 1), "rug": (2, 1)}


def _guild_row(culture: str, kind: str) -> dict:
    """A guild hall: walls, windows, a south door, the layout's yard floor, props and anchors."""
    st = STYLES[culture]
    L = GUILD_LAYOUTS[kind]
    w, h = L["size"]
    g = [["." for _ in range(w)] for _ in range(h)]
    for x in range(w):
        g[0][x] = g[h - 1][x] = "W"
    for y in range(h):
        g[y][0] = g[y][w - 1] = "W"
    door_x = w // 2
    g[h - 1][door_x] = "D"
    for x in range(2, w - 2, 3):
        if abs(x - door_x) > (1 if kind in SIGN_OF_KIND else 0):
            g[h - 1][x] = "O"
    for y in range(2, h - 2, 3):
        g[y][0] = g[y][w - 1] = "O"
    legend = {"W": {"wall": "wall"}, "O": {"wall": "window"}, "D": {"door": "door"},
              ".": {"floor": st["floor"], "interior": True}}
    yard = L["yard"]
    if yard:
        legend[","] = {"floor": "floor_b", "interior": True}
        for y in range(yard[1], yard[3] + 1):
            for x in range(yard[0], yard[2] + 1):
                g[y][x] = ","
    letters = iter("abcdefghijklmnopqrstuvxyz")
    key_of: dict[tuple[str, bool], str] = {}
    for prop, x, y in L["props"]:
        fw, fh = GUILD_FOOT.get(prop, (1, 1))
        on_yard = g[y + fh - 1][x] == ","
        k = (prop, on_yard)
        if k not in key_of:
            key_of[k] = next(letters)
            legend[key_of[k]] = {"floor": "floor_b" if on_yard else st["floor"], "furniture": prop, "interior": True}
        g[y + fh - 1][x] = key_of[k]
    anchors = []
    for a in L["anchors"]:
        r = {"type": a[0], "at": [a[1], a[2]], "facing": a[3]}
        if len(a) > 4:
            r["job"] = a[4]
        anchors.append(r)
    anchors.append({"type": "door_in", "at": [door_x, h - 2], "facing": "down"})
    anchors.append({"type": "door_out", "at": [door_x, h], "facing": "down"})
    lights = [{"type": "lamp", "at": [door_x, 2], "radius": 52, "colour": "#f2d48a", "flicker": 0.2}]
    return {"id": f"tw_{culture}_{kind}", "culture": culture, "tier": 1, "roof_id": L["roof"],
            "mirror": False, "material": st["material"], "flammability": st["flam"], "hp": 300 + w * h * 8,
            "ruin_id": st["ruin"], "burnt_id": st["burnt"], "footprint": ["".join(r) for r in g], "legend": legend,
            "doors": [{"at": [door_x, h - 1], "facing": "down", "locked": False, "key_id": ""}],
            "anchors": anchors, "lights": lights, **({"signs": _signs(kind, door_x, h)} if kind in SIGN_OF_KIND else {})}


def structure_rows() -> list[dict]:
    out = []
    for culture in ("imperial", "peasant"):
        for kind in BUILDINGS:
            if kind == "lumberyard":
                out.append(_yard_row(culture))
            elif kind == "mine":
                out.append(_mine_row(culture))
            elif kind == "granary":
                out.append(_granary_row(culture))
            elif kind in GUILD_LAYOUTS:
                out.append(_guild_row(culture, kind))
            elif (culture, kind) not in REUSE:
                out.append(_row(culture, kind))
    for sid, prop in OUTDOOR_ROWS:
        out.append({"id": sid, "culture": "peasant", "tier": 1, "roof_id": "none", "mirror": False, "material": "wood",
                    "flammability": 0.8, "hp": 80, "ruin_id": "ruin_prop", "burnt_id": "burnt_prop",
                    "footprint": ["b"], "legend": {"b": {"furniture": prop}}, "doors": [], "anchors": [], "lights": []})
    return out


def size_of(rows: dict, sid: str) -> tuple[int, int]:
    fp = rows[sid]["footprint"]
    return len(fp[0]), len(fp)


def _dump_row(r: dict) -> str:
    return json.dumps(r, ensure_ascii=False, separators=(", ", ": "))


def structures_doc() -> str:
    doc = json.loads(STRUCTURES.read_text(encoding="utf-8-sig"))
    rows = [r for r in doc["rows"] if not (r["id"].startswith("tw_") or r["id"].startswith("banner_"))]
    for r in rows:
        want = EXTRA_BEDS.get(r["id"])
        if want is None:
            continue
        have = [a for a in r["anchors"] if a["type"] == "bed"]
        inside = [(x, y) for y, line in enumerate(r["footprint"]) for x, ch in enumerate(line)
                  if r["legend"][ch].get("interior")]
        taken = {tuple(a["at"]) for a in have}
        for x, y in inside:
            if len(have) >= want:
                break
            if (x, y) not in taken:
                a = {"type": "bed", "at": [x, y], "facing": "down"}
                r["anchors"].append(a)
                have.append(a)
    rows += structure_rows()
    head = {k: v for k, v in doc.items() if k != "rows"}
    text = json.dumps(head, ensure_ascii=False, indent=1)[:-2] + ',\n "rows": [\n  '
    return text + ",\n  ".join(_dump_row(r) for r in rows) + "\n ]\n}\n"


def plot_types_doc(struct_text: str) -> str:
    rows = {r["id"]: r for r in json.loads(struct_text)["rows"]}
    out = []

    def count(sid: str, t: str) -> int:
        return sum(1 for a in rows[sid]["anchors"] if a["type"] == t)

    for tid, (district, mt, shelter, chain) in TYPES.items():
        row = {"id": tid, "district": district, "min_tier": mt, "shelter": shelter, "chain": {}}
        if chain[-1][1] in SIGN_OF_KIND:
            row["sign"] = SIGN_OF_KIND[chain[-1][1]]
        for culture in ("imperial", "peasant"):
            steps = []
            for tier, kind in chain:
                sid = structure_id(culture, kind)
                w, h = size_of(rows, sid)
                steps.append({"tier": tier, "structure": sid, "w": w, "h": h, "beds": count(sid, "bed"),
                              "seats": count(sid, "seat"),
                              "work_slots": [{"job": a["job"], "shift": "day"} for a in rows[sid]["anchors"]
                                             if a["type"] == "work"]})
            row["chain"][culture] = steps
        out.append(row)
    for tid, (district, mt, paint, w, h, props, jobs) in PAINTED.items():
        step = {"tier": mt, "paint": paint, "props": props, "w": w, "h": h, "beds": 0, "seats": 0,
                "work_slots": [{"job": j, "shift": "day"} for j in jobs]}
        out.append({"id": tid, "district": district, "min_tier": mt, "shelter": 0,
                    "chain": {"imperial": [step], "peasant": [step]}})
    for tid, (district, mt, sid, jobs) in PROPS.items():
        chains = {}
        for culture in ("imperial", "peasant"):
            s = sid or ("banner_holy" if culture == "imperial" else "banner_commoners")
            w, h = size_of(rows, s)
            chains[culture] = [{"tier": mt, "structure": s, "w": w, "h": h, "beds": 0, "seats": 0,
                                "work_slots": [{"job": j, "shift": "day"} for j in jobs]}]
        out.append({"id": tid, "district": district, "min_tier": mt, "shelter": 0, "chain": chains})
    head = '{\n "schema": 1,\n "fallback": {"frontier": "peasant", "outlaw": "peasant"},\n "rows": [\n  '
    return head + ",\n  ".join(_dump_row(r) for r in out) + "\n ]\n}\n"


IMPERIAL_REGIONS = {"aurelian_heartlands", "stonemark_foothills", "ironvein_mountains"}
FRONTIER_REGIONS = {"frostmarch", "cinder_barrens", "ashen_wastes", "wyrmspine_peaks", "gloamwood", "void_reach"}
OUTLAW_IDS = {"hamlet_void_reach_1", "hamlet_drowned_coast_1"}
MINING_REGIONS = {"ironvein_mountains", "stonemark_foothills", "wyrmspine_peaks", "cinder_barrens"}
FISHING_REGIONS = {"saltcoast", "drowned_coast", "sunken_marsh", "brookfen"}
FOREST_MIN_TREES = 100         # trees (oak, pine, birch, willow) within FOREST_RADIUS tiles of the town centre
FOREST_RADIUS = 60
MINE_MIN_ROCK = 800            # rock + cliff tiles within MINE_RADIUS of the town centre
MINE_RADIUS = 50
FALLBACK_SPEC = {"frostmarch": "farming", "void_reach": "mining", "bonefields": "holy"}      # towns with nothing else to trade
_TREES: dict = {}


def trees_near(x: int, y: int) -> int:
    """Standing trees of the baked world within FOREST_RADIUS of a point (the object layer of overworld.bin)."""
    if "xy" not in _TREES:
        sys.path.insert(0, str(ROOT / "tools" / "worldgen"))
        import numpy as np
        from binfile import WorldFile
        meta = json.loads(META.read_text(encoding="utf-8-sig"))
        ids = [i for i, n in enumerate(meta["object_names"])
               if n and n.startswith(("oak_", "pine_", "birch_", "swamp_willow"))]
        ys, xs = np.nonzero(np.isin(WorldFile(ROOT / "datafiles" / "world" / "overworld.bin").full_layers()["object"], ids))
        _TREES["xy"] = (xs.astype("float64"), ys.astype("float64"))
    xs, ys = _TREES["xy"]
    return int(((xs - x) ** 2 + (ys - y) ** 2 <= FOREST_RADIUS ** 2).sum())


def rock_near(x: int, y: int) -> int:
    """Rock and cliff tiles of the baked world within MINE_RADIUS of a point (the mountains a mine can dig into)."""
    if "rock" not in _TREES:
        sys.path.insert(0, str(ROOT / "tools" / "worldgen"))
        import numpy as np
        from binfile import WorldFile
        meta = json.loads(META.read_text(encoding="utf-8-sig"))
        ids = [meta["terrain_ids"].index(n) for n in ("rock", "cliff") if n in meta["terrain_ids"]]
        ys, xs = np.nonzero(np.isin(WorldFile(ROOT / "datafiles" / "world" / "overworld.bin").full_layers()["terrain"], ids))
        _TREES["rock"] = (xs.astype("float64"), ys.astype("float64"))
    xs, ys = _TREES["rock"]
    return int(((xs - x) ** 2 + (ys - y) ** 2 <= MINE_RADIUS ** 2).sum())


TREASURY = {1: 120, 2: 400, 3: 1500, 4: 6000, 5: 25000}


def towns_doc() -> str:
    meta = json.loads(META.read_text(encoding="utf-8-sig"))
    out = []
    for s in meta["settlements"]:
        sid, tier, region = s["id"], int(s["tier"]), s["region"]
        if sid in OUTLAW_IDS:
            culture = "outlaw"
        elif sid == "mournvale":
            culture = "peasant"
        elif sid in ("halvern", "solenne") or region in IMPERIAL_REGIONS:
            culture = "imperial"
        elif region in FRONTIER_REGIONS:
            culture = "frontier"
        else:
            culture = "peasant"
        faction = "outlaws" if culture == "outlaw" else ("holy_empire" if culture == "imperial" else "commoners")
        h = hashlib.sha256(sid.encode("utf-8")).digest()[0]
        layout = "walled" if tier >= 4 else (("grid", "radial")[h % 2] if culture == "imperial" else
                                             ("organic", "organic", "radial")[h % 3])
        spec = []
        ore = rock_near(s["x"], s["y"])
        if ore >= MINE_MIN_ROCK:                                        # Step 51d: only towns under mountains have a mine
            spec.append("mining")
        if region in FISHING_REGIONS:
            spec.append("fishing")
        if region in ("aurelian_heartlands", "greymoor_marches", "thornwood", "hollow_forest"):
            spec.append("farming")
        if tier >= 4:
            spec.append("trade")
        if sid in ("solenne", "halvern", "town_aurelian_heartlands_2"):
            spec.append("holy")
        wood = trees_near(s["x"], s["y"])
        if wood >= FOREST_MIN_TREES:                                    # Step 51c: only wooded towns cut and plant timber
            spec.append("forestry")
        if not spec:                                                    # every town makes something to trade
            spec.append(FALLBACK_SPEC.get(region, "farming"))
        out.append({"id": sid, "name": s["name"], "world_id": sid, "culture": culture, "pos": [s["x"], s["y"]],
                    "layout": layout, "start_tier": tier, "max_tier": min(2 if culture == "outlaw" else 5, tier + 1),
                    "faction": faction, "treasury_seed": TREASURY[tier], "specialisations": spec, "wood": wood, "ore": ore, "pinned_plots": []})
    return '{\n "schema": 1,\n "rows": [\n  ' + ",\n  ".join(_dump_row(r) for r in out) + "\n ]\n}\n"


def main(argv: list[str]) -> int:
    check = "--check" in argv
    st = structures_doc()
    files = [(STRUCTURES, st), (PLOT_TYPES, plot_types_doc(st))]
    if "--towns" in argv or not TOWNS.exists() or check:
        files.append((TOWNS, towns_doc()))
    bad = []
    for path, text in files:
        old = path.read_text(encoding="utf-8-sig") if path.exists() else ""
        if old == text:
            continue
        if check:
            bad.append(path.name)
        else:
            path.write_text(text, encoding="utf-8", newline="\n")
            print(f"wrote {path.relative_to(ROOT)}")
    if bad:
        print("town catalogue FAIL: out of date: " + ", ".join(bad) + " (run tools\\worldgen\\town_catalogue.py)")
        return 1
    print("town catalogue OK")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
