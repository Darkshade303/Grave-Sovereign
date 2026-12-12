// scr_actor_selftests (IDE folder Actors) — Step 15 selftests. They run on the private map id "@selftest" (never the
// current map: nothing ticks or draws there) and destroy every actor they make. Collision cases use a private
// test map (selftest__nav_map, Step 13). Docs: docs/systems/actors.md.

/// @function selftest_register_actor()
function selftest_register_actor() {
    selftest_register("actor.hash_vs_brute", selftest_actor_hash_vs_brute);
    selftest_register("actor.slide", selftest_actor_slide);
    selftest_register("actor.no_id_reuse", selftest_actor_no_id_reuse);
    selftest_register("actor.deferred_destroy", selftest_actor_deferred_destroy);
    selftest_register("actor.registry_counts", selftest_actor_registry_counts);
    selftest_register("actor.save_roundtrip", selftest_actor_save_roundtrip);
    selftest_register("actor.facing_hysteresis", selftest_actor_facing);
    selftest_register("actor.anim_fallback", selftest_actor_anim_fallback);
    selftest_register("actor.relations", selftest_actor_relations);
    selftest_register("actor.creature_art", selftest_actor_creature_art);
    selftest_register("actor.creature_raise", selftest_actor_creature_raise);
}

/// Test actor on the private map, forced into the hash (Near) so queries see it.
function selftest__actor_make(_def, _x, _y) {
    var _a = actor_create(_def, ACTOR_SELFTEST_MAP, _x, _y, { no_nudge: true, transient: true });
    if (_a == undefined) throw "actor_create(" + _def + ") failed";
    actor__set_tier(_a, ActorTier.NEAR);
    return _a;
}

/// Adds the private defs used by the tests (radius 4 / 12 / 24 bodies; a humanoid without a cast clip).
function selftest__actor_defs() {
    var _base = function(_id, _r, _kind, _fac) {
        return { id: _id, name_key: "actor.dummy_static", kind: _kind, art: { type: "sheet" }, art_group: "core", level: 1,
                 base_stats: { hp: 10, mana: 0, move_speed: 40 }, faction: _fac, radius: _r, hit_radius: _r + 2, shadow: 0,
                 pushable: true, anim_map: { idle: "fx/test_orb/bounce" }, brain: "none" };
    };
    actor__def_add(_base("selftest_small", 4, "monster", "monsters"));
    actor__def_add(_base("selftest_mid", 12, "animal", "wildlife"));
    actor__def_add(_base("selftest_big", 24, "npc", "commoners"));
}

function selftest__actor_cleanup() {
    actor__destroy_map_now(ACTOR_SELFTEST_MAP);
    actor__destroy_map_now(ACTOR_SELFTEST_MAP + "2");
    actor__def_remove("selftest_small");
    actor__def_remove("selftest_mid");
    actor__def_remove("selftest_big");
    actor__def_remove("selftest_nocast");
}

/// Brute-force reference for the three queries (same predicates as scr_actor_hash).
function selftest__actor_brute(_list, _mode, _x, _y, _r, _x1, _y1, _kmask, _excl) {
    var _res = [];
    for (var _i = 0; _i < array_length(_list); _i++) {
        var _a = _list[_i];
        if (_a.pending || !_a.in_hash || _a.aid == _excl || ((1 << _a.kind) & _kmask) == 0) continue;
        var _d;
        if (_mode == 1) {
            var _qx = clamp(_a.pos_x, _x, _x1), _qy = clamp(_a.pos_y, _y, _y1);
            if (sqr(_a.pos_x - _qx) + sqr(_a.pos_y - _qy) > _a.radius * _a.radius) continue;
            _d = point_distance((_x + _x1) * 0.5, (_y + _y1) * 0.5, _a.pos_x, _a.pos_y);
        } else {
            _d = point_distance(_x, _y, _a.pos_x, _a.pos_y);
            if (_d > _r + _a.radius) continue;
        }
        array_push(_res, [_d, _a.aid]);
    }
    array_sort(_res, function(_p, _q) { return (_p[0] != _q[0]) ? sign(_p[0] - _q[0]) : (_p[1] - _q[1]); });
    return _res;
}

