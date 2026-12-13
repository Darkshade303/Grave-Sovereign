// scr_ui_worldmap (IDE folder UI) — Step 36: the world map screen (action `map`, M; pauses the game; prefix ui_worldmap_).
// The generated picture datafiles/world/world_map.png (1 px = 4x4 tiles) + the overworld fog texture + the danger
// overlay + region names (discovered only) + places, markers, pins and the hero. Zoom 1x-4x, pan by drag / arrows /
// stick, recentre, filters, legend, 6 pin colours. Selecting a target asks the Step 13 router for ONE coarse route.
// A selected Grave Shrine offers fast travel (scr_world_fasttravel); the shrine verb opens the map the same way.
// Inside an interior / dungeon the hero is shown at its overworld entrance. Budget: <= 1.5 ms per frame.
// Docs: docs/systems/worldmap.md.

#macro UI_WMAP_SIZE      512                 // picture px
#macro UI_WMAP_TILES_PX  4                   // tiles per picture px
#macro UI_WMAP_ZOOM_MAX  4
#macro UI_WMAP_SIDE_W    168
#macro UI_WMAP_DRAG_PX   4
#macro UI_WMAP_PICK_PX   9
#macro UI_WMAP_BLD_ZOOM  3                   // Step 56 follow-up: building markers (kind "building") from this zoom

/// @function ui_worldmap_init()
/// @description Boot, after ui_init, world_disc_init and hud_minimap_init.
function ui_worldmap_init() {
    global.__uiwmap = { spr: -1, tried: false, opened: 0, frame_us: 0, frame_avg: 0 };
}

/// @function ui_worldmap_shutdown()
function ui_worldmap_shutdown() {
    if (!variable_global_exists("__uiwmap") || global.__uiwmap == undefined) return;
    var _U = global.__uiwmap;
    if (_U.spr >= 0 && sprite_exists(_U.spr)) { sprite_delete(_U.spr); dev_count_destroy(DevRes.SPRITE, UI_WMAP_SIZE * UI_WMAP_SIZE * 4); }
    global.__uiwmap = undefined;
}

/// The map picture, loaded on first use (-1 when missing: a magenta square is drawn instead).
function ui_worldmap__sprite() {
    var _U = global.__uiwmap;
    if (_U.tried) return _U.spr;
    _U.tried = true;
    var _path = data_path("world/world_map.png");
    if (file_exists(_path)) _U.spr = sprite_add(_path, 1, false, false, 0, 0);
    if (_U.spr >= 0) dev_count_create(DevRes.SPRITE, UI_WMAP_SIZE * UI_WMAP_SIZE * 4);
    else log_error("worldmap", "world/world_map.png missing (run python tools/worldgen/make_map_art.py)");
    return _U.spr;
}

/// @function ui_worldmap_toggle()
/// @description M: opens the map over PLAYING (nothing else open, a hero exists) or closes it.
function ui_worldmap_toggle() {
    var _S = ui_find_screen("worldmap");
    if (_S != undefined) { ui_pop(_S); return; }
    if (ui_top() != undefined || actor_player_hero() == undefined || !world_loaded()) return;
    ui_push(ui_worldmap_screen(""));
}

/// @function ui_worldmap_screen(from_shrine_id)
/// @param {String} _from The shrine whose Fast travel verb opened the map ("" = opened with M)
/// @returns {Struct} A new map screen
function ui_worldmap_screen(_from) {
    var _S = new UiScreen("worldmap", { modal: true, pauses_game: true, dim: true });
    _S.data = ui_worldmap_model(_from);
    _S.on_push = ui_worldmap__build;
    _S.on_update = ui_worldmap__update;
    _S.on_back = function(_s) { ui_pop(_s); return true; };
    _S.on_pop = ui_worldmap__on_pop;
    global.__uiwmap.opened += 1;
    return _S;
}

/// @function ui_worldmap_model(from_shrine_id)
/// @returns {Struct} Screen state without widgets
function ui_worldmap_model(_from) {
    return {
        from: _from, focus: undefined, zoom: 2, cx: UI_WMAP_SIZE * 0.5, cy: UI_WMAP_SIZE * 0.5, hero_x: 0, hero_y: 0, hero_face: 0,
        press: false, moved: false, px: 0, py: 0, gw: 0, gh: 0, legend: false, hover: "", hover_run: undefined, hov_x: -1, hov_y: -1, hov_view: 0,
        sel: undefined, route: -1, route_state: 0, route_reqs: 0, wp_x: [], wp_y: [], wp_n: 0, route_len: 0,
        fog: { surf: -1, mask: undefined, ver: -1 }, danger_buf: -1, danger_surf: -1, danger_dirty: true,
        regions: [], hint_run: undefined, hint_dev: -1, hint_w: -1, legend_runs: [], marks: [],
        panel: undefined, canvas: undefined, b_filter: [], b_pin: undefined, b_legend: undefined, b_recenter: undefined,
        b_close: undefined, b_gold: undefined, b_souls: undefined, l_title: undefined, l_name: undefined, l_route: undefined,
        l_travel: undefined, clip: [0, 0, 0, 0]
    };
}

