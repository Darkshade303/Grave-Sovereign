// scr_cut_exec (IDE folder Story) — Step 37: the executor (prefix cut_). One locking run plus up to four ambient runs,
// each a CutsceneRun advanced once per sim Step: no threads, no GML execution from data.
//   start -> tick (frames) -> wait -> skip / abort / end -> ONE restore path (cut__finish).
// Save module `cutscene` (checkpoint resume), the save veto, the hero-death intercept and the map-change abort.
// Events: cutscene_started {id}, cutscene_checkpoint {id, cp}, cutscene_ended {id, skipped, aborted},
// cutscene_retry {id} (back at the checkpoint after the hero fell).
// Docs: docs/systems/cutscenes.md.

#macro CUT_OWNER        "cutscene"
#macro CUT_AMBIENT_MAX  4
#macro CUT_STEPS_MAX    64        // instant commands per track per tick
#macro CUT_SKIP_MAX     10000     // commands one skip may run
#macro CUT_TIMEOUT_S    120       // a blocking command that never ends is forced to its end state
#macro CUT_FRAMES_MAX   16
#macro CUT_HOLD_S       0.6       // hold the skip action this long: skip without asking
#macro CUT_CONFIRM_S    20        // a shorter press on a scene longer than this asks first
#macro CUT_DEATH_OUT_S  0.8
#macro CUT_DEATH_HP     0.6

/// @function cut_init()
/// @description Boot, after story_init, story_expr_init, world_markers_init, save_init, actor_death_init, hud_init.
function cut_init() {
    global.__cut = {
        ops: {}, scripts: {}, runs: [], pending: undefined, queued: undefined,
        quests: [], quest_fn: undefined,
        ctx: false, travel_lock: false, hud: false,
        skip_hold: 0, skip_down: false,
        paused: false, step_once: false,                  // cutdebug
        us: 0, us_max: 0
    };
    cut_ops_register();
    cut_view_init();
    cut_scripts_load();
    save_register("cutscene", 1, cut__save_module, cut__load_module, undefined, 400, ["actors", "maps", "inv", "flags"]);
    save_add_blocker(CUT_OWNER, cut__save_blocker);
    actor_death_add_intercept(CUT_OWNER, cut__death_intercept);
    evt_on("map_leaving", CUT_OWNER, cut__on_map_leaving);
    evt_on("actor_died", CUT_OWNER, cut__on_actor_died);
    evt_on("save_new_game_started", CUT_OWNER, cut__on_new_game);
    evt_on("save_failed", CUT_OWNER, cut__on_save_failed);
}

/// @function cut_shutdown()
function cut_shutdown() {
    if (!variable_global_exists("__cut") || global.__cut == undefined) return;
    evt_off_owner(CUT_OWNER);
    cut_view_shutdown();
    global.__cut = undefined;
}

// =====================================================================================
// Public API
// =====================================================================================

/// @function cut_play(script_id, [opts])
/// @description Starts a script. opts: {args {}, headless, auto_choice, map_id}.
/// @returns {Struct|Undefined} The CutsceneRun, or undefined (reason logged)
function cut_play(_id, _opts = undefined) {
    var _C = global.__cut;
    var _S = cut_script(_id);
    if (_S == undefined) { log_warn("cut", "play: unknown script '" + string(_id) + "'"); return undefined; }
    var _headless = data_get(_opts, "headless", false);
    var _hero = undefined;
    if (!_headless) {
        _hero = actor_player_hero();
        if (_hero == undefined || !_hero.alive || !world_maps_active()) { log_warn("cut", "play " + _id + ": no living hero in a world"); return undefined; }
        var _no = cut__can_start(_C.runs, _S.lock_player);
        if (_no != "") { log_warn("cut", "play " + _id + ": " + _no); return undefined; }
    }
    var _R = cut__run_create(_S, _headless, data_get(_opts, "map_id", _headless ? ACTOR_SELFTEST_MAP : _hero.map_id));
    _R.auto_choice = data_get(_opts, "auto_choice", -1);
    var _args = data_get(_opts, "args", undefined);
    if (is_struct(_args)) _R.vars = util_struct_copy(_args);
    _R.main = cut__track_create(_S.tracks.main, _R.vars, _S);
    array_push(_C.runs, _R);
    if (_R.locking && !_headless) cut__lock_begin(_R);
    // the cast
    var _p = { px: 0, py: 0 };
    for (var _c = 0; _c < array_length(_S.cast); _c++) {
        var _m = _S.cast[_c];
        if (_m.bind != "") {
            var _a = cut_actor(_R, _m.bind);
            if (_a == undefined) { cut__missing(_R, { label: "cast." + _m.slot, on_missing: _S.on_missing }, "actor '" + _m.bind + "'"); continue; }
            cut__cast_add(_R, _m.slot, _a.aid, _a.def_id, false, true, false);
            cut__take(_R, _a);
            if (_m.at != "" && cut_pos(_R, _m.at, _p)) actor_set_pos(_a, _p.px, _p.py);
        } else if (cut_pos(_R, _m.at, _p)) {
            var _facing = (_m.facing != "") ? _m.facing : cut__marker_facing(_R, _m.at);
            if (cut__spawn(_R, _m.slot, _m.def, _p.px, _p.py, _facing, _m.keep, false) == undefined)
                cut__missing(_R, { label: "cast." + _m.slot, on_missing: _S.on_missing }, "actor def '" + _m.def + "'");
        } else cut__missing(_R, { label: "cast." + _m.slot, on_missing: _S.on_missing }, "position '" + _m.at + "'");
    }
    _R.snap = cut__snapshot(_R, "", 0);
    var _e = evt_scratch();
    _e[$ "id"] = _id;
    evt_emit("cutscene_started", _e);
    log_info("cut", "start " + _id + (_R.locking ? "" : " (ambient)"));
    return _R;
}

