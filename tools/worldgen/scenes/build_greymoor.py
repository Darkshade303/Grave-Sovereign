"""Step 42: writes the Greymoor Marches content (maps, placements, zones, NPCs, loot, quests, dialogue, text).

Run from anywhere:  python tools/worldgen/scenes/build_greymoor.py
Idempotent: generated files are rewritten, rows in shared files are inserted only when their id is missing.
The overworld bin is NOT changed: overworld pieces are placed at run time by scr_story_greymoor.
"""
from __future__ import annotations

import copy
import json
import re
import sys
from collections import deque
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "tools" / "worldgen"))
sys.path.insert(0, str(ROOT / "tools"))

DATA = ROOT / "datafiles" / "data"
MAPS = ROOT / "datafiles" / "world" / "maps"


def load(path: Path):
    return json.loads(path.read_text(encoding="utf-8-sig"))


def write(path: Path, text: str) -> None:
    path.write_text(text, encoding="utf-8", newline="\n")


def dump(path: Path, doc) -> None:
    write(path, json.dumps(doc, indent=1) + "\n")


def rows_doc(path: Path, rows: list, notes: str = "") -> None:
    """One row per line, the house style of the data files."""
    head = '{\n "schema": 1,\n' + (f' "notes": {json.dumps(notes)},\n' if notes else "")
    body = ",\n".join("  " + json.dumps(r) for r in rows)
    write(path, head + ' "rows": [\n' + body + "\n ]\n}\n")


def upsert(name: str, rows: list) -> None:
    """Appends rows whose id is not in the file yet (keeps the rest of the file byte for byte)."""
    path = DATA / name
    have = {r["id"] for r in load(path)["rows"]}
    new = [r for r in rows if r["id"] not in have]
    if not new:
        return
    text = path.read_text(encoding="utf-8-sig").rstrip()
    cut = text.rindex("]")
    head = text[:cut].rstrip()
    sep = "" if head.endswith("[") else ","
    body = ",\n".join("  " + json.dumps(r) for r in new)
    write(path, head + sep + "\n" + body + "\n " + text[cut:] + "\n")


def row_of(name: str, rid: str) -> dict:
    return copy.deepcopy(next(r for r in load(DATA / name)["rows"] if r["id"] == rid))


def text_add(path: Path, section: str, entries: dict) -> None:
    """Adds missing keys at the top of a section of a text file."""
    doc = load(path)
    new = {k: v for k, v in entries.items() if k not in doc[section]}
    if not new:
        return
    text = path.read_text(encoding="utf-8-sig")
    m = re.search(r'\n(\s*)"%s": \{' % section, text)
    pad = m.group(1) + "  "
    block = "".join(f"\n{pad}{json.dumps(k)}: {json.dumps(v)}," for k, v in new.items())
    write(path, text[: m.end()] + block + text[m.end():])


# ------------------------------------------------------------------ walkable ground

class Ground:
    """Walkable tiles of the overworld, flood-filled from the awakening marker."""

    X0, Y0, X1, Y1 = 0, 1300, 560, 2048

    def __init__(self) -> None:
        import binfile
        import navgraph

        meta = load(ROOT / "datafiles" / "world" / "world_meta.json")
        layers = binfile.WorldFile(ROOT / "datafiles" / "world" / "overworld.bin").full_layers()
        cost = navgraph.cost_bytes(layers["terrain"], layers["object"], meta["terrain_ids"], meta["object_names"])
        self.free = cost[self.Y0:self.Y1, self.X0:self.X1] < 255
        self.meta = meta
        start = (304 - self.X0, 1646 - self.Y0)
        h, w = self.free.shape
        self.dist = np.full((h, w), -1, dtype=np.int32)
        self.dist[start[1], start[0]] = 0
        q = deque([start])
        while q:
            x, y = q.popleft()
            for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
                nx, ny = x + dx, y + dy
                if 0 <= nx < w and 0 <= ny < h and self.dist[ny, nx] < 0 and self.free[ny, nx]:
                    self.dist[ny, nx] = self.dist[y, x] + 1
                    q.append((nx, ny))

    def reach(self, x: int, y: int) -> int:
        return int(self.dist[y - self.Y0, x - self.X0])

    def snap(self, x: int, y: int, clear: int = 1) -> list[int]:
        """Nearest reachable tile with `clear` free tiles around it."""
        for r in range(0, 40):
            for dy in range(-r, r + 1):
                for dx in range(-r, r + 1):
                    if max(abs(dx), abs(dy)) != r:
                        continue
                    px, py = x + dx - self.X0, y + dy - self.Y0
                    if (self.dist[py - clear:py + clear + 1, px - clear:px + clear + 1] >= 0).all():
                        return [x + dx, y + dy]
        raise SystemExit(f"no free ground near {x},{y}")


