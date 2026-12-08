/// scr_craft_dev (IDE folder Debug) — Step 34 console commands and selftests. Docs: docs/systems/crafting.md.

/// @function craft_dev_init()
/// @description Boot, after craft_init and con_init.
function craft_dev_init() {
    con_register("craft", "craft <recipe> [n] [-f]: craft at once (-f ignores station and inputs)", craft_dev__cmd_craft,
        [{ name: "recipe", type: "string" }, { name: "n", type: "int", optional: true, def: 1 },
         { name: "flag", type: "string", optional: true, def: "" }]);
    con_register("recipes", "recipes [filter]: list recipes (* = known)", craft_dev__cmd_recipes,
        [{ name: "filter", type: "string", optional: true, def: "" }]);
    con_register("learnrecipe", "learnrecipe <id|all>", craft_dev__cmd_learn, [{ name: "id", type: "string" }]);
    con_register("skill", "skill <id> <level>: set a life skill", craft_dev__cmd_skill,
        [{ name: "id", type: "string" }, { name: "level", type: "int" }]);
    con_register("station", "station <type> [tier]: place a station next to you", craft_dev__cmd_station,
        [{ name: "type", type: "string" }, { name: "tier", type: "int", optional: true, def: 1 }]);
    con_register("craftq", "craftq <recipe> [n]: queue at the nearest fitting station", craft_dev__cmd_queue,
        [{ name: "recipe", type: "string" }, { name: "n", type: "int", optional: true, def: 1 }]);
    con_register("crafts", "crafts: queue, tray and skills of the nearest station", craft_dev__cmd_status);
    con_register("craftwait", "craftwait: wait until the nearest station is done", craft_dev__cmd_wait);
    con_register("craftcollect", "craftcollect: empty the nearest station's tray", craft_dev__cmd_collect);
    con_register("craftcancel", "craftcancel [job]: cancel a job (1 = first) and refund", craft_dev__cmd_cancel,
        [{ name: "job", type: "int", optional: true, def: 1 }]);
    con_register("repair", "repair <def_id>: repair it at the nearest workbench / anvil", craft_dev__cmd_repair,
        [{ name: "def_id", type: "string" }]);
    con_register("salvage", "salvage <def_id> [yes]: queue a salvage (yes confirms rare+)", craft_dev__cmd_salvage,
        [{ name: "def_id", type: "string" }, { name: "yes", type: "string", optional: true, def: "" }]);
    con_register("craftsim", "craftsim <recipe> <skill> <n>: quality histogram", craft_dev__cmd_sim,
        [{ name: "recipe", type: "string" }, { name: "skill", type: "int" }, { name: "n", type: "int" }]);
}

/// Prints "ok" or the reason of a craft_ result code.
function craft_dev__report(_why, _ok) {
    if (_why == "") con_ok(_ok);
    else con_error(T("craft.reason." + _why));
}

/// The station in reach a command acts on: one that has `field` set ("repair" / "salvage"), preferring one with a
/// job or something in the tray.
function craft_dev__station(_field = "") {
    var _types = data_ids("stations");
    var _best = undefined;
    for (var _i = 0; _i < array_length(_types); _i++) {
        if (_field != "" && !(data_row("stations", _types[_i])[$ _field] ?? false)) continue;
        var _st = craft_station_nearest(_types[_i]);
        if (_st == undefined) continue;
        if (array_length(_st.queue) > 0 || inv_used(_st.tray) > 0) return _st;
        _best ??= _st;
    }
    return _best;
}

function craft_dev__cmd_craft(_a) {
    var _r = craft_recipe(_a.recipe);
    if (_r == undefined) { con_error("no recipe '" + _a.recipe + "' (recipes)"); return; }
    if (actor_player_hero() == undefined) { con_error("no hero"); return; }
    var _why = craft_instant(_a.recipe, _a.n, craft_station_nearest(_r.station.type), _a.flag == "-f");
    craft_dev__report(_why, "crafted " + string(max(1, _a.n)) + " x " + _a.recipe);
}