/// @function cut__can_start(runs, locking)
/// @returns {String} "" or why: one locking run at a time, at most CUT_AMBIENT_MAX ambient ones
function cut__can_start(_runs, _locking) {
    var _ambient = 0;
    for (var _i = 0; _i < array_length(_runs); _i++) {
        var _o = _runs[_i];
        if (_o.headless) continue;
        if (_locking && _o.locking) return "'" + _o.name + "' is already playing";
        if (!_o.locking) _ambient += 1;
    }
    if (!_locking && _ambient >= CUT_AMBIENT_MAX) return string(CUT_AMBIENT_MAX) + " ambient scripts already run";
    return "";
}

/// @function cut_play_near(script_id, marker_id)
/// @description Dev / quest helper: if the hero is more than 20 tiles from the marker, travel there first.
/// @returns {String} "" or why nothing will happen
function cut_play_near(_id, _marker) {
    var _h = actor_player_hero();
    if (_h == undefined || !world_maps_active()) return "no hero (PLAYING only)";
    if (cut_script(_id) == undefined) return "unknown script '" + _id + "' (it may have errors: see the log)";
    var _m = world_marker(_h.map_id, _marker);
    if (_m == undefined) return "map '" + _h.map_id + "' has no marker '" + _marker + "' (leave the interior first)";
    if (point_distance(_h.pos_x / TILE, _h.pos_y / TILE, _m.x, _m.y) <= 20) {
        return (cut_play(_id) == undefined) ? "refused (see the log)" : "";
    }
    var _why = world_teleport(_m.x, _m.y);
    if (_why != "") return _why;
    global.__cut.queued = { name: _id, x: _m.x, y: _m.y, wait: 0 };
    return "";
}

/// @function cut_active()
/// @returns {Struct|Undefined} The locking run
function cut_active() {
    var _l = global.__cut.runs;
    for (var _i = 0; _i < array_length(_l); _i++) if (_l[_i].locking && !_l[_i].headless) return _l[_i];
    return undefined;
}

/// @function cut_resuming()
/// @returns {Bool} A loaded or travel-queued scene is about to start
function cut_resuming() { return global.__cut.pending != undefined || global.__cut.queued != undefined; }

/// @function cut_runs()
/// @returns {Array} Every run (read only)
function cut_runs() { return global.__cut.runs; }

/// @function cut_hero_locked()
/// @returns {Bool} The scene drives the hero now (the player controller stands back)
function cut_hero_locked() {
    if (!variable_global_exists("__cut") || global.__cut == undefined) return false;
    var _R = cut_active();
    return _R != undefined && !_R.interactive;
}

/// @function cut_hero_unkillable()
/// @returns {Bool} on_hero_death "ignore": damage leaves the hero at 1 hp
function cut_hero_unkillable() {
    if (!variable_global_exists("__cut") || global.__cut == undefined) return false;
    var _R = cut_active();
    return _R != undefined && _R.script.on_hero_death == "ignore";
}

/// @function cut_skip([run])
/// @description Fast-forwards to the end (or to an interactive wait that may not be skipped).
/// @returns {Bool}
function cut_skip(_R = undefined) {
    if (_R == undefined) _R = cut_active();
    if (_R == undefined || !_R.alive || _R.death != undefined) return false;
    if (!_R.script.skippable) { log_info("cut", _R.name + " cannot be skipped"); return false; }
    _R.budget = CUT_SKIP_MAX;
    _R.skipping = true;
    for (var _i = 0; _i < array_length(_R.bg); _i++) { var _b = _R.bg[_i]; _b.c.spec.skip(_R, _b.trk, _b.c, _b.st); }
    array_resize(_R.bg, 0);
    var _done = cut__drain(_R, _R.main);
    _R.skipping = false;
    if (_done || _R.finished) cut__finish(_R, true, false);
    else if (!_R.headless) { cut_view_say_close(-1); cut_view_fade(0, 0); log_info("cut", _R.name + ": skip stopped at a part you must play"); }
    return true;
}

/// @function cut_abort([run], [reason])
/// @description Ends the run now; nothing further is applied. The same restore path as a normal end.
function cut_abort(_R = undefined, _reason = "abort") {
    if (_R == undefined) _R = cut_active();
    if (_R == undefined || !_R.alive) return;
    log_info("cut", "abort " + _R.name + ": " + _reason);
    cut__finish(_R, false, true);
}

