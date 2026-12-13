// scr_world (IDE folder World) — Step 11 world runtime, part 1: the overworld file (overworld.bin header + chunk index
// checked, the compressed file kept resident, one chunk inflated at a time), the world_meta.json registries (regions,
// settlements, spawn / resource zones, generated structures, portals, entrances) with lookups by id, the region grid
// (8 tiles per cell), the zone lookup (candidate list per chunk + exact shape test), coordinates (negatives safe),
// terrain_id, and the progressive load job the LOADING state runs (boot load, teleport warm-up) with its progress.
// Streaming / deltas / discovery / tracking: scr_world_stream. Map registry, small maps, portals, teleport, saves:
// scr_world_maps. Scene + console: scr_world_dev. Tests: scr_world_selftests.
// Docs: docs/systems/world_runtime.md, docs/schemas/world_bin.md, docs/schemas/world_meta.md.
// Dependency rule: may call util_, log_, assert_, data_, evt_, map_, chunk_, bld_, save_ (providers), dev_, con_,
// and the other scr_world_* parts.

#macro WORLD_MAGIC          "NMWB"
#macro WORLD_FORMAT         1
#macro WORLD_HEADER_BYTES   168
#macro WORLD_LAYER_COUNT    6
#macro WORLD_RAW_BYTES      8192
#macro WORLD_INDEX_ENTRY    12
#macro WORLD_RAW_TERRAIN    0
#macro WORLD_RAW_OBJECT     1024
#macro WORLD_RAW_ABOVE      3072
#macro WORLD_RAW_VARIANT    5120
#macro WORLD_RAW_REGION     6144
#macro WORLD_RAW_HEIGHT     7168
#macro WORLD_RCELL          8           // region grid cell side (tiles)
#macro WORLD_RGRID          256         // region grid side (WORLD_TILES / WORLD_RCELL)
#macro WORLD_ZK_SETTLEMENT  0           // zone kinds = priority (lower wins where zones overlap)
#macro WORLD_ZK_SPAWN       1
#macro WORLD_ZK_RESOURCE    2
#macro WORLD_BIN_REL        "world/overworld.bin"
#macro WORLD_META_REL       "world/world_meta.json"
#macro WORLD_TEST_REL       "world/world_test.bin"
#macro WORLD_OWNER          "world"

/// @function world_init(cfg)
/// @description Boot (obj_game Create, after save_init + bld_register_save): settings from balance.json (passed in
///              by the composition root), streaming / maps state, save modules + header providers, console commands.
///              The world itself loads later in the LOADING state (world_job_boot).
/// @param {Struct} _cfg {stream_radius, loads_per_frame, load_ms, region_hysteresis, track_hz, fade_s, load_budget_s,
///                      discover_radius, warm_radius}
function world_init(_cfg) {
    global.__world = {
        cfg: {
            radius: clamp(floor(data_get(_cfg, "stream_radius", 3)), 2, 6),
            loads_pf: clamp(floor(data_get(_cfg, "loads_per_frame", 2)), 1, 16),
            load_ms: max(0.1, data_get(_cfg, "load_ms", 1.5)),
            hyst: clamp(floor(data_get(_cfg, "region_hysteresis", 4)), 0, 16),
            track_hz: clamp(data_get(_cfg, "track_hz", 4), 1, 60),
            fade_s: max(0.01, data_get(_cfg, "fade_s", 0.25)),
            budget_s: max(0.1, data_get(_cfg, "load_budget_s", 2)),
            disc_r: clamp(floor(data_get(_cfg, "discover_radius", 1)), 0, 4),
            warm_r: clamp(floor(data_get(_cfg, "warm_radius", 2)), 0, 4)
        },
        loaded: false, error: "", F: undefined, meta: undefined, terrain_id: "none",
        t_lut: [], o_lut: [], t_ident: false, o_ident: false,
        regions: [], region_ix: {}, zones: [], zone_ix: {}, zcells: [], settlements: [],
        gen: [], portals: [], entrances: {},
        rgrid: -1,
        open_ms: 0, scan_ms: 0, warm_ms: 0, total_ms: 0,
        job: { active: false, kind: "", phase: 0, ci: 0, t0: 0, ret: GameState.MENU, label: "", progress: 0,
               ring: [], ri: 0, tx: 0, ty: 0, done_ok: false }
    };
    world_stream_init();
    world_maps_init();
    world_dev_init();
    save_header_provider("terrain_id", world_terrain_id);
    save_header_provider("location", world_location_key);
    save_set_header_check(world__check_header);
    save_set_blocker(world__save_blocker);
    log_info("world", "init: stream radius " + string(global.__world.cfg.radius) + " (unload " + string(global.__world.cfg.radius + 1)
        + "), " + string(global.__world.cfg.loads_pf) + " loads / " + string(global.__world.cfg.load_ms) + " ms per frame");
}

/// @function world_shutdown()
/// @description Clean Up (before bld_shutdown / map_shutdown): leaves the active map, frees the file and grids.
function world_shutdown() {
    if (!variable_global_exists("__world") || global.__world == undefined) return;
    world_maps_shutdown();
    world_stream_shutdown();
    world_dev_shutdown();
    world__close();
    global.__world = undefined;
}

/// @function world_loaded()
/// @returns {Bool} True once overworld.bin + world_meta.json are open and verified
function world_loaded() {
    return variable_global_exists("__world") && global.__world != undefined && global.__world.loaded;
}

/// @function world_error()
/// @returns {String} Why the world failed to load ("" = no failure)
function world_error() {
    return global.__world.error;
}

/// @function world_meta()
/// @returns {Struct|Undefined} Parsed world_meta.json (shared: read-only)
function world_meta() {
    return global.__world.meta;
}

