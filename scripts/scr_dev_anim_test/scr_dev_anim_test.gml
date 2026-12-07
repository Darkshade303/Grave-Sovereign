// scr_dev_anim_test (IDE folder Debug) — Step 14 viewer GameState.ANIM_TEST for the layered hero rig: one big
// character (zoom 2-8x) plus the four directions at 2x, every clip, live tint / hair / layer switches, anchors, the
// frame box with a pixel grid, and a flash for every animation event that fires. No new objects: a state of
// obj_game. Console: `animtest [clip] [dir]` (enter / jump), `animtest off` (back to MENU). `reload art` refreshes
// the viewer (the rig and its looks recompile; the clip is kept by name).
// Keys (raw keyboard, ignored while the console is open):
//   Up / Down clip   Left / Right direction   + / - speed 0.25-2x   Space pause   , / . step a frame
//   mouse wheel zoom 2-8x   1-9 layers   H hair style   S skin   C hair colour   R robe colours   A anchors   G grid
// Appearance choices come from datafiles/data/appearance.json (the same file the Step 17 character creator uses).

#macro ATEST_ANIM_OWNER "anim_test"
#macro ATEST_ANIM_RIG   "humanoid"
#macro ATEST_ANIM_FLASH 6           // event flash slots
#macro ATEST_ANIM_FLASH_T 50        // Steps a flash stays

/// @function dev_animtest_init()
/// @description Boot (after anim_init): registers the `animtest` command.
function dev_animtest_init() {
    global.__animtest = undefined;
    global.__animtest_req = { clip: "", dir: "" };
    con_register("animtest", "ANIM_TEST viewer: animtest [clip] [dir] | animtest off", dev_animtest__cmd,
        [{ name: "clip", type: "string", optional: true, def: "" }, { name: "dir", type: "string", optional: true, def: "" }]);
}

function dev_animtest__cmd(_a) {
    if (!instance_exists(obj_game)) { con_error("animtest: obj_game missing"); return; }
    var _clip = string_lower(_a.clip);
    var _in = (obj_game.state == GameState.ANIM_TEST);
    if (_clip == "off") {
        if (!_in) { con_print("animtest already off"); return; }
        with (obj_game) state_change(GameState.MENU);
        con_ok("animtest off (state MENU)");
        return;
    }
    if (!anim_rig_exists(ATEST_ANIM_RIG)) { con_error("animtest: rig '" + ATEST_ANIM_RIG + "' not loaded (python tools\\art\\gen_hero.py, then reload art)"); return; }
    if (_clip != "" && anim_clip(ATEST_ANIM_RIG, _clip) < 0) {
        con_error("animtest: unknown clip '" + _clip + "' (clips: " + dev_animtest__clip_list() + ")");
        return;
    }
    var _dir = string_lower(_a.dir);
    if (_dir != "" && anim_dir(ATEST_ANIM_RIG, _dir) < 0) { con_error("animtest: unknown direction '" + _dir + "' (down, up, right, left)"); return; }
    global.__animtest_req = { clip: _clip, dir: _dir };
    if (_in) dev_animtest__apply_req(global.__animtest);
    else with (obj_game) state_change(GameState.ANIM_TEST);
    con_ok("animtest " + (_clip == "" ? "on" : _clip) + (_dir == "" ? "" : " " + _dir));
}

function dev_animtest__clip_list() {
    var _s = "";
    for (var _i = 0; _i < anim_clip_count(ATEST_ANIM_RIG); _i++) _s += (_i > 0 ? ", " : "") + anim_clip_name(ATEST_ANIM_RIG, _i);
    return _s;
}

