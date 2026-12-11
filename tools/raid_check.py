"""Step 53: a Python model of the raid pacing and outcome mix (the GML code cannot be run from here).

It reads threats.json, raid_templates.json, monsters.json, towns.json, world_meta.json and balance.json `raids`, estimates each town's
defence from its tier (guards x the Step 47 power formula x walls x towers), plays N game days with the same rules as scr_raid.gml
(daily roll per ready source, target score, pacing caps, outcome table) and prints raids per 100 days, the outcome mix, the largest
number of raids on one town in 20 days and the most raids at once. The numbers are estimates: they show whether the tuning is in the
right range (8-25 raids per 100 days at Normal, none at Peaceful, <= 3 at once, <= 1 per town per 20 days), not exact results.
Usage: python tools/raid_check.py [--days 100] [--runs 20] [--aggression 1.0]
"""
from __future__ import annotations

import argparse
import json
import math
import sys
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parent.parent
DATA = ROOT / "datafiles" / "data"


def load(p: Path):
    return json.loads(p.read_text(encoding="utf-8-sig"))


BAL = load(DATA / "balance.json")
RB = BAL["raids"]
THREATS = load(DATA / "threats.json")["rows"]
TEMPLATES = {t["id"]: t for t in load(DATA / "raid_templates.json")["rows"]}
MONSTERS = {m["id"]: m for m in load(DATA / "monsters.json")["rows"]}
TOWNS = load(DATA / "towns.json")["rows"]
META = load(ROOT / "datafiles" / "world" / "world_meta.json")
WALLS = {s["id"]: s.get("walls", "none") for s in META["settlements"]}
CENTRE = {s["id"]: (s["x"], s["y"]) for s in META["settlements"]}
KNIGHT = load(DATA / "npc_classes.json")["rows"][0]
GUARD_RANGE = BAL["prosperity"]["guard"]["range"]
LEVEL_CAP = BAL["npc"]["level_cap_by_tier"]
SEASONS = ["spring", "summer", "autumn", "winter"]


def unit_power(species: str, level: int) -> float:
    m = MONSTERS[species]
    lo = m["level_min"]
    hp = m["base_stats"]["hp"] * (1 + m["growth"]["hp"] * max(0, level - lo))
    dm = m["base_stats"]["damage"] * (1 + m["growth"]["damage"] * max(0, level - lo))
    return max(1.0, math.sqrt(max(1, hp) * max(1, dm)))


def roles_for(tpl: dict, level: int) -> list[dict]:
    return [r for i, r in enumerate(tpl["roles"]) if r["min_level"] <= level or i == 0]


def unit_avg(tpl: dict, level: int) -> float:
    roles = roles_for(tpl, level)
    w = sum(r["w"] for r in roles)
    return sum(r["w"] * unit_power(r["species"], max(1, level + r["lvl_off"])) for r in roles) / max(1, w)


def town_defence(t: dict, tier: int) -> float:
    lo, hi = GUARD_RANGE[tier - 1]
    guards = (lo + hi) / 2
    level = max(1, round(LEVEL_CAP[tier - 1] * 0.65))
    c = KNIGHT
    pw = sum(math.floor(c["base_stats"][i] + c["growth"][i] * (level - 1)) for i in range(3)) + level * 2 + tier * 5
    adv = 2 * tier * pw * 0.8
    d = RB["defence"]
    walls = WALLS.get(t["id"], "none")
    towers = 0 if tier < 3 else (1 if tier == 3 else 2)
    tot = (guards * pw + d["adventurer"] * adv) * d["wall"][walls] * (d["gate"] if walls != "none" else 1) * (1 + min(d["tower_cap"], d["tower"] * towers))
    return max(d["min"], tot)


def outcome_row(r: float) -> dict:
    for row in RB["outcome_table"][:-1]:
        if r < row["max_r"]:
            return row
    return RB["outcome_table"][-1]


