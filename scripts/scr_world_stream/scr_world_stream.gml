// scr_world_stream (IDE folder World) — Step 11 world runtime, part 2: chunk streaming of the overworld around the
// focus, discovery (fog) bitset, region / zone tracking.
//
// Streaming: chunks within Chebyshev radius R = world.stream_radius (3) of the focus chunk load, nearest first, at most
// world.loads_per_frame (2) and world.load_ms (1.5 ms) per frame (one load always runs); chunks beyond R + 1 unload, so
// at most (2R + 3)² = 81 are resident. A load = inflate (world_chunk_decode) -> fill a pooled buffer -> journal deltas
// of the chunk -> derive -> version +1 -> bake queued (map_chunk_install; the renderer only bakes the view + one ring)
// -> `chunk_loaded`. An unload frees the buffer to the pool and the chunk's surface (chunk_release) -> `chunk_unloaded`.
// Events are emitted once per frame, after the frame's loads, with pooled payloads (evt_scratch; no allocation).
// Invariant: R chunks (96 tiles) is wider than the Near simulation tier (Step 45), so everything the Near tier
// touches is resident (docs/systems/world_runtime.md).
// Discovery: 64×64 bits (one per chunk); chunks within world.discover_radius (1) of the focus chunk are discovered ->
// `chunk_discovered`. Saved by the `world_fog` module (with the visited region / zone ids for first_visit).
// Tracking (world.track_hz = 4 Hz): region from the region grid with hysteresis (the new region must also hold
// world.region_hysteresis tiles away in the 4 directions), zone from world_zone_at -> `region_changed` / `zone_changed`.

#macro WSTREAM_EV_CAP   128
#macro WSTREAM_FOG_BYTES 512        // 4096 bits

/// @function world_stream_init()
/// @description Called by world_init: ring offsets, event arrays, fog bitset, `world_fog` save module.
function world_stream_init() {
    var _cfg = global.__world.cfg;
    global.__wstream = {
        M: undefined, radius: _cfg.radius, lpf: _cfg.loads_pf, lus: _cfg.load_ms * 1000,
        ring: world_stream_ring(_cfg.radius), res: [], ccx: 0, ccy: 0,
        ev_l: array_create(WSTREAM_EV_CAP, 0), ev_ln: 0, ev_u: array_create(WSTREAM_EV_CAP, 0), ev_un: 0,
        ev_d: array_create(WSTREAM_EV_CAP, 0), ev_dn: 0,
        loads_frame: 0, loads_total: 0, unloads_total: 0, deltas_total: 0, fails: 0, last_load_us: 0, max_load_us: 0,
        us_frame: 0, us_max: 0, us_avg: 0,
        fog: buffer_create(WSTREAM_FOG_BYTES, buffer_fixed, 1), fog_n: 0,
        trk: { timer: 0, region: -1, zone: -1, visited_r: {}, visited_z: {}, us: 0, us_max: 0, ticks: 0 }
    };
    dev_count_create(DevRes.BUFFER, WSTREAM_FOG_BYTES);
    buffer_fill(global.__wstream.fog, 0, buffer_u8, 0, WSTREAM_FOG_BYTES);
    save_register("world_fog", 1, world__fog_save, world__fog_load, undefined, 40, ["world_delta"]);
}

/// @function world_stream_shutdown()
function world_stream_shutdown() {
    if (!variable_global_exists("__wstream") || global.__wstream == undefined) return;
    world_stream_detach();
    var _S = global.__wstream;
    if (buffer_exists(_S.fog)) { buffer_delete(_S.fog); dev_count_destroy(DevRes.BUFFER, WSTREAM_FOG_BYTES); }
    global.__wstream = undefined;
}

/// @function world_stream_ring(radius)
/// @description Chunk offsets within a Chebyshev radius, nearest first (ring, then Euclidean distance, then y, x):
///              flattened [dx0, dy0, dx1, dy1, ...]. Allocates (init / warm-up only).
/// @returns {Array}
function world_stream_ring(_r) {
    var _L = [];
    for (var _dy = -_r; _dy <= _r; _dy++) for (var _dx = -_r; _dx <= _r; _dx++) {
        array_push(_L, [max(abs(_dx), abs(_dy)) * 1000000 + (_dx * _dx + _dy * _dy) * 1000 + (_dy + 50) * 100 + (_dx + 50), _dx, _dy]);
    }
    array_sort(_L, function(_a, _b) { return _a[0] - _b[0]; });
    var _out = array_create(array_length(_L) * 2, 0);
    for (var _i = 0; _i < array_length(_L); _i++) { _out[_i * 2] = _L[_i][1]; _out[_i * 2 + 1] = _L[_i][2]; }
    return _out;
}

