// scr_clock (IDE folder Time) — world clock and calendar: integer game minutes + a carried sub-minute fraction,
// derived hour / day / season / year / weekday / moon, ordered clock events, pause tokens, a resumable time warp, and
// the `clock` save module. Owner: Step 12. Docs: docs/systems/time_weather.md.
// Dependency rule: may call util_, log_, assert_, evt_, sched_ (game clock), data_ (only through cfg from obj_game).
//
// Calendar (Master Brief §3): 1440 min per day, 4 seasons x 28 days, 112-day year, 7-day week. total = 0 is year 1,
// spring day 1, 00:00. The Step 02 scheduler's GAME clock is kept equal to `total`: every advance goes through
// clock__advance_to, which moves the scheduler in the same segments, so game timers and clock events interleave in
// time order. Segments end on every event boundary (each full hour, the day's dawn and dusk), so a warp of N minutes
// fires exactly the events that stepping minute by minute would, in the same order.
//
// The core functions take a clock struct C (selftests run private clocks that record events instead of emitting
// them and leave the scheduler alone); the public clock_* functions use global.__clock.

#macro CLOCK_DAY            1440
#macro CLOCK_SEASON_DAYS    28
#macro CLOCK_SEASONS        4
#macro CLOCK_YEAR_DAYS      112
#macro CLOCK_WEEK           7

/// @function clock__create(cfg)
/// @description New clock struct from cfg {scale, start {year, season, day, hour, minute}, dawn {season: "HH:MM"},
///              dusk {...}, pause_states [names], moon_cycle_days, moon_phases, warp_slice_min, warp_ms}. Pure: no
///              events, no scheduler (emit / sync_sched false); clock_init turns both on for the game clock.
/// @returns {Struct}
function clock__create(_cfg) {
    var _names = ["spring", "summer", "autumn", "winter"];
    var _C = {
        total: 0, frac: 0,
        scale_def: max(0, data_get(_cfg, "scale", TIME_SCALE)), scale_ovr: -1,
        tokens: {}, token_n: 0, state_paused: false, pause_names: {},
        dawn: array_create(CLOCK_SEASONS, 360), dusk: array_create(CLOCK_SEASONS, 1140),
        names: _names, start_total: 0,
        moon_days: max(1, floor(data_get(_cfg, "moon_cycle_days", 14))), moon_phases: max(1, floor(data_get(_cfg, "moon_phases", 8))),
        slice_min: max(1, floor(data_get(_cfg, "warp_slice_min", 10))), warp_us: max(500, data_get(_cfg, "warp_ms", 8) * 1000),
        warp: { active: false, auto: true, start: 0, target: 0, frames: 0, slices: 0, max_us: 0, last_us: 0, cancelled: false },
        emit: false, sync_sched: false, rec: undefined, events_fired: 0, update_us: 0, fields: {}
    };
    var _dw = data_get(_cfg, "dawn", {});
    var _dk = data_get(_cfg, "dusk", {});
    var _defd = [360, 300, 390, 450];
    var _defk = [1140, 1260, 1080, 990];
    for (var _s = 0; _s < CLOCK_SEASONS; _s++) {
        _C.dawn[_s] = clock_parse_hm(data_get(_dw, _names[_s], ""), _defd[_s]);
        _C.dusk[_s] = clock_parse_hm(data_get(_dk, _names[_s], ""), _defk[_s]);
        if (_C.dusk[_s] <= _C.dawn[_s]) {
            log_warn("clock", "dusk " + string(_C.dusk[_s]) + " <= dawn " + string(_C.dawn[_s]) + " in " + _names[_s] + " - defaults used");
            _C.dawn[_s] = _defd[_s];
            _C.dusk[_s] = _defk[_s];
        }
    }
    var _ps = data_get(_cfg, "pause_states", ["PAUSED", "MENU", "LOADING"]);
    if (is_array(_ps)) for (var _i = 0; _i < array_length(_ps); _i++) _C.pause_names[$ string(_ps[_i])] = true;
    var _st = data_get(_cfg, "start", {});
    var _sea = max(0, array_get_index(_names, string(data_get(_st, "season", "spring"))));
    _C.start_total = clock_compose(max(1, floor(data_get(_st, "year", 1))), _sea, clamp(floor(data_get(_st, "day", 1)), 1, CLOCK_SEASON_DAYS),
        clamp(floor(data_get(_st, "hour", 8)), 0, 23), clamp(floor(data_get(_st, "minute", 0)), 0, 59));
    _C.total = _C.start_total;
    return _C;
}

