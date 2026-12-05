/// scr_combat_selftests (IDE folder Combat) — Step 19 selftests: formula table (armor 0/100/300/-50/-200, resists,
/// 7.5 -> 8, min 1, immune, shield, vulnerability / weakness), status stacking / expiry / stun diminishing / immunity,
/// i-frame immunity, kill credit (hero, minion -> owner, NPC, DoT after the applier dies, environment), same seed ->
/// same damage sequence, shapes, projectile pool (10,000 shots), knockback, poise, swings, save round trip, hero
/// damage table. Test actors live on ACTOR_SELFTEST_MAP (never ticked by the game, no XP, no corpses, no effects);
/// the `combat` stream, god mode and shake scale are restored after every test.

/// @function selftest_register_combat()
function selftest_register_combat() {
    selftest_register("combat.formula_table", selftest_combat_formula_table);
    selftest_register("combat.resolve_types", selftest_combat_resolve_types);
    selftest_register("combat.shield", selftest_combat_shield);
    selftest_register("combat.vuln_weak", selftest_combat_vuln_weak);
    selftest_register("combat.status_stacking", selftest_combat_status_stacking);
    selftest_register("combat.status_expiry", selftest_combat_status_expiry);
    selftest_register("combat.stun_diminishing", selftest_combat_stun_dr);
    selftest_register("combat.status_immunity", selftest_combat_status_immunity);
    selftest_register("combat.iframes", selftest_combat_iframes);
    selftest_register("combat.kill_credit", selftest_combat_kill_credit);
    selftest_register("combat.determinism", selftest_combat_determinism);
    selftest_register("combat.shapes", selftest_combat_shapes);
    selftest_register("combat.projectile_pool", selftest_combat_projectile_pool);
    selftest_register("combat.knockback", selftest_combat_knockback);
    selftest_register("combat.poise_stagger", selftest_combat_poise);
    selftest_register("combat.swing", selftest_combat_swing);
    selftest_register("combat.save_roundtrip", selftest_combat_save_roundtrip);
    selftest_register("combat.hero_damage_table", selftest_combat_hero_table);
}

// ----------------------------------------------------------------------------- helpers

/// Saves what the tests touch (combat stream, god, shake) and registers the private defs.
function selftest__cb_begin() {
    var _C = global.__combat;
    var _st = { rng: rng_state_get(global.rng.combat), god: _C.god, shake: _C.cfg.shake_scale, hero_dead: _C.hero_dead };
    _C.god = false;
    _C.cfg.shake_scale = 0;
    var _base = util_deep_copy(data_row("actor_defs", "dummy_humanoid"));
    _base.brain = "none";
    _base.art.random_look = false;                     // random looks would draw from the game's `sim` stream
    _base.base_stats = { hp: 1000, mana: 0, move_speed: 0 };
    _base[$ "id"] = "st_cb_target";
    actor__def_add(_base);
    var _m = util_deep_copy(_base);
    _m[$ "id"] = "st_cb_minion"; _m.kind = "minion"; _m.faction = "player";
    actor__def_add(_m);
    var _I = combat_cdef("st_cb_target");
    _I.armor = 0; _I.tags = []; _I.super_armor = false; _I.training = false; _I.poise = 20;
    for (var _t = 0; _t < COMBAT_TYPES; _t++) { _I.resist[_t] = 0; _I.immune[_t] = false; }
    return _st;
}

function selftest__cb_end(_st) {
    var _C = global.__combat;
    actor__destroy_map_now(ACTOR_SELFTEST_MAP);
    rng_state_set(global.rng.combat, _st.rng);
    _C.god = _st.god;
    _C.cfg.shake_scale = _st.shake;
    _C.hero_dead = _st.hero_dead;
    actor__def_remove("st_cb_target");
    actor__def_remove("st_cb_minion");
    if (variable_struct_exists(_C.cdefs, "st_cb_target")) variable_struct_remove(_C.cdefs, "st_cb_target");
    if (variable_struct_exists(_C.cdefs, "st_cb_minion")) variable_struct_remove(_C.cdefs, "st_cb_minion");
    evt_off_owner("selftest_combat");
}

function selftest__cb_actor(_def, _x, _y, _transient = true) {
    var _a = actor_create(_def, ACTOR_SELFTEST_MAP, _x, _y, { no_nudge: true, transient: _transient });
    if (_a == undefined) throw "actor_create(" + _def + ") failed";
    actor__set_tier(_a, ActorTier.NEAR);          // into the spatial hash (selftest map actors start Far)
    return _a;
}

