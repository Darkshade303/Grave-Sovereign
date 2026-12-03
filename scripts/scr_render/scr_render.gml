// scr_render (IDE folder Render) — window/scale layout (integer world scale + letterbox, integer GUI scale),
// application-surface presentation, coordinate conversions, mouse coordinates, ordered render passes, 1-px helpers.
// Owner: Step 03. Docs: docs/systems/camera_render.md.
// Dependency rule: may call util_, log_, assert_, evt_, input_ (fullscreen action), cam_ (view position), rq_.
//
// Frame flow (obj_game):
//   Step:      input_update() -> render_update_window() -> game logic -> cam_update() -> render_update_mouse()
//   Draw:      render_draw_world()    (passes GROUND..WORLD_UI into application_surface, 480x270, camera view)
//   Post Draw: render_present()       (black bars + application_surface at integer scale, nearest neighbour)
//   Draw GUI:  render_draw_gui()      (GUI pass; logical GUI size = window / gui_scale)

/// Fixed pass order. Append only (before COUNT); never reorder.
enum RenderPass { GROUND, SHADOWS, ENTITIES, ABOVE, LIGHTING, WORLD_UI, GUI, COUNT }

// =====================================================================================
// Init / shutdown
// =====================================================================================

/// @function render_init(rq_capacity, rq_margin)
/// @description Creates the layout, the y-sort queue, the 1x1 white pixel sprite, and takes over drawing of
///              the application surface. obj_game passes the tunables (render.* in balance.json).
function render_init(_rq_capacity, _rq_margin) {
    global.__render = {
        L: render_layout_create(),        // current layout (window, scale, bars, GUI)
        win_w_last: -1, win_h_last: -1,
        gui_scale_override: 0,            // 0 = automatic. TODO(step-79): settings UI sets this
        window_mult: 0,                   // last windowed multiple requested (0 = none yet)
        pending_mult: 0,                  // multiple to apply once fullscreen has been left
        center_wait: 0,
        passes: array_create(RenderPass.COUNT),
        pass_names: ["ground", "shadows", "entities", "above", "lighting", "world_ui", "gui"],
        rq: rq_create(_rq_capacity, _rq_margin),
        rq_submit_us: 0, rq_sort_us: 0, rq_dispatch_us: 0,
        px_sprite: -1,
        mouse_win_x: 0, mouse_win_y: 0, mouse_view_x: 0, mouse_view_y: 0,
        mouse_world_x: 0, mouse_world_y: 0, mouse_gui_x: 0, mouse_gui_y: 0, mouse_outside: true,
        gui_warned: false
    };
    var _R = global.__render;
    for (var _p = 0; _p < RenderPass.COUNT; _p++) _R.passes[_p] = [];

    application_surface_draw_enable(false);     // render_present draws it (Post Draw)
    render__ensure_app_surface();

    // 1x1 white pixel: filled draw_rectangle() with zero width/height draws nothing, so exact 1-px lines and
    // rectangles stretch this sprite. Owner: render; freed in render_shutdown. Stays with render (Step 05 decision).
    var _surf = surface_create(1, 1);
    if (surface_exists(_surf)) {
        dev_count_create(DevRes.SURFACE, 4);
        surface_set_target(_surf);
        draw_clear_alpha(c_white, 1);
        surface_reset_target();
        _R.px_sprite = sprite_create_from_surface(_surf, 0, 0, 1, 1, false, false, 0, 0);
        if (sprite_exists(_R.px_sprite)) dev_count_create(DevRes.SPRITE, 4);
        surface_free(_surf);
        dev_count_destroy(DevRes.SURFACE, 4);
    }
    render_update_window();
    log_info("render", "init: rq capacity " + string(_rq_capacity) + ", margin " + string(_rq_margin));
}

