// scr_save (IDE folder Save) — save/load architecture: container format, atomic writes with backup, module
// registry, two-phase load, migrations, session (world seed, playtime), autosave and the save queue.
// Owner: Step 06. Design + failure matrix: docs/systems/save.md. Byte layout: docs/schemas/save_file.md.
// Dev commands, the test_state module and the core module registrations: scr_save_dev. Selftests: scr_save_selftests.
//
// Layout (little-endian): "NMSV" | u16 format | u32 header_len | header JSON | u32 payload_len |
//   payload = [ u32 toc_len | TOC JSON (uncompressed) | sections (each buffer_compress'ed) ] | u32 crc32(all before)
// Checksums: buffer_crc32 (file and every section; section CRC is over its compressed bytes).
//
// RULE for every later step: new persistent state registers a module here in the same step (save_register,
// checklist in docs/systems/save.md). Modules save plain JSON-safe data with ids, never references.

#macro SAVE_MAGIC        "NMSV"
#macro SAVE_FORMAT       1             // container layout version (u16 in the file); content version = SAVE_VERSION
#macro SAVE_DIR_REL      "saves/"      // under game_save_id
#macro SAVE_HEADER_MAX   1048576       // a header JSON above 1 MiB is treated as corrupt
#macro SAVE_FIXED_BYTES  18            // magic 4 + format 2 + header len 4 + payload len 4 + checksum 4
#macro SAVE_SEED_MAX     2147483647    // world_seed range 1 .. 2^31-1
#macro SAVE_M32          4294967295

// =====================================================================================
// Init / shutdown / per-Step
// =====================================================================================

/// @function save_init(autosave_interval_s, budget_ms)
/// @description Creates the save system (registry, session, queue), registers the built-in migrations and header
///              providers, the core modules and the console commands. Called by obj_game after asset_init.
function save_init(_autosave_s, _budget_ms) {
    global.__save = {
        reg: save__reg_create(),
        migrations: [],                 // index = from version; fn(file) mutates {header, mods} to from+1
        providers: {},                  // header field -> fn() (level, location, terrain_id)
        combat_fn: undefined,           // fn() -> Bool; undefined = never in combat (TODO(step-19))
        dev_combat: false,              // dev toggle `save combat on`
        session: save__session_blank(),
        unknown: [],                    // pass-through sections of modules this build does not know
        queue: [],
        pending: false,                 // the one flag tested per Step
        load_req: undefined,
        crash_stage: 0,                 // fault injection for the next write (1..4), 0 = off
        autosave_s: max(0, _autosave_s),
        autosave_left: max(0, _autosave_s),
        auto_deferred: false,
        budget_ms: max(1, _budget_ms),
        current_slot: "1",              // quicksave / quickload slot (last manual slot saved or loaded)
        state_get: undefined,           // obj_game hooks (save_set_state_hooks)
        state_set: undefined,
        enc_ctx: undefined,             // set while a module's save_fn runs (save_attach_buffer)
        blocker_fn: undefined,          // Step 11: fn() -> "" or why saving is refused now (map transition, ...)
        blockers: {},                   // Step 37: owner -> fn(), further vetoes (cutscenes)
        header_check_fn: undefined,     // Step 11: fn(header) -> "" or why a load is refused (terrain_id, ...)
        busy: false
    };
    var _dir = game_save_id + SAVE_DIR_REL;
    if (!directory_exists(_dir)) directory_create(_dir);
    save__register_builtin_migrations();
    save_header_provider("level", function() { return 1; });            // default; Step 18 stats_init replaces it (hero level)
    save_header_provider("location", function() { return "test"; });   // replaced by world_init (Step 11): region text key
    save_header_provider("terrain_id", function() { return "none"; }); // replaced by world_init (Step 11): "<seed>:<blueprint sha>"
    save_register_core();
    save_register_commands();
    log_info("save", "init: dir " + _dir + ", SAVE_VERSION " + string(SAVE_VERSION) + ", format " + string(SAVE_FORMAT)
        + ", autosave " + string(global.__save.autosave_s) + " s, checksum buffer_crc32");
}

/// @function save_set_state_hooks(get_fn, set_fn)
/// @description obj_game gives the save system read access to the game state and a way to change it
///              (load runs in LOADING; a failed apply returns to MENU). get_fn() -> GameState, set_fn(GameState).
function save_set_state_hooks(_get_fn, _set_fn) {
    global.__save.state_get = _get_fn;
    global.__save.state_set = _set_fn;
}

/// @function save_shutdown()
/// @description Frees the pass-through buffers. Called from obj_game Clean Up.
function save_shutdown() {
    if (!variable_global_exists("__save")) return;
    save__unknown_free(global.__save.unknown);
    global.__save.unknown = [];
}

/// @function save_update(state)
/// @description Per Step (obj_game): playtime and the autosave timer count only in PLAYING (and the DEBUG test
///              scenes, which stand in for gameplay until Step 16). No allocation.
function save_update(_state) {
    var _S = global.__save;
    if (!_S.session.active) return;
    if (_S.auto_deferred && !save_in_combat()) {
        _S.auto_deferred = false;
        save_autosave_request("deferred");
    }
    if (!save__state_counts(_state)) return;
    _S.session.playtime_s += DT;
    if (_S.autosave_s > 0) {
        _S.autosave_left -= DT;
        if (_S.autosave_left <= 0) {
            _S.autosave_left = _S.autosave_s;
            save_autosave_request("timer");
        }
    }
}

/// @function save_process()
/// @description End of obj_game Step, after evt_flush: runs queued saves, then a queued load. One flag test
///              when nothing is queued.
function save_process() {
    var _S = global.__save;
    if (!_S.pending) return;
    _S.pending = false;
    dev_prof_begin("save");
    try {
        var _q = _S.queue;
        _S.queue = [];
        for (var _i = 0; _i < array_length(_q); _i++) save__do_save(_q[_i].slot, _q[_i].reason);
        if (_S.load_req != undefined) {
            var _slot = _S.load_req;
            _S.load_req = undefined;
            save__do_load(_slot);
        }
    } catch (_ex) {
        _S.busy = false;
        log_error("save", "save_process: " + log_exception_text(_ex));
    }
    dev_prof_end("save");
}

// =====================================================================================
// Session, providers, combat flag
// =====================================================================================

function save__session_blank() {
    return { active: false, world_seed: 0, difficulty: "normal", mode: "normal", playtime_s: 0 };
}

/// @function save_session()
/// @returns {Struct} The live session {active, world_seed, difficulty, mode, playtime_s} (read-only for callers)
function save_session() {
    return global.__save.session;
}

/// @function save_game_active()
/// @returns {Bool} True once a new game was started or a save loaded (false in MENU after a failed load)
function save_game_active() {
    return global.__save.session.active;
}

/// @function save_header_provider(field, fn)
/// @description Registers the provider of a header field ("level", "location", "terrain_id"); fn() -> value.
///              The owning system replaces the Step 06 stub from its own init.
function save_header_provider(_field, _fn) {
    if (!is_callable(_fn)) { assert_fail("save_header_provider: '" + string(_field) + "' is not callable"); return; }
    global.__save.providers[$ _field] = _fn;
}

function save__provide(_field, _default) {
    var _fn = global.__save.providers[$ _field];
    if (_fn == undefined) return _default;
    try {
        var _v = _fn();
        return (_v == undefined) ? _default : _v;
    } catch (_ex) {
        log_error("save", "header provider '" + _field + "' threw: " + log_exception_text(_ex));
    }
    return _default;
}

/// @function save_set_combat_provider(fn)
/// @description fn() -> Bool, true while the player is in combat (Step 19). Autosaves wait until it is false.
function save_set_combat_provider(_fn) {
    global.__save.combat_fn = _fn;
}

/// @function save_in_combat()
/// @returns {Bool} Combat flag (provider, or the dev toggle `save combat on`)
function save_in_combat() {
    var _S = global.__save;
    if (_S.dev_combat) return true;
    if (_S.combat_fn == undefined) return false;   // TODO(step-19): combat system registers the provider
    return _S.combat_fn() == true;
}

/// True for states in which playtime and the autosave timer run.
function save__state_counts(_state) {
    if (_state == GameState.PLAYING) return true;
    return DEBUG && save__is_test_scene(_state);
}

/// DEBUG test scenes that stand in for gameplay until Step 16 (saving allowed, a load returns to them).
function save__is_test_scene(_state) {
    return _state == GameState.RENDER_TEST || _state == GameState.ART_TEST || _state == GameState.MAP_DEMO
        || _state == GameState.WORLD_DEMO;
}

/// @function save_set_blocker(fn)
/// @description Step 11: fn() -> "" if saving is allowed, else the reason (asked by save_can_save after its own rules).
function save_set_blocker(_fn) {
    global.__save.blocker_fn = _fn;
}

