// scr_cut_data (IDE folder Story) — Step 37: the op registry and the script registry. Every
// datafiles/data/cutscenes/<id>.json is checked and compiled at load (defaults filled, conditions parsed), so the tick
// path never reads raw JSON. Errors are logged "file :: script :: command :: message"; a script with errors is not
// registered (a hot reload keeps the previous good version). Docs: docs/schemas/cutscene_script.md.

#macro CUT_DIR "data/cutscenes/"

/// @function cut_op_register(name, spec)
/// @description Adds an op. spec = {args: {name: [type, required, default]}, start(R, trk, c, st) -> done,
///              update(R, trk, c, st) -> done, skip(R, trk, c, st) -> false only to stop a skip, mutates, interactive}.
///              Types: string, number, bool, array, struct, any, ref, pos, expr, cmds. Later steps add ops here.
function cut_op_register(_name, _spec) {
    global.__cut.ops[$ _name] = {
        name: _name, args: data_get(_spec, "args", {}), start: _spec.start, update: data_get(_spec, "update", undefined),
        skip: _spec.skip, mutates: data_get(_spec, "mutates", false), interactive: data_get(_spec, "interactive", false),
        extra: data_get(_spec, "extra", false)
    };
}

/// @function cut_script(id)
/// @returns {Struct|Undefined} The compiled CutsceneScript
function cut_script(_id) { return global.__cut.scripts[$ _id]; }

/// @function cut_script_ids()
/// @returns {Array<String>} Sorted
function cut_script_ids() {
    var _n = variable_struct_get_names(global.__cut.scripts);
    array_sort(_n, true);
    return _n;
}

/// @function cut_scripts_load()
/// @description Scans the folder and (re)compiles every script.
/// @returns {Struct} {loaded, errors (array of strings), changed (ids whose text differs from before)}
function cut_scripts_load() {
    var _C = global.__cut;
    var _res = { loaded: 0, errors: [], changed: [] };
    var _files = [];
    var _f = file_find_first(data_path(CUT_DIR) + "*.json", 0);
    while (_f != "") {
        array_push(_files, _f);
        _f = file_find_next();
    }
    file_find_close();
    array_sort(_files, true);
    var _scripts = {};
    for (var _i = 0; _i < array_length(_files); _i++) {
        var _id = string_copy(_files[_i], 1, string_length(_files[_i]) - 5);
        var _rel = CUT_DIR + _files[_i];
        var _old = _C.scripts[$ _id];
        var _text = data_read_text(_rel);
        var _errs = [];
        var _S = undefined;
        if (_text != undefined) {
            try { _S = cut_compile(json_parse(_text), _id, _rel, _errs); }
            catch (_ex) { array_push(_errs, _rel + " :: " + _id + " :: - :: " + log_exception_text(_ex)); }
        } else array_push(_errs, _rel + " :: " + _id + " :: - :: unreadable");
        if (_S != undefined && array_length(_errs) == 0) {
            _S.text = _text;
            if (_old != undefined && _old.text != _text) array_push(_res.changed, _id);
            _scripts[$ _id] = _S;
            _res.loaded += 1;
        } else {
            for (var _e = 0; _e < array_length(_errs); _e++) { log_error("cut", _errs[_e]); array_push(_res.errors, _errs[_e]); }
            if (_old != undefined) _scripts[$ _id] = _old;      // keep the last good version
        }
    }
    // `call` targets can only be checked once every file is in
    var _ids = variable_struct_get_names(_scripts);
    for (var _k = 0; _k < array_length(_ids); _k++) {
        var _calls = _scripts[$ _ids[_k]].calls;
        for (var _c = 0; _c < array_length(_calls); _c++) {
            if (_scripts[$ _calls[_c]] == undefined) {
                var _msg = CUT_DIR + _ids[_k] + ".json :: " + _ids[_k] + " :: call :: unknown script '" + _calls[_c] + "'";
                log_error("cut", _msg);
                array_push(_res.errors, _msg);
            }
        }
    }
    _C.scripts = _scripts;
    if (array_length(_files) == 0) log_warn("cut", "no scripts found in " + data_path(CUT_DIR));
    log_info("cut", "scripts: " + string(_res.loaded) + " loaded, " + string(array_length(_res.errors)) + " error(s)");
    return _res;
}

