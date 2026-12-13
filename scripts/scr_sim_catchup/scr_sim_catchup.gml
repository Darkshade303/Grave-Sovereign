// scr_sim_catchup (IDE folder Sim) — Step 45 part B: system hooks, catch-up (the only way time is skipped), the fast
// speeds, the frozen world and `simrun`'s engine. Docs: docs/systems/sim.md.

#macro SIM_CATCHUP_OWNER "sim_catchup"
#macro SIM_HOOK_MS       0.5          // per frame in normal play

/// @function sim_catchup_init()
/// @description Called by sim_init.
function sim_catchup_init() {
    global.__simcu = {
        hooks: [], pending: [], head: 0, metrics: [], metric_names: [],
        active: false, reason: "", minutes: 0, start: 0, clock_only: false, ctx: false,
        rate: 1, rate_acc: 0, hold: false, run: undefined, after_load: undefined, loaded: false,
        step_min: max(1, floor(data_bal("sim.catchup.step_min", 10))), ms: data_bal("sim.catchup.ms_per_frame", 12),
        text: "", text_run: undefined,
        ev_start: { minutes: 0, reason: "" }, ev_done: { minutes: 0, hash: "" }
    };
    render_register(RenderPass.GUI, SIM_CATCHUP_OWNER, sim_catchup__draw, 900);
    save_add_blocker(SIM_OWNER, sim_catchup__save_blocker);
}

/// @function sim_catchup_shutdown()
function sim_catchup_shutdown() {
    if (!variable_global_exists("__simcu") || global.__simcu == undefined) return;
    render_unregister_owner(SIM_CATCHUP_OWNER);
    global.__simcu = undefined;
}

function sim_catchup__save_blocker() {
    return (global.__simcu != undefined && global.__simcu.active) ? "time is passing" : "";
}

// =====================================================================================
// System hooks (order bands in docs/systems/sim.md) and metric providers
// =====================================================================================

/// @function sim_hook_register(name, period, order, fn)
/// @description period "coarse" (every 10 game minutes), "hour" or "day". fn(now_min, state) returns false to be
///              called again with the same state (time slicing); anything else means done. Same name replaces.
function sim_hook_register(_name, _period, _order, _fn) {
    var _C = global.__simcu;
    sim_hook_unregister(_name);
    array_push(_C.hooks, { name: _name, period: _period, order: _order, fn: _fn });
    array_sort(_C.hooks, function(_a, _b) {
        if (_a.order != _b.order) return sign(_a.order - _b.order);
        if (_a.name == _b.name) return 0;
        var _pair = [_a.name, _b.name];             // strings cannot be compared with < in GML
        array_sort(_pair, true);
        return (_pair[0] == _a.name) ? -1 : 1;
    });
}

/// @function sim_hook_unregister(name)
function sim_hook_unregister(_name) {
    if (!variable_global_exists("__simcu") || global.__simcu == undefined) return;   // the Sim is already shut down
    var _H = global.__simcu.hooks;
    for (var _i = array_length(_H) - 1; _i >= 0; _i--) if (_H[_i].name == _name) array_delete(_H, _i, 1);
}

/// Queues the hooks of an absolute boundary (minute `now`, a multiple of the coarse step).
function sim__hooks_queue(_now) {
    var _C = global.__simcu;
    for (var _i = 0; _i < array_length(_C.hooks); _i++) {
        var _h = _C.hooks[_i];
        if (_h.period == "hour" && (_now mod 60) != 0) continue;
        if (_h.period == "day" && (_now mod CLOCK_DAY) != 0) continue;
        array_push(_C.pending, { fn: _h.fn, now: _now, state: {} });
    }
}

/// Runs queued hooks in order until done or the budget (microseconds, -1 = all) is used.
function sim__hooks_run(_budget_us) {
    var _C = global.__simcu;
    var _t0 = get_timer();
    while (_C.head < array_length(_C.pending)) {
        var _p = _C.pending[_C.head];
        if (_p.fn(_p.now, _p.state) != false) _C.head += 1;
        if (_budget_us >= 0 && get_timer() - _t0 >= _budget_us) break;
    }
    if (_C.head >= array_length(_C.pending)) { array_resize(_C.pending, 0); _C.head = 0; }
}

