// scr_nav_dev (IDE folder Debug) — Step 13 navigation, dev side: console commands (path, nav stats, nav stress,
// nav field, nav obstacles, nav cache, nav debug, nav follow), the debug drawing (WORLD_UI pass: last path, explored
// nodes, route waypoints, flow-field arrows, overlay obstacles) and the dev-overlay "nav" section. `nav follow`
// walks the WORLD_DEMO focus along the last path / route with nav_move + stuck detection (tests routes, hops and
// collision in game). Docs: docs/systems/navigation.md.

#macro NDEV_OWNER       "nav_dev"
#macro NDEV_NODES_CAP   12000       // explored nodes recorded for `nav debug` (pairs)
#macro NDEV_SHOW_FRAMES 900         // a shown path / field stays 15 s
#macro NDEV_WALK_SPEED  80          // follow speed px/s

/// @function nav_dev_init()
function nav_dev_init() {
    global.__ndev = {
        debug: false, nodes: array_create(NDEV_NODES_CAP * 2, 0), nodes_n: 0,
        path_h: -1, route_h: -1, show: 0, field_h: -1, field_show: 0,
        stress: undefined, follow: false, fw_h: -1, fw_i: 0, stuck: nav_stuck_create("nav_dev"), radius: 6,
        ov_tiles: array_create(512, 0), last_msg: ""
    };
    render_register(RenderPass.WORLD_UI, NDEV_OWNER, nav_dev__draw_world_ui);
    con_register("path", "path from the focus to tile x y [map id] (far / other map: route)", nav_dev__cmd_path,
        [{ name: "x", type: "int" }, { name: "y", type: "int" }, { name: "map", type: "string", optional: true, def: "" }]);
    con_register("nav stats", "requests, budget (ms avg / max), cache, fields, routes, overlay", nav_dev__cmd_stats);
    con_register("nav stress", "queue n random paths around the focus; reports frame cost when drained", nav_dev__cmd_stress,
        [{ name: "n", type: "int", optional: true, def: 200 }]);
    con_register("nav field", "flow field to tile x y (default: the focus) drawn as arrows for 15 s", nav_dev__cmd_field,
        [{ name: "x", type: "int", optional: true, def: -1 }, { name: "y", type: "int", optional: true, def: -1 }]);
    con_register("nav obstacles", "dynamic obstacle tokens (doors) and their tiles", nav_dev__cmd_obstacles);
    con_register("nav cache", "path cache info; nav cache clear drops every cached path", nav_dev__cmd_cache,
        [{ name: "action", type: "string", optional: true, def: "" }]);
    con_register("nav debug", "draw explored nodes, paths, waypoints, overlay (nav debug on|off)", nav_dev__cmd_debug,
        [{ name: "on", type: "bool", optional: true }]);
    con_register("nav follow", "WORLD_DEMO focus walks the last path / route (nav follow on|off)", nav_dev__cmd_follow,
        [{ name: "on", type: "bool", optional: true }]);
    dev_overlay_add_section("nav", nav_dev__overlay_lines);
}

/// @function nav_dev_shutdown()
function nav_dev_shutdown() {
    if (!variable_global_exists("__ndev") || global.__ndev == undefined) return;
    render_unregister_owner(NDEV_OWNER);
    global.__ndev = undefined;
}

/// Explored node (A* contexts call this only for requests submitted with debug: true).
/// @function nav_dev_note_node(x, y)
function nav_dev_note_node(_x, _y) {
    var _D = global.__ndev;
    if (_D == undefined || _D.nodes_n >= NDEV_NODES_CAP) return;
    _D.nodes[_D.nodes_n * 2] = _x;
    _D.nodes[_D.nodes_n * 2 + 1] = _y;
    _D.nodes_n += 1;
}

