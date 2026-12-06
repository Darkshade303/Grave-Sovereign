// scr_ui_death (IDE folder UI) — Step 29: the screens of death, rest and rules (prefix ui_).
//   ui_death_screen()      the death screen: region, respawn shrine, Remains, deaths, Soul Fractures; Respawn (default),
//                          Load last save (not in Ironman), Quit to menu. Pauses the game; Esc / B does nothing.
//   ui_run_over_screen()   the placeholder end of a Hardcore run (TODO(step-82): memorial, save lock): back to the menu.
//   ui_rest_screen(id)     the Rest choice at a shrine: until dawn / 1 / 4 / 8 hours / cancel.
//   ui_rules_screen(model, mode)  the Rules panel. "create": edits a plain rules struct of the New Game screen (preset,
//                          Ironman, three sliders); "game": the live rules from the Settings shell (sliders only, locked
//                          in Hardcore, nothing without a running game). One-line explanations and warnings.
// Every string goes through T(); every screen works with a mouse, a keyboard and a gamepad alone.
// Docs: docs/systems/death_and_rules.md.

// =====================================================================================
// Death + run over
// =====================================================================================

/// @function ui_death_screen()
/// @returns {Struct} The death screen (push it; the death flow does)
function ui_death_screen() {
    var _S = new UiScreen("death", { transparent: true, dim: true, pauses_game: true, closable: false });
    _S.data = { info: actor_death_info() };
    _S.on_push = ui_death__build;
    _S.on_back = function(_s) { return true; };                // no way out except the buttons
    return _S;
}

function ui_death__build(_S) {
    var _I = _S.data.info;
    var _P = ui_box(_S.root, UiLayout.VSTACK, "panel_stone", 6, 10);
    ui_set_anchor(_P, 0.5, 0.45);
    var _w = min(330, render_gui_w() - 24);
    var _t = ui_label(_P, T("death.title"), FontSize.TITLE, "bad");
    _t.ax = 0.5;
    if (_I != undefined) {
        ui_label(_P, T("death.region", [_I.region]), FontSize.BODY, "text", _w);
        ui_label(_P, _I.has_shrine ? T("death.shrine", [_I.shrine]) : T("death.shrine_none"), FontSize.BODY, "text", _w);
        if (_I.gold_lost > 0) {
            ui_label(_P, T("death.remains", [_I.gold_lost]), FontSize.BODY, "accent", _w);
            ui_label(_P, T("death.remains_left", [floor(_I.remains_days * 10) / 10]) + " " + T("death.remains_hint"), FontSize.BODY, "muted", _w);
        } else ui_label(_P, T("death.remains_none"), FontSize.BODY, "muted", _w);
        ui_label(_P, T("death.deaths", [_I.deaths]), FontSize.BODY, "muted", _w);
        if (_I.fractures_max > 0) ui_label(_P, T("death.fracture", [_I.fractures, _I.fractures_max]), FontSize.BODY, "bad", _w);
    }
    ui_label(_P, T("death.legion_stored"), FontSize.BODY, "muted", _w);
    var _bw = 190;
    var _b = ui_button(_P, T("death.respawn"), function(_b) { actor_death_respawn(); });
    ui_set_size(_b, _bw, 0);
    if (!data_rules_ironman()) {
        var _l = ui_button(_P, T("death.load"), function(_b) { actor_death_load_last(); });
        ui_set_size(_l, _bw, 0);
        ui_widget_set_enabled(_l, ui_menu_continue_slot() != "");
    }
    var _q = ui_button(_P, T("death.quit"), function(_b) { actor_death_quit(); });
    ui_set_size(_q, _bw, 0);
}

/// @function ui_run_over_screen()
/// @returns {Struct} The end-of-run screen of a Hardcore death (placeholder)
function ui_run_over_screen() {
    var _S = new UiScreen("run_over", { transparent: true, dim: true, pauses_game: true, closable: false });
    _S.data = { info: actor_death_info() };
    _S.on_push = function(_s) {
        var _I = _s.data.info;
        var _P = ui_box(_s.root, UiLayout.VSTACK, "panel_stone", 8, 12);
        ui_set_anchor(_P, 0.5, 0.45);
        var _w = min(330, render_gui_w() - 24);
        var _t = ui_label(_P, T("death.over_title"), FontSize.TITLE, "bad");
        _t.ax = 0.5;
        ui_label(_P, T("death.over_body"), FontSize.BODY, "text", _w);
        if (_I != undefined) {
            ui_label(_P, T("death.deaths", [_I.deaths]), FontSize.BODY, "muted", _w);
            ui_label(_P, T("death.fracture", [_I.fractures, _I.fractures_max]), FontSize.BODY, "bad", _w);
        }
        var _b = ui_button(_P, T("death.over_back"), function(_b) { actor_death_quit(); });
        ui_set_size(_b, 190, 0);
    };
    _S.on_back = function(_s) { return true; };
    return _S;
}

