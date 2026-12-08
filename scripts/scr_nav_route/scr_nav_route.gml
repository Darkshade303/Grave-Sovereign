// scr_nav_route (IDE folder Nav) — Step 13: long and cross-map routes. Overworld trips longer than one A* window
// run a coarse A* over the offline chunk graph (datafiles/world/nav_graph.bin, built by tools/worldgen/navgraph.py:
// per-chunk 4-connected components, exact in-chunk costs to border portal cells, island ids), turn it into
// waypoints (one border cell per chunk crossing), then plan local legs of ≤ nav.leg_tiles tiles towards the
// farthest waypoint whose chunk is resident, the next leg when the owner nears the end of the current one
// (WAIT_STREAM while the chunks ahead are not loaded). Cross-map: a BFS over maps through their portals
// (world_maps_portals_of) gives hops; on each map the route leads into the portal, `map_entered` advances the hop.
// Owners poll: nav_route_update(rh, px, py) each frame (or every few), follow nav_route_leg(rh) via nav_result_*.
// Docs: docs/systems/navigation.md.

#macro NAV_ROUTE_CAP        32
#macro NAV_ROUTE_WP         512         // waypoints per route (coarse chunk crossings)
#macro NAV_ROUTE_MAGIC      0x3147564E  // "NVG1" little endian
#macro NAV_ROUTE_ARRIVE_PX  20          // the owner is "at" a leg end within this distance
#macro NAV_ROUTE_RETRIES    3           // failed legs before the route fails
#macro NAV_ROUTE_COARSE_U   4           // budget units per coarse node expansion

enum NavRoute { FREE, PLAN, COARSE_WAIT, COARSE, LEG, WAIT_STREAM, WAIT_MAP, DONE, FAILED, CANCELLED }

/// @function nav_route_init()
function nav_route_init() {
    var _R = {
        g_state: 0, g_why: "", g_buf: -1, g_size: 0, chunks: 0, ncomp: 0, nedge: 0, o_cf: 0, o_comp: 0, o_ef: 0, o_edge: 0,
        // coarse A* (arrays sized on graph load)
        c_g: [], c_par: [], c_par_e: [], c_st: [], c_cl: [], c_hn: [], c_hk: [], c_hsize: 0, c_stamp: 0,
        c_route: -1, c_goal: -1, c_start: -1, c_gx: 0, c_gy: 0, c_nodes: 0, c_us: 0,
        // flood scratch (component of a tile)
        fl_st: array_create(1024, 0), fl_q: array_create(1024, 0), fl_stamp: 0,
        r: array_create(NAV_ROUTE_CAP, undefined),
        st: { started: 0, done: 0, failed: 0, coarse: 0, coarse_ms_max: 0, legs: 0, stream_waits: 0, hops: 0 }
    };
    for (var _i = 0; _i < NAV_ROUTE_CAP; _i++) {
        _R.r[_i] = {
            index: _i, state: NavRoute.FREE, gen: 0, owner: "", pri: NAV_LEG_PRI, cls: 0, rad: 7, why: "",
            goal_map: "", gx: 0, gy: 0, near: false,
            hops: [], hop_i: 0, cur_map: "",
            wp_x: array_create(NAV_ROUTE_WP, 0), wp_y: array_create(NAV_ROUTE_WP, 0), wp_n: 0, wp_i: 0,
            leg: -1, leg_j: -1, leg_final: false, fails: 0, wait: 0, px: -1, py: -1,
            coarse_us: 0, coarse_nodes: 0, frame0: 0, coarse_only: false
        };
    }
    global.__navr = _R;
    evt_on("map_entered", NAV_OWNER, nav__route_on_map_entered);
}

/// @function nav_route_shutdown()
function nav_route_shutdown() {
    if (!variable_global_exists("__navr") || global.__navr == undefined) return;
    var _R = global.__navr;
    if (_R.g_buf != -1 && buffer_exists(_R.g_buf)) { buffer_delete(_R.g_buf); dev_count_destroy(DevRes.BUFFER, _R.g_size); }
    global.__navr = undefined;
}

// =====================================================================================
// Graph (lazy load, verified against world_meta nav_graph.bin_sha1)
// =====================================================================================

