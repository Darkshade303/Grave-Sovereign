# System: legion (Step 25; part A done in-game, part B written - not run in GameMaker)

## 0. Design
- Lifecycle: (raise / `legion_add`) -> active if under the limit, else stored <-> active (summon 1 s / store instant) -> dead (entry deleted, Hall record).
- Entry is the truth; the actor is a transient view (`entry.aid`). The 1 Hz upkeep recreates a missing actor beside the hero and copies hp back.
- Bonuses: `bonus[key][source] = value`, summed; set replaces, 0 removes; not saved (owners set them again).
- Commands: global stance + per-entry override; focus > protect (hero hp < 30 %) > stance; hold = never move, fight within reach.
- AI states: follow, chase, attack, hold, protect.
- Hero dies mid-summon: channel cancelled, actives stored. Two deaths in one frame: queued, each buried once.
- Hero death + minion death in one frame: `legion_resolve` (after combat) buries first, then stores the survivors.
- Map change: actives within 400 px stay active (recreated on the new map), the rest are stored.
- Actor destroyed without dying (cleanup, load): recreated. Unknown def on load: stored, `broken`, logged.
- Over capacity: nothing deleted; raising refused, summoning works.
- Part B: a kill's XP is one pool, paid only to those who fought: the hero and the summons that dealt damage or landed the last hit. Summons that did not fight get 0. The hero gets `1/(n+1)` of the pool for n fighting summons (all of it alone, half with one) but never less than a third (`xp_hero_min`); the summons split the rest by damage dealt. `xp_share_pct` is a perk that adds on top. The cap is hero level + `level_cap`. A level-up heals fully. Only the victim's top 4 damage dealers are tracked (balance `combat.contributors`).
- Evolution recreates an active minion on the spot (1 s rise, invulnerable); a stored one just changes def. Release / dismantle delete the entry (and its actor, summon queue slot, focus is untouched); no Hall record.
- The Legion screen pauses the game, so its Summon is instant (`legion_summon_instant`); hotbar / console keep the 1 s channel.
- Failure modes (B): unknown trait id on load -> dropped (logged); evolution def off its line (data changed) -> no evolution; hero missing while the screen is open -> the screen closes; entry deleted while marked -> the mark is dropped on the next refresh.

## 1. Scripts
| Script | Holds |
|---|---|
| `scr_legion` | souls, raise rules, entries, bonuses, limits, upkeep, save, HUD frames |
| `scr_legion_flow` | store / summon, death batch, Hall, map change, commands, world markers |
| `scr_legion_ai` | `minion` brain, stance rules, formations, stuck teleport, neutral hit filter |
| `scr_legion_prog` | data (`legion.json`), XP / levels, bond, traits, evolution, names, rename / release / dismantle, roster view, HUD text |
| `scr_ui_legion` | the Legion screen (action `legion`, L; pad LB + Back) |
| `scr_legion_selftests` | `legion.*` (13: 6 part A, 7 part B) |

## 2. API (Steps 26, 31, 33 call the bonus registry)
- `legion_bonus_set(source_id, key, value)`; keys `capacity, active_limit, level_cap, minion_hp_pct, minion_dmg_pct, xp_share_pct, bond_gain_pct`; `*_pct` are fractions. `level_cap`, `xp_share_pct`, `bond_gain_pct` are consumed in part B. `legion_bonus(key)`.
- `legion_capacity_max(hero)` = `legion_capacity` stat (6 + Command / 2, +5 from the Command 25 perk) + `capacity`. `legion_used()`.
- `legion_active_limit(hero)` = clamp(`active_minions` stat + `active_limit`, 1, 12).
- `legion_store(id)`, `legion_summon(id)`, `legion_summon_check(id)`, `legion_command(cmd, value, [id])`, `legion_entry(id)`, `legion_entries()`, `legion_hall()`.
- `legion_raise_check / legion_raise / legion_raise_free / legion_add_species / legion_add_entry`.
- Part B: `legion_xp_next(level)` = round(0.5 x `stats_xp_next`), `legion_level_cap(hero)`, `legion_xp_add(entry, n)`, pure `legion_xp_step(level, xp, n, cap)`, `legion_hero_xp_frac(summons)`, `legion_xp_split(pool, weights, bonus)`, and `legion_kill_xp(hero, pool, cb)` (called by `combat__award_xp`); `legion_bond_add(entry, n)`, `legion_bond_factor(bond)`; `legion_trait(id)`, `legion_trait_mult(entry, field)`, `legion_trait_sum`, pure `legion_traits_roll(quality, [4 rolls])`, `legion_trait_add(id, trait)`; `legion_calc(entry)` -> {hp_max, dmg}; `legion_line(id)`, `legion_line_of(species)`, `legion_evolve_next(entry)`, `legion_evolve_reasons(entry)` (text lines, empty = allowed), pure `legion_evolve_codes`, `legion_evolve(id)`; `legion_name_default(species)`, `legion_name_clean`, `legion_rename(id, name)`; `legion_release(id)`, `legion_dismantle(id)`, pure `legion_dismantle_souls(invested, tier)`; `legion_view(sort, filter, search, out)`, `legion_sort_modes()`, `legion_filter_modes()`; `legion_summon_instant(id)`; `legion_portrait(def)`, `legion_stance_icon(stance)`, `ui_legion_toggle()`.
- Events part B: `legion_level_up {entry_id, level, gained}`, `legion_evolved {entry_id, from_def, to_def, stage}`, `legion_released {entry_id, souls, dismantled}`.

