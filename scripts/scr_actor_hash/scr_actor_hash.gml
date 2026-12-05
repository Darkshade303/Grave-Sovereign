// scr_actor_hash (IDE folder Actors) — Step 15: spatial hash per map (64 px cells, Active + Near actors only, an
// actor changes bucket only when it crosses a cell), the radius / rect / nearest queries, and the tier rule.
// Queries fill a caller-supplied reusable array and return a count: no allocation once the array is big enough.
// Order is deterministic: distance (from the query point / rect centre), then id. Docs: docs/systems/actors.md.
//
// Match rules (the brute-force selftest uses the same predicates):
//   radius:  point_distance(query, centre) <= r + actor.radius   (the body touches the query circle)
//   rect:    the body circle overlaps the rect [x0, x1] x [y0, y1]
//   nearest: like radius with r = max_dist; the smallest centre distance wins, ties by id
// The searched cell range is widened by the largest registered radius (actors.max_radius), so a big body whose
// centre sits in a neighbouring cell is never missed.

// =====================================================================================
// Hash membership
// =====================================================================================

function actor__hash_add(_a) {
    if (_a.in_hash) return;
    var _A = global.__actor;
    var _R = actor__mapreg(_a.map_id);
    var _cs = _A.cfg.cell;
    _a.cell_key = actor__key(floor(_a.pos_x / _cs), floor(_a.pos_y / _cs));
    actor__bucket_add(_R.cells, _a.cell_key, _a, 3);
    _a.in_hash = true;
}

function actor__hash_remove(_a) {
    if (!_a.in_hash) return;
    var _R = global.__actor.maps[$ _a.map_id];
    if (_R != undefined) actor__bucket_remove(_R.cells, _a.cell_key, _a, 3);
    _a.cell_key = -1;
    _a.in_hash = false;
}

// =====================================================================================
// Tiers (temporary distance rule, design §16; TODO(step-45): the Sim LOD manager decides)
// =====================================================================================

/// @function actor__set_tier(actor, tier)
/// @description Changes the tier and the hash membership (Active / Near in the hash, Far out). Entering Near gets a
///              phase from the id so ~1/6 of the Near actors tick each frame; leaving Far restarts the tick clock
///              (no catch-up jump: the actor resumes where it froze).
function actor__set_tier(_a, _t) {
    if (_a.tier == _t) return;
    var _A = global.__actor;
    var _from = _a.tier;
    _a.tier = _t;
    if (_t == ActorTier.FAR) {
        actor__hash_remove(_a);
        _a.abstract_frame = _A.frame;
    } else {
        actor__hash_add(_a);
        if (_from == ActorTier.FAR) _a.last_tick = _A.frame;
        if (_t == ActorTier.NEAR) _a.last_tick = _A.frame - (_a.aid mod _A.cfg.near_period);
        _a.starved = false;
    }
}

/// Distance-to-reference tier with 10 % hysteresis. The player is always Active.
function actor__tier_for(_a, _d) {
    if (_a.kind == ActorKind.PLAYER) return ActorTier.ACTIVE;
    var _C = global.__actor.cfg;
    var _act = _C.active_px, _near = _C.near_px, _h = 1 + _C.hyst;
    switch (_a.tier) {
        case ActorTier.ACTIVE:
            if (_d <= _act * _h) return ActorTier.ACTIVE;
            return (_d <= _near * _h) ? ActorTier.NEAR : ActorTier.FAR;
        case ActorTier.NEAR:
            if (_d <= _act) return ActorTier.ACTIVE;
            return (_d <= _near * _h) ? ActorTier.NEAR : ActorTier.FAR;
        default:
            if (_d <= _act) return ActorTier.ACTIVE;
            return (_d <= _near) ? ActorTier.NEAR : ActorTier.FAR;
    }
}

/// Re-evaluates an actor's tier against the reference point (current map only; others are Far).
function actor__tier_eval(_a) {
    var _A = global.__actor;
    if (_a.map_id != _A.cur_map) { actor__set_tier(_a, ActorTier.FAR); return; }
    actor__set_tier(_a, actor__tier_for(_a, point_distance(_a.pos_x, _a.pos_y, _A.ref_x, _A.ref_y)));
}

/// New / moved actor: first tier (current map: by distance, else Far).
function actor__tier_init(_a) {
    _a.tier = ActorTier.FAR;
    _a.in_hash = false;
    actor__tier_eval(_a);
}

