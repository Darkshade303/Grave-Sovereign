/// scr_spell_book_dev (IDE folder Debug) — Step 27: console commands and the `book.*` selftests.
///   spellbook open | loadout save|load <1-3> | affinity | evolve <spell> <5|10> <evo|none> (same code path as the UI)
/// The selftests swap in a private book (selftest__sp_begin from scr_spell_selftests) and always restore it.
/// Docs: docs/systems/spells.md "Step 27".

/// @function spell_book_dev_init()
function spell_book_dev_init() {
    con_register("spellbook open", "spellbook open: open the Skill Book (same as the key)", spell_book_dev__cmd_open);
    con_register("loadout save", "loadout save <1-3>: store the current hotbar", spell_book_dev__cmd_lo_save, [{ name: "n", type: "int" }]);
    con_register("loadout load", "loadout load <1-3>: load a hotbar loadout", spell_book_dev__cmd_lo_load, [{ name: "n", type: "int" }]);
    con_register("affinity", "affinity: levels and damage bonus per school", spell_book_dev__cmd_affinity);
    // `evolve` (scr_spell_dev) now goes through spell_evolve_choose: re-register it here, same name and arguments
    con_unregister("evolve");
    con_register("evolve", "evolve <spell> <5|10> <evo|none>: choose an evolution (the UI's code path: Souls price applies)", spell_book_dev__cmd_evolve,
        [{ name: "id", type: "string" }, { name: "milestone", type: "int" }, { name: "evo", type: "string" }]);
}

function spell_book_dev__cmd_open(_a) {
    if (ui_find_screen("skill_book") != undefined) { con_warn("already open"); return; }
    if (actor_player_hero() == undefined) { con_error("no hero"); return; }
    ui_push(ui_book_screen());
    con_ok("Skill Book (it opens when the console closes)");
}

function spell_book_dev__cmd_lo_save(_a) {
    if (!spell_loadout_save(_a.n - 1)) { con_error("loadout 1-3"); return; }
    con_ok("saved " + spell_loadout_name(_a.n - 1));
}

function spell_book_dev__cmd_lo_load(_a) {
    if (_a.n < 1 || _a.n > SPELL_LOADOUTS) { con_error("loadout 1-3"); return; }
    ui_book_loadout_load(_a.n - 1);
    var _s = "bar:";
    for (var _i = 0; _i < SPELL_SLOTS; _i++) _s += " " + string(_i + 1) + "=" + ((spell_hotbar_get(_i) == "") ? "-" : spell_hotbar_get(_i));
    con_print(_s);
}

function spell_book_dev__cmd_affinity(_a) {
    var _sc = spell_schools();
    for (var _i = 0; _i < array_length(_sc); _i++) {
        var _lv = spell_school_levels(_sc[_i].id);
        var _h = actor_player_hero();
        var _st = (_h != undefined) ? actor_get_stat(_h, "affinity_" + _sc[_i].id) : 0;
        con_print(_sc[_i].id + ": levels " + string(_lv) + " -> +" + string(round(spell_affinity_of(_lv) * 1000) / 10) + "% (hero stat +" + string(round(_st * 1000) / 10) + "%)");
    }
    var _E = spell_passives_expected();
    for (var _p = 0; _p < array_length(_E); _p++) con_print("passive " + _E[_p].stat + " " + _E[_p].op + " " + string(_E[_p].v));
}

function spell_book_dev__cmd_evolve(_a) {
    if (spell_def(_a.id) == undefined) { con_error("unknown spell '" + _a.id + "' (spells)"); return; }
    var _r = spell_evolve_choose(_a.id, _a.milestone, (_a.evo == "none") ? "" : _a.evo);
    if (_r == "") con_ok("evolution set");
    else con_warn("refused (" + _r + "): milestone 5 or 10, spell at that level, evolution id from spells.json, Souls for a change");
}

// =====================================================================================
// Selftests
// =====================================================================================

/// @function selftest_register_book()
function selftest_register_book() {
    selftest_register("book.assign_swap", selftest_book_assign);
    selftest_register("book.evolution", selftest_book_evolution);
    selftest_register("book.loadouts", selftest_book_loadouts);
    selftest_register("book.cast_deferral", selftest_book_deferral);
    selftest_register("book.passive_affinity", selftest_book_passive);
    selftest_register("book.save_vanished", selftest_book_save);
    selftest_register("book.numbers", selftest_book_numbers);
    selftest_register("book.data", selftest_book_data);
    selftest_register("ui.book_nav", selftest_ui_book_nav);
}

