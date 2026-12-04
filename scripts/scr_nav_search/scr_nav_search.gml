// scr_nav_search (IDE folder Nav) — Step 13: the A* search contexts. One context = a bounded window (≤ 192×192 tiles
// centred on the start / goal box + margin) over one map, node data in arrays (stamp, cost so far, parent, cached tile
// cost — stamps mean nothing is cleared between searches), a binary heap with lazy deletion in two preallocated
// arrays (node, key). A search runs in slices (nav__astar_step) and resumes next frame; it restarts
// when a chunk it read changed (version / buffer) and fails after 3 restarts. Also here: the window "view" accessor
// (cost byte, overlay, size-class clearance), the per-chunk clearance maps cached by chunk versions, the supercover
// ray (line of sight, no squeezing between diagonal solids), path extraction and incremental string pulling.
// Docs: docs/systems/navigation.md.

#macro NAV_PH_INIT      0
#macro NAV_PH_SEARCH    1
#macro NAV_PH_EXTRACT   2
#macro NAV_PH_SMOOTH    3
#macro NAV_PH_FINISH    4
#macro NAV_COR_CAP      2048        // corners kept for string pulling (longer raw paths are emitted unsmoothed)
#macro NAV_WCB          49          // chunks a window can touch (7 × 7)
#macro NAV_KEY_F        67108864    // heap key = f · 2^26 − g (f ascending, then larger g first)
#macro NAV_LOS_UNITS    4           // budget units per line-of-sight test
#macro NAV_LOS_MAX      24          // the line-of-sight shortcut is tried up to this distance (tiles): bounded cost
#macro NAV_LOS_US       150         // a smoothing line of sight starts only with this much frame time left
#macro NAV_HEAVY_US     400         // setup / extract+corners are not sliceable: started only with this much frame time left
#macro NAV_CLR_UNITS    96          // budget units per clearance chunk build

/// Context (one per search slot). Node data lives in arrays (array access is far cheaper than buffer_peek in the
/// VM): ns stamp (open = stamp, closed = stamp + 1), ng cost so far, np parent, cc per-search tile cost cache
/// (stamp · 256 + cost byte). The raw path buffer is counted.
function nav__ctx_create(_k) {
    var _raw = buffer_create(NAV_WIN_NODES * 2, buffer_fixed, 1);
    dev_count_create(DevRes.BUFFER, NAV_WIN_NODES * 2);
    var _C = {
        index: _k, busy: false, req: -1, phase: NAV_PH_INIT, result: NavStatus.FAILED, why: "",
        ns: array_create(NAV_WIN_NODES, 0), ng: array_create(NAV_WIN_NODES, 0), np: array_create(NAV_WIN_NODES, 0),
        cc: array_create(NAV_WIN_NODES, 0), cst: array_create(8, 255), cvi: array_create(8, 0),
        raw: _raw, raw_n: 0, stamp: 0,
        hn: array_create(NAV_HEAP_CAP, 0), hk: array_create(NAV_HEAP_CAP, 0), hsize: 0, hfull: false,
        s_n: 0, g_n: 0, glx: 0, gly: 0, ho: 64, hd: 91, eps: 1, maxn: 0, nodes: 0, near: false,
        best_n: 0, best_h: 0, best_g: 0, end_n: 0, restarts: 0, dbg: false, los: false,
        sx: 0, sy: 0, gx: 0, gy: 0, sc: 0,
        cor_x: array_create(NAV_COR_CAP, 0), cor_y: array_create(NAV_COR_CAP, 0), cor_m: array_create(NAV_COR_CAP, 0), cor_n: 0,
        sm_a: 0, sm_k: 0, sm_m: 0, out_pi: -1, ch_ci: array_create(64, 0), ch_n: 0, heavy_wait: 0, heavy_frame: -1
    };
    nav__view_init(_C);
    return _C;
}

function nav__ctx_destroy(_C) {
    if (_C == undefined) return;
    if (buffer_exists(_C.raw)) { buffer_delete(_C.raw); dev_count_destroy(DevRes.BUFFER, NAV_WIN_NODES * 2); }
    if (_C.out_pi >= 0) { nav_path_free(_C.out_pi); _C.out_pi = -1; }
}

/// Request slot s starts on context C.
function nav__ctx_begin(_C, _s) {
    _C.busy = true;
    _C.req = _s;
    _C.phase = NAV_PH_INIT;
    _C.nodes = 0;
    _C.restarts = 0;
    _C.why = "";
    _C.result = NavStatus.FAILED;
    _C.dbg = global.__nav.r_dbg[_s];
    if (_C.out_pi >= 0) { nav_path_free(_C.out_pi); _C.out_pi = -1; }
}

/// Context back to the pool (request already finished or cancelled).
function nav__ctx_release(_k) {
    if (_k < 0) return;
    var _C = global.__nav.ctx[_k];
    _C.busy = false;
    _C.req = -1;
    _C.M = undefined;
    if (_C.out_pi >= 0) { nav_path_free(_C.out_pi); _C.out_pi = -1; }
}

// =====================================================================================
// Window view (shared by A* contexts, flow fields and the cache's line-of-sight checks)
// =====================================================================================

/// Adds the view fields to a struct (A* context, field, scratch view).
function nav__view_init(_V) {
    _V.M = undefined;
    _V.wx0 = 0; _V.wy0 = 0; _V.ww = 0; _V.wh = 0;
    _V.wcx0 = 0; _V.wcy0 = 0; _V.wcw = 1; _V.wch = 1;
    _V.wcb = array_create(NAV_WCB, -1);
    _V.wver = array_create(NAV_WCB, 0);
    _V.clr_ok = array_create(NAV_WCB, false);
    _V.clr_bf = array_create(NAV_WCB, -1);
    _V.need = 1;
    _V.ov = false;
    _V.ov_ver = 0;
    _V.vtot = -1;
    _V.clr_ep = -1;
}

