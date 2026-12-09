# Schema: statuses.json

**File:** `datafiles/data/statuses.json` (data type `statuses`) · **Read by:** `combat__build` (`scr_combat`) · **Validated by:** GML `combat__validate_status` (+ compile: stat ids, control flags), `tools/validate_data.py` (`schema_statuses`: name key, icon frame, stat ids) · **Owner step:** 19 · **Schema version:** 1

```json
{ "id": "bleed", "name_key": "status.bleed", "icon": "status/icon/bleed", "debuff": true,
  "duration": 6, "max_stacks": 5, "stacking": "stack", "tick_s": 1,
  "tick": {"kind": "damage", "type": "physical", "amount": 3, "per_stack": true},
  "immunity_tags": ["undead"], "tint": "#c03030" }
```

| Field | Type | Req | Rule |
|---|---|---|---|
| `id` | id | yes | unique (ids sorted = stable indices) |
| `name_key` | string | yes | key in `text/en.json` (`status.*`) |
| `icon` | string | yes | 12×12 frame key (`status/icon/<id>`, art set `combat`) |
| `debuff` | bool | no | default true (red frame in the HUD buff row) |
| `duration` | number | yes | seconds > 0 (`decay_s` statuses: replaced by the decay timer) |
| `max_stacks` | number | no | 1..99 (default 1) |
| `stacking` | string | no | refresh (default) \| extend \| stack \| independent (`docs/systems/combat.md` §4) |
| `tick_s`, `tick` | number, object | no | `tick` {kind damage \| heal, type (damage), amount, per_stack}; needs `tick_s` > 0 |
| `stat_mods` | array | no | `{stat (Step 18 id), op add \| mul \| ovr, value, per_stack}`; source `status:<id>`, removed with the status |
| `control` | array | no | root \| stun \| fear (actor flags owned by combat) |
| `immunity_tags` | array | no | actors whose def `combat.tags` contain one of these are immune |
| `diminishing` | bool | no | stun-style diminishing returns (`combat.stun_dr_*`) |
| `dmg_taken` / `dmg_dealt` | number | no | per stack: + damage taken (vulnerability, curse) / − damage dealt (weakness) |
| `absorb` | number | no | shield pool per stack (absorbs after mitigation) |
| `decay_s` | number | no | one stack lost per decay_s (curse) |
| `tint` | string | no | `#rrggbb` |

Rows: bleed, burn, curse, fear, poison, regen, shield, slow, stun, vulnerability, weakness.

## Changelog
| Version | Step | Change |
|---|---|---|
| 1 | 19 | created |

Step 47: `charm` (bool) puts the holder on the applier's side while it lasts; `break_hit` (share of max HP) ends it on one hit that large.
