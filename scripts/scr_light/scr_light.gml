// scr_light (IDE folder Time) — the LIGHTING render pass (replaces the Step 03 stub): ambient colour from a keyframed
// day curve (sunrise / sunset of the season), moon and weather, constant indoor darkness, budgeted point lights drawn
// additively with banded radial masks into a half-resolution light surface that is then multiplied over the scene,
// plus the fog tint and the lightning flash. Owner: Step 12. Docs: docs/systems/time_weather.md; data: lighting.json.
// Dependency rule: may call util_, log_, assert_, data_, render_, cam_, clock_, weather_, bld_ (lights, interiors,
// tracked point), world_ (focus, indoor map), dev_.
//
// Frame flow: light_update (Step, after weather_update) computes the ambient, the indoor fade and the list of lights
// to draw (no allocation); light__pass (Draw, LIGHTING) only draws. In full daylight with nothing else to show the pass
// is skipped (ambient >= `day_skip` on every channel, outdoors, no fog, no flash).
//
// Lights: the registry holds static and dynamic lights (torches, campfires, `light add`, spells later), each with an
// owner. Structure lights (windows, lamps, hearths, torches of Step 09 structures) are read every frame from the
// structure registry's per-chunk lists (bld_lights_in_rect), so they follow chunk residency without copies.

enum LightCond { ALWAYS, NIGHT, INDOOR }

#macro LIGHT_CAP        256         // registry slots
#macro LIGHT_CAND_CAP   1024        // candidates per frame (index packed into 10 bits of the sort key)
#macro LIGHT_MARGIN     128         // px around the view searched for lights (largest radius drawn fully)
#macro LIGHT_OWNER      "light"

/// @function light_init()
/// @description Reads lighting.json, builds the light masks (runtime, banded), registers the passes and overlay.
function light_init() {
    var _doc = data_load_json("data/lighting.json");
    if (!is_struct(_doc)) {
        log_error("light", "data/lighting.json :: - :: - :: missing or invalid - built-in defaults used");
        _doc = {};
    }
    global.__light = {
        k_at: [], k_off: [], k_r: [], k_g: [], k_b: [], k_n: 0, k_abs: array_create(4, undefined), k_ord: array_create(4, undefined),
        lum_night: 50,
        indoor_r: 160, indoor_g: 145, indoor_b: 130, indoor_fade: 0.4,
        wmult: array_create(WeatherState.COUNT, 1),
        moon_bonus: 0.35, moon_r: 150, moon_g: 165, moon_b: 210,
        sdiv: 2, budget: 32, mask_size: [32, 64, 128], mask_spr: [-1, -1, -1], bands: 8, day_skip: 250,
        types: {}, fog_r: 175, fog_g: 180, fog_b: 190, fog_alpha: 0.35,
        // registry (SoA)
        l_alive: array_create(LIGHT_CAP, false), l_owner: array_create(LIGHT_CAP, ""), l_x: array_create(LIGHT_CAP, 0),
        l_y: array_create(LIGHT_CAP, 0), l_r: array_create(LIGHT_CAP, 32), l_col: array_create(LIGHT_CAP, c_white),
        l_int: array_create(LIGHT_CAP, 1), l_flick: array_create(LIGHT_CAP, 0), l_cond: array_create(LIGHT_CAP, 0),
        l_prio: array_create(LIGHT_CAP, 0), l_on: array_create(LIGHT_CAP, true), l_hash: array_create(LIGHT_CAP, 0),
        n_hi: 0, count: 0, free: [],
        // per-frame candidates and the drawn subset
        c_x: array_create(LIGHT_CAND_CAP, 0), c_y: array_create(LIGHT_CAND_CAP, 0), c_r: array_create(LIGHT_CAND_CAP, 0),
        c_col: array_create(LIGHT_CAND_CAP, 0), c_a: array_create(LIGHT_CAND_CAP, 0), c_prio: array_create(LIGHT_CAND_CAP, 0),
        c_n: 0, d_idx: array_create(LIGHT_CAND_CAP, 0), d_n: 0, mark: array_create(LIGHT_CAND_CAP, -1), mark_t: 0, culled: 0, sortl: -1, bl_out: array_create(256, undefined),
        // state
        surf: -1, sw: VIEW_W, sh: VIEW_H, surf_made: 0,
        amb_r: 255, amb_g: 255, amb_b: 255, out_r: 255, out_g: 255, out_b: 255, night_f: 0,
        indoor_f: 0, indoor_on: false, indoor_uid: -1, fog_a: 0, flash_a: 0, active: false, skip: true, t: 0, debug: false,
        vx: 0, vy: 0, update_us: 0, draw_us: 0, max_draw_us: 0, dev_n: 0
    };
    var _G = global.__light;
    light__read_cfg(_G, _doc);
    _G.sw = max(1, VIEW_W div _G.sdiv);
    _G.sh = max(1, VIEW_H div _G.sdiv);
    _G.sortl = ds_list_create();
    dev_count_create(DevRes.DS, 0);
    for (var _m = 0; _m < 3; _m++) _G.mask_spr[_m] = light__make_mask(_G.mask_size[_m], _G.bands);
    render_register(RenderPass.LIGHTING, LIGHT_OWNER, light__pass, 0);
    render_register(RenderPass.WORLD_UI, LIGHT_OWNER, light__debug_draw, 50);
    dev_overlay_add_section("light", light__overlay_lines);
    log_info("light", "init: surface " + string(_G.sw) + "x" + string(_G.sh) + ", budget " + string(_G.budget) + " lights, masks "
        + string(_G.mask_size[0]) + "/" + string(_G.mask_size[1]) + "/" + string(_G.mask_size[2]) + " px, " + string(_G.bands) + " bands");
}

