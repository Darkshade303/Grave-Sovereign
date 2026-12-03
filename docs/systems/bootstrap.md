# System: bootstrap (Step 01)

## Purpose
Boot the game into the single persistent controller `obj_game`, run the top-level game-state machine, temporarily size the window/GUI, and draw the boot splash.

## Files
| File | Role |
|---|---|
| `scripts/scr_config/scr_config.gml` (IDE folder Core) | macros (`TILE`, `VIEW_W/H`, `GUI_REF_W/H`, `CHUNK_TILES`, `WORLD_TILES`, `DT`, `TIME_SCALE`, `SAVE_VERSION`, `DEBUG`, `GAME_TITLE`), `enum GameState`, `util_state_name()` |
| `objects/obj_boot/Create_0.gml` | creates `obj_game` if missing, then `room_goto(rm_game)` |
| `objects/obj_game/Create_0.gml` | single-instance guard, state machine, window/GUI sizing helpers, splash builder, datafiles probe |
| `objects/obj_game/Step_0.gml` | state transitions, GUI resize check, window centring, splash rebuild (every 15 Steps) |
| `objects/obj_game/Draw_0.gml` | 1-px lime frame on the view edges (world space), drawn with the stretched 1×1 `px_sprite` |
| `objects/obj_game/Draw_64.gml` | splash text (GUI space), draw state saved and restored |
| `objects/obj_game/CleanUp_0.gml` | deletes `px_sprite`, logs `obj_game: cleanup` |
| `rooms/rm_boot`, `rooms/rm_game` | 480×270, viewport 0 visible 480×270; `rm_boot` holds one `obj_boot`; `rm_game` is empty |

## Boot flow
`rm_boot` (start room) → `obj_boot` Create → `instance_create_depth(obj_game)` (persistent) → `room_goto(rm_game)`.
**This is the only `room_goto` allowed in the project** (Master Brief §7.10). Game states are an in-code state machine, never rooms.

## Public API
- `util_state_name(state) → String` — readable name of a `GameState` value (`STATE_<n>` for unknown values).
- `obj_game` instance methods (internal to the controller, not called by other systems yet): `state_change(new)`, `state_enter(s)`, `state_exit(s)`, `window_fit()`, `gui_update()`, `splash_build()`.

## State machine
`state`, `state_prev`, `state_frames` (Steps in current state). `state_change` runs exit hook → swap → `state_frames = 0` → enter hook (both hooks log).
Step 01 flow: BOOT → (1 Step) LOADING → (`loading_frames` = 30 Steps ≈ 0.5 s) → MENU. PLAYING/PAUSED unused yet. Later steps only APPEND `GameState` values.

## Window and GUI (temporary — TODO(step-03))
- Window: on LOADING frame 2, `window_fit()` sets the largest integer multiple of 480×270 that fits 90% of the desktop (1–4×), skipped in fullscreen; `window_center()` 2 Steps later (size changes apply at end of frame).
- GUI: `gui_scale = max(1, floor(min(W/960, H/540)))`, `display_set_gui_size(W div gui_scale, H div gui_scale)`, recomputed only when the window size changes (and skipped while minimised).
- Alt+Enter fullscreen comes from Game Options → Windows → "Allow Fullscreen Switching" (no input code yet).

## Data / save / events
- Data: `datafiles/data/boot_probe.json` (`{"probe":"ok"}`), checked once with `file_exists("data/boot_probe.json")` → splash line `datafiles: OK|MISSING`. Step 02 may delete it.
- Save: none (`SAVE_VERSION` is a constant until Step 06). Events: none (bus arrives in Step 02).

## Console / selftests
None yet (console Step 04, selftest runner Step 02/04). Diagnostics = the splash + `show_debug_message` lines in the IDE Output panel.

## Budget
Per frame: one GUI size comparison, up to 9 `draw_text` calls, 4 rectangles. Splash strings are rebuilt every 15 Steps (≈ 9 short strings), not every frame. Negligible (< 0.1 ms).

## Limits / TODO
- `TODO(step-03)`: real camera, letterboxing, window resize and GUI scale override replace `window_fit` / `gui_update`.
- `TODO(step-02)`: replace `show_debug_message` with `log_*`; delete the boot probe if desired.
- `px_sprite`: 1×1 white sprite made from a surface in Create (`sprite_create_from_surface`), freed in Clean Up. Filled `draw_rectangle` with zero width/height draws nothing, so 1-px lines use this. `TODO(step-05)`: asset system may own it.
- Splash uses GameMaker's built-in font (ASCII only) until the Step 17 text engine.