/// @function cut_compile(doc, id, rel, errors)
/// @description Pure apart from the op registry: raw JSON -> CutsceneScript (undefined when the header is unusable).
/// @returns {Struct|Undefined}
function cut_compile(_doc, _id, _rel, _errs) {
    var _at = _rel + " :: " + _id + " :: ";
    if (!is_struct(_doc)) { array_push(_errs, _at + "- :: not a JSON object"); return undefined; }
    if (data_get(_doc, "id", "") != _id) array_push(_errs, _at + "id :: must equal the file name '" + _id + "'");
    var _S = {
        name: _id, rel: _rel, text: "", version: data_get(_doc, "version", 1),
        skippable: data_get(_doc, "skippable", true), lock_player: data_get(_doc, "lock_player", true),
        hide_hud: data_get(_doc, "hide_hud", []), on_hero_death: data_get(_doc, "on_hero_death", "abort"),
        on_missing: data_get(_doc, "on_missing", "skip"), length_s: 0, cast: [], tracks: {}, track_names: [], calls: [], checkpoints: {}
    };
    if (!array_contains(["checkpoint", "abort", "ignore"], _S.on_hero_death)) array_push(_errs, _at + "on_hero_death :: checkpoint, abort or ignore");
    if (!array_contains(["skip", "abort"], _S.on_missing)) array_push(_errs, _at + "on_missing :: skip or abort");
    if (!is_array(_S.hide_hud)) { array_push(_errs, _at + "hide_hud :: must be an array"); _S.hide_hud = []; }
    var _cast = data_get(_doc, "cast", {});
    var _slots = is_struct(_cast) ? variable_struct_get_names(_cast) : [];
    array_sort(_slots, true);
    for (var _i = 0; _i < array_length(_slots); _i++) {
        var _r = _cast[$ _slots[_i]];
        var _def = data_get(_r, "def", ""), _bind = data_get(_r, "bind", "");
        if ((_def == "") == (_bind == "")) array_push(_errs, _at + "cast." + _slots[_i] + " :: needs exactly one of def / bind");
        if (_def != "" && data_get(_r, "at", "") == "") array_push(_errs, _at + "cast." + _slots[_i] + " :: a def needs 'at'");
        array_push(_S.cast, { slot: _slots[_i], def: _def, bind: _bind, at: data_get(_r, "at", ""),
            facing: data_get(_r, "facing", ""), keep: data_get(_r, "keep", false) });
    }
    var _tracks = data_get(_doc, "tracks", {});
    if (!is_struct(_tracks) || !is_array(_tracks[$ "main"])) { array_push(_errs, _at + "tracks.main :: required"); return _S; }
    var _names = variable_struct_get_names(_tracks);
    array_sort(_names, true);
    var _ctx = { S: _S, at: _at, errs: _errs };
    for (var _t = 0; _t < array_length(_names); _t++) {
        _S.tracks[$ _names[_t]] = cut__compile_list(_ctx, _tracks[$ _names[_t]], _names[_t], _names[_t] == "main");
        array_push(_S.track_names, _names[_t]);
    }
    // rough length for the "skip this long scene?" question
    if (is_numeric(_doc[$ "length_s"])) _S.length_s = _doc.length_s;
    return _S;
}

/// top = the list itself is a top-level `main` list (the only place a checkpoint may stand).
function cut__compile_list(_ctx, _list, _path, _top) {
    var _out = [];
    if (!is_array(_list)) { array_push(_ctx.errs, _ctx.at + _path + " :: must be an array of commands"); return _out; }
    for (var _i = 0; _i < array_length(_list); _i++) {
        var _c = cut__compile_cmd(_ctx, _list[_i], _path + "/" + string(_i), _top, _i);
        if (_c != undefined) array_push(_out, _c);
    }
    return _out;
}

function cut__compile_cmd(_ctx, _raw, _label, _top, _index) {
    if (is_struct(_raw) && is_string(_raw[$ "id"])) _label = _label + " (" + _raw[$ "id"] + ")";
    var _at = _ctx.at + _label + " :: ";
    var _op = is_struct(_raw) ? data_get(_raw, "op", "") : "";
    var _spec = (is_string(_op) && _op != "") ? global.__cut.ops[$ _op] : undefined;
    if (_spec == undefined) { array_push(_ctx.errs, _at + "unknown op '" + string(_op) + "'"); return undefined; }
    var _c = { op: _op, spec: _spec, label: _label, cid: string(data_get(_raw, "id", "")), wait: data_get(_raw, "wait", true),
        on_missing: data_get(_raw, "on_missing", _ctx.S.on_missing), a: {} };
    var _fields = variable_struct_get_names(_raw);
    for (var _f = 0; _f < array_length(_fields); _f++) {
        var _n = _fields[_f];
        if (_n == "op" || _n == "id" || _n == "wait" || _n == "on_missing" || _n == "note") continue;
        if (_spec.args[$ _n] == undefined) array_push(_ctx.errs, _at + "unknown field '" + _n + "' for " + _op);
    }
    var _args = variable_struct_get_names(_spec.args);
    array_sort(_args, true);
    for (var _k = 0; _k < array_length(_args); _k++) {
        var _name = _args[_k];
        var _rule = _spec.args[$ _name];           // [type, required, default]
        var _v = _raw[$ _name];
        if (_v == undefined) {
            if (_rule[1]) array_push(_ctx.errs, _at + _op + " needs '" + _name + "'");
            _c.a[$ _name] = (_rule[0] == "cmds") ? [] : _rule[2];
            continue;
        }
        if (_rule[1] && is_string(_v) && _v == "") array_push(_ctx.errs, _at + _name + ": must not be empty");
        _c.a[$ _name] = cut__check_arg(_ctx, _rule[0], _v, _label + "." + _name, _at + _name + ": ");
    }
    cut__check_op(_ctx, _c, _at, _top, _index);
    return _c;
}

