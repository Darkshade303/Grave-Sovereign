// scr_ai_trip (IDE folder AI) — Step 47 part B1: hunting trips. Which zone a person dares to enter, how strong they
// are, and what a finished trip brings. The fight itself is Step 45's resolver (sim_fight_group); this file only feeds
// it and hands out the result. No shared RNG stream: every roll comes from the leader's current action.
// Docs: docs/systems/npc_ai.md. On screen: scr_ai_npc. TODO(step-59): zone pressure adds to danger.

#macro AITRIP_SALT 4702

/// @function ai_trip_init()
/// @description After npc_goal_init. Balance `risk.*`.
function ai_trip_init() {
    global.__aitrip = {
        src: undefined, towns: {},
        max_ratio: data_bal("risk.max_ratio", 1.2), target: data_bal("risk.target_ratio", 0.6),
        retreat: data_bal("risk.retreat_hp", 0.35), max_kills: data_bal("risk.max_kills", 12),
        encounter: data_bal("risk.encounter_mult", 1), range: data_bal("risk.zone_max_tiles", 160),
        healer: data_bal("risk.healer_mult", 0.75), trophy: data_bal("risk.trophy_per_level", 0.5),
        potion_price: data_bal("risk.potion_price", 30), potion_heal: data_bal("risk.potion_heal", 0.35),
        retreat_kills: data_bal("risk.retreat_kill_share", 0.6), trips: 0, kills: 0, retreats: 0, downed: 0
    };
}

/// @function ai_trip_is(action)
/// @returns {Bool} True for the actions that go to a hunting zone
function ai_trip_is(_A) { return _A.resolver == "hunt" || _A.resolver == "fight"; }

// =====================================================================================
// Strength and risk
// =====================================================================================

/// @function npc_power(record)
/// @description Fighting strength at full health (the same number on and off screen). No allocation.
///              TODO(step-50): real gear.
/// @returns {Real}
function npc_power(_n) {
    return ai_npc_power(_n.cls, _n.level, npc_goal_gear(_n));
}

/// @function npc_power_at(record, hp_fraction)
/// @returns {Real} npc_power x (0.5 + 0.5 x health)
function npc_power_at(_n, _hpf) { return npc_power(_n) * (0.5 + 0.5 * clamp(_hpf, 0, 1)); }

/// Sum of the flee_hp_delta of a person's traits (brave < 0, cowardly > 0).
function ai_trip__nerve(_n) {
    var _d = 0;
    for (var _i = 0; _i < array_length(_n.traits); _i++) {
        var _t = global.__npc.trait_by[$ _n.traits[_i]];
        if (_t != undefined) _d += data_get(_t, "flee_hp_delta", 0);
    }
    return _d;
}

/// @function ai_trip_retreat_hp(record)
/// @returns {Real} HP fraction below which this person turns back
function ai_trip_retreat_hp(_n) { return clamp(global.__aitrip.retreat + ai_trip__nerve(_n), 0.1, 0.9); }

/// @function ai_trip_ratio(record)
/// @returns {Real} The highest danger / power this person accepts; never above risk.max_ratio
function ai_trip_ratio(_n) {
    var _T = global.__aitrip;
    var _c = global.__npc.class_by[$ _n.cls];
    var _class = (_c == undefined) ? 1 : data_get(_c, "risk", 1);
    return min(_T.max_ratio, _T.max_ratio * _class * (1 - ai_trip__nerve(_n)));
}

/// Typical monster strength of a spawn zone (same formula as sim_power for a creature).
function ai_trip__danger(_Z) {
    var _sum = 0, _w = 0;
    for (var _i = 0; _i < array_length(_Z.cand); _i++) {
        var _c = _Z.cand[_i];
        var _D = actor_def(_c.id);
        if (_D == undefined) continue;
        var _lv = clamp((_Z.lo + _Z.hi) div 2, _c.lo, _c.hi);
        var _hp = actor_creature_stat(_D.hp, _D.growth_hp, _lv, _D.level);
        var _dmg = actor_creature_stat(_D.damage, _D.growth_dmg, _lv, _D.level);
        _sum += sqrt(max(1, _hp) * max(1, _dmg)) * _c.w;
        _w += _c.w;
    }
    return (_w <= 0) ? 0 : _sum / _w;
}

