// scr_raid_dev (IDE folder Debug) — Step 53 part A console and selftests. Commands: `raid <source> <town> [ratio]`, `raid list`,
// `raid resolve <id>`, `raid log`, `raid auto [on|off]`, `threat list`. Selftests `raid.*` run on pure rules; the ones that touch the
// live state (caps, save round trip) put it back with raid_export / raid_import and skip themselves while a real raid is active.

/// @function raid_dev_init()
/// @description Boot, after raid_init and crime_dev_init.
function raid_dev_init() {
    con_register("raid", "raid <source> <town> [ratio]: launch a raid now (source e.g. camp_01)",
        raid_dev__cmd_raid, [{ name: "source", type: "string" }, { name: "town", type: "string" }, { name: "ratio", type: "float", optional: true, def: 0 }]);
    con_register("raid list", "raid list: raids under way and the last results", raid_dev__cmd_list);
    con_register("raid resolve", "raid resolve <id>: end a raid at once (the table decides, whatever its ETA)", raid_dev__cmd_resolve, [{ name: "id", type: "int" }]);
    con_register("raid log", "raid log [n]: the decision log (last 50 entries)", raid_dev__cmd_log, [{ name: "n", type: "int", optional: true, def: 20 }]);
    con_register("raid auto", "raid auto [on|off]: sources launch raids themselves (the director does now)", raid_dev__cmd_auto, [{ name: "state", type: "string", optional: true, def: "" }]);
    con_register("raid now", "raid now <id>: the raiders reach the gate at once", raid_dev__cmd_now, [{ name: "id", type: "int" }]);
    con_register("raid evac", "raid evac [town]: non-combat residents at a shelter or home in an alarm", raid_dev__cmd_evac, [{ name: "town", type: "string", optional: true, def: "" }]);
    con_register("director", "director: tension, running events, pacing, cooldowns", raid_dev__cmd_director);
    con_register("director fire", "director fire <event> [target]: start an event now (see: director)",
        raid_dev__cmd_dfire, [{ name: "event", type: "string" }, { name: "target", type: "string", optional: true, def: "" }]);
    con_register("director log", "director log [n]: the director's decisions with their reasons (last 50)", raid_dev__cmd_dlog, [{ name: "n", type: "int", optional: true, def: 20 }]);
    con_register("threat list", "threat list [type]: threat sources with power, pressure, cooldown", raid_dev__cmd_threats, [{ name: "type", type: "string", optional: true, def: "" }]);
}

/// A source id from what the owner typed: the id itself, `src_<text>` or the POI id (camp_01, nest_07).
function raid_dev__source(_text) {
    if (raid_source(_text) != undefined) return _text;
    if (raid_source("src_" + _text) != undefined) return "src_" + _text;
    return "";
}

function raid_dev__cmd_raid(_a) {
    var _src = raid_dev__source(_a.source);
    if (_src == "") { con_error("no threat source '" + _a.source + "'. `threat list` shows them"); return; }
    if (town_get(_a.town) == undefined) { con_error("no town '" + _a.town + "'"); return; }
    var _opts = { force: true, reason: "console" };
    if (_a.ratio > 0) _opts.ratio = _a.ratio;
    var _r = raid_start(_src, _a.town, _opts);
    if (!_r.ok) { con_error(_r.why); return; }
    var _R = _r.raid;
    con_ok("raid #" + string(_R.id) + ": " + raid_source_name(_src) + " -> " + _a.town + ", " + string(_R.n0) + " raiders, power " + string(round(_R.power))
        + " vs defence " + string(round(_R.defence)) + " (r " + string_format(_R.r, 1, 2) + "), arrives in " + string(_R.eta - clock_total()) + " min; warning in "
        + string(_R.warn_at - clock_total()) + " min. `time warp " + string(_R.eta - clock_total() + 40) + "` skips to the result");
}

function raid_dev__phase_name(_p) { return (_p == RaidPhase.APPROACH) ? "marching" : ((_p == RaidPhase.SIEGE) ? "at the gate" : "done"); }

function raid_dev__cmd_list(_a) {
    var _G = global.__threats;
    var _now = clock_total();
    for (var _i = 0; _i < array_length(_G.raids); _i++) {
        var _R = _G.raids[_i];
        con_print("#" + string(_R.id) + " " + raid_source_name(_R.src) + " -> " + _R.town + ": " + raid_dev__phase_name(_R.phase) + ", " + string(_R.n) + "/" + string(_R.n0)
            + " raiders, r " + string_format(_R.r, 1, 2) + ", eta " + string(max(0, _R.eta - _now)) + " min" + (_R.warned ? ", sighted" : "") + (_R.alarmed ? ", alarm" : ""));
    }
    con_ok(string(array_length(_G.raids)) + " raids under way (stats: " + string(_G.stats.launched) + " launched, " + string(_G.stats.resolved) + " resolved)");
    var _from = max(0, array_length(_G.hist) - 5);
    for (var _h = _from; _h < array_length(_G.hist); _h++) {
        var _x = _G.hist[_h];
        con_print("  done #" + string(_x.id) + " " + _x.town + ": " + _x.outcome + " (r " + string_format(_x.r, 1, 2) + "), dead " + string(_x.def_dead) + " + " + string(_x.civ_dead)
            + ", plots " + string(_x.plots) + ", loot " + string(_x.loot));
    }
}

