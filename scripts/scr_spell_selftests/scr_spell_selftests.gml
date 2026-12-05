/// scr_spell_selftests (IDE folder Magic) — Step 22 selftests (`spell.*`). The live book is swapped for a private one
/// and restored; test actors live on ACTOR_SELFTEST_MAP (reuses the scr_combat_selftests helpers).

/// @function selftest_register_spell()
function selftest_register_spell() {
    selftest_register("spell.level_tables", selftest_spell_tables);
    selftest_register("spell.xp_scenarios", selftest_spell_xp);
    selftest_register("spell.pacing", selftest_spell_pacing);
    selftest_register("spell.enforcement", selftest_spell_enforce);
    selftest_register("spell.interrupts", selftest_spell_interrupts);
    selftest_register("spell.patch", selftest_spell_patch);
    selftest_register("spell.snapshot", selftest_spell_snapshot);
    selftest_register("spell.save_roundtrip", selftest_spell_save);
}

/// Private book, a caster with mana that owns it, a target 40 px to the right.
function selftest__sp_begin() {
    var _G = global.__spell;
    var _st = { cb: selftest__cb_begin(), book: _G.book, aid: _G.book_aid, caster: undefined, target: undefined, aim: undefined };
    spell_cancel_all();
    var _def = util_deep_copy(data_row("actor_defs", "dummy_humanoid"));
    _def.brain = "none";
    _def.art.random_look = false;
    _def.faction = "player";
    _def.base_stats = { hp: 1000, mana: 100, move_speed: 0 };
    _def[$ "id"] = "st_sp_caster";
    actor__def_add(_def);
    _st.caster = selftest__cb_actor("st_sp_caster", 100, 100);
    _st.target = selftest__cb_actor("training_dummy", 140, 100);     // hostile to the player faction (area effects need it)
    stats_heal_full(_st.caster);
    _G.book = spell__book_new();
    _G.book_aid = _st.caster.aid;
    var _ids = spell_ids();
    for (var _i = 0; _i < array_length(_ids); _i++) _G.book.known[$ _ids[_i]] = true;
    _st.aim = { x: 140, y: 100, angle: 0, aid: _st.target.aid };
    return _st;
}

function selftest__sp_end(_st) {
    var _G = global.__spell;
    spell_cancel_all();
    _G.book = _st.book;
    _G.book_aid = _st.aid;
    selftest__cb_end(_st.cb);
    actor__def_remove("st_sp_caster");
}

function selftest__sp_run(_secs) {
    var _n = ceil(_secs / DT);
    for (var _i = 0; _i < _n; _i++) spell_tick_all(DT);
}

function selftest_spell_tables() {
    var _a = spell_resolve("test_bolt", 1), _b = spell_resolve("test_bolt", 10);
    assert_near(_b.pw / _a.pw, 2.08, 0.000001, "power L10");
    assert_near(_b.cost.mana / _a.cost.mana, 0.73, 0.000001, "cost L10");
    assert_near(_b.cooldown / _a.cooldown, 0.73, 0.000001, "cooldown L10");
    assert_near(_b.range / _a.range, 1.36, 0.000001, "range L10");
    assert_near(_b.duration, 1.45, 0.000001, "duration L10");
    var _l5 = spell_xp_next(1) + spell_xp_next(2) + spell_xp_next(3) + spell_xp_next(4);
    assert_eq(_l5, 304, "xp to L5");
    var _l10 = 0;
    for (var _n = 1; _n <= 9; _n++) _l10 += spell_xp_next(_n);
    assert_eq(_l10, 2430, "xp to L10");
    return true;
}