function ui_worldmap__build(_S) {
    var _M = _S.data;
    var _P = ui_box(_S.root, UiLayout.HSTACK, "panel_stone", 6, 6);
    ui_set_anchor(_P, 0.5, 0.5);
    _M.panel = _P;
    var _cv = ui_box(_P, UiLayout.NONE, "", 0, 0);
    ui_set_size(_cv, -1, -1);
    _cv.focusable = true;
    _cv.data = _M;
    _cv.on_draw = ui_worldmap__draw;
    _cv.on_nav = function(_w, _dir) { return true; };               // arrows / stick pan the map instead of moving focus
    _M.canvas = _cv;
    var _side = ui_box(_P, UiLayout.VSTACK, "", 2, 0);
    ui_set_size(_side, UI_WMAP_SIDE_W, -1);
    _M.l_title = ui_label(_side, T((_M.from != "") ? "worldmap.title_travel" : "worldmap.title"), FontSize.TITLE, "title");
    var _names = ui_worldmap__filter_names();
    _M.b_filter = array_create(array_length(_names), undefined);
    for (var _i = 0; _i < array_length(_names); _i++) {
        var _b = ui_button(_side, "", function(_w) { ui_worldmap__on_filter(_w.screen.data, _w.data); });
        _b.data = _i;
        ui_set_size(_b, UI_WMAP_SIDE_W, 0);
        _M.b_filter[_i] = _b;
    }
    _M.b_pin = ui_button(_side, T("worldmap.pin_colour"), function(_w) {
        var _p = world_disc_prefs();
        _p.pin_colour = (_p.pin_colour + 1) mod WDISC_PIN_COLOURS;
    });
    ui_set_size(_M.b_pin, UI_WMAP_SIDE_W, 0);
    _M.b_pin.on_draw = function(_w, _x, _y) {
        asset_draw(hud_map_handles().pin[world_disc_prefs().pin_colour], _x + _w.ww - 16, _y + floor((_w.wh - 12) / 2), false, c_white, 1, 1);
    };
    _M.b_legend = ui_button(_side, T("worldmap.legend"), function(_w) { var _m = _w.screen.data; _m.legend = !_m.legend; });
    ui_set_size(_M.b_legend, UI_WMAP_SIDE_W, 0);
    _M.b_recenter = ui_button(_side, T("worldmap.recenter"), function(_w) { ui_worldmap__recenter(_w.screen.data); });
    ui_set_size(_M.b_recenter, UI_WMAP_SIDE_W, 0);
    _M.b_close = ui_button(_side, T("worldmap.close"), function(_w) { ui_pop(_w.screen); });
    ui_set_size(_M.b_close, UI_WMAP_SIDE_W, 0);
    ui_divider(_side);
    _M.l_name = ui_label(_side, "", FontSize.BODY, "accent", UI_WMAP_SIDE_W);
    _M.l_route = ui_label(_side, "", FontSize.BODY, "text", UI_WMAP_SIDE_W);
    _M.l_travel = ui_label(_side, "", FontSize.BODY, "muted", UI_WMAP_SIDE_W);
    _M.b_gold = ui_button(_side, "", function(_w) { ui_worldmap__travel(_w.screen, "gold"); });
    ui_set_size(_M.b_gold, UI_WMAP_SIDE_W, 0);
    ui_widget_set_shown(_M.b_gold, false);
    _M.b_souls = ui_button(_side, "", function(_w) { ui_worldmap__travel(_w.screen, "souls"); });
    ui_set_size(_M.b_souls, UI_WMAP_SIDE_W, 0);
    ui_widget_set_shown(_M.b_souls, false);

    // where the hero is on the overworld (the entrance when inside a small map)
    var _pos = world_maps_overworld_pos();
    _M.hero_x = _pos.x / TILE;
    _M.hero_y = _pos.y / TILE;
    var _h = actor_player_hero();
    _M.hero_face = (_h != undefined && _h.map_id == WMAPS_OVERWORLD) ? _h.facing : ActorFacing.DOWN;
    // region names (discovered only)
    _M.regions = [];
    for (var _r = 1; _r <= world_region_count(); _r++) {
        var _R = world_region(_r);
        if (!world_disc_region_found(_R.id)) continue;
        var _c = data_get(_R.row, "centroid", [0, 0]);
        array_push(_M.regions, { x: _c[0] / UI_WMAP_TILES_PX, y: _c[1] / UI_WMAP_TILES_PX,
            run: ui_text_build(T("worldmap.region", [T(_R.name_key), _R.lmin, _R.lmax]), FontSize.BODY, 0) });
    }
    var _src = hud_marker_collect(WMAPS_OVERWORLD);       // copied: the minimap refills the shared list
    _M.marks = array_create(array_length(_src), undefined);
    array_copy(_M.marks, 0, _src, 0, array_length(_src));
    var _lg = ["you", "town", "shrine", "shrine_off", "dungeon", "cave", "camp", "ruin"];
    _M.legend_runs = [];
    for (var _l = 0; _l < array_length(_lg); _l++) array_push(_M.legend_runs, ui_text_build(T("worldmap.legend_" + _lg[_l]), FontSize.BODY, 0));
    ui_worldmap__filter_text(_M);
    ui_worldmap__fit(_M);
    ui_worldmap__recenter(_M);
    if (_M.focus != undefined) {                                    // Step 39: "Show on map" from the Journal (tiles)
        _M.cx = _M.focus[0] / UI_WMAP_TILES_PX;
        _M.cy = _M.focus[1] / UI_WMAP_TILES_PX;
    }
    ui_focus_set(_cv, false);
    if (_M.from != "") {
        var _s = world_shrine_get(_M.from);
        if (_s != undefined) ui_widget_set_text(_M.l_name, _s.name);
    }
}

