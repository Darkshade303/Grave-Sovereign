// scr_core_selftests (IDE folder Core) — selftests for the Step 02 core services + temporary boot runner + micro-benchmark.
// Owner: Step 02. TODO(step-04): the selftest runner and `selftest` console command replace selftest_run_all's boot hook.
//
// Rules: each selftest_<module>_<case>() is pure logic, returns true, and fails through assert_* (DEBUG: throws).
// Tests never advance the global RNG streams or leave subscribers/timers/types behind. Errors provoked on purpose
// are wrapped in log_set_expected(true/false) so their log lines read "(expected)".

/// Set to true to check acceptance test 3 (the summary must report 1 failed: selftest_meta_force_fail). Revert after.
#macro SELFTEST_FORCE_FAIL false

/// @function selftest_register(name, fn)
function selftest_register(_name, _fn) {
    if (!variable_global_exists("__selftests")) global.__selftests = { names: [], fns: [] };
    array_push(global.__selftests.names, _name);
    array_push(global.__selftests.fns, _fn);
}

/// @function selftest_register_core()
/// @description Registers every Step 02 selftest and the scheduler callables they use.
function selftest_register_core() {
    global.__selftests = { names: [], fns: [] };
    global.__st_rec = [];
    global.__st_count = 0;
    sched_register("selftest_cb_record", selftest__cb_record);
    sched_register("selftest_cb_selfcancel", selftest__cb_selfcancel);
    sched_register("selftest_job_count", selftest__job_count);

    selftest_register("selftest_util_math", selftest_util_math);
    selftest_register("selftest_util_ease", selftest_util_ease);
    selftest_register("selftest_util_grid", selftest_util_grid);
    selftest_register("selftest_util_swap_remove", selftest_util_swap_remove);
    selftest_register("selftest_util_lower_bound", selftest_util_lower_bound);
    selftest_register("selftest_util_idgen", selftest_util_idgen);
    selftest_register("selftest_util_pool", selftest_util_pool);
    selftest_register("selftest_util_strings", selftest_util_strings);
    selftest_register("selftest_util_deep_copy", selftest_util_deep_copy);
    selftest_register("selftest_log_ring_and_once", selftest_log_ring_and_once);
    selftest_register("selftest_log_assert_behaviour", selftest_log_assert_behaviour);
    selftest_register("selftest_rng_mul32_fmix", selftest_rng_mul32_fmix);
    selftest_register("selftest_rng_xoshiro_reference", selftest_rng_xoshiro_reference);
    selftest_register("selftest_rng_determinism", selftest_rng_determinism);
    selftest_register("selftest_rng_state_restore", selftest_rng_state_restore);
    selftest_register("selftest_rng_export_import_all", selftest_rng_export_import_all);
    selftest_register("selftest_rng_ranges", selftest_rng_ranges);
    selftest_register("selftest_rng_weighted_distribution", selftest_rng_weighted_distribution);
    selftest_register("selftest_rng_shuffle", selftest_rng_shuffle);
    selftest_register("selftest_rng_gauss", selftest_rng_gauss);
    selftest_register("selftest_rng_hash_pinned", selftest_rng_hash_pinned);
    selftest_register("selftest_rng_string_hash_pinned", selftest_rng_string_hash_pinned);
    selftest_register("selftest_evt_priority_order", selftest_evt_priority_order);
    selftest_register("selftest_evt_reentrancy", selftest_evt_reentrancy);
    selftest_register("selftest_evt_throwing_handler", selftest_evt_throwing_handler);
    selftest_register("selftest_evt_payloads", selftest_evt_payloads);
    selftest_register("selftest_evt_post_next_frame", selftest_evt_post_next_frame);
    selftest_register("selftest_evt_depth_limit", selftest_evt_depth_limit);
    selftest_register("selftest_sched_export_import", selftest_sched_export_import);
    selftest_register("selftest_sched_unknown_callable", selftest_sched_unknown_callable);
    selftest_register("selftest_sched_cancel", selftest_sched_cancel);
    selftest_register("selftest_sched_real_clock", selftest_sched_real_clock);
    selftest_register("selftest_sched_catchup_cap", selftest_sched_catchup_cap);
    selftest_register("selftest_sched_jobs", selftest_sched_jobs);
    selftest_register("selftest_data_bad_rows", selftest_data_bad_rows);
    selftest_register("selftest_data_broken_files", selftest_data_broken_files);
    selftest_register("selftest_data_getters", selftest_data_getters);
    selftest_register("selftest_data_registry", selftest_data_registry);
    selftest_register("selftest_text_lookup", selftest_text_lookup);
    selftest_register("selftest_text_format", selftest_text_format);
    selftest_register("selftest_text_duplicates", selftest_text_duplicates);
    selftest_register("selftest_meta_force_fail", selftest_meta_force_fail);
}

/// @function selftest_run_all()
/// @description Runs every registered selftest; one PASS/FAIL line each + a summary line. TODO(step-04)
/// @returns {Struct} {passed, failed, failed_names, ms}
function selftest_run_all() {
    var _names = global.__selftests.names;
    var _fns = global.__selftests.fns;
    var _n = array_length(_names);
    var _passed = 0;
    var _failed_names = [];
    var _t_all = get_timer();
    for (var _i = 0; _i < _n; _i++) {
        var _a0 = assert_failure_count();
        var _ok = false;
        var _why = "";
        var _t0 = get_timer();
        try {
            _ok = (_fns[_i]() == true);
            if (!_ok) _why = "did not return true";
        } catch (_ex) {
            _ok = false;
            _why = log_exception_text(_ex);
        }
        log_set_expected(false);   // in case a test threw while provoking errors
        if (assert_failure_count() != _a0) {
            if (_ok) _why = "an assert failed";
            _ok = false;
        }
        var _ms = string_format((get_timer() - _t0) / 1000, 1, 2);
        if (_ok) {
            _passed += 1;
            log_info("selftest", "PASS " + _names[_i] + " (" + _ms + " ms)");
        } else {
            array_push(_failed_names, _names[_i]);
            log_error("selftest", "FAIL " + _names[_i] + " :: " + _why);
        }
    }
    var _total_ms = (get_timer() - _t_all) / 1000;
    var _failed = array_length(_failed_names);
    var _summary = "selftest summary: " + string(_passed) + " passed, " + string(_failed) + " failed ("
        + string_format(_total_ms, 1, 0) + " ms)" + (_failed > 0 ? (" :: " + util_str_join(_failed_names, ", ")) : "");
    if (_failed > 0) log_error("selftest", _summary); else log_info("selftest", _summary);
    return { passed: _passed, failed: _failed, failed_names: _failed_names, ms: _total_ms };
}