## 3. Entry
`id` (monotonic, never reused), species, undead_def, name, level, xp, hp (-1 = full), hp_max, traits, kills, bond, evo_stage, state `active|stored`, origin, tier, quality, stance_override, souls_invested, broken, `line` (evolution line id or ""). Runtime: aid, slot, calm, mult, hud_nm / hud_lv / hud_txt (HUD text cache, not saved).

## 4. Commands and stances (balance `legion.*`)
| Input | Keyboard / pad | Effect |
|---|---|---|
| `minion_stance` | T / LB+Y | cycle defensive, aggressive, support, passive |
| `minion_focus` | F / RS | mark the target under the aim; press on nothing to clear |
| `minion_hold` | G / LB+X | hold / follow |
| `minion_recall` | R / LB+A | clear hold + focus, teleport minions > 600 px (8 s cooldown) |
| `minion_distance` | V / - | 48 / 96 / 160 px |
| `minion_formation` | Z / - | loose, column, ring, vanguard |

- Aggressive: hostiles within 220 px of the minion, 360 px leash from the hero. Defensive: attackers of hero / minions or within 120 px of the hero, leash 240. Support: only the hero's target, stays close. Passive: never attacks (except a focus mark), steps away from hostiles within 80 px.
- Neutrals: only when focus-marked or attacked by the hero (`legion_may_hit`). Minion hits never use friendly fire.

## 5. Healing, stuck
- Stored: 2 % max hp per game minute. Active: 0.5 %/s after 5 s without damage (the stat regen is switched off).
- Teleport to the hero: > 480 px away, < 4 px progress in 2 s while moving, or no path for 3 s; 5 s lock. Not while holding.

## 6. Save `legion` v2
`{format, next, entries, hall (cap 500), settings {stance, follow, formation, hold}}`. v1 entries get defaults; dead ones are dropped. Focus, summon queue and bonuses are not saved.

## 7. Events
`legion_summoned {entry_id, tier_cost, map_id, pos}`, `legion_stored {entry_id}`, `minion_died {entry_id, record}`, `legion_command {command, value, entry_id}`, `legion_capacity_changed {capacity, used, active_limit}`, plus Step 24's. Consumes `actor_died`, `actor_damaged`, `actor_killed`, `map_leaving`, `map_entered`.

## 8. Console
`legion`, `legion store|summon <id|all>`, `legion kill <id>`, `legion bonus <key> <n>`, `legion stance <name|none> [id]`, `legion hall`, `legion debug`, `legion_add <species> [level]`, `raise`.

## 8a. Owner changes after the part B playtest (2026-12-06)
- Capacity cost per minion: tiers 1-3 = 1, tier 4 and up = 2 (balance `legion.tier_cost`; was 1, 2, 3, 5, 8...). The Soul price of raising tier 4+ keeps the old table (`legion.soul_cost`).
- Active limit = 2 + floor(Command / 12): Command 100 gives 10 (balance `stats.per_point.command.active_minions.every` 12; was 25). Hard cap stays 12.
- Dismantle / release use a larger confirm dialog (`ui_legion_confirm`, TITLE font on the stone panel).

