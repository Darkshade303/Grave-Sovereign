// scr_econ_caravan (IDE folder Economy) — Step 50 part B: caravans. Crew, departure, legs on the road, ambush checks
// through the Step 45 resolver, arrival, the return cargo, the end of a trip; what the crew does; the wagon as Sim source
// `caravan` (a body inside Near walks the road, loot verb). Graph, memories, rules, requests and the save are in
// scr_econ_trade. Docs: docs/systems/economy.md.

// =====================================================================================
// Caravans: crew, departure, legs, arrival, return, end
// =====================================================================================

/// @function econ_caravans()
/// @returns {Array<Struct>} Active caravans in id order (shared: read only)
function econ_caravans() { return global.__ectr.cvs; }

/// @function econ_caravan(id)
/// @returns {Struct|Undefined} {id, home, from, dst, to, st, cargo [[good, qty, unit]], master, guards, wagons, wagon,
///          t0, eta, due, leg, ...} (read only)
function econ_caravan(_id) {
    var _L = global.__ectr.cvs;
    for (var _i = 0; _i < array_length(_L); _i++) if (_L[_i].id == _id) return _L[_i];
    return undefined;
}

/// @function econ_caravan_of(npc_id)
/// @returns {Real} Id of the caravan this person travels with, -1 when none
function econ_caravan_of(_npc_id) {
    if (!variable_global_exists("__ectr") || global.__ectr == undefined) return -1;
    return global.__ectr.crew[$ string(_npc_id)] ?? -1;
}

/// @function econ_caravan_state_name(state)
/// @returns {String} loading | travelling | ambushed | arrived | returning
function econ_caravan_state_name(_s) {
    static _names = ["loading", "travelling", "ambushed", "arrived", "returning"];
    return (_s >= 0 && _s < array_length(_names)) ? _names[_s] : "?";
}

function econ_trade__by_wagon(_aid) {
    var _L = global.__ectr.cvs;
    for (var _i = 0; _i < array_length(_L); _i++) if (_L[_i].wagon == _aid) return _L[_i];
    return undefined;
}

function econ_trade__count_home(_town) {
    var _n = 0;
    var _L = global.__ectr.cvs;
    for (var _i = 0; _i < array_length(_L); _i++) if (_L[_i].home == _town) _n += 1;
    return _n;
}

/// Free to join a caravan: alive, nameless (not essential), not on a caravan or resting from one, not downed, not in a
/// party or an escort, and registered with the Sim.
function econ_trade__free(_n, _now) {
    if (_n.dead || _n.tier == NpcTier.ESSENTIAL || _n.def_id != "") return false;
    var _R = global.__ectr;
    var _key = string(_n.npc_id);
    if (_R.crew[$ _key] != undefined || (_R.rest[$ _key] ?? -1) > _now) return false;
    if (npc_death_downed(_n)) return false;
    var _s = _n.goal;
    if (_s != undefined && (_s.party > 0 || _s.dest != "")) return false;
    return sim_agent(_n.npc_id) != undefined;
}

/// A master (by econ.caravan.master_jobs order) and up to `want` guards (adventurer classes, guard_jobs order).
function econ_trade__crew_pick(_town, _want, _now) {
    var _B = global.__ectr.bal;
    var _L = npc_town_list(_town);
    var _master = undefined;
    for (var _j = 0; _j < array_length(_B.master_jobs) && _master == undefined; _j++) {
        for (var _i = 0; _i < array_length(_L) && _master == undefined; _i++) {
            if (_L[_i].job == _B.master_jobs[_j] && econ_trade__free(_L[_i], _now)) _master = _L[_i];
        }
    }
    if (_master == undefined) return undefined;
    var _guards = [];
    for (var _j2 = 0; _j2 < array_length(_B.guard_jobs) && array_length(_guards) < _want; _j2++) {
        for (var _i2 = 0; _i2 < array_length(_L) && array_length(_guards) < _want; _i2++) {
            var _p = _L[_i2];
            if (_p.job != _B.guard_jobs[_j2] || _p.npc_id == _master.npc_id || !econ_trade__free(_p, _now)) continue;
            var _c = global.__npc.class_by[$ _p.cls];
            if (_c == undefined || _c.mode != "adventurer") continue;
            array_push(_guards, _p.npc_id);
        }
    }
    return { master: _master.npc_id, guards: _guards };
}

