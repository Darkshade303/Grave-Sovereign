"""checks.py — rig checks on the BUILT hero art (Step 14). check_all `art-rig`; also run by tools/art/gen_hero.py.

Usage (PowerShell, any folder):
    python tools\\art\\rig\\checks.py              check every rig listed in datafiles/art/index.json `rigs`
    python tools\\art\\rig\\checks.py --selftest   prove the checks catch a deleted frame, a stray pixel, a stall
Reads only shipped files (datafiles/art/rig_<rig>.json, the layer manifests and atlases), so it tests what the game
loads. Every error names layer / clip / direction / frame. Checks:
  structure   rig file schema, every layer has its manifest with a matching `rig` slot, every clip x direction x
              frame key present, frame size and origin, `left` frames are mirror frames of `right` (unless
              native_left), mirror declared, unique layer ids / set names
  timeline    the timeline layer has one animation per clip x direction with the rig file's frames, fps, loop,
              hit-frames and events; every timeline frame carries every anchor
  pixels      alpha 0/255; tint layers use the declared grey levels only, fixed layers palette colours only;
              no orphan pixels (no 8-neighbour in the same layer); 1-px outline (every outline pixel touches a fill pixel)
  motion      composite silhouette (default look + tools) inside the frame (never touches the left/right/top
              edge); feet jitter <= 1 px per clip x direction (clips tagged feet_free exempt); consecutive frames
              differ; loop seam (last -> first changes something and no more than the largest step inside the loop)
Summary line: `rig checks: N rigs, L layers, F frames, E errors`.
"""
from __future__ import annotations

import argparse
import copy
import json
import sys
from pathlib import Path

import numpy as np
from PIL import Image

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
from palette import ROOT, Palette, load_palette  # noqa: E402
from rig.look import draw_list  # noqa: E402

ART = ROOT / "datafiles" / "art"
APPEARANCE = ROOT / "datafiles" / "data" / "appearance.json"
TOOL_LAYERS = ["main_hand_fishing_rod", "main_hand_pick", "outfit_shackles"]
LAYER_FILES = {"humanoid": "hero"}   # rig id -> layer definition file used by the bounds check
SHARED_SETS = ("gear_layers", "npc_wardrobe")
SEAM_FACTOR = 1.5          # the loop's last -> first step may be at most this much bigger than its largest step
PAD = 6                    # bounds check: render on a frame this much bigger on every side


class Report:
    def __init__(self) -> None:
        self.errors: list[str] = []

    def error(self, where: str, msg: str) -> None:
        self.errors.append(f"{where}: {msg}")


def _read(path: Path) -> dict:
    return json.loads(path.read_text(encoding="utf-8-sig"))


def load_bundle(rig_rel: str) -> dict:
    """Rig file + per-layer manifests and frame images (RGBA arrays, mirror frames resolved)."""
    rig = _read(ROOT / "datafiles" / rig_rel)
    layers = {}
    seen: dict[str, dict] = {}
    for lid, info in rig.get("layers", {}).items():
        mpath = ART / f"{info['set']}_manifest.json"
        if not mpath.exists():
            layers[lid] = None
            continue
        if info["set"] not in seen:
            man = _read(mpath)
            pages = [np.asarray(Image.open(ROOT / "datafiles" / p["file"]).convert("RGBA")) for p in man["pages"]]
            seen[info["set"]] = {"manifest": man, "pages": pages}
        layers[lid] = dict(seen[info["set"]])
    return {"rig": rig, "layers": layers}


def _frames(bundle_layer: dict) -> dict[str, np.ndarray]:
    man, pages = bundle_layer["manifest"], bundle_layer["pages"]
    raw = {}
    for f in man["frames"]:
        if "mirror_of" in f:
            continue
        pg = pages[f.get("page", 0)]
        raw[f["key"]] = pg[f["y"]:f["y"] + f["h"], f["x"]:f["x"] + f["w"]]
    out = dict(raw)
    for f in man["frames"]:
        if "mirror_of" in f and f["mirror_of"] in raw:
            out[f["key"]] = raw[f["mirror_of"]][:, ::-1]
    return out


def _key(rig: dict, layer: str, clip: str, d: str, n: int) -> str:
    return rig["key_format"].format(layer=layer, clip=clip, dir=d, frame=n)


def _outline_rgb(pal: Palette, tint: bool) -> tuple[int, int, int]:
    src = pal.tint_grey if tint else pal.rgb
    return tuple(int(v) for v in src[0])


def _orphans(a: np.ndarray) -> int:
    m = a[:, :, 3] == 255
    p = np.pad(m, 1)
    n = sum(p[1 + dy:1 + dy + m.shape[0], 1 + dx:1 + dx + m.shape[1]].astype(np.int32)
            for dy in (-1, 0, 1) for dx in (-1, 0, 1) if dx or dy)
    return int((m & (n == 0)).sum())


