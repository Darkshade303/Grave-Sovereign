# Adventurers' Guild (Step 56)

> Step 57 (dynamic quests) puts a generator in front of the authored quest source: generated postings (escrow, repeat
> rates, failure effects) share these boards and the desk. See `docs/systems/dynamic_quests.md`; save module `guild` is v2.

Status: **Part A written 2026-12-12 (KI-063); Part B written 2026-12-13 (KI-064). `check_all --fast` ALL OK, lint 0 errors;
neither part compiled or played yet.**
Part A is the guild's model: ranks, points, trials, registration and the card, standing, penalties, the alias and its
exposure, halls as a list, the quest source and the boards, the desk, the NPC registry, save, console and selftests.
Part B puts it in the world: hall buildings in the plot chain (outpost T2 -> branch T3+, HQ front at T4 in the HQ town),
the HQ Great Hall interior, hall furniture as interactables, staff with dialogue, schedules and barks, the screens, the
benefits (vault, broker, training, supply table with the discount) and the icons.

## Scripts
| Script (IDE folder) | What |
|---|---|
| `scr_guild` (Quests) | data, ranks and points, registration, card, vault size, penalties, quest-event listeners, daily hook, save module `guild` |
| `scr_guild_board` (Quests) | halls, the quest source contract, postings, board rows, filters / sort, accept / abandon / turn-in, trials |
| `scr_guild_expose` (Quests) | suspicion, Taint scan, witnesses, necro gear, rumours, the private talk, exposure / expulsion, killings |
| `scr_guild_registry` (Quests) | NPC adventurers: registration, rank from level, deaths, the roster list |
| `scr_guild_halls` (Quests) | part B: hall furniture -> interactables, staff Talk / sets / barks, the Great Hall (map `guild_hq`) and its staff bodies, training, broker, supply-table reputation term, dialogue conditions, `guild_open_screen` |
| `scr_guild_ui` (UI) | part B: quest board, desk, registration form, turn-in, card, roster, broker, training confirmation |
| `scr_guild_dev` (Debug) | console and the 14 `guild.*` selftests |
Data: `guild.json`, `quests/guild.json` (30 board quests + 6 trials), `text/en_guild.json`, item `guild_card` (tag `bound`),
`necro` tag on bone staves and Soul Vessels (also in `tools/items/gen_gear.py`), memory type `guild_betrayal` - all by
`tools/guild/build_guild_data.py`. Schema: `docs/schemas/guild.md`.
Part B data (same builder unless noted): `dialogue/guild_clerk|guild_master|guild_instructor.json`, 4 bark rows, schedule
template `guild_staff` (07:30-20:00 at work) for the three staff jobs, shop `shop_guild` (type `guild`), the Great Hall map
`world/maps/guild_hq.json` + its `maps.json` row, `guild.json` `staff_sets` / `hq_map` / `shop` and an explicit `hq_town`;
`tools/worldgen/town_catalogue.py` (hall buildings `tw_<culture>_guild_outpost|guild_hall|guild_hq`, plot types `guild_hall`
and `guild_hq`), `tools/worldgen/town_planner.py` (hall unlock at tier 2, `guild_hq` for the HQ town, none for outlaw towns),
`tools/npc/build_npc_data.py` (job `guild_instructor`, clerks from tier 2, named guild staff), `tools/art/sets/structures.py` +
`gen_structures.py` (hall kit), `tools/art/sets/guild.py` + `gen_guild.py` (icons).

## Design
- **One standing.** The guild's standing is Step 52's `adventurers_guild` faction standing (`rep_standing`). Bands are Step 52's;
  Hated (<= -60) while registered expels (listener on `rep_changed`).
- **Points.** `guild_points_for` (pure): base by quest rank x risk, x1.1 if >= half the deadline was left, 2 ranks below x0.5,
  3+ below x0.25, hero level > quest level + 10 halves it; the reductions together never below x0.25. Points never fall below
  the current rank's threshold (`guild_points_clamp`), so penalties cannot demote.
- **Trials.** Threshold points + minimum level opens the next rank's trial only (no skipping): `guild_trial_check`, a toast once
  per rank (`guild_trial_offer_check`), `guild_trial_start(hall)` aims the authored trial at the nearest matching spawn zone.
  Pass at a desk: rank-up, standing +5, toast, Chronicle line, vault resized. Fail (timeout or abandon): retry after 3 days, standing -2.
  From the D trial on, `observed`: exposure deltas (a)-(c) count double while it runs.
