/// scr_inv_selftests (IDE folder Items) — Step 31 selftests. Each test runs on a private inventory state with
/// a transient dummy hero; the real state, ground prompts and id generator are put back afterwards.

/// @function selftest_register_inv()
function selftest_register_inv() {
    selftest_register("inv.stacking", selftest_inv_stacking);
    selftest_register("inv.sort", selftest_inv_sort);
    selftest_register("inv.capacity", selftest_inv_capacity);
    selftest_register("inv.overflow_ground", selftest_inv_overflow);
    selftest_register("inv.equip_stats", selftest_inv_equip_stats);
    selftest_register("inv.requirements", selftest_inv_requirements);
    selftest_register("inv.two_hand_rings", selftest_inv_two_hand);
    selftest_register("inv.use", selftest_inv_use);
    selftest_register("inv.save_roundtrip", selftest_inv_save);
    selftest_register("inv.hotbar_item", selftest_inv_hotbar);
    selftest_register("inv.screen", selftest_inv_screen);
    selftest_register("inv.starter_gear", selftest_inv_starter);
}

/// Swaps in a fresh state and a dummy hero (so a `selftest` run mid-game never touches the real hero or items).
function selftest__inv_begin() {
    var _k = { S: global.__inv.S, next: global.idgen.next_id, hero: selftest__stats_actor(), loot: global.__loot.S };
    global.__loot.S = loot__state_new();
    global.__inv.S = inv__state_new();
    global.__inv.test_hero = _k.hero;
    return _k;
}

function selftest__inv_end(_k) {
    global.__inv.test_hero = undefined;
    global.__inv.S = _k.S;
    loot_clear();
    global.__loot.S = _k.loot;
    global.__inv.dirty = true;
    global.__inv.ver += 1;
    global.idgen.next_id = _k.next;
    selftest__stats_cleanup();
}

/// Puts a new item into a given backpack slot.
function selftest__inv_put(_i, _def, _n = 1, _opts = {}) {
    var _s = item_create(_def, _n, _opts);
    inv_backpack().slots[_i] = _s;
    return _s;
}

function selftest_inv_stacking() {
    var _k = selftest__inv_begin();
    var _bag = inv_backpack();
    assert_eq(_bag.capacity, 20, "20 slots without a bag");
    var _max = item_def("slime_gel").stack_max;
    var _left = 150;
    while (_left > 0) {
        var _s = item_create("slime_gel", min(_left, _max));
        _left -= _s.count;
        assert_eq(inv_add(_bag, _s), 0, "fits");
    }
    assert_eq(inv_count_def(_bag, "slime_gel"), 150, "all units stored");
    assert_eq(_bag.slots[0].count, _max, "first stack full");
    assert_eq(_bag.slots[1].count, 150 - _max, "the rest spills over");
    assert_eq(inv_split(_bag, 0, 10), "", "split");
    assert_eq(_bag.slots[2].count, 10, "split part in the first free slot");
    inv_auto_stack(_bag);
    assert_eq(inv_used(_bag), 2, "auto-stack merges again");
    assert_eq(inv_move(_bag, 0, _bag, 5), "", "move");
    assert_true(_bag.slots[0] == undefined && _bag.slots[5] != undefined, "moved");
    var _st = new Container("stash:test", "stash", 1);
    assert_eq(inv_quick_move(_bag, 5, _st), "", "quick move");
    assert_eq(inv_quick_move(_bag, 1, _st), "full", "a full stash refuses");
    assert_eq(inv_remove_def(_bag, "slime_gel", 5), 5, "remove by def");
    assert_eq(array_length(inv_check()), 0, "invcheck");
    selftest__inv_end(_k);
    return true;
}