/// @function dev_bench_core()
/// @description Micro-benchmark line: microseconds per RNG draw and per emit (10 and 0 subscribers). Loop overhead included.
function dev_bench_core() {
    var _r = rng_stream_create("bench", 1);
    var _n = 20000;
    var _t0 = get_timer();
    for (var _i = 0; _i < _n; _i++) rng_next(_r);
    var _us_rng = (get_timer() - _t0) / _n;

    for (var _k = 0; _k < 10; _k++) evt_on("dev_bench_evt", "dev_bench", function(_p) { }, 0);
    var _m = 2000;
    var _pl = evt_scratch();
    _t0 = get_timer();
    for (var _j = 0; _j < _m; _j++) evt_emit("dev_bench_evt", _pl);
    var _us_emit = (get_timer() - _t0) / _m;
    _t0 = get_timer();
    for (var _z = 0; _z < _m; _z++) evt_emit("dev_bench_none", _pl);
    var _us_none = (get_timer() - _t0) / _m;
    evt_off_owner("dev_bench");

    log_info("bench", "rng_next " + string_format(_us_rng, 1, 3) + " us/draw | evt_emit 10 subs "
        + string_format(_us_emit, 1, 3) + " us | evt_emit 0 subs " + string_format(_us_none, 1, 3) + " us");
}

// ---------- helpers ----------

/// Scheduler test callable: records "<args[0]>@<now>".
function selftest__cb_record(_args, _now, _tid) {
    array_push(global.__st_rec, string(_args[0]) + "@" + string(_now));
}

/// Scheduler test callable: records, and cancels its own timer on the 3rd call.
function selftest__cb_selfcancel(_args, _now, _tid) {
    array_push(global.__st_rec, string(_args[0]));
    if (array_length(global.__st_rec) >= 3) sched_cancel(_tid);
}

/// Job test callable: counts slices, done when n reaches target.
function selftest__job_count(_state) {
    _state.n += 1;
    array_push(global.__st_rec, _state.tag);
    return _state.n >= _state.target;
}

/// True if array arr contains string s.
function selftest__contains(_arr, _s) {
    var _n = array_length(_arr);
    for (var _i = 0; _i < _n; _i++) if (_arr[_i] == _s) return true;
    return false;
}

/// Joined record of the last scheduler/event test.
function selftest__rec() {
    return util_str_join(global.__st_rec, ",");
}

// =====================================================================================
// util
// =====================================================================================

function selftest_util_math() {
    assert_near(util_dist(0, 0, 3, 4), 5, 0.000000001, "dist 3-4-5");
    assert_eq(util_dist_sq(1, 1, 4, 5), 25, "dist_sq");
    assert_near(util_angle(0, 0, 10, 0), 0, 0.000000001, "angle right = 0");
    assert_near(util_angle(0, 0, 0, -10), 90, 0.000000001, "angle screen-up = 90");
    assert_near(util_angle_diff(350, 10), 20, 0.000000001, "angle_diff wraps forward");
    assert_near(util_angle_diff(10, 350), -20, 0.000000001, "angle_diff wraps backward");
    assert_near(util_angle_diff(0, 180), -180, 0.000000001, "angle_diff 180 maps to -180");
    assert_near(util_wrap(-1, 0, 10), 9, 0.000000001, "wrap negative");
    assert_near(util_wrap(25, 0, 10), 5, 0.000000001, "wrap above");
    assert_near(util_wrap(10, 0, 10), 0, 0.000000001, "wrap hi is exclusive");
    assert_eq(util_wrap(5, 3, 3), 3, "wrap empty range returns lo");
    assert_eq(util_approach(0, 10, 3), 3, "approach up");
    assert_eq(util_approach(9, 10, 3), 10, "approach no overshoot");
    assert_eq(util_approach(10, 0, -4), 6, "approach down, negative step");
    assert_near(util_inv_lerp(10, 20, 15), 0.5, 0.000000001, "inv_lerp");
    assert_eq(util_inv_lerp(5, 5, 7), 0, "inv_lerp zero range");
    assert_near(util_remap(5, 0, 10, 100, 200), 150, 0.000000001, "remap");
    return true;
}

function selftest_util_ease() {
    for (var _e = Ease.LINEAR; _e <= Ease.IN_OUT_BACK; _e++) {
        assert_near(util_ease(_e, 0), 0, 0.000000001, "ease " + string(_e) + " at 0");
        assert_near(util_ease(_e, 1), 1, 0.000000001, "ease " + string(_e) + " at 1");
    }
    assert_near(util_ease(Ease.IN_QUAD, 0.5), 0.25, 0.000000001, "in_quad mid");
    assert_near(util_ease(Ease.OUT_QUAD, 0.5), 0.75, 0.000000001, "out_quad mid");
    assert_near(util_ease(Ease.IN_OUT_CUBIC, 0.5), 0.5, 0.000000001, "in_out_cubic mid");
    assert_near(util_ease(Ease.IN_OUT_SINE, 0.5), 0.5, 0.000000001, "in_out_sine mid");
    assert_near(util_ease(Ease.IN_OUT_BACK, 0.5), 0.5, 0.000000001, "in_out_back mid");
    assert_true(util_ease(Ease.IN_BACK, 0.2) < 0, "in_back undershoots");
    assert_eq(util_ease(Ease.LINEAR, 2), 1, "t clamped high");
    assert_eq(util_ease(Ease.LINEAR, -1), 0, "t clamped low");
    return true;
}

function selftest_util_grid() {
    assert_eq(util_tile_to_chunk(-1), -1, "tile -1 -> chunk -1 (floor, not truncation)");
    assert_eq(util_tile_to_chunk(0), 0, "tile 0 -> chunk 0");
    assert_eq(util_tile_to_chunk(31), 0, "tile 31 -> chunk 0");
    assert_eq(util_tile_to_chunk(32), 1, "tile 32 -> chunk 1");
    assert_eq(util_tile_to_chunk(-32), -1, "tile -32 -> chunk -1");
    assert_eq(util_tile_to_chunk(-33), -2, "tile -33 -> chunk -2");
    assert_eq(util_tile_in_chunk(-1), 31, "tile -1 local 31");
    assert_eq(util_tile_in_chunk(-32), 0, "tile -32 local 0");
    assert_eq(util_tile_in_chunk(33), 1, "tile 33 local 1");
    assert_eq(util_px_to_tile(-1), -1, "px -1 -> tile -1");
    assert_eq(util_px_to_tile(15), 0, "px 15 -> tile 0");
    assert_eq(util_px_to_tile(16), 1, "px 16 -> tile 1");
    assert_eq(util_idx(3, 2, 10), 23, "idx");
    assert_eq(util_idx_x(5, 0), 0, "idx_x zero width guarded");
    assert_eq(util_idx_y(5, 0), 0, "idx_y zero width guarded");
    var _ok = true;
    for (var _i = 0; _i < 100; _i++) {
        if (util_idx(util_idx_x(_i, 7), util_idx_y(_i, 7), 7) != _i) _ok = false;
    }
    assert_true(_ok, "idx <-> xy round trip");
    return true;
}

