/// scr_econ_sim (IDE folder Economy) — Step 50 part A: town stockpiles, daily production and consumption, supply-and-demand
/// prices, scarcity events, the money ledger and the inflation guard. Part B (routes, merchants, caravans, requests,
/// tariffs, trade score) is scr_econ_trade; its state is saved in this module. Docs: docs/systems/economy.md. Python
/// mirror of the daily model: tools/econ_check.py (keep the two in step).
/// Prefix `econ_` (shared with Step 35's currency API in scr_econ_currency). Runtime state: global.__ecs.
/// No RNG streams: every draw is rng_hash01(region, day, salt), so a split run gives the same numbers.

#macro ECON_OWNER "econ_sim"
#macro ECON_SALT  0x5EC0

/// @function econ_sim_init()
/// @description Boot, after town_init, npc_init, npc_life_init, sim_init, save_init and chron_init.
function econ_sim_init() {
    var _B = {
        sc_exp: data_bal("econ.scarcity.exponent", -0.6), sc_min: data_bal("econ.scarcity.min", 0.5), sc_max: data_bal("econ.scarcity.max", 3.0),
        smooth: data_bal("econ.price.smooth", 0.1), day_move: data_bal("econ.price.max_day_move", 0.3),
        min_frac: data_bal("econ.stock.min_frac", 0.4), max_frac: data_bal("econ.stock.max_frac", 2.5), days: data_bal("econ.stock.days", 10),
        min_target: data_bal("econ.stock.min_target", 4), start_frac: data_bal("econ.stock.start_frac", 1.0), use_smooth: data_bal("econ.stock.use_smooth", 0.2),
        per_person: data_bal("econ.food.per_person", 1.0),
        trickle_on: data_bal("econ.trickle.enabled", true) && !data_bal("econ.caravan.enabled", true),     // Part B: caravans replace it
        trickle_frac: data_bal("econ.trickle.frac", 0.95), trickle_refill: data_bal("econ.trickle.refill", 0.3),
        spoil_charge: data_bal("econ.spoil_charge", 0.25), ev_p: data_bal("econ.events.per_region_day", 0.025),
        ev_on: data_bal("econ.events.enabled", true), slice: max(1, data_bal("econ.slice_towns", 6)), warm: data_bal("econ.warmup_days", 15),
        hist: max(2, data_bal("econ.history_days", 30)),
        inf_band: data_bal("econ.inflation.band", 0.25), inf_target: data_bal("econ.inflation.target", 0.10), inf_step: data_bal("econ.inflation.step", 0.05),
        inf_min: data_bal("econ.inflation.min_mult", 0.5), inf_max: data_bal("econ.inflation.max_mult", 1.5), inf_period: data_bal("econ.inflation.period_days", 7)
    };
    global.__ecs = {
        bal: _B, goods: [], gix: {}, is_food: [], food_order: [], food_eff: [], food_split: [], consume: [], rows: [], spec_bonus: 0.5,
        ev_defs: [], ev_total_w: 0, itemmap: {}, basket: [],
        towns: {}, order: [], regions: [], by_region: {}, ready: false, warm_pending: false, last_day: -1,
        cpi_ring: [], cpi: 1.0, cpi_base: 1.0, adjusting: false, last_adjust: -999, loot_mult: data_bal("econ.loot_gold_mult", 1.0),
        sink_rate: data_bal("econ.sink_rate", 1.0), ledger: { f: {}, s: {}, nf: 0, ns: 0, day_f: 0, day_s: 0 }, last_ms: 0, tick_ms: 0, stats: { events: 0, adjusts: 0 },
        money0: -1
    };
    econ_sim__load_data();
    save_register("economy", 2, econ_sim__save, econ_sim__load, econ_sim__migrate, 140, ["towns", "npcs"]);
    save_register_fixup("economy", econ_trade_fixup);
    sim_hook_register("econ_day", "day", 300, econ_sim__day_hook);
    evt_on("shop_transaction", ECON_OWNER, econ_sim__on_tx);
    evt_on("currency_changed", ECON_OWNER, econ_sim__on_currency);
    sim_metric_register("econ cpi", function() { return round(global.__ecs.cpi * 1000) / 1000; });
    sim_metric_register("econ money supply", econ_money_supply);
    sim_metric_register("econ goods in shortage", econ_sim__metric_short);
    sim_metric_register("econ unfed %", econ_sim__metric_unfed);
    sim_metric_register("econ price extreme", econ_sim__metric_extreme);
    sim_metric_register("econ cpi drift %", function() { var _G = global.__ecs; return round(1000 * (_G.cpi / max(0.01, _G.cpi_base) - 1)) / 10; });
    sim_metric_register("econ money drift %", econ_sim__metric_money);
    sim_metric_register("econ max days at a clamp", econ_sim__metric_clamp);
    econ_trade_init();                                                // Step 50 B
}

/// Version 1 (Part A) needs nothing: the missing Part B fields take their defaults on load.
function econ_sim__migrate(_d, _from, _bufs) { return _d; }

/// @function econ_sim_shutdown()
function econ_sim_shutdown() {
    if (!variable_global_exists("__ecs") || global.__ecs == undefined) return;
    econ_trade_shutdown();
    evt_off_owner(ECON_OWNER);
    sim_hook_unregister("econ_day");
    global.__ecs = undefined;
}

// =====================================================================================
// Data
// =====================================================================================