/// View = window (wx0, wy0, ww, wh) of map M for size class cls. Reads the chunk buffers + versions once.
function nav__view_setup(_V, _M, _wx0, _wy0, _ww, _wh, _cls) {
    var _N = global.__nav;
    _V.M = _M;
    _V.wx0 = _wx0; _V.wy0 = _wy0; _V.ww = _ww; _V.wh = _wh;
    _V.wcx0 = _wx0 >> 5;
    _V.wcy0 = _wy0 >> 5;
    _V.wcw = ((_wx0 + _ww - 1) >> 5) - _V.wcx0 + 1;
    _V.wch = ((_wy0 + _wh - 1) >> 5) - _V.wcy0 + 1;
    var _n = _V.wcw * _V.wch;
    for (var _k = 0; _k < _n; _k++) {
        var _cx = _V.wcx0 + (_k mod _V.wcw), _cy = _V.wcy0 + (_k div _V.wcw);
        _V.wcb[_k] = map_chunk_buffer(_M, _cx, _cy);
        _V.wver[_k] = map_chunk_version(_M, _cx, _cy);
        _V.clr_ok[_k] = false;
        _V.clr_bf[_k] = -1;
    }
    _V.need = _cls + 1;
    _V.ov = (_N.ov_M == _M);
    _V.ov_ver = _N.ov_ver;
    _V.vtot = map_version_total(_M);
    _V.clr_ep = _N.clr_epoch;
}

/// True while nothing the view read has changed: same resident buffers and versions, same overlay version.
/// Chunks that were not resident at setup stay "blocked" for this search (loading them does not restart it).
/// Cheap when the map changed nowhere (one counter); the chunks are compared one by one only when it moved.
/// Also drops the cached clearance buffers of the view when the clearance cache changed.
function nav__view_check(_V) {
    var _M = _V.M;
    if (_M == undefined || !_M.alive) return false;
    var _N = global.__nav;
    if (_N.clr_n >= 512) nav__clr_reset(_M);        // clearance memory cap (512 KiB): start over between slices
    var _n = _V.wcw * _V.wch;
    if (_V.clr_ep != _N.clr_epoch) {
        for (var _j = 0; _j < _n; _j++) _V.clr_ok[_j] = false;
        _V.clr_ep = _N.clr_epoch;
    }
    if (_V.ov && _V.ov_ver != _N.ov_ver) return false;
    var _tot = map_version_total(_M);
    if (_tot == _V.vtot) return true;
    for (var _k = 0; _k < _n; _k++) {
        if (_V.wcb[_k] == -1) continue;
        var _cx = _V.wcx0 + (_k mod _V.wcw), _cy = _V.wcy0 + (_k div _V.wcw);
        if (map_chunk_buffer(_M, _cx, _cy) != _V.wcb[_k] || map_chunk_version(_M, _cx, _cy) != _V.wver[_k]) return false;
    }
    _V.vtot = _tot;
    return true;
}

/// Version signature of the view's chunks (+ overlay version): flow fields poll it.
function nav__view_sig(_V) {
    var _M = _V.M;
    if (_M == undefined || !_M.alive) return -1;
    var _s = 0;
    var _n = _V.wcw * _V.wch;
    for (var _k = 0; _k < _n; _k++) _s += map_chunk_version(_M, _V.wcx0 + (_k mod _V.wcw), _V.wcy0 + (_k div _V.wcw)) * (_k + 1);
    if (_V.ov) _s += global.__nav.ov_ver * 1000003;
    return _s;
}

/// Cost byte of world tile (x, y) for the view's size class: 255 when blocked (solid, outside the window, chunk not
/// resident at setup, overlay obstacle, too little clearance for the class). Hot path: no allocation.
function nav__vcost(_V, _x, _y) {
    var _lx = _x - _V.wx0, _ly = _y - _V.wy0;
    if (_lx < 0 || _ly < 0 || _lx >= _V.ww || _ly >= _V.wh) return 255;
    var _cx = _x >> 5, _cy = _y >> 5;
    var _k = (_cy - _V.wcy0) * _V.wcw + (_cx - _V.wcx0);
    var _b = _V.wcb[_k];
    if (_b == -1) return 255;
    var _o = ((_y & 31) << 5) | (_x & 31);
    var _c = buffer_peek(_b, MAP_OFF_COST + _o, buffer_u8);
    if (_c >= MAP_COST_BLOCKED) return 255;
    if (_V.ov) {
        var _N = global.__nav;
        if (_N.ov_cnt[_cy * _V.M.cw + _cx] > 0 && ds_map_exists(_N.ov_tiles, _y * NAV_KEY_ROW + _x)) return 255;
    }
    if (_V.need > 1) {
        if (!_V.clr_ok[_k]) nav__clr_prepare(_V, _k);
        var _cb = _V.clr_bf[_k];
        if (_cb == -1 || buffer_peek(_cb, _o, buffer_u8) < _V.need) return 255;
    }
    return _c;
}

/// Like nav__vcost but for a size-0 body (no clearance test): the offset rays of a thick line of sight.
function nav__vbase(_V, _x, _y) {
    var _lx = _x - _V.wx0, _ly = _y - _V.wy0;
    if (_lx < 0 || _ly < 0 || _lx >= _V.ww || _ly >= _V.wh) return 255;
    var _cx = _x >> 5, _cy = _y >> 5;
    var _b = _V.wcb[(_cy - _V.wcy0) * _V.wcw + (_cx - _V.wcx0)];
    if (_b == -1) return 255;
    var _c = buffer_peek(_b, MAP_OFF_COST + (((_y & 31) << 5) | (_x & 31)), buffer_u8);
    if (_c >= MAP_COST_BLOCKED) return 255;
    if (_V.ov) {
        var _N = global.__nav;
        if (_N.ov_cnt[_cy * _V.M.cw + _cx] > 0 && ds_map_exists(_N.ov_tiles, _y * NAV_KEY_ROW + _x)) return 255;
    }
    return _c;
}

// =====================================================================================
// Size-class clearance (per chunk, cached by the versions of the chunk and its 8 neighbours)
// =====================================================================================
// Value per tile: 0 blocked, 1 free, 2 free with every tile of the 3×3 around it free, 3 same for 5×5.
// Class 0 (radius ≤ 7 px) needs 1, class 1 (≤ 15 px) 2, class 2 (≤ 31 px) 3 — a body centred on a tile centre
// with that clearance never overlaps a solid tile. Built from map cost bytes only (overlay checked separately).

