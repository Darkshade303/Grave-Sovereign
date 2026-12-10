/// scr_econ_trade (IDE folder Economy) — Step 50 part B: the road graph between towns, route danger, price memories,
/// the merchants' choice, caravans (loading -> travelling -> arrived -> returning), ambushes through the Step 45
/// resolver, requests, tariffs and the trade score. Docs: docs/systems/economy.md. Python model of the graph and of the
/// ambush odds: tools/econ_trade_check.py. Runtime state: global.__ectr (saved inside module `economy`).
/// No RNG streams: every roll is a hash of (world seed, caravan, leg, check) or of (town, neighbour, good, day).
/// Money moves between treasuries and purses only (transfers, never ledger entries).

#macro ECONTR_OWNER "econ_trade"
#macro ECONTR_SALT  0x5EC1
#macro ECONTR_ROAD  "econ_road"
#macro ECONTR_SRC   "caravan"
#macro ECONTR_WAGON "caravan_wagon"

/// Saved numbers: append only. AMBUSHED only lasts while an ambush is resolved.
enum CaravanState { LOADING, TRAVELLING, AMBUSHED, ARRIVED, RETURNING }

/// @function econ_trade_init()
/// @description Called by econ_sim_init (after sim_init, npc_init, npc_death_init and actor_interact_init).
function econ_trade_init() {
    var _B = {
        on: data_bal("econ.caravan.enabled", true), cap: data_bal("econ.caravan.cap", 40), per_town: data_bal("econ.caravan.per_town_by_tier", [1, 1, 2, 2, 3]),
        speed: data_bal("econ.caravan.speed_px_s", 32), wagon_units: data_bal("econ.caravan.wagon_units", 40),
        wagons: data_bal("econ.caravan.wagons_by_tier", [1, 1, 2, 3, 4]), g_min: data_bal("econ.caravan.guards_min", 2), g_max: data_bal("econ.caravan.guards_max", 6),
        guard_pay: data_bal("econ.caravan.guard_pay", 0.08), budget: data_bal("econ.caravan.budget_share", 0.2),
        load_min: data_bal("econ.caravan.load_min", 60), unload_min: data_bal("econ.caravan.unload_min", 60), rest_min: data_bal("econ.caravan.rest_min", 360),
        depart_hour: data_bal("econ.caravan.depart_hour", 6), min_value: data_bal("econ.caravan.min_cargo_value", 40),
        buy_on: data_bal("econ.caravan.buy_trips", true), reward_share: data_bal("econ.caravan.urgent_reward_share", 0.25),
        master_jobs: data_bal("econ.caravan.master_jobs", ["caravan_master"]), guard_jobs: data_bal("econ.caravan.guard_jobs", ["caravan_escort"]),
        max_days: data_bal("econ.route.max_days", 4), decimate: max(1, data_bal("econ.route.decimate", 6)), sample: max(1, data_bal("econ.route.sample_every", 8)),
        d_base: data_bal("econ.danger.base", 0.05), d_camp: data_bal("econ.danger.camp", 0.25), d_radius: data_bal("econ.danger.camp_radius", 120),
        d_cap: data_bal("econ.danger.camp_cap", 1.5), d_level: data_bal("econ.danger.level", 0.1),
        margin: data_bal("econ.merchant.min_margin", 0.15), n_base: data_bal("econ.merchant.noise_base", 0.05), n_day: data_bal("econ.merchant.noise_per_day", 0.02),
        risk_share: data_bal("econ.merchant.risk_share", 0.5),
        a_max: data_bal("econ.ambush.max", 0.5), threat_k: data_bal("econ.ambush.threat_k", 40), b_unit: max(1, data_bal("econ.ambush.bandit_unit", 40)),
        b_max: max(1, data_bal("econ.ambush.bandits_max", 8)), part_lo: data_bal("econ.ambush.partial_min", 0.3), part_hi: data_bal("econ.ambush.partial_max", 0.6),
        retry: max(10, data_bal("econ.ambush.retry_min", 60)),
        r_max: data_bal("econ.request.max_open", 3), r_mult: data_bal("econ.request.reward_mult", 1.25), r_days: data_bal("econ.request.days", 10),
        r_urg_food: data_bal("econ.request.urgency_food", 1.5), r_urg: data_bal("econ.request.urgency_other", 0.25),
        tv_target: data_bal("econ.trade.target_per_person", 0.6), tv_days: max(1, data_bal("econ.trade.days", 7)),
        courier_on: data_bal("econ.courier.enabled", true), courier_jobs: data_bal("econ.courier.jobs", ["courier"]),
        t_emp: data_bal("econ.tariff.empire", 0.05), t_lux: data_bal("econ.tariff.empire_luxury", 0.15),
        shop_free: data_bal("econ.shop.restock_free_frac", 0.25), road: max(0.1, data_bal("sim.road_speed", 1.25))
    };
    global.__ectr = {
        bal: _B, built: false, edges: {}, keys: [], by_town: {}, node_px: {}, camps: [],
        mem: {}, mem_ready: false, cvs: [], next_id: 1, crew: {}, rest: {}, req: {}, mods: [], log: [],
        stats: econ_trade__stats_new()
    };
    sim_action_register(ECONTR_ROAD, { start: econ_trade__road_start, position_at: econ_trade__road_pos });
    sim_source_register(ECONTR_SRC, { cap: _B.cap, valid: econ_trade__src_valid, allowed: econ_trade__src_allowed,
        materialise: econ_trade__src_mat, dematerialise: econ_trade__src_demat, gone: econ_trade__src_gone });
    sim_hook_register("econ_caravans", "coarse", 300, econ_trade__hook);
    evt_on("npc_died", ECONTR_OWNER, econ_trade__on_npc_died);
    actor_interact_handler_register("econ_loot_wagon", econ_trade__loot);
    sim_metric_register("econ caravans", function() { return array_length(global.__ectr.cvs); });
    sim_metric_register("econ trips done", function() { return global.__ectr.stats.done; });
    sim_metric_register("econ ambush loss % of trips", econ_trade__metric_loss);
    sim_metric_register("econ caravans past 2x ETA", econ_trade__metric_stuck);
    sim_metric_register("econ trades under the margin", function() { return global.__ectr.stats.margin_bad; });
    sim_metric_register("econ requests posted", function() { return global.__ectr.stats.posted; });
    sim_metric_register("econ requests filled", function() { return global.__ectr.stats.filled; });
    sim_metric_register("econ trade score avg", econ_trade__metric_score);
    sim_metric_register("econ no departure: no crew (town-days)", function() { return global.__ectr.stats.no_crew; });
    sim_metric_register("econ no departure: no profitable plan (town-days)", function() { return global.__ectr.stats.no_plan; });
    sim_metric_register("econ no departure: caravan limit (town-days)", function() { return global.__ectr.stats.at_cap; });
    sim_metric_register("econ buying trips", function() { return global.__ectr.stats.buy_trips; });
    sim_metric_register("econ crew rewards (crowns)", function() { return global.__ectr.stats.crew_reward; });
}

function econ_trade__stats_new() {
    return { trips: 0, departed: 0, arrived: 0, done: 0, ended: 0, lost_trips: 0, ambushes: 0, partial: 0, destroyed: 0, looted: 0,
             abandoned: 0, lost_value: 0, margin_bad: 0, stuck: 0, posted: 0, filled: 0, tariffs: 0, value: 0,
             no_crew: 0, no_plan: 0, at_cap: 0, buy_trips: 0, crew_reward: 0 };                    // town-days without a departure, by reason (KI-052)
}

/// @function econ_trade_shutdown()
function econ_trade_shutdown() {
    if (!variable_global_exists("__ectr") || global.__ectr == undefined) return;
    evt_off_owner(ECONTR_OWNER);
    sim_hook_unregister("econ_caravans");
    actor_interact_unregister_owner(ECONTR_OWNER);
    global.__ectr = undefined;
}

