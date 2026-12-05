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
    selftest_register("spell.vfx_data", selftest_spell_vfx_data);
    selftest_register("spell.vfx_caps", selftest_spell_vfx_caps);
    selftest_register("spell.starter_damage", selftest_spell_damage);
    selftest_register("spell.starter_hit_sets", selftest_spell_hitsets);
    selftest_register("spell.starter_corpse", selftest_spell_corpse);
    selftest_register("spell.starter_ward_curse", selftest_spell_ward);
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

// ----------------------------------------------------------------------------- Step 23

/// Fresh cast on a rested caster with no crits.
function selftest__sp_cast(_st, _id, _aim) {
    var _c = _st.caster;
    spell_cooldown_reset();
    actor_set_state(_c, ActorState.IDLE);
    actor_set_mana(_c, 100);
    stats_mod_add(_c, "crit_chance", "override", 0, "selftest", 0);
    return spell_cast(_c, _id, _aim);
}

function selftest__sp_lost(_a) { return actor_get_hp_max(_a) - actor_get_hp(_a); }

function selftest_spell_vfx_data() {
    var _ids = spell_ids();
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _D = spell_def(_ids[_i]);
        assert_true(asset_frame_exists(_D.icon_key), _ids[_i] + " icon");
        var _k = variable_struct_get_names(_D.vfx);
        for (var _j = 0; _j < array_length(_k); _j++) assert_true(combat_vfx_row(_D.vfx[$ _k[_j]]) != undefined, _ids[_i] + " vfx." + _k[_j]);
    }
    var _v = data_ids("vfx");
    for (var _n = 0; _n < array_length(_v); _n++) {
        var _r = data_row("vfx", _v[_n]);
        if (_r[$ "frames"] != undefined) assert_eq(asset_anim_length(combat_vfx_row(_v[_n]).anim[0]), _r.frames, _v[_n] + " frames");
    }
    return true;
}

function selftest_spell_vfx_caps() {
    var _C = global.__combat;
    combat_fx_clear();
    var _rs = rng_state_get(global.rng.cosmetic), _sh = _C.cfg.shake_scale;
    _C.cfg.shake_scale = 0;
    try {
        var _tel = combat_vfx_spawn(combat_vfx_row("spike_telegraph"), 0, 0, 0, 1, -1, 5);
        combat_vfx_stress(_C.cfg.part_cap + 500, 0, 0);
        for (var _i = 0; _i < _C.cfg.fx_cap * 2; _i++) combat_vfx_spawn(combat_vfx_row("bone_shard_impact"), 0, 0, 0);
        assert_eq(combat_vfx_particle_count(), _C.cfg.part_cap, "particle cap");
        assert_eq(combat_fx_count(), _C.cfg.fx_cap, "sprite cap");
        assert_true(_C.e_live[_tel] && _C.e_V[_tel] == combat_vfx_row("spike_telegraph"), "telegraph never recycled");
    } finally {
        combat_fx_clear();
        rng_state_set(global.rng.cosmetic, _rs);
        _C.cfg.shake_scale = _sh;
    }
    return true;
}

function selftest_spell_damage() {
    var _st = selftest__sp_begin();
    try {
        var _c = _st.caster, _t = _st.target;
        var _m = actor_get_stat(_c, "spell_dmg_mult");
        // drain: damage per tick and 50 % back
        stats_damage(_c, 500);
        var _hp0 = actor_get_hp(_c);
        assert_eq(selftest__sp_cast(_st, "life_drain", _st.aim), "", "drain casts");
        selftest__sp_run(0.26);
        var _lost = selftest__sp_lost(_t);
        assert_true(_lost > 0 && _lost <= ceil(5 * _m * 1.1) + 1, "drain tick " + string(_lost));
        assert_near(actor_get_hp(_c) - _hp0, _lost * 0.5, 1, "heals half");
        spell_interrupt(_c.aid, "end");
        // placeholders spend nothing
        var _uid = combat_corpse_add_at("training_dummy", 1, 130, 100, ACTOR_SELFTEST_MAP);
        assert_eq(selftest__sp_cast(_st, "raise_dead", { x: 130, y: 100, angle: 0, aid: _uid }), "", "raise casts");
        selftest__sp_run(2.1);
        assert_near(actor_get_mana(_c), 100, 0.001, "no mana");
        assert_near(spell_cooldown_left("raise_dead"), 0, 0.000001, "no cooldown");
        assert_near(spell_xp("raise_dead"), 0, 0.000001, "no xp");
        assert_true(combat_corpse_index(_uid) >= 0, "corpse stays");
        combat_corpse_remove(_uid, "selftest");
    } finally { selftest__sp_end(_st); }
    return true;
}

