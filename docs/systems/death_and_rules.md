# System: death, respawn, Remains, Grave Shrines, game rules, Taint and Disguise (Step 29; written, not run in GameMaker)

Dying is a mechanic and the player owns the rules that tune it. Prefixes (the registry had none; chosen here): `actor_death_` death / respawn, `world_shrine_` / `world_remains_` shrines and Remains, `stats_taint_` / `stats_disguise_` Taint and Disguise, `data_rules_` the game rules.

## 1. Scripts
| Script (folder) | Holds |
|---|---|
| `scr_rules` (Data) | `data_rules_*`: presets, sliders, Ironman, deaths, Soul Fractures, `run_over`; save module `rules` |
| `scr_taint` (Actors) | `stats_taint_*`, `stats_disguise_*`: meter, bands, decay, sources; save module `taint`; HUD provider `taint` |
| `scr_remains` (World) | `world_remains_*`: the single Remains record, expiry, retrieval, HUD arrow, drawing; save module `remains` |
| `scr_shrine` (World) | `world_shrine_*`: registry from `world_meta` shrines, interactables, Activate / Rest / Save, Rest sequence, drawing; save module `shrines` |
| `scr_death` (Actors) | `actor_death_*`: the death sequence, penalty, respawn, HUD provider `death` |
| `scr_ui_death` (UI) | death screen, run-over screen, Rest choice, Rules panel (`ui_rules_screen`) |
| `scr_death_dev` (Debug) | console commands + 13 selftests |
Data: `datafiles/data/game_rules.json` (schema `docs/schemas/game_rules.md`), balance sections `death` and `taint`, text `en_death.json`, art set `death` (`tools/art/gen_death.py`).

## 2. Death flow (`actor_death_update`, obj_game Step right after `legion_resolve`)
1. The hero's `actor_died` only flags `pending` (the listener runs inside combat). Next, in `actor_death__begin`: position = where the hero fell, or the last grounded walkable spot (sampled every `death.sample_s` = 1 s while alive, not while rolling) when the fall spot is solid / water / out of bounds.
2. `data_rules_record_death()`: deaths += 1 in every mode; where `fractures_max > 0` (Hardcore preset) a Soul Fracture (`soul_fracture`), and at the maximum `run_over` + `hardcore_run_ended`.
3. Penalty: `held = floor(carried_gold x pct)` leaves the purse and becomes the Remains (days of life from the setting); no gold, no Remains. An older Remains is forfeited first (toast, `remains_expired` reason `forfeit`).
4. Monsters drop aggro (`ai_release_target`), the interaction selection clears, statuses ended with the body, Step 25 stored the legion (verified: a minion still active is stored now, logged; never duplicated).
5. Phase FADE (`death.fade_s` 1.2 s): the GUI washes to grey (a grey overlay up to alpha 0.72: not a true desaturation, no shaders in this project). Input is already off (`actor_player_update` skips a dead hero). Then the death screen (region, respawn shrine, Remains, deaths, fractures; Respawn / Load last save (not in Ironman) / Quit to menu) or, after a run-ending death, the run-over placeholder (`TODO(step-82)`: memorial, save lock). Both screens pause the game.
6. Respawn: phase OUT (black, `death.respawn_fade_s` 0.5 s) -> MOVE: `map_enter(map, "@return")` when the target is on another map, then `world_teleport` to the shrine (the hero follows the focus through `actor_pc__follow_world`, checked within 24 px; placed directly after 90 frames) -> `combat_revive` + `stats_heal_full` (HP / mana / stamina), `death.protect_s` (3 s) spawn protection, camera snap, `hero_respawned`, phase IN. No shrine activated: the new-game start (`world_maps_start_point`, Mournvale; `TODO(step-42)`).
- Saving is refused during the sequence and during a Rest (`world__save_blocker`), so a dead hero is never written.
- `revive` (Step 19 dev tool) calls `actor_death_reset("revive")` first. `die` kills through `combat_kill` (the normal path).

