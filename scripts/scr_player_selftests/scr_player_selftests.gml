// scr_player_selftests (IDE folder Actors) — Step 16 selftests. The controller tests drive actor_pc_step with
// synthetic input structs (no keyboard, no live hero); the interaction tests use the pure scoring / pick functions,
// a private test map (selftest__nav_map, Step 13) and a private map id, and restore the live interaction state.
// Docs: docs/systems/player.md, docs/systems/interaction.md.

/// @function selftest_register_player()
function selftest_register_player() {
    selftest_register("player.speed_table", selftest_player_speed_table);
    selftest_register("player.diagonal", selftest_player_diagonal);
    selftest_register("player.stick_scaling", selftest_player_stick_scaling);
    selftest_register("player.dodge_timing", selftest_player_dodge_timing);
    selftest_register("player.iframes", selftest_player_iframes);
    selftest_register("player.stamina", selftest_player_stamina);
    selftest_register("player.facing", selftest_player_facing);
    selftest_register("interact.scoring", selftest_interact_scoring);
    selftest_register("interact.wall_rejection", selftest_interact_wall_rejection);
    selftest_register("interact.hysteresis", selftest_interact_hysteresis);
    selftest_register("interact.registry", selftest_interact_registry);
}

/// Fresh control struct with the design numbers (balance defaults, sprint off).
function selftest__pc() {
    var _cfg = actor_pc_cfg({});
    return actor_pc_create(_cfg);
}

/// Runs n frames with the given input; integrates the position. Returns [x, y].
function selftest__pc_run(_C, _I, _n, _pos) {
    for (var _f = 0; _f < _n; _f++) {
        actor_pc_step(_C, _I, _pos[0], _pos[1], 1);
        _pos[@ 0] += _C.vx * DT;
        _pos[@ 1] += _C.vy * DT;
    }
    return _pos;
}

function selftest_player_speed_table() {
    var _C = selftest__pc();
    var _I = actor_pc_input_create();
    _I.mx = 1;
    // acceleration: full 80 px/s within 4 frames, not before frame 4
    var _v = [];
    for (var _f = 0; _f < 4; _f++) { actor_pc_step(_C, _I, 0, 0, 1); array_push(_v, _C.vx); }
    assert_true(_v[2] < 80 - 0.01, "not at full speed on frame 3 (" + string(_v[2]) + ")");
    assert_near(_v[3], 80, 0.001, "full speed on frame 4");
    // 10 s of walking east: 800 +/- 10 px (acceptance 1)
    var _C2 = selftest__pc();
    var _p = selftest__pc_run(_C2, _I, 600, [0, 0]);
    assert_true(abs(_p[0] - 800) <= 10, "10 s = 800 +/- 10 px (got " + string(_p[0]) + ")");
    assert_near(_p[1], 0, 0.0001, "no drift");
    // stop within 3 frames
    _I.mx = 0;
    var _frames = 0;
    while (_C2.vx > 0 && _frames < 10) { actor_pc_step(_C2, _I, 0, 0, 1); _frames += 1; }
    assert_true(_frames <= 3, "stops within 3 frames (" + string(_frames) + ")");
    // speed multiplier from the stats hook (Step 18 Agility): x1.25 -> 100 px/s
    var _C3 = selftest__pc();
    _I.mx = 1;
    for (var _g = 0; _g < 10; _g++) actor_pc_step(_C3, _I, 0, 0, 1.25);
    assert_near(_C3.vx, 100, 0.001, "speed multiplier");
    return true;
}

function selftest_player_diagonal() {
    // keyboard diagonals arrive normalised (0.7071 each) and raw (1, 1) inputs are clamped: speed stays 80
    var _ins = [[INPUT_DIAG, INPUT_DIAG], [1, 1], [-1, 1], [0.9, -0.9]];
    for (var _i = 0; _i < array_length(_ins); _i++) {
        var _C = selftest__pc();
        var _I = actor_pc_input_create();
        _I.mx = _ins[_i][0];
        _I.my = _ins[_i][1];
        for (var _f = 0; _f < 10; _f++) actor_pc_step(_C, _I, 0, 0, 1);
        var _s = point_distance(0, 0, _C.vx, _C.vy);
        assert_near(_s, 80, 0.05, "diagonal " + string(_i) + " speed = straight speed (got " + string(_s) + ")");
    }
    return true;
}

