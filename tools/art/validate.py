"""validate.py — art validators (Step 05). Plugs into tools/check_all.py (check "art").

Usage (PowerShell, any folder):
    python tools\\art\\validate.py            validate datafiles/art (index, manifests, PNGs) + palette/Bible sync
    python tools\\art\\validate.py --quiet    only errors and the summary line
Checks: palette adherence (tint-grey exception, alpha 0/255 only), size rules per category, atlas limits
(<= 2048, frames inside their page, no overlaps), unique keys (per variant), anchors inside frames, mirror
frames, animation frame references, index <-> manifest consistency, preload budget, ART_BIBLE palette sync,
keys across sets (frame key once per variant, animation key once overall, as the GML loader enforces),
Step 07 tile/prop metadata (tile_checks.py) and season-atlas equality.
Exit 1 on errors. Summary line: `art validate: N sets, F frames, E errors, W warnings`.
"""
from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path

import numpy as np
from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parent))
from palette import BIBLE_PATH, ROOT, Palette, check_bible_sync, load_palette  # noqa: E402
import terrain_defs as TD  # noqa: E402
import tile_checks  # noqa: E402

ART_OUT = ROOT / "datafiles" / "art"
BALANCE = ROOT / "datafiles" / "data" / "balance.json"
MAX_PAGE = 2048
KEY_RE = re.compile(r"^[a-z][a-z0-9_]*/[a-z0-9_]+/[a-z0-9_]+$")

# category -> ("exact", w, h) | ("range", min, max)   (ART_BIBLE section 4)
CATEGORY_RULES: dict[str, tuple] = {
    "tile": ("exact", 16, 16),
    "humanoid": ("exact", 16, 24),
    "creature": ("range", 16, 96),
    "icon": ("exact", 24, 24),
    "status": ("exact", 12, 12),
    "fx": ("range", 4, 128),
    "vfx": ("range", 4, 128),          # Step 23 spell effects: vfx/<spell>/<anim>
    "icons": ("exact", 24, 24),        # Step 23 spell icons: icons/spell/<id>
    "nature": ("range", 8, 128),
    "prop": ("range", 8, 128),         # Step 07 nature props: prop/<id>/base|above|depleted|burnt
    "structure": ("range", 16, 256),
    "ui": ("range", 1, 512),
    "font": ("range", 1, 64),
    "budget": ("range", 1, 2048),      # selftest-only planted sets
}


class Report:
    def __init__(self) -> None:
        self.errors: list[str] = []
        self.warnings: list[str] = []

    def error(self, where: str, msg: str) -> None:
        self.errors.append(f"ERROR {where} :: {msg}")

    def warn(self, where: str, msg: str) -> None:
        self.warnings.append(f"WARN  {where} :: {msg}")


def preload_budget_mib(default: float = 96.0) -> float:
    try:
        doc = json.loads(BALANCE.read_text(encoding="utf-8-sig"))
        v = doc.get("art", {}).get("preload_budget_mib", default)
        return float(v) if isinstance(v, (int, float)) else default
    except (OSError, ValueError):
        return default


def check_size(key: str, w: int, h: int) -> str | None:
    cat = key.split("/", 1)[0]
    rule = CATEGORY_RULES.get(cat)
    if rule is None:
        return f"unknown category '{cat}' (known: {', '.join(sorted(CATEGORY_RULES))})"
    if rule[0] == "exact" and (w, h) != (rule[1], rule[2]):
        return f"category '{cat}' must be {rule[1]}x{rule[2]}, got {w}x{h}"
    if rule[0] == "range" and not (rule[1] <= w <= rule[2] and rule[1] <= h <= rule[2]):
        return f"category '{cat}' must be {rule[1]}..{rule[2]} px per side, got {w}x{h}"
    return None


