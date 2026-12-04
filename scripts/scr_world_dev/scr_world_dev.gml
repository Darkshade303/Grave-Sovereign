// scr_world_dev (IDE folder Debug) — Step 11 world runtime, dev side: the WORLD_DEMO scene (free camera over the real
// world: WASD, Shift x2; 5 walk mode with tile collision; E interact; 3 chunks debug; 6 world debug overlay), the
// LOADING progress readout and the world-failure banner (GUI), and the world console commands:
// tp, tpregion, region, zone, map [id] [entrance], world info, world demo, world debug, portal list.
// The scene drives world_set_focus (the player does from Step 16). Docs: docs/systems/world_runtime.md.

#macro WDEV_OWNER       "world_dev"
#macro WDEV_SPEED       240        // free camera px/s
#macro WDEV_FAST        2          // Shift multiplier: 480 px/s crosses the 32,768 px world in ~68 s (Step 11 test 13)
#macro WDEV_WALK_SPEED  80         // walker px/s (Shift ×2), same stand-in as the Step 09 map demo walker

/// @function world_dev_init()
/// @description Called by world_init: scene state, GUI / world-UI passes, console commands.
function world_dev_init() {
    global.__wdev = {
        on: false, walk: false, debug: false, lines: [], line_timer: 0, msg: "",
        err_lines: [], load_line: ""
    };
    render_register(RenderPass.WORLD_UI, WDEV_OWNER, world_dev__draw_world_ui);
    render_register(RenderPass.GUI, WDEV_OWNER, world_dev__draw_gui, 800);
    con_register("tp", "teleport the world focus to tile x y of the current map (tp 378 1618)", world_dev__cmd_tp,
        [{ name: "x", type: "int" }, { name: "y", type: "int" }]);
    con_register("tpregion", "teleport to a region's centroid (tpregion thornwood); no id = list", world_dev__cmd_tpregion,
        [{ name: "id", type: "string", optional: true, def: "" }]);
    con_register("region", "region under the focus: id, name, levels, tracker state", world_dev__cmd_region);
    con_register("zone", "zone under the focus: kind, id, levels (settlement > spawn > resource)", world_dev__cmd_zone);
    con_register("map", "no id: current map (id, kind, indoor); map <id> [entrance]: travel there", world_dev__cmd_map,
        [{ name: "id", type: "string", optional: true, def: "" }, { name: "entrance", type: "string", optional: true, def: "" }]);
    con_register("world info", "world file, load times, streaming / pool / fog / tracking stats", world_dev__cmd_info);
    con_register("world demo", "enter or leave the WORLD_DEMO scene (world demo on|off)", world_dev__cmd_demo,
        [{ name: "on", type: "bool", optional: true }]);
    con_register("world debug", "overlay: resident chunks, portals, zones (world debug on|off)", world_dev__cmd_debug,
        [{ name: "on", type: "bool", optional: true }]);
    con_register("portal list", "portals of the current map (rect, target, source)", world_dev__cmd_portals);
    dev_overlay_add_section("world", world_dev__overlay_lines);
}

/// @function world_dev_shutdown()
function world_dev_shutdown() {
    if (!variable_global_exists("__wdev") || global.__wdev == undefined) return;
    render_unregister_owner(WDEV_OWNER);
    global.__wdev = undefined;
}

// =====================================================================================
// Scene (obj_game state WORLD_DEMO)
// =====================================================================================

/// @function world_dev_start()
/// @description WORLD_DEMO entered: the world resumes where it was suspended (no-op when it never was).
function world_dev_start() {
    var _D = global.__wdev;
    _D.on = true;
    _D.line_timer = 0;
    if (!world_loaded()) { _D.msg = "world not loaded: " + world_error(); return; }
    world_resume();
    world_maps__place_camera();
    _D.msg = "WORLD_DEMO: " + world_maps_current_id();
}

