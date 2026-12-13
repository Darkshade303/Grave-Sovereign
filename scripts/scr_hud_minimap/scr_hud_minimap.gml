// scr_hud_minimap (IDE folder UI) — Step 36: the HUD minimap (prefix hud_minimap_ / hud_marker_ / hud_threat_).
// North-up, zoom minimap.zoom_levels (px per tile, actions minimap_zoom_in / out). Terrain = one 32x32 texture per chunk
// (1 px per tile, the art's average terrain colours; solid objects darker), built when a revealed chunk is first shown:
// <= 1 per frame, LRU of minimap.cache_chunks, rebuilt after a surface loss, a tile change or a season change. The block
// mask of the map is drawn over it as one scaled fog texture (unrevealed = black). Icons: places, pins, provider
// markers, enemies (one spatial query every minimap.query_s, tinted by level difference), minions, the hero arrow.
// Budget: <= 0.5 ms per frame; no per-frame allocation. Docs: docs/systems/worldmap.md.

#macro MINIMAP_ENEMY_CAP  48
#macro MINIMAP_INSET      3                   // frame border inside the HUD rect
#macro MINIMAP_TEX_BYTES  4096                // 32 x 32 BGRA

/// @function hud_minimap_init()
/// @description Boot, after hud_init, world_disc_init and actor_init.
function hud_minimap_init() {
    var _cap = max(9, floor(data_bal("minimap.cache_chunks", 64)));
    global.__minimap = {
        zooms: data_bal("minimap.zoom_levels", [0.5, 1, 2]), enemy_r: data_bal("minimap.enemy_radius_tiles", 18),
        query_s: data_bal("minimap.query_s", 0.25), threat: data_bal("worldmap.threat_diffs", [-5, -1, 2, 5, 10, 15]),
        cap: _cap, map: undefined, slot_of: [], s_ci: array_create(_cap, -1), s_surf: array_create(_cap, -1),
        s_ver: array_create(_cap, -1), s_epoch: array_create(_cap, -1), s_used: array_create(_cap, 0), s_n: 0,
        scratch: buffer_create(MINIMAP_TEX_BYTES, buffer_fixed, 1),
        fog: { surf: -1, mask: undefined, ver: -1 },
        t: 1000, e_n: 0, e_x: array_create(MINIMAP_ENEMY_CAP, 0), e_y: array_create(MINIMAP_ENEMY_CAP, 0),
        e_band: array_create(MINIMAP_ENEMY_CAP, 0), out: array_create(MINIMAP_ENEMY_CAP, undefined),
        providers: [], provider_ids: [], markers: [],
        band_col: [make_colour_rgb(128, 122, 137), make_colour_rgb(98, 190, 84), c_white, make_colour_rgb(240, 214, 70),
                   make_colour_rgb(236, 134, 40), make_colour_rgb(220, 52, 52), c_white],
        lut: array_create(512, 0), lut_epoch: -1,       // texture pixel per terrain id: [0..255] open, [256..511] solid object
        h: undefined, clip: [0, 0, 0, 0], frame: 0, builds: 0, evictions: 0, queries: 0, us: 0, us_avg: 0
    };
    dev_count_create(DevRes.BUFFER, MINIMAP_TEX_BYTES);
}

/// @function hud_minimap_shutdown()
function hud_minimap_shutdown() {
    if (!variable_global_exists("__minimap") || global.__minimap == undefined) return;
    var _m = global.__minimap;
    hud_minimap_drop();
    if (buffer_exists(_m.scratch)) { buffer_delete(_m.scratch); dev_count_destroy(DevRes.BUFFER, MINIMAP_TEX_BYTES); }
    global.__minimap = undefined;
}

/// @function hud_minimap_drop()
/// @description Frees every minimap surface (map change, shutdown, dev surface-loss test).
function hud_minimap_drop() {
    var _m = global.__minimap;
    for (var _i = 0; _i < _m.cap; _i++) {
        if (_m.s_surf[_i] != -1) {
            if (surface_exists(_m.s_surf[_i])) surface_free(_m.s_surf[_i]);
            dev_count_destroy(DevRes.SURFACE, MINIMAP_TEX_BYTES);
        }
        _m.s_surf[_i] = -1;
        _m.s_ci[_i] = -1;
        _m.s_ver[_i] = -1;
    }
    _m.s_n = 0;
    _m.map = undefined;
    _m.slot_of = [];
    hud_fog_free(_m.fog);
}

