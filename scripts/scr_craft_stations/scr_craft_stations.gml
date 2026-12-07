/// scr_craft_stations (IDE folder Items) — Step 34 station records, the timed queue, output trays and the save module
/// `craft`. Jobs hold game-clock timestamps; nothing runs per frame. A scheduler timer announces a finished job.
/// World sprites and interaction: scr_craft_world; the screen: scr_ui_craft. Docs: docs/systems/crafting.md.

function craft__state_new() {
    return { known: {}, stations: [], next_sid: 1 };
}

/// Game minutes now (selftests set global.__craft.test_now).
function craft__now() {
    return global.__craft.test_now ?? clock_total();
}

/// @function craft_station_add(type, tier, map_id, px, py, [expires], [key])
/// @param {Real} [_expires] Game minute the station disappears (0 = never; campfires)
/// @param {String} [_key] Stable id: "p:<n>" placed (default), "d:<id>" from data, "b:<uid>:<cell>" building furniture
/// @returns {Struct|Undefined} The record {sid, key, type, tier, map_id, px, py, expires, queue, tray}
function craft_station_add(_type, _tier, _map, _px, _py, _expires = 0, _key = "") {
    var _row = data_row("stations", _type);
    if (_row == undefined) return undefined;
    var _S = global.__craft.S;
    var _st = { sid: _S.next_sid, key: (_key == "") ? "p:" + string(_S.next_sid) : _key, type: _type, tier: clamp(floor(_tier), 1, 3), map_id: _map, px: _px, py: _py,
        expires: _expires, queue: [], tray: new Container("station:" + string(_S.next_sid), "station", _row.tray) };
    _S.next_sid += 1;
    array_push(_S.stations, _st);
    return _st;
}

/// @function craft_stations()
/// @returns {Array<Struct>} Every station record (shared: do not modify)
function craft_stations() { return global.__craft.S.stations; }

/// @function craft_station_find(key)
/// @returns {Struct|Undefined}
function craft_station_find(_key) {
    var _a = global.__craft.S.stations;
    for (var _i = 0; _i < array_length(_a); _i++) if (_a[_i].key == _key) return _a[_i];
    return undefined;
}

/// @function craft_station_ensure(key, type, tier, map_id, px, py)
/// @description The fixed station with this key, created on first sight.
/// @returns {Struct|Undefined}
function craft_station_ensure(_key, _type, _tier, _map, _px, _py) {
    return craft_station_find(_key) ?? craft_station_add(_type, _tier, _map, _px, _py, 0, _key);
}

/// @function craft_station_remove(key)
function craft_station_remove(_key) {
    var _a = global.__craft.S.stations;
    for (var _i = array_length(_a) - 1; _i >= 0; _i--) if (_a[_i].key == _key) array_delete(_a, _i, 1);
}

/// @function craft_station_is_fixture(station)
/// @returns {Bool} True for a station that is a piece of building furniture (the map draws it)
function craft_station_is_fixture(_st) { return string_char_at(_st.key, 1) == "b"; }

/// @function craft_station_get(sid)
/// @returns {Struct|Undefined}
function craft_station_get(_sid) {
    var _a = global.__craft.S.stations;
    for (var _i = 0; _i < array_length(_a); _i++) if (_a[_i].sid == _sid) return _a[_i];
    return undefined;
}

/// @function craft_station_count()
/// @returns {Real}
function craft_station_count() { return array_length(global.__craft.S.stations); }

/// @function craft_station_nearest([type], [reach])
/// @description The closest station on the hero's map within reach (default balance craft.reach_px). Type "" = any.
/// @returns {Struct|Undefined}
function craft_station_nearest(_type = "", _reach = -1) {
    var _h = equip_hero();
    if (_h == undefined) return undefined;
    if (_reach < 0) _reach = data_bal("craft.reach_px", 48);
    var _a = global.__craft.S.stations;
    var _best = undefined, _bd = _reach;
    for (var _i = 0; _i < array_length(_a); _i++) {
        var _st = _a[_i];
        if (_st.map_id != _h.map_id || (_type != "" && _st.type != _type)) continue;
        var _d = point_distance(_h.pos_x, _h.pos_y, _st.px, _st.py);
        if (_d <= _bd) { _bd = _d; _best = _st; }
    }
    return _best;
}

/// @function craft_station_speed(station)
/// @returns {Real}
function craft_station_speed(_st) {
    var _row = data_row("stations", _st.type);
    return (_row == undefined) ? 1 : max(0.1, _row.tiers[clamp(_st.tier, 1, 3) - 1]);
}