/// Urgent requests pay the crew: econ.caravan.urgent_reward_share of the premium a request paid above the market price,
/// from the paying town's treasury to the master and guards still alive (equal shares, the master gets the rest).
function econ_trade__reward(_cv, _payer, _premium) {
    var _R = global.__ectr;
    var _T = town_get(_payer);
    if (_T == undefined || _premium <= 0) return 0;
    var _ids = econ_trade__crew_ids(_cv);
    var _alive = [];
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _n = npc_get(_ids[_i]);
        if (_n != undefined && !_n.dead) array_push(_alive, _n);
    }
    var _k = array_length(_alive);
    var _a = min(max(0, _T.treasury), floor(_premium * _R.bal.reward_share));
    if (_k == 0 || _a <= 0) return 0;
    _T.treasury -= _a;
    var _share = _a div _k;
    for (var _j = 0; _j < _k; _j++) _alive[_j].gold += _share + ((_j == 0) ? _a - _share * _k : 0);
    _R.stats.crew_reward += _a;
    return _a;
}

/// Treasury to treasury (floored, never more than the payer has). Returns what was paid.
function econ_trade__pay(_from, _to, _amount) {
    if (_from == _to) return 0;
    var _Tf = town_get(_from), _Tt = town_get(_to);
    if (_Tf == undefined || _Tt == undefined) return 0;
    var _a = min(max(0, _Tf.treasury), floor(max(0, _amount)));
    _Tf.treasury -= _a;
    _Tt.treasury += _a;
    return _a;
}

/// Minute a caravan leaves home: after loading, not before the town's morning hour (spread by town).
function econ_trade__depart_min(_home, _now) {
    var _B = global.__ectr.bal;
    var _dep = (_now div 1440) * 1440 + _B.depart_hour * 60 + (rng_string_hash(_home) mod 120);
    return max(_now + _B.load_min, _dep);
}

function econ_trade__road_params(_cv, _E) {
    var _n = array_length(_E.pts);
    return { e: _E.key, x0: _E.pts[0], y0: _E.pts[1], x1: _E.pts[_n - 2], y1: _E.pts[_n - 1], t0: _cv.t0, t1: _cv.eta };
}

/// Where the caravan is now [px, py].
function econ_trade__pos(_cv, _now) {
    var _moving = (_cv.st == CaravanState.TRAVELLING || _cv.st == CaravanState.RETURNING || _cv.st == CaravanState.AMBUSHED) && _now < _cv.eta;
    var _E = _moving ? econ_route(_cv.from, _cv.dst) : undefined;
    if (_E == undefined) {
        var _at = (_cv.st == CaravanState.LOADING) ? _cv.home : (((_cv.st == CaravanState.ARRIVED || _cv.st == CaravanState.TRAVELLING)) ? _cv.to : _cv.home);
        return econ_town_point(_at);
    }
    var _out = [0, 0];
    sim_path_point(_E.pts, _E.len * clamp((_now - _cv.t0) / max(1, _cv.eta - _cv.t0), 0, 1), _E.len, _out);
    return _out;
}

/// @function econ_caravan_pos(id)
/// @returns {Array|Undefined} [px, py] of a caravan now
function econ_caravan_pos(_id) {
    var _cv = econ_caravan(_id);
    return (_cv == undefined) ? undefined : econ_trade__pos(_cv, clock_total());
}

function econ_trade__crew_ids(_cv) {
    var _ids = [];
    if (_cv.master > 0) array_push(_ids, _cv.master);
    for (var _i = 0; _i < array_length(_cv.guards); _i++) array_push(_ids, _cv.guards[_i]);
    return _ids;
}

/// Makes the crew decide again now (econ_crew_think takes over, or their routine once released).
function econ_trade__crew_kick(_ids) {
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _n = npc_get(_ids[_i]);
        if (_n != undefined && !_n.dead) ai_action_kick(_n);
    }
}

