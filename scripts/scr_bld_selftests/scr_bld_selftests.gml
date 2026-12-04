// scr_bld_selftests (IDE folder World) — Step 09 selftests of the structure runtime. Run: `selftest bld`.
// Every test stashes the live bld state (registry of the attached map, pending records, door animations, tracked
// point, id generator), works on its own small grass_lush map and restores everything (counters must not move).
// bld.plan_parity pins the GML stamp rules to tools/structure_defs.py: after changing either side, run
// `python tools/structure_defs.py` and paste the printed rows into selftest_bld_plan_parity.

/// @function selftest_register_bld()
/// @description Registers the Step 09 selftests (obj_game DEBUG block).
function selftest_register_bld() {
    selftest_register("bld.compile_all", selftest_bld_compile_all);
    selftest_register("bld.place_remove", selftest_bld_place_remove);
    selftest_register("bld.reasons", selftest_bld_reasons);
    selftest_register("bld.clear_clutter", selftest_bld_clear_clutter);
    selftest_register("bld.doors", selftest_bld_doors);
    selftest_register("bld.roof_fade", selftest_bld_roof_fade);
    selftest_register("bld.ruin_burn", selftest_bld_ruin_burn);
    selftest_register("bld.lights", selftest_bld_lights);
    selftest_register("bld.delta_log", selftest_bld_delta_log);
    selftest_register("bld.save_roundtrip", selftest_bld_save_roundtrip);
    selftest_register("bld.plan_parity", selftest_bld_plan_parity);
    selftest_register("bld.block_parity", selftest_bld_block_parity);
}

// ------------------------------------------------------------------------------------- helpers

/// Takes the live bld state aside (no registry, no pending, no animations). Also used by the save selftests
/// (world_delta load replaces the structures). @returns {Struct} for selftest__bld_unstash
function selftest__bld_stash() {
    var _G = global.__bld;
    var _s = { R: _G.R, pending: _G.pending, anim_n: _G.anim_n, anim_i: array_create(BLD_ANIM_MAX, undefined),
               anim_d: array_create(BLD_ANIM_MAX, 0), tracked_on: _G.tracked_on, tracked_x: _G.tracked_x,
               tracked_y: _G.tracked_y, next_id: global.idgen.next_id, vis_n: _G.vis_n };
    array_copy(_s.anim_i, 0, _G.anim_i, 0, BLD_ANIM_MAX);
    array_copy(_s.anim_d, 0, _G.anim_d, 0, BLD_ANIM_MAX);
    _G.R = undefined;
    _G.pending = undefined;
    _G.anim_n = 0;
    _G.vis_n = 0;
    _G.tracked_on = false;
    return _s;
}

/// Frees whatever a test left (registry) and puts the live state back.
function selftest__bld_unstash(_s) {
    var _G = global.__bld;
    if (_G.R != undefined) bld__reg_destroy(_G.R);
    _G.R = _s.R;
    _G.pending = _s.pending;
    array_copy(_G.anim_i, 0, _s.anim_i, 0, BLD_ANIM_MAX);
    array_copy(_G.anim_d, 0, _s.anim_d, 0, BLD_ANIM_MAX);
    _G.anim_n = _s.anim_n;
    _G.vis_n = _s.vis_n;
    for (var _k = _G.vis_n; _k < BLD_VIS_MAX; _k++) _G.vis[_k] = undefined;
    _G.tracked_on = _s.tracked_on;
    _G.tracked_x = _s.tracked_x;
    _G.tracked_y = _s.tracked_y;
    global.idgen.next_id = _s.next_id;
    _G.last_reason = "";
}

/// Stash + a w×h grass_lush map with a fresh registry attached. @returns {Struct} {s, M}
function selftest__bld_begin(_w = 64, _h = 64) {
    var _s = selftest__bld_stash();
    var _M = selftest__map_make(_w, _h, "grass_lush");
    global.__bld.R = bld__reg_create(_M);
    return { s: _s, M: _M };
}

