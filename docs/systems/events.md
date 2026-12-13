# Events — naming, rules and registry

Owner: Step 02 (`scr_core_events`). **Every step that emits or posts an event adds a row to the registry below in the same step.**

## Naming
- `snake_case`, starting with the emitting system's prefix from Master Brief §6, past tense for things that happened: `actor_spawned`, `item_picked_up`, `town_raided`, `clock_day_started`.
- Payload = a struct with **fixed, documented fields** (ids and primitives, not live references). No payload → pass `undefined`.

## API
`evt_on(event, owner, fn, [priority=0])` · `evt_off(event, owner)` · `evt_off_owner(owner)` · `evt_emit(event, payload)` (immediate) · `evt_post(event, payload)` (deferred to `evt_flush()` at the end of `obj_game` Step) · `evt_scratch()`.

## Rules
1. **Order:** higher priority first; equal priority in subscription order.
2. **Re-entrancy:** subscribing during an emit takes effect after the outermost emit ends (the new handler does not receive the event being dispatched). Unsubscribing during an emit marks the handler dead at once; lists are compacted after the outermost emit. No handler is skipped or called twice.
3. **Depth:** nested emits ≤ 8 (`EVT_MAX_DEPTH`), else assert.
4. **Errors:** a throwing handler is caught and logged with event + owner; the other handlers still run.
5. **Owners** are strings (e.g. `"hud"`, `"quest_q12"`). Systems unsubscribe with `evt_off_owner(owner)` on shutdown.
6. **Posts:** `evt_flush()` runs once per frame. Posts made while a flush runs are delivered at the next flush (next frame).
7. **Cost:** `evt_emit` with no subscribers = one struct lookup; no allocation per emit.

## Payload lifetime rule
- A payload is valid **only while its dispatch runs**. Listeners copy the fields they need and never keep the struct.
- An emitter may reuse one payload struct only for events that can neither nest nor be posted twice before dispatch. Otherwise use `evt_scratch()`: a small pool indexed by the current emit depth, so a handler emitting another event gets a different struct. The emitter sets **every** documented field before each emit (old fields are not cleared).
- `evt_post` stores a shallow snapshot per queued event, so posting the same struct twice with different values delivers both values correctly.
- Covered by `selftest_evt_payloads` (nested emits + three queued posts of one event).

