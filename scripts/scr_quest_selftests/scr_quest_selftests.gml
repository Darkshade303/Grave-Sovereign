// scr_quest_selftests (IDE folder Quests) — Step 39 selftests (`selftest quest`). Synthetic quests are added for the
// duration of a test and events are handed straight to the quest system; quests, flags and the log are restored.

/// @function selftest_register_quest()
function selftest_register_quest() {
    selftest_register("quest.data_valid", selftest_quest_data);
    selftest_register("quest.objective_counts", selftest_quest_objectives);
    selftest_register("quest.branch_and_deliver", selftest_quest_branch);
    selftest_register("quest.failure_paths", selftest_quest_failure);
    selftest_register("quest.tracker_limit", selftest_quest_tracker);
    selftest_register("quest.save_and_templates", selftest_quest_save);
    selftest_register("quest.validator", selftest_quest_validator);
}

function selftest__quest_begin() {
    var _Q = global.__quest;
    var _st = { save: quest__save(), defs: util_struct_copy(_Q.defs), ids: [], story: story__save(), quiet: _Q.quiet };
    array_copy(_st.ids, 0, _Q.ids, 0, array_length(_Q.ids));
    _Q.quiet = true;
    quest__load(undefined, {});
    story__load(undefined, {});
    return _st;
}

function selftest__quest_end(_st) {
    var _Q = global.__quest;
    _Q.defs = _st.defs;
    _Q.ids = _st.ids;
    quest__load(_st.save, {});
    story__load(_st.story, {});
    _Q.quiet = _st.quiet;
}

/// Compiles synthetic quests (they must be valid) and adds them.
function selftest__quest_add(_rows) {
    var _Q = global.__quest;
    var _errs = [];
    var _list = quest_compile_line({ quests: _rows }, "selftest", _errs);
    assert_eq(array_length(_errs), 0, "synthetic quests are valid: " + string(_errs));
    for (var _i = 0; _i < array_length(_list); _i++) {
        _Q.defs[$ _list[_i].qid] = _list[_i];
        array_push(_Q.ids, _list[_i].qid);
    }
}

function selftest__quest_row(_id, _stages) {
    return { id: _id, name: "quest.test.stress", summary: "quest.test.stress", stages: _stages };
}

function selftest__quest_obj(_id, _kind, _fields) {
    _fields[$ "id"] = _id;
    _fields.kind = _kind;
    _fields.text = "quest.test.stress";
    return _fields;
}

function selftest__quest_n(_qid, _oid) {
    var _objs = quest_stage_objectives(_qid);
    for (var _i = 0; _i < array_length(_objs); _i++) if (_objs[_i].oid == _oid) return quest_objective_count(_qid, _objs[_i]);
    return -1;
}

function selftest__quest_kill(_def, _credit, _zone) {
    quest__on_event("actor_killed", { def_id: _def, credit: { kind: _credit }, map_id: "overworld", pos_x: 0, pos_y: 0, zone_id: _zone });
}

function selftest_quest_data() {
    assert_eq(global.__quest.errors, 0, "data/quests loads without errors (see log)");
    assert_true(quest_def("test_chain") != undefined && quest_def("test_template#7") != undefined, "test quests and instance ids resolve");
    return true;
}

