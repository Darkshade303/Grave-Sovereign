"""Step 44: writes the NPC data files (classes, abilities, jobs, traits, names, named cast, text).

Run: python tools/npc/build_npc_data.py   (deterministic, no random numbers). Edit the tables here, not the JSON.
"""
from __future__ import annotations

import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
DATA = ROOT / "datafiles" / "data"


def write(name: str, doc: dict) -> None:
    path = DATA / name
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(doc, indent=1, ensure_ascii=False) + "\n", encoding="utf-8", newline="\n")
    print("wrote", path.relative_to(ROOT).as_posix())


# attributes in order: Might, Vigor, Agility, Intellect, Willpower, Command
def attrs(first: int, second: int) -> tuple[list[int], list[float]]:
    base = [5, 5, 5, 5, 5, 3]
    growth = [0.5, 0.5, 0.5, 0.5, 0.5, 0.2]
    base[first] += 5
    base[second] += 3
    growth[first] = 2.0
    growth[second] = 1.5
    return base, growth


def gear(kind: list[list[str]]) -> list[list[str]]:
    return kind


GUARD_GEAR_IDS = ["guard_t1", "guard_t2", "guard_t3", "guard_t4", "guard_t5"]
actor_rows = {r["id"]: r for r in json.loads((DATA / "actor_defs.json").read_text(encoding="utf-8-sig"))["rows"]}
GUARD_GEAR = [actor_rows[i].get("equipment", []) for i in GUARD_GEAR_IDS]
NO_GEAR = [[], [], [], [], []]

# id, label, colour, two main attributes, mode, weight, skills, abilities, jobs, goals, trait affinity, equipment
CLASSES = [
    ("knight", "Knight", "#8b93a8", (0, 1), "adventurer", 6, ["melee", "guarding"], ["npc_shield_bash"],
     ["guard", "captain", "caravan_escort", "paladin", "adventurer", "arena_master", "fighter"],
     [1, 2, 3, 2, 2, 1], {"brave": 3, "proud": 2, "loyal": 2, "protective": 3}, GUARD_GEAR),
    ("ranger", "Ranger", "#4f8235", (2, 0), "adventurer", 8, ["archery", "hunting"], ["npc_aimed_shot"],
     ["hunter", "scout", "forester", "courier"], [2, 2, 2, 3, 2, 1], {"curious": 2, "secretive": 2, "brave": 2}, NO_GEAR),
    ("mage", "Mage", "#538cb3", (3, 4), "adventurer", 4, ["arcana", "research"], ["npc_arcane_bolt"],
     ["adventurer", "court_mage", "battle_mage", "scribe"], [1, 3, 1, 3, 2, 1], {"curious": 3, "rational": 3, "proud": 2}, NO_GEAR),
    ("cleric", "Cleric", "#e6dfcb", (4, 1), "adventurer", 5, ["healing", "prayer"], ["npc_mend", "npc_smite"],
     ["priest", "healer", "inquisitor", "bishop"], [1, 2, 3, 2, 1, 2], {"pious": 5, "kind": 2, "forgiving": 2}, NO_GEAR),
    ("rogue", "Rogue", "#605a6c", (2, 3), "adventurer", 6, ["stealth", "lockpicking"], ["npc_backstab"],
     ["informant", "thief", "bounty_hunter"], [3, 2, 1, 2, 2, 2], {"thieving": 3, "secretive": 3, "greedy": 2}, NO_GEAR),
    ("merchant", "Merchant", "#dcb744", (3, 4), "tradesperson", 10, ["trading"], [],
     ["shopkeeper", "caravan_master", "fence", "banker", "teller", "steward"],
     [3, 1, 1, 2, 2, 1], {"greedy": 3, "ambitious": 2, "gossip": 2}, NO_GEAR),
    ("blacksmith", "Blacksmith", "#a5553c", (0, 1), "tradesperson", 6, ["smithing"], [],
     ["smith", "armorer", "builder"], [2, 1, 2, 3, 1, 1], {"diligent": 3, "proud": 2, "honest": 2}, NO_GEAR),
    ("alchemist", "Alchemist", "#9f6fcc", (3, 1), "tradesperson", 5, ["alchemy", "gathering"], [],
     ["apothecary", "herbalist"], [2, 2, 1, 3, 1, 1], {"curious": 3, "rational": 2, "superstitious": 2}, NO_GEAR),
    ("farmer", "Farmer", "#93683d", (1, 0), "tradesperson", 30, ["farming", "cooking", "fishing"], [],
     ["farmer", "fisher", "cook", "innkeeper", "miller", "laborer", "miner", "woodcutter", "servant", "barmaid"],
     [3, 1, 2, 1, 1, 1], {"diligent": 2, "superstitious": 2, "honest": 2, "drunkard": 1.5}, NO_GEAR),
    ("bard", "Bard", "#c65a43", (4, 2), "tradesperson", 4, ["performing"], [],
     ["tavern_bard", "town_crier", "barmaid", "courier"], [2, 2, 1, 3, 1, 1], {"gossip": 4, "drunkard": 2, "ambitious": 2}, NO_GEAR),
]
GOALS = ["earn_money", "rank_up", "protect_town", "improve_skill", "buy_gear", "seek_revenge"]

