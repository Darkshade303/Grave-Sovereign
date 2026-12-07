"""Writes datafiles/data/loot_tables.json and chests.json and points monsters/animals at their tables (Step 32)."""
import json
import re
from pathlib import Path

DATA = Path(__file__).resolve().parents[1] / "datafiles" / "data"


def item(i, w, lo=1, hi=1):
    e = {"item": i, "weight": w}
    if (lo, hi) != (1, 1):
        e["count"] = {"min": lo, "max": hi}
    return e


def nothing(w):
    return {"nothing": True, "weight": w}


def sub(t, w):
    return {"table": t, "weight": w}


def gold(lo, hi):
    return {"gold": {"min": lo, "max": hi}}


def table(tid, entries, rolls=(1, 1), guaranteed=None, delivery="ground", cap="relic", pity="", ilvl=("monster", 0)):
    t = {"id": tid, "rolls": {"min": rolls[0], "max": rolls[1]}, "entries": entries,
         "ilvl": {"source": ilvl[0], "offset": ilvl[1], "min": 1, "max": 100},
         "rarity_cap": cap, "delivery": delivery}
    if guaranteed:
        t["guaranteed"] = guaranteed
    if pity:
        t["pity"] = {"key": pity}
    return t


GEAR_LOW = ["rusty_dagger", "wooden_club", "oak_staff", "short_bow", "bone_wand", "linen_hood", "leather_cap",
            "leather_jerkin", "linen_trousers", "linen_shoes", "linen_wraps", "ragged_cloak", "cloth_pouch"]
GEAR_MID = ["iron_dagger", "iron_sword", "iron_mace", "hunting_bow", "willow_wand", "bone_staff", "mail_coif",
            "mail_hauberk", "mail_chausses", "mail_boots", "mail_mittens", "hide_cloak", "leather_satchel"]
JEWEL = ["ruby_ring", "sapphire_ring", "emerald_ring", "onyx_ring", "ember_amulet", "frost_amulet",
         "grave_amulet", "seer_amulet", "soul_chip"]
POTIONS = [("bandage", 40), ("minor_healing_draught", 30), ("minor_mana_draught", 20), ("minor_stamina_draught", 10)]

tables = [
    table("pool_gear_low", [item(i, 10) for i in GEAR_LOW]),
    table("pool_gear_mid", [item(i, 10) for i in GEAR_MID]),
    table("pool_jewel", [item(i, 10) for i in JEWEL]),
    table("pool_potion", [item(i, w) for i, w in POTIONS]),
]

# id: (trophy/material entries, gold range, delivery, gear weight)
MONSTERS = {
    "green_slime": ([item("slime_gel", 70), item("marsh_leaf", 15)], (0, 2), "ground", 3),
    "blue_slime": ([item("slime_gel", 50), item("blue_slime_gel", 25)], (1, 3), "ground", 4),
    "giant_rat": ([item("rat_tail", 55), item("raw_meat", 15)], (0, 2), "ground", 2),
    "giant_bat": ([item("bat_wing", 65)], (0, 2), "ground", 2),
    "carrion_crow": ([item("crow_feather", 65, 1, 3)], (0, 2), "ground", 2),
    "wolf": ([item("wolf_pelt", 45), item("raw_meat", 25), item("wolf_fang", 15)], (1, 5), "ground", 3),
    "dire_wolf": ([item("wolf_pelt", 45), item("wolf_fang", 30), item("thick_hide", 20)], (3, 12), "ground", 6),
    "wild_boar": ([item("boar_tusk", 40), item("animal_fat", 35), item("raw_meat", 40, 1, 2), item("leather_scrap", 15)], (1, 6), "ground", 3),
    "giant_spider": ([item("spider_silk", 60, 1, 2), item("ichor_vial", 15)], (2, 7), "ground", 4),
    "skeleton": ([item("bone_fragment", 60, 1, 3), item("long_bone", 15)], (1, 5), "ground", 6),
    "skeleton_warrior": ([item("bone_fragment", 60, 1, 3)], (0, 0), "ground", 0),
    "bone_knight": ([item("bone_fragment", 60, 1, 3)], (0, 0), "ground", 0),
    "zombie": ([item("rotten_flesh", 60), item("linen_cloth", 15), item("animal_fat", 10)], (0, 3), "corpse", 5),
    "goblin_grunt": ([item("goblin_trinket", 50)], (1, 6), "corpse", 10),
    "goblin_archer": ([item("goblin_trinket", 50)], (1, 6), "corpse", 10),
    "goblin_shaman": ([item("goblin_trinket", 40), item("mooncap", 20), item("bloodwort", 20), item("empty_vial", 15)], (3, 12), "corpse", 16),
    "bandit_thug": ([item("bandit_badge", 50), item("stale_bread", 15)], (4, 14), "corpse", 14),
    "bandit_archer": ([item("bandit_badge", 50), item("hard_cheese", 15)], (4, 14), "corpse", 14),
    "bandit_cutthroat": ([item("bandit_badge", 45)], (6, 20), "corpse", 20),
    "cairn_wraith": ([item("grave_dust", 60, 1, 2), item("death_essence", 15)], (5, 18), "ground", 10),
}
ANIMALS = {
    "rabbit": [item("raw_meat", 80), item("leather_scrap", 40)],
    "deer": [item("raw_meat", 80, 2, 3), item("animal_fat", 35), item("thick_hide", 50), item("long_bone", 25)],
    "fox": [item("leather_scrap", 70, 1, 2), item("raw_meat", 30)],
    "chicken": [item("raw_meat", 80), item("egg", 30)],
    "cow": [item("raw_meat", 90, 2, 4), item("thick_hide", 60), item("long_bone", 30)],
    "sheep": [item("raw_meat", 80, 1, 3), item("wool_cloth", 50)],
    "pig": [item("raw_meat", 90, 2, 3), item("animal_fat", 60), item("leather_scrap", 40)],
    "songbird": [item("crow_feather", 40)],
    "frog": [item("raw_meat", 25)],
}

