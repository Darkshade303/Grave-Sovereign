# System: dev tools — console, overlay, profiler, counters, selftests, static checks (Step 04)

Eyes into the running game (console, F3 overlay, selftest runner) and into the codebase (`tools/gml_lint.py`, `tools/validate_data.py`, `tools/check_all.py`). How-to recipes for everyday use: `docs/DEV_GUIDE.md`.

## Files
| Script asset (IDE folder) | Prefix | Contents |
|---|---|---|
| `scr_dev_prof` (Debug) | `dev_` | profiler scopes, frame statistics, leak counters, memory estimate, F3 overlay + selftest badge |
| `scr_dev_console` (Debug) | `con_` | registry, parser, aliases, exec scripts, history, Tab completion, output ring, panel |
| `scr_dev_commands` (Debug) | `con__cmd_*`, `con_register_builtins` | built-in commands |
| `scr_dev_selftest` (Debug) | `selftest_` | runner: registry, run all / one / prefix, report, badge |
| `scr_dev_selftests` (Debug) | `selftest_con_*`, `selftest_prof_*`, `selftest_dev_*` | Step 04 tests + `demo.fail` |
| `tools/gml_lint.py`, `tools/validate_data.py`, `tools/check_all.py`, `tools/fixtures/lint/` | — | static checks (Python, stdlib only) |

Anyone may call `dev_prof_begin/end` and `dev_count_create/destroy` (safe before `dev_prof_init`). The console registry and `con_exec` exist in every build; the panel, overlay, history, autoexec and selftests only when `DEBUG` is true.

## Boot and frame flow (obj_game)
Create: `log_init` → **`dev_prof_init()`** → data … input/render/cam → **`con_init()` → `con_register_builtins()` → `dev_overlay_init()` → `selftest_init()`** → DEBUG: `selftest_register_core()`, `selftest_register_input_render()`, `selftest_register_dev()`, **`selftest_run()`**, benches, **`con_autoexec()`**.
Step: **`dev_frame_begin()`** → `sched` → `input` → **`con_update()` → `dev_overlay_update()`** → window → state → camera → events → log (each in a `dev_prof` scope). Draw/Post Draw/Draw GUI: scopes `draw world`, `present`, `draw gui`; Draw GUI ends with **`dev_frame_end()`** (CPU ms of the frame). GUI callbacks: overlay order 900, console 1000 (drawn last, on top). Clean Up: `con_shutdown()` (history file, font).

## Console (`scr_dev_console`)
- **Panel:** bottom 40 % of the logical GUI (`render_gui_w/h`), black 82 %, lines coloured by kind (`ConLine`: DBG grey, INFO white, WARN yellow, ERROR red, CMD cyan, OK green). 500-line output ring; PageUp/PageDown (one page), mouse wheel (3 lines). Long lines are clipped, not wrapped.
- **Open/close:** `console` action (backtick, F2) opens and pushes `InputCtx.CONSOLE` (owner `"console"`), so gameplay input stops the next frame; the same action or Esc closes and pops. `keyboard_string` is cleared on open (the opening key is not typed). While open the console reads raw keys (Enter, ↑/↓, Tab, PageUp/PageDown, Esc) — the one place that does; game code uses actions.
- **Text entry:** `keyboard_string` (control characters and backticks stripped, 240 chars max). Enter runs the line; ↑/↓ browse the history (100 lines, `dev/history.txt`, saved after every command and on exit).
- **Tab:** completes the first word (command first words + aliases) or, after a space, the second word of a two-word command; several matches are listed once and repeated Tab cycles them. A unique match adds a space, so `reload` + Tab + Tab gives `reload data `.
- **Log lines** from the Step 02 ring buffer appear in the console (pulled with `log_seq()` / `log_ring_line(seq)`; one compare per Step when nothing is new). Command output is *not* written to the log.
- **Cost closed:** one `log_seq` compare + one `input_pressed` per Step; no drawing, no strings.
- **Font:** `font_add` of `consola.ttf` / `cour.ttf` / Consolas / Courier New (file names first; "Consolas" by name made FreeType print "unable to find font file"), 10 pt, else the built-in font (`TODO(step-17)`: UI font kit). Counted as `DevRes.FONT`, freed in `con_shutdown`.

