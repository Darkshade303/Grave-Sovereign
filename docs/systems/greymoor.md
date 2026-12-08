# System: Greymoor Marches (Step 42)

Code: `scr_story_greymoor`, `scr_story_greymoor_boss` (Story), `scr_dev_playlog` (Debug). Content is written by
`python tools\worldgen\scenes\build_greymoor.py` (+ `greymoor_story.py`); the overworld bin is unchanged, so old saves load.

## Content
- `data/greymoor.json`: `zone` rows override the generator's 30 Greymoor spawn zones (species, band, cap); the other rows
  (`npc`, `pack`, `prop`, `gate`, `portal`, `structure`, `station`, `shrine`) are made real at run time.
- Zones: fields 1-2, moor 2-4, downs 3-6, camp 6-9, marsh 7-10; elite chance `greymoor.elite_chance`.
- Maps `hollow_crypt` (shrine, 3 stations, Maera) and `weeping_barrow` (gate + `barrow_key`, 7 chests, the Warden).
  The Crypt stash (`stash:hollow_crypt`) is a crate in the north-east chamber.
- NPCs `hermit_herbalist`, `wounded_traveller`, `frontier_trader`, `maera` (cannot be hurt).
- Quests `whispers` (9 stages), `gm_herbs`, `gm_bandage`, `gm_camp`. Expression functions `spell_known`,
  `spell_on_hotbar`, `unspent_points`, `legion_count`.
- Recipes now taught: `minor_healing_draught` (hermit), `leather_scrap_armor` (trader's tome), `bone_charm` (quest).

## State
Save module `greymoor` (175): spawned packs, placed structures, boss fight records. Flags `greymoor.*`,
`act1.crypt_hideout`. Event emitted: `boss_defeated` {id}.

## Bosses
A boss keeps the monster brain; `story_gm__brain` takes over during a special move. Captain: charge (0.8 s warning line),
rally (+15 % damage, 8 s). Warden: slam (0.8 s), 2 skeletons / 20 s (cap 4), below 50 %: speed x1.25 and bone nova (1.2 s).

## Tools
`greymoor <place>`, `warden`, `qa_greymoor`, `playlog on|off|mark`, `pacing`; `python tools\check_greymoor.py`,
`python tools\playtest_report.py <csv>`. Selftests `greymoor.data`, `greymoor.zones`, `greymoor.chain`.

## Budget
Placement pass 4 Hz over ~75 rows, props drawn only in view. Not measured.

## Differences from the step prompt
- No new art: the Warden is the skeleton at 2x and tinted, the captain a tinted cutthroat; braziers, statues, palisade,
  entrances and gate reuse existing props; warnings are drawn shapes; Maera is tinted blue but not translucent.
- No `lootsim` selftest.
- Zones are overridden in data, not in `world_overrides.json`.
- `qa_greymoor` pushes objectives through `quest_advance` (real XP for level 3); it does not raise or craft for real.
- Warden intro is a short camera pan and line (no name plate). Death uses the normal skeleton death.
- NPC talk sets have no separate bark rows.
- Fast travel to the Crypt shrine is untested.
