# System: Navigation (Step 13)

Scripts (IDE folder Nav): `scr_nav` (requests, scheduler, overlay, events), `scr_nav_search` (A* contexts, view,
clearance, line of sight, smoothing), `scr_nav_cache` (path pool + cache), `scr_nav_field` (flow fields),
`scr_nav_route` (chunk graph, long + cross-map routes), `scr_nav_move` (collision, stuck), `scr_nav_selftests`;
`scr_nav_dev` (Debug). Python: `tools/worldgen/navgraph.py` → `datafiles/world/nav_graph.bin` + world_meta `nav_graph`.
Prefix `nav_`. Nothing is saved (all state is rebuilt from the map).

## Design (≤ 20 lines)
1. Grid: the map's per-tile **cost byte** (move_cost × 32, 255 = blocked; roads 26, ground 32, mud 51). A tile in a chunk
   that is not resident is blocked. Edge costs in integer "A* units": orth = c(a) + c(b), diag = round((c(a)+c(b))·√2).
2. **A*** 8-connected, no corner cutting, octile × cheapest-terrain heuristic (admissible, so ε = 1 is optimal), in a
   window ≤ 192² around the start/goal box (+16 margin). 4 contexts, node data in arrays with stamps (no clearing) and a
   per-search tile-cost cache, binary heap with lazy deletion (cap 16384), all inline in one loop (VM speed). Fast fails: goal outside window/map, goal blocked, goal
   chunk not loaded. LOS shortcut (≤ 24 tiles, uniform cost). Partial path to the closest node when allowed.
3. **Budget**: one scheduler serves A*, flow fields and coarse searches by priority (0 urgent … 3; the last context only
   takes priorities 0-1), round-robin in 64-node quanta inside a priority, deadline = budget − average overshoot; `nav.nodes_per_frame` (300) and `nav.ms_per_frame` (0.9), time read every 8 nodes; a
   search resumes next frame, restarts if a chunk it read changed (≤ 3 restarts).
4. **Size classes** 0 (r ≤ 7), 1 (≤ 15), 2 (≤ 31): per-chunk clearance maps (0 blocked, 1 free, 2 free 3×3, 3 free 5×5),
   cached by the versions of the chunk + 8 neighbours; class c needs clearance c + 1 (bodies centred on tile centres).
5. **Smoothing**: raw path → corners → string pulling with a thick line of sight (centre ray + two rays offset by the
   radius; supercover, corner crossings need both side tiles) that never crosses a tile dearer than the raw run it
   replaces (roads stay roads). Waypoints are flat px arrays from a pool.
6. **Cache** (LRU 128): key map + start + goal + class (+ danger weight checked); valid while every chunk the raw path
   touched has the same version and the dynamic overlay version is unchanged. A start within 2 tiles of a cached start
   (same goal) reuses the path with the first point replaced, if a thick LOS joins them.
7. **Dynamic overlay**: tokens own tiles with reference counts (`door:<uid>:<i>` from `door_changed` / `structure_*`);
   any change bumps the overlay version. Collision ignores it (closed doors are solid in the map itself).
8. **Flow fields**: budgeted Dijkstra from a goal over 96², u16 (A* units / 4), pool of 4 shared by goal, double-buffered
   rebuilds when the chunk / overlay signature changes, expire 10 s after the last query when unreferenced.
9. **Long routes**: offline chunk graph (per-chunk 4-connected components; exact in-chunk costs to border portal cells;
   island ids). Coarse A* (sliced) → one waypoint per chunk crossing → legs of ≤ 64 tiles to the farthest resident
   waypoint, next leg near the end of the current one, WAIT_STREAM while chunks ahead are not loaded. Cross-map: BFS
   over maps through portals (`world_maps_portals_of`), leg into the portal, `map_entered` advances the hop.
10. **Movement**: circle (r 4–24) vs blocked tiles, axis-separated sliding, sub-steps ≤ r/2, push-out; stuck = < 0.5 tile
    progress in 1 s → repath; 3 in a row → `nav_stuck`.

