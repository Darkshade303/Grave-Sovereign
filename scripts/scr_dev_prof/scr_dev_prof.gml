// scr_dev_prof (IDE folder Debug) — profiler scopes, frame statistics, leak counters, memory estimate and the
// F3 debug overlay. Owner: Step 04. Docs: docs/systems/dev_tools.md.
// Profiler and counters always run (cheap, pull-based, no allocation per call); the overlay exists in DEBUG only.
// Any module may call dev_prof_begin/end and dev_count_create/destroy (they are safe before dev_prof_init).

/// Resource kinds tracked by the leak counters. Append only, before COUNT.
enum DevRes {
    POOL,         // struct pools (util_pool_*)
    BUFFER,
    SURFACE,
    SPRITE,       // sprite_add / sprite_create_from_surface
    DS,           // ds_list / ds_map / ds_grid / ds_priority ...
    PARTICLE,     // particle systems
    TIMESOURCE,
    VBUFFER,      // vertex buffers
    FONT,         // font_add
    COUNT
}

#macro DEV_PROF_WINDOW     120     // frames in the average / max window
#macro DEV_PROF_MAX        48      // profiler scopes (names)
#macro DEV_PROF_DEPTH      32      // max nesting
#macro DEV_FPS_WINDOW      600     // frames kept for the 1% low
#macro DEV_OVERLAY_FRAMES  15      // overlay strings rebuilt every 15 Steps (4 Hz)
#macro DEV_BADGE_FRAMES    600     // a green selftest badge stays 10 s (a red one stays)
#macro DEV_GUI_ORDER       900     // overlay GUI callback order (console: 1000)

/// @function dev_prof_init()
/// @description Creates the profiler, frame statistics and counters. Call once at boot, right after log_init.
function dev_prof_init() {
    var _names = array_create(DevRes.COUNT, "");
    _names[DevRes.POOL] = "pool"; _names[DevRes.BUFFER] = "buffer"; _names[DevRes.SURFACE] = "surface";
    _names[DevRes.SPRITE] = "sprite"; _names[DevRes.DS] = "ds"; _names[DevRes.PARTICLE] = "particle";
    _names[DevRes.TIMESOURCE] = "timesrc"; _names[DevRes.VBUFFER] = "vbuffer"; _names[DevRes.FONT] = "font";
    global.__dev = {
        // profiler
        p_index: {},                                         // name -> slot
        p_names: array_create(DEV_PROF_MAX, ""),
        p_count: 0,
        p_acc: array_create(DEV_PROF_MAX, 0),                // µs accumulated this frame
        p_last: array_create(DEV_PROF_MAX, 0),               // µs last frame
        p_sum: array_create(DEV_PROF_MAX, 0),                // µs over the window
        p_hist: array_create(DEV_PROF_MAX * DEV_PROF_WINDOW, 0),   // flat ring [slot * WINDOW + pos]
        hist_pos: 0,
        hist_n: 0,
        stack_slot: array_create(DEV_PROF_DEPTH, 0),
        stack_t0: array_create(DEV_PROF_DEPTH, 0),
        depth: 0,
        unmatched: 0,
        // frame statistics
        f_dt: array_create(DEV_FPS_WINDOW, 0),               // µs between frames (delta_time)
        f_pos: 0,
        f_n: 0,
        f_sorted: array_create(DEV_FPS_WINDOW, 0),           // scratch for the 1% low
        f_cpu: array_create(DEV_PROF_WINDOW, 0),             // µs from Step start to Draw GUI end
        f_cpu_pos: 0,
        f_cpu_n: 0,
        f_t0: get_timer(),
        // counters
        c_names: _names,
        c_alive: array_create(DevRes.COUNT, 0),
        c_peak: array_create(DevRes.COUNT, 0),
        c_created: array_create(DevRes.COUNT, 0),
        c_destroyed: array_create(DevRes.COUNT, 0),
        c_bytes: array_create(DevRes.COUNT, 0),
        pools: [],                                           // watched pools {name, pool}
        sections: [],                                        // overlay sections {name, fn(lines, cols)} (Step 05)
        // overlay (DEBUG)
        overlay_on: false,
        overlay_ready: false,
        lines: [],
        cols: [],
        box_w: 0,
        timer: 0,
        badge_text: "",
        badge_col: c_white,
        badge_frames: 0,
        stats: { fps_avg: 0, ms_avg: 0, ms_max: 0, low1_fps: 0, cpu_avg: 0, cpu_max: 0 }
    };
}

