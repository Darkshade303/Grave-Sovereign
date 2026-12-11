"""Step 53: writes datafiles/data/threats.json, raid_templates.json, events.json (part B), the balance `raids` and `director` blocks and
datafiles/data/text/en_raid.json. Deterministic (ids and numbers come from world_meta.json); safe to re-run: the balance
block is replaced, not duplicated. Schemas: docs/schemas/threats.md, raid_templates.md. Part B adds events.json and the
`director` block through the same script (see PART_B below)."""
import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent
DATA = ROOT / "datafiles" / "data"
WORLD = ROOT / "datafiles" / "world" / "world_meta.json"


def dump(path, obj):
    path.write_text(json.dumps(obj, indent=1, ensure_ascii=False) + "\n", encoding="utf-8", newline="\n")


def h01(*parts):
    """Stable 0..1 hash of strings / ints (FNV-1a, no Python hash())."""
    h = 2166136261
    for p in parts:
        for ch in str(p).encode("utf-8"):
            h = ((h ^ ch) * 16777619) & 0xFFFFFFFF
        h = ((h ^ 0x2C) * 16777619) & 0xFFFFFFFF
    return (h % 100000) / 100000.0


meta = json.loads(WORLD.read_text(encoding="utf-8-sig"))
REGIONS = {r["id"]: r["name"] for r in meta["regions"]}
POIS = meta["pois"]

# ---- raid templates -----------------------------------------------------------------------------------------------
# Species only from monsters.json (never invented). role = {id, w (weight), min_level, species, lvl_off}.
# `chief` / `leader` are the same species as the rank and file at a higher level (no boss species is used as a generic raider).
TEMPLATES = [
    {"id": "goblin_warband", "family": "goblin", "name_key": "raid.tpl.goblin_warband", "roles": [
        {"id": "grunt", "w": 60, "min_level": 1, "species": "goblin_grunt", "lvl_off": 0},
        {"id": "archer", "w": 20, "min_level": 1, "species": "goblin_archer", "lvl_off": 0},
        {"id": "shaman", "w": 10, "min_level": 1, "species": "goblin_shaman", "lvl_off": 0},
        {"id": "chief", "w": 10, "min_level": 1, "species": "goblin_grunt", "lvl_off": 3, "leader": True}]},
    {"id": "bandit_raid", "family": "bandit", "name_key": "raid.tpl.bandit_raid", "roles": [
        {"id": "thug", "w": 50, "min_level": 1, "species": "bandit_thug", "lvl_off": 0},
        {"id": "archer", "w": 30, "min_level": 1, "species": "bandit_archer", "lvl_off": 0},
        {"id": "cutthroat", "w": 15, "min_level": 1, "species": "bandit_cutthroat", "lvl_off": 0},
        {"id": "leader", "w": 5, "min_level": 1, "species": "bandit_cutthroat", "lvl_off": 2, "leader": True}]},
    {"id": "undead_horde", "family": "undead", "name_key": "raid.tpl.undead_horde", "roles": [
        {"id": "shambler", "w": 40, "min_level": 1, "species": "zombie", "lvl_off": 0},
        {"id": "skeleton", "w": 35, "min_level": 1, "species": "skeleton", "lvl_off": 0},
        {"id": "warrior", "w": 20, "min_level": 10, "species": "skeleton", "lvl_off": 3},
        {"id": "knight", "w": 5, "min_level": 25, "species": "barrow_warden", "lvl_off": 0, "leader": True}]},
    {"id": "beast_pack", "family": "beast", "name_key": "raid.tpl.beast_pack", "roles": [
        {"id": "wolf", "w": 60, "min_level": 1, "species": "wolf", "lvl_off": 0},
        {"id": "boar", "w": 20, "min_level": 1, "species": "wild_boar", "lvl_off": 0},
        {"id": "dire", "w": 20, "min_level": 7, "species": "dire_wolf", "lvl_off": 0, "leader": True}]},
    {"id": "rival_party", "family": "bandit", "name_key": "raid.tpl.rival_party", "roles": [
        {"id": "sellsword", "w": 40, "min_level": 1, "species": "bandit_thug", "lvl_off": 0},
        {"id": "bowman", "w": 30, "min_level": 1, "species": "bandit_archer", "lvl_off": 0},
        {"id": "duellist", "w": 30, "min_level": 1, "species": "bandit_cutthroat", "lvl_off": 1, "leader": True}]},
]
dump(DATA / "raid_templates.json", {
    "schema": 1,
    "notes": "Step 53 raid templates: species by role weight and level; every species id exists in monsters.json. Schema: docs/schemas/raid_templates.md.",
    "rows": TEMPLATES})

