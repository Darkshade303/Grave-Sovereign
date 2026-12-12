// scr_story_prologue_dev (IDE folder Debug) — Step 40 console (`prologue play|skip|state`, `grudges`, `pelt`,
// `unshackle`) and selftests (`selftest prologue`). Step 41 part B adds `raid`, `fire`, `burn mournvale`, `tutreset`.

/// @function story_prologue_dev_init()
/// @description Boot, after story_prologue_init.
function story_prologue_dev_init() {
    con_register("prologue play", "prologue play <rebirth|creation|cell|interrogation|sentence|march|gauntlet|gallows|raid|escape|awakening|all>", story_prologue_dev__play,
        [{ name: "beat", type: "string" }]);
    con_register("prologue skip", "prologue skip: the end state of the whole opening with defaults", story_prologue_dev__skip);
    con_register("prologue state", "prologue state: flags, trait, background, date", story_prologue_dev__state);
    con_register("grudges", "grudges: the Grudge List", story_prologue_dev__grudges);
    con_register("pelt", "pelt <n>: n things thrown at the hero (they all hit)", story_prologue_dev__pelt,
        [{ name: "n", type: "string", optional: true, def: "10" }]);
    con_register("unshackle", "unshackle: take the shackles off", story_prologue_dev__unshackle);
    con_register("raid story", "raid story: play the bandit raid (replays the opening up to it)", story_prologue_dev__raid);
    con_register("fire", "fire <n>: n fires around the hero, 0 puts them out", story_prologue_dev__fire,
        [{ name: "n", type: "string", optional: true, def: "6" }]);
    con_register("burn mournvale", "burn mournvale: Mournvale's buildings burn down", story_prologue_dev__burn);
    con_register("tutreset", "tutreset: show the prologue prompts again, one after another", story_prologue_dev__tutreset);
}

function story_prologue_dev__play(_a) {
    if (_a.beat == "creation") { ui_push(ui_charcreate_screen()); con_ok("character creation opened (Begin starts a new game)"); return; }
    var _beat = (_a.beat == "all") ? "rebirth" : _a.beat;
    if (story_prologue_play(_beat)) con_ok("prologue " + _beat + " (close the console to start it)");
    else con_error("prologue play: rebirth, creation, cell, interrogation, sentence, march, gauntlet, gallows, raid, escape, awakening or all (needs a hero)");
}

function story_prologue_dev__skip(_a) {
    if (story_prologue_skip_all()) con_ok("prologue complete: at the awakening, with dagger, bandages and Bone Shard");
    else con_error("prologue skip needs a hero in the world");
}

function story_prologue_dev__state(_a) {
    var _keys = ["started", "active", "stage", "background", "tobin_met", "corwin_met", "beat_1", "beat_2", "beat_3", "trait",
        "sentenced", "injured", "shackled", "march_done", "gauntlet_done", "gallows_done", "villager_turned_away",
        "raid_done", "escape_done", "first_kill", "mournvale_burned", "complete"];
    for (var _i = 0; _i < array_length(_keys); _i++) con_print("prologue." + _keys[_i] + " = " + string(story_flag_get("prologue." + _keys[_i])));
    var _h = actor_player_hero();
    if (_h != undefined) con_print("hp " + string(ceil(actor_get_hp(_h))) + " / " + string(actor_get_hp_max(_h)));
    con_print(clock_string() + " (day " + string(clock_day_index() - story_var_get("prologue.day0")) + " of the prologue)");
}

function story_prologue_dev__grudges(_a) {
    var _l = story_grudge_list();
    if (array_length(_l) == 0) { con_print("no grudges"); return; }
    for (var _i = 0; _i < array_length(_l); _i++) {
        var _e = _l[_i];
        con_print(T(_e.name) + " - " + T(_e.role) + " [" + _e.status + "]: " + T(_e.reason)
            + ((_e.damage_dealt > 0) ? " (" + string(_e.damage_dealt) + " hp)" : "")
            + ((_e.last_known.town != "") ? " - heard in " + _e.last_known.town + " " + string(round(_e.last_known.confidence * 100)) + "%" : "")
            + ((_e.killed_by != "") ? " - by " + _e.killed_by : "")
            + " {" + _e[$ "id"] + "}");
    }
}

