// scr_cut_dev (IDE folder Debug) — Step 37 dev tools: `cutscene test | play | skip | abort | list | hot`, `cutdebug`,
// `evalx`, the cutdebug panel (PageUp = pause, PageDown = single step) and the F3 line. Docs: docs/systems/cutscenes.md.

/// @function cut_dev_init()
function cut_dev_init() {
    global.__cutdev = { on: false, lines: [], t: 0 };
    con_register("cutscene test", "cutscene test: play test_scene (travels to the Mournvale square first)", cut_dev__cmd_test);
    con_register("cutscene play", "cutscene play <id>", cut_dev__cmd_play, [{ name: "id", type: "string" }]);
    con_register("cutscene skip", "cutscene skip: skip the running scene", cut_dev__cmd_skip);
    con_register("cutscene abort", "cutscene abort: stop the running scenes", cut_dev__cmd_abort);
    con_register("cutscene list", "cutscene list: scripts and running scenes", cut_dev__cmd_list);
    con_register("cutscene hot", "cutscene hot: reload scripts and markers", cut_dev__cmd_hot);
    con_register("cutdebug", "cutdebug [on|off]: scene overlay (PageUp pause, PageDown step)", cut_dev__cmd_debug,
        [{ name: "on", type: "bool", optional: true, def: undefined }]);
    con_register("evalx", "evalx \"<expression>\": evaluate a story expression", cut_dev__cmd_eval, [{ name: "expr", type: "string" }]);
    render_register(RenderPass.GUI, "cut_dev", cut_dev__draw, 900);
    dev_overlay_add_section("cutscene", cut_dev__overlay);
}

/// @function cut_dev_update()
/// @description obj_game Step: the pause / step keys and the panel text (4x per second).
function cut_dev_update() {
    var _D = global.__cutdev;
    if (!_D.on) return;
    var _C = global.__cut;
    if (keyboard_check_pressed(vk_pageup)) _C.paused = !_C.paused;
    if (keyboard_check_pressed(vk_pagedown) && _C.paused) _C.step_once = true;
    _D.t -= 1;
    if (_D.t > 0) return;
    _D.t = 15;
    cut_dev__build(_D);
}

function cut_dev__cmd_test(_a) {
    var _why = cut_play_near("test_scene", "test_start");
    if (_why != "") con_error("cutscene test: " + _why);
    else con_close();
}

function cut_dev__cmd_play(_a) {
    if (cut_play(_a[$ "id"]) == undefined) con_error("could not play '" + _a[$ "id"] + "' (see the log; cutscene list)");
    else con_close();
}

function cut_dev__cmd_skip(_a) {
    if (cut_skip()) con_ok("skipped");
    else con_warn("nothing to skip");
}

function cut_dev__cmd_abort(_a) {
    var _l = cut_runs();
    var _n = array_length(_l);
    for (var _i = _n - 1; _i >= 0; _i--) cut_abort(_l[_i], "console");
    con_ok("aborted " + string(_n));
}

function cut_dev__cmd_list(_a) {
    con_print("scripts: " + util_str_join(cut_script_ids(), ", "));
    var _l = cut_runs();
    for (var _i = 0; _i < array_length(_l); _i++) con_print("running: " + _l[_i].name + (_l[_i].locking ? " (locking)" : " (ambient)"));
    if (array_length(_l) == 0) con_print("running: none");
    var _q = global.__cut.quests;
    if (array_length(_q) > 0) con_print("quests waiting for Step 39: " + util_str_join(_q, ", "));
}

function cut_dev__cmd_hot(_a) {
    con_print("reading " + data_path(CUT_DIR));
    var _res = cut_hot_reload();
    for (var _i = 0; _i < array_length(_res.errors); _i++) con_error(_res.errors[_i]);
    con_ok("loaded " + string(_res.loaded) + " script(s), " + string(array_length(_res.errors)) + " error(s), changed: "
        + ((array_length(_res.changed) == 0) ? "none" : util_str_join(_res.changed, ", ")));
}