function selftest_inv_sort() {
    var _k = selftest__inv_begin();
    var _bag = inv_backpack();
    selftest__inv_put(0, "slime_gel", 3);
    selftest__inv_put(1, "rusty_dagger");
    selftest__inv_put(2, "bandage", 2);
    selftest__inv_put(3, "bone_staff", 1, { rarity: "rare" });
    selftest__inv_put(4, "bone_fragment", 1);
    inv_flag_toggle(_bag, 4, "fav");
    selftest__inv_put(5, "linen_cloth", 1);
    inv_flag_toggle(_bag, 5, "lock");
    inv_sort(_bag);
    assert_eq(_bag.slots[0].def_id, "bone_fragment", "favourites first");
    assert_eq(_bag.slots[1].def_id, "bone_staff", "weapons next, rarer first");
    assert_eq(_bag.slots[2].def_id, "rusty_dagger", "then the common weapon");
    assert_eq(_bag.slots[3].def_id, "bandage", "consumables before materials");
    assert_eq(_bag.slots[4].def_id, "slime_gel", "material");
    assert_eq(_bag.slots[5].def_id, "linen_cloth", "a locked stack keeps its slot");
    assert_eq(inv_drop(_bag, 5), "locked", "a locked stack cannot be dropped");
    selftest__inv_end(_k);
    return true;
}

function selftest_inv_capacity() {
    var _k = selftest__inv_begin();
    var _bag = inv_backpack();
    assert_eq(equip_dev_bag(60), "", "grow to 60");
    assert_eq(inv_backpack().capacity, 60, "60 slots");
    assert_eq(equip_dev_bag(999), "", "clamped");
    assert_eq(inv_backpack().capacity, 60, "max 60");
    equip_dev_bag(40);
    var _it = selftest__inv_put(34, "bandage", 1);
    assert_eq(equip_dev_bag(20), "compacted", "shrink compacts");
    assert_true(_bag.slots[0] == _it && _bag.capacity == 20, "item moved to the first free slot");
    equip_dev_bag(40);
    for (var _i = 0; _i < 20; _i++) _bag.slots[_i] = item_create("bandage", 20);
    var _hi = selftest__inv_put(34, "slime_gel", 1);
    assert_eq(equip_dev_bag(20), "bag_items", "shrink refused");
    assert_true(_bag.capacity == 40 && _bag.slots[34] == _hi, "nothing moved or vanished");
    assert_eq(equip_unequip(EQUIP_BAG), "bag_items", "taking the bag off is refused too");
    selftest__inv_end(_k);
    return true;
}

function selftest_inv_overflow() {
    var _k = selftest__inv_begin();
    var _bag = inv_backpack();
    for (var _i = 0; _i < 20; _i++) _bag.slots[_i] = item_create("rusty_dagger");
    var _s = item_create("bandage", 1);
    assert_eq(inv_give(_s), 1, "one unit parked");
    assert_eq(inv_ground_count(), 1, "on the ground");
    assert_eq(loot_world_items()[0].stack.def_id, "bandage", "the bandage");
    assert_eq(array_length(inv_check()), 0, "invcheck");
    selftest__inv_end(_k);
    return true;
}

function selftest_inv_equip_stats() {
    var _k = selftest__inv_begin();
    var _h = _k.hero;
    var _n = stats_count();
    var _before = array_create(_n, 0);
    for (var _i = 0; _i < _n; _i++) _before[_i] = stats_val(_h, _i);
    var _staff = selftest__inv_put(0, "bone_staff", 1, { rarity: "rare" });
    var _pre = equip_preview(_staff);
    for (var _p = 0; _p < _n; _p++) assert_near(stats_val(_h, _p), _before[_p], 0.0001, "a preview changes nothing");
    assert_eq(equip_from(inv_backpack(), 0), "", "equip");
    assert_eq(stats_mod_count_prefix(_h, "equip:"), equip_mod_count(), "one modifier per stat and op");
    for (var _q = 0; _q < array_length(_pre); _q++) assert_near(stats_val(_h, _pre[_q].ix) - _before[_pre[_q].ix], _pre[_q].delta, 0.0001, "preview = real change");
    item_dur_set(_staff, 0);
    equip_recompute();
    assert_eq(stats_mod_count_prefix(_h, "equip:"), 0, "broken gear gives nothing");
    item_dur_set(_staff, item_def("bone_staff").dur_max);
    equip_recompute();
    assert_eq(equip_unequip(EQUIP_MAIN), "", "unequip");
    for (var _j = 0; _j < _n; _j++) assert_near(stats_val(_h, _j), _before[_j], 0.0001, "stats revert exactly");
    selftest__inv_end(_k);
    return true;
}