function selftest__bld_end(_T) {
    selftest__bld_unstash(_T.s);
    evt_off_owner("selftest_bld");
    map_destroy(_T.M);
}

/// Object + terrain + above ids of a rect as one string (compare before / after).
function selftest__bld_region(_M, _x0, _y0, _w, _h) {
    var _s = "";
    for (var _y = _y0; _y < _y0 + _h; _y++) for (var _x = _x0; _x < _x0 + _w; _x++)
        _s += string(map_get_terrain(_M, _x, _y)) + "/" + string(map_get_object(_M, _x, _y)) + "/" + string(map_get_above(_M, _x, _y)) + ",";
    return _s;
}

/// First cell index of kind k (1 wall, 2 window, 3 door) or of the interior (k = -1); -1 if none.
function selftest__bld_cell(_C, _k) {
    for (var _i = 0; _i < _C.n; _i++) {
        if (_k == -1 && _C.interior[_i]) return _i;
        if (_k > 0 && _C.occ[_i] && _C.kind[_i] == _k) return _i;
    }
    return -1;
}

// ------------------------------------------------------------------------------------- tests

/// Every definition compiles (both mirror flags where allowed) with no problems: pieces, floors, doors, roofs exist.
function selftest_bld_compile_all() {
    var _ids = data_ids("structures");
    assert_true(array_length(_ids) >= 12, "at least 12 definitions (" + string(array_length(_ids)) + ")");
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _row = data_row("structures", _ids[_i]);
        for (var _m = 0; _m < (data_get(_row, "mirror", false) ? 2 : 1); _m++) {
            var _C = bld__compile(_row, _m == 1);
            var _p = (array_length(_C.problems) > 0) ? (_C.problems[0][0] + ": " + _C.problems[0][1]) : "";
            assert_eq(array_length(_C.problems), 0, _ids[_i] + (_m == 1 ? " (mirrored)" : "") + " compiles cleanly " + _p);
            assert_true(_C.cells > 0, _ids[_i] + " has cells");
        }
    }
    return true;
}

/// Place stamps walls / floors / doorway, registers, emits; remove restores every tile and emits.
function selftest_bld_place_remove() {
    var _T = selftest__bld_begin();
    try {
        var _M = _T.M;
        var _ev = { placed: 0, removed: 0, uid: -1 };
        evt_on("structure_placed", "selftest_bld", method(_ev, function(_p) { placed += 1; uid = _p.uid; }));
        evt_on("structure_removed", "selftest_bld", method(_ev, function(_p) { removed += 1; }));
        map_set_object(_M, 8, 8, map_prop_id("rubble_stone_1"));          // an object under the footprint? -> refused
        var _before = selftest__bld_region(_M, 4, 4, 14, 10);
        var _u0 = bld_place("imperial_house", 5, 5);
        assert_eq(_u0, -1, "an object under the footprint blocks placement");
        map_set_object(_M, 8, 8, 0);
        _before = selftest__bld_region(_M, 4, 4, 14, 10);
        var _u = bld_place("imperial_house", 5, 5);
        assert_true(_u >= 0, "placed: " + bld_last_reason());
        assert_eq(bld_count(), 1, "one structure");
        assert_eq(_ev.placed, 1, "structure_placed once");
        assert_eq(_ev.uid, _u, "payload uid");
        var _I = bld_instance(_u);
        var _C = _I.C;
        var _w = selftest__bld_cell(_C, 1);
        var _wx = 5 + (_w mod _C.w), _wy = 5 + (_w div _C.w);
        assert_eq(map_get_object(_M, _wx, _wy), _C.wall_ids[_w][0], "wall piece stamped");
        assert_true((map_get_flags(_M, _wx, _wy) & MAP_F_SOLID) != 0, "walls are solid");
        assert_eq(bld_at(_wx, _wy), _u, "bld_at finds the wall cell");
        var _f = selftest__bld_cell(_C, -1);
        var _fx = 5 + (_f mod _C.w), _fy = 5 + (_f div _C.w);
        assert_true(map_terrain_is_floor(map_get_terrain(_M, _fx, _fy)), "interior floor stamped");
        assert_true((map_get_flags(_M, _fx, _fy) & MAP_F_INTERIOR) != 0, "floor flagged interior");
        assert_eq(bld_interior_uid(_fx, _fy), _u, "interior lookup");
        assert_eq(bld_interior_uid(_wx, _wy), -1, "walls are not interior");
        assert_eq(bld_at(0, 0), -1, "nothing at 0,0");
        var _d = _C.doors[0];
        assert_eq(map_get_object(_M, 5 + _d.x, 5 + _d.y), global.__bld.id_closed, "doorway_closed stamped");
        assert_true(selftest__bld_region(_M, 4, 4, 14, 10) != _before, "tiles changed");
        assert_true(bld_remove(_u), "removed");
        assert_eq(bld_count(), 0, "registry empty");
        assert_eq(_ev.removed, 1, "structure_removed once");
        assert_eq(selftest__bld_region(_M, 4, 4, 14, 10), _before, "every tile restored");
        assert_true(!bld_remove(_u), "second remove fails");
    } finally {
        selftest__bld_end(_T);
    }
    return true;
}

