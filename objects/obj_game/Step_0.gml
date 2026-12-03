/// obj_game — Step
/// Order: frame stats -> scheduler -> input -> console/overlay -> window/scale -> state logic -> camera -> mouse
/// coordinates -> events -> log. Each system runs inside a dev_prof scope (F3 overlay, Step 04).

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

    case GameState.ART_TEST:
        dev_arttest_update();
        break;

    case GameState.MENU:
    case GameState.PLAYING:
    case GameState.PAUSED:
        // Nothing yet; later steps fill these states.
        break;
}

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

// Core services (Step 02), end of Step: deliver posted events (posts made now arrive next frame), then the log.
dev_prof_begin("events");
evt_flush();
dev_prof_end("events");
log_update();
