// scr_dev_render_test (IDE folder Debug) — Step 03 test scene: coloured squares steered by input, followed by
// the camera, drawn through the render passes and the y-sort queue, with live readouts.
// Owner: Step 03. Entered automatically after LOADING in DEBUG builds (GameState.RENDER_TEST); the console
// command `rtest on|off` (Step 04) enters and leaves it.
//
// Keys (gameplay context): WASD move, mouse / right stick aim, LMB / RT primary (flash), Space / B dodge (dash),
// E / A interact (counter); hotbar 1 shake, 2 smoothing on/off, 3 window 2x -> 3x -> 4x, 4 push UI context,
// 5 +200 squares, 6 clear extra squares. UI context: Esc / Backspace / B pops it, Enter / Space / A counts
// ui_accept, arrows / WASD / D-pad / left stick count ui_nav steps (auto-repeat).
// Uses a private RNG stream (never the global ones) and pure-primitive art (no sprites; art arrives in Step 05).

#macro RTEST_OWNER     "render_test"
#macro RTEST_MAP_W     1280
#macro RTEST_MAP_H     720
#macro RTEST_SPEED     96          // px per second
#macro RTEST_DASH      28          // px per dodge

/// @function dev_rtest_start()
/// @description Builds the scene and registers its render callbacks.
function dev_rtest_start() {
    global.__rtest = {
        rng: rng_stream_create("render_test", 4242),
        // squares, structure of arrays; index 0 = player, 1 = orbiter, then static squares. id = index + 1.
        sx: [], sy: [], sw: [], sh: [], scol: [], sdark: [], n: 0,
        base_n: 0,                     // squares kept by "clear" (player, orbiter, centre cluster)
        orbit_cx: RTEST_MAP_W / 2, orbit_cy: RTEST_MAP_H / 2 + 6, orbit_r: 34, orbit_a: 0,
        aim_x: 0, aim_y: 0, aim_ok: false,
        flash: 0, interact_count: 0, dodge_count: 0,
        ui_pushed: false, ui_accept_count: 0, ui_nav_count: 0, ui_nav_last: "-",
        lines: [], line_timer: 0,
        acc_frames: 0, acc_input: 0, acc_cam: 0, acc_submit: 0, acc_sort: 0, acc_dispatch: 0,
        avg_input: 0, avg_cam: 0, avg_submit: 0, avg_sort: 0, avg_dispatch: 0,
        drawer: rq_drawer_register("rtest_square", dev_rtest_draw_square)
    };
    var _T = global.__rtest;
    dev_rtest__add(_T, RTEST_MAP_W / 2 - 60, RTEST_MAP_H / 2 + 40, 10, 14, make_colour_rgb(222, 214, 190));   // player
    dev_rtest__add(_T, _T.orbit_cx + _T.orbit_r, _T.orbit_cy, 10, 18, make_colour_rgb(160, 90, 200));         // orbiter
    // centre cluster the orbiter passes in front of / behind
    dev_rtest__add(_T, _T.orbit_cx, _T.orbit_cy - 14, 14, 30, make_colour_rgb(70, 120, 170));
    dev_rtest__add(_T, _T.orbit_cx, _T.orbit_cy + 26, 14, 22, make_colour_rgb(170, 120, 70));
    dev_rtest__add(_T, _T.orbit_cx - 22, _T.orbit_cy + 6, 12, 26, make_colour_rgb(90, 150, 90));
    dev_rtest__add(_T, _T.orbit_cx + 22, _T.orbit_cy + 6, 12, 26, make_colour_rgb(150, 70, 70));
    _T.base_n = _T.n;
    dev_rtest__add_random(_T, 64);

    render_register(RenderPass.GROUND, RTEST_OWNER, dev_rtest_draw_ground);
    render_register(RenderPass.SHADOWS, RTEST_OWNER, dev_rtest_draw_shadows);
    render_register(RenderPass.ENTITIES, RTEST_OWNER, dev_rtest_submit);
    render_register(RenderPass.ABOVE, RTEST_OWNER, dev_rtest_draw_above);
    render_register(RenderPass.WORLD_UI, RTEST_OWNER, dev_rtest_draw_world_ui);
    render_register(RenderPass.GUI, RTEST_OWNER, dev_rtest_draw_gui);

    cam_set_bounds(0, 0, RTEST_MAP_W, RTEST_MAP_H);
    cam_snap(_T.sx[0], _T.sy[0]);
    log_info("rtest", "render test scene started (" + string(_T.n) + " squares)");
}