function craft_dev__cmd_recipes(_a) {
    var _ids = data_ids("recipes");
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _r = craft_recipe(_ids[_i]);
        if (_a.filter != "" && string_pos(_a.filter, _ids[_i]) == 0 && _r.category != _a.filter) continue;
        var _in = "";
        for (var _k = 0; _k < array_length(_r.inputs); _k++) {
            var _e = _r.inputs[_k];
            var _what = (_e[$ "tag"] != undefined) ? "tag:" + _e.tag : _e.item;
            var _src = craft_sources(_e, 1);
            _in += " " + _what + " x" + string(_e.count) + ((array_length(_src) > 0) ? " [" + _src[0].id + "]" : " [no source]");
        }
        con_print((craft_known(_ids[_i]) ? "* " : "  ") + _ids[_i] + " @" + _r.station.type + ":" + _in);
    }
}

function craft_dev__cmd_learn(_a) {
    if (_a.id != "all") {
        if (craft_recipe(_a.id) == undefined) { con_error("no recipe '" + _a.id + "'"); return; }
        con_ok(craft_learn(_a.id) ? "learned " + _a.id : "already known");
        return;
    }
    var _ids = data_ids("recipes");
    var _n = 0;
    for (var _i = 0; _i < array_length(_ids); _i++) if (craft_learn(_ids[_i])) _n += 1;
    con_ok("learned " + string(_n) + " recipes");
}

function craft_dev__cmd_skill(_a) {
    if (!array_contains(stats_skill_ids(), _a.id)) { con_error("no skill '" + _a.id + "'"); return; }
    stats_skill_set(_a.id, _a.level);
    con_ok(_a.id + " level " + string(stats_skill_level(_a.id)));
}

function craft_dev__cmd_station(_a) {
    var _h = actor_player_hero();
    if (_h == undefined) { con_error("no hero"); return; }
    if (!data_has("stations", _a.type)) { con_error("no station type '" + _a.type + "'"); return; }
    var _spot = craft_free_spot(_h, _a.type);
    if (_spot == undefined) { con_error("no free tile next to you"); return; }
    var _st = craft_station_add(_a.type, _a.tier, _h.map_id, _spot.px, _spot.py);
    craft_world_dirty();
    con_ok(_a.type + " tier " + string(_st.tier) + " placed next to you");
}

function craft_dev__cmd_queue(_a) {
    var _r = craft_recipe(_a.recipe);
    if (_r == undefined) { con_error("no recipe '" + _a.recipe + "'"); return; }
    var _st = craft_station_nearest(_r.station.type);
    craft_dev__report(craft_queue(_st, _a.recipe, _a.n), "queued " + string(max(1, _a.n)) + " x " + _a.recipe);
}

function craft_dev__cmd_status(_a) {
    var _st = craft_dev__station();
    if (_st == undefined) { con_error("no station within reach (" + string(craft_station_count()) + " in the world)"); return; }
    craft_sync(_st);
    con_print(_st.type + " tier " + string(_st.tier) + ", " + string(array_length(_st.queue)) + " job(s)");
    for (var _i = 0; _i < array_length(_st.queue); _i++) {
        var _j = _st.queue[_i];
        con_print("  " + string(_i + 1) + ": " + ((_j.kind == "salvage") ? "salvage" : _j.recipe) + " left " + string(array_length(_j.units))
            + ", " + string(round(craft_job_progress(_j) * 100)) + "%, done in " + string(max(0, ceil(craft_job_finish(_j) - clock_total()))) + " min");
    }
    for (var _t = 0; _t < _st.tray.capacity; _t++) {
        var _s = inv_get(_st.tray, _t);
        if (_s != undefined) con_print("  tray: " + _s.def_id + " x" + string(_s.count) + " " + _s.quality);
    }
    var _ids = stats_skill_ids();
    for (var _k = 0; _k < array_length(_ids); _k++) {
        var _lv = stats_skill_level(_ids[_k]);
        if (_lv > 1 || stats_skill_xp(_ids[_k]) > 0) {
            con_print("  " + _ids[_k] + " " + string(_lv) + "  xp " + string(stats_skill_xp(_ids[_k])) + " / " + string(stats_skill_xp_next(_ids[_k], _lv)));
        }
    }
}

function craft_dev__cmd_wait(_a) {
    var _st = craft_dev__station();
    craft_dev__report((_st == undefined) ? "station" : craft_wait(_st), "waiting (close the console)");
}

function craft_dev__cmd_collect(_a) {
    var _st = craft_dev__station();
    craft_dev__report((_st == undefined) ? "station" : craft_collect(_st), "tray emptied into the backpack");
}

function craft_dev__cmd_cancel(_a) {
    var _st = craft_dev__station();
    craft_dev__report((_st == undefined) ? "station" : craft_cancel(_st, _a.job - 1), "cancelled and refunded");
}

