# System: actors (Step 15)

## Design (written before the code)
1. **Struct + components:** `Actor` constructor (static `tick_detailed(steps)`, `tick_abstract(dt_big)`), flat hot fields (`aid`, kind, def, map, pos/vel/knockback, facing, radii, state, tier, flags) + lazily created components kept across pooling: `stats` (temporary hp/mana/stamina, Step 18), `ai` (brain + wander state), `anim` (layered look + rig player, or sheet `AnimPlayer`), `faction` (+ override), `inventory` (null until Step 30).
2. **Registries:** id → actor in a `ds_map` with real keys (ids are int64 and never reused: a struct would need `string(id)` per lookup = an allocation; an array indexed by id would grow forever). Kind lists, per-map lists, per-map chunk buckets (512 px) and per-map hash cells (64 px) are arrays with **swap-remove**; each actor stores its index in each (`ix_kind`, `ix_map`, `ix_chunk`, `ix_cell`). Empty buckets go back to an array pool.
3. **Spatial hash** per map: `ds_map` cell key → bucket; only Active + Near actors; an actor changes bucket only when it crosses a cell. Queries widen the cell range by the largest registered radius and fill a caller array, sorted by (distance, id).
4. **Lifecycle:** `actor_create` (pool pop → re-init every field/component from the def → registries → tier → art group request → `actor_spawned`) → active → `actor_kill` (alive = false, `actor_died`, death clip) → `actor_destroy` (deferred) → flush at the end of `actor_update` (leave registries + hash, release art group, drop references) → pooled.
5. **Update order** (`actor_update`, obj_game Step after the world, before the camera): current map + reference point (player, else camera centre) → Active ticks (every frame, never skipped) → Far cursor (each actor once per second: abstract tick or wake-up) → Near ticks (~10 Hz phased by id) from a cursor under the 2 ms budget, clock checked every 8 actors → deferred destroys. Inside a tick: think hook → state machine → movement → animation.
6. **Deferred destroy rule:** nothing leaves a registry list during a frame; `actor_get` returns `undefined` for a pending actor at once; queries skip pending actors.
7. **Failure modes:** stale ids (ids never reused, `actor_get` checks pending), destroy during iteration (deferred), hash drift (bucket remove verifies the stored index, repairs + logs once; selftest `actor.registry_counts` recounts against positions), tier flapping (10 % hysteresis on both radii), facing flicker (other axis must win by 1.25×), non-finite positions (assert + refused), spawn inside solids (nudge ≤ 4 tiles or refuse), art not loaded (draws nothing, never magenta), unknown def on load (skip, log, count).

## Files
| Path | Role |
|---|---|
| `scripts/scr_actor` (Actors) | `Actor`, init/shutdown, defs + factions compile, lifecycle, registries, stats + relation hooks, accessors |
| `scripts/scr_actor_hash` (Actors) | hash membership, tiers (temporary rule), radius / rect / nearest queries |
| `scripts/scr_actor_update` (Actors) | frame loop, brains, state machine, movement, animation, draw passes, save module `actors` |
| `scripts/scr_actor_selftests` (Actors) | 9 selftests |
| `scripts/scr_actor_dev` (Debug) | `spawn`, `actors`, `kill`, `inspect`, `actor churn`, F3 section, `actor_died` log line |
| `datafiles/data/actor_defs.json`, `factions.json` | defs (`docs/schemas/actor_defs.md`), relation matrix (`docs/schemas/factions.md`) |

## Rules for other systems
- Store **`aid`** (never the struct). The id field is `aid`, not `id` (`id` is a GameMaker built-in instance variable; Feather refuses `.id =`, Step 12). Event payloads use `aid` too.
- hp / mana / stamina only through `actor_get_hp|mana|stamina`, `actor_set_*` (replaceable hook, `actor_set_stats_hook`; Step 18: the stats record of `scr_stats`, docs/systems/stats.md; the default without a stats system = def `base_stats`).
- Query results are live references for immediate use (this frame); keep their `aid`.
- Animation frame events go to the actor's optional `on_frame_event(actor, name, frame)`, not the bus. Owners re-emit what others need.

