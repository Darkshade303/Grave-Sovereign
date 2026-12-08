// scr_sim_dev (IDE folder Debug) — Step 45 part A: `sim` console commands, the F3 section, the tier overlay and the
// `sim.*` selftests. Docs: docs/systems/sim.md.

#macro SIMDEV_OWNER  "sim_dev"
#macro SIMDEV_MAP    "@selftest_sim"

/// @function sim_dev_init()
function sim_dev_init() {
    global.__simdev = { overlay: false };
    render_register(RenderPass.WORLD_UI, SIMDEV_OWNER, sim_dev__draw);
    con_register("sim", "sim: agents, bodies, queue and times", sim_dev__cmd_status);
    con_register("sim tiers", "sim tiers: actors and agents per tier, promotions and demotions", sim_dev__cmd_tiers);
    con_register("sim budget", "sim budget: ms per slice (average, p95, max) against the budget", sim_dev__cmd_budget);
    con_register("sim agent", "sim agent <id>: one agent record", sim_dev__cmd_agent, [{ name: "id", type: "int" }]);
    con_register("sim spawn", "sim spawn <monster|animal|npc> <n> [region]: abstract test agents", sim_dev__cmd_spawn,
        [{ name: "kind", type: "string" }, { name: "n", type: "int" }, { name: "region", type: "string", optional: true, def: "" }]);
    con_register("sim clear", "sim clear: remove every `sim spawn` agent", sim_dev__cmd_clear);
    con_register("sim overlay", "sim overlay: tier colours and radius circles", sim_dev__cmd_overlay);
}

/// @function sim_dev_shutdown()
function sim_dev_shutdown() {
    if (!variable_global_exists("__simdev")) return;
    render_unregister_owner(SIMDEV_OWNER);
}

/// [active, near, far]: actors of the current map, with the agents that have no body counted as Far.
function sim_dev__tiers() {
    var _t = actor_tier_counts();
    var _S = global.__sim;
    return [_t[0], _t[1], _t[2] + sim_agent_count() - array_length(_S.bodies)];
}

function sim_dev__ms(_name) {
    return string_format(dev_prof_avg_ms(_name), 1, 2) + " / " + string_format(dev_prof_p95_ms(_name), 1, 2) + " / " + string_format(dev_prof_max_ms(_name), 1, 2);
}

function sim_dev__total_p95() {
    var _S = global.__sim;
    return sim_percentile(_S.ring, _S.ring_n, 0.95, _S.ring_sort);
}

function sim_dev__overlay_lines(_L, _C) {
    var _S = global.__sim;
    if (_S == undefined) return;
    var _t = sim_dev__tiers();
    var _p95 = sim_dev__total_p95();
    array_push(_L, "sim: agents " + string(sim_agent_count()) + " | A/N/F " + string(_t[0]) + "/" + string(_t[1]) + "/" + string(_t[2])
        + " | bodies " + string(array_length(_S.bodies)));
    array_push(_C, c_aqua);
    array_push(_L, "sim: p95 " + string_format(_p95, 1, 2) + " of " + string_format(_S.cfg.total_ms, 1, 1) + " ms | backlog "
        + string(sim_wheel_backlog(_S.wheel, clock_total())) + " | up/down per s " + string(_S.promo_rate) + "/" + string(_S.demo_rate)
        + " | degrade " + string(_S.degrade.level));
    array_push(_C, (_p95 > _S.cfg.total_ms) ? c_orange : c_aqua);
}

function sim_dev__cmd_status(_args) {
    var _S = global.__sim;
    var _line = "";
    for (var _i = 0; _i < array_length(_S.source_names); _i++) {
        var _name = _S.source_names[_i];
        var _n = 0;
        for (var _j = 0; _j < array_length(_S.list); _j++) if (_S.list[_j].source == _name) _n += 1;
        _line += _name + " " + string(_n) + " (" + string(sim_body_count(_name)) + " with a body)  ";
    }
    con_print(_line);
    con_print("minute " + string(clock_total()) + " | far queue: last frame " + string(_S.far_done) + ", total " + string(_S.far_total)
        + ", backlog " + string(sim_wheel_backlog(_S.wheel, clock_total())) + " | forced passes " + string(_S.forced_total));
    con_ok(string(sim_agent_count()) + " agents, " + string(array_length(_S.bodies)) + " bodies, p95 " + string_format(sim_dev__total_p95(), 1, 2) + " ms");
}

