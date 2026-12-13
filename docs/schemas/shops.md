# shops.json (Step 35)

`{"schema": 1, "rows": [shop]}`. Checked by `tools/validate_data.py` (`schema_shops`).

| Field | Type | Meaning |
|---|---|---|
| `id` | id | shop id |
| `name` | text key | screen title |
| `type` | string | general, blacksmith, alchemist, frontier_trader, guild (Step 56: `shop_rep` adds the guild discount as reputation) |
| `town_tier` | 1..5 | prosperity multiplier, rarity cap (1-2 uncommon, 3 rare, 4-5 epic), budget |
| `town`, `region` | string | trade log and stash id; world region (price index). Defaults `test_town`, `greymoor_marches` |
| `level` | number | level used for loot-table rolls (default 5) |
| `stock` | array | `{item \| table, min, max, weight, always}`; `table` rolls that loot table min..max times |
| `picks` | number | entries without `always` drawn by weight at each restock (default 0) |
| `restock_days`, `restock_fraction` | number | 3, 0.5 |
| `rares` | object | `{slots 0..2, pool (loot table), reroll_days 7}` |
| `gold_budget` | object | `{base, per_tier}` (defaults balance `economy.budget`) |
| `buys` | object | `{types[], tags[], ratio 1.0, others_ratio 0.5}`; empty lists = everything; ratio 0 = refused |
| `services` | array | `repair`, `storage` (work); `identify`, `black_market` (hooks) |
| `black_market` | bool | hook, Step 58 |
