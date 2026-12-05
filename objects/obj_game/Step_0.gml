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
if (!ui_text_input_active()) {     // Step 17: F5 / F9 never fire while a text field is being edited
    if (input_pressed("quicksave")) save_quicksave();
    if (input_pressed("quickload")) save_quickload();
}

// Top-level state machine
switch (state) {
    case GameState.BOOT:
        state_change(GameState.LOADING);
        break;

    case GameState.LOADING:
        // first LOADING only (Step 11: teleport warm-ups and save loads pass through LOADING too)
        if (state_frames == 2 && state_prev == GameState.BOOT) render_window_set_multiple(render_window_best_multiple());
        if (world_job_active()) {
            // Step 11: world load / teleport warm-up, time-sliced (12 ms per LOADING frame), then its result state.
            if (world_job_step(12)) state_change(world_job_result_state());
        } else if (state_frames >= loading_frames) {
            if (DEV_SKIP_MENU) {
                // Step 06: reproducible dev sessions: the DEBUG boot starts a game from rng.master_seed (autoexec may
                // already have started or loaded one).
                if (!save_game_active()) save_new_game(data_bal("rng.master_seed", 12345), "normal", "normal", "dev boot: rng.master_seed");
                // Step 11: the DEBUG boot loads the world, then (Step 16) PLAYING with the hero; MAP_DEMO + banner if
                // it failed. WORLD_DEMO stays available with `world demo on`.
                if (!world_loaded() && world_error() == "") world_job_boot(GameState.PLAYING, GameState.MAP_DEMO);
                else state_change(world_loaded() ? GameState.PLAYING : GameState.MAP_DEMO);
            } else {
                state_change(GameState.MENU);   // TODO(step-17): the menu's New game / Continue start world_job_boot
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
        if (input_pressed("pause")) { state_change(GameState.PAUSED); break; }   // TODO(step-17): pause menu
        // Step 16: hero (spawn, world follow, input -> controller -> velocity / facing / roll, interaction), F1 help
        dev_prof_begin("player");
        actor_player_update();
        actor_player_ui_update(state);
        dev_prof_end("player");
        break;

    case GameState.PAUSED:
        if (input_pressed("pause")) state_change(GameState.PLAYING);
        actor_player_ui_update(state);            // Step 16: F1 help works while paused; actors / clock / world stop
        break;

    case GameState.MENU:
        // Nothing yet; Step 17 builds the menu (new game / continue / load).
        break;
}

// Step 11: world runtime (fade, portals, streaming, tracking) after the state logic moved the focus, before the
// camera. Only where the world is live (WORLD_DEMO now; PLAYING from Step 16).
if (state == GameState.WORLD_DEMO || state == GameState.PLAYING) world_update();

// Step 15: actors (tiers, budget-sliced ticks, movement, animation, deferred destroys; profiled as "actors"), after
// the world moved the focus / map and before the camera. Drawn while paused, ticked only where a map scene runs.
var _act_tick = (state == GameState.WORLD_DEMO || state == GameState.MAP_DEMO || state == GameState.PLAYING);
actor_update(_act_tick, _act_tick || state == GameState.PAUSED);
actor_dev_update();
// Step 16: after the hero moved: unstick, world focus, roof / door tracked point, camera target (look-ahead).
if (state == GameState.PLAYING) actor_player_post_update();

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
