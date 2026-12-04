# Schema: text

**Files:** `datafiles/data/text/<lang>.json` (now: `en.json`) + generated `<lang>_world.json` (Step 11, optional) · **Loaded by:** `data_text_init(lang)` / `data_text_load_files(files)` in `scr_core_text` · **Owner step:** 02 · **Schema version:** 1

## Shape
```json
{
  "schema": 1,
  "debug": {
    "boot": { "title": "Grave Sovereign", "line": "Boot: master seed {seed}, build {build}, save dir {save_dir}" }
  }
}
```
- Nested objects are flattened to dotted keys: `debug.boot.title`. The top-level `schema` key is ignored.
- Leaves must be strings; anything else is an error (`file :: key :: - :: message`).
- A key defined twice across loaded files is an error; the first definition is kept.
- Top-level sections follow system prefixes / content types: `debug`, `ui`, `items`, `spells`, `dlg`, `quest`, … Content rows refer to keys (e.g. `items.rusty_sword.name`), never to raw text.

## Placeholders
- `{name}` → `args[$ "name"]` when `T(key, struct)` is used.
- `{0}`, `{1}` → `args[0]`, `args[1]` when `T(key, array)` is used.
- Unknown placeholder or out-of-range index → left as written, WARN once per key + placeholder. A `{` without `}` is literal text.
- `T(key)` with no args returns the stored string directly (no formatting work).
- Missing key → `[key]`, WARN once per key.

## Encoding
UTF-8 without BOM (a BOM is tolerated). Until the Step 17 text engine, the debug splash uses GameMaker's built-in font (ASCII only).

## Changelog
| Schema | Step | Change |
|---|---|---|
| 1 | 02 | created (`debug.boot.*`, `debug.selftest.*`) |
| 1 | 11 | `world.load.*`, `world.region.none`, `world.zone.*`, `world.map.*` in `en.json`; generated `en_world.json` (`world.region.<id>`, `world.settlement.<id>`, written by `tools/worldgen`) loaded after `<lang>.json` when it exists |