/// Refusal reasons: overlap, outside, unbuildable terrain, no mirror, unknown id; failed placements change nothing.
function selftest_bld_reasons() {
    var _T = selftest__bld_begin();
    try {
        var _M = _T.M;
        var _u = bld_place("peasant_house", 5, 5);
        assert_true(_u >= 0, "placed: " + bld_last_reason());
        assert_eq(bld_place("peasant_hut", 7, 6), -1, "overlap refused");
        assert_true(string_pos("overlaps", bld_last_reason()) > 0, "overlap reason: " + bld_last_reason());
        assert_eq(bld_place("peasant_hut", 62, 5), -1, "outside refused");
        assert_true(string_pos("outside", bld_last_reason()) > 0, "outside reason: " + bld_last_reason());
        var _rock = map_terrain_id("rock");
        if (_rock >= 0) {
            map_set_terrain(_M, 32, 33, _rock);
            assert_eq(bld_place("peasant_hut", 30, 31), -1, "rock refused");
            assert_true(string_pos("not buildable", bld_last_reason()) > 0, "terrain reason: " + bld_last_reason());
        }
        assert_eq(bld_place("imperial_tower", 30, 5, true), -1, "mirror refused");
        assert_true(string_pos("cannot be mirrored", bld_last_reason()) > 0, "mirror reason: " + bld_last_reason());
        assert_eq(bld_place("no_such_structure", 30, 5), -1, "unknown refused");
        assert_eq(bld_count(), 1, "still one structure");
        assert_true(bld_place("peasant_hut", 20, 5, true) >= 0, "mirrored hut fits: " + bld_last_reason());
    } finally {
        selftest__bld_end(_T);
    }
    return true;
}

