/// scr_stats_selftests (IDE folder Actors) — Step 18 selftests: XP curve and kill tables, modifier stacking /
/// overrides / clamps / cap / NaN, expiry, lazy recompute count, milestones / perks / flags, level-up grants, attribute
/// cap, max change keeps the absolute value, save round trip, actors v1 migration (fixture), preview == commit, the
/// Character screen flow. Test actors live on ACTOR_SELFTEST_MAP (no kill XP there) and are always destroyed.

/// @function selftest_register_stats()
function selftest_register_stats() {
    selftest_register("stats.curve", selftest_stats_curve);
    selftest_register("stats.kill_tables", selftest_stats_kill_tables);
    selftest_register("stats.mod_stacking", selftest_stats_mod_stacking);
    selftest_register("stats.mod_cap", selftest_stats_mod_cap);
    selftest_register("stats.expiry", selftest_stats_expiry);
    selftest_register("stats.dirty_count", selftest_stats_dirty_count);
    selftest_register("stats.milestones", selftest_stats_milestones);
    selftest_register("stats.agility_cap", selftest_stats_agility_cap);
    selftest_register("stats.level_grants", selftest_stats_level_grants);
    selftest_register("stats.xp_levelup", selftest_stats_xp_levelup);
    selftest_register("stats.attr_cap", selftest_stats_attr_cap);
    selftest_register("stats.max_keeps_abs", selftest_stats_max_keeps_abs);
    selftest_register("stats.save_roundtrip", selftest_stats_save_roundtrip);
    selftest_register("stats.migrate_v1", selftest_stats_migrate_v1);
    selftest_register("stats.preview_matches", selftest_stats_preview_matches);
    selftest_register("stats.respec", selftest_stats_respec);
    selftest_register("ui.character_flow", selftest_ui_character_flow);
}

/// Attribute-profile test actor (dummy_humanoid: npc, hp 30) on the private map.
function selftest__stats_actor(_transient = true) {
    var _a = actor_create("dummy_humanoid", ACTOR_SELFTEST_MAP, 64, 64, { no_nudge: true, transient: _transient });
    if (_a == undefined) throw "actor_create(dummy_humanoid) failed";
    return _a;
}

function selftest__stats_cleanup() {
    actor__destroy_map_now(ACTOR_SELFTEST_MAP);
}

function selftest_stats_curve() {
    var _exp = [60, 216, 458, 780, 1178, 1651, 2196, 2811, 3495, 4248];
    for (var _i = 0; _i < 10; _i++) assert_eq(stats_xp_next(_i + 1), _exp[_i], "xp_next(" + string(_i + 1) + ")");
    assert_eq(stats_xp_total(100), 10401421, "total XP to level 100");
    assert_eq(stats_xp_next(100), 0, "nothing past the cap");
    assert_eq(stats_xp_total(1), 0, "level 1 costs nothing");
    assert_eq(stats_xp_total(3), 276, "60 + 216");
    return true;
}

function selftest_stats_kill_tables() {
    assert_near(stats_kills_per_level(1), 8, 0.0001, "K(1)");
    assert_near(stats_kills_per_level(10), 8, 0.0001, "K(10)");
    assert_near(stats_kills_per_level(20), 16.5, 0.0001, "K(20) between anchors");
    assert_near(stats_kills_per_level(30), 25, 0.0001, "K(30)");
    assert_near(stats_kills_per_level(60), 60, 0.0001, "K(60)");
    assert_near(stats_kills_per_level(90), 120, 0.0001, "K(90)");
    assert_near(stats_kills_per_level(100), 120, 0.0001, "K(100) flat above");
    assert_near(stats_diff_mult(0), 1, 0.0001, "even");
    assert_near(stats_diff_mult(3), 1.3, 0.0001, "+3");
    assert_near(stats_diff_mult(8), 1.5, 0.0001, "capped 1.5");
    assert_near(stats_diff_mult(-1), 1, 0.0001, "-1 flat");
    assert_near(stats_diff_mult(-4), 1, 0.0001, "-4 flat");
    assert_near(stats_diff_mult(-5), 0.85, 0.0001, "-5");
    assert_near(stats_diff_mult(-8), 0.4, 0.0001, "-8");
    assert_near(stats_diff_mult(-30), 0.1, 0.0001, "floor 0.1");
    assert_eq(stats_kill_xp(10, 10), 531, "4248 / 8");
    assert_eq(stats_kill_xp(5, 5), 147, "1178 / 8 = 147.25");
    assert_eq(stats_kill_xp(5, 1), floor(1178 / 8 * 1.4 + 0.5), "+4 levels: x1.4");
    assert_true(stats_kill_xp(1, 60) >= 1, "at least 1 XP");
    // ~8 even kills per level at L1..10
    for (var _l = 1; _l <= 10; _l++) {
        var _k = stats_xp_next(_l) / stats_kill_xp(_l, _l);
        assert_true(_k >= 7.4 && _k <= 8.6, "about 8 kills at level " + string(_l) + " (" + string(_k) + ")");
    }
    return true;
}