// =====================================================================================
// Profiler
// =====================================================================================

/// @function dev_prof_begin(name)
/// @description Opens a timing scope. Nesting is allowed (times are inclusive); close with dev_prof_end(name).
///              No allocation after the first call for a name.
/// @param {String} _name Scope name, e.g. "input"
function dev_prof_begin(_name) {
    var _D = global.__dev;
    var _s = _D.p_index[$ _name];
    if (_s == undefined) {
        _s = dev__prof_slot(_name);
        if (_s < 0) return;
    }
    if (_D.depth >= DEV_PROF_DEPTH) {
        dev__prof_unmatched("nesting deeper than " + string(DEV_PROF_DEPTH) + " at '" + _name + "'");
        return;
    }
    _D.stack_slot[_D.depth] = _s;
    _D.stack_t0[_D.depth] = get_timer();
    _D.depth += 1;
}

/// @function dev_prof_end(name)
/// @description Closes the innermost scope, which must be `name`. A mismatch asserts in DEBUG; if `name` is open
///              further down, the scopes above it are dropped so the stack recovers.
/// @param {String} _name Scope name given to dev_prof_begin
function dev_prof_end(_name) {
    var _t = get_timer();
    var _D = global.__dev;
    var _d = _D.depth;
    if (_d <= 0) {
        dev__prof_unmatched("dev_prof_end('" + _name + "') without a matching begin");
        return;
    }
    var _s = _D.stack_slot[_d - 1];
    if (_D.p_names[_s] != _name) {
        var _found = -1;
        for (var _i = _d - 2; _i >= 0; _i--) {
            if (_D.p_names[_D.stack_slot[_i]] == _name) { _found = _i; break; }
        }
        var _open = _D.p_names[_s];
        if (_found >= 0) _D.depth = _found;       // drop the unclosed scopes above it (not timed)
        dev__prof_unmatched("dev_prof_end('" + _name + "') but the open scope is '" + _open + "'");
        if (_found < 0) return;
        _d = _D.depth + 1;
        _s = _D.stack_slot[_d - 1];
    }
    _D.depth = _d - 1;
    _D.p_acc[_s] += _t - _D.stack_t0[_d - 1];
}

/// @function dev_prof_avg_ms(name)
/// @returns {Real} Average ms per frame over the last 120 frames (0 if unknown)
function dev_prof_avg_ms(_name) {
    var _D = global.__dev;
    var _s = _D.p_index[$ _name];
    if (_s == undefined || _D.hist_n <= 0) return 0;
    return _D.p_sum[_s] / _D.hist_n / 1000;
}

/// @function dev_prof_max_ms(name)
/// @returns {Real} Worst frame in ms over the last 120 frames (0 if unknown)
function dev_prof_max_ms(_name) {
    var _D = global.__dev;
    var _s = _D.p_index[$ _name];
    if (_s == undefined) return 0;
    var _m = 0;
    var _base = _s * DEV_PROF_WINDOW;
    for (var _i = 0; _i < DEV_PROF_WINDOW; _i++) _m = max(_m, _D.p_hist[_base + _i]);
    return _m / 1000;
}

