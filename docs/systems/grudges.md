# Killing, grudges and the fallen (Step 55)

Scripts: `scr_npc_fallout` (consequences, fear), `scr_npc_avenger` (Society), `scr_npc_fallen` (Magic), `scr_story_grudge`,
`scr_story_grudge_ui` (Story), `scr_npc_fallout_dev` (Debug). Data: `fallen.json`, `grudges.json`, `quests/grudges.json`,
`titles.json`, balance `grudge`, `fear`, `fallen`, `text/en_grudge.json`. Rebuild rows: `python tools/npc/build_grudge_data.py`.

## Attacking peaceful people
Aim at them and press the legion focus key (F, pad right stick): the marked person can be hit (`combat_marked_person`).
Anyone else who is not hostile is never hurt by the hero.

## Kill pipeline
`npc_apply_casualty` downs essential people ("spared by fate", no crime) and gives a keeper's purse to the family heir
(else the treasury). `npc_died` then runs, in order: avenger bookkeeping, Grudge List, and for a hero kill:
1. crime `murder` (Step 52; its Infamy is the only Infamy)  2. avenger roll  3. shop closes  4. fear and prosperity
5. chronicle  6. ledger, massacre, titles  7. `npc_murdered`.
A minion kill is the hero's only if the victim was focus-marked or the hero hit them within 5 game hours.
Fighting off a hostile avenger or bounty hunter is not murder.

## API
`npc_fallout_is_hero_kill(victim, killer)` - `npc_fear(town)` / `npc_fear_set` / `npc_fear_add` - `npc_fallout_closed(town, job)` -
`npc_fallout_heir(record)` - `npc_fallout_stats()` - `npc_avenger_list()` / `npc_avenger_of(id)` / `npc_avenger_chance` /
`npc_avenger_roll` / `npc_avenger_pay(ix)` - `npc_fallen_unlocked()` / `npc_fallen_row(block)` / `npc_fallen_tier` /
`npc_fallen_abilities` - `story_grudge_add / get / list / set_status / resolve(id, "hero"|"minion"|"other") / lead` -
`story_title_grant / list`, `story_titles_check()` - `quest_giver(id)`, `quest_turn_in(id)`, `quest_giver_died(def)`.

## Town fear (0..100)
+10 per witnessed murder, +25 per massacre (5 murders in one town in 24 h), -2 a day. From 40: shops shut at night,
prices +5 %, prosperity -fear/10 a day. From 70: residents' safety -10 a day and the town is on alert.

## Avengers
chance = clamp(0.25 x family strength / 100 x temper, 0, 0.9) from a hash of (victim, minute). The closest relative comes
after 3 to 4 days plus travel; non-adventurers hire up to two. At most 3 hunts on the road, the rest queue. On contact
they offer blood money (victim level x 50) once. A desecration (raising the victim) doubles the chance.

## Raise Fallen
The Dominion node `raise_fallen_node` teaches the spell `raise_fallen`; knowing it opens townsperson and bandit corpses to
Raise Dead too. Tier = clamp(2 + floor(level / 12) + class bonus, 2, 9). The entry keeps `origin.kind = "fallen"` and a
copy of the person. Raising adds 10 Taint on top of the spell's own, and the family remembers it.

## Differences from the step text / not done
- Kill ledger, fear and avengers are all saved in module `grudge` v2 (not in `npcs` / `towns`).
- "Town alert level +1" is a longer sight range (x1.25) for crime witnesses, not a guard stage.
- Avengers know where the hero is when they arrive; they do not yet track by rumour.
- Not drawn: 12x12 icons (grudge, avenger, fallen), the portrait frame, the torn-cloth mask, the fallen contact sheet.
  The glowing eyes are two pixels drawn by `scr_legion_flow`.
- An `alt_giver` takes the quest over but has no dialogue of their own for it.
- No quest uses `alt_giver` yet.
