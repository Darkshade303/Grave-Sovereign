// scr_chron (IDE folder Sim) — the World Chronicle. Step 45 B made the stub (typed entries, save module `chronicle`); Step 49
// makes it the real thing: bounded storage with eviction that keeps what matters, filtered search, the town notice-board
// query, and the rumours the hero has heard. The screens are in scr_chron_ui. Docs: docs/systems/memory_chronicle.md.
//
// Entry: {entry_id, at_min, type, region, town, key, args, sig (0..1, two decimals), subj [subject ids]}. `key` + `args` are the
// text (T()); it is rendered when read and cached while searching. Appending is O(1); a full chronicle evicts
// `chronicle.evict_fraction` of its entries at once (lowest significance first, oldest first among equals, entries of
// significance >= `chronicle.protect_significance` younger than `chronicle.protect_days` only when nothing else is left).

#macro CHRON_OWNER "chron"

/// @function chron_init()
/// @description After clock_init and save_init.
function chron_init() {
    global.__chron = { cap: max(2, floor(data_bal("chronicle.cap", 2000))), ent: [], next: 1, ver: 0,
        txt: {}, pins: {}, known: [],
        ev: { entry_id: 0, type: "", town_id: "" }, ev_rumour: { rumour_id: "", town_id: "" } };
    save_register("chronicle", 2, chron__save, chron__load, chron__migrate, 141, ["clock"]);
}

/// @function chron_region_tile(tx, ty)
/// @returns {String} Region id of an overworld tile ("" when no world is active)
function chron_region_tile(_tx, _ty) {
    return world_maps_active() ? world_region(world_region_at(_tx, _ty)).id : "";
}

/// @function chron_region_of(town_record)
/// @returns {String}
function chron_region_of(_T) {
    return chron_region_tile(_T.plan.centre[0], _T.plan.centre[1]);
}

/// @function chron_add(type, region, town, key, args, significance, [subjects])
/// @description Records something that happened. Significance 0..1 (a value above 1 is read on the old 1-5 scale and divided
///              by 5). The oldest, least significant entries leave a full chronicle in a batch.
/// @returns {Real} The entry id
function chron_add(_type, _region, _town, _key, _args, _significance, _subjects = undefined) {
    var _C = global.__chron;
    var _sig = (_significance > 1) ? _significance / 5 : _significance;
    var _e = { entry_id: _C.next, at_min: clock_total(), type: _type, region: _region, town: _town, key: _key,
        args: util_deep_copy(_args), sig: round(clamp(_sig, 0, 1) * 100) / 100, subj: (_subjects == undefined) ? [] : util_deep_copy(_subjects) };
    _C.next += 1;
    if (array_length(_C.ent) >= _C.cap) chron__evict(_C);
    array_push(_C.ent, _e);
    _C.ver += 1;
    _C.ev.entry_id = _e.entry_id;
    _C.ev.type = _type;
    _C.ev.town_id = _town;
    evt_emit("chron_entry_added", _C.ev);
    return _e.entry_id;
}

/// @function chron_count()
/// @returns {Real}
function chron_count() { return array_length(global.__chron.ent); }

/// @function chron_version()
/// @returns {Real} Rises with every change (the screens refresh on it)
function chron_version() { return global.__chron.ver; }

/// @function chron_get(i)
/// @returns {Struct|Undefined} Entry i, oldest first (shared: read only)
function chron_get(_i) {
    var _L = global.__chron.ent;
    return (_i >= 0 && _i < array_length(_L)) ? _L[_i] : undefined;
}

/// @function chron_find(entry_id)
/// @returns {Struct|Undefined}
function chron_find(_id) {
    var _L = global.__chron.ent;
    var _lo = 0, _hi = array_length(_L) - 1;                  // ids rise with position
    while (_lo <= _hi) {
        var _mid = (_lo + _hi) div 2;
        var _v = _L[_mid].entry_id;
        if (_v == _id) return _L[_mid];
        if (_v < _id) _lo = _mid + 1; else _hi = _mid - 1;
    }
    return undefined;
}

