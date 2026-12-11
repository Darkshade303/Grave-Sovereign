# Schema: `threats`

**File:** `datafiles/data/threats.json` (written by `tools/raid/build_raid_data.py` from `world_meta.json`) · **Read by:** `raid_init` (`scr_raid`) · **Owner step:** 53 · **Schema version:** 1

```json
{ "schema": 1, "rows": [ { "id": "src_camp_01", "type": "bandits", "name_key": "raid.src.src_camp_01", "poi": "camp_01", "x": 82, "y": 1414,
  "region": "greymoor_marches", "level_lo": 7, "level_hi": 11, "members": 9, "aggression": 0.74, "raid_cooldown_days": 12, "radius": 330,
  "template": "bandit_raid", "growth": 0.012, "seasons": [] } ] }
```
| Field | Type | Rule |
|---|---|---|
| `id` | id | `src_<poi id>` (rival parties `src_rival_<n>`); unique |
| `type` | string | `bandits`, `monster_pressure`, `undead_plague`, `rival_adventurers`; `crusade` is reserved (`TODO(step-75)`) |
| `name_key` | text key | `raid.src.<id>` in `en_raid.json` |
| `poi`, `region` | ids | the `world_meta.json` point of interest and its region |
| `x`, `y` | int | tile position (0..2047) |
| `level_lo`, `level_hi` | int | 1..100; raiders are made at the middle of the band |
| `members` | int >= 2 | source power = members x average raider strength at that level |
| `aggression` | number 0..1 | sets the raid's strength ratio r = lerp(0.6, 1.6, aggression ^ `raids.ratio_power`) and the daily launch chance |
| `raid_cooldown_days` | int | days between raids of this source |
| `radius` | int tiles | towns within it (straight distance x 1.25) can be targets |
| `template` | id of `raid_templates.json` | which species raid |
| `growth` | number | daily power gain as a share of the first power (cap 1.5 x); monster pressure uses `raids.source.pressure` instead |
| `seasons` | array | empty = all year; else only these seasons (`autumn`, `winter` for plagues) |
Validator: `tools/validate_data.py` schema `threats` (ids, type, template exists, text key, ranges). Planted errors are caught.