### Command registry
`con_register(name, help, fn, [args])` → Bool.
- `name`: lowercase, one or two words (`"reload data"`). Resolution: the two-word name if registered, else the one-word name — the longest registered prefix wins (`con_resolve(tokens)`).
- `args`: array of `{name, type: "int"|"float"|"string"|"bool", optional, def, rest}` (`def` = default, because `default` is a GML keyword; `rest: true` on the last string argument takes the rest of the line). bool accepts true/false/1/0/on/off/yes/no.
- Type or count error → the command does **not** run; prints the error and `usage: name <a:int> [b:float]`.
- `fn(args)` receives a struct `{<arg name>: value}`; it prints with `con_print(text, [ConLine])`, `con_ok`, `con_warn`, `con_error` — never `show_debug_message`.
- Line syntax: words separated by spaces, `"double quotes"` group words (`\"` and `\\` escapes inside quotes), `;` separates commands, a line starting with `#` is a comment.
- Other API: `con_unregister(name)`, `con_exists`, `con_command_names()`, `con_command_help(name)`, `con_exec(line, [depth])` → errors printed, `con_exec_file(name, depth)`, `con_exec_depth()`, `con_submit(line)`, `con_tokenize(line)` → `{tokens, error}`, `con_split_commands(line)`, `con_quote(text)`, `con_parse_args(cmd, tokens, first)`, `con_complete()`, `con_complete_candidates(line)` → `{list, base}`, `con_open/close/is_open`, `con_input_line()`, `con_clear()`, `con_output_count()`, `con_alias_set(name, line, [save])`, `con_alias_get`, `con_alias_names()`, `con_autoexec()`, `con_init`, `con_update`, `con_draw`, `con_shutdown`. Test hooks: `con__capture_begin/end()`.

### Aliases and scripts
- `alias name "line"` defines (one word, not a command name), `alias name ""` removes, `alias name` shows, `alias` lists. Saved to `dev/aliases.txt` (lines `alias name "line"`), loaded at boot. Extra words typed after an alias are appended to its line.
- `exec file` runs `dev/<file>` (`.txt` added when the name has no extension; `..`, drive letters and absolute paths refused): one command per line, `#` comments.
- `dev/autoexec.txt` (optional) runs at DEBUG boot after selftests and benches.
- **Recursion limit 4** (`CON_RECURSION_MAX`): aliases and exec nest at most 4 deep; deeper prints `recursion limit (4) reached at: …` and stops (a self-calling alias cannot hang the game).

### Built-in commands (`con_register_builtins`)
| Command | Args | Does |
|---|---|---|
| `help` | `[command...]` | list commands (+ aliases, keys) / one command's help + usage |
| `echo` | `[text...]` | prints the text |
| `clear` | — | clears the output |
| `alias` | `[name] [line]` | list / show / set / remove (`""`) an alias |
| `exec` | `<file>` | run `dev/<file>` |
| `fps` | — | fps, fps_real, frame ms avg/max (120 f), 1 % low, CPU ms |
| `scale` | `[multiple:int]` | view, window, world scale, bars, gui_scale, logical GUI; `scale 1..4` sets the windowed multiple (`render_window_set_multiple`) |
| `reload data` | — | `data_reload_all()`; prints rows, balance OK/FAILED, errors/warnings logged during the reload |
| `log tail` | `[n=20]` | last n log lines (coloured) |
| `log level` | `<level> [category]` | global minimum level, or a per-category override; `default` removes an override |
| `log path` | — | log file path |
| `log copy` | `[n=50]` | last n log lines to the clipboard (`clipboard_set_text`) |
| `selftest` | `[filter]` | all / one name / module prefix; FAIL lines + summary |
| `overlay` | `[on:bool]` | toggle or set the F3 overlay |
| `counters` | — | alive / peak / created per resource kind + memory estimate |
| `rtest` | `[on:bool]` | enter/leave the Step 03 render test scene (`GameState.RENDER_TEST` ↔ `MENU`) |
| `pause` | `[on:bool]` | PLAYING ↔ PAUSED (Step 06; Esc does the same in PLAYING) |
| `spawn` | `<def> [n:int=1]` | Step 15 (`scr_actor_dev`): n actors on free spots around the hero / camera centre (`sim` stream) |
| `actors` | — | Step 15: counts by kind / tier / map, pool, defs, update / draw / query cost |
| `kill` | `<id\|all\|kind>` | Step 15: kill one actor, every actor, or every actor of a kind (death clip, `actor_died` logged) |
| `inspect` | `[id:int]` | Step 15: every field of an actor (default nearest to the mouse), circle highlight 5 s |
| `actor churn` | `[on:bool]` | Step 15 soak test: kill + respawn one `dummy_humanoid` per second |
| `actor prof` | `[on:bool]` | Step 15: F3 line `actors prof` with ms/frame per phase (think + state, separation, collision move, anim, layer draw) and part-cache rebuilds per frame |

