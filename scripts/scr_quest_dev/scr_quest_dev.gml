// scr_quest_dev (IDE folder Debug) — Step 39 console: quest list|start|stage|complete|fail|reset|track|dump|stress|inst,
// objective, questdebug; the questdebug overlay and the F3 line.

/// @function quest_dev_init()
/// @description Boot, after quest_ui_init.
function quest_dev_init() {
    global.__questdev = { overlay: false };
    var _q = [{ name: "id", type: "string" }];
    con_register("quest list", "quest list: every quest and its state", quest_dev__list);
    con_register("quest start", "quest start <id>", quest_dev__start, _q);
    con_register("quest stage", "quest stage <id> <stage>", quest_dev__stage, [{ name: "id", type: "string" }, { name: "stage", type: "string" }]);
    con_register("quest complete", "quest complete <id> [outcome]", quest_dev__complete, [{ name: "id", type: "string" }, { name: "outcome", type: "string", optional: true, def: "" }]);
    con_register("quest fail", "quest fail <id>", quest_dev__fail, _q);
    con_register("quest reset", "quest reset <id>: forget it", quest_dev__reset, _q);
    con_register("quest track", "quest track <id>: toggle tracking", quest_dev__track, _q);
    con_register("quest dump", "quest dump <id>: the saved record", quest_dev__dump, _q);
    con_register("quest stress", "quest stress <n>: n synthetic active kill objectives (0 removes them)", quest_dev__stress, [{ name: "n", type: "string" }]);
    con_register("quest inst", "quest inst <species> <count>: an instance of test_template, started", quest_dev__inst,
        [{ name: "species", type: "string" }, { name: "count", type: "string" }]);
    con_register("quest reload", "quest reload: re-read data/quests", quest_dev__reload);
    con_register("objective", "objective <quest> <obj> [n]: add progress", quest_dev__objective,
        [{ name: "quest", type: "string" }, { name: "obj", type: "string" }, { name: "n", type: "string", optional: true, def: "1" }]);
    con_register("questdebug", "questdebug: toggle the quest overlay", quest_dev__toggle);
    render_register(RenderPass.GUI, "quest_dev", quest_dev__draw, 471);
    dev_overlay_add_section("quests", quest_dev__f3);
}

function quest_dev__report(_ok, _text) { if (_ok) con_ok(_text); else con_error(_text + " failed (see log)"); }

function quest_dev__list(_a) {
    var _ids = quest_def_ids();
    for (var _i = 0; _i < array_length(_ids); _i++) if (!quest_def(_ids[_i]).template) con_print(_ids[_i] + "  " + quest_state(_ids[_i]) + " " + quest_stage(_ids[_i]));
    var _s = variable_struct_get_names(global.__quest.S);
    for (var _k = 0; _k < array_length(_s); _k++) if (string_pos("#", _s[_k]) > 0) con_print(_s[_k] + "  " + quest_state(_s[_k]) + " " + quest_stage(_s[_k]));
}

function quest_dev__start(_a) { quest_dev__report(quest_start(_a.id), "start " + _a.id); }
function quest_dev__stage(_a) { quest_dev__report(quest_set_stage(_a.id, _a.stage), "stage " + _a.id + " " + _a.stage); }
function quest_dev__complete(_a) { quest_dev__report(quest_complete(_a.id, _a.outcome), "complete " + _a.id); }
function quest_dev__fail(_a) { quest_dev__report(quest_fail(_a.id, "dev"), "fail " + _a.id); }
function quest_dev__reset(_a) { quest_reset(_a.id); con_ok("reset " + _a.id); }

function quest_dev__track(_a) {
    var _s = quest_get(_a.id);
    quest_dev__report(_s != undefined && quest_track(_a.id, !_s.tracked), "track " + _a.id);
}

function quest_dev__dump(_a) {
    var _s = quest_get(_a.id);
    if (_s == undefined) con_print(_a.id + ": locked (no record)");
    else con_print(_a.id + " " + json_stringify(_s));
}

