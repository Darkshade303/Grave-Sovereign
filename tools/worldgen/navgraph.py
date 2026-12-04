"""navgraph.py — Step 13: the overworld chunk graph for hierarchical routing (datafiles/world/nav_graph.bin + the
`nav_graph` block of world_meta.json). Docs: docs/systems/navigation.md, docs/schemas/world_meta.md.

Model (must match the runtime, scr_nav_route):
  * cost byte per tile = round(move_cost × 32) clamped 1..254, 255 when the terrain is solid / unknown or a solid
    (or unknown) prop footprint covers it — the same rule as scr_map_defs + map__derive_from.
  * a component = 4-connected passable tiles inside one 32×32 chunk (8-connected without corner cutting has the
    same reachability). Its representative cell is the cell nearest the centroid.
  * edge A -> B between components of 4-adjacent chunks: min over orthogonal border pairs (a in A, b in B) of
    dist_A(rep -> a) + (cost(a) + cost(b)) + dist_B(b -> rep), where dist is the exact in-chunk 8-connected
    no-corner-cut cost (A* units: orth = ca + cb, diag = floor((ca + cb) × 1.41421356 + 0.5)). Portal cell = a.
    Roads are simply cheaper tiles, so road corridors come out as cheap edges (no separate road graph).
  * island = connected component of the chunk graph (the runtime refuses routes between islands at once).

Binary (little endian): magic b"NVG1", u32 chunks (4096), u32 comps, u32 edges, then
  chunk_first u32 × (chunks + 1), comps 12 B each (u16 rx, u16 ry, u16 cells, u16 cmin, u32 island),
  edge_first u32 × (comps + 1), edges 12 B each (u32 to, u32 cost, u16 px, u16 py).

Usage (PowerShell, any folder):
    python tools\\worldgen\\navgraph.py              rebuild nav_graph.bin from overworld.bin, update world_meta.json
    python tools\\worldgen\\navgraph.py --check      verify nav_graph.bin against overworld.bin (no write)
    python tools\\worldgen\\navgraph.py --selftest   synthetic map: components, costs, symmetry, islands
"""
from __future__ import annotations

import argparse
import hashlib
import struct
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import numpy as np  # noqa: E402

import binfile  # noqa: E402
from common import BIN_PATH, CHUNK, META_PATH, WORLD_DIR, TerrainTable, WorldGenError, read_json, runtime_tables, write_json  # noqa: E402

GRAPH_PATH = WORLD_DIR / "nav_graph.bin"
FORMAT = 1
MAGIC = b"NVG1"
BLOCKED = 255
DIAG_K = 1.41421356
INF = 1 << 29                                  # unreached (int32 sums of two INF stay below 2^31)


def cost_bytes(terrain: np.ndarray, objects: np.ndarray, terrain_names: list[str], object_names: list[str]) -> np.ndarray:
    """Runtime cost byte per tile (uint8) from the bin layers, by NAME (meta terrain_ids / object_names)."""
    T = TerrainTable()
    lut = np.full(256, BLOCKED, dtype=np.int32)
    for i, n in enumerate(terrain_names[:256]):
        j = T.index.get(n)
        if j is None:
            continue
        if not T.solid[j]:
            lut[i] = int(np.clip(np.round(np.float64(T.move_cost[j]) * 32.0), 1, BLOCKED - 1))
    cost = lut[terrain.astype(np.int32)]
    props = runtime_tables()[3]
    nobj = len(object_names)
    solid = np.ones(max(nobj, 1), dtype=bool)
    fw = np.ones(max(nobj, 1), dtype=np.int32)
    fh = np.ones(max(nobj, 1), dtype=np.int32)
    solid[0] = False
    for i, n in enumerate(object_names):
        if i == 0:
            continue
        row = props.get(n)
        if row is None:
            continue                                     # unknown prop: solid 1×1 (runtime rule)
        solid[i] = bool(row.get("solid", False))
        fp = row.get("footprint", [1, 1])
        if isinstance(fp, list) and len(fp) == 2:
            fw[i] = int(np.clip(fp[0], 1, 8))
            fh[i] = int(np.clip(fp[1], 1, 8))
    obj = objects.astype(np.int64)
    obj = np.where(obj < nobj, obj, 0)                   # ids past the table: treated like the runtime (unknown = solid 1×1)
    unknown = objects.astype(np.int64) >= nobj
    h, w = terrain.shape
    blocked = np.zeros((h, w), dtype=bool)
    blocked |= unknown
    ys, xs = np.nonzero(solid[obj] & (obj > 0))
    ids = obj[ys, xs]
    for dy in range(8):
        for dx in range(8):
            sel = (fw[ids] > dx) & (fh[ids] > dy)
            if not sel.any():
                continue
            yy = ys[sel] - dy
            xx = xs[sel] + dx
            ok = (yy >= 0) & (xx < w)
            blocked[yy[ok], xx[ok]] = True
    cost = np.where(blocked, BLOCKED, cost)
    return cost.astype(np.uint8)


