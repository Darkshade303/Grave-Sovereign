# Tile map model + chunk renderer (Step 08)

Scripts (IDE folder World): `scr_map` (model, edits, journal), `scr_map_defs` (tile-def registry), `scr_chunk` (renderer),
`scr_map_selftests`; Debug: `scr_dev_map_demo` (MAP_DEMO scene + `map *` / `chunks *` commands).
Draw rules implemented: `docs/systems/terrain_art.md` (Step 07 contract; Python reference `tools/art/tile_render.py`).

## Design (≤ 20 lines)
1. **Bake target:** one 512×512 surface per chunk (no depth buffer: `surface_depth_disable(true)` exists in LTS 2026 and is used; if it ever throws, surfaces keep depth and a WARN says so). Vertex buffers were rejected: rebuilding 1–3 k quads per edit costs about the same as a bake, they also survive surface loss, but every frame pays per-quad cost again (~1,500 quads × 60 visible chunks' worth of ops) instead of 4 `draw_surface` calls.
2. **Bake cost estimate (VM):** ~1,024 base draws + ~200–400 overlays + props ≈ 1.5–2.5 k `draw_sprite_part` plus ~25 µs of GML per row → **≈ 5–10 ms per chunk**, above the 3 ms slice. So bakes are **resumable**: 38 fixed units (setup, 32 terrain rows, 4 prop bands, animated plan) + one per animated bucket frame sliced against `chunk.bake_ms`; the new surface swaps in only when complete (old art stays on screen). Verify with `map stress` (synchronous bake avg/worst) and the F3 `chunks:` line.
3. **Storage:** chunk-major, one 8 KiB buffer per 32×32 chunk: terrain u8 @0, variant seed u8 @1024, flags u8 @2048, cost u8 @3072, object u16 @4096, above u16 @6144. Directory arrays indexed `ci = cy·cw + cx` (`c_buf` = -1 → not resident; Step 11 streams per chunk). Accessors: `x>>5`, `x&31`.
4. **Memory:** world 2048² = 4,194,304 tiles × 6 B (layers) = 24 MiB + 2 B derived = **32 MiB** in 4,096 chunk buffers; roll cache 2 KiB per chunk only for baked chunks; directory ≈ 9 arrays × 4,096 slots. Surfaces: 1 MiB each, cap 64 → 64 MiB VRAM.
5. **Bitmask:** N=1, NE=2, E=4, SE=8, S=16, SW=32, W=64, NW=128; corners count only with both edges (`map_blob_reduce`); 256 → 47 via the manifest's `mask_to_tile` (GML table `map__blob_table` must match; WARN if not).
6. **Overlays:** per cell, each distinct higher-priority neighbour terrain (ascending) draws its blob tile; the mask uses neighbours with priority **≥** that terrain (`MAP_OVERLAY_GE`, Step 08 §5; Step 07's Python preview used "== H", see Decisions). Cells outside the map count as the cell's own terrain.
7. **Animated layers** (water/lava bases, their overlays, foam, animated props) are not baked: a cell's layers up to its last animated one become ops drawn every frame *under* the chunk surface (transparent there); static overlays stay in the surface on top. They are drawn from **frozen vertex buffers** (fix for KI-010): bake unit 37 groups the ops into buckets (layer index, animation class, atlas page) and queues one unit per bucket frame, each building one world-space triangle list; the draw is one `vertex_submit` per bucket at the class's current frame, in ascending layer order (cells never overlap, so per-cell layer order holds). Fallback to per-tile `draw_sprite_part` (culled to the view) when a frame sits on another page, a page sprite is trimmed, or the art epoch moved on since the bake. Cost: 120 B per op per frame (1,024 water ops × 4 frames ≈ 480 KiB per chunk, counted as `vbuffer`).
8. **Failure modes:** surface lost → detected before any create (`chunk__validate`), flat colour, re-queued (visible first); atlas missing → registry empty, magenta placeholder aset, one log line per key / terrain; neighbour chunk not resident → its cells use the sentinel, the bake records `s_nmask` and re-queues when residency changes; cache full of visible chunks → flat colours + one WARN (`degraded`); bake in progress when its chunk unloads → aborted.

## Tile-def registry layout (`global.__mapdefs`)
Built from the manifest `tiles` metadata of the active season's `terrain_*` / `nature_*` set (`map_defs_build`); rebuilt after `reload art` (registry rebuild → op lists dropped, derived grids re-derived), re-read (new art epoch) after `asset_variant_changed`.
- Terrain id = index in `tiles.blend_priority` (0 = `void_abyss`). Arrays sized 256 (u8 range): `t_name`, `t_known`, `t_magenta`, `t_prio`, `t_flags`, `t_costb` (round(move_cost·32), 1..254; solid 255), `t_cost`, `t_flam`, `t_water`, `t_foot`, `t_harvest`, `t_variants`, `t_weights`, `t_anim`, `t_frames`, `t_fc` (animation class), `t_base0`, `t_edge0`, `t_lutrow`, `t_avg` (flat colour). Unknown ids (≥ count) and terrains without metadata: magenta (solid, blocked, placeholder aset); unknown ids get priority id − 1000.
- Variant LUT `t_lut`: `MAP_ROLL_N` (1024) entries per terrain; roll = top 10 bits of `rng_hash(x, y, variant_seed)` (`map_roll`, inlined; roll cache u16 per tile per chunk). 10 bits because 8 bits drifted up to 8.7 % from the 0.03 weight.
- Props: id = 1 + index in the sorted `tiles.props` names (0 = none): `p_name`, `p_fw`, `p_fh`, `p_solid`, `p_flam`, `p_above`, `p_adx`, `p_ady`, `p_anim`, `p_frames`, `p_fc`, `p_h_above` (asset handle of the canopy). Anchor = bottom-left footprint cell; base point = (ax·16 + fw·8, (ay+1)·16).
- Asets (4 frame slots each): bases `t·8+v`, overlays `as_edge0 + t·47 + tile`, foam `as_foam0 + tile`, props `as_prop0 + p`, placeholder `as_ph`. Handles are created on first use; frame parts (page sprite, rect, origin) are cached in flat arrays `f_spr/f_x/f_y/f_w/f_ht/f_ox/f_oy` and refreshed per art epoch (`asset_frame_part`).
- Animation classes `fc_fps/fc_frames/fc_phase`: one global phase per (fps, frames), from one clock (`chunk_update` → `map_defs_tick`): everything animates in sync.

## Version contract (Step 13 reads this)
- `map_chunk_version(M, cx, cy)` is **monotonic** and increases by ≥ 1 whenever anything that affects movement or the chunk's data changes: terrain (once per edit, owning chunk only), object footprint (once per chunk whose footprint cells changed), above layer, residency (load/unload), bulk finish, registry rebuild (`map_rederive_all`).
- A border-tile edit does **not** bump the neighbour's version (its data did not change) but does bump its render stamp (`c_rstamp`, renderer-internal) so it re-bakes. Path caches: store the versions of the chunks a path crosses; drop the path if any differs.
- `map_tiles_changed` (posted once per frame, chunk bounding box + edit count) is the push alternative.

## Edits, dirtying, journal
- `map_set_terrain/object/above(M, x, y, id, [nolog])`: refuse outside w×h or non-resident; re-derive flags/cost of affected cells; render stamps: terrain x±1/y±1 (border 2 chunks, corner 4), object [x−2, y−4]..[x+fw+1, y] (overhang), above own chunk.
- Journal: `ds_map` key = layer·2³² + y·65536 + x → latest value; only the active map logs (`log_deltas`); bulk paths never log. `world_delta.tiles` = `map_delta_write()` (u32 count, 7-byte records), JSON keeps `terrain_names`/`object_names` so a later build remaps ids by name (`map_delta_read`). Apply on load: `TODO(step-11)` (`map_journal_apply`). Test scenes stash the journal (`map_journal_stash/unstash`).

## Renderer
- Queue = interest area (visible + 1 ring), picked each slice: visible without art, visible stale, ring; then distance to the view centre. Budget: ≤ `chunk.bakes_per_frame` completed bakes and ≤ `chunk.bake_ms` per frame (a slice always runs). GROUND pass: pump, then per visible chunk the animated ops + `draw_surface` (or a flat rectangle). ABOVE pass: canopy / above lists of the chunks around the view. WORLD_UI/GUI: `chunks debug`.
- LRU: `chunk.cache_surfaces` (64); a victim is the least recently drawn chunk that is not visible (and, for a ring pre-bake, not in the interest area).
- Prop overhang: each bake also draws props anchored up to 3 tiles left/right and 4 rows below the chunk (sprites ≤ 48×64 px), in (y, x) order, clipped by the surface: both chunks draw the same pixels.

## Budgets (VM)
| Item | Budget | How to read it |
|---|---|---|
| world draw (`map ground` + `map above`) | ≤ 3 ms / frame (30×17-tile view) | F3 per-system ms |
| bake slice (`map bake`) | ≤ `chunk.bake_ms` (3) + one unit overshoot | F3, `map bench` |
| animated pass | ≤ 0.6 ms for ≤ 600 tiles | F3 `chunks: anim N tiles x ms` (orange over 0.6); with buffers N counts every op of the drawn chunks, not only the visible ones |
| steady scrolling | 0 allocations (lists pooled, scratch arrays preallocated) | — |
| frame | `map bench`: 600 frames avg / p99 / worst | console + log |

## Commands, tests
Console: `map demo [on|off]`, `map info`, `map stress`, `map set <terrain> x y [radius]`, `map deltas [n]`, `map season [name]`, `map bench`, `chunks free`, `chunks debug [on|off]`. MAP_DEMO keys: WASD (+ `sprint` Shift = ×4), 1 next season, 2 paint lava r2 at the crosshair, 3 chunks debug, 4 chunks free.
Selftests (`selftest map`, 13): `map.anim_vbuffers`, `map.blob_masks`, `map.variant_stable`, `map.variant_weights`, `map.dirty_counts`, `map.oob_defaults`, `map.padding`, `map.derived`, `map.surface_loss`, `map.lru`, `map.neighbour_requeue`, `map.delta_roundtrip`, `map.registry_fallback`.

## Step 09 additions (structures)
- Flag `MAP_F_INTERIOR` (32): set by structure floor terrains (`tiles.floors` of `structures_*` manifests, appended after the base terrains with blend priority 1000 + n; `map_terrain_is_floor(id)`); floors draw no blend overlays (`t_edge0 = -2`).
- Props from every `tiles.kind == "structures"` manifest join the prop registry (walls, windows, doorways, furniture, rubble); duplicate names keep the first and WARN. `map_defs_builds()` = registry build counter (cached ids must be re-read when it changes).
- `map_set_block(M, x0, y0, w, h, terrains, objects, [nolog])`: batch write of a rect (-1 = keep), same end state and journal as the per-cell setters (selftest `bld.block_parity`), one derive pass + one dirty area.
- `map_set_object(M, x, y, id, [nolog], [rebake = true])`: `rebake = false` re-derives flags/cost but does not dirty the art (door collision swap: the sill art is the same).
- Structures stamp through the journaled setters; their placements are saved in `world_delta.buildings` (see `docs/systems/structures.md`).

## Measured (fill in after the first F5)
| Number | Value |
|---|---|
| synchronous bake avg / worst (`map stress`) | 21.3 / 23.2 ms (25 chunks, 2026-12-04) |
| 2048² allocate / fill (`map stress`) | 39.6 ms / 1,633 ms; data 32.61 MiB; peak 4,220 buffers, 81 surfaces; counters back to baseline (no leak) |
| `map bench` frame avg / p99 / worst | 16.67 / 16.77 / 16.89 ms; bake pump avg 0.92, p99 3.98, worst 4.36 ms; 30 bakes |
| demo generation 256² (+1,910 props) | 1,764 ms (2026-12-04) |
| animated pass over water | per-tile draws: **535 tiles 1.04 ms, over the 0.6 ms budget** (≈1.9 µs per `draw_sprite_part`) → vertex buffers (2026-12-04): **2,258 ops 0.078 ms** (spring), 1,339 ops 0.066 ms (winter), 165 vbuffers alive; map ground max 2.2 ms, draw world max 2.4 ms |
| live bake (sliced, summed) last / max | 18.6 / 31.9 ms per chunk → 6–11 frames at 3 ms; F3 idle: map bake 0.05, ground 0.02, above 0.13 ms; 60 FPS (1 % low 59) |

## Seasons per tile (Step 12)
The registry holds `MAP_SEASONS` (4) aset blocks (`aset = block × as_n1 + base`), each pinned to one season's art with `asset_frame_pinned`. The baker fills a 6×6 grid of 8-tile cells per chunk (`map_season_fill` → the resolver registered by `scr_weather`) and offsets asets / prop handles by the cell's block, so season seams follow region borders. A region's effective season change calls `map_defs_season_bump()` (new art epoch → progressive re-bake). `map season [name]` and MAP_DEMO key 1 now warp the clock to that season (details: [time_weather.md](time_weather.md) §3).
