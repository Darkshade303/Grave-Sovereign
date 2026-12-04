// scr_map_selftests (IDE folder World) — Step 08 selftests of the map model, tile-def registry and chunk renderer.
// Run: `selftest map`. Every test builds its own small maps and renderers and frees them (counters must not move);
// the active map (map demo) and the delta journal are left exactly as they were.

/// @function selftest_register_map()
/// @description Registers the Step 08 selftests (called from obj_game's DEBUG block).
function selftest_register_map() {
    selftest_register("map.blob_masks", selftest_map_blob_masks);
    selftest_register("map.variant_stable", selftest_map_variant_stable);
    selftest_register("map.variant_weights", selftest_map_variant_weights);
    selftest_register("map.dirty_counts", selftest_map_dirty_counts);
    selftest_register("map.oob_defaults", selftest_map_oob_defaults);
    selftest_register("map.padding", selftest_map_padding);
    selftest_register("map.derived", selftest_map_derived);
    selftest_register("map.surface_loss", selftest_map_surface_loss);
    selftest_register("map.lru", selftest_map_lru);
    selftest_register("map.neighbour_requeue", selftest_map_neighbour_requeue);
    selftest_register("map.delta_roundtrip", selftest_map_delta_roundtrip);
    selftest_register("map.registry_fallback", selftest_map_registry_fallback);
    selftest_register("map.anim_vbuffers", selftest_map_anim_vbuffers);
}

// ------------------------------------------------------------------------------------- helpers

/// A w×h map filled with one terrain (bulk, finished). Caller destroys it.
function selftest__map_make(_w, _h, _terrain) {
    var _M = map_create(_w, _h, "selftest");
    var _t = map_terrain_id(_terrain);
    if (_t < 0) _t = 0;
    for (var _y = 0; _y < _h; _y++) for (var _x = 0; _x < _w; _x++) map_bulk_set(_M, MapLayer.TERRAIN, _x, _y, _t);
    map_bulk_finish(_M);
    return _M;
}

/// True if every visible chunk of R has current art.
function selftest__map_visible_done(_R) {
    var _M = _R.M;
    for (var _cy = _R.vcy0; _cy <= _R.vcy1; _cy++) {
        for (var _cx = _R.vcx0; _cx <= _R.vcx1; _cx++) {
            var _ci = _cy * _M.cw + _cx;
            if (chunk__needs(_R, _ci) || !surface_exists(_R.s_surf[_ci])) return false;
        }
    }
    return true;
}

/// Simulated frames (unlimited time, bakes_per_frame of R) until the visible set is baked. Returns frames, or -1.
function selftest__map_frames_to_visible(_R, _max_frames) {
    for (var _f = 1; _f <= _max_frames; _f++) {
        _R.frame += 1;
        chunk_pump(_R, 100000, _R.bpf);
        if (selftest__map_visible_done(_R)) return _f;
    }
    return -1;
}

/// Pumps until nothing in the interest area needs a bake (unlimited per frame). Returns frames.
function selftest__map_settle(_R, _max_frames) {
    for (var _f = 1; _f <= _max_frames; _f++) {
        _R.frame += 1;
        chunk_pump(_R, 100000, 100);
        if (chunk__pick(_R) == -1 && !_R.job.active) return _f;
    }
    return -1;
}

// ------------------------------------------------------------------------------------- tests

/// Blob-47: 47 distinct reduced masks, table matches the reduction, the known anchor tiles.
function selftest_map_blob_masks() {
    var _seen = {};
    var _n = 0;
    for (var _m = 0; _m < 256; _m++) {
        var _r = map_blob_reduce(_m);
        assert_eq(map_blob_reduce(_r), _r, "reduce is idempotent for " + string(_m));
        if (!variable_struct_exists(_seen, string(_r))) { _seen[$ string(_r)] = true; _n += 1; }
    }
    assert_eq(_n, 47, "47 reduced shapes");
    var _T = map__blob_table();
    assert_eq(_T[0], 0, "mask 0 -> tile 0 (empty)");
    assert_eq(_T[255], 46, "mask 255 -> tile 46 (full)");
    assert_eq(_T[2], 0, "a lone corner (NE) reduces to empty");
    assert_eq(_T[1 | 2 | 4], _T[map_blob_reduce(7)], "N+NE+E keeps its corner");
    assert_true(_T[1 | 4] != _T[1 | 2 | 4], "corner bit matters when both edges are set");
    for (var _k = 0; _k < 256; _k++) assert_true(_T[_k] >= 0 && _T[_k] < 47, "tile index in range for " + string(_k));
    var _D = global.__mapdefs;
    for (var _j = 0; _j < 256; _j++) assert_true(_D.m2t[_j] >= 0 && _D.m2t[_j] < 47, "registry mask table in range");
    return true;
}

