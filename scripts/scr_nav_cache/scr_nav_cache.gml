// scr_nav_cache (IDE folder Nav) — Step 13: the waypoint path pool (flat px arrays [x0, y0, x1, y1, …], grown on
// demand and reused, never freed per request) and the path cache: LRU of nav.cache_size entries keyed by (map,
// start tile, goal tile, size class, danger weight). An entry remembers the version of every chunk its raw path
// touched plus the dynamic-overlay version; any change = stale (dropped on lookup). A request whose start is within
// 2 tiles of a cached path's start (same goal / class / map) reuses it with the first waypoint replaced by the new
// start, when a thick line of sight joins the new start to the second waypoint. Docs: docs/systems/navigation.md.

#macro NAV_PATH_CAP     272         // pooled paths (request slots + contexts + routes)
#macro NAV_PATH_PTS     2048        // max waypoints per path (pushes beyond are dropped and counted)
#macro NAV_CACHE_PTS    256         // longer paths are not cached
#macro NAV_CACHE_CH     64          // chunks per cached path (more: not cached)
#macro NAV_TRIM_TILES   2           // start may move this far (Chebyshev, tiles) and still reuse a cached path

// =====================================================================================
// Path pool
// =====================================================================================

/// Pool + cache (called by nav_init).
/// @function nav_cache_init(size)
function nav_cache_init(_size) {
    var _P = {
        pts: array_create(NAV_PATH_CAP, undefined), n: array_create(NAV_PATH_CAP, 0), len: array_create(NAV_PATH_CAP, 0),
        used: array_create(NAV_PATH_CAP, false), free: array_create(NAV_PATH_CAP, 0), free_n: NAV_PATH_CAP,
        live: 0, overflow: 0, exhausted: 0,
        // cache entries (parallel arrays)
        cap: _size, e_key: array_create(max(1, _size), -1), e_M: array_create(max(1, _size), undefined),
        e_sx: array_create(max(1, _size), 0), e_sy: array_create(max(1, _size), 0), e_gx: array_create(max(1, _size), 0),
        e_gy: array_create(max(1, _size), 0), e_cls: array_create(max(1, _size), 0), e_dw: array_create(max(1, _size), 0),
        e_pts: array_create(max(1, _size), undefined), e_n: array_create(max(1, _size), 0), e_cost: array_create(max(1, _size), 0),
        e_ch: array_create(max(1, _size), undefined), e_chv: array_create(max(1, _size), undefined), e_chn: array_create(max(1, _size), 0),
        e_ov: array_create(max(1, _size), -1), e_use: array_create(max(1, _size), 0),
        index: ds_map_create(), count: 0, tick: 0,
        V: {}
    };
    dev_count_create(DevRes.DS);
    for (var _i = 0; _i < NAV_PATH_CAP; _i++) _P.free[_i] = NAV_PATH_CAP - 1 - _i;
    nav__view_init(_P.V);
    global.__navc = _P;
}

/// @function nav_cache_shutdown()
function nav_cache_shutdown() {
    if (!variable_global_exists("__navc") || global.__navc == undefined) return;
    ds_map_destroy(global.__navc.index);
    dev_count_destroy(DevRes.DS);
    global.__navc = undefined;
}

/// @function nav_path_alloc()
/// @description A pooled empty path (count 0). Free with nav_path_free.
/// @returns {Real} Path index, or -1 when the pool is exhausted
function nav_path_alloc() {
    var _P = global.__navc;
    if (_P.free_n <= 0) { _P.exhausted += 1; return -1; }
    _P.free_n -= 1;
    var _pi = _P.free[_P.free_n];
    if (_P.pts[_pi] == undefined) _P.pts[_pi] = array_create(64, 0);
    _P.n[_pi] = 0;
    _P.len[_pi] = 0;
    _P.used[_pi] = true;
    _P.live += 1;
    return _pi;
}

/// @function nav_path_free(pi)
function nav_path_free(_pi) {
    var _P = global.__navc;
    if (_pi < 0 || _pi >= NAV_PATH_CAP || !_P.used[_pi]) return;
    _P.used[_pi] = false;
    _P.n[_pi] = 0;
    _P.free[_P.free_n] = _pi;
    _P.free_n += 1;
    _P.live -= 1;
}

