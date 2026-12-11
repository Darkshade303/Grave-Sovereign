// scr_town_guards (IDE folder Society) — Step 51: guards and population follow the tier. Guard count = a point inside the tier's range
// that follows the prosperity progress (capped by the guard wage bill vs income, never below the tier minimum); recruits come from
// the NPC pool (Knights, then Rogues and Rangers; hamlets and villages take any adult strong enough), else a newcomer is hired;
// guards leave when wages go unpaid for 5 days or the count passes a new maximum (lowest loyalty first). Population grows by one
// settler a day into free beds and shrinks by one emigrant a day above its target. Gear is the tier's equipment set
// (npc_equipment reads the live tier); the armoury bill is paid on tier-up. No random draws. Docs: docs/systems/prosperity.md.

/// @function town_guard_init()
/// @description Called by town_pros_init.
function town_guard_init() {
    var _g = data_bal("prosperity.guard", {});
    var _e = data_get(_g, "elite", {});
    global.__pguard = {
        range: data_get(_g, "range", [[2, 2], [4, 6], [11, 17], [28, 46], [50, 60]]),
        cap: data_get(_g, "income_cap", 0.4), unpaid: data_get(_g, "unpaid_days", 5), hire: max(1, data_get(_g, "hire_per_day", 2)),
        might: data_get(_g, "might", 8), gear: data_get(_g, "gear_cost", [0, 25, 60, 140, 300]),
        reserve_days: data_get(_g, "reserve_days", 10), elite_level: data_get(_g, "elite_min_level", 20),
        captain_from: data_get(_e, "captain_from_tier", 3), paladin: data_get(_e, "paladin", [0, 0, 0, 0.15, 0.10]),
        mage: data_get(_e, "battle_mage", [0, 0, 0, 0, 0.10]),
        grow: max(0, data_bal("prosperity.growth.settlers_per_day", 1)), leave: max(0, data_bal("prosperity.growth.emigrate_per_day", 1)),
        margin: data_bal("prosperity.growth.emigrate_margin", 0.10), recruited: 0, deserted: 0, settled: 0, emigrated: 0
    };
}

/// @function town_guard_list(town)
/// @returns {Array} The living guard-job residents (captain, guard, paladin, battle mage) in list order
function town_guard_list(_T) {
    var _L = npc_town_list(_T.id);
    var _out = [];
    for (var _i = 0; _i < array_length(_L); _i++) {
        var _n = _L[_i];
        if (_n.dead) continue;
        var _J = global.__npc.job_by[$ _n.job];
        if (_J != undefined && _J.guard) array_push(_out, _n);
    }
    return _out;
}

/// @function town_guard_range(tier)
/// @returns {Array} [min, max] guards of the tier, elite roles included (design section 10)
function town_guard_range(_tier) {
    var _R = global.__pguard.range;
    return _R[clamp(_tier - 1, 0, array_length(_R) - 1)];
}

/// @function town_guard_wanted(tier, progress, income, avg_wage)
/// @description The guard count of a tier at a progress 0..1: lerp(min, max), then limited so the wage bill stays within the
///              income cap, never under the minimum. Pure.
/// @returns {Real}
function town_guard_wanted(_tier, _prog, _income, _avg_wage) {
    var _G = global.__pguard;
    var _r = town_guard_range(_tier);
    var _n = clamp(round(lerp(_r[0], _r[1], clamp(_prog, 0, 1))), _r[0], _r[1]);
    if (_income > 0) _n = min(_n, max(_r[0], floor(_G.cap * _income / max(0.1, _avg_wage))));
    return _n;
}

/// @function town_guard_mix(tier, count)
/// @returns {Struct} {captain, paladin, battle_mage, guard} for `count` guards: one captain from tier 3, the tier's elite shares, the rest plain guards
function town_guard_mix(_tier, _n) {
    var _G = global.__pguard;
    var _i = clamp(_tier - 1, 0, 4);
    var _cap = (_tier >= _G.captain_from && _n >= 1) ? 1 : 0;
    var _pal = min(_n - _cap, round(_n * _G.paladin[min(_i, array_length(_G.paladin) - 1)]));
    var _mag = min(_n - _cap - _pal, round(_n * _G.mage[min(_i, array_length(_G.mage) - 1)]));
    return { captain: _cap, paladin: _pal, battle_mage: _mag, guard: _n - _cap - _pal - _mag };
}