/// @function nav_dev_update()
/// @description obj_game Step, after nav_update: stress batch report, `nav follow` walker, timers.
function nav_dev_update() {
    if (!variable_global_exists("__ndev") || global.__ndev == undefined || !nav_ready()) return;
    var _D = global.__ndev;
    if (_D.show > 0) _D.show -= 1;
    if (_D.field_show > 0) {
        _D.field_show -= 1;
        if (_D.field_show == 0 && _D.field_h >= 0) { nav_field_release(_D.field_h); _D.field_h = -1; }
    }
    if (_D.stress != undefined) nav_dev__stress_poll(_D);
    if (_D.route_h >= 0) {
        var _st = nav_route_update(_D.route_h, world_focus_x(), world_focus_y());
        if (_st == NavRoute.DONE || _st == NavRoute.FAILED) {
            var _I = nav_route_info(_D.route_h);
            con_print("route " + nav_route_state_name(_st) + ((_I.why != "") ? " - " + _I.why : "") + " (hops " + string(_I.hop) + ", coarse "
                + string_format(_I.coarse_ms, 1, 2) + " ms / " + string(_I.coarse_nodes) + " nodes)", (_st == NavRoute.DONE) ? ConLine.OK : ConLine.WARN);
            nav_route_release(_D.route_h);
            _D.route_h = -1;
        }
    }
    if (_D.follow) nav_dev__follow_step(_D);
}

/// The handle whose path is followed / drawn: the route's leg, else the last `path`.
function nav_dev__cur_path(_D) {
    if (_D.route_h >= 0) return nav_route_leg(_D.route_h);
    return _D.path_h;
}

function nav_dev__follow_step(_D) {
    if (!world_maps_active()) return;
    var _h = nav_dev__cur_path(_D);
    var _fx = world_focus_x(), _fy = world_focus_y();
    var _n = nav_result_count(_h);
    if (_n <= 0) { nav_stuck_update(_D.stuck, _fx, _fy, false); return; }
    // target waypoint: remembered per path and only ever advanced (picking the closest one each frame turned the
    // walker back towards the waypoint it had just left - it oscillated and never progressed)
    var _P = nav_result_points(_h);
    if (_h != _D.fw_h || _D.fw_i >= _n) {
        _D.fw_h = _h;
        var _best = infinity;
        _D.fw_i = 0;
        for (var _i = 0; _i < _n; _i++) {
            var _d = point_distance(_fx, _fy, _P[_i * 2], _P[_i * 2 + 1]);
            if (_d < _best) { _best = _d; _D.fw_i = _i; }
        }
    }
    var _k = _D.fw_i;
    while (_k < _n - 1 && point_distance(_fx, _fy, _P[_k * 2], _P[_k * 2 + 1]) < 4) _k += 1;
    _D.fw_i = _k;
    var _tx = _P[_k * 2], _ty = _P[_k * 2 + 1];
    var _dist = point_distance(_fx, _fy, _tx, _ty);
    if (_dist < 1) { nav_stuck_update(_D.stuck, _fx, _fy, false); return; }
    var _sp = min(_dist, NDEV_WALK_SPEED * DT);
    var _R = nav_move(undefined, _fx, _fy, (_tx - _fx) / _dist * _sp, (_ty - _fy) / _dist * _sp, _D.radius);
    world_set_focus(_R.x, _R.y);
    cam_set_target(_R.x, _R.y);
    bld_set_tracked(_R.x, _R.y, true);
    var _s = nav_stuck_update(_D.stuck, _R.x, _R.y, true);
    if (_s == 1 && _D.route_h < 0 && _D.path_h >= 0) {
        var _gx = floor(_P[(_n - 1) * 2] / TILE), _gy = floor(_P[(_n - 1) * 2 + 1] / TILE);
        nav_release(_D.path_h);
        _D.path_h = nav_submit(floor(_R.x / TILE), floor(_R.y / TILE), _gx, _gy, { owner: NDEV_OWNER, priority: 0, radius: _D.radius, keep: true, callback: nav_dev__path_done });
        con_warn("follow: no progress - repath");
    } else if (_s == 2) {
        var _stx = floor(_R.x / TILE), _sty = floor(_R.y / TILE);
        con_warn("follow: stuck at tile (" + string(_stx) + "," + string(_sty) + "), cost " + string(map_cost_in(map_active(), _stx, _sty))
            + ", heading to waypoint " + string(_k) + "/" + string(_n) + " (" + string(floor(_tx / TILE)) + "," + string(floor(_ty / TILE)) + ")"
            + (_D.route_h >= 0 ? ", route " + nav_route_state_name(nav_route_status(_D.route_h)) : "") + " - nav_stuck emitted, follow off");
        _D.follow = false;
    }
}

// =====================================================================================
// Commands
// =====================================================================================

function nav_dev__need() {
    if (!nav_ready() || map_active() == undefined) { con_error("nav: no active map (world demo on, or load a game)"); return false; }
    return true;
}

