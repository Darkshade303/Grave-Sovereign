// scr_dlg_dev (IDE folder Debug) — Step 38 console: talk, dlg, bark, flag get/set/list/clear, dlgspeed, dlgdebug;
// the dlgdebug overlay and the F3 line.

/// @function dlg_dev_init()
/// @description Boot, after dlg_init.
function dlg_dev_init() {
    con_register("talk", "talk: open a conversation with the nearest NPC that has one", dlg_dev__cmd_talk);
    con_register("dlg", "dlg <set> [node]: play a dialogue set (re-reads the file)", dlg_dev__cmd_dlg,
        [{ name: "set", type: "string" }, { name: "node", type: "string", optional: true, def: "" }]);
    con_register("bark", "bark <npc id|near> [bark id]: make an NPC bark now (ignores limits)", dlg_dev__cmd_bark,
        [{ name: "npc", type: "string" }, { name: "id", type: "string", optional: true, def: "" }]);
    con_register("flag get", "flag get <key|actor:<id>/key>", dlg_dev__cmd_get, [{ name: "key", type: "string" }]);
    con_register("flag set", "flag set <key|actor:<id>/key> <value>", dlg_dev__cmd_set,
        [{ name: "key", type: "string" }, { name: "value", type: "string", rest: true }]);
    con_register("flag clear", "flag clear <key|actor:<id>/key>", dlg_dev__cmd_clear, [{ name: "key", type: "string" }]);
    con_register("flag list", "flag list: every set flag by scope", dlg_dev__cmd_list);
    con_register("dlgspeed", "dlgspeed slow|normal|fast|instant", dlg_dev__cmd_speed, [{ name: "mode", type: "string" }]);
    con_register("dlgdebug", "dlgdebug: toggle the conversation debug overlay", dlg_dev__cmd_debug);
    render_register(RenderPass.GUI, "dlg_dev", dlg_dev__draw, 470);
    dev_overlay_add_section("dialogue", dlg_dev__overlay);
}

function dlg_dev__nearest() {
    var _h = actor_player_hero();
    if (_h == undefined) return undefined;
    var _out = [];
    var _n = actor_query_radius(actor_current_map_id(), _h.pos_x, _h.pos_y, 20 * TILE, _out, 1 << ActorKind.NPC);
    for (var _i = 0; _i < _n; _i++) if (actor_def(_out[_i].def_id).dialogue != "") return _out[_i];
    return undefined;
}

function dlg_dev__cmd_talk(_a) {
    var _npc = dlg_dev__nearest();
    if (_npc == undefined) { con_error("talk: no NPC with a dialogue within 20 tiles"); return; }
    dlg_start(actor_def(_npc.def_id).dialogue, { npc: _npc.aid, source: "dev" });
    con_ok("talking to actor " + string(_npc.aid) + " (close the console to read)");
}

function dlg_dev__cmd_dlg(_a) {
    dlg_reload();
    var _npc = dlg_dev__nearest();
    var _aid = (_npc != undefined && actor_def(_npc.def_id).dialogue == _a.set) ? _npc.aid : -1;
    if (dlg_start(_a.set, { npc: _aid, node: _a.node, source: "dev" }) == undefined) con_error("dlg: could not start " + _a.set + " " + _a.node + " (see log)");
    else con_ok("playing " + _a.set + " (close the console to read)");
}

function dlg_dev__cmd_bark(_a) {
    var _npc = (_a.npc == "near" || string_digits(_a.npc) != _a.npc) ? dlg_dev__nearest() : actor_get(real(_a.npc));
    if (_npc == undefined) { con_error("bark: no such NPC"); return; }
    var _row = undefined;
    var _rows = global.__bark.rows;
    if (_a.id != "") { for (var _i = 0; _i < array_length(_rows); _i++) if (_rows[_i].id == _a.id) _row = _rows[_i]; }
    else _row = dlg_bark_pick(_npc.aid, ["idle", "see_player"]);
    if (_row == undefined) { con_error("bark: no matching row"); return; }
    dlg_bark_show(_npc.aid, _row);
    con_ok("bark " + _row.id + " on actor " + string(_npc.aid));
}

