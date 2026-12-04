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
| `hashes` | object | `overworld_bin_sha256`, `overworld_bin_sha1` (Step 11: the runtime verifies the whole file with `buffer_sha1`), `blueprint_sha256` (hex; first 16 hex = part of the save `terrain_id`) |
| `dressing_sha256` | str | SHA-256 of `design/world_dressing.json` used (Step 11) |
| `object_names` | [str] | object id → prop name table used in the bin `object` / `above` layers (index 0 = ""); the runtime remaps by name (Step 11) |
| `versions` | object | `python`, `numpy`, `pillow`, `zlib` used for the build |
| `terrain_ids` | [str] | terrain id → name table used (manifest `blend_priority`); Step 11 remaps by name if the art changes |
| `start` | {x, y} | connectivity origin (Greymoor seed snapped to a passable tile); the player start is the `mournvale` settlement / `gallows_hill` POI |
| `regions` | list | see below, in region-index order |
| `rivers` | list | `{id, length, width_max (1–3), mouth (sea/lake/river), joins (river id or ""), points [[x, y]…] (decimated polyline), fords [[x, y]…]}` |
| `lakes` | list | `{id, area, centroid [x, y], bbox [x, y, w, h], region}` |
| `settlements` | list | 35 rows, see below (empty after a Part A-only build, like every list below) |
| `roads` | object | `{nodes, edges}`, see below |
| `pois` | list | `{id, kind (start/dungeon/camp/ruin/nest), subkind, x, y, region, level, isolated, start?}`; ids `gallows_hill`, `hollow_crypt`, `dungeon_NN`, `camp_NN`, `ruin_NN`, `nest_NN` |
| `shrines` | list | same fields as `pois`, `kind` `shrine`, ids `shrine_NN` |
| `resource_zones` | list | `{id, kind (ore/herbs/fishing), subkind (ore metal or ""), x, y, r, region, props (props placed in `object`)}` |
| `spawn_zones` | list | `{id, region, x, y, r, shape ("circle"), level, levels [lo, hi], families [..], cap, density, nest (POI id or ""), ambient}` |
| `structures` | list | `{id, x, y, mirror, source, baked}`; Step 11: settlement buildings + walls (`source` `settlement:<id>`) and `maps.json` placements (`placement:<id>`) are **baked into the bin** (`baked: true`) and registered at runtime without stamping; rows from `structure` overrides without `baked` are not registered |
| `portals` | list | Step 11: `{id, kind, rect [x, y, w, h], target_map, target_entrance, auto}` (prop placements of `maps.json`) |
| `entrances` | list | Step 11: `{id, x, y, facing}`: the free tile in front of each placement (`map_enter("overworld", id)`) |
| `overrides` | [str] | one line per applied override (`[i] rect … -> lava (100 tiles)`) |
| `nav_graph` | object | Step 13: `{format 1, file "world/nav_graph.bin", size_class 0, chunks 4096, comps, edges, islands, bytes, bin_sha1}` — the chunk graph for routing, written by `tools/worldgen/navgraph.py` (also from `generate.py`); the runtime verifies the file's SHA-1. Binary layout: `docs/systems/navigation.md` / `navgraph.py` docstring |
| `checks` | list | `{check, value, rule, pass}`: counts, start area, safe zones, levels, connectivity; a build with any `pass: false` is never written |

## Region entry
`{index (1..), id, name, macro, theme, levels [lo, hi], climate, ambient_monsters, start, area (tiles), passable
(non-solid tiles), reachable (passable tiles connected to the start), centroid [x, y], bbox [x, y, w, h], counts {…}}`.

## Settlement entry
`{id, name ("" for generic; ids like town_<region>_N), named, tier (1 hamlet … 5 capital), tier_name, region, x, y
(centre), radius (reserved footprint), reserved_rect [x, y, w, h] (no objects, no POIs, no zones), square_rect (central
square, road terrain), gates [[x, y]…] and road_entries [[x, y]…] (where roads cross the footprint edge), walls
("none" / "palisade" / "stone" by tier), Step 11: wall_tiles (wall pieces baked), buildings (count baked)}`; generic settlements are named by the dressing stage (`docs/schemas/world_dressing.md`).

## Roads
- `nodes`: `{id, kind (settlement/junction), x, y}`; settlement nodes use the settlement id, junctions `jNNN`.
- `edges`: `{id, a, b (node ids), class (dirt/cobble), length (tiles), polyline [[x, y]…] (every road tile in order),
  fords [[x, y]…], ford_count}`. Road tiles are `road_dirt` / `road_cobble` terrain; fords stay `shallow_water`.

## Changelog
| Schema | Step | Change |
|---|---|---|
| 1 | 10 | created (Part A fields; Part B fills the feature lists, documented above) |
| 1 | 11 | added `hashes.overworld_bin_sha1`, `dressing_sha256`, `object_names`, `portals`, `entrances`, `structures[].baked`, settlement `wall_tiles` / `buildings` (no format change) |
