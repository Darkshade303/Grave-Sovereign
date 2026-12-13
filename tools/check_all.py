"""check_all.py — run every project check in one go (Step 04). Standard library only.

Usage (PowerShell, any folder):
    python tools\\check_all.py                 all checks
    python tools\\check_all.py --only lint     one check (repeat --only or use commas: --only lint,data)
    python tools\\check_all.py --fast          skip the slow checks (linter selftest, art selftest)
    python tools\\check_all.py -v              print every check's full output
Prints `PASS|FAIL|SKIP  <check>  <last line of its output>` per check, then `ALL OK` or `FAILED: n`.
Exit code 0 only when every check that ran passed.

Extending: later steps append one entry to CHECKS (name, command, slow, run-condition).
"""
from __future__ import annotations

import argparse
import subprocess
import sys
import time
from pathlib import Path
from typing import Callable

TOOLS = Path(__file__).resolve().parent
ROOT = TOOLS.parent


def _art_tool(name: str) -> list[str]:
    p = TOOLS / "art" / name
    return [str(p)] if p.exists() else []


# (name, argv after the interpreter, slow, condition -> bool)
CHECKS: list[tuple[str, Callable[[], list[str]], bool, Callable[[], bool]]] = [
    ("env", lambda: [str(TOOLS / "check_env.py")], False, lambda: True),
    ("lint", lambda: [str(TOOLS / "gml_lint.py")], False, lambda: True),
    ("lint-selftest", lambda: [str(TOOLS / "gml_lint.py"), "--selftest"], True, lambda: True),
    ("data", lambda: [str(TOOLS / "validate_data.py")], False, lambda: True),
    # Step 05: art validator (palette adherence, sizes, manifests, index, preload budget, ART_BIBLE palette sync)
    ("art", lambda: _art_tool("validate.py"), False, lambda: bool(_art_tool("validate.py"))),
    ("art-selftest", lambda: _art_tool("selftest.py"), True, lambda: bool(_art_tool("selftest.py"))),
    # Step 07: terrain/nature tile metadata, blob-47 completeness, borders, seamless wrap, season-atlas equality
    ("art-tiles", lambda: _art_tool("tile_checks.py"), False, lambda: bool(_art_tool("tile_checks.py"))),
    # Step 14: rig checks on the shipped hero sheets (frames, timeline, pixels, bounds, jitter, loops) + selftest
    ("art-rig", lambda: _art_tool("rig/checks.py"), False, lambda: bool(_art_tool("rig/checks.py"))),
    ("art-rig-selftest", lambda: _art_tool("rig/checks.py") + ["--selftest"], True,
     lambda: bool(_art_tool("rig/checks.py"))),
    # Step 17: UI kit + bitmap font: committed manifests / atlases match their checks (no regeneration)
    ("art-ui", lambda: _art_tool("gen_ui.py") + ["--check"], False, lambda: bool(_art_tool("gen_ui.py"))),
    ("art-font", lambda: _art_tool("gen_font.py") + ["--check"], False, lambda: bool(_art_tool("gen_font.py"))),
    # Step 19: combat effects + status icons: committed manifest matches its checks
    ("art-combat", lambda: _art_tool("gen_combat.py") + ["--check"], False, lambda: bool(_art_tool("gen_combat.py"))),
    # Step 29: Grave Shrine, Remains, HUD icons of Taint / Disguise / Soul Fractures
    ("art-death", lambda: _art_tool("gen_death.py") + ["--check"], False, lambda: bool(_art_tool("gen_death.py"))),
    # Step 23: spell effects and spell icons
    ("art-vfx", lambda: _art_tool("gen_vfx_spells.py") + ["--check"], False, lambda: bool(_art_tool("gen_vfx_spells.py"))),
    ("art-icons", lambda: _art_tool("gen_spell_icons.py") + ["--check"], False, lambda: bool(_art_tool("gen_spell_icons.py"))),
    ("art-tree", lambda: _art_tool("gen_skill_tree.py") + ["--check"], False, lambda: bool(_art_tool("gen_skill_tree.py"))),
    ("art-craft", lambda: _art_tool("gen_craft.py") + ["--check"], False, lambda: bool(_art_tool("gen_craft.py"))),
    ("art-guild", lambda: _art_tool("gen_guild.py") + ["--check"], False, lambda: bool(_art_tool("gen_guild.py"))),     # Step 56
    ("art-portrait", lambda: _art_tool("gen_portrait.py") + ["--check"], False, lambda: bool(_art_tool("gen_portrait.py"))),
    # Step 33 B: every worn item has an icon and a visual layer
    ("gear-visuals", lambda: _art_tool("gear_visual_report.py"), False, lambda: bool(_art_tool("gear_visual_report.py"))),
    # Step 33: the generated gear catalogue matches tools/items/gear_tables.json
    ("gear", lambda: [str(TOOLS / "items" / "gen_gear.py"), "--check"], False, lambda: (TOOLS / "items" / "gen_gear.py").exists()),
    # Step 30: item icons + rarity frames
    ("art-items", lambda: _art_tool("gen_item_icons.py") + ["--check"], False, lambda: bool(_art_tool("gen_item_icons.py"))),
    # Step 20: creature art: committed manifests / atlases (clips, corpses, orphans, jitter)
    ("art-monsters", lambda: _art_tool("gen_monsters.py") + ["--check"], False, lambda: bool(_art_tool("gen_monsters.py"))),
    # Step 10: committed world outputs (header, hashes, meta schema, test file) — no regeneration
    ("world", lambda: [str(TOOLS / "worldgen" / "validate.py"), "--fast"], False,
     lambda: (TOOLS / "worldgen" / "validate.py").exists()),
    ("world-selftest", lambda: [str(TOOLS / "worldgen" / "selftest.py"), "--fast"], True,
     lambda: (TOOLS / "worldgen" / "selftest.py").exists()),
    # Step 13: overworld chunk graph (synthetic graph + reference Dijkstra)
    ("navgraph-selftest", lambda: [str(TOOLS / "worldgen" / "navgraph.py"), "--selftest"], False,
     lambda: (TOOLS / "worldgen" / "navgraph.py").exists()),
    # Step 18: XP curve anchors (balance.json progression) + save fixture copies in sync
    ("map-art", lambda: [str(TOOLS / "worldgen" / "make_map_art.py"), "--check"], False,
     lambda: (TOOLS / "worldgen" / "make_map_art.py").exists()),
    # Step 40: the committed Halvern scene maps and prologue markers match their builder
    ("scenes", lambda: [str(TOOLS / "worldgen" / "scenes" / "build_prologue.py"), "--check"], False,
     lambda: (TOOLS / "worldgen" / "scenes" / "build_prologue.py").exists()),
    # Step 41: the Mournvale block of world_overrides.json matches its builder
    ("scenes-mournvale", lambda: [str(TOOLS / "worldgen" / "scenes" / "build_mournvale.py"), "--check"], False,
     lambda: (TOOLS / "worldgen" / "scenes" / "build_mournvale.py").exists()),
    # Step 43: town buildings / catalogue, and the committed plot plans match the current world
    ("town-catalogue", lambda: [str(TOOLS / "worldgen" / "town_catalogue.py"), "--check"], False,
     lambda: (TOOLS / "worldgen" / "town_catalogue.py").exists()),
    ("town-plans", lambda: [str(TOOLS / "worldgen" / "town_planner.py"), "--check"], False,
     lambda: (TOOLS / "worldgen" / "town_planner.py").exists()),
    ("xp-curve", lambda: [str(TOOLS / "xp_curve.py"), "--check", "--fixture"], False,
     lambda: (TOOLS / "xp_curve.py").exists()),
    ("econ-model", lambda: [str(TOOLS / "econ_check.py")], False,
     lambda: (TOOLS / "econ_check.py").exists()),
    # Step 50 B: road graph validity, ETAs, and the ambush-loss estimate at default danger (3..8 % of trips)
    ("econ-trade", lambda: [str(TOOLS / "econ_trade_check.py")], False,
     lambda: (TOOLS / "econ_trade_check.py").exists()),
    # Step 53: raids per 100 days (8..25 at Normal), pacing caps and the Peaceful setting in the Python model
    ("raid-model", lambda: [str(TOOLS / "raid_check.py"), "--days", "100", "--runs", "20"], False,
     lambda: (TOOLS / "raid_check.py").exists()),
    # Step 53 B: the tension director gives about 30 events per 100 days, a third of them raids, none at Peaceful
    ("raid-director", lambda: [str(TOOLS / "raid_check.py"), "--days", "100", "--runs", "30", "--director"], False,
     lambda: (TOOLS / "raid_check.py").exists()),
]


