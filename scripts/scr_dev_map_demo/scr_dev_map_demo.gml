// scr_dev_map_demo (IDE folder Debug) — Step 08 test scene GameState.MAP_DEMO + the map / chunk console commands.
// The scene generates a 256×256 map in GML (lattice value noise: water, sand, grass, forest, swamp, mountains with snow,
// a lava field with ash, a graveyard, two roads, props) and lets you fly over it: WASD (Shift = fast), readouts in the
// GUI. Keys (gameplay context): 1 next season, 2 paint a lava blob at the crosshair, 3 chunks debug, 4 chunks free,
// 5 walk mode (Step 09: an 80 px/s walker with tile collision that fades roofs and opens doors with `interact`).
// Structures placed with `bld place` live on this map (bld_attach / bld_detach) and are kept across demo restarts.
// The generator and its numbers are test-only (not game content: the real world is generated offline in Step 10).
// Owner: Step 08. Docs: docs/systems/tilemap.md.

#macro MDEMO_OWNER     "map_demo"
#macro MDEMO_SIZE      256
#macro MDEMO_SPEED     240         // camera px/s (sprint ×4)
#macro MDEMO_BENCH_N   600
#macro MDEMO_WALK_SPEED 80         // Step 09 walker px/s (sprint ×2); the real player is Step 16

/// @function dev_mapdemo_register_commands()
/// @description Console commands of the map model and renderer (called by map_init).
function dev_mapdemo_register_commands() {
    con_register("map demo", "enter or leave the Step 08 map demo scene (map demo on|off)", dev_mapdemo__cmd_demo,
        [{ name: "on", type: "bool", optional: true }]);
    con_register("map info", "active map: size, chunks, memory, renderer stats, tile under the crosshair", dev_mapdemo__cmd_info);
    con_register("map stress", "2048x2048 map: allocate + fill + bake 5x5 chunks, times + counters, then free", dev_mapdemo__cmd_stress);
    con_register("map set", "set terrain in a circle on the active map (map set lava 100 120 3)", dev_mapdemo__cmd_set,
        [{ name: "terrain", type: "string" }, { name: "x", type: "int" }, { name: "y", type: "int" },
         { name: "radius", type: "int", optional: true, def: 0 }]);
    con_register("map deltas", "delta journal: count + first n entries (map deltas 20)", dev_mapdemo__cmd_deltas,
        [{ name: "n", type: "int", optional: true, def: 10 }]);
    con_register("map season", "switch the art season (chunks re-bake progressively); no name = list", dev_mapdemo__cmd_season,
        [{ name: "name", type: "string", optional: true, def: "" }]);
    con_register("map bench", "600-frame camera flight over the demo map: frame + bake avg / p99 / worst ms", dev_mapdemo__cmd_bench);
    con_register("chunks free", "free every chunk surface (simulates GPU surface loss); re-bakes follow", dev_mapdemo__cmd_free);
    con_register("chunks debug", "chunk borders by state + per-chunk labels (chunks debug on|off)", dev_mapdemo__cmd_debug,
        [{ name: "on", type: "bool", optional: true }]);
}

// =====================================================================================
// Generator (test-only; deterministic per seed)
// =====================================================================================

/// Lattice of hashed values (one per `sp` tiles) covering w×h.
function dev_mapdemo__lattice(_w, _h, _sp, _salt) {
    var _gw = (_w div _sp) + 2;
    var _gh = (_h div _sp) + 2;
    var _g = array_create(_gw * _gh, 0);
    for (var _j = 0; _j < _gh; _j++) for (var _i = 0; _i < _gw; _i++) _g[_j * _gw + _i] = rng_hash01(_i, _j, _salt);
    return { g: _g, gw: _gw, sp: _sp };
}

/// Smooth bilinear sample of a lattice at tile (x, y): 0..1.
function dev_mapdemo__sample(_L, _x, _y) {
    var _fx = _x / _L.sp;
    var _fy = _y / _L.sp;
    var _ix = floor(_fx);
    var _iy = floor(_fy);
    var _tx = _fx - _ix;
    var _ty = _fy - _iy;
    _tx = _tx * _tx * (3 - 2 * _tx);
    _ty = _ty * _ty * (3 - 2 * _ty);
    var _g = _L.g;
    var _k = _iy * _L.gw + _ix;
    var _a = lerp(_g[_k], _g[_k + 1], _tx);
    var _b = lerp(_g[_k + _L.gw], _g[_k + _L.gw + 1], _tx);
    return lerp(_a, _b, _ty);
}

/// Prop ids of a list of names (unknown names skipped).
function dev_mapdemo__props(_names) {
    var _out = [];
    for (var _i = 0; _i < array_length(_names); _i++) {
        var _p = map_prop_id(_names[_i]);
        if (_p > 0) array_push(_out, _p);
    }
    return _out;
}

