// scr_render_selftests (IDE folder Render) — Step 03 selftests: scale maths, conversions, y-sort queue,
// camera maths, input context stack / buffers / repeat / chords / rebinding.
// Owner: Step 03. Registered by selftest_register_input_render() AFTER selftest_register_core().
// Rules as in scr_core_selftests: return true, fail through assert_*, leave no global state behind
// (input tests run in input test mode and restore the context stack; the layout and camera are swapped back).

/// @function selftest_register_input_render()
function selftest_register_input_render() {
    selftest_register("render.scale_math", selftest_render_scale_math);
    selftest_register("render.conversions", selftest_render_conversions);
    selftest_register("rq.stability", selftest_rq_stability);
    selftest_register("rq.random_order", selftest_rq_random_order);
    selftest_register("rq.capacity_and_cull", selftest_rq_capacity_and_cull);
    selftest_register("cam.follow_bounds_shake", selftest_cam_follow_bounds_shake);
    selftest_register("input.ctx_token_depth", selftest_input_ctx_token_depth);
    selftest_register("input.ctx_consumed_press", selftest_input_ctx_consumed_press);
    selftest_register("input.ctx_held_reset", selftest_input_ctx_held_reset);
    selftest_register("input.system_passthrough", selftest_input_system_passthrough);
    selftest_register("input.buffer_consume", selftest_input_buffer_consume);
    selftest_register("input.diagonal", selftest_input_diagonal);
    selftest_register("input.repeat", selftest_input_repeat);
    selftest_register("input.chord", selftest_input_chord);
    selftest_register("input.rebind_conflicts", selftest_input_rebind_conflicts);
}

/// Runs input__step n times.
function selftest__in_steps(_n) {
    for (var _i = 0; _i < _n; _i++) input__step();
}

/// Calls fn() expecting a failed assert. Returns true if it behaved as expected (threw in DEBUG, returned false in release).
function selftest__expect_assert(_fn) {
    var _e0 = assert_expected_count();
    var _threw = false;
    var _ret = true;
    log_set_expected(true);
    try {
        _ret = _fn();
    } catch (_ex) {
        _threw = true;
    }
    log_set_expected(false);
    var _counted = (assert_expected_count() == _e0 + 1);
    return _counted && (DEBUG ? _threw : (_ret == false));
}

// =====================================================================================
// render: layout + conversions
// =====================================================================================

function selftest_render_scale_math() {
    // [W, H, S, off_x, off_y, gui_scale, gui_w, gui_h]
    var _cases = [
        [1920, 1080, 4,   0,   0, 2,  960, 540],
        [2560, 1440, 5,  80,  45, 2, 1280, 720],
        [1366,  768, 2, 203, 114, 1, 1366, 768],
        [1280,  720, 2, 160,  90, 1, 1280, 720],
        [ 800,  600, 1, 160, 165, 1,  800, 600],
        [3440, 1440, 5, 520,  45, 2, 1720, 720],
        [1440,  810, 3,   0,   0, 1, 1440, 810],
        [3840, 2160, 8,   0,   0, 4,  960, 540]
    ];
    var _L = render_layout_create();
    for (var _i = 0; _i < array_length(_cases); _i++) {
        var _c = _cases[_i];
        var _tag = string(_c[0]) + "x" + string(_c[1]) + " ";
        render_layout_compute(_c[0], _c[1], 0, _L);
        assert_eq(_L.scale, _c[2], _tag + "world scale S");
        assert_eq(_L.off_x, _c[3], _tag + "bar x");
        assert_eq(_L.off_y, _c[4], _tag + "bar y");
        assert_eq(_L.gui_scale, _c[5], _tag + "gui_scale");
        assert_eq(_L.gui_w, _c[6], _tag + "logical GUI w");
        assert_eq(_L.gui_h, _c[7], _tag + "logical GUI h");
    }
    render_layout_compute(0, 0, 0, _L);
    assert_eq(_L.scale, 1, "degenerate window still scale 1 (no division by zero)");
    render_layout_compute(1920, 1080, 1, _L);
    assert_eq(_L.gui_scale, 1, "GUI override 1");
    assert_eq(_L.gui_w, 1920, "override logical width");
    return true;
}

