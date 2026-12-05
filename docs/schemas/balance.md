# Schema: balance

**File:** `datafiles/data/balance.json` · **Loaded by:** `data_balance_load()` in `scr_core_data` (boot, and `data_reload_all()`) · **Owner step:** 02 · **Schema version:** 1

Nested tunables (not the `rows` format). Read with `data_bal("dotted.path", default)`; a missing path or a value of a different type than the default returns the default (WARN once for a type mismatch). Hot paths read once at init/reload and cache.

## Shape
```json
{
  "schema": 1,
  "core": {
    "log":   { "ring_size": 500 },
    "sched": { "budget_ms": 1.5, "catchup_cap": 100 }
  },
  "rng": { "master_seed": 12345 },
  "camera": { "follow_k": 10, "shake_decay": 1.5, "shake_max_px": 6 },
  "render": { "rq_capacity": 4096, "rq_margin": 160 },
  "art": { "preload_budget_mib": 96, "max_resident_mib": 256, "load_ms": 4, "unload_after_min": 10 },
  "save": { "autosave_interval_s": 300, "budget_ms": 50 },
  "chunk": { "bakes_per_frame": 2, "bake_ms": 3, "cache_surfaces": 64 }
}
```

## Keys
| Path | Type | Default | Range | Read by | Meaning |
|---|---|---|---|---|---|
| `schema` | number | 1 | — | — | file version |
| `core.log.ring_size` | number | 500 | 16–10000 | obj_game → `log_set_ring_size` | log lines kept in memory (console, `log tail`, `log copy`) |
| `core.sched.budget_ms` | number | 1.5 | > 0 (min 0.05) | obj_game → `sched_init` | time-sliced job budget per Step |
| `core.sched.catchup_cap` | number | 100 | ≥ 1 | obj_game → `sched_init` | max fires of one repeating timer per clock advance |
| `rng.master_seed` | number | 12345 | masked to 32 bits | obj_game → `rng_init` | default seed before a game exists; Step 06 re-seeds every stream from the per-game `world_seed` |
| `camera.follow_k` | number | 10 | > 0 | obj_game → `cam_init` | follow stiffness k in `c += (t − c)(1 − e^(−k·DT))` |
| `camera.shake_decay` | number | 1.5 | > 0 | obj_game → `cam_init` | trauma lost per second |
| `camera.shake_max_px` | number | 6 | ≥ 0 | obj_game → `cam_init` | shake offset at trauma 1 (× trauma²) |
| `render.rq_capacity` | number | 4096 | ≥ 1 | obj_game → `render_init` | y-sort queue entries per frame |
| `render.rq_margin` | number | 160 | ≥ 0 | obj_game → `render_init` | px above/below the view still sorted (taller sprites) |
| `art.preload_budget_mib` | number | 96 *(tunable)* | 1–2048 | `tools/art/build.py`, `validate.py` | the art build fails when all `preload: true` sets together exceed this (MiB of w×h×4 pages) |
| `art.max_resident_mib` | number | 256 *(tunable)* | 1–8192 | obj_game → `asset_init` | lazy art above this is evicted oldest-first (referenced groups never) |
| `art.load_ms` | number | 4 *(tunable)* | 0.1–100 | obj_game → `asset_init` | lazy page load budget per frame (one page per frame at most; a slower page is counted as over budget) |
| `art.unload_after_min` | number | 10 *(tunable)* | ≥ 0 | obj_game → `asset_init` | game minutes an unreferenced lazy group stays resident (console `art unload_after` overrides) |

