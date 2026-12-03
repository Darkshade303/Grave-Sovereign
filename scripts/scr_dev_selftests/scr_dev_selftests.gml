// scr_dev_selftests (IDE folder Debug) — selftests for the Step 04 dev tools: console parser and execution,
// aliases, completion, profiler, counters and the selftest runner itself. Owner: Step 04.
// Tests that need a clean profiler / registry swap the global struct for a fresh one and restore it after.

/// @function selftest_register_dev()
/// @description Registers the Step 04 selftests and the manual-only demo.fail.
function selftest_register_dev() {
    selftest_register("con.tokenize_quotes", selftest_con_tokenize_quotes);
    selftest_register("con.split_commands", selftest_con_split_commands);
    selftest_register("con.two_word_match", selftest_con_two_word_match);
    selftest_register("con.type_errors", selftest_con_type_errors);
    selftest_register("con.alias_recursion", selftest_con_alias_recursion);
    selftest_register("con.completion", selftest_con_completion);
    selftest_register("prof.nesting", selftest_prof_nesting);
    selftest_register("prof.unmatched", selftest_prof_unmatched);
    selftest_register("dev.counters", selftest_dev_counters);
    selftest_register("selftest.runner", selftest_selftest_runner);
    selftest_register("demo.fail", selftest_demo_fail, true);
}

/// Last args a test command received.
function selftest__con_record(_a) {
    global.__st_con_args = _a;
}

/// True if any captured line contains `needle`.
function selftest__any_contains(_lines, _needle) {
    for (var _i = 0; _i < array_length(_lines); _i++) if (string_pos(_needle, _lines[_i]) > 0) return true;
    return false;
}

function selftest_con_tokenize_quotes() {
    var _t = con_tokenize("echo  \"a b\" c");
    assert_eq(_t.error, "", "no error");
    assert_eq(array_length(_t.tokens), 3, "three tokens");
    assert_eq(_t.tokens[1], "a b", "quoted words stay together");
    assert_eq(_t.tokens[2], "c", "plain token");
    var _e = con_tokenize("say \"x \\\"y\\\" z\"");
    assert_eq(_e.tokens[1], "x \"y\" z", "escaped quotes inside quotes");
    var _empty = con_tokenize("alias a \"\"");
    assert_eq(array_length(_empty.tokens), 3, "empty quoted string is a token");
    assert_eq(_empty.tokens[2], "", "empty token value");
    var _bad = con_tokenize("echo \"oops");
    assert_true(_bad.error != "", "unclosed quote is an error");
    assert_eq(con_quote("a\"b"), "\"a\\\"b\"", "con_quote escapes quotes");
    return true;
}

function selftest_con_split_commands() {
    var _p = con_split_commands("echo a; echo \"b;c\"");
    assert_eq(array_length(_p), 2, "two commands");
    assert_eq(string_trim(_p[1]), "echo \"b;c\"", "semicolon inside quotes kept");
    assert_eq(array_length(con_split_commands("echo plain")), 1, "no semicolon");
    return true;
}

function selftest_con_two_word_match() {
    con_register("zzt", "selftest one-word", selftest__con_record, [{ name: "rest", type: "string", optional: true, def: "", rest: true }]);
    con_register("zzt deep", "selftest two-word", selftest__con_record, [{ name: "v", type: "int", optional: true, def: 7 }]);
    var _r1 = con_resolve(["zzt", "deep", "3"]);
    var _r2 = con_resolve(["ZZT", "other"]);
    var _r3 = con_resolve(["nope_zz"]);
    con_unregister("zzt");
    con_unregister("zzt deep");
    assert_true(_r1 != undefined && _r1.cmd.name == "zzt deep" && _r1.first_arg == 2, "two-word name wins");
    assert_true(_r2 != undefined && _r2.cmd.name == "zzt" && _r2.first_arg == 1, "falls back to one word (case-insensitive)");
    assert_eq(_r3, undefined, "unknown command");
    selftest__assert_false(con_exists("zzt"), "unregistered");
    return true;
}

/// Assert helper: cond must be false.
function selftest__assert_false(_cond, _msg) {
    return assert_true(!_cond, _msg);
}

