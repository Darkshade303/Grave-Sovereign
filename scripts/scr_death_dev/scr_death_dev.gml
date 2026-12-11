// scr_death_dev (IDE folder Debug) — Step 29: console commands and the selftests of death, Remains, shrines, rules, Taint
// and Disguise.
//   die                            the hero dies through the normal path (death sequence, penalty, Remains)
//   shrine add | activate [id] | list      dev shrine in front of the hero / activate the nearest (or the id) / list
//   remains | remains expire       show the Remains / let them crumble now
//   gold [n]                       show / set the carried crowns (alias of crowns)
//   rules | rules set <key> <value>   show the rules / change one (dev: also difficulty, ironman, counters)
//   taint [n]                      show / set the Taint (0-100)
//   disguise on|off [strength]     a dev Disguise source
// Docs: docs/systems/death_and_rules.md.

/// @function death_dev_init()
function death_dev_init() {
    con_register("die", "die: the hero dies (death sequence, penalty, Remains)", death_dev__cmd_die);
    con_register("shrine add", "shrine add: a test shrine in front of the hero", death_dev__cmd_shrine_add);
    con_register("shrine activate", "shrine activate [id]: activate the nearest shrine (or an id) and make it the respawn point", death_dev__cmd_shrine_activate,
        [{ name: "id", type: "string", optional: true, def: "" }]);
    con_register("shrine list", "shrine list: every shrine with its state", death_dev__cmd_shrine_list);
    con_register("remains", "remains: show the Remains", death_dev__cmd_remains);
    con_register("remains expire", "remains expire: the Remains crumble now", death_dev__cmd_remains_expire);
    con_register("gold", "gold [n]: show / set the carried crowns", death_dev__cmd_gold, [{ name: "n", type: "int", optional: true, def: -1 }]);
    con_register("rules", "rules: show the game rules", death_dev__cmd_rules);
    con_register("rules set", "rules set <key> <value>: change a rule (learning_intensity, world_aggression, death_penalty; dev: difficulty, ironman, fractures_max, soul_fractures, deaths, run_over)",
        death_dev__cmd_rules_set, [{ name: "key", type: "string" }, { name: "value", type: "string" }]);
    con_register("taint", "taint [n]: show / set the Taint (0-100)", death_dev__cmd_taint, [{ name: "n", type: "float", optional: true, def: -1 }]);
    con_register("disguise", "disguise <n> | on|off [strength]: a dev Disguise source (strength 0-100, default 60)", death_dev__cmd_disguise,
        [{ name: "state", type: "string" }, { name: "strength", type: "int", optional: true, def: 60 }]);
}

function death_dev__hero() {
    var _h = actor_player_hero();
    if (_h == undefined) con_error("no hero (start or load a game: PLAYING)");
    return _h;
}

function death_dev__cmd_die(_a) {
    var _h = death_dev__hero();
    if (_h == undefined) return;
    if (!_h.alive) { con_warn("the hero is already dead"); return; }
    combat_kill(_h);
    con_ok("the hero dies (the death sequence runs; `revive` ends it)");
}

function death_dev__cmd_shrine_add(_a) {
    var _h = death_dev__hero();
    if (_h == undefined) return;
    var _ang = _h.aim_angle;
    var _s = world_shrine_add_test(_h.map_id, _h.pos_x + lengthdir_x(30, _ang), _h.pos_y + lengthdir_y(30, _ang));
    con_ok("shrine " + _s.id + " '" + _s.name + "' at tile " + string(_s.tx) + "," + string(_s.ty) + ": hold E on it to activate");
}

function death_dev__cmd_shrine_activate(_a) {
    var _id = _a.id;
    if (_id == "") {
        var _h = death_dev__hero();
        if (_h == undefined) return;
        var _s = world_shrine_nearest(_h.map_id, _h.pos_x, _h.pos_y, 100000);
        if (_s == undefined) { con_warn("no shrine on this map"); return; }
        _id = _s.id;
    }
    if (world_shrine_get(_id) == undefined) { con_error("unknown shrine '" + _id + "' (shrine list)"); return; }
    var _first = world_shrine_activate(_id);
    con_ok("shrine " + _id + (_first ? " activated" : " attuned") + ", respawn point");
}

function death_dev__cmd_shrine_list(_a) {
    var _L = world_shrine_list();
    var _rp = world_shrine_respawn_point();
    con_print(string(array_length(_L)) + " shrines, " + string(array_length(world_shrine_activated_list())) + " activated, respawn "
        + ((_rp != undefined) ? _rp.id : "none"));
    for (var _i = 0; _i < array_length(_L); _i++) {
        var _s = _L[_i];
        if (_s.activated || _s.test || _i < 6) con_print("  " + _s.id + "  " + _s.map_id + " " + string(_s.tx) + "," + string(_s.ty) + "  " + _s.region + (_s.activated ? "  ACTIVE" : ""));
    }
    if (array_length(_L) > 6) con_print("  (activated, test and the first 6 shrines are listed)");
}

