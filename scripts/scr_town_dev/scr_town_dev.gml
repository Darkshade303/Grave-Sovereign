// scr_town_dev (IDE folder Debug) — Step 43 console (towns, town, town plots, town hash, town burn, prosperity), the
// plot overlay, the F3 line and `selftest town`.

/// @function town_dev_init()
/// @description Boot, after town_init.
function town_dev_init() {
    global.__town_dev = { show: "" };
    con_register("towns", "towns: every settlement with its tier and points", town_dev__cmd_list);
    con_register("town", "town <id>: summary, and travel to the town centre", town_dev__cmd_town, [{ name: "id", type: "string" }]);
    con_register("town plots", "town plots <id|off>: outline the plots, coloured by state", town_dev__cmd_plots, [{ name: "id", type: "string" }]);
    con_register("town hash", "town hash <id>: fingerprint of the town's buildings and roads", town_dev__cmd_hash, [{ name: "id", type: "string" }]);
    con_register("town burn", "town burn <id> <plot number>: set one plot on fire (test)", town_dev__cmd_burn,
        [{ name: "id", type: "string" }, { name: "plot", type: "int" }]);
    con_register("prosperity", "prosperity <town id> <points>: change a town's wealth (and tier)", town_dev__cmd_prosperity,
        [{ name: "id", type: "string" }, { name: "points", type: "int" }]);
    render_register(RenderPass.WORLD_UI, "town_dev", town_dev__draw, 480);
    dev_overlay_add_section("towns", town_dev__overlay);
}

function town_dev__find(_id) {
    var _T = town_get(_id);
    if (_T == undefined) con_error("no town '" + _id + "' (type: towns)");
    return _T;
}

function town_dev__line(_T) {
    var _r = town_tier_row(_T.tier);
    return _T.id + "  " + T(_T.name_key) + "  tier " + string(_T.tier) + " " + _r.name + " (max " + string(_T.max_tier)
        + ")  points " + string(_T.points);
}

function town_dev__cmd_list(_a) {
    var _ids = town_ids();
    for (var _i = 0; _i < array_length(_ids); _i++) con_print(town_dev__line(town_get(_ids[_i])));
    con_ok(string(array_length(_ids)) + " towns");
}

function town_dev__cmd_town(_a) {
    var _T = town_dev__find(_a.id);
    if (_T == undefined) return;
    var _S = town_slots(_T.id);
    var _built = 0;
    for (var _i = 0; _i < array_length(_T.plots); _i++) if (_T.plots[_i].state != PlotState.EMPTY) _built += 1;
    con_print(town_dev__line(_T));
    con_print("plots " + string(_built) + "/" + string(array_length(_T.plots)) + ", beds " + string(array_length(_S.beds)) + ", jobs "
        + string(array_length(_S.work)) + ", guard posts " + string(array_length(_S.posts)) + ", shelter " + string(_S.shelter));
    var _c = _T.plan.centre;
    var _why = world_teleport(_c[0], _c[1]);
    if (_why != "") con_error("travel: " + _why);
    else con_ok("travelling to " + T(_T.name_key) + " (close the console)");
}

function town_dev__cmd_prosperity(_a) {
    if (town_dev__find(_a.id) == undefined) return;
    var _r = town_set_points(_a.id, _a.points);
    var _T = town_get(_a.id);
    if (_r.wanted > _r.tier) con_warn(_a.id + " cannot grow past tier " + string(_T.max_tier) + ": clamped");
    con_ok(_a.id + ": tier " + string(_r.tier) + " " + town_tier_row(_r.tier).name + ", " + string(_r.ops) + " changes queued");
}

function town_dev__cmd_hash(_a) {
    if (town_dev__find(_a.id) == undefined) return;
    con_ok(_a.id + " hash " + town_hash(_a.id));
}

function town_dev__cmd_burn(_a) {
    var _T = town_dev__find(_a.id);
    if (_T == undefined) return;
    if (!town_set_plot(_T, _a.plot, PlotState.BURNT)) { con_error("plot " + string(_a.plot) + " cannot burn (unknown, pinned or already burnt)"); return; }
    con_ok("burnt " + _T.plots[_a.plot].def.id + " (" + _T.plots[_a.plot].def.type + ")");
}

