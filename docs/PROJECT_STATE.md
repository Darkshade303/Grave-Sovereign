# PROJECT STATE — Grave Sovereign (project `GraveSovereign`, pack name "NM")
> **Claude: keep this file under ~600 lines.** One line per fact; details go to `docs/systems/<system>.md`; update at the end of every step, part, fix and content pack; chat mode = output the complete file in one code block.

Last updated: `2026-12-03` · after `Step 03 (Done)` · written by `Claude Code`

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
| Versions | `SAVE_VERSION` 1 · world seed n/a (Step 10) · world baseline hash n/a · art/data manifest versions n/a |

## 2. Locked decisions
Authoritative: Master Brief §3 (copy: `CLAUDE.md`, with a one-line note on the project name). Approved changes since Step 01: project/asset name `GraveSovereign` instead of `NM` (§16). Extra GM objects or rooms beyond `obj_boot`, `obj_game`, `rm_boot`, `rm_game`: none.

## 3. Step progress
| Step | Status | Date | Notes (what exists, selftests, caveats) |
|---|---|---|---|
| `01 project-bootstrap` | `Done` | 2026-12-03 | Acceptance tests 1–10 pass: boots at 3× (1440×810), splash correct, 60/60 FPS, LOADING→MENU, 1-px green view frame crisp (fixed: zero-height filled rects drew nothing → stretched `px_sprite`), datafiles OK, Alt+Enter OK, `obj_game: cleanup`, `check_env.py` ENV OK + FAIL path, `tools/out/` ignored. IDE assets added by Claude via `.yy` edits (user request). |
| `02 core-services` | `Done (2b/3 pending)` | 2026-12-03 | util, log/assert, rng (xoshiro128**), events, scheduler, data registry + balance, text `T()`. First run: 42/42 selftests PASS in 741 ms, no compile errors, no unexpected WARN/ERROR; GML RNG outputs match `tools/core_ref.py`; bench rng 2.6 µs, emit(10) 10.7 µs, emit(0) 1.2 µs. Two compile fixes: `LogLevel.DEBUG`→`DBG` (macro clash), `1e-9`→`0.000000001`. Still to tick: 2b (`nm.prev.log` after a 2nd run), 3 (forced fail). |
| `03 input-camera-render` | `Done` | 2026-12-03 | input actions + context stack + buffers/repeat/chords + hot-plug + rebinding model (`input.json`, 30 actions, 0 conflicts); integer world scale + letterbox via Post Draw; integer GUI scale via `display_set_gui_maximise`; camera follow/bounds/shake/pixel snap; 7 render passes; counting-sort y-queue; DEBUG test scene `RENDER_TEST`; 15 new selftests. First F5 (2026-12-03): compiles, scene renders at 3× 1440×810, 60 FPS, mouse readouts correct; v1 budgets missed (input 0.330 ms, rq sort 0.504 ms/59) → v2: rq sort 0.008 ms ✓, cam ≤ 0.018 ms ✓, input 0.24–0.26 ms (still > 0.1, reported, KI-004); fps_real ~600. Verified by screenshots: 2× and 3× layouts, shake, UI context blocks gameplay. Boot: **57 passed, 0 failed (822 ms)**, no unexpected WARN/ERROR, no GUI-maximise warning; bench rq 500 sort+dispatch 0.488 ms ✓; binding conflicts 0. 470 squares: 60 FPS (fps_real 172). ui_accept counts in the UI context. Not checked by the user: F11/Alt+Enter, 4× window, gamepad (none connected). |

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
- log: `log_debug|info|warn|error(cat,msg)`, `log_write`, `log_once(key,level,cat,msg)`, `log_flush`, `log_update`, `log_shutdown`, `log_recent(n)`, `log_count(level)`, `log_file_path`, `log_exception_text`, `log_set_ring_size`, `log_set_min_level`, `log_set_expected`; assert: `assert_true|eq|near|fail`, `assert_failure_count`, `assert_expected_count`
- rng: `rng_init`, `rng_seed_all(master)`, `rng_get(name)`, `rng_stream_create(name,master)`, `rng_stream_seed`, `rng_next`, `rng_real01`, `rng_int(r,lo,hi)` (inclusive), `rng_range(r,lo,hi)` ([lo,hi)), `rng_chance`, `rng_pick`, `rng_pick_weighted`, `rng_pick_weighted_by`, `rng_shuffle`, `rng_gauss`, `rng_state_get|set`, `rng_export_all`, `rng_import_all`, `rng_hash(x,y,salt)`, `rng_hash01`, `rng_string_hash(str)`, `rng_mul32`, `rng_fmix32`
- events: `evt_init`, `evt_on(event,owner,fn,[prio])`, `evt_off(event,owner)`, `evt_off_owner(owner)`, `evt_emit`, `evt_post`, `evt_flush`, `evt_scratch`, `evt_subscriber_count`, `evt_queue_length`
- sched: `sched_init`, `sched_register(name,fn)`, `sched_has_callable`, `sched_after|every(clock,...)`, `sched_cancel|cancel_name|cancel_owner`, `sched_now(clock)`, `sched_tick_real`, `sched_advance_game(minutes)`, `sched_update`, `sched_job_add|cancel|count`, `sched_jobs_run`, `sched_export`, `sched_import`, `sched_timer_count`; constructor `Scheduler(budget_ms, cap)`
- data: `data_init`, `data_path(rel)`, `data_read_text`, `data_load_json`, `data_get(s,key,default)`, `data_type_name`, `data_err`, `data_check`, `data_load_rows`, `data_register_type(name,file,validator)`, `data_unregister_type`, `data_reload`, `data_reload_all`, `data_row(type,id)`, `data_has`, `data_ids`, `data_count`, `data_balance_load`, `data_bal(path,default)`, `data_balance_ok`
- text: `data_text_init(lang)`, `data_text_load_files`, `T(key,[args])`, `data_text_has`, `data_text_format`
- selftest/dev: `selftest_register`, `selftest_register_core`, `selftest_run_all` (TODO step-04), `dev_bench_core`

