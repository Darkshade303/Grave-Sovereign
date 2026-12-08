// scr_spawn_selftests (IDE folder AI) — Step 21 part B: caps and respawn timing, spawn rules (view / safe / near),
// culling round trip, determinism. Pure functions and private structs; the culling test runs on the selftest map.

/// @function selftest_register_spawn()
function selftest_register_spawn() {
    selftest_register("spawn.caps_respawn", selftest_spawn_caps);
    selftest_register("spawn.point_rules", selftest_spawn_rules);
    selftest_register("spawn.determinism", selftest_spawn_determinism);
    selftest_register("spawn.cull_roundtrip", selftest_spawn_cull);
}

function selftest_spawn_caps() {
    var _r = rng_stream_create("st_spawn", 7);
    var _cfg = { respawn_s: 2, respawn_jitter: 0.25, respawn_gap_s: 0.5 };
    var _Z = spawn_zone_create("st", 100, 100, 20, 1, 3, 6, [], 0, 0);
    assert_eq(spawn_capacity(34, 1.927, 24), 7, "capacity from density");
    assert_eq(spawn_capacity(1, 1, 24), 1, "capacity floor");
    assert_eq(spawn_capacity(100, 5, 24), 24, "capacity cap");
    var _now = 0, _bad = 0, _early = 0, _last = -100;
    for (var _f = 0; _f < 1000; _f++) {
        _now += 1 / 60;
        var _before = array_length(_Z.timers);
        spawn_zone_fire(_Z, _now, _cfg);
        if (array_length(_Z.timers) < _before) {
            if (_now - _last < _cfg.respawn_gap_s - 0.001) _early += 1;
            _last = _now;
        }
        if (spawn_zone_deficit(_Z) > 0) _Z.living += 1;
        if (_Z.living > 0 && rng_chance(_r, 0.05)) spawn_zone_death(_Z, 0, _now, _r, _cfg);
        var _wait = 0;
        for (var _i = 0; _i < array_length(_Z.timers); _i++) _wait += _Z.timers[_i].n;
        if (_Z.living + _wait > _Z.cap) _bad += 1;
    }
    assert_eq(_bad, 0, "never over capacity");
    assert_eq(_early, 0, "respawns spaced");
    var _P = spawn_zone_create("st2", 100, 100, 20, 1, 3, 6, [], 0, 0);
    _P.living = 3;
    spawn_zone_death(_P, 5, 0, _r, _cfg);
    spawn_zone_death(_P, 5, 1, _r, _cfg);
    assert_eq(array_length(_P.timers), 1, "pack shares a timer");
    assert_eq(_P.timers[0].n, 2, "pack respawns together");
    assert_true(_P.timers[0].at >= 2.5, "pack waits for its last death");
    return true;
}

function selftest_spawn_rules() {
    var _r = rng_stream_create("st_spawn", 11);
    var _safe = [{ x: 2000, y: 1000, r: 300 }];
    var _bad = 0, _ok = 0;
    for (var _i = 0; _i < 1000; _i++) {
        var _px = rng_range(_r, 0, 3000), _py = rng_range(_r, 0, 2000);
        if (spawn_point_rules(_px, _py, 1000, 1000, 760, 865, _safe, 300, 64) != "") continue;
        _ok += 1;
        if (point_distance(_px, _py, 1000, 1000) < 300) _bad += 1;
        if (_px >= 696 && _px <= 1304 && _py >= 801 && _py <= 1199) _bad += 1;
        if (point_distance(_px, _py, 2000, 1000) < 300) _bad += 1;
    }
    assert_eq(_bad, 0, "no spawn in view, near the hero or in a safe zone");
    assert_true(_ok > 300, "some points pass");
    assert_eq(spawn_point_rules(2000, 1000, 0, 0, 0, 0, _safe, 300, 64), "safe", "safe zone");
    return true;
}

function selftest_spawn_determinism() {
    var _species = [{ id: "a", hints: ["rat"], w: 1, lo: 1, hi: 3 }, { id: "b", hints: ["wolf"], w: 1, lo: 8, hi: 9 }];
    assert_eq(array_length(spawn_candidates(_species, ["rat", "wolf"], 1, 3)), 1, "family and level overlap");
    var _Z = spawn_zone_create("st", 100, 100, 20, 1, 7, 6, [], 0, 0);
    var _h = array_create(2, 0);
    for (var _run = 0; _run < 2; _run++) {
        var _r = rng_stream_create("st_spawn", 23);
        for (var _i = 0; _i < 200; _i++) {
            var _lv = spawn_level(_Z, _Z.x + rng_range(_r, -300, 300), _Z.y + rng_range(_r, -300, 300), _r);
            assert_true(_lv >= 1 && _lv <= 7, "level in band");
            _h[_run] = (_h[_run] * 31 + _lv) mod 1000003;
        }
    }
    assert_eq(_h[0], _h[1], "same seed, same levels");
    return true;
}

function spawn_test__allowed(_g) { return true; }

function selftest_spawn_cull() {
    var _S = global.__spawn;
    var _st = { members: _S.members, by: _S.member_by, packs: _S.packs };
    _S.members = []; _S.member_by = {}; _S.packs = {};
    var _a = actor_create("wolf", ACTOR_SELFTEST_MAP, 200, 200, { no_nudge: true, transient: true });
    spawn__apply_level(_a, 6);
    actor_set_hp(_a, actor_get_hp_max(_a) * 0.5);
    var _aid = _a.aid, _max = actor_get_hp_max(_a);
    var _g = sim_agent_add("spawn", _aid, _a.kind, "wolf", ACTOR_SELFTEST_MAP, 200, 200, 6, 1,
        { hx: 180, hy: 190, meta: { zone: "st", pid: 0, elite: false }, body: true });
    spawn__member_add(_a, "st", 0, 180, 190, false);
    sim__dematerialise(global.__sim, _g);
    actor_flush_destroyed();
    assert_true(actor_get(_aid) == undefined && !_g.body, "body released");
    assert_eq(array_length(_S.members), 0, "member removed");
    var _src = global.__sim.sources[$ "spawn"];
    var _gate = _src.allowed;
    _src.allowed = spawn_test__allowed;               // the prologue blocks monsters on purpose
    var _made = sim__materialise(global.__sim, _g);
    _src.allowed = _gate;
    assert_true(_made, "body again");
    var _b = actor_get(_aid);
    assert_eq(_b.aid, _aid, "same id");
    assert_eq(stats_level(_b), 6, "level kept");
    assert_near(actor_get_hp_max(_b), _max, 0.01, "hp growth kept");
    assert_near(actor_get_hp(_b), _max * 0.5, 2, "hp fraction kept");
    assert_eq(_b.spawn_x, 180, "home kept");
    sim_agent_remove(_aid, true);
    actor__destroy_map_now(ACTOR_SELFTEST_MAP);
    _S.members = _st.members; _S.member_by = _st.by; _S.packs = _st.packs;
    return true;
}
