# Town prosperity, growth and guards (Step 51)

Status: **written 2026-12-10, `check_all` ALL OK, lint 0 errors, not compiled or played** (`KI-053`).

Scripts (IDE folder in brackets): `scr_town_pros` (Society: the model, taxes, donations, save module `prosperity`),
`scr_town_build` (Society: queue, builders, decline, recovery), `scr_town_guards` (Society: guards, population),
`scr_town_pros_ui` (UI: the Town page), `scr_town_pros_dev` (Debug: console, 13 `pros.*` selftests).
Changed: `scr_town` (`town_reconcile_staged`, `town_apply_tier`, `town_set_points` drops the queue), `scr_chron_ui`
(notice board with two tabs), `scr_econ_sim` (`econ_day_summary.trade_value`), `scr_econ_trade` (`econ_request_post`),
`scr_npc_life` (`town_pros_note_wage`), `scr_sim_inspect` (prosperity heatmap), `tools/art/sets/ui.py` (4 icons).
Data: balance `prosperity.*` (below), text `pros.*` and `chron.town.*` in `en.json`. Save module `prosperity` v1 (order 150).

## The day (Sim hook `town_pros`, order 400, 4 towns per call, towns in id order)
1. **Inputs**, each -1 .. +1, smoothed with a 7-day EMA (first day = the raw value):
   trade = (`econ_trade_score` - 50) / 50 (weight 3.0) · food = days of food (food + meat + fish + half grain) per living person:
   under 1 day -1, 0 at half the 8-day target, +1 at the target (2.5) · safety = half guard coverage (guards / `guard_posts`) +
   half violent incidents in 14 days (`npc_died`, 4 or more = -1) (2.0) · buildings = standing share of the tier's plots
   (damaged / under construction count half): 75 % = 0, full = +1 (1.5) · quests = (requests filled + quests completed in the
   town in the last 7 days) / 3, 0 .. 1 (1.0). A quest counts for the town the hero stands in when it completes.
2. **Delta** = sum of weight x EMA, clamped to +6 / -8 (organic); plus timed modifiers and the Step 48 death penalty
   (`town_prosperity_penalty` x `deaths_weight` 0.15, subtracted); total clamped to +25 / -40. Points are a float, kept between
   0 and the top of the town's `max_tier` band. The total goes into a 30-day ring (`town_pros_trend(id, [days])`).
3. **Tier** with hysteresis (`town_pros_next_tier`, pure): up at the next tier's minimum; down only below the current minimum
   minus max(30, 10 %); never twice within 7 days; one tier per change. Up: `town_apply_tier(T, tier, staged = true)`
   (targets move, builders raise the plots) and the armoury bill; down: every plot is reconciled at once (out-of-tier plots
   vanish, higher chain levels drop). Emits `town_tier_changed`, one Chronicle line.
4. **Taxes** replace the Step 46 stub (`schedule.stub_tax_per_npc_day` is now 0): income tax 8 % x (wages paid + trade value of the
   day) split evenly over living residents, plus a purse levy of 25 % of whatever a resident holds above 10 days of their wage.
   Each pays at most what they hold: a transfer, no ledger entry. Empire towns (`holy_empire`) remit 10 % of the treasury above
   30 days of expenses every 30 days (ledger sink `remit`).
5. Construction / decline (`town_build_day`), guards (`town_guard_day`), population (`town_pop_day`), Chronicle (tier change,
   famine, captain; one line per town per day), event `town_prosperity_changed {town_id, points, trend}`.

## Modifiers
`town_mod_add(town_id, tag, amount, days, [decay])`: `amount` points in total over `days`; decay 0 = even, 1 = the daily rate falls
linearly to nothing (the sum is still `amount`). `town_mod_list`, `town_mod_rate`. Steps 48 and 52-55 call it. A collapse adds
-60 over 10 days. Console: `town mod halvern boom 400 20` = +20 a day for 20 days.

## Construction (`scr_town_build`)
- Queue entry (saved): plot, kind `build` | `repair` | `rebuild`, chain level, size class, builder-days needed and done, paid, stage,
  priority, crew, stalled good. `town_build_scan(T)` adds an entry for every plot of the tier that is missing, below its chain
  level, damaged (repair, only while the town does not decline) or ruined (rebuild, same). Run at a tier-up and every day.
