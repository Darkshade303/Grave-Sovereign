/// scr_legion_selftests (IDE folder Magic) — Step 25 selftests (`legion.*`). The live legion state is swapped out and
/// restored; entries made here have no actors.

/// @function selftest_register_legion()
function selftest_register_legion() {
    selftest_register("legion.limits_and_bonuses", selftest_legion_limits);
    selftest_register("legion.permadeath", selftest_legion_permadeath);
    selftest_register("legion.hero_death_order", selftest_legion_hero_death);
    selftest_register("legion.stances", selftest_legion_stances);
    selftest_register("legion.stuck_and_heal", selftest_legion_stuck);
    selftest_register("legion.save_roundtrip", selftest_legion_save);
}

function selftest__legion_swap() {
    var _G = global.__legion;
    var _k = { entries: _G.entries, next_id: _G.next_id, hall: _G.hall, set: _G.set, bonus: _G.bonus,
               dead_q: _G.dead_q, hero_died: _G.hero_died, cap_seen: _G.cap_seen, lim_seen: _G.lim_seen };
    _G.entries = []; _G.hall = []; _G.set = legion__settings_default(); _G.bonus = {}; _G.dead_q = []; _G.hero_died = false;
    return _k;
}

function selftest__legion_restore(_k) {
    var _G = global.__legion;
    var _n = variable_struct_get_names(_k);
    for (var _i = 0; _i < array_length(_n); _i++) _G[$ _n[_i]] = _k[$ _n[_i]];
}

function selftest__legion_add(_state = "active") {
    return legion_add_entry("wolf", "undead_wolf", 2, 3, 0.8, { kind: "dev" }, _state);
}

function selftest_legion_limits() {
    var _k = selftest__legion_swap();
    try {
        assert_eq(legion_limit_calc(2, 0, 12), 2, "base limit");
        assert_eq(legion_limit_calc(3, 0, 12), 3, "Command 25");
        assert_eq(legion_limit_calc(2, 20, 12), 12, "capped at 12");
        assert_eq(legion_limit_calc(0, 0, 12), 1, "at least 1");
        legion_bonus_set("st_a", "capacity", 4);
        legion_bonus_set("st_a", "capacity", 4);
        assert_eq(legion_bonus("capacity"), 4, "same source is idempotent");
        legion_bonus_set("st_b", "capacity", 2);
        assert_eq(legion_bonus("capacity"), 6, "sources add");
        legion_bonus_set("st_a", "capacity", 0);
        assert_eq(legion_bonus("capacity"), 2, "removed");
        assert_true(!legion_bonus_set("st_a", "nope", 1), "unknown key");
        selftest__legion_add("stored");
        selftest__legion_add("active");
        assert_eq(legion_used(), 4, "stored and active both use capacity");
        assert_eq(legion_active_count(), 1, "active count");
    } finally { selftest__legion_restore(_k); }
    return true;
}

function selftest_legion_permadeath() {
    var _k = selftest__legion_swap();
    try {
        var _a = selftest__legion_add(), _b = selftest__legion_add();
        var _ida = _a[$ "id"], _idb = _b[$ "id"];
        legion__queue_death(_ida, "selftest", "");
        legion__queue_death(_ida, "again", "");
        legion__queue_death(_idb, "selftest", "");
        legion_resolve();
        assert_eq(array_length(global.__legion.entries), 0, "two deaths in one frame");
        assert_eq(array_length(legion_hall()), 2, "one record each");
        assert_eq(legion_hall()[0].cause, "selftest", "cause");
        assert_eq(legion_used(), 0, "capacity freed");
        assert_true(selftest__legion_add()[$ "id"] > _idb, "ids are not reused");
    } finally { selftest__legion_restore(_k); }
    return true;
}