def check_pixels(rgba: np.ndarray, pal: Palette, tint: bool) -> str | None:
    """Palette adherence of one frame region. None = OK, else a message naming the first bad pixel."""
    a = rgba[:, :, 3]
    bad_a = (a != 0) & (a != 255)
    if bad_a.any():
        y, x = np.argwhere(bad_a)[0]
        return f"semi-transparent pixel at ({x},{y}) alpha {int(a[y, x])} (only 0 or 255 allowed)"
    allowed = pal.tint_grey if tint else pal.rgb
    op = a == 255
    if not op.any():
        return None
    rgb = rgba[:, :, :3].astype(np.int32)
    packed = (rgb[:, :, 0] << 16) | (rgb[:, :, 1] << 8) | rgb[:, :, 2]
    allow = (allowed[:, 0].astype(np.int32) << 16) | (allowed[:, 1].astype(np.int32) << 8) | allowed[:, 2].astype(np.int32)
    off = op & ~np.isin(packed, allow)
    if off.any():
        y, x = np.argwhere(off)[0]
        c = rgb[y, x]
        kind = "tint-grey" if tint else "palette"
        return f"off-{kind} pixel at ({x},{y}) #{int(c[0]):02x}{int(c[1]):02x}{int(c[2]):02x}"
    return None


def palette_usage(rgba: np.ndarray, pal: Palette) -> dict[str, int]:
    op = rgba[:, :, 3] == 255
    rgb = rgba[op][:, :3].astype(np.int32)
    packed = (rgb[:, 0] << 16) | (rgb[:, 1] << 8) | rgb[:, 2]
    vals, counts = np.unique(packed, return_counts=True)
    lut = {(int(c[0]) << 16) | (int(c[1]) << 8) | int(c[2]): n for c, n in zip(pal.rgb, pal.names)}
    tl = {(int(c[0]) << 16) | (int(c[1]) << 8) | int(c[2]): f"tint_grey_{i}" for i, c in enumerate(pal.tint_grey)}
    out: dict[str, int] = {}
    for v, n in zip(vals.tolist(), counts.tolist()):
        out[lut.get(v, tl.get(v, f"#{v:06x}"))] = int(n)
    return dict(sorted(out.items()))


