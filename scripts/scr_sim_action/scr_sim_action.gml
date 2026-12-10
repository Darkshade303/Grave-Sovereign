// scr_sim_action (IDE folder Sim) — Step 45 part B: abstract actions {kind, params, start_min, eta_min, serial}, the
// kind registry, travel routes and ETAs, the temporary dev brain and where a body may appear. Docs: docs/systems/sim.md.
// Abstract positions are always whole pixels, so a saved and a running world compute the same thing.

#macro SIM_SPOT_TILES    8          // materialise: spiral search radius
#macro SIM_ARRIVE_PX     10
#macro SIM_STUCK_MIN     30         // a walking body this late gives up where it stands

/// @function sim_action_init()
/// @description Called by sim_init.
function sim_action_init() {
    global.__simact = {
        kinds: {}, kind_names: [], counts: {}, routes: ds_map_create(), route_tick: 0, route_misses: 0,
        pos: [0, 0], neigh: {},
        wander_px: data_bal("sim.wander_px", 96), road: max(0.1, data_bal("sim.road_speed", 1.25)),
        short_hop: data_bal("sim.short_hop_tiles", 20), cache_cap: max(8, data_bal("sim.route_cache", 512)),
        brain: data_bal("sim.dev_brain", true)
    };
    dev_count_create(DevRes.DS);
    sim_action_register("idle_at", { start: sim_act__stay_begin, position_at: sim_act__stay_pos });
    sim_action_register("rest", { start: sim_act__stay_begin, position_at: sim_act__stay_pos });
    sim_action_register("travel", { start: sim_act__move_begin, position_at: sim_act__move_pos });
    sim_action_register("wander", { start: sim_act__move_begin, position_at: sim_act__move_pos });
    sim_action_register("fight", { start: sim_act__stay_begin, position_at: sim_act__stay_pos, resolve: sim_act__fight_resolve });
}

/// @function sim_action_shutdown()
function sim_action_shutdown() {
    if (!variable_global_exists("__simact") || global.__simact == undefined) return;
    if (ds_exists(global.__simact.routes, ds_type_map)) { ds_map_destroy(global.__simact.routes); dev_count_destroy(DevRes.DS); }
    global.__simact = undefined;
}

/// @function sim_action_register(kind, def)
/// @description def = {start(agent, params, now) -> minutes, resolve(agent, action, now), abort(agent, action, now),
///              position_at(agent, action, now, out [px, py])}. Only start is required.
function sim_action_register(_kind, _def) {
    var _A = global.__simact;
    if (!variable_struct_exists(_A.kinds, _kind)) array_push(_A.kind_names, _kind);
    _A.kinds[$ _kind] = _def;
}

/// @function sim_seed()
/// @returns {Real} The seed of every abstract roll (the world seed; `simrun <days> <seed>` overrides it)
function sim_seed() {
    var _S = global.__sim;
    return (_S.seed_override >= 0) ? _S.seed_override : save_session().world_seed;
}

/// @function sim_roll(agent, i)
/// @description Draw i of the agent's current action: hash(hash(seed, id, serial), i). Never a shared stream.
/// @returns {Real} 0 .. 1
function sim_roll(_g, _i) {
    return rng_hash01(rng_hash(sim_seed(), _g.aid, _g.serial), _i, SIM_SALT);
}

/// @function sim_action_set(agent, kind, params, now)
/// @description Ends the current action (abort) and starts a new one. The ETA is at least one minute ahead.
/// @returns {Bool}
function sim_action_set(_g, _kind, _params, _now) {
    var _def = global.__simact.kinds[$ _kind];
    if (_def == undefined) { log_once("sim.kind." + _kind, LogLevel.WARN, "sim", "unknown action kind '" + _kind + "'"); return false; }
    sim_action_abort(_g, _now);
    _g.serial += 1;
    _g.act = { kind: _kind, params: _params, start_min: _now, eta_min: _now + 1, serial: _g.serial };
    _g.act.eta_min = _now + max(1, ceil(_def.start(_g, _params, _now)));
    if (!_g.body) sim__leg_index(_g, _now);
    return true;
}

/// @function sim_action_abort(agent, now)
function sim_action_abort(_g, _now) {
    if (_g.act == undefined) return;
    var _def = global.__simact.kinds[$ _g.act.kind];
    if (_def != undefined && _def[$ "abort"] != undefined) _def.abort(_g, _g.act, _now);
    sim__action_drop(_g);
}

