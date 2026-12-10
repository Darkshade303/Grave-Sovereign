// scr_nav_selftests (IDE folder Nav) — Step 13 selftests: A* optimality against a reference Dijkstra on 20 seeded
// 64×64 grids, no corner cutting / squeezing (search and collision), dynamic obstacles (door token closed / open),
// budget under 200 queued requests, cache hit / trimmed reuse / invalidation after map_set_terrain, partial paths
// to an enclosed goal, smoothing validity + size class 2 avoiding a 1-tile gap, flow-field descent from 100 points,
// cross-map hop planning, collision sliding / push-out, stuck detection, the chunk graph.
// Test maps are private (never active); the dynamic overlay is pinned to them while a test runs.

/// @function selftest_register_nav()
function selftest_register_nav() {
    selftest_register("nav.optimal_vs_dijkstra", selftest_nav_optimal);
    selftest_register("nav.no_squeeze", selftest_nav_no_squeeze);
    selftest_register("nav.door_obstacle", selftest_nav_door);
    selftest_register("nav.budget_200", selftest_nav_budget);
    selftest_register("nav.cache", selftest_nav_cache);
    selftest_register("nav.partial", selftest_nav_partial);
    selftest_register("nav.smoothing", selftest_nav_smoothing);
    selftest_register("nav.size_class_gap", selftest_nav_size_gap);
    selftest_register("nav.field_descent", selftest_nav_field);
    selftest_register("nav.cross_map", selftest_nav_cross_map);
    selftest_register("nav.collision", selftest_nav_collision);
    selftest_register("nav.stuck", selftest_nav_stuck);
    selftest_register("nav.graph", selftest_nav_graph);
}

// ------------------------------------------------------------------------------------- helpers

/// w×h test map from a cost grid generator: cell value 0 grass (32), 1 mud (51), 2 road (26), 3 cliff (solid).
function selftest__nav_map(_w, _h, _cells) {
    var _M = map_create(_w, _h, "selftest_nav");
    var _ids = [map_terrain_id("grass_lush"), map_terrain_id("mud_swamp"), map_terrain_id("road_dirt"), map_terrain_id("cliff")];
    for (var _i = 0; _i < 4; _i++) if (_ids[_i] < 0) throw "selftest nav: terrain registry lacks grass_lush / mud_swamp / road_dirt / cliff";
    for (var _y = 0; _y < _h; _y++) for (var _x = 0; _x < _w; _x++) map_bulk_set(_M, MapLayer.TERRAIN, _x, _y, _ids[_cells[_y * _w + _x]]);
    map_bulk_finish(_M);
    return _M;
}

function selftest__nav_cells(_w, _h, _v) {
    return array_create(_w * _h, _v);
}

/// Runs the scheduler (big budget) until request h ends. Returns frames used (throws after max).
function selftest__nav_wait(_h, _max = 2000) {
    for (var _f = 1; _f <= _max; _f++) {
        if (nav_finished(_h)) return _f;
        nav_update_budget(50, 100000);
    }
    if (!nav_finished(_h)) throw "request did not finish in " + string(_max) + " frames";
    return _max;
}