/// @function clock_parse_hm(text, default)
/// @description "HH:MM" -> minute of day (0..1439), or default if malformed.
/// @returns {Real}
function clock_parse_hm(_s, _def) {
    if (!is_string(_s)) return _def;
    var _p = string_split(_s, ":");
    if (array_length(_p) != 2 || string_length(_p[0]) == 0 || string_length(_p[1]) != 2) return _def;
    if (string_digits(_p[0]) != _p[0] || string_digits(_p[1]) != _p[1]) return _def;
    var _h = real(_p[0]);
    var _m = real(_p[1]);
    if (_h > 23 || _m > 59) return _def;
    return _h * 60 + _m;
}

/// @function clock_compose(year, season, day, hour, minute)
/// @description Total minutes of a calendar date (year >= 1, season 0..3, day 1..28).
/// @returns {Real}
function clock_compose(_y, _s, _d, _h, _m) {
    return (((_y - 1) * CLOCK_YEAR_DAYS + _s * CLOCK_SEASON_DAYS + (_d - 1)) * CLOCK_DAY) + _h * 60 + _m;
}

/// @function clock_fields(total, out)
/// @description Pure calendar maths: fills out {minute_of_day, hour, minute, day_index, day, season, year, weekday}.
/// @returns {Struct} out
function clock_fields(_total, _out) {
    var _t = max(0, floor(_total));
    var _di = _t div CLOCK_DAY;
    var _m = _t mod CLOCK_DAY;
    _out.minute_of_day = _m;
    _out.hour = _m div 60;
    _out.minute = _m mod 60;
    _out.day_index = _di;
    _out.day = (_di mod CLOCK_SEASON_DAYS) + 1;
    _out.season = (_di div CLOCK_SEASON_DAYS) mod CLOCK_SEASONS;
    _out.year = (_di div CLOCK_YEAR_DAYS) + 1;
    _out.weekday = _di mod CLOCK_WEEK;
    return _out;
}

/// @function clock_moon_phase_of(day_index, cycle_days, phases)
/// @description phase = floor((day_index mod cycle) / cycle * phases): 0 = new moon, phases/2 = full moon.
/// @returns {Real}
function clock_moon_phase_of(_di, _cycle, _phases) {
    return floor(((_di mod _cycle) / _cycle) * _phases);
}

// =====================================================================================
// Core (struct C)
// =====================================================================================

/// Next event boundary strictly after C.total: the next full hour, or today's dawn / dusk if earlier.
function clock__next_boundary(_C) {
    var _m = _C.total mod CLOCK_DAY;
    var _day0 = _C.total - _m;
    var _s = ((_C.total div CLOCK_DAY) div CLOCK_SEASON_DAYS) mod CLOCK_SEASONS;
    var _best = (_m div 60 + 1) * 60;
    var _d = _C.dawn[_s];
    if (_d > _m && _d < _best) _best = _d;
    var _k = _C.dusk[_s];
    if (_k > _m && _k < _best) _best = _k;
    return _day0 + _best;
}