function selftest_player_stick_scaling() {
    var _mags = [0.25, 0.5, 0.75, 1];
    for (var _i = 0; _i < array_length(_mags); _i++) {
        var _C = selftest__pc();
        var _I = actor_pc_input_create();
        _I.mx = _mags[_i] * dcos(30);
        _I.my = -_mags[_i] * dsin(30);
        for (var _f = 0; _f < 10; _f++) actor_pc_step(_C, _I, 0, 0, 1);
        var _s = point_distance(0, 0, _C.vx, _C.vy);
        assert_near(_s, 80 * _mags[_i], 0.05, "stick " + string(_mags[_i]) + " -> " + string(80 * _mags[_i]) + " px/s (got " + string(_s) + ")");
    }
    return true;
}

function selftest_player_dodge_timing() {
    // the hero's dodge clip is 4 frames @ 12 fps = 1/3 s
    var _D = actor_def("hero");
    if (_D != undefined && _D.layered) {
        var _ci = _D.clip[ActorState.DODGE];
        assert_eq(_D.clip_name[ActorState.DODGE], "dodge_roll", "hero dodge state uses dodge_roll");
        assert_near(anim_clip_frames(_D.rig, _ci) / max(1, anim_clip_fps(_D.rig, _ci)), 1 / 3, 0.001, "roll length = clip length");
    }
    var _C = selftest__pc();
    _C.dodge_dur = 1 / 3;
    _C.face = ActorFacing.RIGHT;
    var _I = actor_pc_input_create();
    _I.dodge = true;                          // standing still: roll along the facing
    actor_pc_step(_C, _I, 0, 0, 1);
    assert_true(_C.dodge_started && _C.consume_dodge, "roll starts and consumes the press");
    assert_near(_C.stam, 80, 0.001, "costs 20 stamina");
    var _x = _C.vx * DT, _y = _C.vy * DT;
    var _frames = 1;
    var _last_v = _C.vx;
    var _eased = true;
    _I.dodge = false;
    while (_C.dodging && _frames < 60) {
        actor_pc_step(_C, _I, 0, 0, 1);
        if (_C.dodging && _C.vx > _last_v + 0.001) _eased = false;
        _last_v = _C.vx;
        _x += _C.vx * DT;
        _y += _C.vy * DT;
        _frames += 1;
    }
    assert_eq(_frames, 20, "roll lasts 20 frames (0.33 s)");
    assert_near(_x, 48, 0.01, "48 px travel");
    assert_near(_y, 0, 0.0001, "along the facing");
    assert_true(_eased, "ease-out: speed never rises during the roll");
    // cooldown 0.15 s: a buffered press waits (not consumed), then rolls
    _I.dodge = true;
    var _wait = 0;
    actor_pc_step(_C, _I, 0, 0, 1);
    while (!_C.dodge_started && _wait < 30) {
        assert_true(!_C.consume_dodge, "a buffered press is kept during the cooldown");
        _wait += 1;
        actor_pc_step(_C, _I, 0, 0, 1);
    }
    assert_true(_C.dodge_started, "rolls after the cooldown");
    assert_true(_wait >= 7 && _wait <= 9, "cooldown ~0.15 s (" + string(_wait + 1) + " frames)");
    // direction = movement input when moving
    var _C2 = selftest__pc();
    var _I2 = actor_pc_input_create();
    _I2.mx = 0;
    _I2.my = -1;
    _I2.dodge = true;
    actor_pc_step(_C2, _I2, 0, 0, 1);
    assert_true(_C2.vy < 0 && abs(_C2.vx) < 0.001, "rolls toward the movement input");
    // stunned / rooted: no roll
    var _C3 = selftest__pc();
    var _I3 = actor_pc_input_create();
    _I3.dodge = true;
    _I3.stunned = true;
    actor_pc_step(_C3, _I3, 0, 0, 1);
    assert_true(!_C3.dodging, "no roll while stunned");
    return true;
}

