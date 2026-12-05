"""Art sets for creatures (Step 20): monsters (normal), monsters_elite, monsters_mutant, monsters_undead.
All lazy, group monsters_start. Keys: creature/<id>/<clip>_<dir> (animations; frames add _<n>) and
creature/<id>/corpse_<fresh|rotting|bones>. id is <species>, elite_<species>, mutant_<species> or undead_<species>.
Directions down, up, right (the runtime mirrors right for left)."""
from __future__ import annotations

import json
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

import numpy as np

from atlas import Anim, Frame
from canvas import TRANSPARENT, Canvas
from creatures import families as F
from creatures import humanoid as H
from creatures import render as CR
from palette import load_palette
from rig import raster as R

SPECIES_FILE = Path(__file__).resolve().parents[1] / "rig" / "defs" / "creature_species.json"
DIRS = ("down", "up", "right")
VARIANTS = ("normal", "elite", "mutant", "undead")
SAME_LAYOUT = False
SETS = [{"name": "monsters" if v == "normal" else f"monsters_{v}", "group": "monsters_start", "preload": False,
         "version": 1, "tint_slots": []} for v in VARIANTS]


def clips_of(sp: dict) -> dict[str, dict]:
    return H.clips_for(sp, load_palette()) if sp["rig"] == "humanoid" else F.clips_for(sp)


def species() -> list[dict]:
    return json.loads(SPECIES_FILE.read_text(encoding="utf-8-sig"))["species"]


def variants_of(sp: dict) -> list[str]:
    out = ["normal"]
    if sp["hostile"]:
        out.append("elite")
    if "mutant" in sp:
        out.append("mutant")
    if sp["undead"]:
        out.append("undead")
    return out


def art_id(sp: dict, variant: str) -> str:
    return sp["id"] if variant == "normal" else f"{variant}_{sp['id']}"


def size_class(sp: dict) -> str:
    w = sp["frame"][0]
    if sp["shadow"] <= 8:
        return "tiny"
    return "small" if w <= 24 else ("medium" if w <= 32 else "large")


def frame_origin(sp: dict) -> tuple[int, int]:
    w, h = sp["frame"]
    return w // 2, h - 2


