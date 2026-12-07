# Inventory, equipment and stash (Step 31)

Scripts: `scr_inv_containers`, `scr_inv_equip`, `scr_inv_selftests` (Items), `scr_inv_screens` (UI), `scr_inv_dev` (Debug).
Data: balance `inventory`, `text/en_inv.json`, input `inventory`, `inv_menu` (X), `inv_split` (Z), `inv_fav` (F), `inv_sort` (G), `inv_compare` (V).

## Model
- `Container(cid, kind, capacity)`, `slots` of `ItemStack|undefined`: backpack, stashes (`stash:<place>`, 40), chests (Step 32).
- Equipment: 13 slots (`equip_slot_id(0..12)`). Backpack = `base_slots` + the bag's `bag_slots`, clamped 20..60. A bag change that would lose items is refused; otherwise they compact into free lower slots.
- Locked / favourite = `stack.meta.lock` / `.fav`. Locked: not dropped, not consumed by `inv_remove_*`, keeps its slot when sorting.
- Sort: favourites, type, rarity desc, item level desc, name.

## API
- Containers: `inv_backpack`, `inv_stash`, `inv_add` (remainder), `inv_give` (overflow to the ground), `inv_take_slot`, `inv_remove_def/_tag`, `inv_move`, `inv_split`, `inv_quick_move`, `inv_auto_stack`, `inv_sort`, `inv_drop`, `inv_flag_toggle`, `inv_count_def`, `inv_check`, `inv_version`.
- Equipment: `equip_get`, `equip_check`, `equip_requirement`, `equip_from`, `equip_unequip`, `equip_recompute`, `equip_preview`, `equip_compare_slot`, `equip_dev_bag`.
- Use: `inv_use`, `inv_use_def`, `inv_effect_register(type, fn(hero, effect, potency) -> bool)`.
- Operations return result codes ("" = done); player text is `inv.reason.<code>`.

## Rules
- Requirements use level and **invested** attributes only.
- Modifiers are rebuilt from state (`equip:gear`, one per stat and op over all slots, set bonuses and uniques included since Step 33) after every change, load and hero spawn. Broken gear gives nothing. `stats.max_mods` raised 64 -> 128 for this.
- Soul Vessel: `legion_bonus_set("equip:soul_vessel", "capacity", n)`. Tree system `soul_vessel` is registered.
- Use consumes one unit only when an effect did something. Cooldown: the item's `use.cooldown` (potions in the data: 8 s); `potion_cooldown_s` (1.0) only for a potion without one.
- Wear: main hand -1 per `weapon_hits_per_wear` (5) hits dealt (spells count); every worn armour piece -1 per `armor_hits_per_wear` (3) hits taken. Damage over time never wears.
- Hotbar entry `item:<def_id>` in the spellbook bar and loadouts (`spellbook` v3).
- Ground drops are a stub (`TODO(step-32)`): icon at the feet, "Pick up", saved.

## Events
`inv_changed` {container, slots} (one per container per operation), `equip_changed` {slot, old_def, new_def}, `item_used` {def_id, ok}, `item_dropped` {def_id, count, map_id, pos_x, pos_y}.

## Save
Module `inv` v1, order 155, after `stats` and `spellbook`: `{equip {slot: item}, bag [{i, s}], stashes {id: {cap, items}}, ground [{map, x, y, s}]}`. Fix-up registers the ground prompts and recomputes modifiers.

## Screen (I, pauses the game)
Paper-doll with hero preview and 6 stat rows (deltas for the hovered item) | backpack with 5 tabs, 8-column scrolling grid, Sort, 8 hotbar slots | stash (console `stash`). Mouse: drag, double-click = use / equip, Shift+click = quick move, right-click = menu, drag outside = drop. Keys / pad: accept picks up and drops, `inv_menu` opens the menu, Q / E (LB / RB) change tab.

## Console (DEBUG)
`give` (now fills the backpack), `take <id> [n]`, `clear_inv`, `bag <id>` / `bag slots <n>`, `stash [place]`, `wear <id|slot> <percent>`, `inv`, `invcheck`.

## Budget
Screen <= 1.0 ms per frame with 60 slots (**not measured**). Slot contents, text runs and tooltips are rebuilt only when `inv_version()`, the tab or compare changes; drawing and the hotbar provider allocate nothing. Without the screen: one hero check and the item cooldowns per frame.

## Selftests
`inv.stacking`, `inv.sort`, `inv.capacity`, `inv.overflow_ground`, `inv.equip_stats`, `inv.requirements`, `inv.two_hand_rings`, `inv.use`, `inv.save_roundtrip`, `inv.hotbar_item`, `inv.screen`.

## Debt
TODO(step-32) real world items and chests; TODO(step-33 part B) visible gear; TODO(step-34) `learn_recipe`, `toggle_light`, repair; TODO(step-35) prices in tooltips; TODO(step-42) Hollow Crypt stash.