function nav_dev__cmd_path(_a) {
    if (!nav_dev__need()) return;
    var _D = global.__ndev;
    var _M = map_active();
    var _sx = world_tile_of(world_focus_x()), _sy = world_tile_of(world_focus_y());
    if (_D.path_h >= 0) { nav_release(_D.path_h); _D.path_h = -1; }
    if (_D.route_h >= 0) { nav_route_release(_D.route_h); _D.route_h = -1; }
    _D.nodes_n = 0;
    _D.show = NDEV_SHOW_FRAMES;
    var _map = (_a.map == "") ? world_maps_current_id() : _a.map;
    var _far = max(abs(_a.x - _sx), abs(_a.y - _sy)) > nav_cfg().leg_tiles;
    if (_map != world_maps_current_id() || _far) {
        _D.route_h = nav_route_start(_sx, _sy, _map, _a.x, _a.y, { owner: NDEV_OWNER, priority: 0, radius: _D.radius });
        if (_D.route_h < 0) { con_error("path: route pool full"); return; }
        var _I = nav_route_info(_D.route_h);
        con_print("route (" + string(_sx) + "," + string(_sy) + ") " + world_maps_current_id() + " -> (" + string(_a.x) + "," + string(_a.y) + ") " + _map
            + ": " + nav_route_state_name(_I.state) + ((_I.why != "") ? " - " + _I.why : "") + ((array_length(_I.hops) > 0) ? ", hops " + string(_I.hops) : "")
            + " (nav follow to walk it)");
        return;
    }
    _D.path_h = nav_submit(_sx, _sy, _a.x, _a.y, { map: _M, owner: NDEV_OWNER, priority: 0, radius: _D.radius, debug: _D.debug, keep: true, callback: nav_dev__path_done });
    if (_D.path_h < 0) con_error("path: request pool full");
    else con_print("path (" + string(_sx) + "," + string(_sy) + ") -> (" + string(_a.x) + "," + string(_a.y) + ") queued");
}

/// Callback: report, keep the result for drawing / following (returns true = the request is not auto-released).
function nav_dev__path_done(_h, _st) {
    var _I = nav_result_info(_h);
    if (_I == undefined) return false;
    var _cache = ["", ", cache hit", ", cache hit (trimmed)", ", line of sight"];
    con_print("path " + nav_status_name(_st) + ((_I.reason != "") ? " (" + _I.reason + ")" : "") + ": " + string(_I.points) + " waypoints, "
        + string_format(_I.length / TILE, 1, 1) + " tiles, cost " + string(_I.cost) + ", " + string(_I.nodes) + " nodes, "
        + string_format(_I.ms, 1, 3) + " ms over " + string(_I.frames) + " frame(s)" + _cache[clamp(_I.cache, 0, 3)],
        (_st == NavStatus.DONE) ? ConLine.OK : ConLine.WARN);
    return true;
}

function nav_dev__cmd_stats(_a) {
    if (!nav_ready()) { con_error("nav: not initialised"); return; }
    var _S = nav_stats();
    var _C = nav_cfg();
    con_print("requests: submitted " + string(_S.submitted) + ", done " + string(_S.done) + ", partial " + string(_S.partial) + ", failed " + string(_S.failed)
        + ", cancelled " + string(_S.cancelled) + ", refused " + string(_S.rejected) + ", stale released " + string(_S.released_stale)
        + " | queue " + string(_S.queue) + ", busy contexts " + string(_S.busy) + "/" + string(NAV_CTX) + ", free slots " + string(_S.free_slots));
    con_print("budget: " + string(_C.nodes) + " nodes / " + string(_C.ms) + " ms per frame (cap " + string(_C.ms_cap) + "): last " + string_format(_S.ms_last, 1, 3)
        + " ms, avg " + string_format(_S.ms_avg, 1, 3) + ", max " + string_format(_S.ms_max, 1, 3) + " (120 f), worst ever " + string_format(_S.f_us_max_all / 1000, 1, 3)
        + ", over cap " + string(_S.f_us_over_cap) + " | " + string_format(_S.nodes_per_ms, 1, 0) + " nodes/ms, " + string(_S.nodes_total) + " nodes total");
    var _ci = nav_cache_info();
    con_print("cache: " + string(_ci.count) + "/" + string(_ci.cap) + ", hits " + string(_S.cache_hits) + ", trimmed " + string(_S.cache_trims) + ", misses "
        + string(_S.cache_misses) + ", stale " + string(_S.cache_stale) + ", evicted " + string(_S.cache_evict) + ", LOS shortcuts " + string(_S.los_hits)
        + ", restarts " + string(_S.restarts) + " | paths live " + string(_ci.paths_live) + ", pool free " + string(_ci.paths_free));
    var _F = nav_field_stats();
    var _R = nav_route_stats();
    con_print("fields " + string(_F.fields) + "/" + string(_F.pool) + " (builds " + string(_F.builds) + ", rebuilds " + string(_F.rebuilds) + ") | routes "
        + string(nav_route_count()) + " (started " + string(_R.started) + ", done " + string(_R.done) + ", failed " + string(_R.failed) + ", coarse max "
        + string_format(_R.coarse_ms_max, 1, 2) + " ms, legs " + string(_R.legs) + ", stream waits " + string(_R.stream_waits) + ", hops " + string(_R.hops)
        + ") | graph " + (nav_graph_ready() ? "loaded" : "not loaded") + " | overlay " + string(_S.overlay_tiles) + " tiles / " + string(_S.overlay_tokens)
        + " tokens (v" + string(_S.overlay_version) + "), clearance chunks " + string(global.__nav.clr_n) + " (built " + string(_S.clr_built) + ")");
}