/// @function dev_rtest_stop()
function dev_rtest_stop() {
    if (!variable_global_exists("__rtest") || global.__rtest == undefined) return;
    if (global.__rtest.ui_pushed) input_ctx_pop(RTEST_OWNER);
    render_unregister_owner(RTEST_OWNER);
    cam_clear_bounds();
    global.__rtest = undefined;
    log_info("rtest", "render test scene stopped");
}

function dev_rtest__add(_T, _x, _y, _w, _h, _col) {
    array_push(_T.sx, _x);
    array_push(_T.sy, _y);
    array_push(_T.sw, _w);
    array_push(_T.sh, _h);
    array_push(_T.scol, _col);
    array_push(_T.sdark, merge_colour(_col, c_black, 0.45));
    _T.n += 1;
}

/// Adds count squares at deterministic pseudo-random spots (private stream), varying width/height/colour.
function dev_rtest__add_random(_T, _count) {
    var _r = _T.rng;
    for (var _i = 0; _i < _count; _i++) {
        var _x = rng_int(_r, 16, RTEST_MAP_W - 16);
        var _y = rng_int(_r, 32, RTEST_MAP_H - 8);
        var _w = rng_int(_r, 8, 20);
        var _h = rng_int(_r, 8, 40);
        var _col = make_colour_hsv(rng_int(_r, 0, 255), rng_int(_r, 70, 160), rng_int(_r, 120, 210));
        dev_rtest__add(_T, _x, _y, _w, _h, _col);
    }
}

/// Removes every square after the base set (iterates nothing: arrays are truncated).
function dev_rtest__clear(_T) {
    var _k = _T.base_n;
    array_resize(_T.sx, _k); array_resize(_T.sy, _k); array_resize(_T.sw, _k); array_resize(_T.sh, _k);
    array_resize(_T.scol, _k); array_resize(_T.sdark, _k);
    _T.n = _k;
}

