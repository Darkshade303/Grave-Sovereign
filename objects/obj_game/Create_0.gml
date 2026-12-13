/// obj_game — Create
/// The one persistent controller: composition root for all systems, top-level state machine, boot splash.

// ---------- Single-instance guard ----------
if (instance_number(obj_game) > 1) {
    is_duplicate = true;
    show_debug_message("obj_game: duplicate instance destroyed");   // log_* may not exist yet for a duplicate
    instance_destroy();
    exit;
}
is_duplicate = false;

// ---------- Core services (Step 02) ----------
// Init order matters (docs/systems/core.md). Modules never read balance.json themselves:
// this composition root reads the tunables and passes them in.
util_init();
log_init(500);
dev_prof_init();         // Step 04: profiler + leak counters first, so every later create is counted
data_init();
data_balance_load();
log_set_ring_size(data_bal("core.log.ring_size", 500));
rng_init(data_bal("rng.master_seed", 12345));   // pre-game default; Step 06 re-seeds from each game's world_seed
evt_init();
sched_init(data_bal("core.sched.budget_ms", 1.5), data_bal("core.sched.catchup_cap", 100));
data_text_init("en");
log_info("boot", T("debug.boot.line", {
    seed: string(global.rng_master_seed),
    build: GM_build_type + (DEBUG ? " (DEBUG)" : " (release)"),
    save_dir: game_save_id
}));

// ---------- Input, render, camera (Step 03) ----------
// Order: input (render reads the fullscreen action) -> render (owns the layout and the y-sort queue) -> camera.
input_init();
render_init(data_bal("render.rq_capacity", 4096), data_bal("render.rq_margin", 160));
cam_init(data_bal("camera.follow_k", 10), data_bal("camera.shake_decay", 1.5), data_bal("camera.shake_max_px", 6));

// ---------- Dev tools (Step 04) ----------
// The command registry exists in every build (systems register their commands from their own init); the console
// panel, the F3 overlay, the selftests and autoexec exist in DEBUG only. Failures never block startup.
con_init();
con_register_builtins();

// ---------- Art / asset runtime (Step 05) ----------
// After con_init (it registers `reload art`, `art *`) and render_init (placeholder sprite). Preload groups load
// here synchronously; lazy groups load later through the job queue (docs/systems/art.md).
asset_init(data_bal("art.max_resident_mib", 256), data_bal("art.load_ms", 4), data_bal("art.unload_after_min", 10));

// ---------- Layered rigs (Step 14) ----------
// After asset_init: compiles every rig in art/index.json "rigs" against the loaded manifests and recompiles on
// `reload art` (event asset_reloaded). The ANIM_TEST viewer registers `animtest`.
anim_init();
dev_animtest_init();

// ---------- Tile map + chunk renderer (Step 08) ----------
// After asset_init (the tile-def registry reads the art manifests) and before save_init (world_delta reads the
// journal). Registers the chunk render passes (they draw nothing until a map is active) and the map commands.
map_init(data_bal("chunk.bakes_per_frame", 2), data_bal("chunk.bake_ms", 3), data_bal("chunk.cache_surfaces", 64));

// ---------- Structures (Step 09) ----------
// After map_init (piece / floor ids come from the tile-def registry): structures.json, render passes, bld / door
// commands. Its save module is registered right after save_init below.
bld_init();

// ---------- World clock (Step 12) ----------
// After the scheduler (its game clock follows the clock) and before save_init (the `clock` save module and new games
// call clock_import). Calendar, dawn / dusk, pause policy and warp budget come from balance `time.*`.
clock_init(data_bal("time", {}));

// ---------- Save / load (Step 06) ----------
// After con_init (save commands) and every system that owns persistent state (core rng/sched/ids). Later steps
// register their own modules from their own init (docs/systems/save.md). State hooks are set below.
save_init(data_bal("save.autosave_interval_s", 300), data_bal("save.budget_ms", 50));
bld_register_save();         // Step 09: `structures` module (loads after world_delta, which carries the placements)

