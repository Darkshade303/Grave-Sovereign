// scr_npc_goal_dev (IDE folder Debug) — Step 47 part A: `npc why / plan / goal / gold / gear / find / replan / stats /
// threat / escort`, the F3 line and selftests `npcai.*`.

/// @function npc_goal_dev_init()
function npc_goal_dev_init() {
    var _id = { name: "id", type: "int" };
    con_register("npc why", "npc why <id>: goals, scores, plan and the last reason", npc_goal_dev__why, [_id]);
    con_register("npc plan", "npc plan <id>: the plan and its steps", npc_goal_dev__plan, [_id]);
    con_register("npc goal", "npc goal <id> <goal>: force a goal now", npc_goal_dev__goal, [_id, { name: "goal", type: "string" }]);
    con_register("npc gold", "npc gold <id> <n>: set crowns and choose again", npc_goal_dev__gold, [_id, { name: "n", type: "int" }]);
    con_register("npc gear", "npc gear <id> <tier>: set the gear tier and choose again", npc_goal_dev__gear, [_id, { name: "tier", type: "int" }]);
    con_register("npc find", "npc find <class> [town]: people of a class who plan", npc_goal_dev__find,
        [{ name: "cls", type: "string" }, { name: "town", type: "string", optional: true, def: "halvern" }]);
    con_register("npc replan", "npc replan all: drop every cached and running plan", npc_goal_dev__replan,
        [{ name: "all", type: "string", optional: true, def: "all" }]);
    con_register("npc stats", "npc stats: planner and goal counters", npc_goal_dev__stats);
    con_register("npc threat", "npc threat <town> <0..1>: pretend the town is in danger", npc_goal_dev__threat,
        [{ name: "town", type: "string" }, { name: "level", type: "float" }]);
    con_register("npc escort", "npc escort <id> <other id> <town>: one walks the other to a town", npc_goal_dev__escort,
        [_id, { name: "other", type: "int" }, { name: "town", type: "string" }]);
}

/// The record behind an id, if that person can have goals.
function npc_goal_dev__person(_id) {
    var _n = npc_get(_id);
    if (_n == undefined) { con_error("no person " + string(_id)); return undefined; }
    if (!npc_goal_plannable(_n)) { con_error(_n.name + " has no goals (named, dead or without a town)"); return undefined; }
    return _n;
}

function npc_goal_dev__num(_v) { return string_format(_v, 1, 2); }

function npc_goal_dev__plan_text(_n, _plan, _at, _done) {
    if (array_length(_plan) == 0) return "(none)";
    var _out = "";
    for (var _i = 0; _i < array_length(_plan); _i++) {
        if (_i > 0) _out += " -> ";
        if (_i == _at) _out += "[" + _plan[_i] + " " + string(floor(100 * _done / npc_plan_action(_plan[_i]).minutes)) + "%]";
        else _out += _plan[_i];
    }
    return _out;
}

/// Where the person is and what the clock says they may do.
function npc_goal_dev__now(_n) {
    var _now = clock_total();
    var _b = npc_life_block(_n.job, _n.serial, _now mod 1440, (_now div 1440) mod 7);
    var _g = sim_agent(_n.npc_id);
    var _at = "?";
    if (_g != undefined) {
        sim_agent_sync_pos(_g, _now);
        var _a = _g.body ? actor_get(_g.aid) : undefined;
        var _x = (_a == undefined) ? _g.px : _a.pos_x, _y = (_a == undefined) ? _g.py : _a.pos_y;
        _at = string(floor(_x / TILE)) + " " + string(floor(_y / TILE));
    }
    var _who = "the routine (this block is fixed)";
    var _low = npc_goal_needs_low(_n);
    if (_n.goal != undefined && _n.goal.dest != "") _who = "an escort to " + _n.goal.dest;
    else if (_n.goal != undefined && _n.goal.forced) _who = (_b[2] == "sleep") ? "sleep first, the forced goal after" : "the forced goal";
    else if (npc_goal_owns(_n, _b[2])) _who = (_low == "") ? "goals" : "the routine (" + _low + " is low)";
    if (_n.goal != undefined && _now < _n.goal.hold && _n.goal.dest == "") _who = "the routine (a plan failed, " + string(_n.goal.hold - _now) + " min)";
    con_print("doing " + ((_n.act == "") ? "nothing" : _n.act) + " at tile " + _at + " (go there: tp " + _at + ")");
    con_print("schedule says " + _b[2] + "; decided by " + _who);
}