/// One clock event (recorded for tests, emitted for the game). Payload: hour, day, season (name), season_index,
/// year, weekday, total_minutes (evt_scratch: listeners copy what they keep).
function clock__emit(_C, _name) {
    _C.events_fired += 1;
    if (_C.rec != undefined) array_push(_C.rec, _name + "@" + string(_C.total));
    if (!_C.emit) return;
    var _di = _C.total div CLOCK_DAY;
    var _s = (_di div CLOCK_SEASON_DAYS) mod CLOCK_SEASONS;
    var _p = evt_scratch();
    _p.hour = (_C.total mod CLOCK_DAY) div 60;
    _p.day = (_di mod CLOCK_SEASON_DAYS) + 1;
    _p.season = _C.names[_s];
    _p.season_index = _s;
    _p.year = (_di div CLOCK_YEAR_DAYS) + 1;
    _p.weekday = _di mod CLOCK_WEEK;
    _p.total_minutes = _C.total;
    evt_emit(_name, _p);
}

/// Events at boundary minute-of-day m (C.total is on it). Order: hour, day, season, year, then dawn / dusk.
function clock__fire(_C, _m) {
    if (_m mod 60 == 0) {
        clock__emit(_C, "clock_hour_changed");
        if (_m == 0) {
            var _di = _C.total div CLOCK_DAY;
            clock__emit(_C, "clock_day_changed");
            if (_di mod CLOCK_SEASON_DAYS == 0) clock__emit(_C, "clock_season_changed");
            if (_di mod CLOCK_YEAR_DAYS == 0) clock__emit(_C, "clock_year_changed");
        }
    }
    var _s = ((_C.total div CLOCK_DAY) div CLOCK_SEASON_DAYS) mod CLOCK_SEASONS;
    if (_m == _C.dawn[_s]) clock__emit(_C, "clock_dawn");
    if (_m == _C.dusk[_s]) clock__emit(_C, "clock_dusk");
}

/// @function clock__advance_to(C, target)
/// @description Moves C.total forward to floor(target) in segments that end on every event boundary; the scheduler's
///              game clock (sync_sched) advances through the same segments first, so timers due inside a segment fire
///              before the boundary's events. Never moves backwards. No allocation (except test recording).
function clock__advance_to(_C, _target) {
    _target = floor(_target);
    while (_C.total < _target) {
        var _nb = clock__next_boundary(_C);
        var _end = min(_nb, _target);
        if (_C.sync_sched) sched_advance_game(_end - _C.total);
        _C.total = _end;
        if (_end == _nb) clock__fire(_C, _end mod CLOCK_DAY);
    }
}

/// @function clock__paused(C)
/// @returns {Bool} True when a pause token is held, the game state pauses the clock, or a warp runs
function clock__paused(_C) {
    return _C.token_n > 0 || _C.state_paused || _C.warp.active;
}

/// @function clock__scale(C)
/// @returns {Real} Game minutes per real second (the override when set)
function clock__scale(_C) {
    return (_C.scale_ovr >= 0) ? _C.scale_ovr : _C.scale_def;
}

/// @function clock__tick(C, dt)
/// @description One frame: a running warp gets its budget (auto warps), otherwise, unless paused, the fraction grows
///              by dt x scale and whole minutes are advanced. The fraction is carried, never reset (no drift).
function clock__tick(_C, _dt) {
    if (_C.warp.active) {
        if (_C.warp.auto) clock__warp_step(_C, _C.warp_us);
        return;
    }
    if (clock__paused(_C)) return;
    _C.frac += _dt * clock__scale(_C);
    if (_C.frac >= 1) {
        var _n = floor(_C.frac);
        _C.frac -= _n;
        clock__advance_to(_C, _C.total + _n);
    }
}

/// @function clock__pause(C, reason)
/// @description Takes a pause token (counted per reason: two takes need two releases).
function clock__pause(_C, _reason) {
    var _r = string(_reason);
    var _c = _C.tokens[$ _r] ?? 0;
    if (_c == 0) _C.token_n += 1;
    _C.tokens[$ _r] = _c + 1;
}

