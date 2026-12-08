# NPC goals and planner (Step 47)

Status: **Part A runs (owner 2026-12-08): selftest 453/453; `simrun 10`: critical needs 0.1 %, worst 6 goal switches per person-day, plans failed 2.5 %, 258 searches = 6 ms, 196 s (slice avg 129 ms). Knight watched on screen: sold, bought gear, hunted, resumed after a meal. Merchant `npc why` checked (shopkeeper keeps the shift). Part B not started.**

## Design (part A)
1. **Facts:** 32 bits (`actions.json` `facts`), derived by `npc_goal_facts(record)` when needed, never stored.
2. **Goals** (`goals.json`): score = class `goal_weights` x trait `goal_mult` x situation term; `maintain_life` = the Step 46 routine.
3. **Stack:** 1 active + 2 queued. Looked at when the person decides and 30 (with a body: 10) game minutes have passed.
   Switch: 60 min dwell and 15 % better, unless critical need / threat; at most 6 a day (never exceeded).
4. **Planner:** forward cheapest-first search, depth 6, 64 nodes, ties by action id. A goal's `actions` list is its method set.
   A plan that brings loot home gets `sell_loot` at its end.
5. **Cache:** key (class, goal, facts the goal reads, blocked action), version stamp, failures remembered 30 min.
   The plan is a pure function of the key, so cache and queue never change results.
6. **Slicing:** a plan asked for in one decision is used in the next; queue worked off at 0.5 ms (near) + 0.3 ms (far).
   Somebody with a body never searches in their own tick; a record without a queued result searches then.
7. **Action contract:** one Sim action `npc_act` (watched and unwatched), one resolver `ai_action_apply`.
   Progress is saved in minutes: meals, sleep and tier changes resume it.
8. **Failure modes:** thrash (dwell + cap), stale plan (preconditions re-checked, tier change clears), unreachable
   (routine for 60 min, action left out 1 day), overrun (limits + cache), parity drift (single resolver).

## When goals run
Free blocks (`socialise`, `sit_rest`) for everyone nameless; `work` blocks for `autonomous_jobs` and for people with no
work place (replaces their "rounds"). Never sleep or meals, never with a need under `goals.need_floor`, no outdoor
action in rain or snow. Station workers keep their shifts.

## API
- Goals (`scr_npc_goal`): `npc_goal_init / shutdown / reset`, `npc_goal_state(record)`, `npc_goal_eval(record, now, near, [force])`,
  `npc_goal_scores(record, now)`, `npc_goal_term(record, goal)`, `npc_goal_facts(record)`, `npc_goal_gear(record)`,
  `npc_goal_gear_price`, `npc_goal_gold_target`, `npc_goal_complete(record, now)`, `npc_goal_fail(record, reason, now)`,
  `npc_goal_forget(record)`, `npc_goal_invalidate(records)`, `npc_goal_blocked`, `npc_goal_owns(record, block)`,
  `npc_goal_needs_low`, `npc_goal_plannable`, `npc_goal_threat_set(town, 0..1)`, `npc_goal_pack / unpack`.
- Planner (`scr_npc_plan`): `npc_plan_search(state, want, actions, depth, nodes)`, `npc_plan_get / cached(class, goal_row,
  facts, blocked, now)`, `npc_plan_request(class, goal_row, facts, blocked, near)`, `npc_plan_update()`, `npc_plan_clear()`,
  `npc_plan_action(id)`, `npc_plan_mask(names)`, `npc_plan_queue_length()`.
- Behaviours (`scr_ai_action`): `ai_action_think(agent, record, block, chosen, now)`, `ai_action_plan(record, goal_row, now,
  near, immediate)`, `ai_action_advance(agent, record, action, minutes, now)`, `ai_action_apply(agent, record, action, now)`,
  `ai_action_place`, `ai_action_kick(record)`, `ai_escort_start(escort, escortee, town)`, `ai_escort_think`.

## Save, events, budget
- `npcs` v4: field 28 = goal state or 0, trailing defaults cut: goal, running cooldowns, today's switch count, plan,
  step, minutes done, gear tier, loot / goods / materials, block, escort. Expired timers, the queued goals (recomputed)
  and the last reason are not saved, nor are cache, threats and grudges. Reads the first v3 layout.
  The first layout added ~280 KB (autosave ~260 ms); the autosave was ~200 ms before this step, over its 50 ms budget.
  Owner run of v4: 848 KB, 233 ms (one sample); the rest of the gap is not explained by size.
- Events: `npc_goal_changed`, `npc_plan_failed`, `escort_arrived`, `escort_failed`; listens `town_tier_changed`.
- Budget: planner <= 0.5 + 0.3 ms/frame (F3 `npc ai:`, `npc stats`). Per frame unmeasured.

## Console and selftests
`npc why|plan <id>`, `npc goal <id> <goal>`, `npc gold|gear <id> <n>`, `npc find <class> [town]`, `npc replan all`,
`npc stats`, `npc threat <town> <0..1>`, `npc escort <id> <other> <town>`. `simrun` reports switches, plans, failures,
searches and planner ms. Selftests `npcai.planner, knight, merchant, blocked, stale, progress, thrash, save, escort`.

## Not in part A (differences and debt)
- `TODO(step-47)` part B: class `action_weights` / `risk`, zones (hunt, fight and trade happen at the town gate), combat
  through `sim_fight_resolve`, parties, loot items, parity arena, `party list`, `npc arena`, Possess.
- Loot and goods are crown values, not items. `TODO(step-50)`: prices. Buying gear raises a number only (looks and
  equipment still follow the town tier).
- `ai_*` has no separate state machine per action: a body walks there and plays the activity's clip.
- Many library actions have no goal that uses them yet (flee, report_crime, rebuild, wait_for_party, form_party, ...).
- Escort: both walk to the destination town separately; only the console starts one.
- Situation terms for rank, skill, threat and grudge are placeholders (Steps 48, 49, 53).
- The 200-people / 3-day test checks goals and plans, not frame time.
