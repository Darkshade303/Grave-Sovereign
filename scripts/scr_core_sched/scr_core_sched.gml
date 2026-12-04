// scr_core_sched (IDE folder Core) — timers on two clocks + time-sliced job queue.
// Owner: Step 02. Dependency rule: may call util_, log_, assert_ only.
//
// Clocks: SchedClock.REAL advances by DT every Step (seconds). SchedClock.GAME advances ONLY through
// sched_advance_game(minutes) — Step 12's clock and Step 45's catch-up drive it (game minutes).
// Timers and jobs never hold closures: they store a callable NAME (registered with sched_register at boot)
// plus JSON-safe args/state, so they can be exported and restored (save module `core_sched`, Step 06).
// Transient owners (sched_set_transient_owner, e.g. the art loader "asset") are runtime-only: never exported,
// and kept across sched_import (their due times shift with the restored clocks).
//
// Callable signatures:
//   timer callable: fn(args, now, timer_id)        args = the JSON-safe array given when scheduling
//   job callable:   fn(state) -> true when done    state = JSON-safe struct, mutated in place between slices

enum SchedClock {
    REAL,
    GAME
}

/// @function Scheduler(budget_ms, catchup_cap)
/// @description The scheduler state. The game uses one instance in global.sched; tests may create private ones.
/// @param {Real} _budget_ms Job time budget per Step in ms
/// @param {Real} _catchup_cap Max fires of one repeating timer per clock advance
function Scheduler(_budget_ms = 1.5, _catchup_cap = 100) constructor {
    real_now = 0;
    game_now = 0;
    next_tid = 1;
    next_jid = 1;
    timers_real = [];          // sorted by (due, tid)
    timers_game = [];
    jobs = [];
    budget_us = max(50, _budget_ms * 1000);
    catchup_cap = max(1, floor(_catchup_cap));
    aging = 1;                 // effective job priority grows by this per Step waited
    advance_serial = 0;
    firing = undefined;        // timer struct currently being fired
}

/// @function sched_init(budget_ms, catchup_cap)
/// @description Creates the global scheduler and the callable registry (if missing).
function sched_init(_budget_ms = 1.5, _catchup_cap = 100) {
    if (!variable_global_exists("__sched_callables")) global.__sched_callables = {};
    if (!variable_global_exists("__sched_transient")) global.__sched_transient = {};
    global.sched = new Scheduler(_budget_ms, _catchup_cap);
}

/// @function sched_set_transient_owner(owner, on)
/// @description Marks an owner's timers and jobs as runtime-only (Step 06): sched_export skips them and
///              sched_import keeps them instead of replacing them. Used by systems whose state is not saved
///              (the art loader, owner "asset").
function sched_set_transient_owner(_owner, _on) {
    if (!variable_global_exists("__sched_transient")) global.__sched_transient = {};
    if (_on) global.__sched_transient[$ _owner] = true;
    else if (variable_struct_exists(global.__sched_transient, _owner)) variable_struct_remove(global.__sched_transient, _owner);
}

/// @function sched_is_transient_owner(owner)
/// @returns {Bool}
function sched_is_transient_owner(_owner) {
    return is_string(_owner) && _owner != "" && variable_global_exists("__sched_transient")
        && variable_struct_exists(global.__sched_transient, _owner);
}

/// @function sched_register(name, fn)
/// @description Registers a callable for timers/jobs. Call at boot, before anything is scheduled or imported.
function sched_register(_name, _fn) {
    if (!variable_global_exists("__sched_callables")) global.__sched_callables = {};
    if (!is_callable(_fn)) { assert_fail("sched_register: '" + string(_name) + "' is not callable"); return; }
    global.__sched_callables[$ _name] = _fn;
}

/// @function sched_has_callable(name)
/// @returns {Bool}
function sched_has_callable(_name) {
    return is_string(_name) && variable_struct_exists(global.__sched_callables, _name);
}

/// @function sched_now(clock)
/// @returns {Real} Current time of the clock (REAL: seconds, GAME: game minutes)
function sched_now(_clock) {
    var _S = global.sched;
    return (_clock == SchedClock.GAME) ? _S.game_now : _S.real_now;
}