function npc_goal_dev__why(_a) {
    var _n = npc_goal_dev__person(_a.id);
    if (_n == undefined) return;
    var _G = global.__npcgoal;
    var _now = clock_total();
    var _T = town_get(_n.town);
    var _s = npc_goal_state(_n);
    con_ok(_n.name + " (#" + string(_n.npc_id) + ") " + _n.cls + " / " + _n.job + ", " + _n.town);
    con_print("crowns " + string(_n.gold) + " | gear tier " + string(npc_goal_gear(_n)) + " of " + string(_T.tier) + " | loot "
        + string(_s.loot) + " | goods " + string(_s.goods) + " | materials " + string(_s.mats));
    npc_party_dev__why(_n);
    npc_goal_dev__now(_n);
    var _day = (_s.day == _now div 1440) ? _s.sw : 0;
    var _queued = "";
    for (var _q = 0; _q < array_length(_s.q); _q++) _queued += " " + _s.q[_q];
    con_ok("goal: " + _s.g + (_s.forced ? " (forced)" : "") + " | next:" + ((_queued == "") ? " none" : _queued)
        + " | changes today " + string(_day) + "/" + string(_G.max_switch));
    con_print("last change: " + ((_s.why == "") ? "none yet" : _s.why));
    npc_goal_scores(_n, _now);
    var _used = array_create(array_length(_G.goals), false);
    con_print("top 5 (score = class weight x traits x situation):");
    var _top = -1;
    for (var _k = 0; _k < 5; _k++) {
        var _best = -1;
        for (var _i = 0; _i < array_length(_G.goals); _i++) {
            if (!_used[_i] && (_best < 0 || _G.sc[_i] > _G.sc[_best])) _best = _i;
        }
        if (_best < 0) break;
        _used[_best] = true;
        if (_top < 0) _top = _best;
        con_print("  " + _G.goals[_best].id + " " + npc_goal_dev__num(_G.sc[_best]) + " = " + npc_goal_dev__num(_G.base[_best]) + " x "
            + npc_goal_dev__num(_G.mult[_best]) + " x " + npc_goal_dev__num(_G.term[_best])
            + ((_now < _s.cd[_best]) ? "  (rests " + string(_s.cd[_best] - _now) + " min)" : ""));
    }
    con_print("plan: " + npc_goal_dev__plan_text(_n, _s.plan, _s.at, _s.done) + ((_s.hit == "") ? "" : " | cache " + _s.hit));
    if (array_length(_s.plan) == 0) {
        var _row = _G.by[$ (_s.g == NPCGOAL_REST) ? _G.goals[_top].id : _s.g];
        if (_row != undefined && _row.id != NPCGOAL_REST) {
            var _p = npc_plan_get(_n.cls, _row, npc_goal_facts(_n), npc_goal_blocked(_n, _now), _now);
            con_print("would plan for " + _row.id + ": " + ((_p == undefined) ? "no plan possible" : npc_goal_dev__plan_text(_n, _p, -1, 0)));
        }
    }
    if (npc_goal_blocked(_n, _now) != "") con_print("left out as unreachable: " + _s.blk);
}

function npc_goal_dev__plan(_a) {
    var _n = npc_goal_dev__person(_a.id);
    if (_n == undefined) return;
    var _s = npc_goal_state(_n);
    con_ok(_n.name + ": " + _s.g + ": " + npc_goal_dev__plan_text(_n, _s.plan, _s.at, _s.done));
    npc_goal_dev__now(_n);
}

function npc_goal_dev__goal(_a) {
    var _n = npc_goal_dev__person(_a.id);
    if (_n == undefined) return;
    var _G = global.__npcgoal;
    var _row = _G.by[$ _a.goal];
    if (_row == undefined) {
        var _names = "";
        for (var _i = 0; _i < array_length(_G.goals); _i++) _names += " " + _G.goals[_i].id;
        con_error("no goal '" + _a.goal + "'. Goals:" + _names);
        return;
    }
    var _now = clock_total();
    var _s = npc_goal_state(_n);
    _s.cd[_row.ix] = 0;
    _s.hold = 0;
    _s.blk_until = 0;
    _s.forced = _row.id != NPCGOAL_REST;
    npc_goal__set(_n, _row.id, "forced from the console", _now);
    if (_s.forced && !ai_action_plan(_n, _row, _now, false, true)) {
        con_warn(_n.name + " cannot plan that now: " + _s.why);
        return;
    }
    ai_action_kick(_n);
    con_ok(_n.name + ": " + _row.id + ": " + npc_goal_dev__plan_text(_n, _s.plan, _s.at, _s.done));
    npc_goal_dev__now(_n);
}

