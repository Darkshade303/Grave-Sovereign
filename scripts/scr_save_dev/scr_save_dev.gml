// scr_save_dev (IDE folder Save) — save console commands, fault-injection tools and the DEBUG-only test_state
// module. Owner: Step 06. Reference: docs/systems/save.md ("Console").

/// @function save_register_commands()
/// @description Registers the save commands (save_init calls it). Fault tools and `save test` exist in DEBUG only.
function save_register_commands() {
    var _slot = [{ name: "slot", type: "string" }];
    con_register("save", "queue a save: save 1|2|3|auto (written at the end of this Step)", save__cmd_save, _slot);
    con_register("load", "load a slot: load 1|2|3|auto (.sav, then a verified .tmp, then .bak)", save__cmd_load, _slot);
    con_register("saves", "list slots: header info, validity, file used, read timings", save__cmd_saves);
    con_register("save verify", "verify every file of a slot (.sav/.tmp/.bak/.corrupt), no decompression",
        save__cmd_verify, _slot);
    con_register("continue", "load the newest valid slot by timestamp (autosave included)", save__cmd_continue);
    con_register("newgame", "start a new game: newgame [seed 1..2147483647] (no seed = random)", save__cmd_newgame,
        [{ name: "seed", type: "int", optional: true, def: 0 }]);
    con_register("save autosave", "show or set the autosave interval in seconds (0 = off)", save__cmd_autosave,
        [{ name: "seconds", type: "float", optional: true, def: -1 }]);
    con_register("save modules", "list registered save modules in load order + pass-through modules",
        save__cmd_modules);
    if (!DEBUG) return;
    con_register("save corrupt", "flip one byte of a slot file: save corrupt <slot> [sav|bak|tmp]", save__cmd_corrupt,
        [{ name: "slot", type: "string" }, { name: "file", type: "string", optional: true, def: "sav" }]);
    con_register("save crash", "fault injection: the next save stops after stage 1..4 (0 = off)", save__cmd_crash,
        [{ name: "stage", type: "int" }]);
    con_register("save future", "rewrite a slot's header to claim a newer save version", save__cmd_future, _slot);
    con_register("save combat", "dev combat flag (autosaves wait while on): save combat on|off", save__cmd_combat,
        [{ name: "on", type: "bool", optional: true, def: undefined }]);
    con_register("save test", "test_state: set <n> | show | rng | failload on|off | module on|off", save__cmd_test,
        [{ name: "action", type: "string" }, { name: "value", type: "string", optional: true, def: "" }]);
    save__test_module_register();
}

// ------------------------------------------------------------------------------------- commands

function save__cmd_save(_a) {
    var _sl = save_slot_normalize(_a.slot);
    if (_sl == "") { con_error("save: slot must be 1, 2, 3 or auto"); return; }
    var _why = save_can_save();
    if (_why != "") { con_error("save refused: " + _why); return; }
    if (save_request(_sl, "console")) con_ok("save to slot " + _sl + " queued (result in the log line below)");
}

function save__cmd_load(_a) {
    var _sl = save_slot_normalize(_a.slot);
    if (_sl == "") { con_error("load: slot must be 1, 2, 3 or auto"); return; }
    if (save_load_request(_sl)) con_ok("load of slot " + _sl + " queued (result in the log line below)");
}

function save__cmd_continue(_a) {
    var _sl = save_continue();
    if (_sl == "") con_warn("continue: no valid save"); else con_ok("continue: loading slot " + _sl);
}

function save__cmd_newgame(_a) {
    if (_a.seed != 0 && (_a.seed < 1 || _a.seed > SAVE_SEED_MAX)) { con_error("newgame: seed must be 1.." + string(SAVE_SEED_MAX)); return; }
    var _ws = save_new_game(_a.seed);
    var _S = global.__save;
    var _st = save__state_now();
    var _scene = DEBUG && (_st == GameState.RENDER_TEST || _st == GameState.ART_TEST);
    if (!_scene && _st != GameState.PLAYING && is_callable(_S.state_set)) _S.state_set(GameState.PLAYING);
    con_ok("new game: world seed " + string(_ws) + ((_a.seed != 0) ? " (typed)" : " (random)")
        + ", state " + util_state_name(save__state_now()));
}