/// Normal play: fires every boundary the clock has passed.
function sim__boundaries(_S) {
    var _C = global.__simcu;
    var _now = clock_total();
    if (_now < _S.hook_min) _S.hook_min = _now;                   // the clock was set back (tests)
    // A jump of more than 3 game days that did not go through sim_catch_up (the new-game start date, `time set`) would run
    // thousands of unbudgeted boundaries in one frame and look like a freeze: re-anchor instead. Real time skips use catch-up.
    if (_now - _S.hook_min > 4320) {
        log_warn("sim", "clock jumped " + string(_now - _S.hook_min) + " min outside catch-up: hooks re-anchored, nothing replayed");
        _S.hook_min = _now;
        // the Far wheel steps one minute at a time: rebuild it at the new time so nobody is replayed for the jump
        _S.wheel = sim_wheel_create(_now);
        _S.last_min = _now;
        for (var _i = 0; _i < array_length(_S.list); _i++) {
            var _g = _S.list[_i];
            _g.qslot = -1;
            if (!_g.removed && !_g.body) sim__far_schedule(_S, _g, _now);
        }
    }
    while (_S.hook_min < _now) {
        var _next = (_S.hook_min div _C.step_min + 1) * _C.step_min;
        if (_next > _now) { _S.hook_min = _now; break; }
        _S.hook_min = _next;
        if (array_length(_C.hooks) > 0) {
            sim__far_drain(_S, _next);                           // actions due before a boundary come first
            sim__hooks_queue(_next);
        }
    }
    sim__hooks_run(SIM_HOOK_MS * 1000);
}

/// @function sim_metric_register(name, fn)
/// @description fn() -> number, sampled by `simrun` once per game day (CSV) and at the end (summary).
function sim_metric_register(_name, _fn) {
    var _C = global.__simcu;
    var _ix = array_get_index(_C.metric_names, _name);
    if (_ix >= 0) { _C.metrics[_ix] = _fn; return; }
    array_push(_C.metric_names, _name);
    array_push(_C.metrics, _fn);
}

// =====================================================================================
// One slice: due actions, then the clock, then hooks
// =====================================================================================

/// Advances a running manual clock warp by one slice ending on the next coarse boundary at the latest.
function sim__slice(_S, _clock_only) {
    var _C = global.__simcu;
    var _now = clock_total();
    var _end = min((_now div _C.step_min + 1) * _C.step_min, clock_warp_stats().target, (_now div 60 + 1) * 60);
    if (!_clock_only) {
        sim__hooks_run(-1);
        sim__far_drain(_S, _end);
    }
    var _done = clock_warp_slice(_end - _now);
    if (!_clock_only) {
        if ((_end mod _C.step_min) == 0) { sim__hooks_queue(_end); sim__hooks_run(-1); }
        spawn_fast_forward(_done / max(0.0001, clock_scale_default()));
    }
    _S.hook_min = clock_total();
    _S.last_min = clock_total();
}

/// Everyone without a pin loses their body (catch-up and the fast speeds run on records).
function sim__abstract_all(_S) {
    for (var _i = array_length(_S.bodies) - 1; _i >= 0; _i--) {
        var _g = _S.bodies[_i];
        var _a = actor_get(_g.aid);
        if (_a != undefined && (_a.pins != 0 || _a.map_id == ACTOR_SELFTEST_MAP)) continue;
        sim__dematerialise(_S, _g);
    }
    array_resize(_S.mat_q, 0);
    array_resize(_S.demat_q, 0);
    _S.mat_head = 0;
    _S.demat_head = 0;
}

// =====================================================================================
// Catch-up
// =====================================================================================

