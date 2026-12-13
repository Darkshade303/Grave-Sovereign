# Dynamic quests and NPC adventurers (Step 57)

Status: **Part A (the generator) written 2026-12-13, lint 0 errors, `check_all --fast` ALL OK; not compiled or played (KI-065).**
Part B (NPC acceptance, parties, contested postings, results tab, ledger, rivalries, art) not started.

The board becomes a window into the simulation: halls post what the world needs (monster pressure, rare monsters, dangerous
caravan roads, Step 50 requests, missing people, raid warnings, captives, outlaws, the season), paid from the town's treasury.
Step 56's board, desk and quest-source contract stay; Step 57 adds a source in front of the authored one.

## Scripts
| Script (IDE folder) | What |
|---|---|
| `scr_quest_gen` (Quests) | templates, the pure maths (rank, risk, crowns, urgency, deadlines, funding, repeats), the per-hall generator |
| `scr_quest_signals` (Quests) | one read-only adapter per source + the daily snapshot; target resolvers (candidates per template and hall) |
| `scr_quest_post` (Quests) | escrow, fee, top-up, payout, refunds; target checks; cancel / expire / failure effects / completion; the daily pass; listeners; simrun metrics |
| `scr_quest_gen_dev` (Debug) | console and the 8 `questgen.*` selftests |
Data: `quest_templates.json` (schema `docs/schemas/quest_templates.md`), `quests/dynamic.json` (10 templates `dyn_*`),
`text/en_questgen.json`, loot table `quest_reward` - all by `tools/guild/build_questgen_data.py` (safe to re-run).