function raid_dev__cmd_resolve(_a) {
    var _R = raid_get(_a.id);
    if (_R == undefined) { con_error("no active raid #" + string(_a.id)); return; }
    var _x = raid_resolve(_a.id);
    con_ok("#" + string(_a.id) + " " + _x.town + ": " + _x.outcome + " (r " + string_format(_x.r, 1, 2) + "): raiders -" + string(_x.raiders_lost) + ", defenders -" + string(_x.def_dead)
        + (_x.def_downed > 0 ? " (+" + string(_x.def_downed) + " downed)" : "") + ", civilians -" + string(_x.civ_dead) + ", buildings hit " + string(_x.plots) + " (burnt " + string(_x.burnt)
        + ", ruined " + string(_x.ruined) + "), loot " + string(_x.loot) + " crowns");
}

function raid_dev__cmd_log(_a) {
    var _L = global.__threats.log;
    var _from = max(0, array_length(_L) - max(1, _a.n));
    for (var _i = _from; _i < array_length(_L); _i++) con_print(clock_format(_L[_i].at) + "  " + _L[_i].text);
    con_ok(string(array_length(_L)) + " entries (ring of " + string(global.__threats.log_cap) + ")");
}

function raid_dev__cmd_auto(_a) {
    var _G = global.__threats;
    if (_a.state == "on") _G.bal.auto = true;
    else if (_a.state == "off") _G.bal.auto = false;
    con_ok("raid auto " + ((_G.bal[$ "auto"] ?? true) ? "on" : "off") + "; World Aggression x" + string(data_rules_aggression_mult()));
}

function raid_dev__cmd_now(_a) {
    var _R = raid_get(_a.id);
    if (_R == undefined) { con_error("no active raid #" + string(_a.id)); return; }
    if (_R.phase != RaidPhase.APPROACH) { con_error("that raid is already at the gate"); return; }
    raid__siege_begin(_R, clock_total());
    con_ok("raid #" + string(_a.id) + " is at the gate of " + _R.town + "; walk within 70 tiles to see it");
}

function raid_dev__cmd_evac(_a) {
    var _ids = (_a.town != "") ? [_a.town] : variable_struct_get_names(global.__threats.evac);
    if (array_length(_ids) == 0) { con_ok("no town is evacuating"); return; }
    for (var _i = 0; _i < array_length(_ids); _i++) {
        if (town_get(_ids[_i]) == undefined) { con_error("no town '" + _ids[_i] + "'"); continue; }
        var _s = raid_evac_stat(_ids[_i]);
        var _E = global.__threats.evac[$ _ids[_i]];
        con_print(_ids[_i] + ": " + string(_s.safe) + " of " + string(_s.non) + " non-combat residents safe (" + string(_s.shelter) + " at a shelter plot, capacity " + string(_s.cap) + ")"
            + ((_E == undefined) ? ", no alarm" : (_E.alarm ? ", alarm on" : ", returning")));
    }
    con_ok("done");
}

function raid_dev__cmd_director(_a) {
    var _D = global.__threats.dir;
    var _day = clock_day_index();
    con_print("tension " + string(round(_D.tension)) + " / " + string(_D.cap) + " (fires at " + string(_D.thr) + "), " + string(_D.fired) + " events so far, " + string(_D.skipped) + " days with nothing possible; last major event day "
        + string(_D.last_major) + ", today " + string(_day) + (_D.on ? "" : " (director off)"));
    for (var _i = 0; _i < array_length(_D.rows); _i++) {
        var _r = _D.rows[_i];
        var _c = _D.cd[$ _r.id];
        con_print("  " + _r.id + ": cost " + string(_r.cost) + ", weight " + string(_r.weight) + ", cooldown " + string(_r.cooldown_days) + " d" + ((_c == undefined) ? "" : " (last " + string(_c) + ")") + ", fired " + string(_D.by_event[$ _r.id] ?? 0));
    }
    for (var _k = 0; _k < array_length(_D.active); _k++) con_print("  running: " + _D.active[_k].ev + " " + _D.active[_k].target + " until " + clock_format(_D.active[_k].ends));
    con_ok(string(array_length(_D.active)) + " events running, " + string(array_length(global.__threats.raids)) + " raids");
}

function raid_dev__cmd_dfire(_a) {
    var _why = raid_director_fire(_a.event, _a.target);
    if (_why != "") con_error(_why); else con_ok("started " + _a.event);
}

function raid_dev__cmd_dlog(_a) {
    var _L = global.__threats.dir.dlog;
    for (var _i = max(0, array_length(_L) - max(1, _a.n)); _i < array_length(_L); _i++) con_print("day " + string(_L[_i].day) + "  " + _L[_i].text);
    con_ok(string(array_length(_L)) + " entries (ring of 50)");
}

function raid_dev__cmd_threats(_a) {
    var _G = global.__threats;
    var _day = clock_day_index();
    var _n = 0;
    for (var _i = 0; _i < array_length(_G.src_ids); _i++) {
        var _S = _G.src[$ _G.src_ids[_i]];
        if (_a.type != "" && _S.type != _a.type) continue;
        var _why = raid_source_ready(_S, _day);
        con_print(_S.id + "  " + _S.type + "  lv " + string(_S.level) + "  power " + string(round(_S.power)) + "/" + string(round(_S.power0))
            + (_S.type == "monster_pressure" ? "  pressure " + string(round(_S.pressure)) : "") + "  stash " + string(round(_S.stash)) + "  raids " + string(_S.raids)
            + "  " + ((_why == "") ? "ready" : _why) + "  (" + _S.row.region + " " + string(_S.x) + "," + string(_S.y) + ")");
        _n += 1;
    }
    con_ok(string(_n) + " sources");
}

