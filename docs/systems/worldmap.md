# World map, minimap, fog of war, fast travel (Step 36)

Scripts: `scr_world_discovery` (World), `scr_world_fasttravel` (World), `scr_hud_minimap` (UI), `scr_ui_worldmap` (UI),
`scr_world_map_dev` (Debug). Data: `datafiles/world/world_map.png` (generated), `balance.json` `minimap` / `worldmap` /
`fast_travel`, text `data/text/en_map.json`, icons `ui/icon/map_*` (art set `ui`).

## Design
1. **Discovery.** One block bitset per map (8×8 tiles per block; overworld 256×256 = 8 KB; small maps sized from
   `maps.json`, created on first use). Reveal radius 16 tiles on a new block or every 0.25 s; a shrine activation reveals 48.
   A block is revealed when its centre is inside the circle. The Step 11 chunk bitset (`world_fog`) is unchanged.
2. **Regions and places.** A region is discovered with its first block (`region_discovered`). Settlements, shrines and
   POIs (cave, dungeon, camp, ruin, gallows; nests are not shown) are found when their block is revealed, or by
   `world_discover_poi(id)` (quests, dialogue) → `poi_discovered`.
3. **Fog texture.** Each mask keeps a BGRA pixel buffer (1 px per block); only new blocks are poked, and the buffer is
   uploaded to a surface when the mask changed or the surface was lost. Minimap and world map share the mechanism.
4. **Minimap** (80 px frame → 96). Chunk textures 32×32 (art average colour per terrain; solid objects darker), ≤ 1 build
   per frame, LRU 64, rebuilt on tile / season change or surface loss. Chunks are built only when revealed and resident.
5. **Markers.** `hud_marker_register(name, fn)`; `fn(map_id)` → `[{x, y (tiles), kind, icon, tint, label}]`, called on the
   0.25 s tick and when the map opens. `kind: "quest"` obeys the Quests filter (Step 39).
6. **World map.** `world_map.png` 512×512 (1 px = 4×4 tiles), zoom 1×–4× (starts at 2×). Region names with level bands for
   discovered regions only; danger tint per discovered region (0 inside its band, else distance to the nearer end).
7. **Route preview.** One `nav_route_start(..., {coarse_only: true})` per selection: chunk-graph search only, no local
   legs. Distance = polyline length; time = distance / hero walk speed.
8. **Fast travel.** To activated shrines, from a shrine within 6 tiles (`from_anywhere` false). Refusal order: lock,
   combat (a hostile targets you, or damage within 10 s), not at a shrine, unknown target, same shrine, cannot pay, wanted
   (`TODO(step-52)`). Free under 60 tiles; else `max(5, ceil(d×0.2))` crowns or `max(1, ceil(d/100))` souls;
   `ceil(d×0.1)` game minutes by time warp (`TODO(step-45)`: sim catch-up). Autosave on arrival.
9. **Travel locks.** `world_travel_lock_add(key, reason_key)`, `world_travel_lock_remove(key)`, `world_travel_locked()`.
   Story steps (40–41) hold `prologue`.

## Controls
`M` map · `-` / `=` minimap zoom (in the map: map zoom) · wheel zoom · drag / arrows / WASD / stick pan · `R` recentre ·
click select (route) · right-click or `P` pin / remove · pad: A select, X pin, LB / RB move to the side buttons, LT / RT zoom.

## Save module `worldmap` (v1, order 160, after `world_fog`, `maps`, `shrines`)
`{format, masks: {map: {w, h, bits (base64 zlib)}}, found[], regions[], pins[{x, y, c}], zoom, pin_colour, filters,
locks {key: reason_key}}`. Absent (new game, older save) = nothing known; activated shrines are revealed again.

## Budgets
| What | Budget | Where measured |
|---|---|---|
| Minimap | ≤ 0.5 ms / frame | `mapstats` |
| World map screen | ≤ 1.5 ms / frame | `mapstats` |
| One reveal | ≤ 0.1 ms | `mapstats` (reveal max) |
| Chunk textures | ≤ 1 per frame, ≤ 64 cached (≈ 260 KB) | `mapstats` |
| Opening the danger overlay | one-off 65,536 region lookups | unmeasured |

None measured yet in GameMaker.

## Events
Emitted: `region_discovered` {id}, `poi_discovered` {id, kind}, `fast_travel_started` / `fast_travel_done` {from, to}.
Consumed: `shrine_activated`.

## Console
`reveal <radius>`, `reveal all`, `reveal region <id>`, `unreveal`, `fog on|off`, `pin <x> <y> [colour]`,
`ftravel <shrine_id> [-f]`, `travellock add|remove|list`, `mapstats`, `mapsurfaces free`.

## Selftests
`worldmap.reveal_coverage`, `.mask_roundtrip`, `.save_hash`, `.threat_table`, `.travel_table`, `.travel_locks`,
`.texture_cache`, `.route_on_selection`.

## Map art
`python tools\worldgen\make_map_art.py` after any world regeneration; `--check` is part of `check_all`.