/// @function sim_catch_up(minutes, reason)
/// @description Passes `minutes` of game time for the whole world over the next frames (progress box, input locked, no
///              saving). The only way to skip time. reason: "rest", "craft", "travel", "march", "dev", "simrun".
///              While the prologue runs only the clock moves.
/// @returns {Bool} False if time is already passing or minutes < 1
function sim_catch_up(_minutes, _reason) {
    var _C = global.__simcu;
    var _S = global.__sim;
    if (_C.active || !(_minutes >= 1) || !clock_warp_begin(floor(_minutes), false)) return false;
    _C.active = true;
    _C.reason = _reason;
    _C.minutes = floor(_minutes);
    _C.start = clock_total();
    _C.clock_only = story_prologue_active();
    _C.text = "";
    if (!_C.clock_only) sim__abstract_all(_S);
    if (!_C.ctx) { input_ctx_push(InputCtx.CUTSCENE, SIM_CATCHUP_OWNER); _C.ctx = true; }
    _C.ev_start.minutes = _C.minutes;
    _C.ev_start.reason = _reason;
    evt_emit("sim_catchup_started", _C.ev_start);
    return true;
}

/// @function sim_catch_up_now(minutes, reason)
/// @description The same catch-up finished before returning (cutscene skip, selftests).
/// @returns {Bool}
function sim_catch_up_now(_minutes, _reason) {
    if (!sim_catch_up(_minutes, _reason)) return false;
    sim__catchup_step(-1);
    return true;
}

/// @function sim_catch_up_active()
/// @returns {Bool}
function sim_catch_up_active() { return global.__simcu != undefined && global.__simcu.active; }

/// @function sim_catch_up_cancel()
/// @description Stops where it is: the minutes already passed stand.
function sim_catch_up_cancel() {
    if (!sim_catch_up_active()) return;
    clock_warp_cancel();
    sim__catchup_finish();
}

function sim__catchup_step(_budget_us) {
    var _C = global.__simcu;
    var _S = global.__sim;
    var _t0 = get_timer();
    while (clock_warp_active()) {
        var _s0 = get_timer();
        sim__slice(_S, _C.clock_only);
        if (_C.run != undefined) sim__run_sample(_C.run, (get_timer() - _s0) / 1000);
        if (_budget_us >= 0 && get_timer() - _t0 >= _budget_us) break;
    }
    if (!clock_warp_active()) sim__catchup_finish();
}

function sim__catchup_finish() {
    var _C = global.__simcu;
    var _S = global.__sim;
    if (!_C.active) return;
    _C.active = false;
    var _passed = clock_total() - _C.start;
    if (_C.clock_only) {
        // agents start from here: nothing is replayed
        _S.last_min = clock_total();
        _S.hook_min = clock_total();
        sim__rebase(_S, clock_total());
    }
    if (_C.ctx) { input_ctx_remove(SIM_CATCHUP_OWNER); _C.ctx = false; }
    _S.force = true;
    _C.ev_done.minutes = _passed;
    _C.ev_done.hash = md5_string_utf8(json_stringify(sim__save()));
    evt_emit("sim_catchup_finished", _C.ev_done);
    if (_C.run != undefined) sim__run_finish();
}

// =====================================================================================
// Frame: catch-up, fast speeds, the frozen world, `simload`
// =====================================================================================

/// @function sim_catchup_update(paused)
/// @description obj_game Step, every state. Does nothing in normal play.
function sim_catchup_update(_paused) {
    var _C = global.__simcu;
    var _S = global.__sim;
    if (_C == undefined || _S == undefined) return;
    if (_C.after_load != undefined) sim__after_load(_C);
    if (_C.active) {
        if (_paused && _C.reason != "dev" && _C.reason != "simrun") return;
        dev_prof_begin("sim.catchup");
        sim__catchup_step(((_C.reason == "simrun") ? 200 : _C.ms) * 1000);
        dev_prof_end("sim.catchup");
        return;
    }
    if (_C.rate > 1 && !_paused) {
        _C.rate_acc += DT * clock_scale_default() * _C.rate;
        var _n = floor(_C.rate_acc);
        if (_n >= 1 && clock_warp_begin(_n, false)) {
            _C.rate_acc -= _n;
            while (clock_warp_active()) sim__slice(_S, story_prologue_active());
        }
    }
}

/// @function sim_world_frozen()
/// @returns {Bool} The hero and every body stand still (time is passing, a fast speed or a hold)
function sim_world_frozen() {
    var _C = global.__simcu;
    return _C != undefined && (_C.active || _C.rate > 1 || _C.hold);
}

