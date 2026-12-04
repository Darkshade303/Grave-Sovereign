// scr_weather (IDE folder Time) — per-region weather as a pure function of (world seed, climate region, 3-hour block),
// the displayed weather of the current region (intensity ramps), wind / temperature / visibility / wetness, gameplay
// hook stubs, the weather particle system, lightning, and per-region seasons (climate overrides, regional snowfall)
// fed to the chunk baker. Owner: Step 12. Docs: docs/systems/time_weather.md; data: datafiles/data/climate.json.
// Dependency rule: may call util_, log_, assert_, rng_ (hash + cosmetic stream), evt_, data_, clock_, world_ (region
// lookups, current map), map_ (season resolver), asset_ (season variant), save_ (world seed), render_, cam_, dev_.
//
// Determinism: state(region, block) is evaluated through a checkpoint chain: every `checkpoint_blocks` blocks (8 = one
// day) the state is a fresh weighted draw; each later block repeats the previous block's state with probability
// `stickiness`, else draws again. All draws are rng_hash of (block, region, world_seed ^ salt): no RNG stream is
// consumed, nothing is saved, and a time warp equals stepping (the value at a block never depends on how we got there).
// The cosmetic stream is used only for particle positions and lightning timing.

enum WeatherState { CLEAR, CLOUDY, RAIN, STORM, FOG, SNOW, ASH, COUNT }

#macro WEATHER_SALT_DRAW    0x3D2A51
#macro WEATHER_SALT_STICK   0x51C7B3
#macro WEATHER_SALT_WIND    0x6E0F2D
#macro WEATHER_OWNER        "weather"

/// @function weather_init(cfg)
/// @description Loads climate.json (type "climate"), builds the tables, creates the particle system (once), registers
///              the draw callback, the season resolver and the overlay section. cfg = `weather.*` balance keys.
function weather_init(_cfg) {
    global.__weather = {
        ok: false, n: 0, ids: [], cix: {}, stick: [], ovr: [],
        wcum: [], wsum: [], tlo: [], thi: [], snow: [],
        names: ["clear", "cloudy", "rain", "storm", "fog", "snow", "ash"],
        block_min: max(10, floor(data_get(_cfg, "block_hours", 3) * 60)),
        cp_blocks: max(1, floor(data_get(_cfg, "checkpoint_blocks", 8))),
        ramp_s: max(0.1, data_get(_cfg, "ramp_s", 20)), region_ramp_s: max(0.1, data_get(_cfg, "region_ramp_s", 5)),
        pmax: clamp(floor(data_get(_cfg, "particles_max", 600)), 0, 1500),
        lmin: max(0.5, data_get(_cfg, "lightning_min_s", 6)), lmax: max(0.5, data_get(_cfg, "lightning_max_s", 20)),
        l_alpha: clamp(data_get(_cfg, "lightning_alpha", 0.5), 0, 1), l_fade: max(0.01, data_get(_cfg, "lightning_fade_s", 0.25)),
        default_id: string(data_get(_cfg, "default_region", "greymoor_marches")), default_c: 0,
        seed: 0, cache_b: [], cache_s: [], force: [], force_serial: 0,
        rmap: array_create(256, -1), rmap_for: -1, last_ow_c: -1,
        cur_c: -1, state: WeatherState.CLEAR, prev: WeatherState.CLEAR, i_cur: 1, i_prev: 0, ramp: 20, rt: 0, changes: 0,
        wind_c: -1, wind_b: -1, wind_w0: 0, wind_w1: 0,
        eff: [], eff_key: -1, season_bumps: 0, cal_applied: -1,
        ps: -1, pt: array_create(WeatherState.COUNT, -1), pt_fog: -1, pacc: 0, live: false, outdoors: false, shelter: 0,
        flash_t: 0, flash_cd: 8, flashes: 0, us: 0, max_us: 0,
        emit_payload: { region: "", state: "", prev: "" }
    };
    var _W = global.__weather;
    data_register_type("climate", "data/climate.json", weather__validate_row);
    weather__build(_W);
    weather__particles_create(_W);
    render_register(RenderPass.ABOVE, WEATHER_OWNER, weather__draw_particles, 200);
    map_season_set_resolver(weather__season_resolver);
    dev_overlay_add_section("weather", weather__overlay_lines);
    log_info("weather", "init: " + string(_W.n) + " climate regions, blocks of " + string(_W.block_min) + " min, particles <= "
        + string(_W.pmax) + (_W.ok ? "" : " (NO CLIMATE TABLE: everything clear)"));
}

/// @function weather_shutdown()
/// @description Destroys the particle system and its types (Clean Up path), unregisters callbacks.
function weather_shutdown() {
    if (!variable_global_exists("__weather") || global.__weather == undefined) return;
    var _W = global.__weather;
    render_unregister_owner(WEATHER_OWNER);
    map_season_set_resolver(undefined);
    if (_W.ps != -1) {
        part_system_destroy(_W.ps);
        dev_count_destroy(DevRes.PARTICLE, 0);
        _W.ps = -1;
    }
    for (var _i = 0; _i < WeatherState.COUNT; _i++) {
        if (_W.pt[_i] != -1) { part_type_destroy(_W.pt[_i]); _W.pt[_i] = -1; }
    }
    if (_W.pt_fog != -1) { part_type_destroy(_W.pt_fog); _W.pt_fog = -1; }
    global.__weather = undefined;
}