function selftest_actor_hash_vs_brute() {
    selftest__actor_defs();
    try {
        var _r = rng_stream_create("selftest_actor", 4242);
        var _defs = ["selftest_small", "selftest_mid", "selftest_big"];
        var _W = 2048;
        for (var _i = 0; _i < 1000; _i++) {
            // a third of the bodies sit exactly on cell borders (multiples of 64) or at the map edge (0 / W)
            var _px, _py;
            var _m = _i mod 3;
            if (_m == 0) { _px = rng_int(_r, 0, _W div 64) * 64; _py = rng_int(_r, 0, _W div 64) * 64; }
            else if (_m == 1) { _px = rng_pick(_r, [0, _W, rng_range(_r, 0, _W)]); _py = rng_range(_r, 0, _W); }
            else { _px = rng_range(_r, 0, _W); _py = rng_range(_r, 0, _W); }
            selftest__actor_make(_defs[_i mod 3], _px, _py);
        }
        var _list = actor_list_map(ACTOR_SELFTEST_MAP);
        assert_eq(array_length(_list), 1000, "1000 actors registered");
        var _out = array_create(8, undefined);
        var _t0 = get_timer();
        var _nq = 0;
        for (var _q = 0; _q < 200; _q++) {
            var _x = rng_pick(_r, [rng_range(_r, -40, _W + 40), rng_int(_r, 0, 32) * 64, 0, _W]);
            var _y = rng_range(_r, -40, _W + 40);
            var _rad = rng_pick(_r, [0, 8, 63.5, 64, 100, 200]);
            var _km = (_q mod 4 == 0) ? (1 << ActorKind.ANIMAL) : ACTOR_KIND_ALL;
            var _ex = (_q mod 5 == 0 && array_length(_list) > 0) ? _list[_q].aid : -1;
            // radius
            var _n = actor_query_radius(ACTOR_SELFTEST_MAP, _x, _y, _rad, _out, _km, _ex, false);
            _nq += 1;
            var _b = selftest__actor_brute(_list, 0, _x, _y, _rad, 0, 0, _km, _ex);
            assert_eq(_n, array_length(_b), "radius count q" + string(_q));
            for (var _k = 0; _k < min(_n, array_length(_b)); _k++) assert_eq(_out[_k].aid, _b[_k][1], "radius order q" + string(_q) + " #" + string(_k));
            // rect
            var _x1 = _x + rng_pick(_r, [0, 64, 130, 400]), _y1 = _y + rng_pick(_r, [0, 64, 130, 400]);
            _n = actor_query_rect(ACTOR_SELFTEST_MAP, _x, _y, _x1, _y1, _out, _km, _ex, false);
            _nq += 1;
            _b = selftest__actor_brute(_list, 1, _x, _y, 0, _x1, _y1, _km, _ex);
            assert_eq(_n, array_length(_b), "rect count q" + string(_q));
            for (var _k2 = 0; _k2 < min(_n, array_length(_b)); _k2++) assert_eq(_out[_k2].aid, _b[_k2][1], "rect order q" + string(_q) + " #" + string(_k2));
            // nearest
            var _near = actor_query_nearest(ACTOR_SELFTEST_MAP, _x, _y, _rad, _km, _ex, false);
            _nq += 1;
            _b = selftest__actor_brute(_list, 0, _x, _y, _rad, 0, 0, _km, _ex);
            if (array_length(_b) == 0) assert_true(_near == undefined, "nearest none q" + string(_q));
            else assert_true(_near != undefined && _near.aid == _b[0][1], "nearest q" + string(_q));
        }
        var _avg = (get_timer() - _t0) / max(1, _nq);
        log_info("selftest", "actor.hash_vs_brute: " + string(_nq) + " queries (with brute force) " + string_format(_avg, 1, 1) + " us avg");
        // queries alone (budget <= 20 us average)
        _t0 = get_timer();
        for (var _q2 = 0; _q2 < 500; _q2++) actor_query_radius(ACTOR_SELFTEST_MAP, rng_range(_r, 0, _W), rng_range(_r, 0, _W), 24, _out);
        log_info("selftest", "actor.hash_vs_brute: radius 24 query " + string_format((get_timer() - _t0) / 500, 1, 2) + " us avg (budget 20)");
    } finally {
        selftest__actor_cleanup();
    }
    return true;
}

