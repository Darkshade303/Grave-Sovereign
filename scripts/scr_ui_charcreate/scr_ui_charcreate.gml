/// scr_ui_charcreate — Step 17 part B: character creation (main menu → New Game).
/// Name (1–16 characters the font can draw, no "[" tags), skin ×4, hair style ×4, hair colour ×6 and robe preset
/// from data/appearance.json, a Rules panel (Step 29: difficulty preset, Ironman, learning / aggression / death-penalty
// sliders; ui_rules_screen), an optional world seed (digits only, blank =
/// random), a live idle preview through the Step 14 rig helper with a Turn button, Begin / Back.
/// Begin → ui_menu_new_game(seed, name, look) → Step 06 new-game hook + Step 16 hero spawn with that look.

#macro UI_CC_NAME_MAX   16
#macro UI_CC_SEED_MAX   10       // digits (2^31 − 1 has 10)
#macro UI_CC_SCALE      3        // preview scale

/// @function ui_charcreate_screen()
/// @returns {Struct} The character-creation screen (modal over the main menu; Esc / B = Back)
function ui_charcreate_screen() {
    var _S = new UiScreen("charcreate", { modal: true, transparent: false });
    _S.data = ui_charcreate_model();
    _S.on_push = ui_charcreate__build;
    _S.on_update = ui_charcreate__update;
    _S.on_focus = function(_s) { ui_widget_set_text(_s.data.rules_w, ui_rules_text(_s.data.rules)); };      // back from the Rules panel
    return _S;
}

/// @function ui_charcreate_model()
/// @description The choice model from appearance.json (indices start at the file's `default`). No widgets.
/// @returns {Struct}
function ui_charcreate_model() {
    var _app = data_load_json("data/appearance.json");
    if (!is_struct(_app)) { log_warn("ui", "character creation: data/appearance.json missing or invalid (grey look)"); _app = {}; }
    var _d = data_get(_app, "default", {});
    var _M = {
        app: _app, rig: data_get(_app, "rig", "humanoid"),
        skins: data_get(_app, "skins", []), hair_colours: data_get(_app, "hair_colours", []),
        hair_styles: data_get(_app, "hair_styles", []), robes: data_get(_app, "robe_presets", []),
        base_layers: data_get(_d, "layers", ["body"]),
        skin_i: 0, hair_i: 0, style_i: 0, robe_i: 0,
        look: undefined, player: undefined, dir_i: 0,
        // widgets
        name_w: undefined, seed_w: undefined, begin_w: undefined,
        skin_w: undefined, style_w: undefined, hair_w: undefined, robe_w: undefined,
        last_len: -1,
        rules: data_rules_default_model(), rules_w: undefined           // Step 29: the rules of the new game
    };
    _M.skin_i = ui_charcreate__index_of(_M.skins, data_get(_d, "skin", ""));
    _M.hair_i = ui_charcreate__index_of(_M.hair_colours, data_get(_d, "hair_colour", ""));
    _M.style_i = ui_charcreate__index_of(_M.hair_styles, data_get(_d, "hair_style", ""));
    _M.robe_i = ui_charcreate__index_of(_M.robes, data_get(_d, "robe", ""));
    return _M;
}

function ui_charcreate__index_of(_rows, _id) {
    if (!is_array(_rows)) return 0;
    for (var _i = 0; _i < array_length(_rows); _i++) if (data_get(_rows[_i], "id", "") == _id) return _i;
    return 0;
}

function ui_charcreate__row(_rows, _i) {
    var _n = is_array(_rows) ? array_length(_rows) : 0;
    if (_n == 0) return undefined;
    return _rows[((_i mod _n) + _n) mod _n];
}

function ui_charcreate__dye_hex(_app, _id) {
    var _dyes = data_get(_app, "dyes", []);
    for (var _i = 0; _i < array_length(_dyes); _i++) if (data_get(_dyes[_i], "id", "") == _id) return data_get(_dyes[_i], "hex", "#ffffff");
    return "#ffffff";
}