/// Money or gear changed by hand: choose again as if nothing held the person back.
function npc_goal_dev__reconsider(_n) {
    var _G = global.__npcgoal;
    var _now = clock_total();
    var _s = npc_goal_state(_n);
    _s.forced = false;
    _s.since = _now - _G.dwell;
    _s.sw = 0;
    _s.hold = 0;
    _s.cd[_G.by.buy_gear.ix] = 0;
    npc_goal_forget(_n);
    npc_goal_eval(_n, _now, false, true);
    con_ok(_n.name + ": crowns " + string(_n.gold) + ", gear tier " + string(npc_goal_gear(_n)) + ", goal " + _s.g);
}

function npc_goal_dev__gold(_a) {
    var _n = npc_goal_dev__person(_a.id);
    if (_n == undefined) return;
    _n.gold = max(0, _a.n);
    npc_goal_dev__reconsider(_n);
}

function npc_goal_dev__gear(_a) {
    var _n = npc_goal_dev__person(_a.id);
    if (_n == undefined) return;
    npc_goal_state(_n).gear = clamp(_a.tier, 0, 5);
    npc_goal_dev__reconsider(_n);
}

function npc_goal_dev__find(_a) {
    if (town_get(_a.town) == undefined) { con_error("no town '" + _a.town + "'"); return; }
    var _L = npc_town_list(_a.town);
    var _found = 0;
    for (var _i = 0; _i < array_length(_L) && _found < 10; _i++) {
        var _n = _L[_i];
        if (_n.cls != _a.cls || !npc_goal_plannable(_n)) continue;
        _found += 1;
        con_print("  " + string(_n.npc_id) + "  " + _n.name + ", " + _n.job + ((_n.work < 0) ? " (no work place)" : "")
            + ", crowns " + string(_n.gold) + ", gear " + string(npc_goal_gear(_n)) + "/" + string(town_get(_n.town).tier));
    }
    if (_found == 0) con_warn("nobody (is the world filled? classes: knight ranger mage cleric rogue merchant blacksmith ...)");
    else con_ok(string(_found) + " " + _a.cls + " in " + _a.town);
}

function npc_goal_dev__replan(_a) {
    var _ids = town_ids();
    var _all = [];
    for (var _t = 0; _t < array_length(_ids); _t++) {
        var _L = npc_town_list(_ids[_t]);
        for (var _i = 0; _i < array_length(_L); _i++) array_push(_all, _L[_i]);
    }
    npc_goal_invalidate(_all);
    con_ok("every plan dropped (" + string(array_length(_all)) + " people); they plan again at their next free decision");
}

function npc_goal_dev__stats(_a) {
    var _G = global.__npcgoal;
    var _P = global.__npcplan;
    con_print("plans made " + string(_G.plans) + ", finished goals " + string(_G.done) + ", failed " + string(_G.failed)
        + " (unreachable " + string(_G.unreachable) + "), stale " + string(_G.stale));
    con_print("goal changes " + string(_G.switches) + ", worst person-day " + string(_G.switch_worst) + ", stopped by the cap " + string(_G.capped));
    con_print("searches " + string(_P.searches) + ", avg " + string_format(_P.search_us / max(1, _P.searches) / 1000, 1, 3)
        + " ms, worst " + string_format(_P.search_max_us / 1000, 1, 3) + " ms");
    con_ok("cache hits " + string(_P.hits) + " / misses " + string(_P.misses) + ", queue " + string(npc_plan_queue_length()));
}

function npc_goal_dev__threat(_a) {
    if (town_get(_a.town) == undefined) { con_error("no town '" + _a.town + "'"); return; }
    npc_goal_threat_set(_a.town, _a.level);
    con_ok(_a.town + " threat " + npc_goal_dev__num(clamp(_a.level, 0, 1)));
}

function npc_goal_dev__escort(_a) {
    var _why = ai_escort_start(_a.id, _a.other, _a.town);
    if (_why != "") con_error(_why);
    else con_ok("on the way; `quest` objectives of kind escort count it on arrival");
}