function selftest_util_swap_remove() {
    var _a = [];
    assert_eq(util_array_swap_remove(_a, 0), undefined, "empty array");
    var _b = [5];
    assert_eq(util_array_swap_remove(_b, 0), 5, "one element returns it");
    assert_eq(array_length(_b), 0, "one element -> empty");
    var _c = [1, 2, 3, 4];
    assert_eq(util_array_swap_remove(_c, 1), 2, "middle returns value");
    assert_eq(util_str_join(_c, ","), "1,4,3", "last moved into hole");
    assert_eq(util_array_swap_remove(_c, 2), 3, "last element");
    assert_eq(util_str_join(_c, ","), "1,4", "last removed");
    assert_eq(util_array_swap_remove(_c, -1), undefined, "negative index");
    assert_eq(util_array_swap_remove(_c, 2), undefined, "index past end");
    assert_eq(array_length(_c), 2, "length unchanged on bad index");
    return true;
}

function selftest_util_lower_bound() {
    assert_eq(util_array_lower_bound([], 3), 0, "empty");
    assert_eq(util_array_lower_bound([5], 4), 0, "one: below");
    assert_eq(util_array_lower_bound([5], 5), 0, "one: equal");
    assert_eq(util_array_lower_bound([5], 6), 1, "one: above");
    var _d = [1, 2, 2, 2, 3];
    assert_eq(util_array_lower_bound(_d, 2), 1, "duplicates: first of run");
    assert_eq(util_array_lower_bound(_d, 2.5), 4, "between");
    assert_eq(util_array_lower_bound(_d, 3), 4, "last");
    assert_eq(util_array_lower_bound(_d, 0), 0, "before all");
    assert_eq(util_array_lower_bound(_d, 9), 5, "after all");
    return true;
}

function selftest_util_idgen() {
    var _g = util_idgen_create(1);
    var _seen = {};
    for (var _i = 0; _i < 5; _i++) _seen[$ string(util_idgen_next(_g))] = true;
    var _saved = json_parse(json_stringify(util_idgen_export(_g)));
    var _g2 = util_idgen_create(1);
    assert_true(util_idgen_import(_g2, _saved), "import ok");
    var _ok = true;
    for (var _j = 0; _j < 5; _j++) {
        var _id = util_idgen_next(_g2);
        if (variable_struct_exists(_seen, string(_id))) _ok = false;
        _seen[$ string(_id)] = true;
    }
    assert_true(_ok, "no id repeats after export/import");
    var _before = _g2.next_id;
    util_idgen_import(_g2, _saved);   // older state must not move the generator backwards
    assert_eq(_g2.next_id, _before, "import never moves backwards");
    assert_true(!util_idgen_import(_g2, { next_id: "x" }), "malformed import rejected");
    return true;
}

function selftest_util_pool() {
    var _p = util_pool_create(function() { return { v: 0 }; }, function(_it) { _it.v = 0; });
    var _held = array_create(1000, undefined);
    for (var _i = 0; _i < 1000; _i++) { _held[_i] = util_pool_acquire(_p); _held[_i].v = _i; }
    assert_eq(_p.created, 1000, "created 1000");
    assert_eq(_p.in_use, 1000, "in use 1000");
    assert_eq(_p.peak, 1000, "peak 1000");
    for (var _j = 0; _j < 1000; _j++) util_pool_release(_p, _held[_j]);
    assert_eq(_p.in_use, 0, "all released");
    assert_eq(util_pool_free_count(_p), 1000, "free 1000");
    var _again = array_create(500, undefined);
    for (var _k = 0; _k < 500; _k++) _again[_k] = util_pool_acquire(_p);
    assert_eq(_p.created, 1000, "reuse: nothing new created");
    assert_true(_p.created <= _p.peak, "created <= peak in use");
    assert_eq(util_pool_free_count(_p), _p.created - _p.in_use, "free = created - in_use");
    assert_eq(_again[0].v, 0, "reset ran on release");
    assert_true(util_pool_release(_p, _again[0]), "release ok");
    assert_true(!util_pool_release(_p, _again[0]), "double release rejected");
    assert_true(!util_pool_release(_p, {}), "foreign struct rejected");
    assert_eq(util_pool_free_count(_p), _p.created - _p.in_use, "counters consistent after bad releases");
    return true;
}

function selftest_util_strings() {
    assert_true(util_str_is_id("abc_1"), "id ok");
    assert_true(util_str_is_id("a"), "single letter id");
    assert_true(!util_str_is_id(""), "empty id");
    assert_true(!util_str_is_id("1abc"), "digit first");
    assert_true(!util_str_is_id("Abc"), "uppercase");
    assert_true(!util_str_is_id("a-b"), "dash");
    assert_true(!util_str_is_id(5), "non-string");
    assert_true(util_str_starts("hello", "he"), "starts");
    assert_true(!util_str_starts("he", "hello"), "prefix longer");
    assert_true(util_str_ends("hello", "llo"), "ends");
    assert_true(!util_str_ends("lo", "hello"), "suffix longer");
    assert_eq(util_str_pad_left("7", 3, "0"), "007", "pad");
    assert_eq(util_str_pad_left("1234", 3, "0"), "1234", "no pad needed");
    assert_eq(util_str_join([1, "a", 2], ","), "1,a,2", "join");
    assert_eq(util_str_join([], ","), "", "join empty");
    return true;
}

function selftest_util_deep_copy() {
    var _src = { a: [1, [2, 3]], b: { c: "x" }, n: 5 };
    var _cp = util_deep_copy(_src);
    _cp.a[1][0] = 99;
    _cp.b.c = "y";
    assert_eq(_src.a[1][0], 2, "nested array independent");
    assert_eq(_src.b.c, "x", "nested struct independent");
    assert_eq(_cp.n, 5, "scalar copied");
    var _sh = util_struct_copy(_src);
    _sh.n = 6;
    assert_eq(_src.n, 5, "shallow copy top level independent");
    assert_true(_sh.b == _src.b, "shallow copy shares nested struct");
    return true;
}

// =====================================================================================
// log / assert
// =====================================================================================

function selftest_log_ring_and_once() {
    var _marker = "ring marker " + string(get_timer());
    var _c0 = log_count(LogLevel.INFO);
    log_info("selftest", _marker);
    assert_eq(log_count(LogLevel.INFO), _c0 + 1, "info counted");
    var _r = log_recent(1);
    assert_eq(array_length(_r), 1, "recent(1) length");
    assert_true(string_pos(_marker, _r[0]) > 0, "newest line is last");
    var _r5 = log_recent(5);
    assert_true(array_length(_r5) <= 5 && string_pos(_marker, _r5[array_length(_r5) - 1]) > 0, "recent(5) ends with newest");
    assert_eq(array_length(log_recent(0)), 0, "recent(0)");
    assert_eq(array_length(log_recent(-5)), 0, "recent(negative)");
    var _k = "selftest_once_" + string(get_timer());
    assert_true(log_once(_k, LogLevel.DBG, "selftest", "log_once first"), "log_once writes first time");
    assert_true(!log_once(_k, LogLevel.DBG, "selftest", "log_once second"), "log_once silent second time");
    return true;
}

