"""Step 42: summarises a `playlog` CSV (seconds,kind,detail,map,tile_x,tile_y,level).

    python tools/playtest_report.py <path to playlog.csv>
"""
from __future__ import annotations

import csv
import sys
from collections import Counter
from pathlib import Path

TARGET_MIN = {2: 5, 3: 15, 4: 30, 5: 45, 6: 65, 7: 90, 8: 110, 9: 130, 10: 150}
IDLE_S = 90


def main(argv: list[str]) -> int:
    if len(argv) != 1 or not Path(argv[0]).is_file():
        print(__doc__)
        return 1
    with open(argv[0], encoding="utf-8-sig", newline="") as f:
        rows = [r for r in csv.reader(f) if len(r) >= 7]
    if not rows:
        print("empty log")
        return 1
    print(f"session: {int(rows[-1][0]) / 60:.1f} min, {len(rows)} rows")
    print("\nlevel  minutes  target")
    for r in rows:
        if r[1] == "level" and int(r[2]) in TARGET_MIN:
            print(f"{int(r[2]):5d}  {int(r[0]) / 60:7.1f}  {TARGET_MIN[int(r[2])]:6d}")
    deaths = [r for r in rows if r[1] == "death"]
    print(f"\ndeaths: {len(deaths)}")
    cause = "?"
    for r in rows:
        if r[1] == "kill":
            cause = r[2]
        if r[1] == "death":
            print(f"  {int(r[0]) / 60:6.1f} min  {r[3]} {r[4]},{r[5]}  level {r[6]}  (last kill: {cause})")
    print(f"\nidle gaps over {IDLE_S} s:")
    gaps = [(int(a[0]), int(b[0]) - int(a[0]), a) for a, b in zip(rows, rows[1:]) if int(b[0]) - int(a[0]) > IDLE_S]
    for at, length, r in gaps:
        print(f"  {at / 60:6.1f} min  {length} s  {r[3]} {r[4]},{r[5]}")
    if not gaps:
        print("  none")
    print("\nkills: " + ", ".join(f"{k} {n}" for k, n in Counter(r[2] for r in rows if r[1] == "kill").most_common()))
    print("screens: " + ", ".join(f"{k} {n}" for k, n in Counter(r[2] for r in rows if r[1] == "screen").most_common()))
    print("pickups: " + str(sum(1 for r in rows if r[1] == "pickup")))
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
