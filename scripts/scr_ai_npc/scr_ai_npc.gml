// scr_ai_npc (IDE folder AI) — Step 47 part B2: people fighting on screen. Uses the Step 21 core (component, states,
// line of sight, travel) and casts the class abilities (npc_abilities.json) through the Step 22 spell API.
// A body runs npc__brain_idle until it sees a threat or is hit, then ai_npc_brain until the fight is over.
// Townspeople can die here (scr_npc_death); essential ones are only downed.
// Styles: tank, kite, caster, healer, flank, civil. Docs: docs/systems/npc_ai.md.

/// @function ai_npc_init()
/// @description After ai_init and ai_trip_init. Balance `npcfight.*`.
function ai_npc_init() {
    global.__ainpc = {
        sight: data_bal("npcfight.sight_px", 128), trip_sight: data_bal("npcfight.trip_sight_px", 224),
        leash: data_bal("npcfight.leash_px", 224), run: data_bal("npcfight.speed", 62),
        hp_pw: data_bal("npcfight.hp_per_power", 3), dmg_pw: data_bal("npcfight.damage_per_power", 0.2),
        ref_pw: max(1, data_bal("npcfight.ref_power", 50)), kite_min: data_bal("npcfight.kite_min_px", 80),
        kite_max: data_bal("npcfight.kite_max_px", 112), heal_below: data_bal("npcfight.heal_below", 0.6),
        rogue_flee: data_bal("npcfight.rogue_flee_hp", 0.4), taunt: data_bal("npcfight.taunt_px", 96),
        think: max(1, data_bal("npcfight.think_frames", 6)), scan: max(1, data_bal("npcfight.scan_frames", 20)),
        lost: data_bal("npcfight.lost_s", 2), downed: data_bal("npcfight.downed_hp", 0.08),
        fought: {}, q: array_create(64, undefined), aim: { x: 0, y: 0, angle: 0, aid: -1 }, fights: 0, casts: 0
    };
}

/// The fighter data of an actor, or undefined (not a person who can fight).
function ai_npc__kit(_a) {
    if (_a == undefined || _a.ai == undefined) return undefined;
    var _k = _a.ai[$ "kit"];
    return (_k != undefined && _k.aid == _a.aid) ? _k : undefined;
}

/// @function ai_npc_equip(actor, class_id, level, gear_tier, retreat_hp)
/// @description Gives a body its fighting numbers. Adventurers get health, attack and spell damage from the same power
///              rating the off-screen resolver uses; tradespeople keep their attributes and a weak attack.
function ai_npc_equip(_a, _cls, _level, _gear, _retreat) {
    var _G = global.__ainpc;
    var _c = global.__npc.class_by[$ _cls];
    if (_c == undefined || _a == undefined) return;
    if (_a.ai == undefined) _a.ai = { brain: undefined, mode: 0, tx: 0, ty: 0, wait: 0, stall: 0 };
    var _F = data_get(_c, "combat", {});
    var _pw = ai_npc_power(_cls, _level, _gear);
    var _adv = data_get(_c, "mode", "") == "adventurer";
    var _kit = {
        aid: _a.aid, cls: _cls, style: data_get(_F, "style", "civil"), attack: data_get(_F, "attack", "npc_strike"),
        abil: ai_npc__abilities(data_get(_c, "abilities", []), _level), adventurer: _adv, retreat: _retreat, retreated: false, downed: false,
        base: _pw * _G.dmg_pw * data_get(_F, "damage", 1), scan: _a.aid mod _G.scan, seen: 0
    };
    _a.ai.kit = _kit;
    if (_adv) {
        stats_mod_add(_a, "hp_max", "ovr", max(10, _pw * _G.hp_pw * data_get(_F, "hp", 1)), "npc:power");
        stats_mod_add(_a, "spell_dmg_mult", "ovr", _pw / _G.ref_pw * data_get(_F, "damage", 1), "npc:power");
        stats_heal_full(_a);
    }
}

