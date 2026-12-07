// scr_dlg_ui (IDE folder Story) — Step 38: the dialogue box (prefix dlg_ui_), used by conversations and by the cutscene
// say / choice ops. Name plate + emote, typewriter, 3 lines per page, choices (keys 1-9, mouse, pad), history (H),
// auto mode (A), hold accept to fast-forward. It reads input only while the DIALOGUE or CUTSCENE context is on top,
// so no UI screen is pushed. Draw functions only read state.

#macro DLG_UI_OWNER     "dlg_ui"
#macro DLG_UI_W         720
#macro DLG_UI_LINES     3
#macro DLG_UI_PAD       14
#macro DLG_HISTORY_MAX  100
#macro DLG_FF_DELAY_S   0.35      // accept held this long = fast-forward
#macro DLG_FF_STEP_S    0.15

/// @function dlg_ui_init()
function dlg_ui_init() {
    var _c = data_bal("dialogue", {});
    global.__dlgui = {
        box: undefined, serial: 0, pace: data_get(_c, "speed", "normal"), auto: false, held: 0, auto_t: 0,
        cps: data_get(_c, "cps", { slow: 20, normal: 40, fast: 80 }),
        auto_per_char: data_get(_c, "auto_s_per_char", 0.04), auto_base: data_get(_c, "auto_base_s", 1.2),
        history: [], hist_open: false, hist_scroll: 0, hist_runs: undefined, us: 0
    };
    render_register(RenderPass.GUI, DLG_UI_OWNER, dlg_ui__draw, 456);
}

/// @function dlg_ui_shutdown()
function dlg_ui_shutdown() {
    render_unregister_owner(DLG_UI_OWNER);
    global.__dlgui = undefined;
}

/// @function dlg_ui_reset()
/// @description No box, no history view (menu, load, new game).
function dlg_ui_reset() {
    var _U = global.__dlgui;
    _U.box = undefined;
    _U.hist_open = false;
    _U.held = 0;
}

/// @function dlg_ui_speed_set(mode)
/// @returns {Bool} slow | normal | fast | instant
function dlg_ui_speed_set(_mode) {
    if (_mode != "instant" && global.__dlgui.cps[$ _mode] == undefined) return false;
    global.__dlgui.pace = _mode;
    return true;
}

/// @function dlg_ui_open(name, text, emote, choices, [owner])
/// @description Replaces whatever the box shows.
/// @param {Array<Struct>} _choices {text, enabled, reason}; empty = a plain line
/// @returns {Real} Token
function dlg_ui_open(_name, _text, _emote, _choices, _owner = "dlg") {
    var _U = global.__dlgui;
    _U.serial += 1;
    var _w = min(DLG_UI_W, render_gui_w() - 32);
    var _inner = _w - DLG_UI_PAD * 2;
    var _B = {
        token: _U.serial, owner: _owner, result: -1, focus: 0, page: 0, chars: 0, w: _w,
        name_run: (_name == "") ? undefined : ui_text_build(_name, FontSize.TITLE, 0),
        text_run: (_text == "") ? undefined : ui_text_build(_text, FontSize.TITLE, _inner),
        icon: (_emote == "") ? -1 : ui_icon("emote_" + _emote),
        choices: [], rows_y: array_create(array_length(_choices), 0), rows_h: array_create(array_length(_choices), 0),
        bx: 0, by: 0, h: 0, cy: 0, ch: 0
    };
    for (var _i = 0; _i < array_length(_choices); _i++) {
        var _o = _choices[_i];
        var _label = string(_i + 1) + ". " + _o.text + ((_o.reason == "") ? "" : "  " + _o.reason);
        array_push(_B.choices, { run: ui_text_build(_label, FontSize.BODY, _inner - 8), enabled: _o.enabled });
    }
    while (_B.focus < array_length(_B.choices) - 1 && !_B.choices[_B.focus].enabled) _B.focus += 1;
    _U.box = _B;
    _U.auto_t = 0;
    if (_U.pace == "instant") _B.chars = dlg_ui__page_end(_B);
    if (_text != "") dlg_ui_history_add(_name, _text);
    dlg_ui__layout(_B);
    return _B.token;
}

/// @function dlg_ui_result(token)
/// @returns {Real} -1 while open (or replaced), 0 = line read, else the picked choice (0-based)
function dlg_ui_result(_token) {
    var _B = global.__dlgui.box;
    return (_B == undefined || _B.token != _token) ? -1 : _B.result;
}