// =====================================================================================
// Climate table
// =====================================================================================

/// Row validator for climate.json (docs/schemas/climate.md). Mirrors tools/validate_data.py::schema_climate.
function weather__validate_row(_row) {
    var _errs = [];
    var _names = ["clear", "cloudy", "rain", "storm", "fog", "snow", "ash"];
    var _seasons = ["spring", "summer", "autumn", "winter"];
    if (data_check(_row, "stickiness", "number", true, _errs) && (_row.stickiness < 0 || _row.stickiness > 0.95))
        array_push(_errs, data_err("stickiness", "must be 0..0.95"));
    if (data_check(_row, "season_override", "string", false, _errs) && array_get_index(_seasons, _row.season_override) < 0)
        array_push(_errs, data_err("season_override", "unknown season '" + _row.season_override + "'"));
    if (!data_check(_row, "seasons", "struct", true, _errs)) return _errs;
    for (var _s = 0; _s < 4; _s++) {
        var _f = "seasons." + _seasons[_s];
        var _S = _row.seasons[$ _seasons[_s]];
        if (!is_struct(_S)) { array_push(_errs, data_err(_f, "missing season")); continue; }
        var _w = _S[$ "weights"];
        var _sum = 0;
        if (!is_struct(_w)) { array_push(_errs, data_err(_f + ".weights", "missing object")); }
        else {
            var _ks = variable_struct_get_names(_w);
            for (var _k = 0; _k < array_length(_ks); _k++) {
                var _v = _w[$ _ks[_k]];
                if (array_get_index(_names, _ks[_k]) < 0) array_push(_errs, data_err(_f + ".weights." + _ks[_k], "unknown weather state"));
                else if (!is_numeric(_v) || _v < 0) array_push(_errs, data_err(_f + ".weights." + _ks[_k], "must be a number >= 0"));
                else _sum += _v;
            }
            if (_sum <= 0) array_push(_errs, data_err(_f + ".weights", "sum must be > 0"));
            if ((_w[$ "snow"] ?? 0) > 0 && _S[$ "snow"] != true) array_push(_errs, data_err(_f + ".weights.snow", "snow weight needs \"snow\": true"));
        }
        var _t = _S[$ "temp"];
        if (!is_array(_t) || array_length(_t) != 2 || !is_numeric(_t[0]) || !is_numeric(_t[1]) || _t[0] > _t[1])
            array_push(_errs, data_err(_f + ".temp", "must be [low, high] with low <= high"));
        if (!is_bool(_S[$ "snow"])) array_push(_errs, data_err(_f + ".snow", "must be a bool"));
    }
    return _errs;
}

/// Builds the flat tables from the loaded "climate" rows (file order = climate index).
function weather__build(_W) {
    var _ids = data_ids("climate");
    _W.n = array_length(_ids);
    _W.ok = _W.n > 0;
    _W.ids = [];
    _W.cix = {};
    var _n = max(1, _W.n);
    _W.stick = array_create(_n, 0);
    _W.ovr = array_create(_n, -1);
    _W.wcum = array_create(_n * 4, undefined);
    _W.wsum = array_create(_n * 4, 1);
    _W.tlo = array_create(_n * 4, 10);
    _W.thi = array_create(_n * 4, 20);
    _W.snow = array_create(_n * 4, false);
    _W.cache_b = array_create(_n, -1);
    _W.cache_s = array_create(_n, 0);
    _W.force = array_create(_n, -1);
    _W.eff = array_create(_n, -1);
    var _seasons = ["spring", "summer", "autumn", "winter"];
    if (!_W.ok) {
        array_push(_W.ids, _W.default_id);
        for (var _q = 0; _q < 4; _q++) { var _cum = array_create(WeatherState.COUNT, 0); _cum[0] = 1; for (var _z = 1; _z < WeatherState.COUNT; _z++) _cum[_z] = 1; _W.wcum[_q] = _cum; }
        _W.n = 1;
        return;
    }
    for (var _c = 0; _c < _W.n; _c++) {
        var _row = data_row("climate", _ids[_c]);
        array_push(_W.ids, _ids[_c]);
        _W.cix[$ _ids[_c]] = _c;
        _W.stick[_c] = data_get(_row, "stickiness", 0.5);
        _W.ovr[_c] = array_get_index(_seasons, data_get(_row, "season_override", ""));
        for (var _s = 0; _s < 4; _s++) {
            var _S = _row.seasons[$ _seasons[_s]];
            var _k = _c * 4 + _s;
            var _cum2 = array_create(WeatherState.COUNT, 0);
            var _acc = 0;
            for (var _st = 0; _st < WeatherState.COUNT; _st++) {
                _acc += max(0, _S.weights[$ _W.names[_st]] ?? 0);
                _cum2[_st] = _acc;
            }
            _W.wcum[_k] = _cum2;
            _W.wsum[_k] = max(0.000001, _acc);
            _W.tlo[_k] = _S.temp[0];
            _W.thi[_k] = _S.temp[1];
            _W.snow[_k] = _S.snow == true;
        }
    }
    _W.default_c = _W.cix[$ _W.default_id] ?? 0;
    _W.rmap_for = -1;
}

