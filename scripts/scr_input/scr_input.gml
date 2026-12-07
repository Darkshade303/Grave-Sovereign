// scr_input (IDE folder Input) — action-based input: bindings from data/input.json, context stack, buffers,
// auto-repeat, active device, gamepad hot-plug, rebinding data model with persisted overrides.
// Owner: Step 03. Docs: docs/systems/input.md, schema docs/schemas/input.md.
// Dependency rule: may call util_, log_, assert_, data_, evt_ (never render_/cam_). obj_game passes nothing in:
// all input tunables live in input.json "settings".
//
// Game code NEVER reads raw keys: it asks input_pressed("interact"), input_x("move") etc.
// Frame flow (obj_game Step, right after sched_update): input_update() = poll devices into the source table,
// then input__step() = apply queued context changes, evaluate every action, gate by context, buffers, repeat.

#macro INPUT_DATA_FILE          "data/input.json"
#macro INPUT_OVERRIDES_REL      "settings/input_overrides.json"   // under game_save_id (settings, not a save slot)
#macro INPUT_CTX_MAX_DEPTH      8
#macro INPUT_DIGITAL_THRESHOLD  0.5      // axis magnitude that counts as "down" for pressed/held/nav
#macro INPUT_DIAG               0.70710678118

/// Input contexts. Only the top context's actions fire; "system" actions fire in every context. Append only.
enum InputCtx { GAMEPLAY, UI, DIALOGUE, CONSOLE, CUTSCENE, COUNT }
enum InputType { BUTTON, AXIS1, AXIS2 }
enum InputSrcKind { KEY, MOUSE, PAD_BUTTON, PAD_TRIGGER, MOUSE_WHEEL }   // MOUSE_WHEEL: Step 16 (append only)
enum InputDevice { KBM, PAD }

// =====================================================================================
// Init / shutdown
// =====================================================================================

/// @function input_init()
/// @description Builds key maps, loads data/input.json (rows via the data registry, "settings" block directly),
///              applies saved overrides, compiles bindings and scans for already-connected gamepads.
function input_init() {
    global.__input = {
        frame: 0,
        test_mode: false,          // selftests: skip hardware polling, drive sources by hand
        keymap_key: {}, keymap_mouse: {}, keymap_pad: {},
        ctx_names: ["gameplay", "ui", "dialogue", "console", "cutscene"],
        settings: { deadzone: 0.25, trigger_threshold: 0.5, repeat_delay: 21, repeat_interval: 5, mouse_move_px: 3 },
        // source table (one entry per distinct bound key/button; polled once per frame)
        src_index: {}, src_kind: [], src_code: [], src_dev: [], src_down: [], src_prev: [], src_value: [], src_count: 0,
        // flat binding table (built by input__compile_all): source, modifier source, suppressors, value this frame
        b_src: [], b_mod: [], b_sup: [], b_nsup: [], b_val: [], b_count: 0,
        stick_lx: 0, stick_ly: 0, stick_rx: 0, stick_ry: 0,
        // actions
        actions: {}, action_list: [], defaults: {}, overrides: {},
        // context stack (real) and pending view (what the stack will be after queued ops apply)
        ctx_stack: [InputCtx.GAMEPLAY], owner_stack: ["base"],
        pend_ctx: [InputCtx.GAMEPLAY], pend_owner: ["base"],
        ops: [],
        // devices
        device: InputDevice.KBM, pad_index: -1, pad_last_event: "none",
        mouse_wx: 0, mouse_wy: 0,
        mouse_last: -1000000,      // Step 16: input frame of the last mouse move (>= mouse_move_px) or mouse button press
        // stats
        poll_us: 0,
        unknown_warned: {}
    };
    input__build_keymaps();
    input__load_settings();
    data_register_type("input_actions", INPUT_DATA_FILE, input__validate_row);
    input__load_defaults_from_registry();
    input_overrides_load();
    input__compile_all();
    input__report_default_conflicts();

    var _I = global.__input;
    _I.mouse_wx = window_mouse_get_x();
    _I.mouse_wy = window_mouse_get_y();
    var _n = gamepad_get_device_count();
    for (var _p = 0; _p < _n; _p++) {
        if (gamepad_is_connected(_p)) input__pad_discovered(_p);
    }
    log_info("input", "init: " + string(array_length(_I.action_list)) + " actions, "
        + string(_I.src_count) + " sources, pad " + string(_I.pad_index));
}

/// @function input_shutdown()
/// @description Nothing to free (no ds_*/buffers kept); present for symmetry with other systems.
function input_shutdown() {
    log_info("input", "shutdown");
}

// =====================================================================================
// Per-frame update
// =====================================================================================

/// @function input_update()
/// @description Call once per Step before any game logic. Polls devices, then evaluates every action.
function input_update() {
    var _I = global.__input;
    var _t0 = get_timer();
    if (!_I.test_mode) input__poll_devices(_I);
    input__step();
    _I.poll_us = get_timer() - _t0;
}

/// Reads the hardware into the source table and updates the active device. No allocation.
function input__poll_devices(_I) {
    var _pad = _I.pad_index;
    var _pad_ok = (_pad >= 0) && gamepad_is_connected(_pad);
    var _thr = _I.settings.trigger_threshold;
    var _kbm_act = false;
    var _pad_act = false;
    var _n = _I.src_count;
    var _kind = _I.src_kind;
    var _code = _I.src_code;
    var _sdev = _I.src_dev;
    var _down = _I.src_down;
    var _prev = _I.src_prev;
    var _val = _I.src_value;
    for (var _i = 0; _i < _n; _i++) {
        var _was = _down[_i];
        _prev[_i] = _was;
        var _d = false;
        var _v = 0;
        var _kd = _kind[_i];
        if (_kd == InputSrcKind.KEY) _d = keyboard_check(_code[_i]);
        else if (_kd == InputSrcKind.MOUSE) _d = mouse_check_button(_code[_i]);
        else if (_kd == InputSrcKind.MOUSE_WHEEL) _d = (_code[_i] == 0) ? mouse_wheel_up() : mouse_wheel_down();   // one-frame edge
        else if (_kd == InputSrcKind.PAD_BUTTON) _d = _pad_ok && gamepad_button_check(_pad, _code[_i]);
        else {
            _v = _pad_ok ? gamepad_button_value(_pad, _code[_i]) : 0;
            _d = (_v >= _thr);
        }
        if (_kd != InputSrcKind.PAD_TRIGGER) _v = _d ? 1 : 0;
        _down[_i] = _d;
        _val[_i] = _v;
        if (_d && !_was) {
            if (_sdev[_i] == InputDevice.PAD) _pad_act = true; else _kbm_act = true;
        }
    }
    // sticks (radial dead zone, rescaled so the edge of the dead zone is 0)
    if (_pad_ok) {
        input__stick(_I, gamepad_axis_value(_pad, gp_axislh), gamepad_axis_value(_pad, gp_axislv), true);
        input__stick(_I, gamepad_axis_value(_pad, gp_axisrh), gamepad_axis_value(_pad, gp_axisrv), false);
        if (_I.stick_lx != 0 || _I.stick_ly != 0 || _I.stick_rx != 0 || _I.stick_ry != 0) _pad_act = true;
    } else {
        _I.stick_lx = 0; _I.stick_ly = 0; _I.stick_rx = 0; _I.stick_ry = 0;
    }
    // keyboard/mouse activity also counts unbound keys and mouse movement
    if (keyboard_check_pressed(vk_anykey)) _kbm_act = true;
    var _mx = window_mouse_get_x();
    var _my = window_mouse_get_y();
    if (abs(_mx - _I.mouse_wx) + abs(_my - _I.mouse_wy) >= _I.settings.mouse_move_px) {
        _I.mouse_wx = _mx;
        _I.mouse_wy = _my;
        _kbm_act = true;
        _I.mouse_last = _I.frame;                       // Step 16: "mouse moved" for cursor aiming
    }
    if (mouse_check_button_pressed(mb_any)) _I.mouse_last = _I.frame;
    var _dev = _I.device;
    if (_pad_act && !_kbm_act) _dev = InputDevice.PAD;
    else if (_kbm_act && !_pad_act) _dev = InputDevice.KBM;
    if (_dev != _I.device) {
        _I.device = _dev;
        var _p = evt_scratch();
        _p.device = (_dev == InputDevice.PAD) ? "pad" : "kbm";
        _p.pad_index = _I.pad_index;
        evt_emit("input_device_changed", _p);
    }
}

