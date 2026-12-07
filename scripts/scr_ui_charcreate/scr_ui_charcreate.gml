/// scr_ui_charcreate — character creation (main menu → New Game). Five pages (Q / E): Body (sex, build, skin), Face
/// (face, eyes, mouth, marks; make-up and beauty mark for female), Hair (style, colour; beard for male), Clothes (starting outfit and its two colours), Name (name,
/// Rules panel, world seed). A large portrait and the in-game sprite follow every choice; Randomise rolls a look.
/// Choices come from data/appearance.json. Begin → ui_menu_new_game(seed, name, look, rules); the look carries a
/// `profile` (the chosen ids), saved by the `player` module and shown on the Character screen. Also here: the
/// portrait helpers (ui_portrait_). Docs: docs/systems/ui.md.

#macro UI_CC_NAME_MAX   16
#macro UI_CC_SEED_MAX   10       // digits (2^31 − 1 has 10)
#macro UI_CC_SCALE      3        // portrait and in-game preview scale
#macro UI_CC_PAGES      5
#macro UI_CC_COL_W      200
#macro UI_CC_COL_H      224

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

/// @function ui_charcreate_keys()
/// @returns {Array<String>} Every choice of the creator (shared: do not modify)
function ui_charcreate_keys() {
    static _k = ["sex", "build", "skin", "face", "eye_colour", "mouth", "mark", "makeup", "beauty", "hair_style", "hair_colour", "beard",
        "outfit", "dye_a", "dye_b"];
    return _k;
}

/// The appearance.json list a choice picks from.
function ui_charcreate__list_name(_key) {
    switch (_key) {
        case "sex": return "sexes";
        case "dye_a": case "dye_b": return "dyes";
    }
    return _key + "s";
}

