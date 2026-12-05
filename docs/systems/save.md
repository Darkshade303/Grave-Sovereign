# System: save / load (Step 06)

Versioned container, atomic writes with a last-good backup, a module registry every later system plugs into,
two-phase load, migration chains, the session (world seed, playtime), autosave and the save queue.
Byte layout and header fields: `docs/schemas/save_file.md`.

## Files
| Script asset (IDE folder Save) | Contents |
|---|---|
| `scr_save` | registry, encode/verify/decode/apply, atomic write, slots, queue, session, new game, autosave |
| `scr_save_modules` | core modules (`core_sched`, `core_rng`, `core_ids`) and stubs (`clock`, `flags`, `world_delta`) |
| `scr_save_dev` | console commands, fault tools, DEBUG `test_state` module |
| `scr_save_selftests` | 15 selftests (`selftest save`) |

## Design (the 20 lines)
1. **Layout:** `NMSV` · u16 format · u32 header len · header JSON · u32 payload len · payload · u32 CRC32 of everything before. Payload = u32 TOC len · uncompressed TOC JSON · sections, each `buffer_compress`ed with its own CRC32 (over the compressed bytes).
2. **Write (end of Step, queued):** every module's `save_fn` in load order → JSON section (+ attached binary sections) → pass-through sections of unknown modules → header with `module_versions` → one buffer in memory.
3. Stage 0: if `.sav` is missing and a verified `.tmp` exists (an interrupted save), rename it to `.sav` first.
4. Stage 1 write `X.tmp` · 2 read it back and verify everything (file CRC, header, TOC, every section CRC, size) · 3 if `X.sav` verifies delete `X.bak`, else move `X.sav` to `X.corrupt` (newest only) and keep `X.bak` · 4 rename `X.sav`→`X.bak` · 5 rename `X.tmp`→`X.sav`.
5. Invariant: a verified file exists after every stage; a verified `.bak` is deleted only while a verified `.sav` and a verified `.tmp` both exist.
6. **Load:** first of `X.sav`, verified `X.tmp`, `X.bak` that verifies; a file from a newer build stops the search (refused, never an older fallback). Loads never modify, rename or delete files.
7. **Phase 1** (game untouched): inflate + parse every section, keep unknown modules raw, run global migrations (`SAVE_VERSION`) then each module's `migrate_fn` until current. Any error → message, nothing changed.
8. **Phase 2** (state LOADING): session from the header, every module's `load_fn(data, bufs)` in load order (absent → `load_fn(undefined, {})`), then fix-ups, then `load_finished`. A throw → MENU, session inactive, never half-loaded.
9. **Module lifecycle:** register at boot → `load_fn(undefined)` on every new game (defaults) → `save_fn` per save → `migrate_fn` + `load_fn` per load → optional fix-up.
10. **Ordering:** sort by `order`, ties by name, then a stable topological pass over `after`; a missing dependency or a cycle refuses save and load and is logged (validated at first use, cached until the registry changes).
11. **Migration:** `migrate_fn(data, from, bufs)` returns data at `from+1`; the registry loops. Global `save_register_migration(from, fn(file))` gets `{header, mods}`.

## Failure matrix
| Situation | Result |
|---|---|
| power loss after stage 1 / 2 / 3 | `.sav` still verifies → previous save loads; the stale `.tmp` is overwritten by the next save |
| power loss after stage 4 | `.sav` missing → verified `.tmp` (the new save) loads; the next save promotes it (stage 0) |
| power loss during stage 1 write | `.tmp` fails verification → ignored; `.sav` loads |
| disk full / short write | stage 2 verification fails → `.tmp` deleted, `save_failed`, old files untouched |
| rename fails (stage 4/5) | `save_failed`; stage 4: `.sav` still good; stage 5: verified `.tmp` loads |
| unreadable / corrupt `.sav` | `.tmp` then `.bak`; load says "FROM BACKUP"; all bad → "corrupted", game continues, nothing deleted |
| newer build's file (format, save or module version) | refused with "Saved with a newer version (…)", file untouched |
| unknown module in the file | WARN, raw sections kept, written back on the next save |
| module missing from the file | `load_fn(undefined, {})` → its defaults |
| `load_fn` throws | phase 2 failure → MENU with an error |
| `migrate_fn` throws / no migration | phase 1 failure → nothing changed |
| corrupt `.sav` + valid `.bak`, next save interrupted after `.tmp` verified (stage 2 or 3) | `.tmp` loads; `.bak` untouched (selftest `save.corrupt_primary_interrupted`) |

