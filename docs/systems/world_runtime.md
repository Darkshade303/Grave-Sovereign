# World runtime (Step 11)

Scripts: `scr_world` (file, registries, lookups, load job, save hooks), `scr_world_stream` (streaming, fog, tracking),
`scr_world_maps` (map registry, small maps, `map_enter`, portals, suspend/resume, `maps` module), `scr_world_dev`
(WORLD_DEMO scene, LOADING readout, failure banner, console), `scr_world_selftests`. Data: `datafiles/world/overworld.bin`
+ `world_meta.json` (Step 10/11 generator), `datafiles/data/maps.json` (`docs/schemas/maps.md`), small-map files
(`docs/schemas/map_file.md`), text `data/text/en_world.json` (generated names) + `en.json` `world.*`.

## Design
1. **File resident, chunks inflated on demand.** `overworld.bin` (2.4 MiB compressed) is loaded into one buffer at boot
   and verified: header + layer table + every index entry (`world__read_header`), size / seed / generator / blueprint
   SHA-256 against `world_meta`, and the whole file's SHA-1 (`buffer_sha1`) against `hashes.overworld_bin_sha1`.
   A chunk load = `buffer_copy` of its zlib stream → `buffer_decompress` → size check (8192) → copy per layer into the
   Map chunk layout (NMWB order differs). Terrain / object ids are remapped by **name** (`terrain_ids`, `object_names`
   vs the runtime registry); when both tables are the identity, four `buffer_copy` calls do it.
2. **Boot load job** (state LOADING, ≤ 12 ms per frame, progress bar + label): phase 0 open + verify + registries;
   phase 1 region scan (every chunk inflated once, 16 region samples per chunk → 256×256 region grid, 8-tile cells);
   phase 2 the overworld map (`map_create(..., alloc=false)`: no chunk buffers until streamed), saved / start location;
   phase 3 warm-up (every chunk within `world.warm_radius` = 2 of the focus). Failure at any phase → ERROR
   `WORLD LOAD FAILED: <reason>`, MAP_DEMO with a red banner (the game never runs half-loaded).
3. **Streaming** around the focus chunk: load within Chebyshev radius R = `world.stream_radius` (3), nearest first
   (precomputed ring), ≤ `world.loads_per_frame` (2) and ≤ `world.load_ms` (1.5 ms) per frame (one load always runs);
   unload beyond **R + 1** (hysteresis ring: walking back and forth over a chunk border loads / unloads nothing), so at
   most (2R + 3)² = **81** chunks are resident (648 KiB of tile data). Chunk buffers come from a pool in `scr_map`
   (`map_chunk_take_buffer`, cap 96) → no steady-state allocation. Unload = buffer back to the pool + the chunk's
   surface released (`chunk_release`, aborting a bake in progress).
4. **Deltas on load.** `map_chunk_install` applies the journal entries of that chunk (per-chunk key lists `c_jk`,
   rebuilt by `map_journal_reindex` when the journal is replaced) before deriving flags / cost / overhang, so edits
   survive unload / reload and loads (the journal is the truth for edited tiles; the bin is never written).
5. **Regions** from the region grid with hysteresis: a new region is taken only when the tile **and** the tiles
   `world.region_hysteresis` (4) away in the 4 directions are in it (`world_region_decide`); a teleport / map switch
   resets the tracker (no hysteresis on the first tick).
6. **Zones**: settlements (reserved rect), spawn zones (circles), resource zones (circles) in one list; per chunk a
   candidate list (bounding-box overlap) + exact shape test; overlaps resolve settlement > spawn > resource, then the
   smaller area, then the lower index. `world_zone_at` allocates nothing.
7. **Tracking** at `world.track_hz` (4 Hz): `region_changed` / `zone_changed` with `{kind, id, name_key, level_min,
   level_max, first_visit}`; visited ids are saved (`world_fog`).
8. **Discovery**: 4096-bit bitset (one bit per chunk); chunks within `world.discover_radius` (1) of the focus chunk
   → `chunk_discovered`. Saved as base64 in `world_fog`.
9. **Maps.** One map is active at a time: the overworld or a small map. `map_enter(id, entrance)`: fade out
   `world.fade_s` (0.25 s, black GUI rect, input context CUTSCENE) → at full black leave the current map and build /
   restore the target → fade in → `map_entered`. Small maps are built from their file; their edits and structures are
   stored **by name** when the world leaves them and restored on the next visit (structures from the file are placed
   on the first visit only).
10. **Ownership** (one journal, one bld registry): both always belong to the **active** map. While the overworld is not
    active (small map, or a test scene) its journal is a ds_map stash and its structures a bld snapshot; the save
    modules read them through `map_journal_set_save_source` / `bld_set_save_source`, so a save is correct wherever the
    world is.