function selftest_render_conversions() {
    var _R = global.__render;
    var _saved = _R.L;
    var _L = render_layout_create();
    _R.L = _L;
    var _ok = true;
    try {
        render_layout_compute(1440, 810, 0, _L);
        assert_near(render_win_to_view_x(720), 240, 0.0001, "1440x810: mouse 720 -> view 240");
        assert_near(render_win_to_view_y(405), 135, 0.0001, "1440x810: mouse 405 -> view 135");
        assert_near(render_win_to_gui_x(720), 720, 0.0001, "1440x810: GUI x 720");
        assert_near(render_win_to_gui_y(405), 405, 0.0001, "1440x810: GUI y 405");

        render_layout_compute(1920, 1080, 0, _L);
        assert_near(render_win_to_view_x(960), 240, 0.0001, "1920x1080: view x 240");
        assert_near(render_win_to_view_y(540), 135, 0.0001, "1920x1080: view y 135");
        assert_near(render_win_to_gui_x(960), 480, 0.0001, "1920x1080: GUI x 480");
        assert_near(render_win_to_gui_y(540), 270, 0.0001, "1920x1080: GUI y 270");

        render_layout_compute(1366, 768, 0, _L);    // S 2, bars 203/114
        assert_true(render_win_outside(100, 384), "left bar is outside");
        assert_true(render_win_outside(683, 50), "top bar is outside");
        assert_true(render_win_outside(203 + 960, 384), "first pixel right of the view is outside");
        assert_true(!render_win_outside(203, 114), "top-left view pixel is inside");
        assert_true(!render_win_outside(683, 384), "centre is inside");
        // round trips
        var _pts = [[0, 0], [17.5, 3.25], [479, 269], [240, 135]];
        for (var _i = 0; _i < array_length(_pts); _i++) {
            var _vx = _pts[_i][0];
            var _vy = _pts[_i][1];
            var _wx = render_view_to_win_x(_vx);
            var _wy = render_view_to_win_y(_vy);
            assert_near(render_win_to_view_x(_wx), _vx, 0.0001, "view->win->view x");
            assert_near(render_win_to_view_y(_wy), _vy, 0.0001, "view->win->view y");
            assert_near(render_gui_to_win_x(render_win_to_gui_x(_wx)), _wx, 0.0001, "win->gui->win x");
            var _wox = 1000.25 + _vx;
            var _woy = -37 + _vy;
            assert_near(render_win_to_world_x(render_world_to_win_x(_wox)), _wox, 0.0001, "world->win->world x");
            assert_near(render_win_to_world_y(render_world_to_win_y(_woy)), _woy, 0.0001, "world->win->world y");
        }
        assert_near(render_world_to_win_x(cam_view_x()), 203, 0.0001, "camera left edge maps to the bar edge");
    } catch (_ex) {
        _ok = false;
        _R.L = _saved;
        throw (_ex);
    }
    _R.L = _saved;
    return _ok;
}

// =====================================================================================
// rq
// =====================================================================================

function selftest_rq_stability() {
    var _q = rq_create(64, 160);
    var _d = rq_drawer_register("selftest_noop", dev_bench__noop);
    rq_begin(_q, 0, VIEW_H);
    // equal y = 100 submitted with ids 1..5 interleaved with other y values
    rq_submit(_q, 100, 1, _d, 0);
    rq_submit(_q, 50.9, 2, _d, 1);     // floors to 50
    rq_submit(_q, 100.7, 3, _d, 2);    // floors to 100
    rq_submit(_q, 100, 4, _d, 3);
    rq_submit(_q, -10, 5, _d, 4);
    rq_submit(_q, 100, 6, _d, 5);
    rq_sort(_q);
    var _got = "";
    for (var _k = 0; _k < rq_count(_q); _k++) _got += string(rq_entry_id(_q, rq_sorted_entry(_q, _k))) + ",";
    rq_destroy(_q);
    assert_eq(_got, "5,2,1,3,4,6,", "sorted by floor(y); equal y keeps submission order");
    return true;
}

