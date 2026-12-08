# System: simulation LOD (Step 45)

Status: **Part A done** (tiers, registry, scheduler, save skeleton), not yet run in the game. **Part B open**: abstract
actions, travel, catch-up, fights, dev brain, Step 21 monster migration, inspector, `simrun`, `simhash`, chronicle.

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
- Dematerialise keeps position, level and hp fraction. No free healing.
- Player minions are never abstract.

## Over budget (`sim_degrade_step`)
30 frames over `sim.budget_ms.total` climbs a level; 120 frames under 75 % comes down. 1: Far slice at 0.3 ms.
2: Near at 5 Hz. 3: the farthest Near bodies are removed and only the Active radius is filled. Active is never skipped.

## API
- `sim_init()`, `sim_shutdown()`, `sim_update(tick)` (obj_game Step, before `actor_update`).
- `sim_source_register(name, {cap, valid(agent), allowed(agent), materialise(agent) -> Actor, dematerialise(agent, actor)})`.
  Sources now: `synth` (`sim spawn`), `npc` (`scr_npc_presence`, cap `npc.max_present` 100).
- `sim_agent_add(source, aid, kind, def_id, map_id, px, py, [level], [hpf])`, `sim_agent(aid)`,
  `sim_agent_remove(aid, [destroy_body])`, `sim_remove_source(source)`, `sim_agent_count()`, `sim_body_count(source)`,
  `sim_body_ids(source)`, `sim_saved_wounds(aid)`, `sim_roster_changed()`.
- `sim_pin(actor, SIM_PIN_*)`, `sim_unpin(actor, SIM_PIN_*)`. Fighting counts as the combat pin by itself.
- `sim_leg_set(agent, x1, y1)`, `sim_leg_clear(agent)` (part B travel uses them).
- Pure rules: `sim_tier_by_distance`, `sim_want_tier`, `sim_priority_row`, `sim_cap_sort`, `sim_next_due`,
  `sim_wheel_create/add/pop/backlog`, `sim_leg_chunks`, `sim_degrade_step`, `sim_percentile`.

## Events
`sim_agent_materialised {id}`, `sim_agent_dematerialised {id}` (reused payload). Consumes `actor_died`.

## Save module `sim` (v1, order 140, after clock, npcs, spawn)
`{format, last_min, agents: [[aid, kind, def, map, x, y, level, hpf]] (synth only), hurt: [[aid, hpf]], actions: []}`.
Everything loads Far; buckets and the queue are rebuilt. Part B fills `actions`.

## Budgets (balance `sim.*`, unmeasured)
Total 3.5 ms = manager 0.3 + Active 1.5 + Near 0.8 + Far 0.9. F3 `sim:` lines (under the FPS lines); `sim budget` for avg / p95 / max.
KI-016 still applies: the VM does not carry 200 packed actors in 1.5 ms.

## Console and selftests
`sim`, `sim tiers`, `sim budget`, `sim agent <id>`, `sim spawn <monster|animal|npc> <n> [region]`, `sim clear`,
`sim overlay`. Selftests `sim.hysteresis`, `active_cap`, `due_order`, `registry` (5,000 agents), `legs`,
`materialise`, `save_roundtrip`, `degrade`.

## Differences from the step text (part A)
- Added `sim.view_margin`, `sim.tier_every`, `sim.dematerialise_per_frame`. Part B keys are not in `balance.json` yet.
- Pins live on the actor (an agent without a body has no tier to hold).
- The first pass after a load runs on the first PLAYING frame, not inside LOADING: people may appear over a few frames.
- Materialise position uses the existing 4-tile nudge; the 8-tile spiral and home anchor come with part B.
- Art prefetch needs no extra call: a body exists from Near on, and `actor_create` requests the art group.
- `sim spawn npc` test people are not townspeople (no records).

## Part B hooks
`sim__far_step` (resolve actions), `sim__save` `actions`, `Actor.tick_abstract`, `spawn_cull` /
`spawn__materialise` (become a `sim` source), the `TODO(step-45)` warp sites (shrine rest, crafting wait, fast travel,
prologue march, `time warp/add/set`).

### Reserved hook order bands (for part B's `sim_` hooks)
100 NPC life (46-48), 200 memory / gossip (49), 300 economy (50), 400 prosperity (51), 500 law (52, 55), 550 monster
ecology (59), 600 threats (53), 700 fire (54), 800 guild and quests (56-57, 61), 850 life skills (66-69), 900 Empire
(75), 950 home base and endgame (71, 76).
