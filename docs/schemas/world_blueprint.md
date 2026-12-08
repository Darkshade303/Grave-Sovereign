# Schema: world blueprint and overrides (Step 10)

**Files:** `design/world_blueprint.json`, `design/world_overrides.json` · **Read by:** `tools/worldgen/blueprint.py`
(offline only; the game never reads them) · **Owner step:** 10 · **Schema version:** 1

Edit, then run `python tools\worldgen\generate.py`. Every problem is reported as
`world_blueprint.json :: <region or block> :: <field> :: <message>` and the build exits 1. Coordinates are tiles
(x right, y down; north = y 0), map 0..`size`. All numbers below are tunables.

## Top level
| Field | Type | Rule | Meaning |
|---|---|---|---|
| `schema` | int | 1 | format version |
| `seed` | int | 0..2³²−1 | default terrain seed (`--seed` overrides) |
| `size` | int | 256..4096, multiple of 32 | map side in tiles (2048, Master Brief §3) |
| `regions_cfg` | object | | `border_warp` (fine border wobble, tiles, ≈ 12), `border_warp_cell`, `macro_warp` (large bends, tiles), `macro_warp_cell`, `min_area` (tiles; smaller region = build error) |
| `noise` | object | | fBm cells/octaves for `height`, `moisture`, `patch`, `detail`; `height_persistence`; domain warp `warp_amp`/`warp_cell`; `region_blur` (radius over which region elevation/relief/moisture blend); `drain_rise`/`drain_radius` (land rises with distance from the sea so rivers drain) |
| `sea` | object | | `level` (0), `shallow_depth` (sea shallower than this is `shallow_water`), `depth`, `coast_warp`/`coast_warp_cell`/`coast_blur`, `polygons` (list of sea polygons) |
| `lakes` | object | | `min_depth` (depression depth that becomes a lake), `deep_depth` (deep centre), `min_area`/`max_area` (tiles), `max_count` (deepest kept) |
| `rivers` | object | | `count`, `min_length` (tiles), `source_h_min`, `source_m_min`, `spacing` (between sources), `width2_after`/`width3_after` (upstream length in tiles where width becomes 2/3), `ford_spacing` (8..40), `ford_len`, `jitter` |
| `cliffs` | object | | `slope` (threshold, × region `cliff_scale`), `terrace_step` (height between cliff contours), `ramp_spacing` (≤ 24), `ramp_width`, `ramp_warp`, `min_height` |
| `border` | object | | `width` (24: impassable band), `jitter` (extra 0..n tiles) |
| `connect` | object | | `breach_terrain` (terrain cut through solid land to join pockets), `min_pocket` (tiles), `min_reachable` (0..1 per region) |
| `tiers` | object | keys "1".."5" | per tier `name`, `radius` (reserved footprint), `spacing` (blue-noise distance) |
| `named_settlements` | list | | `{id, name, tier, region, near?}` placed first (Solenne, Halvern, Mournvale); `near` [x, y] = preferred site (score bias, still gated) |
| `roads` | object | | `coarse` (A* grid factor), `corridor` (refine half-width), `k_near_small`/`k_near_large` (extra nearest-neighbour edges for tier ≤ 2 / ≥ 3), `slope_cost`, `shallow_factor` (ford cost ×), `road_factor` (reuse cost ×), `heuristic`, `cobble_min_tier`, `cobble_width`, `dirt_width` |
| `features` | object | | `edge_margin`, `settlement_margin`, `poi_spacing`, `ruins_per_region`, `ruin_spacing`, `camp_spacing`, `camp_settlement_min`, `camp_road` [min, max], `shrine_spacing`, `shrine_road_max`, `nest_spacing`, `zone_radius` [min, max], `zone_spacing`, `zone_level_spread`, `zone_nest_link`, `resources_default` {ore, herbs, fishing}, `resource_radius`, `ore_by_level` [[max level, metal]…], `site_buildable_min` (dry passable fraction of a site), `site_water_bonus`, `site_noise` |
| `start` | object | | start-area guarantees (`mournvale`, `gallows_hill_dist`, `hollow_crypt_dist`, `halvern`, `halvern_road_dist`, `halvern_min_straight`, `first_zone_dist`, `first_zone_levels`), checked in the report table |
| `regions` | list | 1..254 | regions; id in the `region` layer = 1-based list index |

