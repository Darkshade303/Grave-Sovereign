// scr_town_pros_dev (IDE folder Debug) — Step 51 console and selftests. Commands: `town info <id>`, `town mod <id> <tag> <points>
// <days>`, `town build <id>`, `town finish <id>`, `town tick <id> [days]`, `guards <id>`. (`prosperity <id> <points>` from Step 43
// still previews a tier instantly and drops the build queue.) Selftests `pros.*` run on pure functions and throwaway records.

/// @function town_pros_dev_init()
/// @description Boot, after town_pros_init and town_dev_init.
function town_pros_dev_init() {
    con_register("town info", "town info <id>: prosperity inputs, trend, modifiers, guards, queue", town_pros_dev__cmd_info, [{ name: "id", type: "string" }]);
    con_register("town mod", "town mod <id> <tag> <points> <days>: add a timed prosperity modifier", town_pros_dev__cmd_mod,
        [{ name: "id", type: "string" }, { name: "tag", type: "string" }, { name: "points", type: "float" }, { name: "days", type: "int" }]);
    con_register("town build", "town build <id>: the construction queue of the town", town_pros_dev__cmd_build, [{ name: "id", type: "string" }]);
    con_register("town finish", "town finish <id>: finish every open site at once", town_pros_dev__cmd_finish, [{ name: "id", type: "string" }]);
    con_register("town tick", "town tick <id> [days]: run the prosperity day now (days times)", town_pros_dev__cmd_tick,
        [{ name: "id", type: "string" }, { name: "days", type: "int", optional: true, def: 1 }]);
    con_register("guards", "guards <id>: the town's guards by job, range, target, loyalty of the weakest", town_pros_dev__cmd_guards, [{ name: "id", type: "string" }]);
    con_register("forest", "forest [id]: no id lists the wooded towns; with one: wild and planted trees, planting plan, timber limit", town_pros_dev__cmd_forest,
        [{ name: "id", type: "string", optional: true, def: "" }]);
    con_register("forest age", "forest age <id> <days>: make the planted trees <days> older (see them grow)", town_pros_dev__cmd_forest_age,
        [{ name: "id", type: "string" }, { name: "days", type: "int" }]);
    con_register("mine", "mine [id]: no id lists the mining towns; with one: ore reserve, daily limit and what was dug", town_pros_dev__cmd_mine,
        [{ name: "id", type: "string", optional: true, def: "" }]);
    con_register("work", "work <town> [fix]: every yard / field worker of the town: what they do, needs, body, walk state; `fix` refills their needs", town_pros_dev__cmd_work,
        [{ name: "town", type: "string" }, { name: "fix", type: "string", optional: true, def: "" }]);
    dev_overlay_add_section("prosperity", town_pros_dev__overlay);
}

function town_pros_dev__overlay(_lines, _cols) {
    var _G = global.__pros;
    array_push(_lines, "prosperity: " + string_format(_G.max_ms, 1, 2) + " ms/day (max), changes " + string(_G.tier_changes) + ", sites "
        + string(town_build_metric_sites()) + ", in decline " + string(town_pros__metric_decline()));
    array_push(_cols, c_white);
}

function town_pros_dev__find(_id) {
    var _T = town_get(_id);
    if (_T == undefined) con_error("no town '" + _id + "' (type: towns)");
    return _T;
}

function town_pros_dev__cmd_info(_a) {
    var _T = town_pros_dev__find(_a.id);
    if (_T == undefined) return;
    var _L = town_pros_ui_lines(_a.id);
    for (var _i = 0; _i < array_length(_L); _i++) con_print(_L[_i][1]);
    var _I = town_pros_info(_a.id);
    for (var _k = 0; _k < array_length(_I.inputs); _k++) {
        var _x = _I.inputs[_k];
        con_print("  " + _x.id + ": " + string_format(_x.value, 1, 2) + " x " + string_format(_x.weight, 1, 1) + " = " + string_format(_x.part, 1, 2) + " pts/day");
    }
    var _S = town_pros_state(_a.id);
    con_print("  organic " + string_format(_S.org, 1, 2) + ", total " + string_format(_S.tot, 1, 2) + ", income " + string_format(_S.income, 1, 1) + "/day, last tier change day "
        + string(_S.last_tier));
    for (var _m = 0; _m < array_length(_S.mods); _m++) {
        var _md = _S.mods[_m];
        con_print("  mod " + _md.tag + ": " + string_format(town_mod_rate(_md), 1, 2) + "/day, " + string(_md.left) + " of " + string(_md.days) + " days left");
    }
    if (array_length(_S.closed) > 0) con_print("  closed workplaces: " + string(array_length(_S.closed)));
    con_ok(_a.id + " (the notice board shows the same)");
}

function town_pros_dev__cmd_mod(_a) {
    if (town_pros_dev__find(_a.id) == undefined) return;
    if (_a.days < 1) { con_error("days must be at least 1"); return; }
    var _m = town_mod_add(_a.id, _a.tag, _a.points, _a.days);
    con_ok(_a.tag + ": " + string_format(_a.points, 1, 0) + " points over " + string(_a.days) + " days (" + string_format(town_mod_rate(_m), 1, 2) + " a day)");
}

