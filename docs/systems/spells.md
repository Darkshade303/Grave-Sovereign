# System: spell framework, mana and hotbar (Step 22)

## Design (written before the code)
1. **SpellDef** = compiled `spells.json` row; **resolved spell** = def + level row + evolution patches, cached per (def, level, evoA, evoB).
2. **Spell book** (hero only): known set, per-spell level / XP / evolution ids, 8 hotbar slots, per-spell cooldown seconds.
3. **CastInstance** (pool of 32): caster id, resolved spell, snapshot (power, spell damage mult, cooldown mult), aim, target id, timers, hits, kill, pending.
4. **State machine:** validate -> pay -> CASTING (cast) | CHANNEL (channel) | resolve (instant) -> RESOLVING (projectiles / auras alive) -> XP -> free.
5. **Interrupts** (only `interruptible` for the first two rows): stun / fear / stagger -> forced; one hit >= 8 % max hp on a cast >= 1.0 s -> forced unless interrupt_resist;
6. forced = no refund, cooldown min(cd, 1 s), no XP; dodge / `spell_cancel` = 50 % mana back, no cooldown, no XP; a hotbar press on the active channel ends it normally.
7. **Channel ends normally** on target death, range > 1.25x, LOS loss, mana empty, max time; XP if >= 1 tick landed.
8. **Failure modes:** caster dies -> cast dropped (no XP); target dies mid-cast -> actor spells refund like a cancel; map change -> casts dropped;
9. hot reload -> casts dropped, defs rebuilt; removed spell on the hotbar -> slot kept, drawn magenta, refused.


Also: a target that dies before a cast resolves gives the full mana back (no cooldown, no XP).

## API (prefix `spell_`)
- Boot: `spell_init(cfg)`, `spell_ui_init()`, `spell_update(tick)`, `spell_shutdown()`, `spell_dev_init()`.
- Data: `spell_def(id)`, `spell_exists(id)`, `spell_ids()`, `spell_name(id)`, `spell_level_curve(cap)`, `spell_resolve(id, level, [e5], [e10])`, `spell_apply_patch(resolved, patch)`.
- Book: `spell_learn|unlearn|knows|level|xp(id)`, `spell_set_level(id, n)`, `spell_evolve(id, ms, evo)`, `spell_hotbar_set(slot 0-7, id)`, `spell_hotbar_get(slot)`, `spell_cooldown_left|set`, `spell_cooldown_reset()`, `spell_cooldowns_tick(dt)`, `spell_book_reset()`, `spell_book_resolve(id)`.
- XP: `spell_xp_next(n)`, `spell_xp_points(damaging, hits, kill, target_lv, hero_lv, tier, mult, rate)`, `spell_add_xp(id, n)`, `spell_pace_hours(rate)`.
- Casting: `spell_can_cast(caster, id, aim, [level])` -> reason, `spell_cast(...)` -> reason, `spell_interrupt(aid, forced|cancel|end)`, `spell_cancel_all()`, `spell_current(aid)`, `spell_is_casting(aid)`, `spell_tick_all(dt)`, `spell_pick_target(...)`, `spell_hero_aim|input|move_mult`. `aim` = `{x, y, angle, aid}`.
- Reasons: unknown planned tier control busy cooldown gcd mana stamina hp souls target range los not_implemented corpse dead (text `spell.msg.<reason>`).
- Elsewhere: `combat_fire_projectile_cast(actor, proj_def, angle, life_s, cast, effect)`, `stats_mana_pause(actor, s)`, stat `cooldown_mult`, `actor_killed.spell_id`, HUD provider `cast`.

## Events (payload `{actor_id, spell_id, level, reason}`, valid during dispatch)
`spell_cast_started`, `spell_cast_completed`, `spell_cast_interrupted`, `spell_learned`, `spell_level_up`, `spell_mastery`.
Consumes `actor_damaged`, `actor_died`, `map_leaving`. Kill XP bonus is read from the damage result; a kill by a
damage-over-time status applied by a spell does not give the +2.

## Controls
Keys 1-8 cast, Q or a dodge cancels, pressing the channel's key again ends it. Pad: d-pad = slots 1-4, LB + d-pad = 5-8,
Y cancels. The step asked for face buttons; A / B / X are already interact / roll / verb (Step 16), so the d-pad stays.

## Tuning and budget
balance `spells.*`; `xp_rate` 0.42 (the step's 0.6 gave L5 1.5 h / L10 12 h; 0.42 gives 2.15 h / 17.2 h).
Budget 0.3 ms with 8 casts, pool of 32 CastInstances; not measured in game yet. Known allocations per cast (not per
frame): area / aura bursts copy the target list, chain keeps a seen list, the log line.

## Save
Module `spellbook` v1, order 138: `{known[], spells {id: {lv, xp, e5, e10}}, hotbar[8], cd {id: {left, total}}}`.
Absent or new game = defaults. Casts in flight are not saved.

## Selftests
`spell.level_tables`, `xp_scenarios`, `pacing`, `enforcement`, `interrupts`, `patch`, `snapshot`, `save_roundtrip`.

## Step 23: starter spells
Nine tier-1 spells in `spells.json`; all known, hotbar = table order without Soul Harvest. New handlers (nothing in
Step 22 covered them): `spikes`, `cone`, `corpse_blast`, `placeholder`. Corpse targets use the combat corpse ring
(`combat_corpse_find/index/remove`, event `corpse_removed {id, reason}`). Choices where the step was silent: Corpse
Explosion has a 0.25 s cast; the placeholders are 1.5 / 2.0 s casts, not ticking channels; the spike line is centred
on the aimed point, pointing away from the caster. Saves of format 1 keep spell levels but take the new defaults.
Selftests added: `spell.vfx_data`, `vfx_caps`, `starter_damage`, `starter_hit_sets`, `starter_corpse`,
`starter_ward_curse`. Visuals: `docs/systems/vfx.md`.

## Debt
TODO(step-26) tree gating of the known set; TODO(step-24) souls, raise, real corpse system; TODO(step-25) summon;
TODO(step-31) item hotbar slots; TODO(step-47) monster / NPC casting (they can cast but have no cooldowns);
channel XP is lost if the caster dies mid-channel; `balance.json` spells.* is read at boot only.
Owner wish (2026-12-06): Raise Dead is one of the first spells to unlock; at Steps 26 / 28 keep it a root node buyable with the first skill point.

## Step 26: skill tree hooks
- Known set = book `known` (defaults, `spell_learn`) OR a **source**: `spell_source_set(owner, ids, [notify])` replaces an owner's set (the tree is owner `tree`); a spell nobody makes known leaves its hotbar slot (toast when notify), level and XP stay; `spell_has_source`, `spell_source_count`. Raise Dead and Soul Harvest are no longer in the `spells.json` defaults.
- **Spell modifiers** (hero's version only, `spell_book_resolve`): `spell_mod_set(source, spell, field, mode, value)`, `spell_mod_clear_prefix`, `spell_mod_count_prefix`, `spell_mod_get`. Fields `power cost cooldown range duration cast_time extra.<key>`; `add` adds, `mult` is a factor; per field (base + adds) x factors; the cache drops on any change. The resolved spell gained `extra {}` (`extra.xp_bonus` = +fraction of that spell's XP, read in `spell__try_finish`).
- `spell_schools()` returns the schools (the tree's branches).