# Step 47: party role, risk (share of risk.max_ratio), planner action weights (higher = cheaper), typical day
BEHAVIOUR = {
    "knight": ("tank", 1.0, {"patrol": 1.5, "guard_gate": 1.4, "escort": 1.4, "fight_monsters": 1.4},
               "Drills or walks the wall, hunts monsters with a party, rests at the inn."),
    "ranger": ("damage", 0.9, {"hunt": 1.5, "scout": 1.4, "forage": 1.4, "fight_monsters": 1.2},
               "Leaves early to hunt and scout, sells hides at the market."),
    "mage": ("damage", 0.9, {"study": 1.5, "fight_monsters": 2.0, "sell_loot": 1.2},
             "Studies at home, joins a party when coin or practice calls."),
    "cleric": ("healer", 0.85, {"pray": 1.5, "heal": 1.5, "fight_monsters": 1.2},
               "Prays and tends the hurt, goes out to keep a party alive."),
    "rogue": ("damage", 0.85, {"scout": 1.4, "socialise": 1.3, "fight_monsters": 1.4},
              "Listens at the inn, scouts the roads, takes what a fight pays."),
    "merchant": ("damage", 0.5, {"buy": 1.3, "sell": 1.2, "trade_travel": 1.4, "hire_escort": 1.2, "deliver": 1.2},
                 "Buys in the morning, sells or travels, counts coin at night."),
    "blacksmith": ("damage", 0.5, {"craft": 1.4, "repair_gear": 1.3, "buy": 1.2, "sell": 1.2},
                   "Works the forge, buys stock, sells what was made."),
    "alchemist": ("damage", 0.5, {"gather": 1.3, "brew": 1.4, "sell": 1.2},
                  "Gathers herbs, brews, sells the bottles."),
    "farmer": ("damage", 0.5, {"tend_farm": 1.4, "gather": 1.2, "sell": 1.2, "fetch_water": 1.2},
               "Tends the fields, fetches water, sells the surplus."),
    "bard": ("damage", 0.5, {"perform": 1.4, "socialise": 1.3, "travel_to": 1.2},
             "Sleeps late, collects stories, plays at the inn."),
}


# Step 47 B2: how a class fights on screen: style, basic attack, health and damage per point of npc_power
FIGHT = {
    "knight": ("tank", "npc_strike", 1.82, 1.15), "ranger": ("kite", "npc_shot", 0.94, 1.0),
    "mage": ("caster", "npc_strike", 0.59, 0.7), "cleric": ("healer", "npc_strike", 1.02, 0.7),
    "rogue": ("flank", "npc_strike", 1.45, 1.7),
}


def classes() -> None:
    rows = []
    for cid, _label, colour, main, mode, weight, skills, abil, jobs, goals, affinity, equip in CLASSES:
        base, growth = attrs(*main)
        rows.append({
            "id": cid, "name_key": f"npc.class.{cid}", "color": colour, "mode": mode, "base_stats": base,
            "growth": growth, "equipment_by_tier": equip, "abilities": abil, "skills": skills,
            "preferred_jobs": jobs, "wardrobe": cid, "dialogue_style": cid, "population_weight": weight,
            "goal_weights": dict(zip(GOALS, goals)), "trait_affinity": affinity,
            "role": BEHAVIOUR[cid][0], "risk": BEHAVIOUR[cid][1], "action_weights": BEHAVIOUR[cid][2],
            "typical_day": BEHAVIOUR[cid][3],
            "combat": dict(zip(("style", "attack", "hp", "damage"), FIGHT.get(cid, ("civil", "npc_strike", 1.0, 0.4)))),
        })
    write("npc_classes.json", {"schema": 1, "notes": "Generated by tools/npc/build_npc_data.py.", "rows": rows})


def abilities() -> None:
    def ability(aid: str, school: str, rng_px: int, effect: dict, cooldown: float, mana: int = 0,
                target: str = "actor", tags: tuple = ()) -> dict:
        return {
            "id": aid, "npc_only": True, "school": school, "tier": 1, "tags": ["npc", *tags], "status": "live",
            "requires_system": "", "cost": {"mana": mana}, "cooldown_s": cooldown,
            "cast": {"mode": "instant", "time_s": 0, "tick_s": 0, "max_s": 0, "move_mult": 0.6,
                     "interruptible": True, "gcd": True},
            "target": target, "range_px": rng_px, "shape": {}, "effects": [effect], "taint": 0,
            "name_key": f"npc.ability.{aid}", "desc_key": f"npc.ability.{aid}_desc", "icon": "",
            "vfx": {}, "level_curve": False,
        }

    def dmg(kind: str, base: int) -> dict:
        return {"kind": "damage", "type": kind, "base": base}

    def shot(kind: str, base: int) -> dict:
        return {"kind": "projectile", "projectile": "bolt", "effects": [dmg(kind, base)]}

    rows = [
        ability("npc_shield_bash", "martial", 24, dmg("physical", 12), 6),
        ability("npc_aimed_shot", "martial", 160, shot("physical", 20), 5, target="direction"),
        ability("npc_arcane_bolt", "arcane", 150, shot("shock", 18), 2, mana=10, target="direction"),
        ability("npc_mend", "holy", 120, {"kind": "heal", "base": 40}, 8, mana=12),
        ability("npc_smite", "holy", 120, dmg("holy", 16), 4, mana=8, tags=("vs_undead",)),
        ability("npc_backstab", "martial", 24, dmg("physical", 22), 6),
    ]
    write("npc_abilities.json", {
        "schema": 1, "notes": "spells.json row shape, npc_only; cast by NPC fighters only (never in the book or the tree).",
        "rows": rows,
    })


