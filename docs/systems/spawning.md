# System: spawn zones, loot placeholder (Step 21 part B)

> Step 45 part B: culling and records are gone. Every zone monster is a Sim agent of source `spawn`
> (`docs/systems/sim.md`); the `spawn.cull_px` / `materialise_*` keys no longer exist.

Code: `scr_spawn`, `scr_spawn_dev`, `scr_spawn_selftests`. Runs in PLAYING on the overworld only.

## Zones
- `world_meta.spawn_zones` `{id, x, y, r (tiles), levels, families, density}`; `density` = monsters per 1000 tiles.
- Capacity = clamp(round(pi r^2 x density / 1000), 1, `spawn.cap_max` 24).
- Candidates: species whose `spawn_hints` contains a zone family and whose level range overlaps the band; weight = `spawn_weight`
  (all hints weigh 1). No candidates (higher-level families without art) = the zone stays empty.
- Slimes have no family in the world data: they stand in for `rat`, `ghoul`, `boar`, `crow`, `wolf` in low bands.
- Level: t = distance from the zone edge point nearest the world start / (2r); lerp(lo, hi) +-1, clamped to band and species.
- Safe zones: settlement circles (`settlements[].radius`).
- Elite 5 % (if `elite_<id>` exists): level +1, HP x2, damage x1.3, XP x3.
- Species tagged `pack` spawn in groups of 2-3 and respawn together.

## Spawning
Populates within `spawn.activate_px` 2000; one attempt per zone per 0.25 s, up to 8 positions, then 1 s wait.
Position: walkable, not water / structure / safe zone / another actor, >= 300 px from the hero, outside camera + 64 px.
In unloaded chunks the tile checks are skipped (records only); materialising nudges onto free ground.
Art group requested first; deferred until ready (give up after 3 s, one log line).
Respawn 120 s +-25 % of play time, fired timers >= 5 s apart per zone.

## Culling record
`{aid, def, x, y, hx, hy, lv, hpf, zone, pid, elite}`. Cull: > 1600 px and not fighting. Materialise: < 1400 px,
<= 4 per frame, same actor id. Statuses and damage credit are dropped.

## Save module `spawn` (v1, order 139)
Play clock, zone state (kills, timers), live members (aid, zone, pack, home), records, purse `{gold, items}`.
TODO(step-45): timer catch-up. TODO(step-32/35): purse import.

## Loot placeholder
Hero / hero-minion kill of a creature: round(rand(drops.gold) x (1 + 0.1 level)) crowns + one `drops.item`.

## Budgets
Spawn + cull <= 0.2 ms per frame (F3 `spawn`). Not yet measured.

## Dev
`zones`, `zone fill|clear|respawn <id>`, `loot`, `debug zones [on|off]`. (`zone` alone is still the Step 11 command.)

## First Blood playtest (owner, 15 min)
Not yet done. Record: kills to level 2, kills to level 5, HP lost to a lone wolf at L3, three wolves, telegraphs, leash exploits.