/// @function light_shutdown()
/// @description Frees the light surface, the mask sprites and the sort list.
function light_shutdown() {
    if (!variable_global_exists("__light") || global.__light == undefined) return;
    var _G = global.__light;
    render_unregister_owner(LIGHT_OWNER);
    if (_G.surf != -1) {
        if (surface_exists(_G.surf)) surface_free(_G.surf);
        dev_count_destroy(DevRes.SURFACE, _G.sw * _G.sh * 4);
        _G.surf = -1;
    }
    for (var _m = 0; _m < 3; _m++) {
        if (_G.mask_spr[_m] != -1 && sprite_exists(_G.mask_spr[_m])) {
            sprite_delete(_G.mask_spr[_m]);
            dev_count_destroy(DevRes.SPRITE, _G.mask_size[_m] * _G.mask_size[_m] * 4);
        }
        _G.mask_spr[_m] = -1;
    }
    if (_G.sortl != -1) { ds_list_destroy(_G.sortl); dev_count_destroy(DevRes.DS, 0); _G.sortl = -1; }
    global.__light = undefined;
}

/// Reads lighting.json (docs/schemas/lighting.md); every field falls back to its default.
function light__read_cfg(_G, _doc) {
    var _keys = data_get(_doc, "ambient", []);
    if (is_array(_keys)) {
        for (var _i = 0; _i < array_length(_keys); _i++) {
            var _k = _keys[_i];
            var _col = data_get(_k, "colour", undefined);
            if (!is_struct(_k) || !is_array(_col) || array_length(_col) != 3) continue;
            array_push(_G.k_at, (data_get(_k, "at", "sunrise") == "sunset") ? 1 : 0);
            array_push(_G.k_off, data_get(_k, "offset", 0));
            array_push(_G.k_r, clamp(_col[0], 0, 255));
            array_push(_G.k_g, clamp(_col[1], 0, 255));
            array_push(_G.k_b, clamp(_col[2], 0, 255));
        }
    }
    _G.k_n = array_length(_G.k_at);
    if (_G.k_n < 2) {
        log_warn("light", "lighting.json ambient: fewer than 2 keys - constant daylight");
        _G.k_at = [0, 1]; _G.k_off = [0, 0]; _G.k_r = [255, 255]; _G.k_g = [255, 255]; _G.k_b = [255, 255]; _G.k_n = 2;
    }
    var _lmin = 255;
    for (var _j = 0; _j < _G.k_n; _j++) _lmin = min(_lmin, (_G.k_r[_j] + _G.k_g[_j] + _G.k_b[_j]) / 3);
    _G.lum_night = min(_lmin, 250);
    // per season: absolute key minutes and their ascending order (sunrise / sunset differ per season)
    for (var _s = 0; _s < 4; _s++) {
        var _abs = array_create(_G.k_n, 0);
        var _ord = array_create(_G.k_n, 0);
        for (var _q = 0; _q < _G.k_n; _q++) {
            _abs[_q] = ((_G.k_at[_q] == 0) ? clock_dawn_min(_s) : clock_dusk_min(_s)) + _G.k_off[_q];
            _ord[_q] = _q;
        }
        for (var _a = 1; _a < _G.k_n; _a++) {      // insertion sort by absolute minute (a handful of keys)
            var _v = _ord[_a];
            var _p = _a;
            while (_p > 0 && _abs[_ord[_p - 1]] > _abs[_v]) { _ord[_p] = _ord[_p - 1]; _p -= 1; }
            _ord[_p] = _v;
        }
        _G.k_abs[_s] = _abs;
        _G.k_ord[_s] = _ord;
    }
    var _ic = data_get(_doc, "indoor_colour", [160, 145, 130]);
    if (is_array(_ic) && array_length(_ic) == 3) { _G.indoor_r = _ic[0]; _G.indoor_g = _ic[1]; _G.indoor_b = _ic[2]; }
    _G.indoor_fade = max(0.01, data_get(_doc, "indoor_fade_s", 0.4));
    var _wm = data_get(_doc, "weather_mult", {});
    for (var _w = 0; _w < WeatherState.COUNT; _w++) _G.wmult[_w] = clamp(data_get(_wm, weather_state_name(_w), 1), 0, 1);
    var _mo = data_get(_doc, "moon", {});
    _G.moon_bonus = clamp(data_get(_mo, "bonus", 0.35), 0, 1);
    var _mc = data_get(_mo, "colour", [150, 165, 210]);
    if (is_array(_mc) && array_length(_mc) == 3) { _G.moon_r = _mc[0]; _G.moon_g = _mc[1]; _G.moon_b = _mc[2]; }
    _G.sdiv = clamp(floor(data_get(_doc, "surface_div", 2)), 1, 4);
    _G.budget = clamp(floor(data_get(_doc, "budget", 32)), 1, 256);
    var _ms = data_get(_doc, "masks", [32, 64, 128]);
    if (is_array(_ms) && array_length(_ms) == 3) for (var _m = 0; _m < 3; _m++) _G.mask_size[_m] = clamp(floor(_ms[_m]), 8, 256);
    _G.bands = clamp(floor(data_get(_doc, "bands", 8)), 2, 16);
    _G.day_skip = clamp(data_get(_doc, "day_skip", 250), 0, 256);
    var _ty = data_get(_doc, "types", {});
    var _tn = is_struct(_ty) ? variable_struct_get_names(_ty) : [];
    for (var _t = 0; _t < array_length(_tn); _t++) {
        var _row = _ty[$ _tn[_t]];
        var _cn = data_get(_row, "cond", "always");
        _G.types[$ _tn[_t]] = { cond: (_cn == "night") ? LightCond.NIGHT : ((_cn == "indoor") ? LightCond.INDOOR : LightCond.ALWAYS),
            intensity: clamp(data_get(_row, "intensity", 1), 0, 2), prio: clamp(floor(data_get(_row, "priority", 0)), 0, 15) };
    }
    var _fg = data_get(_doc, "fog", {});
    var _fc = data_get(_fg, "colour", [175, 180, 190]);
    if (is_array(_fc) && array_length(_fc) == 3) { _G.fog_r = _fc[0]; _G.fog_g = _fc[1]; _G.fog_b = _fc[2]; }
    _G.fog_alpha = clamp(data_get(_fg, "alpha", 0.35), 0, 1);
}