// =====================================================================================
// Selftests
// =====================================================================================

/// @function selftest_register_raid()
function selftest_register_raid() {
    selftest_register("raid.data", raid_test__data);
    selftest_register("raid.table_bands", raid_test__bands);
    selftest_register("raid.defence", raid_test__defence);
    selftest_register("raid.score", raid_test__score);
    selftest_register("raid.composition", raid_test__comp);
    selftest_register("raid.ratio_times", raid_test__times);
    selftest_register("raid.ready", raid_test__ready);
    selftest_register("raid.caps", raid_test__caps);
    selftest_register("raid.save_roundtrip", raid_test__save);
    selftest_register("raid.events_data", raid_test__events);
    selftest_register("raid.director_rules", raid_test__dir_rules);
    selftest_register("raid.director_pace", raid_test__dir_pace);
    selftest_register("raid.observed_ratio", raid_test__observed);
    selftest_register("raid.evac_roles", raid_test__evac);
    selftest_register("raid.detail_tally", raid_test__tally);
    selftest_register("raid.markers", raid_test__markers);
    selftest_register("raid.director_save", raid_test__dir_save);
}

/// True while the live game has a raid under way: the tests that borrow the state then do nothing.
function raid_test__busy() { return array_length(global.__threats.raids) > 0; }

function raid_test__data() {
    var _G = global.__threats;
    assert_true(array_length(_G.src_ids) >= 30, "threats.json: enough sources (" + string(array_length(_G.src_ids)) + ")");
    var _types = { bandits: 0, monster_pressure: 0, undead_plague: 0, rival_adventurers: 0 };
    for (var _i = 0; _i < array_length(_G.src_ids); _i++) {
        var _S = _G.src[$ _G.src_ids[_i]];
        assert_true(variable_struct_exists(_types, _S.type), _S.id + ": known type " + _S.type);
        if (variable_struct_exists(_types, _S.type)) _types[$ _S.type] += 1;
        assert_true(_G.tpl[$ _S.row.template] != undefined, _S.id + ": template exists");
        assert_true(_S.power0 > 0 && _S.row.members >= 2, _S.id + ": positive power and members");
        assert_true(_S.row.level_lo <= _S.row.level_hi && _S.row.aggression >= 0 && _S.row.aggression <= 1, _S.id + ": level band and aggression");
        assert_true(_S.row.x >= 0 && _S.row.y >= 0 && _S.row.x < WORLD_TILES && _S.row.y < WORLD_TILES, _S.id + ": inside the world");
    }
    assert_true(_types.bandits > 0 && _types.undead_plague > 0 && _types.monster_pressure > 0 && _types.rival_adventurers > 0, "all four source types exist");
    for (var _t = 0; _t < array_length(_G.tpl_list); _t++) {
        var _tp = _G.tpl_list[_t];
        var _w = 0;
        for (var _r = 0; _r < array_length(_tp.roles); _r++) {
            _w += _tp.roles[_r].w;
            assert_true(actor_def(_tp.roles[_r].species) != undefined, _tp.id + "/" + _tp.roles[_r].id + ": species '" + _tp.roles[_r].species + "' exists (never invented)");
        }
        assert_eq(_w, 100, _tp.id + ": role weights add up to 100");
    }
    assert_eq(array_length(_G.table), 4, "outcome table has four rows");
    return true;
}

/// For r = 0.3, 0.7, 1.1, 1.6 and 1,000 seeded raids each: the right row and every drawn value inside its band.
function raid_test__bands() {
    var _G = global.__threats;
    var _rs = [0.3, 0.7, 1.1, 1.6];
    var _ids = ["repelled", "narrow", "contested", "sacked"];
    for (var _k = 0; _k < 4; _k++) {
        var _w = _G.table[_k];
        var _min_r = 9, _max_r = -1;
        for (var _n = 1; _n <= 1000; _n++) {
            var _o = raid_outcome_draw(_n * 7 + _k, _rs[_k]);
            if (_o.id != _ids[_k]) { assert_fail("r " + string(_rs[_k]) + " gave " + _o.id); return true; }
            var _ok = _o.raiders_lost >= _w.raiders_lost[0] && _o.raiders_lost <= _w.raiders_lost[1]
                && _o.defenders_lost >= _w.defenders_lost[0] && _o.defenders_lost <= _w.defenders_lost[1]
                && _o.plots >= _w.plots[0] && _o.plots <= _w.plots[1] && _o.burnt >= _w.burnt[0] && _o.burnt <= min(_w.burnt[1], _o.plots)
                && _o.civilians >= _w.civilians[0] && _o.civilians <= _w.civilians[1] && _o.loot >= _w.loot[0] && _o.loot <= _w.loot[1]
                && _o.severity >= _w.severity[0] && _o.severity <= _w.severity[1] && _o.plots == floor(_o.plots) && _o.burnt == floor(_o.burnt);
            if (!_ok) { assert_fail(_ids[_k] + " draw " + string(_n) + " outside its band"); return true; }
            _min_r = min(_min_r, _o.raiders_lost); _max_r = max(_max_r, _o.raiders_lost);
        }
        assert_true(_max_r - _min_r > 0.5 * (_w.raiders_lost[1] - _w.raiders_lost[0]), _ids[_k] + ": the draws spread over the band");
    }
    var _a = raid_outcome_draw(77, 1.1), _b = raid_outcome_draw(77, 1.1);
    assert_true(_a.raiders_lost == _b.raiders_lost && _a.plots == _b.plots && _a.loot == _b.loot, "the same raid id draws the same values");
    assert_eq(raid_outcome_row(0.49), 0, "r 0.49 is repelled");
    assert_eq(raid_outcome_row(0.5), 1, "r 0.5 is narrow");
    assert_eq(raid_outcome_row(0.9), 2, "r 0.9 is contested");
    assert_eq(raid_outcome_row(1.31), 3, "r 1.31 is sacked");
    return true;
}

