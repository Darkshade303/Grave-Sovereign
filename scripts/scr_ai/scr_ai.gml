// scr_ai (IDE folder AI) — Step 21 monster AI: the component (actor.ai.m), the `monster` brain (10 Hz decisions phased
// by id, steering every tick), states, chasing / pathing, attack selection, howl and charge. Senses, packs and morale:
// scr_ai_sense. Docs: docs/systems/ai.md.

#macro AI_OWNER       "ai"
#macro AI_PATH_CAP    32        // waypoints kept per monster
#macro AI_ATK_CAP     4

enum AiState { IDLE, WANDER, INVESTIGATE, CHASE, ATTACK, FLEE, RETURN, SPECIAL, FOLLOW, HOLD, PROTECT, COUNT }   // FOLLOW..PROTECT: minions (Step 25)

/// @function ai_register_brains()
/// @description Before actor_init (creature defs name the brain).
function ai_register_brains() {
    actor_brain_register("monster", ai_brain);
}

/// @function ai_init(cfg)
/// @description After combat_init. cfg = balance `ai`.
function ai_init(_c) {
    global.__ai = {
        cfg: {
            think_frames: max(1, data_get(_c, "think_frames", 6)), cone_half_deg: data_get(_c, "cone_half_deg", 70),
            near_aware_px: data_get(_c, "near_aware_px", 24), los_cap: data_get(_c, "los_per_frame", 100),
            leash_px: data_get(_c, "leash_px", 224), leash_max_px: data_get(_c, "leash_max_px", 288),
            return_ignore_s: data_get(_c, "return_ignore_s", 3), home_regen_s: data_get(_c, "home_regen_s", 5),
            home_px: data_get(_c, "home_px", 12), investigate_look_s: data_get(_c, "investigate_look_s", 2),
            lost_s: data_get(_c, "lost_sight_s", 5), repath_s: data_get(_c, "repath_s", 0.5), travel_ray_s: data_get(_c, "travel_ray_s", 0.25), repath_move_px: data_get(_c, "repath_move_px", 48),
            alert_hop_s: data_get(_c, "alert_hop_s", 0.5), howl_radius_px: data_get(_c, "howl_radius_px", 320),
            morale_ally_death: data_get(_c, "morale_ally_death", 0.15), morale_penalty: data_get(_c, "morale_penalty", 0.25),
            morale_flee: data_get(_c, "morale_flee", 0.25), morale_radius_px: data_get(_c, "morale_radius_px", 160),
            outnumber_radius_px: data_get(_c, "outnumber_radius_px", 128), flee_min_s: data_get(_c, "flee_min_s", 3),
            flee_max_s: data_get(_c, "flee_max_s", 6), level_gap: data_get(_c, "no_initiate_level_gap", 8),
            ranged_px: data_get(_c, "ranged_px", 128), ranged_min_px: data_get(_c, "ranged_min_px", 56),
            charge_min_px: data_get(_c, "charge_min_px", 64), charge_pause_s: data_get(_c, "charge_pause_s", 0.4),
            charge_speed_mult: data_get(_c, "charge_speed_mult", 3), charge_damage_mult: data_get(_c, "charge_damage_mult", 1.5),
            charge_cooldown_s: data_get(_c, "charge_cooldown_s", 6), howl_s: data_get(_c, "howl_s", 0.8)
        },
        on: true, debug: false, tactic: undefined, test_map: undefined, test_hero: -1,
        vision_mult: 1, frame: 0, rays: 0, rays_last: 0, us: 0, us_last: 0, paths: 0, thinks: 0,
        q: array_create(64, undefined), noise_src: -1, noise_frame: -100,
        ev_aggro: { actor_id: -1, target_id: -1 }, ev_flee: { actor_id: -1 }
    };
    evt_on("noise_made", AI_OWNER, ai__on_noise);
    evt_on("actor_killed", AI_OWNER, ai__on_killed);
}

/// @function ai_shutdown()
function ai_shutdown() {
    if (!variable_global_exists("__ai") || global.__ai == undefined) return;
    evt_off_owner(AI_OWNER);
    nav_cancel_owner(AI_OWNER);
    global.__ai = undefined;
}

