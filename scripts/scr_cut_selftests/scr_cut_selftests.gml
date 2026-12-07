// scr_cut_selftests (IDE folder Story) — Step 37 selftests (`selftest cut`). Runs are headless: actors live on
// ACTOR_SELFTEST_MAP, nothing touches camera, clock, weather or saves; flags, quests and daggers are restored.

#macro CUTST_ITEM "rusty_dagger"

/// @function selftest_register_cut()
function selftest_register_cut() {
    selftest_register("cut.expr_table", selftest_cut_expr);
    selftest_register("cut.expr_errors", selftest_cut_expr_errors);
    selftest_register("cut.flags_save", selftest_cut_flags);
    selftest_register("cut.scripts_cover_ops", selftest_cut_scripts);
    selftest_register("cut.validator", selftest_cut_validator);
    selftest_register("cut.natural_run", selftest_cut_run);
    selftest_register("cut.skip_equivalence", selftest_cut_skip);
    selftest_register("cut.save_resume", selftest_cut_resume);
    selftest_register("cut.rewind_undo", selftest_cut_rewind);
    selftest_register("cut.abort_missing", selftest_cut_abort);
    selftest_register("cut.run_limits", selftest_cut_limits);
    selftest_register("cut.ctx_remove", selftest_cut_ctx);
}

function selftest__cut_begin() {
    var _st = { story: story__save(), quests: global.__cut.quests, quest_fn: global.__cut.quest_fn, items: inv_count_def(inv_backpack(), CUTST_ITEM) };
    global.__cut.quest_fn = undefined;      // Step 39: start_quest only queues here, no real quest starts
    story__load(undefined, {});
    global.__cut.quests = [];
    return _st;
}

function selftest__cut_end(_st) {
    var _l = global.__cut.runs;
    for (var _i = array_length(_l) - 1; _i >= 0; _i--) if (_l[_i].headless) cut__finish(_l[_i], false, true);
    var _extra = inv_count_def(inv_backpack(), CUTST_ITEM) - _st.items;
    if (_extra > 0) inv_remove_def(inv_backpack(), CUTST_ITEM, _extra);
    story__load(_st.story, {});
    global.__cut.quests = _st.quests;
    global.__cut.quest_fn = _st.quest_fn;
    actor__destroy_map_now(ACTOR_SELFTEST_MAP);
}

/// Ticks a headless run until it ends or until stop(run) is true. Returns the ticks used.
function selftest__cut_drive(_R, _stop = undefined) {
    var _n = 0;
    while (_R.alive && _n < 6000) {
        if (_stop != undefined && _stop(_R)) break;
        cut__tick_run(_R);
        actor_flush_destroyed();
        _n += 1;
    }
    assert_true(_n < 6000, "the run ends");
    return _n;
}

function selftest_cut_expr() {
    var _st = selftest__cut_begin();
    story_flag_set("t_yes", true);
    story_flag_set("t_word", "abc");
    story_var_set("t_n", 7);
    var _rows = [
        ["1 + 2 * 3", 7], ["(1 + 2) * 3", 9], ["10 / 4", 2.5], ["10 - 2 - 3", 5], ["-3 + 5", 2], ["!true", false], ["!0", true],
        ["true && false", false], ["true || false", true], ["1 < 2", true], ["2 <= 2", true], ["3 > 4", false], ["4 >= 5", false],
        ["1 == 1", true], ["1 != 1", false], ["'a' == \"a\"", true], ["'a' != 'b'", true], ["'ab' == 'a' + 'b'", true], ["'1' == 1", false],
        ["1 < 2 && 2 < 3", true], ["1 == 2 || 3 == 3 && 4 == 4", true], ["false && 1 / 0 > 0", false], ["true || 1 / 0 > 0", true],
        ["flag('t_yes')", true], ["flag('t_unset')", false], ["flag('t_word') == 'abc'", true], ["var('t_n') + 1", 8], ["var('t_unset')", 0],
        ["$choice == 2", true], ["$missing", 0], ["level() >= 1", true], ["quest_state('x') == 'locked'", true], ["rep('empire')", 0],
        ["has_item('no_such_item')", false], ["time_hour() >= 0 && time_hour() < 24", true], ["((((1))))", 1], ["2.5 * 2", 5]
    ];
    var _vars = { choice: 2 };
    for (var _i = 0; _i < array_length(_rows); _i++) assert_eq(story_expr_eval(_rows[_i][0], _vars, "selftest"), _rows[_i][1], _rows[_i][0]);
    var _parses = global.__expr.parses;
    story_expr_eval("1 + 2 * 3");
    assert_eq(global.__expr.parses, _parses, "compiled once");
    selftest__cut_end(_st);
    return true;
}