/// Banded radial mask (grey on black, alpha 1): `bands` flat rings, value (1 - band/bands)^1.6 -> pixel-art light.
/// Built once at init from a buffer (decision: runtime masks instead of an art set: exact sizes, no manifest, tunable).
function light__make_mask(_s, _bands) {
    var _buf = buffer_create(_s * _s * 4, buffer_fixed, 1);
    var _h = _s * 0.5;
    for (var _y = 0; _y < _s; _y++) {
        for (var _x = 0; _x < _s; _x++) {
            var _d = point_distance(_x + 0.5, _y + 0.5, _h, _h) / _h;
            var _v = 0;
            if (_d < 1) _v = round(power(1 - floor(_d * _bands) / _bands, 1.6) * 255);
            buffer_poke(_buf, (_y * _s + _x) * 4, buffer_u32, (255 << 24) | (_v << 16) | (_v << 8) | _v);
        }
    }
    var _spr = -1;
    var _surf = surface_create(_s, _s);
    if (surface_exists(_surf)) {
        buffer_set_surface(_buf, _surf, 0);
        _spr = sprite_create_from_surface(_surf, 0, 0, _s, _s, false, false, _s div 2, _s div 2);
        surface_free(_surf);
        if (_spr != -1) dev_count_create(DevRes.SPRITE, _s * _s * 4);
    }
    buffer_delete(_buf);
    if (_spr == -1) log_warn("light", "light mask " + string(_s) + " px could not be created - lights of that size skipped");
    return _spr;
}