/// @function save_add_blocker(owner, fn)
/// @description Step 37: one more save veto next to the world's; fn() -> "" or the reason. Same owner replaces.
function save_add_blocker(_owner, _fn) {
    global.__save.blockers[$ _owner] = _fn;
}

/// @function save_set_header_check(fn)
/// @description Step 11: fn(header) -> "" or the reason a load is refused; asked after the file decoded, before any
///              module loads (phase 1: nothing changes on refusal).
function save_set_header_check(_fn) {
    global.__save.header_check_fn = _fn;
}

function save__state_now() {
    var _fn = global.__save.state_get;
    return is_callable(_fn) ? _fn() : -1;
}

/// @function save_can_save()
/// @returns {String} "" if saving is allowed now, else the reason
function save_can_save() {
    var _S = global.__save;
    if (!_S.session.active) return "no game in progress (newgame or load first)";
    if (_S.busy) return "a save or load is running";
    var _st = save__state_now();
    var _ok = (_st == GameState.PLAYING || _st == GameState.PAUSED) || (DEBUG && save__is_test_scene(_st));
    if (!_ok) return "saving is allowed in PLAYING and PAUSED only (state " + util_state_name(_st) + ")";
    if (is_callable(_S.blocker_fn)) {
        var _why = _S.blocker_fn();
        if (is_string(_why) && _why != "") return _why;
    }
    var _owners = variable_struct_get_names(_S.blockers);
    for (var _i = 0; _i < array_length(_owners); _i++) {
        var _veto = _S.blockers[$ _owners[_i]]();
        if (is_string(_veto) && _veto != "") return _veto;
    }
    return "";
}

// =====================================================================================
// New game
// =====================================================================================

/// @function world_seed_new()
/// @description A fresh per-game world seed in 1 .. 2^31-1 from the clock (date_current_datetime, current_time,
///              get_timer) mixed through rng_hash, plus a call counter. No random() call (lint L06 stays clean).
/// @returns {Real}
function world_seed_new() {
    static _calls = 0;
    _calls += 1;
    var _dt = date_current_datetime();
    var _day = floor(_dt) & SAVE_M32;
    var _tod = floor(frac(_dt) * 4294967296) & SAVE_M32;
    var _h = rng_hash(_tod ^ (current_time & SAVE_M32), get_timer() & SAVE_M32, _day ^ _calls);
    _h = rng_hash(_h, _calls, get_timer() & SAVE_M32);
    return (_h mod SAVE_SEED_MAX) + 1;
}

/// @function save_new_game(seed, [difficulty], [mode], [source])
/// @description New-game bootstrap: chooses the world_seed (seed >= 1 = typed, else world_seed_new()), resets the
///              session, re-seeds every RNG stream (rng_seed_all) BEFORE any module generates content, resets every
///              registered module to its defaults (load_fn(undefined, {})) in load order, then emits
///              save_new_game_started so systems can generate their content. Does not change the game state.
/// @returns {Real} The world seed used
function save_new_game(_seed, _difficulty = "normal", _mode = "normal", _source = "") {
    var _S = global.__save;
    var _typed = is_numeric(_seed) && _seed >= 1;
    var _ws = _typed ? floor(_seed) : world_seed_new();
    if (_ws > SAVE_SEED_MAX) {
        log_warn("save", "world seed " + string(_ws) + " above 2^31-1, wrapped");
        _ws = (_ws mod SAVE_SEED_MAX) + 1;
    }
    _S.session = { active: true, world_seed: _ws, difficulty: _difficulty, mode: _mode, playtime_s: 0 };
    save__unknown_free(_S.unknown);
    _S.unknown = [];
    _S.queue = [];
    _S.load_req = undefined;
    _S.auto_deferred = false;
    _S.autosave_left = _S.autosave_s;
    rng_seed_all(_ws);
    var _src = (_source != "") ? _source : (_typed ? "typed" : "random");
    log_info("save", "new game: world seed " + string(_ws) + " (" + _src + "), difficulty " + string(_difficulty)
        + ", mode " + string(_mode));
    var _order = save__reg_order(_S.reg);
    if (_order != undefined) {
        for (var _i = 0; _i < array_length(_order); _i++) {
            var _m = _order[_i];
            try { _m.load_fn(undefined, {}); }
            catch (_ex) { log_error("save", "new game: module '" + _m.name + "' reset threw: " + log_exception_text(_ex)); }
        }
    } else {
        log_error("save", "new game: module order invalid: " + _S.reg.order_err);
    }
    var _p = evt_scratch();
    _p.world_seed = _ws;
    _p.difficulty = _difficulty;
    _p.mode = _mode;
    evt_emit("save_new_game_started", _p);
    return _ws;
}

// =====================================================================================
// Module registry
// =====================================================================================

/// Registry: {mods: {name: module}, names: [], fixups: {name: fn}, order: cached array or undefined, order_err}
function save__reg_create() {
    return { mods: {}, names: [], fixups: {}, order: undefined, order_err: "" };
}

/// @function save_register(module, version, save_fn, load_fn, migrate_fn, order, [after])
/// @description Registers a save module (contract in docs/systems/save.md):
///   save_fn() -> JSON-safe data (ids, never references); may call save_attach_buffer(name, buffer) for big data.
///   load_fn(data, bufs): data = migrated data, or undefined when the module is absent from the file / on a new
///     game (reset to defaults); bufs = {name: buffer}, valid only during the call (copy what you keep).
///   migrate_fn(data, from_version, bufs) -> data at from_version + 1 (undefined allowed while version is 1).
///   Load order = order (lower first; ties by name), constrained by `after` (module names loaded earlier).
/// @returns {Bool}
function save_register(_module, _version, _save_fn, _load_fn, _migrate_fn, _order, _after = []) {
    return save__reg_add(global.__save.reg, _module, _version, _save_fn, _load_fn, _migrate_fn, _order, _after);
}

/// @function save_unregister(module)
/// @returns {Bool} True if it was registered
function save_unregister(_module) {
    return save__reg_remove(global.__save.reg, _module);
}

/// @function save_register_fixup(module, fn)
/// @description Post-load fix-up (ids -> references) of a registered module: fn() runs after EVERY module's
///              load_fn, in load order, before load_finished. A throw counts as a failed apply (back to MENU).
function save_register_fixup(_module, _fn) {
    if (!is_callable(_fn)) { assert_fail("save_register_fixup: not callable"); return; }
    global.__save.reg.fixups[$ _module] = _fn;
}

/// @function save_is_registered(module)
/// @returns {Bool}
function save_is_registered(_module) {
    return variable_struct_exists(global.__save.reg.mods, _module);
}

/// @function save_module_names()
/// @returns {Array<String>} Registered modules in load order (empty if the order is invalid)
function save_module_names() {
    var _o = save__reg_order(global.__save.reg);
    var _out = [];
    if (_o == undefined) return _out;
    for (var _i = 0; _i < array_length(_o); _i++) array_push(_out, _o[_i].name);
    return _out;
}

function save__reg_add(_reg, _module, _version, _save_fn, _load_fn, _migrate_fn, _order, _after) {
    if (!is_string(_module) || !util_str_is_id(_module)) { assert_fail("save_register: bad module name '" + string(_module) + "'"); return false; }
    if (!is_numeric(_version) || _version < 1 || floor(_version) != _version) { assert_fail("save_register " + _module + ": version must be an integer >= 1"); return false; }
    if (!is_callable(_save_fn) || !is_callable(_load_fn)) { assert_fail("save_register " + _module + ": save_fn/load_fn not callable"); return false; }
    if (_migrate_fn != undefined && !is_callable(_migrate_fn)) { assert_fail("save_register " + _module + ": migrate_fn not callable"); return false; }
    if (_version > 1 && _migrate_fn == undefined) log_warn("save", "module " + _module + " v" + string(_version) + " has no migrate_fn: older files of it cannot load");
    var _aft = is_array(_after) ? util_deep_copy(_after) : [];
    if (variable_struct_exists(_reg.mods, _module)) log_warn("save", "module '" + _module + "' registered again (replaced)");
    else array_push(_reg.names, _module);
    _reg.mods[$ _module] = { name: _module, version: _version, save_fn: _save_fn, load_fn: _load_fn,
        migrate_fn: _migrate_fn, order: is_numeric(_order) ? _order : 0, after: _aft };
    _reg.order = undefined;
    return true;
}

function save__reg_remove(_reg, _module) {
    if (!variable_struct_exists(_reg.mods, _module)) return false;
    variable_struct_remove(_reg.mods, _module);
    if (variable_struct_exists(_reg.fixups, _module)) variable_struct_remove(_reg.fixups, _module);
    for (var _i = array_length(_reg.names) - 1; _i >= 0; _i--) if (_reg.names[_i] == _module) array_delete(_reg.names, _i, 1);
    _reg.order = undefined;
    return true;
}

