// scr_nav_move (IDE folder Nav) — Step 13: circle-vs-tile movement collision shared by every walker (player, actors
// from Step 15 on) and stuck detection. Bodies are circles of radius 4..24 px; tiles whose cost byte is 255 (solid
// terrain, solid prop footprint, not resident, outside the map) are boxes. Movement is axis-separated (x, then y:
// sliding along walls), split into sub-steps of at most radius / 2, so nothing tunnels and two solids touching at a
// corner never let a body squeeze through. A body that starts inside a solid is pushed out first. The dynamic
// overlay (doors as path obstacles) is not collision: closed doors are solid in the map itself.
// Docs: docs/systems/navigation.md.

#macro NAV_R_MIN        4
#macro NAV_R_MAX        24
#macro NAV_EPS          0.001

/// Result struct (preallocated, overwritten by every nav_move call: copy what you need). A body that is still inside
/// solids after the push-out moves without collision (pushed = true) until it is out.
function nav__move_result() {
    if (!variable_global_exists("__nav_mv")) global.__nav_mv = { x: 0, y: 0, hit_x: false, hit_y: false, pushed: false, moved: 0 };
    return global.__nav_mv;
}

/// @function nav_move(map, px, py, mx, my, radius)
/// @description Moves a circle (centre px, py; world px) by (mx, my) on `map` (undefined = active map) with sliding.
///              Returns the shared result {x, y, hit_x, hit_y, pushed, moved} (no allocation; valid until the next
///              call). radius is clamped to 4..24.
/// @returns {Struct}
function nav_move(_M, _px, _py, _mx, _my, _r) {
    var _res = nav__move_result();
    if (_M == undefined) _M = map_active();
    _res.hit_x = false;
    _res.hit_y = false;
    _res.pushed = false;
    _res.moved = 0;
    if (_M == undefined) { _res.x = _px; _res.y = _py; return _res; }
    _r = clamp(_r, NAV_R_MIN, NAV_R_MAX);
    var _x0 = _px, _y0 = _py;
    // Step 15 fast path (crowds of walkers): when no blocked tile lies under the box swept by the circle (start and
    // end inside one resident chunk and the map), the move is unobstructed - same result as the sweeps without
    // their calls. Conservative: the box includes corners the circle never touches; any doubt -> the full path.
    var _ftx0 = floor((min(_px, _px + _mx) - _r) / TILE), _ftx1 = floor((max(_px, _px + _mx) + _r - NAV_EPS) / TILE);
    var _fty0 = floor((min(_py, _py + _my) - _r) / TILE), _fty1 = floor((max(_py, _py + _my) + _r - NAV_EPS) / TILE);
    if (_ftx0 >= 0 && _fty0 >= 0 && _ftx1 < _M.w && _fty1 < _M.h && (_ftx0 >> 5) == (_ftx1 >> 5) && (_fty0 >> 5) == (_fty1 >> 5)) {
        var _fb = map_chunk_buffer(_M, _ftx0 >> 5, _fty0 >> 5);
        if (_fb != -1) {
            var _free = true;
            for (var _fty = _fty0; _fty <= _fty1 && _free; _fty++) {
                var _row = MAP_OFF_COST + ((_fty & 31) << 5);
                for (var _ftx = _ftx0; _ftx <= _ftx1; _ftx++) {
                    if (buffer_peek(_fb, _row + (_ftx & 31), buffer_u8) >= MAP_COST_BLOCKED) { _free = false; break; }
                }
            }
            if (_free) {
                _res.x = _px + _mx;
                _res.y = _py + _my;
                _res.moved = sqrt(_mx * _mx + _my * _my);
                return _res;
            }
        }
    }
    if (nav__circle_hits(_M, _px, _py, _r)) {
        nav__push_out(_M, _px, _py, _r, _res);
        _px = _res.x; _py = _res.y;
        _res.pushed = true;
        if (nav__circle_hits(_M, _px, _py, _r)) {
            // deep inside solids (spawned / teleported / flown into water or a cliff): move freely until out,
            // otherwise every direction is blocked and the body can never leave
            _res.x = _px + _mx;
            _res.y = _py + _my;
            _res.moved = point_distance(_x0, _y0, _res.x, _res.y);
            return _res;
        }
    }
    var _steps = max(1, ceil(max(abs(_mx), abs(_my)) / (_r * 0.5)));
    var _sx = _mx / _steps, _sy = _my / _steps;
    for (var _i = 0; _i < _steps; _i++) {
        if (_sx != 0) {
            var _nx = nav__sweep_x(_M, _px, _py, _px + _sx, _r);
            if (_nx != _px + _sx) _res.hit_x = true;
            _px = _nx;
        }
        if (_sy != 0) {
            var _ny = nav__sweep_y(_M, _px, _py, _py + _sy, _r);
            if (_ny != _py + _sy) _res.hit_y = true;
            _py = _ny;
        }
    }
    _res.x = _px;
    _res.y = _py;
    _res.moved = point_distance(_x0, _y0, _px, _py);
    return _res;
}