// =====================================================================================
// Road graph (world_meta roads: direct road neighbours, polylines decimated, ETA, static danger)
// =====================================================================================

/// @function econ_trade_ensure_graph()
/// @description Builds the route graph once the world is loaded (direct road neighbours: the shortest road path that
///              passes through no other settlement). Nothing depends on the nav graph, so every run builds the same one.
/// @returns {Bool} True when the graph exists
function econ_trade_ensure_graph() {
    var _R = global.__ectr;
    if (_R.built) return true;
    var _meta = world_meta();
    if (!is_struct(_meta)) return false;
    var _roads = data_get(_meta, "roads", undefined);
    if (!is_struct(_roads)) { log_once("econ.roads", LogLevel.ERROR, "econ", "world_meta has no roads: caravans cannot travel"); return false; }
    var _t0 = get_timer();
    econ_trade__build(_meta, _roads);
    _R.built = true;
    log_info("econ", string(array_length(_R.keys)) + " trade routes built in " + string(round((get_timer() - _t0) / 100) / 10) + " ms");
    return true;
}

function econ_trade__build(_meta, _roads) {
    var _R = global.__ectr;
    var _nodes = data_get(_roads, "nodes", []);
    var _edges = data_get(_roads, "edges", []);
    var _nn = array_length(_nodes);
    var _nix = {};
    var _town = array_create(_nn, false);
    for (var _i = 0; _i < _nn; _i++) {
        var _nd = _nodes[_i];
        _nix[$ _nd.id] = _i;
        if (_nd.kind == "settlement") {
            _R.node_px[$ _nd.id] = [_nd.x * TILE + 8, _nd.y * TILE + 8];
            _town[_i] = town_get(_nd.id) != undefined;
        }
    }
    var _adj = array_create(_nn, undefined);
    for (var _a = 0; _a < _nn; _a++) _adj[_a] = [];
    for (var _e = 0; _e < array_length(_edges); _e++) {
        var _ia = _nix[$ _edges[_e].a], _ib = _nix[$ _edges[_e].b];
        if (_ia == undefined || _ib == undefined) continue;
        array_push(_adj[_ia], [_ib, _e, false]);                 // [other node, road edge, walked from b to a]
        array_push(_adj[_ib], [_ia, _e, true]);
    }
    _R.camps = [];
    var _pois = data_get(_meta, "pois", []);
    for (var _p = 0; _p < array_length(_pois); _p++) {
        if (data_get(_pois[_p], "subkind", "") == "outlaw_camp") array_push(_R.camps, [_pois[_p].x, _pois[_p].y]);
    }
    var _settle = {};
    var _sl = data_get(_meta, "settlements", []);
    for (var _s0 = 0; _s0 < array_length(_sl); _s0++) _settle[$ _sl[_s0].id] = _sl[_s0];
    var _dist = array_create(_nn, infinity), _prev = array_create(_nn, -1), _via = array_create(_nn, -1), _done = array_create(_nn, false);
    for (var _s = 0; _s < _nn; _s++) {
        if (!_town[_s]) continue;
        for (var _k = 0; _k < _nn; _k++) { _dist[_k] = infinity; _prev[_k] = -1; _via[_k] = -1; _done[_k] = false; }
        _dist[_s] = 0;
        repeat (_nn) {
            var _u = -1, _best = infinity;
            for (var _q = 0; _q < _nn; _q++) if (!_done[_q] && _dist[_q] < _best) { _best = _dist[_q]; _u = _q; }
            if (_u < 0) break;
            _done[_u] = true;
            if (_u != _s && _nodes[_u].kind == "settlement") continue;     // a town is an end point, never a way through
            var _L = _adj[_u];
            for (var _j = 0; _j < array_length(_L); _j++) {
                var _v = _L[_j][0];
                var _w = _best + max(1, data_get(_edges[_L[_j][1]], "length", 1));
                if (_w < _dist[_v]) { _dist[_v] = _w; _prev[_v] = _u; _via[_v] = _j; }
            }
        }
        for (var _t = 0; _t < _nn; _t++) {
            if (_t == _s || !_town[_t] || _prev[_t] < 0) continue;
            var _chain = [];
            var _v2 = _t;
            while (_v2 != _s) {
                var _u2 = _prev[_v2];
                array_push(_chain, _adj[_u2][_via[_v2]]);
                _v2 = _u2;
            }
            var _tiles = [];
            for (var _c = array_length(_chain) - 1; _c >= 0; _c--) {
                var _rec = _chain[_c];
                var _pl = _edges[_rec[1]].polyline;
                var _np = array_length(_pl);
                for (var _m = 0; _m < _np; _m++) {
                    var _pt = _rec[2] ? _pl[_np - 1 - _m] : _pl[_m];
                    var _nt = array_length(_tiles);
                    if (_nt > 0 && _tiles[_nt - 1][0] == _pt[0] && _tiles[_nt - 1][1] == _pt[1]) continue;
                    array_push(_tiles, _pt);
                }
            }
            econ_trade__add_edge(_nodes[_s].id, _nodes[_t].id, _tiles, _dist[_t], _settle);
        }
    }
    array_sort(_R.keys, true);
    var _towns = variable_struct_get_names(_R.by_town);
    for (var _b = 0; _b < array_length(_towns); _b++) array_sort(_R.by_town[$ _towns[_b]], true);
}

/// Every `step`-th tile of a road and both ends, as a flat pixel polyline (tile centres). Mirror: econ_trade_check.py.
function econ_trade__decimate(_tiles, _step) {
    var _n = array_length(_tiles);
    var _out = [_tiles[0][0] * TILE + 8, _tiles[0][1] * TILE + 8];
    for (var _i = 1; _i < _n - 1; _i++) if ((_i mod _step) == 0) array_push(_out, _tiles[_i][0] * TILE + 8, _tiles[_i][1] * TILE + 8);
    if (_n > 1) array_push(_out, _tiles[_n - 1][0] * TILE + 8, _tiles[_n - 1][1] * TILE + 8);
    return _out;
}

function econ_trade__settle_level(_settle, _id) {
    var _s = _settle[$ _id];
    if (_s == undefined) return 1;
    var _W = world_region_by_id(data_get(_s, "region", ""));
    return (_W.lmin + _W.lmax) / 2;
}

function econ_trade__add_edge(_a, _b, _tiles, _road_tiles, _settle) {
    var _R = global.__ectr;
    var _B = _R.bal;
    if (array_length(_tiles) < 2) return;
    var _pts = econ_trade__decimate(_tiles, _B.decimate);
    var _len = sim_path_length(_pts);
    var _min = econ_trade_eta(_len);
    if (_min > _B.max_days * 1440) return;
    // outlaw camps near the road: 1 at the road, 0 at camp_radius tiles
    var _cs = 0;
    for (var _c = 0; _c < array_length(_R.camps); _c++) {
        var _near = infinity;
        for (var _i = 0; _i + 1 < array_length(_pts); _i += 2) {
            _near = min(_near, point_distance(_R.camps[_c][0], _R.camps[_c][1], (_pts[_i] - 8) / TILE, (_pts[_i + 1] - 8) / TILE));
        }
        _cs += max(0, 1 - _near / max(1, _B.d_radius));
    }
    // zone level: the middle of the level band of the regions the road crosses
    var _lv = 0, _ln = 0;
    for (var _k = 0; _k < array_length(_tiles); _k += _B.sample) {
        var _rg = world_region_at(_tiles[_k][0], _tiles[_k][1]);
        if (_rg <= 0) continue;
        var _W = world_region(_rg);
        _lv += (_W.lmin + _W.lmax) / 2;
        _ln += 1;
    }
    _lv = (_ln > 0) ? _lv / _ln : (econ_trade__settle_level(_settle, _a) + econ_trade__settle_level(_settle, _b)) / 2;
    var _key = _a + ">" + _b;
    var _E = { key: _key, a: _a, b: _b, pts: _pts, len: _len, minutes: _min, road_tiles: _road_tiles, camps: _cs, level: max(1, _lv), stat: 0, danger: 0 };
    _E.stat = clamp(_B.d_base + _B.d_camp * min(_cs, _B.d_cap) + _B.d_level * _E.level / 100, 0, 1);
    _E.danger = _E.stat;
    _R.edges[$ _key] = _E;
    array_push(_R.keys, _key);
    if (_R.by_town[$ _a] == undefined) _R.by_town[$ _a] = [];
    array_push(_R.by_town[$ _a], _key);
}

