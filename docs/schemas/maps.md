# Schema: `datafiles/data/maps.json` (data type `maps`)

**Owner:** Step 11 (`scr_world_maps`) · **Validated by:** `world_maps__validate_row` (GML, at load), `tools/validate_data.py` (`schema_maps`) · **Schema:** 1

The registry of every map the world can be on: the overworld and the small maps (interiors, dungeons, special scenes).
A small map's tiles live in its own file (`docs/schemas/map_file.md`); this row says what kind of place it is.

```json
{ "schema": 1, "rows": [
  { "id": "overworld", "kind": "overworld", "source": "world/overworld.bin", "size": [2048, 2048], "indoor": false,
    "season": "world", "persistent": true, "entrances": [],
    "placements": [ { "id": "cave_west", "near": "mournvale", "prop": "stairs_down", "kind": "cave",
                      "target_map": "test_dungeon", "target_entrance": "west" } ] },
  { "id": "test_interior", "kind": "interior", "source": "world/maps/test_interior.json", "size": [20, 14],
    "indoor": true, "season": "none", "persistent": true }
] }
```

| Field | Type | Req | Meaning |
|---|---|---|---|
| `id` | id | yes | map id (`map_enter(id)`, save data, portal `target_map`); `overworld` is required and the only `kind: overworld` row |
| `kind` | string | yes | `overworld` \| `interior` \| `dungeon` \| `special` (reported in `map_entered.kind`) |
| `source` | string | yes | file under `datafiles/` (the bin for the overworld, a map file otherwise); must exist |
| `size` | [w, h] | yes | tiles, 1..2048; a map file's `size` must match |
| `indoor` | bool | yes | weather / light / music hints (Step 12+); `map_entered.indoor`, `world_maps_is_indoor()`, console `map` |
| `season` | string | no | `world` (follows the clock), `none` (no season art swap) — informational until Step 12 |
| `persistent` | bool | no | default true: edits and structures of the map are kept (`maps` save module) |
| `entrances` | array | no | overworld only, reserved (overworld entrances come from `world_meta.entrances`) |
| `placements` | array | no | overworld only, **offline**: read by `tools/worldgen/dressing.py`, which resolves each to tiles near the settlement `near` and writes `world_meta` `portals` / `entrances` / baked `structures`. `{id, near, structure}` bakes a structure (its doors' `target_map` become portals at runtime); `{id, near, prop, kind, target_map, target_entrance}` writes the prop and a portal row. Changing placements needs a world rebuild (`python tools/worldgen/generate.py`). |

## Changelog
| Schema | Step | Change |
|---|---|---|
| 1 | 11 | created: overworld, `test_interior`, `test_dungeon` |