function story_prologue_dev__pelt(_a) {
    var _h = actor_player_hero();
    if (_h == undefined) { con_error("pelt needs a hero"); return; }
    var _n = clamp(floor(real("0" + string_digits(_a.n))), 1, 200);
    var _floor = data_bal("prologue.pelt_floor", 0.25);
    var _thrown = 0;
    var _hits = 0;
    for (var _i = 0; _i < _n; _i++) {
        if (story_pelt_throw(-1, _h, true)) _thrown += 1;
        else { story_pelt_hit(-1, _h); _hits += 1; }          // the pool is full: apply the rest at once
    }
    con_ok(string(_thrown) + " in the air, " + string(_hits) + " applied at once; hp now " + string(ceil(actor_get_hp(_h)))
        + " (floor " + string(ceil(actor_get_hp_max(_h) * _floor)) + ")");
}

function story_prologue_dev__unshackle(_a) {
    story_flag_set("prologue.shackled", false);
    con_ok("shackles off");
}

function story_prologue_dev__raid(_a) {
    if (story_prologue_play("raid")) con_ok("the raid (close the console to start it)");
    else con_error("raid needs a hero in the world");
}

function story_prologue_dev__fire(_a) {
    var _n = clamp(floor(real("0" + string_digits(_a.n))), 0, RAID_ROOFS);
    if (_n == 0) { story_raid_reset(); con_ok("fires out"); return; }
    con_ok(string(story_raid_extra_fires(_n)) + " fires burning (overworld only)");
}

function story_prologue_dev__burn(_a) {
    story_flag_set("prologue.mournvale_burned", true);
    global.__fire.migrated = false;                          // Step 54: burn it again, then hand it to the plots
    con_ok("Mournvale burns (buildings change as their ground is loaded)");
}

function story_prologue_dev__tutreset(_a) {
    static _steps = ["equip", "move", "dodge", "attack", "cast"];
    static _next = 0;
    story_tutorial_show(_steps[_next]);
    con_ok("prompt '" + _steps[_next] + "' (run again for the next one)");
    _next = (_next + 1) mod array_length(_steps);
}

// =====================================================================================
// Selftests (headless: flags, variables and grudges are restored)
// =====================================================================================

/// @function selftest_register_prologue()
function selftest_register_prologue() {
    selftest_register("prologue.data", selftest_prologue_data);
    selftest_register("prologue.flag_graph", selftest_prologue_graph);
    selftest_register("prologue.skip_equivalence", selftest_prologue_skip);
    selftest_register("prologue.pelt_floor", selftest_prologue_pelt);
    selftest_register("prologue.modifiers", selftest_prologue_mods);
    selftest_register("prologue.grudge_save", selftest_prologue_grudge);
    selftest_register("prologue.replay", selftest_prologue_replay);
    selftest_register("prologue.gauntlet_rules", selftest_prologue_gauntlet);
    selftest_register("prologue.raid_rules", selftest_prologue_raid);
}

function selftest__prologue_scripts() {
    return ["prologue_rebirth", "prologue_cell", "prologue_interrogation", "prologue_sentence", "prologue_march",
        "prologue_gauntlet", "prologue_gallows", "prologue_raid", "prologue_escape", "prologue_awakening"];
}

function selftest__prologue_begin() {
    var _st = selftest__cut_begin();
    _st.grudge = story_grudge__save();
    story_grudge_clear();
    return _st;
}

function selftest__prologue_end(_st) {
    story_grudge__load(_st.grudge, {});
    selftest__cut_end(_st);
}