Save commands (`save`, `load`, `saves`, `continue`, `newgame`, fault tools): `docs/systems/save.md`.

## Profiler (`scr_dev_prof`)
- `dev_prof_begin(name)` / `dev_prof_end(name)`: inclusive µs (`get_timer()`), nesting up to 32, the same name may run several times per frame (summed). Up to 48 names; slots are created on first use (one struct lookup per call, no allocation after that).
- Mismatch (`end` without `begin`, `end` of a scope that is not innermost, scope still open at `dev_frame_begin`) → counted (`dev_prof_unmatched()`) and **asserts** (throws in DEBUG). A wrong `end` whose name is open further down drops the scopes above it so the stack recovers.
- Per scope: last frame, average and max over 120 frames (`dev_prof_last_us`, `dev_prof_avg_ms`, `dev_prof_max_ms`); `dev_prof_names()`, `dev_prof_depth()`.
- Frame: `dev_frame_begin()` (start of Step: rolls the window, records `delta_time`), `dev_frame_end()` (end of Draw GUI: CPU time), `dev_frame_stats()` → shared `{fps_avg, ms_avg, ms_max, low1_fps, cpu_avg, cpu_max}` (1 % low = mean of the worst 1 % of the last 600 frame times, as FPS; sorts: call ≤ 4×/s).
- Scopes in obj_game: `sched`, `input`, `console`, `overlay`, `window`, `state` (game logic + render test), `camera`, `events`, `draw world`, `present`, `draw gui` (contains `overlay` and `console`).

## Leak counters and memory estimate
- `dev_count_create(DevRes.kind, [bytes])` right after a successful create, `dev_count_destroy(kind, [bytes])` right before/after the free. Kinds (`enum DevRes`, append only): `POOL, BUFFER, SURFACE, SPRITE, DS, PARTICLE, TIMESOURCE, VBUFFER, FONT`. Going below 0 → WARN once.
- Query: `dev_count_alive|peak|created|bytes(kind)`, `dev_count_name(kind)`. Struct pools: `dev_pool_watch(name, pool)` / `dev_pool_unwatch(name)` (overlay shows in use / peak / free).
- `dev_mem_estimate()` → `{buffers, surfaces, sprites, total, gc_objects}`: tracked bytes only (buffers + vertex buffers, surfaces w×h×4, added sprites w×h×4×frames) + `gc_get_stats().num_objects_in_generation` summed. Allocates — overlay rebuild only.
- Wired now: `rq_create/rq_destroy` (DS), render's 1×1 surface (SURFACE, freed at once) and pixel sprite (SPRITE), input overrides save/load buffers (BUFFER), console font (FONT); Step 05: every art page `sprite_add` and the placeholder (SPRITE, w×h×4 bytes). Every later step wires its own creates.

## Overlay (F3, DEBUG)
Top-left, small, built-in font: FPS (current, real, average, 1 % low), frame ms avg/max + CPU ms, one line per profiler scope (avg / max ms, `overlay` turns orange above 0.3 ms), unmatched profiler calls (red), alive/peak per resource kind, watched pools, memory estimate, `tiers A/N/F 0/0/0` (`TODO(step-45)`), log WARN/ERROR counts + unexpected asserts, last selftest result (green/red with names). Strings are rebuilt every 15 Steps (4 Hz) only while visible; hidden = one action check per Step. API: `dev_overlay_init`, `dev_overlay_update`, `dev_overlay_draw`, `dev_overlay_set(on)`, `dev_overlay_visible()`, `dev_overlay_badge(text, colour, frames)`, `dev_overlay_add_section(name, fn)` (Step 05: systems add lines; `fn(lines, cols)` runs at the 4 Hz rebuild, before the memory line; the asset system adds two `art:` lines).
**Selftest badge** (top-right, also when the overlay is hidden): green `N pass` for 10 s after a clean run; red `M fail` stays until the next run.

