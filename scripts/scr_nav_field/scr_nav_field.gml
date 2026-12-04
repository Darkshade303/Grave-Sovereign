// scr_nav_field (IDE folder Nav) — Step 13: flow fields for many actors sharing one goal (a legion following the
// necromancer, a mob rushing a gate). A field is a budgeted Dijkstra from the goal over a nav.field_window² window
// (default 96²) centred on it; distances are stored as u16 (A* units / 4, 65535 = unreached). Pool of nav.field_pool
// fields (default 4), shared by goal + map + size class with reference counts; an unreferenced field expires after
// nav.field_expire_s without queries. Each field is double-buffered: it rebuilds when its chunks / the overlay change
// and followers keep descending the old distances until the new ones are complete. Docs: docs/systems/navigation.md.

#macro NAV_FIELD_FREE       0
#macro NAV_FIELD_BUILDING   1
#macro NAV_FIELD_READY      2
#macro NAV_FIELD_FAILED     3
#macro NAV_FIELD_UNREACHED  65535
#macro NAV_FIELD_SCALE      4           // u16 distance = A* cost div 4
#macro NAV_FIELD_SIG_EVERY  15          // frames between version polls of a ready field

/// Pool (called by nav_init). w = window side (tiles).
/// @function nav_field_init(pool, w)
function nav_field_init(_pool, _w) {
    var _F = { f: array_create(_pool, undefined), n: _pool, w: _w, nodes: _w * _w, builds: 0, rebuilds: 0, us: 0 };
    for (var _i = 0; _i < _pool; _i++) {
        var _bytes = _w * _w * 2;
        var _a = buffer_create(_bytes, buffer_fixed, 1);
        var _b = buffer_create(_bytes, buffer_fixed, 1);
        dev_count_create(DevRes.BUFFER, _bytes);
        dev_count_create(DevRes.BUFFER, _bytes);
        var _f = {
            index: _i, state: NAV_FIELD_FREE, gen: 0, refs: 0, owner: "", pri: 2,
            gx: 0, gy: 0, cls: 0, front: _a, back: _b, has_front: false,
            fx0: 0, fy0: 0, fw: 0, fh: 0,                       // window of the front buffer
            g: array_create(_w * _w, 0), gs: array_create(_w * _w, 0), cl: array_create(_w * _w, 0), stamp: 0,
            hn: array_create(_w * _w * 4, 0), hk: array_create(_w * _w * 4, 0), hsize: 0,
            last_q: 0, sig: -1, done_n: 0, built_frame: 0, restarts: 0
        };
        nav__view_init(_f);
        _F.f[_i] = _f;
    }
    global.__navf = _F;
}

/// @function nav_field_shutdown()
function nav_field_shutdown() {
    if (!variable_global_exists("__navf") || global.__navf == undefined) return;
    var _F = global.__navf;
    for (var _i = 0; _i < _F.n; _i++) {
        var _f = _F.f[_i];
        var _bytes = _F.w * _F.w * 2;
        if (buffer_exists(_f.front)) { buffer_delete(_f.front); dev_count_destroy(DevRes.BUFFER, _bytes); }
        if (buffer_exists(_f.back)) { buffer_delete(_f.back); dev_count_destroy(DevRes.BUFFER, _bytes); }
    }
    global.__navf = undefined;
}

/// Field of a live handle, or undefined.
function nav__field_of(_fh) {
    if (!is_numeric(_fh) || _fh < 0) return undefined;
    var _F = global.__navf;
    var _i = _fh & 255;
    if (_i >= _F.n) return undefined;
    var _f = _F.f[_i];
    if (_f.state == NAV_FIELD_FREE || _f.gen != (_fh >> 8)) return undefined;
    return _f;
}

