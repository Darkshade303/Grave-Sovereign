/// obj_game — Step
/// Order: frame stats -> scheduler -> input -> console/overlay -> window/scale -> quicksave keys -> state logic ->
/// save timers -> camera -> mouse coordinates -> events -> queued saves/load -> log. Each system runs inside a dev_prof scope (F3 overlay, Step 04).

dev_frame_begin();
state_frames += 1;

// Core services (Step 02): real clock + timers + time-sliced jobs.
dev_prof_begin("sched");
sched_update();
dev_prof_end("sched");

// Step 12: world clock (advances the scheduler's game clock with it, fires clock events in order, runs time warps).
dev_prof_begin("clock");
clock_update();
dev_prof_end("clock");
sim_catchup_update(state == GameState.PAUSED);     // Step 45: skipped time, fast speeds (free in normal play)

// Step 05: art groups (game-minute clock, eviction, pending stats); lazy pages load inside sched_update's job queue.
dev_prof_begin("asset");
asset_update();
dev_prof_end("asset");

// Step 03: read devices first, then window size / fullscreen (F11) / pending windowed size.
dev_prof_begin("input");
input_update();
dev_prof_end("input");

// Step 04: console (backtick / F2) and debug overlay (F3); both ~0 cost while closed.
con_update();
dev_overlay_update();

// Step 17: UI screens (real time; runs while paused): mouse / navigation / text input / drag, layout, tooltips,
// toasts, then queued push / pop. Before the state logic so a screen consumes its input first.
dev_prof_begin("ui");
ui_update();
dev_prof_end("ui");

dev_prof_begin("window");
render_update_window();
dev_prof_end("window");

dev_prof_begin("state");

// Step 06: quicksave / quickload (system actions F5 / F9; queued, executed at the end of this Step).
// TODO(step-82): disabled in Ironman.
// Step 17 part B: not in MENU / LOADING either (the menu's Continue / Load boot the world first; F9 there would load
// a save without a world).
if (!ui_text_input_active() && state != GameState.MENU && state != GameState.LOADING) {     // Step 17: never while typing
    // Step 29: Ironman = autosave only (manual save and reload are off; full enforcement TODO(step-82))
    if (input_pressed("quicksave") && !data_rules_ironman()) save_quicksave();
    if (input_pressed("quickload") && !data_rules_ironman()) save_quickload();
}

