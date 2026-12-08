// scr_npc_dev (IDE folder Debug) — Step 44 console (npc spawn / info / list / fill / hash) and `selftest npc`.

/// @function npc_dev_init()
function npc_dev_init() {
    con_register("npc spawn", "npc spawn <class> [town]: add one person (default: the town you are in)", npc_dev__cmd_spawn,
        [{ name: "class", type: "string" }, { name: "town", type: "string", optional: true, def: "" }]);
    con_register("npc info", "npc info [id]: describe a person (default: the nearest one)", npc_dev__cmd_info,
        [{ name: "id", type: "int", optional: true, def: 0 }]);
    con_register("npc list", "npc list [town]: counts per town, or one town by class / job / tier", npc_dev__cmd_list,
        [{ name: "town", type: "string", optional: true, def: "" }]);
    con_register("npc fill", "npc fill <town>: top a town up to its population target", npc_dev__cmd_fill,
        [{ name: "town", type: "string" }]);
    con_register("npc hash", "npc hash: fingerprint of every person", npc_dev__cmd_hash);
}

function npc_dev__here() {
    var _h = actor_player();
    if (_h == undefined) return "";
    var _T = town_at(floor(_h.pos_x / TILE), floor(_h.pos_y / TILE));
    return (_T == undefined) ? "" : _T.id;
}

function npc_dev__ensure() {
    if (!global.__npc.generated) npc_generate_all(save_session().world_seed);
}

function npc_dev__cmd_spawn(_args) {
    npc_dev__ensure();
    var _town = (_args.town != "") ? _args.town : npc_dev__here();
    if (_town == "") { con_error("you are not in a town: npc spawn <class> <town>"); return; }
    var _res = npc_spawn(string_lower(_args[$ "class"]), _town);
    if (is_string(_res)) con_error(_res);
    else con_ok("#" + string(_res.npc_id) + " " + _res.name + " joins " + _town + " (" + string(npc_population(_town)) + " people)");
}

function npc_dev__cmd_info(_args) {
    npc_dev__ensure();
    var _n = (_args.id > 0) ? npc_get(_args.id) : undefined;
    if (_args.id <= 0) {
        var _h = actor_player();
        var _list = npc_town_list(npc_dev__here());
        var _bd = infinity;
        for (var _i = 0; _i < array_length(_list) && _h != undefined; _i++) {
            var _a = actor_get(_list[_i].npc_id);
            if (_a == undefined) continue;
            var _d = sqr(_a.pos_x - _h.pos_x) + sqr(_a.pos_y - _h.pos_y);
            if (_d < _bd) { _bd = _d; _n = _list[_i]; }
        }
    }
    if (_n == undefined) { con_error("nobody found (npc info <id>)"); return; }
    var _L = npc_describe(_n);
    for (var _j = 0; _j < array_length(_L); _j++) con_print(_L[_j]);
    con_print(npc_bio(_n));
}

function npc_dev__cmd_list(_args) {
    npc_dev__ensure();
    if (_args.town == "") {
        var _ids = town_ids();
        var _total = 0;
        for (var _i = 0; _i < array_length(_ids); _i++) {
            var _p = npc_population(_ids[_i]);
            _total += _p;
            con_print(_ids[_i] + ": " + string(_p));
        }
        con_ok("total " + string(_total) + " people in " + string(array_length(_ids)) + " towns, " + string(npc_present_count()) + " visible");
        return;
    }
    var _T = town_get(_args.town);
    if (_T == undefined) { con_error("no town '" + _args.town + "' (type: towns)"); return; }
    var _L = npc_town_list(_args.town);
    var _cls = {}, _job = {}, _tier = [0, 0, 0];
    for (var _k = 0; _k < array_length(_L); _k++) {
        var _n = _L[_k];
        if (_n.dead) continue;
        _cls[$ _n.cls] = (_cls[$ _n.cls] ?? 0) + 1;
        _job[$ _n.job] = (_job[$ _n.job] ?? 0) + 1;
        _tier[_n.tier] += 1;
    }
    con_print("classes: " + npc_dev__counts(_cls));
    con_print("jobs: " + npc_dev__counts(_job));
    con_print("commoners " + string(_tier[0]) + ", notables " + string(_tier[1]) + ", essential " + string(_tier[2]));
    con_ok(_args.town + ": " + string(npc_population(_args.town)) + " people, target " + string(npc_pop_target(_T)));
}

function npc_dev__counts(_s) {
    var _k = variable_struct_get_names(_s);
    array_sort(_k, true);
    var _out = "";
    for (var _i = 0; _i < array_length(_k); _i++) _out += _k[_i] + " " + string(_s[$ _k[_i]]) + "  ";
    return _out;
}