/// @function craft_job_finish(job)
/// @returns {Real} Game minute the last unit of the job is done
function craft_job_finish(_j) {
    return _j.start + (_j.done + array_length(_j.units)) * _j.unit_min;
}

/// @function craft_job_progress(job)
/// @returns {Real} 0..1 over the whole job
function craft_job_progress(_j) {
    var _len = craft_job_finish(_j) - _j.start;
    return (_len <= 0) ? 1 : clamp((craft__now() - _j.start) / _len, 0, 1);
}

/// When a new job at the end of the queue starts.
function craft__queue_end(_st) {
    var _n = array_length(_st.queue);
    return (_n == 0) ? craft__now() : max(craft__now(), craft_job_finish(_st.queue[_n - 1]));
}

/// Arms the "finished" notification of a job (not in selftests, which drive the time themselves).
function craft__arm(_st, _j) {
    if (global.__craft.test_now != undefined) return;
    sched_after(SchedClock.GAME, max(0, ceil(craft_job_finish(_j) - craft__now())), "craft.job_done", [_st.key], CRAFT_OWNER);
}

function craft__queue_full(_st) {
    var _row = data_row("stations", _st.type);
    return _row == undefined || array_length(_st.queue) >= _row.queue;
}

function craft__push(_st, _job) {
    array_push(_st.queue, _job);
    craft__arm(_st, _job);
}

/// @function craft_queue(station, recipe_id, n, [choices])
/// @description Takes the inputs now and queues n units.
/// @returns {String} "" | unknown | station | skill | inputs | queue_full
function craft_queue(_st, _id, _n, _choices = []) {
    _n = clamp(floor(_n), 1, data_bal("craft.bulk_max", 99));
    var _why = craft_check(_id, _st, _n, _choices);
    if (_why != "") return _why;
    craft_sync(_st);
    var _r = craft_recipe(_id);
    var _sk = craft__skill(_r);
    var _level = (_sk == undefined) ? 0 : stats_skill_level(_sk.id);
    // more of the same thing joins the last job, so single crafts do not fill the queue
    var _count = array_length(_st.queue);
    var _last = (_count > 0) ? _st.queue[_count - 1] : undefined;
    var _join = _last != undefined && _last.kind == "craft" && _last.recipe == _id && _last.skill == _level
        && craft_job_finish(_last) > craft__now();
    if (!_join && craft__queue_full(_st)) return "queue_full";
    var _start = craft__queue_end(_st);
    var _units = craft__consume(craft_plan(_id, _n, _choices));
    if (_join) {
        for (var _u = 0; _u < array_length(_units); _u++) array_push(_last.units, _units[_u]);
        craft__arm(_st, _last);
    } else {
        craft__push(_st, { kind: "craft", recipe: _id, start: _start, done: 0, unit_min: _r.time_min / craft_station_speed(_st),
            skill: _level, units: _units });
    }
    return "";
}

/// @function craft_salvage(container, i, station, confirmed)
/// @description Queues a salvage job (balance craft.salvage.time_min). Rare and better need confirmed = true.
/// @returns {String} "" | station | no_salvage | locked | confirm | queue_full
function craft_salvage(_c, _i, _st, _confirmed) {
    var _row = (_st == undefined) ? undefined : data_row("stations", _st.type);
    if (_row == undefined || !(_row[$ "salvage"] ?? false)) return "station";
    var _s = inv_get(_c, _i);
    if (_s == undefined || craft_salvage_info(_s) == undefined) return "no_salvage";
    if (inv_is_locked(_s) || inv_is_fav(_s)) return "locked";
    if (!_confirmed && item_rarity(_s.rarity).order >= item_rarity("rare").order) return "confirm";
    craft_sync(_st);
    if (craft__queue_full(_st)) return "queue_full";
    var _start = craft__queue_end(_st);
    var _saved = item_serialize(inv_take_slot(_c, _i));
    craft__push(_st, { kind: "salvage", recipe: "", start: _start, done: 0,
        unit_min: data_bal("craft.salvage.time_min", 2) / craft_station_speed(_st), skill: 0, units: [[_saved]] });
    return "";
}

/// Free tray slots one finished unit may need.
function craft__unit_slots(_j) {
    if (_j.kind == "salvage") return 2;
    var _r = craft_recipe(_j.recipe);
    if (_r == undefined) return 0;
    var _n = 0;
    for (var _i = 0; _i < array_length(_r.outputs); _i++) _n += _r.outputs[_i].count;
    var _by = _r[$ "byproducts"];
    return _n + (is_array(_by) ? array_length(_by) : 0);
}

