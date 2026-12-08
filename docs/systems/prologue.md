# System: Prologue I, grudges, pelting (Step 40)

## Flow
New Game > creation (background) > `prologue_rebirth` > `prologue_cell` > `prologue_interrogation` > `prologue_sentence` > `prologue_march` > Mournvale road gate > `prologue_gauntlet` > `prologue_gallows` > `prologue_raid` > `prologue_escape` > `prologue_awakening` > `prologue.complete`.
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
- No monsters spawn while a beat plays. Travel lock `prologue` holds until `prologue.complete`.

## Changes to earlier systems
`cut_op_register` takes `extra`; `cut_resuming`, `cut_view_cam_release`; `world_maps_set_return`; `inv_strip`; `nav_map_leaving`; `gear_visual_apply` calls `story_prologue_look`; Talk works in a scene's free part; bark bubbles age during scenes; `ui_menu_new_game` takes a background; default hero name is "Nameless"; `outfit_shackles` also draws on idle / walk / hurt.

## Differences from the step prompt
- No cost-0 Bone Shard root exists (Step 28 removed it), so there is nothing to revoke; the hotbar is cleared.
- The walk to the east gate is scripted: the escort marches you (owner decision 2026-12-07; the prompt had the player walk).
- Bucket = cauldron prop, brazier = candle stand (no new structure art). The night camp has no post prop (caption only).
- Citizens reuse the creator outfits.
- The name field still accepts digits (only the creator's existing rules).
- Starting clothes are removed; the rags show until `prologue.complete`, then the creator outfit is drawn again.

## Budget
Pelting <= 0.15 ms/frame (12 throwers, 24 live). Not measured. F3 scope `prologue`.

## Step 41 part A: Mournvale
- **Village:** `python tools\worldgen\scenesuild_mournvale.py` writes the Mournvale block of `design/world_overrides.json` (17 buildings incl. new `butcher_shop` / `bakery`, 84-tile street, fields, Gallows Hill with the 7x5 platform, `gallows_frame`, `headsman_block`) and replaces the generator's 8 buildings there (`structures_remove`). Then `generate.py`, `make_map_art.py`, `build_prologue.py` (markers). Buildings have source `scene:mournvale` (Part B burns these).
- **Gauntlet** (`prologue_gauntlet`): 40 actors (Haldane, 6 guards, 8 militia, 20 throwers, 3 named, 1 who turns away). First rock before the crowd starts. Vegetable 2%, rock 3% of max HP, floor 25%, one hit per 0.6 s. HUD shows only the bar, labelled "Dignity". Named hits: grudge at once, 2x zoom, shake, `damage_dealt` counted.
- **Gallows** (`prologue_gallows`): speech, kneel, checkpoint `cp_gallows`, Marek's raised blade held, heartbeat hook, grey wash, `slowmo` 0.5 for 2 s (whole sim steps skipped, DT constant), flaming arrow, fade, toast.
- **Recovery:** `march_done` without `complete` and no stage set restarts the owed scene (`story_prologue__owed`).
- **New script:** `scr_story_gauntlet` (Story): ops, slow motion, grey wash, arrow. New art: hood layer, `fx/fire_arrow/*`, two outdoor props.

### Differences from the step prompt
- The walk is scripted (same owner decision as Step 40), so there is no lane steering.
- Militia use `guard_t1` / `guard_t2`; Marek is the broad build, not a scaled-up sprite.

## Step 41 part B: raid, escape, awakening
- **Raid** (`prologue_raid`): 6 archers, 10 raiders (monster ids) against 4 `raid_guard` + 8 `raid_militia` (all under scene control; `story_raid_fight` walks each to the nearest enemy and swings, because the monster brain paced instead of fighting). Bandits rush two clashes in the open square (nothing solid in x 358..381, y 1621..1627); a blow takes about a third of the victim's health, so bodies pile up. No villagers in the raid. A cutthroat strikes Haldane, who falls beside the block and drops the key (`raid_strike`, `key_drop`). Bystanders and the shackled hero are put on side `wildlife` so raiders leave them alone.
- **Fire** (`scr_story_raid`): <= 12 roofs, 120 smoke/ember pool, 20 fire arrows; visual only. Derived from stage + flag `prologue.mournvale_burned`; buildings converge to burnt (or back to intact on a replay) one per frame.
- **Shackles:** hold Haldane's key at your side (1 s) or the axe in the stump (2 s); both call `story_raid_free` (dagger, 2 bandages, bandage on slot 5).
- **Escape** (`prologue_escape`): prompts equip, move, dodge, attack (`scr_story_tutorial`, key cap from `input.json`), then leave the village by any side (`village_left()`): `spawn_ahead` puts a `wounded_guard` in your way ("Stop, you demon!", 40 % HP, hits for 8 % of your health). The body stays and you keep control (no fade); checkpoints `cp_escape_start` / `cp_tutorial_done`.
- **Awakening** (`prologue_awakening`): run to the cairn; Maera's whisper, `cp_awaken`, dawn, vow, `prologue.complete`. No pursuers and no free spell (owner's choices): at level 2 the player picks, with one bonus skill point once (`prologue.first_choice_points`, flag `prologue.first_choice`) so a branch node plus its spell is affordable.
- **Death:** the scene rewinds to its checkpoint (60 % health, mana full via `cutscene_retry`).
- **Console:** `prologue play raid|escape|awakening`, `raid`, `fire <n>`, `burn mournvale`, `tutreset`.

### Differences from the step prompt
- The guard's items go straight into the pack (not world items), so both ways out always give them.
- Prompts show the binding as text in a key cap; no glyph icon set was drawn.
- Owner's changes after play-testing: escort is Haldane ahead and three behind; no fight at the cairn (so no cast prompt there).
- Maera's lines are marked "(whispering)"; the font has no italics.
- Haldane kneels (wounded); Vane and Marek leave the scene on foot and are removed.
- Not written: the 60 s frame-time probe and a headless fail-state restore test (`die` checks it in play).
- Budgets (<= 0.4 ms fire, >= 55 FPS in the raid) are not measured.
