# System: input (Step 03)

Action-based input with a context stack. **Game code never reads raw keys**: it asks for actions (`input_pressed("interact")`, `input_x("move")`). Bindings and tunables live in `datafiles/data/input.json` (schema `docs/schemas/input.md`).

## Files
| Script asset (IDE folder) | Prefix | May call |
|---|---|---|
| `scr_input` (Input) | `input_` (public), `input__` (private) | util, log/assert, data, evt |
| `scr_render_selftests` (Render) | `selftest_input_*` | input test hooks |

## Frame flow
`obj_game` Step: `sched_update()` → **`input_update()`** → `render_update_window()` → game logic → …
`input_update()` = `input__poll_devices()` (hardware → source table, sticks, active device) + `input__step()` (queued context ops → per-action evaluation → context gate → buffer → repeat/nav). Selftests set `test_mode` and drive the source table directly.

## Concepts
- **Source table:** every distinct bound key/button (`"key:e"`, `"mouse:left"`, `"pad:a"`, `"pad:rt"`) is polled **once** per frame into parallel arrays. Actions read the table; no allocation per frame.
- **Binding:** a source, or a one-modifier chord `"pad:lb+pad:dup"` (modifier first, same device). A plain binding on X is **suppressed** while a modifier M is held if some chord `M+X` exists anywhere (so D-pad up = hotbar 1, LB+D-pad up = hotbar 5 only).
- **Types:** `button` (value 0..1, triggers analog), `axis1` (−1..1), `axis2` (x/y −1..1, `value` = magnitude). Keyboard 4-key axes are normalised (diagonal = 0.7071 each). Sticks use a **radial** dead zone (0.25, rescaled so the edge of the dead zone is 0). Digital "down" for axes = magnitude ≥ 0.5.
- **States per action:** `pressed` (edge), `held`, `released` (physical release of a reported hold), `value`, `x`/`y`, `buffered`, `repeat`, `nav_x/nav_y`.
- **Buffer:** `buffer_ms` → frames (`round(ms·60/1000)`, ≥ 1; 120 ms = 7 frames). `input_buffered()` stays true for that many frames after the press; `input_consume()` clears pressed + buffer so one press triggers once. Actions without `buffer_ms` are buffered only on their press frame.
- **Auto-repeat** (`"repeat": true`): fires on press, then after `repeat_delay_ms` (350 → 21 frames), then every `repeat_interval_ms` (80 → 5 frames). For `axis2` (ui_nav) a step = dominant 4-way direction; changing direction fires immediately. Repeat only arms from a real press/direction change in the active context (a direction already held when a context becomes active does not scroll menus).

## Context stack
Contexts `InputCtx.GAMEPLAY, UI, DIALOGUE, CONSOLE, CUTSCENE` (append only). Base = GAMEPLAY owned by `"base"`.
1. Only actions listing the **top** context fire; `"system"` actions (`fullscreen` F11, `overlay` F3, `quicksave` F5, `quickload` F9) fire in every context.
2. `input_ctx_push(ctx, owner)` / `input_ctx_pop(owner)` are **queued** and applied at the start of the next `input_update()` (takes effect next frame). Pop with a token that does not own the (pending) top asserts; depth > 8 (`INPUT_CTX_MAX_DEPTH`, base included) asserts; popping the base asserts.
3. On apply: every action's buffer/repeat is cleared; buttons whose press began on/after the request frame are **latched** until physically released — the press that caused the change never leaks (`interact` on pad A opening a dialogue does not fire `ui_accept`). Latched releases are silent.
4. Actions of a context that is no longer on top are cleared **silently** (no `released`). When their context returns, `held`/axes resume from the real device state with no fake `pressed`.
5. CONSOLE swallows all keyboard input: only the `console` toggle and system actions fire (the Step 04 console reads typed text via `keyboard_string` and its own keys raw).

## Devices
- Active device = last one with activity (`kbm`: bound key/mouse press, any key, mouse moved ≥ `mouse_move_px`; `pad`: bound pad press or a stick outside the dead zone). Change emits `input_device_changed {device:"kbm"|"pad", pad_index}`.
- Gamepad hot-plug through obj_game's **Async – System** event (`input_on_async_system`): `"gamepad discovered"` / `"gamepad lost"`; first connected pad wins; on loss the next connected pad is used. Pads connected before start are found by a scan in `input_init`. GameMaker's own axis dead zone is set to 0 (ours is radial).