/// Reference Dijkstra (ds_priority) with the nav cost model: orth = ca + cb, diag = table, no corner cutting.
/// Returns the cost, or -1 when unreachable.
function selftest__nav_dijkstra(_M, _w, _h, _sx, _sy, _gx, _gy) {
    var _N = global.__nav;
    var _g = array_create(_w * _h, infinity);
    var _done = array_create(_w * _h, false);
    var _pq = ds_priority_create();
    _g[_sy * _w + _sx] = 0;
    ds_priority_add(_pq, _sy * _w + _sx, 0);
    var _res = -1;
    var _dx = global.__nav_dx, _dy = global.__nav_dy;
    while (ds_priority_size(_pq) > 0) {
        var _u = ds_priority_delete_min(_pq);
        if (_done[_u]) continue;
        _done[_u] = true;
        var _ux = _u mod _w, _uy = _u div _w;
        if (_ux == _gx && _uy == _gy) { _res = _g[_u]; break; }
        var _cu = map_cost_in(_M, _ux, _uy);
        for (var _k = 0; _k < 8; _k++) {
            var _vx = _ux + _dx[_k], _vy = _uy + _dy[_k];
            if (_vx < 0 || _vy < 0 || _vx >= _w || _vy >= _h) continue;
            var _cv = map_cost_in(_M, _vx, _vy);
            if (_cv >= MAP_COST_BLOCKED) continue;
            var _step = _cu + _cv;
            if (_k >= 4) {
                if (map_cost_in(_M, _ux + _dx[_k], _uy) >= MAP_COST_BLOCKED || map_cost_in(_M, _ux, _uy + _dy[_k]) >= MAP_COST_BLOCKED) continue;
                _step = _N.diag[_cu + _cv];
            }
            var _v = _vy * _w + _vx;
            if (_g[_u] + _step < _g[_v]) { _g[_v] = _g[_u] + _step; ds_priority_add(_pq, _v, _g[_v]); }
        }
    }
    ds_priority_destroy(_pq);
    return _res;
}

/// Random grid (seeded): 18 % cliff, 15 % mud, a few road lines.
function selftest__nav_random_cells(_r, _w, _h) {
    var _c = array_create(_w * _h, 0);
    for (var _i = 0; _i < _w * _h; _i++) {
        var _p = rng_real01(_r);
        _c[_i] = (_p < 0.18) ? 3 : ((_p < 0.33) ? 1 : 0);
    }
    for (var _l = 0; _l < 3; _l++) {
        var _ry = rng_int(_r, 0, _h - 1);
        for (var _x = 0; _x < _w; _x++) _c[_ry * _w + _x] = 2;
    }
    return _c;
}

function selftest__nav_free_tile(_r, _M, _w, _h) {
    for (var _t = 0; _t < 1000; _t++) {
        var _x = rng_int(_r, 0, _w - 1), _y = rng_int(_r, 0, _h - 1);
        if (map_cost_in(_M, _x, _y) < MAP_COST_BLOCKED) return [_x, _y];
    }
    return [0, 0];
}

/// Every raw tile passable and every diagonal step with both side tiles free.
function selftest__nav_check_raw(_M, _h, _msg) {
    var _n = nav_result_count(_h);
    for (var _i = 0; _i < _n; _i++) {
        var _x = floor(nav_result_x(_h, _i) / TILE), _y = floor(nav_result_y(_h, _i) / TILE);
        assert_true(map_cost_in(_M, _x, _y) < MAP_COST_BLOCKED, _msg + ": waypoint " + string(_i) + " (" + string(_x) + "," + string(_y) + ") is blocked");
        if (_i == 0) continue;
        var _px = floor(nav_result_x(_h, _i - 1) / TILE), _py = floor(nav_result_y(_h, _i - 1) / TILE);
        assert_true(max(abs(_x - _px), abs(_y - _py)) == 1, _msg + ": raw step " + string(_i) + " is not to a neighbour");
        if (_x != _px && _y != _py) {
            assert_true(map_cost_in(_M, _x, _py) < MAP_COST_BLOCKED && map_cost_in(_M, _px, _y) < MAP_COST_BLOCKED,
                _msg + ": diagonal step " + string(_i) + " cuts a corner");
        }
    }
}

// ------------------------------------------------------------------------------------- tests

