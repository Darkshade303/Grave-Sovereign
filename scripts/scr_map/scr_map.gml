// scr_map (IDE folder World) — the Map data model: chunk-major layered tile storage, accessors, derived collision /
// cost grids, edits with dirty tracking and per-chunk versions, the de-duplicated delta journal and the
// `map_tiles_changed` event. Owner: Step 08. Docs: docs/systems/tilemap.md. Renderer: scr_chunk. Registry: scr_map_defs.
//
// Storage: a map of any size is padded up to a multiple of 32 tiles (padding = void_abyss). One 8 KiB buffer per
// 32×32 chunk (offsets below) + a directory (arrays indexed by chunk index cy*cw+cx), so Step 11 can load and unload
// chunks one by one (c_buf[ci] = -1 = not resident). Accessors use shifts (x>>5, x&31). Coordinates are integer tiles.
//   [0..1023] terrain u8 · [1024..2047] variant seed u8 · [2048..3071] flags u8 (derived) · [3072..4095] cost u8 (derived)
//   [4096..6143] object u16 (prop id at its anchor = bottom-left footprint cell) · [6144..8191] above u16
// Out of bounds (negative, ≥ w/h) or not resident: terrain void_abyss, object/above/variant 0, flags solid, cost 255.
// Step 11: chunk buffers come from a pool (map_chunk_take_buffer / unload return them); every map keeps a per-chunk
// list of journal keys (c_jk) so streaming re-applies a chunk's deltas without scanning the whole journal
// (map_chunk_install); map_create(..., alloc=false) makes a map with no resident chunk (the streamed overworld).
// Dependency rule: may call util_, log_, assert_, evt_, map_ defs, chunk_ (renderer attach), dev_, con_.

#macro MAP_CHUNK_BYTES   8192
#macro MAP_OFF_TERRAIN   0
#macro MAP_OFF_VARIANT   1024
#macro MAP_OFF_FLAGS     2048
#macro MAP_OFF_COST      3072
#macro MAP_OFF_OBJECT    4096
#macro MAP_OFF_ABOVE     6144
#macro MAP_ROLL_BYTES    2048        // roll cache: u16 per tile (10-bit rolls)
#macro MAP_F_SOLID_T     1           // flags bit: solid by terrain
#macro MAP_F_SOLID_O     2           // solid by an object footprint
#macro MAP_F_WATER       4
#macro MAP_F_FLAMMABLE   8
#macro MAP_F_BUILDABLE   16
#macro MAP_F_INTERIOR    32          // Step 09: interior floor (structure floors; roof fade / Step 12 lighting)
#macro MAP_F_SOLID       3
#macro MAP_COST_BLOCKED  255         // cost byte = move_cost × 32 (1..254); 255 = blocked
#macro MAP_KEY_LAYER     4294967296  // journal key = layer · 2^32 + y · 65536 + x
#macro MAP_POOL_CAP      96          // Step 11: free chunk buffers kept for reuse (81 resident at most while streaming)

/// Map layers (journal / delta records). Append only.
enum MapLayer { TERRAIN, OBJECT, ABOVE, VARIANT }

/// @function map_init(bakes_per_frame, bake_ms, cache_surfaces)
/// @description Boot (obj_game Create, after asset_init, before save_init): tile-def registry, journal, renderer
///              settings + render passes, console commands, overlay section.
function map_init(_bakes_per_frame, _bake_ms, _cache_surfaces) {
    global.__map = {
        active: undefined,
        journal: ds_map_create(),
        chg_count: 0, chg_cx0: 0, chg_cy0: 0, chg_cx1: 0, chg_cy1: 0,
        evt_payload: { map: "", cx0: 0, cy0: 0, cx1: 0, cy1: 0, count: 0 },
        scratch_ci: array_create(64, 0),
        maps_alive: 0,
        pool: [], pool_hits: 0, pool_misses: 0, pool_peak: 0,      // Step 11 chunk buffer pool
        save_src: -1                                                 // Step 11: journal world_delta saves (-1 = live)
    };
    dev_count_create(DevRes.DS);
    map_defs_init();
    chunk_init(_bakes_per_frame, _bake_ms, _cache_surfaces);
    dev_mapdemo_register_commands();
    log_info("map", "init: chunk bakes/frame " + string(_bakes_per_frame) + ", bake budget " + string(_bake_ms)
        + " ms, surface cache " + string(_cache_surfaces));
}

/// @function map_shutdown()
/// @description Clean Up: detaches the active map (renderer surfaces freed), frees the journal. Maps owned by other
///              code must be destroyed by their owners (counted: `counters`).
function map_shutdown() {
    if (!variable_global_exists("__map") || global.__map == undefined) return;
    map_set_active(undefined);
    chunk_shutdown();
    map_pool_trim();
    if (ds_exists(global.__map.journal, ds_type_map)) {
        ds_map_destroy(global.__map.journal);
        dev_count_destroy(DevRes.DS);
    }
    map_defs_shutdown();
    if (global.__map.maps_alive > 0) log_warn("map", string(global.__map.maps_alive) + " map(s) still alive at shutdown");
    global.__map = undefined;
}

/// @function map_update()
/// @description Every Step (before evt_flush): animation clock, then `map_tiles_changed` at most once per frame (reused payload).
function map_update() {
    chunk_update();
    var _G = global.__map;
    if (_G.chg_count <= 0) return;
    var _p = _G.evt_payload;
    _p.map = (_G.active != undefined) ? _G.active.name : "";
    _p.cx0 = _G.chg_cx0; _p.cy0 = _G.chg_cy0; _p.cx1 = _G.chg_cx1; _p.cy1 = _G.chg_cy1;
    _p.count = _G.chg_count;
    evt_post("map_tiles_changed", _p);           // evt_post snapshots the payload: reusing it is safe
    _G.chg_count = 0;
}

// =====================================================================================
// Create / destroy / residency
// =====================================================================================

/// @function map_create(w, h, [name], [alloc])
/// @description New map of w×h tiles (padded to whole chunks with void_abyss), every chunk resident. Bulk-fill it with
///              map_bulk_set + map_bulk_finish (no journal), then map_set_active to show it. alloc = false (Step 11
///              streaming): no chunk is resident; chunks arrive through map_chunk_install.
/// @returns {Struct} Map
function map_create(_w, _h, _name = "map", _alloc = true) {
    _w = max(1, floor(_w));
    _h = max(1, floor(_h));
    var _cw = (_w + CHUNK_TILES - 1) div CHUNK_TILES;
    var _ch = (_h + CHUNK_TILES - 1) div CHUNK_TILES;
    var _n = _cw * _ch;
    var _vid = map_terrain_id("void_abyss");
    var _M = {
        name: _name, w: _w, h: _h, pw: _cw * CHUNK_TILES, ph: _ch * CHUNK_TILES, cw: _cw, ch: _ch, n: _n,
        void_id: max(0, _vid),
        c_buf: array_create(_n, -1), c_ver: array_create(_n, 0), c_rstamp: array_create(_n, 0),
        c_objs: array_create(_n, 0), c_roll: array_create(_n, -1), c_roll_ok: array_create(_n, false),
        c_flat: array_create(_n, c_black), c_flat_stamp: array_create(_n, -1),
        c_jk: array_create(_n, undefined),
        res_epoch: 0, ver_total: 0, resident: 0, rolls: 0, log_deltas: false, alive: true, overlay: undefined
    };
    if (_alloc) {
        var _tpl = map__tpl_create(_M);
        for (var _ci = 0; _ci < _n; _ci++) map__chunk_alloc_ci(_M, _ci, _tpl);
        map__buf_free(_tpl, MAP_CHUNK_BYTES);
    }
    global.__map.maps_alive += 1;
    return _M;
}

