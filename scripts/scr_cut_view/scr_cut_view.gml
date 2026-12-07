// scr_cut_view (IDE folder Story) — Step 37: what a scene shows (prefix cut_view_): letterbox bars, fade, camera moves,
// the interactive hint, and the say / choice calls (Step 38: they show through scr_dlg_ui). Draw functions only read state.

#macro CUT_LB_H        36         // letterbox bar height, GUI px
#macro CUT_LB_SLIDE_S  0.4
#macro CUT_TYPE_CPS    40         // only for the timing of lines nobody can accept

/// @function cut_view_init()
function cut_view_init() {
    global.__cutview = {
        locked: false, lb: 0, lb_want: false, fade: 0, fade_from: 0, fade_to: 0, fade_t: 0, fade_s: 0,
        cam_on: false, cam_x: 0, cam_y: 0, from_x: 0, from_y: 0, cam_t: 0, cam_s: 0, follow: -1, zoom: 1,
        hint: "", hint_run: undefined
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
    dlg_ui_close(-1);
    var _talk = dlg_active();                      // a scene that ends or rewinds takes its conversation with it
    if (_talk != undefined && _talk.source == "cut" && !_talk.headless) dlg_end("scene over");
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
}

/// @function cut_view_bar()
/// @returns {Real} Letterbox bar height now, GUI px
function cut_view_bar() {
    return (global.__cutview == undefined) ? 0 : round(CUT_LB_H * global.__cutview.lb);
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

/// @function cut_view_cam_release()
/// @description Step 40: the scene moved elsewhere; the camera follows the hero again.
function cut_view_cam_release() {
    var _V = global.__cutview;
    _V.cam_on = false;
    _V.follow = -1;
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

// ---- say / choice (shown by scr_dlg_ui) --------------------------------------------------------------------------

/// @function cut_view_say(speaker_name, text, [emote])
/// @returns {Real} Token for cut_view_say_done / _close
function cut_view_say(_name, _text, _emote = "") { return dlg_ui_open(_name, _text, _emote, [], "cut"); }

/// @function cut_view_say_done(token)
/// @returns {Bool} The line was accepted, or another one replaced it
function cut_view_say_done(_token) {
    if (!dlg_ui_is_open(_token)) return true;
    if (dlg_ui_result(_token) < 0) return false;
    dlg_ui_close(_token);
    return true;
}

/// @function cut_view_say_close(token)
/// @description -1 closes whatever a cutscene has open.
function cut_view_say_close(_token) { dlg_ui_close(_token); }

/// @function cut_view_choice(texts)
/// @returns {Real} Token
function cut_view_choice(_texts) {
    var _l = [];
    for (var _i = 0; _i < array_length(_texts); _i++) array_push(_l, { text: _texts[_i], enabled: true, reason: "" });
    return dlg_ui_open("", "", "", _l, "cut");
}

/// @function cut_view_choice_result(token)
/// @returns {Real} Picked index, -1 while open (0 if the box was replaced)
function cut_view_choice_result(_token) {
    if (!dlg_ui_is_open(_token)) return 0;
    var _r = dlg_ui_result(_token);
    if (_r >= 0) dlg_ui_close(_token);
    return _r;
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
}