function selftest_nav_optimal() {
    var _r = rng_stream_create("selftest_nav_opt", 13013);
    var _checked = 0;
    for (var _grid = 0; _grid < 20; _grid++) {
        var _M = selftest__nav_map(64, 64, selftest__nav_random_cells(_r, 64, 64));
        try {
            for (var _p = 0; _p < 4; _p++) {
                var _s = selftest__nav_free_tile(_r, _M, 64, 64), _g = selftest__nav_free_tile(_r, _M, 64, 64);
                var _ref = selftest__nav_dijkstra(_M, 64, 64, _s[0], _s[1], _g[0], _g[1]);
                var _h = nav_submit(_s[0], _s[1], _g[0], _g[1], { map: _M, raw: true, cache: false, allow_partial: false, max_nodes: 100000 });
                assert_true(_h >= 0, "submit");
                selftest__nav_wait(_h);
                var _tag = "grid " + string(_grid) + " pair " + string(_p) + " (" + string(_s) + "->" + string(_g) + ")";
                if (_ref < 0) {
                    assert_eq(nav_status(_h), NavStatus.FAILED, _tag + ": unreachable goal must fail");
                } else {
                    assert_eq(nav_status(_h), NavStatus.DONE, _tag + ": status");
                    assert_eq(nav_result_cost(_h), _ref, _tag + ": A* cost equals the reference Dijkstra");
                    selftest__nav_check_raw(_M, _h, _tag);
                    _checked += 1;
                }
                nav_release(_h);
            }
        } finally {
            map_destroy(_M);
        }
    }
    assert_true(_checked >= 40, "at least 40 reachable pairs compared (got " + string(_checked) + ")");
    return true;
}

function selftest_nav_no_squeeze() {
    // two cliffs touching at a corner: (10,10) and (11,11). A diagonal step between them is forbidden.
    var _c = selftest__nav_cells(32, 32, 0);
    for (var _y = 0; _y < 32; _y++) for (var _x = 0; _x < 32; _x++) if (_x + _y == 21 && _x != 10 && _x != 11) _c[_y * 32 + _x] = 3;  // anti-diagonal wall
    _c[10 * 32 + 10] = 3;
    _c[11 * 32 + 11] = 3;
    _c[11 * 32 + 10] = 0;       // the wall's only openings are corner-touching cells: (10,11) and (11,10) free
    _c[10 * 32 + 11] = 0;
    var _M = selftest__nav_map(32, 32, _c);
    try {
        var _h = nav_submit(5, 5, 20, 20, { map: _M, raw: true, cache: false, allow_partial: false });
        selftest__nav_wait(_h);
        if (nav_status(_h) == NavStatus.DONE) selftest__nav_check_raw(_M, _h, "squeeze");
        nav_release(_h);
        // collision: a circle aimed through the corner point between (10,10) and (11,11) never crosses it
        var _px = 11 * TILE - 6, _py = 11 * TILE + 6;     // inside free cell (10,11), next to the shared corner (176,176)
        for (var _i = 0; _i < 60; _i++) {
            var _R = nav_move(_M, _px, _py, 1.5, -1.5, 4);
            _px = _R.x; _py = _R.y;
        }
        assert_true(!(_px > 11 * TILE && _py < 11 * TILE), "circle squeezed between corner-touching solids to (" + string(_px) + "," + string(_py) + ")");
        assert_true(nav_circle_free(_M, _px, _py, 4), "circle ends free");
    } finally {
        map_destroy(_M);
    }
    return true;
}

function selftest_nav_door() {
    // corridor: wall at x = 16 with one gap at y = 8 (the "door")
    var _c = selftest__nav_cells(32, 32, 0);
    for (var _y = 0; _y < 32; _y++) _c[_y * 32 + 16] = 3;
    _c[8 * 32 + 16] = 0;
    var _M = selftest__nav_map(32, 32, _c);
    var _N = global.__nav;
    var _oldM = _N.ov_M;
    _N.ov_pin = true;
    nav__overlay_bind(_M, false);
    try {
        var _v0 = nav_obstacle_version();
        nav_obstacle_add("door:selftest:0", 16, 8);
        assert_true(nav_obstacle_version() > _v0, "version bumps on add");
        assert_true(nav_obstacle_blocked(16, 8), "door tile blocked");
        var _h = nav_submit(4, 8, 28, 8, { map: _M, cache: false, allow_partial: false });
        selftest__nav_wait(_h);
        assert_eq(nav_status(_h), NavStatus.FAILED, "closed door: no path");
        nav_release(_h);
        nav_obstacle_add("door:selftest:other", 16, 8);      // a second token on the same tile (refcount)
        nav_obstacle_remove("door:selftest:0");
        assert_true(nav_obstacle_blocked(16, 8), "still blocked while another token holds the tile");
        nav_obstacle_remove("door:selftest:other");
        assert_true(!nav_obstacle_blocked(16, 8), "free after the last token");
        var _h2 = nav_submit(4, 8, 28, 8, { map: _M, cache: false, allow_partial: false });
        selftest__nav_wait(_h2);
        assert_eq(nav_status(_h2), NavStatus.DONE, "open door: path");
        nav_release(_h2);
        // a cached path is stale once the overlay changes
        var _h3 = nav_submit(4, 8, 28, 8, { map: _M });
        selftest__nav_wait(_h3);
        nav_release(_h3);
        nav_obstacle_add("door:selftest:0", 16, 8);
        var _h4 = nav_submit(4, 8, 28, 8, { map: _M, allow_partial: false });
        assert_true(nav_result_info(_h4).cache == 0, "overlay change invalidates the cached path");
        selftest__nav_wait(_h4);
        assert_eq(nav_status(_h4), NavStatus.FAILED, "door closed again: no path");
        nav_release(_h4);
    } finally {
        nav_obstacle_remove("door:selftest:0");
        _N.ov_pin = false;
        nav__overlay_bind(_oldM, true);
        nav_cache_clear();
        map_destroy(_M);
    }
    return true;
}