/// @function dev_animtest_start()
/// @description ANIM_TEST entered: reads appearance.json, builds the look and the player, registers the passes.
function dev_animtest_start() {
    var _app = data_load_json("data/appearance.json");
    if (!is_struct(_app)) log_warn("animtest", "data/appearance.json missing or invalid: grey look");
    var _T = {
        app: _app, look: undefined, player: undefined,
        clip_name: "idle", dir: 0, paused: false, rate: 1, zoom: 6, anchors: true, grid: true,
        skin_i: 0, hair_i: 0, style_i: 0, robe_i: 0,
        toggles: ["body", "body_smallclothes", "outfit_robe", "outfit_robe_trim", "cloak_plain", "headgear_hood_up",
                  "main_hand_bone_staff", "off_hand_grimoire", "tools"],
        tools: ["main_hand_fishing_rod", "main_hand_pick", "outfit_shackles"],
        tools_on: true,
        flash_txt: array_create(ATEST_ANIM_FLASH, ""), flash_t: array_create(ATEST_ANIM_FLASH, 0), flash_next: 0,
        lines: [], line_timer: 0, anchor_names: anim_rig_anchors(ATEST_ANIM_RIG),
        anchor_cols: [c_red, c_lime, c_aqua, c_yellow, c_fuchsia, c_orange]
    };
    global.__animtest = _T;
    // default look (appearance.json default) + tools; cloak and hood start off
    var _layers = [];
    var _d = data_get(_app, "default", {});
    var _dl = data_get(_d, "layers", ["body"]);
    for (var _i = 0; _i < array_length(_dl); _i++) array_push(_layers, _dl[_i]);
    _T.skin_i = dev_animtest__index_of(data_get(_app, "skins", []), data_get(_d, "skin", ""));
    _T.hair_i = dev_animtest__index_of(data_get(_app, "hair_colours", []), data_get(_d, "hair_colour", ""));
    _T.style_i = dev_animtest__index_of(data_get(_app, "hair_styles", []), data_get(_d, "hair_style_male", ""));
    _T.robe_i = dev_animtest__index_of(data_get(_app, "robe_presets", []), data_get(_d, "robe", ""));
    var _style = dev_animtest__row(_app, "hair_styles", _T.style_i);
    if (_style != undefined) array_push(_layers, data_get(_style, "layer", ""));
    for (var _t = 0; _t < array_length(_T.tools); _t++) array_push(_layers, _T.tools[_t]);
    _T.look = anim_look_create(ATEST_ANIM_RIG, _layers, {});
    dev_animtest__apply_tints(_T);
    _T.player = anim_player_create(_T.look);
    _T.player.on_event = method(_T, dev_animtest__on_event);
    dev_animtest__apply_req(_T);
    render_register(RenderPass.GROUND, ATEST_ANIM_OWNER, dev_animtest__draw_ground);
    render_register(RenderPass.ENTITIES, ATEST_ANIM_OWNER, dev_animtest__draw_entities);
    render_register(RenderPass.WORLD_UI, ATEST_ANIM_OWNER, dev_animtest__draw_overlay);
    render_register(RenderPass.GUI, ATEST_ANIM_OWNER, dev_animtest__draw_gui);
    cam_set_bounds(0, 0, VIEW_W, VIEW_H);
    cam_snap(VIEW_W / 2, VIEW_H / 2);
    log_info("animtest", "anim test scene started (" + string(anim_clip_count(ATEST_ANIM_RIG)) + " clips)");
}

/// @function dev_animtest_stop()
function dev_animtest_stop() {
    if (!variable_global_exists("__animtest") || global.__animtest == undefined) return;
    render_unregister_owner(ATEST_ANIM_OWNER);
    cam_clear_bounds();
    global.__animtest = undefined;
    log_info("animtest", "anim test scene stopped");
}

function dev_animtest__index_of(_rows, _id) {
    if (!is_array(_rows)) return 0;
    for (var _i = 0; _i < array_length(_rows); _i++) if (data_get(_rows[_i], "id", "") == _id) return _i;
    return 0;
}

function dev_animtest__row(_app, _list, _i) {
    var _rows = data_get(_app, _list, []);
    if (!is_array(_rows) || array_length(_rows) == 0) return undefined;
    return _rows[((_i mod array_length(_rows)) + array_length(_rows)) mod array_length(_rows)];
}