/// World region index -> climate index table (rebuilt when the world's region list changes).
function weather__rmap(_W) {
    if (!world_loaded()) return;
    var _cnt = world_region_count();
    if (_W.rmap_for == _cnt) return;
    _W.rmap_for = _cnt;
    for (var _i = 0; _i < 256; _i++) _W.rmap[_i] = -1;
    for (var _r = 1; _r <= min(255, _cnt); _r++) {
        var _c = _W.cix[$ world_region(_r).id];
        if (_c == undefined) log_once("weather_noclimate_" + world_region(_r).id, LogLevel.WARN, "weather",
            "region '" + world_region(_r).id + "' has no climate.json row - it uses '" + _W.ids[_W.default_c] + "'");
        _W.rmap[_r] = _c ?? _W.default_c;
    }
}

// =====================================================================================
// Pure evaluation
// =====================================================================================

/// Season used for climate weights of a block: the calendar season of the block's start, or the region's override.
function weather__season_of_block(_W, _c, _b) {
    if (_W.ovr[_c] >= 0) return _W.ovr[_c];
    return ((((_b * _W.block_min) div CLOCK_DAY) div CLOCK_SEASON_DAYS) mod CLOCK_SEASONS);
}

/// Fresh weighted draw for (region c, block b).
function weather__draw(_W, _c, _b) {
    var _k = _c * 4 + weather__season_of_block(_W, _c, _b);
    var _u = rng_hash01(_b, _c, _W.seed ^ WEATHER_SALT_DRAW) * _W.wsum[_k];
    var _cum = _W.wcum[_k];
    for (var _s = 0; _s < WeatherState.COUNT - 1; _s++) if (_u < _cum[_s]) return _s;
    return WeatherState.COUNT - 1;
}

/// One chain step: block b repeats `prev` with probability stickiness, else draws.
function weather__step(_W, _c, _b, _prev) {
    if (rng_hash01(_b, _c, _W.seed ^ WEATHER_SALT_STICK) < _W.stick[_c]) return _prev;
    return weather__draw(_W, _c, _b);
}

/// @function weather__eval(W, c, b)
/// @description Uncached chain from the block's checkpoint (≤ checkpoint_blocks steps). Pure.
/// @returns {Real} WeatherState
function weather__eval(_W, _c, _b) {
    var _cp = _b - (_b mod _W.cp_blocks);
    var _st = weather__draw(_W, _c, _cp);
    for (var _bb = _cp + 1; _bb <= _b; _bb++) _st = weather__step(_W, _c, _bb, _st);
    return _st;
}

/// @function weather__state_at(W, c, b)
/// @description Cached evaluation (one cache entry per region: the next block costs one step). Ignores dev forces.
/// @returns {Real} WeatherState
function weather__state_at(_W, _c, _b) {
    if (_c < 0 || _c >= _W.n) return WeatherState.CLEAR;
    if (!_W.ok) return WeatherState.CLEAR;
    var _cb = _W.cache_b[_c];
    if (_cb == _b) return _W.cache_s[_c];
    var _st;
    if (_cb == _b - 1 && (_b mod _W.cp_blocks) != 0) _st = weather__step(_W, _c, _b, _W.cache_s[_c]);
    else _st = weather__eval(_W, _c, _b);
    _W.cache_b[_c] = _b;
    _W.cache_s[_c] = _st;
    return _st;
}

/// State now for region c, dev force first.
function weather__now(_W, _c) {
    if (_c < 0 || _c >= _W.n) return WeatherState.CLEAR;
    if (_W.force[_c] >= 0) return _W.force[_c];
    return weather__state_at(_W, _c, clock_total() div _W.block_min);
}

/// Climate index of a region id ("" = the current region).
function weather__c_of(_W, _region) {
    if (_region == "" || _region == undefined) return (_W.cur_c >= 0) ? _W.cur_c : _W.default_c;
    var _c = _W.cix[$ _region];
    if (_c == undefined) {
        log_once("weather_unknown_" + string(_region), LogLevel.WARN, "weather", "unknown climate region '" + string(_region) + "'");
        return _W.default_c;
    }
    return _c;
}

/// Climate region the player is in: the tracked overworld region; on a small map the region it was entered from;
/// without a live world (test scenes, MAP_DEMO) `weather.default_region`.
function weather__current_c(_W) {
    if (!world_loaded() || !world_maps_active()) return _W.default_c;
    if (world_maps_current_id() == WMAPS_OVERWORLD) {
        weather__rmap(_W);
        var _ix = world_track_region();
        var _c = (_ix > 0 && _ix < 256) ? _W.rmap[_ix] : -1;
        if (_c >= 0) _W.last_ow_c = _c;
    }
    return (_W.last_ow_c >= 0) ? _W.last_ow_c : _W.default_c;
}