function selftest_quest_objectives() {
    var _st = selftest__quest_begin();
    selftest__quest_add([selftest__quest_row("st_all", [{ id: "a", objectives: [
        selftest__quest_obj("def", "kill", { def: "green_slime", count: 9 }),
        selftest__quest_obj("tag", "kill", { tag: "ooze", credit: "minion", count: 9 }),
        selftest__quest_obj("zone", "kill", { zone: "st_zone", count: 9 }),
        selftest__quest_obj("gain", "collect", { item: "slime_gel", mode: "gain", count: 9 }),
        selftest__quest_obj("have", "collect", { item: "slime_gel", count: 99 }),
        selftest__quest_obj("craft", "craft", { item: "slime_gel", count: 9 }),
        selftest__quest_obj("raise", "raise", { species: "green_slime", tier: 2, count: 9 }),
        selftest__quest_obj("level", "level", { level: 90 }),
        selftest__quest_obj("event", "event", { "event": "st_event", "match": { screen: "x" }, count: 9 }),
        selftest__quest_obj("talk", "talk", { npc: "test_talker", count: 9 }),
        selftest__quest_obj("fish", "fish", { count: 9 })
    ] }])]);
    assert_true(quest_start("st_all"), "starts");
    selftest__quest_kill("green_slime", "player", "");
    selftest__quest_kill("blue_slime", "minion", "st_zone");
    assert_eq(selftest__quest_n("st_all", "def"), 1, "kill by def");
    assert_eq(selftest__quest_n("st_all", "tag"), 1, "kill by tag with minion credit");
    assert_eq(selftest__quest_n("st_all", "zone"), 1, "kill by zone");
    quest__on_event("item_picked_up", { def_id: "slime_gel", count: 2 });
    assert_eq(selftest__quest_n("st_all", "gain"), 2, "collect gain counts pickups");
    var _before = inv_count_def(inv_backpack(), "slime_gel");
    inv_add(inv_backpack(), item_create("slime_gel", 2));
    quest__on_event("inv_changed", {});
    assert_eq(selftest__quest_n("st_all", "have"), min(99, _before + 2), "collect have counts the pack");
    inv_remove_def(inv_backpack(), "slime_gel", 2);
    quest__on_event("inv_changed", {});
    assert_eq(selftest__quest_n("st_all", "have"), min(99, _before), "and goes down again");
    quest__on_event("item_crafted", { recipe: "any", outputs: ["slime_gel"] });
    assert_eq(selftest__quest_n("st_all", "craft"), 1, "craft by output");
    quest__on_event("raise_succeeded", { def_id: "green_slime", tier: 1 });
    quest__on_event("raise_succeeded", { def_id: "green_slime", tier: 2 });
    assert_eq(selftest__quest_n("st_all", "raise"), 1, "raise by species and tier");
    quest__on_event("level_up", { level: 90 });
    assert_eq(selftest__quest_n("st_all", "level"), 1, "level");
    quest__on_event("st_event", { screen: "y" });
    quest__on_event("st_event", { screen: "x" });
    assert_eq(selftest__quest_n("st_all", "event"), 1, "event with payload match");
    quest__on_event("dialogue_ended", { npc: -1, npc_def: "test_talker", node: "hub" });
    assert_eq(selftest__quest_n("st_all", "talk"), 1, "talk");
    assert_true(quest_advance("st_all", "fish", 3) && selftest__quest_n("st_all", "fish") == 3, "dev advance");
    selftest__quest_end(_st);
    return true;
}