function town_pros_dev__cmd_build(_a) {
    var _T = town_pros_dev__find(_a.id);
    if (_T == undefined) return;
    var _S = town_pros_state(_a.id);
    var _crew = town_build_crew(_T);
    con_print("builders " + string(array_length(_crew)) + (array_length(_crew) == 0 ? " (a hired crew of " + string(global.__pbuild.hired) + ")" : "") + ", sites " + string(array_length(_S.queue)));
    var _names = ["", "foundation", "building 1", "building 2", "building 3", "built"];
    for (var _i = 0; _i < array_length(_S.queue); _i++) {
        var _e = _S.queue[_i];
        var _P = _T.plots[_e.p];
        con_print(string(_e.p) + "  " + _P.def.type + "  " + _e.kind + " " + _e.cls + "  " + string_format(100 * _e.bd / max(0.01, _e.need), 1, 0) + "%  " + _names[_e.stage]
            + (_e.paid ? "" : "  unpaid") + ((_e.stalled != "") ? "  STALLED: " + _e.stalled : "") + ((_e.crew > 0) ? "  crew " + string(_e.crew) : ""));
    }
    con_ok(_a.id + (_S.declining ? " (declining: only builds continue)" : ""));
}

function town_pros_dev__cmd_finish(_a) {
    var _T = town_pros_dev__find(_a.id);
    if (_T == undefined) return;
    con_ok(string(town_build_finish_now(_T)) + " sites finished");
}

function town_pros_dev__cmd_tick(_a) {
    var _T = town_pros_dev__find(_a.id);
    if (_T == undefined) return;
    var _n = clamp(_a.days, 1, 200);
    var _S = town_pros_state(_a.id);
    for (var _i = 0; _i < _n; _i++) {
        _S.last_day = -1;
        town_pros_update(_T, clock_total());
        _S.last_day = -1;
    }
    var _I = town_pros_info(_a.id);
    con_ok(_a.id + ": " + string(_n) + " day(s), points " + string_format(_I.points, 1, 1) + ", tier " + string(_I.tier) + ", trend " + string_format(_I.trend, 1, 2));
}

function town_pros_dev__cmd_guards(_a) {
    var _T = town_pros_dev__find(_a.id);
    if (_T == undefined) return;
    var _S = town_pros_state(_a.id);
    var _L = town_guard_list(_T);
    var _by = {};
    var _weak = town_guard__weakest(_L, "");
    for (var _i = 0; _i < array_length(_L); _i++) _by[$ _L[_i].job] = (_by[$ _L[_i].job] ?? 0) + 1;
    var _names = variable_struct_get_names(_by);
    array_sort(_names, true);
    for (var _k = 0; _k < array_length(_names); _k++) con_print("  " + _names[_k] + ": " + string(_by[$ _names[_k]]));
    var _r = town_guard_range(_T.tier);
    con_print("guards " + string(array_length(_L)) + ", tier " + string(_T.tier) + " range " + string(_r[0]) + "-" + string(_r[1]) + ", target " + string(_S.g_tgt)
        + ", wage bill " + string(floor(town_guard__avg_wage(_L) * array_length(_L))) + "/day vs income " + string(floor(_S.income)) + "/day, treasury " + string(floor(_T.treasury)));
    if (_weak != undefined) con_print("least loyal: " + _weak.name + " (" + string(town_guard_loyalty(_weak)) + ")");
    var _un = variable_struct_get_names(_S.unpaid);
    if (array_length(_un) > 0) con_print("unpaid guards: " + string(array_length(_un)));
    con_ok(_a.id);
}

// =====================================================================================
// Selftests
// =====================================================================================

/// @function selftest_register_prosperity()
function selftest_register_prosperity() {
    selftest_register("pros.thresholds", pros_test__thresholds);
    selftest_register("pros.noise", pros_test__noise);
    selftest_register("pros.delta", pros_test__delta);
    selftest_register("pros.mods", pros_test__mods);
    selftest_register("pros.inputs", pros_test__inputs);
    selftest_register("pros.tax", pros_test__tax);
    selftest_register("pros.guards", pros_test__guards);
    selftest_register("pros.donate", pros_test__donate);
    selftest_register("pros.build", pros_test__build);
    selftest_register("pros.queue", pros_test__queue);
    selftest_register("pros.request", pros_test__request);
    selftest_register("pros.yard", pros_test__yard);
    selftest_register("pros.forest", pros_test__forest);
    selftest_register("pros.mine", pros_test__mine);
    selftest_register("pros.farm", pros_test__farm);
    selftest_register("pros.info", pros_test__info);
    selftest_register("pros.save_roundtrip", pros_test__save);
}

