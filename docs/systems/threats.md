# Threats, raids and the event director (Step 53)

Status: **Parts A and B written 2026-12-11, lint-clean, `check_all` ALL OK, not compiled or played** (KI-058). Part B: detailed raids, evacuation,
the hero's part, the event director, pins and toasts (section "Part B" below).

## Scripts
| Script (IDE folder) | What |
|---|---|
| `scr_raid` (Society) | threat sources, templates, defence, targeting, launching, the march (scouts, alarm, arrival), daily hook, listeners, save module `threats` |
| `scr_raid_resolve` (Society) | the outcome table and every consequence (`raid_resolve`) |
| `scr_raid_detail` (Society) | detailed raids (bodies, breach, fight, loot, retreat), tallies, evacuation, the hero's part, `raid_update` |
| `scr_raid_director` (Society) | the event director: `events.json`, handler registry, tension, pacing, hooks, toasts, the marker provider |
| `scr_raid_dev` (Debug) | console and 17 `raid.*` selftests |
Data (all written by `tools/raid/build_raid_data.py`, safe to re-run): `threats.json` (42 sources built from `world_meta.json`: 12 outlaw camps,
14 graveyards, 12 dens / nests with species the game has, 4 rival parties), `raid_templates.json` (5 templates), balance `raids.*`,
text `en_raid.json`. Python model: `tools/raid_check.py` (in `check_all` as `raid-model`).
Public prefix `raid_` (no new prefix; `fire_` is Step 54's).

## Design (the 🧠 plan, Part A)
1. **Sources** (`threats.json`): `bandits` (outlaw camps), `undead_plague` (graveyards, autumn and winter only), `monster_pressure` (dens / nests whose
   family has a species in `monsters.json`), `rival_adventurers` (4 rare parties on mid-level ruins), `crusade` (`TODO(step-75)`, no rows).
   Each: id, type, tile position, region, level band, members, aggression 0..1, `raid_cooldown_days`, radius (tiles of road distance), template, daily growth,
   seasons. **Power** = members x the template's average unit strength at the source's level (the same `sqrt(hp x damage)` as `sim_power`, so it compares
   with guard power; the step's "members x level" has no common scale with guards). Growth: +`growth` x power0 a day up to 1.5 x power0; monster pressure
   (stub 0..100, `TODO(step-59)`): +1.5 a day, -0.4 per `zone_kill` in its radius, power = power0 x pressure / 100, resets to 25 after a raid.
2. **Templates** (`raid_templates.json`): roles with weight, `min_level`, a species of `monsters.json` and a level offset (goblin warband 60 / 20 / 10 / 10,
   bandits 50 / 30 / 15 / 5, undead horde, beast pack, rival party). Never an invented species (the validator checks). Chief / leader roles are the same
   species at a higher level (no story boss is used as a generic raider). A role is left out below its `min_level`.
3. **Defence** `D = (guard power + 0.5 x adventurer-class residents' power) x wall x gate x towers` (`raid_defence`): walls from the world settlement
   (none 1.0, palisade 1.3, stone 1.6), closed gates x1.1 (a walled town closes its gates on the alarm), +5 % per standing `watchtower` plot up to +20 %,
   never below 10. Power is `npc_power_at` (Steps 47 / 48) scaled by the agent's health.
4. **Targeting**: score = 0.4 x wealth + 0.3 x proximity + 0.3 x weakness - retaliation (0.5 when the town was raided in the last 20 days).
   Wealth = (treasury + stock value) / (that + 6,000); proximity = 1 - distance / radius with distance = straight tiles x 1.25 (the road factor; the
   world's road graph is not used because it needs the loaded world and the score runs for every town); weakness = 1 - D / (D + source power x 0.9).
   Ties keep the first town in file order.
5. **Raid power** = D x r, r = lerp(0.6, 1.6, (aggression +- 0.1) ^ 2) (`ratio_power` 2.0 was tuned with `raid_check.py`: with a power of 1 four raids in
   five were contested or sacked), at most 0.9 x the source's power, at least 35 % of D or the source stays home. The raiders are `round(power / unit)` (at least 2)
   split over the roles by largest remainder; a raid of 5 or more always has its leader.
6. **March**: one banner agent (Sim source `raid`, Sim action `raid_march`, then `siege`) walks `sim_route` from the source to the settlement gate
   nearest to it, at `raids.march_tiles_per_hour` (80 since the visible march, 2026-12-11: about 1.3 tiles per real second, a walking pace; a 250-tile march takes about 3 game hours = 3 real minutes. It was 14 while the march was only a banner). Scouts see the raid 6-12 hours before (hash of the raid id; at launch when the march is shorter):
   event `raid_warned`, town flag `under_raid`, Step 47 threat level 0.6. The alarm rings 103 minutes before the arrival (24 tiles of sight): `town_alarm_changed`,
   threat 1. On arrival (`raid_started`) the siege runs 30 minutes; then `raid_resolve` (the `siege` action's resolver; a coarse-hook fallback resolves a raid 15
   minutes late whose banner was lost, so no raid can hang).
7. **Resolution** (`scr_raid_resolve`): r = raiders alive x their strength / D now. The row of `raids.outcome_table` (r < 0.5 repelled, < 0.9 narrow, < 1.3
   contested, else sacked) and every value inside its band come from hashes of the raid id (indices fixed: raiders lost, defenders lost, plots, burnt,
   civilians, loot, severity). **Defenders** (guards + adventurer-class residents) fall weakest first through `npc_apply_casualty(id, "raid", -1, {abstract})`
   (essential people are downed, never killed; the rest lose 20 % health from the narrow row on); **civilians** are drawn by hash (generic people first).
   **Plots**: standing, not pinned, not scenery plots in hash order: the first `burnt` become `burnt`, in a sacked town a third of the rest `ruined`, the
   others `damaged` (Step 51's builders repair and rebuild; `town_build_scan` queues them at once). **Loot** = a share of the treasury (a ledger sink
   `raid_loot`) and of every good in the stockpile; its value goes to the source stash and 10 % of it to the source's power (cap 1.5 x). Raiders lost reduce
   the source's power. **After**: prosperity modifier -(5 + 25 x severity) over 30 days (decay 1), `rebuild_demand` (timber, tools when sacked) and
   `blockade` (food, sacked) events through Step 50, "reinforce guards" (town flag `reinforce_until`, read by Step 51: it aims at 75 % of the tier's range for
   20 days, the wage cap still applies), a Chronicle line, a `raid_survived` memory for those who were there (Step 49), `under_raid` cleared,
   alarm off, threat 0, source cooldown, history, `raid_resolved`.
8. **Pacing caps** (`raid_caps_check`): at most 3 raids at once, 1 per region, 1 per town in 20 days (Hostile 2), none before game day 5 (the day the
   first daily hook ran after the prologue, `epoch`), none while the hero is within 10 tiles of the town unless the world is Hostile. World Aggression
   (`data_rules_aggression_mult`) multiplies the daily launch chance: Peaceful 0, Normal 1, Hostile 1.5. At most one launch a day.
9. **Launch (Part A)**: the daily hook (Sim order 600) rolls every ready source in id order: p = `raids.source_day_p` (0.012) x aggression x World Aggression
   (a hash of source and day); the first success picks its best target and launches. `raids.auto` false (Part B sets it) turns this off; the director then calls
   `raid_start`.

Failure modes: **raid spam** - pacing caps, source cooldown (12-40 days), launch gap; **raids on ruined towns** - weakness raises the score of weak
towns, but a town with 0 residents is skipped and a ruined plot cannot be hit twice (only BUILT plots); **defenders trapped behind gates / civilians stuck in
shelter** - Part B (nothing moves bodies in Part A); **raid agents lost when chunks unload** - the banner is a Far agent without a body (`allowed` false) and its
clock is the raid's own `eta` (module `threats` re-registers it in the fix-up); **abstract and detailed tallies drifting** - one tally per raid (`n`, `n0`, `dn`);
Part B moves it only through `raid_tally_*`, never a second counter.

## Differences from the step text
- Source power uses creature strength units, not members x level (see 1). Radii are 280-340 tiles of road distance (the camps are 140-250 tiles from
  the nearest town); the first draft's 60-120 tiles reached no town at all (`raid_check.py` showed 0 raids).
- The chief / leader roles use the rank-and-file species at a higher level (no boss species). Rival parties use bandit species (no human-adventurer raiders exist).
- Proximity uses straight distance x 1.25, not the road graph.
- Burnt plots turn into ruins after `burnt_crumble_days` (1) through `raid_crumble` until Step 54's fire owns "burnt -> ruin after 24 h" (`TODO(step-54)`).
- Day 5 counts from the first daily hook after the prologue (`epoch`), because a new game's calendar starts 74 days in.
- The hero's part, bodies, evacuation, gates, morale: Part B.

## API (Part A)
Sources: `raid_source(id)`, `raid_source_ids()`, `raid_source_name(id)`, `raid_template(id)`, `raid_source_ready(source, day)` -> "" or the reason,
`raid_roles(template, level)`, `raid_unit_power(def, level)`, `raid_unit_avg(template, level)`.
Defence / target: `raid_defence_calc(guards, adventurers, wall, gates, towers)` (pure), `raid_defenders(town)`, `raid_defence(town)`, `raid_walls_of`, `raid_towers_of`,
`raid_wealth(town)`, `raid_target_score(wealth, proximity, weakness, retaliation)` (pure), `raid_pick_target(source, [day])`, `raid_caps_check(town, [day])`,
`raid_recent_count(town, day)`.
Raids: `raid_start(source, town, [{force, ratio, reason}])` -> {ok, why, raid}, `raid_get(id)`, `raid_list()`, `raid_count()`, `raid_resolve(id)`,
`raid_comp(template, level, power, seed)`, `raid_comp_counts(weights, n, seed)` (pure), `raid_ratio_for(aggression, roll)` (pure), `raid_march_minutes(len_px)` (pure),
`raid_times(now, eta, hash)` (pure), `raid_outcome_row(r)`, `raid_outcome_draw(raid_id, r)` (pure).
Queries other systems use: `raid_under(town)` (Step 48: no settlers; town flag `under_raid`), `raid_alarm(town)`, `raid_reinforce(town)` (Step 51).
State: `raid_day(now)`, `raid_crumble(day)`, `raid_export()`, `raid_import(data)`, `raid_reset()`, `raid_fixup()`, `raid_hash()`.
Sim: action kinds `raid_march` {x0, y0, x1, y1, rid} and `siege` {px, py, dur, rid}; source `raid` (banner agents, no bodies in Part A); hooks `raid_coarse`
(every 10 game minutes) and `raid_day`, both at order 600.

## Save
Module `threats` v1, order 166 (after `towns`, `npcs`, `sim`, `economy`, `law`): `{format, next_id, epoch, last_launch, src {id: {p power, st stash, pr pressure,
cu cooldown day, ld last raid day, rd raids, ls raiders lost, ac}}, raids [the raid structs], town_days {town: [launch days]}, burnt [{town, plot, day}], hist (last 20
results), log (decision ring, 50), stats, under {town: raid id}, alarm {town: true}}`. Fix-up: banners are Sim agents again (module `sim` returns their
actions; a lost action is started again from the raid's clock). Town flags `under_raid` and `reinforce_until` are in module `towns`.

## Events (docs/systems/events.md)
Emits `raid_warned {raid_id, town_id, eta_min}`, `raid_started {raid_id, town_id}` (the siege begins), `raid_resolved {raid_id, town_id, outcome, casualties {raiders,
defenders, civilians}, damage {plots, burnt, ruined, loot}}`, `town_alarm_changed {town_id, active}`. Consumes `zone_kill`, `econ_caravan_ambushed`
(the lost cargo goes to the nearest bandit source within 150 tiles of the ambush).

## Console
`raid <source> <town> [ratio]` (a source id or its camp, e.g. `camp_01`; ignores the pacing rules; `ratio` fixes r), `raid list`, `raid resolve <id>`, `raid log [n]`,
`raid auto [on|off]`, `threat list [type]`. `simrun <days>` metrics: raids launched / resolved / sacked, deaths, most raids at once, most raids on one town in
20 days, raids before day 5.

## Budget (unmeasured)
Coarse hook: one loop over the active raids (<= 3) every 10 game minutes. Daily hook: 42 sources, one hash roll each; a launch scores every town in range
(<= 35 x one pass over the town's residents). `raid_resolve`: one pass over the town's people and plots (<= 0.5 ms for 100 residents, to be measured: `raid log` prints
nothing about time yet; F3 stats come with Part B). No per-frame cost.

## Debt (Part A)
`TODO(step-53)` Part B: bodies, gates, evacuation, the hero's part, director, pins, toasts, art; `TODO(step-59)` real monster pressure (the stub rises 1.5 a day);
`TODO(step-54)` burnt plots crumble after a day until fire exists; `TODO(step-75)` crusades; militia are not counted among the defenders (no such class yet);
the wound to defenders is a flat 20 % of health; essential people in a town are only downed; the chronicle line for stolen caravan cargo has text but no caller.
Unverified in game: everything (compile, 9 `raid.*` selftests, `raid <source> <town>` + `time warp`, `simrun 100` metrics, save and load mid-march).

## Part B: detailed raids, evacuation, the hero, the director
**Detailed raid** (`scr_raid_detail`, 4 Hz inside `raid_update`, called from obj_game Step). When a raid is at the gate (`siege`) and the hero is within
`raids.detail.near_tiles` (70) of it, up to 30 raiders (`raids.detail_cap`; the leader role first, then the biggest group) get bodies 5-10 tiles outside the gate
(`actor_create` + `spawn_apply_level`, the Step 21 monster brain, home = the gate, no leash, no fear of their own); the rest are reserves that step forward when
a body dies. States: **breach** (the gate holds 2 / 8 / 14 seconds for no wall / palisade / stone: gates are openings with posts, not doors, so this is the
stand-in for gate or wall HP) -> **fight** (they march on the first three target plots, the same plots the abstract table would hit, and fight whatever they meet:
guards, adventurers, the hero) -> **loot** (20 s, only if morale holds) -> **retreat** (the AI's own RETURN to a point 30 tiles away; 25 s) -> resolution.
Morale breaks at 50 % of the raiders down or the leader dead (`raids.morale`); a raid that runs 240 s is sent home (never a soft lock).
**One tally**: `R.n` (alive, bodies + reserves) and `R.comp[i].n` per role. A body's death lowers both (`actor_died`), whoever killed it; the bodies are only
pictures of it. Leaving (the hero 80 tiles away for 8 s) destroys the bodies, keeps the counts exactly and restarts a 10-minute abstract siege; coming back
makes new bodies from the counts. Defenders who die during a detailed siege (`npc_died`) are counted (`R.dd`, civilians `R.cd`); the abstract table later kills only
what is still owed, so a raid never kills the same people twice. A fought raid is judged by `raid_observed_ratio` = r x raiders left / defenders left (0.2-2.5):
wiped out is repelled, every defender down is sacked; the dead stay dead (they died for real) and only plots, civilians, loot and the rest follow the row.
**Evacuation** (`raid_evac_begin` at the alarm, `raid_evac_end` at the all-clear): non-combat residents (not guards, not adventurer-class) are queued (12 a frame)
to restart their action; Step 46 asks `raid_evac_activity` for every decision: guards `patrol` (gate and patrol posts), the first `max(shelter capacity, 25 % of the town)`
non-combat people (by id) `evacuate` (new activity, place `shelter`: a standing plot whose type has room for more than one household, drawn by serial; they are
indoors there), the rest `shelter` at home; adventurers follow `protect_town` (threat 1 at the alarm). 10 game minutes after the all-clear everyone is restarted
(`raid_evac_stat`, console `raid evac`, reads how many are safe). Walls count archers and mages x1.3 in the defence.
**The hero** (`raid__hero_part`): kills of raiders by the hero or a minion are credited (`R.hk`); at the end 1 or more kills = a town deed of +4 +2 a kill (cap 20), the
town's gratitude, and with 3 kills and a repelled / narrow result a prosperity bonus (+8 over 20 days). Hitting a guard or adventurer of the town during the siege
sides with the raiders (`R.sided`): Step 52 makes it a crime on its own (assault, guards turn hostile), the Outlaws standing rises by 10 and the hero gets 10 % of the loot
in crowns (unless they also killed 3 raiders). **Limit:** raiders do not stop attacking the hero when it sides with them (no alliance mechanism exists yet).
**Director** (`scr_raid_director`, `events.json`, balance `director.*`): tension 0-100, +6 a day, starts at 30; on a day it is 60 or more one event may fire:
candidates are the rows the tension can pay, off cooldown (per town / road / region, or the event as a whole), eligible (season, weather, tier), allowed by the pacing
gaps (major events 2 days apart world-wide, 6 in a region) whose handler finds a target; drawn by weight (hash of the day; raids x World Aggression). The decision with its
reasons goes to the log (`director log`, ring of 50). Handlers (`raid_director_register(effect, pick, apply)`): `raid` (a ready source and a target town the caps allow, then
`raid_start`), `ambush` (a road, preferably near an outlaw camp: `econ_route_danger_mod(road, x3, 3 days)`), `plague` (2-4 % of a town's residents die, cause `plague`,
prosperity -(6 + 2 per death) over 14 days, pin 6 days), `blood_moon` (all monster pressure +15, `raid_bloodmoon()` is true until 06:00, world event), `migration`
(pressure +15 in a region, pin 5 days), `festival` and `market_fair` (Step 46's `festival` / `market_day` schedule variants for that town for a day through
`raid_director_flag`, plus `festival_demand` through Step 50), `caravan` (`econ_trade_spawn` on a road into the town). Weights (raid 7, ambush 2, plague 0.8, blood moon 1,
migration 1.5, festival 2.5, market fair 2.5, caravan 3) were tuned with `raid_check.py --director`: 27 events and 9-10 raids per 100 days, a third of the events raids.
The Part A daily roll is off (`raids.auto` false); the director's raids go through the same `raid_start` and caps.
**UI**: toasts (`raid.toast.*`: "Raiders sighted near Mournvale - ETA 6 h", the alarm, the result, event alerts; a toast needs a running game), the minimap and world-map
pins through `hud_marker_register("threats", raid_markers)` (registered once the minimap exists): raids (red; the alarm bell once the alarm rings, where the raiders are now,
the gate during the siege), plague (green), festival and market fair (gold), caravan (blue), ambush and migration (red) with their text, until they expire. The alarm sound
is `TODO(step-78)`. Art: six 10x10 icons in the `ui` set (`map_raid`, `map_plague`, `map_festival`, `map_caravan`, `map_bloodmoon`, `map_alarm`), contact sheet `tools/out/threat_icons.png`, reviewed once.
**Budget**: the detailed state machine runs only while a raid is at the gate and the hero is within 80 tiles (<= 30 bodies + guards, inside the Active cap); the director
is one daily hook and one hourly hook (<= 1 ms: 8 rows, at most 42 sources scored when the raid row is a candidate); the marker provider allocates a few structs per query.
**Console** (Part B): `raid now <id>` (the raiders reach the gate), `raid evac [town]`, `director`, `director fire <event> [target]`, `director log [n]`.
**Events** (Part B): `director_event_started` / `director_event_ended {event_id, type}`; consumes `actor_died`, `actor_killed`, `npc_died`, `actor_damaged`.
**Save**: module `threats` gained `dir` (tension, cooldowns, last major day, region days, running events, decision log, counters). Bodies are transient: a load puts
a detailed raid back to the abstract siege with its counts. `raid.*` selftests (17): data, table bands, defence, score, composition, ratio and times, ready, caps,
save round trip, events data, director rules, director pace (100 days with stand-in events), observed ratio, evacuation roles, tallies, markers, director save.
**Differences / debt (Part B)**: no physical gates (breach time instead); raiders stay hostile to a hero who sides with them; the march is now shown (see Visible march; before, they appeared at the
gate; the banner is a record); raiders are not Step 47 parties but individual monsters with the raid's errand; shelters use plot types with room for more than one household
(the capacity number of `plot_types.json`); `bandit_ambush` is only a danger modifier (no on-screen ambush: `TODO(step-53)` a later pass); the alarm has no sound (`TODO(step-78)`); the
chronicle line for caravan loot has no caller; Step 58 registers `safehouse_raid` through `raid_director_register`. Unverified in game: everything in this part.

## Visible march (2026-12-11, owner request)
While a raid is marching and the hero is within `raids.march.view_tiles` (56) of the banner, up to `raids.march.cap` (12) raiders get real bodies and walk the
road behind the banner, two abreast (`raid__march_tick` in `scr_raid_detail`, 4 Hz, new targets once a second via `ai_investigate` to a point `lead_px` ahead of
each slot on the banner's own route). They are the same raiders as the tally: a killed marcher counts (`comp[].n`, `n`), the rest stay abstract (`raid__pend_sync`).
Raiders are hostile and attack the hero on sight. When the hero is away for `dwell_s` they vanish without touching the counts (`raid__march_clear`); at the gate
the ones on the road take up the siege (`raid__detail_begin` adopts `R.bodies`). Scouts' 6-12 h window is now usually longer than the march, so the sighting
comes at launch. Unverified in game (KI-058): bodies appear and follow the banner, stop-go walking, pathing on the road, adoption at the gate.

## Alarm and townspeople (2026-12-11, owner feedback)
The alarm now rings `raids.alarm_min` (60) game minutes before the arrival (or at 24 tiles, whichever is earlier). From then on the raid override in
`npc_life_think` beats every schedule, festival, market and sleep: non-combat residents go to a shelter plot or home, guards **and adventurer residents** patrol.
`npc__brain_idle` no longer stops walking people when the hero is near: they stop and turn only while a dialogue is open (before: anyone within 48 px stopped
and faced the hero, workers and sitters too). Unverified in game (KI-058).

## Raider behaviour (2026-12-12, owner feedback)
- Morale breaks only when `raids.morale` (50 %) of the raiders are down; a dead leader alone no longer sends them away.
- A retreat is seen: they run 70 tiles back along the road (initiates off, so they do not turn round) and their bodies are removed only once out of sight
  (80 % of `raids.march.view_tiles`), after the retreat time at the earliest, 3 x at the latest.
- A marching raid that has lost half of its raiders turns back the same way (`raid__turn_back`), then ends as `called_off` (`raid_call_off`): no siege, no damage.
- Raiders in a fight look again every 0.25 s (`raid__retarget`, at most one switch per 1.5 s): they take the nearest enemy when it is 30 % closer than the
  current one, or whoever just hurt them if that one is not more than 1.5 x as far. Before, they kept the first target to the end.
- Bandits keep the species' own nerve (they flee once when badly hurt or outnumbered; undead never): `raid__arm` no longer forces `fearless`.
Unverified in game (KI-058).
