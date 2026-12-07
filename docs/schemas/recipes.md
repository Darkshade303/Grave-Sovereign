# Schema: recipes.json and stations.json

**Owner:** Step 34 · **Read by:** `craft_init` (`scr_craft_recipes`) · **Checked by:** `tools/validate_data.py` (`recipes`, `stations`) · Format `{"schema": 1, "rows": [...]}`.

## recipes.json
| Field | Req | Rule |
|---|---|---|
| `id` | yes | unique snake_case |
| `category` | yes | medicine, armor, potion, tool, bone, food (recipe book filter, part B) |
| `station` | yes | `{type, min_tier 1..3}` |
| `skill` | no | `{id, min_level}`; leave out for no skill. `min_level` is the "recipe level" in the XP and quality maths |
| `inputs` | yes | `[{item, count}]` or `[{tag, count}]` |
| `outputs` | yes | `[{item, count, quality: bool}]`; the first output names the recipe |
| `byproducts` | yes | `[{item, count, chance 0..1}]` (may be empty) |
| `time_min` | yes | game minutes per unit at tier-1 speed |
| `xp` | yes | skill XP per unit before the level-difference factor |
| `unlock` | yes | `{type: start}`, `{type: tome}` (an item with `learn_recipe` must exist), `{type: skill, skill, level}`, `{type: flag, flag}`, `{type: quest}` |
| `quality` | no | `{base, sd}` overrides for this recipe |
| `tags` | no | free |

## stations.json
`id`, `tiers` (3 speed factors), `queue` (jobs), `tray` (slots), `repair`, `salvage` (bool), `sprite` (art key), `furniture` (building prop names that act as this station), `width` (tiles it blocks sideways). Text: `craft.station.<id>`.

## station_places.json
`id`, `type` (station), `tier` (1..3), `map_id`, `tile_x`, `tile_y`.

## balance.json `skills` and `craft`
`skills`: `curve {base, exp}`, `overrides.<skill> {base, exp}`, `max_level`, `ids`, `xp_diff {flat, trivial_at, min, per_harder, max}`.
`craft`: `reach_px`, `hostile_px`, `campfire_min`, `torch_min`, `fire_light_px`, `torch_light_px`, `bulk_max`, `quality {base, per_skill, per_tier, tool_max, sd, poor_below, fine, superior, masterwork}`, `repair {unit_frac, skill_div, units_per_full, skill.<material>}`, `salvage {time_min, value_cap_frac, essence, essence_chance.<rarity>, tier_ilvl[], units.<rarity>, materials.<material>[]}`.