/// @function render_shutdown()
/// @description Frees the y-sort queue's ds_list and the pixel sprite; restores automatic app-surface drawing.
function render_shutdown() {
    var _R = global.__render;
    rq_destroy(_R.rq);
    if (sprite_exists(_R.px_sprite)) {
        sprite_delete(_R.px_sprite);
        dev_count_destroy(DevRes.SPRITE, 4);
    }
    _R.px_sprite = -1;
    application_surface_draw_enable(true);
    log_info("render", "shutdown");
}

// =====================================================================================
// Layout (pure maths; selftests call render_layout_compute directly)
// =====================================================================================

/// @function render_layout_create()
/// @returns {Struct} Layout {win_w, win_h, scale, off_x, off_y, gui_scale, gui_w, gui_h}
function render_layout_create() {
    return { win_w: VIEW_W, win_h: VIEW_H, scale: 1, off_x: 0, off_y: 0, gui_scale: 1, gui_w: VIEW_W, gui_h: VIEW_H };
}

/// @function render_layout_compute(win_w, win_h, gui_override, out)
/// @description World scale S = max(1, min(floor(W/480), floor(H/270))), view centred (bars = floor of half the
///              leftover). GUI scale = override, or max(1, floor(min(W/960, H/540))); logical GUI = W/gs x H/gs
///              (floored). Writes into out (no allocation) and returns it.
/// @returns {Struct} out
function render_layout_compute(_w, _h, _gui_override, _out) {
    _w = max(1, floor(_w));
    _h = max(1, floor(_h));
    var _s = max(1, min(_w div VIEW_W, _h div VIEW_H));
    var _gs = (_gui_override >= 1) ? floor(_gui_override) : max(1, floor(min(_w / GUI_REF_W, _h / GUI_REF_H)));
    _out.win_w = _w;
    _out.win_h = _h;
    _out.scale = _s;
    _out.off_x = (_w - VIEW_W * _s) div 2;    // negative only if the window is smaller than 480x270 (scale 1)
    _out.off_y = (_h - VIEW_H * _s) div 2;
    _out.gui_scale = _gs;
    _out.gui_w = _w div _gs;
    _out.gui_h = _h div _gs;
    return _out;
}

// =====================================================================================
// Window handling (each Step, right after input_update)
// =====================================================================================

/// @function render_update_window()
/// @description Handles the fullscreen action (F11), pending windowed sizes, window centring, and polls the
///              window size; on change recomputes the layout, applies the GUI scale and emits render_scale_changed.
function render_update_window() {
    var _R = global.__render;
    if (input_pressed("fullscreen")) {
        var _was_fs = window_get_fullscreen();
        window_set_fullscreen(!_was_fs);
        log_info("render", "fullscreen " + (_was_fs ? "off" : "on") + " requested (F11)");
    }
    if (_R.pending_mult > 0 && !window_get_fullscreen()) {
        var _m = _R.pending_mult;
        _R.pending_mult = 0;
        render__apply_window_mult(_m);
    }
    if (_R.center_wait > 0) {
        _R.center_wait -= 1;
        if (_R.center_wait == 0 && !window_get_fullscreen()) window_center();
    }
    var _w = window_get_width();
    var _h = window_get_height();
    if (_w > 0 && _h > 0 && (_w != _R.win_w_last || _h != _R.win_h_last)) {
        _R.win_w_last = _w;
        _R.win_h_last = _h;
        render_layout_compute(_w, _h, _R.gui_scale_override, _R.L);
        render__apply_gui();
        var _L = _R.L;
        log_info("render", "window " + string(_w) + "x" + string(_h) + " -> scale " + string(_L.scale)
            + ", bars " + string(_L.off_x) + "/" + string(_L.off_y) + ", gui_scale " + string(_L.gui_scale)
            + ", gui " + string(_L.gui_w) + "x" + string(_L.gui_h));
        var _p = evt_scratch();
        _p.scale = _L.scale;
        _p.off_x = _L.off_x;
        _p.off_y = _L.off_y;
        _p.win_w = _w;
        _p.win_h = _h;
        _p.gui_scale = _L.gui_scale;
        _p.gui_w = _L.gui_w;
        _p.gui_h = _L.gui_h;
        evt_emit("render_scale_changed", _p);
    }
    render__ensure_app_surface();
}

