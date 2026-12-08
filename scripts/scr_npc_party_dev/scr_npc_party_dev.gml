// scr_npc_party_dev (IDE folder Debug) — Step 47 part B1: `party list`, `npc zones` and the selftests of risk, parties,
// loot and trips (names `npcai.*`).

/// @function npc_party_dev_init()
function npc_party_dev_init() {
    con_register("party list", "party list: every party, its members and zone", npc_party_dev__list);
    con_register("npc zones", "npc zones [town]: hunting zones and their danger", npc_party_dev__zones,
        [{ name: "town", type: "string", optional: true, def: "halvern" }]);
}

function npc_party_dev__list(_a) {
    var _G = global.__npcparty;
    var _T = global.__aitrip;
    var _ids = npc_party_ids();
    for (var _i = 0; _i < min(array_length(_ids), 15); _i++) {
        var _P = npc_party_get(_ids[_i]);
        var _text = "";
        for (var _m = 0; _m < array_length(_P.members); _m++) {
            var _n = npc_get(_P.members[_m]);
            if (_n != undefined) _text += " " + string(_n.npc_id) + ":" + _n.cls + string(_n.level);
        }
        var _l = npc_get(_P.leader);
        con_print("  #" + string(_P.id) + " " + ((_l == undefined) ? "?" : _l.town) + ((_P.state == NPCPARTY_GATHER) ? " gathering" : " out")
            + " for " + _P.goal + " in " + _P.zone + ":" + _text);
    }
    con_print("trips " + string(_T.trips) + ", kills " + string(_T.kills) + ", retreats " + string(_T.retreats) + ", downed " + string(_T.downed));
    con_ok(string(array_length(_ids)) + " parties now, " + string(_G.formed) + " formed, " + string(_G.disbanded) + " ended");
}

function npc_party_dev__zones(_a) {
    if (town_get(_a.town) == undefined) { con_error("no town '" + _a.town + "'"); return; }
    var _L = ai_trip_zones(_a.town);
    for (var _i = 0; _i < min(array_length(_L), 15); _i++) {
        var _Z = _L[_i];
        con_print("  " + _Z.id + " levels " + string(_Z.lo) + "-" + string(_Z.hi) + ", danger " + string(round(_Z.danger))
            + ", tp " + string(_Z.tx) + " " + string(_Z.ty));
    }
    if (array_length(_L) == 0) con_warn("no monsters live near " + _a.town + " (or no world loaded): people hunt small game at the gate");
    else con_ok(string(array_length(_L)) + " zones; a person accepts danger up to their power x their risk limit (see npc why)");
}

/// One line for `npc why`: strength, limits, zone and party.
function npc_party_dev__why(_n) {
    var _c = global.__npc.class_by[$ _n.cls];
    if (_c == undefined || _c.mode != "adventurer") return;
    var _s = npc_goal_state(_n);
    var _Z = ai_trip_zone(_n.town, _s.zone);
    con_print("power " + string(round(npc_power(_n))) + " | accepts danger/power up to " + string_format(ai_trip_ratio(_n), 1, 2)
        + " | turns back under " + string(round(ai_trip_retreat_hp(_n) * 100)) + "% HP | potion " + (_s.potion ? "yes" : "no")
        + ((_Z == undefined) ? "" : " | zone " + _Z.id + " danger " + string(round(_Z.danger)))
        + ((_s.party <= 0) ? "" : " | party #" + string(_s.party)));
}

// =====================================================================================
// Selftests
// =====================================================================================

/// @function selftest_register_npcparty()
function selftest_register_npcparty() {
    selftest_register("npcai.risk", npc_party_test__risk);
    selftest_register("npcai.party_pick", npc_party_test__pick);
    selftest_register("npcai.loot_split", npc_party_test__split);
    selftest_register("npcai.party_life", npc_party_test__life);
    selftest_register("npcai.class_data", npc_party_test__classes);
}

function npc_party_test__risk() {
    var _L = [{ danger: 10 }, { danger: 30 }, { danger: 90 }];
    assert_eq(ai_trip_pick(_L, 60, 1.2, 0.6).danger, 30, "the richest comfortable zone");
    assert_eq(ai_trip_pick(_L, 12, 1.2, 0.6).danger, 10, "else the weakest one still allowed");
    assert_true(ai_trip_pick(_L, 8, 1.2, 0.6) == undefined, "nothing above danger / power 1.2");
    var _n = npc_goal_test__person("knight", "fighter", 20);
    _n.traits = ["brave"];
    var _brave = ai_trip_retreat_hp(_n);
    assert_true(ai_trip_ratio(_n) <= global.__aitrip.max_ratio, "bravery never beats the limit");
    _n.traits = ["cowardly"];
    assert_true(ai_trip_retreat_hp(_n) > _brave && ai_trip_ratio(_n) < global.__aitrip.max_ratio, "cowards turn back sooner and risk less");
    return true;
}