function death_dev__cmd_remains(_a) {
    var _r = world_remains_get();
    if (_r == undefined) { con_print("no Remains"); return; }
    con_print("Remains #" + string(_r.id) + ": " + string(_r.gold) + " crowns on " + _r.map_id + " tile " + string(floor(_r.pos.x / TILE)) + ","
        + string(floor(_r.pos.y / TILE)) + ", " + string_format(world_remains_minutes_left() / CLOCK_DAY, 1, 2) + " game days left");
}

function death_dev__cmd_remains_expire(_a) {
    var _r = world_remains_get();
    if (_r == undefined) { con_warn("no Remains"); return; }
    _r.expires_at = clock_total();
    world_remains_update();
    con_ok("the Remains crumbled");
}

function death_dev__cmd_gold(_a) {
    if (_a.n >= 0) econ_set(_a.n);
    con_ok("carried crowns: " + string(econ_gold()));
}

function death_dev__cmd_rules(_a) {
    con_print(data_rules_summary());
    con_print("learning x" + string(data_rules_learning_mult()) + ", aggression x" + string(data_rules_aggression_mult()) + ", penalty "
        + string(round(data_rules_penalty().pct * 100)) + "% for " + string(data_rules_penalty().days) + " days");
}

function death_dev__cmd_rules_set(_a) {
    var _v = _a.value;
    if (is_string(_v) && string_digits(_v) == _v && _v != "") _v = real(_v);
    var _why = data_rules_set(_a.key, _v, true);
    if (_why != "") { con_error("rules set: " + _why); return; }
    con_ok(data_rules_summary());
    if (_a.key == "ironman" || _a.key == "difficulty") world_shrine__on_reset(undefined);        // the shrine verbs follow Ironman
}

function death_dev__cmd_taint(_a) {
    if (_a.n >= 0) stats_taint_set(_a.n, "dev");
    con_ok("taint " + string_format(stats_taint_get(), 1, 1) + " (" + stats_taint_band_id() + ")");
}

function death_dev__cmd_disguise(_a) {
    if (_a.state != "" && string_digits(_a.state) == _a.state) { stats_disguise_add("dev", real(_a.state)); _a.state = "numeric"; }       // Step 52: a bare number means `on <n>`
    if (_a.state == "numeric") { }
    else if (_a.state == "on") stats_disguise_add("dev", _a.strength);
    else if (_a.state == "off") stats_disguise_remove("dev");
    else { con_error("disguise on|off [strength]"); return; }
    con_ok("disguise " + (stats_disguise_active() ? ("on, strength " + string(stats_disguise_strength())) : "off"));
}

// =====================================================================================
// Selftests
// =====================================================================================

/// @function selftest_register_death()
function selftest_register_death() {
    selftest_register("death.penalty_table", selftest_death_penalty);
    selftest_register("death.remains_lifecycle", selftest_death_remains);
    selftest_register("death.remains_save", selftest_death_remains_save);
    selftest_register("death.shrine_persistence", selftest_death_shrines);
    selftest_register("death.rest_minutes", selftest_death_rest);
    selftest_register("rules.presets_data", selftest_rules_presets);
    selftest_register("rules.fractures_run_over", selftest_rules_fractures);
    selftest_register("rules.locks_and_save", selftest_rules_locks);
    selftest_register("taint.bands_hysteresis", selftest_taint_bands);
    selftest_register("taint.gain_decay_events", selftest_taint_gain);
    selftest_register("taint.disguise", selftest_taint_disguise);
    selftest_register("taint.save_roundtrip", selftest_taint_save);
    selftest_register("ui.death_screens", selftest_ui_death_screens);
}

/// @function selftest_death_penalty()
/// Death penalty maths per setting (1000 crowns): light 250 / normal 500 / harsh 750; days 5 / 3 / 2; small purses round down.
/// @returns {Bool}
function selftest_death_penalty() {
    var _l = actor_death_penalty_of(1000, "light"), _n = actor_death_penalty_of(1000, "normal"), _h = actor_death_penalty_of(1000, "harsh");
    assert_eq(_l.held, 250, "light holds 250"); assert_eq(_l.kept, 750, "light keeps 750"); assert_near(_l.days, 5, 0.0001, "light 5 days");
    assert_eq(_n.held, 500, "normal holds 500"); assert_eq(_n.kept, 500, "normal keeps 500"); assert_near(_n.days, 3, 0.0001, "normal 3 days");
    assert_eq(_h.held, 750, "harsh holds 750"); assert_eq(_h.kept, 250, "harsh keeps 250"); assert_near(_h.days, 2, 0.0001, "harsh 2 days");
    assert_eq(actor_death_penalty_of(0, "normal").held, 0, "no gold, no Remains");
    assert_eq(actor_death_penalty_of(1, "normal").held, 0, "floor(0.5) = 0");
    assert_eq(actor_death_penalty_of(1, "normal").kept, 1, "and it keeps its crown");
    assert_eq(actor_death_penalty_of(7, "harsh").held, 5, "floor(5.25)");
    assert_eq(world_remains_held(100, 5), 100, "pct clamped to 1");
    assert_eq(world_remains_held(-50, 0.5), 0, "negative gold");
    return true;
}

