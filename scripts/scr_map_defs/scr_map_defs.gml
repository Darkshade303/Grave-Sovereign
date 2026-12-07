// scr_map_defs (IDE folder World) — tile-def registry: terrain and prop definitions read from the Step 07 manifest
// metadata (`tiles` slot), as flat arrays indexed by numeric id (no string lookups per tile), plus the frame tables
// ("asets") the chunk baker and the animated pass draw from. Owner: Step 08. Docs: docs/systems/tilemap.md.
//
// Ids (stable, stored in maps, world files and save deltas):
//   terrain id = index in the manifest's `tiles.blend_priority` list (= the `#` column of docs/systems/terrain_art.md);
//   prop id    = 1 + index in the sorted `tiles.props` names of the nature manifest (0 = no object).
//   Step 09: structure floors (manifests with tiles.kind "structures", set-name order, sorted names) are appended to
//   the terrain ids after blend_priority (priority 1000 + id: above every real terrain, no overlays: t_edge0 = -2);
//   structure props (walls, windows, furniture, outdoor) are appended after the nature props, same order.
//   Saves carry the name tables, so a later re-ordering is remapped by name (map_delta_read).
// Unknown or metadata-less terrain ids draw the magenta placeholder and log once; nothing here can throw.
//
// Asets ("art sets"): one entry = up to 4 animation frames of one drawable (terrain base variant, overlay tile, foam
// tile, prop body). Frame slot k of aset a lives at index a*4+k of the f_* arrays (static frames are copied 4×).
// Handles are created lazily on first use (a key that is never drawn is never looked up or logged) and re-read
// (sprite page, rect, origin) on every art epoch change (season variant switch, `reload art`).
// Step 12: per-tile seasons. The aset space is MAP_SEASONS blocks of `as_n1` asets; block s pins every season-variant
// key to season s (asset_frame_pinned), so one chunk can show two seasons (a region border, Frostmarch in summer).
// Aset a = block * as_n1 + base. The season of each 8-tile cell comes from a resolver registered by the time system
// (map_season_set_resolver); without one, every cell uses the active asset variant of group "season".
// Dependency rule: may call util_, log_, assert_, rng_, evt_, data_, asset_, dev_.

#macro MAP_SEASONS      4           // spring, summer, autumn, winter (aset blocks; order of map_season_names())
#macro MAP_SEASON_CELL  8           // tiles per season cell (= the Step 11 region grid cell)
#macro MAP_SEASON_GRID  6           // season cells per chunk side incl. a 1-cell ring (props overhang neighbours)

#macro MAP_VARIANTS     8           // base variants per terrain (manifest `variants` ≤ 8)
#macro MAP_BLOB         47          // blob-47 overlay tiles (tile 0 = empty)
#macro MAP_AFRAMES      4           // frame slots per aset
#macro MAP_OVERLAY_GE   true        // overlay mask = neighbours with priority >= H (Step 08 §5); false = exactly H (Step 07 preview rule)
#macro MAP_AS_EMPTY     3           // aset status: never drawn (overlay tile 0)
#macro MAP_ROLL_N       1024        // variant roll range (10 bits: weights within ~3 % at 100k samples; 8 bits drifted 9 %)

/// @function map_defs_init()
/// @description Creates the registry, reads the manifests' tile metadata, subscribes to art changes. Called by map_init.
function map_defs_init() {
    if (!variable_global_exists("__map_season")) {
        global.__map_season = { fn: undefined, names: ["spring", "summer", "autumn", "winter"], bumps: 0 };
    }
    global.__mapdefs = map__defs_create();
    map_defs_build();
    evt_on("asset_reloaded", "mapdefs", map__defs_on_reload);
    evt_on("asset_variant_changed", "mapdefs", map__defs_on_variant);
}

/// @function map_defs_shutdown()
function map_defs_shutdown() {
    evt_off_owner("mapdefs");
}

/// Empty registry (also used by selftests that swap it).
function map__defs_create() {
    var _salt = array_create(256, 0);
    for (var _s = 0; _s < 256; _s++) _salt[_s] = rng_fmix32((_s & RNG_M32) ^ RNG_GOLDEN);
    return {
        ok_terrain: false, ok_props: false, source_terrain: "", source_props: "", tiles_version: 0,
        // terrains (arrays sized 256 = the u8 id range, so hot loops never bounds-check)
        t_count: 0, t_name: [], t_index: {},
        t_known: array_create(256, false), t_magenta: array_create(256, true),
        t_prio: array_create(256, 0), t_flags: array_create(256, MAP_F_SOLID_T), t_costb: array_create(256, MAP_COST_BLOCKED),
        t_anim: array_create(256, false), t_fc: array_create(256, 0), t_frames: array_create(256, 1),
        t_variants: array_create(256, 1), t_weights: array_create(256, undefined),
        t_base0: array_create(256, 0), t_edge0: array_create(256, -1), t_lutrow: array_create(256, 0), t_lut: [],
        t_flam: array_create(256, 0), t_cost: array_create(256, 1), t_water: array_create(256, 0),
        t_foot: array_create(256, ""), t_harvest: array_create(256, ""),
        t_avg: array_create(256, make_colour_rgb(255, 0, 255)), avg_epoch: -1,
        m2t: map__blob_table(),
        foam_t: -1, foam_nb: array_create(256, false), foam_fc: 0,
        keys: { base: "tile/{id}/base_{v}", base_anim: "tile/{id}/base_{v}_f{f}", edge: "tile/{id}/edge_{t}",
                edge_anim: "tile/{id}/edge_{t}_f{f}", foam: "tile/foam/edge_{t}_f{f}" },
        // props (id 1..p_count; index 0 = none)
        p_count: 0, p_name: [""], p_index: {}, p_fw: [1], p_fh: [1], p_family: [""], p_solid: [false], p_flam: [0], p_above: [false],
        p_adx: [0], p_ady: [0], p_anim: [false], p_fc: [0], p_frames: [1], p_h_above: [-1], max_fw: 1, max_fh: 1,
        p_h_above_s: array_create(MAP_SEASONS, -1),       // Step 12: canopy handle per (prop, season block): p * MAP_SEASONS + s
        // asets (as_n = MAP_SEASONS * as_n1; the *0 offsets below are block-0 indices)
        as_n: 1, as_n1: 1, as_edge0: 0, as_foam0: 0, as_prop0: 0, as_ph: 0,
        as_made: [false], as_status: [2], as_fc: [0],
        f_hd: [-1, -1, -1, -1], f_spr: [-1, -1, -1, -1], f_x: [0, 0, 0, 0], f_y: [0, 0, 0, 0],
        f_w: [16, 16, 16, 16], f_ht: [16, 16, 16, 16], f_ox: [0, 0, 0, 0], f_oy: [0, 0, 0, 0],
        // animation classes: 0 = static; others (fps, frames) pairs
        fc_fps: [0], fc_frames: [1], fc_phase: [0],
        epoch: 0, rebuild_pending: false, refresh_pending: false,
        salt_h: _salt,
        part: array_create(8, 0),
        t_floor: array_create(256, false), floor_n: 0, sprops_n: 0, source_structures: 0,
        builds: 0
    };
}