/// @function dlg_ui_is_open(token)
/// @returns {Bool}
function dlg_ui_is_open(_token) {
    var _B = global.__dlgui.box;
    return _B != undefined && _B.token == _token;
}

/// @function dlg_ui_close(token)
/// @description -1 closes the box only if a cutscene line / choice owns it.
function dlg_ui_close(_token) {
    if (!variable_global_exists("__dlgui") || global.__dlgui == undefined) return;
    var _U = global.__dlgui;
    if (_U.box == undefined) return;
    if (_U.box.token == _token || (_token < 0 && _U.box.owner == "cut")) { _U.box = undefined; _U.hist_open = false; }
}

/// @function dlg_ui_history_add(name, text)
function dlg_ui_history_add(_name, _text) {
    var _h = global.__dlgui.history;
    array_push(_h, { name: _name, text: _text });
    while (array_length(_h) > DLG_HISTORY_MAX) array_delete(_h, 0, 1);
    global.__dlgui.hist_runs = undefined;
}

/// @function dlg_ui_history()
/// @returns {Array<Struct>} {name, text}, oldest first (read only)
function dlg_ui_history() { return global.__dlgui.history; }

function dlg_ui__lines(_B) { return (_B.text_run == undefined) ? 0 : _B.text_run.lines; }

function dlg_ui__pages(_B) { return max(1, (dlg_ui__lines(_B) + DLG_UI_LINES - 1) div DLG_UI_LINES); }

function dlg_ui__page_start(_B) {
    return (_B.text_run == undefined || _B.page == 0) ? 0 : _B.text_run.line_start[_B.page * DLG_UI_LINES];
}

/// Glyph index one past the current page.
function dlg_ui__page_end(_B) {
    var _r = _B.text_run;
    if (_r == undefined) return 0;
    var _next = (_B.page + 1) * DLG_UI_LINES;
    return (_next < _r.lines) ? _r.line_start[_next] : _r.n;
}

function dlg_ui__typed(_B) { return _B.chars >= dlg_ui__page_end(_B); }

/// Choices are pickable on the last page once it is typed out.
function dlg_ui__choosing(_B) {
    return array_length(_B.choices) > 0 && _B.page >= dlg_ui__pages(_B) - 1 && dlg_ui__typed(_B);
}

/// Accept / auto / fast-forward: finish the page, turn it, then report the line as read.
function dlg_ui__step(_B) {
    var _U = global.__dlgui;
    _U.auto_t = 0;
    if (!dlg_ui__typed(_B)) { _B.chars = dlg_ui__page_end(_B); return; }
    if (_B.page < dlg_ui__pages(_B) - 1) {
        _B.page += 1;
        _B.chars = (_U.pace == "instant") ? dlg_ui__page_end(_B) : dlg_ui__page_start(_B);
        return;
    }
    if (array_length(_B.choices) == 0) _B.result = 0;
}

function dlg_ui__pick(_B, _i) {
    if (_i >= 0 && _i < array_length(_B.choices) && _B.choices[_i].enabled) _B.result = _i;
}

/// Where the text box, the choice panel and its rows are this frame.
function dlg_ui__layout(_B) {
    var _gw = render_gui_w(), _gh = render_gui_h();
    var _lh = font_line_h(FontSize.TITLE), _lhb = font_line_h(FontSize.BODY) + 4;
    var _bar = cut_view_bar();
    var _n = array_length(_B.choices);
    var _rows = 0;
    for (var _i = 0; _i < _n; _i++) _rows += _B.choices[_i].run.lines * _lhb;
    _B.bx = (_gw - _B.w) div 2;
    _B.ch = (_n == 0) ? 0 : _rows + 16;
    _B.h = (_B.text_run == undefined && _n > 0) ? 0 : DLG_UI_LINES * _lh + 22;
    _B.by = _gh - _B.h - max(8, _bar + 4);
    _B.cy = _B.by - _B.ch - ((_B.h == 0) ? 0 : (_lh + 14));
    var _y = _B.cy + 8;
    for (var _k = 0; _k < _n; _k++) {
        _B.rows_y[_k] = _y;
        _B.rows_h[_k] = _B.choices[_k].run.lines * _lhb;
        _y += _B.rows_h[_k];
    }
}

