r"""gen_gear.py (Step 33) - expands tools/items/gear_tables.json into the gear catalogue.

Usage: python tools\items\gen_gear.py [--check]
Writes datafiles/data/items_gear.json, loot_tables_gear.json and text/en_gear.json. Never edit those by hand.
--check writes nothing and fails when a committed file differs from what would be generated.
"""
from __future__ import annotations

import json
import sys

import budget as B

TABLES = json.loads((B.ROOT / "tools" / "items" / "gear_tables.json").read_text(encoding="utf-8-sig"))


def stats_from_split(g: dict, split: dict, points: float, ilvl: int) -> dict[str, float]:
    return {k: round(points * f / B.stat_cost(g, k, ilvl), 4) for k, f in split.items()}


def apply_stats(row: dict, values: dict[str, float]) -> None:
    if "armor" in values:
        row["armor"]["armor"] = values.pop("armor")
    if values:
        row["stats"] = [{"stat": k, "op": "add", "value": v} for k, v in values.items()]


def base_row(g: dict, tier: dict, template: str, typ: str, sub: str, slot: str, icon: str, tags: list, dur: bool) -> dict:
    ref = tier["ref_ilvl"]
    value = int(B.budget(g, ref, "common", slot) * 8 + 5)
    return {"id": f"{tier['material']}_{template}", "type": typ, "subtype": sub, "slot": slot, "ilvl": ref,
            "ref_ilvl": ref, "tier": tier["tier"], "rarity": "common", "icon": icon, "stack_max": 1, "value": value,
            "dur_max": 60 + ref * 2 if dur else 0, "tags": tags}


def visual_of(row: dict) -> dict | None:
    """The `visual` block of a generated item (None = this slot is never drawn: jewellery, vessel, bag)."""
    v, i = TABLES["visual"], row["tier"] - 1
    slot, template = row["slot"], row["id"].split("_", 1)[1]
    primary, secondary, accent = v["primary"][i], v["secondary"][i], v["accent"][i]
    if slot in ("main_hand", "off_hand"):
        layer, style = slot, v["weapons"][template][i]
        primary = v["weapon"][i]                     # weapons stay readable where the armour colour is very dark
    elif slot == "chest":
        layer, style = "outfit", f"{row['armor']['class']}_{v['chest'][i]}"
    elif slot in ("legs", "boots", "gloves"):
        layer, style = "outfit", {"legs": "gear_legs", "boots": "gear_feet", "gloves": "gear_hands"}[slot]
    elif slot == "head":
        layer, style = "headgear", v["head"][row["armor"]["class"]][i]
        if style == "circlet":                       # a metal band in the tier colour would vanish into pale hair
            primary, secondary = secondary, primary
    elif slot == "cloak":
        layer, style = "cloak", v["cloak"][i]
        primary, secondary = secondary, primary      # a cloak must stand out from the robe of its own tier
    else:
        return None
    return {"layer": layer, "style": style, "tint_primary": primary, "tint_secondary": secondary, "tint_accent": accent}