/// @function nav_path_push(pi, x, y)
/// @description Appends a waypoint (px). Grows the array (doubling, kept for reuse) up to NAV_PATH_PTS points.
function nav_path_push(_pi, _x, _y) {
    var _P = global.__navc;
    var _n = _P.n[_pi];
    if (_n >= NAV_PATH_PTS) { _P.overflow += 1; return; }
    var _a = _P.pts[_pi];
    if (_n * 2 + 2 > array_length(_a)) {
        array_resize(_a, min(NAV_PATH_PTS * 2, array_length(_a) * 2));
    }
    _a[@ _n * 2] = _x;
    _a[@ _n * 2 + 1] = _y;
    if (_n > 0) _P.len[_pi] += point_distance(_a[_n * 2 - 2], _a[_n * 2 - 1], _x, _y);
    _P.n[_pi] = _n + 1;
}

/// @function nav_path_n(pi)
/// @returns {Real} Waypoints
function nav_path_n(_pi) {
    return (_pi < 0) ? 0 : global.__navc.n[_pi];
}

/// @function nav_path_pts(pi)
/// @returns {Array} Flat px array (shared; first n × 2 entries valid)
function nav_path_pts(_pi) {
    return global.__navc.pts[_pi];
}

/// @function nav_path_len(pi)
/// @returns {Real} Polyline length in px
function nav_path_len(_pi) {
    return (_pi < 0) ? 0 : global.__navc.len[_pi];
}

/// @function nav_path_live()
/// @returns {Real} Paths in use (leak check: 0 when every request was released)
function nav_path_live() {
    return global.__navc.live;
}

// =====================================================================================
// Cache
// =====================================================================================

/// Numeric key ≤ 49 bits: x/y 11 bits each, class 2 bits, map index 3 bits (verified on every hit).
function nav__cache_key(_ix, _sx, _sy, _gx, _gy, _cls) {
    return ((((((((_ix & 7) * 4 + (_cls & 3)) * 2048 + (_sx & 2047)) * 2048) + (_sy & 2047)) * 2048 + (_gx & 2047)) * 2048) + (_gy & 2047));
}

/// Entry still describes the map: every recorded chunk version unchanged, overlay unchanged.
function nav__cache_valid(_P, _e) {
    var _M = _P.e_M[_e];
    if (_M == undefined || !_M.alive) return false;
    if (_M == global.__nav.ov_M && _P.e_ov[_e] != global.__nav.ov_ver) return false;      // overlay changed / bound since
    var _ch = _P.e_ch[_e], _cv = _P.e_chv[_e];
    var _cw = _M.cw;
    for (var _i = 0; _i < _P.e_chn[_e]; _i++) {
        var _ci = _ch[_i];
        if (map_chunk_version(_M, _ci mod _cw, _ci div _cw) != _cv[_i]) return false;
    }
    return true;
}

function nav__cache_drop(_P, _e) {
    if (_P.e_key[_e] < 0) return;
    if (ds_map_exists(_P.index, _P.e_key[_e]) && _P.index[? _P.e_key[_e]] == _e) ds_map_delete(_P.index, _P.e_key[_e]);
    _P.e_key[_e] = -1;
    _P.e_M[_e] = undefined;
    _P.count -= 1;
}

