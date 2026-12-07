/// scr_gear_dev (IDE folder Debug) — Step 33 console commands and selftests.
///   gearbudget <def_id>  |  gearbudget <ilvl> <rarity> <slot>        sets        proc test <unique_id>
/// Docs: docs/systems/gear.md.

/// @function gear_dev_init()
/// @description Boot, after item_init and con_init.
function gear_dev_init() {
    con_register("gearbudget", "gearbudget <def_id> | gearbudget <ilvl> <rarity> <slot>: budget points allowed and used", gear_dev__cmd_budget,
        [{ name: "what", type: "string" }, { name: "rarity", type: "string", optional: true, def: "" },
         { name: "slot", type: "string", optional: true, def: "" }]);
    con_register("sets", "sets: every item set with its pieces and bonuses", gear_dev__cmd_sets);
    con_register("proc test", "proc test <unique_id>: 1000 triggers, hit rate and cooldown", gear_dev__cmd_proc,
        [{ name: "unique_id", type: "string" }]);
    con_register("dress", "dress <actor_def> [set] spawns it; dress hero <set> puts a set on you", gear_dev__cmd_dress,
        [{ name: "who", type: "string" }, { name: "set", type: "string", optional: true, def: "" }]);
}

/// Dev: puts item ids on the hero, ignoring level requirements. Replaced gear goes to the backpack.
function gear_dev__wear(_ids) {
    var _S = global.__inv.S;
    var _n = 0;
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _s = item_create(_ids[_i]);
        if (_s == undefined) continue;
        var _ix = equip_target_slot(_s);
        if (_ix < 0) continue;
        var _old = _S.equip[_ix];
        var _off = (_ix == EQUIP_MAIN && equip__two_handed(_s)) ? _S.equip[EQUIP_OFF] : undefined;
        var _need = (_old != undefined ? 1 : 0) + (_off != undefined ? 1 : 0);
        if (_S.bag.capacity - inv_used(_S.bag) < _need) { con_warn("backpack full: " + _ids[_i] + " skipped"); continue; }
        if (_old != undefined) inv_add(_S.bag, _old);
        if (_off != undefined) { inv_add(_S.bag, _off); _S.equip[EQUIP_OFF] = undefined; equip__emit(EQUIP_OFF, _off, undefined); }
        _S.equip[_ix] = _s;
        equip_recompute();
        equip__emit(_ix, _old, _s);
        _n += 1;
    }
    return _n;
}

function gear_dev__cmd_dress(_a) {
    var _ids = [];
    if (_a.set != "") {
        if (!data_has("item_sets", _a.set)) { con_error("unknown set '" + _a.set + "' (see: sets)"); return; }
        _ids = data_row("item_sets", _a.set).pieces;
    }
    if (_a.who == "hero") {
        if (_a.set == "") { con_error("use: dress hero <set>"); return; }
        if (equip_hero() == undefined) { con_error("dress: no hero (start a game first)"); return; }
        con_ok("wearing " + string(gear_dev__wear(_ids)) + " pieces of " + _a.set);
        return;
    }
    var _D = actor_def(_a.who);
    if (_D == undefined || !_D.layered) { con_error("dress: '" + _a.who + "' is not a humanoid actor def (guard_t1..t5, knight_t3, inquisitor_t4)"); return; }
    var _map = actor_current_map_id();
    var _c = [0, 0];
    actor_dev__centre(_c);
    var _new = actor_create(_a.who, _map, _c[0] + 24, _c[1]);
    if (_new == undefined) { con_error("dress: could not spawn here"); return; }
    if (_a.set != "") gear_visual_apply(_new, gear_visual_loadout(_ids));     // not saved: a load restores the def's gear
    con_ok("spawned " + _a.who + (_a.set != "" ? " in " + _a.set : ""));
}