// =====================================================================================
// Blob-47 (pure; mirrors tools/art/blob47.py)
// =====================================================================================

/// @function map_blob_reduce(mask)
/// @description Drops each corner bit (NE=2, SE=8, SW=32, NW=128) whose two edge bits are not both set.
/// @returns {Real} Reduced mask (one of the 47 shapes)
function map_blob_reduce(_mask) {
    var _m = _mask & 255;
    if ((_m & 2) && !((_m & 1) && (_m & 4))) _m &= ~2;        // NE needs N + E
    if ((_m & 8) && !((_m & 16) && (_m & 4))) _m &= ~8;       // SE needs S + E
    if ((_m & 32) && !((_m & 16) && (_m & 64))) _m &= ~32;    // SW needs S + W
    if ((_m & 128) && !((_m & 1) && (_m & 64))) _m &= ~128;   // NW needs N + W
    return _m;
}

/// 256 raw masks -> tile index 0..46 (index = rank of the reduced mask among the 47, ascending).
function map__blob_table() {
    var _seen = array_create(256, false);
    for (var _m = 0; _m < 256; _m++) _seen[map_blob_reduce(_m)] = true;
    var _rank = array_create(256, -1);
    var _n = 0;
    for (var _r = 0; _r < 256; _r++) if (_seen[_r]) { _rank[_r] = _n; _n += 1; }
    var _t = array_create(256, 0);
    for (var _k = 0; _k < 256; _k++) _t[_k] = _rank[map_blob_reduce(_k)];
    return _t;
}

// =====================================================================================
// Build (manifest metadata -> arrays)
// =====================================================================================

/// Reads `tiles` of the first manifest of an art group that has the given kind ("terrain" / "nature").
/// @returns {Struct|Undefined} {tiles, set}
function map__defs_read_tiles(_group, _kind) {
    var _index = data_load_json(ASSET_INDEX_FILE);
    if (!is_struct(_index)) return undefined;
    var _sets = data_get(_index, "sets", []);
    if (!is_array(_sets)) return undefined;
    // prefer the set of the active season (identical metadata, but its file is the one being drawn)
    var _want = _group + "_" + asset_get_variant("season");
    var _order = [];
    for (var _i = 0; _i < array_length(_sets); _i++) {
        var _e = _sets[_i];
        if (!is_struct(_e) || data_get(_e, "group", "") != _group || !is_string(_e[$ "manifest"])) continue;
        if (!file_exists(data_path(_e.manifest))) continue;           // renamed/missing: the asset system already logged it
        if (_e[$ "set"] == _want) array_insert(_order, 0, _e); else array_push(_order, _e);
    }
    for (var _j = 0; _j < array_length(_order); _j++) {
        var _doc = data_load_json(_order[_j].manifest);
        if (!is_struct(_doc)) continue;
        var _t = _doc[$ "tiles"];
        if (is_struct(_t) && data_get(_t, "kind", "") == _kind) return { tiles: _t, set: _order[_j].set };
    }
    return undefined;
}

/// Every manifest whose `tiles.kind` matches (any group), in set-name order. Allocates (registry build only).
/// @returns {Array} [{tiles, set}, ...]
function map__defs_read_all(_kind) {
    var _out = [];
    var _index = data_load_json(ASSET_INDEX_FILE);
    if (!is_struct(_index)) return _out;
    var _sets = data_get(_index, "sets", []);
    if (!is_array(_sets)) return _out;
    var _names = [];
    var _by = {};
    for (var _i = 0; _i < array_length(_sets); _i++) {
        var _e = _sets[_i];
        if (!is_struct(_e) || !is_string(_e[$ "manifest"]) || !is_string(_e[$ "set"])) continue;
        if (!file_exists(data_path(_e.manifest))) continue;
        array_push(_names, _e.set);
        _by[$ _e.set] = _e.manifest;
    }
    array_sort(_names, true);
    for (var _j = 0; _j < array_length(_names); _j++) {
        var _doc = data_load_json(_by[$ _names[_j]]);
        if (!is_struct(_doc)) continue;
        var _t = _doc[$ "tiles"];
        if (is_struct(_t) && data_get(_t, "kind", "") == _kind) array_push(_out, { tiles: _t, set: _names[_j] });
    }
    return _out;
}