/// @function sim_speed_set(speed)
/// @description 1, 10 or 100. 1 also releases the hold left by `simrun`.
function sim_speed_set(_speed) {
    var _C = global.__simcu;
    var _v = (_speed >= 100) ? 100 : ((_speed >= 10) ? 10 : 1);
    if (_v > 1 && _C.rate == 1) {
        sim__abstract_all(global.__sim);
        clock_pause("sim_speed");
        if (!_C.hold) input_ctx_push(InputCtx.CUTSCENE, "sim_speed");
    } else if (_v == 1 && _C.rate > 1) {
        clock_resume("sim_speed");
        if (!_C.hold) input_ctx_remove("sim_speed");
        global.__sim.force = true;
    }
    _C.rate = _v;
    _C.rate_acc = 0;
    if (_v == 1) { _C.after_load = undefined; sim_hold_set(false); }
}

/// @function sim_hold_set(on)
/// @description Freezes the world and the clock (so `save` and `simhash` see the state a run left behind).
function sim_hold_set(_on) {
    var _C = global.__simcu;
    if (_on == _C.hold) return;
    _C.hold = _on;
    if (_on) { clock_pause("sim_hold"); if (_C.rate == 1) input_ctx_push(InputCtx.CUTSCENE, "sim_speed"); }
    else { clock_resume("sim_hold"); if (_C.rate == 1) input_ctx_remove("sim_speed"); global.__sim.force = true; }
}

/// `simload`: starts the run on the first frame after the load, before anything has moved.
function sim__after_load(_C) {
    if (!_C.loaded || save_load_pending() || !world_maps_active() || world_maps_busy()) return;
    var _r = _C.after_load;
    _C.after_load = undefined;
    npc_presence_register_all();
    sim_run_start(_r.days, _r.seed, _r.csv);
}

// =====================================================================================
// simrun
// =====================================================================================

/// @function sim_run_start(days, seed, csv)
/// @description Passes whole days on records only and prints a summary; the world stays frozen afterwards
///              (`simspeed 1` releases it). seed < 0 = the world seed.
/// @returns {String} "" or why not
function sim_run_start(_days, _seed, _csv) {
    var _C = global.__simcu;
    var _S = global.__sim;
    if (!world_loaded()) return "load the world first";
    if (story_prologue_active()) return "not during the prologue";
    if (_C.active) return "time is already passing";
    if (_days < 1 || _days > 1000) return "days must be 1..1000";
    npc_presence_register_all();
    sim_speed_set(1);
    sim_hold_set(true);
    _S.seed_override = _seed;
    if (_seed >= 0) rng_stream_seed(global.rng.sim, _seed);
    var _counts = util_struct_copy(global.__simact.counts);
    _C.run = { days: _days, seed: sim_seed(), csv: _csv, rows: [], wall: get_timer(), ms: [], far0: _S.far_total,
        counts0: _counts, fights0: _S.fights, dead0: _S.casualties, day: clock_day_index() };
    if (!sim_catch_up(_days * CLOCK_DAY, "simrun")) { _C.run = undefined; _S.seed_override = -1; return "the clock did not start"; }
    return "";
}

/// @function sim_run_after_load(slot, days, seed, csv)
/// @description `simload`: load a slot and run from exactly the saved state.
function sim_run_after_load(_slot, _days, _seed, _csv) {
    var _C = global.__simcu;
    sim_speed_set(1);
    sim_hold_set(true);
    _C.loaded = false;
    _C.after_load = { days: _days, seed: _seed, csv: _csv };
    save_load_request(_slot);
}

function sim__run_sample(_R, _ms) {
    array_push(_R.ms, _ms);
    if (clock_day_index() == _R.day) return;
    _R.day = clock_day_index();
    var _C = global.__simcu;
    var _row = [_R.day];
    for (var _i = 0; _i < array_length(_C.metrics); _i++) array_push(_row, _C.metrics[_i]());
    array_push(_R.rows, _row);
}