/// Runs a body with the Remains module in a private, quiet state and the purse saved / restored.
function selftest__remains_begin() {
    var _R = global.__remains;
    var _st = { rec: _R.rec, iid: _R.iid, next_id: _R.next_id, quiet: _R.quiet, gold: econ_gold(),
                created: _R.created, retrieved: _R.retrieved, expired: _R.expired, forfeited: _R.forfeited };
    if (_R.iid >= 0) { actor_interact_unregister(_R.iid); }
    _R.rec = undefined; _R.iid = -1; _R.quiet = true;
    return _st;
}

function selftest__remains_end(_st) {
    var _R = global.__remains;
    world_remains__drop("reset");
    _R.rec = _st.rec; _R.next_id = _st.next_id; _R.quiet = _st.quiet; _R.iid = -1;
    _R.created = _st.created; _R.retrieved = _st.retrieved; _R.expired = _st.expired; _R.forfeited = _st.forfeited;
    if (_R.rec != undefined) world_remains__register();
    econ_set(_st.gold);
}

/// @function selftest_death_remains()
/// Remains: created with the penalty's crowns and lifetime, one at a time (a second forfeits the first), expiry in game
/// time, retrieval through the purse (500 kept + 500 recovered = 1000).
/// @returns {Bool}
function selftest_death_remains() {
    var _st = selftest__remains_begin();
    try {
        econ_set(1000);
        var _pen = actor_death_penalty_of(econ_gold(), "normal");
        econ_spend(_pen.held, "death");
        var _r = world_remains_create("@selftest", 100, 120, _pen.held, _pen.days);
        assert_true(_r != undefined, "created");
        assert_eq(_r.gold, 500, "holds 500");
        assert_eq(econ_gold(), 500, "the hero kept 500");
        assert_eq(_r.expires_at - _r.created_at, 3 * CLOCK_DAY, "3 game days");
        assert_eq(world_remains_minutes_left(), 3 * CLOCK_DAY, "time left");
        assert_true(global.__remains.iid >= 0, "an interactable exists");
        var _id1 = _r.id;
        // a second death forfeits the first
        var _f0 = global.__remains.forfeited;
        var _r2 = world_remains_create("@selftest", 40, 40, 77, 2);
        assert_eq(global.__remains.forfeited, _f0 + 1, "the old one was forfeited");
        assert_true(_r2.id != _id1, "a new id");
        assert_eq(world_remains_get().gold, 77, "only the new one remains");
        assert_eq(actor_interact_count() >= 1, true, "its interactable");
        assert_true(world_remains_create("@selftest", 1, 1, 0, 3) == undefined, "no gold, no Remains");
        // expiry in game time
        var _e0 = global.__remains.expired;
        world_remains_get().expires_at = clock_total() + 5;
        world_remains_update();
        assert_true(world_remains_active(), "5 minutes left: still there");
        world_remains_get().expires_at = clock_total();
        world_remains_update();
        assert_true(!world_remains_active(), "expired at its time");
        assert_eq(global.__remains.expired, _e0 + 1, "counted as expired");
        assert_eq(global.__remains.iid, -1, "its interactable is gone");
        // retrieval gives the crowns back
        world_remains_create("@selftest", 10, 10, 500, 3);
        assert_eq(world_remains_retrieve(), 500, "recovered 500");
        assert_eq(econ_gold(), 1000, "500 kept + 500 recovered");
        assert_true(!world_remains_active(), "gone after retrieval");
    } finally { selftest__remains_end(_st); }
    return true;
}

/// @function selftest_death_remains_save()
/// Remains survive a save / load with their remaining time; one that expired while "offline" is dropped by the first update.
/// @returns {Bool}
function selftest_death_remains_save() {
    var _st = selftest__remains_begin();
    try {
        var _r = world_remains_create("@selftest", 160, 96, 321, 3);
        var _left = world_remains_minutes_left();
        var _d = json_parse(json_stringify(world_remains__save()));
        world_remains__drop("reset");
        assert_true(!world_remains_active(), "cleared");
        world_remains__load(_d, undefined);
        assert_true(world_remains_active(), "restored");
        var _g = world_remains_get();
        assert_eq(_g.gold, 321, "gold"); assert_eq(_g.map_id, "@selftest", "map");
        assert_near(_g.pos.x, 160, 0.001, "x"); assert_near(_g.pos.y, 96, 0.001, "y");
        assert_eq(world_remains_minutes_left(), _left, "same time left");
        world_remains_update();
        assert_true(global.__remains.iid >= 0, "the interactable is registered again by the update");
        // expired while offline: lazily dropped
        _d.rec.expires_at = clock_total() - 1;
        world_remains__load(_d, undefined);
        world_remains_update();
        assert_true(!world_remains_active(), "an expired Remains is dropped after the load");
        // a new game / an old save has none
        world_remains__load(undefined, undefined);
        assert_true(!world_remains_active(), "new game: none");
        assert_eq(global.__remains.next_id, 1, "ids restart");
    } finally { selftest__remains_end(_st); }
    return true;
}