/// @function econ_trade_eta(len_px)
/// @returns {Real} Game minutes a caravan needs for a route length (Step 45 formula at wagon speed on a road)
function econ_trade_eta(_len) {
    var _B = global.__ectr.bal;
    return sim_eta_minutes(_len, _B.speed, _B.road, clock_scale_default());
}

/// @function econ_route(from_town, to_town)
/// @returns {Struct|Undefined} {key, a, b, pts, len, minutes, level, camps, danger} (read only)
function econ_route(_a, _b) {
    if (!econ_trade_ensure_graph()) return undefined;
    return global.__ectr.edges[$ _a + ">" + _b];
}

/// @function econ_route_by_key(key)
/// @returns {Struct|Undefined} The route "a>b" (read only)
function econ_route_by_key(_key) { return econ_trade_ensure_graph() ? global.__ectr.edges[$ _key] : undefined; }

/// @function econ_routes_of(town_id)
/// @returns {Array<String>} Keys "a>b" of the routes leaving the town (shared: read only)
function econ_routes_of(_town) {
    if (!econ_trade_ensure_graph()) return [];
    return global.__ectr.by_town[$ _town] ?? [];
}

/// @function econ_route_keys()
/// @returns {Array<String>} Every route key in order (shared: read only)
function econ_route_keys() { return econ_trade_ensure_graph() ? global.__ectr.keys : []; }

/// @function econ_town_point(town_id)
/// @returns {Array} [px, py] where the town's roads meet (caravans start and stop here)
function econ_town_point(_town) {
    econ_trade_ensure_graph();
    var _p = global.__ectr.node_px[$ _town];
    if (_p != undefined) return _p;
    var _T = town_get(_town);
    return (_T == undefined) ? [0, 0] : [_T.plan.centre[0] * TILE + 8, _T.plan.centre[1] * TILE + 8];
}

function econ_trade__edge_of(_p) {
    if (!econ_trade_ensure_graph()) return undefined;
    return global.__ectr.edges[$ data_get(_p, "e", "")];
}

/// @function econ_road_route(params)
/// @description The route of an `econ_road` action (Sim: sim__route_of): the road polyline of its edge, or a straight
///              line between the end points while the graph does not exist yet.
/// @returns {Struct} {pts, len}
function econ_road_route(_p) {
    var _E = econ_trade__edge_of(_p);
    if (_E != undefined) return { pts: _E.pts, len: _E.len };
    var _x0 = data_get(_p, "x0", 0), _y0 = data_get(_p, "y0", 0), _x1 = data_get(_p, "x1", 0), _y1 = data_get(_p, "y1", 0);
    return { pts: [_x0, _y0, _x1, _y1], len: point_distance(_x0, _y0, _x1, _y1) };
}

/// Sim action `econ_road` {e, x0, y0, x1, y1, t0, t1}: along a road edge from minute t0 to t1, by time (so wagon, crew,
/// saved and running worlds all agree). Late joiners start where the caravan already is.
function econ_trade__road_start(_g, _p, _now) { return max(1, data_get(_p, "t1", _now + 1) - _now); }

function econ_trade__road_pos(_g, _act, _now, _out) {
    var _p = _act.params;
    var _t0 = data_get(_p, "t0", _act.start_min), _t1 = data_get(_p, "t1", _act.eta_min);
    var _t = clamp((_now - _t0) / max(1, _t1 - _t0), 0, 1);
    var _E = econ_trade__edge_of(_p);
    if (_E == undefined) {
        _out[@ 0] = floor(lerp(data_get(_p, "x0", 0), data_get(_p, "x1", 0), _t));
        _out[@ 1] = floor(lerp(data_get(_p, "y0", 0), data_get(_p, "y1", 0), _t));
        return;
    }
    sim_path_point(_E.pts, _E.len * _t, _E.len, _out);
}

// =====================================================================================
// Danger
// =====================================================================================

/// Once a day: static danger x modifiers (Step 53 bandit_ambush). TODO(step-59): + monster pressure along the road (0).
function econ_trade__danger_day(_day) {
    var _R = global.__ectr;
    for (var _m = array_length(_R.mods) - 1; _m >= 0; _m--) if (_R.mods[_m][2] < _day) array_delete(_R.mods, _m, 1);
    for (var _i = 0; _i < array_length(_R.keys); _i++) econ_trade__danger_of(_R.edges[$ _R.keys[_i]]);
}

function econ_trade__danger_of(_E) {
    var _R = global.__ectr;
    var _d = _E.stat + 0;                  // TODO(step-59): monster pressure stub (0)
    for (var _k = 0; _k < array_length(_R.mods); _k++) if (_R.mods[_k][0] == _E.key) _d *= _R.mods[_k][1];
    _E.danger = clamp(_d, 0, 1);
}

/// @function econ_route_danger(from_town, to_town)
/// @returns {Real} Today's danger 0..1 of the route (0 when there is no such road)
function econ_route_danger(_a, _b) {
    var _E = econ_route(_a, _b);
    return (_E == undefined) ? 0 : _E.danger;
}

/// @function econ_route_danger_mod(edge, mult, days)
/// @description Step 53 (bandit_ambush events): multiplies a road's danger (both directions) for `days` days.
///              edge = "a>b" or [a, b].
/// @returns {Bool} False when there is no such road
function econ_route_danger_mod(_edge, _mult, _days) {
    var _R = global.__ectr;
    var _a = "", _b = "";
    if (is_array(_edge) && array_length(_edge) == 2) { _a = _edge[0]; _b = _edge[1]; }
    else if (is_string(_edge)) {
        var _cut = string_pos(">", _edge);
        if (_cut <= 1) return false;
        _a = string_copy(_edge, 1, _cut - 1);
        _b = string_delete(_edge, 1, _cut);
    }
    var _E1 = econ_route(_a, _b), _E2 = econ_route(_b, _a);
    if (_E1 == undefined && _E2 == undefined) return false;
    var _until = clock_day_index() + max(1, floor(_days)) - 1;
    if (_E1 != undefined) { array_push(_R.mods, [_E1.key, max(0, _mult), _until]); econ_trade__danger_of(_E1); }
    if (_E2 != undefined) { array_push(_R.mods, [_E2.key, max(0, _mult), _until]); econ_trade__danger_of(_E2); }
    return true;
}

/// @function econ_ambush_p(danger, guard_power, threat_power)
/// @returns {Real} clamp(danger x (1 - g / (g + t)), 0, econ.ambush.max); danger when g + t = 0. Pure.
function econ_ambush_p(_d, _g, _t) {
    var _mx = global.__ectr.bal.a_max;
    if (_g + _t <= 0) return clamp(_d, 0, _mx);
    return clamp(_d * (1 - _g / (_g + _t)), 0, _mx);
}

/// @function econ_threat_power(danger, zone_level)
/// @returns {Real} danger x econ.ambush.threat_k (40) x zone level. Pure.
function econ_threat_power(_d, _lv) { return _d * global.__ectr.bal.threat_k * max(1, _lv); }