/// Loads the planned goods out of the home stockpile, pays the guards and puts the wagon at the town point. A buying
/// trip (plan.buy, econ_trade_buy_plan) leaves empty: its lines are what it hopes to buy, the guards are paid on that.
function econ_trade__depart(_home, _plan, _crew, _wagons, _now, _forced) {
    var _R = global.__ectr;
    var _B = _R.bal;
    var _H = econ_town(_home);
    var _T = town_get(_home);
    if (_H == undefined || _T == undefined) return undefined;
    var _buy = _plan[$ "buy"] ?? false;
    var _cargo = [];
    var _val = 0;
    for (var _i = 0; _i < array_length(_plan.lines) && !_buy; _i++) {
        var _l = _plan.lines[_i];
        var _q = min(_l[1], floor(_H.stock[_l[0]]));
        if (_q < 1) continue;
        _H.stock[_l[0]] -= _q;                                   // goods leave the stockpile once, here
        array_push(_cargo, [_l[0], _q, _l[2]]);
        _val += _q * _l[2];
        if (!_forced && _l[3] < _B.margin - 0.000001) _R.stats.margin_bad += 1;
        econ_trade__log(_home, _plan.to, _l[0], _q, _l[3], _forced);
    }
    if (array_length(_cargo) == 0 && !_buy) return undefined;
    // the guards' pay: 8 % of the cargo value (a buying trip: of what it means to buy), from the home treasury (the town
    // is the merchants' purse)
    var _ng = array_length(_crew.guards);
    var _pay = (_ng > 0) ? min(max(0, _T.treasury), floor((_buy ? _plan.value : _val) * _B.guard_pay)) : 0;
    if (_pay > 0) {
        _T.treasury -= _pay;
        var _share = _pay div _ng;
        for (var _k = 0; _k < _ng; _k++) {
            var _p = npc_get(_crew.guards[_k]);
            if (_p != undefined) _p.gold += _share + ((_k == 0) ? _pay - _share * _ng : 0);
        }
    }
    var _at = econ_town_point(_home);
    var _cv = { id: _R.next_id, home: _home, from: _home, dst: _plan.to, to: _plan.to, st: CaravanState.LOADING, cargo: _cargo,
                master: _crew.master, guards: _crew.guards, wagons: _wagons, wagon: -1, t0: _now, eta: _now,
                due: econ_trade__depart_min(_home, _now), leg: 0, chk: 0, nchk: 0, next_chk: -1,
                news: econ_trade_snapshot(_home, _now div 1440), value: _val, forced: _forced, hit: false, dead: false, iid: -1 };
    _R.next_id += 1;
    array_push(_R.cvs, _cv);
    var _ids = econ_trade__crew_ids(_cv);
    for (var _c = 0; _c < array_length(_ids); _c++) _R.crew[$ string(_ids[_c])] = _cv.id;
    var _g = sim_agent_add(ECONTR_SRC, 0, ActorKind.NPC, ECONTR_WAGON, WMAPS_OVERWORLD, _at[0], _at[1], 1, 1, { meta: { cv: _cv.id } });
    _cv.wagon = _g.aid;
    sim_action_set(_g, "idle_at", { px: _at[0], py: _at[1], dur: max(1, _cv.due - _now) }, _now);
    econ_trade__crew_kick(_ids);
    _R.stats.trips += 1;
    town_log(_T, "caravan #" + string(_cv.id) + " to " + _cv.to + (_buy ? " goes to buy" : " is loading"));
    return _cv;
}

/// @function econ_trade_spawn(from_town, to_town)
/// @description Console `caravan spawn`: a caravan now, with the best cargo for that road whatever the margin.
/// @returns {String} "" or why not
function econ_trade_spawn(_from, _to) {
    var _R = global.__ectr;
    var _B = _R.bal;
    if (!econ_ready()) return "the economy is not running (econ ensure)";
    if (econ_route(_from, _to) == undefined) return "no road from " + _from + " to " + _to + " (econ routes " + _from + ")";
    if (array_length(_R.cvs) >= _B.cap) return "the world already has " + string(_B.cap) + " caravans";
    var _T = town_get(_from);
    var _tier = clamp(_T.tier - 1, 0, array_length(_B.wagons) - 1);
    var _wagons = _B.wagons[_tier];
    var _now = clock_total();
    var _crew = econ_trade__crew_pick(_from, clamp(1 + _wagons, _B.g_min, _B.g_max), _now);
    if (_crew == undefined) return _from + " has no free caravan master (jobs " + string(_B.master_jobs) + ")";
    var _plan = econ_trade_plan(_from, _to, max(100, floor(max(0, _T.treasury) * _B.budget)), _wagons * _B.wagon_units, clock_day_index(), true);
    if (_plan == undefined) return _from + " has nothing above its minimum stock to send";
    var _cv = econ_trade__depart(_from, _plan, _crew, _wagons, _now, true);
    if (_cv == undefined) return "nothing could be loaded";
    _cv.due = _now + _B.load_min;                               // no waiting for the morning
    return "";
}