/// The inlined roll equals the Step 02 hash, is stable, and a cell's variant only depends on (x, y, seed).
function selftest_map_variant_stable() {
    var _pts = [[0, 0, 0], [1, 0, 0], [0, 1, 0], [31, 31, 7], [2047, 2047, 255], [123, 456, 42], [65535, 3, 9]];
    for (var _i = 0; _i < array_length(_pts); _i++) {
        var _p = _pts[_i];
        assert_eq(map_roll(_p[0], _p[1], _p[2]), (rng_hash(_p[0], _p[1], _p[2]) >> 22) & 1023, "map_roll == rng_hash >> 22 at " + string(_p));
        assert_eq(map_roll(_p[0], _p[1], _p[2]), map_roll(_p[0], _p[1], _p[2]), "stable");
    }
    var _M = selftest__map_make(64, 64, "grass_lush");
    try {
        var _a = map_variant_at(_M, 40, 10);
        var _r = map__rolls(_M, 1);
        assert_eq(buffer_peek(_r, (((10 & 31) << 5) | (40 & 31)) << 1, buffer_u16), map_roll(40, 10, 0), "roll cache == map_roll");
        map_set_terrain(_M, 41, 10, map_terrain_id("sand"));              // neighbour edit must not move this cell's variant
        assert_eq(map_variant_at(_M, 40, 10), _a, "variant unchanged by a neighbour edit");
        map_set_terrain(_M, 41, 10, map_terrain_id("grass_lush"));
        var _M2 = selftest__map_make(64, 64, "grass_lush");
        try {
            for (var _k = 0; _k < 50; _k++) assert_eq(map_variant_at(_M2, _k, _k + 3), map_variant_at(_M, _k, _k + 3), "same cell -> same variant in another map");
        } catch (_e2) { map_destroy(_M2); throw _e2; }
        map_destroy(_M2);
    } catch (_ex) { map_destroy(_M); throw _ex; }
    map_destroy(_M);
    return true;
}

/// 100,000 rolls: each variant's share within ±5 % (relative) of its weight: equal weights, a 1:2:3:4 table and every
/// distinct weight table of the registry (Python mirror of this exact sample: worst 3.0 %, equal 1.5 %).
function selftest_map_variant_weights() {
    var _real = global.__mapdefs;
    var _D = map__defs_create();
    var _tested = 0;
    try {
        global.__mapdefs = _D;
        map__defs_terrains(_D, { blend_priority: ["st_a", "st_eq"], terrains: {
            st_a: { variants: 4, weights: [1, 2, 3, 4], move_cost: 1 },
            st_eq: { variants: 8, move_cost: 1 } } });                       // no weights = equal
        map__defs_layout(_D);
        selftest__map_weights_check(0, [1, 2, 3, 4]);
        selftest__map_weights_check(1, [1, 1, 1, 1, 1, 1, 1, 1]);
        _tested += 2;
        global.__mapdefs = _real;
        var _done = {};                                        // each distinct weight table once (boot time)
        for (var _t = 0; _t < _real.t_count; _t++) {
            var _w = _real.t_weights[_t];
            if (_w == undefined || _real.t_magenta[_t]) continue;
            var _nv = _real.t_variants[_t];
            var _ws = array_create(_nv, 0);
            for (var _i = 0; _i < _nv; _i++) _ws[_i] = max(0, _w[_i]);
            var _key = string(_ws);
            if (variable_struct_exists(_done, _key)) continue;
            _done[$ _key] = true;
            selftest__map_weights_check(_t, _ws);
            _tested += 1;
        }
    } catch (_ex) { global.__mapdefs = _real; throw _ex; }
    global.__mapdefs = _real;
    assert_true(_tested >= 1, "at least one weight table tested");
    return true;
}