/// Removes `evict_fraction` of the entries: lowest significance first, then oldest. Protected entries go last.
function chron__evict(_C) {
    var _n = array_length(_C.ent);
    var _drop = max(1, floor(_n * data_bal("chronicle.evict_fraction", 0.1)));
    var _prot_sig = data_bal("chronicle.protect_significance", 0.8);
    var _prot_min = data_bal("chronicle.protect_days", 60) * 1440;
    var _now = clock_total();
    var _rank = array_create(_n, undefined);
    for (var _i = 0; _i < _n; _i++) {
        var _e = _C.ent[_i];
        var _prot = (_e.sig >= _prot_sig && _now - _e.at_min < _prot_min) ? 1 : 0;
        _rank[_i] = { i: _i, p: _prot, s: _e.sig };
    }
    array_sort(_rank, function(_a, _b) {
        if (_a.p != _b.p) return _a.p - _b.p;
        if (_a.s != _b.s) return sign(_a.s - _b.s);
        return _a.i - _b.i;
    });
    var _gone = array_create(_n, false);
    for (var _k = 0; _k < _drop; _k++) _gone[_rank[_k].i] = true;
    var _keep = [];
    for (var _j = 0; _j < _n; _j++) if (!_gone[_j]) array_push(_keep, _C.ent[_j]);
    _C.ent = _keep;
    _C.txt = {};
    _C.ver += 1;
}

// =====================================================================================
// Text and search
// =====================================================================================

/// @function chron_text(entry)
/// @returns {String} The entry's sentence
function chron_text(_e) { return T(_e.key, _e.args); }

function chron__lower(_e) {
    var _C = global.__chron;
    var _k = string(_e.entry_id);
    var _t = _C.txt[$ _k];
    if (_t == undefined) {
        _t = string_lower(chron_text(_e) + " " + T("chron.type." + _e.type));
        _C.txt[$ _k] = _t;
    }
    return _t;
}

/// @function chron_type_label(type)
/// @returns {String}
function chron_type_label(_type) {
    var _k = "chron.type." + _type;
    return data_text_has(_k) ? T(_k) : _type;
}

/// @function chron_query(filter)
/// @description filter {type, region, town, min_sig, from_min, to_min, text} (omitted or "" / 0 / -1 = no filter). The text
///              is matched against the rendered sentence and the type label, case-insensitively.
/// @returns {Array} Matching entries, newest first (shared: read only)
function chron_query(_f) {
    var _C = global.__chron;
    var _out = [];
    var _type = data_get(_f, "type", ""), _reg = data_get(_f, "region", ""), _town = data_get(_f, "town", "");
    var _ms = data_get(_f, "min_sig", 0), _from = data_get(_f, "from_min", -1), _to = data_get(_f, "to_min", -1);
    var _txt = string_lower(data_get(_f, "text", ""));
    for (var _i = array_length(_C.ent) - 1; _i >= 0; _i--) {
        var _e = _C.ent[_i];
        if (_type != "" && _e.type != _type) continue;
        if (_reg != "" && _e.region != _reg) continue;
        if (_town != "" && _e.town != _town) continue;
        if (_e.sig < _ms) continue;
        if (_from >= 0 && _e.at_min < _from) continue;
        if (_to >= 0 && _e.at_min > _to) continue;
        if (_txt != "" && string_pos(_txt, chron__lower(_e)) == 0) continue;
        array_push(_out, _e);
    }
    return _out;
}

/// @function chron_distinct(field)
/// @description The values of `type`, `region` or `town` the chronicle holds now, sorted.
/// @returns {Array}
function chron_distinct(_field) {
    var _C = global.__chron;
    var _seen = {};
    var _out = [];
    for (var _i = 0; _i < array_length(_C.ent); _i++) {
        var _v = _C.ent[_i][$ _field];
        if (_v == "" || _seen[$ _v] == true) continue;
        _seen[$ _v] = true;
        array_push(_out, _v);
    }
    array_sort(_out, true);
    return _out;
}

/// @function chron_news(town_id, [count])
/// @description The notice board: the pinned entries first, then the latest of the town and its region.
/// @returns {Array} Entries, at most `chronicle.board` (shared: read only)
function chron_news(_town, _count = -1) {
    var _C = global.__chron;
    if (_count < 0) _count = floor(data_bal("chronicle.board", 10));
    var _T = town_get(_town);
    var _region = (_T == undefined) ? "" : chron_region_of(_T);
    var _out = [];
    var _pins = _C.pins[$ _town] ?? [];
    for (var _p = 0; _p < array_length(_pins) && array_length(_out) < _count; _p++) {
        var _e = chron_find(_pins[_p]);
        if (_e != undefined) array_push(_out, _e);
    }
    for (var _i = array_length(_C.ent) - 1; _i >= 0 && array_length(_out) < _count; _i--) {
        var _x = _C.ent[_i];
        if (_x.town != _town && (_region == "" || _x.region != _region || _x.sig < 0.5)) continue;
        if (!array_contains(_out, _x)) array_push(_out, _x);
    }
    return _out;
}