/// A leg starts: wagon and crew take the road (one `econ_road` action each, all by the caravan's clock).
function econ_trade__leg(_cv, _from, _to, _now, _state) {
    var _R = global.__ectr;
    var _E = econ_route(_from, _to);
    if (_E == undefined) { econ_trade__end(_cv, "no road"); return; }
    _cv.from = _from;
    _cv.dst = _to;
    _cv.st = _state;
    _cv.t0 = _now;
    _cv.eta = _now + _E.minutes;
    _cv.leg += 1;
    _cv.nchk = max(1, ceil(_E.minutes / 1440));                  // one ambush check per game day (or part) on the road
    _cv.chk = 0;
    _cv.next_chk = _cv.t0 + floor(_E.minutes * 0.5 / _cv.nchk);
    var _p = econ_trade__road_params(_cv, _E);
    var _g = sim_agent(_cv.wagon);
    if (_g != undefined) sim_action_set(_g, ECONTR_ROAD, util_struct_copy(_p), _now);
    var _ids = econ_trade__crew_ids(_cv);
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _ag = sim_agent(_ids[_i]);
        var _n = npc_get(_ids[_i]);
        if (_ag == undefined || _n == undefined || _n.dead) continue;
        var _was = _n.act;
        _n.act = NPCLIFE_WALK;
        npc_life__staffed(_n, _was);
        sim_action_set(_ag, ECONTR_ROAD, util_struct_copy(_p), _now);
    }
    if (_state == CaravanState.TRAVELLING) {
        _R.stats.departed += 1;
        evt_emit("econ_caravan_departed", { caravan_id: _cv.id, from: _from, to: _to });
    }
}

/// Coarse Sim hook (every 10 game minutes, order 300): every caravan moves on in id order.
function econ_trade__hook(_now, _state) {
    var _R = global.__ectr;
    if (_R == undefined) return true;
    var _n = array_length(_R.cvs);
    if (_n == 0) return true;
    var _ids = array_create(_n, 0);
    for (var _i = 0; _i < _n; _i++) _ids[_i] = _R.cvs[_i].id;
    for (var _k = 0; _k < _n; _k++) {
        var _cv = econ_caravan(_ids[_k]);
        if (_cv != undefined) econ_trade__step(_cv, _now);
    }
    return true;
}

function econ_trade__step(_cv, _now) {
    var _R = global.__ectr;
    switch (_cv.st) {
        case CaravanState.LOADING:
            if (_now >= _cv.due) econ_trade__leg(_cv, _cv.home, _cv.to, _now, CaravanState.TRAVELLING);
            break;
        case CaravanState.TRAVELLING:
        case CaravanState.RETURNING:
            while (!_cv.dead && _cv.chk < _cv.nchk && _cv.next_chk >= 0 && _cv.next_chk <= min(_now, _cv.eta - 1)) {
                if (!econ_trade__check(_cv, _now)) return;
            }
            if (_cv.dead || _now < _cv.eta) break;
            if (_now > _cv.eta + max(1, _cv.eta - _cv.t0)) _R.stats.stuck += 1;      // later than 2 x ETA (never by construction)
            if (_cv.st == CaravanState.TRAVELLING) econ_trade__arrive(_cv, _now); else econ_trade__home(_cv, _now);
            break;
        case CaravanState.ARRIVED:
            if (_now >= _cv.due) econ_trade__return(_cv, _now);
            break;
    }
}

/// Guards (else the master) as resolver units [{aid, pw}].
function econ_trade__side(_cv, _now) {
    var _side = [];
    for (var _i = 0; _i < array_length(_cv.guards); _i++) {
        var _n = npc_get(_cv.guards[_i]);
        var _g = sim_agent(_cv.guards[_i]);
        if (_n == undefined || _n.dead || _g == undefined) continue;
        array_push(_side, { aid: _n.npc_id, pw: npc_power_at(_n, sim_agent_hpf(_g, _now)) });
    }
    if (array_length(_side) == 0 && _cv.master > 0) {
        var _m = npc_get(_cv.master);
        var _mg = sim_agent(_cv.master);
        if (_m != undefined && !_m.dead && _mg != undefined) array_push(_side, { aid: _m.npc_id, pw: npc_power_at(_m, sim_agent_hpf(_mg, _now)) });
    }
    return _side;
}