/// Puts the results of the first unit of a job into the tray. A recipe that no longer exists gives the inputs back.
function craft__deliver(_st, _j) {
    var _unit = _j.units[0];
    var _made = [];
    if (_j.kind == "salvage") {
        var _src = item_deserialize(_unit[0]);
        if (_src != undefined) {
            _made = craft__salvage_roll(_src, rng_get("loot"));
            var _ids = [];
            for (var _k = 0; _k < array_length(_made); _k++) array_push(_ids, _made[_k].def_id);
            evt_emit("item_salvaged", { def_id: _src.def_id, outputs: _ids });
        }
    } else {
        var _r = craft_recipe(_j.recipe);
        if (_r == undefined) {
            for (var _u = 0; _u < array_length(_unit); _u++) array_push(_made, item_deserialize(_unit[_u]));
        } else {
            _made = craft__produce(_r, _j.skill, _st.tier, 0, rng_get("loot"));
            craft__finish_unit(_j.recipe, _r, _made);
        }
    }
    for (var _i = 0; _i < array_length(_made); _i++) inv_add(_st.tray, _made[_i]);
    array_delete(_j.units, 0, 1);
    _j.done += 1;
}

/// @function craft_sync(station, [now])
/// @description Moves every unit that is done by `now` into the tray. A full tray holds the rest until collected.
/// @returns {Real} Units delivered
function craft_sync(_st, _now = undefined) {
    _now ??= craft__now();
    var _count = 0;
    while (array_length(_st.queue) > 0) {
        var _j = _st.queue[0];
        while (array_length(_j.units) > 0 && _now >= _j.start + (_j.done + 1) * _j.unit_min - 0.0001) {
            if (_st.tray.capacity - inv_used(_st.tray) < craft__unit_slots(_j)) return _count;
            craft__deliver(_st, _j);
            _count += 1;
        }
        if (array_length(_j.units) > 0) break;
        array_delete(_st.queue, 0, 1);
    }
    return _count;
}

/// @function craft_collect(station)
/// @returns {String} "" | full (something stayed in the tray)
function craft_collect(_st) {
    craft_sync(_st);
    var _full = false;
    // a second pass picks up units that were held back by a full tray
    repeat (2) {
        for (var _i = 0; _i < _st.tray.capacity; _i++) {
            if (inv_get(_st.tray, _i) == undefined) continue;
            inv_quick_move(_st.tray, _i, inv_backpack());
            if (inv_get(_st.tray, _i) != undefined) _full = true;
        }
        if (craft_sync(_st) == 0) break;
    }
    return _full ? "full" : "";
}

/// Gives the saved inputs of one unit back to the backpack.
function craft__refund(_unit) {
    for (var _k = 0; _k < array_length(_unit); _k++) {
        var _s = item_deserialize(_unit[_k]);
        if (_s != undefined) inv_give(_s);
    }
}

/// Jobs that have not started yet move up to where the one before them now ends.
function craft__retime(_st, _from) {
    for (var _q = max(0, _from); _q < array_length(_st.queue); _q++) {
        var _next = _st.queue[_q];
        if (_next.start <= craft__now()) continue;
        _next.start = (_q == 0) ? craft__now() : max(craft__now(), craft_job_finish(_st.queue[_q - 1]));
        craft__arm(_st, _next);
    }
}

/// @function craft_cancel(station, index)
/// @description Gives back 100% of the inputs of the unfinished units of a job; later jobs move up.
/// @returns {String} "" | empty
function craft_cancel(_st, _ix) {
    craft_sync(_st);
    if (_ix < 0 || _ix >= array_length(_st.queue)) return "empty";
    var _j = _st.queue[_ix];
    array_delete(_st.queue, _ix, 1);
    for (var _u = 0; _u < array_length(_j.units); _u++) craft__refund(_j.units[_u]);
    craft__retime(_st, _ix);
    return "";
}