- Size: area under 36 tiles = S, under 80 = M, else L; builder-days = 1 / 2 / 4 days x 3 (a repair is a quarter, at least 1).
- Work: Sim hour hook (order 410), 07:00-17:00, 10 hourly ticks a day. Builders = living residents with job `builder`; none = a hired
  crew of 2 (paid 4 crowns a day each, ledger sink `builders`). Sites in priority order (repair first, then food, homes,
  workplaces, civic, decoration; nearest to the centre first), at most 4 builders on a site, one site each.
- Materials, drawn from the stockpile a little each working hour and paid at market price as drawn (a town's stock cap, about 2.5 x 10 days of demand, is below an M or L site's need; all-or-nothing stalled most sites in the first `simrun 100`); a site works once everything is in: S 10 timber; M 24 timber + 3 ingots; L 50 timber + 8 ingots (repair x 0.25),
  taken from the Step 50 stockpile at market price from the treasury (ledger sink `construction`). Missing goods: the site stalls
  (`stalled` = the good), the crew moves to another site and `econ_request_post(town, good, gap)` opens a Step 50 request. "crowns"
  = the treasury cannot pay, "economy" = no stockpile yet.
- Stages by progress: foundation (0 %), building 1 / 2 / 3 (25 / 50 / 75 %), built (100 %): Step 43 plot states. Each change is a
  `town_set_plot` (re-bake obeys Step 8's limit). Events `town_construction_started/finished {town_id, plot_id}`.

## Decline and recovery
Declining = 7-day trend below -1.5 (ends above -1.0): event `town_decline_started` / `_ended`. While it lasts, one non-pinned built
plot (picked by a hash of town and day, no dice) becomes `damaged` every 3 days and `ruined` after 10 unrepaired days; workplaces
below 50 % staffing are listed as closed (`town_workplace_closed`, `S.closed`); repair and rebuild entries pause and no settlers
arrive. When it ends the builders repair damaged plots first, then rebuild ruins by priority. Burnt plots stay (Step 54).

## Guards (`scr_town_guards`)
- Range per tier (all guard jobs counted): 2 / 4-6 / 11-17 / 28-46 / 50-60 (balance `prosperity.guard.range`; design section 10: 2,
  4-6, 10-16 + captain, 24-40 + knights, 50+). Count = lerp(min, max, progress in the tier), limited so that the wage bill stays within
  40 % of the 7-day tax income, never under the minimum, no growth beyond the current count while the treasury holds less than 10
  days of guard wages.
- Mix (`town_guard_mix`): one captain from tier 3; paladins 15 % (tier 4) / 10 % (tier 5); battle mages 10 % (tier 5); the rest guards.
- Recruits (up to max(2, deficit / 3) a day): residents without a caravan, named people excluded. Plain guards: Knights, then Rogues,
  then Rangers (tier 1-2: anyone with Might 8 or more), the jobless first, then the higher level; captain = highest-level Knight;
  paladin = Knight or Cleric of level 20+; battle mage = Mage of level 20+. The old work place opens a Step 48 vacancy. No candidate:
  a newcomer is hired at the gate (`town_life__settler`).
- Desertion: wages unpaid for 5 days (`town_pros_note_wage` from Step 46's pay), or above the tier maximum (a third of the surplus a
  day): lowest loyalty first (`town_guard_loyalty`: loyal +25, protective / honest / diligent / brave +8, greedy / cowardly /
  thieving / lazy / ambitious -12), then the newest. They move to the nearest town with room, else leave the world.
- Gear: `npc_equipment` follows the live town tier, so the new set is automatic; the treasury pays an armoury bill on tier-up
  (`gear_cost` per guard: 0 / 25 / 60 / 140 / 300, ledger sink `armoury`).

## Population
`npc_pop_target` (unchanged) is the target. One settler a day (`town_life__settler`, a random resident) while living people are under it,
a bed is free and the town does not decline; one emigrant a day while above target x 1.1 + 1: generic, nameless, not a guard, not on a
caravan, the jobless first, lowest level first. Emigrants move to the nearest town under its target (no death, no morale hit, no
vacancy), else leave the world. This is separate from Step 48's `settlers_per_week`.

## Notice board and console
Notice board (`chron_ui_news_screen`): tabs Notices / Town. The Town page (`town_pros_ui_lines`, same data as `town info` through
`town_pros_info`): tier and a bar to the next minimum, trend arrow, 3 strengths and 3 weaknesses, people, guards, treasury, open
requests, sites, stall, decline, and a donate button (100 crowns: +2 points, half rate after 10 points a day, 20 a day at most;
the crowns go to the treasury). Console: `town info`, `town mod`, `town build`, `town finish`, `town tick <id> [days]`, `guards`,
and `prosperity <id> <points>` (instant preview, drops the queue). Sim inspector mode 4 ("Prosperity") colours each town red to
green by its 7-day trend.

## Events
Emits `town_tier_changed` (live), `town_prosperity_changed {town_id, points, trend}`, `town_construction_started` /
`town_construction_finished {town_id, plot_id}`, `town_guard_recruited` / `town_guard_deserted {town_id, npc_id}`,
`town_decline_started` / `town_decline_ended {town_id}`. Consumes `econ_day_summary` (new field `trade_value`),
`econ_request_fulfilled`, `npc_died`, `quest_completed`, `town_collapsing`. `workplace_staffed`, `town_plot_changed` and
`clock_day_changed` are not subscribed (the Sim day hook is the clock; staffing is counted from the residents).

## Save
Module `prosperity` v1, order 150 (after `towns`, `npcs`, `town_life`): per town the input EMAs, last raw inputs, organic and total
delta, 30-day ring, modifiers, last tier-change day, incident / quest / request days, income and spend averages, build queue, damage
clocks, decline flag, unpaid guards, donation day, closed workplaces, guard range and target, captain, last day. Step 43's `towns` module
is unchanged (points are now a float). Older saves load with empty prosperity state: the first day fills it.

## Budget (unmeasured)
Daily hook: 4 towns per call, target <= 2 ms for 35 towns (`F3` shows `prosperity: x ms/day (max)`); hourly tick: towns with a queue
only; no per-frame cost. Sim inspector heatmap: 35 rects when open.

## Differences from the step text
- Separate save module `prosperity` instead of bumping `towns` (as Step 48 did): no migration or fixture needed.
- Builders are counted and given sites, but their bodies do not walk to the site (`town_build_site_of` says where; `TODO(step-51)`).
- Shop closure is not wired: shops are tied to a town, not to a plot, so `town_workplace_closed` / the closed list is the hook.
- A purse levy (25 % above 10 wage-days) is added to the 8 % income tax: wages are about 2.4 crowns a person a day and 8 % of that
  cannot refill the treasury that pays them. Set `prosperity.levy.rate` to 0 for the spec's tax alone (treasuries will then drain).
- Guard ranges count captains and elites inside the totals (design text: "10-16 + captain" is 11-17 here).
- Icons: coin and shield already existed in the Step 17 kit; only trend up / down / flat and wheat were drawn.
- The step's "pop_target" is Step 44's `npc_pop_target` (the same lerp); recruits above the target are allowed for guards.

## Debt
`TODO(step-51)` builder bodies do not walk to sites; shops do not close; the money loop (tax + levy vs wages) and the healthy-town
pace (+1.5 .. +3 a day, hamlet 80 -> tier 2 in 40-80 days) are tuned by estimate, not measured: run `simrun 100`;
`TODO(step-52)` crime and reputation inputs (modifiers `town_mod_add`); ~~`TODO(step-53)` raids call `town_mod_add`~~ done in Step 53 A (`raid` modifier, `reinforce_until` flag read by `town_guard_day`) and the guards
fight; `TODO(step-54)` fire ruins use the repair / rebuild pipeline (burnt plots are skipped now); ~~`TODO(step-56)` guild halls~~ done in Step 56 B (plot chain outpost T2 -> branch T3, `guild_hq` for the HQ town; construction priority 3).

## Lumberyard, forestry and working people (Steps 51b, 51c)
- **Only wooded towns cut timber.** `towns.json` `wood` = trees (oak, pine, birch, willow) within 60 tiles of the town in the baked
  world; `>= 100` gives the specialisation `forestry`. Five towns have it: `village_thornwood_1`, `village_brookfen_1`,
  `village_hollow_forest_1`, `village_gloamwood_1`, `hamlet_hollow_forest_1`. Only they get a `lumberyard` and a `grove` plot, and
  only they have woodcutters and foresters (job flag `needs_place`: a resident takes the job only where a work place for it exists).
  Every other town imports timber by caravan (the `wood` row makes nothing without a yard) and has something else to trade:
  a town with no specialisation got one (`frostmarch`, `void_reach` mining, `bonefields` relics).
- **Yard:** open, fenced, no roof (8 x 5): two log piles (the yard store, `storage` anchors), two axe stumps (work tiles), tool
  rack, crate, gate. Slots woodcutter x2 + forester. `wood` row: 6 timber a day per yard at 2.5 workers, +50 % with `forestry`.
- **Trees** (`scr_town_forest`, save module `forest`, balance `forestry.*`): wild trees (counted x2) and managed trees. A planted
  tree is a sapling, young after 112 days, mature after 224 (2 years). Only mature trees are felled, managed first, then wild ones
  down to 25 % of the wild stock (which regrows 2 % a year). The economy cannot make more timber than the trees allow
  (`econ_cap_set`), and every day's `timber_made` fells that many trees' worth (6 timber a tree).
- **Planting plan:** the town fells `demand` trees a day (28-day average). To cut as many every season it needs
  `demand x 224 / 0.85` trees growing; foresters plant `demand / 0.85 x ratio` a day, ratio = wanted / growing (0.5 .. 2), at most
  6 a forester and day, nothing above 900 growing. So the trees cut next season were planted two years before.
- **Grove** (painted plot 10 x 7): shows the managed trees: sapling (tall grass), young (bush), mature (oak, birch, pine), stump
  (felled in the last 28 days). The picture is derived (no world changes, nothing journaled); the town recompiles when it changes (at most weekly).
  Wild trees are not removed from the world (their count only goes down in the forest state).
- **Walking** (`npc_life_work_walk`, near bodies only, nav paths at 60 % speed): a woodcutter chops 6 beats at the stump (axe), lifts a
  log (carried log layer), walks to the log pile, sets it down, walks back; a forester walks to a free cell of the grove, plants
  (kneels 3 beats) and walks back; a builder walks to the open site and hammers. Failure: after 3 failed searches or 6 re-searches
  the body is placed at the goal (never stuck). Far bodies do not exist: the Sim and the economy do the work.
- **Tool:** `wardrobe.json jobs.<job>.hand` (`main_hand_axe`) replaces the class's hand item (`npc_look_for`, Python twin `dress_person`).
- **Saves:** `prosperity` stores each town's plot count (`np`); a changed plan drops the construction queue and damage (WARN).
- Console: `forest <id>` (trees, plan, limit), `forest age <id> <days>` (see the trees grow).
- Not done: felling world trees (the object layer is baked; felling would need journaled changes and regrowth in `world_delta`).

## Ore mines, fields and the granary (Step 51d)
- **Mines only under mountains.** `towns.json` `ore` = rock + cliff tiles within 50 tiles; `>= 800` gives `mining` (8 towns:
  `city_ironvein_mountains_1`, `city_stonemark_foothills_1`, `hamlet_void_reach_1`, `hamlet_wyrmspine_peaks_1`, `town_cinder_barrens_1`,
  `town_frostmarch_1`, `village_ironvein_mountains_1`, `village_stonemark_foothills_1`; `hamlet_frostmarch_1` lost its mine and farms).
  The miner job needs a mine (`needs_place`). Other towns import ore and ingots.
- **Mine** = open fenced quarry yard (8 x 5): two ore piles (the store), four rock faces (pick work tiles), tool rack, crate, gate.
  **Reserve** (`scr_town_mine`, save `mine`, balance `mining.*`): `ore x 40` units, never dug faster than 2 % of what is left a
  day (`econ_cap_set`), the day's `ore_made` comes out of it, prospecting adds 1 % of the first reserve a year. Console `mine <id>`.
  Miners walk like woodcutters: pick swing at the face, lift an ore basket, carry it to the pile, set down, walk back.
- **Fields** (`scr_town_farm`, nothing saved): every field has its own 112-day year shifted by 0..14 days: 0-6 sown, 7-55 grain
  grows (short, then tall grass), 56-70 ripe (golden), 71-90 harvested (rows fall from the left), 91-111 stubble. The picture
  is derived (town recompile when it changes, at most weekly). The economy's `farm` row follows the same calendar (season
  multipliers 0.6 / 1.0 / 1.9 / 0.5: little in spring, most in autumn).
