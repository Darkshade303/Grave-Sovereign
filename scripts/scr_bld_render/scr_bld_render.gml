// scr_bld_render (IDE folder World) — Step 09 structure drawing, debug view and console commands.
// Passes: GROUND order 10 door leaves (over the baked doorway sill) and wall signs (Step 56 follow-up), ABOVE order 10
// roofs (alpha = roof fade),
// WORLD_UI debug (footprints by state, interior cells, doors, anchors, lights, tracked point), GUI debug line.
// Walls, floors and furniture are map tiles (baked into the chunk surfaces): nothing to draw here for them.
// Known limit: walls are baked into the ground, so actors always draw over walls (y-sorted walls: not planned yet, see PROJECT_STATE debt).
// Owner: Step 09. Docs: docs/systems/structures.md.

#macro BLD_DEBUG_GUI_Y 40

/// @function bld_register_render()
/// @description Called by bld_init.
function bld_register_render() {
    render_register(RenderPass.GROUND, BLD_OWNER, bld__draw_doors, 10);
    render_register(RenderPass.ABOVE, BLD_OWNER, bld__draw_roofs, 10);
    render_register(RenderPass.WORLD_UI, BLD_OWNER, bld__draw_debug, 10);
    render_register(RenderPass.WORLD_UI, BLD_OWNER, bld__draw_flash, 11);
    render_register(RenderPass.GUI, BLD_OWNER, bld__draw_debug_gui, 10);
}

/// GROUND: door leaves of intact visible structures (frame 0 closed, 1 half, 2 open, 3 locked), then their wall signs
/// (shop signs, guild banners: origin bottom-left at the wall tile's bottom; the roof eave covers their empty top rows).
function bld__draw_doors() {
    var _G = global.__bld;
    if (_G == undefined || _G.R == undefined) return;
    var _t0 = get_timer();
    for (var _i = 0; _i < _G.vis_n; _i++) {
        var _I = _G.vis[_i];
        if (_I.state != BLD_INTACT) continue;
        var _C = _I.C;
        var _nd = array_length(_C.doors);
        for (var _d = 0; _d < _nd; _d++) {
            var _D = _C.doors[_d];
            asset_draw(_D.hf[bld__door_frame(_I.doors[_d])], (_I.x + _D.x) * TILE, (_I.y + _D.y + 1) * TILE);
        }
        var _ns = array_length(_C.signs);
        for (var _s = 0; _s < _ns; _s++) {
            var _Sg = _C.signs[_s];
            asset_draw(_Sg.f, (_I.x + _Sg.x) * TILE, (_I.y + _Sg.y + 1) * TILE);
        }
    }
    _G.us_draw = get_timer() - _t0;
}

/// ABOVE: roofs (origin = bottom-left of the footprint), faded while the tracked actor is inside.
function bld__draw_roofs() {
    var _G = global.__bld;
    if (_G == undefined || _G.R == undefined) return;
    var _t0 = get_timer();
    for (var _i = 0; _i < _G.vis_n; _i++) {
        var _I = _G.vis[_i];
        if (_I.state != BLD_INTACT || _I.C.roof_h == -1) continue;
        if (_I.roof_alpha <= 0) continue;
        asset_draw(_I.C.roof_h, _I.x * TILE, (_I.y + _I.h) * TILE, false, c_white, _I.roof_alpha);
    }
    _G.us_draw += get_timer() - _t0;
    _G.us_draw_max = max(_G.us_draw_max * 0.995, _G.us_draw);
}

