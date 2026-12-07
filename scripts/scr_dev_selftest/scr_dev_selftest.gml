// scr_dev_selftest (IDE folder Debug) — selftest runner: registry, run all / one / prefix, manual-only tests,
// timing, report file, console + overlay badge. Owner: Step 04 (replaces the Step 02 boot runner).
// Docs: docs/systems/dev_tools.md.
//
// A selftest is a function that returns true and fails through assert_* or a throw. Names are "module.case"
// (lowercase, e.g. "util.math", "input.ctx_token_depth"). Each module registers its tests from one function
// (selftest_register_core, selftest_register_input_render, selftest_register_dev, ...) called by obj_game in DEBUG.

#macro SELFTEST_REPORT_FILE "selftest_last.txt"

/// @function selftest_init()
/// @description Creates an empty registry. Called once at boot before any selftest_register_* function.
function selftest_init() {
    global.__selftests = { names: [], fns: [], manual: [], index: {}, last: undefined, running: false };
}

/// @function selftest_register(name, fn, [manual_only])
/// @description Registers a test. A second registration of the same name replaces the first (WARN).
/// @param {String} _name "module.case"
/// @param {Function} _fn Returns true; fails via assert_* / throw
/// @param {Bool} _manual_only True = skipped by run-all and prefix runs; runs only when named exactly
function selftest_register(_name, _fn, _manual_only = false) {
    if (!variable_global_exists("__selftests")) selftest_init();
    var _S = global.__selftests;
    var _dot = string_pos(".", _name);
    if (_dot < 2 || _dot == string_length(_name) || string_lower(_name) != _name || string_pos(" ", _name) > 0) {
        log_warn("selftest", "name '" + _name + "' should be lowercase module.case");
    }
    var _i = _S.index[$ _name];
    if (_i != undefined) {
        log_warn("selftest", "'" + _name + "' registered twice; the new one replaces it");
        _S.fns[_i] = _fn;
        _S.manual[_i] = _manual_only;
        return;
    }
    _S.index[$ _name] = array_length(_S.names);
    array_push(_S.names, _name);
    array_push(_S.fns, _fn);
    array_push(_S.manual, _manual_only);
}

/// @function selftest_count()
/// @returns {Real} Registered tests (manual-only included)
function selftest_count() {
    return array_length(global.__selftests.names);
}

/// @function selftest_names()
/// @returns {Array<String>} Registered names in registration order (new array)
function selftest_names() {
    var _src = global.__selftests.names;
    var _out = array_create(array_length(_src), "");
    array_copy(_out, 0, _src, 0, array_length(_src));
    return _out;
}

/// @function selftest_is_manual(name)
/// @returns {Bool}
function selftest_is_manual(_name) {
    var _S = global.__selftests;
    var _i = _S.index[$ _name];
    return (_i != undefined) && _S.manual[_i];
}

/// @function selftest_last()
/// @returns {Struct|Undefined} Result of the last non-quiet run (see selftest_run)
function selftest_last() {
    if (!variable_global_exists("__selftests")) return undefined;
    return global.__selftests.last;
}