function gear_dev__cmd_budget(_a) {
    var _def = item_def(_a.what);
    if (_def == undefined) {
        var _il = string_digits(_a.what) == _a.what ? real(_a.what) : 0;
        if (_il < 1 || !data_has("rarities", _a.rarity) || gear_share(_a.slot) <= 0) {
            con_error("use: gearbudget <def_id>  or  gearbudget <ilvl 1-100> <rarity> <slot>");
            return;
        }
        con_ok("ilvl " + string(_il) + " " + _a.rarity + " " + _a.slot + ": " + string_format(gear_budget(_il, _a.rarity, _a.slot), 1, 1) + " points");
        return;
    }
    var _slot = data_get(_def, "slot", "");
    if (_slot == "") { con_error(_a.what + " is not worn"); return; }
    var _il2 = item_ref_ilvl(_def);
    var _w = _def[$ "weapon"];
    var _cap = gear_budget(_il2, _def.rarity, _slot, is_struct(_w) ? _w.hands : 1);
    var _sp = gear_spent(_def);
    var _sum = 0;
    for (var _i = 0; _i < array_length(_sp); _i++) {
        con_print("  " + _sp[_i].stat + ": " + string_format(_sp[_i].points, 1, 1));
        _sum += _sp[_i].points;
    }
    var _fx = data_get(_def, "effects", []);
    for (var _k = 0; _k < array_length(_fx); _k++) {
        if (_fx[_k].type != "proc") continue;
        var _pts = gear_proc_share(_fx[_k]) * _cap;
        con_print("  proc " + _fx[_k].action + ": " + string_format(_pts, 1, 1));
        _sum += _pts;
    }
    con_ok(_a.what + " (ilvl " + string(_il2) + " " + _def.rarity + " " + _slot + "): used " + string_format(_sum, 1, 1)
        + " of " + string_format(_cap, 1, 1) + " points");
}

function gear_dev__cmd_sets(_a) {
    var _ids = data_ids("item_sets");
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _row = data_row("item_sets", _ids[_i]);
        var _pieces = "";
        for (var _p = 0; _p < array_length(_row.pieces); _p++) _pieces += _row.pieces[_p] + " ";
        con_ok(T("set." + _ids[_i]) + " (" + _ids[_i] + "): " + _pieces);
        for (var _b = 0; _b < array_length(_row.bonuses); _b++) {
            var _bonus = _row.bonuses[_b];
            for (var _e = 0; _e < array_length(_bonus.effects); _e++) {
                con_print("    " + string(_bonus.count) + " pieces: " + gear_effect_text(_bonus.effects[_e]));
            }
        }
    }
}

/// Simulates n triggers `gap` seconds apart. Returns {hits, min_gap} (min_gap -1 with fewer than two hits).
function gear_dev__simulate(_e, _n, _gap, _stream) {
    var _left = 0, _hits = 0, _last = -1, _min = -1;
    for (var _i = 0; _i < _n; _i++) {
        var _now = _i * _gap;
        if (gear_proc_roll(_e, _left, _stream)) {
            _hits += 1;
            _left = data_get(_e, "icd_s", 0);
            if (_last >= 0) _min = (_min < 0) ? _now - _last : min(_min, _now - _last);
            _last = _now;
        }
        _left -= _gap;
    }
    return { hits: _hits, min_gap: _min };
}

function gear_dev__cmd_proc(_a) {
    var _def = item_def(_a.unique_id);
    var _fx = (_def == undefined) ? [] : data_get(_def, "effects", []);
    var _found = false;
    for (var _i = 0; _i < array_length(_fx); _i++) {
        var _e = _fx[_i];
        if (_e.type != "proc") continue;
        _found = true;
        var _icd = data_get(_e, "icd_s", 0);
        // triggers further apart than the cooldown test the chance; quick triggers test the cooldown
        var _chance = gear_dev__simulate(_e, 1000, _icd + 1, rng_stream_create("proctest", 1));
        var _quick = gear_dev__simulate(_e, 1000, 0.25, rng_stream_create("proctest", 2));
        var _want = 1000 * _e.chance;
        var _tol = 3 * sqrt(1000 * _e.chance * (1 - _e.chance));
        con_print(gear_effect_text(_e));
        con_ok("chance: " + string(_chance.hits) + " of 1000 (expected " + string(round(_want)) + " +/- " + string(round(_tol)) + ")"
            + (abs(_chance.hits - _want) <= _tol + 0.5 ? " PASS" : " FAIL"));
        con_ok("cooldown " + string(_icd) + " s: " + string(_quick.hits) + " procs, shortest gap " + string(_quick.min_gap)
            + ((_quick.min_gap < 0 || _quick.min_gap >= _icd - 0.001) ? " PASS" : " FAIL"));
    }
    if (!_found) con_error("'" + _a.unique_id + "' has no proc (itemlist unique)");
}

// =====================================================================================
// Selftests
// =====================================================================================

/// @function selftest_register_gear()
function selftest_register_gear() {
    selftest_register("gear.budget_table", selftest_gear_budget);
    selftest_register("gear.coverage", selftest_gear_coverage);
    selftest_register("gear.scaling", selftest_gear_scaling);
    selftest_register("gear.set_bonus", selftest_gear_set);
    selftest_register("gear.proc", selftest_gear_proc);
    selftest_register("gear.visual_coverage", selftest_gear_visual_coverage);
    selftest_register("gear.visual_layers", selftest_gear_visual_layers);
}