/// WORLD_UI (bld debug on): footprint outline (white intact, orange ruin, red burnt), interior cells, doors
/// (green open, yellow closed, red locked), anchors (cyan), lights (light colour), tracked point (magenta cross).
function bld__draw_debug() {
    var _G = global.__bld;
    if (_G == undefined || !_G.debug || _G.R == undefined) return;
    for (var _i = 0; _i < _G.vis_n; _i++) {
        var _I = _G.vis[_i];
        var _C = _I.C;
        var _col = (_I.state == BLD_INTACT) ? c_white : ((_I.state == BLD_RUIN) ? c_orange : c_red);
        render_rect_outline(_I.x * TILE, _I.y * TILE, _I.w * TILE, _I.h * TILE, _col, 0.9);
        if (_I.state != BLD_INTACT) continue;
        for (var _c = 0; _c < _C.n; _c++) {
            if (!_C.interior[_c]) continue;
            render_rect((_I.x + (_c mod _C.w)) * TILE + 6, (_I.y + (_c div _C.w)) * TILE + 6, 4, 4, _I.inside ? c_lime : c_aqua, 0.5);
        }
        for (var _d = 0; _d < array_length(_C.doors); _d++) {
            var _D = _C.doors[_d];
            var _st = _I.doors[_d].st;
            var _dc = (_st == BLD_DOOR_OPEN) ? c_lime : ((_st == BLD_DOOR_LOCKED) ? c_red : c_yellow);
            render_rect_outline((_I.x + _D.x) * TILE + 1, (_I.y + _D.y) * TILE + 1, TILE - 2, TILE - 2, _dc, 1);
        }
        for (var _a = 0; _a < array_length(_C.anchors); _a++) {
            var _A = _C.anchors[_a];
            render_rect((_I.x + _A.x) * TILE + 7, (_I.y + _A.y) * TILE + 7, 2, 2, c_aqua, 1);
        }
        for (var _l = 0; _l < array_length(_I.lights); _l++) {
            var _L = _I.lights[_l];
            render_rect(_L.px - 1, _L.py - 1, 3, 3, _L.colour, 1);
        }
    }
    if (_G.tracked_on) {
        render_rect(_G.tracked_x - 3, _G.tracked_y, 7, 1, c_fuchsia, 1);
        render_rect(_G.tracked_x, _G.tracked_y - 3, 1, 7, c_fuchsia, 1);
    }
}

/// WORLD_UI: after a refused `bld place`, the footprint outline and the blocking cell blink red for 2 s.
function bld__draw_flash() {
    var _G = global.__bld;
    if (_G == undefined || _G.flash_t <= 0 || ((_G.flash_t div 10) mod 2) == 1) return;
    render_rect_outline(_G.flash_x * TILE, _G.flash_y * TILE, _G.flash_w * TILE, _G.flash_h * TILE, c_red, 0.9);
    if (_G.flash_cx >= 0) render_rect(_G.flash_cx * TILE, _G.flash_cy * TILE, TILE, TILE, c_red, 0.5);
}

/// GUI (bld debug on): one line of counts and timings (string built at 4 Hz by bld__debug_line).
function bld__draw_debug_gui() {
    var _G = global.__bld;
    if (_G == undefined || !_G.debug) return;
    if ((_G.frame mod 15) == 0 || _G.debug_line == "") _G.debug_line = bld__debug_line();
    var _font = draw_get_font();
    var _colr = draw_get_colour();
    var _alpha = draw_get_alpha();
    var _ha = draw_get_halign();
    var _va = draw_get_valign();
    draw_set_font(-1);
    draw_set_halign(fa_left);
    draw_set_valign(fa_top);
    render_rect(4, BLD_DEBUG_GUI_Y, min(render_gui_w() - 8, 760), 20, c_black, 0.6);
    draw_set_alpha(1);
    draw_set_colour(c_white);
    draw_text(10, BLD_DEBUG_GUI_Y + 2, _G.debug_line);
    draw_set_font(_font);
    draw_set_colour(_colr);
    draw_set_alpha(_alpha);
    draw_set_halign(_ha);
    draw_set_valign(_va);
}

function bld__debug_line() {
    var _G = global.__bld;
    return "bld: " + string(bld_count()) + " structures, " + string(_G.vis_n) + " in view, doors animating " + string(_G.anim_n)
        + "  |  update " + string_format(_G.us_update / 1000, 1, 3) + " ms (max " + string_format(_G.us_update_max / 1000, 1, 3)
        + ")  draw " + string_format(_G.us_draw / 1000, 1, 3) + " ms (max " + string_format(_G.us_draw_max / 1000, 1, 3)
        + ")  |  last place " + string_format(_G.us_place_last / 1000, 1, 2) + " ms";
}