function econ_sim__load_data() {
    var _G = global.__ecs;
    var _doc = data_load_json("data/goods.json");
    var _rows = is_struct(_doc) ? data_get(_doc, "rows", []) : [];
    for (var _i = 0; _i < array_length(_rows); _i++) {
        var _r = _rows[_i];
        var _id = data_get(_r, "id", "");
        if (_id == "" || variable_struct_exists(_G.gix, _id)) { log_error("econ", "goods.json row " + string(_i) + ": missing or duplicate id '" + string(_id) + "'"); continue; }
        var _g = { id: _id, idx: array_length(_G.goods), base: data_get(_r, "base_price", 1), perish: data_get(_r, "perishable", 0) / 100,
                   bulk: data_get(_r, "bulk", 1), legal: data_get(_r, "legal", true), items: {}, types: {}, first: undefined };
        var _it = data_get(_r, "items", []);
        for (var _k = 0; _k < array_length(_it); _k++) _g.items[$ _it[_k].item] = data_get(_it[_k], "units", 1);
        if (array_length(_it) > 0) _g.first = [_it[0].item, data_get(_it[0], "units", 1)];      // Part B: looted cargo becomes this item
        var _ty = data_get(_r, "item_types", []);
        for (var _k2 = 0; _k2 < array_length(_ty); _k2++) _g.types[$ _ty[_k2].type] = data_get(_ty[_k2], "units", 1);
        _G.gix[$ _id] = _g.idx;
        array_push(_G.goods, _g);
    }
    var _n = array_length(_G.goods);
    _G.is_food = array_create(_n, false);
    _G.food_split = array_create(_n, 0);
    var _P = data_load_json("data/econ_production.json");
    if (!is_struct(_P)) { log_error("econ", "data/econ_production.json is missing"); return; }
    _G.spec_bonus = data_get(_P, "spec_bonus", 0.5);
    var _F = data_get(_P, "food", {});
    var _sp = data_get(_F, "split", {});
    var _ks = variable_struct_get_names(_sp);
    for (var _a = 0; _a < array_length(_ks); _a++) {
        var _ix = econ_good_index(_ks[_a]);
        if (_ix < 0) { log_error("econ", "food split: unknown good '" + _ks[_a] + "'"); continue; }
        _G.is_food[_ix] = true;
        _G.food_split[_ix] = _sp[$ _ks[_a]];
    }
    _G.food_eff = array_create(_n, 1);
    var _fe = data_get(_F, "fallback_eff", {});
    var _fk = variable_struct_get_names(_fe);
    for (var _b = 0; _b < array_length(_fk); _b++) { var _x = econ_good_index(_fk[_b]); if (_x >= 0) _G.food_eff[_x] = _fe[$ _fk[_b]]; }
    var _fo = data_get(_F, "fallback_order", []);
    for (var _c = 0; _c < array_length(_fo); _c++) { var _y = econ_good_index(_fo[_c]); if (_y >= 0) array_push(_G.food_order, _y); }
    var _cs = data_get(_P, "consume", []);
    for (var _d = 0; _d < array_length(_cs); _d++) {
        var _gi = econ_good_index(_cs[_d].good);
        if (_gi < 0) { log_error("econ", "consume row " + string(_d) + ": unknown good '" + string(_cs[_d].good) + "'"); continue; }
        array_push(_G.consume, { g: _gi, per: _cs[_d].per, rate: _cs[_d].rate, jobs: data_get(_cs[_d], "jobs", []), plot_types: data_get(_cs[_d], "plot_types", []) });
    }
    var _pr = data_get(_P, "rows", []);
    for (var _e = 0; _e < array_length(_pr); _e++) {
        var _R = _pr[_e];
        var _row = { id: _R.id, plots: data_get(_R, "plots", []), jobs: data_get(_R, "jobs", {}), job_names: [], worker_cap: data_get(_R, "worker_cap", 1),
                     worker_share: data_get(_R, "worker_share", 0.05), per_plot: data_get(_R, "per_plot", -1), per_pop: data_get(_R, "per_pop", 0),
                     season: data_get(_R, "season", [1, 1, 1, 1]), spec: data_get(_R, "spec", ""), fb_eff: 0, fb_per_pop: 0,
                     ins: [], outs: [] };
        _row.job_names = variable_struct_get_names(_row.jobs);
        var _fb = data_get(_R, "fallback", undefined);
        if (is_struct(_fb)) { _row.fb_eff = data_get(_fb, "eff", 0); _row.fb_per_pop = data_get(_fb, "per_pop", 0); }
        var _io = ["inputs", "outputs"];
        for (var _m = 0; _m < 2; _m++) {
            var _src = data_get(_R, _io[_m], {});
            var _names = variable_struct_get_names(_src);
            for (var _q = 0; _q < array_length(_names); _q++) {
                var _gx = econ_good_index(_names[_q]);
                if (_gx < 0) { log_error("econ", "production row '" + _R.id + "': unknown good '" + _names[_q] + "'"); continue; }
                array_push((_m == 0) ? _row.ins : _row.outs, [_gx, _src[$ _names[_q]]]);
            }
        }
        if (array_length(_row.outs) == 0) { log_error("econ", "production row '" + _R.id + "' has no outputs"); continue; }
        // json_parse does not keep key order: the main output (the one that stops the row when its stock is full) is the
        // largest one, ties by goods order. Without this, hunting stopped when leather was full (KI-049). Mirror: econ_check.py.
        array_sort(_row.outs, function(_x, _y) { return (_x[1] != _y[1]) ? sign(_y[1] - _x[1]) : sign(_x[0] - _y[0]); });
        array_push(_G.rows, _row);
    }
    var _Ev = data_load_json("data/econ_events.json");
    var _er = is_struct(_Ev) ? data_get(_Ev, "rows", []) : [];
    for (var _v = 0; _v < array_length(_er); _v++) {
        var _d2 = _er[_v];
        var _gl = [];
        var _gs = data_get(_d2, "goods", []);
        for (var _w = 0; _w < array_length(_gs); _w++) { var _z = econ_good_index(_gs[_w]); if (_z >= 0) array_push(_gl, _z); else log_error("econ", "event '" + string(_d2.type) + "': unknown good '" + string(_gs[_w]) + "'"); }
        var _dd = data_get(_d2, "days", [5, 10]);
        array_push(_G.ev_defs, { type: _d2.type, kind: _d2.kind, factor: _d2.factor, dmin: _dd[0], dmax: _dd[1], goods: _gl, blocked: data_get(_d2, "blocked", false), w: data_get(_d2, "weight", 1) });
        _G.ev_total_w += data_get(_d2, "weight", 1);
    }
    var _bk = data_get(_doc, "basket", []);
    for (var _u = 0; _u < array_length(_bk); _u++) { var _bi = econ_good_index(_bk[_u]); if (_bi >= 0) array_push(_G.basket, _bi); }
    var _tw = town_ids();
    for (var _t = 0; _t < array_length(_tw); _t++) array_push(_G.order, _tw[_t]);
    array_sort(_G.order, true);
}

/// @function econ_good_index(good_id)
/// @returns {Real} Index into goods.json order, -1 when unknown
function econ_good_index(_id) {
    var _v = global.__ecs.gix[$ _id];
    return (_v == undefined) ? -1 : _v;
}

/// @function econ_good_count()
/// @returns {Real}
function econ_good_count() { return array_length(global.__ecs.goods); }

/// @function econ_good(index)
/// @returns {Struct} {id, idx, base, perish, bulk, legal, items, types} (read only)
function econ_good(_ix) { return global.__ecs.goods[_ix]; }

/// @function econ_good_of_item(item_def_id)
/// @description The good an item counts as and how many units one item is: [good index, units], or undefined.
/// @returns {Array|Undefined}
function econ_good_of_item(_def_id) {
    var _G = global.__ecs;
    var _c = _G.itemmap[$ _def_id];
    if (_c != undefined) return (_c[0] < 0) ? undefined : _c;
    var _hit = [-1, 0];
    for (var _i = 0; _i < array_length(_G.goods) && _hit[0] < 0; _i++) {
        var _u = _G.goods[_i].items[$ _def_id];
        if (_u != undefined) _hit = [_i, _u];
    }
    if (_hit[0] < 0) {
        var _d = item_def(_def_id);
        if (_d != undefined) {
            for (var _j = 0; _j < array_length(_G.goods) && _hit[0] < 0; _j++) {
                var _u2 = _G.goods[_j].types[$ _d.type];
                if (_u2 != undefined) _hit = [_j, _u2];
            }
        }
    }
    _G.itemmap[$ _def_id] = _hit;
    return (_hit[0] < 0) ? undefined : _hit;
}

/// @function econ_tag(item_def_id)
/// @description The `econ_tag` of an item or recipe output: the id of the good it adds to a stockpile ("" = none).
///              Activities and crafters (Steps 66-70) call econ_output_add(town, econ_tag(def), units).
/// @returns {String}
function econ_tag(_def_id) {
    var _h = econ_good_of_item(_def_id);
    return (_h == undefined) ? "" : global.__ecs.goods[_h[0]].id;
}

// =====================================================================================
// Pure maths (selftests)
// =====================================================================================

/// @function econ_scarcity(ratio)
/// @description clamp(max(r, 0.01)^exponent, 0.5, 3.0): 1.0 at the target, 0.577 at 250 %, 1.733 at 40 %.
/// @returns {Real}
function econ_scarcity(_r) {
    var _B = global.__ecs.bal;
    return clamp(power(max(_r, 0.01), _B.sc_exp), _B.sc_min, _B.sc_max);
}

/// @function econ_price_step(old_mult, target_mult)
/// @description One day of smoothing: 10 % of the gap, never more than 30 % of the old value, inside the hard clamps.
/// @returns {Real}
function econ_price_step(_old, _target) {
    var _B = global.__ecs.bal;
    var _n = _old + _B.smooth * (_target - _old);
    _n = clamp(_n, _old * (1 - _B.day_move), _old * (1 + _B.day_move));
    return clamp(_n, _B.sc_min, _B.sc_max);
}

// =====================================================================================
// Town state
// =====================================================================================

