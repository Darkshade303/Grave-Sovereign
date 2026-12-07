/// scr_items_selftests (IDE folder Items) — Step 30 selftests: data, merge / split, quality and requirement maths, affix
/// counts, roll determinism, names, save round trip. All rolls use private streams, so `loot` is never touched, and the
/// id generator is put back afterwards.

/// @function selftest_register_items()
function selftest_register_items() {
    selftest_register("items.data", selftest_items_data);
    selftest_register("items.merge_split", selftest_items_merge);
    selftest_register("items.quality_req_value", selftest_items_maths);
    selftest_register("items.affix_counts", selftest_items_affixes);
    selftest_register("items.roll_determinism", selftest_items_determinism);
    selftest_register("items.names", selftest_items_names);
    selftest_register("items.serialize", selftest_items_serialize);
}

/// A seeded private stream for one test.
function selftest__item_stream(_seed) {
    return rng_stream_create("selftest_items", _seed);
}

/// @function selftest_items_data()
/// The three files loaded, the fixed ids exist, every def has text and an icon frame.
/// @returns {Bool}
function selftest_items_data() {
    assert_eq(data_count("rarities"), 6, "six rarities");
    assert_true(data_count("affixes") >= 40, "40 affixes or more");
    assert_true(data_count("items") >= 120, "120 items or more");
    var _fixed = ["bone_staff", "rusty_dagger", "prisoner_rags", "shackle_key", "torch", "bandage", "minor_healing_draught",
        "minor_mana_draught", "leather_scrap", "bone_fragment", "slime_gel", "wolf_pelt", "raw_meat", "linen_cloth", "iron_ingot"];
    for (var _i = 0; _i < array_length(_fixed); _i++) assert_true(data_has("items", _fixed[_i]), "fixed id " + _fixed[_i]);
    var _ids = data_ids("items");
    var _bad = "";
    for (var _k = 0; _k < array_length(_ids); _k++) {
        var _d = data_row("items", _ids[_k]);
        if (!data_text_has("item." + _ids[_k] + ".name") || !asset_frame_exists("icons/item/" + _d.icon)) _bad += _ids[_k] + " ";
    }
    assert_eq(_bad, "", "every item has a name and an icon");
    assert_eq(item_resolve_id("slime_goo"), "slime_gel", "alias");
    return true;
}

/// @function selftest_items_merge()
/// @returns {Bool}
function selftest_items_merge() {
    var _next = global.idgen.next_id;
    var _a = item_create("bandage", 15), _b = item_create("bandage", 12);
    assert_eq(item_stack_max(_a), 20, "bandages stack to 20");
    assert_true(item_can_merge(_a, _b), "plain stacks merge");
    assert_eq(item_merge(_a, _b), 7, "remainder");
    assert_eq(_a.count, 20, "target full");
    assert_eq(_b.count, 7, "source keeps the rest");
    assert_eq(item_create("bandage", 99).count, 20, "create clamps to stack_max");
    assert_true(item_split(_a, 0) == undefined && item_split(_a, 20) == undefined && item_split(_a, 2.5) == undefined, "bad split counts");
    var _c = item_split(_a, 5);
    assert_eq(_c.count, 5, "split part");
    assert_eq(_a.count, 15, "split rest");
    var _fine = item_create("bandage", 3, { quality: "fine" });
    assert_true(!item_can_merge(_a, _fine), "different qualities never merge");
    assert_true(item_can_merge(_fine, item_create("bandage", 1, { quality: "fine" })), "equal qualities merge");
    assert_true(!item_can_merge(_a, item_create("stale_bread", 1)), "different defs never merge");
    var _g = item_create("rusty_dagger"), _h = item_create("rusty_dagger");
    assert_true(_g.uid > 0 && _h.uid > _g.uid, "gear gets its own uid");
    assert_true(!item_can_merge(_g, _h), "gear never merges");
    global.idgen.next_id = _next;
    return true;
}