/// @function selftest_death_shrines()
/// Shrines: activation sets the respawn point, survives a save / load, the activated list carries what Step 36 needs, dev
/// shrines are saved with their position.
/// @returns {Bool}
function selftest_death_shrines() {
    var _S = global.__shrine;
    var _keep = { act: _S.act, respawn: _S.respawn, extra: _S.extra, test_n: _S.test_n, built: _S.built };
    try {
        _S.act = {}; _S.respawn = ""; _S.extra = []; _S.test_n = 0;
        world_shrine__build();                                   // a private registry (the real rows when the world is loaded)
        var _a = world_shrine_add_test("overworld", 800, 640, "greymoor_marches");
        var _b = world_shrine_add_test("overworld", 900, 640);
        assert_eq(_a.id, "test_1", "dev id"); assert_eq(_b.id, "test_2", "second dev id");
        assert_true(!_a.activated, "not activated yet");
        assert_true(world_shrine_respawn_point() == undefined, "no respawn point yet");
        assert_true(world_shrine_activate("test_1", true), "first activation");
        assert_true(!world_shrine_activate("test_1", true), "second one is an attune");
        assert_eq(world_shrine_respawn_point().id, "test_1", "respawn point");
        world_shrine_activate("test_2", true);
        assert_eq(world_shrine_respawn_point().id, "test_2", "the latest activation is the respawn point");
        var _L = world_shrine_activated_list();
        assert_eq(array_length(_L), 2, "two activated");
        assert_true(is_string(_L[0].id) && is_string(_L[0].name) && _L[0].map_id == "overworld" && is_numeric(_L[0].pos.x) && is_string(_L[0].region), "fields for Step 36");
        var _d = json_parse(json_stringify(world_shrine__save()));
        // load into a clean state
        world_shrine__load(undefined, undefined);
        assert_true(world_shrine_respawn_point() == undefined, "new game: nothing");
        world_shrine__load(_d, undefined);
        world_shrine__build();
        assert_true(world_shrine_get("test_1").activated && world_shrine_get("test_2").activated, "activation persists");
        assert_eq(world_shrine_respawn_point().id, "test_2", "respawn point persists");
        assert_near(world_shrine_get("test_1").x, 800, 0.001, "dev shrine position persists");
        assert_eq(world_shrine_nearest("overworld", 905, 640, 50).id, "test_2", "nearest");
        assert_true(world_shrine_nearest("overworld", 5000, 5000, 50) == undefined, "none far away");
        assert_eq(world_shrine_get("test_1").tx, 50, "tile coordinates");
    } finally {
        _S.act = _keep.act; _S.respawn = _keep.respawn; _S.extra = _keep.extra; _S.test_n = _keep.test_n;
        _S.built = false;                                           // rebuilt from the real data next frame
    }
    return true;
}

/// @function selftest_death_rest()
/// Rest options: whole hours in minutes; until dawn = the minutes to the next dawn (a full day at the minute itself).
/// @returns {Bool}
function selftest_death_rest() {
    assert_eq(world_shrine_rest_minutes(1), 60, "1 h");
    assert_eq(world_shrine_rest_minutes(8), 480, "8 h");
    var _d = world_shrine_rest_minutes(-1);
    assert_true(_d >= 1 && _d <= CLOCK_DAY, "dawn within a day");
    assert_eq((clock_minute_of_day() + _d) mod CLOCK_DAY, clock_dawn_min() mod CLOCK_DAY, "it lands on the dawn minute");
    var _o = world_shrine_rest_options();
    assert_eq(array_length(_o), 3, "three hour options");
    assert_true(_o[0] < _o[1] && _o[1] < _o[2], "ascending");
    return true;
}