/// @function nav_graph_ready()
/// @description Loads the overworld chunk graph on first use. False when missing / invalid (logged once; routes then
///              fall back to straight-line legs).
/// @returns {Bool}
function nav_graph_ready() {
    var _R = global.__navr;
    if (_R.g_state == 1) return true;
    if (_R.g_state == 2 || !world_loaded()) return false;
    _R.g_state = 2;
    var _blk = data_get(world_meta(), "nav_graph", undefined);
    if (!is_struct(_blk)) { _R.g_why = "world_meta has no nav_graph block (run python tools/worldgen/navgraph.py)"; log_warn("nav", _R.g_why); return false; }
    var _rel = string(data_get(_blk, "file", "world/nav_graph.bin"));
    var _path = data_path(_rel);
    if (!file_exists(_path)) { _R.g_why = _rel + " not found"; log_warn("nav", _R.g_why); return false; }
    var _b = buffer_load(_path);
    if (_b < 0) { _R.g_why = _rel + ": buffer_load failed"; log_warn("nav", _R.g_why); return false; }
    var _sz = buffer_get_size(_b);
    dev_count_create(DevRes.BUFFER, _sz);
    _R.g_buf = _b;
    _R.g_size = _sz;
    var _err = "";
    if (_sz < 16 || buffer_peek(_b, 0, buffer_u32) != NAV_ROUTE_MAGIC) _err = "not a nav graph (magic)";
    else if (string_lower(buffer_sha1(_b, 0, _sz)) != string_lower(string(data_get(_blk, "bin_sha1", "")))) _err = "SHA-1 differs from world_meta nav_graph.bin_sha1 (rebuild: python tools/worldgen/navgraph.py)";
    else {
        _R.chunks = buffer_peek(_b, 4, buffer_u32);
        _R.ncomp = buffer_peek(_b, 8, buffer_u32);
        _R.nedge = buffer_peek(_b, 12, buffer_u32);
        _R.o_cf = 16;
        _R.o_comp = _R.o_cf + (_R.chunks + 1) * 4;
        _R.o_ef = _R.o_comp + _R.ncomp * 12;
        _R.o_edge = _R.o_ef + (_R.ncomp + 1) * 4;
        if (_R.o_edge + _R.nedge * 12 != _sz) _err = "size " + string(_sz) + " does not match its counts";
        else if (_R.chunks != (WORLD_TILES div CHUNK_TILES) * (WORLD_TILES div CHUNK_TILES)) _err = "chunk count " + string(_R.chunks) + " != overworld";
    }
    if (_err != "") {
        _R.g_why = _rel + ": " + _err;
        log_error("nav", _R.g_why);
        buffer_delete(_b);
        dev_count_destroy(DevRes.BUFFER, _sz);
        _R.g_buf = -1;
        return false;
    }
    var _n = _R.ncomp;
    _R.c_g = array_create(_n, 0);
    _R.c_par = array_create(_n, -1);
    _R.c_par_e = array_create(_n, -1);
    _R.c_st = array_create(_n, 0);
    _R.c_cl = array_create(_n, 0);
    _R.c_hn = array_create(max(16, _R.nedge + 16), 0);
    _R.c_hk = array_create(max(16, _R.nedge + 16), 0);
    _R.g_state = 1;
    log_info("nav", "chunk graph: " + string(_n) + " components, " + string(_R.nedge) + " edges (" + string(_sz) + " bytes)");
    return true;
}

function nav__g_comp_first(_R, _ci) { return buffer_peek(_R.g_buf, _R.o_cf + _ci * 4, buffer_u32); }
function nav__g_rx(_R, _c) { return buffer_peek(_R.g_buf, _R.o_comp + _c * 12, buffer_u16); }
function nav__g_ry(_R, _c) { return buffer_peek(_R.g_buf, _R.o_comp + _c * 12 + 2, buffer_u16); }
function nav__g_cells(_R, _c) { return buffer_peek(_R.g_buf, _R.o_comp + _c * 12 + 4, buffer_u16); }
function nav__g_island(_R, _c) { return buffer_peek(_R.g_buf, _R.o_comp + _c * 12 + 8, buffer_u32); }
function nav__g_edge_first(_R, _c) { return buffer_peek(_R.g_buf, _R.o_ef + _c * 4, buffer_u32); }

/// @function nav_graph_comp_at(x, y, [static])
/// @description Component of overworld tile (x, y): a 4-connected flood inside its chunk (live map data when the
///              chunk is resident) to a component's representative cell; otherwise (not resident / changed since the
///              graph was built) the component whose representative is nearest. -1 when the chunk has none / no graph.
/// @returns {Real}
function nav_graph_comp_at(_x, _y, _static = false) {
    if (!nav_graph_ready()) return -1;
    var _R = global.__navr;
    if (_x < 0 || _y < 0 || _x >= WORLD_TILES || _y >= WORLD_TILES) return -1;
    var _ci = (_y >> 5) * (WORLD_TILES div CHUNK_TILES) + (_x >> 5);
    var _c0 = nav__g_comp_first(_R, _ci), _c1 = nav__g_comp_first(_R, _ci + 1);
    if (_c1 <= _c0) return -1;
    if (_c1 - _c0 == 1) return _c0;
    var _M = _static ? undefined : map_active();
    var _b = (_M != undefined && _M.name == WMAPS_OVERWORLD) ? map_chunk_buffer(_M, _x >> 5, _y >> 5) : -1;
    if (_b != -1 && buffer_peek(_b, MAP_OFF_COST + (((_y & 31) << 5) | (_x & 31)), buffer_u8) < MAP_COST_BLOCKED) {
        // flood (local cells 0..1023) until a representative cell is reached
        _R.fl_stamp += 1;
        var _st = _R.fl_st, _q = _R.fl_q, _s = _R.fl_stamp;
        var _bx = (_x >> 5) << 5, _by = (_y >> 5) << 5;
        var _qh = 0, _qn = 1;
        _q[0] = ((_y & 31) << 5) | (_x & 31);
        _st[_q[0]] = _s;
        while (_qh < _qn) {
            var _o = _q[_qh];
            _qh += 1;
            var _lx = _o & 31, _ly = _o >> 5;
            for (var _c = _c0; _c < _c1; _c++) if (nav__g_rx(_R, _c) == _bx + _lx && nav__g_ry(_R, _c) == _by + _ly) return _c;
            for (var _d = 0; _d < 4; _d++) {
                var _nx = _lx + global.__nav_dx[_d], _ny = _ly + global.__nav_dy[_d];
                if (_nx < 0 || _ny < 0 || _nx > 31 || _ny > 31) continue;
                var _no = (_ny << 5) | _nx;
                if (_st[_no] == _s || buffer_peek(_b, MAP_OFF_COST + _no, buffer_u8) >= MAP_COST_BLOCKED) continue;
                _st[_no] = _s;
                _q[_qn] = _no;
                _qn += 1;
            }
        }
    }
    var _best = _c0, _bd = infinity;
    for (var _k = _c0; _k < _c1; _k++) {
        var _dd = sqr(nav__g_rx(_R, _k) - _x) + sqr(nav__g_ry(_R, _k) - _y) - nav__g_cells(_R, _k) * 0.01;
        if (_dd < _bd) { _bd = _dd; _best = _k; }
    }
    return _best;
}

