"""tile_checks.py — validators for the manifest `tiles` slot (Step 07). Called by build.py (before anything is
written), by validate.py (check_all `art`) and on its own (check_all `art-tiles`).

Usage (PowerShell, any folder):
    python tools\\art\\tile_checks.py          check every terrain/nature manifest in datafiles/art
Checks (terrain): the 8 metadata fields present and typed, weights, mask_to_tile (256 entries, 47 distinct values,
equal to blob47), blend_priority, every base/edge/foam key present with the right frame count, base tiles opaque,
blob-47 completeness (47 distinct overlay shapes per terrain), border consistency between every pair of compatible
masks, seamless base variants (identical border ring + wrap test). (nature): prop metadata typed, states present.
(structures, Step 09): prop / floor metadata typed, frames present, wall pieces 16x16, floors opaque, door sets.
Across sets: season atlases have identical keys, rects and metadata.
Summary line: `tile checks: N manifests, E errors`.
"""
from __future__ import annotations

import json
import sys
from pathlib import Path

import numpy as np
from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parent))
import blob47  # noqa: E402
import terrain_defs as TD  # noqa: E402

FIELDS = {  # the 8 metadata fields (Step 07 req 7): name -> (types, check)
    "terrain_id": (str, None),
    "solid": (bool, None),
    "move_cost": ((int, float), lambda v: v > 0),
    "flammable": ((int, float), lambda v: 0 <= v <= 1),
    "footstep": (str, lambda v: v in TD.FOOTSTEPS),
    "harvestable": (str, lambda v: v in TD.HARVEST_TAGS),
    "water_depth": (int, lambda v: v in (0, 1, 2)),
    "buildable": (bool, None),
}
PROP_FIELDS = {
    "family": (str, None), "footprint": (list, lambda v: len(v) == 2 and all(isinstance(i, int) and i >= 1 for i in v)),
    "solid": (bool, None), "sway": (bool, None), "harvestable": (str, lambda v: v in TD.HARVEST_TAGS),
    "flammable": ((int, float), lambda v: 0 <= v <= 1), "season": (str, lambda v: v in ("none", "grass", "foliage", "evergreen")),
    "states": (list, lambda v: len(v) >= 1 and all(isinstance(s, str) for s in v)), "above": (bool, None),
    "frames": (int, lambda v: v >= 1), "fps": ((int, float), lambda v: v >= 0),
}
WRAP_FACTOR = 1.25
WRAP_EPS = 4.0


def _typed(where: str, rec: dict, spec: dict, rep) -> None:
    for name, (types, ok) in spec.items():
        if name not in rec:
            rep.error(where, f"metadata field '{name}' missing")
            continue
        v = rec[name]
        if isinstance(v, bool) and types is not bool and bool not in (types if isinstance(types, tuple) else (types,)):
            rep.error(where, f"'{name}' must be {types}, got bool")
            continue
        if not isinstance(v, types):
            rep.error(where, f"'{name}' has type {type(v).__name__}")
            continue
        if ok is not None and not ok(v):
            rep.error(where, f"'{name}' value {v!r} out of range")


def frame_lookup(doc: dict, arrays: list[np.ndarray]) -> dict[str, np.ndarray]:
    out = {}
    for f in doc.get("frames") or []:
        pg = f.get("page", 0)
        if not isinstance(pg, int) or pg >= len(arrays):
            continue
        a = arrays[pg]
        x, y, w, h = f["x"], f["y"], f["w"], f["h"]
        if y + h <= a.shape[0] and x + w <= a.shape[1]:
            out[f["key"]] = a[y:y + h, x:x + w]
    return out


def _lum(rgba: np.ndarray) -> np.ndarray:
    c = rgba[:, :, :3].astype(np.float64)
    return 0.299 * c[:, :, 0] + 0.587 * c[:, :, 1] + 0.114 * c[:, :, 2]


