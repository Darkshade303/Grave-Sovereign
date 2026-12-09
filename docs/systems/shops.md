# Currency, shops and trading (Step 35)

Compiles and runs, 360/360 selftests (2026-12-07). Play checks are deferred until after Step 42.

Scripts: `scr_econ_currency`, `scr_shop_data`, `scr_shop_trade`, `scr_shop_ui` (Economy), `scr_shop_dev` (Debug: console + 10 selftests).
Data: `shops.json` (docs/schemas/shops.md), balance `economy`, `text/en_shop.json`, actor def `test_shopkeeper` (field `shop`).

## Currency
`econ_gold`, `econ_can_afford`, `econ_add(n, reason)`, `econ_spend(n, reason)` (all or nothing), `econ_set`, `econ_haggle_set(source, mult)`, `econ_haggle_mult` (clamped 0.8..1.2). Every change emits `currency_changed`. It replaces `spawn_purse` / `spawn_purse_gold_add` (removed). The HUD shows crowns under the clock and flashes green / red.

## Prices
`price = base x rarity x condition x region x prosperity x reputation x haggle`, base = value x (ilvl / def ilvl)^1.1.
- The shop charges `ceil(price)` per unit, at least 2 crowns (`economy.min_price`).
- It pays `floor(min(base x rarity x condition x 0.30 x region x accept, 0.6 x its own price))` per unit, at least 1 crown.
- `accept` = `buys.ratio` for the shop's trade, `buys.others_ratio` for the rest (0 = refused).
- Repair: `ceil(base x rarity x durability lost x 0.30 x reputation)`.

## Stock and budget
- Stock = every `always` entry + `picks` weighted draws; seeded by world seed, shop id and restock index on a private `loot`-named stream.
- Restock is lazy (on open), at most one refresh; each entry moves `restock_fraction` of the way to its target (rounded up). Buyback clears. Rares reroll every `reroll_days`.
- Budget = base + per_tier x tier; regenerates by `econ_shop_regen` per game day (Step 50: trade income share, at most 10% of the maximum; was 20% of base), applied when the shop is next looked at.

## API
`shop_open`, `shop_state`, `shop_lines`, `shop_restock`, `shop_buy_max`, `shop_buy`, `shop_sell_reason`, `shop_sell_max`, `shop_sell_quote`, `shop_sell`, `shop_buyback`, `shop_junk_plan`, `shop_junk_sell`, `shop_repair`, `shop_stash`, `shop_log_recent`, `shop_log_totals`, `ui_shop_open`. Operations return result codes ("" = done); text is `shop.reason.<code>`.

## Events
`currency_changed` {delta, total, reason}, `shop_opened` {shop}, `shop_restocked` {shop, index}, `shop_transaction` (the trade-log record).

## Save
`SAVE_VERSION` 2: a global migration moves `spawn.gold` into the new module `econ` (order 6). `shops` v1 (160), `trade_log` v1 (161).

## Screen (pauses the game)
Mode tabs Buy / Sell / Buyback (Q / E), category tabs, stock or buyback left, backpack right. Click an item, set the quantity (Shift = 10), press the button. Alt shows the price factors. Footer: crowns, shop budget bar, Sell junk, Repair, Storage.

## Console (DEBUG)
`crowns [show|add|set] [n]` (`gold`, `loot` still work), `shop <id>`, `shopbudget <id> <n>`, `restock <id>`, `tradelog [n]`, `pricecheck <def> [shop] [ilvl] [rarity] [quality]`, `spawn test_shopkeeper`.

## Differences from the step prompt
- Owner decision: every accepted item sells for at least 1 crown, and nothing costs less than 2 (so the 60% rule still holds).
- Shop data has two extra fields, `picks` (how many non-`always` entries appear) and `town` / `region` / `level`.
- "Sell junk" sells whole units only and stops at the shop's budget; a single manual sale takes what is left, as specified.
- Clock day events are not subscribed to: budgets and restocks compare day numbers when the shop is used.

## Budget
Opening a shop <= 2 ms (logged as `open <id> n ms`; 1.4-1.8 ms measured). The screen refreshes only after a change; `shop_update` walks the shopkeeper list (no allocation).

## Debt
TODO(step-43) real towns and tiers; TODO(step-44) trading skill; Step 50 A: the `region` term is now `region_index x econ_sdm(town, item)` (`shop_price_factors`), budget regen is `econ_shop_regen`, see economy.md; shops restocking from the town stockpile is TODO(step-50 B); TODO(step-52) reputation (0 now); TODO(step-58) `identify` / `black_market`; TODO(step-38) dialogue opens shops.