/// Flowers / grass (clear_families) under a footprint do not block: cleared on place, back on remove; trees block.
function selftest_bld_clear_clutter() {
    var _T = selftest__bld_begin();
    try {
        var _M = _T.M;
        var _fl = map_prop_id("flowers_blue");
        var _tree = map_prop_id("oak_2");
        assert_true(_fl > 0 && bld__clearable(_fl), "flowers_blue is clearable");
        assert_true(_tree > 0 && !bld__clearable(_tree), "oak_2 is not clearable");
        var _bs = map_prop_id("boulder_small"), _bm = map_prop_id("boulder_medium");
        assert_true(_bs > 0 && bld__clearable(_bs), "boulder_small is clearable (clear_props)");
        assert_true(_bm > 0 && !bld__clearable(_bm), "boulder_medium is not");
        var _C = bld__compiled("peasant_house", false);
        var _f = selftest__bld_cell(_C, -1);
        var _fx = 5 + (_f mod _C.w), _fy = 5 + (_f div _C.w);
        map_set_object(_M, _fx, _fy, _fl);                                   // flowers on a floor cell
        map_set_object(_M, 5, 5, _fl);                                       // and on a wall cell
        var _before = selftest__bld_region(_M, 4, 4, 9, 7);
        var _u = bld_place("peasant_house", 5, 5);
        assert_true(_u >= 0, "flowers do not block: " + bld_last_reason());
        assert_eq(map_get_object(_M, _fx, _fy), 0, "flowers on the floor cleared");
        assert_true(map_get_object(_M, 5, 5) != _fl, "wall piece replaces the flowers");
        assert_true(bld_remove(_u), "removed");
        assert_eq(selftest__bld_region(_M, 4, 4, 9, 7), _before, "flowers back after remove");
        map_set_object(_M, _fx, _fy, _tree);
        assert_eq(bld_place("peasant_house", 5, 5), -1, "a tree blocks");
        assert_true(string_pos("oak_2", bld_last_reason()) > 0, "reason names the tree: " + bld_last_reason());
        map_set_object(_M, _fx, _fy, 0);
        map_set_object(_M, 4, 5, _fl);                                       // clutter just outside the footprint stays
        _u = bld_place("peasant_house", 5, 5);
        assert_true(_u >= 0, "placed next to flowers: " + bld_last_reason());
        assert_eq(map_get_object(_M, 4, 5), _fl, "outside flowers untouched");
    } finally {
        selftest__bld_end(_T);
    }
    return true;
}

/// Door states, collision swap (no re-bake), lock rules, door_changed events, frames, ruins refuse doors.
function selftest_bld_doors() {
    var _T = selftest__bld_begin();
    try {
        var _M = _T.M;
        var _G = global.__bld;
        var _ev = { n: 0, last: "" };
        evt_on("door_changed", "selftest_bld", method(_ev, function(_p) { n += 1; last = _p.state; }));
        var _u = bld_place("peasant_house", 5, 5);
        assert_true(_u >= 0, "placed: " + bld_last_reason());
        var _I = bld_instance(_u);
        var _D = _I.C.doors[0];
        var _dx = 5 + _D.x, _dy = 5 + _D.y;
        assert_true((map_get_flags(_M, _dx, _dy) & MAP_F_SOLID) != 0, "closed door blocks");
        assert_eq(bld_door_action(_u, 0, "open"), "", "open");
        assert_eq(map_get_object(_M, _dx, _dy), _G.id_open, "doorway_open");
        assert_eq(map_get_flags(_M, _dx, _dy) & MAP_F_SOLID, 0, "open door walkable");
        assert_eq(_ev.last, "open", "event open");
        assert_true(bld_door_action(_u, 0, "lock") != "", "cannot lock an open door");
        assert_eq(bld_door_action(_u, 0, "toggle"), "", "toggle closes");
        assert_true((map_get_flags(_M, _dx, _dy) & MAP_F_SOLID) != 0, "closed again");
        assert_eq(bld_door_action(_u, 0, "lock"), "", "lock");
        assert_eq(_ev.last, "locked", "event locked");
        assert_true(string_pos("locked", bld_door_action(_u, 0, "open")) > 0, "locked door refuses to open");
        assert_eq(bld_door_action(_u, 0, "unlock"), "", "unlock");
        assert_eq(bld_door_action(_u, 0, "open"), "", "open after unlock");
        assert_eq(_ev.n, 5, "5 door_changed (open, close, lock, unlock, open)");
        assert_true(bld_door_action(_u, 7, "open") != "", "no door 7");
        // interact (nearest within reach) toggles
        var _r = bld_interact(_dx * TILE + 8, _dy * TILE + 20);
        assert_true(string_pos("closed", _r) > 0, "interact closes: " + _r);
        assert_true(string_pos("no door", bld_interact(0, 0)) > 0, "nothing near 0,0");
        // frames: 3 over door_anim_s while moving, then the end frame
        var _S = { st: BLD_DOOR_OPEN, p: 0, dir: 1 };
        assert_eq(bld__door_frame(_S), 0, "frame 0 at start");
        _S.p = 0.5; assert_eq(bld__door_frame(_S), 1, "frame 1 halfway");
        _S.p = 1; assert_eq(bld__door_frame(_S), 2, "frame 2 at the end");
        _S.dir = 0; _S.st = BLD_DOOR_LOCKED; assert_eq(bld__door_frame(_S), 3, "locked frame");
        // a locked definition starts locked (crypt_entrance)
        var _c = bld_place("crypt_entrance", 30, 30);
        assert_true(_c >= 0, "crypt placed: " + bld_last_reason());
        assert_eq(bld_instance(_c).doors[0].st, BLD_DOOR_LOCKED, "crypt door starts locked");
        assert_true(bld_set_state(_u, BLD_RUIN), "ruined");
        assert_true(string_pos("ruin", bld_door_action(_u, 0, "open")) > 0, "ruins have no doors");
    } finally {
        selftest__bld_end(_T);
    }
    return true;
}