/// @function nav_circle_free(map, px, py, radius)
/// @returns {Bool} The circle overlaps no blocked tile
function nav_circle_free(_M, _px, _py, _r) {
    if (_M == undefined) _M = map_active();
    if (_M == undefined) return false;
    return !nav__circle_hits(_M, _px, _py, clamp(_r, NAV_R_MIN, NAV_R_MAX));
}

/// True when the circle overlaps a blocked tile.
function nav__circle_hits(_M, _cx, _cy, _r) {
    var _tx0 = floor((_cx - _r) / TILE), _tx1 = floor((_cx + _r - NAV_EPS) / TILE);
    var _ty0 = floor((_cy - _r) / TILE), _ty1 = floor((_cy + _r - NAV_EPS) / TILE);
    var _r2 = _r * _r - NAV_EPS;
    for (var _ty = _ty0; _ty <= _ty1; _ty++) {
        for (var _tx = _tx0; _tx <= _tx1; _tx++) {
            if (map_cost_in(_M, _tx, _ty) < MAP_COST_BLOCKED) continue;
            var _qx = clamp(_cx, _tx * TILE, _tx * TILE + TILE), _qy = clamp(_cy, _ty * TILE, _ty * TILE + TILE);
            if (sqr(_cx - _qx) + sqr(_cy - _qy) < _r2) return true;
        }
    }
    return false;
}

/// x move from cx to nx (|nx - cx| ≤ r / 2): the furthest x along the way where the circle overlaps nothing.
function nav__sweep_x(_M, _cx, _cy, _nx, _r) {
    var _dir = sign(_nx - _cx);
    var _ty0 = floor((_cy - _r) / TILE), _ty1 = floor((_cy + _r - NAV_EPS) / TILE);
    var _tx0 = floor((min(_cx, _nx) - _r) / TILE), _tx1 = floor((max(_cx, _nx) + _r - NAV_EPS) / TILE);
    var _x = _nx;
    for (var _ty = _ty0; _ty <= _ty1; _ty++) {
        var _top = _ty * TILE, _bot = _top + TILE;
        var _dy = (_cy < _top) ? (_top - _cy) : ((_cy > _bot) ? (_cy - _bot) : 0);
        if (_dy >= _r) continue;
        var _w = sqrt(_r * _r - _dy * _dy);
        for (var _tx = _tx0; _tx <= _tx1; _tx++) {
            if (map_cost_in(_M, _tx, _ty) < MAP_COST_BLOCKED) continue;
            var _l = _tx * TILE, _rt = _l + TILE;
            if (_dir > 0) {
                if (_l >= _cx - NAV_EPS) _x = min(_x, max(_cx, _l - _w));
            } else {
                if (_rt <= _cx + NAV_EPS) _x = max(_x, min(_cx, _rt + _w));
            }
        }
    }
    return _x;
}