/// One ambush check of the current leg. False when the caravan did not survive it.
function econ_trade__check(_cv, _now) {
    var _R = global.__ectr;
    var _B = _R.bal;
    var _wg = sim_agent(_cv.wagon);
    if (_wg != undefined && _wg.body) {
        // the hero can see it: an ambush on screen is a raid of Step 53, so the check waits (and lapses at the gate)
        _cv.next_chk += _B.retry;
        if (_cv.next_chk >= _cv.eta) _cv.chk = _cv.nchk;
        return true;
    }
    var _k = _cv.chk;
    _cv.chk += 1;
    _cv.next_chk = (_cv.chk < _cv.nchk) ? _cv.t0 + floor((_cv.eta - _cv.t0) * (_cv.chk + 0.5) / _cv.nchk) : -1;
    var _E = econ_route(_cv.from, _cv.dst);
    if (_E == undefined) return true;
    var _side = econ_trade__side(_cv, _now);
    var _gp = 0;
    for (var _i = 0; _i < array_length(_side); _i++) _gp += _side[_i].pw;
    var _t = econ_threat_power(_E.danger, _E.level);
    var _seed = rng_hash(rng_hash(sim_seed(), _cv.id, _cv.leg), _k, ECONTR_SALT);
    if (rng_hash01(_seed, 0, ECONTR_SALT) >= econ_ambush_p(_E.danger, _gp, _t)) return true;
    return econ_trade__ambush(_cv, _side, _t, _seed, _now);
}

/// Bandits attack: one call of the Step 45 resolver (guards against threat power split into bandits). The dead are
/// applied by Step 48 (cause `ambush`, it hears sim_fight_resolved); survivors are wounded here.
function econ_trade__ambush(_cv, _side, _t, _seed, _now) {
    var _R = global.__ectr;
    var _B = _R.bal;
    _R.stats.ambushes += 1;
    var _was = _cv.st;
    _cv.st = CaravanState.AMBUSHED;
    var _pos = econ_trade__pos(_cv, _now);
    var _out = "destroyed";
    if (array_length(_side) > 0) {
        var _k = clamp(ceil(_t / _B.b_unit), 1, _B.b_max);
        var _foes = array_create(_k, undefined);
        for (var _f = 0; _f < _k; _f++) _foes[_f] = { aid: -1 - _f, pw: _t / _k };
        var _res = sim_fight_group(_side, _foes, _seed, true, "ambush");
        for (var _h = 0; _h < array_length(_res.hp_loss); _h++) {
            var _row = _res.hp_loss[_h];
            if (_row.id <= 0) continue;
            var _ag = sim_agent(_row.id);
            if (_ag != undefined && !_ag.body) sim_agent_set_hpf(_ag, max(0.05, sim_agent_hpf(_ag, _now) * (1 - _row.loss)), _now);
        }
        var _fallen = 0;
        for (var _c = 0; _c < array_length(_res.casualties); _c++) if (_res.casualties[_c].side == 0) _fallen += 1;
        if (_res.winner == 0) _out = "delivered";
        else if (_fallen < array_length(_side)) _out = "partial";
    }
    if (_cv.dead) return false;                                   // the master fell in the fight (npc_died ended it)
    var _lost = 0;
    if (_out == "partial") {
        var _share = lerp(_B.part_lo, _B.part_hi, rng_hash01(_seed, 1, ECONTR_SALT));
        for (var _i = 0; _i < array_length(_cv.cargo); _i++) {
            var _q = floor(_cv.cargo[_i][1] * _share);
            _cv.cargo[_i][1] -= _q;
            _lost += _q * _cv.cargo[_i][2];
        }
        _R.stats.partial += 1;
    } else if (_out == "destroyed") {
        for (var _j = 0; _j < array_length(_cv.cargo); _j++) _lost += _cv.cargo[_j][1] * _cv.cargo[_j][2];
        _R.stats.destroyed += 1;
    }
    _R.stats.lost_value += _lost;
    if (_out != "delivered") _cv.hit = true;
    // Step 53: the stolen cargo goes to the nearest bandit source (raid__on_caravan hears the event below)
    evt_emit("econ_caravan_ambushed", { caravan_id: _cv.id, pos: _pos, outcome: _out, cargo_lost: round(_lost) });
    if (_out != "delivered") {
        var _TH = town_get(_cv.home), _TT = town_get(_cv.to);
        if (_TH != undefined && _TT != undefined) {
            chron_add("caravan", chron_region_of(_TH), _cv.home, (_out == "destroyed") ? "chron.econ.caravan_lost" : "chron.econ.caravan_raided",
                [T(_TH.name_key), T(_TT.name_key), round(_lost)], (_out == "destroyed") ? 0.4 : 0.2);
        }
    }
    if (_out == "destroyed") { econ_trade__end(_cv, "destroyed"); return false; }
    _cv.st = _was;
    return true;
}