/// @function map_destroy(map)
/// @description Frees every chunk buffer and roll cache; detaches the map if it is active. Safe twice.
function map_destroy(_M) {
    if (_M == undefined || !_M.alive) return;
    if (global.__map.active == _M) map_set_active(undefined);
    for (var _ci = 0; _ci < _M.n; _ci++) {
        if (_M.c_buf[_ci] != -1) { map__buf_free(_M.c_buf[_ci], MAP_CHUNK_BYTES); _M.c_buf[_ci] = -1; }
        if (_M.c_roll[_ci] != -1) { map__buf_free(_M.c_roll[_ci], MAP_ROLL_BYTES); _M.c_roll[_ci] = -1; }
    }
    _M.resident = 0;
    _M.rolls = 0;
    _M.alive = false;
    global.__map.maps_alive -= 1;
}

/// @function map_set_active(map)
/// @description The map the renderer draws, `map_is_solid/map_cost` read and the journal logs (undefined = none).
function map_set_active(_M) {
    var _G = global.__map;
    if (_G.active == _M) return;
    chunk_attach(undefined);
    _G.active = _M;
    _G.chg_count = 0;
    if (_M != undefined) {
        _M.log_deltas = true;
        map_journal_reindex(_M);                 // Step 11: per-chunk key lists follow the journal it now logs to
        chunk_attach(_M);
        log_info("map", "active map: " + _M.name + " " + string(_M.w) + "x" + string(_M.h) + " (" + string(_M.cw) + "x" + string(_M.ch) + " chunks)");
    }
}

/// @function map_active()
/// @returns {Struct|Undefined} The active map
function map_active() {
    return global.__map.active;
}

/// Counted buffer helpers.
function map__buf_create(_bytes) {
    var _b = buffer_create(_bytes, buffer_fixed, 1);
    dev_count_create(DevRes.BUFFER, _bytes);
    return _b;
}

function map__buf_free(_b, _bytes) {
    if (_b != -1 && buffer_exists(_b)) {
        buffer_delete(_b);
        dev_count_destroy(DevRes.BUFFER, _bytes);
    }
}

/// @function map_chunk_take_buffer()
/// @description Step 11: an 8 KiB chunk buffer from the pool (or a new counted one). Contents undefined: the caller
///              fills every layer, then hands it to map_chunk_install (which owns it from then on).
/// @returns {Id.Buffer}
function map_chunk_take_buffer() {
    var _G = global.__map;
    var _n = array_length(_G.pool);
    if (_n > 0) {
        _G.pool_hits += 1;
        return array_pop(_G.pool);
    }
    _G.pool_misses += 1;
    return map__buf_create(MAP_CHUNK_BYTES);
}

/// Returns a chunk buffer to the pool (freed beyond MAP_POOL_CAP).
function map__buf_give(_b) {
    if (_b == -1 || !buffer_exists(_b)) return;
    var _G = global.__map;
    if (array_length(_G.pool) >= MAP_POOL_CAP) { map__buf_free(_b, MAP_CHUNK_BYTES); return; }
    array_push(_G.pool, _b);
    _G.pool_peak = max(_G.pool_peak, array_length(_G.pool));
}

/// @function map_pool_trim()
/// @description Frees every pooled chunk buffer (shutdown, leak checks, `map stress`).
/// @returns {Real} Buffers freed
function map_pool_trim() {
    var _G = global.__map;
    var _n = array_length(_G.pool);
    for (var _i = 0; _i < _n; _i++) map__buf_free(_G.pool[_i], MAP_CHUNK_BYTES);
    _G.pool = [];
    return _n;
}

/// @function map_pool_stats()
/// @returns {Struct} {free, hits, misses, peak}
function map_pool_stats() {
    var _G = global.__map;
    return { free: array_length(_G.pool), hits: _G.pool_hits, misses: _G.pool_misses, peak: _G.pool_peak };
}

/// A void chunk (terrain void, seeds 0, derived bytes of void, no objects) — copied into new chunks.
function map__tpl_create(_M) {
    var _D = global.__mapdefs;
    var _b = map__buf_create(MAP_CHUNK_BYTES);
    buffer_fill(_b, 0, buffer_u8, 0, MAP_CHUNK_BYTES);
    buffer_fill(_b, MAP_OFF_TERRAIN, buffer_u8, _M.void_id, 1024);
    buffer_fill(_b, MAP_OFF_FLAGS, buffer_u8, _D.t_flags[_M.void_id], 1024);
    buffer_fill(_b, MAP_OFF_COST, buffer_u8, _D.t_costb[_M.void_id], 1024);
    return _b;
}

function map__chunk_alloc_ci(_M, _ci, _src) {
    var _b = map_chunk_take_buffer();
    buffer_copy(_src, 0, MAP_CHUNK_BYTES, _b, 0);
    _M.c_buf[_ci] = _b;
    _M.c_roll_ok[_ci] = false;
    { _M.c_ver[_ci] += 1; _M.ver_total += 1; }
    _M.c_rstamp[_ci] += 1;
    _M.resident += 1;
    _M.res_epoch += 1;
}

/// @function map_chunk_load(map, cx, cy, [src_buffer])
/// @description Makes a chunk resident: copies an 8 KiB chunk buffer (layout above; derived bytes included) or
///              fills it with void. Step 11 streaming entry point. Neighbour bakes that assumed it missing re-queue.
/// @returns {Bool}
function map_chunk_load(_M, _cx, _cy, _src = -1) {
    if (_cx < 0 || _cy < 0 || _cx >= _M.cw || _cy >= _M.ch) return false;
    var _ci = _cy * _M.cw + _cx;
    if (_M.c_buf[_ci] != -1) map_chunk_unload(_M, _cx, _cy);
    if (_src != -1 && buffer_exists(_src) && buffer_get_size(_src) >= MAP_CHUNK_BYTES) {
        map__chunk_alloc_ci(_M, _ci, _src);
    } else {
        var _tpl = map__tpl_create(_M);
        map__chunk_alloc_ci(_M, _ci, _tpl);
        map__buf_free(_tpl, MAP_CHUNK_BYTES);
    }
    map__count_objs(_M, _ci);
    return true;
}

/// @function map_chunk_unload(map, cx, cy)
/// @description Frees a chunk's data (Step 11 keeps edits in the journal). Reads there return the defaults.
/// @returns {Bool}
function map_chunk_unload(_M, _cx, _cy) {
    if (_cx < 0 || _cy < 0 || _cx >= _M.cw || _cy >= _M.ch) return false;
    var _ci = _cy * _M.cw + _cx;
    if (_M.c_buf[_ci] == -1) return false;
    map__buf_give(_M.c_buf[_ci]);
    _M.c_buf[_ci] = -1;
    if (_M.c_roll[_ci] != -1) { map__buf_free(_M.c_roll[_ci], MAP_ROLL_BYTES); _M.c_roll[_ci] = -1; _M.rolls -= 1; }
    _M.c_roll_ok[_ci] = false;
    _M.c_objs[_ci] = 0;
    { _M.c_ver[_ci] += 1; _M.ver_total += 1; }
    _M.c_rstamp[_ci] += 1;
    _M.resident -= 1;
    _M.res_epoch += 1;
    return true;
}

/// @function map_chunk_install(map, cx, cy, buffer)
/// @description Step 11 streaming: makes a chunk resident from a filled buffer (terrain, variant, object, above
///              written; flags / cost are derived here) and takes ownership of it (no copy). Order: journal deltas
///              of the chunk (raw, not re-logged) -> derived grids (+ the neighbour cells its objects overhang) ->
///              version / render stamp +1 (the renderer queues the bake). Returns the deltas applied.
/// @returns {Real} Journal entries applied (-1 refused: outside the map; the buffer is pooled)
function map_chunk_install(_M, _cx, _cy, _b) {
    if (_cx < 0 || _cy < 0 || _cx >= _M.cw || _cy >= _M.ch) { map__buf_give(_b); return -1; }
    var _ci = _cy * _M.cw + _cx;
    if (_M.c_buf[_ci] != -1) map_chunk_unload(_M, _cx, _cy);
    _M.c_buf[_ci] = _b;
    _M.resident += 1;
    _M.res_epoch += 1;
    if (_M.overlay != undefined) _M.overlay(_cx, _cy, _b);             // Step 43: towns, under the journal
    var _nd = (global.__map.active == _M) ? map__journal_apply_chunk(_M, _ci) : 0;
    map__derive_chunk(_M, _ci);
    map__derive_overhang(_M, _ci);
    _M.c_roll_ok[_ci] = false;
    { _M.c_ver[_ci] += 1; _M.ver_total += 1; }
    _M.c_rstamp[_ci] += 1;
    return _nd;
}

