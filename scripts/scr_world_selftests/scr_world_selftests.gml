// scr_world_selftests (IDE folder World) — Step 11 selftests of the world runtime. Run: `selftest world`.
// Automatic (boot run, no world needed): file header + corrupt variants, world_test.bin decode of every layer, ring /
// radius / unload math, coordinates (negatives), fog bitset, region hysteresis on a synthetic grid.
// Manual-only (need the real world; world_selftests_after_load runs them once in DEBUG right after the boot load, or
// name them exactly: `selftest world.zone_lookup`): zone lookup vs brute force, map_enter state machine, deltas after
// unload / reload. Every test frees what it creates (buffer counters checked) and restores the state it touched.

#macro WST_OWNER "selftest_world"

/// @function selftest_register_world()
/// @description Registers the Step 11 selftests (obj_game DEBUG block).
function selftest_register_world() {
    selftest_register("world.header", selftest_world_header);
    selftest_register("world.test_chunk", selftest_world_test_chunk);
    selftest_register("world.ring_radius", selftest_world_ring_radius);
    selftest_register("world.coords", selftest_world_coords);
    selftest_register("world.fog_bitset", selftest_world_fog_bitset);
    selftest_register("world.region_hysteresis", selftest_world_region_hysteresis);
    selftest_register("world.zone_lookup", selftest_world_zone_lookup, true);
    selftest_register("world.map_enter", selftest_world_map_enter, true);
    selftest_register("world.deltas_reload", selftest_world_deltas_reload, true);
}

/// @function world_selftests_after_load()
/// @description DEBUG: the manual-only world tests, once, right after the boot load (results in the log + report).
function world_selftests_after_load() {
    var _names = ["world.zone_lookup", "world.map_enter", "world.deltas_reload"];
    var _pass = 0, _fail = [];
    for (var _i = 0; _i < array_length(_names); _i++) {
        var _r = selftest_run(_names[_i], true);
        if (_r.failed > 0) { array_push(_fail, _names[_i] + " :: " + _r.failed_msgs[0]); log_error("selftest", "FAIL " + _names[_i] + " :: " + _r.failed_msgs[0]); }
        else if (_r.passed > 0) _pass += 1;
    }
    var _line = "SELFTEST world (after load): " + string(_pass) + " passed, " + string(array_length(_fail)) + " failed";
    if (array_length(_fail) > 0) { log_error("selftest", _line); dev_overlay_badge(string(array_length(_fail)) + " world fail", c_red, -1); }
    else log_info("selftest", _line);
}

// ------------------------------------------------------------------------------------- helpers

/// Copy of a buffer (counted). Free with selftest__world_buf_free.
function selftest__world_buf_copy(_b, _size) {
    var _c = buffer_create(_size, buffer_fixed, 1);
    dev_count_create(DevRes.BUFFER, _size);
    buffer_copy(_b, 0, _size, _c, 0);
    return _c;
}

function selftest__world_buf_free(_b, _size) {
    if (_b != -1 && buffer_exists(_b)) { buffer_delete(_b); dev_count_destroy(DevRes.BUFFER, _size); }
}

/// Expected world_test.bin values at global tile (x, y): [terrain, object, above, variant, region, height].
function selftest__world_expect(_x, _y) {
    return [(_x + 2 * _y) mod 23, _x * 64 + _y, 65535 - _x - 64 * _y, (7 * _x + 13 * _y) mod 256, 1 + (_x >> 5), (4 * _x + _y) mod 256];
}

/// Header error of a corrupted copy of F (one u8 / u16 / u32 poked), or the header struct.
function selftest__world_header_with(_F, _off, _type, _val) {
    var _c = selftest__world_buf_copy(_F.buf, _F.size);
    buffer_poke(_c, _off, _type, _val);
    var _r = world__read_header(_c, _F.size);
    selftest__world_buf_free(_c, _F.size);
    return _r;
}

