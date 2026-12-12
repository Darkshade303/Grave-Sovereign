// scr_npc_fallout_dev (IDE folder Debug) — Step 55 console: `grudge add|set`, `avengers`, `avengers due`, `fear`,
// `raise fallen`, and the `grudge.*` selftests (headless: every state they touch is put back).

/// @function npc_fallout_dev_init()
/// @description Boot, after npc_fallout_init and story_grudge_init.
function npc_fallout_dev_init() {
    con_register("grudge add", "grudge add <id>: put a name on the Grudge List", grudge_dev__add, [{ name: "who", type: "string" }]);
    con_register("grudge set", "grudge set <id> <alive|dead|exiled|hero|minion|other>: status, or settle it", grudge_dev__set,
        [{ name: "who", type: "string" }, { name: "to", type: "string" }]);
    con_register("grudge lead", "grudge lead <id> <town>: news of where they are", grudge_dev__lead,
        [{ name: "who", type: "string" }, { name: "town", type: "string" }]);
    con_register("avengers", "avengers: who is coming for the hero", grudge_dev__avengers);
    con_register("avengers due", "avengers due: every hunt on the road arrives now", grudge_dev__due);
    con_register("fear", "fear <town> [n]: show or set a town's fear (0..100)", grudge_dev__fear,
        [{ name: "town", type: "string" }, { name: "n", type: "int", optional: true, def: -1 }]);
    con_register("raise fallen", "raise fallen [corpse id]: raise a dead townsperson for free (needs the rite)", grudge_dev__raise,
        [{ name: "corpse", type: "int", optional: true, def: -1 }]);
}

function grudge_dev__add(_a) {
    if (story_grudge_add(_a.who)) con_ok(_a.who + " is on the list");
    else con_error("unknown grudge '" + _a.who + "'");
}

function grudge_dev__set(_a) {
    if (story_grudge_get(_a.who) == undefined) { con_error("not on the list: " + _a.who); return; }
    var _ok = array_contains(["hero", "minion", "other"], _a.to) ? story_grudge_resolve(_a.who, _a.to) : story_grudge_set_status(_a.who, _a.to);
    if (_ok) con_ok(_a.who + ": " + story_grudge_get(_a.who).status);
    else con_error("not possible (already settled, or unknown value)");
}

function grudge_dev__lead(_a) {
    if (story_grudge_get(_a.who) == undefined || town_get(_a.town) == undefined) { con_error("unknown grudge or town"); return; }
    story_grudge_lead(_a.who, _a.town, 0.8, "dev");
    con_ok("lead added");
}

function grudge_dev__avengers(_a) {
    var _L = npc_avenger_list();
    if (array_length(_L) == 0) { con_print("nobody is coming"); return; }
    for (var _i = 0; _i < array_length(_L); _i++) {
        var _A = _L[_i];
        var _w = npc_get(_A.leader);
        con_print(string(_A.id) + " " + ((_w == undefined) ? "?" : _w.name + " #" + string(_w.npc_id)) + " for " + _A.victim_name + ": " + _A.state
            + ", level " + string(_A.level) + ", party " + string(array_length(_A.ids)) + ", due in "
            + string_format(max(0, _A.due - clock_total()) / 1440, 1, 1) + " days" + (_A.hostile ? ", hostile" : ""));
    }
}

function grudge_dev__due(_a) {
    var _L = npc_avenger_list();
    var _n = 0;
    for (var _i = 0; _i < array_length(_L); _i++) if (_L[_i].state == "travel") { _L[_i].due = clock_total(); _n += 1; }
    con_ok(string(_n) + " arrive when you are outside a town");
}

function grudge_dev__fear(_a) {
    if (town_get(_a.town) == undefined) { con_error("no town '" + _a.town + "'"); return; }
    if (_a.n >= 0) npc_fear_set(_a.town, _a.n);
    con_ok("fear " + _a.town + ": " + string(npc_fear(_a.town)));
}

function grudge_dev__raise(_a) {
    var _h = actor_player_hero();
    if (_h == undefined) { con_error("needs a hero"); return; }
    var _uid = _a.corpse;
    if (_uid < 0) {
        var _L = corpse_npc_list();
        var _best = infinity;
        for (var _i = 0; _i < array_length(_L); _i++) {
            var _d = point_distance(_h.pos_x, _h.pos_y, _L[_i].px, _L[_i].py);
            if (_d < _best) { _best = _d; _uid = _L[_i].uid; }
        }
    }
    if (_uid < 0 || npc_fallen_block(_uid) == undefined) { con_error("no dead townsperson here (try `npc corpses`)"); return; }
    var _res = legion_raise_free(_h, _uid);
    if (_res == "raised") con_ok("raised");
    else con_error(spell_reason_text(_res));
}

// =====================================================================================
// Selftests
// =====================================================================================

