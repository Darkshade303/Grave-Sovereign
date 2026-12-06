# Schema: `data/skill_tree.json` (Step 26; Step 28 fills the other branches)

```
{ "schema": 1, "notes": "...", "nodes": [ <node>, ... ] }
```
Text for nodes and the screen: `data/text/en_tree.json` (`tree.node.<id>.name`, `.desc`, `tree.ui.*`, `tree.reason.*`, ...).
Validated by `tools/validate_data.py` (schema `skill_tree`) and, on the loaded data, by `tree_validate()` / console `tree validate`.

## Node
| Field | Type | Meaning |
|---|---|---|
| `id` | snake_case string | unique, never renamed (Step 28 extends, never renames) |
| `branch` | string | a spell school id (`spells.json` `schools[]`): reanimation, death_magic, blood_life, curses_hexes, spirit_shadow, survival_craft, dominion |
| `x`, `y` | number | layout cell (1 cell = 48 UI px); a gate tier every 3 cells; two nodes of a branch closer than 0.8 cell are an error |
| `icon` | art key | 24x24 frame: `icons/tree_<branch>/<glyph>` (25 glyphs x 7 tints) or a spell icon (`icons/spell/<id>`) |
| `name`, `desc` | text keys | `desc` may use `{v}` (value at the current rank) and `{n}` (next rank; the current one when maxed), filled from the first numeric effect |
| `max_rank` | int 1..5 | |
| `cost` | number or array | points per rank; an array has exactly `max_rank` entries |
| `status` | `live` / `planned` | planned nodes are visible, grey and unlearnable until their system registers |
| `requires_system` | string | the system a planned node waits for (`tree_system_register`); must be in `balance.json tree.known_systems` (else a warning) |
| `requires_all` | array | entries `id` or `id:min_rank`: every one needed |
| `requires_any` | array | at least one needed (empty = none required) |
| `excl_group` | string | at most one node per group may hold ranks (a group needs two or more nodes) |
| `gate_points` | int | points already spent in the branch, **not counting this node's own ranks** |
| `fmt` | `int` / `pct` | how `{v}` / `{n}` and the tooltip print values (`+8%`, `+2`) |
| `effects` | array | see below |
| `name_raw` | string | optional: literal name (stress / synthetic nodes only; no text key needed) |

Root = no prerequisite and no gate. Every branch with nodes needs one. Prerequisite cycles, unreachable nodes (a prerequisite
or gate that can never be met when everything is at max rank), duplicate ids, unknown stats / spells / icons / text, and
`max_rank` / `cost` mismatches are errors.

## Effects (`values` has one number per rank: the TOTAL at that rank, not a step)
| `kind` | Fields | Applied through |
|---|---|---|
| `unlock_spell` | `spell` | `spell_source_set("tree", ids)`: the spell is known while the node is held; refunding clears its hotbar slot (toast), level and XP stay |
| `stat_mod` | `stat` (a stat or attribute id), `mode` `add` / `mult` / `override` | Step 18 stack, ONE modifier per (stat, op), source `tree:<stat>:<op>`. `add`: sum of values. `mult`: product of (1 + value) (so -0.15 = x0.85). `override`: dev content only |
| `spell_mod` | `spell`, `field`, `mode` `add` / `mult` | `spell_mod_set` (source `tree:<spell>:<field>:<mode>`); fields `power cost cooldown range duration cast_time extra.<key>`. `mult` aggregates as the product of (1 + value). `extra.xp_bonus` = +fraction of that spell's XP (read by the cast code) |
| `legion_mod` | `key` | `legion_bonus_set("tree:<node id>", key, value)`; keys `capacity active_limit level_cap minion_hp_pct minion_dmg_pct xp_share_pct bond_gain_pct` (`*_pct` are fractions) |
| `passive` | `flag` | `tree_has_passive(flag)` |
| `system_perk` | `perk` | `tree_has_perk(perk)`; only while the node's system is registered |

## System names
A `planned` node waits for `requires_system`. Registered at startup by the owning step (`tree_system_register(name)`):
`spells`, `legion`, `corpses`, `stats` (registered by the tree itself) · `crafting` (34) · `soul_vessel` (31) · `disguise` (52) ·
`dominion_raise_fallen` (55) · `guild` (56) · `stealth`, `pickpocket`, `lockpicking`, `shadow_cloak` (58) · `mining`, `woodcutting`,
`herbalism`, `gravedigging` (66) · `fishing` (67) · `hunting` (68) · `cooking` (69) · `smithing`, `alchemy`, `enchanting`, `bonecraft`,
`tailoring`, `jewelry` (70) · `necropolis` (71) · `possess` (47) · `siege_legion` (73) · `apotheosis` (76).
The list lives in `balance.json tree.known_systems`; the validator warns about any other `requires_system`.

## Save module `skill_tree` v1
`{format 1, ranks {id: rank}, spent, granted, respec_count}`. Unknown ids are dropped on load; ranks that no longer qualify are
dropped too; the points they held (`spent` minus what the kept ranks cost) are refunded (logged). Registered systems are not saved.

## Events
`skill_node_changed {id, rank}` (once per changed node on a commit), `tree_recomputed {n}`, `tree_respec {points, souls, count}`;
consumes `level_up`.
