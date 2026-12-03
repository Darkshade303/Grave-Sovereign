/// obj_game — Create
/// The one persistent controller: top-level state machine, temporary window/GUI sizing and the boot splash.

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

// TODO(step-04): temporary debug-only boot hook; Step 04's selftest runner + console replace it.
selftest_result = undefined;
if (DEBUG) {
    selftest_register_core();
    selftest_result = selftest_run_all();
    dev_bench_core();
}

// ---------- State machine ----------
state        = GameState.BOOT;
state_prev   = GameState.BOOT;
state_frames = 0;                 // Steps spent in the current state
loading_frames = 30;              // placeholder LOADING duration (~0.5 s); real loading arrives in later steps

/// Hook run when a state is entered.
state_enter = function(_s) {
    log_info("game", "enter " + util_state_name(_s));
};

/// Hook run when a state is left.
state_exit = function(_s) {
    log_info("game", "exit " + util_state_name(_s));
};

/// Change state: exit hook, swap, reset the frame counter, enter hook.
state_change = function(_new) {
    if (_new == state) return;
    state_exit(state);
    state_prev   = state;
    state        = _new;
    state_frames = 0;
    state_enter(state);
};

// ---------- Window and GUI sizing (temporary) ----------
// TODO(step-03): Step 03 owns real scaling (camera, letterbox, window resize, GUI scale override).
win_w_last = -1;
win_h_last = -1;
gui_scale  = 1;
gui_w      = GUI_REF_W;
gui_h      = GUI_REF_H;
center_wait = 0;                  // frames until window_center() (window size applies at the end of a frame)

/// Size the window to the largest integer multiple of VIEW_W x VIEW_H that fits 90% of the desktop (max 4x).
window_fit = function() {
    if (window_get_fullscreen()) return;
    var _s = floor(min((display_get_width() * 0.9) / VIEW_W, (display_get_height() * 0.9) / VIEW_H));
    _s = clamp(_s, 1, 4);
    window_set_size(VIEW_W * _s, VIEW_H * _s);
    center_wait = 2;
};

/// Recompute the GUI scale and logical GUI size when the window size changes (Master Brief §3 formula).
gui_update = function() {
    var _w = window_get_width();
    var _h = window_get_height();
    if (_w <= 0 || _h <= 0) return;                    // minimised
    if (_w == win_w_last && _h == win_h_last) return;  // unchanged
    win_w_last = _w;
    win_h_last = _h;
    gui_scale = max(1, floor(min(_w / GUI_REF_W, _h / GUI_REF_H)));
    gui_w = _w div gui_scale;
    gui_h = _h div gui_scale;
    display_set_gui_size(gui_w, gui_h);
};

// window_fit() runs on LOADING frame 2 (see Step), after the game has entered rm_game,
// so the runtime's own start-up window sizing cannot override it.
gui_update();

// ---------- 1x1 white pixel sprite ----------
// Filled draw_rectangle() with x1 == x2 or y1 == y2 has zero area and draws nothing, so 1-px lines
// are drawn by stretching this pixel instead (exact pixel coverage). Owner: obj_game; freed in Clean Up.
// TODO(step-05): the asset system may take ownership of this helper sprite.
px_sprite = -1;
var _px_surf = surface_create(1, 1);
if (surface_exists(_px_surf)) {
    surface_set_target(_px_surf);
    draw_clear_alpha(c_white, 1);
    surface_reset_target();
    px_sprite = sprite_create_from_surface(_px_surf, 0, 0, 1, 1, false, false, 0, 0);
    surface_free(_px_surf);
}

// ---------- Boot splash ----------
splash_lines = [];
splash_timer = 0;                 // rebuild the strings at most 4x per second (every 15 Steps)

// Data line for the splash (the Step 01 boot probe was replaced by balance.json in Step 02).
datafiles_ok = data_balance_ok();
selftest_line = (selftest_result == undefined) ? "Selftests: not run (release build)"
    : T("debug.boot.selftests", [selftest_result.passed, selftest_result.failed]);

/// Rebuild the splash text (called from Step, never from Draw).
splash_build = function() {
    var _ww = window_get_width();
    var _wh = window_get_height();
    var _world_scale = min(_ww / VIEW_W, _wh / VIEW_H);
    splash_lines = [
        GAME_TITLE + " boot OK",
        "GameMaker runtime " + GM_runtime_version + " | game version " + GM_version,
        "Build " + GM_build_type + " | DEBUG " + (DEBUG ? "true" : "false"),
        "Room " + room_get_name(room),
        "State " + util_state_name(state) + " (" + string(state_frames) + " frames)",
        "FPS " + string(fps) + " (real " + string(floor(fps_real)) + ") target " + string(game_get_speed(gamespeed_fps)),
        "Save dir " + game_save_id,
        "View " + string(VIEW_W) + "x" + string(VIEW_H)
            + " | Window " + string(_ww) + "x" + string(_wh)
            + " | world scale " + string_format(_world_scale, 1, 2) + "x"
            + " | GUI scale " + string(gui_scale) + ", logical " + string(gui_w) + "x" + string(gui_h),
        "data: balance.json " + (datafiles_ok ? "OK" : "MISSING"),
        selftest_line
    ];
};

log_info("game", "obj_game created");
state_enter(state);