/// @function dlg_ui_update(dt)
/// @description Once per Step from dlg_update: layout, input, typewriter, auto mode.
function dlg_ui_update(_dt) {
    var _U = global.__dlgui;
    var _B = _U.box;
    if (_B == undefined) { _U.held = 0; return; }
    if (obj_game.state != GameState.PLAYING || ui_pauses_game()) return;
    var _t0 = get_timer();
    dlg_ui__layout(_B);
    var _ctx = input_ctx_top();
    var _live = !con_is_open() && (_ctx == InputCtx.DIALOGUE || _ctx == InputCtx.CUTSCENE);
    if (_U.hist_open) {
        if (_live) {
            var _d = input_nav_y("dlg_nav");
            if (mouse_wheel_up()) _d = -1;
            if (mouse_wheel_down()) _d = 1;
            _U.hist_scroll = clamp(_U.hist_scroll - sign(_d), 0, max(0, array_length(_U.history) - 1));
            if (input_pressed("dlg_history") || input_pressed("ui_accept") || (_ctx == InputCtx.DIALOGUE && input_pressed("ui_back"))) _U.hist_open = false;
        }
        _U.us = get_timer() - _t0;
        return;
    }
    var _ff = false;
    if (_live) {
        if (input_pressed("dlg_history")) { _U.hist_open = true; _U.hist_scroll = 0; _U.us = get_timer() - _t0; return; }
        if (input_pressed("dlg_auto")) { _U.auto = !_U.auto; _U.auto_t = 0; }
        _U.held = input_held("ui_accept") ? _U.held + _dt : 0;
        _ff = _U.held >= DLG_FF_DELAY_S;
        var _click = mouse_check_button_pressed(mb_left);
        if (dlg_ui__choosing(_B)) {
            var _n = array_length(_B.choices);
            var _ny = input_nav_y("dlg_nav");
            if (_ny != 0) {
                for (var _try = 0; _try < _n; _try++) {
                    _B.focus = (_B.focus + sign(_ny) + _n) mod _n;
                    if (_B.choices[_B.focus].enabled) break;
                }
            }
            var _mx = render_win_to_gui_x(window_mouse_get_x()), _my = render_win_to_gui_y(window_mouse_get_y());
            var _over = -1;
            for (var _i = 0; _i < _n; _i++) if (_mx >= _B.bx && _mx < _B.bx + _B.w && _my >= _B.rows_y[_i] && _my < _B.rows_y[_i] + _B.rows_h[_i]) _over = _i;
            if (_over >= 0 && _B.choices[_over].enabled) _B.focus = _over;
            if (input_pressed("ui_accept")) dlg_ui__pick(_B, _B.focus);
            else if (_click && _over >= 0) dlg_ui__pick(_B, _over);
            for (var _k = 0; _k < min(_n, 9); _k++) if (keyboard_check_pressed(ord("1") + _k)) dlg_ui__pick(_B, _k);
        } else if (input_pressed("ui_accept") || _click) {
            dlg_ui__step(_B);
        }
    } else _U.held = 0;
    if (_B.result < 0) {
        var _end = dlg_ui__page_end(_B);
        if (_U.pace == "instant") _B.chars = _end;
        else _B.chars = min(_end, _B.chars + _dt * _U.cps[$ _U.pace] * (_ff ? 4 : 1));
        if (!dlg_ui__choosing(_B) && dlg_ui__typed(_B)) {
            _U.auto_t += _dt;
            var _wait = _ff ? DLG_FF_STEP_S : (_U.auto ? _U.auto_per_char * (_end - dlg_ui__page_start(_B)) + _U.auto_base : -1);
            if (_wait >= 0 && _U.auto_t >= _wait) dlg_ui__step(_B);
        }
    }
    _U.us = get_timer() - _t0;
}

// ---- draw -------------------------------------------------------------------------------------------------------