function selftest_legion_hero_death() {
    var _k = selftest__legion_swap();
    try {
        for (var _order = 0; _order < 2; _order++) {
            var _G = global.__legion;
            _G.entries = []; _G.hall = [];
            var _a = selftest__legion_add(), _b = selftest__legion_add();
            _b.hp = 7;
            if (_order == 0) { _G.hero_died = true; legion__queue_death(_a[$ "id"], "st", ""); }
            else { legion__queue_death(_a[$ "id"], "st", ""); _G.hero_died = true; }
            legion_resolve();
            assert_eq(array_length(_G.entries), 1, "the dead one is gone");
            assert_eq(_G.entries[0].state, "stored", "the survivor is stored");
            assert_eq(_G.entries[0].hp, 7, "hp unchanged");
            assert_eq(array_length(_G.hall), 1, "one record");
        }
    } finally { selftest__legion_restore(_k); }
    return true;
}

function selftest_legion_stances() {
    var _C = global.__legion.cfg;
    assert_true(legion_stance_wants("aggressive", 200, 300, false, false, _C), "aggressive engages in range");
    assert_true(!legion_stance_wants("aggressive", 100, 400, true, true, _C), "aggressive leash");
    assert_true(!legion_stance_wants("defensive", 50, 200, false, false, _C), "defensive waits");
    assert_true(legion_stance_wants("defensive", 50, 200, true, false, _C), "defensive answers a threat");
    assert_true(legion_stance_wants("defensive", 50, 100, false, false, _C), "defensive guards the hero");
    assert_true(!legion_stance_wants("support", 10, 50, true, false, _C), "support ignores others");
    assert_true(legion_stance_wants("support", 10, 50, false, true, _C), "support takes the hero's target");
    assert_true(!legion_stance_wants("passive", 5, 5, true, true, _C), "passive never");
    return true;
}

function selftest_legion_stuck() {
    var _C = global.__legion.cfg;
    assert_true(!legion_should_teleport(100, 0, 0, 0, _C), "fine");
    assert_true(legion_should_teleport(500, 0, 0, 0, _C), "too far");
    assert_true(legion_should_teleport(100, 2.1, 0, 0, _C), "not moving");
    assert_true(legion_should_teleport(100, 0, 3.1, 0, _C), "no path");
    assert_true(!legion_should_teleport(500, 5, 5, 1, _C), "locked");
    assert_near(legion_stored_heal(50, 100, 10, 0.02), 70, 0.001, "2 % per game minute");
    assert_near(legion_stored_heal(90, 100, 60, 0.02), 100, 0.001, "capped");
    return true;
}

function selftest_legion_save() {
    var _k = selftest__legion_swap();
    try {
        var _G = global.__legion;
        var _a = selftest__legion_add("stored");
        _a.hp = 12; _a.hp_max = 40; _a.stance_override = "passive";
        selftest__legion_add("active");
        legion__queue_death(_G.entries[1][$ "id"], "st", "");
        legion_resolve();
        legion_add_entry("ghost", "undead_not_a_thing", 1, 1, 1, {}, "active");
        legion_command("stance", "aggressive");
        legion_command("formation", "ring");
        legion_command("follow", 2);
        var _next = _G.next_id;
        log_set_expected(true);
        legion__load(json_parse(json_stringify(legion__save())), {});
        log_set_expected(false);
        assert_eq(array_length(_G.entries), 2, "entries");
        assert_eq(_G.entries[0].hp, 12, "hp");
        assert_eq(_G.entries[0].stance_override, "passive", "override");
        assert_true(_G.entries[1].broken && _G.entries[1].state == "stored", "unknown def is broken and stored");
        assert_eq(array_length(_G.hall), 1, "hall");
        assert_eq(_G.set.stance + " " + _G.set.formation + " " + string(_G.set.follow), "aggressive ring 2", "settings");
        assert_eq(_G.next_id, _next, "id counter");
    } finally {
        log_set_expected(false);
        selftest__legion_restore(_k);
    }
    return true;
}