/// @function town_guard_loyalty(record)
/// @returns {Real} 0..100 from traits: loyal +25, protective / honest / diligent / brave +8, greedy / cowardly / thieving / lazy / ambitious -12
function town_guard_loyalty(_n) {
    var _v = 50;
    for (var _i = 0; _i < array_length(_n.traits); _i++) {
        var _t = _n.traits[_i];
        if (_t == "loyal") _v += 25;
        else if (_t == "protective" || _t == "honest" || _t == "diligent" || _t == "brave") _v += 8;
        else if (_t == "greedy" || _t == "cowardly" || _t == "thieving" || _t == "lazy" || _t == "ambitious") _v -= 12;
    }
    return clamp(_v, 0, 100);
}

/// The average wage of the town's guards (the guard job's wage when it has none).
function town_guard__avg_wage(_list) {
    var _sum = 0;
    for (var _i = 0; _i < array_length(_list); _i++) _sum += global.__npc.job_by[$ _list[_i].job].wage_per_day;
    return (array_length(_list) == 0) ? global.__npc.job_by[$ "guard"].wage_per_day : _sum / array_length(_list);
}

/// The guard to lose first: lowest loyalty, then the newest (highest id). Named and notable people never desert.
function town_guard__weakest(_list, _skip_job) {
    var _best = undefined;
    for (var _i = 0; _i < array_length(_list); _i++) {
        var _n = _list[_i];
        if (_n.tier != NpcTier.GENERIC || _n.def_id != "" || _n.job == _skip_job) continue;
        if (_best == undefined) { _best = _n; continue; }
        var _a = town_guard_loyalty(_n), _b = town_guard_loyalty(_best);
        if (_a < _b || (_a == _b && _n.npc_id > _best.npc_id)) _best = _n;
    }
    return _best;
}

/// @function town_guard_day(town, state, day, now)
/// @description Prosperity day: counts and range, desertion (unpaid, surplus), recruitment up to the target.
function town_guard_day(_T, _S, _day, _now) {
    var _G = global.__pguard;
    var _r = town_guard_range(_T.tier);
    _S.g_lo = _r[0];
    _S.g_hi = _r[1];
    var _list = town_guard_list(_T);
    // 1. wages unpaid for too long
    var _keys = variable_struct_get_names(_S.unpaid);
    array_sort(_keys, true);
    for (var _k = 0; _k < array_length(_keys); _k++) {
        var _n = npc_get(real(_keys[_k]));
        if (_n == undefined || _n.dead || _n.town != _T.id) { variable_struct_remove(_S.unpaid, _keys[_k]); continue; }
        if (_S.unpaid[$ _keys[_k]] >= _G.unpaid && _n.tier == NpcTier.GENERIC && _n.def_id == "") {
            variable_struct_remove(_S.unpaid, _keys[_k]);
            town_guard_desert(_T, _n);
        }
    }
    _list = town_guard_list(_T);
    // 2. above the maximum (a tier drop): the least loyal go, a third of the surplus a day
    var _over = array_length(_list) - _r[1];
    if (_over > 0) {
        var _go = max(1, ceil(_over / 3));
        for (var _g = 0; _g < _go; _g++) {
            var _w = town_guard__weakest(_list, "captain");
            if (_w == undefined) break;
            town_guard_desert(_T, _w);
            array_delete(_list, array_get_index(_list, _w), 1);
        }
    }
    _S.guards = array_length(_list);
    // 3. recruits
    var _row = town_tier_row(_T.tier);
    var _prog = (_row == undefined) ? 0 : (_T.points - _row.points) / max(1, _row.band_max - _row.points);
    var _wage = town_guard__avg_wage(_list);
    var _want = town_guard_wanted(_T.tier, _prog, _S.income, _wage);
    if (raid_reinforce(_T.id)) _want = max(_want, ceil(lerp(_r[0], _r[1], 0.75)));      // Step 53: "reinforce guards" after a raid (the wage cap below still applies)
    var _poor = _T.treasury < _G.reserve_days * _wage * max(1, array_length(_list));
    if (_poor) _want = min(_want, max(_r[0], array_length(_list)));
    _S.g_tgt = _want;
    var _deficit = _want - array_length(_list);
    if (_deficit <= 0 || _S.declining) return;
    var _count = min(_deficit, max(_G.hire, ceil(_deficit / 3)));
    var _mix = town_guard_mix(_T.tier, _want);
    for (var _c = 0; _c < _count; _c++) {
        var _job = "guard";
        var _order = ["captain", "paladin", "battle_mage"];
        for (var _j = 0; _j < array_length(_order); _j++) {
            var _have = 0;
            for (var _h = 0; _h < array_length(_list); _h++) if (_list[_h].job == _order[_j]) _have += 1;
            if (_have < _mix[$ _order[_j]]) { _job = _order[_j]; break; }
        }
        var _who = town_guard_pick(_T, _job);
        var _from_pool = (_who != undefined);
        if (_who != undefined) town_guard_enlist(_T, _who, _job);
        else if (npc_population(_T.id) < global.__npc.max_town) _who = town_life__settler(_T, _job, "", -1, _now);
        if (_who == undefined) break;
        array_push(_list, _who);
        _G.recruited += 1;
        var _p = evt_scratch();
        _p.town_id = _T.id; _p.npc_id = _who.npc_id;
        evt_emit("town_guard_recruited", _p);
        if (_job == "captain" && _S.captain != _who.name) {
            _S.captain = _who.name;
            town_pros__chron(_T, _S, _day, "chron.town.captain", [T(_T.name_key), _who.name], 0.4);
        }
        if (!_from_pool) _G.settled += 1;
    }
}