function selftest__map_weights_check(_t, _ws) {
    var _nv = array_length(_ws);
    var _cnt = array_create(_nv, 0);
    var _N = 100000;
    for (var _i = 0; _i < _N; _i++) {
        var _v = map_variant_pick(_t, map_roll(_i mod 317, _i div 317, 0));
        assert_true(_v >= 0 && _v < _nv, "variant in range");
        _cnt[_v] += 1;
    }
    var _sum = 0;
    for (var _j = 0; _j < _nv; _j++) _sum += _ws[_j];
    if (_sum <= 0) return;
    for (var _k = 0; _k < _nv; _k++) {
        var _exp = _ws[_k] / _sum;
        var _got = _cnt[_k] / _N;
        if (_exp == 0) { assert_eq(_cnt[_k], 0, "weight 0 never picked"); continue; }
        assert_true(abs(_got - _exp) <= _exp * 0.05, "terrain " + string(_t) + " variant " + string(_k) + ": " + string_format(_got, 1, 4)
            + " vs " + string_format(_exp, 1, 4));
    }
}

/// Interior / border / corner tiles dirty 1 / 2 / 4 chunks; the owning chunk's version moves exactly once.
function selftest_map_dirty_counts() {
    var _M = selftest__map_make(96, 96, "grass_lush");
    try {
        var _sand = map_terrain_id("sand");
        var _cases = [[48, 48, 1], [63, 48, 2], [32, 48, 2], [48, 63, 2], [63, 63, 4], [32, 32, 4]];
        for (var _i = 0; _i < array_length(_cases); _i++) {
            var _c = _cases[_i];
            var _rs = array_create(_M.n, 0);
            var _vs = array_create(_M.n, 0);
            array_copy(_rs, 0, _M.c_rstamp, 0, _M.n);
            array_copy(_vs, 0, _M.c_ver, 0, _M.n);
            assert_true(map_set_terrain(_M, _c[0], _c[1], _sand), "edit applied");
            var _dirty = 0, _ver = 0;
            for (var _k = 0; _k < _M.n; _k++) {
                if (_M.c_rstamp[_k] != _rs[_k]) _dirty += 1;
                _ver += _M.c_ver[_k] - _vs[_k];
            }
            assert_eq(_dirty, _c[2], "tile " + string(_c[0]) + "," + string(_c[1]) + " dirties " + string(_c[2]) + " chunk(s)");
            assert_eq(_ver, 1, "one version bump");
            assert_eq(_M.c_ver[(_c[1] >> 5) * _M.cw + (_c[0] >> 5)] - _vs[(_c[1] >> 5) * _M.cw + (_c[0] >> 5)], 1, "bump on the owning chunk");
            assert_true(!map_set_terrain(_M, _c[0], _c[1], _sand), "same value: no change");
        }
    } catch (_ex) { map_destroy(_M); throw _ex; }
    map_destroy(_M);
    return true;
}