/// @function selftest_register_grudge()
function selftest_register_grudge() {
    selftest_register("grudge.avenger_chance", grudge_test__chance);
    selftest_register("grudge.fear", grudge_test__fear);
    selftest_register("grudge.fallen_data", grudge_test__fallen);
    selftest_register("grudge.resolve_once", grudge_test__resolve);
    selftest_register("grudge.save_roundtrip", grudge_test__save);
    selftest_register("grudge.shop_closed", grudge_test__shop);
}

function grudge_test__chance() {
    assert_eq(npc_avenger_chance(0, false, false), 0, "no family, nobody comes");
    assert_near(npc_avenger_chance(100, false, false), 0.25, 0.001, "base");
    assert_near(npc_avenger_chance(100, true, false), 0.5, 0.001, "vengeful doubles");
    assert_near(npc_avenger_chance(100, false, true), 0.075, 0.001, "forgiving");
    assert_near(npc_avenger_chance(1000, true, false), 0.9, 0.001, "cap");
    return true;
}

function grudge_test__fear() {
    var _keep = npc_fallout_export();
    npc_fallout_reset();
    var _town = town_ids()[0];
    npc_fear_add(_town, 45);
    assert_eq(npc_fear(_town), 45, "added");
    assert_true(npc_fear_price_mult(_town) > 1, "prices up when wary");
    assert_eq(npc_fear_sight_mult(_town), 1, "no alert below 70");
    npc_fear_add(_town, 100);
    assert_eq(npc_fear(_town), 100, "capped");
    assert_true(npc_fear_sight_mult(_town) > 1, "alert when terrified");
    npc_fear_set(_town, 0);
    assert_eq(npc_fear(_town), 0, "gone");
    npc_fallout_import(_keep);
    return true;
}

/// Every class rises from a real actor def, keeps real abilities and has a tier inside 2..9.
function grudge_test__fallen() {
    var _cls = variable_struct_get_names(global.__npc.class_by);
    for (var _i = 0; _i < array_length(_cls); _i++) {
        var _row = npc_fallen_row({ cls: _cls[_i], level: 40 });
        assert_true(_row != undefined, "fallen.json row for " + _cls[_i]);
        if (_row == undefined) continue;
        var _D = actor_def(_row.raise.undead_def);
        assert_true(_D != undefined, "actor def " + _row.raise.undead_def);
        if (_D != undefined) for (var _k = 0; _k < array_length(_D.attacks); _k++) assert_true(combat_attack(_D.attacks[_k]) != undefined, "attack " + _D.attacks[_k]);
        var _ab = npc_fallen_abilities(_cls[_i], 100);
        for (var _a = 0; _a < array_length(_ab); _a++) assert_true(spell_def(_ab[_a]) != undefined, "ability " + _ab[_a]);
    }
    assert_eq(npc_fallen_tier(1, 0), 2, "floor");
    assert_eq(npc_fallen_tier(36, 1), 6, "level and class");
    assert_eq(npc_fallen_tier(100, 1), 9, "cap");
    return true;
}

function grudge_test__resolve() {
    var _keep = story_grudge__save();
    story_grudge_clear();
    story_grudge_add("grudge_butcher");
    var _e = story_grudge_get("grudge_butcher");
    _e.reward = { title_id: "", item_id: "", xp: 0, flag: "" };          // nothing is handed out by a test
    assert_true(story_grudge_resolve("grudge_butcher", "minion"), "settled");
    assert_true(!story_grudge_resolve("grudge_butcher", "hero"), "never twice");
    assert_eq(_e.status, "dead", "dead");
    assert_eq(_e.killed_by, "minion", "who");
    story_grudge__load(_keep, {});
    return true;
}

function grudge_test__save() {
    var _keep = story_grudge__save();
    story_grudge__load(undefined, {});
    story_grudge_add("grudge_marek");
    story_grudge_get("grudge_marek").last_known.town = "halvern";
    npc_fear_set("halvern", 33);
    global.__fallout.st.murders = 4;
    var _text = json_stringify(story_grudge__save());
    story_grudge__load(undefined, {});
    assert_eq(npc_fear("halvern"), 0, "a new game has no fear");
    story_grudge__load(json_parse(_text), {});
    assert_eq(story_grudge_get("grudge_marek").last_known.town, "halvern", "lead");
    assert_eq(npc_fear("halvern"), 33, "fear");
    assert_eq(npc_fallout_stats().murders, 4, "ledger");
    story_grudge__load(_keep, {});
    return true;
}

function grudge_test__shop() {
    var _keep = npc_fallout_export();
    npc_fallout_reset();
    global.__fallout.st.closed[$ "halvern|shopkeeper"] = clock_total() + 1440;
    assert_true(npc_fallout_closed("halvern", "shopkeeper"), "shut");
    assert_true(!npc_fallout_closed("halvern", "smith"), "only that trade");
    global.__fallout.st.closed[$ "halvern|shopkeeper"] = clock_total();
    assert_true(!npc_fallout_closed("halvern", "shopkeeper"), "opens again");
    npc_fallout_import(_keep);
    return true;
}