/// @function town_guard_pick(town, job)
/// @description Who of the town's people takes a guard job: generic adults not on a caravan or already guarding. Captains are
///              the highest-level Knights; paladins Knights or Clerics and battle mages Mages of the elite level; plain guards
///              Knights first, then Rogues and Rangers (hamlets and villages: anyone with Might at the threshold), the
///              jobless before the employed, then the higher level, then the lower id.
/// @returns {Struct|Undefined} The record
function town_guard_pick(_T, _job) {
    var _G = global.__pguard;
    var _L = npc_town_list(_T.id);
    var _best = undefined, _bs = -1;
    for (var _i = 0; _i < array_length(_L); _i++) {
        var _n = _L[_i];
        if (_n.dead || _n.tier != NpcTier.GENERIC || _n.def_id != "" || _n.age < 18) continue;
        if (global.__npc.job_by[$ _n.job].guard || econ_caravan_of(_n.npc_id) >= 0) continue;
        var _rank = -1;
        if (_job == "captain") { if (_n.cls == "knight") _rank = 1; }
        else if (_job == "paladin") { if ((_n.cls == "knight" || _n.cls == "cleric") && _n.level >= _G.elite_level) _rank = (_n.cls == "knight") ? 2 : 1; }
        else if (_job == "battle_mage") { if (_n.cls == "mage" && _n.level >= _G.elite_level) _rank = 1; }
        else if (_T.tier <= 2) { if (npc_attributes(_n)[0] >= _G.might) _rank = (_n.cls == "knight") ? 3 : 1; }
        else if (_n.cls == "knight") _rank = 3;
        else if (_n.cls == "rogue") _rank = 2;
        else if (_n.cls == "ranger") _rank = 1;
        if (_rank < 0) continue;
        var _score = _rank * 100000 + ((_n.work < 0) ? 50000 : 0) + _n.level * 100;
        if (_score > _bs || (_score == _bs && _n.npc_id < _best.npc_id)) { _best = _n; _bs = _score; }
    }
    return _best;
}

/// @function town_guard_enlist(town, record, job)
/// @description Gives a resident a guard job (class unchanged) and a post. Their old work place opens a vacancy that Step 48
///              fills like any other.
function town_guard_enlist(_T, _n, _job) {
    if (_n.work >= 0) town_vacancy_open(_n, "recruited");
    npc_goal_forget(_n);
    _n.goal = undefined;
    _n.job = _job;
    _n.work = -1;
    var _B = town_life__builder(_T);
    npc__work_for(_B, _n);
    variable_struct_remove(town_pros_state(_T.id).unpaid, string(_n.npc_id));
}

/// @function town_guard_desert(town, record)
/// @description A guard leaves: to another town that has room, else out of the world. Emits town_guard_deserted.
function town_guard_desert(_T, _n) {
    var _p = evt_scratch();
    _p.town_id = _T.id; _p.npc_id = _n.npc_id;
    evt_emit("town_guard_deserted", _p);
    global.__pguard.deserted += 1;
    variable_struct_remove(town_pros_state(_T.id).unpaid, string(_n.npc_id));
    town_pros__move(_n, town_pros__destination(_T), "laborer");
}

/// @function town_guard_issue_gear(town, state)
/// @description Tier-up: the armoury issues the new tier's set (npc_equipment already follows the live tier); the treasury pays
///              what it can (ledger sink `armoury`).
function town_guard_issue_gear(_T, _S) {
    var _G = global.__pguard;
    var _cost = _G.gear[clamp(_T.tier - 1, 0, array_length(_G.gear) - 1)] * array_length(town_guard_list(_T));
    var _pay = min(max(0, _T.treasury), _cost);
    if (_pay > 0) { _T.treasury -= _pay; econ_ledger_post("sink", "armoury", _pay); }
    _S.gear_tier = _T.tier;
}

// =====================================================================================
// Population
// =====================================================================================