/// @function clock__resume(C, reason)
/// @description Releases one token of a reason. Releasing a reason that holds none is ignored (WARN once).
/// @returns {Bool} True if a token was released
function clock__resume(_C, _reason) {
    var _r = string(_reason);
    var _c = _C.tokens[$ _r] ?? 0;
    if (_c <= 0) {
        log_once("clock_resume_" + _r, LogLevel.WARN, "clock", "resume '" + _r + "' without a pause token - ignored");
        return false;
    }
    if (_c == 1) {
        variable_struct_remove(_C.tokens, _r);
        _C.token_n -= 1;
    } else {
        _C.tokens[$ _r] = _c - 1;
    }
    return true;
}

/// @function clock__warp_begin(C, minutes, auto)
/// @description Starts a warp of `minutes` (> 0). auto = the clock runs it from clock__tick within warp_us per frame;
///              Step 45 passes auto false and drives clock__warp_slice itself.
/// @returns {Bool} False if a warp is already running or minutes <= 0
function clock__warp_begin(_C, _minutes, _auto) {
    var _W = _C.warp;
    if (_W.active || !(_minutes >= 1)) return false;
    _W.active = true;
    _W.auto = _auto;
    _W.start = _C.total;
    _W.target = _C.total + floor(_minutes);
    _W.frames = 0;
    _W.slices = 0;
    _W.max_us = 0;
    _W.last_us = 0;
    _W.cancelled = false;
    return true;
}

/// @function clock__warp_slice(C, [max_min])
/// @description One warp slice: at most slice_min minutes and never across a full hour (it ends exactly on it), so
///              hourly / daily hooks of a caller always run on whole hours. Ends the warp at its target.
/// @returns {Real} Minutes advanced (0 = no warp running)
function clock__warp_slice(_C, _max_min = undefined) {
    var _W = _C.warp;
    if (!_W.active) return 0;
    var _t0 = _C.total;
    var _end = min(_t0 + (_max_min ?? _C.slice_min), (_t0 div 60 + 1) * 60, _W.target);
    clock__advance_to(_C, _end);
    _W.slices += 1;
    if (_C.total >= _W.target) _W.active = false;
    return _C.total - _t0;
}

/// @function clock__warp_step(C, budget_us)
/// @description Runs warp slices for up to budget_us (at least one slice).
/// @returns {Bool} True when the warp has finished
function clock__warp_step(_C, _budget_us) {
    var _W = _C.warp;
    if (!_W.active) return true;
    var _t0 = get_timer();
    do {
        clock__warp_slice(_C);
    } until (!_W.active || get_timer() - _t0 >= _budget_us);
    var _us = get_timer() - _t0;
    _W.frames += 1;
    _W.last_us = _us;
    _W.max_us = max(_W.max_us, _us);
    return !_W.active;
}

/// @function clock__warp_cancel(C)
/// @description Stops a warp where it is (the clock keeps the minutes already advanced; events so far stand).
function clock__warp_cancel(_C) {
    if (!_C.warp.active) return;
    _C.warp.active = false;
    _C.warp.cancelled = true;
}

/// @function clock__export(C)
/// @returns {Struct} JSON-safe {total, frac, scale_override}
function clock__export(_C) {
    return { total: _C.total, frac: _C.frac, scale_override: _C.scale_ovr };
}

/// @function clock__import(C, data)
/// @description undefined (absent module / new game) -> the start date, fraction 0, no scale override. Malformed
///              fields fall back to the same defaults with a WARN. Pause tokens and warps are runtime-only (cleared).
function clock__import(_C, _d) {
    _C.warp.active = false;
    if (_d == undefined || !is_struct(_d)) {
        _C.total = _C.start_total;
        _C.frac = 0;
        _C.scale_ovr = -1;
        return;
    }
    var _t = _d[$ "total"];
    if (!is_numeric(_t) || _t < 0) {
        log_warn("clock", "save data without a valid total (old Step 06 stub?) - start date used");
        _t = _C.start_total;
    }
    _C.total = floor(_t);
    var _f = _d[$ "frac"];
    _C.frac = (is_numeric(_f) && _f >= 0 && _f < 1) ? _f : 0;
    var _o = _d[$ "scale_override"];
    _C.scale_ovr = (is_numeric(_o) && _o >= 0) ? _o : -1;
}

