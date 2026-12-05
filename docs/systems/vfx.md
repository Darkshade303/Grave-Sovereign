# System: VFX layer and starter spell visuals (Step 23)

## Parts
- `scr_combat_vfx` (Combat): one sprite pool (`combat.effects_cap` 256, shared with the Step 19 hit effects) and one
  particle pool (`combat.particles_cap` 1500). Preallocated; cosmetic RNG stream; never saved.
- Data: `data/vfx.json` (schema `docs/schemas/vfx.md`). Spells name rows in `vfx {cast, travel, impact, status, end}`.
- Art: sets `vfx_spells` (`vfx/<name>/<anim>`) and `spell_icons` (`icons/spell/<id>`), generators in `tools/art/sets/`.

## Rules
- Layers: `below` = after shadows, `actors` = y-sorted queue, `above` = ABOVE pass (particles too). The lighting
  pass runs afterwards, so effects darken at night.
- Full pool: the next cosmetic effect is recycled and counted; `priority` rows are not recycled. Particles over the
  cap are dropped and counted. F3 `combat:` line shows `fx n/256 parts n/1500 drops s+p`.
- Effects follow actor ids; freed on despawn, map change, load and `reload art`.
- Rows with `status` appear on `status_applied` and vanish the frame the status ends (curse sigil, ward bubble).
  A status restored from a save has no visual until reapplied.
- Beams are drawn by `scr_spell_cast` while the channel runs.
- Level scaling: spell vfx scale = clamp(actual radius or range / level-1 value, 1, 2).
- Shake: `shake.amp` px is converted to camera trauma; the duration follows `camera.shake_decay`, `ms` is ignored.

## API
`combat_vfx_spawn(row, x, y, angle, [scale], [follow_aid], [ttl_s], [colour])`, `combat_vfx_row(id)`,
`combat_vfx_burst(row, x, y, n)`, `combat_vfx_tag(slot, tag)`, `combat_vfx_stop_tag(tag)`, `combat_vfx_update()`,
`combat_vfx_particle_count()`, `combat_vfx_stress(n, x, y)`, `asset_draw_ext(...)`, `asset_anim_frame_at(a, s)`.
Console: `vfx <id>`, `vfx list`, `vfx stress <n>`.

## Budget
0.8 ms/frame at the cap. **Not measured yet.**

## Art review (Step 23)
Fixed: bone shard read as a fish; late chill-mist frames looked like wire mesh; explosion ring was a flat donut;
ward break too faint; gold-school icons muddy and the Raise Dead fingers merged.