// =====================================================================================
// Console
// =====================================================================================

/// @function bld_register_commands()
/// @description Called by bld_init.
function bld_register_commands() {
    con_register("bld list", "structure definitions (size, culture, tier) + placed structures", bld__cmd_list);
    con_register("bld place", "place a structure: bld place peasant_house [x y] [mirror] (default: crosshair)", bld__cmd_place,
        [{ name: "def", type: "string" }, { name: "x", type: "int", optional: true, def: -1 },
         { name: "y", type: "int", optional: true, def: -1 }, { name: "mirror", type: "bool", optional: true, def: false }]);
    con_register("bld remove", "remove a structure (uid, default: the one at the crosshair); tiles restored", bld__cmd_remove, bld__uid_arg());
    con_register("bld ruin", "turn a structure into its ruin (uid, default: at the crosshair)", bld__cmd_ruin, bld__uid_arg());
    con_register("bld burn", "turn a structure into its burnt state (uid, default: at the crosshair)", bld__cmd_burn, bld__uid_arg());
    con_register("bld restore", "restore a ruined / burnt structure to intact (uid, default: at the crosshair)", bld__cmd_restore, bld__uid_arg());
    con_register("bld info", "one structure: def, position, state, hp, doors, roof (uid, default: crosshair)", bld__cmd_info, bld__uid_arg());
    con_register("bld debug", "footprints, interiors, doors, anchors, lights + timings (bld debug on|off)", bld__cmd_debug,
        [{ name: "on", type: "bool", optional: true }]);
    con_register("bld stress", "place n structures around the crosshair (default 100): place ms avg / max", bld__cmd_stress,
        [{ name: "n", type: "int", optional: true, def: 100 }]);
    con_register("bld clear", "remove every structure on the attached map", bld__cmd_clear);
    con_register("door", "door open|close|toggle|lock|unlock [uid door] (default: nearest door)", bld__cmd_door,
        [{ name: "action", type: "string" }, { name: "uid", type: "int", optional: true, def: -1 },
         { name: "door", type: "int", optional: true, def: 0 }]);
}

/// Optional uid argument spec (a fresh array per command: con_register keeps what it is given).
function bld__uid_arg() {
    return [{ name: "uid", type: "int", optional: true, def: -1 }];
}

/// Crosshair / walker point in world px: the map demo's position, else the camera centre.
function bld__cmd_point() {
    if (dev_mapdemo_active()) return [global.__mdemo.pos_x, global.__mdemo.pos_y];
    return [cam_center_x(), cam_center_y()];
}

/// uid argument or the structure under the crosshair; prints the error itself.
function bld__cmd_uid(_a, _what) {
    if (!bld_attached()) { con_error(_what + ": no map attached (try: map demo)"); return -1; }
    if (_a.uid >= 0) return _a.uid;
    var _p = bld__cmd_point();
    var _u = bld_at(floor(_p[0] / TILE), floor(_p[1] / TILE));
    if (_u < 0) con_error(_what + ": no structure at the crosshair (give a uid: bld list)");
    return _u;
}

function bld__state_name(_s) {
    return (_s == BLD_INTACT) ? "intact" : ((_s == BLD_RUIN) ? "ruin" : "burnt");
}

function bld__cmd_list(_a) {
    var _ids = data_ids("structures");
    con_print(string(array_length(_ids)) + " definitions:");
    var _line = "";
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _row = data_row("structures", _ids[_i]);
        var _fp = data_get(_row, "footprint", []);
        var _w = (is_array(_fp) && array_length(_fp) > 0) ? string_length(_fp[0]) : 0;
        var _h = is_array(_fp) ? array_length(_fp) : 0;
        _line += _ids[_i] + " " + string(_w) + "x" + string(_h) + " " + string(data_get(_row, "culture", "?"))
            + (data_get(_row, "mirror", false) ? " M" : "") + "   ";
        if ((_i mod 3) == 2 || _i == array_length(_ids) - 1) { con_print("  " + _line); _line = ""; }
    }
    var _L = bld_list();
    con_print(string(array_length(_L)) + " placed" + (bld_attached() ? "" : " (no map attached)") + ":");
    for (var _j = 0; _j < min(array_length(_L), 40); _j++) {
        var _I = _L[_j];
        con_print("  #" + string(_I.uid) + " " + _I.def_id + " at " + string(_I.x) + "," + string(_I.y) + (_I.mirror ? " mirrored" : "")
            + " " + bld__state_name(_I.state));
    }
    if (array_length(_L) > 40) con_print("  ... " + string(array_length(_L) - 40) + " more");
}