/// @function ai_update()
/// @description obj_game Step before actor_update: per-frame counters and the weather sight multiplier.
function ai_update() {
    var _G = global.__ai;
    _G.frame += 1;
    _G.rays_last = _G.rays; _G.rays = 0;
    _G.us_last = _G.us; _G.us = 0;
    if ((_G.frame mod 60) == 1) _G.vision_mult = weather_ai_vision_mult();
}

/// @function ai_set_enabled(on)
function ai_set_enabled(_on) { global.__ai.on = _on; }

/// @function ai_set_tactic(fn)
/// @description TODO(step-60): fn(actor, m) -> Bool, consulted in chase / attack; true = it handled this tick.
function ai_set_tactic(_fn) { global.__ai.tactic = _fn; }

/// @function ai_state_name(state)
/// @returns {String}
function ai_state_name(_s) {
    static _n = ["idle", "wander", "investigate", "chase", "attack", "flee", "return", "special", "follow", "hold", "protect"];
    return (_s >= 0 && _s < AiState.COUNT) ? _n[_s] : "?";
}

/// The map a monster thinks on (selftests use a private one).
function ai__map(_a) {
    if (_a.map_id == ACTOR_SELFTEST_MAP) return global.__ai.test_map;
    return (_a.map_id == actor_current_map_id()) ? world_maps_map() : undefined;
}

/// @function ai_component(actor)
/// @returns {Struct|Undefined} The AI memory of a monster (undefined: no monster brain / not yet thought)
function ai_component(_a) {
    if (_a == undefined || _a.ai == undefined || (_a.ai.brain != ai_brain && _a.ai.brain != legion_brain && _a.ai.brain != ai_npc_brain)) return undefined;
    var _m = _a.ai[$ "m"];
    if (_m == undefined) {
        _m = { aid: -1, path: array_create(AI_PATH_CAP * 2, 0), cd: array_create(AI_ATK_CAP, 0), stuck: nav_stuck_create(AI_OWNER), path_h: -1 };
        _a.ai.m = _m;
    }
    if (_m.aid != _a.aid) ai__reset(_a, _m);
    return _m;
}

/// Fresh memory for a new (or reused) actor.
function ai__reset(_a, _m) {
    var _C = global.__ai.cfg;
    var _D = _a.def;
    var _row = _D.ai_row ?? {};
    var _tags = combat_cdef(_D.id).tags;
    if (_m.path_h >= 0) nav_release(_m.path_h);
    _m.aid = _a.aid;
    _m.state = AiState.IDLE; _m.t = 0; _m.wait = 0.5 + (_a.aid mod 5) * 0.2;
    _m.target = -1; _m.lkx = _a.pos_x; _m.lky = _a.pos_y; _m.gx = _a.pos_x; _m.gy = _a.pos_y;
    _m.home_x = _a.spawn_x; _m.home_y = _a.spawn_y;
    _m.profile = _row[$ "profile"] ?? "melee";
    _m.sight = _row[$ "sight"] ?? 160;
    _m.hear = clamp((_row[$ "hearing"] ?? 140) / 140, 0.5, 1.5);
    _m.home_range = _row[$ "home_range"] ?? 96;
    _m.leash = min(_row[$ "leash"] ?? _C.leash_px, _C.leash_max_px);
    var _ag = _row[$ "aggro"] ?? "on_sight";
    _m.initiates = (_ag == "on_sight");
    _m.never = (_ag == "never");
    _m.flee_hp = _row[$ "flee_hp_pct"] ?? 0;
    var _pk = _row[$ "pack"];
    _m.alert = is_struct(_pk) ? (_pk[$ "alert_radius"] ?? 0) : 0;
    _m.howls = _row[$ "howl"] ?? false;
    _m.charges = (_m.profile == "charger");
    _m.fearless = (array_get_index(_tags, "fearless") >= 0) || _D.limp;     // a limping fighter cannot run
    _m.limp_t = 0;
    _m.morale = 1; _m.fled = false; _m.howled = false; _m.charge_cd = 0;
    _m.pack = undefined; _m.alert_t = -1; _m.seen_dmg = 0;
    _m.los = false; _m.lost_t = 0; _m.ignore_t = 0; _m.home_t = -1; _m.flee_s = 0;
    _m.think_acc = _a.aid mod global.__ai.cfg.think_frames;
    _m.path_h = -1; _m.path_n = 0; _m.path_i = 0; _m.clear = true; _m.travel_t = 0; _m.repath_t = 0; _m.path_tx = 0; _m.path_ty = 0;
    _m.special = ""; _m.phase = 0; _m.dx = 0; _m.dy = 0; _m.hit_done = false;
    for (var _i = 0; _i < AI_ATK_CAP; _i++) _m.cd[_i] = 0;
    nav_stuck_reset(_m.stuck, _a.pos_x, _a.pos_y);
    _a.cb.base_ovr = (_D.damage > 0) ? actor_creature_stat(_D.damage, _D.growth_dmg, stats_level(_a), _D.level)
        * ((stats_level(_a) <= 10) ? story_greymoor_knob("monster_dmg_mult", 1) : 1) : -1;     // Step 42 knob
}