## How a posting is made
1. **Snapshot** (`quest_sig_snapshot`): once a game day, or when an event marks it dirty (`raid_warned`, `econ_caravan_departed`,
   `econ_caravan_ambushed`, `econ_request_posted/fulfilled`, `econ_shortage_started`, `npc_died`). Each adapter is wrapped: a
   missing or broken source gives "no signal" and one log line.
   | Signal | Source (read only) |
   |---|---|
   | pressure | Step 53's `monster_pressure` threat sources (`pressure` field: the stub, never a second formula) — `TODO(step-59)` |
   | elite | `spawn_elite_list()` (new, Step 21 elites as Sim agents of source `spawn`) |
   | caravan | travelling caravans; `econ_caravan_ambush_chance` (new: Step 50's `econ_ambush_p` per check, 1 - (1 - p)^checks for the leg) |
   | request | `econ_requests(town)` of every town |
   | missing | `npc_life_absences` (new; Step 46 absences, by days away) |
   | raid_warning | `raid_list()`: warned raids still approaching (ETA hours, attack / defence ratio `r`) |
   | captive, criminal | lists in the guild state, fed by `quest post rescue_npc|bounty <town>` (no system makes captives or NPC outlaws yet) |
   | calendar | `settings.seasonal` by season and day, Blood Moon via `raid_bloodmoon()` |
   | treasury | the paying town's treasury (funding) |
2. **Candidates** (`quest_sig_candidates(template, hall, snapshot)`): a target resolver per template. Town-bound needs (requests,
   raids, missing, captives, outlaws, caravans leaving) go to the town's own built hall, else the nearest built hall within 400
   tiles (`quest_sig_hall_for_town`). Place-bound ones (nests, elites, the season's zone) must be within 400 tiles of the hall.
3. **Generation** (`quest_gen_fill(hall, board, day)`), from `guild__fill`: templates in data order, candidates strongest first;
   within the hall's cap (outpost 4, branch 8, HQ 14), the template's `max_open`, its cooldown per (template, town), and never a
   second live posting of the same (template, target) anywhere. Only for today (a catch-up of several days generates once: the
   signals are today's). The (hall, day) seed is Step 56's `guild_board_seed`; the generator's only draw is a +-1 on kill counts.
   Then Step 56's authored quests fill each free slot with a 30 % chance (`authored_fill_chance`).
   Immediate templates (`defend` on `raid_warned`, `escort_caravan` on `econ_caravan_departed`) run at once for the town's hall
   (`quest_gen_run_now`). The step asks for immediate generation of defend only; escort is immediate too, or the caravan is a
   day down the road before the posting exists.
4. **Numbers** (`quest_gen__make`):
   - risk = target level - hall baseline (midpoint of the hall region's level band) + 2 log2(group) + hazards (night +1, storm in
     the target's region +1, > 150 tiles +1, boss +4).
   - rank from the target level only (F <= 8 ... A <= 72, else S): everyone sees the same board.
   - urgency 1.0 at the threshold -> 1.5 at `full` (defend and rescue always 1.5).
   - deadline = posted + ceil(base_days x urgency); defend = the raid's arrival day + 1; seasonal = the season's last day.
   - crowns = base(rank) x (1 + 0.1 x clamp(risk, 0, 10)) x urgency x (1 + min(0.5, 0.1 x reposts)).
   - Step 56 points use the posting's risk factor clamp(1 + 0.05 x risk, 0.8, 1.5) and its rank and level.
5. **Funding** (town-funded templates): the paying town (the hall's town for nests / elites / seasonal, the town in need otherwise)
   must hold reward + 10 % fee: the reward goes to escrow, the fee to the guild fund. Underfunded: the reward is cut to what the
   treasury holds, down to 50 %; below that the posting is skipped and counted `unfunded`. Urgent defend postings get up to
   +20 % from the guild fund. Wrapped Step 50 requests (deliver, gather) move no guild money: the request keeps its payer and
   reward (paid at the sale by Step 50), the desk pays points only.

## Life of a posting
- **Accepted by the hero**: Step 56's accept; the quest instance expires at the posting's own deadline.
- **Turned in**: crowns = floor(escrow x repeat mult) to the hero (currency reason `guild_escrow`, a transfer), the rest back to the
  town; points x repeat mult; XP by rank x mult; an item roll on `quest_reward` (chance by rank, seeded by the posting id);
  standing per Step 56. Repeat counter, cooldown and the target's result (a captive freed, an outlaw struck off) are recorded.
- **Abandoned / failed before the deadline** (Step 56 penalty applies): the posting goes back on the board; the old instance is purged on
  the next daily pass.
- **Final expiry** (deadline passed unanswered, or the taker failed at the deadline): escrow back minus the fee; if the need is still
  there the failure effects apply, each with a Chronicle line, the posting may return after the cooldown at +10 % (cap +50 %).
  A defend posting ends when its raid resolves: completed for the taker if the raid was repelled (`repelled` / `narrow`) with the
  hero within 70 tiles (event `guild_target_done {pid}`), otherwise it ran unaided.
- **Target gone** (daily, after the refresh): open postings are cancelled (escrow refunded); taken ones follow `gone_taken` (`cancel`
  without penalty, `fail` = the taker failed, `keep`). A quest waiting at the desk is never touched.
- **Hall closed** (below tier 2, destroyed, being rebuilt) or **town collapsing**: generated postings cancelled and refunded.
- Postings ended more than 2 days ago leave the board; their instances are purged (completed ones stay in the Journal).
- Failure effects: `prosperity` (`town_mod_add`), `safety` (`town_pros_incident_add`, new), `stock_shock` (the good's stock x frac),
  `ambush_risk` (`econ_route_danger_mod` on the caravan's road x1.5 for 7 days), `npc_missing` / `captive_lost` (the person is gone:
  `town_vacancy_open(record, "missing" | "abducted")`, the body leaves, the record is kept as dead, no `npc_died`), `raid_unaided`
  and `pressure` (a Chronicle line; nests grow in Step 59).

## Player-side objectives (Step 39 kinds only)
clear_nest / rescue / seasonal: `kill` in `$zone` x `$count`; hunt_rare: `kill` `$def` in `$zone`; escort: `event`
`econ_caravan_arrived {caravan_id, escorted: true}` (`escorted` is new: the wagon's body is on screen, or the hero is within 24
tiles of the gate); deliver / gather: `event econ_request_fulfilled {town_id, good, by: "hero", done: true}` (selling the goods in
that town fills the request, Step 50); investigate: `reach $zone`; defend: `event guild_target_done {pid}`; bounty: `kill` of
`$family` in `$zone`.

Map markers of kill objectives (owner playtest 2026-12-13: the hunt pin sat in the middle of a large zone with no crow there):
`quest_post_marker(inst, objective)` replaces the zone-centre pin. A hunt (target `elite`) follows the monster itself (live actor,
else its Sim agent) with a 4-tile ring; every other kill objective shows the circle of the spawn zone its kills count in
(`spawn_zone_area`, at least 3 tiles). Markers carry `r` (tiles); `hud_marker_draw_area` draws the disc + ring on the minimap and
the world map, or the usual icon when the circle is under 7 px. Settings `marker.hunt_ring_tiles`, `marker.min_ring_tiles`.

## Money and the Step 50 ledger
Accounts: `guild_fee` (sink, the fee into the guild fund), `guild_fund` (faucet, top-ups), `guild_escrow_lost` (sink, escrow of a
town that no longer exists). Escrow and payouts are transfers: `econ_money_supply` counts the escrow (`quest_post_escrow_total`) and
`econ_sim__on_currency` skips reason `guild_escrow`. Authored Step 56 quests keep their `guild_quest` faucet.

## Public API
Gen: `quest_gen_init|shutdown|ready|state|settings|templates|template`, `quest_gen_rank_for`, `quest_gen_risk`, `quest_gen_urgency`,
`quest_gen_crowns`, `quest_gen_points_risk`, `quest_gen_fund`, `quest_gen_repeat_steps|mult|after`, `quest_gen_deadline`,
`quest_gen_season_end`, `quest_gen_baseline`, `quest_gen_hazards`, `quest_gen_is`, `quest_gen_pg(P)` (a posting's guild block),
`quest_gen_repeat_key`, `quest_gen_posting_mult`, `quest_gen_open_like`, `quest_gen_cap`, `quest_gen_fill`, `quest_gen_run_now`,
`quest_gen_why_text`, `quest_gen_params`.
Signals: `quest_sig_snapshot`, `quest_sig_dirty`, `quest_sig_pressure|elite|caravan|request|missing|raid|captive|criminal|calendar(out)`,
`quest_sig_treasury`, `quest_sig_hall_for_town`, `quest_sig_zone_near`, `quest_sig_candidates`, `quest_sig_surplus_town`.
Post: `quest_post_init|shutdown`, `quest_post_escrow`, `quest_post_topup`, `quest_post_refund`, `quest_post_payout`,
`quest_post_escrow_total`, `quest_post_target_alive`, `quest_post_check_targets`, `quest_post_cancel`, `quest_post_expire`,
`quest_post_failure_effects`, `quest_post_npc_lost`, `quest_post_complete`, `quest_post_hero_closed`, `quest_post_hero_reward`,
`quest_post_day`, `quest_post_update`, `quest_post_drain`, `quest_post_hero_near`, `quest_post_occupancy`, `quest_post_marker`.
New hooks elsewhere: `spawn_elite_list` (scr_spawn), `npc_life_absences` (scr_npc_life), `econ_caravan_ambush_chance` (scr_econ_caravan),
`town_pros_incident_add` (scr_town_pros), `raid_warn_now` (scr_raid), `spawn_zone_area` (scr_spawn), `guild_posting_by_inst`
(scr_guild_board), `hud_marker_draw_area` (scr_hud_minimap; markers may carry `r`, tiles).

## Events
Emits `guild_quest_posted` (Step 56's, now with `gen`, `town`), `guild_posting_expired {pid, quest, hall, gen, town, needed}`,
`guild_posting_failed` (same), `guild_posting_cancelled {..., why}`, `guild_target_done {pid}`; `guild_quest_completed` carries `gen`;
`econ_caravan_arrived` carries `escorted`. Part B adds taken / completed_by_npc / rivalry changed.
Consumes `raid_warned`, `raid_resolved`, `econ_caravan_departed`, `econ_caravan_ambushed`, `econ_request_posted`,
`econ_request_fulfilled`, `econ_shortage_started`, `npc_died`, `town_collapsing`; the daily work is the guild's Sim day hook
(order 800, `quest_post_day`), not `clock_day_changed`; `town_tier_changed` reaches it through Step 56's hall rebuild.

## Save
Inside module `guild` v2 (v1 migrates: every old posting is authored, `qg` starts empty): generated postings carry
`gen, tgt, town, rank, risk, urg, lv, crowns, esc, fee, wrap, rk, rp, prm, why`; `st.qg` = `{fund, rep {key: {n, day}}, cool {tpl|town: day},
repost {tpl|target: n}, captives [], criminals [], purge [], seq}`. Generated quest instances live in Step 39's `quest` module.

## Console
`questgen [hall]` (forces generation; per template: signal, value, threshold, result), `questgen stats`, `quest post <template> <town>`
(bypasses thresholds and cooldowns, never the one-live-posting rule; `rescue_npc` / `bounty` make their captive / outlaw,
`investigate_disappearance` sends a resident away for 4 days, deliver / gather post a Step 50 request when the town has none that fits,
`defend` = `raid warn`), `questsim <days>` (a `simrun` alias; the per-template report and invariants print when it ends, plus a
quest hash), `raid warn <town>` (sights the approaching raid on the town, or starts one from the nearest free bandit source and sights it),
`quest npc on|off` (part B).
simrun metrics: quest posted / completed / expired / failed / unfunded, board occupancy %, escrow, guild fund.

## Selftests (`questgen.*`, 8)
`data` (10 templates, dynamic template quests, loot table), `rank_risk_reward` (rank table, risk, crowns incl. caps, urgency, points
risk), `funding` (fund rule incl. the 50 % cut, escrow / refund conservation on a real town, reduced payout returns the rest),
`deadlines` (base, urgency, raid ETA + 1, season end, base days per template), `repeat_math` (x1.0 / 0.7 / 0.5 / 0.35 / 0.25, recovery,
window), `world_states` (scripted snapshots on a real hall: shortage -> deliver or gather with the request's reward, pressure 60 ->
clear_nest, 40 -> none, warning 10 h with short defenders -> defend, under 6 h / enough defenders -> none, missing 3 days ->
investigate, quiet world -> nothing), `wrap_request` (no escrow for a wrapped request; town-funded escrow + fee), `save_roundtrip`
(posting fields, fund, repeat counters; v1 -> v2 migration). Not yet: outcome rates vs the Step 45 resolver (part B).

## Budget (unmeasured)
Snapshot: once a day (42 threat sources, the elites among the spawn agents, <= 40 caravans, <= 105 requests, absences, raids).
Generation per hall: 10 templates x their candidates (a few each). The daily pass queues every hall and drains them at <= 0.3 ms per
frame in `guild_update` (all at once during a catch-up / simrun). Nothing per frame otherwise.

## Differences from the step text (part A)
- `escort_caravan` is generated immediately on departure like `defend` (see 3 above).
- risk_over_rank in the crowns rule is read as clamp(risk, 0, 10): the risk above the hall's baseline, capped.
- Generated postings use the Step 56 points rule with risk factor clamp(1 + 0.05 x risk, 0.8, 1.5).
- Hazards: "night" = a raid arriving at night or a Blood Moon hunt; "storm" = storm in the target's region at posting time.
- Bounty and rescue have no world source yet (no NPC bounties, no captives): data-driven adapters fed by `quest post` (Debt).
- Investigate reads Step 46 absences, which are not saved and only made by the console (`npc absent`) so far.
- The posting town of a nest / elite / seasonal posting is the hall's town.
- Authored quests fill free slots at 30 % a slot a day (the reading of "fill the rest at 30 % weight").
- Art (board badges, party banner, medals, name plates) is part B; the board shows the repeat rate, reason and payer as text.