/// @function selftest_book_assign()
/// @returns {Bool}
function selftest_book_assign() {
    var _st = selftest__sp_begin();
    try {
        spell_hotbar_set(4, "");
        for (var _s = 0; _s < SPELL_SLOTS; _s++) spell_hotbar_set(_s, "");
        assert_eq(spell_hotbar_assign(2, "bone_shard"), "", "assign");
        assert_eq(spell_hotbar_get(2), "bone_shard", "slot 3 holds it");
        assert_eq(spell_hotbar_assign(4, "bone_spike"), "", "second spell");
        assert_eq(spell_hotbar_swap(4, 2), "", "swap");
        assert_eq(spell_hotbar_get(2), "bone_spike", "swapped (a)");
        assert_eq(spell_hotbar_get(4), "bone_shard", "swapped (b)");
        // dropping a book spell on an occupied slot replaces the occupant, which leaves the bar
        assert_eq(spell_hotbar_assign(2, "grave_chill"), "", "replace");
        assert_eq(spell_hotbar_get(2), "grave_chill", "new occupant");
        var _n = 0;
        for (var _i = 0; _i < SPELL_SLOTS; _i++) if (spell_hotbar_get(_i) == "bone_spike") _n += 1;
        assert_eq(_n, 0, "the replaced spell left the bar");
        // one slot per spell: assigning moves it
        assert_eq(spell_hotbar_assign(6, "bone_shard"), "", "move");
        assert_eq(spell_hotbar_get(4), "", "old slot cleared");
        assert_eq(spell_hotbar_get(6), "bone_shard", "new slot");
        // swap with an empty slot just moves it
        assert_eq(spell_hotbar_swap(6, 0), "", "swap with empty");
        assert_eq(spell_hotbar_get(0), "bone_shard", "moved");
        assert_eq(spell_hotbar_get(6), "", "emptied");
        assert_eq(spell_hotbar_clear(0), "", "clear");
        // refusals
        assert_eq(spell_hotbar_assign(1, "no_such_spell"), "unknown", "unknown id");
        assert_eq(spell_hotbar_assign(8, "bone_shard"), "slot", "bad slot");
        spell_unlearn("bone_spike");
        assert_eq(spell_hotbar_assign(1, "bone_spike"), "locked", "not learned");
        assert_eq(spell_hotbar_get(1), "", "nothing changed");
    } finally { selftest__sp_end(_st); }
    return true;
}

