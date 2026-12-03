/// obj_game — Step

state_frames += 1;

// Core services (Step 02): real clock + timers + time-sliced jobs.
sched_update();

// Temporary window handling. TODO(step-03)
gui_update();
if (center_wait > 0) {
    center_wait -= 1;
    if (center_wait == 0) window_center();
}

// Top-level state machine
switch (state) {
    case GameState.BOOT:
        state_change(GameState.LOADING);
        break;

    case GameState.LOADING:
        if (state_frames == 2) window_fit();   // TODO(step-03): Step 03 owns window sizing
        if (state_frames >= loading_frames) state_change(GameState.MENU);
        break;

    case GameState.MENU:
    case GameState.PLAYING:
    case GameState.PAUSED:
        // Nothing yet; later steps fill these states.
        break;
}

// Splash strings: rebuilt at most 4x per second
splash_timer -= 1;
if (splash_timer <= 0) {
    splash_timer = 15;
    splash_build();
}

// Core services (Step 02), end of Step: deliver posted events (posts made now arrive next frame), then the log.
evt_flush();
log_update();
