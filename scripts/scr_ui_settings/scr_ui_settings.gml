// scr_ui_settings (IDE folder UI) — Step 17 part B: player settings in `settings.json` (save directory, separate from
// the game saves, written atomically: .tmp -> verify -> rotate .bak -> rename) and the Settings screen (tabs Video,
// Audio, Controls, Gameplay, Accessibility). Working now: window size (Auto / 2x / 3x / 4x), fullscreen, interface
// (GUI) scale (Auto / 1x..4x). Everything else is a disabled placeholder (TODO(step-79)); Controls lists the bindings
// read-only. The GUI scale option moved here from ui_theme.json. Schema: docs/schemas/settings.md; docs/systems/ui.md.

#macro UI_SETTINGS_FILE    "settings.json"
#macro UI_SETTINGS_SCHEMA  "settings"
#macro UI_SETTINGS_VERSION 1

/// @function ui_settings_init()
/// @description Boot, after ui_init and render_init: reads settings.json (falls back to .bak, then defaults) and
///              applies the GUI scale and fullscreen. The window size is applied by obj_game on the first LOADING
///              frames (ui_settings_window_multiple), after the runtime's own start-up sizing.
function ui_settings_init() {
    global.__uiset = { path: game_save_id + UI_SETTINGS_FILE, s: undefined, source: "defaults", saves: 0, fails: 0 };
    var _r = ui_settings_load(global.__uiset.path);
    global.__uiset.s = _r.s;
    global.__uiset.source = _r.source;
    log_info("ui", "settings from " + _r.source + ": window " + string(_r.s.video.window_scale) + ", fullscreen "
        + string(_r.s.video.fullscreen) + ", gui scale " + string(_r.s.video.gui_scale));
    ui_settings_apply("gui_scale");
    if (_r.s.video.fullscreen) window_set_fullscreen(true);
}

/// @function ui_settings_shutdown()
function ui_settings_shutdown() {
    global.__uiset = undefined;
}

/// @function ui_settings_defaults()
/// @returns {Struct} A fresh settings struct with every default
function ui_settings_defaults() {
    return { schema: UI_SETTINGS_SCHEMA, version: UI_SETTINGS_VERSION,
             video: { window_scale: 0, fullscreen: false, gui_scale: 0 } };
}

/// @function ui_settings_normalize(raw)
/// @description Pure: any parsed JSON -> a valid settings struct (unknown / wrong values -> defaults; window_scale
///              0 (auto), 2, 3 or 4; gui_scale 0 (auto) .. 4; fullscreen bool).
/// @returns {Struct}
function ui_settings_normalize(_raw) {
    var _s = ui_settings_defaults();
    if (!is_struct(_raw)) return _s;
    var _v = data_get(_raw, "video", {});
    var _ws = data_get(_v, "window_scale", 0);
    if (is_numeric(_ws)) {
        _ws = floor(_ws);
        if (_ws == 0 || (_ws >= 2 && _ws <= 4)) _s.video.window_scale = _ws;
    }
    var _gs = data_get(_v, "gui_scale", 0);
    if (is_numeric(_gs)) _s.video.gui_scale = clamp(floor(_gs), 0, 4);
    var _fs = data_get(_v, "fullscreen", false);
    if (is_bool(_fs) || is_numeric(_fs)) _s.video.fullscreen = (_fs == true);
    return _s;
}

/// @function ui_settings_encode(settings)
/// @returns {String} JSON text
function ui_settings_encode(_s) {
    return json_stringify({ schema: UI_SETTINGS_SCHEMA, version: UI_SETTINGS_VERSION,
        video: { window_scale: _s.video.window_scale, fullscreen: _s.video.fullscreen, gui_scale: _s.video.gui_scale } });
}