- **Quest source contract.** `guild_board_postings(hall, day)`: lazy refresh for the elapsed days (cap 14): open postings past their
  expiry expire, then the open slots (6 / 10 / 16) are filled from the generator of that (hall, day) -
  `rng_hash(world seed, rng_string_hash(hall), day)` - so boards never depend on visit order. The stub source
  (`guild_source_candidates`) offers the authored guild quests of the hall type's ranks whose target exists: a spawn zone within
  400 tiles holding the quest's monster family in its level band (Step 21 zone candidates), or another built hall within 450 tiles
  for deliveries. A quest hidden this way is logged once. Expect sparse boards outside Greymoor until Steps 62-64. Step 57 replaces
  the source, not the board.
- **Accepting.** `guild_accept_check`: open posting, quest rank <= own + 1 (warning at +1), registered, not on probation for quests of
  own rank or above, not abandoned in the last day, fewer than `3 + floor(rank / 2)` active, hall built, 08:00-20:00. Accepting
  instantiates the template (Step 39 `quest_instantiate`, deadline = `deadline_days x 24` hours), starts it and tracks it
  (`quest_track(id, true, true)`: when the tracker is full the oldest tracked side quest makes room; the main quest stays).
- **Desk.** Guild quests' `turn_in` is `guild_desk`: after the last stage the quest is ready; `guild_turn_in(pid, hall)` checks the hall
  (`origin` / `any`), takes `take` items, completes the quest (its XP), pays crowns, points and standing (+1..+3 by rank).
- **Penalties.** Fail / expire: -50 % of the base points, standing -2 (-4 if quest rank >= own). Abandon: -25 %, standing -1, locked a day.
  Three of them in 7 days: probation 3 days. Killing a registered member (witnessed, or in a hall): standing -40; killing staff or
  anyone inside a hall: expulsion.
- **Suspicion** (guild-wide 0..100, saved; -2 a day). (a) Taint scan at registration, at a trial hand-in and when a Cleric of the staff
  is in sight: Step 52's per-observer rate for the strongest staff observer over 20 s reaching 40 adds +30, once per visit (a visit
  ends when the hero leaves the hall). (b) Witnessed by staff or registered adventurers (Step 52's `crime_scan`): raise +25,
  necromantic spell +10, summoning +30. (c) In a hall: summoning or raising = 100; necro gear in a staff member's sight 5 s: +5 (max
  15 a day). (d) observed trial x2. (e) daily: a staff member's `necromancy_seen` memory of the hero with confidence >= 0.6: +40 once
  per memory. An active disguise scales (a)-(c) by `1 - 0.8 x strength / 100`. Reaching 40 queues the private talk (opens in a hall
  during opening hours, or `guild talk`): deny = 30 % + Willpower % (+30 % Cunning Liar), clamped 5..95 %, a hash roll: -20 or +20;
  confess = exposed.
