// scr_world_discovery (IDE folder World) — Step 36: what the hero has seen. One block bitset per map (8x8 tiles per block;
// overworld 256x256 bits = 8 KB), found places (settlements, Grave Shrines, POIs) and regions, custom pins, the map
// preferences (minimap zoom, map filters, pin colour) and the save module `worldmap` (which also carries the travel
// locks of scr_world_fasttravel). The Step 11 chunk bitset (`world_fog`) stays as it is.
// Reveal: radius worldmap.reveal_radius (16 tiles) around the hero when it enters a new block or every
// worldmap.reveal_s; activating a shrine reveals worldmap.shrine_reveal_radius (48). A block is revealed when its centre
// is inside the circle. Each mask also keeps a BGRA pixel buffer (1 px per block) that the minimap and the world map
// upload as their fog texture; only newly revealed blocks are poked.
// Events: region_discovered {id}, poi_discovered {id, kind}. Budget: one reveal <= 0.1 ms. Docs: docs/systems/worldmap.md.

#macro WDISC_OWNER   "worldmap"
#macro WDISC_BLOCK   8                       // tiles per block side
#macro WDISC_UNSEEN  0xFF0D0A11              // fog pixel, 0xAARRGGBB (BGRA in memory): the palette outline colour
#macro WDISC_PIN_COLOURS 6

/// @function world_disc_init()
/// @description Boot, after world_init, world_shrine_init and save_init.
function world_disc_init() {
    global.__wdisc = {
        radius: data_bal("worldmap.reveal_radius", 16), shrine_radius: data_bal("worldmap.shrine_reveal_radius", 48),
        period: data_bal("worldmap.reveal_s", 0.25), pins_max: data_bal("worldmap.pins_max", 20),
        masks: {}, found: {}, regions: {}, pins: [],
        zoom: data_bal("minimap.default_zoom", 1), pin_colour: 0,
        filters: world_disc__default_filters(), fog_on: true,
        places: [], by_block: {}, by_id: {}, built: false,
        t: 0, last_block: -1, last_map: "", sync_shrines: true, ver: 0,
        news: array_create(1024, 0),                     // block indices revealed by the last call
        reveals: 0, us: 0, us_max: 0
    };
    save_register("worldmap", 1, world_disc__save, world_disc__load, undefined, 160, ["world_fog", "maps", "shrines"]);
    evt_on("shrine_activated", WDISC_OWNER, world_disc__on_shrine);
}

/// @function world_disc_shutdown()
function world_disc_shutdown() {
    if (!variable_global_exists("__wdisc") || global.__wdisc == undefined) return;
    evt_off_owner(WDISC_OWNER);
    world_disc__free_masks();
    global.__wdisc = undefined;
}

function world_disc__default_filters() {
    return { towns: true, shrines: true, pois: true, quests: true, pins: true, danger: false };
}

// =====================================================================================
// Masks
// =====================================================================================

/// @function world_disc_mask_create(tiles_w, tiles_h)
/// @description A new empty block mask: {w, h (blocks), bits, pix (BGRA fog pixels), n (revealed), ver}. The caller
///              frees it with world_disc_mask_free (selftests); the game's masks come from world_disc_mask.
/// @returns {Struct}
function world_disc_mask_create(_tw, _th) {
    var _w = max(1, (_tw + WDISC_BLOCK - 1) div WDISC_BLOCK), _h = max(1, (_th + WDISC_BLOCK - 1) div WDISC_BLOCK);
    var _nb = (_w * _h + 7) div 8;
    var _K = { w: _w, h: _h, bytes: _nb, bits: buffer_create(_nb, buffer_fixed, 1), pix: buffer_create(_w * _h * 4, buffer_fixed, 1), n: 0, ver: 0 };
    dev_count_create(DevRes.BUFFER, _nb);
    dev_count_create(DevRes.BUFFER, _w * _h * 4);
    world_disc_mask_clear(_K);
    return _K;
}

/// @function world_disc_mask_free(mask)
function world_disc_mask_free(_K) {
    if (buffer_exists(_K.bits)) { buffer_delete(_K.bits); dev_count_destroy(DevRes.BUFFER, _K.bytes); }
    if (buffer_exists(_K.pix)) { buffer_delete(_K.pix); dev_count_destroy(DevRes.BUFFER, _K.w * _K.h * 4); }
}