/// At the destination: goods into its stockpile, requests filled, the destination's buyers pay (tariff kept there),
/// each side learns the other's prices.
function econ_trade__arrive(_cv, _now) {
    var _R = global.__ectr;
    var _B = _R.bal;
    var _D = econ_town(_cv.to);
    if (_D == undefined || town_get(_cv.home) == undefined) { econ_trade__end(_cv, "town gone"); return; }
    var _day = _now div 1440;
    var _val = 0, _tar = 0, _prem = 0;
    for (var _i = 0; _i < array_length(_cv.cargo); _i++) {
        var _g = _cv.cargo[_i][0], _q = _cv.cargo[_i][1];
        if (_q <= 0) continue;
        _D.stock[_g] += _q;
        var _fill = econ_trade__fill(_cv.to, _g, _q, "caravan");
        var _price = econ_price(_cv.to, econ_good(_g).id);
        var _pay = _fill[1] + (_q - _fill[0]) * _price;
        _prem += max(0, _fill[1] - _fill[0] * _price);
        _val += _pay;
        _tar += _pay * econ_tariff(_cv.home, _cv.to, _g);
    }
    _cv.cargo = [];
    econ_trade__pay(_cv.to, _cv.home, _val - _tar);
    econ_trade__reward(_cv, _cv.home, _prem);
    _R.stats.tariffs += floor(_tar);
    _R.stats.value += _val;
    econ_trade__tv(_cv.to, _val);
    econ_trade__tv(_cv.home, _val);
    econ_trade__remember(_cv.to, _cv.home, _cv.news);
    _cv.news = econ_trade_snapshot(_cv.to, _day);
    _cv.st = CaravanState.ARRIVED;
    _cv.due = _now + _B.unload_min;
    var _at = econ_town_point(_cv.to);
    var _wg = sim_agent(_cv.wagon);
    if (_wg != undefined) sim_action_set(_wg, "idle_at", { px: _at[0], py: _at[1], dur: _B.unload_min }, _now);
    econ_trade__crew_kick(econ_trade__crew_ids(_cv));
    _R.stats.arrived += 1;
    // Step 57: `escorted` = the hero is with the wagon (its body is on screen) or waits at the gate (escort postings)
    var _h = actor_player_hero();
    var _esc = (_wg != undefined && _wg.body) || (_h != undefined && _h.map_id == WMAPS_OVERWORLD && point_distance(_h.pos_x, _h.pos_y, _at[0], _at[1]) <= 24 * TILE);
    evt_emit("econ_caravan_arrived", { caravan_id: _cv.id, from: _cv.home, to: _cv.to, escorted: _esc });
}

/// Unloaded: buy a return cargo for home if the margin rule allows (home pays the destination), then take the road back.
function econ_trade__return(_cv, _now) {
    var _R = global.__ectr;
    var _B = _R.bal;
    var _TH = town_get(_cv.home);
    var _D = econ_town(_cv.to);
    if (_TH != undefined && _D != undefined) {
        var _plan = econ_trade_plan(_cv.to, _cv.home, floor(max(0, _TH.treasury) * _B.budget), _cv.wagons * _B.wagon_units, _now div 1440, false, 0);
        if (_plan != undefined) {
            var _cost = 0;
            for (var _i = 0; _i < array_length(_plan.lines); _i++) {
                var _l = _plan.lines[_i];
                var _q = min(_l[1], floor(_D.stock[_l[0]]));
                if (_q < 1) continue;
                _D.stock[_l[0]] -= _q;
                array_push(_cv.cargo, [_l[0], _q, _l[2]]);
                _cost += _q * _l[2];
                if (_l[3] < _B.margin - 0.000001) _R.stats.margin_bad += 1;
                econ_trade__log(_cv.to, _cv.home, _l[0], _q, _l[3], false);
            }
            econ_trade__pay(_cv.home, _cv.to, _cost);
        }
    }
    econ_trade__leg(_cv, _cv.to, _cv.home, _now, CaravanState.RETURNING);
}

/// Home again: the return cargo goes into the home stockpile, home learns the destination's prices, the crew is free.
function econ_trade__home(_cv, _now) {
    var _R = global.__ectr;
    var _H = econ_town(_cv.home);
    var _val = 0, _prem = 0;
    if (_H != undefined) {
        for (var _i = 0; _i < array_length(_cv.cargo); _i++) {
            var _g = _cv.cargo[_i][0], _q = _cv.cargo[_i][1];
            _H.stock[_g] += _q;
            _val += _q * _cv.cargo[_i][2];
            // home's own requests count the goods; what home offered above the purchase price is the crew's reward
            var _fill = econ_trade__fill(_cv.home, _g, _q, "caravan");
            _prem += max(0, _fill[1] - _fill[0] * _cv.cargo[_i][2]);
        }
    }
    _cv.cargo = [];
    econ_trade__reward(_cv, _cv.home, _prem);
    if (_val > 0) {
        econ_trade__tv(_cv.home, _val);
        econ_trade__tv(_cv.to, _val);
        _R.stats.value += _val;
    }
    econ_trade__remember(_cv.home, _cv.to, _cv.news);
    _R.stats.done += 1;
    if (_cv.hit) _R.stats.lost_trips += 1;
    econ_trade__end(_cv, "");
}

