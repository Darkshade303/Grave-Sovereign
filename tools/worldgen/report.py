"""report.py — world_meta.json and world_report.md builders (Step 10). Schemas: docs/schemas/world_meta.md."""
from __future__ import annotations

import numpy as np

from blueprint import TIER_KEYS

META_SCHEMA = 1


def region_rows(W) -> list[dict]:
    area = W.stats["region_area"]
    reach = W.stats["reach"]
    land = W.stats["passable"]
    rows = []
    ys8, xs8 = np.mgrid[0:W.size:8, 0:W.size:8]
    reg8 = W.region[::8, ::8]
    for i, r in enumerate(W.regions):
        k = i + 1
        sel = reg8 == k
        xs, ys = xs8[sel], ys8[sel]
        rows.append({
            "index": k, "id": r["id"], "name": r["name"], "name_key": f"world.region.{r['id']}", "macro": r["macro"], "theme": r["theme"],
            "levels": list(r["levels"]), "climate": r["climate"],
            "ambient_monsters": bool(r.get("ambient_monsters", True)), "start": bool(r.get("start", False)),
            "area": int(area[k]), "passable": int(land[k]), "reachable": int(reach[k]),
            "centroid": [int(np.median(xs)), int(np.median(ys))] if xs.size else [0, 0],
            "bbox": [int(xs.min()), int(ys.min()), int(xs.max() - xs.min() + 8), int(ys.max() - ys.min() + 8)]
            if xs.size else [0, 0, 0, 0],
            "counts": {kk: int(r["counts"][kk]) for kk in sorted(r["counts"])},
        })
    return rows


def build_meta(W, part: str, bin_sha: str, bp_sha: str, vers: dict, gen_version: int) -> dict:
    return {
        "schema": META_SCHEMA,
        "generator_version": gen_version,
        "seed": W.seed,
        "size": W.size,
        "parts": ["a"] if part == "a" else ["a", "b"],
        "hashes": {"overworld_bin_sha256": bin_sha, "blueprint_sha256": bp_sha},
        "versions": {k: vers[k] for k in sorted(vers)},
        "terrain_ids": list(W.T.names),
        "object_names": list(getattr(W, "object_names", [""])),
        "dressing_sha256": getattr(W, "dressing", {}).get("_sha256", ""),
        "portals": getattr(W, "portals", []),
        "entrances": getattr(W, "entrances", []),
        "start": {"x": int(W.start_xy[0]), "y": int(W.start_xy[1])},
        "regions": region_rows(W),
        "rivers": W.rivers,
        "lakes": W.lakes,
        "settlements": getattr(W, "settlements", []),
        "roads": getattr(W, "roads", {"nodes": [], "edges": []}),
        "pois": getattr(W, "pois", []),
        "shrines": getattr(W, "shrines", []),
        "resource_zones": getattr(W, "resource_zones", []),
        "spawn_zones": getattr(W, "spawn_zones", []),
        "structures": getattr(W, "structures", []),
        "overrides": getattr(W, "overrides_applied", []),
        "checks": [{"check": n, "value": v, "rule": r, "pass": bool(ok)} for n, v, r, ok in
                   getattr(W, "start_rows", [])],
    }