/// @function selftest_gear_budget()
/// @returns {Bool}
function selftest_gear_budget() {
    assert_near(gear_budget(50, "epic", "chest"), 166, 1, "ilvl 50 epic chest");
    assert_near(gear_budget(10, "common", "main_hand"), 35, 1, "ilvl 10 common main hand");
    var _levels = [1, 25, 50, 100];
    var _slots = ["main_hand", "off_hand", "head", "chest", "legs", "ring"];
    var _shares = [0.28, 0.08, 0.08, 0.14, 0.10, 0.04];
    for (var _l = 0; _l < 4; _l++) {
        for (var _s = 0; _s < 6; _s++) {
            assert_near(gear_budget(_levels[_l], "rare", _slots[_s]), 10 * power(_levels[_l], 1.1) * 1.35 * _shares[_s], 0.01,
                "row " + string(_levels[_l]) + " " + _slots[_s]);
        }
    }
    return true;
}

/// @function selftest_gear_coverage()
/// Every tier has every slot, sets list real items, uniques have a stat and a proc.
/// @returns {Bool}
function selftest_gear_coverage() {
    var _ids = data_ids("items");
    var _have = {};
    var _uniques = 0;
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _d = data_row("items", _ids[_i]);
        if (_d[$ "tier"] != undefined) _have[$ string(_d.tier) + ":" + _d.slot] = true;
        if (data_get(_d, "unique", false) && is_array(_d[$ "effects"])) _uniques += 1;
    }
    var _slots = ["main_hand", "off_hand", "head", "chest", "legs", "boots", "gloves", "cloak", "amulet", "ring", "soul_vessel", "bag"];
    var _missing = "";
    for (var _t = 1; _t <= 10; _t++) {
        for (var _s = 0; _s < array_length(_slots); _s++) {
            if (!variable_struct_exists(_have, string(_t) + ":" + _slots[_s])) _missing += "t" + string(_t) + " " + _slots[_s] + "; ";
        }
    }
    assert_eq(_missing, "", "every tier has every slot");
    assert_true(_uniques >= 20, "20 uniques");
    var _sets = data_ids("item_sets");
    assert_true(array_length(_sets) >= 8, "8 sets");
    for (var _k = 0; _k < array_length(_sets); _k++) {
        var _row = data_row("item_sets", _sets[_k]);
        for (var _p = 0; _p < array_length(_row.pieces); _p++) assert_true(data_has("items", _row.pieces[_p]), "piece " + _row.pieces[_p]);
    }
    return true;
}

/// @function selftest_gear_scaling()
/// @returns {Bool}
function selftest_gear_scaling() {
    var _next = global.idgen.next_id;
    var _a = item_resolved_weapon(item_create("iron_dagger", 1, { ilvl: 25 }));
    var _b = item_resolved_weapon(item_create("iron_dagger", 1, { ilvl: 29 }));
    assert_near(_b.damage_max / _a.damage_max, power(29 / 25, 1.1), 0.0001, "(29/25)^1.1");
    assert_eq(item_legion_capacity(item_create("rag_vessel", 1, { ilvl: 20, rarity: "rare" })), 5, "(1 + 0.15 x 20) x 1.35");
    assert_eq(item_def("voidglass_pack").bag_slots, 40, "tier 10 bag is capped");
    var _res = item_resolved_stats(item_create("iron_hauberk"));
    assert_true(array_length(_res.effects) >= 2 && _res.effects[0].stat == "armor", "armour and health");
    global.idgen.next_id = _next;
    return true;
}

/// @function selftest_gear_set()
/// @returns {Bool}
function selftest_gear_set() {
    var _k = selftest__inv_begin();
    var _h = _k.hero;
    var _mana = stats_index("mana_max");
    var _row = data_row("item_sets", "gravewalker");
    var _base = stats_val(_h, _mana);
    selftest__inv_put(0, "rag_hood", 1);
    assert_eq(equip_from(inv_backpack(), 0), "", "first piece");
    var _one = stats_val(_h, _mana);
    assert_eq(gear_set_count(_row, global.__inv.S.equip), 1, "one piece counted");
    assert_eq(array_length(gear_collect(global.__inv.S.equip).stats), 0, "no bonus yet");
    var _robe = selftest__inv_put(0, "rag_robe", 1);
    var _own = 0;
    var _fx = item_stat_effects(_robe);
    for (var _i = 0; _i < array_length(_fx); _i++) if (_fx[_i].stat == "mana_max") _own += _fx[_i].value;
    assert_eq(equip_from(inv_backpack(), 0), "", "second piece");
    assert_near(stats_val(_h, _mana) - _one, _own + 15, 0.0001, "robe + 2-piece bonus");
    assert_eq(stats_mod_count_prefix(_h, "equip:"), equip_mod_count(), "modifier count");
    assert_eq(equip_unequip(equip_slot_index("chest")), "", "take the robe off");
    assert_near(stats_val(_h, _mana), _one, 0.0001, "the bonus vanishes exactly");
    assert_eq(equip_unequip(equip_slot_index("head")), "", "take the hood off");
    assert_near(stats_val(_h, _mana), _base, 0.0001, "back to the start");
    selftest__inv_end(_k);
    return true;
}