function selftest_actor_slide() {
    selftest__actor_defs();
    var _c = selftest__nav_cells(32, 32, 0);
    for (var _y = 0; _y < 32; _y++) _c[_y * 32 + 16] = 3;                            // wall column x = 16 (px 256..271)
    _c[10 * 32 + 16] = 0;                                                              // a 1-tile gap at y = 10 (px 160..175)
    for (var _x = 10; _x < 16; _x++) _c[20 * 32 + _x] = 3;                             // row y = 20 (px 320..335) -> inside corner with the column
    var _M = selftest__nav_map(32, 32, _c);
    try {
        var _a = selftest__actor_make("selftest_small", 200, 100);
        _a.radius = 6;
        // diagonal into the wall: x stops at the face, y keeps moving (slides)
        for (var _i = 0; _i < 40; _i++) actor__move_body(_a, _M, 2, 1);
        assert_true(_a.pos_x <= 256 - 6 + 0.01, "never inside the wall (x " + string(_a.pos_x) + ")");
        assert_true(_a.pos_y > 130, "slides along the wall (y " + string(_a.pos_y) + ")");
        assert_true(nav_circle_free(_M, _a.pos_x, _a.pos_y, 6), "free after sliding");
        // corner: pushing diagonally into the inside corner ends in the corner, inside neither wall
        actor_set_pos(_a, 200, 280);
        for (var _j = 0; _j < 80; _j++) actor__move_body(_a, _M, 2, 2);
        assert_true(nav_circle_free(_M, _a.pos_x, _a.pos_y, 6), "corner: never inside a wall");
        assert_true(abs(_a.pos_x - 250) < 0.5 && abs(_a.pos_y - 314) < 0.5, "corner: stopped in the corner (" + string(_a.pos_x) + "," + string(_a.pos_y) + ")");
        // thin gap: a radius-6 body (12 px) passes a 16 px gap; a radius-9 body (18 px) does not
        actor_set_pos(_a, 200, 10 * 16 + 8);
        for (var _k = 0; _k < 60; _k++) actor__move_body(_a, _M, 2, 0);
        assert_true(_a.pos_x > 17 * 16, "radius 6 passes the 1-tile gap (x " + string(_a.pos_x) + ")");
        _a.radius = 9;
        actor_set_pos(_a, 200, 10 * 16 + 8);
        for (var _k2 = 0; _k2 < 60; _k2++) actor__move_body(_a, _M, 2, 0);
        assert_true(_a.pos_x < 16 * 16, "radius 9 is stopped by the 1-tile gap (x " + string(_a.pos_x) + ")");
    } finally {
        map_destroy(_M);
        selftest__actor_cleanup();
    }
    return true;
}

function selftest_actor_no_id_reuse() {
    selftest__actor_defs();
    try {
        var _A = global.__actor;
        var _seen = ds_map_create();
        var _pool0 = _A.pool.created;
        var _last = -1;
        var _ok = true;
        for (var _i = 0; _i < 10000; _i++) {
            var _a = actor_create("selftest_small", ACTOR_SELFTEST_MAP, (_i mod 100) * 8, (_i div 100) * 8, { no_nudge: true, transient: true });
            if (_a == undefined || ds_map_exists(_seen, _a.aid) || _a.aid <= _last) { _ok = false; break; }
            ds_map_set(_seen, _a.aid, true);
            _last = _a.aid;
            actor_destroy(_a);
            if ((_i mod 7) == 0) actor_flush_destroyed();
        }
        actor_flush_destroyed();
        ds_map_destroy(_seen);
        assert_true(_ok, "10,000 create/destroy: ids strictly increasing, never reused");
        assert_true(_A.pool.created - _pool0 <= 8, "pooled: at most 8 new structs for 10,000 creates (got " + string(_A.pool.created - _pool0) + ")");
        assert_eq(array_length(actor_list_map(ACTOR_SELFTEST_MAP)), 0, "registry empty afterwards");
        assert_true(actor_get(_last) == undefined, "destroyed id resolves to undefined");
    } finally {
        selftest__actor_cleanup();
    }
    return true;
}