## Budgets
| Item | Budget | Notes |
|---|---|---|
| nav per frame | ≤ 1.0 ms average, 1.5 ms hard cap (`nav.ms_cap`, counted in `nav stats` "over cap") | soft budget 0.9 ms; overshoot = one quantum / one LOS / one clearance build |
| nodes per frame | 300 (`nav.nodes_per_frame`) | first VM run measured 18 nodes/ms with the buffer-based search; rewritten inline on arrays (re-measure with `nav stress 200` + `nav stats`); the ms guard usually ends the frame first |
| memory | 4 contexts × 4 node arrays of 36,864 slots (~2.3 MiB each, ~9 MiB) + 4 × 72 KiB raw buffers; clearance ≤ 512 chunks × 1 KiB; fields 4 × 2 × 18 KiB; graph 283 KiB | all counted (`DevRes.BUFFER`) |
| clearance build | one chunk ~0.2–1 ms VM (cached by version) | not sliceable: the first class 1/2 search entering a chunk pays it (see known issues) |
| coarse route | target ≤ 5 ms total, sliced (4 units per component expansion) | `nav_route_info().coarse_ms` |

## Cache and invalidation rules
- Path cache entries: chunk versions of every chunk the raw path touched (LOS shortcut: the bounding box) + overlay
  version (when cached on the overlay's map). Stale entries are dropped on lookup; `load_finished` clears the cache.
  Paths over 256 points or touching > 64 chunks are not cached; debug / raw requests are never cached.
- Clearance: per chunk, signature = versions of the 3×3 chunks; dropped on `chunk_unloaded`; reset when another map is
  searched or the 512-chunk cap is reached (between slices only).
- Flow fields: signature of their window's chunk versions + overlay version, polled every 15 frames → rebuild.
- Searches: a slice first compares `map_version_total` (one counter per map); only when it moved are the chunk buffers /
  versions read at setup compared one by one; any change of those restarts the search.
  Chunks that load during a search stay "blocked" for that search (no restart).
- Chunk graph: static (built from `overworld.bin`); runtime edits are handled by the local legs.

## API (public)
- Requests: `nav_submit(sx, sy, gx, gy, [opts])` → handle (opts: map, priority 0–3, size_class, radius, danger_weight,
  max_nodes, allow_partial, callback(h, status) → keep, owner, epsilon, raw, near, cache, debug), `nav_submit_px`,
  `nav_status`, `nav_finished`, `nav_status_name`, `nav_result_count|points|x|y|length|cost|info`, `nav_release`,
  `nav_cancel`, `nav_cancel_owner`, `nav_size_class(r)`, `nav_class_radius(c)`, `nav_free_slots`, `nav_queue_length`,
  `nav_busy_contexts`, `nav_stats`, `nav_stats_reset_frame_max`, `nav_cfg`, `nav_update`, `nav_update_budget(ms, nodes)`.
  Callbacks fire once from `nav_update`; the request is released after the callback unless it returns true. Without a
  callback the owner must `nav_release` (leak guard: released with a WARN after `nav.stale_s`).
- Overlay: `nav_obstacle_add(token, x, y)`, `nav_obstacle_remove(token)`, `nav_obstacle_blocked`, `nav_obstacle_version`,
  `nav_obstacle_list`, `nav_obstacle_tiles_in`.
- Cache / pool: `nav_cache_clear`, `nav_cache_count`, `nav_cache_info`, `nav_path_live`.
- Fields: `nav_field_request(gx, gy, [opts])`, `nav_field_release`, `nav_field_ready`, `nav_field_failed`,
  `nav_field_dist`, `nav_field_dir` (0–7 N E S W NE SE SW NW, 8 at goal, −1 unknown), `nav_field_count|info|stats`.
- Routes: `nav_route_start(sx, sy, goal_map, gx, gy, [opts])`, `nav_route_update(rh, px, py)` (every frame),
  `nav_route_leg(rh)` (request handle of the current leg), `nav_route_status|state_name|info|waypoint|hop_portal`,
  `nav_route_cancel|release|release_owner`, `nav_route_count|stats`, `nav_graph_ready`, `nav_graph_comp_at(x, y)`.
- Movement: `nav_move(map, px, py, mx, my, r)` → shared result {x, y, hit_x, hit_y, pushed, moved}
  (Step 15 fast path: when no blocked tile lies under the box swept by the circle, inside one resident chunk and the map,
  the move is applied directly without the push-out check and sweeps; conservative, same result),
  `nav_circle_free`, `nav_stuck_create(owner)`, `nav_stuck_reset`, `nav_stuck_update(S, px, py, following)` → 0/1/2.
- Map additions: `map_chunk_buffer(M, cx, cy)`, `map_version_total(M)` (scr_map), `map_defs_min_cost()` (scr_map_defs);
  world: `world_maps_portals_of(id)` (scr_world_maps).

## Events
Consumes `door_changed`, `structure_placed|removed|ruined`, `map_tiles_changed` (stats), `load_finished`, `map_leaving`
(cancels requests + fields of the map being left), `chunk_unloaded`, `map_entered` (routes). Emits `nav_stuck`
{owner, tile_x, tile_y, map_id}.

## Danger weight
`danger_weight` is accepted, stored and part of the cache identity, but the danger layer does not exist yet
(`TODO(step-59)`: edge cost × (1 + weight × danger)); every tile has danger 0 until then.

## Console
`path x y [map]` (from the focus; far / other map → route), `nav stats`, `nav stress [n]`, `nav field [x y]`,
`nav obstacles`, `nav cache [clear]`, `nav debug [on|off]`, `nav follow [on|off]` (WORLD_DEMO focus walks the path /
route with nav_move). `world info` prints the focus / camera tile.

## Deviations from the step text
- The chunk graph is a binary file (`nav_graph.bin`, 283 KiB) referenced and verified (SHA-1) by the `nav_graph` block of
  world_meta.json, instead of being embedded in the JSON.
- Roads are folded into the exact chunk-edge costs (road tiles are cheaper), not a separate road-node search.
- `near` only relaxes a blocked goal (a free goal is reached exactly, so routes walk into open portals).

## Fix log
- First run (2026-12-04): every request / field / route handle was rejected (`is_real` is false for the int64 values
  `|` and `<<` produce) → handles looked free, selftests waited forever, `nav stress` saw nothing finish, `nav follow`
  had no path. Fixed with `is_numeric`. The buffer-based A* ran at 18 nodes/ms with 2+ ms frames (time read every 32
  nodes): rewritten on arrays, inline, lazy-deletion heap, time every 8 nodes, 4 contexts, cheap per-slice map check.
- Second run: 147/148; `nav.budget_200` averaged 1.016 ms (worst 1.43), 28 nodes/ms. Added: an adaptive deadline (budget
  minus the rolling average overshoot), the tile-cost lookup inlined in the expansion loop, counters kept in locals,
  the last context reserved for priorities 0-1 (a `path` no longer waits behind `nav stress`), `nav stress` tallies and
  releases requests as they finish (2 min limit, progress every 10 s), `nav follow` warns when there is no path.
- Third run: a route was planned, but its finished leg was released by the 30 s leak guard while the owner had not walked
  yet, and `nav follow` froze ("stuck") - the focus started inside solids (fly mode), where push-out fails and every
  direction is blocked. Added the `keep` request option (route legs, dev `path`: exempt from the leak guard) and free
  movement for a body still inside solids after the push-out; the stuck message prints the tile, its cost and the
  waypoint.
- Fourth run: the `nav follow` walker oscillated - it re-picked the closest waypoint every frame, so 4 px after leaving
  waypoint 0 it turned back to it (offline replay of nav_move on the real cost bytes at (194,1085) showed collision was
  fine). The walker now keeps a per-path waypoint index that only advances. **Step 15 actors must follow paths the same
  way** (index that advances when within 4 px; never re-pick backwards).
- Long requests are slow with ε = 1 on uniform expensive terrain (mud 51 vs the road 26 heuristic floor): a ~100-tile
  path took 7,645 nodes / ~5 s at the 0.9 ms budget. Long distances should use routes (legs ≤ 64 tiles); a weighted
  ε for far / background requests is a tuning option (`nav.epsilon`, per request `epsilon`).
- Fifth run (`nav stress 200`, overworld): 198 done / 2 failed in 6,381 frames (106 s), avg 0.967 ms ≤ 1.0, worst
  3.695 ms, 11 frames over the 1.5 ms cap; 30 nodes/ms (VM, debug run). The unsliceable steps (setup with the
  line-of-sight shortcut, extraction + corner list) now start only with ≥ 0.4 ms of the frame left (a context waits
  at most 30 frames); the shortcut is tried up to 24 tiles (was 48). GC pauses can still show as rare spikes.
- Sixth run: far route (200,950) → (400,1700) walked to "route done" (coarse 14.4 ms over slices, 582 nodes). Stress in
  dense forest: avg 0.954 ms, worst 1.631 ms, 81/200 still open after 2 min (unreachable goals cost up to 8,000 nodes
  each at ~27 nodes / frame). Smoothing lines of sight now start only with ≥ 0.15 ms left; `nav stress` waits 5 min.

2026-12-05 (Step 20, owner decision): the `nav.budget_200` 2nd-worst-frame limit is 2.5 ms (was `nav.ms_cap` 1.5 ms); the runtime cap is unchanged and the average must still be <= 1.0 ms.