/// Terrain id by name, or the fallback id when the registry lacks it.
function dev_mapdemo__tid(_name, _fallback) {
    var _t = map_terrain_id(_name);
    return (_t < 0) ? _fallback : _t;
}

/// @function dev_mapdemo_generate(map, seed)
/// @description Fills a map (any size) with the demo world through map_bulk_set, then map_bulk_finish. Deterministic.
/// @returns {Struct} {props, ms}
function dev_mapdemo_generate(_M, _seed) {
    var _t0 = get_timer();
    var _w = _M.w;
    var _h = _M.h;
    var _s = (_seed & 0xFFFF) * 16;
    var _e1 = dev_mapdemo__lattice(_w, _h, 32, _s + 1);
    var _e2 = dev_mapdemo__lattice(_w, _h, 8, _s + 2);
    var _mo = dev_mapdemo__lattice(_w, _h, 24, _s + 3);
    var _he = dev_mapdemo__lattice(_w, _h, 48, _s + 4);
    var _de = dev_mapdemo__lattice(_w, _h, 6, _s + 5);
    var _grass = dev_mapdemo__tid("grass_lush", 0);
    var _T = {
        deep: dev_mapdemo__tid("deep_water", _grass), shallow: dev_mapdemo__tid("shallow_water", _grass),
        sand: dev_mapdemo__tid("sand", _grass), grass: _grass, meadow: dev_mapdemo__tid("meadow", _grass),
        dry: dev_mapdemo__tid("grass_dry", _grass), moor: dev_mapdemo__tid("moor_heather", _grass),
        forest: dev_mapdemo__tid("forest_floor", _grass), mud: dev_mapdemo__tid("mud_swamp", _grass),
        dirt: dev_mapdemo__tid("dirt", _grass), rock: dev_mapdemo__tid("rock", _grass), snow: dev_mapdemo__tid("snow", _grass),
        ice: dev_mapdemo__tid("ice", _grass), lava: dev_mapdemo__tid("lava", _grass), ash: dev_mapdemo__tid("ash", _grass),
        scorched: dev_mapdemo__tid("scorched", _grass), grave: dev_mapdemo__tid("graveyard", _grass),
        cursed: dev_mapdemo__tid("cursed_ground", _grass), farm: dev_mapdemo__tid("farmland", _grass),
        road: dev_mapdemo__tid("road_dirt", _grass), cobble: dev_mapdemo__tid("road_cobble", _grass)
    };
    // terrain
    var _gx0 = floor(_w * 0.62), _gy0 = floor(_h * 0.55), _gx1 = _gx0 + 16, _gy1 = _gy0 + 14;     // graveyard rect
    var _ry = floor(_h * 0.5);                                                                    // road rows
    var _rx = floor(_w * 0.375);                                                                  // cobble column
    for (var _y = 0; _y < _h; _y++) {
        for (var _x = 0; _x < _w; _x++) {
            var _e = dev_mapdemo__sample(_e1, _x, _y) * 0.72 + dev_mapdemo__sample(_e2, _x, _y) * 0.28;
            var _m = dev_mapdemo__sample(_mo, _x, _y);
            var _ht = dev_mapdemo__sample(_he, _x, _y);
            var _d = dev_mapdemo__sample(_de, _x, _y);
            var _t;
            if (_e < 0.30) _t = _T.deep;
            else if (_e < 0.37) _t = _T.shallow;
            else if (_e < 0.41) _t = _T.sand;
            else if (_e > 0.80) _t = (_m > 0.65) ? _T.ice : _T.snow;
            else if (_e > 0.70) _t = _T.rock;
            else if (_ht > 0.74) _t = (_ht > 0.80 && _d > 0.55) ? _T.lava : ((_ht > 0.78) ? _T.ash : _T.scorched);
            else if (_m > 0.70) _t = _T.mud;
            else if (_m > 0.56) _t = _T.forest;
            else if (_m < 0.22) _t = _T.dirt;
            else if (_m < 0.34) _t = _T.dry;
            else if (_ht < 0.28 && _m < 0.45) _t = _T.moor;
            else _t = (_d > 0.62) ? _T.meadow : _T.grass;
            var _water = (_t == _T.deep || _t == _T.shallow);
            if (!_water && _x >= _gx0 - 2 && _x < _gx1 + 2 && _y >= _gy0 - 2 && _y < _gy1 + 2) {
                _t = (_x >= _gx0 && _x < _gx1 && _y >= _gy0 && _y < _gy1) ? _T.grave : _T.cursed;
            } else if (!_water && _x >= _rx + 4 && _x < _rx + 20 && _y >= _ry + 4 && _y < _ry + 16) {
                _t = _T.farm;
            }
            if (!_water && _t != _T.lava && (_y == _ry || _y == _ry + 1)) _t = _T.road;
            if (!_water && _t != _T.lava && (_x == _rx || _x == _rx + 1) && _y > _h * 0.15 && _y < _h * 0.85) _t = _T.cobble;
            map_bulk_set(_M, MapLayer.TERRAIN, _x, _y, _t);
        }
    }
    // props (one anchor, then a 2-cell gap in the row and above so footprints rarely overlap)
    var _P = {
        forest: dev_mapdemo__props(["oak_1", "oak_2", "oak_3", "pine_1", "pine_2", "birch_1", "birch_2", "bush_1", "stump_1", "log_1", "giant_mushroom_1"]),
        grass: dev_mapdemo__props(["flowers_red", "flowers_yellow", "flowers_white", "flowers_blue", "tall_grass_1", "tall_grass_2", "bush_2", "berry_bush", "herb_patch_1", "oak_1"]),
        dry: dev_mapdemo__props(["tall_grass_1", "thorn_plant_1", "boulder_small", "dead_tree_1"]),
        rock: dev_mapdemo__props(["boulder_large", "boulder_medium", "boulder_small", "ore_iron_1", "ore_copper_1", "ore_silver_1"]),
        snow: dev_mapdemo__props(["pine_1", "pine_3", "boulder_medium", "ore_mythril_1"]),
        mud: dev_mapdemo__props(["swamp_willow_1", "swamp_willow_2", "reeds_1", "reeds_2", "giant_mushroom_2"]),
        ash: dev_mapdemo__props(["dead_tree_1", "dead_tree_2", "bones_1", "skull_1", "ore_ash_iron_1"]),
        grave: dev_mapdemo__props(["gravestone_1", "gravestone_2", "gravestone_3", "gravestone_4", "bones_2", "dead_tree_2"]),
        shallow: dev_mapdemo__props(["reeds_1", "reeds_2"]),
        deep: dev_mapdemo__props(["fishing_ripple_1", "fishing_ripple_2"])
    };
    var _props = 0;
    var _sb = (_seed * 7 + 11) & 255;
    for (var _y2 = 1; _y2 < _h; _y2++) {
        for (var _x2 = 0; _x2 < _w - 1; _x2++) {
            var _t2 = map_get_terrain(_M, _x2, _y2);
            var _list, _dens;
            if (_t2 == _T.forest) { _list = _P.forest; _dens = 40; }
            else if (_t2 == _T.grass || _t2 == _T.meadow) { _list = _P.grass; _dens = 8; }
            else if (_t2 == _T.dry || _t2 == _T.moor) { _list = _P.dry; _dens = 5; }
            else if (_t2 == _T.rock) { _list = _P.rock; _dens = 12; }
            else if (_t2 == _T.snow) { _list = _P.snow; _dens = 6; }
            else if (_t2 == _T.mud) { _list = _P.mud; _dens = 22; }
            else if (_t2 == _T.ash || _t2 == _T.scorched) { _list = _P.ash; _dens = 7; }
            else if (_t2 == _T.grave) { _list = _P.grave; _dens = 60; }
            else if (_t2 == _T.shallow) { _list = _P.shallow; _dens = 6; }
            else if (_t2 == _T.deep) { _list = _P.deep; _dens = 2; }
            else continue;
            var _n = array_length(_list);
            if (_n == 0 || (map_roll(_x2, _y2, _sb) >> 2) >= _dens) continue;      // density per 256
            if (map_get_object(_M, _x2 - 1, _y2) != 0 || map_get_object(_M, _x2 - 2, _y2) != 0
                || map_get_object(_M, _x2, _y2 - 1) != 0 || map_get_object(_M, _x2 + 1, _y2 - 1) != 0
                || map_get_object(_M, _x2 - 1, _y2 - 1) != 0) continue;
            var _p = _list[map_roll(_x2, _y2, _sb ^ 0x5A) mod _n];
            map_bulk_set(_M, MapLayer.OBJECT, _x2, _y2, _p);
            _props += 1;
        }
    }
    map_bulk_finish(_M);
    return { props: _props, ms: (get_timer() - _t0) / 1000 };
}