function selftest_nav_budget() {
    var _r = rng_stream_create("selftest_nav_budget", 1301);
    var _M = selftest__nav_map(64, 64, selftest__nav_random_cells(_r, 64, 64));
    var _C = nav_cfg();
    var _hs = array_create(200, -1);
    // The scheduler runs every queued request in these frames. The live people of the Sim (walking trips and, since Step 51c,
    // the workers) have requests in the same queue; they would count against the test's 200. They are dropped first and search
    // again by themselves (a cancelled leg waits a moment and is submitted again).
    nav_cancel_owner(SIM_OWNER);
    try {
        for (var _i = 0; _i < 200; _i++) {
            var _s = selftest__nav_free_tile(_r, _M, 64, 64), _g = selftest__nav_free_tile(_r, _M, 64, 64);
            _hs[_i] = nav_submit(_s[0], _s[1], _g[0], _g[1], { map: _M, priority: _i mod 4, cache: false });
            assert_true(_hs[_i] >= 0, "submit " + string(_i));
        }
        var _frames = 0, _sum = 0, _worst = 0, _worst2 = 0;
        var _open = 200;
        while (_open > 0 && _frames < 20000) {
            var _us = nav_update_budget(_C.ms, _C.nodes);
            _frames += 1;
            _sum += _us;
            if (_us > _worst) { _worst2 = _worst; _worst = _us; } else if (_us > _worst2) _worst2 = _us;
            _open = 0;
            for (var _j = 0; _j < 200; _j++) if (!nav_finished(_hs[_j])) _open += 1;
        }
        assert_eq(_open, 0, "all 200 requests finished");
        var _avg = _sum / max(1, _frames) / 1000;
        log_info("selftest", "nav.budget_200: " + string(_frames) + " frames, avg " + string_format(_avg, 1, 3) + " ms, worst " + string_format(_worst / 1000, 1, 3)
            + " ms, 2nd worst " + string_format(_worst2 / 1000, 1, 3) + " ms");
        assert_true(_avg <= 1.0, "average frame " + string_format(_avg, 1, 3) + " ms ≤ 1.0");
        // Step 18 fix: one isolated spike in ~4,500 frames (garbage collector / OS, seen once at 3.2 ms with avg 0.95) is
        // tolerated; a second frame over the limit fails. The test limit is 2.5 ms (owner decision, Step 20: 1.745 ms seen
        // on the owner's PC); the runtime cap nav.ms_cap (1.5 ms) is unchanged.
        var _limit_ms = 2.5;
        assert_true(_worst2 <= _limit_ms * 1000, "2nd worst frame " + string_format(_worst2 / 1000, 1, 3) + " ms ≤ " + string(_limit_ms));
    } finally {
        for (var _k = 0; _k < 200; _k++) nav_release(_hs[_k]);
        map_destroy(_M);
    }
    return true;
}