function sim_dev__cmd_tiers(_args) {
    var _S = global.__sim;
    var _t = sim_dev__tiers();
    con_print("promotions per s " + string(_S.promo_rate) + ", demotions per s " + string(_S.demo_rate) + ", degrade level " + string(_S.degrade.level));
    con_ok("active " + string(_t[0]) + " (cap " + string(_S.cfg.cap_active) + "), near " + string(_t[1]) + ", far " + string(_t[2]));
}

function sim_dev__cmd_budget(_args) {
    var _C = global.__sim.cfg;
    con_print("ms average / p95 / max over 120 frames");
    con_print("manager " + sim_dev__ms("sim.manager") + "   budget " + string_format(_C.manager_ms, 1, 1));
    con_print("active  " + sim_dev__ms("sim.active") + "   budget " + string_format(_C.active_ms, 1, 1));
    con_print("near    " + sim_dev__ms("sim.near") + "   budget " + string_format(_C.near_ms, 1, 1));
    con_print("far     " + sim_dev__ms("sim.far") + "   budget " + string_format(_C.far_ms, 1, 1));
    con_ok("total p95 " + string_format(sim_dev__total_p95(), 1, 2) + " ms, budget " + string_format(_C.total_ms, 1, 1) + " ms");
}

function sim_dev__cmd_agent(_args) {
    var _g = sim_agent(_args.id);
    if (_g == undefined) { con_error("no agent #" + string(_args.id)); return; }
    var _a = _g.body ? actor_get(_g.aid) : undefined;
    var _x = (_a == undefined) ? _g.px : _a.pos_x, _y = (_a == undefined) ? _g.py : _a.pos_y;
    var _hpf = (_a == undefined) ? _g.hpf : actor_get_hp(_a) / max(1, actor_get_hp_max(_a));
    con_print("#" + string(_g.aid) + " " + _g.source + " " + _g.def_id + " level " + string(_g.level) + " on " + _g.map_id
        + " at tile " + string(floor(_x / TILE)) + "," + string(floor(_y / TILE)) + ", hp " + string(round(_hpf * 100)) + "%");
    con_ok(((_a == undefined) ? "far, due at minute " + string(_g.due) : actor_tier_name(_a.tier)) + ", heartbeats " + string(_g.serial));
}

/// Test agents spread over the world (or one region), outside settlements. No bodies until the hero comes close.
function sim_dev__cmd_spawn(_args) {
    var _kinds = ["monster", "animal", "npc"];
    var _kix = array_get_index(_kinds, string_lower(_args.kind));
    if (_kix < 0) { con_error("kind must be monster, animal or npc"); return; }
    if (!world_loaded()) { con_error("load the world first"); return; }
    var _region = 0;
    if (_args.region != "") {
        _region = world_region_by_id(_args.region).index;
        if (_region == 0) { con_error("no region '" + _args.region + "'"); return; }
    }
    var _defs = [];
    if (_kix == 2) array_push(_defs, NPC_DEF);
    else {
        var _ids = data_ids((_kix == 0) ? "monsters" : "animals");
        array_sort(_ids, true);
        for (var _i = 0; _i < array_length(_ids); _i++) if (actor_def(_ids[_i]) != undefined) array_push(_defs, _ids[_i]);
    }
    if (array_length(_defs) == 0) { con_error("no defs"); return; }
    var _kind = (_kix == 0) ? ActorKind.MONSTER : ((_kix == 1) ? ActorKind.ANIMAL : ActorKind.NPC);
    var _towns = data_get(world_meta(), "settlements", []);
    var _r = rng_stream_create("sim_spawn", rng_hash(save_session().world_seed, sim_agent_count(), SIM_SALT));
    var _want = clamp(_args.n, 0, 6000), _made = 0, _tries = 0;
    while (_made < _want && _tries < _want * 200) {
        _tries += 1;
        var _tx = rng_int(_r, 8, WORLD_TILES - 9), _ty = rng_int(_r, 8, WORLD_TILES - 9);
        var _here = world_region_at(_tx, _ty);
        if (_here == 0 || (_region != 0 && _here != _region)) continue;
        var _safe = false;
        for (var _s = 0; _s < array_length(_towns) && !_safe; _s++) _safe = point_distance(_tx, _ty, _towns[_s].x, _towns[_s].y) < _towns[_s].radius;
        if (_safe) continue;
        var _def = _defs[rng_int(_r, 0, array_length(_defs) - 1)];
        sim_agent_add("synth", 0, _kind, _def, WMAPS_OVERWORLD, (_tx + 0.5) * TILE, (_ty + 0.5) * TILE, actor_def(_def).level, 1);
        _made += 1;
    }
    global.__sim.force = true;
    con_ok("added " + string(_made) + " " + _kinds[_kix] + " agents, " + string(sim_agent_count()) + " in total");
}