/// @function world_dev_stop(next_state)
/// @description WORLD_DEMO left: the world is suspended unless the next state is LOADING (teleport warm-up, save
///              load: both come straight back).
function world_dev_stop(_next) {
    var _D = global.__wdev;
    _D.on = false;
    bld_set_tracked(0, 0, false);
    if (world_loaded() && _next != GameState.LOADING) world_suspend();
}

/// @function world_dev_update()
/// @description One Step in WORLD_DEMO (before world_update and the camera).
function world_dev_update() {
    var _D = global.__wdev;
    if (!world_maps_active()) return;
    var _M = world_maps_map();
    var _fx = world_focus_x(), _fy = world_focus_y();
    var _mx = input_x("move"), _my = input_y("move");
    if (_D.walk) {
        var _ws = WDEV_WALK_SPEED * (input_held("sprint") ? 2 : 1) * DT;
        var _stuck = dev_mapdemo__blocked(_M, _fx, _fy);
        if (_mx != 0 && (_stuck || !dev_mapdemo__blocked(_M, _fx + _mx * _ws, _fy))) _fx += _mx * _ws;
        if (_my != 0 && (_stuck || !dev_mapdemo__blocked(_M, _fx, _fy + _my * _ws))) _fy += _my * _ws;
    } else {
        var _sp = WDEV_SPEED * (input_held("sprint") ? WDEV_FAST : 1) * DT;
        _fx += _mx * _sp;
        _fy += _my * _sp;
    }
    var _facing = undefined;
    if (abs(_mx) > abs(_my)) _facing = (_mx < 0) ? "left" : "right";
    else if (_my != 0) _facing = (_my < 0) ? "up" : "down";
    world_set_focus(_fx, _fy, _facing);
    if (input_pressed("hotbar_5")) {
        _D.walk = !_D.walk;
        _D.msg = _D.walk ? "walk mode: 80 px/s, walls / water block, E opens doors, portals trigger on entry" : "fly mode";
    }
    if (input_pressed("interact")) _D.msg = bld_interact(world_focus_x(), world_focus_y());
    if (input_pressed("hotbar_3")) chunk_debug_set(!chunk_debug_get());
    if (input_pressed("hotbar_6")) _D.debug = !_D.debug;
    cam_set_target(world_focus_x(), world_focus_y());
    bld_set_tracked(world_focus_x(), world_focus_y(), true);
    _D.line_timer -= 1;
    if (_D.line_timer <= 0) {
        _D.line_timer = 15;
        world_dev__build_lines(_D);
    }
}

