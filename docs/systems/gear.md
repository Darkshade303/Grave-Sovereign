# Gear (Step 33: data and visible equipment)

2026-12-07 (owner): the hero's hands show only equipped items (`gear_visual_bare_hands`). A new game wears balance `inventory.starting_equipment`; a chest visual with `keep_dye` keeps the robe chosen at creation.

Written without running GameMaker. Python checks pass; compile, selftests and play are unverified.

Scripts: `scr_gear_budget`, `scr_gear_effects` (Items), `scr_gear_dev` (Debug: console + 5 selftests).
Tools: `tools/items/{budget,gen_gear}.py`, `tools/gear_budget_report.py`. Data: [gear schema](../schemas/gear.md).

## Rules
- `tier = clamp(ceil(ilvl / 10), 1, 10)`. 299 generated items, ids `<material>_<template>`.
- Budget = `10 x ilvl^1.1 x R x slot share`; R = 1 / 1.15 / 1.35 / 1.6 / 2 / 2.5. A definition's numbers spend the Common budget; the rarity's extra is spent by affixes.
- Item level scaling: `(ilvl / ref)^1.1`, then quality. Percentage stats use `^0.2` because their price also rises with level.
- Hero primary hit: unarmed base `8 x (1 + 0.1 x (level - 1))`; with a weapon `unarmed / speed + weapon damage`. Weapon damage in tooltips is therefore a **bonus** ("+3-5"). Wands and bows shoot one bolt per press; staves, scythes, swords, daggers and maces keep the 3-swing combo with their own reach and speed.
- Soul Vessel capacity `round((1 + 0.15 x ilvl) x R)`; bags `clamp(6 + 4 x (tier - 1), 6, 40)`.
- Uniques drop at their own item level, once per world (`gear_uniques`, `gear_uniques_tNN`).
- Proc rolls use the `combat` stream and run one frame after their trigger. Cooldowns reset on load.

## API
`gear_budget`, `gear_stat_cost`, `item_scale`, `item_resolved_stats`, `item_resolved_weapon`, `item_legion_capacity`, `gear_collect`, `gear_set_of`, `gear_effect_register`, `equip_weapon_for`, `combat_hero_base`. Event `proc_triggered` {item, effect}.

## Console (DEBUG)
`gearbudget <def_id>`, `gearbudget <ilvl> <rarity> <slot>`, `sets`, `proc test <unique_id>`, `itemlist unique`, `lootsim gear_t03_armor 2000 25`, `lootdrop gear_uniques_t05`.

## Cost
Recompute only on equipment change. Per frame: one loop over the live procs (<= 0.1 ms target with 10, **not measured**).

## Visible equipment (part B)
- Each drawn item has `visual` {layer, style, tint_primary, tint_secondary, tint_accent}; the rig layer is `<layer>_<style>`. Generated gear gets it from `gear_tables.json` `visual` (by tier); hand-made items carry it in `items.json`.
- Chest replaces the base robe (`outfit_<class>_<light|medium|ornate>` + `_trim`; tiers 1-3 / 4-7 / 8-10). Legs, boots, gloves recolour `outfit_gear_legs` / `_feet` / `_hands`. A chest above Common takes its rarity colour as trim. Head, cloak, main and off hand replace the base layer; a worn two-hander empties the off hand. Rings, amulet, vessel and bag are never drawn.
- `anim.layers` / `anim.tints` on an actor stay the base look (what is saved). `gear_visual_apply` builds the drawn look from base + gear: on `equip_recompute` for the hero, at spawn for actor defs with `equipment`. Unequipped = base look, so a bare hero still shows the starting staff and book.
- Two-handers stand in the right hand; the grip reaches to the left hand in poses where the hands are close (attacks, casts). Facing away, swings hide the weapon behind the body (as the bone staff already did).
- Cost: nothing per frame beyond one flag test; a gear change allocates one look. A dressed actor draws about 12 layers (60 actors = about 720 sprite parts; **not measured**).
- Art: `python tools\art\gen_hero.py` (about 100 s) builds hero + gear; previews `tools/out/gear_visual_matrix.png`, `tools/out/previews/gear/`. Coverage: `python tools\art\gear_visual_report.py`.
- API: `gear_visual_loadout`, `gear_visual_compose`, `gear_visual_apply`. Console `dress <actor_def> [set]`, `dress hero <set>` (ignores level requirements).

## Calibration (estimate from `gear_budget_report.py`; not measured in play)
Full Uncommon set (dagger, grimoire, mail / leather mix, jewellery) over an ungeared hero.

| ilvl | 5 | 10 | 20 | 30 | 40 | 50 | 60 | 70 | 80 | 90 | 100 |
|---|---|---|---|---|---|---|---|---|---|---|---|
| damage | +17% | +26% | +37% | +43% | +47% | +49% | +52% | +54% | +55% | +57% | +58% |
| toughness | +8% | +13% | +22% | +34% | +42% | +49% | +57% | +64% | +71% | +78% | +85% |

The 40-60% target holds for damage from about level 25 and for toughness from about 40 to 65. Reason: armour grows as `ilvl^1.1` while the design's mitigation `100 / (100 + armour)` has a fixed 100. Making that 100 grow with level would flatten the curve; it is a change to the design formula, so it was not made (Step 80 balance pass).