// =====================================================================================
// Transitions
// =====================================================================================

function ai__set(_a, _m, _s) {
    if (_m.state == _s) return;
    if (_m.state == AiState.SPECIAL) ai__clip_off(_a);
    _m.state = _s;
    _m.t = 0;
    _m.phase = 0;
    ai__path_drop(_m);
    nav_stuck_reset(_m.stuck, _a.pos_x, _a.pos_y);
    _a.anim_rate = 1;
    if (_s == AiState.RETURN) stats_mod_add(_a, "hp_regen", "mul", 0, "ai:return");
    else stats_mod_remove(_a, "ai:return");
}

/// @function ai_release_target(target_aid)
/// @description Step 29 (hero death): every brain that fights `target_aid` gives up and walks home (RETURN, ignoring
///              targets for balance ai.return_ignore_s).
/// @returns {Real} Number of monsters released
function ai_release_target(_aid) {
    var _n = 0;
    var _kinds = [ActorKind.MONSTER, ActorKind.ANIMAL, ActorKind.NPC];
    for (var _k = 0; _k < array_length(_kinds); _k++) {
        var _L = actor_list_kind(_kinds[_k]);
        for (var _i = 0; _i < array_length(_L); _i++) {
            var _a = _L[_i];
            if (!_a.alive) continue;
            var _m = ai_component(_a);
            if (_m == undefined || _m.target != _aid) continue;
            if (_m.state == AiState.CHASE || _m.state == AiState.ATTACK || _m.state == AiState.SPECIAL || _m.state == AiState.FLEE) ai__return(_a, _m);
            else _m.target = -1;
            _n += 1;
        }
    }
    return _n;
}

/// @function ai_is_engaged(m)
/// @returns {Bool} In a fight (chase, attack, special, flee)
function ai_is_engaged(_m) {
    return _m.state == AiState.CHASE || _m.state == AiState.ATTACK || _m.state == AiState.SPECIAL || _m.state == AiState.FLEE;
}

/// @function ai_engage(actor, target)
/// @description Start fighting: chase, remember the position, arm the one-hop pack alert, emit monster_aggro.
function ai_engage(_a, _t) {
    var _m = ai_component(_a);
    if (_m == undefined || _m.never || !ai__valid_target(_a, _t)) return;
    var _was = ai_is_engaged(_m);
    _m.target = _t.aid;
    _m.lkx = _t.pos_x; _m.lky = _t.pos_y;
    _m.lost_t = 0;
    if (_was) return;
    ai__set(_a, _m, AiState.CHASE);
    _m.alert_t = global.__ai.cfg.alert_hop_s;
    if (_m.pack != undefined) { _m.pack.target = _t.aid; _m.pack.lkx = _t.pos_x; _m.pack.lky = _t.pos_y; }
    var _p = global.__ai.ev_aggro;
    _p.actor_id = _a.aid; _p.target_id = _t.aid;
    evt_emit("monster_aggro", _p);
}

/// @function ai_investigate(actor, x, y)
/// @description Go and look (ignored while fighting or in the first seconds of a return).
function ai_investigate(_a, _x, _y) {
    var _m = ai_component(_a);
    if (_m == undefined || _a.kind == ActorKind.MINION || _a.ai.brain == ai_npc_brain || ai_is_engaged(_m) || _m.ignore_t > 0 || _m.never) return;
    if (point_distance(_m.home_x, _m.home_y, _x, _y) > _m.leash) return;
    ai__set(_a, _m, AiState.INVESTIGATE);
    _m.gx = _x; _m.gy = _y; _m.t = 0; _m.phase = 0;
    ai__path_drop(_m);
}

