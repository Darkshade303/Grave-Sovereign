# System: structures (Step 09) — `bld_`

Scripts (IDE folder World): `scr_bld` (definitions, compile, registry, place/remove/state, doors, roof fade, save),
`scr_bld_render` (draw passes, debug view, console), `scr_bld_selftests` (`selftest bld`).
Python: `tools/structure_defs.py` (shared stamp rules + validation + parity table), `tools/art/gen_structures.py`,
`tools/art/sets/structures.py`, `tools/art/structures_preview.py`. Data: `datafiles/data/structures.json`
(schema `docs/schemas/structures.md`). Art: 8 sets `structures_<culture>` ×6, `furniture`, `props_outdoor`.

## Design (≤ 20 lines)
- A structure = a footprint grid of legend characters (wall, window, door, floor, furniture, interior) + doors,
  anchors, lights, roof. It is **stamped into the map** through the journaled `map_set_terrain/object`: walls,
  windows, doorways and furniture are 16×16 (or larger) **props** in the object layer; floors are **terrain**
  (`<culture>_<floor>`, flag `MAP_F_INTERIOR`, no blend overlays). So collision, nav costs, chunk baking, journal and
  save all come from Step 08 for free; bld only keeps a registry of instances.
- Placement needs buildable terrain under every footprint cell. Ground clutter whose prop family is listed in
  `structures.json` `clear_families` (flowers, tall grass, herbs, bones, bushes) or `clear_props` (`boulder_small`) is
  cleared when the structure is stamped and comes back on remove; any other object blocks (reason names it).
  `bld place <id>` without x y centres the footprint on the crosshair; a refusal blinks the footprint and the
  blocking cell red for 2 s (`bld__draw_flash`).
- Instance = `{uid, def_id, x, y, w, h, mirror, C (compiled def), state, hp, doors[{st, p, dir}], roof_alpha,
  inside, ut/uo/ua (the "under" tiles), lights}`. The "under" snapshot is taken at placement and restored on remove.
- Registry per attached map (`bld_attach(M)`): uid → instance (`ds_map`), list, per-chunk lists (spatial lookup
  `bld_at`, view culling). `bld_detach()` turns instances into pending records (re-applied on the next attach).
- Wall pieces are picked by a 4-neighbour wall mask: a wall whose south cell is not wall-like is a **facade**
  (`<c>_face_m<N1|E2|W4>`, shows the outer face); others are caps (`<c>_wall_m<N1|E2|S4|W8>`). Windows: `win_face`,
  `win_v`, `win_h`. Doors: style face / v / h by the same rule. Rules live in `structure_defs.py` and `scr_bld`
  header comment; the selftest `bld.plan_parity` pins them together (hashes printed by `python tools/structure_defs.py`).
- Mirroring (definitions with `mirror: true`): the grid is flipped horizontally at compile time (doors, anchors,
  lights, facings mirrored, furniture anchors moved by fw − 1); roofs use their own `roof_m` frame (light from the
  top-left must stay top-left).
- States: intact / ruin / burnt. Ruin/burnt re-stamp with a `ruin_styles` row: per wall cell `u = rng_hash(wx, wy,
  string_hash(style))/2^32` → keep the `_ruin`/`_burnt` piece, rubble prop, or nothing; doors and roof disappear,
  floors use `<floor>_ruin|_burnt`, furniture survives with `furniture_keep`. Deterministic by world position.
- Doors: closed / open / locked. Collision swaps instantly (`doorway_closed` solid ↔ `doorway_open` walkable,
  `map_set_object(..., rebake=false)`: the sill art is identical); the leaf is drawn by bld in GROUND (3 frames over
  `door_anim_s`). Interaction: nearest door centre within `door_reach_px` (`bld_interact`, `interact` action).
- Roof: one sprite per definition (`structure/<id>/roof[_m]`, origin bottom-left of the footprint, rises 1 tile)
  drawn in ABOVE with alpha. Tracked point inside the interior mask (4 corners ± `roof_hysteresis_px`, enter when
  all 4 in, leave when all 4 out) fades to `roof_alpha_inside` in `roof_fade_s` (linear). Tracked point = demo
  crosshair/walker now; the player: `TODO(step-16)`.
- Known limit: walls are baked into the ground surface, so actors always draw over walls (y-sorted walls:
  `TODO(step-16)`). Roofs hide actors inside until the fade.

## API (public)
- lifecycle: `bld_init()` (after map_init), `bld_register_save()` (after save_init), `bld_update()` (Step, after
  map_update), `bld_shutdown()` (before map_shutdown), `bld_attach(M)`, `bld_detach()`, `bld_attached()`
- queries: `bld_instance(uid)`, `bld_count()`, `bld_list()`, `bld_at(x, y)` → uid/-1, `bld_interior_uid(x, y)`,
  `bld_lights_in_rect(x0, y0, x1, y1, out)` → count (Step 12 hook), `bld_last_reason()`
- edits: `bld_can_place(id, x, y, [mirror])` → reason, `bld_place(id, x, y, [mirror])` → uid/-1,
  `bld_remove(uid)`, `bld_set_state(uid, BLD_INTACT|BLD_RUIN|BLD_BURNT)`