/// True if string s contains part.
function selftest__world_has(_s, _part) {
    return is_string(_s) && string_pos(_part, _s) > 0;
}

// ------------------------------------------------------------------------------------- automatic tests

/// world_test.bin: header fields; magic / format / layer table / index / truncation errors; inflate failure = -1.
function selftest_world_header() {
    var _b0 = dev_count_alive(DevRes.BUFFER);
    var _F = world_file_open(WORLD_TEST_REL);
    try {
        assert_true(_F.ok, "world_test.bin opens: " + _F.err);
        var _H = _F.H;
        assert_eq(_H.w, 64, "w");
        assert_eq(_H.h, 32, "h");
        assert_eq(_H.cw, 2, "cw");
        assert_eq(_H.ch, 1, "ch");
        assert_eq(_H.seed, 7, "seed");
        assert_eq(_H.gen, 1, "generator version");
        assert_eq(_H.bp_sha, string_repeat("0", 64), "blueprint sha (zeros in the fixture)");
        // corrupt variants (copies; the original stays valid)
        assert_true(selftest__world_has(selftest__world_header_with(_F, 0, buffer_u8, ord("X")), "magic"), "bad magic refused");
        assert_true(selftest__world_has(selftest__world_header_with(_F, 4, buffer_u16, 99), "format_version"), "unknown format refused");
        assert_true(selftest__world_has(selftest__world_header_with(_F, 18, buffer_u16, 3), "inconsistent"), "cw != w / 32 refused");
        assert_true(selftest__world_has(selftest__world_header_with(_F, 72, buffer_u8, ord("X")), "layer table"), "layer table refused");
        assert_true(selftest__world_has(selftest__world_header_with(_F, WORLD_HEADER_BYTES, buffer_u32, 999999), "index entry"), "index offset outside refused");
        assert_true(selftest__world_has(selftest__world_header_with(_F, WORLD_HEADER_BYTES + 8, buffer_u32, 4096), "index entry"), "index raw size refused");
        assert_true(selftest__world_has(world__read_header(_F.buf, 100), "too short"), "truncated header refused");
        assert_true(selftest__world_has(world__read_header(_F.buf, WORLD_HEADER_BYTES + 4), "truncated"), "truncated index refused");
        // a damaged zlib stream (half its length) does not inflate to 8192 bytes -> -1
        var _c = selftest__world_buf_copy(_F.buf, _F.size);
        var _len = buffer_peek(_c, WORLD_HEADER_BYTES + 4, buffer_u32);
        buffer_poke(_c, WORLD_HEADER_BYTES + 4, buffer_u32, max(1, _len div 2));
        var _F2 = { ok: true, buf: _c, size: _F.size, H: _H };
        var _raw = world_file_inflate(_F2, 0, 0);
        var _bad = (_raw == -1);
        if (!_bad) world_raw_free(_raw);
        selftest__world_buf_free(_c, _F.size);
        assert_true(_bad, "truncated chunk stream -> -1");
        assert_eq(world_file_inflate(_F, 5, 0), -1, "chunk outside the file -> -1");
    } finally {
        world_file_close(_F);
    }
    assert_eq(dev_count_alive(DevRes.BUFFER), _b0, "buffers freed");
    return true;
}