function selftest_log_assert_behaviour() {
    assert_true(assert_true(true, "x"), "passing assert returns true");
    assert_true(assert_eq(1, 1.0, "num"), "numeric eq");
    var _e0 = assert_expected_count();
    var _threw = false;
    log_set_expected(true);
    try {
        assert_eq("1", 1, "deliberate type mismatch");
    } catch (_ex) {
        _threw = true;
    }
    log_set_expected(false);
    assert_eq(assert_expected_count(), _e0 + 1, "provoked failure counted as expected");
    if (DEBUG) assert_true(_threw, "DEBUG: failed assert throws");
    return true;
}

// =====================================================================================
// rng
// =====================================================================================

function selftest_rng_mul32_fmix() {
    assert_eq(rng_mul32(4294967295, 4294967295), 1, "mul32 max*max");
    assert_eq(rng_mul32(123456789, 987654321), 4227814277, "mul32 pinned");
    assert_eq(rng_mul32(0, 12345), 0, "mul32 zero");
    assert_eq(rng_fmix32(1), 1364076727, "fmix32(1) pinned");
    return true;
}

function selftest_rng_xoshiro_reference() {
    var _r = rng_stream_create("ref", 0);
    rng_state_set(_r, [1, 2, 3, 4, 0, 0]);
    var _exp = [11520, 0, 5927040, 70819200, 2031721883, 1637235492];   // reference C / tools/core_ref.py
    for (var _i = 0; _i < 6; _i++) assert_eq(rng_next(_r), _exp[_i], "xoshiro128** reference output " + string(_i));
    return true;
}

function selftest_rng_determinism() {
    // Pinned first 5 outputs per stream for master seed 12345 (tools/core_ref.py).
    var _pinned = {
        world:    [3238449281, 923449554, 3497028458, 1552874844, 1380764955],
        loot:     [865974060, 3279330539, 3447378522, 2135072638, 1089520345],
        combat:   [3658101169, 554222674, 718106368, 2303469349, 1305426342],
        ai:       [3321644653, 801135922, 688020047, 859288771, 4188864947],
        sim:      [2520699495, 2587126044, 632918751, 1123250246, 1385763674],
        quest:    [1752114115, 3510612828, 2753015284, 2673773403, 3973307903],
        cosmetic: [2710426181, 4009714847, 2508648517, 1889313486, 369307154]
    };
    var _names = global.rng_stream_names;
    var _n = array_length(_names);
    for (var _s = 0; _s < _n; _s++) {
        var _name = _names[_s];
        var _lines = ["", ""];
        for (var _pass = 0; _pass < 2; _pass++) {
            var _r = rng_stream_create(_name, 12345);
            var _out = array_create(5, 0);
            for (var _i = 0; _i < 5; _i++) _out[_i] = rng_next(_r);
            _lines[_pass] = util_str_join(_out, " ");
            log_info("selftest", "rng seed 12345 " + _name + " pass " + string(_pass + 1) + ": " + _lines[_pass]);
            var _exp = _pinned[$ _name];
            for (var _k = 0; _k < 5; _k++) assert_eq(_out[_k], _exp[_k], "stream " + _name + " output " + string(_k));
        }
        assert_eq(_lines[0], _lines[1], "stream " + _name + " identical twice");
    }
    return true;
}

function selftest_rng_state_restore() {
    var _r = rng_stream_create("world", 777);
    for (var _i = 0; _i < 10; _i++) rng_next(_r);
    rng_gauss(_r);   // leaves a cached second gaussian in the state
    var _st = json_parse(json_stringify(rng_state_get(_r)));
    var _seq1 = [rng_gauss(_r)];
    for (var _j = 0; _j < 20; _j++) array_push(_seq1, rng_next(_r));
    var _r2 = rng_stream_create("other", 1);
    assert_true(rng_state_set(_r2, _st), "state_set ok");
    var _seq2 = [rng_gauss(_r2)];
    for (var _k = 0; _k < 20; _k++) array_push(_seq2, rng_next(_r2));
    assert_eq(util_str_join(_seq2, ","), util_str_join(_seq1, ","), "restored stream continues identically (incl. gauss cache)");
    log_set_expected(true);
    var _bad = rng_state_set(_r2, [1, 2]);
    log_set_expected(false);
    assert_true(!_bad, "malformed state rejected");
    return true;
}

function selftest_rng_export_import_all() {
    var _backup = rng_export_all();
    var _ok = true;
    try {
        rng_seed_all(12345);
        var _ref = rng_stream_create("loot", 12345);
        assert_eq(rng_next(global.rng.loot), rng_next(_ref), "rng_seed_all derives streams like rng_stream_create");
        var _saved = json_parse(json_stringify(rng_export_all()));
        var _a = rng_next(global.rng.combat);
        rng_next(global.rng.combat);
        assert_true(rng_import_all(_saved), "import ok");
        assert_eq(rng_next(global.rng.combat), _a, "import restores position");
    } catch (_ex) {
        _ok = false;
        rng_import_all(_backup);
        throw (_ex);
    }
    rng_import_all(_backup);   // leave the global streams exactly as before the test
    return _ok;
}

function selftest_rng_ranges() {
    var _r = rng_stream_create("ranges", 42);
    var _in = true;
    var _int = true;
    var _lo_seen = false;
    var _hi_seen = false;
    for (var _i = 0; _i < 2000; _i++) {
        var _v = rng_int(_r, -3, 3);
        if (_v < -3 || _v > 3) _in = false;
        if (_v != floor(_v)) _int = false;
        if (_v == -3) _lo_seen = true;
        if (_v == 3) _hi_seen = true;
    }
    assert_true(_in && _int, "rng_int within [-3, 3], integers");
    assert_true(_lo_seen && _hi_seen, "rng_int both ends inclusive");
    assert_eq(rng_int(_r, 5, 5), 5, "rng_int single value");
    var _sw = rng_int(_r, 3, -3);
    assert_true(_sw >= -3 && _sw <= 3, "rng_int swapped bounds");
    var _rok = true;
    for (var _j = 0; _j < 2000; _j++) {
        var _f = rng_range(_r, 2, 4);
        if (_f < 2 || _f >= 4) _rok = false;
        if (rng_real01(_r) >= 1) _rok = false;
    }
    assert_true(_rok, "rng_range [2,4) and real01 < 1");
    var _c0 = false;
    var _c1 = true;
    for (var _k = 0; _k < 100; _k++) {
        if (rng_chance(_r, 0)) _c0 = true;
        if (!rng_chance(_r, 1)) _c1 = false;
    }
    assert_true(!_c0 && _c1, "chance 0 never, 1 always");
    assert_eq(rng_pick(_r, []), undefined, "pick empty");
    assert_eq(rng_pick(_r, ["a"]), "a", "pick single");
    assert_eq(rng_pick_weighted(_r, [0, 0]), -1, "weighted all zero");
    assert_eq(rng_pick_weighted(_r, []), -1, "weighted empty");
    var _only = true;
    for (var _m = 0; _m < 50; _m++) if (rng_pick_weighted(_r, [-1, 0, 5]) != 2) _only = false;
    assert_true(_only, "weighted ignores zero/negative weights");
    assert_eq(rng_pick_weighted_by(_r, [{ w: 0 }, { w: 2 }, { x: 1 }], "w"), 1, "weighted_by reads field");
    return true;
}

