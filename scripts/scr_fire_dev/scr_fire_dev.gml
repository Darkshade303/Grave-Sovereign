// scr_fire_dev (IDE folder Debug) — Step 54 console commands, overlay lines and selftests (`fire.*`).

/// @function fire_dev_init()
/// @description Boot, after fire_world_init.
function fire_dev_init() {
    con_register("fire ignite", "fire ignite <x> <y> | <town:plot_id>: set alight (default: ahead of you)",
        fire_dev__cmd_ignite, [{ name: "a", type: "string", optional: true, def: "" }, { name: "b", type: "string", optional: true, def: "" }]);
    con_register("fire extinguish", "fire extinguish [all|id]: put fires out", fire_dev__cmd_out, [{ name: "what", type: "string", optional: true, def: "all" }]);
    con_register("fire list", "fire list: every burning thing", fire_dev__cmd_list);
    con_register("burn", "burn <town> [n]: set n buildings of a town alight", fire_dev__cmd_burn,
        [{ name: "town", type: "string" }, { name: "n", type: "int", optional: true, def: 1 }]);
    con_register("rebuild", "rebuild <town>: ruins now, then finish every building site", fire_dev__cmd_rebuild, [{ name: "town", type: "string" }]);
    dev_overlay_add_section("fire", fire_dev__overlay);
}

function fire_dev__overlay(_lines, _cols) {
    var _G = global.__fire;
    if (_G == undefined) return;
    array_push(_lines, "fire: " + string(fire_count("structure")) + "/" + string(_G.cap_s) + " buildings, " + string(fire_count("tile")) + "/" + string(_G.cap_t)
        + " tiles, dropped " + string(_G.drops) + ", " + string_format(_G.ms, 1, 2) + " ms (max " + string_format(_G.ms_max, 1, 2) + ")");
    array_push(_cols, c_white);
}

function fire_dev__cmd_ignite(_a) {
    var _e = undefined;
    var _colon = string_pos(":", _a.a);
    if (_colon > 0) {
        var _T = town_get(string_copy(_a.a, 1, _colon - 1));
        var _pid = string_delete(_a.a, 1, _colon);
        if (_T == undefined) { con_error("no such town"); return; }
        for (var _i = 0; _i < array_length(_T.plots); _i++) if (_T.plots[_i].def.id == _pid) _e = fire_ignite_plot(_T, _i, "console", -1, true);
    } else {
        var _to;
        if (_a.a != "" && _a.b != "") _to = [real(_a.a), real(_a.b)];
        else {
            var _h = actor_player_hero();
            if (_h == undefined) { con_error("no hero in the world"); return; }
            _to = fire__front(_h, 2);
        }
        _e = fire_ignite_at(_to[0], _to[1], "console", -1, true);
    }
    if (_e == undefined) con_error("nothing there can burn (or its ground is not loaded)");
    else con_ok("burning: #" + string(_e.id) + " " + _e.kind + " at " + string(_e.tx) + "," + string(_e.ty));
}

function fire_dev__cmd_out(_a) {
    if (_a.what == "all") { con_ok(string(fire_extinguish_all()) + " fires out"); return; }
    if (string_digits(_a.what) != _a.what || !fire_extinguish(real(_a.what))) con_error("no fire #" + _a.what);
    else con_ok("out");
}

function fire_dev__cmd_list(_a) {
    var _L = global.__fire.list;
    for (var _i = 0; _i < min(40, array_length(_L)); _i++) {
        var _e = _L[_i];
        con_print("#" + string(_e.id) + " " + _e.kind + " " + _e.town + " " + string(_e.tx) + "," + string(_e.ty) + " stage " + string(_e.stage)
            + " hp " + string(round(_e.hp * 100)) + "% heat " + string(round(_e.intensity)) + " (" + _e.src + ")");
    }
    con_ok(string(array_length(_L)) + " burning, " + string(array_length(global.__fire.shells)) + " burnt shells, "
        + string(array_length(global.__fire.scorched)) + " scorched tiles");
}

function fire_dev__cmd_burn(_a) {
    var _T = town_get(_a.town);
    if (_T == undefined) { con_error("no town '" + _a.town + "'"); return; }
    var _n = 0;
    for (var _i = 0; _i < array_length(_T.plots) && _n < _a.n; _i++) if (fire_ignite_plot(_T, _i, "console", -1, true) != undefined) _n += 1;
    con_ok(string(_n) + " buildings of " + _a.town + " are burning (`tp` there to watch)");
}

function fire_dev__cmd_rebuild(_a) {
    var _T = town_get(_a.town);
    if (_T == undefined) { con_error("no town '" + _a.town + "'"); return; }
    for (var _i = 0; _i < array_length(_T.plots); _i++) if (_T.plots[_i].state == PlotState.BURNT) town_set_plot(_T, _i, PlotState.RUINED, 0);
    var _S = global.__fire.shells;
    for (var _k = array_length(_S) - 1; _k >= 0; _k--) if (_S[_k].town == _T.id) array_delete(_S, _k, 1);
    town_build_scan(_T);
    con_ok(string(town_build_finish_now(_T)) + " sites finished in " + _T.id);
}

// =====================================================================================
// Selftests (pure rules; the ones that borrow the live state put it back)
// =====================================================================================