function ai__return(_a, _m) {
    ai__set(_a, _m, AiState.RETURN);
    _m.target = -1;
    _m.ignore_t = global.__ai.cfg.return_ignore_s;
    _m.home_t = -1;
    _m.fled = false;
}

function ai__flee(_a, _m) {
    var _C = global.__ai.cfg;
    ai__set(_a, _m, AiState.FLEE);
    _m.flee_s = rng_range(global.rng.ai, _C.flee_min_s, _C.flee_max_s);
    _m.fled = true;
    var _p = global.__ai.ev_flee;
    _p.actor_id = _a.aid;
    evt_emit("monster_flee", _p);
}

// =====================================================================================
// Brain
// =====================================================================================

/// @function ai_brain(actor, steps)
/// @description Think hook of every monster / animal: timers, a decision every ai.think_frames, then steering.
function ai_brain(_a, _steps) {
    var _G = global.__ai;
    if (_G == undefined) return;
    var _m = ai_component(_a);
    if (_m == undefined || story_greymoor_boss_hold(_a)) return;       // Step 42: boss special moves
    var _t0 = get_timer();
    var _dt = _steps * DT;
    _a.vel_x = 0;
    _a.vel_y = 0;
    var _B = _a.cb;
    if (!_G.on) {
        if (_m.state != AiState.IDLE) { ai__set(_a, _m, AiState.IDLE); _m.target = -1; _m.wait = 1; }
        return;
    }
    _m.t += _dt;
    _m.repath_t += _dt;
    _m.travel_t -= _dt;
    if (_m.ignore_t > 0) _m.ignore_t -= _dt;
    if (_m.charge_cd > 0) _m.charge_cd -= _dt;
    for (var _i = 0; _i < AI_ATK_CAP; _i++) if (_m.cd[_i] > 0) _m.cd[_i] -= _dt;
    // hit since the last tick: remember the attacker even while ignoring aggro (not on the way home)
    if (_B.dmg_total > _m.seen_dmg) {
        _m.seen_dmg = _B.dmg_total;
        var _src = actor_get(_B.last_aid);
        if (_src != undefined) {
            if (_m.never || _m.profile == "skittish") {
                _m.target = _src.aid;
                if (_m.state != AiState.FLEE) ai__flee(_a, _m);
            } else if (_m.ignore_t <= 0 && !ai_is_engaged(_m)) ai_engage(_a, _src);
        }
    }
    // pack: one hop, alert_hop_s after engaging (not in the Near tier, TODO(step-60))
    if (_m.alert_t >= 0) {
        _m.alert_t -= _dt;
        if (_m.alert_t < 0 && _a.tier == ActorTier.ACTIVE) ai__pack_alert(_a, _m, _m.alert);
    }
    if (_B.stagger_t > 0 || (_a.flags & ACTOR_F_STUNNED) != 0) { _G.us += get_timer() - _t0; return; }
    if ((_a.flags & ACTOR_F_FEARED) != 0 && _m.state != AiState.FLEE) { combat_swing_cancel(_a); ai__flee(_a, _m); }
    _m.think_acc += _steps;
    if (_m.think_acc >= _G.cfg.think_frames) {
        _m.think_acc = _m.think_acc mod _G.cfg.think_frames;
        _G.thinks += 1;
        ai__think(_a, _m);
    }
    ai__steer(_a, _m, _dt);
    if (_a.def.limp) {                                   // a lurch on the good leg, then a drag
        _m.limp_t += _dt;
        var _gait = (frac(_m.limp_t / 0.8) < 0.55) ? 1.35 : 0.3;
        _a.vel_x *= _gait;
        _a.vel_y *= _gait;
        if (_a.clip_ovr < 0) _a.anim_rate = _gait;
    }
    if ((_a.flags & ACTOR_F_ROOTED) != 0) { _a.vel_x = 0; _a.vel_y = 0; }
    _G.us += get_timer() - _t0;
}