function dev_animtest__dye_hex(_app, _id) {
    var _dyes = data_get(_app, "dyes", []);
    for (var _i = 0; _i < array_length(_dyes); _i++) if (data_get(_dyes[_i], "id", "") == _id) return data_get(_dyes[_i], "hex", "#ffffff");
    return "#ffffff";
}

/// Tints from the current skin / hair colour / robe preset (allocates a little: key presses only).
function dev_animtest__apply_tints(_T) {
    var _sk = dev_animtest__row(_T.app, "skins", _T.skin_i);
    var _hc = dev_animtest__row(_T.app, "hair_colours", _T.hair_i);
    var _rb = dev_animtest__row(_T.app, "robe_presets", _T.robe_i);
    anim_look_set_tint(_T.look, "skin", asset_tint_colour(data_get(_sk, "hex", "#ffffff")));
    anim_look_set_tint(_T.look, "hair", asset_tint_colour(data_get(_hc, "hex", "#ffffff")));
    anim_look_set_tint(_T.look, "dye_a", asset_tint_colour(dev_animtest__dye_hex(_T.app, data_get(_rb, "dye_a", ""))));
    anim_look_set_tint(_T.look, "dye_b", asset_tint_colour(dev_animtest__dye_hex(_T.app, data_get(_rb, "dye_b", ""))));
}

/// Applies a pending `animtest clip dir` request.
function dev_animtest__apply_req(_T) {
    var _q = global.__animtest_req;
    if (_q.clip != "") _T.clip_name = _q.clip;
    if (_q.dir != "") _T.dir = max(0, anim_dir(ATEST_ANIM_RIG, _q.dir));
    global.__animtest_req = { clip: "", dir: "" };
    dev_animtest__play(_T);
}

function dev_animtest__play(_T) {
    var _ci = anim_clip(ATEST_ANIM_RIG, _T.clip_name);
    if (_ci < 0) { _ci = 0; _T.clip_name = anim_clip_name(ATEST_ANIM_RIG, 0); }
    anim_player_play(_T.player, _ci, true);
    anim_player_set_dir(_T.player, _T.dir);
    _T.line_timer = 0;
}

/// Player event -> a flash line (method of the scene struct).
function dev_animtest__on_event(_name, _frame, _ev) {
    var _txt = _name + "  (frame " + string(_frame);
    var _foot = data_get(_ev, "foot", "");
    if (_foot != "") _txt += ", foot " + _foot;
    _txt += ")";
    flash_txt[flash_next] = _txt;
    flash_t[flash_next] = ATEST_ANIM_FLASH_T;
    flash_next = (flash_next + 1) mod ATEST_ANIM_FLASH;
}

/// @function dev_animtest_update()
/// @description One Step (obj_game Step, ANIM_TEST state).
function dev_animtest_update() {
    var _T = global.__animtest;
    if (_T == undefined) return;
    if (!anim_rig_exists(ATEST_ANIM_RIG)) return;      // a failed `reload art` dropped the rig: freeze until it is back
    var _P = _T.player;
    // `reload art` may have renumbered the clips: keep the clip by name
    var _ci = anim_clip(ATEST_ANIM_RIG, _T.clip_name);
    if (_ci != _P.clip) { if (_ci < 0) _T.clip_name = anim_clip_name(ATEST_ANIM_RIG, 0); dev_animtest__play(_T); }
    if (!con_is_open()) dev_animtest__keys(_T);
    if (!_T.paused) anim_player_update(_P);
    for (var _i = 0; _i < ATEST_ANIM_FLASH; _i++) if (_T.flash_t[_i] > 0) _T.flash_t[_i] -= 1;
    _T.line_timer -= 1;
    if (_T.line_timer <= 0) {
        _T.line_timer = 10;
        dev_animtest__build_lines(_T);
    }
}