/// Clearance cache now serves map M (all chunks dropped).
function nav__clr_reset(_M) {
    var _N = global.__nav;
    for (var _i = 0; _i < array_length(_N.clr_b); _i++) {
        if (_N.clr_b[_i] != -1 && buffer_exists(_N.clr_b[_i])) { buffer_delete(_N.clr_b[_i]); dev_count_destroy(DevRes.BUFFER, 1024); }
    }
    _N.clr_M = _M;
    _N.clr_b = (_M == undefined) ? [] : array_create(_M.n, -1);
    _N.clr_sig = (_M == undefined) ? [] : array_create(_M.n, -1);
    _N.clr_n = 0;
    _N.clr_epoch += 1;
}

/// Drops one chunk's clearance (chunk unloaded).
function nav__clr_drop(_ci) {
    var _N = global.__nav;
    if (_ci < 0 || _ci >= array_length(_N.clr_b) || _N.clr_b[_ci] == -1) return;
    if (buffer_exists(_N.clr_b[_ci])) { buffer_delete(_N.clr_b[_ci]); dev_count_destroy(DevRes.BUFFER, 1024); }
    _N.clr_b[_ci] = -1;
    _N.clr_sig[_ci] = -1;
    _N.clr_n -= 1;
    _N.clr_epoch += 1;
}

/// Makes view chunk k's clearance current (builds it when the 3×3 version signature changed).
function nav__clr_prepare(_V, _k) {
    var _N = global.__nav;
    var _M = _V.M;
    if (_N.clr_M != _M) nav__clr_reset(_M);
    var _cx = _V.wcx0 + (_k mod _V.wcw), _cy = _V.wcy0 + (_k div _V.wcw);
    var _ci = _cy * _M.cw + _cx;
    var _sig = 0;
    for (var _j = -1; _j <= 1; _j++) for (var _i = -1; _i <= 1; _i++)
        _sig += (map_chunk_version(_M, _cx + _i, _cy + _j) + 1) * (4 + _i + 3 * _j);
    if (_N.clr_b[_ci] == -1 || _N.clr_sig[_ci] != _sig) nav__clr_build(_M, _cx, _cy, _ci, _sig);
    _V.clr_bf[_k] = _N.clr_b[_ci];
    _V.clr_ok[_k] = true;
}

/// Builds the clearance of chunk (cx, cy) from a 36×36 apron (2 tiles around it; outside / not resident = blocked).
function nav__clr_build(_M, _cx, _cy, _ci, _sig) {
    var _N = global.__nav;
    var _t0 = get_timer();
    var _ax = _N.clr_ax, _bx = _N.clr_bx;
    var _x0 = _cx * CHUNK_TILES - 2, _y0 = _cy * CHUNK_TILES - 2;
    var _cb = map_chunk_buffer(_M, _cx, _cy);
    for (var _j = 0; _j < 36; _j++) {
        var _inner = (_j >= 2 && _j < 34 && _cb != -1);
        for (var _i = 0; _i < 36; _i++) {
            if (_inner && _i >= 2 && _i < 34) _ax[_j * 36 + _i] = (buffer_peek(_cb, MAP_OFF_COST + (((_j - 2) << 5) | (_i - 2)), buffer_u8) >= MAP_COST_BLOCKED) ? 1 : 0;
            else _ax[_j * 36 + _i] = (map_cost_in(_M, _x0 + _i, _y0 + _j) >= MAP_COST_BLOCKED) ? 1 : 0;
        }
    }
    var _b = _N.clr_b[_ci];
    if (_b == -1) {
        _b = buffer_create(1024, buffer_fixed, 1);
        dev_count_create(DevRes.BUFFER, 1024);
        _N.clr_b[_ci] = _b;
        _N.clr_n += 1;
    }
    // horizontal 3-wide OR into _bx, then each chunk cell: blocked-in-3×3 from three _bx rows
    for (var _j2 = 0; _j2 < 36; _j2++) {
        var _r = _j2 * 36;
        for (var _i2 = 1; _i2 < 35; _i2++) _bx[_r + _i2] = _ax[_r + _i2 - 1] | _ax[_r + _i2] | _ax[_r + _i2 + 1];
    }
    for (var _ly = 0; _ly < 32; _ly++) {
        for (var _lx = 0; _lx < 32; _lx++) {
            var _a = (_ly + 2) * 36 + _lx + 2;
            var _v = 0;
            if (_ax[_a] == 0) _v = ((_bx[_a - 36] | _bx[_a] | _bx[_a + 36]) == 0) ? 2 : 1;
            buffer_poke(_b, (_ly << 5) | _lx, buffer_u8, _v);
        }
    }
    // 5-wide: only cells already at 2 can reach 3
    for (var _j3 = 0; _j3 < 36; _j3++) {
        var _r3 = _j3 * 36;
        for (var _i3 = 2; _i3 < 34; _i3++) _bx[_r3 + _i3] = _ax[_r3 + _i3 - 2] | _ax[_r3 + _i3 - 1] | _ax[_r3 + _i3] | _ax[_r3 + _i3 + 1] | _ax[_r3 + _i3 + 2];
    }
    for (var _ly2 = 0; _ly2 < 32; _ly2++) {
        for (var _lx2 = 0; _lx2 < 32; _lx2++) {
            var _o = (_ly2 << 5) | _lx2;
            if (buffer_peek(_b, _o, buffer_u8) != 2) continue;
            var _a2 = (_ly2 + 2) * 36 + _lx2 + 2;
            if ((_bx[_a2 - 72] | _bx[_a2 - 36] | _bx[_a2] | _bx[_a2 + 36] | _bx[_a2 + 72]) == 0) buffer_poke(_b, _o, buffer_u8, 3);
        }
    }
    _N.clr_sig[_ci] = _sig;
    _N.st.clr_built += 1;
    _N.st.clr_us_last = get_timer() - _t0;
}

// =====================================================================================
// Line of sight (supercover; a corner crossing needs both side tiles: no squeezing)
// =====================================================================================