// ---------- World runtime (Step 11) ----------
// After save_init (it registers world_fog / maps, the terrain_id + location header providers and the load / save
// refusals) and bld (generated structures). Only state + commands here: the world file loads in LOADING
// (world_job_boot), time-sliced, then the boot goes to WORLD_DEMO (MAP_DEMO with a banner if the load failed).
world_init({
    stream_radius: data_bal("world.stream_radius", 3), loads_per_frame: data_bal("world.loads_per_frame", 2),
    load_ms: data_bal("world.load_ms", 1.5), region_hysteresis: data_bal("world.region_hysteresis", 4),
    track_hz: data_bal("world.track_hz", 4), fade_s: data_bal("world.fade_s", 0.25), load_budget_s: data_bal("world.load_budget_s", 2),
    discover_radius: data_bal("world.discover_radius", 1), warm_radius: data_bal("world.warm_radius", 2)
});

// ---------- Towns (Step 43) ----------
// After map_init + bld_init (piece ids), save_init (module `towns`) and world_init. The towns are compiled in LOADING.
town_init();
town_dev_init();

// ---------- Weather + lighting (Step 12) ----------
// After world_init (region tracking), map_init (season resolver) and bld_init (structure lights), and after the clock
// (light curves read dawn / dusk). Commands: time, timescale, season, weather, light (scr_time_dev).
weather_init(data_bal("weather", {}));
light_init();
time_dev_init();

// ---------- Navigation (Step 13) ----------
// After world_init (maps, portals, the chunk graph in world_meta), map_init (cost bytes, versions) and bld_init (doors
// feed the obstacle overlay). Commands: path, nav * (scr_nav_dev). Budget: balance nav.* (≤ 1 ms avg, 1.5 ms cap).
nav_init(data_bal("nav", {}));

// ---------- Actors (Step 15) ----------
// After anim_init (rigs), asset_init (art groups), nav_init (nav_move), world_init (current map) and save_init (the
// `actors` module, after `maps`). Defs: actor_defs.json + factions.json; budget: balance actors.* (docs/systems/actors.md).
ai_register_brains();       // Step 21: the `monster` brain
legion_register_brains();
combat_register_brains();   // Step 19: dummy brains before the defs compile (combat_striker, combat_shooter)
npc_register_brains();     // Step 44: before the defs compile
actor_init(data_bal("actors", {}));
actor_dev_init();
dev_bestiary_init();     // Step 20: console `bestiary`

// ---------- Stats, attributes, progression (Step 18) ----------
// After actor_init (replaces its stats hook: every actor gets a stats record) and save_init (module `stats`, after
// `actors`). Data: balance stats.* / progression.*, attributes.json, titles.json (docs/systems/stats.md).
stats_init();
stats_dev_init();

// ---------- Combat core (Step 19) ----------
// After actor_init (defs, combat hook), stats_init (damage through stats_damage, kill XP) and save_init (module `combat`,
// after `stats`). Data: attacks / statuses / projectiles / vfx .json, balance combat.* (docs/systems/combat.md).
combat_init(data_bal("combat", {}));
combat_dev_init();
ai_init(data_bal("ai", {}));   // Step 21: after combat_init (listens to noise_made / actor_killed)
ai_dev_init();
spawn_init(data_bal("spawn", {}));   // Step 21 B: zones, culling, save module `spawn`
spawn_dev_init();
econ_init();          // Step 35: crowns, haggle, save module `econ` (before hud_init)

// ---------- Player controller + interaction (Step 16) ----------
// After actor_init (the `hero` def, the stats hook), save_init (module `player`, after `actors`), bld_init (doors) and
// world_init (focus, maps). Tunables: balance player.*, camera.*, interact.* (docs/systems/player.md, interaction.md).
actor_interact_init(data_bal("interact", {}));
actor_player_init(data_bal("player", {}), data_bal("camera", {}));
actor_player_dev_init();

