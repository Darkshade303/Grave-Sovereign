// scr_npc_life_dev (IDE folder Debug) — Step 46 part A: `npc needs`, `npc sched`, selftests `npclife.*`.

/// @function npc_life_dev_init()
function npc_life_dev_init() {
    con_register("npc needs", "npc needs <id>: needs and activity of a person", npc_life_dev__needs, [{ name: "id", type: "int" }]);
    con_register("npc sched", "npc sched <id>: today's schedule of a person", npc_life_dev__sched, [{ name: "id", type: "int" }]);
    con_register("npc poi", "npc poi <town>: claimable places and how many are taken", npc_life_dev__poi,
        [{ name: "town", type: "string" }]);
    con_register("npc absent", "npc absent <id> [hours]: the person stays away from work", npc_life_dev__absent,
        [{ name: "id", type: "int" }, { name: "hours", type: "int", optional: true, def: 8 }]);
}

function npc_life_dev__needs(_a) {
    var _n = npc_get(_a.id);
    if (_n == undefined) { con_error("no person " + string(_a.id)); return; }
    var _s = _n.name + " (" + _n.job + ") doing " + ((_n.act == "") ? "nothing" : _n.act) + ", crowns " + string(_n.gold);
    con_ok(_s);
    for (var _i = 0; _i < NPCLIFE_NEEDS; _i++) con_ok("  " + global.__npclife.names[_i] + " " + string(round(_n.needs[_i])));
}

function npc_life_dev__sched(_a) {
    var _n = npc_get(_a.id);
    if (_n == undefined) { con_error("no person " + string(_a.id)); return; }
    var _day = clock_day_index() mod 7;
    var _min = 0;
    while (_min < 1440) {
        var _b = npc_life_block(_n.job, _n.serial, _min, _day);
        con_ok(string(_b[0] div 60) + ":00 - " + string(_b[1] div 60) + ":00  " + _b[2]);
        _min = max(_b[1], _min + 1);
    }
}

function npc_life_dev__poi(_a) {
    var _R = npc_poi_town(_a.town);
    if (_R == undefined) { con_error("no town '" + _a.town + "'"); return; }
    var _k = variable_struct_get_names(_R.kinds);
    array_sort(_k, true);
    for (var _i = 0; _i < array_length(_k); _i++) {
        var _list = _R.kinds[$ _k[_i]];
        var _taken = 0;
        for (var _j = 0; _j < array_length(_list); _j++) if (_R.held[$ string(_list[_j])] != undefined) _taken += 1;
        con_ok("  " + _k[_i] + " " + string(_taken) + "/" + string(array_length(_list)));
    }
    con_ok("stuck and moved so far: " + string(global.__npclife.stuck));
}

function npc_life_dev__absent(_a) {
    var _n = npc_get(_a.id);
    if (_n == undefined) { con_error("no person " + string(_a.id)); return; }
    npc_life_absent(_a.id, max(1, _a.hours) * 60);
    con_ok(_n.name + " stays away; a substitute takes over after an hour");
}

/// @function selftest_register_npc_life()
function selftest_register_npc_life() {
    selftest_register("npclife.coverage", npc_life_test__coverage);
    selftest_register("npclife.needs", npc_life_test__needs);
    selftest_register("npclife.save", npc_life_test__save);
    selftest_register("npclife.variants", npc_life_test__variants);
    selftest_register("npclife.places", npc_life_test__places);
}

function npc_life_test__coverage() {
    var _L = global.__npclife;
    var _ids = variable_struct_get_names(_L.scheds);
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _S = _L.scheds[$ _ids[_i]];
        var _v = variable_struct_get_names(_S);
        for (var _j = 0; _j < array_length(_v); _j++) {
            var _b = _S[$ _v[_j]];
            var _at = 0;
            for (var _k = 0; _k < array_length(_b); _k++) {
                assert_eq(_b[_k][0], _at, _ids[_i] + "." + _v[_j] + " has a gap or overlap");
                assert_true(variable_struct_exists(_L.acts, _b[_k][2]), "unknown activity " + _b[_k][2]);
                _at = _b[_k][1];
            }
            assert_eq(_at, 1440, _ids[_i] + "." + _v[_j] + " covers the day");
        }
    }
    return true;
}