// =====================================================================================
// Registry
// =====================================================================================

/// @function light_add(owner, x, y, radius, colour, [intensity], [flicker], [cond], [priority])
/// @description Adds a static or dynamic light (world px). cond = LightCond.ALWAYS / NIGHT / INDOOR. Higher priority is
///              drawn first when over budget, then nearest to the camera. Flicker 0..1 (deterministic, no RNG).
/// @returns {Real} Light id, or -1 if the registry is full (LIGHT_CAP)
function light_add(_owner, _x, _y, _radius, _colour, _intensity = 1, _flicker = 0, _cond = LightCond.ALWAYS, _priority = 0) {
    var _G = global.__light;
    var _id = array_pop(_G.free);
    if (_id == undefined) {
        if (_G.n_hi >= LIGHT_CAP) {
            log_once("light_full", LogLevel.WARN, "light", "light registry full (" + string(LIGHT_CAP) + ") - light not added");
            return -1;
        }
        _id = _G.n_hi;
        _G.n_hi += 1;
    }
    _G.l_alive[_id] = true;
    _G.l_owner[_id] = string(_owner);
    _G.l_x[_id] = _x;
    _G.l_y[_id] = _y;
    _G.l_r[_id] = max(1, _radius);
    _G.l_col[_id] = _colour;
    _G.l_int[_id] = clamp(_intensity, 0, 2);
    _G.l_flick[_id] = clamp(_flicker, 0, 1);
    _G.l_cond[_id] = _cond;
    _G.l_prio[_id] = clamp(floor(_priority), 0, 15);
    _G.l_on[_id] = true;
    _G.l_hash[_id] = (rng_hash(floor(_x), floor(_y), 0x11C7) & 1023) * (2 * pi / 1024);
    _G.count += 1;
    return _id;
}

/// @function light_remove(id)
/// @returns {Bool}
function light_remove(_id) {
    var _G = global.__light;
    if (_id < 0 || _id >= _G.n_hi || !_G.l_alive[_id]) return false;
    _G.l_alive[_id] = false;
    _G.l_owner[_id] = "";
    array_push(_G.free, _id);
    _G.count -= 1;
    return true;
}

/// @function light_remove_owner(owner)
/// @returns {Real} Lights removed
function light_remove_owner(_owner) {
    var _G = global.__light;
    var _o = string(_owner);
    var _n = 0;
    for (var _i = 0; _i < _G.n_hi; _i++) if (_G.l_alive[_i] && _G.l_owner[_i] == _o) { light_remove(_i); _n += 1; }
    return _n;
}

