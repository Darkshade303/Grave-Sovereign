# PROJECT STATE — Grave Sovereign (project `GraveSovereign`, pack name "NM")
> **Claude: keep this file under ~600 lines.** One line per fact; details go to `docs/systems/<system>.md`; update at the end of every step, part, fix and content pack; chat mode = output the complete file in one code block.

Last updated: `2026-12-03` · after `Step 01 (Done)` · written by `Claude Code`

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

## 4. File inventory
| Path | Purpose | Owner step |
|---|---|---|
| `GraveSovereign.yyp` | project file: 24 script folders (Scripts + 23), 5 resources, room order rm_boot → rm_game | 01 |
| `scr_config` (script, folder Core) | macros, `enum GameState`, `util_state_name` | 01 |
| `obj_boot` (object) | Create: make `obj_game`, `room_goto(rm_game)` (only room_goto) | 01 |
| `obj_game` (object, persistent) | Create/Step/Draw/Draw GUI/Clean Up: state machine, temp window+GUI sizing, splash | 01 |
| `rm_boot`, `rm_game` (rooms) | 480×270, viewport 0 visible 480×270; `obj_boot` only in `rm_boot` | 01 |
| `options/main`, `options/windows` | game options (see §16 for values) | 01 |
| `datafiles/data/boot_probe.json` | Included Files pipeline probe (Step 02 may delete) | 01 |
| `datafiles/{art,world,audio}/.gitkeep`, `docs/schemas/.gitkeep` | empty folder placeholders | 01 |
| `CLAUDE.md` | Master Brief copy + project-name note | 01 |
| `design/GAME_DESIGN.md` | design bible copy (canonical numbers) | 01 |
| `docs/PROJECT_STATE.md`, `docs/DEV_GUIDE.md` (stub), `docs/systems/bootstrap.md` | project memory and docs | 01 |
| `tools/check_env.py` | environment check (Python/pillow/numpy, project files, script folders, .gitignore) → `ENV OK` | 01 |
| `tools/requirements.txt` | `pillow>=11.0`, `numpy>=2.0` | 01 |
| `.gitignore`, `.gitattributes` | IDE-generated + `tools/out/`, `__pycache__/`, `*.pyc`, `.venv/` (datafiles NOT ignored) | 01 |

## 5. Public API index
**Bootstrap** → `docs/systems/bootstrap.md`
- `util_state_name(state)` → String — readable `GameState` name
- `obj_game` methods (controller-internal): `state_change(new)`, `state_enter(s)`, `state_exit(s)`, `window_fit()`, `gui_update()`, `splash_build()`

## 6. Global singletons, macros, enums
| Name | Kind | Meaning / value | Owner step |
|---|---|---|---|
| `TILE`, `VIEW_W`, `VIEW_H`, `GUI_REF_W`, `GUI_REF_H`, `CHUNK_TILES`, `WORLD_TILES`, `DT` | macro | 16, 480, 270, 960, 540 (GUI reference size; logical size comes from Step 03), 32, 2048, 1/60 (Master Brief §3) | 01 |
| `TIME_SCALE` | macro | 1 game minute per real second (Step 12 owns the live value) | 01 |
| `SAVE_VERSION` | macro | 1 | 01 |
| `DEBUG` | macro | `GM_build_type == "run" \|\| debug_mode` | 01 |
| `GAME_TITLE` | macro | `"Grave Sovereign"` | 01 |
| `GameState` | enum | `BOOT`, `MENU`, `LOADING`, `PLAYING`, `PAUSED` (append only) | 01 |
| `obj_game` | singleton instance | persistent controller, created by `obj_boot`, single-instance guard | 01 |

## 7. Data files and schemas
| File | Schema doc | Rows | Owner step |
|---|---|---|---|
| `datafiles/data/boot_probe.json` | none (probe) | 1 key | 01 |

## 8. Save modules and versions
`SAVE_VERSION` = 1. No modules yet (Step 06).

## 9. Event names registry
None yet (event bus arrives in Step 02; authoritative list will be `docs/systems/events.md`). Count 0.

## 10. Console commands
None yet (console arrives in Step 04).

## 11. Selftests
None yet (selftest runner arrives in Steps 02/04). Last full run: n/a.

## 12. Manual IDE assets
Created in the IDE by the user: the blank project (Blank Game, GML Code) and its Game Options. Created by Claude by editing `.yy`/`.yyp` files at the user's request (shapes copied from an IDE 2026.1.1.34 project):
| Type | Name | IDE folder | Step |
|---|---|---|---|
| Object, Room | `obj_boot`, `obj_game` (persistent; Create, Step, Draw, Draw GUI, Clean Up), `rm_boot`, `rm_game` | none (flat) | 01 |
| Script | `scr_config` | Scripts/Core | 01 |
| Folders | Scripts + Core, Data, Input, Render, Assets, Save, Debug, World, Time, Nav, Actors, Combat, Magic, Items, UI, Sim, AI, Society, Economy, Quests, Story, Audio, Home | Scripts | 01 |

## 13. Tuning knobs
No `balance.json` yet (Step 02). Macros in `scr_config` (`TIME_SCALE`); `obj_game.loading_frames` = 30 (placeholder). Last balance change: none.

## 14. Debt / TODO
| Tag | What is stubbed or missing | Where (`file::function`) | Raised in |
|---|---|---|---|
| `TODO(step-03)` | temporary window sizing and GUI scale; real camera/letterbox/resize/GUI override | `obj_game::window_fit`, `obj_game::gui_update`, `obj_game Step` | 01 |
| `TODO(step-05)` | `px_sprite` 1×1 helper sprite owned by obj_game | `obj_game Create/CleanUp` | 01 |
| `TODO(step-02)` | `show_debug_message` instead of `log_*`; boot probe may be deleted | `obj_game` events | 01 |

## 15. Known issues
Playtest backlog: `docs/BACKLOG.md` (created by U-06): none yet.
| ID | Sev | System / step | Symptom (one line) | Status | Workaround |
|---|---|---|---|---|---|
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
| 2026-12-03 | Git: commit after every step; **commit before any step that touches `.yyp`/`.yy`**; GameMaker closed while Claude edits project files | Step 01 item 11 |

## 17. Next step
Next: `Step 02 — core-services` · Blockers: none · First action: plan the core services (log, RNG, events, scheduler, data registry, text) · Notes for the next chat: project name is `GraveSovereign`; Copy-on-Write arrays OFF.
