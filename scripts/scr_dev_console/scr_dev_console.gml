// scr_dev_console (IDE folder Debug) — developer console: command registry, parser, aliases, exec scripts,
// history, Tab completion, output ring and the GUI panel. Owner: Step 04. Docs: docs/systems/dev_tools.md.
// The registry and con_exec work in every build (systems may register commands unconditionally); the panel,
// font, history and autoexec exist only when DEBUG is true.
// The console is a text-entry widget: while open it reads raw keys (Enter, arrows, Tab, PageUp/Down, Esc) and
// keyboard_string. Game code never does that; it uses input actions.

/// Output line kinds (colour). Append only.
enum ConLine {
    DBG,
    INFO,
    WARN,
    ERROR,
    CMD,          // echoed command line
    OK
}

#macro CON_OWNER          "console"
#macro CON_LINES          500
#macro CON_HISTORY_MAX    100
#macro CON_RECURSION_MAX  4
#macro CON_INPUT_MAX      240
#macro CON_DEV_DIR        "dev/"
#macro CON_HISTORY_FILE   "history.txt"
#macro CON_ALIAS_FILE     "aliases.txt"
#macro CON_AUTOEXEC_FILE  "autoexec.txt"
#macro CON_GUI_ORDER      1000
#macro CON_HEIGHT_FRAC    0.4
#macro CON_HELP_MAX       80

/// @function con_init()
/// @description Creates the registry and (DEBUG) the panel: font, history, aliases. Call after input_init and
///              render_init, before any system registers commands.
function con_init() {
    global.__con = {
        ui: DEBUG,
        open: false,
        cmds: {},                                  // name -> command struct
        cmd_names: [],                             // sorted
        aliases: {},                               // name -> line
        out_text: array_create(CON_LINES, ""),
        out_kind: array_create(CON_LINES, ConLine.INFO),
        out_head: 0,
        out_count: 0,
        scroll: 0,
        vis_lines: 10,
        line: "",
        line_ks: "",                               // keyboard_string the line was built from
        history: [],
        hist_pos: -1,
        hist_draft: "",
        comp_list: [],
        comp_idx: -1,
        comp_base: "",
        comp_last: "",
        log_seen: 0,
        font: -1,
        font_name: "default",
        line_h: 14,
        capture: undefined,                        // array while a selftest captures output
        err_count: 0,                              // errors printed since boot (con_exec returns the delta)
        cur_depth: 0,
        blink: 0,
        dir: game_save_id + CON_DEV_DIR
    };
    var _C = global.__con;
    _C.log_seen = max(0, log_seq() - CON_LINES);
    if (!_C.ui) return;

    try {
        if (!directory_exists(_C.dir)) directory_create(_C.dir);
    } catch (_ex) {
        log_warn("con", "cannot create " + _C.dir + ": " + log_exception_text(_ex));
    }
    con__load_font();
    con__history_load();
    con__aliases_load();
    render_register(RenderPass.GUI, CON_OWNER, con_draw, CON_GUI_ORDER);
    log_info("con", "console ready (font " + _C.font_name + ", " + string(array_length(_C.history)) + " history lines, dir "
        + _C.dir + ")");
}

/// @function con_shutdown()
/// @description Saves the history and frees the font (obj_game Clean Up).
function con_shutdown() {
    if (!variable_global_exists("__con")) return;
    var _C = global.__con;
    if (!_C.ui) return;
    con__history_save();
    if (_C.font != -1 && font_exists(_C.font)) {
        font_delete(_C.font);
        dev_count_destroy(DevRes.FONT);
    }
    _C.font = -1;
    render_unregister_owner(CON_OWNER);
}

/// @function con_autoexec()
/// @description Runs dev/autoexec.txt if it exists (DEBUG boot, after every system registered its commands).
function con_autoexec() {
    var _C = global.__con;
    if (!_C.ui) return;
    if (!file_exists(_C.dir + CON_AUTOEXEC_FILE)) return;
    log_info("con", "running " + CON_DEV_DIR + CON_AUTOEXEC_FILE);
    con_exec_file(CON_AUTOEXEC_FILE, 0);
}

// =====================================================================================
// Registry
// =====================================================================================