/// Walks every tile the segment (ax, ay) -> (bx, by) (world px) touches. Each must be passable; centre rays (base =
/// false) also need the size-class clearance and a cost byte in [lo, hi]. Returns true when the whole segment is clear.
function nav__ray(_V, _ax, _ay, _bx, _by, _lo, _hi, _base) {
    var _tx = floor(_ax / TILE), _ty = floor(_ay / TILE);
    var _ex = floor(_bx / TILE), _ey = floor(_by / TILE);
    if (!nav__ray_ok(_V, _tx, _ty, _lo, _hi, _base)) return false;
    var _dx = _bx - _ax, _dy = _by - _ay;
    var _sx = sign(_dx), _sy = sign(_dy);
    var _tdx = (_dx != 0) ? abs(TILE / _dx) : infinity;
    var _tdy = (_dy != 0) ? abs(TILE / _dy) : infinity;
    var _tmx = (_dx > 0) ? (((_tx + 1) * TILE - _ax) / _dx) : ((_dx < 0) ? ((_tx * TILE - _ax) / _dx) : infinity);
    var _tmy = (_dy > 0) ? (((_ty + 1) * TILE - _ay) / _dy) : ((_dy < 0) ? ((_ty * TILE - _ay) / _dy) : infinity);
    var _steps = abs(_ex - _tx) + abs(_ey - _ty);
    while (_steps > 0) {
        if (abs(_tmx - _tmy) < 0.000001) {
            // exactly through a tile corner: both side tiles must be free, then step diagonally
            if (!nav__ray_ok(_V, _tx + _sx, _ty, _lo, _hi, true) || !nav__ray_ok(_V, _tx, _ty + _sy, _lo, _hi, true)) return false;
            _tx += _sx; _ty += _sy;
            _tmx += _tdx; _tmy += _tdy;
            _steps -= 2;
        } else if (_tmx < _tmy) {
            _tx += _sx; _tmx += _tdx; _steps -= 1;
        } else {
            _ty += _sy; _tmy += _tdy; _steps -= 1;
        }
        if (!nav__ray_ok(_V, _tx, _ty, _lo, _hi, _base)) return false;
    }
    return (_tx == _ex && _ty == _ey);
}

function nav__ray_ok(_V, _x, _y, _lo, _hi, _base) {
    if (_base) return nav__vbase(_V, _x, _y) < 255;
    var _c = nav__vcost(_V, _x, _y);
    return _c < 255 && _c >= _lo && _c <= _hi;
}

/// @function nav_los_view(view, ax, ay, bx, by, radius, cmax)
/// @description Thick line of sight in a view between two world px points for a body of `radius`: the centre line
///              must be clear for the view's size class with every cost byte ≤ cmax; for class 0 the two lines
///              offset by ±radius must be passable too. Used by smoothing, the cache's trimmed reuse and selftests.
/// @returns {Bool}
function nav_los_view(_V, _ax, _ay, _bx, _by, _r, _cmax) {
    if (!nav__ray(_V, _ax, _ay, _bx, _by, 0, _cmax, false)) return false;
    if (_V.need > 1) return true;                     // classes 1-2: the clearance of the centre tiles covers the body
    var _dx = _bx - _ax, _dy = _by - _ay;
    var _l = sqrt(_dx * _dx + _dy * _dy);
    if (_l < 0.001) return true;
    var _ox = -_dy / _l * _r, _oy = _dx / _l * _r;
    return nav__ray(_V, _ax + _ox, _ay + _oy, _bx + _ox, _by + _oy, 0, 255, true)
        && nav__ray(_V, _ax - _ox, _ay - _oy, _bx - _ox, _by - _oy, 0, 255, true);
}

// =====================================================================================
// A* (sliced)
// =====================================================================================

/// One turn of a context: setup on the first turn, then search / extract / smooth within `units` and the deadline.
/// Returns budget units used (≥ 1).
function nav__astar_step(_C, _units, _deadline) {
    if (!_C.busy) return 1;                          // released / cancelled earlier this frame
    var _N = global.__nav;
    var _s = _C.req;
    var _t0 = get_timer();
    var _used = 0;
    // unsliceable steps (setup with the line-of-sight shortcut, extraction + corner list) wait for a fresh frame
    // instead of starting at its end: they caused the rare 2-4 ms frames over the 1.5 ms cap. At most 30 frames of
    // waiting (no starvation when other jobs always run first).
    if (_C.phase == NAV_PH_INIT || _C.phase == NAV_PH_EXTRACT) {
        if (_deadline - _t0 < NAV_HEAVY_US && _C.heavy_wait < 30) {
            if (_C.heavy_frame != _N.frame) { _C.heavy_frame = _N.frame; _C.heavy_wait += 1; }
            return 1;
        }
        _C.heavy_wait = 0;
    }
    if (_C.phase == NAV_PH_INIT) {
        _used += nav__astar_begin(_C);
    } else if (_C.phase == NAV_PH_SEARCH || _C.phase == NAV_PH_SMOOTH) {
        if (!nav__view_check(_C)) {
            _C.restarts += 1;
            _N.st.restarts += 1;
            if (_C.restarts > 3) nav__astar_fail(_C, "the map kept changing during the search");
            else { _C.phase = NAV_PH_INIT; _used += nav__astar_begin(_C); }
        }
    }
    if (_C.phase == NAV_PH_SEARCH) {
        var _ts = get_timer();
        _used += nav__astar_expand(_C, _units - _used, _deadline);
        _N.st.astar_us += get_timer() - _ts;
    }
    if (_C.phase == NAV_PH_EXTRACT) _used += nav__astar_extract(_C);
    if (_C.phase == NAV_PH_SMOOTH && get_timer() < _deadline) _used += nav__smooth_step(_C, max(1, _units - _used), _deadline);
    _N.r_us[_s] += get_timer() - _t0;
    if (_C.phase == NAV_PH_FINISH) nav__astar_finish(_C);
    return max(1, _used);
}

function nav__astar_fail(_C, _why) {
    _C.result = NavStatus.FAILED;
    _C.why = _why;
    _C.phase = NAV_PH_FINISH;
}

