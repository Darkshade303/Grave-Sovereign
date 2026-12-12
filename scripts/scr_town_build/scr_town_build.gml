// scr_town_build (IDE folder Society) — Step 51: construction, repair, decline and recovery. A tier-up only moves the plots'
// targets (town_reconcile_staged); this queue raises them through Step 43's visible stages: foundation, building 1-3, built.
// Builders (job `builder`, or a hired crew when the town has none) work in the daytime hours, at most 4 to a site and one site
// each; materials come out of the Step 50 stockpile at market price and are paid by the treasury. A stalled site posts a
// Step 50 request. While the 7-day trend is below -1.5 a plot is damaged every 3 days and ruined after 10; when the trend
// recovers, damaged plots are repaired first, then ruins rebuilt by priority. Docs: docs/systems/prosperity.md.
//
// Queue entry (saved, `prosperity` module): {p plot index, kind build|repair|rebuild, lvl chain level, cls S|M|L, need builder-days,
// bd done, paid, stage 1..5, pr priority, crew builders on it today, stalled good id or ""}.

#macro PROS_SALT 5151

/// @function town_build_init()
/// @description Called by town_pros_init: balance and the hourly Sim hook.
function town_build_init() {
    var _d = data_bal("prosperity.construction.days", {});
    var _h = data_bal("prosperity.construction", {});
    global.__pbuild = {
        days: { S: data_get(_d, "S", 1), M: data_get(_d, "M", 2), L: data_get(_d, "L", 4) },
        base: max(1, data_get(_h, "base_builders", 3)), per_site: max(1, data_get(_h, "builders_per_site", 4)),
        area_m: data_get(_h, "area_m", 36), area_l: data_get(_h, "area_l", 80),
        start: data_get(_h, "work_start", 420), stop: data_get(_h, "work_end", 1020), hired: data_get(_h, "hired_crew", 2),
        hired_wage: data_get(_h, "hired_wage", 4), repair: data_get(_h, "repair_frac", 0.25),
        mats: data_get(_h, "materials", {}), prio: data_get(_h, "priority", {}), prio_default: data_get(_h, "priority_default", 4),
        dec_trend: data_bal("prosperity.decline.trend", -1.5), dec_days: data_bal("prosperity.decline.days", 7),
        dec_every: max(1, data_bal("prosperity.decline.damage_every", 3)), ruin_days: data_bal("prosperity.decline.ruin_days", 10),
        dec_end: data_bal("prosperity.decline.end_margin", 0.5), close_below: data_bal("prosperity.decline.close_staffing", 0.5),
        sites: 0
    };
    sim_hook_register("town_build", "hour", 410, town_build__hour_hook);
}

/// @function town_build_metric_sites()
/// @returns {Real} Open construction sites over every town
function town_build_metric_sites() {
    var _n = 0;
    var _ids = town_ids();
    for (var _i = 0; _i < array_length(_ids); _i++) _n += array_length(town_pros_state(_ids[_i]).queue);
    return _n;
}

/// @function town_build_reset(town)
/// @description Drops the queue and damage clocks (a preview `prosperity` jump, a load, the tests).
function town_build_reset(_T) {
    if (!variable_global_exists("__pros")) return;
    var _S = town_pros_state(_T.id);
    _S.queue = [];
    _S.dmg = {};
}

/// @function town_build_fraction(town)
/// @returns {Real} 0..1: plots of the tier that stand (built 1, damaged and under construction 0.5)
function town_build_fraction(_T) {
    var _tot = 0, _v = 0;
    for (var _i = 0; _i < array_length(_T.plots); _i++) {
        var _P = _T.plots[_i];
        if (_P.def.min_tier > _T.tier && !_P.def.pinned) continue;
        _tot += 1;
        if (_P.state == PlotState.BUILT) _v += 1;
        else if (_P.state == PlotState.DAMAGED || _P.state == PlotState.BUILDING || _P.state == PlotState.FOUNDATION) _v += 0.5;
    }
    return (_tot <= 0) ? 1 : _v / _tot;
}

/// @function town_build_class(plot_def)
/// @returns {String} S, M or L by footprint area
function town_build_class(_def) {
    var _B = global.__pbuild;
    var _a = _def.w * _def.h;
    return (_a >= _B.area_l) ? "L" : ((_a >= _B.area_m) ? "M" : "S");
}

/// @function town_build_need(class, kind)
/// @returns {Real} Builder-days of a site: days x 3 builders (a repair is a quarter, at least 1)
function town_build_need(_cls, _kind) {
    var _B = global.__pbuild;
    var _n = _B.days[$ _cls] * _B.base;
    return (_kind == "repair") ? max(1, ceil(_n * _B.repair)) : _n;
}

