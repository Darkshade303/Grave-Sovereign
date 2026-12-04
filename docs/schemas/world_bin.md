# File format: `overworld.bin` (`NMWB`, format 1)

**File:** `datafiles/world/overworld.bin` · **Written by:** `tools/worldgen/binfile.py` (`generate.py`) · **Read by:**
`tools/worldgen/read_world.py` (Python reference reader), Step 11 GML loader · **Owner step:** 10 · **Format version:** 1

All integers are **little-endian** (GML `buffer_u16`/`buffer_u32` read little-endian on every target). Offsets are bytes
from the start of the file.

## Header (168 bytes for 6 layers)
| Offset | Type | Field | Value |
|---|---|---|---|
| 0 | 4 × u8 | magic | ASCII `NMWB` (`4E 4D 57 42`) |
| 4 | u16 | format_version | 1 |
| 6 | u16 | header_bytes | offset of the chunk index (= 72 + 16 × layer_count = 168) |
| 8 | u32 | width | tiles (2048) |
| 12 | u32 | height | tiles (2048) |
| 16 | u16 | chunk_size | 32 |
| 18 | u16 | chunks_x | width / 32 (64) |
| 20 | u16 | chunks_y | height / 32 (64) |
| 22 | u16 | layer_count | 6 |
| 24 | u32 | generator_version | `GENERATOR_VERSION` in `tools/worldgen/common.py` |
| 28 | u32 | seed | terrain seed (`--seed`) |
| 32 | 32 × u8 | blueprint_sha256 | SHA-256 of the raw bytes of `design/world_blueprint.json` |
| 64 | u32 | flags | bit 0 = Part A terrain, bit 1 = Part B features (object/above/roads), bit 2 = overrides applied |
| 68 | u32 | chunk_raw_bytes | bytes of one decompressed chunk (sum of layer bytes × 1024 = 8192) |
| 72 | 16 × layer_count | layer table | per layer: `name` 12 × u8 ASCII zero-padded · `bytes_per_tile` u8 · reserved u8 (0) · `offset` u16 (byte offset of the layer inside a decompressed chunk) |

Layer table (fixed order, format 1):
| # | name | bytes/tile | offset in chunk | meaning |
|---|---|---|---|---|
| 0 | `terrain` | 1 (u8) | 0 | terrain id = index in the manifest `tiles.blend_priority` (`docs/systems/terrain_art.md`) |
| 1 | `object` | 2 (u16) | 1024 | prop id at its anchor cell (bottom-left footprint) = 1 + index in sorted `tiles.props` names; 0 = none (Part B) |
| 2 | `above` | 2 (u16) | 3072 | above-layer id; 0 = none (Part B) |
| 3 | `variant` | 1 (u8) | 5120 | variant seed byte (Step 08 `map_roll` salt) |
| 4 | `region` | 1 (u8) | 6144 | region id 1..17 (1-based index in the blueprint `regions` list; 0 = none) |
| 5 | `height` | 1 (u8) | 7168 | minimap shading, 0 = deepest sea … 255 = highest peak |

## Chunk index (at `header_bytes`)
`chunks_x × chunks_y` entries of 12 bytes, ordered `ci = cy × chunks_x + cx` (row of chunks by row, north first):
`offset` u32 (absolute file offset of the compressed stream) · `comp_len` u32 · `raw_len` u32 (= `chunk_raw_bytes`).

## Chunk data
Each chunk is **one zlib stream (RFC 1950**, Python `zlib.compress(raw, 6)`) holding all layers back to back in layer-table
order. Inside a layer, tiles are row-major: index `ly × 32 + lx`; u16 values little-endian. Tile (x, y) lives in chunk
(`x >> 5`, `y >> 5`) at `lx = x & 31`, `ly = y & 31`. Streams follow the index in `ci` order with no padding.

GML read of one chunk (Step 11): `buffer_copy(file_buf, offset, comp_len, tmp, 0)` into a buffer of exactly `comp_len`
bytes, then `var raw = buffer_decompress(tmp)`; check `buffer_get_size(raw) == raw_len`; terrain of (lx, ly) =
`buffer_peek(raw, ly*32+lx, buffer_u8)`, object = `buffer_peek(raw, 1024 + (ly*32+lx)*2, buffer_u16)`. One call per
chunk; other chunks are never touched.

## Test file with known contents (`datafiles/world/world_test.bin`)
Written by `python tools\worldgen\read_world.py --write-test` (deterministic): same format, width 64, height 32
(2 × 1 chunks), seed 7, generator_version as above, blueprint_sha256 = 32 zero bytes, flags 0. Contents for every tile
(x, y) (global tile coordinates):
- terrain = `(x + 2·y) mod 23` · object = `x·64 + y` (u16) · above = `65535 − x − y·64` (u16)
- variant = `(x·7 + y·13) mod 256` · region = `1 + (x >> 5)` · height = `(x·4 + y) mod 256`

Pinned check values: chunk (1, 0) tile (lx 3, ly 5) = global (35, 5): terrain 22, object 2245, above 65180, variant 54,
region 2, height 145. The decompressed chunk (0, 0) starts with terrain bytes `00 01 02 03`, its object layer (offset
1024) with `00 00 40 00` (object 0, then 64). Step 11 adds a GML selftest that loads this file and compares every layer
of both chunks with the formulas.

## Failure handling (reader)
Wrong magic, unknown `format_version`, a layer table that differs from format 1, an index entry outside the file,
`raw_len` ≠ `chunk_raw_bytes`, or a zlib error → the Python reader raises `WorldFileError` naming the field / chunk;
the GML loader must log the same and refuse the file (Step 11).

## Changelog
| Format | Step | Change |
|---|---|---|
| 1 | 10 | created |