/// @function ui_settings_load(path)
/// @description Reads path, else path + ".bak", else defaults. A file that is not valid settings JSON is skipped
///              with a WARN (never deleted).
/// @returns {Struct} {s, source: "file" | "backup" | "defaults"}
function ui_settings_load(_path) {
    var _paths = [_path, _path + ".bak"];
    var _srcs = ["file", "backup"];
    for (var _i = 0; _i < 2; _i++) {
        if (!file_exists(_paths[_i])) continue;
        var _txt = ui_settings_read_file(_paths[_i]);
        var _raw = undefined;
        if (_txt != undefined) {
            try { _raw = json_parse(_txt); } catch (_ex) { _raw = undefined; }
        }
        if (is_struct(_raw) && data_get(_raw, "schema", "") == UI_SETTINGS_SCHEMA) return { s: ui_settings_normalize(_raw), source: _srcs[_i] };
        log_warn("ui", "settings: " + _paths[_i] + " is not a valid settings file (skipped)");
    }
    return { s: ui_settings_defaults(), source: "defaults" };
}

/// @function ui_settings_read_file(path)
/// @returns {String|Undefined} The file as text (UTF-8; a BOM is skipped), undefined if unreadable
function ui_settings_read_file(_path) {
    var _b = -1, _t = -1, _out = undefined;
    try {
        _b = buffer_load(_path);
        if (_b < 0) return undefined;
        dev_count_create(DevRes.BUFFER);
        var _n = buffer_get_size(_b);
        _t = buffer_create(_n + 1, buffer_fixed, 1);
        dev_count_create(DevRes.BUFFER);
        if (_n > 0) buffer_copy(_b, 0, _n, _t, 0);
        buffer_poke(_t, _n, buffer_u8, 0);                     // terminator for buffer_string
        var _off = (_n >= 3 && buffer_peek(_t, 0, buffer_u8) == 0xEF && buffer_peek(_t, 1, buffer_u8) == 0xBB && buffer_peek(_t, 2, buffer_u8) == 0xBF) ? 3 : 0;
        _out = buffer_peek(_t, _off, buffer_string);
    } catch (_ex) {
        log_warn("ui", "settings: cannot read " + _path + ": " + log_exception_text(_ex));
        _out = undefined;
    }
    if (_b >= 0) { buffer_delete(_b); dev_count_destroy(DevRes.BUFFER); }
    if (_t >= 0) { buffer_delete(_t); dev_count_destroy(DevRes.BUFFER); }
    return _out;
}

/// @function ui_settings_write_atomic(path, text)
/// @description Writes path + ".tmp", reads it back and compares, keeps the old file as path + ".bak", then renames
///              the temp file into place. A failure at any stage leaves the previous file (or its .bak) readable.
/// @returns {Bool} True if the new file is in place
function ui_settings_write_atomic(_path, _text) {
    var _tmp = _path + ".tmp", _bak = _path + ".bak";
    var _b = -1;
    var _ok = false;
    try {
        _b = buffer_create(max(1, string_byte_length(_text)), buffer_grow, 1);
        dev_count_create(DevRes.BUFFER);
        buffer_write(_b, buffer_text, _text);
        if (file_exists(_tmp)) file_delete(_tmp);
        buffer_save_ext(_b, _tmp, 0, buffer_tell(_b));
        var _back = ui_settings_read_file(_tmp);
        if (_back != _text) throw ("verify failed (read back differs)");
        if (file_exists(_path)) {
            if (file_exists(_bak)) file_delete(_bak);
            if (!file_rename(_path, _bak)) throw ("cannot keep the old file as .bak");
        }
        if (!file_rename(_tmp, _path)) throw ("cannot rename the temp file into place");
        _ok = true;
    } catch (_ex) {
        log_error("ui", "settings: write of " + _path + " failed: " + log_exception_text(_ex));
    }
    if (_b >= 0) { buffer_delete(_b); dev_count_destroy(DevRes.BUFFER); }
    return _ok;
}

/// @function ui_settings_get()
/// @returns {Struct} The live settings (read-only for callers; change through ui_settings_set)
function ui_settings_get() {
    return global.__uiset.s;
}

/// @function ui_settings_set(key, value)
/// @description Changes one video setting ("window_scale", "fullscreen", "gui_scale"), normalises it, applies it now
///              and saves settings.json. Unknown keys are refused.
/// @returns {Bool} True if the file was written
function ui_settings_set(_key, _value) {
    var _G = global.__uiset;
    var _raw = json_parse(ui_settings_encode(_G.s));
    if (_key != "window_scale" && _key != "fullscreen" && _key != "gui_scale") { log_warn("ui", "settings: unknown key " + string(_key)); return false; }
    _raw.video[$ _key] = _value;
    _G.s = ui_settings_normalize(_raw);
    ui_settings_apply(_key);
    var _ok = ui_settings_write_atomic(_G.path, ui_settings_encode(_G.s));
    if (_ok) _G.saves += 1; else _G.fails += 1;
    return _ok;
}

