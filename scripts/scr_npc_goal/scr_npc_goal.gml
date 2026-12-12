// scr_npc_goal (IDE folder Society) — Step 47 part A: goals, scoring, the goal stack, the planner's facts and each
// person's goal state (saved inside module `npcs`). scr_ai_action carries the plans out. Docs: docs/systems/npc_ai.md.
// Goals are looked at only when a person decides something (never per frame). No RNG.

#macro NPCGOAL_OWNER "npc_goal"
#macro NPCGOAL_REST "maintain_life"      // the Step 46 routine
#macro NPCGOAL_SLOTS 8                   // size of the scratch and cooldown arrays

/// @function npc_goal_init()
/// @description After npc_life_init and npc_plan_init.
function npc_goal_init() {
    global.__npcgoal = {
        goals: [], by: {}, autonomous: [], free: [], threat: {}, grudge: {},
        reeval: data_bal("goals.reeval_min", 30), reeval_near: data_bal("goals.reeval_near_min", 10),
        dwell: data_bal("goals.min_dwell_min", 60), max_switch: data_bal("goals.max_switches_per_day", 6),
        fallback: data_bal("goals.fallback_min", 60), unreach: data_bal("goals.unreachable_min", 1440),
        gold_floor: data_bal("goals.gold_floor", 60), capital: data_bal("goals.trade_capital", 40),
        gear_price: data_bal("goals.gear_price", [0, 40, 80, 140, 240, 400]),
        margin: data_bal("goals.trade_margin", 1.25), sell_margin: data_bal("goals.sell_margin", 1.1),
        floor_need: array_create(NPCLIFE_NEEDS, 0),
        sc: array_create(NPCGOAL_SLOTS, 0), base: array_create(NPCGOAL_SLOTS, 0), mult: array_create(NPCGOAL_SLOTS, 0),
        term: array_create(NPCGOAL_SLOTS, 0),
        switches: 0, switch_worst: 0, plans: 0, failed: 0, stale: 0, unreachable: 0, done: 0, capped: 0
    };
    var _G = global.__npcgoal;
    for (var _k = 0; _k < NPCLIFE_NEEDS; _k++) _G.floor_need[_k] = data_bal("goals.need_floor." + global.__npclife.names[_k], 0);
    var _doc = data_load_json("data/goals.json");
    var _rows = is_struct(_doc) ? data_get(_doc, "rows", []) : [];
    _G.autonomous = is_struct(_doc) ? data_get(_doc, "autonomous_jobs", []) : [];
    _G.free = is_struct(_doc) ? data_get(_doc, "free_activities", []) : [];
    var _P = global.__npcplan;
    for (var _i = 0; _i < min(array_length(_rows), NPCGOAL_SLOTS); _i++) {
        var _r = _rows[_i];
        var _row = { id: _r.id, ix: _i, weight: data_get(_r, "weight", 0), cooldown: data_get(_r, "cooldown_min", 0),
            actions: data_get(_r, "actions", []), want: npc_plan_mask(data_get(_r, "want", [])), reads: int64(0) };
        _row.reads = _row.want;
        for (var _a = 0; _a < array_length(_row.actions); _a++) {
            var _A = _P.act_by[$ _row.actions[_a]];
            if (_A != undefined) _row.reads |= _A.pre | _A.no;
        }
        array_push(_G.goals, _row);
        _G.by[$ _row.id] = _row;
    }
    if (_G.by[$ NPCGOAL_REST] == undefined) log_error("npc", "data/goals.json has no '" + NPCGOAL_REST + "'");
    evt_on("town_tier_changed", NPCGOAL_OWNER, npc_goal__on_tier);
    sim_metric_register("goal switches, worst person-day", function() { return global.__npcgoal.switch_worst; });
    sim_metric_register("plans failed %", function() {
        var _G = global.__npcgoal;
        return round(1000 * _G.failed / max(1, _G.plans + _G.failed)) / 10;
    });
    sim_metric_register("plans made", function() { return global.__npcgoal.plans; });
    sim_metric_register("planner searches", function() { return global.__npcplan.searches; });
    sim_metric_register("planner ms total", function() { return round(global.__npcplan.search_us / 1000); });
}

/// @function npc_goal_shutdown()
function npc_goal_shutdown() {
    if (variable_global_exists("__npcgoal")) evt_off_owner(NPCGOAL_OWNER);
}