# ------------------------------------------------------------------ dungeon maps

class Carve:
    def __init__(self, w: int, h: int) -> None:
        self.w, self.h = w, h
        self.g = [["#"] * w for _ in range(h)]

    def room(self, x: int, y: int, w: int, h: int, ch: str = ".") -> None:
        for j in range(y, y + h):
            for i in range(x, x + w):
                self.g[j][i] = ch

    def rows(self) -> list[str]:
        return ["".join(r) for r in self.g]


LEGEND = {"#": {"terrain": "crypt_floor_a", "wall": "crypt"}, ".": {"terrain": "crypt_floor_a"},
          ",": {"terrain": "crypt_floor_b"}}


def props(name: str, *at) -> list[dict]:
    return [{"prop": name, "at": list(a)} for a in at]


def map_file(mid: str, c: Carve, plist: list, entrance, note: str) -> None:
    ex, ey = entrance
    dump(MAPS / f"{mid}.json", {
        "schema": 1, "id": mid, "size": [c.w, c.h], "base": "void_abyss", "legend": LEGEND, "props": plist,
        "structures": [], "entrances": [{"id": "door", "at": [ex, ey], "facing": "up"}],
        "portals": [{"id": "exit", "kind": "cave", "rect": [ex - 1, c.h - 1, 3, 1], "target_map": "overworld",
                     "target_entrance": "@return", "auto": True}],
        "note": note, "rows": c.rows()})


def hollow_crypt() -> None:
    c = Carve(48, 36)
    c.room(18, 5, 12, 25)                     # nave
    c.room(23, 30, 3, 6)                      # entry passage
    for x, y in ((5, 8), (5, 20), (34, 8), (34, 20)):
        c.room(x, y, 9, 8, ",")               # side chambers
    for x, y in ((14, 11), (14, 23), (30, 11), (30, 23)):
        c.room(x, y, 4, 2)
    c.room(23, 1, 2, 4, ",")                  # collapsed passage: TODO(step-71) Necropolis
    p = (props("rubble_stone_1", (23, 2), (24, 2)) + props("rubble_stone_2", (23, 1), (24, 1))
         + props("candle_stand", (19, 6), (28, 6), (19, 28), (28, 28), (6, 9), (42, 9))
         + props("sarcophagus", (7, 22), (11, 22))
         + props("grave_plot", (36, 22), (39, 22))           # empty Legion Hall nook
         + props("bones_1", (12, 15), (40, 26)) + props("saint_statue_ruin", (20, 9)))
    map_file("hollow_crypt", c, p, (24, 32), "Step 42: the hideout. Shrine, stations and Maera are placed by greymoor.json")


def weeping_barrow() -> None:
    c = Carve(72, 62)
    c.room(35, 56, 3, 6)                      # way in
    c.room(28, 46, 17, 10)                    # entry hall
    c.room(8, 38, 14, 11, ",")                # west room (skeletons)
    c.room(29, 30, 15, 11, ",")               # middle room (zombies)
    c.room(51, 38, 14, 11, ",")               # east room (bats)
    c.room(22, 47, 6, 3)
    c.room(45, 47, 6, 3)
    c.room(35, 41, 3, 5)
    c.room(10, 24, 9, 8)                      # side room with the key
    c.room(13, 32, 3, 6)
    c.room(35, 24, 3, 6)                      # passage with the locked gate at y = 26
    c.room(24, 4, 25, 20)                     # arena
    c.room(54, 27, 8, 7)                      # treasury off the east room
    c.room(56, 34, 3, 4)
    p = (props("saint_statue", (30, 48), (42, 48), (26, 8), (46, 8), (26, 20), (46, 20))
         + props("candle_stand", (29, 54), (43, 54), (9, 39), (64, 39), (30, 31), (11, 25))
         + props("sarcophagus", (12, 42), (17, 42), (33, 34), (39, 34))
         + props("bones_1", (20, 40), (55, 45), (31, 12), (41, 16)) + props("skull_1", (36, 18), (14, 29))
         + props("rubble_stone_3", (28, 55), (63, 47)))
    map_file("weeping_barrow", c, p, (36, 58), "Step 42: levels 5-8; monsters, gate, braziers and boss in greymoor.json")