function selftest_actor_deferred_destroy() {
    selftest__actor_defs();
    try {
        for (var _i = 0; _i < 20; _i++) selftest__actor_make("selftest_small", _i * 10, 0);
        var _list = actor_list_map(ACTOR_SELFTEST_MAP);
        var _n0 = array_length(_list);
        var _visits = 0;
        var _killed_id = -1;
        // destroy every second actor while iterating forwards: no element skipped or visited twice
        for (var _j = 0; _j < array_length(_list); _j++) {
            _visits += 1;
            if ((_j mod 2) == 0) { if (_killed_id < 0) _killed_id = _list[_j].aid; actor_destroy(_list[_j]); }
        }
        assert_eq(_visits, _n0, "iteration saw every actor once");
        assert_eq(array_length(_list), _n0, "list unchanged until the flush");
        assert_true(actor_get(_killed_id) == undefined, "a destroy-pending id resolves to undefined at once");
        var _out = array_create(4, undefined);
        var _n = actor_query_radius(ACTOR_SELFTEST_MAP, 100, 0, 400, _out, ACTOR_KIND_ALL, -1, false);
        assert_eq(_n, _n0 div 2, "queries skip destroy-pending actors");
        actor_flush_destroyed();
        assert_eq(array_length(actor_list_map(ACTOR_SELFTEST_MAP)), _n0 div 2, "half left after the flush");
        // kill: alive false, def without a death clip -> destroyed (pending) at once
        var _b = _list[0];
        actor_kill(_b);
        assert_true(!_b.alive && _b.pending, "kill without a death clip destroys");
        actor_flush_destroyed();
    } finally {
        selftest__actor_cleanup();
    }
    return true;
}

function selftest_actor_registry_counts() {
    selftest__actor_defs();
    try {
        var _r = rng_stream_create("selftest_actor_reg", 99);
        var _defs = ["selftest_small", "selftest_mid", "selftest_big"];
        var _made = [];
        for (var _i = 0; _i < 300; _i++) array_push(_made, selftest__actor_make(_defs[_i mod 3], rng_range(_r, 0, 3000), rng_range(_r, 0, 3000)));
        for (var _s = 0; _s < 2000; _s++) {
            var _a = _made[rng_int(_r, 0, 299)];
            var _op = rng_int(_r, 0, 9);
            if (_op < 7) actor_set_pos(_a, clamp(_a.pos_x + rng_range(_r, -90, 90), 0, 3000), clamp(_a.pos_y + rng_range(_r, -90, 90), 0, 3000));
            else if (_op == 7) actor__set_tier(_a, (_a.tier == ActorTier.FAR) ? ActorTier.NEAR : ActorTier.FAR);
            else if (_op == 8) actor_set_map(_a, (_a.map_id == ACTOR_SELFTEST_MAP) ? ACTOR_SELFTEST_MAP + "2" : ACTOR_SELFTEST_MAP, _a.pos_x, _a.pos_y);
            else actor__set_tier(_a, ActorTier.NEAR);
        }
        // brute-force recount: every actor in exactly its map list, chunk bucket and (if hashed) cell bucket
        var _A = global.__actor;
        var _maps = [ACTOR_SELFTEST_MAP, ACTOR_SELFTEST_MAP + "2"];
        var _total = 0;
        for (var _m = 0; _m < 2; _m++) {
            var _R = _A.maps[$ _maps[_m]];
            if (_R == undefined) continue;
            _total += array_length(_R.list);
            for (var _k = 0; _k < array_length(_R.list); _k++) {
                var _b = _R.list[_k];
                assert_eq(_b.ix_map, _k, "ix_map");
                assert_eq(_b.map_id, _maps[_m], "map id");
                var _ch = ds_map_find_value(_R.chunks, _b.chunk_key);
                assert_true(is_array(_ch) && _b.ix_chunk >= 0 && _b.ix_chunk < array_length(_ch) && _ch[_b.ix_chunk] == _b, "chunk bucket");
                assert_eq(_b.chunk_key, actor__key(floor(_b.pos_x / CHUNK_PX), floor(_b.pos_y / CHUNK_PX)), "chunk key matches position");
                if (_b.in_hash) {
                    var _cs = _A.cfg.cell;
                    var _ce = ds_map_find_value(_R.cells, _b.cell_key);
                    assert_true(is_array(_ce) && _ce[_b.ix_cell] == _b, "cell bucket");
                    assert_eq(_b.cell_key, actor__key(floor(_b.pos_x / _cs), floor(_b.pos_y / _cs)), "cell key matches position (no hash drift)");
                } else assert_eq(_b.tier, ActorTier.FAR, "only Far actors are out of the hash");
            }
        }
        assert_eq(_total, 300, "300 actors over the two maps");
        var _kn = 0;
        var _kinds = [ActorKind.MONSTER, ActorKind.ANIMAL, ActorKind.NPC];
        for (var _q = 0; _q < 3; _q++) {
            var _l = _A.kinds[_kinds[_q]];
            for (var _z = 0; _z < array_length(_l); _z++) if (string_copy(_l[_z].map_id, 1, 9) == ACTOR_SELFTEST_MAP) { _kn += 1; assert_eq(_l[_z].ix_kind, _z, "ix_kind"); }
        }
        assert_eq(_kn, 300, "kind registries hold the 300");
    } finally {
        selftest__actor_cleanup();
    }
    return true;
}