/// The class abilities open at this level.
function ai_npc__abilities(_all, _level) {
    var _out = [];
    for (var _i = 0; _i < array_length(_all); _i++) if (npc_prog_unlocked(_all[_i], _level)) array_push(_out, _all[_i]);
    return _out;
}

/// @function ai_npc_power(class_id, level, gear_tier)
/// @returns {Real} npc_power without a record
function ai_npc_power(_cls, _level, _gear) {
    var _c = global.__npc.class_by[$ _cls];
    var _sum = 0;
    if (_c != undefined) for (var _i = 0; _i < 3; _i++) _sum += floor(_c.base_stats[_i] + _c.growth[_i] * (_level - 1));
    return max(1, _sum + _level * 2 + _gear * 5);
}

/// @function ai_npc_fighting(aid)
/// @returns {Bool} This person's body is in a fight now
function ai_npc_fighting(_aid) {
    var _a = actor_get(_aid);
    return _a != undefined && _a.ai != undefined && _a.ai.brain == ai_npc_brain;
}

/// @function ai_npc_recent(aid)
/// @returns {Bool} Fought within the last two game hours (a walk may have been cut short by it)
function ai_npc_recent(_aid) {
    var _t = global.__ainpc.fought[$ string(_aid)];
    return _t != undefined && clock_total() - _t < 120;
}

/// @function ai_npc_spared(target, attacker_aid)
/// @description combat_deal: a monster's blow never takes the last point of health of a fighter who is nobody's record
///              (parity arena, selftests). Real townspeople can die (Step 48).
/// @returns {Bool}
function ai_npc_spared(_t, _att) {
    var _k = ai_npc__kit(_t);
    if (_k == undefined || !_k.adventurer || npc_get(_t.aid) != undefined) return false;
    var _by = actor_get(_att);
    return _by != undefined && _by.kind == ActorKind.MONSTER;
}

/// @function ai_npc_downed(actor)
/// @returns {Bool} Too hurt to fight; monsters leave them
function ai_npc_downed(_a) {
    var _k = ai_npc__kit(_a);
    return _k != undefined && _k.adventurer && actor_get_hp(_a) <= actor_get_hp_max(_a) * global.__ainpc.downed;
}

// =====================================================================================
// Starting and ending a fight
// =====================================================================================

/// The nearest living enemy within sight (clear line).
function ai_npc__scan(_a, _m, _sight) {
    var _q = global.__ainpc.q;
    var _M = ai__map(_a);
    var _n = actor_query_radius(_a.map_id, _a.pos_x, _a.pos_y, _sight, _q, ACTOR_KIND_ALL);
    var _best = undefined, _bd = infinity;
    for (var _i = 0; _i < _n; _i++) {
        var _t = _q[_i];
        if (!ai__valid_target(_a, _t) || (_t.kind != ActorKind.MONSTER && _t.kind != ActorKind.NPC)) continue;
        var _d = point_distance(_a.pos_x, _a.pos_y, _t.pos_x, _t.pos_y);
        if (_d < _bd && (_M == undefined || ai_los(_M, _a.pos_x, _a.pos_y, _t.pos_x, _t.pos_y))) { _best = _t; _bd = _d; }
    }
    return _best;
}

/// @function ai_npc_watch(actor, steps)
/// @description Called by the idle brain: starts a fight when hit by an enemy or when one is near.
/// @returns {Bool} True when the fight brain took over
function ai_npc_watch(_a, _steps) {
    var _G = global.__ainpc;
    var _k = ai_npc__kit(_a);
    if (_k == undefined || !_a.alive || cut_active()) return false;
    var _hit = _a.cb != undefined && _a.cb.dmg_total > _k.seen;
    _k.scan += _steps;
    if (!_hit && _k.scan < _G.scan) return false;
    _k.scan = 0;
    var _t = undefined;
    if (_hit) {
        _k.seen = _a.cb.dmg_total;
        _t = actor_get(_a.cb.last_aid);
        if (!ai__valid_target(_a, _t)) _t = undefined;
    } else if (!_k.retreated && !ai_npc_downed(_a)) {
        var _n = npc_get(_a.aid);
        var _out = _n != undefined && _n.goal != undefined && _n.goal.out;
        _t = ai_npc__scan(_a, undefined, _out ? _G.trip_sight : _G.sight);
    }
    if (_t == undefined) return false;
    ai_npc_engage(_a, _t);
    return true;
}