/// @function light_move(id, x, y)
function light_move(_id, _x, _y) {
    var _G = global.__light;
    if (_id < 0 || _id >= _G.n_hi || !_G.l_alive[_id]) return;
    _G.l_x[_id] = _x;
    _G.l_y[_id] = _y;
}

/// @function light_set_enabled(id, on)
function light_set_enabled(_id, _on) {
    var _G = global.__light;
    if (_id >= 0 && _id < _G.n_hi && _G.l_alive[_id]) _G.l_on[_id] = _on;
}

/// @function light_count()
/// @returns {Real} Registry lights alive (structure lights not counted)
function light_count() { return global.__light.count; }

// =====================================================================================
// Per frame (Step): ambient, indoor fade, candidate list, budget
// =====================================================================================

/// Ambient day curve at minute m (float) for season s -> writes _G.amb_r/g/b.
function light__curve(_G, _m, _s) {
    var _abs = _G.k_abs[_s];
    var _ord = _G.k_ord[_s];
    var _n = _G.k_n;
    var _ia = _ord[_n - 1], _ib = _ord[0];
    var _ta = _abs[_ia] - CLOCK_DAY, _tb = _abs[_ib];
    if (_m >= _abs[_ord[_n - 1]]) { _ta = _abs[_ia]; _tb = _abs[_ib] + CLOCK_DAY; }
    else {
        for (var _k = 0; _k < _n; _k++) {
            if (_abs[_ord[_k]] > _m) {
                _ib = _ord[_k];
                _tb = _abs[_ib];
                if (_k > 0) { _ia = _ord[_k - 1]; _ta = _abs[_ia]; }
                break;
            }
        }
    }
    var _f = (_tb > _ta) ? clamp((_m - _ta) / (_tb - _ta), 0, 1) : 0;
    _G.amb_r = lerp(_G.k_r[_ia], _G.k_r[_ib], _f);
    _G.amb_g = lerp(_G.k_g[_ia], _G.k_g[_ib], _f);
    _G.amb_b = lerp(_G.k_b[_ia], _G.k_b[_ib], _f);
}

/// @function light_update(live)
/// @description obj_game Step (after weather_update). live = a map scene is shown (MAP_DEMO, WORLD_DEMO, PLAYING,
///              PAUSED); otherwise the pass draws nothing (test scenes stay unlit). No allocation.
function light_update(_live) {
    var _G = global.__light;
    if (_G == undefined) return;
    var _t0 = get_timer();
    _G.active = _live;
    _G.t += DT;
    // outdoor ambient: day curve -> moon at night -> weather
    light__curve(_G, clock_minute_f(), clock_season());
    var _lum = (_G.amb_r + _G.amb_g + _G.amb_b) / 3;
    _G.night_f = clamp((255 - _lum) / max(1, 255 - _G.lum_night), 0, 1);
    var _moon = _G.moon_bonus * clock_moon_light() * _G.night_f;
    var _r = lerp(_G.amb_r, _G.moon_r, _moon), _g = lerp(_G.amb_g, _G.moon_g, _moon), _b = lerp(_G.amb_b, _G.moon_b, _moon);
    var _W = weather_displayed();
    var _wm = lerp(1, _G.wmult[_W.state], _W.i_cur) * lerp(1, _G.wmult[_W.prev], _W.i_prev);
    _G.out_r = _r * _wm; _G.out_g = _g * _wm; _G.out_b = _b * _wm;
    // indoors: an indoor map, or the tracked point inside a structure's interior mask
    var _uid = -1;
    var _ind = false;
    if (world_loaded() && world_maps_active()) {
        _ind = world_maps_is_indoor();
        _uid = bld_interior_uid(floor(world_focus_x() / TILE), floor(world_focus_y() / TILE));
    } else if (bld_tracked_on()) {
        _uid = bld_interior_uid(floor(bld_tracked_x() / TILE), floor(bld_tracked_y() / TILE));
    }
    _G.indoor_uid = _uid;
    _G.indoor_on = _ind || _uid != -1;
    _G.indoor_f = clamp(_G.indoor_f + (_G.indoor_on ? 1 : -1) * DT / _G.indoor_fade, 0, 1);
    var _f = _G.indoor_f;
    _G.amb_r = lerp(_G.out_r, _G.indoor_r, _f);
    _G.amb_g = lerp(_G.out_g, _G.indoor_g, _f);
    _G.amb_b = lerp(_G.out_b, _G.indoor_b, _f);
    // fog tint + lightning (outdoors only)
    var _fog = 0;
    if (_W.state == WeatherState.FOG) _fog += _W.i_cur;
    if (_W.prev == WeatherState.FOG) _fog += _W.i_prev;
    _G.fog_a = _G.fog_alpha * min(1, _fog) * (1 - _f) * (_W.outdoors ? 1 : 0);
    _G.flash_a = weather_flash() * (1 - _f);
    _G.skip = !_live || (_f <= 0 && _G.fog_a <= 0 && _G.flash_a <= 0
        && _G.amb_r >= _G.day_skip && _G.amb_g >= _G.day_skip && _G.amb_b >= _G.day_skip && !_G.debug);
    _G.c_n = 0;
    _G.d_n = 0;
    _G.culled = 0;
    if (!_G.skip) {
        _G.vx = cam_view_x();
        _G.vy = cam_view_y();
        light__gather(_G, _G.vx, _G.vy);
        light__select(_G);
    }
    _G.update_us = get_timer() - _t0;
}

