// scr_core_log (IDE folder Core) — leveled logging (IDE Output + logs/nm.log + ring buffer), log-once, asserts,
// uncaught-exception handler. Owner: Step 02.
// Dependency rule: log/assert may call util_ only. They never call rng_, evt_, sched_, data_ or T().
// Error policy (docs/systems/core.md): DEBUG -> a failed assert logs ERROR + callstack and THROWS;
// release -> it logs ERROR and returns false so the caller can use its fallback.

/// Log levels (ordered). Append only.
enum LogLevel {
    DBG,          // not "DEBUG": that name is the build macro in scr_config
    INFO,
    WARN,
    ERROR
}

#macro LOG_FILE_NAME      "nm.log"
#macro LOG_PREV_FILE_NAME "nm.prev.log"
#macro LOG_FLUSH_FRAMES   60          // flush pending lines at least once per second (60 Steps)

/// @function log_init(ring_size)
/// @description Opens logs/nm.log in the save directory (previous run -> nm.prev.log), first line = absolute path.
///              Installs the uncaught-exception handler. Safe to call once at boot. If the file cannot be
///              opened the log keeps working through IDE Output and the ring buffer.
/// @param {Real} _ring_size Lines kept in memory for the Step 04 console (balance core.log.ring_size)
function log_init(_ring_size = 500) {
    var _dir = game_save_id + "logs/";
    global.__log = {
        min_level: DEBUG ? LogLevel.DBG : LogLevel.INFO,
        level_names: ["DEBUG", "INFO ", "WARN ", "ERROR"],
        counts: [0, 0, 0, 0],
        ring: [],
        ring_lv: [],           // LogLevel of each ring line (console colours)
        ring_size: 0,
        seq: 0,                // lines written since boot (the console pulls lines it has not seen yet)
        cat_min: {},           // per-category minimum level overrides (console `log level <lv> <cat>`)
        ring_head: 0,          // next write slot
        ring_count: 0,
        pending: [],           // lines waiting to be appended to the file
        frames_since_flush: 0,
        file_ok: false,
        path: _dir + LOG_FILE_NAME,
        prev_path: _dir + LOG_PREV_FILE_NAME,
        once: {},              // log_once keys already seen
        expected: false,       // selftests set this while provoking errors on purpose
        assert_failures: 0,    // unexpected failed asserts (the selftest runner compares before/after)
        assert_expected: 0     // failed asserts provoked on purpose while `expected` was set
    };
    log_set_ring_size(_ring_size);

    // Rotate and open the file.
    var _L = global.__log;
    try {
        if (!directory_exists(_dir)) directory_create(_dir);
        if (file_exists(_L.path)) {
            if (file_exists(_L.prev_path)) file_delete(_L.prev_path);
            file_rename(_L.path, _L.prev_path);
        }
        var _f = file_text_open_write(_L.path);
        if (_f >= 0) {
            file_text_write_string(_f, _L.path);
            file_text_writeln(_f);
            file_text_write_string(_f, GAME_TITLE + " log | " + date_datetime_string(date_current_datetime())
                + " | runtime " + GM_runtime_version + " | build " + GM_build_type);
            file_text_writeln(_f);
            file_text_close(_f);
            _L.file_ok = true;
        }
    } catch (_ex) {
        _L.file_ok = false;
    }
    if (!_L.file_ok) {
        show_debug_message("log: WARNING cannot open " + _L.path + " - logging to IDE Output only");
    }

    exception_unhandled_handler(log__on_unhandled);
    log_info("log", "log file: " + _L.path + (_L.file_ok ? "" : " (NOT WRITABLE)"));
}

/// @function log_set_ring_size(n)
/// @description Resizes the in-memory ring buffer (clears it). n is clamped to [16, 10000].
function log_set_ring_size(_n) {
    var _L = global.__log;
    var _size = clamp(floor(is_numeric(_n) ? _n : 500), 16, 10000);
    if (_size == _L.ring_size) return;
    _L.ring = array_create(_size, "");
    _L.ring_lv = array_create(_size, LogLevel.INFO);
    _L.ring_size = _size;
    _L.seq = 0;
    _L.ring_head = 0;
    _L.ring_count = 0;
}

/// @function log_set_min_level(level)
/// @description Lines below this LogLevel are dropped (not counted, not written).
function log_set_min_level(_level) {
    global.__log.min_level = clamp(_level, LogLevel.DBG, LogLevel.ERROR);
}

/// @function log_get_min_level()
/// @returns {Real} Global minimum LogLevel
function log_get_min_level() {
    return global.__log.min_level;
}

