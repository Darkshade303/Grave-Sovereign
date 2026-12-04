# DEV GUIDE — Grave Sovereign

Everyday how-to. Technical details of the dev tools: `docs/systems/dev_tools.md`; art pipeline: `docs/systems/art.md` and `docs/ART_BIBLE.md`.

## Folders
- Project: `D:\Dev\Necro\Necro Project creation space\GraveSovereign` (contains `GraveSovereign.yyp`).
- Prompt pack: `D:\Dev\Necro` (`prompts\`, `design\`, `ROADMAP.md`).
- Save directory (logs, console files, settings): `C:\Users\<you>\AppData\Local\GraveSovereign\` — `logs\nm.log`, `dev\` (console history, aliases, scripts, selftest report), `settings\`.

## Python setup (Windows PowerShell 5.1)
1. Install Python 3.11–3.15 from python.org (tick "Add python.exe to PATH"). Check: `python --version`. If that opens the Microsoft Store, Python is not on PATH.
2. Install the two dependencies: `python -m pip install -r tools\requirements.txt` (run in the project folder).
3. If pip starts *compiling* a package (no wheel for your Python), stop: install Python 3.13 alongside and use a venv: `py -3.13 -m venv .venv`, then `.venv\Scripts\python -m pip install -r tools\requirements.txt`.

## Running the game
Open `GraveSovereign.yyp` in GameMaker LTS 2026, press F5 (green ▶). In a run from the IDE (DEBUG build) the game loads the world (progress bar) and boots into `WORLD_DEMO` (Step 11: fly with WASD, Shift ×2; `map`, `tp`, `world info`; `rtest on` / `map demo` / `art test` open the older test scenes); debug text appears in the IDE Output panel and in the console.

## Hotkeys (DEBUG)
| Key | Does |
|---|---|
| `` ` `` (backtick) or **F2** | open / close the console (Esc also closes) |
| **F3** | debug overlay (FPS, per-system ms, counters, memory, selftest result) |
| **F11** | fullscreen on/off (Alt+Enter works too) |
| **F5** / **F9** | quicksave / quickload (Step 06) |
| **Esc** | pause / resume in PLAYING |
| In the console | Enter run · ↑/↓ history · Tab complete (again = next match) · PageUp/PageDown or mouse wheel scroll |

## Console commands
Type `help` for the list, `help <command>` for one command's usage. Built-ins: `help`, `echo`, `clear`, `alias`, `exec`, `fps`, `scale [1-4]`, `reload data`, `log tail [n]`, `log level <debug|info|warn|error|default> [category]`, `log path`, `log copy [n]`, `selftest [name|prefix]`, `overlay [on|off]`, `counters`, `rtest [on|off]`, `pause [on|off]`. Save commands: see "Saves".
- Quotes group words: `echo "two  spaces"`; `;` runs several commands: `fps; scale`.
- `alias hi "echo hello"` then `hi`; `alias hi ""` removes it; aliases are saved in `dev\aliases.txt`.
- Scripts: put a text file in the save directory's `dev\` folder (one command per line, `#` comments) and run `exec myfile`. `dev\autoexec.txt` runs automatically at every DEBUG start (e.g. `overlay on`).
- After editing JSON: `reload data` re-reads the run copy (see "Editing data"); values the game caches at boot (camera, render, input bindings) still need F5.

## Selftests
- Every DEBUG start runs all selftests once: one `PASS`/`FAIL` line each, then `SELFTEST: N passed, M failed (x s)`. The splash, the overlay and a badge (top-right: green "N pass" for 10 s, red "M fail" until the next run) show the result; the full report is `dev\selftest_last.txt`. Failures never stop the game from starting.
- In the console: `selftest` (all), `selftest util` (one module), `selftest util.math` (one test).
- `selftest demo.fail` proves failure reporting: it always fails (red badge, FAIL line with its message). Run `selftest` afterwards → green again.
- Lines marked `(expected)` are errors the selftests provoke on purpose — not bugs.

## Static checks (Python; run from any folder)
| Command | Checks | Good result |
|---|---|---|
| `python tools\check_all.py` | everything below + environment | last line `ALL OK` |
| `python tools\check_all.py --only lint` / `--only data` / `--fast` | one check / skip slow ones | `ALL OK` |
| `python tools\gml_lint.py` | GML rules L01–L09 (braces, duplicate names, undefined calls, deprecated functions, built-in names, raw `random()`, docs, untagged TODOs, file length) | `lint: 0 errors, …` |
| `python tools\gml_lint.py --selftest` | the linter's own rules against `tools\fixtures\lint\` | `lint selftest: 18 passed, 0 failed` |
| `python tools\validate_data.py` | every JSON in `datafiles\data\` (types, ranges, ids, bindings, text keys) | `validate_data: 3 files, 0 errors, 0 warnings` |
| `python tools\validate_data.py --file <path>` | one file (schema chosen by its name, or `--schema balance`) | — |
| `python tools\check_env.py` | Python, pillow, numpy, project files | `ENV OK` |
Reports: `tools\out\todo_inventory.md` (all TODOs grouped by step; `tools\out\` is git-ignored).

## What to paste to Claude
1. **Something went wrong in the game:** open the console, type `log copy 50` (copies the last 50 log lines), paste them into the chat. Add what you did and what you saw.
2. **Selftests failed:** paste the red `FAIL …` lines and the `SELFTEST:` line (or the contents of `dev\selftest_last.txt`).
3. **Performance:** press F3 and send a screenshot, or type `fps` and `counters` and paste the lines (`log copy` does not include command output: copy those from a screenshot or type them out).
4. **A Python check failed:** paste the whole output of `python tools\check_all.py`.
5. **The game crashed:** the crash box names the log file; paste the last ~40 lines of `logs\nm.log` (the log path is also printed by `log path`).

## Conventions for later steps (Claude)
- Each system registers its console commands from its own init (`con_register`), lowercase, at most two words, help ≤ 80 characters; a command that changes state prints what changed (`con_ok`). Never `show_debug_message` in commands; never fake commands for systems that do not exist yet.
- Each step that adds persistent state registers a save module in the same step (checklist + template: `docs/systems/save.md`).
- Each step registers its selftests in one `selftest_register_<x>()` function (names `module.case`) called from obj_game's DEBUG block.
- Wrap each per-frame system in `dev_prof_begin/end("<name>")`; count every created resource with `dev_count_create/destroy`.
- New data files get a schema in `tools\validate_data.py`; new checks get one entry in `tools\check_all.py`. Recipes: `docs/systems/dev_tools.md` § Extension recipes.

## Log file
`C:\Users\<you>\AppData\Local\GraveSovereign\logs\nm.log` (first line = its full path); the previous run is `nm.prev.log`. Same lines as the IDE Output panel and the console.

## Editing data
JSON lives in `datafiles/data/` (schemas in `docs/schemas/`). After editing a file, run `python tools\validate_data.py`, then re-run the game (F5): the IDE copies `datafiles/` into the run folder each time, and `reload data` in a running game re-reads that copy. `datafiles/data/selftest/` holds deliberately broken test fixtures — leave them as they are (the validator skips them).

## Art: regenerate and reload (Step 05)
1. Build: `python tools\art\build.py` (all sets) or `python tools\art\build.py --set test`. It prints one SHA-256 per file; run it twice and the hashes must match.
2. Look at the previews in `tools\out\`: `art_<set>_contact.png` (4×, labelled, magenta + = origin) and the GIFs (`art_test_orb.gif`). Report anything ugly.
   Terrain/nature (Step 07): `python tools\art\build.py --set terrain` / `--set nature`; previews `terrain_*.png|gif` (tiles, edges, transition matrix, seamless, seasons, water/lava) and `nature_*.png|gif` (props with footprints, seasons, ripples). Contract: `docs/systems/terrain_art.md`.
3. Check: `python tools\art\validate.py` (or `python tools\check_all.py`) → 0 errors.
4. See it in the game: F5, open the console, `art test`. After a rebuild either press F5 again, or copy the new files from `datafiles\art\` into the run folder printed by `reload art` and type `reload art` (the running game reads that copy, never the project folder).
Console: `art list`, `art groups`, `art request test_lazy`, `art release test_lazy`, `art unload_after 0.1`, `art variant season winter`, `reload art`, `art test off`.
In `art test`: **1** next season, **2** load/unload the lazy test group, **3** orb speed, **4** reload art.
Never hand-edit files in `datafiles\art\`: they are generated (`tools\art\sets\*.py` is the source). `--seed N` writes datafiles too: rebuild without `--seed` before committing.

## Saves (Step 06)
- Files: `C:\Users\<you>\AppData\Local\GraveSovereign\saves\` — `slot1.sav` … `slot3.sav`, `auto.sav`, each with a `.bak` (previous good save). A `.tmp` is a save in progress; `.corrupt` is a broken save kept for inspection. Never edit them by hand.
- Keys: **F5** quicksave, **F9** quickload (the last slot you saved/loaded, default 1). **Esc** pauses in PLAYING.
- Console: `newgame [seed]`, `save 1`, `load 1`, `saves`, `save verify 1`, `continue`, `save modules`, `pause`. A DEBUG run starts a game automatically (seed = `rng.master_seed` in balance.json).
- A save happens at the end of the frame: in `save 1; save test show` the second command runs before the file is written. Type commands one at a time when testing.
- Testing tools (DEBUG): `save corrupt 1 [bak]`, `save crash 2` (next save stops after stage 2), `save future 1`, `save combat on`, `save test set|show|rng|failload|module`.
- If a load fails: paste the red `save:` log lines (`log copy 30`) to Claude.

## Python reference for hashes/RNG
`python tools\core_ref.py` prints the pinned values the GML selftests check (same algorithms as `scr_core_rng`). World/art tools import it so Python and the game agree.

## Git
- Commit after every finished step (`git add -A`, then `git commit -m "Step NN: ..."`).
- **Commit before any step that touches `.yyp` / `.yy` files**, and close GameMaker while Claude edits them; re-open the project afterwards.
- Remote: `https://github.com/Darkshade303/Grave-Sovereign` (`origin`).
- `tools/out/` is git-ignored (previews and reports). `datafiles/` is committed: generated outputs are the source of truth.