function sim__action_drop(_g) {
    _g.act = undefined;
    _g.route = undefined;
    sim_leg_clear(_g);
}

/// The action reached its end at minute `now`.
function sim__action_finish(_g, _now) {
    var _act = _g.act;
    if (_act == undefined) return;
    var _A = global.__simact;
    var _def = _A.kinds[$ _act.kind];
    if (!_g.body) sim_agent_sync_pos(_g, _now);
    _g.last_kind = _act.kind;
    _A.counts[$ _act.kind] = (_A.counts[$ _act.kind] ?? 0) + 1;
    sim__action_drop(_g);
    if (_def != undefined && _def[$ "resolve"] != undefined) _def.resolve(_g, _act, _now);
}

/// @function sim_agent_sync_pos(agent, now)
/// @description Moves a Far agent's bucket to where its action says it is at minute `now`.
function sim_agent_sync_pos(_g, _now) {
    var _act = _g.act;
    if (_act == undefined || _g.body) return;
    var _def = global.__simact.kinds[$ _act.kind];
    if (_def == undefined || _def[$ "position_at"] == undefined) return;
    var _out = global.__simact.pos;
    _def.position_at(_g, _act, _now, _out);
    sim__agent_move(_g, _g.map_id, _out[0], _out[1]);
}

// ----- built-in kinds -----

/// params {px, py, dur, home (1 = the person's own anchor)}
function sim_act__stay_begin(_g, _p, _now) { return data_get(_p, "dur", 30); }

function sim_act__stay_pos(_g, _act, _now, _out) {
    _out[@ 0] = _act.params.px;
    _out[@ 1] = _act.params.py;
}

/// params {x0, y0, x1, y1}
function sim_act__move_begin(_g, _p, _now) {
    var _R = sim__route_of(_g);
    var _walk = (_g.act.kind == "travel") ? global.__simact.road : 1;
    return sim_eta_minutes(_R.len, sim_walk_speed(_g), _walk, clock_scale_default());
}

function sim_act__move_pos(_g, _act, _now, _out) {
    var _R = sim__route_of(_g);
    var _t = clamp((_now - _act.start_min) / max(1, _act.eta_min - _act.start_min), 0, 1);
    sim_path_point(_R.pts, _R.len * _t, _R.len, _out);
}

/// params {px, py, dur, foes [ids]}
function sim_act__fight_resolve(_g, _act, _now) {
    var _res = sim_fight_resolve([_g.aid], data_get(_act.params, "foes", []));
    if (_res != undefined) sim_fight_apply(_res);
}

// =====================================================================================
// Travel
// =====================================================================================

/// @function sim_eta_minutes(len_px, speed_px_s, factor, scale)
/// @returns {Real} Game minutes to walk a length (at least 1: no zero-length loops). Pure.
function sim_eta_minutes(_len, _speed, _factor, _scale) {
    return max(1, ceil(_len / max(1, _speed * _factor) * max(0.0001, _scale)));
}

/// @function sim_walk_speed(agent)
/// @returns {Real} px per second
function sim_walk_speed(_g) {
    var _D = actor_def(_g.def_id);
    return (_D == undefined || _D.move_speed <= 0) ? 40 : _D.move_speed;
}

/// @function sim_path_point(pts, dist, len, out)
/// @description The point `dist` px along a flat polyline [x0, y0, x1, y1, ...] of length `len` (len may be longer
///              than the drawn line: short hops walk 1.2 x the straight line). Whole pixels. Pure.
function sim_path_point(_pts, _dist, _len, _out) {
    var _n = array_length(_pts) div 2;
    var _real = sim_path_length(_pts);
    var _d = (_len > 0) ? clamp(_dist / _len, 0, 1) * _real : 0;
    for (var _i = 1; _i < _n; _i++) {
        var _ax = _pts[_i * 2 - 2], _ay = _pts[_i * 2 - 1], _bx = _pts[_i * 2], _by = _pts[_i * 2 + 1];
        var _s = point_distance(_ax, _ay, _bx, _by);
        if (_d <= _s || _i == _n - 1) {
            var _t = (_s > 0) ? clamp(_d / _s, 0, 1) : 1;
            _out[@ 0] = floor(lerp(_ax, _bx, _t));
            _out[@ 1] = floor(lerp(_ay, _by, _t));
            return;
        }
        _d -= _s;
    }
    _out[@ 0] = _pts[0];
    _out[@ 1] = _pts[1];
}