// =====================================================================================
// Scene
// =====================================================================================

/// @function dev_mapdemo_start()
/// @description Builds the demo map, makes it active, centres the camera, registers the scene passes.
function dev_mapdemo_start() {
    var _M = map_create(MDEMO_SIZE, MDEMO_SIZE, "demo");
    var _g = dev_mapdemo_generate(_M, 1);
    map_set_active(_M);
    bld_attach(_M);                               // Step 09: structures kept from the last demo / restored by a load
    var _cx = _M.w * TILE / 2;
    var _cy = _M.h * TILE / 2;
    global.__mdemo = {
        M: _M, stash: map_journal_stash(),        // the world's deltas are set aside; demo edits are not world deltas
        pos_x: _cx, pos_y: _cy, walk: false, gen_ms: _g.ms, props: _g.props,
        lines: [], line_timer: 0, msg: "generated " + string(_M.w) + "x" + string(_M.h) + " + " + string(_g.props) + " props in " + string_format(_g.ms, 1, 0) + " ms",
        bench: { active: false, i: 0, frame_ms: array_create(MDEMO_BENCH_N, 0), bake_ms: array_create(MDEMO_BENCH_N, 0),
                 bakes: 0, t: 0, sorted: array_create(MDEMO_BENCH_N, 0) }
    };
    cam_set_bounds(0, 0, _M.w * TILE, _M.h * TILE);
    cam_snap(_cx, _cy);
    render_register(RenderPass.WORLD_UI, MDEMO_OWNER, dev_mapdemo__draw_world_ui);
    render_register(RenderPass.GUI, MDEMO_OWNER, dev_mapdemo__draw_gui);
    log_info("mapdemo", global.__mdemo.msg);
}

