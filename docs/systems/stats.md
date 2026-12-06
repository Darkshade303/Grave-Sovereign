# System: Stats, attributes and progression (Step 18)

Prefix `stats_` (+ `ui_character_` for the screen). Scripts: `scr_stats` (registry, records, modifiers, compute, hooks, formatting), `scr_stats_prog` (curve, kill XP, levels, investment, milestones / perks, titles, respec, kill XP listener, save module), `scr_stats_dev` (console), `scr_stats_selftests`, `scr_ui_character` (Character screen). Data: `balance.json` `stats.*` + `progression.*` (docs/schemas/balance.md), `attributes.json`, `titles.json` (docs/schemas/attributes.md, titles.md).

## 1. Model
- **Registry** (`stats_registry()`): the six attributes are stats 0–5 (fixed order might, vigor, agility, intellect, willpower, command); derived stats follow, one per `stats.defs` key **sorted by id** (deterministic indices). Each stat: `base`, `min`, `max`, `group` (resources / offence / defence / magic / legion), `order`, `fmt`. Engine-required stats (hp/mana/stamina max + regen, move_speed) get a built-in base when missing (logged). Hot code caches `stats_index(id)` and reads `stats_val(actor, ix)`; `stats_get(actor, id)` is the convenience form.
- **Record** (`actor.stats`, created by the stats hook's init and kept across pooling): `level`, `xp` (into the level), `inv[6]` invested, `ap` / `sp` unspent attribute / skill points, current `hp`, `mana`, `stamina`, bases `b_hp/b_mana/b_st`, `val[]` derived values, `dirty`, a modifier stack (parallel arrays, capacity 64), `next_exp`, milestone / perk counters and perk `flags`.
- **Profiles:** ATTRIBUTE (player, npc, minion: attribute effects apply) and FLAT (monster, animal: level = def level, values = def `base_stats`; growth tables are Step 20). The hero's hp/mana/stamina bases come from `stats.defs`; every other actor's from its def `base_stats`.

## 2. Formula
For each stat: `final = clamp(override ?? (base + Σ add) × Π mul, min, max)`.
- Attributes: base = invested points (attribute profile) — modifiers can raise the *effective* attribute.
- Derived: base = stat base (def bases for hp/mana/stamina) + attribute effects. An effect adds `per × points` (`every` > 1: `per × floor(points / every)`; `pct` mode: × the stat's base), capped at `cap` **before** other sources (Agility move speed: +0.4 % per point, cap +40 %; then the global move_speed clamp 0..2 applies to everything).
- Overrides: highest `priority` wins, ties → newest. An override of 0 on move_speed freezes an actor (`actor_get_move_mult` may return 0).
- Max changes keep the **absolute** current hp/mana/stamina, clamped to the new max. Only a level-up (and `stats_heal_full`) heals.

## 3. Modifiers
`stats_mod_add(actor, stat, op, value, source, [secs], [priority])` — stat by id or index, op `add|mul|ovr` (or `StatsOp`), `secs` 0 = permanent. The same (source, stat, op) **replaces** (re-adding is idempotent). Refused (logged, false): unknown stat, bad op, NaN / infinity, empty source. Over the cap (`stats.max_mods`, ≤ 64) the **oldest temporary** modifier is dropped (logged); none → refused. Remove: `stats_mod_remove(actor, source, [stat])`, `stats_mod_remove_prefix(actor, "dev:")`.
Sources: `milestone:<attr>:<k>`, `perk:<id>` (generated), `dev:<n>` (console); later `equip:<slot>`, `buff:<id>`, `tree:<node>`.
Expiry: the stats clock (`stats_now()`, simulation seconds advanced by `stats_update(DT)` only while actors tick — pause, menus and the Character screen stop it). A record checks `now ≥ next_exp` on read and in its tick (O(1) otherwise), prunes, recomputes.
Recompute is **lazy**: changes set `dirty`; the next read recomputes once (selftest `stats.dirty_count`).

## 4. Attributes, milestones, perks
Investing: `stats_can_commit / stats_commit(actor, pending[6])` — sum ≤ unspent, each ≤ `stats.attr_cap` (100), whole numbers. Milestones: every `milestone_every` (10) invested points k grants `base × k` to the attribute's milestone stats; one aggregated modifier per (attribute, stat) with value base × k(k+1)/2 (Might 20 → 20 × 1.5 % + 3 % + 6 % = **+39 %**). Perks at 25 / 50 / 75 / 100 add modifiers and flags (`stats_has_flag`). Milestone / perk modifiers are regenerated from invested points (idempotent, `stats__sync_auto`), never saved. Events on increases only.
Respec (`stats_respec`): free up to level `respec_free_until` (10), refused above (TODO(step-35): shrine + souls, cost level × invested / 5; TODO(step-24): skill points).

## 5. XP and levels
- `xp_next(L) = round_half_up(60 × L^1.85)` → 60, 216, 458, 780, 1178, 1651, 2196, 2811, 3495, 4248 (L1–10); total to 100 = **10,401,421**. At the cap XP stays 0.
- Kill XP: `round_half_up(xp_next(m) / K(m) × diff(m − p) × rarity)`, ≥ 1. K: 8 at ≤ 10, 25 at 30, 60 at 60, 120 at 90+, linear between. diff: d ≥ 0 → min(1.5, 1 + 0.1 d); −4..−1 → 1; d ≤ −5 → max(0.1, 1 − 0.15 (−d − 4)). Rarity 1 until Step 20.
- Level-up: +5 attribute points, +1 skill point from level 2; every 10th level +3 / +1 more, a title (titles.json `source: level`) and the spell tier cap `min(10, 1 + floor(level / 10))`; full heal. Totals: L10 → 48 / 10, L100 → 525 / 109.
- Kill XP (Step 19): combat awards it to the killer (`scr_combat::combat__award_xp`: hero kill 100 %, minion kill 50 % to its owner) for kinds where `stats_kill_xp_kind(kind)` (balance `kill_xp_kinds`) and hostile to the hero; the Step 18 `actor_died` listener was removed.
- Tables: `python tools\xp_curve.py` → `tools/out/xp_curve.csv` + `.md`; `--check` (anchors, in `check_all` as `xp-curve`), `--fixture`.

## 6. Events (scratch payloads, synchronous)
| Event | When | Payload |
|---|---|---|
| `xp_gained` | `stats_add_xp` (after any level-ups) | `actor_id`, `amount`, `source`, `level`, `xp` |
| `level_up` | each level gained | `actor_id`, `level`, `attr_points`, `skill_points`, `title_id` ("" none), `spell_tier` |
| `attr_changed` | commit / dev set / respec, per attribute | `actor_id`, `attr` (id), `value` (invested), `delta` |
| `attr_milestone` | each milestone or perk newly reached | `actor_id`, `attr`, `k` (milestone index), `perk_id` ("" none) |

## 7. Integration
- **Actor hook:** `actor_set_stats_hook(get, set, init, tick)`. get names: `hp`, `mana`, `stamina` (current), `hp_max`, `mana_max`, `stamina_max`, `move_mult` (= move_speed), or any stat id (`actor_get_stat`). `tick` = `stats_tick` from `Actor.tick_detailed` (expiry, hp/mana regen while below max and alive). Stamina regen stays in the player controller, reading `stamina_regen`.
- **Player:** `actor_player_update` feeds `C.stam_regen` from the stat; stamina is saved (no reset on adopt).
- **HUD:** XP bar / level from `stats_level`, `stats_xp`, `stats_xp_next`; target level = record level; level-up toast + feed + ring (WORLD_UI), XP feed lines, milestone / perk messages. TODO(step-78): sounds.
- **Save:** module `stats` v1 (order 135, after `actors`; fix-up after the actors fix-up): per saveable actor `{aid, hp, mana, st, lv, xp, inv, ap, sp, mods [{s, op, v, src, rem, p}]}` (generated modifiers excluded; temporary ones keep remaining seconds). `actors` v2: hp / mana removed; v1 saves migrate them into `legacy_vitals`, applied after the stats records. Header `level` = hero level.
- **reload data:** `data_generation()` changes → `stats_update` rebuilds the registry next frame, refits every record (stat indices by id), regenerates milestones / perks without events.
- **obj_game:** `stats_init` + `stats_dev_init` after `actor_init`; `ui_character_init` after the UI; C toggles the screen in PLAYING; a `pauses_game` screen holds actor ticks, the stats clock and the world clock (token `ui_screen`); `stats_update(dt)` after `actor_update`.

## 8. Character screen (`character`, C)
Modal, pauses the game. Left: portrait (hero look, idle ×2), name, level, title, XP bar + text, unspent points, spell tier. Centre: six rows `name | invested (+pending) | − | +`, milestone progress bar (points to the next 10) and next perk; Shift (or held RB) = ±5; Confirm commits, Reset clears pending; Esc / B / C close and discard. All text BODY (SMALL only nowhere; tooltips use the theme `tooltip` style, BODY since this step). Panel ≈ 629×338 logical px (fits 640×360). Right: scroll panel (300 px high) of derived stats by group: accent group headers with a spacer between groups, 13 px rows striped behind the text (`on_draw_bg`, `row_hover` on odd rows), name left / value right-aligned, a focus outline on the focused row, with green / red deltas of the pending points (`stats_preview`: the committed stack without generated modifiers + those of the pending total; selftest `stats.preview_matches`). Tooltips: attribute description + per-point effects; stat name + feeding attributes. Refresh on change only (record recompute count, level, XP, points, pending version, registry generation).

## 9. Console
`xp <n>`, `xp kill <level>`, `level <n>` (raise only, grants + events), `points [attr|skill] <n>`, `stat <attr> <n>` (dev set, free), `stat mod <stat> <add|mul|ovr> <value> [secs]` (source `dev:<n>`, stacks), `stat clear`, `stat reset` (level 1, no points, no dev mods), `stat respec`, `stats [stat_id]` (summary or one stat with its modifiers), `curve [from] [to]`. Kill test: `spawn dummy_monster_5 3`, `kill monster`.

## 10. Budget
Recompute on change only: ≤ 0.02 ms per actor (31 stats, ≤ 64 modifiers, no allocation: scratch arrays sized at build). Per tick: one comparison for expiry + regen arithmetic while below max (≤ 1 µs). Reads: array index (struct lookup for string ids). Character screen: texts rebuilt on change only; `stats_preview` allocates nothing. Save: one record per saveable actor.

## 11. Selftests
`stats.curve`, `stats.kill_tables`, `stats.mod_stacking`, `stats.mod_cap`, `stats.expiry`, `stats.dirty_count`, `stats.milestones`, `stats.agility_cap`, `stats.level_grants`, `stats.xp_levelup`, `stats.attr_cap`, `stats.max_keeps_abs`, `stats.save_roundtrip`, `stats.migrate_v1` (fixture `data/selftest/actors_v1.json`), `stats.preview_matches`, `stats.respec`, `ui.character_flow`.

## 12. Debt
TODO(step-20) monster rarity / flat growth; TODO(step-24) skill points spent by the tree; TODO(step-35) shrine respec cost; TODO(step-78) sounds. Perk flags have no readers yet.

## 13. Step 26
`stats_skill_points_add(actor, n)` (the tree spends / refunds through it), `stats_mod_count_prefix`, `stats_mod_get(actor, stat, op, source)`; modifier sources `tree:<stat>:<op>` (one aggregated modifier per stat and op, never one per node); `stats_reset_progress` calls `tree_on_reset()` for the hero. The respec price of skill points is `tree_respec_price()` (docs/systems/skill_tree.md).