/// Out of bounds and non-resident reads return the documented defaults; writes there are refused.
function selftest_map_oob_defaults() {
    var _M = selftest__map_make(40, 40, "grass_lush");
    try {
        var _void = _M.void_id;
        var _pts = [[-1, 0], [0, -1], [40, 0], [0, 40], [100000, 5], [-70000, -70000], [63, 63]];
        for (var _i = 0; _i < array_length(_pts); _i++) {
            var _x = _pts[_i][0], _y = _pts[_i][1];
            if (_x < _M.pw && _y < _M.ph && _x >= 0 && _y >= 0) {
                assert_eq(map_get_terrain(_M, _x, _y), _void, "padding cell is void");
                continue;
            }
            assert_eq(map_get_terrain(_M, _x, _y), _void, "terrain default at " + string(_pts[_i]));
            assert_eq(map_get_object(_M, _x, _y), 0, "object default");
            assert_eq(map_get_above(_M, _x, _y), 0, "above default");
            assert_eq(map_get_variant(_M, _x, _y), 0, "variant default");
            assert_true((map_get_flags(_M, _x, _y) & MAP_F_SOLID) != 0, "flags default solid");
            assert_eq(map_cost_in(_M, _x, _y), MAP_COST_BLOCKED, "cost default blocked");
            assert_true(map_is_solid_in(_M, _x, _y), "solid outside");
            assert_true(!map_set_terrain(_M, _x, _y, 1), "write refused");
        }
        map_chunk_unload(_M, 0, 0);
        assert_true(!map_chunk_resident(_M, 0, 0), "unloaded");
        assert_eq(map_get_terrain(_M, 5, 5), _void, "non-resident -> void");
        assert_eq(map_cost_in(_M, 5, 5), MAP_COST_BLOCKED, "non-resident -> blocked");
        assert_true(!map_set_object(_M, 5, 5, 1), "write to non-resident refused");
        assert_eq(map_chunk_version(_M, -1, 0), -1, "version outside -> -1");
        var _act = map_active();
        if (_act == undefined) assert_true(map_is_solid(3, 3) && map_cost(3, 3) == MAP_COST_BLOCKED, "no active map -> solid, blocked");
    } catch (_ex) { map_destroy(_M); throw _ex; }
    map_destroy(_M);
    return true;
}

/// 100×70 -> 4×3 chunks; padding = void; the edge of the real area is writable, the padding is not.
function selftest_map_padding() {
    map_pool_trim();                              // Step 11: pooled buffers would be reused instead of created
    var _b0 = dev_count_alive(DevRes.BUFFER);
    var _M = map_create(100, 70, "selftest");
    try {
        assert_eq(_M.cw, 4, "4 chunks wide");
        assert_eq(_M.ch, 3, "3 chunks tall");
        assert_eq(_M.pw, 128, "padded width");
        assert_eq(_M.ph, 96, "padded height");
        assert_eq(_M.resident, 12, "12 chunks resident");
        assert_eq(dev_count_alive(DevRes.BUFFER) - _b0, 12, "12 chunk buffers (template freed)");
        assert_eq(map_get_terrain(_M, 127, 95), _M.void_id, "far padding corner void");
        assert_eq(map_get_terrain(_M, 50, 50), _M.void_id, "new map is void");
        assert_true(map_set_terrain(_M, 99, 69, map_terrain_id("sand")), "last real cell writable");
        assert_true(!map_set_terrain(_M, 100, 69, map_terrain_id("sand")), "padding not writable (x)");
        assert_true(!map_set_terrain(_M, 99, 70, map_terrain_id("sand")), "padding not writable (y)");
        assert_eq(map_bytes(_M) >= 12 * MAP_CHUNK_BYTES, true, "bytes count the chunks");
    } catch (_ex) { map_destroy(_M); throw _ex; }
    map_destroy(_M);
    assert_eq(dev_count_alive(DevRes.BUFFER), _b0, "every buffer freed");
    return true;
}

