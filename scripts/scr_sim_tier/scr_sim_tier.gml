// scr_sim_tier (IDE folder Sim) — Step 45 part A: the tier rules (pure), the 10 Hz tier pass and the over-budget
// ladder. Docs: docs/systems/sim.md. ActorTier: ACTIVE 0 < NEAR 1 < FAR 2.

/// @function sim_tier_by_distance(cur, d, active, near, hyst)
/// @description Promote at R, demote at hyst x R. Pure.
/// @returns {Real} ActorTier
function sim_tier_by_distance(_cur, _d, _active, _near, _hyst) {
    if (_d <= ((_cur == ActorTier.ACTIVE) ? _active * _hyst : _active)) return ActorTier.ACTIVE;
    return (_d <= ((_cur == ActorTier.FAR) ? _near : _near * _hyst)) ? ActorTier.NEAR : ActorTier.FAR;
}

/// @function sim_want_tier(cur, d, in_view, pinned, max_tier, dwell_ok, active, near, hyst)
/// @description The tier an actor should have, before the Active cap. max_tier is the best tier allowed. Pure.
/// @returns {Real} ActorTier
function sim_want_tier(_cur, _d, _in_view, _pinned, _max_tier, _dwell_ok, _active, _near, _hyst) {
    var _want = _in_view ? ActorTier.ACTIVE : sim_tier_by_distance(_cur, _d, _active, _near, _hyst);
    if (_pinned && _want > _cur) _want = _cur;
    if (_want != _cur && !_dwell_ok) _want = _cur;
    return max(_want, _max_tier);
}

/// @function sim_priority_row(is_player, is_minion, pinned, in_view)
/// @returns {Real} 0 player, 1 the player's minions, 2 pinned, 3 on screen, 4 the rest. Pure.
function sim_priority_row(_player, _minion, _pinned, _in_view) {
    if (_player) return 0;
    if (_minion) return 1;
    if (_pinned) return 2;
    return _in_view ? 3 : 4;
}

/// @function sim_cap_sort(list)
/// @description Sorts Active candidates ({prio, d_ref, aid}) by row, then distance, then id. The first
///              sim.cap_active stay Active, the rest run as Near. Pure.
function sim_cap_sort(_list) {
    array_sort(_list, function(_a, _b) {
        if (_a.prio != _b.prio) return sign(_a.prio - _b.prio);
        if (_a.d_ref != _b.d_ref) return sign(_a.d_ref - _b.d_ref);
        return sign(_a.aid - _b.aid);
    });
}

/// @function sim_degrade_step(state, ms, budget)
/// @description 30 frames over budget climbs one level, 120 frames under 75 % comes back down.
///              Levels: 1 Far slice at its floor, 2 Near at 5 Hz, 3 the farthest Near agents lose their bodies.
///              Active is never skipped. Pure on `state` {level, over, under}.
function sim_degrade_step(_D, _ms, _budget) {
    if (_ms > _budget) {
        _D.under = 0;
        _D.over += 1;
        if (_D.over >= 30) { _D.over = 0; _D.level = min(3, _D.level + 1); }
    } else if (_ms < _budget * 0.75) {
        _D.over = 0;
        _D.under += 1;
        if (_D.under >= 120) { _D.under = 0; _D.level = max(0, _D.level - 1); }
    } else {
        _D.over = 0;
        _D.under = 0;
    }
}

/// @function sim_percentile(ring, n, q, scratch)
/// @returns {Real} The q quantile (0..1) of the first n entries
function sim_percentile(_ring, _n, _q, _scratch) {
    if (_n <= 0) return 0;
    array_resize(_scratch, _n);
    array_copy(_scratch, 0, _ring, 0, _n);
    array_sort(_scratch, true);
    return _scratch[clamp(ceil(_q * _n) - 1, 0, _n - 1)];
}

/// True while the actor is fighting (counts as the in_combat pin).
function sim__fighting(_a) {
    return _a.cb != undefined && _a.cb.in_combat_t < 5;
}