// =====================================================================================
// Game clock (global.__clock)
// =====================================================================================

/// @function clock_init(cfg)
/// @description Creates the game clock (events on, scheduler synced). obj_game passes the `time.*` balance keys.
function clock_init(_cfg) {
    global.__clock = clock__create(_cfg);
    var _C = global.__clock;
    _C.emit = true;
    _C.sync_sched = true;
    clock__sync_sched(_C);
    log_info("clock", "init: " + clock_string() + ", scale " + string(clock__scale(_C)) + " game min / real s");
}

/// Keeps the scheduler's game clock equal to the clock after a load / new game / init.
function clock__sync_sched(_C) {
    var _g = sched_now(SchedClock.GAME);
    if (_g < _C.total) {
        sched_advance_game(_C.total - _g);
    } else if (_g > _C.total) {
        log_warn("clock", "scheduler game clock " + string(_g) + " ahead of the clock " + string(_C.total) + " - clock follows it");
        _C.total = ceil(_g);                                   // the scheduler never runs backwards
        if (_g < _C.total) sched_advance_game(_C.total - _g);
    }
}

/// @function clock_update()
/// @description obj_game Step, right after sched_update: advances the clock by DT (or runs an auto warp). <= 0.02 ms idle.
function clock_update() {
    var _C = global.__clock;
    var _t0 = get_timer();
    clock__tick(_C, DT);
    _C.update_us = get_timer() - _t0;
}

/// @function clock_state_changed(state)
/// @description obj_game state_enter: the pause policy (`time.pause_states`) for the new game state.
function clock_state_changed(_state) {
    var _C = global.__clock;
    _C.state_paused = (_C.pause_names[$ util_state_name(_state)] == true);
}

/// @function clock_pause(reason)
/// @description Takes a pause token, e.g. "dialogue", "cutscene". Count per reason.
///              TODO(step-38): dialogue takes clock_pause("dialogue") / clock_resume("dialogue").
function clock_pause(_reason) { clock__pause(global.__clock, _reason); }

/// @function clock_resume(reason)
/// @returns {Bool} True if a token was released
function clock_resume(_reason) { return clock__resume(global.__clock, _reason); }

/// @function clock_paused()
/// @returns {Bool}
function clock_paused() { return clock__paused(global.__clock); }

/// @function clock_pause_reasons()
/// @returns {String} "dialogue x1, state" style list ("" = running)
function clock_pause_reasons() {
    var _C = global.__clock;
    var _out = "";
    var _ks = variable_struct_get_names(_C.tokens);
    array_sort(_ks, true);
    for (var _i = 0; _i < array_length(_ks); _i++) _out += ((_out == "") ? "" : ", ") + _ks[_i] + " x" + string(_C.tokens[$ _ks[_i]]);
    if (_C.state_paused) _out += ((_out == "") ? "" : ", ") + "game state";
    if (_C.warp.active) _out += ((_out == "") ? "" : ", ") + "warp";
    return _out;
}

/// @function clock_add(minutes)
/// @description Instant forward jump; every event on the way fires in order (use clock_warp_begin for big jumps).
function clock_add(_minutes) {
    if (!(_minutes >= 1)) return;
    var _C = global.__clock;
    clock__advance_to(_C, _C.total + floor(_minutes));
}

/// @function clock_minutes_until_hm(hour, minute)
/// @returns {Real} Minutes until the next HH:MM (0 if it is that minute now)
function clock_minutes_until_hm(_h, _m) {
    var _now = global.__clock.total mod CLOCK_DAY;
    return ((_h * 60 + _m) - _now + CLOCK_DAY) mod CLOCK_DAY;
}