// =====================================================================================
// What merchants know: price memories, noise, carriers
// =====================================================================================

/// @function econ_trade_snapshot(town_id, day)
/// @returns {Struct} {d, p [multiplier per good], w [units wanted per good]}: what a carrier leaving the town knows
function econ_trade_snapshot(_town, _day) {
    var _E = econ_town(_town);
    var _n = econ_good_count();
    var _s = { d: _day, p: array_create(_n, 1), w: array_create(_n, 0) };
    if (_E == undefined) return _s;
    for (var _g = 0; _g < _n; _g++) {
        _s.p[_g] = round(_E.pm[_g] * 10000) / 10000;
        _s.w[_g] = round(max(0, _E.tg[_g] - _E.stock[_g]) * 100) / 100;
    }
    return _s;
}

function econ_trade__remember(_town, _from, _snap) {
    if (_snap == undefined) return;
    var _R = global.__ectr;
    var _M = _R.mem[$ _town];
    if (_M == undefined) { _M = {}; _R.mem[$ _town] = _M; }
    var _old = _M[$ _from];
    if (_old == undefined || _old.d <= _snap.d) _M[$ _from] = _snap;
}

/// @function econ_carrier_arrived(from_town, to_town, [snapshot])
/// @description A carrier (merchant, caravan, courier, immigrant) from `from` reached `to`: `to` now knows `from`'s
///              prices as of the day the carrier left (today when no snapshot is given). Steps 48 and 57 may call it.
/// @returns {Bool}
function econ_carrier_arrived(_from, _to, _snap = undefined) {
    if (econ_town(_from) == undefined || econ_town(_to) == undefined) return false;
    econ_trade__remember(_to, _from, (_snap == undefined) ? econ_trade_snapshot(_from, clock_day_index()) : _snap);
    return true;
}

/// @function econ_trade_memory(town_id, neighbour_id)
/// @returns {Struct|Undefined} The snapshot the town holds of its neighbour (read only)
function econ_trade_memory(_town, _nb) {
    var _M = global.__ectr.mem[$ _town];
    return (_M == undefined) ? undefined : _M[$ _nb];
}

/// @function econ_trade_noise(age_days, u)
/// @returns {Real} Error of a remembered price: (5 % + 2 % per day of age) x (2u - 1), never beyond +-90 %. Pure.
function econ_trade_noise(_age, _u) {
    var _B = global.__ectr.bal;
    return clamp((_B.n_base + _B.n_day * max(0, _age)) * (2 * _u - 1), -0.9, 0.9);
}

/// @function econ_price_known(town_id, neighbour_id, good_index, day)
/// @returns {Real} What the merchants of `town` believe one unit costs in `neighbour` today (-1 = nothing known)
function econ_price_known(_town, _nb, _g, _day) {
    var _s = econ_trade_memory(_town, _nb);
    if (_s == undefined) return -1;
    var _u = rng_hash01(rng_hash(rng_string_hash(_town), rng_string_hash(_nb), _g), _day, ECONTR_SALT);
    var _m = _s.p[_g] * (1 + econ_trade_noise(_day - _s.d, _u));
    return econ_good(_g).base * econ_region_index(_nb) * max(0.01, _m);
}

/// Every town learns its neighbours' prices once, on the first trading day (the world did not start empty-handed).
function econ_trade__seed_memory(_day) {
    var _R = global.__ectr;
    for (var _i = 0; _i < array_length(_R.keys); _i++) {
        var _E = _R.edges[$ _R.keys[_i]];
        if (econ_trade_memory(_E.a, _E.b) == undefined) econ_trade__remember(_E.a, _E.b, econ_trade_snapshot(_E.b, _day));
    }
    _R.mem_ready = true;
}

/// Couriers: a town with a living courier sends today's prices to one road neighbour (another one every day).
function econ_trade__couriers(_day) {
    var _R = global.__ectr;
    if (!_R.bal.courier_on) return;
    var _order = global.__ecs.order;
    for (var _i = 0; _i < array_length(_order); _i++) {
        var _id = _order[_i];
        var _keys = _R.by_town[$ _id];
        if (_keys == undefined || array_length(_keys) == 0 || econ_town(_id) == undefined) continue;
        if (!econ_trade__has_job(_id, _R.bal.courier_jobs)) continue;
        var _E = _R.edges[$ _keys[_day mod array_length(_keys)]];
        econ_trade__remember(_E.b, _id, econ_trade_snapshot(_id, _day));
    }
}

function econ_trade__has_job(_town, _jobs) {
    var _L = npc_town_list(_town);
    for (var _i = 0; _i < array_length(_L); _i++) if (!_L[_i].dead && array_contains(_jobs, _L[_i].job)) return true;
    return false;
}

// =====================================================================================
// Rules: tariffs, legality, the merchants' choice
// =====================================================================================

/// @function econ_tariff(from_town, to_town, good)
/// @description holy_empire towns charge 5 % (luxuries 15 %) on goods from towns outside the Empire. good = id or index.
/// @returns {Real} Share of the sale price paid to the destination's treasury
function econ_tariff(_from, _to, _good) {
    var _Tf = town_get(_from), _Tt = town_get(_to);
    if (_Tf == undefined || _Tt == undefined) return 0;
    if (_Tt.faction != "holy_empire" || _Tf.faction == "holy_empire") return 0;
    var _gi = is_string(_good) ? econ_good_index(_good) : _good;
    var _B = global.__ectr.bal;
    return (_gi >= 0 && econ_good(_gi).id == "luxuries") ? _B.t_lux : _B.t_emp;
}

/// @function econ_trade_allowed(from_town, to_town, good_index)
/// @description Illegal goods (bones, relics) are not traded where either end is an Empire town (TODO(step-58): the black
///              market); a blockade stops deliveries of its good.
/// @returns {Bool}
function econ_trade_allowed(_from, _to, _g) {
    var _G = econ_good(_g);
    if (!_G.legal) {
        var _Tf = town_get(_from), _Tt = town_get(_to);
        if ((_Tf != undefined && _Tf.faction == "holy_empire") || (_Tt != undefined && _Tt.faction == "holy_empire")) return false;
    }
    return !econ_blocked(_to, _G.id);
}

