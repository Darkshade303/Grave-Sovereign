"""Step 52: writes datafiles/data/crimes.json, law.json, factions.json (extended), the balance `law` block and
datafiles/data/text/en_law.json. Deterministic; safe to re-run (the balance block is replaced, not duplicated)."""
import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent
DATA = ROOT / "datafiles" / "data"


def dump(path, obj):
    path.write_text(json.dumps(obj, indent=1, ensure_ascii=False) + "\n", encoding="utf-8", newline="\n")


# ---- factions ---------------------------------------------------------------------------------------------------
FACTIONS = ["player", "monsters", "wildlife", "commoners", "holy_empire", "adventurers_guild", "outlaws", "veiled_hand"]
# symmetric standing matrix (-100..100); missing pair = 0; everything towards monsters = -100
PAIRS = [("holy_empire", "adventurers_guild", 20), ("holy_empire", "outlaws", -80), ("holy_empire", "veiled_hand", -100),
         ("adventurers_guild", "outlaws", -40), ("adventurers_guild", "veiled_hand", -10), ("outlaws", "veiled_hand", 10),
         ("commoners", "holy_empire", 30), ("commoners", "outlaws", -30)]
MATRIX = {}
for a, b, v in PAIRS:
    MATRIX[a + "|" + b] = v
    MATRIX[b + "|" + a] = v


def word(v):
    return "hostile" if v <= -30 else ("friendly" if v >= 20 else "neutral")


old = json.loads((DATA / "factions.json").read_text(encoding="utf-8-sig"))
old_rows = {r["id"]: r for r in old["rows"]}
rows = []
for f in FACTIONS:
    rel = dict(old_rows[f]["relations"]) if f in old_rows else {}
    for g in FACTIONS:
        if g in rel:
            continue
        if f == g:
            rel[g] = "friendly"
        elif g == "monsters" or f == "monsters":
            rel[g] = "hostile"
        elif (f + "|" + g) in MATRIX:
            rel[g] = word(MATRIX[f + "|" + g])
        else:
            rel[g] = "neutral"
    # keep the Step 15 pairs for the old four exactly as they were; new columns follow the matrix
    for g in FACTIONS:
        if f in old_rows and g in old_rows[f]["relations"]:
            rel[g] = old_rows[f]["relations"][g]
    rows.append({"id": f, "relations": {g: rel[g] for g in FACTIONS}})
dump(DATA / "factions.json", {
    "schema": 1,
    "notes": "Faction relation words (Step 15, extended by Step 52). Numeric matrix and standing bands: balance.json law.matrix / law.bands. Schema: docs/schemas/factions.md.",
    "rows": rows})

# ---- crimes -----------------------------------------------------------------------------------------------------
CRIMES = [
    # id, severity, bounty_base, per_level, per_item_value, hearing tiles, infamy, notable_mult, memory type, warn_first, hook
    ("assault", 3, 50, 0, 0, 8, 2, 1, "assault", False, ""),
    ("murder", 9, 500, 10, 0, 10, 15, 2, "murder", False, "step-55"),
    ("theft", 3, 40, 0, 1, 0, 1, 1, "theft", False, "step-58"),
    ("trespass", 1, 10, 0, 0, 0, 0, 1, "trespass", True, ""),
    ("arson", 8, 400, 0, 0, 20, 12, 1, "arson", False, "step-54"),
    ("grave_robbing", 4, 150, 0, 0, 0, 5, 1, "grave_robbing", False, "step-66"),
    ("heresy", 6, 250, 0, 0, 0, 4, 1, "necromancy_seen", False, ""),
    ("summoning_in_town", 4, 200, 0, 0, 0, 3, 1, "summoning", True, ""),
]
crow = []
for cid, sev, base, lvl, itm, hear, inf, nm, mem, warn, hook in CRIMES:
    crow.append({"id": cid, "name_key": "law.crime." + cid, "severity": sev, "bounty_base": base, "bounty_per_level": lvl,
                 "bounty_per_item_value": itm, "hearing_tiles": hear, "infamy": inf, "infamy_notable_mult": nm,
                 "memory": mem, "warn_first": warn, "caution": cid == "theft", "hook": hook})
