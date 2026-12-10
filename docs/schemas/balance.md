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
| `sim.radius.active` / `sim.radius.near` | number | 400 / 1280 | 64–4096 / 64–16384 | `sim_init`, `actor_init` | tier radii in px (design §16) |
| `sim.hyst` | number | 1.15 | 1–2 | same | leaving a tier needs radius × this |
| `sim.dwell_frames` / `sim.tier_every` | number | 120 / 6 | 0–600 / 1–60 | `sim_init` | minimum frames in a tier; frames between tier passes |
| `sim.cap_active` / `sim.view_margin` | number | 250 / 64 | 1–1000 / 0–512 | `sim_init` | most Active actors; px around the view that count as Active |
| `sim.budget_ms.{total, manager, active, near, far, far_floor}` | number | 3.5 / 0.3 / 1.5 / 0.8 / 0.9 / 0.3 | 0.05–16 | `sim_init` | frame budget slices |
| `sim.far.min` / `sim.far.max` | number | 1 / 60 | 1–60 / 1–126 | `sim_init` | game minutes between Far updates of one agent |
| `sim.materialise_per_frame` / `sim.dematerialise_per_frame` | number | 8 / 16 | 1–64 | `sim_init` | bodies made / removed per frame |
| `sim.catchup.step_min` / `ms_per_frame` | number | 10 / 12 | 10 / 1–100 | `sim_catchup_init` | catch-up slice and frame budget |
| `sim.fight.exponent` / `rounds` | number | 2 / 3 | 1–6 / 1–10 | `sim_fight_resolve` | abstract fight odds and attrition rounds |
| `sim.road_speed` / `short_hop_tiles` / `route_cache` | number | 1.25 / 20 / 512 | see validator | `sim_action_init` | abstract travel |
| `sim.wander_px` / `dev_brain` | number, bool | 96 / true | — | sim | dev brain range, temporary brain (`chronicle_cap` moved to `chronicle.cap`, Step 49) |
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