/// Synthetic defs "stress_<i>": one kill-slime objective that never fills.
function quest_dev__stress(_a) {
    var _Q = global.__quest;
    var _n = clamp(floor(real("0" + string_digits(_a.n))), 0, 500);
    var _old = variable_struct_get_names(_Q.defs);
    for (var _i = 0; _i < array_length(_old); _i++) {
        if (string_pos("stress_", _old[_i]) != 1) continue;
        quest_reset(_old[_i]);
        variable_struct_remove(_Q.defs, _old[_i]);
        var _at = array_get_index(_Q.ids, _old[_i]);
        if (_at >= 0) array_delete(_Q.ids, _at, 1);
    }
    var _quiet = _Q.quiet;
    _Q.quiet = true;
    for (var _k = 0; _k < _n; _k++) {
        var _errs = [];
        var _doc = { quests: [{ id: "stress_" + string(_k), type: "dynamic", name: "quest.test.stress", summary: "quest.test.stress",
            stages: [{ id: "s", objectives: [{ id: "k", kind: "kill", family: "slime", count: 100000, text: "quest.test.stress" }] }] }] };
        var _d = quest_compile_line(_doc, "stress", _errs);
        _Q.defs[$ _d[0].qid] = _d[0];
        array_push(_Q.ids, _d[0].qid);
        quest_start(_d[0].qid);
    }
    _Q.quiet = _quiet;
    _Q.ev_us = 0; _Q.ev_n = 0; _Q.ev_us_max = 0;
    con_ok(string(_n) + " stress quests active (event timings reset; see F3 `quest:`)");
}

function quest_dev__inst(_a) {
    var _id = quest_instantiate("test_template", { species: _a.species, count: max(1, real("0" + string_digits(_a.count))), name: _a.species });
    quest_dev__report(_id != "" && quest_start(_id), "instance " + _id);
}

function quest_dev__reload(_a) {
    var _n = quest_load_defs();
    if (_n == 0) con_ok("quests reloaded: " + string(array_length(quest_def_ids())));
    else con_error("quests reloaded with " + string(_n) + " errors (see log)");
}

function quest_dev__objective(_a) {
    var _n = real("0" + string_digits(_a.n));
    quest_dev__report(quest_advance(_a.quest, _a.obj, max(1, _n)), "objective " + _a.quest + " " + _a.obj);
}

function quest_dev__toggle(_a) {
    global.__questdev.overlay = !global.__questdev.overlay;
    con_ok("questdebug " + (global.__questdev.overlay ? "on" : "off"));
}

function quest_dev__line() {
    var _Q = global.__quest;
    return "quest: active " + string(array_length(quest_list("active"))) + "  indexed " + string(_Q.index_n) + "  events " + string(_Q.ev_n)
        + "  avg " + string_format(_Q.ev_us / max(1, _Q.ev_n) / 1000, 1, 3) + " ms  max " + string_format(_Q.ev_us_max / 1000, 1, 3) + " ms";
}

function quest_dev__f3(_lines, _cols) {
    array_push(_lines, quest_dev__line());
    array_push(_cols, c_white);
}

function quest_dev__draw() {
    if (!global.__questdev.overlay) return;
    var _lines = [quest_dev__line()];
    var _list = quest_list("active");
    for (var _i = 0; _i < array_length(_list) && array_length(_lines) < 24; _i++) {
        var _s = _list[_i] + " [" + quest_stage(_list[_i]) + (quest_is_ready(_list[_i]) ? " ready" : "") + "]";
        var _objs = quest_stage_objectives(_list[_i]);
        for (var _k = 0; _k < array_length(_objs); _k++) _s += "  " + _objs[_k].oid + " " + string(quest_objective_count(_list[_i], _objs[_k])) + "/" + string(_objs[_k].count);
        array_push(_lines, _s);
    }
    for (var _n = 0; _n < array_length(_lines); _n++) ui_text_draw(4, 110 + _n * 12, _lines[_n], FontSize.BODY, c_white, 0, 0, UiFx.SHADOW);
}