/// @function cut_hot_reload()
/// @description Re-reads scripts and markers; a running script that changed restarts at its last checkpoint.
/// @returns {Struct} cut_scripts_load result
function cut_hot_reload() {
    world_markers_load();
    var _res = cut_scripts_load();
    var _l = global.__cut.runs;
    for (var _i = 0; _i < array_length(_l); _i++) {
        var _R = _l[_i];
        if (_R.headless || !array_contains(_res.changed, _R.name)) continue;
        var _S = cut_script(_R.name);
        var _index = (_R.snap.name == "") ? 0 : data_get(_S.checkpoints, _R.snap.name, -1);
        if (_index < 0) { log_warn("cut", _R.name + ": checkpoint '" + _R.snap.name + "' is gone - restarting"); _index = 0; _R.snap.name = ""; }
        _R.script = _S;
        _R.snap.index = _index;
        cut__undo(_R);
        cut__rewind(_R);
        log_info("cut", _R.name + " changed: restarted at " + ((_R.snap.name == "") ? "the beginning" : "checkpoint " + _R.snap.name));
    }
    return _res;
}

/// @function cut_quest_request(quest_id)
/// @description start_quest: handled at once if Step 39 registered a handler, else queued.
function cut_quest_request(_quest) {
    var _C = global.__cut;
    var _p = evt_scratch();
    _p.quest = _quest;
    evt_emit("cut_quest_requested", _p);
    if (is_callable(_C.quest_fn)) _C.quest_fn(_quest);
    else if (!array_contains(_C.quests, _quest)) array_push(_C.quests, _quest);     // TODO(step-39)
}

/// @function cut_set_quest_handler(fn)
/// @description Step 39: fn(quest_id); queued requests are delivered now.
function cut_set_quest_handler(_fn) {
    var _C = global.__cut;
    _C.quest_fn = _fn;
    var _q = _C.quests;
    _C.quests = [];
    for (var _i = 0; _i < array_length(_q); _i++) _fn(_q[_i]);
}

// =====================================================================================
// Per Step
// =====================================================================================

/// @function cut_update(tick)
/// @description obj_game Step, before actor_update (walkers write velocities). tick = the sim runs this Step.
function cut_update(_tick) {
    var _C = global.__cut;
    if (_C == undefined) return;
    // quit to the menu in the middle of a scene: drop the runs (a load or new game resets everything anyway)
    if (array_length(_C.runs) > 0 && instance_exists(obj_game) && obj_game.state == GameState.MENU) {
        var _keep = _C.pending;
        cut__drop_all();
        _C.pending = _keep;
    }
    if (_C.pending != undefined || _C.queued != undefined) cut__start_waiting(_tick);
    var _n = array_length(_C.runs);
    if (_n == 0) {
        if (_C.ctx || _C.travel_lock || _C.hud) cut__sync();
        cut_view_update(_tick ? DT : 0);
        _C.us = 0;
        return;
    }
    var _t0 = get_timer();
    var _go = _tick && (!_C.paused || _C.step_once);
    if (_go) {
        _C.step_once = false;
        for (var _i = array_length(_C.runs) - 1; _i >= 0; _i--) {
            if (_i >= array_length(_C.runs)) continue;
            var _R = _C.runs[_i];
            if (_R.headless) continue;
            try { cut__tick_run(_R); }
            catch (_ex) {
                log_error("cut", _R.name + ": " + log_exception_text(_ex));
                cut__finish(_R, false, true);
            }
        }
        cut__skip_input();
    }
    cut__sync();
    cut_view_update(_tick ? DT : 0);
    _C.us = get_timer() - _t0;
    _C.us_max = max(_C.us_max, _C.us);
}

/// @function cut__tick_run(run)
/// @description One Step of one run (selftests call it directly for headless runs).
function cut__tick_run(_R) {
    if (!_R.alive) return;
    if (_R.death != undefined) { cut__death_step(_R); return; }
    if (_R.confirm != undefined) { if (_R.confirm.alive) return; _R.confirm = undefined; }
    for (var _i = array_length(_R.bg) - 1; _i >= 0; _i--) {
        var _b = _R.bg[_i];
        _b.st.t += DT;
        if (_b.c.spec.update(_R, _b.trk, _b.c, _b.st)) array_delete(_R.bg, _i, 1);
        else if (_b.st.t >= CUT_TIMEOUT_S) { _b.c.spec.skip(_R, _b.trk, _b.c, _b.st); array_delete(_R.bg, _i, 1); }
    }
    cut__track_tick(_R, _R.main);
    if (!_R.alive) return;
    _R.interactive = cut__find_interactive(_R.main) != undefined;
    if (_R.abort_why != "") cut_abort(_R, _R.abort_why);
    else if (_R.finished || (_R.main.done && array_length(_R.bg) == 0)) cut__finish(_R, false, false);
}

/// Runs a track until a command has to wait.
function cut__track_tick(_R, _trk) {
    var _steps = 0;
    while (!_R.finished && _R.abort_why == "") {
        var _c = _trk.cur;
        if (_c != undefined) {
            var _st = _trk.st;
            _st.t += DT;
            if (!_c.spec.update(_R, _trk, _c, _st)) {
                if (_c.spec.interactive || _c.op == "parallel" || _c.op == "choice" || _c.op == "say" || _st.t < CUT_TIMEOUT_S) return;
                log_warn("cut", _R.name + " " + _c.label + ": no end after " + string(CUT_TIMEOUT_S) + " s - forced");
                _c.spec.skip(_R, _trk, _c, _st);
            }
            _trk.cur = undefined;
            continue;
        }
        if (_steps >= CUT_STEPS_MAX) return;
        _c = cut__next(_trk);
        if (_c == undefined) { _trk.done = true; return; }
        _steps += 1;
        _R.executed += 1;
        var _s = { t: 0, begun: true, px: 0, py: 0 };
        if (_c.spec.mutates) _R.save_ok = false;
        if (_c.spec.start(_R, _trk, _c, _s)) continue;
        if (_c.wait || _c.spec.update == undefined) { _trk.cur = _c; _trk.st = _s; return; }
        array_push(_R.bg, { c: _c, st: _s, trk: _trk });
    }
}

