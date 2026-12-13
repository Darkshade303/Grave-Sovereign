"""Step 55 data: adds the killing / grudge / fallen rows to datafiles/data. Safe to run again (rows are only added once)."""
import json
import re
from pathlib import Path

DATA = Path(__file__).resolve().parents[2] / "datafiles" / "data"
CLASSES = ["knight", "ranger", "mage", "cleric", "rogue", "merchant", "blacksmith", "alchemist", "farmer", "bard"]
HEAVY = {"knight", "mage", "cleric"}


def read(name: str) -> str:
    return (DATA / name).read_text(encoding="utf-8-sig")


def write(name: str, text: str) -> None:
    json.loads(text)  # never leave a broken file
    (DATA / name).write_text(text, encoding="utf-8", newline="\n")


def dump_rows(name: str, doc: dict) -> None:
    head = {k: v for k, v in doc.items() if k != "rows"}
    rows = ",\n".join("  " + json.dumps(r, ensure_ascii=False) for r in doc["rows"])
    body = json.dumps(head, indent=1, ensure_ascii=False)[:-2]
    write(name, body + ',\n "rows": [\n' + rows + "\n ]\n}\n")


def append_rows(name: str, rows: list, key: str = "rows") -> None:
    """Appends rows to the end of the top-level array without reformatting the file."""
    text = read(name).rstrip()
    have = {r["id"] for r in json.loads(text)[key]}
    new = [r for r in rows if r["id"] not in have]
    if not new:
        return
    cut = text.rfind("]")
    head = text[:cut].rstrip()
    body = ",\n".join("    " + json.dumps(r, ensure_ascii=False) for r in new)
    write(name, head + ",\n" + body + "\n  " + text[cut:] + "\n")