/// Applies the GUI scale: the GUI layer covers the whole window at an integer scale, origin at the window's
/// top-left, so GUI pixel (gx, gy) = window pixel (gx * gui_scale, gy * gui_scale).
function render__apply_gui() {
    var _R = global.__render;
    var _gs = _R.L.gui_scale;
    display_set_gui_maximise(_gs, _gs, 0, 0);
    var _gw = display_get_gui_width();
    if (abs(_gw - _R.L.win_w / _gs) > 1 && !_R.gui_warned) {
        _R.gui_warned = true;
        log_warn("render", "GUI width " + string(_gw) + " differs from window/gui_scale " + string(_R.L.win_w / _gs)
            + " (display_set_gui_maximise behaves differently than expected)");
    }
}

/// Keeps the application surface at exactly VIEW_W x VIEW_H (the runtime may resize it on room start).
function render__ensure_app_surface() {
    if (!surface_exists(application_surface)) return;
    if (surface_get_width(application_surface) != VIEW_W || surface_get_height(application_surface) != VIEW_H) {
        surface_resize(application_surface, VIEW_W, VIEW_H);
    }
}

/// @function render_window_best_multiple()
/// @returns {Real} Largest integer multiple (1..4) of 480x270 that fits 90% of the desktop
function render_window_best_multiple() {
    var _s = floor(min((display_get_width() * 0.9) / VIEW_W, (display_get_height() * 0.9) / VIEW_H));
    return clamp(_s, 1, 4);
}

/// @function render_window_set_multiple(k)
/// @description Windowed size k x (480x270), centred. Leaves fullscreen first if needed (applied next Steps).
function render_window_set_multiple(_k) {
    var _R = global.__render;
    _k = clamp(floor(_k), 1, 8);
    _R.window_mult = _k;
    if (window_get_fullscreen()) {
        window_set_fullscreen(false);
        _R.pending_mult = _k;
        return;
    }
    render__apply_window_mult(_k);
}

function render__apply_window_mult(_k) {
    var _R = global.__render;
    var _w = VIEW_W * _k;
    var _h = VIEW_H * _k;
    if (_w > display_get_width() || _h > display_get_height()) {
        log_warn("render", "window " + string(_w) + "x" + string(_h) + " is larger than the desktop "
            + string(display_get_width()) + "x" + string(display_get_height()));
    }
    window_set_size(_w, _h);
    _R.center_wait = 2;     // the new size applies at the end of the frame; centre afterwards
    log_info("render", "window multiple " + string(_k) + "x requested");
}

/// @function render_window_multiple()
/// @returns {Real} Last requested windowed multiple (0 if none)
function render_window_multiple() {
    return global.__render.window_mult;
}

/// @function render_set_gui_scale_override(n)
/// @description 0 = automatic; n >= 1 forces that GUI scale. TODO(step-79): exposed in the settings screen.
function render_set_gui_scale_override(_n) {
    var _R = global.__render;
    _R.gui_scale_override = max(0, floor(_n));
    _R.win_w_last = -1;     // force a recompute next Step
}

// =====================================================================================
// Layout accessors
// =====================================================================================

/// @function render_scale()
/// @returns {Real} Integer world scale S
function render_scale() { return global.__render.L.scale; }
/// @function render_offset_x()
/// @returns {Real} Left bar width in window px
function render_offset_x() { return global.__render.L.off_x; }
/// @function render_offset_y()
/// @returns {Real} Top bar height in window px
function render_offset_y() { return global.__render.L.off_y; }
/// @function render_window_w()
/// @returns {Real}
function render_window_w() { return global.__render.L.win_w; }
/// @function render_window_h()
/// @returns {Real}
function render_window_h() { return global.__render.L.win_h; }
/// @function render_gui_w()
/// @returns {Real} Logical GUI width (anchor UI to this, never to 960)
function render_gui_w() { return global.__render.L.gui_w; }
/// @function render_gui_h()
/// @returns {Real} Logical GUI height
function render_gui_h() { return global.__render.L.gui_h; }
/// @function render_gui_scale()
/// @returns {Real} Integer GUI scale (window px per GUI px)
function render_gui_scale() { return global.__render.L.gui_scale; }