/// Flags and cost follow terrain metadata and object footprints (add, then remove).
function selftest_map_derived() {
    var _D = global.__mapdefs;
    var _M = selftest__map_make(64, 64, "grass_lush");
    try {
        for (var _t = 0; _t < _D.t_count; _t++) {
            map_set_terrain(_M, 20, 20, _t);
            assert_eq(map_get_flags(_M, 20, 20), _D.t_flags[_t], "flags of " + _D.t_name[_t]);
            assert_eq(map_cost_in(_M, 20, 20), _D.t_costb[_t], "cost of " + _D.t_name[_t]);
            assert_eq(map_is_solid_in(_M, 20, 20), (_D.t_flags[_t] & MAP_F_SOLID) != 0, "solid of " + _D.t_name[_t]);
        }
        map_set_terrain(_M, 20, 20, map_terrain_id("grass_lush"));
        // the largest solid prop
        var _best = 0, _area = 0;
        for (var _p = 1; _p <= _D.p_count; _p++) {
            if (!_D.p_solid[_p]) continue;
            if (_D.p_fw[_p] * _D.p_fh[_p] > _area) { _area = _D.p_fw[_p] * _D.p_fh[_p]; _best = _p; }
        }
        if (_best > 0) {
            var _fw = _D.p_fw[_best], _fh = _D.p_fh[_best];
            var _ax = 31, _ay = 33;                            // straddles the chunk border
            assert_true(map_set_object(_M, _ax, _ay, _best), "object placed");
            for (var _y = _ay - _fh + 1; _y <= _ay; _y++) for (var _x = _ax; _x < _ax + _fw; _x++) {
                assert_true((map_get_flags(_M, _x, _y) & MAP_F_SOLID_O) != 0, "footprint " + string(_x) + "," + string(_y) + " solid");
                assert_eq(map_cost_in(_M, _x, _y), MAP_COST_BLOCKED, "footprint blocked");
                assert_eq(map_get_flags(_M, _x, _y) & MAP_F_BUILDABLE, 0, "footprint not buildable");
            }
            assert_true((map_get_flags(_M, _ax + _fw, _ay) & MAP_F_SOLID_O) == 0, "right of the footprint free");
            assert_true((map_get_flags(_M, _ax, _ay + 1) & MAP_F_SOLID_O) == 0, "below the footprint free");
            // bulk path agrees with the edit path
            map_rederive_all(_M);
            assert_true((map_get_flags(_M, _ax + _fw - 1, _ay - _fh + 1) & MAP_F_SOLID_O) != 0, "bulk derive keeps the footprint");
            assert_true(map_set_object(_M, _ax, _ay, 0), "object removed");
            for (var _y2 = _ay - _fh + 1; _y2 <= _ay; _y2++) for (var _x2 = _ax; _x2 < _ax + _fw; _x2++) {
                assert_eq(map_get_flags(_M, _x2, _y2), _D.t_flags[map_get_terrain(_M, _x2, _y2)], "footprint cleared");
                assert_eq(map_cost_in(_M, _x2, _y2), _D.t_costb[map_get_terrain(_M, _x2, _y2)], "cost restored");
            }
        }
    } catch (_ex) { map_destroy(_M); throw _ex; }
    map_destroy(_M);
    return true;
}

/// After every surface is freed, the visible chunks re-bake within ceil(visible / bakes_per_frame) frames, visible first.
function selftest_map_surface_loss() {
    var _s0 = dev_count_alive(DevRes.SURFACE);
    var _M = selftest__map_make(128, 128, "grass_lush");
    var _R = chunk_renderer_create(_M, 16, 2, 3);
    try {
        chunk_set_view(_R, CHUNK_PX - VIEW_W / 2, CHUNK_PX - VIEW_H / 2, VIEW_W, VIEW_H);      // 2×2 visible
        var _vis = (_R.vcx1 - _R.vcx0 + 1) * (_R.vcy1 - _R.vcy0 + 1);
        assert_eq(_vis, 4, "4 visible chunks");
        var _f = selftest__map_frames_to_visible(_R, 50);
        assert_true(_f > 0 && _f <= ceil(_vis / _R.bpf), "first bake of the visible set in " + string(_f) + " frames");
        assert_true(selftest__map_settle(_R, 100) > 0, "ring settles");
        var _freed = chunk_free_all_surfaces(_R);
        assert_true(_freed >= _vis, "surfaces freed");
        assert_eq(array_length(_R.surf_list), 0, "loss detected: no surface listed");
        assert_eq(_R.surf_count, 0, "surface count back to 0");
        var _f2 = selftest__map_frames_to_visible(_R, 50);
        assert_true(_f2 > 0 && _f2 <= ceil(_vis / _R.bpf), "visible re-baked in " + string(_f2) + " frames (<= " + string(ceil(_vis / _R.bpf)) + ")");
    } catch (_ex) { chunk_renderer_destroy(_R); map_destroy(_M); throw _ex; }
    chunk_renderer_destroy(_R);
    map_destroy(_M);
    assert_eq(dev_count_alive(DevRes.SURFACE), _s0, "every surface freed");
    return true;
}