## Registry
| Event | Emitter (step) | Payload fields | Consumers |
|---|---|---|---|
| `input_device_changed` | `scr_input` (03) | `device` ("kbm"/"pad"), `pad_index` | UI prompts (Step 17) |
| `render_scale_changed` | `scr_render` (03) | `scale`, `off_x`, `off_y`, `win_w`, `win_h`, `gui_scale`, `gui_w`, `gui_h` | UI layout (Step 17) |
| `asset_reloaded` | `scr_asset_groups` (05), once per set after `reload art` | `set`, `ms` (whole reload), `frames`, `missing` (pages that failed to load) | renderers that cache baked art (Step 08 chunks) |
| `asset_group_loaded` | `scr_asset_groups` (05) | `group`, `ms` (request → ready) | actor spawner (Step 21), debug |
| `asset_group_unloaded` | `scr_asset_groups` (05) | `group` | debug, caches of that group's art |
| `save_started` | `scr_save` (06), end of Step, before encoding | `slot` ("1"/"2"/"3"/"auto") | HUD saving indicator (`scr_hud`, Step 17 B: "Saving…" for at least `hud.save_indicator.min_s`) |
| `save_finished` | `scr_save` (06) | `slot`, `ok` (bool), `ms` | HUD saving indicator ("Saved" / "Save failed"), open save-slot list refresh (`scr_ui_menus`) (Step 17 B) |
| `save_failed` | `scr_save` (06), refused or failed write | `slot`, `reason` | HUD saving indicator "Save failed" (also for refusals; Step 17 B) |
| `load_finished` | `scr_save` (06), after every load_fn + fix-up | `slot` | systems that rebuild caches after a load; `scr_ui_menus` clears its pending menu load (Step 17 B) |
| `save_new_game_started` | `scr_save` (06), after rng_seed_all + module defaults | `world_seed`, `difficulty`, `mode` | systems that generate per-game content |
| `asset_variant_changed` | `scr_asset` (08, emitted by `asset_set_variant` when the variant changed; `evt_scratch` payload) | `group` ("season"), `variant` | tile-def registry → chunk re-bakes (Step 08), lighting/weather visuals (Step 12) |
| `map_tiles_changed` | `scr_map` (08), **posted** once per frame with edits of the active map (`map_update`, reused payload) | `map` (name), `cx0`, `cy0`, `cx1`, `cy1` (chunk bounding box of the frame's edits), `count` (edits) | nav path caches (Step 13; or poll `map_chunk_version`), minimap (Step 36), fire spread (Step 54) |
| `structure_placed` | `scr_bld` (09), `bld_place` after stamping (`evt_scratch` payload) | `uid`, `def_id`, `x0`, `y0`, `x1`, `y1` (footprint tile rect, inclusive) | nav (Step 13), town registry (Step 11/46), minimap (Step 36) |
| `structure_removed` | `scr_bld` (09), `bld_remove` after the under tiles are restored | same as `structure_placed` | same |
| `structure_ruined` | `scr_bld` (09), `bld_set_state` to ruin / burnt | same + `state` ("ruin" \| "burnt") | town prosperity (Step 46), chronicle (Step 54/60), quests |
| `door_changed` | `scr_bld` (09), `bld_door_action` on success | `uid`, `door` (index), `state` ("open" \| "closed" \| "locked") | nav (Step 13), NPC AI (Step 16/21), audio (Step 35) |
| `chunk_loaded` | `scr_world_stream` (11), once per frame after the frame's loads (also warm-up, map switch) | `cx`, `cy`, `map_id` | nav caches (Step 13), spawners / Near tier (Step 21/45), minimap (Step 36) |
| `chunk_unloaded` | `scr_world_stream` (11), same timing, before the frame's loads | `cx`, `cy`, `map_id` | same (drop per-chunk caches) |
| `chunk_discovered` | `scr_world_stream` (11), first time a chunk is within `world.discover_radius` of the focus | `cx`, `cy`, `map_id` | minimap / world map fog (Step 36), chronicle |
| `region_changed` | `scr_world_stream` (11), 4 Hz tracker, after hysteresis | `kind` ("region"), `id` ("" outside regions), `name_key`, `level_min`, `level_max`, `first_visit` | HUD region banner (`scr_hud`, Step 17 B; `kind` "region" with a non-empty `name_key` only), music (Step 35), autosave (Step 16) |
| `zone_changed` | `scr_world_stream` (11), 4 Hz tracker | `kind` ("settlement" \| "spawn" \| "resource" \| "none"), `id` ("" for none), `name_key`, `level_min`, `level_max`, `first_visit` (false for none) | HUD (Step 17), town entry autosave (Step 16), spawners (Step 21) |
| `map_leaving` | `scr_world_maps` (11), `map_enter` start (fade out begins) | `from`, `to`, `entrance` | systems that must stop or save per-map state (actors Step 15+, audio) |
| `map_entered` | `scr_world_maps` (11), end of the fade in | `map_id`, `from`, `entrance`, `indoor` (bool), `kind` | weather / light / music (Step 12/35), HUD (Step 17) |
| `region_discovered` | `scr_world_discovery` (36), first revealed block of a region | `id` | chronicle (Step 49/60), quests (Step 39) |
| `poi_discovered` | `scr_world_discovery` (36), a settlement / shrine / POI becomes known | `id`, `kind` ("town" \| "shrine" \| "cave" \| "dungeon" \| "camp" \| "ruin" \| "start") | quests (Step 39), chronicle |
| `fast_travel_started` / `fast_travel_done` | `scr_world_fasttravel` (36), journey begins / hero has arrived | `from`, `to` (shrine ids; `from` "" with `from_anywhere` or a forced dev trip) | sim catch-up (Step 45), quests, audio |
| `clock_hour_changed` | `scr_clock` (12), every full game hour (in order, also inside warps / jumps) | `hour`, `day`, `season` (name), `season_index`, `year`, `weekday`, `total_minutes` (`evt_scratch`) | NPC schedules (Step 46), shops (Step 29), sim (Step 45) |
| `clock_day_changed` | `scr_clock` (12), 00:00, after `clock_hour_changed` | same | respawns (Step 21), economy (Step 47), chronicle |
| `clock_season_changed` | `scr_clock` (12), 00:00 of day 1 of a season, after `clock_day_changed` | same | weather / tile art (Step 12 polls the clock), crops, quests |
| `clock_year_changed` | `scr_clock` (12), 00:00 of spring day 1, after `clock_season_changed` | same | chronicle, story |
| `clock_dawn` | `scr_clock` (12), at the season's `time.dawn` minute, after the hour events of that minute | same | NPC schedules (Step 46), audio (Step 35) |
| `clock_dusk` | `scr_clock` (12), at the season's `time.dusk` minute | same | same; night spawns (Step 21) |
| `weather_changed` | `scr_weather` (12), when the displayed state of the current region changes (block change, region change, dev force) | `region` (climate id), `state`, `prev` (names; reused payload) | audio (Step 35), HUD (Step 17), NPC shelter (Step 46) |
| `weather_lightning` | `scr_weather` (12), each lightning flash during a storm | `region`, `x`, `y` (world px inside the view) | fire spread (Step 54), NPC fear (Step 46), audio |
| `nav_stuck` | `scr_nav_move` (13), `nav_stuck_update` after `nav.stuck_fails` windows of `nav.stuck_window_s` with < `nav.stuck_progress_tiles` progress (`evt_scratch`) | `owner` (string given to `nav_stuck_create`), `tile_x`, `tile_y`, `map_id` | actor AI: give up / pick another goal (Step 15/21), debug |
| `actor_spawned` | `scr_actor` (15), `actor_create` (`evt_scratch`) | `aid`, `kind` (name), `def_id`, `map_id` | spawners / sim registries (Steps 21, 45), quests (Step 39) |
| `actor_died` | `scr_actor` (15), `actor_kill` (`evt_scratch`) | `aid`, `kind`, `def_id`, `map_id`, `pos_x`, `pos_y` | loot (32), corpses (25), quests, chronicle; dev log line (`scr_actor_dev`). Step 19: kill XP / credit use `actor_killed` instead |
| `footstep` | `scr_player` (16), the hero's rig `footstep` animation event (reused payload) | `actor_id`, `surface` (terrain `t_foot`, else "default"), `pos_x`, `pos_y` (feet anchor) | footstep audio (78), noise / AI hearing (21); `footsteps on` logs it |
| `interact_done` | `scr_interact` (16), a verb completed (reused payload) | `interactable_id`, `verb_id`, `actor_id` | quests (39), loot (32), chronicle |
| `ui_feedback` | `scr_ui` (17), on focus move / accept / back / error (disabled widget, refused drop) | `kind` ("focus", "accept", "back", "error"); scratch payload, synchronous | UI sounds (Step 78) |
| `xp_gained` | `scr_stats_prog` (18), `stats_add_xp` after any level-ups (`evt_scratch`) | `actor_id`, `amount`, `source`, `level`, `xp` | HUD feed (17), spell XP share (24), chronicle |
| `level_up` | `scr_stats_prog` (18), each level gained (`evt_scratch`) | `actor_id`, `level`, `attr_points`, `skill_points`, `title_id` ("" none), `spell_tier` | HUD toast / ring (17), skill tree (24), chronicle, achievements (77) |
| `attr_changed` | `scr_stats_prog` (18), commit / dev set / respec, per attribute (`evt_scratch`) | `actor_id`, `attr`, `value` (invested), `delta` | legion capacity (25), UI |
| `attr_milestone` | `scr_stats_prog` (18), each milestone or perk newly reached (`evt_scratch`) | `actor_id`, `attr`, `k`, `perk_id` ("" none) | HUD message (17), achievements (77) |
| `actor_damaged` | `scr_combat` (19), `combat_deal` after every applied hit / DoT tick (reused payload) | `target_id`, `attacker_id` (-1 environment), `owner_id`, `amount` (hp removed), `absorbed`, `type`, `crit`, `immune`, `killed`, `dot`, `source_id`, `pos_x`, `pos_y` | AI aggro (21), legion (25), quests, chronicle |
| `actor_killed` | `scr_combat` (19), after actor_kill + corpse + loot hook + XP (reused payload; `credit` / `contributors` structs reused too) | `victim_id`, `def_id`, `level`, `pos_x`, `pos_y`, `map_id`, `credit` {kind, actor_id, owner_id, source_id}, `contributors` [4 × {actor_id, kind, owner_id, damage, share}], `contributor_n` | corpses (24), loot (32), quests (39), reputation / crime (52), chronicle; dev log line (`scr_combat_dev`) |
| `status_applied` | `scr_combat_status` (19), `combat_status_apply` (reused payload) | `actor_id`, `status`, `stacks`, `duration` (remaining s), `source_id` | HUD, AI (21), audio (78) |
| `status_ended` | `scr_combat_status` (19), expiry / removal / emptied shield (not on death) | `actor_id`, `status`, `reason` (expired \| removed \| absorbed) | HUD, AI (21) |
| `noise_made` | `scr_combat` (19), hits 160 px, impacts 120 px, deaths 240 px (reused payload) | `pos_x`, `pos_y`, `radius`, `source_id` | AI hearing (21, `ai__on_noise`) |
| `monster_aggro` | `scr_ai` (21), `ai_engage` (reused payload) | `actor_id`, `target_id` | music / quests (later) |
| `zone_kill` | `scr_spawn` (21), `spawn__on_killed` (reused payload) | `zone_id`, `def_id` | ecology (59), quests |
| `monster_flee` | `scr_ai` (21), `ai__flee` (reused payload) | `actor_id` | chronicle (later) |

## Animation events (not bus events)
Rig clip events go to the **player's** `on_event(name, frame, ev)` callback (`scr_anim_rig`, Step 14), not to the bus: they are per character and very frequent. The owner (actor, Step 15) re-emits on the bus what other systems need.
| Name | Clips | Extra fields | Intended consumer |
|---|---|---|---|
| `footstep` | `walk` (f0 r, f3 l), `shackled_walk` (f0 r, f2 l) | `foot` ("l" \| "r") | footstep audio (Step 78), dust / noise (Step 21) |
| `cast_release` | `cast` (f2) | — | spell spawn at anchor `cast_origin` (Step 22) |
| `hit` | `attack_melee*` (f2), `gather_swing` (f2) | — (from `hit_frames`) | melee hit test (Step 19: `combat_swing_event`, forwarded by the hero / `combat__on_frame_event`), gathering (Step 66) |
| `dialogue_started` | `scr_dlg_runtime` (38) | `npc`, `set` | quests (39) |
| `dialogue_ended` | `scr_dlg_runtime` (38) | `npc`, `node` | quests (39) |
| `dialogue_choice` | `scr_dlg_runtime` (38) | `node`, `choice` | quests (39) |
| `bark_shown` | `scr_dlg_barks` (38) | `npc`, `id` | audio (78) |
| `flag_changed` (adds `scope`) | `scr_story_flags` (37, 38) | `key`, `old`, `new`, `scope` | quests (39) |

## Step 39 (quests)
`quest_started` {id}, `quest_updated` {id, objective, count}, `quest_stage` {id, stage}, `quest_completed` {id, outcome}, `quest_failed` {id, reason}, `quest_abandoned` {id}, `quest_signal` {quest, name, value}; `ui_screen_opened` / `ui_screen_closed` {screen} (`scr_ui`). `raise_succeeded` gained `tier`. Details: quests.md.

Test-only events (not part of the game): `selftest_evt_*`, `dev_bench_evt`, `dev_bench_none`.

## Step 22 (spells)
`spell_cast_started`, `spell_cast_completed`, `spell_cast_interrupted`, `spell_learned`, `spell_level_up`, `spell_mastery`: `{actor_id, spell_id, level, reason}` (scratch). `actor_killed` gained `spell_id`. Details: spells.md.

## Step 25 (legion)
`legion_summoned`, `legion_stored`, `minion_died`, `legion_command`, `legion_capacity_changed` (part A); part B: `legion_level_up` {entry_id, level, gained}, `legion_evolved` {entry_id, from_def, to_def, stage}, `legion_released` {entry_id, souls, dismantled}. `legion_capacity_changed` now also fires when the used capacity changes. Details: legion.md §7.

## Step 26 (skill tree)
`skill_node_changed` {id, rank} (one per changed node per commit), `tree_recomputed` {n}, `tree_respec` {points, souls, count}; consumes `level_up`. Payloads are scratch (valid during dispatch). Details: skill_tree.md.

## Step 29 (death, shrines, rules, Taint)
`hero_died` {map_id, pos_x, pos_y, gold_lost, remains_id, deaths, fracture, run_over}, `hero_respawned` {shrine_id, map_id, pos_x, pos_y}, `remains_created` {id, map_id, pos_x, pos_y, gold, expires_at}, `remains_retrieved` {id, gold}, `remains_expired` {id, reason expired | forfeit, gold}, `shrine_activated` {id, name, map_id, pos_x, pos_y, region, first}, `shrine_rested` {hours, minutes, shrine_id}, `soul_fracture` {count, max}, `hardcore_run_ended` {deaths, fractures}, `rules_changed` {key, value}, `taint_changed` {value, reason} (whole-number steps only), `taint_band_changed` {old, new_band, band_id, value}, `disguise_changed` {active, strength} -> 13 new events. Consumes `actor_died`, `spell_cast_completed`, `legion_summoned`, `load_finished`, `save_new_game_started`. Scratch payloads. Details: death_and_rules.md.

## Step 31 (inventory)
`inv_changed` {container, slots}, `equip_changed` {slot, old_def, new_def}, `item_used` {def_id, ok}, `item_dropped` {def_id, count, map_id, pos_x, pos_y}; consumes `actor_damaged` (durability). Details: inventory.md.

## Step 33 (gear)
`proc_triggered` {item, effect} (reused payload); consumes `actor_damaged`, `actor_killed`, `spell_cast_started`, `raise_succeeded`. Details: gear.md.

## Step 34 (crafting)
`item_crafted` {recipe, outputs, quality, actor}, `recipe_learned` {recipe}, `skill_level_up` {skill, level, hero, actor_id}, `item_salvaged` {def_id, outputs}, `item_repaired` {def_id, units, dur}. Details: crafting.md.

## Step 37 (cutscenes)
`cutscene_started` {id}, `cutscene_checkpoint` {id, cp}, `cutscene_ended` {id, skipped, aborted}, `cutscene_retry` {id} (Step 41), `flag_changed` {key, old, new}, `cut_sfx` / `cut_music` {name}, `cut_quest_requested` {quest}; consumes `actor_died`, `map_leaving`, `save_new_game_started`, `save_failed`. Details: cutscenes.md.

## Step 35 (shops)
`currency_changed` {delta, total, reason}, `shop_opened` {shop}, `shop_restocked` {shop, index}, `shop_transaction` {seq, day, shop, town, region, def, qty, unit_price, side}. Details: shops.md.

## Step 40 (prologue)
`prologue_beat_done` {beat}, `pelt_hit` {thrower, damage}, `grudge_added` {id}; consumes `cutscene_ended`, `save_new_game_started`. Details: prologue.md.

## Step 42
`boss_defeated` {id} (`scr_story_greymoor`, when the Barrow Warden dies).

## Step 43 (towns)
`town_tier_changed` {town_id, old_tier, new_tier, points}; `town_plot_changed` {town_id, plot_id, old_state, new_state}.
`bld_gen_add` / `bld_gen_remove` also emit `structure_placed` / `structure_removed`.

## Step 44 (NPCs)
- `npc_created {npc_id, town_id, tier}` — scr_npc, when a record is added.
- `npc_removed {npc_id, reason}` — scr_npc, reason "killed".

## Step 45 (simulation LOD)
- `sim_agent_materialised {id}` — scr_sim, an agent got an Actor (reused payload).
- `sim_agent_dematerialised {id}` — scr_sim, an agent's Actor was removed (reused payload).
- `sim_fight_resolved {sides, winner, casualties [{id, killer_id, side}], [cause]}` — scr_sim_fight, once per abstract fight (`cause` from `sim_fight_group`, Step 50: "ambush").
- `sim_catchup_started {minutes, reason}`, `sim_catchup_finished {minutes, hash}` — scr_sim_catchup (reused payloads).
- `chron_entry_added {entry_id, type, town_id}` — scr_chron (reused payload).
- `actor_died` and `actor_killed` carry `abstract` (false for real deaths, true for off-screen ones: no actor exists).

## NPC life (Step 46)
- `workplace_staffed {town_id, plot_id (work tile key), npc_id, staffed}`: a work place is taken or left.
- `npc_need_critical {npc_id, need}`: a need fell below `needs.critical`.

## NPC goals (Step 47)
- `npc_goal_changed {npc_id, old, new, reason}` — scr_npc_goal.
- `npc_plan_failed {npc_id, goal, reason}` — scr_npc_goal ("no plan", "unreachable").
- `escort_arrived {escortee_id, destination (town id), alive}` and `escort_failed {escortee_id, cause}` — scr_ai_action.
- `party_formed {party_id, members [npc id]}` and `party_disbanded {party_id, reason}` — scr_npc_party.
- `npc_retreated {npc_id}` — scr_ai_trip (health under the retreat line after a trip).

## NPC lifecycle (Step 48)

| Event | Payload | Emitter |
|---|---|---|
| `npc_died` | npc_id, town_id, npc_tier, cause, killer_id, abstract, pos, guild_member | `scr_npc_death` |
| `npc_level_up` | npc_id, level | `scr_npc_prog` |
| `town_vacancy_opened` | town_id, slot_id, due_min, cause | `scr_town_life` |
| `npc_replaced` | town_id, slot_id, npc_id, source | `scr_town_life` |
| `npc_immigration_surge` | town_id | `scr_town_life` |
| `town_collapsing` | town_id | `scr_town_life` |

## Memory, gossip and the Chronicle (Step 49)

| Event | Payload | Emitter |
|---|---|---|
| `chron_entry_added` | entry_id, type, town_id | `scr_chron` (`chron_add`; reused payload) |
| `rumour_heard` | rumour_id, town_id | `scr_chron` (`rumour_hear`; reused payload) |
| `npc_reacted` | npc_id, reaction (flee / fight / report / hide / forgive), event_type, subject_id, town_id | `scr_memory` (reused payload) |
| `npc_report_filed` | npc_id, town_id, event_type, subject_id, confidence | `scr_memory` (informational; the law collects its own witnesses, Step 52) |

Consumed by Step 49: `npc_died` (family_died memories, then the dead forget), `npc_created` / `npc_replaced` (relationship graph
rebuilds), `npc_level_up` (milestone memories for family and friends), `town_tier_changed` and `town_collapsing` (Chronicle lines),
`actor_killed` (townspeople who see the hero kill a monster remember `help_in_fight`), `sim_fight_resolved` (winning NPCs grow closer).

## Economy (Step 50)

| Event | Payload | Emitter |
|---|---|---|
| `econ_day_summary` | town_id, trade_score (7-day average 0..100), shortages [good ids], trade_value (crowns of the day, Step 51's tax base) | `scr_econ_sim` (once per town per day; reused payload) |
| `econ_shortage_started` / `econ_shortage_ended` | town_id, good | `scr_econ_sim` (stock below / back above its minimum) |
| `econ_price_crash` | town_id, good, mult (price now / 3 days ago <= 0.75) | `scr_econ_sim` |
| `econ_caravan_departed` / `econ_caravan_arrived` | caravan_id, from, to | `scr_econ_caravan` (leaves home / reaches its destination) |
| `econ_caravan_ambushed` | caravan_id, pos [px, py], outcome delivered\|partial\|destroyed\|looted, cargo_lost (crowns) | `scr_econ_caravan` (looted = the hero's loot verb) |
| `econ_request_posted` | town_id, good, qty, reward (crowns for all), deadline (day) | `scr_econ_trade` |
| `econ_request_fulfilled` | town_id, good, qty, reward, by caravan\|hero, done | `scr_econ_trade` (every delivery; done = closed) |

Consumed: `shop_transaction` (hero sales add stock, purchases and buybacks take it, sales fill requests), `currency_changed`
(ledger; reason `econ_request` is a transfer), `npc_died` (caravan crew). `sim_fight_resolved` now may carry `cause`
("ambush" from caravans; Step 48 uses it).

## Prosperity (Step 51)
| Event | Payload | Emitted by |
|---|---|---|
| `town_tier_changed` | town_id, old_tier, new_tier, points | `scr_town` (`town_apply_tier`, once per change; Step 43's preview too) |
| `town_prosperity_changed` | town_id, points, trend (7-day mean a day) | `scr_town_pros` (daily) |
| `town_construction_started` / `town_construction_finished` | town_id, plot_id | `scr_town_build` |
| `town_guard_recruited` / `town_guard_deserted` | town_id, npc_id | `scr_town_guards` |
| `town_decline_started` / `town_decline_ended` | town_id | `scr_town_build` (7-day trend under -1.5; ends above -1.0) |

Consumed: `econ_day_summary`, `econ_request_fulfilled` (done), `npc_died`, `quest_completed`, `town_collapsing`.

## Law (Step 52, part A)
| Event | Payload | Emitted by |
|---|---|---|
| `crime_committed` | type, perp (0 = hero), victim, town_id, pos_x, pos_y | `scr_law_crime` (`crime_commit`, once the culture enforces it) |
| `crime_witnessed` | type, town_id, count, guard (a guard saw it) | `scr_law_crime` |
| `crime_reported` | type, town_id, cid, amount | `scr_law_crime` (the law registers the case: bounty and heat change) |
| `npc_reported` | npc_id, town_id, type | `scr_law_crime` (a civilian report was filed) |
| `bounty_changed` | town_id, bounty, heat | `scr_law` / `scr_law_crime` / `scr_law_guard` |
| `guard_alert` | town_id, level (0 none, 1 warn, 2 arrest, 3 attack) | `scr_law_guard` (stage change) |
| `guard_warn_cleared` | town_id | `scr_law_guard` (the hero left before the countdown ended) |
| `arrested` | town_id, bounty, how | `scr_law_guard` (`crime_arrest`) |
| `jailed` | town_id, days, bounty | `scr_law_guard` (`crime_jail_serve`) |
| `released` | town_id, how fine / served / escaped | `scr_law_guard` |
| `rep_changed` | scope faction / town, id, old, value | `scr_law` (whole-number change of a standing or of a town reputation through deeds) |
| `infamy_changed` | old, value, tier, tier_old | `scr_law` |

| `caution_paid` | town_id, type, fine | `scr_law_crime` (a first offence settled with a fine to the treasury) |
| `concealment_changed` | state (0 hidden, 1 suspicious, 2 alerted, 3 exposed) | `scr_law_seen` |
| `hunters_sent` / `hunters_arrived` | party_id, town_id, members / party_id, hostile | `scr_law_hunt` |

Consumed: `npc_died` (a dead witness report is dropped), `actor_damaged` (the hero strikes a townsperson: assault; a guard: attack stage), `sim_catchup_finished` (the jail term ends).
Part B also consumes `spell_cast_completed`, `raise_performed` (suspicion bursts) and `equip_changed` (hood disguise sources); minions in town are read from `legion_active_count()` each tick.


## Threats and raids (Step 53, part A)
| Event | Payload | Emitted by |
|---|---|---|
| `raid_warned` | raid_id, town_id, eta_min (game minutes left) | `scr_raid` (scouts sight the raid 6-12 h before; the town flag `under_raid` is set) |
| `raid_started` | raid_id, town_id | `scr_raid` (the raiders reached the gate: the siege begins) |
| `raid_resolved` | raid_id, town_id, outcome (repelled / narrow / contested / sacked / called_off), casualties {raiders, defenders, civilians}, damage {plots, burnt, ruined, loot} | `scr_raid_resolve` |
| `town_alarm_changed` | town_id, active | `scr_raid` (on at the alarm bell, off at the all-clear) |

| `fire_ignited` | kind (structure / tile), id, pos [tx, ty], source, igniter_id (-1 none) | `scr_fire` |
| `fire_extinguished` | id (rain, buckets, console; not a fire that burnt out) | `scr_fire` |
| `town_fire_alarm` | town_id, active | `scr_fire_world` |
| `director_event_started` / `director_event_ended` | event_id, type (the handler id) | `scr_raid_director` |

Consumed (Part B): `actor_died` (raiders' bodies), `actor_killed` (the hero's credit), `npc_died` (defenders during a detailed siege), `actor_damaged` (the hero hitting defenders).
Consumed: `zone_kill` (lowers monster pressure), `econ_caravan_ambushed` (stolen cargo goes to the nearest bandit source). Part B adds `director_event_started` / `director_event_ended {event_id, type}`
and consumes `town_tier_changed`, `npc_died`, `actor_died`, `sim_agent_materialised`, `sim_agent_dematerialised`, `sim_fight_resolved`, `clock_day_changed`, `clock_hour_changed`.

## Step 55 (killing, grudges, the fallen)
| Event | Payload | Emitter |
|---|---|---|
| `npc_murdered` | npc_id, killer_id, witnessed, town_id | `scr_npc_fallout` |
| `massacre_recorded` | town_id, victims | `scr_npc_fallout` |
| `town_fear_changed` | town_id, fear | `scr_npc_fallout` |
| `avenger_created` | npc_id, target | `scr_npc_avenger` |
| `fallen_raised` | entry_id, npc_id, tier | `scr_npc_fallen` |
| `grudge_updated` | id, status | `scr_story_grudge` |

Consumed: `npc_died` (priority 10, before Step 49 forgets the dead), `actor_damaged`, `actor_died`, `infamy_changed`, `raise_succeeded`, `save_new_game_started`.

## Step 56 (Adventurers' Guild, part A)
| Event | Payload | Emitter |
|---|---|---|
| `guild_registered` | alias, hall, fee, reinstated | `scr_guild` (`guild_register`) |
| `guild_reinstated` | hall, fee | `scr_guild` (registration after an expulsion) |
| `guild_rank_up` | rank, old_rank, points | `scr_guild` (`guild_set_rank`: trials, dev) |
| `guild_quest_posted` | pid, quest, hall | `scr_guild_board` (board refresh) |
| `guild_quest_accepted` | pid, quest, inst, hall | `scr_guild_board` (board or trial) |
| `guild_quest_completed` | pid, quest, points, crowns, hall, early | `scr_guild_board` (turn-in desk, trial passed) |
| `guild_quest_failed` | pid, quest, points, reason | `scr_guild_board` (timeout / death / trial failed) |
| `guild_quest_abandoned` | pid, quest, points | `scr_guild_board` |
| `guild_suspicion_changed` | old, value, reason | `scr_guild_expose` |
| `guild_exposed` | reason, hall | `scr_guild_expose` (before `guild_expelled`) |
| `guild_expelled` | reason, heresy, vault_returned | `scr_guild_expose` |

Consumed: `quest_failed`, `quest_abandoned` (Step 39), `rep_changed` (52: Hated expels), `town_tier_changed`, `town_plot_changed` (43/51: halls rebuilt),
`spell_cast_completed` (22), `raise_performed` (24), `legion_summoned` (25), `npc_died`, `npc_created`, `npc_replaced`, `npc_level_up` (44/48).
Daily work is the Sim hook `guild_day` (order 800), not `clock_day_changed`. `npc_died.guild_member` is now real (`guild_npc_is_member`).
Not consumed: `disguise_changed`, `taint_band_changed` (the scans read Taint and disguise when they run), `actor_killed`, `crime_witnessed`
(the guild's own witness scan runs on the necromancy events above).

Part B adds `guild_training` {hall, seconds} (`scr_guild_halls`, a paid session started) and consumes `actor_spawned` (staff Talk
prompts), `dialogue_ended` (a screen queued by `open_guild`), `map_entered` / `map_leaving` (the Great Hall's staff, training ends).

### Step 57 part A (dynamic quests, `scr_quest_post`)
| Event | Payload | Emitter |
|---|---|---|
| `guild_quest_posted` | pid, quest, hall, + `gen` (template id), `town` (payer) for generated postings | `scr_quest_gen` (Step 56's event) |
| `guild_posting_expired` | pid, quest, hall, gen, town, needed | `scr_quest_post` (final expiry, unanswered) |
| `guild_posting_failed` | pid, quest, hall, gen, town, needed | `scr_quest_post` (the taker failed at the deadline) |
| `guild_posting_cancelled` | pid, quest, hall, gen, town, why | `scr_quest_post` (target gone, hall closed, town collapsing) |
| `guild_target_done` | pid | `scr_quest_post` (a defend posting's raid repelled with the hero there; the quest's `event` objective) |
`guild_quest_completed` gains `gen`; `econ_caravan_arrived` (Step 50) gains `escorted` (escort postings).
Consumed: `raid_warned`, `raid_resolved`, `econ_caravan_departed`, `econ_caravan_ambushed`, `econ_request_posted`,
`econ_request_fulfilled`, `econ_shortage_started`, `npc_died`, `town_collapsing`; `sim_catchup_finished` (console `questsim` report).