function raid_test__defence() {
    assert_near(raid_defence_calc(100, 40, "none", false, 0), 120, 0.0001, "no walls: guards + half the adventurers");
    assert_near(raid_defence_calc(100, 40, "palisade", false, 0), 156, 0.0001, "palisade x1.3");
    assert_near(raid_defence_calc(100, 40, "stone", true, 0), 120 * 1.6 * 1.1, 0.0001, "stone x1.6 with closed gates x1.1");
    assert_near(raid_defence_calc(100, 40, "stone", true, 4), 120 * 1.6 * 1.1 * 1.2, 0.0001, "four towers +20 %");
    assert_near(raid_defence_calc(100, 40, "stone", true, 9), 120 * 1.6 * 1.1 * 1.2, 0.0001, "towers are capped at +20 %");
    assert_near(raid_defence_calc(100, 40, "none", false, 2), 120 * 1.1, 0.0001, "two towers +10 %");
    assert_near(raid_defence_calc(0, 0, "stone", true, 4), global.__threats.d_min, 0.0001, "an empty town still has the minimum defence");
    return true;
}

function raid_test__score() {
    assert_near(raid_target_score(1, 1, 1, 0), 1, 0.0001, "weights add up to 1");
    assert_near(raid_target_score(0.5, 0.5, 0.5, 0), 0.5, 0.0001, "half of everything is 0.5");
    assert_near(raid_target_score(0.5, 0.5, 0.5, 0.5), 0, 0.0001, "retaliation takes 0.5");
    assert_true(raid_target_score(0.9, 0.5, 0.5, 0) > raid_target_score(0.1, 0.5, 0.5, 0), "wealth raises the score");
    assert_true(raid_target_score(0.5, 0.9, 0.5, 0) > raid_target_score(0.5, 0.1, 0.5, 0), "proximity raises the score");
    assert_true(raid_target_score(0.5, 0.5, 0.9, 0) > raid_target_score(0.5, 0.5, 0.1, 0), "weakness raises the score");
    return true;
}

function raid_test__comp() {
    var _G = global.__threats;
    for (var _n = 1; _n <= 60; _n++) {
        var _c = raid_comp_counts([60, 20, 10, 10], _n, _n * 13);
        var _sum = 0;
        for (var _i = 0; _i < 4; _i++) _sum += _c[_i];
        if (_sum != _n) { assert_fail("counts for n " + string(_n) + " add up to " + string(_sum)); return true; }
    }
    var _c100 = raid_comp_counts([60, 20, 10, 10], 100, 5);
    assert_true(_c100[0] == 60 && _c100[1] == 20 && _c100[2] == 10 && _c100[3] == 10, "100 raiders split 60 / 20 / 10 / 10");
    var _a = raid_comp_counts([50, 30, 15, 5], 13, 99), _b = raid_comp_counts([50, 30, 15, 5], 13, 99);
    assert_true(_a[0] == _b[0] && _a[1] == _b[1] && _a[2] == _b[2] && _a[3] == _b[3], "same seed, same split");
    var _tpl = _G.tpl[$ "bandit_raid"];
    var _x = raid_comp(_tpl, 9, 1000, 1234);
    assert_true(_x.n >= 2 && _x.power > 0, "a raid has raiders");
    var _lead = false, _tot = 0;
    for (var _k = 0; _k < array_length(_x.comp); _k++) { _tot += _x.comp[_k].n; if (_x.comp[_k].leader) _lead = true; assert_true(actor_def(_x.comp[_k].def) != undefined, "raider species " + _x.comp[_k].def + " exists"); }
    assert_eq(_tot, _x.n, "the roles add up to the raid size");
    if (_x.n >= 5) assert_true(_lead, "a raid of 5 or more has its leader");
    var _unit = raid_unit_avg(_tpl, 9);
    assert_true(abs(_x.power - 1000) <= _unit * 1.5, "the raid is about the wanted strength (" + string(round(_x.power)) + " for 1000)");
    var _y = raid_comp(_tpl, 9, 1000, 1234);
    assert_true(_y.n == _x.n && abs(_y.power - _x.power) < 0.0001, "the same seed gives the same raid");
    var _big = raid_comp(_G.tpl[$ "undead_horde"], 30, 5000, 1);
    var _has_knight = false;
    for (var _m = 0; _m < array_length(_big.comp); _m++) if (_big.comp[_m].role == "knight") _has_knight = true;
    assert_true(_has_knight, "a level 30 horde fields bone knights");
    var _small = raid_comp(_G.tpl[$ "undead_horde"], 5, 500, 1);
    for (var _s = 0; _s < array_length(_small.comp); _s++) assert_true(_small.comp[_s].role != "knight" && _small.comp[_s].role != "warrior", "a level 5 horde has no warriors or knights");
    return true;
}