/// @function world_cfg()
/// @returns {Struct} Streaming / tracking settings (read-only)
function world_cfg() {
    return global.__world.cfg;
}

// =====================================================================================
// World file (generic: overworld.bin and the world_test.bin fixture)
// =====================================================================================

/// @function world_file_open(rel)
/// @description Loads a world file into a counted buffer and checks magic, versions, sizes, the layer table and every
///              chunk index entry (offset / length inside the file, raw size 8192).
/// @returns {Struct} {ok, err, buf, size, H} — close with world_file_close
function world_file_open(_rel) {
    var _F = { ok: false, err: "", buf: -1, size: 0, H: undefined, rel: _rel };
    var _path = data_path(_rel);
    if (!file_exists(_path)) { _F.err = _rel + " not found (run python tools/worldgen/generate.py)"; return _F; }
    var _b = buffer_load(_path);
    if (_b < 0) { _F.err = _rel + ": buffer_load failed"; return _F; }
    _F.buf = _b;
    _F.size = buffer_get_size(_b);
    dev_count_create(DevRes.BUFFER, _F.size);
    var _H = world__read_header(_b, _F.size);
    if (is_string(_H)) { _F.err = _rel + ": " + _H; return _F; }
    _F.H = _H;
    _F.ok = true;
    return _F;
}

/// @function world_file_close(F)
function world_file_close(_F) {
    if (_F == undefined) return;
    if (_F.buf != -1 && buffer_exists(_F.buf)) {
        buffer_delete(_F.buf);
        dev_count_destroy(DevRes.BUFFER, _F.size);
    }
    _F.buf = -1;
    _F.ok = false;
}

/// Header + layer table + index checks. Returns the header struct or an error string.
function world__read_header(_b, _size) {
    if (_size < WORLD_HEADER_BYTES) return "file too short for a header (" + string(_size) + " bytes)";
    var _magic = "";
    for (var _i = 0; _i < 4; _i++) _magic += chr(buffer_peek(_b, _i, buffer_u8));
    if (_magic != WORLD_MAGIC) return "bad magic '" + _magic + "' (expected " + WORLD_MAGIC + ")";
    var _H = {};
    _H.format = buffer_peek(_b, 4, buffer_u16);
    _H.header_bytes = buffer_peek(_b, 6, buffer_u16);
    _H.w = buffer_peek(_b, 8, buffer_u32);
    _H.h = buffer_peek(_b, 12, buffer_u32);
    _H.chunk = buffer_peek(_b, 16, buffer_u16);
    _H.cw = buffer_peek(_b, 18, buffer_u16);
    _H.ch = buffer_peek(_b, 20, buffer_u16);
    _H.layers = buffer_peek(_b, 22, buffer_u16);
    _H.gen = buffer_peek(_b, 24, buffer_u32);
    _H.seed = buffer_peek(_b, 28, buffer_u32);
    _H.bp_sha = world__hex(_b, 32, 32);
    _H.flags = buffer_peek(_b, 64, buffer_u32);
    _H.raw = buffer_peek(_b, 68, buffer_u32);
    if (_H.format != WORLD_FORMAT) return "format_version " + string(_H.format) + " not supported (expected " + string(WORLD_FORMAT) + ")";
    if (_H.chunk != CHUNK_TILES || _H.cw < 1 || _H.ch < 1 || _H.w != _H.cw * CHUNK_TILES || _H.h != _H.ch * CHUNK_TILES)
        return "header sizes inconsistent (" + string(_H.w) + "x" + string(_H.h) + ", chunk " + string(_H.chunk) + ", " + string(_H.cw) + "x" + string(_H.ch) + " chunks)";
    if (_H.layers != WORLD_LAYER_COUNT || _H.header_bytes != WORLD_HEADER_BYTES)
        return "layer_count " + string(_H.layers) + " / header_bytes " + string(_H.header_bytes) + " differ from format 1";
    if (_H.raw != WORLD_RAW_BYTES) return "chunk_raw_bytes " + string(_H.raw) + " != " + string(WORLD_RAW_BYTES);
    var _names = ["terrain", "object", "above", "variant", "region", "height"];
    var _bpt = [1, 2, 2, 1, 1, 1];
    var _offs = [WORLD_RAW_TERRAIN, WORLD_RAW_OBJECT, WORLD_RAW_ABOVE, WORLD_RAW_VARIANT, WORLD_RAW_REGION, WORLD_RAW_HEIGHT];
    for (var _l = 0; _l < WORLD_LAYER_COUNT; _l++) {
        var _o = 72 + _l * 16;
        var _nm = "";
        for (var _c = 0; _c < 12; _c++) {
            var _ch = buffer_peek(_b, _o + _c, buffer_u8);
            if (_ch == 0) break;
            _nm += chr(_ch);
        }
        var _lb = buffer_peek(_b, _o + 12, buffer_u8);
        var _lo = buffer_peek(_b, _o + 14, buffer_u16);
        if (_nm != _names[_l] || _lb != _bpt[_l] || _lo != _offs[_l])
            return "layer table entry " + string(_l) + " = (" + _nm + ", " + string(_lb) + ", " + string(_lo) + ") differs from format 1 (" + _names[_l] + ")";
    }
    var _n = _H.cw * _H.ch;
    var _end = _H.header_bytes + WORLD_INDEX_ENTRY * _n;
    if (_size < _end) return "file truncated inside the chunk index (" + string(_size) + " < " + string(_end) + " bytes)";
    for (var _ci = 0; _ci < _n; _ci++) {
        var _e = _H.header_bytes + _ci * WORLD_INDEX_ENTRY;
        var _off = buffer_peek(_b, _e, buffer_u32);
        var _len = buffer_peek(_b, _e + 4, buffer_u32);
        var _raw = buffer_peek(_b, _e + 8, buffer_u32);
        if (_off < _end || _off + _len > _size || _len == 0 || _raw != WORLD_RAW_BYTES)
            return "chunk (" + string(_ci mod _H.cw) + ", " + string(_ci div _H.cw) + ") index entry [" + string(_off) + ", " + string(_len)
                + ", " + string(_raw) + "] points outside the file (" + string(_size) + " bytes) or is malformed";
    }
    return _H;
}