function selftest_con_type_errors() {
    con_register("zzt typed", "selftest typed args", selftest__con_record, [
        { name: "n", type: "int" },
        { name: "f", type: "float", optional: true, def: 1.5 },
        { name: "b", type: "bool", optional: true, def: false }
    ]);
    global.__st_con_args = undefined;
    con__capture_begin();
    var _e_bad = con_exec("zzt typed abc");
    var _lines_bad = con__capture_end();
    var _got_bad = global.__st_con_args;
    con__capture_begin();
    var _e_missing = con_exec("zzt typed");
    var _e_many = con_exec("zzt typed 1 2 on extra");
    var _e_float = con_exec("zzt typed 1 2.x");
    con__capture_end();
    global.__st_con_args = undefined;
    con__capture_begin();
    var _e_ok = con_exec("zzt typed -3 2.5 on");
    con__capture_end();
    var _good = global.__st_con_args;
    global.__st_con_args = undefined;
    con__capture_begin();
    con_exec("zzt typed 4");
    con__capture_end();
    var _defaults = global.__st_con_args;
    con_unregister("zzt typed");

    assert_eq(_e_bad, 1, "type error = 1 error");
    assert_eq(_got_bad, undefined, "command did not run on a type error");
    assert_true(selftest__any_contains(_lines_bad, "usage: zzt typed <n:int> [f:float] [b:bool]"), "usage line printed");
    assert_eq(_e_missing, 1, "missing argument");
    assert_eq(_e_many, 1, "too many arguments");
    assert_eq(_e_float, 1, "bad float");
    assert_eq(_e_ok, 0, "valid call");
    assert_eq(_good.n, -3, "int parsed");
    assert_near(_good.f, 2.5, 0.0000001, "float parsed");
    assert_eq(_good.b, true, "bool parsed");
    assert_near(_defaults.f, 1.5, 0.0000001, "optional default");
    assert_eq(_defaults.b, false, "optional bool default");
    return true;
}

function selftest_con_alias_recursion() {
    con_alias_set("zzloop", "zzloop", false);
    con_alias_set("zzhi", "echo zz hello", false);
    con__capture_begin();
    var _e_loop = con_exec("zzloop");
    var _e_hi = con_exec("zzhi");
    var _lines = con__capture_end();
    con_alias_set("zzloop", "", false);
    con_alias_set("zzhi", "", false);
    assert_eq(_e_loop, 1, "self-calling alias stops with one error");
    assert_true(selftest__any_contains(_lines, "recursion limit"), "recursion message printed");
    assert_eq(_e_hi, 0, "alias runs");
    assert_true(selftest__any_contains(_lines, "zz hello"), "alias output printed");
    assert_eq(con_alias_get("zzloop"), undefined, "alias removed");
    return true;
}

function selftest_con_completion() {
    con_register("zzq alpha", "selftest", selftest__con_record);
    con_register("zzq beta", "selftest", selftest__con_record);
    var _c1 = con_complete_candidates("zzq");
    var _c2 = con_complete_candidates("zzq b");
    var _c3 = con_complete_candidates("zzq ");
    var _c4 = con_complete_candidates("reload d");
    var _c5 = con_complete_candidates("he");
    con_unregister("zzq alpha");
    con_unregister("zzq beta");
    assert_eq(util_str_join(_c1.list, ","), "zzq", "first word completes once");
    assert_eq(util_str_join(_c2.list, ","), "beta", "second word by prefix");
    assert_eq(_c2.base, "zzq ", "base keeps the first word");
    assert_eq(util_str_join(_c3.list, ","), "alpha,beta", "all sub-commands, sorted");
    assert_eq(util_str_join(_c4.list, ","), "data", "reload d -> data");
    assert_true(selftest__contains(_c5.list, "help"), "he -> help");
    return true;
}

function selftest_prof_nesting() {
    var _saved = global.__dev;
    dev_prof_init();
    var _ok = true;
    try {
        dev_prof_begin("st_outer");
        dev_prof_begin("st_inner");
        var _t = get_timer();
        while (get_timer() - _t < 200) { }       // ~0.2 ms inside the inner scope
        dev_prof_end("st_inner");
        dev_prof_begin("st_inner");             // same scope twice in a frame accumulates
        dev_prof_end("st_inner");
        dev_prof_end("st_outer");
        assert_eq(dev_prof_depth(), 0, "stack empty");
        dev_frame_begin();
        var _in = dev_prof_last_us("st_inner");
        var _out = dev_prof_last_us("st_outer");
        assert_true(_in >= 200, "inner measured >= 200 us (got " + string(_in) + ")");
        assert_true(_out >= _in, "outer includes inner");
        assert_eq(dev_prof_unmatched(), 0, "no unmatched calls");
        assert_true(dev_prof_avg_ms("st_inner") > 0, "average updated");
        assert_true(dev_prof_max_ms("st_inner") >= 0.2, "max updated");
        dev_frame_begin();
        assert_eq(dev_prof_last_us("st_inner"), 0, "accumulator reset each frame");
    } catch (_ex) {
        global.__dev = _saved;
        throw (_ex);
    }
    global.__dev = _saved;
    return _ok;
}