function pros_test__thresholds() {
    assert_true(town_pros_next_tier(3, 1399, 99, 5) == 3, "1,399 stays tier 3");
    assert_true(town_pros_next_tier(3, 1400, 99, 5) == 4, "1,400 goes up");
    assert_true(town_pros_next_tier(4, 1380, 99, 5) == 4, "1,380 stays tier 4");
    assert_true(town_pros_next_tier(4, 1260, 99, 5) == 4, "1,260 is not below the line");
    assert_true(town_pros_next_tier(4, 1259, 99, 5) == 3, "below 1,260 goes down");
    assert_true(town_pros_next_tier(4, 1259, 6, 5) == 4, "not within 7 days of the last change");
    assert_true(town_pros_next_tier(4, 1259, 7, 5) == 3, "after 7 days it goes down");
    assert_true(town_pros_next_tier(2, 169, 99, 5) == 1 && town_pros_next_tier(2, 170, 99, 5) == 2, "tier 2 falls below 170 (minimum 30)");
    assert_true(town_pros_next_tier(1, -50, 99, 5) == 1, "tier 1 never falls");
    assert_true(town_pros_next_tier(3, 2000, 99, 3) == 3, "max tier holds");
    return true;
}

function pros_test__noise() {
    var _tier = 3, _last = -999, _changes = 0;
    for (var _d = 0; _d < 400; _d++) {
        var _pts = 1400 + ((_d mod 2 == 0) ? 20 : -20) + ((_d mod 5 == 0) ? 5 : 0);
        var _to = town_pros_next_tier(_tier, _pts, _d - _last, 5);
        if (_to != _tier) { _tier = _to; _last = _d; _changes += 1; }
    }
    assert_true(_tier == 4 && _changes == 1, "noise of 20 around 1,400 changes the tier once, not " + string(_changes));
    return true;
}

function pros_test__delta() {
    var _r = town_pros_clamp_delta(50, 0, 6, 8, 25, 40);
    assert_true(_r.org == 6 && _r.tot == 6, "organic up clamps to +6");
    _r = town_pros_clamp_delta(-50, 0, 6, 8, 25, 40);
    assert_true(_r.org == -8 && _r.tot == -8, "organic down clamps to -8");
    _r = town_pros_clamp_delta(6, 100, 6, 8, 25, 40);
    assert_true(_r.tot == 25, "total up clamps to +25");
    _r = town_pros_clamp_delta(-8, -100, 6, 8, 25, 40);
    assert_true(_r.tot == -40, "total down clamps to -40");
    assert_true(abs(town_pros_ema_step(0, 1, 7) - 0.25) < 0.0001, "7-day average step is a quarter");
    return true;
}

function pros_test__mods() {
    var _S = town_pros__new();
    var _m = { tag: "t", amt: 400, days: 20, left: 20, k: 0, r0: 400 / 20 };
    array_push(_S.mods, _m);
    var _sum = 0;
    for (var _i = 0; _i < 25; _i++) _sum += town_pros__mods_day(_S);
    assert_true(abs(_sum - 400) < 0.001 && array_length(_S.mods) == 0, "an even modifier pays its total and ends");
    var _w = 20 - 1 * 19 / 2;
    array_push(_S.mods, { tag: "d", amt: -300, days: 20, left: 20, k: 1, r0: -300 / _w });
    _sum = 0;
    var _first = town_mod_rate(_S.mods[0]);
    for (var _j = 0; _j < 25; _j++) _sum += town_pros__mods_day(_S);
    assert_true(abs(_sum + 300) < 0.001, "a decaying modifier also pays its total");
    assert_true(_first < -15, "a decaying modifier starts steeper than the even rate");
    return true;
}

function pros_test__inputs() {
    assert_true(town_pros_input_food(0.5) == -1 && town_pros_input_food(-1) == 0, "famine is -1, no economy is 0");
    assert_true(town_pros_input_food(global.__pros.food_days) == 1 && town_pros_input_food(global.__pros.food_days / 2) == 0, "target is +1, half is 0");
    assert_true(abs(town_pros_input_safety(1, 0) - 1) < 0.0001 && abs(town_pros_input_safety(0, 99) + 1) < 0.0001, "safety spans -1 .. +1");
    assert_true(town_pros_input_build(1) == 1 && town_pros_input_build(0.75) == 0 && town_pros_input_build(0.2) == -1, "buildings input");
    assert_true(town_pros_tax_due(100, 100, 0.08) == 16 && town_pros_tax_due(-5, 0, 0.08) == 0, "tax = 8 % of wages + trade");
    return true;
}

function pros_test__tax() {
    if (!global.__npc.generated) return true;
    var _T = town_get("halvern");
    var _L = npc_town_list("halvern");
    var _gold = [];
    var _sum0 = 0;
    for (var _i = 0; _i < array_length(_L); _i++) { array_push(_gold, _L[_i].gold); if (!_L[_i].dead) _sum0 += _L[_i].gold; }
    var _tr = _T.treasury;
    var _S = town_pros__new();
    _S.wage_v = 400; _S.trade_v = 100;
    town_pros__tax_day(_T, _S, 10);
    var _sum1 = 0;
    for (var _k = 0; _k < array_length(_L); _k++) if (!_L[_k].dead) { _sum1 += _L[_k].gold; assert_true(_L[_k].gold >= 0, "no purse below zero"); }
    var _got = _T.treasury - _tr;
    assert_true(abs(_got - (_sum0 - _sum1)) < 0.01, "tax is a transfer: the treasury gained exactly what the purses lost");
    assert_true(_got <= _sum0, "never more than the purses hold");
    for (var _j = 0; _j < array_length(_L); _j++) _L[_j].gold = _gold[_j];
    _T.treasury = _tr;
    return true;
}