/// @function con_register(name, help, fn, [args])
/// @description Registers a console command. Names: lowercase, one or two words ("reload data"); the longest
///              registered prefix of the typed line wins. fn(args) receives a struct {<arg name>: value} and
///              prints through con_print/con_warn/con_error. Re-registering a name replaces it (WARN).
/// @param {String} _name "help", "log tail"
/// @param {String} _help One line, at most 80 characters
/// @param {Function} _fn function(args)
/// @param {Array<Struct>} _args [{name, type: "int"|"float"|"string"|"bool", optional, def, rest}] — `rest`
///        (last string argument only) takes the rest of the line
/// @returns {Bool} False if the definition is invalid (logged)
function con_register(_name, _help, _fn, _args = []) {
    var _C = global.__con;
    var _nm = string_lower(string_trim(_name));
    var _words = string_split(_nm, " ", true);
    if (array_length(_words) < 1 || array_length(_words) > 2) {
        log_error("con", "con_register '" + _name + "': a name has one or two words");
        return false;
    }
    _nm = util_str_join(_words, " ");
    if (!is_callable(_fn)) {
        log_error("con", "con_register '" + _nm + "': fn is not callable");
        return false;
    }
    if (string_length(_help) > CON_HELP_MAX) {
        log_warn("con", "con_register '" + _nm + "': help longer than " + string(CON_HELP_MAX) + " characters");
    }
    var _spec = [];
    var _usage = _nm;
    var _min = 0;
    var _n = is_array(_args) ? array_length(_args) : 0;
    for (var _i = 0; _i < _n; _i++) {
        var _a = _args[_i];
        var _t = data_get(_a, "type", "string");
        if (_t != "int" && _t != "float" && _t != "string" && _t != "bool") {
            log_error("con", "con_register '" + _nm + "': argument " + string(_i) + " has unknown type '" + string(_t) + "'");
            return false;
        }
        var _opt = data_get(_a, "optional", false);
        var _rest = data_get(_a, "rest", false) && (_t == "string") && (_i == _n - 1);
        var _an = data_get(_a, "name", "arg" + string(_i));
        array_push(_spec, { name: _an, type: _t, optional: _opt, default_value: _a[$ "def"], rest: _rest });
        _usage += _opt ? (" [" + _an + ":" + _t + "]") : (" <" + _an + ":" + _t + ">");
        if (_rest) _usage += "...";
        if (!_opt) _min = _i + 1;
    }
    if (variable_struct_exists(_C.cmds, _nm)) {
        log_warn("con", "command '" + _nm + "' registered twice; the new one replaces it");
    } else {
        array_push(_C.cmd_names, _nm);
        array_sort(_C.cmd_names, true);
    }
    _C.cmds[$ _nm] = { name: _nm, help: _help, fn: _fn, args: _spec, usage: "usage: " + _usage, min_args: _min };
    return true;
}

/// @function con_unregister(name)
/// @returns {Bool} True if it existed
function con_unregister(_name) {
    var _C = global.__con;
    if (!variable_struct_exists(_C.cmds, _name)) return false;
    variable_struct_remove(_C.cmds, _name);
    for (var _i = array_length(_C.cmd_names) - 1; _i >= 0; _i--) {
        if (_C.cmd_names[_i] == _name) array_delete(_C.cmd_names, _i, 1);
    }
    return true;
}

/// @function con_exists(name)
/// @returns {Bool}
function con_exists(_name) {
    return variable_struct_exists(global.__con.cmds, _name);
}

/// @function con_command_names()
/// @returns {Array<String>} Sorted command names (shared: read-only)
function con_command_names() {
    return global.__con.cmd_names;
}

/// @function con_command_help(name)
/// @returns {Struct|Undefined} {help, usage} or undefined
function con_command_help(_name) {
    var _c = global.__con.cmds[$ string_lower(_name)];
    if (_c == undefined) return undefined;
    return { help: _c.help, usage: _c.usage };
}

// =====================================================================================
// Output
// =====================================================================================

/// @function con_print(text, [kind])
/// @description Appends text (split on newlines) to the console output. Never use show_debug_message in commands.
/// @param {Any} _text
/// @param {Real} _kind ConLine (default INFO)
function con_print(_text, _kind = ConLine.INFO) {
    if (!variable_global_exists("__con")) return;
    var _C = global.__con;
    con__sync_log();
    var _s = string(_text);
    if (_C.capture != undefined) array_push(_C.capture, _s);
    if (string_pos("\n", _s) == 0) {
        con__add(_s, _kind);
        return;
    }
    var _parts = string_split(_s, "\n");
    for (var _i = 0; _i < array_length(_parts); _i++) con__add(_parts[_i], _kind);
}

/// @function con_warn(text)
function con_warn(_text) { con_print(_text, ConLine.WARN); }

/// @function con_error(text)
/// @description Prints an error line and counts it (con_exec returns the number of errors).
function con_error(_text) {
    if (!variable_global_exists("__con")) return;
    global.__con.err_count += 1;
    con_print(_text, ConLine.ERROR);
}

/// @function con_ok(text)
function con_ok(_text) { con_print(_text, ConLine.OK); }

/// @function con_clear()
function con_clear() {
    var _C = global.__con;
    _C.out_head = 0;
    _C.out_count = 0;
    _C.scroll = 0;
}