function selftest_nav_cache() {
    var _c = selftest__nav_cells(64, 64, 0);
    for (var _y = 4; _y < 60; _y++) _c[_y * 64 + 30] = 3;      // a wall to walk around
    var _M = selftest__nav_map(64, 64, _c);
    try {
        nav_cache_clear();
        var _h = nav_submit(10, 30, 50, 30, { map: _M });
        selftest__nav_wait(_h);
        assert_eq(nav_status(_h), NavStatus.DONE, "first search");
        var _n0 = nav_result_count(_h);
        nav_release(_h);
        var _h2 = nav_submit(10, 30, 50, 30, { map: _M });
        assert_eq(nav_status(_h2), NavStatus.DONE, "cache hit finishes at submit");
        assert_eq(nav_result_info(_h2).cache, 1, "exact hit");
        assert_eq(nav_result_count(_h2), _n0, "same waypoints");
        nav_release(_h2);
        var _h3 = nav_submit(11, 31, 50, 30, { map: _M });
        assert_eq(nav_result_info(_h3).cache, 2, "start within 2 tiles: trimmed reuse");
        assert_eq(nav_result_x(_h3, 0), 11 * TILE + 8, "trimmed path starts at the new start");
        nav_release(_h3);
        // an edit in a chunk the path crosses invalidates it
        assert_true(map_set_terrain(_M, 30, 2, map_terrain_id("cliff"), true), "terrain edit");
        var _h4 = nav_submit(10, 30, 50, 30, { map: _M });
        assert_eq(nav_result_info(_h4).cache, 0, "stale after map_set_terrain");
        selftest__nav_wait(_h4);
        assert_eq(nav_status(_h4), NavStatus.DONE, "re-searched");
        nav_release(_h4);
    } finally {
        nav_cache_clear();
        map_destroy(_M);
    }
    return true;
}

function selftest_nav_partial() {
    var _c = selftest__nav_cells(48, 48, 0);
    for (var _i = 20; _i <= 28; _i++) { _c[20 * 48 + _i] = 3; _c[28 * 48 + _i] = 3; _c[_i * 48 + 20] = 3; _c[_i * 48 + 28] = 3; }
    _c[10 * 48 + 10] = 3;
    var _M = selftest__nav_map(48, 48, _c);
    try {
        var _h = nav_submit(4, 24, 24, 24, { map: _M, allow_partial: true });
        selftest__nav_wait(_h);
        assert_eq(nav_status(_h), NavStatus.PARTIAL, "enclosed goal: partial");
        var _n = nav_result_count(_h);
        assert_true(_n >= 1, "partial path has points");
        var _ex = floor(nav_result_x(_h, _n - 1) / TILE), _ey = floor(nav_result_y(_h, _n - 1) / TILE);
        assert_true(max(abs(_ex - 24), abs(_ey - 24)) <= 5, "partial ends next to the ring (" + string(_ex) + "," + string(_ey) + ")");
        nav_release(_h);
        var _h2 = nav_submit(4, 24, 24, 24, { map: _M, allow_partial: false });
        selftest__nav_wait(_h2);
        assert_eq(nav_status(_h2), NavStatus.FAILED, "no partial when not allowed");
        nav_release(_h2);
        var _h3 = nav_submit(4, 24, 10, 10, { map: _M });
        selftest__nav_wait(_h3);
        assert_eq(nav_status(_h3), NavStatus.FAILED, "solid goal fails");
        assert_eq(nav_result_info(_h3).nodes, 0, "solid goal fails before expanding nodes");
        nav_release(_h3);
        var _h4 = nav_submit(4, 24, 10, 10, { map: _M, near: true });
        selftest__nav_wait(_h4);
        assert_eq(nav_status(_h4), NavStatus.DONE, "near: a solid goal is reached next to it");
        nav_release(_h4);
    } finally {
        map_destroy(_M);
    }
    return true;
}