/// @function npc_goal_reset()
/// @description Load / new game: threats, grudges and plans in the cache belong to the old world.
function npc_goal_reset() {
    if (!variable_global_exists("__npcgoal")) return;
    global.__npcgoal.threat = {};
    global.__npcgoal.grudge = {};
    npc_plan_clear();
}

// =====================================================================================
// A person's goal state
// =====================================================================================

/// @function npc_goal_new_state()
/// @returns {Struct}
function npc_goal_new_state() {
    return {
        g: NPCGOAL_REST, q: [], since: -100000, day: -1, sw: 0, eval: -100000,
        plan: [], at: 0, done: 0, pend: false, hold: 0, blk: "", blk_until: 0, forced: false,
        gear: -1, loot: 0, goods: 0, mats: 0, cd: array_create(NPCGOAL_SLOTS, 0), why: "",
        esc: 0, lead: 0, dest: "",           // escort: who is escorted, who leads, destination town
        party: 0, zone: "", out: false, potion: false,    // hunting trips (scr_ai_trip, scr_npc_party)
        to: -1,                              // tile key of the current goal walk
        hit: ""                              // not saved
    };
}

/// @function npc_goal_state(record)
/// @returns {Struct} Made on first use (people who never had a goal save nothing)
function npc_goal_state(_n) {
    _n.goal ??= npc_goal_new_state();
    return _n.goal;
}

/// @function npc_goal_pack(record)
/// @description Saved form. Only what can still change a decision is written: expired timers, yesterday's counter, the
///              queue (recomputed) and the console's last reason are left out, and trailing defaults are cut.
/// @returns {Array|Real} 0 when there is nothing to remember
function npc_goal_pack(_n) {
    var _s = _n.goal;
    if (_s == undefined) return 0;
    static _def = [0, 0, -1, 0, -100000, 0, 0, 0, 0, -100000, -1, 0, 0, 0, 0, "", 0, 0, -1, 0, 0, "", 0];
    var _now = clock_total();
    var _rest = _s.g == NPCGOAL_REST;
    var _cd = 0;
    for (var _i = 0; _i < NPCGOAL_SLOTS; _i++) {
        if (_s.cd[_i] <= _now) continue;
        if (!is_array(_cd)) _cd = [];
        array_push(_cd, _i, _s.cd[_i]);
    }
    var _today = _s.sw > 0 && _s.day == _now div 1440;
    var _blocked = _now < _s.blk_until;
    var _out = [
        _rest ? 0 : _s.g, _cd, _today ? _s.day : -1, _today ? _s.sw : 0,
        (_now - _s.eval < global.__npcgoal.reeval) ? _s.eval : -100000,
        (array_length(_s.plan) > 0) ? _s.plan : 0, _s.at, _s.done, _s.pend ? 1 : 0,
        _rest ? -100000 : _s.since,                       // the dwell only holds a real goal
        _s.gear, _s.loot, _s.goods, _s.mats, (_now < _s.hold) ? _s.hold : 0,
        _blocked ? _s.blk : "", _blocked ? _s.blk_until : 0, _s.forced ? 1 : 0,
        (_n.act == AIACT_WALK || _s.party > 0) ? _s.to : -1, _s.esc, _s.lead, _s.dest,
        (_s.party > 0 || _s.zone != "" || _s.out || _s.potion) ? [_s.party, _s.zone, _s.out ? 1 : 0, _s.potion ? 1 : 0] : 0
    ];
    var _len = array_length(_out);
    while (_len > 0) {
        var _v = _out[_len - 1], _d = _def[_len - 1];
        if (is_array(_v) || is_string(_v) != is_string(_d) || _v != _d) break;
        _len -= 1;
    }
    if (_len == 0) return 0;
    array_resize(_out, _len);
    return _out;
}