- doors: `bld_door_action(uid, door, "open"|"close"|"toggle"|"lock"|"unlock")` → reason, `bld_door_near(px, py,
  [reach])` → [uid, door], `bld_interact(px, py)` → message, `bld_set_tracked(px, py, [on])`
- save: `bld_save_buildings()` → buffer, `bld_load_buildings(buf, terrain_names, object_names)` → records/-1
- render/console/tests: `bld_register_render()`, `bld_register_commands()`, `selftest_register_bld()`

## Events
`structure_placed`, `structure_removed`, `structure_ruined` (+ `state`), `door_changed` — payloads in `events.md`.

## Save
- `world_delta.buildings` (binary, format 1): u32 format, u32 count; per record: string def, u32 uid, u16 x, u16 y,
  u8 mirror, u8 state, u8 w, u8 h; per cell u8 occupied (+ u8 terrain, u16 object, u16 above = under tiles,
  remapped by the section's name tables). Placements live here, not in the tile journal.
- module `structures` v1, order 110, after `world_delta`: `{format 1, items: [{uid, hp, state, doors: [state…]}]}` (Step 11: `state`, and items of generated structures by their uid).
- Load → pending records (the live registry is dropped) → applied by the next `bld_attach` with the saved under
  tiles and checks skipped. The map demo is re-generated identically, so loading a save made there restores the
  structures when the demo is entered again.
- Step 11 (`docs/systems/world_runtime.md`): **generated structures** (settlement buildings, walls, `maps.json`
  placements) are baked into `overworld.bin`; `bld_attach(M, world_gen_structures())` registers them without stamping,
  uid = `BLD_GEN_UID` (2^31) + y·2048 + x, `gen: true`; they are never in `world_delta.buildings` (their tiles are in
  the bin), cannot be removed, and their state / hp / doors go to the `structures` module. While the overworld is not
  active its structures are a snapshot (`bld_take_pending`) and saves read it through `bld_set_save_source`. A door's
  `target_map` / `target_entrance` make a door portal (`world_maps__rebuild_portals`).

## Budgets (VM)
| What | Budget | How measured |
|---|---|---|
| `bld_update` + door/roof draw, 100 structures in the area | ≤ 0.3 ms / frame | `bld debug on` line (update + draw, max), F3 `bld` scope |
| `bld_place` | ≤ 2 ms | `bld place` / `bld stress` (avg / max) |
| Per frame allocations | none (fixed `vis` / anim arrays, `evt_scratch` payloads) | — |
Only structures in the view's chunks (+2 tiles) are touched per frame; `BLD_VIS_MAX` 1024, `BLD_ANIM_MAX` 64.

## Commands, tests
`bld list | place <id> [x y] [mirror] | remove [uid] | ruin [uid] | burn [uid] | restore [uid] | info [uid] |
debug [on|off] | stress [n] | clear`, `door open|close|toggle|lock|unlock [uid door]` (defaults: the crosshair).
MAP_DEMO: key 5 walk mode (80 px/s, collision), E (`interact`) door. Selftests (11): `bld.compile_all`,
`bld.place_remove`, `bld.reasons`, `bld.clear_clutter`, `bld.doors`, `bld.roof_fade`, `bld.ruin_burn`, `bld.lights`, `bld.delta_log`,
`bld.save_roundtrip`, `bld.plan_parity`. Python: `validate_data.py` (schema + art references), art build checks.

## Art
Kits per culture (imperial, peasant, frontier, bandit, crypt, cathedral): wall caps ×16 masks, facades ×8,
windows (face lit/unlit, v, h), foundation, door frames `structure/<c>_door/{face,h,v}_{0,1,2,locked}`, floors
(+ `_ruin`/`_burnt`), chimney; every piece with `_ruin` and `_burnt` props. Roofs per definition (hip planes, 7 roof
styles). Furniture (25 kinds) and outdoor props (well, stall, signpost, haystack, fence, torch pole, lamppost,
statue, rubble, burnt beams, doorways). Previews: `tools/out/art_structures_houses.png` (roof off | on | mirrored),
`art_structures_ruin_strip.png`, contact sheets.

## Measured (fill in after the first F5)
- First F5 2026-12-04: 117/118 (`bld.save_roundtrip`: struct-literal read order, fixed); first `bld place` 2.34 ms
  (includes compiling the definition on first use; later placements of the same id skip it) · flowers blocked a house → `clear_families`
- Playtest 2026-12-04: `bld stress 100` placed 100/100, avg 0.626 ms, **max 3.575 ms** (first use of each definition
  compiled it inside `bld_place`) → definitions are now compiled at boot / registry rebuild (`bld__precompile_all`,
  log line "compiled N structure layouts"); compiled layouts are also refreshed when `reload data` replaces a row.
- After precompiling: stress 100 avg 0.555 / max 2.833 ms; stress 250 avg 0.325 / max 3.593 ms → tiles now written with
  one `map_set_block` per placement + bounding-box candidates for the overlap check (re-measure).
- selftest bld: … · `bld stress 100`: place avg … / max … ms · `bld debug`: update … ms, draw … ms