/// Effective art season of region c now: override, else winter while it snows in a snow-allowed season, else the calendar.
function weather__eff_season(_W, _c, _cal) {
    if (_W.ovr[_c] >= 0) return _W.ovr[_c];
    if (_W.snow[_c * 4 + _cal] && weather__now(_W, _c) == WeatherState.SNOW) return 3;
    return _cal;
}

// =====================================================================================
// Per frame
// =====================================================================================

/// @function weather_update(live, shelter)
/// @description obj_game Step (after world_update): world seed, current region, displayed state + ramps, effective
///              seasons (chunk re-bakes on change), calendar art season, particles and lightning. live = a map scene
///              is shown (MAP_DEMO, WORLD_DEMO, PLAYING, PAUSED); shelter = light_indoor() of the last frame (0..1).
function weather_update(_live, _shelter) {
    var _W = global.__weather;
    if (_W == undefined) return;
    var _t0 = get_timer();
    _W.rt += DT;
    // world seed (runtime seed of this game); a new game / load clears the caches
    var _sess = save_session();
    var _seed = (is_struct(_sess) && is_numeric(_sess[$ "world_seed"])) ? (_sess.world_seed & RNG_M32) : 0;
    if (_seed != _W.seed) {
        _W.seed = _seed;
        for (var _i = 0; _i < _W.n; _i++) _W.cache_b[_i] = -1;
        _W.wind_b = -1;
        _W.cur_c = -1;          // snap the displayed weather (no ramp from the previous game)
    }
    // displayed weather of the current region
    var _c = weather__current_c(_W);
    var _target = weather__now(_W, _c);
    if (_W.cur_c < 0) {
        _W.state = _target; _W.prev = _target; _W.i_cur = 1; _W.i_prev = 0;
    } else {
        var _ramp = (_c != _W.cur_c) ? _W.region_ramp_s : _W.ramp_s;
        if (_target != _W.state) {
            if (_target == _W.prev) {
                var _ic = _W.i_cur;
                _W.prev = _W.state; _W.state = _target; _W.i_cur = _W.i_prev; _W.i_prev = _ic;
            } else {
                _W.prev = _W.state; _W.i_prev = _W.i_cur; _W.state = _target; _W.i_cur = 0;
            }
            _W.ramp = _ramp;
            _W.changes += 1;
            var _p = evt_scratch();
            _p.region = _W.ids[_c];
            _p.state = _W.names[_W.state];
            _p.prev = _W.names[_W.prev];
            evt_emit("weather_changed", _p);
        } else if (_c != _W.cur_c) {
            _W.ramp = _ramp;
        }
        _W.i_cur = min(1, _W.i_cur + DT / _W.ramp);
        _W.i_prev = max(0, _W.i_prev - DT / _W.ramp);
    }
    _W.cur_c = _c;
    // seasons: calendar art variant + per-region effective seasons (chunks re-bake when any changes)
    var _cal = clock_season();
    if (_W.cal_applied != _cal) {
        _W.cal_applied = _cal;
        if (asset_get_variant("season") != clock_season_name(_cal)) asset_set_variant("season", clock_season_name(_cal));
    }
    weather__eff_check(_W, _cal);
    // visuals
    _W.live = _live;
    _W.shelter = _shelter;
    _W.outdoors = _live && !(world_loaded() && world_maps_active() && world_maps_is_indoor());
    weather__particles_update(_W);
    weather__lightning_update(_W);
    _W.us = get_timer() - _t0;
    _W.max_us = max(_W.max_us * 0.999, _W.us);
}

/// Recomputes the effective season of every region when the block, calendar season, seed or a force changed.
function weather__eff_check(_W, _cal) {
    var _b = clock_total() div _W.block_min;
    var _key = (_b * 4 + _cal) * 1000003 + _W.force_serial * 7 + _W.seed;
    if (_key == _W.eff_key) return;
    _W.eff_key = _key;
    var _changed = false;
    for (var _c = 0; _c < _W.n; _c++) {
        var _e = weather__eff_season(_W, _c, _cal);
        if (_e != _W.eff[_c]) { _W.eff[_c] = _e; _changed = true; }
    }
    if (_changed) {
        _W.season_bumps += 1;
        map_defs_season_bump();
    }
}

/// Chunk-bake season resolver (map_season_set_resolver): 6×6 cells of 8 tiles around chunk (cx, cy).
function weather__season_resolver(_M, _cx, _cy, _out) {
    var _W = global.__weather;
    var _cal = clock_season();
    var _n = MAP_SEASON_GRID * MAP_SEASON_GRID;
    if (_W == undefined) { for (var _i = 0; _i < _n; _i++) _out[@ _i] = _cal; return; }
    if (world_loaded() && _M == world_stream_map()) {
        weather__rmap(_W);
        var _x0 = _cx * CHUNK_TILES - MAP_SEASON_CELL + 4;
        var _y0 = _cy * CHUNK_TILES - MAP_SEASON_CELL + 4;
        for (var _j = 0; _j < MAP_SEASON_GRID; _j++) {
            for (var _k = 0; _k < MAP_SEASON_GRID; _k++) {
                var _c = _W.rmap[world_region_at(_x0 + _k * MAP_SEASON_CELL, _y0 + _j * MAP_SEASON_CELL)];
                _out[@ _j * MAP_SEASON_GRID + _k] = (_c >= 0 && _W.eff[_c] >= 0) ? _W.eff[_c] : _cal;
            }
        }
        return;
    }
    // small map: maps.json `season` ("none" = the canonical summer art, else the region it was entered from); demo maps: current region
    var _s = -1;
    if (world_loaded() && world_maps_active() && _M == world_maps_map()) {
        if (data_get(world_maps_current_row(), "season", "world") == "none") _s = 1;
    }
    if (_s < 0) {
        var _cc = (_W.cur_c >= 0) ? _W.cur_c : _W.default_c;
        _s = (_W.eff[_cc] >= 0) ? _W.eff[_cc] : weather__eff_season(_W, _cc, _cal);
    }
    for (var _q = 0; _q < _n; _q++) _out[@ _q] = _s;
}