function econ_sim__new_state(_id) {
    var _n = array_length(global.__ecs.goods);
    var _H = global.__ecs.bal.hist;
    return {
        id: _id, region: "", stock: array_create(_n, 0), mult: array_create(_n, 1), use: array_create(_n, 0), short: array_create(_n, 0),
        pm: array_create(_n, 1), ev: [], hist: array_create(_n * _H, 1), hpos: 0, hn: 0, init: false, crash: array_create(_n, -999),
        starved: 0, spoil_val: 0, cons_val: 0, trade: 0,
        tv: 0, tvr: array_create(max(1, data_bal("econ.trade.days", 7)), 0), tvh: 0, tvn: 0,         // Part B: trade value today, 7-day score ring
        cd: array_create(_n, 0), cd_max: 0,                                                       // days in a row at a price clamp
        // derived, never saved
        tg: array_create(_n, 0), mn: array_create(_n, 0), mx: array_create(_n, 0), dem: array_create(_n, 0), fw: array_create(_n, 0),
        made: array_create(_n, 0), drawn: array_create(_n, 0), pop: 0
    };
}

/// @function econ_town(town_id)
/// @returns {Struct|Undefined} The economy record of a town (read only outside scr_econ*), undefined before the first
///          daily update / `econ ensure`
function econ_town(_id) {
    if (!variable_global_exists("__ecs") || global.__ecs == undefined) return undefined;
    var _E = global.__ecs.towns[$ _id];
    return (_E != undefined && _E.init) ? _E : undefined;
}

/// @function econ_ready()
/// @returns {Bool} True once the stockpiles exist (warm-up done)
function econ_ready() { return global.__ecs.ready; }

/// What a town is made of today: standing plots by type, residents by job.
function econ_sim__ctx(_id) {
    var _c = { pop: 0, jobs: {}, ptype: {}, nplots: 0, shops: 0, treasury: 0, specs: [] };
    var _T = town_get(_id);
    if (_T == undefined) return _c;
    _c.specs = _T.specialisations;
    _c.treasury = _T.treasury;
    for (var _i = 0; _i < array_length(_T.plots); _i++) {
        var _P = _T.plots[_i];
        if (_P.state != PlotState.BUILT && _P.state != PlotState.DAMAGED) continue;
        var _t = _P.def.type;
        _c.ptype[$ _t] = (_c.ptype[$ _t] ?? 0) + 1;
        _c.nplots += 1;
    }
    var _L = npc_town_list(_id);
    for (var _j = 0; _j < array_length(_L); _j++) {
        var _n = _L[_j];
        if (_n.dead) continue;
        _c.pop += 1;
        _c.jobs[$ _n.job] = (_c.jobs[$ _n.job] ?? 0) + 1;
    }
    _c.shops = max(1, (_c.ptype[$ "general_store"] ?? 0) + (_c.ptype[$ "smithy"] ?? 0) + (_c.ptype[$ "alchemist"] ?? 0) + (_c.ptype[$ "stall"] ?? 0));
    return _c;
}

function econ_sim__plots(_c, _types) {
    var _s = 0;
    for (var _i = 0; _i < array_length(_types); _i++) _s += _c.ptype[$ _types[_i]] ?? 0;
    return _s;
}

function econ_sim__jobs(_c, _names) {
    var _s = 0;
    for (var _i = 0; _i < array_length(_names); _i++) _s += _c.jobs[$ _names[_i]] ?? 0;
    return _s;
}

/// A row can make its goods in this town (plots stand, someone works there).
function econ_sim__row_open(_c, _r) {
    if (array_length(_r.plots) > 0 && econ_sim__plots(_c, _r.plots) == 0) return false;
    if (array_length(_r.job_names) > 0 && econ_sim__jobs(_c, _r.job_names) <= 0) return false;
    return true;
}

function econ_sim__capable(_c, _gi) {
    var _G = global.__ecs;
    for (var _i = 0; _i < array_length(_G.rows); _i++) {
        var _r = _G.rows[_i];
        var _hit = false;
        for (var _o = 0; _o < array_length(_r.outs); _o++) if (_r.outs[_o][0] == _gi) _hit = true;
        if (_hit && econ_sim__row_open(_c, _r)) return true;
    }
    return false;
}

/// Share of the food bill each food good carries: only goods the town can make count, the rest is renormalised.
function econ_sim__food_weights(_E, _c) {
    var _G = global.__ecs;
    var _n = array_length(_G.goods);
    var _tot = 0;
    var _grain = econ_good_index("grain");
    var _food = econ_good_index("food");
    for (var _i = 0; _i < _n; _i++) {
        _E.fw[_i] = 0;
        if (!_G.is_food[_i]) continue;
        var _ok = (_i == _food) ? econ_sim__capable(_c, _grain) : econ_sim__capable(_c, _i);
        if (_ok) { _E.fw[_i] = _G.food_split[_i]; _tot += _E.fw[_i]; }
    }
    if (_tot > 0) for (var _k = 0; _k < _n; _k++) _E.fw[_k] /= _tot;
}

function econ_sim__event_factor(_E, _kind, _gi) {
    var _f = 1;
    for (var _i = 0; _i < array_length(_E.ev); _i++) if (_E.ev[_i].kind == _kind && _E.ev[_i].g == _gi) _f *= _E.ev[_i].factor;
    return _f;
}

/// Writes tg / mn / mx from the planned demand and the smoothed use.
function econ_sim__limits(_E, _c) {
    var _G = global.__ecs;
    var _B = _G.bal;
    var _n = array_length(_G.goods);
    for (var _i = 0; _i < _n; _i++) _E.dem[_i] = 0;
    econ_sim__food_weights(_E, _c);
    for (var _f = 0; _f < _n; _f++) if (_E.fw[_f] > 0) _E.dem[_f] += _c.pop * _B.per_person * _E.fw[_f];
    for (var _k = 0; _k < array_length(_G.consume); _k++) {
        var _r = _G.consume[_k];
        var _cnt = 0;
        switch (_r.per) {
            case "pop": _cnt = _c.pop; break;
            case "workers": _cnt = _c.pop - (_c.jobs[$ "guard"] ?? 0); break;
            case "plots": _cnt = _c.nplots; break;
            case "jobs": _cnt = econ_sim__jobs(_c, _r.jobs); break;
            case "plot_types": _cnt = econ_sim__plots(_c, _r.plot_types); break;
        }
        _E.dem[_r.g] += _cnt * _r.rate;
    }
    for (var _e = 0; _e < array_length(_E.ev); _e++) if (_E.ev[_e].kind == "demand") _E.dem[_E.ev[_e].g] *= _E.ev[_e].factor;
    for (var _g = 0; _g < _n; _g++) {
        var _t = max(_B.min_target, _B.days * max(_E.dem[_g], _E.use[_g]));
        _E.tg[_g] = _t;
        _E.mn[_g] = _t * _B.min_frac;
        _E.mx[_g] = _t * _B.max_frac;
    }
    _E.pop = _c.pop;
}

function econ_sim__run_row(_E, _r, _cap, _eff) {
    var _x = _cap;
    for (var _i = 0; _i < array_length(_r.ins); _i++) _x = min(_x, _E.stock[_r.ins[_i][0]] / _r.ins[_i][1]);
    // the row runs while ANY output has room (KI-052): a mine with full ore still digs for coal, a forge with full
    // tools still makes armour; every output is capped at its max (the surplus is not made)
    var _room = 0;
    for (var _m = 0; _m < array_length(_r.outs); _m++) {
        var _q = _r.outs[_m][1] * _eff;
        if (_q > 0) _room = max(_room, max(0, _E.mx[_r.outs[_m][0]] - _E.stock[_r.outs[_m][0]]) / _q);
    }
    _x = min(_x, _room);
    if (_x <= 0) return;
    for (var _a = 0; _a < array_length(_r.ins); _a++) {
        var _gi = _r.ins[_a][0];
        _E.stock[_gi] -= _x * _r.ins[_a][1];
        _E.drawn[_gi] += _x * _r.ins[_a][1];
    }
    for (var _o = 0; _o < array_length(_r.outs); _o++) {
        var _go = _r.outs[_o][0];
        var _add = min(_x * _r.outs[_o][1] * _eff, max(0, _E.mx[_go] - _E.stock[_go]));
        _E.stock[_go] += _add;
        _E.made[_go] += _add;
    }
}