/// Step 09: appends the `tiles.floors` of a structure manifest as terrain ids (sorted names; priority 1000 + id;
/// interior -> MAP_F_INTERIOR; never buildable; overlays off via t_edge0 = -2 after the layout).
function map__defs_floors(_D, _tiles) {
    var _fl = data_get(_tiles, "floors", undefined);
    if (!is_struct(_fl)) return;
    var _names = variable_struct_get_names(_fl);
    array_sort(_names, true);
    for (var _i = 0; _i < array_length(_names); _i++) {
        var _nm = _names[_i];
        var _row = _fl[$ _nm];
        if (!is_struct(_row)) continue;
        if (variable_struct_exists(_D.t_index, _nm)) {
            log_once("mapdefs_dup_floor_" + _nm, LogLevel.WARN, "map", "floor '" + _nm + "' defined twice - keeping the first");
            continue;
        }
        var _t = _D.t_count;
        if (_t > 255) {
            log_once("mapdefs_floor_cap", LogLevel.ERROR, "map", "terrain id space full (256) - floor '" + _nm + "' and later floors dropped");
            return;
        }
        array_push(_D.t_name, _nm);
        _D.t_index[$ _nm] = _t;
        _D.t_count = _t + 1;
        _D.t_known[_t] = true;
        _D.t_magenta[_t] = false;
        _D.t_floor[_t] = true;
        _D.floor_n += 1;
        _D.t_prio[_t] = 1000 + _t;
        var _solid = data_get(_row, "solid", false) == true;
        var _flam = data_get(_row, "flammable", 0);
        var _cost = data_get(_row, "move_cost", 1);
        var _f = 0;
        if (_solid) _f |= MAP_F_SOLID_T;
        if (_flam > 0) _f |= MAP_F_FLAMMABLE;
        if (data_get(_row, "interior", false) == true) _f |= MAP_F_INTERIOR;
        _D.t_flags[_t] = _f;
        _D.t_cost[_t] = _cost;
        _D.t_costb[_t] = _solid ? MAP_COST_BLOCKED : clamp(round(_cost * 32), 1, MAP_COST_BLOCKED - 1);
        _D.t_flam[_t] = _flam;
        _D.t_water[_t] = 0;
        _D.t_foot[_t] = data_get(_row, "footstep", "");
        _D.t_harvest[_t] = "";
        var _nv = clamp(floor(data_get(_row, "variants", 1)), 1, MAP_VARIANTS);
        _D.t_variants[_t] = _nv;
        var _w = data_get(_row, "weights", undefined);
        _D.t_weights[_t] = (is_array(_w) && array_length(_w) >= _nv) ? _w : undefined;
        _D.t_frames[_t] = 1;
        _D.t_anim[_t] = false;
        _D.t_fc[_t] = 0;
    }
}

/// @function map_defs_build()
/// @description (Re)builds the registry from the manifests. Keeps ids stable for the same manifest; bumps the art
///              epoch. Missing manifests -> empty tables (every terrain draws magenta, one log line per key / id).
function map_defs_build() {
    var _old = variable_global_exists("__mapdefs") ? global.__mapdefs : undefined;
    var _D = map__defs_create();
    if (_old != undefined) { _D.epoch = _old.epoch + 1; _D.builds = _old.builds + 1; }
    global.__mapdefs = _D;
    var _t0 = get_timer();
    var _ter = map__defs_read_tiles("terrain", "terrain");
    if (_ter == undefined) {
        log_once("mapdefs_no_terrain", LogLevel.WARN, "map", "no terrain manifest with `tiles` metadata (datafiles/art) - every terrain draws magenta");
    } else {
        map__defs_terrains(_D, _ter.tiles);
        _D.source_terrain = _ter.set;
    }
    var _nat = map__defs_read_tiles("nature", "nature");
    if (_nat == undefined) {
        log_once("mapdefs_no_nature", LogLevel.WARN, "map", "no nature manifest with `tiles` metadata - map objects draw magenta");
    } else {
        map__defs_props(_D, _nat.tiles);
        _D.source_props = _nat.set;
    }
    // Step 09: structure kits (floors -> terrains, pieces / furniture / outdoor -> props)
    var _st = map__defs_read_all("structures");
    _D.source_structures = array_length(_st);
    if (_D.source_structures == 0) {
        log_once("mapdefs_no_structures", LogLevel.WARN, "map", "no structure manifests (python tools/art/build.py --set structures) - structures draw magenta");
    }
    for (var _s = 0; _s < array_length(_st); _s++) {
        if (_D.ok_terrain) map__defs_floors(_D, _st[_s].tiles);
        var _n0 = array_length(_D.p_name);
        map__defs_props(_D, _st[_s].tiles);
        _D.sprops_n += array_length(_D.p_name) - _n0;
    }
    map__defs_layout(_D);
    for (var _ft = 0; _ft < _D.t_count; _ft++) if (_D.t_floor[_ft] && !_D.t_magenta[_ft]) _D.t_edge0[_ft] = -2;
    log_info("map", "tile defs: " + string(_D.t_count) + " terrains (" + (_D.ok_terrain ? _D.source_terrain : "none") + "), "
        + string(_D.p_count) + " props (" + (_D.ok_props ? _D.source_props : "none") + "), structures: " + string(_D.source_structures)
        + " sets, " + string(_D.floor_n) + " floors, " + string(_D.sprops_n) + " props; " + string(_D.as_n) + " asets, "
        + string(array_length(_D.fc_fps) - 1) + " animation classes (" + string_format((get_timer() - _t0) / 1000, 1, 1) + " ms)");
}

/// Animation class index for (fps, frames) (created on first use). Static = 0.
function map__defs_fc(_D, _fps, _frames) {
    if (_frames <= 1 || _fps <= 0) return 0;
    for (var _i = 1; _i < array_length(_D.fc_fps); _i++) {
        if (_D.fc_fps[_i] == _fps && _D.fc_frames[_i] == _frames) return _i;
    }
    array_push(_D.fc_fps, _fps);
    array_push(_D.fc_frames, min(_frames, MAP_AFRAMES));
    array_push(_D.fc_phase, 0);
    return array_length(_D.fc_fps) - 1;
}