function selftest_spell_xp() {
    // damaging, tier 1, target level 10 -> factor 1
    assert_near(spell_xp_points(true, 0, false, 10, 10, 1, 1, 1), 1, 0.000001, "0 hits");
    assert_near(spell_xp_points(true, 1, false, 10, 10, 1, 1, 1), 2, 0.000001, "1 hit");
    assert_near(spell_xp_points(true, 3, false, 10, 10, 1, 1, 1), 4, 0.000001, "3 hits");
    assert_near(spell_xp_points(true, 5, false, 10, 10, 1, 1, 1), 4, 0.000001, "5 hits cap at 3");
    assert_near(spell_xp_points(true, 1, true, 10, 10, 1, 1, 1), 4, 0.000001, "kill +2");
    assert_near(spell_xp_points(true, 1, false, 1, 10, 1, 1, 1), 0.5, 0.000001, "low clamp 0.25");
    assert_near(spell_xp_points(true, 1, false, 99, 10, 1, 1, 1), 3, 0.000001, "high clamp 1.5");
    assert_near(spell_xp_points(false, 0, false, 0, 1, 1, 2, 2), 0.25, 0.000001, "utility low clamp");
    assert_near(spell_xp_points(false, 0, false, 0, 50, 1, 2, 2), 1, 0.000001, "utility high clamp");
    return true;
}

function selftest_spell_pacing() {
    var _h = spell_pace_hours(global.__spell.cfg.xp_rate);
    assert_true(_h[0] >= 2 && _h[0] <= 3, "L5 hours " + string(_h[0]));
    assert_true(_h[1] >= 15 && _h[1] <= 20, "L10 hours " + string(_h[1]));
    return true;
}

function selftest_spell_enforce() {
    var _st = selftest__sp_begin();
    try {
        var _c = _st.caster, _aim = _st.aim;
        assert_eq(spell_can_cast(_c, "nope", _aim), "unknown", "unknown id");
        spell_unlearn("test_bolt");
        assert_eq(spell_can_cast(_c, "test_bolt", _aim), "unknown", "not learned");
        spell_learn("test_bolt");
        actor_set_mana(_c, 0);
        assert_eq(spell_cast(_c, "test_bolt", _aim), "mana", "no mana");
        assert_near(actor_get_mana(_c), 0, 0.000001, "nothing spent");
        actor_set_mana(_c, 100);
        assert_eq(spell_can_cast(_c, "test_beam", { x: 900, y: 100, angle: 0, aid: -1 }), "target", "no target");
        assert_eq(spell_cast(_c, "test_blink", _aim), "", "blink casts");
        assert_near(actor_get_mana(_c), 90, 0.001, "mana paid");
        assert_eq(spell_can_cast(_c, "test_blink", _aim), "cooldown", "cooldown");
        assert_true(spell_hotbar_set(0, "test_bolt"), "assign");
        assert_true(spell_hotbar_set(3, "test_bolt"), "move");
        assert_eq(spell_hotbar_get(0), "", "one slot per spell");
        assert_true(!spell_hotbar_set(1, "nope"), "unknown refused");
    } finally { selftest__sp_end(_st); }
    return true;
}

function selftest_spell_interrupts() {
    var _st = selftest__sp_begin();
    try {
        var _c = _st.caster, _aim = _st.aim;
        // forced: no refund, cooldown <= 1 s
        assert_eq(spell_cast(_c, "test_nova", _aim), "", "nova starts");
        assert_true(spell_is_casting(_c.aid), "casting");
        combat_status_apply(_c, "stun", 1, 1);
        selftest__sp_run(DT);
        assert_true(!spell_is_casting(_c.aid), "stun interrupts");
        assert_near(actor_get_mana(_c), 82, 0.001, "no refund");
        assert_near(spell_cooldown_left("test_nova"), 1, 0.001, "short cooldown");
        assert_near(spell_xp("test_nova"), 0, 0.000001, "no xp");
        combat_status_clear(_c, false);
        _c.cb.ctl = 0;
        _c.flags = _c.flags & ~ACTOR_F_STUNNED;
        // player cancel: half back, no cooldown
        spell_cooldown_reset();
        actor_set_mana(_c, 100);
        actor_set_state(_c, ActorState.IDLE);
        assert_eq(spell_cast(_c, "test_nova", _aim), "", "nova again");
        assert_true(spell_interrupt(_c.aid, "cancel"), "cancel");
        assert_near(actor_get_mana(_c), 91, 0.001, "50 % back");
        assert_near(spell_cooldown_left("test_nova"), 0, 0.000001, "no cooldown");
        // channel: ends when the target leaves 1.25 x range
        spell_cooldown_reset();
        actor_set_state(_c, ActorState.IDLE);
        assert_eq(spell_cast(_c, "test_beam", _aim), "", "beam starts");
        selftest__sp_run(0.6);
        assert_true(actor_get_hp(_st.target) < 1000, "beam ticked");
        actor_set_pos(_st.target, 400, 100);
        selftest__sp_run(DT);
        assert_true(!spell_is_casting(_c.aid), "out of range ends it");
        assert_true(spell_xp("test_beam") > 0, "xp for a landed tick");
    } finally { selftest__sp_end(_st); }
    return true;
}