/// @function ui_charcreate_model()
/// @description The choice model from appearance.json (indices start at the file's `default`). No widgets.
/// @returns {Struct}
function ui_charcreate_model() {
    var _app = data_load_json("data/appearance.json");
    if (!is_struct(_app)) { log_warn("ui", "character creation: data/appearance.json missing or invalid (grey look)"); _app = {}; }
    var _d = data_get(_app, "default", {});
    var _M = {
        app: _app, rig: data_get(_app, "rig", "humanoid"), ix: {},
        look: undefined, player: undefined, dir_i: 0, parts: [],
        // widgets
        name_w: undefined, seed_w: undefined, begin_w: undefined, tabs: undefined, pages: [], cyclers: {},
        prev_w: undefined, next_w: undefined,
        last_len: -1,
        rules: data_rules_default_model(), rules_w: undefined,          // Step 29: the rules of the new game
        bg_i: 0, bg_w: undefined                                        // Step 40: background
    };
    // the sex first: it decides which rows the other choices offer (per-sex defaults are "<key>_<sex>")
    _M.ix.sex = ui_charcreate__index_of(data_get(_app, "sexes", []), data_get(_d, "sex", "male"));
    var _sex = ui_charcreate_id(_M, "sex");
    var _keys = ui_charcreate_keys();
    for (var _i = 1; _i < array_length(_keys); _i++) {
        var _k = _keys[_i];
        _M.ix[$ _k] = ui_charcreate__index_of(ui_charcreate_list(_M, _k), data_get(_d, _k + "_" + _sex, data_get(_d, _k, "")));
    }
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

/// @function ui_charcreate_list(model, key)
/// @description The rows a choice can pick now: rows with a `sex` are only offered to that sex. Allocates for those.
/// @returns {Array}
function ui_charcreate_list(_M, _key) {
    var _rows = data_get(_M.app, ui_charcreate__list_name(_key), []);
    if (array_length(_rows) == 0 || data_get(_rows[0], "sex", "") == "") return _rows;
    var _sex = ui_charcreate_id(_M, "sex");
    var _out = [];
    for (var _i = 0; _i < array_length(_rows); _i++) if (data_get(_rows[_i], "sex", "") == _sex) array_push(_out, _rows[_i]);
    return _out;
}

/// @function ui_charcreate_row(model, key)
/// @returns {Struct|Undefined} The chosen row
function ui_charcreate_row(_M, _key) {
    return ui_charcreate__row(ui_charcreate_list(_M, _key), _M.ix[$ _key] ?? 0);
}

/// @function ui_charcreate_id(model, key)
/// @returns {String} The chosen id ("" when the list is empty)
function ui_charcreate_id(_M, _key) {
    return data_get(ui_charcreate_row(_M, _key) ?? {}, "id", "");
}

/// @function ui_charcreate_profile(model)
/// @description The chosen ids. A choice the sex does not have (beard, make-up, beauty mark) is "none".
/// @returns {Struct}
function ui_charcreate_profile(_M) {
    var _p = {};
    var _keys = ui_charcreate_keys();
    for (var _i = 0; _i < array_length(_keys); _i++) {
        var _id = ui_charcreate_id(_M, _keys[_i]);
        _p[$ _keys[_i]] = (_id == "") ? "none" : _id;
    }
    return _p;
}

/// The row with an id in an appearance list ({} when missing).
function ui_portrait__find(_app, _list, _id) {
    var _rows = data_get(_app, _list, []);
    for (var _i = 0; _i < array_length(_rows); _i++) if (data_get(_rows[_i], "id", "") == _id) return _rows[_i];
    return {};
}

/// Tint colour of a choice.
function ui_portrait__colour(_app, _list, _id) {
    return asset_tint_colour(data_get(ui_portrait__find(_app, _list, _id), "hex", "#ffffff"));
}

/// @function ui_charcreate_look_of(appearance, profile)
/// @description The in-game look of a profile: {layers, tints (colours), profile}. Allocates.
/// @returns {Struct}
function ui_charcreate_look_of(_app, _p) {
    var _outfit = "outfit_start_" + _p.outfit + "_" + _p.build;
    var _layers = ["body", "body_smallclothes", "face_eyes", _outfit, _outfit + "_trim"];
    var _hair = data_get(ui_portrait__find(_app, "hair_styles", _p.hair_style), "layer", "");
    if (_hair != "") array_push(_layers, _hair);
    var _beard = data_get(ui_portrait__find(_app, "beards", _p.beard), "layer", "");
    if (_beard != "") array_push(_layers, _beard);
    return { layers: _layers, profile: _p, tints: {
        skin: ui_portrait__colour(_app, "skins", _p.skin),
        hair: ui_portrait__colour(_app, "hair_colours", _p.hair_colour),
        dye_a: ui_portrait__colour(_app, "dyes", _p.dye_a),
        dye_b: ui_portrait__colour(_app, "dyes", _p.dye_b),
        face_eyes: ui_portrait__colour(_app, "eye_colours", _p.eye_colour)       // one colour for that layer
    } };
}

/// @function ui_charcreate_look(model)
/// @returns {Struct} The look for actor_create / actor_player_set_pending
function ui_charcreate_look(_M) {
    return ui_charcreate_look_of(_M.app, ui_charcreate_profile(_M));
}

// ---- portrait ---------------------------------------------------------------------------------------------------

/// Adds one portrait layer to a part list.
function ui_portrait__add(_out, _name, _col) {
    array_push(_out, { h: asset_frame("ui/portrait/" + _name), col: _col });
}

/// @function ui_portrait_parts(appearance, profile)
/// @description The draw list of a portrait, back to front: [{h (frame), col}]. Allocates: build on change.
///              Profiles saved before the faces were split by sex (face "soft") still resolve.
/// @returns {Array<Struct>}
function ui_portrait_parts(_app, _p) {
    var _out = [];
    var _hair = ui_portrait__colour(_app, "hair_colours", _p.hair_colour);
    var _cloth = _p.outfit + "_" + _p.build;
    var _face = ui_portrait__find(_app, "faces", _p.face);
    if (data_get(_face, "id", "") == "") _face = ui_portrait__find(_app, "faces", string_char_at(_p.sex, 1) + "_" + _p.face);
    if (data_get(_face, "id", "") == "") _face = ui_portrait__find(_app, "faces", string_char_at(_p.sex, 1) + "_soft");
    var _eyes = data_get(_face, "eyes", "standard");
    var _makeup = ui_portrait__find(_app, "makeups", _p[$ "makeup"] ?? "none");
    var _beauty = _p[$ "beauty"] ?? "none";

    ui_portrait__add(_out, "back_" + _p.hair_style, _hair);
    ui_portrait__add(_out, "body_" + _cloth, ui_portrait__colour(_app, "dyes", _p.dye_a));
    ui_portrait__add(_out, "trim_" + _cloth, ui_portrait__colour(_app, "dyes", _p.dye_b));
    var _skin = ui_portrait__colour(_app, "skins", _p.skin);
    ui_portrait__add(_out, "neck_" + _p.sex + "_" + _p.build, _skin);
    ui_portrait__add(_out, "head_" + data_get(_face, "id", "m_soft"), _skin);
    if (_p.mark != "none") ui_portrait__add(_out, "mark_" + _p.mark, c_white);
    if (data_get(_makeup, "blush", false)) ui_portrait__add(_out, "blush", c_white);
    if (data_get(_makeup, "shadow", "") != "") ui_portrait__add(_out, "shadow_" + _makeup.shadow, c_white);
    ui_portrait__add(_out, "eyes_" + _eyes + "_" + _p.sex, c_white);
    if (data_get(_makeup, "liner", false)) ui_portrait__add(_out, "liner", c_white);
    ui_portrait__add(_out, "iris_" + _eyes, ui_portrait__colour(_app, "eye_colours", _p.eye_colour));
    ui_portrait__add(_out, "mouth_" + _p.sex + "_" + _p.mouth, c_white);
    if (data_get(_makeup, "lips", "") != "") ui_portrait__add(_out, "lips_" + _makeup.lips + "_" + _p.mouth, c_white);
    if (_beauty != "none") ui_portrait__add(_out, "beauty_" + _beauty, c_white);
    if (_p.beard != "none") ui_portrait__add(_out, "beard_" + _p.beard, _hair);
    ui_portrait__add(_out, "brows_" + data_get(_face, "brows", "soft") + "_" + _p.sex, _hair);
    ui_portrait__add(_out, "hair_" + _p.hair_style, _hair);
    return _out;
}

/// @function ui_portrait_draw(parts, x, y, scale)
/// @description Draws a 64 x 72 portrait with its top-left corner at (x, y). No allocation.
function ui_portrait_draw(_parts, _x, _y, _scale) {
    for (var _i = 0; _i < array_length(_parts); _i++) asset_draw(_parts[_i].h, _x, _y, false, _parts[_i].col, 1, _scale);
}

// ---- rules for typed text ---------------------------------------------------------------------------------------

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

// ---- building ---------------------------------------------------------------------------------------------------

/// Step 40: the background cycler (data/backgrounds.json); its effect is the tooltip.
function ui_charcreate__on_background(_w, _delta) {
    var _M = _w.screen.data;
    var _n = array_length(story_prologue_backgrounds());
    if (_n == 0) return;
    _M.bg_i = ((_M.bg_i + _delta) mod _n + _n) mod _n;
    ui_charcreate__show_background(_M);
}

function ui_charcreate__show_background(_M) {
    var _rows = story_prologue_backgrounds();
    if (_M.bg_i >= array_length(_rows)) return;
    ui_widget_set_text(_M.bg_w, T("prologue.create.background", [T(_rows[_M.bg_i].name_key)]));
    _M.bg_w.tooltip = T(_rows[_M.bg_i].desc_key);
}

/// One cycler row for a choice.
function ui_charcreate__cycler(_page, _M, _key) {
    var _b = ui_menu_cycler(_page, "", ui_charcreate__on_step, UI_CC_COL_W);
    _b.name = _key;
    _M.cyclers[$ _key] = _b;
}

function ui_charcreate__build(_S) {
    var _M = _S.data;
    var _bg = ui_box(_S.root, UiLayout.NONE, "", 0, 0);
    ui_set_size(_bg, -1, -1);
    _bg.on_draw = function(_w, _x, _y) { render_rect(_w.wx, _w.wy, _w.ww, _w.wh, ui_theme_colour("backdrop"), 1); };
    var _P = ui_box(_S.root, UiLayout.VSTACK, "panel_stone", 6);
    ui_set_anchor(_P, 0.5, 0.5);
    var _hd = ui_box(_P, UiLayout.HSTACK, "", 12, 0);
    ui_label(_hd, T("ui.create.title"), FontSize.TITLE, "title");
    _M.tabs = ui_tabs(_hd, [T("ui.cc.tab_body"), T("ui.cc.tab_face"), T("ui.cc.tab_hair"), T("ui.cc.tab_clothes"), T("ui.cc.tab_name")],
        ui_charcreate__on_page);
    var _row = ui_box(_P, UiLayout.HSTACK, "", 10, 0);

    // left: one page of choices at a time
    var _L = ui_box(_row, UiLayout.VSTACK, "", 0, 0);
    ui_set_size(_L, UI_CC_COL_W, UI_CC_COL_H);
    var _groups = [["sex", "build", "skin"], ["face", "eye_colour", "mouth", "mark", "makeup", "beauty"], ["hair_style", "hair_colour", "beard"],
        ["outfit", "dye_a", "dye_b"]];
    _M.pages = array_create(UI_CC_PAGES, undefined);
    for (var _g = 0; _g < array_length(_groups); _g++) {
        var _page = ui_box(_L, UiLayout.VSTACK, "", 4, 0);
        _M.pages[_g] = _page;
        for (var _c = 0; _c < array_length(_groups[_g]); _c++) ui_charcreate__cycler(_page, _M, _groups[_g][_c]);
        ui_label(_page, T("ui.cc.hint"), FontSize.BODY, "muted", UI_CC_COL_W);
    }
    var _N = ui_box(_L, UiLayout.VSTACK, "", 4, 0);
    _M.pages[UI_CC_PAGES - 1] = _N;
    ui_label(_N, T("ui.create.name"), FontSize.BODY, "muted");
    _M.name_w = ui_input(_N, T("ui.create.default_name"), UI_CC_NAME_MAX, T("ui.create.name_ph"), UI_CC_COL_W);
    _M.name_w.filter = function(_w, _str) { return string_replace_all(_str, "[", ""); };
    _M.name_w.tooltip = T("ui.create.name_hint");
    _M.bg_w = ui_menu_cycler(_N, "", ui_charcreate__on_background, UI_CC_COL_W);     // Step 40
    ui_charcreate__show_background(_M);
    _M.rules_w = ui_button(_N, ui_rules_text(_M.rules), function(_w) { ui_push(ui_rules_screen(_w.screen.data.rules, "create")); });
    ui_set_size(_M.rules_w, UI_CC_COL_W, 0);
    _M.rules_w.tooltip = T("rules.title");
    ui_label(_N, T("ui.create.seed"), FontSize.BODY, "muted");
    _M.seed_w = ui_input(_N, "", UI_CC_SEED_MAX, T("ui.create.seed_ph"), 120);
    _M.seed_w.filter = function(_w, _str) { return string_digits(_str); };
    _M.seed_w.tooltip = T("ui.create.seed_hint");

    // middle: portrait (art set `portrait`, 64x72)
    var _face = ui_box(_row, UiLayout.NONE, "panel_glass", 0, 0);
    ui_set_size(_face, 64 * UI_CC_SCALE + 8, 72 * UI_CC_SCALE + 8);
    _face.data = _M;
    _face.on_draw = function(_w, _x, _y) { ui_portrait_draw(_w.data.parts, _w.wx + 4, _w.wy + 4, UI_CC_SCALE); };

    // right: in-game look + turn
    var _R = ui_box(_row, UiLayout.VSTACK, "", 4, 0);
    var _pv = ui_box(_R, UiLayout.NONE, "panel_glass", 0, 0);
    ui_set_size(_pv, 64, 96);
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

    var _foot = ui_box(_P, UiLayout.HSTACK, "", 6, 0);
    ui_button(_foot, T("ui.create.back"), function(_w) { ui_pop(_w.screen); });
    _M.prev_w = ui_button(_foot, T("ui.cc.prev"), function(_w) { ui_charcreate__turn_page(_w.screen.data, -1); });
    _M.next_w = ui_button(_foot, T("ui.cc.next"), function(_w) { ui_charcreate__turn_page(_w.screen.data, 1); });
    ui_button(_foot, T("ui.cc.random"), ui_charcreate__on_random);
    _M.begin_w = ui_button(_foot, T("ui.create.begin"), ui_charcreate__begin);

    _M.dir_i = max(0, anim_dir(_M.rig, "down"));
    ui_charcreate__changed(_M);
    ui_charcreate__show_page(_M, 0);
    _M.last_len = -1;
    ui_charcreate__update(_S, 0);
}

function ui_charcreate__show_page(_M, _ix) {
    for (var _i = 0; _i < UI_CC_PAGES; _i++) ui_widget_set_shown(_M.pages[_i], _i == _ix);
    ui_widget_set_enabled(_M.prev_w, _ix > 0);
    ui_widget_set_enabled(_M.next_w, _ix < UI_CC_PAGES - 1);
}

function ui_charcreate__on_page(_w, _ix) {
    ui_charcreate__show_page(_w.screen.data, _ix);
}

function ui_charcreate__turn_page(_M, _delta) {
    ui_tabs_select(_M.tabs, clamp(_M.tabs.sel + _delta, 0, UI_CC_PAGES - 1));
    ui_charcreate__show_page(_M, _M.tabs.sel);
}

/// A cycler stepped: the widget's name is the choice it changes.
function ui_charcreate__on_step(_w, _delta) {
    var _M = _w.screen.data;
    var _n = array_length(ui_charcreate_list(_M, _w.name));
    if (_n == 0) return;
    _M.ix[$ _w.name] = (((_M.ix[$ _w.name] ?? 0) + _delta) mod _n + _n) mod _n;
    ui_charcreate__changed(_M);
}

function ui_charcreate__on_random(_w) {
    var _M = _w.screen.data;
    var _r = rng_get("cosmetic");
    var _keys = ui_charcreate_keys();           // "sex" comes first, so the outfit is rolled for the new sex
    for (var _i = 0; _i < array_length(_keys); _i++) {
        var _n = array_length(ui_charcreate_list(_M, _keys[_i]));
        if (_n > 0) _M.ix[$ _keys[_i]] = rng_int(_r, 0, _n - 1);
    }
    ui_charcreate__changed(_M);
}

/// Cycler texts, the sprite look and the portrait from the current choices.
function ui_charcreate__changed(_M) {
    var _keys = ui_charcreate_keys();
    for (var _i = 0; _i < array_length(_keys); _i++) {
        var _k = _keys[_i];
        var _b = _M.cyclers[$ _k];
        if (_b == undefined) continue;
        var _count = array_length(ui_charcreate_list(_M, _k));
        ui_widget_set_shown(_b, _count > 0);                  // beard: male only; make-up and beauty mark: female only
        if (_count == 0) continue;
        var _row = ui_charcreate_row(_M, _k);
        var _label = (_k == "eye_colour") ? "eyes" : ((_k == "hair_style") ? "style" : ((_k == "hair_colour") ? "colour" : _k));
        var _text = T("ui.cc." + _label, [T(data_get(_row ?? {}, "name_key", "?"))]);
        if (_k == "face" || _k == "hair_style" || _k == "makeup") {
            _text = T("ui.cc.of", [_text, ((_M.ix[$ _k] mod _count) + 1), _count]);
        }
        ui_widget_set_text(_b, _text);
    }
    var _look = ui_charcreate_look(_M);
    _M.look = anim_look_create(_M.rig, _look.layers, _look.tints);
    if (_M.player == undefined) {
        _M.player = anim_player_create(_M.look);
        anim_player_play(_M.player, anim_clip(_M.rig, "idle"));
    } else _M.player.look = _M.look;
    anim_player_set_dir(_M.player, _M.dir_i);
    _M.parts = ui_portrait_parts(_M.app, _look.profile);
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
    var _rows = story_prologue_backgrounds();
    var _bg = (_M.bg_i < array_length(_rows)) ? _rows[_M.bg_i][$ "id"] : "scholar";
    ui_pop(_w.screen);
    ui_menu_new_game(_seed, _name, _look, _M.rules, _bg);
}