/// Every flag and grudge a run can leave behind, as one string.
function selftest__prologue_result() {
    var _keys = ["stage", "tobin_met", "corwin_met", "beat_1", "beat_2", "beat_3", "trait", "sentenced", "injured", "shackled", "march_done",
        "gauntlet_done", "gallows_done", "villager_turned_away",
        "raid_done", "escape_done", "first_kill", "mournvale_burned", "complete", "active"];
    var _out = [];
    for (var _i = 0; _i < array_length(_keys); _i++) array_push(_out, string(story_flag_get("prologue." + _keys[_i])));
    var _g = story_grudge_list();
    for (var _k = 0; _k < array_length(_g); _k++) array_push(_out, _g[_k][$ "id"]);
    return util_str_join(_out, ",");
}

function selftest__prologue_run(_id, _skip) {
    var _R = cut_play(_id, { headless: true });
    assert_true(_R != undefined, _id + " starts");
    if (_skip) cut_skip(_R);
    else selftest__cut_drive(_R);
    assert_true(!_R.alive, _id + " ends");
    actor_flush_destroyed();
    assert_eq(array_length(actor_list_map(ACTOR_SELFTEST_MAP)), 0, _id + " leaves no actors");
}

/// @function selftest_prologue_data()
/// @returns {Bool}
function selftest_prologue_data() {
    var _s = selftest__prologue_scripts();
    for (var _i = 0; _i < array_length(_s); _i++) assert_true(cut_script(_s[_i]) != undefined, _s[_i] + " loads");
    assert_true(dlg_set("prologue_tobin") != undefined && dlg_set("prologue_examine") != undefined, "dialogue sets load");
    assert_eq(array_length(story_prologue_backgrounds()), 3, "three backgrounds");
    var _defs = ["brother_corwin", "old_tobin", "inquisitor_vane", "ser_haldane", "halvern_guard", "halvern_citizen_a", "halvern_citizen_f",
        "emperor_solanus", "empress_ysolde", "court_archmage", "court_mage", "court_adviser_a", "summon_circle", "class_stone_necro"];
    for (var _d = 0; _d < array_length(_defs); _d++) assert_true(actor_def(_defs[_d]) != undefined, "actor def " + _defs[_d]);
    assert_true(world_marker("overworld", "mournvale_road_gate") != undefined, "the arrival marker");
    for (var _m = 1; _m <= 4; _m++) assert_true(world_marker("overworld", "march_stop_" + string(_m)) != undefined, "march stop " + string(_m));
    var _mv = ["mournvale_gate_w", "gauntlet_1", "gauntlet_6", "gallows_steps", "gallows_platform", "block", "raid_ridge",
        "key_guard", "key_drop", "axe_stump", "escape_west", "cairn", "awakening"];
    for (var _k = 0; _k < array_length(_mv); _k++) assert_true(world_marker("overworld", _mv[_k]) != undefined, "marker " + _mv[_k]);
    var _who = ["marek", "villager_butcher", "villager_bakers_wife", "villager_first_rock", "mournvale_villager_a", "mournvale_villager_h"];
    for (var _w = 0; _w < array_length(_who); _w++) assert_true(actor_def(_who[_w]) != undefined, "actor def " + _who[_w]);
    assert_true(world_marker("halvern_cells", "cell_wake") != undefined && world_marker("halvern_streets", "street_gate") != undefined, "scene markers");
    return true;
}