/// @function cut__drain(run, track)
/// @description Skip mode: applies every remaining command's end state.
/// @returns {Bool} False when stopped at an interactive wait that may not be skipped (or a track inside holds one)
function cut__drain(_R, _trk) {
    while (!_R.finished) {
        _R.budget -= 1;
        if (_R.budget < 0) { log_error("cut", _R.name + ": skip ran " + string(CUT_SKIP_MAX) + " commands - stopped"); _R.finished = true; break; }
        var _c = _trk.cur;
        var _s = _trk.st;
        if (_c == undefined) {
            _c = cut__next(_trk);
            if (_c == undefined) { _trk.done = true; return true; }
            _R.executed += 1;
            _s = { t: 0, begun: false, px: 0, py: 0 };
            if (_c.spec.mutates) _R.save_ok = false;
        }
        // must_play: a skip in the real game stops here (headless checks run through)
        if (_c.spec.interactive && (!_c.a.skippable || (!_R.headless && _c.a[$ "must_play"] == true))) {
            if (!_s.begun) { _s.begun = true; if (_c.spec.start(_R, _trk, _c, _s)) { _trk.cur = undefined; continue; } }
            _trk.cur = _c;
            _trk.st = _s;
            return false;
        }
        if (_c.spec.skip(_R, _trk, _c, _s) == false) { _trk.cur = _c; _trk.st = _s; return false; }
        _trk.cur = undefined;
    }
    return true;
}

// =====================================================================================
// Runs, tracks, frames, cast
// =====================================================================================

function cut__run_create(_S, _headless, _map) {
    return {
        name: _S.name, script: _S, alive: true, headless: _headless, locking: _S.lock_player,
        map_id: _map, marker_map: _headless ? WMAPS_OVERWORLD : _map,
        main: undefined, bg: [], vars: {}, cast: {}, slots: [], held: [], hero_aid: -1,
        finished: false, abort_why: "", skipping: false, budget: CUT_SKIP_MAX, interactive: false, executed: 0, auto_choice: -1,
        letterbox: false, confirm: undefined, death: undefined, save_ok: false, snap: undefined, undo: [], final: []
    };
}

function cut__track_create(_list, _vars, _S) {
    return { frames: [{ list: _list, i: 0, vars: _vars, script: _S }], cur: undefined, st: undefined, done: false };
}

function cut__push(_trk, _list, _vars, _S = undefined) {
    if (array_length(_list) == 0) return;
    if (_S == undefined) _S = _trk.frames[array_length(_trk.frames) - 1].script;
    array_push(_trk.frames, { list: _list, i: 0, vars: _vars, script: _S });
}

/// The next command of a track, popping finished frames (the last frame stays for its variables).
function cut__next(_trk) {
    var _f = _trk.frames;
    while (true) {
        var _top = _f[array_length(_f) - 1];
        if (_top.i < array_length(_top.list)) { _top.i += 1; return _top.list[_top.i - 1]; }
        if (array_length(_f) == 1) return undefined;
        array_pop(_f);
    }
}

/// @function cut__vars(run, track)
/// @returns {Struct} The variables of the script the track is in
function cut__vars(_R, _trk) {
    return _trk.frames[array_length(_trk.frames) - 1].vars;
}

function cut__find_interactive(_trk) {
    var _c = _trk.cur;
    if (_c == undefined) return undefined;
    if (_c.spec.interactive) return _c;
    if (_c.op == "parallel") {
        var _k = _trk.st.kids;
        for (var _i = 0; _i < array_length(_k); _i++) {
            var _in = cut__find_interactive(_k[_i]);
            if (_in != undefined) return _in;
        }
    }
    return undefined;
}

/// @function cut_actor(run, ref)
/// @description "$hero", a cast slot, or "npc:<def id>" (first living one on the map; TODO(step-44): real NPC ids).
/// @returns {Struct|Undefined}
function cut_actor(_R, _ref) {
    var _a = undefined;
    if (_ref == "$hero") {
        if (!_R.headless) _a = actor_player_hero();
        else {
            if (_R.hero_aid < 0) {      // selftests: a stand-in hero
                var _h = actor_create("cut_actor_a", _R.map_id, 0, 0, { transient: true, no_nudge: true });
                if (_h == undefined) return undefined;
                _R.hero_aid = _h.aid;
            }
            _a = actor_get(_R.hero_aid);
        }
    } else if (util_str_starts(_ref, "npc:")) {
        var _def = string_delete(_ref, 1, 4);
        var _l = actor_list_map(_R.map_id);
        for (var _i = 0; _i < array_length(_l); _i++) if (_l[_i].def_id == _def && _l[_i].alive && !_l[_i].pending) { _a = _l[_i]; break; }
    } else {
        var _e = _R.cast[$ _ref];
        if (_e != undefined && _e.aid >= 0) _a = actor_get(_e.aid);
    }
    return (_a != undefined && _a.alive && !_a.pending) ? _a : undefined;
}

