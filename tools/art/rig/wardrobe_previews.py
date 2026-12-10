"""wardrobe_previews.py - townspeople previews (Step 44 B), written with the hero build (for eyes only).

    tools/out/previews/npc/class_tier.png      4x: 10 classes x 5 prosperity tiers (man, woman, elder)
    tools/out/previews/npc/crowd_<culture>.png 4x: 24 people of one culture
    tools/out/previews/npc/crowd_1x.png        1x: the legibility check
    tools/out/previews/npc/<class>_<clip>.gif  idle, walk and attack
    tools/out/npc_layer_coverage.md            layers per look, and any look that names a missing layer
`dress_person` is the Python twin of npc_look_for (scripts/scr_npc_presence): keep the two the same.
"""
from __future__ import annotations

import json
from pathlib import Path

import numpy as np
from PIL import Image

from palette import ROOT
from preview import anim_gif
from rig.look import compose, rig_file_doc
from rig.previews import _grid_sheet, hex_rgb, load_appearance

DATA = ROOT / "datafiles" / "data"
CULTURES = ("imperial", "peasant", "frontier", "outlaw")


def dress_person(w: dict, ap: dict, n: dict, tier: int, culture: str) -> tuple[list[str], dict]:
    """n = {cls, job, sex, body, app[8]} like an NPC record."""
    row = w["classes"][n["cls"]][max(1, min(5, tier)) - 1]
    app = n["app"]
    garment = f"outfit_wear_{row['garment'][n['sex']]}_{w['bodies'][n['body']]}"
    sex = "male" if n["sex"] == 0 else "female"
    styles = [h["layer"] for h in ap["hair_styles"] if h["sex"] == sex]
    layers = ["body", garment, garment + "_trim", styles[app[1] % len(styles)]]
    tints = {"skin": hex_rgb(ap["skins"][app[0] % len(ap["skins"])]["hex"]),
             "hair": hex_rgb(ap["hair_colours"][app[2] % len(ap["hair_colours"])]["hex"]),
             "dye_a": hex_rgb(row["a"][app[5] % len(row["a"])]),
             "dye_b": hex_rgb(row["b"][app[6] % len(row["b"])])}
    if n["sex"] == 0:
        beard = w["beards"][(app[3] + app[1] * 4) % len(w["beards"])]
        if beard:
            layers.append(beard)
    job = w["jobs"].get(n["job"])
    cul = w["cultures"].get(culture)
    if cul and cul["min_tier"] <= tier <= cul["max_tier"] and app[6] % cul["every"] == 0:
        covered = job is not None and job["layer"] in ("outfit_npc_surcoat", "outfit_npc_apron")
        if not (covered and cul["layer"] == "outfit_npc_tabard"):
            layers.append(cul["layer"])
            tints[cul["layer"]] = hex_rgb(cul["colours"][app[5] % len(cul["colours"])])
    if job and job["layer"]:
        layers.append(job["layer"])
        tints[job["layer"]] = hex_rgb(job["colour"] or w["guard_colours"].get(culture, "#d8d2c0"))
    if row["head"] and (row["head_always"] or app[7] > 0):
        layers.append(row["head"])
        tints[row["head"]] = tints["dye_a"] if row["head"] != "headgear_great_helm" else (200, 204, 216)
    hand = (job or {}).get("hand") or row["hand"]                       # Step 51b: a job tool replaces the class's
    if hand:
        layers.append(hand)
        tints[hand] = (190, 196, 208) if "bow" not in hand and "staff" not in hand and "axe" not in hand else (150, 112, 70)
    return layers, tints


def _person(rng, w: dict, classes: list[dict], ap: dict) -> dict:
    cls = classes[int(rng.integers(len(classes)))]
    jobs = cls["preferred_jobs"]
    sex = int(rng.integers(2))
    age = 18 + int(rng.random() ** 1.4 * 58)
    return {"cls": cls["id"], "job": jobs[int(rng.integers(len(jobs)))], "sex": sex,
            "body": 2 if age >= 58 else int(rng.integers(2)),
            "app": [int(rng.integers(len(ap["skins"]))), int(rng.integers(32)),
                    4 + int(rng.integers(2)) if age >= 60 else int(rng.integers(4)), int(rng.integers(4)) if sex == 0 else 0,
                    int(rng.integers(2)), int(rng.integers(7)), int(rng.integers(7)),
                    1 + int(rng.integers(2)) if rng.random() < 0.3 else 0]}


