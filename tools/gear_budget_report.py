r"""gear_budget_report.py (Step 33). Usage: python tools\gear_budget_report.py

Writes tools/out/gear_budget.csv: allowed points for ilvl 1, 10, 20 ... 100 x rarity x slot.
"""
from __future__ import annotations

import csv
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent / "items"))
import budget as B  # noqa: E402


def calibration(g: dict, il: int) -> tuple[float, float]:
    """(damage, toughness) of a full Uncommon set of level il over an ungeared hero, as factors.

    Set: iron-style dagger + grimoire, mail / leather mix, amulet, two rings. Affixes count at their weighted average.
    Assumed hero: one point of Might and one of Vigor per level, HP 100 + 8 x Vigor.
    """
    tier = min(10, max(1, -(-il // 10)))
    mat = B.load("gear_tiers.json")["rows"][tier - 1]["material"]
    made = {r["id"]: r for r in B.load("items_gear.json")["rows"]}
    metal = "mail" if tier >= 3 else "leather"
    names = {"mail": ("coif", "hauberk", "chausses", "treads", "mittens"), "leather": ("cap", "jerkin", "leggings", "boots", "gloves")}
    worn = ["dagger", "grimoire", "shroud", "amulet", "ring", "ring", *names[metal][:3], "boots", "gloves"]
    affixes = B.load("affixes.json")["rows"]
    stats: dict[str, float] = {}
    weapon_dps = 0.0
    for t in worn:
        r = made[f"{mat}_{t}"]
        k = (il / r["ref_ilvl"]) ** g["budget_exp"]
        if r["slot"] == "main_hand":
            w = r["weapon"]
            weapon_dps = (w["damage_min"] + w["damage_max"]) / 2 * w["speed"] * k
        if "armor" in r:
            stats["armor"] = stats.get("armor", 0) + r["armor"]["armor"] * k
        for s in r.get("stats", []):
            e = g["budget_exp"] - (g["ratio_cost_exp"] if s["stat"] in g["ratio_cost"] else 0)
            stats[s["stat"]] = stats.get(s["stat"], 0) + s["value"] * (il / r["ref_ilvl"]) ** e
        pool = [a for a in affixes if a["rarity_min"] == "uncommon" and a["ilvl_min"] <= il <= a["ilvl_max"]
                and (r["slot"] in a.get("slots", []) or r["type"] in a.get("types", []))]
        total = sum(a["weight"] for a in pool)
        points = B.budget(g, il, "common", r["slot"]) * (g["rarity_mult"]["uncommon"] - 1)
        for a in pool:
            for e in a["effects"]:
                v = points * e["part"] / B.stat_cost(g, e["stat"], il) * a["weight"] / total
                stats[e["stat"]] = stats.get(e["stat"], 0) + v
    bal = B.load("balance.json")["combat"]["hero"]
    unarmed = bal["weapon_base"] * (1 + bal["per_level"] * (il - 1))
    might = il
    damage = (unarmed + weapon_dps) / unarmed
    damage *= (1 + 0.015 * (might + stats.get("might", 0)) + stats.get("phys_dmg_mult", 0)) / (1 + 0.015 * might)
    crit, cm = 0.05, 1.5
    damage *= (1 + (crit + stats.get("crit_chance", 0)) * (cm + stats.get("crit_mult", 0) - 1)) / (1 + crit * (cm - 1))
    damage *= 1 + stats.get("attack_speed_mult", 0)
    hp = 100 + 8 * il
    tough = (1 + stats.get("armor", 0) / 100) * (hp + stats.get("hp_max", 0) + 8 * stats.get("vigor", 0)) / hp
    return damage, tough


def main() -> int:
    g = B.cfg()
    out = B.ROOT / "tools" / "out" / "gear_budget.csv"
    out.parent.mkdir(parents=True, exist_ok=True)
    n = 0
    with out.open("w", encoding="utf-8", newline="") as f:
        w = csv.writer(f)
        w.writerow(["ilvl", "rarity", "slot", "points"])
        for il in [1] + list(range(10, 101, 10)):
            for rarity in g["rarity_mult"]:
                for slot in g["shares"]:
                    w.writerow([il, rarity, slot, f"{B.budget(g, il, rarity, slot):.1f}"])
                    n += 1
    print(f"ilvl 50 epic chest      {B.budget(g, 50, 'epic', 'chest'):.1f} points")
    print(f"ilvl 10 common main_hand {B.budget(g, 10, 'common', 'main_hand'):.1f} points")
    print(f"wrote {out} ({n} rows)")
    print("full Uncommon set over an ungeared hero (estimate):")
    for il in (5, 10, 20, 30, 40, 50, 60, 70, 80, 90, 100):
        d, t = calibration(g, il)
        print(f"  ilvl {il:3d}: damage +{(d - 1) * 100:3.0f}%   toughness +{(t - 1) * 100:3.0f}%")
    return 0


if __name__ == "__main__":
    sys.exit(main())