function sim_dev__cmd_clear(_args) {
    con_ok("removed " + string(sim_remove_source("synth")) + " test agents");
}

function sim_dev__cmd_overlay(_args) {
    global.__simdev.overlay = !global.__simdev.overlay;
    con_ok("sim overlay " + (global.__simdev.overlay ? "on" : "off"));
}

/// Radius circles around the reference point; a dot under every actor (green active, yellow near, grey far).
function sim_dev__draw() {
    if (!global.__simdev.overlay || global.__sim == undefined) return;
    var _A = global.__actor;
    var _C = global.__sim.cfg;
    var _col = draw_get_colour();
    draw_set_colour(c_lime);
    draw_circle(_A.ref_x, _A.ref_y, _C.active, true);
    draw_set_colour(c_yellow);
    draw_circle(_A.ref_x, _A.ref_y, _C.near, true);
    var _L = actor_list_map(actor_current_map_id());
    for (var _i = 0; _i < array_length(_L); _i++) {
        var _a = _L[_i];
        if (_a.pending) continue;
        draw_set_colour((_a.tier == ActorTier.ACTIVE) ? c_lime : ((_a.tier == ActorTier.NEAR) ? c_yellow : c_gray));
        draw_circle(floor(_a.pos_x), floor(_a.pos_y), 3, false);
    }
    draw_set_colour(_col);
}

// =====================================================================================
// Selftests (private map "@selftest_sim"; the game's agents are not touched)
// =====================================================================================

/// @function selftest_register_sim()
function selftest_register_sim() {
    selftest_register("sim.hysteresis", sim_test__hysteresis);
    selftest_register("sim.active_cap", sim_test__cap);
    selftest_register("sim.due_order", sim_test__due_order);
    selftest_register("sim.registry", sim_test__registry);
    selftest_register("sim.legs", sim_test__legs);
    selftest_register("sim.materialise", sim_test__materialise);
    selftest_register("sim.save_roundtrip", sim_test__save);
    selftest_register("sim.degrade", sim_test__degrade);
}

/// Removes every agent and actor of the test map.
function sim_test__clean() {
    var _S = global.__sim;
    for (var _i = array_length(_S.list) - 1; _i >= 0; _i--) if (_S.list[_i].map_id == SIMDEV_MAP) sim_agent_remove(_S.list[_i].aid, true);
    actor__destroy_map_now(SIMDEV_MAP);
}

function sim_test__hysteresis() {
    var _tier = ActorTier.NEAR, _changes = 0, _since = 1000;
    for (var _f = 0; _f < 600; _f++) {
        var _d = 1280 + (((_f mod 2) == 0) ? -20 : 20);
        var _want = sim_want_tier(_tier, _d, false, false, ActorTier.ACTIVE, _since >= 120, 400, 1280, 1.15);
        if (_want != _tier) { _tier = _want; _changes += 1; _since = 0; } else _since += 1;
    }
    assert_true(_changes <= 2, "boundary jitter caused " + string(_changes) + " transitions");
    assert_eq(sim_want_tier(ActorTier.FAR, 399, false, false, 0, true, 400, 1280, 1.15), ActorTier.ACTIVE, "promote at R");
    assert_eq(sim_want_tier(ActorTier.ACTIVE, 459, false, false, 0, true, 400, 1280, 1.15), ActorTier.ACTIVE, "kept below 1.15 R");
    assert_eq(sim_want_tier(ActorTier.ACTIVE, 461, false, false, 0, true, 400, 1280, 1.15), ActorTier.NEAR, "demote past 1.15 R");
    assert_eq(sim_want_tier(ActorTier.ACTIVE, 5000, false, true, 0, true, 400, 1280, 1.15), ActorTier.ACTIVE, "a pin holds the tier");
    assert_eq(sim_want_tier(ActorTier.FAR, 10, true, false, ActorTier.NEAR, true, 400, 1280, 1.15), ActorTier.NEAR, "max_tier caps");
    assert_eq(sim_want_tier(ActorTier.NEAR, 10, false, false, 0, false, 400, 1280, 1.15), ActorTier.NEAR, "dwell time");
    return true;
}