// =====================================================================================
// Route API
// =====================================================================================

function nav__route_of(_rh) {
    if (!is_numeric(_rh) || _rh < 0) return undefined;
    var _i = _rh & 255;
    if (_i >= NAV_ROUTE_CAP) return undefined;
    var _r = global.__navr.r[_i];
    if (_r.state == NavRoute.FREE || _r.gen != (_rh >> 8)) return undefined;
    return _r;
}

/// @function nav_route_start(sx, sy, goal_map, gx, gy, [opts])
/// @description A route from tile (sx, sy) of the CURRENT map to tile (gx, gy) of map `goal_map` ("" = the current
///              map). opts: owner (string), priority (legs, default 1), size_class / radius (as nav_submit), near
///              (goal reached within 1 tile), coarse_only (Step 36 route preview: only the chunk-graph search runs, no
///              local legs; the route ends DONE with its waypoints, FAILED if unreachable), map (the map (sx, sy) is on,
///              coarse_only only; default the current one). Cross-map routes are planned over portals at once (fails if no portal
///              chain exists). Then poll nav_route_update(rh, px, py) and follow nav_route_leg(rh).
/// @returns {Real} Route handle, or -1 (pool full / no map)
function nav_route_start(_sx, _sy, _goal_map, _gx, _gy, _opts = undefined) {
    var _R = global.__navr;
    var _o = is_struct(_opts) ? _opts : {};
    var _cur = world_maps_current_id();
    if (_cur == "" || map_active() == undefined) return -1;
    var _preview = (_o[$ "coarse_only"] ?? false) == true;
    if (_preview && is_string(_o[$ "map"])) _cur = _o[$ "map"];
    var _r = undefined;
    for (var _i = 0; _i < NAV_ROUTE_CAP; _i++) if (_R.r[_i].state == NavRoute.FREE) { _r = _R.r[_i]; break; }
    if (_r == undefined) { log_once("nav_route_full", LogLevel.WARN, "nav", "route pool full (" + string(NAV_ROUTE_CAP) + ") - route refused"); return -1; }
    _r.gen = (_r.gen + 1) & 0xFFFFFF;
    _r.owner = string(_o[$ "owner"] ?? "");
    _r.pri = clamp(floor(_o[$ "priority"] ?? NAV_LEG_PRI), 0, NAV_PRIOS - 1);
    var _cls = _o[$ "size_class"], _rad = _o[$ "radius"];
    if (_cls == undefined) _cls = (_rad == undefined) ? 0 : nav_size_class(_rad);
    _r.cls = clamp(floor(_cls), 0, 2);
    _r.rad = (_rad == undefined) ? nav_class_radius(_r.cls) : _rad;
    _r.near = (_o[$ "near"] ?? false) == true;
    _r.coarse_only = _preview;
    _r.goal_map = (_goal_map == "" || _goal_map == undefined) ? _cur : string(_goal_map);
    _r.gx = floor(_gx); _r.gy = floor(_gy);
    _r.cur_map = _cur;
    _r.hop_i = 0;
    _r.wp_n = 0; _r.wp_i = 0;
    _r.leg = -1; _r.leg_j = -1; _r.leg_final = false; _r.fails = 0; _r.wait = 0;
    _r.px = floor(_sx); _r.py = floor(_sy);
    _r.why = "";
    _r.coarse_us = 0; _r.coarse_nodes = 0;
    _r.frame0 = global.__nav.frame;
    _R.st.started += 1;
    _r.hops = (_r.goal_map == _cur) ? [] : nav__route_hops(_cur, _r.goal_map);
    var _rh = _r.index | (_r.gen << 8);
    if (_r.goal_map != _cur && array_length(_r.hops) == 0) {
        _r.state = NavRoute.FAILED;
        _r.why = "no portal chain from " + _cur + " to " + _r.goal_map;
        _R.st.failed += 1;
        return _rh;
    }
    _r.state = NavRoute.PLAN;
    nav__route_plan(_r);
    return _rh;
}