def _thick_outline(a: np.ndarray, rgb: tuple[int, int, int]) -> int:
    """Outline-colour pixels that touch no fill pixel (4-neighbours): a second outline ring. Two parts' outlines
    meeting in a 2-px gap are fine (each pixel still touches its own part)."""
    op = a[:, :, 3] == 255
    o = op & np.all(a[:, :, :3] == np.array(rgb, dtype=np.uint8), axis=2)
    fill = np.pad(op & ~o, 1)
    h, w = o.shape
    touch = fill[0:h, 1:w + 1] | fill[2:h + 2, 1:w + 1] | fill[1:h + 1, 0:w] | fill[1:h + 1, 2:w + 2]
    return int((o & ~touch).sum())


def preview_look() -> list[str]:
    app = _read(APPEARANCE)
    d = app["default"]
    hair = next(h["layer"] for h in app["hair_styles"] if h["id"] == d["hair_style_male"])
    return list(d["layers"]) + [hair] + TOOL_LAYERS


def check_rig(bundle: dict, pal: Palette, rep: Report, look: list[str] | None = None) -> tuple[int, int]:
    rig = bundle["rig"]
    name = rig.get("rig", "?")
    if rig.get("schema") != "art_rig":
        rep.error(name, "rig file schema must be 'art_rig'")
        return 0, 0
    w, h = rig["frame"]
    ox, oy = rig["origin"]
    dirs = rig["directions"]
    mirror = rig.get("mirror", {})
    if "left" in dirs and mirror.get("left") != "right":
        rep.error(name, "mirror must declare left -> right")
    clips = rig["clips"]
    anchors = rig["anchors"]
    tint_rgb = pal.tint_set()
    pal_rgb = pal.rgb_set()
    sets_seen = set()
    frame_cache: dict[str, dict] = {}
    nframes = 0
    meta_cache: dict[str, dict] = {}
    frames_by_layer: dict[str, dict[str, np.ndarray]] = {}
    for lid in sorted(rig["layers"]):
        info = rig["layers"][lid]
        where = f"{name} layer {lid}"
        if info["set"] in sets_seen and info["set"] not in SHARED_SETS:
            rep.error(where, f"set name '{info['set']}' used twice")
        sets_seen.add(info["set"])
        bl = bundle["layers"].get(lid)
        if bl is None:
            rep.error(where, f"manifest {info['set']}_manifest.json missing")
            continue
        man = bl["manifest"]
        slot = man.get("rig") or {}
        if "layers" in slot:                     # Step 33: one set holding every gear layer
            slot = dict(slot["layers"].get(lid, {}), layer=lid)
        for k in ("slot", "sub", "tint", "clips", "hides", "native_left"):
            if slot.get(k) != info.get(k):
                rep.error(where, f"manifest rig.{k} {slot.get(k)!r} differs from the rig file {info.get(k)!r}")
        if slot.get("layer") != lid:
            rep.error(where, f"manifest rig.layer is {slot.get('layer')!r}")
        if info["set"] not in frame_cache:
            frame_cache[info["set"]] = _frames(bl)
        fr = frame_cache[info["set"]]
        frames_by_layer[lid] = fr
        if info["set"] not in meta_cache:
            meta_cache[info["set"]] = {f["key"]: f for f in man["frames"]}
        meta = meta_cache[info["set"]]
        is_tint = info["tint"] != "none"
        allowed = tint_rgb if is_tint else pal_rgb
        orgb = _outline_rgb(pal, is_tint)
        outlined = bool(slot.get("outline", True))
        for cname in info["clips"]:
            c = clips.get(cname)
            if c is None:
                rep.error(where, f"clip '{cname}' not in the rig file")
                continue
            for d in dirs:
                for n in range(c["frames"]):
                    key = _key(rig, lid, cname, d, n)
                    fw = f"{name} layer {lid} clip {cname} dir {d} frame {n}"
                    if key not in fr:
                        rep.error(fw, f"frame '{key}' missing")
                        continue
                    nframes += 1
                    m = meta[key]
                    if (m["w"], m["h"]) != (w, h) or (m.get("ox"), m.get("oy")) != (ox, oy):
                        rep.error(fw, f"size {m['w']}x{m['h']} origin {m.get('ox')},{m.get('oy')} (want {w}x{h} {ox},{oy})")
                    if d in mirror and not info["native_left"] and m.get("mirror_of") != _key(rig, lid, cname, mirror[d], n):
                        rep.error(fw, "left frame is not a mirror of the right frame")
                    a = fr[key]
                    al = a[:, :, 3]
                    if not np.all((al == 0) | (al == 255)):
                        rep.error(fw, "alpha other than 0/255")
                    op = a[al == 255][:, :3]
                    if len(op):
                        cols = {tuple(int(v) for v in px) for px in np.unique(op, axis=0)}
                        bad = cols - allowed
                        if bad:
                            rep.error(fw, f"{len(bad)} colour(s) outside the {'declared grey levels' if is_tint else 'palette'}, e.g. {sorted(bad)[0]}")
                    k = _orphans(a)
                    if k:
                        rep.error(fw, f"{k} orphan pixel(s)")
                    k = _thick_outline(a, orgb) if outlined else 0
                    if k:
                        rep.error(fw, f"outline thicker than 1 px ({k} outline pixel(s) touch no fill)")
                    if lid == rig["timeline_layer"]:
                        miss = [x for x in anchors if x not in (m.get("anchors") or {})]
                        if miss:
                            rep.error(fw, f"anchors missing: {', '.join(miss)}")
        if lid == rig["timeline_layer"]:
            anims = {an["key"]: an for an in man.get("animations", [])}
            for cname, c in clips.items():
                for d in dirs:
                    akey = f"{rig['category']}/{lid}/{cname}_{d}"
                    aw = f"{name} layer {lid} clip {cname} dir {d}"
                    an = anims.get(akey)
                    if an is None:
                        rep.error(aw, f"animation '{akey}' missing")
                        continue
                    if len(an["frames"]) != c["frames"] or float(an["fps"]) != float(c["fps"]) or bool(an["loop"]) != bool(c["loop"]):
                        rep.error(aw, f"animation {len(an['frames'])}@{an['fps']} loop {an['loop']} differs from the rig file {c['frames']}@{c['fps']} loop {c['loop']}")
                    if list(an.get("hit_frames", [])) != list(c["hit_frames"]):
                        rep.error(aw, f"hit_frames {an.get('hit_frames')} != {c['hit_frames']}")
                    want = sorted((e["frame"], e["name"]) for e in c["events"])
                    got = sorted((e[0], e[1]) if isinstance(e, list) else (e["frame"], e["name"]) for e in an.get("events", []))
                    if want != got:
                        rep.error(aw, f"events {got} != {want}")
    # motion checks on the composite silhouette (no tint needed: shape only)
    look = look if look is not None else preview_look()
    tl = rig["timeline_layer"]
    for cname in sorted(clips):
        c = clips[cname]
        for d in dirs:
            cw = f"{name} clip {cname} dir {d}"
            comps, feet = [], []
            for n in range(c["frames"]):
                out = np.zeros((h, w, 4), dtype=np.uint8)
                for lid in draw_list(rig, look, d, cname, n):
                    a = frames_by_layer.get(lid, {}).get(_key(rig, lid, cname, d, n))
                    if a is None:
                        continue
                    msk = a[:, :, 3] == 255
                    out[msk] = a[msk]
                comps.append(out)
                body = frames_by_layer.get(tl, {}).get(_key(rig, tl, cname, d, n))
                if body is not None and (body[:, :, 3] == 255).any():
                    feet.append(int(np.nonzero((body[:, :, 3] == 255).any(axis=1))[0].max()))
            if feet and "feet_free" not in c.get("tags", []) and max(feet) - min(feet) > 1:
                rep.error(cw, f"feet jitter {max(feet) - min(feet)} px (lowest body row {min(feet)}..{max(feet)})")
            diffs = [int(np.any(comps[i] != comps[i + 1], axis=2).sum()) for i in range(len(comps) - 1)]
            for i, dv in enumerate(diffs):
                if dv == 0:
                    rep.error(cw, f"frames {i} and {i + 1} are identical")
            if c["loop"] and len(comps) > 1:
                seam = int(np.any(comps[-1] != comps[0], axis=2).sum())
                if seam == 0:
                    rep.error(cw, "loop seam: last frame equals the first (a stall)")
                elif diffs and seam > SEAM_FACTOR * max(diffs):
                    rep.error(cw, f"loop seam: last -> first changes {seam} px, more than {SEAM_FACTOR}x the largest step inside ({max(diffs)})")
    return len(rig["layers"]), nframes