**Input** → `docs/systems/input.md`
- `input_init|update|shutdown|reset_states|on_async_system`, `input_pressed|held|released|value|x|y|buffered|consume|repeat|nav_x|nav_y(id)`, `input_action_exists`, `input_action_is_pointer`, `input_poll_us`
- contexts: `input_ctx_push(ctx,owner)`, `input_ctx_pop(owner)`, `input_ctx_top|depth|name|describe`; devices: `input_device_active|name`, `input_pad_index`, `input_pad_last_event`
- rebinding: `input_bind_get|set|conflicts|reset|reset_all`, `input_overrides_save|load|path`

**Render / camera** → `docs/systems/camera_render.md`
- render: `render_init(cap,margin)`, `render_shutdown`, `render_layout_create|compute`, `render_update_window`, `render_window_best_multiple|set_multiple|multiple`, `render_set_gui_scale_override`, `render_scale|offset_x|offset_y|window_w|window_h|gui_w|gui_h|gui_scale`, conversions `render_win_to_view_*|view_to_win_*|win_to_gui_*|gui_to_win_*|world_to_win_*|win_to_world_*|world_to_gui_*`, `render_win_outside`, `render_update_mouse`, `render_mouse_win|view|world|gui_x/y`, `render_mouse_outside`, `render_register(pass,owner,fn,[order])`, `render_unregister_owner`, `render_pass_count`, `render_draw_world|draw_gui|present`, `render_rq`, `render_rq_us`, `render_px_sprite`, `render_rect`, `render_rect_outline`
- rq: `rq_create(cap,margin)`, `rq_destroy(q)`, `rq_begin(q,y0,y1)`, `rq_submit(q,feet_y,id,drawer,data)`, `rq_sort`, `rq_dispatch`, `rq_drawer_register(name,fn)`, `rq_count`, `rq_sorted_entry`, `rq_entry_y|id`
- cam: `cam_init(k,decay,max_px)`, `cam_update`, `cam_step(C)`, `cam_set_target`, `cam_snap`, `cam_set_bounds`, `cam_clear_bounds`, `cam_set_smoothing|get_smoothing`, `cam_shake`, `cam_trauma`, `cam_view_x|y`, `cam_center_x|y`, `cam_update_us`
- dev: `dev_rtest_start|stop|update|post_cam`, `dev_bench_render`; selftests `selftest_register_input_render`