// =====================================================================================
// Coordinate conversions (window = client-area pixels; view = 0..480 x 0..270; world = view + camera;
// gui = window / gui_scale). Pure arithmetic on the current layout; no allocation.
// =====================================================================================

/// @function render_win_to_view_x(wx)
/// @returns {Real}
function render_win_to_view_x(_wx) { var _L = global.__render.L; return (_wx - _L.off_x) / _L.scale; }
/// @function render_win_to_view_y(wy)
/// @returns {Real}
function render_win_to_view_y(_wy) { var _L = global.__render.L; return (_wy - _L.off_y) / _L.scale; }
/// @function render_view_to_win_x(vx)
/// @returns {Real}
function render_view_to_win_x(_vx) { var _L = global.__render.L; return _L.off_x + _vx * _L.scale; }
/// @function render_view_to_win_y(vy)
/// @returns {Real}
function render_view_to_win_y(_vy) { var _L = global.__render.L; return _L.off_y + _vy * _L.scale; }
/// @function render_win_to_gui_x(wx)
/// @returns {Real}
function render_win_to_gui_x(_wx) { return _wx / global.__render.L.gui_scale; }
/// @function render_win_to_gui_y(wy)
/// @returns {Real}
function render_win_to_gui_y(_wy) { return _wy / global.__render.L.gui_scale; }
/// @function render_gui_to_win_x(gx)
/// @returns {Real}
function render_gui_to_win_x(_gx) { return _gx * global.__render.L.gui_scale; }
/// @function render_gui_to_win_y(gy)
/// @returns {Real}
function render_gui_to_win_y(_gy) { return _gy * global.__render.L.gui_scale; }
/// @function render_world_to_win_x(x)
/// @returns {Real} Window x of a world x through the applied (pixel-snapped) camera
function render_world_to_win_x(_x) { return render_view_to_win_x(_x - cam_view_x()); }
/// @function render_world_to_win_y(y)
/// @returns {Real}
function render_world_to_win_y(_y) { return render_view_to_win_y(_y - cam_view_y()); }
/// @function render_win_to_world_x(wx)
/// @returns {Real}
function render_win_to_world_x(_wx) { return render_win_to_view_x(_wx) + cam_view_x(); }
/// @function render_win_to_world_y(wy)
/// @returns {Real}
function render_win_to_world_y(_wy) { return render_win_to_view_y(_wy) + cam_view_y(); }
/// @function render_world_to_gui_x(x)
/// @returns {Real} GUI x of a world point (e.g. a name tag drawn in the GUI pass)
function render_world_to_gui_x(_x) { return render_win_to_gui_x(render_world_to_win_x(_x)); }
/// @function render_world_to_gui_y(y)
/// @returns {Real}
function render_world_to_gui_y(_y) { return render_win_to_gui_y(render_world_to_win_y(_y)); }

/// @function render_win_outside(wx, wy)
/// @returns {Bool} True if the window point is over the black bars (outside the scaled world view)
function render_win_outside(_wx, _wy) {
    var _L = global.__render.L;
    return (_wx < _L.off_x) || (_wy < _L.off_y)
        || (_wx >= _L.off_x + VIEW_W * _L.scale) || (_wy >= _L.off_y + VIEW_H * _L.scale);
}

// =====================================================================================
// Mouse (computed once per Step, after cam_update)
// =====================================================================================