/// @function hud_fog_free(fog)
/// @description Frees a fog texture record {surf, mask, ver}.
function hud_fog_free(_F) {
    if (_F.surf != -1) {
        if (surface_exists(_F.surf)) surface_free(_F.surf);
        if (_F.mask != undefined) dev_count_destroy(DevRes.SURFACE, _F.mask.w * _F.mask.h * 4);
    }
    _F.surf = -1;
    _F.mask = undefined;
    _F.ver = -1;
}

/// @function hud_fog_surface(fog, mask)
/// @description Draw events only: the fog texture (1 px per block) of a mask, uploaded when the mask changed or the
///              surface was lost.
/// @returns {Id.Surface} -1 when it could not be created
function hud_fog_surface(_F, _K) {
    if (_F.mask != _K) { hud_fog_free(_F); }
    if (_F.surf == -1 || !surface_exists(_F.surf)) {
        var _had = (_F.surf != -1);
        _F.surf = surface_create(_K.w, _K.h);
        if (!surface_exists(_F.surf)) { _F.surf = -1; return -1; }
        if (!_had) dev_count_create(DevRes.SURFACE, _K.w * _K.h * 4);
        _F.mask = _K;
        _F.ver = -1;
    }
    if (_F.ver != _K.ver) {
        buffer_set_surface(_K.pix, _F.surf, 0);
        _F.ver = _K.ver;
    }
    return _F.surf;
}

// =====================================================================================
// Pure helpers + marker providers
// =====================================================================================

/// @function hud_threat_band(diff, thresholds)
/// @description Threat of (enemy level - hero level): 0 grey, 1 green, 2 white, 3 yellow, 4 orange, 5 red, 6 skull.
/// @returns {Real}
function hud_threat_band(_d, _t) {
    if (_d <= _t[0]) return 0;
    for (var _i = 1; _i < 6; _i++) if (_d < _t[_i]) return _i;
    return 6;
}

/// @function hud_threat_colour(band)
/// @returns {Constant.Colour}
function hud_threat_colour(_band) {
    return global.__minimap.band_col[clamp(_band, 0, 6)];
}

/// @function hud_marker_register(name, fn)
/// @description Any system can put markers on the minimap and world map: fn(map_id) -> Array of {x, y (tiles), kind,
///              icon (frame handle), tint, label}. Called on the minimap query tick and when the map opens, not per
///              frame. A second registration of a name replaces it. Quest markers (kind "quest"): scr_quest_ui.
function hud_marker_register(_name, _fn) {
    var _m = global.__minimap;
    for (var _i = 0; _i < array_length(_m.provider_ids); _i++) {
        if (_m.provider_ids[_i] == _name) { _m.providers[_i] = _fn; return; }
    }
    array_push(_m.provider_ids, _name);
    array_push(_m.providers, _fn);
}

/// @function hud_marker_unregister(name)
function hud_marker_unregister(_name) {
    var _m = global.__minimap;
    for (var _i = array_length(_m.provider_ids) - 1; _i >= 0; _i--) {
        if (_m.provider_ids[_i] != _name) continue;
        array_delete(_m.provider_ids, _i, 1);
        array_delete(_m.providers, _i, 1);
    }
}

/// @function hud_marker_collect(map_id)
/// @returns {Array<Struct>} Every provider's markers for a map (allocates only when providers exist)
function hud_marker_collect(_map_id) {
    var _m = global.__minimap;
    var _out = _m.markers;
    array_resize(_out, 0);
    for (var _i = 0; _i < array_length(_m.providers); _i++) {
        var _L = _m.providers[_i](_map_id);
        if (is_array(_L)) for (var _j = 0; _j < array_length(_L); _j++) array_push(_out, _L[_j]);
    }
    return _out;
}

