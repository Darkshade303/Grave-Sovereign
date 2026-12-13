# System: dialogue, flags and barks (Step 38)

## Files
| Script | Contents |
|---|---|
| `scr_dlg_data` | set loading + validation, text tokens (`dlg_text`, `dlg_format`) |
| `scr_dlg_runtime` | conversation graph, situations, Talk verb, shop hand-off, pause, facing, camera |
| `scr_dlg_ui` | the box: name plate, emote, typewriter, 3-line pages, choices, history, auto, fast-forward |
| `scr_dlg_barks` | bark limits, triggers, bubbles |
| `scr_story_effects` | the shared effect registry |
| `scr_story_flags` | flags / variables with scopes, save module `flags` v2 |
| `scr_dlg_dev` (Debug), `scr_dlg_selftests` | console, overlay; 8 tests |

## Public API
`dlg_start(set, {npc, node, source, headless, undo})`, `dlg_advance()`, `dlg_choose(i)`, `dlg_end([reason])`, `dlg_active()`, `dlg_world_paused()`, `dlg_text(key, [args])`, `dlg_token_register`, `dlg_bark_request(aid, tag)`, `story_effect_register / _run`, `story_effects_run`, `story_flag_get_in / _set_in`, `story_ctx_set`, `story_watch`.

## Rules
- Sources: `talk` / `dev` push the DIALOGUE context and (balance `dialogue.pause_world`) hold actors and the clock (pause token `dialogue`); `cut` leaves both to the scene.
- `story_flag_get / _set` resolve the scope from the declaration: an `actor` / `town` flag means the actor / town of the running conversation.
- `once` choices: flag `dlg.once.<set>.<node>.<n>` in the actor scope (global without an NPC).
- Effects run once, in order, on node entry or on picking a choice; a failure is logged and the talk goes on.
- The talk ends if the NPC dies or leaves, the map changes, a scene takes control, or the game leaves PLAYING.
- Skipping a cutscene `dialogue` op reads the graph through, taking the first enabled choice.

## Changes to earlier systems
Cutscene `set_flag` / `set_var` / `give_item` / `take_item` ops call the effect registry (same behaviour and undo journal; a set flag now also teaches flag-unlocked recipes). `say` / `choice` draw through the new box and resolve text tokens; new op `dialogue`. Input: `ui_nav` is UI-only, new `dlg_nav` (dialogue + cutscene), `dlg_history`, `dlg_auto` (A would clash with `ui_nav` left). Step 37 test flags renamed `test.choice`, `test.had_dagger`. New: `actor_turn`, `world_settlement_at`, `cut_view_bar`. `flags` save v1 → v2.

## Step 56 additions
- A set may name `faction`: greetings then follow the hero's standing with it (the guild sets use `adventurers_guild`).
- `dlg_override_set(aid, set, [name])` gives a body without a dialogue def (a townsperson) a set for barks and a name plate;
  `dlg_actor_set(actor)` reads def first, then the override. Townspeople's name plates show their record name.
- `open_guild {screen, hall}` opens a guild screen after the talk ends (`guild_open_screen`).

## Limits
- Dialogue speed and auto mode are not saved.
- No key leaves a conversation: every set needs an exit choice.
- `rep(id)` is the hero standing with a faction (or the reputation in a town id), Step 52; the actor def faction picks the band: hated <= -60, hostile <= -30, wary <= -10, neutral, friendly >= 10, trusted >= 40, revered >= 70 (no `greeting_hated` falls back to `greeting_hostile`, no `greeting_revered` to `greeting_trusted`); `trait()` reads the actor def (Step 44).

## Budget
Dialogue UI ≤ 0.5 ms/frame; bark manager ≤ 0.1 ms with 50 NPCs (scan at 4 Hz). F3 line `dialogue:`. Not measured yet.