/// Inserts a timer keeping the array sorted by (due, tid).
function sched__insert(_S, _t) {
    var _arr = (_t.clock == SchedClock.GAME) ? _S.timers_game : _S.timers_real;
    var _lo = 0;
    var _hi = array_length(_arr);
    while (_lo < _hi) {
        var _mid = (_lo + _hi) div 2;
        var _o = _arr[_mid];
        if (_o.due < _t.due || (_o.due == _t.due && _o.tid < _t.tid)) _lo = _mid + 1; else _hi = _mid;
    }
    array_insert(_arr, _lo, _t);
}

/// Shared constructor for timers.
function sched__add(_clock, _delay, _interval, _fn_name, _args, _owner) {
    var _S = global.sched;
    if (!sched_has_callable(_fn_name)) {
        log_warn("sched", "unknown callable '" + string(_fn_name) + "' - timer not scheduled");
        return -1;
    }
    var _clk = (_clock == SchedClock.GAME) ? SchedClock.GAME : SchedClock.REAL;
    var _t = {
        tid: _S.next_tid,
        clock: _clk,
        due: sched_now(_clk) + max(0, _delay),
        interval: max(0, _interval),
        fn_name: _fn_name,
        args: is_array(_args) ? _args : [],
        owner: string(_owner),
        cancelled: false,
        burst: 0,
        burst_serial: -1
    };
    _S.next_tid += 1;
    sched__insert(_S, _t);
    return _t.tid;
}

/// @function sched_after(clock, delay, fn_name, [args], [owner])
/// @description One-shot timer firing `delay` units from now (seconds for REAL, game minutes for GAME).
/// @returns {Real} Timer id, or -1 if fn_name is not registered
function sched_after(_clock, _delay, _fn_name, _args = [], _owner = "") {
    return sched__add(_clock, _delay, 0, _fn_name, _args, _owner);
}

/// @function sched_every(clock, interval, fn_name, [args], [owner], [first_delay])
/// @description Repeating timer. First fire after first_delay (default = interval). interval must be > 0.
/// @returns {Real} Timer id, or -1
function sched_every(_clock, _interval, _fn_name, _args = [], _owner = "", _first_delay = undefined) {
    if (!(_interval > 0)) { assert_fail("sched_every: interval must be > 0"); return -1; }
    return sched__add(_clock, _first_delay ?? _interval, _interval, _fn_name, _args, _owner);
}

/// Removes timers matching a predicate field from both clocks. Returns count.
function sched__cancel_where(_field, _value) {
    var _S = global.sched;
    var _count = 0;
    var _lists = [_S.timers_real, _S.timers_game];
    for (var _l = 0; _l < 2; _l++) {
        var _arr = _lists[_l];
        for (var _i = array_length(_arr) - 1; _i >= 0; _i--) {
            if (_arr[_i][$ _field] == _value) {
                array_delete(_arr, _i, 1);
                _count += 1;
            }
        }
    }
    var _f = _S.firing;
    if (_f != undefined && !_f.cancelled && _f[$ _field] == _value) {
        _f.cancelled = true;   // a repeating timer cancelling itself (or being cancelled) inside its own callback
        _count += 1;
    }
    return _count;
}

/// @function sched_cancel(timer_id)
/// @returns {Bool} True if a timer was cancelled
function sched_cancel(_tid) { return sched__cancel_where("tid", _tid) > 0; }

/// @function sched_cancel_name(fn_name)
/// @returns {Real} Timers cancelled
function sched_cancel_name(_fn_name) { return sched__cancel_where("fn_name", _fn_name); }

/// @function sched_cancel_owner(owner)
/// @returns {Real} Timers cancelled (jobs of that owner are cancelled too)
function sched_cancel_owner(_owner) {
    var _own = string(_owner);
    var _c = sched__cancel_where("owner", _own);
    var _jobs = global.sched.jobs;
    for (var _i = array_length(_jobs) - 1; _i >= 0; _i--) {
        if (_jobs[_i].owner == _own) { array_delete(_jobs, _i, 1); _c += 1; }
    }
    return _c;
}

/// @function sched_timer_count(clock)
/// @returns {Real}
function sched_timer_count(_clock) {
    var _S = global.sched;
    return array_length((_clock == SchedClock.GAME) ? _S.timers_game : _S.timers_real);
}

