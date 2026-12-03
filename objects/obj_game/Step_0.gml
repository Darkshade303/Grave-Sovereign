/// obj_game — Step
/// Order: scheduler -> input -> window/scale -> state logic -> camera -> mouse coordinates -> events -> log.

state_frames += 1;

// Core services (Step 02): real clock + timers + time-sliced jobs.
sched_update();

// Step 03: read devices first, then window size / fullscreen (F11) / pending windowed size.
input_update();
render_update_window();

// Top-level state machine
switch (state) {
    case GameState.BOOT:
        state_change(GameState.LOADING);
        break;

    case GameState.LOADING:
        if (state_frames == 2) render_window_set_multiple(render_window_best_multiple());
        if (state_frames >= loading_frames) state_change(DEBUG ? GameState.RENDER_TEST : GameState.MENU);
        break;

    case GameState.RENDER_TEST:
        dev_rtest_update();
        break;

    case GameState.MENU:
    case GameState.PLAYING:
    case GameState.PAUSED:
        // Nothing yet; later steps fill these states.
        break;
}

// Camera after game logic moved its target; mouse world coordinates need the applied camera.
cam_update();
render_update_mouse();
if (state == GameState.RENDER_TEST) dev_rtest_post_cam();

// Splash strings: rebuilt at most 4x per second
splash_timer -= 1;
if (splash_timer <= 0) {
    splash_timer = 15;
    splash_build();
}

// Core services (Step 02), end of Step: deliver posted events (posts made now arrive next frame), then the log.
evt_flush();
log_update();