// =====================================================================================
// Queries
// =====================================================================================

/// Shared filter test. rel_from = actor struct or undefined.
function actor__q_pass(_a, _kind_mask, _exclude, _alive_only, _rel_from, _rel_mask) {
    if (_a.pending || _a.aid == _exclude) return false;
    if (_alive_only && !_a.alive) return false;
    if (((1 << _a.kind) & _kind_mask) == 0) return false;
    if (_rel_from != undefined && ((1 << actor_relation(_rel_from, _a)) & _rel_mask) == 0) return false;
    return true;
}

/// Inserts (a, d) into out / dist keeping (d, aid) ascending. Returns the new count.
function actor__q_insert(_out, _dist, _n, _a, _d) {
    var _i = _n;
    while (_i > 0) {
        var _pd = _dist[_i - 1];
        if (_pd < _d || (_pd == _d && _out[_i - 1].aid < _a.aid)) break;
        _out[@ _i] = _out[_i - 1];
        _dist[@ _i] = _pd;
        _i -= 1;
    }
    _out[@ _i] = _a;
    _dist[@ _i] = _d;
    return _n + 1;
}

/// Grows the shared distance scratch (rare; only when a query returns more results than ever before).
function actor__q_dist(_need) {
    var _A = global.__actor;
    if (array_length(_A.q_d) < _need) array_resize(_A.q_d, _need * 2);
    return _A.q_d;
}

/// @function actor_query_radius(map_id, x, y, r, out, [kind_mask], [exclude_aid], [alive_only], [rel_from_aid], [rel_mask])
/// @description Actors (Active / Near, in the hash) whose body touches the circle (x, y, r), nearest first (ties by
///              id), written to out[0..n-1] (out grows only if too small). Filters: kind_mask (bits 1 << ActorKind,
///              ACTOR_KIND_ALL), exclude_aid (-1 none), alive_only (true), rel_from_aid + rel_mask (bits 1 << ActorRel
///              of rel_from towards the candidate; -1 = no relation filter). Results are live references: use them
///              now, store aid.
/// @returns {Real} Count
function actor_query_radius(_map_id, _x, _y, _r, _out, _kind_mask = ACTOR_KIND_ALL, _exclude = -1, _alive_only = true, _rel_from_aid = -1, _rel_mask = ACTOR_REL_ALL) {
    var _A = global.__actor;
    var _t0 = get_timer();
    var _R = _A.maps[$ _map_id];
    var _n = 0;
    if (_R != undefined && _r >= 0) {
        var _rel = (_rel_from_aid >= 0) ? actor_get(_rel_from_aid) : undefined;
        var _cs = _A.cfg.cell;
        var _reach = _r + _A.max_radius;
        var _cx0 = floor((_x - _reach) / _cs), _cx1 = floor((_x + _reach) / _cs);
        var _cy0 = floor((_y - _reach) / _cs), _cy1 = floor((_y + _reach) / _cs);
        var _cells = _R.cells;
        var _dist = _A.q_d;
        for (var _cy = _cy0; _cy <= _cy1; _cy++) {
            for (var _cx = _cx0; _cx <= _cx1; _cx++) {
                var _arr = ds_map_find_value(_cells, actor__key(_cx, _cy));
                if (_arr == undefined) continue;
                var _m = array_length(_arr);
                for (var _i = 0; _i < _m; _i++) {
                    var _a = _arr[_i];
                    var _d = point_distance(_x, _y, _a.pos_x, _a.pos_y);
                    if (_d > _r + _a.radius) continue;
                    if (!actor__q_pass(_a, _kind_mask, _exclude, _alive_only, _rel, _rel_mask)) continue;
                    if (_n + 1 >= array_length(_dist)) _dist = actor__q_dist(_n + 2);
                    _n = actor__q_insert(_out, _dist, _n, _a, _d);
                }
            }
        }
    }
    actor__q_stat(_t0);
    return _n;
}