function bld__cmd_place(_a) {
    var _row = data_row("structures", _a.def);
    if (_row == undefined) { con_error("bld place: unknown structure '" + _a.def + "' (bld list)"); return; }
    var _x = _a.x, _y = _a.y;
    var _C = bld__compiled(_a.def, _a.mirror);
    if (_x < 0 || _y < 0) {
        // centred on the crosshair
        var _p = bld__cmd_point();
        _x = floor(_p[0] / TILE) - (_C.w div 2);
        _y = floor(_p[1] / TILE) - (_C.h div 2);
    }
    var _uid = bld_place(_a.def, _x, _y, _a.mirror);
    if (_uid < 0) {
        var _G = global.__bld;
        _G.flash_t = 120;
        _G.flash_x = _x; _G.flash_y = _y; _G.flash_w = _C.w; _G.flash_h = _C.h;
        _G.flash_cx = _G.last_cx; _G.flash_cy = _G.last_cy;
        con_error("bld place " + _a.def + " at " + string(_x) + "," + string(_y) + ": " + bld_last_reason() + " (red on the map)");
        return;
    }
    con_ok("placed " + _a.def + " #" + string(_uid) + " at " + string(_x) + "," + string(_y) + (_a.mirror ? " mirrored" : "")
        + " in " + string_format(global.__bld.us_place_last / 1000, 1, 2) + " ms");
}

function bld__cmd_remove(_a) {
    var _u = bld__cmd_uid(_a, "bld remove");
    if (_u < 0) return;
    if (bld_remove(_u)) con_ok("removed #" + string(_u) + " (tiles restored)"); else con_error("bld remove: " + bld_last_reason());
}

function bld__cmd_state(_a, _what, _state) {
    var _u = bld__cmd_uid(_a, _what);
    if (_u < 0) return;
    if (bld_set_state(_u, _state)) con_ok("#" + string(_u) + " is now " + bld__state_name(_state));
    else con_error(_what + ": " + bld_last_reason());
}

function bld__cmd_ruin(_a) { bld__cmd_state(_a, "bld ruin", BLD_RUIN); }
function bld__cmd_burn(_a) { bld__cmd_state(_a, "bld burn", BLD_BURNT); }
function bld__cmd_restore(_a) { bld__cmd_state(_a, "bld restore", BLD_INTACT); }

function bld__cmd_info(_a) {
    var _u = bld__cmd_uid(_a, "bld info");
    if (_u < 0) return;
    var _I = bld_instance(_u);
    if (_I == undefined) { con_error("bld info: no structure with uid " + string(_u)); return; }
    var _C = _I.C;
    con_print("#" + string(_I.uid) + " " + _I.def_id + " at " + string(_I.x) + "," + string(_I.y) + " " + string(_I.w) + "x" + string(_I.h)
        + (_I.mirror ? " mirrored" : "") + "  " + bld__state_name(_I.state) + "  hp " + string(_I.hp) + "/" + string(_C.hp)
        + "  tier " + string(_C.tier) + "  " + _C.material + "  flammability " + string(_C.flammability));
    con_print("roof " + ((_C.roof_h == -1) ? "none" : (_C.roof_key + " alpha " + string_format(_I.roof_alpha, 1, 2))) + (_I.inside ? " (tracked inside)" : "")
        + "  anchors " + string(array_length(_C.anchors)) + "  lights " + string(array_length(_I.lights)) + "  cells " + string(_C.cells));
    for (var _d = 0; _d < array_length(_C.doors); _d++) {
        var _D = _C.doors[_d];
        var _st = _I.doors[_d].st;
        con_print("  door " + string(_d) + " at " + string(_I.x + _D.x) + "," + string(_I.y + _D.y) + " " + _D.style + " facing " + _D.facing + "  "
            + ((_st == BLD_DOOR_OPEN) ? "open" : ((_st == BLD_DOOR_LOCKED) ? "locked" : "closed"))
            + ((_D.key_id != "") ? "  key " + _D.key_id : "") + ((_D.target_map != "") ? "  -> " + _D.target_map : ""));
    }
    if (array_length(_C.problems) > 0) con_warn(string(array_length(_C.problems)) + " definition problems (reload data shows them)");
}