/// @function selftest_items_maths()
/// @returns {Bool}
function selftest_items_maths() {
    var _next = global.idgen.next_id;
    assert_near(item_quality_mult("poor", "stat"), 0.85, 0.0001, "poor stats");
    assert_near(item_quality_mult("masterwork", "stat"), 1.35, 0.0001, "masterwork stats");
    assert_near(item_quality_mult("masterwork", "value"), 2.2, 0.0001, "masterwork value");
    var _s = item_create("iron_ingot", 3);
    assert_eq(item_unit_value(_s), 12, "common normal value");
    assert_eq(item_value(_s), 36, "stack value");
    _s.rarity = "rare"; _s.quality = "superior";
    assert_eq(item_unit_value(_s), 58, "12 x 3 x 1.6");
    assert_eq(item_required_level(item_create("rusty_dagger")), 1, "level 1 item");
    assert_eq(item_required_level(item_create("rusty_dagger", 1, { ilvl: 30 })), 25, "ilvl - 5");
    assert_eq(item_required_level(item_create("rusty_dagger", 1, { ilvl: 500 })), 95, "ilvl clamped to 100");
    var _d = item_create("rusty_dagger");
    assert_eq(item_dur_set(_d, -5), 0, "durability floor");
    assert_true(item_is_broken(_d), "0 = broken");
    assert_eq(item_dur_set(_d, 100000), item_def("rusty_dagger").dur_max, "durability ceiling");
    var _helm = item_create("iron_helm", 1, { quality: "masterwork" });
    var _fx = item_stat_effects(_helm);
    assert_eq(_fx[0].stat, "armor", "armour first");
    assert_near(_fx[0].value, item_round_min("armor", item_def("iron_helm").armor.armor * 1.35), 0.0001, "base x 1.35");
    global.idgen.next_id = _next;
    return true;
}

/// @function selftest_items_affixes()
/// Count per rarity, prefix / suffix alternation, no group twice, non-gear never rolls, value formula.
/// @returns {Bool}
function selftest_items_affixes() {
    var _next = global.idgen.next_id;
    var _r = selftest__item_stream(11);
    var _rar = ["common", "uncommon", "rare", "epic", "legendary", "relic"];
    for (var _i = 0; _i < 6; _i++) {
        for (var _k = 0; _k < 10; _k++) {
            var _s = item_create("iron_sword", 1, { ilvl: 40, rarity: _rar[_i], stream: _r });
            assert_eq(array_length(_s.affixes), _i, "affix count of " + _rar[_i]);
            var _groups = {}, _pre = 0;
            for (var _a = 0; _a < array_length(_s.affixes); _a++) {
                var _row = data_row("affixes", _s.affixes[_a][$ "id"]);
                assert_true(!variable_struct_exists(_groups, _row.group), "one affix per group");
                _groups[$ _row.group] = true;
                if (_row.kind == "prefix") _pre += 1;
            }
            assert_true(abs(_pre * 2 - _i) <= 1, "prefixes and suffixes alternate");
        }
    }
    assert_eq(array_length(item_create("bandage", 1, { rarity: "relic", stream: _r }).affixes), 0, "non-gear never rolls");
    var _e = { stat: "hp_max", op: "add", part: 1, sign: 1 };
    assert_eq(item_affix_value(_e, 0.5, 11, 30), 30, "30 points at 1 per hp");
    global.idgen.next_id = _next;
    return true;
}

/// Names + rolls of a batch from one seed, as one string.
function selftest__item_batch(_seed, _n) {
    var _r = selftest__item_stream(_seed);
    var _out = "";
    for (var _i = 0; _i < _n; _i++) {
        var _s = item_create("rusty_dagger", 1, { ilvl: 12, rarity: "rare", quality: "roll", stream: _r });
        _out += item_name(_s) + " " + _s.quality + " " + json_stringify(_s.affixes) + ";";
    }
    return _out;
}