/// @function log_set_category_level(category, level)
/// @description Per-category minimum level; it replaces the global minimum for that category.
/// @param {String} _cat Category, e.g. "data"
/// @param {Real} _level LogLevel, or -1 to remove the override
function log_set_category_level(_cat, _level) {
    var _L = global.__log;
    if (_level < 0) {
        if (variable_struct_exists(_L.cat_min, _cat)) variable_struct_remove(_L.cat_min, _cat);
        return;
    }
    _L.cat_min[$ _cat] = clamp(_level, LogLevel.DBG, LogLevel.ERROR);
}

/// @function log_level_from_name(name)
/// @param {String} _name "debug", "info", "warn" or "error" (any case)
/// @returns {Real} LogLevel, or -1 if unknown
function log_level_from_name(_name) {
    switch (string_lower(string(_name))) {
        case "debug": case "dbg": return LogLevel.DBG;
        case "info": return LogLevel.INFO;
        case "warn": case "warning": return LogLevel.WARN;
        case "error": return LogLevel.ERROR;
    }
    return -1;
}

/// @function log_seq()
/// @returns {Real} Lines written since boot (or since the last ring resize); pair with log_ring_line
function log_seq() {
    return global.__log.seq;
}

/// @function log_ring_line(seq)
/// @description Line number `seq` (0-based, < log_seq()) if it is still in the ring buffer.
/// @returns {String|Undefined}
function log_ring_line(_seq) {
    var _L = global.__log;
    if (_seq < 0 || _seq >= _L.seq || _seq < _L.seq - _L.ring_count) return undefined;
    return _L.ring[_seq mod _L.ring_size];
}

/// @function log_ring_level(seq)
/// @returns {Real} LogLevel of line `seq` (INFO if it left the ring)
function log_ring_level(_seq) {
    var _L = global.__log;
    if (_seq < 0 || _seq >= _L.seq || _seq < _L.seq - _L.ring_count) return LogLevel.INFO;
    return _L.ring_lv[_seq mod _L.ring_size];
}

/// @function log_set_expected(flag)
/// @description While true, every line is prefixed "(expected) " — selftests use it when provoking errors on purpose.
function log_set_expected(_flag) {
    global.__log.expected = _flag;
}

/// @function log_write(level, category, msg)
/// @description Core writer: IDE Output, ring buffer, pending file lines. WARN and ERROR flush immediately.
/// @param {Real} _level LogLevel
/// @param {String} _cat Short category, e.g. "data", "evt"
/// @param {String} _msg Message
function log_write(_level, _cat, _msg) {
    var _L = global.__log;
    var _cm = _L.cat_min[$ _cat];
    if (_level < (_cm ?? _L.min_level)) return;
    var _lv = clamp(_level, LogLevel.DBG, LogLevel.ERROR);
    _L.counts[_lv] += 1;
    var _line = "[" + string_format(current_time / 1000, 7, 3) + "] " + _L.level_names[_lv] + " "
        + (_L.expected ? "(expected) " : "") + _cat + ": " + string(_msg);
    show_debug_message(_line);

    _L.ring[_L.ring_head] = _line;
    _L.ring_lv[_L.ring_head] = _lv;
    _L.seq += 1;
    _L.ring_head = (_L.ring_head + 1) mod _L.ring_size;
    if (_L.ring_count < _L.ring_size) _L.ring_count += 1;

    if (_L.file_ok) {
        array_push(_L.pending, _line);
        if (_lv >= LogLevel.WARN) log_flush();
    }
}

/// @function log_debug(category, msg)
function log_debug(_cat, _msg) { log_write(LogLevel.DBG, _cat, _msg); }
/// @function log_info(category, msg)
function log_info(_cat, _msg) { log_write(LogLevel.INFO, _cat, _msg); }
/// @function log_warn(category, msg)
function log_warn(_cat, _msg) { log_write(LogLevel.WARN, _cat, _msg); }
/// @function log_error(category, msg)
function log_error(_cat, _msg) { log_write(LogLevel.ERROR, _cat, _msg); }

/// @function log_once(key, level, category, msg)
/// @description Logs only the first time `key` is seen this session.
/// @returns {Bool} True if the line was written now
function log_once(_key, _level, _cat, _msg) {
    var _once = global.__log.once;
    if (variable_struct_exists(_once, _key)) return false;
    _once[$ _key] = true;
    log_write(_level, _cat, _msg);
    return true;
}

/// @function log_flush()
/// @description Appends pending lines to the log file (open/append/close). Disables file output on failure.
function log_flush() {
    var _L = global.__log;
    var _n = array_length(_L.pending);
    _L.frames_since_flush = 0;
    if (_n == 0 || !_L.file_ok) return;
    var _f = file_text_open_append(_L.path);
    if (_f < 0) {
        _L.file_ok = false;
        array_resize(_L.pending, 0);
        show_debug_message("log: WARNING lost access to " + _L.path + " - file logging disabled");
        return;
    }
    for (var _i = 0; _i < _n; _i++) {
        file_text_write_string(_f, _L.pending[_i]);
        file_text_writeln(_f);
    }
    file_text_close(_f);
    array_resize(_L.pending, 0);
}

