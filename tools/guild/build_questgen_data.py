"""Step 57 data: dynamic guild quests (the generator side and the quest side).

Writes datafiles/data/quest_templates.json (generator: 10 template types, settings), datafiles/data/quests/dynamic.json
(one Step 39 `template: true` quest per type, instantiated by the board as `<quest>#<n>`) and
datafiles/data/text/en_questgen.json, and adds (once) the `quest_reward` loot table to loot_tables.json.
Safe to run again: the three Step 57 files are rewritten whole, the loot table row is added only once.
Docs: docs/schemas/quest_templates.md, docs/systems/dynamic_quests.md.
"""
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
DATA = ROOT / "datafiles" / "data"
RANKS = ["F", "E", "D", "C", "B", "A", "S"]
GOODS = ["food", "grain", "meat", "fish", "timber", "ore", "coal", "ingots", "tools", "weapons", "armour", "herbs",
         "potions", "leather", "cloth", "luxuries", "relics", "bones"]
RAW_GOODS = ["grain", "meat", "fish", "timber", "ore", "coal", "herbs", "leather", "bones"]


def read(name: str) -> str:
    return (DATA / name).read_text(encoding="utf-8-sig")


def write(name: str, text: str) -> None:
    json.loads(text)  # never leave a broken file
    (DATA / name).write_text(text, encoding="utf-8", newline="\n")


# ------------------------------------------------------------------------------------------- settings (tunable)

SETTINGS = {
    "generated_cap": {"outpost": 4, "branch": 8, "hq": 14},     # generated postings per hall; authored quests fill the rest
    "authored_fill_chance": 0.3,                               # each free slot left takes an authored quest with this chance a day
    "fee_frac": 0.1,                                           # posting fee on top of the reward, a sink into the guild fund
    "underfund_min": 0.5,                                      # an underfunded posting may cut its reward down to this share
    "repost_step": 0.1, "repost_cap": 0.5,                     # expired but still needed: +10 % per repost, at most +50 %
    "repeat": {"window_days": 14, "mults": [1.0, 0.7, 0.5, 0.35, 0.25], "recover_days": 7},
    "rank_levels": {"F": 8, "E": 14, "D": 24, "C": 36, "B": 52, "A": 72},     # quest rank from the target level (else S)
    "base_crowns": {"F": 40, "E": 90, "D": 200, "C": 450, "B": 1000, "A": 2200, "S": 5000},
    "risk_crowns_step": 0.1, "risk_crowns_cap": 10,            # crowns x (1 + 0.1 x clamp(risk, 0, 10))
    "points_risk": {"per": 0.05, "min": 0.8, "max": 1.5},      # Step 56 points risk factor = clamp(1 + 0.05 x risk, 0.8, 1.5)
    "hazards": {"night": 1, "storm": 1, "far_tiles": 150, "far": 1, "boss": 4},
    "urgency": [1.0, 1.5],
    "reach_tiles": 400,                                        # a hall posts targets this close
    "deliver_reach_tiles": 150,                                # deliver: a town this close has a surplus of the good
    "marker": {"hunt_ring_tiles": 4, "min_ring_tiles": 3},     # map markers of kill postings: a ring on the hunted monster, the spawn-zone circle
    "surplus_frac": 1.25,                                      # surplus = stock above target x this
    "defend_topup_max": 0.2,                                   # the guild fund tops up urgent defend postings by <= 20 %
    "xp_by_rank": {"F": 60, "E": 140, "D": 320, "C": 700, "B": 1500, "A": 3200, "S": 7000},
    "item_reward_table": "quest_reward",
    "item_reward_chance": {"F": 0.15, "E": 0.2, "D": 0.25, "C": 0.3, "B": 0.4, "A": 0.5, "S": 0.6},
    "levels_per_rank_mid": {"F": 4, "E": 11, "D": 19, "C": 30, "B": 44, "A": 62, "S": 82},
    "hero_head_start_h": 2,                                    # Part B: NPCs wait this long on non-urgent postings
    "seasonal": [
        {"id": "spring_convoy", "season": 0, "days": [1, 10], "count": 8, "level_add": 0},
        {"id": "harvest_defence", "season": 2, "days": [12, 28], "count": 10, "level_add": 1},
        {"id": "winter_relief", "season": 3, "days": [1, 20], "count": 8, "level_add": 1},
        {"id": "blood_moon_hunt", "season": -1, "days": [1, 28], "count": 12, "level_add": 3, "blood_moon": True},
    ],
}