/// @function map_chunk_reinstall(map, cx, cy)
/// @description Step 43: a resident chunk whose buffer was just re-filled with base data: overlay, journal, derived
///              grids, version and render stamps. The old surface stays on screen until the re-bake.
function map_chunk_reinstall(_M, _cx, _cy) {
    var _ci = _cy * _M.cw + _cx;
    var _b = _M.c_buf[_ci];
    if (_b == -1) return;
    if (_M.overlay != undefined) _M.overlay(_cx, _cy, _b);
    if (global.__map.active == _M) map__journal_apply_chunk(_M, _ci);
    map__derive_chunk(_M, _ci);
    map__derive_overhang(_M, _ci);
    _M.c_roll_ok[_ci] = false;
    { _M.c_ver[_ci] += 1; _M.ver_total += 1; }
    map__dirty_area(_M, _cx * 32 - 1, _cy * 32 - 1, _cx * 32 + 32, _cy * 32 + 32);
    map__changed(_M, _ci);
}

/// @function map_journal_erase_rect(map, x0, y0, x1, y1)
/// @description Step 43: forgets edits inside a tile rect (a town building was replaced: its door edits are stale).
function map_journal_erase_rect(_M, _x0, _y0, _x1, _y1) {
    var _J = global.__map.journal;
    for (var _y = _y0; _y <= _y1; _y++) {
        for (var _x = _x0; _x <= _x1; _x++) {
            for (var _l = 0; _l < 4; _l++) {
                var _k = _l * MAP_KEY_LAYER + _y * 65536 + _x;
                if (ds_map_exists(_J, _k)) ds_map_delete(_J, _k);
            }
        }
    }
}

/// @function map_chunk_resident(map, cx, cy)
/// @returns {Bool}
function map_chunk_resident(_M, _cx, _cy) {
    if (_cx < 0 || _cy < 0 || _cx >= _M.cw || _cy >= _M.ch) return false;
    return _M.c_buf[_cy * _M.cw + _cx] != -1;
}

/// @function map_chunk_version(map, cx, cy)
/// @description Monotonic per-chunk version, +1 on every change of the chunk's data (terrain, object footprint,
///              above, residency). Step 13 caches paths per chunk and drops them when this changes.
/// @returns {Real} Version, or -1 outside the map
function map_chunk_version(_M, _cx, _cy) {
    if (_cx < 0 || _cy < 0 || _cx >= _M.cw || _cy >= _M.ch) return -1;
    return _M.c_ver[_cy * _M.cw + _cx];
}

/// @function map_version_total(map)
/// @description Step 13: sum of every chunk-version bump of the map (any data / residency change anywhere). Navigation
///              compares it once per search slice and checks its chunks one by one only when it moved.
/// @returns {Real}
function map_version_total(_M) {
    return _M.ver_total;
}

/// @function map_chunk_buffer(map, cx, cy)
/// @description Step 13: the chunk's 8 KiB data buffer for fast read-only access (navigation reads the cost byte at
///              MAP_OFF_COST + ((y & 31) << 5 | (x & 31))). Never write through it, never keep it across frames
///              without checking map_chunk_version: unload returns the buffer to a pool that reuses it.
/// @returns {Id.Buffer} Buffer, or -1 outside the map / not resident
function map_chunk_buffer(_M, _cx, _cy) {
    if (_cx < 0 || _cy < 0 || _cx >= _M.cw || _cy >= _M.ch) return -1;
    return _M.c_buf[_cy * _M.cw + _cx];
}

/// @function map_bytes(map)
/// @returns {Real} Tracked bytes: resident chunk buffers + roll caches + directory estimate (16 B per array slot)
function map_bytes(_M) {
    return _M.resident * MAP_CHUNK_BYTES + _M.rolls * MAP_ROLL_BYTES + _M.n * 9 * 16;
}

// =====================================================================================
// Accessors (documented defaults; never throw)
// =====================================================================================

/// @function map_get_terrain(map, x, y)
/// @returns {Real} Terrain id; void_abyss outside the map or in a chunk that is not resident
function map_get_terrain(_M, _x, _y) {
    if (_x < 0 || _y < 0 || _x >= _M.w || _y >= _M.h) return _M.void_id;
    var _b = _M.c_buf[(_y >> 5) * _M.cw + (_x >> 5)];
    if (_b == -1) return _M.void_id;
    return buffer_peek(_b, MAP_OFF_TERRAIN + (((_y & 31) << 5) | (_x & 31)), buffer_u8);
}

/// @function map_get_object(map, x, y)
/// @returns {Real} Prop id anchored at the cell (0 = none / outside)
function map_get_object(_M, _x, _y) {
    if (_x < 0 || _y < 0 || _x >= _M.w || _y >= _M.h) return 0;
    var _b = _M.c_buf[(_y >> 5) * _M.cw + (_x >> 5)];
    if (_b == -1) return 0;
    return buffer_peek(_b, MAP_OFF_OBJECT + ((((_y & 31) << 5) | (_x & 31)) << 1), buffer_u16);
}

/// @function map_get_above(map, x, y)
/// @returns {Real} Above-layer id (0 = none / outside)
function map_get_above(_M, _x, _y) {
    if (_x < 0 || _y < 0 || _x >= _M.w || _y >= _M.h) return 0;
    var _b = _M.c_buf[(_y >> 5) * _M.cw + (_x >> 5)];
    if (_b == -1) return 0;
    return buffer_peek(_b, MAP_OFF_ABOVE + ((((_y & 31) << 5) | (_x & 31)) << 1), buffer_u16);
}

/// @function map_get_variant(map, x, y)
/// @returns {Real} Variant seed byte (0 outside)
function map_get_variant(_M, _x, _y) {
    if (_x < 0 || _y < 0 || _x >= _M.w || _y >= _M.h) return 0;
    var _b = _M.c_buf[(_y >> 5) * _M.cw + (_x >> 5)];
    if (_b == -1) return 0;
    return buffer_peek(_b, MAP_OFF_VARIANT + (((_y & 31) << 5) | (_x & 31)), buffer_u8);
}

/// @function map_get_flags(map, x, y)
/// @returns {Real} Derived flags byte (MAP_F_*); MAP_F_SOLID_T outside the map
function map_get_flags(_M, _x, _y) {
    if (_x < 0 || _y < 0 || _x >= _M.w || _y >= _M.h) return MAP_F_SOLID_T;
    var _b = _M.c_buf[(_y >> 5) * _M.cw + (_x >> 5)];
    if (_b == -1) return MAP_F_SOLID_T;
    return buffer_peek(_b, MAP_OFF_FLAGS + (((_y & 31) << 5) | (_x & 31)), buffer_u8);
}

/// @function map_cost_in(map, x, y)
/// @returns {Real} Cost byte: move_cost × 32 (1..254), 255 = blocked (also outside the map)
function map_cost_in(_M, _x, _y) {
    if (_x < 0 || _y < 0 || _x >= _M.w || _y >= _M.h) return MAP_COST_BLOCKED;
    var _b = _M.c_buf[(_y >> 5) * _M.cw + (_x >> 5)];
    if (_b == -1) return MAP_COST_BLOCKED;
    return buffer_peek(_b, MAP_OFF_COST + (((_y & 31) << 5) | (_x & 31)), buffer_u8);
}