function selftest_rq_random_order() {
    var _q = rq_create(1024, 160);
    var _d = rq_drawer_register("selftest_noop", dev_bench__noop);
    var _r = rng_stream_create("selftest_rq", 7);
    rq_begin(_q, 1000, 1000 + VIEW_H);
    var _expected = 0;
    for (var _i = 0; _i < 1000; _i++) {
        var _y = 1000 + rng_range(_r, -250, VIEW_H + 250);
        if (floor(_y) >= 1000 - 160 && floor(_y) <= 1000 + VIEW_H + 160) _expected += 1;
        rq_submit(_q, _y, _i, _d, _i);
    }
    assert_eq(rq_count(_q), _expected, "accepted = entries inside view +/- margin");
    assert_eq(_q.culled, 1000 - _expected, "the rest culled");
    rq_sort(_q);
    var _seen = array_create(rq_count(_q), false);
    var _prev_y = -infinity;
    var _prev_i = -1;
    for (var _k = 0; _k < rq_count(_q); _k++) {
        var _e = rq_sorted_entry(_q, _k);
        assert_true(_e >= 0 && !_seen[_e], "each entry exactly once");
        _seen[_e] = true;
        var _y2 = rq_entry_y(_q, _e);
        assert_true(_y2 >= _prev_y, "non-decreasing y");
        if (_y2 == _prev_y) assert_true(_e > _prev_i, "stable for equal y");
        _prev_y = _y2;
        _prev_i = _e;
    }
    rq_destroy(_q);
    return true;
}

function selftest_rq_capacity_and_cull() {
    var _q = rq_create(4, 10);
    var _d = rq_drawer_register("selftest_noop", dev_bench__noop);
    rq_begin(_q, 0, VIEW_H);
    assert_true(!rq_submit(_q, -11, 1, _d, 0), "above the margin culled");
    assert_true(rq_submit(_q, -10, 2, _d, 0), "margin edge accepted");
    assert_true(rq_submit(_q, VIEW_H + 10, 3, _d, 0), "bottom margin edge accepted");
    assert_true(!rq_submit(_q, VIEW_H + 11, 4, _d, 0), "below the margin culled");
    rq_submit(_q, 5, 5, _d, 0);
    rq_submit(_q, 6, 6, _d, 0);
    log_set_expected(true);
    var _ok5 = rq_submit(_q, 7, 7, _d, 0);
    log_set_expected(false);
    assert_true(!_ok5, "5th entry over capacity 4 dropped");
    assert_eq(_q.dropped, 1, "dropped counted");
    assert_eq(_q.culled, 2, "culled counted");
    rq_begin(_q, 0, VIEW_H);
    assert_eq(rq_count(_q), 0, "begin empties the queue");
    rq_destroy(_q);
    rq_destroy(_q);   // a second call is safe
    return true;
}

// =====================================================================================
// camera (pure step on a private struct)
// =====================================================================================

function selftest_cam_follow_bounds_shake() {
    var _saved = global.__cam;
    var _ok = true;
    try {
        cam_init(10, 1.5, 6);
        var _C = global.__cam;
        _C.cx = 0; _C.cy = 0; _C.tx = 100; _C.ty = 0;
        cam_step(_C);
        assert_near(_C.cx, 100 * (1 - exp(-10 / 60)), 0.0001, "one step of exponential smoothing");
        for (var _i = 0; _i < 120; _i++) cam_step(_C);
        assert_near(_C.cx, 100, 0.01, "converges to the target");
        _C.smoothing = false;
        _C.tx = 333;
        cam_step(_C);
        assert_eq(_C.cx, 333, "smoothing off snaps");
        cam_set_bounds(0, 0, 1000, 200);    // narrower than the view vertically
        _C.tx = -500; _C.ty = 50;
        cam_step(_C);
        assert_eq(_C.cx, VIEW_W / 2, "clamped to the left bound");
        assert_eq(_C.cy, 100, "map shorter than the view is centred");
        cam_shake(2);
        assert_eq(cam_trauma(), 1, "trauma clamped to 1");
        var _saved_rng = rng_state_get(global.rng.cosmetic);
        cam_step(_C);
        assert_near(cam_trauma(), 1 - 1.5 / 60, 0.0001, "trauma decays 1.5/s");
        var _lim = 6 * cam_trauma() * cam_trauma();
        assert_true(abs(_C.shake_x) <= _lim && abs(_C.shake_y) <= _lim, "offset <= max_px * trauma^2");
        cam__apply();
        assert_eq(cam_view_x(), floor(cam_view_x()), "applied view is whole pixels");
        assert_eq(cam_view_y(), floor(cam_view_y()), "applied view y is whole pixels");
        for (var _k = 0; _k < 60; _k++) cam_step(_C);
        assert_eq(cam_trauma(), 0, "trauma gone after 1 s");
        assert_eq(_C.shake_x, 0, "no offset at zero trauma");
        rng_state_set(global.rng.cosmetic, _saved_rng);
    } catch (_ex) {
        _ok = false;
        global.__cam = _saved;
        cam__apply();
        throw (_ex);
    }
    global.__cam = _saved;
    cam__apply();
    return _ok;
}