/// Cache cap is never exceeded; the least recently used chunk outside the interest area is the one evicted.
function selftest_map_lru() {
    var _s0 = dev_count_alive(DevRes.SURFACE);
    var _M = selftest__map_make(32 * 8, 32, "grass_lush");
    var _R = chunk_renderer_create(_M, 4, 2, 3);
    try {
        for (var _c = 0; _c < 8; _c++) {
            chunk_set_view(_R, _c * CHUNK_PX + 16, 0, VIEW_W, VIEW_H);                         // 1 visible + ring
            assert_true(selftest__map_settle(_R, 50) > 0, "settled at chunk " + string(_c));
            assert_true(_R.surf_count <= _R.cap, "cap respected (" + string(_R.surf_count) + ")");
            assert_eq(_R.surf_count, array_length(_R.surf_list), "count matches the list");
            assert_true(_R.s_baked[_c] && surface_exists(_R.s_surf[_c]), "visible chunk baked");
        }
        assert_true(_R.evictions > 0, "evictions happened");
        assert_true(!_R.s_baked[0] && !_R.s_baked[1] && !_R.s_baked[2], "oldest chunks evicted");
        assert_true(_R.s_baked[6] && _R.s_baked[7], "newest chunks kept");
    } catch (_ex) { chunk_renderer_destroy(_R); map_destroy(_M); throw _ex; }
    chunk_renderer_destroy(_R);
    map_destroy(_M);
    assert_eq(dev_count_alive(DevRes.SURFACE), _s0, "every surface freed");
    return true;
}

/// A baked chunk re-bakes when a neighbour chunk leaves or arrives (Step 11 streaming), and after an edit of a
/// border tile of its neighbour.
function selftest_map_neighbour_requeue() {
    var _M = selftest__map_make(96, 96, "grass_lush");
    var _R = chunk_renderer_create(_M, 16, 2, 3);
    try {
        chunk_set_view(_R, CHUNK_PX + 16, CHUNK_PX + 16, VIEW_W, VIEW_H);                     // centre chunk 1,1
        assert_true(selftest__map_settle(_R, 50) > 0, "settled");
        var _c = 1 * _M.cw + 1;
        assert_true(!chunk__needs(_R, _c), "centre baked");
        var _rb = _R.rebakes_total;
        map_chunk_unload(_M, 0, 0);
        _R.frame += 1;
        chunk_pump(_R, 100000, 0);                                                             // detection only
        assert_true(chunk__needs(_R, _c), "neighbour left -> centre stale");
        assert_true(selftest__map_settle(_R, 50) > 0, "re-settled");
        assert_true(_R.rebakes_total > _rb, "centre re-baked");
        map_chunk_load(_M, 0, 0);
        _R.frame += 1;
        chunk_pump(_R, 100000, 0);
        assert_true(chunk__needs(_R, _c), "neighbour arrived -> centre stale");
        assert_true(selftest__map_settle(_R, 50) > 0, "re-settled");
        map_set_terrain(_M, 63, 40, map_terrain_id("sand"));                                    // right border of chunk 1,1
        assert_true(chunk__needs(_R, _c) && chunk__needs(_R, _c + 1), "border edit stales both chunks");
        assert_true(!chunk__needs(_R, _c - 1), "the far neighbour stays clean");
    } catch (_ex) { chunk_renderer_destroy(_R); map_destroy(_M); throw _ex; }
    chunk_renderer_destroy(_R);
    map_destroy(_M);
    return true;
}