/// @function dev_rtest_update()
/// @description One Step of the scene (obj_game Step, RENDER_TEST state, before cam_update).
function dev_rtest_update() {
    var _T = global.__rtest;
    if (_T == undefined) return;

    // --- gameplay context ---
    var _mx = input_x("move");
    var _my = input_y("move");
    _T.sx[0] = clamp(_T.sx[0] + _mx * RTEST_SPEED * DT, 8, RTEST_MAP_W - 8);
    _T.sy[0] = clamp(_T.sy[0] + _my * RTEST_SPEED * DT, 16, RTEST_MAP_H - 2);

    if (input_buffered("primary")) { input_consume("primary"); _T.flash = 12; }
    if (input_buffered("interact")) { input_consume("interact"); _T.interact_count += 1; }
    if (input_buffered("dodge")) {
        input_consume("dodge");
        _T.dodge_count += 1;
        var _m = sqrt(_mx * _mx + _my * _my);
        if (_m > 0.1) {
            _T.sx[0] = clamp(_T.sx[0] + _mx / _m * RTEST_DASH, 8, RTEST_MAP_W - 8);
            _T.sy[0] = clamp(_T.sy[0] + _my / _m * RTEST_DASH, 16, RTEST_MAP_H - 2);
        }
    }
    if (_T.flash > 0) _T.flash -= 1;

    if (input_pressed("hotbar_1")) cam_shake(0.6);
    if (input_pressed("hotbar_2")) cam_set_smoothing(!cam_get_smoothing());
    if (input_pressed("hotbar_3")) {
        var _cur = render_window_multiple();
        render_window_set_multiple((_cur < 2 || _cur >= 4) ? 2 : _cur + 1);
    }
    if (input_pressed("hotbar_4") && !_T.ui_pushed) {
        if (input_ctx_push(InputCtx.UI, RTEST_OWNER)) _T.ui_pushed = true;
    }
    if (input_pressed("hotbar_5")) dev_rtest__add_random(_T, 200);
    if (input_pressed("hotbar_6")) dev_rtest__clear(_T);

    // --- UI context (only fires while UI is on top) ---
    if (input_pressed("ui_accept")) _T.ui_accept_count += 1;
    if (input_repeat("ui_nav")) {
        _T.ui_nav_count += 1;
        _T.ui_nav_last = string(input_nav_x("ui_nav")) + "," + string(input_nav_y("ui_nav"));
    }
    if (_T.ui_pushed && input_pressed("ui_back")) {
        input_consume("ui_back");
        if (input_ctx_pop(RTEST_OWNER)) _T.ui_pushed = false;
    }

    // --- orbiter ---
    _T.orbit_a += 1.2 * DT;
    if (_T.orbit_a > 2 * pi) _T.orbit_a -= 2 * pi;
    _T.sx[1] = _T.orbit_cx + cos(_T.orbit_a) * _T.orbit_r;
    _T.sy[1] = _T.orbit_cy + sin(_T.orbit_a) * _T.orbit_r * 0.8;

    cam_set_target(_T.sx[0], _T.sy[0] - 8);
}

/// @function dev_rtest_post_cam()
/// @description After cam_update + render_update_mouse: aim point, timing averages, readout strings.
function dev_rtest_post_cam() {
    var _T = global.__rtest;
    if (_T == undefined) return;
    var _px = _T.sx[0];
    var _py = _T.sy[0] - 7;
    var _ax = input_x("aim");
    var _ay = input_y("aim");
    if (input_device_active() == InputDevice.PAD) {
        if (_ax * _ax + _ay * _ay > 0.04) {
            var _am = sqrt(_ax * _ax + _ay * _ay);
            _T.aim_x = _px + _ax / _am * 48;
            _T.aim_y = _py + _ay / _am * 48;
            _T.aim_ok = true;
        }
    } else {
        _T.aim_ok = !render_mouse_outside();
        _T.aim_x = render_mouse_world_x();
        _T.aim_y = render_mouse_world_y();
    }

    // timing averages over 30 frames (rq numbers are from the previous Draw)
    var _rq = render_rq_us();
    _T.acc_frames += 1;
    _T.acc_input += input_poll_us();
    _T.acc_cam += cam_update_us();
    _T.acc_submit += _rq.submit;
    _T.acc_sort += _rq.sort;
    _T.acc_dispatch += _rq.dispatch;
    if (_T.acc_frames >= 30) {
        _T.avg_input = _T.acc_input / _T.acc_frames / 1000;
        _T.avg_cam = _T.acc_cam / _T.acc_frames / 1000;
        _T.avg_submit = _T.acc_submit / _T.acc_frames / 1000;
        _T.avg_sort = _T.acc_sort / _T.acc_frames / 1000;
        _T.avg_dispatch = _T.acc_dispatch / _T.acc_frames / 1000;
        _T.acc_frames = 0; _T.acc_input = 0; _T.acc_cam = 0; _T.acc_submit = 0; _T.acc_sort = 0; _T.acc_dispatch = 0;
    }

    _T.line_timer -= 1;
    if (_T.line_timer <= 0) {
        _T.line_timer = 4;     // readouts rebuilt 15x per second (strings allocate; not a hot path)
        dev_rtest__build_lines(_T);
    }
}

function dev_rtest__fmt(_v) { return string_format(_v, 1, 1); }
function dev_rtest__ms(_v) { return string_format(_v, 1, 3); }

