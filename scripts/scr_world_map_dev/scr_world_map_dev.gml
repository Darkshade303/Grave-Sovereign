// scr_world_map_dev (IDE folder Debug) — Step 36 dev tools: `reveal`, `unreveal`, `fog`, `pin`, `ftravel`, `travellock`,
// `mapstats`, `mapsurfaces free`, and the worldmap selftests. Docs: docs/systems/worldmap.md.

/// @function worldmap_dev_init()
function worldmap_dev_init() {
    con_register("reveal", "reveal <radius>: reveal the map around the hero (tiles)", worldmap_dev__cmd_reveal,
        [{ name: "radius", type: "int", optional: true, def: 16 }]);
    con_register("reveal all", "reveal all: the whole current map", worldmap_dev__cmd_reveal_all);
    con_register("reveal region", "reveal region <id>: one overworld region", worldmap_dev__cmd_reveal_region,
        [{ name: "id", type: "string" }]);
    con_register("unreveal", "unreveal: forget everything discovered (pins stay)", worldmap_dev__cmd_unreveal);
    con_register("fog", "fog on|off: draw the fog of war", worldmap_dev__cmd_fog, [{ name: "on", type: "bool" }]);
    con_register("pin", "pin <x> <y> [colour 0-5]: place a pin on a tile", worldmap_dev__cmd_pin,
        [{ name: "x", type: "int" }, { name: "y", type: "int" }, { name: "colour", type: "int", optional: true, def: 0 }]);
    con_register("ftravel", "ftravel <shrine_id> [-f]: fast travel (-f: no rules, no price)", worldmap_dev__cmd_ftravel,
        [{ name: "id", type: "string" }, { name: "flag", type: "string", optional: true, def: "" }]);
    con_register("travellock add", "travellock add <key>: block fast travel", worldmap_dev__cmd_lock_add, [{ name: "key", type: "string" }]);
    con_register("travellock remove", "travellock remove <key>", worldmap_dev__cmd_lock_remove, [{ name: "key", type: "string" }]);
    con_register("travellock list", "travellock list: the set travel locks", worldmap_dev__cmd_lock_list);
    con_register("mapstats", "mapstats: textures, cache, ms, discovery hash", worldmap_dev__cmd_stats);
    con_register("mapsurfaces free", "free the minimap surfaces (simulates GPU surface loss)", worldmap_dev__cmd_free);
}

function worldmap_dev__hero() {
    var _h = actor_player_hero();
    if (_h == undefined) con_error("no hero (PLAYING only)");
    return _h;
}

function worldmap_dev__cmd_reveal(_a) {
    var _h = worldmap_dev__hero();
    if (_h == undefined) return;
    var _n = world_disc_reveal(_h.map_id, _h.pos_x / TILE, _h.pos_y / TILE, max(1, _a.radius), true);
    con_ok("revealed " + string(_n) + " new blocks");
}

function worldmap_dev__cmd_reveal_all(_a) {
    var _h = worldmap_dev__hero();
    if (_h == undefined) return;
    world_disc_reveal_all(_h.map_id);
    con_ok("revealed all of " + _h.map_id);
}

function worldmap_dev__cmd_reveal_region(_a) {
    if (!world_loaded()) { con_error("the world is not loaded"); return; }
    var _R = world_region_by_id(_a[$ "id"]);
    if (_R.index <= 0) { con_error("unknown region '" + _a[$ "id"] + "' (tpregion lists them)"); return; }
    con_ok("revealed " + string(world_disc_reveal_region(_R.index)) + " new blocks of " + _R[$ "id"]);
}

function worldmap_dev__cmd_unreveal(_a) {
    world_disc_forget();
    con_ok("discovery cleared");
}

function worldmap_dev__cmd_fog(_a) {
    world_disc_prefs().fog_on = _a.on;
    con_ok("fog " + (_a.on ? "on" : "off"));
}

function worldmap_dev__cmd_pin(_a) {
    var _i = world_pin_add(_a[$ "x"], _a[$ "y"], _a.colour);
    if (_i < 0) { con_error("no pins left (" + string(world_pins_max()) + ")"); return; }
    con_ok("pin " + string(_i + 1) + " at " + string(world_pins()[_i][$ "x"]) + "," + string(world_pins()[_i][$ "y"]));
}

function worldmap_dev__cmd_ftravel(_a) {
    var _id = _a[$ "id"];
    if (world_shrine_get(_id) == undefined) { con_error("unknown shrine '" + _id + "' (shrine list)"); return; }
    var _force = (_a.flag == "-f");
    var _why = world_travel_begin(_id, "gold", _force);
    if (_why != "") con_warn(_why);
    else con_ok("travelling to " + _id);
}

function worldmap_dev__cmd_lock_add(_a) {
    world_travel_lock_add(_a.key, "travel.lock." + _a.key);
    con_ok("travel lock '" + _a.key + "' set");
}

function worldmap_dev__cmd_lock_remove(_a) {
    con_ok(world_travel_lock_remove(_a.key) ? ("travel lock '" + _a.key + "' removed") : ("no lock '" + _a.key + "'"));
}

