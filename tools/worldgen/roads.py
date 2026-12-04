"""roads.py — Part B roads (Step 10): A* between settlements over terrain cost, coarse search on a downsampled grid
then refinement inside a corridor, junction snapping (existing road ×road_factor), road terrain, graph export.
Design: docs/systems/worldgen.md (A* strategy).
"""
from __future__ import annotations

import heapq
import math

import numpy as np

from common import WorldGenError

SQ2 = math.sqrt(2.0)
INF = math.inf
NB = ((1, 0, 1.0), (-1, 0, 1.0), (0, 1, 1.0), (0, -1, 1.0),
      (1, 1, SQ2), (-1, 1, SQ2), (1, -1, SQ2), (-1, -1, SQ2))
BLOCK_PEN = 30.0          # coarse: a blocked tile counts as this cost inside a mixed cell


def astar(cost: list, w: int, h: int, s: int, g: int, hw: float) -> list[int] | None:
    """8-neighbour A* on a flat cost list (INF = blocked, cost = per tile entered × step length).
    No corner cutting past blocked tiles. Deterministic tie-break (insertion counter). Returns flat indices."""
    if cost[s] == INF or cost[g] == INF:
        return None
    gx, gy = g % w, g // w
    gs = [INF] * (w * h)
    came = [-1] * (w * h)
    closed = bytearray(w * h)
    gs[s] = 0.0
    heap = [(0.0, 0, s)]
    cnt = 0
    pop, push = heapq.heappop, heapq.heappush
    while heap:
        _, _, i = pop(heap)
        if i == g:
            path = [g]
            while path[-1] != s:
                path.append(came[path[-1]])
            path.reverse()
            return path
        if closed[i]:
            continue
        closed[i] = 1
        x = i % w
        y = i // w
        gi = gs[i]
        for dx, dy, d in NB:
            nx = x + dx
            ny = y + dy
            if nx < 0 or ny < 0 or nx >= w or ny >= h:
                continue
            n = ny * w + nx
            if closed[n]:
                continue
            c = cost[n]
            if c == INF:
                continue
            if dx and dy and (cost[y * w + nx] == INF or cost[ny * w + x] == INF):
                continue
            ng = gi + c * d
            if ng < gs[n]:
                gs[n] = ng
                came[n] = i
                ax = nx - gx if nx > gx else gx - nx
                ay = ny - gy if ny > gy else gy - ny
                hh = (ax + ay + (SQ2 - 2.0) * (ax if ax < ay else ay)) * hw
                cnt += 1
                push(heap, (ng + hh, cnt, n))
    return None