/// @function ui_settings_apply(key)
/// @description Applies one setting to the running game ("window_scale", "fullscreen", "gui_scale").
function ui_settings_apply(_key) {
    var _v = global.__uiset.s.video;
    switch (_key) {
        case "gui_scale":
            render_set_gui_scale_override(_v.gui_scale);
            break;
        case "fullscreen":
            if (_v.fullscreen) window_set_fullscreen(true);
            else render_window_set_multiple(ui_settings_window_multiple());   // leaves fullscreen, then sizes the window
            break;
        case "window_scale":
            if (!window_get_fullscreen()) render_window_set_multiple(ui_settings_window_multiple());
            break;
    }
}

/// @function ui_settings_window_multiple()
/// @returns {Real} Windowed multiple of 480x270 to use: the setting, or the best fit for Auto (0)
function ui_settings_window_multiple() {
    var _k = global.__uiset.s.video.window_scale;
    return (_k >= 2) ? _k : render_window_best_multiple();
}

/// @function ui_settings_path()
/// @returns {String}
function ui_settings_path() {
    return global.__uiset.path;
}

// =====================================================================================
// Settings screen
// =====================================================================================

/// @function ui_settings_screen()
/// @returns {Struct} The Settings screen (push it; Esc / B closes it)
function ui_settings_screen() {
    var _S = new UiScreen("settings", { modal: true, transparent: true, dim: true });
    _S.on_push = ui_settings__build;
    _S.data = { pages: [], window_btn: undefined, fs_btn: undefined, gs_btn: undefined };
    return _S;
}

/// Builds the screen into S.root (also used by the selftests on a screen that is not pushed).
function ui_settings__build(_S) {
    var _D = _S.data;
    var _P = ui_box(_S.root, UiLayout.VSTACK, "panel_stone", 6);
    ui_set_anchor(_P, 0.5, 0.5);
    ui_set_size(_P, min(420, render_gui_w() - 24), 0);
    ui_label(_P, T("ui.settings.title"), FontSize.TITLE, "title");
    var _tabs = ui_tabs(_P, [T("ui.settings.tab_video"), T("ui.settings.tab_audio"), T("ui.settings.tab_controls"),
        T("ui.settings.tab_gameplay"), T("ui.settings.tab_access")], ui_settings__on_tab);
    _tabs.data = _S;
    _D.pages = [];
    // Video
    var _pv = ui_box(_P, UiLayout.VSTACK, "", 4);
    array_push(_D.pages, _pv);
    _D.window_btn = ui_menu_cycler(_pv, "", ui_settings__step_window, 260);
    _D.fs_btn = ui_menu_cycler(_pv, "", ui_settings__step_fullscreen, 260);
    _D.gs_btn = ui_menu_cycler(_pv, "", ui_settings__step_gui, 260);
    ui_label(_pv, T("ui.settings.window_fs_note"), FontSize.SMALL, "muted");
    // Audio (TODO(step-78) / TODO(step-79): real volume settings)
    var _pa = ui_box(_P, UiLayout.VSTACK, "", 4);
    array_push(_D.pages, _pa);
    ui_settings__placeholders(_pa, ["ui.settings.master_volume", "ui.settings.music_volume", "ui.settings.sfx_volume"]);
    // Controls: read-only bindings (TODO(step-79): rebinding)
    var _pc = ui_box(_P, UiLayout.VSTACK, "", 4);
    array_push(_D.pages, _pc);
    ui_label(_pc, T("ui.settings.controls_hint"), FontSize.SMALL, "muted");
    var _list = ui_list(_pc, ui_settings_binding_lines());
    ui_set_size(_list, -1, 120);
    // Gameplay, Accessibility (TODO(step-79))
    var _pg = ui_box(_P, UiLayout.VSTACK, "", 4);
    array_push(_D.pages, _pg);
    var _rb = ui_button(_pg, T("rules.title") + "…", function(_w) { ui_push(ui_rules_screen(undefined, "game")); });      // Step 29
    ui_set_size(_rb, 260, 0);
    ui_settings__placeholders(_pg, ["ui.settings.damage_numbers", "ui.settings.camera_shake", "ui.settings.autosave"]);
    var _px = ui_box(_P, UiLayout.VSTACK, "", 4);
    array_push(_D.pages, _px);
    ui_settings__placeholders(_px, ["ui.settings.text_size", "ui.settings.colour_blind", "ui.settings.flashes"]);
    var _back = ui_button(_P, T("ui.menu.back"), function(_w) { ui_pop(_w.screen); });
    _back.ax = 1;
    ui_settings__refresh(_S);
    ui_settings__show_page(_S, 0);
}