def validate_manifest_doc(doc: dict, where: str, rep: Report, pal: Palette | None = None,
                          page_arrays: list[np.ndarray] | None = None) -> int:
    """Structural + pixel validation of one manifest. Returns the frame count."""
    if not isinstance(doc, dict):
        rep.error(where, "manifest root must be an object")
        return 0
    if doc.get("schema") != "art_manifest":
        rep.error(where, "schema must be 'art_manifest'")
    if doc.get("version") != 1:
        rep.error(where, f"unsupported version {doc.get('version')!r} (expected 1)")
    for k in ("set", "group"):
        if not isinstance(doc.get(k), str) or not doc.get(k):
            rep.error(where, f"'{k}' must be a non-empty string")
    if not isinstance(doc.get("preload"), bool):
        rep.error(where, "'preload' must be true or false")
    pages = doc.get("pages")
    if not isinstance(pages, list) or not pages:
        rep.error(where, "'pages' must be a non-empty list")
        pages = []
    for i, p in enumerate(pages):
        if not isinstance(p, dict) or not isinstance(p.get("file"), str):
            rep.error(where, f"page {i}: needs a 'file' string")
            continue
        w, h = p.get("w"), p.get("h")
        if not isinstance(w, int) or not isinstance(h, int) or not (1 <= w <= MAX_PAGE and 1 <= h <= MAX_PAGE):
            rep.error(where, f"page {i}: size {w}x{h} outside 1..{MAX_PAGE}")
    frames = doc.get("frames")
    if not isinstance(frames, list):
        rep.error(where, "'frames' must be a list")
        frames = []
    tint_slots = set(doc.get("tint_slots") or [])
    vgroups = doc.get("variant_groups") or {}
    seen: dict[tuple[str, str], dict] = {}
    key_vgroup: dict[str, str | None] = {}
    rects: dict[int, list[tuple[int, int, int, int, str]]] = {}
    for fr in frames:
        if not isinstance(fr, dict) or not isinstance(fr.get("key"), str):
            rep.error(where, "frame without a 'key' string")
            continue
        key = fr["key"]
        fw = f"{where} :: {key}" + (f"@{fr.get('variant')}" if fr.get("variant") else "")
        if not KEY_RE.match(key):
            rep.error(fw, "key must be category/name/anim_dir (lowercase, digits, _)")
        vg, var = fr.get("variant_group"), fr.get("variant")
        if (vg is None) != (var is None):
            rep.error(fw, "variant_group and variant must be given together")
        if vg is not None and var not in (vgroups.get(vg) or []):
            rep.error(fw, f"variant '{var}' is not listed in variant_groups['{vg}']")
        if key in key_vgroup and key_vgroup[key] != vg:
            rep.error(fw, "the same key is used with and without (or with another) variant_group")
        key_vgroup[key] = vg
        sk = (key, var or "")
        if sk in seen:
            rep.error(fw, "duplicate key" + (" for this variant" if var else ""))
            continue
        seen[sk] = fr
        nums = {}
        for k in ("page", "x", "y", "w", "h", "ox", "oy"):
            v = fr.get(k)
            if not isinstance(v, int):
                rep.error(fw, f"'{k}' must be an integer")
                v = 0
            nums[k] = v
        pg, x, y, w, h = nums["page"], nums["x"], nums["y"], nums["w"], nums["h"]
        if not 0 <= pg < len(pages):
            rep.error(fw, f"page {pg} does not exist ({len(pages)} pages)")
            continue
        pw, ph = pages[pg].get("w", 0), pages[pg].get("h", 0)
        if w < 1 or h < 1 or x < 0 or y < 0 or x + w > pw or y + h > ph:
            rep.error(fw, f"rect {x},{y} {w}x{h} outside page {pg} ({pw}x{ph})")
            continue
        msg = check_size(key, w, h)
        if msg:
            rep.error(fw, msg)
        if not (0 <= nums["ox"] <= w and 0 <= nums["oy"] <= h):
            rep.error(fw, f"origin ({nums['ox']},{nums['oy']}) outside the frame {w}x{h}")
        for an, av in (fr.get("anchors") or {}).items():
            if not (isinstance(av, list) and len(av) == 2 and all(isinstance(t, int) for t in av)):
                rep.error(fw, f"anchor '{an}' must be [dx, dy] integers")
                continue
            ax, ay = nums["ox"] + av[0], nums["oy"] + av[1]
            if not (0 <= ax < w + 1 and 0 <= ay < h + 1):
                rep.error(fw, f"anchor '{an}' ({ax},{ay}) outside the frame {w}x{h}")
        tint = fr.get("tint")
        if tint is not None and tint not in tint_slots:
            rep.error(fw, f"tint slot '{tint}' is not declared in tint_slots")
        if fr.get("flip"):
            src = fr.get("mirror_of")
            if not isinstance(src, str):
                rep.error(fw, "flip frame without mirror_of")
        else:
            rects.setdefault(pg, []).append((x, y, w, h, key))
            if page_arrays is not None and pal is not None and pg < len(page_arrays):
                arr = page_arrays[pg]
                if y + h <= arr.shape[0] and x + w <= arr.shape[1]:
                    m = check_pixels(arr[y:y + h, x:x + w], pal, tint is not None)
                    if m:
                        rep.error(fw, m)
    # mirror sources
    for (key, var), fr in seen.items():
        if fr.get("flip"):
            src = seen.get((fr.get("mirror_of"), var))
            if src is None:
                rep.error(f"{where} :: {key}", f"mirror_of '{fr.get('mirror_of')}' does not exist")
            elif src.get("flip"):
                rep.error(f"{where} :: {key}", "mirror_of points at another mirrored frame")
            elif any(src.get(k) != fr.get(k) for k in ("page", "x", "y", "w", "h")):
                rep.error(f"{where} :: {key}", "mirror frame rect differs from its source")
    # overlaps (gutter 1 px is not enforced here; the packer guarantees it)
    for pg, rs in rects.items():
        rs.sort()
        for i in range(len(rs)):
            x1, y1, w1, h1, k1 = rs[i]
            for j in range(i + 1, len(rs)):
                x2, y2, w2, h2, k2 = rs[j]
                if x2 >= x1 + w1:
                    break
                if x1 < x2 + w2 and x2 < x1 + w1 and y1 < y2 + h2 and y2 < y1 + h1:
                    rep.error(where, f"frames '{k1}' and '{k2}' overlap on page {pg}")
    # animations
    keys = {k for k, _ in seen}
    akeys = set()
    for an in doc.get("animations") or []:
        ak = an.get("key") if isinstance(an, dict) else None
        if not isinstance(ak, str):
            rep.error(where, "animation without a key")
            continue
        aw = f"{where} :: anim {ak}"
        if ak in akeys:
            rep.error(aw, "duplicate animation key")
        akeys.add(ak)
        frs = an.get("frames")
        if not isinstance(frs, list) or not frs:
            rep.error(aw, "'frames' must be a non-empty list of frame keys")
            continue
        for fk in frs:
            if fk not in keys:
                rep.error(aw, f"frame '{fk}' does not exist")
        fps = an.get("fps")
        if not isinstance(fps, (int, float)) or not 0 < fps <= 60:
            rep.error(aw, f"fps {fps!r} must be in (0, 60]")
        if not isinstance(an.get("loop"), bool):
            rep.error(aw, "'loop' must be true or false")
        for hf in an.get("hit_frames") or []:
            if not isinstance(hf, int) or not 0 <= hf < len(frs):
                rep.error(aw, f"hit frame {hf!r} outside 0..{len(frs) - 1}")
        for ev in an.get("events") or []:
            if not isinstance(ev, dict) or not isinstance(ev.get("name"), str) or not isinstance(ev.get("frame"), int) \
                    or not 0 <= ev["frame"] < len(frs):
                rep.error(aw, f"bad event {ev!r} (needs frame in range + name)")
    return len(seen)