def wardrobe_previews(rig, clips, layers, R, pal, out: Path) -> None:
    path = DATA / "wardrobe.json"
    if not path.exists():
        return
    w = json.loads(path.read_text(encoding="utf-8-sig"))
    classes = json.loads((DATA / "npc_classes.json").read_text(encoding="utf-8-sig"))["rows"]
    ap = load_appearance()
    doc = rig_file_doc(rig, clips, layers, R, "body")
    sub = out / "previews" / "npc"
    sub.mkdir(parents=True, exist_ok=True)
    known = set(doc["layers"])
    missing: set[str] = set()

    def frame(lk, clip="idle", d="down", f=0):
        missing.update(x for x in lk[0] if x not in known)
        return compose(R, doc, lk[0], lk[1], clip, d, f, pal)

    rows = []
    stats = []
    for c in classes:
        cells = []
        for tier in range(1, 6):
            for sex, body, app in ((0, 1, [1, 0, 1, 3, 0, 0, 1, 0]), (1, 0, [0, 1, 2, 0, 0, 1, 0, 0]),
                                   (0, 2, [2, 3, 5, 2, 0, 2, 0, 1])):
                n = {"cls": c["id"], "job": c["preferred_jobs"][0], "sex": sex, "body": body, "app": app}
                lk = dress_person(w, ap, n, tier, "imperial")
                stats.append(len(lk[0]))
                cells.append(frame(lk))
        rows.append((c["id"], cells))
    _grid_sheet(rows, "class x prosperity tier 1..5 (three people per tier: man, woman, elder)", sub / "class_tier.png", s=4)

    rng = np.random.Generator(np.random.PCG64(44))
    small = []
    for culture in CULTURES:
        rows = []
        people = []
        for i in range(24):
            n = _person(rng, w, classes, ap)
            people.append(dress_person(w, ap, n, 2 + i % 3, culture))
        for r, d in enumerate(("down", "down", "right")):
            rows.append((f"{culture} {d}", [frame(lk, "idle", d) for lk in people[r * 8:r * 8 + 8]]))
        _grid_sheet(rows, f"crowd: {culture}", sub / f"crowd_{culture}.png", s=4)
        small.append([frame(lk) for lk in people])
    sheet = Image.new("RGBA", (24 * 18, 4 * 28), (74, 92, 56, 255))
    for y, line in enumerate(small):
        for x, a in enumerate(line):
            im = Image.fromarray(a)
            sheet.alpha_composite(im, (x * 18 + 1, y * 28 + 2))
    sheet.save(sub / "crowd_1x.png")

    show = {"knight": 3, "ranger": 3, "mage": 3, "blacksmith": 2}
    for cid, tier in show.items():
        n = {"cls": cid, "job": "guard" if cid == "knight" else "smith" if cid == "blacksmith" else "adventurer",
             "sex": 0, "body": 1, "app": [1, 0, 1, 3, 0, 0, 1, 0]}
        lk = dress_person(w, ap, n, tier, "imperial")
        for clip in ("idle", "walk", "attack_ranged" if cid == "ranger" else "cast" if cid == "mage" else "attack_melee"):
            for d in ("down", "right"):
                k = clips[clip].frames
                anim_gif([frame(lk, clip, d, f) for f in range(k)], clips[clip].fps, sub / f"{cid}_{clip}_{d}.gif",
                         [(rig.ox, rig.oy)] * k)

    mine = sorted(i for i, v in doc["layers"].items() if v["set"] == "npc_wardrobe")
    lines = ["# NPC layer coverage", "", f"- wardrobe layers: {len(mine)}",
             f"- looks sampled: {len(stats)}; layers per look {min(stats)}..{max(stats)} (draw calls per person)",
             f"- looks naming a missing layer: {', '.join(sorted(missing)) if missing else 'none'}", "",
             "## Distinct looks per class (garment, culture trim, job overlay over tiers 1-5; needs >= 12)", "",
             "| class | looks |", "|---|---|"]
    for c in classes:
        seen = set()
        for tier in range(1, 6):
            for culture in CULTURES:
                for job in c["preferred_jobs"]:
                    for sex in (0, 1):
                        n = {"cls": c["id"], "job": job, "sex": sex, "body": 0, "app": [0, 0, 0, 0, 0, 0, 0, 0]}
                        lk = dress_person(w, ap, n, tier, culture)
                        missing.update(x for x in lk[0] if x not in known)
                        seen.add(tuple(sorted((x, lk[1].get(x)) for x in lk[0] if x.startswith(("outfit_", "headgear_")))
                                       ) + (lk[1]["dye_a"], lk[1]["dye_b"]))
        lines.append(f"| {c['id']} | {len(seen)} |")
    (out / "npc_layer_coverage.md").write_text("\n".join(lines) + "\n", encoding="utf-8", newline="\n")