function selftest_spell_hitsets() {
    var _st = selftest__sp_begin();
    try {
        var _c = _st.caster, _front = _st.target;                 // caster (100,100), front target (140,100)
        var _behind = selftest__cb_actor("training_dummy", 60, 100);
        var _side = selftest__cb_actor("training_dummy", 100, 170);
        var _m = actor_get_stat(_c, "spell_dmg_mult");
        assert_eq(selftest__sp_cast(_st, "grave_chill", { x: 200, y: 100, angle: 0, aid: -1 }), "", "chill");
        selftest__sp_run(0.3);
        assert_true(selftest__sp_lost(_front) > 0, "cone hits ahead");
        assert_eq(selftest__sp_lost(_behind), 0, "not behind");
        assert_eq(selftest__sp_lost(_side), 0, "not beside");
        assert_near(combat_status_remaining(_front, "slow"), 3, 0.5, "slow 3 s");
        stats_heal_full(_front);
        assert_eq(selftest__sp_cast(_st, "bone_spike", { x: 150, y: 100, angle: 0, aid: -1 }), "", "spike");
        selftest__sp_run(0.5);
        assert_eq(selftest__sp_lost(_front), 0, "telegraph first");
        selftest__sp_run(0.8);
        var _d = selftest__sp_lost(_front);
        assert_true(_d >= floor(22 * _m * 0.9 * 0.5) && _d <= ceil(22 * _m * 1.1), "spiked once " + string(_d));
        assert_eq(selftest__sp_lost(_side), 0, "outside the line");
        assert_eq(selftest__sp_lost(_c), 0, "never the caster");
    } finally { selftest__sp_end(_st); }
    return true;
}

function selftest_spell_corpse() {
    var _st = selftest__sp_begin();
    try {
        var _c = _st.caster, _near = _st.target;
        var _far = selftest__cb_actor("training_dummy", 260, 100);
        var _aim = { x: 150, y: 100, angle: 0, aid: -1 };
        assert_eq(selftest__sp_cast(_st, "corpse_explosion", _aim), "corpse", "no corpse");
        assert_near(actor_get_mana(_c), 100, 0.001, "nothing spent");
        // vanishes mid-cast: refunded
        var _uid = combat_corpse_add_at("training_dummy", 4, 150, 100, ACTOR_SELFTEST_MAP);
        assert_eq(selftest__sp_cast(_st, "corpse_explosion", _aim), "", "casts");
        combat_corpse_remove(_uid, "selftest");
        selftest__sp_run(0.3);
        assert_near(actor_get_mana(_c), 100, 0.001, "fizzle refunds");
        _uid = combat_corpse_add_at("training_dummy", 4, 150, 100, ACTOR_SELFTEST_MAP);
        assert_eq(selftest__sp_cast(_st, "corpse_explosion", _aim), "", "casts again");
        selftest__sp_run(0.3);
        assert_true(combat_corpse_index(_uid) < 0, "consumed");
        assert_true(selftest__sp_lost(_near) > 0, "neighbour hurt");
        assert_eq(selftest__sp_lost(_far), 0, "outside the radius");
        assert_eq(selftest__sp_lost(_c), 0, "caster safe");
    } finally { selftest__sp_end(_st); }
    return true;
}

function selftest_spell_ward() {
    var _st = selftest__sp_begin();
    try {
        var _c = _st.caster;
        assert_eq(selftest__sp_cast(_st, "spectral_ward", _st.aim), "", "ward");
        var _i = combat_status_find(_c, "shield");
        assert_true(_i >= 0, "shield");
        assert_near(_c.cb.pool[_i], 40, 0.001, "absorbs 40");
        _c.cb.pool[_i] = 5;
        assert_eq(selftest__sp_cast(_st, "spectral_ward", _st.aim), "", "recast");
        assert_eq(combat_status_stacks(_c, "shield"), 1, "never stacks");
        assert_near(_c.cb.pool[combat_status_find(_c, "shield")], 40, 0.001, "refreshed");
        assert_eq(selftest__sp_cast(_st, "curse_of_weakness", _st.aim), "", "curse");
        selftest__sp_run(0.45);
        assert_near(combat_status_remaining(_st.target, "weakness"), 10, 0.2, "weakness 10 s");
    } finally { selftest__sp_end(_st); }
    return true;
}
