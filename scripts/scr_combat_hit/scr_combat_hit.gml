// scr_combat_hit (IDE folder Combat) — Step 19 Part B: hit detection and feel. Swings (animation hit-frame or timed
// window -> ONE hash circle query -> narrow phase arc / rect / circle, skip self / dead / i-frames / non-hostile unless
// friendly fire / already hit / behind walls (LOS), nearest first up to max_targets), the hero's bone-staff combo on
// `primary` (input buffer, chain reset, attack speed, move x0.35, dodge cancels recovery), knockback (px -> decaying
// impulse), poise + stagger, hit-stop (hero involved only), shake, projectiles (pooled SoA, swept sub-steps, render
// queue, zero allocation per shot), gamepad aim assist, the test dummies' brains. Docs: docs/systems/combat.md §6-9.

#macro COMBAT_PROJ_HITS    8            // targets remembered per projectile

/// Pools and the hero combo state (called by combat_init).
/// @function combat_hit_init(C)
function combat_hit_init(_C) {
    var _n = _C.cfg.proj_cap;
    _C.p_live = array_create(_n, false); _C.p_def = array_create(_n, undefined); _C.p_x = array_create(_n, 0); _C.p_y = array_create(_n, 0);
    _C.p_vx = array_create(_n, 0); _C.p_vy = array_create(_n, 0); _C.p_age = array_create(_n, 0); _C.p_map = array_create(_n, "");
    _C.p_owner = array_create(_n, -1); _C.p_hn = array_create(_n, 0); _C.p_pierce = array_create(_n, 0);
    _C.p_hit = array_create(_n, undefined); _C.p_snap = array_create(_n, undefined); _C.p_P = array_create(_n, undefined);
    _C.p_free = array_create(_n, 0);
    _C.p_life = array_create(_n, 1); _C.p_cast = array_create(_n, undefined); _C.p_gen = array_create(_n, 0); _C.p_fx = array_create(_n, undefined);   // Step 22
    for (var _i = 0; _i < _n; _i++) {
        _C.p_hit[_i] = array_create(COMBAT_PROJ_HITS, -1);
        _C.p_snap[_i] = combat__snap_new();
        _C.p_P[_i] = new AnimPlayer();
        _C.p_free[_i] = _n - 1 - _i;               // stack: pops 0, 1, 2 ...
    }
    _C.p_free_n = _n; _C.p_live_n = 0; _C.p_fired = 0; _C.p_peak = 0; _C.p_drawer = rq_drawer_register("combat_projectile", combat__draw_projectile);
    _C.p_us = 0; _C.p_dropped = 0;
    _C.hero = { buf: 0, chain: 0, idle: 99, last_ang: 270, shot_cd: 0 };
    // debug shapes ring
    _C.sh_n = 16; _C.sh_i = 0;
    _C.sh_kind = array_create(16, -1); _C.sh_x = array_create(16, 0); _C.sh_y = array_create(16, 0); _C.sh_ang = array_create(16, 0);
    _C.sh_a = array_create(16, 0); _C.sh_b = array_create(16, 0); _C.sh_t = array_create(16, 0);
    render_register(RenderPass.ENTITIES, COMBAT_OWNER, combat__submit_projectiles, 20);
}

/// @function combat_hit_shutdown()
function combat_hit_shutdown() {
    render_unregister_owner(COMBAT_OWNER);
}

/// Drops every projectile and the hero combo state (load, new game).
/// @function combat_hit_clear()
function combat_hit_clear() {
    var _C = global.__combat;
    var _n = _C.cfg.proj_cap;
    for (var _i = 0; _i < _n; _i++) { _C.p_live[_i] = false; _C.p_free[_i] = _n - 1 - _i; }
    _C.p_free_n = _n; _C.p_live_n = 0;
    for (var _k = 0; _k < _n; _k++) _C.p_cast[_k] = undefined;
    _C.hero.buf = 0; _C.hero.chain = 0; _C.hero.idle = 99;
}

// =====================================================================================
// Pure shape tests (selftests)
// =====================================================================================

/// @function combat_shape_test(shape, ox, oy, ang, a, b, tx, ty, hr)
/// @description Narrow phase of one target circle (tx, ty, radius hr) against a shape at (ox, oy) facing ang (deg):
///              ARC a = range, b = full angle (deg): reach to the target's edge, angle widened by asin(hr / d);
///              RECT a = length, b = width (starts at the origin, along ang); CIRCLE a = radius, b = offset ahead. Pure.
/// @returns {Bool}
function combat_shape_test(_shape, _ox, _oy, _ang, _a, _b, _tx, _ty, _hr) {
    var _dx = _tx - _ox, _dy = _ty - _oy;
    var _d = sqrt(_dx * _dx + _dy * _dy);
    switch (_shape) {
        case CombatShape.ARC:
            if (_d - _hr > _a) return false;
            if (_d <= _hr) return true;
            var _half = _b * 0.5 + radtodeg(arcsin(min(1, _hr / _d)));
            return abs(angle_difference(point_direction(_ox, _oy, _tx, _ty), _ang)) <= _half;
        case CombatShape.RECT:
            var _ux = lengthdir_x(1, _ang), _uy = lengthdir_y(1, _ang);
            var _lx = _dx * _ux + _dy * _uy;
            var _ly = -_dx * _uy + _dy * _ux;
            return (_lx >= -_hr) && (_lx <= _a + _hr) && (abs(_ly) <= _b * 0.5 + _hr);
        case CombatShape.CIRCLE:
            var _cx = _ox + lengthdir_x(_b, _ang), _cy = _oy + lengthdir_y(_b, _ang);
            return point_distance(_cx, _cy, _tx, _ty) <= _a + _hr;
    }
    return false;
}

