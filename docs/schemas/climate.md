# Schema: `climate`

**File:** `datafiles/data/climate.json` · **Loaded by:** `data_register_type("climate", "data/climate.json", weather__validate_row)` in `scr_weather::weather_init` · **Offline check:** `tools/validate_data.py` (`schema_climate`) · **Owner step:** 12 · **Schema version:** 1

One row per world region (ids = `world_meta.json` region ids). Row order = climate index. Weather is a pure function of these rows, the `world_seed` and the block index ([time_weather.md](../systems/time_weather.md) §2), so **changing a row changes the weather history of every save** (no migration needed: nothing is stored).

## File shape
```json
{
  "schema": 1,
  "states": ["clear", "cloudy", "rain", "storm", "fog", "snow", "ash"],
  "rows": [
    { "id": "frostmarch", "archetype": "arctic", "stickiness": 0.7, "season_override": "winter",
      "seasons": {
        "spring": { "weights": { "clear": 15, "cloudy": 25, "storm": 10, "fog": 10, "snow": 40 }, "temp": [-28, -12], "snow": true },
        "summer": { "...": "..." }, "autumn": { "...": "..." }, "winter": { "...": "..." }
      },
      "note": "frozen north: winter all year" }
  ]
}
```

## Fields
| Field | Type | Req | Rule | Meaning |
|---|---|---|---|---|
| `states` | array | – | must equal the `WeatherState` order shown above | documentation / guard |
| `id` | id | yes | unique, a world region id | region |
| `archetype` | string | yes | free text | design label (temperate_wet, arid, arctic, …) |
| `stickiness` | number | yes | 0 .. 0.95 | probability a 3-hour block repeats the previous block's state |
| `season_override` | string | no | spring / summer / autumn / winter | weights and tile art always use this season |
| `seasons.<s>.weights` | object | yes (all 4 seasons) | keys = state names, numbers ≥ 0, sum > 0 | relative chance of each state in a fresh draw (missing state = 0) |
| `seasons.<s>.temp` | [low, high] | yes | numbers, low ≤ high | °C range over the day (coldest ~03:00, warmest ~15:00) |
| `seasons.<s>.snow` | bool | yes | a `snow` weight > 0 needs `true` | snow allowed; while it snows the region shows winter tile art |
| `note` | string | no | – | design note |

Validation (GML `weather__validate_row` = Python `_climate_row`): the rules above; Python also warns when a world region has no row (it then uses `weather.default_region`). Long-run share of a state = its weight / sum (stickiness does not change the mix, only how long spells last).