function npc_goal_dev__overlay(_L, _C) {
    if (!variable_global_exists("__npcgoal")) return;
    var _G = global.__npcgoal;
    var _P = global.__npcplan;
    var _ms = dev_prof_p95_ms("npc.plan");
    array_push(_L, "npc ai: queue " + string(npc_plan_queue_length()) + " | plan p95 " + string_format(_ms, 1, 2) + " ms | cache "
        + string(floor(100 * _P.hits / max(1, _P.hits + _P.misses))) + "% | switches worst " + string(_G.switch_worst)
        + " (capped " + string(_G.capped) + ") | failed " + string(_G.failed)
        + " | parties " + string(variable_struct_names_count(global.__npcparty.by)));
    array_push(_C, (_ms > 0.8) ? c_orange : c_aqua);
}

// =====================================================================================
// Selftests (made-up people in Halvern; no agent, no actor)
// =====================================================================================

/// @function selftest_register_npcai()
function selftest_register_npcai() {
    selftest_register("npcai.planner", npc_goal_test__planner);
    selftest_register("npcai.knight", npc_goal_test__knight);
    selftest_register("npcai.merchant", npc_goal_test__merchant);
    selftest_register("npcai.blocked", npc_goal_test__blocked);
    selftest_register("npcai.stale", npc_goal_test__stale);
    selftest_register("npcai.progress", npc_goal_test__progress);
    selftest_register("npcai.thrash", npc_goal_test__thrash);
    selftest_register("npcai.save", npc_goal_test__save);
    selftest_register("npcai.escort", npc_goal_test__escort);
}

function npc_goal_test__person(_cls, _job, _gold) {
    var _n = npc__blank("halvern");
    _n.npc_id = -41;
    _n.cls = _cls;
    _n.job = _job;
    _n.gold = _gold;
    _n.level = 15;                      // strong enough for Halvern's hunting ground
    _n.needs = [90, 90, 90, 90, 90, 90, 90];
    return _n;
}

/// Runs a test body and puts the counters and the cache back.
function npc_goal_test__quiet(_fn) {
    var _G = global.__npcgoal;
    var _keys = ["switches", "switch_worst", "plans", "failed", "stale", "unreachable", "done", "capped"];
    var _was = array_create(array_length(_keys), 0);
    for (var _i = 0; _i < array_length(_keys); _i++) _was[_i] = _G[$ _keys[_i]];
    var _T = town_get("halvern");
    var _purse = _T.treasury;
    var _H = global.__aitrip;                          // a test hunt is not a trip
    var _hunts = [_H.trips, _H.kills, _H.retreats, _H.downed];
    try {
        _fn();
    } finally {
        for (var _k = 0; _k < array_length(_keys); _k++) _G[$ _keys[_k]] = _was[_k];
        _T.treasury = _purse;
        _H.trips = _hunts[0]; _H.kills = _hunts[1]; _H.retreats = _hunts[2]; _H.downed = _hunts[3];
        npc_plan_clear();
    }
    return true;
}

function npc_goal_test__text(_plan) {
    if (_plan == undefined) return "no plan";
    var _s = "";
    for (var _i = 0; _i < array_length(_plan); _i++) _s += ((_i > 0) ? "," : "") + _plan[_i];
    return _s;
}

function npc_goal_test__planner() {
    return npc_goal_test__quiet(function() {
        var _step = function(_id, _from, _to) {
            return { id: _id, pre: int64(1) << _from, no: 0, add: int64(1) << _to, del: 0, cost: 1 };
        };
        var _chain = [];
        for (var _i = 0; _i < 7; _i++) array_push(_chain, _step("s" + string(_i), _i, _i + 1));
        assert_eq(array_length(npc_plan_search(1, int64(1) << 6, _chain, 6, 64)), 6, "six steps fit");
        assert_true(npc_plan_search(1, int64(1) << 7, _chain, 6, 64) == undefined, "seven are too deep");
        assert_true(npc_plan_search(1, int64(1) << 6, _chain, 6, 4) == undefined, "node limit");
        assert_eq(npc_goal_test__text(npc_plan_search(1, 2, [_step("a", 0, 1), _step("b", 0, 1)], 6, 64)), "a", "tie: first id");
        assert_eq(array_length(npc_plan_search(2, 2, _chain, 6, 64)), 0, "already there");
        var _G = global.__npcgoal.by.seek_revenge;
        var _now = clock_total();
        npc_plan_clear();
        assert_true(npc_plan_get("merchant", _G, 0, "", _now) == undefined, "a merchant cannot take revenge");
        assert_true(npc_plan_cached("merchant", _G, 0, "", _now + 29), "the failure is remembered");
        assert_true(!npc_plan_cached("merchant", _G, 0, "", _now + 30), "but not for ever");
    });
}