# ------------------------------------------------------------------ world places

def places(g: Ground) -> dict:
    """Every runtime placement. kinds: npc, pack, prop, gate, portal, structure, station, shrine."""
    out: list[dict] = []

    def add(rid: str, kind: str, mp: str, at, **kw) -> list[int]:
        out.append({"id": rid, "kind": kind, "map": mp, "x": at[0], "y": at[1], **kw})
        return at

    def ow(rid: str, kind: str, x: int, y: int, clear: int = 1, **kw) -> list[int]:
        return add(rid, kind, "overworld", g.snap(x, y, clear), **kw)

    # entrances
    cx, cy = ow("crypt_cairn", "portal", 258, 1522, 2, target="hollow_crypt", label="greymoor.verb.crypt",
                sprite="prop/stairs_down/base")
    for i, (dx, dy) in enumerate(((-2, -1), (2, -1))):
        add(f"crypt_cairn_stone{i}", "prop", "overworld", [cx + dx, cy + dy], sprite="prop/rubble_stone_2/base", solid=True)
    bx, by = ow("barrow_door", "portal", 54, 1750, 2, target="weeping_barrow", label="greymoor.verb.barrow",
                sprite="prop/stairs_down/base", sign="greymoor.barrow_sign")
    for i, (dx, dy) in enumerate(((-2, 0), (2, 0))):
        add(f"barrow_statue{i}", "prop", "overworld", [bx + dx, by + dy], sprite="prop/saint_statue/base", solid=True)

    # static NPCs
    hx, hy = ow("hermit_hut", "structure", 300, 1570, 4, structure="peasant_hut")
    ow("npc_hermit", "npc", hx + 1, hy + 5, def_="hermit_herbalist")
    ow("npc_traveller", "npc", 328, 1602, def_="wounded_traveller")
    tx, ty = ow("npc_trader", "npc", 176, 1560, 3, def_="frontier_trader")
    add("trader_stall", "prop", "overworld", [tx - 2, ty], sprite="prop/stall/base", solid=True)
    add("trader_fire", "prop", "overworld", [tx + 3, ty + 1], sprite="prop/craft_campfire/base", solid=True, light=96)

    # the ruined shrine (shrine_01 of the generator) with its lore and chest
    shr = next(s for s in g.meta["shrines"] if s["id"] == "shrine_01")
    add("ruin_statue", "prop", "overworld", g.snap(shr["x"] - 3, shr["y"]), sprite="prop/saint_statue_ruin/base", solid=True)

    # Crowfoot Camp (camp_01)
    kx, ky = g.snap(82, 1414, 3)
    for i, (dx, dy) in enumerate(((-9, -6), (6, -6), (-9, 4), (6, 4))):
        add(f"camp_tent{i}", "structure", "overworld", [kx + dx, ky + dy], structure="bandit_tent")
    for i in range(-11, 12, 2):
        if abs(i) > 2:
            add(f"camp_pale_n{i + 11}", "prop", "overworld", [kx + i, ky - 9], sprite="prop/fence_h/base", solid=True)
            add(f"camp_pale_s{i + 11}", "prop", "overworld", [kx + i, ky + 9], sprite="prop/fence_h/base", solid=True)
    for i, (dx, dy) in enumerate(((-3, 2), (4, -2))):
        add(f"camp_fire{i}", "prop", "overworld", [kx + dx, ky + dy], sprite="prop/craft_campfire/base", solid=True, light=112)
    add("camp_captain", "pack", "overworld", g.snap(kx, ky - 2), defs=["crowfoot_captain"], level=8, boss="captain")
    for i, (dx, dy, d) in enumerate(((-5, -3, "bandit_thug"), (-4, -3, "bandit_thug"), (4, 3, "bandit_thug"),
                                     (5, 3, "bandit_archer"), (-6, 4, "bandit_archer"), (6, -3, "bandit_cutthroat"),
                                     (0, 5, "bandit_thug"), (1, 5, "bandit_archer"), (-1, -5, "bandit_thug"))):
        add(f"camp_bandit{i}", "pack", "overworld", g.snap(kx + dx, ky + dy), defs=[d], level=6 + i % 3)

    # ambient animals (Mournvale Fields, Heatherwold). TODO(step-68): hunting and proper wildlife spawns
    for i, (x, y, d) in enumerate(((336, 1590, ["sheep", "sheep", "sheep"]), (420, 1600, ["chicken", "chicken"]),
                                   (356, 1668, ["rabbit", "rabbit"]), (300, 1650, ["rabbit"]),
                                   (240, 1580, ["deer", "deer"]), (230, 1640, ["fox"]))):
        ow(f"animals{i}", "pack", x, y, defs=d, level=1, respawn=True)

    # Hollow Crypt
    add("crypt_shrine", "shrine", "hollow_crypt", [24, 8], name="greymoor.shrine.crypt")
    add("crypt_maera", "npc", "hollow_crypt", [27, 10], def_="maera")
    add("crypt_stash", "stash", "hollow_crypt", [41, 13], sprite="prop/crate/base")
    add("crypt_bench", "station", "hollow_crypt", [7, 10], type="workbench")
    add("crypt_alchemy", "station", "hollow_crypt", [35, 10], type="alchemy_table")
    add("crypt_loom", "station", "hollow_crypt", [10, 13], type="bone_loom")

    # Weeping Barrow
    add("barrow_gate", "gate", "weeping_barrow", [35, 26], width=3, sprite="prop/cell_bars/base", key="barrow_key",
        flag="greymoor.barrow_gate_open")
    for i, at in enumerate(((31, 52), (41, 52), (10, 47), (62, 40), (31, 6), (41, 6), (36, 37))):
        add(f"barrow_brazier{i}", "prop", "weeping_barrow", list(at), sprite="prop/craft_campfire/base", solid=True, light=80)
    packs = (("sk_w", (15, 43), ["skeleton"] * 3, 5), ("sk_w2", (14, 28), ["skeleton"] * 2, 6),
             ("zo_m", (36, 34), ["zombie"] * 3, 6), ("zo_m2", (31, 38), ["zombie"], 6),
             ("bat_e", (58, 43), ["giant_bat"] * 4, 6), ("bat_t", (58, 30), ["giant_bat"] * 2, 7),
             ("sk_h", (36, 49), ["skeleton"] * 2, 5))
    for rid, at, defs, lv in packs:
        add(f"barrow_{rid}", "pack", "weeping_barrow", list(at), defs=defs, level=lv)
    add("barrow_warden", "pack", "weeping_barrow", [36, 11], defs=["barrow_warden"], level=8, boss="warden")
    for r in out:
        if "def_" in r:
            r["def"] = r.pop("def_")
    return {"rows": out, "camp": [kx, ky], "crypt": [cx, cy], "barrow": [bx, by]}


