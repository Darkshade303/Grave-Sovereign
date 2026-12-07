# System: quests, journal and tracker (Step 39)

## Files
| Script | Contents |
|---|---|
| `scr_quest_core` (Quests) | definitions + validation, state machine, rewards, availability, templates, tracking, save module `quest` v1 |
| `scr_quest_objectives` (Quests) | kind registry, dispatch index, progress, polling, per-frame update |
| `scr_quest_ui` (Quests) | Journal (J), tracker (H collapses), toasts, `!` `?` diamond markers, icons over NPCs |
| `scr_quest_dev` (Debug), `scr_quest_selftests` (Quests) | console, overlay; 7 tests |

Data: `data/quests/*.json` (`docs/schemas/quests.md`), balance `quests.*`.

## How it works
- A record exists only for quests that left `locked`. Saved by ids.
- Events only count progress. Stages advance in `quest_update` (after a finished stage stays visible for `advance_delay_s`; a turn-in talk advances at once).
- The dispatch index is `event -> target -> objectives of active quests`, rebuilt when a quest starts, changes stage or ends.
- Availability is recomputed when flags, level or quest completion change, and each game hour.
- Load: an unknown quest id stays inert (kept in the next save); a removed stage falls back to the stage at the same position, progress reset.

## Public API
`quest_start|complete|fail|abandon|reset(id)`, `quest_set_stage`, `quest_advance(id, objective, n)`, `quest_signal`, `quest_state|stage|is_ready|outcome|get|list|tracked|track`, `quest_title`, `quest_reward_lines`, `quest_instantiate(template, params, expire_h)`, `quest_purge`, `quest_refresh`, `quest_flush`, `quest_def(_ids)`, `quest_kind_register`, `quest_load_defs`, `quest_ui_journal_toggle`.

## Events
Emits `quest_started {id}`, `quest_updated {id, objective, count}`, `quest_stage {id, stage}` ("" = ready to turn in), `quest_completed {id, outcome}`, `quest_failed {id, reason}`, `quest_abandoned {id}`, `quest_signal {quest, name, value}`.

## Console
`quest list|start|stage|complete|fail|reset|track|dump|stress|inst|reload`, `objective <quest> <obj> [n]`, `questdebug`.

## Changes to earlier systems
New events `ui_screen_opened` / `ui_screen_closed {screen}` (`scr_ui`) · `raise_succeeded` carries `tier` · `quest_event` is now real and effect `gold` exists · conditions `quest_stage|ready|outcome` · HUD quest area 170 px wide · world map accepts a focus point · input `quest_tracker` (H) · `test_talker` greets with a quest menu when it has work · the cutscene and dialogue selftests isolate themselves from quests.

## Limits
- Givers and turn-ins are actor def ids until Step 44 has NPC ids.
- Giver death fails a quest only with `failure.giver_dies` (Step 55 adds essential rules).
- Journal frames and tabs reuse the Step 17 kit; only the icons are new.
- No gamepad button for the tracker collapse.

## Budget
Event dispatch <= 0.1 ms/frame with 40 active objectives (F3 `quest:`). Not measured yet.