/// Readout lines (4 Hz; strings built here, never in Draw).
function world_dev__build_lines(_D) {
    var _M = world_maps_map();
    if (_M == undefined) { _D.lines = [_D.msg]; return; }
    var _tx = world_tile_of(world_focus_x()), _ty = world_tile_of(world_focus_y());
    var _ow = (world_maps_current_id() == WMAPS_OVERWORLD);
    var _row = world_maps_current_row();
    var _st = dev_frame_stats();
    var _S = global.__wstream;
    var _P = map_pool_stats();
    var _o = map_get_object(_M, _tx, _ty);
    var _f = map_get_flags(_M, _tx, _ty);
    var _loc;
    if (_ow) {
        var _R = world_region(max(0, world_track_region()));
        var _Z = world_zone(world_track_zone());
        _loc = "region " + ((_R.id == "") ? "-" : _R.id) + " (" + T(_R.name_key) + ", lv " + string(_R.lmin) + "-" + string(_R.lmax) + ")"
            + "  |  zone " + ((_Z == undefined) ? "-" : (world_zone_kind_name(_Z.kind) + " " + _Z.id + " lv " + string(_Z.lmin) + "-" + string(_Z.lmax)));
    } else {
        _loc = "small map: kind " + string(data_get(_row, "kind", "?")) + ", " + (world_maps_is_indoor() ? "indoor" : "outdoor");
    }
    _D.lines = [
        "WORLD_DEMO  |  FPS " + string(fps) + " (real " + string(floor(fps_real)) + ", 1% low " + string_format(_st.low1_fps, 1, 0) + ")  |  map "
            + world_maps_current_id() + (world_maps_is_indoor() ? " (indoor)" : "") + "  |  journal " + string(map_journal_count())
            + "  |  structures " + string(bld_count()),
        "tile " + string(_tx) + "," + string(_ty) + "  chunk " + string(world_chunk_of(_tx)) + "," + string(world_chunk_of(_ty))
            + " (local " + string(world_local_of(_tx)) + "," + string(world_local_of(_ty)) + ")  |  " + map_terrain_name(map_get_terrain(_M, _tx, _ty))
            + (_o != 0 ? "  object " + map_prop_name(_o) : "") + ((_f & MAP_F_SOLID) != 0 ? " SOLID" : "") + ((_f & MAP_F_WATER) != 0 ? " water" : ""),
        _loc,
        _ow ? ("stream: resident " + string(world_stream_resident()) + " (map " + string(_M.resident) + ")  loads " + string(_S.loads_total)
            + " unloads " + string(_S.unloads_total) + " deltas " + string(_S.deltas_total) + "  |  " + string_format(_S.us_avg / 1000, 1, 3)
            + " ms avg, " + string_format(_S.us_max / 1000, 1, 3) + " max  |  pool free " + string(_P.free) + " peak " + string(_P.peak)
            + " miss " + string(_P.misses) + "  |  fog " + string(world_fog_count()) + "/4096  |  track " + string_format(_S.trk.us_max / 1000, 1, 3) + " ms")
            : ("small map " + string(_M.w) + "x" + string(_M.h) + "  |  portals " + string(array_length(world_maps_portals()))
            + "  |  last switch " + string_format(global.__wmaps.last_switch_ms, 1, 1) + " ms"),
        _D.msg,
        (_D.walk ? "WASD walk" : "WASD fly") + " (Shift x2)   5 walk/fly   E door   3 chunks debug   6 world debug"
            + "   (console: map, tp, tpregion, region, zone, portal list, world info)"
    ];
}

/// F3 overlay section (4 Hz rebuild): map, resident chunks, pool, stream / track cost, fog.
function world_dev__overlay_lines(_L, _Cc) {
    if (!variable_global_exists("__world") || global.__world == undefined) return;
    if (!world_loaded()) {
        array_push(_L, "world: " + (world_job_active() ? "loading " + string(floor(world_job_progress() * 100)) + "%" : "not loaded " + world_error()));
        array_push(_Cc, (world_error() != "") ? c_red : c_white);
        return;
    }
    var _S = global.__wstream;
    var _P = map_pool_stats();
    array_push(_L, "world: " + world_maps_current_id() + (world_maps_is_indoor() ? " (indoor)" : "") + (world_maps_active() ? "" : " suspended")
        + " | resident " + string(world_stream_resident()) + "/81 | pool free " + string(_P.free) + " miss " + string(_P.misses)
        + " | fog " + string(world_fog_count()));
    array_push(_Cc, (world_stream_resident() > 81) ? c_red : c_white);
    array_push(_L, "world: stream " + string_format(_S.us_avg / 1000, 1, 3) + " ms avg " + string_format(_S.us_max / 1000, 1, 3)
        + " max | loads " + string(_S.loads_frame) + "/f total " + string(_S.loads_total) + " | track " + string_format(_S.trk.us_max / 1000, 1, 3) + " ms");
    array_push(_Cc, (_S.us_max > world_cfg().load_ms * 1000 * 2) ? c_yellow : c_white);
}

// =====================================================================================
// Drawing
// =====================================================================================

