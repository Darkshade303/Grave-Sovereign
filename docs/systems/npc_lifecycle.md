# NPC progression, death and replacement (Step 48)

Status: **written 2026-12-08, `check_all` ALL OK, not compiled or played.**

## Scripts
`scr_npc_prog` (XP, gear), `scr_npc_death` (death pipeline), `scr_town_life` (vacancies, morale, surge, save),
`scr_npc_prog_dev` (console, selftests).

## Progression
- Curve = Step 18 `stats_xp_next`. Kill XP = `stats_kill_xp` (player's level-difference rule) x damage share.
- On screen: `actor_killed`, contributors with >= 20 % of the damage. Off screen: `ai_trip_resolve`, shares by power.
- Class sources: balance `npcprog.xp_per_*`. Tradespeople also get `xp_per_workday` per paid day.
- Cap: `npc.level_cap_by_tier`; XP beyond it is banked.
- Gear: next tier only if its price <= 60 % of the crowns and the town's tier allows it.
- Power: unchanged at full health; now x (0.5 + 0.5 x HP) when hurt (`npc_power_at`).

## Death
- One entry: `npc_apply_casualty(npc_id, cause, killer_id, [ctx])`. Once per person.
- On screen `actor_killed`; console `kill` (no `actor_killed`) is flushed by `npc_death_update`.
- Off screen: `sim_fight_resolved` casualties without a body.
- Corpse: `npc` block, humanoid (not raisable), all crowns and about half of the class gear.
- Essential: downed 60 game minutes, wakes at 25 % HP, until `essential_until` is set.

## Replacement
- Delay: generic 1-3 days x town tier factor; notable 5-10 days; essential never.
- Generic: apprentice (young resident whose class wants the job; their old trade then gets a settler), else immigrant
  from a nearby town with people to spare, else settler at a gate (3 per town per week). Notable: named successor, else a new notable.
- Surge: under 50 % of the tier minimum for > 10 days, 2 a day up to 75 %; or world total under 70 %.
- Under 25 %: `town_collapsing`.
- Spread: each place already open in the town adds up to 0.8 days (at most 10) of random extra wait, so 15 deaths refill over about two weeks.
- Pace: the wait is stretched by `town_life_pace`: 1 + 0.9 x (how far morale is under its start of 70) + 0.6 x poverty (lower half of the prosperity band, plus recent deaths), 1 in a normal town, up to about 2.5. Morale 5 and a poor town more than doubles it. Recomputed daily. Never later than 16 days after the place opened (24 for notables).

## API
`npc_prog_gain / kill / kill_xp / cap / gear / can_buy / refresh`, `npc_apply_casualty`, `npc_essential_locked`,
`npc_mourning`, `town_vacancy_open(record, cause)`, `town_morale`, `town_prosperity_penalty`, `town_life_state`,
`town_life_delay`, `town_life_pace`, `town_life_due`, `town_life_apprentice`.

## Save and events
- New module `town_life` v1 (vacancies, town state, mourning, downed). `npcs` unchanged (XP and level were in it).
- `corpses` v1 gains an optional `npc` block.
- Emits `npc_died`, `npc_level_up`, `town_vacancy_opened`, `npc_replaced`, `npc_immigration_surge`, `town_collapsing`.

## Budget
Per kill O(1) except mourning (one pass over the town). Daily hook: 35 towns, unmeasured. No per-frame work except
one counter check.

## Differences from the step prompt
- Immigrants arrive at once, not walking: a person without a work place moves from the nearest town (700 tiles: a day's walk covers about a thousand, so the step's 3 days is the whole world) that holds more than 90 % of its target; that town gets a vacancy only a settler fills.
- `rank_up` never moves anyone to a bigger town.
- `rank_up` term (scr_npc_goal): 0.1 at the town's level cap; adventurers 0.55 while their gear is behind the town's tier (so `buy_gear` 0.75 wins first), 0.9 once geared (Step 48 urge); others 0.25.
- Gear is still a tier number, not shop items.
- Blacksmith / alchemist XP is a flat amount per craft (people have no Step 34 skills).
- Vacancy data is its own save module instead of a bump of `towns`.
- The prosperity penalty is stored but nothing uses it yet (Step 51).
- Off-screen fights other than hunting trips give no XP yet (none exist; Steps 50, 59).
- Dead records stay in the save (growth about 1 KB per 10 deaths, not measured).
