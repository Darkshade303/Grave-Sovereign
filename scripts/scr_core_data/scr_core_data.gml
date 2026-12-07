// scr_core_data (IDE folder Data) — JSON loading, content type registry with validation, balance.json tunables.
// Owner: Step 02. Dependency rule: may call util_, log_, assert_ only (never rng_, evt_, sched_).
//
// Paths: every runtime read goes through data_path(rel) = working_directory + rel. The IDE copies the project's
// datafiles/ folder into working_directory on every run; an exported build ships the files next to the exe.
// A shipped build never reads the project folder. rel is relative to datafiles/, e.g. "data/balance.json".
//
// Content file format (docs/schemas/_TEMPLATE.md):  {"schema": 1, "rows": [{"id": "snake_case", ...}, ...]}
// Error lines:  file :: id :: field :: message   (bad rows are skipped; never fatal)

#macro DATA_BALANCE_FILE "data/balance.json"

/// @function data_init()
function data_init() {
    global.__data = {
        types: {},            // name -> type record
        type_names: [],       // registration order
        balance: {},          // parsed balance.json (minus "schema")
        balance_ok: false,
        generation: 0         // Step 18: bumped by every balance / type (re)load (consumers detect `reload data`)
    };
}

/// @function data_generation()
/// @description Step 18: a counter bumped by every balance.json load and every type (re)load. Systems that cache
///              derived tables compare it once per frame and rebuild when it changed.
/// @returns {Real}
function data_generation() {
    return global.__data.generation;
}

/// @function data_path(rel)
/// @returns {String} Absolute runtime path of a file under datafiles/
function data_path(_rel) {
    return working_directory + _rel;
}

/// @function data_read_text(rel)
/// @description Reads a UTF-8 text file (a leading UTF-8 BOM is stripped). Logs and returns undefined on failure.
/// @returns {String|Undefined}
function data_read_text(_rel) {
    var _path = data_path(_rel);
    if (!file_exists(_path)) {
        log_error("data", _rel + " :: - :: - :: file not found (" + _path + ")");
        return undefined;
    }
    var _buf = -1;
    var _text = undefined;
    try {
        _buf = buffer_load(_path);
        if (_buf < 0) throw ("buffer_load failed");
        var _size = buffer_get_size(_buf);
        dev_count_create(DevRes.BUFFER, _size);
        if (_size == 0) throw ("file is empty");
        if (_size >= 3
            && buffer_peek(_buf, 0, buffer_u8) == 0xEF
            && buffer_peek(_buf, 1, buffer_u8) == 0xBB
            && buffer_peek(_buf, 2, buffer_u8) == 0xBF) {
            buffer_seek(_buf, buffer_seek_start, 3);
        }
        _text = buffer_read(_buf, buffer_string);
    } catch (_ex) {
        log_error("data", _rel + " :: - :: - :: cannot read: " + log_exception_text(_ex));
        _text = undefined;
    }
    if (_buf >= 0 && buffer_exists(_buf)) {
        dev_count_destroy(DevRes.BUFFER, buffer_get_size(_buf));
        buffer_delete(_buf);
    }
    return _text;
}

/// @function data_load_json(rel)
/// @description Reads and parses a JSON file inside try/catch. Logs file name + reason on failure.
/// @returns {Any} Parsed value, or undefined on failure
function data_load_json(_rel) {
    var _text = data_read_text(_rel);
    if (_text == undefined) return undefined;
    try {
        return json_parse(_text);
    } catch (_ex) {
        log_error("data", _rel + " :: - :: - :: invalid JSON: " + log_exception_text(_ex));
    }
    return undefined;
}

// =====================================================================================
// Safe getters
// =====================================================================================

/// @function data_get(struct, key, default)
/// @description Safe field read: returns default if struct is not a struct or the key is missing/undefined.
/// @returns {Any}
function data_get(_s, _key, _default) {
    if (!is_struct(_s)) return _default;
    var _v = _s[$ _key];
    return (_v == undefined) ? _default : _v;
}