/// @function cut_pos(run, position, out)
/// @description "marker:<id>", "tile:x,y" or "actor:<ref>" -> out.px / out.py in world pixels.
/// @returns {Bool}
function cut_pos(_R, _pos, _out) {
    if (util_str_starts(_pos, "marker:")) {
        var _m = world_marker(_R.marker_map, string_delete(_pos, 1, 7));
        if (_m == undefined) return false;
        _out.px = _m.x * TILE + TILE / 2;
        _out.py = _m.y * TILE + TILE / 2;
        return true;
    }
    if (util_str_starts(_pos, "tile:")) {
        var _s = string_delete(_pos, 1, 5);
        var _k = string_pos(",", _s);
        if (_k <= 1) return false;
        try {
            _out.px = real(string_copy(_s, 1, _k - 1)) * TILE + TILE / 2;
            _out.py = real(string_delete(_s, 1, _k)) * TILE + TILE / 2;
        } catch (_ex) { return false; }
        return true;
    }
    if (util_str_starts(_pos, "actor:")) {
        var _a = cut_actor(_R, string_delete(_pos, 1, 6));
        if (_a == undefined) return false;
        _out.px = _a.pos_x;
        _out.py = _a.pos_y;
        return true;
    }
    return false;
}

function cut__marker_facing(_R, _pos) {
    if (!util_str_starts(_pos, "marker:")) return "";
    var _m = world_marker(_R.marker_map, string_delete(_pos, 1, 7));
    return (_m == undefined) ? "" : _m.facing;
}

/// @returns {Real} ActorFacing or -1
function cut__facing_from_name(_n) {
    for (var _f = 0; _f < 4; _f++) if (actor_facing_name(_f) == _n) return _f;
    return -1;
}

function cut__facing_to(_dx, _dy) {
    if (abs(_dx) > abs(_dy)) return (_dx > 0) ? ActorFacing.RIGHT : ActorFacing.LEFT;
    return (_dy > 0) ? ActorFacing.DOWN : ActorFacing.UP;
}

/// Missing actor / marker / def: an assert (logged, never a crash), then `on_missing`. Returns undefined for callers.
function cut__missing(_R, _c, _what) {
    var _msg = _R.script.rel + " :: " + _R.name + " :: " + _c.label + " :: missing " + _what;
    try { assert_true(false, _msg); } catch (_ex) { }
    if (_c.on_missing == "abort") _R.abort_why = "missing " + _what;
    return undefined;
}

function cut__cast_add(_R, _slot, _aid, _def, _spawned, _keep, _ai) {
    if (_R.cast[$ _slot] == undefined) array_push(_R.slots, _slot);
    _R.cast[$ _slot] = { aid: _aid, def: _def, spawned: _spawned, keep: _keep, ai: _ai };
}

/// Creates a cast actor (transient: the actors save module ignores it; the cutscene module restores it).
function cut__spawn(_R, _slot, _def, _px, _py, _facing, _keep, _ai) {
    var _old = _R.cast[$ _slot];
    if (_old != undefined && _old.spawned && _old.aid >= 0) { var _o = actor_get(_old.aid); if (_o != undefined) actor_destroy(_o); }
    var _opts = { transient: true, no_nudge: _R.headless || _R.skipping };
    var _f = cut__facing_from_name(_facing);
    if (_f >= 0) _opts.facing = _f;
    var _a = actor_create(_def, _R.map_id, _px, _py, _opts);
    if (_a == undefined) return undefined;
    cut__cast_add(_R, _slot, _a.aid, _def, true, _keep, _ai);
    if (!_ai) cut__take(_R, _a);
    return _a;
}

/// Puts an actor under script control (its brain stops; restored by cut__release).
function cut__take(_R, _a) {
    for (var _i = 0; _i < array_length(_R.held); _i++) if (_R.held[_i].aid == _a.aid) return;
    var _brain = (_a.ai != undefined) ? _a.ai.brain : undefined;
    if (_a.ai != undefined) _a.ai.brain = undefined;
    _a.vel_x = 0;
    _a.vel_y = 0;
    if (_a.kind == ActorKind.PLAYER && _a.state == ActorState.DODGE) actor_set_state(_a, ActorState.IDLE);
    array_push(_R.held, { aid: _a.aid, brain: _brain });
}

function cut__release(_R) {
    for (var _i = 0; _i < array_length(_R.held); _i++) {
        var _h = _R.held[_i];
        var _a = actor_get(_h.aid);
        if (_a == undefined) continue;
        if (_a.ai != undefined) _a.ai.brain = _h.brain;
        _a.vel_x = 0;
        _a.vel_y = 0;
        if (_a.clip_ovr >= 0) _a.clip_ovr = -1;
    }
    array_resize(_R.held, 0);
}

// =====================================================================================
// Lock state, restore path
// =====================================================================================

function cut__lock_begin(_R) {
    ui_clear();
    ui_flush();
    var _h = actor_player_hero();
    if (_h != undefined) cut__take(_R, _h);
    actor_interact_clear("cutscene");
    cut_view_reset();
}

