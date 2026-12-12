// scr_legion_ai (IDE folder Magic) — Step 25: the `minion` brain, a profile of the Step 21 AI (states follow / chase /
// attack / hold / protect; reuses its attack selection, senses and path requests). Docs: docs/systems/legion.md.

/// @function legion_stance_of(entry)
/// @returns {String} The override, else the legion's stance
function legion_stance_of(_e) {
    return (_e.stance_override != "") ? _e.stance_override : global.__legion.set.stance;
}

/// @function legion_stance_leash(stance, cfg)
/// @returns {Real} How far from the hero a target may be
function legion_stance_leash(_s, _C) {
    return (_s == "aggressive") ? _C.aggr_leash : _C.def_leash;
}

/// @function legion_stance_wants(stance, dist_minion, dist_hero, is_threat, is_hero_target, cfg)
/// @description Pure: does a minion of this stance start on a hostile? is_threat = it attacks the hero or a minion.
/// @returns {Bool}
function legion_stance_wants(_s, _dm, _dh, _threat, _hero_t, _C) {
    if (_s == "passive" || _dh > legion_stance_leash(_s, _C)) return false;
    if (_s == "aggressive") return _dm <= _C.aggr_px || _threat || _hero_t;
    if (_s == "support") return _hero_t;
    return _threat || _dh <= _C.def_px;
}

/// @function legion_should_teleport(dist_hero, stalled_s, nopath_s, lock_s, cfg)
/// @description Pure stuck rule. stalled_s = time spent moving without covering stuck_px.
/// @returns {Bool}
function legion_should_teleport(_dh, _stall, _nopath, _lock, _C) {
    if (_lock > 0) return false;
    return _dh > _C.far_px || _stall >= _C.stuck_s || _nopath >= _C.nopath_s;
}

/// @function legion_may_hit(attacker, target)
/// @description Combat hit filter for non-hostile targets: a minion may strike a neutral that is focus-marked or that
///              the hero attacked. Never a friend.
/// @returns {Bool}
function legion_may_hit(_a, _t) {
    if (_a == undefined || _a.kind != ActorKind.MINION || !variable_global_exists("__legion") || global.__legion == undefined) return false;
    var _G = global.__legion;
    return (_t.aid == _G.focus || _t.aid == _G.hero_target) && actor_relation(_a, _t) == ActorRel.NEUTRAL;
}

function legion__valid(_a, _t) {
    return _t != undefined && _t != _a && _t.alive && !_t.pending && _t.map_id == _a.map_id
        && (actor_relation(_a, _t) == ActorRel.HOSTILE || legion_may_hit(_a, _t));
}

function legion__mind_reset(_a, _m) {
    _m.target = -1;
    _m.rise_t = 0;
    _m.hx = _a.pos_x; _m.hy = _a.pos_y;
    _m.sx = _a.pos_x; _m.sy = _a.pos_y;
    _m.stall_s = 0; _m.nopath_s = 0; _m.tp_lock = 0;
    _m.protecting = false; _m.moving = false; _m.flee_aid = -1;
}

/// Does o attack the hero (hero_only) or anyone of ours?
function legion__is_threat(_o, _h, _hero_only) {
    var _G = global.__legion;
    var _om = ai_component(_o);
    if (_om != undefined && ai_is_engaged(_om)) {
        if (_om.target == _h.aid) return true;
        if (!_hero_only) {
            var _f = actor_get(_om.target);
            if (_f != undefined && _f.kind == ActorKind.MINION) return true;
        }
    }
    for (var _i = 0; _i < LEGION_THREATS; _i++) if (_G.th_aid[_i] == _o.aid) return (_G.time - _G.th_t[_i]) <= _G.cfg.threat_s;
    return false;
}

/// Longest reach of the minion's attacks (holding minions only fight within it).
function legion__reach(_a) {
    var _r = 0, _l = _a.def.attacks;
    for (var _i = 0; _i < array_length(_l); _i++) {
        var _A = combat_attack(_l[_i]);
        if (_A != undefined) _r = max(_r, ai_attack_reach(_A));
    }
    return _r;
}