function selftest_prof_unmatched() {
    var _saved = global.__dev;
    dev_prof_init();
    try {
        assert_true(selftest__expect_assert(function() { dev_prof_end("st_nobody"); return true; }), "end without begin asserts");
        dev_prof_begin("st_a");
        dev_prof_begin("st_b");
        assert_true(selftest__expect_assert(function() { dev_prof_end("st_a"); return true; }), "wrong end asserts");
        assert_eq(dev_prof_depth(), 0, "stack recovered to below st_a");
        assert_eq(dev_prof_unmatched(), 2, "two unmatched counted");
        dev_prof_begin("st_open");
        assert_true(selftest__expect_assert(function() { dev_frame_begin(); return true; }), "open scope at frame end asserts");
        assert_eq(dev_prof_depth(), 0, "stack cleared at frame start");
    } catch (_ex) {
        global.__dev = _saved;
        throw (_ex);
    }
    global.__dev = _saved;
    return true;
}

function selftest_dev_counters() {
    var _saved = global.__dev;
    dev_prof_init();
    try {
        dev_count_create(DevRes.SPRITE, 100);
        dev_count_create(DevRes.SPRITE, 100);
        dev_count_create(DevRes.SPRITE, 100);
        dev_count_destroy(DevRes.SPRITE, 100);
        dev_count_create(DevRes.BUFFER, 64);
        assert_eq(dev_count_alive(DevRes.SPRITE), 2, "alive");
        assert_eq(dev_count_peak(DevRes.SPRITE), 3, "peak");
        assert_eq(dev_count_created(DevRes.SPRITE), 3, "created");
        assert_eq(dev_count_bytes(DevRes.SPRITE), 200, "bytes");
        var _m = dev_mem_estimate();
        assert_eq(_m.sprites, 200, "estimate sprites");
        assert_eq(_m.buffers, 64, "estimate buffers");
        assert_eq(_m.total, 264, "estimate total");
        assert_eq(dev_count_name(DevRes.DS), "ds", "kind name");
        var _pool = util_pool_create(function() { return { v: 0 }; });
        dev_pool_watch("st_pool", _pool);
        assert_eq(array_length(global.__dev.pools), 1, "pool watched");
        dev_pool_unwatch("st_pool");
        assert_eq(array_length(global.__dev.pools), 0, "pool unwatched");
    } catch (_ex) {
        global.__dev = _saved;
        throw (_ex);
    }
    global.__dev = _saved;
    return true;
}

function selftest_selftest_runner() {
    var _saved = global.__selftests;
    selftest_init();
    var _all, _one, _manual, _prefix, _none, _throw;
    try {
        selftest_register("zz.pass", function() { return true; });
        selftest_register("zz.false", function() { return false; });
        selftest_register("zz.throws", function() { throw ("boom"); });
        selftest_register("zz.manual", function() { return false; }, true);
        selftest_register("yy.other", function() { return true; });
        _all = selftest_run("", true);
        _one = selftest_run("zz.pass", true);
        _manual = selftest_run("zz.manual", true);
        _prefix = selftest_run("zz", true);
        _none = selftest_run("nothing", true);
        _throw = selftest_run("zz.throws", true);
    } catch (_ex) {
        global.__selftests = _saved;
        throw (_ex);
    }
    global.__selftests = _saved;
    assert_eq(_all.ran, 4, "run all skips the manual-only test");
    assert_eq(_all.passed, 2, "two pass");
    assert_eq(_all.failed, 2, "two fail");
    assert_eq(_one.ran, 1, "exact name runs one");
    assert_eq(_manual.ran, 1, "manual-only runs when named");
    assert_eq(_manual.failed, 1, "manual-only result");
    assert_eq(_prefix.ran, 3, "prefix zz -> 3 non-manual");
    assert_eq(_none.ran, 0, "no match");
    assert_eq(_throw.failed_msgs[0], "boom", "thrown message reported");
    return true;
}

/// Manual-only: always fails, to prove failure reporting (`selftest demo.fail`).
function selftest_demo_fail() {
    assert_fail("demo.fail: this test always fails on purpose (proves failure reporting)");
    return false;
}