/// Every cell of both world_test.bin chunks, all six layers, against the fixture formulas (+ the pinned cell).
function selftest_world_test_chunk() {
    var _b0 = dev_count_alive(DevRes.BUFFER);
    var _F = world_file_open(WORLD_TEST_REL);
    try {
        assert_true(_F.ok, "world_test.bin opens: " + _F.err);
        var _offs = [WORLD_RAW_TERRAIN, WORLD_RAW_OBJECT, WORLD_RAW_ABOVE, WORLD_RAW_VARIANT, WORLD_RAW_REGION, WORLD_RAW_HEIGHT];
        var _wide = [false, true, true, false, false, false];
        for (var _cx = 0; _cx < 2; _cx++) {
            var _raw = world_file_inflate(_F, _cx, 0);
            assert_true(_raw != -1, "chunk " + string(_cx) + " inflates");
            var _bad = 0, _first = "";
            for (var _ly = 0; _ly < 32; _ly++) for (var _lx = 0; _lx < 32; _lx++) {
                var _o = (_ly << 5) | _lx;
                var _e = selftest__world_expect(_cx * 32 + _lx, _ly);
                for (var _l = 0; _l < 6; _l++) {
                    var _v = _wide[_l] ? buffer_peek(_raw, _offs[_l] + _o * 2, buffer_u16) : buffer_peek(_raw, _offs[_l] + _o, buffer_u8);
                    if (_v != _e[_l]) {
                        if (_bad == 0) _first = "layer " + string(_l) + " at " + string(_cx * 32 + _lx) + "," + string(_ly) + ": " + string(_v) + " != " + string(_e[_l]);
                        _bad += 1;
                    }
                }
            }
            if (_cx == 1) {                                           // pinned: chunk (1,0) local (3,5)
                var _p = (5 << 5) | 3;
                assert_eq(buffer_peek(_raw, WORLD_RAW_TERRAIN + _p, buffer_u8), 22, "pinned terrain");
                assert_eq(buffer_peek(_raw, WORLD_RAW_OBJECT + _p * 2, buffer_u16), 2245, "pinned object");
                assert_eq(buffer_peek(_raw, WORLD_RAW_ABOVE + _p * 2, buffer_u16), 65180, "pinned above");
                assert_eq(buffer_peek(_raw, WORLD_RAW_VARIANT + _p, buffer_u8), 54, "pinned variant");
                assert_eq(buffer_peek(_raw, WORLD_RAW_REGION + _p, buffer_u8), 2, "pinned region");
                assert_eq(buffer_peek(_raw, WORLD_RAW_HEIGHT + _p, buffer_u8), 145, "pinned height");
            }
            world_raw_free(_raw);
            assert_eq(_bad, 0, "chunk " + string(_cx) + " cells matching the formulas (first mismatch: " + _first + ")");
        }
    } finally {
        world_file_close(_F);
    }
    assert_eq(dev_count_alive(DevRes.BUFFER), _b0, "buffers freed");
    return true;
}

/// Ring order (nearest first, unique, (2r+1)² entries); a model of the streamer's rules on a walk: never more than
/// (2R+3)² = 81 resident, (2R+1)² = 49 after settling, no reload when stepping back over a chunk border.
function selftest_world_ring_radius() {
    var _R = 3;
    var _ring = world_stream_ring(_R);
    var _n = array_length(_ring) div 2;
    assert_eq(_n, 49, "ring radius 3 entries");
    assert_eq(_ring[0], 0, "first dx");
    assert_eq(_ring[1], 0, "first dy");
    var _seen = {};
    var _prev = 0;
    for (var _i = 0; _i < _n; _i++) {
        var _d = world_chebyshev(_ring[_i * 2], _ring[_i * 2 + 1], 0, 0);
        assert_true(_d >= _prev, "ring order nearest first at " + string(_i));
        _prev = _d;
        var _k = string(_ring[_i * 2]) + "," + string(_ring[_i * 2 + 1]);
        assert_true(!variable_struct_exists(_seen, _k), "ring entry unique " + _k);
        _seen[$ _k] = true;
    }
    assert_eq(array_length(world_stream_ring(0)), 2, "ring radius 0 = the centre");
    // streamer model on a 64×64 chunk grid (unlimited loads per step)
    var _cw = 64;
    var _res = {};
    var _cnt = 0, _max = 0, _loads = 0, _unloads = 0;
    var _path = [[10, 10], [11, 10], [12, 10], [12, 11], [11, 11], [12, 11], [11, 11], [20, 20], [0, 0], [63, 63], [62, 63], [63, 63]];
    for (var _s = 0; _s < array_length(_path); _s++) {
        var _cx = _path[_s][0], _cy = _path[_s][1];
        var _keys = variable_struct_get_names(_res);
        for (var _u = 0; _u < array_length(_keys); _u++) {
            var _ci = real(_keys[_u]);
            if (world_chebyshev(_ci mod _cw, _ci div _cw, _cx, _cy) > _R + 1) { variable_struct_remove(_res, _keys[_u]); _cnt -= 1; _unloads += 1; }
        }
        var _lb = _loads;
        for (var _k2 = 0; _k2 < _n; _k2++) {
            var _x = _cx + _ring[_k2 * 2], _y = _cy + _ring[_k2 * 2 + 1];
            if (_x < 0 || _y < 0 || _x >= _cw || _y >= _cw) continue;
            var _key = string(_y * _cw + _x);
            if (variable_struct_exists(_res, _key)) continue;
            _res[$ _key] = true;
            _cnt += 1;
            _loads += 1;
        }
        _max = max(_max, _cnt);
        if (_s == 0) assert_eq(_cnt, 49, "settled at radius 3");
        if (_s == 5 || _s == 6) assert_eq(_loads, _lb, "stepping back over a border loads nothing (step " + string(_s) + ")");
    }
    assert_true(_max <= 81, "resident never above 81 (max " + string(_max) + ")");
    assert_true(_max > 49, "the unload ring holds chunks (max " + string(_max) + ")");
    assert_eq(_cnt, 20, "corner (63,63): 4×4 + column 59 kept by the unload ring");
    assert_true(_unloads > 0, "far moves unload");
    return true;
}