function save__cmd_autosave(_a) {
    var _S = global.__save;
    if (_a.seconds >= 0) {
        _S.autosave_s = _a.seconds;
        _S.autosave_left = _a.seconds;
        con_ok("autosave interval " + string(_a.seconds) + " s" + ((_a.seconds == 0) ? " (off)" : ""));
        return;
    }
    con_print("autosave interval " + string(_S.autosave_s) + " s, next in " + string_format(max(0, _S.autosave_left), 1, 1)
        + " s, combat " + (save_in_combat() ? "ON (autosave waits)" : "off") + (_S.auto_deferred ? ", one deferred" : ""));
}

function save__cmd_modules(_a) {
    var _S = global.__save;
    var _o = save__reg_order(_S.reg);
    if (_o == undefined) { con_error("module order invalid: " + _S.reg.order_err); return; }
    for (var _i = 0; _i < array_length(_o); _i++) {
        var _m = _o[_i];
        con_print("  " + string(_m.order) + "  " + _m.name + " v" + string(_m.version)
            + ((array_length(_m.after) > 0) ? " (after " + util_str_join(_m.after, ", ") + ")" : ""));
    }
    for (var _u = 0; _u < array_length(_S.unknown); _u++) {
        con_print("  pass-through: " + _S.unknown[_u].name + " (" + _S.unknown[_u].kind + ", v" + string(_S.unknown[_u].version) + ")", ConLine.WARN);
    }
}

/// One line per slot: header (header-only read, timed) + validity (full verify without decompression, timed).
function save__cmd_saves(_a) {
    var _S = global.__save;
    var _ids = save_slot_ids();
    con_print("slots (" + game_save_id + SAVE_DIR_REL + "), session: " + (_S.session.active
        ? "seed " + string(_S.session.world_seed) + ", playtime " + save_format_playtime(_S.session.playtime_s)
        : "no game"));
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _sl = _ids[_i];
        var _t0 = get_timer();
        var _info = save_slot_info(_sl);
        var _t1 = get_timer();
        var _pk = save__pick(save_slot_base(_sl), _S.reg, false);
        var _t2 = get_timer();
        var _name = (_sl == "auto") ? "auto  " : "slot " + _sl;
        if (_pk.code == "empty") { con_print(_name + "  empty"); continue; }
        var _h = _info.ok ? _info.header : ((_pk.res != undefined) ? _pk.res.header : undefined);
        var _status = "";
        var _kind = ConLine.INFO;
        if (_pk.ok) _status = "OK " + _pk.which + ((_pk.which != ".sav") ? " (" + _pk.reason + ")" : "");
        else if (_pk.code == "newer") { _status = "NEWER VERSION"; _kind = ConLine.WARN; }
        else { _status = "CORRUPTED"; _kind = ConLine.ERROR; }
        if (_pk.ok && _pk.which != ".sav") _kind = ConLine.WARN;
        var _txt = _name + "  " + _status;
        if (is_struct(_h)) {
            _txt += "  lvl " + string(_h[$ "level"] ?? "?") + "  " + string(_h[$ "location"] ?? "?")
                + "  " + save_format_playtime(_h[$ "playtime_s"] ?? 0) + "  " + string(_h[$ "timestamp_iso"] ?? "?")
                + "  seed " + string(_h[$ "world_seed"] ?? "?") + "  v" + string(_h[$ "save_version"] ?? "?");
        }
        if (_pk.res != undefined && _pk.res[$ "size"] != undefined) _txt += "  " + string_format(_pk.res.size / 1024, 1, 1) + " KiB";
        _txt += "  [header " + string_format((_t1 - _t0) / 1000, 1, 2) + " ms, verify " + string_format((_t2 - _t1) / 1000, 1, 2) + " ms]";
        con_print(_txt, _kind);
        if (!_pk.ok && _pk.code != "empty") con_print("    " + _pk.reason, _kind);
    }
}

