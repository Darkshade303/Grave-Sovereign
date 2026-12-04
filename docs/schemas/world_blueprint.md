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
| `tiers` | object | keys "1".."5" | per tier `name`, `radius` (reserved footprint), `spacing` (blue-noise distance) — Part B |
| `named_settlements` | list | | `{id, name, tier, region}` placed first (Solenne, Halvern, Mournvale) — Part B |
| `start` | object | | start-area guarantees (`mournvale`, `gallows_hill_dist`, `hollow_crypt_dist`, `halvern`, `halvern_road_dist`, `halvern_min_straight`, `first_zone_dist`, `first_zone_levels`) — Part B |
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
| `counts` | object | ints | `capital`, `city`, `town`, `village`, `hamlet` (totals must be 1/5/9/12/8 = 35), `dungeons`, `camps`, `shrines`, `nests`, `spawn_zones` |

## Overrides (`design/world_overrides.json`) — applied by Part B
`{"schema": 1, "overrides": [ … ]}`; entries are applied in order after all generation, then constraints and
connectivity re-run (a violation fails the build naming the override index). Planned entry kinds (examples in the
file's `_examples`, which is ignored): `{"rect": [x, y, w, h], "terrain": id}`, `{"tiles": [[x, y], …], "terrain": id}`,
`{"object": prop, "at": [x, y]}`, `{"structure": id, "at": [x, y]}`, `{"region": id, "rect": […]}`,
`{"poi": id, "move_to": [x, y]}`, `{"poi_add": {…}}`, `{"poi_remove": id}`. Part A only checks the file's shape.

## Changelog
| Schema | Step | Change |
|---|---|---|
| 1 | 10 | created |