function raid_test__times() {
    var _G = global.__threats;
    assert_near(raid_ratio_for(0, 0.5), _G.ratio[0], 0.0001, "aggression 0 is the lowest ratio");
    assert_near(raid_ratio_for(1, 0.5), _G.ratio[1], 0.0001, "aggression 1 is the highest ratio");
    for (var _a = 0; _a <= 10; _a++) for (var _h = 0; _h <= 10; _h++) {
        var _r = raid_ratio_for(_a / 10, _h / 10);
        if (_r < _G.ratio[0] - 0.0001 || _r > _G.ratio[1] + 0.0001) { assert_fail("ratio " + string(_r) + " outside its range"); return true; }
    }
    assert_true(raid_ratio_for(0.8, 0.5) > raid_ratio_for(0.3, 0.5), "more aggression, bigger raid");
    assert_eq(raid_march_minutes(0), 30, "a raid takes at least 30 minutes");
    assert_eq(raid_march_minutes(_G.march * TILE), 60, "one hour of marching");
    assert_eq(raid_march_minutes(_G.march * 10 * TILE), 600, "ten hours of marching");
    for (var _n = 1; _n <= 200; _n++) {
        var _t = raid_times(1000, 1000 + 1500, rng_hash(_n, 1, 2));
        var _lead = 1500 - (_t.warn_at - 1000);
        if (_lead < _G.scout[0] * 60 - 1 || _lead > _G.scout[1] * 60 + 1) { assert_fail("scouts sight the raid " + string(_lead) + " min before: outside 6-12 h"); return true; }
        if (_t.alarm_at < _t.warn_at || _t.alarm_at > 2500) { assert_fail("the alarm comes after the warning and before the arrival"); return true; }
    }
    var _short = raid_times(1000, 1100, 5);
    assert_eq(_short.warn_at, 1000, "a short march is sighted at once");
    var _alarm = raid_times(1000, 5000, 5);
    assert_eq(5000 - _alarm.alarm_at, max(round(_G.sight / _G.march * 60), _G.alarm_min), "the alarm rings an hour before the arrival (or when the raiders are 24 tiles away)");
    return true;
}

function raid_test__ready() {
    var _G = global.__threats;
    var _id = _G.src_ids[0];
    var _S = util_struct_copy(_G.src[$ _id]);
    var _day = 100;
    _S.active = -1; _S.cool_until = -1; _S.power = _S.power0;
    var _se = _S.row.seasons;
    if (array_length(_se) == 0 && _S.type != "monster_pressure") assert_eq(raid_source_ready(_S, _day), "", "a rested source is ready");
    _S.active = 4;
    assert_eq(raid_source_ready(_S, _day), "already raiding", "a marching source cannot start another raid");
    _S.active = -1; _S.cool_until = _day + 3;
    assert_eq(raid_source_ready(_S, _day), "cooling down", "a source waits out its cooldown");
    _S.cool_until = -1; _S.power = 1;
    assert_true(raid_source_ready(_S, _day) != "", "a source with almost no raiders left does not launch");
    var _mp = "";
    for (var _i = 0; _i < array_length(_G.src_ids); _i++) if (_G.src[$ _G.src_ids[_i]].type == "monster_pressure") { _mp = _G.src_ids[_i]; break; }
    if (_mp != "") {
        var _M = util_struct_copy(_G.src[$ _mp]);
        _M.active = -1; _M.cool_until = -1; _M.power = _M.power0; _M.pressure = _G.p_min - 1;
        assert_eq(raid_source_ready(_M, _day), "pressure too low", "monster pressure under the threshold waits");
        _M.pressure = _G.p_min;
        assert_eq(raid_source_ready(_M, _day), "", "pressure at the threshold is ready");
    }
    return true;
}