/// @function combat_face_of(angle)
/// @returns {Real} ActorFacing of an angle (4-way, no hysteresis)
function combat_face_of(_ang) {
    var _a = ((_ang mod 360) + 360) mod 360;
    if (_a < 45 || _a >= 315) return ActorFacing.RIGHT;
    if (_a < 135) return ActorFacing.UP;
    if (_a < 225) return ActorFacing.LEFT;
    return ActorFacing.DOWN;
}

// =====================================================================================
// Swings
// =====================================================================================

/// @function combat_attack_start(actor, attack_id, angle, [rate])
/// @description Starts a swing: state ATTACK, the attack's rig clip (restarted) at attack speed x rate (a telegraph
///              stretches the clip so its hit-frame lands at telegraph_s), facing locked to the angle. Hits happen
///              at the clip's `hit` frame event, or after window_s for actors without that clip (timed window).
///              Projectile attacks fire at once (combat_fire_projectile). Refused while dead / staggered.
/// @returns {Bool}
function combat_attack_start(_a, _id, _ang, _rate = 1) {
    var _C = global.__combat;
    var _A = _C.attacks[$ _id];
    if (_A == undefined || _a == undefined || !_a.alive || _a.cb == undefined) return false;
    var _B = _a.cb;
    if (_B.stagger_t > 0) return false;
    if (_A.shape == CombatShape.PROJECTILE) return combat_fire_projectile(_a, _id, _ang);
    if (_C.stats_gen != stats_registry().gen) combat__stats_indices();
    _B.sw = _A; _B.sw_fired = false; _B.sw_t = 0; _B.sw_ang = _ang; _B.sw_hn = 0;
    var _wp = _A.hero_weapon ? equip_weapon_for(_a) : undefined;     // Step 33: weapon reach
    _B.sw_range = (_wp != undefined && _A.shape == CombatShape.ARC) ? _wp.reach : -1;
    _B.sw_face = combat_face_of(_ang);
    _a.facing = _B.sw_face;
    _a.aim_angle = _ang;
    var _spd = (_C.ix_atk_speed >= 0) ? max(0.1, stats_val(_a, _C.ix_atk_speed)) : 1;
    if (_a.kind == ActorKind.PLAYER) _spd *= max(0.1, data_bal("combat.hero_attack_speed", 1));    // owner tuning
    var _D = _a.def;
    var _ci = (_D.layered && _A.clip != "") ? anim_clip(_D.rig, _A.clip) : -1;
    _B.sw_timed = (_ci < 0);
    if (_ci >= 0) {
        var _fps = max(1, anim_clip_fps(_D.rig, _ci));
        var _fr = anim_clip_frames(_D.rig, _ci);
        var _r = _spd * _rate;
        if (_A.telegraph > 0) _r = (2 / _fps) / _A.telegraph * _rate;       // hit-frame 2 lands at telegraph_s
        _a.clip_ovr = _ci;
        _a.anim_rate = _r;
        anim_player_play(_a.anim.P, _ci, true);
        anim_player_set_dir(_a.anim.P, _D.dirs[_a.facing]);
        _B.sw_end_t = _fr / _fps / max(0.01, _r) + 0.05;
        _B.sw_hit_t = _B.sw_end_t;           // safety: fire before the end if the event never came
    } else {
        _B.sw_hit_t = ((_A.telegraph > 0) ? _A.telegraph : _A.window_s) / max(0.1, _spd * _rate);
        _B.sw_end_t = _B.sw_hit_t + 0.2 / max(0.1, _spd * _rate);
        // Step 21: sheet creatures stretch the windup so the hit frame (2) lands when the swing hits
        if (!_D.layered) {
            var _fps2 = asset_anim_fps(_D.sheet[ActorState.ATTACK * 4 + _a.facing]);
            if (_fps2 > 0) _a.anim_rate = (2 / _fps2) / max(0.01, _B.sw_hit_t);
        }
    }
    actor__set_state(_a, ActorState.ATTACK);
    _a.vel_x = 0; _a.vel_y = 0;
    if (_a.on_frame_event == undefined) _a.on_frame_event = combat__on_frame_event;
    return true;
}

/// Rig frame events of actors combat drives (the hero forwards `hit` from its own handler).
function combat__on_frame_event(_a, _name, _frame) {
    if (_name == "hit") combat_swing_event(_a);
}

/// @function combat_swing_event(actor)
/// @description The `hit` animation event: fires the current swing once.
function combat_swing_event(_a) {
    var _B = _a.cb;
    if (_B == undefined || _B.sw == undefined || _B.sw_fired || _a.state != ActorState.ATTACK) return;
    combat_swing_fire(_a);
}