function npc_life_test__needs() {
    var _decay = [-4, -5, -2, 1, -1.5, 0, -1.5];
    var _one = [80, 80, 80, 80, 80, 80, 80];
    var _two = [80, 80, 80, 80, 80, 80, 80];
    npc_life_settle(_one, undefined, _decay, 120);
    npc_life_settle(_two, undefined, _decay, 60);
    npc_life_settle(_two, undefined, _decay, 60);
    for (var _i = 0; _i < NPCLIFE_NEEDS; _i++) assert_eq(_one[_i], _two[_i], "one step equals two");
    assert_eq(npc_life_choose([80, 80, 80, 80, 80, 80, 80], "work", 15), "work", "schedule when content");
    assert_eq(npc_life_choose([10, 5, 80, 80, 80, 80, 80], "work", 15), "sleep", "the lowest critical need wins");
    return true;
}

function npc_life_test__save() {
    var _n = npc__blank("mournvale");
    _n.needs = [12.5, 40, 50, 60, 70, 80, 90];
    _n.act = "sleep";
    _n.act_min = 600;
    _n.wage_day = 3;
    var _h = npc__unpack(json_parse(json_stringify(npc__pack(_n))), "mournvale");
    assert_true(_h.needs[0] == 12.5 && _h.act == "sleep" && _h.act_min == 600 && _h.wage_day == 3, "life fields");
    var _old = npc__pack(_n);
    array_resize(_old, 22);
    var _o = npc__unpack(_old, "mournvale");
    assert_true(_o.act == "" && array_length(_o.needs) == NPCLIFE_NEEDS, "a version 1 record gets defaults");
    return true;
}

function npc_life_test__variants() {
    var _L = global.__npclife;
    assert_eq(npc_life_block("smith", 0, 11 * 60 + 30, _L.market_day)[2], "browse_market", "market day");
    assert_eq(npc_life_block("smith", 0, 11 * 60 + 30, _L.market_day + 1)[2], "work", "ordinary day");
    assert_eq(npc_life_block("smith", 0, 8 * 60 + 30, _L.rest_day)[2], "pray", "rest day");
    assert_eq(npc_life_block("guard", 1, 60, 0)[2], "patrol", "night shift");
    return true;
}

function npc_life_test__places() {
    var _keep = global.__npclife.poi;
    global.__npclife.poi = {};
    try {
        var _R = npc_poi_town("halvern");
        _R.kinds = { seat: [10 * NPC_TILES + 10, 10 * NPC_TILES + 12] };
        _R.held = {};
        var _a = npc__blank("halvern"), _b = npc__blank("halvern"), _c = npc__blank("halvern");
        _a.npc_id = -1; _b.npc_id = -2; _c.npc_id = -3;
        var _first = npc_poi_claim(_a, ["seat"], [10, 10], 24);
        var _second = npc_poi_claim(_b, ["seat"], [10, 10], 24);
        assert_true(_first[0] == 10 && _second[0] == 12, "one person per seat, nearest first");
        assert_true(npc_poi_claim(_c, ["seat"], [10, 10], 24) == undefined, "full: nobody waits");
        npc_poi_release(_a);
        assert_true(npc_poi_claim(_c, ["seat"], [10, 10], 24) != undefined, "a released seat is free");
    } finally {
        global.__npclife.poi = _keep;
    }
    assert_eq(npc_life_pose_clip("sleep", "smith"), "lying", "sleep");
    assert_eq(npc_life_pose_clip("work", "smith"), "attack_melee", "hammering");
    return true;
}