function map__defs_terrains(_D, _tiles) {
    var _bp = data_get(_tiles, "blend_priority", []);
    var _terr = data_get(_tiles, "terrains", {});
    if (!is_array(_bp) || array_length(_bp) == 0 || array_length(_bp) > 255 || !is_struct(_terr)) {
        log_error("map", "terrain manifest :: tiles :: blend_priority/terrains :: missing or invalid - no terrain defs");
        return;
    }
    _D.ok_terrain = true;
    _D.tiles_version = data_get(_tiles, "version", 0);
    var _keys = data_get(_tiles, "keys", undefined);
    if (is_struct(_keys)) {
        var _kn = ["base", "base_anim", "edge", "edge_anim", "foam"];
        for (var _k = 0; _k < 5; _k++) if (is_string(_keys[$ _kn[_k]])) _D.keys[$ _kn[_k]] = _keys[$ _kn[_k]];
    }
    var _m2t = data_get(_tiles, "mask_to_tile", undefined);
    if (is_array(_m2t) && array_length(_m2t) == 256) {
        var _same = true;
        for (var _m = 0; _m < 256; _m++) if (_m2t[_m] != _D.m2t[_m]) { _same = false; break; }
        if (!_same) log_warn("map", "manifest mask_to_tile differs from the GML blob-47 table - using the manifest's");
        for (var _m2 = 0; _m2 < 256; _m2++) _D.m2t[_m2] = clamp(floor(_m2t[_m2]), 0, MAP_BLOB - 1);
    }
    _D.t_count = array_length(_bp);
    for (var _t = 0; _t < _D.t_count; _t++) {
        var _nm = string(_bp[_t]);
        array_push(_D.t_name, _nm);
        _D.t_index[$ _nm] = _t;
        _D.t_known[_t] = true;
        _D.t_prio[_t] = _t;
        var _row = _terr[$ _nm];
        if (!is_struct(_row)) {
            log_once("mapdefs_missing_" + _nm, LogLevel.WARN, "map", "terrain '" + _nm + "' (id " + string(_t)
                + ") has no metadata in the manifest - magenta def (solid, blocked)");
            continue;
        }
        _D.t_magenta[_t] = false;
        _D.t_prio[_t] = data_get(_row, "priority", _t);
        var _solid = data_get(_row, "solid", false);
        var _water = data_get(_row, "water_depth", 0);
        var _flam = data_get(_row, "flammable", 0);
        var _build = data_get(_row, "buildable", false);
        var _cost = data_get(_row, "move_cost", 1);
        var _f = 0;
        if (_solid) _f |= MAP_F_SOLID_T;
        if (_water > 0) _f |= MAP_F_WATER;
        if (_flam > 0) _f |= MAP_F_FLAMMABLE;
        if (_build) _f |= MAP_F_BUILDABLE;
        _D.t_flags[_t] = _f;
        _D.t_cost[_t] = _cost;
        _D.t_costb[_t] = _solid ? MAP_COST_BLOCKED : clamp(round(_cost * 32), 1, MAP_COST_BLOCKED - 1);
        _D.t_flam[_t] = _flam;
        _D.t_water[_t] = _water;
        _D.t_foot[_t] = data_get(_row, "footstep", "");
        _D.t_harvest[_t] = data_get(_row, "harvestable", "");
        var _nv = clamp(floor(data_get(_row, "variants", 1)), 1, MAP_VARIANTS);
        _D.t_variants[_t] = _nv;
        var _w = data_get(_row, "weights", undefined);
        _D.t_weights[_t] = (is_array(_w) && array_length(_w) >= _nv) ? _w : undefined;
        var _fr = floor(data_get(_row, "frames", 1));
        var _fps = data_get(_row, "fps", 0);
        _D.t_frames[_t] = max(1, _fr);
        _D.t_anim[_t] = (_fr > 1 && _fps > 0);
        _D.t_fc[_t] = map__defs_fc(_D, _fps, _fr);
    }
    // priorities must be unique (the baker identifies a terrain by its priority); duplicates -> blend index
    var _seen = {};
    for (var _u = 0; _u < _D.t_count; _u++) {
        var _pk = string(_D.t_prio[_u]);
        if (variable_struct_exists(_seen, _pk)) {
            log_warn("map", "terrain '" + _D.t_name[_u] + "' shares priority " + _pk + " - using its blend index " + string(_u));
            _D.t_prio[_u] = _u;
        }
        _seen[$ string(_D.t_prio[_u])] = true;
    }
    // foam
    var _foam = data_get(_tiles, "foam", undefined);
    if (is_struct(_foam)) {
        var _on = _D.t_index[$ string(_foam[$ "on"])];
        if (_on != undefined) {
            _D.foam_t = _on;
            var _nb = data_get(_foam, "neighbours", []);
            if (is_array(_nb)) for (var _n = 0; _n < array_length(_nb); _n++) {
                var _nid = _D.t_index[$ string(_nb[_n])];
                if (_nid != undefined) _D.foam_nb[_nid] = true;
            }
            _D.foam_fc = map__defs_fc(_D, data_get(_foam, "fps", 0), floor(data_get(_foam, "frames", 1)));
        }
    }
}