/// @function selftest_rules_presets()
/// game_rules.json: presets, sliders, multipliers, penalty rows, Taint bands.
/// @returns {Bool}
function selftest_rules_presets() {
    var _cfg = data_rules_cfg();
    var _n = data_rules_make(_cfg, "normal"), _h = data_rules_make(_cfg, "hard"), _c = data_rules_make(_cfg, "hardcore");
    assert_eq(_n.learning_intensity, "normal", "normal learning"); assert_eq(_n.world_aggression, "normal", "normal aggression"); assert_eq(_n.death_penalty, "normal", "normal penalty");
    assert_eq(_h.learning_intensity, "high", "hard learning"); assert_eq(_h.world_aggression, "hostile", "hard aggression"); assert_eq(_h.death_penalty, "harsh", "hard penalty");
    assert_eq(_c.learning_intensity, "high", "hardcore learning"); assert_eq(_c.death_penalty, "normal", "hardcore penalty");
    assert_eq(_n.fractures_max, 0, "normal: no fractures"); assert_eq(_h.fractures_max, 0, "hard: no fractures"); assert_eq(_c.fractures_max, 3, "hardcore: 3");
    assert_eq(data_rules_make(_cfg, "nonsense").difficulty, "normal", "unknown difficulty -> normal");
    assert_eq(array_length(data_rules_options("learning_intensity")), 5, "5 learning options");
    assert_eq(array_length(data_rules_options("world_aggression")), 3, "3 aggression options");
    assert_eq(array_length(data_rules_options("death_penalty")), 3, "3 penalty options");
    var _lm = [0, 0.5, 1, 1.5, 2], _lo = data_rules_options("learning_intensity");
    for (var _i = 0; _i < 5; _i++) assert_near(data_rules_mult_of("learning_intensity", _lo[_i]), _lm[_i], 0.0001, "learning x " + _lo[_i]);
    assert_near(data_rules_mult_of("world_aggression", "peaceful"), 0, 0.0001, "peaceful 0");
    assert_near(data_rules_mult_of("world_aggression", "normal"), 1, 0.0001, "normal 1");
    assert_near(data_rules_mult_of("world_aggression", "hostile"), 1.5, 0.0001, "hostile 1.5");
    assert_eq(data_rules_step_option("learning_intensity", "brutal", 1), "off", "slider wraps");
    assert_eq(data_rules_step_option("world_aggression", "peaceful", -1), "hostile", "slider wraps back");
    assert_near(data_rules_penalty_of("harsh").pct, 0.75, 0.0001, "harsh 75 %");
    // normalize: bad input falls back to defaults, counters are whole numbers
    var _x = data_rules_normalize(_cfg, { difficulty: "bogus", learning_intensity: "ludicrous", deaths: -4, soul_fractures: 2.7, ironman: "yes", run_over: true });
    assert_eq(_x.difficulty, "normal", "bogus difficulty"); assert_eq(_x.learning_intensity, "normal", "bogus option");
    assert_eq(_x.deaths, 0, "negative deaths"); assert_eq(_x.soul_fractures, 2, "fractions floor"); assert_true(!_x.ironman, "ironman is a strict bool"); assert_true(_x.run_over, "run_over kept");
    assert_eq(data_rules_normalize(_cfg, undefined).difficulty, "normal", "absent data");
    return true;
}

/// @function selftest_rules_fractures()
/// Hardcore: each death is a Soul Fracture, the third ends the run (event); Normal and Hard count deaths only.
/// @returns {Bool}
function selftest_rules_fractures() {
    var _R = global.__rules;
    var _keep = _R.r;
    var _cnt = { band: 0, ended: 0, frac: 0 };
    global.__st_death_cnt = _cnt;
    evt_on("soul_fracture", "selftest_death", function(_p) { global.__st_death_cnt.frac += 1; });
    evt_on("hardcore_run_ended", "selftest_death", function(_p) { global.__st_death_cnt.ended += 1; });
    try {
        _R.r = data_rules_make(_R.cfg, "hardcore");
        var _a = data_rules_record_death();
        assert_true(_a.fracture && _a.fractures == 1 && !_a.run_over, "death 1: fracture 1/3");
        var _b = data_rules_record_death();
        assert_true(_b.fracture && _b.fractures == 2 && !_b.run_over, "death 2: fracture 2/3");
        assert_true(!data_rules_run_over(), "run still on");
        var _c = data_rules_record_death();
        assert_true(_c.fracture && _c.fractures == 3 && _c.run_over, "death 3 ends the run");
        assert_true(data_rules_run_over(), "run_over set");
        assert_eq(data_rules_deaths(), 3, "3 deaths");
        assert_eq(_cnt.frac, 3, "three soul_fracture events"); assert_eq(_cnt.ended, 1, "one hardcore_run_ended");
        _R.r = data_rules_make(_R.cfg, "normal");
        for (var _i = 0; _i < 4; _i++) { var _x = data_rules_record_death(); assert_true(!_x.fracture && !_x.run_over, "normal: no fracture"); }
        assert_eq(data_rules_deaths(), 4, "normal counts deaths"); assert_eq(data_rules_fractures(), 0, "no fractures");
        _R.r = data_rules_make(_R.cfg, "hard");
        data_rules_record_death();
        assert_eq(data_rules_fractures(), 0, "hard: no fractures"); assert_eq(data_rules_deaths(), 1, "hard counts deaths");
    } finally {
        _R.r = _keep;
        evt_off_owner("selftest_death");
        global.__st_death_cnt = undefined;
    }
    return true;
}