// Top-level state machine
switch (state) {
    case GameState.BOOT:
        state_change(GameState.LOADING);
        break;

    case GameState.LOADING:
        // first LOADING only (Step 11: teleport warm-ups and save loads pass through LOADING too). Step 17 part B: the
        // window multiple comes from settings.json (0 = best fit); fullscreen was applied by ui_settings_init.
        if (state_frames == 2 && state_prev == GameState.BOOT && !window_get_fullscreen()) render_window_set_multiple(ui_settings_window_multiple());
        if (world_job_active()) {
            // Step 11: world load / teleport warm-up, time-sliced (12 ms per LOADING frame), then its result state.
            // Step 17 part B: a load chosen in the menu waits for the world, then is queued (the save system leaves
            // LOADING itself).
            if (world_job_step(12)) { var _rs = world_job_result_state(); if (!ui_menu_world_job_done(_rs)) state_change(_rs); }
        } else if (ui_menu_loading_check()) {
            // Step 17 part B: a menu load is queued / just failed (back to MENU)
        } else if (boot_decided) {
            // LOADING entered by a load / new game that needs no world job: nothing to wait for
            if (state_frames >= 2) state_change(save_game_active() ? GameState.PLAYING : GameState.MENU);
        } else if (state_frames >= loading_frames) {
            boot_decided = true;
            // Step 17 part B: DEV_SKIP_MENU (scr_config) or Shift held at boot, DEBUG builds only (one inverts the other)
            var _skip = DEBUG && (DEV_SKIP_MENU != keyboard_check(vk_shift));
            if (_skip) {
                // Step 06: reproducible dev sessions: the DEBUG boot starts a game from rng.master_seed (autoexec may
                // already have started or loaded one).
                if (!save_game_active()) save_new_game(data_bal("rng.master_seed", 12345), "normal", "normal", "dev boot: rng.master_seed");
                // Step 11: the DEBUG boot loads the world, then (Step 16) PLAYING with the hero; MAP_DEMO + banner if
                // it failed. WORLD_DEMO stays available with `world demo on`.
                if (!world_loaded() && world_error() == "") world_job_boot(GameState.PLAYING, GameState.MAP_DEMO);
                else state_change(world_loaded() ? GameState.PLAYING : GameState.MAP_DEMO);
            } else {
                state_change(GameState.MENU);   // Step 17 part B: New Game / Continue / Load start world_job_boot
            }
        }
        break;

    case GameState.RENDER_TEST:
        dev_rtest_update();
        break;

    case GameState.ART_TEST:
        dev_arttest_update();
        break;

    case GameState.MAP_DEMO:
        dev_mapdemo_update();
        break;

    case GameState.WORLD_DEMO:
        if (!world_loaded()) { state_change(GameState.MAP_DEMO); break; }
        world_dev_update();
        break;

    case GameState.ANIM_TEST:
        dev_animtest_update();
        break;

    case GameState.UI_DEMO:
        ui_demo_update();          // Step 17 (console `uidemo`)
        break;

    case GameState.PLAYING:
        // Step 18: Character screen (C toggles; its own screen closes it with C / Esc / B too)
        if (!ui_text_input_active() && input_pressed("character")) ui_character_toggle();
        if (!ui_text_input_active() && input_pressed("legion")) ui_legion_toggle();       // Step 25 part B
        if (!ui_text_input_active() && input_pressed("skill_tree")) ui_tree_toggle();      // Step 26
        if (!ui_text_input_active() && input_pressed("skill_book")) ui_book_toggle();       // Step 27
        if (!ui_text_input_active() && ui_top() == undefined) {                             // Step 27: hotbar loadouts F6-F8
            for (var _lo = 0; _lo < SPELL_LOADOUTS; _lo++) if (input_pressed("hotbar_loadout_" + string(_lo + 1))) ui_book_loadout_load(_lo);
        }
        if (!ui_text_input_active() && input_pressed("inventory")) ui_inv_toggle();         // Step 31
        if (!ui_text_input_active() && input_pressed("recipe_book")) ui_craft_toggle();    // Step 34
        if (!ui_text_input_active() && input_pressed("map")) ui_worldmap_toggle();         // Step 36
        if (!ui_text_input_active() && input_pressed("journal")) quest_ui_journal_toggle(); // Step 39
        tree_update();                                                                      // Step 26: effects follow the hero (re)spawning
        if (!ui_sim_paused && input_pressed("pause")) { state_change(GameState.PAUSED); break; }   // Step 17 part B: pushes the pause menu
        // Step 16: hero (spawn, world follow, input -> controller -> velocity / facing / roll, interaction), F1 help.
        // Step 18: not while a pauses_game screen (Character) is open: the simulation holds (see _act_tick below).
        dev_prof_begin("player");
        if (!ui_sim_paused && !dlg_world_paused()) actor_player_update();
        actor_player_ui_update(state);
        dev_prof_end("player");
        break;

    case GameState.PAUSED:
        // Step 17 part B: the pause menu owns Esc / B (ui_back = Resume); `pause` still resumes when no screen takes
        // the input (console `pause`, a screen closed by script).
        if (input_pressed("pause")) state_change(GameState.PLAYING);
        actor_player_ui_update(state);            // Step 16: F1 help works while paused; actors / clock / world stop
        break;

    case GameState.MENU:
        // Step 17 part B: the main menu screen (scr_ui_menus) drives New Game / Continue / Load / Settings / Quit.
        break;
}