/// @function selftest_book_evolution()
/// @returns {Bool}
function selftest_book_evolution() {
    var _st = selftest__sp_begin();
    var _souls = soul_count();
    var _free = global.__spell.cfg.evo_free;
    try {
        spell_hotbar_set(3, "bone_shard");
        spell_set_level("bone_shard", 5);
        assert_eq(spell_evolution_pending("bone_shard"), 5, "badge: milestone 5 waits");
        var _base = spell_numbers_now("bone_shard");
        assert_eq(_base.pierce, 0, "no pierce before");
        assert_eq(spell_evolve_choose("bone_shard", 5, "bone_shard_lance"), "", "choose Lance (first choice is free)");
        assert_eq(spell_evolution_pending("bone_shard"), 0, "badge gone");
        var _lance = spell_numbers_now("bone_shard");
        assert_eq(_lance.pierce, 3, "Lance pierces 3");
        assert_near(_lance.dmg, _base.dmg * 1.3, 0.0001, "damage x1.3");
        assert_eq(spell_hotbar_get(3), "bone_shard", "the hotbar slot never changes");
        assert_true(spell_def("bone_shard").effects[0][$ "pierce"] == undefined, "the shared definition is untouched by the dotted patch");
        // projectile parameters reach the effect the cast reads
        assert_eq(spell_book_resolve("bone_shard").effects[0].pierce, 3, "resolved effect carries pierce");
        // change: Splinter (free while the hero is level <= 10)
        assert_eq(spell_evolve_choose("bone_shard", 5, "bone_shard_splinter"), "", "change at low level is free");
        var _spl = spell_numbers_now("bone_shard");
        assert_eq(_spl.count, 3, "3 shards");
        assert_near(_spl.dmg, _base.dmg * 0.45, 0.0001, "45% each");
        assert_eq(_spl.pierce, 0, "Lance's pierce is gone");
        // price: 2 x ceil(level / 5) Souls above level 10; cancelling = never calling choose
        global.__spell.cfg.evo_free = 0;
        var _lv = stats_level(_st.caster);
        assert_eq(spell_evolve_price("bone_shard", 5), 2 * ceil(_lv / 5), "price formula");
        soul_set(0);
        assert_eq(spell_evolve_choose("bone_shard", 5, "bone_shard_lance"), "souls", "not enough Souls");
        assert_eq(spell_evolution_choice("bone_shard", 5), "bone_shard_splinter", "the old choice is kept");
        soul_set(100);
        assert_eq(spell_evolve_choose("bone_shard", 5, "bone_shard_lance"), "", "paid");
        assert_eq(soul_count(), 100 - 2 * ceil(_lv / 5), "Souls spent");
        assert_eq(spell_evolve_choose("bone_shard", 5, "bone_shard_lance"), "same", "same choice refused");
        // revert: the resolved numbers return to the base
        assert_eq(spell_evolve_choose("bone_shard", 5, ""), "", "clear");
        assert_near(spell_numbers_now("bone_shard").dmg, _base.dmg, 0.0001, "reverted");
        assert_eq(spell_evolve_choose("bone_shard", 10, "bone_shard_barrage"), "level", "milestone 10 needs level 10");
        assert_eq(spell_evolve_choose("bone_shard", 5, "no_such"), "evo", "unknown evolution id");
        // life drain: Siphon chains, Surge heals more
        spell_set_level("life_drain", 5);
        assert_eq(spell_evolve_choose("life_drain", 5, "life_drain_siphon"), "", "Siphon");
        assert_eq(spell_numbers_now("life_drain").chain, 1, "chain 1");
        assert_eq(spell_evolve_choose("life_drain", 5, "life_drain_surge"), "", "Surge");
        assert_near(spell_numbers_now("life_drain").share, 0.7, 0.0001, "heals 70%");
    } finally {
        global.__spell.cfg.evo_free = _free;
        soul_set(_souls);
        selftest__sp_end(_st);
    }
    return true;
}

/// @function selftest_book_loadouts()
/// @returns {Bool}
function selftest_book_loadouts() {
    var _st = selftest__sp_begin();
    try {
        for (var _s = 0; _s < SPELL_SLOTS; _s++) spell_hotbar_set(_s, "");
        spell_hotbar_set(0, "bone_shard"); spell_hotbar_set(1, "bone_spike"); spell_hotbar_set(5, "grave_chill");
        assert_true(spell_loadout_save(1), "save B");
        for (var _t = 0; _t < SPELL_SLOTS; _t++) spell_hotbar_set(_t, "");
        spell_hotbar_set(2, "life_drain");
        var _r = spell_loadout_load(1);
        assert_true(_r.ok && _r.loaded == 3 && _r.skipped == 0, "load B");
        assert_true(spell_hotbar_get(0) == "bone_shard" && spell_hotbar_get(1) == "bone_spike" && spell_hotbar_get(5) == "grave_chill" && spell_hotbar_get(2) == "", "bar restored");
        // an unlearned spell is skipped, the rest loads
        spell_unlearn("bone_spike");
        var _r2 = spell_loadout_load(1);
        assert_true(_r2.ok && _r2.loaded == 2 && _r2.skipped == 1, "one skipped");
        assert_eq(spell_hotbar_get(1), "", "skipped slot stays empty");
        assert_eq(spell_loadout_load(2).reason, "empty", "an empty loadout");
        assert_eq(spell_loadout_load(7).reason, "slot", "bad index");
        assert_eq(spell_loadout_rename(0, "  Raiser "), "", "rename trims");
        assert_eq(spell_loadout_name(0), "Raiser", "name");
        assert_eq(spell_loadout_rename(0, "this name is much too long"), "name", "too long");
        assert_true(string_length(spell_loadout_name(2)) > 0, "default name");
    } finally { selftest__sp_end(_st); }
    return true;
}

