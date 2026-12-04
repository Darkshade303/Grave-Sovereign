// scr_dev_commands (IDE folder Debug) — built-in console commands. Owner: Step 04.
// Convention (docs/DEV_GUIDE.md): every system registers its own commands from its own init; commands are
// lowercase, at most two words, help <= 80 characters, and a command that changes state prints what changed.

/// @function con_register_builtins()
/// @description Registers help, echo, clear, alias, exec, fps, scale, reload data, log *, selftest, overlay,
///              counters, rtest and pause (Step 06). Called once by obj_game after con_init.
function con_register_builtins() {
    con_register("help", "list commands, or show one command's help and usage", con__cmd_help,
        [{ name: "command", type: "string", optional: true, def: "", rest: true }]);
    con_register("echo", "print the text", con__cmd_echo,
        [{ name: "text", type: "string", optional: true, def: "", rest: true }]);
    con_register("clear", "clear the console output", con__cmd_clear);
    con_register("alias", "list aliases, show one, or set one: alias name \"line\" (\"\" removes)", con__cmd_alias,
        [{ name: "name", type: "string", optional: true, def: "" },
         { name: "line", type: "string", optional: true, def: undefined }]);
    con_register("exec", "run a script from the dev folder (one command per line, # comments)", con__cmd_exec,
        [{ name: "file", type: "string" }]);
    con_register("fps", "fps, fps_real, frame ms average / max over 120 frames, 1% low", con__cmd_fps);
    con_register("scale", "show view / window / GUI scale; scale 2|3|4 sets the windowed size", con__cmd_scale,
        [{ name: "multiple", type: "int", optional: true, def: 0 }]);
    con_register("reload data", "reload balance.json and every data type; prints rows and errors", con__cmd_reload_data);
    con_register("log tail", "print the last n log lines (default 20)", con__cmd_log_tail,
        [{ name: "n", type: "int", optional: true, def: 20 }]);
    con_register("log level", "set the minimum log level (debug|info|warn|error|default) [for one category]",
        con__cmd_log_level,
        [{ name: "level", type: "string" }, { name: "category", type: "string", optional: true, def: "" }]);
    con_register("log path", "print the log file path", con__cmd_log_path);
    con_register("log copy", "copy the last n log lines to the clipboard (default 50)", con__cmd_log_copy,
        [{ name: "n", type: "int", optional: true, def: 50 }]);
    con_register("selftest", "run all selftests, one by name, or a module prefix (selftest util)", con__cmd_selftest,
        [{ name: "filter", type: "string", optional: true, def: "" }]);
    con_register("overlay", "toggle the F3 debug overlay (or overlay on|off)", con__cmd_overlay,
        [{ name: "on", type: "bool", optional: true, def: undefined }]);
    con_register("counters", "print resource counters (alive / peak / created) and the memory estimate",
        con__cmd_counters);
    con_register("rtest", "enter or leave the Step 03 render test scene (rtest on|off)", con__cmd_rtest,
        [{ name: "on", type: "bool", optional: true, def: undefined }]);
    con_register("pause", "toggle PLAYING <-> PAUSED (pause on|off); Esc does the same in PLAYING", con__cmd_pause,
        [{ name: "on", type: "bool", optional: true, def: undefined }]);
}

function con__cmd_help(_a) {
    var _q = string_trim(_a.command);
    if (_q != "") {
        var _tk = con_tokenize(_q);
        var _r = con_resolve(_tk.tokens);
        if (_r == undefined) {
            var _al = con_alias_get(_q);
            if (_al != undefined) { con_print("alias " + _q + " = " + _al); return; }
            con_error("help: no command '" + _q + "'");
            return;
        }
        con_print(_r.cmd.name + " - " + _r.cmd.help);
        con_print(_r.cmd.usage);
        return;
    }
    var _names = con_command_names();
    con_print("commands (" + string(array_length(_names)) + "):");
    for (var _i = 0; _i < array_length(_names); _i++) {
        var _h = con_command_help(_names[_i]);
        con_print("  " + _names[_i] + " - " + _h.help);
    }
    var _al2 = con_alias_names();
    if (array_length(_al2) > 0) con_print("aliases: " + util_str_join(_al2, ", "));
    con_print("keys: ` or F2 console, F3 overlay, F11 fullscreen, Tab complete, Up/Down history, PageUp/PageDown scroll",
        ConLine.DBG);
}