/// @function con_output_count()
/// @returns {Real} Lines in the output ring
function con_output_count() {
    return global.__con.out_count;
}

/// Raw append of one line (no capture, no split).
function con__add(_s, _kind) {
    var _C = global.__con;
    _C.out_text[_C.out_head] = _s;
    _C.out_kind[_C.out_head] = _kind;
    _C.out_head = (_C.out_head + 1) mod CON_LINES;
    if (_C.out_count < CON_LINES) _C.out_count += 1;
    if (_C.scroll > 0) _C.scroll = min(_C.scroll + 1, max(0, _C.out_count - _C.vis_lines));
}

/// Copies log lines the console has not seen yet (one compare when there is nothing new).
function con__sync_log() {
    var _C = global.__con;
    var _seq = log_seq();
    if (_seq == _C.log_seen) return;
    if (_seq < _C.log_seen) _C.log_seen = 0;           // the log ring was resized
    var _from = max(_C.log_seen, _seq - CON_LINES);
    _C.log_seen = _seq;
    for (var _s = _from; _s < _seq; _s++) {
        var _line = log_ring_line(_s);
        if (_line == undefined) continue;
        var _lv = log_ring_level(_s);
        var _kind = (_lv == LogLevel.DBG) ? ConLine.DBG : ((_lv == LogLevel.WARN) ? ConLine.WARN
            : ((_lv == LogLevel.ERROR) ? ConLine.ERROR : ConLine.INFO));
        if (string_pos("\n", _line) == 0) {
            con__add(_line, _kind);
        } else {
            var _parts = string_split(_line, "\n");
            for (var _i = 0; _i < array_length(_parts); _i++) con__add(_parts[_i], _kind);
        }
    }
}

/// Selftests: start collecting printed lines.
function con__capture_begin() {
    global.__con.capture = [];
}

/// Selftests: stop collecting; returns the lines.
function con__capture_end() {
    var _C = global.__con;
    var _out = _C.capture ?? [];
    _C.capture = undefined;
    return _out;
}

// =====================================================================================
// Parser and execution
// =====================================================================================

/// @function con_split_commands(line)
/// @description Splits a line on ';' outside double quotes.
/// @returns {Array<String>}
function con_split_commands(_line) {
    var _out = [];
    if (string_pos(";", _line) == 0) {
        array_push(_out, _line);
        return _out;
    }
    var _n = string_length(_line);
    var _in = false;
    var _start = 1;
    for (var _i = 1; _i <= _n; _i++) {
        var _c = string_char_at(_line, _i);
        if (_c == "\\" && _in) { _i += 1; continue; }
        if (_c == "\"") { _in = !_in; continue; }
        if (_c == ";" && !_in) {
            array_push(_out, string_copy(_line, _start, _i - _start));
            _start = _i + 1;
        }
    }
    array_push(_out, string_copy(_line, _start, _n - _start + 1));
    return _out;
}

/// @function con_tokenize(line)
/// @description Splits on spaces/tabs; "double quotes" group words; inside quotes \" and \\ are escapes.
/// @returns {Struct} {tokens: Array<String>, error: String ("" if fine)}
function con_tokenize(_line) {
    var _toks = [];
    var _n = string_length(_line);
    var _cur = "";
    var _has = false;
    var _in = false;
    for (var _i = 1; _i <= _n; _i++) {
        var _c = string_char_at(_line, _i);
        if (_in) {
            if (_c == "\\" && _i < _n) {
                var _nx = string_char_at(_line, _i + 1);
                if (_nx == "\"" || _nx == "\\") {
                    _cur += _nx;
                    _i += 1;
                    continue;
                }
            }
            if (_c == "\"") { _in = false; continue; }
            _cur += _c;
            continue;
        }
        if (_c == "\"") { _in = true; _has = true; continue; }
        if (_c == " " || _c == "\t") {
            if (_has) {
                array_push(_toks, _cur);
                _cur = "";
                _has = false;
            }
            continue;
        }
        _cur += _c;
        _has = true;
    }
    if (_in) return { tokens: _toks, error: "unclosed quote" };
    if (_has) array_push(_toks, _cur);
    return { tokens: _toks, error: "" };
}

/// @function con_quote(text)
/// @returns {String} text wrapped in quotes with \ and " escaped (for aliases and scripts)
function con_quote(_text) {
    return "\"" + string_replace_all(string_replace_all(string(_text), "\\", "\\\\"), "\"", "\\\"") + "\"";
}