function sim_test__cap() {
    var _L = [];
    for (var _i = 0; _i < 400; _i++) {
        var _minion = (_i >= 1 && _i <= 6), _pinned = (_i >= 7 && _i <= 20) || _minion, _view = (_i >= 300);
        array_push(_L, { aid: _i + 1, prio: sim_priority_row(_i == 0, _minion, _pinned, _view), d_ref: 400 - _i });
    }
    sim_cap_sort(_L);
    assert_eq(_L[0].aid, 1, "the player first");
    for (var _m = 1; _m <= 6; _m++) assert_eq(_L[_m].prio, 1, "then the minions");
    for (var _p = 7; _p <= 20; _p++) assert_eq(_L[_p].prio, 2, "then the pinned");
    for (var _v = 21; _v <= 120; _v++) assert_eq(_L[_v].prio, 3, "then those on screen");
    assert_eq(_L[121].prio, 4, "then the rest");
    assert_true(_L[121].d_ref <= _L[249].d_ref, "nearest of the rest first");
    return true;
}

function sim_test__due_order() {
    var _w = sim_wheel_create(1000);
    var _r = rng_stream_create("selftest_sim_due", 7);
    var _items = [];
    for (var _i = 0; _i < 500; _i++) {
        var _g = { aid: 500 - _i, due: 0, qslot: -1, removed: false };
        sim_wheel_add(_w, _g, 1000 + rng_int(_r, 1, 60));
        array_push(_items, _g);
    }
    _items[10].removed = true;
    assert_true(sim_wheel_pop(_w, 1000) == undefined, "nothing due yet");
    var _seen = 0, _due = 0, _aid = 0;
    // stop half way, then jump far ahead: nothing is lost and the order holds
    var _stops = [1030, 5000];
    for (var _s = 0; _s < 2; _s++) {
        var _it = sim_wheel_pop(_w, _stops[_s]);
        while (_it != undefined) {
            assert_true(_it.due > _due || (_it.due == _due && _it.aid > _aid), "(due, id) order");
            assert_true(!_it.removed && _it.qslot == -1, "removed items are skipped");
            _due = _it.due; _aid = _it.aid; _seen += 1;
            _it = sim_wheel_pop(_w, _stops[_s]);
        }
    }
    assert_eq(_seen, 499, "every item exactly once");
    assert_eq(sim_wheel_backlog(_w, 9999), 0, "no backlog left");
    assert_eq(sim_next_due(100, 100, 1, 60), 101, "never now");
    assert_eq(sim_next_due(100, 9000, 1, 60), 160, "never past the heartbeat");
    return true;
}

function sim_test__registry() {
    var _before = sim_agent_count();
    try {
        var _r = rng_stream_create("selftest_sim_reg", 11);
        var _made = [];
        for (var _i = 0; _i < 5000; _i++) array_push(_made, sim_agent_add("synth", 0, ActorKind.MONSTER, "x", SIMDEV_MAP, rng_range(_r, 0, 32000), rng_range(_r, 0, 32000)));
        assert_eq(sim_agent_count(), _before + 5000, "5,000 added");
        for (var _m = 0; _m < 2000; _m++) {
            var _g = _made[rng_int(_r, 0, 4999)];
            sim__agent_move(_g, SIMDEV_MAP, rng_range(_r, 0, 32000), rng_range(_r, 0, 32000));
        }
        var _R = actor__mapreg(SIMDEV_MAP);
        var _in = 0;
        var _keys = ds_map_keys_to_array(_R.agents);
        for (var _k = 0; _k < array_length(_keys); _k++) _in += array_length(ds_map_find_value(_R.agents, _keys[_k]));
        assert_eq(_in, 5000, "exactly one bucket each");
        for (var _c = 0; _c < 5000; _c += 97) {
            var _h = _made[_c];
            assert_eq(_h.chunk_key, actor__key(floor(_h.px / CHUNK_PX), floor(_h.py / CHUNK_PX)), "bucket follows the position");
            assert_true(sim_agent(_h.aid) == _h && _h.qslot >= 0, "found by id and queued");
        }
    } finally {
        sim_test__clean();
    }
    assert_eq(sim_agent_count(), _before, "all removed");
    assert_eq(ds_map_size(actor__mapreg(SIMDEV_MAP).agents), 0, "no empty buckets left");
    return true;
}