- **Farmers** (scythe) work by the stage: sow, weed, look, cut, turn the stubble; in the harvest each trip ends with a sheaf carried to the
  **granary** (open yard, haystacks, 33 of 35 towns; the grain store) and set down. **The miller** mills 6 beats inside, goes
  out of the door, walks to the granary, lifts a sack, carries it back and is put at the stones again. Same nav walking and
  fallbacks as the yards. The grain itself is the economy's (daily); the granary does not hold a separate count.
- Art: layers `main_hand_pickaxe`, `off_hand_ore`, `main_hand_scythe`, `off_hand_sheaf`, `off_hand_sack` (lazy NPC set); furniture
  `ore_pile`, `ore_seam` (props page). Selftests `pros.mine`, `pros.farm`.
- Not done: the granary does not show how full it is; the mill is entered by snapping (no door walking); seams and piles do not
  deplete visually; hamlets `hamlet_brookfen_1`, `hamlet_hollow_forest_1` have no granary (no room).

## Walking and felling, second pass (Step 51e)
- **Nobody is placed.** `npc_life_goto` only walks (nav legs; a leg that gets no closer counts as a failure; after 3 the body waits 2 s of game
  frames and searches again, logging `worker <id> finds no way to <tile>` once). The old "placed after 6 tries" and the far-body placement are gone. The
  miller no longer steps through the mill door by being placed: he mills at the door tile.