// =====================================================================================
// input (test mode: hardware polling off; sources driven by binding text)
// =====================================================================================

function selftest_input_ctx_token_depth() {
    input__test_begin();
    try {
        assert_true(input_ctx_push(InputCtx.UI, "st_a"), "push accepted");
        assert_eq(input_ctx_depth(), 1, "push not applied before the next frame");
        assert_true(selftest__expect_assert(function() { return input_ctx_pop("st_wrong"); }), "pop with a wrong token asserts");
        input__step();
        assert_eq(input_ctx_depth(), 2, "applied next frame");
        assert_eq(input_ctx_top(), InputCtx.UI, "UI on top");
        for (var _i = 0; _i < 6; _i++) assert_true(input_ctx_push(InputCtx.DIALOGUE, "st_d" + string(_i)), "push up to depth 8");
        assert_true(selftest__expect_assert(function() { return input_ctx_push(InputCtx.UI, "st_9"); }), "9th context asserts");
        for (var _j = 5; _j >= 0; _j--) assert_true(input_ctx_pop("st_d" + string(_j)), "pop in reverse order");
        assert_true(input_ctx_pop("st_a"), "pop st_a");
        assert_true(selftest__expect_assert(function() { return input_ctx_pop("base"); }), "base context cannot be popped");
        input__step();
        assert_eq(input_ctx_depth(), 1, "back to base");
        assert_eq(input_ctx_top(), InputCtx.GAMEPLAY, "base is GAMEPLAY");
    } catch (_ex) {
        input__test_end();
        throw (_ex);
    }
    input__test_end();
    return true;
}

function selftest_input_ctx_consumed_press() {
    input__test_begin();
    try {
        var _a = input__test_first_binding("interact", "pad");
        var _b = input__test_first_binding("ui_accept", "pad");
        if (_a == "" || _b == "") { _a = input__test_first_binding("interact", "kbm"); _b = input__test_first_binding("ui_accept", "kbm"); }
        assert_true(_a != "" && _b != "", "interact and ui_accept have bindings");
        input__test_set(_a, true);
        input__test_set(_b, true);
        input__step();
        assert_true(input_pressed("interact"), "interact pressed in gameplay");
        assert_true(!input_pressed("ui_accept") && !input_held("ui_accept"), "ui_accept silent in gameplay");
        input_ctx_push(InputCtx.UI, "st");        // the press above causes the push (same frame)
        input__step();
        assert_eq(input_ctx_top(), InputCtx.UI, "UI on top");
        assert_true(!input_pressed("ui_accept") && !input_held("ui_accept"), "causing press does not leak into UI");
        assert_true(!input_held("interact") && !input_buffered("interact"), "old top cleared");
        input__step();
        assert_true(!input_held("ui_accept"), "still latched while held");
        input__test_set(_a, false);
        input__test_set(_b, false);
        input__step();
        assert_true(!input_released("ui_accept"), "latched release is silent");
        input__test_set(_b, true);
        input__step();
        assert_true(input_pressed("ui_accept"), "a fresh press works in UI");
        input__test_set(_b, false);
        input__step();
        input_ctx_pop("st");
        input__step();
        assert_eq(input_ctx_top(), InputCtx.GAMEPLAY, "popped");
    } catch (_ex) {
        input__test_end();
        throw (_ex);
    }
    input__test_end();
    return true;
}