function save__cmd_verify(_a) {
    var _sl = save_slot_normalize(_a.slot);
    if (_sl == "") { con_error("save verify: slot must be 1, 2, 3 or auto"); return; }
    var _base = save_slot_base(_sl);
    var _exts = [".sav", ".tmp", ".bak", ".corrupt"];
    for (var _i = 0; _i < 4; _i++) {
        var _r = save__check_file(_base + _exts[_i], global.__save.reg, false);
        var _fn = filename_name(_base + _exts[_i]);
        if (_r.code == "missing") { con_print("  " + _fn + ": missing", ConLine.DBG); continue; }
        var _h = _r.header;
        var _hs = is_struct(_h) ? "  (save v" + string(_h[$ "save_version"] ?? "?") + ", slot " + string(_h[$ "slot"] ?? "?")
            + ", " + string(_h[$ "timestamp_iso"] ?? "?") + ", seed " + string(_h[$ "world_seed"] ?? "?") + ")" : "";
        if (_r.ok) con_ok("  " + _fn + ": OK, " + string(_r.size) + " bytes, " + string(array_length(_r.toc)) + " sections" + _hs);
        else if (_r.code == "newer") con_warn("  " + _fn + ": " + _r.reason + _hs);
        else con_error("  " + _fn + ": CORRUPT - " + _r.reason);
    }
}

function save__cmd_corrupt(_a) {
    var _sl = save_slot_normalize(_a.slot);
    var _f = string_lower(_a.file);
    if (_sl == "" || (_f != "sav" && _f != "bak" && _f != "tmp")) { con_error("usage: save corrupt <1|2|3|auto> [sav|bak|tmp]"); return; }
    var _path = save_slot_base(_sl) + "." + _f;
    if (!file_exists(_path)) { con_error("save corrupt: " + filename_name(_path) + " does not exist"); return; }
    var _b = save__buf_track(buffer_load(_path));
    if (is_numeric(_b) && _b < 0) { con_error("save corrupt: cannot read " + filename_name(_path)); return; }
    var _size = buffer_get_size(_b);
    var _off = _size div 2;
    buffer_poke(_b, _off, buffer_u8, buffer_peek(_b, _off, buffer_u8) ^ 0xFF);
    buffer_save_ext(_b, _path, 0, _size);
    save__buf_free(_b);
    con_ok("flipped byte " + string(_off) + " of " + filename_name(_path) + " (" + string(_size) + " bytes)");
}

function save__cmd_crash(_a) {
    if (_a.stage < 0 || _a.stage > 4) { con_error("save crash: stage 1..4 (0 = off): 1 tmp written, 2 tmp verified, 3 old bak removed, 4 sav moved to bak"); return; }
    global.__save.crash_stage = _a.stage;
    if (_a.stage == 0) con_ok("fault injection off");
    else con_ok("the next save stops after stage " + string(_a.stage) + " (simulated crash)");
}