/// Swing timing from the combat tick: timed window, end of the clip / recovery, safety timeout.
/// @function combat_swing_tick(a, B, dt)
function combat_swing_tick(_a, _B, _dt) {
    if (_a.state != ActorState.ATTACK) { combat_swing_cancel(_a); return; }
    _B.sw_t += _dt;
    if (!_B.sw_fired && _B.sw_t >= _B.sw_hit_t - 0.000001) combat_swing_fire(_a);
    var _done = _B.sw_t >= _B.sw_end_t;
    if (!_B.sw_timed && _a.anim != undefined && _a.anim.layered && _a.anim.P.finished) _done = true;
    if (_done || _B.sw_t > 3) combat_swing_end(_a);
}

/// Normal end of a swing: back to IDLE, state clip, normal animation speed.
/// @function combat_swing_end(a)
function combat_swing_end(_a) {
    var _B = _a.cb;
    _B.sw = undefined;
    _a.clip_ovr = -1;
    _a.anim_rate = 1;
    if (_a.state == ActorState.ATTACK) actor__set_state(_a, ActorState.IDLE);
    if (_a.kind == ActorKind.PLAYER) global.__combat.hero.idle = 0;
}

/// @function combat_swing_cancel(actor)
/// @description Aborts a swing (dodge, stagger, death); the state is left to the caller unless still ATTACK.
function combat_swing_cancel(_a) {
    var _B = _a.cb;
    if (_B == undefined || _B.sw == undefined) return;
    _B.sw = undefined;
    _a.clip_ovr = -1;
    _a.anim_rate = 1;
    if (_a.state == ActorState.ATTACK && _a.alive) actor__set_state(_a, ActorState.IDLE);
}

/// @function combat_swing_fire(actor)
/// @description The hit-frame: snapshot, ONE hash query (range + the largest hit radius), narrow phase, LOS, nearest
///              first up to max_targets, damage. Slash VFX + debug shape.
/// @returns {Real} Targets hit
function combat_swing_fire(_a) {
    var _C = global.__combat;
    var _B = _a.cb;
    var _A = _B.sw;
    _B.sw_fired = true;
    var _S = _C.S;
    combat_snapshot(_S, _a, _A, _B.base_ovr);
    _S.ang = _B.sw_ang;
    var _ox = _a.pos_x, _oy = _a.pos_y;
    var _range = (_B.sw_range > 0) ? _B.sw_range : _A.range;
    var _reach = (_A.shape == CombatShape.CIRCLE) ? (_A.radius + abs(_A.offset)) : _range;
    var _q = _C.q_out;
    var _n = actor_query_radius(_a.map_id, _ox, _oy, _reach + _C.max_hit_r, _q, ACTOR_KIND_ALL, _a.aid, true);
    _C.queries += 1;
    var _M = (_a.map_id == actor_current_map_id()) ? world_maps_map() : undefined;
    var _pa = (_A.shape == CombatShape.ARC) ? _range : ((_A.shape == CombatShape.RECT) ? _range : _A.radius);
    var _pb = (_A.shape == CombatShape.ARC) ? _A.angle : ((_A.shape == CombatShape.RECT) ? _A.width : _A.offset);
    var _hits = 0;
    for (var _i = 0; _i < _n && _hits < _A.max_targets; _i++) {
        var _t = _q[_i];
        if (_t == _a || !_t.alive || _t.pending) continue;
        if (actor_is_invuln(_t)) continue;
        if ((!_A.ff || _a.kind == ActorKind.MINION) && actor_relation(_a, _t) != ActorRel.HOSTILE && !legion_may_hit(_a, _t)
            && !(_a.kind == ActorKind.PLAYER && (_t.kind == ActorKind.ANIMAL || combat_marked_person(_t)))) continue;   // minions never hit friends; the hero can hunt and attack a marked person
        var _seen = false;
        for (var _h = 0; _h < _B.sw_hn; _h++) if (_B.sw_hit[_h] == _t.aid) { _seen = true; break; }
        if (_seen) continue;
        if (!combat_shape_test(_A.shape, _ox, _oy, _B.sw_ang, _pa, _pb, _t.pos_x, _t.pos_y, _t.hit_radius)) continue;
        if (_M != undefined) {
            var _tx = floor(_t.pos_x / TILE), _ty = floor(_t.pos_y / TILE);
            if (!nav_los_tiles(_M, _ox, _oy - 4, _t.pos_x, _t.pos_y - 4, _tx, _ty, _tx, _ty)) continue;     // no hits through walls
        }
        if (_B.sw_hn < COMBAT_HIT_MAX) { _B.sw_hit[_B.sw_hn] = _t.aid; _B.sw_hn += 1; }
        combat_deal(_S, _t);
        _hits += 1;
    }
    if (_A.vfx != undefined) {
        var _V = _A.vfx;
        combat_fx_spawn(_V, _ox + lengthdir_x(_V.ahead, _B.sw_ang), _oy + lengthdir_y(_V.ahead, _B.sw_ang), _B.sw_ang, _a.map_id);
    }
    combat__shape_record(_A.shape, _ox, _oy, _B.sw_ang, _pa, _pb);
    if (_a.kind == ActorKind.PLAYER || _a.kind == ActorKind.MINION)
        loot_break_swing(_a.map_id, _A.shape, _ox, _oy, _B.sw_ang, _pa, _pb, data_bal("loot.break_hit", 6));
    return _hits;
}