/// @function actor_query_rect(map_id, x0, y0, x1, y1, out, [kind_mask], [exclude_aid], [alive_only], [rel_from_aid], [rel_mask])
/// @description Actors (in the hash) whose body overlaps the rect, ordered by distance from the rect centre, then id.
/// @returns {Real} Count
function actor_query_rect(_map_id, _x0, _y0, _x1, _y1, _out, _kind_mask = ACTOR_KIND_ALL, _exclude = -1, _alive_only = true, _rel_from_aid = -1, _rel_mask = ACTOR_REL_ALL) {
    var _A = global.__actor;
    var _t0 = get_timer();
    var _R = _A.maps[$ _map_id];
    var _n = 0;
    if (_R != undefined && _x1 >= _x0 && _y1 >= _y0) {
        var _rel = (_rel_from_aid >= 0) ? actor_get(_rel_from_aid) : undefined;
        var _cs = _A.cfg.cell;
        var _mr = _A.max_radius;
        var _mx = (_x0 + _x1) * 0.5, _my = (_y0 + _y1) * 0.5;
        var _cx0 = floor((_x0 - _mr) / _cs), _cx1 = floor((_x1 + _mr) / _cs);
        var _cy0 = floor((_y0 - _mr) / _cs), _cy1 = floor((_y1 + _mr) / _cs);
        var _cells = _R.cells;
        var _dist = _A.q_d;
        for (var _cy = _cy0; _cy <= _cy1; _cy++) {
            for (var _cx = _cx0; _cx <= _cx1; _cx++) {
                var _arr = ds_map_find_value(_cells, actor__key(_cx, _cy));
                if (_arr == undefined) continue;
                var _m = array_length(_arr);
                for (var _i = 0; _i < _m; _i++) {
                    var _a = _arr[_i];
                    var _qx = clamp(_a.pos_x, _x0, _x1), _qy = clamp(_a.pos_y, _y0, _y1);
                    if (sqr(_a.pos_x - _qx) + sqr(_a.pos_y - _qy) > _a.radius * _a.radius) continue;
                    if (!actor__q_pass(_a, _kind_mask, _exclude, _alive_only, _rel, _rel_mask)) continue;
                    if (_n + 1 >= array_length(_dist)) _dist = actor__q_dist(_n + 2);
                    _n = actor__q_insert(_out, _dist, _n, _a, point_distance(_mx, _my, _a.pos_x, _a.pos_y));
                }
            }
        }
    }
    actor__q_stat(_t0);
    return _n;
}

/// @function actor_query_nearest(map_id, x, y, max_dist, [kind_mask], [exclude_aid], [alive_only], [rel_from_aid], [rel_mask])
/// @description Nearest actor (in the hash) whose body touches the circle (x, y, max_dist); ties by id.
/// @returns {Struct|Undefined}
function actor_query_nearest(_map_id, _x, _y, _max, _kind_mask = ACTOR_KIND_ALL, _exclude = -1, _alive_only = true, _rel_from_aid = -1, _rel_mask = ACTOR_REL_ALL) {
    var _A = global.__actor;
    var _t0 = get_timer();
    var _R = _A.maps[$ _map_id];
    var _best = undefined, _bd = infinity;
    if (_R != undefined && _max >= 0) {
        var _rel = (_rel_from_aid >= 0) ? actor_get(_rel_from_aid) : undefined;
        var _cs = _A.cfg.cell;
        var _reach = _max + _A.max_radius;
        var _cx0 = floor((_x - _reach) / _cs), _cx1 = floor((_x + _reach) / _cs);
        var _cy0 = floor((_y - _reach) / _cs), _cy1 = floor((_y + _reach) / _cs);
        var _cells = _R.cells;
        for (var _cy = _cy0; _cy <= _cy1; _cy++) {
            for (var _cx = _cx0; _cx <= _cx1; _cx++) {
                var _arr = ds_map_find_value(_cells, actor__key(_cx, _cy));
                if (_arr == undefined) continue;
                var _m = array_length(_arr);
                for (var _i = 0; _i < _m; _i++) {
                    var _a = _arr[_i];
                    var _d = point_distance(_x, _y, _a.pos_x, _a.pos_y);
                    if (_d > _max + _a.radius) continue;
                    if (_d > _bd || (_d == _bd && _a.aid > _best.aid)) continue;
                    if (!actor__q_pass(_a, _kind_mask, _exclude, _alive_only, _rel, _rel_mask)) continue;
                    _best = _a;
                    _bd = _d;
                }
            }
        }
    }
    actor__q_stat(_t0);
    return _best;
}

function actor__q_stat(_t0) {
    var _A = global.__actor;
    _A.queries_frame += 1;
    _A.query_us += get_timer() - _t0;
    _A.query_n += 1;
}