/// @function selftest_gear_proc()
/// @returns {Bool}
function selftest_gear_proc() {
    var _e = { type: "proc", trigger: "on_hit", chance: 0.2, icd_s: 3, action: "heal", pct: 0.1 };
    var _spaced = gear_dev__simulate(_e, 1000, 4, rng_stream_create("t", 5));
    assert_true(abs(_spaced.hits - 200) <= 3 * sqrt(1000 * 0.2 * 0.8), "hit rate within 3 sigma: " + string(_spaced.hits));
    var _quick = gear_dev__simulate(_e, 1000, 0.25, rng_stream_create("t", 6));
    assert_true(_quick.hits > 1 && _quick.min_gap >= 3 - 0.001, "cooldown respected");
    assert_true(!gear_proc_roll(_e, 0.5, rng_stream_create("t", 7)), "never while cooling down");
    return true;
}

/// @function selftest_gear_visual_coverage()
/// Every drawn slot has a `visual` block whose rig layer exists; NPC equipment names real items.
/// @returns {Bool}
function selftest_gear_visual_coverage() {
    var _layers = anim_rig_layers("humanoid");
    var _drawn = ["main_hand", "off_hand", "head", "chest", "legs", "boots", "gloves", "cloak"];
    var _ids = data_ids("items");
    var _bad = "";
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _d = data_row("items", _ids[_i]);
        if (array_get_index(_drawn, data_get(_d, "slot", "")) < 0) continue;
        var _v = _d[$ "visual"];
        if (!is_struct(_v) || array_get_index(_layers, _v.layer + "_" + _v.style) < 0) _bad += _ids[_i] + " ";
    }
    assert_eq(_bad, "", "items without a drawable visual");
    var _npc = ["guard_t1", "guard_t2", "guard_t3", "guard_t4", "guard_t5", "knight_t3", "inquisitor_t4"];
    for (var _n = 0; _n < array_length(_npc); _n++) {
        var _D = actor_def(_npc[_n]);
        assert_true(_D != undefined && array_length(_D.equipment) > 0, _npc[_n] + " has equipment");
        if (_D == undefined) continue;
        for (var _e = 0; _e < array_length(_D.equipment); _e++) assert_true(data_has("items", _D.equipment[_e]), _npc[_n] + " wears " + _D.equipment[_e]);
    }
    return true;
}

/// @function selftest_gear_visual_layers()
/// Equipping changes the layer ids, unequipping restores the base look, a two-hander empties the off hand.
/// @returns {Bool}
function selftest_gear_visual_layers() {
    var _base = ["body", "outfit_robe", "outfit_robe_trim", "main_hand_bone_staff", "off_hand_grimoire"];
    var _before = util_str_join(_base, ",");
    var _tints = { dye_a: c_white };
    var _bare = gear_visual_compose(_base, _tints, gear_visual_loadout([]));
    assert_eq(util_str_join(_bare.layers, ","), _before, "no gear = base look");
    var _c = gear_visual_compose(_base, _tints, gear_visual_loadout(["leather_jerkin", "linen_hood", "ragged_cloak", "iron_sword"]));
    assert_eq(util_str_join(_c.layers, ","), "body,off_hand_grimoire,main_hand_sword_long,headgear_hood_up,outfit_leather_light,outfit_leather_light_trim,cloak_tattered", "dressed layers");
    assert_true(_c.tints[$ "outfit_leather_light"] != undefined, "gear layers carry their colour");
    assert_eq(util_str_join(_base, ","), _before, "base layers untouched");
    assert_true(_tints[$ "outfit_leather_light"] == undefined, "base tints untouched");
    var _two = gear_visual_compose(_base, _tints, gear_visual_loadout(["bone_staff"]));
    assert_true(array_get_index(_two.layers, "off_hand_grimoire") < 0, "two-hander empties the off hand");
    var _look = anim_look_create("humanoid", _c.layers, _c.tints);
    var _order = [];
    anim_look_order(_look, anim_clip("humanoid", "walk"), anim_dir("humanoid", "down"), 0, _order);
    assert_true(array_get_index(_order, "cloak_tattered") < array_get_index(_order, "body"), "cloak behind the body facing down");
    return true;
}