/// Window, fast failures, the line-of-sight shortcut, then the open list holds the start.
function nav__astar_begin(_C) {
    var _N = global.__nav;
    var _s = _C.req;
    var _M = _N.r_M[_s];
    var _sx = _N.r_sx[_s], _sy = _N.r_sy[_s], _gx = _N.r_gx[_s], _gy = _N.r_gy[_s];
    _C.near = _N.r_near[_s];
    if (_C.out_pi >= 0) { nav_path_free(_C.out_pi); _C.out_pi = -1; }     // restart after a map change mid-smoothing
    _C.los = false;
    if (_M == undefined || !_M.alive) { nav__astar_fail(_C, "map gone"); return 1; }
    if (_gx < 0 || _gy < 0 || _gx >= _M.w || _gy >= _M.h) { nav__astar_fail(_C, "goal outside the map"); return 1; }
    if (_sx < 0 || _sy < 0 || _sx >= _M.w || _sy >= _M.h) { nav__astar_fail(_C, "start outside the map"); return 1; }
    var _W = _N.cfg.window, _mg = _N.cfg.margin;
    var _bx0 = max(0, min(_sx, _gx) - _mg), _bx1 = min(_M.w - 1, max(_sx, _gx) + _mg);
    var _by0 = max(0, min(_sy, _gy) - _mg), _by1 = min(_M.h - 1, max(_sy, _gy) + _mg);
    if (_bx1 - _bx0 + 1 > _W || _by1 - _by0 + 1 > _W) {
        nav__astar_fail(_C, "goal out of window (" + string(max(abs(_gx - _sx), abs(_gy - _sy))) + " tiles; window " + string(_W) + " incl. margin " + string(_mg) + ")");
        return 1;
    }
    var _ww = min(_W, _M.w), _wh = min(_W, _M.h);
    var _wx0 = clamp(((_bx0 + _bx1) div 2) - (_ww div 2), 0, _M.w - _ww);
    var _wy0 = clamp(((_by0 + _by1) div 2) - (_wh div 2), 0, _M.h - _wh);
    nav__view_setup(_C, _M, _wx0, _wy0, _ww, _wh, _N.r_cls[_s]);
    if (map_chunk_buffer(_M, _gx >> 5, _gy >> 5) == -1) { nav__astar_fail(_C, "goal chunk not loaded"); return 1; }
    if (map_chunk_buffer(_M, _sx >> 5, _sy >> 5) == -1) { nav__astar_fail(_C, "start chunk not loaded"); return 1; }
    var _gc = nav__vcost(_C, _gx, _gy);
    if (_gc >= 255 && !_C.near) { nav__astar_fail(_C, "goal blocked"); return 2; }
    if (_gc < 255) _C.near = false;                  // `near` only relaxes a blocked goal; a free goal is reached exactly
    var _sc = nav__vcost(_C, _sx, _sy);
    if (_sc >= 255) {
        // standing on a blocked tile (wall edge, closing door): start from the first free neighbour
        var _found = false;
        for (var _d = 0; _d < 8 && !_found; _d++) {
            var _nx = _sx + global.__nav_dx[_d], _ny = _sy + global.__nav_dy[_d];
            if (nav__vcost(_C, _nx, _ny) < 255) { _sx = _nx; _sy = _ny; _found = true; }
        }
        if (!_found) { nav__astar_fail(_C, "start blocked"); return 2; }
        _sc = nav__vcost(_C, _sx, _sy);
    }
    _C.sx = _sx; _C.sy = _sy; _C.gx = _gx; _C.gy = _gy; _C.sc = _sc;
    _C.s_n = (_sy - _wy0) * NAV_WIN_MAX + (_sx - _wx0);
    _C.g_n = (_gy - _wy0) * NAV_WIN_MAX + (_gx - _wx0);
    _C.glx = _gx - _wx0;
    _C.gly = _gy - _wy0;
    _C.ho = 2 * _N.cmin;
    _C.hd = _N.diag[2 * _N.cmin];
    _C.eps = _N.r_eps[_s];
    _C.maxn = _N.r_maxn[_s];
    _C.los = false;
    var _cdx = abs(_gx - _sx), _cdy = abs(_gy - _sy);
    // at the goal already
    if ((_cdx == 0 && _cdy == 0) || (_C.near && _cdx <= 1 && _cdy <= 1)) {
        nav__raw_two(_C, _C.s_n, _C.s_n);
        _N.r_cost[_s] = 0;
        _C.result = NavStatus.DONE;
        _C.phase = NAV_PH_SMOOTH;
        nav__smooth_begin(_C);
        return 1;
    }
    // line-of-sight shortcut: a free straight line over one uniform cost needs no search
    if (!_N.r_raw[_s] && (_gc == _sc || _C.near) && max(_cdx, _cdy) <= NAV_LOS_MAX
        && nav_los_view(_C, _sx * TILE + 8, _sy * TILE + 8, _gx * TILE + 8, _gy * TILE + 8, _N.r_rad[_s], _sc)
        && nav__ray(_C, _sx * TILE + 8, _sy * TILE + 8, _gx * TILE + 8, _gy * TILE + 8, _sc, _sc, false)) {
        nav__raw_two(_C, _C.s_n, _C.g_n);
        var _mn = min(_cdx, _cdy);
        _N.r_cost[_s] = (max(_cdx, _cdy) - _mn) * 2 * _sc + _mn * _N.diag[2 * _sc];
        _N.r_hit[_s] = 3;
        _N.st.los_hits += 1;
        _C.los = true;
        _C.result = NavStatus.DONE;
        _C.phase = NAV_PH_SMOOTH;
        nav__smooth_begin(_C);
        return NAV_LOS_UNITS;
    }
    // A* init (stamps: open = stamp, closed = stamp + 1; 0 = never seen; tile costs cached as stamp · 256 + cost)
    _C.stamp += 2;
    if (_C.stamp > 1000000000) {
        _C.ns = array_create(NAV_WIN_NODES, 0);
        _C.cc = array_create(NAV_WIN_NODES, 0);
        _C.stamp = 2;
    }
    _C.hsize = 0;
    _C.hfull = false;
    var _s0 = _C.s_n;
    _C.ns[_s0] = _C.stamp;
    _C.ng[_s0] = 0;
    _C.np[_s0] = _s0;
    _C.cc[_s0] = _C.stamp * 256 + _sc;
    var _h = nav__h(_C, _sx - _wx0, _sy - _wy0);
    _C.best_n = _s0; _C.best_h = _h; _C.best_g = 0;
    _C.hn[0] = _s0;
    _C.hk[0] = floor(_C.eps * _h) * NAV_KEY_F;
    _C.hsize = 1;
    _C.phase = NAV_PH_SEARCH;
    return 2;
}

