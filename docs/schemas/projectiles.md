# Schema: projectiles.json

**File:** `datafiles/data/projectiles.json` (data type `projectiles`) · **Read by:** `combat__build` · **Validated by:** GML `combat__validate_projectile`, `tools/validate_data.py` (`schema_projectiles`: animation key, vfx id) · **Owner step:** 19 · **Schema version:** 1

| Field | Type | Req | Rule |
|---|---|---|---|
| `id` | id | yes | unique |
| `speed` | number | yes | px/s, 1..2000 |
| `radius` | number | yes | px, 1..32 (sub-steps ≤ radius) |
| `lifetime` | number | yes | s, 0.05..30 (range = speed × lifetime) |
| `pierce` | number | no | extra targets after the first (default 0) |
| `homing` | number | no | turn rate °/s toward the nearest hostile within 96 px (default 0) |
| `sprite` | string | yes | animation key (looped) |
| `impact_vfx` | string | no | vfx id on walls |
| `trail` | string | no | reserved (Step 23) |

Pooled (balance `combat.projectiles_cap`), transient (never saved). Rows: `bolt` (test bolt: 170 px/s, r 3, 1.2 s).

## Changelog
| Version | Step | Change |
|---|---|---|
| 1 | 19 | created |