for mid, (mats, g, delivery, gw) in MONSTERS.items():
    entries = list(mats) + [nothing(35)]
    if gw:
        entries += [sub("pool_gear_low", gw), sub("pool_jewel", max(1, gw // 4)), sub("pool_potion", gw // 2 or 1)]
    tables.append(table("mon_" + mid, entries, delivery=delivery, guaranteed=[gold(*g)] if g[1] > 0 else None))
for aid, mats in ANIMALS.items():
    tables.append(table("mon_" + aid, mats + [nothing(20)], rolls=(1, 2), cap="common"))

tables += [
    table("chest_t1", [sub("pool_gear_low", 30), sub("pool_potion", 45), item("stale_bread", 15), item("linen_cloth", 10, 1, 3),
                       item("wood", 12, 1, 3), item("empty_vial", 12, 1, 2), item("marsh_leaf", 10, 1, 2),
                       item("mooncap", 5), item("recipe_note_herbal_salve", 3)],
          rolls=(2, 3), guaranteed=[gold(5, 20)], cap="rare", pity="chest", ilvl=("zone", 0)),
    table("chest_t2", [sub("pool_gear_low", 30), sub("pool_gear_mid", 20), sub("pool_potion", 35), sub("pool_jewel", 8),
                       item("iron_ingot", 12, 1, 2), item("empty_vial", 10, 1, 3), item("bloodwort", 10, 1, 2),
                       item("mooncap", 6, 1, 2), item("wood", 8, 2, 4)],
          rolls=(2, 4), guaranteed=[gold(15, 50)], cap="epic", pity="chest", ilvl=("zone", 2)),
    table("chest_t3", [sub("pool_gear_mid", 50), sub("pool_potion", 25), sub("pool_jewel", 20), item("silver_ingot", 10, 1, 2)],
          rolls=(3, 4), guaranteed=[gold(40, 120)], cap="legendary", pity="chest", ilvl=("zone", 5)),
    table("chest_t4", [sub("pool_gear_mid", 50), sub("pool_jewel", 30), sub("pool_potion", 20), item("death_essence", 10, 1, 2)],
          rolls=(4, 5), guaranteed=[gold(100, 300)], cap="relic", pity="chest", ilvl=("zone", 8)),
    table("break_wood", [nothing(60), item("stale_bread", 10), item("linen_cloth", 10), item("coal", 8, 1, 2), item("wood", 14, 1, 2), item("empty_vial", 6),
                         item("red_apple", 12)], cap="common", ilvl=("zone", 0)),
    table("break_urn", [nothing(60), item("grave_dust", 20), item("bone_fragment", 20, 1, 2)],
          cap="common", ilvl=("zone", 0)),
]

chests = [{"id": "chest_t%d" % n, "tier": n, "table": "chest_t%d" % n, "lock": {"type": "none"},
           "sprite": "prop/loot_chest_t%d" % n} for n in range(1, 5)]
chests += [{"id": "barrel", "kind": "breakable", "table": "break_wood", "hp": 10, "sprite": "prop/loot_barrel"},
           {"id": "crate", "kind": "breakable", "table": "break_wood", "hp": 12, "sprite": "prop/loot_crate"},
           {"id": "urn", "kind": "breakable", "table": "break_urn", "hp": 6, "sprite": "prop/loot_urn"}]


def dump(name, rows):
    body = ",\n".join("    " + json.dumps(r) for r in rows)
    text = '{\n  "schema": 1,\n  "rows": [\n' + body + '\n  ]\n}\n'
    (DATA / (name + ".json")).write_text(text, encoding="utf-8", newline="\n")


dump("loot_tables", tables)
dump("chests", chests)
print("tables", len(tables), "containers", len(chests))