function dev_rtest__build_lines(_T) {
    var _q = render_rq();
    var _mo = render_mouse_outside();
    _T.lines = [
        "RENDER TEST  (Step 03)   FPS " + string(fps) + " / real " + string(floor(fps_real)),
        "Window " + string(render_window_w()) + "x" + string(render_window_h())
            + (window_get_fullscreen() ? " fullscreen" : " windowed")
            + " | S " + string(render_scale()) + " | bars " + string(render_offset_x()) + "/" + string(render_offset_y())
            + " | gui_scale " + string(render_gui_scale()) + ", GUI " + string(render_gui_w()) + "x" + string(render_gui_h()),
        "Mouse window " + string(render_mouse_win_x()) + "," + string(render_mouse_win_y())
            + " | view " + (_mo ? "outside" : (dev_rtest__fmt(render_mouse_view_x()) + "," + dev_rtest__fmt(render_mouse_view_y())))
            + " | world " + (_mo ? "outside" : (dev_rtest__fmt(render_mouse_world_x()) + "," + dev_rtest__fmt(render_mouse_world_y())))
            + " | GUI " + dev_rtest__fmt(render_mouse_gui_x()) + "," + dev_rtest__fmt(render_mouse_gui_y()),
        "Device " + input_device_name() + " | pad " + string(input_pad_index()) + " (" + input_pad_last_event() + ")",
        "Context " + input_ctx_describe(),
        "Move " + dev_rtest__fmt(input_x("move")) + "," + dev_rtest__fmt(input_y("move"))
            + " |" + dev_rtest__fmt(input_value("move")) + "| aim " + dev_rtest__fmt(input_x("aim")) + "," + dev_rtest__fmt(input_y("aim"))
            + " | primary flashes " + (_T.flash > 0 ? "*" : "-") + " | interact " + string(_T.interact_count)
            + " | dodge " + string(_T.dodge_count),
        "Camera view " + string(cam_view_x()) + "," + string(cam_view_y()) + " | smoothing " + (cam_get_smoothing() ? "ON" : "OFF")
            + " | trauma " + string_format(cam_trauma(), 1, 2) + " | window mult " + string(render_window_multiple()) + "x",
        "Squares " + string(_T.n) + " | rq accepted " + string(rq_count(_q)) + ", culled " + string(_q.culled)
            + ", dropped " + string(_q.dropped),
        "ms (avg 30f): input " + dev_rtest__ms(_T.avg_input) + " | cam " + dev_rtest__ms(_T.avg_cam)
            + " | rq submit " + dev_rtest__ms(_T.avg_submit) + " sort " + dev_rtest__ms(_T.avg_sort)
            + " dispatch+draw " + dev_rtest__ms(_T.avg_dispatch),
        "  -> rq sort+dispatch " + dev_rtest__ms(_T.avg_sort + _T.avg_dispatch) + " ms for " + string(rq_count(_q))
            + " entries (budget 0.5 ms at 500; dispatch includes drawing the squares)",
        "1 shake  2 smoothing  3 window 2x/3x/4x  4 UI context  5 +200  6 clear  F11 fullscreen"
    ];
}

// =====================================================================================
// Render callbacks (Draw / Draw GUI only; no state changes)
// =====================================================================================

/// @function dev_rtest_draw_ground()
/// @description GROUND pass: checkered map.
function dev_rtest_draw_ground() {
    var _vx = cam_view_x();
    var _vy = cam_view_y();
    render_rect(0, 0, RTEST_MAP_W, RTEST_MAP_H, make_colour_rgb(34, 36, 44), 1);
    var _tx0 = max(0, _vx div TILE);
    var _ty0 = max(0, _vy div TILE);
    var _tx1 = min(RTEST_MAP_W div TILE - 1, (_vx + VIEW_W) div TILE);
    var _ty1 = min(RTEST_MAP_H div TILE - 1, (_vy + VIEW_H) div TILE);
    var _dark = make_colour_rgb(28, 30, 37);
    for (var _ty = _ty0; _ty <= _ty1; _ty++) {
        for (var _tx = _tx0 + ((_tx0 + _ty) & 1); _tx <= _tx1; _tx += 2) {
            render_rect(_tx * TILE, _ty * TILE, TILE, TILE, _dark, 1);
        }
    }
    render_rect_outline(0, 0, RTEST_MAP_W, RTEST_MAP_H, make_colour_rgb(90, 90, 110), 1);
}