function ui_worldmap__filter_names() {
    return ["towns", "shrines", "pois", "quests", "pins", "danger"];
}

function ui_worldmap__filter_text(_M) {
    var _n = ui_worldmap__filter_names();
    var _f = world_disc_prefs().filters;
    for (var _i = 0; _i < array_length(_n); _i++) {
        ui_widget_set_text(_M.b_filter[_i], T(_f[$ _n[_i]] ? "worldmap.filter.on" : "worldmap.filter.off", [T("worldmap.filter." + _n[_i])]));
    }
}

function ui_worldmap__on_filter(_M, _i) {
    var _f = world_disc_prefs().filters;
    var _k = ui_worldmap__filter_names()[_i];
    _f[$ _k] = !_f[$ _k];
    ui_worldmap__filter_text(_M);
}

function ui_worldmap__fit(_M) {
    var _gw = render_gui_w(), _gh = render_gui_h();
    if (_gw == _M.gw && _gh == _M.gh) return;
    _M.gw = _gw; _M.gh = _gh;
    ui_set_size(_M.panel, min(_gw - 8, 1100), min(_gh - 8, 720));
}

function ui_worldmap__recenter(_M) {
    _M.cx = _M.hero_x / UI_WMAP_TILES_PX;
    _M.cy = _M.hero_y / UI_WMAP_TILES_PX;
}

/// @function ui_worldmap_clamp(centre, view_px, zoom)
/// @description One axis of the view: centred while the picture is smaller than the view, else no empty border.
/// @returns {Real} The clamped centre (picture px)
function ui_worldmap_clamp(_c, _view, _zoom) {
    var _half = _view * 0.5 / _zoom;
    if (_half * 2 >= UI_WMAP_SIZE) return UI_WMAP_SIZE * 0.5;
    return clamp(_c, _half, UI_WMAP_SIZE - _half);
}

/// @function ui_worldmap_region_diff(hero_level, level_min, level_max)
/// @description Level difference of a region band: 0 inside the band, else the distance to its nearer end.
/// @returns {Real}
function ui_worldmap_region_diff(_lv, _lo, _hi) {
    if (_lv < _lo) return _lo - _lv;
    if (_lv > _hi) return _hi - _lv;
    return 0;
}

function ui_worldmap__zoom(_M, _dir, _gx, _gy) {
    var _cv = _M.canvas;
    var _z = clamp(_M.zoom + _dir, 1, UI_WMAP_ZOOM_MAX);
    if (_z == _M.zoom) return;
    var _ox = _gx - (_cv.wx + _cv.ww * 0.5), _oy = _gy - (_cv.wy + _cv.wh * 0.5);
    _M.cx += _ox / _M.zoom - _ox / _z;                  // keep the point under the pointer
    _M.cy += _oy / _M.zoom - _oy / _z;
    _M.zoom = _z;
}

// =====================================================================================
// Selection, route, travel
// =====================================================================================

/// The thing under a canvas point: the nearest shown place, shrine or labelled marker (a tie keeps the place), a pin
/// within the pick radius, else the spot itself.
function ui_worldmap__pick(_M, _gx, _gy) {
    var _cv = _M.canvas;
    var _px = _M.cx + (_gx - (_cv.wx + _cv.ww * 0.5)) / _M.zoom, _py = _M.cy + (_gy - (_cv.wy + _cv.wh * 0.5)) / _M.zoom;
    if (_px < 0 || _py < 0 || _px >= UI_WMAP_SIZE || _py >= UI_WMAP_SIZE) return undefined;
    var _tx = _px * UI_WMAP_TILES_PX, _ty = _py * UI_WMAP_TILES_PX;
    var _best = undefined, _bd = UI_WMAP_PICK_PX * UI_WMAP_TILES_PX / _M.zoom;
    var _f = world_disc_prefs().filters;
    var _P = world_disc_places();
    for (var _i = 0; _i < array_length(_P); _i++) {
        var _pl = _P[_i];
        var _d = point_distance(_tx, _ty, _pl.tx, _pl.ty);
        if (_d > _bd || !world_disc_found(_pl.id)) continue;
        if (_pl.kind == "town" ? !_f.towns : ((_pl.kind == "shrine") ? !_f.shrines : !_f.pois)) continue;
        _bd = _d;
        _best = { kind: _pl.kind, id: _pl.id, tx: _pl.tx, ty: _pl.ty, name: world_disc_place_name(_pl) };
    }
    var _S = world_shrine_list();                        // dev shrines are not world_meta places
    for (var _s = 0; _s < array_length(_S); _s++) {
        var _sh = _S[_s];
        if (!_sh.test || _sh.map_id != WMAPS_OVERWORLD || !_f.shrines) continue;
        var _ds = point_distance(_tx, _ty, _sh.tx, _sh.ty);
        if (_ds <= _bd) { _bd = _ds; _best = { kind: "shrine", id: _sh.id, tx: _sh.tx, ty: _sh.ty, name: _sh.name }; }
    }
    for (var _m = 0; _m < array_length(_M.marks); _m++) {     // markers with a label (quests, events, buildings): the nearest wins
        var _mk = _M.marks[_m];
        if (!ui_worldmap__mark_shown(_M, _mk, _f) || !is_string(_mk[$ "label"]) || _mk.label == "") continue;
        var _dm = point_distance(_tx, _ty, _mk.x, _mk.y);
        if (_dm < _bd) { _bd = _dm; _best = { kind: "mark", id: "", tx: _mk.x, ty: _mk.y, name: _mk.label }; }
    }
    if (_best != undefined) return _best;
    var _pin = _f.pins ? world_pin_at(_tx, _ty, _bd) : -1;
    if (_pin >= 0) { var _q = world_pins()[_pin]; return { kind: "pin", id: "", tx: _q.x, ty: _q.y, name: T("worldmap.pin") }; }
    return { kind: "spot", id: "", tx: floor(_tx), ty: floor(_ty), name: T("worldmap.spot") };
}

