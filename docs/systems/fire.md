# Fire, destruction and rebuilding (Step 54) — `fire_`

Status: **written 2026-12-12, `check_all` ALL OK; not compiled or played since it was finished** (`KI-060`).

Scripts: `scr_fire` (Society: simulation, save), `scr_fire_world` (Society: effects, player, drawing), `scr_fire_dev`
(Debug: console, `fire.*` selftests). Art: `fx/flame_s|m|l/loop`, `fx/smoke/loop` in the `vfx_spells` set; icons
`supply_oilflask`, `supply_firebomb`. Preview: `python tools/art/fire_preview.py`. Data: `balance.json` `fire.*`.

## Design
- Entry per burning building or tile. Caps 256 (64 buildings, 192 tiles); at a cap the weakest is replaced or the new one dropped.
- Time is whole game minutes. Near the hero (96 tiles) entries tick at 4 Hz, staggered by id; far ones, and catch-ups, in 10-minute
  Sim steps (hook order 610) with the same rules.
- Stages by hp share: smoke 1.0-0.7, flames 0.7-0.3, collapse 0.3-0; durations per material, scaled by the structure's hp.
- Spread only from flames / collapse: buildings within 2 tiles, one ring tile a minute; tiles to 4 neighbours.
  p = base x flammability x season x weather x (1 + 0.8 wind cos) x intensity/100. Rolls are hashes of (id, neighbour, age).
- Rain takes 6 intensity a minute, a bucket 15; without rain a fire regains 4. Wet ground (rain in the last hour) and stone refuse.
- Burnt building: plot `burnt`, after 24 h `ruined`, then the Step 51 queue rebuilds it (time x clamp(2 - tier progress, 1, 2)).
- Failure guards: hard 2-day limit per fire, one tile-edit batch a second, unloaded ground waits, one re-stamp a frame.

## API
`fire_ignite_at(tx, ty, [source], [igniter], [force])`, `fire_ignite_plot(town, i, ...)`, `fire_ignite_radius(tx, ty, r, ...)`,
`fire_extinguish(id)`, `fire_extinguish_all()`, `fire_bucket(entry)`, `fire_count([kind])`, `fire_danger_at(tx, ty)`,
`fire_town_burning(town)`, `fire_activity(npc)`, `fire_hash()`, `fire_export()/fire_import()`.

## Workers and doors (playtest fixes, 2026-12-12)
- A resident whose work plot is burnt, a ruin or being rebuilt does `haul` in work hours: yard (or granary, store, centre) ->
  site, carrying a log. Each hauler brings `fire.haul_units` materials and `fire.haul_labour` builder work per working hour.
- A body whose person goes indoors walks to the doorstep before it disappears (30 s limit). Firefighters each have their own spot.

## Player
Hold `interact` (nothing else selected): with a lit torch, 2 s sets the thing ahead alight; next to a fire with water within 10
tiles, throws a bucket (every 4 s). Oil Flask (2 animal fat + 1 linen cloth) and Fire Bomb (1 oil flask + 2 coal), workbench.
A direct hero or minion ignition of a building is reported as arson (Step 52).

## Console
`burn <town> [n]`, `burn mournvale`, `rebuild <town>`, `fire ignite [x y | town:plot]`, `fire extinguish [all|id]`, `fire list`.
F3 shows counts, drops and ms. (`fire <n>` is still Step 41's visual-only emitters.)

## Save
Module `fire` v1, order 168: entries, burnt shells, scorched tiles, waiting tile edits and re-stamps, oil pools, homeless day
counts, ruin ages, cleared lots, the Mournvale migration flag. Older saves: burnt plots get a 24 h clock on load.

## Differences from the step text
- Firefighting and fleeing are an activity override (like the Step 53 evacuation): `activities.json` has `fight_fire`, but there
  is no new goal in `goals.json` / `actions.json`. Buckets act by rule; near bodies walk well -> fire for show.
- Not made: ember particles, light curves, charred overlays (the Step 09 burnt art is used), Grave Fire (no skill node needs fire).
- Not wired: lava as a source, fire arrows (none exist), extra path cost around tile fires.
- Mournvale's scripted burn becomes plot states at the first midnight after the prologue.

## Budgets
Target 0.8 ms a frame with 20 buildings, sprites only (at most 200 draws), at most 16 lights.
Measured 2026-12-12 (18-22 buildings, F3 off): fire update avg 0.14-0.49 ms, max 2.86 ms; 59-60 fps. The far-plot test in the
spread was added after this measurement. The log line `fire: perf:` (every 10 s while burning) gives new numbers.