/// @function sim_tier_pass(forced)
/// @description 10 Hz. Looks only at the actors of the current map and the agents in the chunks around the reference
///              point; never at every agent. forced (teleport, map change, load) ignores the dwell time.
function sim_tier_pass(_forced) {
    var _S = global.__sim;
    var _A = global.__actor;
    var _C = _S.cfg;
    _S.pass_no += 1;
    array_resize(_S.mat_q, 0);
    array_resize(_S.demat_q, 0);
    _S.mat_head = 0;
    _S.demat_head = 0;
    var _frame = _A.frame;
    var _rx = _A.ref_x, _ry = _A.ref_y;
    var _vx = cam_view_x(), _vy = cam_view_y();

    // 1) bodies that vanished, died, left the map or may no longer be seen
    for (var _i = array_length(_S.bodies) - 1; _i >= 0; _i--) {
        var _g = _S.bodies[_i];
        var _src = _S.sources[$ _g.source];
        var _b = actor_get(_g.aid);
        if (_b == undefined || !_b.alive) {
            if (_src[$ "gone"] != undefined) { _src.gone(_g); sim_agent_remove(_g.aid, false); }
            else if (_g.dead || !_src.valid(_g)) sim_agent_remove(_g.aid, false);
            else { sim__body_drop(_S, _g); sim__far_schedule(_S, _g, clock_total()); }
        } else if (_b.map_id != _A.cur_map || !_src.allowed(_g)) {
            array_push(_S.demat_q, _g);
        } else {
            sim__agent_move(_g, _b.map_id, floor(_b.pos_x), floor(_b.pos_y));
            sim__body_action(_g, _b, clock_total());
        }
    }

    // 2) tiers of every actor on the current map
    var _R = _A.maps[$ _A.cur_map];
    if (_R == undefined) return;
    var _list = _R.list;
    var _act = _S.act;
    array_resize(_act, 0);
    for (var _k = 0; _k < array_length(_list); _k++) {
        var _a = _list[_k];
        if (_a.pending) continue;
        var _d = point_distance(_a.pos_x, _a.pos_y, _rx, _ry);
        var _m = _C.view_margin * ((_a.tier == ActorTier.ACTIVE) ? 1.5 : 1);
        var _view = _a.pos_x >= _vx - _m && _a.pos_x <= _vx + VIEW_W + _m && _a.pos_y >= _vy - _m && _a.pos_y <= _vy + VIEW_H + _m;
        var _player = (_a.kind == ActorKind.PLAYER);
        var _minion = (_a.kind == ActorKind.MINION);
        var _pinned = _a.pins != 0 || sim__fighting(_a);
        var _want = ActorTier.ACTIVE;
        if (!_player) {
            _want = sim_want_tier(_a.tier, _d, _view, _pinned, _a.max_tier, _forced || _frame - _a.tier_frame >= _C.dwell,
                _C.active, _C.near, _C.hyst);
            if (_minion) _want = min(_want, ActorTier.NEAR);       // the player's minions are never abstract
        }
        if (_want == ActorTier.ACTIVE) {
            _a.prio = sim_priority_row(_player, _minion, _pinned, _view);
            _a.d_ref = (_a.tier == ActorTier.ACTIVE) ? _d * 0.9 : _d;      // holders keep their slot against near ties
            array_push(_act, _a);
        } else actor__set_tier(_a, _want);
    }
    var _n = array_length(_act);
    if (_n > _C.cap_active) sim_cap_sort(_act);
    for (var _q = 0; _q < _n; _q++) actor__set_tier(_act[_q], (_q < _C.cap_active) ? ActorTier.ACTIVE : ActorTier.NEAR);

    // 3) bodies that are now Far lose them
    var _near_bodies = _S.near_b;
    array_resize(_near_bodies, 0);
    for (var _j = 0; _j < array_length(_S.bodies); _j++) {
        var _h = _S.bodies[_j];
        var _e = actor_get(_h.aid);
        if (_e == undefined || _e.map_id != _A.cur_map) continue;
        _h.d = point_distance(_e.pos_x, _e.pos_y, _rx, _ry);
        if (_e.tier == ActorTier.FAR) array_push(_S.demat_q, _h);
        else if (_e.tier == ActorTier.NEAR && _e.pins == 0 && !sim__fighting(_e)) array_push(_near_bodies, _h);
    }
    var _by_d = function(_a, _b) { return (_a.d != _b.d) ? sign(_a.d - _b.d) : sign(_a.aid - _b.aid); };
    var _starved = (_S.degrade.level >= 3);
    if (_starved) {                                                  // last rung: drop the farthest Near bodies
        array_sort(_near_bodies, _by_d);
        for (var _w = array_length(_near_bodies) - 1; _w >= max(0, array_length(_near_bodies) - 4); _w--) array_push(_S.demat_q, _near_bodies[_w]);
    }

    // 4) Far agents close enough for a body (chunks around the reference point: buckets and passing lists)
    var _cand = _S.cand;
    array_resize(_cand, 0);
    var _reach = ceil(_C.near / CHUNK_PX);
    var _cx = floor(_rx / CHUNK_PX), _cy = floor(_ry / CHUNK_PX);
    var _limit = _starved ? _C.active : _C.near;
    for (var _y = _cy - _reach; _y <= _cy + _reach; _y++) {
        for (var _x = _cx - _reach; _x <= _cx + _reach; _x++) {
            var _key = actor__key(_x, _y);
            for (var _pass = 0; _pass < 2; _pass++) {
                var _L = ds_map_find_value((_pass == 0) ? _R.agents : _R.passing, _key);
                if (_L == undefined) continue;
                for (var _t = 0; _t < array_length(_L); _t++) {
                    var _c = _L[_t];
                    if (_c.body || _c.dead || _c.stamp == _S.pass_no) continue;
                    _c.stamp = _S.pass_no;
                    if (!_forced && _frame - _c.t_frame < _C.dwell) continue;
                    array_push(_cand, _c);
                }
            }
        }
    }
    // distances after the buckets have been read (syncing a traveller moves it to another bucket)
    var _keep = 0, _now = clock_total();
    for (var _m2 = 0; _m2 < array_length(_cand); _m2++) {
        var _e2 = _cand[_m2];
        sim_agent_sync_pos(_e2, _now);
        _e2.d = point_distance(_e2.px, _e2.py, _rx, _ry);
        if (_e2.d <= _limit) { _cand[_keep] = _e2; _keep += 1; }
    }
    array_resize(_cand, _keep);
    array_sort(_cand, _by_d);

    // 5) sources with a body cap: the nearest keep or get the places (holders are favoured)
    var _queue = _S.mat_q;
    for (var _s = 0; _s < array_length(_S.source_names); _s++) {
        var _name = _S.source_names[_s];
        var _cap = _S.sources[$ _name].cap;
        if (_cap < 0) continue;
        var _pool = _S.pool_src;
        array_resize(_pool, 0);
        for (var _u = 0; _u < array_length(_S.bodies); _u++) {
            var _o = _S.bodies[_u];
            if (_o.source != _name) continue;
            _o.d *= 0.85;
            array_push(_pool, _o);
        }
        for (var _v = 0; _v < array_length(_cand); _v++) if (_cand[_v].source == _name) array_push(_pool, _cand[_v]);
        array_sort(_pool, _by_d);
        for (var _z = 0; _z < array_length(_pool); _z++) {
            var _p = _pool[_z];
            if (_z < _cap) { if (!_p.body) array_push(_queue, _p); }
            else if (_p.body) array_push(_S.demat_q, _p);
        }
    }
    for (var _f = 0; _f < array_length(_cand); _f++) if (_S.sources[$ _cand[_f].source].cap < 0) array_push(_queue, _cand[_f]);
    array_sort(_queue, _by_d);
}