def main() -> None:
    # balance: new top-level blocks, inserted before the closing brace
    text = read("balance.json").rstrip()
    doc = json.loads(text)
    blocks = {
        "grudge": {"avenger_cap": 3, "avenger_chance": 0.25, "avenger_chance_max": 0.9, "vengeful_mult": 2, "forgiving_mult": 0.3,
                   "avenger_days": 3, "avenger_tiles_h": 150, "blood_money_per_level": 50, "avenger_level_over": 5, "avenger_party": 3,
                   "avenger_contact_tiles": 6, "avenger_expire_days": 20, "shop_close_days": 3, "shop_close_days_notable": 7,
                   "shop_jobs": ["shopkeeper", "innkeeper", "smith", "apothecary"], "massacre_count": 5, "massacre_hours": 24,
                   "attacked_first_minutes": 300, "ledger_cap": 500, "confidence_decay": 0.05, "rumour_confidence": 0.6,
                   "minion_reward_mult": 0.5, "sight_tiles": 12},
        "fear": {"murder": 10, "massacre": 25, "decay_per_day": 2, "wary": 40, "terror": 70, "price_mult": 1.05,
                 "alert_sight_mult": 1.25, "murder_prosperity": 4, "murder_prosperity_days": 7},
        "fallen": {"taint": 10, "fear": 5, "fresh_fear_days": 3, "desecration_significance": 0.9, "pallor": 0.55},
    }
    add = [f" {json.dumps(k)}: {json.dumps(v)}" for k, v in blocks.items() if k not in doc]
    if add:
        write("balance.json", text[:-1].rstrip() + ",\n" + ",\n".join(add) + "\n}\n")

    dump_rows("fallen.json", {"schema": 1, "notes": "Step 55: how a townsperson rises, one row per class. Schema: docs/schemas/fallen.md.", "rows": [
        {"id": c, "raise": {"allowed": True, "undead_def": "fallen_" + c, "tier_base": 1 if c in HEAVY else 0, "soul_cost": 0}} for c in CLASSES]})

    ranged = {"ranger": "arrow"}
    attack = {"knight": "cleave", "rogue": "stab", "blacksmith": "club_smash", "farmer": "club_smash"}
    hp = {"knight": 150, "ranger": 100, "mage": 85, "cleric": 110, "rogue": 100, "merchant": 80, "blacksmith": 130,
          "alchemist": 80, "farmer": 100, "bard": 85}
    dmg = {"knight": 18, "ranger": 15, "mage": 12, "cleric": 12, "rogue": 20, "merchant": 8, "blacksmith": 15,
           "alchemist": 9, "farmer": 11, "bard": 10}
    actors = []
    for c in CLASSES:
        actors.append({
            "id": "fallen_" + c, "name_key": "actor.fallen_" + c, "kind": "minion",
            "art": {"type": "layered", "rig": "humanoid", "layers": ["body", "body_smallclothes", "outfit_robe", "outfit_robe_trim", "hair_cropped"],
                    "tints": {"skin": "#80a08c", "hair": "#3a3a40", "dye_a": "#4a5260", "dye_b": "#38404a"}},
            "art_group": "hero", "level": 1, "base_stats": {"hp": hp[c], "mana": 60, "move_speed": 46}, "damage": dmg[c],
            "growth_hp": 0.18, "growth_dmg": 0.12, "faction": "monsters", "radius": 5, "hit_radius": 8, "shadow": 12, "pushable": True,
            "anim_map": {"idle": "idle", "walk": "walk", "hurt": "hurt", "death": "death", "attack": "attack_melee"},
            "brain": "monster",
            "ai": {"profile": "ranged" if c in ranged else "melee", "sight": 160, "hearing": 140, "home_range": 64, "leash": 400,
                   "aggro": "on_sight", "flee_hp_pct": 0},
            "attacks": [ranged.get(c) or attack.get(c, "npc_strike")]})
    append_rows("actor_defs.json", actors)

    append_rows("memory_events.json", [{
        "id": "desecration", "name_key": "mem.type.desecration", "rumour_key": "mem.rumour.desecration", "significance": 0.9,
        "half_life_days": 90, "public": True, "chron_key": "chron.mem.desecration", "chron_significance": 0.7, "tags": [],
        "react": {"default": "report", "trait": {"cowardly": "flee", "brave": "fight", "protective": "fight"}, "job": {"guard": "report"}},
        "valence": -1.0}])

    # titles
    titles = [{"id": f"title_grudge_{n}", "name_key": f"stats.title.title_grudge_{n}", "source": "grudge"}
              for n in ("corwin", "vane", "first_rock", "butcher", "bakers_wife", "haldane", "marek")]
    titles += [{"id": f"title_infamy_{v}", "name_key": f"stats.title.title_infamy_{v}", "source": "infamy", "at": v} for v in (100, 300, 600, 1000)]
    titles += [{"id": f"title_kills_{v}", "name_key": f"stats.title.title_kills_{v}", "source": "kills", "at": v} for v in (5, 25, 100)]
    append_rows("titles.json", titles)

    # grudge rows: who they are and what settling them gives
    rewards = {
        "brother_corwin": ("corwin", "steel_amulet", 600), "inquisitor_vane": ("vane", "darksteel_ring", 4000),
        "grudge_first_rock": ("first_rock", "rag_ring", 120), "grudge_butcher": ("butcher", "iron_ring", 200),
        "grudge_bakers_wife": ("bakers_wife", "leather_amulet", 160), "grudge_haldane": ("haldane", "steel_ring", 900),
        "grudge_marek": ("marek", "iron_amulet", 500)}
    npcs = {"brother_corwin": "brother_corwin", "inquisitor_vane": "inquisitor_vane", "grudge_first_rock": "villager_first_rock",
            "grudge_butcher": "villager_butcher", "grudge_bakers_wife": "villager_bakers_wife", "grudge_haldane": "ser_haldane",
            "grudge_marek": "marek"}
    doc = json.loads(read("grudges.json"))
    for r in doc["rows"]:
        title, item, xp = rewards[r["id"]]
        r["npc"] = npcs[r["id"]]
        r["reward"] = {"title_id": "title_grudge_" + title, "item_id": item, "xp": xp, "flag": ""}
    dump_rows("grudges.json", doc)

    # bandits become raisable once the rite is known
    text = read("monsters.json")
    text = re.sub(r'"raise": \{"allowed": false, "requires": "perk_dominion"', '"raise": {"allowed": true, "requires": "perk_dominion"', text)
    write("monsters.json", text)

    # the rite itself: a second, stronger way into the same Raise Dead channel
    lines = read("spells.json").split("\n")
    for i, line in enumerate(lines):
        if '"id": "raise_fallen"' in line:
            line = line.replace('"status": "planned"', '"status": "live"').replace('[{"kind": "placeholder"}]', '[{"kind": "raise_dead"}]')
            lines[i] = line
    write("spells.json", "\n".join(lines))

    quest = {"schema": 1, "line": "grudge", "quests": [{
        "id": "grudge_revenge", "type": "dynamic", "template": True, "params": ["def", "who"],
        "name": "grudge.quest.name", "summary": "grudge.quest.summary", "stages": [
            {"id": "locate", "title": "grudge.quest.locate_title", "objectives": [
                {"id": "locate", "kind": "event", "event": "quest_signal", "match": {"quest": "$qid", "name": "located"}, "text": "grudge.quest.locate"}]},
            {"id": "confront", "title": "grudge.quest.confront_title", "objectives": [
                {"id": "confront", "kind": "event", "event": "quest_signal", "match": {"quest": "$qid", "name": "confronted"}, "text": "grudge.quest.confront"}]},
            {"id": "kill", "title": "grudge.quest.kill_title", "objectives": [
                {"id": "kill", "kind": "kill", "def": "$def", "count": 1, "text": "grudge.quest.kill"}]}],
        "rewards": {}}]}
    write("quests/grudges.json", json.dumps(quest, indent=1) + "\n")

    class_names = {c: c.capitalize() for c in CLASSES}
    en = {
        "actor": {"fallen_" + c: "Fallen " + class_names[c] for c in CLASSES},
        "stats": {"title": {
            "title_grudge_corwin": "Unshriven", "title_grudge_vane": "Heretic's Answer", "title_grudge_first_rock": "Stone Returned",
            "title_grudge_butcher": "Butcher's Reckoning", "title_grudge_bakers_wife": "Bitter Bread", "title_grudge_haldane": "Oathbreaker's End",
            "title_grudge_marek": "The Debt Paid", "title_infamy_100": "The Whispered Name", "title_infamy_300": "Scourge of the Marches",
            "title_infamy_600": "Terror of the Empire", "title_infamy_1000": "The Pale Sovereign", "title_kills_5": "Bloodied",
            "title_kills_25": "Reaper of Towns", "title_kills_100": "Gravemaker"}},
        "mem": {"type": {"desecration": "Desecration of the dead"}, "rumour": {"desecration": "They say you raised one of their own dead."}},
        "chron": {"mem": {"desecration": "A family's dead was raised from the grave."}, "npc": {"murder": "{0} was murdered in {1}."},
                  "town": {"massacre": "There was a massacre in {0}."}, "grudge": {"other": "{0} died by another hand."}},
        "legion": {"ui": {"origin": {"fallen": "{0}, once a level {2} {1}. {3}"}}},
        "grudge": {
            "msg": {"spared": "{0} is spared by fate.", "massacre": "A massacre in {0}. Nobody will forget this.",
                    "settled": "Grudge settled: {0} (+{1} XP)", "other": "{0} died by another hand (+{1} XP)",
                    "title": "New title: {0}", "avenger_near": "Someone has come to avenge {0}."},
            "avenger": {"title": "Blood for blood", "text": "{0} has tracked you down for the death of {1}. Silver could settle it, once: {2} crowns.",
                        "pay": "Pay {0} crowns", "refuse": "Refuse", "paid": "They take the money and turn their back on you for good.",
                        "poor": "You do not have {0} crowns."},
            "quest": {"name": "Settle the grudge: {who}", "summary": "Somebody on your list is within reach.", "locate_title": "Find them",
                      "locate": "Go to the town where they were last heard of", "confront_title": "Face them", "confront": "Get close to {who}",
                      "kill_title": "Make them pay", "kill": "Kill {who}", "dead_giver": "{0} is dead."},
            "ui": {"tab": "Grudges", "all": "All", "alive": "Alive", "dead": "Dead", "exiled": "Exiled", "empty": "No grudges here.",
                   "reason": "Why: {0}", "status": "Status: {0}", "heard": "Last heard in {0}, {1} days ago", "heard_today": "Last heard in {0} today",
                   "region": "Somewhere in {0}, {1} days ago", "cold": "The trail is cold.", "sure": "Certainty: {0}%", "reward": "Reward",
                   "reward_xp": "{0} experience", "reward_title": "Title: {0}", "reward_item": "Item: {0}", "by_hero": "Died by your hand",
                   "by_minion": "Killed by your dead", "by_other": "Died by another hand", "damage": "They cost you {0} health.",
                   "footer": "Murders {0}   Massacres {1}   Raised fallen {2}   Avengers defeated {3}", "titles": "Titles: {0}",
                   "no_titles": "No titles earned yet."}},
    }
    write("text/en_grudge.json", json.dumps(en, indent=1, ensure_ascii=False) + "\n")

    v = DATA.parents[1] / "tools" / "validate_data.py"
    s = v.read_text(encoding="utf-8")
    old = 'TITLE_SOURCES = ("level", "infamy", "fishing", "story", "achievement")'
    if old in s:
        v.write_text(s.replace(old, 'TITLE_SOURCES = ("level", "infamy", "fishing", "story", "achievement", "grudge", "kills")'),
                     encoding="utf-8", newline="\n")
    print("Step 55 data written")


if __name__ == "__main__":
    main()