## Region
| Field | Type | Rule | Meaning |
|---|---|---|---|
| `id` | id | unique snake_case | region id |
| `name`, `macro`, `theme`, `climate` | string | non-empty | display name, macro position (bible §4), theme, climate tag |
| `levels` | [int, int] | 1 ≤ lo ≤ hi ≤ 100 | monster level band |
| `start` | bool | exactly one true | start region (Greymoor); its first seed point is the connectivity origin |
| `ambient_monsters` | bool | default true | false = Heartlands (patrols/outlaws only) |
| `elevation`, `relief`, `moisture` | number | | base height, noise amplitude, moisture bias (blurred across borders) |
| `cliff_scale` | number | > 0 | multiplies the cliff slope threshold (smaller = more cliffs) |
| `rivers` | bool | | may river sources start here |
| `coast` | terrain id | known | beach terrain next to the sea |
| `border` | `cliff` \| `void` | | map-edge band terrain (deep water wherever the edge is sea) |
| `polygon` | [[x, y], …] | ≥ 3 points inside the map | painted first (wins over seeds; overlaps: earlier region wins + warning) |
| `seeds` | [[x, y, weight], …] | ≥ 1 | unpainted tiles go to the nearest seed by distance / weight |
| `biome` | list of rules | last rule = default | first matching rule wins: `{"t": terrain, "h": [lo, hi], "m": […], "p": […], "d": […]}`; `h` = height (sea 0, land ≈ 0..1.3), `m` = moisture 0..1, `p` = patch noise and `d` = detail noise as uniform ranks 0..1 (so `"p": [0, 0.1]` ≈ 10 % of the region) |
| `families`, `dungeon_kinds`, `nest_kinds` | [id] | non-empty | monster families for spawn zones; dungeon/nest subkinds picked per POI |
| `resources` | object | optional | `{ore, herbs, fishing}` zone counts (default `features.resources_default`) |
| `counts` | object | ints | `capital`, `city`, `town`, `village`, `hamlet` (totals must be 1/5/9/12/8 = 35), `dungeons`, `camps`, `shrines`, `nests`, `spawn_zones` |

## Overrides (`design/world_overrides.json`)
`{"schema": 1, "overrides": [ … ]}`; entries are applied in order after all generation, then every check
(counts, start area, connectivity from Mournvale) re-runs; a bad entry or a failed check exits 1 with
`world_overrides.json :: overrides[i] :: field :: message`. Kinds (examples in the file's `_examples`, which is ignored):
`{"rect": [x, y, w, h], "terrain": id, "outline"?: true}` (outline = only the rectangle's edge),
`{"tiles": [[x, y], …], "terrain": id}`, `{"object": prop | "none", "at": [x, y]}`,
`{"structure": id, "at": [x, y], "mirror"?: bool}` (id from `structures.json`; recorded in meta for Step 11),
`{"region": id, "rect": […]}`, `{"poi": id, "move_to": [x, y]}`, `{"poi_add": {id, kind, at, subkind?, level?,
isolated?}}`, `{"poi_remove": id}` (start POIs cannot be removed), `{"structures_remove": source}` (drops generated buildings of that source; repaint their tiles). A `structure` entry takes an optional `source`. Terrain/object overrides clear the tile's object.
Try one without touching the design file: `generate.py --overrides path\to\test.json --out tools\out\try`.

## Changelog
| Schema | Step | Change |
|---|---|---|
| 1 | 10 | created (Part B fields `roads`, `features`, `near`, region `families`/`dungeon_kinds`/`nest_kinds`/`resources`, override `outline`) |