def containers(g: Ground, P: dict) -> None:
    kx, ky = P["camp"]
    shr = next(s for s in g.meta["shrines"] if s["id"] == "shrine_01")
    rows = []

    def box(rid, d, mp, at, level, **kw):
        rows.append({"id": rid, "def": d, "map_id": mp, "tile_x": at[0], "tile_y": at[1], "level": level, **kw})

    box("gm_camp_chest_a", "chest_t2", "overworld", g.snap(kx - 7, ky), 8)
    box("gm_camp_chest_b", "chest_t2", "overworld", g.snap(kx + 8, ky), 8)
    box("gm_ruin_chest", "chest_t2", "overworld", g.snap(shr["x"] + 3, shr["y"] + 1), 5, table="chest_gm_ruin")
    box("gm_barrow_chest1", "chest_t1", "weeping_barrow", (42, 47), 5)
    box("gm_barrow_chest2", "chest_t1", "weeping_barrow", (9, 43), 5)
    box("gm_barrow_key_chest", "chest_t1", "weeping_barrow", (14, 25), 6, table="chest_gm_barrow_key")
    box("gm_barrow_chest3", "chest_t2", "weeping_barrow", (42, 31), 6)
    box("gm_barrow_chest4", "chest_t2", "weeping_barrow", (63, 43), 7)
    box("gm_barrow_chest5", "chest_t1", "weeping_barrow", (55, 28), 6)
    box("gm_barrow_locked", "chest_t2", "weeping_barrow", (60, 28), 8, key="barrow_key", table="chest_gm_barrow_locked")
    upsert("containers.json", rows)


# ------------------------------------------------------------------ zones