function map__defs_props(_D, _tiles) {
    var _props = data_get(_tiles, "props", undefined);
    if (!is_struct(_props)) {
        log_error("map", "nature manifest :: tiles :: props :: missing - no prop defs");
        return;
    }
    _D.ok_props = true;
    var _names = variable_struct_get_names(_props);
    array_sort(_names, true);
    for (var _i = 0; _i < array_length(_names); _i++) {
        var _nm = _names[_i];
        var _r = _props[$ _nm];
        if (!is_struct(_r)) continue;
        if (variable_struct_exists(_D.p_index, _nm)) {
            log_once("mapdefs_dup_prop_" + _nm, LogLevel.WARN, "map", "prop '" + _nm + "' defined by two manifests - keeping the first");
            continue;
        }
        var _id = array_length(_D.p_name);
        if (_id > 65535) break;
        array_push(_D.p_name, _nm);
        _D.p_index[$ _nm] = _id;
        var _fp = data_get(_r, "footprint", [1, 1]);
        var _fw = (is_array(_fp) && array_length(_fp) == 2) ? clamp(floor(_fp[0]), 1, 8) : 1;
        var _fh = (is_array(_fp) && array_length(_fp) == 2) ? clamp(floor(_fp[1]), 1, 8) : 1;
        array_push(_D.p_fw, _fw);
        array_push(_D.p_fh, _fh);
        _D.max_fw = max(_D.max_fw, _fw);
        _D.max_fh = max(_D.max_fh, _fh);
        array_push(_D.p_solid, data_get(_r, "solid", false) == true);
        array_push(_D.p_family, string(data_get(_r, "family", "")));        // Step 09: structure placement clears some families
        array_push(_D.p_flam, data_get(_r, "flammable", 0));
        var _ab = data_get(_r, "above", false) == true;
        array_push(_D.p_above, _ab);
        var _ao = data_get(_r, "above_offset", [0, 0]);
        array_push(_D.p_adx, (is_array(_ao) && array_length(_ao) == 2) ? _ao[0] : 0);
        array_push(_D.p_ady, (is_array(_ao) && array_length(_ao) == 2) ? _ao[1] : 0);
        var _fr = floor(data_get(_r, "frames", 1));
        var _fps = data_get(_r, "fps", 0);
        array_push(_D.p_frames, max(1, _fr));
        array_push(_D.p_anim, _fr > 1 && _fps > 0);
        array_push(_D.p_fc, map__defs_fc(_D, _fps, _fr));
        array_push(_D.p_h_above, _ab ? asset_frame("prop/" + _nm + "/above") : -1);
    }
    _D.p_count = array_length(_D.p_name) - 1;
}

/// Aset index layout, unknown-id fallbacks, variant LUTs.
function map__defs_layout(_D) {
    var _tc = _D.t_count;
    _D.as_edge0 = _tc * MAP_VARIANTS;
    _D.as_foam0 = _D.as_edge0 + _tc * MAP_BLOB;
    _D.as_prop0 = _D.as_foam0 + MAP_BLOB;
    _D.as_ph = _D.as_prop0 + _D.p_count + 1;
    _D.as_n1 = _D.as_ph + 1;
    _D.as_n = _D.as_n1 * MAP_SEASONS;                 // Step 12: one block per season
    _D.as_made = array_create(_D.as_n, false);
    _D.as_status = array_create(_D.as_n, 2);
    _D.as_fc = array_create(_D.as_n, 0);
    var _nf = _D.as_n * MAP_AFRAMES;
    _D.f_hd = array_create(_nf, -1);
    _D.f_spr = array_create(_nf, -1);
    _D.f_x = array_create(_nf, 0);
    _D.f_y = array_create(_nf, 0);
    _D.f_w = array_create(_nf, 16);
    _D.f_ht = array_create(_nf, 16);
    _D.f_ox = array_create(_nf, 0);
    _D.f_oy = array_create(_nf, 0);
    // variant LUTs: row t (MAP_ROLL_N rolls -> variant); row tc = unknown ids (all 0)
    _D.t_lut = array_create((_tc + 1) * MAP_ROLL_N, 0);
    for (var _id = 0; _id < 256; _id++) {
        var _ok = (_id < _tc) && !_D.t_magenta[_id];
        _D.t_lutrow[_id] = _ok ? _id * MAP_ROLL_N : _tc * MAP_ROLL_N;
        _D.t_base0[_id] = _ok ? _id * MAP_VARIANTS : _D.as_ph;
        _D.t_edge0[_id] = _ok ? (_D.as_edge0 + _id * MAP_BLOB) : -1;
        if (_id >= _tc) _D.t_prio[_id] = _id - 1000;     // unknown ids: unique, lower than every real terrain
    }
    for (var _t = 0; _t < _tc; _t++) {
        if (_D.t_magenta[_t]) continue;
        var _nv = _D.t_variants[_t];
        var _w = _D.t_weights[_t];
        var _sum = 0;
        for (var _i = 0; _i < _nv; _i++) _sum += (_w == undefined) ? 1 : max(0, _w[_i]);
        if (_sum <= 0) _sum = 1;
        for (var _r = 0; _r < MAP_ROLL_N; _r++) {
            var _u = (_r + 0.5) / MAP_ROLL_N * _sum;
            var _acc = 0;
            var _v = _nv - 1;
            for (var _j = 0; _j < _nv; _j++) {
                _acc += (_w == undefined) ? 1 : max(0, _w[_j]);
                if (_u < _acc) { _v = _j; break; }
            }
            _D.t_lut[_t * MAP_ROLL_N + _r] = _v;
        }
        for (var _a = 0; _a < MAP_VARIANTS; _a++) _D.as_fc[_t * MAP_VARIANTS + _a] = _D.t_fc[_t];
        for (var _e = 0; _e < MAP_BLOB; _e++) _D.as_fc[_D.as_edge0 + _t * MAP_BLOB + _e] = _D.t_fc[_t];
    }
    for (var _f = 0; _f < MAP_BLOB; _f++) _D.as_fc[_D.as_foam0 + _f] = _D.foam_fc;
    for (var _p = 1; _p <= _D.p_count; _p++) _D.as_fc[_D.as_prop0 + _p] = _D.p_fc[_p];
    // Step 12: the other season blocks share block 0's animation classes; placeholder status in every block
    for (var _sb = 1; _sb < MAP_SEASONS; _sb++) {
        var _o = _sb * _D.as_n1;
        for (var _c = 0; _c < _D.as_n1; _c++) _D.as_fc[_o + _c] = _D.as_fc[_c];
    }
    for (var _sp = 0; _sp < MAP_SEASONS; _sp++) _D.as_status[_sp * _D.as_n1 + _D.as_ph] = 2;
    // Step 12: canopy / above-layer handles pinned per season (season-variant keys only; others share one handle)
    var _names = map_season_names();
    _D.p_h_above_s = array_create((_D.p_count + 1) * MAP_SEASONS, -1);
    for (var _q = 1; _q <= _D.p_count; _q++) {
        if (!_D.p_above[_q]) continue;
        var _key = "prop/" + _D.p_name[_q] + "/above";
        for (var _s = 0; _s < MAP_SEASONS; _s++) _D.p_h_above_s[_q * MAP_SEASONS + _s] = asset_frame_pinned(_key, _names[_s]);
    }
    _D.refresh_pending = true;
}

