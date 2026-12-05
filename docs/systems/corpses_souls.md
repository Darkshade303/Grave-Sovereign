# System: corpses, Soul Essence and Raise Dead (Step 24)

## Parts
- `scr_corpse` (`corpse_`): extends the Step 19 ring (same creation point) with decay, quality inputs, rarity, size,
  flags; 1 Hz decay on the current map (others catch up from their timestamp at the current rate when visited); caps
  200 total / 8 per chunk; draws at most 64; interaction targets within 96 px (4 Hz). Save module `corpses`.
- `scr_legion` (`soul_`, `legion_`): souls, raise rules, `LegionEntry` store, follower brain `minion`
  (profile of the Step 21 AI). Save modules `souls`, `legion`. Minion actors are transient; the 1 Hz update recreates
  active entries near the hero (after loads and map changes).
- Spells: effects `raise_dead` and `harvest` replace the Step 23 placeholders. A corpse is reserved while a cast on
  it runs (derived from the cast pool, nothing to leak).

## Numbers
balance `corpses`, `souls`, `raise`, `legion`. Raise Dead costs 25 mana (spells.json; the step gave no number).
Cast time 2.0 s, -3 % per spell level. Dodge-cancel refunds half (Step 22 rule); walking off or stun refunds nothing.

## Events
`corpse_created`, `corpse_stage_changed`, `corpse_removed {id, reason}`, `soul_changed`, `raise_started`,
`raise_succeeded`, `raise_failed`, `legion_entry_created`, `raise_performed` (TODO(step-52) witnesses).

## Console / selftests
`corpses`, `corpse age <id> <days>`, `corpse spawn <def> [level] [n] [tier=<t>]`, `souls <n>`, `legion`.
`necro.decay`, `raise_numbers`, `souls`, `capacity_and_cull`, `save_roundtrip`.

## Debt
TODO(step-25) legion commands, storage, permadeath; TODO(step-32) corpse loot; TODO(step-55) Dominion perk;
TODO(step-59) scavengers; TODO(step-65) ritual unlock. Costs unmeasured. `corpses.draw_max` counts submitted corpses,
newest first.