/// @function dev_mapdemo_stop()
function dev_mapdemo_stop() {
    if (!variable_global_exists("__mdemo") || global.__mdemo == undefined) return;
    render_unregister_owner(MDEMO_OWNER);
    cam_clear_bounds();
    bld_set_tracked(0, 0, false);
    bld_detach();                                 // Step 09: structures become pending records (before the map goes)
    map_set_active(undefined);
    map_destroy(global.__mdemo.M);
    map_journal_unstash(global.__mdemo.stash);
    global.__mdemo = undefined;
    log_info("mapdemo", "map demo stopped");
}

/// @function dev_mapdemo_active()
/// @returns {Bool}
function dev_mapdemo_active() {
    return variable_global_exists("__mdemo") && global.__mdemo != undefined;
}

/// @function dev_mapdemo_update()
/// @description One Step (obj_game Step, MAP_DEMO state, before cam_update).
function dev_mapdemo_update() {
    var _S = global.__mdemo;
    if (_S == undefined) return;
    var _M = _S.M;
    var _B = _S.bench;
    if (_B.active) {
        dev_mapdemo__bench_step(_S);
    } else {
        if (_S.walk) {
            var _ws = MDEMO_WALK_SPEED * (input_held("sprint") ? 2 : 1) * DT;
            dev_mapdemo__walk(_S, input_x("move") * _ws, input_y("move") * _ws);
        } else {
            var _sp = MDEMO_SPEED * (input_held("sprint") ? 4 : 1) * DT;
            _S.pos_x += input_x("move") * _sp;
            _S.pos_y += input_y("move") * _sp;
        }
        if (input_pressed("hotbar_5")) {
            _S.walk = !_S.walk;
            _S.msg = _S.walk ? "walk mode: 80 px/s, walls / water block, E (interact) opens doors" : "fly mode";
        }
        if (input_pressed("interact")) _S.msg = bld_interact(_S.pos_x, _S.pos_y);
        if (input_pressed("hotbar_1")) {
            var _vs = asset_variants("season");
            if (array_length(_vs) > 0) {
                var _i = array_get_index(_vs, asset_get_variant("season"));
                asset_set_variant("season", _vs[(_i + 1) mod array_length(_vs)]);
                _S.msg = "season " + asset_get_variant("season") + ": chunks re-bake progressively";
            }
        }
        if (input_pressed("hotbar_2")) {
            var _n = dev_mapdemo__paint(_M, map_terrain_id("lava"), floor(_S.pos_x / TILE), floor(_S.pos_y / TILE), 2);
            _S.msg = "painted lava r2 at the crosshair: " + string(_n) + " tiles changed";
        }
        if (input_pressed("hotbar_3")) chunk_debug_set(!chunk_debug_get());
        if (input_pressed("hotbar_4")) {
            var _R = chunk_renderer();
            if (_R != undefined) _S.msg = "chunks free: " + string(chunk_free_all_surfaces(_R)) + " surfaces freed";
        }
    }
    var _hw = VIEW_W / 2;
    var _hh = VIEW_H / 2;
    _S.pos_x = clamp(_S.pos_x, _hw, max(_hw, _M.w * TILE - _hw));
    _S.pos_y = clamp(_S.pos_y, _hh, max(_hh, _M.h * TILE - _hh));
    if (_B.active) cam_snap(_S.pos_x, _S.pos_y); else cam_set_target(_S.pos_x, _S.pos_y);
    bld_set_tracked(_S.pos_x, _S.pos_y, true);

    _S.line_timer -= 1;
    if (_S.line_timer <= 0) {
        _S.line_timer = 15;
        dev_mapdemo__build_lines(_S);
    }
}

