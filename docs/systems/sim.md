# System: simulation LOD (Step 45)

Status: **Part A play-checked. Part B written, lint-clean, not compiled or played.**

## Design (part A)
1. **Agent** (`SimAgent`): `aid` (= Actor id), `source`, kind, def, map, pos, level, hp fraction, one chunk bucket,
   queue slot, due minute. With a body (an Actor) it is Active or Near; without one it is Far.
2. **Registry:** agents are found by id (`sim_agent`) and sit in `agents` / `passing` chunk maps inside the Step 15
   per-map registry. There is no second map registry. Actors that are not agents (story people, minions, Step 21
   monsters) keep working: they get tiers, and when Far they freeze.
3. **Tier pass** (10 Hz, `sim_tier_pass`): current-map actors + agents in the 7x7 chunks around the hero. Promote at R,
   demote at 1.15 R, 120-frame dwell. View + 64 px counts as Active. Cap 250, order: hero, minions, pinned, on screen,
   nearest; overflow runs as Near. Pins hold a tier; `actor.max_tier` is the best tier allowed.
4. **Bodies:** nearest first, 8 made and 16 removed per frame. A teleport (> Near radius), map change or load forces a
   pass that ignores the dwell and makes up to 64 at once.
5. **Far queue:** wheel of 128 one-minute slots, popped in (due, id) order under the Far budget; `next_due` is clamped
   to now + 1 .. now + 60. Nothing is dropped (backlog counter). Part A's heartbeat only reschedules.
6. **Failure modes:** flicker (hysteresis + dwell), two bodies (id check before create), double queue entry (`qslot`),
   removed agents in queues (`removed` flag), unbounded legs (64 chunks), art not loaded (draws nothing).

## Invariants
- One tier and one bucket per agent. An agent's actor is transient: module `actors` never saves it.
- Dematerialise keeps position, level and hp fraction. No free healing: a record heals at the rate its body had.
- Player minions are never abstract.
- At most one tier change per agent per 120 frames. A casualty is applied once.
- A person's trip keeps its destination across materialise / dematerialise (new ETA from where the body stood).

## Over budget (`sim_degrade_step`)
30 frames over `sim.budget_ms.total` climbs a level; 120 frames under 75 % comes down. 1: Far slice at 0.3 ms.
2: Near at 5 Hz. 3: the farthest Near bodies are removed and only the Active radius is filled. Active is never skipped.

## API
- `sim_init()`, `sim_shutdown()`, `sim_update(tick)` (obj_game Step, before `actor_update`), `sim_catchup_update(paused)`.
- Sources: `sim_source_register(name, {cap, valid(agent), allowed(agent), materialise(agent) -> Actor,
  dematerialise(agent, actor), gone(agent)?})`. Sources: `synth` (`sim spawn`), `npc` (cap `npc.max_present`), `spawn`.
- Agents: `sim_agent_add(source, aid, kind, def_id, map_id, px, py, [level], [hpf], [opts {hx, hy, meta, body}])`,
  `sim_agent(aid)`, `sim_agent_remove(aid, [destroy_body])`, `sim_remove_source`, `sim_agent_count`,
  `sim_source_count`, `sim_agents_of(source)`, `sim_agent_hpf(agent, now)`, `sim_agent_set_hpf`, `sim_pin / sim_unpin`.
- Actions: `sim_action_register(kind, {start(agent, params, now) -> minutes, resolve(agent, action, now),
  abort(agent, action, now), position_at(agent, action, now, out)})` (the step text's `begin` is `start`: `begin` is a
  GML keyword), `sim_action_set(agent, kind, params, now)`, `sim_action_abort(agent, now)`, `sim_roll(agent, i)`,
  `sim_seed()`. Built-ins: `idle_at`, `rest` {px, py, dur}, `travel`, `wander` {x0, y0, x1, y1}, `fight` {px, py, dur, foes}.
- Time: `sim_catch_up(minutes, reason)`, `sim_catch_up_now`, `sim_catch_up_active`, `sim_catch_up_cancel`,
  `sim_speed_set(1|10|100)`, `sim_hold_set`, `sim_world_frozen()`, `sim_run_start(days, seed, csv)`.
- Hooks: `sim_hook_register(name, "coarse"|"hour"|"day", order, fn(now_min, state) -> false to be called again)`,
  `sim_hook_unregister(name)`, `sim_metric_register(name, fn() -> number)`. None are registered yet.
- Fights: `sim_fight_resolve(ids_a, ids_b) -> {sides, winner, casualties [{id, killer_id, side}], hp_loss [{id, loss}]}`
  (never kills), `sim_fight_apply(result)`, `sim_power(agent)`, pure `sim_fight_odds`, `sim_fight_rounds`.
- Chronicle: `chron_add(type, region, town, key, args, significance)`, `chron_count`, `chron_get(i)`.