/// Keeps the input context, travel lock, HUD and invulnerability in step with the locking run (every Step).
function cut__sync() {
    var _C = global.__cut;
    var _R = cut_active();
    var _locked = _R != undefined && !_R.interactive;
    // input: never push under the console (its pop would find another owner on top)
    if (_locked && !_C.ctx && !con_is_open()) {
        if (ui_stack_depth() > 0) { ui_clear(); ui_flush(); }
        _C.ctx = input_ctx_push(InputCtx.CUTSCENE, CUT_OWNER);
    } else if (!_locked && _C.ctx) {
        input_ctx_remove(CUT_OWNER);
        _C.ctx = false;
    }
    var _travel = _R != undefined;
    if (_travel != _C.travel_lock) {
        _C.travel_lock = _travel;
        if (_travel) world_travel_lock_add(CUT_OWNER, "cut.travel_lock");
        else world_travel_lock_remove(CUT_OWNER);
    }
    var _hide = _locked && array_length(_R.script.hide_hud) > 0;
    if (_hide != _C.hud) {
        _C.hud = _hide;
        hud_set_hidden(_hide ? _R.script.hide_hud : []);
    }
    cut_view_set_locked(_locked, _R);
    if (_locked) {
        for (var _i = 0; _i < array_length(_R.held); _i++) {
            var _a = actor_get(_R.held[_i].aid);
            if (_a != undefined && _a.alive) actor_set_invuln(_a, 0.1);
        }
    }
}

/// The one restore path: normal end, skip and abort.
function cut__finish(_R, _skipped, _aborted) {
    if (!_R.alive) return;
    var _C = global.__cut;
    _R.alive = false;
    if (_R.confirm != undefined) { if (_R.confirm.alive) { ui_pop(_R.confirm); ui_flush(); } _R.confirm = undefined; }
    // `wait: false` commands still running reach their end state (as a skip would); an abort drops them
    if (!_aborted) for (var _b = 0; _b < array_length(_R.bg); _b++) { var _q = _R.bg[_b]; _q.c.spec.skip(_R, _q.trk, _q.c, _q.st); }
    array_resize(_R.bg, 0);
    _R.final = cut__cast_state(_R);
    if (_R.hero_aid >= 0) {
        var _hf = actor_get(_R.hero_aid);
        if (_hf != undefined) array_push(_R.final, { slot: "$hero", x: _hf.pos_x, y: _hf.pos_y, alive: true });
    }
    cut__release(_R);
    for (var _i = 0; _i < array_length(_R.slots); _i++) {
        var _e = _R.cast[$ _R.slots[_i]];
        if (!_e.spawned || _e.aid < 0) continue;
        var _a = actor_get(_e.aid);
        if (_a == undefined) continue;
        if (_e.keep) _a.transient = _R.headless;
        else actor_destroy(_a);
    }
    if (_R.hero_aid >= 0) { var _hs = actor_get(_R.hero_aid); if (_hs != undefined) actor_destroy(_hs); }
    var _ix = array_get_index(_C.runs, _R);
    if (_ix >= 0) array_delete(_C.runs, _ix, 1);
    if (!_R.headless) {
        if (_R.locking || array_length(_C.runs) == 0) cut_view_say_close(-1);
        if (_R.locking) {
            cut_view_reset();
            cut__sync();
            var _h = actor_player_hero();
            if (_h != undefined) cam_snap(_h.pos_x, _h.pos_y);
        }
    }
    var _p = evt_scratch();
    _p[$ "id"] = _R.name;
    _p.skipped = _skipped;
    _p.aborted = _aborted;
    evt_emit("cutscene_ended", _p);
    log_info("cut", "end " + _R.name + (_skipped ? " (skipped)" : "") + (_aborted ? " (aborted)" : ""));
}

// =====================================================================================
// Checkpoints, rewind, save
// =====================================================================================

/// [{slot, def, x, y, facing, alive, spawned, keep, ai}] of the cast now.
function cut__cast_state(_R) {
    var _out = [];
    for (var _i = 0; _i < array_length(_R.slots); _i++) {
        var _slot = _R.slots[_i];
        var _e = _R.cast[$ _slot];
        var _a = (_e.aid >= 0) ? actor_get(_e.aid) : undefined;
        var _alive = _a != undefined && _a.alive && !_a.pending;
        array_push(_out, { slot: _slot, def: _e.def, x: _alive ? _a.pos_x : 0, y: _alive ? _a.pos_y : 0,
            facing: _alive ? actor_facing_name(_a.facing) : "down", alive: _alive, spawned: _e.spawned, keep: _e.keep, ai: _e.ai });
    }
    return _out;
}

function cut__snapshot(_R, _name, _index) {
    var _h = cut_actor(_R, "$hero");
    return {
        name: _name, index: _index, vars: util_struct_copy(_R.vars), cast: cut__cast_state(_R), letterbox: _R.letterbox,
        hx: (_h != undefined) ? _h.pos_x : -1, hy: (_h != undefined) ? _h.pos_y : -1
    };
}

function cut__checkpoint(_R, _name, _autosave) {
    var _index = data_get(_R.script.checkpoints, _name, -1);
    if (_index < 0) return;                                  // a checkpoint inside a called script is not a resume point
    _R.snap = cut__snapshot(_R, _name, _index);
    array_resize(_R.undo, 0);
    _R.save_ok = true;
    if (_R.headless) return;
    var _p = evt_scratch();
    _p[$ "id"] = _R.name;
    _p.cp = _name;
    evt_emit("cutscene_checkpoint", _p);
    log_info("cut", _R.name + ": checkpoint " + _name);
    if (_autosave) save_autosave_request("checkpoint");
}

