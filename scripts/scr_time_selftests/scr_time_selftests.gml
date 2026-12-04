// scr_time_selftests (IDE folder Time) — Step 12 selftests of the clock, weather and lighting. Run: `selftest time`.
// Every clock test runs a private clock (clock__create: no events emitted, scheduler untouched) and records its events
// in C.rec. Weather tests use a private struct that shares the loaded climate tables but has its own seed and cache.
// The light budget test uses a private candidate struct with its own (counted) ds_list. Nothing global is changed.

/// @function selftest_register_time()
/// @description Registers the Step 12 selftests (obj_game DEBUG block).
function selftest_register_time() {
    selftest_register("time.clock_math", selftest_time_clock_math);
    selftest_register("time.rollover_events", selftest_time_rollover_events);
    selftest_register("time.pause_tokens", selftest_time_pause_tokens);
    selftest_register("time.warp_equals_step", selftest_time_warp_equals_step);
    selftest_register("time.save_roundtrip", selftest_time_save_roundtrip);
    selftest_register("time.weather_determinism", selftest_time_weather_determinism);
    selftest_register("time.climate_table", selftest_time_climate_table);
    selftest_register("time.light_budget", selftest_time_light_budget);
    selftest_register("time.light_curve", selftest_time_light_curve);
}

// ------------------------------------------------------------------------------------- helpers

/// Private test clock (default calendar, 08:00 year 1 spring day 1 unless cfg says otherwise), recording events.
function selftest__time_clock(_cfg = {}) {
    var _C = clock__create(_cfg);
    _C.rec = [];
    return _C;
}

/// Private weather struct sharing the global climate tables with its own seed and cache.
function selftest__time_weather(_seed) {
    var _G = global.__weather;
    var _n = max(1, _G.n);
    return {
        ok: _G.ok, n: _G.n, seed: _seed & RNG_M32, cp_blocks: _G.cp_blocks, block_min: _G.block_min,
        stick: _G.stick, ovr: _G.ovr, wcum: _G.wcum, wsum: _G.wsum,
        cache_b: array_create(_n, -1), cache_s: array_create(_n, 0)
    };
}

// ------------------------------------------------------------------------------------- tests

/// Calendar maths: compose / fields round trip, rollovers, weekday, moon phase, HH:MM parsing.
function selftest_time_clock_math() {
    var _F = {};
    clock_fields(0, _F);
    assert_eq(_F.year, 1, "total 0 is year 1");
    assert_eq(_F.season, 0, "total 0 is spring");
    assert_eq(_F.day, 1, "total 0 is day 1");
    assert_eq(_F.hour, 0, "total 0 is 00:00");
    var _t = clock_compose(3, 2, 17, 14, 35);
    clock_fields(_t, _F);
    assert_true(array_equals([_F.year, _F.season, _F.day, _F.hour, _F.minute], [3, 2, 17, 14, 35]), "compose / fields round trip");
    clock_fields(clock_compose(1, 0, 28, 23, 59) + 1, _F);
    assert_true(array_equals([_F.season, _F.day, _F.hour], [1, 1, 0]), "spring day 28 23:59 + 1 min = summer day 1 00:00");
    clock_fields(clock_compose(1, 3, 28, 23, 59) + 1, _F);
    assert_true(array_equals([_F.year, _F.season, _F.day], [2, 0, 1]), "winter day 28 23:59 + 1 min = year 2 spring day 1");
    assert_eq(clock_compose(2, 0, 1, 0, 0), CLOCK_YEAR_DAYS * CLOCK_DAY, "a year is 112 days");
    clock_fields(8 * CLOCK_DAY, _F);
    assert_eq(_F.weekday, 1, "day index 8 is weekday 1");
    assert_eq(clock_moon_phase_of(0, 14, 8), 0, "day 0 = new moon");
    assert_eq(clock_moon_phase_of(7, 14, 8), 4, "half cycle = full moon (phase 4 of 8)");
    assert_eq(clock_moon_phase_of(14, 14, 8), 0, "cycle wraps");
    assert_eq(clock_parse_hm("06:30", -1), 390, "parse 06:30");
    assert_eq(clock_parse_hm("23:59", -1), 1439, "parse 23:59");
    assert_eq(clock_parse_hm("24:00", -1), -1, "24:00 rejected");
    assert_eq(clock_parse_hm("7:5", -1), -1, "7:5 rejected");
    assert_eq(clock_parse_hm("ab:cd", -1), -1, "letters rejected");
    var _C = selftest__time_clock({ start: { year: 1, season: "autumn", day: 3, hour: 8, minute: 0 } });
    assert_eq(_C.total, clock_compose(1, 2, 3, 8, 0), "start date from cfg");
    log_set_expected(true);
    var _bad = selftest__time_clock({ dawn: { spring: "20:00" }, dusk: { spring: "19:00" } });   // provoked WARN
    log_set_expected(false);
    assert_true(_bad.dusk[0] > _bad.dawn[0], "dusk <= dawn falls back to defaults");
    return true;
}