/// Applies the radial dead zone to one stick and stores it.
function input__stick(_I, _x, _y, _left) {
    var _dz = _I.settings.deadzone;
    var _m = sqrt(_x * _x + _y * _y);
    var _ox = 0;
    var _oy = 0;
    if (_m > _dz && _m > 0) {
        var _k = min(1, (_m - _dz) / max(0.0001, 1 - _dz)) / _m;
        _ox = _x * _k;
        _oy = _y * _k;
    }
    if (_left) { _I.stick_lx = _ox; _I.stick_ly = _oy; }
    else       { _I.stick_rx = _ox; _I.stick_ry = _oy; }
}

/// Logic half of the update: context ops, per-action states. Reads only the source table (selftests drive it).
/// Performance (VM): no function calls inside the loops, struct fields cached in locals, and an idle fast path
/// (an action that is up, was up and has nothing pending only refreshes its raw value).
function input__step() {
    var _I = global.__input;
    _I.frame += 1;
    var _frame = _I.frame;
    if (array_length(_I.ops) > 0) input__apply_ops(_I);
    var _topbit = 1 << _I.ctx_stack[array_length(_I.ctx_stack) - 1];

    // 1) every compiled binding once: value if down (main + modifier down, no suppressing modifier), else 0
    var _sdown = _I.src_down;
    var _sval = _I.src_value;
    var _bsrc = _I.b_src;
    var _bmod = _I.b_mod;
    var _bsup = _I.b_sup;
    var _bnsup = _I.b_nsup;
    var _bval = _I.b_val;
    var _nb = _I.b_count;
    for (var _b = 0; _b < _nb; _b++) {
        var _src = _bsrc[_b];
        var _v = 0;
        if (_sdown[_src]) {
            var _mk = _bmod[_b];
            if (_mk < 0 || _sdown[_mk]) {
                _v = _sval[_src];
                var _ns = _bnsup[_b];
                if (_ns > 0) {
                    var _sup = _bsup[_b];
                    for (var _s = 0; _s < _ns; _s++) if (_sdown[_sup[_s]]) { _v = 0; break; }
                }
            }
        }
        _bval[_b] = _v;
    }

    // 2) actions
    var _lx = _I.stick_lx, _ly = _I.stick_ly, _rx = _I.stick_rx, _ry = _I.stick_ry;
    var _has_pad = (_I.pad_index >= 0);
    var _rdelay = _I.settings.repeat_delay;
    var _rint = _I.settings.repeat_interval;
    var _list = _I.action_list;
    var _n = array_length(_list);
    for (var _i = 0; _i < _n; _i++) {
        var _A = _list[_i];
        var _type = _A.type;
        var _raw = false;
        var _val = 0;
        var _vx = 0;
        var _vy = 0;
        var _l, _k, _nl, _mv;

        // --- raw device state ---
        if (_type == InputType.BUTTON) {
            _l = _A.binds; _nl = array_length(_l);
            for (_k = 0; _k < _nl; _k++) _val = max(_val, _bval[_l[_k]]);
            _raw = (_val > 0);
        } else if (_type == InputType.AXIS2) {
            var _dirs = _A.dirs;
            var _dl = 0, _dr = 0, _du = 0, _dd = 0;
            _l = _dirs[0]; _nl = array_length(_l); for (_k = 0; _k < _nl; _k++) _dl = max(_dl, _bval[_l[_k]]);
            _l = _dirs[1]; _nl = array_length(_l); for (_k = 0; _k < _nl; _k++) _dr = max(_dr, _bval[_l[_k]]);
            _l = _dirs[2]; _nl = array_length(_l); for (_k = 0; _k < _nl; _k++) _du = max(_du, _bval[_l[_k]]);
            _l = _dirs[3]; _nl = array_length(_l); for (_k = 0; _k < _nl; _k++) _dd = max(_dd, _bval[_l[_k]]);
            _vx = _dr - _dl;
            _vy = _dd - _du;
            if (_vx != 0 && _vy != 0) { _vx *= INPUT_DIAG; _vy *= INPUT_DIAG; }   // diagonals not faster
            var _st = _A.stick;
            if (_st >= 0) {
                var _sx = (_st == 0) ? _lx : _rx;
                var _sy = (_st == 0) ? _ly : _ry;
                if (_sx * _sx + _sy * _sy > _vx * _vx + _vy * _vy) { _vx = _sx; _vy = _sy; }
            }
            _mv = sqrt(_vx * _vx + _vy * _vy);
            _val = min(1, _mv);
            _raw = (_mv >= INPUT_DIGITAL_THRESHOLD);
        } else {   // AXIS1
            var _pos = 0, _neg = 0;
            _l = _A.pos; _nl = array_length(_l); for (_k = 0; _k < _nl; _k++) _pos = max(_pos, _bval[_l[_k]]);
            _l = _A.neg; _nl = array_length(_l); for (_k = 0; _k < _nl; _k++) _neg = max(_neg, _bval[_l[_k]]);
            var _a = _pos - _neg;
            if (_A.pad_axis >= 0 && _has_pad) {
                var _s1 = 0;
                switch (_A.pad_axis) {
                    case 0: _s1 = _lx; break;
                    case 1: _s1 = _ly; break;
                    case 2: _s1 = _rx; break;
                    case 3: _s1 = _ry; break;
                }
                if (abs(_s1) > abs(_a)) _a = _s1;
            }
            _val = clamp(_a, -1, 1);
            _vx = _val;
            _raw = (abs(_val) >= INPUT_DIGITAL_THRESHOLD);
        }

        var _active = _A.system || ((_A.ctx_mask & _topbit) != 0);

        // --- idle fast path: up now, up before, nothing pending, activity unchanged ---
        if (!_raw && !_A.prev_raw && !_A.held && !_A.released && !_A.fire && _A.buffer == 0
            && !_A.latched && !_A.rep_armed && _A.nav_dir == 0 && _A.was_active == _active) {
            _A.raw_down = false;
            _A.pressed = false;
            if (_active) { _A.value = _val; _A.vx = _vx; _A.vy = _vy; }
            continue;
        }

        // --- full update ---
        _A.raw_down = _raw;
        var _prev = _A.prev_raw;
        if (_raw && !_prev) _A.down_frame = _frame;
        if (_A.latched && !_raw) _A.latched = false;
        var _held = _active && !_A.latched && _raw;
        var _was_held = _A.held;
        var _pressed = _held && !_prev;
        _A.pressed = _pressed;
        _A.released = _active && _was_held && !_raw;   // physical release only (a latch is silent)
        _A.held = _held;
        _A.prev_raw = _raw;
        _A.fire = false;
        _A.nav_x = 0;
        _A.nav_y = 0;
        if (!_active) {
            _A.value = 0; _A.vx = 0; _A.vy = 0;
            _A.buffer = 0; _A.rep_armed = false; _A.nav_dir = 0;
            _A.was_active = false;
            continue;
        }
        _A.value = (_A.latched && _type != InputType.AXIS2) ? 0 : _val;
        _A.vx = _vx;
        _A.vy = _vy;
        // buffer
        if (_pressed) _A.buffer = _A.buffer_frames;
        else if (_A.buffer > 0) _A.buffer -= 1;
        // repeat / navigation
        if (_type == InputType.AXIS2) {
            var _dir = 0;
            if (!_A.latched) {
                if (abs(_vx) >= abs(_vy)) {
                    if (_vx <= -INPUT_DIGITAL_THRESHOLD) _dir = 1; else if (_vx >= INPUT_DIGITAL_THRESHOLD) _dir = 2;
                } else {
                    if (_vy <= -INPUT_DIGITAL_THRESHOLD) _dir = 3; else if (_vy >= INPUT_DIGITAL_THRESHOLD) _dir = 4;
                }
            }
            if (!_A.was_active) {
                _A.nav_dir = _dir;              // just became active: adopt the held direction silently
                _A.rep_armed = false;
            } else if (_dir != _A.nav_dir) {
                _A.nav_dir = _dir;
                _A.rep_armed = (_dir != 0);
                if (_dir != 0) { _A.fire = true; _A.rep_timer = _rdelay; }
            } else if (_dir != 0 && _A.rep_enabled && _A.rep_armed) {
                _A.rep_timer -= 1;
                if (_A.rep_timer <= 0) { _A.fire = true; _A.rep_timer = _rint; }
            }
            if (_A.fire) {
                switch (_dir) {
                    case 1: _A.nav_x = -1; break;
                    case 2: _A.nav_x = 1; break;
                    case 3: _A.nav_y = -1; break;
                    case 4: _A.nav_y = 1; break;
                }
            }
        } else {
            if (_pressed) {
                _A.fire = true;
                _A.rep_armed = _A.rep_enabled;
                _A.rep_timer = _rdelay;
            } else if (_held && _A.rep_armed) {
                _A.rep_timer -= 1;
                if (_A.rep_timer <= 0) { _A.fire = true; _A.rep_timer = _rint; }
            } else if (!_held) {
                _A.rep_armed = false;
            }
        }
        _A.was_active = true;
    }
}

