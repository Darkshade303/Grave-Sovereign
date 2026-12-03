// scr_dev_art_test (IDE folder Debug) — Step 05 test scene GameState.ART_TEST: generated test tiles, the bouncing
// orb animation at world scale, one grey shape tinted in 4 colours, a mirrored arrow, a deliberately missing key
// (magenta placeholder), a lazy-group sigil and an FPS / art readout. Console: `art test [on|off]`.
// Keys (gameplay context): 1 next season (tile variant), 2 request / release the lazy group test_lazy,
// 3 orb speed 1x / 2x / 0.5x, 4 reload art.
// The scene's tint colours and layout are test-only data (not game content).

#macro ATEST_OWNER "art_test"

/// @function dev_arttest_start()
/// @description Builds the scene: resolves every key once to a handle, creates the players, registers passes.
function dev_arttest_start() {
    var _tiles = ["tile/test_grass/base", "tile/test_dirt/base", "tile/test_stone/base", "tile/test_sand/base",
                  "tile/test_water/base", "tile/test_snow/base", "tile/test_lava/base", "tile/test_wood/base"];
    var _th = array_create(array_length(_tiles), -1);
    for (var _i = 0; _i < array_length(_tiles); _i++) _th[_i] = asset_frame(_tiles[_i]);
    global.__atest = {
        tile_names: ["grass", "dirt", "stone", "sand", "water", "snow", "lava", "wood"],
        tiles: _th,
        floor_tile: _th[0],
        cloak: asset_frame("humanoid/test_cloak/idle_down_0"),
        arrow_r: asset_frame("fx/test_arrow/right"),
        arrow_l: asset_frame("fx/test_arrow/left"),
        missing: asset_frame("test/does_not_exist/base"),       // deliberate: magenta placeholder, one log line
        orb: new AnimPlayer(),
        sigil: new AnimPlayer(),
        tints: [asset_tint_colour("#c65a43"), asset_tint_colour("#538cb3"), asset_tint_colour("#7ba845"), asset_tint_colour("#dcb744")],
        rates: [1, 2, 0.5], rate_i: 0, reload_n: 0,
        lazy_held: false,
        land_count: 0,
        drawer: rq_drawer_register("art_test", dev_arttest__draw_entity),
        lines: [], line_timer: 0,
        reload_msg: "4 = reload art (re-reads every art file; looks the same unless the files changed)"
    };
    var _T = global.__atest;
    _T.orb.play(asset_anim("fx/test_orb/bounce"));
    _T.orb.on_event = method(_T, function(_name, _frame) { if (_name == "land") land_count += 1; });
    _T.sigil.play(asset_anim("fx/test_sigil/spin"));
    render_register(RenderPass.GROUND, ATEST_OWNER, dev_arttest__draw_ground);
    render_register(RenderPass.ENTITIES, ATEST_OWNER, dev_arttest__submit);
    render_register(RenderPass.GUI, ATEST_OWNER, dev_arttest__draw_gui);
    cam_set_bounds(0, 0, VIEW_W, VIEW_H);
    cam_snap(VIEW_W / 2, VIEW_H / 2);
    log_info("arttest", "art test scene started");
}

/// @function dev_arttest_stop()
function dev_arttest_stop() {
    if (!variable_global_exists("__atest") || global.__atest == undefined) return;
    if (global.__atest.lazy_held) asset_group_release("test_lazy");
    render_unregister_owner(ATEST_OWNER);
    cam_clear_bounds();
    global.__atest = undefined;
    log_info("arttest", "art test scene stopped");
}

/// @function dev_arttest_update()
/// @description One Step (obj_game Step, ART_TEST state).
function dev_arttest_update() {
    var _T = global.__atest;
    if (_T == undefined) return;
    if (input_pressed("hotbar_1")) {
        var _vs = asset_variants("season");
        if (array_length(_vs) > 0) {
            var _i = array_get_index(_vs, asset_get_variant("season"));
            asset_set_variant("season", _vs[(_i + 1) mod array_length(_vs)]);
        }
    }
    if (input_pressed("hotbar_2")) {
        if (_T.lazy_held) asset_group_release("test_lazy"); else asset_group_request("test_lazy");
        _T.lazy_held = !_T.lazy_held;
    }
    if (input_pressed("hotbar_3")) {
        _T.rate_i = (_T.rate_i + 1) mod array_length(_T.rates);
        _T.orb.rate = _T.rates[_T.rate_i];
    }
    if (input_pressed("hotbar_4")) {
        var _r = asset_reload();
        _T.reload_n += 1;
        _T.reload_msg = "reload art #" + string(_T.reload_n) + ": " + string(_r.sets) + " sets, " + string(_r.frames) + " frames, "
            + string(_r.pages_loaded) + "/" + string(_r.pages) + " pages, " + string(_r.failed_pages) + " failed, "
            + string_format(_r.ms, 1, 1) + " ms";
        _T.line_timer = 0;
    }
    _T.orb.update();
    _T.sigil.update();

    _T.line_timer -= 1;
    if (_T.line_timer <= 0) {
        _T.line_timer = 15;
        var _st = dev_frame_stats();
        _T.lines = [
            "ART_TEST  |  FPS " + string(fps) + " (real " + string(floor(fps_real)) + ", 1% low " + string_format(_st.low1_fps, 1, 0) + ")",
            "orb: frame " + string(_T.orb.index) + "/" + string(asset_anim_length(_T.orb.anim)) + " @ " + string(asset_anim_fps(_T.orb.anim))
                + " fps x" + string(_T.orb.rate) + "  lands " + string(_T.land_count) + "  |  season " + asset_get_variant("season"),
            "test_lazy: " + (asset_group_ready("test_lazy") ? (_T.lazy_held ? "ready (held)" : "ready, released: unloads after art.unload_after_min unused (try: art unload_after 0.1)") : (_T.lazy_held ? "loading" : "not loaded"))
                + ", refs " + string(asset_group_refs("test_lazy"))
                + "  |  pending draws " + string(asset_pending()) + "/s  |  sprites " + string(dev_count_alive(DevRes.SPRITE)),
            _T.reload_msg,
            "1 season   2 request/release test_lazy   3 orb speed   4 reload art   (console: art list, art groups)"
        ];
    }
}