/// Fires every due timer of a clock up to `target`, in (due, tid) order, with the clock set to each due time.
function sched__run_until(_clock, _target) {
    var _S = global.sched;
    _S.advance_serial += 1;
    var _serial = _S.advance_serial;
    var _arr = (_clock == SchedClock.GAME) ? _S.timers_game : _S.timers_real;
    while (array_length(_arr) > 0) {
        var _t = _arr[0];
        if (_t.due > _target) break;
        array_delete(_arr, 0, 1);
        if (_clock == SchedClock.GAME) _S.game_now = _t.due; else _S.real_now = _t.due;

        var _fn = global.__sched_callables[$ _t.fn_name];
        if (_fn == undefined) {
            log_warn("sched", "timer " + string(_t.tid) + ": callable '" + _t.fn_name + "' vanished - dropped");
            continue;
        }
        _S.firing = _t;
        try {
            _fn(_t.args, _t.due, _t.tid);
        } catch (_ex) {
            log_error("sched", "timer " + string(_t.tid) + " '" + _t.fn_name + "' threw: " + log_exception_text(_ex));
        }
        _S.firing = undefined;

        if (_t.interval > 0 && !_t.cancelled) {
            if (_t.burst_serial != _serial) { _t.burst_serial = _serial; _t.burst = 0; }
            _t.burst += 1;
            if (_t.burst >= _S.catchup_cap && _t.due + _t.interval <= _target) {
                var _skip = floor((_target - _t.due) / _t.interval) + 1;
                log_once("sched_cap_" + _t.fn_name, LogLevel.WARN, "sched",
                    "repeating timer '" + _t.fn_name + "' hit the catch-up cap (" + string(_S.catchup_cap) + "); skipped " + string(_skip - 1) + " fires");
                _t.due += _skip * _t.interval;
            } else {
                _t.due += _t.interval;
            }
            sched__insert(_S, _t);
        }
    }
    if (_clock == SchedClock.GAME) _S.game_now = max(_S.game_now, _target); else _S.real_now = max(_S.real_now, _target);
}

/// @function sched_advance_game(minutes)
/// @description Advances the game clock (normal ticks and big jumps alike); due timers fire in order.
function sched_advance_game(_minutes) {
    if (!(_minutes > 0)) return;
    sched__run_until(SchedClock.GAME, global.sched.game_now + _minutes);
}

/// @function sched_tick_real(dt)
/// @description Advances the real clock by dt seconds and fires due real timers.
function sched_tick_real(_dt) {
    if (!(_dt > 0)) return;
    sched__run_until(SchedClock.REAL, global.sched.real_now + _dt);
}

/// @function sched_update()
/// @description Once per Step (obj_game): real clock += DT, then the job queue within budget.
function sched_update() {
    sched_tick_real(DT);
    sched_jobs_run();
}

// =====================================================================================
// Time-sliced jobs
// =====================================================================================

/// @function sched_job_add(fn_name, state, [priority], [owner])
/// @description Queues a job. Each Step the job callable is called at most once (fn(state) -> true when done)
///              while budget remains. Highest effective priority first (priority + aging * Steps waited), so
///              low-priority jobs cannot starve. The first job of a Step always runs.
/// @returns {Real} Job id, or -1 if fn_name is not registered
function sched_job_add(_fn_name, _state, _priority = 0, _owner = "") {
    var _S = global.sched;
    if (!sched_has_callable(_fn_name)) {
        log_warn("sched", "unknown job callable '" + string(_fn_name) + "' - job not queued");
        return -1;
    }
    var _j = { jid: _S.next_jid, fn_name: _fn_name, state: _state, priority: _priority, owner: string(_owner), waited: 0, ran: false };
    _S.next_jid += 1;
    array_push(_S.jobs, _j);
    return _j.jid;
}

/// @function sched_job_cancel(job_id)
/// @returns {Bool}
function sched_job_cancel(_jid) {
    var _jobs = global.sched.jobs;
    for (var _i = array_length(_jobs) - 1; _i >= 0; _i--) {
        if (_jobs[_i].jid == _jid) { array_delete(_jobs, _i, 1); return true; }
    }
    return false;
}

/// @function sched_job_count()
/// @returns {Real}
function sched_job_count() {
    return array_length(global.sched.jobs);
}