// =====================================================================================
// Queries (game code uses only these)
// =====================================================================================

/// Action struct by id, or undefined (WARN once per unknown id).
function input__get(_id) {
    var _A = global.__input.actions[$ _id];
    if (_A == undefined) log_once("input_unknown_" + string(_id), LogLevel.WARN, "input", "unknown action '" + string(_id) + "'");
    return _A;
}

/// @function input_pressed(action)
/// @returns {Bool} True on the frame the action went down (false after input_consume)
function input_pressed(_id) {
    var _A = input__get(_id);
    return (_A != undefined) && _A.pressed;
}

/// @function input_held(action)
/// @returns {Bool} True while the action is down in the current context
function input_held(_id) {
    var _A = input__get(_id);
    return (_A != undefined) && _A.held;
}

/// @function input_released(action)
/// @returns {Bool} True on the frame a reported hold ended (silent when a context change removed it)
function input_released(_id) {
    var _A = input__get(_id);
    return (_A != undefined) && _A.released;
}

/// @function input_value(action)
/// @returns {Real} Button: 0..1 (triggers analog); axis1: -1..1; axis2: magnitude 0..1
function input_value(_id) {
    var _A = input__get(_id);
    return (_A == undefined) ? 0 : _A.value;
}

/// @function input_x(action)
/// @returns {Real} Axis x in -1..1 (keyboard diagonals normalised, sticks radial-dead-zoned)
function input_x(_id) {
    var _A = input__get(_id);
    return (_A == undefined) ? 0 : _A.vx;
}

/// @function input_y(action)
/// @returns {Real} Axis y in -1..1 (down is positive)
function input_y(_id) {
    var _A = input__get(_id);
    return (_A == undefined) ? 0 : _A.vy;
}

/// @function input_buffered(action)
/// @returns {Bool} True if pressed within its buffer window (buffer_ms) and not consumed yet
function input_buffered(_id) {
    var _A = input__get(_id);
    return (_A != undefined) && (_A.buffer > 0);
}

/// @function input_consume(action)
/// @description Marks the current press as used: pressed and buffered become false until the next press.
function input_consume(_id) {
    var _A = input__get(_id);
    if (_A == undefined) return;
    _A.buffer = 0;
    _A.pressed = false;
    _A.fire = false;
}

/// @function input_repeat(action)
/// @returns {Bool} True on press and on each auto-repeat (actions with "repeat": true; axis2: per direction step)
function input_repeat(_id) {
    var _A = input__get(_id);
    return (_A != undefined) && _A.fire;
}

/// @function input_nav_x(action)
/// @returns {Real} -1/0/1 on a navigation step of an axis2 action (press or auto-repeat), else 0
function input_nav_x(_id) {
    var _A = input__get(_id);
    return (_A == undefined) ? 0 : _A.nav_x;
}

/// @function input_nav_y(action)
/// @returns {Real} -1/0/1 on a navigation step of an axis2 action (press or auto-repeat), else 0
function input_nav_y(_id) {
    var _A = input__get(_id);
    return (_A == undefined) ? 0 : _A.nav_y;
}

/// @function input_action_exists(action)
/// @returns {Bool}
function input_action_exists(_id) {
    return variable_struct_exists(global.__input.actions, _id);
}

/// @function input_action_is_pointer(action)
/// @returns {Bool} True if the action is aimed by the mouse pointer on keyboard+mouse ("pointer": true)
function input_action_is_pointer(_id) {
    var _A = input__get(_id);
    return (_A != undefined) && _A.pointer;
}

/// @function input_poll_us()
/// @returns {Real} Microseconds the last input_update took
function input_poll_us() {
    return global.__input.poll_us;
}

/// @function input_mouse_idle_frames()
/// @description Step 16: input frames since the mouse last moved (>= settings.mouse_move_px) or a mouse button was
///              pressed (cursor aiming: "mouse used within 2 s"). Huge when the mouse was never used.
/// @returns {Real}
function input_mouse_idle_frames() {
    var _I = global.__input;
    return _I.frame - _I.mouse_last;
}

/// @function input__test_mouse_touch()
/// @description Selftests: marks the mouse as just used (test mode has no hardware polling).
function input__test_mouse_touch() {
    global.__input.mouse_last = global.__input.frame;
}

/// @function input_binding_label(binding)
/// @description Step 16: display text of one binding ("key:e" -> "E", "pad:a" -> "A", "mouse:left" -> "LMB",
///              "pad:lb+pad:dup" -> "LB+DUP"). Allocates: call on change, never per frame.
/// @returns {String}
function input_binding_label(_text) {
    if (!is_string(_text) || _text == "") return "";
    var _parts = string_split(_text, "+");
    var _out = "";
    for (var _i = 0; _i < array_length(_parts); _i++) {
        var _t = string_lower(string_trim(_parts[_i]));
        var _p = string_pos(":", _t);
        var _dev = (_p > 1) ? string_copy(_t, 1, _p - 1) : "";
        var _nm = (_p > 1) ? string_delete(_t, 1, _p) : _t;
        var _lab;
        if (_dev == "mouse") {
            var _k = "input.key.mouse_" + _nm;
            _lab = data_text_has(_k) ? T(_k) : ("Mouse " + _nm);
        } else if (string_length(_nm) == 1) _lab = string_upper(_nm);
        else if (_dev == "key" && (_nm == "space" || _nm == "enter" || _nm == "escape" || _nm == "shift" || _nm == "tab"
            || _nm == "backspace" || _nm == "ctrl" || _nm == "alt" || _nm == "backtick" || _nm == "insert" || _nm == "delete")) {
            _lab = string_upper(string_char_at(_nm, 1)) + string_delete(_nm, 1, 1);
            if (_nm == "escape") _lab = "Esc";
            if (_nm == "backtick") _lab = "`";
        } else _lab = string_upper(_nm);
        _out += ((_i > 0) ? "+" : "") + _lab;
    }
    return _out;
}

/// @function input_action_label(action, device)
/// @description Step 16: the first binding of an action for a device ("kbm" / "pad") as display text; axis2 actions
///              give their stick / keys ("W/A/S/D", "Left stick"). "" when unbound. Allocates (cache the result).
/// @returns {String}
function input_action_label(_id, _dev) {
    var _A = input__get(_id);
    if (_A == undefined) return "";
    if (_A.type == InputType.AXIS2) {
        if (_dev == "pad" && _A.stick >= 0) return T((_A.stick == 0) ? "input.key.pad_stick_left" : "input.key.pad_stick_right");
        if (_dev == "kbm" && _A.pointer) return T("input.key.mouse_pointer");
        var _dirs = ["up", "left", "down", "right"];
        var _s = "";
        for (var _d = 0; _d < 4; _d++) {
            var _l = input_bind_get(_id, _dev, _dirs[_d]);
            if (array_length(_l) == 0) continue;
            _s += ((_s == "") ? "" : "/") + input_binding_label(_l[0]);
        }
        return _s;
    }
    var _slots = input__slots(_A.type);
    for (var _j = 0; _j < array_length(_slots); _j++) {
        var _b = input_bind_get(_id, _dev, _slots[_j]);
        if (array_length(_b) > 0) return input_binding_label(_b[0]);
    }
    return "";
}

/// @function input_action_ids()
/// @description Step 16: action ids in input.json order (shared array, read only).
/// @returns {Array<String>}
function input_action_ids() {
    var _I = global.__input;
    if (!variable_struct_exists(_I, "action_ids")) {
        _I.action_ids = [];
        for (var _i = 0; _i < array_length(_I.action_list); _i++) array_push(_I.action_ids, _I.action_list[_i].id);
    }
    return _I.action_ids;
}