/// Lookup at submit (request slot s, fields already set). 0 = miss (queue it), 1 = exact hit, 2 = trimmed reuse;
/// a hit finishes the request (DONE, path copied from the entry).
/// @function nav_cache_lookup(s)
/// @returns {Real} 0 miss, 1 exact hit, 2 trimmed reuse
function nav_cache_lookup(_s) {
    var _P = global.__navc;
    var _N = global.__nav;
    if (_P.cap <= 0 || _P.count == 0) { _N.st.cache_misses += 1; return 0; }
    var _M = _N.r_M[_s];
    var _sx = _N.r_sx[_s], _sy = _N.r_sy[_s], _gx = _N.r_gx[_s], _gy = _N.r_gy[_s], _cls = _N.r_cls[_s], _dw = _N.r_dw[_s];
    var _key = nav__cache_key(nav__map_index(_M), _sx, _sy, _gx, _gy, _cls);
    var _e = _P.index[? _key];
    if (_e != undefined) {
        if (_P.e_M[_e] == _M && _P.e_sx[_e] == _sx && _P.e_sy[_e] == _sy && _P.e_gx[_e] == _gx && _P.e_gy[_e] == _gy
            && _P.e_cls[_e] == _cls && _P.e_dw[_e] == _dw && _P.e_n[_e] > 0) {
            if (nav__cache_valid(_P, _e)) return nav__cache_serve(_P, _N, _s, _e, false);
            _N.st.cache_stale += 1;
            nav__cache_drop(_P, _e);
        }
    }
    // trimmed reuse: same map / goal / class / danger weight, cached start within NAV_TRIM_TILES of ours
    var _best = -1, _bd = NAV_TRIM_TILES + 1;
    for (var _i = 0; _i < _P.cap; _i++) {
        if (_P.e_key[_i] < 0 || _P.e_M[_i] != _M || _P.e_gx[_i] != _gx || _P.e_gy[_i] != _gy || _P.e_cls[_i] != _cls || _P.e_dw[_i] != _dw) continue;
        var _d = max(abs(_P.e_sx[_i] - _sx), abs(_P.e_sy[_i] - _sy));
        if (_d < _bd && _P.e_n[_i] >= 2) { _bd = _d; _best = _i; }
    }
    if (_best >= 0) {
        if (!nav__cache_valid(_P, _best)) {
            _N.st.cache_stale += 1;
            nav__cache_drop(_P, _best);
        } else if (nav__cache_trim_ok(_P, _N, _s, _best)) {
            return nav__cache_serve(_P, _N, _s, _best, true);
        }
    }
    _N.st.cache_misses += 1;
    return 0;
}

/// New start (tile centre) sees the entry's second waypoint with a thick line of sight on passable ground.
function nav__cache_trim_ok(_P, _N, _s, _e) {
    var _M = _N.r_M[_s];
    var _ax = _N.r_sx[_s] * TILE + 8, _ay = _N.r_sy[_s] * TILE + 8;
    var _a = _P.e_pts[_e];
    var _bx = _a[2], _by = _a[3];
    var _tx0 = min(_N.r_sx[_s], floor(_bx / TILE)) - 2, _ty0 = min(_N.r_sy[_s], floor(_by / TILE)) - 2;
    var _tx1 = max(_N.r_sx[_s], floor(_bx / TILE)) + 2, _ty1 = max(_N.r_sy[_s], floor(_by / TILE)) + 2;
    _tx0 = max(0, _tx0); _ty0 = max(0, _ty0); _tx1 = min(_M.w - 1, _tx1); _ty1 = min(_M.h - 1, _ty1);
    if (_tx1 - _tx0 + 1 > NAV_WIN_MAX || _ty1 - _ty0 + 1 > NAV_WIN_MAX) return false;
    var _V = _P.V;
    nav__view_setup(_V, _M, _tx0, _ty0, _tx1 - _tx0 + 1, _ty1 - _ty0 + 1, _N.r_cls[_s]);
    var _ok = nav_los_view(_V, _ax, _ay, _bx, _by, _N.r_rad[_s], MAP_COST_BLOCKED - 1);
    _V.M = undefined;
    return _ok;
}

/// Copies the entry into a new pooled path and finishes the request.
function nav__cache_serve(_P, _N, _s, _e, _trim) {
    var _pi = nav_path_alloc();
    if (_pi < 0) { _N.st.cache_misses += 1; return 0; }
    var _a = _P.e_pts[_e];
    var _n = _P.e_n[_e];
    if (_trim) nav_path_push(_pi, _N.r_sx[_s] * TILE + 8, _N.r_sy[_s] * TILE + 8);
    else nav_path_push(_pi, _a[0], _a[1]);
    for (var _i = 1; _i < _n; _i++) nav_path_push(_pi, _a[_i * 2], _a[_i * 2 + 1]);
    _P.tick += 1;
    _P.e_use[_e] = _P.tick;
    _N.r_path[_s] = _pi;
    _N.r_cost[_s] = _P.e_cost[_e];
    _N.r_hit[_s] = _trim ? 2 : 1;
    if (_trim) _N.st.cache_trims += 1; else _N.st.cache_hits += 1;
    nav__req_finish(_N, _s, NavStatus.DONE, _trim ? "cache (trimmed)" : "cache");
    return _trim ? 2 : 1;
}

