# Schema: `structures`

**File:** `datafiles/data/structures.json` · **Loaded by:** `data_register_type("structures", "data/structures.json", bld__validate)` in `scr_bld::bld__load_defs` (ruin styles read directly from the same file) · **Offline check:** `tools/validate_data.py` (`schema_structures` → `tools/structure_defs.py::validate_row`, also checks the art manifests) · **Owner step:** 09 · **Schema version:** 1

## File shape
```json
{
  "schema": 1,
  "clear_families": ["flowers", "tall_grass", "herb", "bones", "bush"],
  "clear_props": ["boulder_small"],
  "ruin_styles": [
    { "id": "ruin_wood", "op": "ruin", "keep": 0.45, "rubble": 0.35, "rubble_props": ["rubble_wood_1"], "furniture_keep": 0.4 }
  ],
  "rows": [
    { "id": "peasant_hut", "culture": "peasant", "tier": 1, "roof_id": "thatch", "mirror": true, "material": "wood",
      "flammability": 0.8, "hp": 250, "ruin_id": "ruin_wood", "burnt_id": "burnt_wood",
      "footprint": ["WWWWW", "W..cW", "Wb.tW", "WODWW"],
      "legend": { "W": {"wall": "wall"}, "O": {"wall": "window"}, "D": {"door": "door"},
                  ".": {"floor": "floor_a", "interior": true}, "c": {"floor": "floor_a", "furniture": "crate", "interior": true} },
      "doors": [ {"at": [2, 3], "facing": "down", "locked": false, "key_id": ""} ],
      "anchors": [ {"type": "bed", "at": [1, 2], "facing": "down"} ],
      "lights": [ {"type": "lamp", "at": [3, 2], "radius": 40, "colour": "#f2d48a", "flicker": 0.2} ] }
  ]
}
```
Coordinates are `[x, y]` footprint cells, (0, 0) = top-left; placement `bld_place(id, x, y)` puts that cell on tile (x, y). Bad rows are skipped and logged as `file :: id :: field :: message`.

## `clear_families`
Array of prop `family` names (from the art manifests' `tiles.props`). A prop of such a family, anchored inside the footprint, does not block placement: it is cleared when the structure is stamped and restored by `bld_remove` (it stays in the "under" snapshot). `clear_props` does the same for single prop names (`boulder_small`). Everything else (trees, larger boulders, ore, gravestones, logs…) blocks. Validated: each family / name must exist in some manifest.

## `ruin_styles[]`
| Field | Type | Req | Range / rule | Meaning |
|---|---|---|---|---|
| `id` | id | yes | unique | referenced by rows' `ruin_id` / `burnt_id`; also the hash salt (`string_hash(id)`) |
| `op` | string | yes | `ruin` \| `burnt` | suffix of the pieces used (`<piece>_ruin`, `<floor>_burnt`, …) |
| `keep` | number | yes | 0–1 | share of wall/window cells that keep a damaged piece (doors never) |
| `rubble` | number | yes | 0–1, keep + rubble ≤ 1 | share that becomes a rubble prop instead; the rest is bare floor |
| `rubble_props` | array of prop names | yes | each a prop in the structure manifests | picked by `rng_hash(wx, wy, salt ^ 0x5BD1E995) mod n` |
| `furniture_keep` | number | yes | 0–1 | share of furniture that survives (as `<prop>_<op>`) |

## `rows[]`
| Field | Type | Req | Default | Range / rule | Meaning |
|---|---|---|---|---|---|
| `id` | id | yes | — | unique | definition id |
| `culture` | string | yes | — | imperial, peasant, frontier, bandit, crypt, cathedral | default kit for walls/floors/doors/furniture |
| `tier` | number | yes | — | integer 1–5 | size/wealth class (Step 11 placement, Step 54 fire) |
| `roof_id` | string | yes | — | a roof style of the art set, or `none` | roof sprite `structure/<id>/roof` (+ `roof_m` when mirror) must exist unless `none` |
| `mirror` | bool | no | false | — | may be placed mirrored |
| `material` | string | yes | — | wood, stone, timber_stone, canvas, thatch | Step 54 fire / Step 20 damage |
| `flammability` | number | yes | — | 0–1 | Step 54 |
| `hp` | number | yes | — | > 0 | structure hit points (0 after ruin/burn) |
| `ruin_id`, `burnt_id` | id | yes | — | a `ruin_styles` id with op `ruin` / `burnt` | damaged states |
| `footprint` | array of strings | yes | — | rectangular, ≤ 16×16; space = not part of the structure | the grid |
| `legend` | object char → cell | yes | — | every non-space char present | see below |
| `doors` | array | no | [] | one entry per door cell | `{at, facing, locked, key_id, target_map?, style?}` |
| `anchors` | array | no | [] | inside the interior mask (except `door_out`) | `{type: bed|seat|work|counter|storage|altar|door_in|door_out, at, facing, job?}` (Step 21/45 NPC use) |
| `lights` | array | no | [] | — | `{type: window|lamp|torch|hearth, at, radius px, colour "#rrggbb", flicker 0–1}` (Step 12) |
| `signs` | array | no | [] | — | `{at [x, y], frame "ui/sign/<kind>"}`: a sign hung on an exposed south wall cell (not a window), drawn with the door leaves (GROUND pass) while the building is intact. Town service buildings: one sign right of the door, guild halls a `ui/sign/guild_banner` on both sides (Step 56 follow-up, art set `guild`) |
| `chimney` | array [x, y] | no | — | inside the footprint | chimney drawn on the roof |
| `note` | string | no | — | — | designer note (ignored) |

Legend cell: `wall` (`"wall"` \| `"window"`, optionally `"<culture>:wall"`), `door` (door style key, e.g. `"door"` or `"frontier:door"`), `floor` (floor key → terrain `<culture>_<key>`), `furniture` (prop key → `<culture>_<key>` if it exists, else `<key>`), `interior` (bool: roof fade + Step 12 indoor light). Door: `locked` needs a `key_id` (key check `TODO(step-31)`); `target_map` = map loaded through this door (`TODO(step-11)`); doors must be on the perimeter.

## Cross-references
| Field | Must exist in |
|---|---|
| wall / window / door pieces, floors, furniture, roofs | art manifests with `tiles.kind == "structures"` (`structures_*`, `furniture`, `props_outdoor`) |
| `ruin_id`, `burnt_id` | `ruin_styles` of the same file |
| `rubble_props` | props of the structure manifests |

## Validator
GML `bld__validate`: types, culture, tier, hp, flammability, styles, rectangular footprint ≤ 16, legend chars, every piece/floor/door frame/roof resolvable in the registry, doors on the perimeter + listed, locked → key_id, anchors inside the interior. Python `structure_defs.validate_row`: the same plus material/facing/light enums, furniture overlap and mirrored roof frames.

## Changelog
| Schema | Step | Change |
|---|---|---|
| 1 | 09 | created (8 ruin styles, 21 rows); `clear_families` added after the first playtest (flowers blocked placement) |