/// @function econ_trade_plan(from_town, only_to, budget, cap_units, day, [force], [min_value])
/// @description The merchants' choice. Per road neighbour (or only `only_to`) and good: unit profit = known price there -
///              price here x (1 + tariff) - guard pay (8 %) - risk (danger x risk_share) of the price here; margin = profit
///              / (price here x (1 + tariff)) must reach econ.merchant.min_margin (15 %). The source keeps its minimum
///              stock, the destination is sent no more than it wants (or its request asks). Wagons are filled best
///              margin first within capacity (bulk) and budget; the neighbour with the most profit wins.
///              `force` (console `caravan spawn`): any margin, and current prices instead of memories. `min_value`: the
///              smallest cargo worth a trip (-1 = econ.caravan.min_cargo_value; a return load passes 0: the wagon is there).
/// @returns {Struct|Undefined} {to, lines [[good, qty, unit_cost, margin]], value, profit}
function econ_trade_plan(_from, _only, _budget, _cap, _day, _force = false, _min_value = -1) {
    var _R = global.__ectr;
    var _B = _R.bal;
    var _E = econ_town(_from);
    if (_E == undefined || !econ_trade_ensure_graph()) return undefined;
    var _keys = _R.by_town[$ _from] ?? [];
    var _n = econ_good_count();
    var _best = undefined;
    for (var _k = 0; _k < array_length(_keys); _k++) {
        var _edge = _R.edges[$ _keys[_k]];
        var _to = _edge.b;
        if (_only != "" && _to != _only) continue;
        var _D = econ_town(_to);
        if (_D == undefined) continue;
        var _snap = econ_trade_memory(_from, _to);
        if (_snap == undefined && !_force) continue;
        var _risk = _edge.danger * _B.risk_share;
        var _cand = [];
        for (var _g = 0; _g < _n; _g++) {
            if (!econ_trade_allowed(_from, _to, _g)) continue;
            var _avail = _E.stock[_g] - _E.mn[_g];
            if (_avail < 1) continue;
            var _src = econ_price(_from, econ_good(_g).id);
            if (_src <= 0) continue;
            var _dest = 0, _want = 0;
            if (_force || _snap == undefined) { _dest = econ_price(_to, econ_good(_g).id); _want = max(0, _D.tg[_g] - _D.stock[_g]); }
            else { _dest = econ_price_known(_from, _to, _g, _day); _want = _snap.w[_g]; }
            var _rq = econ_trade__request(_to, _g);                   // requests are public (notice boards)
            if (_rq != undefined) { _want = max(_want, _rq.qty); _dest = max(_dest, _rq.unit); }
            if (_want < 1 && !_force) continue;
            var _cost = _src * (1 + econ_tariff(_from, _to, _g));
            var _pu = _dest - _cost - _src * _B.guard_pay - _src * _risk;
            var _mg = _pu / _cost;
            if (!_force && _mg < _B.margin) continue;
            array_push(_cand, [_g, _mg, _src, _force ? _avail : min(_avail, _want), _pu]);
        }
        if (array_length(_cand) == 0) continue;
        array_sort(_cand, function(_x, _y) { return (_x[1] != _y[1]) ? sign(_y[1] - _x[1]) : sign(_x[0] - _y[0]); });
        var _lines = [];
        var _left_u = _cap, _left_b = _budget, _val = 0, _pro = 0;
        for (var _c = 0; _c < array_length(_cand) && _left_u > 0; _c++) {
            var _r = _cand[_c];
            var _bulk = max(0.01, econ_good(_r[0]).bulk);
            var _q = floor(min(_r[3], _left_u / _bulk, _left_b / max(0.01, _r[2])));
            if (_q < 1) continue;
            array_push(_lines, [_r[0], _q, _r[2], _r[1]]);
            _left_u -= _q * _bulk;
            _left_b -= _q * _r[2];
            _val += _q * _r[2];
            _pro += _q * _r[4];
        }
        if (array_length(_lines) == 0 || (!_force && _val < ((_min_value < 0) ? _B.min_value : _min_value))) continue;
        if (_best == undefined || _pro > _best.profit) _best = { to: _to, lines: _lines, value: _val, profit: _pro };
    }
    return _best;
}

/// @function econ_trade_buy_plan(home_town, budget, cap_units, day)
/// @description A buying trip: the home town has open requests (it lacks those goods) and sends a caravan out empty to the
///              road neighbour that, by what home knows of it, has them cheapest. Per request: home pays the request's
///              reward; the neighbour must look supplied (known price multiplier <= 1, it does not want the good itself);
///              unit profit = reward - known price x (1 + tariff) - guard pay - risk, margin >= econ.merchant.min_margin.
///              Worth the trip when home's rewards for the planned load reach econ.caravan.min_cargo_value (grain is
///              cheap where it is plentiful, a hungry town pays well). The real purchase happens on arrival
///              (econ_trade__return, the destination's real stock).
/// @returns {Struct|Undefined} {to, lines [[good, qty, unit_cost, margin]], value, profit, buy: true}
function econ_trade_buy_plan(_home, _budget, _cap, _day) {
    var _R = global.__ectr;
    var _B = _R.bal;
    var _H = econ_town(_home);
    var _reqs = econ_requests(_home);
    if (_H == undefined || array_length(_reqs) == 0 || !econ_trade_ensure_graph()) return undefined;
    var _keys = _R.by_town[$ _home] ?? [];
    var _best = undefined;
    for (var _k = 0; _k < array_length(_keys); _k++) {
        var _edge = _R.edges[$ _keys[_k]];
        var _nb = _edge.b;
        var _snap = econ_trade_memory(_home, _nb);
        if (_snap == undefined || econ_town(_nb) == undefined) continue;
        var _risk = _edge.danger * _B.risk_share;
        var _cand = [];
        for (var _q = 0; _q < array_length(_reqs); _q++) {
            var _rq = _reqs[_q];
            var _g = _rq.g;
            if (!econ_trade_allowed(_nb, _home, _g) || _snap.p[_g] > 1 || _snap.w[_g] > 0) continue;
            var _src = econ_price_known(_home, _nb, _g, _day);
            if (_src <= 0) continue;
            var _cost = _src * (1 + econ_tariff(_nb, _home, _g));
            var _pu = _rq.unit - _cost - _src * _B.guard_pay - _src * _risk;
            var _mg = _pu / _cost;
            if (_mg < _B.margin) continue;
            array_push(_cand, [_g, _mg, _src, _rq.qty, _pu, _rq.unit]);
        }
        if (array_length(_cand) == 0) continue;
        array_sort(_cand, function(_x, _y) { return (_x[1] != _y[1]) ? sign(_y[1] - _x[1]) : sign(_x[0] - _y[0]); });
        var _lines = [];
        var _left_u = _cap, _left_b = _budget, _val = 0, _pro = 0, _worth = 0;
        for (var _c = 0; _c < array_length(_cand) && _left_u > 0; _c++) {
            var _r = _cand[_c];
            var _bulk = max(0.01, econ_good(_r[0]).bulk);
            var _n = floor(min(_r[3], _left_u / _bulk, _left_b / max(0.01, _r[2])));
            if (_n < 1) continue;
            array_push(_lines, [_r[0], _n, _r[2], _r[1]]);
            _left_u -= _n * _bulk;
            _left_b -= _n * _r[2];
            _val += _n * _r[2];
            _pro += _n * _r[4];
            _worth += _n * _r[5];
        }
        if (array_length(_lines) == 0 || _worth < _B.min_value) continue;
        if (_best == undefined || _pro > _best.profit) _best = { to: _nb, lines: _lines, value: _val, profit: _pro, buy: true };
    }
    return _best;
}

/// Spot-check log of the last 128 trades (runtime only).
function econ_trade__log(_from, _to, _g, _q, _margin, _forced) {
    var _L = global.__ectr.log;
    array_push(_L, { day: clock_day_index(), from: _from, to: _to, good: econ_good(_g).id, qty: _q, margin: round(_margin * 1000) / 1000, forced: _forced });
    if (array_length(_L) > 128) array_delete(_L, 0, 1);
}

/// @function econ_trade_log()
/// @returns {Array} The last trades {day, from, to, good, qty, margin, forced} (shared: read only)
function econ_trade_log() { return global.__ectr.log; }

// =====================================================================================
// Requests
// =====================================================================================

/// @function econ_requests(town_id)
/// @returns {Array<Struct>} Open requests {g, qty, unit, dl, day} (shared: read only)
function econ_requests(_town) { return global.__ectr.req[$ _town] ?? []; }

/// @function econ_request_post(town_id, good_id, units)
/// @description Step 51: a town asks for goods it cannot find (a stalled construction site). Raises an open request for the good
///              to at least `units`; else posts one when the town has fewer than `econ.request.max_open`.
/// @returns {Bool} True when a request is open for the good afterwards
function econ_request_post(_town, _good, _units) {
    var _R = global.__ectr;
    var _E = econ_town(_town);
    var _g = econ_good_index(_good);
    if (_R == undefined || _E == undefined || _g < 0 || _units < 1) return false;
    var _L = _R.req[$ _town] ?? [];
    _R.req[$ _town] = _L;
    var _ex = econ_trade__request(_town, _g);
    if (_ex != undefined) { _ex.qty = max(_ex.qty, ceil(_units)); return true; }
    if (array_length(_L) >= _R.bal.r_max) return false;
    var _day = clock_day_index();
    var _unit = econ_trade__req_unit(_town, _E, _g);
    var _q = ceil(_units);
    array_push(_L, { g: _g, qty: _q, unit: _unit, dl: _day + _R.bal.r_days, day: _day });
    _R.stats.posted += 1;
    evt_emit("econ_request_posted", { town_id: _town, good: econ_good(_g).id, qty: _q, reward: round(_unit * _q), deadline: _day + _R.bal.r_days });
    return true;
}