/// The nearest other town (within respawn.immigrant.max_tiles) with room: living people under its target. "" = none.
function town_pros__destination(_T) {
    var _ids = town_ids();
    var _best = "", _bd = infinity;
    var _max = global.__townlife.imm_tiles;
    for (var _i = 0; _i < array_length(_ids); _i++) {
        if (_ids[_i] == _T.id) continue;
        var _D = town_get(_ids[_i]);
        var _d = point_distance(_T.plan.centre[0], _T.plan.centre[1], _D.plan.centre[0], _D.plan.centre[1]);
        if (_d > _max || _d >= _bd || npc_population(_ids[_i]) >= npc_pop_target(_D)) continue;
        _best = _ids[_i];
        _bd = _d;
    }
    return _best;
}

/// Moves a person to another town as a resident (or out of the world when dest is ""), without a death: no corpse, no morale
/// hit, no vacancy.
function town_pros__move(_n, _dest, _job) {
    if (_dest != "") {
        var _src = npc_town_list(_n.town);
        var _ix = array_get_index(_src, _n);
        if (_ix >= 0) array_delete(_src, _ix, 1);
    }
    npc_goal_forget(_n);
    _n.goal = undefined;
    var _p = evt_scratch();
    _p.npc_id = _n.npc_id; _p.reason = "moved";
    actor_destroy(_n.npc_id);
    evt_emit("npc_removed", _p);
    if (_dest == "") {
        _n.dead = true;                                      // the record stays in its town, as dead records do
        global.__pguard.emigrated += 1;
        return;
    }
    var _D = town_get(_dest);
    var _G = global.__npc;
    if (_G.towns[$ npc__key(_dest)] == undefined) _G.towns[$ npc__key(_dest)] = [];
    array_push(_G.towns[$ npc__key(_dest)], _n);
    _n.town = _dest;
    _n.job = _job;
    _n.work = -1; _n.bed = -1; _n.home = -1; _n.hh = -1; _n.poi = -1;
    var _B = town_life__builder(_D);
    npc__bed(_B, _n);
    var _q = evt_scratch();
    _q.npc_id = _n.npc_id; _q.town_id = _dest; _q.tier = _n.tier;
    evt_emit("npc_created", _q);
    var _gate = npc_life__gather(_D, _n.serial);
    var _a = _D.plan.anchors;
    for (var _i = 0; _i < array_length(_a); _i++) if (_a[_i].kind == "gate_post" && _a[_i].min_tier <= _D.tier) { _gate = _a[_i].pos; break; }
    sim_agent_place(_n.npc_id, (_gate[0] + 0.5) * TILE, (_gate[1] + 0.5) * TILE);
    global.__pguard.emigrated += 1;
}

/// @function town_pop_day(town, state, day, now)
/// @description Prosperity day: one settler a day while living people are under the target and a bed is free (not while the town
///              declines); one emigrant a day while they are above it by more than the margin (generic and jobless first, never
///              a named person or a guard).
function town_pop_day(_T, _S, _day, _now) {
    var _G = global.__pguard;
    var _pop = npc_population(_T.id);
    var _target = npc_pop_target(_T);
    if (_pop < _target && !_S.declining && _G.grow > 0 && _pop < global.__npc.max_town) {
        var _beds = array_length(town_slots(_T.id).beds);
        var _used = 0;
        var _L = npc_town_list(_T.id);
        for (var _i = 0; _i < array_length(_L); _i++) if (!_L[_i].dead && _L[_i].bed >= 0) _used += 1;
        if (_beds > _used) {
            for (var _s = 0; _s < _G.grow; _s++) {
                if (town_life__settler(_T, "", "", -1, _now) == undefined) break;
                _G.settled += 1;
            }
        }
        return;
    }
    if (_pop > _target * (1 + _G.margin) + 1) {
        for (var _e = 0; _e < _G.leave; _e++) {
            var _who = town_pop__emigrant(_T);
            if (_who == undefined) break;
            town_pros__move(_who, town_pros__destination(_T), "laborer");
        }
    }
}

/// Who leaves a shrinking town: generic, nameless, not a guard, not on a caravan; the jobless first, then the lowest level, then the highest id.
function town_pop__emigrant(_T) {
    var _L = npc_town_list(_T.id);
    var _best = undefined, _bs = infinity;
    for (var _i = 0; _i < array_length(_L); _i++) {
        var _n = _L[_i];
        if (_n.dead || _n.tier != NpcTier.GENERIC || _n.def_id != "" || global.__npc.job_by[$ _n.job].guard || econ_caravan_of(_n.npc_id) >= 0) continue;
        var _score = ((_n.work < 0) ? 0 : 1000) + _n.level;
        if (_score < _bs || (_score == _bs && _n.npc_id > _best.npc_id)) { _best = _n; _bs = _score; }
    }
    return _best;
}