/// @function econ_sim_step(E, ctx, season, live)
/// @description One game day of one town: spoilage, production, consumption, background trade, prices, shortages. Pure
///              apart from events emitted when `live`. Mirror of World.day() in tools/econ_check.py.
function econ_sim_step(_E, _c, _season, _live) {
    var _G = global.__ecs;
    var _B = _G.bal;
    var _n = array_length(_G.goods);
    if (_live) {
        for (var _k = array_length(_E.ev) - 1; _k >= 0; _k--) {
            _E.ev[_k].left -= 1;
            if (_E.ev[_k].left < 0) array_delete(_E.ev, _k, 1);
        }
    }
    econ_sim__limits(_E, _c);
    if (!_E.init) {
        _E.init = true;
        for (var _i = 0; _i < _n; _i++) _E.stock[_i] = _E.tg[_i] * _B.start_frac;
    }
    // spoilage (value is a loss of the town)
    for (var _s = 0; _s < _n; _s++) {
        var _g = _G.goods[_s];
        if (_g.perish > 0 && _E.stock[_s] > 0) {
            var _lost = _E.stock[_s] * _g.perish;
            _E.stock[_s] -= _lost;
            _E.spoil_val += _lost * _g.base * _B.spoil_charge;
        }
        _E.drawn[_s] = 0;
        _E.made[_s] = 0;
    }
    // production
    for (var _ri = 0; _ri < array_length(_G.rows); _ri++) {
        var _r = _G.rows[_ri];
        var _sm = _r.season[clamp(_season, 0, array_length(_r.season) - 1)];
        var _spec = (_r.spec != "" && array_contains(_c.specs, _r.spec)) ? 1 + _G.spec_bonus : 1;
        var _ev = 1;
        for (var _o = 0; _o < array_length(_r.outs); _o++) _ev *= econ_sim__event_factor(_E, "prod", _r.outs[_o][0]);
        var _plots = econ_sim__plots(_c, _r.plots);
        if (!(array_length(_r.plots) > 0 && _plots == 0)) {
            var _eff = 0;
            for (var _j = 0; _j < array_length(_r.job_names); _j++) _eff += (_c.jobs[$ _r.job_names[_j]] ?? 0) * _r.jobs[$ _r.job_names[_j]];
            var _cap;
            if (_r.per_plot >= 0) {
                var _ratio = (array_length(_r.job_names) > 0) ? min(1, _eff / max(1, _plots * _r.worker_cap)) : 1;
                _cap = _r.per_plot * _plots * _ratio * _sm * _spec * _ev;
            } else {
                var _ratio2 = min(1, _eff / max(1, _c.pop * _r.worker_share));
                _cap = _r.per_pop * _c.pop * _ratio2 * _sm * _spec * _ev;
            }
            var _cx = _E[$ "capx"];                                       // Step 51c: a daily limit set from outside (the forest)
            if (_cx != undefined && array_length(_r.outs) > 0) {
                var _lim = _cx[$ string(_r.outs[0][0])];
                if (_lim != undefined) _cap = min(_cap, _lim);
            }
            econ_sim__run_row(_E, _r, _cap, 1);
        }
        if (_r.fb_eff > 0 && array_length(_r.ins) > 0) econ_sim__run_row(_E, _r, _r.fb_per_pop * _c.pop, _r.fb_eff);
    }
    // consumption
    var _short = 0;
    var _cons = 0;
    for (var _d = 0; _d < _n; _d++) {
        var _need = _E.dem[_d];
        if (_G.is_food[_d] && _need <= 0) continue;
        var _take = min(_E.stock[_d], _need);
        _E.stock[_d] -= _take;
        _E.drawn[_d] += _take;
        _cons += _take * _G.goods[_d].base * _E.pm[_d];
        if (_G.is_food[_d]) _short += _need - _take;
    }
    for (var _fo = 0; _fo < array_length(_G.food_order) && _short > 0.000000001; _fo++) {
        var _gi = _G.food_order[_fo];
        var _fe = _G.food_eff[_gi];
        var _units = min(_E.stock[_gi], _short / _fe);
        _E.stock[_gi] -= _units;
        _E.drawn[_gi] += _units;
        _short -= _units * _fe;
    }
    _E.starved = max(0, _short);
    _E.cons_val = _cons;
    // background trade: a stand-in for caravans (Step 50 part B switches it off), never for food
    if (_B.trickle_on) {
        for (var _t = 0; _t < _n; _t++) {
            if (_G.is_food[_t]) continue;
            var _gap = max(0, _E.dem[_t] - _E.made[_t]);
            if ((_gap > 0 || _E.use[_t] > 0.01) && _E.stock[_t] < _E.tg[_t]) {
                _E.stock[_t] += min(_E.tg[_t] - _E.stock[_t], max(_gap * _B.trickle_frac, (_E.tg[_t] - _E.stock[_t]) * _B.trickle_refill));
            }
        }
    }
    // use average, price, shortage
    for (var _p = 0; _p < _n; _p++) {
        _E.use[_p] += _B.use_smooth * (_E.drawn[_p] - _E.use[_p]);
        var _rt = (_E.tg[_p] > 0) ? _E.stock[_p] / _E.tg[_p] : 1;
        _rt = min(_rt, _B.max_frac);
        if (_E.dem[_p] <= 0 && _E.use[_p] < 0.05 && !econ_sim__capable(_c, _p)) _rt = 1;
        _E.mult[_p] = econ_price_step(_E.mult[_p], econ_scarcity(_rt));
        _E.pm[_p] = clamp(_E.mult[_p] * econ_sim__event_factor(_E, "price", _p), _B.sc_min, _B.sc_max);
        if (_live) {
            var _at = _E.pm[_p] <= _B.sc_min + 0.0001 || _E.pm[_p] >= _B.sc_max - 0.0001;
            _E.cd[_p] = _at ? _E.cd[_p] + 1 : 0;
            _E.cd_max = max(_E.cd_max, _E.cd[_p]);
        }
        var _was = _E.short[_p];
        _E.short[_p] = (_E.stock[_p] < _E.mn[_p]) ? _was + 1 : 0;
        if (_live) {
            if (_was == 0 && _E.short[_p] == 1) econ_sim__emit_short("econ_shortage_started", _E.id, _G.goods[_p].id);
            else if (_was > 0 && _E.short[_p] == 0) econ_sim__emit_short("econ_shortage_ended", _E.id, _G.goods[_p].id);
        }
    }
}

function econ_sim__emit_short(_name, _town, _good) {
    var _pl = evt_scratch();
    _pl.town_id = _town; _pl.good = _good;
    evt_emit(_name, _pl);
}

/// Pushes today's multipliers into the 30-day ring and announces price crashes.
function econ_sim__record(_E, _day, _live) {
    var _G = global.__ecs;
    var _H = _G.bal.hist;
    var _n = array_length(_G.goods);
    for (var _g = 0; _g < _n; _g++) {
        if (_live && _E.hn >= 3) {
            var _prev = _E.hist[_g * _H + ((_E.hpos - 3 + _H * 2) mod _H)];
            if (_prev > 0 && _E.pm[_g] / _prev <= 0.75 && _day - _E.crash[_g] >= 10) {
                _E.crash[_g] = _day;
                var _pl = evt_scratch();
                _pl.town_id = _E.id; _pl.good = _G.goods[_g].id; _pl.mult = _E.pm[_g] / _prev;
                evt_emit("econ_price_crash", _pl);
            }
        }
        _E.hist[_g * _H + _E.hpos] = _E.pm[_g];
    }
    _E.hpos = (_E.hpos + 1) mod _H;
    _E.hn = min(_H, _E.hn + 1);
}

// =====================================================================================
// Public stockpile and price API
// =====================================================================================