function con__cmd_echo(_a) {
    con_print(_a.text);
}

function con__cmd_clear(_a) {
    con_clear();
}

function con__cmd_alias(_a) {
    if (_a.name == "") {
        var _names = con_alias_names();
        if (array_length(_names) == 0) { con_print("no aliases (alias name \"line\")"); return; }
        for (var _i = 0; _i < array_length(_names); _i++) con_print("alias " + _names[_i] + " " + con_quote(con_alias_get(_names[_i])));
        return;
    }
    if (_a.line == undefined) {
        var _cur = con_alias_get(_a.name);
        if (_cur == undefined) con_print("alias '" + _a.name + "' is not defined");
        else con_print("alias " + _a.name + " " + con_quote(_cur));
        return;
    }
    var _old = con_alias_get(_a.name);
    if (!con_alias_set(_a.name, _a.line)) return;
    if (_a.line == "") con_ok("alias " + _a.name + " removed" + (_old == undefined ? " (was not defined)" : ""));
    else con_ok("alias " + string_lower(_a.name) + " = " + _a.line + (_old != undefined ? " (was: " + _old + ")" : ""));
}

function con__cmd_exec(_a) {
    con_exec_file(_a.file, con_exec_depth() + 1);
}

function con__cmd_fps(_a) {
    var _st = dev_frame_stats();
    con_print("fps " + string(fps) + " | fps_real " + string(floor(fps_real)) + " | frame " + string_format(_st.ms_avg, 1, 2)
        + " ms avg, " + string_format(_st.ms_max, 1, 2) + " ms max (120 f) | 1% low " + string_format(_st.low1_fps, 1, 1)
        + " fps | cpu " + string_format(_st.cpu_avg, 1, 2) + " ms avg, " + string_format(_st.cpu_max, 1, 2) + " max");
}

function con__cmd_scale(_a) {
    if (_a.multiple != 0) {
        if (_a.multiple < 1 || _a.multiple > 4) {
            con_error("scale: the windowed multiple must be 1..4");
            return;
        }
        var _old = render_window_multiple();
        render_window_set_multiple(_a.multiple);
        con_ok("window multiple " + string(_old) + "x -> " + string(_a.multiple) + "x ("
            + string(VIEW_W * _a.multiple) + "x" + string(VIEW_H * _a.multiple) + ", applied next frames)");
        return;
    }
    con_print("view " + string(VIEW_W) + "x" + string(VIEW_H) + " | window " + string(render_window_w()) + "x"
        + string(render_window_h()) + (window_get_fullscreen() ? " (fullscreen)" : " (windowed " + string(render_window_multiple()) + "x)"));
    con_print("world scale " + string(render_scale()) + "x | bars " + string(render_offset_x()) + "/" + string(render_offset_y())
        + " px | gui_scale " + string(render_gui_scale()) + " | logical GUI " + string(render_gui_w()) + "x" + string(render_gui_h()));
}

function con__cmd_reload_data(_a) {
    var _e0 = log_count(LogLevel.ERROR);
    var _w0 = log_count(LogLevel.WARN);
    var _rows = data_reload_all();
    var _errs = log_count(LogLevel.ERROR) - _e0;
    var _warns = log_count(LogLevel.WARN) - _w0;
    var _msg = "reload data: " + string(_rows) + " rows, balance.json " + (data_balance_ok() ? "OK" : "FAILED")
        + ", " + string(_errs) + " errors, " + string(_warns) + " warnings";
    if (_errs > 0) con_error(_msg); else con_ok(_msg);
    con_print("read from " + data_path("data/") + " (the run copy: edit files there for a live reload, or edit the project and press F5)", ConLine.DBG);
    con_print("(values cached at boot - camera, render, sched - need a restart; input.json bindings too)", ConLine.DBG);
}

function con__cmd_log_tail(_a) {
    var _n = clamp(_a.n, 1, CON_LINES);
    var _seq = log_seq();
    for (var _s = max(0, _seq - _n); _s < _seq; _s++) {
        var _l = log_ring_line(_s);
        if (_l == undefined) continue;
        var _lv = log_ring_level(_s);
        con_print(_l, (_lv == LogLevel.ERROR) ? ConLine.ERROR : ((_lv == LogLevel.WARN) ? ConLine.WARN : ConLine.INFO));
    }
}