// =====================================================================================
// Rest
// =====================================================================================

/// @function ui_rest_screen(shrine_id)
/// @returns {Struct} The Rest choice (pauses the game while it is open)
function ui_rest_screen(_id) {
    var _S = new UiScreen("rest", { modal: true, transparent: true, dim: true, pauses_game: true });
    _S.data = { id: _id };
    _S.on_push = function(_s) {
        var _P = ui_box(_s.root, UiLayout.VSTACK, "panel_stone", 6, 10);
        ui_set_anchor(_P, 0.5, 0.5);
        var _t = ui_label(_P, T("shrine.rest.title"), FontSize.TITLE, "title");
        _t.ax = 0.5;
        ui_label(_P, T("shrine.rest.hint"), FontSize.BODY, "muted", min(300, render_gui_w() - 24));
        var _bw = 170;
        var _first = ui_button(_P, T("shrine.rest.dawn"), function(_b) { ui_rest__choose(_b.screen, -1); });
        ui_set_size(_first, _bw, 0);
        var _hs = world_shrine_rest_options();
        for (var _i = 0; _i < array_length(_hs); _i++) {
            var _b = ui_button(_P, T("shrine.rest.h", [_hs[_i]]), function(_b) { ui_rest__choose(_b.screen, _b.data); });
            _b.data = _hs[_i];
            ui_set_size(_b, _bw, 0);
        }
        var _c = ui_button(_P, T("shrine.rest.cancel"), function(_b) { ui_pop(_b.screen); });
        ui_set_size(_c, _bw, 0);
    };
    _S.on_back = function(_s) { ui_pop(_s); return true; };
    return _S;
}

function ui_rest__choose(_screen, _hours) {
    var _id = _screen.data.id;
    ui_pop(_screen);
    var _why = world_shrine_rest_begin(_id, _hours);
    if (_why != "") ui_toast(_why, "warn");
}

// =====================================================================================
// Rules panel
// =====================================================================================

/// @function ui_rules_screen(model, mode)
/// @description mode "create": `model` is the New Game panel's rules struct (data_rules_default_model), edited in place.
///              mode "game": `model` is ignored; the live rules are shown and the sliders change them through
///              data_rules_set (locked in Hardcore; read-only with no game running).
/// @returns {Struct}
function ui_rules_screen(_model, _mode) {
    var _S = new UiScreen("rules", { modal: true, transparent: true, dim: true });
    _S.data = { create: (_mode == "create"), m: (_mode == "create") ? _model : undefined,
                diff_w: undefined, iron_w: undefined, sl_w: {}, lines: [], note: undefined };
    _S.on_push = ui_rules__build;
    return _S;
}

/// The rules struct the panel shows / edits.
function ui_rules__model(_D) {
    return _D.create ? _D.m : data_rules_all();
}

/// Sliders are editable in the New Game panel; in the game only with a running game outside Hardcore.
function ui_rules__sliders_ok(_D) {
    return _D.create || (save_game_active() && !data_rules_is_hardcore());
}

function ui_rules__build(_S) {
    var _D = _S.data;
    var _P = ui_box(_S.root, UiLayout.VSTACK, "panel_stone", 5, 10);
    ui_set_anchor(_P, 0.5, 0.5);
    var _w = min(340, render_gui_w() - 24);
    var _t = ui_label(_P, T("rules.title"), FontSize.TITLE, "title");
    _t.ax = 0.5;
    var _cw = 300;
    _D.diff_w = ui_menu_cycler(_P, "", function(_b, _d) { ui_rules__step_diff(_b.screen, _d); }, _cw);
    _D.iron_w = ui_menu_cycler(_P, "", function(_b, _d) { ui_rules__step_iron(_b.screen); }, _cw);
    var _sl = data_rules_sliders();
    for (var _i = 0; _i < array_length(_sl); _i++) {
        var _b = ui_menu_cycler(_P, "", function(_b, _d) { ui_rules__step_slider(_b.screen, _b.data, _d); }, _cw);
        _b.data[$ "id"] = _sl[_i];
        _D.sl_w[$ _sl[_i]] = _b;
    }
    _D.lines = [ui_label(_P, "", FontSize.BODY, "muted", _w), ui_label(_P, "", FontSize.BODY, "muted", _w),
                ui_label(_P, "", FontSize.BODY, "bad", _w)];
    _D.note = ui_label(_P, "", FontSize.BODY, "muted", _w);
    var _done = ui_button(_P, T("rules.back"), function(_b) { ui_pop(_b.screen); });
    _done.ax = 1;
    ui_rules__refresh(_S);
}