/// @function nav_field_request(gx, gy, [opts])
/// @description A flow field towards goal tile (gx, gy). opts: map (default active), size_class (0-2), priority
///              (0-3, default 2), owner (string). An existing field with the same map / goal / class is shared (its
///              reference count grows). The build runs inside the nav budget; poll nav_field_ready.
///              Release with nav_field_release (the field stays cached until it expires).
/// @returns {Real} Field handle, or -1 (no map / goal outside the map / every field referenced)
function nav_field_request(_gx, _gy, _opts = undefined) {
    var _F = global.__navf;
    var _N = global.__nav;
    var _o = is_struct(_opts) ? _opts : {};
    var _M = _o[$ "map"] ?? map_active();
    if (_M == undefined || !_M.alive) return -1;
    _gx = floor(_gx); _gy = floor(_gy);
    if (_gx < 0 || _gy < 0 || _gx >= _M.w || _gy >= _M.h) return -1;
    var _cls = clamp(floor(_o[$ "size_class"] ?? 0), 0, 2);
    var _pick = -1, _old = infinity;
    for (var _i = 0; _i < _F.n; _i++) {
        var _f = _F.f[_i];
        if (_f.state != NAV_FIELD_FREE && _f.M == _M && _f.gx == _gx && _f.gy == _gy && _f.cls == _cls) {
            _f.refs += 1;
            _f.last_q = _N.frame;
            _f.pri = min(_f.pri, clamp(floor(_o[$ "priority"] ?? 2), 0, NAV_PRIOS - 1));
            return _i | (_f.gen << 8);
        }
        if (_f.state == NAV_FIELD_FREE) { if (_old > -1) { _old = -1; _pick = _i; } }
        else if (_f.refs <= 0 && _f.last_q < _old) { _old = _f.last_q; _pick = _i; }
    }
    if (_pick < 0) {
        log_once("nav_field_full", LogLevel.WARN, "nav", "all " + string(_F.n) + " flow fields are referenced - request refused (raise nav.field_pool or release fields)");
        return -1;
    }
    var _f2 = _F.f[_pick];
    _f2.gen = (_f2.gen + 1) & 0xFFFFFF;
    _f2.M = _M;
    _f2.gx = _gx; _f2.gy = _gy; _f2.cls = _cls;
    _f2.refs = 1;
    _f2.owner = string(_o[$ "owner"] ?? "");
    _f2.pri = clamp(floor(_o[$ "priority"] ?? 2), 0, NAV_PRIOS - 1);
    _f2.has_front = false;
    _f2.last_q = _N.frame;
    _f2.restarts = 0;
    nav__field_start(_f2);
    _F.builds += 1;
    return _pick | (_f2.gen << 8);
}

/// @function nav_field_release(handle)
/// @description Drops one reference (the field stays cached for reuse until it expires).
function nav_field_release(_fh) {
    var _f = nav__field_of(_fh);
    if (_f != undefined) _f.refs = max(0, _f.refs - 1);
}

/// @function nav_field_ready(handle)
/// @returns {Bool} Distances are available (the first build finished; rebuilds keep the old ones readable)
function nav_field_ready(_fh) {
    var _f = nav__field_of(_fh);
    return _f != undefined && _f.has_front;
}

/// @function nav_field_failed(handle)
/// @returns {Bool} The goal is blocked / not loaded (the field will never be ready until something changes)
function nav_field_failed(_fh) {
    var _f = nav__field_of(_fh);
    return _f == undefined || _f.state == NAV_FIELD_FAILED;
}

/// @function nav_field_dist(handle, x, y)
/// @returns {Real} Distance of tile (x, y) to the goal in A* units / 4 (65535 = unreached / outside / not ready)
function nav_field_dist(_fh, _x, _y) {
    var _f = nav__field_of(_fh);
    if (_f == undefined || !_f.has_front) return NAV_FIELD_UNREACHED;
    _f.last_q = global.__nav.frame;
    return nav__field_d(_f, _x, _y);
}

function nav__field_d(_f, _x, _y) {
    var _lx = _x - _f.fx0, _ly = _y - _f.fy0;
    if (_lx < 0 || _ly < 0 || _lx >= _f.fw || _ly >= _f.fh) return NAV_FIELD_UNREACHED;
    return buffer_peek(_f.front, (_ly * _f.fw + _lx) * 2, buffer_u16);
}