/// Edits -> journal -> world_delta save -> load -> journal equal -> applied to a fresh map = same tiles; ids remap by name.
function selftest_map_delta_roundtrip() {
    var _saved = map_journal_stash();
    var _M = selftest__map_make(64, 64, "grass_lush");
    var _M2 = selftest__map_make(64, 64, "grass_lush");
    selftest__save_begin();
    try {
        map_journal_clear();
        _M.log_deltas = true;
        var _sand = map_terrain_id("sand");
        var _rock = map_terrain_id("rock");
        var _p = (map_prop_count() > 0) ? 1 : 0;
        map_set_terrain(_M, 3, 4, _sand);
        map_set_terrain(_M, 3, 4, _rock);                                                     // de-duplicated: latest wins
        map_set_terrain(_M, 40, 33, _sand);
        if (_p > 0) map_set_object(_M, 10, 12, _p);
        map_set_above(_M, 11, 12, _p);
        var _n = map_journal_count();
        assert_eq(_n, (_p > 0) ? 4 : 3, "journal de-duplicates");
        var _before = map_journal_entries();
        var _reg = save__reg_create();
        save__reg_add(_reg, "world_delta", 1, save__world_delta_save, save__world_delta_load, undefined, 30, []);
        var _w = selftest__save_write(_reg, "map_delta");
        assert_true(_w.ok, "write ok: " + _w.reason);
        map_journal_clear();
        var _l = selftest__save_load(_reg, "map_delta");
        assert_true(_l.ok, "load ok: " + _l.err);
        assert_eq(map_journal_count(), _n, "journal restored");
        var _after = map_journal_entries();
        for (var _i = 0; _i < _n; _i++) assert_eq(string(_after[_i]), string(_before[_i]), "entry " + string(_i));
        map_journal_apply(_M2);
        assert_eq(map_get_terrain(_M2, 3, 4), _rock, "applied terrain (latest)");
        assert_eq(map_get_terrain(_M2, 40, 33), _sand, "applied terrain");
        if (_p > 0) assert_eq(map_get_object(_M2, 10, 12), _p, "applied object");
        assert_eq(map_get_above(_M2, 11, 12), _p, "applied above");
        // remap by name: the save's table says id <sand> is "rock"
        map_journal_clear();
        map_set_terrain(_M, 50, 50, _sand);
        var _buf = map_delta_write();
        var _names = map_delta_names();
        var _tn = _names.terrain;
        _tn[_sand] = "rock";
        var _r = map_delta_read(_buf, _tn, _names.objects);
        map_delta_free(_buf);
        assert_eq(_r.count, 1, "one record read");
        var _e = map_journal_entries();
        assert_eq(_e[0][3], _rock, "id remapped by name");
        // an unknown name drops the record
        map_journal_clear();
        map_set_terrain(_M, 51, 50, _sand);
        _buf = map_delta_write();
        _tn[_sand] = "no_such_terrain_xyz";
        log_set_expected(true);
        _r = map_delta_read(_buf, _tn, _names.objects);
        log_set_expected(false);
        map_delta_free(_buf);
        assert_eq(_r.dropped, 1, "unknown name dropped");
        assert_eq(map_journal_count(), 0, "nothing kept");
    } catch (_ex) {
        log_set_expected(false);
        selftest__save_end();
        map_journal_unstash(_saved);
        map_destroy(_M);
        map_destroy(_M2);
        throw _ex;
    }
    selftest__save_end();
    map_journal_unstash(_saved);
    map_destroy(_M);
    map_destroy(_M2);
    return true;
}