function cut_dev__cmd_debug(_a) {
    var _D = global.__cutdev;
    _D.on = (_a[$ "on"] == undefined) ? !_D.on : _a[$ "on"];
    _D.t = 0;
    if (!_D.on) global.__cut.paused = false;
    con_ok("cutdebug " + (_D.on ? "on" : "off"));
}

function cut_dev__cmd_eval(_a) {
    var _c = story_expr_compile(_a.expr);
    if (!_c.ok) { con_error(_c.error + " at character " + string(_c.pos)); return; }
    var _v = story_expr_run(_c.node, undefined);
    con_ok(_a.expr + " = " + (is_string(_v) ? "\"" + _v + "\"" : (is_bool(_v) ? (_v ? "true" : "false") : string(_v))));
}

function cut_dev__build(_D) {
    var _C = global.__cut;
    var _l = ["cutscenes: " + string(array_length(_C.runs)) + (_C.paused ? "  PAUSED (PgDn steps)" : "") + "  | ctx " + (_C.ctx ? "held" : "free")];
    var _runs = _C.runs;
    for (var _i = 0; _i < array_length(_runs); _i++) {
        var _R = _runs[_i];
        array_push(_l, _R.name + (_R.locking ? "" : " (ambient)") + "  checkpoint: " + ((_R.snap == undefined || _R.snap.name == "") ? "-" : _R.snap.name)
            + (_R.save_ok ? " (can save)" : "") + (_R.interactive ? "  [you play]" : ""));
        cut_dev__track(_l, _R.main, "  main");
        if (array_length(_R.bg) > 0) array_push(_l, "  background commands: " + string(array_length(_R.bg)));
        array_push(_l, "  vars " + json_stringify(_R.vars));
    }
    var _f = story_flag_names();
    for (var _k = 0; _k < min(12, array_length(_f)); _k++) array_push(_l, "flag " + _f[_k] + " = " + string(story_flag_get(_f[_k])));
    _D.lines = _l;
}

function cut_dev__track(_l, _trk, _name) {
    var _c = _trk.cur;
    var _top = _trk.frames[array_length(_trk.frames) - 1];
    var _next = "";
    for (var _i = _top.i; _i < min(_top.i + 3, array_length(_top.list)); _i++) _next += " " + _top.list[_i].op;
    var _why = (_c == undefined) ? (_trk.done ? "done" : "ready") : _c.label + " " + _c.op + " " + string_format(_trk.st.t, 1, 1) + " s"
        + (_c.spec.interactive ? " (waiting for you)" : "");
    array_push(_l, _name + ": " + _why + " | next:" + ((_next == "") ? " -" : _next));
    if (_c != undefined && _c.op == "parallel") for (var _k = 0; _k < array_length(_trk.st.kids); _k++) cut_dev__track(_l, _trk.st.kids[_k], _name + "." + string(_k));
}

function cut_dev__draw() {
    var _D = global.__cutdev;
    if (!_D.on) return;
    var _lh = font_line_h(FontSize.BODY) + 2;
    var _n = array_length(_D.lines);
    var _w = min(560, render_gui_w() - 16);
    render_rect(8, 40, _w, _n * _lh + 8, c_black, 0.75);
    for (var _i = 0; _i < _n; _i++) ui_text_draw(12, 44 + _i * _lh, _D.lines[_i], FontSize.BODY, c_white);
}

function cut_dev__overlay(_lines, _cols) {
    var _C = global.__cut;
    if (_C == undefined) return;
    array_push(_lines, "cutscene: " + string(array_length(_C.runs)) + " run(s), " + string_format(_C.us / 1000, 1, 3) + " ms (max "
        + string_format(_C.us_max / 1000, 1, 3) + ", budget 0.3)");
    array_push(_cols, (_C.us > 300) ? c_orange : c_white);
}