/// @function ai_npc_engage(actor, target)
function ai_npc_engage(_a, _t) {
    var _G = global.__ainpc;
    _a.ai.brain = ai_npc_brain;
    var _m = ai_component(_a);
    ai__set(_a, _m, AiState.CHASE);
    _m.target = _t.aid;
    _m.home_x = _a.pos_x; _m.home_y = _a.pos_y;
    _m.lkx = _t.pos_x; _m.lky = _t.pos_y;
    _m.lost_t = 0;
    for (var _i = 0; _i < AI_ATK_CAP; _i++) _m.cd[_i] = 0;
    _a.cb.base_ovr = _a.ai.kit.base;
    _a.move_speed = _G.run;
    _a.clip_ovr = -1;
    _a.ai.stall = 0;
    _G.fights += 1;
}

/// Back to the daily routine.
function ai_npc__end(_a, _m) {
    var _G = global.__ainpc;
    ai__set(_a, _m, AiState.IDLE);
    _m.target = -1;
    spell_interrupt(_a.aid, "cancel");
    _a.ai.brain = npc__brain_idle;
    _a.move_speed = _a.def.move_speed;
    _a.vel_x = 0; _a.vel_y = 0;
    _a.ai.stall = 0;
    if (npc_get(_a.aid) == undefined) return;
    _G.fought[$ string(_a.aid)] = clock_total();
    var _g = sim_agent(_a.aid);
    if (_g != undefined) _g.walk = undefined;             // the route is asked again from here
}

/// Too hurt on a trip: a potion if there is one, else turn back (the trip step is over).
/// @returns {Bool} True when the person gives up the fight
function ai_npc__hurt(_a, _m, _k, _hpf) {
    var _n = npc_get(_a.aid);
    var _s = (_n == undefined) ? undefined : _n.goal;
    if (!_k.downed && ai_npc_downed(_a)) {
        _k.downed = true;
        if (_s != undefined) global.__aitrip.downed += 1;
    }
    if (_k.retreated || _k.downed) return true;
    var _limit = (_k.style == "flank") ? max(_k.retreat, global.__ainpc.rogue_flee) : _k.retreat;
    if (_hpf >= _limit) return false;
    if (_s != undefined && _s.potion) {
        _s.potion = false;
        combat_heal(_a, actor_get_hp_max(_a) * global.__aitrip.potion_heal);
        return false;
    }
    _k.retreated = true;
    if (_n == undefined) return true;                     // the arena
    global.__aitrip.retreats += 1;
    var _p = evt_scratch();
    _p.npc_id = _n.npc_id;
    evt_emit("npc_retreated", _p);
    if (_s != undefined && _s.out) ai_npc__turn_back(_n, _s);
    return true;
}

function ai_npc__turn_back(_n, _s) {
    if (_s.party > 0) npc_party_leave(_n, "hurt");
    _s.zone = "";
    if (_s.at >= array_length(_s.plan)) return;
    var _A = npc_plan_action(_s.plan[_s.at]);
    if (_A == undefined || !ai_trip_is(_A)) return;
    _s.done = 0;
    _s.at += 1;
    if (_s.at >= array_length(_s.plan)) npc_goal_complete(_n, clock_total());
    ai_action_kick(_n);
}

// =====================================================================================
// Brain
// =====================================================================================

