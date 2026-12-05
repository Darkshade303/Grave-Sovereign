# System: art pipeline and asset runtime (Step 05)

One deterministic path: **declarative Python set + seed → PNG atlas pages + JSON manifest (`datafiles/art/`) → `sprite_add` pages at runtime → stable integer frame handles → draw helpers and animation players.** Art rules: `docs/ART_BIBLE.md`. File format: `docs/schemas/art_manifest.md`.

## Design (Step 05, written before the code)
1. Python sets are registered modules (`tools/art/sets/<name>.py`: `SET`, `DEFINITIONS`, `generate()`); `build.py` builds, validates, packs, gates the preload budget, then writes — nothing is written when anything fails.
2. Per-asset seed = `rng_hash(string_hash(asset_id), 0, global_seed)` (`tools/core_ref.py`); never a sequential draw, so adding an asset never changes another. Global art seed 1009 (`--seed` overrides).
3. No timestamps anywhere; keys sorted; PNGs saved with fixed settings; versions (Python, NumPy, Pillow, zlib) only in the report.
4. Manifest = pages + frame table + animation table + anchors + tint slots + variant groups + reserved `tiles` slot, schema version 1.
5. Runtime indirection: **key → handle** (session-stable) **→ record** (rebuilt by reload) **→ page** (loaded / pending / failed). Reload, variant switch and group unload re-point records/pages, never handles.
6. Hot paths use handles: `asset_draw(h, …)` = array reads + one `draw_sprite_part_ext`; no allocation, no string work.
7. Missing ≠ pending: missing key/page → magenta placeholder + one log line per key; lazy page not loaded yet → draws nothing, logs nothing, counted.
8. Lazy groups load through the Step 02 job queue, one page per frame (Step event only); ref-counted; evicted after `art.unload_after_min` unused game minutes or oldest-first over `art.max_resident_mib`; referenced groups are never evicted.
9. Failure modes handled: missing page/frame, manifest/atlas size mismatch (WARN), `sprite_add` failure, duplicate keys (first wins), bad mirror frames (skipped) — all logged with file + key, never a crash.

## Files
| File | Contents |
|---|---|
| `tools/art/palette.json` | master palette (62 colours, 34 ramps, UI roles, tint grey) — synced with ART_BIBLE §2 |
| `tools/art/palette.py` | loader; `--bible` prints the Bible tables; sync check |
| `tools/art/canvas.py` | indexed canvas + primitives: rect, ellipse, line, polygon, flood fill, selective outline, shade-by-normal, sphere height, ordered dither, quantize, mirror, blit, seeded tileable value noise, ramp recolour |
| `tools/art/atlas.py` | Frame/Anim model, deterministic shelf packer (≤ 2048², 1-px gutter, multi-page), page composer, manifest writer, PNG bytes |
| `tools/art/validate.py` | validators + CLI (check_all `art`) |
| `tools/art/preview.py` | 4× labelled contact sheets (origins marked, tint frames with 4 sample tints), animated GIFs |
| `tools/art/build.py` | CLI entry, set registry, budget gate, index, report |
| `tools/art/selftest.py` | Python selftests (check_all `art-selftest`) |
| `tools/art/sets/{__init__,test,test_lazy}.py` | registry + the two Step 05 sets |
| `tools/art/{blob47,terrain_defs,gen_terrain,gen_nature,tile_render,tile_checks,terrain_preview,nature_preview}.py`, `tools/art/sets/{terrain,nature}.py` | Step 07 terrain + nature kits (contract: `docs/systems/terrain_art.md`) |
| `scr_asset` (Assets) | state, loader, placeholder, manifest validation, ingest, handles, variants, draw/anchor/tint helpers |
| `scr_asset_groups` (Assets) | groups, job loader, eviction, `asset_update`, reload, stats, overlay section, console commands |
| `scr_asset_anim` (Assets) | animation handles, `AnimPlayer` |
| `scr_asset_selftests` (Assets) | 13 GML selftests (fake loader) |
| `scr_dev_art_test` (Debug) | `GameState.ART_TEST` scene |