/// Lowercase hex of n bytes at offset.
function world__hex(_b, _off, _n) {
    static _dig = "0123456789abcdef";
    var _s = "";
    for (var _i = 0; _i < _n; _i++) {
        var _v = buffer_peek(_b, _off + _i, buffer_u8);
        _s += string_char_at(_dig, (_v >> 4) + 1) + string_char_at(_dig, (_v & 15) + 1);
    }
    return _s;
}

/// @function world_file_inflate(F, cx, cy)
/// @description One chunk: buffer_copy of its zlib stream into a temporary buffer, buffer_decompress, size check,
///              temporary deleted. Returns the raw 8 KiB chunk (NMWB layout; caller frees with world_raw_free) or -1.
/// @returns {Id.Buffer|Real}
function world_file_inflate(_F, _cx, _cy) {
    var _H = _F.H;
    if (!_F.ok || _cx < 0 || _cy < 0 || _cx >= _H.cw || _cy >= _H.ch) return -1;
    var _e = _H.header_bytes + (_cy * _H.cw + _cx) * WORLD_INDEX_ENTRY;
    var _off = buffer_peek(_F.buf, _e, buffer_u32);
    var _len = buffer_peek(_F.buf, _e + 4, buffer_u32);
    var _tmp = buffer_create(_len, buffer_fixed, 1);
    dev_count_create(DevRes.BUFFER, _len);
    buffer_copy(_F.buf, _off, _len, _tmp, 0);
    var _raw = -1;
    try { _raw = buffer_decompress(_tmp); } catch (_ex) { _raw = -1; }
    buffer_delete(_tmp);
    dev_count_destroy(DevRes.BUFFER, _len);
    if (_raw == -1 || _raw == undefined || !buffer_exists(_raw)) return -1;
    var _rs = buffer_get_size(_raw);
    dev_count_create(DevRes.BUFFER, _rs);
    if (_rs != WORLD_RAW_BYTES) { world_raw_free(_raw); return -1; }
    return _raw;
}

/// @function world_raw_free(raw)
function world_raw_free(_raw) {
    if (_raw != -1 && buffer_exists(_raw)) {
        dev_count_destroy(DevRes.BUFFER, buffer_get_size(_raw));
        buffer_delete(_raw);
    }
}

// =====================================================================================
// Open / verify / registries
// =====================================================================================

/// Reads + verifies overworld.bin and world_meta.json, builds the id tables and registries. Returns "" or the error.
function world__open() {
    var _W = global.__world;
    var _t0 = get_timer();
    world__close();
    var _F = world_file_open(WORLD_BIN_REL);
    if (!_F.ok) { world_file_close(_F); return _F.err; }
    _W.F = _F;
    var _H = _F.H;
    if (_H.w != WORLD_TILES || _H.h != WORLD_TILES) return WORLD_BIN_REL + ": size " + string(_H.w) + "x" + string(_H.h) + " (expected " + string(WORLD_TILES) + ")";
    var _M = data_load_json(WORLD_META_REL);
    if (!is_struct(_M)) return WORLD_META_REL + " missing or not valid JSON";
    var _hs = data_get(_M, "hashes", {});
    if (data_get(_M, "size", -1) != _H.w) return WORLD_META_REL + " :: size " + string(data_get(_M, "size", "?")) + " != bin " + string(_H.w);
    if (data_get(_M, "seed", -1) != _H.seed) return WORLD_META_REL + " :: seed " + string(data_get(_M, "seed", "?")) + " != bin seed " + string(_H.seed) + " (meta and bin from different builds)";
    if (data_get(_M, "generator_version", -1) != _H.gen) return WORLD_META_REL + " :: generator_version differs from the bin";
    if (string(data_get(_hs, "blueprint_sha256", "")) != _H.bp_sha) return WORLD_META_REL + " :: hashes.blueprint_sha256 differs from the bin header (meta and bin from different builds)";
    var _sha_want = string(data_get(_hs, "overworld_bin_sha1", ""));
    if (_sha_want == "") return WORLD_META_REL + " :: hashes.overworld_bin_sha1 missing (regenerate: python tools/worldgen/generate.py)";
    var _sha = buffer_sha1(_F.buf, 0, _F.size);
    if (string_lower(_sha) != string_lower(_sha_want)) return WORLD_BIN_REL + ": SHA-1 " + _sha + " != world_meta " + _sha_want + " (file damaged or replaced)";
    _W.meta = _M;
    var _err = world__build_luts(_M);
    if (_err != "") return _err;
    world__build_registries(_M);
    _W.terrain_id = string(_H.seed) + ":" + string_copy(_H.bp_sha, 1, 16);
    if (_W.rgrid == -1) {
        _W.rgrid = buffer_create(WORLD_RGRID * WORLD_RGRID, buffer_fixed, 1);
        dev_count_create(DevRes.BUFFER, WORLD_RGRID * WORLD_RGRID);
    }
    buffer_fill(_W.rgrid, 0, buffer_u8, 0, WORLD_RGRID * WORLD_RGRID);
    _W.open_ms = (get_timer() - _t0) / 1000;
    log_info("world", "opened " + WORLD_BIN_REL + " (" + string(_F.size) + " bytes, seed " + string(_H.seed) + ", SHA-1 ok) + meta: "
        + string(array_length(_W.regions) - 1) + " regions, " + string(array_length(_W.settlements)) + " settlements, "
        + string(array_length(_W.zones)) + " zones, " + string(array_length(_W.gen)) + " structures, " + string(array_length(_W.portals))
        + " portals in " + string_format(_W.open_ms, 1, 1) + " ms" + ((_W.t_ident && _W.o_ident) ? "" : " (id remap active: slow decode path)"));
    return "";
}

