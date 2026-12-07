# `loot_tables.json`, `chests.json`, `containers.json`

All use `{"schema": 1, "rows": [...]}`.

## loot_tables
`id`, `rolls {min,max}`, `entries[]`, `guaranteed[]?`, `ilvl {source: monster|zone|fixed, offset, min, max}`, `rarity_cap`, `rarity_weights?`, `pity {key}?`, `delivery: ground|corpse`, `conditions?`.

Entry: exactly one of `item`, `table`, `gold {min,max}`, `nothing`; plus `weight`, `count {min,max}?`, `rarity {min,max,force}?`, `once_per_world?`, `conditions?`. Nesting depth <= 4, no cycles. A nested pool uses the outer table's rarity rules and pity.

`conditions`: `level {min,max}`, `zones`, `biomes`, `time`, `seasons`, `weather`, `rank`, `credit`, `damage_types`, `tags_any`, `tags_all`.

Names: `mon_<def_id>`, `chest_t<tier>`.

## chests
`id`, `tier?`, `kind: chest|breakable`, `table`, `hp?`, `sprite` (art key prefix), `lock {type: none|key, key}?`.

## containers
`id`, `def` (chests id), `map_id`, `tile_x`, `tile_y`, `level`, `table?`, `key?`.