// =====================================================================================
// Asets: lazy handle creation + per-epoch refresh
// =====================================================================================

/// Replaces {id} {v} {t} {f} in a key pattern.
function map__defs_key(_pat, _id, _v, _t, _f) {
    var _k = string_replace_all(_pat, "{id}", _id);
    _k = string_replace_all(_k, "{v}", string(_v));
    _k = string_replace_all(_k, "{t}", string(_t));
    return string_replace_all(_k, "{f}", string(_f));
}

/// Creates the frame handles of aset a (first use only) and reads their parts. Step 12: a = block * as_n1 + base; the
/// block's season pins season-variant keys (asset_frame_pinned).
function map__defs_make(_D, _a_full) {
    _D.as_made[_a_full] = true;
    var _b = _a_full * MAP_AFRAMES;
    var _blk = _a_full div _D.as_n1;
    var _a = _a_full mod _D.as_n1;            // base index: the layout tests below are block-0 offsets
    var _keys = array_create(MAP_AFRAMES, "");
    if (_a < _D.as_edge0) {
        var _t = _a div MAP_VARIANTS;
        var _v = (_a mod MAP_VARIANTS) mod max(1, _D.t_variants[_t]);
        for (var _k = 0; _k < MAP_AFRAMES; _k++) {
            _keys[_k] = _D.t_anim[_t] ? map__defs_key(_D.keys.base_anim, _D.t_name[_t], _v, 0, _k mod _D.t_frames[_t])
                                      : map__defs_key(_D.keys.base, _D.t_name[_t], _v, 0, 0);
        }
    } else if (_a < _D.as_foam0) {
        var _te = (_a - _D.as_edge0) div MAP_BLOB;
        var _ti = (_a - _D.as_edge0) mod MAP_BLOB;
        if (_ti == 0) { _D.as_status[_a_full] = MAP_AS_EMPTY; return; }
        for (var _k2 = 0; _k2 < MAP_AFRAMES; _k2++) {
            _keys[_k2] = _D.t_anim[_te] ? map__defs_key(_D.keys.edge_anim, _D.t_name[_te], 0, _ti, _k2 mod _D.t_frames[_te])
                                        : map__defs_key(_D.keys.edge, _D.t_name[_te], 0, _ti, 0);
        }
    } else if (_a < _D.as_prop0) {
        var _tf = _a - _D.as_foam0;
        if (_tf == 0) { _D.as_status[_a_full] = MAP_AS_EMPTY; return; }
        var _ff = max(1, _D.fc_frames[_D.foam_fc]);
        for (var _k3 = 0; _k3 < MAP_AFRAMES; _k3++) _keys[_k3] = map__defs_key(_D.keys.foam, "foam", 0, _tf, _k3 mod _ff);
    } else if (_a < _D.as_ph) {
        var _p = _a - _D.as_prop0;
        if (_p == 0) { _D.as_status[_a_full] = MAP_AS_EMPTY; return; }
        var _nm = _D.p_name[_p];
        for (var _k4 = 0; _k4 < MAP_AFRAMES; _k4++) {
            _keys[_k4] = _D.p_anim[_p] ? ("prop/" + _nm + "/base_" + string(_k4 mod _D.p_frames[_p])) : ("prop/" + _nm + "/base");
        }
    }
    var _sn = map_season_names()[_blk];
    for (var _j = 0; _j < MAP_AFRAMES; _j++) _D.f_hd[_b + _j] = (_keys[_j] == "") ? -1 : asset_frame_pinned(_keys[_j], _sn);
    map__defs_refresh_one(_D, _a_full);
}

/// Re-reads the 4 frame parts of aset a (sprite page, rect, origin). Status: 0 ready, 1 pending, 2 placeholder.
function map__defs_refresh_one(_D, _a) {
    var _base = _a mod _D.as_n1;
    if (_D.as_status[_a] == MAP_AS_EMPTY && _base != _D.as_ph) return;
    var _b = _a * MAP_AFRAMES;
    var _P = _D.part;
    var _worst = 0;
    var _is_prop = (_base >= _D.as_prop0 && _base < _D.as_ph);
    for (var _k = 0; _k < MAP_AFRAMES; _k++) {
        var _st = asset_frame_part(_D.f_hd[_b + _k], _P);
        if (_st == 1) { _worst = max(_worst, 1); _D.f_spr[_b + _k] = -1; continue; }
        _D.f_spr[_b + _k] = _P[0];
        _D.f_x[_b + _k] = _P[1];
        _D.f_y[_b + _k] = _P[2];
        _D.f_w[_b + _k] = _P[3];
        _D.f_ht[_b + _k] = _P[4];
        _D.f_ox[_b + _k] = _P[5];
        _D.f_oy[_b + _k] = _P[6];
        if (_st == 2) {
            _worst = 2;
            if (_is_prop) { _D.f_ox[_b + _k] = 8; _D.f_oy[_b + _k] = 16; }   // magenta square standing on the base point
        }
    }
    _D.as_status[_a] = _worst;
}

/// @function map_defs_refresh()
/// @description Applies a pending registry rebuild (after `reload art`) and re-reads every created aset after an
///              epoch change. Called by the chunk renderer before baking/drawing (Draw event), cheap when idle.
/// @returns {Real} 0 nothing to do, 1 frame parts re-read (new epoch), 2 registry rebuilt (aset ids may have moved)
function map_defs_refresh() {
    var _D = global.__mapdefs;
    var _res = 0;
    if (_D.rebuild_pending) {
        map_defs_build();
        _D = global.__mapdefs;
        _res = 2;
    }
    if (!_D.refresh_pending) return _res;
    _D.refresh_pending = false;
    for (var _a = 0; _a < _D.as_n; _a++) if (_D.as_made[_a]) map__defs_refresh_one(_D, _a);
    if (!_D.as_made[_D.as_ph]) { _D.as_made[_D.as_ph] = true; map__defs_refresh_one(_D, _D.as_ph); }
    return max(_res, 1);
}

