# NPC life (Step 46)

Status: **Part A runs (owner: people walk). Part B written, not compiled or played.**

## Part A
- `scr_npc_life` (Society), `scr_npc_life_dev` (Debug); `activities.json`, `schedules.json`; balance `needs.*`, `schedule.*`.
- Seven needs per person (0-100), settled when an action starts. A critical need (< 15) beats the schedule.
- Townspeople without a `def_id` follow their schedule: walk, then stay. Named people are unchanged.
- Sleepers walk to their own bed. People sheltering have no body. With a burnt house (Mournvale after the raid) they gather at the centre.
- Guards and people without a work place do rounds: a new spot every 20 game minutes.
- Wages once a day from the town treasury; a daily stub tax refills it.
- Save `npcs` v2. Console `npc needs <id>`, `npc sched <id>`. Selftests `npclife.coverage / needs / save`.

## Part B, first batch
- Walkers open a shut door on their way and shut it behind them (`npc_door_step`).
- Named townspeople follow schedules too; only town-less named people stay put.
- Market day (weekday 2): midday at the market. Rain, storm, snow: outdoor jobs shelter at home.
- `npc absent <id> [hours]`; after 60 game minutes a free person covers the work place. Not saved.
- `shop_is_open`: shops of real towns refuse while nobody of the trade is at work.
- `tools/validate_data.py` checks schedule coverage and activity ids.

## Part B, second batch
- `scr_npc_poi`: seats, benches, altars and stalls, one person each, dropped at the next decision. Saved per person.
- Poses use existing rig clips (lying, kneel, swing, bend, reach). Kneel stands in for sitting.
- Guard shifts overlap 10 minutes. Homes lock behind their people at night and unlock at dawn.
- Street lamps of the hero's town burn at night (building lamps and windows already did).
- Activity scoring (`npc_life_score`): the schedule wins unless another activity scores 15 % higher.
- `npc poi <town>`, F10 shows the activity and needs, events `workplace_staffed`, `npc_need_critical`.

Step 47 part A takes some decisions over (free time; work hours of people without a station): `docs/systems/npc_ai.md`.

## Differences from the step text
- No new animations or tool props: preloaded art is 93.4 of 96 MiB. TODO(step-46) needs a lazy townsfolk set for them.
- No waiting queues or hold timers: a full place means standing nearby.
- Windows do not go dark when a household sleeps.
- No schedule viewer screen (`npc sched`, F10) and no save fixture (selftest `npclife.save` covers version 1 records).
- Night locks and absences are not saved.
- Substitutes only come from people without a work place.

## Known limits
- Everyone with the same schedule decides at the same minute: cost not measured, `simrun 100` not run.
- Doors: only a structure's first door is used. A walk that ends in the doorway can leave it open.