/// @function econ_stock(town_id, good_id)
/// @returns {Real} Units in the town stockpile (0 before the economy is ready)
function econ_stock(_town, _good) {
    var _E = econ_town(_town);
    var _g = econ_good_index(_good);
    return (_E == undefined || _g < 0) ? 0 : _E.stock[_g];
}

/// @function econ_limits(town_id, good_id)
/// @returns {Struct|Undefined} {stock, min, target, max}
function econ_limits(_town, _good) {
    var _E = econ_town(_town);
    var _g = econ_good_index(_good);
    if (_E == undefined || _g < 0) return undefined;
    return { stock: _E.stock[_g], min: _E.mn[_g], target: _E.tg[_g], max: _E.mx[_g] };
}

/// @function econ_region_index(town_id)
/// @returns {Real} balance economy.region_index of the town's region (1 when unlisted)
function econ_region_index(_town) {
    var _E = global.__ecs.towns[$ _town];
    var _r = (_E == undefined) ? "" : _E.region;
    return (_r == "") ? 1 : data_bal("economy.region_index." + _r, 1);
}

/// @function econ_sdm(town_id, item_def_id)
/// @description The supply-and-demand multiplier Step 35's price formula multiplies into its `region` term (shop_price_factors).
///              1 when the economy is not ready, the town is unknown or the item belongs to no good.
/// @returns {Real}
function econ_sdm(_town, _def_id) {
    var _E = econ_town(_town);
    if (_E == undefined) return 1;
    var _h = econ_good_of_item(_def_id);
    return (_h == undefined) ? 1 : _E.pm[_h[0]];
}

/// @function econ_price(town_id, good_id)
/// @returns {Real} Crowns for one unit: base x region index x multiplier (hard clamps 0.5 .. 3.0 on the multiplier)
function econ_price(_town, _good) {
    var _g = econ_good_index(_good);
    if (_g < 0) return 0;
    var _E = econ_town(_town);
    var _m = (_E == undefined) ? 1 : _E.pm[_g];
    return global.__ecs.goods[_g].base * econ_region_index(_town) * _m;
}

/// @function econ_output_add(town_id, good_id, units, [source])
/// @description Public interface for activities and crafters (Steps 66-70): adds units to a town stockpile.
/// @returns {Bool}
function econ_output_add(_town, _good, _units, _source = "") {
    var _E = econ_town(_town);
    var _g = econ_good_index(_good);
    if (_E == undefined || _g < 0 || _units <= 0) return false;
    _E.stock[_g] += _units;
    return true;
}

/// @function econ_consume(town_id, good_id, units, [source])
/// @description Takes up to `units` from a town stockpile.
/// @returns {Real} Units actually taken
function econ_consume(_town, _good, _units, _source = "") {
    var _E = econ_town(_town);
    var _g = econ_good_index(_good);
    if (_E == undefined || _g < 0 || _units <= 0) return 0;
    var _t = min(_units, _E.stock[_g]);
    _E.stock[_g] -= _t;
    return _t;
}

/// @function econ_stock_set(town_id, good_id, units)
/// @description Dev and tests.
/// @returns {Bool}
function econ_stock_set(_town, _good, _units) {
    var _E = econ_town(_town);
    var _g = econ_good_index(_good);
    if (_E == undefined || _g < 0) return false;
    _E.stock[_g] = max(0, _units);
    return true;
}

/// @function econ_history(town_id, good_id)
/// @returns {Array} Up to 30 daily multipliers, oldest first
function econ_history(_town, _good) {
    var _E = econ_town(_town);
    var _g = econ_good_index(_good);
    var _out = [];
    if (_E == undefined || _g < 0) return _out;
    var _H = global.__ecs.bal.hist;
    for (var _i = 0; _i < _E.hn; _i++) array_push(_out, _E.hist[_g * _H + ((_E.hpos - _E.hn + _i + _H * 2) mod _H)]);
    return _out;
}

/// @function econ_shortages(town_id)
/// @returns {Array<String>} Good ids below their minimum
function econ_shortages(_town) {
    var _E = econ_town(_town);
    var _out = [];
    if (_E == undefined) return _out;
    for (var _g = 0; _g < array_length(_E.short); _g++) if (_E.short[_g] > 0) array_push(_out, global.__ecs.goods[_g].id);
    return _out;
}

/// @function econ_blocked(town_id, good_id)
/// @returns {Bool} A blockade stops outside supply of this good (Part B caravans read it)
function econ_blocked(_town, _good) {
    var _E = econ_town(_town);
    var _g = econ_good_index(_good);
    if (_E == undefined || _g < 0) return false;
    for (var _i = 0; _i < array_length(_E.ev); _i++) if (_E.ev[_i].blocked && _E.ev[_i].g == _g) return true;
    return false;
}

// =====================================================================================
// Scarcity events
// =====================================================================================

/// @function econ_event_def(type)
/// @returns {Struct|Undefined}
function econ_event_def(_type) {
    var _L = global.__ecs.ev_defs;
    for (var _i = 0; _i < array_length(_L); _i++) if (_L[_i].type == _type) return _L[_i];
    return undefined;
}

/// @function econ_event_start(type, town_id, good_id, [factor], [days])
/// @description Starts a scarcity event (blight, drought, blockade, festival_demand, rebuild_demand). Steps 53 and 54 call this.
///              Factor and days default to the data row. One event per town and good.
/// @returns {String} "" or why not
function econ_event_start(_type, _town, _good, _factor = undefined, _days = undefined) {
    var _G = global.__ecs;
    var _def = econ_event_def(_type);
    if (_def == undefined) return "unknown event type";
    var _E = econ_town(_town);
    if (_E == undefined) return "the economy of that town is not running";
    var _g = econ_good_index(_good);
    if (_g < 0) return "unknown good";
    for (var _i = 0; _i < array_length(_E.ev); _i++) if (_E.ev[_i].g == _g) return "that good already has an event there";
    var _d = (_days == undefined) ? floor((_def.dmin + _def.dmax) / 2) : max(1, floor(_days));
    array_push(_E.ev, { type: _type, kind: _def.kind, g: _g, factor: (_factor == undefined) ? _def.factor : _factor, left: _d, blocked: _def.blocked });
    _G.stats.events += 1;
    var _T = town_get(_town);
    if (_T != undefined) town_log(_T, _type + ": " + _G.goods[_g].id + " for " + string(_d) + " days");
    return "";
}

/// Once a day: per region, one seeded draw decides whether something happens, and what, where and for how long.
function econ_sim__roll_events(_day) {
    var _G = global.__ecs;
    if (!_G.bal.ev_on || _G.ev_total_w <= 0) return;
    for (var _r = 0; _r < array_length(_G.regions); _r++) {
        var _reg = _G.regions[_r];
        var _rh = rng_string_hash(_reg);
        if (rng_hash01(_rh, _day, ECON_SALT) >= _G.bal.ev_p) continue;
        var _pick = rng_hash01(_rh, _day, ECON_SALT + 1) * _G.ev_total_w;
        var _def = undefined;
        for (var _i = 0; _i < array_length(_G.ev_defs) && _def == undefined; _i++) {
            _pick -= _G.ev_defs[_i].w;
            if (_pick < 0) _def = _G.ev_defs[_i];
        }
        if (_def == undefined) _def = _G.ev_defs[array_length(_G.ev_defs) - 1];
        var _list = _G.by_region[$ _reg];
        if (array_length(_list) == 0 || array_length(_def.goods) == 0) continue;
        var _town = _list[min(array_length(_list) - 1, floor(rng_hash01(_rh, _day, ECON_SALT + 2) * array_length(_list)))];
        var _good = _def.goods[min(array_length(_def.goods) - 1, floor(rng_hash01(_rh, _day, ECON_SALT + 3) * array_length(_def.goods)))];
        var _days = _def.dmin + floor(rng_hash01(_rh, _day, ECON_SALT + 4) * (_def.dmax - _def.dmin + 1));
        econ_event_start(_def.type, _town, _G.goods[_good].id, undefined, _days);
    }
}

// =====================================================================================
// Daily hook (Sim order band 300), sliced over frames
// =====================================================================================