# ---- threat sources -----------------------------------------------------------------------------------------------
SOURCES = []


def add(sid, typ, poi, lvl_lo, lvl_hi, members, aggr, cool, radius, tpl, growth, seasons, key_args):
    SOURCES.append({
        "id": sid, "type": typ, "name_key": "raid.src." + sid, "poi": poi["id"], "x": poi["x"], "y": poi["y"],
        "region": poi["region"], "level_lo": lvl_lo, "level_hi": lvl_hi, "members": members, "aggression": round(aggr, 2),
        "raid_cooldown_days": cool, "radius": radius, "template": tpl, "growth": growth, "seasons": seasons})


for p in sorted(POIS, key=lambda q: q["id"]):
    sub = p["subkind"]
    lv = int(p.get("level", 1))
    if sub == "outlaw_camp":
        add("src_" + p["id"], "bandits", p, max(1, lv - 2), lv + 2, 6 + lv // 3, 0.45 + 0.4 * h01(p["id"], "agg"), 12, 330, "bandit_raid", 0.012, [], p)
    elif sub == "graveyard":
        add("src_" + p["id"], "undead_plague", p, max(1, lv - 1), lv + 1, 8 + lv // 4,
            0.35 + 0.3 * h01(p["id"], "agg"), 16, 280, "undead_horde", 0.01, ["autumn", "winter"], p)
    elif sub in ("den", "nest"):
        fam = set(p.get("families", []))
        tpl = None
        if "goblin" in fam:
            tpl = "goblin_warband"
        elif fam & {"wolf", "boar", "rat", "spider", "crow"}:
            tpl = "beast_pack"
        elif fam & {"zombie", "skeleton"}:
            tpl = "undead_horde"
        elif "bandit" in fam:
            tpl = "bandit_raid"
        if tpl:
            add("src_" + p["id"], "monster_pressure", p, max(1, lv - 1), lv + 1, 6 + lv // 3, 0.4 + 0.3 * h01(p["id"], "agg"), 14, 280, tpl, 0.0, [], p)

# rival parties: rare, one per four mid-level ruins (deterministic by id order)
ruins = [p for p in sorted(POIS, key=lambda q: q["id"]) if p["subkind"] in ("ruin", "fort_ruin") and 12 <= int(p.get("level", 1)) <= 70]
for i, p in enumerate(ruins[:: max(1, len(ruins) // 4)][:4]):
    lv = int(p.get("level", 1))
    add("src_rival_%d" % (i + 1), "rival_adventurers", p, max(1, lv - 3), lv + 3, 4 + lv // 12, 0.3 + 0.2 * h01(p["id"], "agg"), 40, 340, "rival_party", 0.0, [], p)

dump(DATA / "threats.json", {
    "schema": 1,
    "notes": "Step 53 threat sources, built from world_meta.json by tools/raid/build_raid_data.py. type: bandits | monster_pressure | undead_plague | rival_adventurers (crusade: TODO(step-75)). Schema: docs/schemas/threats.md.",
    "rows": SOURCES})

# ---- balance `raids` block ----------------------------------------------------------------------------------------
RAIDS = {
    "auto": False,                                   # Part A launched raids itself (daily roll); the director (Part B) calls raid_start now. true = the old roll
    "source_day_p": 0.012,                           # daily launch chance of a ready source = this x aggression x World Aggression
    "ratio": [0.6, 1.6], "ratio_power": 2.0,         # raid power = defence x r, r = lerp(0.6, 1.6, aggression ^ ratio_power) (tuned with tools/raid_check.py: 2.0 gives ~12 % repelled, 20 % narrow, 48 % contested, 20 % sacked)
    "scout_hours": [6, 12], "sight_tiles": 24, "march_tiles_per_hour": 80, "alarm_min": 60, "siege_min": 30,
    "outcome_table": [
        {"id": "repelled", "max_r": 0.5, "raiders_lost": [0.70, 0.90], "defenders_lost": [0.05, 0.15], "plots": [0, 0], "burnt": [0, 0],
         "civilians": [0, 0], "loot": [0, 0], "severity": [0.00, 0.15]},
        {"id": "narrow", "max_r": 0.9, "raiders_lost": [0.50, 0.70], "defenders_lost": [0.15, 0.30], "plots": [0, 2], "burnt": [0, 0],
         "civilians": [0, 0.02], "loot": [0, 0], "severity": [0.15, 0.40]},
        {"id": "contested", "max_r": 1.3, "raiders_lost": [0.30, 0.50], "defenders_lost": [0.30, 0.50], "plots": [2, 6], "burnt": [0, 2],
         "civilians": [0.01, 0.05], "loot": [0.05, 0.15], "severity": [0.40, 0.70]},
        {"id": "sacked", "max_r": 99, "raiders_lost": [0.20, 0.40], "defenders_lost": [0.50, 0.90], "plots": [5, 15], "burnt": [2, 6],
         "civilians": [0.05, 0.15], "loot": [0.15, 0.35], "severity": [0.70, 1.00]}],
    "defence": {"wall": {"none": 1.0, "palisade": 1.3, "stone": 1.6}, "gate": 1.1, "tower": 0.05, "tower_cap": 0.2,
                "adventurer": 0.5, "min": 10},
    "target": {"wealth": 0.4, "proximity": 0.3, "weakness": 0.3, "retaliation": 0.5, "retaliation_days": 20,
               "wealth_k": 6000, "road_factor": 1.25},
    "caps": {"active": 3, "per_region": 1, "town_days": 20, "town_max": 1, "town_max_hostile": 2, "first_day": 5, "near_tiles": 10, "launch_gap_days": 1},
    "source": {"share": 0.9, "min_defence_share": 0.35, "cap_mult": 1.5, "loot_power": 0.1, "min_members": 2,
               "pressure": {"rise": 1.5, "kill": 0.4, "min": 50, "after": 25}},
    "consequence": {"prosperity_base": 5, "prosperity_severity": 25, "mod_days": 30, "reinforce_days": 20, "ruin_share": 0.34,
                    "burnt_crumble_days": 1, "survivor_radius_tiles": 20, "wound_defenders": 0.2},
    "detailed_cap": 30, "morale": 0.5,
    "detail": {"near_tiles": 70, "far_tiles": 80, "dwell_s": 8, "breach_s": {"none": 2, "palisade": 8, "stone": 14}, "fight_s": 75, "loot_s": 20,
               "retreat_s": 25, "max_s": 240, "spawn_per_tick": 2, "ranged_wall": 1.3},
    "march": {"view_tiles": 56, "cap": 12, "gap_px": 22, "lead_px": 40, "side_px": 9},   # the visible march: raiders walk behind the banner while the hero is within view_tiles
    "evac": {"return_min": 10, "shelter_share": 0.25, "kicks_per_frame": 12},
    "hero": {"defend_kills": 3, "deed": 4, "deed_per_kill": 2, "deed_cap": 20, "prosperity": 8, "prosperity_days": 20, "outlaw_standing": 10, "loot_share": 0.1},
    "log_cap": 50}
bp = DATA / "balance.json"
text = bp.read_text(encoding="utf-8-sig")
DIRECTOR = {"enabled": True, "tension_rise": 6, "threshold": 60, "tension_cap": 100, "major_gap_days": 2, "region_gap_days": 6}
block = ',' + chr(10) + ' "raids": ' + json.dumps(RAIDS) + ',' + chr(10) + ' "director": ' + json.dumps(DIRECTOR)
if '\n "raids":' in text:
    text = re.sub(r',\n "raids": \{.*?\}(?=,\n "law": )', lambda m: block, text, count=1, flags=re.S)
else:
    assert ',\n "law": ' in text, "balance.json has no law block to anchor the raids block"
    text = text.replace(',\n "law": ', block + ',\n "law": ', 1)
json.loads(text)
bp.write_text(text, encoding="utf-8", newline=chr(10))

# ---- events (the director) ---------------------------------------------------------------------------------------
def elig(seasons=None, no_weather=None, min_tier=1, max_tier=5):
    return {"seasons": seasons or [], "no_weather": no_weather or [], "min_tier": min_tier, "max_tier": max_tier}


EVENTS = [
    # id, target kind, scope of the cooldown, weight, cooldown days, tension cost, major, effect, marker, days, alert, elig
    ("raid", "town", "target", 7.0, 20, 40, True, "raid", "raid", 0, True, elig()),
    ("bandit_ambush", "road", "target", 2.0, 10, 15, False, "ambush", "raid", 3, True, elig()),
    ("plague", "town", "target", 0.8, 30, 35, True, "plague", "plague", 6, True, elig(min_tier=2)),
    ("blood_moon", "world", "event", 1.0, 28, 25, True, "blood_moon", "bloodmoon", 1, True, elig()),
    ("migration", "region", "target", 1.5, 15, 10, False, "migration", "raid", 5, True, elig()),
    ("festival", "town", "target", 2.5, 28, 5, False, "festival", "festival", 1, True, elig(no_weather=["storm", "snow"], min_tier=2)),
    ("market_fair", "town", "target", 2.5, 28, 5, False, "market_fair", "festival", 1, True, elig(no_weather=["storm", "snow"], min_tier=2)),
    ("caravan_arrival", "town", "target", 3.0, 7, 5, False, "caravan", "caravan", 1, False, elig()),
]
dump(DATA / "events.json", {
    "schema": 1,
    "notes": "Step 53 B: the event director. effect = handler id (raid_director_register); scope = what a cooldown counts (target: per town / road / region, event: the whole event); "
             "major events keep raids.director gaps; marker = map icon. Schema: docs/schemas/events.md.",
    "rows": [{"id": i, "name_key": "raid.event.name." + i, "target": t, "scope": sc, "weight": w, "cooldown_days": cd, "cost": cost, "major": maj, "effect": ef,
              "marker": mk, "days": days, "alert": al, "elig": el} for i, t, sc, w, cd, cost, maj, ef, mk, days, al, el in EVENTS]})

# ---- text ---------------------------------------------------------------------------------------------------------
src = {}
for s in SOURCES:
    rn = REGIONS.get(s["region"], s["region"])
    if s["type"] == "bandits":
        src[s["id"]] = "the %s outlaw camp" % rn
    elif s["type"] == "undead_plague":
        src[s["id"]] = "the %s graveyard" % rn
    elif s["type"] == "rival_adventurers":
        src[s["id"]] = "a rival party out of %s" % rn
    else:
        fam = [p for p in POIS if p["id"] == s["poi"]][0].get("families", ["beast"])
        src[s["id"]] = "the %s %s den of %s" % (fam[0], "pack" if fam[0] not in ("goblin",) else "warband", rn)
tx = {"raid": {
    "src": src,
    "tpl": {"goblin_warband": "goblin warband", "bandit_raid": "bandit raid", "undead_horde": "undead horde", "beast_pack": "beast pack", "rival_party": "rival party"},
    "type": {"bandits": "Outlaw camp", "monster_pressure": "Monster pressure", "undead_plague": "Undead plague", "rival_adventurers": "Rival party", "crusade": "Crusade"},
    "outcome": {"repelled": "repelled", "narrow": "narrowly repelled", "contested": "contested", "sacked": "sacked", "called_off": "called off"},
    "event": {"name": {i[0]: i[0].replace("_", " ") for i in EVENTS},
              "ambush": "Bandits are watching the road between {0} and {1}.", "plague": "Sickness spreads in {0}.", "blood_moon": "A blood moon rises tonight.",
              "migration": "Beasts are on the move in {0}.", "festival": "{0} is holding a festival today.", "market_fair": "A market fair opens in {0}.",
              "caravan": "A caravan from {0} is heading for {1}."},
    "marker": {"raid": "Raiders near {0} ({1})"},
    "hero": {"defended": "You helped {0} stand against the raiders.", "share": "The raiders give you {0} crowns."},
    "toast": {"sighted": "Raiders sighted near {0} - ETA {1}", "alarm": "The alarm bell rings in {0}!",
              "repelled": "{0} drove off the raiders.", "narrow": "{0} held, barely.", "contested": "{0} was hit hard by raiders.", "sacked": "{0} was sacked by raiders!", "called_off": "The raid on {0} was called off."}},
    "chron": {"raid": {
        "repelled": "Raiders from {1} attacked {0} and were driven off.",
        "narrow": "{0} held against raiders from {1} at a heavy price.",
        "contested": "Raiders from {1} struck {0}: {2} dead and {3} buildings damaged.",
        "sacked": "{0} was sacked by raiders from {1}: {2} dead, {3} buildings hit, {4} crowns of goods carried off.",
        "caravan_loot": "{0}'s stolen cargo ended up with {1}.",
        "plague": "A sickness struck {0}: {1} died.", "blood_moon": "A blood moon rose over the land.", "migration": "Beasts moved through {0}.",
        "festival": "{0} held a festival.", "market_fair": "A market fair filled the streets of {0}."}}}
dump(DATA / "text" / "en_raid.json", tx)
print("raid data written: %d sources (%s), %d templates" % (
    len(SOURCES), ", ".join("%s %d" % (t, sum(1 for s in SOURCES if s["type"] == t)) for t in sorted({s["type"] for s in SOURCES})), len(TEMPLATES)))
