/// scr_necro_selftests (IDE folder Magic) — Step 24 selftests (`necro.*`). The live legion / soul state is swapped
/// out and restored; test corpses use ACTOR_SELFTEST_MAP.

/// @function selftest_register_necro()
function selftest_register_necro() {
    selftest_register("necro.decay", selftest_necro_decay);
    selftest_register("necro.raise_numbers", selftest_necro_raise);
    selftest_register("necro.souls", selftest_necro_souls);
    selftest_register("necro.capacity_and_cull", selftest_necro_capacity);
    selftest_register("necro.save_roundtrip", selftest_necro_save);
}

function selftest_necro_decay() {
    assert_near(corpse_rate(1, "clear"), 1.25, 0.0001, "summer");
    assert_near(corpse_rate(3, "snow"), 0.6, 0.0001, "winter snow");
    assert_near(corpse_rate(0, "storm"), 1.1, 0.0001, "storm");
    assert_eq(corpse_life_minutes("medium"), 3 * 1440, "medium life");
    assert_eq(corpse_stage_of(0.24), CorpseStage.FRESH, "fresh");
    assert_eq(corpse_stage_of(0.25), CorpseStage.ROTTING, "rotting");
    assert_eq(corpse_stage_of(0.65), CorpseStage.BONES, "bones");
    assert_eq(corpse_stage_of(1), CorpseStage.GONE, "gone");
    return true;
}

function selftest_necro_raise() {
    assert_eq(legion_raise_level(10, 1, 50), 6, "L1");
    assert_eq(legion_raise_level(10, 5, 50), 8, "L5");
    assert_eq(legion_raise_level(10, 10, 50), 10, "L10");
    assert_eq(legion_raise_level(40, 1, 12), 12, "capped by the hero");
    assert_eq(legion_raise_level(1, 1, 5), 1, "at least 1");
    assert_near(legion_fail_chance(1, 0), 0.35, 0.0001, "fail L1");
    assert_near(legion_fail_chance(10, 0), 0, 0.0001, "fail L10");
    assert_near(legion_fail_chance(1, 0, 4), 0.95, 0.0001, "4 levels above: 15 % each");
    assert_near(legion_fail_chance(1, 0, 50), 0.99, 0.0001, "never hopeless");
    assert_near(legion_fail_chance(1, 0, -5), 0.35, 0.0001, "weaker corpses: no bonus");
    var _r = rng_stream_create("raise", 99);
    var _n = 0, _p = legion_fail_chance(1, 0);
    for (var _i = 0; _i < 1000; _i++) if (rng_real01(_r) < _p) _n += 1;
    assert_true(abs(_n / 10 - 35) <= 4, "failures " + string(_n / 10) + " %");
    return true;
}

function selftest_necro_souls() {
    assert_eq(soul_yield(30, "normal", CorpseStage.FRESH, 1), 5, "level 30 (4.5 rounds up)");
    assert_eq(soul_yield(1, "normal", CorpseStage.FRESH, 1), 1, "minimum 1");
    assert_eq(soul_yield(20, "elite", CorpseStage.ROTTING, 1), 4, "elite rotting");
    assert_eq(soul_yield(20, "boss", CorpseStage.BONES, 1), 0, "bones");
    var _keep = soul_count();
    try {
        soul_set(5);
        assert_true(!soul_spend(6), "not enough");
        assert_eq(soul_count(), 5, "unchanged");
        soul_set(999999);
        assert_eq(soul_count(), 9999, "cap");
    } finally { global.__legion.souls = _keep; }
    return true;
}

function selftest_necro_capacity() {
    var _G = global.__legion;
    var _keep = _G.entries, _id = _G.next_id;
    try {
        _G.entries = [];
        assert_eq(legion_tier_cost(3), 1, "tiers 1-3 take 1 capacity");
        assert_eq(legion_tier_cost(5), 2, "higher tiers take 2");
        assert_eq(T("spell.msg.capacity", [8, 6]), "Needs 8, free 6", "message");
        legion_add_entry("giant_rat", "undead_giant_rat", 1, 1, 1, {});
        legion_add_entry("wolf", "undead_wolf", 2, 1, 1, {});
        assert_eq(legion_used(), 2, "used");
        _G.entries[1].state = "dead";
        assert_eq(legion_used(), 1, "dead frees capacity");
        assert_eq(legion_active_count(), 1, "active");
        assert_true(corpse_cull_value(10, false) < corpse_cull_value(6, true), "hero kills are kept longer");
    } finally { _G.entries = _keep; _G.next_id = _id; }
    return true;
}

function selftest_necro_save() {
    var _G = global.__legion;
    var _keep = selftest__legion_swap(), _souls = _G.souls;
    var _uid = -1;
    try {
        legion_add_entry("wolf", "undead_wolf", 2, 7, 0.5, { kind: "dev" });
        soul_set(42);
        var _j = json_stringify(legion__save()), _s = json_stringify(soul__save());
        legion__load(json_parse(_j), {});
        soul__load(json_parse(_s), {});
        assert_eq(soul_count(), 42, "souls");
        assert_eq(global.__legion.entries[0].level, 7, "entry");
        _uid = combat_corpse_add_at("wolf", 3, 10, 10, ACTOR_SELFTEST_MAP);
        corpse_add_decay(_uid, 0.3);
        var _d = json_parse(json_stringify(corpse__save()));
        var _found = false;
        for (var _i = 0; _i < array_length(_d.list); _i++) if (_d.list[_i].u == _uid) { _found = true; assert_near(_d.list[_i].decay, 0.3, 0.001, "decay saved"); }
        assert_true(_found, "corpse saved");
    } finally {
        combat_corpse_remove(_uid, "selftest");
        selftest__legion_restore(_keep); _G.souls = _souls;
    }
    return true;
}