/// Frees the file, the grids and the registries (the active map is the maps module's business).
function world__close() {
    var _W = global.__world;
    if (_W.F != undefined) { world_file_close(_W.F); _W.F = undefined; }
    if (_W.rgrid != -1 && buffer_exists(_W.rgrid)) {
        buffer_delete(_W.rgrid);
        dev_count_destroy(DevRes.BUFFER, WORLD_RGRID * WORLD_RGRID);
    }
    _W.rgrid = -1;
    _W.loaded = false;
    _W.meta = undefined;
}

/// Bin terrain / object ids -> runtime registry ids by name (meta terrain_ids / object_names). Identity = fast copy.
function world__build_luts(_M) {
    var _W = global.__world;
    var _tn = data_get(_M, "terrain_ids", undefined);
    var _on = data_get(_M, "object_names", undefined);
    if (!is_array(_tn) || array_length(_tn) == 0 || array_length(_tn) > 256) return WORLD_META_REL + " :: terrain_ids missing or longer than 256";
    if (!is_array(_on) || array_length(_on) == 0) return WORLD_META_REL + " :: object_names missing (regenerate the world)";
    var _void = max(0, map_terrain_id("void_abyss"));
    _W.t_lut = array_create(256, _void);
    _W.t_ident = true;
    var _miss = [];
    for (var _i = 0; _i < array_length(_tn); _i++) {
        var _id = map_terrain_id(string(_tn[_i]));
        if (_id < 0) { array_push(_miss, string(_tn[_i])); _id = _void; }
        _W.t_lut[_i] = _id;
        if (_id != _i) _W.t_ident = false;
    }
    _W.o_lut = array_create(max(65536, array_length(_on)), 0);
    _W.o_ident = true;
    for (var _j = 1; _j < array_length(_on); _j++) {
        var _pid = map_prop_id(string(_on[_j]));
        if (_pid <= 0) { array_push(_miss, string(_on[_j])); _pid = 0; }
        _W.o_lut[_j] = _pid;
        if (_pid != _j) _W.o_ident = false;
    }
    if (array_length(_miss) > 0) {
        log_warn("world", string(array_length(_miss)) + " world tile names are not in the art registry (drawn as void / no object): "
            + util_str_join(world__slice(_miss, 0, 8), ", ") + (array_length(_miss) > 8 ? ", ..." : ""));
    }
    return "";
}

/// Items from..from+n-1 of an array (new array).
function world__slice(_a, _from, _n) {
    var _out = [];
    for (var _i = _from; _i < min(array_length(_a), _from + _n); _i++) array_push(_out, _a[_i]);
    return _out;
}

/// Regions by index, zones (settlement rects, spawn / resource circles) + per-chunk candidate lists, generated
/// structures, portals, entrances.
function world__build_registries(_M) {
    var _W = global.__world;
    // regions: index 0 = outside every region (sea, border)
    var _rows = data_get(_M, "regions", []);
    var _max = 0;
    for (var _i = 0; _i < array_length(_rows); _i++) _max = max(_max, floor(data_get(_rows[_i], "index", 0)));
    _W.regions = array_create(_max + 1, undefined);
    _W.regions[0] = { index: 0, id: "", name_key: "world.region.none", lmin: 0, lmax: 0 };
    _W.region_ix = {};
    for (var _r = 0; _r < array_length(_rows); _r++) {
        var _row = _rows[_r];
        var _ix = floor(data_get(_row, "index", 0));
        var _lv = data_get(_row, "levels", [0, 0]);
        if (_ix <= 0) continue;
        var _R = { index: _ix, id: string(data_get(_row, "id", "")), name_key: string(data_get(_row, "name_key", "")),
                   lmin: _lv[0], lmax: _lv[1], row: _row };
        _W.regions[_ix] = _R;
        _W.region_ix[$ _R.id] = _ix;
    }
    for (var _k = 0; _k < array_length(_W.regions); _k++) if (_W.regions[_k] == undefined) _W.regions[_k] = _W.regions[0];
    // zones
    _W.zones = [];
    _W.zone_ix = {};
    _W.settlements = data_get(_M, "settlements", []);
    for (var _s = 0; _s < array_length(_W.settlements); _s++) {
        var _st = _W.settlements[_s];
        var _rr = data_get(_st, "reserved_rect", [0, 0, 0, 0]);
        var _rg = world_region_by_id(string(data_get(_st, "region", "")));
        world__zone_add(WORLD_ZK_SETTLEMENT, string(_st.id), string(data_get(_st, "name_key", "")), _rg.lmin, _rg.lmax, 0, _rr[0], _rr[1], _rr[2], _rr[3], 0);
    }
    var _sp = data_get(_M, "spawn_zones", []);
    for (var _z = 0; _z < array_length(_sp); _z++) {
        var _zr = _sp[_z];
        var _lv2 = data_get(_zr, "levels", [1, 1]);
        world__zone_add(WORLD_ZK_SPAWN, string(_zr.id), "world.zone.spawn", _lv2[0], _lv2[1], 1, _zr.x, _zr.y, 0, 0, data_get(_zr, "r", 1));
    }
    var _rs = data_get(_M, "resource_zones", []);
    for (var _q = 0; _q < array_length(_rs); _q++) {
        var _rz = _rs[_q];
        var _rg2 = world_region_by_id(string(data_get(_rz, "region", "")));
        world__zone_add(WORLD_ZK_RESOURCE, string(_rz.id), "world.zone.resource_" + string(data_get(_rz, "kind", "ore")), _rg2.lmin, _rg2.lmax,
            1, _rz.x, _rz.y, 0, 0, data_get(_rz, "r", 1));
    }
    // candidate lists per chunk (bounding box overlap)
    var _cn = (WORLD_TILES div CHUNK_TILES);
    _W.zcells = array_create(_cn * _cn, undefined);
    for (var _a = 0; _a < array_length(_W.zones); _a++) {
        var _Z = _W.zones[_a];
        var _cx0 = clamp(floor(_Z.bx0 / CHUNK_TILES), 0, _cn - 1), _cx1 = clamp(floor(_Z.bx1 / CHUNK_TILES), 0, _cn - 1);
        var _cy0 = clamp(floor(_Z.by0 / CHUNK_TILES), 0, _cn - 1), _cy1 = clamp(floor(_Z.by1 / CHUNK_TILES), 0, _cn - 1);
        for (var _cy = _cy0; _cy <= _cy1; _cy++) for (var _cx = _cx0; _cx <= _cx1; _cx++) {
            var _c = _cy * _cn + _cx;
            if (_W.zcells[_c] == undefined) _W.zcells[_c] = [];
            array_push(_W.zcells[_c], _a);
        }
    }
    // generated structures (baked into the bin), portals, entrances
    _W.gen = [];
    var _gs = data_get(_M, "structures", []);
    for (var _g = 0; _g < array_length(_gs); _g++) if (data_get(_gs[_g], "baked", false) == true) array_push(_W.gen, _gs[_g]);
    _W.portals = data_get(_M, "portals", []);
    _W.entrances = {};
    var _en = data_get(_M, "entrances", []);
    for (var _e = 0; _e < array_length(_en); _e++) {
        var _er = _en[_e];
        _W.entrances[$ string(_er.id)] = { x: _er.x, y: _er.y, facing: string(data_get(_er, "facing", "down")) };
    }
}