// =====================================================================================
// Context stack
// =====================================================================================

/// @function input_ctx_push(ctx, owner)
/// @description Queues a push; takes effect at the next input_update. Asserts above depth 8.
/// @param {Real} _ctx InputCtx value
/// @param {String} _owner Owner token; the same token must pop it
/// @returns {Bool} False if refused
function input_ctx_push(_ctx, _owner) {
    var _I = global.__input;
    if (!assert_true(is_numeric(_ctx) && _ctx >= 0 && _ctx < InputCtx.COUNT, "input_ctx_push: bad context " + string(_ctx))) return false;
    if (!assert_true(array_length(_I.pend_ctx) < INPUT_CTX_MAX_DEPTH,
        "input_ctx_push: depth limit " + string(INPUT_CTX_MAX_DEPTH) + " exceeded by '" + string(_owner) + "'")) return false;
    array_push(_I.pend_ctx, _ctx);
    array_push(_I.pend_owner, _owner);
    array_push(_I.ops, { push: true, ctx: _ctx, owner: _owner, frame: _I.frame });
    return true;
}

/// @function input_ctx_pop(owner)
/// @description Queues a pop of the top context; asserts if the top (after queued ops) is not owned by owner,
///              or if it is the base GAMEPLAY context.
/// @returns {Bool} False if refused
function input_ctx_pop(_owner) {
    var _I = global.__input;
    var _d = array_length(_I.pend_ctx);
    if (!assert_true(_d > 1, "input_ctx_pop: cannot pop the base context (owner '" + string(_owner) + "')")) return false;
    if (!assert_true(_I.pend_owner[_d - 1] == _owner,
        "input_ctx_pop: top is owned by '" + string(_I.pend_owner[_d - 1]) + "', not '" + string(_owner) + "'")) return false;
    array_pop(_I.pend_ctx);
    array_pop(_I.pend_owner);
    array_push(_I.ops, { push: false, ctx: -1, owner: _owner, frame: _I.frame });
    return true;
}

/// @function input_ctx_remove(owner)
/// @description Step 37: queues removing the owner's topmost context wherever it sits (a scene can end while the
///              console or a dialog is above it, where input_ctx_pop would assert).
/// @returns {Bool} False if the owner holds no context
function input_ctx_remove(_owner) {
    var _I = global.__input;
    for (var _i = array_length(_I.pend_owner) - 1; _i > 0; _i--) {
        if (_I.pend_owner[_i] != _owner) continue;
        array_delete(_I.pend_ctx, _i, 1);
        array_delete(_I.pend_owner, _i, 1);
        array_push(_I.ops, { push: false, remove: true, ctx: -1, owner: _owner, frame: _I.frame });
        return true;
    }
    return false;
}

/// Applies queued context ops (start of input__step). Clears buffers/repeat of every action and latches buttons
/// pressed on or after the request frame, so the press that caused the change cannot leak into the new context.
function input__apply_ops(_I) {
    var _first = _I.frame;
    var _n = array_length(_I.ops);
    for (var _i = 0; _i < _n; _i++) {
        var _op = _I.ops[_i];
        _first = min(_first, _op.frame);
        if (_op.push) {
            array_push(_I.ctx_stack, _op.ctx);
            array_push(_I.owner_stack, _op.owner);
        } else if (_op[$ "remove"] ?? false) {
            for (var _j = array_length(_I.owner_stack) - 1; _j > 0; _j--) {
                if (_I.owner_stack[_j] != _op.owner) continue;
                array_delete(_I.ctx_stack, _j, 1);
                array_delete(_I.owner_stack, _j, 1);
                break;
            }
        } else if (array_length(_I.ctx_stack) > 1) {
            array_pop(_I.ctx_stack);
            array_pop(_I.owner_stack);
        }
    }
    _I.ops = [];
    var _list = _I.action_list;
    var _m = array_length(_list);
    for (var _k = 0; _k < _m; _k++) {
        var _A = _list[_k];
        _A.buffer = 0;
        _A.rep_armed = false;
        if (_A.system) continue;
        if (_A.prev_raw && _A.down_frame >= _first) _A.latched = true;
    }
    log_debug("input", "context stack: " + input_ctx_describe());
}

/// @function input_ctx_top()
/// @returns {Real} InputCtx value currently on top (effective this frame)
function input_ctx_top() {
    var _s = global.__input.ctx_stack;
    return _s[array_length(_s) - 1];
}

/// @function input_ctx_depth()
/// @returns {Real} Stack depth (base GAMEPLAY counts as 1)
function input_ctx_depth() {
    return array_length(global.__input.ctx_stack);
}

/// @function input_ctx_name(ctx)
/// @returns {String} "gameplay", "ui", ... or "ctx_<n>"
function input_ctx_name(_ctx) {
    var _names = global.__input.ctx_names;
    if (is_numeric(_ctx) && _ctx >= 0 && _ctx < array_length(_names)) return _names[_ctx];
    return "ctx_" + string(_ctx);
}

/// @function input_ctx_top_owner()
/// @description Owner token of the top context after queued pushes / pops (the one input_ctx_pop would check).
/// @returns {String}
function input_ctx_top_owner() {
    var _I = global.__input;
    var _d = array_length(_I.pend_owner);
    return (_d > 0) ? string(_I.pend_owner[_d - 1]) : "";
}

/// @function input_ctx_describe()
/// @returns {String} e.g. "gameplay(base) > ui(render_test)" — allocates; for readouts/logs only
function input_ctx_describe() {
    var _I = global.__input;
    var _s = "";
    var _n = array_length(_I.ctx_stack);
    for (var _i = 0; _i < _n; _i++) {
        if (_i > 0) _s += " > ";
        _s += input_ctx_name(_I.ctx_stack[_i]) + "(" + string(_I.owner_stack[_i]) + ")";
    }
    return _s;
}

// =====================================================================================
// Devices
// =====================================================================================

/// @function input_device_active()
/// @returns {Real} InputDevice.KBM or InputDevice.PAD (last device used)
function input_device_active() {
    return global.__input.device;
}

/// @function input_device_name()
/// @returns {String} "kbm" or "pad"
function input_device_name() {
    return (global.__input.device == InputDevice.PAD) ? "pad" : "kbm";
}

/// @function input_pad_index()
/// @returns {Real} Gamepad slot in use, or -1
function input_pad_index() {
    return global.__input.pad_index;
}

/// @function input_pad_last_event()
/// @returns {String} Last hot-plug event text (readout)
function input_pad_last_event() {
    return global.__input.pad_last_event;
}

/// @function input_on_async_system()
/// @description Call from obj_game's Async - System event. Handles "gamepad discovered" / "gamepad lost".
function input_on_async_system() {
    var _type = async_load[? "event_type"];
    if (!is_string(_type)) return;
    if (_type == "gamepad discovered") {
        input__pad_discovered(async_load[? "pad_index"]);
    } else if (_type == "gamepad lost") {
        input__pad_lost(async_load[? "pad_index"]);
    }
}

function input__pad_discovered(_pad) {
    var _I = global.__input;
    if (!is_numeric(_pad) || _pad < 0) return;
    gamepad_set_axis_deadzone(_pad, 0);     // the radial dead zone is ours (input.json settings)
    _I.pad_last_event = "discovered " + string(_pad) + " (" + gamepad_get_description(_pad) + ")";
    if (_I.pad_index < 0) _I.pad_index = _pad;   // first connected pad wins
    log_info("input", "gamepad " + _I.pad_last_event + ", using pad " + string(_I.pad_index));
}

function input__pad_lost(_pad) {
    var _I = global.__input;
    if (!is_numeric(_pad)) return;
    _I.pad_last_event = "lost " + string(_pad);
    if (_pad == _I.pad_index) {
        _I.pad_index = -1;
        var _n = gamepad_get_device_count();
        for (var _p = 0; _p < _n; _p++) {
            if (_p != _pad && gamepad_is_connected(_p)) { _I.pad_index = _p; break; }
        }
        _I.stick_lx = 0; _I.stick_ly = 0; _I.stick_rx = 0; _I.stick_ry = 0;
        if (_I.device == InputDevice.PAD && _I.pad_index < 0) {
            _I.device = InputDevice.KBM;
            var _pl = evt_scratch();
            _pl.device = "kbm";
            _pl.pad_index = -1;
            evt_emit("input_device_changed", _pl);
        }
    }
    log_info("input", "gamepad " + _I.pad_last_event + ", using pad " + string(_I.pad_index));
}