/// @function selftest_items_determinism()
/// @returns {Bool}
function selftest_items_determinism() {
    var _next = global.idgen.next_id;
    var _loot = json_stringify(rng_state_get(global.rng.loot));
    var _a = selftest__item_batch(7, 5);
    assert_eq(selftest__item_batch(7, 5), _a, "same seed, same items");
    assert_true(selftest__item_batch(8, 5) != _a, "another seed differs");
    assert_eq(json_stringify(rng_state_get(global.rng.loot)), _loot, "private streams leave `loot` alone");
    global.idgen.next_id = _next;
    return true;
}

/// @function selftest_items_names()
/// Fixed affix lists give fixed names (pattern, space collapsing, first prefix / suffix only).
/// @returns {Bool}
function selftest_items_names() {
    var _cases = [
        ["bone_staff", [], "Bone Staff"],
        ["iron_dagger", ["vicious", "of_embers"], "Vicious Iron Dagger of Embers"],
        ["rusty_dagger", ["keen"], "Keen Rusty Dagger"],
        ["rusty_dagger", ["of_might"], "Rusty Dagger of Might"],
        ["leather_cap", ["of_the_bear", "sturdy"], "Sturdy Leather Cap of the Bear"],
        ["iron_sword", ["blazing", "keen", "of_haste"], "Blazing Iron Sword of Haste"],
        ["iron_sword", ["of_thaw", "of_will"], "Iron Sword of Thaw"],
        ["soul_shard", ["commanding", "of_the_host"], "Commanding Soul Shard of the Host"],
        ["cloth_pouch", ["hale"], "Hale Cloth Pouch"],
    ];
    for (var _i = 0; _i < array_length(_cases); _i++) {
        var _s = new ItemStack(_cases[_i][0], 1);
        var _list = _cases[_i][1];
        for (var _a = 0; _a < array_length(_list); _a++) array_push(_s.affixes, { id: _list[_a], rolls: [1] });
        assert_eq(item_name(_s), _cases[_i][2], "name case " + string(_i));
    }
    assert_eq(item_name(new ItemStack("no_such_item", 1)), "[no_such_item]", "unknown item name");
    return true;
}

/// @function selftest_items_serialize()
/// Round trip, alias remap, clamps, dropped unknown affix, unknown id kept untouched.
/// @returns {Bool}
function selftest_items_serialize() {
    var _next = global.idgen.next_id;
    var _s = item_create("iron_sword", 1, { ilvl: 22, rarity: "epic", quality: "fine", stream: selftest__item_stream(3) });
    _s.meta.locked = true;
    item_dur_set(_s, 12);
    var _t = item_deserialize(json_parse(json_stringify(item_serialize(_s))));
    assert_eq(json_stringify(_t.affixes), json_stringify(_s.affixes), "affixes");
    assert_eq(item_name(_t), item_name(_s), "name");
    assert_true(_t.uid == _s.uid && _t.dur == 12 && _t.ilvl == 22 && _t.quality == "fine" && _t.rarity == "epic" && _t.meta.locked, "fields");
    var _al = item_deserialize({ v: 1, d: "old_bone", n: 500, l: 900 });
    assert_eq(_al.def_id, "bone_fragment", "alias remapped");
    assert_true(_al.count == 99 && _al.ilvl == 100, "count and ilvl clamped");
    var _bad = item_deserialize({ v: 1, d: "iron_sword", a: [{ i: "no_such_affix", r: [1] }, { i: "keen", r: [0.02] }] });
    assert_eq(array_length(_bad.affixes), 1, "unknown affix dropped");
    var _raw = { v: 1, d: "removed_item", n: 7, extra: "kept" };
    var _m = item_deserialize(_raw);
    assert_true(_m.missing != undefined && _m.count == 7, "missing item kept");
    var _again = item_serialize(_m);
    assert_true(_again.d == "removed_item" && _again.n == 7 && _again.extra == "kept", "raw data survives a save");
    assert_true(item_deserialize("junk") == undefined, "not a record");
    global.idgen.next_id = _next;
    return true;
}