/// @function nav_field_dir(handle, x, y)
/// @description Steepest descent from tile (x, y): 0..7 = neighbour index (order N E S W NE SE SW NW, offsets in
///              global.__nav_dx / __nav_dy), 8 = at the goal, -1 = unknown (outside the field, unreached, not ready).
///              Diagonals only when both side tiles are reached (no corner cutting). No allocation.
/// @returns {Real}
function nav_field_dir(_fh, _x, _y) {
    var _f = nav__field_of(_fh);
    if (_f == undefined || !_f.has_front) return -1;
    _f.last_q = global.__nav.frame;
    var _d0 = nav__field_d(_f, _x, _y);
    if (_d0 == 0) return 8;
    if (_d0 == NAV_FIELD_UNREACHED) return -1;
    var _dx = global.__nav_dx, _dy = global.__nav_dy;
    var _best = -1, _bd = _d0;
    for (var _k = 0; _k < 8; _k++) {
        var _nx = _x + _dx[_k], _ny = _y + _dy[_k];
        var _d = nav__field_d(_f, _nx, _ny);
        if (_d >= _bd) continue;
        if (_k >= 4 && (nav__field_d(_f, _x + _dx[_k], _y) == NAV_FIELD_UNREACHED || nav__field_d(_f, _x, _y + _dy[_k]) == NAV_FIELD_UNREACHED)) continue;
        _bd = _d;
        _best = _k;
    }
    return _best;
}

/// @function nav_field_count()
/// @returns {Real} Fields in use (building, ready or failed)
function nav_field_count() {
    var _F = global.__navf;
    var _n = 0;
    for (var _i = 0; _i < _F.n; _i++) if (_F.f[_i].state != NAV_FIELD_FREE) _n += 1;
    return _n;
}

/// @function nav_field_info(handle)
/// @description Allocates (console): {state, goal_x, goal_y, cls, refs, x0, y0, w, h, reached, ready}
/// @returns {Struct|Undefined}
function nav_field_info(_fh) {
    var _f = nav__field_of(_fh);
    if (_f == undefined) return undefined;
    return { state: _f.state, goal_x: _f.gx, goal_y: _f.gy, cls: _f.cls, refs: _f.refs, x0: _f.fx0, y0: _f.fy0, w: _f.fw, h: _f.fh, reached: _f.done_n, ready: _f.has_front };
}

/// (Re)starts the build of field f into its back buffer.
function nav__field_start(_f) {
    var _F = global.__navf;
    var _M = _f.M;
    var _w = min(_F.w, _M.w), _h = min(_F.w, _M.h);
    var _x0 = clamp(_f.gx - (_w div 2), 0, _M.w - _w);
    var _y0 = clamp(_f.gy - (_h div 2), 0, _M.h - _h);
    nav__view_setup(_f, _M, _x0, _y0, _w, _h, _f.cls);
    _f.sig = nav__view_sig(_f);
    _f.state = NAV_FIELD_BUILDING;
    _f.stamp += 2;
    _f.hsize = 0;
    _f.done_n = 0;
    buffer_fill(_f.back, 0, buffer_u16, NAV_FIELD_UNREACHED, _F.w * _F.w * 2);
    if (map_chunk_buffer(_M, _f.gx >> 5, _f.gy >> 5) == -1) { _f.state = NAV_FIELD_FAILED; return; }
    // seed: the goal, or its free neighbours when the goal itself is blocked (a door, a structure)
    if (nav__vcost(_f, _f.gx, _f.gy) < 255) {
        nav__field_push(_f, (_f.gy - _y0) * _w + (_f.gx - _x0), 0);
    } else {
        for (var _k = 0; _k < 8; _k++) {
            var _nx = _f.gx + global.__nav_dx[_k], _ny = _f.gy + global.__nav_dy[_k];
            if (nav__vcost(_f, _nx, _ny) < 255) nav__field_push(_f, (_ny - _y0) * _w + (_nx - _x0), 0);
        }
        if (_f.hsize == 0) _f.state = NAV_FIELD_FAILED;
    }
}