/// Adds one candidate if its circle touches the view. a = final intensity.
function light__cand(_G, _x, _y, _r, _col, _a, _prio, _vx, _vy) {
    if (_a <= 0.01 || _G.c_n >= LIGHT_CAND_CAP) return;
    if (_x + _r < _vx || _x - _r > _vx + VIEW_W || _y + _r < _vy || _y - _r > _vy + VIEW_H) return;
    var _n = _G.c_n;
    _G.c_x[_n] = _x; _G.c_y[_n] = _y; _G.c_r[_n] = _r; _G.c_col[_n] = _col; _G.c_a[_n] = _a; _G.c_prio[_n] = _prio;
    _G.c_n = _n + 1;
}

/// Deterministic flicker factor in [1 - flicker, 1] (two sines of time + a position phase; no RNG).
function light__flicker(_G, _fl, _h) {
    if (_fl <= 0) return 1;
    return 1 - _fl * (0.5 + 0.3 * sin(_G.t * 8 + _h) + 0.2 * sin(_G.t * 19.3 + 2.1 * _h));
}

/// Weight of an enable condition now (night fades in with the dark; indoor follows the indoor fade).
function light__cond_w(_G, _cond) {
    if (_cond == LightCond.NIGHT) return _G.night_f;
    if (_cond == LightCond.INDOOR) return _G.indoor_f;
    return 1;
}

/// Candidates: registry lights + structure lights around the view.
function light__gather(_G, _vx, _vy) {
    for (var _i = 0; _i < _G.n_hi; _i++) {
        if (!_G.l_alive[_i] || !_G.l_on[_i]) continue;
        var _w = light__cond_w(_G, _G.l_cond[_i]);
        if (_w <= 0) continue;
        light__cand(_G, _G.l_x[_i], _G.l_y[_i], _G.l_r[_i], _G.l_col[_i],
            _G.l_int[_i] * _w * light__flicker(_G, _G.l_flick[_i], _G.l_hash[_i]), _G.l_prio[_i], _vx, _vy);
    }
    var _out = _G.bl_out;
    var _k = bld_lights_in_rect(_vx - LIGHT_MARGIN, _vy - LIGHT_MARGIN, _vx + VIEW_W + LIGHT_MARGIN, _vy + VIEW_H + LIGHT_MARGIN, _out);
    for (var _j = 0; _j < _k; _j++) {
        var _l = _out[_j];
        var _T = _G.types[$ _l.type];
        var _cond = (_T == undefined) ? LightCond.NIGHT : _T.cond;
        if (_cond == LightCond.INDOOR && _l.uid != _G.indoor_uid) continue;     // a hearth lights only the house you are in
        var _w2 = light__cond_w(_G, _cond);
        if (_w2 <= 0) continue;
        var _h = ((floor(_l.px) * 73856093) ^ (floor(_l.py) * 19349663)) & 1023;
        light__cand(_G, _l.px, _l.py, _l.radius, _l.colour, ((_T == undefined) ? 1 : _T.intensity) * _w2
            * light__flicker(_G, _l.flicker, _h * (2 * pi / 1024)), (_T == undefined) ? 1 : _T.prio, _vx, _vy);
    }
}