/// Rewrites <slot>.sav with header.save_version = SAVE_VERSION + 6 and a valid checksum (payload unchanged).
function save__cmd_future(_a) {
    var _sl = save_slot_normalize(_a.slot);
    if (_sl == "") { con_error("save future: slot must be 1, 2, 3 or auto"); return; }
    var _path = save_slot_base(_sl) + ".sav";
    var _r = save__check_file(_path, undefined, true);
    if (!_r.ok) { con_error("save future: " + filename_name(_path) + " " + _r.reason); return; }
    var _buf = _r.buf;
    var _h = _r.header;
    _h.save_version = SAVE_VERSION + 6;
    var _hj = json_stringify(_h);
    var _hl = string_byte_length(_hj);
    var _old_hl = buffer_peek(_buf, 6, buffer_u32);
    var _ppos = 10 + _old_hl;
    var _plen = buffer_peek(_buf, _ppos, buffer_u32);
    var _size = SAVE_FIXED_BYTES + _hl + _plen;
    var _out = save__buf_create(_size, buffer_fixed);
    buffer_write(_out, buffer_text, SAVE_MAGIC);
    buffer_write(_out, buffer_u16, _r.fmt);
    buffer_write(_out, buffer_u32, _hl);
    buffer_write(_out, buffer_text, _hj);
    buffer_write(_out, buffer_u32, _plen);
    buffer_copy(_buf, _ppos + 4, _plen, _out, buffer_tell(_out));
    buffer_poke(_out, _size - 4, buffer_u32, save__crc(_out, 0, _size - 4));
    buffer_save_ext(_out, _path, 0, _size);
    save__buf_free(_out);
    save__buf_free(_buf);
    con_ok(filename_name(_path) + " now claims save v" + string(SAVE_VERSION + 6) + " (this build knows v" + string(SAVE_VERSION) + ")");
}

function save__cmd_combat(_a) {
    var _S = global.__save;
    _S.dev_combat = (_a.on == undefined) ? !_S.dev_combat : _a.on;
    con_ok("dev combat flag " + (_S.dev_combat ? "ON: autosaves wait" : "off"));
}

function save__cmd_test(_a) {
    var _T = global.__save_test;
    var _act = string_lower(_a.action);
    var _v = string_lower(string_trim(_a.value));
    switch (_act) {
        case "set":
            if (_v == "" || string_digits(_v) != string_replace(_v, "-", "")) { con_error("save test set <integer>"); return; }
            _T.counter = real(_v);
            con_ok("test_state counter = " + string(_T.counter));
            return;
        case "show":
            con_print("test_state counter = " + string(_T.counter) + (save_is_registered("test_state") ? "" : " (module unregistered)")
                + (_T.failload ? ", failload ON" : ""));
            return;
        case "rng":
            var _r = global.rng.world;
            var _out = [];
            for (var _i = 0; _i < 5; _i++) array_push(_out, string(rng_next(_r)));
            con_print("world stream next 5: " + util_str_join(_out, " "));
            return;
        case "failload":
            if (_v != "on" && _v != "off") { con_error("save test failload on|off"); return; }
            _T.failload = (_v == "on");
            con_ok("test_state load_fn " + (_T.failload ? "THROWS (phase 2 failure test)" : "normal"));
            return;
        case "module":
            if (_v == "off") {
                if (save_unregister("test_state")) _T.counter = 0;
                con_ok("test_state unregistered (counter reset to 0; its data in files is now unknown -> pass-through)");
            } else if (_v == "on") {
                save__test_module_register();
                con_ok("test_state registered");
            } else con_error("save test module on|off");
            return;
    }
    con_error("save test: set <n> | show | rng | failload on|off | module on|off");
}

// ------------------------------------------------------------------------------------- test_state (DEBUG only)
// Dev dummy module: one counter. v1 = {counter}; the selftests' v0 fixture used {count} (migrate_fn renames it).

function save__test_module_register() {
    if (!variable_global_exists("__save_test")) global.__save_test = { counter: 0, failload: false };
    save_register("test_state", 1, save__test_save, save__test_load, save__test_migrate, 900);
}

function save__test_save() {
    return { counter: global.__save_test.counter };
}

function save__test_load(_d, _bufs) {
    var _T = global.__save_test;
    if (_T.failload) throw ("test_state: failload is on (simulated load_fn error)");
    _T.counter = (is_struct(_d) && is_numeric(_d[$ "counter"])) ? _d.counter : 0;
}

function save__test_migrate(_d, _from, _bufs) {
    if (_from == 0 && is_struct(_d)) {
        _d.counter = is_numeric(_d[$ "count"]) ? _d.count : 0;
        if (variable_struct_exists(_d, "count")) variable_struct_remove(_d, "count");
    }
    return _d;
}
