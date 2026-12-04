# Schema: small-map file `datafiles/world/maps/<id>.json`

**Owner:** Step 11 (`scr_world_maps`) · **Validated by:** `world_maps__check_file` (GML, on first entry; errors logged as
`<file> :: <field> :: <message>`, the map is refused and the world stays where it is) and `tools/validate_data.py`
(`validate_small_maps`, same rules) · **Schema:** 1 · **Registered by:** a `maps.json` row whose `source` is this file

A small map (interior, dungeon, special scene) as a character grid plus lists. Hand-written for now (the Step 11 test
maps were produced by a scratch script); later steps may generate them. Ids in the file are **names**, never numbers,
so a rebuilt art set cannot break it.

```json
{ "schema": 1, "id": "test_interior", "size": [20, 14], "base": "void_abyss",
  "legend": { "#": { "terrain": "peasant_floor_a", "wall": "peasant" }, ".": { "terrain": "peasant_floor_a" } },
  "rows": ["####################", "#..................#", "..."],
  "props": [ { "prop": "table_long", "at": [2, 3] } ],
  "structures": [ { "id": "gate_segment", "at": [29, 30], "mirror": false } ],
  "entrances": [ { "id": "front", "at": [9, 12], "facing": "up" } ],
  "portals": [ { "id": "front_door", "kind": "door", "rect": [9, 13, 2, 1], "target_map": "overworld",
                 "target_entrance": "@return", "auto": true } ],
  "note": "free text" }
```

| Field | Type | Req | Meaning |
|---|---|---|---|
| `id` | id | no | must equal the `maps.json` id when present |
| `size` | [w, h] | yes | must equal the `maps.json` row `size` |
| `base` | terrain name | no | terrain of `" "` cells and of legend entries without `terrain` (default `void_abyss`) |
| `legend` | object | yes | one-character keys → `{terrain?, prop?, wall?}`; `wall` = a structure culture: the cell gets that culture's wall piece chosen by the Step 09 wall rule (`bld__wall_piece`, same masks as structure walls) |
| `rows` | [string] | yes | `h` strings of exactly `w` characters, row 0 = top; every character except space must be in the legend |
| `props` | array | no | `{prop, at: [x, y]}` object props placed after the grid (override legend props / walls) |
| `structures` | array | no | `{id, at, mirror?}` — `structures.json` ids placed with `bld_place_unchecked` on the **first** visit only; afterwards the saved state restores them (removals stick) |
| `entrances` | array | yes (≥ 1) | `{id, at, facing}`; `map_enter(id, "")` uses the first one; `facing` down/up/left/right |
| `portals` | array | no | `{id, kind, rect: [x, y, w, h], target_map, target_entrance, auto}`; the focus tile **entering** the rect fires `map_enter(target_map, target_entrance)` (edge-triggered: arriving on a portal does not fire it). `target_entrance` on the overworld = a `world_meta.entrances` id or `"@return"` (the exact spot the map was entered from) |
| `note` | string | no | ignored |

Runtime: the map is built with `map_bulk_set` (no journal), then becomes the active map; edits after that are journaled
and stored by name in the `maps` save module when the world leaves the map. Map files are cached; a load clears the
cache (edit a file, load a save, and the new file is used).

## Changelog
| Schema | Step | Change |
|---|---|---|
| 1 | 11 | created (`test_interior` 20×14, `test_dungeon` 64×48 with two entrances) |