/// @function sched_jobs_run([budget_us])
/// @description Runs job slices until the budget (microseconds, default the scheduler's) is used.
/// @returns {Real} Slices run this call
function sched_jobs_run(_budget_us = undefined) {
    var _S = global.sched;
    var _jobs = _S.jobs;
    var _n = array_length(_jobs);
    if (_n == 0) return 0;
    var _budget = _budget_us ?? _S.budget_us;
    var _t0 = get_timer();
    for (var _i = 0; _i < _n; _i++) _jobs[_i].ran = false;
    var _slices = 0;
    while (true) {
        // pick the not-yet-run job with the highest effective priority (ties: oldest jid)
        var _best = -1;
        var _best_p = -infinity;
        var _m = array_length(_jobs);
        for (var _k = 0; _k < _m; _k++) {
            var _jb = _jobs[_k];
            if (_jb.ran) continue;
            var _p = _jb.priority + _S.aging * _jb.waited;
            if (_p > _best_p) { _best_p = _p; _best = _k; }
        }
        if (_best < 0) break;
        var _job = _jobs[_best];
        _job.ran = true;
        _job.waited = 0;
        var _fn = global.__sched_callables[$ _job.fn_name];
        var _done = true;
        if (_fn != undefined) {
            try {
                _done = _fn(_job.state);
            } catch (_ex) {
                log_error("sched", "job " + string(_job.jid) + " '" + _job.fn_name + "' threw: " + log_exception_text(_ex) + " - job removed");
                _done = true;
            }
        }
        _slices += 1;
        if (_done == true) {
            // index may have shifted if the callable cancelled jobs: find by reference
            for (var _d = array_length(_jobs) - 1; _d >= 0; _d--) {
                if (_jobs[_d] == _job) { array_delete(_jobs, _d, 1); break; }
            }
        }
        if (get_timer() - _t0 >= _budget) break;
    }
    var _left = array_length(_jobs);
    for (var _w = 0; _w < _left; _w++) if (!_jobs[_w].ran) _jobs[_w].waited += 1;
    return _slices;
}

// =====================================================================================
// Export / import as plain data. The save module `core_sched` (scr_save, Step 06) calls these.
// =====================================================================================

/// @function sched_export()
/// @description Transient owners (sched_set_transient_owner) are skipped.
/// @returns {Struct} JSON-safe {real_now, game_now, next_tid, next_jid, timers: [...], jobs: [...]}
function sched_export() {
    var _S = global.sched;
    var _timers = [];
    var _lists = [_S.timers_real, _S.timers_game];
    for (var _l = 0; _l < 2; _l++) {
        var _arr = _lists[_l];
        var _n = array_length(_arr);
        for (var _i = 0; _i < _n; _i++) {
            var _t = _arr[_i];
            if (_t.cancelled || sched_is_transient_owner(_t.owner)) continue;
            array_push(_timers, { tid: _t.tid, clock: _t.clock, due: _t.due, interval: _t.interval,
                fn_name: _t.fn_name, args: util_deep_copy(_t.args), owner: _t.owner });
        }
    }
    var _jobs = [];
    var _m = array_length(_S.jobs);
    for (var _j = 0; _j < _m; _j++) {
        var _jb = _S.jobs[_j];
        if (sched_is_transient_owner(_jb.owner)) continue;
        array_push(_jobs, { jid: _jb.jid, fn_name: _jb.fn_name, state: util_deep_copy(_jb.state), priority: _jb.priority, owner: _jb.owner });
    }
    return { real_now: _S.real_now, game_now: _S.game_now, next_tid: _S.next_tid, next_jid: _S.next_jid, timers: _timers, jobs: _jobs };
}

