# Schema: attributes.json

**File:** `datafiles/data/attributes.json` (data type `attributes`) · **Read by:** `stats__build` (`scr_stats`) · **Validated by:** GML `stats__validate_attr`, `tools/validate_data.py` (`schema_attributes`) · **Owner step:** 18 · **Schema version:** 1

The six attributes (locked: Might, Vigor, Agility, Intellect, Willpower, Command; ids fixed, indices 0–5 in that order). This file says **which** derived stats an attribute feeds, its milestone stats and its perks; the **numbers per point** live in `balance.json` `stats.per_point.<attr>.<stat>` (docs/schemas/balance.md) so tuning never touches this file.

```json
{ "schema": 1, "rows": [
  { "id": "might", "name_key": "stats.attr.might", "desc_key": "stats.attr_desc.might", "primary": "phys_dmg_mult",
    "effects": [{"stat": "phys_dmg_mult", "mode": "add"}],
    "milestone": {"stats": ["phys_dmg_mult"]},
    "perks": [{"id": "might_heavy_hand", "at": 25, "name_key": "stats.perk.might_heavy_hand",
               "mods": [{"stat": "phys_dmg_mult", "op": "add", "value": 0.2}]}] } ] }
```

| Field | Type | Req | Rule |
|---|---|---|---|
| `id` | id | yes | one of the six attribute ids; all six required |
| `name_key`, `desc_key` | text key | yes / no | keys in `text/en.json` |
| `primary` | stat id | yes | the stat the Character screen highlights (a `stats.defs` id) |
| `effects` | [{`stat`, `mode`}] | yes | `stat` = a `stats.defs` id with a number in `stats.per_point.<attr>.<stat>`; `mode` `add` (+ number per point) or `pct` (+ number × the stat's base per point) |
| `milestone.stats` | [stat id] | yes | every `stats.milestone_every` invested points k grants `base × k` to each (cumulative: base × k(k+1)/2) |
| `milestone.base` | number | no | default `stats.milestone_mult` × the stat's per-point number (pct mode: × base) |
| `perks` | [{`id`, `at`, `name_key`, `mods`, `flag`, `requires_system`}] | yes | ids unique across the file; `at` 1–100 ascending; `mods` [{stat, op add\|mul\|ovr, value}] become `perk:<id>` modifiers; `flag` is set on the record (`stats_has_flag`) for the system named in `requires_system` (combat, spells, statuses, legion: later steps) |
| `note` | string | no | free text |

Per-point effect numbers in `balance.json` may be a number or `{per, every, cap}`: `every` = points per step (Command: +1 legion capacity every 2 points), `cap` = maximum total from that attribute (Agility: move speed +40 % before other sources).

## Changelog
| Version | Step | Change |
|---|---|---|
| 1 | 18 | created (6 attributes, 24 perks) |