# ------------------------------------------------------------------------------------------------- templates
# trigger: the signal adapter and its threshold; target: what the resolver picks; base_days: deadline days before urgency
# (deadline "raid_eta" = raid ETA + 1 day, "season_end" = last day of the season); funding: "town" (escrow from the
# posting town) or "request" (a wrapped Step 50 request keeps its own payer and reward); failure_effects: applied once at
# the final expiry, each with a Chronicle line; npc_actions: Step 47 actions NPC parties run (Part B); gone_taken: what a
# taken posting does when its target goes (cancel = no penalty, fail = the taker failed, keep = runs to its deadline).

FX_PROS = lambda amt, days=10: {"kind": "prosperity", "amount": amt, "days": days}
FX_SAFE = lambda n: {"kind": "safety", "n": n}

TEMPLATES = [
    {"id": "clear_nest", "gone_taken": "keep", "quest": "dyn_clear_nest", "kind": "clear_nest",
     "trigger": {"signal": "pressure", "threshold": 50, "full": 100}, "target": "nest", "base_days": 10,
     "count": {"per_value": 0.1, "min": 4, "max": 12}, "boss": False,
     "failure_effects": [FX_PROS(-20), FX_SAFE(2), {"kind": "pressure"}], "npc_actions": ["travel_to", "fight_monsters"],
     "cooldown_days": 3, "max_open": 1, "repeat_key": "zone", "immediate": False, "funding": "town"},
    {"id": "hunt_rare", "gone_taken": "cancel", "quest": "dyn_hunt_rare", "kind": "hunt",
     "trigger": {"signal": "elite", "threshold": 1, "full": 1}, "target": "elite", "base_days": 12,
     "count": {"per_value": 0, "min": 1, "max": 1}, "boss": False,
     "failure_effects": [FX_PROS(-8, 7)], "npc_actions": ["travel_to", "fight_monsters"],
     "cooldown_days": 2, "max_open": 2, "repeat_key": "zone", "immediate": False, "funding": "town"},
    {"id": "escort_caravan", "gone_taken": "fail", "quest": "dyn_escort_caravan", "kind": "escort",
     "trigger": {"signal": "caravan", "threshold": 0.25, "full": 0.6}, "target": "caravan", "base_days": 4,
     "count": {"per_value": 0, "min": 1, "max": 1}, "boss": False,
     "failure_effects": [{"kind": "ambush_risk", "mult": 1.5, "days": 7}, FX_PROS(-10, 7)], "npc_actions": ["escort"],
     "cooldown_days": 0, "max_open": 2, "repeat_key": "town", "immediate": True, "funding": "town"},
    {"id": "deliver_goods", "gone_taken": "cancel", "quest": "dyn_deliver_goods", "kind": "deliver",
     "trigger": {"signal": "request", "threshold": 1, "full": 1}, "target": "request_surplus", "base_days": 5,
     "count": {"per_value": 0, "min": 1, "max": 1}, "boss": False,
     "failure_effects": [FX_PROS(-10, 7), {"kind": "stock_shock", "frac": 0.7}], "npc_actions": ["deliver"],
     "cooldown_days": 1, "max_open": 3, "repeat_key": "town", "immediate": False, "funding": "request"},
    {"id": "gather_materials", "gone_taken": "cancel", "quest": "dyn_gather_materials", "kind": "gather",
     "trigger": {"signal": "request", "threshold": 1, "full": 1}, "target": "request_raw", "base_days": 12,
     "count": {"per_value": 0, "min": 1, "max": 1}, "boss": False, "raw_goods": RAW_GOODS,
     "failure_effects": [FX_PROS(-8, 7), {"kind": "stock_shock", "frac": 0.8}], "npc_actions": ["gather"],
     "cooldown_days": 1, "max_open": 3, "repeat_key": "town", "immediate": False, "funding": "request"},
    {"id": "investigate_disappearance", "gone_taken": "keep", "quest": "dyn_investigate", "kind": "investigate",
     "trigger": {"signal": "missing", "threshold": 2, "full": 6}, "target": "missing_npc", "base_days": 8,
     "count": {"per_value": 0, "min": 1, "max": 1}, "boss": False,
     "failure_effects": [{"kind": "npc_missing"}, FX_PROS(-6, 7)], "npc_actions": ["scout"],
     "cooldown_days": 1, "max_open": 2, "repeat_key": "town", "immediate": False, "funding": "town"},
    {"id": "defend", "gone_taken": "keep", "quest": "dyn_defend", "kind": "defend",
     "trigger": {"signal": "raid_warning", "threshold": 6, "full": 12, "ratio": 0.9}, "target": "raid", "base_days": 1,
     "deadline": "raid_eta", "count": {"per_value": 0, "min": 1, "max": 1}, "boss": False,
     "failure_effects": [{"kind": "raid_unaided"}, FX_PROS(-15), FX_SAFE(3)], "npc_actions": ["patrol", "fight_monsters"],
     "cooldown_days": 0, "max_open": 1, "repeat_key": "town", "immediate": True, "funding": "town", "urgent": True},
    {"id": "rescue_npc", "gone_taken": "keep", "quest": "dyn_rescue_npc", "kind": "rescue",
     "trigger": {"signal": "captive", "threshold": 1, "full": 1}, "target": "captive", "base_days": 3,
     "count": {"per_value": 0, "min": 6, "max": 6}, "boss": False,
     "failure_effects": [{"kind": "captive_lost"}, FX_PROS(-10, 7)], "npc_actions": ["fight_monsters", "escort"],
     "cooldown_days": 0, "max_open": 1, "repeat_key": "town", "immediate": False, "funding": "town", "urgent": True},
    {"id": "bounty", "gone_taken": "cancel", "quest": "dyn_bounty", "kind": "bounty",
     "trigger": {"signal": "criminal", "threshold": 200, "full": 1000}, "target": "criminal", "base_days": 14,
     "count": {"per_value": 0, "min": 1, "max": 1}, "boss": False,
     "failure_effects": [FX_SAFE(2), FX_PROS(-5, 7)], "npc_actions": ["fight_monsters"],
     "cooldown_days": 3, "max_open": 1, "repeat_key": "town", "immediate": False, "funding": "town"},
    {"id": "seasonal_event", "gone_taken": "keep", "quest": "dyn_seasonal", "kind": "hunt",
     "trigger": {"signal": "calendar", "threshold": 1, "full": 1}, "target": "seasonal", "base_days": 28,
     "deadline": "season_end", "count": {"per_value": 0, "min": 8, "max": 12}, "boss": False,
     "failure_effects": [FX_PROS(-8, 7)], "npc_actions": ["travel_to", "fight_monsters"],
     "cooldown_days": 7, "max_open": 1, "repeat_key": "town", "immediate": False, "funding": "town"},
]