/// @function dev_prof_p95_ms(name)
/// @returns {Real} 95th percentile frame in ms over the last 120 frames (0 if unknown). Allocates: 4 Hz displays only.
function dev_prof_p95_ms(_name) {
    var _D = global.__dev;
    var _s = _D.p_index[$ _name];
    if (_s == undefined || _D.hist_n <= 0) return 0;
    var _a = array_create(_D.hist_n, 0);
    array_copy(_a, 0, _D.p_hist, _s * DEV_PROF_WINDOW, _D.hist_n);
    array_sort(_a, true);
    return _a[clamp(ceil(0.95 * _D.hist_n) - 1, 0, _D.hist_n - 1)] / 1000;
}

/// @function dev_prof_last_us(name)
/// @returns {Real} µs measured in the last completed frame
function dev_prof_last_us(_name) {
    var _D = global.__dev;
    var _s = _D.p_index[$ _name];
    return (_s == undefined) ? 0 : _D.p_last[_s];
}

/// @function dev_prof_depth()
/// @returns {Real} Open scopes right now (0 between frames)
function dev_prof_depth() {
    return global.__dev.depth;
}

/// @function dev_prof_unmatched()
/// @returns {Real} Unmatched begin/end pairs since boot
function dev_prof_unmatched() {
    return global.__dev.unmatched;
}

/// @function dev_prof_names()
/// @returns {Array<String>} Scope names in first-use order (new array)
function dev_prof_names() {
    var _D = global.__dev;
    var _out = array_create(_D.p_count, "");
    array_copy(_out, 0, _D.p_names, 0, _D.p_count);
    return _out;
}

/// @function dev_frame_begin()
/// @description First call of every Step: closes the previous frame (profiler window, frame time) and starts the
///              CPU timer. Open scopes left from the previous frame count as unmatched.
function dev_frame_begin() {
    var _D = global.__dev;
    if (_D.depth > 0) {
        var _open = _D.p_names[_D.stack_slot[_D.depth - 1]];
        _D.depth = 0;
        dev__prof_unmatched("scope '" + _open + "' still open at frame end");
    }
    var _pos = _D.hist_pos;
    var _n = _D.p_count;
    var _acc = _D.p_acc;
    var _hist = _D.p_hist;
    var _sum = _D.p_sum;
    var _last = _D.p_last;
    for (var _s = 0; _s < _n; _s++) {
        var _k = _s * DEV_PROF_WINDOW + _pos;
        var _v = _acc[_s];
        _sum[_s] += _v - _hist[_k];
        _hist[_k] = _v;
        _last[_s] = _v;
        _acc[_s] = 0;
    }
    _D.hist_pos = (_pos + 1) mod DEV_PROF_WINDOW;
    if (_D.hist_n < DEV_PROF_WINDOW) _D.hist_n += 1;

    _D.f_dt[_D.f_pos] = delta_time;
    _D.f_pos = (_D.f_pos + 1) mod DEV_FPS_WINDOW;
    if (_D.f_n < DEV_FPS_WINDOW) _D.f_n += 1;
    _D.f_t0 = get_timer();
}

/// @function dev_frame_end()
/// @description Last call of the frame (end of Draw GUI): records CPU time since dev_frame_begin.
function dev_frame_end() {
    var _D = global.__dev;
    _D.f_cpu[_D.f_cpu_pos] = get_timer() - _D.f_t0;
    _D.f_cpu_pos = (_D.f_cpu_pos + 1) mod DEV_PROF_WINDOW;
    if (_D.f_cpu_n < DEV_PROF_WINDOW) _D.f_cpu_n += 1;
}