/// @function dev_rtest_draw_shadows()
/// @description SHADOWS pass: one shadow per square.
function dev_rtest_draw_shadows() {
    var _T = global.__rtest;
    var _vx0 = cam_view_x() - 24;
    var _vx1 = cam_view_x() + VIEW_W + 24;
    var _vy0 = cam_view_y() - 4;
    var _vy1 = cam_view_y() + VIEW_H + 4;
    for (var _i = 0; _i < _T.n; _i++) {
        var _x = _T.sx[_i];
        var _y = _T.sy[_i];
        if (_x < _vx0 || _x > _vx1 || _y < _vy0 || _y > _vy1) continue;
        var _w = _T.sw[_i] + 2;
        render_rect(floor(_x + 0.5) - (_w div 2), floor(_y + 0.5) - 1, _w, 3, c_black, 0.35);
    }
}

/// @function dev_rtest_submit()
/// @description ENTITIES pass: submit only, in id-ascending order (id = index + 1).
function dev_rtest_submit() {
    var _T = global.__rtest;
    var _q = render_rq();
    var _d = _T.drawer;
    for (var _i = 0; _i < _T.n; _i++) rq_submit(_q, _T.sy[_i], _i + 1, _d, _i);
}

/// @function dev_rtest_draw_square(i)
/// @description rq drawer: one square (outline, fill, darker front face), feet at (x, y).
function dev_rtest_draw_square(_i) {
    var _T = global.__rtest;
    var _x = floor(_T.sx[_i] + 0.5);
    var _y = floor(_T.sy[_i] + 0.5);
    var _w = _T.sw[_i];
    var _h = _T.sh[_i];
    var _l = _x - (_w div 2);
    var _top = _y - _h;
    var _col = (_i == 0 && _T.flash > 0) ? make_colour_rgb(230, 60, 60) : _T.scol[_i];
    render_rect(_l, _top, _w, _h, c_black, 1);
    render_rect(_l + 1, _top + 1, _w - 2, _h - 2, _col, 1);
    render_rect(_l + 1, _y - 4, _w - 2, 3, _T.sdark[_i], 1);
}

/// @function dev_rtest_draw_above()
/// @description ABOVE pass: translucent canopy.
function dev_rtest_draw_above() {
    // a translucent "canopy" that is always drawn over entities (ABOVE pass)
    render_rect(140, 120, 160, 48, make_colour_rgb(40, 90, 50), 0.55);
    render_rect_outline(140, 120, 160, 48, make_colour_rgb(70, 140, 80), 0.8);
}

/// @function dev_rtest_draw_world_ui()
/// @description WORLD_UI pass: aim line and crosshair.
function dev_rtest_draw_world_ui() {
    var _T = global.__rtest;
    if (!_T.aim_ok) return;
    var _col = draw_get_colour();
    var _px = floor(_T.sx[0] + 0.5);
    var _py = floor(_T.sy[0] + 0.5) - 7;
    var _ax = floor(_T.aim_x + 0.5);
    var _ay = floor(_T.aim_y + 0.5);
    draw_set_colour(make_colour_rgb(250, 230, 120));
    draw_line(_px, _py, _ax, _ay);
    draw_set_colour(_col);
    render_rect(_ax - 3, _ay, 7, 1, c_white, 1);
    render_rect(_ax, _ay - 3, 1, 7, c_white, 1);
}