function selftest_player_iframes() {
    var _C = selftest__pc();
    _C.dodge_dur = 1 / 3;
    var _I = actor_pc_input_create();
    _I.dodge = true;
    var _el = 0;
    var _on = 0, _began = 0;
    for (var _f = 0; _f < 40; _f++) {
        actor_pc_step(_C, _I, 0, 0, 1);
        _I.dodge = false;
        var _want = (_f < 20) && (_el >= 0.05 - 0.0001) && (_el < 0.25 - 0.0001);
        assert_eq(_C.iframe, _want, "frame " + string(_f) + " (t " + string_format(_el, 1, 3) + " s): i-frame " + string(_want));
        if (_C.iframe) _on += 1;
        if (_C.iframe_began) _began += 1;
        _el += DT;
    }
    assert_eq(_on, 12, "12 immune frames (0.05..0.25 s)");
    assert_eq(_began, 1, "one start edge");
    // the actor-side timer: set at the edge for 0.2 s, counts down in the detailed tick (12 ticks)
    var _a = { invuln_t: 0 };
    actor_set_invuln(_a, 0.25 - 0.05 - 0.0001);
    var _ticks = 0;
    while (actor_is_invuln(_a) && _ticks < 60) { _a.invuln_t = max(0, _a.invuln_t - DT); _ticks += 1; }
    assert_eq(_ticks, 12, "actor invulnerability lasts 12 frames");
    actor_set_invuln(_a, 0.1);
    actor_set_invuln(_a, 0.05);
    assert_near(_a.invuln_t, 0.1, 0.0001, "a shorter call never shortens it");
    return true;
}

function selftest_player_stamina() {
    var _C = selftest__pc();
    var _I = actor_pc_input_create();
    _C.stam = 19;
    _I.dodge = true;
    actor_pc_step(_C, _I, 0, 0, 1);
    assert_true(!_C.dodging && _C.refused && _C.consume_dodge, "refused below 20 stamina (press consumed, feedback flag)");
    // regen: nothing during the first 0.8 s after use, then 20/s
    _C.stam = 50;
    _C.stam_idle = 0;
    _I.dodge = false;
    for (var _f = 0; _f < 47; _f++) actor_pc_step(_C, _I, 0, 0, 1);
    assert_near(_C.stam, 50, 0.0001, "no regen before 0.8 s");
    for (var _g = 0; _g < 60; _g++) actor_pc_step(_C, _I, 0, 0, 1);
    assert_true(_C.stam > 68 && _C.stam < 71, "~20 per second after the delay (" + string(_C.stam) + ")");
    for (var _h = 0; _h < 600; _h++) actor_pc_step(_C, _I, 0, 0, 1);
    assert_near(_C.stam, 100, 0.0001, "capped at max");
    // a roll resets the delay
    _I.dodge = true;
    actor_pc_step(_C, _I, 0, 0, 1);
    assert_near(_C.stam, 80, 0.0001, "roll cost");
    // sprint is off by default (balance player.sprint_enabled = false)
    var _C2 = selftest__pc();
    var _I2 = actor_pc_input_create();
    _I2.mx = 1;
    _I2.sprint = true;
    for (var _k = 0; _k < 10; _k++) actor_pc_step(_C2, _I2, 0, 0, 1);
    assert_near(_C2.vx, 80, 0.001, "sprint disabled: walk speed");
    _C2.cfg.sprint_on = true;
    for (var _m = 0; _m < 10; _m++) actor_pc_step(_C2, _I2, 0, 0, 1);
    assert_near(_C2.vx, 120, 0.001, "sprint enabled: x1.5");
    assert_true(_C2.stam < 100, "sprint drains stamina");
    return true;
}

function selftest_player_facing() {
    // hysteresis: 50 deg from RIGHT stays RIGHT (45 + 10), 60 deg switches to UP
    assert_eq(actor_pc_face_of(50, ActorFacing.RIGHT, 10), ActorFacing.RIGHT, "50 deg keeps right");
    assert_eq(actor_pc_face_of(60, ActorFacing.RIGHT, 10), ActorFacing.UP, "60 deg turns up");
    assert_eq(actor_pc_face_of(-40, ActorFacing.DOWN, 10), ActorFacing.DOWN, "-40 deg (50 from down) keeps down");
    assert_eq(actor_pc_face_of(-20, ActorFacing.DOWN, 10), ActorFacing.RIGHT, "-20 deg from down -> right");
    assert_eq(actor_pc_face_of(180, ActorFacing.UP, 10), ActorFacing.LEFT, "180 -> left");
    // mouse aim wins over movement: walking right while the cursor is left -> faces left (walks backwards)
    var _C = selftest__pc();
    var _I = actor_pc_input_create();
    _I.mx = 1;
    _I.mouse_recent = true;
    _I.ptr_x = -100;
    _I.ptr_y = -8;
    for (var _f = 0; _f < 5; _f++) actor_pc_step(_C, _I, 0, 0, 1);
    assert_eq(_C.face, ActorFacing.LEFT, "faces the cursor while walking away");
    assert_near(_C.aim, 180, 0.001, "aim angle toward the cursor (origin at chest height)");
    assert_true(_C.vx > 79, "still walks right");
    // right stick wins over the mouse
    _I.stick_x = 0;
    _I.stick_y = 1;
    actor_pc_step(_C, _I, 0, 0, 1);
    assert_eq(_C.face, ActorFacing.DOWN, "right stick aims");
    assert_eq(_C.aim_src, PcAim.STICK, "aim source stick");
    // no aim input: faces the movement, keeps it when idle
    _I.stick_y = 0;
    _I.mouse_recent = false;
    _I.mx = 0;
    _I.my = -1;
    actor_pc_step(_C, _I, 0, 0, 1);
    assert_eq(_C.face, ActorFacing.UP, "faces the movement");
    _I.my = 0;
    for (var _g = 0; _g < 5; _g++) actor_pc_step(_C, _I, 0, 0, 1);
    assert_eq(_C.face, ActorFacing.UP, "keeps the facing when idle");
    return true;
}