/// Disabled placeholder rows (TODO(step-79)).
function ui_settings__placeholders(_parent, _keys) {
    for (var _i = 0; _i < array_length(_keys); _i++) {
        var _b = ui_button(_parent, T(_keys[_i]), undefined);
        ui_set_size(_b, 260, 0);
        _b.enabled = false;
        _b.tooltip = T("ui.settings.placeholder");
    }
}

/// "Action: keyboard | gamepad" for every bindable action (allocates: built when the screen opens).
/// @function ui_settings_binding_lines()
/// @returns {Array<String>}
function ui_settings_binding_lines() {
    var _out = [];
    var _ids = input_action_ids();
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _id = _ids[_i];
        var _k = input_action_label(_id, "kbm"), _g = input_action_label(_id, "pad");
        var _key = "input.action." + _id;
        array_push(_out, (data_text_has(_key) ? T(_key) : _id) + ":  " + ((_k == "") ? "-" : _k) + "  |  " + ((_g == "") ? "-" : _g));
    }
    return _out;
}

function ui_settings__on_tab(_w, _i) {
    ui_settings__show_page(_w.data, _i);
}

function ui_settings__show_page(_S, _i) {
    var _pg = _S.data.pages;
    for (var _k = 0; _k < array_length(_pg); _k++) ui_widget_set_shown(_pg[_k], _k == _i);
}

/// Button texts from the live settings.
function ui_settings__refresh(_S) {
    var _D = _S.data;
    var _v = ui_settings_get().video;
    if (_D.window_btn == undefined) return;
    ui_widget_set_text(_D.window_btn, T("ui.settings.window", [(_v.window_scale == 0) ? T("ui.settings.auto") : (string(_v.window_scale) + "×")]));
    ui_widget_set_text(_D.fs_btn, T("ui.settings.fullscreen", [_v.fullscreen ? T("ui.settings.on") : T("ui.settings.off")]));
    ui_widget_set_text(_D.gs_btn, T("ui.settings.gui_scale", [(_v.gui_scale == 0) ? T("ui.settings.auto") : (string(_v.gui_scale) + "×")]));
}

/// Cycles a value through a list of options by delta (wraps).
/// @function ui_settings_cycle(options, current, delta)
/// @returns {Any} The next option
function ui_settings_cycle(_opts, _cur, _d) {
    var _n = array_length(_opts);
    if (_n == 0) return _cur;
    var _i = 0;
    for (var _k = 0; _k < _n; _k++) if (_opts[_k] == _cur) { _i = _k; break; }
    return _opts[((_i + _d) mod _n + _n) mod _n];
}

function ui_settings__changed(_w, _ok) {
    ui_settings__refresh(_w.screen);
    if (!_ok) ui_toast(T("ui.settings.save_failed"), "bad");
}

function ui_settings__step_window(_w, _d) {
    var _ok = ui_settings_set("window_scale", ui_settings_cycle([0, 2, 3, 4], ui_settings_get().video.window_scale, _d));
    ui_settings__changed(_w, _ok);
}

function ui_settings__step_fullscreen(_w, _d) {
    var _ok = ui_settings_set("fullscreen", !ui_settings_get().video.fullscreen);
    ui_settings__changed(_w, _ok);
}

function ui_settings__step_gui(_w, _d) {
    var _ok = ui_settings_set("gui_scale", ui_settings_cycle([0, 1, 2, 3, 4], ui_settings_get().video.gui_scale, _d));
    ui_settings__changed(_w, _ok);
}
