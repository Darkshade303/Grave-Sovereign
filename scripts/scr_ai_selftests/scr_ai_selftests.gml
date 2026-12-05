// scr_ai_selftests (IDE folder AI) — Step 21 part A: LOS table, vision shape, morale, state transitions with a fake
// world (private test map, private target). The `ai` stream and AI globals are restored after every test.

/// @function selftest_register_ai()
function selftest_register_ai() {
    selftest_register("ai.los_table", selftest_ai_los);
    selftest_register("ai.vision_morale", selftest_ai_vision_morale);
    selftest_register("ai.transitions", selftest_ai_transitions);
    selftest_register("ai.pack_one_hop", selftest_ai_pack);
}

function selftest_ai_los() {
    var _M = selftest__nav_map(12, 12, selftest__nav_cells(12, 12, 0));
    var _cliff = map_terrain_id("cliff");
    var _c = function(_t) { return _t * TILE + 8; };
    assert_true(ai_los(_M, _c(1), _c(1), _c(8), _c(1)), "open");
    map_bulk_set(_M, MapLayer.TERRAIN, 4, 1, _cliff);
    map_bulk_set(_M, MapLayer.TERRAIN, 6, 5, _cliff);
    map_bulk_set(_M, MapLayer.TERRAIN, 5, 6, _cliff);
    map_bulk_finish(_M);
    assert_true(!ai_los(_M, _c(1), _c(1), _c(8), _c(1)), "wall");
    assert_true(!ai_los(_M, _c(5), _c(5), _c(6), _c(6)), "diagonal gap");
    assert_true(!ai_los(_M, _c(1), _c(1), _c(20), _c(1)), "out of bounds");
    var _bad = 0;
    for (var _x = 0; _x < 12; _x++) {
        for (var _y = 0; _y < 12; _y++) {
            if (ai_los(_M, _c(2), _c(3), _c(_x), _c(_y)) != ai_los(_M, _c(_x), _c(_y), _c(2), _c(3))) _bad += 1;
        }
    }
    assert_eq(_bad, 0, "symmetry");
    map_destroy(_M);
    return true;
}

function selftest_ai_vision_morale() {
    assert_true(ai_cone_test(100, 0, 0, 160, 24, 70), "ahead");
    assert_true(!ai_cone_test(-100, 0, 0, 160, 24, 70), "behind");
    assert_true(ai_cone_test(-20, 0, 0, 160, 24, 70), "close behind");
    assert_true(!ai_cone_test(200, 0, 0, 160, 24, 70), "too far");
    assert_near(ai_morale_value(1, 0.4, false, 0.25), 0.75, 0.0001, "hurt");
    assert_near(ai_morale_value(0.7, 0.4, true, 0.25), 0.2, 0.0001, "two deaths, hurt, outnumbered");
    return true;
}

/// Fake world: open test map, a private hero, private actor ids on the selftest map.
function selftest__ai_begin() {
    var _G = global.__ai;
    var _st = { cb: selftest__cb_begin(), rng: rng_state_get(global.rng.ai), map: _G.test_map, hero: _G.test_hero, on: _G.on, vm: _G.vision_mult };
    _G.test_map = selftest__nav_map(48, 48, selftest__nav_cells(48, 48, 0));
    _G.on = true;
    _G.vision_mult = 1;
    _G.rays = 0;
    var _h = selftest__cb_actor("st_cb_minion", 600, 200);
    _G.test_hero = _h.aid;
    return _st;
}

function selftest__ai_end(_st) {
    var _G = global.__ai;
    actor__destroy_map_now(ACTOR_SELFTEST_MAP);
    map_destroy(_G.test_map);
    _G.test_map = _st.map;
    _G.test_hero = _st.hero;
    _G.on = _st.on;
    _G.vision_mult = _st.vm;
    rng_state_set(global.rng.ai, _st.rng);
    selftest__cb_end(_st.cb);
}

function selftest__ai_run(_a, _frames) {
    for (var _i = 0; _i < _frames; _i++) {
        global.__ai.rays = 0;
        ai_brain(_a, 1);
    }
}

function selftest_ai_transitions() {
    var _st = selftest__ai_begin();
    var _h = actor_get(global.__ai.test_hero);
    var _w = selftest__cb_actor("wolf", 200, 200);
    var _m = ai_component(_w);
    selftest__ai_run(_w, 12);
    assert_true(!ai_is_engaged(_m), "hero out of sight");
    actor__set_tier(_w, ActorTier.ACTIVE);
    _w.facing = ActorFacing.RIGHT;
    actor_set_pos(_h, 300, 200);
    selftest__ai_run(_w, 6);
    assert_true(ai_is_engaged(_m), "seen in front");
    assert_eq(_m.target, _h.aid, "target is the hero");
    actor_set_pos(_w, 200 + _m.leash + 8, 200);
    selftest__ai_run(_w, 6);
    assert_eq(_m.state, AiState.RETURN, "leash");
    assert_true(_w.vel_x < 0, "walks home");
    selftest__ai_run(_w, 6);
    assert_eq(_m.state, AiState.RETURN, "ignores aggro on the way");
    actor_set_pos(_w, 202, 200);
    selftest__ai_run(_w, 1);
    assert_eq(_m.state, AiState.IDLE, "home");
    ai_set_enabled(false);
    ai_engage(_w, _h);
    selftest__ai_run(_w, 1);
    assert_eq(_m.state, AiState.IDLE, "ai off");
    selftest__ai_end(_st);
    return true;
}

function selftest_ai_pack() {
    var _st = selftest__ai_begin();
    var _h = actor_get(global.__ai.test_hero);
    actor_set_pos(_h, 200, 400);
    var _a = selftest__cb_actor("wolf", 200, 200);
    var _b = selftest__cb_actor("wolf", 300, 200);       // within a's alert radius
    var _c = selftest__cb_actor("wolf", 400, 200);       // only within b's
    ai_pack_create([_a, _b, _c]);
    actor__set_tier(_a, ActorTier.ACTIVE);              // pack logic runs in Active only
    ai_component(_a).alert = 120;
    ai_component(_b).alert = 120;
    ai_engage(_a, _h);
    selftest__ai_run(_a, 33);
    var _mb = ai_component(_b), _mc = ai_component(_c);
    assert_true(_mb.state != AiState.IDLE, "first hop after 0.5 s");
    assert_eq(_mc.state, AiState.IDLE, "no second hop yet");
    selftest__ai_end(_st);
    return true;
}