/// @function world_stream_attach(map)
/// @description The map to stream (the overworld, created with alloc = false). No chunk is resident yet.
function world_stream_attach(_M) {
    var _S = global.__wstream;
    if (_S.M != undefined && _S.M != _M) world_stream_detach();
    _S.M = _M;
    _S.res = [];
    for (var _ci = 0; _ci < _M.n; _ci++) if (_M.c_buf[_ci] != -1) array_push(_S.res, _ci);
}

/// @function world_stream_detach()
/// @description Unloads every resident chunk of the streamed map (journal kept: they come back with their edits).
function world_stream_detach() {
    var _S = global.__wstream;
    if (_S.M == undefined) return;
    for (var _i = array_length(_S.res) - 1; _i >= 0; _i--) world_stream__unload_at(_S, _i);
    world_stream_flush_events();
    _S.M = undefined;
    _S.res = [];
}

/// @function world_stream_map()
/// @returns {Struct|Undefined} The streamed map
function world_stream_map() {
    return global.__wstream.M;
}

/// @function world_stream_resident()
/// @returns {Real} Chunks the streamer holds resident
function world_stream_resident() {
    return array_length(global.__wstream.res);
}

/// @function world_stream_load_chunk(cx, cy)
/// @description Loads one chunk now (warm-up, tests): inflate -> pooled buffer -> map_chunk_install. A chunk that
///              fails to inflate becomes void (ERROR logged once per chunk). False if outside / already resident.
/// @returns {Bool}
function world_stream_load_chunk(_cx, _cy) {
    var _S = global.__wstream;
    var _M = _S.M;
    if (_M == undefined || _cx < 0 || _cy < 0 || _cx >= _M.cw || _cy >= _M.ch) return false;
    var _ci = _cy * _M.cw + _cx;
    if (_M.c_buf[_ci] != -1) return false;
    var _t0 = get_timer();
    var _b = map_chunk_take_buffer();
    if (!world_chunk_decode(_cx, _cy, _b)) {
        world__fill_void(_b);
        _S.fails += 1;
        log_once("world_inflate_" + string(_ci), LogLevel.ERROR, "world", "chunk (" + string(_cx) + ", " + string(_cy) + ") failed to inflate - shown as void");
    }
    _S.deltas_total += max(0, map_chunk_install(_M, _cx, _cy, _b));
    array_push(_S.res, _ci);
    _S.loads_total += 1;
    _S.last_load_us = get_timer() - _t0;
    _S.max_load_us = max(_S.max_load_us, _S.last_load_us);
    if (_S.ev_ln >= WSTREAM_EV_CAP) world_stream_flush_events();
    _S.ev_l[_S.ev_ln] = _ci;
    _S.ev_ln += 1;
    return true;
}

/// @function world_stream_refresh_chunk(cx, cy)
/// @description Step 43: re-decodes a resident chunk in place (a town changed). False if it is not resident.
/// @returns {Bool}
function world_stream_refresh_chunk(_cx, _cy) {
    var _M = global.__wstream.M;
    if (_M == undefined || !map_chunk_resident(_M, _cx, _cy)) return false;
    var _b = map_chunk_buffer(_M, _cx, _cy);
    if (!world_chunk_decode(_cx, _cy, _b)) return false;
    map_chunk_reinstall(_M, _cx, _cy);
    return true;
}

/// Unloads res[i] (swap-remove; no allocation).
function world_stream__unload_at(_S, _i) {
    var _M = _S.M;
    var _ci = _S.res[_i];
    var _cx = _ci mod _M.cw, _cy = _ci div _M.cw;
    map_chunk_unload(_M, _cx, _cy);
    var _R = chunk_renderer();
    if (_R != undefined && _R.M == _M) chunk_release(_R, _cx, _cy);
    var _last = array_length(_S.res) - 1;
    _S.res[_i] = _S.res[_last];
    array_pop(_S.res);
    _S.unloads_total += 1;
    if (_S.ev_un >= WSTREAM_EV_CAP) world_stream_flush_events();
    _S.ev_u[_S.ev_un] = _ci;
    _S.ev_un += 1;
}