/// @function clock_minutes_until_season(index)
/// @returns {Real} Minutes until day 1 of the next season `index` at the current time of day (0 if already in it)
function clock_minutes_until_season(_s) {
    var _C = global.__clock;
    var _di = _C.total div CLOCK_DAY;
    var _cur = (_di div CLOCK_SEASON_DAYS) mod CLOCK_SEASONS;
    if (_cur == _s) return 0;
    var _ahead = (_s - _cur + CLOCK_SEASONS) mod CLOCK_SEASONS;
    var _day_target = (_di div CLOCK_SEASON_DAYS + _ahead) * CLOCK_SEASON_DAYS;
    return (_day_target - _di) * CLOCK_DAY;
}

/// @function clock_warp_begin(minutes, [auto])
/// @description Time-warp API (Step 45, sleep, travel, `time warp`): advances in slices of ≤ warp_slice_min minutes
///              that never cross a full hour. The clock is paused for normal ticking while it runs. auto (default
///              true) = run by clock_update within `time.warp_ms` per frame; false = the caller drives clock_warp_slice.
/// @returns {Bool}
function clock_warp_begin(_minutes, _auto = true) { return clock__warp_begin(global.__clock, _minutes, _auto); }

/// @function clock_warp_slice([max_min])
/// @returns {Real} Minutes advanced by one slice (0 = no warp)
function clock_warp_slice(_max_min = undefined) { return clock__warp_slice(global.__clock, _max_min); }

/// @function clock_scale_default()
/// @returns {Real} Game minutes per real second of `time.scale`, ignoring the `timescale` override
function clock_scale_default() { return (global.__clock.scale_def > 0) ? global.__clock.scale_def : 1; }

/// @function clock_warp_cancel()
function clock_warp_cancel() { clock__warp_cancel(global.__clock); }

/// @function clock_warp_active()
/// @returns {Bool}
function clock_warp_active() { return global.__clock.warp.active; }

/// @function clock_warp_progress()
/// @returns {Real} 0..1 of the current (or last) warp
function clock_warp_progress() {
    var _W = global.__clock.warp;
    var _span = _W.target - _W.start;
    return (_span <= 0) ? 1 : clamp((global.__clock.total - _W.start) / _span, 0, 1);
}

/// @function clock_warp_stats()
/// @returns {Struct} The warp record {active, auto, start, target, frames, slices, max_us, last_us, cancelled} (shared, read-only)
function clock_warp_stats() { return global.__clock.warp; }

/// @function clock_set_scale(scale)
/// @description Game minutes per real second (0 = frozen). < 0 clears the override (back to `time.scale`). Saved.
function clock_set_scale(_x) { global.__clock.scale_ovr = (_x >= 0) ? _x : -1; }

/// @function clock_scale()
/// @returns {Real}
function clock_scale() { return clock__scale(global.__clock); }

/// @function clock_total()
/// @returns {Real} Total game minutes (integer)
function clock_total() { return global.__clock.total; }

/// @function clock_frac()
/// @returns {Real} Sub-minute fraction 0..1
function clock_frac() { return global.__clock.frac; }

/// @function clock_minute_of_day()
/// @returns {Real} 0..1439
function clock_minute_of_day() { return global.__clock.total mod CLOCK_DAY; }

/// @function clock_minute_f()
/// @returns {Real} Minute of day with the fraction (smooth lighting)
function clock_minute_f() { var _C = global.__clock; return (_C.total mod CLOCK_DAY) + _C.frac; }

/// @function clock_hour()
/// @returns {Real} 0..23
function clock_hour() { return (global.__clock.total mod CLOCK_DAY) div 60; }

/// @function clock_day_index()
/// @returns {Real} Days since year 1 spring day 1 (0-based)
function clock_day_index() { return global.__clock.total div CLOCK_DAY; }

/// @function clock_day()
/// @returns {Real} Day of the season 1..28
function clock_day() { return (clock_day_index() mod CLOCK_SEASON_DAYS) + 1; }

/// @function clock_season()
/// @returns {Real} 0 spring, 1 summer, 2 autumn, 3 winter
function clock_season() { return (clock_day_index() div CLOCK_SEASON_DAYS) mod CLOCK_SEASONS; }