/// @function con_resolve(tokens)
/// @description Longest registered prefix: two words first, then one.
/// @returns {Struct|Undefined} {cmd, first_arg} or undefined
function con_resolve(_toks) {
    var _C = global.__con;
    var _n = array_length(_toks);
    if (_n == 0) return undefined;
    var _w0 = string_lower(_toks[0]);
    if (_n >= 2) {
        var _two = _C.cmds[$ _w0 + " " + string_lower(_toks[1])];
        if (_two != undefined) return { cmd: _two, first_arg: 2 };
    }
    var _one = _C.cmds[$ _w0];
    if (_one != undefined) return { cmd: _one, first_arg: 1 };
    return undefined;
}

/// @function con_parse_args(cmd, tokens, first)
/// @description Converts tokens[first..] to the command's typed arguments.
/// @returns {Struct} {ok, args, error}
function con_parse_args(_cmd, _toks, _first) {
    var _spec = _cmd.args;
    var _ns = array_length(_spec);
    var _nt = array_length(_toks);
    var _given = _nt - _first;
    var _args = {};
    for (var _i = 0; _i < _ns; _i++) {
        var _a = _spec[_i];
        var _k = _first + _i;
        if (_k >= _nt) {
            if (!_a.optional) return { ok: false, args: _args, error: "missing argument <" + _a.name + ">" };
            _args[$ _a.name] = _a.default_value;
            continue;
        }
        if (_a.rest) {
            var _parts = [];
            for (var _r = _k; _r < _nt; _r++) array_push(_parts, _toks[_r]);
            _args[$ _a.name] = util_str_join(_parts, " ");
            return { ok: true, args: _args, error: "" };
        }
        var _p = con__convert(_toks[_k], _a.type);
        if (!_p.ok) {
            return { ok: false, args: _args, error: "argument <" + _a.name + "> must be " + _a.type + " (got '" + _toks[_k] + "')" };
        }
        _args[$ _a.name] = _p.value;
    }
    if (_given > _ns) return { ok: false, args: _args, error: "too many arguments" };
    return { ok: true, args: _args, error: "" };
}

/// Converts one token. Returns {ok, value}.
function con__convert(_s, _type) {
    switch (_type) {
        case "string":
            return { ok: true, value: _s };
        case "bool":
            var _l = string_lower(_s);
            if (_l == "true" || _l == "1" || _l == "on" || _l == "yes") return { ok: true, value: true };
            if (_l == "false" || _l == "0" || _l == "off" || _l == "no") return { ok: true, value: false };
            return { ok: false, value: undefined };
        case "int":
            var _body = (string_char_at(_s, 1) == "-") ? string_delete(_s, 1, 1) : _s;
            if (_body == "" || string_digits(_body) != _body) return { ok: false, value: undefined };
            return { ok: true, value: real(_s) };
        case "float":
            var _b = (string_char_at(_s, 1) == "-") ? string_delete(_s, 1, 1) : _s;
            if (_b == "" || _b == ".") return { ok: false, value: undefined };
            var _dot = string_pos(".", _b);
            var _digits = string_replace(_b, ".", "");
            if (string_digits(_digits) != _digits || (_dot > 0 && string_pos(".", string_delete(_b, _dot, 1)) > 0)) {
                return { ok: false, value: undefined };
            }
            return { ok: true, value: real(_s) };
    }
    return { ok: false, value: undefined };
}

/// @function con_exec(line, [depth])
/// @description Runs a line (commands separated by ';', '#' starts a comment line). Aliases and `exec` nest up to
///              depth 4; deeper calls print a recursion error instead of running.
/// @param {String} _line
/// @param {Real} _depth Nesting level (0 for typed lines)
/// @returns {Real} Number of errors printed
function con_exec(_line, _depth = 0) {
    var _C = global.__con;
    var _e0 = _C.err_count;
    if (_depth > CON_RECURSION_MAX) {
        con_error("recursion limit (" + string(CON_RECURSION_MAX) + ") reached at: " + _line);
        return _C.err_count - _e0;
    }
    var _parts = con_split_commands(_line);
    var _np = array_length(_parts);
    for (var _p = 0; _p < _np; _p++) {
        var _part = string_trim(_parts[_p]);
        if (_part == "" || string_char_at(_part, 1) == "#") continue;
        var _tk = con_tokenize(_part);
        if (_tk.error != "") {
            con_error(_tk.error + ": " + _part);
            continue;
        }
        var _toks = _tk.tokens;
        if (array_length(_toks) == 0) continue;
        var _r = con_resolve(_toks);
        if (_r == undefined) {
            var _al = _C.aliases[$ string_lower(_toks[0])];
            if (_al != undefined) {
                var _full = _al;
                for (var _x = 1; _x < array_length(_toks); _x++) _full += " " + con_quote(_toks[_x]);
                con_exec(_full, _depth + 1);
                continue;
            }
            con_error("unknown command '" + _toks[0] + "' (type help)");
            continue;
        }
        var _pa = con_parse_args(_r.cmd, _toks, _r.first_arg);
        if (!_pa.ok) {
            con_error(_r.cmd.name + ": " + _pa.error);
            con_print(_r.cmd.usage, ConLine.WARN);
            continue;
        }
        var _prev = _C.cur_depth;
        _C.cur_depth = _depth;
        try {
            _r.cmd.fn(_pa.args);
        } catch (_ex) {
            con_error(_r.cmd.name + " failed: " + log_exception_text(_ex));
        }
        _C.cur_depth = _prev;
        log_set_expected(false);
    }
    con__sync_log();
    return _C.err_count - _e0;
}