function dlg_ui__draw_history() {
    var _U = global.__dlgui;
    var _gw = render_gui_w(), _gh = render_gui_h();
    var _w = min(DLG_UI_W, _gw - 32), _h = _gh - 64;
    var _x = (_gw - _w) div 2, _y = 32;
    var _lh = font_line_h(FontSize.BODY) + 3;
    ui_nine_draw("panel_stone", "normal", _x, _y, _w, _h);
    ui_text_draw_run(ui_text_build(T("dlg.ui.history"), FontSize.TITLE, 0), _x + DLG_UI_PAD, _y + 10, ui_theme_colour("title"), 1);
    var _bottom = _y + _h - 10;
    var _top = _y + 14 + font_line_h(FontSize.TITLE);
    for (var _i = array_length(_U.history) - 1 - _U.hist_scroll; _i >= 0; _i--) {
        var _e = _U.history[_i];
        var _s = (_e.name == "") ? _e.text : _e.name + ": " + _e.text;
        var _r = ui_text_build(_s, FontSize.BODY, _w - DLG_UI_PAD * 2);     // cached by the text engine
        _bottom -= _r.lines * _lh + 4;
        if (_bottom < _top) break;
        ui_text_draw_run(_r, _x + DLG_UI_PAD, _bottom, ui_theme_colour("text"), 1);
    }
}

function dlg_ui__draw() {
    var _U = global.__dlgui;
    if (_U == undefined || !instance_exists(obj_game)) return;
    if (obj_game.state != GameState.PLAYING && obj_game.state != GameState.PAUSED) return;
    var _B = _U.box;
    if (_B == undefined || ui_find_screen("shop") != undefined) return;
    var _tx = ui_theme_colour("text"), _sh = ui_theme_colour("shadow");
    var _lh = font_line_h(FontSize.TITLE);
    var _n = array_length(_B.choices);
    if (_B.h > 0) {
        ui_nine_draw("panel_stone", "normal", _B.bx, _B.by, _B.w, _B.h);
        if (_B.name_run != undefined) {
            var _nh = _lh + 12;
            var _iw = (_B.icon >= 0) ? 28 : 0;
            ui_nine_draw("dlg_name", "base", _B.bx + 8, _B.by - _nh + 3, _B.name_run.w + _iw + 24, _nh);
            if (_B.icon >= 0) asset_draw(_B.icon, _B.bx + 16, _B.by - _nh + 3 + (_nh - 24) div 2, false, c_white, 1, 2);
            ui_text_draw_run(_B.name_run, _B.bx + 20 + _iw, _B.by - _nh + 9, ui_theme_colour("title"), 1, 0, 0, UiFx.SHADOW, _sh);
        }
        var _r = _B.text_run;
        if (_r != undefined) {
            font_refresh_parts();
            var _asc = font_ascent(FontSize.TITLE);
            var _show = min(dlg_ui__page_end(_B), floor(_B.chars));
            var _first = _B.page * DLG_UI_LINES;
            var _line = _first;
            for (var _g = dlg_ui__page_start(_B); _g < _show; _g++) {
                while (_line + 1 < _r.lines && _g >= _r.line_start[_line + 1]) _line += 1;
                font_draw_glyph(FontSize.TITLE, _r.gl[_g], _B.bx + DLG_UI_PAD + _r.gx[_g], _B.by + 12 + (_line - _first) * _lh + _asc, _tx, 1);
            }
            if (dlg_ui__typed(_B) && !dlg_ui__choosing(_B)) render_rect(_B.bx + _B.w - 18, _B.by + _B.h - 14, 8, 6, ui_theme_colour("title"), 1);
        }
        if (_U.auto) {
            var _au = ui_text_build(T("dlg.ui.auto"), FontSize.BODY, 0);
            ui_text_draw_run(_au, _B.bx + _B.w - _au.w - 26, _B.by + _B.h - font_line_h(FontSize.BODY) - 6, ui_theme_colour("accent"), 1);
        }
    }
    if (_n > 0 && dlg_ui__choosing(_B)) {
        ui_nine_draw("panel_stone", "normal", _B.bx, _B.cy, _B.w, _B.ch);
        for (var _i = 0; _i < _n; _i++) {
            var _c = _B.choices[_i];
            if (_i == _B.focus && _c.enabled) render_rect(_B.bx + 10, _B.rows_y[_i] - 2, _B.w - 20, _B.rows_h[_i], ui_theme_colour("row_hover"), 1);
            ui_text_draw_run(_c.run, _B.bx + DLG_UI_PAD, _B.rows_y[_i], _tx, _c.enabled ? 1 : 0.45, 0, 0, UiFx.SHADOW, _sh);
        }
    }
    if (_U.hist_open) dlg_ui__draw_history();
}