/// @function world_disc_mask_clear(mask)
function world_disc_mask_clear(_K) {
    buffer_fill(_K.bits, 0, buffer_u8, 0, _K.bytes);
    buffer_fill(_K.pix, 0, buffer_u32, WDISC_UNSEEN, _K.w * _K.h * 4);
    _K.n = 0;
    _K.ver += 1;
}

/// @function world_disc_mask_is(mask, bx, by)
/// @returns {Bool}
function world_disc_mask_is(_K, _bx, _by) {
    if (_bx < 0 || _by < 0 || _bx >= _K.w || _by >= _K.h) return false;
    var _i = _by * _K.w + _bx;
    return (buffer_peek(_K.bits, _i >> 3, buffer_u8) & (1 << (_i & 7))) != 0;
}

/// Sets one block (inside the mask). True if it was new.
function world_disc__set(_K, _bx, _by) {
    var _i = _by * _K.w + _bx;
    var _v = buffer_peek(_K.bits, _i >> 3, buffer_u8);
    var _bit = 1 << (_i & 7);
    if ((_v & _bit) != 0) return false;
    buffer_poke(_K.bits, _i >> 3, buffer_u8, _v | _bit);
    buffer_poke(_K.pix, _i * 4, buffer_u32, 0);
    _K.n += 1;
    return true;
}

/// @function world_disc_mask_reveal(mask, tx, ty, radius, [news])
/// @description Reveals every block whose centre lies within `radius` tiles of the point (tx, ty) (continuous tile
///              coordinates), plus the block the point is in. New block indices go into news[0..n-1] (up to its size).
/// @returns {Real} Newly revealed blocks
function world_disc_mask_reveal(_K, _tx, _ty, _r, _news = undefined) {
    var _n = 0;
    var _cap = is_array(_news) ? array_length(_news) : 0;
    var _x0 = max(0, floor((_tx - _r) / WDISC_BLOCK)), _x1 = min(_K.w - 1, floor((_tx + _r) / WDISC_BLOCK));
    var _y0 = max(0, floor((_ty - _r) / WDISC_BLOCK)), _y1 = min(_K.h - 1, floor((_ty + _r) / WDISC_BLOCK));
    var _ox = floor(_tx / WDISC_BLOCK), _oy = floor(_ty / WDISC_BLOCK);
    var _r2 = _r * _r;
    for (var _by = _y0; _by <= _y1; _by++) {
        var _dy = _by * WDISC_BLOCK + WDISC_BLOCK * 0.5 - _ty;
        for (var _bx = _x0; _bx <= _x1; _bx++) {
            var _dx = _bx * WDISC_BLOCK + WDISC_BLOCK * 0.5 - _tx;
            if (_dx * _dx + _dy * _dy > _r2 && !(_bx == _ox && _by == _oy)) continue;
            if (!world_disc__set(_K, _bx, _by)) continue;
            if (_n < _cap) _news[@ _n] = _by * _K.w + _bx;
            _n += 1;
        }
    }
    if (_n > 0) _K.ver += 1;
    return _n;
}

/// @function world_disc_mask_export(mask)
/// @returns {String} Base64 of the zlib-compressed bitset
function world_disc_mask_export(_K) {
    var _c = buffer_compress(_K.bits, 0, _K.bytes);
    var _s = buffer_base64_encode(_c, 0, buffer_get_size(_c));
    buffer_delete(_c);
    return _s;
}

/// @function world_disc_mask_import(mask, text)
/// @description Replaces the mask from world_disc_mask_export text. False (mask left empty) if malformed.
/// @returns {Bool}
function world_disc_mask_import(_K, _s) {
    world_disc_mask_clear(_K);
    if (!is_string(_s) || _s == "") return false;
    var _c = buffer_base64_decode(_s);
    if (_c < 0) return false;
    var _raw = buffer_decompress(_c);
    buffer_delete(_c);
    if (_raw < 0) return false;
    var _ok = (buffer_get_size(_raw) == _K.bytes);
    if (_ok) {
        for (var _i = 0; _i < _K.w * _K.h; _i++) {
            if ((buffer_peek(_raw, _i >> 3, buffer_u8) & (1 << (_i & 7))) != 0) world_disc__set(_K, _i mod _K.w, _i div _K.w);
        }
        _K.ver += 1;
    }
    buffer_delete(_raw);
    return _ok;
}

