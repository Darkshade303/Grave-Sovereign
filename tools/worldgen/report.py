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
            "index": k, "id": r["id"], "name": r["name"], "macro": r["macro"], "theme": r["theme"],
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
        "start": {"x": int(W.start_xy[0]), "y": int(W.start_xy[1])},
        "regions": region_rows(W),
        "rivers": W.rivers,
        "lakes": W.lakes,
        # Part B fills these (TODO(step-10b))
        "settlements": [], "roads": {"nodes": [], "edges": []}, "pois": [], "shrines": [],
        "resource_zones": [], "spawn_zones": [],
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
    L.append("## Settlement and feature plan (blueprint counts; placed in Part B)")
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