/// Load order: sort by (order, name), then a stable topological pass over `after`. Missing dependencies and
/// cycles are errors (reg.order_err, logged once per registry change). Cached until the registry changes.
/// @returns {Array<Struct>|Undefined}
function save__reg_order(_reg) {
    if (_reg.order != undefined) return _reg.order;
    var _mods = [];
    for (var _i = 0; _i < array_length(_reg.names); _i++) array_push(_mods, _reg.mods[$ _reg.names[_i]]);
    array_sort(_mods, function(_a, _b) {
        if (_a.order != _b.order) return (_a.order < _b.order) ? -1 : 1;
        if (_a.name == _b.name) return 0;
        return (_a.name < _b.name) ? -1 : 1;
    });
    var _err = "";
    for (var _m = 0; _m < array_length(_mods); _m++) {
        var _aft = _mods[_m].after;
        for (var _k = 0; _k < array_length(_aft); _k++) {
            if (!variable_struct_exists(_reg.mods, _aft[_k])) {
                _err += "module '" + _mods[_m].name + "' must load after '" + string(_aft[_k]) + "', which is not registered; ";
            }
        }
    }
    var _out = [];
    if (_err == "") {
        var _placed = {};
        var _left = _mods;
        while (array_length(_left) > 0) {
            var _pick = -1;
            for (var _j = 0; _j < array_length(_left); _j++) {
                var _ok = true;
                var _af = _left[_j].after;
                for (var _q = 0; _q < array_length(_af); _q++) {
                    if (!variable_struct_exists(_placed, _af[_q])) { _ok = false; break; }
                }
                if (_ok) { _pick = _j; break; }
            }
            if (_pick < 0) {
                var _names = [];
                for (var _c = 0; _c < array_length(_left); _c++) array_push(_names, _left[_c].name);
                _err = "dependency cycle among: " + util_str_join(_names, ", ");
                break;
            }
            var _pm = _left[_pick];
            array_delete(_left, _pick, 1);
            _placed[$ _pm.name] = true;
            array_push(_out, _pm);
        }
    }
    if (_err != "") {
        if (_reg.order_err != _err) log_error("save", "module order invalid: " + _err);
        _reg.order_err = _err;
        return undefined;
    }
    _reg.order_err = "";
    _reg.order = _out;
    return _out;
}

/// @function save_attach_buffer(name, buffer, [size])
/// @description Inside a module's save_fn only: attaches a binary section `<module>.<name>` (world deltas,
///              bitsets). The registry compresses a copy at once; the module keeps ownership of its buffer.
/// @returns {Bool}
function save_attach_buffer(_name, _buf, _size = -1) {
    var _ctx = global.__save.enc_ctx;
    if (_ctx == undefined) { assert_fail("save_attach_buffer: only inside a save_fn"); return false; }
    if (!is_string(_name) || !util_str_is_id(_name)) { assert_fail("save_attach_buffer: bad name '" + string(_name) + "'"); return false; }
    if (!buffer_exists(_buf)) { assert_fail("save_attach_buffer " + _name + ": not a buffer"); return false; }
    var _len = (_size < 0) ? buffer_get_size(_buf) : min(_size, buffer_get_size(_buf));
    if (_len <= 0) { log_warn("save", "module " + _ctx.module + ": buffer '" + _name + "' is empty, not saved"); return false; }
    var _full = _ctx.module + "." + _name;
    for (var _i = 0; _i < array_length(_ctx.sections); _i++) {
        if (_ctx.sections[_i].name == _full) { assert_fail("save_attach_buffer: duplicate '" + _full + "'"); return false; }
    }
    var _c = save__buf_track(buffer_compress(_buf, 0, _len));
    if (!buffer_exists(_c)) throw ("buffer_compress failed for " + _full);
    array_push(_ctx.sections, { name: _full, module: _ctx.module, kind: "bin", raw_length: _len, cbuf: _c,
        crc: save__crc(_c, 0, buffer_get_size(_c)), borrowed: false });
    return true;
}

// =====================================================================================
// Global migrations
// =====================================================================================

/// @function save_fnv1a(buffer, length, hash)
/// @returns {Real} 32-bit FNV-1a of the first `length` bytes, continuing from `hash`
function save_fnv1a(_buf, _len, _h) {
    for (var _i = 0; _i < _len; _i++) _h = rng_mul32(_h ^ buffer_peek(_buf, _i, buffer_u8), RNG_FNV_PRIME);
    return _h;
}

/// Writes a value as text with struct keys sorted, so equal data gives equal bytes.
function save__canon(_buf, _v) {
    if (is_struct(_v)) {
        var _k = variable_struct_get_names(_v);
        array_sort(_k, true);
        buffer_write(_buf, buffer_text, "{");
        for (var _i = 0; _i < array_length(_k); _i++) {
            buffer_write(_buf, buffer_text, _k[_i] + ":");
            save__canon(_buf, _v[$ _k[_i]]);
        }
        buffer_write(_buf, buffer_text, "}");
    } else if (is_array(_v)) {
        buffer_write(_buf, buffer_text, "[");
        for (var _j = 0; _j < array_length(_v); _j++) save__canon(_buf, _v[_j]);
        buffer_write(_buf, buffer_text, "]");
    } else buffer_write(_buf, buffer_text, json_stringify([_v]));
}

/// Leaves out what depends on real time rather than on the game: real-clock timers and the cosmetic RNG stream.
function save__hash_view(_module, _data) {
    if (_module == "core_sched") {
        var _t = [];
        var _all = data_get(_data, "timers", []);
        for (var _i = 0; _i < array_length(_all); _i++) {
            var _e = _all[_i];
            if (_e.clock == SchedClock.GAME) array_push(_t, { due: _e.due, interval: _e.interval, fn_name: _e.fn_name, args: _e.args, owner: _e.owner });
        }
        return { game_now: data_get(_data, "game_now", 0), timers: _t };
    }
    if (_module == "core_rng" && is_struct(_data[$ "streams"])) variable_struct_remove(_data.streams, "cosmetic");
    return _data;
}

/// @function save_state_hash([parts])
/// @description Step 45: FNV-1a over the key-sorted save data (attached buffers included) of every registered module,
///              without header, playtime or settings. Same world, same number. `parts` (optional array) receives
///              [module, hash] pairs to find a difference.
/// @returns {Real}
function save_state_hash(_parts = undefined) {
    var _S = global.__save;
    var _order = save__reg_order(_S.reg);
    if (_order == undefined) return 0;
    var _names = [];
    var _mods = {};
    for (var _i = 0; _i < array_length(_order); _i++) {
        if (_order[_i].name == "test_state") continue;
        array_push(_names, _order[_i].name);
        _mods[$ _order[_i].name] = _order[_i];
    }
    array_sort(_names, true);
    var _buf = buffer_create(65536, buffer_grow, 1);
    var _total = RNG_FNV_OFFSET;
    for (var _m = 0; _m < array_length(_names); _m++) {
        var _name = _names[_m];
        var _ctx = { module: _name, sections: [] };
        _S.enc_ctx = _ctx;
        var _data = _mods[$ _name].save_fn();
        _S.enc_ctx = undefined;
        buffer_seek(_buf, buffer_seek_start, 0);
        buffer_write(_buf, buffer_text, _name);
        save__canon(_buf, save__hash_view(_name, _data ?? {}));
        var _h = save_fnv1a(_buf, buffer_tell(_buf), RNG_FNV_OFFSET);
        for (var _s = 0; _s < array_length(_ctx.sections); _s++) {
            var _c = _ctx.sections[_s].cbuf;
            _h = save_fnv1a(_c, buffer_get_size(_c), _h);
            save__buf_free(_c);
        }
        if (is_array(_parts)) array_push(_parts, [_name, _h]);
        _total = rng_mul32(_total ^ _h, RNG_FNV_PRIME);
    }
    buffer_delete(_buf);
    return _total;
}

/// @function save_register_migration(from_version, fn)
/// @description Global content migration from SAVE_VERSION from_version to from_version + 1:
///              fn(file) mutates file = {header, mods: {name: {version, data}}} (module data already parsed).
function save_register_migration(_from, _fn) {
    if (!is_callable(_fn)) { assert_fail("save_register_migration: not callable"); return; }
    global.__save.migrations[_from] = _fn;
}