/// Event order across the year boundary: hour -> day -> season -> year at 00:00, then dawn later that morning.
function selftest_time_rollover_events() {
    var _C = selftest__time_clock();
    var _t0 = clock_compose(1, 3, 28, 23, 59);
    _C.total = _t0;
    clock__advance_to(_C, _t0 + 1);
    var _t1 = _t0 + 1;
    assert_true(array_equals(_C.rec, ["clock_hour_changed@" + string(_t1), "clock_day_changed@" + string(_t1),
        "clock_season_changed@" + string(_t1), "clock_year_changed@" + string(_t1)]), "00:00 of year 2: hour, day, season, year in order");
    // the rest of that day: 23 more hours, dawn (spring default 06:00) and dusk (19:00), nothing twice
    _C.rec = [];
    clock__advance_to(_C, _t1 + CLOCK_DAY - 1);
    var _hours = 0, _dawn = 0, _dusk = 0;
    for (var _i = 0; _i < array_length(_C.rec); _i++) {
        var _e = _C.rec[_i];
        if (string_pos("clock_hour_changed@", _e) == 1) _hours += 1;
        else if (string_pos("clock_dawn@", _e) == 1) { _dawn += 1; assert_eq(_e, "clock_dawn@" + string(_t1 + _C.dawn[0]), "dawn at the season's dawn minute"); }
        else if (string_pos("clock_dusk@", _e) == 1) { _dusk += 1; assert_eq(_e, "clock_dusk@" + string(_t1 + _C.dusk[0]), "dusk at the season's dusk minute"); }
        else assert_fail("unexpected event " + _e);
    }
    assert_true(array_equals([_hours, _dawn, _dusk], [23, 1, 1]), "one day: 23 more hour events, 1 dawn, 1 dusk");
    // a mid-season day change fires no season event
    _C.rec = [];
    _C.total = clock_compose(1, 0, 5, 23, 59);
    clock__advance_to(_C, _C.total + 1);
    assert_eq(array_length(_C.rec), 2, "ordinary midnight: hour + day only");
    // frac carries: 90 frames of 1/60 s at scale 1 = 1.5 min -> 1 whole minute, frac 0.5
    var _D = selftest__time_clock({ scale: 1 });
    var _s = _D.total;
    for (var _f = 0; _f < 90; _f++) clock__tick(_D, DT);
    assert_eq(_D.total, _s + 1, "1.5 s at scale 1 advances 1 whole minute");
    assert_near(_D.frac, 0.5, 0.0001, "the half minute is carried");
    return true;
}

/// Pause tokens: counted per reason, game-state pause, unbalanced resume ignored.
function selftest_time_pause_tokens() {
    var _C = selftest__time_clock({ scale: 60 });
    var _s = _C.total;
    clock__pause(_C, "dialogue");
    clock__pause(_C, "dialogue");
    clock__pause(_C, "cutscene");
    for (var _f = 0; _f < 60; _f++) clock__tick(_C, DT);
    assert_eq(_C.total, _s, "paused clock does not move");
    clock__resume(_C, "dialogue");
    clock__resume(_C, "cutscene");
    assert_true(clock__paused(_C), "one dialogue token still held");
    clock__resume(_C, "dialogue");
    assert_true(!clock__paused(_C), "all tokens released");
    log_set_expected(true);
    var _r = clock__resume(_C, "never_taken");
    log_set_expected(false);
    assert_true(!_r, "resume without a token is ignored");
    assert_eq(_C.token_n, 0, "token count never negative");
    _C.state_paused = true;
    clock__tick(_C, 1);
    assert_eq(_C.total, _s, "state pause holds the clock");
    _C.state_paused = false;
    clock__tick(_C, 1);
    assert_eq(_C.total, _s + 60, "scale 60: one real second = 60 game minutes");
    return true;
}