// Step 17 part B: screens pushed / popped by the state hooks above are applied now (not one frame late).
ui_flush();

// Step 18: a pauses_game screen over PLAYING (Character) holds actors, the world clock and the stats clock; the
// clock token is taken / released on the edge.
var _ui_hold = (state == GameState.PLAYING) && ui_pauses_game();
if (_ui_hold != ui_sim_paused) {
    ui_sim_paused = _ui_hold;
    if (_ui_hold) clock_pause("ui_screen"); else clock_resume("ui_screen");
}

// Step 11: world runtime (fade, portals, streaming, tracking) after the state logic moved the focus, before the
// camera. Only where the world is live (WORLD_DEMO now; PLAYING from Step 16).
if (state == GameState.WORLD_DEMO || state == GameState.PLAYING) world_update();
if (state == GameState.WORLD_DEMO || state == GameState.PLAYING) town_update();     // Step 43: apply queue (idle = free)

// Step 15: actors (tiers, budget-sliced ticks, movement, animation, deferred destroys; profiled as "actors"), after
// the world moved the focus / map and before the camera. Drawn while paused, ticked only where a map scene runs.
var _play = (state == GameState.PLAYING && !ui_sim_paused && !dlg_world_paused());     // Step 38: a talk holds the world
if (_play) _play = story_slowmo_gate();   // Step 41: slow motion skips whole sim steps (DT stays constant)
if (sim_world_frozen()) _play = false;     // Step 45: time is passing, a fast speed or `simrun`
var _act_tick = (state == GameState.WORLD_DEMO || state == GameState.MAP_DEMO || _play);
dev_prof_begin("dialogue");
dlg_update();                         // Step 38: box input, choices, shop hand-off (before cut_update)
dlg_bark_update(_play);
dev_prof_end("dialogue");
crime_update(_play);                  // Step 52: reports, couriers, warnings, arrest countdown (10 Hz)
npc_avenger_update(_play);            // Step 55: avengers arrive, blood money (2 Hz)
story_grudge_update(_play);           // Step 55: targets in sight (1 Hz)
guild_update(_play);                  // Step 56: the hall the hero is in, registry build (1 Hz)
dev_prof_begin("prologue");
story_prologue_update(state == GameState.PLAYING && !ui_sim_paused, _play);    // Step 40: beats, escort, pelting
dev_prof_end("prologue");
dev_prof_begin("cutscene");
cut_update(state == GameState.PLAYING && !ui_sim_paused);        // Step 37: before actor_update (walkers set velocities)
dev_prof_end("cutscene");
ai_update();                          // Step 21: per-frame AI counters
if (SIM_DEBUG_OFF) { /* temporary freeze test: the Sim manager is skipped */ } else sim_update(_act_tick);   // Step 45: tiers, materialise / dematerialise, Far queue
if (_act_tick) npc_plan_update();     // Step 47: queued plans (budgeted)
dev_prof_begin("fire"); fire_update(_play); dev_prof_end("fire");                   // Step 54: near fires at 4 Hz, the hero's torch and bucket
raid_update(_play);                   // Step 53 B: detailed raids (4 Hz), the evacuation queue, the marker provider
npc_death_update();                   // Step 48: deaths without actor_killed
ai_arena_update();                    // Step 47 B2: `npc arena` (dev, only while one runs)
sim_inspect_update();
econ_inspect_update();                // Step 50 B: `econ inspect` (dev, only while open)
actor_update(_act_tick, _act_tick || state == GameState.PAUSED || state == GameState.PLAYING);
spawn_update(_play && !story_prologue_calm());     // Step 21 B: zones, culling (Step 40: none during the opening)
story_greymoor_update(_act_tick);     // Step 42: placements, boss moves
dev_prof_begin("npcs");
npc_update(_act_tick);                // Step 44: townspeople around the hero
dev_prof_end("npcs");
stats_update(_act_tick ? DT : 0);     // Step 18: stats clock (modifier expiry) + rebuild after `reload data`
spell_update(_act_tick);              // Step 22: cooldowns, casts, channels, zones
corpse_update(_act_tick);             // Step 24: decay, corpse targets
loot_update(_act_tick);               // Step 32: world items, pickup, corpse loot
loot_containers_update(_act_tick);
legion_update(_act_tick);
inv_update(_act_tick);                // Step 31: equipment follows the hero, item cooldowns
combat_update(_act_tick);             // Step 19: projectiles, effects, numbers, DPS (profiled as "combat")
legion_resolve();                     // Step 25: this frame's minion deaths, then the hero-death auto-store
actor_death_update();                 // Step 29: the hero's death sequence (after the legion stored its minions)
world_shrine_update();                // Step 29: shrine registry, Rest
world_travel_update();                // Step 36: the fast-travel journey
if (_play) world_disc_update(DT);     // Step 36: reveal around the hero
craft_world_update();                 // Step 34: station interactables, torch light
shop_update();                        // Step 35: shopkeeper prompts
world_remains_update();               // Step 29: Remains expiry (game time)
stats_taint_update();                 // Step 29: Taint decay (game minutes), Disguise expiry
actor_dev_update();
// Step 16: after the hero moved: unstick, world focus, roof / door tracked point, camera target (look-ahead).
if (state == GameState.PLAYING) actor_player_post_update();
if (state == GameState.PLAYING) dlg_camera_apply();               // Step 38: lean toward the speaker
if (state == GameState.PLAYING) cut_view_camera_apply();           // Step 37: a scene's camera wins over the follow
cut_dev_update();