function pros_test__guards() {
    for (var _t = 1; _t <= 5; _t++) {
        var _r = town_guard_range(_t);
        var _lo = town_guard_wanted(_t, 0, 0, 4), _hi = town_guard_wanted(_t, 1, 0, 4);
        assert_true(_lo == _r[0] && _hi == _r[1], "tier " + string(_t) + " guards at progress 0 and 1 are the range ends");
        var _capped = town_guard_wanted(_t, 1, 1, 4);
        assert_true(_capped == _r[0], "a tiny income holds the minimum, never below");
        for (var _n = _r[0]; _n <= _r[1]; _n++) {
            var _m = town_guard_mix(_t, _n);
            assert_true(_m.captain + _m.paladin + _m.battle_mage + _m.guard == _n && _m.guard >= 0, "mix sums to the count");
            assert_true(_t >= 3 || _m.captain == 0, "a captain only from tier 3");
        }
    }
    assert_true(town_guard_range(1)[0] == 2 && town_guard_range(2)[0] == 4 && town_guard_range(2)[1] == 6, "design table: 2 / 4-6");
    assert_true(town_guard_range(3)[0] >= 10 && town_guard_range(3)[1] <= 17, "tier 3: 10-16 plus a captain");
    assert_true(town_guard_range(5)[0] >= 50, "tier 5: 50 and more");
    var _m5 = town_guard_mix(5, 60);
    assert_true(_m5.paladin == 6 && _m5.battle_mage == 6, "tier 5 elite shares are 10 % each");
    return true;
}

function pros_test__donate() {
    assert_true(town_pros_donate_points(0, 100) == 2, "100 crowns give +2");
    assert_true(town_pros_donate_points(10, 100) == 1, "past 10 points a day the rate halves");
    assert_true(town_pros_donate_points(20, 100) == 0, "the daily cap holds");
    assert_true(town_pros_donate_points(0, 10000) == 20, "a large gift stops at the cap");
    assert_true(town_pros_donate_points(0, 99) == 0, "under 100 crowns gives nothing");
    return true;
}

function pros_test__build() {
    assert_true(town_build_need("S", "build") == 3 && town_build_need("M", "build") == 6 && town_build_need("L", "build") == 12, "1 / 2 / 4 days x 3 builders");
    assert_true(town_build_need("L", "repair") == 3, "a repair is a quarter");
    assert_true(town_build_stage_of(0) == 1 && town_build_stage_of(0.25) == 2 && town_build_stage_of(0.5) == 3 && town_build_stage_of(0.75) == 4 && town_build_stage_of(1) == 5, "stages");
    var _cls = ["S", "M", "L"];
    for (var _c = 0; _c < 3; _c++) {
        var _L = town_build_cost(_cls[_c], "build");
        assert_true(array_length(_L) > 0, "materials for " + _cls[_c]);
        for (var _i = 0; _i < array_length(_L); _i++) assert_true(econ_good_index(_L[_i][0]) >= 0, "good '" + _L[_i][0] + "' exists");
    }
    assert_true(town_build_class({ w: 5, h: 5 }) == "S" && town_build_class({ w: 7, h: 6 }) == "M" && town_build_class({ w: 10, h: 10 }) == "L", "classes by area");
    assert_true(town_build__rank("field") < town_build__rank("home") && town_build__rank("home") < town_build__rank("smithy") && town_build__rank("smithy") < town_build__rank("chapel"), "priority: food, homes, work, civic");
    return true;
}

/// A throwaway tier-3 record under another id: scanning builds a queue without touching a real town.
function pros_test__queue() {
    var _T = town_test__rec("halvern");
    _T[$ "id"] = "pros_test";
    town_reconcile(_T, 3);
    var _S = town_pros_state("pros_test");
    _S.queue = [];
    town_reconcile_staged(_T, 4);
    var _n = town_build_scan(_T);
    var _want = 0;
    for (var _i = 0; _i < array_length(_T.plots); _i++) {
        var _P = _T.plots[_i];
        if (!_P.def.pinned && _P.def.min_tier <= 4 && (_P.state == PlotState.EMPTY || _P.level < town__level(_P.def, 4))) _want += 1;
    }
    assert_true(_n == _want && _n > 0, "one site per plot that is missing or below its level (" + string(_n) + " of " + string(_want) + ")");
    assert_true(town_build_scan(_T) == 0, "scanning twice adds nothing");
    var _o = town_build__order(_S.queue);
    for (var _k = 1; _k < array_length(_o); _k++) assert_true(_S.queue[_o[_k - 1]].pr <= _S.queue[_o[_k]].pr, "sites are in priority order");
    var _first = _S.queue[_o[0]];
    assert_true(town_build__rank(_T.plots[_first.p].def.type) <= town_build__rank(_T.plots[_S.queue[_o[array_length(_o) - 1]].p].def.type), "food and homes before civic");
    variable_struct_remove(global.__pros.towns, "pros_test");
    return true;
}

