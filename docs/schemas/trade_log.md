# Trade log (save module `trade_log` v1, Step 35)

Supply / demand data for Step 50. Nothing reads it yet.

`{seq, rings, agg}`
- `rings[shop_id]`: up to 500 records `{seq, day, shop, town, region, def, qty, unit_price, side}`.
- `side`: `buy` (the hero bought), `sell` (the hero sold), `buyback`. `unit_price` of a sale is crowns received / qty (fractional only when the shop ran out of crowns).
- `agg[town][def_id]`: day buckets `{d, bq, bv, sq, sv}` (units and crowns bought / sold), 60 days. `buyback` is not counted.

Read through `shop_log_recent(n)` and `shop_log_totals(town, def_id)` -> `{bought, sold, mean_price}`. Event `shop_transaction` carries each record.