/// Roof fade 1 -> roof_alpha_inside in round(roof_fade_s * 60) ± 1 Steps and back; 4 px hysteresis at the edge.
function selftest_bld_roof_fade() {
    var _T = selftest__bld_begin();
    try {
        var _B = global.__bld.bal;
        var _u = bld_place("peasant_house", 5, 5);
        assert_true(_u >= 0, "placed: " + bld_last_reason());
        var _I = bld_instance(_u);
        var _C = _I.C;
        assert_true(_C.roof_h != -1, "has a roof");
        var _f = selftest__bld_cell(_C, -1);
        var _px = (5 + (_f mod _C.w)) * TILE + 8, _py = (5 + (_f div _C.w)) * TILE + 8;
        var _want = round(_B.fade_s * 60);
        var _n = 0;
        while (_I.roof_alpha > _B.alpha_in && _n < 200) { bld__roof_step(_I, bld__inside_step(_I, _px, _py, _B.hyst)); _n += 1; }
        assert_true(abs(_n - _want) <= 1, "fade in " + string(_n) + " Steps (want " + string(_want) + " ± 1)");
        assert_near(_I.roof_alpha, _B.alpha_in, 0.0001, "alpha inside");
        _n = 0;
        while (_I.roof_alpha < 1 && _n < 200) { bld__roof_step(_I, bld__inside_step(_I, 0, 0, _B.hyst)); _n += 1; }
        assert_true(abs(_n - _want) <= 1, "fade out in " + string(_n) + " Steps");
        // hysteresis: an interior cell whose west neighbour is not interior; stand 1 px inside its west edge
        var _e = -1;
        for (var _i = 0; _i < _C.n; _i++) if (_C.interior[_i] && (_i mod _C.w) > 0 && !_C.interior[_i - 1]) { _e = _i; break; }
        assert_true(_e >= 0, "edge cell found");
        var _ex = (5 + (_e mod _C.w)) * TILE + 1, _ey = (5 + (_e div _C.w)) * TILE + 8;
        _I.inside = false;
        assert_true(!bld__inside_step(_I, _ex, _ey, _B.hyst), "outside stays outside at the edge");
        _I.inside = true;
        assert_true(bld__inside_step(_I, _ex, _ey, _B.hyst), "inside stays inside at the edge");
    } finally {
        selftest__bld_end(_T);
    }
    return true;
}