/// @function log_update()
/// @description Call once per Step (obj_game). Flushes at least every LOG_FLUSH_FRAMES Steps.
function log_update() {
    var _L = global.__log;
    _L.frames_since_flush += 1;
    if (_L.frames_since_flush >= LOG_FLUSH_FRAMES) log_flush();
}

/// @function log_shutdown()
/// @description Final flush (obj_game Clean Up).
function log_shutdown() {
    if (!variable_global_exists("__log")) return;
    log_flush();
}

/// @function log_recent(max_lines)
/// @returns {Array<String>} Up to max_lines most recent lines, oldest first (new array; for the Step 04 console)
function log_recent(_max) {
    var _L = global.__log;
    var _n = min(_L.ring_count, max(0, floor(_max)));
    var _out = array_create(_n, "");
    var _start = _L.ring_head - _n;
    for (var _i = 0; _i < _n; _i++) {
        var _slot = _start + _i;
        if (_slot < 0) _slot += _L.ring_size;
        _out[_i] = _L.ring[_slot];
    }
    return _out;
}

/// @function log_count(level)
/// @returns {Real} Lines written at this LogLevel since boot
function log_count(_level) {
    return global.__log.counts[clamp(_level, LogLevel.DBG, LogLevel.ERROR)];
}

/// @function log_file_path()
/// @returns {String} Absolute path of the current log file
function log_file_path() {
    return global.__log.path;
}

/// @function log_exception_text(ex)
/// @returns {String} Readable text for a caught exception (struct from the runtime, or a thrown string/value)
function log_exception_text(_ex) {
    if (is_struct(_ex)) {
        var _m = _ex[$ "message"];
        if (is_string(_m)) return _m;
        return string(_ex);
    }
    return string(_ex);
}

/// Uncaught exception handler (installed by log_init). Logs, flushes, shows the error, then the runtime exits.
function log__on_unhandled(_ex) {
    var _long = is_struct(_ex) ? (_ex[$ "longMessage"] ?? log_exception_text(_ex)) : string(_ex);
    var _stack = is_struct(_ex) ? (_ex[$ "stacktrace"] ?? []) : [];
    var _st = is_array(_stack) ? util_str_join(_stack, "\n    ") : string(_stack);
    log_error("crash", "UNHANDLED EXCEPTION: " + _long + "\n    " + _st);
    log_flush();
    show_message(GAME_TITLE + " crashed.\n\n" + _long + "\n\nLog: " + global.__log.path);
    return 0;
}

// =====================================================================================
// Asserts. Return true on pass. On failure: ERROR + callstack; DEBUG throws, release returns false.
// =====================================================================================

/// @function assert_fail(msg)
/// @returns {Bool} false (release); throws in DEBUG
function assert_fail(_msg) {
    var _L = global.__log;
    if (_L.expected) _L.assert_expected += 1; else _L.assert_failures += 1;
    var _stack = debug_get_callstack(12);
    log_error("assert", "ASSERT FAILED: " + string(_msg) + "\n    " + util_str_join(_stack, "\n    "));
    if (DEBUG) throw ("assert failed: " + string(_msg));
    return false;
}

/// @function assert_true(cond, msg)
/// @returns {Bool}
function assert_true(_cond, _msg) {
    if (_cond) return true;
    return assert_fail(_msg);
}

/// @function assert_eq(actual, expected, msg)
/// @description Numbers compare numerically (real/int64/bool mix allowed); otherwise types must match and values be ==.
///              Arrays/structs compare by reference.
/// @returns {Bool}
function assert_eq(_a, _b, _msg) {
    var _same;
    if (is_numeric(_a) && is_numeric(_b)) _same = (_a == _b);
    else if (typeof(_a) != typeof(_b)) _same = false;
    else _same = (_a == _b);
    if (_same) return true;
    return assert_fail(string(_msg) + " (got " + string(_a) + ", expected " + string(_b) + ")");
}

/// @function assert_near(actual, expected, eps, msg)
/// @returns {Bool}
function assert_near(_a, _b, _eps, _msg) {
    if (is_numeric(_a) && is_numeric(_b) && abs(_a - _b) <= _eps) return true;
    return assert_fail(string(_msg) + " (got " + string(_a) + ", expected " + string(_b) + " +/- " + string(_eps) + ")");
}

/// @function assert_failure_count()
/// @returns {Real} Unexpected failed asserts since boot (the selftest runner compares before/after)
function assert_failure_count() {
    return global.__log.assert_failures;
}

/// @function assert_expected_count()
/// @returns {Real} Failed asserts provoked on purpose (while log_set_expected(true)) since boot
function assert_expected_count() {
    return global.__log.assert_expected;
}