def wrap_steps(tile: np.ndarray) -> tuple[list[float], list[float]]:
    """Per axis (x, y): the step across the wrap (col 15 -> col 0 / row 15 -> row 0) and the worst step between two
    neighbouring columns / rows inside the tile (mean |luminance difference| along the line)."""
    L = _lum(tile)
    seams, inner = [], []
    for A in (L, L.T):
        seams.append(float(np.abs(A[:, 15] - A[:, 0]).mean()))
        inner.append(float(np.abs(np.diff(A, axis=1)).mean(axis=0).max()))
    return seams, inner


def wrap_errors(variants: list[np.ndarray]) -> list[str]:
    """Wrap test of one terrain frame: the variants share their border ring, so they share the wrap seam; it must be
    no worse than WRAP_FACTOR x the worst interior step of any variant (+ WRAP_EPS). Dithered noise steps a lot
    everywhere; a broken seam steps more than anything inside."""
    errs = []
    worst = [0.0, 0.0]
    for a in variants:
        _, inner = wrap_steps(a)
        worst = [max(worst[i], inner[i]) for i in range(2)]
    for v, a in enumerate(variants):
        seams, _ = wrap_steps(a)
        for i, axis in enumerate(("x", "y")):
            lim = WRAP_FACTOR * worst[i] + WRAP_EPS
            if seams[i] > lim:
                errs.append(f"variant {v}: wrap seam ({axis}) {seams[i]:.1f} > limit {lim:.1f}")
    return errs


def ring_mask() -> np.ndarray:
    m = np.zeros((16, 16), dtype=bool)
    m[0, :] = m[-1, :] = m[:, 0] = m[:, -1] = True
    return m