/// @function ai_npc_brain(actor, steps)
function ai_npc_brain(_a, _steps) {
    var _G = global.__ainpc;
    var _k = ai_npc__kit(_a);
    var _m = ai_component(_a);
    if (_k == undefined || _m == undefined) { _a.ai.brain = npc__brain_idle; return; }
    var _dt = _steps * DT;
    _a.vel_x = 0; _a.vel_y = 0;
    _m.t += _dt;
    _m.repath_t += _dt;
    _m.travel_t -= _dt;
    for (var _i = 0; _i < AI_ATK_CAP; _i++) if (_m.cd[_i] > 0) _m.cd[_i] -= _dt;
    if (_a.cb.dmg_total > _k.seen) {                      // turn on whoever hits
        _k.seen = _a.cb.dmg_total;
        var _src = actor_get(_a.cb.last_aid);
        var _cur = actor_get(_m.target);
        if (ai__valid_target(_a, _src) && (!ai__valid_target(_a, _cur)
            || point_distance(_a.pos_x, _a.pos_y, _src.pos_x, _src.pos_y) < point_distance(_a.pos_x, _a.pos_y, _cur.pos_x, _cur.pos_y))) _m.target = _src.aid;
    }
    if (_a.cb.stagger_t > 0 || (_a.flags & ACTOR_F_STUNNED) != 0) return;
    if (_a.state == ActorState.CAST && !spell_is_casting(_a.aid) && _a.state_time > 0.35) actor_set_state(_a, ActorState.IDLE);
    _m.think_acc += _steps;
    if (_m.think_acc >= _G.think) {
        _m.think_acc = _m.think_acc mod _G.think;
        ai_npc__think(_a, _m, _k, _G.think * DT);
        if (_a.ai.brain != ai_npc_brain) return;
    }
    ai_npc__steer(_a, _m, _k);
    if ((_a.flags & ACTOR_F_ROOTED) != 0) { _a.vel_x = 0; _a.vel_y = 0; }
}

function ai_npc__think(_a, _m, _k, _dt) {
    var _G = global.__ainpc;
    var _hpf = actor_get_hp(_a) / max(1, actor_get_hp_max(_a));
    var _give_up = _k.adventurer && ai_npc__hurt(_a, _m, _k, _hpf);
    var _t = actor_get(_m.target);
    if (!ai__valid_target(_a, _t)) {
        _t = ai_npc__scan(_a, _m, _G.trip_sight);
        _m.target = (_t == undefined) ? -1 : _t.aid;
    }
    if (_t == undefined) {
        _m.lost_t += _dt;
        if (_m.lost_t >= _G.lost) ai_npc__end(_a, _m);
        return;
    }
    _m.lost_t = 0;
    ai__ray(_a, _m, _t);
    var _far = point_distance(_a.pos_x, _a.pos_y, _m.home_x, _m.home_y) > _G.leash;
    // tradespeople run unless cornered; the hurt run too
    var _cornered = _a.ai.stall > 0.6;
    if (_give_up || (_k.style == "civil" && !_cornered)) {
        if (_m.state != AiState.FLEE) ai__set(_a, _m, AiState.FLEE);
        if (point_distance(_a.pos_x, _a.pos_y, _t.pos_x, _t.pos_y) > _G.trip_sight) ai_npc__end(_a, _m);
        return;
    }
    if (_far) { ai_npc__end(_a, _m); return; }
    if (_m.state != AiState.CHASE) ai__set(_a, _m, AiState.CHASE);
    if (_k.style == "tank") ai_npc__taunt(_a);
    ai_npc__act(_a, _m, _k, _t);
}

/// Monsters close by that are chasing another person turn to the tank.
function ai_npc__taunt(_a) {
    var _q = global.__ainpc.q;
    var _n = actor_query_radius(_a.map_id, _a.pos_x, _a.pos_y, global.__ainpc.taunt, _q, ACTOR_KIND_ALL);
    for (var _i = 0; _i < _n; _i++) {
        var _o = _q[_i];
        if (_o.kind != ActorKind.MONSTER || !_o.alive || _o.ai == undefined || _o.ai.brain != ai_brain) continue;
        var _om = ai_component(_o);
        if (!ai_is_engaged(_om) || _om.target == _a.aid) continue;
        var _v = actor_get(_om.target);
        if (_v != undefined && _v.kind == ActorKind.NPC) _om.target = _a.aid;
    }
}