/// Hops (BFS over maps.json maps through portals): [{map, x, y, w, h, to}, …] — on `map` take the portal rect to `to`.
function nav__route_hops(_from, _to) {
    var _seen = {}, _prev = {}, _q = [_from];
    _seen[$ _from] = true;
    var _qi = 0;
    while (_qi < array_length(_q)) {
        var _m = _q[_qi];
        _qi += 1;
        if (_m == _to) break;
        var _P = world_maps_portals_of(_m);
        for (var _i = 0; _i < array_length(_P); _i++) {
            var _t = _P[_i].target_map;
            if (_t == "" || _seen[$ _t] != undefined || data_row("maps", _t) == undefined) continue;
            _seen[$ _t] = true;
            _prev[$ _t] = { map: _m, x: _P[_i].x, y: _P[_i].y, w: _P[_i].w, h: _P[_i].h, to: _t };
            array_push(_q, _t);
        }
    }
    if (_seen[$ _to] == undefined) return [];
    var _hops = [];
    var _c = _to;
    while (_c != _from) {
        var _h = _prev[$ _c];
        array_insert(_hops, 0, _h);
        _c = _h.map;
    }
    return _hops;
}

/// Goal tile of the route on the map it is currently on (the final goal, or the next portal's centre tile).
function nav__route_map_goal(_r) {
    if (_r.hop_i < array_length(_r.hops)) {
        var _h = _r.hops[_r.hop_i];
        return [_h.x + (_h.w div 2), _h.y + (_h.h div 2), true];
    }
    return [_r.gx, _r.gy, _r.near];
}

/// Fresh plan on the current map from (px, py): coarse A* on the overworld when far, else one waypoint (the goal).
function nav__route_plan(_r) {
    var _R = global.__navr;
    if (_r.leg >= 0) { nav_release(_r.leg); _r.leg = -1; }
    var _g = nav__route_map_goal(_r);
    _r.wp_n = 0; _r.wp_i = 0; _r.leg_j = -1;
    var _far = max(abs(_g[0] - _r.px), abs(_g[1] - _r.py)) > nav_cfg().leg_tiles;
    if ((_far || _r.coarse_only) && _r.cur_map == WMAPS_OVERWORLD && nav_graph_ready()) {
        _r.state = NavRoute.COARSE_WAIT;
        return;
    }
    if (_r.coarse_only) { nav__route_fail(_r, "no chunk graph for a preview"); return; }
    _r.wp_x[0] = _g[0]; _r.wp_y[0] = _g[1]; _r.wp_n = 1;
    _r.state = NavRoute.LEG;
    nav__route_next_leg(_r);
}

/// Next leg towards the farthest waypoint within nav.leg_tiles whose chunk is resident (straight-line steps when the
/// only waypoint is farther: maps without a graph).
function nav__route_next_leg(_r) {
    var _R = global.__navr;
    var _M = map_active();
    if (_M == undefined) { _r.state = NavRoute.WAIT_STREAM; _r.wait = 30; return; }
    if (_r.leg >= 0) { nav_release(_r.leg); _r.leg = -1; }
    var _lt = nav_cfg().leg_tiles;
    var _j = -1;
    for (var _k = _r.wp_i; _k < _r.wp_n; _k++) {
        if (max(abs(_r.wp_x[_k] - _r.px), abs(_r.wp_y[_k] - _r.py)) > _lt) break;
        _j = _k;
    }
    var _tx, _ty;
    var _final = false;
    if (_j < 0) {
        // first waypoint beyond the leg range: step towards it along the straight line, snapped to a free tile
        _j = _r.wp_i;
        var _dx = _r.wp_x[_j] - _r.px, _dy = _r.wp_y[_j] - _r.py;
        var _l = max(abs(_dx), abs(_dy));
        var _f = (_l > 0) ? (_lt - 4) / _l : 0;
        _tx = _r.px + round(_dx * _f);
        _ty = _r.py + round(_dy * _f);
        var _snap = nav__route_snap(_M, _tx, _ty, 4);
        if (_snap < 0) { _r.state = NavRoute.WAIT_STREAM; _r.wait = 30; _R.st.stream_waits += 1; return; }
        _tx = _snap mod NAV_KEY_ROW; _ty = _snap div NAV_KEY_ROW;
        _j -= 1;                                     // waypoint not reached by this leg
    } else {
        // back off to the farthest RESIDENT waypoint
        while (_j >= _r.wp_i && map_chunk_buffer(_M, _r.wp_x[_j] >> 5, _r.wp_y[_j] >> 5) == -1) _j -= 1;
        if (_j < _r.wp_i) { _r.state = NavRoute.WAIT_STREAM; _r.wait = 30; _R.st.stream_waits += 1; return; }
        _tx = _r.wp_x[_j]; _ty = _r.wp_y[_j];
        _final = (_j == _r.wp_n - 1);
    }
    var _g = nav__route_map_goal(_r);
    _r.leg = nav_submit(_r.px, _r.py, _tx, _ty, { priority: _r.pri, size_class: _r.cls, radius: _r.rad, owner: _r.owner,
        near: _final && _g[2], allow_partial: true, keep: true });
    if (_r.leg < 0) { _r.state = NavRoute.WAIT_STREAM; _r.wait = 10; return; }
    _r.leg_j = _j;
    _r.leg_final = _final;
    _r.state = NavRoute.LEG;
    _R.st.legs += 1;
}

/// Nearest tile within `rad` of (x, y) that is resident and passable: y · 65536 + x, or -1.
function nav__route_snap(_M, _x, _y, _rad) {
    for (var _r = 0; _r <= _rad; _r++) {
        for (var _j = -_r; _j <= _r; _j++) for (var _i = -_r; _i <= _r; _i++) {
            if (max(abs(_i), abs(_j)) != _r) continue;
            var _c = map_cost_in(_M, _x + _i, _y + _j);
            if (_c < MAP_COST_BLOCKED) return (_y + _j) * NAV_KEY_ROW + (_x + _i);
        }
    }
    return -1;
}

