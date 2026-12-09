// scr_ai_sense (IDE folder AI) — Step 21: line of sight, vision, hearing, packs and morale. Docs: docs/systems/ai.md.

// =====================================================================================
// Line of sight
// =====================================================================================

/// @function ai_los(M, ax, ay, bx, by)
/// @description Tile ray between two px points. Symmetric (the end points are put in a fixed order) and without
///              diagonal corner-cutting (a ray through a corner needs both side tiles free). The two end tiles are
///              ignored, solid tiles and off-map block. No allocation.
/// @returns {Bool}
function ai_los(_M, _ax, _ay, _bx, _by) {
    if (_M == undefined) return false;
    if (_bx < _ax || (_bx == _ax && _by < _ay)) {
        var _t = _ax; _ax = _bx; _bx = _t;
        _t = _ay; _ay = _by; _by = _t;
    }
    var _tx = floor(_ax / TILE), _ty = floor(_ay / TILE);
    var _gx = floor(_bx / TILE), _gy = floor(_by / TILE);
    if (_tx < 0 || _ty < 0 || _gx < 0 || _gy < 0 || _tx >= _M.w || _ty >= _M.h || _gx >= _M.w || _gy >= _M.h) return false;
    var _dx = _bx - _ax, _dy = _by - _ay;
    var _sx = sign(_dx), _sy = sign(_dy);
    var _tdx = (_sx != 0) ? abs(TILE / _dx) : infinity;
    var _tdy = (_sy != 0) ? abs(TILE / _dy) : infinity;
    var _tmx = (_sx > 0) ? (((_tx + 1) * TILE - _ax) / _dx) : ((_sx < 0) ? ((_tx * TILE - _ax) / _dx) : infinity);
    var _tmy = (_sy > 0) ? (((_ty + 1) * TILE - _ay) / _dy) : ((_sy < 0) ? ((_ty * TILE - _ay) / _dy) : infinity);
    var _guard = abs(_gx - _tx) + abs(_gy - _ty) + 2;
    while (_guard > 0) {
        _guard -= 1;
        if (_tx == _gx && _ty == _gy) return true;
        if (abs(_tmx - _tmy) < 0.000001) {
            if (ai__blocks(_M, _tx + _sx, _ty, _gx, _gy) || ai__blocks(_M, _tx, _ty + _sy, _gx, _gy)) return false;
            _tmx += _tdx; _tx += _sx;
            _tmy += _tdy; _ty += _sy;
        } else if (_tmx < _tmy) { _tmx += _tdx; _tx += _sx; }
        else { _tmy += _tdy; _ty += _sy; }
        if (_tx == _gx && _ty == _gy) return true;
        if (ai__blocks(_M, _tx, _ty, _gx, _gy)) return false;
    }
    return true;
}

function ai__blocks(_M, _tx, _ty, _gx, _gy) {
    if (_tx == _gx && _ty == _gy) return false;
    return (map_get_flags(_M, _tx, _ty) & MAP_F_SOLID) != 0;
}

/// Budgeted ray from a monster to a target: over the per-frame cap the last answer is reused.
function ai__ray(_a, _m, _t) {
    var _G = global.__ai;
    if (_G.rays >= _G.cfg.los_cap) return _m.los;
    _G.rays += 1;
    _m.los = ai_los(ai__map(_a), _a.pos_x, _a.pos_y, _t.pos_x, _t.pos_y);
    return _m.los;
}

/// @function ai_cone_test(dx, dy, facing_deg, sight, near_px, half_deg)
/// @description Pure vision shape: inside near_px in any direction, else inside sight and the facing cone.
/// @returns {Bool}
function ai_cone_test(_dx, _dy, _face, _sight, _near, _half) {
    var _d2 = _dx * _dx + _dy * _dy;
    if (_d2 <= _near * _near) return true;
    if (_d2 > _sight * _sight) return false;
    return abs(angle_difference(point_direction(0, 0, _dx, _dy), _face)) <= _half;
}

