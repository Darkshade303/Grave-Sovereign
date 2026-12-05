"""build.py — the one deterministic art path: declarative set definitions + seed -> PNG atlas pages + manifest
-> datafiles/art/, plus index.json, previews and a build report (Step 05).

Usage (PowerShell, any folder):
    python tools\\art\\build.py                    build every registered set
    python tools\\art\\build.py --set test         build one module's set(s) (repeat --set or use commas)
    python tools\\art\\build.py --set terrain      the 4 terrain season atlases (Step 07); --set nature: props
    python tools\\art\\build.py --set structures   structure kits, furniture, outdoor props (Step 09)
    python tools\\art\\build.py --set hero         hero layer sheets + rig file (Step 14; gen_hero.py adds checks)
    python tools\\art\\build.py --seed 7           another global art seed (writes datafiles: rebuild without
                                                  --seed before committing)
    python tools\\art\\build.py --plant-oversized  budget-gate demo: adds a huge preload set, must FAIL, writes nothing
    python tools\\art\\build.py --list             list registered sets
Prints the SHA-256 of every written file; a second run prints the same hashes.

Adding a set: create tools/art/sets/<name>.py (SET dict + DEFINITIONS + generate()) and add <name> to
sets/__init__.py REGISTRY. No GML change is needed: the game reads datafiles/art/index.json.
Multi-set modules (Step 07: terrain, nature) define SETS + build_sets(seed, pal, seed_fn) [+ previews()]; one
--set <module> builds all of their sets (e.g. terrain_spring .. terrain_winter).
"""
from __future__ import annotations

import argparse
import importlib
import json
import platform
import sys
import time
import zlib
from dataclasses import dataclass, field
from pathlib import Path

import numpy as np
import PIL

ART_DIR = Path(__file__).resolve().parent
sys.path.insert(0, str(ART_DIR))
sys.path.insert(0, str(ART_DIR.parent))

import core_ref  # noqa: E402
from atlas import (Anim, Frame, PackError, compose_pages, json_bytes, manifest_dict, pack,  # noqa: E402
                   png_bytes, sha256, write_bytes)
from canvas import Canvas  # noqa: E402
from palette import ROOT, Palette, load_palette  # noqa: E402
from validate import Report, check_pixels, cross_set_errors, check_size, page_mib, palette_usage, preload_budget_mib, validate_manifest_doc  # noqa: E402

DEFAULT_SEED = 1009                    # global art seed (offline; never changes casually)
OUT_ART = ROOT / "datafiles" / "art"
OUT_PREVIEW = ROOT / "tools" / "out"


class BuildError(Exception):
    pass


def asset_seed(global_seed: int, asset_id: str) -> int:
    """Per-asset seed = hash(global seed, asset id): adding an asset never changes the others."""
    return core_ref.rng_hash(core_ref.string_hash(asset_id), 0, global_seed & 0xFFFFFFFF)


@dataclass
class BuiltSet:
    name: str
    group: str
    preload: bool
    manifest: dict
    pages: list[np.ndarray]
    frames: list[Frame]
    anims: list[Anim]
    ms: float
    files: dict[str, bytes] = field(default_factory=dict)      # rel path (under datafiles/) -> bytes
    module: str = ""                                            # registry module that produced the set


def registry() -> list[str]:
    from sets import REGISTRY
    return list(REGISTRY)


def load_set_module(name: str):
    return importlib.import_module(f"sets.{name}")


def module_sets(mod) -> list[dict]:
    """SET metas a registry module produces: SETS (multi-set module, Step 07) or [SET]."""
    return list(mod.SETS) if hasattr(mod, "SETS") else [mod.SET]