// ---------- UI kit, text engine, widgets (Step 17 part A) ----------
// After asset_init (the `ui` / `font` art sets preload), input_init (UI actions + contexts), render_init (GUI passes,
// scale events) and con_init (uidemo, uiscale, fonttest, toast). Theme: data/ui_theme.json (docs/systems/ui.md).
font_init();
ui_init();
// Step 17 part B: settings.json (window scale / fullscreen / GUI scale; applied now, the window size on LOADING
// frame 2), HUD (passes, region / save listeners), menus (state hooks below, save / load flow listeners).
ui_settings_init();
hud_init();
combat_ui_init();         // Step 19: HUD buff row = hero statuses, target frame = last-hit actor
// Step 22: spells (after combat_init, hud_init, save_init; module `spellbook`). Data: spells.json, balance spells.*.
spell_init(data_bal("spells", {}));
corpse_init(data_bal("corpses", {}));     // Step 24
legion_init();
tree_init(data_bal("tree", {}));     // Step 26: skill tree (after spell_init, legion_init; save module `skill_tree`)
npc_fallen_init();                 // Step 55: fallen.json, the Raise Fallen rite (tree system dominion_raise_fallen)
spell_ui_init();
spell_dev_init();
necro_dev_init();         // Step 24
tree_dev_init();          // Step 26
// Step 29: game rules (module `rules`), Taint + Disguise, Remains, Grave Shrines, the death flow. After hud_init, spell_init,
// legion_init, actor_interact_init, asset_init (art set `death`) and save_init; the rules first (the others read them).
data_rules_init();
stats_taint_init();
world_remains_init();
world_shrine_init();
// Step 36: travel locks, discovery (module `worldmap`, after `maps` and `shrines`) and the minimap. After world_shrine_init.
world_travel_init();
world_disc_init();
hud_minimap_init();
actor_death_init();
death_dev_init();
// Step 30: item definitions, affixes, rarities (after data_text_init, stats_init, asset_init) and the item console.
item_init();
item_dev_init();
gear_dev_init();         // Step 33: gearbudget, sets, proc test
// Step 31: backpack, equipment, stashes, item use, save module `inv` (after item_init, spell / legion / tree init).
inv_init();
inv_dev_init();
// Step 32: loot tables, world items, chests / breakables (after inv, combat, corpse init).
loot_tables_init();
loot_init();
loot_containers_init();
loot_dev_init();
// Step 34: life skills, recipes, stations and queues (after inv, loot tables, tree init; modules `skills`, `craft`).
stats_skill_init();
craft_init();
craft_world_init();
craft_dev_init();
// Step 35: shops and the trade log (after item, loot tables, inv, interaction, econ init; modules `shops`, `trade_log`).
shop_init();
shop_dev_init();
// Step 37: flags, expressions, markers, cutscene engine (after hud, death, inv, ui and world init; modules `flags`, `cutscene`).
story_init();
story_expr_init();
story_effects_init();   // Step 38: the effect registry (cutscenes, dialogue, quests)
story_greymoor_words();             // Step 42: quest words, before quest_init validates the quest files
world_markers_init();
cut_init();
cut_dev_init();
dlg_init();           // Step 38: dialogue sets, Talk verb, box, barks (after cut_init, shop_init, ui_init)
dlg_dev_init();
// Step 39: quests (after dlg_init, hud_minimap_init, inv / craft init; save module `quest`), journal, tracker, markers.
quest_init();
quest_ui_init();
town_ui_markers_init();   // Step 56 follow-up: service buildings on the minimap / world map (after quest_ui_init)
quest_dev_init();
// Step 40: Grudge List (module `grudge`), pelting, Prologue I (after cut_init, dlg_init, combat_init, actor_interact_init).
story_grudge_init();
story_pelt_init();
story_gauntlet_init();          // Step 41
story_raid_init();
story_tutorial_init();
story_prologue_init();
story_prologue_dev_init();
story_greymoor_init();            // Step 42: Greymoor places, NPCs, bosses
npc_init();                       // Step 44: townspeople (save module `npcs`)
sim_init();                       // Step 45: Sim LOD manager (save module `sim`)
npc_presence_init();
npc_life_init();                  // Step 46: needs and schedules
npc_plan_init();                  // Step 47: actions and planner
npc_goal_init();                  // Step 47: goals
ai_action_init();                 // Step 47: plan actions in the Sim
ai_trip_init();                   // Step 47 B: hunting zones and risk
ai_npc_init();                    // Step 47 B2: people fighting on screen
npc_party_init();                 // Step 47 B: parties (save module)
spawn_sim_register();              // Step 45 B: zone monsters are Sim agents
chron_init();                      // Step 45 B: save module `chronicle`
npc_prog_init();                   // Step 48: experience and gear
town_life_init();                  // Step 48: vacancies, morale (save module `town_life`)
npc_death_init();                  // Step 48: death pipeline
mem_init();                        // Step 49: memories, relationships (save module `npc_memory`)
gossip_init();                     // Step 49: gossip, carriers, notice boards (Sim hooks, order 200)
econ_sim_init();                   // Step 50: stockpiles, prices, events, ledger; part B caravans, routes, requests (module `economy` v2, Sim hooks order 300)
town_pros_init();                  // Step 51: prosperity model, construction, guards (save module `prosperity`, Sim hooks order 400 / 410)
crime_init();                      // Step 52: law, crime, standings, jail (save module `law`, Sim hook order 500)
raid_init();                       // Step 53: threat sources, raids, defence, abstract siege (save module `threats`, Sim hooks order 600)
fire_init();                       // Step 54: fire simulation (save module `fire`, Sim hooks 610 / 700)
fire_world_init();                 // Step 54: flames, thrown fire items
npc_dev_init();
mem_dev_init();                    // Step 49: `npc mem`, `rep`, `gossip`, `chron`, `rumours`
crime_dev_init();                  // Step 52: `crime`, `bounty`, `heat`, `rep add`, `infamy`, `jail`, `evidence`, `hunters`, `law`
npc_fallout_init();                // Step 55: consequences of a murder, town fear (saved in module `grudge`)
npc_avenger_init();                // Step 55: avengers
npc_fallout_dev_init();            // Step 55: `grudge add|set|lead`, `avengers`, `fear`, `raise fallen`
guild_init();                      // Step 56: Adventurers' Guild (save module `guild`, Sim hook order 800)
guild_dev_init();                  // Step 56: `guild ...` console
quest_gen_dev_init();              // Step 57: `questgen`, `quest post`, `questsim`, `raid warn`, `quest npc`
raid_dev_init();                   // Step 53: `raid`, `raid list|resolve|log|auto`, `threat list`
    fire_dev_init();                // Step 54 console and overlay