/// @function selftest_register_fire()
function selftest_register_fire() {
    selftest_register("fire.data", fire_test__data);
    selftest_register("fire.spread_table", fire_test__spread);
    selftest_register("fire.rain", fire_test__rain);
    selftest_register("fire.stages", fire_test__stages);
    selftest_register("fire.scorch", fire_test__scorch);
    selftest_register("fire.caps", fire_test__caps);
    selftest_register("fire.save_roundtrip", fire_test__save);
    selftest_register("fire.plot_rects", fire_test__plots);
}

function fire_test__data() {
    var _G = global.__fire;
    assert_eq(_G.cap_total, 256, "cap total");
    assert_eq(_G.cap_s, 64, "cap structures");
    assert_eq(_G.cap_t, 192, "cap tiles");
    assert_true(data_get(_G.mats, "thatch", undefined) != undefined, "material table");
    assert_true(data_get(_G.tiles, "grass_dry", 0) > 0, "tile table");
    assert_true(data_row("items", "oil_flask") != undefined && data_row("items", "fire_bomb") != undefined, "items");
    return true;
}

/// Every standing building of every town has a footprint that fire can use.
function fire_test__plots() {
    var _ids = town_ids();
    var _n = 0;
    for (var _t = 0; _t < array_length(_ids); _t++) {
        var _T = town_get(_ids[_t]);
        for (var _i = 0; _i < array_length(_T.plots); _i++) {
            var _R = fire__plot_rect(_T, _i);
            if (_R == undefined) continue;
            assert_true(_R.w > 0 && _R.h > 0, "size of " + _T.id + " " + _T.plots[_i].def.id);
            _n += 1;
        }
    }
    assert_true(_n > 100, "buildings found (" + string(_n) + ")");
    return true;
}

function fire_test__spread() {
    var _a = fire_spread_p(0.05, 0.8, fire_season_mult(1), fire_weather_mult("clear"), fire_wind_mult(0.5, 4, 0), 100, 1);
    var _b = fire_spread_p(0.05, 0.8, fire_season_mult(1), fire_weather_mult("clear"), fire_wind_mult(0.5, -4, 0), 100, 1);
    var _c = fire_spread_p(0.05, 0.8, fire_season_mult(3), fire_weather_mult("storm"), 1, 100, 1);
    assert_true(_a > _b && _b > _c && _c > 0, "downwind > upwind > winter storm");
    assert_eq(fire_spread_p(0.05, 0.8, 1, 1, 1, 100, 1), fire_spread_p(0.05, 0.8, 1, 1, 1, 100, 1), "repeatable");
    assert_true(abs(_a - 0.05 * 0.8 * 1.3 * 1.4) < 0.0001, "summer, downwind");
    assert_eq(fire_wind_mult(1, 0, 3), 1, "across the wind");
    return true;
}

function fire_test__rain() {
    assert_eq(fire_rain_minutes(100), ceil(100 / global.__fire.rain_out), "full fire");
    assert_eq(fire_rain_minutes(12), ceil(12 / global.__fire.rain_out), "small fire");
    return true;
}

function fire_test__stages() {
    assert_eq(fire_stage_of(1), 1, "smoke");
    assert_eq(fire_stage_of(0.71), 1, "smoke above 70 %");
    assert_eq(fire_stage_of(0.5), 2, "flames");
    assert_eq(fire_stage_of(0.2), 3, "collapse");
    assert_eq(fire_stage_of(0), 0, "burnt");
    return true;
}

function fire_test__scorch() {
    for (var _i = 0; _i < 50; _i++) {
        var _d = fire_scorch_until(100, _i * 7, _i * 3) - 100;
        assert_true(_d >= 12 && _d <= 20, "regrows after 12..20 days");
    }
    assert_eq(fire_scorch_until(5, 10, 11), fire_scorch_until(5, 10, 11), "repeatable");
    return true;
}

function fire_test__caps() {
    if (array_length(global.__fire.list) > 0) return true;           // a real fire: leave it alone
    var _keep = fire_export();
    for (var _i = 0; _i < 500; _i++) {
        fire__add({ kind: "tile", key: "t:" + string(_i) + ":0", town: "", plot: -1, uid: -1, tx: _i, ty: 0, w: 1, h: 1, flam: 0.8, mat: "tile",
            dur: [0, 0, 0], hp: 1 }, "console", -1, true);
    }
    var _n = array_length(global.__fire.list), _d = global.__fire.drops;
    fire_import(_keep);
    assert_eq(_n, 192, "tile cap");
    assert_eq(_d, 500 - 192, "drops counted");
    return true;
}

function fire_test__save() {
    if (array_length(global.__fire.list) > 0) return true;
    var _keep = fire_export();
    fire__add({ kind: "tile", key: "t:3:4", town: "", plot: -1, uid: -1, tx: 3, ty: 4, w: 1, h: 1, flam: 0.8, mat: "tile", dur: [0, 0, 0], hp: 1 }, "console", -1, true);
    var _h = fire_hash();
    var _x = json_parse(json_stringify(fire_export()));
    fire_import(_x);
    var _h2 = fire_hash();
    fire_import(_keep);
    assert_eq(_h2, _h, "same fire after a save round trip");
    return true;
}