/// @function con_exec_depth()
/// @returns {Real} Nesting depth of the command running now (exec/alias pass depth + 1 to con_exec)
function con_exec_depth() {
    return global.__con.cur_depth;
}

/// @function con_exec_file(name, depth)
/// @description Runs dev/<name> (".txt" added if the file has no extension), one command per line, '#' comments.
/// @returns {Real} Errors printed (a missing file counts as one)
function con_exec_file(_name, _depth) {
    var _C = global.__con;
    var _e0 = _C.err_count;
    if (_depth > CON_RECURSION_MAX) {
        con_error("recursion limit (" + string(CON_RECURSION_MAX) + ") reached at: exec " + _name);
        return _C.err_count - _e0;
    }
    if (string_pos("..", _name) > 0 || string_pos(":", _name) > 0 || string_pos("/", _name) == 1 || string_pos("\\", _name) == 1) {
        con_error("exec: only files inside " + _C.dir + " can be run");
        return _C.err_count - _e0;
    }
    var _path = _C.dir + _name;
    if (!file_exists(_path) && filename_ext(_name) == "") _path += ".txt";
    if (!file_exists(_path)) {
        con_error("exec: file not found: " + _path);
        return _C.err_count - _e0;
    }
    var _lines = [];
    try {
        var _f = file_text_open_read(_path);
        if (_f < 0) throw ("cannot open");
        while (!file_text_eof(_f)) {
            array_push(_lines, file_text_read_string(_f));
            file_text_readln(_f);
        }
        file_text_close(_f);
    } catch (_ex) {
        con_error("exec: cannot read " + _path + " (" + log_exception_text(_ex) + ")");
        return _C.err_count - _e0;
    }
    var _n = array_length(_lines);
    for (var _i = 0; _i < _n; _i++) con_exec(_lines[_i], _depth + 1);
    con_print("exec " + _name + ": " + string(_n) + " lines, " + string(_C.err_count - _e0) + " errors", ConLine.DBG);
    return _C.err_count - _e0;
}

/// @function con_submit(line)
/// @description What Enter does: echo, history, execute.
/// @returns {Real} Errors printed
function con_submit(_line) {
    var _C = global.__con;
    var _l = string_trim(_line);
    if (_l == "") return 0;
    con_print("> " + _l, ConLine.CMD);
    var _h = _C.history;
    var _nh = array_length(_h);
    if (_nh == 0 || _h[_nh - 1] != _l) {
        array_push(_h, _l);
        if (array_length(_h) > CON_HISTORY_MAX) array_delete(_h, 0, array_length(_h) - CON_HISTORY_MAX);
        con__history_save();
    }
    return con_exec(_l, 0);
}

// =====================================================================================
// Aliases
// =====================================================================================

/// @function con_alias_set(name, line, [save])
/// @description Defines an alias (one word, not a command name). An empty line removes it.
/// @returns {Bool} False if the name is invalid
function con_alias_set(_name, _line, _save = true) {
    var _C = global.__con;
    var _nm = string_lower(_name);
    if (!util_str_is_id(_nm)) {
        con_error("alias: name must be one lowercase word (a-z, 0-9, _)");
        return false;
    }
    if (variable_struct_exists(_C.cmds, _nm)) {
        con_error("alias: '" + _nm + "' is a command");
        return false;
    }
    if (_line == "") {
        if (variable_struct_exists(_C.aliases, _nm)) variable_struct_remove(_C.aliases, _nm);
    } else {
        _C.aliases[$ _nm] = _line;
    }
    if (_save) con__aliases_save();
    return true;
}

/// @function con_alias_get(name)
/// @returns {String|Undefined}
function con_alias_get(_name) {
    return global.__con.aliases[$ string_lower(_name)];
}

/// @function con_alias_names()
/// @returns {Array<String>} Sorted alias names (new array)
function con_alias_names() {
    var _n = variable_struct_get_names(global.__con.aliases);
    array_sort(_n, true);
    return _n;
}

// =====================================================================================
// Panel (DEBUG): open/close, keys, completion, drawing
// =====================================================================================

/// @function con_is_open()
/// @returns {Bool}
function con_is_open() {
    return global.__con.open;
}