/// v0 (pre-release test format, used by the selftest fixture) -> v1: header gained terrain_id and mode.
function save__register_builtin_migrations() {
    save_register_migration(0, function(_file) {
        var _h = _file.header;
        if (!is_string(_h[$ "terrain_id"])) _h.terrain_id = "none";
        if (!is_string(_h[$ "mode"])) _h.mode = "normal";
    });
    save_register_migration(1, econ__migrate_v1);       // Step 35: the crowns move from `spawn` to `econ`
}

// =====================================================================================
// Buffers and checksums (every buffer created here is counted as DevRes.BUFFER)
// =====================================================================================

function save__buf_create(_size, _type) {
    var _b = buffer_create(max(1, _size), _type, 1);
    dev_count_create(DevRes.BUFFER, 0);
    return _b;
}

/// Counts a buffer returned by buffer_load / buffer_compress / buffer_decompress (-1 passes through).
function save__buf_track(_b) {
    if (is_numeric(_b) && _b < 0) return -1;
    if (_b != undefined && buffer_exists(_b)) dev_count_create(DevRes.BUFFER, 0);
    return _b;
}

/// @returns {Real} -1, so callers can write `b = save__buf_free(b)`
function save__buf_free(_b) {
    if (_b == undefined || (is_numeric(_b) && _b < 0)) return -1;
    if (buffer_exists(_b)) {
        dev_count_destroy(DevRes.BUFFER, 0);
        buffer_delete(_b);
    }
    return -1;
}

function save__crc(_buf, _off, _len) {
    return buffer_crc32(_buf, _off, _len) & SAVE_M32;
}

/// Reads _len bytes at _off as UTF-8 text (no terminator needed in the source).
function save__read_text(_buf, _off, _len) {
    if (_len <= 0) return "";
    var _t = save__buf_create(_len + 1, buffer_fixed);
    buffer_copy(_buf, _off, _len, _t, 0);
    buffer_poke(_t, _len, buffer_u8, 0);
    var _s = buffer_peek(_t, 0, buffer_string);
    save__buf_free(_t);
    return _s;
}

/// Copies a section (compressed bytes) into its own buffer and inflates it. Throws on failure.
/// @returns {Id.Buffer} Decompressed buffer (counted; caller frees)
function save__inflate(_buf, _off, _len, _raw_len, _name) {
    var _tmp = save__buf_create(_len, buffer_fixed);
    buffer_copy(_buf, _off, _len, _tmp, 0);
    var _d = -1;
    try { _d = buffer_decompress(_tmp); } catch (_ex) { _d = -1; }
    save__buf_free(_tmp);
    if ((is_numeric(_d) && _d < 0) || !buffer_exists(_d)) throw ("section '" + _name + "': decompress failed");
    save__buf_track(_d);
    var _got = buffer_get_size(_d);
    if (_got != _raw_len) {
        save__buf_free(_d);
        throw ("section '" + _name + "': size " + string(_got) + " != raw_length " + string(_raw_len));
    }
    return _d;
}

function save__unknown_free(_list) {
    for (var _i = 0; _i < array_length(_list); _i++) _list[_i].cbuf = save__buf_free(_list[_i].cbuf);
}

// =====================================================================================
// Encode (one complete file in memory)
// =====================================================================================

/// Builds a whole save file. Runs every module's save_fn in load order, adds the pass-through sections of
/// unknown modules, fills header.module_versions. Throws on any module error (temporaries freed).
/// @returns {Struct} {buf (fixed, exact size, caller frees), size, payload_len, sections, json_bytes, bin_bytes}
function save__encode(_reg, _header, _unknown) {
    var _order = save__reg_order(_reg);
    if (_order == undefined) throw ("module order invalid: " + _reg.order_err);
    var _S = global.__save;
    var _sections = [];
    var _ctx = { module: "", sections: _sections };
    var _versions = {};
    var _out = -1;
    var _res = undefined;
    try {
        for (var _i = 0; _i < array_length(_order); _i++) {
            var _m = _order[_i];
            _ctx.module = _m.name;
            var _at = array_length(_sections);
            _S.enc_ctx = _ctx;
            var _data = _m.save_fn();
            _S.enc_ctx = undefined;
            if (_data == undefined) _data = {};
            var _json = json_stringify(_data);
            var _jl = string_byte_length(_json);
            var _raw = save__buf_create(_jl, buffer_fixed);
            buffer_write(_raw, buffer_text, _json);
            var _c = save__buf_track(buffer_compress(_raw, 0, _jl));
            save__buf_free(_raw);
            if (!buffer_exists(_c)) throw ("buffer_compress failed for module " + _m.name);
            array_insert(_sections, _at, { name: _m.name, module: _m.name, kind: "json", raw_length: _jl, cbuf: _c,
                crc: save__crc(_c, 0, buffer_get_size(_c)), borrowed: false });
            _versions[$ _m.name] = _m.version;
        }
        for (var _u = 0; _u < array_length(_unknown); _u++) {
            var _k = _unknown[_u];
            if (variable_struct_exists(_reg.mods, _k.module)) continue;   // registered again since the load: fresh data wins
            array_push(_sections, { name: _k.name, module: _k.module, kind: _k.kind, raw_length: _k.raw_length,
                cbuf: _k.cbuf, crc: _k.crc, borrowed: true });
            _versions[$ _k.module] = _k.version;
        }
        _header.module_versions = _versions;
        var _toc = [];
        var _off = 0;
        var _jb = 0;
        var _bb = 0;
        for (var _s = 0; _s < array_length(_sections); _s++) {
            var _e = _sections[_s];
            var _len = buffer_get_size(_e.cbuf);
            array_push(_toc, { name: _e.name, module: _e.module, kind: _e.kind, offset: _off, length: _len,
                raw_length: _e.raw_length, crc: _e.crc });
            _off += _len;
            if (_e.kind == "json") _jb += _e.raw_length; else _bb += _e.raw_length;
        }
        var _toc_json = json_stringify(_toc);
        var _tl = string_byte_length(_toc_json);
        var _hdr_json = json_stringify(_header);
        var _hl = string_byte_length(_hdr_json);
        var _plen = 4 + _tl + _off;
        var _size = SAVE_FIXED_BYTES + _hl + _plen;
        _out = save__buf_create(_size, buffer_fixed);
        buffer_write(_out, buffer_text, SAVE_MAGIC);
        buffer_write(_out, buffer_u16, SAVE_FORMAT);
        buffer_write(_out, buffer_u32, _hl);
        buffer_write(_out, buffer_text, _hdr_json);
        buffer_write(_out, buffer_u32, _plen);
        buffer_write(_out, buffer_u32, _tl);
        buffer_write(_out, buffer_text, _toc_json);
        var _pos = buffer_tell(_out);
        for (var _w = 0; _w < array_length(_sections); _w++) {
            var _sb = _sections[_w].cbuf;
            var _sl = buffer_get_size(_sb);
            buffer_copy(_sb, 0, _sl, _out, _pos);
            _pos += _sl;
        }
        buffer_poke(_out, _size - 4, buffer_u32, save__crc(_out, 0, _size - 4));
        _res = { buf: _out, size: _size, payload_len: _plen, sections: array_length(_sections), json_bytes: _jb, bin_bytes: _bb };
    } catch (_ex) {
        _S.enc_ctx = undefined;
        for (var _f = 0; _f < array_length(_sections); _f++) if (!_sections[_f].borrowed) save__buf_free(_sections[_f].cbuf);
        save__buf_free(_out);
        throw ("module '" + _ctx.module + "' failed to save: " + log_exception_text(_ex));
    }
    for (var _f2 = 0; _f2 < array_length(_sections); _f2++) if (!_sections[_f2].borrowed) save__buf_free(_sections[_f2].cbuf);
    return _res;
}

// =====================================================================================
// Verify (never decompresses)
// =====================================================================================