function ai__facing_deg(_a) {
    switch (_a.facing) {
        case ActorFacing.RIGHT: return 0;
        case ActorFacing.UP: return 90;
        case ActorFacing.LEFT: return 180;
    }
    return 270;
}

/// Can this monster see t now? Near tier: distance + ray only (no cone).
function ai__sees(_a, _m, _t) {
    var _G = global.__ai;
    var _C = _G.cfg;
    var _sight = _m.sight * _G.vision_mult;                       // TODO(step-58): x stealth multiplier of t
    var _dx = _t.pos_x - _a.pos_x, _dy = _t.pos_y - _a.pos_y;
    if (_a.tier == ActorTier.ACTIVE) {
        if (!ai_cone_test(_dx, _dy, ai__facing_deg(_a), _sight, _C.near_aware_px, _C.cone_half_deg)) return false;
    } else if (_dx * _dx + _dy * _dy > _sight * _sight) return false;
    return ai__ray(_a, _m, _t);
}

/// May a target be attacked by this monster at all?
function ai__valid_target(_a, _t) {
    if (_t != undefined && _t.kind == ActorKind.NPC && ai_npc_downed(_t)) return false;      // Step 47: a downed adventurer is left alone
    return _t != undefined && _t != _a && _t.alive && !_t.pending && _t.map_id == _a.map_id && actor_relation(_a, _t) == ActorRel.HOSTILE;
}

/// Nearest visible hostile among the hero, NPCs and minions (the lists of possible prey are short).
function ai__scan(_a, _m) {
    var _G = global.__ai;
    var _best = undefined, _bd = infinity;
    var _h = (_a.map_id == ACTOR_SELFTEST_MAP) ? actor_get(_G.test_hero) : actor_player_hero();
    if (ai__valid_target(_a, _h) && ai__sees(_a, _m, _h)) { _best = _h; _bd = point_distance(_a.pos_x, _a.pos_y, _h.pos_x, _h.pos_y); }
    var _kinds = (combat_status_find(_a, "charmed") >= 0) ? 4 : 2;       // Step 47: possessed creatures hunt their own
    for (var _k = 0; _k < _kinds; _k++) {
        var _l = actor_list_kind((_k == 0) ? ActorKind.NPC : ((_k == 1) ? ActorKind.MINION : ((_k == 2) ? ActorKind.MONSTER : ActorKind.ANIMAL)));
        var _n = array_length(_l);
        for (var _i = 0; _i < _n; _i++) {
            var _t = _l[_i];
            if (!ai__valid_target(_a, _t)) continue;
            var _d = point_distance(_a.pos_x, _a.pos_y, _t.pos_x, _t.pos_y);
            if (_d < _bd && ai__sees(_a, _m, _t)) { _best = _t; _bd = _d; }
        }
    }
    return _best;
}

// =====================================================================================
// Hearing and deaths (one global listener each; monsters found through the spatial hash)
// =====================================================================================

function ai__on_noise(_p) {
    var _G = global.__ai;
    if (!_G.on) return;
    var _src = actor_get(_p.source_id);
    // monsters ignore their own kind, and one source is heard once per 0.25 s: skip the (crowd-sized) query
    if (_src != undefined && _src.kind == ActorKind.MONSTER) return;
    if (_p.source_id == _G.noise_src && _G.frame - _G.noise_frame < 15) return;
    _G.noise_src = _p.source_id;
    _G.noise_frame = _G.frame;
    var _map = (_src != undefined) ? _src.map_id : actor_current_map_id();
    if (_map == "") return;
    var _q = _G.q;
    var _n = actor_query_radius(_map, _p.pos_x, _p.pos_y, _p.radius * 1.5, _q, ACTOR_KIND_ALL);
    for (var _i = 0; _i < _n; _i++) {
        var _a = _q[_i];
        var _m = ai_component(_a);
        if (_m == undefined || _a.aid == _p.source_id || !_a.alive) continue;
        if (_src != undefined && actor_faction_of(_src) == actor_faction_of(_a)) continue;
        if (_m.never) continue;
        if (point_distance(_a.pos_x, _a.pos_y, _p.pos_x, _p.pos_y) > _p.radius * _m.hear) continue;
        ai_investigate(_a, _p.pos_x, _p.pos_y);
    }
}