/// @function ai_trip_zones(town_id)
/// @description Hunting zones within risk.zone_max_tiles of a town that have monsters, weakest first. Cached; empty
///              when there is no world or no species lives near this town.
/// @returns {Array} [{id, danger, dist, lo, hi, cand, tx, ty}] (shared: read only)
function ai_trip_zones(_town) {
    var _G = global.__aitrip;
    static _none = [];
    var _zones = spawn_zones();
    if (_zones == undefined) return _none;
    if (_G.src != _zones) { _G.src = _zones; _G.towns = {}; }
    var _L = _G.towns[$ _town];
    if (_L != undefined) return _L;
    var _T = town_get(_town);
    if (_T == undefined) return _none;
    _L = [];
    var _cx = _T.plan.centre[0] * TILE + 8, _cy = _T.plan.centre[1] * TILE + 8;
    for (var _i = 0; _i < array_length(_zones); _i++) {
        var _Z = _zones[_i];
        if (array_length(_Z.cand) == 0) continue;
        var _d = point_distance(_cx, _cy, _Z.x, _Z.y);
        if (_d - _Z.r > _G.range * TILE) continue;
        var _danger = ai_trip__danger(_Z);
        if (_danger <= 0) continue;
        // hunters work the side of the zone that faces home
        var _back = min(_d, _Z.r * 0.7);
        var _ang = point_direction(_Z.x, _Z.y, _cx, _cy);
        array_push(_L, { id: _Z.id, danger: _danger, dist: _d, lo: _Z.lo, hi: _Z.hi, cand: _Z.cand,
            tx: floor((_Z.x + lengthdir_x(_back, _ang)) / TILE), ty: floor((_Z.y + lengthdir_y(_back, _ang)) / TILE) });
    }
    array_sort(_L, function(_a, _b) { return (_a.danger != _b.danger) ? sign(_a.danger - _b.danger) : sign(_a.dist - _b.dist); });
    _G.towns[$ _town] = _L;
    return _L;
}

/// @function ai_trip_zone(town_id, zone_id)
/// @returns {Struct|Undefined}
function ai_trip_zone(_town, _id) {
    if (_id == "") return undefined;
    var _L = ai_trip_zones(_town);
    for (var _i = 0; _i < array_length(_L); _i++) if (_L[_i].id == _id) return _L[_i];
    return undefined;
}

/// @function ai_trip_pick(zones, power, max_ratio, target_ratio)
/// @description zones sorted weakest first: the richest one at or under the comfortable ratio, else the weakest one
///              if it is still acceptable. Pure.
/// @returns {Struct|Undefined}
function ai_trip_pick(_L, _power, _max, _target) {
    var _count = array_length(_L);
    if (_count == 0) return undefined;
    for (var _i = _count - 1; _i >= 0; _i--) if (_L[_i].danger <= _power * min(_target, _max)) return _L[_i];
    return (_L[0].danger <= _power * _max) ? _L[0] : undefined;
}

/// @function ai_trip_known(record)
/// @description The planner's `zone_known`: somewhere to hunt that this person dares to go. A town without any monster
///              zone counts as known (people hunt small game by the gate).
/// @returns {Bool}
function ai_trip_known(_n) {
    var _L = ai_trip_zones(_n.town);
    return array_length(_L) == 0 || _L[0].danger <= npc_power(_n) * ai_trip_ratio(_n);
}

// =====================================================================================
// The outcome
// =====================================================================================

/// Crowns of one kill from the Step 32 table: {gold, gear (value of gear drops), goods}.
function ai_trip__loot(_def, _level, _seed, _out) {
    var _G = global.__aitrip;
    _out.goods += ceil(_level * _G.trophy);                        // hides, ears and other trophies
    var _row = corpse_species_row(_def);
    var _tid = (_row != undefined) ? (_row[$ "loot_table"] ?? "") : "";
    if (data_row("loot_tables", _tid) == undefined) return;
    var _res = loot_roll(_tid, loot_ctx({ level: _level, tags: data_get(_row, "tags", []), credit: "npc",
        stream: rng_stream_create("npcloot", _seed), no_pity: true, no_once: true }));
    _out.gold += floor(_res.gold * (1 + data_bal("loot.gold_per_level", 0.1) * _level) + 0.5);
    for (var _i = 0; _i < array_length(_res.stacks); _i++) {
        var _st = _res.stacks[_i];
        var _v = floor(item_value(_st) * data_bal("economy.sell_ratio", 0.3));
        if (item_is_gear(item_def(_st.def_id))) array_push(_out.gear, _v);
        else _out.goods += _v;
    }
}

