# Towns (Step 43)

Scripts: `scr_town` (Society), `scr_town_dev` (Debug: console, F3 lines, 7 selftests). Tools (`tools/worldgen/`):
`town_catalogue.py` (buildings, plot types, towns.json), `town_planner.py` (one plot plan per town).
Schemas: `docs/schemas/towns.md`, `plot_types.md`, `town_plan.md`.

## Design
1. The planner decides everything offline. At run time a town only turns plot **states** into tiles. No random calls.
2. Plot states: empty, foundation, building (stage 1-3), built, damaged, burnt, ruined. State is the saved truth.
3. **Tiles are derived, not stored.** `town_overlay_chunk` writes roads, walls and plots into every overworld chunk when
   it loads (after the world file, before the journal). Nothing of the towns is in `world_delta`.
4. `town_reconcile`: target = chain step for the tier when `min_tier <= tier`, else empty. Burnt / ruined plots inside
   the tier stay; out-of-tier ones are cleared; pinned plots (hand-built Mournvale) never change.
5. Tier change: states change at once; the town recompiles in slices (`town.apply_budget_ms` 3), swaps its structure
   instances, then refreshes `town.reload_per_frame` (2) resident chunks per frame. The renderer re-bakes at its own rate.
6. World file: settlement buildings and walls are no longer baked (`world_dressing.json` `bake: false`).
7. Load / new game: states restored, towns recompiled in the LOADING state (or before the overworld is entered).

Failure modes: no room for a capacity building -> the planner fails with town and shortfall (fields and graveyards are
decoration and only noted); a missing plan file -> that town is skipped with an ERROR; a plan that changed since a save
-> plots rebuilt from the saved tier with a WARN.

## Differences from the step text
- Edits do not go through `bld_place` / `map_set_terrain` (point 3 replaces them; no fix-up pass is needed).
- Gates are openings with posts, not door objects. Roads reuse the world roads already ending at each town (no new A*).
- Mournvale: every added plot has `min_tier` 3, so its starting look is the authored village.
- All building doors face south.

## Public API
`town_init()`, `town_shutdown()`, `town_get(id)`, `town_ids()`, `town_at(tx, ty)`, `town_tier_for(points)`,
`town_start_points(tier)`, `town_tier_row(tier)`, `town_set_points(id, points)` -> {tier, wanted, ops},
`town_set_plot(town, index, state, [stage])`, `town_reconcile(town, tier)`, `town_hash(id)`,
`town_slots(id)` -> {beds, work, poi, posts, shelter}, `town_shop_tier(shop_row)`, `town_log(town, text)`,
`town_export(town)` / `town_import(town, data)`, `town_new_record(row, plan)`, `town_update()`,
`town_boot_step(ms)`, `town_ensure_all()`, `town_compile_now(town)`, `town_gen_structures(base)`,
`town_overlay_chunk(cx, cy, buffer)`, `town_adopt_pinned()`.
Added elsewhere: `bld_compose`, `bld_gen_add`, `bld_gen_remove`; `map_chunk_reinstall`, `map_journal_erase_rect`,
Map field `overlay`; `world_stream_refresh_chunk`.

## Events
`town_tier_changed {town_id, old_tier, new_tier, points}`, `town_plot_changed {town_id, plot_id, old_state, new_state}`.
Listens: `structure_ruined` (pinned plots).

## Save
Module `towns` v1, order 50 (after `world_delta`): per town points, tier, treasury, plots (state*100 + level*10 +
stage), event log, flags. Untouched generated structures are no longer written by the `structures` module.

## Budgets (unmeasured)
Idle: 0 (no per-town tick). Apply: <= 3 ms per frame + 2 chunk refreshes. Load: all towns compiled once in LOADING.

## Console
`towns`, `town <id>`, `town plots <id|off>`, `town hash <id>`, `town burn <id> <plot>`, `prosperity <id> <points>`.

## Rebuilding (only after changing buildings or the world)
```
python tools\worldgen\town_catalogue.py
python tools\art\build.py --set structures
python tools\worldgen\generate.py
python tools\worldgen\make_map_art.py
python tools\worldgen\scenes\build_greymoor.py
python tools\worldgen\town_planner.py
python tools\check_all.py
```
New plan files must also be listed in `GraveSovereign.yyp` Included Files. Report: `tools/out/town_report.md`,
previews `tools/out/towns/<id>_t<tier>.png`.