- **Exposed / expelled** (`guild_expel(reason, heresy)`): card revoked, standing <= -60, vault items to the backpack (overflow at the
  hero's feet), running guild quests failed without further penalty, registered adventurers get a -30 `guild_betrayal` memory, 30-day
  lock; then 500 crowns while standing >= -40 (it recovers +1 a day up to -40). Exposure also reports `heresy` through Step 52 at the
  hall door with the staff as witnesses and adds a Chronicle line. Reinstatement keeps rank and points.
- **Halls** (`guild_halls`): one per non-outlaw town whose max tier >= 2; type from the tier (outpost 2, branch 3+, HQ for `hq_town`,
  default Goldmere = the non-capital city nearest the centre). Built at tier >= 2 unless its guild plot is burnt / ruined / still being
  built (tier >= the plot's min tier). Rebuilt on `town_tier_changed` / `town_plot_changed`; a closed hall's open postings expire; card,
  vault and registration stay valid elsewhere.
- **NPC registry.** On the first update after the NPCs exist, then on `npc_created` / `npc_replaced`: every living Knight / Ranger / Mage /
  Cleric / Rogue (not guards, not staff) registers at their town's hall or the nearest one. Rank from level with +2 hysteresis
  (`guild_npc_rank_for`). Death: status dead; a feed line for members of rank C+ while the hero is registered.

## Public API
Core: `guild_ready`, `guild_rank_count|id|index|points|level`, `guild_base_points`, `guild_points_for`, `guild_points_clamp`,
`guild_max_active`, `guild_rank_allows`, `guild_discount_calc`, `guild_discount`, `guild_registered|rank|points|alias|state|faction|standing|standing_band|today|on_probation`,
`guild_standing_add`, `guild_points_add`, `guild_set_rank`, `guild_open_now`, `guild_aliases`, `guild_fee`, `guild_register_check(alias, hall)`,
`guild_register(alias, [hall], [name])`, `guild_card_issue|has|reissue|revoke|line`, `guild_vault|vault_slots|vault_resize|vault_return`,
`guild_penalty_points`, `guild_quest_locked`, `guild_day`, `guild_update`.
Board: `guild_hall_type_for`, `guild_hq_town`, `guild_halls_rebuild`, `guild_halls`, `guild_hall`, `guild_hall_nearest`, `guild_hall_at`,
`guild_hall_of_hero`, `guild_hall_name`, `guild_target_zones`, `guild_source_candidates`, `guild_board_seed`, `guild_board_slots`,
`guild_board_refresh`, `guild_board_postings`, `guild_posting`, `guild_active_postings`, `guild_posting_target|place|view`,
`guild_board_filter_new|filter|sort`, `guild_accept_check|accept|abandon`, `guild_turn_in_check|turn_in`, `guild_ready_postings`,
`guild_trial_check|offer_check|start|observed|passed|failed`, `guild_board_open(hall)`, `guild_board_ui_set(fn)`.
Halls (part B): `guild_halls_init|shutdown|update`, `guild_hall_structure(hall)` -> {sid, row, x0, y0}, `guild_hall_furniture(hall)`,
`guild_furniture_kind(piece, type, hq_building)` (pure), `guild_staff_set(job)`, `guild_staff_present`, `guild_open_screen(screen, [hall])`,
`guild_why_text(why, n)`, `guild_vault_check`, `guild_training_check|left|start|end`, `guild_broker_check|report`, `guild_shop_rep(base)`,
`guild_identify_free` (hook for Step 58), `guild_observer_for(town)`.
UI (part B): `guild_ui_board_open`, `guild_ui_desk_open`, `guild_ui_register_open`, `guild_ui_turnin_open`, `guild_ui_card_open`,
`guild_ui_roster_open`, `guild_ui_broker_open`, `guild_ui_training_open`.
Expose: `guild_disguise_mult`, `guild_scaled_delta`, `guild_deny_chance`, `guild_suspicion_band|suspicion|suspicion_set|suspicion_add`,
`guild_staff_of`, `guild_is_staff`, `guild_scan`, `guild_scan_result`, `guild_hero_necro_gear`, `guild_expose_tick`, `guild_rumour_check`,
`guild_talk_open|talk_resolve`, `guild_expose`, `guild_expel`.
Registry: `guild_npc_rank_for`, `guild_npc_is_member`, `guild_npc_entry`, `guild_registry_add|build|on_died|betrayal`, `guild_roster(hall)`.

## Save
Module `guild` v1, order 172, after `quest` and `npcs`: registration, alias, card id, rank (by id), points, suspicion and the rumour keys,
talk flag, expulsion / cooldown / reinstatements, probation and marks, abandon locks, trial, gear counter, boards `{hall: {last, list}}`,
next posting id, instance -> posting map, the NPC registry `{npc_id: [hall, rank, dead]}`. Absent = unregistered; unknown rank -> F
and unknown quests dropped, one log line each.

## Changes to earlier systems
`scr_quest_core` keeps the `guild` block on the compiled def; `scr_quest_ui` names `guild_desk` "the guild desk"; `scr_npc_death`
fills `guild_member`; `scr_story_effects` `open_guild` opens the board (`guild_board_open`, effect field `hall` optional);
`scr_inv_containers` `inv_drop` refuses `bound` items (text `inv.reason.bound`); `scr_core_text` loads `en_guild.json`;
`tools/items/gen_gear.py` tags bone staves and vessels `necro`; `validate_data.py` gained `schema_guild` and the quest block check,
and accepts `turn_in: guild_desk`. The `guild` skill-tree system is registered (planned guild perks go live).

## Console
`guild`, `guild register [alias]`, `guild points <n>`, `guild rank <F..S>`, `guild halls`, `guild board [hall]`, `guild refresh`,
`guild suspicion <n>`, `guild expose`, `guild roster [hall]`, and for testing without the screens: `guild accept <pid>`,
`guild abandon <pid>`, `guild turnin [pid]`, `guild trial`, `guild talk`. Part B: `guild open <screen> [hall]`, `guild hq`,
`guild train`, `guild staff [hall]`.

## Budget (unmeasured)
No per-frame work: a frame counter, then 1 Hz in a hall (<= 33 halls checked for the hero's tile, the hall's staff list, one equipment
pass). A board refresh is lazy (open / console) and at most 14 days x 16 slots. The daily hook walks the built halls' staff memories.
Registry build: one pass over all NPC records once per game.

## Differences from the step text (Part A)
- Halls exist as a list over the towns; the hall stands at its guild plot (or the town centre) until Part B moves the hall into the
  plot chain. A tier-2 town's outpost sits at the door of its future tier-3 plot.
- The clerk / guildmaster dialogue, the board screen, the card screen and the roster tab are Part B; the private talk is a modal now.
- The `clerk` job of the spec is Step 44's `guild_clerk`; `guild_instructor` arrives with Part B (the validator allows it already).
- Killing a registered member outside a hall costs -40 only when somebody saw it (or no body: off-screen deaths cost nothing).
- Member deaths notify only for rank C and above (every death would flood the feed).
- Reinstatement keeps the old rank and points.
- `TODO(step-58)`: forged papers bypass the re-registration lock.

## Part B — the halls in the world
- **Buildings.** Plot type `guild_hall`: tier 2 `tw_<c>_guild_outpost` (9 x 6: board, counter, banner, bench; 1 clerk) -> tier 3
  `tw_<c>_guild_hall` (13 x 9 branch: board, roster wall, banner, vault chest, counter, a planked yard with 2 dummies and a sparring
  mat, the master's table; clerk, guild master, 2 instructors). The HQ town's plot is `guild_hq` with a tier-4 step
  `tw_<c>_guild_hq` (15 x 10: 2 counters, 3 dummies, the rug that leads to the Great Hall; 2 clerks, guild master, 3 instructors).
  Outlaw towns get no plot; Mournvale's hall starts at tier 3 like all its additions. The planner was re-run (all 35 plans changed;
  Mournvale's starting village did not). Construction priority 3 (civic).
- **Interactables** (owner `guild_hall`, rebuilt whenever the halls are): found by furniture id in the building as it stands -
  any notice board = Read the board, each counter = Guild desk (dimmed when closed), vault chest / dummies / roster wall only at
  branches and the HQ, the HQ rug = Enter the Great Hall. A hall without its building yet (tier reached, plot not built) has a
  board and a desk by the plot door.
- **The Great Hall** (`guild_hq`, 40 x 30 interior, `tools/guild/build_guild_data.py`): boards, two counters, vault, roster, the
  broker's table, a training yard with 3 dummies, the master's study; door portal back to the spot it was entered from. While the
  hero is inside during opening hours the HQ town's living staff stand at their `hq_map.staff` spots as transient bodies (no brain)
  with the same Talk; they are removed on leaving or at closing time.
- **Staff.** Presence bodies (aid = npc id) of `guild_clerk`, `guildmaster`, `guild_instructor` get a Talk prompt (Step 38 handler
  `talk`) with their set from `guild.json` `staff_sets`, and `dlg_override_set` gives them the set for barks and their record name on
  the name plate. Schedule `guild_staff`: at work 07:30-20:00 (the desk opens 08-20).
- **Dialogue** (`guild_clerk`, `guild_master`, `guild_instructor`; set field `faction: adventurers_guild` so greetings follow guild
  standing). Every choice that opens a screen ends the talk on the set's `go` line; `open_guild {screen}` queues the screen until
  `dialogue_ended`. Conditions: `guild_registered()`, `guild_open()`, `guild_rank()`, `guild_trial_ready()`, `guild_talk_due()`,
  `guild_expelled()`, `guild_can_register()`, `guild_ready_n()`, `guild_hall_type()`. The guild master's `busy` situation opens the
  private talk when it is due.
- **Screens** (`scr_guild_ui`, BODY / TITLE fonts): board (rank own +/-1 -> any -> each rank, type, distance 100 / 250 / any, min
  reward 0 / 25 / 50 / 100 / 250, sort rank / distance / reward / days, search; locked rows muted with the reason; rank badge and type
  icon on the detail; Accept disabled when closed; Abandon asks first), desk (register, turn in, board, card, re-issue, vault, broker,
  training, roster, supply table, repair), registration (name, alias cycler, fee, the refusal reason), turn-in, card (card icon in the
  rank frame, points bar, standing band, vault size, discount, probation, running trial and its observer), roster (branch: its own;
  HQ: everyone), broker.
- **Benefits.** Vault = Part A's shared stash, opened at branches and the HQ (`guild_vault_check`). Training: price 40, 3 a day,
  120 s: a Step 19 `training_dummy` at the hero's level beside the hall's first dummy, and `spell_xp_mult x 0.5` (source
  `guild_training`) while it runs; ends on time-out or a map change. Broker: 5 goods (rotating daily) priced in the 3 nearest towns,
  the region's level band, lairs and families, the town's news. Supply table `shop_guild` (bandages, draughts, torches, repair):
  `shop_rep` adds `guild_shop_rep` = discount / `economy.reputation.per_point` (4 % at D = +20 reputation), so the price formula is
  unchanged. Identify is free from D (`guild_identify_free`) once Step 58 builds the service.
- **Observed trials.** `guild_trial_start` names the first living instructor of the hall as `trial.observer` (shown on the card).

### Changes to earlier systems (part B)
`scr_dlg_data`: sets keep `faction`; `dlg_actor_name` uses an override name, else a townsperson's record name. `scr_dlg_runtime`:
`dlg__opening` greets by the set's faction first; new `dlg_override_set|get`, `dlg_actor_set`. `scr_dlg_barks`: speakers and rows
use `dlg_actor_set`. `scr_story_effects`: `open_guild {screen, hall}` -> `guild_open_screen`. `scr_shop_data`: `shop_rep` adds the
guild term for type `guild`. `validate_data.py`: shop type `guild`, the guild expression functions.

### Differences from the step text (part B)
- The spec's job `clerk` is `guild_clerk` (Step 44's id).
- The observing instructor is named, not walking along: Step 47's escort pairs two NPCs and cannot take the hero
  (`TODO(step-57)`). The doubled deltas apply as in Part A.
- Broker: text only, no map pins. Region danger has no kill counters yet (`TODO(step-59)` monster pressure).
- The notice board's three fill states are drawn (`notice_board_empty|few|notice_board`); the buildings use the full one and the
  board prop does not change with the posting count yet.
- The HQ staff in the Great Hall are the HQ town's staff records; they also stand at the town building's work spots when the
  hero is outside.
- Old saves: the town plans changed, so towns rebuild their plots from the saved tier (Step 43 WARN) and townspeople keep old
  work spots until they re-plan; test on a new game.

### Part B selftests
`guild.hall_layouts` (both cultures: board + desk everywhere, vault only at branch / HQ, Great Hall door only on the HQ front,
staff anchors 1 / 1+1+2 / 2+1+3, plot from tier 2), `guild.discount_rep` (discount -> reputation points -> price factor, cap,
clamp, supply table type), `guild.dialogue_sets` (three sets load with faction and exits, every condition compiles),
`guild.hq_map` (<= 40 x 30, every spot inside the walls, 2 clerks / 3 instructors).

### Follow-up (2026-12-13)
- A quest taken at the board is always tracked (`quest_track(id, true, true)`).
- "Show on map" / map pins: a ready guild quest points at its desk (`guild_turn_in_place(inst, tx, ty)`: the origin hall when
  `turn_in_hall` is `origin`, else the nearest built hall); `reach` objectives of a zone (deliveries, hunting grounds) point at
  the zone centre (`world_zone_index`, `world_zone_centre`, Step 39's `quest_ui_objective_place`).
- Guild halls hang a guild banner on both sides of the door; the hall is a "buildings" map marker (docs/systems/towns.md).
  Selftest `guild.signs`.
