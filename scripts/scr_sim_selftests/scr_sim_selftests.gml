// scr_sim_selftests (IDE folder Debug) — Step 45 part B: `sim.*` selftests for actions, catch-up order, fights, the
// chronicle and the state hash. They use the test map of scr_sim_dev; the game's agents and clock are not touched.

/// @function selftest_register_sim_b()
function selftest_register_sim_b() {
    selftest_register("sim.paths", sim_test__paths);
    selftest_register("sim.actions", sim_test__actions);
    selftest_register("sim.determinism", sim_test__determinism);
    selftest_register("sim.fight", sim_test__fight);
    selftest_register("sim.healing", sim_test__healing);
    selftest_register("sim.chronicle", sim_test__chronicle);
    selftest_register("sim.state_hash", sim_test__hash);
}

function sim_test__paths() {
    var _out = [0, 0];
    var _pts = [0, 0, 100, 0, 100, 100];
    assert_eq(sim_path_length(_pts), 200, "length");
    sim_path_point(_pts, 150, 200, _out);
    assert_true(_out[0] == 100 && _out[1] == 50, "point on the second leg");
    sim_path_point([0, 0, 100, 0], 60, 120, _out);
    assert_eq(_out[0], 50, "a short hop walks 1.2 x the line");
    assert_eq(sim_eta_minutes(0, 40, 1.25, 1), 1, "never zero minutes");
    assert_eq(sim_eta_minutes(500, 40, 1.25, 1), 10, "road factor");
    var _t = sim_spiral(10, 10, 8, function(_x, _y, _c) { return _x >= 13; }, undefined);
    assert_true(_t != undefined && _t[0] == 13, "nearest ring first");
    assert_true(sim_spiral(10, 10, 2, function(_x, _y, _c) { return false; }, undefined) == undefined, "bounded");
    return true;
}

function sim_test__actions() {
    var _S = global.__sim;
    var _wheel = _S.wheel;
    _S.wheel = sim_wheel_create(5000);
    try {
        var _g = sim_agent_add("synth", 0, ActorKind.NPC, "x", SIMDEV_MAP, 100, 100);
        sim_wheel_remove(_S.wheel, _g);
        sim_action_set(_g, "travel", { x0: 100, y0: 100, x1: 300, y1: 100 }, 5000);
        sim__far_schedule(_S, _g, 5000);
        var _eta = _g.act.eta_min;
        assert_true(_eta > 5000, "an ETA ahead");
        assert_true(_g.leg != undefined, "indexed along the way");
        sim_agent_sync_pos(_g, 5000 + (_eta - 5000) div 2);
        assert_true(_g.px > 100 && _g.px < 300, "part of the way");
        sim__far_drain(_S, _eta);
        assert_true(_g.act == undefined && _g.px == 300 && _g.leg == undefined, "arrived");
        assert_eq(_g.last_kind, "travel", "remembered");
    } finally {
        sim_test__clean();
        _S.wheel = _wheel;
    }
    return true;
}

/// A test action that chains itself with the agent's own rolls.
function sim_test__hop_resolve(_g, _act, _now) {
    sim__agent_move(_g, _g.map_id, floor(sim_roll(_g, 1) * 4000), floor(sim_roll(_g, 2) * 4000));
    sim_action_set(_g, "st_hop", { px: _g.px, py: _g.py, dur: 1 + floor(sim_roll(_g, 3) * 40) }, _now);
}

/// One run over midnight in slices of `step` minutes; returns the agents' end state.
function sim_test__run(_ids, _step) {
    var _S = global.__sim;
    var _from = CLOCK_DAY - 120, _to = CLOCK_DAY + 120;
    _S.wheel = sim_wheel_create(_from);
    var _made = [];
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _g = sim_agent_add("synth", _ids[_i], ActorKind.MONSTER, "x", SIMDEV_MAP, 100, 100);
        sim_wheel_remove(_S.wheel, _g);
        sim_action_set(_g, "st_hop", { px: 100, py: 100, dur: 1 + (_i mod 7) }, _from);
        sim__far_schedule(_S, _g, _from);
        array_push(_made, _g);
    }
    for (var _t = _from; _t < _to; _t += _step) sim__far_drain(_S, min(_to, _t + _step));
    var _out = "";
    for (var _k = 0; _k < array_length(_made); _k++) {
        var _h = _made[_k];
        _out += string(_h.aid) + ":" + string(_h.serial) + "," + string(_h.px) + "," + string(_h.py) + "," + string(_h.act.eta_min) + ";";
    }
    sim_test__clean();
    return _out;
}