## 6. Global singletons, macros, enums
| Name | Kind | Meaning / value | Owner step |
|---|---|---|---|
| `TILE`, `VIEW_W`, `VIEW_H`, `GUI_REF_W`, `GUI_REF_H`, `CHUNK_TILES`, `WORLD_TILES`, `DT` | macro | 16, 480, 270, 960, 540 (GUI reference size; logical size comes from Step 03), 32, 2048, 1/60 (Master Brief §3) | 01 |
| `TIME_SCALE` | macro | 1 game minute per real second (Step 12 owns the live value) | 01 |
| `SAVE_VERSION` | macro | 1 | 01 |
| `DEBUG` | macro | `GM_build_type == "run" \|\| debug_mode` | 01 |
| `GAME_TITLE` | macro | `"Grave Sovereign"` | 01 |
| `GameState` | enum | `BOOT`, `MENU`, `LOADING`, `PLAYING`, `PAUSED`, `RENDER_TEST` (03) (append only) | 01 |
| `obj_game` | singleton instance | persistent controller, created by `obj_boot`, single-instance guard | 01 |
| `Ease`, `LogLevel`, `SchedClock` | enum | easing curves; DBG/INFO/WARN/ERROR (not DEBUG: macro clash); REAL/GAME (append only) | 02 |
| `RNG_M32`, `RNG_2POW32`, `RNG_GOLDEN`, `RNG_HASH_YADD`, `RNG_FNV_OFFSET`, `RNG_FNV_PRIME` | macro | hash/RNG constants (documented in core.md) | 02 |
| `EVT_MAX_DEPTH` (8), `LOG_FILE_NAME`, `LOG_PREV_FILE_NAME`, `LOG_FLUSH_FRAMES` (60), `DATA_BALANCE_FILE`, `SELFTEST_FORCE_FAIL` (false) | macro | core limits/paths; test switch | 02 |
| `InputCtx` (GAMEPLAY, UI, DIALOGUE, CONSOLE, CUTSCENE, COUNT), `InputType`, `InputSrcKind`, `InputDevice` (KBM, PAD), `RenderPass` (GROUND, SHADOWS, ENTITIES, ABOVE, LIGHTING, WORLD_UI, GUI, COUNT) | enum | append only | 03 |
| `INPUT_DATA_FILE`, `INPUT_OVERRIDES_REL`, `INPUT_CTX_MAX_DEPTH` (8), `INPUT_DIGITAL_THRESHOLD` (0.5), `INPUT_DIAG`, `RTEST_*` | macro | input paths/limits; test-scene constants | 03 |
| `global.__input`, `global.__render`, `global.__cam`, `global.__rq_drawers`, `global.__rq_drawer_names`, `global.__rtest` | global | Step 03 module state (`__` = private) | 03 |
| `global.idgen`, `global.rng` (+ `.world/.loot/.combat/.ai/.sim/.quest/.cosmetic`), `global.rng_stream_names`, `global.rng_master_seed`, `global.sched`, `global.__log`, `global.__evt`, `global.__data`, `global.__text`, `global.__sched_callables`, `global.__selftests` | global | core singletons (`__` = module-private) | 02 |