## Determinism rules
- Time is the integer game minute. Abstract positions are whole pixels; hp fractions are rounded to 1/1000.
- Rolls: `hash(hash(seed, agent id, action serial), i)`. Never a shared stream in a resolver.
- Far agents come up in (due, id) order; due is never later than the ETA. The next action starts at the old ETA, so a
  late queue changes nothing.
- Coarse hooks fire when the minute is a multiple of 10, hourly on the hour, daily at midnight, ordered (order, name).
- Catch-up slice: due actions up to the slice end, then the clock, then hooks. Slices end on multiples of 10.
- Travel routes depend on the two tiles only (the chunk graph, never the loaded map).

## Catch-up
Only way to skip time: shrine rest, crafting wait, fast travel, the prologue march, `time set / add / warp`, `season`.
It removes every unpinned body, locks input, blocks saving, shows a bar, and moves spawn respawn timers along. During
the prologue only the clock moves and everyone starts a fresh action when it ends.
Events: `sim_catchup_started {minutes, reason}`, `sim_catchup_finished {minutes, hash (md5 of module `sim`)}`.

## Dev brain (temporary, `sim.dev_brain`)
Nameless, generic townspeople wait 10-60 min, then walk to a doorstep, their own anchor or the centre; 5 % of trips go
to the nearest other town. Named, notable and essential people stay put. Creatures wander `sim.wander_px` around
home, then rest 30-120 min. While a creature has a body its own AI leads it. TODO(step-46 / 47 / 59).

## Save modules
- `sim` (v1, data format 2, order 140): `{format, last_min, agents [[aid, kind, def, map, x, y, level, hpf, hx, hy]]
  (test agents), hurt [[aid, hpf, since, hp max, regen]], actions [[aid, last kind, serial, kind, start, eta, params]]}`.
  State of agents not registered yet waits in `pend` and is written back.
- `spawn` (data format 2): every zone monster in `monsters [{aid, def, x, y, hx, hy, lv, hpf, ht, hm, rg, zone, pid,
  elite}]`. Format 1 saves are converted on load. Zone monster actors are transient, so `actors` never saves them.
- `chronicle` (v2 since Step 49, order 141): see `docs/systems/memory_chronicle.md`; cap `chronicle.cap` (replaces `sim.chronicle_cap`).
- `save_state_hash([parts])`: FNV-1a over the key-sorted data of every module (without `test_state`, real-time timers
  and the cosmetic RNG stream).

## Budgets (balance `sim.*`, unmeasured)
Total 3.5 ms = manager 0.3 + Active 1.5 + Near 0.8 + Far 0.9. F3 `sim:` lines (under the FPS lines); `sim budget` for avg / p95 / max.
KI-016 still applies: the VM does not carry 200 packed actors in 1.5 ms.

## Console and selftests
`sim`, `sim tiers`, `sim budget`, `sim agent <id>`, `sim spawn <monster|animal|npc> <n> [region]`, `sim clear`,
`sim overlay`, `sim inspect`, `sim fight <id> <id>`, `sim promote [n]`, `simspeed <1|10|100>`,
`simrun <days> [seed|-1] [csv]`, `simload <slot> <days>`, `simhash`.
Selftests `sim.hysteresis`, `active_cap`, `due_order`, `registry`, `legs`, `materialise`, `save_roundtrip`, `degrade`,
`paths`, `actions`, `determinism`, `fight`, `healing`, `chronicle`, `state_hash`.

## Differences from the step text (part B)
- Route length is the length of the waypoint line, not the chunk graph's cost units.
- `actors` was not changed to skip monsters: spawned monsters are transient instead, so story monsters stay saved.
- Abstract kills never reach the loot code (loot is rolled in `combat__die`, not by a listener).
- `simload` exists so the same-hash tests start from exactly the saved state; `simrun` leaves the world frozen.
- `sim_catchup_finished.hash` covers module `sim` only (the full hash is slow).
- Bodies of creatures do not follow their abstract action; they take a new one when the body is removed.
- Monster pressure and prosperity in the inspector are text placeholders (Steps 59, 51).

## Differences from the step text (part A)
- Added `sim.view_margin`, `sim.tier_every`, `sim.dematerialise_per_frame`.
- Pins live on the actor (an agent without a body has no tier to hold).
- The first pass after a load runs on the first PLAYING frame, not inside LOADING: people may appear over a few frames.
- Art prefetch needs no extra call: a body exists from Near on, and `actor_create` requests the art group.
- `sim spawn npc` test people are not townspeople (no records).

### Reserved hook order bands (for `sim_hook_register`)
100 NPC life (46-48), 200 memory / gossip (49), 300 economy (50), 400 prosperity (51), 500 law (52, 55), 550 monster
ecology (59), 600 threats (53), 700 fire (54), 800 guild and quests (56-57, 61), 850 life skills (66-69), 900 Empire
(75), 950 home base and endgame (71, 76).
