// scr_chron (IDE folder Sim) — Step 45 part B: the chronicle stub (a ring of typed entries and its save module
// `chronicle` v1). No UI. TODO(step-49): gossip and the chronicle screen.

/// @function chron_init()
/// @description After clock_init and save_init.
function chron_init() {
    global.__chron = { cap: max(1, floor(data_bal("sim.chronicle_cap", 2000))), ring: [], head: 0, next: 1,
        ev: { entry_id: 0, type: "", town_id: "" } };
    save_register("chronicle", 1, chron__save, chron__load, undefined, 141, ["clock"]);
}

/// @function chron_add(type, region, town, key, args, significance)
/// @description Records something that happened. key + args are the text (T()). The oldest entry leaves a full ring.
/// @returns {Real} The entry id
function chron_add(_type, _region, _town, _key, _args, _significance) {
    var _C = global.__chron;
    var _e = { entry_id: _C.next, at_min: clock_total(), type: _type, region: _region, town: _town, key: _key,
        args: util_deep_copy(_args), sig: _significance };
    _C.next += 1;
    chron__push(_C, _e);
    _C.ev.entry_id = _e.entry_id;
    _C.ev.type = _type;
    _C.ev.town_id = _town;
    evt_emit("chron_entry_added", _C.ev);
    return _e.entry_id;
}

/// @function chron_count()
/// @returns {Real}
function chron_count() { return array_length(global.__chron.ring); }

/// @function chron_get(i)
/// @returns {Struct|Undefined} Entry i, oldest first (shared: read only)
function chron_get(_i) {
    var _C = global.__chron;
    var _n = array_length(_C.ring);
    if (_i < 0 || _i >= _n) return undefined;
    return _C.ring[(_C.head + _i) mod _n];
}

function chron__push(_C, _e) {
    if (array_length(_C.ring) < _C.cap) { array_push(_C.ring, _e); return; }
    _C.ring[_C.head] = _e;
    _C.head = (_C.head + 1) mod _C.cap;
}

function chron__save() {
    var _out = [];
    for (var _i = 0; _i < chron_count(); _i++) array_push(_out, chron_get(_i));
    return { format: 1, next: global.__chron.next, entries: _out };
}

function chron__load(_d, _bufs) {
    var _C = global.__chron;
    _C.ring = [];
    _C.head = 0;
    _C.next = 1;
    if (!is_struct(_d)) return;
    var _list = data_get(_d, "entries", []);
    for (var _i = 0; _i < array_length(_list); _i++) chron__push(_C, _list[_i]);
    _C.next = data_get(_d, "next", array_length(_list) + 1);
}