# --------------------------------------------------------------------------------------------- quest side

COMMON_PARAMS = ["hall", "place", "zone", "pid", "town_name"]


def dyn_quest(qid: str, kind: str, params: list, objs: list) -> dict:
    return {
        "id": qid, "type": "dynamic", "template": True, "params": COMMON_PARAMS + params,
        "name": f"quest.{qid}.name", "summary": f"quest.{qid}.summary", "level_hint": 1, "tags": ["guild", "dynamic", kind],
        "giver": "", "turn_in": "guild_desk",
        "stages": [{"id": "s1", "title": f"quest.{qid}.s1.title", "on_enter": [], "objectives": objs}],
        "rewards": {"effects": []},
        # The posting overrides rank, risk, crowns, level and deadline (docs/systems/dynamic_quests.md).
        "guild": {"rank": "F", "kind": kind, "level": 1, "level_max": 100, "risk": 1.0, "deadline_days": 1, "crowns": 0,
                  "items": [], "take": [], "turn_in_hall": "origin", "target": {"levels": [1, 100]}, "trial": False,
                  "observed": False, "dynamic": True},
    }


def O(oid: str, qid: str, **kw) -> dict:
    return {"id": oid, "text": f"quest.{qid}.{oid}", **kw}


QUESTS = [
    dyn_quest("dyn_clear_nest", "clear_nest", ["count", "source"],
              [O("kill", "dyn_clear_nest", kind="kill", zone="$zone", count="$count")]),
    dyn_quest("dyn_hunt_rare", "hunt", ["def", "target_name"],
              [O("kill", "dyn_hunt_rare", kind="kill", **{"def": "$def"}, zone="$zone", count=1)]),
    dyn_quest("dyn_escort_caravan", "escort", ["caravan", "dest_name"],
              [O("arrive", "dyn_escort_caravan", kind="event", event="econ_caravan_arrived",
                 match={"caravan_id": "$caravan", "escorted": True})]),
    dyn_quest("dyn_deliver_goods", "deliver", ["town", "good", "good_name", "qty"],
              [O("fill", "dyn_deliver_goods", kind="event", event="econ_request_fulfilled",
                 match={"town_id": "$town", "good": "$good", "by": "hero", "done": True})]),
    dyn_quest("dyn_gather_materials", "gather", ["town", "good", "good_name", "qty"],
              [O("fill", "dyn_gather_materials", kind="event", event="econ_request_fulfilled",
                 match={"town_id": "$town", "good": "$good", "by": "hero", "done": True})]),
    dyn_quest("dyn_investigate", "investigate", ["npc", "npc_name"],
              [O("reach", "dyn_investigate", kind="reach", zone="$zone", radius=8)]),
    dyn_quest("dyn_defend", "defend", ["raid"],
              [O("hold", "dyn_defend", kind="event", event="guild_target_done", match={"pid": "$pid"})]),
    dyn_quest("dyn_rescue_npc", "rescue", ["npc", "npc_name", "count"],
              [O("kill", "dyn_rescue_npc", kind="kill", zone="$zone", count="$count")]),
    dyn_quest("dyn_bounty", "bounty", ["family", "target_name", "count"],
              [O("kill", "dyn_bounty", kind="kill", family="$family", zone="$zone", count="$count")]),
    dyn_quest("dyn_seasonal", "hunt", ["event_name", "count"],
              [O("kill", "dyn_seasonal", kind="kill", zone="$zone", count="$count")]),
]