function selftest_quest_branch() {
    var _st = selftest__quest_begin();
    var _row = selftest__quest_row("st_br", [
        { id: "one", objectives: [selftest__quest_obj("e", "event", { "event": "st_go" })],
          next: [{ "if": "flag('test.a') == 1", stage: "left" }, { stage: "right" }] },
        { id: "left", objectives: [selftest__quest_obj("e", "event", { "event": "st_go" })], next: { "end": "completed", outcome: "l" } },
        { id: "right", objectives: [
            selftest__quest_obj("have", "collect", { item: "slime_gel", count: 1 }),
            selftest__quest_obj("give", "deliver", { item: "slime_gel", npc: "test_talker" }),
            selftest__quest_obj("secret", "event", { "event": "st_secret", hidden: true, optional: true, reveal_if: "flag('test.b')" })
        ], next: { "end": "completed", outcome: "r" } }
    ]);
    _row.turn_in = "test_talker";
    selftest__quest_add([_row]);
    quest_start("st_br");
    story_flag_set("test.a", 1);
    quest__on_event("st_go", {});
    quest_flush();
    assert_eq(quest_stage("st_br"), "left", "conditional branch");
    quest__on_event("st_go", {});
    quest_flush();
    assert_true(quest_is_ready("st_br") && quest_outcome("st_br") == "l", "ends ready for the turn-in");
    quest__on_event("dialogue_ended", { npc: -1, npc_def: "test_talker", node: "x" });
    quest_flush();
    assert_eq(quest_state("st_br"), "completed", "turned in");

    quest_reset("st_br");
    story_flag_set("test.a", 0);
    var _had = inv_count_def(inv_backpack(), "slime_gel");
    quest_start("st_br");
    quest__on_event("st_go", {});
    quest_flush();
    assert_eq(quest_stage("st_br"), "right", "unconditional branch");
    var _objs = quest_stage_objectives("st_br");
    assert_true(!quest_objective_visible("st_br", _objs[2]), "hidden objective is hidden");
    story_flag_set("test.b", true);
    quest_poll_slow(0);
    assert_true(quest_objective_visible("st_br", _objs[2]), "reveal_if shows it");
    inv_add(inv_backpack(), item_create("slime_gel", 1));
    quest__on_event("dialogue_ended", { npc: -1, npc_def: "test_talker", node: "x" });
    quest_flush();
    assert_eq(quest_state("st_br"), "completed", "delivery and turn-in in one talk");
    assert_eq(quest_outcome("st_br"), "r", "outcome of the branch");
    assert_eq(inv_count_def(inv_backpack(), "slime_gel"), _had, "the delivered item is gone");
    selftest__quest_end(_st);
    return true;
}

function selftest_quest_failure() {
    var _st = selftest__quest_begin();
    var _timed = selftest__quest_row("st_time", [{ id: "a", objectives: [selftest__quest_obj("e", "event", { "event": "st_go" })] }]);
    _timed.failure = { timeout: 1 };
    _timed.repeatable = true;
    _timed.cooldown_h = 1;
    var _cond = selftest__quest_row("st_cond", [{ id: "a", objectives: [selftest__quest_obj("e", "event", { "event": "st_go" })] }]);
    _cond.failure = { expr: "flag('test.b')", on_fail: [{ type: "flag", key: "test.a", value: 5 }] };
    var _death = selftest__quest_row("st_death", [{ id: "a", objectives: [selftest__quest_obj("s", "survive", { seconds: 10 })] }]);
    var _main = selftest__quest_row("st_main", [{ id: "a", objectives: [selftest__quest_obj("e", "event", { "event": "st_go" })] }]);
    _main.type = "main";
    _main.failure = { fail_on_death: true };
    selftest__quest_add([_timed, _cond, _death, _main]);
    quest_start("st_time");
    quest_start("st_cond");
    quest_start("st_death");
    quest_start("st_main");
    quest_poll_slow(1);
    quest_poll_slow(1);
    assert_eq(selftest__quest_n("st_death", "s"), 2, "survive counts seconds");
    assert_eq(quest_state("st_time"), "active", "no timeout yet");
    assert_true(!quest_abandon("st_main"), "main quests cannot be abandoned");
    quest_get("st_time").started_at -= 61;
    story_flag_set("test.b", true);
    quest_poll_slow(0);
    assert_eq(quest_get("st_time").reason, "timeout", "timeout fails");
    assert_eq(quest_get("st_cond").reason, "condition", "expression fails");
    assert_eq(story_flag_get("test.a"), 5, "on_fail ran");
    quest__on_hero_died({});
    assert_eq(quest_state("st_main"), "failed", "fail_on_death");
    assert_eq(selftest__quest_n("st_death", "s"), 0, "death restarts survive");
    quest_get("st_time").again_at = clock_total();
    quest_refresh();
    assert_eq(quest_state("st_time"), "locked", "a repeatable quest is forgotten after the cooldown");
    assert_true(quest_start("st_time"), "and can be taken again");
    assert_true(quest_abandon("st_death") && quest_state("st_death") == "abandoned", "abandon");
    selftest__quest_end(_st);
    return true;
}