| `save.autosave_interval_s` | number | 300 *(tunable)* | ≥ 0 | obj_game → `save_init` | seconds of PLAYING between autosaves (0 = timer off); `save autosave <s>` overrides at runtime |
| `save.budget_ms` | number | 50 | ≥ 1 | obj_game → `save_init` | a save slower than this logs a WARN |
| `chunk.bakes_per_frame` | number | 2 | 1–16 | obj_game → `map_init` | chunk bakes completed per frame at most |
| `chunk.bake_ms` | number | 3 | 0.1–50 | obj_game → `map_init` | time slice for chunk baking per frame (a bake over the slice resumes next frame) |
| `chunk.cache_surfaces` | number | 64 | 4–1024 | obj_game → `map_init` | 512² chunk surfaces kept (LRU; 1 MiB VRAM each) |
| `structures.roof_fade_s` | number | 0.25 | 1/60–5 | `bld_init` | seconds for a roof to fade fully in or out |
| `structures.roof_alpha_inside` | number | 0.15 | 0–1 | `bld_init` | roof alpha while the tracked actor is inside |
| `structures.roof_hysteresis_px` | number | 4 | 0–8 | `bld_init` | half-size of the 4-corner box that decides inside / outside |
| `structures.door_reach_px` | number | 24 | 4–64 | `bld_init` | `interact` reaches a door whose centre is this close |
| `structures.door_anim_s` | number | 0.15 | 1/60–2 | `bld_init` | door leaf animation (3 frames) |
| `world.stream_radius` | number | 3 | 2–6 | obj_game → `world_init` | chunks loaded within this Chebyshev radius of the focus chunk; unload beyond +1 (must cover the Near tier, `world_runtime.md`) |
| `world.loads_per_frame` | number | 2 | 1–16 | `world_init` | chunk loads per frame at most |
| `world.load_ms` | number | 1.5 | 0.1–16 | `world_init` | streaming time per frame (one load always runs) |
| `world.region_hysteresis` | number | 4 | 0–16 | `world_init` | tiles a new region must hold in the 4 directions before it is taken |
| `world.track_hz` | number | 4 | 1–60 | `world_init` | region / zone checks per second |
| `world.fade_s` | number | 0.25 | 0.01–5 | `world_init` | `map_enter` fade out and fade in, each |
| `world.load_budget_s` | number | 2 | 0.1–60 | `world_init` | boot load budget (a WARN when exceeded) |
| `world.discover_radius` | number | 1 | 0–4 | `world_init` | chunks around the focus chunk marked discovered |
| `world.warm_radius` | number | 2 | 0–4 | `world_init` | chunks loaded synchronously before play (boot, teleport, map switch) |

## Rules
- Later steps add their own top-level section (`combat.*`, `magic.*`, …) and a row per key here **and** in `BALANCE_KEYS` of `tools/validate_data.py` (unknown keys are reported as WARN).
- Never change a number from `design/GAME_DESIGN.md` silently: put it here and note it in `PROJECT_STATE.md` §13.

## Changelog
| Schema | Step | Change |
|---|---|---|
| 1 | 02 | created (`core.log`, `core.sched`, `rng`) |
| 1 | 03 | added `camera.*`, `render.*` (no format change) |
| 1 | 05 | added `art.*` (no format change) |
| 1 | 06 | added `save.*` (no format change) |
| 1 | 08 | added `chunk.*` (no format change) |
| 1 | 09 | added `structures.*` (no format change) |
| 1 | 11 | added `world.*` (no format change) |

## Step 12 keys (clock and weather)
| Path | Type | Default | Range | Read by | Meaning |
|---|---|---|---|---|---|
| `time.scale` | number | 1 | 0–600 | obj_game → `clock_init` | game minutes per real second (`TIME_SCALE`); console `timescale` overrides (saved) |
| `time.start.year` / `.season` / `.day` / `.hour` / `.minute` | number / string | 1 / "spring" / 1 / 8 / 0 | year ≥ 1, day 1–28, hour 0–23, minute 0–59 | `clock_init` | start date of a new game |
| `time.dawn.<season>` | string HH:MM | 06:00 / 05:00 / 06:30 / 07:30 | 00:00–23:59 | `clock_init`, lighting curves | sunrise per season |
| `time.dusk.<season>` | string HH:MM | 19:00 / 21:00 / 18:00 / 16:30 | after dawn | same | sunset per season |
| `time.pause_states` | array of state names | ["PAUSED","MENU","LOADING"] | `GameState` names | `clock_state_changed` | game states that stop the clock |
| `time.moon_cycle_days` | number | 14 | 1–112 | `clock_init` | moon cycle length |
| `time.moon_phases` | number | 8 | 1–32 | `clock_init` | phases per cycle |
| `time.warp_slice_min` | number | 10 | 1–60 | `clock_init` | max game minutes per warp slice |
| `time.warp_ms` | number | 8 | 0.5–50 | `clock_init` | auto-warp budget per frame |
| `weather.block_hours` | number | 3 | 0.5–24 | `weather_init` | game hours per weather block |
| `weather.checkpoint_blocks` | number | 8 | 1–64 | `weather_init` | blocks between fresh draws (max evaluation chain) |
| `weather.ramp_s` / `weather.region_ramp_s` | number | 20 / 5 | 0.1–600 | `weather_init` | real seconds of the visual ramp on a block change / region change |
| `weather.particles_max` | number | 600 | 0–1500 | `weather_init` | weather particles alive at most |
| `weather.lightning_min_s` / `_max_s` | number | 6 / 20 | 0.5–600, min ≤ max | `weather_init` | interval between lightning flashes in storms |
| `weather.lightning_alpha` / `_fade_s` | number | 0.5 / 0.25 | 0–1 / 0.01–5 | `weather_init` | flash strength and fade |
| `weather.default_region` | string | "greymoor_marches" | a `climate.json` id | `weather_init` | climate used outside known regions / before the world loads |