/// GROUND: the 8 tiles as 3x3 swatches (seams show if a tile does not tile) + a grass floor strip.
function dev_arttest__draw_ground() {
    var _T = global.__atest;
    if (_T == undefined) return;
    var _n = array_length(_T.tiles);
    for (var _i = 0; _i < _n; _i++) {
        var _h = _T.tiles[_i];
        var _x0 = 16 + _i * 56;
        for (var _ty = 0; _ty < 3; _ty++) {
            for (var _tx = 0; _tx < 3; _tx++) asset_draw(_h, _x0 + _tx * TILE, 40 + _ty * TILE);
        }
    }
    for (var _fy = 0; _fy < 7; _fy++) {
        for (var _fx = 0; _fx < 30; _fx++) asset_draw(_T.floor_tile, _fx * TILE, 150 + _fy * TILE);
    }
}

/// ENTITIES: y-sorted submits (data = which item).
function dev_arttest__submit() {
    var _T = global.__atest;
    if (_T == undefined) return;
    var _q = render_rq();
    rq_submit(_q, 214, 1, _T.drawer, 0);                         // orb
    for (var _i = 0; _i < 5; _i++) rq_submit(_q, 214, 10 + _i, _T.drawer, 1 + _i);   // grey + 4 tints
    rq_submit(_q, 190, 20, _T.drawer, 6);                        // arrow right
    rq_submit(_q, 214, 21, _T.drawer, 7);                        // arrow left (mirror)
    rq_submit(_q, 214, 22, _T.drawer, 8);                        // missing key
    rq_submit(_q, 214, 23, _T.drawer, 9);                        // lazy sigil
}

/// Drawer for the y-sort queue.
function dev_arttest__draw_entity(_d) {
    var _T = global.__atest;
    switch (_d) {
        case 0: _T.orb.draw(56, 214); break;
        case 1: asset_draw(_T.cloak, 120, 214); break;
        case 2: case 3: case 4: case 5:
            asset_draw(_T.cloak, 120 + (_d - 1) * 24, 214, false, _T.tints[_d - 2]);
            break;
        case 6: asset_draw(_T.arrow_r, 270, 190); break;
        case 7: asset_draw(_T.arrow_l, 270, 214); break;
        case 8: asset_draw(_T.missing, 320, 214); break;
        case 9: if (_T.lazy_held) _T.sigil.draw(410, 196); break;   // drawing = use: a released group must not be drawn
    }
}

/// GUI: readouts + labels anchored to world positions.
function dev_arttest__draw_gui() {
    var _T = global.__atest;
    if (_T == undefined) return;
    var _font = draw_get_font();
    var _col = draw_get_colour();
    var _alpha = draw_get_alpha();
    var _ha = draw_get_halign();
    var _va = draw_get_valign();
    draw_set_font(-1);
    draw_set_halign(fa_left);
    draw_set_valign(fa_top);
    var _n = array_length(_T.lines);
    var _ry = render_world_to_gui_y(100);                    // black band under the tile labels (F3 overlay = top-left)
    render_rect(4, _ry, min(render_gui_w() - 8, 1000), _n * 16 + 8, c_black, 0.6);
    draw_set_alpha(1);
    draw_set_colour(c_white);
    for (var _i = 0; _i < _n; _i++) draw_text(10, _ry + 4 + _i * 16, _T.lines[_i]);
    draw_set_colour(make_colour_rgb(230, 223, 203));
    for (var _t = 0; _t < array_length(_T.tile_names); _t++) {
        draw_text(render_world_to_gui_x(16 + _t * 56), render_world_to_gui_y(90), _T.tile_names[_t]);
    }
    draw_text(render_world_to_gui_x(40), render_world_to_gui_y(222), "orb 10 fps");
    draw_text(render_world_to_gui_x(110), render_world_to_gui_y(222), "grey + 4 tints (one shape)");
    draw_text(render_world_to_gui_x(256), render_world_to_gui_y(222), "R / L mirror");
    draw_text(render_world_to_gui_x(306), render_world_to_gui_y(222), "missing");
    draw_text(render_world_to_gui_x(384), render_world_to_gui_y(222), "lazy (key 2)");
    draw_set_font(_font);
    draw_set_colour(_col);
    draw_set_alpha(_alpha);
    draw_set_halign(_ha);
    draw_set_valign(_va);
}