/// @function sim_path_length(pts)
/// @returns {Real} Pure.
function sim_path_length(_pts) {
    var _l = 0;
    for (var _i = 2; _i + 1 < array_length(_pts); _i += 2) _l += point_distance(_pts[_i - 2], _pts[_i - 1], _pts[_i], _pts[_i + 1]);
    return _l;
}

/// @function sim_route(x0, y0, x1, y1, overworld)
/// @description The abstract route between two points: short hops are the straight line x 1.2; longer overworld trips
///              follow the chunk graph (cached, no local A*).
/// @returns {Struct} {pts, len}
function sim_route(_x0, _y0, _x1, _y1, _overworld) {
    var _A = global.__simact;
    var _straight = point_distance(_x0, _y0, _x1, _y1);
    if (_straight < _A.short_hop * TILE) return { pts: [_x0, _y0, _x1, _y1], len: _straight * 1.2 };
    var _pts = [_x0, _y0];
    if (_overworld && nav_graph_ready()) {
        var _wp = sim__route_cached(floor(_x0 / TILE), floor(_y0 / TILE), floor(_x1 / TILE), floor(_y1 / TILE));
        // the last waypoint is the goal tile itself: the exact end point replaces it
        for (var _i = 0; _i < array_length(_wp) - 2; _i += 2) array_push(_pts, _wp[_i] * TILE + 8, _wp[_i + 1] * TILE + 8);
    }
    array_push(_pts, _x1, _y1);
    return { pts: _pts, len: sim_path_length(_pts) };
}

/// Least recently used cache of coarse routes (the result depends only on the two tiles).
function sim__route_cached(_sx, _sy, _gx, _gy) {
    var _A = global.__simact;
    var _key = string(_sx) + "," + string(_sy) + ">" + string(_gx) + "," + string(_gy);
    _A.route_tick += 1;
    var _e = ds_map_find_value(_A.routes, _key);
    if (_e != undefined) { _e.used = _A.route_tick; return _e.wp; }
    var _wp = nav_route_coarse_sync(_sx, _sy, _gx, _gy);
    if (_wp == undefined) _wp = [];                      // no path on the graph: straight line
    _A.route_misses += 1;
    if (ds_map_size(_A.routes) >= _A.cache_cap) {
        var _old = "", _best = infinity;
        var _keys = ds_map_keys_to_array(_A.routes);
        for (var _i = 0; _i < array_length(_keys); _i++) {
            var _u = ds_map_find_value(_A.routes, _keys[_i]).used;
            if (_u < _best) { _best = _u; _old = _keys[_i]; }
        }
        ds_map_delete(_A.routes, _old);
    }
    ds_map_set(_A.routes, _key, { wp: _wp, used: _A.route_tick });
    return _wp;
}

/// The route of a moving agent (rebuilt from the action's end points after a load). `wander` is a straight line.
function sim__route_of(_g) {
    if (_g.route == undefined) {
        var _p = _g.act.params;
        if (_g.act.kind == "wander") _g.route = { pts: [_p.x0, _p.y0, _p.x1, _p.y1], len: point_distance(_p.x0, _p.y0, _p.x1, _p.y1) };
        else if (_g.act.kind == "econ_road") _g.route = econ_road_route(_p);          // Step 50 B: a caravan's road
        else {
            // Step 46: townspeople crossing their town (< 96 tiles) go direct; the local paths do the walking
            var _in_town = _g.source == "npc" && point_distance(_p.x0, _p.y0, _p.x1, _p.y1) < 96 * TILE;
            _g.route = sim_route(_p.x0, _p.y0, _p.x1, _p.y1, !_in_town && _g.map_id == WMAPS_OVERWORLD);
        }
    }
    return _g.route;
}