// =====================================================================================
// Data: key maps, settings, validation, compilation
// =====================================================================================

function input__build_keymaps() {
    var _I = global.__input;
    var _k = _I.keymap_key;
    for (var _i = 0; _i < 26; _i++) _k[$ chr(ord("a") + _i)] = ord("A") + _i;
    for (var _d = 0; _d < 10; _d++) {
        _k[$ chr(ord("0") + _d)] = ord("0") + _d;
        _k[$ "numpad" + string(_d)] = vk_numpad0 + _d;
    }
    var _f = [vk_f1, vk_f2, vk_f3, vk_f4, vk_f5, vk_f6, vk_f7, vk_f8, vk_f9, vk_f10, vk_f11, vk_f12];
    for (var _j = 0; _j < 12; _j++) _k[$ "f" + string(_j + 1)] = _f[_j];
    _k[$ "space"] = vk_space;      _k[$ "enter"] = vk_enter;       _k[$ "escape"] = vk_escape;
    _k[$ "tab"] = vk_tab;          _k[$ "backspace"] = vk_backspace;
    _k[$ "shift"] = vk_shift;      _k[$ "lshift"] = vk_lshift;     _k[$ "rshift"] = vk_rshift;
    _k[$ "ctrl"] = vk_control;     _k[$ "lctrl"] = vk_lcontrol;    _k[$ "rctrl"] = vk_rcontrol;
    _k[$ "alt"] = vk_alt;
    _k[$ "up"] = vk_up;            _k[$ "down"] = vk_down;         _k[$ "left"] = vk_left;   _k[$ "right"] = vk_right;
    _k[$ "insert"] = vk_insert;    _k[$ "delete"] = vk_delete;     _k[$ "home"] = vk_home;   _k[$ "end"] = vk_end;
    _k[$ "pageup"] = vk_pageup;    _k[$ "pagedown"] = vk_pagedown;
    // Windows virtual-key codes for OEM keys (US layout positions)
    _k[$ "backtick"] = 192;        _k[$ "minus"] = 189;            _k[$ "equals"] = 187;
    _k[$ "lbracket"] = 219;        _k[$ "rbracket"] = 221;         _k[$ "backslash"] = 220;
    _k[$ "semicolon"] = 186;       _k[$ "quote"] = 222;            _k[$ "comma"] = 188;
    _k[$ "period"] = 190;          _k[$ "slash"] = 191;

    var _m = _I.keymap_mouse;
    _m[$ "left"] = mb_left; _m[$ "right"] = mb_right; _m[$ "middle"] = mb_middle;
    _m[$ "side1"] = mb_side1; _m[$ "side2"] = mb_side2;

    var _p = _I.keymap_pad;
    _p[$ "a"] = gp_face1; _p[$ "b"] = gp_face2; _p[$ "x"] = gp_face3; _p[$ "y"] = gp_face4;
    _p[$ "lb"] = gp_shoulderl; _p[$ "rb"] = gp_shoulderr;
    _p[$ "back"] = gp_select; _p[$ "start"] = gp_start;
    _p[$ "ls"] = gp_stickl; _p[$ "rs"] = gp_stickr;
    _p[$ "dup"] = gp_padu; _p[$ "ddown"] = gp_padd; _p[$ "dleft"] = gp_padl; _p[$ "dright"] = gp_padr;
    // lt / rt are triggers (analog, read with gamepad_button_value): handled in input__parse_source
}

/// Reads the "settings" block of input.json (validated with ranges; bad values fall back to defaults with a WARN).
function input__load_settings() {
    var _I = global.__input;
    var _doc = data_load_json(INPUT_DATA_FILE);
    var _s = is_struct(_doc) ? data_get(_doc, "settings", {}) : {};
    if (!is_struct(_s)) _s = {};
    var _dz  = input__setting(_s, "stick_deadzone", 0.25, 0, 0.9);
    var _thr = input__setting(_s, "trigger_threshold", 0.5, 0.05, 0.95);
    var _rd  = input__setting(_s, "repeat_delay_ms", 350, 50, 2000);
    var _ri  = input__setting(_s, "repeat_interval_ms", 80, 16, 1000);
    var _mm  = input__setting(_s, "mouse_move_px", 3, 1, 100);
    _I.settings.deadzone = _dz;
    _I.settings.trigger_threshold = _thr;
    _I.settings.repeat_delay = input__ms_to_frames(_rd);
    _I.settings.repeat_interval = input__ms_to_frames(_ri);
    _I.settings.mouse_move_px = _mm;
}

function input__setting(_s, _key, _def, _lo, _hi) {
    var _v = data_get(_s, _key, _def);
    if (!is_numeric(_v) || _v < _lo || _v > _hi) {
        log_error("data", INPUT_DATA_FILE + " :: settings :: " + _key + " :: must be a number in ["
            + string(_lo) + ", " + string(_hi) + "], using " + string(_def));
        return _def;
    }
    return _v;
}

/// @function input__ms_to_frames(ms)
/// @returns {Real} Whole frames at 60 FPS, at least 1
function input__ms_to_frames(_ms) {
    return max(1, round(_ms * 60 / 1000));
}

/// Slot names per type ("btn" = the plain list of a button).
function input__slots(_type) {
    switch (_type) {
        case InputType.BUTTON: return ["btn"];
        case InputType.AXIS1:  return ["neg", "pos"];
        case InputType.AXIS2:  return ["left", "right", "up", "down"];
    }
    return [];
}

function input__type_from_name(_s) {
    switch (_s) {
        case "button": return InputType.BUTTON;
        case "axis1":  return InputType.AXIS1;
        case "axis2":  return InputType.AXIS2;
    }
    return -1;
}

/// @function input__parse_source(text)
/// @returns {Struct|Undefined} {key, kind, code, dev} for "key:a", "mouse:left", "pad:a", "pad:rt" (case-insensitive)
function input__parse_source(_text) {
    if (!is_string(_text)) return undefined;
    var _I = global.__input;
    var _t = string_lower(string_trim(_text));
    var _p = string_pos(":", _t);
    if (_p <= 1) return undefined;
    var _dev = string_copy(_t, 1, _p - 1);
    var _name = string_delete(_t, 1, _p);
    var _code = undefined;
    switch (_dev) {
        case "key":
            _code = _I.keymap_key[$ _name];
            return (_code == undefined) ? undefined : { key: _t, kind: InputSrcKind.KEY, code: _code, dev: InputDevice.KBM };
        case "mouse":
            if (_name == "wheelup") return { key: _t, kind: InputSrcKind.MOUSE_WHEEL, code: 0, dev: InputDevice.KBM };     // Step 16
            if (_name == "wheeldown") return { key: _t, kind: InputSrcKind.MOUSE_WHEEL, code: 1, dev: InputDevice.KBM };
            _code = _I.keymap_mouse[$ _name];
            return (_code == undefined) ? undefined : { key: _t, kind: InputSrcKind.MOUSE, code: _code, dev: InputDevice.KBM };
        case "pad":
            if (_name == "lt") return { key: _t, kind: InputSrcKind.PAD_TRIGGER, code: gp_shoulderlb, dev: InputDevice.PAD };
            if (_name == "rt") return { key: _t, kind: InputSrcKind.PAD_TRIGGER, code: gp_shoulderrb, dev: InputDevice.PAD };
            _code = _I.keymap_pad[$ _name];
            return (_code == undefined) ? undefined : { key: _t, kind: InputSrcKind.PAD_BUTTON, code: _code, dev: InputDevice.PAD };
    }
    return undefined;
}

/// @function input__parse_binding(text)
/// @description "key:e" or a one-modifier chord "pad:lb+pad:dup" (modifier first, same device).
/// @returns {Struct|Undefined} {text, main, modifier} (modifier undefined for a plain binding)
function input__parse_binding(_text) {
    if (!is_string(_text)) return undefined;
    var _parts = string_split(_text, "+");
    var _n = array_length(_parts);
    if (_n == 1) {
        var _s = input__parse_source(_parts[0]);
        return (_s == undefined) ? undefined : { text: _s.key, main: _s, modifier: undefined };
    }
    if (_n == 2) {
        var _mod = input__parse_source(_parts[0]);
        var _main = input__parse_source(_parts[1]);
        if (_mod == undefined || _main == undefined || _mod.dev != _main.dev || _mod.key == _main.key) return undefined;
        return { text: _mod.key + "+" + _main.key, main: _main, modifier: _mod };
    }
    return undefined;
}