function bld__cmd_debug(_a) {
    var _G = global.__bld;
    _G.debug = (_a.on == undefined) ? !_G.debug : _a.on;
    _G.debug_line = "";
    con_ok("bld debug " + (_G.debug ? "on" : "off"));
}

/// Places up to n structures (cycling through the definitions) on hash-picked spots within 96 tiles of the crosshair.
function bld__cmd_stress(_a) {
    if (!bld_attached()) { con_error("bld stress: no map attached (try: map demo)"); return; }
    var _ids = data_ids("structures");
    if (array_length(_ids) == 0) { con_error("bld stress: no definitions"); return; }
    var _p = bld__cmd_point();
    var _cx = floor(_p[0] / TILE), _cy = floor(_p[1] / TILE);
    var _want = clamp(_a.n, 1, 1000);
    var _placed = 0, _tries = 0, _sum = 0, _max = 0, _max_id = "", _chk = 0;
    while (_placed < _want && _tries < _want * 20) {
        var _id = _ids[_tries mod array_length(_ids)];
        var _x = _cx - 48 + (rng_hash(_tries, 1, 0x51A7) mod 96);
        var _y = _cy - 48 + (rng_hash(_tries, 2, 0x51A7) mod 96);
        _tries += 1;
        var _row = data_row("structures", _id);
        var _mir = data_get(_row, "mirror", false) && (rng_hash(_tries, 3, 0x51A7) & 1) == 1;
        if (bld_place(_id, _x, _y, _mir) < 0) continue;
        _placed += 1;
        var _ms = global.__bld.us_place_last / 1000;
        _sum += _ms;
        _chk += global.__bld.us_place_check / 1000;
        if (_ms > _max) { _max = _ms; _max_id = _id; }
    }
    con_ok("bld stress: placed " + string(_placed) + "/" + string(_want) + " in " + string(_tries) + " tries; place avg "
        + string_format(_sum / max(1, _placed), 1, 3) + " ms (checks " + string_format(_chk / max(1, _placed), 1, 3) + "), max "
        + string_format(_max, 1, 3) + " ms (" + _max_id + ") (budget 2 ms). Watch: bld debug on");
}

function bld__cmd_clear(_a) {
    if (!bld_attached()) { con_error("bld clear: no map attached"); return; }
    var _L = bld_list();
    var _n = 0;
    for (var _i = array_length(_L) - 1; _i >= 0; _i--) if (bld_remove(_L[_i].uid)) _n += 1;
    con_ok("bld clear: " + string(_n) + " structures removed");
}

function bld__cmd_door(_a) {
    if (!bld_attached()) { con_error("door: no map attached (try: map demo)"); return; }
    var _act = string_lower(_a.action);
    var _uid = _a.uid, _d = _a.door;
    if (_uid < 0) {
        var _p = bld__cmd_point();
        var _n = bld_door_near(_p[0], _p[1], 64);
        if (_n[0] < 0) { con_error("door: no door within 64 px of the crosshair (give uid + door)"); return; }
        _uid = _n[0]; _d = _n[1];
    }
    var _why = bld_door_action(_uid, _d, _act);
    if (_why != "") { con_error("door " + _act + " #" + string(_uid) + " door " + string(_d) + ": " + _why); return; }
    con_ok("door " + string(_d) + " of #" + string(_uid) + ": " + _act + " done");
}