/// A marker drawn (and pickable) under the filters and zoom: quests need the quest filter, buildings the town filter
/// and zoom >= UI_WMAP_BLD_ZOOM (below that a town's icons would pile up on the town).
function ui_worldmap__mark_shown(_M, _mk, _f) {
    if (_mk.kind == "quest") return _f.quests;
    if (_mk.kind == "building") return _f.towns && _M.zoom >= UI_WMAP_BLD_ZOOM;
    return true;
}

/// @function ui_worldmap_select(model, target)
/// @description Selects a target {kind, id, tx, ty, name} and asks the router for one coarse route to it.
function ui_worldmap_select(_M, _target) {
    ui_worldmap__route_drop(_M);
    _M.sel = _target;
    _M.wp_n = 0;
    _M.route_state = 0;
    if (_target == undefined) return;
    _M.route_reqs += 1;
    if (world_loaded() && world_maps_active()) {
        _M.route = nav_route_start(floor(_M.hero_x), floor(_M.hero_y), WMAPS_OVERWORLD, _target.tx, _target.ty,
            { owner: "worldmap", coarse_only: true, map: WMAPS_OVERWORLD });
    }
    _M.route_state = (_M.route >= 0) ? 1 : 3;               // 1 searching, 2 found, 3 none
}

function ui_worldmap__route_drop(_M) {
    if (_M.route >= 0) nav_route_release(_M.route);
    _M.route = -1;
}

/// Copies the waypoints once the coarse search has ended. Returns true when the state changed.
function ui_worldmap__route_poll(_M) {
    if (_M.route < 0 || _M.route_state != 1) return false;
    var _st = nav_route_status(_M.route);
    if (_st == NavRoute.COARSE_WAIT || _st == NavRoute.COARSE || _st == NavRoute.PLAN) return false;
    if (_st == NavRoute.DONE) {
        var _info = nav_route_info(_M.route);
        _M.wp_x = [_M.hero_x];
        _M.wp_y = [_M.hero_y];
        var _len = 0;
        for (var _i = 0; _i < _info.waypoints; _i++) {
            var _w = nav_route_waypoint(_M.route, _i);
            _len += point_distance(_M.wp_x[_i], _M.wp_y[_i], _w[0], _w[1]);
            array_push(_M.wp_x, _w[0]);
            array_push(_M.wp_y, _w[1]);
        }
        _M.wp_n = array_length(_M.wp_x);
        _M.route_len = _len;
        _M.route_state = 2;
    } else _M.route_state = 3;
    ui_worldmap__route_drop(_M);
    return true;
}

function ui_worldmap__eta_text(_tiles) {
    var _h = actor_player_hero();
    var _speed = (_h != undefined && _h.move_speed > 0) ? _h.move_speed / TILE : data_bal("worldmap.walk_tiles_per_s", 5);
    var _s = ceil(_tiles / max(0.1, _speed));
    return (_s < 90) ? T("worldmap.eta_s", [_s]) : T("worldmap.eta_m", [ceil(_s / 60)]);
}