// =====================================================================================
// Derived values
// =====================================================================================

/// Base wind of a block: prevailing sign per region, amplitude by state, from the hash (pure).
function weather__wind_base(_W, _c, _b) {
    var _st = weather__state_at(_W, _c, _b);
    var _amp = 0.4;
    switch (_st) {
        case WeatherState.CLOUDY: _amp = 0.5; break;
        case WeatherState.RAIN: _amp = 0.6; break;
        case WeatherState.STORM: _amp = 1.0; break;
        case WeatherState.FOG: _amp = 0.15; break;
        case WeatherState.SNOW: _amp = 0.5; break;
        case WeatherState.ASH: _amp = 0.6; break;
    }
    var _prev = (rng_hash01(_c, 0, _W.seed ^ WEATHER_SALT_WIND) < 0.5) ? -1 : 1;
    var _u = rng_hash01(_b, _c, _W.seed ^ WEATHER_SALT_WIND);
    return _amp * clamp(_prev * (0.25 + 0.75 * _u) * ((_u < 0.15) ? -1 : 1), -1, 1);
}

/// Wind of region c at game minute t (float): blocks blended with smoothstep + real-time gusts (deterministic sines).
function weather__wind(_W, _c, _t) {
    var _b = floor(_t / _W.block_min);
    var _w0, _w1;
    if (_c == _W.wind_c && _b == _W.wind_b) { _w0 = _W.wind_w0; _w1 = _W.wind_w1; }
    else {
        _w0 = weather__wind_base(_W, _c, _b);
        _w1 = weather__wind_base(_W, _c, _b + 1);
        if (_c == _W.cur_c) { _W.wind_c = _c; _W.wind_b = _b; _W.wind_w0 = _w0; _W.wind_w1 = _w1; }
    }
    var _f = clamp((_t - _b * _W.block_min) / _W.block_min, 0, 1);
    var _base = lerp(_w0, _w1, _f * _f * (3 - 2 * _f));
    var _g = (weather__now(_W, _c) == WeatherState.STORM) ? 0.35 : 0.18;
    var _gust = _g * sin(_W.rt * 0.9 + _c * 1.3) * (0.6 + 0.4 * sin(_W.rt * 0.21 + _c * 0.7));
    return clamp(_base + _gust, -1, 1);
}

/// @function weather_state([region])
/// @returns {String} State name now ("" region = the current one)
function weather_state(_region = "") {
    var _W = global.__weather;
    return _W.names[weather__now(_W, weather__c_of(_W, _region))];
}

/// @function weather_state_id([region])
/// @returns {Real} WeatherState now
function weather_state_id(_region = "") {
    var _W = global.__weather;
    return weather__now(_W, weather__c_of(_W, _region));
}

/// @function weather_state_at(region, block)
/// @description Pure state of a region at a block index (no dev force). Same seed + block -> same state, always.
/// @returns {Real} WeatherState
function weather_state_at(_region, _block) {
    var _W = global.__weather;
    return weather__state_at(_W, weather__c_of(_W, _region), _block);
}

/// @function weather_state_name(state)
/// @returns {String}
function weather_state_name(_st) { return global.__weather.names[clamp(_st, 0, WeatherState.COUNT - 1)]; }

/// @function weather_state_from_name(name)
/// @returns {Real} WeatherState or -1
function weather_state_from_name(_name) { return array_get_index(global.__weather.names, _name); }

/// @function weather_block()
/// @returns {Real} Current block index (clock_total div block minutes)
function weather_block() { return clock_total() div global.__weather.block_min; }

/// @function weather_block_minutes()
/// @returns {Real}
function weather_block_minutes() { return global.__weather.block_min; }

/// @function weather_region()
/// @returns {String} Climate region id of the displayed weather
function weather_region() { var _W = global.__weather; return _W.ids[(_W.cur_c >= 0) ? _W.cur_c : _W.default_c]; }

/// @function weather_regions()
/// @returns {Array<String>} Climate region ids in file order (shared)
function weather_regions() { return global.__weather.ids; }

/// @function weather_displayed()
/// @returns {Struct} Live record {state, prev, i_cur, i_prev} of the current region's visuals (shared, read-only)
function weather_displayed() { return global.__weather; }