## 7. Data files and schemas
| File | Schema doc | Rows | Owner step |
|---|---|---|---|
| `datafiles/data/balance.json` | `docs/schemas/balance.md` | nested (9 keys; `camera.*`, `render.*` added in 03) | 02 |
| `datafiles/data/input.json` (type `input_actions`) | `docs/schemas/input.md` | 30 actions + `settings` | 03 |
| `datafiles/data/text/en.json` | `docs/schemas/text.md` | 6 keys (`debug.*`) | 02 |
| `datafiles/data/selftest/{bad_rows,broken,text_dup}.json` | test fixtures (deliberately invalid) | — | 02 |
| row-file template | `docs/schemas/_TEMPLATE.md` | — | 02 |

## 8. Save modules and versions
`SAVE_VERSION` = 1. No modules yet (Step 06). Export/import ready for Step 06: `rng_export_all/import_all`, `sched_export/import`, `util_idgen_export/import(global.idgen)`.

## 9. Event names registry
Event bus exists (Step 02). Authoritative list: `docs/systems/events.md` (naming rules, payload lifetime rule). Game events: 2 — `input_device_changed`, `render_scale_changed` (Step 03).

## 10. Console commands
None yet (console arrives in Step 04). Step 03 test scene keys: hotbar 1 shake, 2 smoothing, 3 window 2x/3x/4x, 4 UI context (pop: Esc/Backspace/B), 5 +200 squares, 6 clear.

## 11. Selftests
57 selftests = 42 Step 02 + 15 Step 03 (`selftest_render_scale_math`, `_render_conversions`, `_rq_stability`, `_rq_random_order`, `_rq_capacity_and_cull`, `_cam_follow_bounds_shake`, `_input_ctx_token_depth`, `_input_ctx_consumed_press`, `_input_ctx_held_reset`, `_input_system_passthrough`, `_input_buffer_consume`, `_input_diagonal`, `_input_repeat`, `_input_chord`, `_input_rebind_conflicts`). Step 02 tests: 42 (`selftest_util_*` 9, `selftest_log_*` 2, `selftest_rng_*` 11, `selftest_evt_*` 6, `selftest_sched_*` 6, `selftest_data_*` 4, `selftest_text_*` 3, `selftest_meta_force_fail`), run at boot in DEBUG by the temporary hook (TODO step-04). Last full run: 2026-12-03 (Step 03), 57 passed, 0 failed, 822 ms.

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
| Object events | `obj_game` Post Draw (type 8, num 76), Async – System (type 7, num 75) | obj_game | 03 (by Claude via `.yy`) |
| Included File | `input.json` | datafiles/data | 03 |
| Folders | Scripts + Core, Data, Input, Render, Assets, Save, Debug, World, Time, Nav, Actors, Combat, Magic, Items, UI, Sim, AI, Society, Economy, Quests, Story, Audio, Home | Scripts | 01 |

## 13. Tuning knobs
`datafiles/data/balance.json` (schema `docs/schemas/balance.md`): `core.log.ring_size` 500, `core.sched.budget_ms` 1.5, `core.sched.catchup_cap` 100, `rng.master_seed` 12345. Macros in `scr_config` (`TIME_SCALE`); `obj_game.loading_frames` = 30 (placeholder). Step 03: `camera.follow_k` 10, `camera.shake_decay` 1.5, `camera.shake_max_px` 6, `render.rq_capacity` 4096, `render.rq_margin` 160; `input.json` settings (dead zone 0.25, trigger 0.5, repeat 350/80 ms, mouse_move_px 3). Last balance change: Step 03 (added keys).