function selftest_rng_weighted_distribution() {
    // Boot budget: <= 50,000 draws (Step 02 §11). Deterministic seed, so the result is stable.
    var _r = rng_stream_create("loot", 2024);
    var _w = [1, 3, 6];
    var _counts = [0, 0, 0];
    var _n = 50000;
    for (var _i = 0; _i < _n; _i++) _counts[rng_pick_weighted(_r, _w)] += 1;
    var _s0 = _counts[0] / _n;
    var _s1 = _counts[1] / _n;
    var _s2 = _counts[2] / _n;
    log_info("selftest", "weighted {1,3,6} x" + string(_n) + ": " + string_format(_s0, 1, 4) + " / " + string_format(_s1, 1, 4) + " / " + string_format(_s2, 1, 4));
    assert_near(_s0, 0.1, 0.01, "share of weight 1");
    assert_near(_s1, 0.3, 0.01, "share of weight 3");
    assert_near(_s2, 0.6, 0.01, "share of weight 6");
    return true;
}

function selftest_rng_shuffle() {
    var _a = array_create(20, 0);
    for (var _i = 0; _i < 20; _i++) _a[_i] = _i;
    var _b = util_deep_copy(_a);
    var _c = util_deep_copy(_a);
    rng_shuffle(rng_stream_create("sh", 9), _b);
    rng_shuffle(rng_stream_create("sh", 9), _c);
    assert_eq(util_str_join(_b, ","), util_str_join(_c, ","), "same seed, same order");
    assert_true(util_str_join(_b, ",") != util_str_join(_a, ","), "order changed");
    var _sorted = util_deep_copy(_b);
    array_sort(_sorted, true);
    assert_eq(util_str_join(_sorted, ","), util_str_join(_a, ","), "permutation keeps every element");
    var _e = [];
    rng_shuffle(rng_stream_create("sh", 1), _e);
    var _one = [7];
    rng_shuffle(rng_stream_create("sh", 1), _one);
    assert_eq(array_length(_e), 0, "empty shuffle");
    assert_eq(_one[0], 7, "single shuffle");
    return true;
}

function selftest_rng_gauss() {
    var _r = rng_stream_create("gauss", 5);
    var _n = 20000;
    var _sum = 0;
    var _sq = 0;
    for (var _i = 0; _i < _n; _i++) {
        var _g = rng_gauss(_r, 0, 1);
        _sum += _g;
        _sq += _g * _g;
    }
    var _mean = _sum / _n;
    var _var = _sq / _n - _mean * _mean;
    assert_near(_mean, 0, 0.03, "gauss mean");
    assert_near(sqrt(max(0, _var)), 1, 0.03, "gauss sd");
    var _m2 = 0;
    for (var _j = 0; _j < 2000; _j++) _m2 += rng_gauss(_r, 10, 2);
    assert_near(_m2 / 2000, 10, 0.2, "gauss mean/sd parameters");
    rng_stream_seed(_r, 5);
    assert_true(!_r.gauss_has, "reseed clears gaussian cache");
    return true;
}

function selftest_rng_hash_pinned() {
    // (x, y, salt) -> expected, from tools/core_ref.py. Changing the algorithm MUST fail this test.
    var _cases = [
        [0, 0, 0, 3266454433],
        [1, 0, 0, 3047031460],
        [0, 1, 0, 2802737224],
        [0, 0, 1, 3241859922],
        [-1, -1, 7, 3067380199],
        [2047, 2047, 12345, 2823506891],
        [-33, 64, 99, 2767868611],
        [100000, -100000, 4294967295, 3841175380]
    ];
    var _n = array_length(_cases);
    for (var _i = 0; _i < _n; _i++) {
        var _c = _cases[_i];
        assert_eq(rng_hash(_c[0], _c[1], _c[2]), _c[3], "rng_hash(" + string(_c[0]) + "," + string(_c[1]) + "," + string(_c[2]) + ")");
    }
    assert_eq(rng_hash(5, 6, 7), rng_hash(5, 6, 7), "hash is stateless");
    var _h01 = rng_hash01(3, 4, 5);
    assert_true(_h01 >= 0 && _h01 < 1, "hash01 in [0,1)");
    return true;
}

function selftest_rng_string_hash_pinned() {
    assert_eq(rng_string_hash(""), 2166136261, "fnv1a empty");
    assert_eq(rng_string_hash("a"), 3826002220, "fnv1a a");
    assert_eq(rng_string_hash("world"), 933488787, "fnv1a world");
    assert_eq(rng_string_hash("town_halvern"), 3793336338, "fnv1a town_halvern");
    assert_eq(rng_string_hash("Grave Sovereign"), 287918974, "fnv1a with space and capitals");
    return true;
}

// =====================================================================================
// events
// =====================================================================================

function selftest_evt_priority_order() {
    global.__st_rec = [];
    evt_on("selftest_evt_prio", "selftest", function(_p) { array_push(global.__st_rec, "m5"); }, -5);
    evt_on("selftest_evt_prio", "selftest", function(_p) { array_push(global.__st_rec, "p5"); }, 5);
    evt_on("selftest_evt_prio", "selftest", function(_p) { array_push(global.__st_rec, "z0a"); }, 0);
    evt_on("selftest_evt_prio", "selftest", function(_p) { array_push(global.__st_rec, "z0b"); }, 0);
    evt_emit("selftest_evt_prio", {});
    var _got = selftest__rec();
    evt_off_owner("selftest");
    assert_eq(_got, "p5,z0a,z0b,m5", "priority 5, 0, 0, -5; equal priority in subscription order");
    assert_eq(evt_subscriber_count("selftest_evt_prio"), 0, "all unsubscribed");
    evt_emit("selftest_evt_nobody_listens", undefined);
    return true;
}