function selftest_spell_patch() {
    var _R = { pw: 1, cost: { mana: 10, stamina: 0, hp: 0, souls: 0 }, cooldown: 2, range: 100, duration: 1, radius: 8, effects: [], vfx: {} };
    spell_apply_patch(_R, { mult: { power: 1.5, cost: 0.5, cooldown: 0.5 }, set: { radius: 32 }, add_effects: [{ kind: "heal", base: 1 }] });
    assert_near(_R.pw, 1.5, 0.000001, "power");
    assert_near(_R.cost.mana, 5, 0.000001, "cost");
    assert_near(_R.cooldown, 1, 0.000001, "cooldown");
    assert_eq(_R.radius, 32, "set");
    assert_eq(array_length(_R.effects), 1, "add");
    spell_apply_patch(_R, { replace_effects: [] });
    assert_eq(array_length(_R.effects), 0, "replace");
    var _h = spell_resolve("test_bolt", 5, "heavy"), _p = spell_resolve("test_bolt", 5);
    assert_near(_h.pw / _p.pw, 1.25, 0.000001, "evolution from data");
    return true;
}

function selftest_spell_snapshot() {
    var _st = selftest__sp_begin();
    try {
        var _c = _st.caster;
        assert_eq(spell_cast(_c, "test_nova", _st.aim), "", "cast");
        var _cast = spell_current(_c.aid);
        spell_set_level("test_nova", 10);
        assert_eq(_cast.R.level, 1, "the running cast keeps level 1");
        selftest__sp_run(1.6);
        assert_true(!spell_is_casting(_c.aid), "finished");
        assert_eq(spell_book_resolve("test_nova").level, 10, "next cast uses 10");
        assert_true(actor_get_hp(_st.target) < 1000, "nova hit");
    } finally { selftest__sp_end(_st); }
    return true;
}

function selftest_spell_save() {
    var _st = selftest__sp_begin();
    try {
        spell_set_level("test_bolt", 5);
        spell_add_xp("test_bolt", 7.5);
        spell_evolve("test_bolt", 5, "swift");
        spell_hotbar_set(6, "test_bolt");
        spell_cooldown_set("test_nova", 3);
        var _json = json_stringify(spell__save());
        spell__load(json_parse(_json), {});
        assert_eq(spell_level("test_bolt"), 5, "level");
        assert_near(spell_xp("test_bolt"), 7.5, 0.000001, "xp");
        assert_eq(spell_book_resolve("test_bolt").cooldown, spell_resolve("test_bolt", 5, "swift").cooldown, "evolution");
        assert_eq(spell_hotbar_get(6), "test_bolt", "hotbar");
        assert_near(spell_cooldown_left("test_nova"), 3, 0.000001, "cooldown kept");
        assert_true(spell_knows("test_nova"), "known");
    } finally { selftest__sp_end(_st); }
    return true;
}
