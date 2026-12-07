// scr_cut_view (IDE folder Story) — Step 37: what a scene shows (prefix cut_view_): letterbox bars, fade, camera moves,
// the interactive hint and the dialogue-box stub (typewriter + choices; Step 38 replaces the box behind the same
// say / choice calls). The box reads input itself in the CUTSCENE context (ui_accept, ui_nav, mouse, keys 1-9), so no UI
// screen is pushed. Draw functions only read state.

#macro CUT_LB_H        36         // letterbox bar height, GUI px
#macro CUT_LB_SLIDE_S  0.4
#macro CUT_TYPE_CPS    40         // typewriter characters per second
#macro CUT_BOX_W       720
#macro CUT_BOX_H       120

/// @function cut_view_init()
function cut_view_init() {
    global.__cutview = {
        locked: false, lb: 0, lb_want: false, fade: 0, fade_from: 0, fade_to: 0, fade_t: 0, fade_s: 0,
        cam_on: false, cam_x: 0, cam_y: 0, from_x: 0, from_y: 0, cam_t: 0, cam_s: 0, follow: -1, zoom: 1,
        serial: 0, say: undefined, accept: false, nav: 0, hint: "", hint_run: undefined, box: [0, 0, 0, 0]
    };
    render_register(RenderPass.GUI, CUT_OWNER, cut_view__draw, 455);
}

/// @function cut_view_shutdown()
function cut_view_shutdown() {
    render_unregister_owner(CUT_OWNER);
    global.__cutview = undefined;
}

/// @function cut_view_reset()
/// @description Clears every effect (start, end, rewind).
function cut_view_reset() {
    var _V = global.__cutview;
    _V.fade = 0; _V.fade_to = 0; _V.fade_s = 0;
    _V.cam_on = false; _V.follow = -1;
    if (_V.zoom != 1) { _V.zoom = 1; cam_set_zoom(1); }
    _V.say = undefined;
    _V.accept = false;
    _V.nav = 0;
}

/// @function cut_view_set_locked(locked, run)
/// @description Every Step: bars follow the run only while it controls the player; the hint shows during interactive waits.
function cut_view_set_locked(_locked, _R) {
    var _V = global.__cutview;
    if (_locked && !_V.locked) {                     // control taken back: the hero must not keep walking
        var _hero = actor_player_hero();
        if (_hero != undefined) { _hero.vel_x = 0; _hero.vel_y = 0; if (_hero.state == ActorState.DODGE) actor_set_state(_hero, ActorState.IDLE); }
    }
    if (_V.locked && !_locked) {
        _V.cam_on = false;
        _V.follow = -1;
        if (_V.zoom != 1) { _V.zoom = 1; cam_set_zoom(1); }
        if (_R != undefined) { var _h = actor_player_hero(); if (_h != undefined) cam_snap(_h.pos_x, _h.pos_y); }
    }
    _V.locked = _locked;
    _V.lb_want = _locked && _R.letterbox;
    var _hint = "";
    if (_R != undefined && _R.interactive) {
        var _c = cut__find_interactive(_R.main);
        if (_c != undefined) _hint = _c.a.hint;
    }
    if (_hint != _V.hint) {
        _V.hint = _hint;
        _V.hint_run = (_hint == "") ? undefined : ui_text_build(T(_hint), FontSize.TITLE, min(420, render_gui_w() - 48));
    }
}

/// @function cut_view_update(dt)
function cut_view_update(_dt) {
    var _V = global.__cutview;
    var _step = _dt / CUT_LB_SLIDE_S;
    _V.lb = _V.lb_want ? min(1, _V.lb + _step) : max(0, _V.lb - _step);
    if (_V.fade_s > 0) {
        _V.fade_t += _dt;
        var _k = clamp(_V.fade_t / _V.fade_s, 0, 1);
        _V.fade = lerp(_V.fade_from, _V.fade_to, _k);
        if (_k >= 1) _V.fade_s = 0;
    }
    if (_V.cam_s > 0) _V.cam_t += _dt;
    var _s = _V.say;
    if (_s != undefined && _s.result < 0) _s.chars += _dt * CUT_TYPE_CPS;
}

// ---- fade + camera ----------------------------------------------------------------------------------------------

/// @function cut_view_fade(alpha, seconds)
function cut_view_fade(_to, _s) {
    var _V = global.__cutview;
    _V.fade_from = _V.fade;
    _V.fade_to = clamp(_to, 0, 1);
    _V.fade_t = 0;
    _V.fade_s = _s;
    if (_s <= 0) _V.fade = _V.fade_to;
}

/// @function cut_view_cam_pan(x, y, seconds)
function cut_view_cam_pan(_x, _y, _s) {
    var _V = global.__cutview;
    _V.from_x = cam_center_x();
    _V.from_y = cam_center_y();
    _V.cam_x = _x;
    _V.cam_y = _y;
    _V.cam_t = 0;
    _V.cam_s = _s;
    _V.follow = -1;
    _V.cam_on = true;
}

