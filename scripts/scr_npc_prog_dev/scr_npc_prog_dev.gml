// scr_npc_prog_dev (IDE folder Debug) — Step 48: `npc kill / xp / level / corpses`, `town vacancies` and the
// selftests `npcprog.*`.

/// @function npc_prog_dev_init()
function npc_prog_dev_init() {
    con_register("npc kill", "npc kill <id> [hero] | npc kill town <town> <n> [hero]", npc_prog_dev__kill,
        [{ name: "who", type: "string" }, { name: "a", type: "string", optional: true, def: "" },
         { name: "n", type: "string", optional: true, def: "" }, { name: "b", type: "string", optional: true, def: "" }]);
    con_register("npc xp", "npc xp <id> <n>: give experience", npc_prog_dev__xp,
        [{ name: "id", type: "int" }, { name: "n", type: "int" }]);
    con_register("npc level", "npc level <id> <n>: set the level", npc_prog_dev__level,
        [{ name: "id", type: "int" }, { name: "n", type: "int" }]);
    con_register("npc corpses", "npc corpses: bodies of townspeople", npc_prog_dev__corpses);
    con_register("town vacancies", "town vacancies <id>: empty places and when they fill", npc_prog_dev__vacancies,
        [{ name: "town", type: "string" }]);
}

function npc_prog_dev__hero_id(_word) {
    var _h = actor_player();
    return (_word == "hero" && _h != undefined) ? _h.aid : -1;
}

function npc_prog_dev__one(_n, _killer) {
    var _name = _n.name + " (" + string(_n.npc_id) + ", " + _n.cls + " " + string(_n.level) + ")";
    if (npc_apply_casualty(_n.npc_id, "dev", _killer)) con_ok(_name + " died");
    else con_warn(_name + (_n.dead ? " is already dead" : " is essential: downed, not dead"));
}

function npc_prog_dev__kill(_a) {
    npc_presence_register_all();
    if (_a.who != "town") {
        var _n = npc_get(real(string_digits(_a.who) == "" ? "0" : string_digits(_a.who)));
        if (_n == undefined) { con_error("no person '" + _a.who + "'"); return; }
        npc_prog_dev__one(_n, npc_prog_dev__hero_id(_a.a));
        return;
    }
    if (town_get(_a.a) == undefined) { con_error("no town '" + _a.a + "'"); return; }
    var _want = real(string_digits(_a.n) == "" ? "0" : string_digits(_a.n));
    var _L = npc_town_list(_a.a);
    var _ids = [];
    for (var _i = 0; _i < array_length(_L); _i++) if (!_L[_i].dead && _L[_i].tier == NpcTier.GENERIC) array_push(_ids, _L[_i].npc_id);
    array_sort(_ids, true);
    var _done = 0;
    for (var _k = 0; _k < min(_want, array_length(_ids)); _k++) if (npc_apply_casualty(_ids[_k], "dev", npc_prog_dev__hero_id(_a.b))) _done += 1;
    con_ok(string(_done) + " died; " + string(npc_population(_a.a)) + " people left");
}

function npc_prog_dev__show(_n) {
    con_ok(_n.name + ": level " + string(_n.level) + "/" + string(npc_prog_cap(_n)) + ", xp " + string(_n.xp) + "/"
        + string(stats_xp_next(_n.level)) + ", gear " + string(npc_goal_gear(_n)) + ", power " + string(round(npc_power(_n)))
        + ", crowns " + string(_n.gold));
}

function npc_prog_dev__xp(_a) {
    var _n = npc_get(_a.id);
    if (_n == undefined || _n.dead) { con_error("no living person " + string(_a.id)); return; }
    npc_prog_gain(_n, _a.n);
    npc_prog_dev__show(_n);
}

function npc_prog_dev__level(_a) {
    var _n = npc_get(_a.id);
    if (_n == undefined || _n.dead) { con_error("no living person " + string(_a.id)); return; }
    _n.level = clamp(_a.n, 1, 100);
    _n.xp = 0;
    var _g = sim_agent(_n.npc_id);
    if (_g != undefined) {
        _g.level = _n.level;
        var _b = _g.body ? actor_get(_g.aid) : undefined;
        if (_b != undefined) npc_prog_refresh(_b, _n);
    }
    npc_prog_dev__show(_n);
}