function pros_test__request() {
    econ_ensure();
    if (econ_town("halvern") == undefined) return true;
    var _before = array_length(econ_requests("halvern"));
    var _ok = econ_request_post("halvern", "timber", 50);
    var _L = econ_requests("halvern");
    assert_true(_ok ? (array_length(_L) > 0) : (array_length(_L) >= 1), "a request is open after posting, or the list was already full");
    var _g = econ_good_index("timber");
    var _found = false;
    for (var _i = array_length(_L) - 1; _i >= 0; _i--) {
        if (_L[_i].g != _g) continue;
        _found = true;
        if (array_length(_L) > _before) array_delete(_L, _i, 1);
    }
    assert_true(_found || !_ok, "the request is for timber");
    return true;
}

function pros_test__info() {
    var _I = town_pros_info("halvern");
    assert_true(_I != undefined && array_length(_I.inputs) == 5, "five inputs");
    assert_true(array_length(_I.strengths) == 3 && array_length(_I.weaknesses) == 3, "three strengths and three weaknesses");
    assert_true(_I.inputs[array_get_index(["trade", "food", "safety", "build", "quests"], _I.strengths[0])].part >= _I.inputs[array_get_index(["trade", "food", "safety", "build", "quests"], _I.weaknesses[0])].part, "strengths rank above weaknesses");
    var _L = town_pros_ui_lines("halvern");
    assert_true(array_length(_L) >= 8 && string_pos(string(_I.pop), _L[5][1]) > 0, "the page prints the same numbers as `town info`");
    assert_true(_I.progress >= 0 && _I.progress <= 1, "progress is a fraction");
    return true;
}

function pros_test__save() {
    var _a = json_stringify(town_pros_export());
    town_pros_import(json_parse(_a));
    var _b = json_stringify(town_pros_export());
    assert_true(_a == _b, "export, import, export gives the same text");
    return true;
}

/// Step 51b: the lumberyard (data, work cycle, tool, store).
function pros_test__yard() {
    assert_true(npc_life_yard_next(0, 5, true) == 0 && npc_life_yard_next(0, 6, true) == 1, "chop 6 beats, then lift a log");
    assert_true(npc_life_yard_next(0, 6, false) == 0, "no log pile: keep chopping");
    assert_true(npc_life_yard_next(1, 1, true) == 2 && npc_life_yard_next(2, 99, true) == 2, "lift 1 beat, then walk (a walk ends on arrival, not by time)");
    assert_true(npc_life_yard_next(3, 1, true) == 4 && npc_life_yard_next(4, 99, true) == 4, "set down 1 beat, then walk back");
    assert_true(npc_life_wood_next(0, 1) == 0 && npc_life_wood_next(0, 2) == 1 && npc_life_wood_next(1, 99) == 1, "rest 2 beats, then walk to the tree (a walk ends on arrival)");
    assert_true(npc_life_wood_next(2, 5) == 2 && npc_life_wood_next(2, 6) == 3 && npc_life_wood_next(3, 1) == 4 && npc_life_wood_next(4, 99) == 4, "chop 6 beats, lift, carry (ends on arrival)");
    assert_true(npc_life_wood_next(5, 1) == 6 && npc_life_wood_next(6, 99) == 6, "set down, walk back");
    assert_true(npc_life_tree_name("oak_2") && npc_life_tree_name("pine_1") && npc_life_tree_name("birch_1") && !npc_life_tree_name("stump_1") && !npc_life_tree_name("dead_tree_1") && !npc_life_tree_name("bush_1"), "woodcutters fell oak, pine and birch only");
    var _cul = ["peasant", "imperial"];
    for (var _c = 0; _c < 2; _c++) {
        var _row = data_row("structures", "tw_" + _cul[_c] + "_lumberyard");
        assert_true(_row != undefined, "yard structure of " + _cul[_c]);
        if (_row == undefined) continue;
        var _w = 0, _st = 0, _fo = 0;
        for (var _a = 0; _a < array_length(_row.anchors); _a++) {
            var _A = _row.anchors[_a];
            if (_A.type == "work") { _w += 1; if (_A.job == "forester") _fo += 1; }
            if (_A.type == "storage") _st += 1;
        }
        assert_true(_w == 3 && _fo == 1 && _st >= 1, "two woodcutters, a forester and a log pile store");
    }
    var _wj = global.__npc.wardrobe.jobs[$ "woodcutter"];
    assert_true(is_struct(_wj) && _wj[$ "hand"] == "main_hand_axe", "the woodcutter carries an axe");
    assert_true(array_get_index(anim_rig_layers("humanoid"), "off_hand_log") >= 0 || array_length(anim_rig_layers("humanoid")) == 0, "the carried log layer is in the rig");
    var _t = town_get("village_hollow_forest_1");
    var _pt = global.__town.types[$ "lumberyard"];
    assert_true(_pt != undefined, "plot type lumberyard");
    if (_t != undefined) {
        var _n = 0;
        for (var _i = 0; _i < array_length(_t.plots); _i++) if (_t.plots[_i].def.type == "lumberyard") _n += 1;
        assert_true(_n == 1, "village_hollow_forest_1 (wooded) has one lumberyard");
    }
    return true;
}