## API (public)
- Lifecycle: `actor_init(cfg)`, `actor_shutdown()`, `actor_update(tick, show)`, `actor_create(def_id, map_id, px, py, [opts {aid, facing, look, no_nudge, transient}])` → actor / undefined, `actor_destroy(a|aid)`, `actor_kill(a|aid)`, `actor_flush_destroyed()`.
- Lookups: `actor_get(aid)`, `actor_exists(aid)`, `actor_count()`, `actor_list_kind(kind)`, `actor_list_map(map_id)`, `actor_list_chunk(map_id, cx, cy)`, `actor_player()`, `actor_current_map_id()`, `actor_tier_counts()`, `actor_def(id)`, `actor_def_ids()`.
- Movement / state: `actor_set_pos(a, px, py)`, `actor_set_map(a, map_id, px, py)`, `actor_add_impulse(a, ix, iy)` (px/s, decays at `actors.knockback_decay`/s), `actor_set_state(a, state)`.
- Queries: `actor_query_radius(map, x, y, r, out, [kind_mask], [exclude_aid], [alive_only], [rel_from_aid], [rel_mask])` → count; `actor_query_rect(map, x0, y0, x1, y1, out, …)` → count; `actor_query_nearest(map, x, y, max, …)` → actor / undefined. Masks: `1 << ActorKind.*` (`ACTOR_KIND_ALL`), `1 << ActorRel.*` (`ACTOR_REL_ALL`).
- Factions: `actor_faction_of(a)`, `actor_faction_relation(fa, fb)`, `actor_relation(a, b)` (hook), `actor_set_relation_hook(fn)`, `actor_set_faction_override(a, fac)` (`TODO(step-52)` standings).
- Stats: `actor_get_hp|mana|stamina|hp_max(a)`, `actor_set_hp|mana|stamina(a, v)`, `actor_set_stats_hook(get, set, [init], [tick])`, `actor_get_stat(a, name)` (Step 18).
- Brains: `actor_brain_register(name, fn(actor, steps))`; temporary `dummy_wander` (`TODO(step-21)`).
- Names: `actor_kind_name|from_name`, `actor_state_name|from_name`, `actor_facing_name`, `actor_tier_name`.
- Enums: `ActorKind` (PLAYER, NPC, MONSTER, ANIMAL, MINION, COUNT), `ActorTier` (ACTIVE, NEAR, FAR), `ActorState` (IDLE, WALK, HURT, CAST, DEAD, COUNT), `ActorFacing` (DOWN, UP, RIGHT, LEFT — the rig's direction order), `ActorRel` (HOSTILE, NEUTRAL, FRIENDLY). Append only.

## Tiers (temporary rule, design §16; `TODO(step-45)`)
Distance to the player (camera centre before Step 16): Active ≤ 400 px, Near ≤ 1,280 px, else Far; leaving a tier needs +10 % (440 / 1,408 px). The player is always Active. Actors on another map than the current one stay registered (their hash too) but are not ticked (`TODO(step-45)`). Far actors freeze; `tick_abstract` only counts (`TODO(step-45)`). Leaving Far restarts the tick clock, so an actor resumes where it froze (no catch-up jump); a Near tick passes at most 12 Steps.

## Movement
Desired velocity (brain) + knockback impulses + soft separation go through `nav_move` (Step 13: circle vs tiles, axis-separated sliding, sub-steps ≤ radius/2) with the def's `radius` (4–24 px). Separation: Active, pushable actors only; every 3rd frame per actor (phased by id) one inlined scan of the hash cells around the body (same result as `actor_query_radius` with r = own radius, without its per-candidate filter / sort calls; not counted in F3 `queries/f`) sums the overlaps into a push velocity ≤ `actors.push_speed` (30 px/s), applied every frame until the next query. Near actors use tile collision only. Facing: the other axis must exceed the current one by `actors.facing_bias` (1.25); below 1 px/s the facing is kept. `in_solid` (F3) counts actors that started a move inside a solid (nav_move `pushed`).

## Animation and drawing
- State → clip via the def's `anim_map`, resolved once per def: `anim_map[state]` → `anim_map.idle` → `idle`; `death` has no fallback (no death clip = destroyed at once when killed). Missing clips log one DEBUG line per def (no spam).
- Two paths: **layered** (Step 14 look + rig player; direction from facing, left = the manifest's mirrored frames) and **sheet** (`AnimPlayer`; `{dir}` in an animation key → down/up/right, left mirrors right; real creature art in Step 20).
- Layered actors draw from a per-actor part cache (`anim_draw_parts`, Step 14 module): resolved page sprite / rect / offset / mirror / colour per layer, rebuilt only when clip, direction, frame, the look's `rev` or `asset_draw_gen()` changes; missing / pending frames fall back to `anim_draw`.
- SHADOWS pass collects the visible actors (current map, Active/Near, inside the view + `actors.view_margin` 32 px, art group ready) and draws a 16×6 blob sprite scaled to the def's `shadow` width; ENTITIES submits them to the y-sort queue by feet y (`rq_submit`), drawn at `floor(pos)`. Draw never changes state or draw settings.
- Art groups: `actor_create` requests the def's `art_group`, the destroy flush releases it; `core` = always resident (no request). Until the group is ready the actor draws nothing (Step 05 pending rule), never a magenta box.

## Budgets (tunable, balance `actors.*`; measure with `spawn dummy_humanoid 200` + F3)
| Item | Budget | Measured |
|---|---|---|
| update, 200 Active actors | ≤ 1.5 ms (hard slice 2.0 ms incl. Near) | not measured yet (F3 `actors:` line) |
| draw submission (shadows + rq submits), 200 | ≤ 1.0 ms | not measured yet |
| spatial query (radius 24) | ≤ 20 µs average | logged by `actor.hash_vs_brute` |
| allocation per frame | 0 (pooled structs, reused arrays, cached strings) | — |

**First measurement (2026-12-05, VM, 200 dummies in one dense crowd):** update 14.9 ms avg / 32.4 max, draw world 17.3 ms, submit 1.3 ms, 29 FPS. The time went to per-actor script calls (GML VM): collision sweeps every frame on open ground, a generic query per separation, 5–7 layer lookups per drawn actor. Fixes: `nav_move` fast path, inlined separation scan and position keys, think hook inlined, layer part cache. `actor prof on` adds an F3 line with ms/frame per phase (think + state, separation, collision move, anim, layer draw) and cache rebuilds per frame. **Second measurement (after the pass, `actor prof on`):** selftests 160/160; update 11.4 ms (think + state 1.1, separation 3.3, collision move 4.0, anim 1.7), draw world 6.7 ms (layer draw 4.5, 26.6 cache rebuilds/frame), submit 1.3 ms, 49 FPS. Remaining cost is the VM's per-call floor (~50 µs per actor in a dense crowd); the 1.5 ms budget is not reachable in the VM with 200 packed actors — accepted by the owner on 2026-12-05 (KI-016); a YYC measurement remains an option.
The rq drawing itself (5–7 layers per humanoid ≈ 1,000–1,400 `asset_draw` for 200) is counted in `draw world`, not in the submission budget.

## Save module `actors` (v1, order 130, after `maps`)
Per actor (v2, Step 18; v1 also had `hp`, `mana` → migrated to the `stats` module): `aid`, `kind`, `def`, `map`, `x`, `y`, `facing`, `state`, `flags`, `look` {layers, tints} (layered only), `fo` (faction override). Transient, dead and destroy-pending actors are skipped. Load: `load_fn` keeps the records, the fix-up destroys every actor, recreates them from their defs with their ids (the id generator never moves backwards; it is also restored by `core_ids`), which rebuilds registries and hash; unknown def → skipped, logged, counted. New game (`load_fn(undefined)`) destroys every actor. Step 18 moves hp/mana into the stats record: bump to v2 and migrate.

## Events
`actor_spawned` {aid, kind, def_id, map_id}; `actor_died` {aid, kind, def_id, map_id, pos_x, pos_y} (both through `evt_scratch`, copy what you keep). The dev tools log every `actor_died`.

## Dev tools
`spawn <def> [n]`, `actors`, `kill <id|all|kind>`, `inspect [id]` (nearest to the mouse; circle highlight 5 s), `actor churn [on|off]`, `actor prof [on|off]` (per-phase timings); F3: two `actors:` lines (tiers, update / draw ms, drawn, queries per frame + average µs, structs created / pooled, starvation, in_solid, abstract ticks) and the `tiers A/N/F` line.

## Selftests (`actor.*`, 9)
`hash_vs_brute` (1,000 random bodies of radius 4/12/24, a third on cell borders / map edges; 200 radius + rect + nearest queries vs brute force, order included), `slide` (diagonal into a wall, inside corner, 1-tile gap passes r 6 / blocks r 9), `no_id_reuse` (10,000 create/destroy), `deferred_destroy`, `registry_counts` (2,000 random moves / tier flips / map changes, then a full recount), `save_roundtrip`, `facing_hysteresis`, `anim_fallback`, `relations`.

## Step 16 additions
- `ActorState.DODGE` (appended; anim map `dodge` → `dodge_roll`); the generic state machine leaves DODGE to its driver; a saved DODGE restores as IDLE.
- Flags `ACTOR_F_ROOTED` (1, no walking) and `ACTOR_F_STUNNED` (2, no control) — read by the player controller; Step 20 statuses set them.
- `invuln_t` (s, counts down in `tick_detailed`): `actor_set_invuln(a, s)` (keeps the larger), `actor_is_invuln(a)`; Step 19 damage must check it.
- `face_ctl` (bool): an external controller owns `facing` (the hero); `actor__face` from velocity is skipped.
- `actor_get_stamina_max(a)`, `actor_get_move_mult(a)` (stats hook key `move_mult` = the move_speed stat, Step 18; 0 allowed, default 1).
- The hero: `docs/systems/player.md`; interactables: `docs/systems/interaction.md`.

## Step 19 additions (combat)
- `ActorState.ATTACK` (appended before COUNT; driven by combat like DODGE; a saved ATTACK restores as IDLE). The dead hero (kind PLAYER) is never destroyed by the state machine: it stays on its last death frame (`revive`, Step 29).
- Fields: `hitstop` (frames; `tick_detailed` returns early while > 0), `clip_ovr` (rig clip forced by combat swings, −1 = state clip), `anim_rate` (animation speed multiplier = attack speed), `cb` (combat component, kept across pooling).
- `actor_set_combat_hook(init, tick)`: init after every (re)initialisation, tick in `tick_detailed` after the stats tick, before the brain. `ACTOR_F_FEARED` (4). Combat owns the ROOTED / STUNNED / FEARED bits (rewritten every combat tick).
- Brains may be registered before `actor_init` (`actor__brains()` shared table): `combat_register_brains()` runs first in obj_game Create so the dummy defs compile.
- Damage only through `combat_deal` (docs/systems/combat.md).
