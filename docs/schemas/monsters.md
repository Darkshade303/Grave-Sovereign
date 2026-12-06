# Schema: monsters.json (and animals.json)

**File:** `datafiles/data/monsters.json` (data type `monsters`) · **Read by:** `actor__creatures_build` (`scr_actor`) · **Validated by:** GML `actor__validate_creature`, `tools/validate_data.py` (`schema_creatures`) · **Owner step:** 20 · **Schema version:** 1

One row per species. Every row registers actor defs `<id>` plus `elite_<id>`, `mutant_<id>`, `undead_<id>` when art for that variant exists.

| Field | Type | Rule |
|---|---|---|
| `id` | id | unique across monsters, animals and actor_defs |
| `name_key`, `text_key` | string | keys in `text/en.json` (`monster.*`, `bestiary.*`) |
| `family` | string | key in balance `monsters.family` (budget multipliers) |
| `tags` | [string] | combat status-immunity tags (undead variants use `undead`, `fearless`) |
| `level_min`, `level_max` | int | 1..100; spawned at `level_min` until Step 21 |
| `size` | string | tiny \| small \| medium \| large (bone pile) |
| `faction` | string | `factions.json` |
| `biomes` | [string] | region ids of `design/world_blueprint.json` |
| `art_group` | string | `monsters_start` |
| `art` | object | `{key, frame [w,h], clips [..], directions [down,up,right]}`; animations `creature/<variant id>/<clip>_<dir>`, frames `.../corpse_fresh|rotting|bones` |
| `base_stats` | object | `{hp, damage, mana, move_speed}` at `level_min` |
| `growth` | object | `{hp, damage}`; stat(L) = base x (1 + growth x (L - level_min)) (`actor_creature_stat`) |
| `radius`, `hit_radius`, `shadow` | number | as in `actor_defs.md` |
| `resists`, `immune` | object, array | as `actor_defs.combat` |
| `attacks` | [string] | ids in `attacks.json` (consumed by Step 21) |
| `drops` | object | `{gold: [min, max]}` placeholder (Step 32) |
| `spawn_hints`, `spawn_weight` | [string], number | optional; world zone `families` this species fills (docs/systems/spawning.md) |
| `drops.item` | id | optional placeholder item, text `item.<id>` |
| `ichor` | string | ooze \| bone \| ichor |
| `ai` | object | `{profile melee|ranged|charger|skittish|passive, sight, hearing, home_range, leash, aggro, flee_hp_pct, pack {alert_radius}, howl (bool, optional)}` (read by `scr_ai`; leash capped by balance `ai.leash_max_px`) |
| `raise` | object | `{allowed, requires, undead_def, tier 1..10, soul_cost, evolution_line [ids]}`; allowed or gated rows need an undead variant |
| `minion_only` | bool | optional (Step 25 B): an evolved minion form. Only the `undead_<id>` def is built; not raisable, not spawned, no biomes |
| `art_from` | id | with `minion_only`: the species whose undead art is reused (`creature/undead_<art_from>/...`) |
| `tint`, `scale` | `#rrggbb`, number | with `minion_only`: palette variant (multiplies the pixels) and draw scale (0.5..3); read as `draw_col` / `draw_scale` on the def |

Budget (warning above `monsters.budget.warn_pct`): hp = hp_base x L^hp_exp x family.hp at `level_min`; damage likewise.
Elite (balance `monsters.elite`): hp x2, damage x1.3, xp x3 (xp is consumed by Step 21).

## Changelog
| Version | Step | Change |
|---|---|---|
| 1 | 20 | created (Part A) |
| 1 | 25 B | optional `minion_only`, `art_from`, `tint`, `scale` (evolved minion forms) |