function selftest_nav_smoothing() {
    var _r = rng_stream_create("selftest_nav_smooth", 77);
    var _M = selftest__nav_map(64, 64, selftest__nav_random_cells(_r, 64, 64));
    var _V = {};
    nav__view_init(_V);
    try {
        var _ok = 0;
        for (var _p = 0; _p < 12; _p++) {
            var _s = selftest__nav_free_tile(_r, _M, 64, 64), _g = selftest__nav_free_tile(_r, _M, 64, 64);
            var _hr = nav_submit(_s[0], _s[1], _g[0], _g[1], { map: _M, raw: true, cache: false, allow_partial: false, radius: 6 });
            var _hs = nav_submit(_s[0], _s[1], _g[0], _g[1], { map: _M, cache: false, allow_partial: false, radius: 6 });
            selftest__nav_wait(_hr);
            selftest__nav_wait(_hs);
            if (nav_status(_hs) == NavStatus.DONE) {
                assert_eq(nav_status(_hr), NavStatus.DONE, "raw and smoothed agree on reachability");
                assert_true(nav_result_length(_hs) <= nav_result_length(_hr) + 0.01, "smoothed is not longer than raw");
                assert_true(nav_result_count(_hs) <= nav_result_count(_hr), "smoothed has no more waypoints");
                nav__view_setup(_V, _M, 0, 0, 64, 64, 0);
                var _n = nav_result_count(_hs);
                for (var _i = 1; _i < _n; _i++) {
                    assert_true(nav_los_view(_V, nav_result_x(_hs, _i - 1), nav_result_y(_hs, _i - 1), nav_result_x(_hs, _i), nav_result_y(_hs, _i), 6, 254),
                        "pair " + string(_p) + " segment " + string(_i) + " crosses a blocked tile");
                }
                _ok += 1;
            }
            nav_release(_hr);
            nav_release(_hs);
        }
        assert_true(_ok >= 6, "at least 6 smoothed paths checked");
    } finally {
        map_destroy(_M);
    }
    return true;
}

function selftest_nav_size_gap() {
    // wall at x = 20 with a 1-tile gap at y = 10 and a 5-tile gap at y = 40..44
    var _c = selftest__nav_cells(64, 64, 0);
    for (var _y = 0; _y < 64; _y++) _c[_y * 64 + 20] = 3;
    _c[10 * 64 + 20] = 0;
    for (var _g = 40; _g <= 44; _g++) _c[_g * 64 + 20] = 0;
    var _M = selftest__nav_map(64, 64, _c);
    try {
        var _h0 = nav_submit(10, 10, 30, 10, { map: _M, raw: true, cache: false, size_class: 0, allow_partial: false });
        var _h2 = nav_submit(10, 10, 30, 10, { map: _M, raw: true, cache: false, size_class: 2, allow_partial: false });
        selftest__nav_wait(_h0);
        selftest__nav_wait(_h2);
        assert_eq(nav_status(_h0), NavStatus.DONE, "class 0 path");
        assert_eq(nav_status(_h2), NavStatus.DONE, "class 2 path");
        assert_true(nav_result_count(_h0) <= 25, "class 0 uses the 1-tile gap (short path)");
        var _n = nav_result_count(_h2);
        for (var _i = 0; _i < _n; _i++) {
            var _x = floor(nav_result_x(_h2, _i) / TILE), _y = floor(nav_result_y(_h2, _i) / TILE);
            assert_true(!(_x == 20 && _y == 10), "class 2 path goes through the 1-tile gap");
            if (_x == 20) assert_true(_y == 42, "class 2 crosses the wall at the centre of the 5-tile gap (y " + string(_y) + ")");
        }
        nav_release(_h0);
        nav_release(_h2);
    } finally {
        map_destroy(_M);
    }
    return true;
}