/// Floor division for negatives (no >> on signed values), locals 0..31, tile centres.
function selftest_world_coords() {
    assert_eq(world_tile_of(-1), -1, "tile of -1 px");
    assert_eq(world_tile_of(-16), -1, "tile of -16 px");
    assert_eq(world_tile_of(-17), -2, "tile of -17 px");
    assert_eq(world_tile_of(15.9), 0, "tile of 15.9 px");
    assert_eq(world_chunk_of(-1), -1, "chunk of tile -1");
    assert_eq(world_chunk_of(-32), -1, "chunk of tile -32");
    assert_eq(world_chunk_of(-33), -2, "chunk of tile -33");
    assert_eq(world_chunk_of(2047), 63, "chunk of tile 2047");
    assert_eq(world_local_of(-1), 31, "local of -1");
    assert_eq(world_local_of(-32), 0, "local of -32");
    assert_eq(world_local_of(33), 1, "local of 33");
    assert_eq(world_tile_center_px(3), 56, "centre of tile 3");
    assert_eq(world_chebyshev(-2, 5, 3, 1), 5, "chebyshev");
    return true;
}

/// Bitset: set / is / count, edges, export -> import round trip, malformed import. The live bitset is restored.
function selftest_world_fog_bitset() {
    var _b0 = dev_count_alive(DevRes.BUFFER);
    var _keep = world_fog_export();
    try {
        world_fog_clear();
        assert_eq(world_fog_count(), 0, "cleared");
        assert_true(world_fog_set(0, 0), "first set");
        assert_true(!world_fog_set(0, 0), "second set reports not new");
        assert_true(world_fog_set(63, 63), "corner");
        assert_true(world_fog_set(7, 0) && world_fog_set(8, 0), "byte boundary");
        assert_true(!world_fog_set(64, 0) && !world_fog_set(-1, 3), "outside refused");
        assert_eq(world_fog_count(), 4, "count");
        assert_true(world_fog_is(7, 0) && world_fog_is(8, 0) && !world_fog_is(9, 0) && !world_fog_is(-1, 0), "is");
        var _s = world_fog_export();
        world_fog_clear();
        assert_true(world_fog_import(_s), "import");
        assert_eq(world_fog_count(), 4, "count after import");
        assert_true(world_fog_is(63, 63) && world_fog_is(0, 0), "bits after import");
        log_set_expected(true);
        var _bad = world_fog_import("QUJD");                        // 3 bytes
        log_set_expected(false);
        assert_true(!_bad && world_fog_count() == 0, "malformed import refused and cleared");
    } finally {
        log_set_expected(false);
        world_fog_import(_keep);
    }
    assert_eq(dev_count_alive(DevRes.BUFFER), _b0, "buffers freed");
    return true;
}