function selftest_stats_mod_stacking() {
    try {
        var _a = selftest__stats_actor();
        var _hx = stats_index("hp_max");
        var _b = stats_val(_a, _hx);
        assert_eq(_b, 30, "def base hp");
        assert_true(stats_mod_add(_a, "hp_max", "add", 10, "t:a"), "add");
        assert_true(stats_mod_add(_a, "hp_max", "mul", 1.5, "t:b"), "mul");
        assert_true(stats_mod_add(_a, _hx, StatsOp.MUL, 2, "t:c"), "mul by index");
        assert_near(stats_val(_a, _hx), (30 + 10) * 3, 0.0001, "(base + add) x mul x mul");
        // same (source, stat, op) replaces
        stats_mod_add(_a, "hp_max", "add", 20, "t:a");
        assert_near(stats_val(_a, _hx), (30 + 20) * 3, 0.0001, "re-add replaces");
        assert_eq(stats_mod_count(_a), 3, "still 3 modifiers");
        // overrides: highest priority wins, ties -> newest
        stats_mod_add(_a, "hp_max", "ovr", 50, "t:o1", 0, 1);
        assert_near(stats_val(_a, _hx), 50, 0.0001, "override");
        stats_mod_add(_a, "hp_max", "ovr", 60, "t:o2", 0, 1);
        assert_near(stats_val(_a, _hx), 60, 0.0001, "same priority: newest");
        stats_mod_add(_a, "hp_max", "ovr", 40, "t:o3", 0, 2);
        assert_near(stats_val(_a, _hx), 40, 0.0001, "higher priority wins");
        assert_eq(stats_mod_remove(_a, "t:o3"), 1, "remove by source");
        assert_near(stats_val(_a, _hx), 60, 0.0001, "back to o2");
        stats_mod_remove(_a, "t:o1"); stats_mod_remove(_a, "t:o2");
        assert_eq(stats_mod_remove(_a, "t:a", "hp_max"), 1, "remove by (source, stat)");
        assert_near(stats_val(_a, _hx), 30 * 3, 0.0001, "only the muls left");
        // clamp: move_speed 0..2
        stats_mod_add(_a, "move_speed", "mul", 10, "t:fast");
        assert_near(stats_get(_a, "move_speed"), 2, 0.0001, "move speed clamped at x2");
        stats_mod_add(_a, "move_speed", "ovr", 0, "t:freeze", 0, 5);
        assert_near(actor_get_move_mult(_a), 0, 0.0001, "override 0 freezes (move_mult may be 0)");
        // refused: NaN, unknown stat, bad op (expected WARN lines)
        log_set_expected(true);
        assert_true(!stats_mod_add(_a, "hp_max", "add", NaN, "t:nan"), "NaN refused");
        assert_true(!stats_mod_add(_a, "hp_max", "add", infinity, "t:inf"), "infinity refused");
        assert_true(!stats_mod_add(_a, "no_such_stat", "add", 1, "t:x"), "unknown stat refused");
        assert_true(!stats_mod_add(_a, "hp_max", "pow", 1, "t:x"), "bad op refused");
        log_set_expected(false);
    } finally {
        log_set_expected(false);
        selftest__stats_cleanup();
    }
    return true;
}

