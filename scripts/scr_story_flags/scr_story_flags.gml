// scr_story_flags (IDE folder Story) — Steps 37 + 38: the flag / script-variable store (prefix story_) and save module
// `flags` v2. Values are bool, number or string. An unset flag reads its declared default (data/flags.json), else false;
// an unset variable reads 0. Scopes (Step 38): "global", "actor:<id>", "town:<id>". story_flag_get / _set keep their
// Step 37 signatures: a flag DECLARED with scope actor / town resolves to the actor / town of the current context
// (the running conversation), every other key is global.
// Event: flag_changed {key, old, new, scope} (variables report key "var:<name>").

#macro STORY_GLOBAL "global"

/// @function story_init()
/// @description Boot, after save_init (replaces the `flags` stub module).
function story_init() {
    global.__story = { flags: {}, vars: {}, scopes: {}, decl: {}, watch: {}, ctx_aid: -1, ctx_town: "" };
    story_flags_load_decls();
    save_register("flags", 2, story__save, story__load, story__migrate, 20);
}

/// @function story_flags_load_decls()
/// @description Reads data/flags.json (rows: id, scope, type, default, note). Bad rows are logged and skipped.
/// @returns {Real} Declared flags
function story_flags_load_decls() {
    var _S = global.__story;
    _S.decl = {};
    var _doc = data_load_json("data/flags.json");
    if (!is_struct(_doc) || !is_array(_doc[$ "rows"])) { log_error("story", "data/flags.json :: - :: rows :: missing"); return 0; }
    var _n = 0;
    for (var _i = 0; _i < array_length(_doc.rows); _i++) {
        var _r = _doc.rows[_i];
        var _id = data_get(_r, "id", "");
        var _scope = data_get(_r, "scope", STORY_GLOBAL);
        var _type = data_get(_r, "type", "bool");
        if (_id == "" || (_scope != STORY_GLOBAL && _scope != "actor" && _scope != "town") || (_type != "bool" && _type != "int" && _type != "string")) {
            log_error("story", "data/flags.json :: " + _id + " :: scope/type :: bad row skipped");
            continue;
        }
        var _def = _r[$ "default"];
        if (_def == undefined) _def = (_type == "string") ? "" : ((_type == "int") ? 0 : false);
        _S.decl[$ _id] = { scope: _scope, type: _type, def: _def };
        _n += 1;
    }
    return _n;
}

/// @function story_flag_decl(key)
/// @returns {Struct|Undefined} {scope, type, def}
function story_flag_decl(_key) { return global.__story.decl[$ _key]; }

/// @function story_ctx_set(aid, town)
/// @description Who actor / town scoped flags and trait() refer to. (-1, "") clears it.
function story_ctx_set(_aid, _town) {
    global.__story.ctx_aid = _aid;
    global.__story.ctx_town = _town;
}

/// @function story_ctx_actor()
/// @returns {Real} Actor id of the current context, -1 if none
function story_ctx_actor() { return global.__story.ctx_aid; }

/// @function story_ctx_town()
/// @returns {String}
function story_ctx_town() { return global.__story.ctx_town; }

/// @function story_scope_of(key)
/// @returns {String} The scope a plain key resolves to right now
function story_scope_of(_key) {
    var _S = global.__story;
    var _d = _S.decl[$ _key];
    if (_d == undefined || _d.scope == STORY_GLOBAL) return STORY_GLOBAL;
    if (_d.scope == "actor" && _S.ctx_aid >= 0) return "actor:" + string(_S.ctx_aid);
    if (_d.scope == "town" && _S.ctx_town != "") return "town:" + _S.ctx_town;
    return STORY_GLOBAL;
}

/// Store of a scope; creates it only when `_make`.
function story__store(_scope, _make) {
    var _S = global.__story;
    if (_scope == STORY_GLOBAL) return _S.flags;
    var _s = _S.scopes[$ _scope];
    if (_s == undefined && _make) { _s = {}; _S.scopes[$ _scope] = _s; }
    return _s;
}

/// @function story_flag_get_in(scope, key)
/// @returns {Any} The value, else the declared default, else false
function story_flag_get_in(_scope, _key) {
    var _store = story__store(_scope, false);
    var _v = (_store == undefined) ? undefined : _store[$ _key];
    if (_v != undefined) return _v;
    var _d = global.__story.decl[$ _key];
    return (_d == undefined) ? false : _d.def;
}

/// @function story_flag_raw_in(scope, key)
/// @returns {Any} The stored value or undefined
function story_flag_raw_in(_scope, _key) {
    var _store = story__store(_scope, false);
    return (_store == undefined) ? undefined : _store[$ _key];
}