/// Event: `reload art` -> rebuild the registry (metadata may have changed) at the next refresh.
function map__defs_on_reload(_pl) {
    var _D = global.__mapdefs;
    if (!_D.rebuild_pending) _D.epoch += 1;
    _D.rebuild_pending = true;
    _D.refresh_pending = true;
}

/// Event: a variant group changed (season) -> new epoch, asets re-read, chunks re-bake progressively.
function map__defs_on_variant(_pl) {
    var _D = global.__mapdefs;
    _D.epoch += 1;
    _D.refresh_pending = true;
}

/// @function map_defs_tick(seconds)
/// @description Global animation phases (one per animation class) from a shared clock: everything animates in sync.
function map_defs_tick(_t) {
    var _D = global.__mapdefs;
    var _n = array_length(_D.fc_fps);
    for (var _i = 1; _i < _n; _i++) _D.fc_phase[_i] = floor(_t * _D.fc_fps[_i]) mod _D.fc_frames[_i];
}

/// Average colour of each terrain's base_0 (current season), for flat chunk fallbacks. Recomputed once per epoch.
function map__defs_avg_colours(_D) {
    if (_D.avg_epoch == _D.epoch) return;
    _D.avg_epoch = _D.epoch;
    var _surf = surface_create(16, 16);
    if (!surface_exists(_surf)) return;
    dev_count_create(DevRes.SURFACE, 16 * 16 * 4);
    var _buf = buffer_create(16 * 16 * 4, buffer_fixed, 1);
    dev_count_create(DevRes.BUFFER, 16 * 16 * 4);
    for (var _t = 0; _t < _D.t_count; _t++) {
        if (_D.t_magenta[_t]) { _D.t_avg[_t] = make_colour_rgb(255, 0, 255); continue; }
        var _a = _t * MAP_VARIANTS + map_season_global_block() * _D.as_n1;   // Step 12: the calendar season's block
        if (!_D.as_made[_a]) map__defs_make(_D, _a);
        var _b = _a * MAP_AFRAMES;
        if (_D.as_status[_a] != 0 || _D.f_spr[_b] < 0) { _D.t_avg[_t] = make_colour_rgb(255, 0, 255); continue; }
        surface_set_target(_surf);
        draw_clear_alpha(c_black, 0);
        draw_sprite_part(_D.f_spr[_b], 0, _D.f_x[_b], _D.f_y[_b], 16, 16, 0, 0);
        surface_reset_target();
        buffer_get_surface(_buf, _surf, 0);
        var _r = 0, _g = 0, _bl = 0, _n = 0;
        for (var _i = 0; _i < 256; _i++) {
            var _px = buffer_peek(_buf, _i * 4, buffer_u32);       // BGRA in memory -> 0xAARRGGBB
            if (((_px >> 24) & 255) < 128) continue;
            _r += (_px >> 16) & 255;
            _g += (_px >> 8) & 255;
            _bl += _px & 255;
            _n += 1;
        }
        _D.t_avg[_t] = (_n > 0) ? make_colour_rgb(_r div _n, _g div _n, _bl div _n) : c_black;
    }
    buffer_delete(_buf);
    dev_count_destroy(DevRes.BUFFER, 16 * 16 * 4);
    surface_free(_surf);
    dev_count_destroy(DevRes.SURFACE, 16 * 16 * 4);
}

// =====================================================================================
// Public lookups (not for hot loops: they use struct lookups)
// =====================================================================================

/// @function map_terrain_id(name)
/// @returns {Real} Terrain id, or -1 if the registry has no such terrain
function map_terrain_id(_name) {
    var _id = global.__mapdefs.t_index[$ _name];
    return _id ?? -1;
}

/// @function map_terrain_footstep(id)
/// @description Step 16: footstep surface of a terrain (manifest tile metadata `footstep`: grass, dirt, stone, water,
///              wood, ...); "" for an unknown id or a terrain without one.
/// @returns {String}
function map_terrain_footstep(_id) {
    var _D = global.__mapdefs;
    return (_id >= 0 && _id < _D.t_count) ? _D.t_foot[_id] : "";
}

/// @function map_terrain_name(id)
/// @returns {String} Terrain name ("#<id>" for an id the registry does not know)
function map_terrain_name(_id) {
    var _D = global.__mapdefs;
    return (_id >= 0 && _id < _D.t_count) ? _D.t_name[_id] : ("#" + string(_id));
}

/// @function map_terrain_colour(id)
/// @description Step 36 (minimap): the average colour of a terrain's art in the current season. Draw events only (the
///              first call after a season change renders the table).
/// @returns {Constant.Colour} Magenta for an unknown id
function map_terrain_colour(_id) {
    var _D = global.__mapdefs;
    if (_D.avg_epoch != _D.epoch) map__defs_avg_colours(_D);
    return (_id >= 0 && _id < _D.t_count) ? _D.t_avg[_id] : c_fuchsia;
}

/// @function map_colour_epoch()
/// @returns {Real} Changes when map_terrain_colour changes (season, art reload)
function map_colour_epoch() {
    return global.__mapdefs.epoch;
}

/// @function map_terrain_count()
/// @returns {Real}
function map_terrain_count() {
    return global.__mapdefs.t_count;
}

/// @function map_prop_id(name)
/// @returns {Real} Object id (1..), or 0 if unknown
function map_prop_id(_name) {
    var _id = global.__mapdefs.p_index[$ _name];
    return _id ?? 0;
}

/// @function map_prop_name(id)
/// @returns {String} Prop name ("" for 0, "#<id>" if unknown)
function map_prop_name(_id) {
    var _D = global.__mapdefs;
    if (_id == 0) return "";
    return (_id > 0 && _id <= _D.p_count) ? _D.p_name[_id] : ("#" + string(_id));
}

/// @function map_prop_family(id)
/// @returns {String} Prop family from the manifest ("" for 0 / unknown)
function map_prop_family(_id) {
    var _D = global.__mapdefs;
    return (_id > 0 && _id <= _D.p_count) ? _D.p_family[_id] : "";
}

