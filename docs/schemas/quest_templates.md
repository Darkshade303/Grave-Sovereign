# `quest_templates.json` (Step 57)

Generator side of the dynamic guild quests. Written by `tools/guild/build_questgen_data.py`; validated by
`validate_data.py` (`schema_quest_templates`). The quest side is `quests/dynamic.json`: one Step 39 `template: true` quest
per type (`type: dynamic`, `turn_in: guild_desk`, a placeholder `guild` block the posting overrides).

```json
{ "schema": 1, "settings": { ... }, "templates": [ { ... } ] }
```

## settings (all tunable)
| Field | Meaning |
|---|---|
| `generated_cap {outpost, branch, hq}` | generated postings a hall may hold (4 / 8 / 14); authored Step 56 quests fill the rest |
| `authored_fill_chance` | each free slot left takes an authored quest with this chance per day (0.3) |
| `fee_frac` | posting fee on top of the reward (0.1), a sink into the guild fund |
| `underfund_min` | an underfunded posting may cut its reward down to this share (0.5), else it is skipped (`unfunded`) |
| `repost_step`, `repost_cap` | expired but still needed: +10 % per repost, at most +50 % |
| `repeat {window_days, mults, recover_days}` | consecutive completions of one repeat key within 14 days pay x1.0, 0.7, 0.5, 0.35, floor 0.25; one step recovers per 7 days |
| `rank_levels {F..A}` | quest rank from the target level: F <= 8, E <= 14, D <= 24, C <= 36, B <= 52, A <= 72, else S |
| `base_crowns {F..S}` | 40 / 90 / 200 / 450 / 1,000 / 2,200 / 5,000 |
| `risk_crowns_step`, `risk_crowns_cap` | crowns x (1 + 0.1 x clamp(risk, 0, 10)) |
| `points_risk {per, min, max}` | Step 56 points risk factor of a generated posting = clamp(1 + 0.05 x risk, 0.8, 1.5) |
| `hazards {night, storm, far_tiles, far, boss}` | risk additions: night +1, storm +1, > 150 tiles +1, boss +4 |
| `urgency [lo, hi]` | 1.0 at the trigger threshold, 1.5 at the trigger's `full` value; `urgent` templates always 1.5 |
| `reach_tiles` | a hall posts targets this close (400) |
| `marker.hunt_ring_tiles`, `marker.min_ring_tiles` | map markers of kill objectives: a 4-tile ring that follows the hunted monster (hunt_rare); other kill objectives show the circle of their spawn zone (at least 3 tiles) instead of a pin |
| `deliver_reach_tiles`, `surplus_frac` | deliver: a town within 150 tiles holds more than target x 1.25 of the good |
| `defend_topup_max` | the guild fund adds up to 20 % to urgent defend postings |
| `xp_by_rank`, `item_reward_table`, `item_reward_chance` | desk extras of generated postings: XP, and a roll on `quest_reward` (loot_tables.json) with this chance |
| `levels_per_rank_mid` | reference level per rank (tests, later tuning) |
| `hero_head_start_h` | part B: NPCs wait this long on non-urgent postings |
| `seasonal [{id, season, days [a, b], count, level_add, blood_moon?}]` | the calendar table (season 0 spring .. 3 winter, -1 = any; `blood_moon` rows run while Step 53's Blood Moon is up) |

## templates[]
| Field | Meaning |
|---|---|
| `id` | one of clear_nest, hunt_rare, escort_caravan, deliver_goods, gather_materials, investigate_disappearance, defend, rescue_npc, bounty, seasonal_event |
| `quest` | the `quests/dynamic.json` template it instantiates |
| `kind` | Step 56 quest type (board icon and filter) |
| `trigger {signal, threshold, full, ratio?}` | signal adapter (pressure, elite, caravan, request, missing, raid_warning, captive, criminal, calendar), the value at which it posts and the value of full urgency; `ratio` = defend's attack / defence minimum |
| `target` | resolver: nest, elite, caravan, request_surplus, request_raw, missing_npc, raid, captive, criminal, seasonal |
| `base_days` | deadline = posted + base_days x urgency (clear 10, hunt 12, escort 4, deliver 5, gather 12, investigate 8, rescue 3, bounty 14) |
| `deadline` | `base` (default), `raid_eta` (raid ETA + 1 day), `season_end` |
| `count {per_value, min, max}` | kill counts (clear_nest: pressure x 0.1, 4..12); one +-1 draw from the (hall, day) seed |
| `boss` | +4 hazard |
| `funding` | `town` (escrow from the paying town) or `request` (a wrapped Step 50 request: its own payer and reward) |
| `failure_effects [{kind, ...}]` | at the final expiry, each with a Chronicle line: `prosperity {amount, days}`, `safety {n}` (incidents), `stock_shock {frac}`, `ambush_risk {mult, days}`, `npc_missing`, `captive_lost`, `raid_unaided`, `pressure` |
| `npc_actions` | Step 47 actions NPC parties run for it (part B): travel_to, fight_monsters, escort, deliver, gather, scout, patrol |
| `gone_taken` | a taken posting whose target goes: `cancel` (no penalty), `fail` (the taker failed), `keep` (runs to its deadline) |
| `cooldown_days` | per (template, town) after a posting ends |
| `max_open` | per hall |
| `repeat_key` | `town` or `zone` (with the template id) |
| `immediate` | generated on its event (defend on `raid_warned`, escort on `econ_caravan_departed`), not only once a day |
| `urgent` | urgency always 1.5 (defend, rescue) |
| `raw_goods` | gather only: goods it may ask for |