class RoadBuilder:
    def __init__(self, W) -> None:
        self.W = W
        self.cfg = W.bp["roads"]
        S = W.size
        self.S = S
        self.f = int(self.cfg["coarse"])
        T = W.T
        t = W.terrain
        solid = T.solid[t] | W.T_obj_solid
        base = T.move_cost[t].astype(np.float32)
        base = np.where(T.water_depth[t] == 1, base * np.float32(self.cfg["shallow_factor"]), base)
        base = base + np.float32(self.cfg["slope_cost"]) * W.slope
        self.cost = np.where(solid | W.band, np.float32(np.inf), base).astype(np.float32)
        self.road = np.zeros((S, S), dtype=bool)
        self.road_class = np.zeros((S, S), dtype=np.uint8)     # 1 dirt, 2 cobble
        self.owner_r = np.full(S * S, -1, dtype=np.int32)
        self.owner_i = np.full(S * S, -1, dtype=np.int32)
        self.routes: list[dict] = []
        self._coarse_all()

    # ---------------------------------------------------------------- coarse grid
    def _coarse_cells(self, cost_block: np.ndarray) -> np.ndarray:
        f = self.f
        blocked = np.isinf(cost_block)
        v = np.where(blocked, np.float32(BLOCK_PEN), cost_block)
        h, w = cost_block.shape
        m = v.reshape(h // f, f, w // f, f).mean(axis=(1, 3))
        fb = blocked.reshape(h // f, f, w // f, f).mean(axis=(1, 3))
        return np.where(fb > 0.8, np.inf, m).astype(np.float64)

    def _coarse_all(self) -> None:
        self.cc = self._coarse_cells(self.cost)
        self.wc = self.S // self.f

    def _coarse_update(self, tiles: np.ndarray) -> None:
        f = self.f
        cys = np.unique(tiles // self.S // f)
        for cy in cys.tolist():
            row = tiles[(tiles // self.S) // f == cy]
            cxs = np.unique((row % self.S) // f)
            blk = self.cost[cy * f:(cy + 1) * f, :]
            cells = self._coarse_cells(blk)[0]
            self.cc[cy, cxs] = cells[cxs]

    # ---------------------------------------------------------------- routing
    def route(self, a: tuple[int, int], b: tuple[int, int]) -> list[int]:
        """Full-resolution path (flat tile indices) from a to b."""
        S, f = self.S, self.f
        ccl = self.cc.ravel().tolist()
        wc = self.wc
        sa = (a[1] // f) * wc + a[0] // f
        sb = (b[1] // f) * wc + b[0] // f
        ccl[sa] = min(ccl[sa], 1.0) if ccl[sa] != INF else 1.0
        ccl[sb] = min(ccl[sb], 1.0) if ccl[sb] != INF else 1.0
        hw = float(self.cfg["heuristic"])
        cpath = astar(ccl, wc, wc, sa, sb, hw)
        if cpath is None:
            raise WorldGenError(f"roads :: no coarse route between {a} and {b}")
        cmask = np.zeros((wc, wc), dtype=bool)
        cp = np.array(cpath)
        cmask[cp // wc, cp % wc] = True
        for widen in (1, 4, 16):
            r = int(math.ceil(self.cfg["corridor"] * widen / f))
            m = cmask.copy()
            for _ in range(r):
                m = _dilate8(m)
            path = self._refine(m, a, b, hw)
            if path is not None:
                return path
        raise WorldGenError(f"roads :: no full-resolution route between {a} and {b} (corridor up to "
                            f"±{self.cfg['corridor'] * 16} tiles)")

    def _refine(self, cmask: np.ndarray, a, b, hw: float) -> list[int] | None:
        f, S = self.f, self.S
        ys, xs = np.nonzero(cmask)
        x0, x1 = int(xs.min()) * f, int(xs.max() + 1) * f
        y0, y1 = int(ys.min()) * f, int(ys.max() + 1) * f
        x0, y0 = min(x0, a[0], b[0]), min(y0, a[1], b[1])
        x1, y1 = max(x1, a[0] + 1, b[0] + 1), max(y1, a[1] + 1, b[1] + 1)
        sub = self.cost[y0:y1, x0:x1].copy()
        cm = np.repeat(np.repeat(cmask, f, axis=0), f, axis=1)[y0:y1, x0:x1]
        sub[~cm] = np.inf
        lw, lh = x1 - x0, y1 - y0
        sub[a[1] - y0, a[0] - x0] = min(float(sub[a[1] - y0, a[0] - x0]), 1.0) \
            if np.isfinite(sub[a[1] - y0, a[0] - x0]) else 1.0
        sub[b[1] - y0, b[0] - x0] = 1.0 if not np.isfinite(sub[b[1] - y0, b[0] - x0]) else sub[b[1] - y0, b[0] - x0]
        lp = astar(sub.ravel().tolist(), lw, lh, (a[1] - y0) * lw + (a[0] - x0), (b[1] - y0) * lw + (b[0] - x0), hw)
        if lp is None:
            return None
        lp = np.array(lp, dtype=np.int64)
        return ((lp // lw + y0) * S + (lp % lw + x0)).tolist()

    # ---------------------------------------------------------------- carving + graph bookkeeping
    def add_route(self, path: list[int], na: str, nb: str, cls: int) -> None:
        """Record a route (before carving: computes which parts run on existing roads)."""
        p = np.array(path, dtype=np.int64)
        on = self.owner_r[p] >= 0
        rid = len(self.routes)
        self.routes.append({"id": rid, "path": p, "a": na, "b": nb, "cls": cls, "on": on,
                            "own_r": self.owner_r[p].copy(), "own_i": self.owner_i[p].copy()})
        # carve: centerline + width
        S = self.S
        wdt = int(self.cfg["cobble_width"] if cls == 2 else self.cfg["dirt_width"])
        ys, xs = p // S, p % S
        tiles = [p]
        if wdt >= 2:
            tiles.append(np.clip(ys, 0, S - 1) * S + np.clip(xs + 1, 0, S - 1))
            tiles.append(np.clip(ys + 1, 0, S - 1) * S + np.clip(xs, 0, S - 1))
        if wdt >= 3:
            tiles.append(np.clip(ys, 0, S - 1) * S + np.clip(xs - 1, 0, S - 1))
            tiles.append(np.clip(ys - 1, 0, S - 1) * S + np.clip(xs, 0, S - 1))
        allt = np.unique(np.concatenate(tiles))
        flat_cost = self.cost.ravel()
        ok = np.isfinite(flat_cost[allt]) | np.isin(allt, p)
        allt = allt[ok]
        rf = self.road.ravel()
        newt = allt[~rf[allt]]
        flat_cost[newt] *= np.float32(self.cfg["road_factor"])
        rf[allt] = True
        rc = self.road_class.ravel()
        rc[allt] = np.maximum(rc[allt], cls)
        # 4-connect diagonal steps of the centerline
        self._coarse_update(allt)
        # owner (nearest centerline) painted on the 3×3 neighbourhood, first writer wins
        for dy in (-1, 0, 1):
            for dx in (-1, 0, 1):
                q = np.clip(ys + dy, 0, S - 1) * S + np.clip(xs + dx, 0, S - 1)
                free = self.owner_r[q] < 0
                qf = q[free]
                idx = np.flatnonzero(free)
                self.owner_r[qf] = rid
                self.owner_i[qf] = idx

    def build_graph(self, settlements: list[dict]) -> dict:
        """Nodes (settlements, junctions) and edges (polyline pieces between them)."""
        S = self.S
        nodes: dict[str, dict] = {}
        for s in settlements:
            nodes[s["id"]] = {"id": s["id"], "kind": "settlement", "x": s["x"], "y": s["y"]}
        jkey: dict[tuple[int, int], str] = {}
        splits: dict[int, dict[int, str]] = {r["id"]: {} for r in self.routes}
        pieces: list[tuple[int, int, int, str, str]] = []      # (route, k0, k1, node0, node1)
        connectors: list[tuple[str, str]] = []

        def junction(r: int, i: int) -> str:
            R = self.routes[r]
            if i <= 0:
                return R["a"]
            if i >= len(R["path"]) - 1:
                return R["b"]
            key = (r, i)
            if key not in jkey:
                jid = f"j{len(jkey) + 1:03d}"
                jkey[key] = jid
                t = int(R["path"][i])
                nodes[jid] = {"id": jid, "kind": "junction", "x": t % S, "y": t // S}
            splits[r][i] = jkey[key]
            return jkey[key]

        for R in self.routes:
            on = R["on"]
            n = len(on)
            k = 0
            prev_node = R["a"]
            prev_k = 0
            while k < n:
                if on[k]:
                    k0 = k
                    while k < n and on[k]:
                        k += 1
                    k1 = k - 1
                    jin = junction(int(R["own_r"][k0]), int(R["own_i"][k0]))
                    if k0 > prev_k or (k0 == 0 and prev_node != jin):
                        if k0 > prev_k:
                            pieces.append((R["id"], prev_k, k0, prev_node, jin))
                        else:
                            connectors.append((prev_node, jin))
                    jout = junction(int(R["own_r"][k1]), int(R["own_i"][k1]))
                    if k1 == n - 1:
                        if jout != R["b"]:
                            connectors.append((jout, R["b"]))
                        prev_node, prev_k = R["b"], n - 1
                    else:
                        prev_node, prev_k = jout, k1
                else:
                    k += 1
            if prev_k < n - 1:
                pieces.append((R["id"], prev_k, n - 1, prev_node, R["b"]))
        edges = []
        W = self.W
        for r, k0, k1, n0, n1 in pieces:
            R = self.routes[r]
            cuts = sorted(i for i in splits[r] if k0 < i < k1)
            bounds = [k0] + cuts + [k1]
            names = [n0] + [splits[r][i] for i in cuts] + [n1]
            for j in range(len(bounds) - 1):
                seg = R["path"][bounds[j]:bounds[j + 1] + 1]
                if names[j] == names[j + 1] and len(seg) < 3:
                    continue
                edges.append(self._edge(seg, names[j], names[j + 1], R["cls"], nodes))
        for a, b in connectors:
            na, nb = nodes[a], nodes[b]
            seg = np.array([na["y"] * S + na["x"], nb["y"] * S + nb["x"]], dtype=np.int64)
            edges.append(self._edge(seg, a, b, 1, nodes))
        for i, e in enumerate(edges):
            e["id"] = f"road_{i + 1:03d}"
        return {"nodes": [nodes[k] for k in sorted(nodes)], "edges": edges}

    def _edge(self, seg: np.ndarray, a: str, b: str, cls: int, nodes: dict) -> dict:
        S = self.S
        xs, ys = (seg % S).astype(np.float64), (seg // S).astype(np.float64)
        length = float(np.hypot(np.diff(xs), np.diff(ys)).sum())
        t = self.W.terrain.ravel()[seg]
        ford = self.W.T.water_depth[t] == 1
        fords = [[int(seg[i] % S), int(seg[i] // S)] for i in np.flatnonzero(ford & ~np.roll(ford, 1))]
        step = max(1, len(seg) // 48)
        keep = list(range(0, len(seg), step))
        if keep[-1] != len(seg) - 1:
            keep.append(len(seg) - 1)
        return {"a": a, "b": b, "class": "cobble" if cls == 2 else "dirt", "length": int(round(length)),
                "polyline": [[int(seg[i] % S), int(seg[i] // S)] for i in keep], "fords": fords,
                "ford_count": len(fords)}

    def write_terrain(self) -> None:
        W = self.W
        cob, dirt = W.tid("road_cobble"), W.tid("road_dirt")
        road = self.road
        # 4-connect the road mask where it stepped diagonally (only onto passable land)
        land = ~W.T.solid[W.terrain] & (W.T.water_depth[W.terrain] == 0)
        import hydro
        fixed = hydro.fix_diagonals(road) & (land | road)
        newly = fixed & ~road
        self.road_class[newly] = 1
        self.road = fixed
        dry = self.road & (W.T.water_depth[W.terrain] == 0) & ~W.T.solid[W.terrain]
        W.terrain[dry & (self.road_class == 2)] = cob
        W.terrain[dry & (self.road_class == 1)] = dirt
        W.road = self.road


def _dilate8(m: np.ndarray) -> np.ndarray:
    o = m.copy()
    o[1:, :] |= m[:-1, :]
    o[:-1, :] |= m[1:, :]
    o[:, 1:] |= o[:, :-1].copy()
    o[:, :-1] |= o[:, 1:].copy()
    return o


def graph_distance(graph: dict, src: str, dst: str) -> float:
    adj: dict[str, list[tuple[str, float]]] = {}
    for e in graph["edges"]:
        adj.setdefault(e["a"], []).append((e["b"], e["length"]))
        adj.setdefault(e["b"], []).append((e["a"], e["length"]))
    dist = {src: 0.0}
    heap = [(0.0, src)]
    while heap:
        d, u = heapq.heappop(heap)
        if u == dst:
            return d
        if d > dist.get(u, INF):
            continue
        for v, l in adj.get(u, []):
            nd = d + l
            if nd < dist.get(v, INF):
                dist[v] = nd
                heapq.heappush(heap, (nd, v))
    return INF


def graph_components(graph: dict, ids: list[str]) -> int:
    parent = {n["id"]: n["id"] for n in graph["nodes"]}

    def find(x):
        while parent[x] != x:
            parent[x] = parent[parent[x]]
            x = parent[x]
        return x
    for e in graph["edges"]:
        ra, rb = find(e["a"]), find(e["b"])
        if ra != rb:
            parent[max(ra, rb)] = min(ra, rb)
    return len({find(i) for i in ids if i in parent})


def plan_edges(settlements: list[dict], cfg: dict, extra: list[tuple[str, str]]) -> list[tuple[str, str]]:
    """Pairs to connect: MST + k nearest (k by tier) + capital ↔ every tier-4+ + extra pairs."""
    n = len(settlements)
    xy = np.array([[s["x"], s["y"]] for s in settlements], dtype=np.float64)
    d = np.hypot(xy[:, None, 0] - xy[None, :, 0], xy[:, None, 1] - xy[None, :, 1])
    pairs: set[tuple[int, int]] = set()
    # Kruskal MST
    cand = sorted((float(d[i, j]), i, j) for i in range(n) for j in range(i + 1, n))
    parent = list(range(n))

    def find(x):
        while parent[x] != x:
            parent[x] = parent[parent[x]]
            x = parent[x]
        return x
    for _, i, j in cand:
        ri, rj = find(i), find(j)
        if ri != rj:
            parent[max(ri, rj)] = min(ri, rj)
            pairs.add((i, j))
    for i, s in enumerate(settlements):
        k = int(cfg["k_near_large"] if s["tier"] >= 3 else cfg["k_near_small"])
        order = [j for j in np.argsort(d[i], kind="stable").tolist() if j != i][:k]
        for j in order:
            pairs.add((min(i, j), max(i, j)))
    caps = [i for i, s in enumerate(settlements) if s["tier"] == 5]
    for c in caps:
        for j, s in enumerate(settlements):
            if j != c and s["tier"] >= 4:
                pairs.add((min(c, j), max(c, j)))
    idx = {s["id"]: i for i, s in enumerate(settlements)}
    for a, b in extra:
        if a in idx and b in idx and a != b:
            i, j = idx[a], idx[b]
            pairs.add((min(i, j), max(i, j)))
    cmin = int(cfg["cobble_min_tier"])

    def key(p):
        i, j = p
        cob = settlements[i]["tier"] >= cmin and settlements[j]["tier"] >= cmin
        return (0 if cob else 1, round(float(d[i, j]), 3), settlements[i]["id"], settlements[j]["id"])
    return [(settlements[i]["id"], settlements[j]["id"]) for i, j in sorted(pairs, key=key)]


def build_roads(W, settlements: list[dict], extra: list[tuple[str, str]]) -> dict:
    rb = RoadBuilder(W)
    by_id = {s["id"]: s for s in settlements}
    cmin = int(W.bp["roads"]["cobble_min_tier"])
    for a, b in plan_edges(settlements, W.bp["roads"], extra):
        sa, sb = by_id[a], by_id[b]
        path = rb.route((sa["x"], sa["y"]), (sb["x"], sb["y"]))
        cls = 2 if sa["tier"] >= cmin and sb["tier"] >= cmin else 1
        rb.add_route(path, a, b, cls)
    rb.write_terrain()
    graph = rb.build_graph(settlements)
    W.road_class = rb.road_class
    return graph