# id, label, classes, plot types, min tier, wage, level range key, priority, flags
JOBS = [
    ("captain", "Guard Captain", ["knight"], ["barracks"], 3, 9, "guard", 1, "g"),
    ("guard", "Guard", ["knight", "ranger"], ["barracks", "guard_post", "watchtower"], 1, 4, "guard", 2, "g"),
    ("paladin", "Paladin", ["knight"], ["cathedral", "temple"], 4, 10, "elite", 2, "g"),
    ("battle_mage", "Battle Mage", ["mage"], ["mage_tower"], 5, 12, "elite", 2, "g"),
    ("innkeeper", "Innkeeper", ["farmer"], ["inn"], 1, 6, "trade", 10, ""),
    ("shopkeeper", "Shopkeeper", ["merchant"], ["general_store", "stall"], 1, 6, "trade", 11, ""),
    ("priest", "Priest", ["cleric"], ["chapel", "temple", "cathedral"], 1, 4, "trade", 12, ""),
    ("smith", "Smith", ["blacksmith"], ["smithy"], 1, 7, "trade", 13, ""),
    ("guildmaster", "Guild Master", ["knight", "mage", "ranger"], ["guild_hall", "guild_hq"], 3, 12, "elite", 14, ""),
    ("guild_instructor", "Guild Instructor", ["knight", "mage", "ranger", "rogue"], ["guild_hall", "guild_hq"], 3, 8,
     "adventurer", 16, ""),                                                     # Step 56
    ("apothecary", "Apothecary", ["alchemist"], ["alchemist"], 2, 7, "trade", 15, ""),
    ("miller", "Miller", ["farmer"], ["mill"], 1, 5, "trade", 20, ""),
    ("farmer", "Farmer", ["farmer"], ["field"], 1, 3, "trade", 21, "r"),
    ("fisher", "Fisher", ["farmer"], ["pier"], 1, 3, "trade", 22, ""),
    ("miner", "Miner", ["farmer", "blacksmith"], ["mine"], 1, 4, "trade", 23, "r"),
    ("bishop", "Bishop", ["cleric"], ["cathedral"], 5, 15, "elite", 24, ""),
    ("steward", "Steward", ["merchant"], ["manor"], 3, 8, "trade", 25, ""),
    ("banker", "Banker", ["merchant"], ["bank"], 4, 12, "trade", 26, ""),
    ("court_mage", "Court Mage", ["mage"], ["mage_tower"], 4, 14, "adventurer", 27, ""),
    ("arena_master", "Arena Master", ["knight"], ["arena"], 4, 9, "adventurer", 28, ""),
    ("guild_clerk", "Guild Clerk", ["merchant", "bard"], ["guild_hall", "guild_hq"], 2, 5, "trade", 29, ""),   # Step 56: outposts at T2
    ("scribe", "Scribe", ["mage"], ["university"], 2, 5, "trade", 30, "r"),
    ("barmaid", "Tavern Server", ["farmer", "bard"], ["inn"], 1, 3, "trade", 31, ""),
    ("teller", "Teller", ["merchant"], ["bank"], 4, 5, "trade", 32, ""),
    ("fighter", "Arena Fighter", ["knight", "rogue"], ["arena"], 4, 6, "adventurer", 33, ""),
    ("servant", "Servant", ["farmer"], ["manor"], 3, 2, "trade", 34, ""),
    ("cook", "Cook", ["farmer"], ["inn", "home"], 1, 3, "trade", 35, ""),
    ("laborer", "Labourer", ["farmer", "blacksmith", "alchemist"], ["home"], 1, 2, "trade", 40, "r"),
    ("woodcutter", "Woodcutter", ["farmer"], ["lumberyard"], 1, 3, "trade", 24, "r"),
    ("hunter", "Hunter", ["ranger"], [], 1, 4, "adventurer", 50, "r"),
    ("scout", "Scout", ["ranger"], [], 2, 4, "adventurer", 50, "r"),
    ("forester", "Forester", ["ranger"], ["lumberyard", "grove"], 1, 3, "adventurer", 25, "r"),
    ("courier", "Courier", ["ranger", "bard"], [], 2, 3, "trade", 50, "r"),
    ("builder", "Builder", ["blacksmith", "farmer"], [], 2, 4, "trade", 50, "r"),
    ("caravan_escort", "Caravan Escort", ["knight"], [], 1, 5, "adventurer", 50, "r"),
    ("adventurer", "Adventurer", ["knight", "mage"], [], 1, 0, "adventurer", 50, "r"),
    ("healer", "Healer", ["cleric"], [], 1, 4, "trade", 50, "r"),
    ("inquisitor", "Inquisitor", ["cleric"], [], 4, 12, "elite", 50, ""),
    ("informant", "Informant", ["rogue"], [], 1, 2, "adventurer", 50, "r"),
    ("thief", "Thief", ["rogue"], [], 1, 0, "adventurer", 50, "r"),
    ("bounty_hunter", "Bounty Hunter", ["rogue"], [], 2, 6, "adventurer", 50, "r"),
    ("caravan_master", "Caravan Master", ["merchant"], [], 2, 8, "trade", 50, "r"),
    ("fence", "Fence", ["merchant"], [], 2, 5, "trade", 50, "r"),
    ("armorer", "Armourer", ["blacksmith"], ["smithy"], 1, 6, "trade", 50, "r"),
    ("herbalist", "Herbalist", ["alchemist"], [], 1, 4, "trade", 50, "r"),
    ("tavern_bard", "Tavern Bard", ["bard"], [], 1, 3, "trade", 50, "r"),
    ("town_crier", "Town Crier", ["bard"], [], 2, 3, "trade", 50, "r"),
]
# work-slot names used by the town plans that differ from the job id
SLOT_NAMES = {"shopkeeper": ["merchant", "vendor"], "apothecary": ["alchemist"], "court_mage": ["mage"],
              "scribe": ["scholar"], "guildmaster": ["guild_master"], "laborer": ["craft"], "farmer": ["farm"]}


GUILD_SCHED = {"guild_clerk": "guild_staff", "guildmaster": "guild_staff", "guild_instructor": "guild_staff"}   # Step 56: 08-20
NEEDS_PLACE = {"woodcutter", "forester", "miner"}     # Step 51c: a resident only takes this job in a town that has a work place for it