function npc_prog_dev__corpses(_a) {
    var _L = corpse_npc_list();
    for (var _i = 0; _i < min(array_length(_L), 20); _i++) {
        var _c = _L[_i];
        con_print("  " + _c.npc.name + ", " + _c.npc.cls + " " + string(_c.npc.level) + " of " + _c.npc.town
            + ": tp " + string(floor(_c.px / TILE)) + " " + string(floor(_c.py / TILE)));
    }
    con_ok(string(array_length(_L)) + " bodies of townspeople");
}

function npc_prog_dev__vacancies(_a) {
    if (town_get(_a.town) == undefined) { con_error("no town '" + _a.town + "'"); return; }
    var _Q = global.__townlife.queue;
    var _count = 0;
    for (var _i = 0; _i < array_length(_Q); _i++) {
        var _v = _Q[_i];
        if (_v.town != _a.town) continue;
        _count += 1;
        if (_count <= 20) con_print("  " + _v.job + " (" + _v.cause + ((_v.tier == NpcTier.NOTABLE) ? ", notable" : "") + "): due in "
            + string_format(max(0, town_life_due(_v) - clock_total()) / 1440, 1, 1) + " days");
    }
    var _S = town_life_state(_a.town);
    var _mourn = 0;
    var _L = npc_town_list(_a.town);
    for (var _k = 0; _k < array_length(_L); _k++) if (!_L[_k].dead && npc_mourning(_L[_k], clock_total())) _mourn += 1;
    con_ok(string(_count) + " vacancies, pace x" + string_format(town_life_pace(_a.town), 1, 2) + "; " + string(npc_population(_a.town)) + " people of " + string(npc_pop_target(town_get(_a.town)))
        + "; morale " + string(_S.morale) + "; mourning " + string(_mourn) + (_S.surging ? "; surge" : "") + (_S.collapsing ? "; COLLAPSING" : ""));
}

// =====================================================================================
// Selftests
// =====================================================================================

/// @function selftest_register_npcprog()
function selftest_register_npcprog() {
    selftest_register("npcprog.xp_caps", npc_prog_test__xp);
    selftest_register("npcprog.power", npc_prog_test__power);
    selftest_register("npcprog.gear_budget", npc_prog_test__gear);
    selftest_register("npcprog.delays", npc_prog_test__delays);
    selftest_register("npcprog.apprentice", npc_prog_test__apprentice);
    selftest_register("npcprog.essential", npc_prog_test__essential);
    selftest_register("npcprog.save", npc_prog_test__save);
}

function npc_prog_test__xp() {
    var _n = npc_goal_test__person("knight", "fighter", 0);
    _n.level = 1;
    assert_eq(npc_prog_gain(_n, stats_xp_next(1) + 5), 1, "one level for xp_next");
    assert_true(_n.level == 2 && _n.xp == 5, "the rest is kept");
    var _cap = npc_prog_cap(_n);
    _n.level = _cap;
    _n.xp = 0;
    assert_eq(npc_prog_gain(_n, 100000), 0, "no level past the town's cap");
    assert_eq(_n.xp, 100000, "banked");
    _n.level = 10;
    var _full = npc_prog_kill_xp(_n, "wolf", 10, 1, false);
    assert_true(npc_prog_kill_xp(_n, "wolf", 10, 0.25, false) < _full, "a share pays less");
    assert_true(npc_prog_kill_xp(_n, "wolf", 1, 1, false) < _full, "weak prey pays less");
    var _r = npc_goal_test__person("ranger", "hunter", 0);
    _r.level = 10;
    assert_true(npc_prog_kill_xp(_r, "wolf", 10, 1, true) >= npc_prog_kill_xp(_r, "wolf", 10, 1, false), "rangers earn more away");
    return true;
}