/// @function dev_frame_stats()
/// @description Recomputes frame statistics (sorts up to 600 numbers: call at most a few times per second).
/// @returns {Struct} Shared struct {fps_avg, ms_avg, ms_max (last 120 frames), low1_fps (last 600), cpu_avg, cpu_max}
function dev_frame_stats() {
    var _D = global.__dev;
    var _st = _D.stats;
    var _n = _D.f_n;
    var _w = min(_n, DEV_PROF_WINDOW);
    var _sum = 0;
    var _mx = 0;
    for (var _i = 1; _i <= _w; _i++) {
        var _k = _D.f_pos - _i;
        if (_k < 0) _k += DEV_FPS_WINDOW;
        var _v = _D.f_dt[_k];
        _sum += _v;
        _mx = max(_mx, _v);
    }
    _st.ms_avg = (_w > 0) ? _sum / _w / 1000 : 0;
    _st.ms_max = _mx / 1000;
    _st.fps_avg = (_st.ms_avg > 0) ? 1000 / _st.ms_avg : 0;

    // 1% low: average of the worst 1% frame times over the last 600 frames, as FPS
    var _low = 0;
    if (_n > 0) {
        var _srt = _D.f_sorted;
        array_copy(_srt, 0, _D.f_dt, 0, DEV_FPS_WINDOW);
        array_sort(_srt, false);                              // descending; unfilled slots (0) end up last
        var _worst = max(1, floor(_n / 100));
        var _ws = 0;
        for (var _j = 0; _j < _worst; _j++) _ws += _srt[_j];
        _low = (_ws > 0) ? 1000000 / (_ws / _worst) : 0;
    }
    _st.low1_fps = _low;

    var _cn = _D.f_cpu_n;
    var _cs = 0;
    var _cm = 0;
    for (var _c = 0; _c < _cn; _c++) {
        _cs += _D.f_cpu[_c];
        _cm = max(_cm, _D.f_cpu[_c]);
    }
    _st.cpu_avg = (_cn > 0) ? _cs / _cn / 1000 : 0;
    _st.cpu_max = _cm / 1000;
    return _st;
}

/// Finds or creates the slot of a scope name.
function dev__prof_slot(_name) {
    var _D = global.__dev;
    if (_D.p_count >= DEV_PROF_MAX) {
        log_once("prof_full", LogLevel.WARN, "dev", "profiler: more than " + string(DEV_PROF_MAX) + " scopes; '" + _name + "' ignored");
        return -1;
    }
    var _s = _D.p_count;
    _D.p_names[_s] = _name;
    _D.p_index[$ _name] = _s;
    _D.p_count += 1;
    return _s;
}

/// Counts and reports an unmatched begin/end (asserts: throws in DEBUG).
function dev__prof_unmatched(_msg) {
    global.__dev.unmatched += 1;
    assert_fail("profiler: " + _msg);
}

// =====================================================================================
// Leak counters and memory estimate
// =====================================================================================

/// @function dev_count_create(kind, [bytes])
/// @description Records the creation of a resource. Call right after a successful create.
/// @param {Real} _kind DevRes
/// @param {Real} _bytes Size for the memory estimate (buffers: size, surfaces: w*h*4, sprites: w*h*4*frames)
function dev_count_create(_kind, _bytes = 0) {
    if (!variable_global_exists("__dev")) return;
    var _D = global.__dev;
    _D.c_alive[_kind] += 1;
    _D.c_created[_kind] += 1;
    _D.c_bytes[_kind] += _bytes;
    if (_D.c_alive[_kind] > _D.c_peak[_kind]) _D.c_peak[_kind] = _D.c_alive[_kind];
}

/// @function dev_count_destroy(kind, [bytes])
/// @description Records the destruction of a resource (same kind and bytes as its create).
function dev_count_destroy(_kind, _bytes = 0) {
    if (!variable_global_exists("__dev")) return;
    var _D = global.__dev;
    _D.c_alive[_kind] -= 1;
    _D.c_destroyed[_kind] += 1;
    _D.c_bytes[_kind] -= _bytes;
    if (_D.c_alive[_kind] < 0) {
        log_once("dev_count_neg_" + string(_kind), LogLevel.WARN, "dev",
            "counter '" + _D.c_names[_kind] + "' went below 0 (destroy without create)");
    }
}