/// y move (see nav__sweep_x).
function nav__sweep_y(_M, _cx, _cy, _ny, _r) {
    var _dir = sign(_ny - _cy);
    var _tx0 = floor((_cx - _r) / TILE), _tx1 = floor((_cx + _r - NAV_EPS) / TILE);
    var _ty0 = floor((min(_cy, _ny) - _r) / TILE), _ty1 = floor((max(_cy, _ny) + _r - NAV_EPS) / TILE);
    var _y = _ny;
    for (var _tx = _tx0; _tx <= _tx1; _tx++) {
        var _l = _tx * TILE, _rt = _l + TILE;
        var _dx = (_cx < _l) ? (_l - _cx) : ((_cx > _rt) ? (_cx - _rt) : 0);
        if (_dx >= _r) continue;
        var _h = sqrt(_r * _r - _dx * _dx);
        for (var _ty = _ty0; _ty <= _ty1; _ty++) {
            if (map_cost_in(_M, _tx, _ty) < MAP_COST_BLOCKED) continue;
            var _top = _ty * TILE, _bot = _top + TILE;
            if (_dir > 0) {
                if (_top >= _cy - NAV_EPS) _y = min(_y, max(_cy, _top - _h));
            } else {
                if (_bot <= _cy + NAV_EPS) _y = max(_y, min(_cy, _bot + _h));
            }
        }
    }
    return _y;
}

/// Pushes a circle that overlaps solids out (up to 8 passes: smallest-penetration axis of each overlapping tile).
/// Writes res.x / res.y.
function nav__push_out(_M, _cx, _cy, _r, _res) {
    for (var _pass = 0; _pass < 8; _pass++) {
        var _moved = false;
        var _tx0 = floor((_cx - _r) / TILE), _tx1 = floor((_cx + _r - NAV_EPS) / TILE);
        var _ty0 = floor((_cy - _r) / TILE), _ty1 = floor((_cy + _r - NAV_EPS) / TILE);
        for (var _ty = _ty0; _ty <= _ty1; _ty++) {
            for (var _tx = _tx0; _tx <= _tx1; _tx++) {
                if (map_cost_in(_M, _tx, _ty) < MAP_COST_BLOCKED) continue;
                var _l = _tx * TILE, _t = _ty * TILE;
                var _qx = clamp(_cx, _l, _l + TILE), _qy = clamp(_cy, _t, _t + TILE);
                var _ddx = _cx - _qx, _ddy = _cy - _qy;
                var _d2 = _ddx * _ddx + _ddy * _ddy;
                if (_d2 >= _r * _r - NAV_EPS) continue;
                if (_d2 > NAV_EPS) {
                    var _d = sqrt(_d2);
                    var _k = (_r - _d + NAV_EPS) / _d;
                    _cx += _ddx * _k;
                    _cy += _ddy * _k;
                } else {
                    // centre inside the tile: leave through the nearest side
                    var _pl = _cx - _l + _r, _pr = _l + TILE - _cx + _r, _pt = _cy - _t + _r, _pb = _t + TILE - _cy + _r;
                    var _m = min(_pl, _pr, _pt, _pb);
                    if (_m == _pl) _cx -= _pl + NAV_EPS;
                    else if (_m == _pr) _cx += _pr + NAV_EPS;
                    else if (_m == _pt) _cy -= _pt + NAV_EPS;
                    else _cy += _pb + NAV_EPS;
                }
                _moved = true;
            }
        }
        if (!_moved) break;
    }
    _res.x = _cx;
    _res.y = _cy;
}

// =====================================================================================
// Stuck detection
// =====================================================================================

/// @function nav_stuck_create(owner)
/// @description Per-walker stuck state (create once, keep with the walker; no ds / buffers).
/// @returns {Struct}
function nav_stuck_create(_owner) {
    return { owner: string(_owner), ax: -100000, ay: -100000, t: 0, fails: 0, events: 0 };
}

/// @function nav_stuck_reset(S, px, py)
/// @description New path / stopped on purpose: the progress window restarts here.
function nav_stuck_reset(_S, _px, _py) {
    _S.ax = _px;
    _S.ay = _py;
    _S.t = 0;
    _S.fails = 0;
}