/// @function npc_goal_unpack(value)
/// @returns {Struct|Undefined}
function npc_goal_unpack(_a) {
    if (!is_array(_a)) return undefined;
    var _c = array_length(_a);
    if (_c >= 24) return npc_goal__unpack_v3(_a);       // today's layout has at most 23
    var _s = npc_goal_new_state();
    if (_c > 0 && is_string(_a[0])) _s.g = _a[0];
    if (_c > 1 && is_array(_a[1])) {
        var _cd = _a[1];
        for (var _i = 0; _i + 1 < array_length(_cd); _i += 2) _s.cd[_cd[_i]] = _cd[_i + 1];
    }
    if (_c > 2) _s.day = _a[2];
    if (_c > 3) _s.sw = _a[3];
    if (_c > 4) _s.eval = _a[4];
    if (_c > 5 && is_array(_a[5])) _s.plan = util_deep_copy(_a[5]);
    if (_c > 6) _s.at = _a[6];
    if (_c > 7) _s.done = _a[7];
    if (_c > 8) _s.pend = (_a[8] == 1);
    if (_c > 9) _s.since = _a[9];
    if (_c > 10) _s.gear = _a[10];
    if (_c > 11) _s.loot = _a[11];
    if (_c > 12) _s.goods = _a[12];
    if (_c > 13) _s.mats = _a[13];
    if (_c > 14) _s.hold = _a[14];
    if (_c > 15) _s.blk = _a[15];
    if (_c > 16) _s.blk_until = _a[16];
    if (_c > 17) _s.forced = (_a[17] == 1);
    if (_c > 18) _s.to = _a[18];
    if (_c > 19) _s.esc = _a[19];
    if (_c > 20) _s.lead = _a[20];
    if (_c > 21) _s.dest = _a[21];
    if (_c > 22 && is_array(_a[22])) {
        _s.party = _a[22][0]; _s.zone = _a[22][1]; _s.out = (_a[22][2] == 1); _s.potion = (_a[22][3] == 1);
    }
    return _s;
}

/// The first `npcs` v3 layout: every field, 24 of them.
function npc_goal__unpack_v3(_a) {
    var _s = npc_goal_new_state();
    _s.g = _a[0]; _s.q = util_deep_copy(_a[1]); _s.since = _a[2]; _s.day = _a[3]; _s.sw = _a[4]; _s.eval = _a[5];
    _s.plan = util_deep_copy(_a[6]); _s.at = _a[7]; _s.done = _a[8]; _s.pend = (_a[9] == 1); _s.hold = _a[10]; _s.blk = _a[11];
    _s.blk_until = _a[12]; _s.forced = (_a[13] == 1); _s.gear = _a[14]; _s.loot = _a[15]; _s.goods = _a[16]; _s.mats = _a[17];
    _s.cd = util_deep_copy(_a[18]); _s.why = _a[19]; _s.esc = _a[20]; _s.lead = _a[21]; _s.dest = _a[22]; _s.to = _a[23];
    return _s;
}

/// @function npc_goal_plannable(record)
/// @returns {Bool} Nameless townspeople plan; story people and shopkeepers keep their routine
function npc_goal_plannable(_n) {
    return _n.def_id == "" && !_n.dead && town_get(_n.town) != undefined;
}

// =====================================================================================
// Facts
// =====================================================================================

/// @function npc_goal_gear(record)
/// @description Gear tier worn. Until bought: the town's tier, one lower for every second adventurer.
/// @returns {Real}
function npc_goal_gear(_n) {
    if (_n.goal != undefined && _n.goal.gear >= 0) return _n.goal.gear;
    var _T = town_get(_n.town);
    var _tier = (_T == undefined) ? 1 : _T.tier;
    var _c = global.__npc.class_by[$ _n.cls];
    var _behind = (_c != undefined && _c.mode == "adventurer" && (_n.serial mod 2) == 0) ? 1 : 0;
    return max(1, _tier - _behind);
}

/// @function npc_goal_gear_price(record)
/// @returns {Real} Crowns for the next gear tier
function npc_goal_gear_price(_n) {
    var _p = global.__npcgoal.gear_price;
    return _p[clamp(npc_goal_gear(_n), 0, array_length(_p) - 1)];
}

/// @function npc_goal_gold_target(record)
/// @returns {Real} Crowns this person would like to have
function npc_goal_gold_target(_n) {
    var _J = global.__npc.job_by[$ _n.job];
    return max(global.__npcgoal.gold_floor, ((_J == undefined) ? 0 : _J.wage_per_day) * global.__npclife.gold_days);
}