function raid_test__caps() {
    if (raid_test__busy()) return true;
    var _G = global.__threats;
    var _ids = town_ids();
    if (array_length(_ids) < 2) return true;
    var _keep = raid_export();
    var _town = _ids[0];
    var _day = 1000;
    _G.epoch = _day - 10;
    _G.town_days = {};
    var _tc = town_get(_town);
    assert_true(_tc != undefined, "a town exists");
    _G.epoch = _day - 2;
    assert_true(string_pos("too early", raid_caps_check(_town, _day)) == 1, "no raid before day 5");
    _G.epoch = _day - 4;
    var _free = raid_caps_check(_town, _day);
    assert_true(_free == "" || string_pos("hero is within", _free) > 0, "day 5 is allowed (" + _free + ")");
    _G.epoch = _day - 20;
    _G.town_days = {};
    _G.town_days[$ _town] = [_day - 19];
    assert_eq(raid_recent_count(_town, _day), 1, "a raid 19 days ago counts");
    var _r = raid_caps_check(_town, _day);
    if (data_rules_aggression_mult() < 1.5) assert_true(string_pos("raided in the last", _r) == 1, "one raid per town in 20 days");
    _G.town_days[$ _town] = [_day - 20];
    assert_eq(raid_recent_count(_town, _day), 0, "a raid 20 days ago no longer counts");
    _G.town_days = {};
    for (var _i = 0; _i < _G.c_active; _i++) array_push(_G.raids, { id: 900 + _i, town: _ids[min(_i + 1, array_length(_ids) - 1)] });
    assert_true(string_pos("too many", raid_caps_check(_town, _day)) == 1, "at most 3 raids at once");
    _G.raids = [];
    array_push(_G.raids, { id: 950, town: _ids[array_length(_ids) - 1] });
    var _same = (chron_region_of(town_get(_ids[array_length(_ids) - 1])) == chron_region_of(_tc));
    if (_same && _ids[array_length(_ids) - 1] != _town) assert_true(string_pos("region", raid_caps_check(_town, _day)) > 0, "one raid per region");
    _G.raids = [];
    raid_import(_keep);
    return true;
}

function raid_test__save() {
    if (raid_test__busy()) return true;
    var _G = global.__threats;
    var _keep = raid_export();
    var _S = _G.src[$ _G.src_ids[0]];
    _S.power = _S.power0 * 0.5; _S.stash = 321; _S.cool_until = 77; _S.raids = 3; _S.lost = 5;
    _G.epoch = 12; _G.last_launch = 40; _G.next_id = 9;
    _G.town_days[$ "test_town"] = [3, 9];
    array_push(_G.burnt, { town: "test_town", plot: "p1", day: 11 });
    var _h1 = raid_hash();
    var _d = raid_export();
    raid_import(_d);
    assert_eq(raid_hash(), _h1, "the hash survives export and import");
    var _S2 = _G.src[$ _G.src_ids[0]];
    assert_near(_S2.power, _S2.power0 * 0.5, 0.0001, "source power survives");
    assert_eq(_S2.stash, 321, "stash survives");
    assert_eq(_S2.cool_until, 77, "cooldown survives");
    assert_eq(_G.epoch, 12, "epoch survives");
    assert_eq(_G.next_id, 9, "next raid id survives");
    assert_eq(array_length(_G.burnt), 1, "burnt plots survive");
    assert_eq(array_length(_G.town_days[$ "test_town"]), 2, "town raid days survive");
    raid_import(undefined);
    assert_eq(_G.epoch, -1, "a new game starts without an epoch");
    assert_near(_G.src[$ _G.src_ids[0]].power, _G.src[$ _G.src_ids[0]].power0, 0.0001, "a new game gives every source its full strength");
    raid_import(_keep);
    return true;
}

// ----- Part B selftests ---------------------------------------------------------------------------------------------

function raid_test__events() {
    var _D = global.__threats.dir;
    assert_eq(array_length(_D.rows), 8, "eight director events");
    var _want = { raid: [20, 40], bandit_ambush: [10, 15], plague: [30, 35], blood_moon: [28, 25], migration: [15, 10], festival: [28, 5], market_fair: [28, 5], caravan_arrival: [7, 5] };
    var _ids = variable_struct_get_names(_want);
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _r = _D.by[$ _ids[_i]];
        assert_true(_r != undefined, _ids[_i] + ": exists");
        if (_r == undefined) continue;
        assert_eq(_r.cooldown_days, _want[$ _ids[_i]][0], _ids[_i] + ": cooldown days");
        assert_eq(_r.cost, _want[$ _ids[_i]][1], _ids[_i] + ": tension cost");
        assert_true(_D.handlers[$ _r.effect] != undefined, _ids[_i] + ": handler '" + _r.effect + "' is registered");
        assert_true(data_text_has(_r.name_key), _ids[_i] + ": text key");
    }
    assert_eq(_D.rise, 6, "tension rises 6 a day");
    assert_eq(_D.thr, 60, "fires at 60");
    return true;
}

/// Runs a test body with the director state saved and put back.
function raid_test__dir_keep() { return raid_director_export(); }

function raid_test__dir_rules() {
    var _G = global.__threats;
    var _D = _G.dir;
    var _keep = raid_test__dir_keep();
    var _row = _D.by[$ "raid"];
    var _fest = _D.by[$ "festival"];
    _D.cd = {}; _D.last_major = -999; _D.region_major = {};
    assert_true(raid_dir_cool_ok(_row, "t1<s1", 100), "no cooldown yet");
    _D.cd[$ raid_dir_key(_row, "t1<s1")] = 90;
    assert_true(!raid_dir_cool_ok(_row, "t1<s2", 100), "a raid cooldown is per town (another source, same town: still cooling)");
    assert_true(raid_dir_cool_ok(_row, "t2<s1", 100), "another town is free");
    assert_true(raid_dir_cool_ok(_row, "t1<s1", 110), "20 days later it is free again");
    _D.last_major = 99;
    assert_true(!raid_dir_gap_ok(_row, "r", 100), "a major event needs 2 days");
    assert_true(raid_dir_gap_ok(_row, "r", 101), "2 days later");
    assert_true(raid_dir_gap_ok(_fest, "r", 100), "a minor event ignores the gap");
    _D.last_major = -999; _D.region_major[$ "r"] = 95;
    assert_true(!raid_dir_gap_ok(_row, "r", 100), "6 days per region");
    assert_true(raid_dir_gap_ok(_row, "other", 100), "another region is free");
    assert_true(raid_dir_gap_ok(_row, "r", 101), "6 days later");
    raid_director_import(_keep);
    return true;
}