/// Refreshes the side-panel labels and the pay buttons for the current selection.
function ui_worldmap__info(_M) {
    var _sel = _M.sel;
    var _name = "", _route = "", _travel = "";
    var _gold = false, _souls = false;
    if (_sel != undefined) {
        _name = _sel.name;
        if (_M.route_state == 1) _route = T("worldmap.route_wait");
        else if (_M.route_state == 2) _route = T("worldmap.route", [round(_M.route_len), ui_worldmap__eta_text(_M.route_len)]);
        else _route = T("worldmap.route_none");
        if (_sel.kind == "shrine") {
            var _code = world_travel_check(_sel.id);
            if (_code != "") _travel = world_travel_reason_text(_code);
            else {
                var _d = world_travel_distance(_sel.id);
                var _g = world_travel_cost_gold(_d), _s = world_travel_cost_souls(_d);
                _travel = T("travel.time", [world_travel_minutes(_d)]);
                _gold = true;
                _souls = (_g > 0 || _s > 0);
                ui_widget_set_text(_M.b_gold, (_g <= 0 && _s <= 0) ? T("travel.free") : T("travel.pay_gold", [_g]));
                ui_widget_set_text(_M.b_souls, T("travel.pay_souls", [_s]));
                ui_widget_set_enabled(_M.b_gold, econ_can_afford(_g));
                ui_widget_set_enabled(_M.b_souls, soul_count() >= _s);
            }
        }
    }
    ui_widget_set_text(_M.l_name, _name);
    ui_widget_set_text(_M.l_route, _route);
    ui_widget_set_text(_M.l_travel, _travel);
    ui_widget_set_shown(_M.b_gold, _gold);
    ui_widget_set_shown(_M.b_souls, _souls);
}

function ui_worldmap__travel(_S, _currency) {
    var _M = _S.data;
    if (_M.sel == undefined || _M.sel.kind != "shrine") return;
    var _id = _M.sel.id;
    var _why = world_travel_begin(_id, _currency);
    if (_why != "") { ui_toast(_why, "warn"); ui_worldmap__info(_M); return; }
    ui_pop(_S);
}

function ui_worldmap__toggle_pin(_M, _gx, _gy) {
    var _cv = _M.canvas;
    var _tx = (_M.cx + (_gx - (_cv.wx + _cv.ww * 0.5)) / _M.zoom) * UI_WMAP_TILES_PX;
    var _ty = (_M.cy + (_gy - (_cv.wy + _cv.wh * 0.5)) / _M.zoom) * UI_WMAP_TILES_PX;
    if (_tx < 0 || _ty < 0 || _tx >= WORLD_TILES || _ty >= WORLD_TILES) return;
    var _i = world_pin_at(_tx, _ty, UI_WMAP_PICK_PX * UI_WMAP_TILES_PX / _M.zoom);
    if (_i >= 0) world_pin_remove(_i);
    else if (world_pin_add(_tx, _ty) < 0) ui_toast(T("worldmap.pin_full", [world_pins_max()]), "warn");
}

// =====================================================================================
// Update
// =====================================================================================

function ui_worldmap__update(_S, _dt) {
    var _M = _S.data;
    ui_worldmap__fit(_M);
    var _cv = _M.canvas;
    if (ui_worldmap__route_poll(_M)) ui_worldmap__info(_M);
    if (ui_top() != _S || _cv.ww <= 0) { _M.press = false; return; }
    var _mx = render_mouse_gui_x(), _my = render_mouse_gui_y();
    var _in = _mx >= _cv.wx && _my >= _cv.wy && _mx < _cv.wx + _cv.ww && _my < _cv.wy + _cv.wh && !render_mouse_outside();
    var _midx = _cv.wx + _cv.ww * 0.5, _midy = _cv.wy + _cv.wh * 0.5;
    var _ax = _in ? _mx : _midx, _ay = _in ? _my : _midy;
    var _wheel = mouse_wheel_up() - mouse_wheel_down();
    if (_in && _wheel != 0) ui_worldmap__zoom(_M, sign(_wheel), _mx, _my);
    if (input_pressed("map_zoom_in")) ui_worldmap__zoom(_M, 1, _midx, _midy);
    if (input_pressed("map_zoom_out")) ui_worldmap__zoom(_M, -1, _midx, _midy);
    if (input_pressed("map_recenter")) ui_worldmap__recenter(_M);
    // drag pans, a click selects, right-click toggles a pin
    if (_in && mouse_check_button_pressed(mb_left)) { _M.press = true; _M.moved = false; _M.px = _mx; _M.py = _my; }
    if (_M.press && mouse_check_button(mb_left)) {
        if (!_M.moved && (abs(_mx - _M.px) > UI_WMAP_DRAG_PX || abs(_my - _M.py) > UI_WMAP_DRAG_PX)) _M.moved = true;
        if (_M.moved) { _M.cx -= (_mx - _M.px) / _M.zoom; _M.cy -= (_my - _M.py) / _M.zoom; _M.px = _mx; _M.py = _my; }
    }
    if (_M.press && !mouse_check_button(mb_left)) {
        if (!_M.moved && _in) { ui_worldmap_select(_M, ui_worldmap__pick(_M, _mx, _my)); ui_worldmap__info(_M); }
        _M.press = false;
    }
    if (_in && mouse_check_button_pressed(mb_right)) ui_worldmap__toggle_pin(_M, _mx, _my);
    if (input_pressed("map_pin")) ui_worldmap__toggle_pin(_M, (input_device_active() == InputDevice.PAD) ? _midx : _ax, (input_device_active() == InputDevice.PAD) ? _midy : _ay);
    // keys / pad
    if (_cv.focused) {
        var _kx = (keyboard_check(vk_right) || keyboard_check(ord("D"))) - (keyboard_check(vk_left) || keyboard_check(ord("A")));
        var _ky = (keyboard_check(vk_down) || keyboard_check(ord("S"))) - (keyboard_check(vk_up) || keyboard_check(ord("W")));
        var _pad = input_pad_index();
        if (_pad >= 0) {
            var _sx = gamepad_axis_value(_pad, gp_axislh), _sy = gamepad_axis_value(_pad, gp_axislv);
            if (abs(_sx) > 0.25) _kx = _sx;
            if (abs(_sy) > 0.25) _ky = _sy;
        }
        _M.cx += _kx * 360 * _dt / _M.zoom;
        _M.cy += _ky * 360 * _dt / _M.zoom;
        if (input_pressed("ui_accept")) { ui_worldmap_select(_M, ui_worldmap__pick(_M, _midx, _midy)); ui_worldmap__info(_M); }
    }
    if (input_pressed("ui_tab_next")) ui_worldmap__cycle_focus(_M, 1);
    if (input_pressed("ui_tab_prev")) ui_worldmap__cycle_focus(_M, -1);
    _M.cx = ui_worldmap_clamp(_M.cx, _cv.ww, _M.zoom);
    _M.cy = ui_worldmap_clamp(_M.cy, _cv.wh, _M.zoom);
    // hovered name: looked up only when the pointer or the view moved (the pick allocates)
    var _view = _M.cx * 1000003 + _M.cy * 1009 + _M.zoom + (_in ? 7 : 0) + (_M.press ? 13 : 0);
    if (_mx != _M.hov_x || _my != _M.hov_y || _view != _M.hov_view) {
        _M.hov_x = _mx; _M.hov_y = _my; _M.hov_view = _view;
        var _name = "";
        if (_in && !_M.press) {
            var _hit = ui_worldmap__pick(_M, _mx, _my);
            if (_hit != undefined && _hit.kind != "spot") _name = _hit.name;
        }
        if (_name != _M.hover) { _M.hover = _name; _M.hover_run = (_name == "") ? undefined : ui_text_build(_name, FontSize.BODY, 0); }
    }
    var _dev = input_device_active();
    if (_dev != _M.hint_dev || _cv.ww != _M.hint_w) {
        _M.hint_dev = _dev;
        _M.hint_w = _cv.ww;
        _M.hint_run = ui_text_build(T((_dev == InputDevice.PAD) ? "worldmap.hint_pad" : "worldmap.hint_kbm"), FontSize.BODY, max(80, _cv.ww - 12));
    }
}