function selftest_inv_requirements() {
    var _k = selftest__inv_begin();
    var _s = selftest__inv_put(0, "rusty_dagger", 1, { rarity: "rare", ilvl: 40 });
    assert_eq(equip_from(inv_backpack(), 0), "req", "refused");
    var _r = equip_requirement(_s);
    assert_eq(_r.key, "level", "names the level");
    assert_eq(_r.need, 35, "ilvl 40 needs level 35");
    assert_true(inv_get(inv_backpack(), 0) == _s && equip_get(EQUIP_MAIN) == undefined, "nothing moved");
    selftest__inv_end(_k);
    return true;
}

/// First item id of a slot, optionally by hand count (0 = any), that has no level requirement problem at level 1.
function selftest__inv_find(_slot, _hands = 0) {
    var _ids = data_ids("items");
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _d = data_row("items", _ids[_i]);
        if (data_get(_d, "slot", "") != _slot) continue;
        var _w = _d[$ "weapon"];
        if (_hands > 0 && (!is_struct(_w) || _w.hands != _hands)) continue;
        if (data_get(data_get(_d, "req", {}), "level", 1) > 1 || _d.ilvl > 6 || variable_struct_names_count(data_get(_d, "req", {})) > 0) continue;
        return _ids[_i];
    }
    throw "no level 1 item for slot " + _slot;
}

function selftest_inv_two_hand() {
    var _k = selftest__inv_begin();
    var _bag = inv_backpack();
    var _one = selftest__inv_find("main_hand", 1), _two = selftest__inv_find("main_hand", 2), _off = selftest__inv_find("off_hand");
    selftest__inv_put(0, _one);
    selftest__inv_put(1, _off);
    assert_eq(equip_from(_bag, 0), "", "one-hander");
    assert_eq(equip_from(_bag, 1), "", "off-hand");
    selftest__inv_put(2, _two);
    assert_eq(equip_from(_bag, 2), "", "two-hander");
    assert_true(equip_get(EQUIP_OFF) == undefined, "off-hand left the hand");
    assert_true(inv_find_def(_bag, _off) >= 0 && inv_find_def(_bag, _one) >= 0, "both are back in the backpack");
    assert_eq(equip_from(_bag, inv_find_def(_bag, _off)), "two_handed", "off-hand refused beside a two-hander");
    var _ring = selftest__inv_find("ring");
    for (var _i = 0; _i < _bag.capacity; _i++) _bag.slots[_i] = undefined;
    for (var _r = 0; _r < 3; _r++) selftest__inv_put(_r, _ring);
    var _first = _bag.slots[0], _third = _bag.slots[2];
    equip_from(_bag, 0);
    equip_from(_bag, 1);
    assert_true(equip_get(EQUIP_RING1) == _first && equip_get(EQUIP_RING2) != undefined, "rings fill both slots");
    equip_from(_bag, 2);
    assert_true(equip_get(EQUIP_RING1) == _third, "a third ring replaces ring 1");
    assert_eq(array_length(inv_check()), 0, "invcheck");
    selftest__inv_end(_k);
    return true;
}

function selftest_inv_use() {
    var _k = selftest__inv_begin();
    var _h = _k.hero;
    var _bag = inv_backpack();
    selftest__inv_put(0, "minor_healing_draught", 3);
    stats_heal_full(_h);
    assert_eq(inv_use(_bag, 0), "no_effect", "no use at full health");
    assert_eq(_bag.slots[0].count, 3, "nothing consumed");
    stats_damage(_h, actor_get_hp_max(_h) - 1);
    assert_eq(inv_use(_bag, 0), "", "used");
    assert_eq(_bag.slots[0].count, 2, "one consumed");
    assert_true(actor_get_hp(_h) > 1, "health restored");
    stats_damage(_h, actor_get_hp(_h) - 1);
    assert_eq(inv_use(_bag, 0), "cooldown", "second use is refused");
    assert_eq(_bag.slots[0].count, 2, "still two");
    selftest__inv_end(_k);
    return true;
}

