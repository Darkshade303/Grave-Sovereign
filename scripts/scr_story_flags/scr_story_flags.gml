// scr_story_flags (IDE folder Story) — Step 37: the global flag / script-variable store (prefix story_) and save module
// `flags` v1 (it replaces Step 06's empty stub). Values are bool, number or string. An unset flag reads false, an unset
// variable 0. Step 38 adds actor / town scopes without changing these signatures.
// Event: flag_changed {key, old, new} (variables report key "var:<name>").

/// @function story_init()
/// @description Boot, after save_init (replaces the `flags` stub module).
function story_init() {
    global.__story = { flags: {}, vars: {} };
    save_register("flags", 1, story__save, story__load, undefined, 20);
}

/// @function story_flag_get(key)
/// @returns {Any} The value, or false when unset
function story_flag_get(_key) {
    var _v = global.__story.flags[$ _key];
    return (_v == undefined) ? false : _v;
}

/// @function story_flag_set(key, value)
/// @description value undefined removes the flag.
function story_flag_set(_key, _v) {
    story__set(global.__story.flags, _key, _key, _v, false);
}

/// @function story_var_get(key)
/// @returns {Any} The value, or 0 when unset
function story_var_get(_key) {
    var _v = global.__story.vars[$ _key];
    return (_v == undefined) ? 0 : _v;
}

/// @function story_var_set(key, value)
/// @description value undefined removes the variable.
function story_var_set(_key, _v) {
    story__set(global.__story.vars, _key, "var:" + _key, _v, 0);
}

/// @function story_flag_raw(key)
/// @returns {Any} The stored value or undefined (undo journals need "was unset")
function story_flag_raw(_key) { return global.__story.flags[$ _key]; }

/// @function story_var_raw(key)
/// @returns {Any}
function story_var_raw(_key) { return global.__story.vars[$ _key]; }

/// @function story_flag_names()
/// @returns {Array<String>} Sorted
function story_flag_names() {
    var _n = variable_struct_get_names(global.__story.flags);
    array_sort(_n, true);
    return _n;
}

function story__set(_store, _key, _event_key, _v, _unset) {
    var _old = _store[$ _key];
    if (_v == undefined) {
        if (_old == undefined) return;
        variable_struct_remove(_store, _key);
    } else {
        if (_old != undefined && typeof(_old) == typeof(_v) && _old == _v) return;
        _store[$ _key] = _v;
    }
    var _p = evt_scratch();
    _p.key = _event_key;
    _p[$ "old"] = (_old == undefined) ? _unset : _old;
    _p[$ "new"] = (_v == undefined) ? _unset : _v;
    evt_emit("flag_changed", _p);
}

function story__save() {
    return { flags: util_struct_copy(global.__story.flags), vars: util_struct_copy(global.__story.vars) };
}

function story__load(_d, _bufs) {
    var _S = global.__story;
    _S.flags = (is_struct(_d) && is_struct(_d[$ "flags"])) ? util_struct_copy(_d.flags) : {};
    _S.vars = (is_struct(_d) && is_struct(_d[$ "vars"])) ? util_struct_copy(_d.vars) : {};
}