function sim__run_finish() {
    var _C = global.__simcu;
    var _S = global.__sim;
    var _R = _C.run;
    _C.run = undefined;
    var _n = array_length(_R.ms), _sum = 0, _max = 0;
    for (var _i = 0; _i < _n; _i++) { _sum += _R.ms[_i]; _max = max(_max, _R.ms[_i]); }
    var _p95 = sim_percentile(_R.ms, _n, 0.95, []);
    var _bodies = array_length(_S.bodies);
    var _lines = [
        "simrun: seed " + string(_R.seed) + ", " + string(_R.days) + " days, " + string_format((get_timer() - _R.wall) / 1000000, 1, 1)
            + " s, now " + clock_string(),
        "agents " + string(sim_agent_count()) + " (bodies " + string(_bodies) + ", far " + string(sim_agent_count() - _bodies)
            + "), processed " + string(_S.far_total - _R.far0),
        "slice ms avg " + string_format(_sum / max(1, _n), 1, 2) + ", p95 " + string_format(_p95, 1, 2) + ", max " + string_format(_max, 1, 2)
    ];
    var _acts = "actions:";
    var _names = global.__simact.kind_names;
    for (var _k = 0; _k < array_length(_names); _k++)
        _acts += " " + _names[_k] + " " + string((global.__simact.counts[$ _names[_k]] ?? 0) - (_R.counts0[$ _names[_k]] ?? 0));
    array_push(_lines, _acts);
    array_push(_lines, "fights " + string(_S.fights - _R.fights0) + ", casualties " + string(_S.casualties - _R.dead0));
    for (var _m = 0; _m < array_length(_C.metrics); _m++) array_push(_lines, _C.metric_names[_m] + " " + string(_C.metrics[_m]()));
    _S.seed_override = -1;
    array_push(_lines, "state hash " + string(save_state_hash()));
    for (var _l = 0; _l < array_length(_lines); _l++) { con_print(_lines[_l]); log_info("sim", _lines[_l]); }
    if (_R.csv) sim__run_csv(_R);
    con_ok("simrun done; the world is frozen (save / simhash now, `simspeed 1` to play on)");
}

function sim__run_csv(_R) {
    var _C = global.__simcu;
    var _path = game_save_id + "logs/simrun_" + string(_R.seed) + "_" + string(_R.days) + "d.csv";
    try {
        var _f = file_text_open_write(_path);
        var _head = "day";
        for (var _i = 0; _i < array_length(_C.metric_names); _i++) _head += "," + _C.metric_names[_i];
        file_text_write_string(_f, _head);
        file_text_writeln(_f);
        for (var _r = 0; _r < array_length(_R.rows); _r++) {
            var _line = "";
            for (var _c = 0; _c < array_length(_R.rows[_r]); _c++) _line += ((_c > 0) ? "," : "") + string(_R.rows[_r][_c]);
            file_text_write_string(_f, _line);
            file_text_writeln(_f);
        }
        file_text_close(_f);
        con_print("csv: " + _path);
    } catch (_ex) {
        log_error("sim", "simrun csv " + _path + ": " + log_exception_text(_ex));
    }
}

// =====================================================================================
// Progress box
// =====================================================================================

function sim_catchup__draw() {
    var _C = global.__simcu;
    if (_C == undefined || !_C.active || world_shrine_busy()) return;      // a shrine Rest draws its own overlay
    var _done = clock_total() - _C.start;
    var _text = "Time passes: " + string_format(_done / CLOCK_DAY, 1, 1) + " of " + string_format(_C.minutes / CLOCK_DAY, 1, 1) + " days";
    if (_text != _C.text) { _C.text = _text; _C.text_run = ui_text_build(_text, FontSize.BODY, 0); }
    var _gw = render_gui_w(), _w = max(220, _C.text_run.w + 24);
    var _x = (_gw - _w) div 2, _y = 40;
    render_rect(_x, _y, _w, 48, c_black, 0.85);
    ui_text_draw_run(_C.text_run, _x + (_w - _C.text_run.w) div 2, _y + 8, c_white);
    ui_bar_draw(_x + 12, _y + 30, _w - 24, clock_warp_progress(), "xp", false, 1);
}