/// Decisions (10 Hz): perception and state changes.
function ai__think(_a, _m) {
    var _C = global.__ai.cfg;
    var _s = _m.state;
    if (_s == AiState.IDLE || _s == AiState.WANDER || _s == AiState.INVESTIGATE || (_s == AiState.RETURN && _m.ignore_t <= 0)) {
        if (_m.profile == "skittish") {
            var _near = ai__scan(_a, _m);
            if (_near != undefined && point_distance(_a.pos_x, _a.pos_y, _near.pos_x, _near.pos_y) < _m.sight * 0.5) {
                _m.target = _near.aid;
                ai__flee(_a, _m);
            }
        } else if (_m.initiates) {
            var _t = ai__scan(_a, _m);
            if (_t != undefined && stats_level(_t) - stats_level(_a) < _C.level_gap
                && point_distance(_m.home_x, _m.home_y, _t.pos_x, _t.pos_y) <= _m.leash) ai_engage(_a, _t);
        }
        return;
    }
    if (_s != AiState.CHASE) return;
    var _tg = actor_get(_m.target);
    if (!ai__valid_target(_a, _tg)) {
        ai__set(_a, _m, AiState.INVESTIGATE);
        _m.gx = _m.lkx; _m.gy = _m.lky; _m.target = -1;
        return;
    }
    if (point_distance(_a.pos_x, _a.pos_y, _m.home_x, _m.home_y) > _m.leash) { ai__return(_a, _m); return; }
    if (ai__ray(_a, _m, _tg)) { _m.lkx = _tg.pos_x; _m.lky = _tg.pos_y; _m.lost_t = 0; }
    else {
        _m.lost_t += _C.think_frames * DT;
        if (_m.lost_t >= _C.lost_s) {
            ai__set(_a, _m, AiState.INVESTIGATE);
            _m.gx = _m.lkx; _m.gy = _m.lky; _m.target = -1;
            return;
        }
    }
    var _hpf = actor_get_hp(_a) / max(1, actor_get_hp_max(_a));
    // morale (fearless creatures never flee on their own; a creature flees once per fight)
    if (!_m.fearless && !_m.fled) {
        var _low = (_m.flee_hp > 0 && _hpf <= _m.flee_hp);
        if (_low || ai_morale_value(_m.morale, _hpf, ai__outnumbered(_a), _C.morale_penalty) <= _C.morale_flee) { ai__flee(_a, _m); return; }
    }
    if (global.__ai.tactic != undefined && global.__ai.tactic(_a, _m)) return;       // TODO(step-60)
    // specials
    if (_m.howls && !_m.howled && _hpf < 0.5) {
        _m.howled = true;
        ai__set(_a, _m, AiState.SPECIAL);
        _m.special = "howl";
        ai__clip(_a, "howl");
        ai__pack_alert(_a, _m, _C.howl_radius_px);
        return;
    }
    var _d = point_distance(_a.pos_x, _a.pos_y, _tg.pos_x, _tg.pos_y);
    if (_m.charges && _m.charge_cd <= 0 && _d >= _C.charge_min_px && _d <= _C.ranged_px && _m.los) {
        ai__set(_a, _m, AiState.SPECIAL);
        _m.special = "charge";
        _m.hit_done = false;
        _m.charge_cd = _C.charge_cooldown_s;
        return;
    }
    ai__try_attack(_a, _m, _tg, _d, _hpf);
}

// =====================================================================================
// Attacks
// =====================================================================================

/// @function ai_attack_reach(attack)
/// @returns {Real} Distance (px, to the target's edge) at which a monster uses a compiled attack
function ai_attack_reach(_A) {
    switch (_A.shape) {
        case CombatShape.PROJECTILE: return global.__ai.cfg.ranged_px;
        case CombatShape.CIRCLE: return _A.radius + max(0, _A.offset);
    }
    return _A.range;
}

