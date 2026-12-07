// scr_world_markers (IDE folder World) — Step 37: named places for scripts. datafiles/data/markers.json is keyed by map
// id: {"schema": 1, "maps": {"overworld": [{"id", "x", "y", "facing", "tags": []}]}} in tile coordinates.
// Docs: docs/schemas/cutscene_script.md (§ markers).

#macro WMARK_FILE "data/markers.json"

/// @function world_markers_init()
function world_markers_init() {
    global.__wmark = { maps: {}, count: 0, errors: 0 };
    world_markers_load();
}

/// @function world_markers_load()
/// @description (Re)reads markers.json. A bad row is logged "file :: map/id :: message" and skipped.
function world_markers_load() {
    var _M = global.__wmark;
    var _doc = data_load_json(WMARK_FILE);
    if (!is_struct(_doc) || !is_struct(_doc[$ "maps"])) {
        log_error("markers", WMARK_FILE + " :: - :: expected {\"maps\": {...}}");
        _M.errors += 1;
        return;
    }
    var _maps = {};
    var _count = 0;
    var _names = variable_struct_get_names(_doc.maps);
    for (var _m = 0; _m < array_length(_names); _m++) {
        var _map = _names[_m];
        var _list = _doc.maps[$ _map];
        var _out = {};
        for (var _i = 0; is_array(_list) && _i < array_length(_list); _i++) {
            var _r = _list[_i];
            var _id = is_struct(_r) ? _r[$ "id"] : undefined;
            if (!is_string(_id) || !is_numeric(_r[$ "x"]) || !is_numeric(_r[$ "y"]) || _out[$ _id] != undefined) {
                log_error("markers", WMARK_FILE + " :: " + _map + "/" + string(_i) + " :: needs a unique id, x and y");
                _M.errors += 1;
                continue;
            }
            _out[$ _id] = { x: _r.x, y: _r.y, facing: data_get(_r, "facing", "down"), tags: data_get(_r, "tags", []) };
            _count += 1;
        }
        _maps[$ _map] = _out;
    }
    _M.maps = _maps;
    _M.count = _count;
}

/// @function world_marker(map_id, marker_id)
/// @returns {Struct|Undefined} {x, y (tiles), facing, tags}
function world_marker(_map, _id) {
    var _m = global.__wmark.maps[$ _map];
    return is_struct(_m) ? _m[$ _id] : undefined;
}

/// @function world_marker_ids(map_id)
/// @returns {Array<String>} Sorted
function world_marker_ids(_map) {
    var _m = global.__wmark.maps[$ _map];
    if (!is_struct(_m)) return [];
    var _n = variable_struct_get_names(_m);
    array_sort(_n, true);
    return _n;
}