/// @function dev_count_alive(kind)
/// @returns {Real}
function dev_count_alive(_kind) { return global.__dev.c_alive[_kind]; }

/// @function dev_count_peak(kind)
/// @returns {Real}
function dev_count_peak(_kind) { return global.__dev.c_peak[_kind]; }

/// @function dev_count_created(kind)
/// @returns {Real}
function dev_count_created(_kind) { return global.__dev.c_created[_kind]; }

/// @function dev_count_bytes(kind)
/// @returns {Real} Tracked bytes alive for this kind
function dev_count_bytes(_kind) { return global.__dev.c_bytes[_kind]; }

/// @function dev_count_name(kind)
/// @returns {String}
function dev_count_name(_kind) { return global.__dev.c_names[_kind]; }

/// @function dev_pool_watch(name, pool)
/// @description Shows a util_pool on the overlay (in use / peak). Long-lived pools only; dev_pool_unwatch to stop.
function dev_pool_watch(_name, _pool) {
    if (!variable_global_exists("__dev")) return;
    dev_pool_unwatch(_name);
    array_push(global.__dev.pools, { name: _name, pool: _pool });
}

/// @function dev_pool_unwatch(name)
function dev_pool_unwatch(_name) {
    var _p = global.__dev.pools;
    for (var _i = array_length(_p) - 1; _i >= 0; _i--) if (_p[_i].name == _name) array_delete(_p, _i, 1);
}

/// @function dev_mem_estimate()
/// @description Tracked bytes (buffers, surfaces, added sprites) + GC object count. Allocates: 4 Hz at most.
/// @returns {Struct} {buffers, surfaces, sprites, total (bytes), gc_objects (-1 if unavailable)}
function dev_mem_estimate() {
    var _D = global.__dev;
    var _gc = -1;
    try {
        var _g = gc_get_stats();
        var _arr = is_struct(_g) ? _g[$ "num_objects_in_generation"] : undefined;
        if (is_array(_arr)) {
            _gc = 0;
            for (var _i = 0; _i < array_length(_arr); _i++) _gc += _arr[_i];
        }
    } catch (_ex) {
        _gc = -1;
    }
    var _b = _D.c_bytes[DevRes.BUFFER] + _D.c_bytes[DevRes.VBUFFER];
    var _s = _D.c_bytes[DevRes.SURFACE];
    var _p = _D.c_bytes[DevRes.SPRITE];
    return { buffers: _b, surfaces: _s, sprites: _p, total: _b + _s + _p, gc_objects: _gc };
}

// =====================================================================================
// Debug overlay (F3, DEBUG only)
// =====================================================================================

/// @function dev_overlay_init()
/// @description Registers the overlay's GUI callback (DEBUG builds only).
function dev_overlay_init() {
    if (!DEBUG) return;
    global.__dev.overlay_ready = true;
    render_register(RenderPass.GUI, "dev_overlay", dev_overlay_draw, DEV_GUI_ORDER);
}

/// @function dev_overlay_update()
/// @description Every Step: F3 toggle, 4 Hz string rebuild while visible, badge timer. ≈ 0 cost while hidden.
function dev_overlay_update() {
    var _D = global.__dev;
    if (!_D.overlay_ready) return;
    if (input_pressed("overlay")) dev_overlay_set(!_D.overlay_on);
    if (_D.badge_frames > 0) _D.badge_frames -= 1;
    if (!_D.overlay_on) return;
    dev_prof_begin("overlay");
    _D.timer -= 1;
    if (_D.timer <= 0) {
        _D.timer = DEV_OVERLAY_FRAMES;
        dev__overlay_build(_D);
    }
    dev_prof_end("overlay");
}