/// @function ui_charcreate_look(model)
/// @description The look for actor_create / actor_player_set_pending: {layers, tints (colours)}. Allocates (Begin
///              and choice changes only).
/// @returns {Struct}
function ui_charcreate_look(_M) {
    var _layers = [];
    for (var _i = 0; _i < array_length(_M.base_layers); _i++) array_push(_layers, _M.base_layers[_i]);
    var _st = ui_charcreate__row(_M.hair_styles, _M.style_i);
    if (_st != undefined) array_push(_layers, data_get(_st, "layer", "hair_shoulder"));
    var _sk = ui_charcreate__row(_M.skins, _M.skin_i);
    var _hc = ui_charcreate__row(_M.hair_colours, _M.hair_i);
    var _rb = ui_charcreate__row(_M.robes, _M.robe_i);
    return { layers: _layers, tints: {
        skin: asset_tint_colour(data_get(_sk, "hex", "#ffffff")),
        hair: asset_tint_colour(data_get(_hc, "hex", "#ffffff")),
        dye_a: asset_tint_colour(ui_charcreate__dye_hex(_M.app, data_get(_rb, "dye_a", ""))),
        dye_b: asset_tint_colour(ui_charcreate__dye_hex(_M.app, data_get(_rb, "dye_b", "")))
    } };
}

/// @function ui_charcreate_name_clean(text)
/// @description Name rule: characters the BODY font has, no "[" (markup), at most 16 code points, trimmed.
/// @returns {String}
function ui_charcreate_name_clean(_s) {
    var _t = string_replace_all(_s, "[", "");
    _t = ui_text_filter(_t, FontSize.BODY, UI_CC_NAME_MAX);
    return string_trim(_t);
}

/// @function ui_charcreate_name_ok(text)
/// @returns {Bool} 1–16 drawable characters after trimming
function ui_charcreate_name_ok(_s) {
    var _c = ui_charcreate_name_clean(_s);
    return _c != "" && _c == string_trim(_s);
}

/// @function ui_charcreate_seed_value(text)
/// @description "" → 0 (random), else the typed digits clamped to 1 .. 2^31 − 1.
/// @returns {Real}
function ui_charcreate_seed_value(_s) {
    var _d = string_digits(_s);
    if (_d == "") return 0;
    return clamp(real(_d), 1, SAVE_SEED_MAX);
}

function ui_charcreate__build(_S) {
    var _M = _S.data;
    var _bg = ui_box(_S.root, UiLayout.NONE, "", 0, 0);
    ui_set_size(_bg, -1, -1);
    _bg.on_draw = function(_w, _x, _y) { render_rect(_w.wx, _w.wy, _w.ww, _w.wh, ui_theme_colour("backdrop"), 1); };
    var _P = ui_box(_S.root, UiLayout.HSTACK, "panel_stone", 10);
    ui_set_anchor(_P, 0.5, 0.5);
    // left: choices
    var _L = ui_box(_P, UiLayout.VSTACK, "", 3, 0);
    ui_label(_L, T("ui.create.title"), FontSize.TITLE, "title");
    ui_label(_L, T("ui.create.name"), FontSize.SMALL, "muted");
    _M.name_w = ui_input(_L, T("ui.create.default_name"), UI_CC_NAME_MAX, T("ui.create.name_ph"), 200);
    _M.name_w.filter = function(_w, _str) { return string_replace_all(_str, "[", ""); };
    _M.name_w.tooltip = T("ui.create.name_hint");
    var _cw = 200;
    _M.skin_w = ui_menu_cycler(_L, "", function(_w, _d) { var _m = _w.screen.data; _m.skin_i += _d; ui_charcreate__changed(_m); }, _cw);
    _M.style_w = ui_menu_cycler(_L, "", function(_w, _d) { var _m = _w.screen.data; _m.style_i += _d; ui_charcreate__changed(_m); }, _cw);
    _M.hair_w = ui_menu_cycler(_L, "", function(_w, _d) { var _m = _w.screen.data; _m.hair_i += _d; ui_charcreate__changed(_m); }, _cw);
    _M.robe_w = ui_menu_cycler(_L, "", function(_w, _d) { var _m = _w.screen.data; _m.robe_i += _d; ui_charcreate__changed(_m); }, _cw);
    _M.rules_w = ui_button(_L, ui_rules_text(_M.rules), function(_w) { ui_push(ui_rules_screen(_w.screen.data.rules, "create")); });
    ui_set_size(_M.rules_w, _cw, 0);
    _M.rules_w.tooltip = T("rules.title");
    ui_label(_L, T("ui.create.seed"), FontSize.SMALL, "muted");
    _M.seed_w = ui_input(_L, "", UI_CC_SEED_MAX, T("ui.create.seed_ph"), 120);
    _M.seed_w.filter = function(_w, _str) { return string_digits(_str); };
    _M.seed_w.tooltip = T("ui.create.seed_hint");
    var _row = ui_box(_L, UiLayout.HSTACK, "", 6, 0);
    _M.begin_w = ui_button(_row, T("ui.create.begin"), ui_charcreate__begin);
    ui_button(_row, T("ui.create.back"), function(_w) { ui_pop(_w.screen); });
    // right: preview + turn
    var _R = ui_box(_P, UiLayout.VSTACK, "", 4, 0);
    var _pv = ui_box(_R, UiLayout.NONE, "panel_glass", 0, 0);
    ui_set_size(_pv, 84, 116);
    _pv.data = _M;
    _pv.on_draw = function(_w, _x, _y) {
        var _m = _w.data;
        if (_m.player != undefined) anim_player_draw(_m.player, _w.wx + _w.ww / 2, _w.wy + _w.wh - 10, 1, UI_CC_SCALE);
    };
    var _turn = ui_button(_R, T("ui.create.turn"), function(_w) {
        var _m = _w.screen.data;
        var _n = max(1, anim_dir_count(_m.rig));
        _m.dir_i = (_m.dir_i + 1) mod _n;
        if (_m.player != undefined) anim_player_set_dir(_m.player, _m.dir_i);
    });
    _turn.ax = 0.5;
    // preview player
    var _look = ui_charcreate_look(_M);
    _M.look = anim_look_create(_M.rig, _look.layers, _look.tints);
    _M.player = anim_player_create(_M.look);
    anim_player_play(_M.player, anim_clip(_M.rig, "idle"));
    _M.dir_i = max(0, anim_dir(_M.rig, "down"));
    anim_player_set_dir(_M.player, _M.dir_i);
    ui_charcreate__texts(_M);
    _M.last_len = -1;
    ui_charcreate__update(_S, 0);
}