def check_terrain(doc: dict, where: str, rep, arrays: list[np.ndarray], deep: bool = True) -> None:
    tiles = doc["tiles"]
    for k in ("season", "mask_to_tile", "tile_masks", "blend_priority", "keys", "foam", "terrains"):
        if k not in tiles:
            rep.error(where, f"tiles.{k} missing")
            return
    m2t = tiles["mask_to_tile"]
    if not (isinstance(m2t, list) and len(m2t) == 256 and all(isinstance(i, int) for i in m2t)):
        rep.error(where, "tiles.mask_to_tile must be 256 integers")
    else:
        if len(set(m2t)) != 47:
            rep.error(where, f"tiles.mask_to_tile has {len(set(m2t))} distinct values (expected 47)")
        if m2t != blob47.mask_to_tile():
            rep.error(where, "tiles.mask_to_tile differs from blob47.mask_to_tile()")
    if tiles["tile_masks"] != blob47.tile_masks():
        rep.error(where, "tiles.tile_masks differs from blob47.tile_masks()")
    terr = tiles["terrains"]
    prio = tiles["blend_priority"]
    if sorted(prio) != sorted(terr):
        rep.error(where, "blend_priority must list every terrain exactly once")
    fr = frame_lookup(doc, arrays)
    keys = tiles["keys"]
    shapes_cache: dict[str, list[np.ndarray]] = {}
    for tid, rec in terr.items():
        tw = f"{where} :: terrain {tid}"
        _typed(tw, rec, FIELDS, rep)
        if rec.get("terrain_id") != tid:
            rep.error(tw, "terrain_id must equal its key")
        if isinstance(prio, list) and tid in prio and rec.get("priority") != prio.index(tid):
            rep.error(tw, "priority differs from its blend_priority index")
        w = rec.get("weights")
        nv = rec.get("variants")
        if not (isinstance(nv, int) and 6 <= nv <= 8):
            rep.error(tw, f"variants {nv!r} must be 6..8")
            continue
        if not (isinstance(w, list) and len(w) == nv and abs(sum(w) - 1.0) < 1e-6 and all(x > 0 for x in w)):
            rep.error(tw, "weights must be one positive weight per variant, summing to 1")
        nf = rec.get("frames")
        if nf not in (1, 4) or (nf == 4) != (isinstance(rec.get("fps"), (int, float)) and rec.get("fps", 0) > 0):
            rep.error(tw, f"frames {nf!r} / fps {rec.get('fps')!r} (static: 1 frame fps 0; animated: 4 frames, fps > 0)")
            continue
        fsuf = [f"_f{k}" for k in range(nf)] if nf > 1 else [""]
        # base variants
        ring = ring_mask()
        for k, suf in enumerate(fsuf):
            ref = None
            vlist: list[np.ndarray] = []
            for v in range(nv):
                key = f"tile/{tid}/base_{v}{suf}"
                a = fr.get(key)
                if a is None:
                    rep.error(tw, f"missing frame {key}")
                    continue
                if a.shape[:2] != (16, 16) or not (a[:, :, 3] == 255).all():
                    rep.error(tw, f"{key}: base tiles must be 16x16 and fully opaque")
                    continue
                if not deep:
                    continue
                vlist.append(a)
                if ref is None:
                    ref = a
                elif not np.array_equal(a[ring], ref[ring]):
                    rep.error(tw, f"{key}: border ring differs from base_0{suf} (variants would not tile seamlessly)")
            for e in wrap_errors(vlist):
                rep.error(tw, f"base{suf}: {e}")
        # overlays
        shapes = []
        for t in range(47):
            for k, suf in enumerate(fsuf):
                key = f"tile/{tid}/edge_{t}{suf}"
                a = fr.get(key)
                if a is None:
                    rep.error(tw, f"missing frame {key}")
                    continue
                if k == 0:
                    shapes.append(a[:, :, 3] == 255)
                elif deep and len(shapes) == t + 1 and not np.array_equal(a[:, :, 3] == 255, shapes[t]):
                    rep.error(tw, f"{key}: animated overlay frames must share one shape")
        if len(shapes) == 47 and deep:
            if shapes[0].any():
                rep.error(tw, "edge_0 (mask 0) must be empty")
            for e in blob47.completeness_errors(shapes):
                rep.error(tw, f"blob-47: {e}")
            for e in blob47.border_report(shapes, limit=5):
                rep.error(tw, f"border: {e}")
        shapes_cache[tid] = shapes
    # foam
    fo = tiles["foam"]
    if fo.get("on") not in terr or any(n not in terr for n in fo.get("neighbours", [])):
        rep.error(where, "tiles.foam names an unknown terrain")
    foam_shapes = []
    for t in range(47):
        for k in range(int(fo.get("frames", 4))):
            key = keys["foam"].replace("{t}", str(t)).replace("{f}", str(k))
            a = fr.get(key)
            if a is None:
                rep.error(where, f"missing foam frame {key}")
            elif k == 0:
                foam_shapes.append(a[:, :, 3] == 255)
    if deep and len(foam_shapes) == 47:
        for e in blob47.completeness_errors(foam_shapes):
            rep.error(where, f"foam blob-47: {e}")


def check_nature(doc: dict, where: str, rep, arrays: list[np.ndarray]) -> None:
    props = doc["tiles"].get("props")
    if not isinstance(props, dict) or not props:
        rep.error(where, "tiles.props missing or empty")
        return
    keys = {f["key"] for f in doc.get("frames") or []}
    for pid, rec in props.items():
        pw = f"{where} :: prop {pid}"
        _typed(pw, rec, PROP_FIELDS, rep)
        for st in rec.get("states") or []:
            if rec.get("frames", 1) > 1:
                missing = [f"prop/{pid}/{st}_{k}" for k in range(rec["frames"]) if f"prop/{pid}/{st}_{k}" not in keys]
            else:
                missing = [f"prop/{pid}/{st}"] if f"prop/{pid}/{st}" not in keys else []
            for m in missing:
                rep.error(pw, f"missing frame {m}")
        if rec.get("above") and f"prop/{pid}/above" not in keys:
            rep.error(pw, "above: true but prop/<id>/above is missing")
        if rec.get("above") and not (isinstance(rec.get("above_offset"), list) and len(rec["above_offset"]) == 2):
            rep.error(pw, "above_offset must be [dx, dy]")
        if not rec.get("above") and f"prop/{pid}/above" in keys:
            rep.error(pw, "has an above frame but above: false")
        if rec.get("frames", 1) == 1:
            for need in ("base", "depleted", "burnt"):
                if need not in (rec.get("states") or []):
                    rep.error(pw, f"state '{need}' missing (every prop family ships base, depleted and burnt)")