/// WORLD_UI: crosshair / walker in WORLD_DEMO; debug overlay (resident chunks, portals, zones in view).
function world_dev__draw_world_ui() {
    var _D = global.__wdev;
    if (_D == undefined || !_D.on || !world_loaded() || !world_maps_active()) return;
    var _fx = world_focus_x(), _fy = world_focus_y();
    if (_D.walk) {
        render_rect(_fx - 3, _fy - 12, 6, 12, c_black, 1);
        render_rect(_fx - 2, _fy - 11, 4, 10, make_colour_rgb(150, 120, 200), 1);
    } else {
        render_rect_outline(world_tile_of(_fx) * TILE, world_tile_of(_fy) * TILE, TILE, TILE, c_white, 0.8);
    }
    if (!_D.debug) return;
    var _vx0 = cam_view_x(), _vy0 = cam_view_y();
    var _vx1 = _vx0 + VIEW_W, _vy1 = _vy0 + VIEW_H;
    var _cs = CHUNK_TILES * TILE;
    // resident chunks (overworld streamer)
    if (world_maps_current_id() == WMAPS_OVERWORLD) {
        var _S = global.__wstream;
        var _M = _S.M;
        if (_M != undefined) {
            for (var _i = 0; _i < array_length(_S.res); _i++) {
                var _ci = _S.res[_i];
                var _px = (_ci mod _M.cw) * _cs, _py = (_ci div _M.cw) * _cs;
                if (_px > _vx1 || _py > _vy1 || _px + _cs < _vx0 || _py + _cs < _vy0) continue;
                render_rect_outline(_px, _py, _cs, _cs, c_lime, 0.5);
            }
        }
        // zones in view (bounding box cull)
        var _col = draw_get_colour();
        var _al = draw_get_alpha();
        var _Zs = global.__world.zones;
        for (var _z = 0; _z < array_length(_Zs); _z++) {
            var _Z = _Zs[_z];
            if ((_Z.bx1 + 1) * TILE < _vx0 || (_Z.by1 + 1) * TILE < _vy0 || _Z.bx0 * TILE > _vx1 || _Z.by0 * TILE > _vy1) continue;
            var _c = (_Z.kind == WORLD_ZK_SETTLEMENT) ? c_yellow : ((_Z.kind == WORLD_ZK_SPAWN) ? c_red : c_aqua);
            if (_Z.shape == 0) {
                render_rect_outline(_Z.x * TILE, _Z.y * TILE, _Z.w * TILE, _Z.h * TILE, _c, 0.7);
            } else {
                draw_set_colour(_c);
                draw_set_alpha(0.7);
                draw_circle(world_tile_center_px(_Z.x), world_tile_center_px(_Z.y), _Z.r * TILE, true);
            }
        }
        draw_set_colour(_col);
        draw_set_alpha(_al);
    }
    // portals (all maps)
    var _P = world_maps_portals();
    for (var _p = 0; _p < array_length(_P); _p++) {
        var _q = _P[_p];
        render_rect(_q.x * TILE, _q.y * TILE, _q.w * TILE, _q.h * TILE, c_fuchsia, 0.35);
        render_rect_outline(_q.x * TILE, _q.y * TILE, _q.w * TILE, _q.h * TILE, c_fuchsia, 1);
    }
}