function dev_animtest__keys(_T) {
    var _P = _T.player;
    var _nc = anim_clip_count(ATEST_ANIM_RIG);
    var _nd = anim_dir_count(ATEST_ANIM_RIG);
    if (_nc <= 0 || _nd <= 0) return;
    if (keyboard_check_pressed(vk_down) || keyboard_check_pressed(vk_up)) {
        var _c = (_P.clip + (keyboard_check_pressed(vk_down) ? 1 : -1) + _nc) mod _nc;
        _T.clip_name = anim_clip_name(ATEST_ANIM_RIG, _c);
        dev_animtest__play(_T);
    }
    if (keyboard_check_pressed(vk_right) || keyboard_check_pressed(vk_left)) {
        _T.dir = (_T.dir + (keyboard_check_pressed(vk_right) ? 1 : -1) + _nd) mod _nd;
        anim_player_set_dir(_P, _T.dir);
    }
    if (keyboard_check_pressed(vk_add) || keyboard_check_pressed(187)) _T.rate = min(2, _T.rate + 0.25);        // 187 = '=' / '+'
    if (keyboard_check_pressed(vk_subtract) || keyboard_check_pressed(189)) _T.rate = max(0.25, _T.rate - 0.25); // 189 = '-'
    _P.rate = _T.rate;
    if (keyboard_check_pressed(vk_space)) {
        _T.paused = !_T.paused;
        if (!_T.paused && _P.finished) anim_player_play(_P, _P.clip, true);
    }
    if (keyboard_check_pressed(188) || keyboard_check_pressed(190)) {                                              // ',' / '.'
        _T.paused = true;
        anim_player_seek(_P, _P.frame + (keyboard_check_pressed(190) ? 1 : -1), true);
    }
    if (mouse_wheel_up()) _T.zoom = min(8, _T.zoom + 1);
    if (mouse_wheel_down()) _T.zoom = max(2, _T.zoom - 1);
    for (var _k = 0; _k < array_length(_T.toggles); _k++) {
        if (!keyboard_check_pressed(ord("1") + _k)) continue;
        var _id = _T.toggles[_k];
        if (_id == "tools") {
            _T.tools_on = !_T.tools_on;
            for (var _t = 0; _t < array_length(_T.tools); _t++) anim_look_set_layer(_T.look, _T.tools[_t], _T.tools_on);
        } else {
            anim_look_set_layer(_T.look, _id, !anim_look_has_layer(_T.look, _id));
        }
    }
    if (keyboard_check_pressed(ord("H"))) {
        var _old = dev_animtest__row(_T.app, "hair_styles", _T.style_i);
        _T.style_i += 1;
        var _new = dev_animtest__row(_T.app, "hair_styles", _T.style_i);
        if (_old != undefined) anim_look_set_layer(_T.look, data_get(_old, "layer", ""), false);
        if (_new != undefined) anim_look_set_layer(_T.look, data_get(_new, "layer", ""), true);
    }
    if (keyboard_check_pressed(ord("S"))) { _T.skin_i += 1; dev_animtest__apply_tints(_T); }
    if (keyboard_check_pressed(ord("C"))) { _T.hair_i += 1; dev_animtest__apply_tints(_T); }
    if (keyboard_check_pressed(ord("R"))) { _T.robe_i += 1; dev_animtest__apply_tints(_T); }
    if (keyboard_check_pressed(ord("A"))) _T.anchors = !_T.anchors;
    if (keyboard_check_pressed(ord("G"))) _T.grid = !_T.grid;
}