def _check_frames(name: str, frames: list[Frame], pal: Palette) -> None:
    """Frame-level checks before packing (clear messages with the generator's key)."""
    rep = Report()
    for fr in frames:
        if fr.canvas is None:
            continue
        msg = check_size(fr.key, fr.canvas.w, fr.canvas.h)
        if msg:
            rep.error(f"{name} :: {fr.key}", msg)
        if fr.tint is not None and not fr.canvas.tint:
            rep.error(f"{name} :: {fr.key}", "tint frame must be drawn on a tint canvas (tint_grey ramp)")
        m = check_pixels(fr.canvas.to_rgba(pal), pal, fr.canvas.tint)
        if m:
            rep.error(f"{name} :: {fr.key}", m)
    if rep.errors:
        raise BuildError("\n".join(rep.errors))


def _package(meta: dict, frames: list[Frame], anims: list[Anim], pal: Palette, global_seed: int, t0: float,
             tiles: dict | None = None, vgroups: dict | None = None, module: str = "", extra: dict | None = None) -> BuiltSet:
    name = meta["name"]
    group = meta.get("group", name)
    preload = bool(meta.get("preload", True))
    _check_frames(name, frames, pal)
    try:
        placed, page_sizes = pack(frames)
        page_files = [f"art/{name}_atlas_{i}.png" for i in range(len(page_sizes))]
        man = manifest_dict(name, group, preload, global_seed, page_files, page_sizes, placed, frames, anims,
                            list(meta.get("tint_slots", [])), int(meta.get("version", 1)), tiles, vgroups, extra)
    except PackError as ex:
        raise BuildError(f"set '{name}': {ex}") from ex
    arrays = compose_pages(placed, page_sizes, pal)
    rep = Report()
    validate_manifest_doc(man, f"{name}_manifest.json", rep, pal, arrays)
    if tiles:
        from tile_checks import check_tiles_doc
        check_tiles_doc(man, f"{name}_manifest.json", rep, arrays)
    if rep.errors:
        raise BuildError("\n".join(rep.errors[:40]) + (f"\n... {len(rep.errors) - 40} more" if len(rep.errors) > 40 else ""))
    bs = BuiltSet(name, group, preload, man, arrays, frames, anims, (time.perf_counter() - t0) * 1000, module=module)
    for fn, arr in zip(page_files, arrays):
        bs.files[fn] = png_bytes(arr)
    bs.files[f"art/{name}_manifest.json"] = json_bytes(man)
    return bs


def build_set(mod, pal: Palette, global_seed: int) -> BuiltSet:
    t0 = time.perf_counter()
    meta = mod.SET
    name = meta["name"]
    frames: list[Frame] = []
    anims: list[Anim] = []
    defs = sorted(mod.DEFINITIONS, key=lambda d: d["id"])
    ids = [d["id"] for d in defs]
    if len(set(ids)) != len(ids):
        raise BuildError(f"set '{name}': duplicate definition ids")
    for d in defs:
        rng = np.random.Generator(np.random.PCG64(asset_seed(global_seed, d["id"])))
        f, a = mod.generate(d, rng, pal)
        frames += f
        anims += a
    return _package(meta, frames, anims, pal, global_seed, t0, module=mod.__name__.split(".")[-1])


def build_module(mod, pal: Palette, global_seed: int) -> list[BuiltSet]:
    """Single-set module (SET + DEFINITIONS + generate) or multi-set module (SETS + build_sets, Step 07).
    Multi-set modules must produce sets with identical keys and frame rects (e.g. one atlas per season), unless the
    module sets SAME_LAYOUT = False (independent sets, Step 09 structures)."""
    if not hasattr(mod, "build_sets"):
        return [build_set(mod, pal, global_seed)]
    t0 = time.perf_counter()
    outs = mod.build_sets(global_seed, pal, lambda aid: asset_seed(global_seed, aid))
    mname = mod.__name__.split(".")[-1]
    built = [_package(o["set"], o["frames"], o.get("anims", []), pal, global_seed, t0, o.get("tiles"),
                      o.get("variant_groups"), mname, o.get("extra")) for o in outs]
    if not getattr(mod, "SAME_LAYOUT", True):             # Step 09: structures_* / furniture / props_outdoor
        return built
    ref = {(f["key"], f["page"], f["x"], f["y"], f["w"], f["h"]) for f in built[0].manifest["frames"]}
    for b in built[1:]:
        cur = {(f["key"], f["page"], f["x"], f["y"], f["w"], f["h"]) for f in b.manifest["frames"]}
        if cur != ref:
            diff = sorted(cur ^ ref)[:5]
            raise BuildError(f"module '{mname}': set '{b.name}' keys/layout differ from '{built[0].name}' (e.g. {diff})")
    return built


