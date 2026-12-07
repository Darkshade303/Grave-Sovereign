/// scr_loot_dev (IDE folder Debug) — Step 32 console commands and selftests. Docs: docs/systems/loot.md.

/// @function loot_dev_init()
function loot_dev_init() {
    con_register("lootsim", "lootsim <table> <n> [level] [luck]: roll a table and count", loot_dev__cmd_sim,
        [{ name: "table", type: "string" }, { name: "n", type: "int" },
         { name: "level", type: "int", optional: true, def: 1 }, { name: "luck", type: "int", optional: true, def: 0 }]);
    con_register("lootdrop", "lootdrop <table> [level]: drop one roll at your feet", loot_dev__cmd_drop,
        [{ name: "table", type: "string" }, { name: "level", type: "int", optional: true, def: 1 }]);
    con_register("chest", "chest <def> [here] [lock=<key>]: place a chest or breakable", loot_dev__cmd_chest,
        [{ name: "def_id", type: "string" }, { name: "a", type: "string", optional: true, def: "" },
         { name: "b", type: "string", optional: true, def: "" }]);
    con_register("lootfilter", "lootfilter <rarity>: lowest rarity that is labelled / picked up", loot_dev__cmd_filter,
        [{ name: "rarity", type: "string" }]);
    con_register("lootclear", "lootclear: remove every world item and corpse loot", loot_dev__cmd_clear);
    con_register("lootforce", "lootforce <rarity|off>: gear rolls are at least this rarity", loot_dev__cmd_force,
        [{ name: "rarity", type: "string" }]);
}

/// @function selftest_register_loot()
/// @description Called after selftest_init (which empties the list), not from loot_dev_init.
function selftest_register_loot() {
    selftest_register("loot.conditions", selftest_loot_conditions);
    selftest_register("loot.rarity_weights", selftest_loot_weights);
    selftest_register("loot.pity", selftest_loot_pity);
    selftest_register("loot.tables", selftest_loot_tables);
    selftest_register("loot.despawn_cull", selftest_loot_cull);
    selftest_register("loot.chest_deterministic", selftest_loot_chest);
    selftest_register("loot.save_roundtrip", selftest_loot_save);
}

function loot_dev__cmd_sim(_a) {
    var _t = data_row("loot_tables", _a.table);
    if (_t == undefined) { con_error("no loot table '" + _a.table + "'"); return; }
    var _n = clamp(_a.n, 1, 100000);
    var _keep = loot_state_get();
    loot_state_set(undefined);
    var _stream = rng_stream_create("lootsim", 4242);
    var _items = {}, _rar = {};
    var _gmin = infinity, _gmax = 0, _gsum = 0, _dry = 0, _worst = 0;
    var _t0 = get_timer();
    repeat (_n) {
        var _res = loot_roll(_a.table, loot_ctx({ level: _a.level, luck: _a.luck, stream: _stream }));
        _gmin = min(_gmin, _res.gold); _gmax = max(_gmax, _res.gold); _gsum += _res.gold;
        for (var _i = 0; _i < array_length(_res.stacks); _i++) {
            var _s = _res.stacks[_i];
            _items[$ _s.def_id] = (_items[$ _s.def_id] ?? 0) + 1;
            if (!item_is_gear(item_def(_s.def_id))) continue;
            _rar[$ _s.rarity] = (_rar[$ _s.rarity] ?? 0) + 1;
            if (loot_rarity_order(_s.rarity) >= 2) _dry = 0;
            else { _dry += 1; _worst = max(_worst, _dry); }
        }
    }
    var _ms = (get_timer() - _t0) / 1000;
    loot_state_set(_keep);
    var _names = variable_struct_get_names(_items);
    array_sort(_names, true);
    for (var _k = 0; _k < array_length(_names); _k++) con_print("  " + _names[_k] + " " + string(_items[$ _names[_k]]));
    var _ids = loot_rarity_ids();
    for (var _r = 0; _r < 6; _r++) if (_rar[$ _ids[_r]] != undefined) con_print("  gear " + _ids[_r] + " " + string(_rar[$ _ids[_r]]));
    con_print("gold min " + string(_gmin) + " avg " + string(_gsum / _n) + " max " + string(_gmax));
    con_ok(string(_n) + " rolls, longest gear streak below rare " + string(_worst) + ", " + string(_ms * 1000 / _n) + " ms per 1000");
}