function combat__shape_record(_k, _x, _y, _ang, _a, _b) {
    var _C = global.__combat;
    if (!_C.debug) return;
    var _i = _C.sh_i;
    _C.sh_kind[_i] = _k; _C.sh_x[_i] = _x; _C.sh_y[_i] = _y; _C.sh_ang[_i] = _ang; _C.sh_a[_i] = _a; _C.sh_b[_i] = _b; _C.sh_t[_i] = _C.cfg.shape_s;
    _C.sh_i = (_i + 1) mod _C.sh_n;
}

// =====================================================================================
// Feel: knockback, poise / stagger, hit-stop, shake (from combat_deal, hits only)
// =====================================================================================

/// @function combat_knockback_speed(px, decay, resist)
/// @description Initial impulse speed (px/s) so that a decaying impulse (x(1 - decay DT) per frame, Step 15) travels
///              `px` pixels: v0 = px x decay x (1 - resist). Pure.
/// @returns {Real}
function combat_knockback_speed(_px, _decay, _resist) {
    return _px * _decay * (1 - clamp(_resist, 0, 1));
}

/// @function combat_hit_feel(S, t, R)
function combat_hit_feel(_S, _t, _R) {
    var _C = global.__combat;
    var _B = _t.cb;
    // knockback: away from the attacker (its aim when on top of the target)
    if (_S.kb > 0) {
        var _dx = _t.pos_x - _S.ox, _dy = _t.pos_y - _S.oy;
        var _d = sqrt(_dx * _dx + _dy * _dy);
        var _ux, _uy;
        if (_d > 0.5) { _ux = _dx / _d; _uy = _dy / _d; } else { _ux = lengthdir_x(1, _S.ang); _uy = lengthdir_y(1, _S.ang); }
        var _kr = (_C.ix_kbr >= 0) ? stats_val(_t, _C.ix_kbr) : 0;
        var _v = combat_knockback_speed(_S.kb, global.__actor.cfg.kb_decay, _kr);
        if (_v > 0) actor_add_impulse(_t, _ux * _v, _uy * _v);
    }
    // poise: windup halves the damage (x windup_mult poise); super armor never staggers
    if (_S.poise > 0 && !_B.I.super_armor && _B.stagger_t <= 0) {
        var _pd = _S.poise;
        if (_t.state == ActorState.ATTACK && _B.sw != undefined && !_B.sw_fired) _pd /= _C.cfg.windup_mult;
        _B.poise -= _pd;
        _B.poise_t = 0;
        if (_B.poise <= 0) {
            _B.poise = 0;
            _B.stagger_t = _C.cfg.stagger_s;
            combat_swing_cancel(_t);
            if (_t.state != ActorState.DODGE) actor__set_state(_t, ActorState.HURT);
            _t.flags |= ACTOR_F_STUNNED;
        }
    }
    // hit-stop: only when the hero is involved; one at a time per actor
    var _hero_t = (_t.kind == ActorKind.PLAYER);
    if ((_S.hero || _hero_t) && _S.hs > 0) {
        var _f = _R.crit ? max(_S.hs, _C.cfg.hs_heavy) : _S.hs;
        if (_t.hitstop <= 0) _t.hitstop = _f;
        if (_S.hero) { var _att = actor_get(_S.att); if (_att != undefined && _att.hitstop <= 0) _att.hitstop = _f; }
    }
    // shake (Step 03 API) scaled by the damage fraction; hook for the Step 79 toggle (combat_set_shake_scale)
    if ((_S.hero || _hero_t) && _S.shake > 0 && _C.cfg.shake_scale > 0) {
        var _frac = (_R.hp + _R.absorbed) / max(1, actor_get_hp_max(_t));
        cam_shake(min(_C.cfg.shake_max, _S.shake * _C.cfg.shake_scale * clamp(0.6 + _frac * 4, 0.6, 1.5) * (_R.crit ? 1.3 : 1)));
    }
}

/// @function combat_set_shake_scale(x)
/// @description Screen-shake multiplier (0 = off). TODO(step-79): the Settings toggle calls this.
function combat_set_shake_scale(_x) { global.__combat.cfg.shake_scale = max(0, _x); }

// =====================================================================================
// Hero combo (called by the player controller, scr_player)
// =====================================================================================

/// @function combat_hero_pre(hero, input)
/// @description Before actor_pc_step: buffers `primary` (combat.hero.buffer_s), blocks a dodge during the windup
///              (a dodge cancels only the recovery). Returns the move multiplier factor (x0.35 while attacking).
/// @returns {Real}
function combat_hero_pre(_a, _I) {
    var _C = global.__combat;
    var _H = _C.hero;
    if (_H.buf > 0) _H.buf = max(0, _H.buf - DT);
    if (_H.shot_cd > 0) _H.shot_cd -= DT;
    if (input_pressed("primary")) { _H.buf = _C.cfg.buffer_s; input_consume("primary"); }
    if (_a.cb == undefined || _a.state != ActorState.ATTACK) return 1;
    if (_a.cb.sw != undefined && !_a.cb.sw_fired) _I.dodge = false;
    return _C.cfg.hero_move_mult;
}