/// @function hud_marker_draw_area(x, y, radius_px)
/// @description Step 57: a marker with a radius (`r`, tiles) is an area ("the monster is somewhere in here"): a faint disc
///              and a double ring in the quest colour. Below 7 px it is too small to read, so the caller draws the icon.
/// @returns {Bool} True when the area was drawn
function hud_marker_draw_area(_x, _y, _rp) {
    if (_rp < 7) return false;
    var _ca = draw_get_alpha(), _cc = draw_get_colour();
    draw_set_colour(ui_theme_colour("accent"));
    draw_set_alpha(0.18);
    draw_circle(_x, _y, _rp, false);
    draw_set_alpha(0.9);
    draw_circle(_x, _y, _rp, true);
    draw_circle(_x, _y, _rp - 1, true);
    draw_set_alpha(_ca);
    draw_set_colour(_cc);
    return true;
}

/// @function hud_map_handles()
/// @returns {Struct} Frame handles of the map icons (shared by the minimap and the world map)
function hud_map_handles() {
    var _m = global.__minimap;
    if (_m.h != undefined) return _m.h;
    var _h = { town: array_create(6, -1), pin: array_create(WDISC_PIN_COLOURS, -1), arrow: array_create(4, -1),
        shrine_on: ui_icon("map_shrine_on"), shrine_off: ui_icon("map_shrine_off"), cave: ui_icon("map_cave"), camp: ui_icon("map_camp"),
        ruin: ui_icon("map_ruin"), dungeon: ui_icon("map_dungeon"), start: ui_icon("map_start"), minion: ui_icon("map_dot_minion"),
        enemy: ui_icon("map_dot_enemy"), skull: ui_icon("map_skull"), corner: ui_icon("map_corner") };
    for (var _i = 1; _i <= 5; _i++) _h.town[_i] = ui_icon("map_town_" + string(_i));
    for (var _p = 0; _p < WDISC_PIN_COLOURS; _p++) _h.pin[_p] = ui_icon("map_pin_" + string(_p));
    _h.arrow[ActorFacing.DOWN] = ui_icon("map_arrow_down");
    _h.arrow[ActorFacing.UP] = ui_icon("map_arrow_up");
    _h.arrow[ActorFacing.RIGHT] = ui_icon("map_arrow_right");
    _h.arrow[ActorFacing.LEFT] = ui_icon("map_arrow_left");
    _m.h = _h;
    return _h;
}

/// @function hud_map_place_icon(place, handles)
/// @returns {Real} Icon of a place from world_disc_places (shrines: by activation)
function hud_map_place_icon(_P, _h) {
    switch (_P.kind) {
        case "town": return _h.town[_P.tier];
        case "shrine":
            var _s = world_shrine_get(_P.id);
            return (_s != undefined && _s.activated) ? _h.shrine_on : _h.shrine_off;
        case "cave": return _h.cave;
        case "camp": return _h.camp;
        case "dungeon": return _h.dungeon;
        case "start": return _h.start;
    }
    return _h.ruin;
}

// =====================================================================================
// Update (zoom keys, enemy query)
// =====================================================================================

/// @function hud_minimap_zoom_step(dir)
/// @returns {Real} The new px per tile
function hud_minimap_zoom_step(_dir) {
    var _m = global.__minimap;
    var _p = world_disc_prefs();
    _p.zoom = clamp(_p.zoom + _dir, 0, array_length(_m.zooms) - 1);
    return _m.zooms[_p.zoom];
}

/// @function hud_minimap_scale()
/// @returns {Real} Current px per tile
function hud_minimap_scale() {
    var _m = global.__minimap;
    return _m.zooms[clamp(world_disc_prefs().zoom, 0, array_length(_m.zooms) - 1)];
}