/// @function town_build_cost(class, kind)
/// @returns {Array} [[good id, units]] a site needs (a repair costs a quarter)
function town_build_cost(_cls, _kind) {
    var _B = global.__pbuild;
    var _L = data_get(_B.mats, _cls, []);
    var _out = [];
    for (var _i = 0; _i < array_length(_L); _i++) {
        var _q = (_kind == "repair") ? max(1, ceil(_L[_i][1] * _B.repair)) : _L[_i][1];
        array_push(_out, [_L[_i][0], _q]);
    }
    return _out;
}

/// Rank of a plot type: food 0, homes 1, workplaces 2, civic 3, decoration 4 (balance construction.priority).
function town_build__rank(_type) {
    return data_get(global.__pbuild.prio, _type, global.__pbuild.prio_default);
}

function town_build__entry(_T, _p, _kind, _lvl) {
    var _P = _T.plots[_p];
    var _cls = town_build_class(_P.def);
    var _c = _T.plan.centre;
    var _dist = point_distance(_P.def.pos[0], _P.def.pos[1], _c[0], _c[1]);
    var _e = { p: _p, kind: _kind, lvl: _lvl, cls: _cls, need: town_build_need(_cls, _kind), bd: 0, paid: false, stage: 0,
        pr: ((_kind == "repair") ? -1 : town_build__rank(_P.def.type)) * 1000000 + floor(_dist * 100) + _p, crew: 0, stalled: "", started: false };
    if (_kind == "rebuild") _e.need *= fire_rebuild_mult(_T);                // Step 54: slower in a poor town
    if (_kind != "repair" && (_P.state == PlotState.FOUNDATION || _P.state == PlotState.BUILDING)) {       // resumed after a load
        _e.paid = true;
        _e.stage = (_P.state == PlotState.FOUNDATION) ? 1 : 1 + _P.stage;
        _e.bd = _e.need * clamp((_e.stage - 1) * 0.25, 0, 0.99);
        _e.started = true;
    }
    return _e;
}

/// @function town_build_scan(town)
/// @description Adds a queue entry for every plot of the tier that is missing, below its chain level, damaged or ruined and has none.
/// @returns {Real} Entries added
function town_build_scan(_T) {
    var _S = town_pros_state(_T.id);
    var _have = {};
    for (var _q = 0; _q < array_length(_S.queue); _q++) _have[$ string(_S.queue[_q].p)] = true;
    var _added = 0;
    for (var _p = 0; _p < array_length(_T.plots); _p++) {
        var _P = _T.plots[_p];
        if ((_P.def.pinned && _P.state != PlotState.RUINED) || _P.def.min_tier > _T.tier || _have[$ string(_p)] == true) continue;
        if (_S.declining && fire_cleared(_T.id, _p)) continue;          // Step 54: a cleared ruin stays a lot
        var _lvl = town__level(_P.def, _T.tier);
        var _kind = "";
        switch (_P.state) {
            case PlotState.EMPTY: case PlotState.FOUNDATION: case PlotState.BUILDING: _kind = "build"; break;
            case PlotState.BUILT: if (_P.level < _lvl) _kind = "build"; break;
            case PlotState.DAMAGED: _kind = (_P.level < _lvl) ? "build" : ((_S.declining) ? "" : "repair"); break;
            case PlotState.RUINED: _kind = (_S.declining) ? "" : "rebuild"; break;
        }
        if (_kind == "") continue;
        array_push(_S.queue, town_build__entry(_T, _p, _kind, _lvl));
        _added += 1;
    }
    return _added;
}

/// @function town_build_entry_of(town, plot_index)
/// @returns {Struct|Undefined} The queue entry of a plot
function town_build_entry_of(_T, _p) {
    var _Q = town_pros_state(_T.id).queue;
    for (var _i = 0; _i < array_length(_Q); _i++) if (_Q[_i].p == _p) return _Q[_i];
    return undefined;
}

/// @function town_build_crew(town)
/// @returns {Array} npc ids of the living builders of the town (id order)
function town_build_crew(_T) {
    var _L = npc_town_list(_T.id);
    var _out = [];
    for (var _i = 0; _i < array_length(_L); _i++) if (!_L[_i].dead && _L[_i].job == "builder") array_push(_out, _L[_i].npc_id);
    array_sort(_out, true);
    return _out;
}

