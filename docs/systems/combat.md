# System: combat core (Step 19)

## Design (written before the code, ≤ 20 lines)
1. **Data flow:** attack (attacks.json row) → **snapshot** at fire time (hit-frame for melee, launch for projectiles: attacker id / credit kind / owner, base × mult × scale stat, crit chance + multiplier, the attacker's weakness, knockback / poise / hit-stop / statuses / faction) → **detection** (one hash circle query, narrow phase arc / rect / circle, LOS, nearest first ≤ `max_targets`; projectiles: swept sub-steps) → **resolution** (pure: immunity, variance + crit per target, vulnerability / weakness, armor or resist) → **application** (`combat_deal`: shields, `stats_damage`, credit, i-frames, statuses, knockback, poise, hit-stop, shake, numbers, VFX, noise) → **events** (`actor_damaged`, then on death `actor_killed`).
2. **Snapshot rule:** later stat changes of the attacker never change a hit already fired (a bolt in flight keeps its snapshot; a DoT keeps its applier's credit).
3. **Status storage:** fixed parallel arrays in the actor's combat component (`actor.cb`, ≤ 16 instances, created once per pooled Actor), ticked by DT accumulators from the actor's detailed tick; stat effects go to the Step 18 stack (source `status:<id>`).
4. **Kill credit:** last damage dealer {kind player / minion / npc / environment / none, actor id, owner id for minions, source id} + up to 4 contributors with damage shares (smallest replaced). XP: hero kill 100 %, minion kill 50 % to its owner, nothing for NPC / environment.
5. **Pooling:** combat components (with the actor pool), projectiles (SoA, cap 256), effects (cap 128), damage numbers (cap 64), corpses (FIFO ring, cap 200). No allocation per hit / shot / tick.
6. **Failure modes:** dead / destroyed attacker or target ids (snapshots store ids; `combat_deal` refuses destroyed / dead / pending targets; DoT credit survives the applier), double hits (per-swing / per-projectile hit lists), hits through walls (tile LOS per target), event spam (reused payloads; DoT numbers merged per actor per second; noise only on hits / impacts / deaths), i-frames (a hit is ignored entirely: no damage, status, knockback or poise), full pools (oldest number / effect reused; a projectile is refused and counted).

## Files
| Path | Role |
|---|---|
| `scripts/scr_combat` (Combat) | init, data compile + validation, combat component, snapshot, formula, `combat_deal`, credit, death, XP, god / revive, corpses, save module `combat` |
| `scripts/scr_combat_status` (Combat) | status apply / restore / stacking / ticks / expiry / decay / diminishing stun / shields / immunity; HUD buff + target providers |
| `scripts/scr_combat_hit` (Combat) | shapes, swings, knockback / poise / hit-stop / shake, hero combo, aim assist, projectiles, dummy brains |
| `scripts/scr_combat_fx` (Combat) | `combat_update`, damage numbers, effects, corpse drawing, DPS meter, debug shapes, "You died", F3 line |
| `scripts/scr_combat_selftests` (Combat) | 18 selftests |
| `scripts/scr_combat_dev` (Debug) | console commands |
| `datafiles/data/attacks.json`, `statuses.json`, `projectiles.json`, `vfx.json` | `docs/schemas/{attacks,statuses,projectiles,vfx}.md` |
| `tools/art/sets/combat.py`, `tools/art/gen_combat.py` → `datafiles/art/combat_*` | effects + status icons (§12) |

## 1. Resolution (in this order; selftest `combat.formula_table`, `combat.resolve_types`)
1. Immune type (def `combat.immune`) → 0, "Immune" (grey). The two `combat` stream draws still happen (sequence stays stable).
2. `variance = 1 + U(-v, +v)` (v = `combat.variance` 0.10), then the crit roll per target (`crit_chance` stat; multiplier = the attacker's `crit_mult` stat, base 1.5 in `stats.defs`). DoT ticks draw nothing (no variance, no crit).
3. `final = max(1, round_half_up(base × scale_mult × variance × crit × (1 + vulnerability) × (1 − weakness) × mitigation))`, computed in reals, rounded once.
   - `base` = attack base × `mult`; hero swings use `combat.hero.weapon_base` × (1 + `per_level` × (level − 1)) (8 at level 1; TODO(step-33) gear).
   - `scale_mult` = `phys_dmg_mult` (scale `physical`) or `spell_dmg_mult` (`spell`) of the attacker, 1 for `none`.
   - vulnerability = Σ `dmg_taken` × stacks of the target's statuses (vulnerability +0.20, curse +0.02 per stack), ≥ −0.9.
   - weakness = −Σ `dmg_dealt` × stacks of the attacker's statuses (weakness −0.25), clamped 0..0.9.
   - mitigation = `100 / (100 + x)`; x = `armor` stat + def `combat.armor` for physical, `resist_<type>` stat + def `combat.resists.<type>` otherwise; x clamped to ≥ −50 (at most ×2).
4. Shields (status `absorb`, pool = absorb × stacks) take damage after mitigation in instance order; an emptied shield ends (`absorbed`); the remainder goes through `stats_damage`.
Table: armor 0 → ×1, 100 → ×0.5, 300 → ×0.25, −50 → ×2, −200 → ×2; 7.5 → 8; 0.2 → 1.

## 2. Application rules (`combat_deal`)
- Targets with i-frames (`actor_is_invuln`) ignore a **hit** entirely; DoT ticks still land (a dodge does not cleanse). God mode (hero) ignores everything.
- The hero gets `combat.hero_iframes_s` (0.35 s) after a hit that removed hp.
- Statuses on hit: chance = base × (1 − min(0.8, `status_resist`)) (`combat_status_chance`).
- A training dummy (`combat.training`) never drops below 1 hp (the number still shows the full hit) and heals to full after `combat.training_restore_s` (5 s) without damage.
- Death at hp ≤ 0: `actor_kill` (emits `actor_died`, plays the death clip; the hero stays on its last frame; Step 29 replaced the "You died" text with the death flow (docs/systems/death_and_rules.md), console `revive` stays a dev tool) → corpse record → loot hook (no-op, TODO(step-32)) → kill XP → `actor_killed`.
- Kill XP replaces the Step 18 temporary listener: only kinds in `progression.kill_xp_kinds` (monster, animal) hostile to the hero; `combat_xp_recipient` (pure) decides the recipient and share; never on the selftest map.

## 3. Hit detection (Part B)
Swings fire at the rig clip's `hit` event (hit-frame 2 of `attack_melee*`; the hero forwards it from its own frame handler, other actors get `combat__on_frame_event`), or after `window_s` / `telegraph_s` for actors without the clip (timed window). One `actor_query_radius` (range + the largest def `hit_radius`) per swing hit-frame; narrow phase per shape (`combat_shape_test`, pure): **arc** reach to the target's edge, half-angle widened by asin(hit_radius / d); **rect** from the origin along the angle; **circle** ahead by `offset`. Skipped: self, dead / pending, i-frames, relation ≠ hostile unless `friendly_fire: all`, already hit by this swing, no tile LOS (`nav_los_tiles`, body centre −4 px). Nearest first up to `max_targets`.

## 4. Statuses (`statuses.json`)
Stacking: **refresh** (duration reset, stacks = max), **extend** (duration added, ≤ duration × max_stacks), **stack** (stacks + n ≤ max, duration reset), **independent** (separate instances ≤ max_stacks; at the cap the soonest-ending one is replaced). `decay_s` (curse): the timer is per stack; at 0 one stack goes and the timer restarts. Ticks: `tick_s` accumulators, several ticks per call when a Near actor ticks at 10 Hz; damage ticks go through `combat_deal` with `S.dot` and the instance's stored credit (the applier may be dead); heal ticks through `stats_heal`. Stun diminishing: each stun within `combat.stun_dr_window_s` (8 s) of the previous one is multiplied by `stun_dr_factor` (0.5) per repeat. Immunity: the def's `combat.tags` vs the status's `immunity_tags` (undead: bleed, poison; fearless: fear). Control flags owned by combat: `ACTOR_F_ROOTED`, `ACTOR_F_STUNNED` (also during stagger), `ACTOR_F_FEARED` (blocks hero attacks; AI flees in Step 21) — rewritten every combat tick. Stat modifiers (`slow`: move_speed ×0.7) expire with the status (removed by combat; the Step 18 timer is a safety net).
Defaults: bleed physical 3/s 6 s ≤5 · burn fire 4/s 4 s · poison 2/s per stack 8 s ≤10 · regen +3 HP/s 8 s · slow −30 % move 3 s · stun 1 s · fear 3 s · weakness −25 % dealt 8 s · vulnerability +20 % taken 6 s · shield 50 absorb 10 s · curse ≤10, +2 % taken each, −1 stack per 5 s.

## 5. Feel
- **Knockback:** px → initial impulse `px × actors.knockback_decay (12/s) × (1 − knockback_resist)` (`combat_knockback_speed`, exact for the Step 15 per-frame decay), away from the attacker.
- **Poise:** per def (`combat.poise`; hero `combat.poise.hero` 30, default 20). Poise damage ÷ `windup_mult` (2) while the target winds up an attack; at ≤ 0 → stagger `stagger_s` (0.4 s: HURT state, stunned, swing cancelled), then reset to max. Regen 10/s after 2 s without poise damage. `super_armor`: never staggers.
- **Hit-stop:** frames `combat.hitstop.normal/heavy/slam` (3/5/6; a crit uses at least heavy), only when the hero is the attacker or the target, freezing only those two (the actor's whole tick is skipped), never stacked on an actor already frozen.
- **Shake:** `cam_shake(min(shake.max, attack.shake × shake.scale × clamp(0.6 + 4 × damage/hp_max, 0.6, 1.5) × (1.3 crit)))` when the hero is involved; `combat_set_shake_scale` is the Step 79 toggle hook.
- **Noise:** `noise_made` on hits 160 px, impacts 120 px, deaths 240 px (Step 21 hearing).

## 6. Hero bone-staff combo (`primary`)
`combat.hero.combo` = hero_staff_1/2/3 (clips `attack_melee`, `_2`, `_3`, hit-frame 2): ×1.0 / ×1.0 / ×1.5, arcs 90° / 120° / 100°, reach 28 px, knockback 4 / 4 / 12 px, hit-stop normal / normal / heavy. Input buffer 0.2 s (`buffer_s`); the chain resets after 0.5 s without attacking; attack speed (`attack_speed_mult`) scales the clip and timings; move speed ×0.35 while attacking; a roll is refused during the windup and cancels the recovery; the facing locks to the swing; blocked while stunned / feared / staggered / dead. Level 1 numbers: hits 1–2 = 7–9, hit 3 = 11–13 (crits ×1.5). Wiring: `actor_player_update` calls `combat_hero_pre` (before the controller step) and `combat_hero_post` (after it); `actor_pc__on_frame_event` forwards `hit`.

## 7. Projectiles
Pooled SoA (cap `combat.projectiles_cap` 256): def, pos, vel, age, map, owner, pierce, hit list (8), a preallocated snapshot struct and `AnimPlayer` per slot; a free-index stack. Fired from the body centre (feet −6); per frame: optional homing (turn ≤ homing °/s toward the nearest hostile within 96 px), sub-steps ≤ radius against tiles (`map_is_solid_in`) and the candidates of ONE hash query per projectile; bodies are hit at their centre within radius + hit_radius; i-frame targets are passed through; relation from the snapshot's faction (the shooter may be dead). Drawn through the render queue (y-sort at the shadow point). Transient: never saved; a map change drops them.

## 8. Aim assist (gamepad only)
`combat_aim_assist(actor, angle, reach)`: hostiles within ±`cone_deg` (20°) and `reach_mult` (1.5) × reach of the stick direction with LOS; the angle bends toward the best one (smallest error) by at most `bias_deg` (15°) × strength (`combat.aim_assist.strength`, console `aim_assist 0-100`). Mouse aim never calls it.

## 9. Events (`evt_scratch`-free reused payloads; valid only during the dispatch)
| Event | Payload |
|---|---|
| `actor_damaged` | `target_id`, `attacker_id` (-1 environment), `owner_id`, `amount` (hp removed), `absorbed`, `type`, `crit`, `immune`, `killed`, `dot`, `source_id` (attack id / `status:<id>`), `pos_x`, `pos_y` |
| `actor_killed` | `victim_id`, `def_id`, `level`, `pos_x`, `pos_y`, `map_id`, `credit` {`kind`, `actor_id`, `owner_id`, `source_id`}, `contributors` [4 × {`actor_id`, `kind`, `owner_id`, `damage`, `share`}], `contributor_n` |
| `status_applied` | `actor_id`, `status`, `stacks`, `duration` (remaining), `source_id` |
| `status_ended` | `actor_id`, `status`, `reason` (`expired` / `removed` / `absorbed`) — not emitted for deaths |
| `noise_made` | `pos_x`, `pos_y`, `radius`, `source_id` |
`pos_x` / `pos_y` instead of a nested `pos` (project rule since Step 16).

## 10. Damage numbers, effects, corpses
- Numbers: GUI pass order 440 (under the HUD), BODY font (TITLE + "!" for crits; never SMALL), rise 24 GUI px over 0.7 s with an ease-out, fade over the last 0.25 s; colours `combat.colours` (physical white, fire orange, frost cyan, shock yellow, poison green, necrotic violet, holy gold, heal green, immune grey). DoT: the first tick of a window shows at once, the rest of that second merges into one number (`numbers.merge_s`).
- Effects: `vfx.json` rows (`anim`, `fps`, `tint`, `scale`, `offset_x/y`, `{dir}` → the attack's facing); Step 23 extends the file. Hit: the attack's `impact_vfx` + the target def's ichor puff (`combat.ichor` ooze / bone / ichor); death: `death_puff`; swing: the attack's `vfx` (slash arc at the swinger).
- Corpses (temporary, TODO(step-24)): {def, level, pos, map, game time, credit kind / actor, look layers / tints, facing}; FIFO cap 200; drawn on the death clip's last frame once the actor is gone (not for the hero, not on the selftest map).
- The target frame shows the last actor the hero hit (`hud_target_set`) and its statuses; the buff row shows the hero's statuses.

## 11. Dev tools
`dmg <amount> [type] [id|self]` (full pipeline, hero as the attacker; `dev_dmg` attack, no crit), `god [on|off]`, `status <id> [secs] [stacks] [id|self]` (target = nearest to the mouse, else id / self; a dummy becomes the HUD target), `status list`, `shoot`, `revive`, `dps [on|off]`, `dps reset`, `debug combat [on|off]` (swing shapes 0.5 s, hit radii, projectiles), `aim_assist <0-100>`, `combat` (counters). F3: `combat:` line. Every `actor_killed` is logged with its credit. Test defs: `training_dummy` (1,000 hp, never dies, restores), `dummy_armored` (200 hp, armor 100), `dummy_striker` (0.5 s telegraph, 10 damage, 2 s cooldown, aggro 40 px), `dummy_shooter` (test bolt every 2 s, aggro 176 px, LOS).

## 12. Art (`combat` set, preload)
Slash arcs ×3 sizes × 4 directions × 4 frames (bone ramp, origin = swinger centre), impact sparks (4 f), hit puffs (ooze / bone / dark ichor — never blood; 4 f), death puff (5 f), test bolt (4 f loop), 11 status icons 12×12 (`status/icon/<id>`). Deterministic (`python tools\art\gen_combat.py --determinism`); `--check` runs in `check_all` (`art-combat`). Review log: pass 1 → death puff read as a rock (smaller blobs + rising wisp), bleed icon too dark (brighter drop), fear looked like curse (eye instead of skull), dark-ichor puff read as blood (void purple ramp).

## 13. Save module `combat` (v1, order 137, after `stats`)
`{format 1, statuses: [{aid, s, rem, stk, dur, acc, src, ck, ow, pool}] (alive, non-transient actors, by aid), corpses: [{def, lv, x, y, map, t, ck, ca, face, look?}]}`. Fix-up after the actors + stats fix-ups: statuses restored exactly (no events, no diminishing; stat modifiers replaced by source), corpses rebuilt; projectiles / effects / numbers / combo cleared. Not saved: projectiles, swings, poise, hit-stop, god mode, the DPS meter.

## 14. Budget (measure: F3 `combat:` line; `spawn dummy_shooter 50` + `shoot` ×50)
| Item | Budget | Measured |
|---|---|---|
| `combat_update` (projectiles, effects, numbers) with 50 fighters + 100 projectiles | ≤ 1.0 ms | not measured yet (owner) |
| hash queries per swing hit-frame | 1 | 1 (by construction) |
| allocation per hit / shot / tick | 0 (pools, reused payloads, number caches rebuild only on new values) | — |
Swing detection runs inside the attacker's actor tick (counted in the `actors` profile).

## 15. Selftests (`combat.*`, 18)
`formula_table`, `resolve_types`, `shield`, `vuln_weak`, `status_stacking`, `status_expiry`, `stun_diminishing`, `status_immunity`, `iframes`, `kill_credit` (hero, minion → owner, NPC, DoT after the applier dies, environment, contributors), `determinism`, `shapes`, `projectile_pool` (10,000 shots), `knockback`, `poise_stagger`, `swing` (front hit, behind / beside / neutral not, no double hit, max_targets), `save_roundtrip`, `hero_damage_table`.

## 16. Debt
TODO(step-21) monster AI (dummy brains are temporary; fear only blocks the hero); TODO(step-23) spells / vfx.json growth; TODO(step-24) real corpses; TODO(step-25) legion owner (`cb.owner_id`, minion credit falls back to the hero); Step 29 done: death / respawn flow in death_and_rules.md (saving is refused while the hero is dead); TODO(step-32) loot hook; TODO(step-33) gear damage; TODO(step-79) shake toggle. `reload data` does not rebuild combat tables (restart). Sheet (non-rig) actors cannot play attack clips (timed windows only).