/// @function clock_season_name([index])
/// @returns {String}
function clock_season_name(_s = undefined) {
    var _i = _s ?? clock_season();
    return global.__clock.names[clamp(_i, 0, CLOCK_SEASONS - 1)];
}

/// @function clock_season_index(name)
/// @returns {Real} 0..3, or -1
function clock_season_index(_name) { return array_get_index(global.__clock.names, _name); }

/// @function clock_year()
/// @returns {Real} 1..
function clock_year() { return (clock_day_index() div CLOCK_YEAR_DAYS) + 1; }

/// @function clock_weekday()
/// @returns {Real} 0..6 (Step 46: rest day 6, market day 2)
function clock_weekday() { return clock_day_index() mod CLOCK_WEEK; }

/// @function clock_dawn_min([season])
/// @returns {Real} Sunrise minute of day of a season (default: the current one)
function clock_dawn_min(_s = undefined) { return global.__clock.dawn[clamp(_s ?? clock_season(), 0, 3)]; }

/// @function clock_dusk_min([season])
/// @returns {Real} Sunset minute of day
function clock_dusk_min(_s = undefined) { return global.__clock.dusk[clamp(_s ?? clock_season(), 0, 3)]; }

/// @function clock_sun_progress()
/// @returns {Real} 0 at sunrise .. 1 at sunset (clamped; 0 before sunrise, 1 after sunset)
function clock_sun_progress() {
    var _s = clock_season();
    var _d = global.__clock.dawn[_s];
    var _k = global.__clock.dusk[_s];
    return clamp((clock_minute_f() - _d) / max(1, _k - _d), 0, 1);
}

/// @function clock_is_night()
/// @returns {Bool} Before sunrise or from sunset on
function clock_is_night() {
    var _m = clock_minute_of_day();
    var _s = clock_season();
    return _m < global.__clock.dawn[_s] || _m >= global.__clock.dusk[_s];
}

/// @function clock_moon_phase()
/// @returns {Real} 0..phases-1 (0 new, phases/2 full)
function clock_moon_phase() {
    var _C = global.__clock;
    return clock_moon_phase_of(clock_day_index(), _C.moon_days, _C.moon_phases);
}

/// @function clock_moon_phases()
/// @returns {Real} Phase count (8)
function clock_moon_phases() { return global.__clock.moon_phases; }

/// @function clock_moon_light()
/// @returns {Real} Illumination 0 (new) .. 1 (full): (1 - cos(2π phase / phases)) / 2
function clock_moon_light() {
    var _C = global.__clock;
    return (1 - cos(2 * pi * clock_moon_phase() / _C.moon_phases)) * 0.5;
}

/// @function clock_format(total)
/// @returns {String} "Year 1, Spring, day 1, 08:00"
function clock_format(_total) {
    var _F = clock_fields(_total, global.__clock.fields);
    var _sn = global.__clock.names[_F.season];
    return "Year " + string(_F.year) + ", " + string_upper(string_char_at(_sn, 1)) + string_delete(_sn, 1, 1)
        + ", day " + string(_F.day) + ", " + string_replace_all(string_format(_F.hour, 2, 0), " ", "0") + ":"
        + string_replace_all(string_format(_F.minute, 2, 0), " ", "0");
}

/// @function clock_string()
/// @returns {String} The current date (clock_format of now)
function clock_string() { return clock_format(global.__clock.total); }

/// @function clock_update_us()
/// @returns {Real} Last clock_update cost in microseconds
function clock_update_us() { return global.__clock.update_us; }

/// @function clock_events_fired()
/// @returns {Real} Clock events emitted since boot
function clock_events_fired() { return global.__clock.events_fired; }

/// @function clock_export()
/// @returns {Struct} Save data of the `clock` module
function clock_export() { return clock__export(global.__clock); }

/// @function clock_import(data)
/// @description `clock` module load (and new game with undefined), then the scheduler's game clock is re-synced.
function clock_import(_d) {
    var _C = global.__clock;
    clock__import(_C, _d);
    clock__sync_sched(_C);
}