/// @function selftest_prologue_graph()
/// @returns {Bool}
function selftest_prologue_graph() {
    var _st = selftest__prologue_begin();
    var _s = selftest__prologue_scripts();
    var _next = ["prologue_cell", "prologue_interrogation", "prologue_sentence", "prologue_march", "prologue_gauntlet",
        "prologue_gallows", "prologue_raid", "prologue_escape", "prologue_awakening", ""];
    for (var _i = 0; _i < array_length(_s); _i++) {
        story_flag_set("prologue.stage", _s[_i]);
        selftest__prologue_run(_s[_i], false);
        assert_eq(string(story_flag_get("prologue.stage")), _next[_i], _s[_i] + " names the next beat");
    }
    assert_true(story_flag_get("prologue.corwin_met") && story_flag_get("prologue.sentenced") && story_flag_get("prologue.march_done"), "the beats set their flags");
    assert_eq(string(story_flag_get("prologue.trait")), "unbroken", "default replies are defiant");
    assert_true(story_grudge_get("brother_corwin") != undefined && story_grudge_get("inquisitor_vane") != undefined, "both grudges");
    assert_true(story_flag_get("prologue.gauntlet_done") && story_flag_get("prologue.gallows_done"), "Mournvale sets its flags");
    assert_eq(array_length(story_grudge_list()), 7, "seven names");
    assert_true(story_flag_get("prologue.raid_done") && story_flag_get("prologue.escape_done") && story_flag_get("prologue.first_kill"), "part B flags");
    assert_true(story_flag_get("prologue.complete") && !story_flag_get("prologue.active") && story_flag_get("prologue.mournvale_burned"), "the opening ends");
    selftest__prologue_end(_st);
    return true;
}

/// @function selftest_prologue_skip()
/// @returns {Bool}
function selftest_prologue_skip() {
    var _st = selftest__prologue_begin();
    var _s = selftest__prologue_scripts();
    for (var _i = 0; _i < array_length(_s); _i++) {
        story__load(undefined, {});
        story_grudge_clear();
        selftest__prologue_run(_s[_i], false);
        var _played = selftest__prologue_result();
        story__load(undefined, {});
        story_grudge_clear();
        selftest__prologue_run(_s[_i], true);
        assert_eq(selftest__prologue_result(), _played, _s[_i] + ": skip leaves the same state");
    }
    selftest__prologue_end(_st);
    return true;
}

/// @function selftest_prologue_pelt()
/// @returns {Bool}
function selftest_prologue_pelt() {
    assert_eq(combat_nonlethal_amount(100, 100, 2, 0.25), 2, "a normal hit");
    assert_eq(combat_nonlethal_amount(26, 100, 2, 0.25), 1, "clipped at the floor");
    assert_eq(combat_nonlethal_amount(25, 100, 2, 0.25), 0, "nothing at the floor");
    assert_eq(combat_nonlethal_amount(10, 100, 2, 0.25), 0, "nothing below it");
    var _hp = 100;
    for (var _i = 0; _i < 200; _i++) _hp -= combat_nonlethal_amount(_hp, 100, ceil(100 * 0.015), 0.25);
    assert_eq(_hp, 25, "200 hits stop at 25 percent");
    assert_true(!story_pelt_should_throw(true, 0, 56, 0), "standing still draws no throw");
    assert_true(story_pelt_should_throw(true, 60, 56, 0), "walking does");
    assert_true(!story_pelt_should_throw(false, 600, 56, 0), "out of range");
    assert_true(!story_pelt_should_throw(true, 600, 56, 0.5), "cooling down");
    return true;
}