/// @function craft_cancel_unit(station, unit)
/// @description Cancels one item of the queue and refunds it. `unit` is the entry of a job's `units` array (so a unit
///              that finished in the meantime is simply not found).
/// @returns {String} "" | empty
function craft_cancel_unit(_st, _unit) {
    craft_sync(_st);
    for (var _q = 0; _q < array_length(_st.queue); _q++) {
        var _j = _st.queue[_q];
        var _k = array_get_index(_j.units, _unit);
        if (_k < 0) continue;
        array_delete(_j.units, _k, 1);
        craft__refund(_unit);
        // the item being made right now was cancelled: the next one starts from zero
        if (_k == 0 && _j.start <= craft__now()) _j.start = max(_j.start, craft__now() - _j.done * _j.unit_min);
        if (array_length(_j.units) == 0) {
            array_delete(_st.queue, _q, 1);
            craft__retime(_st, _q);
        } else {
            craft__arm(_st, _j);
            craft__retime(_st, _q + 1);
        }
        return "";
    }
    return "empty";
}

/// True when something hostile stands within craft.hostile_px of the hero.
function craft__hostile_near() {
    static _q = [];
    var _h = equip_hero();
    if (_h == undefined) return false;
    return actor_query_radius(_h.map_id, _h.pos_x, _h.pos_y, data_bal("craft.hostile_px", 600), _q, ACTOR_KIND_ALL,
        _h.aid, true, _h.aid, 1 << ActorRel.HOSTILE) > 0;
}

/// @function craft_wait(station)
/// @description "Wait until done": warps the clock to the end of the queue. TODO(step-45): sim catch-up.
/// @returns {String} "" | empty | hostile | full | busy
function craft_wait(_st) {
    craft_sync(_st);
    var _n = array_length(_st.queue);
    if (_n == 0) return "empty";
    if (craft__hostile_near()) return "hostile";
    var _min = ceil(craft_job_finish(_st.queue[_n - 1]) - craft__now());
    if (_min < 1) return "full";        // everything is done but the tray is full
    return clock_warp_begin(_min) ? "" : "busy";
}

/// Scheduler callable: a job should be done.
function craft__on_timer(_args, _now, _tid) {
    var _st = craft_station_find(_args[0]);
    if (_st != undefined && craft_sync(_st, _now) > 0) ui_toast(T("craft.msg.done", { station: T("craft.station." + _st.type) }), "good", 4);
}

// ---- save module `craft` ----------------------------------------------------------------------------------------

function craft__save() {
    var _S = global.__craft.S;
    var _known = variable_struct_get_names(_S.known);
    array_sort(_known, true);
    var _list = [];
    for (var _i = 0; _i < array_length(_S.stations); _i++) {
        var _st = _S.stations[_i];
        // an idle fixed station is rebuilt from the map or the data, so it is not saved
        if (string_char_at(_st.key, 1) != "p" && array_length(_st.queue) == 0 && inv_used(_st.tray) == 0) continue;
        var _tray = [];
        for (var _k = 0; _k < _st.tray.capacity; _k++) {
            if (_st.tray.slots[_k] != undefined) array_push(_tray, { i: _k, s: item_serialize(_st.tray.slots[_k]) });
        }
        array_push(_list, { sid: _st.sid, key: _st.key, type: _st.type, tier: _st.tier, map: _st.map_id, px: _st.px, py: _st.py,
            expires: _st.expires, queue: util_deep_copy(_st.queue), tray: _tray });
    }
    return { known: _known, next_sid: _S.next_sid, stations: _list };
}

function craft__load(_d, _bufs) {
    global.__craft.S = craft__state_new();
    craft_world_dirty();
    if (!is_struct(_d)) return;
    var _S = global.__craft.S;
    var _known = _d[$ "known"];
    if (is_array(_known)) for (var _k = 0; _k < array_length(_known); _k++) _S.known[$ _known[_k]] = true;
    var _list = _d[$ "stations"];
    if (is_array(_list)) {
        for (var _i = 0; _i < array_length(_list); _i++) {
            var _o = _list[_i];
            var _row = data_row("stations", _o.type);
            if (_row == undefined) { log_warn("craft", "load: unknown station '" + string(_o.type) + "' dropped"); continue; }
            var _st = { sid: _o.sid, key: _o[$ "key"] ?? "p:" + string(_o.sid), type: _o.type, tier: _o.tier, map_id: _o.map, px: _o.px, py: _o.py, expires: _o.expires,
                queue: util_deep_copy(_o.queue), tray: new Container("station:" + string(_o.sid), "station", _row.tray) };
            for (var _t = 0; _t < array_length(_o.tray); _t++) {
                var _r = _o.tray[_t];
                if (_r.i >= 0 && _r.i < _st.tray.capacity) _st.tray.slots[_r.i] = item_deserialize(_r.s);
            }
            array_push(_S.stations, _st);
        }
    }
    _S.next_sid = _d[$ "next_sid"] ?? (array_length(_S.stations) + 1);
}