11. **Portals**: overworld = `world_meta.portals` (placements in `maps.json`) + every structure door with `target_map`;
    small maps = their file's portals (+ doors). Edge-triggered: the focus tile **entering** the rect fires; arriving on
    a portal does not. `"@return"` returns to the exact overworld spot the small map was entered from.
12. **Generated structures** (settlement buildings, walls, the test house) are baked into the bin; at attach they are
    registered as bld instances (uid `BLD_GEN_UID` + y·2048 + x, `gen: true`) without stamping: roof fade, doors and
    ruin / burn work; they cannot be removed; their state / hp / doors are saved in the `structures` module.
13. **Focus** = the point the world streams, tracks and triggers portals around (`world_set_focus`): the WORLD_DEMO
    camera now, the player from Step 16.
14. **Suspend / resume**: entering RENDER_TEST / ART_TEST / MAP_DEMO suspends the world (the current map is stashed
    or stored, nothing active); WORLD_DEMO / PLAYING resume the same place. Leaving WORLD_DEMO for LOADING (teleport
    warm-up, save load) does not suspend (`obj_game.state_next`).
15. **Saves**: header `terrain_id` = `"<seed>:<first 16 hex of the blueprint SHA-256>"`; a save from another world is
    refused (nothing changes), as is a load during the load job, a fade or in MAP_DEMO (its edits are not world deltas).
    `location` = region / map name key.

## Invariant: stream radius vs the Near tier
R = 3 chunks = 96 tiles from the focus chunk's edge (≥ 96 tiles in every direction from the focus). The Near
simulation tier (Step 45) must stay **inside** that square: everything Near-tier code touches (tiles, collision,
nav) is resident. If Step 45 needs a wider Near radius, raise `world.stream_radius` (cost: (2R+3)² chunks resident,
~2 inflates per frame of walking) — never read tiles of non-resident chunks (they read as void / OOB defaults).

## Budgets
| What | Budget | Where measured |
|---|---|---|
| World boot load (open + verify + region scan + warm-up) | ≤ 2 s (`world.load_budget_s`; WARN in the log when over) | log line `world ready in … ms (open …, region scan …, warm-up …)`, `world info` |
| Streaming per frame | ≤ 1.5 ms (`world.load_ms`; one load always runs) | `world info` frame line, WORLD_DEMO readout, F3 scope `world` |
| One chunk load | expected ~0.3–0.6 ms in the VM (inflate + 4 copies + journal + derive) — unmeasured | `world info` load last / max |
| Tracking tick | ≤ 0.05 ms at 4 Hz | `world info` track max |
| Map switch | not budgeted (behind the black fade); logged `map switch a -> b in … ms` | log |
| Steady state | no allocation: pooled chunk buffers, pooled event payloads (`evt_scratch`), precomputed ring | `world info` pool misses stop growing |

## API (public)
- lifecycle: `world_init(cfg)`, `world_shutdown()`, `world_update()` (obj_game Step, WORLD_DEMO / PLAYING), `world_loaded()`, `world_error()`, `world_meta()`, `world_cfg()`
- load job: `world_job_boot(ret_state, fail_state)`, `world_job_warm(tx, ty, ret_state)`, `world_job_step(budget_ms)` → done, `world_job_active()`, `world_job_progress()`, `world_job_label()`, `world_job_result_state()`
- file: `world_file_open(rel)` → {ok, err, buf, size, H}, `world_file_close(F)`, `world_file_inflate(F, cx, cy)` → raw 8 KiB buffer or −1, `world_raw_free(raw)`, `world_chunk_decode(cx, cy, dst)`
- lookups: `world_region_at(tx, ty)` → index, `world_region(ix)` → {index, id, name_key, lmin, lmax, row}, `world_region_by_id(id)`, `world_region_count()`, `world_zone_at(tx, ty)` → index or −1, `world_zone(ix)`, `world_zone_kind_name(kind)`, `world_settlement(id)`, `world_entrance_overworld(id)`, `world_gen_structures()`, `world_meta_portals()`
- coordinates (negatives safe): `world_tile_of(px)`, `world_chunk_of(t)`, `world_local_of(t)`, `world_tile_center_px(t)`, `world_chebyshev(ax, ay, bx, by)`
- streaming: `world_stream_ring(r)`, `world_stream_attach(M)`, `world_stream_detach()`, `world_stream_map()`, `world_stream_resident()`, `world_stream_load_chunk(cx, cy)`, `world_stream_update(tx, ty)`, `world_stream_flush_events()`
- fog: `world_fog_is|set(cx, cy)`, `world_fog_count()`, `world_fog_clear()`, `world_fog_export()` → base64, `world_fog_import(s)`
- tracking: `world_region_decide(cur, tx, ty, h)`, `world_track_reset()`, `world_track_update(tx, ty)`, `world_track_region()`, `world_track_zone()`
- maps: `map_enter(id, [entrance])` → "" or reason, `world_maps_switch_now(id, [entrance])`, `world_maps_current_id()`, `world_maps_current_row()`, `world_maps_is_indoor()`, `world_maps_busy()`, `world_maps_active()`, `world_maps_map()`, `world_maps_portals()`, `world_maps_location_key()`, `world_set_focus(px, py, [facing])`, `world_focus_x|y()`, `world_maps_focus_tile()`, `world_teleport(tx, ty)` → "" or reason, `world_suspend()`, `world_resume()`
- save hooks: `world_terrain_id()`, `world_location_key()`
- dev: `world_dev_init|shutdown|start|stop(next)|update`; selftests `selftest_register_world`, `world_selftests_after_load`
- additions elsewhere: `scr_map` `map_chunk_install(M, cx, cy, buf)`, `map_chunk_take_buffer()`, `map_pool_trim()`, `map_pool_stats()`, `map_journal_reindex(M)`, `map_journal_set_save_source(J)`, `map_journal_save_source()`, `map_journal_stash_free(s)`, `map_journal_load_entries(e)`, `map_create(w, h, [name], [alloc])`, `map_journal_entries([max], [J])`, `map_delta_write([J])`; `scr_chunk` `chunk_release(R, cx, cy)`; `scr_bld` `bld_attach(M, [gen])`, `bld_set_save_source(fn)`, `bld_take_pending()`, `bld_set_pending(P)`, `bld_snapshot_now()`, `bld_place_unchecked(id, x, y, [mirror])`; `scr_save` `save_set_blocker(fn)`, `save_set_header_check(fn)`

