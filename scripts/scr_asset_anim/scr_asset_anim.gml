// scr_asset_anim (IDE folder Assets) — animation handles and the AnimPlayer struct. Owner: Step 05.
// Docs: docs/systems/art.md. Timing: frame = floor(elapsed_steps * fps * DT) from total elapsed time (no drift);
// frame events and hit-frames fire exactly once per pass; update allocates nothing.
// Animation state machines (idle -> walk -> attack) are Step 15; this is only the player.

/// Animation handle for a key (stable for the session; created on first use).
function asset__anim_in(_S, _key) {
    var _a = _S.a_index[$ _key];
    if (_a != undefined) return _a;
    _a = _S.a_count;
    _S.a_count += 1;
    _S.a_index[$ _key] = _a;
    array_push(_S.a_key, _key);
    array_push(_S.a_frames, []);
    array_push(_S.a_fps, 1);
    array_push(_S.a_loop, true);
    array_push(_S.a_ev, []);
    array_push(_S.a_ok, false);
    asset__anim_bind(_S, _a);
    return _a;
}

/// Binds one animation handle to its current definition (or to a 1-frame placeholder if the key is missing).
function asset__anim_bind(_S, _a) {
    var _key = _S.a_key[_a];
    var _def = _S.anim_def[$ _key];
    if (_def == undefined) {
        _S.a_frames[_a] = [asset__frame_in(_S, _key, "")];     // missing: one placeholder frame, logged once
        _S.a_fps[_a] = 1;
        _S.a_loop[_a] = true;
        _S.a_ev[_a] = [0];
        _S.a_ok[_a] = false;
        return;
    }
    var _keys = _def.frames;
    var _n = array_length(_keys);
    var _hs = array_create(_n, -1);
    var _ev = array_create(_n, 0);                      // per frame: 0 or an array of event names
    for (var _i = 0; _i < _n; _i++) _hs[_i] = asset__frame_in(_S, _keys[_i], "");
    var _hits = data_get(_def, "hit_frames", []);
    for (var _h = 0; _h < array_length(_hits); _h++) {
        var _f = _hits[_h];
        if (!is_array(_ev[_f])) _ev[_f] = [];
        array_push(_ev[_f], "hit");
    }
    var _evs = data_get(_def, "events", []);
    for (var _e = 0; _e < array_length(_evs); _e++) {
        var _f2 = _evs[_e].frame;
        if (!is_array(_ev[_f2])) _ev[_f2] = [];
        array_push(_ev[_f2], _evs[_e].name);
    }
    _S.a_frames[_a] = _hs;
    _S.a_fps[_a] = _def[$ "fps"];                      // [$ ] accessor: `fps` is a read-only built-in
    _S.a_loop[_a] = _def.loop;
    _S.a_ev[_a] = _ev;
    _S.a_ok[_a] = true;
}

/// Rebinds every animation handle after a reload.
function asset__anims_rebind(_S) {
    for (var _a = 0; _a < _S.a_count; _a++) asset__anim_bind(_S, _a);
}

/// @function asset_anim(key)
/// @description Resolves an animation key ("category/name/anim_dir") once to a stable handle. A missing key gives
///              a 1-frame placeholder animation (logged once); `reload art` may fill it in later.
/// @returns {Real} Animation handle
function asset_anim(_key) {
    return asset__anim_in(global.__asset, _key);
}

/// @function asset_anim_exists(key)
/// @returns {Bool} True if the animation is defined by a loaded manifest (creates no handle)
function asset_anim_exists(_key) {
    return variable_struct_exists(global.__asset.anim_def, _key);
}

/// @function asset_anim_length(a)
/// @returns {Real} Frame count of an animation handle (0 if invalid)
function asset_anim_length(_a) {
    var _S = global.__asset;
    return (_a >= 0 && _a < _S.a_count) ? array_length(_S.a_frames[_a]) : 0;
}

/// @function asset_anim_frame_at(a, seconds)
/// @returns {Real} Frame handle of a looping animation at a time (-1 if invalid). Step 23 (beams).
function asset_anim_frame_at(_a, _secs) {
    var _n = asset_anim_length(_a);
    return (_n <= 0) ? -1 : global.__asset.a_frames[_a][floor(max(0, _secs) * asset_anim_fps(_a)) mod _n];
}

/// @function asset_anim_fps(a)
/// @returns {Real} Frames per second of an animation handle (0 if invalid)
function asset_anim_fps(_a) {
    var _S = global.__asset;
    return (_a >= 0 && _a < _S.a_count) ? _S.a_fps[_a] : 0;
}

/// @function AnimPlayer()
/// @description Plays one animation handle. Create once per owner (actor, fx); call update() once per Step and
///              draw() in Draw. Set `on_event` once to a method fn(name, frame_index) to receive frame events and
///              "hit" for hit-frames (fired exactly once per pass, also when a Step skips frames). No allocation
///              per Step.
function AnimPlayer() constructor {
    anim = -1;            // animation handle
    ticks = 0;            // Steps elapsed since play (scaled by speed)
    rate = 1;             // playback speed multiplier (not `speed`: GameMaker built-in name)
    looping = true;       // from the animation, or forced by play(_, once)
    finished = false;     // once-mode: true after the last frame has played its full duration
    last_abs = -1;        // last absolute frame number processed (events)
    index = 0;            // current frame index
    on_event = undefined; // fn(name, frame_index), set once by the owner

    /// Starts (or restarts) an animation. once: undefined = the animation's loop flag, true = play once,
    /// false = loop. restart false keeps the time when the same animation is already playing.
    static play = function(_anim, _once = undefined, _restart = true) {
        if (!_restart && _anim == anim && !finished) return;
        var _S = global.__asset;
        anim = _anim;
        ticks = 0;
        last_abs = -1;
        index = 0;
        finished = false;
        looping = (_once == undefined) ? ((_anim >= 0 && _anim < _S.a_count) ? _S.a_loop[_anim] : true) : !_once;
    };

    /// One Step of playback (DT seconds x rate).
    static update = function() {
        advance(rate);
    };

    /// Advances by a number of Steps (may be fractional). Fires events for every frame entered, at most one pass.
    static advance = function(_steps) {
        if (finished) return;
        var _S = global.__asset;
        if (anim < 0 || anim >= _S.a_count) return;
        var _n = array_length(_S.a_frames[anim]);
        if (_n <= 0) return;
        ticks += _steps;
        var _abs = floor(ticks * _S.a_fps[anim] * DT + ASSET_EPS);
        if (_abs == last_abs) return;
        var _k0 = max(last_abs + 1, _abs - _n + 1);
        last_abs = _abs;
        var _evs = _S.a_ev[anim];
        for (var _k = _k0; _k <= _abs; _k++) {
            if (!looping && _k >= _n) { finished = true; break; }
            var _i = looping ? (_k mod _n) : _k;
            var _list = _evs[_i];
            if (is_array(_list) && on_event != undefined) {
                for (var _e = 0; _e < array_length(_list); _e++) on_event(_list[_e], _i);
            }
        }
        index = looping ? (_abs mod _n) : min(_abs, _n - 1);
    };

    /// Current frame handle (for asset_draw / anchors).
    static frame = function() {
        var _S = global.__asset;
        if (anim < 0 || anim >= _S.a_count) return -1;
        var _fr = _S.a_frames[anim];
        return (index < array_length(_fr)) ? _fr[index] : -1;
    };

    /// Draws the current frame (Draw events only).
    static draw = function(_x, _y, _flip = false, _col = c_white, _alpha = 1, _scale = 1) {
        asset_draw(frame(), _x, _y, _flip, _col, _alpha, _scale);
    };
}
