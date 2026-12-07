# Schema: actor_defs.json

**File:** `datafiles/data/actor_defs.json` (data type `actor_defs`) · **Read by:** `actor_init` → `actor__defs_build` (`scr_actor`) · **Validated by:** GML `actor__validate_def` + compile checks (file :: id :: field :: message), `tools/validate_data.py` (`schema_actor_defs`) · **Owner step:** 15 · **Schema version:** 1

One row per kind of actor (hero, NPC types, monsters, animals, minions). Adding an actor = adding a row.

```json
{ "schema": 1, "notes": "...", "rows": [
  { "id": "dummy_humanoid", "name_key": "actor.dummy_humanoid", "kind": "npc",
    "art": { "type": "layered", "rig": "humanoid", "layers": ["body", "body_smallclothes", "outfit_robe", "outfit_robe_trim", "hair_cropped"], "random_look": true },
    "art_group": "hero", "level": 1, "base_stats": { "hp": 30, "mana": 0, "move_speed": 32 },
    "faction": "commoners", "radius": 5, "hit_radius": 7, "shadow": 12, "pushable": true,
    "anim_map": { "idle": "idle", "walk": "walk", "hurt": "hurt", "death": "death" }, "brain": "dummy_wander" } ] }
```

| Field | Type | Req | Rule |
|---|---|---|---|
| `id` | id | yes | `^[a-z][a-z0-9_]*$`, unique |
| `name_key` | string | yes | key in `text/en.json` (`actor.*`) |
| `kind` | string | yes | `player` \| `npc` \| `monster` \| `animal` \| `minion` |
| `art.type` | string | yes | `layered` (Step 14 rig) or `sheet` (single sheet, creatures from Step 20) |
| `art.rig`, `art.layers` | string, [string] | layered | rig listed in `art/index.json` `rigs`; layers of that rig (≤ 16) |
| `art.tints` | {slot: "#rrggbb"} | no | tint per slot (`skin`, `hair`, `dye_a`, `dye_b`); missing slot = white |
| `art.random_look` | bool | no | pick skin, hair colour, hair style (replaces any `hair_*` layer) and robe preset from `appearance.json` with the `sim` stream at spawn; saved per actor |
| `art_group` | string | no | Step 05 art group requested while the actor exists; default `core` = always resident (no request) |
| `level` | number | no | 1–100, default 1 (Step 18 uses it) |
| `base_stats` | {hp, mana, move_speed, [stamina]} | yes | hp > 0, mana ≥ 0, move_speed 0–400 px/s, stamina default 100 (temporary stats, Step 18) |
| `faction` | string | yes | id in `factions.json` |
| `radius` | number | yes | collision circle 4–24 px (Step 13 `nav_move`) |
| `hit_radius` | number | yes | 1–96 px (Step 19) |
| `shadow` | number | no | blob shadow width px, 0 = none (0–96) |
| `pushable` | bool | no | default true; soft separation pushes and is pushed only between pushable actors |
| `anim_map` | {state: clip} | yes | states `idle` (required), `walk`, `hurt`, `cast`, `death`. Layered: rig clip names. Sheet: animation keys; `{dir}` → down/up/right, left mirrors right. Fallback `state → idle`; no `death` = destroyed at once on kill |
| `brain` | string | yes | `none` or a registered brain (`dummy_wander`; Step 19 `combat_striker`, `combat_shooter`; real AI Step 21) |
| `transient` | bool | no | never saved (effects, temporary summons) |
| `combat` | object | no | Step 19: `armor`, `resists` {type: n}, `immune` [types], `tags` [status immunity tags, e.g. undead, fearless], `poise` (default balance `combat.poise.default`, hero `.hero`), `super_armor`, `training` (never dies, restores), `ichor` (ooze \| bone \| ichor hit puff), `attack` (attacks.json id for dummy brains), `aggro_px` |
| `equipment` | [item id] | no | Step 33: items a layered actor wears (drawn only; no stats) |
| `shop` | shop id | no | Step 35: the actor gets a "Trade" prompt that opens this shop |
| `note` | string | no | free text |

Unknown fields: WARN (typo). Step 19 rows: `training_dummy`, `dummy_armored`, `dummy_striker`, `dummy_shooter`; anim_map state `attack` allowed (combat plays attack clips itself). Current rows: `hero` (player, layered, group `hero`), `dummy_humanoid` (npc, random look, wanders), `dummy_static` (monster, sheet `fx/test_orb/bounce`, group `test`, no death clip).

## Changelog
| Version | Step | Change |
|---|---|---|
| 1 | 15 | created |