/// @function combat_hero_post(hero, control)
/// @description After the controller wrote velocity / facing / roll state: a started roll cancels the swing; the chain
///              resets after chain_reset_s idle; a buffered press starts the next combo swing (aim direction, gamepad
///              aim assist); the facing stays locked to the swing.
function combat_hero_post(_a, _Ctl) {
    var _C = global.__combat;
    var _H = _C.hero;
    var _B = _a.cb;
    if (_B == undefined) return;
    if (_B.sw != undefined && _a.state != ActorState.ATTACK) combat_swing_cancel(_a);     // a roll took over
    if (_a.state != ActorState.ATTACK) {
        _H.idle += DT;
        if (_H.idle > _C.cfg.chain_reset_s) _H.chain = 0;
    }
    var _blocked = (_a.flags & (ACTOR_F_STUNNED | ACTOR_F_FEARED)) != 0 || _B.stagger_t > 0 || spell_is_casting(_a.aid);
    if (_H.buf > 0 && !_blocked && _a.alive && _a.hitstop <= 0
        && _a.state != ActorState.ATTACK && _a.state != ActorState.DODGE && _a.state != ActorState.HURT) {
        var _n = array_length(_C.cfg.combo);
        var _wp = equip_weapon_for(_a);
        var _shot = (_wp != undefined) ? _C.attacks[$ _wp.attack_ref] : undefined;
        if (_shot != undefined && _shot.shape == CombatShape.PROJECTILE) {          // wand / bow: one shot per press
            if (_H.shot_cd <= 0) {
                var _sang = (_Ctl.aim_src == PcAim.STICK) ? combat_aim_assist(_a, _Ctl.aim, _wp.reach) : _Ctl.aim;
                _a.facing = combat_face_of(_sang);
                _a.aim_angle = _sang;
                if (combat_fire_projectile(_a, _wp.attack_ref, _sang)) {
                    var _rate = _wp.speed * ((_C.ix_atk_speed >= 0) ? max(0.1, stats_val(_a, _C.ix_atk_speed)) : 1);
                    _H.shot_cd = data_bal("gear.shot_interval_s", 0.5) / max(0.1, _rate);
                    _H.buf = 0;
                    _H.last_ang = _sang;
                }
            }
        } else if (_n > 0) {
            var _id = _C.cfg.combo[_H.chain mod _n];
            var _A = _C.attacks[$ _id];
            var _ang = _Ctl.aim;
            if (_A != undefined && _Ctl.aim_src == PcAim.STICK) _ang = combat_aim_assist(_a, _ang, _A.range);
            if (combat_attack_start(_a, _id, _ang, (_wp != undefined) ? _wp.speed : 1)) {
                _H.chain = (_H.chain + 1) mod _n;
                _H.buf = 0;
                _H.idle = 0;
                _H.last_ang = _ang;
            }
        }
    }
    if (_a.state == ActorState.ATTACK && _B.sw != undefined) {
        _a.facing = _B.sw_face;
        _a.aim_angle = _B.sw_ang;
        _Ctl.face = _B.sw_face;
    }
}

/// @function combat_hero_chain()
/// @returns {Real} Index of the next combo swing (0..2)
function combat_hero_chain() { return global.__combat.hero.chain; }

// =====================================================================================
// Aim assist (gamepad only; never through walls)
// =====================================================================================

/// @function combat_aim_assist(actor, angle, reach)
/// @description Within ±cone_deg and reach_mult x reach of the stick direction, bends the angle toward the best
///              hostile (smallest angular error, LOS) by up to bias_deg x strength. Mouse aim never calls this.
/// @returns {Real} Adjusted angle
function combat_aim_assist(_a, _ang, _reach) {
    var _C = global.__combat;
    var _k = _C.cfg.aa_strength;
    if (_k <= 0 || _a == undefined) return _ang;
    var _q = _C.q_out;
    var _r = _reach * _C.cfg.aa_reach;
    var _n = actor_query_radius(_a.map_id, _a.pos_x, _a.pos_y, _r, _q, ACTOR_KIND_ALL, _a.aid, true, _a.aid, 1 << ActorRel.HOSTILE);
    _C.queries += 1;
    var _M = (_a.map_id == actor_current_map_id()) ? world_maps_map() : undefined;
    var _best = 999, _bd = 0;
    for (var _i = 0; _i < _n; _i++) {
        var _t = _q[_i];
        var _d = angle_difference(point_direction(_a.pos_x, _a.pos_y, _t.pos_x, _t.pos_y), _ang);
        if (abs(_d) > _C.cfg.aa_cone || abs(_d) >= abs(_best)) continue;
        if (_M != undefined) {
            var _tx = floor(_t.pos_x / TILE), _ty = floor(_t.pos_y / TILE);
            if (!nav_los_tiles(_M, _a.pos_x, _a.pos_y - 4, _t.pos_x, _t.pos_y - 4, _tx, _ty, _tx, _ty)) continue;
        }
        _best = _d;
    }
    if (_best == 999) return _ang;
    _bd = clamp(_best, -_C.cfg.aa_bias * _k, _C.cfg.aa_bias * _k);
    return _ang + _bd;
}