def jobs() -> None:
    rows = []
    for jid, _label, cls, plots, tier, wage, lv, prio, flags in JOBS:
        rows.append({
            "id": jid, "name_key": f"npc.job.{jid}", "classes": cls, "plots": plots, "min_tier": tier,
            "wage_per_day": wage, "uniform": "guard" if "g" in flags else "", "guard": "g" in flags,
            "resident": "r" in flags, "priority": prio, "slot_names": [jid] + SLOT_NAMES.get(jid, []),
            "schedule_template": "guard" if "g" in flags else GUILD_SCHED.get(jid, "day_worker"), "skill": "",
            "level_by_tier": lv, "gold_start": [max(2, wage * 2), max(10, wage * 8)],
            "needs_place": jid in NEEDS_PLACE,
        })
    write("jobs.json", {"schema": 1, "notes": "Generated by tools/npc/build_npc_data.py.", "rows": rows})


TRAITS = ["brave", "cowardly", "greedy", "generous", "pious", "skeptical", "curious", "lazy", "diligent", "vengeful",
          "forgiving", "gossip", "secretive", "loyal", "ambitious", "kind", "cruel", "superstitious", "rational",
          "drunkard", "honest", "thieving", "protective", "proud"]
CONFLICTS = [("brave", "cowardly"), ("generous", "greedy"), ("kind", "cruel"), ("honest", "thieving"),
             ("lazy", "diligent"), ("forgiving", "vengeful"), ("rational", "superstitious"), ("gossip", "secretive"),
             ("pious", "skeptical")]
# only the values that differ from neutral
MODS = {
    "brave": {"flee_hp_delta": -0.15, "goal_mult": {"protect_town": 1.3}},
    "cowardly": {"flee_hp_delta": 0.25, "goal_mult": {"protect_town": 0.5}},
    "greedy": {"goal_mult": {"earn_money": 1.5}, "crime_mult": 1.3},
    "generous": {"goal_mult": {"earn_money": 0.7}},
    "pious": {"action_mult": {"pray": 2.0}, "crime_mult": 0.7},
    "skeptical": {"action_mult": {"pray": 0.4}},
    "curious": {"action_mult": {"wander": 1.4}, "gossip_mult": 1.2},
    "lazy": {"need_mult": {"rest": 1.3}, "action_mult": {"work": 0.7}},
    "diligent": {"action_mult": {"work": 1.3}},
    "vengeful": {"goal_mult": {"seek_revenge": 2.0}, "neg_memory_decay_mult": 0.4},
    "forgiving": {"goal_mult": {"seek_revenge": 0.3}, "neg_memory_decay_mult": 2.0},
    "gossip": {"gossip_mult": 2.0},
    "secretive": {"gossip_mult": 0.3},
    "loyal": {"goal_mult": {"protect_town": 1.2}},
    "ambitious": {"goal_mult": {"rank_up": 1.6, "improve_skill": 1.2}},
    "kind": {"action_mult": {"socialise": 1.2}, "crime_mult": 0.6},
    "cruel": {"crime_mult": 1.4},
    "superstitious": {"action_mult": {"pray": 1.3}, "flee_hp_delta": 0.05},
    "rational": {"goal_mult": {"improve_skill": 1.2}},
    "drunkard": {"need_mult": {"drink": 2.0}, "action_mult": {"tavern": 1.8}},
    "honest": {"crime_mult": 0.3},
    "thieving": {"crime_mult": 2.5},
    "protective": {"goal_mult": {"protect_town": 1.5}, "flee_hp_delta": -0.05},
    "proud": {"goal_mult": {"buy_gear": 1.3}, "neg_memory_decay_mult": 0.8},
}


def traits() -> None:
    rows = []
    for tid in TRAITS:
        row = {"id": tid, "name_key": f"npc.trait.{tid}",
               "conflicts": sorted([b for a, b in CONFLICTS if a == tid] + [a for a, b in CONFLICTS if b == tid]),
               "need_mult": {}, "goal_mult": {}, "action_mult": {}, "flee_hp_delta": 0, "gossip_mult": 1,
               "crime_mult": 1, "neg_memory_decay_mult": 1, "dialogue_tag": tid}
        row.update(MODS[tid])
        rows.append(row)
    write("traits.json", {"schema": 1, "notes": "Generated by tools/npc/build_npc_data.py.", "rows": rows})


def words(text: str) -> list[str]:
    return text.split()