function selftest_nav_field() {
    var _r = rng_stream_create("selftest_nav_field", 4242);
    var _cells = selftest__nav_random_cells(_r, 64, 64);
    _cells[32 * 64 + 32] = 0;
    var _M = selftest__nav_map(64, 64, _cells);
    var _fh = -1;
    try {
        _fh = nav_field_request(32, 32, { map: _M });
        assert_true(_fh >= 0, "field");
        for (var _f = 0; _f < 2000 && !nav_field_ready(_fh); _f++) nav_update_budget(50, 100000);
        assert_true(nav_field_ready(_fh), "field built");
        var _tested = 0;
        for (var _t = 0; _t < 400 && _tested < 100; _t++) {
            var _s = selftest__nav_free_tile(_r, _M, 64, 64);
            var _x = _s[0], _y = _s[1];
            var _d = nav_field_dist(_fh, _x, _y);
            if (_d == NAV_FIELD_UNREACHED) continue;
            _tested += 1;
            for (var _k = 0; _k < 4096; _k++) {
                var _dir = nav_field_dir(_fh, _x, _y);
                if (_dir == 8) break;
                assert_true(_dir >= 0, "descent stalls at (" + string(_x) + "," + string(_y) + ")");
                var _nx = _x + global.__nav_dx[_dir], _ny = _y + global.__nav_dy[_dir];
                assert_true(map_cost_in(_M, _nx, _ny) < MAP_COST_BLOCKED, "descent steps on a blocked tile");
                if (_dir >= 4) assert_true(map_cost_in(_M, _nx, _y) < MAP_COST_BLOCKED && map_cost_in(_M, _x, _ny) < MAP_COST_BLOCKED, "descent cuts a corner");
                var _nd = nav_field_dist(_fh, _nx, _ny);
                assert_true(_nd < _d, "distance strictly decreases");
                _x = _nx; _y = _ny; _d = _nd;
            }
            assert_true(_x == 32 && _y == 32, "descent reaches the goal");
        }
        assert_true(_tested >= 100, "100 starting points descended (got " + string(_tested) + ")");
    } finally {
        nav_field_release(_fh);
        nav_field_drop_map(_M);
        map_destroy(_M);
    }
    return true;
}

function selftest_nav_cross_map() {
    if (!world_loaded() || data_row("maps", "test_interior") == undefined || data_row("maps", "test_dungeon") == undefined) {
        log_info("selftest", "nav.cross_map: world not loaded - hop planning skipped (run with the world loaded)");
        return true;
    }
    var _hops = nav__route_hops("test_interior", "test_dungeon");
    assert_eq(array_length(_hops), 2, "test_interior -> overworld -> test_dungeon: 2 hops");
    assert_eq(_hops[0].map, "test_interior", "hop 0 on test_interior");
    assert_eq(_hops[0].to, "overworld", "hop 0 leads to the overworld");
    assert_eq(_hops[1].map, "overworld", "hop 1 on the overworld");
    assert_eq(_hops[1].to, "test_dungeon", "hop 1 leads to test_dungeon (a cave portal)");
    var _back = nav__route_hops("overworld", "test_interior");
    assert_eq(array_length(_back), 1, "overworld -> test_interior through the test_house door");
    assert_eq(_back[0].w, 1, "door portal is one tile");
    assert_eq(array_length(nav__route_hops("overworld", "no_such_map")), 0, "unknown map: no hops");
    // the leg on the first map targets the portal's centre tile
    var _r = { hops: _hops, hop_i: 0, gx: 5, gy: 5, near: false };
    var _g = nav__route_map_goal(_r);
    assert_eq(_g[0], _hops[0].x + (_hops[0].w div 2), "leg goal x = portal centre");
    assert_true(_g[2], "portal legs end near the portal");
    return true;
}