/// A warp fires exactly the events (in the same order, at the same minutes) as stepping one minute at a time.
function selftest_time_warp_equals_step() {
    var _span = 3 * CLOCK_DAY + 517;                        // crosses dawns, dusks, midnights
    var _A = selftest__time_clock();
    var _B = selftest__time_clock();
    var _t0 = clock_compose(1, 0, 27, 13, 7);               // crosses the spring -> summer boundary too
    _A.total = _t0;
    _B.total = _t0;
    for (var _m = 0; _m < _span; _m++) clock__advance_to(_A, _A.total + 1);
    assert_true(clock__warp_begin(_B, _span, false), "warp starts");
    assert_true(!clock__warp_begin(_B, 10, false), "second warp refused while one runs");
    var _guard = 0;
    while (selftest__time_slice(_B) > 0 && _guard < 100000) _guard += 1;
    assert_true(!_B.warp.active, "warp finished");
    assert_eq(_B.total, _A.total, "same end minute");
    assert_true(array_equals(_B.rec, _A.rec), "same events, same order, same minutes");
    assert_true(_B.warp.slices >= _span div _B.slice_min, "warp ran in slices of at most slice_min");
    // cancel keeps what was advanced
    var _C = selftest__time_clock();
    clock__warp_begin(_C, 600, false);
    clock__warp_slice(_C);
    var _mid = _C.total;
    clock__warp_cancel(_C);
    assert_true(!_C.warp.active && _C.warp.cancelled, "warp cancelled");
    assert_eq(_C.total, _mid, "cancel keeps the minutes already advanced");
    assert_true(_mid > _C.warp.start, "a slice advanced time");
    // a slice never crosses a full hour
    var _D = selftest__time_clock();
    _D.total = clock_compose(1, 0, 1, 9, 55);
    clock__warp_begin(_D, 30, false);
    clock__warp_slice(_D);
    assert_eq(_D.total mod 60, 0, "slice stops on the full hour");
    return true;
}

/// One warp slice of a private clock (wrapper so the test loop reads clearly).
function selftest__time_slice(_C) { return clock__warp_slice(_C); }

/// Export -> JSON -> import restores total, fraction and scale override; bad / missing data fall back safely.
function selftest_time_save_roundtrip() {
    var _C = selftest__time_clock();
    _C.total = clock_compose(4, 1, 9, 21, 44);
    _C.frac = 0.625;
    _C.scale_ovr = 3;
    clock__pause(_C, "dialogue");
    var _json = json_stringify(clock__export(_C));
    var _D = selftest__time_clock();
    clock__import(_D, json_parse(_json));
    assert_eq(_D.total, _C.total, "total restored");
    assert_near(_D.frac, 0.625, 0.000001, "fraction restored");
    assert_eq(_D.scale_ovr, 3, "scale override restored");
    assert_eq(_D.token_n, 0, "pause tokens are runtime-only");
    clock__import(_D, undefined);
    assert_eq(_D.total, _D.start_total, "missing module = start date");
    assert_eq(_D.scale_ovr, -1, "missing module = no override");
    log_set_expected(true);
    clock__import(_D, { frac: 2, scale_override: "x" });  // old Step 06 stub shape: no total
    log_set_expected(false);
    assert_eq(_D.total, _D.start_total, "no total -> start date");
    assert_eq(_D.frac, 0, "bad fraction -> 0");
    assert_eq(_D.scale_ovr, -1, "bad override -> none");
    return true;
}