/// LB / RB: step the focus through the canvas and the side buttons.
function ui_worldmap__cycle_focus(_M, _dir) {
    var _L = [_M.canvas];
    for (var _i = 0; _i < array_length(_M.b_filter); _i++) array_push(_L, _M.b_filter[_i]);
    array_push(_L, _M.b_pin, _M.b_legend, _M.b_recenter, _M.b_close);
    if (_M.b_gold.shown && _M.b_gold.enabled) array_push(_L, _M.b_gold);
    if (_M.b_souls.shown && _M.b_souls.enabled) array_push(_L, _M.b_souls);
    var _at = 0;
    for (var _j = 0; _j < array_length(_L); _j++) if (_L[_j].focused) _at = _j;
    var _n = array_length(_L);
    ui_focus_set(_L[(_at + _dir + _n) mod _n]);
}

function ui_worldmap__on_pop(_S) {
    var _M = _S.data;
    ui_worldmap__route_drop(_M);
    hud_fog_free(_M.fog);
    if (_M.danger_surf != -1) {
        if (surface_exists(_M.danger_surf)) surface_free(_M.danger_surf);
        dev_count_destroy(DevRes.SURFACE, 256 * 256 * 4);
        _M.danger_surf = -1;
    }
    if (_M.danger_buf != -1) { buffer_delete(_M.danger_buf); dev_count_destroy(DevRes.BUFFER, 256 * 256 * 4); _M.danger_buf = -1; }
}

// =====================================================================================
// Drawing
// =====================================================================================

/// The danger overlay: 1 px per 8x8 tiles, discovered regions in their threat colour. Built once per opened screen.
function ui_worldmap__danger(_M) {
    if (_M.danger_buf == -1) {
        _M.danger_buf = buffer_create(256 * 256 * 4, buffer_fixed, 1);
        dev_count_create(DevRes.BUFFER, 256 * 256 * 4);
        var _lv = actor_player_hero() != undefined ? stats_level(actor_player_hero()) : 1;
        var _t = data_bal("worldmap.threat_diffs", [-5, -1, 2, 5, 10, 15]);
        var _col = array_create(world_region_count() + 1, 0);
        for (var _r = 1; _r <= world_region_count(); _r++) {
            var _R = world_region(_r);
            if (!world_disc_region_found(_R.id)) continue;
            var _band = hud_threat_band(ui_worldmap_region_diff(_lv, _R.lmin, _R.lmax), _t);
            var _c = (_band >= 6) ? make_colour_rgb(120, 20, 60) : hud_threat_colour(_band);
            _col[_r] = 0xFF000000 | (colour_get_red(_c) << 16) | (colour_get_green(_c) << 8) | colour_get_blue(_c);
        }
        for (var _i = 0; _i < 256 * 256; _i++) buffer_poke(_M.danger_buf, _i * 4, buffer_u32, _col[world_region_at((_i & 255) * 8 + 4, (_i >> 8) * 8 + 4)]);
        _M.danger_dirty = true;
    }
    if (_M.danger_surf == -1 || !surface_exists(_M.danger_surf)) {
        var _had = (_M.danger_surf != -1);
        _M.danger_surf = surface_create(256, 256);
        if (!surface_exists(_M.danger_surf)) { _M.danger_surf = -1; return -1; }
        if (!_had) dev_count_create(DevRes.SURFACE, 256 * 256 * 4);
        _M.danger_dirty = true;
    }
    if (_M.danger_dirty) { buffer_set_surface(_M.danger_buf, _M.danger_surf, 0); _M.danger_dirty = false; }
    return _M.danger_surf;
}

