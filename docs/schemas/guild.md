# Schema: `datafiles/data/guild.json` and the quest `guild` block (Step 56)

Written by `tools/guild/build_guild_data.py` (edit the tables there and re-run; the run is safe to repeat). Validated by
`tools/validate_data.py` (`schema_guild`, `_guild_block`). Every tunable of the guild lives here, not in `balance.json`.

## guild.json
| Field | Meaning |
|---|---|
| `ranks` | exactly F, E, D, C, B, A, S: `{id, points (total), level (minimum hero level), colour}`; points and level rise |
| `points` | `base {rank: points}` (F10 ... S600), `risk_min/max` 0.8 / 1.5, `early_frac` 0.5 + `early_mult` 1.1, `below [{ranks, mult}]` (3 -> 0.25, 2 -> 0.5), `over_level` 10 + `over_level_mult` 0.5, `floor_mult` 0.25 |
| `accept` | `above_own` 1 (warning at +1), `max_base` 3, `per_two_ranks` 1 (= 3 + floor(rank / 2)) |
| `standing` | `faction` (Step 52 id), `quest {rank: +n}`, `rank_up` +5, `trial_fail` -2, `expelled_at` -60, `refuse_at` -60 |
| `trials` | `retry_days` 3, `observed_from` "D" (the trial *to* D and above is observed), `quests {target rank: quest id}` (E..S) |
| `halls` | `outpost_tier` 2, `branch_tier` 3, `hq_town` (the builder writes the non-capital city nearest the map centre; the town planner reads it for the `guild_hq` plot), `no_hall_cultures`, `slots {outpost 6, branch 10, hq 16}`, `ranks {hall type: [ranks it posts]}`, `rank_weight`, `lifespan_days` [7, 14], `refresh_cap_days` 14, `zone_reach_tiles`, `deliver_reach_tiles`, `distance_mult` 1.25, `walk_tiles_per_s`, `open_hour` 8, `close_hour` 20 |
| `registration` | `fee` 50, `reissue_fee` 25, `reinstate_fee` 500, `reinstate_standing` -40, `recover_per_day` 1, `refuse_bounty` 100, `cooldown_days` 30, `aliases`, `default_alias`, `card_item` |
| `suspicion` | `suspected` 40, `exposed` 100, `decay_day` 2, `disguise_k` 0.8, `observed_mult` 2; `scan {at 40, add 30, seconds 20, distance_tiles}`; `witness {raise 25, spell 10, summon 30, sight_tiles, hear_tiles}`; `hall {summon 100, raise 100}`; `gear {seconds 5, add 5, day_cap 15, tags ["necro"], sight_tiles}`; `rumour {add 40, confidence 0.6, memory}`; `talk {base 0.3, per_willpower 0.01, liar_bonus 0.3, liar_flag, min 0.05, max 0.95, deny -20, fail +20}` |
| `penalties` | `fail_points` 0.5, `fail_standing` -2, `fail_standing_at_rank` -4, `abandon_points` 0.25, `abandon_standing` -1, `abandon_lock_days` 1, `probation_count` 3 / `probation_window_days` 7 / `probation_days` 3, `kill_member` -40, `betrayal_memory` -30 |
| `benefits` | `vault_id`, `vault_base` 10, `vault_per_rank` 10, `free_identify_from`, `discount_cap` 0.2 / `discount_per_rank` 0.02 / `discount_per_standing` 0.001, `training {price 40, per_day 3, seconds 120, use_mult 0.5}`, `broker {pin_days (unused: text only), goods 5, towns 3}` |
| `npc` | `classes` (who registers), `hysteresis` 2, `ranks [{rank, level}]` (F 1, E 6, D 12, C 22, B 34, A 50, S 70) |
| `staff_jobs` | jobs that are guild staff (witnesses, the clerk's scan, rumours) |
| `quest_types` | the 11 posting types (icons `status/guild_type/<type>`, art set `guild`) |
| `staff_sets` | part B: staff job -> dialogue set (`guild_clerk`, `guild_master`, `guild_instructor`) |
| `hq_map` | part B: the Great Hall `{id, size, entrance, spots {board, desk [[x, y]...], vault, roster, broker, train [[x, y]...]}, staff {job: [[x, y]...]}}` (map tiles; 2 x 1 pieces at their left cell) |
| `shop` | part B: the supply table's `shops.json` id (`shop_guild`, type `guild`) |

## The `guild` block of a quest (`data/quests/guild.json`, Step 39 questline file, `type: guild`)
Guild quests are `template: true` with `turn_in: "guild_desk"` (the desk of a hall; `scr_quest_core` and the Journal know it). Params the board fills:
`hall`, `place` (region name), `zone` (spawn zone id), and for deliveries `dest` (town id) / `dest_name`.

| Field | Meaning |
|---|---|
| `rank` | F..S |
| `kind` | one of `quest_types` |
| `level`, `level_max` | the quest's level (rule 1 "hero level > quest level + 10") and the top of its band |
| `risk` | 0.8..1.5, multiplies the base points |
| `deadline_days` | game days from accepting |
| `crowns`, `items [{item, count}]` | paid at the desk |
| `take [{item, count}]` | taken at the desk (gathered goods, the sealed letter) |
| `turn_in_hall` | `origin` (the posting hall) or `any` |
| `target` | `{family (monsters.json), levels [lo, hi], item?, deliver?}`: the availability predicate looks for a spawn zone holding that family in that band |
| `trial`, `observed` | trial quests are never on the board; observed trials double the exposure deltas |

Only Step 39 objective kinds are used (`kill`, `collect`, `reach`, `survive`).
