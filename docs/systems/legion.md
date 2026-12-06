# System: legion (Step 25; part A built, part B pending)

## 0. Design
- Lifecycle: (raise / `legion_add`) -> active if under the limit, else stored <-> active (summon 1 s / store instant) -> dead (entry deleted, Hall record).
- Entry is the truth; the actor is a transient view (`entry.aid`). The 1 Hz upkeep recreates a missing actor beside the hero and copies hp back.
- Bonuses: `bonus[key][source] = value`, summed; set replaces, 0 removes; not saved (owners set them again).
- Commands: global stance + per-entry override; focus > protect (hero hp < 30 %) > stance; hold = never move, fight within reach.
- AI states: follow, chase, attack, hold, protect.
- Hero dies mid-summon: channel cancelled, actives stored. Two deaths in one frame: queued, each buried once.
- Hero death + minion death in one frame: `legion_resolve` (after combat) buries first, then stores the survivors.
- Map change: actives within 400 px stay active (recreated on the new map), the rest are stored.
- Actor destroyed without dying (cleanup, load): recreated. Unknown def on load: stored, `broken`, logged.
- Over capacity: nothing deleted; raising refused, summoning works.

## 1. Scripts
| Script | Holds |
|---|---|
| `scr_legion` | souls, raise rules, entries, bonuses, limits, upkeep, save, HUD frames |
| `scr_legion_flow` | store / summon, death batch, Hall, map change, commands, world markers |
| `scr_legion_ai` | `minion` brain, stance rules, formations, stuck teleport, neutral hit filter |
| `scr_legion_selftests` | `legion.*` (6) |

## 2. API (Steps 26, 31, 33 call the bonus registry)
- `legion_bonus_set(source_id, key, value)`; keys `capacity, active_limit, level_cap, minion_hp_pct, minion_dmg_pct, xp_share_pct, bond_gain_pct`; `*_pct` are fractions. `level_cap`, `xp_share_pct`, `bond_gain_pct` are consumed in part B. `legion_bonus(key)`.
- `legion_capacity_max(hero)` = `legion_capacity` stat (6 + Command / 2, +5 from the Command 25 perk) + `capacity`. `legion_used()`.
- `legion_active_limit(hero)` = clamp(`active_minions` stat + `active_limit`, 1, 12).
- `legion_store(id)`, `legion_summon(id)`, `legion_summon_check(id)`, `legion_command(cmd, value, [id])`, `legion_entry(id)`, `legion_entries()`, `legion_hall()`.
- `legion_raise_check / legion_raise / legion_raise_free / legion_add_species / legion_add_entry`.

## 3. Entry
`id` (monotonic, never reused), species, undead_def, name, level, xp, hp (-1 = full), hp_max, traits, kills, bond, evo_stage, state `active|stored`, origin, tier, quality, stance_override, souls_invested, broken. Runtime: aid, slot, calm, mult.

## 4. Commands and stances (balance `legion.*`)
| Input | Keyboard / pad | Effect |
|---|---|---|
| `minion_stance` | T / LB+Y | cycle defensive, aggressive, support, passive |
| `minion_focus` | F / RS | mark the target under the aim; press on nothing to clear |
| `minion_hold` | G / LB+X | hold / follow |
| `minion_recall` | R / LB+A | clear hold + focus, teleport minions > 600 px (8 s cooldown) |
| `minion_distance` | V / - | 48 / 96 / 160 px |
| `minion_formation` | Z / - | loose, column, ring, vanguard |

- Aggressive: hostiles within 220 px of the minion, 360 px leash from the hero. Defensive: attackers of hero / minions or within 120 px of the hero, leash 240. Support: only the hero's target, stays close. Passive: never attacks (except a focus mark), steps away from hostiles within 80 px.
- Neutrals: only when focus-marked or attacked by the hero (`legion_may_hit`). Minion hits never use friendly fire.

## 5. Healing, stuck
- Stored: 2 % max hp per game minute. Active: 0.5 %/s after 5 s without damage (the stat regen is switched off).
- Teleport to the hero: > 480 px away, < 4 px progress in 2 s while moving, or no path for 3 s; 5 s lock. Not while holding.

## 6. Save `legion` v2
`{format, next, entries, hall (cap 500), settings {stance, follow, formation, hold}}`. v1 entries get defaults; dead ones are dropped. Focus, summon queue and bonuses are not saved.

## 7. Events
`legion_summoned {entry_id, tier_cost, map_id, pos}`, `legion_stored {entry_id}`, `minion_died {entry_id, record}`, `legion_command {command, value, entry_id}`, `legion_capacity_changed {capacity, used, active_limit}`, plus Step 24's. Consumes `actor_died`, `actor_damaged`, `actor_killed`, `map_leaving`, `map_entered`.

## 8. Console
`legion`, `legion store|summon <id|all>`, `legion kill <id>`, `legion bonus <key> <n>`, `legion stance <name|none> [id]`, `legion hall`, `legion debug`, `legion_add <species> [level]`, `raise`.

## 9. Budget
Target (part B check): 10 actives <= 1.0 ms/frame. Per minion: one hash query per think (10 Hz), no allocation in the brain beyond the shared AI's path requests. Unmeasured.

## 10. Debt
- Part B: XP, levels, bond, traits, evolution, rename / release / dismantle, Legion screen, HUD portraits, `legion.json`.
- Stance numbers live in balance `legion.*`; part B decides whether they move to `legion.json`.
- TODO(step-28/62): no undead def has a support ability yet, so support only follows and attacks the hero's target.
- Summon / store / death VFX reuse `death_puff`. The L key (Legion screen) does nothing until part B.