def existing_manifests(out_art: Path) -> dict[str, dict]:
    out = {}
    for m in sorted(out_art.glob("*_manifest.json")):
        try:
            doc = json.loads(m.read_text(encoding="utf-8-sig"))
            out[doc["set"]] = doc
        except (OSError, ValueError, KeyError):
            continue
    return out


def index_doc(manifests: dict[str, dict], rigs: list[str] | None = None) -> dict:
    """rigs (Step 14): shared rig files (art/rig_<id>.json) read by the GML anim_ helper."""
    sets = []
    for name in sorted(manifests):
        doc = manifests[name]
        sets.append({"set": name, "manifest": f"art/{name}_manifest.json", "group": doc["group"],
                     "preload": doc["preload"], "pages": [p["file"] for p in doc["pages"]],
                     "mib": round(page_mib(doc["pages"]), 4)})
    doc = {"schema": "art_index", "version": 1, "sets": sets}
    if rigs:
        doc["rigs"] = sorted(rigs)
    return doc


def budget_bomb_set(pal: Palette) -> BuiltSet:
    """Selftest / acceptance 13: 7 nearly page-sized frames -> 7 x 16 MiB preload pages (never written)."""
    frames = [Frame(f"budget/bomb/f_{i}", Canvas.new(2040, 2040), 0, 0) for i in range(7)]
    placed, sizes = pack(frames)
    files = [f"art/budget_bomb_atlas_{i}.png" for i in range(len(sizes))]
    man = manifest_dict("budget_bomb", "budget_bomb", True, 0, files, sizes, placed, frames, [], [], 1)
    return BuiltSet("budget_bomb", "budget_bomb", True, man, [], frames, [], 0.0)


def check_budget(manifests: dict[str, dict], budget: float) -> tuple[float, dict[str, float]]:
    per_group: dict[str, float] = {}
    total = 0.0
    for doc in manifests.values():
        mib = page_mib(doc["pages"])
        per_group[doc["group"]] = per_group.get(doc["group"], 0.0) + mib
        if doc["preload"]:
            total += mib
    if total > budget:
        lines = ", ".join(f"{n} {page_mib(d['pages']):.2f}" for n, d in sorted(manifests.items()) if d["preload"])
        raise BuildError(f"preload budget exceeded: preload art {total:.2f} MiB > art.preload_budget_mib {budget:g} MiB "
                         f"({lines}). Make actor art lazy (preload: false + asset_group_request) or raise the budget "
                         f"in datafiles/data/balance.json.")
    return total, per_group