/// Environment snapshot of the dev attack (no attacker: scale 1, no crit) with a base and a type.
function selftest__cb_env(_base, _type) {
    var _S = combat_snapshot(global.__combat.S, undefined, combat_attack("dev_dmg"), _base, _type);
    _S.crit_ok = false;
    return _S;
}

/// Ticks only the combat component (statuses, poise, stagger) frame by frame.
function selftest__cb_tick(_a, _frames) {
    for (var _i = 0; _i < _frames; _i++) combat__hook_tick(_a, 1);
}

// ----------------------------------------------------------------------------- tests

function selftest_combat_formula_table() {
    assert_near(combat_mitigation(0), 1, 0.000001, "armor 0");
    assert_near(combat_mitigation(100), 0.5, 0.000001, "armor 100");
    assert_near(combat_mitigation(300), 0.25, 0.000001, "armor 300");
    assert_near(combat_mitigation(-50), 2, 0.000001, "armor -50 = x2");
    assert_near(combat_mitigation(-200), 2, 0.000001, "armor -200 clamped to -50");
    assert_eq(combat_formula(10, 1, 1, 1, 0, 0, 0), 10, "plain");
    assert_eq(combat_formula(10, 1, 1, 1, 0, 0, 100), 5, "armor 100");
    assert_eq(combat_formula(10, 1, 1, 1, 0, 0, 300), 3, "2.5 rounds half up");
    assert_eq(combat_formula(10, 1, 1, 1, 0, 0, -50), 20, "armor -50");
    assert_eq(combat_formula(10, 1, 1, 1, 0, 0, -200), 20, "armor -200");
    assert_eq(combat_formula(7.5, 1, 1, 1, 0, 0, 0), 8, "7.5 -> 8");
    assert_eq(combat_formula(0.2, 1, 1, 1, 0, 0, 0), 1, "min 1");
    assert_eq(combat_formula(10, 1, 1, 1, 0.2, 0, 0), 12, "vulnerability +20 %");
    assert_eq(combat_formula(10, 1, 1, 1, 0, 0.25, 0), 8, "weakness -25 % (7.5 -> 8)");
    assert_eq(combat_formula(10, 1, 1, 1.5, 0, 0, 0), 15, "crit x1.5");
    assert_eq(combat_formula(10, 1, 0.9, 1, 0, 0, 0), 9, "variance -10 %");
    assert_eq(combat_formula(8, 1.5, 1, 1, 0, 0, 0), 12, "scale stat");
    assert_near(combat_status_chance(1, 0.95), 0.2, 0.000001, "status resist capped at 80 %");
    assert_near(combat_status_chance(0.5, 0.2), 0.4, 0.000001, "status chance");
    return true;
}

function selftest_combat_resolve_types() {
    var _st = selftest__cb_begin();
    try {
        var _t = selftest__cb_actor("st_cb_target", 64, 64);
        var _I = _t.cb.I;
        var _R = global.__combat.R;
        _I.armor = 100;
        for (var _k = 0; _k < 20; _k++) assert_eq(combat_resolve(selftest__cb_env(10, 0), _t, _R).amount, 5, "armor 100: 10 x [0.9, 1.1) x 0.5 -> 5");
        _I.armor = 0;
        _I.resist[1] = 100;
        assert_eq(combat_resolve(selftest__cb_env(10, 1), _t, _R).amount, 5, "fire resist 100");
        var _p = combat_resolve(selftest__cb_env(100, 0), _t, _R).amount;
        assert_true(_p >= 90 && _p <= 110, "physical ignores the fire resist (" + string(_p) + ")");
        _I.resist[1] = -200;
        assert_eq(combat_resolve(selftest__cb_env(10, 1), _t, _R).amount >= 18, true, "negative resist clamps to x2");
        _I.immune[2] = true;
        combat_resolve(selftest__cb_env(10, 2), _t, _R);
        assert_true(_R.immune && _R.amount == 0, "immune frost deals 0");
        var _hp = actor_get_hp(_t);
        var _R2 = combat_deal(selftest__cb_env(10, 2), _t);
        assert_true(_R2.immune && actor_get_hp(_t) == _hp, "immune hit keeps hp");
    } finally { selftest__cb_end(_st); }
    return true;
}