/// @function combat_set_aim_assist(strength01)
function combat_set_aim_assist(_k) { global.__combat.cfg.aa_strength = clamp(_k, 0, 1); }

// =====================================================================================
// Projectiles (pooled SoA; transient)
// =====================================================================================

/// @function combat_fire_projectile(actor, attack_id, angle)
/// @description Takes a slot from the pool (refused when full, counted), snapshots the attacker now, flies along the
///              angle from the body centre. No allocation.
/// @returns {Bool}
function combat_fire_projectile(_a, _id, _ang) {
    var _C = global.__combat;
    var _A = _C.attacks[$ _id];
    if (_A == undefined || _A.proj == undefined || _a == undefined) return false;
    if (_C.p_free_n <= 0) { _C.p_dropped += 1; return false; }
    _C.p_free_n -= 1;
    var _i = _C.p_free[_C.p_free_n];
    var _P = _A.proj;
    _C.p_live[_i] = true;
    _C.p_def[_i] = _P;
    _C.p_x[_i] = _a.pos_x + lengthdir_x(_a.radius + _P.radius, _ang);
    _C.p_y[_i] = _a.pos_y - 6 + lengthdir_y(_a.radius + _P.radius, _ang);
    _C.p_vx[_i] = lengthdir_x(_P.speed, _ang);
    _C.p_vy[_i] = lengthdir_y(_P.speed, _ang);
    _C.p_age[_i] = 0;
    _C.p_map[_i] = _a.map_id;
    _C.p_owner[_i] = _a.aid;
    _C.p_hn[_i] = 0;
    _C.p_pierce[_i] = _P.pierce;
    var _wp = _A.hero_weapon ? equip_weapon_for(_a) : undefined;     // Step 33: a wand / bow flies its reach
    _C.p_life[_i] = (_wp != undefined) ? _wp.reach / max(1, _P.speed) : _P.life;
    _C.p_cast[_i] = undefined;
    var _S = _C.p_snap[_i];
    combat_snapshot(_S, _a, _A, (_a.cb != undefined) ? _a.cb.base_ovr : -1);
    _S.ang = _ang;
    _C.p_P[_i].play(_P.anim, false, true);
    _C.p_live_n += 1;
    _C.p_fired += 1;
    _C.p_peak = max(_C.p_peak, _C.p_live_n);
    return true;
}

/// @function combat_fire_projectile_cast(actor, proj_def, angle, life_s, cast, effect)
/// @description Step 22: a spell projectile. Hits call spell_projectile_hit (the cast's snapshot) instead of
///              combat_deal; life_s <= 0 = the def's lifetime. No allocation.
/// @returns {Bool}
function combat_fire_projectile_cast(_a, _P, _ang, _life, _cast, _fx) {
    var _C = global.__combat;
    if (_C.p_free_n <= 0) { _C.p_dropped += 1; return false; }
    _C.p_free_n -= 1;
    var _i = _C.p_free[_C.p_free_n];
    _C.p_live[_i] = true;
    _C.p_def[_i] = _P;
    _C.p_x[_i] = _a.pos_x + lengthdir_x(_a.radius + _P.radius, _ang);
    _C.p_y[_i] = _a.pos_y - 6 + lengthdir_y(_a.radius + _P.radius, _ang);
    var _spd = _P.speed * max(0.05, _fx[$ "speed_mult"] ?? 1);      // Step 27: evolution speed_mult
    _C.p_vx[_i] = lengthdir_x(_spd, _ang);
    _C.p_vy[_i] = lengthdir_y(_spd, _ang);
    _C.p_age[_i] = 0;
    _C.p_map[_i] = _a.map_id;
    _C.p_owner[_i] = _a.aid;
    _C.p_hn[_i] = 0;
    _C.p_pierce[_i] = max(_P.pierce, floor(_fx[$ "pierce"] ?? 0));  // Step 27: evolution pierce
    _C.p_life[_i] = (_life > 0) ? _life : _P.life;
    _C.p_cast[_i] = _cast;
    _C.p_gen[_i] = _cast.gen;
    _C.p_fx[_i] = _fx;
    var _S = _C.p_snap[_i];
    _S.att = _cast.S.att; _S.fac = _cast.S.fac; _S.kind = _cast.S.kind; _S.ff = false; _S.ang = _ang;
    _C.p_P[_i].play(_P.anim, false, true);
    _C.p_live_n += 1;
    _C.p_fired += 1;
    _C.p_peak = max(_C.p_peak, _C.p_live_n);
    return true;
}

function combat__proj_free(_i) {
    var _C = global.__combat;
    if (!_C.p_live[_i]) return;
    _C.p_live[_i] = false;
    _C.p_free[_C.p_free_n] = _i;
    _C.p_free_n += 1;
    _C.p_live_n -= 1;
    var _cast = _C.p_cast[_i];
    if (_cast != undefined) { _C.p_cast[_i] = undefined; spell_projectile_end(_cast, _C.p_gen[_i]); }
}

/// @function combat_projectile_count()
/// @returns {Real}
function combat_projectile_count() { return global.__combat.p_live_n; }

