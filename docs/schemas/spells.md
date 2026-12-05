# Schema: spells.json (Step 22)

Top level: `schema`, `notes`, `schools[] {id, name_key}`, `defaults {known[], hotbar[8], debug_known[]}`, `rows[]`.
Debug builds also learn `debug_known` and put them on the hotbar from slot 1.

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
| `name_key`, `desc_key`, `icon`, `vfx`, `taint`, `passives`, `unlock` | `taint` is read from Step 29 |

`patch.set` writes fields of the resolved spell (`cooldown`, `range`, `radius`, `time_s`, `move_mult`, ...).

Effects: `damage {type, base}` · `heal {base, to}` · `status {status, duration, stacks, chance, to}` ·
`projectile {projectile, effects}` · `area {radius, at self|point, effects}` · `chain {jumps, jump_px, effects}` ·
`drain {type, base, share}` · `aura {radius, duration, tick_s, at, effects}` · `teleport` · `summon` / `raise` (refused
until Steps 25 / 24). Damage and heal = `base x level power x spell_dmg_mult`.