/// Octile heuristic × the cheapest terrain (admissible and consistent for ε = 1).
function nav__h(_C, _lx, _ly) {
    var _dx = abs(_lx - _C.glx), _dy = abs(_ly - _C.gly);
    return (_dx > _dy) ? ((_dx - _dy) * _C.ho + _dy * _C.hd) : ((_dy - _dx) * _C.ho + _dx * _C.hd);
}

/// Expands up to `units` nodes (time checked every NAV_TIME_CHECK + 1 pops). Ends in EXTRACT (goal / partial) or FINISH (failed).
/// Hot path, written for the VM: everything inline (no helper calls except a tile's first cost lookup per search),
/// node data in arrays, binary heap with lazy deletion (an improved open node is pushed again; stale entries are
/// skipped when popped).
function nav__astar_expand(_C, _units, _deadline) {
    var _N = global.__nav;
    var _ns = _C.ns, _ng = _C.ng, _np = _C.np, _cc = _C.cc, _hn = _C.hn, _hk = _C.hk, _cst = _C.cst, _cvi = _C.cvi;
    var _so = _C.stamp, _sc = _so + 1, _cb = _so * 256;
    var _dg = _N.diag;
    var _ddx = global.__nav_dx, _ddy = global.__nav_dy;
    var _wx0 = _C.wx0, _wy0 = _C.wy0, _ww = _C.ww, _wh = _C.wh;
    var _glx = _C.glx, _gly = _C.gly, _ho = _C.ho, _hd = _C.hd, _eps = _C.eps;
    var _near = _C.near, _gn = _C.g_n, _dbg = _C.dbg, _maxn = _C.maxn;
    // tile cost fast path (class 0: chunk buffer + overlay; classes 1-2 add the clearance test in nav__vcost)
    var _wcb = _C.wcb, _wcx0 = _C.wcx0, _wcy0 = _C.wcy0, _wcw = _C.wcw, _fast = (_C.need <= 1);
    var _ovon = _C.ov, _ovc = _N.ov_cnt, _ovt = _N.ov_tiles, _mcw = _C.M.cw;
    var _bn = _C.best_n, _bh = _C.best_h, _bg = _C.best_g, _nodes = _C.nodes;
    var _hs = _C.hsize;
    var _n = 0, _pops = 0;
    while (_hs > 0) {
        if (_n >= _units || ((_pops & NAV_TIME_CHECK) == NAV_TIME_CHECK && get_timer() >= _deadline)) break;
        _pops += 1;
        // pop the smallest key (sift the last entry down)
        var _u = _hn[0];
        _hs -= 1;
        if (_hs > 0) {
            var _lv = _hn[_hs], _lk = _hk[_hs];
            var _i = 0;
            while (true) {
                var _l = _i * 2 + 1;
                if (_l >= _hs) break;
                var _r = _l + 1;
                var _m = (_r < _hs && _hk[_r] < _hk[_l]) ? _r : _l;
                if (_hk[_m] >= _lk) break;
                _hn[_i] = _hn[_m];
                _hk[_i] = _hk[_m];
                _i = _m;
            }
            _hn[_i] = _lv;
            _hk[_i] = _lk;
        }
        if (_ns[_u] != _so) continue;                                   // stale entry of a node closed already
        _ns[_u] = _sc;
        _n += 1;
        _nodes += 1;
        var _ulx = _u mod NAV_WIN_MAX, _uly = _u div NAV_WIN_MAX;
        if (_dbg) nav_dev_note_node(_ulx + _wx0, _uly + _wy0);
        var _ug = _ng[_u];
        var _hx = abs(_ulx - _glx), _hy = abs(_uly - _gly);
        if (_u == _gn || (_near && _hx <= 1 && _hy <= 1)) {
            _C.hsize = _hs;
            _C.nodes = _nodes;
            _C.best_n = _bn; _C.best_h = _bh; _C.best_g = _bg;
            _C.end_n = _u;
            _C.result = NavStatus.DONE;
            _C.phase = NAV_PH_EXTRACT;
            return _n;
        }
        var _hu = (_hx > _hy) ? ((_hx - _hy) * _ho + _hy * _hd) : ((_hy - _hx) * _ho + _hx * _hd);
        if (_hu < _bh || (_hu == _bh && _ug < _bg)) { _bn = _u; _bh = _hu; _bg = _ug; }
        if (_nodes >= _maxn) {
            _C.hsize = _hs;
            _C.nodes = _nodes;
            _C.best_n = _bn; _C.best_h = _bh; _C.best_g = _bg;
            nav__astar_exhausted(_C, "node limit " + string(_maxn) + " reached");
            return _n;
        }
        var _cu = _cc[_u] - _cb;
        if (_cu < 0) { _cu = nav__vcost(_C, _ulx + _wx0, _uly + _wy0); _cc[_u] = _cb + _cu; }
        // neighbour costs: N E S W, then the diagonals only when both orthogonal tiles are free (no corner cutting)
        for (var _k = 0; _k < 8; _k++) {
            if (_k >= 4) {
                var _oa = (_k == 4 || _k == 7) ? 0 : 2;                   // NE, NW need N; SE, SW need S
                var _ob = (_k == 4 || _k == 5) ? 1 : 3;                   // NE, SE need E; SW, NW need W
                if (_cst[_oa] >= 255 || _cst[_ob] >= 255) { _cst[_k] = 255; continue; }
            }
            var _vx = _ulx + _ddx[_k], _vy = _uly + _ddy[_k];
            if (_vx < 0 || _vy < 0 || _vx >= _ww || _vy >= _wh) { _cst[_k] = 255; continue; }
            var _v = _vy * NAV_WIN_MAX + _vx;
            var _c = _cc[_v] - _cb;
            if (_c < 0) {
                // first look at this tile in this search (inline nav__vcost; the window check is done above)
                var _tx = _vx + _wx0, _ty = _vy + _wy0;
                var _tcx = _tx >> 5, _tcy = _ty >> 5;
                var _bf = _wcb[(_tcy - _wcy0) * _wcw + (_tcx - _wcx0)];
                if (_bf == -1) _c = 255;
                else {
                    _c = buffer_peek(_bf, MAP_OFF_COST + (((_ty & 31) << 5) | (_tx & 31)), buffer_u8);
                    if (_c >= MAP_COST_BLOCKED) _c = 255;
                    else if (_ovon && _ovc[_tcy * _mcw + _tcx] > 0 && ds_map_exists(_ovt, _ty * NAV_KEY_ROW + _tx)) _c = 255;
                    else if (!_fast) _c = nav__vcost(_C, _tx, _ty);
                }
                _cc[_v] = _cb + _c;
            }
            _cst[_k] = _c;
            _cvi[_k] = _v;
            if (_c >= 255) continue;
            // relax v
            var _st = _ns[_v];
            if (_st == _sc) continue;                                     // closed
            // TODO(step-59): with a danger layer, edge cost × (1 + danger_weight × danger); 0 everywhere until then
            var _g2 = _ug + ((_k < 4) ? (_cu + _c) : _dg[_cu + _c]);
            if (_st == _so && _g2 >= _ng[_v]) continue;
            if (_hs >= NAV_HEAP_CAP) { _C.hfull = true; continue; }
            _ns[_v] = _so;
            _ng[_v] = _g2;
            _np[_v] = _u;
            var _ex = abs(_vx - _glx), _ey = abs(_vy - _gly);
            var _hv = (_ex > _ey) ? ((_ex - _ey) * _ho + _ey * _hd) : ((_ey - _ex) * _ho + _ex * _hd);
            if (_eps != 1) _hv = floor(_eps * _hv);
            var _key = (_g2 + _hv) * NAV_KEY_F - _g2;
            var _j = _hs;
            _hs += 1;
            while (_j > 0) {
                var _p = (_j - 1) >> 1;
                if (_hk[_p] <= _key) break;
                _hn[_j] = _hn[_p];
                _hk[_j] = _hk[_p];
                _j = _p;
            }
            _hn[_j] = _v;
            _hk[_j] = _key;
        }
    }
    _C.hsize = _hs;
    _C.nodes = _nodes;
    _C.best_n = _bn; _C.best_h = _bh; _C.best_g = _bg;
    if (_hs > 0) return _n;                                             // budget / time: resumes next turn
    nav__astar_exhausted(_C, _C.hfull ? "unreachable within the open-list cap" : "unreachable in the window");
    return _n;
}