/// @function selftest_rules_locks()
/// Locks (Hardcore sliders, mode and Ironman fixed after creation), forced dev changes, the pending model of a new game and
/// the save round trip (absent module = Normal).
/// @returns {Bool}
function selftest_rules_locks() {
    var _R = global.__rules;
    var _keep = _R.r, _pend = _R.pending;
    try {
        _R.r = data_rules_make(_R.cfg, "hardcore");
        assert_true(data_rules_set("learning_intensity", "low") != "", "Hardcore: sliders locked");
        assert_eq(data_rules_get("learning_intensity"), "high", "unchanged");
        _R.r = data_rules_make(_R.cfg, "normal");
        assert_true(data_rules_set("difficulty", "hard") != "", "the mode is fixed");
        assert_true(data_rules_set("ironman", true) != "", "Ironman is fixed");
        assert_eq(data_rules_set("death_penalty", "harsh", true), "", "forced slider change");
        assert_eq(data_rules_get("death_penalty"), "harsh", "applied");
        assert_true(data_rules_set("death_penalty", "brutal", true) != "", "unknown option refused");
        assert_true(data_rules_set("nonsense", 1, true) != "", "unknown rule refused");
        assert_eq(data_rules_set("difficulty", "hardcore", true), "", "dev mode change applies its preset");
        assert_eq(data_rules_fractures_max(), 3, "fractures_max from the preset");
        // pending model -> new game
        var _m = data_rules_make(_R.cfg, "hard");
        _m.ironman = true;
        _m.learning_intensity = "brutal";
        data_rules_set_pending(_m);
        data_rules__load(undefined, undefined);
        assert_eq(data_rules_difficulty(), "hard", "new game takes the pending difficulty");
        assert_true(data_rules_ironman(), "and Ironman");
        assert_eq(data_rules_get("learning_intensity"), "brutal", "and the sliders");
        assert_eq(data_rules_deaths(), 0, "fresh counters");
        assert_true(data_rules_pending() == undefined, "pending consumed");
        data_rules__load(undefined, undefined);
        assert_eq(data_rules_difficulty(), "normal", "no pending: Normal");
        // save round trip
        _R.r = data_rules_make(_R.cfg, "hardcore");
        _R.r.deaths = 2; _R.r.soul_fractures = 2; _R.r.ironman = true; _R.r.world_aggression = "peaceful";
        var _d = json_parse(json_stringify(data_rules__save()));
        _R.r = data_rules_make(_R.cfg, "normal");
        data_rules__load(_d, undefined);
        assert_eq(data_rules_difficulty(), "hardcore", "difficulty");
        assert_eq(data_rules_deaths(), 2, "deaths"); assert_eq(data_rules_fractures(), 2, "fractures");
        assert_true(data_rules_ironman(), "ironman"); assert_eq(data_rules_get("world_aggression"), "peaceful", "slider");
        assert_eq(data_rules_fractures_max(), 3, "fractures_max");
    } finally {
        _R.r = _keep; _R.pending = _pend;
    }
    return true;
}

/// Runs a body with the Taint module in a private state (the real state is restored).
function selftest__taint_begin() {
    var _T = global.__taint;
    var _st = { v: _T.v, band: _T.band, last: _T.last, whole: _T.whole, src: _T.src, dis_on: _T.dis_on, dis_str: _T.dis_str, gained: _T.gained, decayed: _T.decayed };
    _st.quiet = _T.quiet;
    _T.v = 0; _T.band = 0; _T.whole = 0; _T.last = -1; _T.src = []; _T.dis_on = false; _T.dis_str = 0; _T.quiet = true;
    return _st;
}

function selftest__taint_end(_st) {
    var _T = global.__taint;
    _T.v = _st.v; _T.band = _st.band; _T.last = _st.last; _T.whole = _st.whole; _T.src = _st.src; _T.dis_on = _st.dis_on; _T.dis_str = _st.dis_str;
    _T.gained = _st.gained; _T.decayed = _st.decayed; _T.quiet = _st.quiet;
    evt_off_owner("selftest_taint");
    global.__st_taint_cnt = undefined;
}

/// @function selftest_taint_bands()
/// Bands with hysteresis 3: 24 -> +4 = tainted; 49 -> +4 = marked; 74 -> +4 = defiled; 80 stays defiled at 73, drops to marked at 71.
/// @returns {Bool}
function selftest_taint_bands() {
    var _st = selftest__taint_begin();
    try {
        var _m = global.__taint.mins, _h = global.__taint.hyst;
        assert_eq(array_length(_m), 4, "four bands"); assert_eq(_h, 3, "hysteresis 3");
        assert_eq(stats_taint_band_next(24, 0, 3, _m), 0, "24 is clean");
        assert_eq(stats_taint_band_next(25, 0, 3, _m), 1, "25 is tainted");
        assert_eq(stats_taint_band_next(75, 0, 3, _m), 3, "a jump over bands");
        assert_eq(stats_taint_band_next(73, 3, 3, _m), 3, "73 stays defiled");
        assert_eq(stats_taint_band_next(72, 3, 3, _m), 3, "72 stays defiled");
        assert_eq(stats_taint_band_next(71, 3, 3, _m), 2, "71 drops to marked");
        assert_eq(stats_taint_band_next(0, 3, 3, _m), 0, "and all the way down");
        assert_eq(stats_taint_band_next(23, 1, 3, _m), 1, "23 stays tainted (>= 22)");
        assert_eq(stats_taint_band_next(21.9, 1, 3, _m), 0, "21.9 is clean again");
        // live module
        stats_taint_set(24, "test");
        assert_eq(stats_taint_band(), 0, "clean at 24");
        stats_taint_add(4, "test");
        assert_eq(stats_taint_band(), 1, "tainted at 28");
        stats_taint_set(49, "test"); stats_taint_add(4, "test");
        assert_eq(stats_taint_band(), 2, "marked at 53");
        stats_taint_set(74, "test"); stats_taint_add(4, "test");
        assert_eq(stats_taint_band(), 3, "defiled at 78");
        assert_eq(stats_taint_band_id(), "defiled", "band id");
        stats_taint_set(80, "test"); stats_taint_set(73, "test");
        assert_eq(stats_taint_band(), 3, "73 stays defiled");
        stats_taint_set(71, "test");
        assert_eq(stats_taint_band(), 2, "71 drops to marked");
        stats_taint_set(250, "test");
        assert_near(stats_taint_get(), 100, 0.0001, "clamped to 100");
        stats_taint_set(-5, "test");
        assert_near(stats_taint_get(), 0, 0.0001, "clamped to 0");
    } finally { selftest__taint_end(_st); }
    return true;
}

