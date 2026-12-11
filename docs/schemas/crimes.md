# Schema: `crimes`

**File:** `datafiles/data/crimes.json` (written by `tools/law/build_law_data.py`) · **Read by:** `crime_init` (`scr_law`) · **Owner step:** 52 · **Schema version:** 1

```json
{ "schema": 1, "rows": [ { "id": "theft", "name_key": "law.crime.theft", "severity": 3, "bounty_base": 40, "bounty_per_level": 0,
  "bounty_per_item_value": 1, "hearing_tiles": 0, "infamy": 1, "infamy_notable_mult": 1, "memory": "theft", "warn_first": false, "hook": "step-58" } ] }
```
| Field | Type | Rule |
|---|---|---|
| `id` | id | assault, murder, theft, trespass, arson, grave_robbing, heresy, summoning_in_town (code refers to these ids) |
| `severity` | int | heat = severity x 8, notoriety = severity x 2, deed = -severity |
| `bounty_base`, `bounty_per_level`, `bounty_per_item_value` | number | bounty = base + per_level x victim level + per_item_value x item value |
| `hearing_tiles` | number | witnesses inside this radius hear it without a line of sight (0 = sight only) |
| `infamy`, `infamy_notable_mult` | number | Infamy gained per witnessed act, multiplied for a notable victim |
| `memory` | id of `memory_events.json` | the Step 49 memory witnesses get (heresy: `necromancy_seen`) |
| `warn_first` | bool | a guard witness starts an 8 s warning instead of registering at once |
| `hook` | string | which later step calls `crime_commit` for it (informational) |
Validator: none yet (JSON syntax only; `validate_data.py` warns "no schema registered").