/// Parses and verifies a complete file buffer: magic, lengths, file checksum, header JSON, TOC and every
/// section checksum. Format newer than this build -> code "newer" (checked after the file checksum).
/// @returns {Struct} {ok, code: "ok"|"corrupt"|"newer", reason, header, toc, sec_base, size, fmt}
function save__verify_buf(_buf) {
    var _r = { ok: false, code: "corrupt", reason: "", header: undefined, toc: undefined, sec_base: 0, size: 0, fmt: 0 };
    var _size = buffer_get_size(_buf);
    _r.size = _size;
    if (_size < SAVE_FIXED_BYTES) { _r.reason = "too short (" + string(_size) + " bytes)"; return _r; }
    if (save__read_text(_buf, 0, 4) != SAVE_MAGIC) { _r.reason = "bad magic (not a save file)"; return _r; }
    var _fmt = buffer_peek(_buf, 4, buffer_u16);
    _r.fmt = _fmt;
    if (_fmt == 0) { _r.reason = "bad format version 0"; return _r; }
    var _hl = buffer_peek(_buf, 6, buffer_u32);
    if (_hl < 2 || _hl > SAVE_HEADER_MAX || 10 + _hl + 8 > _size) { _r.reason = "bad header length " + string(_hl); return _r; }
    var _ppos = 10 + _hl;
    var _plen = buffer_peek(_buf, _ppos, buffer_u32);
    if (_ppos + 4 + _plen + 4 != _size) {
        _r.reason = "length mismatch (truncated or extended: " + string(_size) + " bytes, layout says "
            + string(_ppos + 8 + _plen) + ")";
        return _r;
    }
    var _stored = buffer_peek(_buf, _size - 4, buffer_u32);
    if (_stored != save__crc(_buf, 0, _size - 4)) { _r.reason = "file checksum mismatch"; return _r; }
    var _hdr = undefined;
    try { _hdr = json_parse(save__read_text(_buf, 10, _hl)); } catch (_ex) { _hdr = undefined; }
    if (_fmt > SAVE_FORMAT) {
        _r.code = "newer";
        _r.header = is_struct(_hdr) ? _hdr : undefined;
        _r.reason = "Saved with a newer version (file format v" + string(_fmt) + ", this build knows v" + string(SAVE_FORMAT) + ")";
        return _r;
    }
    if (!is_struct(_hdr)) { _r.reason = "header is not a JSON object"; return _r; }
    if (!is_numeric(_hdr[$ "save_version"])) { _r.reason = "header has no save_version"; return _r; }
    _r.header = _hdr;
    var _pstart = _ppos + 4;
    if (_plen < 4) { _r.reason = "payload too short"; return _r; }
    var _tl = buffer_peek(_buf, _pstart, buffer_u32);
    if (4 + _tl > _plen) { _r.reason = "bad TOC length " + string(_tl); return _r; }
    var _toc = undefined;
    try { _toc = json_parse(save__read_text(_buf, _pstart + 4, _tl)); } catch (_ex2) { _toc = undefined; }
    if (!is_array(_toc)) { _r.reason = "TOC is not a JSON array"; return _r; }
    var _base = _pstart + 4 + _tl;
    var _area = _plen - 4 - _tl;
    var _seen = {};
    for (var _i = 0; _i < array_length(_toc); _i++) {
        var _e = _toc[_i];
        if (!is_struct(_e) || !is_string(_e[$ "name"]) || !is_string(_e[$ "module"])
            || (_e[$ "kind"] != "json" && _e[$ "kind"] != "bin")
            || !is_numeric(_e[$ "offset"]) || !is_numeric(_e[$ "length"]) || !is_numeric(_e[$ "raw_length"]) || !is_numeric(_e[$ "crc"])) {
            _r.reason = "TOC entry " + string(_i) + " malformed";
            return _r;
        }
        if (variable_struct_exists(_seen, _e.name)) { _r.reason = "TOC: duplicate section '" + _e.name + "'"; return _r; }
        _seen[$ _e.name] = true;
        if (_e.offset < 0 || _e.length <= 0 || _e.offset + _e.length > _area) { _r.reason = "section '" + _e.name + "' out of bounds"; return _r; }
        if (save__crc(_buf, _base + _e.offset, _e.length) != _e.crc) { _r.reason = "section '" + _e.name + "' checksum mismatch"; return _r; }
    }
    _r.toc = _toc;
    _r.sec_base = _base;
    _r.ok = true;
    _r.code = "ok";
    return _r;
}

/// "" when this build can load the header's versions, else the refusal message.
function save__version_error(_header, _reg) {
    var _sv = _header[$ "save_version"];
    if (_sv > SAVE_VERSION) {
        return "Saved with a newer version (save v" + string(_sv) + ", this build knows v" + string(SAVE_VERSION) + ")";
    }
    var _mv = _header[$ "module_versions"];
    if (_reg != undefined && is_struct(_mv)) {
        var _names = variable_struct_get_names(_mv);
        array_sort(_names, true);
        for (var _i = 0; _i < array_length(_names); _i++) {
            var _m = _reg.mods[$ _names[_i]];
            var _v = _mv[$ _names[_i]];
            if (_m != undefined && is_numeric(_v) && _v > _m.version) {
                return "Saved with a newer version (module " + _names[_i] + " v" + string(_v) + ", this build knows v"
                    + string(_m.version) + ")";
            }
        }
    }
    return "";
}

/// Loads and verifies one file. _reg = undefined skips the version check (used by the writer).
/// @returns {Struct} verify result + {exists, path, buf (kept only if ok and _keep, else -1)}
function save__check_file(_path, _reg, _keep) {
    if (!file_exists(_path)) {
        return { ok: false, code: "missing", reason: "missing", exists: false, path: _path, buf: -1, header: undefined, size: 0 };
    }
    var _buf = -1;
    try { _buf = buffer_load(_path); } catch (_ex) { _buf = -1; }
    _buf = save__buf_track(_buf);
    if (is_numeric(_buf) && _buf < 0) {
        return { ok: false, code: "corrupt", reason: "unreadable", exists: true, path: _path, buf: -1, header: undefined, size: 0 };
    }
    var _r = save__verify_buf(_buf);
    _r.exists = true;
    _r.path = _path;
    if (_r.ok && _reg != undefined) {
        var _ve = save__version_error(_r.header, _reg);
        if (_ve != "") { _r.ok = false; _r.code = "newer"; _r.reason = _ve; }
    }
    if (_r.ok && _keep) _r.buf = _buf;
    else { _r.buf = -1; save__buf_free(_buf); }
    return _r;
}

/// Load candidates: base.sav, then a verified base.tmp (interrupted save), then base.bak. A file saved by a
/// newer build stops the search (refused, never falls back to an older file).
/// @returns {Struct} {ok, code: "ok"|"empty"|"corrupt"|"newer", reason, which (".sav"|".tmp"|".bak"), res}
function save__pick(_base, _reg, _keep) {
    var _exts = [".sav", ".tmp", ".bak"];
    var _notes = [];
    var _any = false;
    for (var _i = 0; _i < 3; _i++) {
        var _r = save__check_file(_base + _exts[_i], _reg, _keep);
        if (_r.code == "missing") continue;
        _any = true;
        if (_r.code == "newer") return { ok: false, code: "newer", reason: _r.reason, which: _exts[_i], res: _r };
        if (_r.ok) return { ok: true, code: "ok", reason: util_str_join(_notes, "; "), which: _exts[_i], res: _r };
        array_push(_notes, _exts[_i] + ": " + _r.reason);
    }
    if (!_any) return { ok: false, code: "empty", reason: "empty", which: "", res: undefined };
    return { ok: false, code: "corrupt", reason: "corrupted (" + util_str_join(_notes, "; ") + ")", which: "", res: undefined };
}

/// @function save_read_header(path)
/// @description Reads ONLY the fixed prefix and the header JSON (buffer_load_partial): no checksum, no TOC, no
///              decompression. Used by slot lists. Validity needs save__check_file.
/// @returns {Struct} {ok, header, reason}
function save_read_header(_path) {
    var _r = { ok: false, header: undefined, reason: "" };
    if (!file_exists(_path)) { _r.reason = "missing"; return _r; }
    var _b = save__buf_create(10, buffer_fixed);
    var _hb = -1;
    try {
        buffer_fill(_b, 0, buffer_u8, 0, 10);
        buffer_load_partial(_b, _path, 0, 10, 0);
        var _hl = buffer_peek(_b, 6, buffer_u32);
        if (save__read_text(_b, 0, 4) != SAVE_MAGIC) _r.reason = "bad magic";
        else if (_hl < 2 || _hl > SAVE_HEADER_MAX) _r.reason = "bad header length";
        else {
            _hb = save__buf_create(_hl, buffer_fixed);
            buffer_fill(_hb, 0, buffer_u8, 0, _hl);
            buffer_load_partial(_hb, _path, 10, _hl, 0);
            var _h = json_parse(save__read_text(_hb, 0, _hl));
            if (is_struct(_h)) { _r.header = _h; _r.ok = true; } else _r.reason = "header is not a JSON object";
        }
    } catch (_ex) {
        _r.ok = false;
        _r.reason = "unreadable header: " + log_exception_text(_ex);
    }
    save__buf_free(_hb);
    save__buf_free(_b);
    return _r;
}

// =====================================================================================
// Atomic write
// =====================================================================================