def build() -> tuple[list, dict]:
    g = B.cfg()
    icons = TABLES["icons"]
    rows: list[dict] = []
    text: dict[str, dict] = {}

    def add(row: dict, name: str, flavor: str) -> None:
        look = visual_of(row)
        if look:
            row["visual"] = look
        rows.append(row)
        text[row["id"]] = {"name": name, "flavor": flavor}

    for tier in B.load("gear_tiers.json")["rows"]:
        n, i, ref = tier["tier"], tier["tier"] - 1, tier["ref_ilvl"]
        mat, metal = icons["weapon_material"][i], tier["metal_word"]
        wtags = ["flammable"] if mat == "wood" else (["bone"] if mat == "bone" else ["metal"])
        for w in TABLES["weapons"]:
            if not w["tiers"][0] <= n <= w["tiers"][1]:
                continue
            necro = ["necro"] if (mat == "bone" and w["kind"] == "staff") else []      # Step 56: guild staff notice it
            row = base_row(g, tier, w["template"], "weapon", w["kind"], "main_hand", f"{w['icon']}_{mat}", wtags + necro, True)
            dps = B.budget(g, ref, "common", "main_hand", w["hands"]) / g["stat_cost"]["weapon_dps"]
            hit = dps / w["speed"]
            row["weapon"] = {"kind": w["kind"], "hands": w["hands"], "damage_min": round(hit * 0.8, 4),
                             "damage_max": round(hit * 1.2, 4), "damage_type": w["damage_type"], "speed": w["speed"],
                             "reach": w["reach"], "attack_ref": w["attack"]}
            add(row, f"{metal} {w['name']}", w["flavor"])
        for f in TABLES["foci"]:
            if f["tiers"][0] <= n <= f["tiers"][1]:
                row = base_row(g, tier, f["template"], "weapon", "focus", "off_hand", f"grimoire_{mat}", wtags, True)
                row["weapon"] = {"kind": "focus", "hands": 1, "damage_min": 0, "damage_max": 0,
                                 "damage_type": "necrotic", "speed": 1.0, "reach": 20, "attack_ref": "hero_staff_1"}
                apply_stats(row, stats_from_split(g, f["split"], B.budget(g, ref, "common", "off_hand"), ref))
                add(row, f"{metal} {f['name']}", f["flavor"])
        for s in TABLES["shields"]:
            if s["tiers"][0] <= n <= s["tiers"][1]:
                cls = "leather" if n < 3 else ("mail" if n == 3 else "plate")
                row = base_row(g, tier, s["template"], "armor", "shield", "off_hand", f"shield_{mat}",
                               ["leather"] if n < 3 else ["metal"], True)
                row["armor"] = {"class": cls, "armor": 0, "resists": {}}
                apply_stats(row, stats_from_split(g, s["split"], B.budget(g, ref, "common", "off_hand"), ref))
                add(row, f"{metal} {s['name']}", s["flavor"])
        for cls, spec in TABLES["armor"].items():
            # leather exists from T1 as scrap leather; mail from T3, plate from T4
            if cls not in tier["armor_classes"]:
                continue
            word = tier["cloth_word"] if cls == "cloth" else (tier["leather_word"] if cls == "leather" else metal)
            tags = [cls, "flammable"] if cls in ("cloth", "leather") else ["metal"]
            for slot, (template, name) in spec["pieces"].items():
                row = base_row(g, tier, template, "armor", slot, slot, f"{slot}_{cls}_{icons[cls][i]}", tags, True)
                row["armor"] = {"class": cls, "armor": 0, "resists": {}}
                apply_stats(row, stats_from_split(g, spec["split"], B.budget(g, ref, "common", slot), ref))
                add(row, f"{word} {name}", spec["flavor"])
        c = TABLES["cloak"]
        row = base_row(g, tier, c["template"], "armor", "cloak", "cloak", f"cloak_cloth_{icons['cloth'][i]}",
                       ["cloth", "flammable"], True)
        row["armor"] = {"class": c["class"], "armor": 0, "resists": {}}
        apply_stats(row, stats_from_split(g, c["split"], B.budget(g, ref, "common", "cloak"), ref))
        add(row, f"{tier['cloth_word']} {c['name']}", c["flavor"])
        for a in TABLES["accessories"]:
            t = a["template"]
            icon = {"amulet": f"amulet_{icons['gem'][i]}", "ring": f"ring_{icons['gem'][i]}",
                    "vessel": f"soulgem_{icons['vessel'][i]}", "pack": f"bag_{icons['bag'][i]}"}[t]
            tags = {"vessel": ["undead", "necro"], "pack": ["cloth"]}.get(t, ["metal"])     # Step 56: necro tag
            row = base_row(g, tier, t, a["type"], t if t != "pack" else "bag", a["slot"], icon, tags, False)
            if a["split"]:
                apply_stats(row, stats_from_split(g, a["split"], B.budget(g, ref, "common", a["slot"]), ref))
            if t == "vessel":
                row["legion_capacity"] = B.vessel_capacity(g, ref, "common")
            if t == "pack":
                row["bag_slots"] = B.bag_slots(g, n)
            word = tier["cloth_word"] if t == "pack" else metal
            add(row, f"{word} {a['name']}", a["flavor"])
    return rows, text


def unique_rows() -> list:
    return [r for r in B.load("items.json")["rows"] if r.get("unique") and r.get("effects")]


def loot_tables(rows: list) -> list:
    out = []

    def table(tid: str, entries: list) -> None:
        out.append({"id": tid, "rolls": {"min": 1, "max": 1}, "entries": entries,
                    "ilvl": {"source": "monster", "offset": 0, "min": 1, "max": 100},
                    "rarity_cap": "relic", "delivery": "ground"})

    cats = {"weapons": ("weapon",), "armor": ("armor",), "accessories": ("accessory", "soul_vessel", "bag")}
    for tier in range(1, 11):
        for cat, types in cats.items():
            table(f"gear_t{tier:02d}_{cat}",
                  [{"item": r["id"], "weight": 10} for r in rows if r["tier"] == tier and r["type"] in types])
    uniq = unique_rows()
    names = []
    for tier in range(1, 11):
        got = [u for u in uniq if min(10, max(1, -(-u["ilvl"] // 10))) == tier]
        if got:
            tid = f"gear_uniques_t{tier:02d}"
            names.append(tid)
            table(tid, [{"item": u["id"], "weight": 10, "once_per_world": True,
                         "rarity": {"force": "legendary"}} for u in got])
    if names:
        table("gear_uniques", [{"table": t, "weight": 10} for t in names])
    return out


def dump_rows(rows: list) -> str:
    return '{\n  "schema": 1,\n  "rows": [\n' + ",\n".join("    " + json.dumps(r) for r in rows) + "\n  ]\n}\n"


def outputs() -> dict:
    rows, text = build()
    body = ",\n".join(f'    "{k}": {json.dumps(v)}' for k, v in text.items())
    return {"items_gear.json": dump_rows(rows), "loot_tables_gear.json": dump_rows(loot_tables(rows)),
            "text/en_gear.json": '{\n  "schema": 1,\n  "item": {\n' + body + "\n  }\n}\n"}


def main() -> int:
    check = "--check" in sys.argv[1:]
    stale = []
    for rel, content in outputs().items():
        p = B.DATA / rel
        old = p.read_text(encoding="utf-8-sig") if p.exists() else ""
        if check:
            if old != content:
                stale.append(rel)
        else:
            p.write_text(content, encoding="utf-8", newline="\n")
    rows, _ = build()
    if stale:
        print("gen_gear: stale or hand-edited: " + ", ".join(stale) + " (run: python tools\\items\\gen_gear.py)")
        return 1
    print(f"gen_gear OK: {len(rows)} gear definitions")
    return 0


if __name__ == "__main__":
    sys.exit(main())