/// Checks one list of binding strings for a device ("kbm" or "pad").
function input__check_list(_list, _field, _dev, _errs) {
    if (!is_array(_list)) {
        array_push(_errs, data_err(_field, "must be an array of binding strings"));
        return;
    }
    var _n = array_length(_list);
    for (var _i = 0; _i < _n; _i++) {
        var _b = input__parse_binding(_list[_i]);
        if (_b == undefined) {
            array_push(_errs, data_err(_field, "unknown binding '" + string(_list[_i]) + "'"));
        } else if (_b.main.dev != _dev) {
            array_push(_errs, data_err(_field, "'" + string(_list[_i]) + "' belongs to the other device"));
        }
    }
}

/// Registry validator for one input.json row (docs/schemas/input.md).
function input__validate_row(_row, _errs) {
    var _type = -1;
    if (data_check(_row, "type", "string", true, _errs)) {
        _type = input__type_from_name(_row.type);
        if (_type < 0) array_push(_errs, data_err("type", "must be button, axis1 or axis2"));
    }
    if (data_check(_row, "contexts", "array", true, _errs)) {
        var _c = _row.contexts;
        if (array_length(_c) == 0) array_push(_errs, data_err("contexts", "must not be empty"));
        for (var _i = 0; _i < array_length(_c); _i++) {
            if (input__ctx_from_name(_c[_i]) < -1) array_push(_errs, data_err("contexts", "unknown context '" + string(_c[_i]) + "'"));
        }
    }
    if (data_check(_row, "buffer_ms", "number", false, _errs)) {
        if (_row.buffer_ms < 0 || _row.buffer_ms > 2000) array_push(_errs, data_err("buffer_ms", "must be 0..2000"));
    }
    data_check(_row, "repeat", "bool", false, _errs);
    data_check(_row, "pointer", "bool", false, _errs);
    if (_type < 0) return;
    var _devs = ["kbm", "pad"];
    for (var _d = 0; _d < 2; _d++) {
        var _f = _devs[_d];
        var _devv = (_d == 0) ? InputDevice.KBM : InputDevice.PAD;
        var _v = _row[$ _f];
        if (_v == undefined) continue;
        if (_type == InputType.BUTTON) {
            input__check_list(_v, _f, _devv, _errs);
            continue;
        }
        if (!is_struct(_v)) {
            array_push(_errs, data_err(_f, "must be an object of direction lists for " + _row.type));
            continue;
        }
        var _slots = input__slots(_type);
        for (var _s = 0; _s < array_length(_slots); _s++) {
            var _l = _v[$ _slots[_s]];
            if (_l != undefined) input__check_list(_l, _f + "." + _slots[_s], _devv, _errs);
        }
        if (_d == 1 && _type == InputType.AXIS2) {
            var _st = _v[$ "stick"];
            if (_st != undefined && _st != "left" && _st != "right") array_push(_errs, data_err("pad.stick", "must be left or right"));
        }
        if (_d == 1 && _type == InputType.AXIS1) {
            var _ax = _v[$ "axis"];
            if (_ax != undefined && input__axis_from_name(_ax) < 0) array_push(_errs, data_err("pad.axis", "must be lx, ly, rx or ry"));
        }
    }
}

/// @returns {Real} InputCtx value, -1 for "system", -2 if unknown
function input__ctx_from_name(_s) {
    if (_s == "system") return -1;
    var _names = global.__input.ctx_names;
    for (var _i = 0; _i < array_length(_names); _i++) if (_names[_i] == _s) return _i;
    return -2;
}

function input__axis_from_name(_s) {
    switch (_s) {
        case "lx": return 0;
        case "ly": return 1;
        case "rx": return 2;
        case "ry": return 3;
    }
    return -1;
}

/// Turns registry rows into action records with a normalised default spec {kbm:{slot:[...]}, pad:{slot:[...]}}.
function input__load_defaults_from_registry() {
    var _I = global.__input;
    _I.actions = {};
    _I.action_list = [];
    _I.defaults = {};
    var _ids = data_ids("input_actions");
    var _n = array_length(_ids);
    for (var _i = 0; _i < _n; _i++) {
        var _id = _ids[_i];
        var _row = data_row("input_actions", _id);
        var _type = input__type_from_name(_row.type);
        var _mask = 0;
        var _system = false;
        var _c = _row.contexts;
        for (var _j = 0; _j < array_length(_c); _j++) {
            var _cv = input__ctx_from_name(_c[_j]);
            if (_cv == -1) _system = true; else if (_cv >= 0) _mask |= (1 << _cv);
        }
        var _slots = input__slots(_type);
        var _spec = { kbm: {}, pad: {} };
        var _devs = ["kbm", "pad"];
        for (var _d = 0; _d < 2; _d++) {
            var _src = _row[$ _devs[_d]];
            var _dst = _spec[$ _devs[_d]];
            for (var _s = 0; _s < array_length(_slots); _s++) {
                var _list = [];
                if (_type == InputType.BUTTON) { if (is_array(_src)) _list = _src; }
                else if (is_struct(_src) && is_array(_src[$ _slots[_s]])) _list = _src[$ _slots[_s]];
                _dst[$ _slots[_s]] = input__normalise_list(_list);
            }
        }
        var _pad = _row[$ "pad"];
        var _stick = -1;
        var _paxis = -1;
        if (is_struct(_pad)) {
            var _st = _pad[$ "stick"];
            if (_st == "left") _stick = 0; else if (_st == "right") _stick = 1;
            var _ax = _pad[$ "axis"];
            if (is_string(_ax)) _paxis = input__axis_from_name(_ax);
        }
        _I.defaults[$ _id] = _spec;
        var _A = {
            id: _id, type: _type, ctx_mask: _mask, system: _system,
            buffer_frames: input__ms_to_frames(data_get(_row, "buffer_ms", 0)),
            rep_enabled: data_get(_row, "repeat", false) == true,
            pointer: data_get(_row, "pointer", false) == true,
            stick: _stick, pad_axis: _paxis,
            spec: _spec,                     // effective spec (defaults + overrides), set by compile
            binds: [], neg: [], pos: [], dirs: [[], [], [], []],
            // state
            raw_down: false, prev_raw: false, down_frame: -1, latched: false, was_active: false,
            pressed: false, held: false, released: false,
            value: 0, vx: 0, vy: 0, buffer: 0,
            rep_armed: false, rep_timer: 0, fire: false,
            nav_dir: 0, nav_x: 0, nav_y: 0
        };
        _I.actions[$ _id] = _A;
        array_push(_I.action_list, _A);
    }
}

/// Lower-cases/trims a list of binding strings into a new array (canonical text via the parser when valid).
function input__normalise_list(_list) {
    var _out = [];
    for (var _i = 0; _i < array_length(_list); _i++) {
        var _b = input__parse_binding(_list[_i]);
        if (_b != undefined) array_push(_out, _b.text);
    }
    return _out;
}

/// Effective binding list for action/device/slot (override if present, else default). Shared — don't modify.
function input__effective(_I, _id, _dev, _slot) {
    var _o = _I.overrides[$ _id];
    if (is_struct(_o) && is_struct(_o[$ _dev]) && is_array(_o[$ _dev][$ _slot])) return _o[$ _dev][$ _slot];
    return _I.defaults[$ _id][$ _dev][$ _slot];
}

/// Source index for a parsed source, adding it to the table if new.
function input__src_add(_I, _s) {
    var _idx = _I.src_index[$ _s.key];
    if (_idx != undefined) return _idx;
    _idx = _I.src_count;
    _I.src_index[$ _s.key] = _idx;
    array_push(_I.src_kind, _s.kind);
    array_push(_I.src_code, _s.code);
    array_push(_I.src_dev, _s.dev);
    array_push(_I.src_down, false);
    array_push(_I.src_prev, false);
    array_push(_I.src_value, 0);
    _I.src_count += 1;
    return _idx;
}