/// Who to fight: focus mark > protect the hero > the current target while still allowed / the nearest allowed.
function legion__pick_target(_a, _m, _h, _stance) {
    var _G = global.__legion;
    var _C = _G.cfg;
    var _hold = _G.set.hold;
    var _reach = _hold ? legion__reach(_a) : 0;
    _m.protecting = false;
    var _f = actor_get(_G.focus);
    if (_f != undefined) {
        if (!_f.alive || point_distance(_h.pos_x, _h.pos_y, _f.pos_x, _f.pos_y) > legion_stance_leash(_stance, _C)) _G.focus = -1;
        else if (legion__valid(_a, _f) && (!_hold || point_distance(_a.pos_x, _a.pos_y, _f.pos_x, _f.pos_y) - _f.hit_radius <= _reach)) return _f;
    }
    if (_stance == "passive") return undefined;
    var _low = (actor_get_hp(_h) < actor_get_hp_max(_h) * _C.protect_hp);
    var _q = _G.q;
    var _n = actor_query_radius(_a.map_id, _h.pos_x, _h.pos_y, legion_stance_leash(_stance, _C), _q, ACTOR_KIND_ALL, _a.aid, true);
    var _best = undefined, _bd = infinity, _bp = false;
    for (var _i = 0; _i < _n; _i++) {
        var _o = _q[_i];
        if (_o.kind == ActorKind.MINION || !legion__valid(_a, _o)) continue;
        var _dm = point_distance(_a.pos_x, _a.pos_y, _o.pos_x, _o.pos_y);
        if (_hold && _dm - _o.hit_radius > _reach) continue;
        var _dh = point_distance(_h.pos_x, _h.pos_y, _o.pos_x, _o.pos_y);
        var _prot = _low && legion__is_threat(_o, _h, true);
        var _hero_t = (_o.aid == _G.hero_target);
        var _ok = _prot;
        if (!_ok) {
            // neutrals are only attacked when the hero attacked them (the focus mark is handled above)
            if (actor_relation(_a, _o) == ActorRel.HOSTILE) _ok = legion_stance_wants(_stance, _dm, _dh, legion__is_threat(_o, _h, false), _hero_t, _C);
            else _ok = _hero_t;
        }
        if (!_ok) continue;
        var _score = (_o.aid == _m.target) ? _dm * 0.5 : _dm;
        if ((_prot && !_bp) || (_prot == _bp && _score < _bd)) { _best = _o; _bd = _score; _bp = _prot; }
    }
    _m.protecting = _bp;
    return _best;
}

/// The follow position of a minion (formation + distance), written to m.gx / m.gy. No allocation.
function legion__slot_pos(_m, _h, _e, _stance) {
    var _G = global.__legion;
    var _d = _G.cfg.follow[_G.set.follow];
    if (_stance == "support") _d = min(_d, _G.cfg.sup_px * 0.75);
    var _k = _e.slot;
    var _n = max(1, legion_active_count());
    var _face = ai__facing_deg(_h);
    var _ang = 0, _r = _d;
    switch (_G.set.formation) {
        case "column":
            _ang = _face + 180;
            _r = _d * 0.5 + _k * 14;
            if (_stance == "support") _r = min(_r, _G.cfg.sup_px);
            break;
        case "ring":
            _ang = _k * 360 / _n;
            break;
        case "vanguard":
            _ang = _face + (_k - (_n - 1) * 0.5) * min(30, 150 / _n);
            break;
        default:        // loose: golden-angle scatter
            _ang = _e[$ "id"] * 137.5;
            _r = _d * (0.55 + 0.45 * ((_k mod 3) / 2));
            break;
    }
    _m.gx = _h.pos_x + lengthdir_x(_r, _ang);
    _m.gy = _h.pos_y + lengthdir_y(_r, _ang);
}

function legion__teleport(_a, _m, _h) {
    var _M = ai__map(_a);
    var _x = _h.pos_x, _y = _h.pos_y;
    for (var _i = 0; _i < 8; _i++) {
        var _ang = (_a.aid * 97 + _i * 45) mod 360;
        var _px = _h.pos_x + lengthdir_x(20, _ang), _py = _h.pos_y + lengthdir_y(20, _ang);
        if (_M == undefined || nav_circle_free(_M, _px, _py, _a.radius)) { _x = _px; _y = _py; break; }
    }
    combat_fx_spawn_named("death_puff", _a.pos_x, _a.pos_y, 0, _a.map_id);
    actor_set_pos(_a, _x, _y);
    combat_fx_spawn_named("death_puff", _x, _y, 0, _a.map_id);
    ai__set(_a, _m, AiState.FOLLOW);
    ai__path_drop(_m);
    _m.target = -1;
    _m.hx = _x; _m.hy = _y; _m.sx = _x; _m.sy = _y;
    _m.stall_s = 0; _m.nopath_s = 0;
    _m.tp_lock = global.__legion.cfg.tp_lock;
    _a.ai.stall = 0;
}

/// Stuck bookkeeping after steering: time spent trying to move without getting anywhere / without a path.
function legion__watch(_a, _m, _dt) {
    var _C = global.__legion.cfg;
    if (abs(_a.vel_x) + abs(_a.vel_y) <= 1) { _m.stall_s = 0; _m.nopath_s = 0; _m.sx = _a.pos_x; _m.sy = _a.pos_y; return; }
    if (point_distance(_a.pos_x, _a.pos_y, _m.sx, _m.sy) >= _C.stuck_px) { _m.sx = _a.pos_x; _m.sy = _a.pos_y; _m.stall_s = 0; }
    else _m.stall_s += _dt;
    if (!_m.clear && _m.path_n == 0) _m.nopath_s += _dt;
    else _m.nopath_s = 0;
}