## 3. Remains
`{id, map_id, pos {x, y}, gold, created_at, expires_at}` (game minutes), one at a time. Penalty table (balance `death.penalty`, tunable): light 25 % / 5 days, normal 50 % / 3, harsh 75 % / 2. The spot is snapped to the nearest walkable tile within 12 (only on the current map, where its chunk is resident). Retrieve: hold E 1.5 s (`death.remains_hold_s`) -> crowns back into the purse (`spawn_purse_gold_add`, `TODO(step-35)`: currency API), `remains_retrieved`. Expiry is checked against the clock every frame (`world_remains_update`), so a `time add`, a Rest and a load all expire it lazily, on any map. The HUD shows an edge arrow with the distance in tiles while the spot is off screen (other map: a text hint); the world shows a mound (y-sorted) and an additive light beam (dithered sprite at alpha `death.beam_alpha`).

## 4. Grave Shrines
The 40 `shrines` rows of `world_meta.json` become `{id, name ("<Region> Shrine <n>"), map_id "overworld", x, y (px), tx, ty, region, level, test, activated}`; `console shrine add` makes a dev shrine 30 px in front of the hero (saved with the game). The art (prop + activated glow) is drawn by this module through the y-sort queue; there is no collision (the world bin is not regenerated; debt below). Verbs (interactable kind SHRINE, range `death.shrine_range_px` 28): **Activate** (hold `death.shrine_hold_s` 1 s; later "Attune"; sets the respawn point; first time: toast, VFX, autosave `shrine`), **Rest**, **Save** (not registered in Ironman; needs an activated shrine; not in combat), **Fast travel** (greyed, `TODO(step-36)`). Rest and Save need an activated shrine.
- Rest: choice screen (until dawn / 1 h / 4 h / 8 h, balance `death.rest_hours_a/b/c`); refused (message, greyed verb) while an awake hostile (alive, hostile to the hero, Active / Near tier) is within 320 px. Sequence: fade out 0.35 s -> `clock_warp_begin(minutes)` (Step 12 warp: events in order, slices of <= 10 game minutes, <= 8 ms per frame) -> finish: full heal, negative statuses cleared, legion fully healed (`legion_rest_heal`), spawn timers fast-forwarded (`spawn_fast_forward`), marked hook `TODO(step-45)` for the sim catch-up, `shrine_rested {hours}`, autosave `rest`, toast -> fade in. Input is in the CUTSCENE context meanwhile; the Step 12 dev warp box is hidden.
- `world_shrine_activated_list()` returns `[{id, name, map_id, pos {x, y}, region}]` for the fast-travel map (Step 36).

## 5. Game rules (`data_rules_*`, saved module `rules`)
`difficulty` normal | hard | hardcore, `ironman`, `soul_fractures`, `deaths`, `run_over`, sliders `learning_intensity` (off 0 / low 0.5 / normal 1 / high 1.5 / brutal 2.0), `world_aggression` (peaceful 0 / normal 1 / hostile 1.5), `death_penalty` (light / normal / harsh), `fractures_max`. Presets (data): normal = normal / normal / normal; hard = high / hostile / harsh; hardcore = high / hostile / normal + `fractures_max` 3. Multipliers for later steps: `data_rules_learning_mult()` (placeholders: Step 60 owns the final Learning Intensity table and uses this rate column), `data_rules_aggression_mult()`. UI: **New Game** -> "Rules" button -> `ui_rules_screen(model, "create")` (preset cycler, Ironman toggle, three sliders, one-line explanations and warnings; the model goes to `ui_menu_new_game`, which passes difficulty / mode to `save_new_game`). **Settings -> Gameplay -> Rules...** -> `ui_rules_screen(undefined, "game")`: sliders only; locked in Hardcore and with no game running; the mode and Ironman are fixed after creation (`data_rules_set` refuses them without `force`; the dev console `rules set` forces). Ironman: no manual save / reload anywhere (F5 / F9, pause menu, shrine Save verb, death screen Load); autosave stays. Full enforcement `TODO(step-82)`.