/// Weighted pick (`ai` stream) among the attacks whose range, cooldown and health condition fit.
function ai__try_attack(_a, _m, _t, _d, _hpf) {
    var _list = _a.def.attacks;
    var _n = min(AI_ATK_CAP, array_length(_list));
    var _total = 0, _pick = -1;
    for (var _i = 0; _i < _n; _i++) {
        var _A = combat_attack(_list[_i]);
        if (_A == undefined || _m.cd[_i] > 0 || _hpf > _A.hp_below || _A.ai_weight <= 0) continue;
        if (_d - _t.hit_radius > ai_attack_reach(_A) - 2 || _d < _A.ai_min_range) continue;
        if (_A.shape == CombatShape.PROJECTILE && !_m.los) continue;
        // reservoir pick: one draw per fitting attack
        _total += _A.ai_weight;
        if (rng_real01(global.rng.ai) * _total < _A.ai_weight) _pick = _i;
    }
    if (_pick < 0) return;
    var _P = combat_attack(_list[_pick]);
    var _ang = point_direction(_a.pos_x, _a.pos_y, _t.pos_x, _t.pos_y);
    _a.facing = combat_face_of(_ang);
    _a.aim_angle = _ang;
    var _ok = false;
    if (_P.shape == CombatShape.PROJECTILE) {
        // telegraph first, the shot leaves at the end of the windup
        _ok = true;
    } else _ok = combat_attack_start(_a, _P.id, _ang);
    if (!_ok) return;
    ai__set(_a, _m, AiState.ATTACK);
    _m.phase = _pick;
    _m.dx = _ang;
    _m.hit_done = (_P.shape != CombatShape.PROJECTILE);
    _m.cd[_pick] = _P.cooldown + _P.telegraph;
    if (_P.shape == CombatShape.PROJECTILE) {
        actor_set_state(_a, ActorState.CAST);
        var _fps = asset_anim_fps(_a.def.sheet[ActorState.CAST * 4 + _a.facing]);
        if (_fps > 0) _a.anim_rate = (2 / _fps) / max(0.35, _P.telegraph);
    }
}

// =====================================================================================
// Steering (every tick)
// =====================================================================================

function ai__steer(_a, _m, _dt) {
    var _C = global.__ai.cfg;
    var _sp = _a.move_speed * actor_get_move_mult(_a);
    switch (_m.state) {
        case AiState.IDLE:
            if (_m.home_t >= 0) {
                _m.home_t += _dt;
                if (_m.home_t >= _C.home_regen_s) { stats_heal_full(_a); _m.home_t = -1; _m.morale = 1; _m.howled = false; }
            }
            _m.wait -= _dt;
            if (_m.wait <= 0 && _m.home_t < 0) {
                var _r = global.rng.ai;
                var _ang = rng_range(_r, 0, 360), _dist = rng_range(_r, 16, max(17, _m.home_range));
                _m.gx = _m.home_x + lengthdir_x(_dist, _ang);
                _m.gy = _m.home_y + lengthdir_y(_dist, _ang);
                ai__set(_a, _m, AiState.WANDER);
            }
            break;
        case AiState.WANDER:
            if (point_distance(_a.pos_x, _a.pos_y, _m.gx, _m.gy) < 3 || _a.ai.stall > 1 || _m.t > 12) {
                _a.ai.stall = 0;
                ai__set(_a, _m, AiState.IDLE);
                _m.wait = rng_range(global.rng.ai, 1, 3);
            } else ai__toward(_a, _m.gx, _m.gy, _sp * 0.5);
            break;
        case AiState.INVESTIGATE:
            if (_m.phase == 0) {
                if (point_distance(_a.pos_x, _a.pos_y, _m.gx, _m.gy) < 12 || _m.t > 8) { _m.phase = 1; _m.t = 0; }
                else ai__travel(_a, _m, _m.gx, _m.gy, _sp * 0.75);
            } else {
                _a.facing = (floor(_m.t * 2) mod 2 == 0) ? ActorFacing.LEFT : ActorFacing.RIGHT;     // look around
                if (_m.t >= _C.investigate_look_s) ai__return(_a, _m);
            }
            break;
        case AiState.CHASE:
            var _t = actor_get(_m.target);
            if (_t == undefined) break;
            var _d = point_distance(_a.pos_x, _a.pos_y, _t.pos_x, _t.pos_y);
            var _ranged = (_m.profile == "ranged");
            var _stop = _ranged ? _C.ranged_px * 0.8 : (_a.radius + _t.radius + 4);
            if (_ranged && _m.los && _d < _C.ranged_min_px) ai__toward(_a, 2 * _a.pos_x - _t.pos_x, 2 * _a.pos_y - _t.pos_y, _sp * 0.7);
            else if (_m.los && _d <= _stop) { _a.facing = combat_face_of(point_direction(_a.pos_x, _a.pos_y, _t.pos_x, _t.pos_y)); break; }
            else ai__travel(_a, _m, _m.los ? _t.pos_x : _m.lkx, _m.los ? _t.pos_y : _m.lky, _sp);
            if (nav_stuck_update(_m.stuck, _a.pos_x, _a.pos_y, (abs(_a.vel_x) + abs(_a.vel_y)) > 1) == 2) ai__return(_a, _m);
            break;
        case AiState.ATTACK:
            var _A = combat_attack(_a.def.attacks[_m.phase]);
            if (!_m.hit_done) {                          // projectile windup
                var _wind = max(0.35, _A.telegraph);
                if (_m.t >= _wind) { combat_fire_projectile(_a, _A.id, _m.dx); _m.hit_done = true; _a.anim_rate = 1; }
            } else if (_a.state != ActorState.ATTACK && _m.t >= max(0.35, _A.telegraph) + 0.2) ai__set(_a, _m, AiState.CHASE);
            break;
        case AiState.FLEE:
            var _from = actor_get(_m.target);
            if (_m.t >= _m.flee_s && (_a.flags & ACTOR_F_FEARED) == 0) { ai__return(_a, _m); break; }
            if (_from == undefined) break;
            ai__toward(_a, 2 * _a.pos_x - _from.pos_x, 2 * _a.pos_y - _from.pos_y, _sp);
            // cornered: no progress -> fight
            if (_a.ai.stall > 0.6 && !_m.never && _m.profile != "skittish" && (_a.flags & ACTOR_F_FEARED) == 0) {
                _a.ai.stall = 0;
                ai__set(_a, _m, AiState.CHASE);
            }
            break;
        case AiState.RETURN:
            if (point_distance(_a.pos_x, _a.pos_y, _m.home_x, _m.home_y) <= _C.home_px || _m.t > 30) {
                ai__set(_a, _m, AiState.IDLE);
                _m.wait = 2;
                _m.home_t = 0;
                _a.ai.stall = 0;
            } else ai__travel(_a, _m, _m.home_x, _m.home_y, _sp);
            break;
        case AiState.SPECIAL:
            ai__special(_a, _m, _sp);
            break;
    }
}