/// Readout strings (Step only; never built in Draw).
function dev_animtest__build_lines(_T) {
    var _P = _T.player;
    var _sk = dev_animtest__row(_T.app, "skins", _T.skin_i);
    var _hc = dev_animtest__row(_T.app, "hair_colours", _T.hair_i);
    var _hs = dev_animtest__row(_T.app, "hair_styles", _T.style_i);
    var _rb = dev_animtest__row(_T.app, "robe_presets", _T.robe_i);
    var _lay = "";
    var _lay2 = "";
    for (var _k = 0; _k < array_length(_T.toggles); _k++) {
        var _id = _T.toggles[_k];
        var _on = (_id == "tools") ? _T.tools_on : anim_look_has_layer(_T.look, _id);
        var _t = string(_k + 1) + (_on ? "+" : "-") + _id + "  ";
        if (_k < 5) _lay += _t; else _lay2 += _t;
    }
    var _anch = "";
    if (_T.anchors) {
        for (var _a = 0; _a < array_length(_T.anchor_names); _a++) {
            var _n = _T.anchor_names[_a];
            _anch += _n + " " + string(anim_anchor_x(_T.look, _P.clip, _P.dir, _P.frame, _n)) + "," + string(anim_anchor_y(_T.look, _P.clip, _P.dir, _P.frame, _n)) + "  ";
        }
    }
    var _st = dev_frame_stats();
    _T.lines = [
        "ANIM_TEST  |  FPS " + string(fps) + " (1% low " + string_format(_st.low1_fps, 1, 0) + ")  |  clip " + string(_P.clip + 1) + "/" + string(anim_clip_count(ATEST_ANIM_RIG))
            + " " + _T.clip_name + "  " + anim_dir_name(ATEST_ANIM_RIG, _P.dir) + "  frame " + string(_P.frame) + "/" + string(anim_clip_frames(ATEST_ANIM_RIG, _P.clip))
            + " @ " + string(anim_clip_fps(ATEST_ANIM_RIG, _P.clip)) + " fps x" + string(_T.rate) + (anim_clip_loop(ATEST_ANIM_RIG, _P.clip) ? " loop" : " once")
            + (_P.finished ? " (ended)" : "") + (_T.paused ? "  PAUSED" : "") + "  zoom " + string(_T.zoom) + "x",
        "skin " + data_get(_sk, "id", "?") + "  hair " + data_get(_hc, "id", "?") + " / " + data_get(_hs, "id", "?") + "  robe " + data_get(_rb, "id", "?"),
        "layers  " + _lay,
        "        " + _lay2,
        _T.anchors ? ("anchors: " + _anch) : "anchors hidden (A)",
        "Up/Down clip  Left/Right dir  +/- speed  Space pause  ,/. step  wheel zoom",
        "1-9 layers  H hair style  S skin  C hair colour  R robe  A anchors  G grid"
    ];
}

// ------------------------------------------------------------------------------------- drawing

#macro ATEST_ANIM_CX   300          // big character: feet x, y (world px)
#macro ATEST_ANIM_FY   220
#macro ATEST_ANIM_SX   40           // direction strip: feet x, first feet y, row step (2x)
#macro ATEST_ANIM_SY   70
#macro ATEST_ANIM_SDY  50

function dev_animtest__draw_ground() {
    if (global.__animtest == undefined) return;
    render_rect(0, 0, VIEW_W, VIEW_H, make_colour_rgb(58, 54, 66), 1);
    render_rect(ATEST_ANIM_SX - 20, ATEST_ANIM_SY - 54, 40, ATEST_ANIM_SDY * 4 + 4, make_colour_rgb(46, 42, 54), 1);
}

function dev_animtest__draw_entities() {
    var _T = global.__animtest;
    if (_T == undefined || !anim_rig_exists(ATEST_ANIM_RIG)) return;
    var _P = _T.player;
    anim_player_draw(_P, ATEST_ANIM_CX, ATEST_ANIM_FY, 1, _T.zoom);
    var _nd = anim_dir_count(ATEST_ANIM_RIG);
    for (var _d = 0; _d < _nd; _d++) anim_draw(_T.look, _P.clip, _d, _P.frame, ATEST_ANIM_SX, ATEST_ANIM_SY + _d * ATEST_ANIM_SDY, 1, 2);
}