/// Which monster a made-up foe was: weighted draw from the zone's species.
function ai_trip__species(_Z, _roll) {
    var _total = 0;
    for (var _i = 0; _i < array_length(_Z.cand); _i++) _total += _Z.cand[_i].w;
    var _x = _roll * _total;
    for (var _k = 0; _k < array_length(_Z.cand); _k++) {
        _x -= _Z.cand[_k].w;
        if (_x < 0) return _Z.cand[_k];
    }
    return _Z.cand[array_length(_Z.cand) - 1];
}

/// Real zone monsters without a body (ids, lowest first), at most `most`.
function ai_trip__prey(_zone_id, _most) {
    var _out = [];
    var _L = sim_agents_of("spawn");
    for (var _i = 0; _i < array_length(_L) && array_length(_out) < _most; _i++) {
        var _g = _L[_i];
        if (!_g.body && !_g.dead && _g.meta.zone == _zone_id) array_push(_out, _g);
    }
    return _out;
}

/// Health fraction of a person now: the actor's while they have a body, else the record's.
function ai_trip__hpf(_g, _now) {
    if (_g == undefined) return 1;
    var _a = _g.body ? actor_get(_g.aid) : undefined;
    return (_a == undefined) ? sim_agent_hpf(_g, _now) : actor_get_hp(_a) / max(1, actor_get_hp_max(_a));
}

/// Wounds after the fight, a potion if it helps, and the retreat call.
function ai_trip__wound(_m, _loss, _downed, _now) {
    var _G = global.__aitrip;
    var _g = sim_agent(_m.npc_id);
    var _a = (_g != undefined && _g.body) ? actor_get(_g.aid) : undefined;
    var _new = _downed ? 0.05 : max(0.05, ai_trip__hpf(_g, _now) * (1 - _loss));
    var _s = npc_goal_state(_m);
    var _limit = ai_trip_retreat_hp(_m);
    if (!_downed && _new < _limit && _s.potion) {
        _new = min(1, _new + _G.potion_heal);
        _s.potion = false;
    }
    if (_a != undefined) actor_set_hp(_a, max(1, actor_get_hp_max(_a) * _new));
    else if (_g != undefined) sim_agent_set_hpf(_g, _new, _now);
    if (_new >= _limit) return;
    _G.retreats += 1;
    if (_m.npc_id <= 0) return;                         // selftest people
    var _p = evt_scratch();
    _p.npc_id = _m.npc_id;
    evt_emit("npc_retreated", _p);
}

/// A party that wins finishes the pack, the way a fight on screen ends: foes the three attrition rounds left standing
/// count as killed too. A party that loses has still killed `risk.retreat_kill_share` of the pack before it gave up
/// (on screen people turn back after most of the kills). Adds casualties (lowest id first); nothing else changes.
function ai_trip__clear_pack(_res, _side, _foes) {
    if (array_length(_side) == 0) return;
    var _dead = {};
    var _have = 0;
    for (var _c = 0; _c < array_length(_res.casualties); _c++) {
        _dead[$ string(_res.casualties[_c].id)] = true;
        if (_res.casualties[_c].side == 1) _have += 1;
    }
    var _want = (_res.winner == 0) ? array_length(_foes) : ceil(global.__aitrip.retreat_kills * array_length(_foes));
    for (var _f = 0; _f < array_length(_foes) && _have < _want; _f++) {
        if (_dead[$ string(_foes[_f].aid)] == true) continue;
        array_push(_res.casualties, { id: _foes[_f].aid, killer_id: _side[0].aid, side: 1 });
        _have += 1;
    }
}

