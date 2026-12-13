// scr_dlg_data (IDE folder Story) — Step 38: dialogue sets (data/dialogue/<set>.json): load, cache, validate, and the
// text-token resolver layered on T(). Schema: docs/schemas/dialogue.md.

#macro DLG_MAX_CHOICES 6

/// @function dlg_data_init()
function dlg_data_init() {
    global.__dlgdata = { sets: {}, tokens: {} };
    dlg_token_register("player_name", function(_arg) { var _n = actor_player_name(); return (_n == "") ? T("dlg.token.stranger") : _n; });
    dlg_token_register("hero_them", function(_arg) { var _p = actor_player_profile(); return T((_p != undefined && _p[$ "sex"] == "female") ? "dlg.token.her" : "dlg.token.him"); });
    dlg_token_register("npc_name", function(_arg) { return dlg_actor_name(story_ctx_actor()); });
    dlg_token_register("town", function(_arg) {
        var _s = (story_ctx_town() == "") ? undefined : world_settlement(story_ctx_town());
        return (_s == undefined) ? T("dlg.token.wilds") : T(_s.name_key);
    });
    dlg_token_register("time_of_day", function(_arg) {
        var _h = clock_hour();
        return T((_h >= 5 && _h < 12) ? "dlg.token.morning" : ((_h >= 12 && _h < 17) ? "dlg.token.afternoon" : ((_h >= 17 && _h < 22) ? "dlg.token.evening" : "dlg.token.night")));
    });
    dlg_token_register("crowns", function(_arg) { return string(econ_gold()); });
    dlg_token_register("item", function(_arg) { return (item_def(_arg) == undefined) ? undefined : item_def_name(_arg); });
    dlg_token_register("var", function(_arg) { return string(story_var_get(_arg)); });
    dlg_token_register("flag", function(_arg) { return string(story_flag_get(_arg)); });
}

/// @function dlg_token_register(name, fn)
/// @description fn(arg) returns the replacement for {name} or {name:arg}, undefined = unknown.
function dlg_token_register(_name, _fn) { global.__dlgdata.tokens[$ _name] = _fn; }

/// @function dlg_actor_name(aid)
/// @returns {String} Display name of an actor ("" if gone)
function dlg_actor_name(_aid) {
    var _a = (_aid < 0) ? undefined : actor_get(_aid);
    if (_a == undefined) return "";
    var _ov = dlg_override_get(_aid);                             // Step 56: guild staff (HQ hall bodies) carry their record's name
    if (_ov != undefined && _ov.name != "") return _ov.name;
    var _n = npc_get(_aid);                                        // Step 56: townspeople are named by their record
    if (_n != undefined && _a.def_id == NPC_DEF && is_string(_n.name) && _n.name != "") return _n.name;
    var _def = actor_def(_a.def_id);
    return (_def == undefined || _def.name_key == "") ? _a.def_id : T(_def.name_key);
}

/// @function dlg_format(str, [args], [key])
/// @description {name} reads args, then the token handlers; {prefix:arg} goes to the handler of prefix. An unknown
///              token renders "[token]" and logs once.
/// @returns {String}
function dlg_format(_str, _args = undefined, _key = "?") {
    if (string_pos("{", _str) == 0) return _str;
    var _out = "";
    var _len = string_length(_str);
    var _from = 1;
    var _i = 1;
    while (_i <= _len) {
        if (string_char_at(_str, _i) != "{") { _i += 1; continue; }
        var _j = _i + 1;
        while (_j <= _len && string_char_at(_str, _j) != "}") _j += 1;
        if (_j > _len) break;
        var _tok = string_copy(_str, _i + 1, _j - _i - 1);
        var _val = is_struct(_args) ? _args[$ _tok] : undefined;
        if (_val == undefined) {
            var _colon = string_pos(":", _tok);
            var _name = (_colon > 0) ? string_copy(_tok, 1, _colon - 1) : _tok;
            var _arg = (_colon > 0) ? string_delete(_tok, 1, _colon) : "";
            var _fn = global.__dlgdata.tokens[$ _name];
            if (_fn != undefined) _val = _fn(_arg);
        }
        if (_val == undefined) {
            log_once("dlg_token:" + _tok, LogLevel.WARN, "dlg", "text '" + _key + "': unknown token {" + _tok + "}");
            _val = "[" + _tok + "]";
        }
        _out += string_copy(_str, _from, _i - _from) + string(_val);
        _i = _j + 1;
        _from = _i;
    }
    if (_from <= _len) _out += string_copy(_str, _from, _len - _from + 1);
    return _out;
}