function town_dev__cmd_plots(_a) {
    if (_a.id == "off") { global.__town_dev.show = ""; con_ok("plot outlines off"); return; }
    var _T = town_dev__find(_a.id);
    if (_T == undefined) return;
    global.__town_dev.show = _T.id;
    var _names = ["empty", "foundation", "building", "built", "damaged", "burnt", "ruined"];
    for (var _i = 0; _i < array_length(_T.plots); _i++) {
        var _P = _T.plots[_i];
        if (_P.state == PlotState.EMPTY) continue;
        con_print(string(_i) + "  " + _P.def.type + "  " + _names[_P.state] + "  at " + string(_P.def.pos[0]) + "," + string(_P.def.pos[1])
            + (_P.def.pinned ? "  (pinned)" : ""));
    }
    con_ok("outlines on (town plots off to hide)");
}

function town_dev__draw() {
    var _T = town_get(global.__town_dev.show);
    if (_T == undefined || !world_maps_active() || world_maps_current_id() != WMAPS_OVERWORLD) return;
    static _cols = [c_dkgray, c_teal, c_aqua, c_lime, c_yellow, c_red, c_maroon];
    var _vx = cam_view_x(), _vy = cam_view_y();
    var _col = draw_get_colour();
    for (var _i = 0; _i < array_length(_T.plots); _i++) {
        var _P = _T.plots[_i];
        var _x = _P.def.pos[0] * TILE, _y = _P.def.pos[1] * TILE;
        var _w = _P.def.w * TILE, _h = _P.def.h * TILE;
        if (_x > _vx + VIEW_W || _y > _vy + VIEW_H || _x + _w < _vx || _y + _h < _vy) continue;
        draw_set_colour(_cols[_P.state]);
        draw_rectangle(_x, _y, _x + _w - 1, _y + _h - 1, true);
    }
    draw_set_colour(_col);
}

function town_dev__overlay(_lines, _cols) {
    var _G = global.__town;
    var _n = array_create(7, 0);
    for (var _i = 0; _i < array_length(_G.ids); _i++) {
        var _T = _G.towns[$ _G.ids[_i]];
        for (var _p = 0; _p < array_length(_T.plots); _p++) _n[_T.plots[_p].state] += 1;
    }
    array_push(_lines, "town: queue " + string(array_length(_G.queue)) + ", chunks " + string(array_length(_G.reload)) + ", "
        + string_format(_G.us_last / 1000, 1, 2) + " ms (max " + string_format(_G.us_max / 1000, 1, 2) + ")");
    array_push(_cols, c_white);
    array_push(_lines, "plots: built " + string(_n[PlotState.BUILT]) + ", empty " + string(_n[PlotState.EMPTY]) + ", burnt " + string(_n[PlotState.BURNT]));
    array_push(_cols, c_white);
}

// =====================================================================================
// Selftests (on throwaway records: the game's towns are not touched)
// =====================================================================================

/// @function selftest_register_town()
function selftest_register_town() {
    selftest_register("town.tiers", town_test__tiers);
    selftest_register("town.apply_idempotent", town_test__idempotent);
    selftest_register("town.up_down", town_test__up_down);
    selftest_register("town.no_overlap", town_test__no_overlap);
    selftest_register("town.beds", town_test__beds);
    selftest_register("town.ruin_stays", town_test__ruin);
    selftest_register("town.save_roundtrip", town_test__save);
}

function town_test__rec(_id) {
    var _doc = data_load_json("data/towns.json");
    for (var _i = 0; _i < array_length(_doc.rows); _i++) {
        if (_doc.rows[_i].id == _id) return town_new_record(_doc.rows[_i], data_load_json(TOWN_PLAN_DIR + _id + ".json"));
    }
    return undefined;
}

function town_test__tiers() {
    assert_true(town_tier_for(0) == 1 && town_tier_for(199) == 1 && town_tier_for(200) == 2, "tier 1/2 border");
    assert_true(town_tier_for(600) == 3 && town_tier_for(1400) == 4 && town_tier_for(3000) == 5, "tiers 3 to 5");
    assert_true(town_tier_for(town_start_points(3)) == 3, "start points stay inside the tier");
    assert_true(array_length(town_ids()) == 35, "35 towns");
    return true;
}