def run(days: int, seed: int, aggr_mult: float, verbose: bool = False, director: bool = False) -> dict:
    rng = np.random.Generator(np.random.PCG64(seed))
    caps = RB["caps"]
    tgt = RB["target"]
    srcs = []
    for s in THREATS:
        lv = (s["level_lo"] + s["level_hi"]) // 2
        tpl = TEMPLATES[s["template"]]
        p0 = s["members"] * unit_avg(tpl, lv)
        srcs.append({**s, "level": lv, "p0": p0, "power": p0, "pressure": 50.0, "cool": -1, "active": None, "tpl": tpl})
    tier = {t["id"]: t["start_tier"] for t in TOWNS}
    def_cache = {t["id"]: town_defence(t, tier[t["id"]]) for t in TOWNS}
    wealth = {t["id"]: t["treasury_seed"] + 3000 * tier[t["id"]] for t in TOWNS}
    region_of = {s["id"]: s["region"] for s in META["settlements"]}
    town_days: dict[str, list[int]] = {}
    active: list[dict] = []
    stats = {"raids": 0, "by": {"repelled": 0, "narrow": 0, "contested": 0, "sacked": 0}, "town_max": 0, "active_max": 0, "by_type": {}, "before5": 0,
             "events": 0, "by_event": {}}
    state = {"last_launch": -999, "tension": 30.0, "last_major": -999, "moon": -999}
    epoch = 0

    def find_launch(s: dict, day: int):
        if s["active"] is not None or s["cool"] > day:
            return None
        season = SEASONS[(day // 28) % 4]
        if s["seasons"] and season not in s["seasons"]:
            return None
        if s["type"] == "monster_pressure" and s["pressure"] < RB["source"]["pressure"]["min"]:
            return None
        if s["power"] < RB["source"]["min_members"] * unit_avg(s["tpl"], s["level"]):
            return None
        best = None
        for t in TOWNS:
            cx, cy = CENTRE[t["id"]]
            dist = math.hypot(s["x"] - cx, s["y"] - cy) * tgt["road_factor"]
            if dist > s["radius"] or any(a["town"] == t["id"] for a in active):
                continue
            d = def_cache[t["id"]]
            wn = wealth[t["id"]] / (wealth[t["id"]] + tgt["wealth_k"])
            weak = 1 - d / (d + s["power"] * RB["source"]["share"])
            recent = sum(1 for x in town_days.get(t["id"], []) if day - x < tgt["retaliation_days"])
            sc = tgt["wealth"] * wn + tgt["proximity"] * (1 - dist / s["radius"]) + tgt["weakness"] * weak - (tgt["retaliation"] if recent else 0)
            if best is None or sc > best[0] + 1e-9:
                best = (sc, t["id"], d, dist)
        if best is None:
            return None
        _, town, d, dist = best
        if len(active) >= caps["active"] or s["power"] < RB["source"]["min_defence_share"] * d:
            return None
        reg = region_of.get(town, "")
        if any(region_of.get(a["town"], "") == reg for a in active):
            return None
        mx = caps["town_max_hostile"] if aggr_mult >= 1.5 else caps["town_max"]
        if sum(1 for x in town_days.get(town, []) if day - x < caps["town_days"]) >= mx:
            return None
        return (s, town, d, dist)

    def commit_launch(plan, day: int) -> None:
        s, town, d, dist = plan
        r_lo, r_hi = RB["ratio"]
        roll = rng.random()
        r_target = max(r_lo, min(r_hi, r_lo + (r_hi - r_lo) * max(0, min(1, s["aggression"] + (roll - 0.5) * 0.2)) ** RB.get("ratio_power", 1.0)))
        a = min(d * r_target, s["power"] * RB["source"]["share"])
        unit = unit_avg(s["tpl"], s["level"])
        n = max(2, round(a / unit))
        a = n * unit
        row = outcome_row(a / d)
        eta_days = max(0.5, (dist / RB["march_tiles_per_hour"]) / 24 + RB["siege_min"] / 1440)
        raid = {"src": s, "town": town, "end": day + max(1, math.ceil(eta_days))}
        active.append(raid)
        s["active"] = raid
        s["cool"] = day + s["raid_cooldown_days"]
        town_days.setdefault(town, []).append(day)
        state["last_launch"] = day
        stats["raids"] += 1
        stats["by"][row["id"]] += 1
        stats["by_type"][s["type"]] = stats["by_type"].get(s["type"], 0) + 1
        stats["active_max"] = max(stats["active_max"], len(active))
        stats["town_max"] = max(stats["town_max"], sum(1 for x in town_days[town] if day - x < caps["town_days"]))
        lost = (row["raiders_lost"][0] + row["raiders_lost"][1]) / 2
        s["power"] = max(0, s["power"] - a * lost)
        if s["type"] == "monster_pressure":
            s["pressure"] = RB["source"]["pressure"]["after"]
            s["power"] = s["p0"] * s["pressure"] / 100
        if row["loot"][1] > 0:
            s["power"] = min(s["p0"] * RB["source"]["cap_mult"], s["power"] + RB["source"]["loot_power"] * wealth[town] * (row["loot"][0] + row["loot"][1]) / 2)
        if verbose:
            print(f"day {day:3d}  {s['id']:18s} -> {town:28s} r {a / d:4.2f} {row['id']}")


    def try_launch(s: dict, day: int) -> bool:
        plan = find_launch(s, day)
        if plan is None:
            return False
        commit_launch(plan, day)
        return True

    events = load(DATA / "events.json")["rows"] if director else []
    dcfg = BAL.get("director", {})
    for day in range(days):
        for r in [a for a in active if a["end"] <= day]:
            active.remove(r)
            r["src"]["active"] = None
        for s in srcs:
            if s["type"] == "monster_pressure":
                s["pressure"] = min(100, s["pressure"] + RB["source"]["pressure"]["rise"])
                s["power"] = s["p0"] * s["pressure"] / 100
            elif s["growth"] > 0:
                s["power"] = min(s["p0"] * RB["source"]["cap_mult"], s["power"] + s["growth"] * s["p0"])
        if aggr_mult <= 0 or day - epoch + 1 < caps["first_day"]:
            continue
        if director:
            state["tension"] = min(dcfg["tension_cap"], state["tension"] + dcfg["tension_rise"])
            if state["tension"] < dcfg["threshold"]:
                continue
            cand = []
            for ev in events:
                if ev["cost"] > state["tension"]:
                    continue
                if ev["major"] and day - state["last_major"] < dcfg["major_gap_days"]:
                    continue
                if ev["id"] == "blood_moon" and day - state["moon"] < ev["cooldown_days"]:
                    continue
                if ev["id"] == "raid":
                    order = sorted(srcs, key=lambda x: rng.random() / max(0.05, x["aggression"]))
                    plan = None
                    for src in order:
                        plan = find_launch(src, day)
                        if plan is not None:
                            break
                    if plan is not None:
                        cand.append((ev, plan))
                    continue
                cand.append((ev, None))
            if not cand:
                continue
            wsum = sum(c[0]["weight"] for c in cand)
            pick = rng.random() * wsum
            chosen = cand[-1]
            for c in cand:
                pick -= c[0]["weight"]
                if pick < 0:
                    chosen = c
                    break
            ev, plan = chosen
            if ev["id"] == "raid":
                commit_launch(plan, day)
            if ev["major"]:
                state["last_major"] = day
            if ev["id"] == "blood_moon":
                state["moon"] = day
            state["tension"] = max(0, state["tension"] - ev["cost"])
            stats["events"] += 1
            stats["by_event"][ev["id"]] = stats["by_event"].get(ev["id"], 0) + 1
            continue
        if not RB["auto"] and not director:
            pass
        if day - state["last_launch"] < caps["launch_gap_days"]:
            continue
        for s in srcs:
            if rng.random() >= RB["source_day_p"] * s["aggression"] * aggr_mult:
                continue
            if try_launch(s, day):
                break
    return stats


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--days", type=int, default=100)
    ap.add_argument("--runs", type=int, default=20)
    ap.add_argument("--aggression", type=float, default=1.0)
    ap.add_argument("--verbose", action="store_true")
    ap.add_argument("--director", action="store_true", help="events through the tension director (Part B) instead of the daily roll")
    a = ap.parse_args()
    results = [run(a.days, 1000 + i, a.aggression, a.verbose and i == 0, a.director) for i in range(a.runs)]
    n = [r["raids"] for r in results]
    per100 = [x * 100 / a.days for x in n]
    mix = {k: sum(r["by"][k] for r in results) for k in ("repelled", "narrow", "contested", "sacked")}
    tot = max(1, sum(mix.values()))
    print(f"{a.runs} runs of {a.days} days at World Aggression x{a.aggression}")
    print(f"raids per 100 days: mean {sum(per100) / len(per100):.1f}, min {min(per100):.1f}, max {max(per100):.1f}")
    print("outcome mix: " + ", ".join(f"{k} {100 * v / tot:.0f} %" for k, v in mix.items()))
    print(f"most raids on one town in 20 days: {max(r['town_max'] for r in results)}; most at once: {max(r['active_max'] for r in results)}")
    bt: dict[str, int] = {}
    for r in results:
        for k, v in r["by_type"].items():
            bt[k] = bt.get(k, 0) + v
    print("by source type: " + ", ".join(f"{k} {v}" for k, v in sorted(bt.items())))
    ok = True
    if a.director:
        ev = [r["events"] for r in results]
        by: dict[str, int] = {}
        for r in results:
            for k, v in r["by_event"].items():
                by[k] = by.get(k, 0) + v
        tot_ev = max(1, sum(ev))
        print(f"director events per 100 days: mean {sum(ev) / len(ev) * 100 / a.days:.1f}; raids are {100 * by.get('raid', 0) / tot_ev:.0f} % of them; " + ", ".join(f"{k} {v}" for k, v in sorted(by.items())))
        if a.aggression == 1.0 and a.days == 100:
            m = sum(ev) / len(ev)
            ok = 20 <= m <= 40 and 0.2 <= by.get("raid", 0) / tot_ev <= 0.5 and 8 <= sum(per100) / len(per100) <= 25
            print("about 30 events, a third raids, 8-25 raids: " + ("OK" if ok else "OUT OF RANGE"))
    elif a.aggression == 1.0 and a.days == 100:
        ok = 8 <= sum(per100) / len(per100) <= 25
        print("raids per 100 days inside 8-25: " + ("OK" if ok else "OUT OF RANGE"))
    if a.aggression == 0:
        ok = sum(n) == 0
        print("Peaceful gives none: " + ("OK" if ok else "FAILED"))
    caps_ok = max(r["town_max"] for r in results) <= (2 if a.aggression >= 1.5 else 1) and max(r["active_max"] for r in results) <= RB["caps"]["active"]
    print("pacing caps held: " + ("OK" if caps_ok else "FAILED"))
    return 0 if ok and caps_ok else 1


if __name__ == "__main__":
    sys.exit(main())