/// Readout lines (4 Hz; strings are built here, not in Draw).
function dev_mapdemo__build_lines(_S) {
    var _M = _S.M;
    var _R = chunk_renderer();
    var _tx = floor(_S.pos_x / TILE);
    var _ty = floor(_S.pos_y / TILE);
    var _f = map_get_flags(_M, _tx, _ty);
    var _o = map_get_object(_M, _tx, _ty);
    var _st = dev_frame_stats();
    _S.lines = [
        "MAP_DEMO  |  FPS " + string(fps) + " (real " + string(floor(fps_real)) + ", 1% low " + string_format(_st.low1_fps, 1, 0) + ")  |  season "
            + asset_get_variant("season") + "  |  journal " + string(map_journal_count()),
        "tile " + string(_tx) + "," + string(_ty) + " chunk " + string(_tx >> 5) + "," + string(_ty >> 5) + " v" + string(map_chunk_version(_M, _tx >> 5, _ty >> 5))
            + "  |  " + map_terrain_name(map_get_terrain(_M, _tx, _ty)) + " var " + string(map_variant_at(_M, _tx, _ty))
            + (_o != 0 ? "  object " + map_prop_name(_o) : "") + "  |  cost " + string(map_cost_in(_M, _tx, _ty))
            + ((_f & MAP_F_SOLID) != 0 ? " SOLID" : "") + ((_f & MAP_F_WATER) != 0 ? " water" : "")
            + ((_f & MAP_F_FLAMMABLE) != 0 ? " flammable" : "") + ((_f & MAP_F_BUILDABLE) != 0 ? " buildable" : ""),
        (_R == undefined) ? "no renderer" : ("chunks baked " + string(array_length(_R.surf_list)) + "/" + string(_R.cap) + "  bakes " + string(_R.bakes_frame)
            + "/f (max " + string(_R.bakes_max) + ", total " + string(_R.bakes_total) + ")  last " + string_format(_R.last_bake_ms, 1, 2)
            + " ms  anim " + string(_R.anim_drawn) + " (" + string_format(_R.anim_us / 1000, 1, 2) + " ms)  flat " + string(_R.flat_drawn)
            + "  lost " + string(_R.lost_total) + "  |  surfaces " + string(_R.surf_count) + " MiB, map data "
            + string_format(map_bytes(_M) / 1048576, 1, 2) + " MiB"),
        dev_mapdemo__bld_line(_tx, _ty),
        _S.msg,
        _S.bench.active ? ("BENCH frame " + string(_S.bench.i) + "/" + string(MDEMO_BENCH_N))
            : ((_S.walk ? "WASD walk" : "WASD fly") + " (Shift fast)   1 season   2 paint lava   3 chunks debug   4 chunks free   5 walk/fly"
               + "   E door   (console: map info, bld place, bld debug)")
    ];
}

/// Step 09 readout: structures on the map + the one under the crosshair.
function dev_mapdemo__bld_line(_tx, _ty) {
    var _u = bld_at(_tx, _ty);
    var _s = "structures " + string(bld_count());
    if (_u < 0) return _s + "  |  bld place <id> (bld list)";
    var _I = bld_instance(_u);
    var _iu = bld_interior_uid(_tx, _ty);
    return _s + "  |  #" + string(_u) + " " + _I.def_id + " " + bld__state_name(_I.state) + (_iu >= 0 ? " (interior)" : "")
        + (_I.C.roof_h != -1 ? "  roof alpha " + string_format(_I.roof_alpha, 1, 2) : "");
}

/// Walker move with tile collision (solid terrain / objects, water), axis by axis; a walker that starts stuck moves freely.
function dev_mapdemo__walk(_S, _dx, _dy) {
    var _M = _S.M;
    var _stuck = dev_mapdemo__blocked(_M, _S.pos_x, _S.pos_y);
    if (_dx != 0 && (_stuck || !dev_mapdemo__blocked(_M, _S.pos_x + _dx, _S.pos_y))) _S.pos_x += _dx;
    if (_dy != 0 && (_stuck || !dev_mapdemo__blocked(_M, _S.pos_x, _S.pos_y + _dy))) _S.pos_y += _dy;
}

/// Feet box 8x4 px above (px, py).
function dev_mapdemo__blocked(_M, _px, _py) {
    var _mask = MAP_F_SOLID | MAP_F_WATER;
    var _x0 = floor((_px - 4) / TILE), _x1 = floor((_px + 3) / TILE);
    var _y0 = floor((_py - 4) / TILE), _y1 = floor(_py / TILE);
    return ((map_get_flags(_M, _x0, _y0) | map_get_flags(_M, _x1, _y0) | map_get_flags(_M, _x0, _y1) | map_get_flags(_M, _x1, _y1)) & _mask) != 0;
}

/// Circle of terrain on a map; returns tiles changed.
function dev_mapdemo__paint(_M, _tid, _x, _y, _r) {
    if (_tid < 0) return 0;
    var _n = 0;
    for (var _yy = _y - _r; _yy <= _y + _r; _yy++) {
        for (var _xx = _x - _r; _xx <= _x + _r; _xx++) {
            if ((_xx - _x) * (_xx - _x) + (_yy - _y) * (_yy - _y) > _r * _r + _r) continue;
            if (map_set_terrain(_M, _xx, _yy, _tid)) _n += 1;
        }
    }
    return _n;
}

