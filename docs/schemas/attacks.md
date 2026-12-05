# Schema: attacks.json

**File:** `datafiles/data/attacks.json` (data type `attacks`) · **Read by:** `combat_init` → `combat__build` (`scr_combat`) · **Validated by:** GML `combat__validate_attack` + compile cross-checks (status / projectile / vfx ids), `tools/validate_data.py` (`schema_attacks`) · **Owner step:** 19 · **Schema version:** 1

One row per attack (melee swing, projectile shot, dev hit). Damage goes through the one pipeline in `docs/systems/combat.md` §1.

```json
{ "schema": 1, "rows": [
  { "id": "hero_staff_1", "type": "physical", "base": 8, "base_from": "hero_weapon", "mult": 1.0, "scale": "physical",
    "shape": {"kind": "arc", "range": 28, "angle": 90}, "clip": "attack_melee", "max_targets": 3,
    "knockback": 4, "poise_damage": 8, "hitstop": "normal", "crit": true, "friendly_fire": "hostile",
    "vfx": "slash_s", "impact_vfx": "impact_spark", "shake": 0.12, "status_on_hit": [] } ] }
```

| Field | Type | Req | Rule |
|---|---|---|---|
| `id` | id | yes | unique |
| `type` | string | yes | physical \| fire \| frost \| shock \| poison \| necrotic \| holy |
| `base` | number | yes | ≥ 0 (console `dmg` overrides it) |
| `base_from` | string | no | `hero_weapon`: base = `combat.hero.weapon_base` × (1 + `per_level` × (level − 1)) (TODO(step-33) gear) |
| `mult` | number | no | default 1 (combo ×1.0 / ×1.0 / ×1.5) |
| `scale` | string | no | `physical` (phys_dmg_mult) \| `spell` (spell_dmg_mult) \| `none` (default) |
| `shape` | object | yes | `kind` arc {range, angle °} \| rect {range = length, width} \| circle {radius, offset ahead} \| projectile |
| `projectile` | string | projectile | id in `projectiles.json` |
| `clip` | string | no | rig clip played at attack speed (hit at its `hit` frame); none → timed window |
| `window_s` | number | no | timed hit delay for actors without the clip (default 0.15 s) |
| `telegraph_s` | number | no | the hit lands this long after the start (clip stretched; dummies) |
| `cooldown_s` | number | no | brain cooldown (dummies) |
| `max_targets` | number | no | 1..16, nearest first (default 1) |
| `knockback` | number | no | px of displacement (converted to a decaying impulse) |
| `poise_damage` | number | no | poise removed per hit |
| `hitstop` | string | no | none \| normal \| heavy \| slam (frames in balance `combat.hitstop.*`; hero involved only) |
| `crit` | bool | no | crits allowed (default true) |
| `friendly_fire` | string | no | `hostile` (default: only hostile relations) \| `all` (anyone but self) |
| `vfx` / `impact_vfx` | string | no | ids in `vfx.json` (swing effect at the attacker / effect on each target) |
| `shake` | number | no | 0..1 trauma before scaling (hero involved only) |
| `status_on_hit` | array | no | `{id, chance 0..1, duration (s, -1 = status default), stacks}`; chance × (1 − status_resist, cap 80 %) |
| `note` | string | no | free text |
| `ai_weight` | number | no | 1; monster pick weight (0 = never) |
| `ai_min_range` | number | no | 0 px; monster uses it only farther than this |
| `hp_below` | number | no | 1; usable only at or below this own hp fraction |

Monster rows (Step 20/21) carry `telegraph_s` >= 0.4; monster damage = species `damage` x `mult`.

Rows (Step 19): `hero_staff_1..3`, `dummy_strike`, `test_bolt`, `dev_dmg`.

## Changelog
| Version | Step | Change |
|---|---|---|
| 1 | 19 | created |