/// Budget: all candidates when within `budget`, else the first `budget` by priority (high first) then distance to the
/// view centre (native ds_list sort of packed integer keys: (15 - prio) * 2^40 + dist² * 1024 + index).
function light__select(_G) {
    var _n = _G.c_n;
    if (_n <= _G.budget) {
        for (var _i = 0; _i < _n; _i++) _G.d_idx[_i] = _i;
        _G.d_n = _n;
        _G.culled = 0;
        return;
    }
    var _L = _G.sortl;
    ds_list_clear(_L);
    var _cx = _G.vx + VIEW_W * 0.5, _cy = _G.vy + VIEW_H * 0.5;
    for (var _j = 0; _j < _n; _j++) {
        var _dx = _G.c_x[_j] - _cx, _dy = _G.c_y[_j] - _cy;
        var _d2 = min(floor(_dx * _dx + _dy * _dy), 1073741823);
        ds_list_add(_L, (15 - _G.c_prio[_j]) * 1099511627776 + _d2 * 1024 + _j);
    }
    ds_list_sort(_L, true);
    for (var _k = 0; _k < _G.budget; _k++) _G.d_idx[_k] = ds_list_find_value(_L, _k) & 1023;
    _G.d_n = _G.budget;
    _G.culled = _n - _G.budget;
}

// =====================================================================================
// Draw (LIGHTING pass) + debug
// =====================================================================================

/// LIGHTING pass: light surface (ambient + additive lights) -> fog tint -> multiply over the scene -> lightning flash.
function light__pass() {
    var _G = global.__light;
    if (_G == undefined || !_G.active || _G.skip) return;
    var _t0 = get_timer();
    if (!surface_exists(_G.surf)) {
        if (_G.surf != -1) dev_count_destroy(DevRes.SURFACE, _G.sw * _G.sh * 4);     // lost (window / device change)
        _G.surf = surface_create(_G.sw, _G.sh);
        if (!surface_exists(_G.surf)) { _G.surf = -1; return; }
        dev_count_create(DevRes.SURFACE, _G.sw * _G.sh * 4);
        _G.surf_made += 1;
    }
    var _vx = cam_view_x(), _vy = cam_view_y();
    var _dv = _G.sdiv;
    gpu_push_state();
    gpu_set_tex_filter(false);
    surface_set_target(_G.surf);
    draw_clear(make_colour_rgb(_G.amb_r, _G.amb_g, _G.amb_b));
    gpu_set_blendmode(bm_add);
    for (var _i = 0; _i < _G.d_n; _i++) {
        var _c = _G.d_idx[_i];
        var _diam = 2 * _G.c_r[_c] / _dv;                    // diameter in light-surface pixels
        var _m = (_diam <= _G.mask_size[0]) ? 0 : ((_diam <= _G.mask_size[1]) ? 1 : 2);
        var _spr = _G.mask_spr[_m];
        if (_spr == -1) continue;
        var _sc = _diam / _G.mask_size[_m];
        draw_sprite_ext(_spr, 0, floor((_G.c_x[_c] - _vx) / _dv), floor((_G.c_y[_c] - _vy) / _dv), _sc, _sc, 0, _G.c_col[_c], min(1, _G.c_a[_c]));
    }
    gpu_set_blendmode(bm_normal);
    surface_reset_target();
    if (_G.fog_a > 0) render_rect(_vx, _vy, VIEW_W, VIEW_H, make_colour_rgb(_G.fog_r, _G.fog_g, _G.fog_b), _G.fog_a);
    gpu_set_blendmode_ext(bm_dest_colour, bm_zero);
    draw_surface_ext(_G.surf, _vx, _vy, _dv, _dv, 0, c_white, 1);
    if (_G.flash_a > 0) {
        gpu_set_blendmode(bm_add);
        render_rect(_vx, _vy, VIEW_W, VIEW_H, c_white, _G.flash_a);
    }
    gpu_pop_state();
    _G.draw_us = get_timer() - _t0;
    _G.max_draw_us = max(_G.max_draw_us * 0.999, _G.draw_us);
}