/// @function map_prop_count()
/// @returns {Real}
function map_prop_count() {
    return global.__mapdefs.p_count;
}

// =====================================================================================
// Step 12: per-tile seasons
// =====================================================================================

/// @function map_season_names()
/// @returns {Array<String>} Season block names in block order (shared: do not modify)
function map_season_names() {
    return global.__map_season.names;
}

/// @function map_season_block(name)
/// @returns {Real} Block index 0..3 of a season name, or -1
function map_season_block(_name) {
    return array_get_index(global.__map_season.names, _name);
}

/// @function map_season_global_block()
/// @returns {Real} Block of the active asset variant of group "season" (0 when the group is unknown)
function map_season_global_block() {
    return max(0, map_season_block(asset_get_variant("season")));
}

/// @function map_season_set_resolver(fn)
/// @description fn(M, cx, cy, out) fills out[0 .. MAP_SEASON_GRID² - 1] with the season block of each 8-tile cell of
///              chunk (cx, cy) plus a 1-cell ring (row-major, cell (i, j) covers tiles cx*32 + (i-1)*8 .. +7). Called once
///              per chunk bake (unit 0). undefined = every cell uses map_season_global_block().
function map_season_set_resolver(_fn) {
    global.__map_season.fn = _fn;
}

/// @function map_season_fill(M, cx, cy, out)
/// @description Season blocks of a chunk's cells (see map_season_set_resolver). Never throws; bad values -> global block.
function map_season_fill(_M, _cx, _cy, _out) {
    var _g = map_season_global_block();
    var _n = MAP_SEASON_GRID * MAP_SEASON_GRID;
    var _fn = global.__map_season.fn;
    if (_fn == undefined) { for (var _i = 0; _i < _n; _i++) _out[@ _i] = _g; return; }
    try {
        _fn(_M, _cx, _cy, _out);
    } catch (_ex) {
        log_once("map_season_resolver", LogLevel.ERROR, "map", "season resolver threw: " + log_exception_text(_ex) + " - global season used");
        for (var _j = 0; _j < _n; _j++) _out[@ _j] = _g;
        return;
    }
    for (var _k = 0; _k < _n; _k++) {
        var _v = _out[_k];
        if (!is_numeric(_v) || _v < 0 || _v >= MAP_SEASONS) _out[@ _k] = _g;
    }
}

/// @function map_defs_season_bump()
/// @description A cell's season changed (calendar season, regional snowfall): new art epoch, so resident chunks
///              re-bake progressively (visible first). Frame parts are unchanged (no refresh).
function map_defs_season_bump() {
    global.__mapdefs.epoch += 1;
    global.__map_season.bumps += 1;
}

/// @function map_defs_epoch()
/// @returns {Real} Art epoch (bumped by season changes and `reload art`; baked chunks of an older epoch re-bake)
function map_defs_epoch() {
    return global.__mapdefs.epoch;
}

/// @function map_defs_builds()
/// @description Registry build counter: ids may have moved when it changes (cached prop / terrain ids must be re-read).
/// @returns {Real}
function map_defs_builds() {
    return global.__mapdefs.builds;
}

/// @function map_defs_min_cost()
/// @description Step 13 (navigation heuristic): the smallest cost byte (move_cost × 32) of any non-solid known
///              terrain of the registry (roads 0.8 -> 26). 32 when the registry is empty.
/// @returns {Real} 1..254
function map_defs_min_cost() {
    var _D = global.__mapdefs;
    var _m = MAP_COST_BLOCKED;
    for (var _t = 0; _t < _D.t_count; _t++) if (_D.t_known[_t] && _D.t_costb[_t] < _m) _m = _D.t_costb[_t];
    return (_m >= MAP_COST_BLOCKED) ? 32 : _m;
}

/// @function map_terrain_is_floor(id)
/// @returns {Bool} True for a Step 09 structure floor terrain
function map_terrain_is_floor(_id) {
    return (_id >= 0 && _id < 256) ? global.__mapdefs.t_floor[_id] : false;
}

/// @function map_defs_ok()
/// @returns {Bool} True if terrain metadata was found
function map_defs_ok() {
    return global.__mapdefs.ok_terrain;
}

/// @function map_variant_pick(id, roll)
/// @description Variant of terrain id for a roll (0..MAP_ROLL_N-1) — the weighted LUT the baker uses.
/// @returns {Real}
function map_variant_pick(_id, _roll) {
    var _D = global.__mapdefs;
    if (_id < 0 || _id > 255) return 0;
    return _D.t_lut[_D.t_lutrow[_id] + (_roll & (MAP_ROLL_N - 1))];
}

/// @function map_roll(x, y, seed)
/// @description Roll = top 10 bits of rng_hash(x, y, seed) (Step 02 hash, stateless), inlined (no calls):
///              same coordinates -> same roll on every run. Coordinates are non-negative tile coordinates.
/// @returns {Real} 0..1023
function map_roll(_x, _y, _seed) {
    var _h = global.__mapdefs.salt_h[_seed & 255] ^ (_x & RNG_M32);
    _h = _h ^ (_h >> 16);
    _h = (_h * 51819 + (((_h * 34283) & 0xFFFF) << 16)) & RNG_M32;
    _h = _h ^ (_h >> 13);
    _h = (_h * 44597 + (((_h * 49842) & 0xFFFF) << 16)) & RNG_M32;
    _h = _h ^ (_h >> 16);
    _h = ((_h + RNG_HASH_YADD) & RNG_M32) ^ (_y & RNG_M32);
    _h = _h ^ (_h >> 16);
    _h = (_h * 51819 + (((_h * 34283) & 0xFFFF) << 16)) & RNG_M32;
    _h = _h ^ (_h >> 13);
    _h = (_h * 44597 + (((_h * 49842) & 0xFFFF) << 16)) & RNG_M32;
    _h = _h ^ (_h >> 16);
    return (_h >> 22) & 1023;
}