function selftest_stats_mod_cap() {
    try {
        var _a = selftest__stats_actor();
        var _cap = stats_registry().max_mods;
        stats_mod_add(_a, "armor", "add", 1, "t:temp", 100);           // the only temporary one (oldest)
        for (var _i = 1; _i < _cap; _i++) stats_mod_add(_a, "armor", "add", 1, "t:p" + string(_i));
        assert_eq(stats_mod_count(_a), _cap, "full");
        log_set_expected(true);
        assert_true(stats_mod_add(_a, "armor", "add", 1, "t:new"), "over the cap: the oldest temporary one is dropped");
        assert_eq(stats_mod_count(_a), _cap, "still at the cap");
        assert_eq(stats_mod_remove(_a, "t:temp"), 0, "t:temp was dropped");
        assert_true(!stats_mod_add(_a, "armor", "add", 1, "t:new2"), "no temporary left: refused");
        log_set_expected(false);
        assert_near(stats_get(_a, "armor"), _cap, 0.0001, "cap x +1");
    } finally {
        log_set_expected(false);
        selftest__stats_cleanup();
    }
    return true;
}

function selftest_stats_expiry() {
    try {
        var _a = selftest__stats_actor();
        stats_mod_add(_a, "armor", "add", 5, "t:buff", 2);
        stats_mod_add(_a, "armor", "add", 1, "t:long", 10);
        assert_near(stats_get(_a, "armor"), 6, 0.0001, "both active");
        stats_update(1.5);
        assert_near(stats_get(_a, "armor"), 6, 0.0001, "not yet");
        stats_update(0.6);
        assert_near(stats_get(_a, "armor"), 1, 0.0001, "2 s buff expired on read");
        stats_update(8);
        stats_tick(_a, 1);
        assert_eq(stats_mod_count(_a), 0, "expired in the tick too");
        assert_true(stats_record(_a).next_exp == infinity, "no next expiry");
    } finally {
        selftest__stats_cleanup();
    }
    return true;
}

function selftest_stats_dirty_count() {
    try {
        var _a = selftest__stats_actor();
        var _R = stats_record(_a);
        stats_val(_a, 0);
        var _c0 = _R.recomputes;
        for (var _i = 0; _i < 10; _i++) stats_get(_a, "hp_max");
        assert_eq(_R.recomputes, _c0, "reads do not recompute");
        stats_mod_add(_a, "armor", "add", 1, "t:a");
        stats_mod_add(_a, "armor", "add", 1, "t:b");
        stats_mod_add(_a, "armor", "add", 1, "t:c");
        for (var _j = 0; _j < 10; _j++) stats_get(_a, "armor");
        assert_eq(_R.recomputes, _c0 + 1, "three changes, ten reads: one recompute");
    } finally {
        selftest__stats_cleanup();
    }
    return true;
}

function selftest_stats_milestones() {
    var _cnt = { ms: 0, perk: "" };
    evt_on("attr_milestone", "selftest_stats", method(_cnt, function(_p) { ms += 1; if (_p.perk_id != "") perk = _p.perk_id; }));
    try {
        var _a = selftest__stats_actor();
        var _mi = array_get_index(stats_attr_ids(), "might");
        stats_set_invested(_a, _mi, 20);
        assert_near(stats_get(_a, "phys_dmg_mult"), 1.39, 0.0001, "Might 20: +30% per point + milestones 3% + 6% = +39%");
        assert_eq(_cnt.ms, 2, "two milestone events");
        assert_eq(stats_mod_count(_a), 1, "one aggregated milestone modifier");
        stats_set_invested(_a, _mi, 25);
        assert_near(stats_get(_a, "phys_dmg_mult"), 1 + 0.375 + 0.09 + 0.2, 0.0001, "perk at 25: +20%");
        assert_eq(_cnt.perk, "might_heavy_hand", "perk event");
        assert_true(!stats_has_flag(_a, "heavy_weapons"), "no flag yet");
        stats_set_invested(_a, _mi, 100);
        assert_true(stats_has_flag(_a, "heavy_weapons"), "flag at 100");
        assert_eq(_cnt.ms, 12, "ten milestones + two off-grid perks (25, 75)");
        // milestone value: base 0.03 x (1 + .. + 10) = 1.65; per point 1.5; perks 0.2 + 0.25
        assert_near(stats_get(_a, "phys_dmg_mult"), 1 + 1.5 + 1.65 + 0.45, 0.0001, "Might 100");
        assert_near(stats_get(_a, "crit_mult"), 1.5 + 0.15, 0.0001, "Bonebreaker");
        stats_set_invested(_a, _mi, 0);
        assert_eq(stats_mod_count(_a), 0, "milestones / perks removed with the points");
        assert_true(!stats_has_flag(_a, "heavy_weapons"), "flag removed");
    } finally {
        evt_off_owner("selftest_stats");
        selftest__stats_cleanup();
    }
    return true;
}