function selftest_combat_shield() {
    var _st = selftest__cb_begin();
    try {
        var _t = selftest__cb_actor("st_cb_target", 64, 64);
        assert_true(combat_status_apply(_t, "shield"), "shield applied");
        var _hp0 = actor_get_hp(_t);
        var _R = combat_deal(selftest__cb_env(20, 0), _t);
        var _a1 = _R.amount;
        assert_eq(_R.absorbed, _a1, "small hit fully absorbed");
        assert_eq(actor_get_hp(_t), _hp0, "hp untouched");
        var _left = 50 - _a1;
        _R = combat_deal(selftest__cb_env(100, 0), _t);
        assert_eq(_R.absorbed, _left, "the rest of the pool absorbs");
        assert_eq(_hp0 - actor_get_hp(_t), _R.amount - _left, "remainder hits hp");
        assert_eq(combat_status_find(_t, "shield"), -1, "emptied shield ends");
    } finally { selftest__cb_end(_st); }
    return true;
}

function selftest_combat_vuln_weak() {
    var _st = selftest__cb_begin();
    try {
        var _t = selftest__cb_actor("st_cb_target", 64, 64);
        var _att = selftest__cb_actor("st_cb_target", 96, 64);
        combat_status_apply(_t, "vulnerability");
        assert_near(_t.cb.taken, 0.2, 0.000001, "vulnerability +20 % taken");
        combat_status_apply(_t, "curse", -1, 3);
        assert_near(_t.cb.taken, 0.26, 0.000001, "curse x3 adds 6 %");
        combat_status_remove(_t, "curse");
        combat_status_apply(_att, "weakness");
        assert_near(_att.cb.dealt, -0.25, 0.000001, "weakness -25 % dealt");
        var _S = combat_snapshot(global.__combat.S, _att, combat_attack("dev_dmg"), 100, 0);
        assert_near(_S.dealt, -0.25, 0.000001, "snapshot keeps the attacker's weakness");
        _S.dot = true;                                     // no variance / crit draws
        assert_eq(combat_resolve(_S, _t, global.__combat.R).amount, 90, "100 x 1.2 x 0.75 = 90");
    } finally { selftest__cb_end(_st); }
    return true;
}

function selftest_combat_status_stacking() {
    var _st = selftest__cb_begin();
    var _C = global.__combat;
    try {
        var _t = selftest__cb_actor("st_cb_target", 64, 64);
        for (var _i = 0; _i < 7; _i++) combat_status_apply(_t, "bleed");
        assert_eq(combat_status_stacks(_t, "bleed"), 5, "bleed caps at 5 stacks");
        assert_eq(combat_status_count(_t), 1, "stack mode = one instance");
        combat_status_apply(_t, "burn");
        selftest__cb_tick(_t, 120);
        assert_near(combat_status_remaining(_t, "burn"), 2, 0.02, "burn 2 s left after 2 s");
        combat_status_apply(_t, "burn");
        assert_near(combat_status_remaining(_t, "burn"), 4, 0.0001, "refresh resets the duration");
        // private extend / independent defs (copies of slow without modifiers)
        var _ex = util_struct_copy(_C.statuses[$ "weakness"]);
        _ex[$ "id"] = "st_extend"; _ex.src = "status:st_extend"; _ex.mode = 1; _ex.max = 3; _ex.dur = 2; _ex.dealt = 0; _ex.mods = [];
        _C.statuses[$ "st_extend"] = _ex;
        var _in = util_struct_copy(_ex);
        _in[$ "id"] = "st_indep"; _in.src = "status:st_indep"; _in.mode = 3; _in.max = 2;
        _C.statuses[$ "st_indep"] = _in;
        combat_status_apply(_t, "st_extend");
        combat_status_apply(_t, "st_extend");
        assert_near(combat_status_remaining(_t, "st_extend"), 4, 0.0001, "extend adds the duration");
        for (var _j = 0; _j < 3; _j++) combat_status_apply(_t, "st_extend");
        assert_near(combat_status_remaining(_t, "st_extend"), 6, 0.0001, "extend caps at duration x max_stacks");
        for (var _k = 0; _k < 3; _k++) combat_status_apply(_t, "st_indep");
        assert_eq(combat_status_stacks(_t, "st_indep"), 2, "independent: at most max_stacks instances");
        combat_status_clear(_t, false);
        assert_eq(combat_status_count(_t), 0, "clear");
    } finally {
        variable_struct_remove(_C.statuses, "st_extend");
        variable_struct_remove(_C.statuses, "st_indep");
        selftest__cb_end(_st);
    }
    return true;
}