/// @function sched_import(data)
/// @description Replaces timers and jobs of global.sched with the exported data. Entries whose callable is not
///              registered are dropped with a WARN. Clocks and id counters are restored (never moved backwards for ids).
///              Timers/jobs of transient owners already in the scheduler are kept (due times shifted by the clock
///              change, so their remaining delay is unchanged); transient entries in data are ignored.
/// @returns {Real} Entries dropped (0 = clean import), or -1 if data is malformed (scheduler unchanged)
function sched_import(_data) {
    if (!is_struct(_data) || !is_array(_data[$ "timers"])) {
        log_warn("sched", "sched_import: malformed data");
        return -1;
    }
    var _S = global.sched;
    // keep runtime-only entries (e.g. the art loader job)
    var _keep_t = [];
    var _keep_j = [];
    var _lists = [_S.timers_real, _S.timers_game];
    for (var _l = 0; _l < 2; _l++) {
        var _arr = _lists[_l];
        for (var _k = 0; _k < array_length(_arr); _k++) {
            if (!_arr[_k].cancelled && sched_is_transient_owner(_arr[_k].owner)) array_push(_keep_t, _arr[_k]);
        }
    }
    for (var _k2 = 0; _k2 < array_length(_S.jobs); _k2++) {
        if (sched_is_transient_owner(_S.jobs[_k2].owner)) array_push(_keep_j, _S.jobs[_k2]);
    }
    var _old_real = _S.real_now;
    var _old_game = _S.game_now;
    _S.real_now = sched__num(_data, "real_now", 0);
    _S.game_now = sched__num(_data, "game_now", 0);
    _S.next_tid = max(_S.next_tid, sched__num(_data, "next_tid", 1));
    _S.next_jid = max(_S.next_jid, sched__num(_data, "next_jid", 1));
    _S.timers_real = [];
    _S.timers_game = [];
    _S.jobs = [];
    for (var _kt = 0; _kt < array_length(_keep_t); _kt++) {
        var _kept = _keep_t[_kt];
        _kept.due += (_kept.clock == SchedClock.GAME) ? (_S.game_now - _old_game) : (_S.real_now - _old_real);
        _S.next_tid = max(_S.next_tid, _kept.tid + 1);
        sched__insert(_S, _kept);
    }
    for (var _kj = 0; _kj < array_length(_keep_j); _kj++) {
        array_push(_S.jobs, _keep_j[_kj]);
        _S.next_jid = max(_S.next_jid, _keep_j[_kj].jid + 1);
    }
    var _dropped = 0;
    var _timers = _data.timers;
    var _n = array_length(_timers);
    for (var _i = 0; _i < _n; _i++) {
        var _src = _timers[_i];
        var _name = is_struct(_src) ? _src[$ "fn_name"] : undefined;
        if (is_struct(_src) && sched_is_transient_owner(_src[$ "owner"])) continue;
        if (!sched_has_callable(_name)) {
            log_warn("sched", "import: unknown callable '" + string(_name) + "' - timer dropped");
            _dropped += 1;
            continue;
        }
        var _t = {
            tid: sched__num(_src, "tid", _S.next_tid),
            clock: (sched__num(_src, "clock", 0) == SchedClock.GAME) ? SchedClock.GAME : SchedClock.REAL,
            due: sched__num(_src, "due", 0),
            interval: max(0, sched__num(_src, "interval", 0)),
            fn_name: _name,
            args: is_array(_src[$ "args"]) ? util_deep_copy(_src.args) : [],
            owner: string(_src[$ "owner"] ?? ""),
            cancelled: false,
            burst: 0,
            burst_serial: -1
        };
        _S.next_tid = max(_S.next_tid, _t.tid + 1);
        sched__insert(_S, _t);
    }
    var _jobs = is_array(_data[$ "jobs"]) ? _data.jobs : [];
    var _m = array_length(_jobs);
    for (var _j = 0; _j < _m; _j++) {
        var _js = _jobs[_j];
        var _jn = is_struct(_js) ? _js[$ "fn_name"] : undefined;
        if (is_struct(_js) && sched_is_transient_owner(_js[$ "owner"])) continue;
        if (!sched_has_callable(_jn)) {
            log_warn("sched", "import: unknown job callable '" + string(_jn) + "' - job dropped");
            _dropped += 1;
            continue;
        }
        var _jid = sched__num(_js, "jid", _S.next_jid);
        array_push(_S.jobs, { jid: _jid, fn_name: _jn, state: util_deep_copy(_js[$ "state"]), priority: sched__num(_js, "priority", 0),
            owner: string(_js[$ "owner"] ?? ""), waited: 0, ran: false });
        _S.next_jid = max(_S.next_jid, _jid + 1);
    }
    return _dropped;
}

/// Numeric field reader used by import (local helper; sched must not depend on the data module).
function sched__num(_s, _key, _default) {
    var _v = _s[$ _key];
    return is_numeric(_v) ? _v : _default;
}