/// A terrain without metadata and ids the registry does not know: magenta def (solid, blocked), one log line per
/// terrain, bakes never fail.
function selftest_map_registry_fallback() {
    var _real = global.__mapdefs;
    var _D = map__defs_create();
    var _uniq = "st_missing_" + string(get_timer());
    var _w0 = log_count(LogLevel.WARN);
    log_set_expected(true);
    try {
        global.__mapdefs = _D;
        map__defs_terrains(_D, { blend_priority: ["st_ok", _uniq], terrains: { st_ok: { move_cost: 1.5, buildable: true } } });
        map__defs_layout(_D);
        assert_eq(log_count(LogLevel.WARN) - _w0, 1, "one WARN for the missing terrain");
        var _D2 = map__defs_create();
        map__defs_terrains(_D2, { blend_priority: ["st_ok", _uniq], terrains: { st_ok: { move_cost: 1.5 } } });
        assert_eq(log_count(LogLevel.WARN) - _w0, 1, "logged once (second build silent)");
        assert_true(!_D.t_magenta[0], "st_ok has a def");
        assert_eq(_D.t_costb[0], 48, "cost 1.5 x 32");
        assert_true(_D.t_magenta[1], "missing terrain is magenta");
        assert_eq(_D.t_flags[1], MAP_F_SOLID_T, "magenta is solid");
        assert_eq(_D.t_costb[1], MAP_COST_BLOCKED, "magenta is blocked");
        assert_eq(_D.t_base0[1], _D.as_ph, "magenta draws the placeholder aset");
        assert_eq(_D.t_base0[200], _D.as_ph, "unknown id draws the placeholder aset");
        assert_eq(map_terrain_name(200), "#200", "unknown id name");
        assert_eq(map_variant_pick(200, 77), 0, "unknown id variant 0");
        assert_true(_D.t_prio[200] < _D.t_prio[0], "unknown ids rank below every real terrain");
    } catch (_ex) { log_set_expected(false); global.__mapdefs = _real; throw _ex; }
    global.__mapdefs = _real;
    log_set_expected(false);
    // a chunk full of unknown ids bakes with the real registry (placeholders, no crash)
    var _s0 = dev_count_alive(DevRes.SURFACE);
    var _M = map_create(32, 32, "selftest");
    var _R = chunk_renderer_create(_M, 2, 2, 3);
    try {
        for (var _y = 0; _y < 32; _y++) for (var _x = 0; _x < 32; _x++) map_bulk_set(_M, MapLayer.TERRAIN, _x, _y, 200 + ((_x + _y) & 7));
        map_bulk_set(_M, MapLayer.OBJECT, 5, 5, 60000);
        map_bulk_finish(_M);
        assert_true(map_is_solid_in(_M, 5, 5), "unknown object is solid");
        log_set_expected(true);
        var _ms = chunk_bake_now(_R, 0, 0);
        log_set_expected(false);
        assert_true(_ms >= 0, "bake of unknown ids completed");
        assert_true(_R.s_baked[0] && surface_exists(_R.s_surf[0]), "surface baked");
    } catch (_ex2) { log_set_expected(false); chunk_renderer_destroy(_R); map_destroy(_M); throw _ex2; }
    chunk_renderer_destroy(_R);
    map_destroy(_M);
    assert_eq(dev_count_alive(DevRes.SURFACE), _s0, "every surface freed");
    return true;
}

/// Animated cells are drawn from frozen vertex buffers (one per bucket frame), not per tile; every buffer is freed
/// with the renderer (the draw itself is checked in game: F3 `chunks: anim`). Needs an animated terrain in the registry (water / lava); without art it only checks cleanup.
function selftest_map_anim_vbuffers() {
    var _D = global.__mapdefs;
    var _t = -1;
    for (var _i = 1; _i < _D.t_count; _i++) if (_D.t_anim[_i] && !_D.t_magenta[_i]) { _t = _i; break; }
    var _v0 = dev_count_alive(DevRes.VBUFFER);
    var _s0 = dev_count_alive(DevRes.SURFACE);
    var _M = selftest__map_make(64, 32, (_t == -1) ? "grass_lush" : _D.t_name[_t]);
    var _R = chunk_renderer_create(_M, 8, 2, 3);
    try {
        chunk_set_view(_R, 16, 16, VIEW_W, VIEW_H);
        assert_true(selftest__map_settle(_R, 100) > 0, "settled");
        var _L = _R.s_lists[0];
        assert_true(_L != undefined, "chunk 0 has lists");
        if (_t != -1) {
            assert_true(_L.t_n >= 1024, "every cell of an all-" + _D.t_name[_t] + " chunk is animated (" + string(_L.t_n) + " ops)");
            assert_true(_L.vb_ok, "vertex buffers built (no per-tile fallback)");
            assert_true(_L.bk_count >= 1 && _L.bk_count <= 8, "buckets: " + string(_L.bk_count));
            var _ops = 0;
            for (var _b = 0; _b < _L.bk_count; _b++) _ops += _L.bk_n[_b];
            assert_eq(_ops, _L.t_n, "every op is in one bucket");
            assert_true(dev_count_alive(DevRes.VBUFFER) > _v0, "buffers counted");
        } else {
            log_warn("selftest", "map.anim_vbuffers: no animated terrain in the registry: build path not covered (expected without art)");
        }
    } catch (_ex) { chunk_renderer_destroy(_R); map_destroy(_M); throw _ex; }
    chunk_renderer_destroy(_R);
    map_destroy(_M);
    assert_eq(dev_count_alive(DevRes.VBUFFER), _v0, "every vertex buffer freed");
    assert_eq(dev_count_alive(DevRes.SURFACE), _s0, "every surface freed");
    return true;
}
