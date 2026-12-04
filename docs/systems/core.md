# System: core services (Step 02)

Log/assert, seeded RNG streams, event bus, scheduler, data registry, text lookup and utilities. Every later system builds on these; selftests prove them at boot.

## Files and dependency direction
| Script asset (IDE folder) | Prefix | May call |
|---|---|---|
| `scr_core_util` (Core) | `util_` | nothing in the project (macros from `scr_config` only) |
| `scr_core_log` (Core) | `log_`, `assert_` | util |
| `scr_core_rng` (Core) | `rng_` | util, log/assert |
| `scr_core_events` (Core) | `evt_` | util, log/assert |
| `scr_core_sched` (Core) | `sched_` | util, log/assert |
| `scr_core_data` (Data) | `data_` | util, log/assert |
| `scr_core_text` (Data) | `T()`, `data_text_` | util, log/assert, data file loader |
| `scr_core_selftests` (Core) | `selftest_`, `dev_bench_core` | everything above |

Rule: rng/evt/sched/data **never read balance.json themselves**. `obj_game` Create (the composition root) reads tunables with `data_bal()` and passes them in. Nothing calls `random()`, `irandom()`, `random_range()`, `choose()` or `randomise()`; use `rng_*`.

## Init order (obj_game Create)
1. `util_init()` — `global.idgen`
2. `log_init(500)` — rotates `logs/nm.log`, installs `exception_unhandled_handler`
3. `data_init()`, `data_balance_load()`
4. `log_set_ring_size(data_bal("core.log.ring_size", 500))`
5. `rng_init(data_bal("rng.master_seed", 12345))` — pre-game default; Step 06's new-game hook calls `rng_seed_all(world_seed)`
6. `evt_init()`
7. `sched_init(data_bal("core.sched.budget_ms", 1.5), data_bal("core.sched.catchup_cap", 100))`
8. `data_text_init("en")`
9. boot line (master seed, build type, save dir)
9b. Step 03: `input_init()`, `render_init(rq_capacity, rq_margin)`, `cam_init(k, decay, max_px)` (see `input.md`, `camera_render.md`)
1b. Step 04: `dev_prof_init()` right after `log_init` (profiler + leak counters, so later creates are counted).
10. Step 04: `con_init()`, `con_register_builtins()`, `dev_overlay_init()`, `selftest_init()`; DEBUG only: `selftest_register_core()`, `selftest_register_input_render()`, `selftest_register_dev()`, `selftest_run()`, `dev_bench_core()`, `dev_bench_render()`, `con_autoexec()` (see `dev_tools.md`).

Per Step (obj_game Step): `sched_update()` first (real clock += `DT`, real timers, jobs within budget) → state machine → `evt_flush()` → `log_update()` last. Clean Up: `log_shutdown()`.