/// @function cut_view_cam_follow(aid)
function cut_view_cam_follow(_aid) {
    var _V = global.__cutview;
    _V.follow = _aid;
    _V.cam_on = true;
}

/// @function cut_view_cam_zoom(zoom)
/// @description 1 or 2: a clean cut (integer scale only).
function cut_view_cam_zoom(_z) {
    var _V = global.__cutview;
    _V.zoom = (_z >= 2) ? 2 : 1;
    cam_set_zoom(_V.zoom);
    if (!_V.cam_on) {                      // keep looking where the camera is
        _V.cam_x = cam_center_x(); _V.cam_y = cam_center_y(); _V.from_x = _V.cam_x; _V.from_y = _V.cam_y; _V.cam_s = 0; _V.cam_on = true;
    }
}

/// @function cut_view_camera_apply()
/// @description obj_game Step after the player set its camera target, before cam_update: the scene's camera wins.
function cut_view_camera_apply() {
    var _V = global.__cutview;
    if (_V == undefined || !_V.cam_on) return;
    if (_V.follow >= 0) {
        var _a = actor_get(_V.follow);
        if (_a != undefined) cam_snap(_a.pos_x, _a.pos_y);
        return;
    }
    var _k = (_V.cam_s > 0) ? clamp(_V.cam_t / _V.cam_s, 0, 1) : 1;
    _k = _k * _k * (3 - 2 * _k);
    cam_snap(lerp(_V.from_x, _V.cam_x, _k), lerp(_V.from_y, _V.cam_y, _k));
}

// ---- dialogue-box stub ------------------------------------------------------------------------------------------

function cut_view__box_new(_name, _text, _choices) {
    var _V = global.__cutview;
    _V.serial += 1;
    var _w = min(CUT_BOX_W, render_gui_w() - 32);
    var _inner = _w - 32;
    var _s = {
        token: _V.serial, result: -1, focus: 0, chars: 0,
        name_run: (_name == "") ? undefined : ui_text_build(_name, FontSize.TITLE, 0),
        text_run: (_text == "") ? undefined : ui_text_build(_text, FontSize.TITLE, _inner),
        choices: []
    };
    for (var _i = 0; _i < array_length(_choices); _i++)
        array_push(_s.choices, ui_text_build(string(_i + 1) + ". " + _choices[_i], FontSize.BODY, _inner - 8));
    _V.say = _s;
    _V.accept = false;
    return _s.token;
}

/// @function cut_view_say(speaker_name, text)
/// @returns {Real} Token for cut_view_say_done / _close
function cut_view_say(_name, _text) { return cut_view__box_new(_name, _text, []); }

/// @function cut_view_say_done(token)
/// @returns {Bool} The line was accepted, or another one replaced it
function cut_view_say_done(_token) {
    var _s = global.__cutview.say;
    if (_s == undefined || _s.token != _token) return true;
    if (_s.result < 0) return false;
    global.__cutview.say = undefined;
    return true;
}

/// @function cut_view_say_close(token)
/// @description -1 closes whatever is open.
function cut_view_say_close(_token) {
    var _V = global.__cutview;
    if (_V.say != undefined && (_token < 0 || _V.say.token == _token)) _V.say = undefined;
}

/// @function cut_view_choice(texts)
/// @returns {Real} Token
function cut_view_choice(_texts) { return cut_view__box_new("", "", _texts); }

/// @function cut_view_choice_result(token)
/// @returns {Real} Picked index, -1 while open (0 if the box was replaced)
function cut_view_choice_result(_token) {
    var _s = global.__cutview.say;
    if (_s == undefined || _s.token != _token) return 0;
    if (_s.result < 0) return -1;
    global.__cutview.say = undefined;
    return _s.result;
}

/// @function cut_view_input()
/// @description Once per sim Step before the runs tick. Only while the scene holds the CUTSCENE context.
function cut_view_input() {
    var _V = global.__cutview;
    var _s = _V.say;
    if (_s == undefined || !_V.locked || con_is_open() || input_ctx_top() != InputCtx.CUTSCENE) return;
    var _mx = render_win_to_gui_x(window_mouse_get_x()), _my = render_win_to_gui_y(window_mouse_get_y());
    var _click = mouse_check_button_pressed(mb_left);
    var _n = array_length(_s.choices);
    if (_n == 0) {
        if (input_pressed("ui_accept") || _click) {
            var _len = (_s.text_run == undefined) ? 0 : _s.text_run.n;
            if (_s.chars < _len) _s.chars = _len;          // first press completes the line
            else _s.result = 0;
        }
        return;
    }
    var _ny = input_nav_y("ui_nav");
    if (_ny != 0) _s.focus = (_s.focus + sign(_ny) + _n) mod _n;
    var _lh = font_line_h(FontSize.BODY) + 4;
    var _top = _V.box[1] + 10;
    var _over = -1;
    var _cy = _top;
    for (var _i = 0; _i < _n; _i++) {
        var _h = _s.choices[_i].lines * _lh;
        if (_mx >= _V.box[0] && _mx < _V.box[0] + _V.box[2] && _my >= _cy && _my < _cy + _h) _over = _i;
        _cy += _h;
    }
    if (_over >= 0) _s.focus = _over;
    var _pick = -1;
    if (input_pressed("ui_accept")) _pick = _s.focus;
    else if (_click && _over >= 0) _pick = _over;
    for (var _k = 0; _k < _n; _k++) if (keyboard_check_pressed(ord("1") + _k)) _pick = _k;
    if (_pick >= 0) _s.result = _pick;
}