function econ_trade__request(_town, _g) {
    var _L = global.__ectr.req[$ _town];
    if (_L == undefined) return undefined;
    for (var _i = 0; _i < array_length(_L); _i++) if (_L[_i].g == _g) return _L[_i];
    return undefined;
}

/// Once a day: expired or no longer needed requests go; a good below its minimum for a day posts one (<= 3 open).
function econ_trade__requests_day(_day) {
    var _order = global.__ecs.order;
    for (var _t = 0; _t < array_length(_order); _t++) econ_trade_requests_town(_order[_t], _day);
}

/// @function econ_trade_requests_town(town_id, day)
/// @description One town's daily request pass (econ_trade__requests_day; the selftest calls it alone).
function econ_trade_requests_town(_id, _day) {
    var _R = global.__ectr;
    var _B = _R.bal;
    var _E = econ_town(_id);
    if (_E == undefined) return;
    var _L = _R.req[$ _id] ?? [];
    _R.req[$ _id] = _L;
    for (var _k = array_length(_L) - 1; _k >= 0; _k--) {
        var _rg = _L[_k].g;
        if (_day > _L[_k].dl || _E.stock[_rg] >= _E.tg[_rg]) { array_delete(_L, _k, 1); continue; }
        // still open: the emptier the store, the more the town offers (and the gap it asks for)
        _L[_k].unit = max(_L[_k].unit, econ_trade__req_unit(_id, _E, _rg));
        _L[_k].qty = max(_L[_k].qty, ceil(_E.tg[_rg] - _E.stock[_rg]));
    }
    for (var _g = 0; _g < econ_good_count() && array_length(_L) < _B.r_max; _g++) {
        if (_E.short[_g] < 1 || econ_trade__request(_id, _g) != undefined) continue;
        var _qty = ceil(_E.tg[_g] - _E.stock[_g]);
        if (_qty < 1) continue;
        var _unit = econ_trade__req_unit(_id, _E, _g);
        array_push(_L, { g: _g, qty: _qty, unit: _unit, dl: _day + _B.r_days, day: _day });
        _R.stats.posted += 1;
        evt_emit("econ_request_posted", { town_id: _id, good: econ_good(_g).id, qty: _qty, reward: round(_unit * _qty), deadline: _day + _B.r_days });
    }
}

/// @function econ_trade__req_unit(town_id, econ_town_record, good_index)
/// @description A request's reward per unit: price x (reward_mult + urgency x emptiness), emptiness = 1 - stock / minimum
///              (0 at the minimum, 1 when the store is empty); urgency is econ.request.urgency_food for food goods (1.5:
///              an empty granary offers 2.75 x the price), else urgency_other.
/// @returns {Real}
function econ_trade__req_unit(_id, _E, _g) {
    var _B = global.__ectr.bal;
    var _urg = global.__ecs.is_food[_g] ? _B.r_urg_food : _B.r_urg;
    var _empty = clamp(1 - _E.stock[_g] / max(0.0001, _E.mn[_g]), 0, 1);
    return round(econ_price(_id, econ_good(_g).id) * (_B.r_mult + _urg * _empty) * 100) / 100;
}

/// Delivers up to `qty` units of good `g` against the town's request. Returns [units counted, crowns of reward].
function econ_trade__fill(_town, _g, _qty, _by) {
    var _R = global.__ectr;
    var _L = _R.req[$ _town];
    if (_L == undefined) return [0, 0];
    for (var _i = 0; _i < array_length(_L); _i++) {
        if (_L[_i].g != _g) continue;
        var _u = min(_qty, _L[_i].qty);
        if (_u <= 0) return [0, 0];
        var _cr = _u * _L[_i].unit;
        _L[_i].qty -= _u;
        var _done = _L[_i].qty < 1;
        if (_done) { array_delete(_L, _i, 1); _R.stats.filled += 1; }
        evt_emit("econ_request_fulfilled", { town_id: _town, good: econ_good(_g).id, qty: _u, reward: round(_cr), by: _by, done: _done });
        return [_u, _cr];
    }
    return [0, 0];
}

/// @function econ_trade_on_sale(trade_record, good_index, units)
/// @description The hero sold goods in a town with an open request for them: the request counts the units and the town
///              pays the difference to the reward price (treasury -> hero, currency reason `econ_request`).
function econ_trade_on_sale(_rec, _g, _units) {
    if (econ_trade__request(_rec.town, _g) == undefined || _units <= 0) return;
    var _f = econ_trade__fill(_rec.town, _g, _units, "hero");
    if (_f[0] <= 0) return;
    var _shop_paid = _rec.qty * _rec.unit_price * (_f[0] / _units);
    var _T = town_get(_rec.town);
    var _bonus = (_T == undefined) ? 0 : min(max(0, _T.treasury), floor(_f[1] - _shop_paid));
    if (_bonus > 0) { _T.treasury -= _bonus; econ_add(_bonus, "econ_request"); }
    econ_trade__tv(_rec.town, _f[1]);
}

// =====================================================================================
// Trade score
// =====================================================================================

function econ_trade__tv(_town, _v) {
    var _E = econ_town(_town);
    if (_E != undefined) _E.tv += max(0, _v);
}

/// @function econ_trade_score_of(value, population, target_per_person)
/// @returns {Real} clamp(100 x value / (population x target), 0, 100). Pure.
function econ_trade_score_of(_value, _pop, _target) {
    return clamp(100 * max(0, _value) / max(0.0001, max(1, _pop) * _target), 0, 100);
}

/// @function econ_trade_close_day(econ_town_record)
/// @description Closes a town's trading day (econ_sim__update_town, before econ_day_summary): today's score into the
///              7-day ring, and the town's `trade` (the average) refreshed.
function econ_trade_close_day(_E) {
    var _B = global.__ectr.bal;
    var _n = array_length(_E.tvr);
    if (_n != _B.tv_days) { _E.tvr = array_create(_B.tv_days, 0); _E.tvh = 0; _E.tvn = 0; _n = _B.tv_days; }
    _E.tvr[_E.tvh] = econ_trade_score_of(_E.tv, _E.pop, _B.tv_target);
    _E.tvh = (_E.tvh + 1) mod _n;
    _E.tvn = min(_n, _E.tvn + 1);
    _E.tv = 0;
    var _s = 0;
    for (var _i = 0; _i < _E.tvn; _i++) _s += _E.tvr[_i];
    _E.trade = round(10 * _s / max(1, _E.tvn)) / 10;
}

/// @function econ_trade_score(town_id)
/// @returns {Real} 7-day average trade score 0..100 (Step 51 prosperity reads it, also in econ_day_summary)
function econ_trade_score(_town) {
    var _E = econ_town(_town);
    return (_E == undefined) ? 0 : _E.trade;
}

// =====================================================================================
// The trading day (econ day hook, after every town's update)
// =====================================================================================

/// @function econ_trade_day(day, now)
/// @description Danger, first memories, requests, couriers, then new caravans (towns in id order).
function econ_trade_day(_day, _now) {
    var _R = global.__ectr;
    if (_R == undefined || !econ_trade_ensure_graph()) return;
    econ_trade__danger_day(_day);
    if (!_R.mem_ready) econ_trade__seed_memory(_day);
    econ_trade__requests_day(_day);
    econ_trade__couriers(_day);
    econ_trade__departures(_day, _now);
}