/// @function world_disc_mask(map_id)
/// @description The block mask of a mappable map, created on first use (overworld, or the size in maps.json).
/// @returns {Struct|Undefined} undefined for an unknown map
function world_disc_mask(_map_id) {
    var _D = global.__wdisc;
    var _K = _D.masks[$ _map_id];
    if (_K != undefined) return _K;
    var _tw = WORLD_TILES, _th = WORLD_TILES;
    if (_map_id != WMAPS_OVERWORLD) {
        var _size = data_get(data_row("maps", _map_id), "size", undefined);
        if (!is_array(_size)) return undefined;
        _tw = _size[0]; _th = _size[1];
    }
    _K = world_disc_mask_create(_tw, _th);
    _D.masks[$ _map_id] = _K;
    return _K;
}

function world_disc__free_masks() {
    var _D = global.__wdisc;
    var _ids = variable_struct_get_names(_D.masks);
    for (var _i = 0; _i < array_length(_ids); _i++) world_disc_mask_free(_D.masks[$ _ids[_i]]);
    _D.masks = {};
}

// =====================================================================================
// Places (settlements, shrines, POIs) from world_meta
// =====================================================================================

/// @function world_disc_poi_kind(kind, subkind)
/// @description Map kind of a world_meta POI: "cave", "dungeon", "camp", "ruin", "start" or "" (not shown: nests).
/// @returns {String}
function world_disc_poi_kind(_kind, _sub) {
    if (_kind == "dungeon") return (string_pos("cave", _sub) > 0) ? "cave" : "dungeon";
    if (_kind == "camp" || _kind == "ruin" || _kind == "start") return _kind;
    return "";
}

function world_disc__add_place(_id, _kind, _tx, _ty, _tier, _name_key) {
    var _D = global.__wdisc;
    var _P = { id: _id, kind: _kind, tx: _tx, ty: _ty, tier: _tier, name_key: _name_key };
    array_push(_D.places, _P);
    _D.by_id[$ _id] = _P;
    var _k = string((_ty div WDISC_BLOCK) * (WORLD_TILES div WDISC_BLOCK) + (_tx div WDISC_BLOCK));
    if (_D.by_block[$ _k] == undefined) _D.by_block[$ _k] = [];
    array_push(_D.by_block[$ _k], _P);
}

function world_disc__build() {
    var _D = global.__wdisc;
    _D.places = [];
    _D.by_block = {};
    _D.by_id = {};
    var _m = world_meta();
    var _L = data_get(_m, "settlements", []);
    for (var _i = 0; _i < array_length(_L); _i++) {
        var _s = _L[_i];
        world_disc__add_place(data_get(_s, "id", ""), "town", data_get(_s, "x", 0), data_get(_s, "y", 0), clamp(data_get(_s, "tier", 1), 1, 5), data_get(_s, "name_key", ""));
    }
    var _H = data_get(_m, "shrines", []);
    for (var _j = 0; _j < array_length(_H); _j++) {
        var _h = _H[_j];
        world_disc__add_place(data_get(_h, "id", ""), "shrine", data_get(_h, "x", 0), data_get(_h, "y", 0), 0, "shrine.kind");
    }
    var _Q = data_get(_m, "pois", []);
    for (var _q = 0; _q < array_length(_Q); _q++) {
        var _p = _Q[_q];
        var _kind = world_disc_poi_kind(data_get(_p, "kind", ""), data_get(_p, "subkind", ""));
        if (_kind == "") continue;
        world_disc__add_place(data_get(_p, "id", ""), _kind, data_get(_p, "x", 0), data_get(_p, "y", 0), 0, "worldmap.poi." + _kind);
    }
    _D.built = true;
}

/// @function world_disc_places()
/// @returns {Array<Struct>} Every mappable overworld place {id, kind, tx, ty, tier, name_key} (shared, read only)
function world_disc_places() {
    var _D = global.__wdisc;
    if (!_D.built && world_loaded()) world_disc__build();
    return _D.places;
}

/// @function world_disc_place_name(place)
/// @returns {String} Display name
function world_disc_place_name(_P) {
    if (_P.kind == "shrine") {
        var _s = world_shrine_get(_P.id);
        if (_s != undefined) return _s.name;
    }
    return T(_P.name_key);
}

/// @function world_disc_found(id)
/// @returns {Bool} The place with this id is known
function world_disc_found(_id) {
    return global.__wdisc.found[$ _id] == true;
}