/// shape 0 = rect (x, y, w, h), 1 = circle (centre x, y, radius r). Bounding box kept for the chunk lists.
function world__zone_add(_kind, _id, _key, _lmin, _lmax, _shape, _x, _y, _w, _h, _r) {
    var _W = global.__world;
    var _Z = { kind: _kind, id: _id, name_key: _key, lmin: _lmin, lmax: _lmax, shape: _shape, x: _x, y: _y, w: _w, h: _h, r: _r,
               r2: _r * _r, area: (_shape == 0) ? _w * _h : pi * _r * _r,
               bx0: (_shape == 0) ? _x : _x - _r, by0: (_shape == 0) ? _y : _y - _r,
               bx1: (_shape == 0) ? _x + _w - 1 : _x + _r, by1: (_shape == 0) ? _y + _h - 1 : _y + _r };
    _W.zone_ix[$ _id] = array_length(_W.zones);
    array_push(_W.zones, _Z);
}

// =====================================================================================
// Chunk decode (bin -> Map chunk buffer)
// =====================================================================================

/// @function world_chunk_decode(cx, cy, dst)
/// @description Inflates overworld chunk (cx, cy) and writes terrain, variant, object and above into an 8 KiB Map
///              chunk buffer (scr_map layout); ids are remapped by name unless the tables are the identity (then 4
///              buffer_copy calls). Flags / cost are left to map_chunk_install's derive.
/// @returns {Bool} False if the chunk could not be inflated (dst untouched)
function world_chunk_decode(_cx, _cy, _dst) {
    var _W = global.__world;
    if (_W.F == undefined || !_W.F.ok) return false;
    var _raw = world_file_inflate(_W.F, _cx, _cy);
    if (_raw == -1) return false;
    buffer_copy(_raw, WORLD_RAW_VARIANT, 1024, _dst, MAP_OFF_VARIANT);
    if (_W.t_ident) {
        buffer_copy(_raw, WORLD_RAW_TERRAIN, 1024, _dst, MAP_OFF_TERRAIN);
    } else {
        var _tl = _W.t_lut;
        for (var _o = 0; _o < 1024; _o++) buffer_poke(_dst, MAP_OFF_TERRAIN + _o, buffer_u8, _tl[buffer_peek(_raw, WORLD_RAW_TERRAIN + _o, buffer_u8)]);
    }
    if (_W.o_ident) {
        buffer_copy(_raw, WORLD_RAW_OBJECT, 2048, _dst, MAP_OFF_OBJECT);
        buffer_copy(_raw, WORLD_RAW_ABOVE, 2048, _dst, MAP_OFF_ABOVE);
    } else {
        var _ol = _W.o_lut;
        for (var _p = 0; _p < 2048; _p += 2) {
            buffer_poke(_dst, MAP_OFF_OBJECT + _p, buffer_u16, _ol[buffer_peek(_raw, WORLD_RAW_OBJECT + _p, buffer_u16)]);
            buffer_poke(_dst, MAP_OFF_ABOVE + _p, buffer_u16, _ol[buffer_peek(_raw, WORLD_RAW_ABOVE + _p, buffer_u16)]);
        }
    }
    world_raw_free(_raw);
    return true;
}

/// Void chunk (a chunk that failed to inflate: logged, drawn as void, solid).
function world__fill_void(_dst) {
    var _vid = max(0, map_terrain_id("void_abyss"));
    buffer_fill(_dst, 0, buffer_u8, 0, MAP_CHUNK_BYTES);
    buffer_fill(_dst, MAP_OFF_TERRAIN, buffer_u8, _vid, 1024);
}

