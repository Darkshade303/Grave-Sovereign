# System: cutscenes and scripting (Step 37)

## Design
1. **Grammar:** one `datafiles/data/cutscenes/<id>.json` = `{schema, id, version, skippable, lock_player, hide_hud[], on_hero_death, cast{}, tracks{main:[cmd]}}`; `cmd = {op, args…, id?, wait?}`. Nesting only via `branch`, `parallel`, `call` (no goto). Fields: `docs/schemas/cutscene_script.md`.
2. **CutsceneScript** (built once at load): checked header + commands with every default filled, conditions compiled, `label` = "<track>/<id or index>".
3. **CutsceneRun:** `{script, tracks[], vars, cast{slot→actor id}, checkpoint, save_ok, undo[], skipping, interactive}`.
4. **Track** = frame stack `[{list, i, vars, script}]` + current command + its state. `parallel` adds child tracks and waits (join all | any).
5. **Lifecycle:** start → run (≤ 64 instant commands per track per tick) → wait → skip | abort → finish → **one restore path**.
6. **Restore guarantees:** input context removed, camera 1x on the hero, letterbox / fade / dialogue / hint cleared, HUD shown, actor brains / invulnerability restored, cast despawned unless `keep`.
7. **Interactive** waits (`wait_reach`, `wait_defeat`, `wait_until`) hand control back to the player (no letterbox, normal camera) and keep a hint on screen.
8. **Skip** runs every command's `skip` handler (its end state) until the end or an interactive wait with `skippable: false`; ≤ 10,000 commands.
9. **Save:** refused in a locked run except while the last `checkpoint` is still *clean* (nothing persistent changed since it). Resume starts after that checkpoint.
10. **Hero death:** `ignore` = HP held at 1; `abort` = end the scene, revive; `checkpoint` = fade, undo flags / vars / items since the checkpoint, re-place the cast, HP 60 %, run again from it. Step 29's flow is intercepted.
11. **Failure modes:** missing actor / marker → `on_missing` (skip: log and go on | abort); cast actor dies → later commands on it are "missing"; map change not made by the scene → abort; load / new game → runs dropped; hot reload → a changed running script restarts at its last checkpoint.

## Files
| Script | Contents |
|---|---|
| `scr_cut_exec` (Story) | runs, tracks, skip, abort, restore path, checkpoint / save module, death intercept |
| `scr_cut_data` (Story) | op registry, script loading + validation |
| `scr_cut_ops` (Story) | the 28 built-in ops |
| `scr_cut_view` (Story) | letterbox, fade, camera, hint, dialogue-box stub |
| `scr_cut_expr`, `scr_story_flags` (Story) | expression language; flags / variables (module `flags`) |
| `scr_world_markers` (World) | markers.json |
| `scr_cut_dev` (Debug), `scr_cut_selftests` (Story) | console, overlay; 12 tests |

## Public API
`cut_play(id, [opts])`, `cut_play_near(id, marker)`, `cut_skip([run])`, `cut_abort([run], [reason])`, `cut_active()`, `cut_runs()`, `cut_hero_locked()`, `cut_hero_unkillable()`, `cut_hot_reload()`, `cut_op_register(name, spec)`, `cut_set_quest_handler(fn)`, `story_flag_get/set`, `story_var_get/set`, `story_expr_eval/test/register`.

## Changes to earlier systems
`save_add_blocker(owner, fn)` (Step 06) · `actor_death_add_intercept(owner, fn)` (Step 29) · `input_ctx_remove(owner)` (Step 03) · `cam_set_zoom(1|2)` (Step 03) · `hud_set_hidden(names)` (Step 17) · hero controller stands back while `cut_hero_locked()` (16) · combat keeps the hero at 1 hp under `ignore` (19) · the `flags` stub moved from `scr_save_modules` to `story_init`.

## Limits
- `ui_back` is not bound in the CUTSCENE context (it shares Esc with `cut_skip` and the stub has nothing to go back from).
- Checkpoints must stand directly on `main` (also not inside `branch` / `choice`).
- Ambient runs are not saved.
- A death in a scene still stores the legion (Step 25 reacts to the death itself).
- Undo of `take_item` on a checkpoint retry gives a fresh item (affixes / durability of the taken one are lost).
- `npc:<id>` matches an actor def id until Step 44 has real NPC ids.

## Budget
Executor ≤ 0.3 ms/frame with 3 runs (F3 line `cutscene:`). Not measured yet.