def build_report(W, part: str, bin_sha: str, bp_sha: str, vers: dict, timer, sizes: dict) -> str:
    L: list[str] = []
    L.append(f"# World report — seed {W.seed}, part {part.upper()}")
    L.append("")
    L.append(f"- overworld.bin SHA-256: `{bin_sha}`")
    L.append(f"- blueprint SHA-256: `{bp_sha}`")
    L.append("- versions: " + ", ".join(f"{k} {vers[k]}" for k in sorted(vers)))
    L.append("- output sizes: " + ", ".join(f"{k} {v:,} B" for k, v in sizes.items()))
    L.append(f"- total time: {timer.total():.1f} s")
    L.append("")
    L.append("## Regions")
    L.append("| # | id | macro | levels | area (tiles) | % map | passable | reachable | reach % |")
    L.append("|---|---|---|---|---|---|---|---|---|")
    for row in region_rows(W):
        pct = 100.0 * row["area"] / (W.size * W.size)
        rp = 100.0 * row["reachable"] / row["passable"] if row["passable"] else 0.0
        L.append(f"| {row['index']} | {row['id']} | {row['macro']} | {row['levels'][0]}–{row['levels'][1]} | "
                 f"{row['area']:,} | {pct:.1f} | {row['passable']:,} | {row['reachable']:,} | {rp:.1f} |")
    L.append("")
    if getattr(W, "start_rows", None):
        L.append("## Checks (counts, start area, connectivity)")
        L.append("| check | value | rule | result |")
        L.append("|---|---|---|---|")
        for n, v, r, ok in W.start_rows:
            L.append(f"| {n} | {v} | {r} | {'PASS' if ok else '**FAIL**'} |")
        L.append("")
        L.append("## Settlements")
        L.append("| id | name | tier | region | x, y | radius | gates |")
        L.append("|---|---|---|---|---|---|---|")
        for s_ in W.settlements:
            L.append(f"| {s_['id']} | {s_['name'] or '—'} | {s_['tier']} {s_['tier_name']} | {s_['region']} | "
                     f"{s_['x']}, {s_['y']} | {s_['radius']} | {len(s_.get('gates', []))} |")
        L.append("")
        rd = W.roads
        tl = sum(e["length"] for e in rd["edges"])
        cob = sum(e["length"] for e in rd["edges"] if e["class"] == "cobble")
        L.append(f"## Roads\n- nodes {len(rd['nodes'])} ({sum(1 for n in rd['nodes'] if n['kind'] == 'junction')} "
                 f"junctions), edges {len(rd['edges'])}, length {tl:,} tiles (cobble {cob:,}), fords "
                 f"{sum(e['ford_count'] for e in rd['edges'])}, road tiles {int(W.road.sum()):,}")
        L.append("")
        kinds: dict[str, int] = {}
        for p in W.pois:
            kinds[p["kind"]] = kinds.get(p["kind"], 0) + 1
        L.append("## POIs and zones")
        L.append("- POIs: " + ", ".join(f"{k} {kinds[k]}" for k in sorted(kinds)) + f"; shrines {len(W.shrines)}")
        rk: dict[str, int] = {}
        for z in W.resource_zones:
            rk[z["kind"]] = rk.get(z["kind"], 0) + 1
        L.append("- resource zones: " + ", ".join(f"{k} {rk[k]}" for k in sorted(rk))
                 + f"; props placed {int((W.object > 0).sum()):,}")
        L.append(f"- spawn zones: {len(W.spawn_zones)}")
        L.append("")
        L.append("### Level coverage (zones whose level range includes the level)")
        hist = W.level_hist
        L.append("| levels | zones per level |")
        L.append("|---|---|")
        for a in range(1, 101, 10):
            L.append(f"| {a}–{a + 9} | " + " ".join(str(int(v)) for v in hist[a:a + 10]) + " |")
        L.append("")
        if W.overrides_applied:
            L.append("## Overrides applied")
            for o in W.overrides_applied:
                L.append(f"- {o}")
            L.append("")
    L.append("## Settlement and feature plan (blueprint counts)")
    keys = list(TIER_KEYS) + ["dungeons", "camps", "shrines", "nests", "spawn_zones"]
    L.append("| region | " + " | ".join(keys) + " |")
    L.append("|---|" + "---|" * len(keys))
    tot = {k: 0 for k in keys}
    for r in W.regions:
        c = r["counts"]
        for k in keys:
            tot[k] += int(c[k])
        L.append(f"| {r['id']} | " + " | ".join(str(c[k]) for k in keys) + " |")
    L.append("| **total** | " + " | ".join(f"**{tot[k]}**" for k in keys) + " |")
    L.append("")
    L.append("## Terrain histogram")
    hist = np.bincount(W.terrain.ravel(), minlength=len(W.T.names))
    L.append("| terrain | tiles | % |")
    L.append("|---|---|---|")
    for i, n in enumerate(W.T.names):
        if hist[i]:
            L.append(f"| {n} | {int(hist[i]):,} | {100.0 * hist[i] / W.terrain.size:.2f} |")
    L.append("")
    L.append("## Water")
    L.append(f"- ocean tiles: {int(W.ocean.sum()):,}; lakes: {len(W.lakes)} ({sum(l['area'] for l in W.lakes):,} tiles)")
    L.append(f"- rivers: {len(W.rivers)}; river tiles {int(W.river.sum()):,}; fords {sum(len(r['fords']) for r in W.rivers)}")
    if W.rivers:
        L.append("")
        L.append("| river | length | max width | mouth | joins | fords |")
        L.append("|---|---|---|---|---|---|")
        for r in W.rivers:
            L.append(f"| {r['id']} | {r['length']} | {r['width_max']} | {r['mouth']} | {r['joins'] or '—'} | "
                     f"{len(r['fords'])} |")
    L.append("")
    L.append("## Connectivity")
    st = W.stats
    L.append(f"- start tile: {W.start_xy} (region {W.regions[int(W.region[W.start_xy[1], W.start_xy[0]]) - 1]['id']})")
    L.append(f"- cliff tiles: {st['cliff_tiles']:,} (raw contour {st['cliff_raw']:,}, the rest cut as ramps)")
    L.append(f"- breached tiles: {st['breached']}; components {st['components']}; remaining pockets ≥ min_pocket: "
             f"{st['pockets']} ({st['pocket_tiles']:,} passable tiles not reachable, incl. islands)")
    L.append(f"- result: **{'FAIL' if st['connect_fail'] else 'PASS'}**")
    for f in st["connect_fail"]:
        L.append(f"  - {f}")
    if W.warnings:
        L.append("")
        L.append("## Warnings")
        for w in W.warnings:
            L.append(f"- {w}")
    L.append("")
    L.append("## Timings")
    L.append("| stage | s |")
    L.append("|---|---|")
    for name, secs in timer.rows:
        L.append(f"| {name} | {secs:.2f} |")
    L.append("")
    return "\n".join(L)