/// @function town_build_site_of(npc_id)
/// @description Where a builder works today (TODO(step-51): the NPC brain does not walk there yet).
/// @returns {Struct|Undefined} {town, plot (index), x, y}
function town_build_site_of(_npc_id) {
    var _n = npc_get(_npc_id);
    if (_n == undefined || _n.job != "builder") return undefined;
    var _T = town_get(_n.town);
    if (_T == undefined) return undefined;
    var _crew = town_build_crew(_T);
    var _ix = array_get_index(_crew, _npc_id);
    var _Q = town_pros_state(_T.id).queue;
    var _per = global.__pbuild.per_site;
    var _order = town_build__order(_Q);
    var _w = 0;
    for (var _k = 0; _k < array_length(_order); _k++) {
        var _e = _Q[_order[_k]];
        if (_e.stalled != "") continue;
        if (_ix >= _w && _ix < _w + _per) { var _P = _T.plots[_e.p]; return { town: _T.id, plot: _e.p, x: _P.def.pos[0] + _P.def.w div 2, y: _P.def.pos[1] + _P.def.h }; }
        _w += _per;
    }
    return undefined;
}

/// Indices of the queue in work order (priority, then nearest).
function town_build__order(_Q) {
    var _o = [];
    for (var _i = 0; _i < array_length(_Q); _i++) array_push(_o, _i);
    for (var _a = 1; _a < array_length(_o); _a++) {
        var _v = _o[_a];
        var _b = _a - 1;
        while (_b >= 0 && _Q[_o[_b]].pr > _Q[_v].pr) { _o[_b + 1] = _o[_b]; _b -= 1; }
        _o[_b + 1] = _v;
    }
    return _o;
}

// =====================================================================================
// The hourly tick
// =====================================================================================

function town_build__hour_hook(_now, _state) {
    var _hh = (_now mod CLOCK_DAY) div 60;
    var _B = global.__pbuild;
    if (_hh < _B.start div 60 || _hh >= _B.stop div 60) return true;
    var _ids = town_ids();
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _S = global.__pros.towns[$ _ids[_i]];
        if (_S == undefined || array_length(_S.queue) == 0) continue;
        town_build_tick(town_get(_ids[_i]), _now);
    }
    return true;
}

/// @function town_build_tick(town, now_minute)
/// @description One working hour of one town: stale entries go, then the crews work the sites in priority order.
function town_build_tick(_T, _now) {
    var _B = global.__pbuild;
    var _S = town_pros_state(_T.id);
    for (var _v = array_length(_S.queue) - 1; _v >= 0; _v--) if (!town_build__valid(_T, _S.queue[_v])) array_delete(_S.queue, _v, 1);
    if (array_length(_S.queue) == 0) return;
    var _crew = town_build_crew(_T);
    var _hired = (array_length(_crew) == 0);
    var _w = _hired ? _B.hired : array_length(_crew);
    var _hours = max(1, (_B.stop - _B.start) / 60);
    var _order = town_build__order(_S.queue);
    _S.stall = "";
    var _done = [];
    for (var _o = 0; _o < array_length(_order); _o++) {
        var _e = _S.queue[_order[_o]];
        _e.crew = 0;
        if (_e.kind != "build" && _S.declining) continue;
        var _haul = (_e.kind == "rebuild") ? fire_haulers(_T, _e.p) : 0;     // Step 54: its own workers bring materials
        if (_w <= 0 && _haul <= 0) continue;
        if (!_e.paid) {
            if (_haul > 0) town_build_hauled(_e, _haul * data_bal("fire.haul_units", 0.5));
            var _miss = town_build__pay(_T, _e);
            _e.stalled = _miss;
            if (_miss != "") { _S.stall = _miss; continue; }
            _e.paid = true;
        }
        var _c = min(_B.per_site, _w);
        _w -= _c;
        _e.bd += _haul * data_bal("fire.haul_labour", 0.5) / _hours;          // and lend a hand
        _e.crew = _c;
        if (_hired) {
            var _wage = min(max(0, _T.treasury), floor(_B.hired_wage * _c / _hours));
            if (_wage > 0) { _T.treasury -= _wage; econ_ledger_post("sink", "builders", _wage); }
        }
        _e.bd += _c / _hours;
        if (town_build__advance(_T, _e)) array_push(_done, _e.p);
    }
    for (var _d = 0; _d < array_length(_done); _d++) {
        for (var _q = array_length(_S.queue) - 1; _q >= 0; _q--) if (_S.queue[_q].p == _done[_d]) array_delete(_S.queue, _q, 1);
    }
}