function selftest_nav_collision() {
    var _c = selftest__nav_cells(32, 32, 0);
    for (var _y = 0; _y < 32; _y++) _c[_y * 32 + 16] = 3;      // wall x = 16 (px 256..271)
    for (var _by = 20; _by < 28; _by++) for (var _bx = 2; _bx < 10; _bx++) _c[_by * 32 + _bx] = 3;   // 8×8 solid block
    var _M = selftest__nav_map(32, 32, _c);
    try {
        // straight into the wall: stops at its face (radius 6 -> x = 250)
        var _R = nav_move(_M, 200, 100, 80, 0, 6);
        assert_near(_R.x, 250, 0.01, "stops at the wall face");
        assert_true(_R.hit_x, "hit_x");
        // diagonal into the wall: slides along it (y keeps moving)
        _R = nav_move(_M, 248, 100, 10, 10, 6);
        assert_near(_R.y, 110, 0.01, "slides along y");
        assert_true(_R.x <= 250 + 0.001, "never inside the wall");
        // huge move: no tunnelling
        _R = nav_move(_M, 100, 100, 400, 0, 4);
        assert_true(_R.x <= 252 + 0.001, "no tunnelling through a 1-tile wall (x " + string(_R.x) + ")");
        // radius clamp
        _R = nav_move(_M, 200, 100, 80, 0, 100);
        assert_near(_R.x, 256 - 24, 0.01, "radius clamped to 24");
        // push-out from inside the wall
        _R = nav_move(_M, 258, 100, 0, 0, 6);
        assert_true(_R.pushed, "pushed");
        assert_true(nav_circle_free(_M, _R.x, _R.y, 6), "free after push-out");
        // deep inside a solid block (push-out cannot reach a free spot): moves freely instead of freezing
        // (the push-out shifts it first - one call can even end where it began - so only the escape is checked)
        var _dx = 6 * TILE + 8, _dy = 24 * TILE + 8;
        _R = nav_move(_M, _dx, _dy, 2, 0, 6);
        assert_true(_R.pushed, "deep: pushed");
        for (var _st = 0; _st < 200 && !nav_circle_free(_M, _R.x, _R.y, 6); _st++) {
            _dx = _R.x; _dy = _R.y;
            _R = nav_move(_M, _dx, _dy, 2, 0, 6);
        }
        assert_true(nav_circle_free(_M, _R.x, _R.y, 6), "deep: walking right gets the body out of the block (at " + string(_R.x) + "," + string(_R.y) + ")");
        // not resident / outside the map = solid
        assert_true(!nav_circle_free(_M, -5, 100, 6), "outside the map is solid");
    } finally {
        map_destroy(_M);
    }
    return true;
}

function selftest_nav_stuck() {
    var _ev = { n: 0, owner: "" };
    evt_on("nav_stuck", "selftest_nav", method(_ev, function(_p) { n += 1; owner = _p.owner; }));
    try {
        var _S = nav_stuck_create("selftest_walker");
        var _C = nav_cfg();
        var _frames = ceil(_C.stuck_s * 60);
        var _repaths = 0, _stuck = 0;
        for (var _w = 0; _w < _C.stuck_fails; _w++) {
            for (var _f = 0; _f < _frames; _f++) {
                var _r = nav_stuck_update(_S, 100 + _f * 0.01, 100, true);
                if (_r == 1) _repaths += 1;
                if (_r == 2) _stuck += 1;
            }
        }
        assert_eq(_repaths, _C.stuck_fails - 1, "repath on each window without progress");
        assert_eq(_stuck, 1, "stuck after nav.stuck_fails windows");
        assert_eq(_ev.n, 1, "nav_stuck emitted once");
        assert_eq(_ev.owner, "selftest_walker", "payload owner");
        // progress resets
        var _S2 = nav_stuck_create("selftest_walker2");
        for (var _g = 0; _g < _frames * 4; _g++) assert_eq(nav_stuck_update(_S2, 100 + _g * 2, 100, true), 0, "moving walker is never stuck");
    } finally {
        evt_off_owner("selftest_nav");
    }
    return true;
}

function selftest_nav_graph() {
    if (!world_loaded()) { log_info("selftest", "nav.graph: world not loaded - skipped"); return true; }
    assert_true(nav_graph_ready(), "chunk graph loads and verifies (" + global.__navr.g_why + ")");
    var _blk = data_get(world_meta(), "nav_graph", {});
    assert_eq(global.__navr.ncomp, data_get(_blk, "comps", -1), "component count matches world_meta");
    var _st = data_get(world_meta(), "start", { x: 1024, y: 1024 });
    var _c = nav_graph_comp_at(_st.x, _st.y);
    assert_true(_c >= 0, "the start tile has a component");
    return true;
}