/// Synthetic grid (region 1 west of tile 1024, 2 east): crossing east switches 4 tiles past the border, crossing back
/// 4 tiles before it on the other side; dithering on the border never switches. The live grid is restored.
function selftest_world_region_hysteresis() {
    var _W = global.__world;
    var _keep_g = _W.rgrid, _keep_r = _W.regions;
    var _g = buffer_create(WORLD_RGRID * WORLD_RGRID, buffer_fixed, 1);
    dev_count_create(DevRes.BUFFER, WORLD_RGRID * WORLD_RGRID);
    try {
        for (var _gy = 0; _gy < WORLD_RGRID; _gy++) {
            buffer_fill(_g, _gy * WORLD_RGRID, buffer_u8, 1, WORLD_RGRID div 2);
            buffer_fill(_g, _gy * WORLD_RGRID + WORLD_RGRID div 2, buffer_u8, 2, WORLD_RGRID div 2);
        }
        _W.rgrid = _g;
        var _none = { index: 0, id: "", name_key: "world.region.none", lmin: 0, lmax: 0 };
        _W.regions = [_none, { index: 1, id: "a", name_key: "", lmin: 1, lmax: 2 }, { index: 2, id: "b", name_key: "", lmin: 3, lmax: 4 }];
        var _h = 4, _y = 500;
        assert_eq(world_region_at(1023, _y), 1, "grid west");
        assert_eq(world_region_at(1024, _y), 2, "grid east");
        assert_eq(world_region_decide(-1, 1030, _y, _h), 2, "no current: taken at once");
        var _cur = 1, _sw = -1;
        for (var _x = 1000; _x <= 1050; _x++) {
            var _n = world_region_decide(_cur, _x, _y, _h);
            if (_n != _cur && _sw < 0) _sw = _x;
            _cur = _n;
        }
        assert_eq(_sw, 1028, "eastward switch tile");
        _sw = -1;
        for (var _x2 = 1050; _x2 >= 1000; _x2--) {
            var _n2 = world_region_decide(_cur, _x2, _y, _h);
            if (_n2 != _cur && _sw < 0) _sw = _x2;
            _cur = _n2;
        }
        assert_eq(_sw, 1019, "westward switch tile");
        var _flips = 0;
        _cur = 1;
        for (var _k = 0; _k < 40; _k++) {
            var _n3 = world_region_decide(_cur, 1022 + (_k mod 4), _y, _h);    // 1022..1025: straddles the border
            if (_n3 != _cur) _flips += 1;
            _cur = _n3;
        }
        assert_eq(_flips, 0, "dithering on the border never switches");
        assert_eq(world_region_decide(1, 1100, _y, 0), 2, "hysteresis 0 switches at once");
    } finally {
        _W.rgrid = _keep_g;
        _W.regions = _keep_r;
        buffer_delete(_g);
        dev_count_destroy(DevRes.BUFFER, WORLD_RGRID * WORLD_RGRID);
    }
    return true;
}

// ------------------------------------------------------------------------------------- manual-only (real world)