function npc_goal_test__knight() {
    return npc_goal_test__quiet(function() {
        var _tier = town_get("halvern").tier;
        assert_true(_tier >= 2, "Halvern is at least tier 2");
        var _n = npc_goal_test__person("knight", "fighter", 20);
        var _s = npc_goal_state(_n);
        _s.gear = 1;
        var _now = clock_total();
        npc_goal_eval(_n, _now, false, true);
        assert_eq(_s.g, "buy_gear", "poor gear and little money");
        assert_true(array_length(_s.q) <= 2, "at most two goals queued");
        assert_true(ai_action_plan(_n, global.__npcgoal.by[$ _s.g], _now, false, true), "a plan");
        assert_eq(npc_goal_test__text(_s.plan), "hunt,sell_loot,buy_gear", "hunt, sell, buy");
        var _rank = npc_plan_get("knight", global.__npcgoal.by.rank_up, npc_goal_facts(_n), "", _now);
        assert_eq(npc_goal_test__text(_rank), "hunt,sell_loot", "a rank-up hunt sells its loot");
    });
}

function npc_goal_test__merchant() {
    return npc_goal_test__quiet(function() {
        var _n = npc_goal_test__person("merchant", "caravan_master", 500);
        var _s = npc_goal_state(_n);
        _s.goods = 40;
        var _now = clock_total();
        npc_goal_eval(_n, _now, false, true);
        assert_eq(_s.g, "earn_money", "goods to sell");
        assert_true(ai_action_plan(_n, global.__npcgoal.by[$ _s.g], _now, false, true), "a plan");
        assert_eq(npc_goal_test__text(_s.plan), "trade_travel", "off to trade");
    });
}

function npc_goal_test__blocked() {
    return npc_goal_test__quiet(function() {
        var _n = npc_goal_test__person("knight", "fighter", 20);
        var _s = npc_goal_state(_n);
        _s.gear = 1;
        var _now = clock_total();
        var _G = global.__npcgoal.by.buy_gear;
        npc_goal_eval(_n, _now, false, true);
        ai_action_plan(_n, _G, _now, false, true);
        npc_goal_fail(_n, "unreachable", _now);
        assert_true(array_length(_s.plan) == 0 && _s.hold == _now + global.__npcgoal.fallback, "back to the routine for a while");
        assert_eq(npc_goal_blocked(_n, _now + 100), "hunt", "the hunting ground is left out");
        assert_eq(npc_goal_blocked(_n, _now + 1440), "", "for one day");
        assert_true(ai_action_plan(_n, _G, _now + 100, false, true), "another way");
        assert_eq(npc_goal_test__text(_s.plan), "fight_monsters,sell_loot,buy_gear", "replanned");
    });
}

function npc_goal_test__stale() {
    return npc_goal_test__quiet(function() {
        var _n = npc_goal_test__person("knight", "fighter", 20);
        var _s = npc_goal_state(_n);
        _s.gear = 1;
        var _now = clock_total();
        var _G = global.__npcgoal.by.buy_gear;
        npc_goal_eval(_n, _now, false, true);
        ai_action_plan(_n, _G, _now, false, true);
        var _facts = npc_goal_facts(_n);
        assert_true(npc_plan_cached(_n.cls, _G, _facts, "", _now), "cached");
        npc_goal_invalidate([_n]);                          // what a tier change does
        assert_eq(array_length(_s.plan), 0, "the running plan is dropped");
        assert_true(!npc_plan_cached(_n.cls, _G, _facts, "", _now), "the cache too");
    });
}

function npc_goal_test__progress() {
    return npc_goal_test__quiet(function() {
        var _n = npc_goal_test__person("knight", "fighter", 20);
        var _s = npc_goal_state(_n);
        _s.gear = 1;
        var _now = clock_total();
        var _g = { aid: -41, serial: 3, hpf: 1, hp_t: 0 };
        npc_goal_eval(_n, _now, false, true);
        ai_action_plan(_n, global.__npcgoal.by.buy_gear, _now, false, true);
        assert_true(!ai_action_advance(_g, _n, "hunt", 60, _now), "60 of 100 minutes");
        assert_true(ai_action_advance(_g, _n, "hunt", 40, _now) && _s.at == 1, "the rest finishes it, once");
        _s.loot = 30;                   // what a fight brings is a matter of luck
        assert_true(!ai_action_advance(_g, _n, "hunt", 40, _now), "a stale report is ignored");
        town_get("halvern").treasury = 1000;
        var _loot = _s.loot;
        ai_action_advance(_g, _n, "sell_loot", 999, _now);
        assert_true(_n.gold == 20 + _loot && _s.loot == 0, "loot sold for crowns");
        _n.gold = 100;
        _s.potion = false;
        ai_action_advance(_g, _n, "buy_gear", 999, _now);
        assert_true(_s.gear == 2 && _n.gold == 60, "gear bought for 40");
        assert_eq(_s.g, NPCGOAL_REST, "goal done");
    });
}