## Public API (`scr_input`)
- Lifecycle: `input_init()`, `input_update()`, `input_shutdown()`, `input_reset_states()`, `input_on_async_system()`.
- Queries: `input_pressed(id)`, `input_held(id)`, `input_released(id)`, `input_value(id)`, `input_x(id)`, `input_y(id)`, `input_buffered(id)`, `input_consume(id)`, `input_repeat(id)`, `input_nav_x(id)`, `input_nav_y(id)`, `input_action_exists(id)`, `input_action_is_pointer(id)`, `input_poll_us()`. Unknown ids return false/0 and WARN once.
- Contexts: `input_ctx_push(ctx, owner)` → Bool, `input_ctx_pop(owner)` → Bool, `input_ctx_top()`, `input_ctx_depth()`, `input_ctx_name(ctx)`, `input_ctx_describe()` (allocates; readouts only).
- Devices: `input_device_active()` → `InputDevice.KBM|PAD`, `input_device_name()`, `input_pad_index()`, `input_pad_last_event()`.
- Rebinding data model (UI: `TODO(step-79)`): `input_bind_get(id, dev, slot)` → copy, `input_bind_set(id, dev, slot, list)` → `{ok, error, conflicts:[{binding, actions}]}` (applied even with conflicts; the UI decides), `input_bind_conflicts(id, binding)` → ids sharing a context and the same binding text, `input_bind_reset(id)`, `input_bind_reset_all()`, `input_overrides_save()` → Bool, `input_overrides_load()` → count, `input_overrides_path()`. `dev` = `"kbm"|"pad"`; `slot` = `"btn"` (button), `"neg"/"pos"` (axis1), `"left"/"right"/"up"/"down"` (axis2).
- Step 16: `input_mouse_idle_frames()` (frames since the mouse moved or was pressed), `input_binding_label(text)` → display label ("E", "Mouse wheel up", "Left stick"; text keys `input.key.*`), `input_action_label(id, dev)` → first binding label of an action for `"kbm"|"pad"` (axis2: stick / pointer), `input_action_ids()` → copy of the ids; source kind `InputSrcKind.MOUSE_WHEEL` (`mouse:wheelup|wheeldown`, pressed for one frame per notch).
- Test hooks (selftests only): `input__test_begin/end()` (begin saves the context stack, end restores it — tests can run while the console is open), `input__test_cleanup()` (runner safety net), `input__test_set(source, down)`, `input__test_first_binding(id, dev)`, `input__step()`, `input__ctx_reset()`.

## Persistence
Overrides (only what differs from input.json) are a settings file, not a save slot: `game_save_id + "settings/input_overrides.json"` = `{"schema":1,"overrides":{"<action>":{"kbm":{"btn":["key:f"]}}}}`. Written atomically (temp + rename). On load, unknown actions/invalid lists are dropped with a WARN; a corrupt file is ignored. Not loaded/saved by the Step 06 save system.

## Events
| Event | Payload | When |
|---|---|---|
| `input_device_changed` | `device` ("kbm"/"pad"), `pad_index` | active device changes (also when the active pad is unplugged) |

## Selftests
`input.ctx_token_depth`, `input.ctx_consumed_press`, `input.ctx_held_reset`, `input.system_passthrough`, `input.buffer_consume`, `input.diagonal`, `input.repeat`, `input.chord`, `input.rebind_conflicts` (functions `selftest_input_*` in `scr_render_selftests`; run `selftest input`).

## Budget
`input_update` ≤ **0.1 ms** (VM). Cost = one built-in call per distinct source (~50), one pass over the flat binding table (`b_src/b_mod/b_sup/b_nsup/b_val`), 30 action evaluations with no function calls inside the loops; actions that are up, were up and have nothing pending take an idle fast path. No allocation per frame (context ops allocate only when pushed/popped). v1 (one function call per binding) measured 0.330 ms; numbers in `camera_render.md` § Budgets.

## Limits / TODO
- `TODO(step-79)`: rebinding screen; GUI scale override setting.
- `data_reload_all()` reloads the `input_actions` rows but does not recompile bindings; restart (F5) after editing input.json.
- OEM keys (`backtick`, `minus`, …) use Windows virtual-key codes (US layout positions); other platforms revisit in Step 85.