/// @function map_is_solid_in(map, x, y)
/// @returns {Bool} Solid by terrain or by an object footprint (true outside the map)
function map_is_solid_in(_M, _x, _y) {
    return (map_get_flags(_M, _x, _y) & MAP_F_SOLID) != 0;
}

/// @function map_is_solid(x, y)
/// @description Active map (true when no map is active).
/// @returns {Bool}
function map_is_solid(_x, _y) {
    var _M = global.__map.active;
    return (_M == undefined) ? true : map_is_solid_in(_M, _x, _y);
}

/// @function map_cost(x, y)
/// @description Active map cost byte (255 when no map is active).
/// @returns {Real}
function map_cost(_x, _y) {
    var _M = global.__map.active;
    return (_M == undefined) ? MAP_COST_BLOCKED : map_cost_in(_M, _x, _y);
}

// =====================================================================================
// Derived grids (flags + cost), rebuilt on change
// =====================================================================================

/// @function map_block_cell(map, x, y)
/// @description Makes a resident cell solid for a runtime object (crafting stations). Nothing is journalled or saved,
///              and a chunk that streams in again forgets it, so the owner re-applies it. Undo: map_unblock_cell.
/// @returns {Bool} True when the cell had to be changed
function map_block_cell(_M, _x, _y) {
    if (_x < 0 || _y < 0 || _x >= _M.w || _y >= _M.h) return false;
    var _b = _M.c_buf[(_y >> 5) * _M.cw + (_x >> 5)];
    if (_b == -1) return false;
    var _o = ((_y & 31) << 5) | (_x & 31);
    if (buffer_peek(_b, MAP_OFF_COST + _o, buffer_u8) == MAP_COST_BLOCKED) return false;
    buffer_poke(_b, MAP_OFF_COST + _o, buffer_u8, MAP_COST_BLOCKED);
    buffer_poke(_b, MAP_OFF_FLAGS + _o, buffer_u8, buffer_peek(_b, MAP_OFF_FLAGS + _o, buffer_u8) | MAP_F_SOLID_O);
    return true;
}

/// @function map_unblock_cell(map, x, y)
/// @description Recomputes a cell from its terrain and objects (removes a map_block_cell).
function map_unblock_cell(_M, _x, _y) {
    map__derive_cell(_M, _x, _y);
}

/// Recomputes flags + cost of one cell from its terrain and every object footprint covering it.
function map__derive_cell(_M, _x, _y) {
    if (_x < 0 || _y < 0 || _x >= _M.pw || _y >= _M.ph) return;
    var _b = _M.c_buf[(_y >> 5) * _M.cw + (_x >> 5)];
    if (_b == -1) return;
    var _D = global.__mapdefs;
    var _o = ((_y & 31) << 5) | (_x & 31);
    var _t = buffer_peek(_b, MAP_OFF_TERRAIN + _o, buffer_u8);
    var _f = _D.t_flags[_t];
    var _c = _D.t_costb[_t];
    var _fw = _D.max_fw;
    var _fh = _D.max_fh;
    for (var _ay = _y; _ay < _y + _fh; _ay++) {
        for (var _ax = _x - _fw + 1; _ax <= _x; _ax++) {
            var _p = map_get_object(_M, _ax, _ay);
            if (_p == 0) continue;
            var _known = (_p <= _D.p_count);
            var _pw = _known ? _D.p_fw[_p] : 1;
            var _ph = _known ? _D.p_fh[_p] : 1;
            if (_ax + _pw - 1 < _x || _ay - _ph + 1 > _y) continue;
            _f &= ~MAP_F_BUILDABLE;
            if (!_known || _D.p_solid[_p]) _f |= MAP_F_SOLID_O;
            if (_known && _D.p_flam[_p] > 0) _f |= MAP_F_FLAMMABLE;
        }
    }
    if ((_f & MAP_F_SOLID) != 0) _c = MAP_COST_BLOCKED;
    buffer_poke(_b, MAP_OFF_FLAGS + _o, buffer_u8, _f);
    buffer_poke(_b, MAP_OFF_COST + _o, buffer_u8, _c);
}

/// Bulk derive of one chunk: terrain pass, then object footprints read straight from the chunk buffers: its own
/// anchors (counted into c_objs) and the edge strips of the left / lower / lower-left neighbours whose footprints
/// reach in (anchor = bottom-left cell; footprints grow up and right). Step 11: no per-cell accessor calls.
function map__derive_chunk(_M, _ci) {
    var _b = _M.c_buf[_ci];
    if (_b == -1) return;
    var _D = global.__mapdefs;
    var _tf = _D.t_flags;
    var _tc = _D.t_costb;
    for (var _o = 0; _o < 1024; _o++) {
        var _t = buffer_peek(_b, MAP_OFF_TERRAIN + _o, buffer_u8);
        buffer_poke(_b, MAP_OFF_FLAGS + _o, buffer_u8, _tf[_t]);
        buffer_poke(_b, MAP_OFF_COST + _o, buffer_u8, _tc[_t]);
    }
    var _cx = _ci mod _M.cw;
    var _cy = _ci div _M.cw;
    _M.c_objs[_ci] = map__derive_from(_b, _b, 0, 0, 0, 31, 0, 31);
    var _rx = _D.max_fw - 1;            // columns of the left neighbour whose anchors can reach in
    var _ry = _D.max_fh - 1;            // rows of the lower neighbour whose anchors can reach in
    if (_rx > 0 && _cx > 0 && _M.c_objs[_ci - 1] > 0 && _M.c_buf[_ci - 1] != -1)
        map__derive_from(_b, _M.c_buf[_ci - 1], -CHUNK_TILES, 0, CHUNK_TILES - _rx, 31, 0, 31);
    if (_ry > 0 && _cy + 1 < _M.ch) {
        var _cb = _ci + _M.cw;
        if (_M.c_objs[_cb] > 0 && _M.c_buf[_cb] != -1)
            map__derive_from(_b, _M.c_buf[_cb], 0, CHUNK_TILES, 0, 31, 0, _ry - 1);
        if (_rx > 0 && _cx > 0 && _M.c_objs[_cb - 1] > 0 && _M.c_buf[_cb - 1] != -1)
            map__derive_from(_b, _M.c_buf[_cb - 1], -CHUNK_TILES, CHUNK_TILES, CHUNK_TILES - _rx, 31, 0, _ry - 1);
    }
}

/// Marks the footprint cells (inside the target chunk buffer _b) of every anchor of source buffer _sb in the local
/// rect lx0..lx1 × ly0..ly1; (dx, dy) = source chunk origin minus target chunk origin, in tiles. Returns anchors seen.
function map__derive_from(_b, _sb, _dx, _dy, _lx0, _lx1, _ly0, _ly1) {
    var _D = global.__mapdefs;
    var _pc = _D.p_count;
    var _n = 0;
    for (var _ly = _ly0; _ly <= _ly1; _ly++) {
        for (var _lx = _lx0; _lx <= _lx1; _lx++) {
            var _p = buffer_peek(_sb, MAP_OFF_OBJECT + ((((_ly << 5) | _lx)) << 1), buffer_u16);
            if (_p == 0) continue;
            _n += 1;
            var _known = (_p <= _pc);
            var _pw = _known ? _D.p_fw[_p] : 1;
            var _ph = _known ? _D.p_fh[_p] : 1;
            var _ax = _lx + _dx;
            var _ay = _ly + _dy;
            var _x0 = max(0, _ax), _x1 = min(31, _ax + _pw - 1);
            var _y0 = max(0, _ay - _ph + 1), _y1 = min(31, _ay);
            if (_x0 > _x1 || _y0 > _y1) continue;
            var _solid = !_known || _D.p_solid[_p];
            var _flam = _known && _D.p_flam[_p] > 0;
            for (var _fy = _y0; _fy <= _y1; _fy++) {
                for (var _fx = _x0; _fx <= _x1; _fx++) {
                    var _oo = (_fy << 5) | _fx;
                    var _f = buffer_peek(_b, MAP_OFF_FLAGS + _oo, buffer_u8) & ~MAP_F_BUILDABLE;
                    if (_solid) _f |= MAP_F_SOLID_O;
                    if (_flam) _f |= MAP_F_FLAMMABLE;
                    buffer_poke(_b, MAP_OFF_FLAGS + _oo, buffer_u8, _f);
                    if ((_f & MAP_F_SOLID) != 0) buffer_poke(_b, MAP_OFF_COST + _oo, buffer_u8, MAP_COST_BLOCKED);
                }
            }
        }
    }
    return _n;
}