function sim_test__legs() {
    var _keys = sim_leg_chunks(100, 100, 5000, 100);
    assert_eq(_keys[0], actor__key(0, 0), "starts in the first chunk");
    assert_eq(_keys[array_length(_keys) - 1], actor__key(9, 0), "ends in the last chunk");
    assert_eq(array_length(_keys), 10, "every chunk once");
    assert_eq(array_length(sim_leg_chunks(0, 0, 100000, 100000)), SIM_LEG_MAX, "a leg is bounded");
    try {
        var _g = sim_agent_add("synth", 0, ActorKind.NPC, "x", SIMDEV_MAP, 100, 100);
        sim_leg_set(_g, 3000, 2000);
        var _R = actor__mapreg(SIMDEV_MAP);
        assert_true(ds_map_size(_R.passing) >= 6, "indexed along the way");
        sim_leg_clear(_g);
        assert_eq(ds_map_size(_R.passing), 0, "cleared");
    } finally {
        sim_test__clean();
    }
    return true;
}

function sim_test__materialise() {
    var _S = global.__sim;
    selftest__actor_defs();
    try {
        var _g = sim_agent_add("synth", 0, ActorKind.MONSTER, "selftest_small", SIMDEV_MAP, 200, 200, 3, 0.5);
        assert_true(sim__materialise(_S, _g), "got a body");
        var _a = actor_get(_g.aid);
        assert_true(_a != undefined && _g.body, "same id");
        assert_true(abs(actor_get_hp(_a) / actor_get_hp_max(_a) - 0.5) < 0.1, "wounds kept");
        assert_true(!sim__materialise(_S, _g), "never two bodies");
        actor_set_pos(_a, 900, 200);
        assert_true(sim__dematerialise(_S, _g), "body removed");
        actor_flush_destroyed();
        assert_true(!actor_exists(_g.aid) && !_g.body, "abstract again");
        assert_eq(_g.px, 900, "position kept");
        assert_eq(_g.chunk_key, actor__key(1, 0), "re-bucketed");
        assert_true(_g.hpf < 0.6, "no free healing");
    } finally {
        sim_test__clean();
        selftest__actor_cleanup();
    }
    return true;
}

function sim_test__save() {
    try {
        var _g = sim_agent_add("synth", 0, ActorKind.ANIMAL, "x", SIMDEV_MAP, 123, 456, 4, 0.25);
        var _rec = json_parse(json_stringify(sim__pack(_g)));
        var _aid = _g.aid;
        sim_agent_remove(_aid);
        var _h = sim__unpack(_rec);
        assert_true(_h.aid == _aid && _h.kind == ActorKind.ANIMAL && _h.def_id == "x" && _h.map_id == SIMDEV_MAP, "identity");
        assert_true(_h.px == 123 && _h.py == 456 && _h.level == 4 && _h.hpf == 0.25, "state");
        var _doc = sim__save();
        assert_eq(_doc.format, 1, "module data");
        var _found = false;
        for (var _i = 0; _i < array_length(_doc.agents); _i++) _found = _found || (_doc.agents[_i][0] == _aid);
        assert_true(_found, "in the module data");
    } finally {
        sim_test__clean();
    }
    return true;
}

function sim_test__degrade() {
    var _D = { level: 0, over: 0, under: 0 };
    for (var _i = 0; _i < 29; _i++) sim_degrade_step(_D, 5, 3.5);
    assert_eq(_D.level, 0, "a short spike is ignored");
    for (var _j = 0; _j < 100; _j++) sim_degrade_step(_D, 5, 3.5);
    assert_eq(_D.level, 3, "climbs to the last rung and stops");
    for (var _k = 0; _k < 360; _k++) sim_degrade_step(_D, 1, 3.5);
    assert_eq(_D.level, 0, "recovers");
    assert_eq(sim_percentile([5, 1, 4, 2, 3, 0, 0, 0], 5, 0.95, []), 5, "p95");
    return true;
}