/// Weather is a pure function of (seed, region, block): cached == uncached, same seed = same history, other seed
/// differs, and the long-run mix of a region follows its weights (stickiness keeps the stationary mix).
function selftest_time_weather_determinism() {
    var _G = global.__weather;
    if (!_G.ok) return assert_fail("climate.json not loaded");
    var _A = selftest__time_weather(12345);
    var _B = selftest__time_weather(12345);
    var _O = selftest__time_weather(99991);
    var _c = _G.cix[$ "greymoor_marches"] ?? 0;
    var _same = true, _diff = 0;
    for (var _b = 1000; _b < 1400; _b++) {
        var _s1 = weather__state_at(_A, _c, _b);            // cached, sequential
        if (_s1 != weather__eval(_B, _c, _b)) _same = false; // uncached
        if (_s1 != weather__eval(_O, _c, _b)) _diff += 1;
    }
    assert_true(_same, "cached chain == uncached checkpoint evaluation");
    assert_true(_diff > 40, "another seed gives another history (" + string(_diff) + " of 400 blocks differ)");
    // random access (jumps backwards) gives the same answer as the walk
    assert_eq(weather__state_at(_A, _c, 1003), weather__eval(_B, _c, 1003), "jump back = same state");
    // distribution: frostmarch (winter override) snow weight 40 of 100 -> about 40 % over many blocks
    var _f = _G.cix[$ "frostmarch"];
    if (_f == undefined) return assert_fail("frostmarch row missing");
    var _snow = 0, _n = 4000, _rain = 0;
    for (var _k = 0; _k < _n; _k++) {
        var _st = weather__state_at(_A, _f, 50000 + _k);
        if (_st == WeatherState.SNOW) _snow += 1;
        if (_st == WeatherState.RAIN) _rain += 1;
    }
    var _k4 = _f * 4 + 3;
    var _want = (_G.wcum[_k4][WeatherState.SNOW] - _G.wcum[_k4][WeatherState.SNOW - 1]) / _G.wsum[_k4];
    assert_near(_snow / _n, _want, 0.08, "frostmarch snow share follows its weight");
    assert_eq(_rain, 0, "a zero weight never comes up (no rain in frostmarch)");
    // a season override pins the weights: block in calendar summer still uses winter for frostmarch
    var _summer_block = (clock_compose(1, 1, 5, 12, 0) div _G.block_min);
    assert_eq(weather__season_of_block(_A, _f, _summer_block), 3, "season_override winter applies in summer");
    return true;
}

/// climate.json: every world region has a row; the validator rejects broken rows.
function selftest_time_climate_table() {
    var _G = global.__weather;
    assert_true(_G.ok, "climate table loaded");
    var _need = ["greymoor_marches", "thornwood", "brookfen", "saltcoast", "aurelian_heartlands", "stonemark_foothills",
        "hollow_forest", "ironvein_mountains", "sunken_marsh", "cinder_barrens", "frostmarch", "gloamwood", "bonefields",
        "ashen_wastes", "drowned_coast", "wyrmspine_peaks", "void_reach"];
    for (var _i = 0; _i < array_length(_need); _i++) assert_true(_G.cix[$ _need[_i]] != undefined, "climate row for " + _need[_i]);
    var _ok = data_row("climate", "greymoor_marches");
    assert_eq(array_length(weather__validate_row(_ok)), 0, "a shipped row validates");
    var _w = { clear: 1 };
    var _S = { weights: _w, temp: [0, 10], snow: false };
    var _good = { id: "t", stickiness: 0.5, seasons: { spring: _S, summer: _S, autumn: _S, winter: _S } };
    assert_eq(array_length(weather__validate_row(_good)), 0, "minimal row validates");
    var _bad1 = { id: "t", stickiness: 1.5, seasons: _good.seasons };
    assert_true(array_length(weather__validate_row(_bad1)) > 0, "stickiness > 0.95 rejected");
    var _Sb = { weights: { clear: 1, hail: 2 }, temp: [0, 10], snow: false };
    var _bad2 = { id: "t", stickiness: 0.5, seasons: { spring: _Sb, summer: _S, autumn: _S, winter: _S } };
    assert_true(array_length(weather__validate_row(_bad2)) > 0, "unknown state rejected");
    var _Sc = { weights: { snow: 1 }, temp: [0, 10], snow: false };
    var _bad3 = { id: "t", stickiness: 0.5, seasons: { spring: _S, summer: _S, autumn: _S, winter: _Sc } };
    assert_true(array_length(weather__validate_row(_bad3)) > 0, "snow weight without snow: true rejected");
    var _Sd = { weights: _w, temp: [10, 0], snow: false };
    var _bad4 = { id: "t", stickiness: 0.5, seasons: { spring: _S, summer: _Sd, autumn: _S, winter: _S } };
    assert_true(array_length(weather__validate_row(_bad4)) > 0, "temp low > high rejected");
    var _bad5 = { id: "t", stickiness: 0.5, season_override: "monsoon", seasons: _good.seasons };
    assert_true(array_length(weather__validate_row(_bad5)) > 0, "unknown season_override rejected");
    var _bad6 = { id: "t", stickiness: 0.5, seasons: { spring: _S, summer: _S, autumn: _S } };
    assert_true(array_length(weather__validate_row(_bad6)) > 0, "missing season rejected");
    return true;
}