/// @function ai_trip_resolve(agent, record, action, now)
/// @description The end of a hunt or a monster fight, for one person or their party: one call of the Step 45 resolver,
///              then kills, loot and wounds. Casualties are reported once (sim_fight_resolved); dead monsters are removed
///              by the Sim. A person who falls here dies (scr_npc_death hears sim_fight_resolved).
function ai_trip_resolve(_g, _n, _A, _now) {
    var _G = global.__aitrip;
    var _s = npc_goal_state(_n);
    var _seed = rng_hash(rng_hash(sim_seed(), _g.aid, _g.serial), AITRIP_SALT, SIM_SALT);
    var _Z = ai_trip_zone(_n.town, _s.zone);
    if (_Z == undefined) _Z = ai_trip_pick(ai_trip_zones(_n.town), npc_power(_n), ai_trip_ratio(_n), _G.target);
    var _party = npc_party_get(_s.party);
    if (_Z == undefined) {
        // no monsters live near this town: small game
        var _r = rng_hash01(_seed, 1, SIM_SALT);
        _s.loot += (_A.resolver == "hunt") ? 10 + floor(_r * 16) + _n.level : 14 + floor(_r * 24) + _n.level;
        if (_party != undefined) npc_party_disband(_party, "done");
        return;
    }
    var _members = npc_party_present(_party, _n);
    var _side = [];
    var _power = 0;
    var _healer = false;
    for (var _i = 0; _i < array_length(_members); _i++) {
        var _m = _members[_i];
        var _pw = npc_power_at(_m, ai_trip__hpf(sim_agent(_m.npc_id), _now));
        _power += _pw;
        array_push(_side, { aid: _m.npc_id, pw: _pw });
        if (npc_party_role(_m.cls) == "healer") _healer = true;
    }
    // as many monsters as the target kill count; together they are one encounter of the zone's strength
    var _want = clamp(floor(1 + 3 * _power / max(1, _Z.danger)), 1, _G.max_kills);
    // what was killed on screen already counts; a watched party that fought gets no unseen fight on top
    var _seen = _s[$ "seen"] ?? 0;
    _s[$ "seen"] = 0;
    _want -= _seen;
    if (_want <= 0 || (_g[$ "body"] == true && (_seen > 0 || ai_npc_fighting(_g.aid)))) {
        _G.trips += 1;
        _s.zone = "";
        if (_party != undefined) npc_party_disband(_party, "done");
        return;
    }
    var _prey = (_n.npc_id > 0) ? ai_trip__prey(_Z.id, _want) : [];
    var _foes = array_create(_want, undefined);
    var _kind = {};
    for (var _f = 0; _f < _want; _f++) {
        var _id = -1 - _f, _def = "", _lv = 1;
        if (_f < array_length(_prey)) {
            _id = _prey[_f].aid; _def = _prey[_f].def_id; _lv = _prey[_f].level;
        } else {
            var _c = ai_trip__species(_Z, rng_hash01(_seed, 10 + _f, SIM_SALT));
            _def = _c.id;
            _lv = clamp((_Z.lo + _Z.hi) div 2, _c.lo, _c.hi);
        }
        _foes[_f] = { aid: _id, pw: _Z.danger * _G.encounter / _want };
        _kind[$ string(_id)] = [_def, _lv];
    }
    var _res = sim_fight_group(_side, _foes, _seed, _n.npc_id > 0);
    ai_trip__clear_pack(_res, _side, _foes);
    var _loot = { gold: 0, gear: [], goods: 0 };
    var _downed = {};
    var _monsters = { casualties: [], hp_loss: [] };
    var _kills = 0;
    var _slain = [];
    for (var _d = 0; _d < array_length(_res.casualties); _d++) {
        var _dead = _res.casualties[_d];
        if (_dead.side == 0) { _downed[$ string(_dead.id)] = true; _G.downed += 1; continue; }
        var _k = _kind[$ string(_dead.id)];
        ai_trip__loot(_k[0], _k[1], rng_hash(_seed, 100 + _kills, SIM_SALT), _loot);
        array_push(_monsters.casualties, _dead);
        array_push(_slain, _k);
        _kills += 1;
    }
    // the living share the experience and the loot
    var _alive = [];
    var _sum = 0;
    for (var _l = 0; _l < array_length(_members); _l++) {
        if (_members[_l].dead) continue;
        array_push(_alive, _members[_l]);
        _sum += _side[_l].pw;
    }
    for (var _l2 = 0; _l2 < array_length(_members); _l2++) {
        var _who2 = _members[_l2];
        var _share = _side[_l2].pw / max(1, _sum);
        if (_who2.dead || _share < global.__npcprog.share_min) continue;
        for (var _x = 0; _x < array_length(_slain); _x++) npc_prog_kill(_who2, _slain[_x][0], _slain[_x][1], _share, true);
    }
    var _loss = {};
    for (var _h = 0; _h < array_length(_res.hp_loss); _h++) {
        var _row = _res.hp_loss[_h];
        if (variable_struct_exists(_kind, string(_row.id))) array_push(_monsters.hp_loss, _row);
        else _loss[$ string(_row.id)] = _row.loss;
    }
    if (_n.npc_id > 0) sim_fight_apply(_monsters);
    for (var _w = 0; _w < array_length(_members); _w++) {
        if (_members[_w].dead) continue;
        var _who = string(_members[_w].npc_id);
        var _hurt = (_loss[$ _who] ?? 0) * (_healer ? _G.healer : 1);
        ai_trip__wound(_members[_w], _hurt, _downed[$ _who] == true, _now);
    }
    if (array_length(_alive) > 0) npc_party_share(_alive, _loot);
    _G.trips += 1;
    _G.kills += _kills;
    _s.zone = "";
    if (_party != undefined) npc_party_disband(_party, "done");
}