def page_mib(pages: list[dict]) -> float:
    return sum(int(p.get("w", 0)) * int(p.get("h", 0)) * 4 for p in pages) / 1048576.0


def cross_set_errors(docs: dict[str, dict]) -> list[tuple[str, str]]:
    """Rules across manifests that mirror the GML loader (scr_asset ingest): a frame key may appear once per variant
    (key + variant), an animation key once overall (animation keys are not per variant). docs: manifest name -> doc,
    checked in name order. Returns (where, message) pairs."""
    errs = []
    frames: dict[tuple[str, str], str] = {}
    anims: dict[str, str] = {}
    for name in sorted(docs):
        doc = docs[name]
        for f in doc.get("frames") or []:
            fk = (str(f.get("key")), str(f.get("variant") or ""))
            if fk in frames and frames[fk] != name:
                errs.append((name, f"frame {fk[0]}" + (f"@{fk[1]}" if fk[1] else "") + f" already defined by {frames[fk]}"))
            frames.setdefault(fk, name)
        for a in doc.get("animations") or []:
            ak = str(a.get("key"))
            if ak in anims:
                errs.append((name, f"animation {ak} already defined by {anims[ak]} (animation keys are global; "
                                   "declare it in one set only)"))
            anims.setdefault(ak, name)
    return errs