/// @function world_stream_update(tx, ty)
/// @description Every frame while the overworld is active (world_update): unload beyond R + 1, load within R
///              (budgeted), discover around the focus chunk, then the frame's events.
function world_stream_update(_tx, _ty) {
    var _S = global.__wstream;
    var _M = _S.M;
    if (_M == undefined) return;
    var _t0 = get_timer();
    var _cx = clamp(world_chunk_of(_tx), 0, _M.cw - 1);
    var _cy = clamp(world_chunk_of(_ty), 0, _M.ch - 1);
    _S.ccx = _cx;
    _S.ccy = _cy;
    var _ur = _S.radius + 1;
    var _res = _S.res;
    for (var _i = array_length(_res) - 1; _i >= 0; _i--) {
        var _ci = _res[_i];
        if (max(abs((_ci mod _M.cw) - _cx), abs((_ci div _M.cw) - _cy)) > _ur) world_stream__unload_at(_S, _i);
    }
    var _n = 0;
    var _ring = _S.ring;
    var _nr = array_length(_ring) div 2;
    for (var _k = 0; _k < _nr; _k++) {
        if (_n >= _S.lpf || (_n > 0 && get_timer() - _t0 >= _S.lus)) break;
        var _x = _cx + _ring[_k * 2], _y = _cy + _ring[_k * 2 + 1];
        if (_x < 0 || _y < 0 || _x >= _M.cw || _y >= _M.ch) continue;
        if (_M.c_buf[_y * _M.cw + _x] != -1) continue;
        if (world_stream_load_chunk(_x, _y)) _n += 1;
    }
    _S.loads_frame = _n;
    world_stream__discover(_cx, _cy, global.__world.cfg.disc_r);
    world_stream_flush_events();
    _S.us_frame = get_timer() - _t0;
    _S.us_max = max(_S.us_max * 0.995, _S.us_frame);
    _S.us_avg = _S.us_avg * 0.95 + _S.us_frame * 0.05;
}

/// @function world_stream_flush_events()
/// @description Emits the collected chunk_loaded / chunk_unloaded / chunk_discovered events (pooled payloads).
function world_stream_flush_events() {
    var _S = global.__wstream;
    var _cw = (_S.M != undefined) ? _S.M.cw : (WORLD_TILES div CHUNK_TILES);
    var _mid = world_maps_current_id();
    var _nl = _S.ev_ln, _nu = _S.ev_un, _nd = _S.ev_dn;
    _S.ev_ln = 0; _S.ev_un = 0; _S.ev_dn = 0;               // reset first: a handler may load / unload
    for (var _i = 0; _i < _nu; _i++) world_stream__emit("chunk_unloaded", _S.ev_u[_i], _cw, _mid);
    for (var _j = 0; _j < _nl; _j++) world_stream__emit("chunk_loaded", _S.ev_l[_j], _cw, _mid);
    for (var _k = 0; _k < _nd; _k++) world_stream__emit("chunk_discovered", _S.ev_d[_k], _cw, _mid);
}

function world_stream__emit(_event, _ci, _cw, _mid) {
    var _p = evt_scratch();
    _p.cx = _ci mod _cw;
    _p.cy = _ci div _cw;
    _p.map_id = _mid;
    evt_emit(_event, _p);
}

// =====================================================================================
// Discovery (fog of war) bitset: bit ci = chunk cy * 64 + cx
// =====================================================================================

function world_stream__discover(_cx, _cy, _r) {
    var _S = global.__wstream;
    var _n = WORLD_TILES div CHUNK_TILES;
    for (var _dy = -_r; _dy <= _r; _dy++) for (var _dx = -_r; _dx <= _r; _dx++) {
        var _x = _cx + _dx, _y = _cy + _dy;
        if (_x < 0 || _y < 0 || _x >= _n || _y >= _n) continue;
        if (!world_fog_set(_x, _y)) continue;
        if (_S.ev_dn >= WSTREAM_EV_CAP) world_stream_flush_events();
        _S.ev_d[_S.ev_dn] = _y * _n + _x;
        _S.ev_dn += 1;
    }
}

