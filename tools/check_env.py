"""check_env.py — verify the Grave Sovereign development environment (Step 01).

Run from any folder:  python tools\\check_env.py
Prints one PASS / WARN / FAIL line per check, a fix hint for every FAIL, and `ENV OK` last when
nothing failed. Exit code 1 on any FAIL.
"""
from __future__ import annotations

import importlib
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent     # project folder (holds GraveSovereign.yyp)
PROJECT_FILE = "GraveSovereign.yyp"
MIN_PY = (3, 11)
MAX_TESTED_PY = (3, 15)

SCRIPT_FOLDERS = [
    "Core", "Data", "Input", "Render", "Assets", "Save", "Debug", "World", "Time", "Nav",
    "Actors", "Combat", "Magic", "Items", "UI", "Sim", "AI", "Society", "Economy", "Quests",
    "Story", "Audio", "Home",
]

REQUIRED_PATHS = [
    # IDE assets (Step 01 item 3)
    "objects/obj_boot/obj_boot.yy",
    "objects/obj_game/obj_game.yy",
    "rooms/rm_boot/rm_boot.yy",
    "rooms/rm_game/rm_game.yy",
    "scripts/scr_config/scr_config.gml",
    # Scaffolding (Step 01 item 9)
    "CLAUDE.md",
    "design/GAME_DESIGN.md",
    "docs/PROJECT_STATE.md",
    "docs/DEV_GUIDE.md",
    "docs/systems/bootstrap.md",
    "docs/schemas",
    "datafiles/data",
    "datafiles/art",
    "datafiles/world",
    "datafiles/audio",
    "datafiles/data/balance.json",          # Step 02 (replaced the Step 01 boot probe)
    "datafiles/data/text/en.json",
    "docs/systems/core.md",
    "docs/systems/events.md",
    "datafiles/data/input.json",            # Step 03
    "docs/systems/input.md",
    "docs/systems/camera_render.md",
    "docs/schemas/input.md",
    "objects/obj_game/Draw_76.gml",         # Post Draw: render_present
    "objects/obj_game/Other_75.gml",        # Async - System: gamepad hot-plug
    "tools/gml_lint.py",                    # Step 04
    "tools/validate_data.py",
    "tools/check_all.py",
    "tools/fixtures/lint",
    "docs/systems/dev_tools.md",
    "scripts/scr_dev_console/scr_dev_console.gml",
    "tools/requirements.txt",
    ".gitignore",
]

results: list[tuple[str, str, str]] = []   # (status, label, hint)


def report(status: str, label: str, hint: str = "") -> None:
    results.append((status, label, hint))
    line = f"{status:<4}  {label}"
    if status == "FAIL" and hint:
        line += f"\n      fix: {hint}"
    print(line)


def check_python() -> None:
    v = sys.version_info
    ver = f"{v.major}.{v.minor}.{v.micro}"
    if (v.major, v.minor) < MIN_PY:
        report("FAIL", f"Python {ver} (need >= 3.11)",
               "install Python 3.12 or 3.13 from python.org and tick 'Add python.exe to PATH'")
    elif (v.major, v.minor) > MAX_TESTED_PY:
        report("WARN", f"Python {ver} (newer than 3.15: untested)")
    else:
        report("PASS", f"Python {ver}")


def check_package(module: str, pip_name: str) -> None:
    try:
        mod = importlib.import_module(module)
    except Exception as exc:  # noqa: BLE001 - any import failure is a FAIL with a hint
        report("FAIL", f"{pip_name} importable ({type(exc).__name__})",
               "python -m pip install -r tools\\requirements.txt  "
               "(if pip starts compiling from source, stop: use a venv on a supported Python, Master Brief §8)")
        return
    report("PASS", f"{pip_name} {getattr(mod, '__version__', '?')}")


def check_paths() -> None:
    if (ROOT / PROJECT_FILE).is_file():
        report("PASS", PROJECT_FILE)
    else:
        report("FAIL", f"{PROJECT_FILE} not found in {ROOT}",
               "tools/ must sit inside the GameMaker project folder next to the .yyp")
    for rel in REQUIRED_PATHS:
        p = ROOT / rel
        if p.exists():
            report("PASS", rel)
        else:
            report("FAIL", f"{rel} missing", f"create it (see Step 01 items 3 and 9): {p}")


def check_script_folders() -> None:
    yyp = ROOT / PROJECT_FILE
    if not yyp.is_file():
        return
    text = yyp.read_text(encoding="utf-8-sig")
    missing = [f for f in SCRIPT_FOLDERS if f'"folderPath":"folders/Scripts/{f}.yy"' not in text]
    if missing:
        report("FAIL", f"IDE script folders missing: {', '.join(missing)}",
               "in GameMaker right-click Scripts -> Create -> Folder for each missing name")
    else:
        report("PASS", f"IDE script folders ({len(SCRIPT_FOLDERS)})")


def check_gitignore() -> None:
    gi = ROOT / ".gitignore"
    if not gi.is_file():
        return
    lines = [ln.strip() for ln in gi.read_text(encoding="utf-8-sig").splitlines()]
    if "tools/out/" in lines:
        report("PASS", ".gitignore ignores tools/out/")
    else:
        report("FAIL", ".gitignore does not ignore tools/out/", "add the line  tools/out/  to .gitignore")
    if any(ln.rstrip("/") == "datafiles" for ln in lines):
        report("FAIL", ".gitignore ignores datafiles/ (it must not)", "remove the datafiles line from .gitignore")


def ensure_out_dir() -> None:
    out = ROOT / "tools" / "out"
    if out.is_dir():
        report("PASS", "tools/out/")
    else:
        out.mkdir(parents=True, exist_ok=True)
        report("PASS", "tools/out/ (created now)")


def main() -> int:
    print(f"Grave Sovereign environment check — project root: {ROOT}")
    check_python()
    check_package("PIL", "pillow")
    check_package("numpy", "numpy")
    check_paths()
    check_script_folders()
    check_gitignore()
    ensure_out_dir()
    fails = sum(1 for s, _, _ in results if s == "FAIL")
    warns = sum(1 for s, _, _ in results if s == "WARN")
    if fails:
        print(f"ENV FAILED: {fails} failure(s), {warns} warning(s)")
        return 1
    print("ENV OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