function loot_dev__cmd_drop(_a) {
    var _h = actor_player_hero();
    if (_h == undefined || data_row("loot_tables", _a.table) == undefined) { con_error("need a hero and a known table"); return; }
    var _res = loot_roll(_a.table, loot_ctx({ level: _a.level }));
    loot_spill(_res, _h.map_id, _h.pos_x, _h.pos_y + 24);
    con_ok(string(array_length(_res.stacks)) + " stacks, " + string(_res.gold) + " crowns; world items " + string(loot_world_count()));
}

function loot_dev__cmd_chest(_a) {
    var _h = actor_player_hero();
    if (_h == undefined) { con_error("no hero"); return; }
    var _key = "";
    if (string_pos("lock=", _a.a) == 1) _key = string_delete(_a.a, 1, 5);
    if (string_pos("lock=", _a.b) == 1) _key = string_delete(_a.b, 1, 5);
    var _b = loot_container_spawn(_a.def_id, _h.map_id, _h.pos_x, _h.pos_y + 20, _key);
    if (_b == undefined) { con_error("unknown container '" + _a.def_id + "'"); return; }
    con_ok(_b.cid + " placed" + ((_key != "") ? ", locked (" + _key + ")" : ""));
    if (_b.breakable) return;
    var _keep = loot_state_get();
    var _res = loot_chest_contents(_b, save_session().world_seed);
    loot_state_set(_keep);
    var _s = _b.cid + " holds " + string(_res.gold) + " crowns";
    for (var _i = 0; _i < array_length(_res.stacks); _i++) _s += ", " + item_name(_res.stacks[_i]);
    con_print(_s);
}

function loot_dev__cmd_filter(_a) {
    if (loot_filter_set(_a.rarity)) con_ok("loot filter: " + _a.rarity);
    else con_error("rarities: common uncommon rare epic legendary relic");
}

function loot_dev__cmd_clear(_a) {
    loot_clear();
    con_ok("world items cleared");
}

function loot_dev__cmd_force(_a) {
    if (_a.rarity != "off" && !array_contains(loot_rarity_ids(), _a.rarity)) { con_error("a rarity or off"); return; }
    loot_force((_a.rarity == "off") ? "" : _a.rarity);
    con_ok("loot force: " + _a.rarity);
}

// ---- selftests --------------------------------------------------------------------------------------------------

/// Private world / roll state; the real one comes back afterwards.
function selftest__loot_run(_body) {
    var _k = { S: global.__loot.S, roll: loot_state_get(), force: global.__loot_roll.force, next: global.idgen.next_id };
    global.__loot.S = loot__state_new();
    global.__loot.quiet = true;
    loot_state_set(undefined);
    loot_force("");
    try { _body(); }
    finally {
        loot_clear();
        global.__loot.S = _k.S;
        global.__loot.quiet = false;
        loot_state_set(_k.roll);
        loot_force(_k.force);
        global.idgen.next_id = _k.next;
    }
}

/// @function selftest_loot_conditions()
/// @returns {Bool}
function selftest_loot_conditions() {
    var _ctx = loot_ctx({ level: 5, tags: ["beast", "pack"], time: "night" });
    assert_true(loot_conditions_ok({ level: { min: 3, max: 6 }, time: ["night"], tags_any: ["pack"] }, _ctx), "matching conditions");
    assert_true(!loot_conditions_ok({ level: { min: 6 } }, _ctx), "level too low");
    assert_true(!loot_conditions_ok({ tags_all: ["beast", "undead"] }, _ctx), "missing tag");
    assert_true(!loot_conditions_ok({ credit: ["npc"] }, _ctx), "credit");
    return true;
}

/// @function selftest_loot_weights()
/// @returns {Bool}
function selftest_loot_weights() {
    var _w = loot_rarity_weights({ rarity_cap: "rare" }, loot_ctx({ rank: "elite" }));
    assert_eq(_w[0], 7000, "common is not multiplied");
    assert_eq(_w[1], 6600, "elite x3");
    assert_eq(_w[3], 0, "capped at rare");
    var _l = loot_rarity_weights({}, loot_ctx({ luck: 20 }));
    assert_true(abs(_l[2] - 660) < 0.001, "luck raises rare+");
    return true;
}