FIELDS = (["green_slime", "giant_rat", "carrion_crow"], [1, 2], 6)
MOOR = (["green_slime", "blue_slime", "wolf", "wild_boar"], [2, 4], 7)
DOWNS = (["skeleton", "giant_bat", "giant_spider"], [3, 6], 7)
DOWNS_HIGH = (["skeleton", "giant_bat", "giant_spider", "cairn_wraith"], [5, 6], 7)
CAMP = (["bandit_thug", "bandit_archer", "bandit_cutthroat"], [6, 9], 6)
MARSH = (["goblin_grunt", "goblin_archer", "goblin_shaman", "zombie", "giant_spider"], [7, 10], 8)


def zones(g: Ground) -> list[dict]:
    out = []
    for z in g.meta["spawn_zones"]:
        if z["region"] != "greymoor_marches":
            continue
        lo, hi = z["levels"]
        if z["id"] in ("zone_019", "zone_021"):
            name, band = "camp", CAMP
        elif lo <= 1:
            name, band = "fields", FIELDS
        elif z["id"] in ("zone_007", "zone_010") or lo == 2 or z["id"] in ("zone_009", "zone_012"):
            name, band = "moor", MOOR
        elif lo >= 7:
            name, band = "marsh", MARSH
        elif lo >= 5:
            name, band = "downs", DOWNS_HIGH
        else:
            name, band = "downs", DOWNS
        out.append({"id": z["id"], "kind": "zone", "zone": name, "species": band[0], "levels": band[1], "cap": band[2]})
    return out


# ------------------------------------------------------------------ monsters, attacks, actors, items, loot

def monsters() -> None:
    cap = row_of("monsters.json", "bandit_cutthroat")
    cap.pop("spawn_hints", None)
    cap.pop("spawn_weight", None)
    cap.update({"id": "crowfoot_captain", "name_key": "monster.crowfoot_captain", "text_key": "bestiary.crowfoot_captain",
                "level_min": 8, "level_max": 8, "art_from": "bandit_cutthroat", "tint": "#d98a6a", "scale": 1.25,
                "base_stats": {"hp": 620, "damage": 22, "mana": 0, "move_speed": 56}, "loot_table": "mon_crowfoot_captain",
                "raise": {"allowed": False, "requires": "", "undead_def": None, "tier": 3, "soul_cost": 0, "evolution_line": []}})
    war = row_of("monsters.json", "skeleton")
    war.pop("spawn_hints", None)
    war.pop("spawn_weight", None)
    war.update({"id": "barrow_warden", "name_key": "monster.barrow_warden", "text_key": "bestiary.barrow_warden",
                "level_min": 8, "level_max": 8, "art_from": "skeleton", "tint": "#9fb8c8", "scale": 2.0,
                "base_stats": {"hp": 1100, "damage": 24, "mana": 0, "move_speed": 34}, "radius": 8, "hit_radius": 14,
                "shadow": 22, "loot_table": "mon_barrow_warden", "attacks": ["cleave"],
                "raise": {"allowed": False, "requires": "", "undead_def": None, "tier": 4, "soul_cost": 0, "evolution_line": []}})
    war["ai"] = dict(war["ai"], leash=640, sight=200, flee_hp_pct=0)
    upsert("monsters.json", [cap, war])
    text_add(DATA / "text" / "en.json", "monster", {"crowfoot_captain": "Red Hesk, Crowfoot Captain",
                                                    "barrow_warden": "The Barrow Warden"})
    text_add(DATA / "text" / "en.json", "bestiary", {
        "crowfoot_captain": "Leads the Crowfoot outlaws. Lowers a shoulder before he charges.",
        "barrow_warden": "A knight who was buried to keep others from rising. He failed at it."})
    atk = []
    for rid, base, shape in (("warden_slam", 30, {"kind": "circle", "radius": 30, "offset": 0}),
                             ("warden_nova", 26, {"kind": "circle", "radius": 68, "offset": 0}),
                             ("captain_charge", 24, {"kind": "circle", "radius": 14, "offset": 0})):
        a = row_of("attacks.json", "slam")
        a.update({"id": rid, "base": base, "shape": shape, "max_targets": 8, "knockback": 12, "poise_damage": 30,
                  "shake": 0.3})
        atk.append(a)
    upsert("attacks.json", atk)


