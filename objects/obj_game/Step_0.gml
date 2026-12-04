/// obj_game — Step
/// Order: frame stats -> scheduler -> input -> console/overlay -> window/scale -> quicksave keys -> state logic ->
/// save timers -> camera -> mouse coordinates -> events -> queued saves/load -> log. Each system runs inside a dev_prof scope (F3 overlay, Step 04).

dev_frame_begin();
state_frames += 1;

// Core services (Step 02): real clock + timers + time-sliced jobs.
dev_prof_begin("sched");
sched_update();
dev_prof_end("sched");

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

dev_prof_begin("window");
render_update_window();
dev_prof_end("window");

dev_prof_begin("state");

// Step 06: quicksave / quickload (system actions F5 / F9; queued, executed at the end of this Step).
// TODO(step-82): disabled in Ironman.
if (input_pressed("quicksave")) save_quicksave();
if (input_pressed("quickload")) save_quickload();

// Top-level state machine
switch (state) {
    case GameState.BOOT:
        state_change(GameState.LOADING);
        break;

    case GameState.LOADING:
        if (state_frames == 2) render_window_set_multiple(render_window_best_multiple());
        if (state_frames >= loading_frames) {
            if (DEV_SKIP_MENU) {
                // Step 06: reproducible dev sessions: the DEBUG boot starts a game from rng.master_seed (autoexec may
                // already have started or loaded one).
                if (!save_game_active()) save_new_game(data_bal("rng.master_seed", 12345), "normal", "normal", "dev boot: rng.master_seed");
                state_change(GameState.RENDER_TEST);
            } else {
                state_change(GameState.MENU);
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

    case GameState.PLAYING:
        if (input_pressed("pause")) state_change(GameState.PAUSED);   // TODO(step-17): pause menu
        break;

    case GameState.PAUSED:
        if (input_pressed("pause")) state_change(GameState.PLAYING);
        break;

    case GameState.MENU:
        // Nothing yet; Step 17 builds the menu (new game / continue / load).
        break;
}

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

// Core services (Step 02), end of Step: deliver posted events (posts made now arrive next frame), then the log.
dev_prof_begin("events");
evt_flush();
dev_prof_end("events");

// Step 06: queued saves / load run here, after the event flush, never mid-update (one flag test when idle).
save_process();
log_update();