/// @function hud_minimap_update(dt)
/// @description From hud_update while the HUD shows in PLAYING.
function hud_minimap_update(_dt) {
    var _m = global.__minimap;
    if (!ui_text_input_active() && ui_top() == undefined) {
        if (input_pressed("minimap_zoom_in")) hud_minimap_zoom_step(1);
        if (input_pressed("minimap_zoom_out")) hud_minimap_zoom_step(-1);
    }
    _m.t += _dt;
    if (_m.t < _m.query_s) return;
    _m.t = 0;
    _m.e_n = 0;
    var _h = actor_player_hero();
    if (_h == undefined) return;
    _m.queries += 1;
    hud_marker_collect(_h.map_id);
    var _n = actor_query_radius(_h.map_id, _h.pos_x, _h.pos_y, _m.enemy_r * TILE, _m.out, ACTOR_KIND_ALL, _h.aid, true, _h.aid, 1 << ActorRel.HOSTILE);
    var _lv = stats_level(_h);
    _n = min(_n, MINIMAP_ENEMY_CAP);
    for (var _i = 0; _i < _n; _i++) {
        var _a = _m.out[_i];
        _m.e_x[_i] = _a.pos_x / TILE;
        _m.e_y[_i] = _a.pos_y / TILE;
        _m.e_band[_i] = hud_threat_band(stats_level(_a) - _lv, _m.threat);
    }
    _m.e_n = _n;
}

// =====================================================================================
// Textures
// =====================================================================================

/// A chunk has at least one revealed block (4 x 4 blocks per chunk).
function hud_minimap__chunk_seen(_K, _cx, _cy) {
    for (var _by = _cy * 4; _by < _cy * 4 + 4; _by++) for (var _bx = _cx * 4; _bx < _cx * 4 + 4; _bx++) if (world_disc_mask_is(_K, _bx, _by)) return true;
    return false;
}

/// Pixel table of the current season (rebuilt when the terrain colours change; also used by the build below).
function hud_minimap__lut() {
    var _m = global.__minimap;
    var _epoch = map_colour_epoch();
    if (_m.lut_epoch == _epoch) return;
    _m.lut_epoch = _epoch;
    for (var _t = 0; _t < 256; _t++) {
        var _c = map_terrain_colour(_t);
        var _r = colour_get_red(_c), _g = colour_get_green(_c), _b = colour_get_blue(_c);
        _m.lut[_t] = 0xFF000000 | (_r << 16) | (_g << 8) | _b;
        _m.lut[_t + 256] = 0xFF000000 | (((_r * 5) >> 3) << 16) | (((_g * 5) >> 3) << 8) | ((_b * 5) >> 3);
    }
}

/// Writes a resident chunk into slot s (1 px per tile). False when the surface could not be made.
function hud_minimap__build(_s, _M, _cx, _cy) {
    var _m = global.__minimap;
    var _b = map_chunk_buffer(_M, _cx, _cy);
    if (_b == -1) return false;
    var _surf = _m.s_surf[_s];
    if (_surf == -1 || !surface_exists(_surf)) {
        var _had = (_surf != -1);
        _surf = surface_create(CHUNK_TILES, CHUNK_TILES);
        if (!surface_exists(_surf)) return false;
        if (!_had) dev_count_create(DevRes.SURFACE, MINIMAP_TEX_BYTES);
        _m.s_surf[_s] = _surf;
    }
    hud_minimap__lut();
    var _buf = _m.scratch, _lut = _m.lut;
    var _x0 = _cx * CHUNK_TILES, _y0 = _cy * CHUNK_TILES;
    var _inside = (_x0 + CHUNK_TILES <= _M.w && _y0 + CHUNK_TILES <= _M.h);
    for (var _i = 0; _i < CHUNK_TILES * CHUNK_TILES; _i++) {
        var _col = 0;
        if (_inside || (_x0 + (_i & 31) < _M.w && _y0 + (_i >> 5) < _M.h)) {
            var _solid = (buffer_peek(_b, MAP_OFF_FLAGS + _i, buffer_u8) & MAP_F_SOLID_O) != 0;
            _col = _lut[buffer_peek(_b, MAP_OFF_TERRAIN + _i, buffer_u8) + (_solid ? 256 : 0)];
        }
        buffer_poke(_buf, _i * 4, buffer_u32, _col);
    }
    buffer_set_surface(_buf, _surf, 0);
    _m.builds += 1;
    return true;
}