function npc_prog_test__power() {
    var _n = npc_goal_test__person("knight", "fighter", 0);
    var _s = npc_goal_state(_n);
    _s.gear = 1;
    var _a = npc_power(_n);
    _n.level += 1;
    assert_true(npc_power(_n) > _a, "grows with level");
    var _b = npc_power(_n);
    _s.gear = 2;
    assert_true(npc_power(_n) > _b, "grows with gear");
    assert_true(npc_power_at(_n, 1) > npc_power_at(_n, 0.5) && npc_power_at(_n, 0.5) > npc_power_at(_n, 0.1), "grows with health");
    return true;
}

function npc_prog_test__gear() {
    var _T = town_get("halvern");
    var _treasury = _T.treasury;
    var _n = npc_goal_test__person("knight", "fighter", 0);
    var _s = npc_goal_state(_n);
    _s.gear = 1;
    var _price = npc_goal_gear_price(_n);
    _n.gold = _price;
    assert_true(!npc_prog_gear(_n), "never more than the budget share");
    _n.gold = ceil(_price / global.__npcprog.budget);
    var _had = _n.gold;
    assert_true(npc_prog_gear(_n) && _s.gear == 2, "bought");
    assert_true(_had - _n.gold <= _had * global.__npcprog.budget + 0.001, "within 60 %");
    _T.treasury = _treasury;
    return true;
}

function npc_prog_test__delays() {
    var _day = 1440;
    assert_true(town_life_delay(NpcTier.GENERIC, 3, 0) == _day && town_life_delay(NpcTier.GENERIC, 3, 1) == 3 * _day, "1-3 days at tier 3");
    assert_true(town_life_delay(NpcTier.GENERIC, 1, 0) > town_life_delay(NpcTier.GENERIC, 5, 0), "villages are slower");
    assert_true(town_life_delay(NpcTier.NOTABLE, 1, 0) == 5 * _day && town_life_delay(NpcTier.NOTABLE, 5, 1) == 10 * _day, "5-10 days for notables");
    return true;
}

function npc_prog_test__apprentice() {
    var _G = global.__npc;
    var _held = _G.towns;
    var _young = npc_goal_test__person("farmer", "laborer", 0);
    _young.level = 2;
    var _old = npc_goal_test__person("farmer", "laborer", 0);
    _old.level = 9;
    _old.npc_id = -42;
    _G.towns = { st_town: [_old, _young] };
    try {
        var _who = town_life_apprentice("st_town", "miller");
        assert_true(_who == _young, "the young one whose class wants the job");
        assert_true(town_life_apprentice("st_town", "smith") == undefined, "nobody for another trade");
    } finally {
        _G.towns = _held;
    }
    return true;
}

function npc_prog_test__essential() {
    var _L = global.__townlife;
    var _n = npc_goal_test__person("cleric", "priest", 0);
    _n.tier = NpcTier.ESSENTIAL;
    assert_true(npc_essential_locked(_n), "no flag, no death");
    assert_true(town_vacancy_open(_n, "dev") == undefined, "never replaced");
    npc_death__down(_n);
    assert_true(npc_death_downed(_n), "downed");
    npc_death__wake_hook(clock_total() + global.__npcdeath.down_min, {});
    assert_true(!npc_death_downed(_n), "and up again");
    global.__npcdeath.downed -= 1;
    return true;
}

function npc_prog_test__save() {
    var _keep = town_life_export();
    try {
        town_life_reset();
        var _n = npc_goal_test__person("farmer", "miller", 0);
        var _v = town_vacancy_open(_n, "missing");
        town_life_state("halvern").morale = 41;
        var _d = town_life_export();
        town_life_reset();
        town_life__load(json_parse(json_stringify(_d)), []);
        assert_eq(array_length(global.__townlife.queue), 1, "the vacancy survives");
        assert_true(global.__townlife.queue[0].due == _v.due && global.__townlife.queue[0].job == "miller", "same time, same job");
        assert_eq(town_morale("halvern"), 41, "morale too");
    } finally {
        town_life__load(_keep, []);
    }
    return true;
}