/// @function chron_news_pin(town_id, count, now)
/// @description The town crier posts the top `count` entries (by significance) of the last three days for the town; 0 clears.
function chron_news_pin(_town, _n, _now) {
    var _C = global.__chron;
    if (_n <= 0) { variable_struct_remove(_C.pins, _town); return; }
    var _cand = [];
    for (var _i = array_length(_C.ent) - 1; _i >= 0; _i--) {
        var _e = _C.ent[_i];
        if (_now - _e.at_min > 3 * 1440) break;
        if (_e.town == _town) array_push(_cand, _e);
    }
    array_sort(_cand, function(_a, _b) { return (_a.sig != _b.sig) ? sign(_b.sig - _a.sig) : sign(_b.entry_id - _a.entry_id); });
    var _ids = [];
    for (var _k = 0; _k < min(_n, array_length(_cand)); _k++) array_push(_ids, _cand[_k].entry_id);
    _C.pins[$ _town] = _ids;
}

// =====================================================================================
// Rumours the hero has heard (about the hero only)
// =====================================================================================

/// @function rumour_hear(npc_id)
/// @description The person tells the hero the two most weighty things they remember about the hero (bard, crier, a chat).
///              A rumour is kept per (town, type, good or bad); hearing it again refreshes it. Emits rumour_heard.
/// @returns {Real} Rumours heard now
function rumour_hear(_npc) {
    story_grudge_on_rumour(npc_get(_npc));        // Step 55: news of a grudge target
    var _n = npc_get(_npc);
    var _C = mem_container(_npc);
    if (_n == undefined || _C == undefined) return 0;
    var _today = clock_day_index();
    var _list = [];
    for (var _i = 0; _i < array_length(_C.e); _i++) {
        var _e = _C.e[_i];
        if (_e.s != MEM_HERO) continue;
        array_push(_list, { e: _e, w: mem_effective(_e, _C, _today) * _e.c });
    }
    array_sort(_list, function(_a, _b) { return sign(_b.w - _a.w); });
    var _K = global.__chron;
    var _heard = 0;
    for (var _k = 0; _k < min(2, array_length(_list)); _k++) {
        var _e2 = _list[_k].e;
        var _row = mem_type_at(_e2.t);
        var _rid = _n.town + "|" + _row.id + "|" + ((_e2.v >= 0) ? "+" : "-");
        var _r = undefined;
        for (var _j = 0; _j < array_length(_K.known); _j++) if (_K.known[_j].rid == _rid) { _r = _K.known[_j]; break; }
        if (_r == undefined) { _r = { rid: _rid, town: _n.town, t: _row.id, v: 0, g: 0, c: 0, h: 0, ev_day: 0, day: 0, who: "" }; array_push(_K.known, _r); }
        _r.v = _e2.v; _r.g = _e2.g; _r.c = _e2.c; _r.h = _e2.h; _r.ev_day = _e2.d; _r.day = _today; _r.who = _n.name;
        _K.ev_rumour.rumour_id = _rid;
        _K.ev_rumour.town_id = _n.town;
        evt_emit("rumour_heard", _K.ev_rumour);
        _heard += 1;
    }
    if (_heard > 0) _K.ver += 1;
    return _heard;
}