/// Rebuilds the source table and every action's compiled bindings from defaults + overrides. Resets action
/// states (call at init and after a rebind, never per frame).
function input__compile_all() {
    var _I = global.__input;
    _I.src_index = {};
    _I.src_kind = []; _I.src_code = []; _I.src_dev = []; _I.src_down = []; _I.src_prev = []; _I.src_value = [];
    _I.src_count = 0;
    var _all = [];     // every compiled binding, for chord suppression
    var _devs = ["kbm", "pad"];
    var _n = array_length(_I.action_list);
    for (var _i = 0; _i < _n; _i++) {
        var _A = _I.action_list[_i];
        var _slots = input__slots(_A.type);
        var _spec = { kbm: {}, pad: {} };
        var _lists = [];
        for (var _s = 0; _s < array_length(_slots); _s++) {
            var _out = [];
            for (var _d = 0; _d < 2; _d++) {
                var _eff = input__effective(_I, _A.id, _devs[_d], _slots[_s]);
                var _sd = _spec[$ _devs[_d]];
                _sd[$ _slots[_s]] = _eff;
                for (var _k = 0; _k < array_length(_eff); _k++) {
                    var _p = input__parse_binding(_eff[_k]);
                    if (_p == undefined) continue;
                    var _b = {
                        text: _p.text,
                        src: input__src_add(_I, _p.main),
                        modk: (_p.modifier == undefined) ? -1 : input__src_add(_I, _p.modifier),
                        dev: _p.main.dev,
                        sup: []
                    };
                    array_push(_out, array_length(_all));    // index into the flat binding table
                    array_push(_all, _b);
                }
            }
            array_push(_lists, _out);
        }
        _A.spec = _spec;
        switch (_A.type) {
            case InputType.BUTTON: _A.binds = _lists[0]; break;
            case InputType.AXIS1:  _A.neg = _lists[0]; _A.pos = _lists[1]; break;
            case InputType.AXIS2:  _A.dirs = _lists; break;
        }
    }
    // A plain binding on button X is suppressed while a modifier M is held if some chord "M+X" exists.
    var _m = array_length(_all);
    for (var _a = 0; _a < _m; _a++) {
        var _pb = _all[_a];
        if (_pb.modk >= 0) continue;
        for (var _c = 0; _c < _m; _c++) {
            var _cb = _all[_c];
            if (_cb.modk < 0 || _cb.src != _pb.src) continue;
            if (array_get_index(_pb.sup, _cb.modk) < 0) array_push(_pb.sup, _cb.modk);
        }
    }
    // Flat binding table read by input__step (parallel arrays; b_nsup = number of modifiers that suppress it)
    _I.b_count = _m;
    _I.b_src = array_create(_m, 0);
    _I.b_mod = array_create(_m, -1);
    _I.b_sup = array_create(_m, -1);
    _I.b_nsup = array_create(_m, 0);
    _I.b_val = array_create(_m, 0);
    for (var _f = 0; _f < _m; _f++) {
        var _fb = _all[_f];
        _I.b_src[_f] = _fb.src;
        _I.b_mod[_f] = _fb.modk;
        _I.b_sup[_f] = _fb.sup;
        _I.b_nsup[_f] = array_length(_fb.sup);
    }
    input_reset_states();
}

/// @function input_reset_states()
/// @description Clears every action's state and latches (sources are re-read next poll). Context stack untouched.
function input_reset_states() {
    var _I = global.__input;
    for (var _i = 0; _i < _I.src_count; _i++) { _I.src_down[_i] = false; _I.src_prev[_i] = false; _I.src_value[_i] = 0; }
    var _n = array_length(_I.action_list);
    for (var _k = 0; _k < _n; _k++) {
        var _A = _I.action_list[_k];
        _A.raw_down = false; _A.prev_raw = false; _A.down_frame = -1; _A.latched = false; _A.was_active = false;
        _A.pressed = false; _A.held = false; _A.released = false;
        _A.value = 0; _A.vx = 0; _A.vy = 0; _A.buffer = 0;
        _A.rep_armed = false; _A.rep_timer = 0; _A.fire = false;
        _A.nav_dir = 0; _A.nav_x = 0; _A.nav_y = 0;
    }
}

/// Logs one WARN per pair of actions that share a context and a binding (0 expected for the defaults).
function input__report_default_conflicts() {
    var _I = global.__input;
    var _count = 0;
    var _n = array_length(_I.action_list);
    for (var _i = 0; _i < _n; _i++) {
        var _A = _I.action_list[_i];
        var _texts = input__all_texts(_A);
        for (var _t = 0; _t < array_length(_texts); _t++) {
            var _c = input_bind_conflicts(_A.id, _texts[_t]);
            for (var _k = 0; _k < array_length(_c); _k++) {
                if (_c[_k] > _A.id) {    // report each pair once
                    log_warn("input", "binding conflict: '" + _texts[_t] + "' used by " + _A.id + " and " + _c[_k]);
                    _count += 1;
                }
            }
        }
    }
    log_info("input", "binding conflicts: " + string(_count));
    return _count;
}

/// Every effective binding text of an action (all devices and slots).
function input__all_texts(_A) {
    var _out = [];
    var _devs = ["kbm", "pad"];
    var _slots = input__slots(_A.type);
    for (var _d = 0; _d < 2; _d++) {
        for (var _s = 0; _s < array_length(_slots); _s++) {
            var _l = _A.spec[$ _devs[_d]][$ _slots[_s]];
            for (var _k = 0; _k < array_length(_l); _k++) array_push(_out, _l[_k]);
        }
    }
    return _out;
}

// =====================================================================================
// Rebinding data model (UI: TODO(step-79))
// =====================================================================================

/// @function input_bind_get(action, device, slot)
/// @param {String} _id Action id
/// @param {String} _dev "kbm" or "pad"
/// @param {String} _slot "btn" (buttons), "neg"/"pos" (axis1), "left"/"right"/"up"/"down" (axis2)
/// @returns {Array<String>} Copy of the effective bindings (empty if unknown)
function input_bind_get(_id, _dev, _slot) {
    var _I = global.__input;
    var _A = _I.actions[$ _id];
    if (_A == undefined || (_dev != "kbm" && _dev != "pad")) return [];
    var _l = _A.spec[$ _dev][$ _slot];
    if (!is_array(_l)) return [];
    var _out = array_create(array_length(_l));
    array_copy(_out, 0, _l, 0, array_length(_l));
    return _out;
}

/// @function input_bind_set(action, device, slot, bindings)
/// @description Replaces one binding list (an override on top of input.json), recompiles, reports conflicts.
///              The change is applied even with conflicts (the Step 79 UI decides how to resolve them).
///              Call input_overrides_save() to persist.
/// @returns {Struct} {ok, error, conflicts: [{binding, actions:[ids]}]}
function input_bind_set(_id, _dev, _slot, _list) {
    var _I = global.__input;
    var _res = { ok: false, error: "", conflicts: [] };
    var _A = _I.actions[$ _id];
    if (_A == undefined) { _res.error = "unknown action '" + string(_id) + "'"; return _res; }
    if (_dev != "kbm" && _dev != "pad") { _res.error = "device must be kbm or pad"; return _res; }
    if (array_get_index(input__slots(_A.type), _slot) < 0) { _res.error = "slot '" + string(_slot) + "' not valid for " + _id; return _res; }
    if (!is_array(_list)) { _res.error = "bindings must be an array"; return _res; }
    var _errs = [];
    input__check_list(_list, _dev + "." + _slot, (_dev == "kbm") ? InputDevice.KBM : InputDevice.PAD, _errs);
    if (array_length(_errs) > 0) { _res.error = _errs[0].message; return _res; }
    var _o = _I.overrides[$ _id];
    if (!is_struct(_o)) { _o = {}; _I.overrides[$ _id] = _o; }
    var _od = _o[$ _dev];
    if (!is_struct(_od)) { _od = {}; _o[$ _dev] = _od; }
    var _norm = input__normalise_list(_list);
    _od[$ _slot] = _norm;
    input__compile_all();
    for (var _i = 0; _i < array_length(_norm); _i++) {
        var _c = input_bind_conflicts(_id, _norm[_i]);
        if (array_length(_c) > 0) array_push(_res.conflicts, { binding: _norm[_i], actions: _c });
    }
    _res.ok = true;
    return _res;
}