/// @function selftest_taint_gain()
/// Gain (the spell row's taint, 0.5 x tier cost for a summon), decay 1.5 per game hour, and the events
/// (`taint_changed` only on whole-number steps, `taint_band_changed` on a band change).
/// @returns {Bool}
function selftest_taint_gain() {
    var _st = selftest__taint_begin();
    var _cnt = { whole: 0, band: 0 };
    global.__st_taint_cnt = _cnt;
    evt_on("taint_changed", "selftest_taint", function(_p) { global.__st_taint_cnt.whole += 1; });
    evt_on("taint_band_changed", "selftest_taint", function(_p) { global.__st_taint_cnt.band += 1; });
    try {
        assert_eq(spell_taint("raise_dead"), 4, "Raise Dead carries 4 taint");
        assert_eq(spell_taint("no_such_spell"), 0, "unknown spell");
        stats_taint__on_cast({ actor_id: actor_player_aid(), spell_id: "raise_dead", level: 1, reason: "" });
        assert_near(stats_taint_get(), 4 * stats_taint__mult("taint_gain_mult"), 0.0001, "the cast adds the spell's taint");
        stats_taint_set(0, "test");
        stats_taint__on_cast({ actor_id: 99999, spell_id: "raise_dead", level: 1, reason: "" });
        assert_near(stats_taint_get(), 0, 0.0001, "a cast by someone else adds nothing");
        stats_taint__on_summon({ tier_cost: 2 });
        assert_near(stats_taint_get(), 2 * 0.5 * stats_taint__mult("taint_gain_mult"), 0.0001, "a summon adds 0.5 x its tier cost");
        // decay
        assert_near(stats_taint_decay_amount(1.5, 1, 60), 1.5, 0.0001, "1.5 per game hour");
        assert_near(stats_taint_decay_amount(1.5, 0.5, 120), 1.5, 0.0001, "x the decay stat, over 2 hours");
        assert_near(stats_taint_decay_amount(1.5, 1, 0), 0, 0.0001, "no time, no decay");
        var _T = global.__taint;
        _T.v = 50; _T.whole = 50; _T.band = 2;
        _T.last = clock_total() - 180;                        // 3 game hours "ago"
        stats_taint_update();
        assert_near(stats_taint_get(), 50 - 4.5 * stats_taint__mult("taint_decay_mult"), 0.001, "3 hours decay 4.5");
        // events: whole numbers only
        stats_taint_set(10, "test");
        _cnt.whole = 0; _cnt.band = 0;
        var _w0 = _cnt.whole;
        stats_taint_set(10.4, "test");
        assert_eq(_cnt.whole, _w0, "a fraction below the next whole number emits nothing");
        stats_taint_set(11.2, "test");
        assert_eq(_cnt.whole, _w0 + 1, "a whole-number step emits taint_changed");
        stats_taint_set(26, "test");
        assert_eq(_cnt.band, 1, "crossing 25 emits taint_band_changed once");
        stats_taint_set(27, "test");
        assert_eq(_cnt.band, 1, "no second one inside the band");
    } finally { selftest__taint_end(_st); }
    return true;
}

/// @function selftest_taint_disguise()
/// Disguise: sources with strength and expiry, active while any source > 0, strength = the maximum, a cap, events.
/// @returns {Bool}
function selftest_taint_disguise() {
    var _st = selftest__taint_begin();
    var _cnt = { n: 0 };
    global.__st_taint_cnt = _cnt;
    evt_on("disguise_changed", "selftest_taint", function(_p) { global.__st_taint_cnt.n += 1; });
    try {
        assert_true(!stats_disguise_active(), "none at first");
        stats_disguise_add("a", 30);
        assert_true(stats_disguise_active(), "active with a source");
        assert_eq(stats_disguise_strength(), 30, "strength 30");
        stats_disguise_add("b", 60);
        assert_eq(stats_disguise_strength(), 60, "the maximum");
        stats_disguise_add("b", 20);
        assert_eq(stats_disguise_strength(), 30, "replaced by id: back to a's 30");
        stats_disguise_add("c", 80, 10);
        assert_eq(stats_disguise_strength(), 80, "an expiring source");
        stats_disguise__expire(clock_total() + 11);
        assert_eq(stats_disguise_strength(), 30, "expired after 10 game minutes");
        assert_true(stats_disguise_remove("a") && stats_disguise_remove("b"), "removed");
        assert_true(!stats_disguise_active(), "inactive again");
        assert_true(!stats_disguise_remove("zzz"), "unknown id");
        stats_disguise_add("z", 0);
        assert_true(!stats_disguise_active(), "strength 0 is not a disguise");
        assert_true(_cnt.n >= 6, "disguise_changed fired on every change");
        stats_disguise_clear();
        var _ok = 0;
        for (var _i = 0; _i < 20; _i++) if (stats_disguise_add("s" + string(_i), 10)) _ok += 1;
        assert_eq(_ok, global.__taint.dmax, "capped at the maximum number of sources");
    } finally { selftest__taint_end(_st); }
    return true;
}