QTEXT = {
    "dyn_clear_nest": ("Clear the Lair near {place}", "Monsters breed in {place} and grow bolder each night. {town_name} pays to thin them out.",
                       {"kill": "Slay monsters in {place}"}),
    "dyn_hunt_rare": ("Hunt: {target_name}", "A rare {target_name} has been seen in {place}. {town_name} wants it dead.",
                      {"kill": "Slay the {target_name}"}),
    "dyn_escort_caravan": ("Escort the caravan to {dest_name}", "A caravan has left {town_name} on a dangerous road. See it safely into {dest_name}.",
                           {"arrive": "Travel with the caravan until it reaches {dest_name}"}),
    "dyn_deliver_goods": ("Deliver {good_name} to {town_name}", "{town_name} is short of {good_name}. Bring {qty} and sell them there; a nearby town has plenty.",
                          {"fill": "Sell {qty} {good_name} in {town_name}"}),
    "dyn_gather_materials": ("Gather {good_name} for {town_name}", "{town_name} needs {qty} {good_name}. Gather or buy them and sell them there.",
                             {"fill": "Sell {qty} {good_name} in {town_name}"}),
    "dyn_investigate": ("Missing: {npc_name}", "{npc_name} of {town_name} has not been seen for days. Search {place} for any trace.",
                        {"reach": "Search {place}"}),
    "dyn_defend": ("Defend {town_name}", "Scouts have sighted raiders marching on {town_name}. Stand with the defenders until the raid is over.",
                   {"hold": "Help {town_name} repel the raid"}),
    "dyn_rescue_npc": ("Rescue {npc_name}", "{npc_name} of {town_name} was taken. Break the captors in {place} before it is too late.",
                       {"kill": "Defeat the captors in {place}"}),
    "dyn_bounty": ("Bounty: {target_name}", "{town_name} has put a price on {target_name}, last seen near {place}.",
                   {"kill": "Bring down {target_name}"}),
    "dyn_seasonal": ("{event_name}", "{town_name} calls for hands for the {event_name}: clear {place} while the season lasts.",
                     {"kill": "Slay monsters in {place}"}),
}

SEASONAL_TEXT = {"spring_convoy": "Spring Convoy", "harvest_defence": "Harvest Defence", "winter_relief": "Winter Relief",
                 "blood_moon_hunt": "Blood Moon Hunt"}

GOOD_TEXT = {"food": "food", "grain": "grain", "meat": "meat", "fish": "fish", "timber": "timber", "ore": "ore", "coal": "coal",
             "ingots": "ingots", "tools": "tools", "weapons": "weapons", "armour": "armour", "herbs": "herbs",
             "potions": "potions", "leather": "leather", "cloth": "cloth", "luxuries": "luxuries", "relics": "relics",
             "bones": "bones"}