/// "actor:12/dlg.met" -> {scope, key}; a plain key is global.
function dlg_dev__split(_s) {
    var _p = string_pos("/", _s);
    if (_p == 0) return { scope: STORY_GLOBAL, key: _s };
    return { scope: string_copy(_s, 1, _p - 1), key: string_delete(_s, 1, _p) };
}

function dlg_dev__cmd_get(_a) {
    var _k = dlg_dev__split(_a.key);
    var _raw = story_flag_raw_in(_k.scope, _k.key);
    con_print(_a.key + " = " + string(story_flag_get_in(_k.scope, _k.key)) + ((_raw == undefined) ? " (unset)" : ""));
}

function dlg_dev__cmd_set(_a) {
    var _k = dlg_dev__split(_a.key);
    var _v = _a.value;
    var _d = story_flag_decl(_k.key);
    var _digits = (_v != "" && string_digits(_v) == string_replace(_v, "-", ""));
    var _type = (_d != undefined) ? _d.type : (_digits ? "int" : ((_v == "true" || _v == "false") ? "bool" : "string"));
    if (_type == "int") {
        if (!_digits) { con_error("flag set: " + _k.key + " needs a whole number"); return; }
        _v = real(_v);
    } else if (_type == "bool") _v = (_v == "true" || _v == "1");
    story_flag_set_in(_k.scope, _k.key, _v);
    con_ok(_a.key + " = " + string(_v));
}

function dlg_dev__cmd_clear(_a) {
    var _k = dlg_dev__split(_a.key);
    story_flag_set_in(_k.scope, _k.key, undefined);
    con_ok("cleared " + _a.key);
}

function dlg_dev__cmd_list(_a) {
    var _scopes = story_scope_names();
    var _total = 0;
    for (var _i = 0; _i < array_length(_scopes); _i++) {
        var _names = story_flag_names(_scopes[_i]);
        if (array_length(_names) == 0) continue;
        con_print("[" + _scopes[_i] + "]");
        for (var _k = 0; _k < array_length(_names); _k++) con_print("  " + _names[_k] + " = " + string(story_flag_get_in(_scopes[_i], _names[_k])));
        _total += array_length(_names);
    }
    con_ok(string(_total) + " flags set");
}

function dlg_dev__cmd_speed(_a) {
    if (!dlg_ui_speed_set(string_lower(_a.mode))) { con_error("dlgspeed: slow, normal, fast or instant"); return; }
    con_ok("dialogue speed " + string_lower(_a.mode));
}

function dlg_dev__cmd_debug(_a) {
    global.__dlg.debug = !global.__dlg.debug;
    con_ok("dlgdebug " + (global.__dlg.debug ? "on" : "off"));
}

function dlg_dev__draw() {
    if (global.__dlg == undefined || !global.__dlg.debug) return;
    var _lines = global.__dlg.dbg;
    var _c = dlg_active();
    var _lh = font_line_h(FontSize.BODY) + 2;
    var _w = 440, _h = (array_length(_lines) + 1) * _lh + 12;
    render_rect(8, 120, _w, _h, c_black, 0.75);
    var _head = (_c == undefined) ? "no conversation" : _c.set.id + " node " + _c.node + " npc " + string(_c.npc);
    ui_text_draw_run(ui_text_build(_head, FontSize.BODY, 0), 14, 126, ui_theme_colour("title"), 1);
    for (var _i = 0; _i < array_length(_lines); _i++)
        ui_text_draw_run(ui_text_build(_lines[_i], FontSize.BODY, 0), 14, 126 + (_i + 1) * _lh, ui_theme_colour("text"), 1);
}

function dlg_dev__overlay(_lines, _cols) {
    if (global.__dlg == undefined) return;
    array_push(_lines, "dialogue: ui " + string(global.__dlgui.us / 1000) + " ms, barks " + string(global.__bark.us / 1000)
        + " ms, bubbles " + string(array_length(global.__bark.bubbles)));
    array_push(_cols, c_white);
}
