# Schema: ui_theme.json

**File:** `datafiles/data/ui_theme.json` (single object) · **Read by:** `scr_ui::ui_theme_load` (at `ui_init`) · **Validated by:** `tools/validate_data.py` (`schema_ui_theme`) · **Owner step:** 17 · **Schema:** `"ui_theme"`, version 1. Missing file → built-in defaults (ERROR logged); missing colour tokens fall back to built-in values.

| Field | Type | Meaning |
|---|---|---|
| `schema` | `"ui_theme"` | required |
| `version` | number | 1 |
| `gui_scale` | — | **removed in Step 17 part B**: the GUI scale is a player setting in `settings.json` (`docs/schemas/settings.md`); `validate_data` reports the field as an error |
| `colours` | {token: `"#rrggbb"`} | colour tokens; required: text, muted, accent, good, bad, warn, mana, ink, shadow, dim, row_hover, row_select, disabled, title (also used: focus, backdrop). Text tags `[c=token]` use these |
| `spacing` | {xs, s, m} | spacing scale (4 / 8 / 12) |
| `fonts` | {role: size} | size names `small`, `body`, `title` |
| `styles` | {name: {...}} | per-widget style: `nine` (9-slice name from the ui kit), `font`, `text` (colour token), `min_w` (button), `max_w` (tooltip / modal wrap), `delay_s` (tooltip 0.35), `life_s` / `fade_s` / `max` (toast), `alpha`, `dim_alpha` (modal dimmer), `row_h` (list) |
| `anim` | {open_s, slide_px, bar_rate} | screen open fade (s) + slide (px); bar easing (fraction per second) |
| `drag` | {threshold_px} | mouse drag start distance (4) |
| `hud` | object | Step 17 B HUD tunables: `margin` (8 px), `bar_w` (120), `minimap` (80 px frame), `minions_max` (≤ 12), `banner` {`fade_in_s` 0.4, `hold_s` 2.5, `fade_out_s` 0.6}, `feed` {`max` 5 (≤ 8), `life_s` 4, `fade_s` 0.4, `max_w` 180}, `target` {`fade_after_s` 4, `fade_s` 0.5}, `save_indicator` {`min_s` 1.0, `done_s` 1.5}; numbers validated ≥ 0 |

Example: see the file. Unknown top-level fields warn (typo guard); a `nine` that is not a kit 9-slice is an error.