/// @function nav_route_update(rh, px, py)
/// @description The owner's position (world px) on the current map; advances legs (next leg when within 20 px of the
///              current leg's end), replans after failed legs, plans after a map change. Call every frame (cheap).
/// @returns {Real} NavRoute state
function nav_route_update(_rh, _px, _py) {
    var _r = nav__route_of(_rh);
    if (_r == undefined) return NavRoute.FREE;
    var _R = global.__navr;
    _r.px = floor(_px / TILE);
    _r.py = floor(_py / TILE);
    if (_r.cur_map != world_maps_current_id()) return _r.state;      // not on the route's map (waiting for a hop)
    switch (_r.state) {
        case NavRoute.PLAN:
            nav__route_plan(_r);
            break;
        case NavRoute.LEG:
            if (_r.leg < 0) { nav__route_next_leg(_r); break; }
            var _st = nav_status(_r.leg);
            if (_st == NavStatus.QUEUED || _st == NavStatus.RUNNING) break;
            if (_st == NavStatus.FAILED || _st == NavStatus.CANCELLED || _st == NavStatus.FREE) {
                _r.fails += 1;
                if (_r.fails > NAV_ROUTE_RETRIES) { nav__route_fail(_r, "leg failed: " + ((_st == NavStatus.FREE) ? "released" : global.__nav.r_reason[nav__slot(_r.leg)])); break; }
                nav__route_next_leg(_r);
                break;
            }
            var _n = nav_result_count(_r.leg);
            if (_n <= 0) { nav__route_next_leg(_r); break; }
            var _ex = nav_result_x(_r.leg, _n - 1), _ey = nav_result_y(_r.leg, _n - 1);
            if (point_distance(_px, _py, _ex, _ey) > NAV_ROUTE_ARRIVE_PX) break;
            // at the end of this leg
            _r.fails = 0;
            if (_st == NavStatus.DONE && _r.leg_final) {
                nav_release(_r.leg);
                _r.leg = -1;
                if (_r.hop_i < array_length(_r.hops)) { _r.state = NavRoute.WAIT_MAP; break; }
                _r.state = NavRoute.DONE;
                _R.st.done += 1;
                break;
            }
            if (_st == NavStatus.DONE && _r.leg_j >= _r.wp_i) _r.wp_i = _r.leg_j + 1;
            nav__route_next_leg(_r);
            break;
        case NavRoute.WAIT_STREAM:
            _r.wait -= 1;
            if (_r.wait <= 0) { if (_r.wp_n == 0) nav__route_plan(_r); else nav__route_next_leg(_r); }
            break;
    }
    return _r.state;
}

function nav__route_fail(_r, _why) {
    if (_r.leg >= 0) { nav_release(_r.leg); _r.leg = -1; }
    _r.state = NavRoute.FAILED;
    _r.why = _why;
    global.__navr.st.failed += 1;
}

/// @function nav_route_leg(rh)
/// @returns {Real} The current leg's request handle (read it with nav_result_*; owned by the route), or -1
function nav_route_leg(_rh) {
    var _r = nav__route_of(_rh);
    return (_r == undefined) ? -1 : _r.leg;
}

/// @function nav_route_status(rh)
/// @returns {Real} NavRoute state (FREE for unknown handles)
function nav_route_status(_rh) {
    var _r = nav__route_of(_rh);
    return (_r == undefined) ? NavRoute.FREE : _r.state;
}

/// @function nav_route_state_name(state)
/// @returns {String}
function nav_route_state_name(_s) {
    switch (_s) {
        case NavRoute.FREE: return "free";
        case NavRoute.PLAN: return "plan";
        case NavRoute.COARSE_WAIT: return "coarse_wait";
        case NavRoute.COARSE: return "coarse";
        case NavRoute.LEG: return "leg";
        case NavRoute.WAIT_STREAM: return "wait_stream";
        case NavRoute.WAIT_MAP: return "wait_map";
        case NavRoute.DONE: return "done";
        case NavRoute.FAILED: return "failed";
        case NavRoute.CANCELLED: return "cancelled";
    }
    return "?";
}

/// @function nav_route_info(rh)
/// @description Allocates (console / tests): {state, why, map, hop, hops: [map ids], waypoints, wp_i, coarse_ms,
///              coarse_nodes, leg, goal_map, gx, gy}
/// @returns {Struct|Undefined}
function nav_route_info(_rh) {
    var _r = nav__route_of(_rh);
    if (_r == undefined) return undefined;
    var _hm = [];
    for (var _i = 0; _i < array_length(_r.hops); _i++) array_push(_hm, _r.hops[_i].map + "->" + _r.hops[_i].to);
    return { state: _r.state, why: _r.why, map: _r.cur_map, hop: _r.hop_i, hops: _hm, waypoints: _r.wp_n, wp_i: _r.wp_i,
        coarse_ms: _r.coarse_us / 1000, coarse_nodes: _r.coarse_nodes, leg: _r.leg, goal_map: _r.goal_map, gx: _r.gx, gy: _r.gy };
}

