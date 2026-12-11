// scr_dlg_selftests (IDE folder Story) — Step 38 selftests (`selftest dlg`). Conversations are headless; test NPCs live
// on ACTOR_SELFTEST_MAP; flags, history and the story context are restored.

/// @function selftest_register_dlg()
function selftest_register_dlg() {
    selftest_register("dlg.sets_valid", selftest_dlg_sets);
    selftest_register("dlg.conditions", selftest_dlg_conditions);
    selftest_register("dlg.flag_scopes_save", selftest_dlg_flags);
    selftest_register("dlg.choice_effects_once", selftest_dlg_once);
    selftest_register("dlg.bark_limits", selftest_dlg_barks);
    selftest_register("dlg.history_cap", selftest_dlg_history);
    selftest_register("dlg.tokens", selftest_dlg_tokens);
    selftest_register("dlg.validator", selftest_dlg_validator);
}

function selftest__dlg_begin() {
    var _npc = actor_create("test_talker", ACTOR_SELFTEST_MAP, 64, 64);
    var _st = { story: story__save(), quest: quest__save(), quest_ids: global.__quest.ids, npc: (_npc == undefined) ? -1 : _npc.aid };
    story__load(undefined, {});
    quest__load(undefined, {});            // Step 39: no quest on offer, so no quest line changes the greeting here
    global.__quest.ids = [];
    assert_true(_st.npc >= 0, "test_talker spawns");
    return _st;
}

function selftest__dlg_end(_st) {
    dlg_end("selftest");
    story__load(_st.story, {});
    global.__quest.ids = _st.quest_ids;
    quest__load(_st.quest, {});
    actor__destroy_map_now(ACTOR_SELFTEST_MAP);
}

/// Index among the shown choices of the one with this text key, -1 if not shown.
function selftest__dlg_shown(_c, _key) {
    for (var _i = 0; _i < array_length(_c.open); _i++) {
        if (_c.set.nodes[$ _c.node].choices[_c.open[_i].index].text == _key) return _i;
    }
    return -1;
}

function selftest_dlg_sets() {
    var _ids = ["test_talker", "test_cut"];
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _doc = data_load_json("data/dialogue/" + _ids[_i] + ".json");
        var _errs = [];
        dlg_compile(_doc, _ids[_i], _errs);
        assert_eq(array_length(_errs), 0, _ids[_i] + " is valid: " + string(_errs));
    }
    return true;
}

function selftest_dlg_conditions() {
    var _st = selftest__dlg_begin();
    story_ctx_set(_st.npc, "");
    var _table = [
        ["trait('brave')", true], ["trait('greedy')", false], ["flag('test.a') == 0", true], ["var('nothing') == 0", true],
        ["level() >= 1", true], ["rep('commoners') == 0", true], ["quest_state('x') == 'locked'", true],
        ["has_item('no_such_item')", false], ["time_hour() >= 0 && time_hour() < 24", true], ["!flag('dlg.met')", true]
    ];
    for (var _i = 0; _i < array_length(_table); _i++) assert_eq(story_expr_test(_table[_i][0]), _table[_i][1], _table[_i][0]);
    var _b = { hated: -60, hostile: -30, wary: -10, friendly: 10, trusted: 40, revered: 70 };      // Step 52 bands
    var _bands = [[-90, "hated"], [-60, "hated"], [-59, "hostile"], [-30, "hostile"], [-29, "wary"], [-10, "wary"], [-9, "neutral"], [9, "neutral"], [10, "friendly"], [39, "friendly"], [40, "trusted"], [69, "trusted"], [70, "revered"]];
    for (var _k = 0; _k < array_length(_bands); _k++) assert_eq(dlg_band(_bands[_k][0], _b), _bands[_k][1], "band " + string(_bands[_k][0]));
    selftest__dlg_end(_st);
    return true;
}

function selftest_dlg_flags() {
    var _st = selftest__dlg_begin();
    story_flag_set("test.a", 1);
    story_ctx_set(_st.npc, "");
    story_flag_set("dlg.met", true);                      // declared with scope actor
    story_flag_set_in("town:mournvale", "test.b", true);
    story_ctx_set(-1, "");
    assert_eq(story_flag_get("dlg.met"), false, "an actor flag is not global");
    assert_eq(story_flag_get_in("actor:" + string(_st.npc), "dlg.met"), true, "it sits in the actor scope");
    var _text = json_stringify(story__save());
    story__load(undefined, {});
    assert_eq(story_flag_get("test.a"), 0, "new game gives the default");
    story__load(json_parse(_text), {});
    assert_eq(story_flag_get("test.a"), 1, "global restored");
    assert_eq(story_flag_get_in("actor:" + string(_st.npc), "dlg.met"), true, "actor scope restored");
    assert_eq(story_flag_get_in("town:mournvale", "test.b"), true, "town scope restored");
    var _v1 = story__migrate({ flags: { old_flag: "x" }, vars: { n: 3 } }, 1, {});
    story__load(_v1, {});
    assert_eq(story_flag_get("old_flag"), "x", "v1 flag survives");
    assert_eq(story_var_get("n"), 3, "v1 variable survives");
    assert_eq(array_length(story_scope_names()), 1, "v1 has only the global scope");
    selftest__dlg_end(_st);
    return true;
}