## Differences from the step prompt
- Two-handed weapons get 36% of the budget (they leave the off hand empty).
- Wand template id is `scepter` (`<material>_rod` is a fishing rod) and staves are `stave` (`bone_staff` is the starter item).
- 9 hand-made items were replaced by generated ones with the same id (iron dagger / sword / mace, steel sword, leather cap / jerkin / leggings / boots / gloves); the other hand-made gear was re-priced to the budget, so its numbers are much smaller than before.
- Swords, maces, bows and shields stop at tier 6; cloaks exist once per tier.
- Set pieces are ordinary catalogue items; set bonuses are not budget-checked.
- Swords, maces, bows and shields have no tier 7-10 looks because they have no items there.

## Sets
| Set | Pieces |
|---|---|
| Gravewalker | rag_hood, rag_robe, rag_wraps, leather_breeches, leather_slippers |
| Boneweaver | bone_hood, bone_robe, bone_wraps, bone_slippers, bone_shroud |
| Lich's Regalia | voidglass_hood, voidglass_robe, voidglass_wraps, voidglass_slippers, voidglass_shroud |
| Inquisitor | darksteel_helm, darksteel_cuirass, darksteel_gauntlets, darksteel_sabatons, darksteel_mace |
| Knight | iron_sword, steel_helm, steel_cuirass, steel_greaves, steel_gauntlets |
| Militia | rag_cap, rag_jerkin, rag_sword, rag_shield |
| Watchman | leather_cap, leather_jerkin, leather_sword, leather_shield |
| Town Guard | iron_coif, iron_hauberk, iron_mace, iron_shield |
| City Guard | steel_coif, steel_hauberk, steel_sword, steel_shield |
| Royal Guard | bone_coif, bone_hauberk, bone_sword, bone_shield |

## Uniques
| ilvl | Name (id) | Slot | Stat | Proc |
|---|---|---|---|---|
| 10 | Hangman's Hood (`hangmans_hood`) | head | crit_mult 0.06 | 25% on_kill: heal, 6s cooldown |
| 12 | The Widow's Needle (`widows_needle`) | main_hand | crit_chance 0.0681 | 20% on_hit: apply_status, 3s cooldown |
| 16 | Ring of the Thankless Dead (`ring_of_thankless_dead`) | ring | minion_dmg_mult 0.0206 | 20% on_kill: restore_mana, 8s cooldown |
| 18 | Mudwalkers (`mudwalkers`) | boots | move_speed 0.0158 | 20% on_hurt: restore_mana, 10s cooldown |
| 22 | Gravewarden's Stave (`gravewardens_stave`) | main_hand | minion_dmg_mult 0.1976 | 100% on_raise: heal, 8s cooldown |
| 28 | Ferryman's Leggings (`ferrymans_leggings`) | legs | status_resist 0.0576 | 10% on_hurt: heal, 15s cooldown |
| 34 | Book of Quiet Names (`book_of_quiet_names`) | off_hand | spell_xp_mult 0.0958 | 20% on_cast: restore_mana, 6s cooldown |
| 36 | Sexton's Grip (`sextons_grip`) | gloves | attack_speed_mult 0.0242 | 10% on_hit: apply_status, 4s cooldown |
| 40 | Collar of the Unburied (`collar_of_the_unburied`) | amulet | command 2.0246 | 50% on_raise: restore_mana, 10s cooldown |
| 45 | The Beggar King's Sack (`beggar_kings_sack`) | bag | luck 0.695 | 5% on_kill: grant_souls, 30s cooldown |
| 48 | The Last Harvest (`the_last_harvest`) | main_hand | soul_yield_mult 0.616 | 35% on_kill: damage_area, 4s cooldown |
| 55 | Heart of the Barrow (`heart_of_the_barrow`) | soul_vessel | minion_hp_mult 0.046 | 5% on_kill: grant_souls, 20s cooldown |
| 58 | The Penitent's Cuirass (`penitents_cuirass`) | chest | resist_holy 14.2182 | 12% on_hurt: apply_status, 12s cooldown |
| 62 | Cold Iron Band (`cold_iron_band`) | ring | dmg_frost_mult 0.027 | 8% on_hit: apply_status, 5s cooldown |
| 66 | Choir of Ash (`choir_of_ash`) | main_hand | dmg_necrotic_mult 0.1915 | 15% on_hit: apply_status, 5s cooldown |
| 72 | Shroud of the Ninth Bell (`shroud_of_the_ninth_bell`) | cloak | cooldown_mult -0.0239 | 10% on_cast: apply_status, 12s cooldown |
| 75 | Oathbreaker (`oathbreaker`) | main_hand | phys_dmg_mult 0.1572 | 12% on_hit: apply_status, 6s cooldown |
| 80 | The Hollow Psalter (`hollow_psalter`) | off_hand | minion_hp_mult 0.0569 | 15% on_hurt: apply_status, 10s cooldown |
| 88 | Wall of the Forsaken (`wall_of_the_forsaken`) | off_hand | knockback_resist 0.1159 | 15% on_hurt: damage_area, 8s cooldown |
| 100 | Crown of the Pale Sovereign (`pale_sovereigns_crown`) | head | legion_capacity 0.5945 | 15% on_kill: grant_souls, 5s cooldown |