/// @function town_build_hauled(entry, units)
/// @description Step 54: materials carried in by hand come off what the site still owes (free of charge).
function town_build_hauled(_e, _units) {
    if (_e[$ "rem"] == undefined) {
        _e.rem = [];
        var _C = town_build_cost(_e.cls, _e.kind);
        for (var _c = 0; _c < array_length(_C); _c++) array_push(_e.rem, [_C[_c][0], _C[_c][1]]);
    }
    for (var _i = 0; _i < array_length(_e.rem) && _units > 0; _i++) {
        var _take = min(_units, max(0, _e.rem[_i][1]));
        _e.rem[_i][1] -= _take;
        _units -= _take;
    }
}

/// An entry is stale when the plot no longer needs it (tier fell, repaired by other means, cleared).
function town_build__valid(_T, _e) {
    if (_e.p < 0 || _e.p >= array_length(_T.plots)) return false;
    var _P = _T.plots[_e.p];
    if ((_P.def.pinned && _e.kind != "rebuild") || _P.def.min_tier > _T.tier) return false;
    switch (_e.kind) {
        case "repair": return _P.state == PlotState.DAMAGED;
        case "rebuild": return _P.state == PlotState.RUINED || _P.state == PlotState.FOUNDATION || _P.state == PlotState.BUILDING;
        default: return !(_P.state == PlotState.BUILT && _P.level >= _e.lvl);
    }
}

/// Draws the site's materials out of the stockpile, a little at a time: a town's stock is capped near a few days of its own
/// demand (Step 50), far below what a big site needs, so a site takes whatever is in stock each hour and waits for the rest
/// (`_e.rem`: [[good, units still owed]]). Each draw is paid by the treasury at market price. Returns "" once everything is
/// in, or what is missing (a good id, "crowns" or "economy"); a missing good posts a Step 50 request for the gap.
function town_build__pay(_T, _e) {
    if (econ_town(_T.id) == undefined) return "economy";
    if (_e[$ "rem"] == undefined) {
        _e.rem = [];
        var _C = town_build_cost(_e.cls, _e.kind);
        for (var _c = 0; _c < array_length(_C); _c++) array_push(_e.rem, [_C[_c][0], _C[_c][1]]);
    }
    var _miss = "";
    for (var _i = 0; _i < array_length(_e.rem); _i++) {
        var _R = _e.rem[_i];
        if (_R[1] <= 0.0001) continue;
        var _take = min(_R[1], econ_stock(_T.id, _R[0]));
        if (_take > 0.01) {
            var _cost = ceil(econ_price(_T.id, _R[0]) * _take);
            if (_cost > _T.treasury) { if (_miss == "") _miss = "crowns"; continue; }
            econ_consume(_T.id, _R[0], _take, "construction");
            _T.treasury -= _cost;
            econ_ledger_post("sink", "construction", _cost);
            _R[1] -= _take;
        }
        if (_R[1] > 0.0001) {
            econ_request_post(_T.id, _R[0], ceil(_R[1]));
            if (_miss == "") _miss = _R[0];
        }
    }
    return _miss;
}

/// @function town_build_stage_of(progress)
/// @description Visible stage of a site: 1 foundation, 2-4 building stages 1-3 (from 25 %, 50 %, 75 %), 5 built (100 %). Pure.
/// @returns {Real}
function town_build_stage_of(_f) {
    return (_f >= 1) ? 5 : ((_f >= 0.75) ? 4 : ((_f >= 0.5) ? 3 : ((_f >= 0.25) ? 2 : 1)));
}

/// Moves a site's plot to the stage its progress has reached. Returns true when the site is finished.
function town_build__advance(_T, _e) {
    var _P = _T.plots[_e.p];
    var _f = _e.bd / max(0.0001, _e.need);
    if (_e.kind == "repair") {
        if (_f < 1) return false;
        town_set_plot(_T, _e.p, PlotState.BUILT, 0);
        return true;
    }
    var _stage = town_build_stage_of(_f);
    if (_stage == _e.stage || (_P.def.pinned && _stage < 5)) return false;     // Step 54: scripted buildings have no building stages
    _e.stage = _stage;
    _P.level = _e.lvl;
    if (!_e.started) {
        _e.started = true;
        var _s = evt_scratch();
        _s.town_id = _T.id; _s.plot_id = _P.def.id;
        evt_emit("town_construction_started", _s);
    }
    if (_stage == 1) town_set_plot(_T, _e.p, PlotState.FOUNDATION, 0);
    else if (_stage < 5) town_set_plot(_T, _e.p, PlotState.BUILDING, _stage - 1);
    else {
        town_set_plot(_T, _e.p, PlotState.BUILT, 0);
        var _f2 = evt_scratch();
        _f2.town_id = _T.id; _f2.plot_id = _P.def.id;
        evt_emit("town_construction_finished", _f2);
        return true;
    }
    return false;
}