def check_bounds(rig_id: str, layer_file: str, pal: Palette, rep: Report, look: list[str] | None = None) -> int:
    """Silhouette inside the frame: renders every frame of the look (+ hood) from the definitions on a frame PAD px
    bigger on every side; any pixel outside the real frame would be cut off in the shipped art. The one row under
    the frame is allowed: it only holds the outline under feet and hems standing on the ground line."""
    from dataclasses import replace
    from rig.look import compose, rig_file_doc
    from rig.model import load_clips, load_rig
    from rig.render import Renderer, load_layers
    rig = load_rig(rig_id)
    big = replace(rig, w=rig.w + 2 * PAD, h=rig.h + 2 * PAD, ox=rig.ox + PAD, oy=rig.oy + PAD)
    clips = load_clips(rig)
    layers = load_layers(layer_file, big, clips, pal)
    R = Renderer(big, clips, layers, pal)
    doc = rig_file_doc(big, clips, layers, R, "body")
    look = look if look is not None else preview_look()
    looks = [look, look + ["headgear_hood_up"]]
    n = 0
    for cname in sorted(clips):
        for d in big.all_directions:
            for f in range(clips[cname].frames):
                bad = {}
                for lk in looks:
                    a = compose(R, doc, lk, {}, cname, d, f, pal)
                    m = a[:, :, 3] == 255
                    n += 1
                    for side, sl in (("left", m[:, :PAD]), ("right", m[:, PAD + rig.w:]), ("top", m[:PAD]),
                                     ("bottom", m[PAD + rig.h + 1:])):
                        if sl.any():
                            bad[side] = max(bad.get(side, 0), int(sl.sum()))
                if bad:
                    rep.error(f"{rig_id} clip {cname} dir {d} frame {f}", "silhouette leaves the frame: " +
                              ", ".join(f"{k} {v} px" for k, v in sorted(bad.items())))
    return n