function selftest_cut_expr_errors() {
    var _bad = ["", "1 +", "(1", "1 2", "foo()", "level", "level(1)", "has_item()", "'abc", "1 ~ 2", "$", "a && b",
        "((((((((((((((((((((1))))))))))))))))))))", string_repeat("1+", 200) + "1"];
    for (var _i = 0; _i < array_length(_bad); _i++) {
        var _c = story_expr_compile(_bad[_i]);
        assert_true(!_c.ok && _c.error != "" && _c.pos > 0, "rejected with a position: " + _bad[_i]);
    }
    assert_eq(story_expr_compile("1 ~ 2").pos, 3, "position of the bad character");
    assert_eq(story_expr_compile("true && nope()").pos, 9, "position of the unknown function");
    assert_true(story_expr_test(""), "an empty condition holds");
    return true;
}

function selftest_cut_flags() {
    var _st = selftest__cut_begin();
    story_flag_set("t_a", "x");
    story_var_set("t_b", 3);
    var _text = json_stringify(story__save());
    story__load(undefined, {});
    assert_eq(story_flag_get("t_a"), false, "new game clears");
    story__load(json_parse(_text), {});
    assert_eq(story_flag_get("t_a"), "x", "flag restored");
    assert_eq(story_var_get("t_b"), 3, "variable restored");
    story__load({}, {});
    assert_eq(array_length(story_flag_names()), 0, "the old empty `flags` section loads");
    selftest__cut_end(_st);
    return true;
}

function selftest__cut_ops_in(_list, _seen) {
    for (var _i = 0; _i < array_length(_list); _i++) {
        var _c = _list[_i];
        _seen[$ _c.op] = true;
        if (_c.op == "branch") { selftest__cut_ops_in(_c.a[$ "then"], _seen); selftest__cut_ops_in(_c.a[$ "else"], _seen); }
        if (_c.op == "choice") for (var _o = 0; _o < array_length(_c.a.options); _o++) selftest__cut_ops_in(_c.a.options[_o].run, _seen);
        if (_c.op == "parallel") for (var _t = 0; _t < array_length(_c.a.tracks); _t++) selftest__cut_ops_in(_c.a.tracks[_t], _seen);
    }
}

function selftest_cut_scripts() {
    var _a = cut_script("test_scene"), _b = cut_script("test_sub");
    assert_true(_a != undefined && _b != undefined, "test_scene and test_sub load");
    var _seen = {};
    selftest__cut_ops_in(_a.tracks.main, _seen);
    selftest__cut_ops_in(_b.tracks.main, _seen);
    var _ops = variable_struct_get_names(global.__cut.ops);
    for (var _i = 0; _i < array_length(_ops); _i++) {
        if (global.__cut.ops[$ _ops[_i]].extra) continue;          // Step 40: story ops are covered by `selftest prologue`
        assert_true(_seen[$ _ops[_i]] == true, "the test scenes use " + _ops[_i]);
    }
    var _marks = ["test_a", "test_b", "test_meet_a", "test_meet_b", "test_center", "test_reach", "test_foe", "test_start"];
    for (var _m = 0; _m < array_length(_marks); _m++) assert_true(world_marker("overworld", _marks[_m]) != undefined, "marker " + _marks[_m]);
    return true;
}

function selftest__cut_errors_of(_cmds) {
    var _errs = [];
    cut_compile({ id: "t", tracks: { main: _cmds } }, "t", "selftest", _errs);
    return array_length(_errs);
}