/// @function world_discover_poi(id, [quiet])
/// @description Marks a place as known (a revealed block, a quest or a dialogue). Emits `poi_discovered` {id, kind} the
///              first time.
/// @returns {Bool} True if it was new
function world_discover_poi(_id, _quiet = false) {
    var _D = global.__wdisc;
    if (_D.found[$ _id] == true) return false;
    if (!_D.built && world_loaded()) world_disc__build();
    var _P = _D.by_id[$ _id];
    if (_P == undefined) return false;
    _D.found[$ _id] = true;
    _D.ver += 1;
    var _p = evt_scratch();
    _p[$ "id"] = _id;
    _p.kind = _P.kind;
    evt_emit("poi_discovered", _p);
    if (!_quiet) hud_feed(T("worldmap.toast_poi", [world_disc_place_name(_P)]), "accent");
    return true;
}

/// @function world_disc_region_found(id)
/// @returns {Bool} At least one block of the region has been revealed
function world_disc_region_found(_id) {
    return global.__wdisc.regions[$ _id] == true;
}

function world_disc__discover_region(_ix) {
    var _D = global.__wdisc;
    var _R = world_region(_ix);
    if (_ix <= 0 || _R.id == "" || _D.regions[$ _R.id] == true) return;
    _D.regions[$ _R.id] = true;
    _D.ver += 1;
    var _p = evt_scratch();
    _p[$ "id"] = _R.id;
    evt_emit("region_discovered", _p);
}

// =====================================================================================
// Reveal
// =====================================================================================

/// @function world_disc_reveal(map_id, tx, ty, radius, [quiet])
/// @description Reveals around a point (continuous tile coordinates). On the overworld the new blocks also discover
///              their regions and places.
/// @returns {Real} Newly revealed blocks
function world_disc_reveal(_map_id, _tx, _ty, _r, _quiet = false) {
    var _D = global.__wdisc;
    var _K = world_disc_mask(_map_id);
    if (_K == undefined) return 0;
    var _t0 = get_timer();
    var _n = world_disc_mask_reveal(_K, _tx, _ty, _r, _D.news);
    if (_n > 0 && _map_id == WMAPS_OVERWORLD && world_loaded()) {
        if (!_D.built) world_disc__build();
        var _m = min(_n, array_length(_D.news));
        for (var _i = 0; _i < _m; _i++) {
            var _b = _D.news[_i];
            var _bx = _b mod _K.w, _by = _b div _K.w;
            world_disc__discover_region(world_region_at(_bx * WDISC_BLOCK + 4, _by * WDISC_BLOCK + 4));
            var _L = _D.by_block[$ string(_b)];
            if (_L == undefined) continue;
            for (var _j = 0; _j < array_length(_L); _j++) world_discover_poi(_L[_j].id, _quiet);
        }
    }
    _D.reveals += 1;
    _D.us = get_timer() - _t0;
    _D.us_max = max(_D.us_max * 0.99, _D.us);
    return _n;
}

/// @function world_disc_reveal_all(map_id)
/// @description Dev: every block of the map, every region and place of the overworld (quiet).
function world_disc_reveal_all(_map_id) {
    var _K = world_disc_mask(_map_id);
    if (_K == undefined) return;
    for (var _by = 0; _by < _K.h; _by++) for (var _bx = 0; _bx < _K.w; _bx++) world_disc__set(_K, _bx, _by);
    _K.ver += 1;
    if (_map_id != WMAPS_OVERWORLD || !world_loaded()) return;
    var _P = world_disc_places();
    for (var _i = 0; _i < array_length(_P); _i++) world_discover_poi(_P[_i].id, true);
    for (var _r = 1; _r <= world_region_count(); _r++) world_disc__discover_region(_r);
}

/// @function world_disc_reveal_region(region_index)
/// @description Dev: every overworld block whose centre is in the region.
/// @returns {Real} Newly revealed blocks
function world_disc_reveal_region(_ix) {
    var _K = world_disc_mask(WMAPS_OVERWORLD);
    var _D = global.__wdisc;
    if (!_D.built) world_disc__build();
    var _n = 0;
    for (var _by = 0; _by < _K.h; _by++) {
        for (var _bx = 0; _bx < _K.w; _bx++) {
            if (world_region_at(_bx * WDISC_BLOCK + 4, _by * WDISC_BLOCK + 4) != _ix || !world_disc__set(_K, _bx, _by)) continue;
            _n += 1;
            var _L = _D.by_block[$ string(_by * _K.w + _bx)];
            if (_L != undefined) for (var _j = 0; _j < array_length(_L); _j++) world_discover_poi(_L[_j].id, true);
        }
    }
    if (_n > 0) { _K.ver += 1; world_disc__discover_region(_ix); }
    return _n;
}