def run_check(name: str, argv: list[str], verbose: bool) -> tuple[bool, str, float]:
    t0 = time.perf_counter()
    try:
        proc = subprocess.run([sys.executable, *argv], cwd=str(ROOT), capture_output=True, text=True,
                              encoding="utf-8", errors="replace", timeout=600)
    except (OSError, subprocess.TimeoutExpired) as ex:
        return False, f"could not run: {ex}", time.perf_counter() - t0
    out = (proc.stdout or "") + (proc.stderr or "")
    lines = [ln for ln in out.splitlines() if ln.strip()]
    last = lines[-1] if lines else "(no output)"
    ok = proc.returncode == 0
    if verbose or not ok:
        shown = lines if verbose else lines[-25:]
        for ln in shown:
            print(f"      {ln}")
    return ok, last, time.perf_counter() - t0


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description="Grave Sovereign: run all checks (Step 04)")
    ap.add_argument("--only", action="append", default=[], help="run only these checks (names or comma lists)")
    ap.add_argument("--fast", action="store_true", help="skip slow checks")
    ap.add_argument("-v", "--verbose", action="store_true", help="print full output of every check")
    args = ap.parse_args(argv)

    names = [c[0] for c in CHECKS]
    only = {n.strip() for item in args.only for n in item.split(",") if n.strip()}
    unknown = sorted(only - set(names))
    if unknown:
        print(f"unknown check(s): {', '.join(unknown)} (known: {', '.join(names)})")
        return 2

    failed = 0
    ran = 0
    for name, argv_fn, slow, cond in CHECKS:
        if only and name not in only:
            continue
        if args.fast and slow and name not in only:
            print(f"SKIP  {name:<14} --fast")
            continue
        if not cond():
            print(f"SKIP  {name:<14} not available yet")
            continue
        ran += 1
        print(f"....  {name:<14} running", flush=True)
        ok, last, secs = run_check(name, argv_fn(), args.verbose)
        print(f"{'PASS' if ok else 'FAIL'}  {name:<14} {last} ({secs:.1f} s)")
        if not ok:
            failed += 1
    if ran == 0:
        print("nothing ran")
        return 2
    print("ALL OK" if failed == 0 else f"FAILED: {failed}")
    return 0 if failed == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