## Step 16 keys (player, interaction, camera)
| Key | Type | Default | Range | Read by | Meaning |
|---|---|---|---|---|---|
| `camera.player_follow_s` | number | 0.12 | 0.01–2 | `actor_player_init` | camera smoothing time constant while following the hero (`cam_set_follow_k(1/s)`) |
| `camera.lookahead_px` / `camera.lookahead_mouse_px` | number | 24 / 120 | 0–96 / 1–480 | `actor_player_init` | max look-ahead toward the aim; cursor distance for full look-ahead |
| `player.walk_speed` | number | 80 | 10–400 | `actor_pc_cfg` | walk px/s (× stat `move_mult`) |
| `player.accel_frames` / `player.stop_frames` | number | 4 / 3 | 1–60 | `actor_pc_cfg` | frames to full speed / to stop |
| `player.aim_mouse_s` | number | 2 | 0–30 | `actor_pc_cfg` | mouse aims while moved/pressed within this many seconds |
| `player.aim_hysteresis_deg` | number | 10 | 0–40 | `actor_pc_cfg` | extra degrees past 45 before the 4-way facing flips |
| `player.aim_origin_dy` | number | -8 | -24–0 | `actor_pc_cfg` | aim origin above the feet (px) |
| `player.dodge_px` / `player.dodge_cost` / `player.dodge_cooldown_s` | number | 48 / 20 / 0.15 | 0–200 / 0–100 / 0–5 | `actor_pc_cfg` | roll distance, stamina cost, cooldown after the roll |
| `player.iframe_start_s` / `player.iframe_end_s` | number | 0.05 / 0.25 | 0–1 | `actor_pc_cfg` | i-frame window inside the roll |
| `player.stamina_max` / `player.stamina_regen` / `player.stamina_delay_s` | number | 100 / 20 / 0.8 | 1–1000 / 0–200 / 0–10 | `actor_pc_cfg` | controller fallback only (Step 18: the hero's `stamina_max` / `stamina_regen` stats are used), delay after spending |
| `player.sprint_enabled` | bool | false | — | `actor_pc_cfg` | optional sprint (off by design) |
| `player.sprint_mult` / `player.sprint_cost` | number | 1.5 / 10 | 1–3 / 0–100 | `actor_pc_cfg` | sprint speed factor, stamina per s |
| `player.start_search_tiles` / `player.unstick_tiles` | number | 32 / 8 | 1–128 / 1–32 | `scr_player` | spawn search radius at Mournvale; push-out radius when inside a solid |
| `interact.range_px` | number | 24 | 4–128 | `actor_interact_init` | default interactable range |
| `interact.refresh_hz` | number | 20 | 1–60 | `actor_interact_init` | selection refresh rate |
| `interact.cone_deg` / `interact.near_px` | number | 80 / 10 | 10–360 / 0–32 | `actor_interact_init` | front cone width; always valid when closer |
| `interact.keep_margin` | number | 0.15 | 0–1 | `actor_interact_init` | selection hysteresis |
| `interact.query_px` / `interact.door_scan_px` / `interact.cell` | number | 64 / 48 / 64 | 16–256 / 16–256 / 16–512 | `actor_interact_init` | candidate radius; door adapter radius; registry cell px |
| `interact.message_s` | number | 3 | 0.5–20 | `actor_interact_init` | message (sign text, results) display time |

## `stats.*` and `progression.*` (Step 18, read by `scr_stats` / `scr_stats_prog`; docs/systems/stats.md)
| Key | Type | Default | Range | Read by | Meaning |
|---|---|---|---|---|---|
| `stats.attr_cap` | number | 100 | 1–1000 | `stats__build` | max invested points per attribute |
| `stats.start_points` | number | 0 | 0–1000 | `stats__hook_init` | unspent attribute points of a new hero |
| `stats.max_mods` | number | 64 | 8–64 | `stats_mod_add` | modifier cap per actor (oldest temporary dropped) |
| `stats.milestone_every` / `stats.milestone_mult` | number | 10 / 2 | 1–100 / 0–100 | `stats__build` | milestone spacing; milestone base = mult × per-point number (unless `milestone.base`) |
| `stats.defs.<stat>` | {base, min, max, group, order, fmt} | 31 stats | min ≤ base ≤ max | `stats__build` | derived stat registry; group resources/offence/defence/magic/legion; fmt int/per_s/mult_pct/pct/times/dec1; hp/mana/stamina max+regen and move_speed required |
| `stats.per_point.<attr>.<stat>` | number or {per, every, cap} | see file | — | `stats__build` | per invested point (every = points per step; cap = max total from the attribute). Might phys +1.5 %; Vigor hp +8, regen +0.05/s, poison/disease +0.5; Agility move +0.4 % (cap 40 %), attack speed +0.4 %, crit +0.25 %, stamina +1; Intellect spell +1.5 %, mana +5, spell XP +0.8 %; Willpower mana regen +2 % of base, status +0.5 %, interrupt +0.3 %; Command legion +1 / 2 pts, minion hp / dmg +1 %, active minions +1 / 25 pts, raise quality +0.5 % |
| `progression.level_cap` | number | 100 | 2–1000 | `stats__prog_build` | level cap |
| `progression.xp_base` / `progression.xp_exp` | number | 60 / 1.85 | ≥ 1 / 0.1–5 | `stats__prog_build` | xp_next(L) = round_half_up(base × L^exp) |
| `progression.kills_per_level` | [[level, K]] | [[1,8],[10,8],[30,25],[60,60],[90,120]] | ascending, K > 0 | `stats_kills_per_level` | even-level kills per level, linear between anchors |
| `progression.diff_up_step` / `diff_up_cap` / `diff_flat_below` / `diff_down_step` / `diff_down_floor` | number | 0.1 / 1.5 / 4 / 0.15 / 0.1 | — | `stats_diff_mult` | level difference multiplier |
| `progression.attr_points` / `skill_points` / `skill_from_level` | number | 5 / 1 / 2 | — | `stats__level_up` | per level-up grants |
| `progression.tenth_every` / `tenth_attr_points` / `tenth_skill_points` | number | 10 / 3 / 1 | — | `stats__level_up` | extra grants (+ title) every 10th level |
| `progression.spell_tier_every` / `spell_tier_max` | number | 10 / 10 | — | `stats_spell_tier_cap` | min(max, 1 + floor(level / every)) |
| `progression.respec_free_until` / `respec_souls_div` | number | 10 / 5 | — | `stats_respec` | free respec up to this level; later cost level × invested / div souls (Step 35) |
| `progression.kill_xp_kinds` | [kind] | ["monster", "animal"] | actor kinds | `stats_kill_xp_kind` (combat kill XP, Step 19) | kinds that give kill XP |

## `combat.*` (Step 19, read by `combat_init`; docs/systems/combat.md)
| Key | Type | Default | Range | Meaning |
|---|---|---|---|---|
| `combat.variance` | number | 0.1 | 0–0.5 | damage variance ±, uniform from the `combat` stream |
| `combat.mitigation_k` / `combat.mitigation_min_x` | number | 100 / −50 | ≥ 1 / −99–0 | mitigation k / (k + x), x clamped ≥ min (−50 = at most ×2) |
| `combat.hero_iframes_s` | number | 0.35 | 0–5 | hero immunity after a hit that removed hp |
| `combat.status_resist_cap` | number | 0.8 | 0–1 | cap of status_resist in the status chance |
| `combat.stun_dr_window_s` / `combat.stun_dr_factor` | number | 8 / 0.5 | — | stun diminishing: repeats within the window × factor each |
| `combat.corpse_cap` | number | 200 | 1–10000 | temporary corpse registry (FIFO) |
| `combat.training_restore_s` | number | 5 | 0–600 | training dummy heals to full after this long without damage |
| `combat.contributors` | number | 4 | 1–4 | documented cap of kill contributors (fixed 4 in code) |
| `combat.projectiles_cap` / `combat.effects_cap` | number | 256 / 128 | 1–4096 | pool sizes |
| `combat.budget_ms` | number | 1.0 | > 0 | F3 turns the `combat:` line yellow above it |
| `combat.debug_shape_s` | number | 0.5 | 0–10 | `debug combat` shape lifetime |
| `combat.hitstop.normal/heavy/slam` | number | 3 / 5 / 6 | 0–30 frames | hit-stop by attack class (crit ≥ heavy) |
| `combat.poise.hero/default/stagger_s/regen/regen_delay_s/windup_mult` | number | 30 / 20 / 0.4 / 10 / 2 / 2 | — | poise per actor (def `combat.poise` overrides), stagger, regen, windup protection |
| `combat.xp_share.player/minion` | number | 1.0 / 0.5 | 0–10 | kill XP shares (unused since Step 25 B: one pool per kill, `legion.xp_hero_min`) |
| `combat.numbers.cap/rise_px/life_s/fade_s/merge_s` | number | 64 / 24 / 0.7 / 0.25 / 1.0 | — | damage numbers |
| `combat.colours.<type\|heal\|immune>` | "#rrggbb" | see file | — | number colours |
| `combat.shake.scale/max` | number | 1.0 / 0.6 | — | shake multiplier (Step 79 toggle) / cap |
| `combat.noise.hit/impact/death` | number | 160 / 120 / 240 | px | `noise_made` radii |
| `combat.aim_assist.strength/cone_deg/bias_deg/reach_mult` | number | 1.0 / 20 / 15 / 1.5 | — | gamepad aim assist |
| `combat.hero.weapon_base/per_level` | number | 8 / 0.1 | — | hero swing base by level (until gear, Step 33) |
| `combat.hero.combo` | [attack id] | hero_staff_1..3 | ids in attacks.json | the `primary` chain |
| `spawn.*` | numbers | see balance.json | >= 0 | Step 21 B: capacity cap, activation, attempt timing, distances, respawn, elite, packs, loot |
| `ai.*` | numbers | see balance.json | >= 0 | Step 21 monster AI: think rate, senses, LOS cap, leash, return, pathing, packs, morale / flee, ranged, charge, howl |
| `combat.hero.buffer_s/chain_reset_s/move_mult` | number | 0.2 / 0.5 / 0.35 | — | input buffer, chain reset, move speed while attacking |
The crit multiplier is the `crit_mult` stat (`stats.defs.crit_mult.base` 1.5).
| `tree.respec_free_until` / `tree.respec_souls_div` | number | 10 / 5 | >= 0 / >= 1 | `tree_init`, `tree_respec_price` | Step 26: skill respec is free up to this hero level; above it costs ceil(level / div) Souls per refunded point (same numbers as `progression.*`, which they default to) |
| `tree.max_rank` / `tree.overlap_cells` | number | 5 / 0.8 | 1-5 / 0-2 | `tree__build`, validator | highest `max_rank` of a node; nodes of a branch closer than this many cells overlap |
| `tree.known_systems` | [string] | 30 names | — | `tree_system_register`, validator | system names a planned node may wait for (docs/schemas/skill_tree.md) |

## `economy` (Step 35)
`ilvl_exponent` 1.1, `sell_ratio` 0.30, `max_buy_share` 0.6, `min_price` 2 (cheapest buy price; keep >= 2), `repair_ratio` 0.30, `region_index` {region: multiplier}, `prosperity` [tier 1..5], `reputation` {per_point, min, max, refuse_below}, `haggle_min` / `haggle_max`, `budget` {base, per_tier, regen}, `buyback_slots` 12, `log_ring` 500, `log_days` 60.

## `minimap`, `worldmap`, `fast_travel` (Step 36; docs/systems/worldmap.md)
| Key | Default | Meaning |
|---|---|---|
| `minimap.zoom_levels` / `default_zoom` | [0.5, 1, 2] / 1 | px per tile; index of the start level |
| `minimap.enemy_radius_tiles` / `query_s` | 18 / 0.25 | enemy dots: radius, seconds between queries |
| `minimap.cache_chunks` | 64 | chunk textures kept |
| `worldmap.reveal_radius` / `shrine_reveal_radius` / `reveal_s` | 16 / 48 / 0.25 | tiles, tiles, seconds |
| `worldmap.pins_max` | 20 | custom pins |
| `worldmap.walk_tiles_per_s` | 5 | route time when there is no hero speed |
| `worldmap.threat_diffs` | [-5, -1, 2, 5, 10, 15] | grey up to [0]; green, white, yellow, orange, red below the next; skull from [5] |
| `fast_travel.from_anywhere` / `shrine_range_tiles` | false / 6 | |
| `fast_travel.free_under_tiles` / `gold_per_tile` / `gold_min` | 60 / 0.2 / 5 | crowns price |
| `fast_travel.tiles_per_soul` / `soul_min` | 100 / 1 | souls price |
| `fast_travel.minutes_per_tile` / `combat_s` | 0.1 / 10 | journey time; "in combat" window |

## goals.* and planner.* (Step 47)
`goals`: reeval_min 30, reeval_near_min 10, min_dwell_min 60, max_switches_per_day 6, fallback_min 60,
unreachable_min 1440, gold_floor 60, trade_capital 40, gear_price [by current gear tier], trade_margin 1.25,
sell_margin 1.1, need_floor {hunger, energy, social, comfort} (below it the routine wins).
`planner`: max_depth 6, max_nodes 64, budget_ms {active_near 0.5, far 0.3}, neg_cache_min 30, cache_cap 2048.

## Step 49: memory, gossip, reputation, Chronicle
`memory.*` (capacity 24, hop_confidence 0.8, min_effective, react_threshold, react_cooldown_days, witness.*), `gossip.*` (share_prob 0.35, distort.base / per_hop,
max_hops 4, bard_*, carrier_*, k, density_pop, diffuse_*, crier_posts, recipients), `rep.weights.*` (notable 2 / guard 1.5 / other 1),
`chronicle.*` (cap 2000, protect_significance 0.8, protect_days 60, evict_fraction, page 12, board 10), `relations.*` (max_edges 12, budget 30000, decay_days 10, family 80,
colleague 20, talk 2, help 10, fight -15, theft -30, friend_mourn 40). Read by `scr_memory`, `scr_gossip`, `scr_chron`, `scr_npc_social`. Meaning of each: `docs/systems/memory_chronicle.md`.

## `prosperity.*` (Step 51)
`weights {trade, food, safety, build, quests}` pts/day at +-1 · `max_up` 6, `max_down` 8 (organic) · `mod_cap {up 25, down 40}` · `ema_days` 7 ·
`hysteresis {min 30, frac 0.10}` · `min_days_between_tiers` 7 · `deaths_weight` (x Step 48 penalty) · `trade_mid` 50 · `food_target_days` 8 ·
`incident_days` / `incident_full` · `quest_days` / `quest_full` · `tax_rate` 0.08 · `levy {rate, floor_days}` · `empire_remit`, `remit_days`,
`remit_keep_days` · `donate {pts_per_100, daily_cap, soft, soft_mult}` · `decline {trend, days, damage_every, ruin_days, end_margin, close_staffing}` ·
`guard {income_cap, range [[min, max] x 5], unpaid_days, hire_per_day, might, gear_cost [x5], reserve_days, elite_min_level, elite {captain_from_tier, paladin [x5], battle_mage [x5]}}` ·
`growth {settlers_per_day, emigrate_per_day, emigrate_margin}` · `construction {days {S, M, L}, base_builders, builders_per_site, area_m, area_l, work_start, work_end (minutes), hired_crew, hired_wage, repair_frac, materials {S|M|L: [[good, units]]}, priority {plot type: rank}, priority_default}` · `slice_towns`.
`schedule.stub_tax_per_npc_day` is 0 from Step 51.