function worldmap_dev__cmd_lock_list(_a) {
    var _k = world_travel_lock_keys();
    con_print("travel locks: " + ((array_length(_k) == 0) ? "none" : string_join_ext(", ", _k)));
}

function worldmap_dev__cmd_stats(_a) {
    var _s = hud_minimap_stats();
    var _D = world_disc_prefs();
    var _K = world_disc_mask(WMAPS_OVERWORLD);
    con_print("minimap: " + string(_s.cached) + "/" + string(_s.cap) + " textures, " + string(_s.builds) + " builds, " + string(_s.evictions)
        + " evictions, " + string_format(_s.us_avg / 1000, 1, 3) + " ms/frame, " + string(_s.enemies) + " enemies");
    con_print("world map: " + string_format(global.__uiwmap.frame_avg / 1000, 1, 3) + " ms/frame; reveal max " + string_format(_D.us_max / 1000, 1, 3) + " ms");
    con_print("overworld: " + string(_K.n) + " blocks, " + string(variable_struct_names_count(_D.found)) + " places, "
        + string(variable_struct_names_count(_D.regions)) + " regions, " + string(array_length(_D.pins)) + " pins");
    con_print("discovery hash " + world_disc_hash() + "   (counters: surfaces / buffers in `counters`)");
}

function worldmap_dev__cmd_free(_a) {
    hud_minimap_drop();
    con_ok("minimap surfaces freed");
}

// =====================================================================================
// Selftests
// =====================================================================================

/// @function selftest_register_worldmap()
function selftest_register_worldmap() {
    selftest_register("worldmap.reveal_coverage", selftest_worldmap_coverage);
    selftest_register("worldmap.mask_roundtrip", selftest_worldmap_mask);
    selftest_register("worldmap.save_hash", selftest_worldmap_save);
    selftest_register("worldmap.threat_table", selftest_worldmap_threat);
    selftest_register("worldmap.travel_table", selftest_worldmap_travel);
    selftest_register("worldmap.travel_locks", selftest_worldmap_locks);
    selftest_register("worldmap.texture_cache", selftest_worldmap_cache);
    selftest_register("worldmap.route_on_selection", selftest_worldmap_route);
}

/// Mean revealed blocks over 100 positions is within 5 % of pi r^2 / block area.
/// @function selftest_worldmap_coverage()
/// @returns {Bool}
function selftest_worldmap_coverage() {
    var _K = world_disc_mask_create(1024, 1024);
    var _sum = 0;
    for (var _i = 0; _i < 100; _i++) {
        world_disc_mask_clear(_K);
        _sum += world_disc_mask_reveal(_K, 200 + frac(_i * 0.6180339887) * 400, 200 + frac(_i * 0.7548776662) * 400, 16);
    }
    var _want = pi * 16 * 16 / (WDISC_BLOCK * WDISC_BLOCK);
    assert_near(_sum / 100, _want, _want * 0.05, "mean blocks per reveal");
    world_disc_mask_clear(_K);
    assert_true(world_disc_mask_reveal(_K, 1, 1, 16) > 0, "reveal at the map corner");
    assert_eq(world_disc_mask_reveal(_K, 1, 1, 16), 0, "revealing again adds nothing");
    world_disc_mask_free(_K);
    return true;
}

/// @function selftest_worldmap_mask()
/// @returns {Bool}
function selftest_worldmap_mask() {
    var _A = world_disc_mask_create(256, 128), _B = world_disc_mask_create(256, 128);
    world_disc_mask_reveal(_A, 40, 40, 24);
    world_disc_mask_reveal(_A, 200, 100, 10);
    var _s = world_disc_mask_export(_A);
    assert_true(world_disc_mask_import(_B, _s), "import");
    assert_eq(_B.n, _A.n, "block count");
    assert_eq(world_disc_mask_export(_B), _s, "same bits");
    assert_true(!world_disc_mask_import(_B, "not a mask"), "malformed text is refused");
    assert_eq(_B.n, 0, "left empty");
    world_disc_mask_free(_A);
    world_disc_mask_free(_B);
    return true;
}

/// Discovery, pins and locks survive the save module (through JSON); the hash is identical.
/// @function selftest_worldmap_save()
/// @returns {Bool}
function selftest_worldmap_save() {
    var _keep = world_disc__save();
    world_disc__load(undefined, {});
    world_disc_reveal(WMAPS_OVERWORLD, 300, 1600, 48, true);
    world_pin_add(300, 1600, 2);
    world_pin_add(310, 1590, 5);
    world_travel_lock_add("test", "travel.lock.test");
    var _hash = world_disc_hash();
    var _n = world_disc_mask(WMAPS_OVERWORLD).n;
    var _text = json_stringify(world_disc__save());
    world_disc__load(undefined, {});
    assert_eq(world_disc_mask(WMAPS_OVERWORLD).n, 0, "reset");
    assert_true(!world_travel_locked(), "locks reset");
    world_disc__load(json_parse(_text), {});
    assert_eq(world_disc_hash(), _hash, "hash after load");
    assert_eq(world_disc_mask(WMAPS_OVERWORLD).n, _n, "blocks after load");
    assert_eq(array_length(world_pins()), 2, "pins after load");
    assert_true(world_travel_locked(), "lock after load");
    world_disc__load(_keep, {});
    return true;
}