/// WORLD_UI pass (`light debug`): drawn lights green, culled candidates red, the budget line in the overlay.
function light__debug_draw() {
    var _G = global.__light;
    if (_G == undefined || !_G.debug || !_G.active) return;
    var _col = draw_get_colour();
    var _alpha = draw_get_alpha();
    draw_set_alpha(0.8);
    _G.mark_t += 1;
    var _stamp = _G.mark_t;
    for (var _i = 0; _i < _G.d_n; _i++) _G.mark[_G.d_idx[_i]] = _stamp;
    for (var _c = 0; _c < _G.c_n; _c++) {
        var _on = (_G.mark[_c] == _stamp);
        draw_set_colour(_on ? c_lime : c_red);
        draw_circle(_G.c_x[_c], _G.c_y[_c], _G.c_r[_c], true);
        render_rect(_G.c_x[_c] - 1, _G.c_y[_c] - 1, 3, 3, _on ? c_lime : c_red, 1);
    }
    draw_set_colour(_col);
    draw_set_alpha(_alpha);
}

/// F3 overlay section (4 Hz).
function light__overlay_lines(_L, _C) {
    if (!variable_global_exists("__light") || global.__light == undefined) return;
    var _G = global.__light;
    var _ms = (_G.update_us + _G.draw_us) / 1000;
    array_push(_L, "light: " + (_G.skip ? "skipped (day)" : "drawn " + string(_G.d_n) + "/" + string(_G.budget) + ", culled " + string(_G.culled))
        + " | ambient " + string(round(_G.amb_r)) + "," + string(round(_G.amb_g)) + "," + string(round(_G.amb_b))
        + " | indoor " + string_format(_G.indoor_f, 1, 2) + " | moon " + string(clock_moon_phase()) + "/" + string(clock_moon_phases())
        + " | " + string_format(_ms, 1, 3) + " ms (max draw " + string_format(_G.max_draw_us / 1000, 1, 3) + ")");
    array_push(_C, (_G.culled > 0 || _ms > 1.2) ? c_yellow : c_white);
}

// =====================================================================================
// Queries / dev
// =====================================================================================

/// @function light_ambient()
/// @returns {Real} Ambient colour now (indoor fade and weather applied)
function light_ambient() { var _G = global.__light; return make_colour_rgb(_G.amb_r, _G.amb_g, _G.amb_b); }

/// @function light_indoor()
/// @returns {Real} 0..1 indoor fade (1 = constant indoor ambient)
function light_indoor() { var _G = global.__light; return (_G == undefined) ? 0 : _G.indoor_f; }

/// @function light_night()
/// @returns {Real} 0 day .. 1 full night (from the ambient curve)
function light_night() { return global.__light.night_f; }

/// @function light_set_debug(on)
function light_set_debug(_on) { global.__light.debug = _on; }

/// @function light_debug()
/// @returns {Bool}
function light_debug() { return global.__light.debug; }

/// @function light_stats()
/// @returns {Struct} Module record (shared, read-only): c_n, d_n, culled, budget, update_us, draw_us, skip, surf_made
function light_stats() { return global.__light; }

/// @function light_budget()
/// @returns {Real} Lights drawn per frame at most
function light_budget() { return global.__light.budget; }