function ui_worldmap__draw(_w, _x, _y) {
    var _M = _w.data;
    var _t0 = get_timer();
    var _ww = _w.ww, _wh = _w.wh, _z = _M.zoom;
    var _prefs = world_disc_prefs();
    var _f = _prefs.filters;
    var _h = hud_map_handles();
    var _sh = ui_theme_colour("shadow"), _tx = ui_theme_colour("text");
    var _fs = _prefs.fog_on ? hud_fog_surface(_M.fog, world_disc_mask(WMAPS_OVERWORLD)) : -1;
    var _ds = _f.danger ? ui_worldmap__danger(_M) : -1;
    var _c = _M.clip;
    _c[0] = _x; _c[1] = _y; _c[2] = _x + _ww; _c[3] = _y + _wh;
    ui__scissor_set(_c, 0);
    render_rect(_x, _y, _ww, _wh, c_black, 1);
    var _ox = floor(_x + _ww * 0.5 - _M.cx * _z), _oy = floor(_y + _wh * 0.5 - _M.cy * _z);
    var _spr = ui_worldmap__sprite();
    if (_spr >= 0) draw_sprite_ext(_spr, 0, _ox, _oy, _z, _z, 0, c_white, 1);
    else render_rect(_ox, _oy, UI_WMAP_SIZE * _z, UI_WMAP_SIZE * _z, c_fuchsia, 1);
    if (_fs != -1) draw_surface_ext(_fs, _ox, _oy, 2 * _z, 2 * _z, 0, c_white, 1);
    if (_ds != -1) draw_surface_ext(_ds, _ox, _oy, 2 * _z, 2 * _z, 0, c_white, 0.35);
    for (var _r = 0; _r < array_length(_M.regions); _r++) {
        var _R = _M.regions[_r];
        ui_text_draw_run(_R.run, floor(_ox + _R.x * _z - _R.run.w * 0.5), floor(_oy + _R.y * _z), _tx, 0.9, 0, 0, UiFx.OUTLINE, _sh);
    }
    var _k = _z / UI_WMAP_TILES_PX;                       // screen px per tile
    // route: dots every 5 px along the waypoints
    if (_M.route_state == 2) {
        var _carry = 0;
        var _col = ui_theme_colour("accent");
        for (var _s = 1; _s < _M.wp_n; _s++) {
            var _ax = _ox + _M.wp_x[_s - 1] * _k, _ay = _oy + _M.wp_y[_s - 1] * _k;
            var _bx = _ox + _M.wp_x[_s] * _k, _by = _oy + _M.wp_y[_s] * _k;
            var _len = point_distance(_ax, _ay, _bx, _by);
            while (_carry < _len) {
                var _t = _carry / _len;
                var _px = lerp(_ax, _bx, _t), _py = lerp(_ay, _by, _t);
                render_rect(_px - 2, _py - 2, 3, 3, _sh, 1);
                render_rect(_px - 1, _py - 1, 2, 2, _col, 1);
                _carry += 5;
            }
            _carry -= _len;
        }
    }
    var _P = world_disc_places();
    for (var _i = 0; _i < array_length(_P); _i++) {
        var _pl = _P[_i];
        var _ix = _ox + _pl.tx * _k, _iy = _oy + _pl.ty * _k;
        if (_ix < _x - 6 || _iy < _y - 6 || _ix > _x + _ww + 6 || _iy > _y + _wh + 6 || !world_disc_found(_pl.id)) continue;
        if (_pl.kind == "town" ? !_f.towns : ((_pl.kind == "shrine") ? !_f.shrines : !_f.pois)) continue;
        asset_draw(hud_map_place_icon(_pl, _h), _ix - 6, _iy - 6, false, c_white, 1, 1);
    }
    if (_f.shrines) {
        var _S = world_shrine_list();
        for (var _q = 0; _q < array_length(_S); _q++) {
            if (!_S[_q].test || _S[_q].map_id != WMAPS_OVERWORLD) continue;
            asset_draw(_S[_q].activated ? _h.shrine_on : _h.shrine_off, _ox + _S[_q].tx * _k - 6, _oy + _S[_q].ty * _k - 6, false, c_white, 1, 1);
        }
    }
    for (var _m = 0; _m < array_length(_M.marks); _m++) {
        var _mk = _M.marks[_m];
        if (!ui_worldmap__mark_shown(_M, _mk, _f)) continue;
        if (hud_marker_draw_area(_ox + _mk.x * _k, _oy + _mk.y * _k, (_mk[$ "r"] ?? 0) * _k)) continue;   // Step 57: search circle
        asset_draw(_mk.icon, _ox + _mk.x * _k - 6, _oy + _mk.y * _k - 6, false, _mk.tint, 1, 1);
    }
    if (_f.pins) {
        var _pins = world_pins();
        for (var _n = 0; _n < array_length(_pins); _n++) asset_draw(_h.pin[_pins[_n].c], _ox + _pins[_n].x * _k - 6, _oy + _pins[_n].y * _k - 11, false, c_white, 1, 1);
    }
    if (_M.sel != undefined) render_rect_outline(_ox + _M.sel.tx * _k - 8, _oy + _M.sel.ty * _k - 8, 16, 16, ui_theme_colour("focus"), 1);
    var _hx = _ox + _M.hero_x * _k, _hy = _oy + _M.hero_y * _k;
    render_rect_outline(_hx - 8, _hy - 8, 16, 16, c_white, 0.5 + 0.5 * abs(sin(current_time / 300)));
    asset_draw(_h.arrow[_M.hero_face], _hx - 6, _hy - 6, false, c_white, 1, 1);
    // crosshair for keys / pad
    if (_w.focused && input_device_active() == InputDevice.PAD) {
        var _midx = floor(_x + _ww * 0.5), _midy = floor(_y + _wh * 0.5);
        render_rect(_midx - 6, _midy, 13, 1, c_white, 0.8);
        render_rect(_midx, _midy - 6, 1, 13, c_white, 0.8);
    }
    if (_M.hover_run != undefined) {
        var _nx = clamp(render_mouse_gui_x() + 10, _x + 2, max(_x + 2, _x + _ww - _M.hover_run.w - 6));
        var _ny = clamp(render_mouse_gui_y() + 10, _y + 2, max(_y + 2, _y + _wh - 18));
        render_rect(_nx - 3, _ny - 2, _M.hover_run.w + 6, font_line_h(FontSize.BODY) + 4, c_black, 0.75);
        ui_text_draw_run(_M.hover_run, _nx, _ny, _tx, 1);
    }
    if (_M.legend) ui_worldmap__draw_legend(_M, _x + 6, _y + 6, _h);
    if (_M.hint_run != undefined) {
        var _hh = _M.hint_run.lines * font_line_h(FontSize.BODY);
        render_rect(_x, _y + _wh - _hh - 6, _ww, _hh + 6, c_black, 0.65);
        ui_text_draw_run(_M.hint_run, _x + 6, _y + _wh - _hh - 3, ui_theme_colour("muted"), 1);
    }
    ui_worldmap__corners(_x, _y, _ww, _wh, _h.corner);
    ui__scissor_reset();
    var _U = global.__uiwmap;
    _U.frame_us = get_timer() - _t0;
    _U.frame_avg = lerp(_U.frame_avg, _U.frame_us, 0.1);
}