/// Open list empty or node limit: partial path to the node closest to the goal, or failed.
function nav__astar_exhausted(_C, _why) {
    var _N = global.__nav;
    if (_N.r_partial[_C.req] && _C.best_n != _C.s_n) {
        _C.end_n = _C.best_n;
        _C.result = NavStatus.PARTIAL;
        _C.why = _why;
        _C.phase = NAV_PH_EXTRACT;
    } else {
        nav__astar_fail(_C, _why);
    }
}

/// Raw path of two nodes (LOS shortcut, already at the goal).
function nav__raw_two(_C, _a, _b) {
    buffer_poke(_C.raw, 0, buffer_u16, _a);
    if (_a == _b) { _C.raw_n = 1; return; }
    buffer_poke(_C.raw, 2, buffer_u16, _b);
    _C.raw_n = 2;
}

/// Parent walk end -> start into the raw buffer, reversed in place; cost = g(end). Then smoothing.
function nav__astar_extract(_C) {
    var _N = global.__nav;
    var _np = _C.np, _raw = _C.raw;
    var _v = _C.end_n;
    var _n = 0;
    while (_n < NAV_WIN_NODES) {
        buffer_poke(_raw, _n * 2, buffer_u16, _v);
        _n += 1;
        if (_v == _C.s_n) break;
        _v = _np[_v];
    }
    for (var _i = 0; _i < _n div 2; _i++) {
        var _a = buffer_peek(_raw, _i * 2, buffer_u16);
        var _j = (_n - 1 - _i) * 2;
        buffer_poke(_raw, _i * 2, buffer_u16, buffer_peek(_raw, _j, buffer_u16));
        buffer_poke(_raw, _j, buffer_u16, _a);
    }
    _C.raw_n = _n;
    _N.r_cost[_C.req] = _C.ng[_C.end_n];
    _C.phase = NAV_PH_SMOOTH;
    nav__smooth_begin(_C);
    return 1 + (_n div 16);
}

// =====================================================================================
// Smoothing: corners of the raw path, then string pulling with thick line of sight (sliced)
// =====================================================================================

/// Output path from the pool; raw mode writes every tile centre and finishes; otherwise the corner list
/// (direction changes + the max cost byte of each corner-to-corner run) is built for string pulling.
function nav__smooth_begin(_C) {
    var _N = global.__nav;
    var _s = _C.req;
    var _pi = nav_path_alloc();
    if (_pi < 0) { nav__astar_fail(_C, "path pool exhausted (release finished requests)"); return; }
    _C.out_pi = _pi;
    var _raw = _C.raw, _n = _C.raw_n;
    var _wx0 = _C.wx0, _wy0 = _C.wy0;
    nav__chunks_of_raw(_C);
    if (_N.r_raw[_s] || _n <= 2) {
        for (var _i = 0; _i < _n; _i++) {
            var _v = buffer_peek(_raw, _i * 2, buffer_u16);
            nav_path_push(_pi, ((_v mod NAV_WIN_MAX) + _wx0) * TILE + 8, ((_v div NAV_WIN_MAX) + _wy0) * TILE + 8);
        }
        _C.phase = NAV_PH_FINISH;
        return;
    }
    // corners (tile coords) with the max cost byte of the raw tiles since the previous corner
    var _cn = 0, _pdx = 0, _pdy = 0, _m = 0;
    var _v0 = buffer_peek(_raw, 0, buffer_u16);
    var _px = (_v0 mod NAV_WIN_MAX) + _wx0, _py = (_v0 div NAV_WIN_MAX) + _wy0;
    _C.cor_x[0] = _px; _C.cor_y[0] = _py; _C.cor_m[0] = 0;
    _cn = 1;
    for (var _k = 1; _k < _n; _k++) {
        var _vk = buffer_peek(_raw, _k * 2, buffer_u16);
        var _x = (_vk mod NAV_WIN_MAX) + _wx0, _y = (_vk div NAV_WIN_MAX) + _wy0;
        var _ddx = _x - _px, _ddy = _y - _py;
        if (_k > 1 && (_ddx != _pdx || _ddy != _pdy)) {
            if (_cn >= NAV_COR_CAP) break;
            _C.cor_x[_cn] = _px; _C.cor_y[_cn] = _py; _C.cor_m[_cn] = _m;
            _cn += 1;
            _m = 0;
        }
        _m = max(_m, nav__vcost(_C, _x, _y));
        _pdx = _ddx; _pdy = _ddy; _px = _x; _py = _y;
    }
    if (_cn >= NAV_COR_CAP) {
        // pathological path: emit raw tile centres (capped by the path pool)
        for (var _i2 = 0; _i2 < _n; _i2++) {
            var _v2 = buffer_peek(_raw, _i2 * 2, buffer_u16);
            nav_path_push(_pi, ((_v2 mod NAV_WIN_MAX) + _wx0) * TILE + 8, ((_v2 div NAV_WIN_MAX) + _wy0) * TILE + 8);
        }
        _C.phase = NAV_PH_FINISH;
        return;
    }
    _C.cor_x[_cn] = _px; _C.cor_y[_cn] = _py; _C.cor_m[_cn] = _m;
    _C.cor_n = _cn + 1;
    nav_path_push(_pi, _C.cor_x[0] * TILE + 8, _C.cor_y[0] * TILE + 8);
    _C.sm_a = 0;
    _C.sm_k = 2;
    _C.sm_m = max(_C.cor_m[1], (_C.cor_n > 2) ? _C.cor_m[2] : 0);
}