/// @function world_fog_is(cx, cy)
/// @returns {Bool} Chunk discovered (false outside the overworld)
function world_fog_is(_cx, _cy) {
    var _n = WORLD_TILES div CHUNK_TILES;
    if (_cx < 0 || _cy < 0 || _cx >= _n || _cy >= _n) return false;
    var _ci = _cy * _n + _cx;
    return (buffer_peek(global.__wstream.fog, _ci >> 3, buffer_u8) & (1 << (_ci & 7))) != 0;
}

/// @function world_fog_set(cx, cy)
/// @returns {Bool} True if the chunk was not discovered before
function world_fog_set(_cx, _cy) {
    var _n = WORLD_TILES div CHUNK_TILES;
    if (_cx < 0 || _cy < 0 || _cx >= _n || _cy >= _n) return false;
    var _S = global.__wstream;
    var _ci = _cy * _n + _cx;
    var _v = buffer_peek(_S.fog, _ci >> 3, buffer_u8);
    var _bit = 1 << (_ci & 7);
    if ((_v & _bit) != 0) return false;
    buffer_poke(_S.fog, _ci >> 3, buffer_u8, _v | _bit);
    _S.fog_n += 1;
    return true;
}

/// @function world_fog_count()
/// @returns {Real} Discovered chunks
function world_fog_count() {
    return global.__wstream.fog_n;
}

/// @function world_fog_clear()
function world_fog_clear() {
    var _S = global.__wstream;
    buffer_fill(_S.fog, 0, buffer_u8, 0, WSTREAM_FOG_BYTES);
    _S.fog_n = 0;
}

/// @function world_fog_export()
/// @returns {String} Base64 of the 512-byte bitset
function world_fog_export() {
    return buffer_base64_encode(global.__wstream.fog, 0, WSTREAM_FOG_BYTES);
}

/// @function world_fog_import(text)
/// @description Replaces the bitset from world_fog_export text. False (bitset cleared) if malformed.
/// @returns {Bool}
function world_fog_import(_s) {
    var _S = global.__wstream;
    world_fog_clear();
    if (!is_string(_s) || _s == "") return false;
    var _b = buffer_base64_decode(_s);
    if (_b < 0) return false;
    var _sz = buffer_get_size(_b);
    dev_count_create(DevRes.BUFFER, _sz);
    var _ok = (_sz == WSTREAM_FOG_BYTES);
    if (_ok) {
        buffer_copy(_b, 0, WSTREAM_FOG_BYTES, _S.fog, 0);
        var _n = 0;
        for (var _i = 0; _i < WSTREAM_FOG_BYTES; _i++) {
            var _v = buffer_peek(_S.fog, _i, buffer_u8);
            while (_v != 0) { _n += _v & 1; _v = _v >> 1; }
        }
        _S.fog_n = _n;
    }
    buffer_delete(_b);
    dev_count_destroy(DevRes.BUFFER, _sz);
    return _ok;
}

/// Save module `world_fog` (order 40): discovered chunks + visited region / zone ids (first_visit flags).
function world__fog_save() {
    var _T = global.__wstream.trk;
    var _vr = variable_struct_get_names(_T.visited_r);
    var _vz = variable_struct_get_names(_T.visited_z);
    array_sort(_vr, true);
    array_sort(_vz, true);
    return { format: 1, bits: world_fog_export(), count: world_fog_count(), regions: _vr, zones: _vz };
}

function world__fog_load(_d, _bufs) {
    var _T = global.__wstream.trk;
    _T.visited_r = {};
    _T.visited_z = {};
    _T.region = -1;
    _T.zone = -1;
    _T.timer = 0;
    if (_d == undefined) { world_fog_clear(); return; }
    if (!world_fog_import(data_get(_d, "bits", ""))) log_warn("world", "world_fog: discovery bits malformed - map fog reset");
    var _vr = data_get(_d, "regions", []);
    var _vz = data_get(_d, "zones", []);
    if (is_array(_vr)) for (var _i = 0; _i < array_length(_vr); _i++) _T.visited_r[$ string(_vr[_i])] = true;
    if (is_array(_vz)) for (var _j = 0; _j < array_length(_vz); _j++) _T.visited_z[$ string(_vz[_j])] = true;
}