/// Lazy-deletion heap push (node i, distance g) if it improves.
function nav__field_push(_f, _i, _g) {
    if (_f.gs[_i] == _f.stamp && _f.g[_i] <= _g) return;
    if (_f.hsize >= array_length(_f.hn)) return;
    _f.gs[_i] = _f.stamp;
    _f.g[_i] = _g;
    var _hn = _f.hn, _hk = _f.hk;
    var _p = _f.hsize;
    _f.hsize += 1;
    while (_p > 0) {
        var _q = (_p - 1) >> 1;
        if (_hk[_q] <= _g) break;
        _hn[_p] = _hn[_q];
        _hk[_p] = _hk[_q];
        _p = _q;
    }
    _hn[_p] = _i;
    _hk[_p] = _g;
}

function nav__field_pop(_f) {
    var _hn = _f.hn, _hk = _f.hk;
    var _top = _hn[0];
    var _n = _f.hsize - 1;
    _f.hsize = _n;
    if (_n <= 0) return _top;
    var _v = _hn[_n], _key = _hk[_n];
    var _i = 0;
    while (true) {
        var _l = _i * 2 + 1;
        if (_l >= _n) break;
        var _r = _l + 1;
        var _c = (_r < _n && _hk[_r] < _hk[_l]) ? _r : _l;
        if (_hk[_c] >= _key) break;
        _hn[_i] = _hn[_c];
        _hk[_i] = _hk[_c];
        _i = _c;
    }
    _hn[_i] = _v;
    _hk[_i] = _key;
    return _top;
}

/// Scheduler: adds a FIELD job per building field.
/// @function nav_field_collect(jk, jr, jp, jn)
/// @returns {Real} New job count
function nav_field_collect(_jk, _jr, _jp, _jn) {
    var _F = global.__navf;
    for (var _i = 0; _i < _F.n && _jn < array_length(_jk); _i++) {
        var _f = _F.f[_i];
        if (_f.state != NAV_FIELD_BUILDING) continue;
        _jk[@ _jn] = NavJob.FIELD; _jr[@ _jn] = _i; _jp[@ _jn] = _f.pri;
        _jn += 1;
    }
    return _jn;
}

/// @returns {Bool} Field i is building (scheduler)
/// @function nav_field_building(i)
function nav_field_building(_i) {
    return global.__navf.f[_i].state == NAV_FIELD_BUILDING;
}

/// One slice of field i's Dijkstra (≤ units pops, time checked every 32). Returns units used.
/// @function nav_field_step(i, units, deadline)
/// @returns {Real} Budget units used
function nav_field_step(_i, _units, _deadline) {
    var _F = global.__navf;
    var _N = global.__nav;
    var _f = _F.f[_i];
    var _t0 = get_timer();
    if (!nav__view_check(_f)) {
        _f.restarts += 1;
        if (_f.restarts > 8) { _f.state = NAV_FIELD_FAILED; return 1; }
        nav__field_start(_f);
        if (_f.state != NAV_FIELD_BUILDING) return 1;
    }
    var _w = _f.ww;
    var _x0 = _f.wx0, _y0 = _f.wy0;
    var _dg = _N.diag;
    var _cs = _f.stamp + 1;
    var _n = 0;
    while (_f.hsize > 0) {
        if (_n >= _units) break;
        if ((_n & NAV_TIME_CHECK) == NAV_TIME_CHECK && get_timer() >= _deadline) break;
        var _key = _f.hk[0];
        var _u = nav__field_pop(_f);
        _n += 1;
        if (_f.cl[_u] == _cs || _f.g[_u] < _key) continue;          // stale heap entry
        _f.cl[_u] = _cs;
        _f.done_n += 1;
        buffer_poke(_f.back, _u * 2, buffer_u16, min(NAV_FIELD_UNREACHED - 1, _key div NAV_FIELD_SCALE));
        var _ux = (_u mod _w) + _x0, _uy = (_u div _w) + _y0;
        var _cu = nav__vcost(_f, _ux, _uy);
        var _cn = nav__vcost(_f, _ux, _uy - 1);
        var _ce = nav__vcost(_f, _ux + 1, _uy);
        var _cs2 = nav__vcost(_f, _ux, _uy + 1);
        var _cw = nav__vcost(_f, _ux - 1, _uy);
        // undirected costs (same as A*): orth = ca + cb, diagonal from the table; no corner cutting
        if (_cn < 255) nav__field_relax(_f, _u - _w, _key + _cu + _cn, _cs);
        if (_ce < 255) nav__field_relax(_f, _u + 1, _key + _cu + _ce, _cs);
        if (_cs2 < 255) nav__field_relax(_f, _u + _w, _key + _cu + _cs2, _cs);
        if (_cw < 255) nav__field_relax(_f, _u - 1, _key + _cu + _cw, _cs);
        if (_cn < 255 && _ce < 255) { var _c1 = nav__vcost(_f, _ux + 1, _uy - 1); if (_c1 < 255) nav__field_relax(_f, _u - _w + 1, _key + _dg[_cu + _c1], _cs); }
        if (_cs2 < 255 && _ce < 255) { var _c2 = nav__vcost(_f, _ux + 1, _uy + 1); if (_c2 < 255) nav__field_relax(_f, _u + _w + 1, _key + _dg[_cu + _c2], _cs); }
        if (_cs2 < 255 && _cw < 255) { var _c3 = nav__vcost(_f, _ux - 1, _uy + 1); if (_c3 < 255) nav__field_relax(_f, _u + _w - 1, _key + _dg[_cu + _c3], _cs); }
        if (_cn < 255 && _cw < 255) { var _c4 = nav__vcost(_f, _ux - 1, _uy - 1); if (_c4 < 255) nav__field_relax(_f, _u - _w - 1, _key + _dg[_cu + _c4], _cs); }
    }
    if (_f.hsize == 0) {
        // complete: swap buffers (followers switch to the new distances now)
        var _t = _f.front;
        _f.front = _f.back;
        _f.back = _t;
        _f.fx0 = _x0; _f.fy0 = _y0; _f.fw = _w; _f.fh = _f.wh;
        _f.has_front = true;
        _f.state = NAV_FIELD_READY;
        _f.built_frame = _N.frame;
        _f.restarts = 0;
    }
    _F.us += get_timer() - _t0;
    return max(1, _n);
}