/// @function rumour_list()
/// @description Per town the three most weighty good and the three most weighty bad rumours the hero has heard.
/// @returns {Array} [{town, items: [rumour]}] sorted by town id; rumours {rid, town, t, v, g, c, h, ev_day, day, who}
function rumour_list() {
    var _K = global.__chron;
    var _by = {};
    for (var _i = 0; _i < array_length(_K.known); _i++) {
        var _r = _K.known[_i];
        var _l = _by[$ _r.town];
        if (_l == undefined) { _l = []; _by[$ _r.town] = _l; }
        array_push(_l, _r);
    }
    var _towns = variable_struct_get_names(_by);
    array_sort(_towns, true);
    var _out = [];
    for (var _t = 0; _t < array_length(_towns); _t++) {
        var _l2 = _by[$ _towns[_t]];
        array_sort(_l2, function(_a, _b) { return sign(_b.g * _b.c - _a.g * _a.c); });
        var _pos = 0, _neg = 0, _items = [];
        for (var _k = 0; _k < array_length(_l2); _k++) {
            if (_l2[_k].v >= 0 && _pos < 3) { array_push(_items, _l2[_k]); _pos += 1; }
            else if (_l2[_k].v < 0 && _neg < 3) { array_push(_items, _l2[_k]); _neg += 1; }
        }
        array_push(_out, { town: _towns[_t], items: _items });
    }
    return _out;
}

/// @function rumour_text(rumour)
/// @returns {String}
function rumour_text(_r) {
    var _row = mem_type(_r.t);
    return (_row == undefined) ? _r.t : T(_row.rumour_key, { who: hero_display_name() });
}

/// @function hero_display_name()
/// @returns {String} The hero's name, "the stranger" before one exists
function hero_display_name() {
    var _n = variable_global_exists("__pc") && global.__pc != undefined ? global.__pc.name : "";
    return (_n == "") ? T("mem.hero") : _n;
}

/// @function rumour_count()
/// @returns {Real}
function rumour_count() { return array_length(global.__chron.known); }

// =====================================================================================
// Save (module `chronicle` v2: entries as arrays; the search cache and the board pins are not saved)
// =====================================================================================

function chron__save() {
    var _C = global.__chron;
    var _out = array_create(array_length(_C.ent), 0);
    for (var _i = 0; _i < array_length(_C.ent); _i++) {
        var _e = _C.ent[_i];
        _out[_i] = [_e.entry_id, _e.at_min, _e.type, _e.region, _e.town, _e.key, _e.args, _e.sig, _e.subj];
    }
    var _kn = array_create(array_length(_C.known), 0);
    for (var _k = 0; _k < array_length(_C.known); _k++) {
        var _r = _C.known[_k];
        _kn[_k] = [_r.rid, _r.town, _r.t, _r.v, _r.g, _r.c, _r.h, _r.ev_day, _r.day, _r.who];
    }
    return { format: 2, next: _C.next, entries: _out, known: _kn };
}

/// Version 1 -> 2: entries were structs with significance 1-5 (and no subjects).
function chron__migrate(_data, _from, _bufs) {
    if (_from != 1 || !is_struct(_data)) return _data;
    var _list = data_get(_data, "entries", []);
    var _out = array_create(array_length(_list), 0);
    for (var _i = 0; _i < array_length(_list); _i++) {
        var _e = _list[_i];
        var _sig = data_get(_e, "sig", 1);
        if (_sig > 1) _sig = _sig / 5;
        _out[_i] = [_e.entry_id, _e.at_min, _e.type, data_get(_e, "region", ""), data_get(_e, "town", ""), _e.key, data_get(_e, "args", []), round(clamp(_sig, 0, 1) * 100) / 100, []];
    }
    return { format: 2, next: data_get(_data, "next", array_length(_list) + 1), entries: _out, known: [] };
}

function chron__load(_d, _bufs) {
    var _C = global.__chron;
    _C.ent = [];
    _C.next = 1;
    _C.txt = {};
    _C.pins = {};
    _C.known = [];
    _C.ver += 1;
    if (!is_struct(_d)) return;
    var _list = data_get(_d, "entries", []);
    for (var _i = 0; _i < array_length(_list); _i++) {
        var _a = _list[_i];
        array_push(_C.ent, { entry_id: _a[0], at_min: _a[1], type: _a[2], region: _a[3], town: _a[4], key: _a[5], args: _a[6], sig: _a[7], subj: _a[8] });
    }
    while (array_length(_C.ent) > _C.cap) array_delete(_C.ent, 0, 1);        // a smaller cap than the save was made with
    _C.next = data_get(_d, "next", array_length(_list) + 1);
    var _kn = data_get(_d, "known", []);
    for (var _k = 0; _k < array_length(_kn); _k++) {
        var _r = _kn[_k];
        array_push(_C.known, { rid: _r[0], town: _r[1], t: _r[2], v: _r[3], g: _r[4], c: _r[5], h: _r[6], ev_day: _r[7], day: _r[8], who: _r[9] });
    }
}
