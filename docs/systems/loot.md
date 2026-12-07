# Loot, drops, chests and world pickups (Step 32)

Written without running GameMaker. Python checks pass; compile, selftests and play are unverified.

Scripts: `scr_loot_tables`, `scr_loot_world`, `scr_loot_containers` (Items), `scr_loot_dev` (Debug: console + 7 selftests).
Data: `loot_tables.json`, `chests.json`, `containers.json` (placements), balance `loot`, `text/en_loot.json`.
`tools/items_loot_seed.py` rewrites `loot_tables.json` and `chests.json` (hand edits there are lost if it is run again).
Art: set `loot` (`tools/art/sets/loot.py`).

## Flow
- Kill: `combat__loot_hook` -> `loot_on_death` (monsters and animals, one roll). `ground` bursts items; `corpse` keeps them for the corpse "Loot" verb (hold 0.4 s). A vanished corpse drops leftover Rare+.
- Gold and stackables at or above the filter magnetise; gear, filtered items and your own drops need E.
- Chests: private stream from world seed + container id. The panel is the inventory screen (Shift+click takes one stack).
- Breakables: a hit registry, not actors; hero / minion swings and projectiles damage them.
- Doors: the interaction handler checks the key; a key is consumed only if its item row has `"consumed": true`.

## Save
`loot` v1 (order 156): filter, world items, corpse loot, pity, once-per-world. `loot_containers` v1 (157): changed placements and console containers. Step 31 ground stubs migrate in `loot__fixup`.

## Events
`loot_dropped` {table, source, count}, `item_picked_up` {def_id, count, source}, `container_opened` {cid}, `breakable_destroyed` {cid}.

## Console (DEBUG)
`lootsim <table> <n> [level] [luck]`, `lootdrop <table> [level]`, `chest <def> [here] [lock=<key>]`, `lootfilter <rarity>`, `lootclear`, `lootforce <rarity|off>`.

## Differences from the step prompt
- Placements are in `datafiles/data/containers.json`, not `design/world_overrides.json` (the game cannot read `design/`).
- Chest / breakable state has its own save module, not the world delta. Corpse loot is in `loot`, so `corpses` was not changed.
- No "Take all" button; no E prompt text beyond the item name.
- The feed shows "name x N", not "+N name".
- Chest opening is one frame (no 3-frame animation); no pickup sparkle.
- Pity is global per save, so a pity-forced rarity can depend on how many chests were opened before.
- `lootsim` prints counts and the longest dry streak, with no PASS / FAIL verdict and no 20,000-roll distribution selftest.

## Debt
- Killing-blow `damage_type` is not passed to the roll (conditions on it never match). Zone and biome are not filled in.
- Area spells without a projectile do not damage breakables. Breakables do not block movement.
- No loot filter UI (`TODO(step-79)`), sound (`TODO(step-78)`), skinning (`TODO(step-68)`), lockpicking (`TODO(step-58)`).
- Cost with 300 items is not measured (target 0.5 ms per frame).