function ui_worldmap__draw_legend(_M, _x, _y, _h) {
    var _icons = [_h.arrow[ActorFacing.UP], _h.town[3], _h.shrine_on, _h.shrine_off, _h.dungeon, _h.cave, _h.camp, _h.ruin];
    var _row = max(13, font_line_h(FontSize.BODY) + 1);
    var _n = array_length(_M.legend_runs);
    var _w = 0;
    for (var _i = 0; _i < _n; _i++) _w = max(_w, _M.legend_runs[_i].w);
    ui_nine_draw("panel_glass", "base", _x, _y, _w + 26, _n * _row + 8, 0.95);
    for (var _j = 0; _j < _n; _j++) {
        asset_draw(_icons[_j], _x + 5, _y + 4 + _j * _row, false, c_white, 1, 1);
        ui_text_draw_run(_M.legend_runs[_j], _x + 21, _y + 4 + _j * _row, ui_theme_colour("text"), 1);
    }
}

/// The gilded corner ornament, mirrored into the four corners.
function ui_worldmap__corners(_x, _y, _w, _h, _frame) {
    var _p = global.__ui.part;
    if (_frame < 0 || asset_frame_part(_frame, _p) != 0) return;
    draw_sprite_part_ext(_p[0], 0, _p[1], _p[2], _p[3], _p[4], _x, _y, 1, 1, c_white, 1);
    draw_sprite_part_ext(_p[0], 0, _p[1], _p[2], _p[3], _p[4], _x + _w, _y, -1, 1, c_white, 1);
    draw_sprite_part_ext(_p[0], 0, _p[1], _p[2], _p[3], _p[4], _x, _y + _h, 1, -1, c_white, 1);
    draw_sprite_part_ext(_p[0], 0, _p[1], _p[2], _p[3], _p[4], _x + _w, _y + _h, -1, -1, c_white, 1);
}
