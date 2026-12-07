# Schema: save file (`saves/<slot>.sav`) — Step 06

Owner: `scr_save`. Files live in `game_save_id + "saves/"`: `slot1.sav`, `slot2.sav`, `slot3.sav`, `auto.sav`, each with
`.bak` (last good copy), and transiently `.tmp` (a save in progress) and `.corrupt` (newest corrupt primary moved aside).

## Byte layout (little-endian)
| Offset | Type | Field |
|---|---|---|
| 0 | 4 bytes | magic `NMSV` |
| 4 | u16 | container format version (`SAVE_FORMAT` = 1) — the layout, not the content |
| 6 | u32 | `H` = header JSON length in bytes (2 .. 1 MiB) |
| 10 | H bytes | header JSON (UTF-8, no terminator) |
| 10+H | u32 | `P` = payload length |
| 14+H | P bytes | payload (below) |
| 14+H+P | u32 | CRC32 (`buffer_crc32`) over bytes 0 .. 14+H+P−1 |
File size = 18 + H + P exactly; anything else is "truncated or extended".

### Payload
| Offset (in payload) | Type | Field |
|---|---|---|
| 0 | u32 | `T` = TOC JSON length |
| 4 | T bytes | TOC JSON, **uncompressed** |
| 4+T | … | sections back to back; each = `buffer_compress` (zlib) of its raw bytes |

TOC = array of `{name, module, kind, offset, length, raw_length, crc}`:
- `name`: `<module>` for the module's JSON section, `<module>.<buffer>` for an attached binary section.
- `kind`: `json` | `bin`. `offset`: from the start of the section area (payload + 4 + T). `length`: compressed bytes.
- `raw_length`: decompressed size (checked after inflating). `crc`: CRC32 of the **compressed** bytes, so a damaged
  section is found (and named) without decompressing anything.

## Header JSON
| Field | Type | Meaning |
|---|---|---|
| `save_version` | int | content version = `SAVE_VERSION` when written; drives the global migration chain |
| `game_version` | string | `GM_version` of the build that wrote it |
| `slot` | string | `1`/`2`/`3`/`auto` |
| `timestamp` | real | `date_current_datetime()` |
| `timestamp_s` | int | seconds since 1970-01-01 local time (exact in JSON; the "Continue" sort key, `timestamp` breaks ties) |
| `timestamp_iso` | string | `YYYY-MM-DDTHH:MM:SS` local, for display |
| `playtime_s` | int | seconds spent in PLAYING (+ DEBUG test scenes) |
| `level` | int | provider `level` (hero level, `stats__header_level`, Step 18) |
| `location` | string | provider `location`, a text key (stub `"test"`, `TODO(step-11)`) |
| `difficulty`, `mode` | string | session (`normal`; Normal / Hard / Hardcore / Ironman rules: Step 82) |
| `world_seed` | int | the game's runtime seed, 1 .. 2³¹−1 |
| `terrain_id` | string | provider `terrain_id` (world file terrain seed + blueprint SHA-256; stub `"none"`, `TODO(step-11)`) |
| `module_versions` | struct | `{module: version}` for every section in the file, pass-through modules included |
Slot lists read only the prefix + header (`save_read_header`, `buffer_load_partial`).

## Versioning
- Container newer than `SAVE_FORMAT`, `save_version` > `SAVE_VERSION`, or any known module's version > its registered
  version → refused: `Saved with a newer version (save v7, this build knows v1)`; the file is never modified.
- Older → migrated in memory (global chain, then each module's chain). v0 = the selftest fixture format (header
  without `terrain_id`/`mode`); the v0→v1 global migration fills them.

## Changelog
| Format / SAVE_VERSION | Step | Change |
|---|---|---|
| 1 / 1 | 06 | created |
| 1 / 2 | 35 | global migration: `spawn.gold` moves to the new module `econ` |