/// Stages: 0 complete an interrupted save (.sav missing + verified .tmp -> .sav), 1 .tmp written,
/// 2 .tmp read back and verified, 3 old .bak deleted (only when .sav verifies) or corrupt .sav moved to .corrupt
/// (the existing .bak is kept), 4 .sav renamed to .bak, 5 .tmp renamed to .sav. _crash = n stops after stage n.
/// A verified file exists after every stage; a verified .bak is deleted only while two verified newer copies exist.
/// @returns {Struct} {ok, stage, reason, note}
function save__write_atomic(_base, _buf, _size, _crash) {
    var _sav = _base + ".sav";
    var _tmp = _base + ".tmp";
    var _bak = _base + ".bak";
    var _cor = _base + ".corrupt";
    var _r = { ok: false, stage: 0, reason: "", note: "" };
    var _dir = filename_dir(_sav);
    if (!directory_exists(_dir)) directory_create(_dir);
    // stage 0: an earlier save was interrupted after its .sav was moved away -> finish it first
    if (!file_exists(_sav) && file_exists(_tmp)) {
        var _c0 = save__check_file(_tmp, undefined, false);
        if (_c0.ok && file_rename(_tmp, _sav)) _r.note = "completed an interrupted save from .tmp; ";
    }
    // stage 1: write the temp file
    try {
        if (file_exists(_tmp)) file_delete(_tmp);
        buffer_save_ext(_buf, _tmp, 0, _size);
    } catch (_ex) {
        if (file_exists(_tmp)) file_delete(_tmp);
        _r.reason = "cannot write " + filename_name(_tmp) + ": " + log_exception_text(_ex);
        return _r;
    }
    _r.stage = 1;
    if (_crash == 1) { _r.reason = "simulated crash after stage 1 (temp written)"; return _r; }
    // stage 2: read it back and verify everything (disk full / short write shows up here)
    var _chk = save__check_file(_tmp, undefined, false);
    if (!_chk.ok || _chk.size != _size) {
        if (file_exists(_tmp)) file_delete(_tmp);   // unverified junk; the old files are untouched
        _r.reason = "temp file failed verification (" + (_chk.ok ? "size " + string(_chk.size) + " != " + string(_size) : _chk.reason)
            + ") - disk full?";
        return _r;
    }
    _r.stage = 2;
    if (_crash == 2) { _r.reason = "simulated crash after stage 2 (temp verified)"; return _r; }
    // stage 3: make room for the rotation
    var _sav_ok = false;
    if (file_exists(_sav)) {
        var _cs = save__check_file(_sav, undefined, false);
        _sav_ok = _cs.ok || _cs.code == "newer";
        if (_sav_ok) {
            if (file_exists(_bak)) file_delete(_bak);
            if (file_exists(_bak)) { _r.reason = "cannot delete old " + filename_name(_bak); return _r; }
        } else {
            if (file_exists(_cor)) file_delete(_cor);
            if (!file_rename(_sav, _cor)) file_delete(_sav);
            _r.note += "previous .sav was corrupt (" + _cs.reason + "): moved to .corrupt, .bak kept; ";
            log_warn("save", filename_name(_sav) + " was corrupt (" + _cs.reason + "): moved to " + filename_name(_cor) + ", backup kept");
        }
    }
    _r.stage = 3;
    if (_crash == 3) { _r.reason = "simulated crash after stage 3 (old backup removed)"; return _r; }
    // stage 4: the verified .sav becomes the backup
    if (_sav_ok && !file_rename(_sav, _bak)) { _r.reason = "cannot rename .sav to .bak"; return _r; }
    _r.stage = 4;
    if (_crash == 4) { _r.reason = "simulated crash after stage 4 (.sav moved to .bak)"; return _r; }
    // stage 5: the verified temp file becomes the save
    if (!file_rename(_tmp, _sav)) { _r.reason = "cannot rename .tmp to .sav (the verified .tmp is kept and loads)"; return _r; }
    _r.stage = 5;
    _r.ok = true;
    return _r;
}

// =====================================================================================
// Two-phase load
// =====================================================================================

/// Phase 1: parse every section, run the global then the per-module migrations into temporaries. Touches NO game
/// state. Unknown modules are copied raw (pass-through). Always returns; on failure p.ok = false and every
/// temporary buffer is already freed.
/// @returns {Struct} {ok, err, header, by_name: {module: {version, data, bufs}}, unknown: [], absent: []}
function save__decode(_res, _reg) {
    var _p = { ok: false, err: "", header: undefined, by_name: {}, unknown: [], absent: [], owned: [] };
    try {
        var _order = save__reg_order(_reg);
        if (_order == undefined) throw ("module order invalid: " + _reg.order_err);
        var _buf = _res.buf;
        var _hdr = util_deep_copy(_res.header);
        var _mv = is_struct(_hdr[$ "module_versions"]) ? _hdr.module_versions : {};
        var _file = { header: _hdr, mods: {} };
        var _toc = _res.toc;
        // group sections by module
        var _groups = {};
        var _gnames = [];
        for (var _i = 0; _i < array_length(_toc); _i++) {
            var _e = _toc[_i];
            if (!variable_struct_exists(_groups, _e.module)) { _groups[$ _e.module] = []; array_push(_gnames, _e.module); }
            array_push(_groups[$ _e.module], _e);
        }
        for (var _g = 0; _g < array_length(_gnames); _g++) {
            var _mod = _gnames[_g];
            var _ents = _groups[$ _mod];
            var _ver = is_numeric(_mv[$ _mod]) ? _mv[$ _mod] : 1;
            if (!variable_struct_exists(_reg.mods, _mod)) {
                for (var _u = 0; _u < array_length(_ents); _u++) {
                    var _ue = _ents[_u];
                    var _cb = save__buf_create(_ue.length, buffer_fixed);
                    buffer_copy(_buf, _res.sec_base + _ue.offset, _ue.length, _cb, 0);
                    array_push(_p.unknown, { name: _ue.name, module: _mod, kind: _ue.kind, raw_length: _ue.raw_length,
                        crc: _ue.crc, version: _ver, cbuf: _cb });
                }
                log_warn("save", "module '" + _mod + "' (v" + string(_ver) + ") in this save is unknown to this build: its data is kept and written back on the next save");
                continue;
            }
            var _data = undefined;
            var _has_json = false;
            var _bufs = {};
            for (var _s = 0; _s < array_length(_ents); _s++) {
                var _se = _ents[_s];
                var _d = save__inflate(_buf, _res.sec_base + _se.offset, _se.length, _se.raw_length, _se.name);
                if (_se.kind == "json") {
                    var _txt = save__read_text(_d, 0, buffer_get_size(_d));
                    save__buf_free(_d);
                    try { _data = json_parse(_txt); } catch (_jx) { throw ("section '" + _se.name + "': invalid JSON"); }
                    _has_json = true;
                } else {
                    array_push(_p.owned, _d);
                    _bufs[$ string_delete(_se.name, 1, string_length(_mod) + 1)] = _d;
                }
            }
            if (!_has_json) throw ("module '" + _mod + "' has no data section");
            _file.mods[$ _mod] = { version: _ver, data: _data, bufs: _bufs };
        }
        // global migrations (SAVE_VERSION)
        var _sv = floor(_hdr.save_version);
        if (_sv < 0) throw ("bad save_version " + string(_sv));
        while (_sv < SAVE_VERSION) {
            var _gm = (_sv < array_length(global.__save.migrations)) ? global.__save.migrations[_sv] : undefined;
            if (!is_callable(_gm)) throw ("no global migration from save v" + string(_sv));
            try { _gm(_file); } catch (_gx) { throw ("global migration v" + string(_sv) + " -> v" + string(_sv + 1) + " failed: " + log_exception_text(_gx)); }
            _sv += 1;
            _hdr.save_version = _sv;
        }
        // per-module migrations
        var _mnames = variable_struct_get_names(_file.mods);
        for (var _k = 0; _k < array_length(_mnames); _k++) {
            var _mn = _mnames[_k];
            var _fm = _file.mods[$ _mn];
            var _rm = _reg.mods[$ _mn];
            var _v = floor(_fm.version);
            if (_v > _rm.version) throw ("Saved with a newer version (module " + _mn + " v" + string(_v) + ", this build knows v" + string(_rm.version) + ")");
            while (_v < _rm.version) {
                if (!is_callable(_rm.migrate_fn)) throw ("module " + _mn + ": no migration from v" + string(_v));
                try { _fm.data = _rm.migrate_fn(_fm.data, _v, _fm.bufs); }
                catch (_mx) { throw ("module " + _mn + ": migration v" + string(_v) + " -> v" + string(_v + 1) + " failed: " + log_exception_text(_mx)); }
                _v += 1;
            }
            _fm.version = _v;
            _p.by_name[$ _mn] = _fm;
        }
        for (var _o = 0; _o < array_length(_order); _o++) {
            if (!variable_struct_exists(_p.by_name, _order[_o].name)) array_push(_p.absent, _order[_o].name);
        }
        _p.header = _hdr;
        _p.ok = true;
    } catch (_ex) {
        _p.err = log_exception_text(_ex);
        save__decode_free(_p);
    }
    return _p;
}