/// @function world_disc_forget()
/// @description Dev `unreveal` and the new-game reset: every mask, found place and region.
function world_disc_forget() {
    var _D = global.__wdisc;
    var _ids = variable_struct_get_names(_D.masks);
    for (var _i = 0; _i < array_length(_ids); _i++) world_disc_mask_clear(_D.masks[$ _ids[_i]]);
    _D.found = {};
    _D.regions = {};
    _D.last_block = -1;
    _D.ver += 1;
}

/// @function world_disc_update(dt)
/// @description obj_game Step while PLAYING: reveals around the hero on a new block or every reveal_s.
function world_disc_update(_dt) {
    var _D = global.__wdisc;
    if (!world_loaded() || !world_maps_active()) return;
    if (_D.sync_shrines && world_shrine_count() > 0) {
        // after a load: activated shrines are always on the map (also for saves made before Step 36)
        var _S = world_shrine_list();
        for (var _s = 0; _s < array_length(_S); _s++) {
            if (_S[_s].activated) world_disc_reveal(_S[_s].map_id, _S[_s].x / TILE, _S[_s].y / TILE, _D.shrine_radius, true);
        }
        _D.sync_shrines = false;
    }
    var _h = actor_player_hero();
    if (_h == undefined || _h.map_id != world_maps_current_id()) return;
    var _tx = _h.pos_x / TILE, _ty = _h.pos_y / TILE;
    var _block = floor(_ty / WDISC_BLOCK) * 4096 + floor(_tx / WDISC_BLOCK);
    _D.t += _dt;
    if (_block == _D.last_block && _h.map_id == _D.last_map && _D.t < _D.period) return;
    _D.t = 0;
    _D.last_block = _block;
    _D.last_map = _h.map_id;
    world_disc_reveal(_h.map_id, _tx, _ty, _D.radius);
}

function world_disc__on_shrine(_p) {
    var _D = global.__wdisc;
    if (_p.map_id == ACTOR_SELFTEST_MAP) return;
    world_disc_reveal(_p.map_id, _p.pos_x / TILE, _p.pos_y / TILE, _D.shrine_radius, true);
}

// =====================================================================================
// Pins + preferences
// =====================================================================================

/// @function world_pins()
/// @returns {Array<Struct>} Pins {x, y (overworld tiles), c (colour 0..5)} (shared, read only)
function world_pins() { return global.__wdisc.pins; }

/// @function world_pins_max()
/// @returns {Real}
function world_pins_max() { return global.__wdisc.pins_max; }

/// @function world_pin_add(tx, ty, [colour])
/// @returns {Real} Index of the new pin, or -1 when all pins are used
function world_pin_add(_tx, _ty, _c = undefined) {
    var _D = global.__wdisc;
    if (array_length(_D.pins) >= _D.pins_max) return -1;
    if (_c == undefined) _c = _D.pin_colour;
    array_push(_D.pins, { x: clamp(floor(_tx), 0, WORLD_TILES - 1), y: clamp(floor(_ty), 0, WORLD_TILES - 1), c: clamp(floor(_c), 0, WDISC_PIN_COLOURS - 1) });
    _D.ver += 1;
    return array_length(_D.pins) - 1;
}

/// @function world_pin_at(tx, ty, range_tiles)
/// @returns {Real} Index of the nearest pin within range, or -1
function world_pin_at(_tx, _ty, _range) {
    var _P = global.__wdisc.pins;
    var _best = -1, _bd = _range;
    for (var _i = 0; _i < array_length(_P); _i++) {
        var _d = point_distance(_tx, _ty, _P[_i].x, _P[_i].y);
        if (_d <= _bd) { _bd = _d; _best = _i; }
    }
    return _best;
}

/// @function world_pin_remove(index)
function world_pin_remove(_i) {
    var _D = global.__wdisc;
    if (_i < 0 || _i >= array_length(_D.pins)) return;
    array_delete(_D.pins, _i, 1);
    _D.ver += 1;
}

/// @function world_disc_prefs()
/// @description The saved map preferences: the struct itself {zoom (minimap zoom index), pin_colour, filters, fog_on}.
/// @returns {Struct}
function world_disc_prefs() { return global.__wdisc; }

// =====================================================================================
// Save module `worldmap` + hash
// =====================================================================================