function ai__toward(_a, _x, _y, _sp) {
    var _dx = _x - _a.pos_x, _dy = _y - _a.pos_y;
    var _d = sqrt(_dx * _dx + _dy * _dy);
    if (_d < 0.5) return;
    _a.vel_x = _dx / _d * _sp;
    _a.vel_y = _dy / _d * _sp;
}

function ai__path_drop(_m) {
    if (_m.path_h >= 0) { nav_release(_m.path_h); _m.path_h = -1; }
    _m.path_n = 0;
    _m.path_i = 0;
    _m.clear = true;
    _m.travel_t = 0;           // a new goal: look at once
}

/// Straight when the way is clear (ray), else a Step 13 path (re-asked at most every repath_s, and only when the goal
/// moved more than repath_move_px).
function ai__travel(_a, _m, _x, _y, _sp, _move_px = -1) {
    var _G = global.__ai;
    var _M = ai__map(_a);
    if (_M == undefined) return;
    if (_m.path_h >= 0 && nav_status(_m.path_h) == NavStatus.FREE) _m.path_h = -1;
    // collect a finished request
    if (_m.path_h >= 0 && nav_finished(_m.path_h)) {
        var _n = min(AI_PATH_CAP, nav_result_count(_m.path_h));
        var _P = nav_result_points(_m.path_h);
        if (_n > 0) array_copy(_m.path, 0, _P, 0, _n * 2);
        nav_release(_m.path_h);
        _m.path_h = -1;
        _m.path_n = _n;
        _m.path_i = 0;
    }
    // the way ahead is looked at a few times a second, never every tick (cost: owner's 120-slime test)
    if (_m.travel_t <= 0 && _G.rays < _G.cfg.los_cap) {
        _G.rays += 1;
        _m.clear = ai_los(_M, _a.pos_x, _a.pos_y, _x, _y);
        _m.travel_t = _G.cfg.travel_ray_s + (_a.aid mod 6) * DT;
        if (_m.clear) { _m.path_n = 0; _m.repath_t = 0; }
    }
    var _clear = (_m.clear && _a.ai.stall < 0.3);
    if (_clear) { ai__toward(_a, _x, _y, _sp); return; }
    if (_m.path_h < 0 && _m.repath_t >= _G.cfg.repath_s
        && (_m.path_n == 0 || _m.path_i >= _m.path_n || point_distance(_m.path_tx, _m.path_ty, _x, _y) > ((_move_px >= 0) ? _move_px : _G.cfg.repath_move_px))) {
        _m.repath_t = 0;
        _m.path_tx = _x;
        _m.path_ty = _y;
        _m.path_h = nav_submit_px(_a.pos_x, _a.pos_y, _x, _y, { map: _M, owner: AI_OWNER, priority: 2, radius: _a.radius, near: true });     // unreleased: nav.stale_s reclaims it
        _G.paths += 1;
    }
    while (_m.path_i < _m.path_n && point_distance(_a.pos_x, _a.pos_y, _m.path[_m.path_i * 2], _m.path[_m.path_i * 2 + 1]) < 6) _m.path_i += 1;
    if (_m.path_i < _m.path_n) ai__toward(_a, _m.path[_m.path_i * 2], _m.path[_m.path_i * 2 + 1], _sp);
    else ai__toward(_a, _x, _y, _sp);
}