function npc_dev__cmd_fill(_args) {
    npc_dev__ensure();
    if (town_get(_args.town) == undefined) { con_error("no town '" + _args.town + "'"); return; }
    var _n = npc_fill_town(_args.town);
    con_ok("added " + string(_n) + ", " + _args.town + " now holds " + string(npc_population(_args.town)));
}

function npc_dev__cmd_hash(_args) {
    npc_dev__ensure();
    con_ok("npc hash " + npc_hash());
}

// =====================================================================================
// Selftests (on throwaway records: the game's people are not touched)
// =====================================================================================

/// @function selftest_register_npc()
function selftest_register_npc() {
    selftest_register("npc.data", npc_test__data);
    selftest_register("npc.population", npc_test__population);
    selftest_register("npc.names_traits", npc_test__names_traits);
    selftest_register("npc.cap_250", npc_test__cap);
    selftest_register("npc.classes", npc_test__classes);
    selftest_register("npc.determinism", npc_test__determinism);
    selftest_register("npc.looks", npc_test__looks);
    selftest_register("npc.doorways", npc_test__doorways);
    selftest_register("npc.save_roundtrip", npc_test__save);
    selftest_register("npc.no_town", npc_test__no_town);
}

function npc_test__build(_town, _seed, _target = -1) {
    var _T = town_get(_town);
    return npc_build_town(_T, town_slots(_town), _seed, [], (_target < 0) ? npc_pop_target(_T) : _target);
}

function npc_test__data() {
    var _G = global.__npc;
    assert_true(array_length(_G.classes) == 10, "10 classes");
    assert_true(array_length(_G.traits) == 24, "24 traits");
    assert_true(array_length(_G.guard_mix) == 5, "guard mix for 5 tiers");
    return true;
}

function npc_test__population() {
    var _ids = town_ids();
    var _total = 0;
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _T = town_get(_ids[_i]);
        var _L = npc_test__build(_ids[_i], 111);
        assert_true(array_length(_L) == npc_pop_target(_T), _ids[_i] + " population " + string(array_length(_L)) + " of " + string(npc_pop_target(_T)));
        _total += array_length(_L);
    }
    assert_true(_total >= 1450 && _total <= 1570, "world total " + string(_total));
    return true;
}

function npc_test__names_traits() {
    var _L = npc_test__build("solenne", 5);
    var _seen = {};
    for (var _i = 0; _i < array_length(_L); _i++) {
        var _n = _L[_i];
        assert_true(_seen[$ _n.name] != true, "duplicate name " + _n.name);
        _seen[$ _n.name] = true;
        assert_true(_n.age >= 18 && _n.age <= 75, "adult");
        assert_true(array_length(_n.traits) == 3, "three traits");
        for (var _a = 0; _a < 3; _a++) {
            var _c = global.__npc.trait_by[$ _n.traits[_a]].conflicts;
            for (var _b = 0; _b < 3; _b++) assert_true(_a == _b || (_n.traits[_a] != _n.traits[_b] && !array_contains(_c, _n.traits[_b])), "trait clash");
        }
    }
    return true;
}

function npc_test__cap() {
    var _L = npc_test__build("solenne", 9, 400);
    assert_true(array_length(_L) == 250, "cap " + string(array_length(_L)));
    var _seen = {};
    for (var _i = 0; _i < array_length(_L); _i++) {
        assert_true(_seen[$ _L[_i].name] != true, "unique at 250");
        _seen[$ _L[_i].name] = true;
    }
    return true;
}

function npc_test__classes() {
    var _G = global.__npc;
    var _all = {};
    var _ids = town_ids();
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _T = town_get(_ids[_i]);
        var _L = npc_test__build(_ids[_i], 222);
        var _cls = {};
        var _guards = 0;
        for (var _j = 0; _j < array_length(_L); _j++) {
            _all[$ _L[_j].cls] = true;
            if (_G.job_by[$ _L[_j].job].guard) _guards += 1;
            else _cls[$ _L[_j].cls] = (_cls[$ _L[_j].cls] ?? 0) + 1;
        }
        var _mix = _G.guard_mix[_T.tier - 1];
        var _want = data_get(_mix, "guard", 0) + data_get(_mix, "captain", 0) + data_get(_mix, "paladin", 0) + data_get(_mix, "battle_mage", 0);
        assert_true(_guards == _want, _ids[_i] + " guards " + string(_guards) + " of " + string(_want));
        var _k = variable_struct_get_names(_cls);
        for (var _c = 0; _c < array_length(_k) && _T.tier >= 2; _c++) {
            assert_true(_cls[$ _k[_c]] <= ceil(0.45 * (array_length(_L) - _guards)), _ids[_i] + " too many " + _k[_c]);
        }
    }
    assert_true(variable_struct_names_count(_all) == 10, "all classes appear");
    return true;
}