## Public API (`scr_save`)
- Lifecycle: `save_init(autosave_s, budget_ms)`, `save_set_state_hooks(get_fn, set_fn)`, `save_update(state)` (per Step), `save_process()` (end of Step, after `evt_flush`), `save_shutdown()`.
- Registry: `save_register(module, version, save_fn, load_fn, migrate_fn, order, [after])`, `save_unregister`, `save_register_fixup(module, fn)`, `save_attach_buffer(name, buffer, [size])` (inside `save_fn`), `save_register_migration(from, fn)`, `save_is_registered`, `save_module_names()`.
- Requests: `save_request(slot, [reason])`, `save_load_request(slot)`, `save_autosave_request(reason)`, `save_quicksave()`, `save_quickload()`, `save_continue()`, `save_can_save()` → "" or reason.
- Session: `save_new_game(seed, [difficulty], [mode], [source])` → seed, `world_seed_new()`, `save_session()`, `save_game_active()`.
- Providers: `save_header_provider(field, fn)` (`level`, `location`, `terrain_id`), `save_set_combat_provider(fn)`, `save_in_combat()`.
- Slots: `save_slot_ids()`, `save_slot_normalize`, `save_slot_base`, `save_slot_info(slot)` (header only), `save_read_header(path)`, `save_format_playtime(s)`.
- Scheduler (Step 02 addition): `sched_set_transient_owner(owner, on)`, `sched_is_transient_owner(owner)`: runtime-only timers/jobs (the art loader `asset`) are never saved and survive loads.

## Modules registered
| Module | v | order | Data | Absent / new game |
|---|---|---|---|---|
| `core_sched` | 1 | 0 | `sched_export()` (non-transient timers + jobs, clocks) | game timers/jobs cleared, game clock 0 |
| `core_rng` | 1 | 1 | `rng_export_all()` | streams re-seeded from `world_seed` |
| `core_ids` | 1 | 2 | `global.idgen` | unchanged (ids never move backwards) |
| `clock` | 1 | 10 | `{}` `TODO(step-12)` | — |
| `flags` | 1 | 20 | `{}` `TODO(step-38)` | — |
| `world_delta` | 1 | 30 | `{sections}` + bin `tiles`, `buildings`, `nodes` (u32 count 0) `TODO(step-08)` | — |
| `test_state` (DEBUG) | 1 | 900 | `{counter}` (v0 `{count}` migrates) | counter 0 |

## Session, new game, flow
- `save_new_game`: seed = typed (1..2³¹−1) or `world_seed_new()` (date + `current_time` + `get_timer()` + call counter through `rng_hash`; no `random`). Session reset, pass-through cleared, **`rng_seed_all(seed)`**, every module `load_fn(undefined)` in order, then event `save_new_game_started`. Modules never draw their own entropy.
- DEBUG boot with the menu skipped (`DEV_SKIP_MENU`, false since Step 17 part B; hold Shift at boot to invert it): end of LOADING starts a game from `balance rng.master_seed` (unless autoexec already started/loaded one), then the test scene. `newgame` without a seed is random.
- Saving allowed in PLAYING and PAUSED (and the DEBUG test scenes, which stand in for gameplay until Step 16) with an active game. Playtime and the autosave timer count only in PLAYING (+ test scenes), never in PAUSED/MENU/LOADING.
- Load returns to PLAYING (or to the test scene it was started from).
- Autosave: every `save.autosave_interval_s` (300) of counted time, plus `save_autosave_request(reason)` from shrines `TODO(step-29)`, town entry `TODO(step-11)`, rest `TODO(step-71)`. Never during combat (`save_in_combat()`; provider `TODO(step-19)`, dev `save combat on`): deferred until it clears. Ironman/Hardcore rules `TODO(step-82)`.
- F5 / F9 (system actions `quicksave` / `quickload`): current slot = last manual slot saved or loaded (default 1). `TODO(step-82)`: off in Ironman.
- Saving indicator for the UI: subscribe to `save_started` / `save_finished` (`TODO(step-17)`).
- `continue`: newest valid slot by `timestamp_s` (auto included); corrupt/newer slots skipped with a log line.