/// Ruin / burnt: structure_ruined with the state, door cells cleared, floors swapped; restore gives the intact tiles.
function selftest_bld_ruin_burn() {
    var _T = selftest__bld_begin();
    try {
        var _M = _T.M;
        var _ev = { n: 0, st: "" };
        evt_on("structure_ruined", "selftest_bld", method(_ev, function(_p) { n += 1; st = _p.state; }));
        var _u = bld_place("peasant_house", 5, 5);
        assert_true(_u >= 0, "placed: " + bld_last_reason());
        var _intact = selftest__bld_region(_M, 5, 5, 8, 6);
        var _I = bld_instance(_u);
        var _D = _I.C.doors[0];
        assert_true(bld_set_state(_u, BLD_RUIN), "ruin");
        assert_eq(_ev.st, "ruin", "event state ruin");
        assert_eq(_I.hp, 0, "hp 0");
        var _o = map_get_object(_M, 5 + _D.x, 5 + _D.y);
        assert_true(_o != global.__bld.id_closed && _o != global.__bld.id_open, "doorway gone");
        assert_true(!bld_set_state(_u, BLD_RUIN), "already a ruin");
        assert_true(bld_set_state(_u, BLD_BURNT), "burn");
        assert_eq(_ev.st, "burnt", "event state burnt");
        assert_eq(_ev.n, 2, "two structure_ruined");
        var _f = selftest__bld_cell(_I.C, -1);
        var _t = map_get_terrain(_M, 5 + (_f mod _I.w), 5 + (_f div _I.w));
        assert_true(string_pos("_burnt", map_terrain_name(_t)) > 0, "burnt floor: " + map_terrain_name(_t));
        assert_true(bld_set_state(_u, BLD_INTACT), "restore");
        assert_eq(selftest__bld_region(_M, 5, 5, 8, 6), _intact, "intact tiles back");
        assert_eq(_I.hp, _I.C.hp, "hp back");
    } finally {
        selftest__bld_end(_T);
    }
    return true;
}

/// bld_lights_in_rect returns the emitters of intact structures only.
function selftest_bld_lights() {
    var _T = selftest__bld_begin();
    try {
        var _want = 0;
        var _u = bld_place("imperial_house", 5, 5);
        assert_true(_u >= 0, "placed: " + bld_last_reason());
        _want += array_length(bld_instance(_u).lights);
        var _v = bld_place("lamppost", 30, 30);
        if (_v >= 0) _want += array_length(bld_instance(_v).lights);
        var _out = array_create(16, undefined);
        var _n = bld_lights_in_rect(0, 0, 64 * TILE, 64 * TILE, _out);
        assert_eq(_n, _want, "all lights");
        assert_true(_want > 0, "the test definitions have lights");
        assert_eq(bld_lights_in_rect(0, 0, 4 * TILE, 4 * TILE, _out), 0, "none in an empty corner");
        bld_set_state(_u, BLD_RUIN);
        assert_eq(bld_lights_in_rect(0, 0, 64 * TILE, 64 * TILE, _out), _want - array_length(bld_instance(_u).lights), "ruins are dark");
    } finally {
        selftest__bld_end(_T);
    }
    return true;
}

/// Placement edits go through the journaled map_set_* (journal entries on a logging map).
function selftest_bld_delta_log() {
    var _saved = map_journal_stash();
    var _T = selftest__bld_begin();
    try {
        map_journal_clear();
        _T.M.log_deltas = true;
        var _u = bld_place("peasant_hut", 5, 5);
        assert_true(_u >= 0, "placed: " + bld_last_reason());
        var _n = map_journal_count();
        var _C = bld_instance(_u).C;
        var _walls = 0;
        for (var _i = 0; _i < _C.n; _i++) if (_C.kind[_i] > 0) _walls += 1;
        assert_true(_walls > 0 && _n >= _walls, "journal has at least the wall / door cells (" + string(_n) + " >= " + string(_walls) + ")");
        bld_door_action(_u, 0, "open");
        assert_true(map_journal_count() >= _n, "door swap journaled");
    } finally {
        _T.M.log_deltas = false;
        selftest__bld_end(_T);
        map_journal_clear();
        map_journal_unstash(_saved);
    }
    return true;
}