/// @function nav_route_waypoint(rh, i)
/// @returns {Array|Undefined} [x, y] tile of waypoint i (allocates; dev drawing / tests)
function nav_route_waypoint(_rh, _i) {
    var _r = nav__route_of(_rh);
    if (_r == undefined || _i < 0 || _i >= _r.wp_n) return undefined;
    return [_r.wp_x[_i], _r.wp_y[_i]];
}

/// @function nav_route_hop_portal(rh)
/// @returns {Struct|Undefined} The portal rect {map, x, y, w, h, to} the route leads into on its current map (shared)
function nav_route_hop_portal(_rh) {
    var _r = nav__route_of(_rh);
    if (_r == undefined || _r.hop_i >= array_length(_r.hops)) return undefined;
    return _r.hops[_r.hop_i];
}

/// @function nav_route_cancel(rh)
function nav_route_cancel(_rh) {
    var _r = nav__route_of(_rh);
    if (_r == undefined) return;
    if (_r.leg >= 0) { nav_release(_r.leg); _r.leg = -1; }
    var _R = global.__navr;
    if (_R.c_route == _r.index) _R.c_route = -1;
    _r.state = NavRoute.CANCELLED;
}

/// @function nav_route_release(rh)
/// @description Frees the route (cancelling it first). Handles become invalid.
function nav_route_release(_rh) {
    var _r = nav__route_of(_rh);
    if (_r == undefined) return;
    nav_route_cancel(_rh);
    _r.state = NavRoute.FREE;
    _r.gen = (_r.gen + 1) & 0xFFFFFF;
    _r.hops = [];
}

/// @function nav_route_release_owner(owner)
/// @returns {Real} Routes released
function nav_route_release_owner(_owner) {
    var _R = global.__navr;
    var _n = 0;
    for (var _i = 0; _i < NAV_ROUTE_CAP; _i++) {
        var _r = _R.r[_i];
        if (_r.state == NavRoute.FREE || _r.owner != _owner) continue;
        nav_route_release(_r.index | (_r.gen << 8));
        _n += 1;
    }
    return _n;
}

/// @function nav_route_count()
/// @returns {Real} Routes in use
function nav_route_count() {
    var _R = global.__navr;
    var _n = 0;
    for (var _i = 0; _i < NAV_ROUTE_CAP; _i++) if (_R.r[_i].state != NavRoute.FREE) _n += 1;
    return _n;
}

/// @function nav_route_stats()
/// @returns {Struct} Shared counters {started, done, failed, coarse, coarse_ms_max, legs, stream_waits, hops}
function nav_route_stats() {
    return global.__navr.st;
}

// =====================================================================================
// Coarse A* over the chunk graph (one search at a time, sliced in the nav budget)
// =====================================================================================

/// Per frame: hands the coarse context to the most urgent waiting route.
/// @function nav_route_tick()
function nav_route_tick() {
    var _R = global.__navr;
    if (_R.c_route >= 0) {
        var _cr = _R.r[_R.c_route];
        if (_cr.state != NavRoute.COARSE) _R.c_route = -1;
    }
    if (_R.c_route >= 0) return;
    var _pick = -1;
    for (var _i = 0; _i < NAV_ROUTE_CAP; _i++) {
        var _r = _R.r[_i];
        if (_r.state != NavRoute.COARSE_WAIT) continue;
        if (_pick < 0 || _r.pri < _R.r[_pick].pri) _pick = _i;
    }
    if (_pick >= 0) nav__coarse_begin(_R, _R.r[_pick]);
}

/// @function nav_route_collect(jk, jr, jp, jn)
/// @returns {Real} New job count
function nav_route_collect(_jk, _jr, _jp, _jn) {
    var _R = global.__navr;
    if (_R.c_route < 0 || _jn >= array_length(_jk)) return _jn;
    _jk[@ _jn] = NavJob.COARSE; _jr[@ _jn] = _R.c_route; _jp[@ _jn] = _R.r[_R.c_route].pri;
    return _jn + 1;
}

/// @function nav_route_coarse_busy(ri)
/// @returns {Bool} The coarse search of route ri is running
function nav_route_coarse_busy(_ri) {
    var _R = global.__navr;
    return _R.c_route == _ri && _R.r[_ri].state == NavRoute.COARSE;
}

function nav__coarse_h(_R, _c) {
    var _N = global.__nav;
    var _dx = abs(nav__g_rx(_R, _c) - _R.c_gx), _dy = abs(nav__g_ry(_R, _c) - _R.c_gy);
    var _ho = 2 * _N.cmin, _hd = _N.diag[2 * _N.cmin];
    return (_dx > _dy) ? ((_dx - _dy) * _ho + _dy * _hd) : ((_dy - _dx) * _ho + _dx * _hd);
}

function nav__coarse_begin(_R, _r) {
    var _g = nav__route_map_goal(_r);
    var _s = nav_graph_comp_at(_r.px, _r.py);
    var _t = nav_graph_comp_at(_g[0], _g[1]);
    _R.st.coarse += 1;
    if (_s < 0 || _t < 0) { nav__route_fail(_r, "start or goal is in a chunk with no walkable component"); return; }
    if (nav__g_island(_R, _s) != nav__g_island(_R, _t)) { nav__route_fail(_r, "goal unreachable (different island of the chunk graph)"); return; }
    _R.c_route = _r.index;
    _R.c_start = _s;
    _R.c_goal = _t;
    _R.c_gx = nav__g_rx(_R, _t);
    _R.c_gy = nav__g_ry(_R, _t);
    _R.c_stamp += 2;
    _R.c_hsize = 0;
    _R.c_nodes = 0;
    _R.c_st[_s] = _R.c_stamp;
    _R.c_g[_s] = 0;
    _R.c_par[_s] = -1;
    _R.c_par_e[_s] = -1;
    nav__coarse_push(_R, _s, nav__coarse_h(_R, _s));
    _r.state = NavRoute.COARSE;
    _r.coarse_us = 0;
}

