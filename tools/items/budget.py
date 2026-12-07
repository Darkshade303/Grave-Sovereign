"""budget.py - Step 33 gear budget maths, shared by gen_gear.py, the validator and the report.

The GML twin is scripts/scr_gear_budget; both read balance.json `gear`.
"""
from __future__ import annotations

import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
DATA = ROOT / "datafiles" / "data"


def load(rel: str):
    return json.loads((DATA / rel).read_text(encoding="utf-8-sig"))


def cfg() -> dict:
    return load("balance.json")["gear"]


def share(g: dict, slot: str, hands: int = 1) -> float:
    if slot == "main_hand" and hands == 2:
        return g["two_hand_share"]
    return g["shares"].get(slot, 0.0)


def budget(g: dict, ilvl: float, rarity: str, slot: str, hands: int = 1) -> float:
    return g["budget_base"] * ilvl ** g["budget_exp"] * g["rarity_mult"][rarity] * share(g, slot, hands)


def stat_cost(g: dict, stat: str, ilvl: float) -> float:
    """Points one unit of a stat costs at an item level (0 = not priced)."""
    if stat in g["stat_cost"]:
        return g["stat_cost"][stat]
    if stat in g["ratio_cost"]:
        return g["ratio_cost"][stat] * (ilvl / g["ratio_ref_ilvl"]) ** g["ratio_cost_exp"]
    return 0.0


def item_hands(row: dict) -> int:
    return row.get("weapon", {}).get("hands", 1)


def ref_ilvl(row: dict) -> int:
    return row.get("ref_ilvl", row["ilvl"])


def proc_share(g: dict, e: dict) -> float:
    """Fraction of the item budget one proc costs."""
    return g["proc_price"][e["action"]] * (0.5 + e["chance"]) / (1 + 0.1 * e.get("icd_s", 0))


def spent(g: dict, row: dict) -> dict[str, float]:
    """Points per source of a definition at its reference item level (procs not included)."""
    il = ref_ilvl(row)
    out: dict[str, float] = {}
    w = row.get("weapon")
    if w and row.get("slot") == "main_hand":
        out["weapon_dps"] = (w["damage_min"] + w["damage_max"]) / 2 * w["speed"] * g["stat_cost"]["weapon_dps"]
    a = row.get("armor")
    if a:
        out["armor"] = a["armor"] * stat_cost(g, "armor", il)
        for k, v in a.get("resists", {}).items():
            out["resist_" + k] = out.get("resist_" + k, 0) + v * stat_cost(g, "resist_" + k, il)
    for s in row.get("stats", []):
        out[s["stat"]] = out.get(s["stat"], 0) + abs(s["value"]) * stat_cost(g, s["stat"], il)
    for e in row.get("effects", []):
        if e.get("type") == "stat":
            k = "unique " + e["stat"]
            out[k] = out.get(k, 0) + abs(e["value"]) * stat_cost(g, e["stat"], il)
    return out


def allowed(g: dict, row: dict) -> float:
    return budget(g, ref_ilvl(row), row.get("rarity", "common"), row["slot"], item_hands(row))


def vessel_capacity(g: dict, ilvl: int, rarity: str) -> int:
    v = (g["vessel_capacity_base"] + g["vessel_capacity_per_ilvl"] * ilvl) * g["rarity_mult"][rarity]
    return int(v + 0.5)


def bag_slots(g: dict, tier: int) -> int:
    return max(g["bag_slots_base"], min(g["bag_slots_max"], g["bag_slots_base"] + g["bag_slots_per_tier"] * (tier - 1)))


def total_spent(g: dict, row: dict) -> float:
    """spent() plus the price of the procs, in points."""
    pts = sum(spent(g, row).values())
    for e in row.get("effects", []):
        if e.get("type") == "proc":
            pts += proc_share(g, e) * allowed(g, row)
    return pts


def check_item(g: dict, row: dict) -> str:
    """'' when the definition is inside its budget, else the reason."""
    slot = row.get("slot", "")
    if row.get("type") not in ("weapon", "armor", "accessory", "soul_vessel", "bag"):
        return ""
    cap, got = allowed(g, row), total_spent(g, row)
    unique = bool(row.get("unique"))
    hi = cap * (1 + g["unique_tolerance" if unique else "budget_tolerance"])
    if slot == "soul_vessel":
        want = vessel_capacity(g, ref_ilvl(row), row.get("rarity", "common"))
        if row.get("legion_capacity") != want:
            return f"legion_capacity {row.get('legion_capacity')} should be {want}"
        hi = cap * g["vessel_other_max"] * (1 + g["budget_tolerance"])
        return "" if got <= hi else f"over budget: other stats {got:.1f} points, at most {hi:.1f}"
    if got > hi + 1e-6:
        return f"over budget: {got:.1f} points, allowed {cap:.1f} (limit {hi:.1f})"
    if slot != "bag" and got < cap * (1 - g["budget_tolerance"]) - 1e-6:
        return f"under budget: {got:.1f} points, allowed {cap:.1f}"
    return ""