/// @function nav_stuck_update(S, px, py, following)
/// @description Call every Step while the walker follows a path (following = false resets). Every nav.stuck_window_s
///              seconds the progress since the window started must be ≥ nav.stuck_progress_tiles tiles; otherwise
///              returns 1 (repath now); after nav.stuck_fails such windows in a row it emits `nav_stuck`
///              {owner, tile_x, tile_y, map_id} and returns 2 (give up / pick another goal).
/// @returns {Real} 0 ok, 1 repath, 2 stuck
function nav_stuck_update(_S, _px, _py, _following) {
    if (!_following) { nav_stuck_reset(_S, _px, _py); return 0; }
    if (_S.ax < -99999) nav_stuck_reset(_S, _px, _py);
    var _C = nav_cfg();
    _S.t += DT;
    if (_S.t + 0.000001 < _C.stuck_s) return 0;
    var _prog = point_distance(_S.ax, _S.ay, _px, _py);
    _S.ax = _px;
    _S.ay = _py;
    _S.t = 0;
    if (_prog >= _C.stuck_tiles * TILE) { _S.fails = 0; return 0; }
    _S.fails += 1;
    if (_S.fails < _C.stuck_fails) return 1;
    _S.fails = 0;
    _S.events += 1;
    var _p = evt_scratch();
    _p.owner = _S.owner;
    _p.tile_x = floor(_px / TILE);
    _p.tile_y = floor(_py / TILE);
    _p.map_id = world_maps_current_id();
    evt_emit("nav_stuck", _p);
    return 2;
}

// =====================================================================================
// Tile line of sight (Step 16: interaction selection; reusable by AI)
// =====================================================================================

/// @function nav_los_tiles(M, ax, ay, bx, by, ix0, iy0, ix1, iy1)
/// @description Thin line of sight between two world px points over tiles (Amanatides-Woo walk through every tile the
///              segment touches): false if a SOLID tile (wall, closed door, rock, cliff) lies on it. The start tile and
///              the inclusive tile rect ix0..ix1 x iy0..iy1 (the target's own tile / footprint) are ignored; pass
///              ix0 > ix1 to ignore nothing. Water does not block sight. Tiles outside the map block. No allocation.
///              Cost: one map_get_flags per tile crossed (a 24 px ray crosses <= 4 tiles).
/// @returns {Bool}
function nav_los_tiles(_M, _ax, _ay, _bx, _by, _ix0, _iy0, _ix1, _iy1) {
    if (_M == undefined) return false;
    var _tx = floor(_ax / TILE), _ty = floor(_ay / TILE);
    var _gx = floor(_bx / TILE), _gy = floor(_by / TILE);
    var _dx = _bx - _ax, _dy = _by - _ay;
    var _sx = (_dx > 0) ? 1 : ((_dx < 0) ? -1 : 0);
    var _sy = (_dy > 0) ? 1 : ((_dy < 0) ? -1 : 0);
    var _tdx = (_sx != 0) ? abs(TILE / _dx) : infinity;
    var _tdy = (_sy != 0) ? abs(TILE / _dy) : infinity;
    var _tmx = (_sx > 0) ? (((_tx + 1) * TILE - _ax) / _dx) : ((_sx < 0) ? ((_tx * TILE - _ax) / _dx) : infinity);
    var _tmy = (_sy > 0) ? (((_ty + 1) * TILE - _ay) / _dy) : ((_sy < 0) ? ((_ty * TILE - _ay) / _dy) : infinity);
    var _guard = abs(_gx - _tx) + abs(_gy - _ty) + 2;
    while (_guard > 0) {
        _guard -= 1;
        if (_tx == _gx && _ty == _gy) return true;
        if (_tmx < _tmy) { _tmx += _tdx; _tx += _sx; }
        else { _tmy += _tdy; _ty += _sy; }
        var _ign = (_tx >= _ix0 && _tx <= _ix1 && _ty >= _iy0 && _ty <= _iy1);
        if (!_ign && (map_get_flags(_M, _tx, _ty) & MAP_F_SOLID) != 0) return false;
    }
    return true;
}