/// Step 11: after a chunk arrives, the cells of the resident upper / right neighbours that its anchors' footprints
/// cover are re-derived (their own derive could not see this chunk). Neighbour versions +1 when touched.
function map__derive_overhang(_M, _ci) {
    var _b = _M.c_buf[_ci];
    if (_b == -1 || _M.c_objs[_ci] == 0) return;
    var _D = global.__mapdefs;
    var _rx = _D.max_fw - 1;
    var _ry = _D.max_fh - 1;
    if (_rx <= 0 && _ry <= 0) return;
    var _cx = _ci mod _M.cw;
    var _cy = _ci div _M.cw;
    var _x0 = _cx * CHUNK_TILES;
    var _y0 = _cy * CHUNK_TILES;
    var _up = (_cy > 0) ? _ci - _M.cw : -1;
    var _rt = (_cx + 1 < _M.cw) ? _ci + 1 : -1;
    var _ur = (_up != -1 && _rt != -1) ? _up + 1 : -1;
    var _vu = false, _vr = false, _vur = false;
    for (var _ly = 0; _ly <= 31; _ly++) {
        var _top = (_ly < _ry);
        for (var _lx = 0; _lx <= 31; _lx++) {
            if (!_top && _lx < CHUNK_TILES - _rx) continue;
            var _p = buffer_peek(_b, MAP_OFF_OBJECT + ((((_ly << 5) | _lx)) << 1), buffer_u16);
            if (_p == 0) continue;
            var _known = (_p <= _D.p_count);
            var _pw = _known ? _D.p_fw[_p] : 1;
            var _ph = _known ? _D.p_fh[_p] : 1;
            if (_ly - _ph + 1 >= 0 && _lx + _pw - 1 <= 31) continue;          // stays inside this chunk
            for (var _fy = _ly - _ph + 1; _fy <= _ly; _fy++) {
                for (var _fx = _lx; _fx < _lx + _pw; _fx++) {
                    var _out_y = (_fy < 0), _out_x = (_fx > 31);
                    if (!_out_y && !_out_x) continue;
                    var _nc = _out_y ? (_out_x ? _ur : _up) : _rt;
                    if (_nc == -1 || _M.c_buf[_nc] == -1) continue;
                    map__derive_cell(_M, _x0 + _fx, _y0 + _fy);
                    if (_nc == _up) _vu = true; else if (_nc == _rt) _vr = true; else _vur = true;
                }
            }
        }
    }
    if (_vu) { _M.c_ver[_up] += 1; _M.ver_total += 1; }
    if (_vr) { _M.c_ver[_rt] += 1; _M.ver_total += 1; }
    if (_vur) { _M.c_ver[_ur] += 1; _M.ver_total += 1; }
}

/// Counts object anchors of a chunk (bulk paths).
function map__count_objs(_M, _ci) {
    var _b = _M.c_buf[_ci];
    var _n = 0;
    if (_b != -1) for (var _o = 0; _o < 1024; _o++) if (buffer_peek(_b, MAP_OFF_OBJECT + (_o << 1), buffer_u16) != 0) _n += 1;
    _M.c_objs[_ci] = _n;
}

// =====================================================================================
// Edits (journaled, dirtying, versioned)
// =====================================================================================

/// Bumps the render stamp of every chunk overlapping the tile rectangle (clamped). Returns the number of chunks.
function map__dirty_area(_M, _x0, _y0, _x1, _y1) {
    var _cx0 = max(0, _x0) >> 5;
    var _cy0 = max(0, _y0) >> 5;
    var _cx1 = min(_M.pw - 1, _x1) >> 5;
    var _cy1 = min(_M.ph - 1, _y1) >> 5;
    var _n = 0;
    for (var _cy = _cy0; _cy <= _cy1; _cy++) {
        for (var _cx = _cx0; _cx <= _cx1; _cx++) {
            _M.c_rstamp[_cy * _M.cw + _cx] += 1;
            _n += 1;
        }
    }
    return _n;
}

/// Event aggregation (active map only).
function map__changed(_M, _ci) {
    var _G = global.__map;
    if (_G.active != _M) return;
    var _cx = _ci mod _M.cw;
    var _cy = _ci div _M.cw;
    if (_G.chg_count == 0) {
        _G.chg_cx0 = _cx; _G.chg_cy0 = _cy; _G.chg_cx1 = _cx; _G.chg_cy1 = _cy;
    } else {
        _G.chg_cx0 = min(_G.chg_cx0, _cx); _G.chg_cy0 = min(_G.chg_cy0, _cy);
        _G.chg_cx1 = max(_G.chg_cx1, _cx); _G.chg_cy1 = max(_G.chg_cy1, _cy);
    }
    _G.chg_count += 1;
}

/// Journal: latest value per (layer, cell) of a logging map.
function map__journal_put(_M, _layer, _x, _y, _v, _nolog) {
    if (_nolog || !_M.log_deltas) return;
    var _J = global.__map.journal;
    var _k = _layer * MAP_KEY_LAYER + _y * 65536 + _x;
    if (!ds_map_exists(_J, _k)) {
        // Step 11: new key -> the chunk's key list (streaming re-applies it when the chunk loads again)
        var _ci = (_y >> 5) * _M.cw + (_x >> 5);
        if (_M.c_jk[_ci] == undefined) _M.c_jk[_ci] = [];
        array_push(_M.c_jk[_ci], _k);
    }
    ds_map_set(_J, _k, _v);
}

/// @function map_set_terrain(map, x, y, id, [nolog])
/// @description Sets a terrain id: derived cell rebuilt, chunk version +1, the chunk (and the neighbour chunks the
///              tile borders: a corner tile dirties 4) re-bake, journal entry unless nolog. Outside the map's w×h or
///              in a non-resident chunk: refused.
/// @returns {Bool} True if the tile changed
function map_set_terrain(_M, _x, _y, _id, _nolog = false) {
    _x = floor(_x); _y = floor(_y); _id = floor(_id);
    if (_x < 0 || _y < 0 || _x >= _M.w || _y >= _M.h || _id < 0 || _id > 255) return false;
    var _ci = (_y >> 5) * _M.cw + (_x >> 5);
    var _b = _M.c_buf[_ci];
    if (_b == -1) return false;
    var _o = MAP_OFF_TERRAIN + (((_y & 31) << 5) | (_x & 31));
    if (buffer_peek(_b, _o, buffer_u8) == _id) return false;
    buffer_poke(_b, _o, buffer_u8, _id);
    map__derive_cell(_M, _x, _y);
    { _M.c_ver[_ci] += 1; _M.ver_total += 1; }
    map__dirty_area(_M, _x - 1, _y - 1, _x + 1, _y + 1);
    map__journal_put(_M, MapLayer.TERRAIN, _x, _y, _id, _nolog);
    map__changed(_M, _ci);
    return true;
}