## 8b. Progression (part B)
- **Stats** = the undead def's base + growth (Step 18 minion profile) x quality `0.6 + 0.4 q` x bond `1 + 0.001 x whole bond points` x the hero's Command multiplier (Step 18 stat, counted once) x `minion_*_pct` bonus x trait `hp_mult` / `dmg_mult`. Trait `mods` are Step 18 modifiers (source `trait:<id>`). Regenerating adds `regen_pct` to the calm regeneration. Stored minions show the same formula without an actor (`legion_calc`; HP is an estimate until summoned).
- **XP**: pool = `stats_kill_xp(victim level, hero level, xp_mult)`. See the failure/rules note above: the hero keeps `max(1/3, 1/(n+1))`, fighting summons split the remainder by damage, non-fighters get nothing; `combat.xp_share.minion` is no longer used. Cap = hero level + `level_cap`; at the cap the XP is held just below the next level.
- **Bond** 0..100: +0.02 per second while active within 400 px of the hero (once per upkeep second), +0.5 per kill the minion makes; both x (1 + `bond_gain_pct`) x trait `bond_mult` (loyal 1.5, fickle 0.5).
- **Traits** (`legion.json`, 13: 9 good, 4 bad), max 3. At raise: first with chance `0.15 + 0.5 q`, a second (only after a first) with `0.1 q`, weighted pick, no repeats; the negative ones are in the pool only below quality 0.4. Rolls use rng stream `raise`; default names use `cosmetic`.
- **Evolution**: `legion_line_of(species)` = the first of the species' `raise.evolution_line` ids that has data. Line `bone_guard`: Skeleton -> Skeleton Warrior (L10, 3 Souls, tier 3) -> Bone Knight (L25, 8 Souls, tier 4). Needs level, Souls and free capacity for the tier-cost difference (reasons are listed as text and as the Evolve button tooltip). Identity, name, XP, traits, kills, bond persist; `souls_invested` grows; full heal.
- **Rename** 1-16 characters after trimming. **Release**: no Souls. **Dismantle**: `floor(0.5 x souls_invested)`, at least 1 from tier 3. Both ask first.

## 8c. Legion screen and HUD
- Layout (BODY font only, fits 640 x 360 at GUI scale 1): tabs Roster / Fallen; roster = sort (level, tier, name, species, state, kills), filter (all, summoned, stored), name search (commit with Enter), grid 7 columns of 28 x 30 cells (portrait, level, mark tick, accent outline = selected), capacity bar with one segment per minion (width = tier cost, summoned first, green = summoned, blue = stored, red = over capacity, gold notch = end of the active limit, red tick = capacity), details panel, action column, command row. Fallen tab = the Hall, newest first.
- Click / Accept selects; Shift or Ctrl + click or the Mark button marks; Summon / Store act on the marked minions, else on the selected one. Gamepad: focus moves over cells and buttons like any screen; LB + Back opens it.
- HUD minion frames: up to 6 active = full frames 112 x 19 (16 x 16 portrait crop of the idle frame, "Name  L12", HP bar, stance icon); more than 6 = compact 64 x 12 (portrait, HP bar, stance icon). Text runs are rebuilt only when the name or level changes.
- Icons (`ui/icon/*`, 12 x 12): stance_aggressive, stance_defensive, stance_support, stance_passive, hold, recall, focus, bond, evolve. `python tools\art\legion_icons_preview.py` writes `tools/out/legion_icons_4x.png`. Review (2026-12-06): defects found and fixed: the first defensive shield was hollow and faint at 1x (now solid with a white cross); the first support icon (a star) looked like the existing gold star icon (now a green heart with a plus); the first bond icon (chain) read as a key (now two linked rings).

## 9. Budget
Target (part B check): 10 actives <= 1.0 ms/frame; HUD minion frames <= 0.3 ms; Legion screen opens in <= 5 ms. Per minion: one hash query per think (10 Hz), no allocation in the brain beyond the shared AI's path requests. Part B adds per kill one pass over <= 12 entries, per second one bond / regen step per active minion, and per HUD frame a text-run compare per minion. Unmeasured: the owner's FPS test (acceptance 12) and `F3` timings decide.

## 10. Debt
- Stance numbers stay in balance `legion.*` (decision, part B); `legion.json` holds traits, evolution lines and name pools.
- TODO(step-62): evolution `item_cost` is empty; evolved forms (`minion_only` rows) reuse the skeleton art with a tint + scale; other species' lines have ids but no data.
- TODO(step-28/62): no undead def has a support ability yet, so support only follows and attacks the hero's target.
- Summon / store / death / evolution VFX reuse `death_puff`.
- Not run in GameMaker (part B): the Legion screen layout and focus, the HUD frames, traits' stat modifiers on a live actor (move speed, armor, status resist, knockback resist, attack speed are read by Steps 15 / 19 / 21 - not checked per trait).

## 11. Step 26 callers
The skill tree sets `legion_bonus_set("tree:<node id>", key, value)` for every learned `legion_mod` effect (keys `capacity active_limit level_cap minion_hp_pct minion_dmg_pct xp_share_pct bond_gain_pct`); `legion_bonus_from(source, key)` reads one source back.