/// A free slot, else the least recently used one (never one used this frame; -1 if all are).
function hud_minimap__slot() {
    var _m = global.__minimap;
    if (_m.s_n < _m.cap) { _m.s_n += 1; return _m.s_n - 1; }
    var _best = -1, _bu = _m.frame;
    for (var _i = 0; _i < _m.cap; _i++) if (_m.s_used[_i] < _bu) { _bu = _m.s_used[_i]; _best = _i; }
    if (_best >= 0 && _m.s_ci[_best] >= 0) { _m.slot_of[_m.s_ci[_best]] = -1; _m.evictions += 1; }
    return _best;
}

// =====================================================================================
// Draw
// =====================================================================================

/// @function hud_minimap_draw(x, y, w, h)
/// @description HUD pass: the framed minimap in the given rect.
function hud_minimap_draw(_x, _y, _w, _h) {
    var _m = global.__minimap;
    ui_nine_draw("panel_stone", "base", _x, _y, _w, _h, 0.95);
    var _ix = _x + MINIMAP_INSET, _iy = _y + MINIMAP_INSET, _iw = _w - MINIMAP_INSET * 2, _ih = _h - MINIMAP_INSET * 2;
    render_rect(_ix, _iy, _iw, _ih, c_black, 1);
    var _hero = actor_player_hero();
    if (_hero == undefined || !world_maps_active() || _hero.map_id != world_maps_current_id()) return;
    var _M = world_maps_map();
    var _K = world_disc_mask(_hero.map_id);
    if (_M == undefined || _K == undefined) return;
    var _t0 = get_timer();
    _m.frame += 1;
    if (_m.map != _M) {
        hud_minimap_drop();
        _m.map = _M;
        _m.slot_of = array_create(_M.cw * _M.ch, -1);
    }
    var _s = hud_minimap_scale();
    var _htx = _hero.pos_x / TILE, _hty = _hero.pos_y / TILE;
    var _ox = floor(_ix + _iw * 0.5 - _htx * _s), _oy = floor(_iy + _ih * 0.5 - _hty * _s);   // screen position of tile 0,0
    var _prefs = world_disc_prefs();
    var _fog = _prefs.fog_on;
    var _cs = CHUNK_TILES * _s;
    var _cx0 = max(0, floor((_ix - _ox) / _cs)), _cx1 = min(_M.cw - 1, floor((_ix + _iw - _ox) / _cs));
    var _cy0 = max(0, floor((_iy - _oy) / _cs)), _cy1 = min(_M.ch - 1, floor((_iy + _ih - _oy) / _cs));
    // build at most one texture this frame (before the scissor: it changes the render target)
    var _epoch = map_colour_epoch();
    var _built = false;
    for (var _by = _cy0; _by <= _cy1; _by++) {
        for (var _bx = _cx0; _bx <= _cx1; _bx++) {
            var _ci = _by * _M.cw + _bx;
            var _slot = _m.slot_of[_ci];
            if (_slot >= 0) _m.s_used[_slot] = _m.frame;
            if (_built || !map_chunk_resident(_M, _bx, _by)) continue;
            var _ver = map_chunk_version(_M, _bx, _by);
            if (_slot >= 0 && _m.s_ver[_slot] == _ver && _m.s_epoch[_slot] == _epoch && surface_exists(_m.s_surf[_slot])) continue;
            if (_slot < 0) {
                if (_fog && !hud_minimap__chunk_seen(_K, _bx, _by)) continue;
                _slot = hud_minimap__slot();
                if (_slot < 0) continue;
                _m.s_ci[_slot] = _ci;
                _m.slot_of[_ci] = _slot;
                _m.s_ver[_slot] = -1;
                _m.s_used[_slot] = _m.frame;
            }
            if (hud_minimap__build(_slot, _M, _bx, _by)) { _m.s_ver[_slot] = _ver; _m.s_epoch[_slot] = _epoch; }
            _built = true;
        }
    }
    var _fs = _fog ? hud_fog_surface(_m.fog, _K) : -1;
    var _c = _m.clip;
    _c[0] = _ix; _c[1] = _iy; _c[2] = _ix + _iw; _c[3] = _iy + _ih;
    ui__scissor_set(_c, 0);
    for (var _dy = _cy0; _dy <= _cy1; _dy++) {
        for (var _dx = _cx0; _dx <= _cx1; _dx++) {
            var _sl = _m.slot_of[_dy * _M.cw + _dx];
            if (_sl < 0 || _m.s_ver[_sl] < 0 || !surface_exists(_m.s_surf[_sl])) continue;
            draw_surface_ext(_m.s_surf[_sl], _ox + _dx * _cs, _oy + _dy * _cs, _s, _s, 0, c_white, 1);
        }
    }
    if (_fs != -1) draw_surface_ext(_fs, _ox, _oy, _s * WDISC_BLOCK, _s * WDISC_BLOCK, 0, c_white, 1);
    // icons (12 x 12, centred)
    var _h12 = hud_map_handles();
    var _filters = _prefs.filters;
    if (_hero.map_id == WMAPS_OVERWORLD) {
        var _P = world_disc_places();
        for (var _p = 0; _p < array_length(_P); _p++) {
            var _pl = _P[_p];
            var _px = _ox + _pl.tx * _s, _py = _oy + _pl.ty * _s;
            if (_px < _ix - 6 || _py < _iy - 6 || _px > _ix + _iw + 6 || _py > _iy + _ih + 6 || !world_disc_found(_pl.id)) continue;
            if (_pl.kind == "town" ? !_filters.towns : ((_pl.kind == "shrine") ? !_filters.shrines : !_filters.pois)) continue;
            asset_draw(hud_map_place_icon(_pl, _h12), _px - 6, _py - 6, false, c_white, 1, 1);
        }
        if (_filters.pins) {
            var _pins = world_pins();
            for (var _n = 0; _n < array_length(_pins); _n++) asset_draw(_h12.pin[_pins[_n].c], _ox + _pins[_n].x * _s - 6, _oy + _pins[_n].y * _s - 11, false, c_white, 1, 1);
        }
    }
    var _marks = _m.markers;
    for (var _k = 0; _k < array_length(_marks); _k++) {
        var _mk = _marks[_k];
        var _mx = _ox + _mk.x * _s, _my = _oy + _mk.y * _s;
        var _rp = (_mk[$ "r"] ?? 0) * _s;
        var _mg = 6 + _rp;
        if (_mx < _ix - _mg || _my < _iy - _mg || _mx > _ix + _iw + _mg || _my > _iy + _ih + _mg) continue;   // off the minimap (many building markers)
        if (hud_marker_draw_area(_mx, _my, _rp)) continue;                   // Step 57: a search circle instead of a pin
        asset_draw(_mk.icon, _mx - 6, _my - 6, false, _mk.tint, 1, 1);
    }
    for (var _e = 0; _e < _m.e_n; _e++) {
        var _band = _m.e_band[_e];
        var _ex = _ox + _m.e_x[_e] * _s - 6, _ey = _oy + _m.e_y[_e] * _s - 6;
        asset_draw((_band >= 6) ? _h12.skull : _h12.enemy, _ex, _ey, false, _m.band_col[_band], 1, 1);
    }
    var _entries = legion_entries();
    for (var _g = 0; _g < array_length(_entries); _g++) {
        if (_entries[_g].state != "active") continue;
        var _mn = actor_get(_entries[_g].aid);
        if (_mn == undefined || !_mn.alive || _mn.map_id != _hero.map_id) continue;
        asset_draw(_h12.minion, _ox + (_mn.pos_x / TILE) * _s - 6, _oy + (_mn.pos_y / TILE) * _s - 6, false, c_white, 1, 1);
    }
    asset_draw(_h12.arrow[_hero.facing], _ox + _htx * _s - 6, _oy + _hty * _s - 6, false, c_white, 1, 1);
    ui__scissor_reset();
    _m.us = get_timer() - _t0;
    _m.us_avg = _m.us_avg * 0.95 + _m.us * 0.05;
}

/// @function hud_minimap_stats()
/// @returns {Struct} {cached, cap, builds, evictions, queries, enemies, us, us_avg}
function hud_minimap_stats() {
    var _m = global.__minimap;
    return { cached: _m.s_n, cap: _m.cap, builds: _m.builds, evictions: _m.evictions, queries: _m.queries, enemies: _m.e_n, us: _m.us, us_avg: _m.us_avg };
}