/// @function npc_goal_facts(record)
/// @description The planner's fact vector, derived from the person and the town. Never stored. No allocation.
/// @returns {Real} Bit mask in the order of actions.json `facts`
function npc_goal_facts(_n) {
    var _G = global.__npcgoal;
    var _B = global.__npcplan.bit;
    var _s = _n.goal;
    var _m = ai_trip_known(_n) ? _B.zone_known : int64(0);
    switch (_n.act) {
        case "eat_home": case "sit_rest": case "sleep": _m |= _B.at_home; break;
        case "work": _m |= _B.at_work; break;
        case "browse_market": _m |= _B.at_market; break;
        case "socialise": _m |= _B.at_inn; break;
        case "pray": _m |= _B.at_altar; break;
        case "patrol": _m |= _B.at_gate; break;
    }
    var _agent = sim_agent(_n.npc_id);
    if (_agent == undefined || sim_agent_hpf(_agent, clock_total()) >= max(0.5, ai_trip_retreat_hp(_n))) _m |= _B.hp_ok;
    if (_n.needs[NpcNeed.HUNGER] < 35) _m |= _B.hungry;
    if (_n.needs[NpcNeed.ENERGY] < 35) _m |= _B.tired;
    if (_n.needs[NpcNeed.SOCIAL] < 35) _m |= _B.lonely;
    var _T = town_get(_n.town);
    var _tier = (_T == undefined) ? 1 : _T.tier;
    if (npc_goal_gear(_n) >= _tier) _m |= _B.gear_ok;
    else if (npc_prog_can_buy(_n)) _m |= _B.gold_gear;
    if (_n.gold >= npc_goal_gold_target(_n)) _m |= _B.gold_rich;
    if (_n.gold >= _G.capital) _m |= _B.gold_trade;
    if (_s != undefined) {
        if (_s.loot > 0) _m |= _B.has_loot;
        if (_s.goods > 0) _m |= _B.has_goods;
        if (_s.mats > 0) _m |= _B.has_materials;
        if (_s.party > 0) _m |= _B.in_party;
        if (_s.potion) _m |= _B.has_potion;
    }
    if ((_G.threat[$ _n.town] ?? 0) > 0) _m |= _B.town_threat;
    if (_G.grudge[$ string(_n.npc_id)] != undefined) _m |= _B.grudge;
    return _m;
}

// =====================================================================================
// Scoring and the goal stack
// =====================================================================================

/// @function npc_goal_term(record, goal_id)
/// @description The situation term of one goal, 0 .. 1.3 (maintain_life rises as needs fall).
/// @returns {Real}
function npc_goal_term(_n, _id) {
    var _G = global.__npcgoal;
    var _s = _n.goal;
    switch (_id) {
        case NPCGOAL_REST:
            var _low = min(_n.needs[NpcNeed.HUNGER], _n.needs[NpcNeed.ENERGY], _n.needs[NpcNeed.SOCIAL], _n.needs[NpcNeed.COMFORT]);
            return 0.7 + (100 - _low) / 100 * 0.6;
        case "earn_money":
            var _gap = clamp(1 - _n.gold / max(1, npc_goal_gold_target(_n)), 0, 1);
            if (_s != undefined && (_s.goods > 0 || _s.loot > 0)) _gap = max(_gap, 0.8);
            return max(0.1, _gap);
        case "rank_up":
            var _c = global.__npc.class_by[$ _n.cls];
            if (_n.level >= npc_prog_cap(_n)) return 0.1;                       // Step 48: the town cannot teach more
            if (_c == undefined || _c.mode != "adventurer") return 0.25;
            var _Tr = town_get(_n.town);
            // gear behind the town's tier: equip first (buy_gear 0.75 must win; its plan hunts too), then the Step 48 urge
            if (_Tr != undefined && npc_goal_gear(_n) < _Tr.tier) return 0.55;
            return 0.9;
        case "protect_town":
            return 0.25 + 0.75 * clamp(_G.threat[$ _n.town] ?? 0, 0, 1);          // TODO(step-53): real threats
        case "improve_skill": return 0.4;                                         // TODO(step-48): XP to the next skill level
        case "buy_gear":
            var _T = town_get(_n.town);
            if (_T == undefined || npc_goal_gear(_n) >= _T.tier) return 0;
            if (npc_prog_can_buy(_n)) return 1;
            var _k = global.__npc.class_by[$ _n.cls];       // an adventurer earns it by hunting: pointless if nowhere is safe
            return (_k != undefined && _k.mode == "adventurer" && !ai_trip_known(_n)) ? 0 : 0.75;
        case "seek_revenge": return (_G.grudge[$ string(_n.npc_id)] != undefined) ? 1 : 0;   // TODO(step-49): grudges
    }
    return 0;
}