/// Frees every temporary of a phase-1 result (the unknown list too, unless it was handed over).
function save__decode_free(_p) {
    for (var _i = 0; _i < array_length(_p.owned); _i++) save__buf_free(_p.owned[_i]);
    _p.owned = [];
    save__unknown_free(_p.unknown);
    _p.unknown = [];
}

/// Phase 2: session (if _set_session) then every module's load_fn in load order (absent -> load_fn(undefined, {})),
/// then the fix-ups. Throws "module 'x' load failed: ..." on the first error (the caller returns to MENU).
function save__apply(_p, _reg, _set_session) {
    var _order = save__reg_order(_reg);
    if (_order == undefined) throw ("module order invalid: " + _reg.order_err);
    if (_set_session) {
        var _h = _p.header;
        global.__save.session = {
            active: true,
            world_seed: is_numeric(_h[$ "world_seed"]) ? _h.world_seed : 0,
            difficulty: is_string(_h[$ "difficulty"]) ? _h.difficulty : "normal",
            mode: is_string(_h[$ "mode"]) ? _h.mode : "normal",
            playtime_s: is_numeric(_h[$ "playtime_s"]) ? _h.playtime_s : 0
        };
    }
    for (var _i = 0; _i < array_length(_order); _i++) {
        var _m = _order[_i];
        var _e = _p.by_name[$ _m.name];
        try {
            if (_e == undefined) _m.load_fn(undefined, {});
            else _m.load_fn(_e.data, _e.bufs);
        } catch (_ex) {
            throw ("module '" + _m.name + "' load failed: " + log_exception_text(_ex));
        }
    }
    for (var _f = 0; _f < array_length(_order); _f++) {
        var _fx = _reg.fixups[$ _order[_f].name];
        if (_fx == undefined) continue;
        try { _fx(); } catch (_ex2) { throw ("module '" + _order[_f].name + "' fix-up failed: " + log_exception_text(_ex2)); }
    }
}

// =====================================================================================
// Slots and the public save / load API
// =====================================================================================

/// @function save_slot_normalize(slot)
/// @returns {String} "1" | "2" | "3" | "auto", or "" if invalid
function save_slot_normalize(_slot) {
    var _s = string_lower(string_trim(string(_slot)));
    if (_s == "1" || _s == "2" || _s == "3" || _s == "auto") return _s;
    return "";
}

/// @function save_slot_base(slot)
/// @returns {String} Absolute path without extension (".../saves/slot1", ".../saves/auto")
function save_slot_base(_slot) {
    return game_save_id + SAVE_DIR_REL + ((_slot == "auto") ? "auto" : "slot" + _slot);
}

/// @function save_slot_ids()
/// @returns {Array<String>} ["1", "2", "3", "auto"]
function save_slot_ids() {
    return ["1", "2", "3", "auto"];
}

/// @function save_slot_info(slot)
/// @description Slot-list read (Step 17 UI): header only, no checksum, no decompression.
/// @returns {Struct} {slot, ok, header, reason, file}
function save_slot_info(_slot) {
    var _base = save_slot_base(_slot);
    var _exts = [".sav", ".tmp", ".bak"];
    for (var _i = 0; _i < 3; _i++) {
        var _r = save_read_header(_base + _exts[_i]);
        if (_r.ok) return { slot: _slot, ok: true, header: _r.header, reason: "", file: _exts[_i] };
        if (_r.reason != "missing") return { slot: _slot, ok: false, header: undefined, reason: _r.reason, file: _exts[_i] };
    }
    return { slot: _slot, ok: false, header: undefined, reason: "empty", file: "" };
}

/// @function save_slot_check(slot)
/// @description Step 17 part B (slot screens, Continue): full validity check of a slot like a load would do it
///              (.sav, else .tmp, else .bak; checksums verified, nothing decompressed into the game, nothing changed).
///              code: "ok" | "empty" | "corrupt" | "newer". header: the valid file's header, else the readable header
///              of the damaged file if any (display only), else undefined.
/// @returns {Struct} {slot, code, ok, header, reason, which}
function save_slot_check(_slot) {
    var _sl = save_slot_normalize(_slot);
    if (_sl == "") return { slot: string(_slot), code: "empty", ok: false, header: undefined, reason: "bad slot", which: "" };
    var _pk = save__pick(save_slot_base(_sl), global.__save.reg, false);
    var _h = undefined;
    if (_pk.res != undefined && is_struct(_pk.res[$ "header"])) _h = _pk.res.header;
    if (_h == undefined && _pk.code != "empty") {
        var _info = save_slot_info(_sl);
        if (_info.ok) _h = _info.header;
    }
    return { slot: _sl, code: _pk.code, ok: _pk.ok, header: _h, reason: _pk.reason, which: _pk.which };
}

/// @function save_request(slot, [reason])
/// @description Queues a save; it runs at the end of this Step (after the event flush), never mid-update.
/// @returns {Bool} True if queued
function save_request(_slot, _reason = "manual") {
    var _S = global.__save;
    var _sl = save_slot_normalize(_slot);
    if (_sl == "") { log_error("save", "save: bad slot '" + string(_slot) + "' (1, 2, 3 or auto)"); return false; }
    var _why = save_can_save();
    if (_why != "") {
        log_warn("save", "save to slot " + _sl + " refused: " + _why);
        save__emit_failed(_sl, _why);
        return false;
    }
    for (var _i = 0; _i < array_length(_S.queue); _i++) if (_S.queue[_i].slot == _sl) return true;   // already queued
    array_push(_S.queue, { slot: _sl, reason: _reason });
    _S.pending = true;
    return true;
}

/// @function save_load_request(slot)
/// @description Queues a load (end of this Step). A later request replaces an earlier one.
/// @returns {Bool}
function save_load_request(_slot) {
    var _S = global.__save;
    var _sl = save_slot_normalize(_slot);
    if (_sl == "") { log_error("save", "load: bad slot '" + string(_slot) + "' (1, 2, 3 or auto)"); return false; }
    if (_S.busy) { log_warn("save", "load refused: a save or load is running"); return false; }
    _S.load_req = _sl;
    _S.pending = true;
    return true;
}

/// @function save_load_pending()
/// @description Step 17 part B: true while a load is queued (it runs at the end of this Step in save_process).
/// @returns {Bool}
function save_load_pending() {
    return global.__save.load_req != undefined;
}

/// @function save_autosave_request(reason)
/// @description Autosave triggers (timer; shrine activation TODO(step-29), town entry TODO(step-71), rest
///              TODO(step-71)). Never during combat: deferred until the combat flag clears.
///              TODO(step-82): Ironman/Hardcore rules.
/// @returns {Bool} True if queued
function save_autosave_request(_reason) {
    var _S = global.__save;
    if (!_S.session.active) return false;
    if (save_in_combat()) {
        if (!_S.auto_deferred) log_debug("save", "autosave (" + _reason + ") deferred: in combat");
        _S.auto_deferred = true;
        return false;
    }
    if (save_can_save() != "") return false;
    return save_request("auto", "auto:" + _reason);
}

/// @function save_quicksave()
/// @description F5: saves to the current slot (last manual slot saved or loaded, default 1). TODO(step-82): off in Ironman.
/// @returns {Bool} True if queued
function save_quicksave() {
    var _sl = global.__save.current_slot;
    log_info("save", "quicksave -> slot " + _sl);
    return save_request(_sl, "quick");
}

/// @function save_quickload()
/// @description F9: loads the current slot.
/// @returns {Bool} True if queued
function save_quickload() {
    var _sl = global.__save.current_slot;
    log_info("save", "quickload <- slot " + _sl);
    return save_load_request(_sl);
}

/// @function save_continue()
/// @description "Continue": queues a load of the newest valid slot by header timestamp (autosave included);
///              corrupt or newer-version slots are skipped with a log line.
/// @returns {String} The slot queued, or "" if none
function save_continue() {
    var _S = global.__save;
    var _best = "";
    var _best_ts = -1;
    var _best_dt = -1;
    var _ids = save_slot_ids();
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _pk = save__pick(save_slot_base(_ids[_i]), _S.reg, false);
        if (_pk.code == "empty") continue;
        if (!_pk.ok) { log_info("save", "continue: slot " + _ids[_i] + " skipped (" + _pk.reason + ")"); continue; }
        var _h = _pk.res.header;
        var _ts = is_numeric(_h[$ "timestamp_s"]) ? _h.timestamp_s : 0;
        var _dt = is_numeric(_h[$ "timestamp"]) ? _h.timestamp : 0;
        if (_ts > _best_ts || (_ts == _best_ts && _dt > _best_dt)) { _best = _ids[_i]; _best_ts = _ts; _best_dt = _dt; }
    }
    if (_best == "") { log_warn("save", "continue: no valid save found"); return ""; }
    log_info("save", "continue: newest valid save is slot " + _best);
    save_load_request(_best);
    return _best;
}