function selftest_stats_agility_cap() {
    try {
        var _a = selftest__stats_actor();
        var _ag = array_get_index(stats_attr_ids(), "agility");
        stats_set_invested(_a, _ag, 50);
        assert_near(stats_get(_a, "move_speed"), 1.2, 0.0001, "Agility 50: +20%");
        stats_set_invested(_a, _ag, 100);
        assert_near(stats_get(_a, "move_speed"), 1.4, 0.0001, "Agility 100: +40% (cap)");
        stats_mod_add(_a, "move_speed", "add", 0.1, "t:boots");
        assert_near(stats_get(_a, "move_speed"), 1.5, 0.0001, "other sources stack above the Agility cap");
        stats_mod_add(_a, "move_speed", "mul", 1.5, "t:haste");
        assert_near(stats_get(_a, "move_speed"), 2, 0.0001, "global clamp x2");
        assert_near(actor_get_move_mult(_a), 2, 0.0001, "move_mult through the actor accessor");
        assert_near(stats_get(_a, "stamina_max"), stats_record(_a).b_st + 100 + 15, 0.0001, "stamina +1 per point + Light Feet");
    } finally {
        selftest__stats_cleanup();
    }
    return true;
}

function selftest_stats_level_grants() {
    var _cnt = { n: 0, title: "" };
    evt_on("level_up", "selftest_stats", method(_cnt, function(_p) { n += 1; if (_p.title_id != "") title = _p.title_id; }));
    try {
        var _a = selftest__stats_actor();
        stats_raise_level(_a, 10);
        assert_eq(stats_level(_a), 10, "level 10");
        assert_eq(stats_attr_points(_a), 48, "9 x 5 + 3");
        assert_eq(stats_skill_points(_a), 10, "9 x 1 + 1");
        assert_eq(stats_spell_tier_cap(_a), 2, "spell tier 2");
        assert_eq(stats_title(_a), "title_l10", "title at 10");
        assert_eq(_cnt.n, 9, "nine level_up events");
        assert_eq(_cnt.title, "title_l10", "title in the event");
        stats_raise_level(_a, 100);
        assert_eq(stats_attr_points(_a), 525, "525 attribute points at 100");
        assert_eq(stats_skill_points(_a), 109, "109 skill points at 100");
        assert_eq(stats_spell_tier_cap(_a), 10, "spell tier 10");
        assert_eq(stats_raise_level(_a, 50), 0, "never lowers");
        assert_eq(stats_add_xp(_a, 1000000), 0, "no levels past the cap");
        assert_eq(stats_xp(_a), 0, "XP stays 0 at the cap");
    } finally {
        evt_off_owner("selftest_stats");
        selftest__stats_cleanup();
    }
    return true;
}