/// WORLD_UI: crosshair on the tile under the camera centre.
function dev_mapdemo__draw_world_ui() {
    var _S = global.__mdemo;
    if (_S == undefined) return;
    render_rect_outline(floor(_S.pos_x / TILE) * TILE, floor(_S.pos_y / TILE) * TILE, TILE, TILE, c_white, 0.8);
    if (_S.walk) {                                 // Step 09 walker stand-in (feet at pos)
        render_rect(_S.pos_x - 3, _S.pos_y - 12, 6, 12, c_black, 1);
        render_rect(_S.pos_x - 2, _S.pos_y - 11, 4, 10, make_colour_rgb(150, 120, 200), 1);
    }
}

/// GUI: readout band at the bottom.
function dev_mapdemo__draw_gui() {
    var _S = global.__mdemo;
    if (_S == undefined) return;
    var _font = draw_get_font();
    var _col = draw_get_colour();
    var _alpha = draw_get_alpha();
    var _ha = draw_get_halign();
    var _va = draw_get_valign();
    draw_set_font(-1);
    draw_set_halign(fa_left);
    draw_set_valign(fa_top);
    var _n = array_length(_S.lines);
    var _gh = _n * 16 + 8;
    var _y0 = render_gui_h() - _gh - 4;
    render_rect(4, _y0, min(render_gui_w() - 8, 1100), _gh, c_black, 0.6);
    draw_set_alpha(1);
    draw_set_colour(c_white);
    for (var _i = 0; _i < _n; _i++) draw_text(10, _y0 + 4 + _i * 16, _S.lines[_i]);
    draw_set_font(_font);
    draw_set_colour(_col);
    draw_set_alpha(_alpha);
    draw_set_halign(_ha);
    draw_set_valign(_va);
}

// =====================================================================================
// Bench (600 frames, camera on a fixed Lissajous path at sprint speed)
// =====================================================================================

function dev_mapdemo__bench_start(_S) {
    var _B = _S.bench;
    _B.active = true;
    _B.i = 0;
    _B.t = 0;
    _B.bakes = chunk_renderer().bakes_total;
    _S.msg = "bench running (" + string(MDEMO_BENCH_N) + " frames)";
    log_info("mapdemo", _S.msg);
}

function dev_mapdemo__bench_step(_S) {
    var _B = _S.bench;
    var _R = chunk_renderer();
    var _M = _S.M;
    if (_B.i > 0) {                                     // previous frame's numbers (its Draw has run)
        _B.frame_ms[_B.i - 1] = delta_time / 1000;
        _B.bake_ms[_B.i - 1] = (_R != undefined) ? _R.pump_us / 1000 : 0;
    }
    if (_B.i >= MDEMO_BENCH_N || _R == undefined) {
        _B.active = false;
        dev_mapdemo__bench_report(_S, _R);
        return;
    }
    _B.t += DT;
    var _ax = (_M.w * TILE - VIEW_W) / 2;
    var _ay = (_M.h * TILE - VIEW_H) / 2;
    _S.pos_x = _M.w * TILE / 2 + _ax * 0.9 * sin(_B.t * 0.35);
    _S.pos_y = _M.h * TILE / 2 + _ay * 0.9 * sin(_B.t * 0.5 + 1);
    _B.i += 1;
}

/// avg / p99 / worst of a sample array (sorted into the preallocated scratch).
function dev_mapdemo__stats(_a, _scratch, _n) {
    if (_n <= 0) return { avg: 0, p99: 0, worst: 0 };
    var _sum = 0;
    for (var _i = 0; _i < _n; _i++) { _scratch[_i] = _a[_i]; _sum += _a[_i]; }
    array_resize(_scratch, _n);
    array_sort(_scratch, true);
    var _r = { avg: _sum / _n, p99: _scratch[min(_n - 1, floor(_n * 0.99))], worst: _scratch[_n - 1] };
    array_resize(_scratch, MDEMO_BENCH_N);
    return _r;
}

function dev_mapdemo__bench_report(_S, _R) {
    var _B = _S.bench;
    var _n = max(0, _B.i - 1);
    var _f = dev_mapdemo__stats(_B.frame_ms, _B.sorted, _n);
    var _k = dev_mapdemo__stats(_B.bake_ms, _B.sorted, _n);
    var _bakes = (_R != undefined) ? _R.bakes_total - _B.bakes : 0;
    var _l1 = "map bench " + string(_n) + " frames: frame avg " + string_format(_f.avg, 1, 2) + " p99 " + string_format(_f.p99, 1, 2)
        + " worst " + string_format(_f.worst, 1, 2) + " ms";
    var _l2 = "  bake pump avg " + string_format(_k.avg, 1, 2) + " p99 " + string_format(_k.p99, 1, 2) + " worst " + string_format(_k.worst, 1, 2)
        + " ms | " + string(_bakes) + " bakes | max bake " + string_format((_R != undefined) ? _R.max_bake_ms : 0, 1, 2) + " ms";
    log_info("mapdemo", _l1);
    log_info("mapdemo", _l2);
    con_print(_l1);
    con_print(_l2);
    _S.msg = _l1;
}