function craft_dev__cmd_repair(_a) {
    var _id = item_resolve_id(_a.def_id);
    var _i = inv_find_def(inv_backpack(), _id);
    var _s = (_i >= 0) ? inv_get(inv_backpack(), _i) : undefined;
    for (var _e = 0; _e < EQUIP_N && _s == undefined; _e++) {
        var _q = equip_get(_e);
        if (_q != undefined && _q.def_id == _id) _s = _q;
    }
    if (_s == undefined) { con_error("you have no " + _id); return; }
    var _before = _s.dur;
    var _why = craft_repair(_s, craft_dev__station("repair"));
    craft_dev__report(_why, "durability " + string(_before) + " -> " + string(_s.dur) + " / " + string(item_def(_id).dur_max));
}

function craft_dev__cmd_salvage(_a) {
    var _i = inv_find_def(inv_backpack(), item_resolve_id(_a.def_id));
    if (_i < 0) { con_error("none in the backpack"); return; }
    craft_dev__report(craft_salvage(inv_backpack(), _i, craft_dev__station("salvage"), _a.yes == "yes"), "salvage queued (2 min)");
}

/// Quality counts of n rolls on a private stream (same stream every run).
function craft_dev__histogram(_r, _skill, _n) {
    var _stream = rng_stream_create("craftsim", 3434);
    var _count = { poor: 0, normal: 0, fine: 0, superior: 0, masterwork: 0 };
    repeat (_n) {
        var _q = craft_roll_quality(_r, _skill, _r.station.min_tier, 0, _stream);
        _count[$ _q] += 1;
    }
    return _count;
}

function craft_dev__cmd_sim(_a) {
    var _r = craft_recipe(_a.recipe);
    if (_r == undefined) { con_error("no recipe '" + _a.recipe + "'"); return; }
    var _n = clamp(_a.n, 1, 100000);
    var _h = craft_dev__histogram(_r, _a.skill, _n);
    var _ids = item_quality_ids();
    for (var _i = 0; _i < array_length(_ids); _i++) con_print("  " + _ids[_i] + " " + string_format(_h[$ _ids[_i]] * 100 / _n, 1, 1) + "%");
    con_ok(string(_n) + " rolls at skill " + string(_a.skill));
}

// =====================================================================================
// Selftests
// =====================================================================================

/// @function selftest_register_craft()
function selftest_register_craft() {
    selftest_register("craft.substitution", selftest_craft_substitution);
    selftest_register("craft.quality", selftest_craft_quality);
    selftest_register("craft.skill_xp", selftest_craft_skill);
    selftest_register("craft.queue", selftest_craft_queue);
    selftest_register("craft.cancel_refund", selftest_craft_cancel);
    selftest_register("craft.repair_salvage", selftest_craft_repair);
    selftest_register("craft.data", selftest_craft_data);
    selftest_register("craft.torch_campfire", selftest_craft_torch_fire);
    selftest_register("craft.recipe_book", selftest_craft_book);
}

/// A private inventory, crafting state, skill book and loot stream; time stands at minute 1000.
function selftest__craft_begin() {
    var _k = { inv: selftest__inv_begin(), craft: global.__craft.S, book: global.__skill.book,
        rng: rng_state_get(rng_get("loot")) };
    global.__craft.S = craft__state_new();
    global.__craft.S.known = { minor_healing_draught: true, leather_scrap_armor: true };   // taught in Greymoor (Step 42)
    global.__craft.test_now = 1000;
    global.__skill.book = {};
    return _k;
}

function selftest__craft_end(_k) {
    global.__craft.S = _k.craft;
    global.__craft.test_now = undefined;
    global.__skill.book = _k.book;
    rng_state_set(rng_get("loot"), _k.rng);
    selftest__inv_end(_k.inv);
    ui_toast_clear();
}

/// A station that is only used for its type and tier.
function selftest__craft_station(_type, _tier = 1) {
    return craft_station_add(_type, _tier, "@selftest", 0, 0);
}

