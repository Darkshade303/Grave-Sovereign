// scr_cam (IDE folder Render) — camera follow (exponential smoothing), bounds clamp, trauma shake, pixel snap.
// Owner: Step 03. Docs: docs/systems/camera_render.md (§ camera).
// Dependency rule: may call util_, log_, assert_, rng_ (cosmetic stream only). obj_game passes the tunables
// (camera.* in balance.json).
//
// The camera works on its CENTRE (cx, cy). Each Step (after game logic): smooth towards the target, clamp to
// bounds, add shake, then the top-left view position is rounded to whole pixels and applied to view_camera[0].
// Zoom is locked at 1x (view 480x270); any future zoom must be integer-only.

/// @function cam_init(follow_k, shake_decay, shake_max_px)
/// @param {Real} _k Follow stiffness k in pos += (target - pos) * (1 - e^(-k*DT)) (10)
/// @param {Real} _decay Trauma lost per second (1.5)
/// @param {Real} _max_px Shake offset at trauma 1 (offset = max_px * trauma^2 * random[-1,1])
function cam_init(_k, _decay, _max_px) {
    global.__cam = {
        cx: VIEW_W / 2, cy: VIEW_H / 2, tx: VIEW_W / 2, ty: VIEW_H / 2,
        k: _k, alpha: 1 - exp(-_k * DT),
        smoothing: true,
        has_bounds: false, bx0: 0, by0: 0, bx1: VIEW_W, by1: VIEW_H,
        trauma: 0, decay: _decay, max_px: _max_px,
        shake_x: 0, shake_y: 0,
        view_x: 0, view_y: 0,
        zoom: 1,
        update_us: 0
    };
    cam__apply();
    log_info("cam", "init: k " + string(_k) + ", shake decay " + string(_decay) + "/s, max " + string(_max_px) + " px");
}

/// @function cam_set_target(x, y)
/// @description World point the camera centre follows.
function cam_set_target(_x, _y) {
    global.__cam.tx = _x;
    global.__cam.ty = _y;
}

/// @function cam_snap(x, y)
/// @description Jumps the camera centre (and target) to a point with no smoothing (teleports, map loads).
function cam_snap(_x, _y) {
    var _C = global.__cam;
    _C.tx = _x; _C.ty = _y;
    _C.cx = _x; _C.cy = _y;
    cam__clamp(_C);
    cam__apply();
}

/// @function cam_set_bounds(x0, y0, x1, y1)
/// @description World rectangle the view must stay inside; a map smaller than the view is centred.
function cam_set_bounds(_x0, _y0, _x1, _y1) {
    var _C = global.__cam;
    _C.has_bounds = true;
    _C.bx0 = min(_x0, _x1); _C.by0 = min(_y0, _y1);
    _C.bx1 = max(_x0, _x1); _C.by1 = max(_y0, _y1);
}

/// @function cam_clear_bounds()
function cam_clear_bounds() {
    global.__cam.has_bounds = false;
}

/// @function cam_set_smoothing(on)
function cam_set_smoothing(_on) {
    global.__cam.smoothing = _on;
}

/// @function cam_get_smoothing()
/// @returns {Bool}
function cam_get_smoothing() {
    return global.__cam.smoothing;
}

/// @function cam_set_follow_k(k)
/// @description Step 16: follow stiffness (pos += (target - pos) * (1 - e^(-k*DT))); time constant = 1 / k seconds.
function cam_set_follow_k(_k) {
    var _C = global.__cam;
    _C.k = max(0.0001, _k);
    _C.alpha = 1 - exp(-_C.k * DT);
}

/// @function cam_set_zoom(zoom)
/// @description Step 37 (cutscenes): 1 or 2, integer only. The caller restores 1.
function cam_set_zoom(_z) {
    var _C = global.__cam;
    _C.zoom = (_z >= 2) ? 2 : 1;
    var _cam = view_camera[0];
    if (_cam != -1) camera_set_view_size(_cam, VIEW_W div _C.zoom, VIEW_H div _C.zoom);
    cam__apply();
}

