"""Step 42: reachability of every Greymoor placement, zone bands, and a source for every new item.

    python tools/check_greymoor.py
"""
from __future__ import annotations

import json
import math
import sys
from collections import deque
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tools"))
sys.path.insert(0, str(ROOT / "tools" / "worldgen"))
sys.path.insert(0, str(ROOT / "tools" / "worldgen" / "scenes"))

DATA = ROOT / "datafiles" / "data"


def load(path: Path):
    return json.loads(path.read_text(encoding="utf-8-sig"))


def floor_reach(mid: str):
    m = load(ROOT / "datafiles" / "world" / "maps" / f"{mid}.json")
    rows = m["rows"]
    start = tuple(m["entrances"][0]["at"])
    seen = {start}
    q = deque([start])
    while q:
        x, y = q.popleft()
        for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
            n = (x + dx, y + dy)
            if n not in seen and 0 <= n[1] < len(rows) and 0 <= n[0] < len(rows[0]) and rows[n[1]][n[0]] != "#":
                seen.add(n)
                q.append(n)
    return seen


def main() -> int:
    from build_greymoor import Ground

    g = Ground()
    rows = load(DATA / "greymoor.json")["rows"]
    small = {m: floor_reach(m) for m in ("hollow_crypt", "weeping_barrow")}
    bad: list[str] = []

    def reachable(mp: str, x: int, y: int) -> bool:
        if mp == "overworld":
            return g.reach(x, y) >= 0
        return (x, y) in small[mp]

    places = [(r["id"], r["map"], r["x"], r["y"]) for r in rows if r["kind"] in ("npc", "pack", "portal", "gate", "station", "shrine", "stash")]
    places += [(r["id"], r["map_id"], r["tile_x"], r["tile_y"]) for r in load(DATA / "containers.json")["rows"] if r["id"].startswith("gm_")]
    for rid, mp, x, y in places:
        if not reachable(mp, x, y):
            bad.append(f"unreachable: {rid} on {mp} at {x},{y}")

    meta = {z["id"]: z for z in g.meta["spawn_zones"]}
    bands = []
    for z in (r for r in rows if r["kind"] == "zone"):
        lo, hi = z["levels"]
        if not (1 <= lo <= hi <= 10):
            bad.append(f"band outside 1-10: {z['id']} {lo}-{hi}")
        m = meta[z["id"]]
        bands.append((math.hypot(m["x"] - 378, m["y"] - 1618), (lo + hi) / 2, z["zone"]))
    bands.sort()
    third = len(bands) // 3
    means = [sum(b[1] for b in bands[i * third:(i + 1) * third]) / third for i in range(3)]
    if not means[0] < means[1] < means[2]:
        bad.append(f"levels do not rise away from Mournvale: {means}")

    tables = (DATA / "loot_tables.json").read_text(encoding="utf-8-sig") + (DATA / "shops.json").read_text(encoding="utf-8-sig")
    for item in ("barrow_key", "tome_leather_scrap", "lore_page_1", "lore_page_2", "lore_page_3", "crowfoot_cleaver", "wardens_vigil"):
        if f'"{item}"' not in tables:
            bad.append(f"orphan item: {item}")

    cx = next(r for r in rows if r["id"] == "crypt_cairn")
    print(f"awakening -> Hollow Crypt: {g.reach(cx['x'], cx['y'])} walking tiles")
    print(f"zones: {len(bands)}; mean level by distance thirds: " + ", ".join(f"{v:.1f}" for v in means))
    print(f"placements checked: {len(places)}")
    for line in bad:
        print("ERROR " + line)
    print("check_greymoor: " + ("OK" if not bad else f"{len(bad)} errors"))
    return 1 if bad else 0


if __name__ == "__main__":
    raise SystemExit(main())
