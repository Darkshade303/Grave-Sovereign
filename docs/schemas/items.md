# Schema: items.json and rarities.json

**Owner:** Step 30 · **Read by:** `item_init` (`scr_items_defs`) · **Checked by:** `tools/validate_data.py` (`items`, `rarities`) · Format `{"schema": 1, "rows": [...]}`.

## items.json
| Field | Req | Rule |
|---|---|---|
| `id` | yes | unique snake_case |
| `type` | yes | weapon, armor, accessory, tool, consumable, material, ingredient, food, quest, key, trophy, tome, soul_vessel, bag |
| `subtype` | yes | free id per type (weapon: equals `weapon.kind`) |
| `slot` | gear | main_hand, off_hand, head, chest, legs, boots, gloves, cloak, amulet, ring, soul_vessel, bag; `""` = not worn |
| `ilvl` | yes | 1..100 |
| `rarity` | yes | default rarity id |
| `icon` | yes | name only; the art key is `icons/item/<icon>` |
| `unique` | no | fixed name, no affixes, `stack_max` 1 |
| `aliases` | no | old ids that now mean this item |
| `req` | no | `{level, might, vigor, agility, intellect, willpower, command}`, each 1..100 |
| `stats` | no | `[{stat, op: add or mul, value}]` (stat = attribute or `stats.defs` id) |
| `tags` | no | flammable, metal, bone, cloth, leather, herb, undead, junk, damage types |
| `stack_max` | yes | 1..999; 1 for weapon, armor, accessory, tool, bag, soul_vessel, unique |
| `value` | yes | base crowns |
| `dur_max` | yes | 0 = indestructible |
| `weapon` | weapons | `{kind, hands 1|2, damage_min, damage_max, damage_type, speed (per s), reach (px), attack_ref}` |
| `armor` | armour | `{class: cloth|leather|mail|plate, armor, resists: {type: value}}` |
| `legion_capacity` | soul_vessel | 1..100 |
| `bag_slots` | bag | 1..60 |
| `teaches` | no | `{spell}` |
| `use` | no | `{effects[], cooldown_group, cooldown, consume}` |

`use.effects[]`: `restore_hp|restore_mana|restore_stamina {amount}`, `apply_status {status, duration}`, `add_souls {amount}`, `learn_spell {spell}`, `learn_recipe {recipe}`, `toggle_light`. Nothing runs them yet (Step 31; `learn_recipe` / `toggle_light` Step 34).

Text: `item.<id>.name`, `item.<id>.flavor` in `text/en.json`.

## rarities.json
| Field | Rule |
|---|---|
| `id` | common, uncommon, rare, epic, legendary, relic (all required) |
| `order` | 0..5, no gaps |
| `color` | ART_BIBLE ramp name |
| `hex` | `#rrggbb` used for text |
| `frame` | art key `ui/rarity/<id>` |
| `affix_count` | `{min, max}` |
| `value_mult` | price factor |

Text: `rarity.<id>`.

## balance.json `items`
`level_req_offset` (5), `max_ilvl` (100), `default_stream` ("loot"), `quality.<poor|normal|fine|superior|masterwork>` = `{stat, value, weight}` (weight only for rolled quality).