/// @function data_type_name(v)
/// @returns {String} "number", "string", "bool", "array", "struct", "null" or typeof(v) — JSON-oriented type names
function data_type_name(_v) {
    if (is_bool(_v)) return "bool";
    if (is_real(_v) || is_int64(_v) || is_int32(_v)) return "number";
    if (is_string(_v)) return "string";
    if (is_array(_v)) return "array";
    if (is_struct(_v)) return "struct";
    if (is_undefined(_v)) return "null";
    return typeof(_v);
}

/// @function data_err(field, msg)
/// @returns {Struct} Validator error {field, message}
function data_err(_field, _msg) {
    return { field: _field, message: _msg };
}

/// @function data_check(row, field, type, required, errs)
/// @description Validator helper. Appends a data_err to errs if the field is missing (and required) or has the
///              wrong type. type: "number", "string", "bool", "array", "struct", "id" (string matching the id rule).
/// @returns {Bool} True if the field is present and valid
function data_check(_row, _field, _type, _required, _errs) {
    var _v = _row[$ _field];
    if (_v == undefined) {
        if (_required) array_push(_errs, data_err(_field, "missing required field"));
        return false;
    }
    var _got = data_type_name(_v);
    if (_type == "id") {
        if (_got != "string" || !util_str_is_id(_v)) {
            array_push(_errs, data_err(_field, "expected id matching ^[a-z][a-z0-9_]*$, got " + _got));
            return false;
        }
        return true;
    }
    if (_type == "bool" && _got == "number" && (_v == 0 || _v == 1)) return true;   // tolerate 0/1
    if (_got != _type) {
        array_push(_errs, data_err(_field, "expected " + _type + ", got " + _got));
        return false;
    }
    return true;
}

// =====================================================================================
// Row files
// =====================================================================================

/// @function data_load_rows(rel, validator)
/// @description Pure loader (does not register anything): parses {"schema", "rows"}, checks ids (rule + unique;
///              first occurrence wins), runs validator(row) -> array of data_err (or undefined), logs every defect
///              as "file :: id :: field :: message" and skips bad rows.
/// @param {String} _rel File under datafiles/, e.g. "data/items.json"
/// @param {Function} _validator Optional
/// @returns {Struct} {ok, by_id, ids, errors (array of strings), schema}
function data_load_rows(_rel, _validator = undefined) {
    var _res = { ok: false, by_id: {}, ids: [], errors: [], schema: 0 };
    var _doc = data_load_json(_rel);
    if (_doc == undefined) {
        array_push(_res.errors, _rel + " :: - :: - :: unreadable");
        return _res;
    }
    if (!is_struct(_doc) || !is_array(_doc[$ "rows"])) {
        var _m0 = _rel + " :: - :: rows :: root must be {\"schema\": n, \"rows\": [...]}";
        array_push(_res.errors, _m0);
        log_error("data", _m0);
        return _res;
    }
    _res.schema = data_get(_doc, "schema", 0);
    if (!is_numeric(_res.schema)) _res.schema = 0;
    var _rows = _doc.rows;
    var _n = array_length(_rows);
    for (var _i = 0; _i < _n; _i++) {
        var _row = _rows[_i];
        var _label = "#" + string(_i);
        if (!is_struct(_row)) {
            data__row_error(_res, _rel, _label, "-", "row is not an object");
            continue;
        }
        var _id = _row[$ "id"];
        if (_id == undefined) {
            data__row_error(_res, _rel, _label, "id", "missing id");
            continue;
        }
        if (!is_string(_id) || !util_str_is_id(_id)) {
            data__row_error(_res, _rel, string(_id), "id", "id must match ^[a-z][a-z0-9_]*$");
            continue;
        }
        if (variable_struct_exists(_res.by_id, _id)) {
            data__row_error(_res, _rel, _id, "id", "duplicate id (row " + _label + " skipped, first one kept)");
            continue;
        }
        var _bad = false;
        if (_validator != undefined) {
            var _errs = [];
            var _ret = undefined;
            try {
                _ret = _validator(_row, _errs);
            } catch (_ex) {
                array_push(_errs, data_err("-", "validator threw: " + log_exception_text(_ex)));
            }
            if (is_array(_ret) && _ret != _errs) {
                var _rn = array_length(_ret);
                for (var _r = 0; _r < _rn; _r++) array_push(_errs, _ret[_r]);
            }
            var _en = array_length(_errs);
            for (var _e = 0; _e < _en; _e++) {
                var _er = _errs[_e];
                data__row_error(_res, _rel, _id, string(data_get(_er, "field", "-")), string(data_get(_er, "message", "invalid")));
            }
            _bad = (_en > 0);
        }
        if (_bad) continue;
        _res.by_id[$ _id] = _row;
        array_push(_res.ids, _id);
    }
    _res.ok = true;
    return _res;
}