function selftest_cut_validator() {
    assert_eq(selftest__cut_errors_of([{ op: "wait", s: 1 }]), 0, "a good script");
    assert_true(selftest__cut_errors_of([{ op: "dance" }]) > 0, "unknown op");
    assert_true(selftest__cut_errors_of([{ op: "wait" }]) > 0, "missing field");
    assert_true(selftest__cut_errors_of([{ op: "wait", s: 1, sec: 2 }]) > 0, "misspelt field");
    assert_true(selftest__cut_errors_of([{ op: "parallel", tracks: [[{ op: "checkpoint", id: "a" }]] }]) > 0, "checkpoint inside parallel");
    assert_true(selftest__cut_errors_of([{ op: "checkpoint" }]) > 0, "checkpoint without id");
    assert_true(selftest__cut_errors_of([{ op: "set_flag", key: "" }]) > 0, "empty name");
    assert_true(selftest__cut_errors_of([{ op: "wait_defeat", targets: [] }]) > 0, "interactive wait without hint");
    assert_true(selftest__cut_errors_of([{ op: "wait_until", cond: "1 +", hint: "h" }]) > 0, "bad condition");
    assert_true(selftest__cut_errors_of([{ op: "camera", mode: "zoom", zoom: 1.5 }]) > 0, "fractional zoom");
    assert_true(selftest__cut_errors_of([{ op: "move_actor", actor: "a", to: "over there" }]) > 0, "bad position");
    return true;
}

/// What a finished run leaves behind, as one comparable string plus positions.
function selftest__cut_result(_R, _items0) {
    var _s = json_stringify([story_flag_get("test.choice"), story_flag_get("test.had_dagger"), story_var_get("test_sub_runs"),
        global.__cut.quests, inv_count_def(inv_backpack(), CUTST_ITEM) - _items0]);
    return { text: _s, cast: _R.final };
}

function selftest__cut_clear() {
    story__load(undefined, {});
    global.__cut.quests = [];
    actor__destroy_map_now(ACTOR_SELFTEST_MAP);
}

function selftest_cut_run() {
    var _st = selftest__cut_begin();
    var _R = cut_play("test_scene", { headless: true });
    assert_true(_R != undefined, "starts");
    selftest__cut_drive(_R);
    assert_eq(story_flag_get("test.choice"), "a", "default choice");
    assert_eq(story_var_get("test_sub_runs"), 1, "the called script ran with its argument");
    assert_eq(inv_count_def(inv_backpack(), CUTST_ITEM), _st.items, "dagger given then taken");
    assert_true(array_contains(global.__cut.quests, "test_quest"), "quest queued");
    assert_eq(array_length(_R.held), 0, "no actor left under control");
    actor_flush_destroyed();
    assert_eq(array_length(actor_list_map(ACTOR_SELFTEST_MAP)), 0, "cast despawned");
    selftest__cut_clear();
    var _R2 = cut_play("test_scene", { headless: true, auto_choice: 1 });
    selftest__cut_drive(_R2);
    assert_eq(story_flag_get("test.choice"), "b", "second choice takes the other branch");
    selftest__cut_end(_st);
    return true;
}

function selftest_cut_skip() {
    var _st = selftest__cut_begin();
    var _R = cut_play("test_scene", { headless: true });
    selftest__cut_drive(_R);
    var _want = selftest__cut_result(_R, _st.items);
    var _count = _R.executed;
    for (var _k = 0; _k <= _count; _k++) {
        selftest__cut_clear();
        var _S = cut_play("test_scene", { headless: true });
        while (_S.alive && _S.executed < _k) { cut__tick_run(_S); actor_flush_destroyed(); }
        if (_S.alive) cut_skip(_S);
        assert_true(!_S.alive, "skip at " + string(_k) + " ends the run");
        var _got = selftest__cut_result(_S, _st.items);
        assert_eq(_got.text, _want.text, "flags / items / quests after skipping at " + string(_k));
        assert_eq(array_length(_got.cast), array_length(_want.cast), "cast after skipping at " + string(_k));
        for (var _i = 0; _i < array_length(_want.cast); _i++) {
            var _a = _got.cast[_i], _b = _want.cast[_i];
            assert_true(_a.slot == _b.slot && _a.alive == _b.alive, _b.slot + " alive after skipping at " + string(_k));
            if (_a.alive) assert_true(point_distance(_a.x, _a.y, _b.x, _b.y) <= TILE, _b.slot + " position after skipping at " + string(_k));
        }
    }
    selftest__cut_end(_st);
    return true;
}

function selftest__cut_at_trial(_R) {
    return _R.main.cur != undefined && _R.main.cur.op == "wait_reach";
}