/// @function selftest_craft_substitution()
/// @returns {Bool}
function selftest_craft_substitution() {
    var _k = selftest__craft_begin();
    selftest__inv_put(0, "bloodwort", 5);
    selftest__inv_put(1, "marsh_leaf", 1);
    selftest__inv_put(2, "marsh_leaf", 4);
    selftest__inv_put(3, "empty_vial", 3);
    inv_flag_toggle(inv_backpack(), 2, "fav");
    var _p = craft_plan("minor_healing_draught", 1);
    assert_eq(_p.made, 1, "one unit");
    assert_eq(_p.units[0][0].slot, 1, "cheapest herb first");
    assert_eq(_p.units[0][1].slot, 0, "then the next herb");
    assert_eq(craft_max("minor_healing_draught"), 3, "6 usable herbs and 3 vials");
    assert_eq(craft_plan("minor_healing_draught", 1, ["marsh_leaf"]).units[0][0].slot, 1, "a chosen herb may be a favourite");
    var _st = selftest__craft_station("alchemy_table");
    assert_eq(craft_queue(_st, "minor_healing_draught", 3), "", "queued");
    assert_eq(inv_backpack().slots[2].count, 4, "favourite untouched");
    assert_eq(craft_queue(_st, "minor_healing_draught", 1), "inputs", "nothing left");
    selftest__craft_end(_k);
    return true;
}

/// @function selftest_craft_quality()
/// @returns {Bool}
function selftest_craft_quality() {
    var _r = craft_recipe("bandage");
    var _low = craft_dev__histogram(_r, 1, 4000);
    assert_near(_low.poor / 40, 10, 4, "skill 1 poor %");
    assert_near((_low.fine + _low.superior + _low.masterwork) / 40, 5, 4, "skill 1 fine or better %");
    assert_eq(_low.masterwork, 0, "no masterwork at skill 1");
    var _high = craft_dev__histogram(_r, 60, 4000);
    assert_near(_high.poor / 40, 0, 4, "skill 60 poor %");
    assert_near((_high.fine + _high.superior + _high.masterwork) / 40, 78, 4, "skill 60 fine or better %");
    assert_near(_high.masterwork / 40, 2, 4, "skill 60 masterwork %");
    assert_eq(craft_quality_id(24.9), "poor", "below 25");
    assert_eq(craft_quality_id(25), "normal", "25");
    assert_eq(craft_quality_id(95), "masterwork", "95");
    return true;
}

/// @function selftest_craft_skill()
/// @returns {Bool}
function selftest_craft_skill() {
    var _k = selftest__craft_begin();
    assert_eq(stats_skill_xp_next("alchemy", 1), 12, "L1");
    assert_eq(stats_skill_xp_next("alchemy", 10), 301, "round(12 x 10^1.4)");
    assert_near(stats_skill_xp_mult(10, 10), 1, 0.001, "same level");
    assert_near(stats_skill_xp_mult(15, 10), 1, 0.001, "+5");
    assert_near(stats_skill_xp_mult(20, 10), 0.1, 0.001, "+10");
    assert_near(stats_skill_xp_mult(40, 10), 0.1, 0.001, "floor");
    assert_near(stats_skill_xp_mult(3, 10), 1.2, 0.001, "-7");
    assert_near(stats_skill_xp_mult(1, 30), 1.5, 0.001, "cap");
    assert_true(!craft_known("healing_draught"), "locked below alchemy 15");
    assert_eq(stats_skill_add_xp("alchemy", 12), 1, "one level");
    assert_eq(stats_skill_level("alchemy"), 2, "level 2");
    stats_skill_set("alchemy", 15);
    assert_true(craft_known("healing_draught"), "skill unlock");
    assert_true(craft_learn("herbal_salve") && craft_known("herbal_salve"), "learned");
    var _a = json_stringify(stats_skill__save());
    stats_skill__load(json_parse(_a), {});
    assert_eq(stats_skill_level("alchemy"), 15, "skills saved");
    selftest__craft_end(_k);
    return true;
}