function town_test__idempotent() {
    var _T = town_test__rec("halvern");
    assert_true(array_length(town_reconcile(_T, 3)) == 0, "second apply changes nothing");
    town_compile_now(_T);
    var _n = array_length(_T.structs);
    town_compile_now(_T);
    assert_true(_n > 0 && array_length(_T.structs) == _n, "same structures after a recompile");
    return true;
}

function town_test__up_down() {
    var _T = town_test__rec("halvern");
    town_compile_now(_T);
    var _a = town_export(_T);
    var _n = array_length(_T.structs);
    town_reconcile(_T, 4);
    town_reconcile(_T, 1);
    town_reconcile(_T, 3);
    town_compile_now(_T);
    var _b = town_export(_T);
    assert_true(json_stringify(_a.plots) == json_stringify(_b.plots), "plots return to the start");
    assert_true(array_length(_T.structs) == _n, "structure count returns");
    return true;
}

function town_test__no_overlap() {
    var _ids = town_ids();
    var _bad = 0;
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _plots = town_get(_ids[_i]).plan.plots;
        var _used = {};
        for (var _p = 0; _p < array_length(_plots); _p++) {
            var _q = _plots[_p];
            for (var _y = 0; _y < _q.h; _y++) {
                for (var _x = 0; _x < _q.w; _x++) {
                    var _k = string((_q.pos[1] + _y) * 2048 + _q.pos[0] + _x);
                    if (_used[$ _k] == true && !_q.pinned) _bad += 1;
                    _used[$ _k] = true;
                }
            }
        }
    }
    assert_true(_bad == 0, "no plot overlaps (" + string(_bad) + " cells)");
    return true;
}

function town_test__beds() {
    var _ids = town_ids();
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _src = town_get(_ids[_i]);
        for (var _t = 1; _t <= _src.max_tier; _t++) {
            var _beds = 0;
            var _plots = _src.plan.plots;
            for (var _p = 0; _p < array_length(_plots); _p++) {
                var _q = _plots[_p];
                if (_q.min_tier > _t && !_q.pinned) continue;
                var _sid = data_get(_q.chain[town__level(_q, _t)], "structure", "");
                var _row = (_sid == "") ? undefined : data_row("structures", _sid);
                if (_row == undefined) continue;
                var _an = _row.anchors;
                for (var _a = 0; _a < array_length(_an); _a++) if (_an[_a].type == "bed") _beds += 1;
            }
            assert_true(_beds >= town_tier_row(_t).population[1], _ids[_i] + " tier " + string(_t) + " beds " + string(_beds));
        }
    }
    return true;
}

function town_test__ruin() {
    var _T = town_test__rec("halvern");
    var _i = 0;
    while (_i < array_length(_T.plots) && (_T.plots[_i].def.min_tier != 3 || _T.plots[_i].state != PlotState.BUILT)) _i += 1;
    assert_true(_i < array_length(_T.plots), "a tier 3 plot exists");
    if (_i >= array_length(_T.plots)) return true;
    _T.plots[_i].state = PlotState.BURNT;
    town_reconcile(_T, 4);
    assert_true(_T.plots[_i].state == PlotState.BURNT, "a burnt plot is not resurrected");
    town_reconcile(_T, 1);
    assert_true(_T.plots[_i].state == PlotState.EMPTY, "an out-of-tier ruin is cleared");
    return true;
}

function town_test__save() {
    var _T = town_test__rec("halvern");
    town_reconcile(_T, 4);
    _T.points = 1500;
    _T.plots[0].state = PlotState.DAMAGED;
    var _d = json_parse(json_stringify(town_export(_T)));
    var _U = town_test__rec("halvern");
    town_import(_U, _d);
    assert_true(_U.tier == 4 && _U.points == 1500 && _U.plots[0].state == PlotState.DAMAGED, "tier, points and states restored");
    town_import(_U, undefined);
    assert_true(_U.tier == 3, "new game returns to the start tier");
    return true;
}
