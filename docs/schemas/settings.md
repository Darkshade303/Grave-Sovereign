# Schema: settings.json (player settings)

**File:** `<game_save_id>/settings.json` (written by the game, not shipped in `datafiles`) · **Read / written by:** `scr_ui_settings` (`ui_settings_init` at boot, `ui_settings_set` on every change) · **Owner step:** 17 part B · **Schema:** `"settings"`, version 1. Separate from the save slots (a new game or a load never touches it).

## File shape
```json
{ "schema": "settings", "version": 1, "video": { "window_scale": 0, "fullscreen": false, "gui_scale": 0 } }
```

## Fields
| Field | Type | Default | Range / rule | Meaning |
|---|---|---|---|---|
| `schema` | string | `"settings"` | must match, else the file is skipped (WARN) | file type |
| `version` | number | 1 | — | format version (migrations later) |
| `video.window_scale` | number | 0 | 0 (auto = best fit), 2, 3, 4; anything else → 0 | windowed size = 480×270 × n, applied on the boot LOADING frame 2 and at once from Settings |
| `video.fullscreen` | bool | false | a non-bool → false | fullscreen at boot and on change (F11 still toggles for the session) |
| `video.gui_scale` | number | 0 | 0 (auto) .. 4, clamped | `render_set_gui_scale_override` (also console `uiscale`) |

## Rules
- Writes are atomic like saves: `settings.json.tmp` → read back and compared → the old file becomes `settings.json.bak` → rename. A failure leaves the previous file (or its `.bak`) readable and shows a toast.
- Load order: `settings.json`, else `settings.json.bak`, else defaults. Unknown fields are ignored; bad values fall back per field (`ui_settings_normalize`). Never fatal.
- Audio, controls, gameplay and accessibility settings arrive with Steps 78 / 79 (the Settings tabs show disabled placeholders).
