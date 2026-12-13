# Schema: dialogue, barks, flags (Step 38)

## `datafiles/data/dialogue/<set>.json`
| Field | Meaning |
|---|---|
| `id` | equals the file name |
| `speaker` | default speaker: `$npc` (default), `$hero`, a text key, or "" (no name plate) |
| `entry` | node used when no situation matches |
| `faction` | optional (Step 56): the faction whose standing picks `greeting_<band>` (default: the actor def's faction) |
| `situations` | name → `[{node, if?, priority?}]`; highest priority whose `if` holds wins |
| `nodes` | array of nodes |

**Node:** `id`, `text` (text key), `speaker?`, `variants?` `[{if, text}]` (first match wins), `emote?` (neutral, happy, angry, sad, afraid, smirk, suspicious, pained), `effects?`, then exactly one of `next`, `choices`, `end: true`. `dev: true` silences the "unreachable" warning.
**Choice:** `text`, `next` (optional only with `open_shop`), `if?`, `show_disabled?` + `reason?` (text key), `once?`, `effects?`. At most 6 are shown.
`next` is a node id or `@<situation>`; a choice whose `@situation` matches nothing is not offered.
**Situations used by the runtime:** `busy`, `first_meeting` (until the actor flag `dlg.met`), `greeting_<hostile|wary|neutral|friendly|trusted>`. Others (`rumours`, `job_talk`, `quest_hook`, `farewell`) are reached with `@name`.

**Effects** (`{type, ...}`; shared with cutscenes and quests):
| type | fields |
|---|---|
| `flag` | `key`, `value?` (true), `scope?` (global, actor, town) |
| `var` | `key` (`$name` = conversation-local), `value?` or `expr?` |
| `give_item` / `take_item` | `item`, `count?` |
| `grant_xp` | `amount` |
| `learn_recipe` | `recipe` |
| `open_shop` | `shop`, `after_shop?` (node to return to; else the choice's `next`) |
| `start_quest`, `quest_event` {`quest`, `name`, `value?`}, `rep` {`faction`, `amount`}, `open_guild` | hooks (Steps 39, 52, 56) |

**Tokens** in text: `{player_name}`, `{npc_name}`, `{town}`, `{item:id}`, `{var:name}`, `{flag:name}`, `{time_of_day}`, `{crowns}`. Unknown → `[token]`, logged once.
**Text keys:** `dlg.<file>.<node>`; a node with choices uses `dlg.<file>.<node>.0` for its line and `.<name>` per choice (a key cannot be both a string and a group).

## `datafiles/data/barks.json`
Rows: `id`, `trigger[]` (idle, see_player, rain, night, combat_start, low_hp, job_<id>), `if?`, `lines[]` (text keys), `priority?`, `sets?` (dialogue sets that may say it; empty = any NPC with a set).

## `datafiles/data/flags.json`
Rows: `id` (`area.name`; without a dot = warning), `scope` (global, actor, town), `type` (bool, int, string), `default`, `note`. Every flag used in JSON must be declared.

## Actor def fields
`dialogue: {set}` (Talk verb + barks), `traits[]` (for `trait('x')`), `job` (bark tag).