/// Cycler texts from the current indices.
function ui_charcreate__texts(_M) {
    var _sk = ui_charcreate__row(_M.skins, _M.skin_i);
    var _st = ui_charcreate__row(_M.hair_styles, _M.style_i);
    var _hc = ui_charcreate__row(_M.hair_colours, _M.hair_i);
    var _rb = ui_charcreate__row(_M.robes, _M.robe_i);
    ui_widget_set_text(_M.skin_w, T("ui.create.skin", [T(data_get(_sk, "name_key", "?"))]));
    ui_widget_set_text(_M.style_w, T("ui.create.hair_style", [T(data_get(_st, "name_key", "?"))]));
    ui_widget_set_text(_M.hair_w, T("ui.create.hair_colour", [T(data_get(_hc, "name_key", "?"))]));
    ui_widget_set_text(_M.robe_w, T("ui.create.robe", [T(data_get(_rb, "name_key", "?"))]));
}

/// A choice changed: tints + hair layer on the preview look, texts.
function ui_charcreate__changed(_M) {
    var _look = ui_charcreate_look(_M);
    if (_M.look != undefined) {
        for (var _i = 0; _i < array_length(_M.hair_styles); _i++) anim_look_set_layer(_M.look, data_get(_M.hair_styles[_i], "layer", ""), false);
        var _st = ui_charcreate__row(_M.hair_styles, _M.style_i);
        if (_st != undefined) anim_look_set_layer(_M.look, data_get(_st, "layer", ""), true);
        anim_look_set_tint(_M.look, "skin", _look.tints.skin);
        anim_look_set_tint(_M.look, "hair", _look.tints.hair);
        anim_look_set_tint(_M.look, "dye_a", _look.tints.dye_a);
        anim_look_set_tint(_M.look, "dye_b", _look.tints.dye_b);
    }
    ui_charcreate__texts(_M);
}

/// Per frame (real time): preview animation; Begin enabled while the name is valid (re-checked on length change).
function ui_charcreate__update(_S, _dt) {
    var _M = _S.data;
    if (_M.player != undefined) anim_player_update(_M.player);
    var _len = string_length(_M.name_w.text);
    if (_len != _M.last_len) {
        _M.last_len = _len;
        ui_widget_set_enabled(_M.begin_w, ui_charcreate_name_ok(_M.name_w.text));
    }
}

function ui_charcreate__begin(_w) {
    var _M = _w.screen.data;
    var _name = ui_charcreate_name_clean(_M.name_w.text);
    if (_name == "") return;
    var _seed = ui_charcreate_seed_value(_M.seed_w.text);
    var _look = ui_charcreate_look(_M);
    ui_pop(_w.screen);
    ui_menu_new_game(_seed, _name, _look, _M.rules);
}