NPCS = {
    "hermit_herbalist": ("Ansa the Hermit", "#c99a74", "#b9b3a6", "#4d5b36", "#8a7a52"),
    "wounded_traveller": ("Wounded Traveller", "#d9a877", "#5a3a22", "#6b5a44", "#8f7f60"),
    "frontier_trader": ("Brannoc the Trader", "#b87f55", "#2c2019", "#6b3a2c", "#c9a24a"),
    "maera": ("Maera's Echo", "#9fd0e6", "#cfeeff", "#4f86a8", "#a8dcf0"),
}
SETS = {"hermit_herbalist": "greymoor_hermit", "wounded_traveller": "greymoor_traveller",
        "frontier_trader": "greymoor_trader", "maera": "greymoor_maera"}


def actors() -> None:
    base = row_of("actor_defs.json", "test_talker")
    out = []
    for rid, (_, skin, hair, dye_a, dye_b) in NPCS.items():
        r = copy.deepcopy(base)
        r.update({"id": rid, "name_key": f"actor.{rid}", "dialogue": {"set": SETS[rid]}, "note": "Step 42 static NPC"})
        r.pop("traits", None)
        r["art"]["tints"] = {"skin": skin, "hair": hair, "dye_a": dye_a, "dye_b": dye_b}
        if rid == "frontier_trader":
            r["shop"] = "shop_frontier_trader"
        if rid == "hermit_herbalist":
            r["shop"] = "shop_hermit"
        out.append(r)
    upsert("actor_defs.json", out)
    text_add(DATA / "text" / "en.json", "actor", {rid: v[0] for rid, v in NPCS.items()})


def items() -> None:
    key = row_of("items.json", "crypt_key")
    key.update({"id": "barrow_key"})
    tome = row_of("items.json", "tome_of_bone_spike")
    tome.pop("teaches", None)
    tome.update({"id": "tome_leather_scrap", "value": 40, "ilvl": 3,
                 "use": {"effects": [{"type": "learn_recipe", "recipe": "leather_scrap_armor"}],
                         "cooldown_group": "tome", "cooldown": 1, "consume": True}})
    lore = []
    for i in (1, 2, 3):
        p = copy.deepcopy(tome)          # TODO(step-77): compendium entries
        p.pop("use")
        p.update({"id": f"lore_page_{i}", "value": 1, "ilvl": 1, "stack_max": 1})
        lore.append(p)
    cleaver = row_of("items.json", "rusty_dagger")
    cleaver.update({"id": "crowfoot_cleaver", "ilvl": 8, "rarity": "epic", "value": 160, "dur_max": 120,
                    "effects": [{"type": "stat", "stat": "hp_max", "op": "add", "value": 8}]})
    cleaver["weapon"].update({"damage_min": 1.8, "damage_max": 3.0})
    stave = row_of("items.json", "bone_staff")
    stave.update({"id": "wardens_vigil", "ilvl": 8, "rarity": "epic", "value": 210, "dur_max": 130,
                  "effects": [{"type": "stat", "stat": "minion_dmg_mult", "op": "add", "value": 0.1},
                              {"type": "stat", "stat": "mana_max", "op": "add", "value": 20}]})
    stave["weapon"].update({"damage_min": 3.4, "damage_max": 5.4})
    upsert("items.json", [key, tome] + lore + [cleaver, stave])
    text_add(DATA / "text" / "en.json", "item", {
        "barrow_key": {"name": "Barrow Key", "flavor": "Green with age. It turns more than one lock."},
        "tome_leather_scrap": {"name": "Tanner's Notes", "flavor": "Teaches: leather scrap armour."},
        "lore_page_1": {"name": "Torn Page: The Marches", "flavor": "'We carry our dead past the last milestone, so the holy soil stays clean.'"},
        "lore_page_2": {"name": "Torn Page: The Warden", "flavor": "'He swore to hold the barrow shut. Nobody asked what he would do when it held him too.'"},
        "lore_page_3": {"name": "Torn Page: Maera", "flavor": "'The Inquisitor burned the woman. He could not burn what she had taught the stones.'"},
        "crowfoot_cleaver": {"name": "Crowfoot Cleaver", "flavor": "Hesk never cleaned it. It never mattered."},
        "wardens_vigil": {"name": "Warden's Vigil", "flavor": "It still wants to keep watch."}})