def run(set_names: list[str] | None, seed: int, out_art: Path = OUT_ART, out_preview: Path | None = OUT_PREVIEW,
        plant_oversized: bool = False, budget: float | None = None, quiet: bool = False) -> dict[str, str]:
    """Builds sets and writes them. Returns {rel path: sha256}. Raises BuildError (nothing written)."""
    t_all = time.perf_counter()
    pal = load_palette()
    reg = registry()
    names = reg if not set_names else set_names
    for n in names:
        if n not in reg:
            raise BuildError(f"unknown set '{n}' (registered: {', '.join(reg)})")
    built = [b for n in names for b in build_module(load_set_module(n), pal, seed)]
    if plant_oversized:
        built.append(budget_bomb_set(pal))
    manifests = existing_manifests(out_art)
    for b in built:
        manifests[b.name] = b.manifest
    dup = cross_set_errors({f"{n}_manifest.json": d for n, d in manifests.items()})
    if dup:                                                    # the GML loader would skip these (Step 07 F5 finding)
        raise BuildError("keys across sets:\n" + "\n".join(f"{w} :: {m}" for w, m in dup[:20]))
    budget = preload_budget_mib() if budget is None else budget
    preload_total, per_group = check_budget(manifests, budget)
    if plant_oversized:
        raise BuildError("--plant-oversized: the budget gate did not trigger (budget raised?) - nothing written")
    # Step 14: extra files a module writes with its sets (e.g. art/rig_humanoid.json); built before anything is written
    extra: dict[str, bytes] = {}
    for n in names:
        mod = load_set_module(n)
        if hasattr(mod, "extra_files"):
            extra.update(mod.extra_files([b for b in built if b.module == n], pal))
    # write (only after every set built and the gate passed)
    hashes: dict[str, str] = {}
    for rel, data in sorted(extra.items()):
        write_bytes(ROOT / "datafiles" / rel if out_art == OUT_ART else out_art / Path(rel).name, data)
        hashes[rel] = sha256(data)
    for b in built:
        for old in sorted(out_art.glob(f"{b.name}_atlas_*.png")):
            if f"art/{old.name}" not in b.files:
                old.unlink()
        for rel, data in sorted(b.files.items()):
            write_bytes(ROOT / "datafiles" / rel if out_art == OUT_ART else out_art / Path(rel).name, data)
            hashes[rel] = sha256(data)
    rigs = sorted({f"art/{p.name}" for p in out_art.glob("rig_*.json")} | {r for r in extra if r.startswith("art/rig_")})
    idx = json_bytes(index_doc(manifests, rigs))
    write_bytes(out_art / "index.json", idx)
    hashes["art/index.json"] = sha256(idx)
    if out_preview is not None:
        write_previews(built, pal, out_preview)
        write_report(built, pal, seed, hashes, preload_total, per_group, budget, out_preview / "art_build_report.md",
                     (time.perf_counter() - t_all) * 1000)
    if not quiet:
        for rel in sorted(hashes):
            print(f"{hashes[rel]}  {rel}")
        print(f"art build: {len(built)} set(s), seed {seed}, preload {preload_total:.2f}/{budget:g} MiB, "
              f"{(time.perf_counter() - t_all):.2f} s")
        if seed != DEFAULT_SEED:
            print(f"NOTE: non-default seed {seed} written to datafiles/art - rebuild without --seed before committing")
    return hashes


def write_previews(built: list[BuiltSet], pal: Palette, out: Path) -> None:
    from preview import anim_gif, contact_sheet
    by_module: dict[str, list[BuiltSet]] = {}
    for b in built:
        by_module.setdefault(b.module, []).append(b)
    for mname, group in sorted(by_module.items()):
        mod = load_set_module(mname) if mname else None
        if mod is not None and hasattr(mod, "previews"):       # multi-set modules draw their own previews
            mod.previews(group, pal, out)
            continue
        for b in group:
            _default_previews(b, out, anim_gif, contact_sheet)


def _default_previews(b: BuiltSet, out: Path, anim_gif, contact_sheet) -> None:
    if not b.pages:
        return
    items = []
    rgba_by_key = {}
    for fr in b.manifest["frames"]:
        arr = b.pages[fr["page"]][fr["y"]:fr["y"] + fr["h"], fr["x"]:fr["x"] + fr["w"]]
        if fr.get("flip"):
            arr = arr[:, ::-1]
        label = fr["key"] + (f"@{fr['variant']}" if fr.get("variant") else "")
        items.append((label, arr, fr.get("tint") is not None, (fr["ox"], fr["oy"])))
        if not fr.get("variant") or fr["variant"] == b.manifest["variant_groups"][fr["variant_group"]][0]:
            rgba_by_key[fr["key"]] = (arr, (fr["ox"], fr["oy"]))
    contact_sheet(items, out / f"art_{b.name}_contact.png", f"{b.name}: {len(items)} frames (4x, magenta + = origin)")
    names: dict[str, int] = {}
    for a in b.manifest["animations"]:
        nm = a["key"].split("/")[1]
        names[nm] = names.get(nm, 0) + 1
    for a in b.manifest["animations"]:
        parts = a["key"].split("/")
        fn = f"art_{parts[1]}.gif" if names[parts[1]] == 1 else f"art_{parts[1]}_{parts[2]}.gif"
        fr = [rgba_by_key[k] for k in a["frames"] if k in rgba_by_key]
        if fr:
            anim_gif([f[0] for f in fr], a["fps"], out / fn, [f[1] for f in fr])