def run(quiet: bool = False) -> int:
    pal = load_palette()
    rep = Report()
    idx = _read(ART / "index.json")
    rigs = idx.get("rigs", [])
    nl = nf = 0
    for r in rigs:
        if not (ROOT / "datafiles" / r).exists():
            rep.error(r, "listed in index.json rigs but missing")
            continue
        bundle = load_bundle(r)
        a, b = check_rig(bundle, pal, rep)
        nl += a
        nf += b
        check_bounds(bundle["rig"]["rig"], LAYER_FILES.get(bundle["rig"]["rig"], "hero"), pal, rep)
    for e in rep.errors:
        print("ERROR", e)
    print(f"rig checks: {len(rigs)} rigs, {nl} layers, {nf} frames, {len(rep.errors)} errors")
    return 1 if rep.errors else 0


def selftest() -> int:
    pal = load_palette()
    idx = _read(ART / "index.json")
    if not idx.get("rigs"):
        print("rig checks selftest: no rigs in index.json")
        return 1
    base = load_bundle(idx["rigs"][0])
    fails = 0

    def expect(label: str, bundle: dict, needle: str) -> None:
        nonlocal fails
        rep = Report()
        check_rig(bundle, pal, rep)
        hit = [e for e in rep.errors if needle in e]
        print(("ok   " if hit else "FAIL ") + label + (f" -> {hit[0]}" if hit else f" (errors: {rep.errors[:3]})"))
        fails += 0 if hit else 1

    rep = Report()
    check_rig(base, pal, rep)
    print(("ok   " if not rep.errors else "FAIL ") + f"shipped art is clean ({len(rep.errors)} errors)")
    fails += 1 if rep.errors else 0
    # 1. deleted frame -> named layer / clip / direction
    b = copy.deepcopy(base)
    man = b["layers"]["outfit_robe"]["manifest"]
    victim = next(f for f in man["frames"] if f["key"].endswith("/walk_down_3"))
    man["frames"].remove(victim)
    expect("deleted frame is named", b, "layer outfit_robe clip walk dir down frame 3: frame")
    # 2. stray pixel -> orphan
    b = copy.deepcopy(base)
    bl = b["layers"]["body"]
    f = next(f for f in bl["manifest"]["frames"] if f["key"].endswith("/idle_down_0"))
    pg = bl["pages"][f.get("page", 0)].copy()
    pg[f["y"] + 1, f["x"] + 1] = (*pal.tint_grey[2], 255)
    bl["pages"][f.get("page", 0)] = pg
    expect("orphan pixel found", b, "orphan pixel")
    # 3. a stalled frame -> consecutive frames identical
    b = copy.deepcopy(base)
    for lid, bl in b["layers"].items():
        if bl is None:
            continue
        m = {x["key"]: x for x in bl["manifest"]["frames"]}
        k1, k2 = (f"humanoid/{lid}/walk_down_1", f"humanoid/{lid}/walk_down_2")
        if k1 in m and k2 in m:
            m[k2].update({kk: m[k1][kk] for kk in ("x", "y", "page")})
    expect("stall found", b, "frames 1 and 2 are identical")
    # 4. wrong fps in the timeline animation
    b = copy.deepcopy(base)
    an = next(a for a in b["layers"]["body"]["manifest"]["animations"] if a["key"].endswith("/idle_down"))
    an["fps"] = 99
    expect("fps mismatch found", b, "differs from the rig file")
    print(f"rig checks selftest: {4 + 1 - fails}/5 passed")
    return 1 if fails else 0


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--selftest", action="store_true")
    ap.add_argument("--quiet", action="store_true")
    a = ap.parse_args(argv)
    return selftest() if a.selftest else run(a.quiet)


if __name__ == "__main__":
    sys.exit(main())