- **Woodcutters fell real trees.** From the yard (18 tiles, listed once a day nearest first, a hash picks among the 8 nearest, nobody
  else's tree) the woodcutter walks to the tile south of an oak, pine or birch, chops 6 beats (axe), the tree becomes `stump_1`
  (`map_set_object`, journaled like every world edit), lifts a log, carries it to the log pile, sets it down and walks back. With no tree
  within 18 tiles he chops the yard stump as before. Felled trees stay stumps (journal entries; no regrowth of wild trees: the
  foresters' grove is the renewable part). The visible felling is cosmetic: the timber and the tree count of the forest still come from the economy (`town_forest`).
- Console: `work <town> [fix]` shows each worker's needs, body, walk state and trips (`fix` refills needs).
- **Stumps and replanting (Step 51e):** the woodcutter chops (a swing every 0.7 s), the tree becomes `stump_1`, he digs the stump out when he lifts
  the log (the tile is empty again and goes on the town's `cleared` list, at most 80) and carries it to the pile. A forester takes the
  oldest cleared tile, kneels there and plants a sapling (`bush_1`, a journaled edit); the planted tree is followed in the `forest` save
  (`real`): young (`bush_2`) after 112 days, a tree of the forest (oak, birch, pine by tile hash) after 224. An edit waits while its
  chunk is not loaded; a tile that changed meanwhile is forgotten. With no cleared tile the forester plants in the grove as before.

### Walking further, helping to plant, planting away from buildings (Step 51e, third pass)
- **Search radius:** a woodcutter lists trees within 45 tiles of his yard, then 60, then 90 when the nearer ring holds fewer than 8; the list is
  made again when every tree on it has been claimed (at most every 15 game minutes).
- **No tree at all:** he helps to plant (`npc_life_plant_walk` with a state of his own) and looks for a tree again after each planting trip.
  The yard-stump routine is only the fallback of the old code path and is no longer reached.
- **Where saplings go** (`town_forest_plant_spot`, `town_forest__plantable`): first a tile a woodcutter cleared; every third trip a bed of
  the grove; otherwise open ground (grass, meadow, heath, forest floor, bare earth) 14-44 tiles from the yard, at least 10 tiles from every
  plot of the town (no trees in front of houses), nothing standing on or beside the tile, the south side walkable, no sapling next to it.
  A hash picks direction and distance (30 tries). Balance: `forestry.plant_gap` 10, `plant_min` 14, `plant_max` 44, `plant_cap` 150 real
  saplings per forest.
- **Stuck bodies:** `npc_life_goto` ends a walk after 1.5 s of not moving (logging `worker <id> is held at ...` once); nobody is placed.