function world_disc__save() {
    var _D = global.__wdisc;
    var _masks = {};
    var _ids = variable_struct_get_names(_D.masks);
    array_sort(_ids, true);
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _K = _D.masks[$ _ids[_i]];
        if (_K.n > 0) _masks[$ _ids[_i]] = { w: _K.w, h: _K.h, bits: world_disc_mask_export(_K) };
    }
    var _found = variable_struct_get_names(_D.found);
    var _regions = variable_struct_get_names(_D.regions);
    array_sort(_found, true);
    array_sort(_regions, true);
    var _pins = [];
    for (var _p = 0; _p < array_length(_D.pins); _p++) array_push(_pins, util_struct_copy(_D.pins[_p]));
    return { format: 1, masks: _masks, found: _found, regions: _regions, pins: _pins, zoom: _D.zoom, pin_colour: _D.pin_colour,
             filters: util_struct_copy(_D.filters), locks: world_travel_locks_export() };
}

/// undefined = new game or an older save: nothing known (activated shrines come back through sync_shrines).
function world_disc__load(_d, _bufs) {
    var _D = global.__wdisc;
    world_disc__free_masks();
    _D.found = {};
    _D.regions = {};
    _D.pins = [];
    _D.zoom = data_bal("minimap.default_zoom", 1);
    _D.pin_colour = 0;
    _D.filters = world_disc__default_filters();
    _D.sync_shrines = true;
    _D.last_block = -1;
    _D.ver += 1;
    world_travel_locks_import(is_struct(_d) ? _d[$ "locks"] : undefined);
    if (!is_struct(_d)) return;
    var _masks = _d[$ "masks"];
    if (is_struct(_masks)) {
        var _ids = variable_struct_get_names(_masks);
        for (var _i = 0; _i < array_length(_ids); _i++) {
            var _K = world_disc_mask(_ids[_i]);
            var _m = _masks[$ _ids[_i]];
            if (_K == undefined || !is_struct(_m) || data_get(_m, "w", 0) != _K.w || data_get(_m, "h", 0) != _K.h
                || !world_disc_mask_import(_K, data_get(_m, "bits", ""))) log_warn("worldmap", "mask of '" + _ids[_i] + "' unusable - reset");
        }
    }
    var _f = _d[$ "found"];
    if (is_array(_f)) for (var _j = 0; _j < array_length(_f); _j++) if (is_string(_f[_j])) _D.found[$ _f[_j]] = true;
    var _r = _d[$ "regions"];
    if (is_array(_r)) for (var _k = 0; _k < array_length(_r); _k++) if (is_string(_r[_k])) _D.regions[$ _r[_k]] = true;
    var _pins = _d[$ "pins"];
    if (is_array(_pins)) {
        for (var _p = 0; _p < array_length(_pins); _p++) {
            var _q = _pins[_p];
            if (is_struct(_q) && is_numeric(_q[$ "x"]) && is_numeric(_q[$ "y"]) && is_numeric(_q[$ "c"])) world_pin_add(_q.x, _q.y, _q.c);
        }
    }
    if (is_numeric(_d[$ "zoom"])) _D.zoom = max(0, floor(_d.zoom));
    if (is_numeric(_d[$ "pin_colour"])) _D.pin_colour = clamp(floor(_d.pin_colour), 0, WDISC_PIN_COLOURS - 1);
    var _fl = _d[$ "filters"];
    if (is_struct(_fl)) {
        var _fn = variable_struct_get_names(_D.filters);
        for (var _n = 0; _n < array_length(_fn); _n++) if (is_bool(_fl[$ _fn[_n]]) || is_numeric(_fl[$ _fn[_n]])) _D.filters[$ _fn[_n]] = (_fl[$ _fn[_n]] == true);
    }
}

/// @function world_disc_hash()
/// @description Fingerprint of everything discovered (masks, places, regions, pins), for `mapstats` and tests.
/// @returns {String}
function world_disc_hash() {
    var _d = world_disc__save();
    var _s = "";
    var _ids = variable_struct_get_names(_d.masks);
    array_sort(_ids, true);
    for (var _i = 0; _i < array_length(_ids); _i++) _s += _ids[_i] + "=" + _d.masks[$ _ids[_i]].bits + ";";
    _s += json_stringify(_d.found) + json_stringify(_d.regions);
    for (var _p = 0; _p < array_length(_d.pins); _p++) _s += string(_d.pins[_p].x) + "," + string(_d.pins[_p].y) + "," + string(_d.pins[_p].c) + ";";
    return string_copy(md5_string_utf8(_s), 1, 12);
}