function nav__field_relax(_f, _v, _g, _cs) {
    if (_f.cl[_v] == _cs) return;
    nav__field_push(_f, _v, _g);
}

/// Per frame: expiry of unreferenced fields, version polling of ready ones (rebuild on change).
/// @function nav_field_tick()
function nav_field_tick() {
    var _F = global.__navf;
    var _N = global.__nav;
    var _exp = _N.cfg.field_expire_s * 60;
    for (var _i = 0; _i < _F.n; _i++) {
        var _f = _F.f[_i];
        if (_f.state == NAV_FIELD_FREE) continue;
        if (_f.M == undefined || !_f.M.alive) { nav__field_free(_f); continue; }
        if (_f.refs <= 0 && _N.frame - _f.last_q > _exp) { nav__field_free(_f); continue; }
        if (_f.state == NAV_FIELD_BUILDING) continue;
        if (((_N.frame + _i) mod NAV_FIELD_SIG_EVERY) != 0) continue;
        if (_f.state == NAV_FIELD_FAILED || nav__view_sig(_f) != _f.sig) {
            if (_f.state == NAV_FIELD_FAILED && _f.refs <= 0) continue;
            _f.restarts = 0;
            nav__field_start(_f);
            _F.rebuilds += 1;
        }
    }
}

function nav__field_free(_f) {
    _f.state = NAV_FIELD_FREE;
    _f.gen = (_f.gen + 1) & 0xFFFFFF;
    _f.refs = 0;
    _f.M = undefined;
    _f.has_front = false;
}

/// Fields of map M are dropped (map left / destroyed).
/// @function nav_field_drop_map(M)
function nav_field_drop_map(_M) {
    var _F = global.__navf;
    for (var _i = 0; _i < _F.n; _i++) if (_F.f[_i].state != NAV_FIELD_FREE && _F.f[_i].M == _M) nav__field_free(_F.f[_i]);
}

/// @function nav_field_stats()
/// @description Allocates (console): {fields, pool, builds, rebuilds, ms_total}
/// @returns {Struct}
function nav_field_stats() {
    var _F = global.__navf;
    return { fields: nav_field_count(), pool: _F.n, builds: _F.builds, rebuilds: _F.rebuilds, ms_total: _F.us / 1000 };
}