// Step 12: weather (state, ramps, particles, lightning, season art) then lighting (ambient, indoor fade, budget).
// Visuals are live only where a map scene is shown; the clock and the weather functions run everywhere.
dev_prof_begin("weather");
var _live = (state == GameState.MAP_DEMO || state == GameState.WORLD_DEMO || state == GameState.PLAYING || state == GameState.PAUSED);
weather_update(_live, light_indoor());
light_update(_live);
time_dev_update();
dev_prof_end("weather");

// Step 06: playtime + autosave timer (PLAYING and the DEBUG test scenes only).
save_update(state);

// Step 39: objective polling and stage changes after every system of this frame reported, then journal / tracker text.
dev_prof_begin("quests");
quest_update(state == GameState.PLAYING, _play);
quest_ui_update(state);
dev_prof_end("quests");

// Step 17 part B: HUD values, timers and change-driven text (≤ 0.8 ms with the draw; profiled as "hud").
dev_prof_begin("hud");
hud_update(state);
dev_prof_end("hud");

dev_prof_end("state");

// Camera after game logic moved its target; mouse world coordinates need the applied camera.
dev_prof_begin("camera");
cam_update();
render_update_mouse();
dev_prof_end("camera");
if (state == GameState.RENDER_TEST) {
    dev_prof_begin("state");
    dev_rtest_post_cam();
    dev_prof_end("state");
}

// Splash strings: rebuilt at most 4x per second
splash_timer -= 1;
if (splash_timer <= 0) {
    splash_timer = 15;
    splash_build();
}

// Step 08: map animation clock + `map_tiles_changed` (posted once per frame with changes, delivered by the flush below).
dev_prof_begin("map");
map_update();
dev_prof_end("map");

// Step 09: structures in view: roof fade for the tracked actor, door animations (budget with draw ≤ 0.3 ms).
dev_prof_begin("bld");
bld_update();
dev_prof_end("bld");

// Step 13: path requests, flow fields, routes in the nav budget (profiled as "nav"), callbacks; then the dev walker.
nav_update();
nav_dev_update();

// Core services (Step 02), end of Step: deliver posted events (posts made now arrive next frame), then the log.
dev_prof_begin("events");
evt_flush();
dev_prof_end("events");

// Step 06: queued saves / load run here, after the event flush, never mid-update (one flag test when idle).
save_process();
log_update();