function nav__coarse_push(_R, _c, _key) {
    if (_R.c_hsize >= array_length(_R.c_hn)) return;
    var _hn = _R.c_hn, _hk = _R.c_hk;
    var _p = _R.c_hsize;
    _R.c_hsize += 1;
    while (_p > 0) {
        var _q = (_p - 1) >> 1;
        if (_hk[_q] <= _key) break;
        _hn[_p] = _hn[_q]; _hk[_p] = _hk[_q];
        _p = _q;
    }
    _hn[_p] = _c; _hk[_p] = _key;
}

function nav__coarse_pop(_R) {
    var _hn = _R.c_hn, _hk = _R.c_hk;
    var _top = _hn[0];
    var _n = _R.c_hsize - 1;
    _R.c_hsize = _n;
    if (_n <= 0) return _top;
    var _v = _hn[_n], _key = _hk[_n];
    var _i = 0;
    while (true) {
        var _l = _i * 2 + 1;
        if (_l >= _n) break;
        var _rr = _l + 1;
        var _c = (_rr < _n && _hk[_rr] < _hk[_l]) ? _rr : _l;
        if (_hk[_c] >= _key) break;
        _hn[_i] = _hn[_c]; _hk[_i] = _hk[_c];
        _i = _c;
    }
    _hn[_i] = _v; _hk[_i] = _key;
    return _top;
}

/// One slice of the coarse search (route ri). Lazy-deletion heap: stale entries are skipped.
/// @function nav_route_coarse_step(ri, units, deadline)
/// @returns {Real} Budget units used
function nav_route_coarse_step(_ri, _units, _deadline) {
    var _R = global.__navr;
    var _r = _R.r[_ri];
    if (_R.c_route != _ri || _r.state != NavRoute.COARSE) return 1;
    var _t0 = get_timer();
    var _b = _R.g_buf;
    var _closed = _R.c_stamp + 1;
    var _used = 0, _k = 0;
    var _found = false;
    while (_R.c_hsize > 0) {
        if (_used >= _units) break;
        if ((_k & 7) == 7 && get_timer() >= _deadline) break;
        _k += 1;
        var _u = nav__coarse_pop(_R);
        if (_R.c_cl[_u] == _closed) continue;
        _R.c_cl[_u] = _closed;
        _used += NAV_ROUTE_COARSE_U;
        _R.c_nodes += 1;
        if (_u == _R.c_goal) { _found = true; break; }
        var _gu = _R.c_g[_u];
        var _e0 = nav__g_edge_first(_R, _u), _e1 = nav__g_edge_first(_R, _u + 1);
        for (var _e = _e0; _e < _e1; _e++) {
            var _eo = _R.o_edge + _e * 12;
            var _v = buffer_peek(_b, _eo, buffer_u32);
            if (_R.c_cl[_v] == _closed) continue;
            var _ng = _gu + buffer_peek(_b, _eo + 4, buffer_u32);
            if (_R.c_st[_v] == _R.c_stamp && _ng >= _R.c_g[_v]) continue;
            _R.c_st[_v] = _R.c_stamp;
            _R.c_g[_v] = _ng;
            _R.c_par[_v] = _u;
            _R.c_par_e[_v] = _e;
            nav__coarse_push(_R, _v, _ng + nav__coarse_h(_R, _v));
        }
    }
    var _dt = get_timer() - _t0;
    _r.coarse_us += _dt;
    _r.coarse_nodes = _R.c_nodes;
    if (_found) nav__coarse_finish(_R, _r);
    else if (_R.c_hsize == 0) { _R.c_route = -1; nav__route_fail(_r, "no chunk-graph path"); }
    if (_r.state != NavRoute.COARSE) {
        _R.st.coarse_ms_max = max(_R.st.coarse_ms_max, _r.coarse_us / 1000);
        _R.c_route = -1;
    }
    return max(1, _used);
}

/// Path of components -> waypoints: the portal cell of every chunk crossing, then the goal.
function nav__coarse_finish(_R, _r) {
    var _n = 0;
    var _c = _R.c_goal;
    while (_c != _R.c_start && _c >= 0) { _n += 1; _c = _R.c_par[_c]; }
    if (_n + 1 > NAV_ROUTE_WP) { nav__route_fail(_r, "coarse path too long (" + string(_n) + " crossings)"); return; }
    var _i = _n - 1;
    _c = _R.c_goal;
    while (_c != _R.c_start && _c >= 0) {
        var _eo = _R.o_edge + _R.c_par_e[_c] * 12;
        _r.wp_x[_i] = buffer_peek(_R.g_buf, _eo + 8, buffer_u16);
        _r.wp_y[_i] = buffer_peek(_R.g_buf, _eo + 10, buffer_u16);
        _i -= 1;
        _c = _R.c_par[_c];
    }
    var _g = nav__route_map_goal(_r);
    _r.wp_x[_n] = _g[0];
    _r.wp_y[_n] = _g[1];
    _r.wp_n = _n + 1;
    _r.wp_i = 0;
    _r.leg = -1;
    if (_r.coarse_only) { _r.state = NavRoute.DONE; return; }
    _r.state = NavRoute.LEG;
    nav__route_next_leg(_r);
}