/// @function input_bind_conflicts(action, binding)
/// @description Other actions that use the same binding text in a context they share with `action`
///              (system actions share every context). A chord and its plain main button do not conflict.
/// @returns {Array<String>} Action ids (empty if none)
function input_bind_conflicts(_id, _binding) {
    var _I = global.__input;
    var _out = [];
    var _A = _I.actions[$ _id];
    var _p = input__parse_binding(_binding);
    if (_A == undefined || _p == undefined) return _out;
    var _n = array_length(_I.action_list);
    for (var _i = 0; _i < _n; _i++) {
        var _B = _I.action_list[_i];
        if (_B == _A) continue;
        if (!(_A.system || _B.system || ((_A.ctx_mask & _B.ctx_mask) != 0))) continue;
        var _texts = input__all_texts(_B);
        if (array_get_index(_texts, _p.text) >= 0) array_push(_out, _B.id);
    }
    return _out;
}

/// @function input_bind_reset(action)
/// @description Drops the overrides of one action (back to input.json) and recompiles.
function input_bind_reset(_id) {
    var _I = global.__input;
    if (variable_struct_exists(_I.overrides, _id)) variable_struct_remove(_I.overrides, _id);
    input__compile_all();
}

/// @function input_bind_reset_all()
function input_bind_reset_all() {
    global.__input.overrides = {};
    input__compile_all();
}

/// @function input_overrides_path()
/// @returns {String} Absolute path of the overrides file (settings, not a save slot)
function input_overrides_path() {
    return game_save_id + INPUT_OVERRIDES_REL;
}

/// @function input_overrides_save()
/// @description Writes {"schema":1,"overrides":{...}} atomically (temp file, then rename).
/// @returns {Bool}
function input_overrides_save() {
    var _path = input_overrides_path();
    var _tmp = _path + ".tmp";
    var _ok = false;
    var _buf = -1;
    try {
        var _dir = filename_dir(_path);
        if (!directory_exists(_dir)) directory_create(_dir);
        var _text = json_stringify({ schema: 1, overrides: global.__input.overrides });
        _buf = buffer_create(string_byte_length(_text) + 1, buffer_fixed, 1);
        dev_count_create(DevRes.BUFFER, string_byte_length(_text) + 1);
        buffer_write(_buf, buffer_text, _text);
        buffer_save_ext(_buf, _tmp, 0, string_byte_length(_text));
        if (file_exists(_path)) file_delete(_path);
        _ok = file_rename(_tmp, _path);
    } catch (_ex) {
        log_error("input", "cannot save " + _path + ": " + log_exception_text(_ex));
        _ok = false;
    }
    if (_buf >= 0 && buffer_exists(_buf)) {
        dev_count_destroy(DevRes.BUFFER, buffer_get_size(_buf));
        buffer_delete(_buf);
    }
    if (_ok) log_info("input", "overrides saved: " + _path); else log_error("input", "overrides NOT saved: " + _path);
    return _ok;
}

/// @function input_overrides_load()
/// @description Reads the overrides file if present. Invalid entries are dropped with a WARN; a corrupt file is
///              ignored (defaults are used). Does not compile: callers (input_init) compile afterwards.
/// @returns {Real} Binding lists applied
function input_overrides_load() {
    var _I = global.__input;
    _I.overrides = {};
    var _path = input_overrides_path();
    if (!file_exists(_path)) return 0;
    var _doc = undefined;
    var _buf = -1;
    try {
        _buf = buffer_load(_path);
        if (_buf < 0) throw ("buffer_load failed");
        dev_count_create(DevRes.BUFFER, buffer_get_size(_buf));
        if (buffer_get_size(_buf) >= 3 && buffer_peek(_buf, 0, buffer_u8) == 0xEF) buffer_seek(_buf, buffer_seek_start, 3);
        _doc = json_parse(buffer_read(_buf, buffer_string));
    } catch (_ex) {
        log_warn("input", "overrides file ignored (" + _path + "): " + log_exception_text(_ex));
        _doc = undefined;
    }
    if (_buf >= 0 && buffer_exists(_buf)) {
        dev_count_destroy(DevRes.BUFFER, buffer_get_size(_buf));
        buffer_delete(_buf);
    }
    var _ov = is_struct(_doc) ? _doc[$ "overrides"] : undefined;
    if (!is_struct(_ov)) return 0;
    var _count = 0;
    var _ids = variable_struct_get_names(_ov);
    array_sort(_ids, true);
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _id = _ids[_i];
        var _A = _I.actions[$ _id];
        var _e = _ov[$ _id];
        if (_A == undefined || !is_struct(_e)) { log_warn("input", "overrides: unknown action '" + _id + "' dropped"); continue; }
        var _slots = input__slots(_A.type);
        var _devs = ["kbm", "pad"];
        for (var _d = 0; _d < 2; _d++) {
            var _de = _e[$ _devs[_d]];
            if (!is_struct(_de)) continue;
            for (var _s = 0; _s < array_length(_slots); _s++) {
                var _l = _de[$ _slots[_s]];
                if (_l == undefined) continue;
                var _errs = [];
                input__check_list(_l, _devs[_d] + "." + _slots[_s], (_d == 0) ? InputDevice.KBM : InputDevice.PAD, _errs);
                if (array_length(_errs) > 0) {
                    log_warn("input", "overrides: " + _id + "." + _devs[_d] + "." + _slots[_s] + " dropped: " + _errs[0].message);
                    continue;
                }
                var _oa = _I.overrides[$ _id];
                if (!is_struct(_oa)) { _oa = {}; _I.overrides[$ _id] = _oa; }
                var _ob = _oa[$ _devs[_d]];
                if (!is_struct(_ob)) { _ob = {}; _oa[$ _devs[_d]] = _ob; }
                _ob[$ _slots[_s]] = input__normalise_list(_l);
                _count += 1;
            }
        }
    }
    log_info("input", "overrides loaded: " + string(_count) + " lists from " + _path);
    return _count;
}

// =====================================================================================
// Selftest hooks (no hardware): drive the source table by binding text
// =====================================================================================

/// @function input__test_begin()
/// @description Enters test mode: hardware polling off, all states reset, context stack saved and reset to the
///              base (so a test run from the open console does not lose the console's context).
function input__test_begin() {
    var _I = global.__input;
    if (!_I.test_mode) {
        _I.test_saved = {
            ctx: util_deep_copy(_I.ctx_stack), owner: util_deep_copy(_I.owner_stack),
            pend_ctx: util_deep_copy(_I.pend_ctx), pend_owner: util_deep_copy(_I.pend_owner)
        };
    }
    _I.test_mode = true;
    input__ctx_reset();
    input_reset_states();
}

/// @function input__test_end()
/// @description Leaves test mode: states reset, the saved context stack restored.
function input__test_end() {
    var _I = global.__input;
    input__ctx_reset();
    var _sv = _I[$ "test_saved"];
    if (is_struct(_sv)) {
        _I.ctx_stack = _sv.ctx;
        _I.owner_stack = _sv.owner;
        _I.pend_ctx = _sv.pend_ctx;
        _I.pend_owner = _sv.pend_owner;
        _I.test_saved = undefined;
    }
    input_reset_states();
    _I.test_mode = false;
}

/// @function input__test_cleanup()
/// @description Selftest runner safety net: leaves test mode if a test threw inside it.
function input__test_cleanup() {
    if (variable_global_exists("__input") && global.__input.test_mode) input__test_end();
}

/// Sets a source ("key:e", "pad:a", ...) down/up for the next input__step (test mode). Returns false if unbound.
function input__test_set(_key, _down) {
    var _I = global.__input;
    var _idx = _I.src_index[$ _key];
    if (_idx == undefined) return false;
    _I.src_down[_idx] = _down;
    _I.src_value[_idx] = _down ? 1 : 0;
    return true;
}

/// First plain binding of a button action for a device ("kbm"/"pad"), e.g. to press "primary" whatever it is bound to.
function input__test_first_binding(_id, _dev) {
    var _l = input_bind_get(_id, _dev, "btn");
    for (var _i = 0; _i < array_length(_l); _i++) if (string_pos("+", _l[_i]) == 0) return _l[_i];
    return "";
}

/// Resets the context stack to the base GAMEPLAY context (tests / new game).
function input__ctx_reset() {
    var _I = global.__input;
    _I.ctx_stack = [InputCtx.GAMEPLAY];
    _I.owner_stack = ["base"];
    _I.pend_ctx = [InputCtx.GAMEPLAY];
    _I.pend_owner = ["base"];
    _I.ops = [];
}