/// @function town_build_finish_now(town)
/// @description Dev and tests: every open site is paid for nothing and finished at once.
/// @returns {Real} Sites finished
function town_build_finish_now(_T) {
    var _S = town_pros_state(_T.id);
    var _n = 0;
    for (var _i = array_length(_S.queue) - 1; _i >= 0; _i--) {
        var _e = _S.queue[_i];
        _e.paid = true;
        _e.bd = _e.need;
        _e.stage = 0;
        if (_e.kind == "repair") { town_set_plot(_T, _e.p, PlotState.BUILT, 0); array_delete(_S.queue, _i, 1); _n += 1; continue; }
        _T.plots[_e.p].level = _e.lvl;
        town_set_plot(_T, _e.p, PlotState.BUILT, 0);
        array_delete(_S.queue, _i, 1);
        _n += 1;
    }
    return _n;
}

// =====================================================================================
// The day: decline, damage, ruin, closures
// =====================================================================================

/// @function town_build_day(town, state, day)
/// @description Called by the prosperity day: the decline flag with a little hysteresis, one damaged plot per 3 days while it
///              lasts, ruin after 10 unrepaired days, the queue topped up, workplaces under 50 % staffing closed.
function town_build_day(_T, _S, _day) {
    var _B = global.__pbuild;
    var _tr = town_pros_trend(_T.id, _B.dec_days);
    var _was = _S.declining;
    if (!_was && _S.rn >= 3 && _tr < _B.dec_trend) _S.declining = true;
    else if (_was && _tr >= _B.dec_trend + _B.dec_end) _S.declining = false;
    if (_S.declining != _was) {
        var _p = evt_scratch();
        _p.town_id = _T.id;
        evt_emit(_S.declining ? "town_decline_started" : "town_decline_ended", _p);
    }
    if (_S.declining && _day - _S.dmg_day >= _B.dec_every) {
        var _c = [];
        for (var _i = 0; _i < array_length(_T.plots); _i++) {
            var _P = _T.plots[_i];
            if (!_P.def.pinned && _P.state == PlotState.BUILT && _P.def.min_tier <= _T.tier) array_push(_c, _i);
        }
        if (array_length(_c) > 0) {
            var _pick = _c[rng_hash(rng_string_hash(_T.id), _day, PROS_SALT) mod array_length(_c)];
            if (town_set_plot(_T, _pick, PlotState.DAMAGED, 0)) {
                _S.dmg[$ string(_pick)] = _day;
                _S.dmg_day = _day;
            }
        }
    }
    var _keys = variable_struct_get_names(_S.dmg);
    for (var _k = 0; _k < array_length(_keys); _k++) {
        var _ix = real(_keys[_k]);
        if (_ix >= array_length(_T.plots) || _T.plots[_ix].state != PlotState.DAMAGED) { variable_struct_remove(_S.dmg, _keys[_k]); continue; }
        if (_day - _S.dmg[$ _keys[_k]] >= _B.ruin_days) {
            town_set_plot(_T, _ix, PlotState.RUINED, 0);
            variable_struct_remove(_S.dmg, _keys[_k]);
        }
    }
    town_build_scan(_T);
    _S.closed = _S.declining ? town_build__closed(_T) : [];
}

/// Plot ids whose work slots are staffed below `close_staffing`.
function town_build__closed(_T) {
    var _B = global.__pbuild;
    var _sl = town_slots(_T.id);
    var _occ = {};
    var _L = npc_town_list(_T.id);
    for (var _i = 0; _i < array_length(_L); _i++) if (!_L[_i].dead && _L[_i].work >= 0) _occ[$ string(_L[_i].work)] = true;
    var _tot = {}, _ok = {};
    for (var _w = 0; _w < array_length(_sl.work); _w++) {
        var _s = _sl.work[_w];
        _tot[$ _s.plot] = (_tot[$ _s.plot] ?? 0) + 1;
        if (_occ[$ string(_s.y * NPC_TILES + _s.x)] == true) _ok[$ _s.plot] = (_ok[$ _s.plot] ?? 0) + 1;
    }
    var _out = [];
    var _ids = variable_struct_get_names(_tot);
    array_sort(_ids, true);
    for (var _k = 0; _k < array_length(_ids); _k++) if ((_ok[$ _ids[_k]] ?? 0) / _tot[$ _ids[_k]] < _B.close_below) array_push(_out, _ids[_k]);
    return _out;
}

/// @function town_workplace_closed(town_id, plot_id)
/// @returns {Bool} True while a declining town has this workplace below half staffing
function town_workplace_closed(_town, _plot_id) {
    return array_contains(town_pros_state(_town).closed, _plot_id);
}