/// Creates every town's record (once), groups towns by region and runs the warm-up.
function econ_sim__prepare() {
    var _G = global.__ecs;
    if (array_length(_G.order) == 0) {
        var _tw = town_ids();
        for (var _t = 0; _t < array_length(_tw); _t++) array_push(_G.order, _tw[_t]);
        array_sort(_G.order, true);
    }
    _G.regions = [];
    _G.by_region = {};
    for (var _i = 0; _i < array_length(_G.order); _i++) {
        var _id = _G.order[_i];
        var _T = town_get(_id);
        if (_T == undefined) continue;
        var _E = _G.towns[$ _id];
        if (_E == undefined) { _E = econ_sim__new_state(_id); _G.towns[$ _id] = _E; }
        _E.region = chron_region_of(_T);
        if (_E.region == "") _E.region = "none";
        if (_G.by_region[$ _E.region] == undefined) { _G.by_region[$ _E.region] = []; array_push(_G.regions, _E.region); }
        array_push(_G.by_region[$ _E.region], _id);
    }
    array_sort(_G.regions, true);
}

/// Runs the start-up days of one town (no events, no history), then neutral prices.
function econ_sim__warm_town(_id, _season, _day) {
    var _G = global.__ecs;
    var _E = _G.towns[$ _id];
    if (_E == undefined || _E.init) return;
    var _c = econ_sim__ctx(_id);
    for (var _k = 0; _k < _G.bal.warm; _k++) econ_sim_step(_E, _c, _season, false);
    var _n = array_length(_G.goods);
    for (var _g = 0; _g < _n; _g++) { _E.mult[_g] = 1; _E.pm[_g] = 1; _E.short[_g] = 0; }
    _E.spoil_val = 0;
    var _H = _G.bal.hist;
    for (var _h = 0; _h < array_length(_E.hist); _h++) _E.hist[_h] = 1;
    _E.hpos = 0;
    _E.hn = 0;
}

/// @function econ_ensure([season], [day])
/// @description Creates the stockpiles now (warm-up of every town in one go). Console `econ ensure` and the tests; the
///              daily hook does the same in slices.
function econ_ensure(_season = -1, _day = -1) {
    var _G = global.__ecs;
    if (_G.ready) return;
    econ_sim__prepare();
    var _d = (_day >= 0) ? _day : clock_day_index();
    var _s = (_season >= 0) ? _season : ((_d div CLOCK_SEASON_DAYS) mod CLOCK_SEASONS);
    for (var _i = 0; _i < array_length(_G.order); _i++) econ_sim__warm_town(_G.order[_i], _s, _d);
    _G.ready = true;
    _G.last_day = _d - 1;
    if (_G.money0 < 0) _G.money0 = econ_money_supply();
}

function econ_sim__day_hook(_now, _state) {
    var _G = global.__ecs;
    var _t0 = get_timer();
    var _day = _now div CLOCK_DAY;
    var _season = (_day div CLOCK_SEASON_DAYS) mod CLOCK_SEASONS;
    if (_state[$ "ph"] == undefined) {
        if (_day <= _G.last_day && _G.ready) return true;
        _state.ph = _G.ready ? 1 : 0;
        _state.i = 0;
        if (array_length(town_ids()) == 0) return true;
    }
    var _done_slice = 0;
    if (_state.ph == 0) {
        if (_state.i == 0) econ_sim__prepare();
        while (_state.i < array_length(_G.order) && _done_slice < _G.bal.slice) {
            econ_sim__warm_town(_G.order[_state.i], _season, _day);
            _state.i += 1;
            _done_slice += 1;
        }
        if (_state.i < array_length(_G.order)) { _G.tick_ms += (get_timer() - _t0) / 1000; return false; }
        _G.ready = true;
        _G.last_day = _day - 1;
        if (_G.money0 < 0) _G.money0 = econ_money_supply();
        _state.ph = 1;
        _state.i = 0;
        _G.tick_ms += (get_timer() - _t0) / 1000;
        return false;
    }
    if (_state.ph == 1) {
        while (_state.i < array_length(_G.order) && _done_slice < _G.bal.slice) {
            econ_sim__update_town(_G.order[_state.i], _day, _season);
            _state.i += 1;
            _done_slice += 1;
        }
        if (_state.i < array_length(_G.order)) { _G.tick_ms += (get_timer() - _t0) / 1000; return false; }
        _state.ph = 2;
    }
    econ_sim__roll_events(_day);
    econ_trade_day(_day, _now);                                       // Part B: danger, requests, couriers, new caravans
    econ_sim__cpi_day(_day);
    _G.last_day = _day;
    _G.ledger.day_f = 0;
    _G.ledger.day_s = 0;
    _G.last_ms = _G.tick_ms + (get_timer() - _t0) / 1000;
    _G.tick_ms = 0;
    return true;
}

/// One town, one day: context, step, spoilage cost, history, summary event.
function econ_sim__update_town(_id, _day, _season) {
    var _G = global.__ecs;
    var _E = _G.towns[$ _id];
    var _T = town_get(_id);
    if (_E == undefined || _T == undefined) return;
    var _c = econ_sim__ctx(_id);
    _E.spoil_val = 0;
    econ_sim_step(_E, _c, _season, true);
    var _loss = min(max(0, _T.treasury), floor(_E.spoil_val));
    if (_loss > 0) { _T.treasury -= _loss; econ_ledger_post("sink", "spoilage", _loss); }
    econ_sim__record(_E, _day, true);
    var _tv = _E.tv;                                                  // Step 51: the day's trade value (the tax base)
    econ_trade_close_day(_E);                                         // Part B: yesterday's trade into the 7-day score
    var _pl = evt_scratch();
    _pl.town_id = _id; _pl.trade_score = _E.trade; _pl.shortages = econ_shortages(_id); _pl.trade_value = _tv;
    var _ti = econ_good_index("timber");
    _pl.timber_made = (_ti >= 0) ? _E.made[_ti] : 0;                  // Step 51c: the forest fells this many logs' worth
    var _oi = econ_good_index("ore");
    _pl.ore_made = (_oi >= 0) ? _E.made[_oi] : 0;                     // Step 51d: the mine digs this much out of its reserve
    evt_emit("econ_day_summary", _pl);
}

// =====================================================================================
// Prices of the whole basket: CPI and the inflation guard
// =====================================================================================

/// @function econ_cpi_now()
/// @description Mean price multiplier of the basket goods over every town (1.0 = neutral).
/// @returns {Real}
function econ_cpi_now() {
    var _G = global.__ecs;
    var _sum = 0;
    var _n = 0;
    for (var _i = 0; _i < array_length(_G.order); _i++) {
        var _E = _G.towns[$ _G.order[_i]];
        if (_E == undefined || !_E.init) continue;
        for (var _b = 0; _b < array_length(_G.basket); _b++) { _sum += _E.pm[_G.basket[_b]]; _n += 1; }
    }
    return (_n == 0) ? 1 : _sum / _n;
}

function econ_sim__cpi_day(_day) {
    var _G = global.__ecs;
    array_push(_G.cpi_ring, econ_cpi_now());
    while (array_length(_G.cpi_ring) > 30) array_delete(_G.cpi_ring, 0, 1);
    var _s = 0;
    for (var _i = 0; _i < array_length(_G.cpi_ring); _i++) _s += _G.cpi_ring[_i];
    _G.cpi = _s / max(1, array_length(_G.cpi_ring));
    econ_inflation_guard(_day);
}