function selftest_actor_save_roundtrip() {
    var _sim = rng_state_get(global.rng.sim);          // random looks draw from `sim`: leave the game's stream untouched
    try {
        // humanoids with random looks + a sheet actor, then export -> destroy -> import
        var _a = actor_create("dummy_humanoid", ACTOR_SELFTEST_MAP, 100.25, 200.5, { no_nudge: true });
        var _b = actor_create("dummy_static", ACTOR_SELFTEST_MAP, 300, 40, { no_nudge: true });
        var _t = actor_create("dummy_humanoid", ACTOR_SELFTEST_MAP, 5, 5, { no_nudge: true, transient: true });
        assert_true(_a != undefined && _b != undefined && _t != undefined, "created");
        actor_set_hp(_a, 7);
        _a.facing = ActorFacing.LEFT;
        _a.flags = 5;
        actor_set_faction_override(_b, "player");
        var _ida = _a.aid, _idb = _b.aid;
        var _layers = util_deep_copy(_a.anim.layers), _skin = _a.anim.tints[$ "skin"];
        var _data = actor__export(ACTOR_SELFTEST_MAP);
        assert_eq(array_length(_data), 2, "transient actor skipped");
        assert_true(!variable_struct_exists(_data[0], "hp"), "actors v2: no hp in the record (stats module owns vitals)");
        var _json = json_stringify({ format: 2, actors: _data });
        actor__destroy_map_now(ACTOR_SELFTEST_MAP);
        assert_true(actor_get(_ida) == undefined, "destroyed before load");
        var _next = global.idgen.next_id;
        var _n = actor__import(json_parse(_json).actors);
        assert_eq(_n, 2, "2 restored");
        var _a2 = actor_get(_ida), _b2 = actor_get(_idb);
        assert_true(_a2 != undefined && _b2 != undefined, "same ids");
        assert_near(_a2.pos_x, 100.25, 0.0001, "pos x");
        assert_near(_a2.pos_y, 200.5, 0.0001, "pos y");
        assert_eq(actor_get_hp(_a2), actor_get_hp_max(_a2), "hp restored by the stats module, not here (full after import)");
        assert_eq(_a2.facing, ActorFacing.LEFT, "facing");
        assert_eq(_a2.flags, 5, "flags");
        assert_eq(util_str_join(_a2.anim.layers, ","), util_str_join(_layers, ","), "look layers");
        assert_eq(_a2.anim.tints[$ "skin"], _skin, "look tint");
        assert_eq(actor_faction_of(_b2), "player", "faction override");
        assert_true(global.idgen.next_id >= _next, "id generator never moves backwards");
        // unknown def skipped and counted (two expected WARN lines)
        log_set_expected(true);
        _n = actor__import([{ aid: global.idgen.next_id + 10, def: "no_such_def", map: ACTOR_SELFTEST_MAP, x: 0, y: 0 }]);
        assert_eq(_n, 0, "unknown def skipped");
        assert_eq(global.__actor.load_skipped, 1, "skip counted");
    } finally {
        log_set_expected(false);
        actor__destroy_map_now(ACTOR_SELFTEST_MAP);
        rng_state_set(global.rng.sim, _sim);
    }
    return true;
}