/// Budget: 100 candidates -> exactly `budget` drawn, every high-priority light kept, the rest nearest first.
function selftest_time_light_budget() {
    var _n = 100, _budget = 32;
    var _T = {
        c_n: _n, budget: _budget, vx: 0, vy: 0,
        c_x: array_create(_n, 0), c_y: array_create(_n, 0), c_prio: array_create(_n, 0),
        d_idx: array_create(_n, 0), d_n: 0, culled: 0, sortl: ds_list_create()
    };
    dev_count_create(DevRes.DS, 0);
    var _cx = VIEW_W * 0.5, _cy = VIEW_H * 0.5;
    for (var _i = 0; _i < _n; _i++) {
        _T.c_x[_i] = _cx + _i * 3;                          // light i is i*3 px from the view centre
        _T.c_y[_i] = _cy;
        _T.c_prio[_i] = (_i >= 90) ? 3 : 0;                 // the 10 farthest are high priority
    }
    light__select(_T);
    assert_eq(_T.d_n, _budget, "exactly budget lights drawn");
    assert_eq(_T.culled, _n - _budget, "the rest culled");
    var _hi = 0, _maxlow = -1;
    for (var _k = 0; _k < _T.d_n; _k++) {
        var _j = _T.d_idx[_k];
        if (_j >= 90) _hi += 1; else _maxlow = max(_maxlow, _j);
    }
    assert_eq(_hi, 10, "all high-priority lights kept even though they are farthest");
    assert_eq(_maxlow, _budget - 10 - 1, "then the nearest low-priority ones");
    _T.c_n = 20;
    light__select(_T);
    assert_true(array_equals([_T.d_n, _T.culled], [20, 0]), "under budget: all drawn");
    ds_list_destroy(_T.sortl);
    dev_count_destroy(DevRes.DS, 0);
    return true;
}

/// Ambient curve: dark before dawn, warm at sunrise, full white at noon, dark at midnight.
function selftest_time_light_curve() {
    var _G = global.__light;
    if (_G == undefined) return assert_fail("lighting not initialised");
    var _T = { k_abs: _G.k_abs, k_ord: _G.k_ord, k_n: _G.k_n, k_r: _G.k_r, k_g: _G.k_g, k_b: _G.k_b, amb_r: 0, amb_g: 0, amb_b: 0 };
    light__curve(_T, 720, 0);
    assert_true(array_equals([round(_T.amb_r), round(_T.amb_g), round(_T.amb_b)], [255, 255, 255]), "spring noon is full daylight");
    light__curve(_T, 0, 0);
    var _mid = (_T.amb_r + _T.amb_g + _T.amb_b) / 3;
    assert_true(_mid < 80, "midnight is dark (" + string(round(_mid)) + ")");
    light__curve(_T, clock_dawn_min(0), 0);
    assert_true(_T.amb_r > _T.amb_b, "sunrise is warm (red > blue)");
    light__curve(_T, 1439.5, 3);
    var _w = (_T.amb_r + _T.amb_g + _T.amb_b) / 3;
    assert_true(_w < 80, "the curve wraps across midnight (winter 23:59)");
    return true;
}