function nav_dev__cmd_stress(_a) {
    if (!nav_dev__need()) return;
    var _D = global.__ndev;
    if (_D.stress != undefined) { con_warn("nav stress: a batch is still running"); return; }
    var _n = clamp(_a.n, 1, NAV_REQ_CAP - 8);
    var _M = map_active();
    var _sx = world_tile_of(world_focus_x()), _sy = world_tile_of(world_focus_y());
    var _rng = rng_stream_create("nav_stress", 1300 + _n);
    var _hs = array_create(_n, -1);
    nav_stats_reset_frame_max();
    var _q = 0;
    for (var _i = 0; _i < _n; _i++) {
        var _ax = _sx + rng_int(_rng, -40, 40), _ay = _sy + rng_int(_rng, -40, 40);
        var _bx = _sx + rng_int(_rng, -40, 40), _by = _sy + rng_int(_rng, -40, 40);
        _hs[_i] = nav_submit(_ax, _ay, _bx, _by, { map: _M, owner: NDEV_OWNER + "_stress", priority: rng_int(_rng, 0, 3), cache: false });
        if (_hs[_i] >= 0) _q += 1;
    }
    _D.stress = { h: _hs, n: _n, frames: 0, us: 0, us_max: 0, t0: get_timer(), done: 0, part: 0, fail: 0, open: _q };
    con_print("nav stress: " + string(_q) + " requests queued around (" + string(_sx) + "," + string(_sy) + ")");
}

function nav_dev__stress_poll(_D) {
    var _B = _D.stress;
    _B.frames += 1;
    var _us = global.__nav.last_us;
    _B.us += _us;
    _B.us_max = max(_B.us_max, _us);
    // tally each request once as it finishes and release it at once (the 30 s leak guard never sees them)
    var _open = 0;
    for (var _i = 0; _i < _B.n; _i++) {
        var _h = _B.h[_i];
        if (_h < 0) continue;
        var _st = nav_status(_h);
        if (_st == NavStatus.QUEUED || _st == NavStatus.RUNNING) { _open += 1; continue; }
        if (_st == NavStatus.DONE) _B.done += 1;
        else if (_st == NavStatus.PARTIAL) _B.part += 1;
        else if (_st == NavStatus.FAILED) _B.fail += 1;
        nav_release(_h);
        _B.h[_i] = -1;
    }
    _B.open = _open;
    if ((_B.frames mod 600) == 0 && _open > 0) con_print("nav stress: " + string(_open) + " still open after " + string(_B.frames div 60) + " s (done " + string(_B.done) + ")");
    if (_open > 0 && _B.frames < 18000) return;            // 5 min (the VM drains ~30 nodes / ms)
    for (var _j = 0; _j < _B.n; _j++) if (_B.h[_j] >= 0) nav_cancel(_B.h[_j]);
    for (var _j2 = 0; _j2 < _B.n; _j2++) if (_B.h[_j2] >= 0) nav_release(_B.h[_j2]);
    var _done = _B.done, _part = _B.part, _fail = _B.fail;
    var _avg = _B.us / max(1, _B.frames) / 1000;
    con_print("nav stress: " + string(_B.n) + " requests in " + string(_B.frames) + " frames: done " + string(_done) + ", partial " + string(_part) + ", failed "
        + string(_fail) + (_open > 0 ? ", UNFINISHED " + string(_open) : "") + " | nav ms/frame avg " + string_format(_avg, 1, 3) + " (≤ 1.0), worst "
        + string_format(_B.us_max / 1000, 1, 3) + " (≤ " + string(nav_cfg().ms_cap) + ")", (_avg <= 1.0 && _B.us_max <= nav_cfg().ms_cap * 1000 && _open == 0) ? ConLine.OK : ConLine.WARN);
    _D.stress = undefined;
}