## Events (registry: `events.md`)
`save_started {slot}`, `save_finished {slot, ok, ms}`, `save_failed {slot, reason}`, `load_finished {slot}`, `save_new_game_started {world_seed, difficulty, mode}`.

## Console
| Command | Does |
|---|---|
| `save <1|2|3|auto>` | queue a save (runs at the end of this Step: a `;` chain after it runs first) |
| `load <slot>` | queue a load |
| `saves` | each slot: status, file used, level, location, playtime, time, seed, size, header-read and verify ms |
| `save verify <slot>` | every file of the slot (.sav/.tmp/.bak/.corrupt) with header |
| `continue` | load the newest valid slot |
| `newgame [seed]` | new-game hook (no seed = random; logs the seed); from MENU/PAUSED → PLAYING |
| `save autosave [s]` | show / set the autosave interval (runtime only) |
| `save modules` | load order, versions, pass-through modules |
| `pause [on|off]` | PLAYING ↔ PAUSED (Esc too) — in `scr_dev_commands` |
| DEBUG: `save corrupt <slot> [sav|bak|tmp]`, `save crash <1..4>`, `save future <slot>`, `save combat [on|off]`, `save test set <n> | show | rng | failload on|off | module on|off` | fault tools and the dummy module |

## Selftests (`scr_save_selftests`, files in `saves/selftest/`)
`save.round_trip`, `save.corruption` (header, payload, checksum, truncation, too short, bad magic, damaged section with re-signed file CRC), `save.backup_fallback`, `save.interrupt_stages` (1–4), `save.corrupt_primary_interrupted`, `save.migrate_v0`, `save.newer_refused` (save, module, format; no .bak fallback), `save.unknown_passthrough`, `save.order_deps`, `save.rng_continuity`, `save.phase_failures`, `save.format_golden` (writer bytes == independent raw build of the layout), `save.header_read`, `save.world_seed`, `save.header_build`, `save.leaks` (20 cycles, buffer counter stable).
Fixtures (fake v0, golden v1) are built inline by `selftest__save_raw`, so nothing is mirrored to `datafiles/data/dev/fixtures/`.

## Budget
| Item | Budget | Measured |
|---|---|---|
| save with today's modules | < 50 ms (`save.budget_ms`; WARN above) | 11.14 ms for 2.1 KiB / 10 sections (encode 0.65, write+verify 10.49; 2026-12-04); load 1.3 ms |
| per Step idle | `save_update` (a few compares + timer) + `save_process` (one flag test) | — |
| `saves` header read | < 100 ms, no decompression | _pending_ |
Every buffer is counted (`DevRes.BUFFER`); pass-through buffers are freed on new game, on the next load and in `save_shutdown`.

## Checklist for every later step that adds persistent state (the rule)
1. `save_register("<module>", 1, save_fn, load_fn, migrate_fn, order, [after])` from the system's own init (order ≥ 100).
2. **Ids only**, never references; plain JSON-safe data; big arrays as `save_attach_buffer` binary sections, never base64.
3. **Defaults:** `load_fn(undefined, {})` must reset to a new game's state.
4. **Version + migration stub:** bump the version on any format change and add the `from → from+1` branch to `migrate_fn`.
5. **Selftest:** a round trip of the module (and its migration) in the step's selftests.
6. **PROJECT_STATE §8** gets a row (module, version, order, what it stores).

### Module template
```gml
function mysys_init() {
    save_register("mysys", 1, mysys__save, mysys__load, mysys__migrate, 100);
}
function mysys__save() { return { items: util_deep_copy(global.__mysys.items) }; }       // ids only
function mysys__load(_d, _bufs) {
    if (_d == undefined) { global.__mysys.items = []; return; }                         // defaults
    global.__mysys.items = is_array(_d[$ "items"]) ? _d.items : [];
}
function mysys__migrate(_d, _from, _bufs) {
    // if (_from == 1) { ... rename fields ... }                                        // returns data at _from + 1
    return _d;
}
```

## Limits / TODO
- `TODO(step-17)` save/load screens, saving indicator; `TODO(step-79)` settings; `TODO(step-82)` Ironman/Hardcore, robustness audit, per-module isolation of damaged sections (the format already supports it).
- `terrain_id` mismatch between save and world file is not checked yet (`TODO(step-11)`).
- Saves are synchronous (one Step); fine at today's size; Step 81/82 revisit if a save exceeds the budget.