/// @function dev_overlay_add_section(name, fn)
/// @description Adds (or replaces) an overlay section: fn(lines, cols) pushes text lines and their colours. Called at
///              the 4 Hz rebuild only (may allocate). Systems register from their own init (Step 05: "asset").
function dev_overlay_add_section(_name, _fn) {
    if (!variable_global_exists("__dev")) return;
    var _secs = global.__dev.sections;
    for (var _i = array_length(_secs) - 1; _i >= 0; _i--) if (_secs[_i].name == _name) array_delete(_secs, _i, 1);
    array_push(_secs, { name: _name, fn: _fn });
}

/// @function dev_overlay_set(on)
/// @description Shows or hides the overlay (prints nothing; the console command reports).
function dev_overlay_set(_on) {
    var _D = global.__dev;
    if (!_D.overlay_ready) return;
    _D.overlay_on = _on;
    _D.timer = 0;
}

/// @function dev_overlay_visible()
/// @returns {Bool}
function dev_overlay_visible() {
    return global.__dev.overlay_on;
}

/// @function dev_overlay_badge(text, colour, frames)
/// @description Sets the selftest badge (top-right). frames < 0 = stays until replaced.
function dev_overlay_badge(_text, _col, _frames) {
    var _D = global.__dev;
    _D.badge_text = _text;
    _D.badge_col = _col;
    _D.badge_frames = (_frames < 0) ? 1000000000 : _frames;
}

/// Builds the overlay text (4 Hz). Allocates strings: debug only, never per frame.
function dev__overlay_build(_D) {
    var _L = [];
    var _C = [];
    var _st = dev_frame_stats();
    array_push(_L, "FPS " + string(fps) + " (real " + string(floor(fps_real)) + ")  avg " + string_format(_st.fps_avg, 1, 1)
        + "  1% low " + string_format(_st.low1_fps, 1, 1));
    array_push(_C, c_white);
    array_push(_L, "frame " + string_format(_st.ms_avg, 1, 2) + " ms avg / " + string_format(_st.ms_max, 1, 2)
        + " max | cpu " + string_format(_st.cpu_avg, 1, 2) + " / " + string_format(_st.cpu_max, 1, 2) + " ms");
    array_push(_C, c_white);

    sim_dev__overlay_lines(_L, _C);                         // Step 45: near the top so it is never cut off

    array_push(_L, "-- ms avg / max (120 f)");
    array_push(_C, c_ltgray);
    for (var _s = 0; _s < _D.p_count; _s++) {
        var _nm = _D.p_names[_s];
        var _avg = (_D.hist_n > 0) ? _D.p_sum[_s] / _D.hist_n / 1000 : 0;
        var _mx = 0;
        var _base = _s * DEV_PROF_WINDOW;
        for (var _i = 0; _i < DEV_PROF_WINDOW; _i++) _mx = max(_mx, _D.p_hist[_base + _i]);
        array_push(_L, string_format(_avg, 2, 3) + " / " + string_format(_mx / 1000, 2, 3) + "  " + _nm);
        array_push(_C, (_nm == "overlay" && _avg > 0.3) ? c_orange : c_white);
    }
    if (_D.unmatched > 0) {
        array_push(_L, "profiler: " + string(_D.unmatched) + " unmatched begin/end");
        array_push(_C, c_red);
    }

    array_push(_L, "-- alive/peak");
    array_push(_C, c_ltgray);
    var _row = "";
    var _leakish = false;
    for (var _k = 0; _k < DevRes.COUNT; _k++) {
        _row += _D.c_names[_k] + " " + string(_D.c_alive[_k]) + "/" + string(_D.c_peak[_k]) + "  ";
        if (_D.c_alive[_k] < 0) _leakish = true;
        if (_k == 4) {
            array_push(_L, _row);
            array_push(_C, _leakish ? c_red : c_white);
            _row = "";
        }
    }
    array_push(_L, _row);
    array_push(_C, _leakish ? c_red : c_white);
    var _np = array_length(_D.pools);
    for (var _p = 0; _p < _np; _p++) {
        var _pool = _D.pools[_p].pool;
        array_push(_L, "pool " + _D.pools[_p].name + ": in use " + string(_pool.in_use) + ", peak " + string(_pool.peak)
            + ", free " + string(util_pool_free_count(_pool)));
        array_push(_C, c_white);
    }

    var _ns = array_length(_D.sections);
    for (var _q = 0; _q < _ns; _q++) _D.sections[_q].fn(_L, _C);

    var _m = dev_mem_estimate();
    array_push(_L, "mem est " + string_format(_m.total / 1048576, 1, 2) + " MB (buf " + string(_m.buffers div 1024)
        + " KB, surf " + string(_m.surfaces div 1024) + " KB, spr " + string(_m.sprites div 1024) + " KB) | gc objects "
        + (_m.gc_objects >= 0 ? string(_m.gc_objects) : "n/a"));
    array_push(_C, c_white);
    var _tc = actor_tier_counts();                          // Step 45: `sim` section below has the agents and times
    array_push(_L, "tiers A/N/F " + string(_tc[0]) + "/" + string(_tc[1]) + "/" + string(_tc[2]));
    array_push(_C, c_ltgray);
    array_push(_L, "log warn " + string(log_count(LogLevel.WARN)) + ", error " + string(log_count(LogLevel.ERROR))
        + " | asserts " + string(assert_failure_count()));
    array_push(_C, (log_count(LogLevel.ERROR) > 0 || assert_failure_count() > 0) ? c_orange : c_white);
    var _sr = selftest_last();
    if (_sr != undefined) {
        array_push(_L, "selftest: " + string(_sr.passed) + " pass, " + string(_sr.failed) + " fail"
            + (_sr.failed > 0 ? (" :: " + util_str_join(_sr.failed_names, ", ")) : ""));
        array_push(_C, _sr.failed > 0 ? c_red : c_lime);
    }

    // measure width once per rebuild
    var _font = draw_get_font();
    draw_set_font(-1);
    var _w = 0;
    for (var _j = 0; _j < array_length(_L); _j++) _w = max(_w, string_width(_L[_j]));
    draw_set_font(_font);
    _D.lines = _L;
    _D.cols = _C;
    _D.box_w = _w;
}