/// GUI: LOADING progress (world job), the world-failure banner, the WORLD_DEMO readout.
function world_dev__draw_gui() {
    var _D = global.__wdev;
    if (_D == undefined || !instance_exists(obj_game)) return;
    var _state = obj_game.state;
    var _job = world_job_active() && _state == GameState.LOADING;
    var _err = (!world_loaded()) ? world_error() : "";
    var _show_lines = _D.on && _state == GameState.WORLD_DEMO && array_length(_D.lines) > 0;
    if (!_job && _err == "" && !_show_lines) return;
    var _font = draw_get_font();
    var _col = draw_get_colour();
    var _alpha = draw_get_alpha();
    var _ha = draw_get_halign();
    var _va = draw_get_valign();
    draw_set_font(-1);
    draw_set_halign(fa_left);
    draw_set_valign(fa_top);
    var _gw = render_gui_w(), _gh = render_gui_h();
    if (_job) {                                          // progress bar centred low on screen
        var _bw = min(_gw - 40, 480);
        var _bx = (_gw - _bw) div 2, _by = _gh - 80;
        render_rect(_bx - 4, _by - 24, _bw + 8, 48, c_black, 0.7);
        render_rect(_bx, _by, _bw, 12, c_dkgray, 1);
        render_rect(_bx, _by, floor(_bw * clamp(world_job_progress(), 0, 1)), 12, make_colour_rgb(150, 120, 200), 1);
        draw_set_alpha(1);
        draw_set_colour(c_white);
        draw_text(_bx, _by - 20, world_job_label() + "  " + string(floor(world_job_progress() * 100)) + "%");
    }
    if (_err != "") {                                    // banner at the top (MAP_DEMO fallback and any other state)
        render_rect(0, 0, _gw, 40, make_colour_rgb(120, 0, 0), 0.85);
        draw_set_alpha(1);
        draw_set_colour(c_white);
        draw_text(8, 4, "WORLD LOAD FAILED - running the map demo instead. See logs/nm.log.");
        draw_text(8, 20, string_copy(_err, 1, 140));
    }
    if (_show_lines) {
        var _n = array_length(_D.lines);
        var _h = _n * 16 + 8;
        var _y0 = _gh - _h - 4;
        render_rect(4, _y0, min(_gw - 8, 1200), _h, c_black, 0.6);
        draw_set_alpha(1);
        draw_set_colour(c_white);
        for (var _i = 0; _i < _n; _i++) draw_text(10, _y0 + 4 + _i * 16, _D.lines[_i]);
    }
    draw_set_font(_font);
    draw_set_colour(_col);
    draw_set_alpha(_alpha);
    draw_set_halign(_ha);
    draw_set_valign(_va);
}

// =====================================================================================
// Commands
// =====================================================================================

/// "" when the world can take a command, else prints why and returns false.
function world_dev__need_world(_cmd) {
    if (!world_loaded()) { con_error(_cmd + ": the world is not loaded" + (world_error() != "" ? " (" + world_error() + ")" : "")); return false; }
    if (!world_maps_active()) { con_error(_cmd + ": the world is suspended (test scene) - use: world demo"); return false; }
    return true;
}

function world_dev__cmd_tp(_a) {
    if (!world_dev__need_world("tp")) return;
    var _why = world_teleport(_a.x, _a.y);
    if (_why != "") { con_error("tp: " + _why); return; }
    con_ok("tp " + world_maps_current_id() + " " + string(world_tile_of(world_focus_x())) + "," + string(world_tile_of(world_focus_y()))
        + (world_job_active() ? " (warming up chunks: LOADING)" : ""));
}

function world_dev__cmd_tpregion(_a) {
    if (!world_dev__need_world("tpregion")) return;
    if (_a.id == "") {
        var _ids = [];
        for (var _i = 1; _i <= world_region_count(); _i++) array_push(_ids, world_region(_i).id);
        con_print("regions: " + util_str_join(_ids, ", "));
        return;
    }
    var _R = world_region_by_id(_a.id);
    if (_R.index == 0) { con_error("tpregion: unknown region '" + _a.id + "' (tpregion = list)"); return; }
    if (world_maps_current_id() != WMAPS_OVERWORLD) { con_error("tpregion: only on the overworld (map overworld first)"); return; }
    var _c = data_get(_R.row, "centroid", [1024, 1024]);
    var _why = world_teleport(_c[0], _c[1]);
    if (_why != "") { con_error("tpregion: " + _why); return; }
    con_ok("tpregion " + _R.id + " -> " + string(_c[0]) + "," + string(_c[1]) + " (" + T(_R.name_key) + ")");
}