CULTURES = {
    "imperial": (
        "Aldric Aurel Bastian Cassius Corvin Darian Edric Fabian Gaius Hadrian Idris Julian Lucan Magnus Marcel Octavian "
        "Percival Quintus Roderic Severin Tiberius Ulric Valerian Walther Lucius Matthias Alaric Benedict Conrad Dominic "
        "Emeric Florian",
        "Adela Agnes Aurelia Beatrix Cecily Claudia Delphine Eleanor Flavia Genevieve Helena Isolde Julia Katarin Livia "
        "Marcella Octavia Petra Rosalind Sabine Theodora Ursula Valeria Willa Amalia Cordelia Drusilla Emmeline Honoria "
        "Lavinia Maren Seraphine",
        "Ald Ash Bel Cas Cor Dun Fair Gold Hal Kings Lang Mont Stern White Wyn Marl",
        "born ford mont ley croft",
        "the_Elder the_Younger of_the_Gate of_the_Well the_Tall the_Short Redcap the_Quiet Ink-Fingers the_Pious "
        "of_the_Hill the_Lame One-Ear the_Fair the_Grey of_the_Bridge the_Stern Silvertongue the_Bold the_Meek "
        "Goldtooth of_the_Orchard",
    ),
    "peasant": (
        "Alf Bram Cole Dickon Ewan Finn Garth Hob Ivo Jory Kit Lew Mat Ned Osric Piers Rafe Sim Tam Wat Wilf Abel Barnaby "
        "Clem Dunstan Edwin Giles Hal Jankin Len Merrick Noll",
        "Alys Bess Cissy Dot Elsie Flora Gilly Hanna Ivy Joan Kate Lettie Meg Nell Ottilie Peg Rose Sibyl Tilda Una Wenna "
        "Ada Bridget Clover Dilys Edith Hazel Marjory Nan Posy Tansy Winnie",
        "Barley Bram Cob Dun Hay Hazel Mill Moss Oat Pear Reed Stub Thatch Turnip Wheat Brook",
        "wick field man er well",
        "Big Little Old_Boots Muddy the_Pig-Keeper Three-Teeth the_Ditcher Apple-Cheek the_Slow the_Quick Longshanks "
        "the_Red Squint the_Widow's Cabbage-Ear the_Whistler Barefoot the_Late Sorefoot the_Lucky Porridge "
        "of_the_Stile",
    ),
    "frontier": (
        "Arne Bjorn Cael Dag Eirik Falk Gunnar Hakon Ivar Jorund Kell Leif Mord Njal Orm Rolf Sten Torvald Ulf Vidar Brand "
        "Corm Dreng Egil Frode Grim Halvard Ketil Ragnar Skarde Tove Yngvar",
        "Astrid Brenna Dagny Eira Freya Gudrun Hild Inga Jorunn Kari Liv Magna Nanna Ragna Sif Solveig Thyra Tora Unn Vigdis "
        "Alva Bera Embla Frida Gerd Hedda Ylva Runa Sunniva Torunn Aslaug Randi",
        "Axe Bear Birch Black Cold Elk Flint Frost Hawk Iron Raven Rime Stone Storm Wolf Pine",
        "hand shield wood fell mane",
        "Half-Hand the_Bear the_Hard Icebeard the_Far-Walker Scarface the_Silent Snowfoot the_Old Twice-Wed "
        "the_Trapper Wolf-Bitten the_Stout Red-Hand the_Wanderer the_Grim Deep-Voice the_Climber Pike-Tooth "
        "the_Unlucky the_Hunter Furback",
    ),
    "outlaw": (
        "Ash Blue Crook Dagger Ferret Gall Hook Jack Knuckle Lark Mace Nick Pike Rook Skint Tuck Vey Wick Bran Coll Dace "
        "Ely Fitch Grub Hatch Jem Lasko Murrow Nym Quill Ratch Shade",
        "Birdie Cinder Doxy Ember Fenna Gorse Hex Jinx Kestrel Lace Mags Nettle Pip Quince Roux Sable Tansy Vix Wren Zilla "
        "Bryony Cat Dree Fray Hollis Ivory Mab Nix Rue Sorrel Thistle Yara",
        "Black Cut Dead Dusk Gallows Grave Hang Night Quick Red Salt Sly Smoke Split Thin Wrack",
        "purse blade jaw water hollow",
        "the_Knife Nine-Fingers the_Rat No-Name Gutter the_Smiler Two-Coats the_Eel the_Ghost Brand-Cheek "
        "the_Leech Slipknot the_Crow Dry-Eye the_Fox the_Drowned Patches the_Liar Cold-Foot the_Last "
        "Sweet-Talk the_Hound",
    ),
}
RESERVED = ["Brother Corwin", "Old Tobin", "Inquisitor Vane", "Captain Ser Haldane", "Perrin Hale",
            "Gorm the Butcher", "Maud, the Baker's Wife", "Marek the Headsman", "Ansa the Hermit",
            "Brannoc the Trader", "Maera's Echo"]


def names() -> None:
    cultures = {}
    for cid in sorted(CULTURES):
        male, female, stems, ends, bynames = CULTURES[cid]
        family = [s + e for s in words(stems) for e in words(ends)]
        cultures[cid] = {"male": words(male), "female": words(female), "family": family,
                         "bynames": [b.replace("_", " ") for b in words(bynames)]}
    write("name_pools.json", {"schema": 1, "notes": "Generated by tools/npc/build_npc_data.py.",
                              "reserved": RESERVED, "cultures": cultures})


def named() -> None:
    # id, def (actor def: look and dialogue; "" = generic body), class, job, level, traits, tier, town, flags
    rows = [
        ("brother_corwin", "cleric", "priest", 6, ["pious", "kind", "secretive"], "notable", "halvern", {}),
        ("old_tobin", "farmer", "laborer", 3, ["kind", "gossip", "drunkard"], "generic", "", {}),
        ("inquisitor_vane", "cleric", "inquisitor", 30, ["cruel", "pious", "ambitious"], "essential", "halvern",
         {"essential_until": "story.vane_fallen"}),
        ("ser_haldane", "knight", "captain", 18, ["loyal", "proud", "brave"], "notable", "halvern", {}),
        ("marek", "farmer", "laborer", 10, ["cruel", "diligent", "secretive"], "notable", "halvern", {}),
        ("villager_first_rock", "farmer", "farmer", 2, ["cowardly", "gossip", "superstitious"], "generic", "mournvale", {}),
        ("villager_butcher", "farmer", "cook", 4, ["cruel", "proud", "diligent"], "generic", "mournvale", {}),
        ("villager_bakers_wife", "farmer", "cook", 3, ["vengeful", "pious", "gossip"], "generic", "mournvale", {}),
        ("hermit_herbalist", "alchemist", "herbalist", 8, ["secretive", "curious", "kind"], "notable", "",
         {"story": True}),
        ("wounded_traveller", "merchant", "caravan_master", 4, ["honest", "cowardly", "generous"], "generic", "",
         {"story": True}),
        ("frontier_trader", "merchant", "shopkeeper", 7, ["greedy", "rational", "gossip"], "generic", "",
         {"story": True}),
        ("maera", "mage", "scribe", 20, ["curious", "rational", "secretive"], "essential", "", {"story": True}),
    ]
    out = []
    for nid, cls, job, level, tr, tier, town, extra in rows:
        row = {"id": nid, "actor_def": nid, "name_key": f"actor.{nid}", "class": cls, "job": job, "level": level,
               "traits": tr, "tier": tier, "town": town, "bio_key": f"npc.bio.named.{nid}", "successor": ""}
        row.update(extra)
        out.append(row)
    # Step 56: the guild staff of the three big halls (guild masters, the HQ clerks and instructors)
    for nid, town, cls, job, level, tr in GUILD_STAFF:
        out.append({"id": nid, "actor_def": "", "name_key": f"actor.{nid}", "class": cls, "job": job, "level": level,
                    "traits": tr, "tier": "notable", "town": town, "bio_key": f"npc.bio.named.{job}", "successor": job})
    write("npcs_named.json", {"schema": 1, "notes": "Named cast. Generated by tools/npc/build_npc_data.py.",
                              "rows": out})