function npc_test__determinism() {
    var _a = npc_test__build("halvern", 111);
    var _b = npc_test__build("halvern", 111);
    var _c = npc_test__build("halvern", 222);
    assert_true(npc_hash_records(_a) == npc_hash_records(_b), "same seed, same people");
    var _same = 0, _gen = 0;
    for (var _i = 0; _i < min(array_length(_a), array_length(_c)); _i++) {
        if (_a[_i].def_id != "") continue;
        _gen += 1;
        if (_a[_i].name == _c[_i].name) _same += 1;
    }
    assert_true(_same <= _gen * 0.1, "another seed, other names");
    return true;
}

function npc_test__looks() {
    var _known = anim_rig_layers("humanoid");
    var _G = global.__npc;
    var _L = npc_test__build("city_saltcoast_1", 3);
    assert_true(array_length(_L) > 0, "people to dress");
    var _cultures = ["imperial", "peasant", "frontier", "outlaw"];
    // every class at every tier and culture, on the built people so jobs, bodies and sexes vary
    for (var _c = 0; _c < array_length(_G.classes); _c++) {
        var _seen = {};
        var _count = 0;
        for (var _t = 1; _t <= 5; _t++) {
            for (var _u = 0; _u < array_length(_cultures); _u++) {
                for (var _i = 0; _i < 12; _i++) {
                    var _n = util_deep_copy(_L[(_i * 7 + _u) mod array_length(_L)]);
                    _n.cls = _G.classes[_c].id;
                    var _look = npc_look_for(_n, _t, _cultures[_u]);
                    assert_true(array_length(_look.layers) <= ACTOR_MAX_LOOK, "look too long");
                    for (var _j = 0; _j < array_length(_look.layers); _j++) assert_true(array_get_index(_known, _look.layers[_j]) >= 0, "layer " + _look.layers[_j]);
                    var _key = util_str_join(_look.layers, ",") + string(_look.tints.dye_a);
                    if (_seen[$ _key] != true) { _seen[$ _key] = true; _count += 1; }
                }
            }
        }
        assert_true(_count >= 12, "12 looks for " + _G.classes[_c].id);
    }
    return true;
}

function npc_test__doorways() {
    var _L = npc_test__build("halvern", 5);
    for (var _i = 0; _i < array_length(_L); _i++) {
        var _s = npc_stand_tile(_L[_i]);
        if (_s == undefined) continue;
        var _plots = town_get("halvern").plots;
        for (var _p = 0; _p < array_length(_plots); _p++) {
            var _door = _plots[_p].def.door;
            if (_L[_i].home == _p && _L[_i].work < 0 && is_array(_door)) assert_true(abs(_s[0] - _door[0]) >= 2, "beside the door, not in front of it");
        }
    }
    var _row = data_row("structures", "tw_imperial_inn");
    var _spots = npc_room_tiles(_row);
    var _door2 = _row.doors[0].at;
    assert_true(array_length(_spots) >= 3, "room for the inn staff");
    for (var _k = 0; _k < array_length(_spots); _k++) assert_true(_spots[_k][1] <= _door2[1] - 2, "away from the door");
    return true;
}

function npc_test__save() {
    var _L = npc_test__build("halvern", 77);
    var _back = [];
    for (var _i = 0; _i < array_length(_L); _i++) {
        array_push(_back, npc__unpack(json_parse(json_stringify(npc__pack(_L[_i]))), "halvern"));
    }
    assert_true(npc_hash_records(_L) == npc_hash_records(_back), "same people after a round trip");
    assert_true(string_length(json_stringify(npc__pack(_L[0]))) <= 600, "under 600 bytes each");
    return true;
}

/// People with no town are kept, saved and loaded (the live lists are put back afterwards).
function npc_test__no_town() {
    var _G = global.__npc;
    var _towns = _G.towns, _by = _G.by_id, _gen = _G.generated;
    _G.towns = {};
    _G.by_id = {};
    npc__adopt("", [npc__named_record(_G.named_by[$ "maera"])]);
    npc__load(json_parse(json_stringify(npc__save())), {});
    var _L = npc_town_list("");
    var _ok = (array_length(_L) == 1) && (_L[0].def_id == "maera") && (_L[0].town == "") && (npc_by_def("maera") == _L[0]);
    _G.towns = _towns;
    _G.by_id = _by;
    _G.generated = _gen;
    assert_true(_ok, "a person with no town survives a round trip");
    return true;
}