def _anchors(sp: dict, d: str, ox: int, oy: int) -> dict:
    w, h = sp["frame"]
    top = {"blob": 8, "quadruped": sp["params"].get("h", 8) + sp["params"].get("leg", 4), "critter": 7, "bird": 8,
           "winged": 14, "arachnid": 11, "humanoid": 20, "wraith": 22}[sp["rig"]]
    cy = -min(oy, max(2, int(round(top * 0.5))))
    reach = min(w - ox - 1, w // 3)
    ay = {"down": (0, min(h - oy - 1, 1)), "up": (0, max(-oy, cy - 3)), "right": (reach, cy)}[d]
    return {"feet": (0, 0), "center": (0, cy), "attack_origin": ay}


PAD = 8
_FIT: dict[tuple[str, str, str], float] = {}


def _wide(sp: dict) -> R.Grid:
    w, h = sp["frame"]
    ox, oy = frame_origin(sp)
    return R.Grid(w + 2 * PAD, h + 2 * PAD, ox + PAD, oy + PAD)


def _scale(parts: list, k: float) -> list:
    if k >= 1.0:
        return parts
    out = []
    for kind, role, geo, fl in parts:
        geo = [(x * k, y * k) for x, y in geo] if kind == "poly" else tuple(v * k for v in geo)
        out.append((kind, role, geo, fl))
    return out


def _bounds(parts: list) -> tuple[float, float, float, float]:
    xs, ys = [], []
    for kind, _, g, _ in parts:
        if kind == "ell":
            xs += [g[0] - g[2], g[0] + g[2]]
            ys += [g[1] - g[3], g[1] + g[3]]
        elif kind == "cap":
            xs += [g[0] - g[4], g[0] + g[4], g[2] - g[5], g[2] + g[5]]
            ys += [g[1] - g[4], g[1] + g[4], g[3] - g[5], g[3] + g[5]]
        else:
            pts = g if kind == "poly" else ([g[:2], g[2:]] if kind == "line" else [g])
            xs += [q[0] for q in pts]
            ys += [q[1] for q in pts]
    return min(xs), max(xs), min(ys), max(ys)


def fit_scale(sp: dict, variant: str, d: str, pal) -> float:
    """One uniform scale per species x variant x direction so that every pose of every clip fits the frame
    (positions are handled by whole-pixel shifts, so only true size matters). Never jitters between frames."""
    key = (sp["id"], variant, d)
    if key not in _FIT:
        w, h = sp["frame"]
        wide = tall = 1.0
        for c in F.clips_for(sp).values():
            for p in c["poses"]:
                x0, x1, y0, y1 = _bounds(F.FAMILIES[sp["rig"]](sp, "right" if p["flat"] >= 0.6 and sp["rig"] in
                                                               ("quadruped", "critter", "bird") else d, p))
                wide, tall = max(wide, x1 - x0), max(tall, y1 - y0)
        margin = 3.0 if variant == "normal" else 3.5
        k = max(0.6, min(1.0, (w - margin) / wide, (h - margin + 1) / tall))
        k = int(k * 50) / 50.0
        _FIT[key] = k
    return _FIT[key]


def draw_frame(sp: dict, variant: str, d: str, pose: dict, fi: int, pal):
    """The final frame: rendered on a padded grid, then moved by whole pixels into the species' frame."""
    if sp["rig"] == "humanoid":
        return H.draw(sp, variant, d, pose if "rig" in pose else {"rig": "idle", "f": 0}, fi, pal), 0
    w, h = sp["frame"]
    ox, oy = frame_origin(sp)
    cv, mask = _raw(sp, variant, _wide(sp), d, pose, fi, pal, fit_scale(sp, variant, d, pal))
    ys, xs = np.nonzero(cv.mask())
    # the box that must be inside the frame (the outline row under the feet may fall off)
    x0, x1, y0, y1 = int(xs.min()) - PAD, int(xs.max()) - PAD, int(ys.min()) - PAD, int(ys.max()) - PAD
    dx = -x0 if x0 < 0 else (min(0, w - 1 - x1) if x1 > w - 1 else 0)
    dy = -y0 if y0 < 0 else (min(0, h - y1) if y1 > h else 0)
    out = Canvas.new(w, h)
    src = cv.px[PAD - dy:PAD - dy + h, PAD - dx:PAD - dx + w]
    out.px[:src.shape[0], :src.shape[1]] = src
    lost = int(cv.mask().sum()) - int(out.mask().sum())
    return out, lost


def _raw(sp: dict, variant: str, grid: R.Grid, d: str, pose: dict, fi: int, pal, k: float):
    if pose["flat"] >= 0.6 and sp["rig"] in ("quadruped", "critter", "bird"):
        d = "right"                                       # the collapsed body lies on its side in every direction
    parts = F.FAMILIES[sp["rig"]](sp, d, pose)
    ramps = dict(sp["ramps"])
    if variant in ("elite", "mutant"):
        ramps.update(sp[variant])
        parts = parts + accent(sp, variant, d, parts)
    if variant == "undead" and not sp.get("undead_native"):
        for role in list(ramps) + ["belly", "dark", "skin", "beak", "mark", "leg", "wing", "comb"]:
            if role in CR.UNDEAD_RAMP:
                ramps[role] = CR.UNDEAD_RAMP[role]
        ramps["eye"] = "ghost_blue"
        parts = CR.parts_for_undead(parts, 0)
    elif variant == "undead":
        ramps["eye"] = "necro_green"
    cv, mask, eyes = CR.render(grid, _scale(parts, k), ramps, pal)
    if variant == "undead":
        big = sp["frame"][0] >= 24 and not sp.get("undead_native")
        anchor = (grid.ox, grid.oy - (8 if big else 4))
        if not sp.get("undead_native"):
          CR.tear(cv, mask, anchor, [(-grid.w, -3), (grid.w // 5, -grid.h)] + ([(-3, -grid.h), (grid.w, 1)] if big else []))
        if pose["eyes"]:
            CR.glow_eyes(cv, eyes, pal, "necro_green" if sp.get("undead_native") else "ghost_blue", fi % 2 == 0)
    stray = R.orphans(cv.mask())
    cv.px[stray] = TRANSPARENT
    return cv, cv.mask()


def accent(sp: dict, variant: str, d: str, parts: list) -> list:
    """Elite: two spikes on the topmost body part. Mutant: a lopsided growth. Readable at 1x by silhouette."""
    body = [p for p in parts if p[1] == "body" and p[0] in ("ell", "cap", "poly") and not p[3].get("d")]
    if not body:
        return []

    def bounds(p):
        kind, _, g, _ = p
        if kind == "ell":
            return g[0] - g[2], g[0] + g[2], g[1] - g[3]
        if kind == "cap":
            return min(g[0] - g[4], g[2] - g[5]), max(g[0] + g[4], g[2] + g[5]), min(g[1] - g[4], g[3] - g[5])
        return min(q[0] for q in g), max(q[0] for q in g), min(q[1] for q in g)

    big = max(body, key=lambda p: (bounds(p)[1] - bounds(p)[0]))
    x0, x1, top = bounds(big)
    cx, half = (x0 + x1) / 2, max(2.0, (x1 - x0) / 4)
    k = 1.0 if sp["frame"][0] <= 16 else 1.6
    if variant == "elite":
        return [("poly", "beak", [(cx + s * half - 1.2 * k, top + 1.5), (cx + s * half - 0.3, top - 2.4 * k),
                                  (cx + s * half + 1.2 * k, top + 1.5)], {}) for s in (-1, 1)]
    return [("ell", "mark", (cx - half, top + 0.6, 1.9 * k, 1.7 * k), {"edge": True}),
            ("px", "eye", (cx - half - 0.4, top + 0.2), {"d": True, "t": 3})]


def _checked(sp: dict, variant: str, d: str, pose: dict, fi: int, pal) -> Canvas:
    cv, lost = draw_frame(sp, variant, d, pose, fi, pal)
    if lost > sp["frame"][0]:                          # more than the outline row under the feet
        raise ValueError(f"{art_id(sp, variant)} ({d} frame {fi}): {lost} pixels outside the frame")
    return cv


def _job(job: tuple) -> tuple[list[Frame], list[Anim]]:
    sp, variant, seed = job
    return build_variant(sp, variant, load_palette(), seed)


def build_variant(sp: dict, variant: str, pal, corpse_seed: int) -> tuple[list[Frame], list[Anim]]:
    w, h = sp["frame"]
    ox, oy = frame_origin(sp)
    grid = R.Grid(w, h, ox, oy)
    aid = art_id(sp, variant)
    frames: list[Frame] = []
    anims: list[Anim] = []
    clips = clips_of(sp)
    death_last = None
    for clip, c in sorted(clips.items()):
        for d in DIRS:
            keys = []
            for i, pose in enumerate(c["poses"]):
                cv = _checked(sp, variant, d, pose, i, pal)
                key = f"creature/{aid}/{clip}_{d}_{i}"
                frames.append(Frame(key, cv, ox, oy, _anchors(sp, d, ox, oy)))
                keys.append(key)
                if clip == "death" and d == "down" and i == len(c["poses"]) - 1:
                    death_last = cv
            anims.append(Anim(f"creature/{aid}/{clip}_{d}", keys, c["fps"], c["loop"], c["hit"], c["events"]))
    if variant == "undead" or "rise" in sp.get("also", []):
        for d in DIRS:
            stand = draw_frame(sp, variant, d, F.base_pose(), 0, pal)[0]
            ys = np.nonzero(stand.mask().any(axis=1))[0]
            tall = oy - int(ys[0]) + 1
            keys = []
            for i, frac in enumerate((0.85, 0.65, 0.45, 0.2, 0.0)):
                cv = CR.rise_frame(stand, oy, int(round(tall * frac)), pal)
                key = f"creature/{aid}/rise_{d}_{i}"
                frames.append(Frame(key, cv, ox, oy, _anchors(sp, d, ox, oy)))
                keys.append(key)
            anims.append(Anim(f"creature/{aid}/rise_{d}", keys, 8, False))
    rng = np.random.Generator(np.random.PCG64(corpse_seed))
    for stage, cv in (("fresh", death_last), ("rotting", CR.rot_frame(death_last, pal, rng)),
                      ("bones", CR.bone_pile(grid, size_class(sp), pal))):
        frames.append(Frame(f"creature/{aid}/corpse_{stage}", cv, ox, oy))
    return frames, anims


def build_sets(global_seed: int, pal, seed_fn) -> list[dict]:
    """Species x variant jobs run in parallel processes; results are collected in job order (deterministic)."""
    jobs = [(sp, v, seed_fn(f"creature/{art_id(sp, v)}/corpse")) for v in VARIANTS
            for sp in sorted(species(), key=lambda s: s["id"]) if v in variants_of(sp)]
    with ProcessPoolExecutor() as pool:
        results = list(pool.map(_job, jobs))
    out = []
    for meta, variant in zip(SETS, VARIANTS):
        frames: list[Frame] = []
        anims: list[Anim] = []
        info = {}
        for (sp, v, _), (f, a) in zip(jobs, results):
            if v != variant:
                continue
            frames += f
            anims += a
            clips = sorted(clips_of(sp)) + (["rise"] if f"creature/{art_id(sp, variant)}/rise_down" in {x.key for x in a} else [])
            info[art_id(sp, variant)] = {"frame": sp["frame"], "shadow": sp["shadow"], "size": size_class(sp),
                                         "rig": sp["rig"], "clips": sorted(clips), "directions": list(DIRS)}
        out.append({"set": meta, "frames": frames, "anims": anims, "extra": {"creatures": info}})
    return out


def previews(built, pal, out: Path) -> None:
    from creatures import previews as P
    P.write(built, out / "previews" / "monsters")