/// @function selftest_loot_pity()
/// @returns {Bool}
function selftest_loot_pity() {
    selftest__loot_run(function() {
        var _t = { id: "x", rarity_cap: "epic", pity: { key: "t" }, rarity_weights: { common: 1 } };
        var _ctx = loot_ctx({ stream: rng_stream_create("t", 7) });
        var _rare = 0, _epic = 0;
        for (var _i = 1; _i <= 240; _i++) {
            var _o = loot_rarity_order(loot__roll_rarity(_t, undefined, _ctx));
            _rare = (_o >= 2) ? 0 : _rare + 1;
            _epic = (_o >= 3) ? 0 : _epic + 1;
            assert_true(_rare < loot_pity_limit("rare"), "rare pity");
            assert_true(_epic < loot_pity_limit("epic"), "epic pity");
        }
    });
    return true;
}

/// @function selftest_loot_tables()
/// @returns {Bool}
/// Every table rolls; guaranteed gold is there; the force raises gear.
function selftest_loot_tables() {
    selftest__loot_run(function() {
        var _ctx = loot_ctx({ level: 5, stream: rng_stream_create("t", 11) });
        var _ids = data_ids("loot_tables");
        for (var _i = 0; _i < array_length(_ids); _i++) loot_roll(_ids[_i], _ctx);
        var _c = loot_roll("chest_t1", _ctx);
        assert_true(_c.gold >= 5, "guaranteed gold");
        assert_true(array_length(_c.stacks) >= 1, "chest items");
        loot_force("rare");
        var _g = loot_roll("pool_gear_low", _ctx);
        assert_true(loot_rarity_order(_g.stacks[0].rarity) >= 2, "forced rare");
    });
    return true;
}

/// @function selftest_loot_cull()
/// @returns {Bool}
function selftest_loot_cull() {
    assert_eq(loot_despawn_seconds("common", false, false), 120, "common despawn");
    assert_eq(loot_despawn_seconds("epic", false, false), -1, "epic stays");
    assert_eq(loot_despawn_seconds("common", false, true), 1800, "player drop");
    selftest__loot_run(function() {
        var _first = loot_world_add(item_create("bandage", 1), "selftest", 0, 0);
        loot_world_add(item_create("iron_sword", 1, { rarity: "epic" }), "selftest", 0, 0);
        var _cap = data_bal("loot.world_cap", 300);
        for (var _i = 0; _i < _cap; _i++) loot_world_add(item_create("linen_cloth", 1), "selftest", 0, 0);
        assert_eq(loot_world_count(), _cap, "capped");
        assert_eq(loot__index_of(_first.wid), -1, "oldest common went first");
        assert_eq(loot_world_items()[0].stack.def_id, "iron_sword", "epic kept");
    });
    return true;
}

/// @function selftest_loot_chest()
/// @returns {Bool}
function selftest_loot_chest() {
    selftest__loot_run(function() {
        var _b = loot__box("selftest_chest", "chest_t2", "selftest", 0, 0, false);
        var _x = loot_chest_contents(_b, 99);
        loot_state_set(undefined);
        var _y = loot_chest_contents(_b, 99);
        assert_eq(_x.gold, _y.gold, "same gold");
        assert_eq(array_length(_x.stacks), array_length(_y.stacks), "same count");
        for (var _i = 0; _i < array_length(_x.stacks); _i++) {
            assert_eq(_x.stacks[_i].def_id, _y.stacks[_i].def_id, "same item");
            assert_eq(_x.stacks[_i].rarity, _y.stacks[_i].rarity, "same rarity");
        }
    });
    return true;
}

/// @function selftest_loot_save()
/// @returns {Bool}
function selftest_loot_save() {
    selftest__loot_run(function() {
        loot_filter_set("rare");
        loot_world_add(item_create("bandage", 3), "selftest", 10, 20);
        loot_world_add(undefined, "selftest", 30, 40, false, 12);
        var _d = json_parse(json_stringify(loot__save()));
        loot_clear();
        loot__load(_d, undefined);
        assert_eq(loot_world_count(), 2, "two world items");
        assert_eq(loot_world_items()[0].stack.count, 3, "count kept");
        assert_eq(loot_world_items()[1].gold, 12, "gold kept");
        assert_eq(loot_filter_get(), "rare", "filter kept");
    });
    return true;
}
