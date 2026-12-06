# Schema: game_rules.json

**File:** `datafiles/data/game_rules.json` (a single object) · **Read by:** `data_rules_init` (`scr_rules`), `stats_taint_init` (`scr_taint`) · **Validated by:** `tools/validate_data.py` (`schema_game_rules`) · **Owner step:** 29 · **Schema:** `"game_rules"`, `version` 1

| Field | Type | Rule |
|---|---|---|
| `schema` | string | `"game_rules"` |
| `version` | int | 1 |
| `difficulties` | [string] | ids shown by the New Game panel in this order (`normal`, `hard`, `hardcore`) |
| `presets` | object | one entry per difficulty: `learning_intensity`, `world_aggression`, `death_penalty` (option ids of the sliders) and `fractures_max` (whole number >= 0; > 0 = Soul Fractures end the run) |
| `sliders` | object | `learning_intensity`, `world_aggression`, `death_penalty`: `{default, options: [{id, mult?}]}`; `mult` is required for the first two (learning 0 / 0.5 / 1 / 1.5 / 2.0, aggression 0 / 1 / 1.5: placeholders for Steps 60 / 45+), absent for `death_penalty` (its numbers are balance `death.penalty.<id>.pct / days`, a row per option is required) |
| `taint_hysteresis` | number | 0..25 (points a Taint band is kept below its start) |
| `taint_bands` | [{id, min}] | at least 2, the first at 0, strictly ascending, <= 100; text `taint.band.<id>` |

Checks: presets exist for every listed difficulty and only for those, every preset option is an option of its slider, option ids are unique, `default` is an option, every penalty option has a balance row. A missing file or an invalid core makes the game fall back to a built-in copy with an error line.