/// @function render_update_mouse()
/// @description Window mouse (window_mouse_get_x/y, not mouse_x) -> view, world, GUI, outside flag.
function render_update_mouse() {
    var _R = global.__render;
    var _wx = window_mouse_get_x();
    var _wy = window_mouse_get_y();
    _R.mouse_win_x = _wx;
    _R.mouse_win_y = _wy;
    _R.mouse_view_x = render_win_to_view_x(_wx);
    _R.mouse_view_y = render_win_to_view_y(_wy);
    _R.mouse_world_x = _R.mouse_view_x + cam_view_x();
    _R.mouse_world_y = _R.mouse_view_y + cam_view_y();
    _R.mouse_gui_x = render_win_to_gui_x(_wx);
    _R.mouse_gui_y = render_win_to_gui_y(_wy);
    _R.mouse_outside = render_win_outside(_wx, _wy);
}

/// @function render_mouse_win_x()
/// @returns {Real}
function render_mouse_win_x() { return global.__render.mouse_win_x; }
/// @function render_mouse_win_y()
/// @returns {Real}
function render_mouse_win_y() { return global.__render.mouse_win_y; }
/// @function render_mouse_world_x()
/// @returns {Real} Only meaningful when render_mouse_outside() is false
function render_mouse_world_x() { return global.__render.mouse_world_x; }
/// @function render_mouse_world_y()
/// @returns {Real}
function render_mouse_world_y() { return global.__render.mouse_world_y; }
/// @function render_mouse_view_x()
/// @returns {Real}
function render_mouse_view_x() { return global.__render.mouse_view_x; }
/// @function render_mouse_view_y()
/// @returns {Real}
function render_mouse_view_y() { return global.__render.mouse_view_y; }
/// @function render_mouse_gui_x()
/// @returns {Real} Valid everywhere in the window (the GUI covers the bars too)
function render_mouse_gui_x() { return global.__render.mouse_gui_x; }
/// @function render_mouse_gui_y()
/// @returns {Real}
function render_mouse_gui_y() { return global.__render.mouse_gui_y; }
/// @function render_mouse_outside()
/// @returns {Bool} True over the black bars (world coordinates invalid)
function render_mouse_outside() { return global.__render.mouse_outside; }

// =====================================================================================
// Passes
// =====================================================================================

/// @function render_register(pass, owner, fn, [order])
/// @description Adds a draw callback fn() to a pass; lower order first, equal order in registration order.
///              ENTITIES callbacks must only rq_submit (the queue draws them y-sorted); all others draw directly
///              and restore any draw state they change. Register once at init (no closures per frame).
function render_register(_pass, _owner, _fn, _order = 0) {
    var _R = global.__render;
    if (!assert_true(is_numeric(_pass) && _pass >= 0 && _pass < RenderPass.COUNT, "render_register: bad pass " + string(_pass))) return;
    var _list = _R.passes[_pass];
    var _i = array_length(_list);
    while (_i > 0 && _list[_i - 1].order > _order) _i -= 1;
    array_insert(_list, _i, { owner: _owner, fn: _fn, order: _order });
}

/// @function render_unregister_owner(owner)
/// @returns {Real} Callbacks removed
function render_unregister_owner(_owner) {
    var _R = global.__render;
    var _count = 0;
    for (var _p = 0; _p < RenderPass.COUNT; _p++) {
        var _list = _R.passes[_p];
        for (var _i = array_length(_list) - 1; _i >= 0; _i--) {
            if (_list[_i].owner == _owner) { array_delete(_list, _i, 1); _count += 1; }
        }
    }
    return _count;
}

/// @function render_pass_count(pass)
/// @returns {Real} Callbacks registered on a pass
function render_pass_count(_pass) {
    return array_length(global.__render.passes[_pass]);
}

/// Runs every callback of one pass.
function render__run_pass(_R, _pass) {
    var _list = _R.passes[_pass];
    var _n = array_length(_list);
    for (var _i = 0; _i < _n; _i++) _list[_i].fn();
}

