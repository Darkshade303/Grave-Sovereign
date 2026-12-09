# NPC goals and planner (Step 47)

Status: **Part A runs (owner 2026-12-08): selftest 453/453; `simrun 10`: critical needs 0.1 %, worst 6 goal switches per person-day, plans failed 2.5 %, 258 searches = 6 ms, 196 s (slice avg 129 ms). Knight watched on screen: sold, bought gear, hunted, resumed after a meal. Merchant `npc why` checked (shopkeeper keeps the shift). Part B1 written 2026-12-08 (check_all ALL OK), not compiled or played. Part B2 written (check_all ALL OK), not compiled or played; parity not measured.**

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

## Part B1: classes, zones, trips, parties
- **Class data** (`npc_classes.json`, from `tools/npc/build_npc_data.py`): `role` (tank / healer / damage), `risk`
  (share of `risk.max_ratio`), `action_weights` (planner cost / weight), `typical_day` (text only).
- **Zones:** spawn zones with species within `risk.zone_max_tiles` of the town. Danger = weighted mean of
  sqrt(hp x damage) at the zone's middle level. Pick: the richest zone at danger / power <= `risk.target_ratio`, else
  the weakest if <= the person's limit. **Only 13 of 35 towns have such a zone** (higher regions have no species
  yet); the others hunt small game at the gate with the part A reward.
- **Power:** `npc_power` = Might + Vigor + Agility + 2 x level + 5 x gear tier (also `sim_power` for people).
- **Trip:** one `sim_fight_group` call (Step 45 resolver). Foes = floor(1 + 3 x power / danger), together
  `risk.encounter_mult` x danger; real bodiless zone monsters are used first and removed by the Sim. Kills roll the
  Step 32 tables (seeded; no pity, no once-per-world items). A healer cuts wounds by `risk.healer_mult`.
- **Health:** below the retreat line a potion is used, else `npc_retreated`. Healing: `visit_healer` or a night's
  sleep. Downed people are not killed. `TODO(step-48)`.
- **Parties:** `GATHER` (leader's gate, `party.wait_min`) -> `OUT` -> disbanded after the fight. Also ends: leader's plan
  changes, night, leader dies, `party.max_days`, fewer than two. Recruits are free adventurers of the town, never
  above the leader's level, at most `party.level_gap` below; a tank and a healer first.
- **Loot:** crowns in equal parts (rest to the leader); gear value to the lowest gear tier, else the highest level.
- **Traits:** flee_hp_delta moves the retreat line (0.35 base) and lowers the risk limit; the limit never exceeds
  `risk.max_ratio`. `greedy` goes alone when safe. `loyal` stays through bedtime and critical needs. Goal
  multipliers as in part A. `honest` / `report_crime`: `TODO(step-52)`.
- **API:** `ai_trip_zones(town)`, `ai_trip_pick`, `ai_trip_known`, `ai_trip_ratio`, `ai_trip_retreat_hp`,
  `ai_trip_resolve`, `ai_trip_away`, `npc_power`; `npc_party_get / ids / role / pick / form / create / disband / leave /
  present / gather / follow / split / share`; `sim_fight_group(a, b, seed, announce)`; `spawn_zones()`.
- **Save:** `npcs` v5 (field 22 of the goal data: party, zone, out, potion); new module `parties` v1.
- **Console / selftests:** `party list`, `npc zones [town]`; `npcai.risk, party_pick, loot_split, party_life, class_data`.

## Part B2: fights on screen, Possess, parity arena
- **Brain** (`scr_ai_npc`): the idle brain switches to `ai_npc_brain` when a person is hit by or sees an enemy, and back
  when the fight is over. It uses the Step 21 component, line of sight and travel.
- **Kits** (`npc_classes.json` `combat` {style, attack, hp, damage}; `abilities`): tank (taunts monsters off other
  people), kite (80-112 px), caster (mana), healer (heals an ally under 60 %, smites undead only), flank (runs under
  40 %), civil (flees to a fighter, hits back only when cornered).
- **Abilities** (`npc_abilities.json`) are cast with `spell_cast`: no book, no tree; the brain keeps their cooldowns.
- **Numbers:** adventurers get health, attack and spell damage from `npc_power` (balance `npcfight.*`).
- **Downed:** a monster's blow never takes an adventurer's last HP; monsters leave the downed. Tradespeople can die,
  as before. `TODO(step-48)`.
- **Retreat:** under the retreat line a potion, else `npc_retreated`, and the hunt step of the plan ends.
- **Loot:** a townsperson's kill goes to their party (one roll, Step 32 table). If the hero or a minion helped, it drops
  as usual. A trip's unseen fight is reduced by what was killed on screen, and skipped for a watched party that fought.
- **Possess:** status `charmed` (`charm`, `break_hit` 0.15) puts the target on the caster's side through the faction
  override; immune: undead, bosses, essential and story people. Charmed monsters hunt monsters. Tree system `possess`
  is registered. Not a new crime; Taint as for any spell.
- **Arena:** `npc arena <class|all> [n] [level] [species]` fights each encounter both ways (`scr_ai_arena`). Win and
  downed rates must agree within 15 points, loot within 15 % (`parity.tolerance`). Knobs if it reports OFF:
  `npcfight.hp_per_power` / `damage_per_power`, class `combat.hp` / `damage`, `risk.encounter_mult`.
- **Selftests:** `npcfight.abilities, spared, possess, loot, parity_smoke`.
- **Budget:** a resting body looks for enemies every 20 frames (one radius query); per-frame cost unmeasured.

## Part B2 tuning (2026-12-09)
- Trips: a party that wins the resolver also kills the foes its 3 attrition rounds left standing (`ai_trip__clear_pack`),
  because on screen a winner clears the pack; without it loot and XP were about 1.5 x lower off screen. A party that
  loses has killed `risk.retreat_kill_share` (0.6) of the pack first, like one that turns back on screen.

- Result (owner 2026-12-09, `npc arena all 200`, level 10, wolves): **5 of 5 classes within 15 %** after five rounds. Class
  `combat` hp / damage in `tools/npc/build_npc_data.py` (knight 1.82/1.15, ranger 0.94/1.0, mage 0.59/0.7, cleric 1.02/0.7,
  rogue 1.45/1.7). Only wolves at the default level were measured.

## Differences and debt
- Loot and goods are crown values, not items. `TODO(step-50)`: prices. Buying gear raises a number only (looks and
  equipment still follow the town tier).
- `ai_*` has no separate state machine per action: a body walks there and plays the activity's clip.
- Many library actions have no goal that uses them yet (flee, report_crime, rebuild, ...).
- `wait_for_party` / `form_party` stay unused: gathering is done by `npc_party_gather`, not as plan steps.
- Planner costs use class weights only; trait `action_mult` is not applied (it would break the plan cache).
- Escort: both walk to the destination town separately; only the console starts one.
- Situation terms for rank, skill, threat and grudge are placeholders (Steps 48, 49, 53).
- The 200-people / 3-day test checks goals and plans, not frame time.
- Part B2: arena covers the five adventurer classes (tradespeople do not hunt), one person, one species at a time.
  On-screen kill counts of a trip are not saved. `charmed` reuses the fear icon. Mage bolt does shock damage (there is
  no arcane type). No separate NPC cast or bow animation.