/// The most hurt person nearby under the heal line (self included).
function ai_npc__patient(_a, _range) {
    var _G = global.__ainpc;
    var _n = actor_query_radius(_a.map_id, _a.pos_x, _a.pos_y, _range, _G.q, ACTOR_KIND_ALL);
    var _best = undefined, _low = _G.heal_below;
    for (var _i = 0; _i < _n; _i++) {
        var _o = _G.q[_i];
        if (_o.kind != ActorKind.NPC || !_o.alive || actor_faction_of(_o) != actor_faction_of(_a)) continue;
        var _f = actor_get_hp(_o) / max(1, actor_get_hp_max(_o));
        if (_f < _low) { _best = _o; _low = _f; }
    }
    return _best;
}

/// One cast through the spell API; the cooldown is kept here (people have no spell book).
function ai_npc__cast(_a, _m, _slot, _id, _t) {
    var _G = global.__ainpc;
    var _aim = _G.aim;
    _aim.x = _t.pos_x; _aim.y = _t.pos_y; _aim.aid = _t.aid;
    _aim.angle = point_direction(_a.pos_x, _a.pos_y, _t.pos_x, _t.pos_y);
    if (spell_cast(_a, _id, _aim) != "") return false;
    _m.cd[_slot] = spell_def(_id).cooldown;
    _G.casts += 1;
    return true;
}

/// Heal, else an ability that fits, else the basic attack.
function ai_npc__act(_a, _m, _k, _t) {
    if (_a.state == ActorState.ATTACK || _a.state == ActorState.CAST || spell_is_casting(_a.aid)) return;
    var _d = point_distance(_a.pos_x, _a.pos_y, _t.pos_x, _t.pos_y);
    var _n = min(array_length(_k.abil), AI_ATK_CAP - 1);
    for (var _i = 0; _i < _n; _i++) {
        var _D = spell_def(_k.abil[_i]);
        if (_D == undefined || _m.cd[_i + 1] > 0) continue;
        if (array_length(_D.effects) > 0 && _D.effects[0][$ "kind"] == "heal") {
            var _p = ai_npc__patient(_a, _D.range);
            if (_p != undefined && ai_npc__cast(_a, _m, _i + 1, _k.abil[_i], _p)) return;
            continue;
        }
        if (_d - _t.hit_radius > _D.range || !_m.los) continue;
        if (array_get_index(_D.tags, "vs_undead") >= 0 && array_get_index(combat_cdef(_t.def_id).tags, "undead") < 0) continue;
        if (ai_npc__cast(_a, _m, _i + 1, _k.abil[_i], _t)) return;
    }
    if (_m.cd[0] > 0) return;
    var _A = combat_attack(_k.attack);
    if (_A == undefined || _d - _t.hit_radius > ai_attack_reach(_A) - 2) return;
    if (_A.shape == CombatShape.PROJECTILE && !_m.los) return;
    var _ang = point_direction(_a.pos_x, _a.pos_y, _t.pos_x, _t.pos_y);
    _a.facing = combat_face_of(_ang);
    _a.aim_angle = _ang;
    if (combat_attack_start(_a, _A.id, _ang)) _m.cd[0] = _A.cooldown;
}