## Python workflow (PowerShell, any folder)
| Command | Does |
|---|---|
| `python tools\art\build.py` | build every registered set → `datafiles/art/*`, previews + `tools/out/art_build_report.md`; prints SHA-256 per file |
| `python tools\art\build.py --set test` | one set (repeat / commas for more) |
| `python tools\art\build.py --set test --seed 7` | another global seed (writes datafiles — rebuild without `--seed` before committing) |
| `python tools\art\build.py --plant-oversized` | budget-gate demo: must fail with `preload budget exceeded`, writes nothing |
| `python tools\art\validate.py` | validate everything in `datafiles/art` + Bible sync |
| `python tools\art\selftest.py` | Python selftests |
| `python tools\art\build.py --set terrain` / `--set nature` | Step 07 kits: 4 season atlases each (multi-set module) |
| `python tools\art\tile_checks.py` | terrain/nature metadata, blob-47, borders, seams, season-set equality (check_all `art-tiles`) |
| `python tools\art\palette.py --bible` | print the palette tables for ART_BIBLE §2 |
Adding a set: new module in `tools/art/sets/`, name in `REGISTRY`, build. A module defines either `SET` + `DEFINITIONS` + `generate` (one set) or `SETS` + `build_sets(seed, pal, seed_fn)` (several sets with identical keys/layout, e.g. one per season; optional `previews(built, pal, out)`) (Step 07). Animation keys are global (not per variant): declare an animation in one set only; the build refuses duplicates. **No GML change**: the game reads `index.json`. New PNG/JSON files under `datafiles/` are picked up as Included Files when the project is opened (Step 01 finding); commit the `.yyp` change the IDE makes.

## Runtime API (GML)
**Init/frame:** `asset_init(max_resident_mib, load_ms, unload_after_min)` (obj_game Create, after `con_init`), `asset_update()` (Step, after `sched_update`, scope `asset`), `asset_shutdown()` (Clean Up), `asset_reload()` → `{sets, frames, anims, pages, pages_loaded, failed_pages, missing_keys, ms, …}`.
**Frames:** `asset_frame(key)` → handle, `asset_frame_variant(key, variant)`, `asset_frame_exists(key)`, `asset_frame_key(h)`, `asset_frame_status(h)` (0 ready, 1 pending, 2 missing), `asset_frame_part(h, out)` (Step 08: same status; fills `out[0..7]` = page sprite, x, y, w, h, origin x, origin y, flip for `draw_sprite_part` batching — re-read after every art epoch change), `asset_draw_gen()` (Step 15: changes on every page load / free and handle rebind; caches of `asset_frame_part` results compare it), `asset_frame_w/h(h)`, `asset_frame_tint(h)`, `asset_anchor_dx(h, name, [flip])`, `asset_anchor_dy(h, name)`.
**Draw:** `asset_draw(h, x, y, [flip=false], [colour=c_white], [alpha=1], [scale=1])` — origin at (x, y) rounded to whole pixels; flip mirrors around the origin (negative xscale, origin corrected); colour multiplies (tint). One draw call per layer.
**Tint:** `asset_tint_colour("#rrggbb")` → colour (parse at load time).
**Variants:** `asset_set_variant(group, variant)` → changed?, `asset_get_variant(group)`, `asset_variants(group)`.
**Animations:** `asset_anim(key)` → handle, `asset_anim_exists`, `asset_anim_length(a)`, `asset_anim_fps(a)`; `new AnimPlayer()` with `play(anim, [once], [restart=true])`, `update()` (one Step × `rate`), `advance(steps)`, `frame()` → frame handle, `draw(x, y, [flip], [colour], [alpha], [scale])`; fields `rate`, `index`, `finished`, `looping`, `on_event` (`fn(name, frame_index)`; hit-frames arrive as `"hit"`).
**Groups:** `asset_group_request(group)` / `asset_group_release(group)` (ref-counted), `asset_group_ready(group)`, `asset_group_refs(group)`, `asset_pending()` (pending draws last second).
**Validation:** `asset_manifest_validate(doc)` → error lines (pure).

Rules for callers: resolve keys at init/spawn, keep handles; call `asset_draw` only in Draw events; never cache record/page indices (private).

## Groups and lazy loading
- Every set declares `group` + `preload` (index.json). Preload groups load synchronously in `asset_init` and are never evicted.
- `asset_group_request` on an unloaded lazy group → state LOADING, its pages queued, job `asset_load` added (priority 5, owner `asset`). The job loads **one page per Step** inside `sched_update` (never in Draw); a page slower than `art.load_ms` is counted (`slow loads` on F3) — `sprite_add` is synchronous and cannot be split, but no second page loads that frame.
- A group with 0 refs is evictable after `art.unload_after_min` unused game minutes (a draw counts as use) — checked every 30 Steps — or oldest-first at once when resident lazy art > `art.max_resident_mib`. Referenced groups are never evicted; over the cap with only referenced groups → one WARN, overlay line red.
- Game minutes: until Step 12 drives the game clock, `asset_update` uses real seconds × `TIME_SCALE` (`TODO(step-12)`).
- Wiring: Step 15 `actor_create` requests / the destroy flush releases the def's `art_group` (done; `core` = no group, never requested: the always-resident preload art); Step 21's spawner requests before it spawns; Step 45 prefetches when an agent enters the Near tier.