## Events (payloads pooled: copy what you keep)
`chunk_loaded`, `chunk_unloaded`, `chunk_discovered` {cx, cy, map_id} (once per frame after the frame's loads);
`region_changed`, `zone_changed` {kind, id, name_key, level_min, level_max, first_visit}; `map_leaving` {from, to,
entrance}; `map_entered` {map_id, from, entrance, indoor, kind}. Registry: `docs/systems/events.md`.

## Save modules
| Module | Ver | Order | Stores |
|---|---|---|---|
| `world_delta` (06/08/09) | 1 | 30 | the **overworld's** journal + placed structures, wherever the world is (save sources) |
| `world_fog` | 1 | 40 (after world_delta) | `{format, bits (base64 512 bytes), count, regions: [visited ids], zones: [visited ids]}` |
| `structures` (09) | 1 | 110 | + `state` per item; generated structures' state / hp / doors by uid |
| `maps` | 1 | 120 (after structures, world_fog) | `{format, cur, fx, fy, facing, ret, states: {map id: {journal: [[layer, x, y, name]], bld}}}` |
Fix-up `maps` (after every module): the loaded journal / structures are adopted as the overworld's, the current map is
dropped and the saved place entered. A new game resets to the `world_meta.start` tile on the overworld.

## Console
`tp x y`, `tpregion [id]` (no id = list), `region`, `zone`, `map` (current: id, kind, indoor, size) / `map <id>
[entrance]`, `world info`, `world demo [on|off]`, `world debug [on|off]`, `portal list`. WORLD_DEMO keys: WASD (Shift
×2 = 480 px/s), 5 walk / fly (80 px/s walker with collision; portals and doors), E interact, 3 chunks debug, 6 world debug overlay.

## Selftests
Automatic: `world.header` (fixture fields, 8 corrupt variants, damaged zlib stream), `world.test_chunk` (2 chunks × 1024
cells × 6 layers vs the formulas + the pinned cell), `world.ring_radius` (ring order, streamer model: 49 settled,
max ≤ 81, no reload across a border), `world.coords`, `world.fog_bitset`, `world.region_hysteresis` (synthetic grid:
switch at 1028 east / 1019 west, no flicker). Manual-only, run once after the DEBUG boot load
(`SELFTEST world (after load): …` in the log): `world.zone_lookup` (1000 points vs brute force), `world.map_enter`
(fade phases, CUTSCENE context, switch at full black, events, indoor flag, `@return` to the same tile),
`world.deltas_reload` (edit, unload, reload, edit back).

## Known limits
- The world loads in LOADING through `world_job_boot`: from the DEBUG menu skip (`DEV_SKIP_MENU` / Shift at boot) or from the Step 17 part B menu (New Game, Continue, Load).
- Region scan inflates all 4096 chunks once at boot (the bulk of the load time); a precomputed region grid in
  `world_meta` would remove it if the 2 s budget is missed.
- Generated structures cannot be removed (`bld_remove` refuses); ruin / burn works.
- Small maps are built in one frame behind the fade (64×48 max so far).