/// @function nav_route_coarse_sync(sx, sy, gx, gy)
/// @description Step 45: the chunk-graph search finished at once, for abstract travel. Uses the graph only (never the
///              loaded map), so the answer depends on the two tiles alone; its own scratch space leaves a running
///              route search alone.
/// @returns {Array|Undefined} Flat [x0, y0, ...] tiles of the chunk crossings and then the goal; undefined = no path
function nav_route_coarse_sync(_sx, _sy, _gx, _gy) {
    var _s = nav_graph_comp_at(_sx, _sy, true), _t = nav_graph_comp_at(_gx, _gy, true);
    if (_s < 0 || _t < 0) return undefined;
    var _R = global.__navr;
    if (nav__g_island(_R, _s) != nav__g_island(_R, _t)) return undefined;
    static _H = undefined;
    if (_H == undefined || array_length(_H.g) != _R.ncomp) {
        _H = { g: array_create(_R.ncomp, 0), par: array_create(_R.ncomp, -1), pe: array_create(_R.ncomp, -1),
            seen: array_create(_R.ncomp, 0), closed: array_create(_R.ncomp, 0), stamp: 0,
            c_hn: array_create(max(16, _R.nedge + 16), 0), c_hk: array_create(max(16, _R.nedge + 16), 0), c_hsize: 0 };
    }
    var _N = global.__nav;
    var _ho = 2 * _N.cmin, _hd = _N.diag[2 * _N.cmin];
    var _tx = nav__g_rx(_R, _t), _ty = nav__g_ry(_R, _t);
    _H.stamp += 1;
    var _k = _H.stamp;
    _H.c_hsize = 0;
    _H.seen[_s] = _k;
    _H.g[_s] = 0;
    _H.par[_s] = -1;
    nav__coarse_push(_H, _s, 0);
    var _found = false;
    var _b = _R.g_buf;
    while (_H.c_hsize > 0) {
        var _u = nav__coarse_pop(_H);
        if (_H.closed[_u] == _k) continue;
        _H.closed[_u] = _k;
        if (_u == _t) { _found = true; break; }
        var _gu = _H.g[_u];
        var _e1 = nav__g_edge_first(_R, _u + 1);
        for (var _e = nav__g_edge_first(_R, _u); _e < _e1; _e++) {
            var _eo = _R.o_edge + _e * 12;
            var _v = buffer_peek(_b, _eo, buffer_u32);
            if (_H.closed[_v] == _k) continue;
            var _ng = _gu + buffer_peek(_b, _eo + 4, buffer_u32);
            if (_H.seen[_v] == _k && _ng >= _H.g[_v]) continue;
            _H.seen[_v] = _k;
            _H.g[_v] = _ng;
            _H.par[_v] = _u;
            _H.pe[_v] = _e;
            var _dx = abs(nav__g_rx(_R, _v) - _tx), _dy = abs(nav__g_ry(_R, _v) - _ty);
            nav__coarse_push(_H, _v, _ng + ((_dx > _dy) ? ((_dx - _dy) * _ho + _dy * _hd) : ((_dy - _dx) * _ho + _dx * _hd)));
        }
    }
    if (!_found) return undefined;
    var _n = 0;
    for (var _c = _t; _c != _s && _c >= 0; _c = _H.par[_c]) _n += 1;
    var _out = array_create((_n + 1) * 2, 0);
    var _i = _n - 1;
    for (var _d = _t; _d != _s && _d >= 0; _d = _H.par[_d]) {
        var _po = _R.o_edge + _H.pe[_d] * 12;
        _out[_i * 2] = buffer_peek(_b, _po + 8, buffer_u16);
        _out[_i * 2 + 1] = buffer_peek(_b, _po + 10, buffer_u16);
        _i -= 1;
    }
    _out[_n * 2] = _gx;
    _out[_n * 2 + 1] = _gy;
    return _out;
}

/// map_entered: routes waiting for this hop move on (plan on the next nav_route_update with the owner's position).
function nav__route_on_map_entered(_p) {
    var _R = global.__navr;
    for (var _i = 0; _i < NAV_ROUTE_CAP; _i++) {
        var _r = _R.r[_i];
        if (_r.state == NavRoute.FREE || _r.state == NavRoute.DONE || _r.state == NavRoute.FAILED || _r.state == NavRoute.CANCELLED) continue;
        if (_r.hop_i < array_length(_r.hops) && _r.hops[_r.hop_i].to == _p.map_id) {
            _r.hop_i += 1;
            _r.cur_map = _p.map_id;
            if (_r.leg >= 0) { nav_release(_r.leg); _r.leg = -1; }     // cancelled with the old map (map_leaving)
            _r.wp_n = 0;
            _r.state = NavRoute.PLAN;
            _R.st.hops += 1;
        } else if (_p.map_id != _r.cur_map && _r.leg >= 0) {
            nav_release(_r.leg);
            _r.leg = -1;
            if (_r.state == NavRoute.LEG) _r.state = NavRoute.PLAN;       // replanned when the owner is back on its map
        }
    }
}