/// world_delta buildings section + structures module: placements, mirror, state, under tiles, door states, hp.
function selftest_bld_save_roundtrip() {
    var _T = selftest__bld_begin();
    var _M2 = selftest__map_make(64, 64, "grass_lush");
    try {
        var _M = _T.M;
        var _sand = map_terrain_id("sand");
        map_set_terrain(_M, 6, 6, _sand);                                   // an "under" tile that is not grass
        var _a = bld_place("peasant_house", 5, 5, true);
        var _b = bld_place("barn", 20, 20);
        var _c = bld_place("imperial_house", 40, 5);
        assert_true(_a >= 0 && _b >= 0 && _c >= 0, "placed: " + bld_last_reason());
        bld_door_action(_a, 0, "open");
        bld_door_action(_c, 0, "lock");
        bld_set_state(_b, BLD_BURNT);
        var _sig = selftest__bld_region(_M, 0, 0, 64, 32);
        var _buf = bld_save_buildings();
        var _meta = json_parse(json_stringify(bld__save_module()));
        var _names = map_delta_names();
        try {
            assert_eq(bld_load_buildings(_buf, _names.terrain, _names.objects), 3, "3 records read");
        } finally {
            save__buf_free(_buf);
        }
        assert_true(!bld_attached(), "load drops the registry");
        bld__load_module(_meta, {});
        map_set_terrain(_M2, 6, 6, _sand);                                   // M2 = the same base map
        bld_attach(_M2);
        assert_eq(bld_count(), 3, "3 restored");
        assert_eq(selftest__bld_region(_M2, 0, 0, 64, 32), _sig, "restored tiles identical");
        var _A = bld_instance(_a);
        assert_true(_A != undefined && _A.mirror, "mirror kept");
        assert_eq(_A.doors[0].st, BLD_DOOR_OPEN, "door state kept");
        assert_eq(bld_instance(_c).doors[0].st, BLD_DOOR_LOCKED, "locked kept");
        assert_eq(bld_instance(_b).state, BLD_BURNT, "burnt kept");
        assert_eq(bld_instance(_b).hp, 0, "hp kept");
        assert_true(bld_remove(_a), "remove restored");
        assert_eq(map_get_terrain(_M2, 6, 6), _sand, "saved under tile restored on remove");
        // malformed section
        var _bad = save__buf_create(8, buffer_fixed);
        buffer_poke(_bad, 0, buffer_u32, 99);
        buffer_poke(_bad, 4, buffer_u32, 0);
        assert_eq(bld_load_buildings(_bad, undefined, undefined), -1, "unknown format refused");
        save__buf_free(_bad);
        assert_eq(bld_load_buildings(undefined, undefined, undefined), 0, "absent section = no structures");
    } finally {
        selftest__bld_end(_T);
        map_destroy(_M2);
    }
    return true;
}

/// GML stamp output == tools/structure_defs.py plan (hash of 'x,y:<object>|<floor>;' per footprint cell).
function selftest_bld_plan_parity() {
    // python tools/structure_defs.py   (expected hashes; regenerate after changing the stamp rules or the data)
    var _cases = [
        ["imperial_house", 3, 4, false, "intact", 1782334309],
        ["peasant_house", 20, 6, true, "intact", 1612160090],
        ["barn", 4, 30, false, "ruin", 1414832651],
        ["chapel", 30, 30, false, "burnt", 926300127],
        ["bandit_hut", 44, 8, true, "ruin", 1476594130],
    ];
    var _T = selftest__bld_begin();
    try {
        var _M = _T.M;
        for (var _k = 0; _k < array_length(_cases); _k++) {
            var _c = _cases[_k];
            var _u = bld_place(_c[0], _c[1], _c[2], _c[3]);
            assert_true(_u >= 0, _c[0] + " placed: " + bld_last_reason());
            if (_u < 0) continue;
            if (_c[4] == "ruin") bld_set_state(_u, BLD_RUIN);
            if (_c[4] == "burnt") bld_set_state(_u, BLD_BURNT);
            var _C = bld_instance(_u).C;
            var _s = "";
            for (var _i = 0; _i < _C.n; _i++) {
                if (!_C.occ[_i]) continue;
                var _x = _i mod _C.w, _y = _i div _C.w;
                var _t = map_get_terrain(_M, _c[1] + _x, _c[2] + _y);
                _s += string(_x) + "," + string(_y) + ":" + map_prop_name(map_get_object(_M, _c[1] + _x, _c[2] + _y)) + "|"
                    + (map_terrain_is_floor(_t) ? map_terrain_name(_t) : "") + ";";
            }
            assert_eq(rng_string_hash(_s), _c[5], _c[0] + " " + _c[4] + (_c[3] ? " mirrored" : "") + " matches the Python plan");
        }
    } finally {
        selftest__bld_end(_T);
    }
    return true;
}