STRUCT_PROP_FIELDS = {
    "family": (str, None), "culture": (str, None),
    "footprint": (list, lambda v: len(v) == 2 and all(isinstance(i, int) and 1 <= i <= 8 for i in v)),
    "solid": (bool, None), "walkable": (bool, None), "flammable": ((int, float), lambda v: 0 <= v <= 1),
    "state": (str, lambda v: v in ("base", "ruin", "burnt")), "base_of": (str, None),
    "above": (bool, lambda v: v is False), "frames": (int, lambda v: v == 1),
}
STRUCT_FLOOR_FIELDS = {
    "variants": (int, lambda v: v >= 1), "weights": (list, None), "interior": (bool, None), "solid": (bool, None),
    "buildable": (bool, None), "move_cost": ((int, float), lambda v: v > 0),
    "footstep": (str, lambda v: v in TD.FOOTSTEPS + ["wood", "cloth"]),
    "flammable": ((int, float), lambda v: 0 <= v <= 1), "state": (str, lambda v: v in ("base", "ruin", "burnt")),
}


def check_structures(doc: dict, where: str, rep, arrays: list[np.ndarray]) -> None:
    """Step 09 structure kits / furniture / outdoor props: typed metadata, every frame present and the right size,
    state pieces point at their base, floor tiles opaque, door frame sets complete."""
    t = doc["tiles"]
    keys = {f["key"]: f for f in doc.get("frames") or []}
    props = t.get("props")
    if not isinstance(props, dict) or not props:
        rep.error(where, "tiles.props missing or empty")
        props = {}
    for pid, rec in sorted(props.items()):
        pw = f"{where} :: prop {pid}"
        _typed(pw, rec, STRUCT_PROP_FIELDS, rep)
        if f"prop/{pid}/base" not in keys:
            rep.error(pw, f"missing frame prop/{pid}/base")
        if rec.get("state") in ("ruin", "burnt") and rec.get("base_of") not in props:
            rep.error(pw, f"base_of '{rec.get('base_of')}' is not a prop of this set")
        if rec.get("family") in ("wall", "window"):
            f = keys.get(f"prop/{pid}/base")
            if f and (f["w"], f["h"], f["ox"], f["oy"]) != (16, 16, 8, 16):
                rep.error(pw, "wall pieces are full 16x16 cells with the origin at (8, 16)")
    floors = t.get("floors") or {}
    if not isinstance(floors, dict):
        rep.error(where, "tiles.floors must be an object")
        floors = {}
    look = frame_lookup(doc, arrays)
    for fid, rec in sorted(floors.items()):
        fw = f"{where} :: floor {fid}"
        _typed(fw, rec, STRUCT_FLOOR_FIELDS, rep)
        for v in range(int(rec.get("variants", 0) or 0)):
            k = f"tile/{fid}/base_{v}"
            if k not in keys:
                rep.error(fw, f"missing frame {k}")
            elif k in look and not (look[k][:, :, 3] == 255).all():
                rep.error(fw, f"{k} must be opaque")
    for did, rec in sorted((t.get("doors") or {}).items()):
        for st in rec.get("styles", []):
            for k in rec.get("frames", []):
                if f"structure/{did}/{st}_{k}" not in keys:
                    rep.error(f"{where} :: door {did}", f"missing frame structure/{did}/{st}_{k}")
    for rid, rec in sorted((t.get("roofs") or {}).items()):
        if not (isinstance(rec, dict) and isinstance(rec.get("ramp"), list) and len(rec["ramp"]) == 4):
            rep.error(f"{where} :: roof {rid}", "roof style needs a 4-colour ramp")