/// Step 51c: managed forests (planting plan, growth, felling, the grove picture, who has a yard).
function pros_test__forest() {
    var _G = global.__forest;
    var _t = town_forest_plant_target(1, 0);
    assert_true(abs(_t - 2 * 1 / _G.survive) < 0.0001, "an empty forest plants at twice the rate it fells (ratio 2): " + string(_t));
    var _steady = 1 / _G.survive * _G.mature;
    assert_true(abs(town_forest_plant_target(1, _steady) - 1 / _G.survive) < 0.0001, "the right number growing: plant what is felled (over survival)");
    assert_true(town_forest_plant_target(1, _G.pipe_max) == 0, "no planting above the pipeline limit");
    assert_true(town_forest_plant_target(1, 100000) == 0, "a full pipeline plants nothing");
    assert_true(town_forest_stage(0) == 0 && town_forest_stage(_G.young) == 1 && town_forest_stage(_G.mature) == 2, "sapling, young, mature");
    var _S = { wild: 100, wild0: 100, coh: [[0, 10], [100, 10], [300, 4]], ema: 1, plan_acc: 0, planted: 0, felled: 0, stumps: [], last_day: -1, vis_day: 0, vis: "" };
    var _c = town_forest_counts(_S, 300);
    assert_true(_c.mature == 10 && _c.young == 10 && _c.sap == 4 && _c.pipeline == 14, "counts by stage");
    var _cap = town_forest_cap(_S, 300);
    assert_true(abs(_cap - (10 + 100 - _G.floor * 100) * _G.tpt / _G.sustain) < 0.0001, "the limit is mature + usable wild trees");
    var _done = town_forest_fell(_S, 14, 300);
    assert_true(abs(_done - 14) < 0.0001 && _S.coh[0][1] == 10 && _S.coh[0][0] == 100, "managed mature trees are felled first (" + string(array_length(_S.coh)) + " cohorts)");
    assert_true(abs(_S.wild - 96) < 0.0001, "then wild trees");
    var _all = town_forest_fell(_S, 1000, 300);
    assert_true(_S.wild >= _G.floor * 100 - 0.0001, "the wild forest is never felled below the floor");
    assert_true(_all < 1000, "felling stops when the trees run out");
    assert_true(town_forest_tree_prop(0, 5, 6) == "bush_1" && town_forest_tree_prop(1, 5, 6) == "bush_2", "sapling and young tree props");
    assert_true(npc_life_tree_name(town_forest_tree_prop(2, 5, 6)) && town_forest_tree_prop(2, 5, 6) == town_forest_tree_prop(2, 5, 6), "a grown tree is a fixed tree of the forest");
    assert_true(map_prop_id("stump_1") > 0 && map_prop_id("bush_1") > 0 && map_prop_id("bush_2") > 0, "the props of felling and planting exist");
    // who has a yard: wooded towns only
    var _rows = town_ids();
    var _n = 0;
    for (var _i = 0; _i < array_length(_rows); _i++) {
        var _tw = town_get(_rows[_i]);
        if (_tw == undefined) continue;
        var _forest = array_contains(_tw.specialisations, "forestry");
        if (_tw == undefined) continue;
        var _yards = 0;
        for (var _p = 0; _p < array_length(_tw.plots); _p++) if (_tw.plots[_p].def.type == "lumberyard") _yards += 1;
        if (!_forest) assert_true(_yards == 0, _rows[_i] + " is not wooded: no lumberyard");
        else _n += 1;
    }
    assert_true(_n >= 3, "some towns are wooded");
    // the grove picture is stable and fits its plot
    var _g1 = town_forest_grove_props("village_hollow_forest_1", 10, 7);
    var _g2 = town_forest_grove_props("village_hollow_forest_1", 10, 7);
    assert_true(array_length(_g1) == 70 && json_stringify(_g1) == json_stringify(_g2), "the same forest draws the same grove");
    return true;
}

function town_pros_dev__list(_spec, _field) {
    var _ids = town_ids();
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _t = town_get(_ids[_i]);
        if (!array_contains(_t.specialisations, _spec)) continue;
        var _yard = 0;
        for (var _p = 0; _p < array_length(_t.plots); _p++) if (_t.plots[_p].def.type == ((_spec == "forestry") ? "lumberyard" : "mine")) _yard += 1;
        con_print(_ids[_i] + "  tier " + string(_t.tier) + "  " + _field + " " + string(_t[$ _field]) + "  " + ((_yard > 0) ? "yard/mine in the plan" : "NO yard/mine in the plan"));
    }
}

