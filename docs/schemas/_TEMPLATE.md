# Schema: `<plural_snake>` (copy this file to `docs/schemas/<plural_snake>.md`)

**File:** `datafiles/data/<plural_snake>.json` · **Loaded by:** `data_register_type("<plural_snake>", "data/<plural_snake>.json", <validator>)` in `<scr_...>` · **Owner step:** NN · **Schema version:** 1

## File shape
```json
{
  "schema": 1,
  "rows": [
    { "id": "example_row", "field_a": 10, "field_b": "text" }
  ]
}
```
- `id`: required string matching `^[a-z][a-z0-9_]*$`, unique within the file (duplicates: first kept, later rows skipped with an error).
- Bad rows are skipped and logged as `file :: id :: field :: message`; valid rows still load. Never fatal.
- Text the player sees is NOT stored here: store a text key (`"name_key": "items.example_row.name"`) resolved with `T()`.

## Fields
| Field | Type | Req | Default | Range / rule | Meaning |
|---|---|---|---|---|---|
| `id` | id | yes | — | `^[a-z][a-z0-9_]*$`, unique | row id |
| `field_a` | number | no | 0 | ≥ 0 | … |

## Cross-references
| Field | Must exist in |
|---|---|
| _(e.g. `loot_table`)_ | _(e.g. `loot_tables.json`)_ |

## Validator
Function name, what it checks beyond types (ranges, cross-refs, enum values).

## Changelog
| Schema | Step | Change |
|---|---|---|
| 1 | NN | created |
