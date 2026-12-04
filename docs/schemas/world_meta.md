# Schema: `world_meta.json` (Step 10)

**File:** `datafiles/world/world_meta.json` (generated, committed) · **Written by:** `tools/worldgen/report.py` ·
**Validated by:** `tools/worldgen/validate.py` (`check_meta`), `tools/validate_data.py` · **Read by:** Step 11 runtime ·
**Owner step:** 10 · **Schema version:** 1. JSON is written with sorted keys (deterministic).

## Top level
| Field | Type | Meaning |
|---|---|---|
| `schema` | int | 1 |
| `generator_version`, `seed`, `size` | int | match the `overworld.bin` header |
| `parts` | [str] | `["a"]` after Part A, `["a", "b"]` after a full build |
| `hashes` | object | `overworld_bin_sha256`, `blueprint_sha256` (hex) |
| `versions` | object | `python`, `numpy`, `pillow`, `zlib` used for the build |
| `terrain_ids` | [str] | terrain id → name table used (manifest `blend_priority`); Step 11 remaps by name if the art changes |
| `start` | {x, y} | connectivity origin (Greymoor seed snapped to a passable tile; Part B: Mournvale) |
| `regions` | list | see below, in region-index order |
| `rivers` | list | `{id, length, width_max (1–3), mouth (sea/lake/river), joins (river id or ""), points [[x, y]…] (decimated polyline), fords [[x, y]…]}` |
| `lakes` | list | `{id, area, centroid [x, y], bbox [x, y, w, h], region}` |
| `settlements`, `roads` (`{nodes, edges}`), `pois`, `shrines`, `resource_zones`, `spawn_zones` | list/object | empty after Part A; Part B (`TODO(step-10b)`) documents their fields here |

## Region entry
`{index (1..), id, name, macro, theme, levels [lo, hi], climate, ambient_monsters, start, area (tiles), passable
(non-solid tiles), reachable (passable tiles connected to the start), centroid [x, y], bbox [x, y, w, h], counts {…}}`.

## Changelog
| Schema | Step | Change |
|---|---|---|
| 1 | 10 | created (Part A fields; Part B fills the feature lists) |