HQ = "city_aurelian_heartlands_1"        # guild.json halls.hq_town (tools/guild/build_guild_data.py computes it)
# id, town, class, job, level, traits
GUILD_STAFF = [
    ("guildmaster_halvern", "halvern", "knight", "guildmaster", 25, ["brave", "loyal", "rational"]),
    ("guildmaster_solenne", "solenne", "mage", "guildmaster", 32, ["ambitious", "proud", "honest"]),
    ("guildmaster_goldmere", HQ, "ranger", "guildmaster", 40, ["rational", "secretive", "proud"]),
    ("guild_clerk_goldmere_1", HQ, "merchant", "guild_clerk", 8, ["diligent", "gossip", "honest"]),
    ("guild_clerk_goldmere_2", HQ, "bard", "guild_clerk", 6, ["kind", "curious", "lazy"]),
    ("guild_instructor_goldmere_1", HQ, "knight", "guild_instructor", 30, ["brave", "proud", "loyal"]),
    ("guild_instructor_goldmere_2", HQ, "mage", "guild_instructor", 28, ["rational", "curious", "skeptical"]),
    ("guild_instructor_goldmere_3", HQ, "rogue", "guild_instructor", 27, ["secretive", "greedy", "brave"]),
]
GUILD_STAFF_NAMES = {
    "guildmaster_halvern": "Guildmaster Roswen", "guildmaster_solenne": "Guildmaster Aurand",
    "guildmaster_goldmere": "Grandmaster Ilse Varrow", "guild_clerk_goldmere_1": "Clerk Penrick",
    "guild_clerk_goldmere_2": "Clerk Tamsin", "guild_instructor_goldmere_1": "Instructor Brannoc",
    "guild_instructor_goldmere_2": "Instructor Odile", "guild_instructor_goldmere_3": "Instructor Sable",
}


OPENINGS = [
    "{name} was born in {town} and has never lived anywhere else.",
    "{name} came to {town} after a bad harvest further down the road.",
    "{name} followed family to {town} and stayed when they moved on.",
    "{name} arrived in {town} with one bag and no explanation.",
    "{name} grew up poor on the edge of {town}.",
    "{name} learned the trade from a parent who did the same work in {town}.",
    "{name} served a hard apprenticeship before settling in {town}.",
    "{name} once meant to see the capital, and ended up in {town} instead.",
]
CLOSERS = [
    "Work as a {job} pays the bills, most weeks.",
    "People know the {job} by sight, if not well.",
    "There is talk of saving for something better than life as a {job}.",
    "Being a {job} is the one thing that never lets them down.",
    "They keep their head down and do a {job}'s work.",
]


def text() -> None:
    bios = {str(i * len(CLOSERS) + j): f"{o} {c}" for i, o in enumerate(OPENINGS) for j, c in enumerate(CLOSERS)}
    bios["named"] = {
        "brother_corwin": "A quiet priest who visits the cells more often than he is asked to.",
        "old_tobin": "A prisoner who has outlasted three jailers.",
        "inquisitor_vane": "The Empire's hunter of dark classes. He does not forget a face.",
        "ser_haldane": "Captain of the guard. He does what he is ordered to do.",
        "marek": "The headsman. He keeps his edge very sharp.",
        "villager_first_rock": "He threw first.",
        "villager_butcher": "He aimed for the head.",
        "villager_bakers_wife": "She saved her hardest bread for the march.",
        "hermit_herbalist": "A herbalist who prefers the marsh to company.",
        "wounded_traveller": "A traveller who took the wrong road.",
        "frontier_trader": "He sells to anyone whose coin is good.",
        "maera": "What is left of a mage who refused to leave.",
        "guildmaster": "Master of the local Adventurers' Guild.",
        "guild_clerk": "Keeps the guild's ledgers, cards and quest board in order.",
        "guild_instructor": "Trains the guild's members and watches their trials.",
    }
    write("text/en_npc.json", {
        "schema": 1,
        "actor": {"npc_person": "Townsperson", **GUILD_STAFF_NAMES},
        "npc": {
            "class": {c[0]: c[1] for c in CLASSES},
            "job": {j[0]: j[1] for j in JOBS},
            "trait": {t: t.capitalize() for t in TRAITS},
            "tier": {"generic": "Commoner", "notable": "Notable", "essential": "Essential"},
            "ability": {
                "npc_shield_bash": "Shield Bash", "npc_shield_bash_desc": "A blow with the shield.",
                "npc_aimed_shot": "Aimed Shot", "npc_aimed_shot_desc": "A careful arrow.",
                "npc_arcane_bolt": "Arcane Bolt", "npc_arcane_bolt_desc": "A bolt of raw magic.",
                "npc_mend": "Mend", "npc_mend_desc": "Closes wounds.",
                "npc_smite": "Smite", "npc_smite_desc": "Holy fire.",
                "npc_backstab": "Backstab", "npc_backstab_desc": "A knife where it hurts.",
            },
            "bio": bios,
        },
    })