/// @function weather_intensity()
/// @returns {Real} 0..1 ramp of the displayed state (current region)
function weather_intensity() { return global.__weather.i_cur; }

/// @function weather_wind([region])
/// @returns {Real} -1..1 (positive = blowing east), smooth, deterministic
function weather_wind(_region = "") {
    var _W = global.__weather;
    return weather__wind(_W, weather__c_of(_W, _region), clock_total() + clock_frac());
}

/// Intensity weight of a region's state for derived values (current region: the ramp; others: 1).
function weather__weight(_W, _c) { return (_c == _W.cur_c) ? _W.i_cur : 1; }

/// @function weather_temperature([region])
/// @returns {Real} °C: season range with a day curve (coldest ~03:00, warmest ~15:00) plus a state offset
function weather_temperature(_region = "") {
    var _W = global.__weather;
    var _c = weather__c_of(_W, _region);
    var _s = (_W.ovr[_c] >= 0) ? _W.ovr[_c] : clock_season();
    var _k = _c * 4 + _s;
    var _d = 0.5 - 0.5 * cos(2 * pi * (clock_minute_f() - 180) / CLOCK_DAY);
    var _t = lerp(_W.tlo[_k], _W.thi[_k], _d);
    var _off = 0;
    switch (weather__now(_W, _c)) {
        case WeatherState.RAIN: _off = -2; break;
        case WeatherState.STORM: _off = -3; break;
        case WeatherState.SNOW: _off = -3; break;
        case WeatherState.FOG: _off = -1; break;
        case WeatherState.ASH: _off = 2; break;
    }
    return _t + _off * weather__weight(_W, _c);
}

/// Visibility factor of a state at full intensity.
function weather__vis_of(_st) {
    switch (_st) {
        case WeatherState.FOG: return 0.5;
        case WeatherState.STORM: return 0.6;
        case WeatherState.ASH: return 0.6;
        case WeatherState.SNOW: return 0.7;
        case WeatherState.RAIN: return 0.8;
    }
    return 1;
}

/// @function weather_visibility([region])
/// @returns {Real} 0..1 (1 = clear air); the current region blends the ramping states
function weather_visibility(_region = "") {
    var _W = global.__weather;
    var _c = weather__c_of(_W, _region);
    if (_c == _W.cur_c && _W.force[_c] < 0) {
        return lerp(1, weather__vis_of(_W.state), _W.i_cur) * lerp(1, weather__vis_of(_W.prev), _W.i_prev);
    }
    return weather__vis_of(weather__now(_W, _c));
}

/// @function weather_wetness([region])
/// @returns {Real} 0..1 (rain 0.8, storm 1, snow 0.3)
function weather_wetness(_region = "") {
    var _W = global.__weather;
    var _c = weather__c_of(_W, _region);
    var _st = weather__now(_W, _c);
    var _v = (_st == WeatherState.STORM) ? 1 : ((_st == WeatherState.RAIN) ? 0.8 : ((_st == WeatherState.SNOW) ? 0.3 : 0));
    return _v * weather__weight(_W, _c);
}

/// @function weather_fire_spread_mult([region])
/// @description Hook stub for Step 54 (fire spread): rain 0.2, storm 0, else 1. TODO(step-54): Step 54 replaces the values.
/// @returns {Real}
function weather_fire_spread_mult(_region = "") {
    var _st = weather_state_id(_region);
    if (_st == WeatherState.STORM) return 0;
    if (_st == WeatherState.RAIN) return 0.2;
    return 1;
}

/// @function weather_fishing_mod([region])
/// @description Hook stub for Step 67 (bite-rate multiplier): rain 1.2, fog 1.1, storm 0.8, else 1. TODO(step-67)
/// @returns {Real}
function weather_fishing_mod(_region = "") {
    switch (weather_state_id(_region)) {
        case WeatherState.RAIN: return 1.2;
        case WeatherState.FOG: return 1.1;
        case WeatherState.STORM: return 0.8;
    }
    return 1;
}

/// @function weather_ai_vision_mult([region])
/// @description Hook stub for Step 21 (sight range multiplier): fog 0.5, storm / ash 0.7, snow 0.8, else 1. TODO(step-21)
/// @returns {Real}
function weather_ai_vision_mult(_region = "") {
    switch (weather_state_id(_region)) {
        case WeatherState.FOG: return 0.5;
        case WeatherState.STORM: return 0.7;
        case WeatherState.ASH: return 0.7;
        case WeatherState.SNOW: return 0.8;
    }
    return 1;
}

/// @function weather_shelter_urgency([region])
/// @description Hook stub for Step 46 (NPCs seek shelter, 0..1): storm 1, ash 0.8, snow 0.6, rain 0.5, else 0. TODO(step-46)
/// @returns {Real}
function weather_shelter_urgency(_region = "") {
    switch (weather_state_id(_region)) {
        case WeatherState.STORM: return 1;
        case WeatherState.ASH: return 0.8;
        case WeatherState.SNOW: return 0.6;
        case WeatherState.RAIN: return 0.5;
    }
    return 0;
}