/// Region samples of one inflated chunk -> region grid (cell centres: local 4, 12, 20, 28).
function world__scan_chunk(_raw, _cx, _cy) {
    var _g = global.__world.rgrid;
    var _per = CHUNK_TILES div WORLD_RCELL;
    for (var _j = 0; _j < _per; _j++) {
        for (var _i = 0; _i < _per; _i++) {
            var _ly = _j * WORLD_RCELL + (WORLD_RCELL div 2);
            var _lx = _i * WORLD_RCELL + (WORLD_RCELL div 2);
            var _v = buffer_peek(_raw, WORLD_RAW_REGION + ((_ly << 5) | _lx), buffer_u8);
            buffer_poke(_g, (_cy * _per + _j) * WORLD_RGRID + _cx * _per + _i, buffer_u8, _v);
        }
    }
}

// =====================================================================================
// Lookups
// =====================================================================================

/// @function world_region_at(tx, ty)
/// @description Region index of a tile from the region grid (8×8 tiles per cell); 0 outside the world / no region.
/// @returns {Real}
function world_region_at(_tx, _ty) {
    var _W = global.__world;
    if (_W.rgrid == -1 || _tx < 0 || _ty < 0 || _tx >= WORLD_TILES || _ty >= WORLD_TILES) return 0;
    var _v = buffer_peek(_W.rgrid, (_ty div WORLD_RCELL) * WORLD_RGRID + (_tx div WORLD_RCELL), buffer_u8);
    return (_v < array_length(_W.regions)) ? _v : 0;
}

/// @function world_region(index)
/// @returns {Struct} {index, id, name_key, lmin, lmax, row} (index 0 / unknown = "outside every region")
function world_region(_ix) {
    var _R = global.__world.regions;
    if (_ix < 0 || _ix >= array_length(_R)) return (array_length(_R) > 0) ? _R[0] : { index: 0, id: "", name_key: "world.region.none", lmin: 0, lmax: 0 };
    return _R[_ix];
}

/// @function world_region_by_id(id)
/// @returns {Struct} Region (index 0 entry when the id is unknown)
function world_region_by_id(_id) {
    var _ix = global.__world.region_ix[$ _id];
    return world_region((_ix == undefined) ? 0 : _ix);
}

/// @function world_region_count()
/// @returns {Real} Regions (index 0 not counted)
function world_region_count() {
    return max(0, array_length(global.__world.regions) - 1);
}

/// True if tile (tx, ty) is inside zone Z.
function world__zone_hit(_Z, _tx, _ty) {
    if (_Z.shape == 0) return _tx >= _Z.x && _ty >= _Z.y && _tx < _Z.x + _Z.w && _ty < _Z.y + _Z.h;
    var _dx = _tx - _Z.x, _dy = _ty - _Z.y;
    return _dx * _dx + _dy * _dy <= _Z.r2;
}

/// Better of two zone indices at a point: lower kind (settlement > spawn > resource), then smaller area, then index.
function world__zone_better(_a, _b) {
    if (_b < 0) return _a;
    var _Za = global.__world.zones[_a], _Zb = global.__world.zones[_b];
    if (_Za.kind != _Zb.kind) return (_Za.kind < _Zb.kind) ? _a : _b;
    if (_Za.area != _Zb.area) return (_Za.area < _Zb.area) ? _a : _b;
    return min(_a, _b);
}

/// @function world_zone_at(tx, ty)
/// @description Zone at a tile: the candidates listed for its chunk, exact shape test, priority settlement > spawn >
///              resource (then the smaller one). No allocation.
/// @returns {Real} Zone index, or -1
function world_zone_at(_tx, _ty) {
    var _W = global.__world;
    if (_tx < 0 || _ty < 0 || _tx >= WORLD_TILES || _ty >= WORLD_TILES || array_length(_W.zcells) == 0) return -1;
    var _L = _W.zcells[(_ty div CHUNK_TILES) * (WORLD_TILES div CHUNK_TILES) + (_tx div CHUNK_TILES)];
    if (_L == undefined) return -1;
    var _best = -1;
    for (var _i = 0; _i < array_length(_L); _i++) {
        var _z = _L[_i];
        if (world__zone_hit(_W.zones[_z], _tx, _ty)) _best = world__zone_better(_z, _best);
    }
    return _best;
}

/// Brute force over every zone (selftest reference).
function world__zone_at_brute(_tx, _ty) {
    var _W = global.__world;
    var _best = -1;
    for (var _z = 0; _z < array_length(_W.zones); _z++) if (world__zone_hit(_W.zones[_z], _tx, _ty)) _best = world__zone_better(_z, _best);
    return _best;
}

/// @function world_zone(index)
/// @returns {Struct|Undefined} Zone {kind, id, name_key, lmin, lmax, shape, x, y, w, h, r}
function world_zone(_ix) {
    var _Z = global.__world.zones;
    return (_ix >= 0 && _ix < array_length(_Z)) ? _Z[_ix] : undefined;
}

/// @function world_zone_index(id)
/// @returns {Real} Zone index of a zone id, or -1
function world_zone_index(_id) {
    var _i = global.__world.zone_ix[$ _id];
    return (_i == undefined) ? -1 : _i;
}

/// @function world_zone_centre(index, out)
/// @description Centre tile of a zone (a rectangle's middle, a circle's centre), written into out[0..1].
/// @returns {Bool} False for a bad index
function world_zone_centre(_ix, _out) {
    var _Z = world_zone(_ix);
    if (_Z == undefined) return false;
    _out[@ 0] = (_Z.shape == 0) ? _Z.x + _Z.w / 2 : _Z.x;
    _out[@ 1] = (_Z.shape == 0) ? _Z.y + _Z.h / 2 : _Z.y;
    return true;
}

/// @function world_zone_kind_name(kind)
/// @returns {String} "settlement" | "spawn" | "resource" | "none"
function world_zone_kind_name(_k) {
    switch (_k) {
        case WORLD_ZK_SETTLEMENT: return "settlement";
        case WORLD_ZK_SPAWN: return "spawn";
        case WORLD_ZK_RESOURCE: return "resource";
    }
    return "none";
}

