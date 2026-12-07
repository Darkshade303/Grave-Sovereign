# Schema: affixes.json

**Owner:** Step 30 · **Read by:** `item_init`, `scr_items_affix` · **Checked by:** `tools/validate_data.py` (`affixes`: at least 20 prefixes and 20 suffixes).

| Field | Rule |
|---|---|
| `id` | unique snake_case; text `affix.<id>` (suffix text includes "of ...") |
| `kind` | prefix or suffix |
| `group` | an item never gets two affixes of one group |
| `slots`, `types` | at least one of them; the item fits when its slot is in `slots` OR its type is in `types` |
| `ilvl_min`, `ilvl_max` | 1..100 |
| `weight` | pick weight |
| `rarity_min` | lowest rarity that can roll it |
| `tags` | optional |
| `effects` | `[{stat, op: add or mul, part (share of the affix budget), sign: 1 or -1}]` |

Value (Step 33) = `points x part x (1 +/- gear.affix_spread) / stat cost`, where `points` = the slot's Common budget x (R - 1) / affixes of the rarity. Rounded to the stat's step, never zero. The stored roll is before quality. Every `stat` needs a price in balance `gear.stat_cost` or `gear.ratio_cost`. See [gear.md](gear.md).
