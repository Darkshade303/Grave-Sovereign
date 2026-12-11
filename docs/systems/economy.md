# Economy simulation and caravans (Step 50)

Status: **Part A compiled and run by the owner; the food shortages had one root cause, fixed 2026-12-10 (KI-049: see Production).
Part B written, not compiled or played** (check_all ALL OK, lint 0 errors, `tools/econ_trade_check.py` OK).

Scripts: `scr_econ_sim` (Economy: stockpiles, prices, ledger, save module), `scr_econ_trade` (Economy: road graph, danger,
memories, merchants, requests, tariffs, trade score, shop restock, Part B save data), `scr_econ_caravan` (Economy: caravan
lifecycle, crew, ambush, wagon Sim source), `scr_econ_inspect` (Debug: `econ inspect`), `scr_econ_dev` (Debug: console,
16 `econ.*` selftests). `scr_econ_currency` is Step 35's crowns API (same `econ_` prefix). Data: `goods.json`,
`econ_production.json`, `econ_events.json` (docs/schemas/econ.md), balance `econ.*`, actor def `caravan_wagon`.
Python: `tools/econ_check.py` (daily model, `econ-model`), `tools/econ_trade_check.py` (road graph and ambush odds,
`econ-trade`). Keep both in step with the GML.

## Design (Part A)
1. **Stock arrays.** Per town and good (goods.json order): `stock`, `mult` (smoothed scarcity), `use` (average daily draw),
   `short` (days below min), `pm` (the multiplier the world sees), a 30-day ring of `pm`. Limits are derived, never saved:
   `target = max(4, 10 days x max(planned demand, use))`, `min = 40 %`, `max = 250 %`.
2. **Price.** `price = base x region_index x pm`; `scarcity(r) = clamp(max(r,0.01)^-0.6, 0.5, 3.0)`; `mult` moves 10 % of the gap
   per day, never more than 30 % of itself; price events multiply it afterwards; the 0.5 / 3.0 clamps always hold. The ratio is
   capped at 250 % so the curve spans 0.58 (full) to 1.73 (40 %). A good the town neither makes nor uses has no price signal (1.0).
3. **Day (Sim hook `econ_day`, order 300, 6 towns per call):** spoilage -> production rows in file order -> consumption ->
   background trade -> use average, price, shortage events. Towns and goods iterate in id order; no RNG streams.
4. **Production.** Plot rows: `per_plot x standing plots x ratio x season x specialisation(+50 %) x event`, ratio = effective
   workers / (plots x worker_cap). Plotless rows use `per_pop` and `worker_share`. Workers are living residents by job
   (`jobs` weights, e.g. laborers count 0.5 on farms). Inputs limit throughput; a row runs while ANY of its outputs
   is below its max (a mine with full ore still digs for coal, a forge with full tools still makes armour) and every
   output is capped at its own max (KI-052; the earlier "main output stops the row" rule starved by-products). A `fallback` tier (mill: hand grinding at 0.75, up to 2 grain per person) works without plots.
   Homes have gardens (`garden` row) so towns without fields still eat. Burnt or ruined plots do not count.
5. **Consumption.** Food 1.0 per person split over food / fish / meat / grain by what the town can make; unmet food falls back
   through food, fish, meat, grain (x0.5). Other demand per `econ_production.json` `consume`. Spoilage value x 0.25 is a town loss
   (treasury sink "spoilage").
6. **Events.** Seeded per region and day (`rng_hash01(region, day, salt)`), p = 0.025: blight, drought (production), blockade
   (price x1.25, `econ_blocked`), festival_demand, rebuild_demand (demand). `econ_event_start` is the API for Steps 53 / 54.
7. **Ledger.** `econ_ledger_post(kind, account, amount)`: faucets `loot`, `quest`, `remains`, `stub_tax`, other hero reasons;
   sinks `repair_fee`, `spoilage`, `death`, `fast_travel`. Shop trades are transfers (not posted). Money supply = treasuries + purses.