def write_report(built: list[BuiltSet], pal: Palette, seed: int, hashes: dict[str, str], preload_total: float,
                 per_group: dict[str, float], budget: float, path: Path, total_ms: float) -> None:
    L = ["# Art build report", "",
         f"- seed `{seed}` (default {DEFAULT_SEED})",
         f"- python `{platform.python_version()}` · numpy `{np.__version__}` · pillow `{PIL.__version__}` · zlib `{zlib.ZLIB_VERSION}`",
         f"- preload art **{preload_total:.2f} MiB** / budget {budget:g} MiB (`art.preload_budget_mib`)",
         f"- total time {total_ms:.0f} ms", "",
         "## MiB per group (resident page memory = w x h x 4)", "", "| Group | MiB |", "|---|---|"]
    L += [f"| {g} | {m:.4f} |" for g, m in sorted(per_group.items())]
    for b in built:
        if not b.pages:
            continue
        m = b.manifest
        L += ["", f"## Set `{b.name}`", "",
              f"- group `{b.group}`, preload `{str(b.preload).lower()}`, build {b.ms:.0f} ms",
              f"- pages: " + ", ".join(f"{p['file']} {p['w']}x{p['h']}" for p in m["pages"]),
              f"- frames {len(m['frames'])} ({sum(1 for f in m['frames'] if f.get('flip'))} mirrored), "
              f"animations {len(m['animations'])}, tint slots {m['tint_slots']}, variant groups {m['variant_groups']}",
              f"- tiles: {sum(1 for f in m['frames'] if f['key'].startswith('tile/'))} tile frames (16x16), "
              f"{sum(1 for f in m['frames'] if f['key'].startswith('prop/'))} prop frames; tiles slot kind "
              f"`{m['tiles'].get('kind', '-')}`" + (f", season `{m['tiles']['season']}`" if m['tiles'].get('season') else ""),
              "", "Palette usage (pixels):", ""]
        usage: dict[str, int] = {}
        for arr in b.pages:
            for k, v in palette_usage(arr, pal).items():
                usage[k] = usage.get(k, 0) + v
        L.append(", ".join(f"{k} {v}" for k, v in sorted(usage.items())))
    L += ["", "## SHA-256", "", "| File | SHA-256 |", "|---|---|"]
    L += [f"| {k} | `{v}` |" for k, v in sorted(hashes.items())]
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("\n".join(L) + "\n", encoding="utf-8", newline="\n")


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description="Grave Sovereign art build (Step 05)")
    ap.add_argument("--set", action="append", default=[], help="set name(s); default: all registered sets")
    ap.add_argument("--seed", type=int, default=DEFAULT_SEED, help=f"global art seed (default {DEFAULT_SEED})")
    ap.add_argument("--plant-oversized", action="store_true", help="budget-gate demo (must fail, writes nothing)")
    ap.add_argument("--list", action="store_true", help="list registered sets")
    args = ap.parse_args(argv)
    if args.list:
        for n in registry():
            for s in module_sets(load_set_module(n)):
                print(f"{n}: set {s['name']}, group {s.get('group', s['name'])}, preload {str(s.get('preload', True)).lower()}")
        return 0
    names = [n.strip() for item in args.set for n in item.split(",") if n.strip()]
    try:
        run(names or None, args.seed, plant_oversized=args.plant_oversized)
    except BuildError as ex:
        print(f"ERROR art build: {ex}")
        print("art build: FAILED (nothing written)")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