/// @function selftest_book_deferral()
/// @returns {Bool}
function selftest_book_deferral() {
    var _st = selftest__sp_begin();
    try {
        for (var _s = 0; _s < SPELL_SLOTS; _s++) spell_hotbar_set(_s, "");
        spell_hotbar_set(0, "test_nova");
        spell_loadout_save(0);
        assert_eq(selftest__sp_cast(_st, "test_nova", _st.aim), "", "start a 1.5 s cast");
        assert_true(spell_is_casting(_st.caster.aid), "casting");
        assert_eq(spell_hotbar_assign(0, "bone_shard"), "deferred", "assignment waits");
        assert_eq(spell_hotbar_get(0), "test_nova", "the bar is unchanged during the cast");
        assert_eq(spell_loadout_load(0).reason, "casting", "loadouts are blocked");
        assert_eq(spell_hotbar_pending(), 1, "one change queued");
        selftest__sp_run(2.0);
        assert_true(!spell_is_casting(_st.caster.aid), "cast finished");
        spell_book_update();
        assert_eq(spell_hotbar_get(0), "bone_shard", "applied after the cast");
        assert_eq(spell_hotbar_pending(), 0, "queue empty");
    } finally { selftest__sp_end(_st); }
    return true;
}

/// @function selftest_book_passive()
/// @returns {Bool}
function selftest_book_passive() {
    var _st = selftest__sp_begin();
    try {
        var _c = _st.caster;
        spell_set_level("bone_shard", 2);
        assert_true(spell_effects_recompute(), "recompute");
        var _crit2 = actor_get_stat(_c, "crit_chance");
        spell_set_level("bone_shard", 3);
        spell_effects_recompute();
        var _crit3 = actor_get_stat(_c, "crit_chance");
        assert_near(_crit3 - _crit2, 0.02, 0.0001, "level 3: +2% crit chance");
        spell_effects_recompute(); spell_effects_recompute();
        assert_near(actor_get_stat(_c, "crit_chance"), _crit3, 0.000001, "idempotent (no stacking)");
        spell_unlearn("bone_shard");
        spell_effects_recompute();
        assert_near(actor_get_stat(_c, "crit_chance"), _crit2, 0.0001, "gone when unlearned");
        spell_learn("bone_shard");
        spell_set_level("bone_shard", 2);
        spell_effects_recompute();
        assert_near(actor_get_stat(_c, "crit_chance"), _crit2, 0.0001, "gone below level 3");
        // affinity table: floor(levels / 5) x 1 %
        assert_near(spell_affinity_of(0), 0, 0.000001, "0");
        assert_near(spell_affinity_of(4), 0, 0.000001, "4");
        assert_near(spell_affinity_of(5), 0.01, 0.000001, "5");
        assert_near(spell_affinity_of(19), 0.03, 0.000001, "19");
        assert_near(spell_affinity_of(20), 0.04, 0.000001, "20");
        // 20+ levels of Death Magic: the hero stat follows
        spell_set_level("bone_shard", 10); spell_set_level("bone_spike", 10);
        var _lv = spell_school_levels("death_magic");
        spell_effects_recompute();
        assert_true(_lv >= 20, "20 levels or more (" + string(_lv) + ")");
        assert_near(actor_get_stat(_c, "affinity_death_magic"), floor(_lv / 5) * 0.01, 0.000001, "affinity_death_magic");
        assert_near(spell_affinity("death_magic"), floor(_lv / 5) * 0.01, 0.000001, "spell_affinity");
        assert_near(actor_get_stat(_c, "affinity_reanimation"), spell_affinity("reanimation"), 0.000001, "other schools");
        spell_unlearn("bone_spike"); spell_effects_recompute();
        assert_true(actor_get_stat(_c, "affinity_death_magic") < floor(_lv / 5) * 0.01 + 0.0001, "unlearn lowers it");
    } finally { selftest__sp_end(_st); }
    return true;
}