dump(DATA / "crimes.json", {"schema": 1, "notes": "Step 52 crimes (design section 12). Numbers are tunable. Schema: docs/schemas/crimes.md.", "rows": crow})

# ---- law (strictness per culture, restricted plots) ---------------------------------------------------------------
dump(DATA / "law.json", {
    "schema": 1,
    "notes": "Step 52: law strictness per town culture and the plot types that are restricted (trespass). Schema: docs/schemas/law.md.",
    "restricted_plots": ["guard_post", "barracks", "manor", "watchtower"],
    "jail_plots": ["barracks", "guard_post", "watchtower"],
    "disguise_items": {"linen_hood": 30, "rag_hood": 30, "leather_hood": 30, "hangmans_hood": 30},
    "cultures": {
        "imperial": {"mode": "strict", "detection": 1.5, "summoning": 1.5, "heresy": "enforced"},
        "cathedral": {"mode": "strict", "detection": 1.5, "summoning": 1.5, "heresy": "enforced"},
        "peasant": {"mode": "normal", "detection": 1.0, "summoning": 1.0, "heresy": "enforced"},
        "frontier": {"mode": "tolerant", "detection": 0.8, "summoning": 0.0, "heresy": "inquisitor"},
        "bandit": {"mode": "lawless", "detection": 0.0, "summoning": 0.0, "heresy": "ignored"},
        "crypt": {"mode": "lawless", "detection": 0.0, "summoning": 0.0, "heresy": "ignored"},
        "default": {"mode": "normal", "detection": 1.0, "summoning": 1.0, "heresy": "enforced"}}})

# ---- balance `law` block ---------------------------------------------------------------------------------------
LAW = {
    "matrix": [{"a": k.split("|")[0], "b": k.split("|")[1], "v": v} for k, v in sorted(MATRIX.items())],
    "monsters": -100,
    "bands": {"hated": -60, "hostile": -30, "wary": -10, "friendly": 10, "trusted": 40, "revered": 70},
    "start": {"holy_empire": -40},
    "rep_per_severity": 1.0, "rep_deed_decay": 0.5, "rep_deed_cap": 60,
    "notoriety": {"per_severity": 2, "decay_day": 0.5, "crackdown": 70},
    "infamy": {"max": 1000, "decay_day": 0.5, "tiers": [100, 300, 600, 1000]},
    "sight_day": 12, "sight_night": 7, "night_from": 21, "night_to": 5, "witness_cap": 32,
    "report_delay_min": [10, 60], "report_eta_min": 30,
    "heat": {"per_severity": 8, "max": 100, "decay_day": 3, "decay_outside": 6, "act_at": 25},
    "bounty": {"decay": 0.015, "decay_below_heat": 25, "empire_at": 500, "courier_days": [3, 6]},
    "escalate": {"warn_s": 8, "arrest_s": 6, "attack_bounty": 400, "knock_limit": 1000, "alarm_tiles": 20, "arrest_tiles": 10},
    "jail": {"days_min": 1, "days_max": 7, "per_days": 100, "escape_heat": 30, "escape_bounty": 100, "fine_commoners": -5, "release_bounty_left": 0},
    "caution": {"days": 7},
    "seen": {"base": 3, "band_factor": [0, 0.5, 1, 2], "radius": [0, 4, 8, 12], "dis_k": 0.8, "role_cleric": 2, "role_inquisitor": 2.5,
             "per_lo": 0.6, "per_hi": 1.4, "t_susp": 40, "t_alert": 70, "t_expose": 100, "decay": 5, "minion": 10, "cast": 30,
             "expose_gap": 30, "hold_s": 10, "break_min": 5, "disguised_at": 30, "max_obs": 24},
    "hunter": {"at_bounty": 1000, "at_heat": 40, "chance": 0.25, "safe_days": 5, "surrender_below": 1500, "party_max": 3,
               "level_var": 3, "speed_tiles_h": 150, "expire_days": 10, "contact_tiles": 6},
    "step_hz": 10
}
bp = DATA / "balance.json"
text = bp.read_text(encoding="utf-8-sig")
block = ',' + chr(10) + ' "law": ' + json.dumps(LAW)
if '"law":' in text:
    text = re.sub(r',\n "law": \{.*\}(?=\n\}\s*$)', block, text, flags=re.S)