/// @function selftest_craft_queue()
/// @returns {Bool}
function selftest_craft_queue() {
    var _k = selftest__craft_begin();
    selftest__inv_put(0, "linen_cloth", 10);
    var _st = selftest__craft_station("workbench", 2);
    assert_eq(craft_queue(_st, "bandage", 3), "", "queued");
    assert_eq(inv_count_def(inv_backpack(), "linen_cloth"), 4, "inputs taken now");
    var _j = _st.queue[0];
    assert_near(_j.unit_min, 4, 0.001, "5 min / 1.25");
    assert_near(craft_job_finish(_j), 1012, 0.001, "finish");
    global.__craft.test_now = 1006;
    assert_eq(craft_sync(_st), 1, "one unit done halfway");
    var _tray = inv_used(_st.tray);
    craft__load(json_parse(json_stringify(craft__save())), {});
    _st = global.__craft.S.stations[0];
    assert_true(array_length(_st.queue) == 1 && _st.queue[0].done == 1 && array_length(_st.queue[0].units) == 2, "job kept");
    assert_near(craft_job_finish(_st.queue[0]), 1012, 0.001, "same finish after loading");
    assert_eq(inv_used(_st.tray), _tray, "tray kept");
    global.__craft.test_now = 1012;
    assert_eq(craft_sync(_st), 2, "the rest");
    assert_eq(array_length(_st.queue), 0, "queue empty");
    assert_eq(craft_collect(_st), "", "collected");
    assert_eq(inv_count_def(inv_backpack(), "bandage"), 3, "three bandages");
    assert_true(stats_skill_level("leatherwork") > 1, "18 XP levels leatherwork");
    selftest__craft_end(_k);
    return true;
}

/// @function selftest_craft_cancel()
/// @returns {Bool}
function selftest_craft_cancel() {
    var _k = selftest__craft_begin();
    selftest__inv_put(0, "linen_cloth", 10);
    selftest__inv_put(1, "leather_scrap", 6);
    var _st = selftest__craft_station("workbench");
    assert_eq(craft_queue(_st, "bandage", 2), "", "first");
    assert_eq(craft_queue(_st, "bandage", 1), "", "more of the same");
    assert_true(array_length(_st.queue) == 1 && array_length(_st.queue[0].units) == 3, "joins the job");
    assert_eq(craft_queue(_st, "leather_scrap_armor", 1), "", "second job");
    assert_near(_st.queue[1].start, 1015, 0.001, "waits for the first");
    global.__craft.test_now = 1002;
    assert_eq(craft_cancel_unit(_st, _st.queue[0].units[0]), "", "cancel the item being made");
    assert_eq(inv_count_def(inv_backpack(), "linen_cloth"), 6, "its cloth is back");
    assert_near(craft_job_finish(_st.queue[0]), 1012, 0.001, "the next item starts from zero");
    assert_near(_st.queue[1].start, 1012, 0.001, "the next job moves up");
    assert_eq(craft_cancel(_st, 0), "", "cancel the whole job");
    assert_eq(inv_count_def(inv_backpack(), "linen_cloth"), 10, "100% back");
    assert_near(_st.queue[0].start, 1002, 0.001, "the armour starts now");
    assert_eq(craft_cancel(_st, 0), "", "cancel the other");
    assert_eq(inv_count_def(inv_backpack(), "leather_scrap"), 6, "all back");
    assert_eq(craft_cancel(_st, 0), "empty", "nothing left");
    selftest__craft_end(_k);
    return true;
}

/// @function selftest_craft_repair()
/// @returns {Bool}
function selftest_craft_repair() {
    var _k = selftest__craft_begin();
    var _s = selftest__inv_put(0, "rusty_dagger", 1);
    var _max = item_def("rusty_dagger").dur_max;
    item_dur_set(_s, round(_max * 0.4));
    assert_eq(craft_repair_units(_s), 3, "ceil(0.6 x 4)");
    assert_near(craft_repair_gain(100, 1, 40), 30, 0.001, "25% x (1 + 40/200)");
    var _st = selftest__craft_station("workbench");
    assert_eq(craft_repair(_s, _st), "no_material", "no metal");
    selftest__inv_put(1, "iron_ingot", 3);
    assert_eq(craft_repair(_s, _st), "", "repaired");
    assert_eq(_s.dur, _max, "full");
    assert_eq(inv_count_def(inv_backpack(), "iron_ingot"), 0, "3 units used");
    var _rare = selftest__inv_put(2, "rusty_dagger", 1, { ilvl: 12, rarity: "rare" });
    var _info = craft_salvage_info(_rare);
    assert_true(_info != undefined && _info.units > 0, "yields metal");
    assert_true(_info.units * item_def(_info.mat_id).value <= item_unit_value(_rare) * 0.5, "below the cap");
    inv_flag_toggle(inv_backpack(), 2, "lock");
    assert_eq(craft_salvage(inv_backpack(), 2, _st, true), "locked", "locked refused");
    inv_flag_toggle(inv_backpack(), 2, "lock");
    assert_eq(craft_salvage(inv_backpack(), 2, _st, false), "confirm", "rare asks");
    assert_eq(craft_salvage(inv_backpack(), 2, _st, true), "", "queued");
    global.__craft.test_now = 1002;
    assert_eq(craft_sync(_st), 1, "done after 2 minutes");
    assert_true(inv_count_def(_st.tray, _info.mat_id) == _info.units, "materials in the tray");
    var _ch = craft_salvage_info(item_create("bone_charm"));
    assert_true(_ch.units * item_def(_ch.mat_id).value <= craft__input_value("bone_charm"), "never above the inputs");
    selftest__craft_end(_k);
    return true;
}