function selftest_combat_status_expiry() {
    var _st = selftest__cb_begin();
    var _cap = { n: 0, dot: 0, ended: "" };
    evt_on("actor_damaged", "selftest_combat", method(_cap, function(_p) { if (_p.dot) { n += 1; dot += _p.amount; } }));
    evt_on("status_ended", "selftest_combat", method(_cap, function(_p) { ended = _p.status + ":" + _p.reason; }));
    try {
        var _t = selftest__cb_actor("st_cb_target", 64, 64);
        var _hp0 = actor_get_hp(_t);
        combat_status_apply(_t, "burn");
        var _end = -1;
        for (var _f = 1; _f <= 250; _f++) {
            combat__hook_tick(_t, 1);
            if (_end < 0 && combat_status_find(_t, "burn") < 0) _end = _f;
        }
        assert_true(_end >= 239 && _end <= 241, "burn ends at 4 s +- 1 frame (frame " + string(_end) + ")");
        assert_eq(_cap.n, 4, "4 burn ticks");
        assert_eq(_hp0 - actor_get_hp(_t), 16, "4 x 4 fire");
        assert_eq(_cap.ended, "burn:expired", "status_ended expired");
        // poison per stack
        _cap.dot = 0;
        combat_status_apply(_t, "poison", -1, 3);
        selftest__cb_tick(_t, 60);
        assert_eq(_cap.dot, 6, "poison 2/s x 3 stacks");
        combat_status_clear(_t, false);
        // regen heals 3/s
        stats_set_hp(_t, 500);
        combat_status_apply(_t, "regen");
        selftest__cb_tick(_t, 60);
        assert_eq(actor_get_hp(_t), 503, "regen +3 after 1 s");
        // slow: move_speed x0.7 while active, back after expiry
        combat_status_apply(_t, "slow");
        assert_near(actor_get_move_mult(_t), 0.7, 0.0001, "slow x0.7");
        selftest__cb_tick(_t, 181);
        assert_near(actor_get_move_mult(_t), 1, 0.0001, "slow ended");
        // stun flag
        combat_status_apply(_t, "stun");
        combat__hook_tick(_t, 1);
        assert_true((_t.flags & ACTOR_F_STUNNED) != 0, "stun sets the flag");
        selftest__cb_tick(_t, 60);
        assert_true((_t.flags & ACTOR_F_STUNNED) == 0, "stun flag cleared");
        // curse decays one stack per 5 s
        combat_status_apply(_t, "curse", -1, 3);
        selftest__cb_tick(_t, 301);
        assert_eq(combat_status_stacks(_t, "curse"), 2, "curse -1 stack per 5 s");
    } finally { selftest__cb_end(_st); }
    return true;
}

function selftest_combat_stun_dr() {
    var _st = selftest__cb_begin();
    try {
        var _t = selftest__cb_actor("st_cb_target", 64, 64);
        combat_status_apply(_t, "stun");
        assert_near(combat_status_remaining(_t, "stun"), 1, 0.0001, "first stun 1 s");
        combat__hook_tick(_t, 1);
        combat_status_apply(_t, "stun");
        assert_near(combat_status_remaining(_t, "stun"), 0.5, 0.0001, "repeat within 8 s halves");
        combat_status_apply(_t, "stun");
        assert_near(combat_status_remaining(_t, "stun"), 0.25, 0.0001, "third quarter");
        selftest__cb_tick(_t, 60 * 9);
        combat_status_apply(_t, "stun");
        assert_near(combat_status_remaining(_t, "stun"), 1, 0.0001, "after 8 s full again");
    } finally { selftest__cb_end(_st); }
    return true;
}

function selftest_combat_status_immunity() {
    var _st = selftest__cb_begin();
    try {
        var _t = selftest__cb_actor("st_cb_target", 64, 64);
        _t.cb.I.tags = ["undead", "fearless"];
        assert_true(!combat_status_apply(_t, "bleed"), "undead: no bleed");
        assert_true(!combat_status_apply(_t, "poison"), "undead: no poison");
        assert_true(!combat_status_apply(_t, "fear"), "fearless: no fear");
        assert_true(combat_status_apply(_t, "burn"), "burn still works");
        _t.cb.I.tags = [];
        assert_true(combat_status_apply(_t, "fear"), "fear without the tag");
        combat__hook_tick(_t, 1);
        assert_true((_t.flags & ACTOR_F_FEARED) != 0, "fear flag");
    } finally { selftest__cb_end(_st); }
    return true;
}