/// @function selftest_worldmap_threat()
/// @returns {Bool}
function selftest_worldmap_threat() {
    var _t = [-5, -1, 2, 5, 10, 15];
    var _d = [-30, -5, -4, -2, -1, 1, 2, 4, 5, 9, 10, 14, 15, 40];
    var _b = [0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6];
    for (var _i = 0; _i < array_length(_d); _i++) assert_eq(hud_threat_band(_d[_i], _t), _b[_i], "band of " + string(_d[_i]));
    assert_eq(ui_worldmap_region_diff(5, 1, 10), 0, "inside the band");
    assert_eq(ui_worldmap_region_diff(1, 11, 20), 10, "below the band");
    assert_eq(ui_worldmap_region_diff(30, 11, 20), -10, "above the band");
    return true;
}

/// The refusal order and the price formulas (default balance numbers).
/// @function selftest_worldmap_travel()
/// @returns {Bool}
function selftest_worldmap_travel() {
    var _c = { locked: true, combat: true, at_shrine: false, known: false, same: true, can_pay: false, wanted: true };
    assert_eq(world_travel_refusal(_c), "locked", "1");
    _c.locked = false;
    assert_eq(world_travel_refusal(_c), "combat", "2");
    _c.combat = false;
    assert_eq(world_travel_refusal(_c), "not_at_shrine", "3");
    _c.at_shrine = true;
    assert_eq(world_travel_refusal(_c), "unknown", "4");
    _c.known = true;
    assert_eq(world_travel_refusal(_c), "same", "5");
    _c.same = false;
    assert_eq(world_travel_refusal(_c), "poor", "6");
    _c.can_pay = true;
    assert_eq(world_travel_refusal(_c), "wanted", "7");
    _c.wanted = false;
    assert_eq(world_travel_refusal(_c), "", "allowed");
    var _C = world_travel_cfg();
    assert_eq(world_travel_cost_gold(_C.free_under - 1), 0, "free when near (crowns)");
    assert_eq(world_travel_cost_souls(_C.free_under - 1), 0, "free when near (souls)");
    assert_eq(world_travel_cost_gold(1000), max(_C.gold_min, ceil(1000 * _C.gold_per - 0.0001)), "crowns");
    assert_eq(world_travel_cost_souls(1000), max(_C.soul_min, ceil(1000 / _C.per_soul - 0.0001)), "souls");
    assert_eq(world_travel_minutes(101), ceil(101 * _C.min_per - 0.0001), "minutes");
    return true;
}

/// @function selftest_worldmap_locks()
/// @returns {Bool}
function selftest_worldmap_locks() {
    var _keep = world_travel_locks_export();
    world_travel_locks_import(undefined);
    assert_true(!world_travel_locked(), "none");
    world_travel_lock_add("prologue", "travel.lock.prologue");
    world_travel_lock_add("test", "travel.lock.test");
    assert_eq(array_length(world_travel_lock_keys()), 2, "two");
    assert_eq(world_travel_lock_reason(), T("travel.lock.prologue"), "first reason by key");
    assert_true(world_travel_lock_remove("prologue"), "removed");
    assert_true(!world_travel_lock_remove("prologue"), "already gone");
    assert_true(world_travel_locked(), "one left");
    world_travel_locks_import(_keep);
    return true;
}

/// The texture cache never grows past its cap and reuses the least recently used slot.
/// @function selftest_worldmap_cache()
/// @returns {Bool}
function selftest_worldmap_cache() {
    var _m = global.__minimap;
    hud_minimap_drop();
    var _n = _m.cap * 3;
    _m.slot_of = array_create(_n, -1);
    for (var _i = 0; _i < _n; _i++) {
        _m.frame += 1;
        var _s = hud_minimap__slot();
        assert_true(_s >= 0 && _s < _m.cap, "slot in range");
        _m.s_ci[_s] = _i;
        _m.slot_of[_i] = _s;
        _m.s_used[_s] = _m.frame;
    }
    assert_eq(_m.s_n, _m.cap, "no growth");
    assert_eq(_m.slot_of[0], -1, "oldest evicted");
    assert_true(_m.slot_of[_n - 1] >= 0, "newest kept");
    hud_minimap_drop();
    return true;
}

/// A route is requested once per selection, never by polling.
/// @function selftest_worldmap_route()
/// @returns {Bool}
function selftest_worldmap_route() {
    var _M = ui_worldmap_model("");
    ui_worldmap_select(_M, { kind: "spot", id: "", tx: 400, ty: 1600, name: "x" });
    var _reqs = _M.route_reqs;
    for (var _i = 0; _i < 30; _i++) ui_worldmap__route_poll(_M);
    assert_eq(_reqs, 1, "one request for the selection");
    assert_eq(_M.route_reqs, 1, "polling asks for nothing");
    ui_worldmap__route_drop(_M);
    return true;
}
