# System: Prologue I, grudges, pelting (Step 40)

## Flow
New Game > creation (background) > `prologue_rebirth` > `prologue_cell` > `prologue_interrogation` > `prologue_sentence` > `prologue_march` > Mournvale road gate.
Each script ends by writing the next one into flag `prologue.stage`; `story_prologue_update` plays the stage whenever no scene runs, so skip, load and abort all recover. Each script has one checkpoint with an autosave near its start.

**The summoning** (owner request 2026-12-07, replaces the prompt's rebirth): `prologue_rebirth` = three cards, then the hall `halvern_hall`: Emperor Solanus VII, Empress Ysolde (new name), four mages around a circle, three advisers, the Testing Stone reads Necromancer, Vane takes you. You keep your own clothes there; the waking-up in the cell moved to `prologue_cell`. Circle and stone are sheet actors (art set `prologue`).

## Files
| Script | Contents |
|---|---|
| `scr_story_prologue` (Story) | start state, backgrounds / traits, examine spots, escort, prisoner look, shackled walk, skip / replay |
| `scr_story_prologue_ops` (Story) | the 13 scene ops + expression `talking()` |
| `scr_story_pelting` (Story) | throwers, pooled projectiles and splats, jeers |
| `scr_story_grudge` (Story) | Grudge List stub, save module `grudge` v1 |
| `scr_story_prologue_dev` (Debug) | console + 7 selftests |

Data: `cutscenes/prologue_*.json`, `dialogue/prologue_{tobin,examine}.json`, `backgrounds.json`, `grudges.json`, `text/en_prologue.json`, balance `prologue.*`, stats `dodge_cost_mult` / `cc_duration_mult`, maps `halvern_cells` / `halvern_streets`.
Builder: `python tools\worldgen\scenes\build_prologue.py` (maps and markers; the world itself was not regenerated). Art: `tools/art/rig/prologue.py` (in `gear_layers`), set `prologue`.

## Public API
`story_prologue_request|begin|play|skip_all|active|shackled|calm|backgrounds|apply_background|apply_mods|trait_of|examined`, `story_grudge_add|get|list|set_status|clear`, `story_pelt_add|throw|hit|jeer|clear|live|should_throw`.

## Rules
- Pelt: `ceil(1.5% max HP)`, never below 25%. A thrower needs the hero in range AND 56 px walked since its last throw.
- **Combat change:** `combat_deal` clamps a hit when the snapshot's new field `floor_frac` > 0 (`combat_nonlethal_amount`).
- Stun / fear duration is multiplied by `cc_duration_mult` in `combat_status_apply`.
- No monsters spawn while a beat plays. Travel lock `prologue` holds until Step 41.

## Changes to earlier systems
`cut_op_register` takes `extra`; `cut_resuming`, `cut_view_cam_release`; `world_maps_set_return`; `inv_strip`; `nav_map_leaving`; `gear_visual_apply` calls `story_prologue_look`; Talk works in a scene's free part; bark bubbles age during scenes; `ui_menu_new_game` takes a background; default hero name is "Nameless"; `outfit_shackles` also draws on idle / walk / hurt.

## Differences from the step prompt
- No cost-0 Bone Shard root exists (Step 28 removed it), so there is nothing to revoke; the hotbar is cleared.
- The walk to the east gate is scripted: the escort marches you (owner decision 2026-12-07; the prompt had the player walk).
- Bucket = cauldron prop, brazier = candle stand (no new structure art). The night camp has no post prop (caption only).
- Citizens reuse the creator outfits.
- The name field still accepts digits (only the creator's existing rules).
- Starting clothes are removed; TODO(step-41): the hero keeps rags until the escape gives clothes.

## Budget
Pelting <= 0.15 ms/frame (12 throwers, 24 live). Not measured. F3 scope `prologue`.