QUESTGEN_TEXT = {
    "outlaw": "Outlaw #{n}",
    "good": GOOD_TEXT,
    "seasonal": SEASONAL_TEXT,
    "why": {
        "pressure": "monster pressure {v} (needs {t})",
        "elite": "a rare {place} roams nearby",
        "caravan": "caravan ambush chance {v} % (needs {t} %)",
        "request": "{town} asks for {qty} {good}",
        "missing": "{name} missing for {v} days",
        "raid_warning": "raid on {town} in {v} h, defence ratio {r}",
        "captive": "{name} held captive",
        "criminal": "a bounty of {v} crowns",
        "calendar": "the {event} season",
    },
    "board": {
        "repeat": "(repeat x{m})",
        "funded": "paid by {town}",
        "request": "paid on sale by {town}",
        "reason": "Posted because: {why}",
    },
    "msg": {
        "cancelled": "Guild posting cancelled: {name} ({why})",
        "beaten": "Beaten to it: {name}",
        "expired_fx": "{name} expired unanswered.",
        "unfunded": "{town} cannot fund a posting",
    },
    "cancel": {
        "target_gone": "the target is gone",
        "nest_quiet": "the lair has gone quiet",
        "filled": "someone else filled the request",
        "returned": "they came home",
        "raid_over": "the raid is over",
        "caravan_gone": "the caravan is gone",
        "hall_closed": "the hall closed",
        "town_destroyed": "the town was destroyed",
        "freed": "the captive is free",
    },
    "chron": {
        "failed": "{0}: the guild posting \"{1}\" went unanswered.",
        "completed": "{0} completed the guild posting \"{1}\".",
        "pressure": "Monsters around {0} grow bolder: nobody cleared the lair.",
        "ambush_risk": "The road from {0} grows more dangerous: no escort came.",
        "stock_shock": "{0} ran short of {1}: nobody answered the call.",
        "npc_missing": "{1} of {0} is now counted among the missing.",
        "captive_lost": "{1} of {0} was never rescued.",
        "raid_unaided": "{0} faced the raiders without help from the guild.",
        "prosperity": "{0} suffers for the unanswered call.",
        "safety": "{0} feels less safe.",
    },
}

LOOT_ROW = {
    "id": "quest_reward",
    "rolls": {"min": 1, "max": 1},
    "entries": [
        {"table": "pool_gear_low", "weight": 50, "conditions": {"level": {"min": 1, "max": 18}}},
        {"table": "pool_gear_mid", "weight": 50, "conditions": {"level": {"min": 12, "max": 45}}},
        {"table": "pool_gear_rare", "weight": 40, "conditions": {"level": {"min": 30, "max": 100}}},
        {"table": "pool_jewel", "weight": 15, "conditions": {"level": {"min": 20, "max": 100}}},
        {"table": "pool_potion", "weight": 35},
    ],
    "ilvl": {"source": "monster", "offset": 0, "min": 1, "max": 100},
    "rarity_cap": "epic",
    "delivery": "ground",
}


def loot() -> None:
    text = read("loot_tables.json")
    doc = json.loads(text)
    if any(r.get("id") == "quest_reward" for r in doc["rows"]):
        return
    text = text.rstrip()
    cut = text.rfind("]")
    head = text[:cut].rstrip()
    write("loot_tables.json", head + ",\n  " + json.dumps(LOOT_ROW, ensure_ascii=False) + "\n " + text[cut:] + "\n")


def main() -> None:
    ids = [t["id"] for t in TEMPLATES]
    assert len(ids) == 10 and len(set(ids)) == 10
    qids = {q["id"] for q in QUESTS}
    for t in TEMPLATES:
        assert t["quest"] in qids, t["quest"]
    doc = {"schema": 1, "settings": SETTINGS, "templates": TEMPLATES}
    write("quest_templates.json", json.dumps(doc, indent=1, ensure_ascii=False) + "\n")
    write("quests/dynamic.json", json.dumps({"schema": 1, "line": "dynamic", "quests": QUESTS}, indent=1, ensure_ascii=False) + "\n")
    qt: dict = {}
    for qid, (name, summary, objs) in QTEXT.items():
        qt[qid] = {"name": name, "summary": summary, "s1": {"title": name}, **objs}
    text = {"quest": qt, "questgen": QUESTGEN_TEXT, "guild": {"state": {"cancelled": "Cancelled"}}}
    write("text/en_questgen.json", json.dumps(text, indent=1, ensure_ascii=False) + "\n")
    loot()
    print(f"questgen: {len(TEMPLATES)} templates, {len(QUESTS)} dynamic quests, loot table quest_reward")


if __name__ == "__main__":
    main()