/// map_set_block == the per-cell setters: terrain, objects (incl. 2x2 / 3x3 footprints), flags, cost, journal.
function selftest_bld_block_parity() {
    var _saved = map_journal_stash();
    var _A = selftest__map_make(64, 64, "grass_lush");
    var _B = selftest__map_make(64, 64, "grass_lush");
    try {
        var _w = 9, _h = 7, _x0 = 30, _y0 = 31;
        var _ter = array_create(_w * _h, -1), _obj = array_create(_w * _h, -1);
        var _tids = [map_terrain_id("sand"), map_terrain_id("rock"), map_terrain_id("peasant_floor_a")];
        var _pids = [0, map_prop_id("flowers_blue"), map_prop_id("boulder_medium"), map_prop_id("boulder_large"), map_prop_id("oak_2")];
        map_set_object(_A, 31, 37, map_prop_id("boulder_large"));          // an old 3x3 prop that the block replaces
        map_set_object(_B, 31, 37, map_prop_id("boulder_large"));
        for (var _i = 0; _i < _w * _h; _i++) {
            var _r = rng_hash(_i, 7, 0xB10C);
            if ((_r & 3) != 0) _ter[_i] = max(0, _tids[(_r >> 2) mod 3]);
            if (((_r >> 4) & 3) != 0) _obj[_i] = max(0, _pids[(_r >> 6) mod 5]);
        }
        _A.log_deltas = true;
        _B.log_deltas = true;
        map_journal_clear();
        for (var _j = 0; _j < _w * _h; _j++) {
            var _x = _x0 + (_j mod _w), _y = _y0 + (_j div _w);
            if (_ter[_j] >= 0) map_set_terrain(_A, _x, _y, _ter[_j]);
            if (_obj[_j] >= 0) map_set_object(_A, _x, _y, _obj[_j]);
        }
        var _ja = string(map_journal_entries());
        map_journal_clear();
        map_set_block(_B, _x0, _y0, _w, _h, _ter, _obj);
        assert_eq(string(map_journal_entries()), _ja, "same journal");
        var _same = true;
        for (var _yy = _y0 - 4; _yy < _y0 + _h + 2 && _same; _yy++) {
            for (var _xx = _x0 - 3; _xx < _x0 + _w + 4; _xx++) {
                if (map_get_terrain(_A, _xx, _yy) != map_get_terrain(_B, _xx, _yy) || map_get_object(_A, _xx, _yy) != map_get_object(_B, _xx, _yy)
                    || map_get_flags(_A, _xx, _yy) != map_get_flags(_B, _xx, _yy) || map_cost_in(_A, _xx, _yy) != map_cost_in(_B, _xx, _yy)) {
                    assert_fail("cell " + string(_xx) + "," + string(_yy) + " differs");
                    _same = false;
                    break;
                }
            }
        }
        assert_true(_same, "identical cells");
    } finally {
        _A.log_deltas = false;
        _B.log_deltas = false;
        map_destroy(_A);
        map_destroy(_B);
        map_journal_clear();
        map_journal_unstash(_saved);
    }
    return true;
}