def loot() -> None:
    pool = row_of("loot_tables.json", "pool_gear_low")
    pool.update({"id": "pool_gear_rare", "rarity_cap": "rare",
                 "rarity_weights": {"common": 0, "uncommon": 0, "rare": 100, "epic": 0, "legendary": 0, "relic": 0}})
    ilvl = {"source": "monster", "offset": 0, "min": 1, "max": 10}
    zone_ilvl = {"source": "zone", "offset": 0, "min": 1, "max": 10}

    def table(rid, entries, guaranteed, rolls=(1, 1), delivery="ground", lv=None, cap="rare"):
        return {"id": rid, "rolls": {"min": rolls[0], "max": rolls[1]}, "entries": entries, "ilvl": lv or zone_ilvl,
                "rarity_cap": cap, "delivery": delivery, "guaranteed": guaranteed}

    gravewalker = [{"item": p, "weight": 6} for p in ("rag_hood", "rag_robe", "rag_wraps", "leather_breeches", "leather_slippers")]
    upsert("loot_tables.json", [
        pool,
        table("mon_crowfoot_captain", [{"table": "pool_gear_rare", "weight": 1}],
              [{"gold": {"min": 60, "max": 90}}, {"item": "crowfoot_cleaver"}, {"item": "bandit_badge"}],
              delivery="corpse", lv=ilvl, cap="epic"),
        table("mon_barrow_warden", [{"table": "pool_gear_rare", "weight": 1}],
              [{"gold": {"min": 100, "max": 140}}, {"item": "wardens_vigil"}, {"item": "bone_fragment", "count": {"min": 4, "max": 6}},
               {"item": "soul_shard"}], delivery="corpse", lv=ilvl, cap="epic"),
        table("chest_gm_ruin", gravewalker + [{"table": "pool_potion", "weight": 20}],
              [{"gold": {"min": 20, "max": 40}}, {"item": "lore_page_1"}, {"item": "lore_page_3"}], rolls=(2, 3)),
        table("chest_gm_barrow_key", gravewalker, [{"item": "barrow_key"}, {"item": "torch"}, {"item": "lore_page_2"}]),
        table("chest_gm_barrow_locked", gravewalker, [{"gold": {"min": 50, "max": 80}}, {"table": "pool_gear_rare"}], rolls=(2, 2)),
    ])


def herb_drops() -> None:
    """Marsh leaf for the hermit's quest, from the beasts of the moor."""
    path = DATA / "loot_tables.json"
    lines = path.read_text(encoding="utf-8-sig").split("\n")
    for i, line in enumerate(lines):
        if re.search(r'"id": "mon_(green_slime|giant_rat|wild_boar|wolf)"', line) and '"marsh_leaf"' not in line:
            lines[i] = line.replace('"entries": [', '"entries": [{"item": "marsh_leaf", "weight": 22}, ', 1)
    write(path, "\n".join(lines))


def shops() -> None:
    def shop(rid, stock, picks, kind):
        s = row_of("shops.json", "shop_test")
        s.update({"id": rid, "name": f"shop.name.{rid}", "type": kind, "town_tier": 1, "town": "greymoor",
                  "level": 5, "stock": stock, "picks": picks, "gold_budget": {"base": 150, "per_tier": 50}})
        s.pop("rares", None)
        return s

    def st(item, n, always=True, weight=None):
        r = {"item": item, "min": n, "max": n}
        r.update({"always": True} if always else {"weight": weight or 10})
        return r

    upsert("shops.json", [
        shop("shop_hermit", [st("marsh_leaf", 6), st("bloodwort", 4), st("empty_vial", 10),
                             st("minor_healing_draught", 3), st("minor_mana_draught", 3)], 0, "general"),
        shop("shop_frontier_trader", [st("torch", 6), st("bandage", 10), st("tome_leather_scrap", 1),
                                      st("rusty_dagger", 1), st("wooden_club", 1, False), st("oak_staff", 1, False),
                                      st("short_bow", 1, False), st("leather_cap", 1, False),
                                      st("leather_jerkin", 1, False), st("linen_hood", 1, False)], 3, "general"),
    ])


def recipe_unlocks() -> None:
    path = DATA / "recipes.json"
    text = path.read_text(encoding="utf-8-sig")
    for rid, unlock in (("minor_healing_draught", {"type": "quest"}), ("leather_scrap_armor", {"type": "tome"}),
                        ("bone_charm", {"type": "quest"})):
        text = re.sub(r'("id": ?"%s".*?"unlock": ?)\{[^{}]*\}' % rid,
                      lambda m: m.group(1) + json.dumps(unlock), text, count=1, flags=re.S)
    write(path, text)


# ------------------------------------------------------------------ flags, balance, maps, markers