/// @function map_set_object(map, x, y, id, [nolog], [rebake])
/// @description Sets the prop anchored at (x, y) (bottom-left footprint cell; 0 removes). Footprint cells of the old
///              and new prop are re-derived (their chunks' versions +1 once each); chunks the sprite can overhang re-bake.
///              rebake = false (Step 09 doors: doorway_closed <-> doorway_open draw the same sill) skips the re-bake;
///              versions still move (collision changed).
/// @returns {Bool} True if the object changed
function map_set_object(_M, _x, _y, _id, _nolog = false, _rebake = true) {
    _x = floor(_x); _y = floor(_y); _id = floor(_id);
    if (_x < 0 || _y < 0 || _x >= _M.w || _y >= _M.h || _id < 0 || _id > 65535) return false;
    var _ci = (_y >> 5) * _M.cw + (_x >> 5);
    var _b = _M.c_buf[_ci];
    if (_b == -1) return false;
    var _o = MAP_OFF_OBJECT + ((((_y & 31) << 5) | (_x & 31)) << 1);
    var _old = buffer_peek(_b, _o, buffer_u16);
    if (_old == _id) return false;
    buffer_poke(_b, _o, buffer_u16, _id);
    if (_old != 0) _M.c_objs[_ci] -= 1;
    if (_id != 0) _M.c_objs[_ci] += 1;
    var _D = global.__mapdefs;
    var _fw = 1, _fh = 1;
    if (_old > 0 && _old <= _D.p_count) { _fw = max(_fw, _D.p_fw[_old]); _fh = max(_fh, _D.p_fh[_old]); }
    if (_id > 0 && _id <= _D.p_count) { _fw = max(_fw, _D.p_fw[_id]); _fh = max(_fh, _D.p_fh[_id]); }
    // re-derive footprint cells; version +1 once per chunk touched
    var _sc = global.__map.scratch_ci;
    var _ns = 0;
    for (var _fy = _y - _fh + 1; _fy <= _y; _fy++) {
        for (var _fx = _x; _fx < _x + _fw; _fx++) {
            if (_fx < 0 || _fy < 0 || _fx >= _M.pw || _fy >= _M.ph) continue;
            map__derive_cell(_M, _fx, _fy);
            var _cc = (_fy >> 5) * _M.cw + (_fx >> 5);
            var _dup = false;
            for (var _k = 0; _k < _ns; _k++) if (_sc[_k] == _cc) { _dup = true; break; }
            if (!_dup && _ns < array_length(_sc)) { _sc[_ns] = _cc; _ns += 1; }
        }
    }
    for (var _j = 0; _j < _ns; _j++) { _M.c_ver[_sc[_j]] += 1; _M.ver_total += 1; }
    if (_rebake) map__dirty_area(_M, _x - 2, _y - 4, _x + _fw + 1, _y);
    map__journal_put(_M, MapLayer.OBJECT, _x, _y, _id, _nolog);
    map__changed(_M, _ci);
    return true;
}

/// @function map_set_block(map, x0, y0, w, h, terrains, objects, [nolog])
/// @description Step 09 batch edit of a w×h rect (structures): terrains[i] / objects[i] (row-major, i = y·w + x;
///              -1 = leave the cell's value) are written with journal entries, then the cells they can affect are
///              re-derived once, versions +1 once per chunk, one re-bake area. Same end state as the per-cell setters,
///              without their per-call derive / dirty overhead. Cells outside the map or not resident are skipped.
/// @returns {Real} Values changed
function map_set_block(_M, _x0, _y0, _w, _h, _ter, _obj, _nolog = false) {
    var _D = global.__mapdefs;
    var _n = 0;
    for (var _i = 0; _i < _w * _h; _i++) {
        var _x = _x0 + (_i mod _w), _y = _y0 + (_i div _w);
        if (_x < 0 || _y < 0 || _x >= _M.w || _y >= _M.h) continue;
        var _ci = (_y >> 5) * _M.cw + (_x >> 5);
        var _b = _M.c_buf[_ci];
        if (_b == -1) continue;
        var _o = ((_y & 31) << 5) | (_x & 31);
        var _t = _ter[_i];
        if (_t >= 0 && _t <= 255 && buffer_peek(_b, MAP_OFF_TERRAIN + _o, buffer_u8) != _t) {
            buffer_poke(_b, MAP_OFF_TERRAIN + _o, buffer_u8, _t);
            map__journal_put(_M, MapLayer.TERRAIN, _x, _y, _t, _nolog);
            _n += 1;
        }
        var _p = _obj[_i];
        if (_p >= 0 && _p <= 65535) {
            var _old = buffer_peek(_b, MAP_OFF_OBJECT + (_o << 1), buffer_u16);
            if (_old != _p) {
                buffer_poke(_b, MAP_OFF_OBJECT + (_o << 1), buffer_u16, _p);
                if (_old != 0) _M.c_objs[_ci] -= 1;
                if (_p != 0) _M.c_objs[_ci] += 1;
                map__journal_put(_M, MapLayer.OBJECT, _x, _y, _p, _nolog);
                _n += 1;
            }
        }
    }
    if (_n == 0) return 0;
    // objects anchored in the rect cover up to max_fw - 1 cells to the right and max_fh - 1 rows up
    var _dx0 = max(0, _x0), _dy0 = max(0, _y0 - _D.max_fh + 1);
    var _dx1 = min(_M.pw - 1, _x0 + _w - 1 + _D.max_fw - 1), _dy1 = min(_M.ph - 1, _y0 + _h - 1);
    for (var _yy = _dy0; _yy <= _dy1; _yy++) for (var _xx = _dx0; _xx <= _dx1; _xx++) map__derive_cell(_M, _xx, _yy);
    for (var _cy = _dy0 >> 5; _cy <= _dy1 >> 5; _cy++) {
        for (var _cx = _dx0 >> 5; _cx <= _dx1 >> 5; _cx++) {
            var _cc = _cy * _M.cw + _cx;
            { _M.c_ver[_cc] += 1; _M.ver_total += 1; }
            map__changed(_M, _cc);
        }
    }
    map__dirty_area(_M, _x0 - 2, _y0 - 4, _x0 + _w + _D.max_fw, _y0 + _h);
    return _n;
}

/// @function map_set_above(map, x, y, id, [nolog])
/// @description Sets the above-layer id of a cell (Step 08: a prop id whose `above` frame is drawn over entities at
///              the cell's base point; Step 09 adds roofs). Its chunk re-bakes its above list; version +1.
/// @returns {Bool} True if it changed
function map_set_above(_M, _x, _y, _id, _nolog = false) {
    _x = floor(_x); _y = floor(_y); _id = floor(_id);
    if (_x < 0 || _y < 0 || _x >= _M.w || _y >= _M.h || _id < 0 || _id > 65535) return false;
    var _ci = (_y >> 5) * _M.cw + (_x >> 5);
    var _b = _M.c_buf[_ci];
    if (_b == -1) return false;
    var _o = MAP_OFF_ABOVE + ((((_y & 31) << 5) | (_x & 31)) << 1);
    if (buffer_peek(_b, _o, buffer_u16) == _id) return false;
    buffer_poke(_b, _o, buffer_u16, _id);
    { _M.c_ver[_ci] += 1; _M.ver_total += 1; }
    _M.c_rstamp[_ci] += 1;
    map__journal_put(_M, MapLayer.ABOVE, _x, _y, _id, _nolog);
    map__changed(_M, _ci);
    return true;
}