## 6. Taint and Disguise
Taint 0-100: `+ spells.json taint` per finished hero cast (Raise Dead 4; a first table for the dark spells, placeholder balance) and `+ 0.5 x tier_cost` per summon (`legion_summoned`), both x hero stat `taint_gain_mult`; decay `balance taint.decay_per_hour` (1.5) per game hour x stat `taint_decay_mult`, computed from the clock minutes since the last frame (jumps, warps and rests included). Bands (data): clean 0-24, tainted 25-49, marked 50-74, defiled 75-100; hysteresis 3 (a band is left only below its start - 3). Taint survives death. `taint_changed` only on whole-number steps. Effects of the bands: `TODO(step-52)`. HUD: icon + bar coloured by band (hidden at 0), the mask beside it (dim / lit), Soul Fracture gems above it (modes with fractures). Disguise sources `{id, strength 0-100, expires_at}`: active while any source is above 0, strength = the maximum, cap `taint.disguise_max` (16); detection and breaking `TODO(step-52)`.

## 7. Events
`hero_died` {map_id, pos_x, pos_y, gold_lost, remains_id, deaths, fracture, run_over}, `hero_respawned` {shrine_id, map_id, pos_x, pos_y}, `remains_created` {id, map_id, pos_x, pos_y, gold, expires_at}, `remains_retrieved` {id, gold}, `remains_expired` {id, reason expired|forfeit, gold}, `shrine_activated` {id, name, map_id, pos_x, pos_y, region, first}, `shrine_rested` {hours, minutes, shrine_id}, `soul_fracture` {count, max}, `hardcore_run_ended` {deaths, fractures}, `rules_changed` {key, value}, `taint_changed` {value, reason}, `taint_band_changed` {old, new_band, band_id, value}, `disguise_changed` {active, strength}. Consumed: `actor_died`, `spell_cast_completed`, `legion_summoned`, `load_finished`, `save_new_game_started`. All payloads are scratch structs (valid during dispatch).

## 8. Save modules
`rules` v1 (order 5), `taint` v1 (15, value, band, last clock minute, disguise sources), `shrines` v1 (150: activated ids, respawn id, dev shrines), `remains` v1 (150: next id, the record). An older save has none of them: Normal rules, clean, no shrines, no Remains.

## 9. Console
`die`, `shrine add | activate [id] | list`, `remains`, `remains expire`, `gold [n]` (set the purse), `rules`, `rules set <key> <value>` (dev: also difficulty / ironman / counters), `taint [n]`, `disguise on|off [strength]`, plus `time add <min>` (Step 12) and `revive` (Step 19).

## 10. Budgets
Nothing runs per frame beyond: the death update (a state test; a 1 Hz position sample while alive), the shrine submit (40 rows, view-culled), the Remains expiry check + mound + beam (one record), the Taint update (one subtraction), the HUD providers (no allocation), the 20 Hz interaction refresh (the hostile check is cached for 250 ms). The death and respawn paths allocate once (screens, info struct) and run no search: no hitch is expected above a few ms (not measured in GameMaker). Rest warps in the Step 12 slices (8 ms per frame budget, no frame above 50 ms).

## 11. Known gaps / debt
- Grey wash instead of a true desaturation (needs a shader: `TODO(step-78/79)`); shrines have no collision and no light source yet; the shrine art is drawn at runtime because the world bin is not regenerated; hostile detection for Rest uses the Active / Near tiers only (`TODO(step-45)`).
- Learning Intensity / World Aggression have no consumer yet (Steps 60 / 45+); Hard-mode combat modifiers `TODO(step-80)`; Hardcore memorial and Ironman enforcement `TODO(step-82)`; the map screen and fast travel arrived with Step 36 (docs/systems/worldmap.md).
- The purse is the Step 21 placeholder (`TODO(step-35)`); the Step 29 balance numbers for spell taint are a first table, not tuned.

## 12. Acceptance / fun check
See the Step 29 prompt section 7; record the fun check (20 minutes: is death fair, is the Remains run clear, do the minions feel like a legion) in `docs/PROJECT_STATE.md`.