/// Records and logs one row defect.
function data__row_error(_res, _rel, _id, _field, _msg) {
    var _line = _rel + " :: " + _id + " :: " + _field + " :: " + _msg;
    array_push(_res.errors, _line);
    log_error("data", _line);
}

/// @function data_register_type(name, file, validator)
/// @description Registers a content type and loads it now. validator(row, errs) may push data_err structs into
///              errs and/or return an array of them.
/// @param {String} _name Type name, plural snake_case (e.g. "items")
/// @param {String|Array<String>} _file File(s) under datafiles/, e.g. "data/items.json"; several load as one type (Step 33)
/// @param {Function} _validator Optional
/// @returns {Real} Rows loaded
function data_register_type(_name, _file, _validator = undefined) {
    var _D = global.__data;
    if (!variable_struct_exists(_D.types, _name)) array_push(_D.type_names, _name);
    _D.types[$ _name] = { name: _name, file: _file, validator: _validator, by_id: {}, ids: [], error_count: 0, loaded: false };
    return data_reload(_name);
}

/// @function data_unregister_type(name)
/// @description Removes a registered type (selftests clean up with this).
/// @returns {Bool}
function data_unregister_type(_name) {
    var _D = global.__data;
    if (!variable_struct_exists(_D.types, _name)) return false;
    variable_struct_remove(_D.types, _name);
    for (var _i = array_length(_D.type_names) - 1; _i >= 0; _i--) {
        if (_D.type_names[_i] == _name) array_delete(_D.type_names, _i, 1);
    }
    return true;
}

/// @function data_reload(name)
/// @description (Re)loads one type from disk. Consumers must re-fetch rows by id after a reload.
/// @returns {Real} Rows loaded (-1 if the type is unknown)
function data_reload(_name) {
    var _t = global.__data.types[$ _name];
    if (_t == undefined) {
        log_warn("data", "data_reload: unknown type '" + string(_name) + "'");
        return -1;
    }
    var _files = is_array(_t.file) ? _t.file : [_t.file];
    var _res = data_load_rows(_files[0], _t.validator);
    for (var _f = 1; _f < array_length(_files); _f++) {
        var _more = data_load_rows(_files[_f], _t.validator);
        for (var _i = 0; _i < array_length(_more.ids); _i++) {
            var _id = _more.ids[_i];
            if (variable_struct_exists(_res.by_id, _id)) { data__row_error(_res, _files[_f], _id, "id", "duplicate id across files (first one kept)"); continue; }
            _res.by_id[$ _id] = _more.by_id[$ _id];
            array_push(_res.ids, _id);
        }
        for (var _e = 0; _e < array_length(_more.errors); _e++) array_push(_res.errors, _more.errors[_e]);
        _res.ok = _res.ok && _more.ok;
    }
    global.__data.generation += 1;
    _t.by_id = _res.by_id;
    _t.ids = _res.ids;
    _t.error_count = array_length(_res.errors);
    _t.loaded = _res.ok;
    log_info("data", _name + ": " + string(array_length(_t.ids)) + " rows from " + string(_t.file)
        + (_t.error_count > 0 ? (" (" + string(_t.error_count) + " errors)") : ""));
    return array_length(_t.ids);
}

