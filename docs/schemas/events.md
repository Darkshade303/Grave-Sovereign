# Schema: `events`

**File:** `datafiles/data/events.json` (written by `tools/raid/build_raid_data.py`) · **Read by:** `raid_director_init` (`scr_raid_director`) · **Owner step:** 53 B · **Schema version:** 1

```json
{ "schema": 1, "rows": [ { "id": "raid", "name_key": "raid.event.name.raid", "target": "town", "scope": "target", "weight": 7.0, "cooldown_days": 20, "cost": 40,
  "major": true, "effect": "raid", "marker": "raid", "days": 0, "alert": true,
  "elig": { "seasons": [], "no_weather": [], "min_tier": 1, "max_tier": 5 } } ] }
```
| Field | Type | Rule |
|---|---|---|
| `id` | id | unique |
| `name_key` | text key | in `en_raid.json` |
| `target` | string | town, road, region or world (what the handler picks) |
| `scope` | string | `target`: the cooldown counts per town / road / region; `event`: for the event as a whole |
| `weight` | number > 0 | share of the draw among the candidates (raids are also multiplied by World Aggression) |
| `cooldown_days` | int >= 1 | game days |
| `cost` | int >= 0 | tension spent (the director fires at 60; +6 a day) |
| `major` | bool | keeps 2 days from other major events world-wide and 6 in the same region |
| `effect` | string | handler id registered with `raid_director_register(effect, pick, apply)`; later steps add rows and handlers |
| `marker` | string | map icon: raid, plague, festival, caravan, bloodmoon, alarm |
| `days` | int | how long the event stays listed (pin, flag); 0 = nothing to list |
| `alert` | bool | a HUD toast when it starts |
| `elig` | struct | `seasons` (empty = all), `no_weather` (weather names that forbid it), `min_tier`, `max_tier` of the target town |
Validator: schema `events` in `tools/validate_data.py`.