/// @function selftest_book_save()
/// @returns {Bool}
function selftest_book_save() {
    var _st = selftest__sp_begin();
    try {
        spell_set_level("bone_shard", 5);
        spell_evolve_choose("bone_shard", 5, "bone_shard_lance");
        spell_fav_set("bone_spike", true);
        spell_recent_push("bone_spike"); spell_recent_push("bone_shard");
        spell_hotbar_set(0, "bone_shard");
        spell_loadout_save(1);
        spell_loadout_rename(1, "Pack");
        var _json = json_stringify(spell__save());
        spell__load(json_parse(_json), {});
        assert_eq(spell_evolution_choice("bone_shard", 5), "bone_shard_lance", "evolution persisted");
        assert_true(spell_fav("bone_spike") && !spell_fav("bone_shard"), "favourites persisted");
        assert_eq(spell_recent_list()[0], "bone_shard", "recent order (newest first)");
        assert_eq(spell_loadout_name(1), "Pack", "loadout name");
        assert_eq(spell_hotbar_get(0), "bone_shard", "bar");
        assert_eq(global.__spell.book.loadouts[1].slots[0], "bone_shard", "loadout slots");
        // an evolution id that vanished from the data is dropped (and the badge shows again)
        var _doc = json_parse(_json);
        _doc.spells[$ "bone_shard"].e5 = "gone_from_data";
        log_set_expected(true);
        spell__load(_doc, {});
        log_set_expected(false);
        assert_eq(spell_evolution_choice("bone_shard", 5), "", "dropped");
        assert_eq(spell_evolution_pending("bone_shard"), 5, "badge again");
        // an older save (no book fields) loads with defaults
        var _old = json_parse(_json);
        variable_struct_remove(_old, "fav"); variable_struct_remove(_old, "recent"); variable_struct_remove(_old, "loadouts");
        spell__load(_old, {});
        assert_true(!spell_fav("bone_spike") && array_length(spell_recent_list()) == 0 && !spell_loadout_has(1), "defaults");
    } finally {
        log_set_expected(false);
        selftest__sp_end(_st);
    }
    return true;
}

/// @function selftest_book_numbers()
/// @returns {Bool}
function selftest_book_numbers() {
    var _st = selftest__sp_begin();
    try {
        var _a = spell_numbers("bone_shard", 1), _b = spell_numbers("bone_shard", 2);
        assert_true(_b.dmg > _a.dmg && _b.cost < _a.cost, "level + 1 resolves better numbers (no duplicated maths)");
        assert_true(spell_numbers("bone_shard", 1) == _a, "cached per (spell, level, evolutions)");
        var _t = ui_book_delta_text(_a, _b, false);
        assert_true(string_pos("->", _t) > 0, "deltas shown");
        assert_true(string_pos("Damage", _t) > 0, "label from text file");
        assert_eq(ui_book_delta_text(_a, _a, true), "", "no change, nothing listed");
        // tree modifiers change the numbers and drop the cache
        spell_mod_set("test:book", "bone_shard", "cost", "mult", 0.5);
        assert_near(spell_numbers("bone_shard", 1).cost, _a.cost * 0.5, 0.0001, "modifier applied");
        spell_mod_clear_prefix("test:");
        assert_near(spell_numbers("bone_shard", 1).cost, _a.cost, 0.0001, "and removed");
        // the hint for a spell nobody unlocks yet
        assert_true(string_length(spell_unlock_hint("test_bolt")) > 0, "hint text");
        assert_true(string_length(spell_unlock_hint("raise_dead")) > 0, "tree hint text");
    } finally {
        spell_mod_clear_prefix("test:");
        selftest__sp_end(_st);
    }
    return true;
}

/// @function selftest_book_data()
/// @returns {Bool}
function selftest_book_data() {
    var _ids = spell_ids();
    var _seen = {};
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _D = spell_def(_ids[_i]);
        for (var _ms = 5; _ms <= 10; _ms += 5) {
            var _l = spell_evolution_options(_ids[_i], _ms);
            for (var _e = 0; _e < array_length(_l); _e++) {
                assert_true(!variable_struct_exists(_seen, _l[_e].id), "unique evolution id " + _l[_e].id);
                _seen[$ _l[_e].id] = true;
                assert_true(data_text_has(_l[_e].name_key) && data_text_has(_l[_e].desc_key), "text for " + _l[_e].id);
                // every patch resolves (dotted paths exist) at level 10 with only this evolution chosen
                var _R = (_ms == 5) ? spell_resolve(_ids[_i], 10, _l[_e].id, "") : spell_resolve(_ids[_i], 10, "", _l[_e].id);
                assert_true(_R != undefined, "resolves " + _l[_e].id);
            }
        }
        for (var _p = 0; _p < array_length(_D.passives); _p++) assert_true(data_text_has(_D.passives[_p].text_key), "passive text of " + _ids[_i]);
    }
    assert_true(variable_struct_exists(_seen, "bone_shard_lance") && variable_struct_exists(_seen, "life_drain_surge"), "the shipped evolutions");
    return true;
}