/// @function con_open()
/// @description Opens the panel and pushes the CONSOLE input context (gameplay stops receiving input next frame).
function con_open() {
    var _C = global.__con;
    if (!_C.ui || _C.open) return;
    _C.open = true;
    keyboard_string = "";                          // the key that opened the console is not typed
    _C.line = "";
    _C.line_ks = "";
    _C.hist_pos = -1;
    _C.comp_list = [];
    _C.comp_last = "";
    _C.scroll = 0;
    _C.blink = 0;
    input_ctx_push(InputCtx.CONSOLE, CON_OWNER);
}

/// @function con_close()
/// @description Closes the panel and pops the CONSOLE context.
function con_close() {
    var _C = global.__con;
    if (!_C.open) return;
    _C.open = false;
    keyboard_string = "";
    input_ctx_remove(CON_OWNER);
}

/// @function con_update()
/// @description Every Step after input_update: log sync; closed = one action check; open = text entry and keys.
function con_update() {
    var _C = global.__con;
    if (!_C.ui) return;
    con__sync_log();
    if (!_C.open) {
        if (input_pressed("console") && !ui_text_input_active()) con_open();   // Step 17: not while typing in a text field
        return;
    }
    dev_prof_begin("console");
    if (input_pressed("console") || keyboard_check_pressed(vk_escape)) {
        con_close();
        dev_prof_end("console");
        return;
    }
    var _ks = keyboard_string;
    if (_ks != _C.line_ks) {
        var _clean = con__sanitize(_ks);
        if (_clean != _ks) keyboard_string = _clean;
        _C.line = _clean;
        _C.line_ks = _clean;
        _C.hist_pos = -1;
    }
    if (keyboard_check_pressed(vk_enter)) {
        var _l = _C.line;
        con__set_line("");
        _C.scroll = 0;
        con_submit(_l);
    } else if (keyboard_check_pressed(vk_up)) {
        var _nh = array_length(_C.history);
        if (_nh > 0) {
            if (_C.hist_pos < 0) {
                _C.hist_draft = _C.line;
                _C.hist_pos = _nh - 1;
            } else {
                _C.hist_pos = max(0, _C.hist_pos - 1);
            }
            con__set_line(_C.history[_C.hist_pos]);
        }
    } else if (keyboard_check_pressed(vk_down)) {
        if (_C.hist_pos >= 0) {
            _C.hist_pos += 1;
            if (_C.hist_pos >= array_length(_C.history)) {
                _C.hist_pos = -1;
                con__set_line(_C.hist_draft);
            } else {
                con__set_line(_C.history[_C.hist_pos]);
            }
        }
    } else if (keyboard_check_pressed(vk_tab)) {
        con_complete();
    }

    _C.vis_lines = con__visible_lines();
    var _max_scroll = max(0, _C.out_count - _C.vis_lines);
    if (keyboard_check_pressed(vk_pageup)) _C.scroll = min(_max_scroll, _C.scroll + max(1, _C.vis_lines - 1));
    if (keyboard_check_pressed(vk_pagedown)) _C.scroll = max(0, _C.scroll - max(1, _C.vis_lines - 1));
    if (mouse_wheel_up()) _C.scroll = min(_max_scroll, _C.scroll + 3);
    if (mouse_wheel_down()) _C.scroll = max(0, _C.scroll - 3);
    _C.blink = (_C.blink + 1) mod 60;
    dev_prof_end("console");
}

/// con__set_line(text): replaces the input line and keyboard_string (history, completion).
/// @description Replaces the input line (selftests / completion).
function con__set_line(_text) {
    var _C = global.__con;
    _C.line = _text;
    _C.line_ks = _text;
    keyboard_string = _text;
}

/// @function con_input_line()
/// @returns {String} Current input line
function con_input_line() {
    return global.__con.line;
}

/// @function con_complete()
/// @description Tab: completes the first word (commands + aliases) or the second word of a two-word command;
///              repeated Tab cycles through the matches. Lists the matches when there are several.
function con_complete() {
    var _C = global.__con;
    var _line = _C.line;
    var _repeat = (_line == _C.comp_last && array_length(_C.comp_list) > 1);
    if (!_repeat) {
        var _cands = con_complete_candidates(_line);
        _C.comp_list = _cands.list;
        _C.comp_base = _cands.base;
        _C.comp_idx = 0;
        var _n = array_length(_C.comp_list);
        if (_n == 0) return;
        if (_n > 1) con_print(util_str_join(_C.comp_list, "  "), ConLine.DBG);
    } else {
        _C.comp_idx = (_C.comp_idx + 1) mod array_length(_C.comp_list);
    }
    var _pick = _C.comp_list[_C.comp_idx];
    var _new = _C.comp_base + _pick + ((array_length(_C.comp_list) == 1) ? " " : "");
    con__set_line(_new);
    _C.comp_last = _new;
}