# Step 44 B: who wears which wardrobe layer (tools/art/rig/wardrobe.py). Colours multiply the grey layers.
# per class, one row per town prosperity tier 1-5:
#   garment (men), garment (women), main colours, trim colours, headgear ("!" = always, else 3 in 10), main hand
RAGGED = ["#8a7a64", "#7d7466", "#7a6650"]
ROPE = ["#b09a70", "#8f8a7a"]
WARDROBE = {
    "knight": [
        ("rags", "rags", ["#8b8478", "#767a86", "#85705c"], ROPE, "cap", "sword_short"),
        ("leathers", "leathers", ["#8a6a48", "#6d6a72", "#7c5a44"], ["#b8a27a", "#8b93a8"], "cap", "sword_short"),
        ("mail", "mail", ["#9aa0ac", "#8b93a8"], ["#8c3b34", "#3f5a86", "#4f6b3a"], "helm!", "sword_short"),
        ("plate", "plate", ["#b4bac8", "#9aa4b8"], ["#8c3b34", "#3f5a86", "#6b4a86"], "helm!", "sword_long"),
        ("plate", "plate", ["#dfe3ee", "#c9ae62"], ["#c9a24a", "#a5332c", "#38569c"], "great_helm!", "sword_long")],
    "ranger": [
        ("rags", "rags", ["#6f7050", "#7d6a4c"], ROPE, "hood_up", "bow_short"),
        ("leathers", "leathers", ["#7c6b42", "#5f7040", "#8a6844"], ["#a89060", "#4f6b35"], "hood_up", "bow_short"),
        ("leathers", "leathers", ["#4f8235", "#6b7a3a", "#3f6a4a"], ["#8a6a48", "#c2a86a"], "hood_up!", "bow_short"),
        ("coat", "leathers", ["#3f6e34", "#4a5e30", "#2f5a4c"], ["#9a7448", "#d0bc82"], "hat", "bow_recurve"),
        ("coat", "coat", ["#2e5c38", "#3c4c2a"], ["#d6b85a", "#b8c2c8"], "hat!", "bow_recurve")],
    "mage": [
        ("robe", "robe", ["#7a7468", "#6c6a78"], ROPE, "", "staff_wood"),
        ("robe", "robe", ["#53708f", "#6a5a80", "#4f6f74"], ["#b8b0a0", "#8a6a48"], "mage_hat", "staff_wood"),
        ("robe", "robe", ["#3f6fb0", "#6a4aa0", "#2f7a80"], ["#d8d2c0", "#c9a24a"], "mage_hat!", "staff_wood"),
        ("robe", "robe", ["#2f4f9c", "#5c2f8c", "#8c2f4a"], ["#e0c466", "#dfe3ee"], "mage_hat!", "staff_crystal"),
        ("coat", "robe", ["#27306e", "#4a1f6e", "#701f2c"], ["#f0d674", "#f2f2fa"], "circlet!", "staff_crystal")],
    "cleric": [
        ("rags", "rags", ["#b0a894", "#9a8f7a"], ROPE, "kerchief", ""),
        ("robe", "robe", ["#a8a090", "#8a7458", "#9a948a"], ["#6a5238", "#d8d2c0"], "hood_up", ""),
        ("robe", "robe", ["#e6dfcb", "#d0c8b4"], ["#8c3b34", "#a8863c"], "kerchief", "mace_knob"),
        ("robe", "robe", ["#f0ead8", "#c8d0e0"], ["#c9a24a", "#a5332c"], "circlet!", "mace_flanged"),
        ("coat", "robe", ["#fbf7e8", "#e8dcb0"], ["#d8b04a", "#8c2f4a"], "mitre!", "mace_flanged")],
    "rogue": [
        ("rags", "rags", ["#5e584e", "#4e4a56", "#5c4a3c"], ["#7a7468", "#8a6a48"], "hood_up!", "dagger_straight"),
        ("leathers", "leathers", ["#5a4a3c", "#4a4650", "#43503f"], ["#8a7a5c", "#6a3a34"], "hood_up!", "dagger_straight"),
        ("leathers", "leathers", ["#46404e", "#3c4a52", "#52383a"], ["#9a948a", "#8c3b34"], "hood_up!", "dagger_curved"),
        ("coat", "leathers", ["#38323e", "#2f4048", "#4a2c30"], ["#b8b0a0", "#a8863c"], "hood_up", "dagger_curved"),
        ("coat", "coat", ["#2a2632", "#421f2a"], ["#c9a24a", "#c8d0e0"], "hat", "dagger_curved")],
    "merchant": [
        ("rags", "rags", RAGGED, ROPE, "cap", ""),
        ("tunic", "dress", ["#93683d", "#6d7a4a", "#7a5a6a"], ["#c8b48a", "#8a6a48"], "cap", ""),
        ("tunic", "dress", ["#b08a34", "#4f7a8a", "#9a4a3c"], ["#e0d4b0", "#5a4a3c"], "hat", ""),
        ("coat", "dress", ["#dcb744", "#3f7a5a", "#8a3f6a"], ["#6a3a2c", "#f0e4c0"], "hat", ""),
        ("coat", "coat", ["#e8c04a", "#2f5c9c", "#8c2f4a"], ["#f2eede", "#f0d674"], "hat!", "")],
    "blacksmith": [
        ("rags", "rags", ["#6a5c50", "#5c5656"], ROPE, "kerchief", "hammer"),
        ("tunic", "tunic", ["#7a5c48", "#5e5a62", "#6e6248"], ["#9a8a68", "#4a3c30"], "kerchief", "hammer"),
        ("tunic", "tunic", ["#a5553c", "#6a6e7a", "#7a6a3c"], ["#c8b48a", "#3c3430"], "cap", "hammer"),
        ("leathers", "leathers", ["#a0482e", "#565c70", "#6a4a2c"], ["#d0bc82", "#9aa0ac"], "cap", "hammer"),
        ("mail", "mail", ["#c0a070", "#a8aebc"], ["#a5332c", "#c9a24a"], "circlet", "hammer")],
    "alchemist": [
        ("rags", "rags", RAGGED, ["#8a7a9a", "#7a8a68"], "kerchief", ""),
        ("tunic", "dress", ["#6e6a80", "#5f7458", "#80645c"], ["#b8b0a0", "#7a6650"], "kerchief", ""),
        ("robe", "robe", ["#8a62ac", "#5a8a60", "#4f7a80"], ["#d0c8b4", "#8a6a48"], "hood_up", ""),
        ("robe", "robe", ["#7a45a8", "#2f7a52", "#2f6a7c"], ["#e0c466", "#d8d2c0"], "circlet", ""),
        ("coat", "robe", ["#5e2a8c", "#1f6040", "#1f5468"], ["#f0d674", "#f2eede"], "circlet!", "")],
    "farmer": [
        ("rags", "rags", RAGGED, ROPE, "kerchief", ""),
        ("tunic", "dress", ["#93683d", "#7a7a50", "#8a6a5a", "#6a7078"], ["#b8a070", "#6a5a44"], "kerchief", ""),
        ("tunic", "dress", ["#a87a44", "#6f8c44", "#a25c48", "#587890"], ["#d8c890", "#5a4a3c"], "hat", ""),
        ("tunic", "dress", ["#b8863c", "#4f8a4a", "#b05440", "#4a6aa0"], ["#f0e0a8", "#d8d2c0"], "hat", ""),
        ("coat", "dress", ["#c8922e", "#2f7a44", "#a83c34", "#385a9c"], ["#f4ecd0", "#e0c466"], "hat", "")],
    "bard": [
        ("rags", "rags", ["#a07058", "#68788a", "#8a8450"], ["#c65a43", "#538cb3"], "cap", ""),
        ("tunic", "dress", ["#c65a43", "#4f8a8a", "#9a8a34"], ["#e0d4b0", "#6a4aa0"], "cap", ""),
        ("tunic", "dress", ["#d04a38", "#3f7ab8", "#6aa044"], ["#f0c84a", "#8a45a8"], "hat!", ""),
        ("coat", "dress", ["#d8342c", "#8a3fb0", "#1f8a8a"], ["#f0d674", "#4aa04a"], "hat!", ""),
        ("coat", "coat", ["#e0282c", "#6a2fc0", "#e08a1f"], ["#fae27a", "#f2f2fa"], "hat!", "")],
}
CULTURE_TRIM = {  # one in `every` people (by trim dye roll) of a town whose tier is inside the band
    "imperial": ("tabard", ["#d8d2c0", "#a8645c", "#66789c"], 2, 5, 3),
    "peasant": ("patches", ["#b09a70", "#8a7a64", "#7a8a68"], 1, 3, 1),
    "frontier": ("fur", ["#a8896a", "#c8c0b0", "#6e5844"], 1, 5, 1),
    "outlaw": ("scarf", ["#b0403a", "#3a343c", "#6a7a34"], 1, 5, 1),
}
LEATHER, LINEN = "#9a7048", "#e6dfcb"
JOB_OVERLAY = {
    "apron": (["smith", "armorer"], LEATHER), "apron_linen": (["cook", "innkeeper", "miller", "barmaid"], LINEN),
    "toolbelt": (["builder", "miner", "woodcutter", "hunter", "fisher", "forester", "laborer"], "#7a5838"),
    "satchel": (["apothecary", "herbalist", "healer", "courier", "scribe", "caravan_master"], "#8a6440"),
    "surcoat": (["guard", "captain", "paladin", "inquisitor", "battle_mage"], ""),
}
JOB_HAND = {"woodcutter": "main_hand_axe", "forester": "main_hand_axe", "miner": "main_hand_pickaxe", "farmer": "main_hand_scythe"}       # Step 51b: a tool that replaces the class's
GUARD_COLOUR = {"imperial": "#d8d2c0", "peasant": "#7a8a58", "frontier": "#8a5a3c", "outlaw": "#6a2c2c"}
BEARDS = ["", "", "hair_beard_short", "hair_beard_full", "hair_beard_goatee", "hair_beard_moustache",
          "hair_beard_long", "hair_beard_braided", "", ""]