## Failure modes and error policy
| Situation | DEBUG | Release |
|---|---|---|
| failed `assert_*` | ERROR + callstack, then **throws** | ERROR, returns `false` → caller uses its fallback |
| log file cannot open / lost | IDE Output + ring buffer only, one `show_debug_message` warning | same |
| missing file / invalid JSON | ERROR `file :: - :: - :: reason`, loader returns `undefined` / empty type | same |
| bad content row | ERROR `file :: id :: field :: message`, row skipped, valid rows load | same |
| unknown scheduler callable | `sched_*` returns -1 + WARN; on import WARN + entry dropped | same |
| throwing event handler | caught, ERROR with event + owner, other handlers run | same |
| emit nesting > 8 | assert (throws; caught by the enclosing handler's guard) | ERROR, emit dropped |
| throwing timer / job | ERROR, timer continues (repeater re-armed) / job removed | same |
| missing text key | returns `[key]`, WARN once per key | same |
| uncaught exception | `exception_unhandled_handler` logs ERROR + stack, flushes, shows a message box | same |

## Paths (Included Files)
- All data is read through `data_path(rel)` = `working_directory + rel`, where `rel` is relative to `datafiles/` (e.g. `"data/balance.json"`). The IDE copies `datafiles/` into `working_directory` on every run; an exported build ships the files next to the exe. **A shipped build never reads the project folder.**
- Live reload: `data_reload_all()` (and `data_text_init()`) re-read the `working_directory` copy; after editing a JSON file, re-run (F5) to pick it up. Reading the project's `datafiles/` directly (via `GM_project_filename`, needs the file sandbox disabled in a debug-only config) is **not implemented** — not needed yet; Step 04/05 may add it. Step 85 verifies a sandboxed export.
- Log file: `game_save_id + "logs/nm.log"` (`C:\Users\<you>\AppData\Local\GraveSovereign\logs\nm.log`); previous run kept as `nm.prev.log`. First line = absolute path.

## Public API — util (`scr_core_util`)
- `util_init()`; `global.idgen` (project-wide monotonic ids; saved by module `core_ids`, Step 06).
- Maths: `util_dist(x1,y1,x2,y2)`, `util_dist_sq(...)`, `util_angle(x1,y1,x2,y2)` → degrees [0,360) GM convention, `util_angle_diff(from,to)` → [-180,180), `util_wrap(v,lo,hi)` → [lo,hi), `util_approach(v,target,step)`, `util_inv_lerp(a,b,v)`, `util_remap(v,a1,b1,a2,b2)`; built-ins `clamp`, `lerp` are used directly.
- Easing: `util_ease(Ease.X, t)`; `enum Ease { LINEAR, IN/OUT/IN_OUT × QUAD, CUBIC, SINE, BACK }`; t clamped to [0,1].
- Grid (floor-based, negatives correct): `util_idx(gx,gy,w)`, `util_idx_x(i,w)`, `util_idx_y(i,w)`, `util_px_to_tile(px)`, `util_tile_to_chunk(t)`, `util_tile_in_chunk(t)`.
- Strings: `util_str_is_id(s)` (`^[a-z][a-z0-9_]*$`), `util_str_starts`, `util_str_ends`, `util_str_pad_left(s,width,ch)`, `util_str_join(arr,sep)`.
- Arrays: `util_array_swap_remove(arr,i)` → removed value or undefined (O(1), order not kept), `util_array_lower_bound(arr,value)`; `util_deep_copy(v)`, `util_struct_copy(s)` (shallow).
- Ids: `util_idgen_create(first)`, `util_idgen_next(gen)`, `util_idgen_export(gen)` → `{next_id}`, `util_idgen_import(gen,data)` (never moves backwards).
- Pool: `util_pool_create(factory,[reset])`, `util_pool_acquire(pool)`, `util_pool_release(pool,item)` → false on double/foreign release, `util_pool_free_count(pool)`; counters `pool.created`, `pool.in_use`, `pool.peak`; invariant free = created − in_use. Items get a `__pool_live` field.

## Public API — log/assert (`scr_core_log`)
- `enum LogLevel { DBG, INFO, WARN, ERROR }`; `log_debug/info/warn/error(category, msg)`, `log_write(level, category, msg)`, `log_once(key, level, category, msg)` → Bool.
- Line format: `[  12.345] INFO  category: message` (seconds since start). WARN+ flushes immediately; otherwise ≥ once per second (`LOG_FLUSH_FRAMES` = 60).
- `log_init(ring)`, `log_set_ring_size(n)` (16..10000, clears), `log_set_min_level(level)` (default DEBUG in DEBUG builds, INFO in release), `log_update()`, `log_flush()`, `log_shutdown()`.
- `log_recent(n)` → newest n lines oldest-first, `log_count(level)`, `log_file_path()`, `log_exception_text(ex)`.
- Step 04 (console): `log_seq()` → lines written since boot/resize, `log_ring_line(seq)` → line or undefined once it left the ring, `log_ring_level(seq)`; `log_get_min_level()`, `log_set_category_level(cat, level)` (−1 removes; replaces the global minimum for that category), `log_level_from_name("debug"|"info"|"warn"|"error")` → LogLevel or −1.
- `log_set_expected(flag)`: prefixes lines with `(expected)` and counts asserts as expected (selftests only).
- Asserts: `assert_true(cond,msg)`, `assert_eq(a,b,msg)` (numbers numerically, else same type and `==`), `assert_near(a,b,eps,msg)`, `assert_fail(msg)`, `assert_failure_count()`, `assert_expected_count()`.

## RNG and hashes (`scr_core_rng`) — mirrored bit-exactly in `tools/core_ref.py`
All values are unsigned 32-bit; `M = 0xFFFFFFFF`; every operation is masked; `mul32(a,b) = (a·(b & 0xFFFF) + (((a·((b>>16) & 0xFFFF)) & 0xFFFF) << 16)) & M` (= `a·b mod 2^32`, partial products < 2^48).
- `fmix32(h)`: `h ^= h>>16; h = mul32(h, 0x85EBCA6B); h ^= h>>13; h = mul32(h, 0xC2B2AE35); h ^= h>>16`.
- **`rng_hash(x, y, salt)`** (x, y, salt floored; negatives use their low 32 bits, i.e. two's complement `& M`):
  `h = fmix32((salt & M) ^ 0x9E3779B9); h = fmix32(h ^ (x & M)); h = fmix32(((h + 0x85EBCA6B) & M) ^ (y & M))`. `rng_hash01` = `/ 2^32`.
- **`rng_string_hash(str)`**: FNV-1a 32 over the UTF-8 bytes: `h = 0x811C9DC5; for b: h = mul32(h ^ b, 0x01000193)`.
- **Generator**: xoshiro128** 1.1: `result = rotl(mul32(s1,5),7)·9; t = s1<<9; s2^=s0; s3^=s1; s1^=s2; s0^=s3; s2^=t; s3 = rotl(s3,11)`. Reference state [1,2,3,4] → 11520, 0, 5927040, 70819200, 2031721883, 1637235492.
- **Stream seeding**: `sm = (master & M) ^ rng_string_hash(name)`; 4× `{ sm = (sm + 0x9E3779B9) & M; s[i] = fmix32(sm) }`; all-zero → s0 = 1; gaussian cache cleared.
- Streams: `global.rng.world, .loot, .combat, .ai, .sim, .quest, .cosmetic` (`global.rng_stream_names`), `global.rng_master_seed`. `rng_init(master)`, `rng_seed_all(master)`, `rng_get(name)`, `rng_stream_create(name, master)`, `rng_stream_seed(r, master)`.
- Draws (no allocation): `rng_next(r)` → [0,2^32), `rng_real01(r)` → [0,1), `rng_int(r,lo,hi)` → **both inclusive** (floored, swapped if reversed), `rng_range(r,lo,hi)` → [lo,hi), `rng_chance(r,p)`, `rng_pick(r,arr)` → undefined if empty, `rng_pick_weighted(r,weights)` → index or -1, `rng_pick_weighted_by(r,rows,key)`, `rng_shuffle(r,arr)` (in place), `rng_gauss(r,mean,sd)` (Box–Muller, second value cached).
- State: `rng_state_get(r)` → `[s0,s1,s2,s3,gauss_has(0/1),gauss_val]`, `rng_state_set(r,state)` → Bool; `rng_export_all()` → `{master_seed, streams:{name:state}}`, `rng_import_all(data)` (save module `core_rng`, Step 06).
- Cosmetic-only effects use `global.rng.cosmetic`.

## Public API — events (`scr_core_events`) → rules and registry in `docs/systems/events.md`
`evt_init()`, `evt_on(event, owner, fn, [priority=0])`, `evt_off(event, owner)` → count, `evt_off_owner(owner)` → count, `evt_emit(event, payload)`, `evt_post(event, payload)`, `evt_flush()`, `evt_scratch()` → depth-indexed reusable payload, `evt_subscriber_count(event)`, `evt_queue_length()`. `EVT_MAX_DEPTH` = 8.

## Public API — scheduler (`scr_core_sched`)
- `enum SchedClock { REAL, GAME }`. REAL = seconds, advanced by `DT` in `sched_update()`. GAME = game minutes, advanced **only** by `sched_advance_game(minutes)` (Step 12 clock, Step 45 catch-up).
- Callables: `sched_register(name, fn)` at boot; `sched_has_callable(name)`. Timer callable `fn(args, now, timer_id)`; job callable `fn(state) → true when done`. No closures are stored — name + JSON-safe args/state only.
- Timers: `sched_after(clock, delay, fn_name, [args], [owner])` → id or -1, `sched_every(clock, interval, fn_name, [args], [owner], [first_delay])`, `sched_cancel(id)`, `sched_cancel_name(fn_name)`, `sched_cancel_owner(owner)` (also its jobs), `sched_timer_count(clock)`, `sched_now(clock)`, `sched_tick_real(dt)`.
- Big jumps: due timers fire in (due, id) order with the clock set to each due time; a repeater fires at most `catchup_cap` times per advance, then skips to its next interval after the target (WARN once).
- Jobs: `sched_job_add(fn_name, state, [priority], [owner])` → id or -1, `sched_job_cancel(id)`, `sched_job_count()`, `sched_jobs_run([budget_us])`. Each Step: each job gets at most one slice; highest effective priority first (`priority + aging·Steps waited`, aging 1) so nothing starves; the first slice always runs; stop when `get_timer()` budget (1.5 ms) is used.
- `Scheduler(budget_ms, catchup_cap)` constructor; the game uses `global.sched`. `sched_export()` / `sched_import(data)` → entries dropped or -1 (save module `core_sched`, Step 06). Step 06: `sched_set_transient_owner(owner, on)` / `sched_is_transient_owner(owner)` — runtime-only owners (art loader `asset`) are skipped by export and kept (due shifted by the clock change) by import.

## Public API — data (`scr_core_data`)
- `data_path(rel)`, `data_read_text(rel)` (BOM stripped), `data_load_json(rel)` → value or undefined.
- `data_get(struct, key, default)`, `data_type_name(v)` → number/string/bool/array/struct/null, `data_err(field, msg)`, `data_check(row, field, type, required, errs)` (types: number, string, bool, array, struct, id).
- `data_load_rows(rel, validator)` → `{ok, by_id, ids, errors, schema}` (pure); `data_register_type(name, file, validator)` → rows loaded; `data_unregister_type(name)`; `data_reload(name)`, `data_reload_all()`; `data_row(type, id)`, `data_has`, `data_ids(type)` (shared array — don't modify), `data_count(type)`. Validator: `validator(row, errs)` pushes `data_err`s and/or returns an array of them.
- Balance: `data_balance_load()`, `data_bal("dotted.path", default)` (returns default if missing or of a different type; allocates — call at init/reload, cache in hot paths), `data_balance_ok()`.

## Public API — text (`scr_core_text`)
`data_text_init(lang)`, `data_text_load_files(files)` → errors, `T(key, [args])`, `data_text_has(key)`, `data_text_format(str, args, [key])`. Schema: `docs/schemas/text.md`.

## Selftests (Step 02) — `scr_core_selftests`
41 tests registered by `selftest_register_core()` as `module.case` (`util.math`, `rng.determinism`, `evt.reentrancy`, `sched.jobs`, `data.registry`, `text.format`, …) and run by the Step 04 runner (`docs/systems/dev_tools.md`); the Step 02 force-fail switch was replaced by the manual-only `demo.fail`. Test fixtures: `datafiles/data/selftest/` (`bad_rows.json`, `broken.json`, `text_dup.json`) — deliberately invalid; `tools/validate_data.py` skips this folder.

## Budget
| Operation | Cost target | Measured (VM, `dev_bench_core` line) |
|---|---|---|
| `rng_next` | no allocation | 2.6 µs/draw (2026-12-03, loop overhead included) |
| `evt_emit`, 10 subscribers | no allocation | 10.7 µs/emit |
| `evt_emit`, 0 subscribers | one struct lookup | 1.2 µs/emit |
| boot selftests | ≤ 2 s total, distribution tests ≤ 50,000 draws | 741 ms for 42 tests (slowest: weighted distribution 316 ms) |
| per Step | `sched_update` (timer pop + jobs ≤ 1.5 ms), `evt_flush` (array swap), `log_update` (one counter; file append ≤ 1×/s) | — |
Allocation notes: `evt_post` allocates a shallow payload copy per post; `data_bal` and `T(key, args)` allocate strings — not for hot paths.

## Limits / TODO
- Step 06 done: save modules `core_rng`, `core_sched`, `core_ids`; the new-game hook calls `rng_seed_all(world_seed)` (`docs/systems/save.md`).
- JSON precision: integers < 2^32 survive `json_stringify`/`json_parse` (verified 2026-12-03 by `selftest_rng_state_restore` and `selftest_rng_export_import_all`).
- GML gotchas found in Step 02: a macro name cannot be reused as an enum value (`LogLevel.DBG`, not `DEBUG`); no scientific-notation literals (`1e-9` → `0.000000001`); large hex literals written in decimal to be safe.
- Timer arrays are sorted arrays (insert O(n)); fine for hundreds of timers. Revisit with a heap if Step 45 needs thousands.