econ_dev_init();                   // Step 50: `econ ...`, `caravan ...` console, `econ inspect`
town_pros_dev_init();              // Step 51: `town info|mod|build|finish|tick`, `guards`
npc_life_dev_init();
npc_goal_dev_init();
npc_party_dev_init();
npc_prog_dev_init();               // Step 48
ai_arena_init();                  // Step 47 B2: `npc arena`
sim_dev_init();
sim_inspect_init();
dev_playlog_init();
ui_menu_init();
ui_title_init();         // main menu title screen (painted key art)
ui_demo_init();
ui_character_init();     // Step 18: Character screen (C)
ui_legion_init();        // Step 25 part B: Legion screen (L)
ui_tree_init();          // Step 26: skill tree screen (K)
ui_book_init();          // Step 27: Skill Book screen (B)
ui_inv_init();           // Step 31: Inventory + Equipment screen (I)
ui_worldmap_init();      // Step 36: world map screen (M)
worldmap_dev_init();     // Step 36: console
spell_book_dev_init();   // Step 27: console
dev_overlay_init();
selftest_init();
if (DEBUG) {
    selftest_register_core();
    selftest_register_input_render();
    selftest_register_dev();
    selftest_register_asset();
    selftest_register_save();
    selftest_register_map();
    selftest_register_bld();
    selftest_register_town();    // Step 43
    selftest_register_npc();     // Step 44
    selftest_register_sim();     // Step 45
    selftest_register_sim_b();
    selftest_register_npc_life(); // Step 46
    selftest_register_npcai();    // Step 47
    selftest_register_npcparty(); // Step 47 B
    selftest_register_npcfight(); // Step 47 B2
    selftest_register_npcprog();  // Step 48
    selftest_register_memory();   // Step 49
    selftest_register_econ();     // Step 50 A
    selftest_register_prosperity(); // Step 51
    selftest_register_law();        // Step 52
    selftest_register_raid();       // Step 53
    selftest_register_fire();       // Step 54
    selftest_register_grudge();     // Step 55
    selftest_register_guild();      // Step 56
    selftest_register_questgen();   // Step 57
    selftest_register_world();   // Step 11 (the tests that need the loaded world run after the boot load)
    selftest_register_time();    // Step 12
    selftest_register_nav();     // Step 13
    selftest_register_anim();    // Step 14
    selftest_register_actor();   // Step 15
    selftest_register_player();  // Step 16
    selftest_register_ui();      // Step 17
    selftest_register_hud();     // Step 17 part B: HUD, settings, menus, character creation
    selftest_register_stats();   // Step 18: stats, progression, Character screen
    selftest_register_ai();      // Step 21
    selftest_register_spawn();   // Step 21 B
    selftest_register_combat();  // Step 19: formula, statuses, credit, shapes, projectiles, swings, save
    selftest_register_spell();   // Step 22
    selftest_register_necro();   // Step 24
    selftest_register_legion();  // Step 25
    selftest_register_tree();    // Step 26
    selftest_register_book();    // Step 27
    selftest_register_death();   // Step 29: rules, Taint, Disguise, Remains, shrines, death penalty
    selftest_register_items();   // Step 30
    selftest_register_inv();     // Step 31: containers, equipment, use, save, screen
    selftest_register_loot();    // Step 32: conditions, weights, pity, tables, cull, chest, save
    selftest_register_gear();    // Step 33: budget, coverage, scaling, sets, procs
    selftest_register_craft();   // Step 34: substitution, quality, skill XP, queue, cancel, repair / salvage
    selftest_register_shop();    // Step 35: prices, arbitrage, budget, restock, junk, save, migration
    selftest_register_worldmap();  // Step 36: discovery, threat colours, travel rules, save
    selftest_register_cut();       // Step 37: evaluator, scripts, skip equivalence, resume
    selftest_register_dlg();       // Step 38: dialogue, flags, barks
    selftest_register_quest();     // Step 39: objectives, branches, failure, save, templates, validator
    selftest_register_prologue();  // Step 40: scripts, flag graph, skip, pelt floor, modifiers, grudges
    selftest_register_greymoor();  // Step 42
    selftest_run();          // one PASS/FAIL line each + "SELFTEST: N passed, M failed (x s)"; dev/selftest_last.txt
    dev_bench_core();
    dev_bench_render();
    con_autoexec();          // dev/autoexec.txt, after every command is registered
}