function selftest_combat_iframes() {
    var _st = selftest__cb_begin();
    try {
        var _t = selftest__cb_actor("st_cb_target", 64, 64);
        actor_set_invuln(_t, 1);
        var _S = combat_snapshot(global.__combat.S, undefined, combat_attack("test_bolt"));
        var _hp = actor_get_hp(_t);
        var _p0 = _t.cb.poise;
        var _R = combat_deal(_S, _t);
        assert_true(_R.ignored, "i-frames: ignored");
        assert_eq(actor_get_hp(_t), _hp, "no damage");
        assert_true(_t.kb_x == 0 && _t.kb_y == 0 && _t.cb.poise == _p0, "no knockback, no poise");
        // the hero: 0.35 s of immunity after a hit
        var _h = selftest__cb_actor("hero", 128, 64);
        var _h0 = actor_get_hp(_h);
        combat_deal(selftest__cb_env(20, 0), _h);
        var _h1 = actor_get_hp(_h);
        assert_true(_h1 < _h0, "first hit hurts");
        assert_true(combat_deal(selftest__cb_env(20, 0), _h).ignored && actor_get_hp(_h) == _h1, "second hit within 0.35 s ignored");
        _h.tick_detailed(22);
        assert_true(!combat_deal(selftest__cb_env(20, 0), _h).ignored, "after 0.35 s it hits again");
        global.__combat.god = true;
        actor_set_invuln(_h, 0); _h.invuln_t = 0;
        var _h2 = actor_get_hp(_h);
        combat_deal(selftest__cb_env(20, 0), _h);
        assert_eq(actor_get_hp(_h), _h2, "god mode");
    } finally { selftest__cb_end(_st); }
    return true;
}

function selftest_combat_kill_credit() {
    var _st = selftest__cb_begin();
    var _cap = { kind: "", aid: -2, owner: -2, src: "", n: 0, share: 0 };
    evt_on("actor_killed", "selftest_combat", method(_cap, function(_p) {
        kind = _p.credit.kind; aid = _p.credit.actor_id; owner = _p.credit.owner_id; src = _p.credit.source_id; n = _p.contributor_n;
        share = 0; for (var _i = 0; _i < _p.contributor_n; _i++) share += _p.contributors[_i].share;
    }));
    try {
        var _C = global.__combat;
        var _A = combat_attack("dev_dmg");
        var _hero = selftest__cb_actor("hero", 32, 32);
        // hero kill
        var _t = selftest__cb_actor("st_cb_target", 64, 64);
        var _S = combat_snapshot(_C.S, _hero, _A, 5000, 0); _S.crit_ok = false;
        combat_deal(_S, _t);
        assert_true(!_t.alive, "killed");
        assert_true(_cap.kind == "player" && _cap.aid == _hero.aid, "hero credit");
        var _rc = combat_xp_recipient(CombatCredit.PLAYER, _hero.aid, -1, _hero.aid);
        assert_true(_rc[0] == _hero.aid && _rc[1] == 1, "hero kill: 100 % XP");
        // minion -> owner
        var _m = selftest__cb_actor("st_cb_minion", 40, 40);
        _m.cb.owner_id = _hero.aid;
        _t = selftest__cb_actor("st_cb_target", 64, 64);
        _S = combat_snapshot(_C.S, _m, _A, 5000, 0); _S.crit_ok = false;
        combat_deal(_S, _t);
        assert_true(_cap.kind == "minion" && _cap.aid == _m.aid && _cap.owner == _hero.aid, "minion credit with owner");
        _rc = combat_xp_recipient(CombatCredit.MINION, _m.aid, _hero.aid, _hero.aid);
        assert_true(_rc[0] == _hero.aid && _rc[1] == 0.5, "minion kill: 50 % to the owner");
        assert_eq(combat_xp_recipient(CombatCredit.MINION, _m.aid, 999, _hero.aid)[0], -1, "someone else's minion: none");
        // NPC
        var _npc = selftest__cb_actor("st_cb_target", 90, 64);
        _t = selftest__cb_actor("st_cb_target", 64, 64);
        _S = combat_snapshot(_C.S, _npc, _A, 5000, 0); _S.crit_ok = false;
        combat_deal(_S, _t);
        assert_true(_cap.kind == "npc" && _cap.aid == _npc.aid, "npc credit");
        assert_eq(combat_xp_recipient(CombatCredit.NPC, _npc.aid, -1, _hero.aid)[0], -1, "npc kill: no XP");
        // DoT after the applier died
        _t = selftest__cb_actor("st_cb_target", 64, 64);
        combat_status_apply(_t, "bleed", -1, 1, _npc.aid, CombatCredit.NPC, -1);
        var _dead_aid = _npc.aid;
        actor_destroy(_npc);
        actor_flush_destroyed();
        stats_set_hp(_t, 2);
        selftest__cb_tick(_t, 61);
        assert_true(!_t.alive, "bleed killed");
        assert_true(_cap.kind == "npc" && _cap.aid == _dead_aid && _cap.src == "status:bleed", "DoT credits the dead applier");
        // environment
        _t = selftest__cb_actor("st_cb_target", 64, 64);
        combat_deal(selftest__cb_env(5000, 0), _t);
        assert_eq(_cap.kind, "environment", "environment credit");
        assert_eq(combat_xp_recipient(CombatCredit.ENVIRONMENT, -1, -1, _hero.aid)[0], -1, "environment: no XP");
        // contributors
        _t = selftest__cb_actor("st_cb_target", 64, 64);
        _S = combat_snapshot(_C.S, _hero, _A, 100, 0); _S.crit_ok = false;
        combat_deal(_S, _t);
        _S = combat_snapshot(_C.S, _m, _A, 5000, 0); _S.crit_ok = false;
        combat_deal(_S, _t);
        assert_eq(_cap.n, 2, "two contributors");
        assert_near(_cap.share, 1, 0.0001, "shares sum to 1");
    } finally { selftest__cb_end(_st); }
    return true;
}