/// A travelling Far agent is listed in the chunks ahead of it (at most SIM_LEG_MAX), so the tier pass finds it.
function sim__leg_index(_g, _now) {
    sim_leg_clear(_g);
    var _act = _g.act;
    if (_act == undefined || _g.body || (_act.kind != "travel" && _act.kind != "wander" && _act.kind != "econ_road")) return;
    var _R = sim__route_of(_g);
    var _pts = _R.pts;
    var _t = clamp((_now - _act.start_min) / max(1, _act.eta_min - _act.start_min), 0, 1);
    var _real = sim_path_length(_pts);
    var _done = _t * _real, _walked = 0;
    var _keys = [], _seen = {};
    var _end_t = 1;
    for (var _i = 2; _i + 1 < array_length(_pts); _i += 2) {
        var _s = point_distance(_pts[_i - 2], _pts[_i - 1], _pts[_i], _pts[_i + 1]);
        _walked += _s;
        if (_walked < _done) continue;                   // already behind the agent
        var _seg = sim_leg_chunks(_pts[_i - 2], _pts[_i - 1], _pts[_i], _pts[_i + 1]);
        for (var _k = 0; _k < array_length(_seg); _k++) {
            var _name = string(_seg[_k]);
            if (variable_struct_exists(_seen, _name)) continue;
            _seen[$ _name] = true;
            array_push(_keys, _seg[_k]);
        }
        if (array_length(_keys) >= SIM_LEG_MAX) { _end_t = (_real > 0) ? _walked / _real : 1; break; }
    }
    var _M = actor__mapreg(_g.map_id);
    for (var _j = 0; _j < array_length(_keys); _j++) sim__list_add(_M.passing, _keys[_j], _g);
    _g.leg = _keys;
    _g.leg_renew = (_end_t >= 1) ? infinity : _act.start_min + (_act.eta_min - _act.start_min) * (_t + _end_t) * 0.5;
}

// =====================================================================================
// Dev brain (temporary). TODO(step-46): NPC needs and schedules. TODO(step-47): goals. TODO(step-59): ecology.
// =====================================================================================

/// @returns {Bool} Abstract agents choose actions now (never during the prologue)
function sim__brain_on() {
    return global.__simact.brain && !story_prologue_active();
}

/// Gives an agent without an action its next one, starting at minute `now`.
function sim__think(_g, _now) {
    if (_g.act != undefined || _g.dead || _g.removed || !sim__brain_on()) return;
    if (_g.source == "npc") sim__think_person(_g, _now);
    else if (string_char_at(_g.map_id, 1) != "@" && (_g.source == "spawn" || _g.source == "synth")) sim__think_creature(_g, _now);
}

function sim__think_creature(_g, _now) {
    var _A = global.__simact;
    if (_g.last_kind == "wander") {
        sim_action_set(_g, "rest", { px: _g.px, py: _g.py, dur: 30 + floor(sim_roll(_g, 0) * 91) }, _now);
        return;
    }
    var _ang = sim_roll(_g, 1) * 360, _d = sim_roll(_g, 2) * _A.wander_px;
    sim_action_set(_g, "wander", { x0: _g.px, y0: _g.py,
        x1: floor(_g.hx + lengthdir_x(_d, _ang)), y1: floor(_g.hy + lengthdir_y(_d, _ang)) }, _now);
}

/// Only nameless townspeople move: story people and shopkeepers stay where quests and shops expect them.
function sim__think_person(_g, _now) {
    var _n = npc_get(_g.aid);
    if (_n == undefined || _n.dead) return;
    if (town_get(_n.town) != undefined) { npc_life_think(_g, _n, _now); return; }   // Step 46
    var _moves = (_n.def_id == "" && _n.tier == NpcTier.GENERIC);
    if (!_moves || _g.last_kind != "idle_at") {
        var _home = (!_moves || _g.last_kind == "") ? 1 : 0;
        sim_action_set(_g, "idle_at", { px: _g.px, py: _g.py, dur: _moves ? 10 + floor(sim_roll(_g, 0) * 51) : 60, home: _home }, _now);
        return;
    }
    var _town = _n.town;
    if (sim_roll(_g, 1) < 0.05) _town = sim__neighbour_town(_town);
    var _to = sim__poi(_g, _n, _town);
    if (_to == undefined || point_distance(_g.px, _g.py, _to[0], _to[1]) < TILE) {
        sim_action_set(_g, "idle_at", { px: _g.px, py: _g.py, dur: 10 + floor(sim_roll(_g, 0) * 51), home: 0 }, _now);
        return;
    }
    sim_action_set(_g, "travel", { x0: _g.px, y0: _g.py, x1: _to[0], y1: _to[1] }, _now);
}

