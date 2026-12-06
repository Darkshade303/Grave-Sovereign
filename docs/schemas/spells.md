# Schema: spells.json (Step 22)

Top level: `schema`, `notes`, `schools[] {id, name_key}`, `defaults {known[], hotbar[8], debug_known[]}`, `rows[]`.
`debug_known` is no longer read (Step 23); use `learn test_bolt` for dev spells. Schools carry a `tint`.

| Field | Meaning |
|---|---|
| `id`, `school`, `tier` 1-10, `tags[]` | reserved tags: necromancy, summon, raise, curse, drain, shield, utility, dev |
| `status`, `requires_system` | `live` or `planned` (planned cannot be learned or slotted) |
| `cost` | `{mana, stamina, hp, souls}`; a channel charges it per second |
| `cooldown_s` | scaled by level and `cooldown_mult`, floor 0.25 s |
| `cast` | `{mode instant|cast|channel, time_s, tick_s, max_s, move_mult, interruptible, gcd}` |
| `target`, `range_px`, `shape {radius}` | self, direction, point, actor, area, corpse |
| `effects[]` | see below |
| `level_curve: true` or `levels[10]` | rows `{power, cost, cooldown, range, duration}` multipliers, monotonic |
| `evolutions` | `{"5": [A, B], "10": [A, B]}`, each `{id, name_key, desc_key, icon, patch {mult, set, add_effects, replace_effects, vfx}}` |
| `name_key`, `desc_key`, `icon`, `vfx`, `taint`, `passives`, `unlock` | `taint` (>= 0) is added to the hero's Taint per finished cast (Step 29, `spell_taint`; first table: Raise Dead 4, Soul Harvest 2, Corpse Explosion 3, ..., Blood Moon Ritual 20) |

`patch.set` writes fields of the resolved spell (`cooldown`, `range`, `radius`, `time_s`, `move_mult`, ...).

Effects: `damage {type, base}` · `heal {base, to}` · `status {status, duration, stacks, chance, to}` ·
`projectile {projectile, effects}` · `area {radius, at self|point, effects}` · `chain {jumps, jump_px, effects}` ·
`drain {type, base, share}` · `aura {radius, duration, tick_s, at, effects}` · `teleport` · `spikes {length, width, count, interval_s, telegraph_s, effects}` · `cone {angle, effects}` ·
`corpse_blast {per_level, effects}` · `placeholder` · damage may carry `poise` · status may carry `absorb` ·
`summon` / `raise` (refused
until Steps 25 / 24). Damage and heal = `base x level power x spell_dmg_mult`.

## Step 27 additions
- `evolutions."5"|"10"[]`: `id` is unique across ALL spells; `name_key` / `desc_key` must exist in a text file (`evo.<id>`, `evo.<id>_desc`); `patch.mult` keys power / cost / cooldown / range / duration (numbers > 0);
  `patch.set` keys are dotted paths (`effects.0.pierce`): every part but the last must exist in the spell row (validator).
- Projectile effect parameters: `count` (shards), `spread` (fan angle in degrees), `pierce` (extra targets), `speed_mult`. Drain effect: `chain` (extra targets), `chain_mult`, `chain_px`, `share`.
- `passives[]`: `{at_level 1..10, text_key, effect {stat (a balance stats.defs id), op add|mul, value}}`.
- `unlock`: optional `{level: N}` used only for the Skill Book hint when no skill-tree node unlocks the spell.
- Balance `spells.*`: `evo_price_mult` 2, `evo_price_div` 5, `evo_free_until` 10, `affinity_levels_per_pct` 5, `affinity_pct` 0.01, `recent_max` 6; stats `affinity_<school>` (group magic).
