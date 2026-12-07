# Crafting (Step 34)

Written without running GameMaker: Python checks pass; compile, selftests and play are unverified.

Scripts: `scr_stats_skills` (Actors), `scr_craft_recipes`, `scr_craft_stations` (Items), `scr_craft_world` (Items), `scr_ui_craft` (UI), `scr_craft_dev` (Debug: console + 9 selftests).
Data: `recipes.json` (11), `stations.json` (6), `station_places.json` (5), art set `craft` (`tools/art/gen_craft.py`), balance `skills` / `craft`, `text/en_craft.json`. Schema: `docs/schemas/recipes.md`.

## Rules
- Inputs come from the backpack only. Automatic picking: cheapest first, never locked or favourite; a chosen item may be a favourite.
- Queue: inputs are taken when queued; cancel refunds the unfinished units. Jobs store game minutes. Units finish one by one; a full tray holds them. A scheduler timer announces a finished job.
- Quality is rolled when a unit finishes, on the `loot` stream, with the skill level at queue time. Stacks merge only with the same quality.
- XP is given when a unit finishes. Hero skills are stored under "hero".
- Repair: cheapest `material` items with the item's material tag (metal, leather, cloth, bone, wood); instant.
- Salvage: a 2-minute job at a workbench or anvil; value never above the crafting inputs, or half the item's value for uncraftable gear.

## API
`craft_recipe`, `craft_known`, `craft_learn`, `craft_flag_set`, `craft_plan`, `craft_max`, `craft_have`, `craft_check`, `craft_instant`, `craft_sources`, `craft_station_add/_get/_nearest/_speed`, `craft_queue`, `craft_sync`, `craft_collect`, `craft_cancel`, `craft_wait`, `craft_job_finish/_progress`, `craft_repair`, `craft_salvage`, `craft_salvage_info`; `stats_skill_level/_xp/_xp_next/_set/_add_xp`.

## Save
`skills` v1 (order 158), `craft` v1 (159): known recipes, stations with queues and trays. Timers are saved by `core_sched`.

## Events
`item_crafted` {recipe, outputs, quality, actor}, `recipe_learned` {recipe}, `skill_level_up` {skill, level, hero, actor_id}, `item_salvaged` {def_id, outputs}, `item_repaired` {def_id, units, dur}.

## Console (DEBUG)
`craft <recipe> [n] [-f]` (give n when using -f), `recipes [filter]`, `learnrecipe <id|all>`, `skill <id> <level>`, `station <type> [tier]`, `craftq`, `crafts`, `craftwait`, `craftcollect`, `craftcancel [job]`, `repair <def_id>`, `salvage <def_id> [yes]`, `craftsim <recipe> <skill> <n>`.

## Stations in the world
- Three sources: `station_places.json` (Mournvale: workbench, alchemy table, anvil, cooking fire, bone loom), building furniture (`stations.json` `furniture`: stoves are cooking fires, altars are enchanting altars) and the console / campfire.
- Record `key`: `d:<id>`, `b:<uid>:<cell>`, `p:<n>`. Idle `d:` and `b:` stations are not saved.
- E uses a station (verb "Craft"). Busy stations show a 4-frame overlay. Placed and data cooking fires are light sources.
- Free-standing stations are solid (`width` tiles in `stations.json`; `map_block_cell`, re-applied twice a second). A campfire or console station goes on a free tile next to the hero.
- Campfire kit: `place_station` effect, tier-1 cooking fire for `craft.campfire_min` (480) minutes; what is left in it drops on the ground.
- Torch: `toggle_light` effect (use it from the backpack or hotbar); burns `craft.torch_min` (720) minutes while lit, then is destroyed. Use effects now receive the item stack as a 4th argument.

## Screen
E at a station, or N for the recipe book (no crafting without a station). Tabs Recipes, Queue, Repair / Salvage. The recipe book pauses the game; at a station the game runs and the screen closes if the hero is hurt. Queue tab: one slot per item In progress (click = cancel and refund that item, 24 shown) and the Output tray (click = take). Crafting more of the last job's recipe joins that job, so the 5-job limit counts batches. Locked recipes show a silhouette and the unlock hint. The quality line is an estimate (logistic approximation).

## Differences from the step prompt
- "Roast meat" outputs the existing `cooked_meat`; the leather armour recipe makes the existing `leather_jerkin`.
- Added `herbal_salve` (tome) and `healing_draught` (Alchemy 15) so locked recipes exist.
- No flag system exists yet, so teachers call `craft_flag_set`.

## Debt
A building ruined while you stand on its map keeps its station until the next map change. The cooking fire light is not cast by building stoves. TODO(step-45) sim catch-up for "wait until done". TODO(step-35) crown repair, shop sources, and `leather_jerkin` is worth far more than its inputs. No crafting tools yet, so the tool bonus is 0.

## Budget
Per frame: one torch time check and a light move, plus drawing stations in view. Interactables and lights are rebuilt on map changes. Not measured.