/// @function npc_goal_scores(record, now)
/// @description Fills the scratch arrays sc / base / mult / term (indexed like goals.json).
function npc_goal_scores(_n, _now) {
    var _G = global.__npcgoal;
    var _c = global.__npc.class_by[$ _n.cls];
    var _s = _n.goal;
    for (var _i = 0; _i < array_length(_G.goals); _i++) {
        var _row = _G.goals[_i];
        var _base = _row.weight;
        if (_row.id != NPCGOAL_REST) _base = (_c == undefined) ? 0 : (_c.goal_weights[$ _row.id] ?? 0);
        var _mult = 1;
        for (var _t = 0; _t < array_length(_n.traits); _t++) {
            var _tr = global.__npc.trait_by[$ _n.traits[_t]];
            if (_tr == undefined) continue;
            var _gm = _tr[$ "goal_mult"];
            if (_gm != undefined) _mult *= (_gm[$ _row.id] ?? 1);
        }
        var _term = npc_goal_term(_n, _row.id);
        if (_s != undefined && _now < _s.cd[_i]) _term = 0;          // done lately
        _G.base[_i] = _base;
        _G.mult[_i] = _mult;
        _G.term[_i] = _term;
        _G.sc[_i] = _base * _mult * _term;
    }
}

/// A critical need (wealth aside) may interrupt any goal.
function npc_goal__critical(_n) {
    for (var _k = 0; _k < NPCLIFE_NEEDS; _k++) {
        if (_k != NpcNeed.WEALTH && _n.needs[_k] < global.__npclife.critical) return true;
    }
    return false;
}

/// Changes the active goal and forgets its plan.
function npc_goal__set(_n, _to, _why, _now) {
    var _s = npc_goal_state(_n);
    var _old = _s.g;
    _s.g = _to;
    _s.since = _now;
    _s.why = _why;
    npc_goal_forget(_n);
    if (_old == _to) return;
    var _p = evt_scratch();
    _p.npc_id = _n.npc_id; _p.old = _old; _p[$ "new"] = _to; _p.reason = _why;
    evt_emit("npc_goal_changed", _p);
}

/// @function npc_goal_forget(record)
/// @description Drops the plan (the goal stays). A party depends on its members' plans, so this also leaves it.
function npc_goal_forget(_n) {
    var _s = _n.goal;
    if (_s == undefined) return;
    npc_party_leave(_n, "plans changed");
    _s.zone = "";
    if (array_length(_s.plan) > 0) _s.plan = [];
    _s.at = 0;
    _s.done = 0;
    _s.pend = false;
}

/// @function npc_goal_eval(record, now, near, [force])
/// @description Looks at the goals again when goals.reeval_min (near: reeval_near_min) has passed. Switching needs
///              goals.min_dwell_min unless a critical need or a threat interrupts, a 15 % better score, and fewer than
///              goals.max_switches_per_day changes today.
function npc_goal_eval(_n, _now, _near, _force = false) {
    var _G = global.__npcgoal;
    var _s = npc_goal_state(_n);
    if (!_force && _now - _s.eval < (_near ? _G.reeval_near : _G.reeval)) return;
    _s.eval = _now;
    npc_goal_scores(_n, _now);
    var _count = array_length(_G.goals);
    var _first = -1, _second = -1, _third = -1;
    for (var _i = 0; _i < _count; _i++) {
        var _v = _G.sc[_i];
        if (_v <= 0) continue;
        if (_first < 0 || _v > _G.sc[_first]) { _third = _second; _second = _first; _first = _i; }
        else if (_second < 0 || _v > _G.sc[_second]) { _third = _second; _second = _i; }
        else if (_third < 0 || _v > _G.sc[_third]) _third = _i;
    }
    if (!_s.forced) {
        var _critical = npc_goal__critical(_n);
        var _urgent = _critical || (_G.threat[$ _n.town] ?? 0) >= 0.5;
        var _to = (_critical || _first < 0) ? NPCGOAL_REST : _G.goals[_first].id;
        if (_to != _s.g) {
            var _cur = _G.by[$ _s.g];
            var _keep = _cur != undefined && !_urgent && _s.g != NPCGOAL_REST && _G.sc[_cur.ix] > 0
                && (_now - _s.since < _G.dwell || _G.sc[_first] < _G.sc[_cur.ix] * 1.15);
            var _day = _now div 1440;
            if (_s.day != _day) { _s.day = _day; _s.sw = 0; }
            if (!_keep && _s.sw >= _G.max_switch) { _keep = true; _G.capped += 1; }
            if (!_keep) {
                _s.sw += 1;
                _G.switches += 1;
                _G.switch_worst = max(_G.switch_worst, _s.sw);
                npc_goal__set(_n, _to, _critical ? "a critical need" : (_urgent ? "the town is threatened" : "scored highest"), _now);
            }
        }
    }
    // the next best two wait behind the active one
    array_resize(_s.q, 0);
    var _order = [_first, _second, _third];
    for (var _k = 0; _k < 3 && array_length(_s.q) < 2; _k++) {
        if (_order[_k] < 0) continue;
        var _id = _G.goals[_order[_k]].id;
        if (_id != _s.g && _id != NPCGOAL_REST) array_push(_s.q, _id);
    }
}