## Selftest runner (`scr_dev_selftest`)
- `selftest_init()`, `selftest_register(name, fn, [manual_only=false])` — names `module.case` (lowercase; WARN otherwise); re-registering a name replaces it (WARN).
- `selftest_run([filter=""], [quiet=false])` → `{passed, failed, ran, failed_names, failed_msgs, ms, filter}`. `""` = every non-manual test; an exact name runs that test (manual-only included); otherwise a prefix (`util` or `util.`) runs that module's non-manual tests. Each test runs in try/catch and is timed; a test passes when it returns `true` and no unexpected assert failed. After each test the runner clears `log_set_expected` and leaves input test mode if a test threw inside it (`input__test_cleanup`).
- Output: `PASS name (x ms)` / `FAIL name :: message` per test, then `SELFTEST: N passed, M failed (x.xx s) [filter] :: names` (log → console); badge; report `dev/selftest_last.txt` (summary, date/build/runtime, one line per failure). `quiet` skips all of that (used by the runner's own test).
- `selftest_last()`, `selftest_count()`, `selftest_names()`, `selftest_is_manual(name)`.
- At DEBUG boot `selftest_run()` runs everything once; failures never block startup (the splash shows the totals).
- Registration functions: `selftest_register_core()` (Step 02, 41 tests), `selftest_register_input_render()` (Step 03, 15), `selftest_register_dev()` (Step 04, 10 + manual `demo.fail`), `selftest_register_asset()` (Step 05, 13), `selftest_register_save()` (Step 06, 16). Each step adds one such function and calls it from obj_game's DEBUG block.

### Step 04 selftests
`con.tokenize_quotes`, `con.split_commands`, `con.two_word_match`, `con.type_errors`, `con.alias_recursion`, `con.completion`, `prof.nesting`, `prof.unmatched`, `dev.counters`, `selftest.runner`; manual-only `demo.fail` (always fails with a message). Profiler/counter/runner tests swap `global.__dev` / `global.__selftests` for a fresh one and restore it, so the live game's numbers are untouched.

## Static checks (Python, stdlib only; run from any folder)
### `tools/gml_lint.py` (`--root`, `--selftest`, `--quiet`)
Scans `scripts/**/*.gml` and `objects/**/*.gml`; strings and comments are blanked first. Output `path:line: ID message`, summary `lint: N errors, M warnings (F files) [per-rule counts]`, exit 1 on errors.
| Rule | Level | Check |
|---|---|---|
| L01 | error | `( [ {` balance |
| L02 | error | duplicate top-level function / constructor / macro / enum names across scripts |
| L03 | error | call to a §6-prefixed function (`util_`, `con_`, `font_` …) that is defined nowhere (GameMaker `font_*` built-ins allow-listed); `obj.method()` calls ignored |
| L04 | error | deprecated/removed functions (`array_length_1d`, `execute_string`, `instance_create`, …) |
| L05 | error | `var`/parameter named after a built-in (`x`, `y`, `health`, `speed`, `id`, `depth`, …) |
| L06 | error | `random`, `random_range`, `irandom`, `irandom_range`, `choose`, `randomize`, `random_set_seed` … outside `scr_debug*` **and `scr_dev*`** scripts, unless the line has `// lint:allow-random <reason>` |
| L07 | warn | top-level public function (no `__`) without `/// @function`; parameters documented by `@param` lines **or** by the `@function name(a, b)` signature, whose argument count must match; `@returns` when the body returns a value. Test-case functions in `*selftests` scripts are exempt (their registration list documents them) |
| L08 | warn | `TODO` without `(step-NN)`; every TODO goes to `tools/out/todo_inventory.md`, grouped by step |
| L09 | warn | file > 1,500 lines |
`--selftest`: every folder `tools/fixtures/lint/L0N/{bad,good}/scripts/...` is linted as a mini project; `bad` must raise L0N, `good` must not (18 checks).

### `tools/validate_data.py` (`--file`, `--schema balance|input|text`)
Parses every `datafiles/data/**/*.json` (skips `selftest/`), UTF-8 with or without BOM. Messages in the GML loader format, `ERROR|WARN  file :: id :: field :: message`; summary `validate_data: N files, E errors, W warnings`; exit 1 on errors.
- `balance.json`: `BALANCE_KEYS` table (path → type, min, max); missing/wrong type/out of range = error; keys not in the table = WARN (add them when a step adds balance keys).
- `input.json`: rows (id pattern, unique, required fields, types, unknown fields WARN), type/contexts/buffer_ms, binding strings and per-device lists, axis slots, `settings` ranges.
- `text/<lang>.json`: nested objects of string leaves, key segments `[a-z0-9_]`, odd placeholders WARN.
- `CROSS_REFS` list `(file, field, target file)` — every value must be an id (rows) or key (text) of the target. Empty in Step 04; later steps append.
- `--file x.json` validates one file, schema by name (`balance.json`, `input.json`, `text/*.json`) or `--schema`.

### `tools/check_all.py` (`--only a,b`, `--fast`, `-v`)
Checks: `env` (check_env.py), `lint`, `lint-selftest` (slow), `data`, `art` (`tools/art/validate.py`, Step 05), `art-selftest` (slow, `tools/art/selftest.py`). Prints `PASS|FAIL|SKIP name <last output line> (s)`; a failing check also prints its last 25 lines. Final `ALL OK` (exit 0) or `FAILED: n` (exit 1).

## Extension recipes
- **Command:** in your system's init (after `con_init`), `con_register("name sub", "help ≤ 80 chars", my__cmd_fn, [{name: "n", type: "int", optional: true, def: 1}])`; `my__cmd_fn(_a)` uses `_a.n` and prints with `con_ok("what changed")`.
- **Selftest:** write `selftest_<module>_<case>()` returning `true` (fail with `assert_*`), register in your step's `selftest_register_<x>()` as `"module.case"`; add the register call to obj_game's DEBUG block. Manual-only: third argument `true`.
- **Profiler scope:** `dev_prof_begin("name")` … `dev_prof_end("name")` around the work (same frame, every exit path).
- **Counter:** `dev_count_create(DevRes.X, bytes)` after create, `dev_count_destroy(DevRes.X, bytes)` at free; new kind = append to `DevRes` before `COUNT` + a name in `dev_prof_init`.
- **Data schema:** new content file → a `schema_<name>` function + `SCHEMAS` entry (+ `schema_for` name rule) in `validate_data.py`; balance keys → `BALANCE_KEYS`; id links → `CROSS_REFS`.
- **Check:** one entry in `check_all.py` `CHECKS`.

## Budgets
| Item | Budget | Measured |
|---|---|---|
| console closed | ≈ 0 | one compare + one action check per Step (not measured yet) |
| overlay on (own scope `overlay`) | ≤ 0.3 ms | _pending first run (overlay line "overlay")_ |
| overlay off / console closed FPS | = Step 03 baseline ± 1 | _pending_ |
| profiler | ~1–2 µs per scope call (VM) | ~12 scopes/frame |
No per-frame allocation in the profiler, counters, closed console or hidden overlay; overlay strings 4 Hz, console strings only when lines arrive.

## Limits / TODO
- `TODO(step-17)`: console font → UI font kit. `TODO(step-45)`: overlay tier counts.
- Console lines are clipped at the right edge (no wrapping); the cursor is always at the end of the line (no ←/→ editing).
- `reload data` re-reads files, but values cached at boot (camera, render queue, scheduler, input bindings) need a restart.
- Profiler times are inclusive; a scope that throws before its `end` is reported as unmatched at the next frame.

## Step 16 (player + interaction)
Commands (`scr_player_dev`): `testobjects [clear]`, `speedtest`, `debug interact [on|off]`, `footsteps [on|off]`; F3 section `player` (2 lines). Keys in PLAYING: Esc pause overlay, F1 controls help. Details: `docs/systems/player.md`, `docs/systems/interaction.md`.