function ai__on_killed(_p) {
    var _G = global.__ai;
    var _v = actor_get(_p.victim_id);
    var _q = _G.q;
    var _n = actor_query_radius(_p.map_id, _p.pos_x, _p.pos_y, _G.cfg.morale_radius_px, _q, ACTOR_KIND_ALL);
    for (var _i = 0; _i < _n; _i++) {
        var _a = _q[_i];
        var _m = ai_component(_a);
        if (_m == undefined || _a.aid == _p.victim_id || !_a.alive) continue;
        if (_v != undefined && actor_faction_of(_v) != actor_faction_of(_a)) continue;
        _m.morale = max(0, _m.morale - _G.cfg.morale_ally_death);
    }
}

// =====================================================================================
// Packs
// =====================================================================================

/// @function ai_pack_create(actors)
/// @description Makes the given monsters one pack (shared blackboard; members are ids).
/// @returns {Struct} The pack
function ai_pack_create(_list) {
    var _P = { members: [], target: -1, lkx: 0, lky: 0 };
    for (var _i = 0; _i < array_length(_list); _i++) {
        var _m = ai_component(_list[_i]);
        if (_m == undefined) continue;
        array_push(_P.members, _list[_i].aid);
        _m.pack = _P;
    }
    return _P;
}

/// @function ai_pack_join(pack, actor)
function ai_pack_join(_P, _a) {
    var _m = ai_component(_a);
    if (_m == undefined) return;
    if (array_get_index(_P.members, _a.aid) < 0) array_push(_P.members, _a.aid);
    _m.pack = _P;
}

/// One hop: members within this monster's alert radius chase (clear ray) or investigate.
function ai__pack_alert(_a, _m, _radius) {
    var _P = _m.pack;
    if (_P == undefined || _radius <= 0) return;
    var _t = actor_get(_m.target);
    for (var _i = 0; _i < array_length(_P.members); _i++) {
        var _o = actor_get(_P.members[_i]);
        if (_o == undefined || _o == _a || !_o.alive) continue;
        var _om = ai_component(_o);
        if (_om == undefined || ai_is_engaged(_om)) continue;
        if (point_distance(_a.pos_x, _a.pos_y, _o.pos_x, _o.pos_y) > _radius) continue;
        if (ai__valid_target(_o, _t) && ai__ray(_o, _om, _t)) ai_engage(_o, _t);
        else ai_investigate(_o, _P.lkx, _P.lky);
    }
}

// =====================================================================================
// Morale
// =====================================================================================

/// @function ai_morale_value(morale, hp_frac, outnumbered, penalty)
/// @description Pure: stored morale (ally deaths) minus the penalties for low health and being outnumbered.
/// @returns {Real}
function ai_morale_value(_morale, _hpf, _outnumbered, _pen) {
    return _morale - ((_hpf < 0.5) ? _pen : 0) - (_outnumbered ? _pen : 0);
}

/// Hostiles near the monster outnumber it and its friends.
function ai__outnumbered(_a) {
    var _G = global.__ai;
    var _q = _G.q;
    var _n = actor_query_radius(_a.map_id, _a.pos_x, _a.pos_y, _G.cfg.outnumber_radius_px, _q, ACTOR_KIND_ALL);
    var _foes = 0, _friends = 0;
    for (var _i = 0; _i < _n; _i++) {
        var _o = _q[_i];
        if (!_o.alive) continue;
        if (actor_faction_of(_o) == actor_faction_of(_a)) _friends += 1;
        else if (actor_relation(_a, _o) == ActorRel.HOSTILE) _foes += 1;
    }
    return _foes > max(1, _friends);
}
