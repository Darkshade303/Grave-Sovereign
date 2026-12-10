// scr_sim_fight (IDE folder Sim) — Step 45 part B: the only abstract fight resolver (Steps 47, 50 and 59 call it;
// Step 53's raid table is the one exception). Docs: docs/systems/sim.md.

/// @function sim_power(agent)
/// @description Fighting strength of a record (people: npc_power).
/// @returns {Real}
function sim_power(_g) {
    var _hpf = sim_agent_hpf(_g, clock_total());
    if (_g.source == "npc") {
        var _n = npc_get(_g.aid);
        if (_n != undefined) {
            return max(1, npc_power_at(_n, _hpf));
        }
    }
    var _D = actor_def(_g.def_id);
    if (_D == undefined) return max(1, (10 + _g.level * 3) * _hpf);
    var _hp = actor_creature_stat(_D.hp, _D.growth_hp, _g.level, _D.level);
    var _dmg = actor_creature_stat(_D.damage, _D.growth_dmg, _g.level, _D.level);
    return max(1, sqrt(max(1, _hp) * max(1, _dmg)) * _hpf);
}

/// @function sim_fight_odds(pa, pb, exponent)
/// @returns {Real} Chance that side A wins: pA^e / (pA^e + pB^e). Pure.
function sim_fight_odds(_pa, _pb, _e) {
    var _a = power(max(0, _pa), _e), _b = power(max(0, _pb), _e);
    return (_a + _b <= 0) ? 0.5 : _a / (_a + _b);
}

/// @function sim_fight_rounds(side_a, side_b, seed, exponent, rounds)
/// @description sides = [{aid, pw}]. The winner is drawn from the odds; then `rounds` of attrition, the weakest of
///              each side taking the blows first. The losers' survivors flee. Pure and deterministic.
/// @returns {Struct} {winner 0|1, casualties [{id, killer_id, side}], hp_loss [{id, loss}]}
function sim_fight_rounds(_a, _b, _seed, _e, _rounds) {
    var _sides = [[], []];
    var _total = [0, 0];
    for (var _s = 0; _s < 2; _s++) {
        var _src = (_s == 0) ? _a : _b;
        for (var _i = 0; _i < array_length(_src); _i++) {
            var _p = max(1, _src[_i].pw);
            array_push(_sides[_s], { aid: _src[_i].aid, pw: _p, left: _p, dead: false });
            _total[_s] += _p;
        }
        array_sort(_sides[_s], function(_x, _y) { return (_x.pw != _y.pw) ? sign(_x.pw - _y.pw) : sign(_x.aid - _y.aid); });
    }
    var _winner = (rng_hash01(_seed, 0, SIM_SALT) < sim_fight_odds(_total[0], _total[1], _e)) ? 0 : 1;
    var _out = { winner: _winner, casualties: [], hp_loss: [] };
    for (var _r = 0; _r < _rounds; _r++) {
        for (var _t = 0; _t < 2; _t++) {
            var _roll = rng_hash01(_seed, 1 + _r * 2 + _t, SIM_SALT);
            var _pool = (_t == _winner) ? _total[_t] * (0.04 + 0.08 * _roll) : _total[_t] * (0.22 + 0.18 * _roll);
            var _foes = _sides[1 - _t];
            var _killer = (array_length(_foes) > 0) ? _foes[array_length(_foes) - 1].aid : -1;
            for (var _m = 0; _m < array_length(_sides[_t]) && _pool > 0; _m++) {
                var _u = _sides[_t][_m];
                if (_u.dead) continue;
                var _hit = min(_pool, _u.left);
                _u.left -= _hit;
                _pool -= _hit;
                if (_u.left <= 0.0001) {
                    _u.dead = true;
                    array_push(_out.casualties, { id: _u.aid, killer_id: _killer, side: _t });
                }
            }
        }
    }
    for (var _q = 0; _q < 2; _q++) {
        for (var _k = 0; _k < array_length(_sides[_q]); _k++) {
            var _v = _sides[_q][_k];
            if (_v.left < _v.pw) array_push(_out.hp_loss, { id: _v.aid, loss: 1 - max(0, _v.left) / _v.pw });
        }
    }
    return _out;
}