/// Focus reaches every control without the mouse: every tab, row, hotbar slot, button, then the evolution modal.
function selftest__book_reach(_S, _min) {
    ui__layout_screen(_S, 960, 540);
    var _F = _S.focusables;
    var _n = array_length(_F);
    var _en = 0;
    for (var _k = 0; _k < _n; _k++) if (_F[_k].enabled) _en += 1;
    assert_true(_en >= _min, "focusables collected (" + string(_en) + ")");
    var _seen = array_create(_n, false), _queue = array_create(_n, 0);
    var _s = 0;
    while (_s < _n && !_F[_s].enabled) _s += 1;
    var _qh = 0, _qt = 0;
    _queue[_qt] = _s; _qt += 1; _seen[_s] = true;
    var _cnt = 1;
    while (_qh < _qt) {
        var _cur = _F[_queue[_qh]]; _qh += 1;
        for (var _d = 0; _d < 4; _d++) {
            var _t = ui_focus_target(_S, _cur, _d);
            if (_t == undefined) continue;
            for (var _q = 0; _q < _n; _q++) if (_F[_q] == _t && !_seen[_q]) { _seen[_q] = true; _queue[_qt] = _q; _qt += 1; _cnt += 1; }
        }
    }
    assert_eq(_cnt, _en, "all " + string(_en) + " enabled controls reachable by direction keys (" + string(_cnt) + ")");
}

/// @function selftest_ui_book_nav()
/// @returns {Bool}
function selftest_ui_book_nav() {
    var _st = selftest__sp_begin();
    var _pc = global.__pc.aid;
    var _S = undefined, _E = undefined;
    try {
        global.__pc.aid = _st.caster.aid;
        stats_raise_level(_st.caster, 6);
        spell_set_level("bone_shard", 5);
        _S = ui_book_screen();
        ui_book__build(_S);
        var _M = _S.data;
        ui_book__update(_S, DT);
        assert_true(array_length(_M.tab_defs) >= 3, "school tabs + favourites + recent");
        assert_true(array_length(_M.rows) > 0, "rows of the first tab");
        // every tab opens, none errors; the last two are Favourites and Recent
        for (var _t = 0; _t < array_length(_M.tab_defs); _t++) { ui_book__tab_select(_S, _t); ui_book__update(_S, DT); }
        assert_eq(_M.tab_defs[array_length(_M.tab_defs) - 2].kind, "fav", "Favourites tab");
        // the Death Magic tab lists Bone Shard with level 5 and the evolution badge waiting
        var _dm = -1;
        for (var _u = 0; _u < array_length(_M.tab_defs); _u++) if (_M.tab_defs[_u].id == "death_magic") _dm = _u;
        assert_true(_dm >= 0, "Death Magic tab exists");
        ui_book__tab_select(_S, _dm);
        ui_book__update(_S, DT);
        assert_true(array_get_index(_M.ids, "bone_shard") >= 0, "Bone Shard listed");
        _M.sel = "bone_shard"; _M.ver += 1;
        ui_book__update(_S, DT);
        assert_eq(spell_evolution_pending("bone_shard"), 5, "badge");
        selftest__book_reach(_S, 12);
        // the modal: both options, reachable
        _E = ui_book_evo_screen(_S, "bone_shard", 5);
        ui_book__evo_build(_E);
        selftest__book_reach(_E, 3);                                          // two Choose buttons + Cancel
        // the modal's Choose button runs spell_evolve_choose (tested above); here the modal must hold both options + Cancel
        var _cols = _E.root.children[0].children[2].children;
        assert_eq(array_length(_cols), 2, "two options side by side");
        assert_eq(spell_evolve_choose("bone_shard", 5, _cols[1].children[3].data), "", "the second Choose button carries its evolution id");
    } finally {
        if (_S != undefined) ui_book__on_pop(_S);
        global.__pc.aid = _pc;
        selftest__sp_end(_st);
    }
    return true;
}