// =====================================================================================
// Interaction
// =====================================================================================

function selftest_interact_scoring() {
    assert_eq(actor_interact_score(0, 10), -10, "score = priority x 16 - distance");
    assert_eq(actor_interact_score(2, 20), 12, "priority 2 at 20 px");
    // a nearer low-priority target loses to a farther high-priority one
    var _ids = [5, 3, 9];
    var _sc = [actor_interact_score(0, 4), actor_interact_score(1, 18), -infinity];
    assert_eq(actor_interact_pick(3, _ids, _sc, -1, 0.15), 3, "priority beats 14 px of distance");
    // equal scores -> lowest id
    var _ids2 = [7, 2, 4];
    var _sc2 = [-10, -10, -10];
    assert_eq(actor_interact_pick(3, _ids2, _sc2, -1, 0.15), 2, "ties -> lowest id");
    // no candidates
    assert_eq(actor_interact_pick(0, _ids2, _sc2, -1, 0.15), -1, "no candidate -> -1");
    var _sc3 = [-infinity, -infinity, -infinity];
    assert_eq(actor_interact_pick(3, _ids2, _sc3, 2, 0.15), -1, "all rejected -> -1 (current dropped)");
    return true;
}

function selftest_interact_hysteresis() {
    var _ids = [1, 2];
    // current 1 at -20; 2 at -18 is better by 2 < 0.15 x 20 = 3 -> keep 1
    assert_eq(actor_interact_pick(2, _ids, [-20, -18], 1, 0.15), 1, "kept unless beaten by >= 15 %");
    // 2 at -16 beats it by 4 >= 3 -> switch
    assert_eq(actor_interact_pick(2, _ids, [-20, -16], 1, 0.15), 2, "switches when beaten by >= 15 %");
    // small scores use a 16-point floor: -2 vs -1 keeps (1 < 2.4)
    assert_eq(actor_interact_pick(2, _ids, [-2, -1], 1, 0.15), 1, "floor of 16 points for scores near 0");
    // the current target no longer a candidate -> best
    assert_eq(actor_interact_pick(2, _ids, [-infinity, -30], 1, 0.15), 2, "current rejected -> best");
    return true;
}