/// @function sim_fight_resolve(ids_a, ids_b)
/// @description Resolves a fight between agents and emits sim_fight_resolved once. It never kills anyone: the owner of
///              each casualty applies it (sim_fight_apply for monsters and animals).
/// @returns {Struct|Undefined} {sides, winner, casualties, hp_loss}; undefined if a side has no living agent
function sim_fight_resolve(_ids_a, _ids_b) {
    var _S = global.__sim;
    var _sides = [[], []];
    for (var _s = 0; _s < 2; _s++) {
        var _ids = util_deep_copy((_s == 0) ? _ids_a : _ids_b);
        array_sort(_ids, true);
        for (var _i = 0; _i < array_length(_ids); _i++) {
            var _g = sim_agent(_ids[_i]);
            if (_g != undefined && !_g.dead) array_push(_sides[_s], { aid: _g.aid, pw: sim_power(_g) });
        }
    }
    if (array_length(_sides[0]) == 0 || array_length(_sides[1]) == 0) return undefined;
    var _first = sim_agent(_sides[0][0].aid);
    var _seed = rng_hash(rng_hash(sim_seed(), _first.aid, _first.serial), _sides[1][0].aid, SIM_SALT);
    var _res = sim_fight_rounds(_sides[0], _sides[1], _seed, data_bal("sim.fight.exponent", 2), data_bal("sim.fight.rounds", 3));
    _res.sides = [_ids_a, _ids_b];
    _S.fights += 1;
    evt_emit("sim_fight_resolved", { sides: _res.sides, winner: _res.winner, casualties: _res.casualties });
    return _res;
}

/// @function sim_fight_group(side_a, side_b, seed, announce, [cause])
/// @description The same resolver for sides given as [{aid, pw}] (Step 47 trips: some foes are not agents). With
///              `announce`, emits sim_fight_resolved once; `cause` (Step 50: "ambush") rides along for Step 48.
/// @returns {Struct} {sides, winner, casualties, hp_loss}
function sim_fight_group(_a, _b, _seed, _announce, _cause = "") {
    var _res = sim_fight_rounds(_a, _b, _seed, data_bal("sim.fight.exponent", 2), data_bal("sim.fight.rounds", 3));
    var _ids = [array_create(array_length(_a), 0), array_create(array_length(_b), 0)];
    for (var _i = 0; _i < array_length(_a); _i++) _ids[0][_i] = _a[_i].aid;
    for (var _k = 0; _k < array_length(_b); _k++) _ids[1][_k] = _b[_k].aid;
    _res.sides = _ids;
    if (_announce) {
        global.__sim.fights += 1;
        var _pl = { sides: _ids, winner: _res.winner, casualties: _res.casualties };
        if (_cause != "") _pl[$ "cause"] = _cause;
        evt_emit("sim_fight_resolved", _pl);
    }
    return _res;
}

/// @function sim_fight_apply(result)
/// @description Wounds the survivors and removes dead monsters and animals (once). People die through
///              scr_npc_death (it hears sim_fight_resolved).
function sim_fight_apply(_res) {
    var _S = global.__sim;
    var _now = clock_total();
    for (var _i = 0; _i < array_length(_res.hp_loss); _i++) {
        var _g = sim_agent(_res.hp_loss[_i].id);
        if (_g == undefined || _g.body) continue;
        sim_agent_set_hpf(_g, max(0.05, sim_agent_hpf(_g, _now) * (1 - _res.hp_loss[_i].loss)), _now);
    }
    for (var _c = 0; _c < array_length(_res.casualties); _c++) {
        var _d = _res.casualties[_c];
        var _v = sim_agent(_d.id);
        if (_v == undefined || _v.body) continue;
        if (_v.kind == ActorKind.NPC) continue;
        sim__kill_abstract(_S, _v, _d.killer_id, _now);
    }
}

/// A monster or animal dies off screen: the same two events as a real death, marked `abstract`.
function sim__kill_abstract(_S, _g, _killer, _now) {
    sim_agent_sync_pos(_g, _now);
    var _D = actor_def(_g.def_id);
    var _k = sim_agent(_killer);
    var _credit = (_k != undefined && _k.kind == ActorKind.NPC) ? CombatCredit.NPC : CombatCredit.NONE;
    _g.dead = true;
    var _died = { aid: _g.aid, kind: actor_kind_name(_g.kind), def_id: _g.def_id, map_id: _g.map_id, pos_x: _g.px, pos_y: _g.py };
    _died[$ "abstract"] = true;
    evt_emit("actor_died", _died);
    var _killed = { victim_id: _g.aid, def_id: _g.def_id, level: _g.level, pos_x: _g.px, pos_y: _g.py, map_id: _g.map_id,
        credit: { kind: combat_credit_name(_credit), actor_id: _killer, owner_id: -1, source_id: "" },
        contributors: [], contributor_n: 0, spell_id: "" };
    _killed[$ "abstract"] = true;
    evt_emit("actor_killed", _killed);
    // a body to find only close to where the hero can see it
    var _A = global.__actor;
    if (_D != undefined && _g.map_id == _A.cur_map && point_distance(_g.px, _g.py, _A.ref_x, _A.ref_y) <= _S.cfg.near + CHUNK_PX)
        combat_corpse_add_abstract(_g.aid, _g.def_id, _g.level, _g.px, _g.py, _g.map_id, _credit, _killer);
    _S.casualties += 1;
    sim_agent_remove(_g.aid, false);
}