function nav_dev__cmd_field(_a) {
    if (!nav_dev__need()) return;
    var _D = global.__ndev;
    var _x = (_a.x < 0) ? world_tile_of(world_focus_x()) : _a.x;
    var _y = (_a.y < 0) ? world_tile_of(world_focus_y()) : _a.y;
    if (_D.field_h >= 0) nav_field_release(_D.field_h);
    _D.field_h = nav_field_request(_x, _y, { owner: NDEV_OWNER, priority: 0 });
    _D.field_show = NDEV_SHOW_FRAMES;
    if (_D.field_h < 0) con_error("nav field: refused (goal outside the map or every field in use)");
    else con_print("nav field to (" + string(_x) + "," + string(_y) + ") building (" + string(nav_cfg().field_window) + "² window); arrows for 15 s");
}

function nav_dev__cmd_obstacles(_a) {
    if (!nav_ready()) return;
    var _L = nav_obstacle_list();
    con_print(string(array_length(_L)) + " obstacle token(s), " + string(nav_stats().overlay_tiles) + " tile(s), version " + string(nav_obstacle_version()));
    for (var _i = 0; _i < min(40, array_length(_L)); _i++) con_print("  " + _L[_i][0] + ": " + string(_L[_i][1]) + " tile(s) at (" + string(_L[_i][2]) + "," + string(_L[_i][3]) + ")");
}

function nav_dev__cmd_cache(_a) {
    if (!nav_ready()) return;
    if (_a.action == "clear") { var _n = nav_cache_count(); nav_cache_clear(); con_ok("nav cache: " + string(_n) + " path(s) dropped"); return; }
    if (_a.action != "") { con_error("nav cache: unknown action '" + _a.action + "' (clear)"); return; }
    var _ci = nav_cache_info();
    var _S = nav_stats();
    con_print("nav cache: " + string(_ci.count) + "/" + string(_ci.cap) + " entries, hits " + string(_S.cache_hits) + ", trimmed " + string(_S.cache_trims)
        + ", misses " + string(_S.cache_misses) + ", stale " + string(_S.cache_stale) + ", inserted " + string(_S.cache_inserts));
}

function nav_dev__cmd_debug(_a) {
    var _D = global.__ndev;
    _D.debug = (_a.on == undefined) ? !_D.debug : _a.on;
    con_ok("nav debug " + (_D.debug ? "on (explored nodes recorded by `path`; cyan path, yellow waypoints, red obstacles, arrows = field)" : "off"));
}

function nav_dev__cmd_follow(_a) {
    var _D = global.__ndev;
    _D.follow = (_a.on == undefined) ? !_D.follow : _a.on;
    nav_stuck_reset(_D.stuck, world_focus_x(), world_focus_y());
    con_ok("nav follow " + (_D.follow ? "on (WORLD_DEMO focus walks the last path / route at 80 px/s, radius 6)" : "off"));
    if (_D.follow && _D.path_h < 0 && _D.route_h < 0) con_warn("nav follow: no path yet - type path x y (world info prints the focus tile); the focus walks it when it is ready");
    else if (_D.follow && !world_maps_active()) con_warn("nav follow: needs WORLD_DEMO (the focus walks on the overworld / a world map)");
}

// =====================================================================================
// Overlay + drawing
// =====================================================================================