def misc(P: dict) -> None:
    flags = [("greymoor.camp_cleared", "bool", False), ("greymoor.warden_dead", "bool", False),
             ("greymoor.barrow_gate_open", "bool", False), ("greymoor.legion_stored", "bool", False),
             ("greymoor.legion_summoned", "bool", False), ("greymoor.inventory_seen", "bool", False),
             ("act1.crypt_hideout", "bool", False)]
    upsert("flags.json", [{"id": i, "scope": "global", "type": t, "default": d, "note": "Step 42"} for i, t, d in flags])

    bal = DATA / "balance.json"
    if "greymoor" not in load(bal):
        knobs = {"xp_mult": 1.0, "monster_hp_mult": 1.0, "monster_dmg_mult": 1.0, "spawn_density_mult": 1.0,
                 "respawn_mult": 1.0, "drop_rate_mult": 1.0, "crowns_mult": 1.0, "warden_hp_mult": 1.0,
                 "elite_chance": 0.03, "hint_delay_s": 180, "tutorial_enabled": True, "level_max": 10,
                 "slam_every_s": 6.0, "slam_telegraph_s": 0.8, "adds_every_s": 20.0, "adds_cap": 4,
                 "nova_every_s": 8.0, "nova_telegraph_s": 1.2, "phase2_speed": 1.25, "charge_every_s": 7.0,
                 "charge_telegraph_s": 0.8, "charge_speed": 220, "charge_s": 0.45, "rally_every_s": 15.0,
                 "rally_mult": 1.15, "rally_s": 8.0, "rally_px": 128}
        text = bal.read_text(encoding="utf-8-sig")
        cut = text.index("{") + 1
        write(bal, text[:cut] + '\n  "greymoor": ' + json.dumps(knobs) + "," + text[cut:])

    maps = load(DATA / "maps.json")
    have = {r["id"] for r in maps["rows"]}
    upsert("maps.json", [r for r in (
        {"id": "hollow_crypt", "kind": "dungeon", "source": "world/maps/hollow_crypt.json", "size": [48, 36],
         "indoor": True, "season": "none", "persistent": True},
        {"id": "weeping_barrow", "kind": "dungeon", "source": "world/maps/weeping_barrow.json", "size": [72, 62],
         "indoor": True, "season": "none", "persistent": True}) if r["id"] not in have])

    mk = DATA / "markers.json"
    doc = load(mk)
    ow = [("gm_crypt", P["crypt"]), ("gm_barrow", P["barrow"]), ("gm_camp", P["camp"])]
    text = mk.read_text(encoding="utf-8-sig")
    have = {m["id"] for m in doc["maps"]["overworld"]}
    add = "".join("\n   " + json.dumps({"id": i, "x": a[0], "y": a[1], "facing": "down", "tags": ["greymoor"]}) + ","
                  for i, a in ow if i not in have)
    cut = text.index("[", text.index('"overworld"')) + 1
    text = text[:cut] + add + text[cut:]
    for mp, rows in (("hollow_crypt", [("hc_door", 24, 32), ("hc_shrine", 24, 9)]),
                     ("weeping_barrow", [("wb_door", 36, 58), ("wb_arena", 36, 20), ("wb_warden", 36, 11)])):
        if mp not in doc["maps"]:
            block = ",\n".join("   " + json.dumps({"id": i, "x": x, "y": y, "facing": "up", "tags": ["greymoor"]}) for i, x, y in rows)
            cut = text.index("{", text.index('"maps"')) + 1
            text = text[:cut] + f'\n  "{mp}": [\n{block}\n  ],' + text[cut:]
    write(mk, text)


def main() -> int:
    from greymoor_story import quests_dialogue_text

    g = Ground()
    hollow_crypt()
    weeping_barrow()
    P = places(g)
    monsters()
    items()
    loot()
    herb_drops()
    actors()
    shops()
    containers(g, P)
    recipe_unlocks()
    misc(P)
    quests_dialogue_text(DATA, dump)
    rows_doc(DATA / "greymoor.json", zones(g) + P["rows"], "Step 42 placements and zones. Written by tools/worldgen/scenes/build_greymoor.py")
    ax, ay = 304, 1646
    d = g.reach(*P["crypt"])
    print(f"greymoor: {len(P['rows'])} placements; awakening ({ax},{ay}) -> Hollow Crypt {d} walking tiles "
          f"(~{d / 5:.0f} s); barrow {g.reach(*P['barrow'])} tiles, camp {g.reach(*P['camp'])} tiles")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