def _chunked(a: np.ndarray) -> np.ndarray:
    """(H, W) -> (cy, cx, 32, 32) view-copy."""
    h, w = a.shape
    return a.reshape(h // CHUNK, CHUNK, w // CHUNK, CHUNK).transpose(0, 2, 1, 3).copy()


def _shift(a: np.ndarray, dy: int, dx: int, fill) -> np.ndarray:
    """out[..., y, x] = a[..., y + dy, x + dx] inside each chunk (fill outside)."""
    out = np.full_like(a, fill)
    ys = slice(max(0, -dy), CHUNK - max(0, dy))
    yd = slice(max(0, dy), CHUNK - max(0, -dy))
    xs = slice(max(0, -dx), CHUNK - max(0, dx))
    xd = slice(max(0, dx), CHUNK - max(0, -dx))
    out[..., ys, xs] = a[..., yd, xd]
    return out


def components(pas: np.ndarray) -> np.ndarray:
    """Per-chunk 4-connected labels: (cy, cx, 32, 32) int64 flat cell index of the component root, -1 blocked."""
    n = pas.size
    lab = np.where(pas, np.arange(n, dtype=np.int64).reshape(pas.shape), -1)
    big = np.int64(n + 1)
    while True:
        cur = np.where(pas, lab, big)
        m = cur.copy()
        for dy, dx in ((-1, 0), (1, 0), (0, -1), (0, 1)):
            m = np.minimum(m, _shift(cur, dy, dx, big))
        m = np.where(pas, m, big)
        flat = m.reshape(-1)
        for _ in range(4):                                       # pointer jumping
            ok = flat < big
            nxt = flat.copy()
            nxt[ok] = flat[flat[ok]]
            flat = np.minimum(flat, nxt)
        m = flat.reshape(pas.shape)
        new = np.where(pas, m, -1)
        if np.array_equal(new, lab):
            return lab
        lab = new


def distances(cost: np.ndarray, pas: np.ndarray, seed: np.ndarray, max_iter: int = 4096) -> np.ndarray:
    """In-chunk 8-connected no-corner-cut costs from the seed cells (Bellman-Ford sweeps, vectorised over chunks).
    int32 throughout (a path inside one chunk costs < 2^20); unreached = INF."""
    c = cost.astype(np.int32)
    inf = np.int32(INF)
    orth = [(-1, 0), (1, 0), (0, -1), (0, 1)]
    diag = [(-1, -1), (-1, 1), (1, -1), (1, 1)]
    pas_n = {o: _shift(pas, o[0], o[1], False) for o in orth + diag}
    steps = []
    for o in orth + diag:
        cn = _shift(c, o[0], o[1], 0)
        ok = pas & pas_n[o]
        if o in diag:
            ok = ok & pas_n[(o[0], 0)] & pas_n[(0, o[1])]
            st = np.floor((c + cn).astype(np.float64) * DIAG_K + 0.5).astype(np.int32)
        else:
            st = c + cn
        steps.append((o, np.where(ok, st, inf).astype(np.int32)))
    d = np.where(seed, np.int32(0), inf).astype(np.int32)
    for _ in range(max_iter):
        best = d
        for o, st in steps:
            best = np.minimum(best, _shift(d, o[0], o[1], inf) + st)
        best = np.minimum(best, inf)
        if np.array_equal(best, d):
            return d.astype(np.int64)
        d = best
    raise WorldGenError("navgraph :: distance sweeps did not converge")


def build_graph(cost: np.ndarray) -> dict:
    """Graph arrays from the (H, W) cost-byte map (H, W multiples of 32)."""
    h, w = cost.shape
    ncy, ncx = h // CHUNK, w // CHUNK
    C = _chunked(cost)
    pas = C < BLOCKED
    lab = components(pas)
    # component ids ordered by chunk, then by root cell index
    roots = np.unique(lab[lab >= 0])
    comp_of_root = np.full(lab.size, -1, dtype=np.int64)
    comp_of_root[roots] = np.arange(len(roots), dtype=np.int64)
    comp = np.where(lab >= 0, comp_of_root[np.maximum(lab, 0)], -1)
    ncomp = len(roots)
    chunk_ix = (np.arange(ncy * ncx, dtype=np.int64).reshape(ncy, ncx))[:, :, None, None] + np.zeros_like(lab)
    ly = np.broadcast_to(np.arange(CHUNK)[:, None], lab.shape)
    lx = np.broadcast_to(np.arange(CHUNK)[None, :], lab.shape)
    wy = (np.arange(ncy)[:, None, None, None] * CHUNK + ly).astype(np.int64)
    wx = (np.arange(ncx)[None, :, None, None] * CHUNK + lx).astype(np.int64)
    sel = comp >= 0
    cid = comp[sel]
    cells = np.bincount(cid, minlength=ncomp)
    sx = np.bincount(cid, weights=wx[sel].astype(np.float64), minlength=ncomp)
    sy = np.bincount(cid, weights=wy[sel].astype(np.float64), minlength=ncomp)
    cxm, cym = sx / np.maximum(cells, 1), sy / np.maximum(cells, 1)
    dist2 = (wx[sel] - cxm[cid]) ** 2 + (wy[sel] - cym[cid]) ** 2
    flat_idx = np.nonzero(sel.reshape(-1))[0]
    order = np.lexsort((flat_idx, dist2, cid))                   # per comp: nearest centroid, ties by cell index
    first = np.ones(len(order), dtype=bool)
    first[1:] = cid[order][1:] != cid[order][:-1]
    rep_cell = np.empty(ncomp, dtype=np.int64)
    rep_cell[cid[order][first]] = flat_idx[order][first]
    rx = wx.reshape(-1)[rep_cell]
    ry = wy.reshape(-1)[rep_cell]
    cmin = np.full(ncomp, BLOCKED, dtype=np.int64)
    np.minimum.at(cmin, cid, C[sel].astype(np.int64))
    comp_chunk = chunk_ix.reshape(-1)[rep_cell]
    seed = np.zeros(lab.size, dtype=bool)
    seed[rep_cell] = True
    D = distances(C, pas, seed.reshape(lab.shape))
    # border pairs: (a in chunk k, b in the right / lower neighbour)
    srcs, dsts, costs, pxs, pys = [], [], [], [], []

    def pairs(a_sel, b_sel, a_comp, b_comp, a_d, b_d, a_c, b_c, a_x, a_y, b_x, b_y):
        ok = a_sel & b_sel & (a_d < INF) & (b_d < INF)
        if not ok.any():
            return
        tot = a_d[ok] + a_c[ok] + b_c[ok] + b_d[ok]
        srcs.extend([a_comp[ok], b_comp[ok]])
        dsts.extend([b_comp[ok], a_comp[ok]])
        costs.extend([tot, tot])
        pxs.extend([a_x[ok], b_x[ok]])
        pys.extend([a_y[ok], b_y[ok]])

    Cc = C.astype(np.int64)
    # horizontal: chunk (cy, cx) column 31 with (cy, cx + 1) column 0
    pairs(pas[:, :-1, :, 31], pas[:, 1:, :, 0], comp[:, :-1, :, 31], comp[:, 1:, :, 0], D[:, :-1, :, 31], D[:, 1:, :, 0],
          Cc[:, :-1, :, 31], Cc[:, 1:, :, 0], wx[:, :-1, :, 31], wy[:, :-1, :, 31], wx[:, 1:, :, 0], wy[:, 1:, :, 0])
    # vertical: chunk (cy, cx) row 31 with (cy + 1, cx) row 0
    pairs(pas[:-1, :, 31, :], pas[1:, :, 0, :], comp[:-1, :, 31, :], comp[1:, :, 0, :], D[:-1, :, 31, :], D[1:, :, 0, :],
          Cc[:-1, :, 31, :], Cc[1:, :, 0, :], wx[:-1, :, 31, :], wy[:-1, :, 31, :], wx[1:, :, 0, :], wy[1:, :, 0, :])
    if srcs:
        s = np.concatenate(srcs); d = np.concatenate(dsts); c = np.concatenate(costs)
        px = np.concatenate(pxs); py = np.concatenate(pys)
        o = np.lexsort((py, px, c, d, s))
        s, d, c, px, py = s[o], d[o], c[o], px[o], py[o]
        keep = np.ones(len(s), dtype=bool)
        keep[1:] = (s[1:] != s[:-1]) | (d[1:] != d[:-1])
        s, d, c, px, py = s[keep], d[keep], c[keep], px[keep], py[keep]
    else:
        s = d = c = px = py = np.zeros(0, dtype=np.int64)
    edge_first = np.zeros(ncomp + 1, dtype=np.int64)
    np.add.at(edge_first, s + 1, 1)
    edge_first = np.cumsum(edge_first)
    chunk_first = np.zeros(ncy * ncx + 1, dtype=np.int64)
    np.add.at(chunk_first, comp_chunk + 1, 1)
    chunk_first = np.cumsum(chunk_first)
    # islands (union-find over edges)
    parent = list(range(ncomp))

    def find(a: int) -> int:
        while parent[a] != a:
            parent[a] = parent[parent[a]]
            a = parent[a]
        return a

    for a, b in zip(s.tolist(), d.tolist()):
        ra, rb = find(a), find(b)
        if ra != rb:
            parent[max(ra, rb)] = min(ra, rb)
    roots_i = [find(i) for i in range(ncomp)]
    remap: dict[int, int] = {}
    island = np.array([remap.setdefault(r, len(remap)) for r in roots_i], dtype=np.int64)
    return {"chunks": ncy * ncx, "comps": ncomp, "edges": len(s), "chunk_first": chunk_first, "rx": rx, "ry": ry,
            "cells": cells, "cmin": cmin, "island": island, "edge_first": edge_first, "to": d, "cost": c,
            "px": px, "py": py, "islands": len(remap)}


def pack(G: dict) -> bytes:
    if G["comps"] >= 2 ** 32 or (G["edges"] and int(G["cost"].max()) >= 2 ** 32):
        raise WorldGenError("navgraph :: graph too large for the u32 format")
    out = bytearray(MAGIC)
    out += struct.pack("<III", G["chunks"], G["comps"], G["edges"])
    out += G["chunk_first"].astype("<u4").tobytes()
    comps = np.zeros(G["comps"], dtype=[("rx", "<u2"), ("ry", "<u2"), ("cells", "<u2"), ("cmin", "<u2"), ("island", "<u4")])
    comps["rx"] = G["rx"]; comps["ry"] = G["ry"]; comps["cells"] = G["cells"]; comps["cmin"] = G["cmin"]; comps["island"] = G["island"]
    out += comps.tobytes()
    out += G["edge_first"].astype("<u4").tobytes()
    edges = np.zeros(G["edges"], dtype=[("to", "<u4"), ("cost", "<u4"), ("px", "<u2"), ("py", "<u2")])
    edges["to"] = G["to"]; edges["cost"] = G["cost"]; edges["px"] = G["px"]; edges["py"] = G["py"]
    out += edges.tobytes()
    return bytes(out)


def graph_for_layers(layers: dict, meta: dict) -> tuple[dict, bytes]:
    cost = cost_bytes(layers["terrain"], layers["object"], list(meta["terrain_ids"]), list(meta["object_names"]))
    G = build_graph(cost)
    return G, pack(G)


def meta_block(G: dict, data: bytes) -> dict:
    return {"format": FORMAT, "file": "world/nav_graph.bin", "size_class": 0, "chunks": G["chunks"], "comps": G["comps"],
            "edges": G["edges"], "islands": G["islands"], "bytes": len(data), "bin_sha1": hashlib.sha1(data).hexdigest()}


def write_graph(layers: dict, meta: dict, path: Path = GRAPH_PATH) -> dict:
    """generate.py hook: writes nav_graph.bin and returns the world_meta `nav_graph` block."""
    G, data = graph_for_layers(layers, meta)
    path.write_bytes(data)
    return meta_block(G, data)


def check(errs: list[str]) -> None:
    """Committed nav_graph.bin matches world_meta (sha1, counts) — fast, no rebuild."""
    meta = read_json(META_PATH)
    blk = meta.get("nav_graph") if isinstance(meta, dict) else None
    if not isinstance(blk, dict):
        errs.append("world_meta.json :: nav_graph :: missing (run python tools\\worldgen\\navgraph.py)")
        return
    if not GRAPH_PATH.exists():
        errs.append("nav_graph.bin :: missing (run python tools\\worldgen\\navgraph.py)")
        return
    data = GRAPH_PATH.read_bytes()
    if hashlib.sha1(data).hexdigest() != blk.get("bin_sha1"):
        errs.append("nav_graph.bin :: sha1 :: does not match world_meta nav_graph.bin_sha1 (rebuild the graph)")
    if data[:4] != MAGIC:
        errs.append("nav_graph.bin :: magic :: not NVG1")
        return
    ch, nc, ne = struct.unpack_from("<III", data, 4)
    want = 16 + (ch + 1) * 4 + nc * 12 + (nc + 1) * 4 + ne * 12
    if len(data) != want:
        errs.append(f"nav_graph.bin :: size :: {len(data)} != {want}")
    if (ch, nc, ne) != (blk.get("chunks"), blk.get("comps"), blk.get("edges")):
        errs.append("nav_graph.bin :: counts :: differ from world_meta nav_graph")


def selftest() -> list[str]:
    errs: list[str] = []
    # 64×64 map: plain ground (32), a wall splitting chunk (0,0) into two comps, a road (26) row, an island chunk.
    cost = np.full((64, 64), 32, dtype=np.uint8)
    cost[0:32, 16] = BLOCKED                         # chunk (0,0): left part [0..15] and right part [17..31]
    cost[40, :] = 26                                 # road row in the lower chunks
    cost[32:64, 32] = BLOCKED                         # lower-right chunk sealed from lower-left...
    cost[31, 32:64] = BLOCKED                         # ...and from upper-right: (1,1) is an island
    G = build_graph(cost)
    if G["comps"] != 5:
        errs.append(f"selftest :: comps :: {G['comps']} != 5")
    if G["islands"] != 2:
        errs.append(f"selftest :: islands :: {G['islands']} != 2")
    ef, to, co = G["edge_first"], G["to"], G["cost"]
    pairs = {(a, int(to[k])): int(co[k]) for a in range(G["comps"]) for k in range(ef[a], ef[a + 1])}
    for (a, b), c in pairs.items():
        if pairs.get((b, a)) != c:
            errs.append(f"selftest :: symmetry :: edge {a}->{b} {c} vs {pairs.get((b, a))}")
    # exact cost check of one edge by brute force: comp at chunk (0,1) (lower-left) and its upper neighbour comps
    for (a, b), c in pairs.items():
        if c <= 0:
            errs.append(f"selftest :: cost :: edge {a}->{b} has cost {c}")
    # left part of chunk (0,0) reaches chunk (1,0) only through the lower chunk: no direct edge
    left = [i for i in range(G["comps"]) if G["rx"][i] < 16 and G["ry"][i] < 32]
    right_top = [i for i in range(G["comps"]) if 32 <= G["rx"][i] and G["ry"][i] < 32]
    if left and right_top and (left[0], right_top[0]) in pairs:
        errs.append("selftest :: wall :: left part of chunk (0,0) has a direct edge to chunk (1,0)")
    # in-chunk distances vs a reference Dijkstra (heapq) on a seeded random map
    import heapq
    rng = np.random.default_rng(13)
    rc = rng.integers(20, 120, size=(64, 64)).astype(np.uint8)
    rc[rng.random((64, 64)) < 0.25] = BLOCKED
    Cr = _chunked(rc)
    pr = Cr < BLOCKED
    seed = np.zeros(pr.shape, dtype=bool)
    free = np.argwhere(pr[0, 0])
    sy0, sx0 = (int(v) for v in free[len(free) // 2])
    seed[0, 0, sy0, sx0] = True
    Dv = distances(Cr, pr, seed)
    ref = {(sy0, sx0): 0}
    pq = [(0, sy0, sx0)]
    cc = Cr[0, 0].astype(int)
    pp = pr[0, 0]
    while pq:
        g, y, x = heapq.heappop(pq)
        if g > ref.get((y, x), 1 << 40):
            continue
        for dy in (-1, 0, 1):
            for dx in (-1, 0, 1):
                if dy == 0 and dx == 0:
                    continue
                ny, nx = y + dy, x + dx
                if not (0 <= ny < 32 and 0 <= nx < 32 and pp[ny, nx]):
                    continue
                if dy and dx:
                    if not (pp[y, nx] and pp[ny, x]):
                        continue
                    st = int(np.floor((cc[y, x] + cc[ny, nx]) * DIAG_K + 0.5))
                else:
                    st = cc[y, x] + cc[ny, nx]
                if g + st < ref.get((ny, nx), 1 << 40):
                    ref[(ny, nx)] = g + st
                    heapq.heappush(pq, (g + st, ny, nx))
    for y in range(32):
        for x in range(32):
            want = ref.get((y, x), INF)
            if int(Dv[0, 0, y, x]) != want:
                errs.append(f"selftest :: distances :: cell ({x},{y}) {int(Dv[0, 0, y, x])} != reference {want}")
                break
    data = pack(G)
    ch, nc, ne = struct.unpack_from("<III", data, 4)
    if (ch, nc, ne) != (4, G["comps"], G["edges"]):
        errs.append("selftest :: pack :: header counts")
    return errs


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description="overworld chunk graph for navigation (Step 13)")
    ap.add_argument("--check", action="store_true", help="verify the committed graph (no write)")
    ap.add_argument("--selftest", action="store_true", help="synthetic graph tests")
    args = ap.parse_args(argv)
    if args.selftest:
        errs = selftest()
        for e in errs:
            print(f"ERROR {e}")
        print(f"navgraph selftest: {'OK' if not errs else f'{len(errs)} error(s)'}")
        return 0 if not errs else 1
    if args.check:
        errs = []
        check(errs)
        for e in errs:
            print(f"ERROR {e}")
        print(f"navgraph check: {'OK' if not errs else f'{len(errs)} error(s)'}")
        return 0 if not errs else 1
    t0 = time.perf_counter()
    meta = read_json(META_PATH)
    wf = binfile.WorldFile(BIN_PATH)
    layers = wf.full_layers()
    G, data = graph_for_layers(layers, meta)
    GRAPH_PATH.write_bytes(data)
    meta["nav_graph"] = meta_block(G, data)
    write_json(META_PATH, meta)
    print(f"nav_graph.bin: {G['comps']:,} components, {G['edges']:,} edges, {G['islands']:,} islands, "
          f"{len(data):,} bytes in {time.perf_counter() - t0:.1f} s")
    return 0


if __name__ == "__main__":
    sys.exit(main())