/// @function con_complete_candidates(line)
/// @description Pure helper behind Tab (selftests use it).
/// @returns {Struct} {list: sorted Array<String>, base: String put before the chosen word}
function con_complete_candidates(_line) {
    var _C = global.__con;
    var _out = [];
    var _seen = {};
    var _sp = string_pos(" ", _line);
    var _names = _C.cmd_names;
    var _n = array_length(_names);
    if (_sp == 0) {
        var _pre = string_lower(_line);
        var _pl = string_length(_pre);
        for (var _i = 0; _i < _n; _i++) {
            var _w = _names[_i];
            var _s2 = string_pos(" ", _w);
            if (_s2 > 0) _w = string_copy(_w, 1, _s2 - 1);
            if (string_copy(_w, 1, _pl) == _pre && !variable_struct_exists(_seen, _w)) {
                _seen[$ _w] = true;
                array_push(_out, _w);
            }
        }
        var _al = variable_struct_get_names(_C.aliases);
        for (var _a = 0; _a < array_length(_al); _a++) {
            if (string_copy(_al[_a], 1, _pl) == _pre && !variable_struct_exists(_seen, _al[_a])) {
                _seen[$ _al[_a]] = true;
                array_push(_out, _al[_a]);
            }
        }
        array_sort(_out, true);
        return { list: _out, base: "" };
    }
    var _first = string_lower(string_copy(_line, 1, _sp - 1));
    var _rest = string_lower(string_trim_start(string_delete(_line, 1, _sp)));
    if (string_pos(" ", _rest) > 0) return { list: _out, base: "" };
    var _rl = string_length(_rest);
    for (var _j = 0; _j < _n; _j++) {
        var _nm = _names[_j];
        var _p = string_pos(" ", _nm);
        if (_p == 0 || string_copy(_nm, 1, _p - 1) != _first) continue;
        var _second = string_delete(_nm, 1, _p);
        if (string_copy(_second, 1, _rl) == _rest) array_push(_out, _second);
    }
    array_sort(_out, true);
    return { list: _out, base: _first + " " };
}

/// Visible output lines for the current GUI height.
function con__visible_lines() {
    var _C = global.__con;
    var _h = floor(render_gui_h() * CON_HEIGHT_FRAC);
    return max(1, floor((_h - _C.line_h - 8) / _C.line_h));
}

/// Removes control characters and backticks, caps the length.
function con__sanitize(_s) {
    var _out = "";
    var _n = string_length(_s);
    for (var _i = 1; _i <= _n; _i++) {
        var _c = string_char_at(_s, _i);
        var _o = ord(_c);
        if (_o < 32 || _o == 127 || _c == "`") continue;
        _out += _c;
    }
    if (string_length(_out) > CON_INPUT_MAX) _out = string_copy(_out, 1, CON_INPUT_MAX);
    return _out;
}

/// @function con_draw()
/// @description GUI callback: bottom 40% panel, output lines coloured by kind, input line. Nothing when closed.
function con_draw() {
    var _C = global.__con;
    if (!_C.open) return;
    dev_prof_begin("console");
    var _font = draw_get_font();
    var _col = draw_get_colour();
    var _alpha = draw_get_alpha();
    var _ha = draw_get_halign();
    var _va = draw_get_valign();
    if (_C.font != -1) draw_set_font(_C.font); else draw_set_font(-1);
    draw_set_halign(fa_left);
    draw_set_valign(fa_top);

    var _gw = render_gui_w();
    var _gh = render_gui_h();
    var _h = floor(_gh * CON_HEIGHT_FRAC);
    var _y0 = _gh - _h;
    var _lh = _C.line_h;
    draw_set_colour(c_black);
    draw_set_alpha(0.82);
    draw_rectangle(0, _y0, _gw, _gh, false);
    draw_set_alpha(1);
    var _yin = _gh - _lh - 4;
    draw_set_colour(c_dkgray);
    draw_line(0, _yin - 3, _gw, _yin - 3);
    draw_set_colour(c_white);
    draw_text(4, _yin, "> " + _C.line + ((_C.blink < 30) ? "_" : ""));

    var _vis = _C.vis_lines;
    for (var _i = 0; _i < _vis; _i++) {
        var _k = _C.out_count - 1 - _C.scroll - _i;
        if (_k < 0) break;
        var _slot = _C.out_head - 1 - _C.scroll - _i;
        while (_slot < 0) _slot += CON_LINES;
        var _kind = _C.out_kind[_slot];
        var _c = c_white;
        switch (_kind) {
            case ConLine.DBG: _c = c_gray; break;
            case ConLine.WARN: _c = c_yellow; break;
            case ConLine.ERROR: _c = c_red; break;
            case ConLine.CMD: _c = c_aqua; break;
            case ConLine.OK: _c = c_lime; break;
        }
        draw_set_colour(_c);
        draw_text(4, _yin - 6 - (_i + 1) * _lh, _C.out_text[_slot]);
    }
    if (_C.scroll > 0) {
        draw_set_colour(c_yellow);
        draw_set_halign(fa_right);
        draw_text(_gw - 4, _y0 + 2, "scrolled " + string(_C.scroll) + " (PageDown)");
    }
    draw_set_font(_font);
    draw_set_colour(_col);
    draw_set_alpha(_alpha);
    draw_set_halign(_ha);
    draw_set_valign(_va);
    dev_prof_end("console");
}

