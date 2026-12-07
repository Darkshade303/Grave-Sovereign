r"""gear_visual_report.py (Step 33 B) - how much of the worn gear can be seen.

Usage: python tools\art\gear_visual_report.py
Prints one row per equipment slot (items, with icon, with a usable visual) and every problem; exit 1 below 100 %.
The rules are `gear_visual_problems` in tools/validate_data.py (check_all runs them there too).
"""
from __future__ import annotations

import sys
from pathlib import Path

TOOLS = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(TOOLS))
import validate_data as V  # noqa: E402

SLOTS = ("main_hand", "off_hand", "head", "chest", "legs", "boots", "gloves", "cloak", "amulet", "ring",
         "soul_vessel", "bag")


def main() -> int:
    problems = V.gear_visual_problems()
    rows = V._rows("items") + V._rows("items_gear")
    bad_icon = {rid for _, rid, field, _ in problems if field == "icon"}
    bad_look = {rid for _, rid, field, _ in problems if field.startswith("visual")}
    print(f"{'slot':<12} {'items':>5} {'icon':>6} {'visual':>8}  layers used")
    for slot in SLOTS:
        got = [r for r in rows if r.get("slot") == slot]
        n = len(got)
        icon = sum(1 for r in got if r["id"] not in bad_icon)
        if slot in V.GEAR_DRAWN_SLOTS:
            seen = sum(1 for r in got if r["id"] not in bad_look)
            styles = len({(r.get("visual") or {}).get("style") for r in got})
            print(f"{slot:<12} {n:>5} {100 * icon // max(1, n):>5}% {100 * seen // max(1, n):>7}%  {styles}")
        else:
            print(f"{slot:<12} {n:>5} {100 * icon // max(1, n):>5}% {'-':>8}  never drawn")
    for rel, rid, field, msg in problems:
        print(f"ERROR {rel} :: {rid} :: {field} :: {msg}")
    print(f"gear_visual_report: {len(problems)} problems")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