/// Removes a caravan (once): wagon agent and its body go, the crew is released and the master rests.
function econ_trade__end(_cv, _why) {
    if (_cv.dead) return;
    var _R = global.__ectr;
    _cv.dead = true;
    var _ix = array_get_index(_R.cvs, _cv);
    if (_ix >= 0) array_delete(_R.cvs, _ix, 1);
    if (_why != "") {
        _R.stats.ended += 1;
        _R.stats.lost_trips += 1;
        var _T = town_get(_cv.home);
        if (_T != undefined) town_log(_T, "caravan #" + string(_cv.id) + " lost: " + _why);
    }
    var _ids = econ_trade__crew_ids(_cv);
    var _now = clock_total();
    for (var _i = 0; _i < array_length(_ids); _i++) variable_struct_remove(_R.crew, string(_ids[_i]));
    if (_cv.master > 0) _R.rest[$ string(_cv.master)] = _now + _R.bal.rest_min;
    if (_cv.iid >= 0) { actor_interact_unregister(_cv.iid); _cv.iid = -1; }
    if (_cv.wagon > 0) {
        var _w = _cv.wagon;
        _cv.wagon = -1;
        if (sim_agent(_w) != undefined) sim_agent_remove(_w, true);
    }
    econ_trade__crew_kick(_ids);
}

/// A crew member died (any cause): out of the crew; without its master the caravan is abandoned and its cargo lost.
function econ_trade__on_npc_died(_pl) {
    var _R = global.__ectr;
    if (_R == undefined) return;
    var _key = string(_pl.npc_id);
    var _cid = _R.crew[$ _key];
    if (_cid == undefined) return;
    variable_struct_remove(_R.crew, _key);
    var _cv = econ_caravan(_cid);
    if (_cv == undefined) return;
    var _ix = array_get_index(_cv.guards, _pl.npc_id);
    if (_ix >= 0) array_delete(_cv.guards, _ix, 1);
    if (_cv.master == _pl.npc_id) {
        _cv.master = -1;
        _R.stats.abandoned += 1;
        econ_trade__end(_cv, "its master died");
    }
}

// =====================================================================================
// Crew behaviour (npc_life_think asks first)
// =====================================================================================

/// @function econ_crew_think(agent, record, now)
/// @description A caravan's master or guard follows the caravan instead of the routine: on the road the `econ_road`
///              action by the caravan's clock, in town a spot at the town point until the caravan moves on.
/// @returns {Bool} True when an action was started
function econ_crew_think(_g, _n, _now) {
    if (!variable_global_exists("__ectr") || global.__ectr == undefined) return false;
    var _R = global.__ectr;
    var _cid = _R.crew[$ string(_n.npc_id)];
    if (_cid == undefined) return false;
    var _cv = econ_caravan(_cid);
    if (_cv == undefined) { variable_struct_remove(_R.crew, string(_n.npc_id)); return false; }
    var _was = _n.act;
    if ((_cv.st == CaravanState.TRAVELLING || _cv.st == CaravanState.RETURNING) && _now < _cv.eta) {
        var _E = econ_route(_cv.from, _cv.dst);
        if (_E != undefined) {
            _n.act = NPCLIFE_WALK;
            npc_life__staffed(_n, _was);
            sim_action_set(_g, ECONTR_ROAD, econ_trade__road_params(_cv, _E), _now);
            return true;
        }
    }
    var _at = (_cv.st == CaravanState.LOADING) ? _cv.home : (((_cv.st == CaravanState.ARRIVED || _cv.st == CaravanState.TRAVELLING)) ? _cv.to : _cv.home);
    var _p = econ_town_point(_at);
    var _sx = _p[0] + ((_n.serial mod 5) - 2) * TILE, _sy = _p[1] + (((_n.serial div 5) mod 3) - 1) * TILE;
    if (point_distance(_g.px, _g.py, _sx, _sy) > TILE * 6) {
        _n.act = NPCLIFE_WALK;
        npc_life__staffed(_n, _was);
        sim_action_set(_g, "travel", { x0: _g.px, y0: _g.py, x1: _sx, y1: _sy }, _now);
        return true;
    }
    _n.act = "outing";
    npc_life__staffed(_n, _was);
    sim_action_set(_g, "idle_at", { px: _g.px, py: _g.py, dur: clamp(_cv.due - _now, 5, 30), home: 0 }, _now);
    return true;
}