/// @function map_bulk_set(map, layer, x, y, value)
/// @description Generation / loading: raw write without derive, dirtying or journal. Finish with map_bulk_finish.
/// @returns {Bool}
function map_bulk_set(_M, _layer, _x, _y, _v) {
    if (_x < 0 || _y < 0 || _x >= _M.w || _y >= _M.h) return false;
    var _b = _M.c_buf[(_y >> 5) * _M.cw + (_x >> 5)];
    if (_b == -1) return false;
    var _o = ((_y & 31) << 5) | (_x & 31);
    switch (_layer) {
        case MapLayer.TERRAIN: buffer_poke(_b, MAP_OFF_TERRAIN + _o, buffer_u8, _v & 255); break;
        case MapLayer.VARIANT: buffer_poke(_b, MAP_OFF_VARIANT + _o, buffer_u8, _v & 255); break;
        case MapLayer.OBJECT:  buffer_poke(_b, MAP_OFF_OBJECT + (_o << 1), buffer_u16, _v & 65535); break;
        case MapLayer.ABOVE:   buffer_poke(_b, MAP_OFF_ABOVE + (_o << 1), buffer_u16, _v & 65535); break;
        default: return false;
    }
    return true;
}

/// @function map_bulk_finish(map)
/// @description After bulk writes: object counts, derived grids, roll caches invalidated, every chunk version and
///              render stamp +1 (one re-bake each).
function map_bulk_finish(_M) {
    for (var _ci = 0; _ci < _M.n; _ci++) map__count_objs(_M, _ci);
    for (var _cj = 0; _cj < _M.n; _cj++) {
        map__derive_chunk(_M, _cj);
        _M.c_roll_ok[_cj] = false;
        { _M.c_ver[_cj] += 1; _M.ver_total += 1; }
        _M.c_rstamp[_cj] += 1;
    }
}

/// @function map_rederive_all(map)
/// @description Rebuilds every derived cell (after the tile-def registry changed, e.g. `reload art`).
function map_rederive_all(_M) {
    for (var _ci = 0; _ci < _M.n; _ci++) { map__derive_chunk(_M, _ci); { _M.c_ver[_ci] += 1; _M.ver_total += 1; } }
}

/// Roll cache of a chunk (u16 per tile = top 10 bits of rng_hash(x, y, seed)); computed once, kept until the
/// variant layer changes (bulk) or the chunk unloads. Inlined hash (see map_roll): no calls in the loop.
function map__rolls(_M, _ci) {
    if (_M.c_roll_ok[_ci]) return _M.c_roll[_ci];
    var _b = _M.c_buf[_ci];
    if (_b == -1) return -1;
    var _r = _M.c_roll[_ci];
    if (_r == -1) { _r = map__buf_create(MAP_ROLL_BYTES); _M.c_roll[_ci] = _r; _M.rolls += 1; }
    var _hs = global.__mapdefs.salt_h;
    var _x0 = (_ci mod _M.cw) * CHUNK_TILES;
    var _y0 = (_ci div _M.cw) * CHUNK_TILES;
    for (var _o = 0; _o < 1024; _o++) {
        var _h = _hs[buffer_peek(_b, MAP_OFF_VARIANT + _o, buffer_u8)] ^ (_x0 + (_o & 31));
        _h = _h ^ (_h >> 16);
        _h = (_h * 51819 + (((_h * 34283) & 0xFFFF) << 16)) & RNG_M32;
        _h = _h ^ (_h >> 13);
        _h = (_h * 44597 + (((_h * 49842) & 0xFFFF) << 16)) & RNG_M32;
        _h = _h ^ (_h >> 16);
        _h = ((_h + RNG_HASH_YADD) & RNG_M32) ^ (_y0 + (_o >> 5));
        _h = _h ^ (_h >> 16);
        _h = (_h * 51819 + (((_h * 34283) & 0xFFFF) << 16)) & RNG_M32;
        _h = _h ^ (_h >> 13);
        _h = (_h * 44597 + (((_h * 49842) & 0xFFFF) << 16)) & RNG_M32;
        _h = _h ^ (_h >> 16);
        buffer_poke(_r, _o << 1, buffer_u16, (_h >> 22) & 1023);
    }
    _M.c_roll_ok[_ci] = true;
    return _r;
}

/// @function map_variant_at(map, x, y)
/// @description Base variant the renderer draws at a cell (weighted pick of the terrain's LUT by the stateless roll).
/// @returns {Real}
function map_variant_at(_M, _x, _y) {
    return map_variant_pick(map_get_terrain(_M, _x, _y), map_roll(_x, _y, map_get_variant(_M, _x, _y)));
}

// =====================================================================================
// Delta journal (feeds the Step 06 `world_delta` save module; apply-on-load is Step 11)
// =====================================================================================

/// @function map_journal_count()
/// @returns {Real} Cells in the journal (one entry per layer+cell, latest value)
function map_journal_count() {
    return ds_map_size(global.__map.journal);
}

/// @function map_journal_clear()
function map_journal_clear() {
    ds_map_clear(global.__map.journal);
    var _M = global.__map.active;
    if (_M != undefined) map_journal_reindex(_M);
}

/// @function map_journal_reindex(map)
/// @description Step 11: rebuilds the map's per-chunk journal key lists from the journal (after a load, an unstash
///              or a switch of active map). Allocates (one keys array): not for per-frame use.
/// @returns {Real} Keys indexed
function map_journal_reindex(_M) {
    for (var _i = 0; _i < _M.n; _i++) _M.c_jk[_i] = undefined;
    var _keys = ds_map_keys_to_array(global.__map.journal);
    var _n = 0;
    for (var _j = 0; _j < array_length(_keys); _j++) {
        var _k = _keys[_j];
        var _rem = _k mod MAP_KEY_LAYER;
        var _x = _rem mod 65536;
        var _y = _rem div 65536;
        if (_x >= _M.pw || _y >= _M.ph) continue;
        var _ci = (_y >> 5) * _M.cw + (_x >> 5);
        if (_M.c_jk[_ci] == undefined) _M.c_jk[_ci] = [];
        array_push(_M.c_jk[_ci], _k);
        _n += 1;
    }
    return _n;
}

/// Raw apply of one chunk's journal entries into its buffer (no derive, no log; map_chunk_install derives after).
function map__journal_apply_chunk(_M, _ci) {
    var _L = _M.c_jk[_ci];
    var _b = _M.c_buf[_ci];
    if (_L == undefined || _b == -1) return 0;
    var _J = global.__map.journal;
    var _n = 0;
    for (var _i = 0; _i < array_length(_L); _i++) {
        var _k = _L[_i];
        var _v = _J[? _k];
        if (_v == undefined) continue;
        var _l = _k div MAP_KEY_LAYER;
        var _rem = _k - _l * MAP_KEY_LAYER;
        var _o = (((_rem div 65536) & 31) << 5) | ((_rem mod 65536) & 31);
        switch (_l) {
            case MapLayer.TERRAIN: buffer_poke(_b, MAP_OFF_TERRAIN + _o, buffer_u8, _v & 255); break;
            case MapLayer.OBJECT:  buffer_poke(_b, MAP_OFF_OBJECT + (_o << 1), buffer_u16, _v & 65535); break;
            case MapLayer.ABOVE:   buffer_poke(_b, MAP_OFF_ABOVE + (_o << 1), buffer_u16, _v & 65535); break;
            default: continue;
        }
        _n += 1;
    }
    return _n;
}

/// @function map_journal_set_save_source(stash)
/// @description Step 11: the journal world_delta saves: -1 = the live journal (overworld active), or the ds_map
///              stash of the overworld's journal while a small map is active (scr_world_maps).
function map_journal_set_save_source(_J) {
    global.__map.save_src = _J;
}

/// @function map_journal_save_source()
/// @returns {Id.DsMap|Real} The stash set by map_journal_set_save_source, or -1
function map_journal_save_source() {
    var _J = global.__map.save_src;
    return (_J != -1 && ds_exists(_J, ds_type_map)) ? _J : -1;
}

/// @function map_journal_stash()
/// @description Moves the journal aside (test scenes and selftests edit maps that are not the world): returns a
///              counted ds_map holding the entries and leaves the journal empty. Undo with map_journal_unstash.
/// @returns {Id.DsMap}
function map_journal_stash() {
    var _copy = ds_map_create();
    dev_count_create(DevRes.DS);
    ds_map_copy(_copy, global.__map.journal);
    ds_map_clear(global.__map.journal);
    return _copy;
}