/// 100 days of the real tension rules with stand-in events (nothing in the world changes): about 30 events, a third of them the costly one.
function raid_test__dir_pace() {
    if (raid_test__busy() || data_rules_aggression_mult() <= 0) return true;
    var _G = global.__threats;
    var _D = _G.dir;
    var _keep = raid_director_export();
    var _rows = _D.rows, _hand = _D.handlers, _on = _D.on, _ep = _G.epoch;
    var _fake = function(_id, _cost, _major) { return { id: _id, name_key: "raid.event.name.raid", target: "world", scope: "event", weight: 1, cooldown_days: 1, cost: _cost, major: _major, effect: "t_" + _id,
        marker: "raid", days: 0, alert: false, elig: { seasons: [], no_weather: [], min_tier: 1, max_tier: 5 } }; };
    _D.rows = [_fake("a", 40, true), _fake("b", 15, false), _fake("c", 5, false)];
    _D.by = { a: _D.rows[0], b: _D.rows[1], c: _D.rows[2] };
    _D.handlers = {};
    for (var _k = 0; _k < 3; _k++) _D.handlers[$ "t_" + _D.rows[_k].id] = { pick: function(_r, _d) { return "x"; }, apply: function(_r, _t, _d) { return { ok: true, text: "", days: 0 }; } };
    _D.on = true; _G.epoch = 0;
    raid_director_reset();
    for (var _day = 1; _day <= 100; _day++) raid_director_day(_day * RAID_DAY);
    var _n = _D.fired, _a = _D.by_event[$ "a"] ?? 0;
    _D.rows = _rows; _D.handlers = _hand; _D.on = _on; _G.epoch = _ep;
    _D.by = {};
    for (var _i = 0; _i < array_length(_rows); _i++) _D.by[$ _rows[_i].id] = _rows[_i];
    raid_director_import(_keep);
    assert_true(_n >= 20 && _n <= 40, "about 30 events in 100 days (" + string(_n) + ")");
    assert_true(_a >= 0.2 * _n && _a <= 0.5 * _n, "the costly event is about a third (" + string(_a) + " of " + string(_n) + ")");
    return true;
}

function raid_test__observed() {
    assert_near(raid_observed_ratio(1.2, 10, 0, 0, 5), 0.2, 0.0001, "raiders wiped out: the floor, repelled");
    assert_eq(raid_outcome_row(raid_observed_ratio(1.2, 10, 0, 0, 5)), 0, "wiped out is repelled");
    assert_near(raid_observed_ratio(1.2, 10, 10, 5, 5), 2.5, 0.0001, "every defender down, raiders intact: the ceiling");
    assert_eq(raid_outcome_row(raid_observed_ratio(1.2, 10, 10, 5, 5)), 3, "that is sacked");
    assert_near(raid_observed_ratio(1, 10, 5, 3, 10), 1 * 0.5 / 0.7, 0.0001, "half the raiders and 3 of 10 defenders gone");
    assert_near(raid_observed_ratio(1, 10, 10, 0, 10), 1, 0.0001, "nothing lost keeps r");
    return true;
}

function raid_test__evac() {
    var _G = global.__threats;
    var _was = _G.evac[$ "zz_test"];
    _G.evac[$ "zz_test"] = { alarm: true, ends: -1, shel: { "11": true }, cap: 1, non: 2 };
    var _guard = { town: "zz_test", job: "guard", cls: "knight", npc_id: 10 };
    var _knight = { town: "zz_test", job: "farmer", cls: "knight", npc_id: 12 };
    var _a = { town: "zz_test", job: "farmer", cls: "farmer", npc_id: 11 };
    var _b = { town: "zz_test", job: "farmer", cls: "farmer", npc_id: 13 };
    var _elsewhere = { town: "zz_other", job: "farmer", cls: "farmer", npc_id: 14 };
    assert_eq(raid_evac_activity(_guard), "patrol", "guards patrol their posts while the alarm rings");
    assert_eq(raid_evac_activity(_knight), "", "adventurer-class people are driven by their goals (protect_town)");
    assert_eq(raid_evac_activity(_a), "evacuate", "a farmer in the shelter list goes to a shelter plot");
    assert_eq(raid_evac_activity(_b), "shelter", "one over the capacity goes home");
    assert_eq(raid_evac_activity(_elsewhere), "", "another town is not affected");
    _G.evac[$ "zz_test"].alarm = false; _G.evac[$ "zz_test"].ends = clock_total() + 10;
    assert_eq(raid_evac_activity(_guard), "", "after the all-clear the guards go back to their schedule");
    assert_eq(raid_evac_activity(_a), "evacuate", "and the others stay put for the 10 minutes");
    raid__evac_expire(clock_total() + 11);
    assert_eq(raid_evac_activity(_a), "", "10 minutes after the all-clear they return");
    if (_was != undefined) _G.evac[$ "zz_test"] = _was;
    global.__threats.kick = [];
    global.__threats.kick_i = 0;
    return true;
}