// =====================================================================================
// Region / zone tracking
// =====================================================================================

/// @function world_region_decide(current, tx, ty, hysteresis)
/// @description Pure rule: the region index the tracker holds after a tick at tile (tx, ty). A different region is
///              taken only if it also holds hysteresis tiles away in all 4 directions (≥ h tiles of penetration);
///              current = -1 (nothing yet) takes the region at once.
/// @returns {Real}
function world_region_decide(_cur, _tx, _ty, _h) {
    var _r = world_region_at(_tx, _ty);
    if (_r == _cur) return _cur;
    if (_cur < 0 || _h <= 0) return _r;
    if (world_region_at(_tx - _h, _ty) != _r || world_region_at(_tx + _h, _ty) != _r
        || world_region_at(_tx, _ty - _h) != _r || world_region_at(_tx, _ty + _h) != _r) return _cur;
    return _r;
}

/// @function world_track_reset()
/// @description Next tick re-evaluates from scratch (teleport, map switch): the region is taken without hysteresis.
function world_track_reset() {
    var _T = global.__wstream.trk;
    _T.region = -1;
    _T.zone = -1;
    _T.timer = 0;
}

/// @function world_track_update(tx, ty)
/// @description Every frame on the overworld; works at world.track_hz (budget ≤ 0.05 ms per tick).
function world_track_update(_tx, _ty) {
    var _T = global.__wstream.trk;
    _T.timer -= 1;
    if (_T.timer > 0) return;
    _T.timer = max(1, round(60 / global.__world.cfg.track_hz));
    var _t0 = get_timer();
    var _nr = world_region_decide(_T.region, _tx, _ty, global.__world.cfg.hyst);
    if (_nr != _T.region) {
        _T.region = _nr;
        var _R = world_region(_nr);
        world_track__emit("region_changed", "region", _R.id, _R.name_key, _R.lmin, _R.lmax, _T.visited_r);
    }
    var _z = world_zone_at(_tx, _ty);
    if (_z != _T.zone) {
        _T.zone = _z;
        var _Z = world_zone(_z);
        if (_Z == undefined) {
            var _R2 = world_region(_T.region);
            world_track__emit("zone_changed", "none", "", _R2.name_key, _R2.lmin, _R2.lmax, undefined);
        } else {
            world_track__emit("zone_changed", world_zone_kind_name(_Z.kind), _Z.id, _Z.name_key, _Z.lmin, _Z.lmax, _T.visited_z);
        }
    }
    _T.ticks += 1;
    _T.us = get_timer() - _t0;
    _T.us_max = max(_T.us_max * 0.99, _T.us);
}

/// Pooled payload {kind, id, name_key, level_min, level_max, first_visit}; marks the id visited.
function world_track__emit(_event, _kind, _id, _key, _lmin, _lmax, _visited) {
    var _first = false;
    if (_visited != undefined) {
        var _vk = (_id == "") ? "_none" : _id;
        _first = !variable_struct_exists(_visited, _vk);
        _visited[$ _vk] = true;
    }
    var _p = evt_scratch();
    _p.kind = _kind;
    _p[$ "id"] = _id;                                  // accessor: Feather reads `.id` as the instance id (GM1008)
    _p.name_key = _key;
    _p.level_min = _lmin;
    _p.level_max = _lmax;
    _p.first_visit = _first;
    evt_emit(_event, _p);
    log_info("world", _event + ": " + _kind + " " + ((_id == "") ? "-" : _id) + " (" + T(_key) + ", levels " + string(_lmin) + "-" + string(_lmax)
        + (_first ? ", first visit" : "") + ")");
}

/// @function world_track_region()
/// @returns {Real} Region index the tracker holds (-1 before the first tick)
function world_track_region() {
    return global.__wstream.trk.region;
}

/// @function world_track_zone()
/// @returns {Real} Zone index the tracker holds (-1 none)
function world_track_zone() {
    return global.__wstream.trk.zone;
}