/// @function world_settlement(id)
/// @returns {Struct|Undefined} world_meta settlement row
function world_settlement(_id) {
    var _S = global.__world.settlements;
    for (var _i = 0; _i < array_length(_S); _i++) if (_S[_i].id == _id) return _S[_i];
    return undefined;
}

/// @function world_settlement_at(tx, ty)
/// @returns {Struct|Undefined} The settlement whose radius covers this overworld tile
function world_settlement_at(_tx, _ty) {
    var _S = global.__world.settlements;
    for (var _i = 0; _i < array_length(_S); _i++) if (point_distance(_tx, _ty, _S[_i].x, _S[_i].y) <= _S[_i].radius) return _S[_i];
    return undefined;
}

/// @function world_entrance_overworld(id)
/// @returns {Struct|Undefined} {x, y, facing} from world_meta entrances
function world_entrance_overworld(_id) {
    return global.__world.entrances[$ _id];
}

/// @function world_gen_structures()
/// @returns {Array} Generated structures [{id, x, y, mirror, source}] (shared: read-only)
function world_gen_structures() {
    return global.__world.gen;
}

/// @function world_meta_portals()
/// @returns {Array} Overworld portal rows from world_meta [{id, kind, rect, target_map, target_entrance, auto}]
function world_meta_portals() {
    return global.__world.portals;
}

// =====================================================================================
// Coordinates (negatives safe: floor division, never >> on possibly negative values)
// =====================================================================================

/// @function world_tile_of(px)
/// @returns {Real} Tile coordinate of a world pixel coordinate (floor)
function world_tile_of(_px) {
    return floor(_px / TILE);
}

/// @function world_chunk_of(t)
/// @returns {Real} Chunk coordinate of a tile coordinate (floor; -1 for tiles -32..-1)
function world_chunk_of(_t) {
    return floor(_t / CHUNK_TILES);
}

/// @function world_local_of(t)
/// @returns {Real} Tile inside its chunk, 0..31 (also for negative tiles)
function world_local_of(_t) {
    return _t - floor(_t / CHUNK_TILES) * CHUNK_TILES;
}

/// @function world_tile_center_px(t)
/// @returns {Real} World px of a tile's centre
function world_tile_center_px(_t) {
    return _t * TILE + TILE / 2;
}

/// @function world_chebyshev(ax, ay, bx, by)
/// @returns {Real} max(|dx|, |dy|) (chunk rings)
function world_chebyshev(_ax, _ay, _bx, _by) {
    return max(abs(_ax - _bx), abs(_ay - _by));
}

// =====================================================================================
// Save hooks: terrain_id, location, load / save refusals
// =====================================================================================

/// @function world_terrain_id()
/// @description Header field terrain_id: "<terrain seed>:<first 16 hex of the blueprint SHA-256>" of the loaded world
///              ("none" before it loads). A save made on another world is refused on load.
/// @returns {String}
function world_terrain_id() {
    return global.__world.terrain_id;
}

/// @function world_location_key()
/// @description Header field location: text key of the region the focus is in (small maps: their name key).
/// @returns {String}
function world_location_key() {
    if (!world_loaded()) return "test";
    return world_maps_location_key();
}

/// Load refusal: another world's save, a load while the world is busy (loading, fading) or set aside by the map demo.
function world__check_header(_h) {
    var _W = global.__world;
    var _tid = string(data_get(_h, "terrain_id", "none"));
    if (_W.loaded && _tid != "none" && _tid != _W.terrain_id)
        return "the save was made on another world (terrain_id " + _tid + ", this build's world is " + _W.terrain_id + ")";
    if (_tid == "none") log_warn("world", "loading a save without terrain_id (made before Step 11): accepted");
    if (_W.job.active) return "the world is loading - try again when it finished";
    if (world_maps_busy()) return "a map transition is running";
    if (instance_exists(obj_game) && obj_game.state == GameState.MAP_DEMO && _W.loaded)
        return "leave the map demo first (its edits stand in for the world's journal)";
    return "";
}

/// Save refusal (save_can_save asks after its own rules).
function world__save_blocker() {
    var _W = global.__world;
    if (_W.job.active) return "the world is loading";
    if (world_maps_busy()) return "a map transition is running";
    if (actor_death_active()) return "the hero is dead (Step 29: no saving during the death sequence)";
    if (world_shrine_busy()) return "the hero is resting";
    if (world_travel_busy()) return "the hero is travelling";
    if (_W.loaded && instance_exists(obj_game) && obj_game.state == GameState.MAP_DEMO)
        return "the map demo's edits are not world deltas: save in WORLD_DEMO (world demo)";
    return "";
}

// =====================================================================================
// Load job (LOADING state): boot = open + region scan + attach + warm-up; warm = teleport warm-up
// =====================================================================================

/// @function world_job_boot(ret_state, fail_state)
/// @description Starts the boot load (obj_game LOADING calls world_job_step every frame until it ends, then enters
///              world_job_result_state()). Progress: world_job_progress / world_job_label.
function world_job_boot(_ret, _fail) {
    var _J = global.__world.job;
    _J.active = true; _J.kind = "boot"; _J.phase = 0; _J.ci = 0; _J.t0 = get_timer(); _J.ret = _ret; _J.fail = _fail;
    _J.label = T("world.load.reading"); _J.progress = 0; _J.done_ok = false;
    global.__world.error = "";
}