function selftest_evt_reentrancy() {
    global.__st_rec = [];
    evt_on("selftest_evt_reent", "st_a", function(_p) { array_push(global.__st_rec, "a"); }, 0);
    evt_on("selftest_evt_reent", "st_b", function(_p) {
        array_push(global.__st_rec, "b");
        evt_off("selftest_evt_reent", "st_b");   // itself
        evt_off("selftest_evt_reent", "st_c");   // neighbour after it
        evt_off("selftest_evt_reent", "st_a");   // neighbour before it (already called)
        evt_on("selftest_evt_reent", "st_e", function(_q) { array_push(global.__st_rec, "e"); }, 0);
    }, 0);
    evt_on("selftest_evt_reent", "st_c", function(_p) { array_push(global.__st_rec, "c"); }, 0);
    evt_on("selftest_evt_reent", "st_d", function(_p) { array_push(global.__st_rec, "d"); }, 0);
    evt_emit("selftest_evt_reent", {});
    var _first = selftest__rec();
    global.__st_rec = [];
    evt_emit("selftest_evt_reent", {});
    var _second = selftest__rec();
    var _left = evt_subscriber_count("selftest_evt_reent");
    evt_off_owner("st_a"); evt_off_owner("st_b"); evt_off_owner("st_c"); evt_off_owner("st_d"); evt_off_owner("st_e");
    assert_eq(_first, "a,b,d", "no skipped or double calls; removed neighbour not called; new subscriber waits");
    assert_eq(_second, "d,e", "after compaction: survivors + new subscriber");
    assert_eq(_left, 2, "two live subscribers");
    return true;
}

function selftest_evt_throwing_handler() {
    global.__st_rec = [];
    evt_on("selftest_evt_throw", "st_a", function(_p) { array_push(global.__st_rec, "a"); }, 2);
    evt_on("selftest_evt_throw", "st_b", function(_p) { throw ("deliberate handler error"); }, 1);
    evt_on("selftest_evt_throw", "st_c", function(_p) { array_push(global.__st_rec, "c"); }, 0);
    var _e0 = log_count(LogLevel.ERROR);
    log_set_expected(true);
    evt_emit("selftest_evt_throw", {});
    log_set_expected(false);
    var _errs = log_count(LogLevel.ERROR) - _e0;
    evt_off_owner("st_a"); evt_off_owner("st_b"); evt_off_owner("st_c");
    assert_eq(selftest__rec(), "a,c", "other handlers still run");
    assert_eq(_errs, 1, "throw logged once with event + owner");
    return true;
}

function selftest_evt_payloads() {
    // Nested emits with the depth-indexed scratch pool keep each payload intact.
    global.__st_rec = [];
    evt_on("selftest_evt_outer", "st_a", function(_p) {
        array_push(global.__st_rec, "o1:" + string(_p.v));
        var _inner = evt_scratch();
        _inner.v = _p.v * 10;
        evt_emit("selftest_evt_inner", _inner);
        array_push(global.__st_rec, "o1after:" + string(_p.v));
    }, 1);
    evt_on("selftest_evt_outer", "st_b", function(_p) { array_push(global.__st_rec, "o2:" + string(_p.v)); }, 0);
    evt_on("selftest_evt_inner", "st_c", function(_p) { array_push(global.__st_rec, "i:" + string(_p.v)); }, 0);
    var _pl = evt_scratch();
    _pl.v = 7;
    evt_emit("selftest_evt_outer", _pl);
    var _nested = selftest__rec();

    // Several queued posts of one event with a reused struct each keep their own values.
    global.__st_rec = [];
    evt_on("selftest_evt_q", "st_a", function(_p) { array_push(global.__st_rec, "qa:" + string(_p.v)); }, 1);
    evt_on("selftest_evt_q", "st_b", function(_p) { array_push(global.__st_rec, "qb:" + string(_p.v)); }, 0);
    var _q = { v: 1 };
    evt_post("selftest_evt_q", _q);
    _q.v = 2;
    evt_post("selftest_evt_q", _q);
    _q.v = 3;
    evt_post("selftest_evt_q", _q);
    evt_flush();
    var _queued = selftest__rec();
    evt_off_owner("st_a"); evt_off_owner("st_b"); evt_off_owner("st_c");
    assert_eq(_nested, "o1:7,i:70,o1after:7,o2:7", "nested emit leaves the outer payload intact");
    assert_eq(_queued, "qa:1,qb:1,qa:2,qb:2,qa:3,qb:3", "each queued post reaches every listener with its own values");
    return true;
}

function selftest_evt_post_next_frame() {
    global.__st_rec = [];
    evt_on("selftest_evt_chain1", "st_a", function(_p) {
        array_push(global.__st_rec, "c1");
        evt_post("selftest_evt_chain2", { v: 1 });
    }, 0);
    evt_on("selftest_evt_chain2", "st_a", function(_p) { array_push(global.__st_rec, "c2"); }, 0);
    evt_post("selftest_evt_chain1", {});
    evt_flush();                                   // "frame 1"
    var _f1 = selftest__rec();
    var _q1 = evt_queue_length();
    evt_flush();                                   // "frame 2"
    var _f2 = selftest__rec();
    var _q2 = evt_queue_length();
    evt_off_owner("st_a");
    assert_eq(_f1, "c1", "post made inside a handler does not run in the same flush");
    assert_eq(_q1, 1, "it waits in the queue");
    assert_eq(_f2, "c1,c2", "it runs at the next flush");
    assert_eq(_q2, 0, "queue empty");
    return true;
}

function selftest_evt_depth_limit() {
    global.__st_count = 0;
    evt_on("selftest_evt_recur", "st_a", function(_p) {
        global.__st_count += 1;
        evt_emit("selftest_evt_recur", _p);
    }, 0);
    log_set_expected(true);
    evt_emit("selftest_evt_recur", {});
    log_set_expected(false);
    evt_off_owner("st_a");
    assert_eq(global.__st_count, EVT_MAX_DEPTH, "recursion stops at the depth limit");
    assert_eq(global.__evt.emit_depth, 0, "depth counter back to 0");
    return true;
}

// =====================================================================================
// scheduler (each test swaps in a private Scheduler and restores the global one)
// =====================================================================================

function selftest_sched_export_import() {
    var _saved = global.sched;
    try {
        global.sched = new Scheduler(1.5, 100);
        global.__st_rec = [];
        assert_true(sched_after(SchedClock.GAME, 10, "selftest_cb_record", ["once"], "selftest") > 0, "one-shot scheduled");
        assert_true(sched_every(SchedClock.GAME, 10, "selftest_cb_record", ["rep"], "selftest") > 0, "repeater scheduled");
        var _data = json_parse(json_stringify(sched_export()));
        global.sched = new Scheduler(1.5, 100);      // fresh scheduler
        assert_eq(sched_import(_data), 0, "clean import");
        sched_advance_game(25);                      // one big jump
        assert_eq(selftest__rec(), "once@10,rep@10,rep@20", "fires 1x and 2x in due order with now = due time");
        assert_eq(sched_now(SchedClock.GAME), 25, "clock ends at target");
        assert_eq(sched_timer_count(SchedClock.GAME), 1, "repeater still pending");
    } catch (_ex) {
        global.sched = _saved;
        throw (_ex);
    }
    global.sched = _saved;
    return true;
}