function selftest_stats_xp_levelup() {
    var _cnt = { lv: 0, xp: 0 };
    evt_on("level_up", "selftest_stats", method(_cnt, function(_p) { lv += 1; }));
    evt_on("xp_gained", "selftest_stats", method(_cnt, function(_p) { xp += _p.amount; }));
    try {
        var _a = selftest__stats_actor();
        stats_set_hp(_a, 5);
        assert_eq(stats_add_xp(_a, 59), 0, "59 XP: still level 1");
        assert_eq(actor_get_hp(_a), 5, "no heal without a level");
        assert_eq(stats_add_xp(_a, 1), 1, "60 XP: level 2");
        assert_eq(stats_xp(_a), 0, "carry 0");
        assert_eq(actor_get_hp(_a), actor_get_hp_max(_a), "level-up heals fully");
        assert_eq(stats_add_xp(_a, 216 + 458 + 100), 2, "one gain, two levels");
        assert_eq(stats_level(_a), 4, "level 4");
        assert_eq(stats_xp(_a), 100, "carry 100");
        assert_eq(_cnt.lv, 3, "three level_up events");
        assert_eq(_cnt.xp, 59 + 1 + 774, "xp_gained amounts");
    } finally {
        evt_off_owner("selftest_stats");
        selftest__stats_cleanup();
    }
    return true;
}

function selftest_stats_attr_cap() {
    try {
        var _a = selftest__stats_actor();
        var _R = stats_record(_a);
        _R.ap = 200;
        assert_true(stats_can_commit(_a, [100, 0, 0, 0, 0, 0]), "100 ok");
        assert_true(!stats_can_commit(_a, [101, 0, 0, 0, 0, 0]), "101 refused");
        assert_true(!stats_can_commit(_a, [100, 100, 1, 0, 0, 0]), "more than the unspent points refused");
        assert_true(!stats_can_commit(_a, [-1, 0, 0, 0, 0, 0]), "negative refused");
        assert_true(!stats_can_commit(_a, [0.5, 0, 0, 0, 0, 0]), "fraction refused");
        assert_true(stats_commit(_a, [60, 0, 0, 0, 0, 0]), "commit 60");
        assert_true(!stats_commit(_a, [41, 0, 0, 0, 0, 0]), "60 + 41 > cap refused");
        assert_eq(_R.ap, 140, "points spent once");
        stats_set_invested(_a, 1, 150);
        assert_eq(stats_invested(_a, 1), 100, "dev set clamps to the cap");
    } finally {
        selftest__stats_cleanup();
    }
    return true;
}

function selftest_stats_max_keeps_abs() {
    try {
        var _a = selftest__stats_actor();
        assert_eq(actor_get_hp_max(_a), 30, "max 30");
        actor_set_hp(_a, 20);
        stats_mod_add(_a, "hp_max", "add", 100, "t:hp");
        assert_eq(actor_get_hp_max(_a), 130, "max 130");
        assert_eq(actor_get_hp(_a), 20, "raising max keeps the absolute value");
        stats_mod_add(_a, "hp_max", "ovr", 10, "t:low", 0, 1);
        assert_eq(actor_get_hp(_a), 10, "lowering max clamps");
        stats_mod_remove(_a, "t:low");
        assert_eq(actor_get_hp(_a), 10, "raising again does not heal");
        actor_set_hp(_a, 999);
        assert_eq(actor_get_hp(_a), 130, "set clamps to max");
        actor_set_hp(_a, -5);
        assert_eq(actor_get_hp(_a), 0, "set clamps to 0");
        assert_eq(stats_heal(_a, 15), 15, "heal");
        assert_eq(stats_damage(_a, 100), 15, "damage never below 0");
    } finally {
        selftest__stats_cleanup();
    }
    return true;
}

