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
| `effects` | `[{stat, op: add or mul, base_min, base_max, per_ilvl}]` |

Value = `lerp(base_min, base_max, u) + per_ilvl * (ilvl - 1)`, rounded to the stat's step (whole stats 1, rates 0.1, fractions 0.01). The stored roll is before quality; quality multiplies it when the effect is read.

Magnitudes are a first pass: `TODO(step-33)` rebalances them by stat budget.