function town_pros_dev__cmd_forest(_a) {
    if (_a.id == "") { town_pros_dev__list("forestry", "wood"); return; }
    var _S = town_forest_state(_a.id);
    if (_S == undefined) { con_error(_a.id + " has no forestry (wooded towns: " + "see `towns`, specialisation forestry)"); return; }
    var _G = global.__forest;
    var _day = clock_day_index();
    var _c = town_forest_counts(_S, _day);
    con_print("yard " + (town_forest_is(_a.id) ? "standing" : "NOT standing") + ", foresters " + string(town_forest_foresters(_a.id)));
    con_print("wild " + string(round(_S.wild)) + " / " + string(round(_S.wild0)) + " (floor " + string(round(_G.floor * _S.wild0)) + ")");
    con_print("planted: saplings " + string(_c.sap) + ", young " + string(_c.young) + ", mature " + string(_c.mature) + "  (total planted " + string(_S.planted) + ", felled " + string(round(_S.felled)) + ")");
    con_print("fells " + string_format(_S.ema, 1, 2) + " trees/day; wants " + string_format(_S.ema / _G.survive * _G.mature, 1, 0) + " growing, plants "
        + string_format(town_forest_plant_target(_S.ema, _c.pipeline), 1, 2) + "/day");
    con_print("timber limit " + string_format(town_forest_cap(_S, _day), 1, 1) + "/day, grove picture " + town_forest__signature(_S, _day));
}

function town_pros_dev__cmd_forest_age(_a) {
    var _S = town_forest_state(_a.id);
    if (_S == undefined) { con_error(_a.id + " has no forestry"); return; }
    for (var _i = 0; _i < array_length(_S.coh); _i++) _S.coh[_i][0] -= _a.days;
    _S.vis_day = -999;
    con_ok(string(array_length(_S.coh)) + " groups of trees are " + string(_a.days) + " days older");
}

function town_pros_dev__cmd_mine(_a) {
    if (_a.id == "") { town_pros_dev__list("mining", "ore"); return; }
    var _S = town_mine_state(_a.id);
    if (_S == undefined) { con_error(_a.id + " has no mining (mountain towns only)"); return; }
    con_print("mine " + (town_mine_is(_a.id) ? "standing" : "NOT standing") + ", reserve " + string(round(_S.reserve)) + " / " + string(round(_S.reserve0))
        + ", dug " + string(round(_S.dug)) + ", limit " + string_format(town_mine_cap(_S), 1, 1) + " ore/day");
}

/// Step 51d: the ore reserve and who has a mine.
function pros_test__mine() {
    var _S = { reserve: 1000, reserve0: 1000, dug: 0, last_day: -1 };
    assert_true(abs(town_mine_cap(_S) - 1000 * global.__mine.cap_frac) < 0.0001, "the limit is a share of what is left");
    var _t = town_mine_dig(_S, 400);
    assert_true(_t == 400 && _S.reserve == 600 && _S.dug == 400, "digging takes from the reserve");
    assert_true(town_mine_cap(_S) < 1000 * global.__mine.cap_frac, "the limit falls as the reserve falls");
    assert_true(town_mine_dig(_S, 5000) == 600 && _S.reserve == 0 && town_mine_cap(_S) == 0, "an empty mine digs nothing");
    var _ids = town_ids();
    var _n = 0;
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _tw = town_get(_ids[_i]);
        if (_tw == undefined) continue;
        var _mining = array_contains(_tw.specialisations, "mining");
        var _mines = 0;
        for (var _p = 0; _p < array_length(_tw.plots); _p++) if (_tw.plots[_p].def.type == "mine") _mines += 1;
        if (!_mining) assert_true(_mines == 0, _ids[_i] + " has no mountains: no mine");
        else _n += 1;
    }
    assert_true(_n >= 3, "some towns are mountain towns");
    var _row = data_row("structures", "tw_peasant_mine");
    assert_true(_row != undefined && data_get(_row, "roof_id", "") == "none", "the mine is an open yard");
    var _w = 0, _st = 0;
    for (var _a = 0; _a < array_length(_row.anchors); _a++) { if (_row.anchors[_a].type == "work") _w += 1; if (_row.anchors[_a].type == "storage") _st += 1; }
    assert_true(_w == 4 && _st >= 1, "four miners and an ore store");
    var _mj = global.__npc.wardrobe.jobs[$ "miner"];
    assert_true(is_struct(_mj) && _mj[$ "hand"] == "main_hand_pickaxe", "the miner carries a pick");
    return true;
}