/// 1000 points (half anywhere, half inside random zones' boxes): candidate lookup == brute force.
function selftest_world_zone_lookup() {
    assert_true(world_loaded(), "world loaded");
    var _Z = global.__world.zones;
    var _nz = array_length(_Z);
    assert_true(_nz > 0, "zones exist");
    var _hits = 0;
    for (var _i = 0; _i < 1000; _i++) {
        var _tx, _ty;
        if (_i < 500) {
            _tx = rng_hash(_i, 1, 0x2011) mod WORLD_TILES;
            _ty = rng_hash(_i, 2, 0x2011) mod WORLD_TILES;
        } else {
            var _q = _Z[rng_hash(_i, 3, 0x2011) mod _nz];
            _tx = _q.bx0 - 2 + (rng_hash(_i, 4, 0x2011) mod (_q.bx1 - _q.bx0 + 5));
            _ty = _q.by0 - 2 + (rng_hash(_i, 5, 0x2011) mod (_q.by1 - _q.by0 + 5));
        }
        var _a = world_zone_at(_tx, _ty);
        var _b = world__zone_at_brute(_tx, _ty);
        assert_eq(_a, _b, "zone at " + string(_tx) + "," + string(_ty));
        if (_a >= 0) _hits += 1;
    }
    assert_true(_hits > 100, "enough points inside zones (" + string(_hits) + ")");
    return true;
}

function selftest__world_on_entered(_p) {
    global.__wst_cap = { map_id: _p.map_id, from: _p.from, indoor: _p.indoor, kind: _p.kind };
}

function selftest__world_on_leaving(_p) {
    global.__wst_leave += 1;
}

/// Steps the fade until it ends (max frames). Returns frames used, -1 if it never ended.
function selftest__world_run_fade(_max) {
    for (var _f = 1; _f <= _max; _f++) {
        world_maps__fade_step();
        if (!world_maps_busy()) return _f;
    }
    return -1;
}

/// overworld -> test_interior (fade out, CUTSCENE ctx, switch at full black, fade in, map_entered indoor) -> back
/// with "@return" to the same tile. The interior's stored state is removed again (unless it existed before).
function selftest_world_map_enter() {
    assert_true(world_loaded() && world_maps_active(), "world active");
    assert_eq(world_maps_current_id(), WMAPS_OVERWORLD, "starts on the overworld");
    var _tx = world_tile_of(world_focus_x()), _ty = world_tile_of(world_focus_y());
    global.__wst_cap = undefined;
    global.__wst_leave = 0;
    evt_on("map_entered", WST_OWNER, selftest__world_on_entered);
    evt_on("map_leaving", WST_OWNER, selftest__world_on_leaving);
    // input_ctx_push/pop are queued until the next input_update (Step 03); the whole fade runs inside this one
    // frame, so the test reads the queued stack (pend_ctx), which is what the next frame will use.
    var _PI = global.__input;
    var _depth0 = array_length(_PI.pend_ctx);
    var _had = variable_struct_exists(global.__wmaps.states, "test_interior");      // a test visit is not a first visit
    try {
        assert_true(map_enter("no_such_map") != "", "unknown map refused");
        assert_true(map_enter(WMAPS_OVERWORLD) != "", "entering the current map refused");
        assert_eq(map_enter("test_interior"), "", "map_enter starts");
        assert_true(world_maps_busy(), "busy during the fade");
        assert_eq(global.__wst_leave, 1, "map_leaving emitted");
        assert_eq(_PI.pend_ctx[array_length(_PI.pend_ctx) - 1], InputCtx.CUTSCENE, "CUTSCENE context queued for the fade");
        assert_eq(_PI.pend_owner[array_length(_PI.pend_owner) - 1], WMAPS_FADE_CTX, "context owned by the fade");
        assert_true(map_enter("test_dungeon") != "", "second map_enter refused while fading");
        var _frames = round(world_cfg().fade_s / DT);
        for (var _f = 0; _f < _frames - 1; _f++) world_maps__fade_step();
        assert_eq(world_maps_current_id(), WMAPS_OVERWORLD, "still on the overworld before full black");
        world_maps__fade_step();
        assert_eq(world_maps_current_id(), "test_interior", "switched at full black");
        assert_true(global.__wst_cap == undefined, "map_entered only after the fade-in");
        assert_true(selftest__world_run_fade(200) > 0, "fade-in ends");
        assert_eq(array_length(_PI.pend_ctx), _depth0, "context popped (queued)");
        assert_true(is_struct(global.__wst_cap), "map_entered emitted");
        assert_eq(global.__wst_cap.map_id, "test_interior", "map_entered map_id");
        assert_eq(global.__wst_cap.from, WMAPS_OVERWORLD, "map_entered from");
        assert_true(global.__wst_cap.indoor, "test_interior is indoor");
        assert_true(world_maps_is_indoor(), "world_maps_is_indoor");
        assert_eq(world_maps_map().w, 20, "interior width");
        assert_true(array_length(world_maps_portals()) > 0, "interior portals");
        global.__wst_cap = undefined;
        assert_eq(map_enter(WMAPS_OVERWORLD, WMAPS_RETURN), "", "back starts");
        assert_true(selftest__world_run_fade(200) > 0, "back fade ends");
        assert_eq(world_maps_current_id(), WMAPS_OVERWORLD, "back on the overworld");
        assert_true(is_struct(global.__wst_cap) && !global.__wst_cap.indoor, "map_entered overworld, not indoor");
        assert_eq(world_tile_of(world_focus_x()), _tx, "returned to the same tile x");
        assert_eq(world_tile_of(world_focus_y()), _ty, "returned to the same tile y");
        assert_true(map_chunk_resident(world_maps_map(), world_chunk_of(_tx), world_chunk_of(_ty)), "focus chunk resident after return");
    } finally {
        evt_off_owner(WST_OWNER);
        if (world_maps_busy()) selftest__world_run_fade(200);
        if (world_maps_busy()) selftest__world_run_fade(200);
        if (world_loaded() && world_maps_active() && world_maps_current_id() != WMAPS_OVERWORLD) world_maps_switch_now(WMAPS_OVERWORLD, WMAPS_RETURN);
        if (!_had) variable_struct_remove(global.__wmaps.states, "test_interior");
    }
    return true;
}