function selftest_combat_determinism() {
    var _st = selftest__cb_begin();
    try {
        var _t = selftest__cb_actor("st_cb_target", 64, 64);
        var _r = global.rng.combat;
        var _seq = function(_t, _r, _seed) {
            rng_stream_seed(_r, _seed);
            var _out = "";
            for (var _i = 0; _i < 30; _i++) {
                var _S = combat_snapshot(global.__combat.S, undefined, combat_attack("dev_dmg"), 50, 0);
                _S.crit_ok = true; _S.crit_ch = 0.3; _S.crit_mult = 1.5;
                var _R = combat_resolve(_S, _t, global.__combat.R);
                _out += string(_R.amount) + (_R.crit ? "c," : ",");
            }
            return _out;
        };
        var _a = _seq(_t, _r, 999), _b = _seq(_t, _r, 999), _c = _seq(_t, _r, 1000);
        assert_eq(_a, _b, "same seed -> same damage sequence");
        assert_true(_a != _c, "another seed differs");
        assert_true(string_pos("c,", _a) > 0, "crits occur at 30 %");
    } finally { selftest__cb_end(_st); }
    return true;
}

function selftest_combat_shapes() {
    assert_true(combat_shape_test(CombatShape.ARC, 0, 0, 0, 28, 90, 20, 0, 7), "arc: in front");
    assert_true(!combat_shape_test(CombatShape.ARC, 0, 0, 0, 28, 120, -20, 0, 8), "arc: 20 px behind");
    assert_true(!combat_shape_test(CombatShape.ARC, 0, 0, 0, 28, 90, 0, 20, 7), "arc: beside, outside the angle");
    assert_true(combat_shape_test(CombatShape.ARC, 0, 0, 0, 28, 90, 30, 0, 7), "arc: edge within reach");
    assert_true(!combat_shape_test(CombatShape.ARC, 0, 0, 0, 28, 90, 40, 0, 7), "arc: out of reach");
    assert_true(combat_shape_test(CombatShape.ARC, 0, 0, 0, 28, 90, 2, 0, 7), "arc: overlapping");
    assert_true(combat_shape_test(CombatShape.RECT, 0, 0, 0, 30, 10, 15, 0, 2), "rect: inside");
    assert_true(!combat_shape_test(CombatShape.RECT, 0, 0, 0, 30, 10, 15, 9, 2), "rect: beside");
    assert_true(combat_shape_test(CombatShape.RECT, 0, 0, 90, 30, 10, 0, -20, 2), "rect: rotated (up)");
    assert_true(combat_shape_test(CombatShape.CIRCLE, 0, 0, 0, 10, 15, 15, 0, 2), "circle: ahead");
    assert_true(!combat_shape_test(CombatShape.CIRCLE, 0, 0, 0, 10, 15, 0, 0, 2), "circle: at the origin (offset 15)");
    assert_eq(combat_face_of(0), ActorFacing.RIGHT, "face 0");
    assert_eq(combat_face_of(90), ActorFacing.UP, "face 90");
    assert_eq(combat_face_of(180), ActorFacing.LEFT, "face 180");
    assert_eq(combat_face_of(270), ActorFacing.DOWN, "face 270");
    return true;
}