/// Step 51d: the crop calendar, the field picture, the granary.
function pros_test__farm() {
    var _G = global.__farm;
    assert_true(town_farm_stage(0) == 0 && town_farm_stage(_G.sow) == 1 && town_farm_stage(_G.grow) == 2 && town_farm_stage(_G.ripe) == 3 && town_farm_stage(_G.harv) == 4, "sow, grow, ripe, harvest, stubble");
    assert_true(town_farm_harvested(_G.ripe) == 0 && town_farm_harvested(_G.harv) == 1 && town_farm_harvested(_G.harv + 10) == 1, "the harvest runs from 0 to 1");
    var _seen = [0, 0, 0, 0, 0];
    for (var _d = 0; _d < CLOCK_YEAR_DAYS; _d++) _seen[town_farm_stage(_d)] += 1;
    assert_true(_seen[0] + _seen[1] + _seen[2] + _seen[3] + _seen[4] == CLOCK_YEAR_DAYS && _seen[1] > _seen[2] && _seen[3] > 0, "a year is one crop cycle");
    var _p0 = town_farm_phase(0, "halvern:a"), _p1 = town_farm_phase(1, "halvern:a");
    assert_true((_p1 - _p0 + CLOCK_YEAR_DAYS) mod CLOCK_YEAR_DAYS == 1, "a phase moves one day a day");
    assert_true(town_farm_phase(5, "halvern:a") == town_farm_phase(5, "halvern:a"), "the same field has the same phase");
    var _pic = town_farm_picture(_G.sow + 1);
    assert_true(_pic.stage == 1 && _pic.step == 0, "just after sowing nothing shows yet");
    var _props = town_farm_field_props("halvern", "none", 8, 6);
    assert_true(array_length(_props) == 48, "a field is 8 x 6 cells");
    for (var _i = 0; _i < 48; _i++) if (_props[_i] != "") assert_true((_i mod 8) mod 2 == 1, "crops stand on odd columns only (even ones are lanes)");
    var _ids = town_ids();
    var _gran = 0, _farm = 0;
    for (var _t = 0; _t < array_length(_ids); _t++) {
        var _tw = town_get(_ids[_t]);
        if (_tw == undefined) continue;
        var _g = 0, _f = 0;
        for (var _q = 0; _q < array_length(_tw.plots); _q++) { if (_tw.plots[_q].def.type == "granary") _g += 1; if (_tw.plots[_q].def.type == "field") _f += 1; }
        assert_true(_g <= 1, _ids[_t] + " has at most one granary");
        if (_g > 0) _gran += 1;
        if (_f > 0) _farm += 1;
    }
    assert_true(_gran >= 20 && _farm >= 20, "most towns have fields and a granary");
    var _row = data_row("structures", "tw_peasant_granary");
    assert_true(_row != undefined && data_get(_row, "roof_id", "") == "none", "the granary is an open yard");
    var _fj = global.__npc.wardrobe.jobs[$ "farmer"];
    assert_true(is_struct(_fj) && _fj[$ "hand"] == "main_hand_scythe", "the farmer carries a scythe");
    return true;
}

/// Step 51c-d diagnostics: where the walking workers of a town are and why.
function town_pros_dev__cmd_work(_a) {
    var _T = town_get(_a.town);
    if (_T == undefined) { con_error("no town '" + _a.town + "' (type: towns)"); return; }
    var _L = npc_town_list(_a.town);
    var _hero = actor_player();
    var _n = 0;
    con_print("clock " + string(clock_total() mod CLOCK_DAY div 60) + ":" + string(clock_total() mod 60) + "  hero tile " + ((_hero == undefined) ? "?" : string(floor(_hero.pos_x / TILE)) + "," + string(floor(_hero.pos_y / TILE))));
    for (var _i = 0; _i < array_length(_L); _i++) {
        var _p = _L[_i];
        if (_p.dead || !(npc_life_yard_job(_p) || _p.job == "builder")) continue;
        _n += 1;
        if (_a.fix == "fix") for (var _q = 0; _q < NPCLIFE_NEEDS; _q++) _p.needs[_q] = 90;
        var _g = sim_agent(_p.npc_id);
        var _nd = "";
        for (var _q2 = 0; _q2 < NPCLIFE_NEEDS; _q2++) _nd += string(round(_p.needs[_q2])) + " ";
        var _line = "needs [" + _nd + "] #" + string(_p.npc_id) + " " + _p.job + "  doing " + _p.act + "  work tile " + ((_p.work < 0) ? "none" : string(_p.work mod NPC_TILES) + "," + string(_p.work div NPC_TILES));
        if (_g == undefined) _line += "  NO AGENT";
        else {
            _line += "  agent " + ((_g.act == undefined) ? "idle" : _g.act.kind) + (_g.body ? "  BODY at " + string(floor(_g.px / TILE)) + "," + string(floor(_g.py / TILE)) : "  far (no body)");
            var _Y = _g[$ "ys"];
            if (_Y != undefined) _line += "  walk state " + string(_Y.st) + " beats " + string(_Y.beats) + " trips " + string(_Y.trips) + (_Y.carry ? " CARRYING" : "");
        }
        con_print(_line);
    }
    if (_n == 0) con_print("no woodcutters, foresters, miners, farmers, millers or builders in " + _a.town);
}
