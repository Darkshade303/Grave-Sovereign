# Schema: vfx.json

**File:** `datafiles/data/vfx.json` (data type `vfx`) · **Read by:** `combat__build` (hit-effect spawner, `scr_combat_fx`) · **Validated by:** GML `combat__validate_vfx`, `tools/validate_data.py` (`schema_vfx`: animation keys incl. every `{dir}`) · **Owner step:** 19 (Step 23 extends it for spells; keep fields compatible) · **Schema version:** 1

| Field | Type | Req | Rule |
|---|---|---|---|
| `id` | id | yes | unique |
| `anim` | string | yes | animation key, played once; `{dir}` → down / up / right / left of the effect's angle |
| `fps` | number | no | playback fps (rate = fps / the animation's fps) |
| `tint` | string | no | `#rrggbb` multiply colour |
| `scale` | number | no | reserved (1) |
| `offset_x`, `offset_y` | number | no | px from the spawn point (feet level; −6 ≈ body centre) |
| `ahead` | number | no | px along the attack angle (swing effects) |

Rows: `slash_s/m/l`, `impact_spark`, `puff_ooze`, `puff_bone`, `puff_ichor`, `death_puff`. Effects are pooled (balance `combat.effects_cap`), drawn y-sorted, never saved.

## Changelog
| Version | Step | Change |
|---|---|---|
| 1 | 19 | created (deviation: the step lists no vfx file; the spawner needs data-driven effects and Step 23 owns its growth) |