8. **Inflation guard.** CPI = mean `pm` of the 8 basket goods over all towns, 30-day mean. Beyond +-25 % of the baseline (1.0) the guard
   moves `loot_gold_mult` (then `sink_rate`) 5 % a week until within 10 %, and writes a Chronicle line. Loot gold is trimmed at pickup
   (`loot__gold`), repair fees follow `sink_rate`.
9. **Start.** The first daily hook (or `econ ensure`) creates the stockpiles and runs `econ.warmup_days` (15) quiet days per town, then
   resets prices to 1.0. Before that `econ_sdm` returns 1 and shops price as before.

## Failure modes handled
Price oscillation (10 % smoothing, 30 % cap, use average slow 0.2); starvation (gardens, hand mill, food fallback chain); runaway
feedback (hard clamps, ratio cap); joint-product stall (a row stops only when every output is full); cold-start spikes (warm-up).
Double counting: a hero trade moves stock once (`shop_transaction`); NPC purchases are not stock moves yet (Part B).

## Public API (Part B)
Routes: `econ_route(a, b)`, `econ_route_by_key`, `econ_routes_of(town)`, `econ_route_keys`, `econ_route_danger(a, b)`,
`econ_route_danger_mod(edge, mult, days)`, `econ_town_point`, `econ_trade_eta`, `econ_road_route(params)`, `econ_trade_ensure_graph`.
Knowledge: `econ_trade_snapshot`, `econ_carrier_arrived(from, to, [snapshot])`, `econ_trade_memory`, `econ_price_known`, `econ_trade_noise`.
Rules: `econ_tariff(from, to, good)`, `econ_trade_allowed`, `econ_trade_plan(from, only_to, budget, cap, day, [force])`,
`econ_ambush_p(danger, g, t)`, `econ_threat_power(danger, level)`. Caravans: `econ_caravans`, `econ_caravan(id)`,
`econ_caravan_of(npc_id)`, `econ_caravan_pos`, `econ_caravan_state_name`, `econ_trade_spawn(from, to)`, `econ_crew_think`.
Requests and score: `econ_requests(town)`, `econ_trade_requests_town`, `econ_trade_on_sale`, `econ_trade_score(town)`,
`econ_trade_score_of`, `econ_trade_close_day`. Shops: `econ_shop_restock_take`. Log: `econ_trade_log`. Day: `econ_trade_day`.
Save: `econ_trade_save`, `econ_trade_load`, `econ_trade_fixup`, `econ_trade_hash`.

## Public API (Part A)
Prices and stock: `econ_price(town, good)`, `econ_stock`, `econ_limits`, `econ_history`, `econ_shortages`, `econ_sdm(town, item_def)`,
`econ_region_index`, `econ_good_of_item`, `econ_tag(item_def)`, `econ_good_index`, `econ_good(i)`, `econ_scarcity(r)`, `econ_price_step`.
Writers for activities and crafters (Steps 66-70): `econ_output_add(town, good, units, [source])`, `econ_consume(town, good, units, [source])`.
Events: `econ_event_start(type, town, good, [factor], [days])`, `econ_blocked`. Money: `econ_ledger_post`, `econ_ledger_totals`,
`econ_money_supply`, `econ_cpi_now`, `econ_loot_gold_mult`, `econ_sink_rate`. Shops: `econ_shop_regen(shop_def)`. Dev: `econ_ensure`, `econ_stock_set`, `econ_sim_hash`.

## Design (Part B)
1. **Route graph.** From `world_meta.roads` (nodes, edges with tile polylines): per town a Dijkstra over the road graph in
   which another settlement is an end point, never a way through, gives its direct road neighbours (154 directed routes,
   1-9 per town). A route keeps every 6th tile (`econ.route.decimate`) as a pixel polyline, its length, `minutes` =
   `sim_eta_minutes(len, 32 px/s, road 1.25)` (<= 4 days), its zone level (mean middle of the region level bands under
   it) and outlaw-camp weight. No nav-graph dependency, so every run builds the same graph.
2. **Danger** (daily) = clamp(0.05 + 0.25 x camps (1 at the road, 0 at 120 tiles, cap 1.5) + 0.1 x level / 100 +
   pressure (0, TODO(step-59)), 0, 1) x modifiers (`econ_route_danger_mod`, Step 53). Tuned with the Python model:
   ~5.5 % of round trips lose cargo at default danger.