/// Edit a tile of a resident overworld chunk, unload the chunk, reload it: the edit is back (journal applied on
/// install). The journal and the tile are restored.
function selftest_world_deltas_reload() {
    assert_true(world_loaded() && world_maps_active(), "world active");
    assert_eq(world_maps_current_id(), WMAPS_OVERWORLD, "on the overworld");
    var _M = world_maps_map();
    var _tx = world_tile_of(world_focus_x()), _ty = world_tile_of(world_focus_y());
    var _cx = world_chunk_of(_tx), _cy = world_chunk_of(_ty);
    assert_true(map_chunk_resident(_M, _cx, _cy), "focus chunk resident");
    var _t0 = map_get_terrain(_M, _tx, _ty);
    var _lava = map_terrain_id("lava");
    var _t1 = (_t0 == _lava) ? map_terrain_id("snow") : _lava;
    assert_true(_t1 >= 0, "test terrain exists");
    var _stash = map_journal_stash();
    map_journal_reindex(_M);
    try {
        assert_true(map_set_terrain(_M, _tx, _ty, _t1), "edit");
        assert_eq(map_journal_count(), 1, "journal holds the edit");
        var _S = global.__wstream;
        var _ix = array_get_index(_S.res, _cy * _M.cw + _cx);
        assert_true(_ix >= 0, "chunk in the streamer's list");
        world_stream__unload_at(_S, _ix);
        assert_true(!map_chunk_resident(_M, _cx, _cy), "unloaded");
        assert_true(world_stream_load_chunk(_cx, _cy), "reloaded");
        world_stream_flush_events();
        assert_eq(map_get_terrain(_M, _tx, _ty), _t1, "edit survives unload / reload");
        map_set_terrain(_M, _tx, _ty, _t0);
        assert_eq(map_get_terrain(_M, _tx, _ty), _t0, "restored");
    } finally {
        if (map_get_terrain(_M, _tx, _ty) != _t0) map_set_terrain(_M, _tx, _ty, _t0);
        map_journal_unstash(_stash);
    }
    return true;
}