function selftest_actor_facing() {
    selftest__actor_defs();
    try {
        var _a = selftest__actor_make("selftest_small", 0, 0);
        _a.facing = ActorFacing.DOWN;
        actor__face(_a, 50, 0);
        assert_eq(_a.facing, ActorFacing.RIGHT, "right");
        actor__face(_a, 40, 45);      // near-diagonal: keeps right (45 < 40 * 1.25)
        assert_eq(_a.facing, ActorFacing.RIGHT, "diagonal keeps right");
        actor__face(_a, 40, 41);
        assert_eq(_a.facing, ActorFacing.RIGHT, "diagonal keeps right (2)");
        actor__face(_a, 40, 60);      // clearly down
        assert_eq(_a.facing, ActorFacing.DOWN, "down");
        actor__face(_a, 45, 40);      // diagonal again: keeps down
        assert_eq(_a.facing, ActorFacing.DOWN, "diagonal keeps down");
        actor__face(_a, -60, 10);
        assert_eq(_a.facing, ActorFacing.LEFT, "left");
        actor__face(_a, 0.2, 0.3);    // below 1 px/s: unchanged
        assert_eq(_a.facing, ActorFacing.LEFT, "slow keeps facing");
        actor__face(_a, 0, -30);
        assert_eq(_a.facing, ActorFacing.UP, "up");
    } finally {
        selftest__actor_cleanup();
    }
    return true;
}

function selftest_actor_anim_fallback() {
    var _sim = rng_state_get(global.rng.sim);
    try {
        // dummy_humanoid's anim_map has no cast: cast -> idle; walk / death resolve to their own clips
        var _D = actor_def("dummy_humanoid");
        assert_true(_D != undefined, "def loaded");
        var _idle = anim_clip(_D.rig, "idle");
        assert_eq(_D.clip[ActorState.CAST], _idle, "cast falls back to idle");
        assert_eq(_D.clip[ActorState.WALK], anim_clip(_D.rig, "walk"), "walk");
        assert_eq(_D.clip[ActorState.DEAD], anim_clip(_D.rig, "death"), "death");
        var _a = actor_create("dummy_humanoid", ACTOR_SELFTEST_MAP, 0, 0, { no_nudge: true, transient: true });
        actor_set_state(_a, ActorState.CAST);
        actor__anim_update(_a, 1);
        assert_eq(_a.anim.P.clip, _idle, "player plays idle for cast");
        _a.facing = ActorFacing.LEFT;
        actor__set_state(_a, ActorState.WALK);
        actor__anim_update(_a, 1);
        assert_eq(_a.anim.P.clip, anim_clip(_D.rig, "walk"), "walk clip");
        assert_eq(_a.anim.P.dir, anim_dir(_D.rig, "left"), "left direction");
        // sheet def without a death animation: kill destroys at once
        var _s = actor_create("dummy_static", ACTOR_SELFTEST_MAP, 0, 0, { no_nudge: true, transient: true });
        assert_true(actor_def("dummy_static").clip[ActorState.DEAD] < 0, "dummy_static has no death clip");
        actor_kill(_s);
        assert_true(_s.pending, "destroyed at once");
        // humanoid kill: death clip, destroyed after it
        actor_kill(_a);
        assert_eq(_a.state, ActorState.DEAD, "dead state");
        for (var _i = 0; _i < 200 && !_a.pending; _i++) _a.tick_detailed(1);
        assert_true(_a.pending, "destroyed after the death clip");
    } finally {
        actor__destroy_map_now(ACTOR_SELFTEST_MAP);
        rng_state_set(global.rng.sim, _sim);
    }
    return true;
}