/// Header for a new file (module_versions is filled by save__encode).
function save__header_build(_slot) {
    var _sess = global.__save.session;
    var _dt = date_current_datetime();
    return {
        save_version: SAVE_VERSION,
        game_version: GM_version,
        slot: _slot,
        timestamp: _dt,
        timestamp_s: save__unix_seconds(_dt),
        timestamp_iso: save__iso(_dt),
        playtime_s: floor(_sess.playtime_s),
        level: save__provide("level", 1),
        hero_name: save__provide("hero_name", ""),       // Step 17 part B (slot lists); "" = unknown / old save
        location: save__provide("location", "test"),
        difficulty: _sess.difficulty,
        mode: _sess.mode,
        world_seed: _sess.world_seed,
        terrain_id: save__provide("terrain_id", "none"),
        module_versions: {}
    };
}

/// Whole seconds since 1970-01-01 (local wall clock) from a GameMaker datetime (days since 1899-12-30; 1970-01-01 =
/// day 25569). Pure arithmetic: date_create_datetime(1970, ...) throws "invalid date conversion" in time zones
/// east of UTC (found on the first run, 2026-12-04). Only used as a sort key.
function save__unix_seconds(_dt) {
    return max(0, round((_dt - 25569) * 86400));
}

/// ISO-8601 local time "YYYY-MM-DDTHH:MM:SS".
function save__iso(_dt) {
    return string(date_get_year(_dt)) + "-" + util_str_pad_left(string(date_get_month(_dt)), 2, "0")
        + "-" + util_str_pad_left(string(date_get_day(_dt)), 2, "0")
        + "T" + util_str_pad_left(string(date_get_hour(_dt)), 2, "0")
        + ":" + util_str_pad_left(string(date_get_minute(_dt)), 2, "0")
        + ":" + util_str_pad_left(string(date_get_second(_dt)), 2, "0");
}

/// @function save_format_playtime(seconds)
/// @returns {String} "H:MM:SS"
function save_format_playtime(_s) {
    var _t = max(0, floor(_s));
    return string(_t div 3600) + ":" + util_str_pad_left(string((_t div 60) mod 60), 2, "0") + ":"
        + util_str_pad_left(string(_t mod 60), 2, "0");
}

function save__emit_failed(_slot, _reason) {
    var _p = evt_scratch();
    _p.slot = _slot;
    _p.reason = _reason;
    evt_emit("save_failed", _p);
}

function save__emit_finished(_slot, _ok, _ms) {
    var _p = evt_scratch();
    _p.slot = _slot;
    _p.ok = _ok;
    _p.ms = _ms;
    evt_emit("save_finished", _p);
}

/// Executes one queued save (end of Step).
function save__do_save(_slot, _reason) {
    var _S = global.__save;
    var _why = save_can_save();
    if (_why != "") { log_warn("save", "save to slot " + _slot + " dropped: " + _why); save__emit_failed(_slot, _why); return false; }
    if (_reason != "" && string_pos("auto", _reason) == 1 && save_in_combat()) {
        _S.auto_deferred = true;
        log_debug("save", "autosave deferred: in combat");
        return false;
    }
    _S.busy = true;
    var _t0 = get_timer();
    var _ps = evt_scratch();
    _ps.slot = _slot;
    evt_emit("save_started", _ps);
    var _crash = _S.crash_stage;
    _S.crash_stage = 0;
    var _enc = undefined;
    var _err = "";
    try { _enc = save__encode(_S.reg, save__header_build(_slot), _S.unknown); }
    catch (_ex) { _err = log_exception_text(_ex); }
    var _t1 = get_timer();
    var _w = { ok: false, reason: _err, note: "", stage: 0 };
    if (_enc != undefined) {
        _w = save__write_atomic(save_slot_base(_slot), _enc.buf, _enc.size, _crash);
        save__buf_free(_enc.buf);
    }
    var _ms = (get_timer() - _t0) / 1000;
    _S.busy = false;
    if (_w.ok) {
        _S.autosave_left = _S.autosave_s;
        if (_slot != "auto") _S.current_slot = _slot;
        var _line = "saved slot " + _slot + " (" + _reason + "): " + string_format(_enc.size / 1024, 1, 1) + " KiB file, payload "
            + string_format(_enc.payload_len / 1024, 1, 1) + " KiB, " + string(_enc.sections) + " sections (json "
            + string(_enc.json_bytes) + " B, bin " + string(_enc.bin_bytes) + " B raw), " + string_format(_ms, 1, 2)
            + " ms (encode " + string_format((_t1 - _t0) / 1000, 1, 2) + ", write+verify " + string_format(_ms - (_t1 - _t0) / 1000, 1, 2) + ")";
        if (_w.note != "") _line += " - " + _w.note;
        if (_ms > _S.budget_ms) log_warn("save", _line + " - over the " + string(_S.budget_ms) + " ms budget");
        else log_info("save", _line);
        save__emit_finished(_slot, true, _ms);
        return true;
    }
    var _msg = (_w.stage > 0 && string_pos("simulated crash", _w.reason) == 1) ? _w.reason : "save to slot " + _slot + " FAILED: " + _w.reason;
    log_error("save", _msg + " (previous save kept)");
    save__emit_failed(_slot, _w.reason);
    save__emit_finished(_slot, false, _ms);
    return false;
}

/// Executes the queued load (end of Step). Phase 1 failure: nothing changes. Phase 2 failure: back to MENU.
function save__do_load(_slot) {
    var _S = global.__save;
    var _t0 = get_timer();
    var _base = save_slot_base(_slot);
    var _pk = save__pick(_base, _S.reg, true);
    if (!_pk.ok) {
        if (_pk.code == "empty") log_warn("save", "load: slot " + _slot + " is empty");
        else if (_pk.code == "newer") log_error("save", "load of slot " + _slot + " refused: " + _pk.reason + " - the file was not modified");
        else log_error("save", "load: slot " + _slot + " is corrupted - " + _pk.reason + ". The game continues; no file was deleted");
        return false;
    }
    var _p = save__decode(_pk.res, _S.reg);
    _pk.res.buf = save__buf_free(_pk.res.buf);
    if (!_p.ok) {
        log_error("save", "load of slot " + _slot + " failed while reading (nothing changed): " + _p.err);
        return false;
    }
    if (is_callable(_S.header_check_fn)) {
        var _hw = _S.header_check_fn(_p.header);
        if (is_string(_hw) && _hw != "") {
            save__decode_free(_p);
            log_error("save", "load of slot " + _slot + " refused (nothing changed): " + _hw);
            return false;
        }
    }
    var _from = save__state_now();
    var _ret = GameState.PLAYING;
    if (DEBUG && save__is_test_scene(_from)) _ret = _from;
    _S.busy = true;
    if (is_callable(_S.state_set)) _S.state_set(GameState.LOADING);
    var _err = "";
    try { save__apply(_p, _S.reg, true); }
    catch (_ex) { _err = log_exception_text(_ex); }
    _S.busy = false;
    if (_err != "") {
        save__decode_free(_p);
        _S.session.active = false;
        _S.queue = [];
        log_error("save", "load of slot " + _slot + " failed while applying: " + _err + " - returned to MENU (never continue half-loaded)");
        if (is_callable(_S.state_set)) _S.state_set(GameState.MENU);
        return false;
    }
    save__unknown_free(_S.unknown);
    _S.unknown = _p.unknown;      // ownership moves to the live pass-through list
    _p.unknown = [];
    save__decode_free(_p);
    _S.queue = [];
    _S.auto_deferred = false;
    _S.autosave_left = _S.autosave_s;
    if (_slot != "auto") _S.current_slot = _slot;
    var _ms = (get_timer() - _t0) / 1000;
    var _from_txt = (_pk.which == ".sav") ? "" : ((_pk.which == ".bak") ? " FROM BACKUP (.bak)" : " from an interrupted save (.tmp)");
    var _line = "loaded slot " + _slot + _from_txt + " in " + string_format(_ms, 1, 2) + " ms: world seed "
        + string(_S.session.world_seed) + ", playtime " + save_format_playtime(_S.session.playtime_s)
        + ((array_length(_p.absent) > 0) ? ", defaults for " + util_str_join(_p.absent, ", ") : "");
    if (_pk.which == ".sav") log_info("save", _line); else log_warn("save", _line + " (" + _pk.reason + ")");
    if (is_callable(_S.state_set)) _S.state_set(_ret);
    var _pl = evt_scratch();
    _pl.slot = _slot;
    evt_emit("load_finished", _pl);
    return true;
}