/// @function selftest_taint_save()
/// Taint + Disguise save round trip (through JSON); an absent module = clean.
/// @returns {Bool}
function selftest_taint_save() {
    var _st = selftest__taint_begin();
    try {
        stats_taint_set(62.5, "test");
        stats_disguise_add("mask", 45);
        stats_disguise_add("fog", 20, 90);
        var _d = json_parse(json_stringify(stats_taint__save()));
        stats_taint__load(undefined, undefined);
        assert_near(stats_taint_get(), 0, 0.0001, "new game: clean");
        assert_true(!stats_disguise_active(), "and no disguise");
        stats_taint__load(_d, undefined);
        assert_near(stats_taint_get(), 62.5, 0.0001, "value");
        assert_eq(stats_taint_band(), 2, "band");
        assert_eq(stats_disguise_strength(), 45, "disguise strength");
        assert_eq(array_length(stats_disguise_sources()), 2, "both sources");
        assert_true(stats_disguise_sources()[1].expires_at > clock_total(), "expiry kept");
        var _bad = { value: "high", band: 99, disguise: [{ id: 5 }, { id: "ok", strength: 999 }] };
        stats_taint__load(_bad, undefined);
        assert_near(stats_taint_get(), 0, 0.0001, "a bad value falls back to 0");
        assert_eq(stats_disguise_strength(), 100, "strength clamped to 100, a bad source skipped");
    } finally { selftest__taint_end(_st); }
    return true;
}

/// @function selftest_ui_death_screens()
/// The screens of this step fit and reach every control at 640x360 and 1440x810 (death with / without Ironman, run over,
/// Rest, Rules in both modes) and free their widgets; the Rules panel model follows the preset cycler.
/// @returns {Bool}
function selftest_ui_death_screens() {
    var _alive0 = global.__ui.widgets_alive;
    var _info = { region: "Greymoor Marches", shrine: "Test Shrine 1", has_shrine: true, gold_lost: 500, remains: undefined, deaths: 3,
                  fracture: true, fractures: 2, fractures_max: 3, run_over: false, remains_here: true, remains_days: 3 };
    var _m = data_rules_default_model();
    var _screens = [];
    var _d = ui_death_screen(); _d.data.info = _info; array_push(_screens, _d);
    var _o = ui_run_over_screen(); _o.data.info = _info; array_push(_screens, _o);
    array_push(_screens, ui_rest_screen("shrine_01"));
    array_push(_screens, ui_rules_screen(_m, "create"));
    array_push(_screens, ui_rules_screen(undefined, "game"));
    var _sizes = [[640, 360], [1440, 810]];
    for (var _s = 0; _s < array_length(_screens); _s++) {
        var _S = _screens[_s];
        _S.on_push(_S);
        for (var _k = 0; _k < array_length(_sizes); _k++) {
            var _gw = _sizes[_k][0], _gh = _sizes[_k][1];
            _S.dirty = true;
            ui__layout_screen(_S, _gw, _gh);
            var _at = _S.name + " at " + string(_gw) + "x" + string(_gh);
            selftest__hud_bounds(_S.root, _gw, _gh, _at);
            selftest__hud_reach(_S, _at);
        }
        if (_S.name == "rules" && _S.data.create) {
            ui_rules__step_diff(_S, 1);
            assert_eq(_m.difficulty, "hard", "the preset cycler steps the model");
            assert_eq(_m.death_penalty, "harsh", "and applies the preset");
            ui_rules__step_diff(_S, 1);
            assert_eq(_m.fractures_max, 3, "hardcore: 3 fractures");
            ui_rules__step_iron(_S);
            assert_true(_m.ironman, "the Ironman toggle");
            ui_rules__step_slider(_S, { id: "learning_intensity" }, 1);
            assert_eq(_m.learning_intensity, "brutal", "a slider steps");
            assert_true(string_pos("Hardcore", ui_rules_text(_m)) > 0 && string_pos("Ironman", ui_rules_text(_m)) > 0, "the button text names the mode");
        }
        ui__free_tree(_S.root);
    }
    assert_eq(global.__ui.widgets_alive, _alive0, "widgets freed");
    return true;
}