/// @function econ_inflation_guard(day)
/// @description Weekly: when the 30-day CPI is more than 25 % from its baseline, nudge loot gold (or, at its limit, the sink
///              rate) by 5 % towards it, until it is within 10 %. Logged to the Chronicle. The hard price clamps never move.
function econ_inflation_guard(_day) {
    var _G = global.__ecs;
    var _B = _G.bal;
    if (array_length(_G.cpi_ring) < 30) return;
    var _dev = _G.cpi / max(0.01, _G.cpi_base) - 1;
    if (abs(_dev) > _B.inf_band) _G.adjusting = true;
    else if (abs(_dev) <= _B.inf_target) _G.adjusting = false;
    if (!_G.adjusting || _day - _G.last_adjust < _B.inf_period) return;
    _G.last_adjust = _day;
    var _dir = (_dev > 0) ? -1 : 1;          // prices too high: less money in (loot down, sinks up)
    var _lm = _G.loot_mult * (1 + _dir * _B.inf_step);
    if (_lm >= _B.inf_min && _lm <= _B.inf_max) _G.loot_mult = _lm;
    else _G.sink_rate = clamp(_G.sink_rate * (1 - _dir * _B.inf_step), _B.inf_min, _B.inf_max);
    _G.stats.adjusts += 1;
    chron_add("econ", "", "", "chron.econ.policy", [round(_dev * 100), round(_G.loot_mult * 100), round(_G.sink_rate * 100)], 0.2);
}

/// @function econ_loot_gold_mult()
/// @returns {Real} Multiplier on gold from monster loot (the inflation guard moves it)
function econ_loot_gold_mult() { return global.__ecs.loot_mult; }

/// @function econ_sink_rate()
/// @returns {Real} Multiplier on money sinks such as repair fees (the inflation guard moves it)
function econ_sink_rate() { return global.__ecs.sink_rate; }

// =====================================================================================
// Money ledger
// =====================================================================================

/// @function econ_ledger_post(kind, account, amount)
/// @description Records crowns entering ("faucet") or leaving ("sink") the economy. Transfers between people, treasuries
///              and shops are not posted. Steps 51 and 57 post their payouts and fees through this.
function econ_ledger_post(_kind, _account, _amount) {
    var _L = global.__ecs.ledger;
    var _a = max(0, floor(_amount));
    if (_a <= 0) return;
    if (_kind == "faucet") { _L.f[$ _account] = (_L.f[$ _account] ?? 0) + _a; _L.nf += _a; _L.day_f += _a; }
    else { _L.s[$ _account] = (_L.s[$ _account] ?? 0) + _a; _L.ns += _a; _L.day_s += _a; }
}

/// @function econ_ledger_totals()
/// @returns {Struct} {faucets, sinks, net, f (by account), s (by account)}
function econ_ledger_totals() {
    var _L = global.__ecs.ledger;
    return { faucets: _L.nf, sinks: _L.ns, net: _L.nf - _L.ns, f: _L.f, s: _L.s };
}

/// @function econ_money_supply()
/// @description Crowns in treasuries, people's purses, the hero's purse and guild escrow (Step 57).
/// @returns {Real}
function econ_money_supply() {
    var _sum = econ_gold();
    var _ids = town_ids();
    for (var _t = 0; _t < array_length(_ids); _t++) {
        var _T = town_get(_ids[_t]);
        _sum += _T.treasury;
        var _L = npc_town_list(_ids[_t]);
        for (var _i = 0; _i < array_length(_L); _i++) if (!_L[_i].dead) _sum += _L[_i].gold;
    }
    if (variable_global_exists("__qgen") && global.__qgen != undefined) _sum += quest_post_escrow_total();    // Step 57: escrow is a transfer
    return _sum;
}

/// The hero's purse: loot, quests and remains bring crowns in, repairs, travel and death take them out. Shop trades
/// are transfers.
function econ_sim__on_currency(_p) {
    var _r = _p.reason;
    if (_r == "shop_buy" || _r == "shop_sell" || _r == "shop_buyback" || _r == "econ_request" || _r == "guild_escrow") return;     // transfers (Step 57: guild escrow payouts)
    if (_p.delta > 0) econ_ledger_post("faucet", (_r == "") ? "other" : _r, _p.delta);
    else if (_p.delta < 0) econ_ledger_post("sink", (_r == "shop_repair") ? "repair_fee" : ((_r == "") ? "other" : _r), -_p.delta);
}

// =====================================================================================
// Player trades move the stockpile
// =====================================================================================

function econ_sim__on_tx(_rec) {
    var _E = econ_town(_rec.town);
    if (_E == undefined) return;
    var _h = econ_good_of_item(_rec.def);
    if (_h == undefined) return;
    var _u = _rec.qty * _h[1];
    if (_rec.side == "sell") { _E.stock[_h[0]] += _u; econ_trade_on_sale(_rec, _h[0], _u); }      // Part B: an open request pays more
    else _E.stock[_h[0]] = max(0, _E.stock[_h[0]] - _u);              // buy and buyback take units out
}

/// @function econ_shop_regen(shop_def)
/// @description Crowns a shopkeeper's budget refills per day: the town's trade income share, at most 10 % of the budget
///              maximum and at least a quarter of that cap. Shops without a town (tests) get the cap.
/// @returns {Real}
function econ_shop_regen(_d) {
    var _cap = floor(shop_budget_max(_d) * data_bal("econ.shop.regen_cap", 0.10));
    var _E = econ_town(string(data_get(_d, "town", "")));
    if (_E == undefined) return _cap;
    var _c = econ_sim__ctx(_E.id);
    var _share = _E.cons_val / max(1, _c.shops);
    return clamp(floor(_share), floor(_cap * data_bal("econ.shop.floor_share", 0.25)), _cap);
}

// =====================================================================================
// Metrics (simrun)
// =====================================================================================

function econ_sim__metric_short() {
    var _G = global.__ecs;
    var _n = 0;
    for (var _i = 0; _i < array_length(_G.order); _i++) {
        var _E = _G.towns[$ _G.order[_i]];
        if (_E == undefined) continue;
        for (var _g = 0; _g < array_length(_E.short); _g++) if (_E.short[_g] > 0) _n += 1;
    }
    return _n;
}

function econ_sim__metric_unfed() {
    var _G = global.__ecs;
    var _pop = 0;
    var _bad = 0;
    for (var _i = 0; _i < array_length(_G.order); _i++) {
        var _E = _G.towns[$ _G.order[_i]];
        if (_E == undefined || !_E.init) continue;
        _pop += _E.pop;
        _bad += min(_E.pop, _E.starved);
    }
    return round(1000 * _bad / max(1, _pop)) / 10;
}

function econ_sim__metric_money() {
    var _G = global.__ecs;
    if (_G.money0 <= 0) return 0;
    return round(1000 * (econ_money_supply() / _G.money0 - 1)) / 10;
}

function econ_sim__metric_clamp() {
    var _G = global.__ecs;
    var _hi = 0;
    for (var _i = 0; _i < array_length(_G.order); _i++) {
        var _E = _G.towns[$ _G.order[_i]];
        if (_E != undefined && _E.init) _hi = max(_hi, _E.cd_max);
    }
    return _hi;
}

function econ_sim__metric_extreme() {
    var _G = global.__ecs;
    var _hi = 0;
    for (var _i = 0; _i < array_length(_G.order); _i++) {
        var _E = _G.towns[$ _G.order[_i]];
        if (_E == undefined || !_E.init) continue;
        for (var _g = 0; _g < array_length(_E.pm); _g++) _hi = max(_hi, _E.pm[_g], 1 / max(0.01, _E.pm[_g]));
    }
    return round(_hi * 100) / 100;
}

// =====================================================================================
// Save module `economy` v2 (order 140, after towns and npcs; v2 adds Part B: trade, trade ring, clamp days)
// =====================================================================================

function econ_sim__r2(_a, _p) {
    var _out = array_create(array_length(_a), 0);
    var _m = power(10, _p);
    for (var _i = 0; _i < array_length(_a); _i++) _out[_i] = round(_a[_i] * _m) / _m;
    return _out;
}