/// Re-places the cast of a snapshot (spawned ones are created again).
function cut__restore_cast(_R, _cast) {
    for (var _i = array_length(_R.slots) - 1; _i >= 0; _i--) {
        var _e = _R.cast[$ _R.slots[_i]];
        if (_e.spawned && _e.aid >= 0) { var _o = actor_get(_e.aid); if (_o != undefined) actor_destroy(_o); }
    }
    _R.cast = {};
    array_resize(_R.slots, 0);
    for (var _k = 0; _k < array_length(_cast); _k++) {
        var _m = _cast[_k];
        if (!_m.spawned) {
            var _def = _R.script.cast;
            for (var _b = 0; _b < array_length(_def); _b++) {
                if (_def[_b].slot != _m.slot) continue;
                var _a = cut_actor(_R, _def[_b].bind);
                if (_a == undefined) break;
                cut__cast_add(_R, _m.slot, _a.aid, _a.def_id, false, true, false);
                cut__take(_R, _a);
                if (_m.alive) actor_set_pos(_a, _m.x, _m.y);
            }
        } else if (!_m.alive) cut__cast_add(_R, _m.slot, -1, _m.def, true, _m.keep, _m.ai);
        else cut__spawn(_R, _m.slot, _m.def, _m.x, _m.y, _m.facing, _m.keep, _m.ai);
    }
}

/// Back to the last snapshot: tracks, variables, cast, screen effects. Flags / items are undone by the caller.
function cut__rewind(_R) {
    var _s = _R.snap;
    array_resize(_R.bg, 0);
    cut__release(_R);
    _R.vars = util_struct_copy(_s.vars);
    _R.main = cut__track_create(_R.script.tracks.main, _R.vars, _R.script);
    _R.main.frames[0].i = _s.index;
    _R.finished = false;
    _R.abort_why = "";
    _R.interactive = false;
    _R.letterbox = _s.letterbox;
    _R.save_ok = _s.name != "";
    cut__restore_cast(_R, _s.cast);
    if (!_R.headless && _R.locking) {
        var _h = actor_player_hero();
        if (_h != undefined) cut__take(_R, _h);
        cut_view_reset();
    }
}

/// Undoes what the run changed since the last checkpoint (newest first).
function cut__undo(_R) {
    var _u = _R.undo;
    for (var _i = array_length(_u) - 1; _i >= 0; _i--) {
        var _e = _u[_i];
        switch (_e.kind) {
            case "flag": story_flag_set_in(_e[$ "scope"] ?? STORY_GLOBAL, _e.key, _e.was); break;
            case "var": story_var_set(_e.key, _e.was); break;
            case "give": inv_remove_def(inv_backpack(), _e.key, _e.was); break;
            case "take": cut__give_items(_e.key, _e.was); break;
        }
    }
    array_resize(_u, 0);
}

/// @function cut__save_data(run)
/// @returns {Struct} What the `cutscene` module stores for a run at its checkpoint
function cut__save_data(_R) {
    return { script: _R.name, checkpoint: _R.snap.name, snap: util_deep_copy(_R.snap) };
}

/// @function cut__resume(data, headless)
/// @description Rebuilds a run from saved data; it continues after the checkpoint.
/// @returns {Struct|Undefined}
function cut__resume(_d, _headless) {
    var _name = data_get(_d, "script", "");
    var _S = cut_script(_name);
    var _cp = data_get(_d, "checkpoint", "");
    var _snap = data_get(_d, "snap", undefined);
    if (_S == undefined || !is_struct(_snap) || data_get(_S.checkpoints, _cp, -1) < 0) {
        log_warn("cut", "load: cannot resume '" + string(_name) + "' at '" + string(_cp) + "' (script or checkpoint is gone)");
        return undefined;
    }
    var _hero = _headless ? undefined : actor_player_hero();
    var _R = cut__run_create(_S, _headless, _headless ? ACTOR_SELFTEST_MAP : _hero.map_id);
    _R.snap = util_deep_copy(_snap);
    _R.snap.index = _S.checkpoints[$ _cp];
    array_push(global.__cut.runs, _R);
    if (_R.locking && !_headless) cut__lock_begin(_R);
    cut__rewind(_R);
    log_info("cut", "resume " + _name + " after checkpoint " + _cp);
    return _R;
}

function cut__save_module() {
    var _C = global.__cut;
    if (_C.pending != undefined) return _C.pending;
    var _R = cut_active();
    if (_R == undefined || _R.snap.name == "") return {};
    return cut__save_data(_R);
}

/// New game / load: every run is dropped without applying anything (the other modules restore the world).
function cut__load_module(_d, _bufs) {
    var _C = global.__cut;
    cut__drop_all();
    _C.pending = (is_struct(_d) && is_string(_d[$ "script"])) ? util_deep_copy(_d) : undefined;
}

function cut__drop_all() {
    var _C = global.__cut;
    for (var _i = array_length(_C.runs) - 1; _i >= 0; _i--) {
        var _R = _C.runs[_i];
        _R.alive = false;
        if (_R.confirm != undefined && _R.confirm.alive) { ui_pop(_R.confirm); ui_flush(); }
        cut__release(_R);
    }
    array_resize(_C.runs, 0);
    _C.queued = undefined;
    _C.pending = undefined;
    _C.quests = [];
    cut_view_reset();
    cut__sync();
    world_travel_lock_remove(CUT_OWNER);              // the loaded save may carry the lock of a scene
}