function selftest_actor_relations() {
    assert_eq(actor_faction_relation("player", "monsters"), ActorRel.HOSTILE, "player vs monsters");
    assert_eq(actor_faction_relation("monsters", "player"), ActorRel.HOSTILE, "monsters vs player");
    assert_eq(actor_faction_relation("player", "wildlife"), ActorRel.NEUTRAL, "player vs wildlife");
    assert_eq(actor_faction_relation("commoners", "commoners"), ActorRel.FRIENDLY, "same faction");
    assert_eq(actor_faction_relation("player", "no_such"), ActorRel.NEUTRAL, "unknown = neutral");
    selftest__actor_defs();
    try {
        var _m = selftest__actor_make("selftest_small", 0, 0);       // monsters
        var _c = selftest__actor_make("selftest_big", 10, 0);        // commoners
        assert_eq(actor_relation(_m, _c), ActorRel.HOSTILE, "monster -> commoner");
        actor_set_faction_override(_m, "commoners");                 // charm
        assert_eq(actor_relation(_m, _c), ActorRel.FRIENDLY, "override");
        var _out = array_create(4, undefined);
        actor_set_faction_override(_m, "");
        var _n = actor_query_radius(ACTOR_SELFTEST_MAP, 0, 0, 50, _out, ACTOR_KIND_ALL, _m.aid, true, _m.aid, 1 << ActorRel.HOSTILE);
        assert_eq(_n, 1, "relation filter finds the hostile commoner");
    } finally {
        selftest__actor_cleanup();
    }
    return true;
}

/// Step 20: every species row compiled, every variant def resolves its clips (all directions), corpse + 3 stages.
function selftest_actor_creature_art() {
    var _types = ["monsters", "animals"];
    var _dirs = ["down", "up", "right"];
    var _stages = ["fresh", "rotting", "bones"];
    for (var _t = 0; _t < 2; _t++) {
        var _ids = data_ids(_types[_t]);
        assert_true(array_length(_ids) > 0, _types[_t] + " loaded");
        for (var _i = 0; _i < array_length(_ids); _i++) {
            var _row = data_row(_types[_t], _ids[_i]);
            if (_row[$ "minion_only"] == true) {         // Step 25 part B: evolved form = the art of art_from, tinted and scaled
                assert_true(actor_def("undead_" + _row.id) != undefined, "def undead_" + _row.id);
                assert_true(asset_anim_exists("creature/undead_" + _row.art_from + "/idle_down"), _row.id + " art_from art");
                continue;
            }
            var _vars = actor__creature_variants(_row.id);
            for (var _v = 0; _v < array_length(_vars); _v++) {
                var _id = _vars[_v] + _row.id;
                assert_true(actor_def(_id) != undefined, "def " + _id);
                _id = _vars[_v] + (_row[$ "art_from"] ?? _row.id);      // Step 42: bosses reuse a species' art
                var _clips = _row.art.clips;
                for (var _c = 0; _c < array_length(_clips); _c++)
                    for (var _d = 0; _d < 3; _d++)
                        assert_true(asset_anim_exists("creature/" + _id + "/" + _clips[_c] + "_" + _dirs[_d]), _id + " " + _clips[_c] + " " + _dirs[_d]);
                for (var _s = 0; _s < 3; _s++) assert_true(asset_frame_exists("creature/" + _id + "/corpse_" + _stages[_s]), _id + " corpse " + _stages[_s]);
            }
        }
    }
    return true;
}

/// Step 20: raise blocks are consistent and every raisable species has an undead def with a rise clip.
function selftest_actor_creature_raise() {
    var _types = ["monsters", "animals"];
    for (var _t = 0; _t < 2; _t++) {
        var _ids = data_ids(_types[_t]);
        for (var _i = 0; _i < array_length(_ids); _i++) {
            var _row = data_row(_types[_t], _ids[_i]);
            var _r = _row[$ "raise"];
            assert_true(_r.tier >= 1 && _r.tier <= 10, _row.id + " tier");
            if (!_r.allowed && _r.requires == "") continue;      // gated rows (bandits) need the undead def too
            assert_true(is_string(_r.undead_def) && actor_def(_r.undead_def) != undefined, _row.id + " undead_def");
            assert_true(asset_anim_exists("creature/" + _r.undead_def + "/rise_down"), _row.id + " rise clip");
            if (_row.family == "bandit") assert_true(_r.allowed && _r.requires == "perk_dominion", _row.id + " bandits wait for the Dominion rite (Step 55)");
        }
    }
    var _w = data_row("monsters", "wolf");
    var _s1 = dev_bestiary_stats(_w, _w.level_min, false), _s2 = dev_bestiary_stats(_w, _w.level_min + 5, false), _se = dev_bestiary_stats(_w, _w.level_min, true);
    assert_true(_s2.hp > _s1.hp && _se.hp == _s1.hp * 2, "level growth and elite multiplier");
    return true;
}