## Step 13 keys (navigation)
| Key | Type | Default | Range | Read by | Meaning |
|---|---|---|---|---|---|
| `nav.nodes_per_frame` | number | 300 | 16–5000 | `nav_init` | A* / field / coarse budget units per frame |
| `nav.ms_per_frame` / `nav.ms_cap` | number | 0.9 / 1.5 | 0.05–16 / 0.1–32 | `nav_init` | soft time budget per frame; hard cap (frames above it are counted in `nav stats`) |
| `nav.window` / `nav.window_margin` | number | 192 / 16 | 32–192 / 0–64 | `nav_init` | A* window side; margin around the start/goal box (farther goals fail fast) |
| `nav.max_nodes` | number | 8000 | 64–36864 | `nav_init` | default node limit per request (then partial / failed) |
| `nav.epsilon` | number | 1 | 1–5 | `nav_init` | default heuristic weight (1 = optimal) |
| `nav.cache_size` | number | 128 | 0–512 | `nav_init` | cached paths (LRU) |
| `nav.field_pool` / `nav.field_window` / `nav.field_expire_s` | number | 4 / 96 / 10 | 1–16 / 16–192 / 0.5–600 | `nav_init` | flow fields: pool size, window side, expiry of unreferenced fields |
| `nav.leg_tiles` | number | 64 | 16–160 | `nav_init` | route leg length (tiles) |
| `nav.stuck_progress_tiles` / `nav.stuck_window_s` / `nav.stuck_fails` | number | 0.5 / 1.0 / 3 | 0.05–8 / 0.1–10 / 1–20 | `nav_init` | stuck detection: progress per window; windows before `nav_stuck` |
| `nav.stale_s` | number | 30 | 1–3600 | `nav_init` | finished requests never released are released after this (WARN) |
| `actors.budget_ms` | number | 2.0 | 0.1–16 | `actor_init` | actor update slice per frame (Active never skipped; Near resumes from a cursor) |
| `actors.hash_cell` | number | 64 | 16–512 | `actor_init` | spatial hash cell px |
| `actors.tier_active_px` / `actors.tier_near_px` | number | 400 / 1280 | 64–4096 / 64–16384 | `actor_init` | temporary tier radii (design §16; Step 45 owns them as `sim.*`) |
| `actors.tier_hysteresis` | number | 0.1 | 0–0.5 | `actor_init` | leaving a tier needs radius × (1 + h) |
| `actors.near_hz` | number | 10 | 1–60 | `actor_init` | Near tick rate (phased by id) |
| `actors.starve_frames` | number | 30 | 2–600 | `actor_init` | a Near actor later than this counts as starved (F3) |
| `actors.check_every` | number | 8 | 1–256 | `actor_init` | budget clock check interval (actors) |
| `actors.push_speed` | number | 30 | 0–400 | `actor_init` | soft separation push px/s |
| `actors.knockback_decay` | number | 12 | 0–100 | `actor_init` | knockback impulse decay per second |
| `actors.view_margin` | number | 32 | 0–256 | `actor_init` | draw culling margin around the view px |
| `actors.facing_bias` | number | 1.25 | 1–4 | `actor_init` | the other axis must win by this factor to change facing |
| `actors.spawn_nudge_tiles` | number | 4 | 0–16 | `actor_init` | spawn inside a solid: search radius in tiles, else refused |
| `actors.death_timeout_s` | number | 5 | 0.1–60 | `actor_init` | destroy a dead actor even if its death clip never ends |
| `actors.shadow_alpha` | number | 0.3 | 0–1 | `actor_init` | blob shadow alpha |
