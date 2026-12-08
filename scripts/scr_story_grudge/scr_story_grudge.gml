// scr_story_grudge (IDE folder Story) — Step 40: the Grudge List stub (prefix story_grudge_). Seed rows come from
// data/grudges.json; an entry is added when the story wrongs the hero. Save module `grudge` v1 (ids, status and
// damage_dealt; a missing damage_dealt is 0).
// TODO(step-55): Journal tab, rumours, rewards.

/// @function story_grudge_init()
/// @description Boot, after save_init and data_init.
function story_grudge_init() {
    global.__grudge = { defs: {}, ids: [], list: [] };
    var _G = global.__grudge;
    var _doc = data_load_json("data/grudges.json");
    var _rows = is_struct(_doc) ? data_get(_doc, "rows", []) : [];
    for (var _i = 0; _i < array_length(_rows); _i++) {
        var _r = _rows[_i];
        var _id = data_get(_r, "id", "");
        if (_id == "") { log_error("grudge", "data/grudges.json :: " + string(_i) + " :: id :: missing"); continue; }
        _G.defs[$ _id] = _r;
        array_push(_G.ids, _id);
    }
    save_register("grudge", 1, story_grudge__save, story_grudge__load, undefined, 410, []);
}

/// @function story_grudge_add(id)
/// @description Adds the seed entry once (adding it again changes nothing).
/// @returns {Bool} False for an unknown id
function story_grudge_add(_id) {
    var _G = global.__grudge;
    var _d = _G.defs[$ _id];
    if (_d == undefined) { log_warn("grudge", "unknown grudge '" + string(_id) + "'"); return false; }
    if (story_grudge_get(_id) != undefined) return true;
    array_push(_G.list, story_grudge__entry(_id, _d, data_get(_d, "status", "alive")));
    var _p = evt_scratch();
    _p[$ "id"] = _id;
    evt_emit("grudge_added", _p);
    return true;
}

/// A GrudgeEntry from its definition row.
function story_grudge__entry(_id, _d, _status) {
    var _e = {
        name: data_get(_d, "name_key", ""), role: data_get(_d, "role_key", ""), reason: data_get(_d, "reason_key", ""),
        status: _status, location_hint: data_get(_d, "location_hint_key", ""), reward_hint: data_get(_d, "reward_hint_key", ""),
        source_step: data_get(_d, "source_step", 0), damage_dealt: 0
    };
    _e[$ "id"] = _id;
    return _e;
}

/// @function story_grudge_get(id)
/// @returns {Struct|Undefined} GrudgeEntry
function story_grudge_get(_id) {
    var _l = global.__grudge.list;
    for (var _i = 0; _i < array_length(_l); _i++) if (_l[_i][$ "id"] == _id) return _l[_i];
    return undefined;
}

/// @function story_grudge_list()
/// @returns {Array<Struct>} In the order they were added (read only)
function story_grudge_list() { return global.__grudge.list; }

/// @function story_grudge_set_status(id, status)
/// @param {String} _status alive | dead | exiled
/// @returns {Bool}
function story_grudge_set_status(_id, _status) {
    var _e = story_grudge_get(_id);
    if (_e == undefined || !array_contains(["alive", "dead", "exiled"], _status)) return false;
    _e.status = _status;
    return true;
}

/// @function story_grudge_damage(id, hp)
/// @description Step 41: counts the health this person took from the hero.
function story_grudge_damage(_id, _hp) {
    var _e = story_grudge_get(_id);
    if (_e != undefined) _e.damage_dealt += max(0, _hp);
}

/// @function story_grudge_clear()
/// @description Replays and tests.
function story_grudge_clear() { global.__grudge.list = []; }

function story_grudge__save() {
    var _out = [];
    var _l = global.__grudge.list;
    for (var _i = 0; _i < array_length(_l); _i++) {
        var _r = { status: _l[_i].status, damage_dealt: _l[_i].damage_dealt };
        _r[$ "id"] = _l[_i][$ "id"];
        array_push(_out, _r);
    }
    return { entries: _out };
}

/// An unknown id (removed content) is dropped.
function story_grudge__load(_d, _bufs) {
    var _G = global.__grudge;
    _G.list = [];
    var _l = is_struct(_d) ? data_get(_d, "entries", []) : [];
    for (var _i = 0; _i < array_length(_l); _i++) {
        var _id = data_get(_l[_i], "id", "");
        var _def = _G.defs[$ _id];
        if (_def == undefined) continue;
        var _e = story_grudge__entry(_id, _def, data_get(_l[_i], "status", "alive"));
        _e.damage_dealt = data_get(_l[_i], "damage_dealt", 0);
        array_push(_G.list, _e);
    }
}