function cut__on_new_game(_p) { cut__drop_all(); }

function cut__on_save_failed(_p) {
    if (cut__save_blocker() != "") ui_toast(T("cut.no_save"), "warn", 3);
}

/// Starts a loaded or travel-queued script once the world and the hero are there.
function cut__start_waiting(_tick) {
    var _C = global.__cut;
    if (!_tick || !world_maps_active() || world_job_active() || world_maps_busy()) return;
    var _h = actor_player_hero();
    if (_h == undefined || !_h.alive) return;
    if (_C.pending != undefined) {
        var _d = _C.pending;
        _C.pending = undefined;
        world_travel_lock_remove(CUT_OWNER);
        cut__resume(_d, false);
        return;
    }
    var _q = _C.queued;
    _q.wait += 1;
    if (point_distance(_h.pos_x / TILE, _h.pos_y / TILE, _q.x, _q.y) <= 20) { _C.queued = undefined; cut_play(_q.name); }
    else if (_q.wait > 600) { _C.queued = undefined; log_warn("cut", "play " + _q.name + ": the hero never arrived"); }
}

function cut__save_blocker() {
    var _C = global.__cut;
    if (_C.pending != undefined) return "a cutscene is resuming";
    var _R = cut_active();
    if (_R == undefined) return "";
    if (_R.death != undefined || !_R.save_ok) return "a cutscene is playing (save at a checkpoint)";
    return "";
}

// =====================================================================================
// Input (skip), hero death, world events
// =====================================================================================

function cut__skip_input() {
    var _C = global.__cut;
    var _R = cut_active();
    if (_R == undefined || _R.interactive || _R.death != undefined || _R.confirm != undefined || !_R.script.skippable) {
        _C.skip_hold = 0;
        _C.skip_down = false;
        return;
    }
    if (input_pressed("cut_skip")) { _C.skip_down = true; _C.skip_hold = 0; }
    if (!_C.skip_down) return;
    if (input_held("cut_skip")) {
        _C.skip_hold += DT;
        if (_C.skip_hold >= CUT_HOLD_S) { _C.skip_down = false; cut_skip(_R); }
        return;
    }
    // a short press
    _C.skip_down = false;
    _C.skip_hold = 0;
    if (_R.script.length_s <= CUT_CONFIRM_S) { cut_skip(_R); return; }
    _R.confirm = ui_modal_open(T("cut.skip_title"), T("cut.skip_body"), [T("cut.skip_yes"), T("cut.skip_no")],
        method({ run: _R }, function(_i) { run.confirm = undefined; if (_i == 0) cut_skip(run); }));
    _R.confirm.pauses_game = true;
    ui_flush();                                  // push now: cut__tick_run waits while the screen is alive
}

function cut__death_intercept() {
    var _R = cut_active();
    if (_R == undefined) return false;
    if (_R.death != undefined) return true;
    var _h = actor_player_hero();
    if (_h != undefined) ai_release_target(_h.aid);
    var _policy = _R.script.on_hero_death;
    if (_policy == "checkpoint") {
        _R.death = { t: 0, back: false };
        cut_view_say_close(-1);
        cut_view_fade(1, CUT_DEATH_OUT_S);
        log_info("cut", _R.name + ": the hero fell - back to " + ((_R.snap.name == "") ? "the beginning" : "checkpoint " + _R.snap.name));
        return true;
    }
    cut__revive_hero();
    if (_policy == "abort") cut_abort(_R, "the hero fell");
    return true;
}

function cut__revive_hero() {
    if (!combat_revive()) return;
    var _h = actor_player_hero();
    stats_damage(_h, actor_get_hp_max(_h) * (1 - CUT_DEATH_HP));
}

function cut__death_step(_R) {
    var _D = _R.death;
    _D.t += DT;
    if (_D.t < CUT_DEATH_OUT_S) return;
    cut__revive_hero();
    cut__undo(_R);
    cut__rewind(_R);
    var _h = actor_player_hero();
    if (_h != undefined && _R.snap.hx >= 0) { actor_set_pos(_h, _R.snap.hx, _R.snap.hy); cam_snap(_h.pos_x, _h.pos_y); }
    cut_view_fade(1, 0);
    cut_view_fade(0, 0.5);
    _R.death = undefined;
    var _e = evt_scratch();                       // Step 41: the story reacts (refill, hint)
    _e[$ "id"] = _R.name;
    evt_emit("cutscene_retry", _e);
}

function cut__on_map_leaving(_p) {
    var _l = global.__cut.runs;
    for (var _i = array_length(_l) - 1; _i >= 0; _i--) if (!_l[_i].headless) cut_abort(_l[_i], "the map changed");
}

/// A cast actor died: the checkpoint is no longer clean (a save would bring it back).
function cut__on_actor_died(_p) {
    var _l = global.__cut.runs;
    for (var _i = 0; _i < array_length(_l); _i++) {
        var _R = _l[_i];
        for (var _s = 0; _s < array_length(_R.slots); _s++) if (_R.cast[$ _R.slots[_s]].aid == _p.aid) _R.save_ok = false;
    }
}