/// @function world_job_warm(tx, ty, ret_state)
/// @description Teleport warm-up: loads every chunk within warm_radius of (tx, ty) before play resumes.
function world_job_warm(_tx, _ty, _ret) {
    var _J = global.__world.job;
    _J.active = true; _J.kind = "warm"; _J.phase = 3; _J.t0 = get_timer(); _J.ret = _ret; _J.fail = _ret;
    _J.tx = _tx; _J.ty = _ty; _J.ri = 0;
    _J.ring = world_stream_ring(global.__world.cfg.warm_r);
    _J.label = T("world.load.warming"); _J.progress = 0; _J.done_ok = false;
}

/// @function world_job_active()
/// @returns {Bool}
function world_job_active() {
    return variable_global_exists("__world") && global.__world != undefined && global.__world.job.active;
}

/// @function world_job_progress()
/// @returns {Real} 0..1
function world_job_progress() {
    return global.__world.job.progress;
}

/// @function world_job_label()
/// @returns {String} What the job is doing (translated)
function world_job_label() {
    return global.__world.job.label;
}

/// @function world_job_result_state()
/// @returns {Real} GameState to enter after the job ended (fail_state when the boot load failed)
function world_job_result_state() {
    var _J = global.__world.job;
    return _J.done_ok ? _J.ret : _J.fail;
}

/// @function world_job_step(budget_ms)
/// @description One LOADING frame of the job. Returns true when the job has ended (ok or failed).
/// @returns {Bool}
function world_job_step(_budget_ms) {
    var _W = global.__world;
    var _J = _W.job;
    if (!_J.active) return true;
    var _t0 = get_timer();
    var _bud = _budget_ms * 1000;
    if (_J.phase == 0) {                                     // read + verify + registries (one frame)
        var _err = world__open();
        if (_err != "") { world__job_fail(_err); return true; }
        _J.phase = 1;
        _J.ci = 0;
        _J.label = T("world.load.regions");
        _J.progress = 0.05;
        return false;
    }
    if (_J.phase == 1) {                                     // region grid: every chunk inflated once
        var _H = _W.F.H;
        var _n = _H.cw * _H.ch;
        var _ts = get_timer();
        while (_J.ci < _n) {
            var _cx = _J.ci mod _H.cw, _cy = _J.ci div _H.cw;
            var _raw = world_file_inflate(_W.F, _cx, _cy);
            if (_raw == -1) { world__job_fail(WORLD_BIN_REL + ": chunk (" + string(_cx) + ", " + string(_cy) + ") does not inflate to 8192 bytes (file damaged)"); return true; }
            world__scan_chunk(_raw, _cx, _cy);
            world_raw_free(_raw);
            _J.ci += 1;
            if (get_timer() - _t0 >= _bud) break;
        }
        _W.scan_ms += (get_timer() - _ts) / 1000;
        _J.progress = 0.05 + 0.65 * (_J.ci / _n);
        if (_J.ci < _n) return false;
        _W.loaded = true;
        _J.phase = 2;
        return false;
    }
    if (_J.phase == 2) {                                     // overworld map + structures (focus = saved or start)
        if (!town_boot_step(_budget_ms)) { _J.label = T("town.load"); return false; }    // Step 43
        var _tw2 = get_timer();
        world_maps_boot_enter();                             // enters the overworld: warms radius warm_r itself
        _W.warm_ms += (get_timer() - _tw2) / 1000;
        var _f = world_maps_focus_tile();
        _J.tx = _f[0]; _J.ty = _f[1];
        _J.ri = 0;
        _J.ring = world_stream_ring(_W.cfg.warm_r);
        _J.phase = 3;
        _J.label = T("world.load.warming");
        _J.progress = 0.7;
        return false;
    }
    if (_J.phase == 3) {                                     // warm-up: radius warm_r loaded before play
        var _tw = get_timer();
        var _ring = _J.ring;
        var _cx0 = world_chunk_of(_J.tx), _cy0 = world_chunk_of(_J.ty);
        var _nr = array_length(_ring) div 2;
        while (_J.ri < _nr) {
            world_stream_load_chunk(_cx0 + _ring[_J.ri * 2], _cy0 + _ring[_J.ri * 2 + 1]);
            _J.ri += 1;
            if (get_timer() - _t0 >= _bud) break;
        }
        _W.warm_ms += (get_timer() - _tw) / 1000;
        world_stream_flush_events();
        var _base = (_J.kind == "boot") ? 0.7 : 0;
        _J.progress = _base + (1 - _base) * (_J.ri / max(1, _nr));
        if (_J.ri < _nr) return false;
        _J.active = false;
        _J.done_ok = true;
        var _ms = (get_timer() - _J.t0) / 1000;
        if (_J.kind == "boot") {
            _W.total_ms = _ms;
            var _line = "world ready in " + string_format(_ms, 1, 0) + " ms (open " + string_format(_W.open_ms, 1, 0) + ", region scan "
                + string_format(_W.scan_ms, 1, 0) + ", warm-up " + string_format(_W.warm_ms, 1, 0) + " ms; frames sliced at " + string(_budget_ms) + " ms)";
            if (_W.open_ms + _W.scan_ms + _W.warm_ms > _W.cfg.budget_s * 1000) log_warn("world", _line + " - over the " + string(_W.cfg.budget_s) + " s budget");
            else log_info("world", _line);
            world__on_ready();
        } else {
            log_info("world", "teleport warm-up: " + string(_nr) + " chunks in " + string_format(_ms, 1, 1) + " ms");
        }
        return true;
    }
    _J.active = false;
    return true;
}

function world__job_fail(_err) {
    var _W = global.__world;
    _W.error = _err;
    _W.job.active = false;
    _W.job.done_ok = false;
    world__close();
    log_error("world", "WORLD LOAD FAILED: " + _err + " - falling back to the map demo (MAP_DEMO)");
}

/// After the boot load: DEBUG live selftests that need the real world (they are manual-only, run once here).
function world__on_ready() {
    if (DEBUG) world_selftests_after_load();
}