function nav_dev__overlay_lines(_L, _Cc) {
    if (!nav_ready()) return;
    var _S = nav_stats();
    array_push(_L, "nav: " + string_format(_S.ms_avg, 1, 3) + " ms avg " + string_format(_S.ms_max, 1, 3) + " max | queue " + string(_S.queue)
        + " busy " + string(_S.busy) + " | cache " + string(nav_cache_count()) + " hit " + string(_S.cache_hits) + " | fields " + string(nav_field_count())
        + " routes " + string(nav_route_count()) + " | obst " + string(_S.overlay_tiles));
    array_push(_Cc, (_S.ms_max > nav_cfg().ms_cap) ? c_red : ((_S.ms_avg > 1.0) ? c_yellow : c_white));
}

function nav_dev__draw_world_ui() {
    var _D = global.__ndev;
    if (_D == undefined || !nav_ready() || map_active() == undefined) return;
    var _vx0 = cam_view_x(), _vy0 = cam_view_y();
    var _vx1 = _vx0 + VIEW_W, _vy1 = _vy0 + VIEW_H;
    var _col = draw_get_colour(), _al = draw_get_alpha();
    if (_D.debug && _D.show > 0) {
        for (var _i = 0; _i < _D.nodes_n; _i++) {
            var _nx = _D.nodes[_i * 2] * TILE, _ny = _D.nodes[_i * 2 + 1] * TILE;
            if (_nx + TILE < _vx0 || _ny + TILE < _vy0 || _nx > _vx1 || _ny > _vy1) continue;
            render_rect(_nx + 6, _ny + 6, 4, 4, c_orange, 0.45);
        }
    }
    if (_D.show > 0 || _D.follow) {
        var _h = nav_dev__cur_path(_D);
        var _n = nav_result_count(_h);
        if (_n > 0) {
            var _P = nav_result_points(_h);
            draw_set_alpha(0.9);
            draw_set_colour(c_aqua);
            for (var _k = 0; _k < _n - 1; _k++) draw_line_width(_P[_k * 2], _P[_k * 2 + 1], _P[_k * 2 + 2], _P[_k * 2 + 3], 1);
            for (var _m = 0; _m < _n; _m++) render_rect(_P[_m * 2] - 1, _P[_m * 2 + 1] - 1, 3, 3, c_white, 0.9);
        }
        if (_D.route_h >= 0) {
            var _I = nav_route_info(_D.route_h);
            for (var _w = 0; _I != undefined && _w < _I.waypoints; _w++) {
                var _wp = nav_route_waypoint(_D.route_h, _w);
                render_rect_outline(_wp[0] * TILE, _wp[1] * TILE, TILE, TILE, (_w < _I.wp_i) ? c_gray : c_yellow, 0.9);
            }
            var _hp = nav_route_hop_portal(_D.route_h);
            if (_hp != undefined) render_rect_outline(_hp.x * TILE, _hp.y * TILE, _hp.w * TILE, _hp.h * TILE, c_fuchsia, 1);
        }
    }
    if (_D.debug) {
        var _on = nav_obstacle_tiles_in(floor(_vx0 / TILE), floor(_vy0 / TILE), floor(_vx1 / TILE), floor(_vy1 / TILE), _D.ov_tiles);
        for (var _o = 0; _o < _on; _o++) render_rect_outline(_D.ov_tiles[_o * 2] * TILE + 1, _D.ov_tiles[_o * 2 + 1] * TILE + 1, TILE - 2, TILE - 2, c_red, 0.9);
    }
    if (_D.field_h >= 0 && _D.field_show > 0 && nav_field_ready(_D.field_h)) {
        draw_set_colour(c_lime);
        draw_set_alpha(0.7);
        var _tx0 = floor(_vx0 / TILE), _ty0 = floor(_vy0 / TILE), _tx1 = floor(_vx1 / TILE), _ty1 = floor(_vy1 / TILE);
        for (var _ty = _ty0; _ty <= _ty1; _ty++) for (var _tx = _tx0; _tx <= _tx1; _tx++) {
            var _dir = nav_field_dir(_D.field_h, _tx, _ty);
            if (_dir < 0) continue;
            var _cx = _tx * TILE + 8, _cy = _ty * TILE + 8;
            if (_dir == 8) { render_rect(_cx - 3, _cy - 3, 6, 6, c_lime, 0.9); continue; }
            draw_line(_cx, _cy, _cx + global.__nav_dx[_dir] * 6, _cy + global.__nav_dy[_dir] * 6);
        }
    }
    draw_set_colour(_col);
    draw_set_alpha(_al);
}