function selftest_cut_resume() {
    var _st = selftest__cut_begin();
    var _R = cut_play("test_scene", { headless: true });
    selftest__cut_drive(_R, selftest__cut_at_trial);
    assert_eq(_R.snap.name, "cp_trial", "checkpoint reached");
    assert_true(_R.save_ok, "saving is allowed at the checkpoint");
    var _text = json_stringify(cut__save_data(_R));
    cut__finish(_R, false, true);
    actor_flush_destroyed();
    var _R2 = cut__resume(json_parse(_text), true);
    assert_true(_R2 != undefined, "resumes");
    assert_true(cut_actor(_R2, "warden") != undefined && cut_actor(_R2, "foe") != undefined, "cast re-placed");
    selftest__cut_drive(_R2, selftest__cut_at_trial);
    assert_eq(_R2.main.cur.op, "wait_reach", "continues with the command after the checkpoint");
    selftest__cut_drive(_R2);
    assert_true(cut__resume({ script: "no_such", checkpoint: "x", snap: {} }, true) == undefined, "a vanished script is refused");
    selftest__cut_end(_st);
    return true;
}

function selftest_cut_rewind() {
    var _st = selftest__cut_begin();
    var _R = cut_play("test_scene", { headless: true });
    selftest__cut_drive(_R, selftest__cut_at_trial);
    array_push(_R.undo, { kind: "flag", key: "t_after", was: undefined });
    story_flag_set("t_after", true);
    cut__undo(_R);
    cut__rewind(_R);
    actor_flush_destroyed();
    assert_eq(story_flag_get("t_after"), false, "changes after the checkpoint are undone");
    assert_eq(story_flag_get("test.choice"), "a", "changes before it stay");
    assert_eq(_R.main.frames[0].i, _R.script.checkpoints.cp_trial, "back at the checkpoint");
    assert_eq(array_length(actor_list_map(ACTOR_SELFTEST_MAP)), 4, "warden, clerk, foe and the stand-in hero, none twice");
    selftest__cut_end(_st);
    return true;
}

function selftest_cut_abort() {
    var _st = selftest__cut_begin();
    var _R = cut_play("test_scene", { headless: true });
    repeat (5) cut__tick_run(_R);
    cut_abort(_R, "selftest");
    actor_flush_destroyed();
    assert_true(!_R.alive, "aborted");
    assert_eq(array_length(_R.held), 0, "control released");
    assert_eq(array_length(actor_list_map(ACTOR_SELFTEST_MAP)), 0, "cast despawned");
    // a missing actor: skip goes on, abort ends the run
    var _expected = assert_expected_count();
    log_set_expected(true);
    var _modes = ["skip", "abort"];
    for (var _i = 0; _i < 2; _i++) {
        var _errs = [];
        var _S = cut_compile({ id: "t", on_missing: _modes[_i], tracks: { main: [
            { op: "face", actor: "nobody", to: "down" }, { op: "set_flag", key: "t_after_missing" }] } }, "t", "selftest", _errs);
        global.__cut.scripts[$ "t_missing"] = _S;
        _S.name = "t_missing";
        story__load(undefined, {});
        var _M = cut_play("t_missing", { headless: true });
        selftest__cut_drive(_M);
        assert_eq(story_flag_get("t_after_missing"), _i == 0, "on_missing " + _modes[_i]);
        variable_struct_remove(global.__cut.scripts, "t_missing");
    }
    log_set_expected(false);
    assert_eq(assert_expected_count() - _expected, 2, "each missing actor asserts once");
    selftest__cut_end(_st);
    return true;
}

function selftest_cut_limits() {
    var _amb = { name: "a", headless: false, locking: false }, _lock = { name: "l", headless: false, locking: true };
    assert_eq(cut__can_start([], true), "", "first locking run");
    assert_true(cut__can_start([_lock], true) != "", "second locking run refused");
    assert_eq(cut__can_start([_lock], false), "", "ambient next to a locking run");
    assert_eq(cut__can_start([_amb, _amb, _amb], false), "", "fourth ambient run");
    assert_true(cut__can_start([_amb, _amb, _amb, _amb], false) != "", "fifth ambient run refused");
    return true;
}

function selftest_cut_ctx() {
    input__test_begin();
    input_ctx_push(InputCtx.CUTSCENE, "t_cut");
    input_ctx_push(InputCtx.CONSOLE, "t_con");
    assert_true(input_ctx_remove("t_cut"), "removed from under another context");
    input__step();
    assert_eq(input_ctx_top_owner(), "t_con", "the context above stays");
    assert_eq(input_ctx_depth(), 2, "only one removed");
    assert_true(!input_ctx_remove("t_cut"), "nothing left to remove");
    input__test_end();
    return true;
}