function selftest_quest_tracker() {
    var _st = selftest__quest_begin();
    var _rows = [];
    for (var _i = 0; _i < 5; _i++) {
        var _r = selftest__quest_row("st_t" + string(_i), [{ id: "a", objectives: [selftest__quest_obj("e", "event", { "event": "st_go" })] }]);
        if (_i == 4) _r.type = "main";
        array_push(_rows, _r);
    }
    selftest__quest_add(_rows);
    for (var _k = 0; _k < 5; _k++) quest_start("st_t" + string(_k));
    var _t = quest_tracked();
    assert_eq(array_length(_t), 3, "at most 3 tracked");
    assert_eq(_t[0], "st_t4", "the main quest is tracked and listed first");
    assert_true(!quest_track("st_t3", true), "a fourth is refused");
    quest_track("st_t1", false);
    assert_true(quest_track("st_t3", true), "after untracking one it fits");
    selftest__quest_end(_st);
    return true;
}

function selftest_quest_save() {
    var _st = selftest__quest_begin();
    selftest__quest_add([selftest__quest_row("st_sv", [
        { id: "a", objectives: [selftest__quest_obj("k", "kill", { def: "green_slime", count: 3 })] },
        { id: "b", objectives: [selftest__quest_obj("e", "event", { "event": "st_go" })] }])]);
    quest_start("st_sv");
    selftest__quest_kill("green_slime", "player", "");
    selftest__quest_kill("green_slime", "player", "");
    var _inst = quest_instantiate("test_template", { species: "blue_slime", count: 4, name: "Blue slime" }, 2);
    assert_true(_inst != "" && quest_start(_inst), "instance starts");
    selftest__quest_kill("blue_slime", "player", "");
    var _text = json_stringify(quest__save());
    quest__load(undefined, {});
    assert_eq(quest_state("st_sv"), "locked", "a new game has no quests");
    quest__load(json_parse(_text), {});
    assert_eq(selftest__quest_n("st_sv", "k"), 2, "counter restored");
    assert_eq(selftest__quest_n(_inst, "kill"), 1, "instance counter restored");
    assert_eq(quest_args(_inst).count, 4, "instance params restored");
    assert_eq(array_length(quest_tracked()), 2, "tracking restored");
    selftest__quest_kill("green_slime", "player", "");
    quest_flush();
    assert_eq(quest_stage("st_sv"), "b", "counting goes on after the load");
    // a stage that no longer exists falls back to the one at its place
    var _doc = json_parse(json_stringify(quest__save()));
    _doc.quests.st_sv.stage = "gone";
    quest__load(_doc, {});
    assert_eq(quest_stage("st_sv"), "b", "removed stage falls back");
    quest_get(_inst).expires_at = clock_total();
    quest_refresh();
    assert_eq(quest_get(_inst).reason, "expired", "an expired running instance fails");
    quest_refresh();
    assert_eq(quest_state(_inst), "locked", "and is purged");
    selftest__quest_end(_st);
    return true;
}

function selftest_quest_validator() {
    var _errs = [];
    var _bad = selftest__quest_row("st_bad", [
        { id: "a", objectives: [selftest__quest_obj("boss", "kill", { def: "no_such_monster" }), selftest__quest_obj("odd", "dance", {})], next: "nowhere" },
        { id: "orphan", objectives: [] }]);
    quest_compile_line({ quests: [_bad] }, "planted.json", _errs);
    var _all = util_str_join(_errs, "\n");
    assert_true(string_pos("planted.json :: st_bad :: a.boss :: unknown actor def 'no_such_monster'", _all) > 0, "names file, quest and objective: " + _all);
    assert_true(string_pos("unknown kind 'dance'", _all) > 0, "unknown kind");
    assert_true(string_pos("unknown stage 'nowhere'", _all) > 0, "next target");
    assert_true(string_pos("never reached", _all) > 0, "unreachable stage");
    return true;
}