/// Frame box + pixel grid + anchors over the big character (world space).
function dev_animtest__draw_overlay() {
    var _T = global.__animtest;
    if (_T == undefined || !anim_rig_exists(ATEST_ANIM_RIG)) return;
    var _P = _T.player;
    var _z = _T.zoom;
    var _x0 = ATEST_ANIM_CX - 8 * _z;
    var _y0 = ATEST_ANIM_FY - 23 * _z;
    if (_T.grid) {
        var _gc = make_colour_rgb(150, 144, 160);
        for (var _i = 0; _i <= 16; _i++) render_rect(_x0 + _i * _z, _y0, 1, 24 * _z, _gc, (_i == 0 || _i == 16 || _i == 8) ? 0.6 : 0.18);
        for (var _j = 0; _j <= 24; _j++) render_rect(_x0, _y0 + _j * _z, 16 * _z, 1, _gc, (_j == 0 || _j == 24 || _j == 23) ? 0.6 : 0.18);
    }
    if (_T.anchors) {
        for (var _a = 0; _a < array_length(_T.anchor_names); _a++) {
            var _n = _T.anchor_names[_a];
            var _ax = ATEST_ANIM_CX + anim_anchor_x(_T.look, _P.clip, _P.dir, _P.frame, _n) * _z;
            var _ay = ATEST_ANIM_FY + anim_anchor_y(_T.look, _P.clip, _P.dir, _P.frame, _n) * _z;
            var _col = _T.anchor_cols[_a mod array_length(_T.anchor_cols)];
            render_rect(_ax - 3, _ay, 7, 1, _col, 1);
            render_rect(_ax, _ay - 3, 1, 7, _col, 1);
        }
    }
}

function dev_animtest__draw_gui() {
    var _T = global.__animtest;
    if (_T == undefined) return;
    var _font = draw_get_font();
    var _col = draw_get_colour();
    var _alpha = draw_get_alpha();
    var _ha = draw_get_halign();
    var _va = draw_get_valign();
    draw_set_font(-1);
    draw_set_halign(fa_left);
    draw_set_valign(fa_top);
    var _n = array_length(_T.lines);
    var _gy = render_gui_h() - _n * 16 - 12;
    render_rect(4, _gy - 4, render_gui_w() - 8, _n * 16 + 8, c_black, 0.6);
    draw_set_alpha(1);
    draw_set_colour(c_white);
    for (var _i = 0; _i < _n; _i++) draw_text(10, _gy + _i * 16, _T.lines[_i]);
    // direction labels next to the 2x strip
    draw_set_colour(make_colour_rgb(230, 223, 203));
    for (var _d = 0; _d < anim_dir_count(ATEST_ANIM_RIG); _d++) {
        draw_text(render_world_to_gui_x(ATEST_ANIM_SX + 22), render_world_to_gui_y(ATEST_ANIM_SY + _d * ATEST_ANIM_SDY - 30), anim_dir_name(ATEST_ANIM_RIG, _d));
    }
    // event flashes (newest at the top), fading out
    var _fx = render_gui_w() - 12;
    var _fy = 12;
    draw_set_halign(fa_right);
    var _row = 0;
    for (var _k = 0; _k < ATEST_ANIM_FLASH; _k++) {                 // newest first
        var _s = (_T.flash_next - 1 - _k + ATEST_ANIM_FLASH * 2) mod ATEST_ANIM_FLASH;
        if (_T.flash_t[_s] <= 0) continue;
        draw_set_alpha(clamp(_T.flash_t[_s] / ATEST_ANIM_FLASH_T * 1.5, 0, 1));
        draw_set_colour(make_colour_rgb(160, 230, 140));
        draw_text(_fx, _fy + _row * 16, "EVENT " + _T.flash_txt[_s]);
        _row += 1;
    }
    draw_set_font(_font);
    draw_set_colour(_col);
    draw_set_alpha(_alpha);
    draw_set_halign(_ha);
    draw_set_valign(_va);
}