def validate_art_dir(art_dir: Path, pal: Palette, rep: Report, budget_mib: float) -> tuple[int, int]:
    """Validates index.json, every manifest it lists and their PNG pages. Returns (sets, frames)."""
    idx_path = art_dir / "index.json"
    if not idx_path.exists():
        rep.warn("index.json", "missing (no art built yet: python tools/art/build.py)")
        return 0, 0
    try:
        index = json.loads(idx_path.read_text(encoding="utf-8-sig"))
    except ValueError as ex:
        rep.error("index.json", f"invalid JSON: {ex}")
        return 0, 0
    if index.get("schema") != "art_index" or index.get("version") != 1:
        rep.error("index.json", "schema must be 'art_index' version 1")
    entries = index.get("sets") or []
    # Step 14: rig files (schema art_rig) listed in `rigs`; every layer's set must be in the index
    set_names = {e.get("set") for e in entries}
    rigs = index.get("rigs", [])
    if not isinstance(rigs, list) or any(not isinstance(r, str) for r in rigs):
        rep.error("index.json", "'rigs' must be a list of datafile paths")
        rigs = []
    for r in rigs:
        rpath = ROOT / "datafiles" / r
        if not rpath.exists():
            rep.error("index.json", f"rig file '{r}' not found")
            continue
        try:
            rdoc = json.loads(rpath.read_text(encoding="utf-8-sig"))
        except ValueError as ex:
            rep.error(r, f"invalid JSON: {ex}")
            continue
        if rdoc.get("schema") != "art_rig" or rdoc.get("version") != 1:
            rep.error(r, "schema must be 'art_rig' version 1")
        for lid, info in (rdoc.get("layers") or {}).items():
            if info.get("set") not in set_names:
                rep.error(r, f"layer '{lid}' uses set '{info.get('set')}', which index.json does not list")
    n_frames = 0
    preload_mib = 0.0
    names = set()
    listed = set()
    tile_docs: dict[str, dict] = {}
    all_docs: dict[str, dict] = {}
    for e in TD.check_config():
        rep.error("terrain_defs.py", e)
    for e in entries:
        sname = e.get("set")
        where = f"index.json :: {sname}"
        if sname in names:
            rep.error(where, "set listed twice")
        names.add(sname)
        rel = e.get("manifest", "")
        listed.add(rel)
        mpath = ROOT / "datafiles" / rel
        if not mpath.exists():
            rep.error(where, f"manifest '{rel}' not found")
            continue
        doc = json.loads(mpath.read_text(encoding="utf-8-sig"))
        mw = rel.split("/")[-1]
        arrays = []
        for p in doc.get("pages") or []:
            ppath = ROOT / "datafiles" / p.get("file", "")
            if not ppath.exists():
                rep.error(mw, f"page file '{p.get('file')}' not found")
                arrays.append(np.zeros((0, 0, 4), dtype=np.uint8))
                continue
            with Image.open(ppath) as im:
                if im.mode != "RGBA":
                    rep.error(mw, f"page '{p.get('file')}' mode {im.mode} (expected RGBA)")
                arr = np.asarray(im.convert("RGBA"))
            if arr.shape[1] != p.get("w") or arr.shape[0] != p.get("h"):
                rep.error(mw, f"page '{p.get('file')}' is {arr.shape[1]}x{arr.shape[0]}, manifest says {p.get('w')}x{p.get('h')}")
            arrays.append(arr)
        n_frames += validate_manifest_doc(doc, mw, rep, pal, arrays)
        all_docs[mw] = doc
        if (doc.get("tiles") or {}).get("kind"):                # Step 07: terrain / nature tile + prop metadata
            tile_checks.check_tiles_doc(doc, mw, rep, arrays)
            tile_docs[doc.get("set")] = doc
        for k in ("group", "preload"):
            if e.get(k) != doc.get(k):
                rep.error(where, f"index '{k}' {e.get(k)!r} != manifest {doc.get(k)!r}")
        files = [p.get("file") for p in doc.get("pages") or []]
        if e.get("pages") != files:
            rep.error(where, "index 'pages' differs from the manifest's page files")
        mib = page_mib(doc.get("pages") or [])
        if abs(float(e.get("mib", -1)) - round(mib, 4)) > 0.0001:
            rep.error(where, f"index mib {e.get('mib')} != {round(mib, 4)}")
        if doc.get("preload"):
            preload_mib += mib
    for m in sorted(art_dir.glob("*_manifest.json")):
        rel = f"art/{m.name}"
        if rel not in listed:
            rep.warn(rel, "manifest not listed in index.json (rebuild: python tools/art/build.py)")
    tile_checks.check_season_sets(tile_docs, rep)               # season atlases: same keys, layout, metadata
    for where, msg in cross_set_errors(all_docs):               # duplicate keys across sets (runtime rule)
        rep.error(where, msg)
    if preload_mib > budget_mib:
        rep.error("index.json", f"preload art {preload_mib:.2f} MiB exceeds art.preload_budget_mib {budget_mib:g}")
    return len(entries), n_frames


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description="Validate generated art (Step 05)")
    ap.add_argument("--quiet", action="store_true")
    args = ap.parse_args(argv)
    rep = Report()
    try:
        pal = load_palette()
    except (OSError, ValueError, KeyError) as ex:
        print(f"ERROR palette.json :: {ex}")
        print("art validate: 0 sets, 0 frames, 1 errors, 0 warnings")
        return 1
    bible = BIBLE_PATH.read_text(encoding="utf-8-sig") if BIBLE_PATH.exists() else ""
    for e in check_bible_sync(pal, bible):
        rep.error("ART_BIBLE.md", e)
    sets, frames = validate_art_dir(ART_OUT, pal, rep, preload_budget_mib())
    for line in rep.errors:
        print(line)
    if not args.quiet:
        for line in rep.warnings:
            print(line)
    print(f"art validate: {sets} sets, {frames} frames, {len(rep.errors)} errors, {len(rep.warnings)} warnings")
    return 1 if rep.errors else 0


if __name__ == "__main__":
    sys.exit(main())