/// @function dev_rtest_draw_gui()
/// @description GUI pass: readouts.
function dev_rtest_draw_gui() {
    var _T = global.__rtest;
    var _font = draw_get_font();
    var _col = draw_get_colour();
    var _alpha = draw_get_alpha();
    var _ha = draw_get_halign();
    var _va = draw_get_valign();
    draw_set_font(-1);
    draw_set_halign(fa_left);
    draw_set_valign(fa_top);
    var _n = array_length(_T.lines);
    render_rect(4, 4, min(render_gui_w() - 8, 860), _n * 16 + 8, c_black, 0.6);
    draw_set_alpha(1);
    draw_set_colour(c_white);
    for (var _i = 0; _i < _n; _i++) draw_text(10, 8 + _i * 16, _T.lines[_i]);

    if (_T.ui_pushed) {
        // anchored to the logical GUI centre (never to 960x540)
        var _w = 420;
        var _h = 88;
        var _x = (render_gui_w() - _w) div 2;
        var _y = (render_gui_h() - _h) div 2;
        render_rect(_x, _y, _w, _h, make_colour_rgb(20, 20, 30), 0.92);
        render_rect_outline(_x, _y, _w, _h, make_colour_rgb(200, 180, 120), 1);
        draw_set_colour(make_colour_rgb(240, 220, 160));
        draw_text(_x + 12, _y + 10, "UI CONTEXT on top - gameplay input is blocked");
        draw_set_colour(c_white);
        draw_text(_x + 12, _y + 32, "ui_accept: " + string(_T.ui_accept_count) + "   ui_nav steps: "
            + string(_T.ui_nav_count) + " (last " + _T.ui_nav_last + ")");
        draw_text(_x + 12, _y + 54, "Esc / Backspace / pad B = pop");
    }
    // GUI mouse marker (valid over the bars too)
    render_rect(floor(render_mouse_gui_x()) - 1, floor(render_mouse_gui_y()) - 1, 3, 3, c_aqua, 0.8);

    draw_set_font(_font);
    draw_set_colour(_col);
    draw_set_alpha(_alpha);
    draw_set_halign(_ha);
    draw_set_valign(_va);
}

/// @function dev_bench_render()
/// @description Boot micro-benchmark: rq submit/sort/dispatch of 500 entries with a no-op drawer (queue
///              overhead only, no drawing). Logs one "bench" line.
function dev_bench_render() {
    var _q = rq_create(4096, 160);
    var _noop = rq_drawer_register("bench_noop", dev_bench__noop);
    var _r = rng_stream_create("bench_rq", 99);
    var _ys = array_create(500, 0);
    for (var _i = 0; _i < 500; _i++) _ys[_i] = rng_int(_r, -150, 420);
    var _reps = 50;
    var _us_submit = 0;
    var _us_sort = 0;
    var _us_disp = 0;
    for (var _k = 0; _k < _reps; _k++) {
        var _t0 = get_timer();
        rq_begin(_q, 0, VIEW_H);
        for (var _j = 0; _j < 500; _j++) rq_submit(_q, _ys[_j], _j, _noop, _j);
        var _t1 = get_timer();
        rq_sort(_q);
        var _t2 = get_timer();
        rq_dispatch(_q);
        var _t3 = get_timer();
        _us_submit += _t1 - _t0;
        _us_sort += _t2 - _t1;
        _us_disp += _t3 - _t2;
    }
    rq_destroy(_q);
    log_info("bench", "rq 500 entries: submit " + string_format(_us_submit / _reps / 1000, 1, 3)
        + " ms | sort " + string_format(_us_sort / _reps / 1000, 1, 3)
        + " ms | dispatch(no-op) " + string_format(_us_disp / _reps / 1000, 1, 3)
        + " ms | sort+dispatch " + string_format((_us_sort + _us_disp) / _reps / 1000, 1, 3) + " ms (budget 0.5)");
}

function dev_bench__noop(_data) { }