/// @function weather_flash()
/// @returns {Real} Lightning flash alpha now (0 = none); drawn by the lighting pass
function weather_flash() {
    var _W = global.__weather;
    return (_W.flash_t <= 0) ? 0 : _W.l_alpha * (_W.flash_t / _W.l_fade);
}

/// @function weather_season_of(region)
/// @returns {Real} Effective art season block of a climate region (override / snowfall / calendar)
function weather_season_of(_region) {
    var _W = global.__weather;
    return weather__eff_season(_W, weather__c_of(_W, _region), clock_season());
}

// =====================================================================================
// Dev overrides
// =====================================================================================

/// @function weather_set_force(state, [region])
/// @description Dev override: region ("" = current) shows `state` until weather_clear_force. Not saved.
/// @returns {Bool}
function weather_set_force(_st, _region = "") {
    var _W = global.__weather;
    if (_st < 0 || _st >= WeatherState.COUNT) return false;
    _W.force[weather__c_of(_W, _region)] = _st;
    _W.force_serial += 1;
    return true;
}

/// @function weather_clear_force()
/// @description Removes every dev override: all regions follow their climate again (ramping).
function weather_clear_force() {
    var _W = global.__weather;
    for (var _c = 0; _c < _W.n; _c++) _W.force[_c] = -1;
    _W.force_serial += 1;
}

// =====================================================================================
// Particles + lightning
// =====================================================================================

/// One particle system for the whole game (created once; destroyed in weather_shutdown).
function weather__particles_create(_W) {
    _W.ps = part_system_create();
    if (_W.ps == -1) { log_warn("weather", "part_system_create failed - no weather particles"); return; }
    dev_count_create(DevRes.PARTICLE, 0);
    part_system_automatic_draw(_W.ps, false);
    var _px = render_px_sprite();
    // rain (also storm): 4-px streaks along the direction of travel
    var _r = part_type_create();
    if (_px != -1) part_type_sprite(_r, _px, false, false, false); else part_type_shape(_r, pt_shape_pixel);
    part_type_scale(_r, 4, 1);
    part_type_orientation(_r, 0, 0, 0, 0, true);
    part_type_colour1(_r, make_colour_rgb(160, 180, 220));
    part_type_alpha1(_r, 0.55);
    part_type_speed(_r, 4.5, 6, 0, 0);
    part_type_direction(_r, 266, 274, 0, 0);
    part_type_life(_r, 30, 50);
    _W.pt[WeatherState.RAIN] = _r;
    // snow: 1 px flakes that wander
    var _s = part_type_create();
    if (_px != -1) part_type_sprite(_s, _px, false, false, false); else part_type_shape(_s, pt_shape_pixel);
    part_type_colour1(_s, c_white);
    part_type_alpha2(_s, 0.95, 0.6);
    part_type_speed(_s, 0.45, 0.9, 0, 0);
    part_type_direction(_s, 255, 285, 0, 8);
    part_type_life(_s, 200, 320);
    _W.pt[WeatherState.SNOW] = _s;
    // ash: slow dark specks
    var _a = part_type_create();
    if (_px != -1) part_type_sprite(_a, _px, false, false, false); else part_type_shape(_a, pt_shape_pixel);
    part_type_colour2(_a, make_colour_rgb(95, 88, 82), make_colour_rgb(60, 55, 52));
    part_type_alpha2(_a, 0.85, 0.4);
    part_type_speed(_a, 0.25, 0.6, 0, 0);
    part_type_direction(_a, 250, 290, 0, 5);
    part_type_life(_a, 240, 380);
    _W.pt[WeatherState.ASH] = _a;
    // fog drift: big faint bands moving with the wind
    var _f = part_type_create();
    if (_px != -1) part_type_sprite(_f, _px, false, false, false); else part_type_shape(_f, pt_shape_pixel);
    part_type_scale(_f, 32, 10);
    part_type_colour1(_f, make_colour_rgb(200, 205, 212));
    part_type_alpha3(_f, 0, 0.07, 0);
    part_type_speed(_f, 0.1, 0.25, 0, 0);
    part_type_direction(_f, 0, 0, 0, 0);
    part_type_life(_f, 300, 480);
    _W.pt_fog = _f;
}

/// Spawn rate (particles per frame at intensity 1) and type of a state.
function weather__rate(_st) {
    switch (_st) {
        case WeatherState.RAIN: return 7;
        case WeatherState.STORM: return 13;
        case WeatherState.SNOW: return 3;
        case WeatherState.ASH: return 2.5;
        case WeatherState.FOG: return 0.35;
    }
    return 0;
}

function weather__ptype(_W, _st) {
    switch (_st) {
        case WeatherState.RAIN: case WeatherState.STORM: return _W.pt[WeatherState.RAIN];
        case WeatherState.SNOW: return _W.pt[WeatherState.SNOW];
        case WeatherState.ASH: return _W.pt[WeatherState.ASH];
        case WeatherState.FOG: return _W.pt_fog;
    }
    return -1;
}