def check_tiles_doc(doc: dict, where: str, rep, arrays: list[np.ndarray], deep: bool = True) -> None:
    tiles = doc.get("tiles") or {}
    kind = tiles.get("kind")
    if kind is None:
        return
    if kind == "terrain":
        check_terrain(doc, where, rep, arrays, deep)
    elif kind == "nature":
        check_nature(doc, where, rep, arrays)
    elif kind == "structures":
        check_structures(doc, where, rep, arrays)
    else:
        rep.error(where, f"unknown tiles.kind '{kind}'")


def check_season_sets(docs: dict[str, dict], rep) -> None:
    """Season atlases of one kind: same seasons covered, identical keys + rects, identical metadata."""
    by_kind: dict[str, dict[str, dict]] = {}
    for name, doc in docs.items():
        t = doc.get("tiles") or {}
        if t.get("kind") in ("terrain", "nature"):
            by_kind.setdefault(t["kind"], {})[t.get("season", "?")] = doc
    for kind, seasons in sorted(by_kind.items()):
        missing = [s for s in TD.SEASONS if s not in seasons]
        if missing:
            rep.error(f"{kind} sets", f"season atlases missing: {missing}")
        ref_s = sorted(seasons)[0]
        ref = seasons[ref_s]

        def sig(d):
            return {(f["key"], f["page"], f["x"], f["y"], f["w"], f["h"]) for f in d["frames"]}

        def meta(d):
            t = dict(d["tiles"])
            t.pop("season", None)
            return json.dumps(t, sort_keys=True)
        for s, d in sorted(seasons.items()):
            if sig(d) != sig(ref):
                rep.error(f"{kind}_{s}", f"keys/layout differ from {kind}_{ref_s}")
            if meta(d) != meta(ref):
                rep.error(f"{kind}_{s}", f"tiles metadata differs from {kind}_{ref_s} (only 'season' may differ)")
            if [p["w"] for p in d["pages"]] != [p["w"] for p in ref["pages"]] or \
                    [p["h"] for p in d["pages"]] != [p["h"] for p in ref["pages"]]:
                rep.error(f"{kind}_{s}", "page sizes differ between season atlases")
            for f in d["frames"]:
                if f.get("variant_group") != "season" or f.get("variant") != s:
                    rep.error(f"{kind}_{s} :: {f['key']}", "every frame must be variant_group 'season' with its season")
                    break
            if (d.get("variant_groups") or {}).get("season") != TD.SEASONS:
                rep.error(f"{kind}_{s}", f"variant_groups.season must be {TD.SEASONS}")


def main() -> int:
    from palette import ROOT
    from validate import Report
    rep = Report()
    for e in TD.check_config():
        rep.error("terrain_defs.py", e)
    art = ROOT / "datafiles" / "art"
    docs = {}
    for m in sorted(art.glob("*_manifest.json")):
        doc = json.loads(m.read_text(encoding="utf-8-sig"))
        if not (doc.get("tiles") or {}).get("kind"):
            continue
        arrays = []
        for p in doc.get("pages") or []:
            with Image.open(ROOT / "datafiles" / p["file"]) as im:
                arrays.append(np.asarray(im.convert("RGBA")))
        check_tiles_doc(doc, m.name, rep, arrays)
        docs[doc["set"]] = doc
    check_season_sets(docs, rep)
    for line in rep.errors:
        print(line)
    print(f"tile checks: {len(docs)} manifests, {len(rep.errors)} errors")
    return 1 if rep.errors else 0


if __name__ == "__main__":
    sys.exit(main())