## 14. Debt / TODO
| Tag | What is stubbed or missing | Where (`file::function`) | Raised in |
|---|---|---|---|
| `TODO(step-05)` | 1×1 helper sprite now owned by render (`render_px_sprite`); the asset system may take it over | `scr_render::render_init/render_shutdown` | 01 (moved 03) |
| `TODO(step-04)` | RENDER_TEST entered automatically after LOADING in DEBUG; temporary `show_debug_message` gamepad hot-plug lines | `obj_game Step`, `scr_input::input__pad_discovered/lost` | 03 |
| `TODO(step-12)` | LIGHTING render pass is an empty stub | `scr_render::render_draw_world` | 03 |
| `TODO(step-79)` | rebinding UI; GUI scale override setting (`render_set_gui_scale_override`) | `scr_input` bind API, `scr_render` | 03 |
| — | `data_reload_all()` reloads input rows but does not recompile bindings (restart after editing input.json) | `scr_input` | 03 |
| `TODO(step-15)` | `rq_submit` costs ~2.2 µs per call in the VM (1.1 ms for 500); add a batch submit (arrays of y/id/data) when actors arrive | `scr_render_rq` | 03 |
| `TODO(step-04)` | temporary DEBUG boot hook runs `selftest_run_all` + `dev_bench_core`; replace with selftest runner/console; `validate_data.py` must skip `datafiles/data/selftest/` | `obj_game Create`, `scr_core_selftests::selftest_run_all` | 02 |
| `TODO(step-06)` | save modules for RNG streams, scheduler timers/jobs, `global.idgen`; new-game hook `rng_seed_all(world_seed)` | `scr_core_rng`, `scr_core_sched`, `scr_core_util` | 02 |
| — | live data reload from the project folder (needs sandbox off in a debug-only config) not implemented; reload reads the run copy, F5 picks up edits | `scr_core_data::data_path` | 02 |

## 15. Known issues
Playtest backlog: `docs/BACKLOG.md` (created by U-06): none yet.
| ID | Sev | System / step | Symptom (one line) | Status | Workaround |
|---|---|---|---|---|---|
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
| 2026-12-03 | Selftest registry is explicit (`selftest_register_core`), not discovered by name | GML cannot enumerate functions reliably; Step 04 lint can check every `selftest_` function is registered |
| 2026-12-03 | GML rules learned: never reuse a macro name (e.g. `DEBUG`) as an enum value or identifier; no `1e-9` literals; write constants > 2^31 in decimal | Step 02 compile errors |
| 2026-12-03 | GUI scale applied with `display_set_gui_maximise(gs, gs, 0, 0)` instead of `display_set_gui_size` | exact integer GUI pixels even when W is not divisible by gs; GUI covers the bars |
| 2026-12-03 | Context change latches only buttons pressed on/after the request frame; other held inputs resume from the device | Step 03 §3.3 "consumed press" + "held resumes" both hold |
| 2026-12-03 | Hotbar actions are gameplay-only; the test scene pops its UI context with `ui_back` (Esc/Backspace/B), not key 4 | D-pad is both hotbar 1–4 (gameplay) and ui_nav (ui): sharing contexts would conflict |
| 2026-12-03 | Panel actions (`inventory`…`journal`) fire in gameplay + ui so the same key closes a panel | Step 17 panels |
| 2026-12-03 | y-sort = packed keys `(y−y0)·65536+index` in a ds_list + native `ds_list_sort` (replaces the GML counting sort); input evaluates a flat binding table with no function calls in the per-frame loops | VM loop/call overhead (~0.4 µs per pass) made v1 miss its budgets; ds_list owned by the queue, freed by `rq_destroy` |
| 2026-12-03 | rq budget measured two ways: boot bench with a no-op drawer (queue overhead, the 0.5 ms budget) and live readout including drawing | budget is about the queue, not the art |
| 2026-12-03 | Git: commit after every step; **commit before any step that touches `.yyp`/`.yy`**; GameMaker closed while Claude edits project files | Step 01 item 11 |

## 17. Next step
Next: `Step 04 — Dev console, debug overlay, selftests and static checks` · Blockers: none (optional: confirm F11/Alt+Enter, gamepad) · Notes: project name `GraveSovereign`; Copy-on-Write arrays OFF; core API `docs/systems/core.md`; input `docs/systems/input.md`; render `docs/systems/camera_render.md`; `overlay` action (F3) already bound for Step 04.