// =====================================================================================
// Font, history and alias files (DEBUG)
// =====================================================================================

/// Temporary monospace font: Consolas, then Courier New, else the built-in font. TODO(step-79): UI font kit (the Step 17 bitmap font has no monospace size).
function con__load_font() {
    var _C = global.__con;
    var _tries = ["consola.ttf", "cour.ttf", "Consolas", "Courier New"];   // file names first: a family name prints a FreeType line
    for (var _i = 0; _i < array_length(_tries); _i++) {
        var _f = -1;
        try {
            _f = font_add(_tries[_i], 10, false, false, 32, 127);
        } catch (_ex) {
            _f = -1;
        }
        var _ok = false;
        try { _ok = (_f != -1) && font_exists(_f); } catch (_ex2) { _ok = false; }
        if (_ok) {
            _C.font = _f;
            _C.font_name = _tries[_i];
            dev_count_create(DevRes.FONT);
            break;
        }
    }
    var _prev = draw_get_font();
    if (_C.font != -1) draw_set_font(_C.font); else draw_set_font(-1);
    _C.line_h = max(10, string_height("Mg") + 1);
    draw_set_font(_prev);
    if (_C.font == -1) log_warn("con", "no monospace font found; using the built-in font");
}

/// Reads dev/history.txt.
function con__history_load() {
    var _C = global.__con;
    var _path = _C.dir + CON_HISTORY_FILE;
    if (!file_exists(_path)) return;
    try {
        var _f = file_text_open_read(_path);
        if (_f < 0) return;
        while (!file_text_eof(_f)) {
            var _l = string_trim(file_text_read_string(_f));
            file_text_readln(_f);
            if (_l != "") array_push(_C.history, _l);
        }
        file_text_close(_f);
    } catch (_ex) {
        log_warn("con", "cannot read " + _path + ": " + log_exception_text(_ex));
    }
    var _n = array_length(_C.history);
    if (_n > CON_HISTORY_MAX) array_delete(_C.history, 0, _n - CON_HISTORY_MAX);
}

/// Writes dev/history.txt (last 100 lines).
function con__history_save() {
    var _C = global.__con;
    con__write_lines(_C.dir + CON_HISTORY_FILE, _C.history);
}

/// Reads dev/aliases.txt (lines `alias name "line"`).
function con__aliases_load() {
    var _C = global.__con;
    var _path = _C.dir + CON_ALIAS_FILE;
    if (!file_exists(_path)) return;
    try {
        var _f = file_text_open_read(_path);
        if (_f < 0) return;
        while (!file_text_eof(_f)) {
            var _l = file_text_read_string(_f);
            file_text_readln(_f);
            var _t = con_tokenize(_l);
            if (_t.error == "" && array_length(_t.tokens) == 3 && _t.tokens[0] == "alias") {
                _C.aliases[$ string_lower(_t.tokens[1])] = _t.tokens[2];
            }
        }
        file_text_close(_f);
    } catch (_ex) {
        log_warn("con", "cannot read " + _path + ": " + log_exception_text(_ex));
    }
}

/// Writes dev/aliases.txt.
function con__aliases_save() {
    var _C = global.__con;
    if (!_C.ui) return;
    var _names = con_alias_names();
    var _lines = [];
    for (var _i = 0; _i < array_length(_names); _i++) {
        array_push(_lines, "alias " + _names[_i] + " " + con_quote(_C.aliases[$ _names[_i]]));
    }
    con__write_lines(_C.dir + CON_ALIAS_FILE, _lines);
}

/// Writes lines to a text file (whole file). Logs a WARN on failure.
function con__write_lines(_path, _lines) {
    if (!global.__con.ui) return;
    try {
        var _f = file_text_open_write(_path);
        if (_f < 0) throw ("cannot open");
        for (var _i = 0; _i < array_length(_lines); _i++) {
            file_text_write_string(_f, _lines[_i]);
            file_text_writeln(_f);
        }
        file_text_close(_f);
    } catch (_ex) {
        log_once("con_write_" + _path, LogLevel.WARN, "con", "cannot write " + _path + ": " + log_exception_text(_ex));
    }
}