function econ_trade__departures(_day, _now) {
    var _R = global.__ectr;
    var _B = _R.bal;
    if (!_B.on || story_prologue_active()) return;
    var _order = global.__ecs.order;
    for (var _i = 0; _i < array_length(_order); _i++) {
        var _id = _order[_i];
        var _T = town_get(_id);
        if (_T == undefined || econ_town(_id) == undefined) continue;
        var _tier = clamp(_T.tier - 1, 0, array_length(_B.per_town) - 1);
        if (econ_trade__count_home(_id) >= _B.per_town[_tier]) continue;
        if (array_length(_R.cvs) >= _B.cap) { _R.stats.at_cap += 1; continue; }
        var _wagons = _B.wagons[clamp(_T.tier - 1, 0, array_length(_B.wagons) - 1)];
        var _crew = econ_trade__crew_pick(_id, clamp(1 + _wagons, _B.g_min, _B.g_max), _now);
        if (_crew == undefined || array_length(_crew.guards) < _B.g_min) { _R.stats.no_crew += 1; continue; }
        var _budget = floor(max(0, _T.treasury) * _B.budget);
        var _plan = econ_trade_plan(_id, "", _budget, _wagons * _B.wagon_units, _day, false);
        if (_plan == undefined && _B.buy_on) _plan = econ_trade_buy_plan(_id, _budget, _wagons * _B.wagon_units, _day);   // nothing to sell: go and buy
        if (_plan == undefined) { _R.stats.no_plan += 1; continue; }
        var _cv = econ_trade__depart(_id, _plan, _crew, _wagons, _now, false);
        if (_cv != undefined && (_plan[$ "buy"] ?? false)) _R.stats.buy_trips += 1;
    }
}

// =====================================================================================
// Step 35 shops restock from the town stockpile
// =====================================================================================

/// @function econ_shop_restock_take(shop_def, shop_state, item_def_id, items)
/// @description shop_restock asks before adding `items` of an item: a quarter of a restock (econ.shop.restock_free_frac)
///              is the shopkeeper's own supply; the rest comes out of the town stockpile above its minimum, and the shop
///              pays the market price (its budget -> the town treasury). Items that belong to no good restock as before.
/// @returns {Real} Items the shop may add
function econ_shop_restock_take(_d, _st, _def_id, _items) {
    if (_items <= 0 || !variable_global_exists("__ectr") || global.__ectr == undefined) return _items;
    var _town = string(data_get(_d, "town", ""));
    var _E = econ_town(_town);
    var _h = econ_good_of_item(_def_id);
    if (_E == undefined || _h == undefined) return _items;
    var _free = ceil(_items * global.__ectr.bal.shop_free);
    var _rest = _items - _free;
    var _per = max(0.0001, _h[1]);
    var _price = econ_price(_town, econ_good(_h[0]).id) * _per;
    var _n = min(_rest, floor(max(0, _E.stock[_h[0]] - _E.mn[_h[0]]) / _per));
    if (_price > 0) _n = min(_n, floor(max(0, _st.budget) / _price));
    _n = max(0, _n);
    if (_n > 0) {
        _E.stock[_h[0]] -= _n * _per;
        var _cost = floor(_n * _price);
        _st.budget -= _cost;
        var _T = town_get(_town);
        if (_T != undefined) _T.treasury += _cost;
    }
    return _free + _n;
}

// =====================================================================================
// Metrics (simrun)
// =====================================================================================

function econ_trade__metric_loss() {
    var _S = global.__ectr.stats;
    return round(1000 * _S.lost_trips / max(1, _S.done + _S.ended)) / 10;
}

function econ_trade__metric_stuck() {
    var _R = global.__ectr;
    var _now = clock_total();
    var _n = _R.stats.stuck;
    for (var _i = 0; _i < array_length(_R.cvs); _i++) {
        var _cv = _R.cvs[_i];
        var _moving = _cv.st == CaravanState.TRAVELLING || _cv.st == CaravanState.RETURNING;
        if (_moving && _now > _cv.eta + max(1, _cv.eta - _cv.t0)) _n += 1;
    }
    return _n;
}

function econ_trade__metric_score() {
    var _G = global.__ecs;
    var _s = 0, _n = 0;
    for (var _i = 0; _i < array_length(_G.order); _i++) {
        var _E = econ_town(_G.order[_i]);
        if (_E == undefined) continue;
        _s += _E.trade;
        _n += 1;
    }
    return round(10 * _s / max(1, _n)) / 10;
}

// =====================================================================================
// Save (inside module `economy` v2), load, fix-up, hash
// =====================================================================================

/// @function econ_trade_save()
/// @returns {Struct}
function econ_trade_save() {
    var _R = global.__ectr;
    var _cvs = [];
    for (var _i = 0; _i < array_length(_R.cvs); _i++) {
        var _c = _R.cvs[_i];
        var _cargo = [];
        for (var _k = 0; _k < array_length(_c.cargo); _k++) array_push(_cargo, [econ_good(_c.cargo[_k][0]).id, _c.cargo[_k][1], round(_c.cargo[_k][2] * 1000) / 1000]);
        var _news = (_c.news == undefined) ? undefined : { d: _c.news.d, p: _c.news.p, w: _c.news.w };
        array_push(_cvs, { id: _c.id, home: _c.home, from: _c.from, dst: _c.dst, to: _c.to, st: _c.st, cargo: _cargo, m: _c.master, g: util_deep_copy(_c.guards),
            w: _c.wagons, wa: _c.wagon, t0: _c.t0, eta: _c.eta, u: _c.due, leg: _c.leg, c: _c.chk, nc: _c.nchk, nx: _c.next_chk,
            news: _news, v: round(_c.value * 100) / 100, f: _c.forced, hit: _c.hit });
    }
    // structs become key-sorted rows: json_stringify writes struct keys in no fixed order
    var _req = [];
    var _rt = variable_struct_get_names(_R.req);
    array_sort(_rt, true);
    for (var _r = 0; _r < array_length(_rt); _r++) {
        var _L = _R.req[$ _rt[_r]];
        for (var _q = 0; _q < array_length(_L); _q++) array_push(_req, [_rt[_r], econ_good(_L[_q].g).id, _L[_q].qty, _L[_q].unit, _L[_q].dl, _L[_q].day]);
    }
    var _mem = [];
    var _mt = variable_struct_get_names(_R.mem);
    array_sort(_mt, true);
    for (var _t = 0; _t < array_length(_mt); _t++) {
        var _M = _R.mem[$ _mt[_t]];
        var _nb = variable_struct_get_names(_M);
        array_sort(_nb, true);
        for (var _b = 0; _b < array_length(_nb); _b++) array_push(_mem, [_mt[_t], _nb[_b], _M[$ _nb[_b]].d, _M[$ _nb[_b]].p, _M[$ _nb[_b]].w]);
    }
    // every number as a plain real: enum values (CaravanState) and other integer-typed numbers are written "1", a
    // loaded number is written "1.0", so the save text would change after a load (KI-052)
    return econ_trade__plain({ next: _R.next_id, cvs: _cvs, req: _req, mem: _mem, mr: _R.mem_ready, mods: util_deep_copy(_R.mods),
             rest: econ_trade__rows_of(_R.rest), stats: econ_trade__rows_of(_R.stats) });
}