function npc_party_test__pick() {
    var _c = [{ id: 5, role: "damage", level: 9 }, { id: 3, role: "damage", level: 9 }, { id: 7, role: "healer", level: 2 },
        { id: 8, role: "tank", level: 4 }];
    var _p = npc_party_pick("damage", _c, 3);
    assert_true(array_length(_p) == 3 && _p[0] == 8 && _p[1] == 7 && _p[2] == 3, "tank, healer, then the best (lower id)");
    var _q = npc_party_pick("tank", _c, 1);
    assert_true(array_length(_q) == 1 && _q[0] == 7, "a tank leader looks for a healer");
    assert_eq(_c[0].id, 5, "the list is not reordered");
    return true;
}

function npc_party_test__split() {
    var _M = [{ id: 1, level: 9, gear: 3 }, { id: 2, level: 5, gear: 1 }, { id: 3, level: 7, gear: 3 }];
    var _s = npc_party_split(_M, 10, []);
    assert_true(_s[0] == 4 && _s[1] == 3 && _s[2] == 3, "gold in equal parts, the rest to the leader");
    var _g = npc_party_split(_M, 0, [100, 50]);
    assert_true(_g[1] == 150 && _g[0] == 0, "gear goes to who needs it");
    var _h = npc_party_split(_M, 0, [1, 2, 4]);
    assert_true(_h[1] == 3 && _h[0] == 4, "after that to the highest level");
    return true;
}

/// Made-up people with real-looking records but no agent.
function npc_party_test__life() {
    var _G = global.__npcparty;
    var _was = [_G.next, _G.formed, _G.disbanded];
    var _ids = [-9001, -9002, -9003];
    var _by = global.__npc.by_id;
    var _people = [];
    for (var _i = 0; _i < 3; _i++) {
        var _n = npc_goal_test__person("knight", "fighter", 20);
        _n.npc_id = _ids[_i];
        _by[$ string(_ids[_i])] = _n;
        array_push(_people, _n);
    }
    try {
        var _list = [_ids[0], _ids[1], _ids[2]];
        var _P = npc_party_create(_list, "rank_up", "zone_test", 100);
        assert_true(_people[2].goal.party == _P.id && _people[2].goal.zone == "zone_test", "everybody joined");
        var _row = npc_party__save();
        npc_party_leave(_people[2], "test");
        assert_eq(array_length(_P.members), 2, "a follower leaves");
        assert_true(npc_party_get(_P.id) != undefined, "two are still a party");
        npc_goal_forget(_people[0]);
        assert_true(npc_party_get(_P.id) == undefined && _people[1].goal.party == 0, "the leader's new plan ends it");
        var _found = false;
        for (var _r = 0; _r < array_length(_row.rows); _r++) if (_row.rows[_r][0] == _P.id) _found = true;
        assert_true(_found, "it was in the save data");
        _people[0].goal.party = 4;
        _people[0].goal.zone = "zone_test";
        _people[0].goal.potion = true;
        _people[0].goal.out = true;
        var _back = npc__unpack(json_parse(json_stringify(npc__pack(_people[0]))), "halvern").goal;
        assert_true(_back.party == 4 && _back.zone == "zone_test" && _back.potion && _back.out, "trip state survives a save");
    } finally {
        for (var _k = 0; _k < 3; _k++) {
            var _s = _people[_k].goal;
            if (_s != undefined && _s.party > 0) {
                var _left = npc_party_get(_s.party);
                if (_left != undefined && _left.zone == "zone_test") npc_party_disband(_left, "test");
            }
            variable_struct_remove(_by, string(_ids[_k]));
        }
        _G.next = _was[0];
        _G.formed = _was[1];
        _G.disbanded = _was[2];
    }
    return true;
}

function npc_party_test__classes() {
    var _cls = global.__npc.classes;
    for (var _i = 0; _i < array_length(_cls); _i++) {
        var _c = _cls[_i];
        assert_true(is_struct(_c[$ "action_weights"]) && data_get(_c, "risk", 0) > 0, _c.id + " has weights and a risk");
        var _keys = variable_struct_get_names(_c.action_weights);
        for (var _k = 0; _k < array_length(_keys); _k++) assert_true(npc_plan_action(_keys[_k]) != undefined, _c.id + ": " + _keys[_k]);
    }
    return true;
}
