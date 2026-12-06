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

## Step 27: Skill Book and spell mastery
Scripts: `scr_spell_book` (Magic: logic), `scr_ui_book` (UI: screen), `scr_spell_book_dev` (Debug: console + selftests). Text: `data/text/en_book.json`
(`book.*`, `evo.*`, `passive.*`); stat names `affinity_<school>` in `en.json`.

### Screen (action `skill_book`, B; pauses the game like the Character screen)
- Tabs: schools that have spells (dev spells count once learned), then Favourites, Recent (Q / E, LB / RB switch). Header line: the school's total levels and affinity.
- Rows: icon, name, `n/10`, a thin XP bar, 10 pips (5th and 10th gold), a star for favourites, a pulsing evolution badge while a choice is waiting, a lock + tooltip hint for unknown spells
  (the skill-tree node and branch, or "Reach level N", or "Not yet in the game" for `planned`). Buttons: Locked shown / hidden, Sort (school, tier, name, level, recent).
- Detail pane (follows focus / hover): description, numbers from `spell_numbers` with next-level deltas ("Damage 18 -> 20", green better / red worse), a 10-level table
  (value, cost, cooldown; current column highlighted), XP bar + hint (or "Mastered"), passives, chosen evolutions, buttons Choose / Change evolution, Favourite, Assign to slot.
- Hotbar assignment: drag a row onto a slot (replaces the occupant, which leaves the bar), slot onto slot (swap), slot off the bar (clear), keys 1-8 (selected spell), right-click menus,
  gamepad: A on a row picks it up, move to a slot, A drops. The book draws its own 8 slots; the HUD hotbar is behind the dimmed screen (`TODO(step-31)`).
- Loadouts A / B / C: click = load, Save, Name (right-click on Load also renames); F6 / F7 / F8 in game. Unlearned spells are skipped (toast), blocked while casting.
- Evolution modal (button, Y / V, or right-click menu): two options side by side with description and numeric deltas from resolving each patch; Choose pays the Souls when it
  replaces an earlier choice; Cancel keeps the old one.
- Pulse: `spell_level_up` pulses the hotbar slot (HUD) and the row for 1.5 s (2.5 s at a milestone); mastery also toasts "an evolution is waiting (press B)".

### Rules
- `spell_hotbar_assign(slot, id)` -> "" | "deferred" | "slot" | "unknown" | "planned" | "locked". During a cast the change is queued (`book.pend`) and applied by `spell_book_update` after it.
- `spell_evolve_choose(id, ms, evo)` is the one path (UI, console): level check, id check, price `spell_evolve_price` (0 for the first choice; `2 x ceil(level / 5)` Souls above level 10),
  event `spell_evolved`. `spell_evolve` stays the raw setter (selftests, load).
- `patch.set` keys are dotted paths into the resolved spell (`effects.0.pierce`); `spell__set_path` clones every container on the path first. `patch.mult` keys: power, cost, cooldown, range, duration.
- New effect parameters: projectile `count`, `spread` (total fan degrees), `pierce`, `speed_mult` (read by `spell__fx_projectile` / `combat_fire_projectile_cast`); drain `chain`, `chain_mult`, `chain_px`.
- Passives `passives[] {at_level, text_key, effect {stat, op add|mul, value}}`: aggregated per (stat, op) into the hero's stat stack as `passive:<stat>:<op>`.
  Affinity: `floor(school levels / 5) x 1 %` (balance `spells.affinity_*`) -> stat `affinity_<school>` (source `book:affinity:<school>`), read in `spell_cast`: damage x (1 + affinity).
  Both are rebuilt by `spell_effects_recompute` (idempotent) when a level, the known set or the hero changes.
- Shipped data: Bone Shard 5 Splinter / Lance, 10 Barrage / Impaler, level 3 passive +2 % crit chance; Life Drain 5 Siphon / Surge, 10 Conduit / Torrent. The 5th and 10th choices stack
  (numbers are not balanced for every combination: `TODO(step-28)`).

### Save, events, console
Module `spellbook` v2 / format 3 adds `fav`, `recent`, `loadouts`. Events `spell_evolved`, `hotbar_changed`, `loadout_loaded`. Console: `spellbook open`, `loadout save|load <1-3>`, `affinity`, `evolve`, `spelllvl` (now emits the events).

### Budget
Open <= 3 ms (measured into `global.__uibook.open_us`, not in game yet). Detail text and the 10-level numbers are cached per (spell, level, evolutions, modifier version); rows are rebuilt only when
the book changes (event bumps), draw functions allocate nothing.

### Acceptance checklist (owner)
1. F5: `SELFTEST:` 295 passed + 4 manual. 2. B: tabs; Death Magic lists Bone Shard (level, XP bar, pips); unknown spells greyed with a hint.
3. Drag Bone Shard to slot 3; drag slot 5 onto 3 (swap); drop another spell on 3 (replaces); keys 1-8 assign; a locked spell is refused with a toast.
4. `spelllvl bone_shard 5`: badge pulses + toast; choose Lance: `spell info bone_shard` (level 0 = your level and evolutions) prints "pierce 3" and damage x1.3; the hotbar slot is unchanged.
5. `level 20` (or `souls 50` first), change the choice: asks Souls; Cancel keeps Lance. 6. Save a loadout, rearrange, load it; F7 loads B; `unlearn` a spell and load a loadout holding it: that slot is skipped.
7. `spelllvl bone_shard 3`: `char` shows +2 % crit chance; at 2 it is gone. 8. `spelllvl bone_shard 10`, `spelllvl bone_spike 10`: the Death Magic header shows +4 % or more.
9. Cast Raise Dead (2 s), open B and reassign its slot: it finishes, then the slot changes. 10. Gamepad only: reach every tab, row, slot, button and both modal options.
11. `save`, reload: favourites, loadouts, evolution choices, hotbar identical.
