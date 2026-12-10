"""Step 50 part B trade model check: the route graph, route danger and the ambush-loss estimate.

Reads the same files the game reads (world/world_meta.json roads, settlements, POIs and regions; data/towns.json,
data/balance.json econ.*, data/npc_classes.json, data/jobs.json) and checks:
  1. route validity: every edge is symmetric, joins two settlements, its polyline is continuous, and the ETA is the
     route length / wagon speed (the formula of scr_econ_trade.gml, econ_trade__edge_build);
  2. every town has at least one road neighbour (else it cannot trade);
  3. at default danger, the share of caravan round trips that lose cargo is inside 3..8 % (Monte Carlo of the
     ambush formula and the Step 45 fight resolver, with ASSUMED crews: rosters only exist at run time).
Route danger here samples the end towns' regions for the zone level (the game samples the region under the route),
so the loss share is an estimate. Usage:  python tools/econ_trade_check.py [trips_per_edge]
Exit code 1 when a check fails. Deterministic (seeded numpy Generator)."""
import heapq
import json
import math
import sys
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parent.parent
DATA = ROOT / "datafiles" / "data"
TILE = 16


def load(name):
    return json.loads((DATA / name).read_text(encoding="utf-8-sig"))


def decimate(pts, step):
    """Every `step`-th tile plus both ends (scr_econ_trade.gml: econ_trade__decimate)."""
    if len(pts) <= 2:
        return list(pts)
    out = [pts[0]] + [pts[i] for i in range(1, len(pts) - 1) if i % step == 0]
    out.append(pts[-1])
    return out


def path_len(pts):
    return sum(math.dist(pts[i - 1], pts[i]) for i in range(1, len(pts)))


def build_graph(meta):
    """Direct road neighbours: shortest road path that passes through no other settlement (Dijkstra per town)."""
    roads = meta["roads"]
    kind = {n["id"]: n["kind"] for n in roads["nodes"]}
    adj = {}
    for e in roads["edges"]:
        adj.setdefault(e["a"], []).append((e["b"], e, False))
        adj.setdefault(e["b"], []).append((e["a"], e, True))
    for k in adj:
        adj[k].sort(key=lambda r: (r[0], r[1]["id"]))
    towns = sorted(n["id"] for n in roads["nodes"] if n["kind"] == "settlement")
    edges = {}
    for s in towns:
        dist = {s: 0.0}
        prev = {}
        heap = [(0.0, s)]
        while heap:
            d, u = heapq.heappop(heap)
            if d > dist.get(u, math.inf):
                continue
            if u != s and kind.get(u) == "settlement":
                continue                                    # a town is an end point, never a way through
            for v, e, rev in adj.get(u, []):
                nd = d + max(1, e["length"])
                if nd < dist.get(v, math.inf) - 1e-9:
                    dist[v] = nd
                    prev[v] = (u, e, rev)
                    heapq.heappush(heap, (nd, v))
        for t in towns:
            if t == s or t not in prev:
                continue
            chain = []
            v = t
            while v != s:
                u, e, rev = prev[v]
                chain.append((e, rev))
                v = u
            chain.reverse()
            pts = []
            for e, rev in chain:
                pl = [tuple(p) for p in (reversed(e["polyline"]) if rev else e["polyline"])]
                if pts and pts[-1] == pl[0]:
                    pl = pl[1:]
                pts.extend(pl)
            edges[(s, t)] = {"tiles": dist[t], "pts": pts}
    return towns, edges