// =====================================================================================
// Commands
// =====================================================================================

function dev_mapdemo__cmd_demo(_a) {
    if (!instance_exists(obj_game)) { con_error("map demo: obj_game missing"); return; }
    var _in = (obj_game.state == GameState.MAP_DEMO);
    var _on = (_a.on == undefined) ? !_in : _a.on;
    if (_on == _in) { con_print("map demo already " + (_in ? "on" : "off")); return; }
    with (obj_game) state_change(_on ? GameState.MAP_DEMO : GameState.MENU);
    con_ok("map demo " + (_on ? "on (WASD, Shift fast, keys 1-4)" : "off (state MENU)"));
}

function dev_mapdemo__cmd_info(_a) {
    var _M = map_active();
    if (_M == undefined) { con_warn("no active map (try: map demo)"); return; }
    var _R = chunk_renderer();
    con_print("map " + _M.name + ": " + string(_M.w) + "x" + string(_M.h) + " tiles, padded " + string(_M.pw) + "x" + string(_M.ph)
        + ", " + string(_M.cw) + "x" + string(_M.ch) + " chunks, resident " + string(_M.resident) + ", data " + string(map_bytes(_M)) + " bytes");
    con_print("registry: " + string(map_terrain_count()) + " terrains, " + string(map_prop_count()) + " props, art epoch " + string(map_defs_epoch())
        + ", season " + asset_get_variant("season") + (map_defs_ok() ? "" : " (DEGRADED: manifest missing, flat colours)"));
    if (_R != undefined) {
        con_print("renderer: " + string(array_length(_R.surf_list)) + "/" + string(_R.cap) + " surfaces, bakes " + string(_R.bakes_total)
            + " (" + string(_R.rebakes_total) + " re-bakes), last " + string_format(_R.last_bake_ms, 1, 2) + " ms, max " + string_format(_R.max_bake_ms, 1, 2)
            + " ms, avg " + string_format(_R.sum_bake_ms / max(1, _R.bakes_total), 1, 2) + " ms, lost " + string(_R.lost_total) + ", evicted " + string(_R.evictions));
        con_print("visible chunks " + string(_R.vcx0) + "," + string(_R.vcy0) + " .. " + string(_R.vcx1) + "," + string(_R.vcy1));
    }
    if (dev_mapdemo_active()) {
        var _S = global.__mdemo;
        var _tx = floor(_S.pos_x / TILE);
        var _ty = floor(_S.pos_y / TILE);
        con_print("crosshair " + string(_tx) + "," + string(_ty) + ": " + map_terrain_name(map_get_terrain(_M, _tx, _ty)) + ", object "
            + map_prop_name(map_get_object(_M, _tx, _ty)) + ", flags " + string(map_get_flags(_M, _tx, _ty)) + ", cost " + string(map_cost_in(_M, _tx, _ty)));
    }
}

function dev_mapdemo__cmd_set(_a) {
    var _M = map_active();
    if (_M == undefined) { con_error("map set: no active map (try: map demo)"); return; }
    var _t = map_terrain_id(_a.terrain);
    if (_t < 0) { con_error("map set: unknown terrain '" + _a.terrain + "'"); return; }
    var _t0 = get_timer();
    var _n = dev_mapdemo__paint(_M, _t, _a.x, _a.y, max(0, _a.radius));
    con_ok("map set " + _a.terrain + ": " + string(_n) + " tiles changed in " + string_format((get_timer() - _t0) / 1000, 1, 2) + " ms (journal "
        + string(map_journal_count()) + ")");
}

function dev_mapdemo__cmd_deltas(_a) {
    var _n = map_journal_count();
    con_print("delta journal: " + string(_n) + " cells");
    var _e = map_journal_entries(clamp(_a.n, 0, 200));
    var _ln = ["terrain", "object", "above", "variant"];
    for (var _i = 0; _i < array_length(_e); _i++) {
        var _r = _e[_i];
        var _v = (_r[0] == MapLayer.TERRAIN) ? map_terrain_name(_r[3]) : ((_r[0] == MapLayer.VARIANT) ? string(_r[3]) : map_prop_name(_r[3]));
        con_print("  " + _ln[clamp(_r[0], 0, 3)] + " " + string(_r[1]) + "," + string(_r[2]) + " = " + _v);
    }
}

function dev_mapdemo__cmd_season(_a) {
    // TODO(step-12): the clock drives the season; this command is the manual override.
    var _vs = asset_variants("season");
    if (_a.name == "") {
        con_print("season " + asset_get_variant("season") + " (variants: " + util_str_join(_vs, ", ") + ")");
        return;
    }
    if (array_get_index(_vs, _a.name) < 0) { con_error("map season: unknown '" + _a.name + "' (variants: " + util_str_join(_vs, ", ") + ")"); return; }
    if (asset_set_variant("season", _a.name)) con_ok("season " + _a.name + ": chunks re-bake progressively (visible first)");
    else con_print("season already " + _a.name);
}