/// @function dev_overlay_draw()
/// @description GUI callback: the overlay (top-left) and the selftest badge (top-right).
function dev_overlay_draw() {
    var _D = global.__dev;
    var _on = _D.overlay_on;
    var _badge = (_D.badge_frames > 0 && _D.badge_text != "");
    if (!_on && !_badge) return;
    dev_prof_begin("overlay");
    var _font = draw_get_font();
    var _col = draw_get_colour();
    var _alpha = draw_get_alpha();
    var _ha = draw_get_halign();
    var _va = draw_get_valign();
    draw_set_font(-1);
    draw_set_halign(fa_left);
    draw_set_valign(fa_top);
    if (_on) {
        var _n = array_length(_D.lines);
        var _lh = 14;
        draw_set_colour(c_black);
        draw_set_alpha(0.7);
        draw_rectangle(2, 2, 10 + _D.box_w, 6 + _n * _lh, false);
        draw_set_alpha(1);
        for (var _i = 0; _i < _n; _i++) {
            draw_set_colour(_D.cols[_i]);
            draw_text(6, 4 + _i * _lh, _D.lines[_i]);
        }
    }
    if (_badge) {
        var _bw = string_width(_D.badge_text);
        var _x1 = render_gui_w() - 4;
        draw_set_colour(_D.badge_col);
        draw_set_alpha(0.85);
        draw_rectangle(_x1 - _bw - 8, 4, _x1, 22, false);
        draw_set_alpha(1);
        draw_set_colour(c_black);
        draw_text(_x1 - _bw - 4, 6, _D.badge_text);
    }
    draw_set_font(_font);
    draw_set_colour(_col);
    draw_set_alpha(_alpha);
    draw_set_halign(_ha);
    draw_set_valign(_va);
    dev_prof_end("overlay");
}