/// @function cam_shake(amount)
/// @description Adds trauma (0..1, clamped). Offset grows with trauma^2; trauma decays linearly.
function cam_shake(_amount) {
    var _C = global.__cam;
    _C.trauma = clamp(_C.trauma + _amount, 0, 1);
}

/// @function cam_trauma()
/// @returns {Real}
function cam_trauma() {
    return global.__cam.trauma;
}

/// Clamps the centre to the bounds (centres on an axis where the map is smaller than the view).
function cam__clamp(_C) {
    if (!_C.has_bounds) return;
    var _hw = VIEW_W / 2;
    var _hh = VIEW_H / 2;
    if (_C.bx1 - _C.bx0 <= VIEW_W) _C.cx = (_C.bx0 + _C.bx1) / 2;
    else _C.cx = clamp(_C.cx, _C.bx0 + _hw, _C.bx1 - _hw);
    if (_C.by1 - _C.by0 <= VIEW_H) _C.cy = (_C.by0 + _C.by1) / 2;
    else _C.cy = clamp(_C.cy, _C.by0 + _hh, _C.by1 - _hh);
}

/// Rounds the final top-left to whole pixels (pixel snapping) and applies it to view 0's camera.
function cam__apply() {
    var _C = global.__cam;
    _C.view_x = floor(_C.cx - VIEW_W / 2 + _C.shake_x + 0.5);
    _C.view_y = floor(_C.cy - VIEW_H / 2 + _C.shake_y + 0.5);
    var _cam = view_camera[0];
    if (_cam == -1) return;
    // Step 37: zoom 2 shows the middle half of the logical view; cam_view_x/y keep meaning the full 480x270 rect
    var _z = _C[$ "zoom"] ?? 1;
    camera_set_view_pos(_cam, _C.view_x + ((_z > 1) ? VIEW_W div 4 : 0), _C.view_y + ((_z > 1) ? VIEW_H div 4 : 0));
}

/// @function cam_step(C)
/// @description Pure update of a camera struct by one DT (no view applied). Selftests call it directly.
function cam_step(_C) {
    if (_C.smoothing) {
        _C.cx += (_C.tx - _C.cx) * _C.alpha;
        _C.cy += (_C.ty - _C.cy) * _C.alpha;
    } else {
        _C.cx = _C.tx;
        _C.cy = _C.ty;
    }
    cam__clamp(_C);
    if (_C.trauma > 0) {
        _C.trauma = max(0, _C.trauma - _C.decay * DT);
        var _amp = _C.max_px * _C.trauma * _C.trauma;
        var _r = global.rng.cosmetic;
        _C.shake_x = _amp * rng_range(_r, -1, 1);
        _C.shake_y = _amp * rng_range(_r, -1, 1);
    } else {
        _C.shake_x = 0;
        _C.shake_y = 0;
    }
}

/// @function cam_update()
/// @description Call once per Step after game logic has moved the target.
function cam_update() {
    var _t0 = get_timer();
    cam_step(global.__cam);
    cam__apply();
    global.__cam.update_us = get_timer() - _t0;
}

/// @function cam_view_x()
/// @returns {Real} Applied (whole-pixel) view left in world px
function cam_view_x() { return global.__cam.view_x; }
/// @function cam_view_y()
/// @returns {Real} Applied (whole-pixel) view top in world px
function cam_view_y() { return global.__cam.view_y; }
/// @function cam_center_x()
/// @returns {Real} Unsnapped smoothed centre x
function cam_center_x() { return global.__cam.cx; }
/// @function cam_center_y()
/// @returns {Real}
function cam_center_y() { return global.__cam.cy; }
/// @function cam_update_us()
/// @returns {Real} Microseconds the last cam_update took
function cam_update_us() { return global.__cam.update_us; }