function selftest_input_ctx_held_reset() {
    input__test_begin();
    try {
        var _ups = input_bind_get("move", "kbm", "up");
        var _p = input__test_first_binding("primary", "kbm");
        assert_true(array_length(_ups) > 0 && _p != "", "move.up and primary bound on kbm");
        var _u = _ups[0];
        input__test_set(_u, true);
        input__test_set(_p, true);
        input__step();
        input__step();                           // pressed one frame before the push: not "the causing press"
        assert_near(input_y("move"), -1, 0.0001, "moving up");
        assert_true(input_held("primary"), "primary held");
        input_ctx_push(InputCtx.UI, "st");
        input__step();
        assert_eq(input_y("move"), 0, "move cleared under UI");
        assert_true(!input_held("primary") && !input_buffered("primary"), "held + buffer cleared under UI");
        assert_true(!input_released("primary"), "clearing is silent (no release)");
        input_ctx_pop("st");
        input__step();
        assert_near(input_y("move"), -1, 0.0001, "move resumes from the device");
        assert_true(input_held("primary"), "held resumes from the device");
        assert_true(!input_pressed("primary"), "no fake press on return");
        input__test_set(_p, false);
        input__step();
        assert_true(input_released("primary"), "real release reported");
        input__test_set(_u, false);
        input__step();
        assert_eq(input_y("move"), 0, "stopped");
    } catch (_ex) {
        input__test_end();
        throw (_ex);
    }
    input__test_end();
    return true;
}

function selftest_input_system_passthrough() {
    input__test_begin();
    try {
        var _f = input__test_first_binding("fullscreen", "kbm");
        assert_true(_f != "", "fullscreen bound");
        input_ctx_push(InputCtx.CONSOLE, "st");
        input__step();
        assert_eq(input_ctx_top(), InputCtx.CONSOLE, "console on top");
        var _w = input_bind_get("move", "kbm", "up");
        if (array_length(_w) > 0) input__test_set(_w[0], true);
        input__test_set(_f, true);
        input__step();
        assert_true(input_pressed("fullscreen"), "system action fires under CONSOLE");
        assert_eq(input_y("move"), 0, "console swallows gameplay keys");
        input__test_set(_f, false);
        if (array_length(_w) > 0) input__test_set(_w[0], false);
        input__step();
        input_ctx_pop("st");
        input__step();
    } catch (_ex) {
        input__test_end();
        throw (_ex);
    }
    input__test_end();
    return true;
}

function selftest_input_buffer_consume() {
    input__test_begin();
    try {
        var _p = input__test_first_binding("primary", "kbm");
        var _frames = global.__input.actions[$ "primary"].buffer_frames;
        assert_true(_frames >= 2, "primary has a buffer window");
        input__test_set(_p, true);
        input__step();
        input__test_set(_p, false);
        assert_true(input_pressed("primary") && input_buffered("primary"), "pressed and buffered");
        for (var _i = 1; _i < _frames; _i++) {
            input__step();
            assert_true(input_buffered("primary"), "still buffered at frame " + string(_i));
        }
        input__step();
        assert_true(!input_buffered("primary"), "buffer expires after buffer_ms");
        input__test_set(_p, true);
        input__step();
        input__test_set(_p, false);
        input_consume("primary");
        assert_true(!input_pressed("primary") && !input_buffered("primary"), "consume clears pressed + buffer");
        input__step();
        assert_true(!input_buffered("primary"), "one press triggers once");
    } catch (_ex) {
        input__test_end();
        throw (_ex);
    }
    input__test_end();
    return true;
}

function selftest_input_diagonal() {
    input__test_begin();
    try {
        var _u = input_bind_get("move", "kbm", "up");
        var _r = input_bind_get("move", "kbm", "right");
        assert_true(array_length(_u) > 0 && array_length(_r) > 0, "move up/right bound");
        input__test_set(_u[0], true);
        input__test_set(_r[0], true);
        input__step();
        assert_near(input_value("move"), 1, 0.0001, "diagonal magnitude 1");
        assert_near(input_x("move"), INPUT_DIAG, 0.0001, "x = 0.707");
        assert_near(input_y("move"), -INPUT_DIAG, 0.0001, "y = -0.707");
        input__test_set(_u[0], false);
        input__step();
        assert_near(input_x("move"), 1, 0.0001, "straight = 1");
        input__test_set(_r[0], false);
        input__step();
    } catch (_ex) {
        input__test_end();
        throw (_ex);
    }
    input__test_end();
    return true;
}