/// @function selftest_prologue_mods()
/// @returns {Bool}
function selftest_prologue_mods() {
    var _st = selftest__prologue_begin();
    assert_eq(story_prologue_trait_of(["defiant", "defiant", "silent"]), "unbroken", "majority");
    assert_eq(story_prologue_trait_of(["silent", "begging", "silent"]), "cold_resolve", "majority 1 and 3");
    assert_eq(story_prologue_trait_of(["defiant", "begging", "begging"]), "survivors_instinct", "majority 2 and 3");
    assert_eq(story_prologue_trait_of(["defiant", "silent", "begging"]), "survivors_instinct", "a tie takes the third");
    var _a = actor_create("cut_actor_a", ACTOR_SELFTEST_MAP, 0, 0, { transient: true, no_nudge: true });
    var _hp = actor_get_hp_max(_a);
    var _rows = story_prologue_backgrounds();
    story_prologue_apply_mods(_a, story_prologue__row(_rows, "survivor"), "background");
    assert_near(actor_get_hp_max(_a), _hp + data_bal("prologue.bg_survivor_hp", 20), 0.01, "survivor adds health");
    story_prologue_apply_mods(_a, story_prologue__row(_rows, "survivor"), "background");
    assert_near(actor_get_hp_max(_a), _hp + data_bal("prologue.bg_survivor_hp", 20), 0.01, "applying twice does not stack");
    var _xp = actor_get_stat(_a, "spell_xp_mult");
    story_prologue_apply_mods(_a, story_prologue__row(_rows, "scholar"), "background");
    assert_near(actor_get_stat(_a, "spell_xp_mult"), _xp * data_bal("prologue.bg_scholar_xp", 1.1), 0.001, "scholar speeds spell XP");
    assert_near(actor_get_hp_max(_a), _hp, 0.01, "the old background is gone");
    var _dodge = actor_get_stat(_a, "dodge_cost_mult");
    story_prologue_apply_mods(_a, story_prologue__row(global.__prologue.traits, "survivors_instinct"), "trait");
    assert_near(actor_get_stat(_a, "dodge_cost_mult"), _dodge * data_bal("prologue.trait_survivor_dodge", 0.9), 0.001, "cheaper dodge");
    story_prologue_apply_mods(_a, story_prologue__row(global.__prologue.traits, "unbroken"), "trait");
    assert_near(actor_get_stat(_a, "cc_duration_mult"), data_bal("prologue.trait_unbroken_cc", 0.85), 0.001, "shorter stun and fear");
    selftest__prologue_end(_st);
    return true;
}

/// @function selftest_prologue_grudge()
/// @returns {Bool}
function selftest_prologue_grudge() {
    var _st = selftest__prologue_begin();
    story_grudge_add("brother_corwin");
    story_grudge_add("inquisitor_vane");
    story_grudge_add("brother_corwin");
    assert_eq(array_length(story_grudge_list()), 2, "no duplicates");
    assert_true(story_grudge_set_status("inquisitor_vane", "exiled"), "status changes");
    var _text = json_stringify(story_grudge__save());
    story_grudge_clear();
    story_grudge__load(json_parse(_text), {});
    assert_eq(array_length(story_grudge_list()), 2, "restored");
    assert_eq(story_grudge_get("inquisitor_vane").status, "exiled", "status restored");
    story_grudge__load(undefined, {});
    assert_eq(array_length(story_grudge_list()), 0, "a new game has none");
    selftest__prologue_end(_st);
    return true;
}

/// @function selftest_prologue_replay()
/// @returns {Bool}
function selftest_prologue_replay() {
    var _st = selftest__prologue_begin();
    var _items = inv_count_def(inv_backpack(), CUTST_ITEM);
    var _first = "";
    for (var _i = 0; _i < 3; _i++) {
        selftest__prologue_run("prologue_cell", false);
        if (_i == 0) _first = selftest__prologue_result();
        else assert_eq(selftest__prologue_result(), _first, "replay " + string(_i + 1) + " is identical");
    }
    assert_eq(array_length(story_grudge_list()), 1, "one grudge after three replays");
    assert_eq(inv_count_def(inv_backpack(), CUTST_ITEM), _items, "no items appear");
    selftest__prologue_end(_st);
    return true;
}

