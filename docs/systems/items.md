# Items (Step 30)

One item language for inventory, loot, gear, crafting, shops and quests. No inventory, equipping, drops or prices yet.

Scripts (IDE folder Items): `scr_items_defs`, `scr_items_affix`, `scr_items_stack`, `scr_items_dev`, `scr_items_selftests`. Data: `items.json` (hand-made, 151) + generated `items_gear.json` (299), `affixes.json` (24 + 24; Step 33 magnitudes, see gear.md), `rarities.json` (6), balance `items`. Schemas: `docs/schemas/items.md`, `affixes.md`.

## ItemStack
`def_id, count, ilvl, rarity, quality, dur, affixes[] {id, rolls[]}, uid (0 = none), meta {}, missing (raw data of an unknown item)`.
Gear (weapon, armor, accessory, soul_vessel, bag) and uniques get a `uid` from `global.idgen`.

## API
| Function | Does |
|---|---|
| `item_init()` | registers the three data types |
| `item_def(id)`, `item_def_name(id)`, `item_resolve_id(id)` | row / base name / alias to current id |
| `item_is_gear(def)`, `item_rarity(id)`, `item_quality_ids()`, `item_quality_mult(q, "stat"|"value")` | lookups |
| `item_create(id, [count], [{ilvl, rarity, quality, stream}])` | new stack; affixes rolled; quality "roll" is weighted |
| `item_clone(s)`, `item_stack_max(s)`, `item_can_merge(a, b)`, `item_merge(dst, src)` (returns remainder), `item_split(s, n)` | stacking |
| `item_required_level(s)` | `max(req.level, ilvl - 5)`, 1..100 |
| `item_unit_value(s)`, `item_value(s)` | def x rarity x quality |
| `item_dur_set(s, v)`, `item_is_broken(s)` | durability clamp |
| `item_stat_effects(s)` | `[{stat, op, value, source}]`, quality applied (Step 31 feeds the stats system) |
| `item_name(s)`, `item_describe(s)` | name; tooltip lines `{kind, text}` |
| `item_serialize(s)`, `item_deserialize(o)` | save format below |
| `item_stream`, `item_roll_affixes(def, ilvl, rarity, [stream])`, `item_roll_quality`, `item_affix_value`, `item_affix_fits`, `item_stat_step`, `item_round_stat` | rolling |

Merge rule: same def, rarity, item level and quality (Step 34); no uid, no affixes, full durability.

## Save format (version 1)
<!-- Step 34: torches keep `meta.lit`, `meta.since`, `meta.burn`. -->
`{v, d, n, l, r, q, dur, u?, a?: [{i, r[]}], m?}`. Unknown def: kept raw as a "missing" stack (`[def_id]`, logged once, written back unchanged). Aliases remap; count / ilvl / durability clamp; unknown affixes are dropped with a log line. No save module yet (Steps 31 / 32).

## Console (DEBUG)
`give <id> [count] [rarity] [ilvl]` (fills the backpack since Step 31, see inventory.md), `iteminfo <id>`, `itemlist [type|tag]`, `itemroll <id> <ilvl> <rarity> <n> [seed]`, `itemgallery`. `reload data` reloads the three files.

## Art
`python tools\art\gen_item_icons.py` writes set `item_icons` (preload): 257 icons `icons/item/<template>_<material>`, six frames `ui/rarity/<id>`, shimmer `ui/rarity/legendary_shine` / `relic_shine`. Library `tools/art/items/`. Previews `tools/out/item_icons_sheet.png`, `item_rarity_frames.png`. Review pass 1 fixed: daggers looked like small swords, maces like lollipops, the scale like leaves, dark steel ore too faint. The shimmer is generated but nothing animates it yet (Step 31 UI).

## Differences from the step prompt
- Atlas files follow the project convention (`item_icons_atlas_0.png` + `item_icons_manifest.json`).
- Art keys have three parts (`icons/item/...`) because the asset runtime requires it.
- Six element damage stats `dmg_<type>_mult` were added (stat group `gear`, not on the Character screen) so "damage per type" affixes have a target. Combat reads them since Step 33.
- The old monster drop ids `slime_goo` and `old_bone` are now `slime_gel` and `bone_fragment` (aliases).

## Cost
Load once at boot. No per-frame work; the gallery only draws while open.