// ---------- State machine ----------
state        = GameState.BOOT;
state_prev   = GameState.BOOT;
state_frames = 0;                 // Steps spent in the current state
state_next   = GameState.BOOT;    // Step 11: the state being entered, readable by exit hooks (WORLD_DEMO -> LOADING keeps the world)
loading_frames = 30;              // placeholder LOADING duration (~0.5 s); real loading arrives in later steps
ui_sim_paused = false;            // Step 18: a pauses_game screen (Character) holds the simulation while PLAYING
boot_decided = false;             // Step 17 part B: the boot LOADING chose menu / dev skip once

/// Hook run when a state is entered.
state_enter = function(_s) {
    log_info("game", "enter " + util_state_name(_s));
    clock_state_changed(_s);     // Step 12: pause policy (balance time.pause_states)
    // Step 11: the test scenes own the map system while they run: the world is set aside first (no-op when it is
    // not loaded or already suspended); PLAYING takes it back (Step 16: the hero follows the world's focus).
    if (_s == GameState.RENDER_TEST || _s == GameState.ART_TEST || _s == GameState.MAP_DEMO || _s == GameState.ANIM_TEST || _s == GameState.UI_DEMO) { if (world_loaded()) world_suspend(); }
    if (_s == GameState.RENDER_TEST) dev_rtest_start();
    if (_s == GameState.ART_TEST) dev_arttest_start();
    if (_s == GameState.MAP_DEMO) dev_mapdemo_start();
    if (_s == GameState.WORLD_DEMO) world_dev_start();
    if (_s == GameState.ANIM_TEST) dev_animtest_start();
    if (_s == GameState.UI_DEMO) ui_demo_start();     // Step 17
    if (_s == GameState.PLAYING && world_loaded()) world_resume();
    ui_menu_state_enter(_s);     // Step 17 part B: MENU -> main menu, PAUSED -> pause menu
};