function world_dev__cmd_region(_a) {
    if (!world_dev__need_world("region")) return;
    if (world_maps_current_id() != WMAPS_OVERWORLD) { con_print("region: on small map " + world_maps_current_id() + " (no regions)"); return; }
    var _tx = world_tile_of(world_focus_x()), _ty = world_tile_of(world_focus_y());
    var _raw = world_region(world_region_at(_tx, _ty));
    var _trk = world_region(max(0, world_track_region()));
    con_print("tile " + string(_tx) + "," + string(_ty) + ": grid region " + ((_raw.id == "") ? "-" : _raw.id) + " (" + T(_raw.name_key)
        + ", levels " + string(_raw.lmin) + "-" + string(_raw.lmax) + ")");
    con_print("tracker: " + ((_trk.id == "") ? "-" : _trk.id) + " (hysteresis " + string(world_cfg().hyst) + " tiles, " + string(world_cfg().track_hz) + " Hz)"
        + ((_trk.index != _raw.index) ? "  <- held by hysteresis" : ""));
}

function world_dev__cmd_zone(_a) {
    if (!world_dev__need_world("zone")) return;
    if (world_maps_current_id() != WMAPS_OVERWORLD) { con_print("zone: on small map " + world_maps_current_id() + " (no zones)"); return; }
    var _tx = world_tile_of(world_focus_x()), _ty = world_tile_of(world_focus_y());
    var _Z = world_zone(world_zone_at(_tx, _ty));
    if (_Z == undefined) { con_print("tile " + string(_tx) + "," + string(_ty) + ": no zone"); return; }
    con_print("tile " + string(_tx) + "," + string(_ty) + ": " + world_zone_kind_name(_Z.kind) + " " + _Z.id + " (" + T(_Z.name_key) + ", levels "
        + string(_Z.lmin) + "-" + string(_Z.lmax) + ", " + ((_Z.shape == 0) ? "rect " + string(_Z.w) + "x" + string(_Z.h) : "circle r " + string(_Z.r)) + ")");
}

function world_dev__cmd_map(_a) {
    if (_a.id == "") {
        if (!world_loaded()) { con_print("map: the world is not loaded" + (world_error() != "" ? " (" + world_error() + ")" : "")); return; }
        var _row = world_maps_current_row();
        var _M = world_maps_map();
        con_print("map " + world_maps_current_id() + ": kind " + string(data_get(_row, "kind", "?")) + ", indoor "
            + (world_maps_is_indoor() ? "true" : "false") + (_M != undefined ? ", " + string(_M.w) + "x" + string(_M.h) + " tiles" : "")
            + (world_maps_active() ? "" : " (suspended)"));
        con_print("maps: " + util_str_join(data_ids("maps"), ", ") + "  (map <id> [entrance])");
        return;
    }
    if (!world_dev__need_world("map")) return;
    var _why = map_enter(_a.id, _a.entrance);
    if (_why != "") { con_error("map " + _a.id + ": " + _why); return; }
    con_ok("map_enter " + _a.id + (_a.entrance != "" ? " @ " + _a.entrance : "") + " (fade " + string(world_cfg().fade_s) + " s)");
}