function sim_test__determinism() {
    var _S = global.__sim;
    var _wheel = _S.wheel;
    sim_action_register("st_hop", { start: sim_act__stay_begin, position_at: sim_act__stay_pos, resolve: sim_test__hop_resolve });
    try {
        var _ids = [];
        for (var _i = 0; _i < 40; _i++) array_push(_ids, util_idgen_next(global.idgen));
        var _one = sim_test__run(_ids, 1);
        assert_eq(sim_test__run(_ids, 10), _one, "ten-minute slices equal one-minute steps, over midnight");
        assert_eq(sim_test__run(_ids, 240), _one, "and one big jump");
    } finally {
        sim_test__clean();
        _S.wheel = _wheel;
    }
    return true;
}

function sim_test__fight() {
    assert_near(sim_fight_odds(30, 10, 2), 0.9, 0.0001, "pA^2 / (pA^2 + pB^2)");
    var _a = [{ aid: 1, pw: 30 }, { aid: 2, pw: 5 }];
    var _b = [{ aid: 3, pw: 20 }, { aid: 4, pw: 8 }];
    var _first = json_stringify(sim_fight_rounds(_a, _b, 12345, 2, 3));
    assert_eq(json_stringify(sim_fight_rounds(_a, _b, 12345, 2, 3)), _first, "same seed, same fight");
    var _wins = 0;
    for (var _s = 0; _s < 400; _s++) {
        var _r = sim_fight_rounds(_a, _b, _s, 2, 3);
        if (_r.winner == 0) _wins += 1;
        var _seen = {}, _dead = [0, 0];
        for (var _i = 0; _i < array_length(_r.casualties); _i++) {
            var _c = _r.casualties[_i];
            assert_true(!variable_struct_exists(_seen, string(_c.id)), "nobody dies twice");
            _seen[$ string(_c.id)] = true;
            _dead[_c.side] += 1;
        }
        assert_true(_dead[_r.winner] < 2, "the winners are never wiped out");
    }
    assert_true(_wins > 200 && _wins < 340, "stronger side wins about 61%: " + string(_wins));
    return true;
}

function sim_test__healing() {
    var _g = new SimAgent();
    _g.hpf = 0.5; _g.hp_t = 1000; _g.hp_max = 600; _g.regen = 1;
    var _per_min = 1 / clock_scale_default() / 600;
    assert_near(sim_agent_hpf(_g, 1000), 0.5, 0.0001, "no healing without time");
    assert_near(sim_agent_hpf(_g, 1060), 0.5 + 60 * _per_min, 0.0001, "the body's own regen rate");
    _g.regen = 0;
    assert_eq(sim_agent_hpf(_g, 99999), 0.5, "no free healing");
    return true;
}

function sim_test__chronicle() {
    var _C = global.__chron;
    var _keep = { ent: _C.ent, next: _C.next, cap: _C.cap, known: _C.known };
    try {
        _C.ent = []; _C.known = []; _C.next = 1; _C.cap = 5;
        for (var _i = 0; _i < 8; _i++) chron_add("selftest", "", "", "k", [_i], 1);
        assert_eq(chron_count(), 5, "stops at the cap");
        assert_eq(chron_get(0).entry_id, 4, "the oldest left first");
        var _doc = json_parse(json_stringify(chron__save()));
        chron__load(_doc, {});
        assert_eq(chron_count(), 5, "survives a save");
        assert_eq(chron_get(4).entry_id, 8, "in order");
        assert_eq(_C.next, 9, "ids go on");
    } finally {
        _C.ent = _keep.ent; _C.known = _keep.known; _C.next = _keep.next; _C.cap = _keep.cap;
    }
    return true;
}

function sim_test__hash() {
    var _b = buffer_create(16, buffer_grow, 1);
    buffer_write(_b, buffer_text, "foobar");
    assert_eq(save_fnv1a(_b, buffer_tell(_b), RNG_FNV_OFFSET), rng_string_hash("foobar"), "FNV-1a");
    buffer_seek(_b, buffer_seek_start, 0);
    save__canon(_b, { b: [1, "x"], a: 2 });
    var _x = save_fnv1a(_b, buffer_tell(_b), RNG_FNV_OFFSET);
    buffer_seek(_b, buffer_seek_start, 0);
    save__canon(_b, { a: 2, b: [1, "x"] });
    assert_eq(save_fnv1a(_b, buffer_tell(_b), RNG_FNV_OFFSET), _x, "key order does not matter");
    buffer_delete(_b);
    return true;
}