function cut__check_arg(_ctx, _type, _v, _path, _at) {
    switch (_type) {
        case "string": case "ref": if (!is_string(_v)) array_push(_ctx.errs, _at + "must be a string"); break;
        case "number": if (!is_numeric(_v)) array_push(_ctx.errs, _at + "must be a number"); break;
        case "bool": if (!is_bool(_v) && !(is_numeric(_v) && (_v == 0 || _v == 1))) array_push(_ctx.errs, _at + "must be true or false"); break;
        case "array": if (!is_array(_v)) array_push(_ctx.errs, _at + "must be an array"); break;
        case "struct": if (!is_struct(_v)) array_push(_ctx.errs, _at + "must be an object"); break;
        case "pos":
            if (!is_string(_v) || !(util_str_starts(_v, "marker:") || util_str_starts(_v, "tile:") || util_str_starts(_v, "actor:")))
                array_push(_ctx.errs, _at + "position must be marker:<id>, tile:x,y or actor:<ref>");
            break;
        case "expr": {
            if (!is_string(_v)) { array_push(_ctx.errs, _at + "must be an expression string"); break; }
            var _e = story_expr_compile(_v);
            if (!_e.ok) array_push(_ctx.errs, _at + _e.error + " at character " + string(_e.pos));
            break;
        }
        case "cmds": return cut__compile_list(_ctx, _v, _path, false);
    }
    return _v;
}

/// Rules that involve more than one field.
function cut__check_op(_ctx, _c, _at, _top, _index) {
    var _a = _c.a;
    if (_c.spec.interactive) {
        _c.wait = true;
        if (_a.hint == "") array_push(_ctx.errs, _at + "an interactive wait needs a 'hint' text key");
    }
    switch (_c.op) {
        case "checkpoint":
            if (!_top) array_push(_ctx.errs, _at + "checkpoint only directly on the main track (not inside branch, choice or parallel)");
            if (_c.cid == "") { array_push(_ctx.errs, _at + "checkpoint needs an 'id'"); break; }
            if (_ctx.S.checkpoints[$ _c.cid] != undefined) array_push(_ctx.errs, _at + "duplicate checkpoint id");
            _ctx.S.checkpoints[$ _c.cid] = _index + 1;           // resume at the next command
            break;
        case "call":
            array_push(_ctx.S.calls, _a[$ "script"]);
            break;
        case "choice": {
            var _opts = [];
            for (var _i = 0; is_array(_a.options) && _i < array_length(_a.options); _i++) {
                var _o = _a.options[_i];
                if (!is_struct(_o) || !is_string(_o[$ "text"])) { array_push(_ctx.errs, _at + "option " + string(_i) + " needs 'text'"); continue; }
                var _cond = data_get(_o, "cond", "");
                if (_cond != "") cut__check_arg(_ctx, "expr", _cond, "", _at + "option " + string(_i) + ".cond: ");
                array_push(_opts, { text: _o.text, cond: _cond,
                    run: cut__compile_list(_ctx, data_get(_o, "then", []), _c.label + ".option" + string(_i), false) });
            }
            if (array_length(_opts) < 1 || array_length(_opts) > 9) array_push(_ctx.errs, _at + "needs 1 to 9 options");
            _a.options = _opts;
            break;
        }
        case "parallel": {
            if (!array_contains(["all", "any"], _a.join)) array_push(_ctx.errs, _at + "join must be all or any");
            var _lists = [];
            for (var _t = 0; is_array(_a.tracks) && _t < array_length(_a.tracks); _t++) {
                var _tr = _a.tracks[_t];
                if (is_string(_tr)) {                             // a named header track
                    var _named = _ctx.S.tracks[$ _tr];
                    if (_named == undefined) { _named = { late: _tr }; }
                    array_push(_lists, _named);
                } else array_push(_lists, cut__compile_list(_ctx, _tr, _c.label + ".track" + string(_t), false));
            }
            if (array_length(_lists) == 0) array_push(_ctx.errs, _at + "needs at least one track");
            _a.tracks = _lists;
            break;
        }
        case "camera":
            if (!array_contains(["pan", "zoom", "shake", "follow"], _a.mode)) array_push(_ctx.errs, _at + "mode must be pan, zoom, shake or follow");
            if (_a.mode == "zoom" && _a.zoom != 1 && _a.zoom != 2) array_push(_ctx.errs, _at + "zoom must be 1 or 2");
            if (_a.mode == "pan" && _a.to == "") array_push(_ctx.errs, _at + "pan needs 'to'");
            break;
    }
}