// ---- draw -------------------------------------------------------------------------------------------------------

function cut_view__draw() {
    var _V = global.__cutview;
    if (_V == undefined || !instance_exists(obj_game) || (obj_game.state != GameState.PLAYING && obj_game.state != GameState.PAUSED)) return;
    var _gw = render_gui_w(), _gh = render_gui_h();
    if (_V.fade > 0) render_rect(0, 0, _gw, _gh, c_black, _V.fade);
    var _bar = round(CUT_LB_H * _V.lb);
    if (_bar > 0) {
        render_rect(0, 0, _gw, _bar, c_black, 1);
        render_rect(0, _gh - _bar, _gw, _bar, c_black, 1);
    }
    if (_V.hint_run != undefined) {
        var _hw = _V.hint_run.w + 24, _hh = _V.hint_run.lines * font_line_h(FontSize.TITLE) + 12;
        var _hx = (_gw - _hw) div 2, _hy = 56;
        ui_nine_draw("panel_stone", "normal", _hx, _hy, _hw, _hh);
        ui_text_draw_run(_V.hint_run, _hx + 12, _hy + 6, ui_theme_colour("text"), 1, 0, 0, UiFx.SHADOW, ui_theme_colour("shadow"));
    }
    var _s = _V.say;
    if (_s == undefined) return;
    var _tx = ui_theme_colour("text"), _sh = ui_theme_colour("shadow");
    var _w = min(CUT_BOX_W, _gw - 32);
    var _h = min(CUT_BOX_H, floor(_gh * 0.4));
    var _lhb = font_line_h(FontSize.BODY) + 4;
    var _n = array_length(_s.choices);
    if (_n > 0) {
        var _need = 20;
        for (var _c = 0; _c < _n; _c++) _need += _s.choices[_c].lines * _lhb;
        _h = clamp(_need, 48, floor(_gh * 0.4));
    }
    var _x = (_gw - _w) div 2, _y = _gh - _h - max(8, _bar);
    _V.box[0] = _x; _V.box[1] = _y; _V.box[2] = _w; _V.box[3] = _h;
    ui_nine_draw("panel_stone", "normal", _x, _y, _w, _h);
    if (_s.name_run != undefined) {
        var _nh = font_line_h(FontSize.TITLE) + 8;
        ui_nine_draw("panel_stone", "normal", _x + 8, _y - _nh + 2, _s.name_run.w + 20, _nh);
        ui_text_draw_run(_s.name_run, _x + 18, _y - _nh + 6, ui_theme_colour("title"), 1, 0, 0, UiFx.SHADOW, _sh);
    }
    if (_n > 0) {
        var _cy = _y + 10;
        for (var _i = 0; _i < _n; _i++) {
            var _rh = _s.choices[_i].lines * _lhb;
            if (_i == _s.focus) render_rect(_x + 10, _cy - 2, _w - 20, _rh, ui_theme_colour("row_hover"), 1);
            ui_text_draw_run(_s.choices[_i], _x + 16, _cy, _tx, 1, 0, 0, UiFx.SHADOW, _sh);
            _cy += _rh;
        }
        return;
    }
    // typewriter: the first `chars` glyphs of the wrapped run
    var _r = _s.text_run;
    if (_r == undefined) return;
    font_refresh_parts();
    var _show = min(_r.n, floor(_s.chars));
    var _lh = font_line_h(FontSize.TITLE), _asc = font_ascent(FontSize.TITLE);
    var _line = 0;
    for (var _g = 0; _g < _show; _g++) {
        while (_line + 1 < _r.lines && _g >= _r.line_start[_line + 1]) _line += 1;
        font_draw_glyph(FontSize.TITLE, _r.gl[_g], _x + 16 + _r.gx[_g], _y + 12 + _line * _lh + _asc, _tx, 1);
    }
    if (_show >= _r.n && _V.locked) render_rect(_x + _w - 18, _y + _h - 14, 8, 6, ui_theme_colour("title"), 1);
}