/// @function map_journal_unstash(stash)
/// @description Replaces the journal with a stash from map_journal_stash and frees the stash.
function map_journal_unstash(_copy) {
    if (_copy == -1 || !ds_exists(_copy, ds_type_map)) return;
    ds_map_copy(global.__map.journal, _copy);
    ds_map_destroy(_copy);
    dev_count_destroy(DevRes.DS);
    if (global.__map.save_src == _copy) global.__map.save_src = -1;
    var _M = global.__map.active;
    if (_M != undefined) map_journal_reindex(_M);
}

/// @function map_journal_stash_free(stash)
/// @description Step 11: frees a stash without restoring it (a load replaced the data it held).
function map_journal_stash_free(_copy) {
    if (_copy == -1 || !ds_exists(_copy, ds_type_map)) return;
    if (global.__map.save_src == _copy) global.__map.save_src = -1;
    ds_map_destroy(_copy);
    dev_count_destroy(DevRes.DS);
}

/// @function map_journal_load_entries(entries)
/// @description Step 11: replaces the journal with [[layer, x, y, value], ...] (a small map's saved edits) and
///              re-indexes the active map. Apply them to the map with map_journal_apply.
/// @returns {Real} Entries loaded
function map_journal_load_entries(_e) {
    var _J = global.__map.journal;
    ds_map_clear(_J);
    var _n = 0;
    for (var _i = 0; _i < array_length(_e); _i++) {
        var _r = _e[_i];
        if (!is_array(_r) || array_length(_r) < 4 || _r[3] < 0) continue;
        ds_map_set(_J, _r[0] * MAP_KEY_LAYER + _r[2] * 65536 + _r[1], _r[3]);
        _n += 1;
    }
    if (global.__map.active != undefined) map_journal_reindex(global.__map.active);
    return _n;
}

/// @function map_journal_entries([max], [journal])
/// @description Sorted (layer, y, x) entries [[layer, x, y, value], ...] (allocates: console, tests, save).
///              journal: a ds_map stash instead of the live journal (Step 11).
/// @returns {Array}
function map_journal_entries(_max = -1, _JS = -1) {
    var _J = (_JS != -1) ? _JS : global.__map.journal;
    var _keys = ds_map_keys_to_array(_J);
    array_sort(_keys, true);
    var _n = array_length(_keys);
    if (_max >= 0) _n = min(_n, _max);
    var _out = array_create(_n);
    for (var _i = 0; _i < _n; _i++) {
        var _k = _keys[_i];
        var _l = _k div MAP_KEY_LAYER;
        var _rem = _k - _l * MAP_KEY_LAYER;
        _out[_i] = [_l, _rem mod 65536, _rem div 65536, _J[? _k]];
    }
    return _out;
}

/// @function map_journal_apply(map)
/// @description Applies every journal entry to a map without logging (small maps on entry; the streamed overworld
///              applies per chunk in map_chunk_install instead).
/// @returns {Real} Entries that changed a tile
function map_journal_apply(_M) {
    var _e = map_journal_entries();
    var _n = 0;
    for (var _i = 0; _i < array_length(_e); _i++) {
        var _r = _e[_i];
        var _ok = false;
        switch (_r[0]) {
            case MapLayer.TERRAIN: _ok = map_set_terrain(_M, _r[1], _r[2], _r[3], true); break;
            case MapLayer.OBJECT:  _ok = map_set_object(_M, _r[1], _r[2], _r[3], true); break;
            case MapLayer.ABOVE:   _ok = map_set_above(_M, _r[1], _r[2], _r[3], true); break;
        }
        if (_ok) _n += 1;
    }
    return _n;
}

/// @function map_delta_write([journal])
/// @description Journal -> binary section (sorted): u32 count, then per record u8 layer, u16 x, u16 y, u16 value.
///              journal: a ds_map stash instead of the live journal (Step 11). Caller frees with map_delta_free.
/// @returns {Id.Buffer}
function map_delta_write(_JS = -1) {
    var _e = map_journal_entries(-1, _JS);
    var _n = array_length(_e);
    var _bytes = 4 + _n * 7;
    var _b = map__buf_create(_bytes);
    buffer_seek(_b, buffer_seek_start, 0);
    buffer_write(_b, buffer_u32, _n);
    for (var _i = 0; _i < _n; _i++) {
        var _r = _e[_i];
        buffer_write(_b, buffer_u8, _r[0]);
        buffer_write(_b, buffer_u16, _r[1]);
        buffer_write(_b, buffer_u16, _r[2]);
        buffer_write(_b, buffer_u16, _r[3]);
    }
    return _b;
}

/// @function map_delta_free(buffer)
function map_delta_free(_b) {
    if (_b != -1 && buffer_exists(_b)) map__buf_free(_b, buffer_get_size(_b));
}

/// @function map_delta_names()
/// @description Id tables written beside the deltas, so a later build can remap ids by name.
/// @returns {Struct} {terrain: [names by id], objects: [names by id, 0 = ""]}
function map_delta_names() {
    var _D = global.__mapdefs;
    return { terrain: util_deep_copy(_D.t_name), objects: util_deep_copy(_D.p_name) };
}

/// @function map_delta_read(buffer, terrain_names, object_names)
/// @description Replaces the journal with the records of a delta section; ids are remapped by name (an unknown name
///              drops the record with one WARN). Undefined name tables = ids kept as they are.
/// @returns {Struct} {count, dropped, ok}
function map_delta_read(_b, _tnames, _onames) {
    var _res = { count: 0, dropped: 0, ok: false };
    var _J = global.__map.journal;
    ds_map_clear(_J);
    if (_b == -1 || !buffer_exists(_b) || buffer_get_size(_b) < 4) return _res;
    var _size = buffer_get_size(_b);
    buffer_seek(_b, buffer_seek_start, 0);
    var _n = buffer_read(_b, buffer_u32);
    if (4 + _n * 7 > _size) { log_warn("map", "world_delta tiles: " + string(_n) + " records do not fit " + string(_size) + " bytes"); return _res; }
    var _D = global.__mapdefs;
    var _tmap = undefined;
    var _omap = undefined;
    if (is_array(_tnames)) {
        _tmap = array_create(array_length(_tnames), -1);
        for (var _i = 0; _i < array_length(_tnames); _i++) {
            var _id = _D.t_index[$ string(_tnames[_i])];
            _tmap[_i] = _id ?? -1;
        }
    }
    if (is_array(_onames)) {
        _omap = array_create(array_length(_onames), -1);
        _omap[0] = 0;
        for (var _j = 1; _j < array_length(_onames); _j++) {
            var _pid = _D.p_index[$ string(_onames[_j])];
            _omap[_j] = _pid ?? -1;
        }
    }
    for (var _r = 0; _r < _n; _r++) {
        var _l = buffer_read(_b, buffer_u8);
        var _x = buffer_read(_b, buffer_u16);
        var _y = buffer_read(_b, buffer_u16);
        var _v = buffer_read(_b, buffer_u16);
        if (_l == MapLayer.TERRAIN && _tmap != undefined) _v = (_v < array_length(_tmap)) ? _tmap[_v] : -1;
        else if ((_l == MapLayer.OBJECT || _l == MapLayer.ABOVE) && _omap != undefined) _v = (_v < array_length(_omap)) ? _omap[_v] : -1;
        if (_v < 0 || _l > MapLayer.ABOVE) { _res.dropped += 1; continue; }
        ds_map_set(_J, _l * MAP_KEY_LAYER + _y * 65536 + _x, _v);
        _res.count += 1;
    }
    if (_res.dropped > 0) log_warn("map", "world_delta: " + string(_res.dropped) + " tile records dropped (ids no longer in the registry)");
    _res.ok = true;
    if (global.__map.active != undefined) map_journal_reindex(global.__map.active);
    return _res;
}