/// Spawns this frame's particles over the view (cosmetic stream), steers them with the wind, enforces the cap.
function weather__particles_update(_W) {
    if (_W.ps == -1) return;
    if (!_W.outdoors) {
        if (part_particles_count(_W.ps) > 0) part_particles_clear(_W.ps);
        return;
    }
    var _wind = weather__wind(_W, _W.cur_c, clock_total() + clock_frac());
    var _dir = 270 + _wind * 35;
    if (_W.pt[WeatherState.RAIN] != -1) part_type_direction(_W.pt[WeatherState.RAIN], _dir - 3, _dir + 3, 0, 0);
    if (_W.pt[WeatherState.SNOW] != -1) part_type_direction(_W.pt[WeatherState.SNOW], _dir - 15, _dir + 15, 0, 8);
    if (_W.pt[WeatherState.ASH] != -1) part_type_direction(_W.pt[WeatherState.ASH], _dir - 20, _dir + 20, 0, 5);
    if (_W.pt_fog != -1) {
        part_type_direction(_W.pt_fog, (_wind >= 0) ? 0 : 180, (_wind >= 0) ? 0 : 180, 0, 0);
        part_type_speed(_W.pt_fog, 0.05 + abs(_wind) * 0.2, 0.1 + abs(_wind) * 0.3, 0, 0);
    }
    var _left = _W.pmax - part_particles_count(_W.ps);
    if (_left <= 0) return;
    var _vx = cam_view_x(), _vy = cam_view_y();
    var _cos = global.rng.cosmetic;
    for (var _layer = 0; _layer < 2; _layer++) {
        var _st = (_layer == 0) ? _W.state : _W.prev;
        var _i = (_layer == 0) ? _W.i_cur : _W.i_prev;
        var _pt = weather__ptype(_W, _st);
        if (_pt == -1 || _i <= 0.001) continue;
        _W.pacc += weather__rate(_st) * _i;
        while (_W.pacc >= 1 && _left > 0) {
            _W.pacc -= 1;
            _left -= 1;
            var _x = rng_range(_cos, _vx - 80, _vx + VIEW_W + 80);
            var _y = (_st == WeatherState.FOG) ? rng_range(_cos, _vy, _vy + VIEW_H) : rng_range(_cos, _vy - 40, _vy + VIEW_H - 20);
            part_particles_create(_W.ps, _x, _y, _pt, 1);
        }
    }
    _W.pacc = min(_W.pacc, 4);
}

/// Lightning in storms (intensity > 0.5): every 6-20 real s (cosmetic stream), flash alpha 0.5 -> 0 over 0.25 s,
/// event `weather_lightning` {region, x, y} (world px inside the view).
function weather__lightning_update(_W) {
    if (_W.flash_t > 0) _W.flash_t = max(0, _W.flash_t - DT);
    var _storm = (_W.state == WeatherState.STORM && _W.i_cur > 0.5);
    if (!_storm || !_W.outdoors) return;
    _W.flash_cd -= DT;
    if (_W.flash_cd > 0) return;
    var _cos = global.rng.cosmetic;
    _W.flash_cd = rng_range(_cos, _W.lmin, max(_W.lmin, _W.lmax));
    _W.flash_t = _W.l_fade;
    _W.flashes += 1;
    var _p = evt_scratch();
    _p.region = _W.ids[_W.cur_c];
    _p.x = cam_view_x() + rng_range(_cos, 0, VIEW_W);
    _p.y = cam_view_y() + rng_range(_cos, 0, VIEW_H);
    evt_emit("weather_lightning", _p);
}

/// ABOVE pass (order 200, over roofs and canopies; the lighting pass darkens them at night).
function weather__draw_particles() {
    var _W = global.__weather;
    if (_W == undefined || _W.ps == -1 || !_W.outdoors || _W.shelter > 0.5) return;
    part_system_drawit(_W.ps);
}

/// @function weather_particle_count()
/// @returns {Real} Live weather particles (cap `weather.particles_max`)
function weather_particle_count() {
    var _W = global.__weather;
    return (_W == undefined || _W.ps == -1) ? 0 : part_particles_count(_W.ps);
}

/// @function weather_stats()
/// @returns {Struct} The module record (shared, read-only): us, max_us, changes, flashes, season_bumps, seed
function weather_stats() { return global.__weather; }

/// F3 overlay section (4 Hz).
function weather__overlay_lines(_L, _C) {
    if (!variable_global_exists("__weather") || global.__weather == undefined || !variable_global_exists("__clock")) return;
    var _W = global.__weather;
    array_push(_L, "time: " + clock_string() + " | x" + string(clock_scale()) + (clock_paused() ? " PAUSED (" + clock_pause_reasons() + ")" : "")
        + " | clock " + string_format(clock_update_us() / 1000, 1, 3) + " ms");
    array_push(_C, c_white);
    array_push(_L, "weather: " + weather_region() + " " + _W.names[_W.state] + " " + string_format(_W.i_cur, 1, 2)
        + (_W.i_prev > 0 ? " (" + _W.names[_W.prev] + " " + string_format(_W.i_prev, 1, 2) + ")" : "")
        + " | wind " + string_format(weather_wind(), 1, 2) + " | particles " + string(weather_particle_count()) + "/" + string(_W.pmax)
        + " | " + string_format(_W.us / 1000, 1, 3) + " ms");
    array_push(_C, (_W.us > 600) ? c_red : c_white);
}
