# PROJECT STATE — Grave Sovereign (project `GraveSovereign`, pack name "NM")
> **Claude: keep this file under ~600 lines.** One line per fact; details go to `docs/systems/<system>.md`; update at the end of every step, part, fix and content pack; chat mode = output the complete file in one code block.

Last updated: `2026-12-04` · after `Step 10 done (Part B overview approved by the owner)` · written by `Claude Code`

## 1. Project meta
| Item | Value |
|---|---|
| Names | working title `Grave Sovereign`; GameMaker project `GraveSovereign` (renamed from `NM` at Step 01, see §16); prompt pack still says "NM" |
| GameMaker | IDE `2026.1.1.34` (LTS 2026) · runtime `2026.1.1.30` (confirmed on the splash) · built-ins are checked against this |
| Work mode | file-capable (Claude Code); Brief §10 file mode |
| Build mode | Debug (`run` from IDE) · VM · target Windows |
| Tooling | Windows 10 Pro 22H2 (build 19045.6466) · Python 3.15.2 · pillow 13.0.0 · numpy 2.5.5 · git 2.32 |
| Paths | project `D:\Dev\Necro\Necro Project creation space\GraveSovereign` · prompt pack `D:\Dev\Necro` · git yes, branch `main`, remote `origin` = `https://github.com/Darkshade303/Grave-Sovereign` · save/log directory `C:\Users\Theo\AppData\Local\GraveSovereign\` |
| Pipeline | Step 01 Included Files probe: `datafiles/data/boot_probe.json` written on disk, not via IDE → OK: the IDE auto-registers files found in `datafiles/` as Included Files when the project is opened (it rewrites the `.yyp`; commit that change). No extra IDE steps needed. · regenerate/reload workflow: `docs/DEV_GUIDE.md` |
| Versions | `SAVE_VERSION` 1 (content) · `SAVE_FORMAT` 1 (container, `scr_save`) · runtime `world_seed` per game (Step 06; DEBUG boot = `rng.master_seed`) · terrain seed 1337 (`design/world_blueprint.json`) · world baseline hash (Part A) `fc49e082…9802e` (`overworld.bin`, format NMWB 1, generator 1) · art manifest `version` 1 (index + per set), art seed 1009, terrain/nature `tiles` version 1 (Step 07), structures `tiles` (Step 09) · `structures.json` schema 1 · `world_delta.buildings` format 1 · data manifest versions n/a |

## 2. Locked decisions
Authoritative: Master Brief §3 (copy: `CLAUDE.md`, with a one-line note on the project name). Approved changes since Step 01: project/asset name `GraveSovereign` instead of `NM` (§16). Extra GM objects or rooms beyond `obj_boot`, `obj_game`, `rm_boot`, `rm_game`: none.

## 3. Step progress
| Step | Status | Date | Notes (what exists, selftests, caveats) |
|---|---|---|---|
| `01 project-bootstrap` | `Done` | 2026-12-03 | Acceptance tests 1–10 pass: boots at 3× (1440×810), splash correct, 60/60 FPS, LOADING→MENU, 1-px green view frame crisp (fixed: zero-height filled rects drew nothing → stretched `px_sprite`), datafiles OK, Alt+Enter OK, `obj_game: cleanup`, `check_env.py` ENV OK + FAIL path, `tools/out/` ignored. IDE assets added by Claude via `.yy` edits (user request). |
| `02 core-services` | `Done (2b/3 pending)` | 2026-12-03 | util, log/assert, rng (xoshiro128**), events, scheduler, data registry + balance, text `T()`. First run: 42/42 selftests PASS in 741 ms, no compile errors, no unexpected WARN/ERROR; GML RNG outputs match `tools/core_ref.py`; bench rng 2.6 µs, emit(10) 10.7 µs, emit(0) 1.2 µs. Two compile fixes: `LogLevel.DEBUG`→`DBG` (macro clash), `1e-9`→`0.000000001`. Still to tick: 2b (`nm.prev.log` after a 2nd run), 3 (forced fail). |
| `03 input-camera-render` | `Done` | 2026-12-03 | input actions + context stack + buffers/repeat/chords + hot-plug + rebinding model (`input.json`, 30 actions, 0 conflicts); integer world scale + letterbox via Post Draw; integer GUI scale via `display_set_gui_maximise`; camera follow/bounds/shake/pixel snap; 7 render passes; counting-sort y-queue; DEBUG test scene `RENDER_TEST`; 15 new selftests. First F5 (2026-12-03): compiles, scene renders at 3× 1440×810, 60 FPS, mouse readouts correct; v1 budgets missed (input 0.330 ms, rq sort 0.504 ms/59) → v2: rq sort 0.008 ms ✓, cam ≤ 0.018 ms ✓, input 0.24–0.26 ms (still > 0.1, reported, KI-004); fps_real ~600. Verified by screenshots: 2× and 3× layouts, shake, UI context blocks gameplay. Boot: **57 passed, 0 failed (822 ms)**, no unexpected WARN/ERROR, no GUI-maximise warning; bench rq 500 sort+dispatch 0.488 ms ✓; binding conflicts 0. 470 squares: 60 FPS (fps_real 172). ui_accept counts in the UI context. Not checked by the user: F11/Alt+Enter, 4× window, gamepad (none connected). |
| `04 dev-console-and-checks` | `Runs; acceptance in progress` | 2026-12-03 | console (registry, two-word names, typed args, quotes, `;`, aliases, exec, autoexec, recursion limit 4, history, Tab completion, log lines), 16 built-in commands, F3 overlay (FPS/1% low, per-system ms, leak counters, memory estimate, selftest badge), profiler, selftest runner (`module.case`, prefix runs, manual-only `demo.fail`, `dev/selftest_last.txt`), 10 new selftests (66 + 1 manual); Python `gml_lint.py` (L01–L09 + `--selftest` 18/18), `validate_data.py`, `check_all.py` → ALL OK. Step 02/03 tests renamed to `module.case`; boot hook and every `TODO(step-04)` removed. First F5 (2026-12-03): compiles, **SELFTEST: 66 passed, 0 failed (0.86 s)**, no unexpected WARN/ERROR, console font `consola.ttf` loaded, bench unchanged (rq sort+dispatch 0.485 ms). Interactive checklist (console, overlay, aliases, tools) not reported yet (KI-005). |
| `05 art-pipeline-and-asset-runtime` | `Done` | 2026-12-03 | Python `tools/art/` (palette 62 colours/34 ramps, canvas primitives, shelf packer, validators, previews, build with preload budget gate, 10 Python selftests); sets `test` (orb anim 8 f, 8 tiles + 4 season variants, tint humanoid shape, mirrored arrow) and `test_lazy` (sigil 16 f, lazy group); `docs/ART_BIBLE.md` synced with `palette.json`; GML runtime (handles, variants, mirror/anchors/tint, AnimPlayer, ref-counted lazy groups via the job queue, eviction, `reload art`, F3 `art:` lines), ART_TEST scene, 8 `art`/`reload art` commands, 13 GML selftests (79 + 1 manual). Verified: build deterministic (identical SHA-256 twice), `--plant-oversized` fails and writes nothing, `check_all` ALL OK, `-W error::DeprecationWarning` clean. First F5 (2026-12-03, after 2 compile fixes: `_sk` scope warning, `fps` built-in field GM1008): **SELFTEST: 79 passed, 0 failed (0.91 s)**, asset init 2 sets / 38 frames / 1 of 2 pages (lazy not loaded) in 3.8 ms, no unexpected WARN/ERROR. ART_TEST verified by the user (2026-12-03): tiles seamless, orb anim, grey + 4 tints, R/L mirror, magenta placeholder + one WARN, lazy sigil request (1.77 ms load) / release / unload, seasons, orb speed, `reload art`; F3: asset 0.005 ms, FPS 60 (1% low 58). Two scene fixes after first look: readout moved clear of the F3 overlay; sigil drawn only while held (a draw counts as use). |

| `06 save-load-architecture` | `Done (checklist partly reported)` | 2026-12-04 | Container `NMSV` (u16 format, header JSON, uncompressed TOC, per-section `buffer_compress` + `buffer_crc32`, file CRC32); atomic write (tmp → verify → rotate bak / move corrupt aside → rename) with stage-0 recovery and fault injection; load `.sav` → verified `.tmp` → `.bak`; two-phase load (phase 2 in LOADING, failure → MENU); registry with order + `after` (cycle/missing checks), unknown-module pass-through, global + per-module migrations; modules `core_sched`, `core_rng`, `core_ids`, stubs `clock`, `flags`, `world_delta` (3 bin sections), DEBUG `test_state`; session + `world_seed_new` + new-game hook; autosave timer/triggers/combat deferral; queue at end of Step; F5/F9; Esc pause; 16 selftests; `check_all` ALL OK (lint 0/0). First F5 (2026-12-04): compiles, 94/94 selftests pass; quicksave failed on the 1970 date conversion → fixed + `save.header_build` test; after the fix (2026-12-04): **SELFTEST 95 passed, 0 failed**; F5/F9 in the test scene: save 2.1 KiB file, 10 sections, **11.14 ms** (encode 0.65, write+verify 10.49; budget 50), load 1.27–1.30 ms, buffers alive 0 (peak 11), `save` scope avg 0.026 ms. Acceptance tests 1–14 not reported one by one. |
| `07 terrain-and-nature-art` | `Done` | 2026-12-04 | Python only (no GML change). Blob-47 module (mask N=1…NW=128, corner needs both edges: E+S=20, E+S+SE=28, S+SE=16; 47 shapes from one NE quadrant by mirroring); 23 terrains × 8 seamless variants (shared toroidal border ring, weights 0.30…0.03), overlays per edge style (tufts/ripples/drifts/chips), deep/shallow water + lava 4 frames (3/3/4 fps), foam blob-47 × 4; 59 nature props (trees with canopy `above`, bushes, boulders 16/32/48, flowers ×6, reeds, tall grass, thorns, logs/stump, ore 6×2, herbs ×3, ripples 4 f, bones, skull, gravestones ×4) with depleted/burnt by operations; 4 season atlases per kind (`terrain_*`, `nature_*`, remap tables, winter snow cover); 8 metadata fields in manifest `tiles`; `tile_checks.py` (+ check_all `art-tiles`), 9 new Python selftests (19/19); builds deterministic (identical SHA-256 twice; seed 7 changes all 16 files), terrain 7.2 s, nature 1.9 s, preload 18.03/96 MiB; `check_all` ALL OK; `-W error::DeprecationWarning` clean. 15 preview defects fixed (log in `terrain_art.md`). First F5: 2 duplicate-animation errors per nature season set → fixed (KI-008); second F5: all 10 sets 0 errors, season switch to winter OK. |
| `08 tilemap-and-chunk-renderer` | `Runs; checklist pending` | 2026-12-04 | Map model (chunk-major 8 KiB buffers: terrain/variant/flags/cost/object/above; padding to 32 with void; shift accessors; OOB defaults), tile-def registry from manifest `tiles` (arrays per id, magenta fallback, 10-bit weighted variant LUT), derived flags/cost + footprints, per-chunk version, edits with border dirtying (1/2/4 chunks) + de-duplicated journal → `world_delta.tiles`, `map_tiles_changed`; renderer: 512² surfaces without depth, resumable time-sliced bakes (37 units, ≤ 2 bakes and 3 ms per frame), visible-first queue, LRU 64, flat-colour fallback, loss recovery, neighbour-residency re-queue, animated pass under the surface, canopy lists, prop overhang across chunk edges; MAP_DEMO 256² + 9 commands + 600-frame bench + 2048² stress; 12 selftests (→ 107 + 1 manual); input action `sprint`. Checks: `check_all` ALL OK (lint 0/0, 42 files); weight test outcome mirrored in Python (worst 3.0 % of ±5 %). First F5 (2026-12-04): compiles, **107 passed** (badge), Feather 0 errors / 0 warnings / 1 suggestion GM2061 (`??`; the 4 Step 08 sites now use `??`). MAP_DEMO (2026-12-04): 60 FPS (1 % low 59), seamless chunk borders, winter re-bake progressive, `map set dirt` blends, `map stress` 32.61 MiB / bakes 21.3 ms avg / no leak, `map bench` 16.67 avg / 16.77 p99 / 16.89 worst ms; **animated pass 1.04 ms for 535 water tiles (budget 0.6)** (KI-010) → fixed with per-chunk frozen vertex buffers (+ selftest `map.anim_vbuffers` → 108), verified 2026-12-04: 108 passed, anim 2,258 ops 0.078 ms, water/shores correct, season cycle re-bakes, `map stress` no leak (vbuffers 165 before/after), F11 → 36 surfaces lost and re-baked (one hitch, 1 % low 26). Not yet reported: renamed manifest. Not yet reported: `chunks free`, F11, renamed manifest. |
| `09 structures-art-and-system` | `Done (playtested; last perf change unmeasured)` | 2026-12-04 | Data `structures.json` (8 ruin styles, 21 definitions: 13 buildings across all 6 cultures + 8 outdoor props) + schema doc, validated in Python (`validate_data` → `structure_defs.validate_row`, art references) and GML (`bld__validate`). Art: 8 sets (`structures_<culture>` ×6, `furniture`, `props_outdoor`), 9380 frames total in 18 sets, preload 20.91/96 MiB, deterministic (identical SHA-256 ×3), previews reviewed and iterated (hip roofs rebuilt from planes, mirrored `roof_m`, ruin floors). Runtime `scr_bld` (+ `_render`, `_selftests`): stamp through journaled `map_set_*`, floors as interior terrains, registry with per-chunk lists, ruin/burnt by position hash, doors (closed/open/locked, collision swap without re-bake, 3-frame leaf), roof fade with 4-corner hysteresis, Step 12 hooks, `world_delta.buildings` + module `structures`; 11 console commands; MAP_DEMO walk mode (key 5) + E doors; 10 selftests (→ 118 + 1 manual) incl. Python↔GML plan parity. `check_all` ALL OK (lint 0/0, 45 files), `-W error::DeprecationWarning` clean. Playtest 2026-12-04: compiles; 117/118 (save_roundtrip read order) → fixed; houses place, roofs fade, doors work; fixes from play: clutter (`clear_families`/`clear_props`) no longer blocks, centred placement + red refusal flash, precompiled layouts, batched `map_set_block`; `bld stress 250` avg 0.33 ms (max 3.59 ms before the batch write; owner accepted). 120 selftests after the fixes (re-run pending). |
| `10 world-generator` | `Done` | 2026-12-04 | Python only. Part A (approved 2026-12-04): 17 regions, fBm + warp, sea + drain slope, coarse hydrology, ≤ 14 lakes, 16 rivers with fords, terrace cliffs + ramps, border band, connectivity; NMWB writer/reader + `world_test.bin`. Part B: 35 settlements (1/5/9/12/8, Solenne/Halvern/Mournvale first, `near` hints, footprints/squares/gates/walls), roads (coarse A* + corridor refine, cobble/dirt, 143 edges, 28 fords, graph in meta), 60 dungeons, 12 camps, 34 ruins, 88 nests, 40 shrines, 131 resource zones (682 props), 394 spawn zones (every level ≥ 3), start-area table all PASS, overrides with file/index/field errors and re-checks. Seed 1337 full build 32 s, SHA-256 `d10e88ac…` identical twice; seed 1338 passes; `validate.py` round trip equal; truncated file fails loudly; `selftest.py` 10/10; `check_all` ALL OK; `-W error::DeprecationWarning` clean. Fixes during Part B: Gallows Hill ring rounding + cone (seed 1338), fishing props off fords. Owner approved the Part B overview 2026-12-04. |

## 4. File inventory
| Path | Purpose | Owner step |
|---|---|---|
| `GraveSovereign.yyp` | project file: 24 script folders (Scripts + 23), 5 resources, room order rm_boot → rm_game | 01 |
| `scr_config` (script, folder Core) | macros, `enum GameState`, `util_state_name` | 01 |
| `obj_boot` (object) | Create: make `obj_game`, `room_goto(rm_game)` (only room_goto) | 01 |
| `obj_game` (object, persistent) | Create/Step/Draw/Draw GUI/Clean Up: state machine, temp window+GUI sizing, splash | 01 |
| `rm_boot`, `rm_game` (rooms) | 480×270, viewport 0 visible 480×270; `obj_boot` only in `rm_boot` | 01 |
| `options/main`, `options/windows` | game options (see §16 for values) | 01 |
| `scr_core_util`, `scr_core_log`, `scr_core_rng`, `scr_core_events`, `scr_core_sched`, `scr_core_selftests` (scripts, folder Core) | core services + boot selftests | 02 |
| `scr_core_data`, `scr_core_text` (scripts, folder Data) | data registry, balance getter, text `T()` | 02 |
| `datafiles/data/balance.json`, `datafiles/data/text/en.json` | tunables; English text | 02 |
| `datafiles/data/selftest/*.json` | deliberately invalid selftest fixtures (validators must skip this folder) | 02 |
| `docs/systems/core.md`, `docs/systems/events.md`, `docs/schemas/_TEMPLATE.md`, `balance.md`, `text.md` | core docs, event registry, schema docs | 02 |
| `tools/core_ref.py` | bit-exact Python mirror of `rng_hash`, `rng_string_hash`, xoshiro128**, stream seeding | 02 |
| `scr_input` (script, folder Input) | input actions, contexts, devices, rebinding model | 03 |
| `scr_render`, `scr_render_rq`, `scr_cam` (scripts, folder Render) | layout/scale/present/conversions/passes; y-sort queue; camera | 03 |
| `scr_render_selftests` (script, folder Render) | Step 03 selftests (render, rq, cam, input) | 03 |
| `scr_dev_render_test` (script, folder Debug) | RENDER_TEST scene + `dev_bench_render` | 03 |
| `obj_game` Post Draw (`Draw_76.gml`), Async – System (`Other_75.gml`) | present app surface; gamepad hot-plug | 03 |
| `datafiles/data/input.json` | bindings + input settings | 03 |
| `docs/systems/input.md`, `docs/systems/camera_render.md`, `docs/schemas/input.md` | Step 03 docs | 03 |
| `scr_dev_prof`, `scr_dev_console`, `scr_dev_commands`, `scr_dev_selftest`, `scr_dev_selftests` (scripts, folder Debug) | profiler/counters/overlay; console; built-in commands; selftest runner; Step 04 tests | 04 |
| `tools/gml_lint.py`, `tools/validate_data.py`, `tools/check_all.py`, `tools/fixtures/lint/L01..L09/{bad,good}` | static checks + linter fixtures | 04 |
| `docs/systems/dev_tools.md`, `docs/DEV_GUIDE.md` (full) | dev tools reference; everyday how-to, hotkeys, what to paste | 04 |
| `scr_asset`, `scr_asset_groups`, `scr_asset_anim`, `scr_asset_selftests` (scripts, folder Assets) | asset runtime: handles/draw/variants; groups/loader/eviction/reload/commands; AnimPlayer; Step 05 tests | 05 |
| `scr_dev_art_test` (script, folder Debug) | ART_TEST scene | 05 |
| `tools/art/{palette.json,palette.py,canvas.py,atlas.py,validate.py,preview.py,build.py,selftest.py}`, `tools/art/sets/{__init__,test,test_lazy}.py` | art pipeline (see `docs/systems/art.md`) | 05 |
| `datafiles/art/index.json`, `{test,test_lazy}_manifest.json`, `{test,test_lazy}_atlas_0.png` | generated art (committed; source of truth) | 05 |
| `docs/ART_BIBLE.md`, `docs/systems/art.md`, `docs/schemas/art_manifest.md` | art rules, system doc, manifest schema | 05 |
| `tools/art/{blob47,terrain_defs,gen_terrain,gen_nature,tile_render,tile_checks,terrain_preview,nature_preview}.py`, `tools/art/sets/{terrain,nature}.py` | terrain + nature kits, checks, previews (`docs/systems/terrain_art.md`); `atlas.py`/`build.py` gained multi-set modules + `tiles` slot | 07 |
| `datafiles/art/{terrain,nature}_{spring,summer,autumn,winter}_{manifest.json,atlas_0.png}` | generated season atlases (committed; source of truth) | 07 |
| `docs/systems/terrain_art.md` | terrain/nature contract: ids, blend order, bitmask, metadata, props, draw rules, seasons, fix log | 07 |
| `scr_map`, `scr_map_defs`, `scr_chunk`, `scr_map_selftests` (scripts, folder World) | map model + journal; tile-def registry; chunk renderer; 12 selftests | 08 |
| `scr_dev_map_demo` (script, folder Debug) | MAP_DEMO scene, `map *` / `chunks *` commands, bench, stress | 08 |
| `docs/systems/tilemap.md` | design, storage + memory math, registry layout, version contract, budgets | 08 |
| `scr_bld`, `scr_bld_render`, `scr_bld_selftests` (scripts, folder World) | structures runtime; passes + debug + `bld`/`door` commands; 10 selftests | 09 |
| `datafiles/data/structures.json`, `docs/schemas/structures.md`, `docs/systems/structures.md` | structure definitions + ruin styles; schema; system doc | 09 |
| `tools/structure_defs.py`, `tools/art/{gen_structures,structures_preview}.py`, `tools/art/sets/structures.py` | shared stamp rules/validation/parity table; structure kits, roofs, props; previews; 8 sets | 09 |
| `datafiles/art/{structures_{imperial,peasant,frontier,bandit,crypt,cathedral},furniture,props_outdoor}_{manifest.json,atlas_0.png}` | generated structure atlases (committed; source of truth) | 09 |
| `scr_save`, `scr_save_modules`, `scr_save_dev`, `scr_save_selftests` (scripts, folder Save) | save core; core/stub modules; commands + fault tools + `test_state`; 15 selftests | 06 |
| `docs/systems/save.md`, `docs/schemas/save_file.md` | save design, failure matrix, API, module template + checklist; byte layout | 06 |
| `tools/worldgen/{common,blueprint,noise,cc,hydro,terrain,roads,features,overrides,binfile,overview,report,generate,validate,read_world,selftest}.py` | world generator (Parts A + B), reader, checks | 10 |
| `design/world_blueprint.json`, `design/world_overrides.json` | world blueprint (hand-edited source); overrides (empty, examples) | 10 |
| `datafiles/world/overworld.bin`, `world_meta.json`, `world_test.bin` | generated world (committed; source of truth); reader test file with known contents | 10 |
| `docs/systems/worldgen.md`, `docs/schemas/{world_bin,world_blueprint,world_meta}.md` | design, Part A/B results and stage notes; byte format; blueprint/overrides schema; meta schema | 10 |
| `datafiles/{art,world,audio}/.gitkeep`, `docs/schemas/.gitkeep` | empty folder placeholders | 01 |
| `CLAUDE.md` | Master Brief copy + project-name note | 01 |
| `design/GAME_DESIGN.md` | design bible copy (canonical numbers) | 01 |
| `docs/PROJECT_STATE.md`, `docs/DEV_GUIDE.md` (stub), `docs/systems/bootstrap.md` | project memory and docs | 01 |
| `tools/check_env.py` | environment check (Python/pillow/numpy, project files, script folders, .gitignore) → `ENV OK` (Step 02: checks balance/en/core docs instead of the probe) | 01 |
| `tools/requirements.txt` | `pillow>=11.0`, `numpy>=2.0` | 01 |
| `.gitignore`, `.gitattributes` | IDE-generated + `tools/out/`, `__pycache__/`, `*.pyc`, `.venv/` (datafiles NOT ignored) | 01 |

## 5. Public API index
**Bootstrap** → `docs/systems/bootstrap.md`
- `util_state_name(state)` → String — readable `GameState` name
- `obj_game` methods (controller-internal): `state_change(new)`, `state_enter(s)`, `state_exit(s)`, `splash_build()`, `splash_draw()` (Step 03 removed `window_fit`, `gui_update`)

**Core** → `docs/systems/core.md` (full signatures)
- util: `util_init`, `util_dist[_sq]`, `util_angle`, `util_angle_diff`, `util_wrap`, `util_approach`, `util_inv_lerp`, `util_remap`, `util_ease(Ease,t)`, `util_idx[_x|_y]`, `util_px_to_tile`, `util_tile_to_chunk`, `util_tile_in_chunk`, `util_str_is_id|starts|ends|pad_left|join`, `util_array_swap_remove`, `util_array_lower_bound`, `util_deep_copy`, `util_struct_copy`, `util_idgen_create|next|export|import`, `util_pool_create|acquire|release|free_count`
- log: `log_debug|info|warn|error(cat,msg)`, `log_write`, `log_once(key,level,cat,msg)`, `log_flush`, `log_update`, `log_shutdown`, `log_recent(n)`, `log_count(level)`, `log_file_path`, `log_exception_text`, `log_set_ring_size`, `log_set_min_level`, `log_get_min_level`, `log_set_category_level(cat,level)`, `log_level_from_name`, `log_seq`, `log_ring_line(seq)`, `log_ring_level(seq)` (04), `log_set_expected`; assert: `assert_true|eq|near|fail`, `assert_failure_count`, `assert_expected_count`
- rng: `rng_init`, `rng_seed_all(master)`, `rng_get(name)`, `rng_stream_create(name,master)`, `rng_stream_seed`, `rng_next`, `rng_real01`, `rng_int(r,lo,hi)` (inclusive), `rng_range(r,lo,hi)` ([lo,hi)), `rng_chance`, `rng_pick`, `rng_pick_weighted`, `rng_pick_weighted_by`, `rng_shuffle`, `rng_gauss`, `rng_state_get|set`, `rng_export_all`, `rng_import_all`, `rng_hash(x,y,salt)`, `rng_hash01`, `rng_string_hash(str)`, `rng_mul32`, `rng_fmix32`
- events: `evt_init`, `evt_on(event,owner,fn,[prio])`, `evt_off(event,owner)`, `evt_off_owner(owner)`, `evt_emit`, `evt_post`, `evt_flush`, `evt_scratch`, `evt_subscriber_count`, `evt_queue_length`
- sched: `sched_init`, `sched_register(name,fn)`, `sched_has_callable`, `sched_after|every(clock,...)`, `sched_cancel|cancel_name|cancel_owner`, `sched_now(clock)`, `sched_tick_real`, `sched_advance_game(minutes)`, `sched_update`, `sched_job_add|cancel|count`, `sched_jobs_run`, `sched_export`, `sched_import`, `sched_timer_count`; constructor `Scheduler(budget_ms, cap)`
- data: `data_init`, `data_path(rel)`, `data_read_text`, `data_load_json`, `data_get(s,key,default)`, `data_type_name`, `data_err`, `data_check`, `data_load_rows`, `data_register_type(name,file,validator)`, `data_unregister_type`, `data_reload`, `data_reload_all`, `data_row(type,id)`, `data_has`, `data_ids`, `data_count`, `data_balance_load`, `data_bal(path,default)`, `data_balance_ok`
- text: `data_text_init(lang)`, `data_text_load_files`, `T(key,[args])`, `data_text_has`, `data_text_format`
- selftest/dev: `selftest_register_core`, `dev_bench_core` (runner: Debug, below)

**Input** → `docs/systems/input.md`
- `input_init|update|shutdown|reset_states|on_async_system`, `input_pressed|held|released|value|x|y|buffered|consume|repeat|nav_x|nav_y(id)`, `input_action_exists`, `input_action_is_pointer`, `input_poll_us`
- contexts: `input_ctx_push(ctx,owner)`, `input_ctx_pop(owner)`, `input_ctx_top|depth|name|describe`; devices: `input_device_active|name`, `input_pad_index`, `input_pad_last_event`
- rebinding: `input_bind_get|set|conflicts|reset|reset_all`, `input_overrides_save|load|path`

**Render / camera** → `docs/systems/camera_render.md`
- render: `render_init(cap,margin)`, `render_shutdown`, `render_layout_create|compute`, `render_update_window`, `render_window_best_multiple|set_multiple|multiple`, `render_set_gui_scale_override`, `render_scale|offset_x|offset_y|window_w|window_h|gui_w|gui_h|gui_scale`, conversions `render_win_to_view_*|view_to_win_*|win_to_gui_*|gui_to_win_*|world_to_win_*|win_to_world_*|world_to_gui_*`, `render_win_outside`, `render_update_mouse`, `render_mouse_win|view|world|gui_x/y`, `render_mouse_outside`, `render_register(pass,owner,fn,[order])`, `render_unregister_owner`, `render_pass_count`, `render_draw_world|draw_gui|present`, `render_rq`, `render_rq_us`, `render_px_sprite`, `render_rect`, `render_rect_outline`
- rq: `rq_create(cap,margin)`, `rq_destroy(q)`, `rq_begin(q,y0,y1)`, `rq_submit(q,feet_y,id,drawer,data)`, `rq_sort`, `rq_dispatch`, `rq_drawer_register(name,fn)`, `rq_count`, `rq_sorted_entry`, `rq_entry_y|id`
- cam: `cam_init(k,decay,max_px)`, `cam_update`, `cam_step(C)`, `cam_set_target`, `cam_snap`, `cam_set_bounds`, `cam_clear_bounds`, `cam_set_smoothing|get_smoothing`, `cam_shake`, `cam_trauma`, `cam_view_x|y`, `cam_center_x|y`, `cam_update_us`
- dev: `dev_rtest_start|stop|update|post_cam`, `dev_bench_render`; selftests `selftest_register_input_render`

**Assets / art** → `docs/systems/art.md` (Step 05)
- lifecycle: `asset_init(max_resident_mib,load_ms,unload_after_min)`, `asset_update`, `asset_shutdown`, `asset_reload` → stats, `asset_register_commands`
- frames: `asset_frame(key)` → handle, `asset_frame_variant(key,variant)`, `asset_frame_exists`, `asset_frame_key(h)`, `asset_frame_status(h)` (0 ready/1 pending/2 missing), `asset_frame_w|h(h)`, `asset_frame_tint(h)`, `asset_anchor_dx(h,name,[flip])`, `asset_anchor_dy(h,name)`, `asset_draw(h,x,y,[flip],[col],[alpha],[scale])`, `asset_tint_colour(hex)`
- variants: `asset_set_variant(group,variant)`, `asset_get_variant`, `asset_variants`; groups: `asset_group_request|release|ready|refs(group)`, `asset_pending()`; `asset_manifest_validate(doc)`
- anim: `asset_anim(key)`, `asset_anim_exists|length|fps`; constructor `AnimPlayer()` (`play(anim,[once],[restart])`, `update`, `advance(steps)`, `frame`, `draw`; fields `rate`, `index`, `finished`, `looping`, `on_event`)
- dev: `dev_arttest_start|stop|update`, `dev_overlay_add_section(name,fn)` (Step 05 addition to Step 04 overlay); selftests `selftest_register_asset`

**Save** → `docs/systems/save.md` (Step 06)
- lifecycle: `save_init(autosave_s,budget_ms)`, `save_set_state_hooks(get,set)`, `save_update(state)`, `save_process()`, `save_shutdown()`
- registry: `save_register(module,version,save_fn,load_fn,migrate_fn,order,[after])`, `save_unregister`, `save_register_fixup`, `save_attach_buffer(name,buf,[size])`, `save_register_migration(from,fn)`, `save_is_registered`, `save_module_names`, `save_register_core`, `save_register_commands`
- requests: `save_request(slot,[reason])`, `save_load_request`, `save_autosave_request(reason)`, `save_quicksave`, `save_quickload`, `save_continue`, `save_can_save`
- session: `save_new_game(seed,[difficulty],[mode],[source])`, `world_seed_new()`, `save_session()`, `save_game_active()`; providers `save_header_provider(field,fn)`, `save_set_combat_provider(fn)`, `save_in_combat()`
- slots: `save_slot_ids`, `save_slot_normalize`, `save_slot_base`, `save_slot_info` (header only), `save_read_header(path)`, `save_format_playtime`; selftests `selftest_register_save`
- sched (06 addition): `sched_set_transient_owner(owner,on)`, `sched_is_transient_owner(owner)`; dev: `con__cmd_pause` (`pause`)

**Map / chunks** → `docs/systems/tilemap.md` (Step 08)
- lifecycle: `map_init(bakes_per_frame,bake_ms,cache)`, `map_shutdown`, `map_update` (Step, before evt_flush); `map_create(w,h,[name])`, `map_destroy`, `map_set_active`, `map_active`, `map_chunk_load(M,cx,cy,[src_buf])`, `map_chunk_unload`, `map_chunk_resident`, `map_chunk_version`, `map_bytes`
- read: `map_get_terrain|object|above|variant|flags(M,x,y)`, `map_cost_in`, `map_is_solid_in`, `map_is_solid(x,y)`, `map_cost(x,y)` (active map), `map_variant_at`
- write: `map_set_terrain|object|above(M,x,y,id,[nolog])`, `map_bulk_set(M,layer,x,y,v)`, `map_bulk_finish`, `map_rederive_all`
- journal: `map_journal_count|clear|entries([max])|apply(M)|stash()|unstash(s)`, `map_delta_write()`, `map_delta_free`, `map_delta_names`, `map_delta_read(buf,tnames,onames)`
- registry: `map_defs_init|shutdown|build|refresh|tick`, `map_blob_reduce(mask)`, `map_terrain_id|name|count`, `map_prop_id|name|count`, `map_defs_epoch`, `map_defs_ok`, `map_variant_pick(id,roll)`, `map_roll(x,y,seed)`
- renderer: `chunk_init`, `chunk_shutdown`, `chunk_attach(M)`, `chunk_renderer()`, `chunk_update`, `chunk_renderer_create(M,cap,bpf,ms)`, `chunk_renderer_destroy`, `chunk_set_view(R,x,y,w,h)`, `chunk_pump(R,[ms],[max])`, `chunk_bake_now(R,cx,cy)`, `chunk_free_all_surfaces`, `chunk_mark_all_stale`, `chunk_draw_ground|above(R)`, `chunk_debug_set|get`
- registry (09 additions): `map_set_block(M,x0,y0,w,h,terrains,objects,[nolog])`, `map_defs_builds()`, `map_terrain_is_floor(id)`, `map_prop_family(id)`; `map_set_object(M,x,y,id,[nolog],[rebake])`
- assets (08 addition): `asset_frame_part(h,out)`; dev: `dev_mapdemo_register_commands|start|stop|update|active|generate(M,seed)`; selftests `selftest_register_map`

**Structures** → `docs/systems/structures.md` (Step 09)
- lifecycle: `bld_init()`, `bld_register_save()`, `bld_update()`, `bld_shutdown()`, `bld_attach(M)`, `bld_detach()`, `bld_attached()`
- queries: `bld_instance(uid)`, `bld_count()`, `bld_list()`, `bld_at(x,y)`, `bld_interior_uid(x,y)`, `bld_lights_in_rect(x0,y0,x1,y1,out)`, `bld_last_reason()`
- edits: `bld_can_place(id,x,y,[mirror])`, `bld_place(id,x,y,[mirror])`, `bld_remove(uid)`, `bld_set_state(uid,state)`
- doors: `bld_door_action(uid,door,action)`, `bld_door_near(px,py,[reach])`, `bld_interact(px,py)`, `bld_set_tracked(px,py,[on])`
- save: `bld_save_buildings()`, `bld_load_buildings(buf,tnames,onames)`; render/console: `bld_register_render`, `bld_register_commands`; selftests `selftest_register_bld`, helpers `selftest__bld_stash|unstash` (also used by the save selftests)

**Debug / dev tools** → `docs/systems/dev_tools.md` (Step 04)
- console: `con_init|update|draw|shutdown|autoexec`, `con_register(name,help,fn,[args])`, `con_unregister`, `con_exists`, `con_command_names|help`, `con_print(text,[ConLine])`, `con_ok|warn|error`, `con_clear`, `con_output_count`, `con_exec(line,[depth])` → errors, `con_exec_file(name,depth)`, `con_exec_depth`, `con_submit`, `con_tokenize`, `con_split_commands`, `con_quote`, `con_resolve`, `con_parse_args`, `con_complete`, `con_complete_candidates`, `con_open|close|is_open`, `con_input_line`, `con_alias_set(name,line,[save])|get|names`, `con_register_builtins`
- profiler/counters/overlay: `dev_prof_init`, `dev_prof_begin|end(name)`, `dev_prof_avg_ms|max_ms|last_us(name)`, `dev_prof_depth|unmatched|names`, `dev_frame_begin|end|stats`, `dev_count_create|destroy(kind,[bytes])`, `dev_count_alive|peak|created|bytes|name(kind)`, `dev_pool_watch|unwatch`, `dev_mem_estimate`, `dev_overlay_init|update|draw|set|visible|badge`
- selftests: `selftest_init`, `selftest_register(name,fn,[manual])`, `selftest_run([filter],[quiet])`, `selftest_last|count|names|is_manual`, `selftest_register_dev`; input hook `input__test_cleanup`

## 6. Global singletons, macros, enums
| Name | Kind | Meaning / value | Owner step |
|---|---|---|---|
| `TILE`, `VIEW_W`, `VIEW_H`, `GUI_REF_W`, `GUI_REF_H`, `CHUNK_TILES`, `WORLD_TILES`, `DT` | macro | 16, 480, 270, 960, 540 (GUI reference size; logical size comes from Step 03), 32, 2048, 1/60 (Master Brief §3) | 01 |
| `TIME_SCALE` | macro | 1 game minute per real second (Step 12 owns the live value) | 01 |
| `SAVE_VERSION` | macro | 1 | 01 |
| `DEBUG` | macro | `GM_build_type == "run" \|\| debug_mode` | 01 |
| `GAME_TITLE` | macro | `"Grave Sovereign"` | 01 |
| `GameState` | enum | `BOOT`, `MENU`, `LOADING`, `PLAYING`, `PAUSED`, `RENDER_TEST` (03), `ART_TEST` (05), `MAP_DEMO` (08) (append only) | 01 |
| `obj_game` | singleton instance | persistent controller, created by `obj_boot`, single-instance guard | 01 |
| `Ease`, `LogLevel`, `SchedClock` | enum | easing curves; DBG/INFO/WARN/ERROR (not DEBUG: macro clash); REAL/GAME (append only) | 02 |
| `RNG_M32`, `RNG_2POW32`, `RNG_GOLDEN`, `RNG_HASH_YADD`, `RNG_FNV_OFFSET`, `RNG_FNV_PRIME` | macro | hash/RNG constants (documented in core.md) | 02 |
| `EVT_MAX_DEPTH` (8), `LOG_FILE_NAME`, `LOG_PREV_FILE_NAME`, `LOG_FLUSH_FRAMES` (60), `DATA_BALANCE_FILE` | macro | core limits/paths (`SELFTEST_FORCE_FAIL` removed in 04) | 02 |
| `InputCtx` (GAMEPLAY, UI, DIALOGUE, CONSOLE, CUTSCENE, COUNT), `InputType`, `InputSrcKind`, `InputDevice` (KBM, PAD), `RenderPass` (GROUND, SHADOWS, ENTITIES, ABOVE, LIGHTING, WORLD_UI, GUI, COUNT) | enum | append only | 03 |
| `INPUT_DATA_FILE`, `INPUT_OVERRIDES_REL`, `INPUT_CTX_MAX_DEPTH` (8), `INPUT_DIGITAL_THRESHOLD` (0.5), `INPUT_DIAG`, `RTEST_*` | macro | input paths/limits; test-scene constants | 03 |
| `global.__input`, `global.__render`, `global.__cam`, `global.__rq_drawers`, `global.__rq_drawer_names`, `global.__rtest` | global | Step 03 module state (`__` = private) | 03 |
| `DevRes` (POOL, BUFFER, SURFACE, SPRITE, DS, PARTICLE, TIMESOURCE, VBUFFER, FONT, COUNT), `ConLine` (DBG, INFO, WARN, ERROR, CMD, OK) | enum | append only | 04 |
| `DEV_PROF_WINDOW` (120), `DEV_PROF_MAX` (48), `DEV_PROF_DEPTH` (32), `DEV_FPS_WINDOW` (600), `DEV_OVERLAY_FRAMES` (15), `DEV_BADGE_FRAMES` (600), `DEV_GUI_ORDER` (900), `CON_*` (`CON_LINES` 500, `CON_HISTORY_MAX` 100, `CON_RECURSION_MAX` 4, `CON_DEV_DIR` "dev/", `CON_GUI_ORDER` 1000, …), `SELFTEST_REPORT_FILE` | macro | dev tool limits/paths | 04 |
| `global.__dev`, `global.__con`, `global.__selftests` (now `{names, fns, manual, index, last, running}`) | global | Step 04 module state | 04 |
| `GameState.ART_TEST` (05), `AssetGroupState` (UNLOADED, LOADING, READY) | enum | append only | 05 |
| `ASSET_INDEX_FILE` (`art/index.json`), `ASSET_PH_SIZE` (16), `ASSET_EPS`, `ATEST_OWNER` | macro | asset paths/limits; test-scene owner | 05 |
| `global.__asset`, `global.__atest` | global | Step 05 module state | 05 |
| `SAVE_MAGIC` ("NMSV"), `SAVE_FORMAT` (1), `SAVE_DIR_REL` ("saves/"), `SAVE_HEADER_MAX`, `SAVE_FIXED_BYTES` (18), `SAVE_SEED_MAX` (2^31−1), `SAVE_M32`, `SAVE_ST_DIR`, `DEV_SKIP_MENU` (= DEBUG, scr_config) | macro | save constants; DEBUG boot skips the menu | 06 |
| `global.__save`, `global.__save_test` (DEBUG test_state), `global.__save_st` (selftests), `global.__sched_transient` | global | Step 06 module state | 06 |
| `GameState.MAP_DEMO` (08), `MapLayer` (TERRAIN, OBJECT, ABOVE, VARIANT) | enum | append only | 08 |
| `MAP_CHUNK_BYTES` (8192), `MAP_OFF_*`, `MAP_ROLL_BYTES` (2048), `MAP_F_*` (SOLID_T 1, SOLID_O 2, WATER 4, FLAMMABLE 8, BUILDABLE 16, SOLID 3), `MAP_COST_BLOCKED` (255), `MAP_KEY_LAYER`, `MAP_VARIANTS` (8), `MAP_BLOB` (47), `MAP_AFRAMES` (4), `MAP_OVERLAY_GE` (true), `MAP_ROLL_N` (1024), `MAP_AS_EMPTY`, `CHUNK_PX` (512), `CHUNK_SURF_BYTES`, `CHUNK_RING` (1), `CHUNK_PROP_PAD_X/Y` (3/4), `CHUNK_ABOVE_PAD` (80), `CHUNK_SENT`, `CHUNK_UNITS` (37), `CHUNK_OWNER`, `MDEMO_*` | macro | map/chunk layout and limits; demo constants | 08 |
| `global.__map`, `global.__mapdefs`, `global.__chunk`, `global.__mdemo` | global | Step 08 module state | 08 |
| `MAP_F_INTERIOR` (32), `BLD_INTACT/RUIN/BURNT` (0/1/2), `BLD_DOOR_CLOSED/OPEN/LOCKED` (0/1/2), `BLD_SALT_PICK`, `BLD_SALT_FURN`, `BLD_VIS_MAX` (1024), `BLD_ANIM_MAX` (64), `BLD_MAX_SIDE` (16), `BLD_BUILDINGS_FORMAT` (1), `BLD_OWNER`, `BLD_DEBUG_GUI_Y`, `MDEMO_WALK_SPEED` (80) | macro | structure states/limits | 09 |
| `global.__bld` | global | Step 09 module state | 09 |
| `global.idgen`, `global.rng` (+ `.world/.loot/.combat/.ai/.sim/.quest/.cosmetic`), `global.rng_stream_names`, `global.rng_master_seed`, `global.sched`, `global.__log`, `global.__evt`, `global.__data`, `global.__text`, `global.__sched_callables`, `global.__selftests` | global | core singletons (`__` = module-private) | 02 |

## 7. Data files and schemas
| File | Schema doc | Rows | Owner step |
|---|---|---|---|
| `datafiles/data/balance.json` | `docs/schemas/balance.md` | nested (23 keys; `camera.*`, `render.*` added in 03; `art.*` in 05; `save.*` in 06; `chunk.*` in 08; `structures.*` in 09) | 02 |
| `datafiles/art/index.json` + `<set>_manifest.json` + `<set>_atlas_N.png` (generated) | `docs/schemas/art_manifest.md` (+ `tiles` slot: `docs/systems/terrain_art.md`) | 18 sets, 9380 frames (terrain 4 × 1948, nature 4 × 191 + 2 anims; structures 8 sets, Step 09) | 05 / 07 / 09 |
| `datafiles/data/structures.json` (type `structures`) | `docs/schemas/structures.md` | 21 rows + 8 `ruin_styles` | 09 |
| `design/world_blueprint.json` (offline, Python only) | `docs/schemas/world_blueprint.md` | 17 regions | 10 |
| `datafiles/world/overworld.bin` + `world_meta.json` (generated) | `docs/schemas/world_bin.md`, `docs/schemas/world_meta.md` | 2048² tiles, 4096 chunks; meta: regions, rivers, lakes, settlements, roads graph, POIs, shrines, resource/spawn zones, structures, overrides, checks | 10 |
| `datafiles/data/input.json` (type `input_actions`) | `docs/schemas/input.md` | 33 actions (+ `quicksave`, `quickload` in 06; `sprint` in 08) + `settings` | 03 |
| save files `saves/*.sav` (save directory, not datafiles) | `docs/schemas/save_file.md` | — | 06 |
| `datafiles/data/text/en.json` | `docs/schemas/text.md` | 6 keys (`debug.*`) | 02 |
| `datafiles/data/selftest/{bad_rows,broken,text_dup}.json` | test fixtures (deliberately invalid) | — | 02 |
| row-file template | `docs/schemas/_TEMPLATE.md` | — | 02 |

## 8. Save modules and versions
`SAVE_VERSION` = 1, `SAVE_FORMAT` = 1. Rule: every step that adds persistent state registers a module in the same step (checklist: `docs/systems/save.md`).
| Module | Version | Order | Stores | Step |
|---|---|---|---|---|
| `core_sched` | 1 | 0 | `sched_export()` (transient owner `asset` excluded) | 06 |
| `core_rng` | 1 | 1 | `rng_export_all()` | 06 |
| `core_ids` | 1 | 2 | `util_idgen_export(global.idgen)` | 06 |
| `clock` | 1 | 10 | `{}` stub `TODO(step-12)` | 06 |
| `flags` | 1 | 20 | `{}` stub `TODO(step-38)` | 06 |
| `world_delta` | 1 | 30 | `{sections, format 1, tiles (count), terrain_names, object_names}` + bin `tiles` = tile journal (u32 count + 7-byte records, Step 08), `buildings` = structure placements (`bld_save_buildings`, format 1, Step 09), `nodes` u32 0 stub `TODO(step-66)`; load fills the journal (apply `TODO(step-11)`) and hands structures to bld (pending until a map attaches) | 06 / 08 / 09 |
| `structures` | 1 | 110 (after `world_delta`) | `{format 1, items: [{uid, hp, doors}]}` | 09 |
| `test_state` (DEBUG only) | 1 | 900 | `{counter}` (v0 `{count}` migrates) | 06 |
Global migrations: v0 → v1 (header `terrain_id`, `mode`). Not saved: art state, input overrides (settings file), console files.

## 9. Event names registry
Event bus exists (Step 02). Authoritative list: `docs/systems/events.md` (naming rules, payload lifetime rule). Game events: 12 — `input_device_changed`, `render_scale_changed` (Step 03); `asset_reloaded`, `asset_group_loaded`, `asset_group_unloaded` (Step 05); `save_started`, `save_finished`, `save_failed`, `load_finished`, `save_new_game_started` (Step 06); `asset_variant_changed`, `map_tiles_changed` (posted, once per frame) (Step 08); `structure_placed`, `structure_removed`, `structure_ruined`, `door_changed` (Step 09) → 16.

## 10. Console commands
Console: backtick/F2 (DEBUG). Built-ins (Step 04, `scr_dev_commands`): `help [cmd]`, `echo`, `clear`, `alias [name] [line]`, `exec <file>`, `fps`, `scale [1-4]`, `reload data`, `log tail [n]`, `log level <lv> [cat]`, `log path`, `log copy [n]`, `selftest [filter]`, `overlay [on|off]`, `counters`, `rtest [on|off]`. Step 05 (`scr_asset_groups`): `reload art`, `art list`, `art groups`, `art request <g>`, `art release <g>`, `art unload_after <min>`, `art variant [g] [v]`, `art test [on|off]`; ART_TEST keys: hotbar 1 season, 2 request/release `test_lazy`, 3 orb speed, 4 reload art. Step 06 (`scr_save_dev`): `save <slot>`, `load <slot>`, `saves`, `save verify <slot>`, `continue`, `newgame [seed]`, `save autosave [s]`, `save modules`; DEBUG `save corrupt <slot> [sav|bak|tmp]`, `save crash <1-4>`, `save future <slot>`, `save combat [on|off]`, `save test set|show|rng|failload|module`; `pause [on|off]` (`scr_dev_commands`). Keys F5 quicksave, F9 quickload, Esc pause (PLAYING). Save-dir files: `saves/*.sav|.bak|.tmp|.corrupt`, `saves/selftest/` (emptied by tests), `dev/history.txt`, `dev/aliases.txt`, `dev/autoexec.txt` (optional), `dev/selftest_last.txt`. Step 08 (`scr_dev_map_demo`): `map demo [on|off]`, `map info`, `map stress`, `map set <terrain> x y [radius]`, `map deltas [n]`, `map season [name]`, `map bench`, `chunks free`, `chunks debug [on|off]`; MAP_DEMO keys: WASD (Shift ×4), hotbar 1 season, 2 paint lava, 3 chunks debug, 4 chunks free, 5 walk/fly (Step 09), E door. Step 09 (`scr_bld_render`): `bld list`, `bld place <id> [x y] [mirror]`, `bld remove|ruin|burn|restore|info [uid]`, `bld debug [on|off]`, `bld stress [n]`, `bld clear`, `door open|close|toggle|lock|unlock [uid door]`. Hotkeys: F3 overlay, F11 fullscreen. Step 03 test scene keys: hotbar 1 shake, 2 smoothing, 3 window 2x/3x/4x, 4 UI context (pop: Esc/Backspace/B), 5 +200 squares, 6 clear.

## 11. Selftests
Runner: `scr_dev_selftest` (Step 04); names `module.case`; all run at DEBUG boot and with `selftest` in the console. 66 tests + 1 manual-only: Step 02 (41: `util.*` 9, `log.*` 2, `rng.*` 11, `evt.*` 6, `sched.*` 6, `data.*` 4, `text.*` 3; `selftest_meta_force_fail` replaced by manual `demo.fail`), Step 03 (15: `render.scale_math`, `render.conversions`, `rq.stability`, `rq.random_order`, `rq.capacity_and_cull`, `cam.follow_bounds_shake`, `input.ctx_token_depth`, `input.ctx_consumed_press`, `input.ctx_held_reset`, `input.system_passthrough`, `input.buffer_consume`, `input.diagonal`, `input.repeat`, `input.chord`, `input.rebind_conflicts`), Step 04 (10: `con.tokenize_quotes`, `con.split_commands`, `con.two_word_match`, `con.type_errors`, `con.alias_recursion`, `con.completion`, `prof.nesting`, `prof.unmatched`, `dev.counters`, `selftest.runner`; manual `demo.fail`), Step 05 (13: `asset.manifest_validate`, `asset.lookup`, `asset.variants`, `asset.mirror_anchor`, `asset.tint`, `anim.timing`, `anim.hit_once`, `anim.once_ends`, `asset.group_refcount`, `asset.evict_oldest`, `asset.cap_referenced`, `asset.revive`, `asset.handle_stable`) → 79 + 1 manual; Step 06 (15: `save.round_trip`, `save.corruption`, `save.backup_fallback`, `save.interrupt_stages`, `save.corrupt_primary_interrupted`, `save.migrate_v0`, `save.newer_refused`, `save.unknown_passthrough`, `save.order_deps`, `save.rng_continuity`, `save.phase_failures`, `save.format_golden`, `save.header_read`, `save.world_seed`, `save.header_build`, `save.leaks`) → 95 + 1 manual (first run 2026-12-04: 94/94 before `save.header_build` was added); Step 08 (12: `map.blob_masks`, `map.variant_stable`, `map.variant_weights`, `map.dirty_counts`, `map.oob_defaults`, `map.padding`, `map.derived`, `map.surface_loss`, `map.lru`, `map.neighbour_requeue`, `map.delta_roundtrip`, `map.registry_fallback`, `map.anim_vbuffers` (added with the KI-010 fix)) → 108 + 1 manual (first run 2026-12-04: 107 passed); Step 09 (10: `bld.compile_all`, `bld.place_remove`, `bld.reasons`, `bld.doors`, `bld.roof_fade`, `bld.ruin_burn`, `bld.lights`, `bld.delta_log`, `bld.save_roundtrip`, `bld.plan_parity`; + `bld.clear_clutter`, `bld.block_parity` after the first playtest) → 120 + 1 manual (first run 2026-12-04: 117/118, `bld.save_roundtrip` fixed). Python: `tools/art/selftest.py` 20/20 (Step 07: +10 incl. `cross_set_duplicate_animation_is_caught`; `blob47_mask_examples`, `terrain_subset_builds_clean_and_deterministic`, `terrain_planted_off_palette_pixel`, `terrain_planted_missing_metadata_field`, `terrain_planted_broken_seam`, `terrain_planted_missing_overlay_and_border`, `season_sets_must_match`, `season_remap_changes_only_colours`, `nature_props_and_planted_errors`); `tools/art/tile_checks.py` 8 manifests 0 errors; `gml_lint.py --selftest` 18/18. Last full GML run: 2026-12-03 (Step 03 code), 57 passed, 0 failed, 822 ms; Step 04 boot: 66 passed, 0 failed, 0.86 s.

## 12. Manual IDE assets
Created in the IDE by the user: the blank project (Blank Game, GML Code) and its Game Options. Created by Claude by editing `.yy`/`.yyp` files at the user's request (shapes copied from an IDE 2026.1.1.34 project):
| Type | Name | IDE folder | Step |
|---|---|---|---|
| Object, Room | `obj_boot`, `obj_game` (persistent; Create, Step, Draw, Draw GUI, Clean Up), `rm_boot`, `rm_game` | none (flat) | 01 |
| Script | `scr_config` | Scripts/Core | 01 |
| Script | `scr_core_util`, `scr_core_log`, `scr_core_rng`, `scr_core_events`, `scr_core_sched`, `scr_core_selftests` | Scripts/Core | 02 (by Claude via `.yy`) |
| Script | `scr_core_data`, `scr_core_text` | Scripts/Data | 02 (by Claude via `.yy`) |
| Included Files | `balance.json`, `text/en.json`, `selftest/*.json` (yyp entries written by Claude; `boot_probe.json` removed) | datafiles/data | 02 |
| Script | `scr_input` (Input); `scr_render`, `scr_render_rq`, `scr_cam`, `scr_render_selftests` (Render); `scr_dev_render_test` (Debug) | Scripts/… | 03 (by Claude via `.yy`) |
| Script | `scr_dev_prof`, `scr_dev_console`, `scr_dev_commands`, `scr_dev_selftest`, `scr_dev_selftests` | Scripts/Debug | 04 (by Claude via `.yy`) |
| Script | `scr_asset`, `scr_asset_groups`, `scr_asset_anim`, `scr_asset_selftests` (Assets); `scr_dev_art_test` (Debug) | Scripts/… | 05 (by Claude via `.yy`) |
| Script | `scr_save`, `scr_save_modules`, `scr_save_dev`, `scr_save_selftests` | Scripts/Save | 06 (by Claude via `.yy`) |
| Script | `scr_map`, `scr_map_defs`, `scr_chunk`, `scr_map_selftests` (World); `scr_dev_map_demo` (Debug) | Scripts/… | 08 (by Claude via `.yy`; `.yyp` entries added after GameMaker was closed) |
| Included Files | `art/index.json`, `art/test_manifest.json`, `art/test_atlas_0.png`, `art/test_lazy_manifest.json`, `art/test_lazy_atlas_0.png` | datafiles/art | 05 (yyp entries written by Claude) |
| Included Files | `art/{terrain,nature}_{spring,summer,autumn,winter}_{manifest.json,atlas_0.png}` (16) | datafiles/art | 07 (yyp entries written by Claude) |
| Script | `scr_bld`, `scr_bld_render`, `scr_bld_selftests` | Scripts/World | 09 (by Claude via `.yy` + `.yyp`) |
| Included Files | 16 structure art files (`structures_*`, `furniture_*`, `props_outdoor_*`) + `data/structures.json` | datafiles/art, datafiles/data | 09 (yyp entries written by Claude) |
| Object events | `obj_game` Post Draw (type 8, num 76), Async – System (type 7, num 75) | obj_game | 03 (by Claude via `.yy`) |
| Included File | `input.json` | datafiles/data | 03 |
| Folders | Scripts + Core, Data, Input, Render, Assets, Save, Debug, World, Time, Nav, Actors, Combat, Magic, Items, UI, Sim, AI, Society, Economy, Quests, Story, Audio, Home | Scripts | 01 |

## 13. Tuning knobs
`datafiles/data/balance.json` (schema `docs/schemas/balance.md`): `core.log.ring_size` 500, `core.sched.budget_ms` 1.5, `core.sched.catchup_cap` 100, `rng.master_seed` 12345. Macros in `scr_config` (`TIME_SCALE`); `obj_game.loading_frames` = 30 (placeholder). Step 03: `camera.follow_k` 10, `camera.shake_decay` 1.5, `camera.shake_max_px` 6, `render.rq_capacity` 4096, `render.rq_margin` 160; `input.json` settings (dead zone 0.25, trigger 0.5, repeat 350/80 ms, mouse_move_px 3). Step 05: `art.preload_budget_mib` 96, `art.max_resident_mib` 256, `art.load_ms` 4, `art.unload_after_min` 10; art global seed 1009 (`tools/art/build.py --seed`). Step 06: `save.autosave_interval_s` 300, `save.budget_ms` 50. Step 08: `chunk.bakes_per_frame` 2, `chunk.bake_ms` 3, `chunk.cache_surfaces` 64; macros `CHUNK_RING` 1, `MAP_OVERLAY_GE`. Step 09: `structures.roof_fade_s` 0.25, `structures.roof_alpha_inside` 0.15, `structures.roof_hysteresis_px` 4, `structures.door_reach_px` 24, `structures.door_anim_s` 0.15; ruin styles (keep/rubble/furniture_keep) in `structures.json`. Last balance change: Step 09 (added `structures.*`).

## 14. Debt / TODO
| Tag | What is stubbed or missing | Where (`file::function`) | Raised in |
|---|---|---|---|
| `TODO(step-11)` | generic settlements have `name` "" (ids like `town_<region>_N`); names from a data list | `tools/worldgen/features.py::place_settlements` | 10 |
| `TODO(step-11)` | no nature prop scatter (trees/boulders/cairns) in the bin `object`/`above` layers; only resource props | `tools/worldgen/features.py::place_features` | 10 |
| `TODO(step-11)` | `structure` overrides are recorded in meta only; the runtime must stamp them; settlement buildings/walls not stamped either | `tools/worldgen/overrides.py::apply` | 10 |
| `TODO(step-11)` | GML loader for `overworld.bin` + selftest against `world_test.bin` (formulas in `world_bin.md`); NMWB layer order differs from the map buffer layout (copy per layer) | — | 10 |
| `TODO(step-12)` | art eviction clock = real seconds × `TIME_SCALE` until the game clock runs | `scr_asset_groups::asset_update` | 05 |
| `TODO(step-12)` | prop `sway` flag set (trees, flowers, reeds, tall grass) but no wind sway yet | manifest `tiles.props.*.sway` | 07 |
| — | all 4 season atlases per kind are preloaded (16 MiB terrain + 2 MiB nature); only one season shows at a time — lazy-load inactive seasons if memory matters | `sets/terrain.py`, `sets/nature.py` (`preload`) | 07 |
| — | default active season = first declared (`spring`) until Step 12 sets the season | `variant_groups.season` | 07 |
| `TODO(step-15/21/45)` | actors request/release their `art_group`; spawner and Near-tier prefetch | not yet wired | 05 |
| `TODO(step-12)` | LIGHTING render pass is an empty stub | `scr_render::render_draw_world` | 03 |
| `TODO(step-79)` | rebinding UI; GUI scale override setting (`render_set_gui_scale_override`) | `scr_input` bind API, `scr_render` | 03 |
| — | `data_reload_all()` reloads input rows but does not recompile bindings (restart after editing input.json) | `scr_input` | 03 |
| `TODO(step-15)` | `rq_submit` costs ~2.2 µs per call in the VM (1.1 ms for 500); add a batch submit (arrays of y/id/data) when actors arrive | `scr_render_rq` | 03 |
| `TODO(step-12/38)` | save module stubs `clock`, `flags` (empty, v1) | `scr_save_modules` | 06 |
| `TODO(step-66)` | `world_delta` section `nodes` is a u32 0 stub | `scr_save_modules::save__world_delta_save` | 08 |
| `TODO(step-11)` | structures restored by a load wait as pending records until a map attaches; no overworld placement yet; generated structures need position-hash ids; door `target_map` not used | `scr_bld::bld__apply_record`, `bld_attach` | 09 |
| `TODO(step-16)` | roof-fade tracked point = demo crosshair/walker (`bld_set_tracked`); player + NPCs open doors; walls baked into the ground (actors always over walls, no y-sort) | `scr_dev_map_demo::dev_mapdemo_update`, `scr_bld_render` | 09 |
| `TODO(step-31)` | locked doors: no key/inventory check (`door unlock` bypasses) | `scr_bld::bld_door_action` | 09 |
| `TODO(step-54)` | fire spread / damage → `bld_set_state(BURNT)`; `flammability`, `material`, `hp` unused | `scr_bld::bld_set_state` | 09 |
| `TODO(step-12)` | lights (`bld_lights_in_rect`), lit window frames and interior lighting are data only; nothing draws light yet | `scr_bld::bld_lights_in_rect` | 09 |
| — | a door near a chunk-edge structure that the view's chunk lists miss is not animated off-screen (it snaps); harmless | `scr_bld::bld_update` | 09 |
| `TODO(step-11)` | journal loaded from saves is not applied to a world map yet (`map_journal_apply`); no overworld map exists | `scr_save_modules::save__world_delta_load` | 08 |
| `TODO(step-12)` | `map season` is a manual override; the clock must drive the season | `scr_dev_map_demo::dev_mapdemo__cmd_season` | 08 |
| — | prop sprites wider than 48 px or taller than 64 px are clipped at chunk edges (`CHUNK_PROP_PAD_X/Y`); animated props that overhang a chunk border can be covered by the neighbour's surface | `scr_chunk::chunk__unit_props` | 08 |
| — | prop `base` frames are baked into the ground (trunks never hide actors); y-sorted trunks are a Step 15/16 decision | `scr_chunk` | 08 |
| — | `map_tiles_changed` uses `evt_post`, which snapshots the payload (one small struct per frame with edits) | `scr_map::map_update` | 08 |
| `TODO(step-18/11)` | header providers `level` (1), `location` ("test"), `terrain_id` ("none"); terrain_id mismatch not checked on load | `scr_save::save_init` | 06 |
| `TODO(step-19)` | combat flag provider (false; dev toggle `save combat`) | `scr_save::save_in_combat` | 06 |
| `TODO(step-29/11/71)` | autosave emitters: shrine activation, town entry, rest → `save_autosave_request(reason)` | callers not yet built | 06 |
| `TODO(step-82)` | Ironman/Hardcore save rules (F5/F9 off in Ironman), damaged-module isolation | `scr_save::save_quicksave` etc. | 06 |
| `TODO(step-17)` | save/load screens, saving indicator (subscribe to `save_started`/`save_finished`), pause menu | — | 06 |
| — | DEBUG test scenes count as gameplay (save allowed, playtime/autosave run) until Step 16 gives a real PLAYING scene | `scr_save::save__state_counts` | 06 |
| — | live data reload from the project folder (needs sandbox off in a debug-only config) not implemented; reload reads the run copy, F5 picks up edits (`reload data` prints the run-copy folder) | `scr_core_data::data_path` | 02 |
| `TODO(step-17)` | console uses a temporary `font_add` font (Consolas/Courier New/built-in) | `scr_dev_console::con__load_font` | 04 |
| `TODO(step-45)` | overlay tier counts Active/Near/Far fixed at 0/0/0 | `scr_dev_prof::dev__overlay_build` | 04 |
| — | console: no ←/→ cursor editing, long lines clipped (not wrapped) | `scr_dev_console` | 04 |

## 15. Known issues
Playtest backlog: `docs/BACKLOG.md` (created by U-06): none yet.
| ID | Sev | System / step | Symptom (one line) | Status | Workaround |
|---|---|---|---|---|---|
| `KI-011` | S3 | structures / 09 | First F5 (2026-12-04): compiles, 117/118 — `bld.save_roundtrip` failed (buildings reader used `buffer_read` inside a struct literal → fields read out of order) → fixed, re-run pending; still unverified: roof/door art in game, budgets (≤ 0.3 ms per 100 structures, place ≤ 2 ms), save/load through the demo | Open | F5 → report the `SELFTEST:` line + red lines; then the Step 09 checklist |
| `KI-010` | S3 | map / 08 | Animated pass 1.04 ms for 535 tiles over open water (budget ≤ 0.6 ms for ≤ 600): one `draw_sprite_part` per animated layer ≈ 1.9 µs in the VM | Fixed 2026-12-04 | per-chunk frozen vertex buffers, one `vertex_submit` per (layer, class, page) bucket: 2,258 ops 0.078 ms (was 535 tiles 1.04 ms) |
| `KI-009` | S3 | map / 08 | Step 08 first-run verification | Closed 2026-12-04 | 108 passed; MAP_DEMO 60 FPS; bakes 21–34 ms per chunk, sliced; `map stress`/`map bench` measured; seamless chunk edges; F11 surface loss recovers. Only the renamed-manifest test is unreported (optional) |
| `KI-008` | S3 | art / 07 | First F5 (2026-12-04): all 10 sets load, but `nature_spring/summer/winter` had 2 errors each (ripple animations declared in all 4 season sets; the loader keys animations globally) → fixed: declared in `nature_summer` only + cross-set key check in build/validate. F5 after the fix (2026-12-04): `art list` 10 sets, 0 errors (nature_summer 2 animations), `art variant season winter` → `spring -> winter`, no errors | Fixed 2026-12-04 | — |
| `KI-007` | S3 | save / 06 | Compiles, 94/94 selftests, quicksave/quickload work after the date fix; 95/95, save 11 ms, load 1.3 ms, no leaked buffers; acceptance tests 1–14 not reported one by one | Fixed 2026-12-04 (remaining checklist optional) | F5, report the `SELFTEST:` line and any red lines; then run the Step 06 checklist |
| `KI-006` | S3 | assets / 05 | Step 05 GML written without running GameMaker; unverified: compile, `sprite_add` page loading + `draw_sprite_part_ext` mirror/origin maths, 13 selftests, ART_TEST FPS ≥ 58, lazy load ≤ 1 page/frame, `reload art` from the run copy | Fixed 2026-12-03 (79/79 selftests, ART_TEST checklist passed) | — |
| `KI-005` | S3 | dev tools / 04 | Step 04 code written without running GameMaker; unverified: compile, `font_add` with a system font name, `keyboard_string` behaviour (Tab/Enter characters), overlay cost ≤ 0.3 ms, FPS unchanged with console/overlay off | Open | run F5, follow the Step 04 test checklist, report `SELFTEST:` line + overlay screenshot |
| `KI-004` | S3 | input / 03 | `input_update` 0.24–0.26 ms in the VM vs 0.1 ms budget (rq sort fixed: 0.008 ms) | Accepted (≈1.5 % of a frame); revisit if a profile shows it matters: per-action state as parallel arrays (SoA) or YYC | none needed |
| `KI-003` | S3 | input+render / 03 | Step 03 code written without running GameMaker | Fixed 2026-12-03 (compiles, 57/57, layouts and GUI scale correct); gamepad hot-plug untested (no pad) | test when a pad is available |
| `KI-002` | S3 | core / 02 | Step 02 code written without running GameMaker; GML semantics (int64 bitwise, `json_stringify` of large integers, `buffer_string` read without terminator) unverified | Fixed 2026-12-03 (all pinned selftests pass) | run F5 and report the Output; selftests pin each risk |
| `KI-001` | S3 | bootstrap / 01 | IDE assets were written by hand into `.yy` files, not by the IDE; first project open may reformat them | Fixed 2026-12-03 (project opened and ran cleanly; IDE only added Included Files) | if the IDE reports a load error: `git checkout 0c660da -- .` and create the assets in the IDE |

## 16. Decisions log
| Date | Decision (tag `[LOCKED]` if it changes Master Brief §3) | Reason |
|---|---|---|
| 2026-12-03 | Project location `D:\Dev\Necro\Necro Project creation space\GraveSovereign` (not the pack's `C:\Theo\...` default) | user choice |
| 2026-12-03 | `[LOCKED]` GameMaker project/asset name `GraveSovereign` (no space) instead of `NM`; window title "Grave Sovereign" | user wanted the game's name; no space avoids YYC/build-tool path issues |
| 2026-12-03 | All other placeholder names and numbers kept as in Master Brief §3 and design bible | user choice |
| 2026-12-03 | Locked values: view 480×270; GUI reference 960×540 (integer GUI scale, logical size from window — Step 03); 60 FPS; `DT` = 1/60; `TIME_SCALE` = game minutes per real second (1); tile 16; chunk 32; world 2048 tiles | Master Brief §3 |
| 2026-12-03 | Game options: GML Code, 60 FPS, Copy-on-Write arrays OFF (Brief §7.4 reference semantics apply), all Deprecated boxes off, "remove unused assets" OFF, interpolate pixels OFF, fullscreen switching ON, vsync ON, window resize OFF, texture page 2048, file sandbox ON | Step 01 item 3 |
| 2026-12-03 | Claude created the folders, script, objects and rooms by editing `.yy`/`.yyp` (deviation from Step 01 "never hand-edit"); backup = git commit `0c660da` | user asked Claude to do the IDE steps |
| 2026-12-03 | Splash shows `GM_runtime_version` as the GameMaker version; `GM_version` is the *game's* version from Game Options (1.0.0.0), not the IDE version | GML built-in semantics; Help → About shows the IDE version |
| 2026-12-03 | Core module dependency rule: util → log/assert → {rng, evt, sched, data → text}; modules never read balance.json, obj_game passes tunables in | Step 02 design |
| 2026-12-03 | RNG = xoshiro128** seeded by splitmix32/fmix32 over `master ^ fnv1a(stream_name)`; `rng_hash` = 3× fmix32 chain (exact spec in core.md, mirror in `tools/core_ref.py`) | Step 02 req 4; reproducible in Python for Steps 08/10 |
| 2026-12-03 | Game clock unit = game minutes (`sched_advance_game(minutes)`); real clock = seconds | Step 02 req 6 / Step 12 |
| 2026-12-03 | Weighted-pick boot test uses 50,000 draws (acceptance text says 100,000) | §11 budget: distribution tests ≤ 50,000 draws; ±0.01 is still > 7σ |
| 2026-12-03 | `balance.json` keys: `core.log.*`, `core.sched.*`, top-level `rng.master_seed` | Step 02 §5 |
| 2026-12-03 | Selftest registry is explicit (`selftest_register_core`), not discovered by name | GML cannot enumerate functions reliably |
| 2026-12-03 | GML rules learned: never reuse a macro name (e.g. `DEBUG`) as an enum value or identifier; no `1e-9` literals; write constants > 2^31 in decimal; struct fields named like read-only built-ins (`fps`, …) only via `s[$ "fps"]`, never `s.fps` or a literal key (GM1008, Step 05); never put several side-effecting calls (`buffer_read`) in one struct literal or argument list — evaluation order is not left-to-right (Step 09 `bld.save_roundtrip`) | Step 02 compile errors |
| 2026-12-03 | GUI scale applied with `display_set_gui_maximise(gs, gs, 0, 0)` instead of `display_set_gui_size` | exact integer GUI pixels even when W is not divisible by gs; GUI covers the bars |
| 2026-12-03 | Context change latches only buttons pressed on/after the request frame; other held inputs resume from the device | Step 03 §3.3 "consumed press" + "held resumes" both hold |
| 2026-12-03 | Hotbar actions are gameplay-only; the test scene pops its UI context with `ui_back` (Esc/Backspace/B), not key 4 | D-pad is both hotbar 1–4 (gameplay) and ui_nav (ui): sharing contexts would conflict |
| 2026-12-03 | Panel actions (`inventory`…`journal`) fire in gameplay + ui so the same key closes a panel | Step 17 panels |
| 2026-12-03 | y-sort = packed keys `(y−y0)·65536+index` in a ds_list + native `ds_list_sort` (replaces the GML counting sort); input evaluates a flat binding table with no function calls in the per-frame loops | VM loop/call overhead (~0.4 µs per pass) made v1 miss its budgets; ds_list owned by the queue, freed by `rq_destroy` |
| 2026-12-03 | rq budget measured two ways: boot bench with a no-op drawer (queue overhead, the 0.5 ms budget) and live readout including drawing | budget is about the queue, not the art |
| 2026-12-03 | Selftest names `module.case` (Step 02/03 tests renamed: `selftest_util_math` → `util.math`); `SELFTEST_FORCE_FAIL` replaced by manual-only `demo.fail`; the runner moved to `scr_dev_selftest` (`selftest_run_all` → `selftest_run`) | Step 04 req 6 |
| 2026-12-03 | Profiler and leak counters run in every build (cheap, pull-based); console panel, overlay, selftests and autoexec in DEBUG only; the command registry exists in every build so systems can register unconditionally | Step 04 req 1/5; no `if (DEBUG)` at every call site |
| 2026-12-03 | Console reads raw keys and `keyboard_string` while open (text-entry widget exception to "actions only") | text entry needs characters, Enter, arrows, Tab, PageUp/Down |
| 2026-12-03 | Command arg default key is `def` (not `default`: GML keyword); `rest: true` makes the last string arg take the rest of the line (`echo`, `help`) | GML syntax |
| 2026-12-03 | Lint L06 treats `scr_dev*` scripts as debug scripts too (not only `scr_debug*`) | existing Debug-folder scripts are named `scr_dev_*` |
| 2026-12-03 | Lint L07: parameters may be documented by the `/// @function name(args)` signature (arg count must match) instead of one `@param` per argument; test-case functions in `*selftests` scripts exempt | house doc style since Step 02; strict @param would flag ~250 existing functions |
| 2026-12-03 | `input__test_begin/end` save and restore the context stack | `selftest` from the open console must not destroy the CONSOLE context |
| 2026-12-03 | RENDER_TEST is still entered automatically in DEBUG; `rtest on|off` toggles it | Step 04 acceptance test 1 uses the test square |
| 2026-12-03 | Art runtime indirection key → stable handle → record → page; missing = magenta placeholder + one log line per key, pending lazy page = draws nothing (counted) | Step 05 design (art.md); reload/variants/eviction never invalidate handles |
| 2026-12-03 | Per-asset art seed `rng_hash(string_hash(asset_id), 0, global_seed)`; global art seed 1009; packer picks the smallest, squarest power-of-two page; variant default = first declared | adding an asset never changes another; deterministic pages |
| 2026-12-03 | `reload art` reads the run copy (`working_directory`), like `reload data` | file sandbox ON (Step 02 decision) |
| 2026-12-03 | Lazy groups load one page per Step through job `asset_load` (never in Draw); eviction after `art.unload_after_min` unused minutes or oldest-first over `art.max_resident_mib`; referenced groups never evicted | Step 05 req; `sprite_add` cannot be split |
| 2026-12-03 | 1×1 pixel sprite stays owned by render (`render_px_sprite`), not the asset system | it is a draw primitive, not art; no reason to move it |
| 2026-12-03 | `AnimPlayer` speed field named `rate` (not `speed`: built-in) | Brief §7.1 |
| 2026-12-03 | Git: commit after every step; **commit before any step that touches `.yyp`/`.yy`**; GameMaker closed while Claude edits project files | Step 01 item 11 |

| 2026-12-04 | `timestamp_s` = (datetime − 25569) × 86400, not `date_create_datetime(1970,…)` | that call throws "invalid date conversion" east of UTC (first-run quicksave failure) |
| 2026-12-04 | Checksum = `buffer_crc32` (file + each section, over compressed bytes), masked to u32 | Step 06 req 2; CRC32 is enough to detect damage, cheap |
| 2026-12-04 | Save fixtures built inline in the selftests (independent raw writer) instead of files in `tools/fixtures/` + `datafiles/data/dev/fixtures/` | Python cannot be guaranteed to reproduce GM's `buffer_crc32`; the byte-for-byte golden test pins the layout |
| 2026-12-04 | Header adds `timestamp_s` (integer seconds, exact in JSON) as the Continue sort key beside `timestamp` | `date_current_datetime` reals may lose precision in JSON |
| 2026-12-04 | Saving allowed in PLAYING, PAUSED and (DEBUG) the test scenes; playtime/autosave count in PLAYING + test scenes | acceptance tests 3/8 run in the test scene; PAUSED/MENU/LOADING never count |
| 2026-12-04 | Quicksave/quickload slot = last manual slot saved or loaded (default 1) | the file list has no separate quick slot |
| 2026-12-04 | Scheduler "transient owners" (`asset`): never saved, kept across loads | the art loader job is runtime state; a load must not drop it |
| 2026-12-04 | Load phase 1 runs in the current state; only phase 2 switches to LOADING | phase-1 failures must leave the running game (and its state) untouched |
| 2026-12-04 | Writer stage 0 promotes a verified orphan `.tmp` before writing a new one | otherwise a failed next save could discard the newest good data |
| 2026-12-04 | Esc toggles PLAYING ↔ PAUSED (+ console `pause`); DEBUG boot runs the new-game hook with `rng.master_seed` (`DEV_SKIP_MENU`) | acceptance test 12 needs a pause; reproducible dev sessions |
| 2026-12-04 | Terrain overlays use blob-47 with "higher priority terrain draws over lower" (one overlay set per terrain, no pair tiles); priority = `tiles.blend_priority` order | 23 × 47 tiles instead of 23² pair sets; deterministic draw order |
| 2026-12-04 | One atlas per season per kind (`terrain_<s>`, `nature_<s>`) in variant group `season`, all declaring the full season list; seasons are palette remaps of one canonical (summer) drawing | Step 07 req; runtime `asset_set_variant("season", s)` swaps without GML changes |
| 2026-12-04 | Seasonal terrains use only their season table, other terrains only the snow table in winter (never composed) | composing tables washed winter grass ice-blue |
| 2026-12-04 | Nature props use category `prop` (`prop/<id>/base|above|depleted|burnt`), origin = bottom centre of the footprint; canopy `above` has its own origin + `above_offset` | Step 07 keys; `nature` category left reserved |
| 2026-12-04 | Build modules may produce several sets (`SETS` + `build_sets`); build checks identical keys/rects across them | season atlases from one generator run |
| 2026-12-04 | Animation keys are global in the runtime (frame keys are per variant): a season-variant module declares each animation in its canonical set only; `validate.cross_set_errors` enforces the loader's cross-set rules offline | F5 found 2 duplicate-animation errors per nature season set |
| 2026-12-04 | 1-px plant stems are not outlined (herbs: outlined leaf rosette instead) | the selective outline turned stems black and hid the season remap |
| 2026-12-04 | Chunk bake target = 512² surface per chunk, depth buffer disabled (`surface_depth_disable`, counted 1 MiB each); bakes resumable in 37 units, new surface swapped in only when complete | a full chunk bake is estimated above the 3 ms slice in the VM; old art must stay visible |
| 2026-12-04 | Overlay mask rule = neighbours with priority ≥ H (Step 08 §5), replacing Step 07's "exactly H"; `tools/art/tile_render.py` updated to match (`MAP_OVERLAY_GE`) | no gap where three terrains meet; Python previews and game agree |
| 2026-12-04 | Variant roll = top **10** bits of `rng_hash(x, y, variant_seed)` (LUT 1024 per terrain, roll cache u16) instead of a byte | 8 bits put the 0.03 weight 8.7 % off; 10 bits: worst 3.0 % on the 100,000-sample test (Python mirror) |
| 2026-12-04 | Animated layers are drawn per frame *under* a chunk surface that is transparent there; static overlays stay baked on top | correct layer order without baking animated frames |
| 2026-12-04 | Staleness is polled (render stamp, art epoch, neighbour residency mask per chunk) instead of a pushed dirty list | edits, seasons and streaming all reduce to one compare per chunk in the interest area |
| 2026-12-04 | Journal = `ds_map` (key layer·2³²+y·65536+x → latest value), only the active map logs; test scenes/selftests stash and restore it | de-duplication for free; demo edits never leak into world deltas |
| 2026-12-04 | Delta ids are saved with name tables (`terrain_names`, `object_names`) and remapped by name on load | a later manifest that reorders terrains/props must not corrupt saves |
| 2026-12-04 | Input action `sprint` (Shift / left-stick click, gameplay) added for the demo camera | Step 08 asks for Shift = fast; game code reads actions, not keys |
| 2026-12-04 | MAP_DEMO is not a save-allowed scene (only RENDER_TEST/ART_TEST are) | the demo map is not the world; its journal is stashed |
| 2026-12-04 | **Reverses the line above:** MAP_DEMO is save-allowed (Step 09) | Step 09 acceptance saves/loads placed structures in the demo; the demo journal stays stashed, structures go to `world_delta.buildings` |
| 2026-12-04 | Structure floors are **terrains** (interior flag, no overlays), not object props; walls/windows/doorways/furniture are 16×16+ object props with `_ruin`/`_burnt` variants | collision, nav cost, bake, journal and save reuse Step 08; one object per cell is enough |
| 2026-12-04 | Door leaf drawn by bld (GROUND order 10) over a `doorway_closed`/`doorway_open` sill prop; collision swaps with `map_set_object(..., rebake=false)` | no chunk re-bake per door use; 3-frame animation without baking frames |
| 2026-12-04 | Structure placements saved in `world_delta.buildings` with their "under" tiles (+ name tables), door states/hp in module `structures`; restored records skip placement checks | a remove after a load must restore the original ground exactly |
| 2026-12-04 | Ruin/burnt layout = `rng_hash(wx, wy, string_hash(style id))` per cell (keep / rubble / nothing), mirrored in `tools/structure_defs.py`; selftest `bld.plan_parity` compares hashes | deterministic by world position; previews match the game |
| 2026-12-04 | Mirrored definitions get their own roof frame `structure/<id>/roof_m` instead of flipping the sprite | light from the top-left must not flip |
| 2026-12-04 | Structure placement clears props of `structures.json` `clear_families` (flowers, tall_grass, herb, bones, bush) anchored inside the footprint; they return on remove; `map_prop_family(id)` added to the registry | playtest: blue flowers stopped a house |
| 2026-12-04 | `clear_props` (`boulder_small`) as well; `bld place` without x y centres the footprint on the crosshair; a refusal blinks the footprint + blocking cell red | playtest: a refusal named an off-screen rock-terrain cell the user could not see |
| 2026-12-04 | Structure layouts are compiled at boot and on registry rebuild (`bld__precompile_all`), not on first placement | playtest: `bld stress` max 3.6 ms (avg 0.63) over the 2 ms placement budget, from first-use compiles |
| 2026-12-04 | Structures write their tiles with one `map_set_block` (batch: raw writes + journal, one derive pass, versions once per chunk, one dirty area) and the overlap check filters candidate structures by bounding box first; `bld stress` prints the slowest definition and the check share | playtest after precompiling: stress 100 max 2.83 ms, stress 250 max 3.59 ms (avg 0.33) |
| 2026-12-04 | Save selftests stash/restore the live structure state (`selftest__bld_stash`) | a test world_delta load would otherwise drop the structures of a running demo |

| 2026-12-04 | World stage seeds = first 8 bytes of SHA-256("<seed>:<stage>") → PCG64; zlib level 6; bin layers terrain u8, object u16, above u16, variant u8, region u8, height u8 (8 KiB per chunk, one zlib stream) | Step 10 req 1/4; deterministic, one decompress per chunk |
| 2026-12-04 | Hydrology on a 4× coarse grid; rivers drawn at full resolution as deep water with shallow fords; lakes = depressions deeper than `lakes.min_depth`, capped by area and count (deepest kept) | Python priority flood on 2048² too slow; uncapped fill gave 103 lakes |
| 2026-12-04 | Added blueprint tunables beyond the step text: `regions_cfg.macro_warp(_cell)`, `noise.drain_rise/_radius`, `lakes.max_area/max_count` | first previews: straight region edges; basins swallowed the rivers |
| 2026-12-04 | Region layer covers the sea too (every tile has a region 1..17); `world_meta` region `passable`/`reachable` give land figures | sea belongs to its coastal region for zones/minimap |
| 2026-12-04 | Settlement sites gated on dry passable land (not `buildable`); named settlements get `near` hints; spacing relaxes ×0.85 with a warning before failing; camps fall back (no road rule, then 60-tile margin) with a warning | Ironvein (rock) had no site; Heartlands too crowded for city 2; Saltcoast camps |
| 2026-12-04 | Region entrance = its tile nearest Mournvale; POI/zone levels stratified by distance rank from it; Gallows Hill = highest tile 8–20 away + cone on `h` only | levels rise away from the start; strict local maximum on any slope |
| 2026-12-04 | Settlement plan (Part A proposal): Heartlands capital + 2 cities + 3 towns (Halvern) + 2 villages; cities Saltcoast, Stonemark, Ironvein; towns Thornwood, Brookfen, Saltcoast, Sunken Marsh, Cinder Barrens, Frostmarch; Greymoor 2 villages (Mournvale) + 2 hamlets; Ashen Wastes 0; Void Reach 1 outpost hamlet | Step 10 req 2 (show to owner) |

## 17. Next step
Next: Step 11 (world runtime: loading `overworld.bin` + `world_meta.json`, streaming, zones, portals; see the `TODO(step-11)` rows). Notes: Step 04 checklist still unreported (KI-005); Step 09 re-run of 120 selftests pending.