function ai_npc__steer(_a, _m, _k) {
    var _G = global.__ainpc;
    var _t = actor_get(_m.target);
    if (_t == undefined || _a.state == ActorState.ATTACK || _a.state == ActorState.CAST) return;
    var _sp = _a.move_speed * actor_get_move_mult(_a);
    var _d = point_distance(_a.pos_x, _a.pos_y, _t.pos_x, _t.pos_y);
    if (_m.state == AiState.FLEE) {
        var _guard = (_k.style == "civil") ? ai_npc__guard(_a) : undefined;
        if (_guard != undefined) ai__travel(_a, _m, _guard.pos_x, _guard.pos_y, _sp);
        else ai__toward(_a, 2 * _a.pos_x - _t.pos_x, 2 * _a.pos_y - _t.pos_y, _sp);
        return;
    }
    if (_m.state != AiState.CHASE) return;
    if (_k.style == "kite" || _k.style == "caster" || _k.style == "healer") {
        if (_m.los && _d < _G.kite_min && _a.ai.stall < 0.6) ai__toward(_a, 2 * _a.pos_x - _t.pos_x, 2 * _a.pos_y - _t.pos_y, _sp * 0.8);
        else if (!_m.los || _d > _G.kite_max) ai__travel(_a, _m, _t.pos_x, _t.pos_y, _sp);
        else _a.facing = combat_face_of(point_direction(_a.pos_x, _a.pos_y, _t.pos_x, _t.pos_y));
        return;
    }
    var _close = _a.radius + _t.radius + 6;
    if (_m.los && _d <= _close) { _a.facing = combat_face_of(point_direction(_a.pos_x, _a.pos_y, _t.pos_x, _t.pos_y)); return; }
    if (_k.style == "flank" && _d > _close * 2) {
        // come in from the far side of whatever the target is looking at
        var _back = ai__facing_deg(_t) + 180;
        ai__travel(_a, _m, _t.pos_x + lengthdir_x(_close, _back), _t.pos_y + lengthdir_y(_close, _back), _sp);
        return;
    }
    ai__travel(_a, _m, _t.pos_x, _t.pos_y, _sp);
}

/// The nearest guard with a body, for a frightened tradesperson.
function ai_npc__guard(_a) {
    var _L = actor_list_kind(ActorKind.NPC);
    var _best = undefined, _bd = 320;
    for (var _i = 0; _i < array_length(_L); _i++) {
        var _o = _L[_i];
        if (_o == _a || !_o.alive || _o.map_id != _a.map_id) continue;
        var _k = ai_npc__kit(_o);
        if (_k == undefined || !_k.adventurer) continue;
        var _d = point_distance(_a.pos_x, _a.pos_y, _o.pos_x, _o.pos_y);
        if (_d < _bd) { _best = _o; _bd = _d; }
    }
    return _best;
}

// =====================================================================================
// Kills
// =====================================================================================

/// @function ai_npc_take_loot(victim)
/// @description loot_on_death: a kill by a townsperson goes to them or their party instead of the ground. Not when the
///              hero or a minion helped (the drop stays for the player). The one roll of the kill.
/// @returns {Bool} True when the party took it
function ai_npc_take_loot(_t) {
    var _B = _t.cb;
    if (_B == undefined || _B.last_kind != CombatCredit.NPC) return false;
    var _n = npc_get(_B.last_aid);
    if (_n == undefined) return false;
    for (var _i = 0; _i < _B.con_n; _i++) if (_B.con_kind[_i] == CombatCredit.PLAYER || _B.con_kind[_i] == CombatCredit.MINION) return false;
    var _s = npc_goal_state(_n);
    var _party = npc_party_get(_s.party);
    var _lead = (_party == undefined) ? _n : (npc_get(_party.leader) ?? _n);
    var _loot = { gold: 0, gear: [], goods: 0 };
    ai_trip__loot(_t.def_id, stats_level(_t), rng_hash(sim_seed(), _t.aid, AITRIP_SALT), _loot);
    npc_party_share(npc_party_present(_party, _lead), _loot);
    var _ls = npc_goal_state(_lead);
    _ls[$ "seen"] = (_ls[$ "seen"] ?? 0) + 1;       // this trip's kills on screen (not saved)
    global.__aitrip.kills += 1;
    return true;
}