/// 200 people over 3 game days with needs and money jumping about.
function npc_goal_test__thrash() {
    return npc_goal_test__quiet(function() {
        var _classes = global.__npc.classes;
        var _traits = global.__npc.traits;
        var _people = [];
        for (var _i = 0; _i < 200; _i++) {
            var _n = npc_goal_test__person(_classes[_i mod array_length(_classes)].id, "laborer", 30);
            _n.npc_id = -1000 - _i;
            _n.serial = _i;
            _n.traits = [_traits[_i mod array_length(_traits)].id, _traits[(_i * 7) mod array_length(_traits)].id];
            array_push(_people, _n);
        }
        var _worst = 0, _long = 0;
        var _start = (clock_total() div 1440 + 1) * 1440;
        for (var _t = 0; _t < 3 * 1440; _t += 90) {
            for (var _k = 0; _k < 200; _k++) {
                var _p = _people[_k];
                var _h = rng_hash(_k, _t, 47);
                _p.needs[NpcNeed.SOCIAL] = 5 + (_h mod 90);
                _p.gold = (_h >> 8) mod 300;
                npc_goal_eval(_p, _start + _t, false);
                var _s = _p.goal;
                _worst = max(_worst, _s.sw);
                if (_s.g == NPCGOAL_REST) continue;
                if (array_length(_s.plan) == 0) ai_action_plan(_p, global.__npcgoal.by[$ _s.g], _start + _t, false, true);
                _long = max(_long, array_length(_s.plan));
                if (((_h >> 16) mod 3) == 0 && _s.g != NPCGOAL_REST) npc_goal_complete(_p, _start + _t);
            }
        }
        assert_true(_worst <= global.__npcgoal.max_switch, "goal changes per person-day: " + string(_worst));
        assert_true(_long <= global.__npcplan.max_depth, "no endless plans: " + string(_long));
    });
}

function npc_goal_test__save() {
    var _n = npc_goal_test__person("knight", "fighter", 20);
    var _s = npc_goal_state(_n);
    var _now = clock_total();
    assert_true(!is_array(npc_goal_pack(_n)), "nothing to remember is saved as 0");
    _s.cd[1] = _now - 5;
    _s.why = "console only";
    assert_true(!is_array(npc_goal_pack(_n)), "expired timers and the reason are left out");
    _s.g = "buy_gear";
    _s.plan = ["hunt", "sell_loot", "buy_gear"];
    _s.at = 1;
    _s.done = 12;
    _s.day = _now div 1440;
    _s.sw = 3;
    _s.since = _now;
    _s.cd[2] = _now + 900;
    var _h = npc__unpack(json_parse(json_stringify(npc__pack(_n))), "halvern").goal;
    assert_true(_h.g == "buy_gear" && _h.plan[1] == "sell_loot" && _h.at == 1 && _h.done == 12 && _h.sw == 3
        && _h.cd[2] == _now + 900 && _h.since == _now, "a plan resumes where it was");
    var _full = ["rank_up", [], 5, 1, 2, 5, ["hunt"], 0, 7, 0, 0, "", 0, 0, 2, 30, 0, 0, [0, 0, 0, 0, 0, 0, 0, 0], "", 0, 0, "", -1];
    var _f = npc_goal_unpack(_full);
    assert_true(_f.g == "rank_up" && _f.done == 7 && _f.gear == 2 && _f.loot == 30, "the first v3 layout still loads");
    var _old = npc__pack(_n);
    array_resize(_old, 27);
    assert_true(npc__unpack(_old, "halvern").goal == undefined, "a version 2 record has no goal yet");
    return true;
}

function npc_goal_test__escort() {
    var _o = { kind: "escort", npc: "" };
    assert_eq(quest__amount(_o, "escort_arrived", { escortee_id: -1, destination: "halvern", alive: true }), 1, "arrived alive counts");
    assert_eq(quest__amount(_o, "escort_arrived", { escortee_id: -1, destination: "halvern", alive: false }), 0, "dead does not");
    assert_true(quest_kind_info("escort").live, "the escort objective is live");
    return true;
}