/// @function story_flag_set_in(scope, key, value)
/// @description value undefined removes the flag. Undeclared keys warn once in DEBUG ("dlg." keys are generated).
function story_flag_set_in(_scope, _key, _v) {
    if (_v != undefined && DEBUG && global.__story.decl[$ _key] == undefined && string_pos("dlg.once.", _key) != 1) {
        log_once("story_undeclared:" + _key, LogLevel.WARN, "story", "flag '" + _key + "' is not declared in data/flags.json");
    }
    var _store = story__store(_scope, _v != undefined);
    if (_store == undefined) return;
    story__set(_store, _key, _key, _v, false, _scope);
}

/// @function story_flag_get(key)
/// @returns {Any} The value, or the declared default / false when unset
function story_flag_get(_key) { return story_flag_get_in(story_scope_of(_key), _key); }

/// @function story_flag_set(key, value)
/// @description value undefined removes the flag.
function story_flag_set(_key, _v) { story_flag_set_in(story_scope_of(_key), _key, _v); }

/// @function story_var_get(key)
/// @returns {Any} The value, or 0 when unset
function story_var_get(_key) {
    var _v = global.__story.vars[$ _key];
    return (_v == undefined) ? 0 : _v;
}

/// @function story_var_set(key, value)
/// @description value undefined removes the variable.
function story_var_set(_key, _v) {
    story__set(global.__story.vars, _key, "var:" + _key, _v, 0, STORY_GLOBAL);
}

/// @function story_flag_raw(key)
/// @returns {Any} The stored value or undefined (undo journals need "was unset")
function story_flag_raw(_key) { return story_flag_raw_in(story_scope_of(_key), _key); }

/// @function story_var_raw(key)
/// @returns {Any}
function story_var_raw(_key) { return global.__story.vars[$ _key]; }

/// @function story_flag_names([scope])
/// @returns {Array<String>} Sorted
function story_flag_names(_scope = STORY_GLOBAL) {
    var _store = story__store(_scope, false);
    if (_store == undefined) return [];
    var _n = variable_struct_get_names(_store);
    array_sort(_n, true);
    return _n;
}

/// @function story_scope_names()
/// @returns {Array<String>} "global" first, then the actor / town scopes that hold flags, sorted
function story_scope_names() {
    var _n = variable_struct_get_names(global.__story.scopes);
    array_sort(_n, true);
    array_insert(_n, 0, STORY_GLOBAL);
    return _n;
}

/// @function story_watch(key, fn)
/// @description Optional watcher: fn(scope, old, new) after every change of this flag key (any scope). Not saved.
function story_watch(_key, _fn) {
    var _w = global.__story.watch;
    if (_w[$ _key] == undefined) _w[$ _key] = [];
    array_push(_w[$ _key], _fn);
}

/// @function story_unwatch(key)
function story_unwatch(_key) {
    if (variable_struct_exists(global.__story.watch, _key)) variable_struct_remove(global.__story.watch, _key);
}

function story__set(_store, _key, _event_key, _v, _unset, _scope) {
    var _old = _store[$ _key];
    if (_v == undefined) {
        if (_old == undefined) return;
        variable_struct_remove(_store, _key);
    } else {
        if (_old != undefined && typeof(_old) == typeof(_v) && _old == _v) return;
        _store[$ _key] = _v;
    }
    var _was = (_old == undefined) ? _unset : _old;
    var _now = (_v == undefined) ? _unset : _v;
    var _w = global.__story.watch[$ _event_key];
    if (_w != undefined) for (var _i = 0; _i < array_length(_w); _i++) _w[_i](_scope, _was, _now);
    var _p = evt_scratch();
    _p.key = _event_key;
    _p[$ "old"] = _was;
    _p[$ "new"] = _now;
    _p.scope = _scope;
    evt_emit("flag_changed", _p);
}

function story__save() {
    var _S = global.__story;
    return { flags: util_struct_copy(_S.flags), vars: util_struct_copy(_S.vars), scopes: util_deep_copy(_S.scopes) };
}

/// v1 (Step 37: flags + vars only) -> v2 (adds actor / town scopes).
function story__migrate(_d, _from, _bufs) {
    var _out = is_struct(_d) ? _d : {};
    if (_from == 1 && !is_struct(_out[$ "scopes"])) _out.scopes = {};
    return _out;
}

function story__load(_d, _bufs) {
    var _S = global.__story;
    _S.flags = (is_struct(_d) && is_struct(_d[$ "flags"])) ? util_struct_copy(_d.flags) : {};
    _S.vars = (is_struct(_d) && is_struct(_d[$ "vars"])) ? util_struct_copy(_d.vars) : {};
    _S.scopes = (is_struct(_d) && is_struct(_d[$ "scopes"])) ? util_deep_copy(_d.scopes) : {};
    _S.ctx_aid = -1;
    _S.ctx_town = "";
}