function selftest_sched_unknown_callable() {
    var _saved = global.sched;
    try {
        global.sched = new Scheduler(1.5, 100);
        global.__st_rec = [];
        var _data = {
            real_now: 0, game_now: 0, next_tid: 5, next_jid: 1, jobs: [],
            timers: [
                { tid: 1, clock: SchedClock.GAME, due: 5, interval: 0, fn_name: "selftest_no_such_callable", args: [], owner: "" },
                { tid: 2, clock: SchedClock.GAME, due: 6, interval: 0, fn_name: "selftest_cb_record", args: ["ok"], owner: "" }
            ]
        };
        var _w0 = log_count(LogLevel.WARN);
        log_set_expected(true);
        var _dropped = sched_import(_data);
        var _bad_tid = sched_after(SchedClock.REAL, 1, "selftest_no_such_callable");
        log_set_expected(false);
        assert_eq(_dropped, 1, "unknown callable dropped on import");
        assert_eq(log_count(LogLevel.WARN) - _w0, 2, "one WARN each (import + schedule)");
        assert_eq(_bad_tid, -1, "scheduling an unknown callable returns -1");
        assert_eq(sched_timer_count(SchedClock.GAME), 1, "valid timer kept");
        sched_advance_game(10);
        assert_eq(selftest__rec(), "ok@6", "valid timer fires");
        assert_true(sched_after(SchedClock.GAME, 1, "selftest_cb_record", ["n"]) >= 5, "ids continue after imported next_tid");
    } catch (_ex) {
        global.sched = _saved;
        throw (_ex);
    }
    global.sched = _saved;
    return true;
}

function selftest_sched_cancel() {
    var _saved = global.sched;
    try {
        global.sched = new Scheduler(1.5, 100);
        var _a = sched_after(SchedClock.REAL, 1, "selftest_cb_record", ["a"], "own1");
        sched_after(SchedClock.REAL, 1, "selftest_cb_record", ["b"], "own2");
        sched_every(SchedClock.GAME, 5, "selftest_cb_record", ["c"], "own2");
        assert_true(sched_cancel(_a), "cancel by id");
        assert_true(!sched_cancel(_a), "second cancel finds nothing");
        assert_eq(sched_cancel_owner("own2"), 2, "cancel by owner (both clocks)");
        assert_eq(sched_timer_count(SchedClock.REAL) + sched_timer_count(SchedClock.GAME), 0, "nothing left");
        sched_after(SchedClock.GAME, 1, "selftest_cb_record", ["x"]);
        sched_after(SchedClock.GAME, 2, "selftest_cb_record", ["y"]);
        assert_eq(sched_cancel_name("selftest_cb_record"), 2, "cancel by name");
        global.__st_rec = [];
        sched_every(SchedClock.GAME, 1, "selftest_cb_selfcancel", ["s"], "own3");
        sched_advance_game(10);
        assert_eq(array_length(global.__st_rec), 3, "repeater cancelled itself inside its callback");
        assert_eq(sched_timer_count(SchedClock.GAME), 0, "and was not re-inserted");
    } catch (_ex) {
        global.sched = _saved;
        throw (_ex);
    }
    global.sched = _saved;
    return true;
}

function selftest_sched_real_clock() {
    var _saved = global.sched;
    try {
        global.sched = new Scheduler(1.5, 100);
        global.__st_rec = [];
        sched_after(SchedClock.REAL, 0.49, "selftest_cb_record", ["r"]);
        for (var _i = 0; _i < 29; _i++) sched_tick_real(DT);   // 0.483 s
        var _before = array_length(global.__st_rec);
        sched_tick_real(DT);                                    // 0.5 s
        assert_eq(_before, 0, "not fired before its due time");
        assert_eq(array_length(global.__st_rec), 1, "fired on the Step that passed its due time");
        sched_advance_game(100);
        assert_eq(sched_now(SchedClock.REAL) < 1, true, "game clock jumps do not move the real clock");
    } catch (_ex) {
        global.sched = _saved;
        throw (_ex);
    }
    global.sched = _saved;
    return true;
}

function selftest_sched_catchup_cap() {
    var _saved = global.sched;
    try {
        global.sched = new Scheduler(1.5, 3);   // cap 3 catch-ups per advance
        global.__st_rec = [];
        sched_every(SchedClock.GAME, 1, "selftest_cb_record", ["c"]);
        log_set_expected(true);
        sched_advance_game(10);
        log_set_expected(false);
        assert_eq(selftest__rec(), "c@1,c@2,c@3", "repeater capped at 3 fires in one jump");
        sched_advance_game(1);
        assert_eq(global.__st_rec[array_length(global.__st_rec) - 1], "c@11", "resumes on the next interval after the jump");
    } catch (_ex) {
        global.sched = _saved;
        log_set_expected(false);
        throw (_ex);
    }
    global.sched = _saved;
    log_set_expected(false);
    return true;
}

function selftest_sched_jobs() {
    var _saved = global.sched;
    try {
        global.sched = new Scheduler(1.5, 100);
        global.__st_rec = [];
        log_set_expected(true);
        var _bad = sched_job_add("selftest_no_such_callable", {});
        log_set_expected(false);
        assert_eq(_bad, -1, "unknown job callable rejected");
        sched_job_add("selftest_job_count", { n: 0, target: 3, tag: "hi" }, 10);
        sched_job_add("selftest_job_count", { n: 0, target: 2, tag: "lo" }, 0);
        sched_jobs_run(1000000);   // big budget: each job runs once per Step
        sched_jobs_run(0);         // zero budget: exactly one slice (highest effective priority)
        sched_jobs_run(0);
        sched_jobs_run(0);
        assert_eq(selftest__rec(), "hi,lo,hi,hi,lo", "priority order, one slice per job per Step, resume until done");
        assert_eq(sched_job_count(), 0, "finished jobs removed");

        // No starvation: a never-ending high-priority job cannot block a low one forever.
        global.__st_rec = [];
        var _hog = sched_job_add("selftest_job_count", { n: 0, target: 1000000, tag: "hog" }, 5);
        sched_job_add("selftest_job_count", { n: 0, target: 1, tag: "low" }, 0);
        for (var _i = 0; _i < 12; _i++) sched_jobs_run(0);
        assert_true(selftest__contains(global.__st_rec, "low"), "low-priority job ran within 12 Steps (aging)");
        assert_true(sched_job_cancel(_hog), "cancel job");
        assert_eq(sched_job_count(), 0, "queue empty");
        var _jd = json_parse(json_stringify(sched_export()));
        assert_true(is_array(_jd.jobs), "jobs export as plain data");
    } catch (_ex) {
        global.sched = _saved;
        log_set_expected(false);
        throw (_ex);
    }
    global.sched = _saved;
    log_set_expected(false);
    return true;
}

// =====================================================================================
// data
// =====================================================================================

/// Validator for datafiles/data/selftest/bad_rows.json
function selftest__validate_sample(_row, _errs) {
    data_check(_row, "value", "number", true, _errs);
    data_check(_row, "label", "string", true, _errs);
}