## Reload and the run copy (Step 02 decision applied)
`reload art` re-reads `datafiles/art/` **from the run copy** (`working_directory`, the folder `reload art` prints), not from the project: a running game never reads the project folder (file sandbox on). So:
- **Normal loop:** `python tools\art\build.py` → F5 (the IDE copies `datafiles/` into the run folder).
- **Live loop without restarting:** copy the regenerated files into the printed run folder (or edit/rename them there), then `reload art`.
Reload deletes every page, re-ingests, reloads preload groups and the lazy groups that were resident, keeps refs and active variants, rebinds handles and animations, clears the "logged once" flags (so a still-missing key logs one line again), and emits `asset_reloaded` per set.

## Events (registry: `docs/systems/events.md`)
`asset_reloaded` {set, ms, frames, missing (failed pages)} · `asset_group_loaded` {group, ms} · `asset_group_unloaded` {group}. Payloads come from `evt_scratch()`.

## Console (DEBUG console; registered in every build)
`reload art` · `art list` · `art groups` · `art request <group>` · `art release <group>` · `art unload_after <minutes>` (dev override until restart) · `art variant [group] [variant]` · `art test [on|off]`.

## ART_TEST scene (`art test`)
8 tiles as 3×3 swatches (seams would show) + a grass floor (season variant), the orb animation (10 fps, `land` event counter), the tint shape in grey + 4 colours, the arrow right + mirrored left, the deliberately missing key `test/does_not_exist/base` (magenta placeholder, one log line), the `test_lazy` sigil (drawn only while held with key 2: a draw counts as use, so a released group that is still drawn never unloads; after release it unloads once unused for `art.unload_after_min`, `art unload_after 0.1` ≈ 6 s). Keys: **1** next season, **2** request/release `test_lazy`, **3** orb speed 1×/2×/0.5×, **4** reload art. GUI readout (under the tile row, clear of the F3 overlay): FPS, orb frame, lazy state, pending/s, sprite count, last `reload art` result.

## Overlay (F3)
Two `art:` lines (via `dev_overlay_add_section`, Step 04 extension): preload MiB | lazy MiB / cap | groups ready (red when over the cap); queue | pending/s | missing keys | slow loads (last ms) (orange when a page failed). Sprite counter: `sprite` alive/peak (pages + placeholder + render pixel).

## Selftests
GML (`selftest_register_asset`, 13): `asset.manifest_validate`, `asset.lookup`, `asset.variants`, `asset.mirror_anchor`, `asset.tint`, `anim.timing`, `anim.hit_once`, `anim.once_ends`, `asset.group_refcount`, `asset.evict_oldest`, `asset.cap_referenced`, `asset.revive`, `asset.handle_stable`. Group tests use a fake loader and in-memory manifests (`fake_index`, `fake_docs`) and restore the live state.
Python (`tools/art/selftest.py`, 10): off-palette pixel, alpha/tint rules, size rules, packer (no overlap, gutter, ≤ page, multi-page, order-independent), same seed → same SHA-256 / other seed → other pixels, per-asset seeds, oversized preload set fails the budget (nothing written), palette/Bible sync, manifest validator cases, no timestamps.

## Budgets
| Item | Budget | Measured |
|---|---|---|
| `asset_frame(key)` | one struct lookup, no allocation after the first call per key | — |
| `asset_draw` | array reads + 1 draw call, no allocation | _pending first run_ |
| `AnimPlayer.update` | arithmetic only; events = method calls, no allocation | — |
| `asset_update` | ≈ 0 (counters; eviction scan every 30 Steps over groups) | _pending (F3 scope `asset`)_ |
| lazy load | ≤ 1 page per frame, `art.load_ms` 4 ms target | _pending_ |
| build `test` | < 5 s | 0.2 s (2026-12-03) |
| build `terrain` / `nature` | < 60 s | 7.2 s / 1.9 s (2026-12-04) |
| preload art | ≤ `art.preload_budget_mib` 96 | 18.03 MiB (Step 07: 4 terrain × 4 MiB + 4 nature × 0.5 MiB) |
| resident lazy art | ≤ `art.max_resident_mib` 256 | 0 at boot |
| ART_TEST | FPS ≥ 58 | _pending_ (~260 tile draws/frame) |

## Limits / TODO
- `TODO(step-12)`: eviction clock = real seconds × `TIME_SCALE` until the game clock runs.
- Each `sprite_add` page is its own texture (one texture swap per page change while drawing); keep sets that draw together on few pages.
- Preview fonts come from Pillow's default font (looks may vary by Pillow version; previews are not part of the determinism contract).
