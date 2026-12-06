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
    // part B
    selftest_register("legion.data", selftest_legion_data);
    selftest_register("legion.xp_levels", selftest_legion_xp);
    selftest_register("legion.bond_traits", selftest_legion_traits);
    selftest_register("legion.evolution", selftest_legion_evolution);
    selftest_register("legion.names_release", selftest_legion_names_release);
    selftest_register("legion.roster_view", selftest_legion_view);
    selftest_register("legion.save_progress", selftest_legion_save_progress);
}

function selftest__legion_swap() {
    var _G = global.__legion;
    var _k = { entries: _G.entries, next_id: _G.next_id, hall: _G.hall, set: _G.set, bonus: _G.bonus,
               dead_q: _G.dead_q, hero_died: _G.hero_died, cap_seen: _G.cap_seen, lim_seen: _G.lim_seen, souls: _G.souls, ver: _G.ver };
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
        var _st = global.__legion.cfg.limit_steps;
        assert_eq(legion_command_steps(9, _st), 0, "Command 9");
        assert_eq(legion_command_steps(10, _st), 1, "Command 10");
        assert_eq(legion_command_steps(25, _st), 2, "Command 25");
        assert_eq(legion_command_steps(50, _st), 4, "Command 50");
        assert_eq(legion_command_steps(75, _st), 6, "Command 75");
        assert_eq(legion_command_steps(100, _st), 8, "Command 100: 2 + 8 = 10 active");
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
        assert_eq(legion_used(), 2, "stored and active both use capacity");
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

// ---------------------------------------------------------------------------------------------------------------
// Part B
// ---------------------------------------------------------------------------------------------------------------

function selftest__legion_skel(_state = "stored", _lv = 5) {
    return legion_add_entry("skeleton", "undead_skeleton", 2, _lv, 1, { kind: "dev" }, _state);
}

function selftest_legion_data() {
    var _D = global.__legion.data;
    assert_true(array_length(_D.traits) >= 10, "at least 10 traits");
    var _neg = 0;
    for (var _i = 0; _i < array_length(_D.traits); _i++) {
        var _t = _D.traits[_i];
        assert_true(_t.weight > 0, _t.id + " weight");
        if (!_t.good) _neg += 1;
    }
    assert_true(_neg >= 2, "negative traits exist");
    var _ln = legion_line("bone_guard");
    assert_true(_ln != undefined, "bone_guard line");
    assert_eq(array_length(_ln.stages), 2, "two stages");
    assert_eq(_ln.stages[0].level_req, 10, "Skeleton Warrior at level 10");
    assert_eq(_ln.stages[0].soul_cost, 3, "for 3 Souls");
    assert_eq(_ln.stages[1].level_req, 25, "Bone Knight at level 25");
    assert_eq(_ln.stages[1].soul_cost, 8, "for 8 Souls");
    for (var _s = 0; _s < array_length(_ln.stages); _s++) assert_true(actor_def(_ln.stages[_s].def) != undefined, _ln.stages[_s].def + " is an actor def");
    assert_eq(legion_line_of("skeleton"), "bone_guard", "species -> line");
    assert_eq(legion_line_of("wolf"), "", "a line without data is no line");
    return true;
}

function selftest_legion_xp() {
    var _k = selftest__legion_swap();
    try {
        for (var _l = 1; _l <= 30; _l += 7) assert_eq(legion_xp_next(_l), floor(0.5 * stats_xp_next(_l) + 0.5), "xp_next(" + string(_l) + ") = half the hero's");
        assert_eq(legion_xp_next(100), 0, "nothing past 100");
        var _n1 = legion_xp_next(1);
        var _r = legion_xp_step(1, 0, _n1, 5);
        assert_eq(string(_r[0]) + "/" + string(_r[1]) + "/" + string(_r[2]), "2/0/1", "exact amount = one level");
        _r = legion_xp_step(1, 0, 99999999, 5);
        assert_eq(_r[0], 5, "stops at the cap");
        assert_true(_r[1] < legion_xp_next(5), "XP is held below the next level at the cap");
        _r = legion_xp_step(5, 0, 1000, 5);
        assert_eq(_r[2], 0, "no levels at the cap");
        assert_eq(legion_hero_xp_frac(0), 1, "alone: all of it");
        assert_near(legion_hero_xp_frac(1), 0.5, 0.0001, "one summon: half and half");
        assert_near(legion_hero_xp_frac(2), 1 / 3, 0.001, "two summons: a third");
        assert_near(legion_hero_xp_frac(10), 0.3333, 0.0001, "never below a third");
        var _s = legion_xp_split(100, [1], 0);
        assert_eq(_s[0], 50, "one summon gets 50");
        _s = legion_xp_split(90, [1, 1], 0);
        assert_eq(_s[0] + _s[1], 60, "two summons share two thirds");
        _s = legion_xp_split(90, [3, 1], 0);
        assert_eq(_s[0], 45, "by damage dealt");
        _s = legion_xp_split(90, [1, 1, 1, 1, 1, 1], 0);
        assert_eq(_s[0], 10, "six summons: each a sixth of two thirds, so each share only gets smaller");
        _s = legion_xp_split(100, [1], 0.2);
        assert_eq(_s[0], 60, "xp_share_pct is a perk on top");
        _s = legion_xp_split(1, [1], 0);
        assert_eq(_s[0], 1, "at least 1");
        assert_eq(legion_level_cap(undefined), 1, "no hero: level 1");
        legion_bonus_set("st", "level_cap", 5);
        assert_eq(legion_level_cap(undefined), 6, "level_cap bonus");
        legion_bonus_set("st", "level_cap", 99);
        var _e = selftest__legion_skel("stored", 1);
        _e.hp = 3;
        legion_xp_add(_e, 999999999);
        assert_eq(_e.level, 100, "hero level + 99 caps at 100");
        assert_eq(_e.hp, -1, "level-up heals fully");
    } finally { selftest__legion_restore(_k); }
    return true;
}

function selftest_legion_traits() {
    var _k = selftest__legion_swap();
    try {
        assert_eq(array_length(legion_traits_roll(1, [0.99, 0, 0, 0])), 0, "quality 1: first needs roll < 0.65");
        assert_eq(array_length(legion_traits_roll(1, [0.5, 0, 0.99, 0])), 1, "second needs roll < 0.1");
        assert_eq(array_length(legion_traits_roll(1, [0.5, 0, 0.05, 0.5])), 2, "two traits");
        assert_eq(array_length(legion_traits_roll(0, [0.2, 0, 0, 0])), 0, "quality 0: first needs roll < 0.15");
        var _two = legion_traits_roll(1, [0.1, 0, 0.01, 0]);
        assert_true(_two[0] != _two[1], "no duplicates");
        var _D = global.__legion.data;
        for (var _s = 0; _s < 50; _s++) {
            var _r = legion_traits_roll(0.9, [0.01, _s / 50, 0.01, ((_s * 7) mod 50) / 50]);
            for (var _i = 0; _i < array_length(_r); _i++) assert_true(legion_trait(_r[_i]).good, "no negative trait at quality 0.9");
        }
        var _neg = false;
        for (var _s2 = 0; _s2 < 50; _s2++) {
            var _r2 = legion_traits_roll(0.2, [0.01, _s2 / 50, 0, 0]);
            if (array_length(_r2) > 0 && !legion_trait(_r2[0]).good) _neg = true;
        }
        assert_true(_neg, "negative traits can roll below quality 0.4");
        var _e = selftest__legion_skel();
        _e.traits = ["sturdy", "brittle"];
        assert_near(legion_trait_mult(_e, "hp_mult"), 1.15 * 0.8, 0.0001, "trait multipliers multiply");
        assert_eq(legion_trait_add(_e[$ "id"], "keen"), "", "third trait");
        assert_eq(legion_trait_add(_e[$ "id"], "swift"), "full", "max 3");
        assert_eq(legion_trait_add(_e[$ "id"], "nope"), "trait", "unknown trait");
        assert_eq(legion_trait_add(_e[$ "id"], "keen"), "has", "no repeats");
        _e.bond = 0;
        legion_bond_add(_e, 10);
        assert_near(_e.bond, 10, 0.0001, "plain bond gain");
        legion_bonus_set("st", "bond_gain_pct", 0.5);
        _e.bond = 0;
        legion_bond_add(_e, 10);
        assert_near(_e.bond, 15, 0.0001, "bond_gain_pct");
        legion_bond_add(_e, 1000);
        assert_eq(_e.bond, 100, "bond caps at 100");
        _e.traits = ["loyal"];
        legion_bonus_set("st", "bond_gain_pct", 0);
        _e.bond = 0;
        legion_bond_add(_e, 10);
        assert_near(_e.bond, 15, 0.0001, "loyal x1.5");
        assert_near(legion_bond_factor(50), 1.05, 0.0001, "bond 50 = +5%");
        assert_near(legion_bond_factor(50.9), 1.05, 0.0001, "whole bond points only");
    } finally { selftest__legion_restore(_k); }
    return true;
}

function selftest_legion_evolution() {
    var _k = selftest__legion_swap();
    try {
        var _c = legion_evolve_codes(5, 10, 0, 3, 0, 1);
        assert_eq(util_str_join(_c, ","), "level,souls,capacity", "every reason is listed");
        assert_eq(array_length(legion_evolve_codes(10, 10, 3, 3, 1, 1)), 0, "all met");
        assert_eq(array_length(legion_evolve_codes(10, 10, 3, 3, 0, 1)), 1, "capacity alone");
        var _e = selftest__legion_skel("stored", 5);
        _e.name = "Rattle"; _e.kills = 7; _e.xp = 12; _e.bond = 33; _e.traits = ["sturdy"]; _e.hp = 4;
        assert_true(array_length(legion_evolve_reasons(_e)) >= 1, "refused below level 10");
        assert_eq(legion_evolve(_e[$ "id"]), "refused", "evolve refuses");
        assert_eq(_e.undead_def, "undead_skeleton", "unchanged");
        _e.level = 10;
        soul_set(0);
        assert_true(array_length(legion_evolve_reasons(_e)) >= 1, "refused without Souls");
        soul_set(10);
        assert_eq(array_length(legion_evolve_reasons(_e)), 0, "level 10, Souls: allowed (no hero = no capacity limit)");
        assert_eq(legion_evolve(_e[$ "id"]), "", "evolves");
        assert_eq(_e.undead_def, "undead_skeleton_warrior", "Skeleton Warrior");
        assert_eq(_e.tier, 3, "tier 3");
        assert_eq(soul_count(), 7, "3 Souls spent");
        assert_eq(_e.souls_invested, 3, "invested");
        assert_eq(_e.name + "/" + string(_e.kills) + "/" + string(_e.xp) + "/" + string(_e.bond) + "/" + _e.traits[0], "Rattle/7/12/33/sturdy", "identity persists");
        assert_eq(_e.hp, -1, "full heal");
        assert_eq(_e.evo_stage, 1, "stage");
        _e.level = 24;
        assert_true(array_length(legion_evolve_reasons(_e)) >= 1, "Bone Knight needs level 25");
        _e.level = 25;
        soul_set(8);
        assert_eq(legion_evolve(_e[$ "id"]), "", "Bone Knight");
        assert_eq(_e.undead_def, "undead_bone_knight", "def");
        assert_eq(soul_count(), 0, "8 Souls spent");
        assert_true(legion_evolve_next(_e) == undefined, "last stage");
        assert_true(array_length(legion_evolve_reasons(_e)) == 1, "fully evolved says so");
        var _w = legion_add_entry("wolf", "undead_wolf", 2, 50, 1, {}, "stored");
        assert_true(legion_evolve_next(_w) == undefined, "no line, no evolution");
    } finally { selftest__legion_restore(_k); }
    return true;
}

function selftest_legion_names_release() {
    var _k = selftest__legion_swap();
    try {
        assert_eq(legion_name_clean("  Bone  "), "Bone", "trimmed");
        assert_eq(legion_name_clean("   "), "", "blank");
        var _e = selftest__legion_skel();
        var _id = _e[$ "id"];
        assert_eq(legion_rename(_id, "  Grim "), "", "rename ok");
        assert_eq(_e.name, "Grim", "trimmed name stored");
        assert_eq(legion_rename(_id, "   "), "empty", "empty refused");
        assert_eq(legion_rename(_id, "12345678901234567"), "long", "17 characters refused");
        assert_eq(legion_rename(_id, "1234567890123456"), "", "16 characters ok");
        assert_eq(legion_rename(9999, "x"), "unknown", "unknown id");
        var _nm = legion_name_default("skeleton");
        assert_true(string_length(_nm) >= 1 && string_length(_nm) <= 16, "default names fit");
        assert_eq(legion_dismantle_souls(0, 2), 0, "tier 2, nothing invested");
        assert_eq(legion_dismantle_souls(5, 2), 2, "floor(0.5 x 5)");
        assert_eq(legion_dismantle_souls(0, 3), 1, "tier 3 returns at least 1");
        assert_eq(legion_dismantle_souls(1, 3), 1, "min 1");
        assert_eq(legion_dismantle_souls(8, 4), 4, "half");
        soul_set(0);
        _e.souls_invested = 6;
        _e.tier = 3;
        assert_eq(legion_dismantle(_id), "", "dismantle");
        assert_eq(soul_count(), 3, "Souls returned");
        assert_true(legion_entry(_id) == undefined, "entry gone");
        assert_eq(array_length(legion_hall()), 0, "no Hall record for a dismantle");
        var _f = selftest__legion_skel();
        assert_eq(legion_release(_f[$ "id"]), "", "release");
        assert_eq(soul_count(), 3, "release returns nothing");
        assert_eq(array_length(legion_hall()), 0, "no Hall record for a release");
        assert_eq(legion_release(_f[$ "id"]), "unknown", "twice is unknown");
        assert_eq(legion_used(), 0, "capacity freed");
    } finally { selftest__legion_restore(_k); }
    return true;
}

function selftest_legion_view() {
    var _k = selftest__legion_swap();
    try {
        var _a = selftest__legion_skel("active", 3); _a.name = "Bravo"; _a.kills = 1;
        var _b = selftest__legion_skel("stored", 9); _b.name = "alpha"; _b.kills = 5;
        var _c = legion_add_entry("wolf", "undead_wolf", 2, 6, 1, {}, "stored"); _c.name = "Charlie"; _c.tier = 4; _c.kills = 3;
        var _v = [];
        legion_view("level", "all", "", _v);
        assert_eq(_v[0].name + _v[1].name + _v[2].name, "alphaCharlieBravo", "by level, high first");
        legion_view("name", "all", "", _v);
        assert_eq(_v[0].name + _v[1].name + _v[2].name, "alphaBravoCharlie", "by name, case-insensitive");
        legion_view("tier", "all", "", _v);
        assert_eq(_v[0].name, "Charlie", "by tier");
        legion_view("kills", "all", "", _v);
        assert_eq(_v[0].name, "alpha", "by kills");
        legion_view("state", "all", "", _v);
        assert_eq(_v[0].name, "Bravo", "summoned first");
        legion_view("species", "all", "", _v);
        assert_eq(_v[2].species, "wolf", "by species");
        legion_view("level", "active", "", _v);
        assert_eq(array_length(_v), 1, "filter: summoned");
        legion_view("level", "stored", "", _v);
        assert_eq(array_length(_v), 2, "filter: stored");
        legion_view("level", "all", "CHAR", _v);
        assert_eq(array_length(_v), 1, "search by name");
        legion_view("level", "all", "wolf", _v);
        assert_eq(array_length(_v), 1, "search by species");
        legion_view("level", "all", "zzz", _v);
        assert_eq(array_length(_v), 0, "no match");
    } finally { selftest__legion_restore(_k); }
    return true;
}

function selftest_legion_save_progress() {
    var _k = selftest__legion_swap();
    try {
        var _G = global.__legion;
        var _e = selftest__legion_skel("stored", 12);
        _e.xp = 77; _e.bond = 41.5; _e.traits = ["sturdy", "swift", "bogus_trait"]; _e.evo_stage = 1; _e.souls_invested = 3; _e.name = "Marrow";
        var _id = _e[$ "id"];
        log_set_expected(true);
        legion__load(json_parse(json_stringify(legion__save())), {});
        log_set_expected(false);
        var _r = legion_entry(_id);
        assert_true(_r != undefined, "entry back");
        assert_eq(_r.level, 12, "level");
        assert_eq(_r.xp, 77, "xp");
        assert_near(_r.bond, 41.5, 0.001, "bond");
        assert_eq(util_str_join(_r.traits, "+"), "sturdy+swift", "unknown trait dropped");
        assert_eq(_r.evo_stage, 1, "stage");
        assert_eq(_r.souls_invested, 3, "invested");
        assert_eq(_r.name, "Marrow", "name");
        assert_eq(_r.line, "bone_guard", "line");
        assert_true(!variable_struct_exists(_r, "hud_txt"), "HUD cache is not saved");
        legion_hud_text(_r);
        assert_eq(legion_hud_text(_r), T("legion.hud.name", ["Marrow", 12]), "HUD text");
    } finally {
        log_set_expected(false);
        selftest__legion_restore(_k);
    }
    return true;
}