/// Bodies and tallies: a raider's death lowers the role and the raid, the hero's kill is credited, going abstract keeps the counts.
function raid_test__tally() {
    if (raid_test__busy()) return true;
    var _G = global.__threats;
    var _R = { id: 9001, src: "none", town: "zz_test", phase: RaidPhase.SIEGE, n0: 10, n: 10, dn: 4, comp: [{ role: "thug", def: "bandit_thug", lv: 5, n: 7, pw: 40, leader: false }, { role: "leader", def: "bandit_cutthroat", lv: 7, n: 3, pw: 60, leader: true }],
        gate: [0, 0], from: [0, 0], banner: -5, warned: true, alarmed: true, eta: 0, siege_end: 0, power: 500, r: 1 };
    raid__detail_defaults(_R);
    _R.detail = true;
    _R.pend = [0, 0]; _R.bodies = [];
    array_push(_G.raids, _R);
    _G.bodymap[$ "5001"] = { rid: 9001, ci: 0 };
    _G.bodymap[$ "5002"] = { rid: 9001, ci: 1 };
    raid__on_body_died({ aid: 5001 });
    assert_eq(_R.n, 9, "one raider fewer in the raid");
    assert_eq(_R.comp[0].n, 6, "and in its role");
    assert_true(_G.bodymap[$ "5001"] == undefined && _G.bodydead[$ "5001"] != undefined, "the body moves to the recently dead");
    raid__on_body_killed({ victim_id: 5001, credit: { kind: "player" } });
    assert_eq(_R.hk, 1, "the hero's kill is credited (the order of the two events does not matter)");
    raid__on_body_killed({ victim_id: 5002, credit: { kind: "minion" } });
    assert_eq(_R.hk, 2, "a minion's kill counts too");
    raid__on_body_killed({ victim_id: 5002, credit: { kind: "npc" } });
    assert_eq(_R.hk, 2, "a guard's kill is not the hero's");
    raid__on_body_died({ aid: 5002 });
    assert_eq(_R.comp[1].n, 2, "the leader role lost one");
    var _leader = 0;
    for (var _c = 0; _c < array_length(_R.comp); _c++) if (_R.comp[_c].leader) _leader += _R.comp[_c].n;
    assert_eq(_leader, 2, "leaders alive");
    raid__on_body_died({ aid: 424242 });
    assert_eq(_R.n, 8, "a stranger's death changes nothing");
    var _n_before = _R.n, _c0 = _R.comp[0].n;
    raid_detail_end(_R, "hero left");
    assert_true(!_R.detail && _R.n == _n_before && _R.comp[0].n == _c0, "going abstract keeps the counts exact");
    variable_struct_remove(_G.bodydead, "5001"); variable_struct_remove(_G.bodydead, "5002");
    var _ix = array_get_index(_G.raids, _R);
    if (_ix >= 0) array_delete(_G.raids, _ix, 1);
    return true;
}

function raid_test__markers() {
    var _G = global.__threats;
    var _D = _G.dir;
    assert_eq(array_length(raid_markers("test_interior")), 0, "no markers inside a building");
    var _keep = raid_director_export();
    array_push(_D.active, { uid: 99, ev: "plague", target: "x", t0: 0, ends: clock_total() + 100, x: 10, y: 20, text: "Sickness spreads", marker: "plague", flag: "", town: "" });
    array_push(_D.active, { uid: 100, ev: "festival", target: "x", t0: 0, ends: clock_total() - 5, x: 30, y: 40, text: "Old", marker: "festival", flag: "", town: "" });
    var _m = raid_markers(WMAPS_OVERWORLD);
    var _found = 0;
    for (var _i = 0; _i < array_length(_m); _i++) {
        assert_eq(_m[_i].kind, "event", "marker kind");
        if (_m[_i].label == "Sickness spreads") { _found += 1; assert_eq(_m[_i].x, 10, "pin x"); }
        assert_true(_m[_i].label != "Old", "an expired event has no pin");
    }
    assert_eq(_found, 1, "the running event has one pin");
    raid_director_import(_keep);
    return true;
}

function raid_test__dir_save() {
    if (raid_test__busy()) return true;
    var _G = global.__threats;
    var _D = _G.dir;
    var _keep = raid_export();
    _D.tension = 77; _D.fired = 12; _D.last_major = 33; _D.cd[$ "raid|zz"] = 30; _D.region_major[$ "r1"] = 31;
    array_push(_D.active, { uid: 5, ev: "festival", target: "zz", t0: 100, ends: 5000, x: 1, y: 2, text: "t", marker: "festival", flag: "festival", town: "zz" });
    var _h = raid_hash();
    var _d = raid_export();
    raid_import(_d);
    assert_eq(raid_hash(), _h, "the hash survives the director's state");
    assert_eq(round(_D.tension), 77, "tension survives");
    assert_eq(_D.cd[$ "raid|zz"], 30, "cooldowns survive");
    assert_eq(array_length(_D.active), 1, "running events survive");
    assert_true(raid_director_flag("zz", "festival") == (clock_total() < 5000), "the festival flag follows the saved event");
    raid_import(undefined);
    assert_eq(round(_D.tension), 30, "a new game starts at 30 tension");
    assert_eq(array_length(_D.active), 0, "and with no events");
    raid_import(_keep);
    return true;
}