/// Hook run when a state is left.
state_exit = function(_s) {
    log_info("game", "exit " + util_state_name(_s));
    if (_s == GameState.RENDER_TEST) dev_rtest_stop();
    if (_s == GameState.ART_TEST) dev_arttest_stop();
    if (_s == GameState.MAP_DEMO) dev_mapdemo_stop();
    if (_s == GameState.WORLD_DEMO) world_dev_stop(state_next);
    if (_s == GameState.ANIM_TEST) dev_animtest_stop();
    if (_s == GameState.UI_DEMO) ui_demo_stop();      // Step 17
    ui_menu_state_exit(_s);      // Step 17 part B: pops the main / pause menu and everything above it (queued)
};

/// Change state: exit hook, swap, reset the frame counter, enter hook.
state_change = function(_new) {
    if (_new == state) return;
    state_next   = _new;
    state_exit(state);
    state_prev   = state;
    state        = _new;
    state_frames = 0;
    state_enter(state);
};

// Step 06: the save system reads the state (saving allowed in PLAYING/PAUSED, playtime) and changes it for loads
// (LOADING during apply, MENU after a failed apply, back to PLAYING / the test scene afterwards).
save_set_state_hooks(function() { return state; }, state_change);

// Window size, letterbox and GUI scale are owned by scr_render since Step 03 (the Step 01 window_fit/gui_update
// helpers were removed). The first windowed size is applied on LOADING frame 2 (see Step), after the game has
// entered rm_game, so the runtime's own start-up window sizing cannot override it.

// ---------- Boot splash (GUI pass callback; hidden in the test scenes) ----------
splash_lines = [];
splash_timer = 0;                 // rebuild the strings at most 4x per second (every 15 Steps)

// Data line for the splash (the Step 01 boot probe was replaced by balance.json in Step 02).
datafiles_ok = data_balance_ok();
var _st_res = selftest_last();
selftest_line = (_st_res == undefined) ? "Selftests: not run (release build)"
    : T("debug.boot.selftests", [_st_res.passed, _st_res.failed]);

/// Rebuild the splash text (called from Step, never from Draw).
splash_build = function() {
    splash_lines = [
        GAME_TITLE + " boot OK",
        "GameMaker runtime " + GM_runtime_version + " | game version " + GM_version,
        "Build " + GM_build_type + " | DEBUG " + (DEBUG ? "true" : "false"),
        "Room " + room_get_name(room),
        "State " + util_state_name(state) + " (" + string(state_frames) + " frames)",
        "FPS " + string(fps) + " (real " + string(floor(fps_real)) + ") target " + string(game_get_speed(gamespeed_fps)),
        "Save dir " + game_save_id,
        "View " + string(VIEW_W) + "x" + string(VIEW_H)
            + " | Window " + string(render_window_w()) + "x" + string(render_window_h())
            + " | world scale " + string(render_scale()) + "x"
            + " | GUI scale " + string(render_gui_scale()) + ", logical " + string(render_gui_w()) + "x" + string(render_gui_h()),
        "data: balance.json " + (datafiles_ok ? "OK" : "MISSING"),
        selftest_line
    ];
};

/// Draws the splash (GUI pass). Registered once; a method of this instance, not a per-frame closure.
splash_draw = function() {
    if (state == GameState.RENDER_TEST || state == GameState.ART_TEST || state == GameState.MAP_DEMO || state == GameState.WORLD_DEMO || state == GameState.ANIM_TEST || state == GameState.UI_DEMO) return;
    if (state == GameState.PLAYING || state == GameState.PAUSED || state == GameState.MENU) return;     // Step 16 / 17: game screen, menu
    if (state == GameState.LOADING && world_job_active()) return;     // Step 11: the world load readout owns the screen
    var _font   = draw_get_font();
    var _col    = draw_get_colour();
    var _alpha  = draw_get_alpha();
    var _halign = draw_get_halign();
    var _valign = draw_get_valign();
    draw_set_font(-1);
    draw_set_colour(c_white);
    draw_set_alpha(1);
    draw_set_halign(fa_left);
    draw_set_valign(fa_top);
    var _n = array_length(splash_lines);
    for (var _i = 0; _i < _n; _i++) draw_text(8, 8 + _i * 16, splash_lines[_i]);
    draw_set_font(_font);
    draw_set_colour(_col);
    draw_set_alpha(_alpha);
    draw_set_halign(_halign);
    draw_set_valign(_valign);
};
render_register(RenderPass.GUI, "splash", splash_draw);

log_info("game", "obj_game created");
state_enter(state);
