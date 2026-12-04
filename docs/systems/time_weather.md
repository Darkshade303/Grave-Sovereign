# System: time, calendar, weather, lighting and seasons (Step 12)

**Scripts (IDE folder Time):** `scr_clock`, `scr_weather`, `scr_light`, `scr_time_selftests` · **Debug:** `scr_time_dev`
**Data:** `balance.json` `time.*` / `weather.*` ([schema](../schemas/balance.md)), [`climate.json`](../schemas/climate.md), [`lighting.json`](../schemas/lighting.md)
**Touches:** `scr_map_defs` + `scr_chunk` (per-tile season blocks), `scr_asset` (`asset_frame_pinned`), `scr_bld` (tracked point getters), `scr_asset_groups` (eviction clock), `scr_save_modules` (`clock` module), `scr_dev_map_demo` (season key / command), `obj_game`.

## 1. Clock (`clock_*`)

- **State:** `total` (integer game minutes since year 1, spring day 1, 00:00) + `frac` (sub-minute fraction, carried, never reset). Only `DT` drives it: per Step `frac += DT × scale`; whole minutes are advanced.
- **Calendar:** 1440 min/day, 4 seasons × 28 days, 112-day year, 7-day week (`CLOCK_*` macros). `clock_fields(total, out)` is the pure maths; getters `clock_hour`, `clock_day` (1–28), `clock_season` (0–3), `clock_season_name`, `clock_year` (≥ 1), `clock_weekday` (0–6), `clock_day_index`, `clock_minute_of_day`, `clock_minute_f` (with fraction), `clock_sun_progress` (0 at sunrise → 1 at sunset, clamped), `clock_is_night`, `clock_format(total)` / `clock_string()` → `Year 1, Spring, day 1, 08:00`.
- **Scale:** `time.scale` game minutes per real second (default 1 → 24 real min per day, 112 days ≈ 44.8 real hours per year). `clock_set_scale(x)`: override (saved), `< 0` clears it, `0` freezes.
- **Scheduler:** the Step 02 scheduler's GAME clock is kept **equal** to `total`. Every advance goes through `clock__advance_to`, which moves `sched_advance_game` in the same segments first, so game timers due inside a segment fire before that boundary's clock events. `clock__sync_sched` re-aligns after init / load (the scheduler never runs backwards: if it is ahead, the clock follows with a WARN).
- **Events** (`evt_emit`, payload `evt_scratch`: `hour`, `day`, `season` (name), `season_index`, `year`, `weekday`, `total_minutes`): `clock_hour_changed`, `clock_day_changed`, `clock_season_changed`, `clock_year_changed`, `clock_dawn`, `clock_dusk`. Advances are segmented at **every** event boundary (each full hour, the season's dawn and dusk minutes), so any jump fires exactly the events minute-by-minute stepping would, in the same order: at a boundary hour → day → season → year, then dawn / dusk.
- **Dawn / dusk:** per season from `time.dawn` / `time.dusk` (`HH:MM`): spring 06:00/19:00, summer 05:00/21:00, autumn 06:30/18:00, winter 07:30/16:30. A dusk ≤ dawn falls back to the defaults (WARN).
- **Moon:** `phase = floor((day_index mod 14) / 14 × 8)` (`time.moon_cycle_days`, `time.moon_phases`); 0 = new moon (day 1), 4 = full. `clock_moon_light()` = (1 − cos(2π·phase/phases)) / 2: 0 at new moon → 1 at full, used by lighting (`lighting.json` `moon.bonus` 0.35).
- **Pause:** `clock_pause(reason)` / `clock_resume(reason)` — tokens counted per reason (two takes need two releases; an unbalanced resume is ignored with one WARN). Game-state policy: `time.pause_states` (`PAUSED`, `MENU`, `LOADING`) applied by `clock_state_changed` from `obj_game.state_enter`. Inventory and skill screens are not game states, so they never pause. Dialogue: `TODO(step-38)`. `clock_pause_reasons()` lists the active ones.
- **Time warp:** `clock_warp_begin(minutes, [auto = true])` → resumable slices of ≤ `time.warp_slice_min` (10) minutes that **never cross a full hour** (a slice ends exactly on it, so a caller's hourly hooks run on whole hours). Auto warps run from `clock_update` within `time.warp_ms` (8 ms) per frame; Step 45 passes `auto = false` and calls `clock_warp_slice()` itself. `clock_warp_progress()` 0..1, `clock_warp_cancel()` (keeps what was advanced), `clock_warp_stats()` {start, target, frames, slices, max_us, last_us, cancelled}. The clock is paused while a warp runs. Weather is a pure function of time, so a warp costs nothing extra for it.
- **Save:** module `clock` v1 (order 10, after `core_sched`): `{total, frac, scale_override}`. Absent / new game → start date (`time.start`, default year 1 spring day 1 08:00). The old Step 06 stub shape `{}` loads as the start date with a WARN. Pause tokens and warps are runtime only.
- **Dev:** `time`, `time set HH:MM` (jumps **forward** to the next occurrence — the scheduler is monotonic), `time add <min>` (≤ 14 days at once), `time warp <min>` (0 = stop; GUI progress box; one summary line at the end), `timescale [x]`, `season [name]` (warps to day 1 of that season). Day / season / year / dawn / dusk events are echoed to the console except during warps.

## 2. Weather (`weather_*`)

- **States:** `WeatherState` `CLEAR, CLOUDY, RAIN, STORM, FOG, SNOW, ASH` (names in that order in `climate.json` `states`).
- **Climate table:** `climate.json`, one row per world region (17): `stickiness`, per season `weights` per state, `temp` [low, high] °C, `snow` allowed; optional `season_override` (frostmarch, wyrmspine_peaks = winter all year). Unknown regions use `weather.default_region` (greymoor_marches).
- **Pure function:** state(region c, block b) with blocks of `weather.block_hours` (3) game hours. Checkpoint every `weather.checkpoint_blocks` (8): a fresh weighted draw; each later block repeats the previous state with probability `stickiness`, else draws again. All draws are `rng_hash01(block, region, world_seed ^ salt)` — no RNG stream is consumed, nothing is saved, any block can be evaluated in ≤ 8 steps, and warp = step. A one-entry cache per region makes the next block cost one step. Seed = `save_session().world_seed` (0 before a game exists). The weights' season is the calendar season at the block's start, or the override.
- **Current region:** on the overworld the tracked region (`world_track_region`), elsewhere the last overworld region, before any world the default region.
- **Displayed state:** ramps in over `weather.ramp_s` (20 real s) on a block change and `weather.region_ramp_s` (5 s) when the current region changes; the previous state fades out at the same time (`weather_displayed()` → `state`, `prev`, `i_cur`, `i_prev`). Emits `weather_changed {region, state, prev}` when the displayed state changes.
- **Queries (any region, `""` = current):** `weather_state`, `weather_state_id`, `weather_state_at(region, block)`, `weather_intensity`, `weather_wind` (−1..1: smooth blend between per-block bases plus real-time gusts from sines; deterministic), `weather_temperature` (season range, coldest ~03:00 / warmest ~15:00, state offset), `weather_visibility`, `weather_wetness`, `weather_season_of(region)` (effective art season), `weather_regions`, `weather_block`, `weather_block_minutes`.
- **Hook stubs:** `weather_fire_spread_mult` (rain 0.2, storm 0; `TODO(step-54)`), `weather_fishing_mod` (`TODO(step-67)`), `weather_ai_vision_mult` (fog 0.5; `TODO(step-21)`), `weather_shelter_urgency` (`TODO(step-46)`).
- **Particles:** one particle system + one type per falling state (rain, snow, ash) + fog drift, created once in `weather_init` (counted `DevRes.PARTICLE` once) and destroyed in `weather_shutdown` (obj_game Clean Up). Drawn in the ABOVE pass (order 200) through `part_system_drawit`, only outdoors and while a map scene is live. Rate scales with intensity; total ≤ `weather.particles_max` (600 of the global 1,500). Falling particles drift with the wind.
- **Lightning:** during storms every `lightning_min_s`..`lightning_max_s` (6–20 s) from the `cosmetic` stream; a white additive flash `lightning_alpha` 0.5 → 0 over `lightning_fade_s` 0.25 s (drawn by the lighting pass); emits `weather_lightning {region, x, y}`.
- **Dev:** `weather` (state, intensity, wind, temperature, visibility, wetness, next block, particles), `weather set <state> [region]` (forces the displayed state; not saved), `weather clear`, `weather regions`.

## 3. Seasons on tiles (per tile, region borders)

- The tile-def registry (`scr_map_defs`) now holds **`MAP_SEASONS` (4) blocks** of asets: `aset = block × as_n1 + base`. Every block's handles are pinned to that season's art variant with `asset_frame_pinned(key, season)` (a key outside a variant group returns the plain handle). Average colours / fallbacks per block.
- The chunk baker asks a **season resolver** for a 6×6 grid of 8-tile cells (the 32-tile chunk + a one-cell ring for blob neighbours) in `unit_setup` (`map_season_fill`); `unit_row` / `unit_props` add `block × as_n1`. Seams therefore follow **region borders**, not chunk borders.
- Resolver (`weather__season_resolver`): overworld → per cell from the region layer → that climate region's effective season; a small map with `season: "none"` → summer art; other small maps → the current region's effective season. Effective season = `season_override`, else **winter while it snows** in a snow-allowed season, else the calendar season.
- When any region's effective season changes (calendar season change or snowfall starting / ending), `map_defs_season_bump()` increments the art epoch: resident chunks re-bake progressively under the Step 08 budget (visible / nearest first). The calendar season also drives the `season` asset variant (unpinned art: actors, icons).
- MAP_DEMO: key 1 and `map season <name>` now warp the clock to the next / named season instead of switching the variant.

## 4. Lighting (`light_*`, LIGHTING pass)

- **Pass (replaces the Step 03 stub):** light surface at 1/`surface_div` (240×135), cleared to the ambient colour; lights drawn with `bm_add` using **banded radial masks** (32/64/128 px, 8 bands) chosen by size and scaled; then fog tint (when foggy), the surface **multiplied** over the scene (`bm_dest_colour, bm_zero`) and the lightning flash (`bm_add`). Surface-loss recovery on every use (counter `DevRes.SURFACE`); GPU state pushed / popped. Skipped entirely in full daylight outdoors (ambient ≥ `day_skip` on all channels, no fog, no flash, not indoors, debug off).
- **Masks:** generated at runtime from a buffer (`light__make_mask`, `sprite_create_from_surface`) instead of a Python art set: exact sizes, no manifest, band count tunable in `lighting.json`. Counted and freed in `light_shutdown`.
- **Ambient:** keys in `lighting.json` relative to the season's sunrise / sunset (night (35,40,80) → dawn (230,150,110) → day white → dusk (240,140,100) → night), interpolated linearly by minute (with fraction, so no stepping), wrapping over midnight. Then the moon bonus at night (toward `moon.colour`, × night factor × moon light), then the weather multiplier (cloudy 0.9, rain / fog 0.85, storm 0.75, snow 0.9, ash 0.8, blended by the ramps).
- **Indoors:** an indoor map (`world_maps_is_indoor`) or the focus / tracked point inside a structure interior (`bld_interior_uid`) fades (`indoor_fade_s` 0.4 s) to the constant `indoor_colour` (70,60,55).
- **Lights:** registry `light_add(owner, x, y, radius, colour, [intensity], [flicker], [cond], [priority])` → id (cap `LIGHT_CAP` 256), `light_remove`, `light_remove_owner`, `light_move`, `light_set_enabled`, `light_count`. Conditions `LightCond.ALWAYS / NIGHT / INDOOR` (night lights fade in with the dark). Flicker = two sines of time + a position phase (no RNG).
- **Structure lights:** read every frame from `bld_lights_in_rect` around the view (deviation from "added / removed on chunk load": no duplicate registry, always matches the structures, cost measured with the pass). Types from `lighting.json` `types`: window / lamp at night, torch / campfire always, hearth only inside **the house the viewer is in**.
- **Budget:** ≤ `budget` (32) drawn per frame: priority first, then distance to the view centre (packed integer keys sorted with `ds_list_sort`); culled lights counted in the overlay and `light info`.
- **Dev:** `light add <radius> <r> <g> <b>` (near the view centre, owner `dev`), `light clear`, `light debug [on|off]` (green = drawn, red = culled), `light info`.

## 5. Update order (obj_game Step)

`sched_update` → **`clock_update`** → asset (eviction on the GAME clock) → input → … state logic → `world_update` → **`weather_update(live, light_indoor())`** → **`light_update(live)`** → `time_dev_update` → save timers → camera … `live` = MAP_DEMO, WORLD_DEMO, PLAYING, PAUSED (test scenes stay unlit and dry). Draw: ABOVE pass (weather particles, order 200) → LIGHTING (`light__pass`) → WORLD_UI (`light debug`, order 50) → GUI (warp box, order 850).

## 6. Budgets (VM) — first measurements 2026-12-04 (WORLD_DEMO, overlay avg / max over 120 frames)

| Item | Budget | Measured |
|---|---|---|
| `clock_update` idle | ≤ 0.02 ms | 0.005 / 0.014 ms |
| lighting update + pass, 32 lights | ≤ 1.2 ms | 0.048 ms update, 0 lights (cloudy day); 32 lights not recorded (`light info`) |
| weather update + particles | ≤ 0.6 ms | 0.089 / 0.116 ms (cloudy, 0 particles); rain / snow not recorded |
| time warp frame | ≤ 50 ms (target 8 ms) | not recorded (`time warp` summary: slowest frame) |

No per-frame allocation: candidate / selection arrays, debug marks, payload structs and the sort list are preallocated; strings are built only in the overlay (DEBUG, F3 open) and dev commands.

## 7. Decisions

- Per-tile seasons through 4 aset blocks with pinned handles; a season change re-bakes all resident chunks (rare: calendar season or snowfall in a region).
- Weather has no save module; dev forces are not saved.
- `time set` only jumps forward; `season <name>` warps to day 1 of that season.
- Masks generated at runtime, not by a Python art set.
- Structure lights queried per frame, not registered on chunk load.
- Small maps with `season: "none"` use summer art.

## 8. Tests

Selftests (`selftest time`): `time.clock_math`, `time.rollover_events`, `time.pause_tokens`, `time.warp_equals_step`, `time.save_roundtrip`, `time.weather_determinism`, `time.climate_table`, `time.light_budget`, `time.light_curve`. Python: `validate_data.py` schemas `climate`, `lighting`, balance `time.*` / `weather.*` (HH:MM, dusk after dawn, pause state names, default region).
