# Schema: `datafiles/data/quests/<line>.json` (Step 39)

`{"schema": 1, "line": "<name>", "quests": [quest]}`. One file per questline. Texts are `T()` keys (`data/text/en_quest.json`); template instances pass their params as `{name}` arguments.

## Quest
| Field | Default | Meaning |
|---|---|---|
| `id` | required | unique over all files, no `#` |
| `type` | `side` | `main`, `side`, `guild`, `dynamic`, `contract` |
| `name`, `summary` | required | text keys |
| `tags`, `level_hint` | `[]`, 0 | `level_hint` shows in the Journal |
| `giver` | `""` | actor def id (offers it in dialogue), `auto` (starts when `prereq` holds), `""` (only an effect / the console starts it) |
| `turn_in` | `auto` | actor def id: after the last stage the quest waits until a talk with them ends; `guild_desk` (Step 56): a guild hall's desk (`guild_turn_in`) |
| `prereq` | `{}` | `{quests: [completed ids], expr, level_min}` |
| `stages` | required | see below; the first one is the start |
| `rewards` | `{}` | `{effects: [...], outcomes: {<outcome>: [...]}}` (Step 38 effects, plus `gold {amount}`) |
| `failure` | `{}` | `{timeout (game hours), expr, on_fail: [...], fail_on_death, giver_dies}` |
| `repeatable`, `cooldown_h` | false, balance `quests.repeat_cooldown_h` | offered again after completion / failure |
| `abandonable` | true | always false for `main` |
| `guild` | none | Step 56: rank, kind, risk, deadline, desk rewards and target of a `type: guild` quest (`docs/schemas/guild.md`) |
| `template`, `params` | false, `[]` | instantiated with `quest_instantiate`; `"$param"` is allowed in objective target fields and `count` |

## Stage
`{id, title?, text?, objectives: [...], on_enter: [], on_complete: [], next}`. `next`: absent = the following stage (after the last: completed) · a stage id · `{if?, stage}` / `{if?, end: "completed"|"failed", outcome?}` or a list of these (first true row wins; no true row = the following stage).

## Objective
Common: `id`, `kind`, `text`, `count` (1), `optional`, `hidden` + `reveal_if`, `done_if` (checked on stage entry and at 1 Hz), `marker {map, marker | tile: [x, y]}`.

| kind | Target fields | Counts |
|---|---|---|
| `kill` | `def`, `family`, `tag`, `zone` (any set must all match), `credit` any\|player\|minion | `actor_killed` |
| `collect` | `item`, `mode` `have` (in the pack now) \| `gain` (picked up since the stage began) | `inv_changed` / `item_picked_up` |
| `deliver` | `item`, `npc` | a talk with `npc` ending while you carry `count`; the items are taken |
| `talk` | `npc`, `node?` (last node of the talk) | `dialogue_ended` |
| `reach` | `at {map, marker\|tile}` or `zone` or `poi`; `radius` tiles (2) | polled at `quests.reach_hz` |
| `survive` | `seconds` | one per second alive; death restarts it |
| `raise` | `species?` (corpse def), `tier?` (minimum) | `raise_succeeded` |
| `craft` | `recipe` or `item` (output) | `item_crafted` |
| `level` | `level` | `level_up`, or already reached |
| `event` | `event`, `match {field: value}` | that bus event |
| `escort`, `burn`, `fish`, `cook` | — | planned (Steps 47, 54, 67, 69); live from the first event |

## Effects and conditions
`start_quest {quest}` · `quest_event {quest, name, value?}` (`outcome` records the outcome, `fail` fails it, every name is the bus event `quest_signal`) · `quest_state(id)`, `quest_stage(id)`, `quest_ready(id)`, `quest_outcome(id)`.

Check: `python tools\validate_data.py` (also run by the game at boot, errors in the log).