function selftest_inv_save() {
    var _k = selftest__inv_begin();
    equip_dev_bag(30);
    selftest__inv_put(25, "bandage", 7);
    inv_flag_toggle(inv_backpack(), 25, "lock");
    global.__inv.S.equip[EQUIP_MAIN] = item_create("bone_staff", 1, { rarity: "rare" });
    var _st = inv_stash("selftest");
    _st.slots[3] = item_create("slime_gel", 9);
    inv_ground_add(item_create("linen_cloth", 2));
    var _a = json_stringify(inv__save());
    inv__load(json_parse(_a), {});
    inv__fixup();                       // as a real load does: ground prompts, equipment modifiers
    assert_eq(stats_mod_count_prefix(_k.hero, "equip:"), equip_mod_count(), "gear stats re-applied");
    assert_eq(inv_backpack().capacity, 30, "capacity rebuilt from the bag");
    assert_eq(inv_backpack().slots[25].count, 7, "slot kept");
    assert_true(inv_is_locked(inv_backpack().slots[25]), "lock flag kept");
    assert_eq(inv_stash("selftest").slots[3].count, 9, "stash kept");
    assert_eq(inv_ground_count(), 1, "ground drop kept");
    assert_eq(equip_get(EQUIP_MAIN).def_id, "bone_staff", "equipment kept");
    assert_eq(array_length(inv_check()), 0, "invcheck after load");
    inv__load(undefined, {});
    assert_eq(inv_used(inv_backpack()), 0, "new game is empty");
    selftest__inv_end(_k);
    return true;
}

function selftest_inv_hotbar() {
    var _bar = global.__spell.book.bar;
    var _old = _bar[4];
    assert_eq(spell_bar_item("item:bandage"), "bandage", "parse");
    assert_eq(spell_bar_item("bone_shard"), "", "a spell is not an item");
    assert_true(spell_hotbar_set(4, "item:minor_healing_draught"), "consumable accepted");
    assert_eq(spell_hotbar_get(4), "item:minor_healing_draught", "stored by def id");
    assert_true(!spell_hotbar_set(4, "item:slime_gel"), "a material is refused");
    _bar[4] = _old;
    return true;
}

/// Opens the screen without drawing: builds, every shown slot is reachable, refreshes make no new widgets.
function selftest_inv_screen() {
    var _k = selftest__inv_begin();
    selftest__inv_put(0, "bandage", 3);
    selftest__inv_put(1, "rusty_dagger");
    var _S = ui_inv_screen(inv_stash("selftest"));
    ui_push(_S);
    ui_flush();
    var _M = _S.data;
    assert_eq(array_length(_M.bag_w), data_bal("inventory.max_slots", 60), "one widget per possible slot");
    assert_true(_M.bag_w[19].shown && !_M.bag_w[20].shown, "20 shown");
    var _made = global.__ui.widgets_made;
    for (var _i = 0; _i < 20; _i++) ui_inv__update(_S, DT);
    ui_inv__set_tab(_S, 1);
    ui_inv__refresh(_S);
    assert_true(_M.bag_w[0].shown && !_M.bag_w[1].shown, "gear tab shows the dagger only");
    assert_eq(_M.bag_w[0].data.ix, 1, "mapped to its real slot");
    ui_inv__set_tab(_S, 0);
    ui_inv__refresh(_S);
    assert_eq(global.__ui.widgets_made, _made, "no widgets made after the build");
    ui_focus_set(_M.bag_w[0], false);
    ui_focus_move(_S, UiDir.RIGHT);
    assert_true(ui_focus_get(_S) == _M.bag_w[1], "keyboard focus moves along the grid");
    ui_pop(_S);
    ui_flush();
    selftest__inv_end(_k);
    return true;
}

/// @function selftest_inv_starter()
/// @returns {Bool}
function selftest_inv_starter() {
    var _k = selftest__inv_begin();
    inv__on_new_game(undefined);
    var _chest = equip_get(equip_slot_index("chest"));
    assert_true(_chest != undefined && _chest.def_id == "novice_robe", "robe worn");
    assert_true(equip_get(equip_slot_index("legs")) != undefined && equip_get(equip_slot_index("boots")) != undefined, "trousers and shoes");
    assert_true(equip_get(EQUIP_MAIN) == undefined, "no weapon");
    var _base = ["body", "outfit_robe", "outfit_robe_trim", "main_hand_bone_staff", "off_hand_grimoire"];
    var _look = gear_visual_compose(gear_visual_bare_hands(_base), {}, global.__inv.S.equip);
    assert_true(array_get_index(_look.layers, "main_hand_bone_staff") < 0, "empty hands");
    assert_true(array_get_index(_look.layers, "outfit_robe") >= 0, "the chosen robe stays");
    assert_eq(array_length(_base), 5, "base untouched");
    selftest__inv_end(_k);
    return true;
}