/// @function legion_brain(actor, steps)
function legion_brain(_a, _steps) {
    var _G = global.__legion;
    var _m = ai_component(_a);
    var _h = actor_player_hero();
    if (_G == undefined || _m == undefined || _h == undefined || _a.map_id != _h.map_id) return;
    var _i = legion__index_of_actor(_a.aid);
    if (_i < 0) return;
    var _e = _G.entries[_i];
    var _C = _G.cfg;
    var _dt = _steps * DT;
    _a.vel_x = 0;
    _a.vel_y = 0;
    if (_m.rise_t > 0) {
        _m.rise_t -= _dt;
        if (_m.rise_t <= 0) ai__clip_off(_a);
        return;
    }
    _m.t += _dt; _m.repath_t += _dt; _m.travel_t -= _dt;
    if (_m.tp_lock > 0) _m.tp_lock -= _dt;
    for (var _k = 0; _k < AI_ATK_CAP; _k++) if (_m.cd[_k] > 0) _m.cd[_k] -= _dt;
    if (_a.cb.stagger_t > 0 || (_a.flags & ACTOR_F_STUNNED) != 0) return;
    var _sp = _a.move_speed * actor_get_move_mult(_a);
    var _dh = point_distance(_a.pos_x, _a.pos_y, _h.pos_x, _h.pos_y);
    var _hold = _G.set.hold;
    if (!_hold && _h.alive && legion_should_teleport(_dh, _m.stall_s, _m.nopath_s, _m.tp_lock, _C)) { legion__teleport(_a, _m, _h); return; }
    if (_m.state == AiState.ATTACK) { ai__steer(_a, _m, _dt); _m.stall_s = 0; return; }
    var _stance = legion_stance_of(_e);
    _m.think_acc += _steps;
    var _think = (_m.think_acc >= global.__ai.cfg.think_frames);
    if (_think) {
        _m.think_acc = 0;
        var _pick = legion__pick_target(_a, _m, _h, _stance);
        _m.target = (_pick == undefined) ? -1 : _pick.aid;
    }
    var _t = actor_get(_m.target);
    if (legion__valid(_a, _t)) {
        var _want = _m.protecting ? AiState.PROTECT : AiState.CHASE;
        if (_m.state != _want) ai__set(_a, _m, _want);
        var _d = point_distance(_a.pos_x, _a.pos_y, _t.pos_x, _t.pos_y);
        if (_think) {
            ai__ray(_a, _m, _t);
            if (!npc_fallen_cast(_a, _m, _e, _t))                    // Step 55: a fallen keeps their class abilities
                ai__try_attack(_a, _m, _t, _d, actor_get_hp(_a) / max(1, actor_get_hp_max(_a)));
        }
        if (_m.state == AiState.ATTACK) return;
        var _ranged = (_m.profile == "ranged");
        var _stop = _ranged ? global.__ai.cfg.ranged_px * 0.8 : (_a.radius + _t.radius + 4);
        if (!_hold && (_d > _stop || (_ranged && !_m.los))) ai__travel(_a, _m, _t.pos_x, _t.pos_y, max(_sp, _h.move_speed * 0.8), _C.repath_move);
        else _a.facing = combat_face_of(point_direction(_a.pos_x, _a.pos_y, _t.pos_x, _t.pos_y));
    } else if (_hold) {
        if (_m.state != AiState.HOLD) { ai__set(_a, _m, AiState.HOLD); _m.hx = _a.pos_x; _m.hy = _a.pos_y; }
        if (point_distance(_a.pos_x, _a.pos_y, _m.hx, _m.hy) > 8) ai__travel(_a, _m, _m.hx, _m.hy, _sp, _C.repath_move);
    } else {
        if (_m.state != AiState.FOLLOW) ai__set(_a, _m, AiState.FOLLOW);
        // passive: step away from a hostile that came close
        if (_stance == "passive" && _think) {
            _m.flee_aid = -1;
            var _n = actor_query_radius(_a.map_id, _a.pos_x, _a.pos_y, _C.avoid_px, _G.q, ACTOR_KIND_ALL, _a.aid, true);
            for (var _j = 0; _j < _n; _j++) if (actor_relation(_a, _G.q[_j]) == ActorRel.HOSTILE) { _m.flee_aid = _G.q[_j].aid; break; }
        }
        var _from = (_stance == "passive") ? actor_get(_m.flee_aid) : undefined;
        if (_from != undefined && _from.alive && point_distance(_a.pos_x, _a.pos_y, _from.pos_x, _from.pos_y) < _C.avoid_px) {
            ai__toward(_a, 2 * _a.pos_x - _from.pos_x, 2 * _a.pos_y - _from.pos_y, max(_sp, _h.move_speed * 0.8));
        } else {
            legion__slot_pos(_m, _h, _e, _stance);
            var _ds = point_distance(_a.pos_x, _a.pos_y, _m.gx, _m.gy);
            if (_ds > 12) _m.moving = true;
            else if (_ds <= 6) _m.moving = false;
            var _fast = (_dh > _C.follow[_G.set.follow] + 32) ? max(_sp, _h.move_speed * 1.1) : _sp;
            if (_m.moving) ai__travel(_a, _m, _m.gx, _m.gy, _fast, _C.repath_move);
        }
    }
    if ((_a.flags & ACTOR_F_ROOTED) != 0) { _a.vel_x = 0; _a.vel_y = 0; _m.stall_s = 0; }
    legion__watch(_a, _m, _dt);
}