function econ_sim__save() {
    var _G = global.__ecs;
    var _ids = [];
    for (var _g = 0; _g < array_length(_G.goods); _g++) array_push(_ids, _G.goods[_g].id);
    var _towns = {};
    var _names = variable_struct_get_names(_G.towns);
    for (var _i = 0; _i < array_length(_names); _i++) {
        var _E = _G.towns[$ _names[_i]];
        if (!_E.init) continue;
        var _ev = [];
        for (var _e = 0; _e < array_length(_E.ev); _e++) array_push(_ev, [_E.ev[_e].type, _E.ev[_e].g, _E.ev[_e].factor, _E.ev[_e].left]);
        _towns[$ _names[_i]] = { s: econ_sim__r2(_E.stock, 3), m: econ_sim__r2(_E.mult, 5), u: econ_sim__r2(_E.use, 4), sh: _E.short, ev: _ev,
            h: econ_sim__r2(_E.hist, 4), hp: _E.hpos, hn: _E.hn, cr: _E.crash, st: round(_E.starved * 1000) / 1000, cv: round(_E.cons_val * 100) / 100,
            tv: round(_E.tv * 100) / 100, tr: econ_sim__r2(_E.tvr, 2), th: _E.tvh, tn: _E.tvn, sc: _E.trade, cd: _E.cd, cm: _E.cd_max };
    }
    return { gids: _ids, towns: _towns, ready: _G.ready, last_day: _G.last_day, cpi: econ_sim__r2(_G.cpi_ring, 5), base: _G.cpi_base,
             adj: _G.adjusting, last_adj: _G.last_adjust, loot: _G.loot_mult, sink: _G.sink_rate, ledger: util_deep_copy(_G.ledger),
             money0: _G.money0, trade: econ_trade_save() };
}

function econ_sim__load(_d, _bufs) {
    var _G = global.__ecs;
    _G.towns = {};
    _G.ready = false;
    _G.last_day = -1;
    _G.cpi_ring = [];
    _G.cpi = 1;
    _G.adjusting = false;
    _G.last_adjust = -999;
    _G.loot_mult = data_bal("econ.loot_gold_mult", 1.0);
    _G.sink_rate = data_bal("econ.sink_rate", 1.0);
    _G.ledger = { f: {}, s: {}, nf: 0, ns: 0, day_f: 0, day_s: 0 };
    _G.money0 = -1;
    if (!is_struct(_d)) { econ_trade_load(undefined, []); return; }   // new game: the daily hook builds everything
    var _n = array_length(_G.goods);
    var _H = _G.bal.hist;
    var _map = array_create(_n, -1);                                  // current index -> saved index
    var _gids = data_get(_d, "gids", []);
    for (var _g = 0; _g < _n; _g++) _map[_g] = array_get_index(_gids, _G.goods[_g].id);
    econ_sim__prepare();
    var _tw = data_get(_d, "towns", {});
    var _names = variable_struct_get_names(_tw);
    for (var _i = 0; _i < array_length(_names); _i++) {
        var _E = _G.towns[$ _names[_i]];
        var _s = _tw[$ _names[_i]];
        if (_E == undefined || !is_struct(_s)) continue;
        for (var _k = 0; _k < _n; _k++) {
            var _o = _map[_k];
            if (_o < 0) continue;
            _E.stock[_k] = _s.s[_o]; _E.mult[_k] = _s.m[_o]; _E.use[_k] = _s.u[_o]; _E.short[_k] = _s.sh[_o]; _E.crash[_k] = _s.cr[_o];
            _E.pm[_k] = _E.mult[_k];
            for (var _h = 0; _h < _H; _h++) _E.hist[_k * _H + _h] = _s.h[_o * _H + _h];
            var _cd = data_get(_s, "cd", undefined);
            _E.cd[_k] = (is_array(_cd) && _o < array_length(_cd)) ? _cd[_o] : 0;
        }
        _E.hpos = _s.hp; _E.hn = _s.hn; _E.starved = data_get(_s, "st", 0); _E.cons_val = data_get(_s, "cv", 0);
        _E.tv = data_get(_s, "tv", 0); _E.tvh = data_get(_s, "th", 0); _E.tvn = data_get(_s, "tn", 0); _E.trade = data_get(_s, "sc", 0);
        _E.cd_max = data_get(_s, "cm", 0);
        var _tr = data_get(_s, "tr", undefined);
        if (is_array(_tr) && array_length(_tr) == array_length(_E.tvr)) array_copy(_E.tvr, 0, _tr, 0, array_length(_tr));
        else { _E.tvh = 0; _E.tvn = 0; }
        for (var _e = 0; _e < array_length(_s.ev); _e++) {
            var _r = _s.ev[_e];
            var _def = econ_event_def(_r[0]);
            var _gi = (_r[1] >= 0 && _r[1] < array_length(_gids)) ? econ_good_index(_gids[_r[1]]) : -1;
            if (_def != undefined && _gi >= 0) array_push(_E.ev, { type: _r[0], kind: _def.kind, g: _gi, factor: _r[2], left: _r[3], blocked: _def.blocked });
        }
        _E.init = true;
        var _c = econ_sim__ctx(_names[_i]);
        econ_sim__limits(_E, _c);
        for (var _p = 0; _p < _n; _p++) _E.pm[_p] = clamp(_E.mult[_p] * econ_sim__event_factor(_E, "price", _p), _G.bal.sc_min, _G.bal.sc_max);
    }
    _G.ready = data_get(_d, "ready", false);
    _G.last_day = data_get(_d, "last_day", -1);
    _G.cpi_ring = data_get(_d, "cpi", []);
    _G.cpi_base = data_get(_d, "base", 1);
    var _s2 = 0;
    for (var _q = 0; _q < array_length(_G.cpi_ring); _q++) _s2 += _G.cpi_ring[_q];
    _G.cpi = (array_length(_G.cpi_ring) > 0) ? _s2 / array_length(_G.cpi_ring) : 1;
    _G.adjusting = data_get(_d, "adj", false);
    _G.last_adjust = data_get(_d, "last_adj", -999);
    _G.loot_mult = data_get(_d, "loot", _G.loot_mult);
    _G.sink_rate = data_get(_d, "sink", _G.sink_rate);
    var _lg = data_get(_d, "ledger", undefined);
    if (is_struct(_lg)) _G.ledger = util_deep_copy(_lg);
    _G.money0 = data_get(_d, "money0", -1);
    econ_trade_load(data_get(_d, "trade", undefined), _map);
}

/// @function econ_sim_hash()
/// @description Hash of every stockpile, multiplier, event and the ledger (split-run and save tests).
/// @returns {Real}
function econ_sim_hash() {
    var _G = global.__ecs;
    var _h = 17;
    for (var _i = 0; _i < array_length(_G.order); _i++) {
        var _E = _G.towns[$ _G.order[_i]];
        if (_E == undefined || !_E.init) continue;
        _h = rng_hash(_h, rng_string_hash(_E.id), 1);
        for (var _g = 0; _g < array_length(_E.stock); _g++) {
            _h = rng_hash(_h, round(_E.stock[_g] * 100), _g);
            _h = rng_hash(_h, round(_E.mult[_g] * 10000), _g + 100);
        }
        for (var _e = 0; _e < array_length(_E.ev); _e++) _h = rng_hash(_h, _E.ev[_e].g * 1000 + _E.ev[_e].left, 7);
        _h = rng_hash(_h, round(_E.trade * 10), round(_E.tv * 100));
    }
    _h = econ_trade_hash(_h);
    return rng_hash(_h, _G.ledger.nf, _G.ledger.ns);
}

/// @function econ_cap_set(town_id, good_id, units_per_day)
/// @description Step 51c: a daily production limit for the first output good of a row (the forest caps timber). A negative
///              value clears it. Not saved: the owner sets it again every day.
function econ_cap_set(_town, _good, _units) {
    var _E = econ_town(_town);
    var _g = econ_good_index(_good);
    if (_E == undefined || _g < 0) return;
    if (_E[$ "capx"] == undefined) _E.capx = {};
    if (_units < 0) variable_struct_remove(_E.capx, string(_g));
    else _E.capx[$ string(_g)] = _units;
}