/// A place to go: the person's own anchor (their town, 2 trips in 5), else a doorstep or the town centre. [px, py]
function sim__poi(_g, _n, _town) {
    var _T = town_get(_town);
    if (_T == undefined) return undefined;
    if (_town == _n.town && sim_roll(_g, 2) < 0.4) {
        var _own = npc__spot(_n);
        if (_own != undefined) return [floor((_own[0] + 0.5) * TILE), floor((_own[1] + 0.5) * TILE)];
    }
    var _count = array_length(_T.plots);
    if (_count > 0) {
        var _start = floor(sim_roll(_g, 3) * _count);
        for (var _k = 0; _k < min(_count, 6); _k++) {
            var _door = _T.plots[(_start + _k) mod _count].def.door;
            if (is_array(_door)) return [_door[0] * TILE + 8, (_door[1] + 1) * TILE + 8];
        }
    }
    var _c = _T.plan.centre;
    return [_c[0] * TILE + 8, _c[1] * TILE + 8];
}

/// The nearest other town (cached).
function sim__neighbour_town(_town) {
    var _A = global.__simact;
    var _hit = _A.neigh[$ _town];
    if (_hit != undefined) return _hit;
    var _T = town_get(_town);
    var _best = _town, _bd = infinity;
    if (_T != undefined) {
        var _ids = town_ids();
        for (var _i = 0; _i < array_length(_ids); _i++) {
            if (_ids[_i] == _town) continue;
            var _O = town_get(_ids[_i]);
            var _d = point_distance(_T.plan.centre[0], _T.plan.centre[1], _O.plan.centre[0], _O.plan.centre[1]);
            if (_d < _bd) { _bd = _d; _best = _ids[_i]; }
        }
    }
    _A.neigh[$ _town] = _best;
    return _best;
}

// =====================================================================================
// Where a body may appear
// =====================================================================================

/// @function sim_spiral(tx, ty, max_rings, ok, ctx)
/// @description The nearest tile (ring by ring) for which ok(x, y, ctx) is true. Pure apart from ok.
/// @returns {Array|Undefined} [tx, ty]
function sim_spiral(_tx, _ty, _max, _ok, _ctx) {
    for (var _r = 0; _r <= _max; _r++) {
        for (var _j = -_r; _j <= _r; _j++) for (var _i = -_r; _i <= _r; _i++) {
            if (max(abs(_i), abs(_j)) != _r) continue;
            if (_ok(_tx + _i, _ty + _j, _ctx)) return [_tx + _i, _ty + _j];
        }
    }
    return undefined;
}

/// Walkable, dry, and not inside a building other than the one the agent belongs in (ctx.home).
function sim__tile_ok(_x, _y, _ctx) {
    var _M = _ctx.map;
    if (_x < 0 || _y < 0 || _x >= _M.w || _y >= _M.h) return false;
    if (!map_chunk_resident(_M, _x div CHUNK_TILES, _y div CHUNK_TILES)) return false;
    if ((map_get_flags(_M, _x, _y) & MAP_F_WATER) != 0) return false;
    var _b = bld_at(_x, _y);
    if (_b >= 0 && _b != _ctx.home) return false;
    return nav_circle_free(_M, _x * TILE + 8, _y * TILE + 8, _ctx.rad);
}

/// @function sim_spot(agent, px, py, home_px, home_py)
/// @description A free point for a body near (px, py) on the current map: within SIM_SPOT_TILES, else near the home
///              anchor. Only the building at the home anchor may be entered.
/// @returns {Array|Undefined} [px, py]
function sim_spot(_g, _px, _py, _hx, _hy) {
    var _M = world_maps_map();
    var _D = actor_def(_g.def_id);
    var _ctx = { map: _M, home: bld_at(floor(_hx / TILE), floor(_hy / TILE)), rad: (_D == undefined) ? 6 : _D.radius };
    var _tx = floor(_px / TILE), _ty = floor(_py / TILE);
    if (sim__tile_ok(_tx, _ty, _ctx) && nav_circle_free(_M, _px, _py, _ctx.rad)) return [_px, _py];
    var _t = sim_spiral(_tx, _ty, SIM_SPOT_TILES, sim__tile_ok, _ctx);
    if (_t == undefined) _t = sim_spiral(floor(_hx / TILE), floor(_hy / TILE), SIM_SPOT_TILES, sim__tile_ok, _ctx);
    return (_t == undefined) ? undefined : [_t[0] * TILE + 8, _t[1] * TILE + 8];
}

// =====================================================================================
// Bodies carrying out an action
// =====================================================================================