3. **Price memory** `mem[town][neighbour] = {d, p[], w[]}` (multipliers, units wanted), written only when a carrier
   arrives: a caravan (both ways), a courier (a town with a living courier sends to one neighbour a day),
   `econ_carrier_arrived` (Steps 48 / 57). Seeded once on the first trading day. Read with noise
   (5 % + 2 %/day of age) x (2u - 1), u = hash(town, neighbour, good, day).
4. **Merchants** (daily, towns in id order, after every town's update): a free master (`caravan.master_jobs`) and
   >= 2 free adventurer-class guards (`guard_jobs`), fewer than the tier's caravans out, the world under 40. Plan: per
   neighbour and good, unit profit = known price there - price here x (1 + tariff) - 8 % guard pay - danger x 0.5
   risk; margin = profit / (price here x (1 + tariff)) >= 15 %; source keeps its minimum; no more than the destination
   wants (or its request asks); wagons (40 units each, 1-4 by tier, `bulk`) filled best margin first within 20 % of
   the home treasury. The neighbour with the most profit wins.
5. **Caravan** `{id, home, from, dst, to, st, cargo [[good, qty, unit]], master, guards, wagons, wagon, t0, eta, due,
   leg, chk, nchk, next_chk, news, value, forced, hit}`. States loading (until the town's morning hour) -> travelling
   (`eta = t0 + minutes`) -> arrived (60 min: sell, requests, tariff, memories) -> returning (with a return cargo if it
   passes the margin rule) -> home (crew released, master rests 6 h). Coarse Sim hook every 10 min, order 300.
6. **Ambush** once per game day (or part) of a leg, at its middle: P = clamp(danger x (1 - g / (g + t)), 0, 0.5),
   g = guards' power (`npc_power_at`), t = danger x 40 x zone level; roll = hash(world seed, caravan, leg, check).
   Fight: `sim_fight_group(guards, t split into <= 8 bandits, seed, announce, "ambush")`; the master stays with the
   wagon (fights only without guards). Won = delivered; lost with a guard alive = 30-60 % of every line lost; every
   guard down = destroyed. Step 48 kills the fallen (cause `ambush`); survivors are wounded. A visible wagon defers its
   check (on-screen raids are Step 53).
7. **LOD.** The wagon is a Sim agent (source `caravan`, def `caravan_wagon`); wagon and crew carry one Sim action
   `econ_road {e, x0, y0, x1, y1, t0, t1}` positioned by the caravan's clock. Inside Near their bodies walk the road
   with `sim_walk_brain`; far away the same action gives the position. The caravan's own ETA is the truth, so watched and
   unwatched trips arrive at the same minute (a body that lags stops where it is).
8. **Requests:** a good below its minimum for a day posts `{good, qty = target - stock, reward, deadline + 10 days}`
   (<= 3 per town). Reward per unit = price x (1.25 + urgency x emptiness), emptiness = 1 - stock / minimum (0 at the
   minimum, 1 when empty), urgency `econ.request.urgency_food` 1.5 for food goods (an empty granary offers 2.75 x the
   price), `urgency_other` 0.25 for the rest; an open request's reward and quantity only rise while the store empties.
   Caravans fill them on arrival at the reward price (also home's own requests when a return load comes home); the
   hero fills them by selling to a shop there (the town pays the difference, currency reason `econ_request`). The
   caravan's master and guards get `econ.caravan.urgent_reward_share` (25 %) of what a request paid above the market
   price, from the paying town's treasury. Requests are public, so merchants plan with them. They lapse at the
   deadline or when the stock is back at its target.
8b. **Buying trips** (`econ.caravan.buy_trips`, KI-052): a town with nothing profitable to sell but open requests sends
   a caravan out empty (`econ_trade_buy_plan`) to the road neighbour that, by what it knows, has those goods cheapest
   (known multiplier <= 1, not wanted there; margin >= 15 % against the request's reward). The trip is worth it when
   the rewards for the planned load reach 40 crowns. Guards are paid 8 % of the planned purchase. At the destination
   the usual return plan buys from the real stock (a return load needs no minimum value: the wagon is already there).
   Crews are only adventurers free for hire (class mode `adventurer`) under a master-job NPC: a town without them sends
   no caravan, buying or selling (owner decision 2026-12-10).
9. **Money** is a transfer everywhere (no ledger): the home treasury is the merchants' purse (cargo is taken out of its
   own stockpile), guards are paid 8 % from it, the destination treasury pays for what arrives (minus the tariff it
   keeps), home pays the destination for a return cargo. The money supply only moves through Part A's faucets and sinks.
10. **Trade score** per town per day = clamp(100 x trade value / (population x 0.6), 0, 100), 7-day average, in
   `econ_day_summary` (value = deliveries in and out of the town).

## Failure modes handled (Part B)
Stuck caravans (time is the truth; metric `econ caravans past 2x ETA`); double counting (cargo leaves the source at
loading, enters the destination at arrival, never both); oscillation (15 % margin, wants and requests cap quantities,
one caravan per master, 6 h rest); runaway (cap 40, per-tier limits, budget share); starvation (requests pay 1.25 x, up to 2.75 x for an empty
food store; buying trips fetch them); crew loss (npc_died removes guards, a dead master abandons the caravan); death inside the
resolver (the caravan checks `dead` after the fight).

## Changes to Step 35 code
- `shop_price_factors` (scr_shop_data): `region = economy.region_index x econ_sdm(shop_town, item)`.
- `shop_state` budget regeneration: `econ_shop_regen` replaces the flat 20 % of base (trade income share, <= 10 % of the maximum per day,
  >= a quarter of that cap; shops without a town get the cap). Selftest `shop.budget` now expects 100 (was 80).
- `shop_repair_cost` x `econ_sink_rate()`. `loot__gold` (scr_loot_world) x `econ_loot_gold_mult()`. `npc_life__tax` posts the stub tax as a faucet.
- Part B: `shop_restock` (scr_shop_data) adds what `econ_shop_restock_take` allows: a quarter of a restock is the
  shopkeeper's own supply (`econ.shop.restock_free_frac`, so content shops never empty), the rest comes out of the town
  stockpile above its minimum and the shop pays the market price (budget -> treasury). Shops outside the economy (tests)
  restock as before.

## Changes to other systems (Part B)
- Step 45 Sim: `sim_walk_brain`, `sim__route_of`, `sim__leg_index` know the `econ_road` action; `sim__resume_abstract`
  and `sim__action_row` keep a `caravan` agent's action as it is; `sim_fight_group(..., cause)` puts `cause` in
  `sim_fight_resolved`.
- Step 48: `npc_death__on_fight` uses the payload's `cause` (default "fight").
- Step 46: `npc_life_think` asks `econ_crew_think` first.

## Events
Emits `econ_day_summary {town_id, trade_score, shortages[]}`, `econ_shortage_started/ended {town_id, good}`,
`econ_price_crash {town_id, good, mult}`; Part B: `econ_caravan_departed/arrived {caravan_id, from, to}`,
`econ_caravan_ambushed {caravan_id, pos, outcome delivered|partial|destroyed|looted, cargo_lost}`,
`econ_request_posted {town_id, good, qty, reward, deadline}`, `econ_request_fulfilled {town_id, good, qty, reward, by, done}`.
Consumes `shop_transaction`, `currency_changed`, `npc_died` (crew), `sim_fight_resolved` (through Step 48). `workplace_staffed`,
`town_tier_changed`, `clock_day_changed` are not subscribed: the daily context counts living residents and standing plots
directly, and the Sim's day hook is the clock (the answer is the same and order-independent during catch-up).

## Save
Module `economy` v2, order 140 (after `towns`, `npcs`; v1 files load, Part B starts empty): good ids, per town stock / mult /
use / short / events / history / crash days / trade value and 7-day score ring / clamp days, CPI ring, guard state, ledger,
money baseline, and `trade` {next id, caravans (goods by id), requests, price memories (by saved good index), danger
modifiers, masters' rest, counters}. Derived limits and the route graph are rebuilt on load; a fix-up registers the wagons
with the Sim again (their saved action comes back, else it is set from the caravan's clock).

## Budget (unmeasured)
Daily hook: 6 towns per call; target <= 2 ms for 35 x 18. Warm-up once: 35 x 15 town-days, sliced. Part B: the trading
day (danger, requests, couriers, plans for 35 towns x <= 9 roads x 18 goods) runs once at the end of the day hook, est.
< 2 ms; the caravan hook every 10 game minutes walks <= 40 caravans. The route graph is built once (35 Dijkstras over 83
road nodes, est. 50-100 ms on the VM, logged as `trade routes built in n ms`).

## Console
`econ ensure`, `econ town <id>`, `econ price <good>`, `econ stock <town> <good> <n>`, `econ event <type> <town> <good>`, `econ ledger`,
`econ report`, `econ simulate <days>` (simrun alias). Part B: `econ routes [town]`, `econ requests [town]`, `econ trades [n]`,
`econ caravans on|off`, `econ danger <from> <to> <mult> <days>`, `econ inspect`, `caravan list`, `caravan spawn <from> <to>`.
simrun metrics: econ cpi, cpi drift %, money supply, money drift %, goods in shortage, unfed %, price extreme, max days at a
clamp, caravans, trips done, ambush loss % of trips, caravans past 2x ETA, trades under the margin, requests posted / filled,
trade score avg.

## Differences from the step text
- Staffing = headcount by job (not `workplace_staffed` minutes); see Events.
- Background trade ("trickle", balance `econ.trickle`) stands in for caravans while `econ.caravan.enabled` is false
  (`econ caravans off` for the Part A check). It is free (no ledger entry).
- Supply check (KI-052, `tools/econ_check.py` World with trickle off): ore and coal are made in 5 towns only; the mine
  now gives 50 ore and 0.6 coal per ore (was 40 / 0.4: coal ran out before ore, the world could make ~25 tools a day
  for a demand of ~30). Now ~40 tools a day can be made, but only if caravans carry ore, coal or tools to the other
  towns. Potions are made in 15 towns at 14x the demand, so their shortage is a trade-volume problem. simrun counts
  town-days with no departure by reason (no crew / no profitable plan / caravan limit).
- Routes are the world's roads between direct road neighbours (the step's "<= 4 days" never binds: the longest leg is ~7 h).
- One ambush check per game day (or part) of a leg, deferred while the wagon is visible (on-screen raids: Step 53).
- The master does not fight while guards stand; "destroyed" = every guard down. Merchants' risk term = danger x 0.5.
- Requests also lapse when the stock is back at its target. The hero fills a request by selling to a shop in that town.
- Looting a caravan is an interact verb on the wagon (`loot`): goods with an item (goods.json `items[0]`) go to the bag;
  grain, tools, luxuries, relics, weapons and armour have no single item and stay on the wagon. Guards do not react.
- Shops keep a quarter of every restock as their own supply (see Changes to Step 35 code).
- The wagon has no art: it is a carter figure (actor def `caravan_wagon`).

## Debt
~~TODO(step-51) real taxes~~ done in Step 51 (`docs/systems/prosperity.md`; `econ_request_post`, `trade_value` added for it); TODO(step-52) looting a caravan is a crime, guards react; ~~TODO(step-53)~~
stolen cargo goes to the nearest bandit source (done in Step 53 A, `raid__on_caravan`); TODO(step-53 part B) on-screen ambushes, `econ_route_danger_mod` callers (`bandit_ambush`); TODO(step-57) requests become delivery quests; TODO(step-58)
black market for bones and relics; TODO(step-59) monster pressure in route danger; wagon art (placeholder carter);
crew needs are not served on the road (a trip is < 1 day); NPC purchases still do not move stock;
`goods.json` has no item for grain, tools, luxuries, relics (weapons / armour map by item type); the economy was tuned against ASSUMED
staffing (0.85 of an even roster) because rosters are drawn at run time: verify with `econ simulate 200`.