function selftest_interact_wall_rejection() {
    // 16x16 grass test map, cliff column at x = 8 (px 128..143) from y = 2 to 13
    var _c = selftest__nav_cells(16, 16, 0);
    for (var _y = 2; _y <= 13; _y++) _c[_y * 16 + 8] = 3;
    var _M = selftest__nav_map(16, 16, _c);
    var _map = "@selftest_interact";
    var _ids = [];
    try {
        // a sign right behind the wall, range 40
        var _iid = actor_interact_register(InteractKind.SIGN, _map, 9 * 16 + 8, 8 * 16 + 8, [actor_interact_verb("read", "interact.verb.read", "sign")],
            { owner: "selftest", range_px: 40 });
        array_push(_ids, _iid);
        var _I = actor_interact_get(_iid);
        // west of the wall (centre 7 px from its face), facing east: in range (~29 px) but LOS blocked
        assert_eq(actor_interact_eval(_I, _M, 7 * 16 + 9, 8 * 16 + 8, 0, 0), -infinity, "wall blocks the sign from the wrong side");
        // east side, facing west: visible
        var _s = actor_interact_eval(_I, _M, 11 * 16 + 8, 8 * 16 + 8, 180, 180);
        assert_true(_s != -infinity, "visible from the open side (" + string(_s) + ")");
        // east side but facing away (east): outside the 80 deg cone
        assert_eq(actor_interact_eval(_I, _M, 11 * 16 + 8, 8 * 16 + 8, 0, 0), -infinity, "behind the actor -> rejected");
        // within 10 px: the cone does not matter
        assert_true(actor_interact_eval(_I, _M, 9 * 16 + 8 + 9, 8 * 16 + 8, 0, 0) != -infinity, "<= 10 px away: any facing");
        // out of range
        assert_eq(actor_interact_eval(_I, _M, 14 * 16 + 8, 8 * 16 + 8, 180, 180), -infinity, "out of range");
        // disabled
        actor_interact_set_enabled(_iid, false);
        assert_eq(actor_interact_eval(_I, _M, 11 * 16 + 8, 8 * 16 + 8, 180, 180), -infinity, "disabled -> rejected");
        actor_interact_set_enabled(_iid, true);
        // a target standing in a solid tile (closed door): its own tile is ignored by the ray
        var _iid2 = actor_interact_register(InteractKind.DOOR, _map, 8 * 16 + 8, 5 * 16 + 8, [actor_interact_verb("door", "interact.verb.open", "door")],
            { owner: "selftest" });
        array_push(_ids, _iid2);
        assert_true(actor_interact_eval(actor_interact_get(_iid2), _M, 7 * 16 + 4, 5 * 16 + 8, 0, 0) != -infinity, "own solid tile ignored");
        // raw ray checks
        assert_true(nav_los_tiles(_M, 20, 20, 100, 20, 1, 0, 0, 0), "open ground: clear");
        assert_true(!nav_los_tiles(_M, 100, 100, 180, 100, 1, 0, 0, 0), "through the cliff: blocked");
    } finally {
        for (var _i = 0; _i < array_length(_ids); _i++) actor_interact_unregister(_ids[_i]);
        map_destroy(_M);
    }
    return true;
}

function selftest_interact_registry() {
    var _G = global.__interact;
    var _n0 = actor_interact_count();
    var _map = "@selftest_interact";
    var _saved_msg = _G.msg, _saved_t = _G.msg_t, _saved_fired = _G.fired;
    var _got = [0];
    evt_on("interact_done", "selftest_interact", method({ got: _got }, function(_p) { got[@ 0] = _p.interactable_id; }));
    try {
        var _a = actor_interact_register(InteractKind.GENERIC, _map, 100, 100, [actor_interact_verb("x", "interact.verb.use", "selftest_no_such_handler")], { owner: "selftest" });
        var _b = actor_interact_register(InteractKind.GENERIC, _map, 100, 100, [], { owner: "selftest" });
        var _c = actor_interact_register(InteractKind.GENERIC, _map, 300, 100, [], { owner: "selftest_other" });
        assert_true(_b > _a && _c > _b, "ids increase");
        assert_eq(actor_interact_count(), _n0 + 3, "count");
        // moving between cells keeps the index consistent
        actor_interact_set_pos(_a, 1000, 1000);
        assert_eq(actor_interact_get(_a).pos_x, 1000, "moved");
        // unknown handler: logged once, no crash, interact_done still emitted
        log_set_expected(true);
        actor_interact__fire(actor_interact_get(_a), actor_interact_get(_a).verbs[0], { aid: 77 });
        log_set_expected(false);
        assert_eq(_got[0], _a, "interact_done carries the interactable id");
        assert_true(actor_interact_get(_a).verbs[0].cd_until >= _G.ticks, "cooldown stamped");
        assert_eq(actor_interact_unregister_owner("selftest"), 2, "unregister_owner removes 2");
        assert_eq(actor_interact_get(_a), undefined, "gone");
        actor_interact_unregister(_c);
        actor_interact_unregister(_c);                       // twice: ignored
        assert_eq(actor_interact_count(), _n0, "back to the start count");
        // the cell bucket was removed with its last member
        var _R = _G.maps[$ _map];
        assert_eq(ds_map_size(_R.cells), 0, "empty cells dropped");
    } finally {
        log_set_expected(false);
        evt_off("interact_done", "selftest_interact");
        actor_interact_unregister_owner("selftest");
        actor_interact_unregister_owner("selftest_other");
        _G.msg = _saved_msg;
        _G.msg_t = _saved_t;
        _G.fired = _saved_fired;
    }
    return true;
}