function ui_rules__step_diff(_S, _d) {
    var _D = _S.data;
    if (!_D.create) return;
    var _list = data_get(data_rules_cfg(), "difficulties", ["normal"]);
    var _m = _D.m;
    var _i = max(0, array_get_index(_list, _m.difficulty));
    data_rules_apply_preset(data_rules_cfg(), _m, _list[(((_i + _d) mod array_length(_list)) + array_length(_list)) mod array_length(_list)]);
    ui_rules__refresh(_S);
}

function ui_rules__step_iron(_S) {
    var _D = _S.data;
    if (!_D.create) return;
    _D.m.ironman = !_D.m.ironman;
    ui_rules__refresh(_S);
}

function ui_rules__step_slider(_S, _bdata, _d) {
    var _D = _S.data;
    if (!ui_rules__sliders_ok(_D)) return;
    var _id = _bdata.id;
    var _m = ui_rules__model(_D);
    var _next = data_rules_step_option(_id, _m[$ _id], _d);
    if (_D.create) _m[$ _id] = _next;
    else { var _why = data_rules_set(_id, _next); if (_why != "") { ui_toast(_why, "warn"); return; } }
    ui_rules__refresh(_S);
}

/// Texts of every row from the model (strings built here, on change only: the panel is a menu, not a hot path).
function ui_rules__refresh(_S) {
    var _D = _S.data;
    var _m = ui_rules__model(_D);
    ui_widget_set_text(_D.diff_w, T("rules.difficulty", [T("rules.difficulty_name." + _m.difficulty)]));
    ui_widget_set_text(_D.iron_w, T("rules.ironman", [T(_m.ironman ? "rules.on" : "rules.off")]));
    var _edit = ui_rules__sliders_ok(_D);
    ui_widget_set_enabled(_D.diff_w, _D.create);
    ui_widget_set_enabled(_D.iron_w, _D.create);
    var _keys = { learning_intensity: ["rules.learning", "rules.learning_name."], world_aggression: ["rules.aggression", "rules.aggression_name."],
                  death_penalty: ["rules.penalty", "rules.penalty_name."] };
    var _sl = data_rules_sliders();
    for (var _i = 0; _i < array_length(_sl); _i++) {
        var _k = _keys[$ _sl[_i]];
        var _w = _D.sl_w[$ _sl[_i]];
        ui_widget_set_text(_w, T(_k[0], [T(_k[1] + _m[$ _sl[_i]])]));
        ui_widget_set_enabled(_w, _edit);
    }
    var _pen = data_rules_penalty_of(_m.death_penalty);
    ui_widget_set_text(_D.lines[0], T("rules.difficulty_line." + _m.difficulty));
    ui_widget_set_text(_D.lines[1], T("rules.penalty_line", [round(_pen.pct * 100), floor(_pen.days * 10) / 10]));
    var _warn = "";
    if (_m.fractures_max > 0) _warn = T("rules.warn_hardcore", [_m.fractures_max]);
    else if (_m.ironman) _warn = T("rules.warn_ironman");
    else if (_m.difficulty == "hard") _warn = T("rules.warn_hard");
    ui_widget_set_text(_D.lines[2], _warn);
    var _note = "";
    if (!_D.create) _note = !save_game_active() ? T("rules.no_game") : (data_rules_is_hardcore() ? T("rules.locked_hardcore") : T("rules.locked"));
    else if (_m.ironman) _note = T("rules.ironman_line");
    ui_widget_set_text(_D.note, _note);
}

/// @function ui_rules_text(model)
/// @description The label of the New Game panel's button: "Rules: Normal" (+ " + Ironman").
/// @returns {String}
function ui_rules_text(_m) {
    return T("rules.button", [T("rules.difficulty_name." + _m.difficulty)]) + (_m.ironman ? " + " + T("rules.ironman_short") : "");
}