function dev_mapdemo__cmd_bench(_a) {
    if (!instance_exists(obj_game)) { con_error("map bench: obj_game missing"); return; }
    if (obj_game.state != GameState.MAP_DEMO) with (obj_game) state_change(GameState.MAP_DEMO);
    if (!dev_mapdemo_active() || chunk_renderer() == undefined) { con_error("map bench: demo did not start"); return; }
    if (global.__mdemo.bench.active) { con_warn("map bench already running"); return; }
    dev_mapdemo__bench_start(global.__mdemo);
    con_ok("map bench: " + string(MDEMO_BENCH_N) + " frames (~10 s); close the console to watch; result prints here and in the log");
}

function dev_mapdemo__cmd_free(_a) {
    var _R = chunk_renderer();
    if (_R == undefined) { con_error("chunks free: no active map"); return; }
    var _n = chunk_free_all_surfaces(_R);
    con_ok("chunks free: " + string(_n) + " surfaces freed; flat colours show until the visible chunks re-bake");
}

function dev_mapdemo__cmd_debug(_a) {
    var _on = (_a.on == undefined) ? !chunk_debug_get() : _a.on;
    chunk_debug_set(_on);
    con_ok("chunks debug " + (_on ? "on (green baked, yellow stale, red no art, cyan baking)" : "off"));
}

/// `map stress`: allocation + fill of a 2048² map, 5×5 synchronous bakes with a temporary renderer, then frees it all.
function dev_mapdemo__cmd_stress(_a) {
    map_pool_trim();                              // Step 11: the chunk buffer pool would hide (or fake) a leak
    var _b0 = dev_count_alive(DevRes.BUFFER);
    var _s0 = dev_count_alive(DevRes.SURFACE);
    con_print("map stress: before: buffers " + string(_b0) + ", surfaces " + string(_s0));
    // 4 noise template chunks
    var _t0 = get_timer();
    var _tpl = map_create(64, 64, "stress_tpl");
    dev_mapdemo_generate(_tpl, 7);
    var _tgen = (get_timer() - _t0) / 1000;
    // allocation (2048² = 4096 chunks × 8 KiB = 32 MiB)
    _t0 = get_timer();
    var _M = map_create(2048, 2048, "stress");
    var _talloc = (get_timer() - _t0) / 1000;
    var _peak_b = dev_count_alive(DevRes.BUFFER);
    // fill by chunk copies (buffer_copy of a template chunk; derived bytes come along)
    _t0 = get_timer();
    for (var _cy = 0; _cy < _M.ch; _cy++) {
        for (var _cx = 0; _cx < _M.cw; _cx++) {
            map_chunk_load(_M, _cx, _cy, _tpl.c_buf[((_cy & 1) << 1) | (_cx & 1)]);
        }
    }
    var _tfill = (get_timer() - _t0) / 1000;
    // 5×5 synchronous bakes around the centre
    var _R = chunk_renderer_create(_M, 25, 2, 3);
    var _sum = 0, _max = 0, _nb = 0;
    for (var _by = 30; _by < 35; _by++) {
        for (var _bx = 30; _bx < 35; _bx++) {
            var _ms = chunk_bake_now(_R, _bx, _by);
            if (_ms < 0) continue;
            _sum += _ms; _max = max(_max, _ms); _nb += 1;
        }
    }
    var _peak_s = dev_count_alive(DevRes.SURFACE);
    var _mb = map_bytes(_M);
    chunk_renderer_destroy(_R);
    map_destroy(_M);
    map_destroy(_tpl);
    map_pool_trim();
    con_print("  templates " + string_format(_tgen, 1, 1) + " ms | allocate 4096 chunks " + string_format(_talloc, 1, 1) + " ms | fill "
        + string_format(_tfill, 1, 1) + " ms | data " + string_format(_mb / 1048576, 1, 2) + " MiB");
    con_print("  bakes " + string(_nb) + ": avg " + string_format(_sum / max(1, _nb), 1, 2) + " ms, worst " + string_format(_max, 1, 2)
        + " ms (synchronous; in play they are sliced to chunk.bake_ms)");
    con_print("  peak: buffers " + string(_peak_b) + ", surfaces " + string(_peak_s));
    var _b1 = dev_count_alive(DevRes.BUFFER);
    var _s1 = dev_count_alive(DevRes.SURFACE);
    var _msg = "map stress: after: buffers " + string(_b1) + ", surfaces " + string(_s1);
    if (_b1 == _b0 && _s1 == _s0) con_ok(_msg + " (no leak)"); else con_error(_msg + " (LEAK: counts differ from before)");
}