function selftest_input_repeat() {
    input__test_begin();
    try {
        var _d = input_bind_get("ui_nav", "kbm", "down");
        assert_true(array_length(_d) > 0, "ui_nav down bound");
        var _S = global.__input.settings;
        input_ctx_push(InputCtx.UI, "st");
        input__step();
        input__test_set(_d[0], true);
        var _fires = [];
        for (var _f = 0; _f < _S.repeat_delay + 2 * _S.repeat_interval + 1; _f++) {
            input__step();
            if (input_repeat("ui_nav")) {
                array_push(_fires, _f);
                assert_eq(input_nav_y("ui_nav"), 1, "nav step is down");
            }
        }
        // fires at frame 0, after the delay, then every interval
        assert_true(array_length(_fires) == 4, "4 steps: press + delay + 2 intervals (got " + string(array_length(_fires)) + ")");
        if (array_length(_fires) == 4) {
            assert_eq(_fires[0], 0, "first step on press");
            assert_eq(_fires[1], _S.repeat_delay, "repeat after the delay");
            assert_eq(_fires[2] - _fires[1], _S.repeat_interval, "then every interval");
        }
        input__test_set(_d[0], false);
        input__step();
        input_ctx_pop("st");
        input__step();
    } catch (_ex) {
        input__test_end();
        throw (_ex);
    }
    input__test_end();
    return true;
}

function selftest_input_chord() {
    var _l5 = input_bind_get("hotbar_5", "pad", "btn");
    var _l1 = input_bind_get("hotbar_1", "pad", "btn");
    if (array_length(_l5) == 0 || string_pos("+", _l5[0]) == 0 || array_length(_l1) == 0) {
        log_info("selftest", "selftest_input_chord: hotbar_5 has no pad chord (rebound?) - skipped");
        return true;
    }
    var _parts = string_split(_l5[0], "+");
    input__test_begin();
    try {
        input__test_set(_parts[0], true);
        input__test_set(_parts[1], true);
        input__step();
        assert_true(input_pressed("hotbar_5"), "chord fires hotbar_5");
        if (_l1[0] == _parts[1]) assert_true(!input_pressed("hotbar_1"), "plain button suppressed while the modifier is held");
        input__test_set(_parts[0], false);
        input__test_set(_parts[1], false);
        input__step();
        input__test_set(_parts[1], true);
        input__step();
        if (_l1[0] == _parts[1]) assert_true(input_pressed("hotbar_1"), "plain button alone fires hotbar_1");
        assert_true(!input_pressed("hotbar_5"), "no chord without the modifier");
        input__test_set(_parts[1], false);
        input__step();
    } catch (_ex) {
        input__test_end();
        throw (_ex);
    }
    input__test_end();
    return true;
}

function selftest_input_rebind_conflicts() {
    var _I = global.__input;
    var _saved = util_deep_copy(_I.overrides);
    var _ok = true;
    try {
        var _dodge = input__test_first_binding("dodge", "kbm");
        assert_true(_dodge != "", "dodge bound on kbm");
        var _res = input_bind_set("interact", "kbm", "btn", [_dodge]);
        assert_true(_res.ok, "rebind accepted");
        assert_true(array_length(_res.conflicts) == 1 && array_get_index(_res.conflicts[0].actions, "dodge") >= 0, "conflict with dodge reported");
        var _now = input_bind_get("interact", "kbm", "btn");
        assert_true(array_length(_now) == 1 && _now[0] == _dodge, "binding changed");
        var _bad = input_bind_set("interact", "kbm", "btn", ["pad:a"]);
        assert_true(!_bad.ok, "pad binding refused on kbm");
        var _bad2 = input_bind_set("interact", "kbm", "btn", ["key:not_a_key"]);
        assert_true(!_bad2.ok, "unknown key refused");
        var _bad3 = input_bind_set("move", "kbm", "btn", ["key:q"]);
        assert_true(!_bad3.ok, "wrong slot refused");
        // Step 37: ui_accept also fires in cutscenes, where Esc is cut_skip
        var _esc = input_bind_conflicts("ui_accept", "key:escape");
        assert_true(array_length(_esc) == 2 && array_contains(_esc, "ui_back") && array_contains(_esc, "cut_skip"), "ui_back (ui) and cut_skip (cutscene) share escape");
        assert_eq(array_length(input_bind_conflicts("pause", "key:backspace")), 0, "different contexts do not conflict");
        input_bind_reset("interact");
        var _back = input_bind_get("interact", "kbm", "btn");
        assert_true(array_length(_back) > 0 && _back[0] != _dodge, "reset restores input.json");
    } catch (_ex) {
        _ok = false;
        _I.overrides = _saved;
        input__compile_all();
        throw (_ex);
    }
    _I.overrides = _saved;
    input__compile_all();
    return _ok;
}
