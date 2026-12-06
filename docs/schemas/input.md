# Schema: `input` (bindings)

**File:** `datafiles/data/input.json` · **Loaded by:** `data_register_type("input_actions", "data/input.json", input__validate_row)` in `scr_input` (rows) + `input__load_settings()` (the `settings` block) · **Owner step:** 03 · **Schema version:** 1

## File shape
```json
{
  "schema": 1,
  "settings": { "stick_deadzone": 0.25, "trigger_threshold": 0.5, "repeat_delay_ms": 350, "repeat_interval_ms": 80, "mouse_move_px": 3 },
  "rows": [
    { "id": "interact", "type": "button", "contexts": ["gameplay"], "buffer_ms": 120, "kbm": ["key:e"], "pad": ["pad:a"] },
    { "id": "move", "type": "axis2", "contexts": ["gameplay"],
      "kbm": { "left": ["key:a"], "right": ["key:d"], "up": ["key:w"], "down": ["key:s"] }, "pad": { "stick": "left" } }
  ]
}
```

## Settings
| Key | Type | Default | Range | Meaning |
|---|---|---|---|---|
| `stick_deadzone` | number | 0.25 | 0–0.9 | radial dead zone for both sticks |
| `trigger_threshold` | number | 0.5 | 0.05–0.95 | LT/RT count as pressed at or above this |
| `repeat_delay_ms` | number | 350 | 50–2000 | first auto-repeat delay (→ frames at 60 FPS) |
| `repeat_interval_ms` | number | 80 | 16–1000 | auto-repeat interval |
| `mouse_move_px` | number | 3 | 1–100 | window px of mouse movement that switch the active device to keyboard+mouse |
Bad values: ERROR `data/input.json :: settings :: <key> :: …`, default used.

## Row fields
| Field | Type | Req | Default | Rule | Meaning |
|---|---|---|---|---|---|
| `id` | id | yes | — | unique | action id used by code (`input_pressed("<id>")`) |
| `type` | string | yes | — | `button`, `axis1`, `axis2` | value kind |
| `contexts` | array | yes | — | non-empty; `gameplay`, `ui`, `dialogue`, `console`, `cutscene`, `system` | contexts in which the action fires; `system` = every context |
| `buffer_ms` | number | no | 0 (press frame only) | 0–2000 | input buffer window |
| `repeat` | bool | no | false | — | auto-repeat while held (`input_repeat`) |
| `pointer` | bool | no | false | — | aimed by the mouse pointer on keyboard+mouse (aim) |
| `kbm` | array / object | no | empty | button: list; axis1: `{neg, pos}`; axis2: `{left, right, up, down}` | keyboard + mouse bindings |
| `pad` | array / object | no | empty | as `kbm`, plus axis2 `stick` (`left`/`right`), axis1 `axis` (`lx`, `ly`, `rx`, `ry`) | gamepad bindings |

## Binding strings
`<device>:<name>`, lower case, optionally one modifier chord `<mod>+<main>` on the same device.
- `key:` `a`–`z`, `0`–`9`, `f1`–`f12`, `numpad0`–`numpad9`, `space`, `enter`, `escape`, `tab`, `backspace`, `shift`, `lshift`, `rshift`, `ctrl`, `lctrl`, `rctrl`, `alt`, `up`, `down`, `left`, `right`, `insert`, `delete`, `home`, `end`, `pageup`, `pagedown`, `backtick`, `minus`, `equals`, `lbracket`, `rbracket`, `backslash`, `semicolon`, `quote`, `comma`, `period`, `slash`.
- `mouse:` `left`, `right`, `middle`, `side1`, `side2`.
- `pad:` `a`, `b`, `x`, `y`, `lb`, `rb`, `lt`, `rt` (analog triggers), `back`, `start`, `ls`, `rs`, `dup`, `ddown`, `dleft`, `dright`.
`kbm` lists accept only `key:`/`mouse:`, `pad` lists only `pad:`.

## Validator
`input__validate_row`: types, context names, ranges, every binding parses and belongs to the right device, `stick`/`axis` values. Conflicts (two actions sharing a context and a binding) are reported at boot as WARN (`input: binding conflicts: N`; 0 for the defaults).

## Default actions (Step 03)
Gameplay: `move` (WASD / left stick), `aim` (pointer / right stick), `primary` (LMB / RT, buffer 120), `secondary` (RMB / LT), `hotbar_1`–`hotbar_8` (1–8 / D-pad up, right, down, left; LB + D-pad for 5–8), `dodge` (Space / B, buffer 120), `interact` (E / A, buffer 120), `sprint` (Shift / left-stick click; Step 08: fast camera in the map demo, later the player's run).
Panels (gameplay + ui, so the same key closes the panel): `inventory` (I / Back), `character` (C), `skill_tree` (K; pad RB + Back), `skill_book` (B), `legion` (L), `map` (M), `journal` (J); `pause` (Esc / Start, gameplay); `console` (backtick, F2; every context except system).
UI (ui + dialogue): `ui_nav` (arrows + WASD / left stick + D-pad, repeat), `ui_accept` (Enter, Space / A), `ui_back` (Esc, Backspace / B), `ui_tab_prev` (Q / LB, ui), `ui_tab_next` (E / RB, ui).
System: `fullscreen` (F11), `overlay` (F3, debug overlay), `quicksave` (F5), `quickload` (F9) (Step 06).
Step 16: `dodge` buffer 150 ms; `verb_next` (wheel down / RB), `verb_prev` (wheel up / X) (gameplay); `help` (F1; gameplay + ui). Binding strings `mouse:wheelup`, `mouse:wheeldown`.

## Changelog
| Schema | Step | Change |
|---|---|---|
| 1 | 03 | created (30 actions) |
| 1 | 08 | + `sprint` (no schema change) |
| 1 | 16 | + `verb_next`, `verb_prev`, `help`; wheel sources; dodge buffer 150 (no schema change) |
Skill tree screen (Step 26, ui context only): `tree_refund` (R, pad X), `tree_confirm` (F, pad Y), `tree_undo` (Z), `tree_redo` (Y). Mouse buttons, the wheel and the pad stick / triggers are read by the screen itself.

Step 27: `skill_book` (B; pad RB + right stick click) opens the Skill Book; ui-only `book_fav` (X / pad X), `book_evolve` (V / pad Y); gameplay `hotbar_loadout_1..3` (F6, F7, F8: F1-F3 are help, console, overlay).