def main():
    trips = int(sys.argv[1]) if len(sys.argv) > 1 else 400
    meta = json.loads((ROOT / "datafiles" / "world" / "world_meta.json").read_text(encoding="utf-8-sig"))
    bal = load("balance.json")
    E = bal["econ"]
    C, R, D, A = E["caravan"], E["route"], E["danger"], E["ambush"]
    classes = {r["id"]: r for r in load("npc_classes.json")["rows"]}
    levels = bal["npc"]["level_ranges"]
    road = bal["sim"].get("road_speed", 1.25)
    speed = C["speed_px_s"]
    rows = {r["id"]: r for r in load("towns.json")["rows"]}
    settle = {s["id"]: s for s in meta["settlements"]}
    region_mid = {r["id"]: (r["levels"][0] + r["levels"][1]) / 2 for r in meta["regions"]}
    camps = [(p["x"], p["y"]) for p in meta["pois"] if p.get("subkind") == "outlaw_camp"]
    fails = []

    towns, raw = build_graph(meta)
    edges = {}
    for (a, b), e in raw.items():
        pts = decimate(e["pts"], R["decimate"])
        px = [(x * TILE + 8, y * TILE + 8) for x, y in pts]
        length = path_len(px)
        minutes = max(1, math.ceil(length / max(1, speed * road)))
        if minutes > R["max_days"] * 1440:
            continue
        edges[(a, b)] = {"pts": pts, "len": length, "min": minutes}
    # 1. validity
    for (a, b), e in edges.items():
        if (b, a) not in edges:
            fails.append(f"edge {a}>{b} has no way back")
        if a not in settle or b not in settle:
            fails.append(f"edge {a}>{b}: not two settlements")
        raw_pts = raw[(a, b)]["pts"]
        for i in range(1, len(raw_pts)):
            if max(abs(raw_pts[i][0] - raw_pts[i - 1][0]), abs(raw_pts[i][1] - raw_pts[i - 1][1])) > R["max_gap"]:
                fails.append(f"edge {a}>{b}: polyline jumps {raw_pts[i - 1]} -> {raw_pts[i]}")
                break
        straight = math.dist((raw_pts[0][0], raw_pts[0][1]), (raw_pts[-1][0], raw_pts[-1][1])) * TILE
        if e["len"] + TILE < straight:
            fails.append(f"edge {a}>{b}: shorter than the straight line")
    # 2. every town reachable
    deg = {t: 0 for t in towns}
    for (a, b) in edges:
        deg[a] += 1
    lonely = [t for t, n in deg.items() if n == 0]
    if lonely:
        fails.append(f"towns without a road neighbour: {lonely}")
    mins = sorted(e["min"] for e in edges.values())
    print(f"{len(edges)} directed edges between {len(towns)} towns; legs {mins[0]}..{mins[-1]} min, "
          f"median {mins[len(mins) // 2]} min; road neighbours per town {min(deg.values())}..{max(deg.values())}")

    # 3. danger and the ambush-loss estimate
    def danger(a, b, e):
        cs = 0.0
        for cx, cy in camps:
            dmin = min(math.dist((cx, cy), p) for p in e["pts"])
            cs += max(0.0, 1.0 - dmin / D["camp_radius"])
        lv = (region_mid.get(settle[a]["region"], 1) + region_mid.get(settle[b]["region"], 1)) / 2
        return min(1.0, max(0.0, D["base"] + D["camp"] * min(cs, D["camp_cap"]) + D["level"] * lv / 100)), lv

    def power(cls, lv, gear):
        c = classes[cls]
        s = sum(math.floor(c["base_stats"][i] + c["growth"][i] * (lv - 1)) for i in range(3))
        return max(1, s + lv * 2 + gear * 5)

    def fight(sa, sb, rng):
        """sim_fight_rounds: winner from the odds, then `rounds` of attrition; returns (winner, dead_a set)."""
        e = bal["sim"]["fight"]["exponent"]
        ta, tb = sum(sa), sum(sb)
        pa = ta ** e / (ta ** e + tb ** e)
        winner = 0 if rng.random() < pa else 1
        sides = [sorted([[p, p] for p in sa]), sorted([[p, p] for p in sb])]
        tot = [ta, tb]
        dead = [set(), set()]
        for _ in range(bal["sim"]["fight"]["rounds"]):
            for t in range(2):
                roll = rng.random()
                pool = tot[t] * (0.04 + 0.08 * roll) if t == winner else tot[t] * (0.22 + 0.18 * roll)
                for i, u in enumerate(sides[t]):
                    if pool <= 0:
                        break
                    if i in dead[t]:
                        continue
                    hit = min(pool, u[1])
                    u[1] -= hit
                    pool -= hit
                    if u[1] <= 0.0001:
                        dead[t].add(i)
        return winner, dead[0], sides[0]

    rng = np.random.default_rng(5050)
    legs = 0
    ambushes = 0
    losses = 0
    destroyed = 0
    lost_trips = 0
    trip_n = 0
    dangers = []
    for (a, b), e in sorted(edges.items()):
        d, lv = danger(a, b, e)
        dangers.append(d)
        tier = rows[a]["start_tier"]
        wagons = C["wagons_by_tier"][tier - 1]
        guards = max(C["guards_min"], min(C["guards_max"], 1 + wagons))
        lo, hi = levels["adventurer"][tier - 1]
        tlo, thi = levels["trade"][tier - 1]
        for _ in range(trips):
            crew = []                                     # the master stays with the wagon and does not fight
            for k in range(guards):
                crew.append(power("knight", int(rng.integers(lo, hi + 1)), max(1, tier - (k % 2))))
            g = sum(crew)
            t = d * A["threat_k"] * max(1, lv)
            p = d if g + t <= 0 else min(A["max"], max(0.0, d * (1 - g / (g + t))))
            lost = False
            trip_n += 1
            for _leg in range(2):                         # out and back: one check per leg (legs are < 1 day)
                legs += 1
                if rng.random() >= p:
                    continue
                ambushes += 1
                k = max(1, min(A["bandits_max"], math.ceil(t / A["bandit_unit"])))
                win, dead_crew, _ = fight(crew, [t / k] * k, rng)
                if win == 1:
                    losses += 1
                    lost = True
                    if len(dead_crew) == len(crew):         # every guard fell: the bandits take it all
                        destroyed += 1
                        break
            lost_trips += 1 if lost else 0
    share = lost_trips / max(1, trip_n)
    print(f"danger {min(dangers):.2f}..{max(dangers):.2f} (mean {sum(dangers) / len(dangers):.2f}); "
          f"ambushed {ambushes / max(1, legs) * 100:.1f}% of legs; cargo lost on {share * 100:.1f}% of round trips "
          f"({destroyed} destroyed of {losses} losses)")
    if not (0.03 <= share <= 0.08):
        fails.append(f"ambush loss {share * 100:.1f}% of trips is outside 3..8% (tune econ.danger.*)")
    for f in fails[:20]:
        print("FAIL:", f)
    print("TRADE CHECK", "FAILED" if fails else "OK")
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main())