/// @function selftest_prologue_gauntlet()
/// @returns {Bool}
function selftest_prologue_gauntlet() {
    var _veg = ceil(100 * story_pelt_fraction(true, 0));
    var _rock = ceil(100 * story_pelt_fraction(true, PELT_ROCK));
    assert_eq(_veg, 2, "a vegetable takes 2 percent");
    assert_eq(_rock, 3, "a rock takes 3 percent");
    var _hp = 100;
    for (var _i = 0; _i < 100; _i++) _hp -= combat_nonlethal_amount(_hp, 100, _rock, 0.25);
    assert_eq(_hp, 25, "Mournvale stops at 25 percent too");
    var _acc = 0, _steps = 0;
    for (var _f = 0; _f < 120; _f++) { var _r = story_slowmo_step(_acc, 0.5); _acc = _r[1]; if (_r[0]) _steps += 1; }
    assert_eq(_steps, 60, "half speed steps every other frame");
    assert_true(!story_slowmo_step(0, 0)[0], "speed 0 freezes");
    var _st = selftest__prologue_begin();
    story_grudge_add("grudge_butcher");
    story_grudge_damage("grudge_butcher", 3);
    story_grudge_damage("grudge_butcher", 2);
    story_grudge__load(json_parse(json_stringify(story_grudge__save())), {});
    assert_eq(story_grudge_get("grudge_butcher").damage_dealt, 5, "damage survives a save");
    story_grudge__load({ entries: [{ status: "alive" }] }, {});
    assert_eq(array_length(story_grudge_list()), 0, "a row without an id is dropped");
    selftest__prologue_end(_st);
    return true;
}

/// @function selftest_prologue_raid()
/// @returns {Bool}
function selftest_prologue_raid() {
    assert_eq(story_raid_village_side(369, 1615), "", "the block is inside the village");
    assert_eq(story_raid_village_side(340, 1636), "west", "west of the gate");
    assert_eq(story_raid_village_side(405, 1630), "east", "beyond the east lane");
    assert_eq(story_raid_village_side(370, 1600), "north", "over the hill");
    assert_eq(story_raid_village_side(370, 1650), "south", "past the barns");
    assert_eq(story_raid_fire_mode("prologue_raid", true, false), 1, "the raid burns");
    assert_eq(story_raid_fire_mode("prologue_escape", true, true), 1, "still burning on the way out");
    assert_eq(story_raid_fire_mode("", false, true), 2, "smoke afterwards");
    assert_eq(story_raid_fire_mode("prologue_gallows", true, false), 0, "nothing before the arrows");
    var _acts = ["inventory", "move", "dodge", "primary", "hotbar_1", "hotbar_5"];
    var _steps = ["equip", "move", "dodge", "attack", "cast", "bandage"];
    for (var _i = 0; _i < array_length(_steps); _i++) {
        assert_eq(story_tutorial_action(_steps[_i]), _acts[_i], "binding of " + _steps[_i]);
        assert_true(input_action_label(_acts[_i], "kbm") != "", _acts[_i] + " has a key");
    }
    var _items = ["rusty_dagger", "bandage"];
    for (var _k = 0; _k < 2; _k++) assert_true(item_def(_items[_k]) != undefined, "item " + _items[_k]);
    var _defs = ["raid_guard", "raid_militia", "bandit_thug", "bandit_archer", "bandit_cutthroat"];
    for (var _d = 0; _d < array_length(_defs); _d++) assert_true(actor_def(_defs[_d]) != undefined, "actor def " + _defs[_d]);
    var _st = selftest__prologue_begin();
    story_flag_set("prologue.march_done", true);
    var _flags = ["gauntlet_done", "gallows_done", "raid_done", "escape_done"];
    var _owed = ["prologue_gauntlet", "prologue_gallows", "prologue_raid", "prologue_escape"];
    for (var _f = 0; _f < array_length(_flags); _f++) {
        assert_eq(story_prologue__owed(), _owed[_f], "a load restarts " + _owed[_f]);
        story_flag_set("prologue." + _flags[_f], true);
    }
    assert_eq(story_prologue__owed(), "prologue_awakening", "the last beat");
    story_flag_set("prologue.complete", true);
    assert_eq(story_prologue__owed(), "", "nothing after the end");
    selftest__prologue_end(_st);
    return true;
}