/// @function render_draw_world()
/// @description obj_game Draw event: GROUND, SHADOWS, ENTITIES (submit -> y-sort -> dispatch), ABOVE,
///              LIGHTING (stub, TODO(step-12)), WORLD_UI — all in world space inside the application surface.
function render_draw_world() {
    var _R = global.__render;
    render__run_pass(_R, RenderPass.GROUND);
    render__run_pass(_R, RenderPass.SHADOWS);
    var _q = _R.rq;
    var _t0 = get_timer();
    rq_begin(_q, cam_view_y(), cam_view_y() + VIEW_H);
    render__run_pass(_R, RenderPass.ENTITIES);
    var _t1 = get_timer();
    rq_sort(_q);
    var _t2 = get_timer();
    rq_dispatch(_q);
    var _t3 = get_timer();
    _R.rq_submit_us = _t1 - _t0;
    _R.rq_sort_us = _t2 - _t1;
    _R.rq_dispatch_us = _t3 - _t2;
    render__run_pass(_R, RenderPass.ABOVE);
    render__run_pass(_R, RenderPass.LIGHTING);
    render__run_pass(_R, RenderPass.WORLD_UI);
}

/// @function render_draw_gui()
/// @description obj_game Draw GUI event: the GUI pass (logical GUI coordinates).
function render_draw_gui() {
    render__run_pass(global.__render, RenderPass.GUI);
}

/// @function render_present()
/// @description obj_game Post Draw event: black bars, then the 480x270 application surface at integer scale S
///              with nearest-neighbour sampling and blending off (opaque copy). Restores GPU state.
function render_present() {
    var _L = global.__render.L;
    draw_clear(c_black);
    if (!surface_exists(application_surface)) return;
    var _filter = gpu_get_tex_filter();
    var _blend = gpu_get_blendenable();
    gpu_set_tex_filter(false);
    gpu_set_blendenable(false);
    draw_surface_ext(application_surface, _L.off_x, _L.off_y, _L.scale, _L.scale, 0, c_white, 1);
    gpu_set_blendenable(_blend);
    gpu_set_tex_filter(_filter);
}

/// @function render_rq()
/// @returns {Struct} The game's y-sort queue (for stats; systems submit through ENTITIES callbacks)
function render_rq() { return global.__render.rq; }

/// @function render_rq_us()
/// @returns {Struct} Reused stats struct {submit, sort, dispatch} in microseconds for the last frame
function render_rq_us() {
    static _out = { submit: 0, sort: 0, dispatch: 0 };
    var _R = global.__render;
    _out.submit = _R.rq_submit_us;
    _out.sort = _R.rq_sort_us;
    _out.dispatch = _R.rq_dispatch_us;
    return _out;
}

// =====================================================================================
// Pixel helpers (exact 1-px coverage)
// =====================================================================================

/// @function render_px_sprite()
/// @returns {Asset.GMSprite} 1x1 white sprite (or -1 if it could not be created)
function render_px_sprite() { return global.__render.px_sprite; }

/// @function render_rect(x, y, w, h, colour, alpha)
/// @description Filled rectangle covering exactly w x h pixels from (x, y). Positions are pixel-snapped.
function render_rect(_x, _y, _w, _h, _col, _alpha) {
    var _spr = global.__render.px_sprite;
    if (_w <= 0 || _h <= 0 || _spr < 0) return;
    draw_sprite_ext(_spr, 0, floor(_x + 0.5), floor(_y + 0.5), _w, _h, 0, _col, _alpha);
}

/// @function render_rect_outline(x, y, w, h, colour, alpha)
/// @description 1-px outline of a w x h rectangle from (x, y).
function render_rect_outline(_x, _y, _w, _h, _col, _alpha) {
    if (_w <= 0 || _h <= 0) return;
    render_rect(_x, _y, _w, 1, _col, _alpha);
    if (_h > 1) render_rect(_x, _y + _h - 1, _w, 1, _col, _alpha);
    if (_h > 2) {
        render_rect(_x, _y + 1, 1, _h - 2, _col, _alpha);
        if (_w > 1) render_rect(_x + _w - 1, _y + 1, 1, _h - 2, _col, _alpha);
    }
}