function selftest_combat_projectile_pool() {
    var _st = selftest__cb_begin();
    var _C = global.__combat;
    try {
        var _s = selftest__cb_actor("st_cb_target", 64, 64);
        var _free0 = _C.p_free_n;
        var _fired = 0;
        for (var _round = 0; _round < 50; _round++) {
            for (var _k = 0; _k < 200 && _C.p_free_n > 0; _k++) if (combat_fire_projectile(_s, "test_bolt", _k)) _fired += 1;
            for (var _i = 0; _i < _C.cfg.proj_cap; _i++) if (_C.p_live[_i] && _C.p_map[_i] == ACTOR_SELFTEST_MAP) combat__proj_free(_i);
            assert_eq(_C.p_free_n, _free0, "pool returns to its size (round " + string(_round) + ")");
        }
        assert_true(_fired >= min(10000, 50 * _free0), "10,000 shots through the pool (" + string(_fired) + ")");
        var _d0 = _C.p_dropped;
        while (_C.p_free_n > 0) combat_fire_projectile(_s, "test_bolt", 0);
        assert_true(!combat_fire_projectile(_s, "test_bolt", 0) && _C.p_dropped == _d0 + 1, "full pool refuses and counts");
        for (var _j = 0; _j < _C.cfg.proj_cap; _j++) if (_C.p_live[_j] && _C.p_map[_j] == ACTOR_SELFTEST_MAP) combat__proj_free(_j);
        assert_eq(_C.p_free_n, _free0, "drained");
    } finally {
        for (var _x = 0; _x < _C.cfg.proj_cap; _x++) if (_C.p_live[_x] && _C.p_map[_x] == ACTOR_SELFTEST_MAP) combat__proj_free(_x);
        selftest__cb_end(_st);
    }
    return true;
}

function selftest_combat_knockback() {
    var _v = combat_knockback_speed(4, 12, 0);
    assert_near(_v, 48, 0.0001, "4 px at decay 12/s = 48 px/s");
    var _kb = _v, _sum = 0;
    for (var _i = 0; _i < 600 && _kb != 0; _i++) {        // the Step 15 movement / decay loop
        _sum += _kb * DT;
        _kb *= max(0, 1 - 12 * DT);
        if (abs(_kb) < 0.5) _kb = 0;
    }
    assert_near(_sum, 4, 0.1, "travels 4 px");
    assert_near(combat_knockback_speed(12, 12, 0.5), 72, 0.0001, "knockback resist 50 %");
    return true;
}

function selftest_combat_poise() {
    var _st = selftest__cb_begin();
    try {
        var _t = selftest__cb_actor("st_cb_target", 64, 64);
        assert_eq(_t.cb.poise, 20, "poise 20");
        var _S = selftest__cb_env(1, 0);
        _S.poise = 8; _S.kb = 0; _S.hs = 0;
        combat_deal(_S, _t);
        combat_deal(_S, _t);
        assert_eq(_t.cb.poise, 4, "two hits of 8");
        assert_eq(_t.cb.stagger_t, 0, "not yet staggered");
        combat_deal(_S, _t);
        assert_near(_t.cb.stagger_t, 0.4, 0.0001, "stagger 0.4 s");
        assert_eq(_t.state, ActorState.HURT, "hurt clip");
        selftest__cb_tick(_t, 25);
        assert_eq(_t.cb.stagger_t, 0, "stagger over");
        assert_eq(_t.cb.poise, 20, "poise reset");
        assert_eq(_t.state, ActorState.IDLE, "back to idle");
        // windup doubles poise (halves the poise damage)
        assert_true(combat_attack_start(_t, "dummy_strike", 0), "windup started");
        combat_deal(_S, _t);
        assert_eq(_t.cb.poise, 16, "windup: 8 / 2");
        _t.cb.I.super_armor = true;
        combat_deal(_S, _t); combat_deal(_S, _t); combat_deal(_S, _t); combat_deal(_S, _t);
        assert_eq(_t.cb.stagger_t, 0, "super armor never staggers");
    } finally { selftest__cb_end(_st); }
    return true;
}