/// @function combat_projectile_free_count()
/// @returns {Real}
function combat_projectile_free_count() { return global.__combat.p_free_n; }

/// Moves every live projectile: optional homing, then sub-steps of at most its radius against tiles (map solid
/// flags) and the candidates of ONE hash query per projectile per frame. i-frame targets are passed through.
/// @function combat_projectiles_update(map_id, M, [only])
function combat_projectiles_update(_map_id, _M, _only = false) {
    var _C = global.__combat;
    if (_C.p_live_n <= 0) return;
    var _cap = _C.cfg.proj_cap;
    var _q = _C.q_out;
    for (var _i = 0; _i < _cap; _i++) {
        if (!_C.p_live[_i] || (_only && _C.p_map[_i] != _map_id)) continue;
        var _P = _C.p_def[_i];
        _C.p_age[_i] += DT;
        if (_C.p_age[_i] >= _C.p_life[_i] || _C.p_map[_i] != _map_id || _M == undefined) { combat__proj_free(_i); continue; }
        _C.p_P[_i].advance(1);
        if (_P.trail != undefined && floor(_C.p_age[_i] / 0.04) != floor((_C.p_age[_i] - DT) / 0.04) && _C.p_map[_i] == actor_current_map_id())
            combat_vfx_spawn(_P.trail, _C.p_x[_i], _C.p_y[_i], 0);
        var _S = _C.p_snap[_i];
        var _x = _C.p_x[_i], _y = _C.p_y[_i];
        if (_P.homing > 0) combat__proj_home(_i, _P, _S, _x, _y);
        var _mx = _C.p_vx[_i] * DT, _my = _C.p_vy[_i] * DT;
        var _len = sqrt(_mx * _mx + _my * _my);
        var _subs = max(1, ceil(_len / max(1, _P.radius)));
        var _n = actor_query_radius(_map_id, _x + _mx * 0.5, _y + _my * 0.5 + 6, _len * 0.5 + _P.radius + _C.max_hit_r, _q, ACTOR_KIND_ALL, _S.att, true);
        _C.queries += 1;
        var _gone = false;
        for (var _s = 1; _s <= _subs && !_gone; _s++) {
            var _px = _x + _mx * _s / _subs, _py = _y + _my * _s / _subs;
            if (map_is_solid_in(_M, floor(_px / TILE), floor(_py / TILE))) {
                if (_P.impact != undefined) combat_fx_spawn(_P.impact, _px, _py + 6, 0, _map_id);
                combat_noise(_px, _py, _C.cfg.noise_impact, _S.att);
                _gone = true;
                break;
            }
            if ((_S.kind == CombatCredit.PLAYER || _S.kind == CombatCredit.MINION)
                && loot_break_point(_map_id, _px, _py, _P.radius, data_bal("loot.break_hit", 6))) { _gone = true; break; }
            for (var _k = 0; _k < _n; _k++) {
                var _t = _q[_k];
                if (_t.pending || !_t.alive || _t.aid == _S.att) continue;
                // bodies are hit at their centre (feet y - 6), within projectile radius + hit radius
                if (point_distance(_px, _py, _t.pos_x, _t.pos_y - 6) > _P.radius + _t.hit_radius) continue;
                if (!_S.ff && actor_faction_relation(_S.fac, actor_faction_of(_t)) != ActorRel.HOSTILE
                    && !(_S.kind == CombatCredit.MINION && legion_may_hit(actor_get(_S.att), _t))
                    && !(_S.kind == CombatCredit.PLAYER && (_t.kind == ActorKind.ANIMAL || combat_marked_person(_t)))) continue;
                if (actor_is_invuln(_t)) continue;                                 // dodged: flies on
                var _seen = false;
                var _hl = _C.p_hit[_i];
                for (var _h = 0; _h < _C.p_hn[_i]; _h++) if (_hl[_h] == _t.aid) { _seen = true; break; }
                if (_seen) continue;
                if (_C.p_hn[_i] < COMBAT_PROJ_HITS) { _hl[_C.p_hn[_i]] = _t.aid; _C.p_hn[_i] += 1; }
                _S.ox = _px - lengthdir_x(4, _S.ang); _S.oy = _py + 6 - lengthdir_y(4, _S.ang);   // knock away from the flight
                if (_C.p_cast[_i] != undefined) spell_projectile_hit(_C.p_cast[_i], _C.p_gen[_i], _C.p_fx[_i], _t);
                else combat_deal(_S, _t);
                combat_noise(_px, _py, _C.cfg.noise_impact, _S.att);
                _C.p_pierce[_i] -= 1;
                if (_C.p_pierce[_i] < 0) { _gone = true; break; }
            }
            if (!_gone) { _C.p_x[_i] = _px; _C.p_y[_i] = _py; }
        }
        if (_gone) combat__proj_free(_i);
    }
}