// =====================================================================================
// Specials: howl, charge
// =====================================================================================

function ai__clip(_a, _clip) {
    var _N = _a.anim;
    if (_N == undefined || _N.layered || _a.def.creature == "") return;
    var _flip = (_a.facing == ActorFacing.LEFT);
    var _key = "creature/" + _a.def.id + "/" + _clip + "_" + actor_facing_name(_flip ? ActorFacing.RIGHT : _a.facing);
    if (!asset_anim_exists(_key)) return;
    _N.ovr = true;
    _N.flip = _flip;
    _N.S.play(asset_anim(_key), true, true);
}

function ai__clip_off(_a) {
    var _N = _a.anim;
    if (_N == undefined || !_N.ovr) return;
    _N.ovr = false;
    _N.cur_ix = -1;
}

function ai__special(_a, _m, _sp) {
    var _C = global.__ai.cfg;
    if (_m.special == "howl") {
        if (_m.t >= _C.howl_s) ai__set(_a, _m, AiState.CHASE);
        return;
    }
    // charge: pause (aim locks at its end), dash in a straight line, one gore hit
    var _t = actor_get(_m.target);
    if (_t == undefined || !_t.alive) { ai__set(_a, _m, AiState.CHASE); return; }
    if (_m.phase == 0) {
        var _ang = point_direction(_a.pos_x, _a.pos_y, _t.pos_x, _t.pos_y);
        _a.facing = combat_face_of(_ang);
        if (_m.t >= _C.charge_pause_s) {
            _m.phase = 1;
            _m.t = 0;
            _m.dx = _ang;
            _a.ai.stall = 0;
        }
        return;
    }
    _a.vel_x = lengthdir_x(_sp * _C.charge_speed_mult, _m.dx);
    _a.vel_y = lengthdir_y(_sp * _C.charge_speed_mult, _m.dx);
    if (!_m.hit_done && point_distance(_a.pos_x, _a.pos_y, _t.pos_x, _t.pos_y) <= _a.radius + _t.hit_radius + 4) {
        var _A = combat_attack(_a.def.attacks[0]);
        if (_A != undefined) {
            var _S = global.__combat.S;
            var _base = (_a.cb.base_ovr >= 0) ? _a.cb.base_ovr : _A.base;
            combat_snapshot(_S, _a, _A, _base * _C.charge_damage_mult);
            _S.ang = _m.dx;
            combat_deal(_S, _t);
        }
        _m.hit_done = true;
    }
    if (_m.hit_done || _m.t > 1 || _a.ai.stall > 0.15) { _a.ai.stall = 0; ai__set(_a, _m, AiState.CHASE); }
}

// =====================================================================================
// Abstract tick
// =====================================================================================

/// @function ai_tick_abstract(actor, dt_big)
/// @description Minimal Far-tier update: a fight is forgotten and the creature rests (it moves again when near).
///              TODO(step-45) / TODO(step-59): travel, healing, ecology.
function ai_tick_abstract(_a, _dt_big) {
    if (_a.ai == undefined) return;
    var _m = _a.ai[$ "m"];
    if (_m == undefined || _m.aid != _a.aid || _m.state == AiState.IDLE) return;
    ai__set(_a, _m, AiState.IDLE);
    _m.target = -1;
    _m.wait = 1;
}
