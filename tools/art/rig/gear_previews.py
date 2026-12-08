"""gear_previews.py - visible-equipment previews (Step 33 B), written with the hero build (for eyes only).

    tools/out/gear_visual_matrix.png   2x: every outfit x tier; full loadouts x tier; headgear, cloaks, weapons
    tools/out/previews/gear/sets_4dir.png     4x: sample loadouts in all four directions
    tools/out/previews/gear/<n>_<clip>_<dir>.gif   walk + attack with three loadouts (4x)
`dress` is the Python twin of gear_visual_compose (scripts/scr_gear_visuals): keep the two the same.
"""
from __future__ import annotations

import json
from pathlib import Path

from palette import ROOT
from preview import anim_gif
from rig.look import compose, rig_file_doc
from rig.previews import _grid_sheet, default_look, hex_rgb, load_appearance

DATA = ROOT / "datafiles" / "data"
KEEP = ("main_hand_fishing_rod", "main_hand_pick", "outfit_shackles")
STYLE_SLOT = {"headgear": "headgear_", "cloak": "cloak_", "main_hand": "main_hand_", "off_hand": "off_hand_"}


def load_items() -> dict[str, dict]:
    out = {}
    for name in ("items.json", "items_gear.json"):
        for r in json.loads((DATA / name).read_text(encoding="utf-8-sig"))["rows"]:
            out[r["id"]] = r
    return out


def dress(base_layers: list[str], base_tints: dict, worn: list[dict]) -> tuple[list[str], dict]:
    """worn = item rows with `visual`. Returns the dressed layers and tints; the base look is not changed."""
    layers, tints = list(base_layers), dict(base_tints)
    two_handed = any(r.get("slot") == "main_hand" and r.get("weapon", {}).get("hands") == 2 for r in worn)
    off_worn = any(r.get("slot") == "off_hand" for r in worn)

    def drop(prefix: str) -> None:
        layers[:] = [x for x in layers if not x.startswith(prefix) or x in KEEP]

    if two_handed and not off_worn:
        drop("off_hand_")
    for r in worn:
        v = r.get("visual")
        if not v:
            continue
        lid = f"{v['layer']}_{v['style']}"
        a, b, c = (hex_rgb(v[k]) for k in ("tint_primary", "tint_secondary", "tint_accent"))
        slot = r["slot"]
        if slot == "chest":
            drop("outfit_robe")
            drop("outfit_start_")
            drop("outfit_wear_")
            layers += [lid, lid + "_trim"]
            tints[lid], tints[lid + "_trim"] = a, b
        elif slot in ("legs", "boots", "gloves"):
            layers.append(lid)
            tints[lid] = b if slot == "legs" else c
        else:
            drop(STYLE_SLOT[v["layer"]])
            layers.append(lid)
            tints[lid] = a
    return layers, tints


def gear_previews(rig, clips, layers, R, pal, out: Path) -> None:
    doc = rig_file_doc(rig, clips, layers, R, "body")
    items = load_items()
    base, tints = default_look(load_appearance())
    mats = [r["material"] for r in json.loads((DATA / "gear_tiers.json").read_text(encoding="utf-8-sig"))["rows"]]
    sub = out / "previews" / "gear"
    sub.mkdir(parents=True, exist_ok=True)

    def look(ids: list[str]):
        return dress(base, tints, [items[i] for i in ids if i in items])

    def frame(lk, clip="idle", d="down", f=0):
        return compose(R, doc, lk[0], lk[1], clip, d, f, pal)

    tables = json.loads((ROOT / "tools" / "items" / "gear_tables.json").read_text(encoding="utf-8-sig"))["visual"]
    rows = []
    # every outfit shape in every tier colour
    for cls in ("cloth", "leather", "mail", "plate"):
        for shape in ("light", "medium", "ornate"):
            cells = []
            for i in range(10):
                row = {"slot": "chest", "visual": {"layer": "outfit", "style": f"{cls}_{shape}",
                       "tint_primary": tables["primary"][i], "tint_secondary": tables["secondary"][i],
                       "tint_accent": tables["accent"][i]}}
                cells.append(frame(dress(base, tints, [row])))
            rows.append((f"outfit {cls}_{shape}", cells))
    # full loadouts from the real items of each tier
    kits = {"cloth": ["hood", "robe", "breeches", "slippers", "wraps", "shroud", "stave"],
            "leather": ["cap", "jerkin", "leggings", "boots", "gloves", "shroud", "dagger", "grimoire"],
            "mail": ["coif", "hauberk", "chausses", "treads", "mittens", "sword", "shield"],
            "plate": ["helm", "cuirass", "greaves", "sabatons", "gauntlets", "shroud", "scythe"]}
    for cls, parts in kits.items():
        cells = []
        for m in mats:
            ids = [f"{m}_{p}" for p in parts]
            cells.append(frame(look(ids)) if ids[1] in items else frame(look([])))
        rows.append((f"full {cls} T1..T10", cells))
    for tmpl in ("stave", "scepter", "dagger", "scythe", "sword", "mace", "bow", "grimoire", "shield"):
        rows.append((tmpl, [frame(look([f"{m}_{tmpl}"])) for m in mats]))
    _grid_sheet(rows, "gear by tier (columns T1..T10), facing down, 2x. A bare robe = that tier has no such item",
                out / "gear_visual_matrix.png", s=2)

    samples = {
        "necro": ["leather_jerkin", "linen_hood", "ragged_cloak", "bone_staff"],
        "bone": ["bone_robe", "bone_hood", "bone_shroud", "bone_scythe", "bone_wraps", "bone_slippers"],
        "voidmage": ["voidglass_robe", "voidglass_hood", "voidglass_shroud", "voidglass_stave"],
        "guard": ["iron_coif", "iron_hauberk", "iron_mace", "iron_shield"],
        "knight": ["steel_helm", "steel_cuirass", "steel_greaves", "steel_gauntlets", "iron_sword", "steel_shield",
                   "steel_shroud"],
        "inquisitor": ["darksteel_helm", "darksteel_cuirass", "darksteel_gauntlets", "darksteel_sabatons",
                       "darksteel_mace", "darksteel_shroud"],
        "rogue": ["leather_cap", "leather_jerkin", "leather_boots", "steel_dagger", "tattered_grimoire"],
        "crown": ["penitents_cuirass", "pale_sovereigns_crown", "the_last_harvest", "shroud_of_the_ninth_bell"],
        "archer": ["rag_cap", "rag_jerkin", "hunting_bow"],
        "lich": ["voidglass_robe", "voidglass_scepter", "hollow_psalter", "bone_focus"],
    }
    rows = []
    for name, ids in samples.items():
        lk = look(ids)
        cells = [frame(lk, "idle", d) for d in rig.all_directions]
        cells += [frame(lk, "walk", d, 1) for d in rig.all_directions]
        cells += [frame(lk, "attack_melee", d, 2) for d in rig.all_directions]
        cells += [frame(lk, "dodge_roll", d, 1) for d in rig.all_directions]
        rows.append((name, cells))
    _grid_sheet(rows, "idle | walk f1 | attack f2 | dodge f1, each down up right left", sub / "sets_4dir.png", s=4)

    for name in ("necro", "knight", "bone"):
        lk = look(samples[name])
        for clip in ("walk", "attack_melee"):
            for d in rig.all_directions:
                n = clips[clip].frames
                anim_gif([frame(lk, clip, d, f) for f in range(n)], clips[clip].fps,
                         sub / f"{name}_{clip}_{d}.gif", [(rig.ox, rig.oy)] * n)
