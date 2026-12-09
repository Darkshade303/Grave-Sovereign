# Economy simulation and caravans (Step 50)

Status: **Part A written, not compiled or played** (check_all ALL OK, lint 0 errors; `tools/econ_check.py` passes).
Part B (routes, merchants, caravans, requests, tariffs, trade score, inspector page) is **not started**.

Scripts: `scr_econ_sim` (Economy), `scr_econ_dev` (Debug: console + 8 `econ.*` selftests). `scr_econ_currency` is Step 35's
crowns API (same `econ_` prefix). Data: `goods.json`, `econ_production.json`, `econ_events.json` (docs/schemas/econ.md), balance `econ.*`.
Python mirror of the daily model: `tools/econ_check.py` (in `check_all` as `econ-model`). Keep both in step.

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
   (`jobs` weights, e.g. laborers count 0.5 on farms). Inputs limit throughput; only the first output stops at max, other
   outputs are added up to their own max. A `fallback` tier (mill: hand grinding at 0.75, up to 2 grain per person) works without plots.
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
feedback (hard clamps, ratio cap); joint-product stall (only the first output stops production); cold-start spikes (warm-up).
Double counting: a hero trade moves stock once (`shop_transaction`); NPC purchases are not stock moves yet (Part B).

## Public API
Prices and stock: `econ_price(town, good)`, `econ_stock`, `econ_limits`, `econ_history`, `econ_shortages`, `econ_sdm(town, item_def)`,
`econ_region_index`, `econ_good_of_item`, `econ_tag(item_def)`, `econ_good_index`, `econ_good(i)`, `econ_scarcity(r)`, `econ_price_step`.
Writers for activities and crafters (Steps 66-70): `econ_output_add(town, good, units, [source])`, `econ_consume(town, good, units, [source])`.
Events: `econ_event_start(type, town, good, [factor], [days])`, `econ_blocked`. Money: `econ_ledger_post`, `econ_ledger_totals`,
`econ_money_supply`, `econ_cpi_now`, `econ_loot_gold_mult`, `econ_sink_rate`. Shops: `econ_shop_regen(shop_def)`. Dev: `econ_ensure`, `econ_stock_set`, `econ_sim_hash`.

## Changes to Step 35 code
- `shop_price_factors` (scr_shop_data): `region = economy.region_index x econ_sdm(shop_town, item)`.
- `shop_state` budget regeneration: `econ_shop_regen` replaces the flat 20 % of base (trade income share, <= 10 % of the maximum per day,
  >= a quarter of that cap; shops without a town get the cap). Selftest `shop.budget` now expects 100 (was 80).
- `shop_repair_cost` x `econ_sink_rate()`. `loot__gold` (scr_loot_world) x `econ_loot_gold_mult()`. `npc_life__tax` posts the stub tax as a faucet.

## Events
Emits `econ_day_summary {town_id, trade_score (0 until part B), shortages[]}`, `econ_shortage_started/ended {town_id, good}`,
`econ_price_crash {town_id, good, mult}`. Consumes `shop_transaction`, `currency_changed`. `workplace_staffed`, `npc_died`,
`town_tier_changed` are not subscribed: the daily context counts living residents and standing plots directly (the answer is the same
and is order-independent during catch-up).

## Save
Module `economy` v1, order 140 (after `towns`, `npcs`): good ids, per town stock / mult / use / short / events / history / crash days,
CPI ring, guard state, ledger. Derived limits are rebuilt on load.

## Budget (unmeasured)
Daily hook: 6 towns per call; target <= 2 ms for 35 x 18. Warm-up once: 35 x 15 town-days, sliced.

## Console
`econ ensure`, `econ town <id>`, `econ price <good>`, `econ stock <town> <good> <n>`, `econ event <type> <town> <good>`, `econ ledger`,
`econ simulate <days>` (simrun alias; metrics: econ cpi, econ money supply, econ goods in shortage, econ unfed %, econ price extreme).

## Differences from the step text
- Staffing = headcount by job (not `workplace_staffed` minutes); see Events.
- Background trade ("trickle", balance `econ.trickle`) stands in for caravans so `econ simulate` with caravans off keeps non-food
  prices in range. Part B switches it off. It is free (no ledger entry).
- Shops do not yet restock from the town stockpile (only hero sales/purchases move stock). TODO(step-50 B).
- Not built (Part B): routes, price memory, merchants, caravans, ambushes, requests, tariffs, trade score, player looting, inspector page.

## Debt
TODO(step-50 B) everything under "Not built"; TODO(step-51) real taxes replace the stub tax; TODO(step-53) blockade / bandit hooks;
`goods.json` has no item for grain, tools, luxuries, relics (weapons / armour map by item type); the economy was tuned against ASSUMED
staffing (0.85 of an even roster) because rosters are drawn at run time: verify with `econ simulate 200`.