/// @function selftest_run([filter], [quiet])
/// @description Runs tests. filter "" = every test except manual-only ones; an exact name = that test (manual
///              ones too); otherwise a prefix: "util" or "util." runs every non-manual "util.*" test.
///              Each test runs in try/catch and is timed. One PASS/FAIL log line per test, then
///              "SELFTEST: N passed, M failed (x s)". Writes dev/selftest_last.txt and sets the overlay badge.
///              quiet = no log lines, report or badge (the runner's own selftest uses it).
/// @returns {Struct} {passed, failed, ran, failed_names, failed_msgs, ms, filter}
function selftest_run(_filter = "", _quiet = false) {
    var _S = global.__selftests;
    var _res = { passed: 0, failed: 0, ran: 0, failed_names: [], failed_msgs: [], ms: 0, filter: _filter };
    if (_S.running) {
        if (!_quiet) log_warn("selftest", "selftest_run called while tests are running - ignored");
        return _res;
    }
    var _pick = selftest__select(_filter);
    if (array_length(_pick) == 0) {
        if (!_quiet) log_warn("selftest", "no selftest matches '" + _filter + "' (names are module.case)");
        return _res;
    }
    _S.running = true;
    var _t_all = get_timer();
    var _n = array_length(_pick);
    for (var _k = 0; _k < _n; _k++) {
        var _i = _pick[_k];
        var _name = _S.names[_i];
        var _a0 = assert_failure_count();
        var _ok = false;
        var _why = "";
        var _t0 = get_timer();
        try {
            _ok = (_S.fns[_i]() == true);
            if (!_ok) _why = "did not return true";
        } catch (_ex) {
            _ok = false;
            _why = log_exception_text(_ex);
        }
        log_set_expected(false);                   // in case a test threw while provoking errors
        input__test_cleanup();                     // in case an input test threw inside test mode
        if (assert_failure_count() != _a0) {
            if (_ok) _why = "an assert failed";
            _ok = false;
        }
        _res.ran += 1;
        if (_ok) {
            _res.passed += 1;
            if (!_quiet) log_info("selftest", "PASS " + _name + " (" + string_format((get_timer() - _t0) / 1000, 1, 2) + " ms)");
        } else {
            array_push(_res.failed_names, _name);
            array_push(_res.failed_msgs, _why);
            if (!_quiet) log_error("selftest", "FAIL " + _name + " :: " + _why);
        }
    }
    _S.running = false;
    _res.ms = (get_timer() - _t_all) / 1000;
    _res.failed = array_length(_res.failed_names);
    if (_quiet) return _res;
    hud_feed_clear();   // notices raised by the tests' pretend hero must not show in the game
    ui_toast_clear();

    var _summary = "SELFTEST: " + string(_res.passed) + " passed, " + string(_res.failed) + " failed ("
        + string_format(_res.ms / 1000, 1, 2) + " s)" + (_filter != "" ? (" [" + _filter + "]") : "")
        + (_res.failed > 0 ? (" :: " + util_str_join(_res.failed_names, ", ")) : "");
    if (_res.failed > 0) log_error("selftest", _summary); else log_info("selftest", _summary);
    _S.last = _res;
    if (_res.failed > 0) dev_overlay_badge(string(_res.failed) + " fail", c_red, -1);
    else dev_overlay_badge(string(_res.passed) + " pass", c_lime, DEV_BADGE_FRAMES);
    selftest__write_report(_res, _summary);
    return _res;
}

/// Indices of the tests a filter selects (see selftest_run).
function selftest__select(_filter) {
    var _S = global.__selftests;
    var _out = [];
    var _exact = _S.index[$ _filter];
    if (_filter != "" && _exact != undefined) {
        array_push(_out, _exact);
        return _out;
    }
    var _pre = _filter;
    if (_pre != "" && string_char_at(_pre, string_length(_pre)) != ".") _pre += ".";
    var _pl = string_length(_pre);
    var _n = array_length(_S.names);
    for (var _i = 0; _i < _n; _i++) {
        if (_S.manual[_i]) continue;
        if (_pl == 0 || string_copy(_S.names[_i], 1, _pl) == _pre) array_push(_out, _i);
    }
    return _out;
}

/// Writes dev/selftest_last.txt (summary, failures with messages, date).
function selftest__write_report(_res, _summary) {
    var _dir = game_save_id + "dev/";
    var _path = _dir + SELFTEST_REPORT_FILE;
    try {
        if (!directory_exists(_dir)) directory_create(_dir);
        var _f = file_text_open_write(_path);
        if (_f < 0) throw ("cannot open");
        file_text_write_string(_f, _summary);
        file_text_writeln(_f);
        file_text_write_string(_f, "date " + date_datetime_string(date_current_datetime()) + " | build " + GM_build_type
            + " | runtime " + GM_runtime_version);
        file_text_writeln(_f);
        for (var _i = 0; _i < _res.failed; _i++) {
            file_text_write_string(_f, "FAIL " + _res.failed_names[_i] + " :: " + _res.failed_msgs[_i]);
            file_text_writeln(_f);
        }
        file_text_close(_f);
    } catch (_ex) {
        log_once("selftest_report", LogLevel.WARN, "selftest", "cannot write " + _path + ": " + log_exception_text(_ex));
    }
}