function selftest_combat_swing() {
    var _st = selftest__cb_begin();
    try {
        var _h = selftest__cb_actor("hero", 200, 200);
        var _front = selftest__cb_actor("dummy_monster_1", 220, 200);
        var _back = selftest__cb_actor("dummy_monster_1", 180, 200);
        var _side = selftest__cb_actor("dummy_monster_1", 200, 226);
        var _friend = selftest__cb_actor("st_cb_target", 218, 196);      // commoners: neutral to the player
        var _hp_f = actor_get_hp(_front), _hp_b = actor_get_hp(_back), _hp_s = actor_get_hp(_side), _hp_c = actor_get_hp(_friend);
        assert_true(combat_attack_start(_h, "hero_staff_1", 0), "swing started");
        assert_eq(_h.state, ActorState.ATTACK, "attack state");
        assert_eq(combat_swing_fire(_h), 1, "one target hit");
        assert_true(actor_get_hp(_front) < _hp_f, "front dummy hurt");
        var _dmg = _hp_f - actor_get_hp(_front);
        assert_true(_dmg >= 7 && _dmg <= 13, "staff hit 7-9 (13 on a crit): " + string(_dmg));
        assert_true(actor_get_hp(_back) == _hp_b && actor_get_hp(_side) == _hp_s, "behind / beside not hit");
        assert_eq(actor_get_hp(_friend), _hp_c, "neutral actor not hit");
        assert_eq(combat_swing_fire(_h), 0, "no double hit in one swing");
        combat_swing_cancel(_h);
        _h.hitstop = 0;
        // max_targets
        for (var _i = 0; _i < 4; _i++) selftest__cb_actor("dummy_monster_1", 216 + _i, 190 + _i * 6);
        combat_attack_start(_h, "hero_staff_1", 0);
        assert_eq(combat_swing_fire(_h), 3, "max_targets 3");
    } finally { selftest__cb_end(_st); }
    return true;
}

function selftest_combat_save_roundtrip() {
    var _st = selftest__cb_begin();
    try {
        var _t = selftest__cb_actor("st_cb_target", 64, 64, false);
        combat_status_apply(_t, "burn");
        combat_status_apply(_t, "poison", -1, 3);
        combat_status_apply(_t, "shield");
        selftest__cb_tick(_t, 30);
        var _rem = combat_status_remaining(_t, "poison");
        var _d = json_parse(json_stringify(combat__save_module()));
        assert_true(is_array(_d.statuses) && is_array(_d.corpses), "module shape");
        combat_status_clear(_t, false);
        assert_eq(combat__statuses_import(_d.statuses, _t.aid), 3, "3 statuses restored");
        assert_eq(combat_status_stacks(_t, "poison"), 3, "stacks kept");
        assert_near(combat_status_remaining(_t, "poison"), _rem, 0.0001, "remaining kept");
        assert_true(combat_status_find(_t, "shield") >= 0 && combat_status_find(_t, "burn") >= 0, "all back");
    } finally { selftest__cb_end(_st); }
    return true;
}

function selftest_combat_hero_table() {
    var _st = selftest__cb_begin();
    try {
        var _h = selftest__cb_actor("hero", 64, 64);
        var _C = global.__combat;
        var _S = combat_snapshot(_C.S, _h, combat_attack("hero_staff_1"));
        assert_near(_S.base, 8, 0.0001, "level 1: 8");
        assert_near(_S.scale, 1, 0.0001, "phys_dmg_mult 1");
        assert_eq(combat_formula(_S.base, 1, 0.9, 1, 0, 0, 0), 7, "hit 1 low 7");
        assert_eq(combat_formula(_S.base, 1, 1.0999, 1, 0, 0, 0), 9, "hit 1 high 9");
        _S = combat_snapshot(_C.S, _h, combat_attack("hero_staff_3"));
        assert_near(_S.base, 12, 0.0001, "hit 3: x1.5");
        assert_eq(combat_formula(_S.base, 1, 0.9, 1, 0, 0, 0), 11, "hit 3 low 11");
        assert_eq(combat_formula(_S.base, 1, 1.0999, 1, 0, 0, 0), 13, "hit 3 high 13");
        stats_record(_h).level = 5;                      // no level_up events (the HUD listens)
        _S = combat_snapshot(_C.S, _h, combat_attack("hero_staff_1"));
        assert_near(_S.base, 11.2, 0.0001, "level 5: 8 x 1.4");
    } finally { selftest__cb_end(_st); }
    return true;
}