def wardrobe() -> None:
    cls = {}
    for cid, tiers in WARDROBE.items():
        rows = []
        for m, f, a, b, head, hand in tiers:
            rows.append({"garment": [m, f], "a": a, "b": b,
                         "head": ("headgear_" + head.rstrip("!")) if head else "", "head_always": head.endswith("!"),
                         "hand": ("main_hand_" + hand) if hand else ""})
        cls[cid] = rows
    jobs_out = {}
    for key, (ids, colour) in JOB_OVERLAY.items():
        for jid in ids:
            jobs_out[jid] = {"layer": "outfit_npc_" + key.split("_")[0], "colour": colour}
            if jid in JOB_HAND:
                jobs_out[jid]["hand"] = JOB_HAND[jid]
    for jid, hand in JOB_HAND.items():
        if jid not in jobs_out:                                   # a job with a tool but no overlay (farmer)
            jobs_out[jid] = {"layer": "", "colour": "", "hand": hand}
    write("wardrobe.json", {
        "schema": 1, "notes": "Generated by tools/npc/build_npc_data.py. Read by npc_look (scr_npc_presence).",
        "bodies": ["slim", "robust", "elder"], "classes": cls,
        "cultures": {c: {"layer": "outfit_npc_" + o, "colours": cols, "min_tier": lo, "max_tier": hi, "every": n}
                     for c, (o, cols, lo, hi, n) in CULTURE_TRIM.items()},
        "jobs": jobs_out, "guard_colours": GUARD_COLOUR, "beards": BEARDS,
    })


if __name__ == "__main__":
    classes()
    abilities()
    jobs()
    traits()
    names()
    named()
    text()
    wardrobe()