/// After a successful search (request s, context C): stores a copy (LRU eviction).
/// @function nav_cache_insert(s, C)
function nav_cache_insert(_s, _C) {
    var _P = global.__navc;
    var _N = global.__nav;
    if (_P.cap <= 0 || _N.r_status[_s] == NavStatus.PARTIAL || _C.result != NavStatus.DONE) return;
    var _pi = _N.r_path[_s];
    var _n = nav_path_n(_pi);
    if (_n < 1 || _n > NAV_CACHE_PTS || _C.ch_n <= 0 || _C.ch_n > NAV_CACHE_CH) return;
    var _M = _N.r_M[_s];
    var _key = nav__cache_key(nav__map_index(_M), _N.r_sx[_s], _N.r_sy[_s], _N.r_gx[_s], _N.r_gy[_s], _N.r_cls[_s]);
    var _e = _P.index[? _key];
    if (_e == undefined) {
        _e = -1;
        var _old = infinity;
        for (var _i = 0; _i < _P.cap; _i++) {
            if (_P.e_key[_i] < 0) { _e = _i; break; }
            if (_P.e_use[_i] < _old) { _old = _P.e_use[_i]; _e = _i; }
        }
        if (_P.e_key[_e] >= 0) { nav__cache_drop(_P, _e); _N.st.cache_evict += 1; }
        _P.count += 1;
    }
    if (_P.e_pts[_e] == undefined) {
        _P.e_pts[_e] = array_create(NAV_CACHE_PTS * 2, 0);
        _P.e_ch[_e] = array_create(NAV_CACHE_CH, 0);
        _P.e_chv[_e] = array_create(NAV_CACHE_CH, 0);
    }
    _P.e_key[_e] = _key;
    ds_map_set(_P.index, _key, _e);
    _P.e_M[_e] = _M;
    _P.e_sx[_e] = _N.r_sx[_s]; _P.e_sy[_e] = _N.r_sy[_s];
    _P.e_gx[_e] = _N.r_gx[_s]; _P.e_gy[_e] = _N.r_gy[_s];
    _P.e_cls[_e] = _N.r_cls[_s];
    _P.e_dw[_e] = _N.r_dw[_s];
    _P.e_cost[_e] = _N.r_cost[_s];
    var _src = nav_path_pts(_pi), _dst = _P.e_pts[_e];
    array_copy(_dst, 0, _src, 0, _n * 2);
    _P.e_n[_e] = _n;
    var _ch = _P.e_ch[_e], _cv = _P.e_chv[_e];
    for (var _j = 0; _j < _C.ch_n; _j++) {
        var _ci = _C.ch_ci[_j];
        _ch[_j] = _ci;
        _cv[_j] = map_chunk_version(_M, _ci mod _M.cw, _ci div _M.cw);
    }
    _P.e_chn[_e] = _C.ch_n;
    _P.e_ov[_e] = _C.ov_ver;
    _P.tick += 1;
    _P.e_use[_e] = _P.tick;
    _N.st.cache_inserts += 1;
}

/// @function nav_cache_clear()
/// @description Drops every cached path (console `nav cache clear`, load).
function nav_cache_clear() {
    var _P = global.__navc;
    if (_P == undefined) return;
    for (var _i = 0; _i < _P.cap; _i++) { _P.e_key[_i] = -1; _P.e_M[_i] = undefined; }
    ds_map_clear(_P.index);
    _P.count = 0;
}

/// @function nav_cache_count()
/// @returns {Real} Cached paths (stale ones included until looked up)
function nav_cache_count() {
    return global.__navc.count;
}

/// @function nav_cache_info()
/// @description Allocates (console): {count, cap, paths_live, paths_free, overflow, exhausted}
/// @returns {Struct}
function nav_cache_info() {
    var _P = global.__navc;
    return { count: _P.count, cap: _P.cap, paths_live: _P.live, paths_free: _P.free_n, overflow: _P.overflow, exhausted: _P.exhausted };
}