// =====================================================================================
// The wagon: Sim source `caravan` (a body inside Near walks the road; loot verb)
// =====================================================================================

function econ_trade__src_valid(_g) { return econ_trade__by_wagon(_g.aid) != undefined; }

function econ_trade__src_allowed(_g) { return _g.map_id == WMAPS_OVERWORLD; }

function econ_trade__src_mat(_g) {
    var _cv = econ_trade__by_wagon(_g.aid);
    if (_cv == undefined) return undefined;
    var _a = actor_create(ECONTR_WAGON, _g.map_id, _g.px, _g.py, { aid: _g.aid, transient: true });
    if (_a == undefined) return undefined;
    _a.ai = { brain: econ_trade__brain, mode: 0, tx: 0, ty: 0, wait: 0, stall: 0 };
    _a.blocker = true;
    if (_cv.iid >= 0) actor_interact_unregister(_cv.iid);
    _cv.iid = actor_interact_register(InteractKind.GENERIC, _g.map_id, _a.pos_x, _a.pos_y,
        [actor_interact_verb("loot", "interact.verb.loot", "econ_loot_wagon", 1.0)], { follow_aid: _a.aid, owner: ECONTR_OWNER, data: _cv.id });
    return _a;
}

function econ_trade__src_demat(_g, _a) {
    var _cv = econ_trade__by_wagon(_g.aid);
    if (_cv != undefined && _cv.iid >= 0) { actor_interact_unregister(_cv.iid); _cv.iid = -1; }
}

/// The wagon's body was destroyed (struck down): the caravan and its cargo are lost. The Sim removes the agent.
function econ_trade__src_gone(_g) {
    var _cv = econ_trade__by_wagon(_g.aid);
    if (_cv == undefined) return;
    if (_cv.iid >= 0) { actor_interact_unregister(_cv.iid); _cv.iid = -1; }
    _cv.wagon = -1;
    global.__ectr.stats.destroyed += 1;
    econ_trade__end(_cv, "wagon destroyed");
}

/// Wagon body: walks its road with local paths (sim_walk_brain), stands still otherwise.
function econ_trade__brain(_a, _steps) {
    if (sim_walk_brain(_a)) return;
    _a.vel_x = 0;
    _a.vel_y = 0;
}

/// Interact `loot` on a wagon: its cargo as items (goods without an item stay on the wagon). TODO(step-52): a crime,
/// and the guards do not react yet.
function econ_trade__loot(_I, _verb, _actor) {
    var _R = global.__ectr;
    var _cv = econ_caravan(_I.data);
    if (_cv == undefined) return "";
    var _took = 0, _val = 0;
    for (var _i = 0; _i < array_length(_cv.cargo); _i++) {
        var _l = _cv.cargo[_i];
        var _it = econ_good(_l[0]).first;
        if (_it == undefined || _l[1] < _it[1]) continue;
        var _n = floor(_l[1] / max(1, _it[1]));
        if (_n <= 0 || item_def(_it[0]) == undefined) continue;
        inv_give(item_create(_it[0], _n));
        _l[1] -= _n * _it[1];
        _val += _n * _it[1] * _l[2];
        _took += _n;
    }
    if (_took <= 0) return T("econ.loot.empty");
    _R.stats.looted += 1;
    _cv.hit = true;
    evt_emit("econ_caravan_ambushed", { caravan_id: _cv.id, pos: econ_trade__pos(_cv, clock_total()), outcome: "looted", cargo_lost: round(_val) });
    return T("econ.loot.took", { n: _took });
}

/// @function econ_caravan_ambush_chance(caravan_id)
/// @description Step 57 (escort signal): chance that the current leg sees an ambush, from the Step 50 formula
///              (econ_ambush_p per check, one check per game day on the road): 1 - (1 - p)^checks.
/// @returns {Real} 0..1
function econ_caravan_ambush_chance(_id) {
    var _cv = econ_caravan(_id);
    if (_cv == undefined) return 0;
    var _E = econ_route(_cv.from, _cv.dst);
    if (_E == undefined) return 0;
    var _side = econ_trade__side(_cv, clock_total());
    var _gp = 0;
    for (var _i = 0; _i < array_length(_side); _i++) _gp += _side[_i].pw;
    var _p = econ_ambush_p(_E.danger, _gp, econ_threat_power(_E.danger, _E.level));
    return 1 - power(1 - clamp(_p, 0, 1), max(1, _cv.nchk));
}