function world_dev__cmd_info(_a) {
    var _W = global.__world;
    if (!_W.loaded) { con_print("world: not loaded" + (_W.error != "" ? " - " + _W.error : (world_job_active() ? " (loading)" : ""))); return; }
    var _H = _W.F.H;
    con_print("world " + WORLD_BIN_REL + ": " + string(_H.w) + "x" + string(_H.h) + " tiles, " + string(_H.cw) + "x" + string(_H.ch) + " chunks, "
        + string(_W.F.size) + " bytes resident (compressed), seed " + string(_H.seed) + ", gen " + string(_H.gen) + ", terrain_id " + _W.terrain_id);
    con_print("load: total " + string_format(_W.total_ms, 1, 0) + " ms (open " + string_format(_W.open_ms, 1, 0) + ", region scan "
        + string_format(_W.scan_ms, 1, 0) + ", warm-up " + string_format(_W.warm_ms, 1, 0) + "; budget " + string(_W.cfg.budget_s * 1000) + " ms)");
    con_print("registries: " + string(world_region_count()) + " regions, " + string(array_length(_W.zones)) + " zones, "
        + string(array_length(_W.gen)) + " generated structures, " + string(array_length(_W.portals)) + " portals, ids "
        + (_W.t_ident ? "identity" : "remapped") + " / " + (_W.o_ident ? "identity" : "remapped"));
    var _S = global.__wstream;
    var _P = map_pool_stats();
    con_print("stream: radius " + string(_W.cfg.radius) + " (unload > " + string(_W.cfg.radius + 1) + "), resident " + string(world_stream_resident())
        + ", loads " + string(_S.loads_total) + ", unloads " + string(_S.unloads_total) + ", deltas applied " + string(_S.deltas_total)
        + ", failed " + string(_S.fails) + ", load last " + string_format(_S.last_load_us / 1000, 1, 3) + " max " + string_format(_S.max_load_us / 1000, 1, 3) + " ms");
    con_print("frame: stream " + string_format(_S.us_avg / 1000, 1, 3) + " ms avg / " + string_format(_S.us_max / 1000, 1, 3) + " max (budget "
        + string(_W.cfg.load_ms) + "), track " + string_format(_S.trk.us_max / 1000, 1, 3) + " ms max (budget 0.05), pool free " + string(_P.free)
        + " hits " + string(_P.hits) + " misses " + string(_P.misses) + " peak " + string(_P.peak));
    con_print("map " + world_maps_current_id() + (world_maps_active() ? "" : " (suspended)") + ", fog " + string(world_fog_count()) + "/4096 chunks, switches "
        + string(global.__wmaps.switches) + ", small-map states " + string(array_length(variable_struct_get_names(global.__wmaps.states))));
    // Step 13: tiles to type into `path x y` / `tp x y`
    var _ftx = world_tile_of(world_focus_x()), _fty = world_tile_of(world_focus_y());
    var _ctx = world_tile_of(cam_view_x() + VIEW_W * 0.5), _cty = world_tile_of(cam_view_y() + VIEW_H * 0.5);
    con_print("focus tile (" + string(_ftx) + ", " + string(_fty) + ") chunk (" + string(world_chunk_of(_ftx)) + ", " + string(world_chunk_of(_fty))
        + "), camera centre tile (" + string(_ctx) + ", " + string(_cty) + ")");
}

function world_dev__cmd_demo(_a) {
    if (!instance_exists(obj_game)) { con_error("world demo: obj_game missing"); return; }
    var _in = (obj_game.state == GameState.WORLD_DEMO);
    var _on = (_a.on == undefined) ? !_in : _a.on;
    if (_on == _in) { con_print("world demo already " + (_in ? "on" : "off")); return; }
    if (_on && !world_loaded()) { con_error("world demo: the world is not loaded" + (world_error() != "" ? " (" + world_error() + ")" : "")); return; }
    with (obj_game) state_change(_on ? GameState.WORLD_DEMO : GameState.MENU);
    con_ok("world demo " + (_on ? "on (WASD, Shift x2, 5 walk, 6 debug)" : "off (state MENU)"));
}

function world_dev__cmd_debug(_a) {
    var _D = global.__wdev;
    _D.debug = (_a.on == undefined) ? !_D.debug : _a.on;
    con_ok("world debug " + (_D.debug ? "on (green resident chunks, magenta portals, zones: yellow settlement / red spawn / cyan resource)" : "off"));
}

function world_dev__cmd_portals(_a) {
    if (!world_dev__need_world("portal list")) return;
    var _P = world_maps_portals();
    con_print("portals of " + world_maps_current_id() + ": " + string(array_length(_P)));
    for (var _i = 0; _i < array_length(_P); _i++) {
        var _q = _P[_i];
        con_print("  " + _q.id + " (" + _q.kind + ", " + _q.src + ") rect " + string(_q.x) + "," + string(_q.y) + " " + string(_q.w) + "x" + string(_q.h)
            + " -> " + _q.target_map + (_q.target_entrance != "" ? " @ " + _q.target_entrance : "") + (_q.auto ? "" : " (manual)"));
    }
}