function selftest_dlg_once() {
    var _st = selftest__dlg_begin();
    var _c = dlg_start("test_talker", { npc: _st.npc, headless: true });
    assert_true(_c != undefined, "conversation starts");
    assert_eq(_c.node, "first", "first meeting");
    dlg_advance();
    assert_eq(_c.node, "hub", "reaches the hub");
    var _before = story_var_get("test_talker_tips");
    var _i = selftest__dlg_shown(_c, "dlg.test_talker.hub.tip");
    assert_true(_i >= 0, "the once choice is offered");
    assert_true(dlg_choose(_i), "picked");
    assert_eq(story_var_get("test_talker_tips"), _before + 1, "effect ran once");
    dlg_advance();
    assert_eq(_c.node, "hub", "back at the hub");
    assert_eq(selftest__dlg_shown(_c, "dlg.test_talker.hub.tip"), -1, "once choice is gone");
    assert_eq(story_var_get("test_talker_tips"), _before + 1, "not run again");
    var _lvl = selftest__dlg_shown(_c, "dlg.test_talker.hub.veteran");
    assert_true(_lvl >= 0, "the level choice is listed (greyed or open)");
    assert_eq(_c.open[_lvl].enabled, story_expr_test("level() >= 3"), "enabled follows the level");
    dlg_end("selftest");
    _c = dlg_start("test_talker", { npc: _st.npc, headless: true });
    assert_eq(_c.node, "hub", "the second talk greets differently");
    selftest__dlg_end(_st);
    return true;
}

function selftest_dlg_barks() {
    var _L = dlg_bark_limiter(45, 4);
    var _last_any = -1000, _last_by = [-1000, -1000, -1000, -1000], _count = 0;
    for (var _t = 0; _t < 600; _t += 0.25) {
        for (var _a = 0; _a < 4; _a++) {
            if (!dlg_bark_allowed(_L, _a, _t)) continue;
            assert_true(_t - _last_any >= 4, "global gap");
            assert_true(_t - _last_by[_a] >= 45, "per-NPC cooldown");
            dlg_bark_mark(_L, _a, _t);
            _last_any = _t;
            _last_by[_a] = _t;
            _count += 1;
        }
    }
    assert_true(_count >= 40 && _count <= 56, "4 NPCs in 10 minutes: " + string(_count));
    var _prev = -1;
    for (var _r = 0; _r < 200; _r++) {
        var _i = dlg_bark_line(3, _prev, rng_hash(_r, 1, 2));
        assert_true(_i >= 0 && _i < 3 && _i != _prev, "no back-to-back repeat");
        _prev = _i;
    }
    return true;
}

function selftest_dlg_history() {
    var _U = global.__dlgui;
    var _keep = _U.history;
    _U.history = [];
    for (var _i = 0; _i < 130; _i++) dlg_ui_history_add("n", string(_i));
    var _len = array_length(dlg_ui_history()), _first = dlg_ui_history()[0].text;
    _U.history = _keep;
    _U.hist_runs = undefined;
    assert_eq(_len, DLG_HISTORY_MAX, "capped");
    assert_eq(_first, "30", "oldest dropped first");
    return true;
}

function selftest_dlg_tokens() {
    var _st = selftest__dlg_begin();
    story_var_set("tok", 7);
    story_ctx_set(_st.npc, "");
    assert_eq(dlg_format("{var:tok}"), "7", "var token");
    assert_eq(dlg_format("{a} and {b}", { a: 1, b: "two" }), "1 and two", "plain args");
    assert_eq(dlg_format("x {bogus} y"), "x [bogus] y", "unknown token");
    assert_eq(dlg_format("{npc_name}"), dlg_actor_name(_st.npc), "npc name");
    assert_eq(dlg_format("{crowns}"), string(econ_gold()), "crowns");
    assert_eq(dlg_format("a { b"), "a { b", "an open brace stays");
    selftest__dlg_end(_st);
    return true;
}

function selftest__dlg_errors_of(_nodes) {
    var _errs = [];
    dlg_compile({ entry: "a", nodes: _nodes }, "t", _errs);
    return array_length(_errs);
}

function selftest_dlg_validator() {
    var _k = "dlg.test_talker.first";
    assert_eq(selftest__dlg_errors_of([{ id: "a", text: _k, "end": true }]), 0, "a good set");
    assert_true(selftest__dlg_errors_of([{ id: "a", text: _k, next: "nowhere" }]) > 0, "missing target");
    assert_true(selftest__dlg_errors_of([{ id: "a", text: _k }]) > 0, "dead end");
    assert_true(selftest__dlg_errors_of([{ id: "a", text: "no.such.key", "end": true }]) > 0, "unknown text key");
    assert_true(selftest__dlg_errors_of([{ id: "a", text: _k, "end": true }, { id: "a", text: _k, "end": true }]) > 0, "duplicate id");
    assert_true(selftest__dlg_errors_of([{ id: "a", text: _k, next: "b" }, { id: "b", text: _k, next: "a" }]) > 0, "loop without a choice");
    assert_true(selftest__dlg_errors_of([{ id: "a", text: _k, "end": true, effects: [{ type: "dance" }] }]) > 0, "unknown effect");
    assert_true(selftest__dlg_errors_of([{ id: "a", text: _k, choices: [{ text: _k, "if": "magic() > 1", next: "a" }] }]) > 0, "unknown function");
    return true;
}