function con__cmd_log_level(_a) {
    var _names = ["debug", "info", "warn", "error"];
    var _ln = string_lower(_a.level);
    if (_ln == "default") {
        if (_a.category == "") { con_error("log level default needs a category"); return; }
        log_set_category_level(_a.category, -1);
        con_ok("log level for '" + _a.category + "' -> default (" + _names[log_get_min_level()] + ")");
        return;
    }
    var _lv = log_level_from_name(_ln);
    if (_lv < 0) {
        con_error("log level: unknown level '" + _a.level + "' (debug, info, warn, error, default)");
        return;
    }
    if (_a.category == "") {
        var _old = log_get_min_level();
        log_set_min_level(_lv);
        con_ok("log level " + _names[_old] + " -> " + _names[_lv]);
    } else {
        log_set_category_level(_a.category, _lv);
        con_ok("log level for '" + _a.category + "' -> " + _names[_lv]);
    }
}

function con__cmd_log_path(_a) {
    con_print(log_file_path());
}

function con__cmd_log_copy(_a) {
    log_flush();
    var _lines = log_recent(clamp(_a.n, 1, 10000));
    clipboard_set_text(util_str_join(_lines, "\r\n"));
    con_ok("copied " + string(array_length(_lines)) + " log lines to the clipboard");
}

function con__cmd_selftest(_a) {
    var _r = selftest_run(_a.filter);
    if (_r.ran == 0) {
        con_error("selftest: nothing matches '" + _a.filter + "'");
        return;
    }
    for (var _i = 0; _i < _r.failed; _i++) con_error("FAIL " + _r.failed_names[_i] + " :: " + _r.failed_msgs[_i]);
    var _msg = "SELFTEST: " + string(_r.passed) + " passed, " + string(_r.failed) + " failed (" + string_format(_r.ms / 1000, 1, 2) + " s)";
    if (_r.failed > 0) con_error(_msg); else con_ok(_msg);
}

function con__cmd_overlay(_a) {
    var _on = (_a.on == undefined) ? !dev_overlay_visible() : _a.on;
    dev_overlay_set(_on);
    con_ok("overlay " + (_on ? "on" : "off"));
}

function con__cmd_counters(_a) {
    for (var _k = 0; _k < DevRes.COUNT; _k++) {
        con_print(string_format(dev_count_alive(_k), 4, 0) + " alive " + string_format(dev_count_peak(_k), 4, 0) + " peak "
            + string_format(dev_count_created(_k), 6, 0) + " created  " + dev_count_name(_k));
    }
    var _m = dev_mem_estimate();
    con_print("memory estimate " + string(_m.total) + " bytes (buffers " + string(_m.buffers) + ", surfaces " + string(_m.surfaces)
        + ", sprites " + string(_m.sprites) + ") | gc objects " + (_m.gc_objects >= 0 ? string(_m.gc_objects) : "n/a"));
}

function con__cmd_rtest(_a) {
    if (!instance_exists(obj_game)) { con_error("rtest: obj_game missing"); return; }
    var _in = (obj_game.state == GameState.RENDER_TEST);
    var _on = (_a.on == undefined) ? !_in : _a.on;
    if (_on == _in) { con_print("render test already " + (_in ? "on" : "off")); return; }
    with (obj_game) state_change(_on ? GameState.RENDER_TEST : GameState.MENU);
    con_ok("render test " + (_on ? "on" : "off (state MENU)"));
}

function con__cmd_pause(_a) {
    if (!instance_exists(obj_game)) { con_error("pause: obj_game missing"); return; }
    var _st = obj_game.state;
    if (_st != GameState.PLAYING && _st != GameState.PAUSED) { con_error("pause: only in PLAYING or PAUSED (state " + util_state_name(_st) + "; try newgame)"); return; }
    var _paused = (_st == GameState.PAUSED);
    var _want = (_a.on == undefined) ? !_paused : _a.on;
    if (_want == _paused) { con_print("already " + (_paused ? "paused" : "playing")); return; }
    with (obj_game) state_change(_want ? GameState.PAUSED : GameState.PLAYING);
    con_ok(_want ? "PAUSED (playtime and autosave timer stopped)" : "PLAYING");
}