/// Tier pass (10 Hz): a body's stay ends on time, a walk ends on arrival (or is given up when very late).
function sim__body_action(_g, _a, _now) {
    var _act = _g.act;
    if (_g.source != "npc") return;                     // creatures are led by their own AI while they have a body
    if (_act == undefined) { _g.px = floor(_a.pos_x); _g.py = floor(_a.pos_y); sim__think(_g, _now); return; }
    var _done = false;
    if (_act.kind == "travel") _done = point_distance(_a.pos_x, _a.pos_y, _act.params.x1, _act.params.y1) <= SIM_ARRIVE_PX * 2
        || _now > _act.eta_min + SIM_STUCK_MIN;
    else _done = _now >= _act.eta_min;
    if (!_done) return;
    _g.px = floor(_a.pos_x);
    _g.py = floor(_a.pos_y);
    sim__action_finish(_g, _now);
    _g.walk = undefined;
    sim__think(_g, _now);
}

/// @function sim_walk_brain(actor)
/// @description Detailed walking of an agent's `travel` (or Step 50's `econ_road`) action: local paths towards points
///              along its route.
/// @returns {Bool} True while the actor is walking (the caller's brain does nothing else)
function sim_walk_brain(_a) {
    var _g = sim_agent(_a.aid);
    if (_g == undefined || _g.act == undefined || (_g.act.kind != "travel" && _g.act.kind != "econ_road") || _a.map_id != world_maps_current_id()) return false;
    var _w = _g.walk;
    if (_w == undefined || _w.serial != _g.act.serial) {
        _w = { serial: _g.act.serial, h: -1, pts: [], i: 0, wp: 1, wait: 0, shut: undefined, via: false };
        _g.walk = _w;
    }
    if (_w.h >= 0) {
        if (!nav_finished(_w.h)) return true;
        var _s = nav_status(_w.h);
        var _n = (_s == NavStatus.DONE || _s == NavStatus.PARTIAL) ? nav_result_count(_w.h) : 0;
        array_resize(_w.pts, 0);
        for (var _k = 0; _k < _n; _k++) array_push(_w.pts, nav_result_x(_w.h, _k), nav_result_y(_w.h, _k));
        _w.i = 0;
        nav_release(_w.h);
        _w.h = -1;
        if (_n == 0) _w.wait = 60;
    }
    if (_w.wait > 0) { _w.wait -= 1; _a.vel_x = 0; _a.vel_y = 0; return true; }
    var _via = npc_door_step(_a, _w, _g.act.params.x1, _g.act.params.y1);     // Step 46: shut doors on the way
    if ((_via != undefined) != _w.via) { _w.via = (_via != undefined); array_resize(_w.pts, 0); _w.i = 0; }
    var _left = array_length(_w.pts) div 2;
    if (_w.i >= _left) {
        // next route point; a trip longer than one local path is walked in pieces
        var _R = sim__route_of(_g);
        var _cnt = array_length(_R.pts) div 2;
        while (_w.wp < _cnt - 1 && point_distance(_a.pos_x, _a.pos_y, _R.pts[_w.wp * 2], _R.pts[_w.wp * 2 + 1]) < TILE * 3) _w.wp += 1;
        var _gx = _R.pts[min(_w.wp, _cnt - 1) * 2], _gy = _R.pts[min(_w.wp, _cnt - 1) * 2 + 1];
        if (_via != undefined) { _gx = _via[0]; _gy = _via[1]; }
        if (point_distance(_a.pos_x, _a.pos_y, _gx, _gy) <= SIM_ARRIVE_PX) { _a.vel_x = 0; _a.vel_y = 0; return true; }
        _w.h = nav_submit_px(_a.pos_x, _a.pos_y, _gx, _gy, { map: world_maps_map(), owner: SIM_OWNER, priority: 3, radius: _a.radius, near: true });
        if (_w.h < 0) _w.wait = 30;
        _a.vel_x = 0;
        _a.vel_y = 0;
        return true;
    }
    var _tx = _w.pts[_w.i * 2], _ty = _w.pts[_w.i * 2 + 1];
    var _d = point_distance(_a.pos_x, _a.pos_y, _tx, _ty);
    if (_d <= 4) { _w.i += 1; return true; }
    _a.vel_x = (_tx - _a.pos_x) / _d * _a.move_speed;
    _a.vel_y = (_ty - _a.pos_y) / _d * _a.move_speed;
    var _f = (abs(_a.vel_x) > abs(_a.vel_y)) ? ((_a.vel_x > 0) ? ActorFacing.RIGHT : ActorFacing.LEFT) : ((_a.vel_y > 0) ? ActorFacing.DOWN : ActorFacing.UP);
    if (_f != _a.facing) actor_turn(_a, _f);
    return true;
}
