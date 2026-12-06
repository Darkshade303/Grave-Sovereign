# Schema: legion.json

**File:** `datafiles/data/legion.json` · **Read by:** `legion_data_load` (`scr_legion_prog`) · **Validated by:** `tools/validate_data.py` (`schema_legion`) · **Owner step:** 25 (part B) · **Schema version:** 1

Stance numbers are not here: they stay in `balance.json` section `legion` (with the part B knobs: XP share, bond, trait chances, dismantle, HUD compact limit).

| Field | Type | Rule |
|---|---|---|
| `schema` | int | 1 |
| `traits` | [trait] | at least 10 |
| `lines` | [line] | evolution lines, keyed by the ids in `monsters.json` `raise.evolution_line` (a species whose line id has no row here simply cannot evolve yet) |
| `names` | object | family -> [names, 1..16 characters]; `any` is required (fallback); families come from `monsters.json` `family` |

**Trait:** `id` (snake_case, unique), `name_key`, `desc_key` (keys in `text/en.json`), `good` (bool: colour, and only good ones roll at quality >= 0.4), `weight` (> 0, pick weight), `hp_mult`, `dmg_mult`, `bond_mult` (0.1..5), `regen_pct` (0..0.5, fraction of max HP per second while calm), `mods` ([{stat, op add|mul|ovr, value}], Step 18 modifiers, source `trait:<id>`).

**Line:** `id`, `name_key`, `base` (the undead def of stage 0, e.g. `undead_skeleton`), `stages` ([stage]).
**Stage:** `def` (undead def of the next form; `undead_<species>` where the species may be a `minion_only` row), `level_req` (rising, 1..100), `soul_cost` (>= 0), `item_cost` (array, empty until `TODO(step-62)`), `tier` (1..10, not below the previous stage).

Checks: every def is an undead def of a species in `monsters.json`; each def appears once in its chain (acyclic) and in only one line; a missing name pool for a family is a warning.

## Changelog
| Version | Step | Change |
|---|---|---|
| 1 | 25 B | created |