/// String pulling: from anchor a, corner k is visible -> try k + 1; else emit k − 1 as the new anchor.
/// Line of sight respects the radius and never crosses a tile dearer than the raw path it replaces (roads stay roads).
function nav__smooth_step(_C, _units, _deadline) {
    var _N = global.__nav;
    var _r = _N.r_rad[_C.req];
    var _pi = _C.out_pi;
    var _used = 0;
    while (_C.sm_k < _C.cor_n) {
        // a line of sight over a long run costs up to a few tenths of a ms: start one only with time left
        if (_used >= _units || ((_used > 0 || _C.heavy_wait < 30) && get_timer() >= _deadline - NAV_LOS_US)) {
            if (_used == 0) { if (_C.heavy_frame != global.__nav.frame) { _C.heavy_frame = global.__nav.frame; _C.heavy_wait += 1; } return 1; }
            return _used;
        }
        _C.heavy_wait = 0;
        var _a = _C.sm_a, _k = _C.sm_k;
        _used += NAV_LOS_UNITS;
        if (nav_los_view(_C, _C.cor_x[_a] * TILE + 8, _C.cor_y[_a] * TILE + 8, _C.cor_x[_k] * TILE + 8, _C.cor_y[_k] * TILE + 8, _r, _C.sm_m)) {
            _C.sm_k = _k + 1;
            if (_C.sm_k < _C.cor_n) _C.sm_m = max(_C.sm_m, _C.cor_m[_C.sm_k]);
        } else {
            var _b = _k - 1;
            nav_path_push(_pi, _C.cor_x[_b] * TILE + 8, _C.cor_y[_b] * TILE + 8);
            _C.sm_a = _b;
            _C.sm_k = _b + 2;
            _C.sm_m = max(_C.cor_m[_b + 1], (_C.sm_k < _C.cor_n) ? _C.cor_m[_C.sm_k] : 0);
        }
    }
    var _l = _C.cor_n - 1;
    nav_path_push(_pi, _C.cor_x[_l] * TILE + 8, _C.cor_y[_l] * TILE + 8);
    _C.phase = NAV_PH_FINISH;
    return max(1, _used);
}

/// Chunks the raw path touches (for the cache's version check); LOS shortcuts use the segment's bounding box.
function nav__chunks_of_raw(_C) {
    _C.ch_n = 0;
    var _M = _C.M;
    if (_C.los) {
        var _cx0 = min(_C.sx, _C.gx) >> 5, _cx1 = max(_C.sx, _C.gx) >> 5;
        var _cy0 = min(_C.sy, _C.gy) >> 5, _cy1 = max(_C.sy, _C.gy) >> 5;
        for (var _cy = _cy0; _cy <= _cy1; _cy++) for (var _cx = _cx0; _cx <= _cx1; _cx++) {
            if (_C.ch_n >= 64) { _C.ch_n = -1; return; }
            _C.ch_ci[_C.ch_n] = _cy * _M.cw + _cx;
            _C.ch_n += 1;
        }
        return;
    }
    var _last = -1;
    for (var _i = 0; _i < _C.raw_n; _i++) {
        var _v = buffer_peek(_C.raw, _i * 2, buffer_u16);
        var _x = (_v mod NAV_WIN_MAX) + _C.wx0, _y = (_v div NAV_WIN_MAX) + _C.wy0;
        var _ci = (_y >> 5) * _M.cw + (_x >> 5);
        if (_ci == _last) continue;
        _last = _ci;
        var _dup = false;
        for (var _j = 0; _j < _C.ch_n; _j++) if (_C.ch_ci[_j] == _ci) { _dup = true; break; }
        if (_dup) continue;
        if (_C.ch_n >= 64) { _C.ch_n = -1; return; }      // too many: not cached
        _C.ch_ci[_C.ch_n] = _ci;
        _C.ch_n += 1;
    }
}

/// Result to the request (path ownership moves to it), cache insert, context free.
function nav__astar_finish(_C) {
    var _N = global.__nav;
    var _s = _C.req;
    _N.r_nodes[_s] = _C.nodes;
    _N.st.nodes_total += _C.nodes;
    var _st = _C.result;
    if ((_st == NavStatus.DONE || _st == NavStatus.PARTIAL) && _C.out_pi >= 0) {
        _N.r_path[_s] = _C.out_pi;
        _C.out_pi = -1;
        if (_N.r_cache[_s] && !_N.r_raw[_s] && !_N.r_dbg[_s] && _C.ch_n > 0) nav_cache_insert(_s, _C);
    } else if (_st != NavStatus.FAILED) {
        _st = NavStatus.FAILED;
        _C.why = "no path produced";
    }
    if (_C.out_pi >= 0) { nav_path_free(_C.out_pi); _C.out_pi = -1; }
    nav__req_finish(_N, _s, _st, (_C.why == "" && _C.los) ? "line of sight" : _C.why);
    _C.busy = false;
    _C.req = -1;
    _C.M = undefined;
}