else:
    tail = text.rstrip()
    assert tail.endswith('}')
    text = tail[:-1].rstrip() + block + chr(10) + '}' + chr(10)
json.loads(text)
bp.write_text(text, encoding='utf-8', newline=chr(10))

# ---- text -------------------------------------------------------------------------------------------------------
tx = {"law": {
    "crime": {"assault": "Assault", "murder": "Murder", "theft": "Theft", "trespass": "Trespass", "arson": "Arson",
              "grave_robbing": "Grave-robbing", "heresy": "Heresy", "summoning_in_town": "Summoning in town"},
    "band": {"hated": "Hated", "hostile": "Hostile", "wary": "Wary", "neutral": "Neutral", "friendly": "Friendly", "trusted": "Trusted", "revered": "Revered"},
    "faction": {"player": "You", "monsters": "Monsters", "wildlife": "Wildlife", "commoners": "Commoners", "holy_empire": "Holy Empire",
                "adventurers_guild": "Adventurers' Guild", "outlaws": "Outlaws", "veiled_hand": "Veiled Hand"},
    "infamy": {"unknown": "Unknown", "known": "Known", "notorious": "Notorious", "feared": "Feared", "calamity": "Calamity"},
    "warn": "Guard: Stop! You are not allowed here. Leave now!",
    "warn_minions": "Guard: Put those creatures away, or be arrested!",
    "arrest": "Guard: In the name of the Empire, surrender!",
    "attack": "Guard: Resisting! Seize them!",
    "wanted": "You are wanted in {0}: {1} crowns.",
    "bounty_set": "A bounty of {0} crowns is posted in {1}.",
    "cleared": "Your bounty in {0} is cleared.",
    "arrested": "You are arrested in {0}.",
    "jail_title": "Arrested", "jail_text": "Bounty {0} crowns. Pay the fine, serve {1} days, or resist?",
    "jail_pay": "Pay the fine", "jail_serve": "Serve the time", "jail_resist": "Resist",
    "jail_poor": "You cannot pay {0} crowns.",
    "released": "You are released from {0}.", "escaped": "You escaped from {0}.",
    "evidence": "The guards confiscated {0} items.",
    "caution_title": "Caught stealing", "caution_text": "A guard caught you. Hand back what you took and pay a fine of {0} crowns to the treasury of {1}, or face the law.",
    "caution_pay": "Pay the fine", "caution_refuse": "Refuse", "caution_done": "You paid {0} crowns to {1}.", "returned": "You hand back {0} stolen items.",
    "conceal": {"1": "People are staring at you.", "2": "Someone is about to raise the alarm!", "3": "You have been exposed!"},
    "wanted_travel": "You cannot travel while you are wanted here.",
    "hud": {
        "taint": "Taint {0}% ({1}). Dark deeds and necromancy raise it. The higher it is, the farther away people can tell what you are.",
        "taint_clean": "Taint 0%. You are clean: nobody can tell what you are.",
        "dis_on": "Disguise {0}%. It hides your taint from onlookers. Fighting or casting necromancy in view breaks it.",
        "dis_off": "No disguise. A disguise lets you walk through towns without being recognised.",
        "susp": "Suspicion: {0}. Watchers who notice your taint grow suspicious at {1}, raise the alarm at {2} and expose you at {3}. Out of their sight it fades.",
        "conceal": {"0": "Hidden", "1": "Suspicious", "2": "Alerted", "3": "Exposed"}
    }
}}
dump(DATA / "text" / "en_law.json", tx)
print("ok: factions", len(rows), "crimes", len(crow))