function selftest_stats_save_roundtrip() {
    var _sim = rng_state_get(global.rng.sim);
    try {
        var _a = selftest__stats_actor(false);
        var _aid = _a.aid;
        stats_raise_level(_a, 7);
        stats_add_xp(_a, 123);
        stats_commit(_a, [5, 10, 0, 3, 0, 0]);         // Intellect 3: mana_max 15 (the dummy's base mana is 0)
        stats_mod_add(_a, "armor", "add", 4, "t:perm");
        stats_mod_add(_a, "hp_max", "add", 50, "t:temp", 30);
        actor_set_hp(_a, 33);
        actor_set_mana(_a, 7);
        actor_set_stamina(_a, 44);
        var _hm = actor_get_hp_max(_a);
        var _ap = stats_attr_points(_a);
        var _json = json_stringify({ format: 1, records: stats__export() });
        // wipe the record, then import
        stats_reset_progress(_a);
        stats_mod_remove(_a, "t:perm"); stats_mod_remove(_a, "t:temp");
        assert_eq(stats_level(_a), 1, "wiped");
        var _recs = json_parse(_json).records;
        var _mine = [];
        for (var _i = 0; _i < array_length(_recs); _i++) if (_recs[_i].aid == _aid) array_push(_mine, _recs[_i]);
        assert_eq(array_length(_mine), 1, "one record for the test actor");
        assert_true(!variable_struct_exists(_mine[0], "mods") || array_length(_mine[0].mods) == 2, "only non-generated modifiers saved");
        assert_eq(stats__import(_mine), 1, "applied");
        assert_eq(stats_level(_a), 7, "level");
        assert_eq(stats_xp(_a), 123, "xp");
        assert_eq(stats_invested(_a, 1), 10, "vigor invested");
        assert_eq(stats_attr_points(_a), _ap, "unspent points");
        assert_near(stats_get(_a, "armor"), 4, 0.0001, "permanent modifier");
        assert_eq(actor_get_hp_max(_a), _hm, "max with the temporary modifier and Vigor");
        assert_eq(actor_get_hp(_a), 33, "hp");
        assert_eq(actor_get_mana(_a), 7, "mana");
        assert_eq(actor_get_stamina(_a), 44, "stamina");
        var _R = stats_record(_a);
        var _found = false;
        for (var _j = 0; _j < _R.m_n; _j++) if (_R.m_src[_j] == "t:temp") { _found = true; assert_near(_R.m_exp[_j] - stats_now(), 30, 0.01, "remaining seconds restored"); }
        assert_true(_found, "temporary modifier restored");
    } finally {
        selftest__stats_cleanup();
        rng_state_set(global.rng.sim, _sim);
    }
    return true;
}

function selftest_stats_migrate_v1() {
    var _d = data_load_json("data/selftest/actors_v1.json");
    assert_true(is_struct(_d), "fixture data/selftest/actors_v1.json");
    var _m = actor__migrate_module(_d, 1, {});
    assert_eq(_m.format, 2, "format 2");
    assert_eq(array_length(_m.legacy_vitals), 2, "two records carried hp / mana");
    assert_eq(_m.legacy_vitals[0].hp, 42, "hero hp moved");
    assert_eq(_m.legacy_vitals[0].mana, 17, "hero mana moved");
    for (var _i = 0; _i < array_length(_m.actors); _i++) {
        assert_true(!variable_struct_exists(_m.actors[_i], "hp") && !variable_struct_exists(_m.actors[_i], "mana"), "no vitals left in record " + string(_i));
    }
    // load_fn hands them to stats; the fix-up applies them by id
    var _sim = rng_state_get(global.rng.sim);
    try {
        var _a = selftest__stats_actor(false);
        stats_legacy_vitals([{ aid: _a.aid, hp: 12, mana: -1 }]);
        global.__stats.pending = undefined;
        stats__fixup_module();
        assert_eq(actor_get_hp(_a), 12, "legacy hp applied");
        assert_eq(array_length(global.__stats.legacy), 0, "legacy cleared");
    } finally {
        stats_legacy_vitals([]);
        selftest__stats_cleanup();
        rng_state_set(global.rng.sim, _sim);
    }
    return true;
}