/// @function dlg_text(key, [args])
/// @returns {String} T(key) with every token resolved
function dlg_text(_key, _args = undefined) { return dlg_format(T(_key), _args, _key); }

/// @function dlg_set(id)
/// @description Loaded on first use and cached. A set with errors still loads (a missing node ends the talk).
/// @returns {Struct|Undefined} {id, speaker, entry, situations, nodes (by id), errors}
function dlg_set(_id) {
    var _c = global.__dlgdata.sets[$ _id];
    if (_c != undefined) return _c;
    var _rel = "data/dialogue/" + _id + ".json";
    var _doc = file_exists(data_path(_rel)) ? data_load_json(_rel) : undefined;
    if (!is_struct(_doc)) { log_once("dlg_set:" + _id, LogLevel.ERROR, "dlg", _rel + " :: - :: - :: missing or not an object"); return undefined; }
    var _errs = [];
    var _set = dlg_compile(_doc, _id, _errs);
    for (var _i = 0; _i < array_length(_errs); _i++) log_error("dlg", _rel + " :: " + _errs[_i]);
    global.__dlgdata.sets[$ _id] = _set;
    return _set;
}

/// @function dlg_reload()
/// @description Forgets the cached sets (dev).
function dlg_reload() { global.__dlgdata.sets = {}; }

function dlg__check_cond(_src, _at, _errs) {
    if (_src == "") return;
    var _c = story_expr_compile(_src);
    if (!_c.ok) array_push(_errs, _at + " :: condition :: " + _c.error);
}

function dlg__check_effects(_list, _at, _errs) {
    if (!is_array(_list)) return;
    for (var _i = 0; _i < array_length(_list); _i++) {
        var _e = story_effect_check(_list[_i]);
        if (_e != "") array_push(_errs, _at + " :: effects :: " + _e);
    }
}

function dlg__effects_open_shop(_list) {
    if (!is_array(_list)) return false;
    for (var _i = 0; _i < array_length(_list); _i++) if (data_get(_list[_i], "type", "") == "open_shop") return true;
    return false;
}

function dlg__check_target(_set, _to, _at, _errs) {
    if (_to == "") return;
    if (string_char_at(_to, 1) == "@") {
        if (!variable_struct_exists(_set.situations, string_delete(_to, 1, 1))) array_push(_errs, _at + " :: next :: unknown situation '" + _to + "'");
    } else if (!variable_struct_exists(_set.nodes, _to)) {
        array_push(_errs, _at + " :: next :: unknown node '" + _to + "'");
    }
}