/// @function data_reload_all()
/// @description Dev hot-reload: balance.json and every registered type. (Text reload: data_text_init.)
/// @returns {Real} Total rows loaded
function data_reload_all() {
    data_balance_load();
    var _D = global.__data;
    var _total = 0;
    var _n = array_length(_D.type_names);
    for (var _i = 0; _i < _n; _i++) _total += max(0, data_reload(_D.type_names[_i]));
    return _total;
}

/// @function data_row(type, id)
/// @returns {Struct|Undefined} Row struct (shared: treat as read-only), or undefined
function data_row(_type, _id) {
    var _t = global.__data.types[$ _type];
    if (_t == undefined) return undefined;
    return _t.by_id[$ _id];
}

/// @function data_has(type, id)
/// @returns {Bool}
function data_has(_type, _id) {
    return data_row(_type, _id) != undefined;
}

/// @function data_ids(type)
/// @returns {Array<String>} Ids in file order (shared: do NOT modify; copy if you need to sort/shuffle)
function data_ids(_type) {
    var _t = global.__data.types[$ _type];
    if (_t == undefined) return [];
    return _t.ids;
}

/// @function data_count(type)
/// @returns {Real}
function data_count(_type) {
    var _t = global.__data.types[$ _type];
    if (_t == undefined) return 0;
    return array_length(_t.ids);
}

// =====================================================================================
// balance.json — nested tunables, dotted-path getter. Hot paths read once and cache the value.
// =====================================================================================

/// @function data_balance_load()
/// @returns {Bool} True if balance.json loaded (otherwise every data_bal call returns its default)
function data_balance_load() {
    var _D = global.__data;
    _D.generation += 1;
    var _doc = data_load_json(DATA_BALANCE_FILE);
    if (!is_struct(_doc)) {
        log_error("data", DATA_BALANCE_FILE + " :: - :: - :: missing or not an object - defaults in use");
        _D.balance = {};
        _D.balance_ok = false;
        return false;
    }
    _D.balance = _doc;
    _D.balance_ok = true;
    log_info("data", "balance loaded from " + DATA_BALANCE_FILE);
    return true;
}

/// @function data_bal(path, default)
/// @description Dotted-path getter, e.g. data_bal("core.sched.budget_ms", 1.5). Returns default when the path is
///              missing or the value's type differs from the default's (numbers vs strings etc.). Allocates (string
///              split): call at init or on reload, never per frame.
/// @returns {Any}
function data_bal(_path, _default) {
    var _parts = string_split(_path, ".");
    var _cur = global.__data.balance;
    var _n = array_length(_parts);
    for (var _i = 0; _i < _n; _i++) {
        if (!is_struct(_cur)) { _cur = undefined; break; }
        _cur = _cur[$ _parts[_i]];
        if (_cur == undefined) break;
    }
    if (_cur == undefined) {
        log_once("bal_missing:" + _path, LogLevel.DBG, "data", "balance '" + _path + "' missing - default " + string(_default));
        return _default;
    }
    if (_default != undefined && data_type_name(_cur) != data_type_name(_default)) {
        log_once("bal_type:" + _path, LogLevel.WARN, "data", "balance '" + _path + "' has type " + data_type_name(_cur)
            + ", expected " + data_type_name(_default) + " - default used");
        return _default;
    }
    return _cur;
}

/// @function data_balance_ok()
/// @returns {Bool}
function data_balance_ok() {
    return global.__data.balance_ok;
}