function selftest_stats_preview_matches() {
    try {
        var _a = selftest__stats_actor();
        var _R = stats_record(_a);
        _R.ap = 100;
        stats_commit(_a, [12, 8, 0, 0, 0, 0]);
        stats_mod_add(_a, "phys_dmg_mult", "mul", 1.1, "t:m");
        var _n = stats_count();
        var _out = array_create(_n, 0);
        var _inv = [12, 8, 0, 0, 0, 0];
        stats_preview(_a, _inv, _out);
        for (var _s = 0; _s < _n; _s++) assert_near(_out[_s], stats_val(_a, _s), 0.000001, "no pending: preview == real (" + stats_id(_s) + ")");
        var _inv2 = [12, 30, 5, 0, 0, 25];
        stats_preview(_a, _inv2, _out);
        stats_commit(_a, [0, 22, 5, 0, 0, 25]);
        for (var _s2 = 0; _s2 < _n; _s2++) assert_near(_out[_s2], stats_val(_a, _s2), 0.000001, "preview == after commit (" + stats_id(_s2) + ")");
    } finally {
        selftest__stats_cleanup();
    }
    return true;
}

function selftest_stats_respec() {
    var _souls = soul_count();
    try {
        var _a = selftest__stats_actor();
        stats_raise_level(_a, 5);
        var _ap = stats_attr_points(_a);
        stats_commit(_a, [10, 0, 0, 0, 0, 0]);
        assert_true(stats_respec(_a), "free respec at level 5");
        assert_eq(stats_attr_points(_a), _ap, "points refunded");
        assert_eq(stats_invested(_a, 0), 0, "invested cleared");
        stats_raise_level(_a, 11);
        stats_commit(_a, [2, 0, 0, 0, 0, 0]);
        soul_set(5);
        assert_true(!stats_respec(_a), "2 points at level 11 cost 6 souls");
        soul_set(6);
        assert_true(stats_respec(_a), "paid respec");
        assert_eq(soul_count(), 0, "souls spent");
    } finally {
        global.__legion.souls = _souls;
        selftest__stats_cleanup();
    }
    return true;
}

function selftest_ui_character_flow() {
    var _S = undefined;
    try {
        var _a = selftest__stats_actor();
        stats_record(_a).ap = 12;
        global.__uichar.force_step = 1;               // Shift may be held at boot (DEV_SKIP_MENU toggle)
        _S = ui_character_screen();
        var _M = _S.data;
        _M.aid = _a.aid;
        ui_character__build(_S);
        ui__layout_screen(_S, 960, 540);
        assert_eq(_M.a_val[1].text, "0", "vigor 0");
        // + twice on Vigor (Shift not held: 1 each), − once, + once
        ui_character__on_plus(_M.a_plus[1]);
        ui_character__on_plus(_M.a_plus[1]);
        ui_character__on_minus(_M.a_minus[1]);
        ui_character__on_plus(_M.a_plus[1]);
        ui_character__refresh(_S, false);
        assert_eq(_M.pend[1], 2, "two pending");
        assert_eq(stats_invested(_a, 1), 0, "nothing committed yet");
        assert_true(string_pos("[c=good]+2[/c]", _M.a_val[1].text) > 0, "pending shown");
        var _hx = -1;
        for (var _d = 0; _d < array_length(_M.d_ix); _d++) if (_M.d_ix[_d] == stats_index("hp_max")) _hx = _d;
        assert_true(_hx >= 0, "hp_max row");
        assert_true(string_pos("[c=good]+16[/c]", _M.d_val[_hx].text) > 0, "hp_max delta +16 (" + _M.d_val[_hx].text + ")");
        // more than the points: capped at 12
        for (var _k = 0; _k < 20; _k++) ui_character__on_plus(_M.a_plus[0]);
        assert_eq(_M.pend[0], 10, "capped by unspent points");
        ui_character__on_reset(_M.reset_b);
        assert_eq(_M.pend[0] + _M.pend[1], 0, "reset clears pending");
        ui_character__on_plus(_M.a_plus[1]);
        ui_character__on_confirm(_M.confirm_b);
        assert_eq(stats_invested(_a, 1), 1, "confirm commits");
        assert_eq(stats_attr_points(_a), 11, "points spent");
        ui_character__refresh(_S, false);
        assert_eq(_M.a_val[1].text, "1", "row updated after commit");
    } finally {
        global.__uichar.force_step = 0;
        if (_S != undefined) { ui_character__on_pop(_S); ui__free_tree(_S.root); }
        selftest__stats_cleanup();
    }
    return true;
}