/// @function dlg_compile(doc, set_id, errors)
/// @description Pure: document -> set struct with defaults filled; problems are pushed to errors as "node :: field :: text".
/// @returns {Struct}
function dlg_compile(_doc, _sid, _errs) {
    var _set = { id: _sid, speaker: data_get(_doc, "speaker", "$npc"), entry: data_get(_doc, "entry", ""), situations: {}, nodes: {},
                 faction: data_get(_doc, "faction", "") };      // Step 56: greetings by this faction instead of the actor def's
    var _rows = data_get(_doc, "nodes", []);
    for (var _i = 0; is_array(_rows) && _i < array_length(_rows); _i++) {
        var _r = _rows[_i];
        var _nid = data_get(_r, "id", "");
        if (_nid == "") { array_push(_errs, string(_i) + " :: id :: missing"); continue; }
        if (variable_struct_exists(_set.nodes, _nid)) { array_push(_errs, _nid + " :: id :: duplicate"); continue; }
        var _n = {
            id: _nid, speaker: data_get(_r, "speaker", ""), text: data_get(_r, "text", ""), variants: data_get(_r, "variants", []),
            emote: data_get(_r, "emote", "neutral"), effects: data_get(_r, "effects", []), next: data_get(_r, "next", ""),
            choices: [], stop: data_get(_r, "end", false)
        };
        var _ch = data_get(_r, "choices", []);
        for (var _k = 0; is_array(_ch) && _k < array_length(_ch); _k++) {
            var _o = _ch[_k];
            array_push(_n.choices, { text: data_get(_o, "text", ""), cond: data_get(_o, "if", ""), show_disabled: data_get(_o, "show_disabled", false),
                reason: data_get(_o, "reason", ""), once: data_get(_o, "once", false), effects: data_get(_o, "effects", []), next: data_get(_o, "next", "") });
        }
        _set.nodes[$ _nid] = _n;
    }
    var _sit = data_get(_doc, "situations", {});
    var _names = variable_struct_get_names(_sit);
    for (var _s = 0; _s < array_length(_names); _s++) {
        var _list = _sit[$ _names[_s]];
        var _out = [];
        for (var _m = 0; is_array(_list) && _m < array_length(_list); _m++) {
            var _row = { node: data_get(_list[_m], "node", ""), cond: data_get(_list[_m], "if", ""), priority: data_get(_list[_m], "priority", 0) };
            if (!variable_struct_exists(_set.nodes, _row.node)) array_push(_errs, _names[_s] + " :: node :: unknown node '" + _row.node + "'");
            dlg__check_cond(_row.cond, _names[_s], _errs);
            array_push(_out, _row);
        }
        _set.situations[$ _names[_s]] = _out;
    }
    if (!variable_struct_exists(_set.nodes, _set.entry)) array_push(_errs, "- :: entry :: unknown node '" + _set.entry + "'");
    var _ids = variable_struct_get_names(_set.nodes);
    array_sort(_ids, true);
    for (var _a = 0; _a < array_length(_ids); _a++) {
        var _node = _set.nodes[$ _ids[_a]];
        var _at = _node.id;
        if (_node.text == "" || !data_text_has(_node.text)) array_push(_errs, _at + " :: text :: unknown text key '" + _node.text + "'");
        for (var _v = 0; _v < array_length(_node.variants); _v++) {
            dlg__check_cond(data_get(_node.variants[_v], "if", ""), _at, _errs);
            if (!data_text_has(data_get(_node.variants[_v], "text", ""))) array_push(_errs, _at + " :: variants :: unknown text key");
        }
        dlg__check_effects(_node.effects, _at, _errs);
        var _kinds = (_node.next != "") + (array_length(_node.choices) > 0) + (_node.stop == true);
        if (_kinds == 0) array_push(_errs, _at + " :: next :: dead end (needs next, choices or end)");
        if (_kinds > 1) array_push(_errs, _at + " :: next :: use only one of next, choices, end");
        dlg__check_target(_set, _node.next, _at, _errs);
        for (var _c = 0; _c < array_length(_node.choices); _c++) {
            var _p = _node.choices[_c];
            var _cat = _at + "[" + string(_c) + "]";
            if (!data_text_has(_p.text)) array_push(_errs, _cat + " :: text :: unknown text key '" + _p.text + "'");
            dlg__check_cond(_p.cond, _cat, _errs);
            dlg__check_effects(_p.effects, _cat, _errs);
            if (_p.next == "" && !dlg__effects_open_shop(_p.effects)) array_push(_errs, _cat + " :: next :: missing (use a node with end: true)");
            dlg__check_target(_set, _p.next, _cat, _errs);
        }
    }
    // a loop made only of `next` links would never let the player choose
    for (var _b = 0; _b < array_length(_ids); _b++) {
        var _cur = _ids[_b];
        var _hops = 0;
        while (_cur != "" && _hops <= array_length(_ids)) {
            var _x = _set.nodes[$ _cur];
            _cur = (_x == undefined || string_char_at(_x.next, 1) == "@") ? "" : _x.next;
            _hops += 1;
        }
        if (_hops > array_length(_ids)) { array_push(_errs, _ids[_b] + " :: next :: loop without a choice"); break; }
    }
    return _set;
}