/// @function npc_goal_complete(record, now)
/// @description The plan ran out: the goal rests for its cooldown and the next decision picks freely.
function npc_goal_complete(_n, _now) {
    var _G = global.__npcgoal;
    var _s = npc_goal_state(_n);
    var _row = _G.by[$ _s.g];
    if (_row != undefined) _s.cd[_row.ix] = _now + _row.cooldown;
    _G.done += 1;
    _s.forced = false;
    npc_goal__set(_n, NPCGOAL_REST, "finished " + _s.g, _now);
    _s.since = _now - _G.dwell;
    _s.eval = -100000;
}

/// @function npc_goal_fail(record, reason, now)
/// @description No plan, or the target cannot be reached: the routine takes over for goals.fallback_min. An
///              unreachable action is left out of plans for goals.unreachable_min.
function npc_goal_fail(_n, _reason, _now) {
    var _G = global.__npcgoal;
    var _s = npc_goal_state(_n);
    _G.failed += 1;
    _s.hold = _now + _G.fallback;
    _s.forced = false;
    if (_reason == "unreachable" && _s.at < array_length(_s.plan)) {
        _s.blk = _s.plan[_s.at];
        _s.blk_until = _now + _G.unreach;
        _G.unreachable += 1;
    } else {
        var _row = _G.by[$ _s.g];
        if (_row != undefined) _s.cd[_row.ix] = _now + _G.fallback;
    }
    _s.why = "plan failed: " + _reason;
    npc_goal_forget(_n);
    var _p = evt_scratch();
    _p.npc_id = _n.npc_id; _p.goal = _s.g; _p.reason = _reason;
    evt_emit("npc_plan_failed", _p);
}

/// @function npc_goal_blocked(record, now)
/// @returns {String} The action left out of this person's plans ("" = none)
function npc_goal_blocked(_n, _now) {
    var _s = _n.goal;
    return (_s != undefined && _now < _s.blk_until) ? _s.blk : "";
}

/// @function npc_goal_invalidate(records)
/// @description Town tier change or `npc replan all`: cached plans and these people's plans are stale.
function npc_goal_invalidate(_list) {
    npc_plan_clear();
    for (var _i = 0; _i < array_length(_list); _i++) npc_goal_forget(_list[_i]);
}

/// TODO(step-50): also on shortages, price events and zone danger.
function npc_goal__on_tier(_p) {
    npc_goal_invalidate(npc_town_list(_p.town_id));
}

/// @function npc_goal_threat_set(town_id, level)
/// @description 0 .. 1. Not saved. TODO(step-53): raids set it.
function npc_goal_threat_set(_town, _v) { global.__npcgoal.threat[$ _town] = clamp(_v, 0, 1); }

/// @function npc_goal_owns(record, block_activity)
/// @description The planner fills free blocks, and the work blocks of people without a station.
/// @returns {Bool}
function npc_goal_owns(_n, _block) {
    var _G = global.__npcgoal;
    if (array_contains(_G.free, _block)) return true;
    if (_block != "work") return false;
    if (array_contains(_G.autonomous, _n.job)) return true;
    var _J = global.__npc.job_by[$ _n.job];
    return _n.work < 0 && (_J == undefined || !_J.guard);
}

/// @function npc_goal_needs_low(record)
/// @returns {String} The first need below goals.need_floor ("" = free to follow a goal)
function npc_goal_needs_low(_n) {
    var _f = global.__npcgoal.floor_need;
    for (var _k = 0; _k < NPCLIFE_NEEDS; _k++) if (_n.needs[_k] < _f[_k]) return global.__npclife.names[_k];
    return "";
}

/// @function npc_goal_grudge_set(npc_id, on)
/// @description Step 55: an avenger may pursue `seek_revenge`.
function npc_goal_grudge_set(_id, _on) {
    var _G = global.__npcgoal.grudge;
    if (_on) _G[$ string(_id)] = true;
    else if (variable_struct_exists(_G, string(_id))) variable_struct_remove(_G, string(_id));
}