/// A copy of v where every number is a plain real (int32 / int64 become real); bools, strings and undefined stay.
function econ_trade__plain(_v) {
    if (is_bool(_v) || is_string(_v) || is_undefined(_v) || is_method(_v)) return _v;
    if (is_array(_v)) {
        var _n = array_length(_v);
        var _out = array_create(_n, 0);
        for (var _i = 0; _i < _n; _i++) _out[_i] = econ_trade__plain(_v[_i]);
        return _out;
    }
    if (is_struct(_v)) {
        var _names = variable_struct_get_names(_v);
        var _res = {};
        for (var _j = 0; _j < array_length(_names); _j++) _res[$ _names[_j]] = econ_trade__plain(_v[$ _names[_j]]);
        return _res;
    }
    if (is_numeric(_v)) return real(_v);
    return _v;
}

/// A flat struct as key-sorted [[key, value]] rows (stable save text).
function econ_trade__rows_of(_s) {
    var _k = variable_struct_get_names(_s);
    array_sort(_k, true);
    var _out = array_create(array_length(_k), undefined);
    for (var _i = 0; _i < array_length(_k); _i++) _out[_i] = [_k[_i], _s[$ _k[_i]]];
    return _out;
}

/// The other way: rows (or an old struct) into a struct.
function econ_trade__struct_of(_rows) {
    if (is_struct(_rows)) return util_deep_copy(_rows);
    var _out = {};
    if (!is_array(_rows)) return _out;
    for (var _i = 0; _i < array_length(_rows); _i++) _out[$ _rows[_i][0]] = _rows[_i][1];
    return _out;
}

function econ_trade__map_arr(_a, _map, _def) {
    var _n = array_length(_map);
    var _out = array_create(_n, _def);
    if (!is_array(_a)) return _out;
    for (var _k = 0; _k < _n; _k++) if (_map[_k] >= 0 && _map[_k] < array_length(_a)) _out[_k] = _a[_map[_k]];
    return _out;
}

/// @function econ_trade_load(data, map)
/// @description map[current good index] = saved good index (-1 when the good is new). undefined data = a new game or a
///              save from Part A (no caravans yet).
function econ_trade_load(_d, _map) {
    var _R = global.__ectr;
    actor_interact_unregister_owner(ECONTR_OWNER);                   // wagon bodies are made again
    _R.cvs = [];
    _R.crew = {};
    _R.rest = {};
    _R.req = {};
    _R.mem = {};
    _R.mods = [];
    _R.mem_ready = false;
    _R.next_id = 1;
    _R.log = [];
    _R.stats = econ_trade__stats_new();
    if (!is_struct(_d)) return;
    _R.next_id = data_get(_d, "next", 1);
    _R.mem_ready = data_get(_d, "mr", false);
    _R.mods = util_deep_copy(data_get(_d, "mods", []));
    _R.rest = econ_trade__struct_of(data_get(_d, "rest", []));
    var _st = econ_trade__struct_of(data_get(_d, "stats", []));
    var _ks = variable_struct_get_names(_R.stats);
    for (var _s = 0; _s < array_length(_ks); _s++) _R.stats[$ _ks[_s]] = data_get(_st, _ks[_s], 0);
    var _mem = data_get(_d, "mem", []);
    for (var _t = 0; _t < array_length(_mem); _t++) {
        var _m = _mem[_t];
        econ_trade__remember(_m[0], _m[1], { d: _m[2], p: econ_trade__map_arr(_m[3], _map, 1), w: econ_trade__map_arr(_m[4], _map, 0) });
    }
    var _req = data_get(_d, "req", []);
    for (var _r = 0; _r < array_length(_req); _r++) {
        var _row = _req[_r];
        var _g = econ_good_index(_row[1]);
        if (_g < 0) continue;
        if (_R.req[$ _row[0]] == undefined) _R.req[$ _row[0]] = [];
        array_push(_R.req[$ _row[0]], { g: _g, qty: _row[2], unit: _row[3], dl: _row[4], day: _row[5] });
    }
    var _cvs = data_get(_d, "cvs", []);
    for (var _i = 0; _i < array_length(_cvs); _i++) {
        var _c = _cvs[_i];
        var _cargo = [];
        for (var _k = 0; _k < array_length(_c.cargo); _k++) {
            var _gi = econ_good_index(_c.cargo[_k][0]);
            if (_gi >= 0) array_push(_cargo, [_gi, _c.cargo[_k][1], _c.cargo[_k][2]]);
        }
        var _nw = data_get(_c, "news", undefined);
        var _news = is_struct(_nw) ? { d: data_get(_nw, "d", 0), p: econ_trade__map_arr(data_get(_nw, "p", []), _map, 1), w: econ_trade__map_arr(data_get(_nw, "w", []), _map, 0) } : undefined;
        var _cv = { id: _c.id, home: _c.home, from: _c.from, dst: _c.dst, to: _c.to, st: _c.st, cargo: _cargo, master: _c.m, guards: util_deep_copy(_c.g),
                    wagons: _c.w, wagon: _c.wa, t0: _c.t0, eta: _c.eta, due: _c.u, leg: _c.leg, chk: _c.c, nchk: _c.nc, next_chk: _c.nx,
                    news: _news, value: data_get(_c, "v", 0), forced: data_get(_c, "f", false), hit: data_get(_c, "hit", false), dead: false, iid: -1 };
        array_push(_R.cvs, _cv);
        var _ids = econ_trade__crew_ids(_cv);
        for (var _m = 0; _m < array_length(_ids); _m++) _R.crew[$ string(_ids[_m])] = _cv.id;
    }
}

/// @function econ_trade_fixup()
/// @description After every module loaded: the wagons are Sim agents again (module `sim` gives back their actions; a
///              wagon whose action was not kept gets it again from the caravan's own clock).
function econ_trade_fixup() {
    var _R = global.__ectr;
    var _now = clock_total();
    for (var _i = 0; _i < array_length(_R.cvs); _i++) {
        var _cv = _R.cvs[_i];
        if (_cv.wagon <= 0) continue;
        var _at = econ_trade__pos(_cv, _now);
        var _g = sim_agent_add(ECONTR_SRC, _cv.wagon, ActorKind.NPC, ECONTR_WAGON, WMAPS_OVERWORLD, _at[0], _at[1], 1, 1, { meta: { cv: _cv.id } });
        if (_g.act != undefined) continue;
        var _moving = (_cv.st == CaravanState.TRAVELLING || _cv.st == CaravanState.RETURNING) && _now < _cv.eta;
        var _E = _moving ? econ_route(_cv.from, _cv.dst) : undefined;
        if (_E != undefined) sim_action_set(_g, ECONTR_ROAD, econ_trade__road_params(_cv, _E), _now);
        else sim_action_set(_g, "idle_at", { px: _at[0], py: _at[1], dur: max(1, _cv.due - _now) }, _now);
    }
}

/// @function econ_trade_hash(h)
/// @returns {Real} h mixed with every caravan (id, state, clock, cargo, crew) and request
function econ_trade_hash(_h) {
    var _R = global.__ectr;
    for (var _i = 0; _i < array_length(_R.cvs); _i++) {
        var _c = _R.cvs[_i];
        _h = rng_hash(_h, _c.id * 16 + _c.st, _c.eta);
        _h = rng_hash(_h, _c.leg * 1000 + _c.chk, array_length(_c.guards));
        for (var _k = 0; _k < array_length(_c.cargo); _k++) _h = rng_hash(_h, _c.cargo[_k][0] * 100000 + _c.cargo[_k][1], 31);
    }
    for (var _t = 0; _t < array_length(global.__ecs.order); _t++) {
        var _L = _R.req[$ global.__ecs.order[_t]];
        if (_L == undefined) continue;
        for (var _q = 0; _q < array_length(_L); _q++) _h = rng_hash(_h, _L[_q].g * 100000 + _L[_q].qty, _L[_q].dl);
    }
    return rng_hash(_h, _R.next_id, _R.stats.ambushes);
}