/// Homing: turns toward the nearest hostile within 96 px by at most homing deg/s (one more query).
function combat__proj_home(_i, _P, _S, _x, _y) {
    var _C = global.__combat;
    var _t = actor_query_nearest(_C.p_map[_i], _x, _y + 6, 96, ACTOR_KIND_ALL, _S.att, true);
    _C.queries += 1;
    if (_t == undefined || (actor_faction_relation(_S.fac, actor_faction_of(_t)) != ActorRel.HOSTILE
        && !(_S.kind == CombatCredit.PLAYER && combat_marked_person(_t)))) return;
    var _cur = point_direction(0, 0, _C.p_vx[_i], _C.p_vy[_i]);
    var _want = point_direction(_x, _y, _t.pos_x, _t.pos_y - 6);
    var _d = clamp(angle_difference(_want, _cur), -_P.homing * DT, _P.homing * DT);
    _C.p_vx[_i] = lengthdir_x(_P.speed, _cur + _d);
    _C.p_vy[_i] = lengthdir_y(_P.speed, _cur + _d);
    _S.ang = _cur + _d;
}

/// ENTITIES pass: submits visible projectiles to the y-sort queue (sorted by their shadow point).
function combat__submit_projectiles() {
    var _C = global.__combat;
    if (_C == undefined || _C.p_live_n <= 0) return;
    var _q = render_rq();
    var _cur = actor_current_map_id();
    var _vx = cam_view_x() - 16, _vy = cam_view_y() - 16;
    for (var _i = 0; _i < _C.cfg.proj_cap; _i++) {
        if (!_C.p_live[_i] || _C.p_map[_i] != _cur) continue;
        var _x = _C.p_x[_i], _y = _C.p_y[_i];
        if (_x < _vx || _y < _vy || _x > _vx + VIEW_W + 32 || _y > _vy + VIEW_H + 32) continue;
        rq_submit(_q, _y + 6, 0, _C.p_drawer, _i);
    }
}

function combat__draw_projectile(_i) {
    var _C = global.__combat;
    if (_C.p_def[_i].rotate) asset_draw_ext(_C.p_P[_i].frame(), floor(_C.p_x[_i]), floor(_C.p_y[_i]), point_direction(0, 0, _C.p_vx[_i], _C.p_vy[_i]), 1, 1, c_white, 1);
    else _C.p_P[_i].draw(floor(_C.p_x[_i]), floor(_C.p_y[_i]), _C.p_vx[_i] < 0);
}

// =====================================================================================
// Test dummies' brains (temporary AI for the Part B acceptance; real monster AI is Step 21)
// =====================================================================================

/// `combat_striker`: faces the hero inside aggro range, 0.5 s telegraph (the attack clip stretched), strike, cooldown.
function combat__brain_striker(_a, _steps) {
    var _B = _a.cb;
    if (_B == undefined) return;
    _a.vel_x = 0; _a.vel_y = 0;
    _B.ai_cd = max(0, _B.ai_cd - _steps * DT);
    if (_a.state == ActorState.ATTACK || _B.stagger_t > 0 || (_a.flags & ACTOR_F_STUNNED) != 0) return;
    var _h = actor_player_hero();
    if (_h == undefined || !_h.alive || _h.map_id != _a.map_id) return;
    var _d = point_distance(_a.pos_x, _a.pos_y, _h.pos_x, _h.pos_y);
    if (_d > _B.I.aggro || _B.ai_cd > 0) return;
    var _A = combat_attack(_B.I.attack);
    if (_A == undefined) return;
    if (combat_attack_start(_a, _A.id, point_direction(_a.pos_x, _a.pos_y, _h.pos_x, _h.pos_y))) _B.ai_cd = _A.cooldown + _A.telegraph;
}

/// `combat_shooter`: a test bolt at the hero every cooldown_s inside aggro range with line of sight.
function combat__brain_shooter(_a, _steps) {
    var _B = _a.cb;
    if (_B == undefined) return;
    _a.vel_x = 0; _a.vel_y = 0;
    _B.ai_cd = max(0, _B.ai_cd - _steps * DT);
    if (_B.ai_cd > 0 || _B.stagger_t > 0 || (_a.flags & ACTOR_F_STUNNED) != 0) return;
    var _h = actor_player_hero();
    if (_h == undefined || !_h.alive || _h.map_id != _a.map_id) return;
    if (point_distance(_a.pos_x, _a.pos_y, _h.pos_x, _h.pos_y) > _B.I.aggro) return;
    var _M = (_a.map_id == actor_current_map_id()) ? world_maps_map() : undefined;
    var _tx = floor(_h.pos_x / TILE), _ty = floor(_h.pos_y / TILE);
    if (_M != undefined && !nav_los_tiles(_M, _a.pos_x, _a.pos_y - 6, _h.pos_x, _h.pos_y - 6, _tx, _ty, _tx, _ty)) return;
    var _A = combat_attack(_B.I.attack);
    if (_A == undefined) return;
    var _ang = point_direction(_a.pos_x, _a.pos_y, _h.pos_x, _h.pos_y);
    _a.facing = combat_face_of(_ang);
    if (combat_fire_projectile(_a, _A.id, _ang)) {
        _B.ai_cd = max(0.1, _A.cooldown);
        actor_set_state(_a, ActorState.CAST);
    }
}

/// @function combat_marked_person(target)
/// @description Step 55: peaceful people can only be hurt on purpose - the one the hero marked (the legion focus key).
/// @returns {Bool}
function combat_marked_person(_t) {
    return _t.kind == ActorKind.NPC && variable_global_exists("__legion") && global.__legion != undefined && legion_focus() == _t.aid;
}