/// @function selftest_craft_data()
/// @returns {Bool}
function selftest_craft_data() {
    var _ids = data_ids("recipes");
    assert_true(array_length(_ids) >= 9, "starter recipes");
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _r = craft_recipe(_ids[_i]);
        assert_true(data_has("stations", _r.station.type), _ids[_i] + " station");
        for (var _o = 0; _o < array_length(_r.outputs); _o++) assert_true(item_def(_r.outputs[_o].item) != undefined, _ids[_i] + " output");
        for (var _k = 0; _k < array_length(_r.inputs); _k++) assert_true(array_length(craft_sources(_r.inputs[_k])) > 0, _ids[_i] + " input without a source");
    }
    assert_true(tree_system_registered("crafting"), "crafting nodes are live");
    return true;
}

/// @function selftest_craft_torch_fire()
/// @returns {Bool}
function selftest_craft_torch_fire() {
    var _k = selftest__craft_begin();
    var _t = selftest__inv_put(0, "torch", 1);
    assert_eq(inv_use(inv_backpack(), 0), "", "lit");
    assert_true(_t.meta[$ "lit"] ?? false, "burning");
    global.__craft.test_now = 1100;
    assert_eq(craft_torch_left(_t), 620, "100 minutes burnt");
    assert_eq(inv_use(inv_backpack(), 0), "", "put out");
    global.__craft.test_now = 1500;
    assert_eq(craft_torch_left(_t), 620, "an unlit torch does not burn");
    inv_use(inv_backpack(), 0);
    global.__craft.test_now = 2120;
    craft__torch_tick();
    assert_true(inv_backpack().slots[0] == undefined, "burnt out and gone");
    selftest__inv_put(1, "campfire_kit", 1);
    assert_eq(inv_use(inv_backpack(), 1), "", "placed");
    assert_eq(craft_station_count(), 1, "one fire");
    var _st = craft_stations()[0];
    assert_true(_st.type == "cooking_fire" && _st.expires == 2600, "burns 8 game hours");
    craft__load(json_parse(json_stringify(craft__save())), {});
    assert_eq(craft_stations()[0].expires, 2600, "the remaining time is saved");
    global.__craft.test_now = 2600;
    craft__on_expire([_st.key], 2600, 0);
    assert_eq(craft_station_count(), 0, "gone");
    selftest__craft_end(_k);
    craft_world_dirty();
    return true;
}

/// @function selftest_craft_book()
/// @returns {Bool}
function selftest_craft_book() {
    var _k = selftest__craft_begin();
    var _list = [];
    ui_craft_visible("all", "", undefined, _list);
    assert_eq(array_length(_list), array_length(data_ids("recipes")), "all recipes listed");
    assert_true(!craft_known(_list[array_length(_list) - 1]) && craft_known(_list[0]), "locked ones last");
    ui_craft_visible("now", "", undefined, _list);
    assert_eq(array_length(_list), 0, "an empty backpack can craft nothing");
    selftest__inv_put(0, "linen_cloth", 2);
    ui_craft_visible("now", "", undefined, _list);
    assert_true(array_length(_list) == 1 && _list[0] == "bandage", "bandage is craftable");
    assert_true(string_pos("15", ui_craft_hint("healing_draught")) > 0, "skill hint");
    assert_near(ui_craft_quality_chance(craft_recipe("bandage"), 60, 1, "fine"), 78, 3, "estimate matches the rolls");
    var _st = selftest__craft_station("workbench");
    var _S = ui_craft_screen(_st.key);
    ui_push(_S);
    ui_flush();
    var _panel = _S.root.children[0];
    assert_true(_panel.ww <= 640 && _panel.wh <= 360, "fits 640x360 (" + string(_panel.ww) + "x" + string(_panel.wh) + ")");
    ui_pop(_S);
    ui_flush();
    selftest__craft_end(_k);
    return true;
}