function selftest_data_bad_rows() {
    var _rel = "data/selftest/bad_rows.json";
    log_set_expected(true);
    var _res = data_load_rows(_rel, selftest__validate_sample);
    log_set_expected(false);
    assert_true(_res.ok, "file parsed");
    assert_eq(util_str_join(_res.ids, ","), "alpha,gamma", "only valid rows load, in file order");
    assert_eq(_res.by_id[$ "alpha"].value, 1, "first of a duplicate id is kept");
    assert_eq(array_length(_res.errors), 5, "five defects reported");
    assert_true(selftest__contains(_res.errors, _rel + " :: beta :: value :: expected number, got string"), "wrong type line");
    assert_true(selftest__contains(_res.errors, _rel + " :: alpha :: id :: duplicate id (row #2 skipped, first one kept)"), "duplicate line");
    assert_true(selftest__contains(_res.errors, _rel + " :: Bad-Id :: id :: id must match ^[a-z][a-z0-9_]*$"), "bad id line");
    assert_true(selftest__contains(_res.errors, _rel + " :: #4 :: id :: missing id"), "missing id line");
    assert_true(selftest__contains(_res.errors, _rel + " :: delta :: label :: missing required field"), "missing field line");
    return true;
}

function selftest_data_broken_files() {
    log_set_expected(true);
    var _missing = data_load_rows("data/selftest/does_not_exist.json");
    var _broken = data_load_rows("data/selftest/broken.json");
    var _json = data_load_json("data/selftest/broken.json");
    log_set_expected(false);
    assert_true(!_missing.ok && array_length(_missing.ids) == 0, "missing file: nothing loaded, no crash");
    assert_true(!_broken.ok && array_length(_broken.ids) == 0, "invalid JSON: nothing loaded, no crash");
    assert_eq(_json, undefined, "data_load_json returns undefined on invalid JSON");
    return true;
}

function selftest_data_getters() {
    assert_eq(data_get({ a: 1 }, "a", 5), 1, "present");
    assert_eq(data_get({}, "a", 5), 5, "missing -> default");
    assert_eq(data_get(undefined, "a", 5), 5, "not a struct -> default");
    assert_eq(data_type_name(1), "number", "type number");
    assert_eq(data_type_name("s"), "string", "type string");
    assert_eq(data_type_name([]), "array", "type array");
    assert_eq(data_type_name({}), "struct", "type struct");
    assert_eq(data_type_name(true), "bool", "type bool");
    var _errs = [];
    assert_true(data_check({ kind: "ok_id" }, "kind", "id", true, _errs), "id-type check ok");
    assert_true(!data_check({ kind: "Bad" }, "kind", "id", true, _errs), "id-type check bad");
    assert_true(!data_check({}, "x", "number", true, _errs), "required missing");
    assert_true(!data_check({}, "x", "number", false, _errs), "optional missing returns false");
    assert_eq(array_length(_errs), 2, "optional missing adds no error");
    assert_true(data_balance_ok(), "balance.json loaded at boot");
    assert_eq(data_bal("core.sched.catchup_cap", -1), 100, "dotted path");
    assert_eq(data_bal("core.no.such.key", 42), 42, "missing path -> default");
    log_set_expected(true);
    var _mismatch = data_bal("core.log", 7);
    log_set_expected(false);
    assert_eq(_mismatch, 7, "type mismatch -> default");
    return true;
}

function selftest_data_registry() {
    log_set_expected(true);
    var _n = data_register_type("selftest_rows", "data/selftest/bad_rows.json", selftest__validate_sample);
    var _n2 = data_reload("selftest_rows");
    log_set_expected(false);
    var _alpha = data_row("selftest_rows", "alpha");
    var _beta = data_has("selftest_rows", "beta");
    var _count = data_count("selftest_rows");
    var _ids = util_str_join(data_ids("selftest_rows"), ",");
    data_unregister_type("selftest_rows");
    assert_eq(_n, 2, "register loads valid rows");
    assert_eq(_n2, 2, "reload loads the same");
    assert_true(is_struct(_alpha) && _alpha.value == 1, "lookup by id");
    assert_true(!_beta, "invalid row absent");
    assert_eq(_count, 2, "count");
    assert_eq(_ids, "alpha,gamma", "ids in order");
    assert_eq(data_row("selftest_rows", "alpha"), undefined, "unregistered type -> undefined");
    assert_eq(data_count("no_such_type"), 0, "unknown type count 0");
    return true;
}

// =====================================================================================
// text
// =====================================================================================

function selftest_text_lookup() {
    assert_eq(T("debug.selftest.plain"), "Plain text", "plain key");
    var _w0 = log_count(LogLevel.WARN);
    log_set_expected(true);
    var _m1 = T("missing.key");
    var _m2 = T("missing.key");
    log_set_expected(false);
    assert_eq(_m1, "[missing.key]", "missing key -> [key]");
    assert_eq(_m2, "[missing.key]", "missing key again");
    assert_eq(log_count(LogLevel.WARN) - _w0, 1, "missing key logged once");
    assert_true(data_text_has("debug.boot.title"), "nested key flattened");
    return true;
}

function selftest_text_format() {
    assert_eq(T("debug.selftest.named", { name: "Vane" }), "Hello, Vane!", "{name} from struct");
    assert_eq(T("debug.selftest.indexed", [3, 10]), "3 of 10", "{0} {1} from array");
    assert_eq(data_text_format("{0}{1}", ["a", "b"]), "ab", "adjacent placeholders");
    assert_eq(data_text_format("no braces", []), "no braces", "no placeholders");
    assert_eq(data_text_format("open { brace", {}), "open { brace", "unclosed brace literal");
    log_set_expected(true);
    var _miss = data_text_format("x{missing}y", {}, "selftest");
    var _oob = data_text_format("{5}", [1], "selftest");
    log_set_expected(false);
    assert_eq(_miss, "x{missing}y", "unknown placeholder kept");
    assert_eq(_oob, "{5}", "index out of range kept");
    return true;
}

function selftest_text_duplicates() {
    var _saved = global.__text;
    try {
        global.__text = { lang: "selftest", map: {}, source: {}, count: 0 };
        log_set_expected(true);
        var _e1 = data_text_load_files(["data/selftest/text_dup.json"]);
        var _e2 = data_text_load_files(["data/selftest/text_dup.json"]);
        log_set_expected(false);
        assert_eq(_e1, 0, "first load clean");
        assert_eq(_e2, 2, "every key duplicated -> 2 errors");
        assert_eq(global.__text.count, 2, "first definitions kept");
        assert_eq(T("st.group.inner"), "Inner", "nested object flattened");
    } catch (_ex) {
        global.__text = _saved;
        log_set_expected(false);
        throw (_ex);
    }
    global.__text = _saved;
    log_set_expected(false);
    return true;
}

// =====================================================================================
// meta
// =====================================================================================

/// Fails only when SELFTEST_FORCE_FAIL is true (acceptance test 3).
function selftest_meta_force_fail() {
    return !SELFTEST_FORCE_FAIL;
}
