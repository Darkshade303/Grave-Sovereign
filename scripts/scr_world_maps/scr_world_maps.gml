// scr_world_maps (IDE folder World) — Step 11 world runtime, part 3: the map registry (data/maps.json), small maps
// (world/maps/<id>.json, docs/schemas/map_file.md), the switch between the overworld and a small map with per-map
// persistent state, map_enter (fade out 0.25 s -> stash -> load -> place -> fade in, CUTSCENE input context),
// portals (overworld: world_meta portals + structure doors with target_map; small maps: their file), teleport, the
// focus position (the WORLD_DEMO camera now, the player in Step 16), suspend / resume around the test scenes, and the
// `maps` save module with its after-load fix-up. Docs: docs/systems/world_runtime.md, docs/schemas/maps.md.
//
// Ownership model: the global delta journal and the bld registry always belong to the ACTIVE map. Whenever the
// overworld is not active (a small map is, or the world is suspended for a test scene) its journal is a ds_map stash
// (ow_jstash) and its structures a bld snapshot (ow_bstash); world_delta saves read them through
// map_journal_set_save_source / bld_set_save_source. A small map's edits + structures live in `states` by NAME
// (terrain / prop names, so a later art build can renumber ids) and are saved in the `maps` module.

#macro WMAPS_OWNER     "world_maps"
#macro WMAPS_FADE_CTX  "world_fade"
#macro WMAPS_RETURN    "@return"
#macro WMAPS_OVERWORLD "overworld"

/// @function world_maps_init()
/// @description Called by world_init: maps.json registry, state, `maps` save module + fix-up, fade GUI pass.
function world_maps_init() {
    global.__wmaps = {
        cur: WMAPS_OVERWORLD, M: undefined, ow: undefined, active: false, suspended: false,
        ow_jstash: -1, ow_bstash: undefined, other_pending: undefined,
        states: {}, files: {},
        fx: -1, fy: -1, facing: "down", last_fx: -1, last_fy: -1, ret: undefined,
        portals: [], in_portal: -1,
        fade: { phase: 0, t: 0, to: "", ent: "", from: "", alpha: 0 },
        pending_load: undefined, switches: 0, last_switch_ms: 0
    };
    data_register_type("maps", "data/maps.json", world_maps__validate_row);
    save_register("maps", 1, world_maps__save, world_maps__load, undefined, 120, ["structures", "world_fog"]);
    save_register_fixup("maps", world_maps__after_load);
    evt_on("save_new_game_started", WMAPS_OWNER, world_maps__on_new_game);   // modules were reset: same as a load
    render_register(RenderPass.GUI, WMAPS_OWNER, world_maps__draw_fade, 900);   // over the scene readouts
}

/// @function world_maps_shutdown()
function world_maps_shutdown() {
    if (!variable_global_exists("__wmaps") || global.__wmaps == undefined) return;
    var _W = global.__wmaps;
    if (_W.fade.phase != 0) input_ctx_remove(WMAPS_FADE_CTX);
    world_maps__drop_current();
    if (_W.ow_jstash != -1) { map_journal_stash_free(_W.ow_jstash); _W.ow_jstash = -1; }
    map_journal_set_save_source(-1);
    bld_set_save_source(undefined);
    if (_W.ow != undefined) { map_destroy(_W.ow); _W.ow = undefined; }
    render_unregister_owner(WMAPS_OWNER);
    evt_off_owner(WMAPS_OWNER);
    global.__wmaps = undefined;
}

/// maps.json row rules (also checked by tools/validate_data.py).
function world_maps__validate_row(_row, _errs) {
    data_check(_row, "kind", "string", true, _errs);
    data_check(_row, "source", "string", true, _errs);
    data_check(_row, "indoor", "bool", true, _errs);
    data_check(_row, "season", "string", false, _errs);
    data_check(_row, "persistent", "bool", false, _errs);
    if (data_check(_row, "size", "array", true, _errs) && (array_length(_row.size) != 2 || _row.size[0] < 1 || _row.size[1] < 1 || _row.size[0] > 2048 || _row.size[1] > 2048))
        array_push(_errs, data_err("size", "must be [w, h] with 1..2048 tiles"));
    var _k = _row[$ "kind"];
    if (is_string(_k) && array_get_index(["overworld", "interior", "dungeon", "special"], _k) < 0)
        array_push(_errs, data_err("kind", "unknown kind '" + _k + "' (overworld, interior, dungeon, special)"));
}

// =====================================================================================
// Queries
// =====================================================================================

/// @function world_maps_current_id()
/// @returns {String} Id of the map the world is on ("overworld" or a maps.json id)
function world_maps_current_id() {
    if (!variable_global_exists("__wmaps") || global.__wmaps == undefined) return "";
    return global.__wmaps.cur;
}

/// @function world_maps_current_row()
/// @returns {Struct|Undefined} maps.json row of the current map
function world_maps_current_row() {
    return data_row("maps", global.__wmaps.cur);
}

/// @function world_maps_is_indoor()
/// @returns {Bool} maps.json `indoor` of the current map
function world_maps_is_indoor() {
    return data_get(world_maps_current_row(), "indoor", false) == true;
}

/// @function world_maps_busy()
/// @returns {Bool} True during a map_enter fade
function world_maps_busy() {
    return variable_global_exists("__wmaps") && global.__wmaps != undefined && global.__wmaps.fade.phase != 0;
}

/// @function world_maps_active()
/// @returns {Bool} The world has a map set up and is not suspended
function world_maps_active() {
    var _W = global.__wmaps;
    return _W.active && !_W.suspended && _W.M != undefined;
}

/// @function world_maps_map()
/// @returns {Struct|Undefined} The current map (overworld or small map)
function world_maps_map() {
    return global.__wmaps.M;
}

/// @function world_maps_portals()
/// @returns {Array} Portals of the current map [{id, kind, x, y, w, h, target_map, target_entrance, auto, src}] (shared)
function world_maps_portals() {
    return global.__wmaps.portals;
}

/// @function world_maps_portals_of(id)
/// @description Step 13 (cross-map routing): portals of any map, loaded or not. The current map -> world_maps_portals()
///              (shared); another map -> a NEW array built from its data: overworld = world_meta portals + generated
///              structures' doors with target_map; small maps = file portals + file structures' doors. Rows:
///              {id, kind, x, y, w, h, target_map, target_entrance}. Allocates: call when planning, not per frame.
/// @returns {Array}
function world_maps_portals_of(_id) {
    var _W = global.__wmaps;
    if (_id == _W.cur && _W.M != undefined) return _W.portals;
    var _out = [];
    var _structs = [];
    if (_id == WMAPS_OVERWORLD) {
        if (!world_loaded()) return _out;
        var _mp = world_meta_portals();
        for (var _i = 0; _i < array_length(_mp); _i++) {
            var _r = _mp[_i];
            var _rc = data_get(_r, "rect", [0, 0, 1, 1]);
            array_push(_out, { id: string(data_get(_r, "id", "")), kind: string(data_get(_r, "kind", "")), x: _rc[0], y: _rc[1], w: _rc[2], h: _rc[3],
                target_map: string(data_get(_r, "target_map", "")), target_entrance: string(data_get(_r, "target_entrance", "")) });
        }
        var _g = world_gen_structures();
        for (var _j = 0; _j < array_length(_g); _j++) array_push(_structs, [_g[_j].id, _g[_j].x, _g[_j].y, _g[_j].mirror == true]);
    } else {
        var _F = world_maps__file(_id);
        if (_F == undefined) return _out;
        var _fp = data_get(_F, "portals", []);
        for (var _k = 0; _k < array_length(_fp); _k++) {
            var _q = _fp[_k];
            var _qr = data_get(_q, "rect", [0, 0, 1, 1]);
            array_push(_out, { id: string(data_get(_q, "id", "portal" + string(_k))), kind: string(data_get(_q, "kind", "")), x: _qr[0], y: _qr[1], w: _qr[2], h: _qr[3],
                target_map: string(data_get(_q, "target_map", WMAPS_OVERWORLD)), target_entrance: string(data_get(_q, "target_entrance", "")) });
        }
        var _ss = data_get(_F, "structures", []);
        for (var _m = 0; _m < array_length(_ss); _m++) {
            var _at = data_get(_ss[_m], "at", [0, 0]);
            array_push(_structs, [string(data_get(_ss[_m], "id", "")), _at[0], _at[1], data_get(_ss[_m], "mirror", false) == true]);
        }
    }
    for (var _s = 0; _s < array_length(_structs); _s++) {
        var _row = data_row("structures", _structs[_s][0]);
        if (_row == undefined) continue;
        var _fpr = data_get(_row, "footprint", []);
        var _w = (is_array(_fpr) && array_length(_fpr) > 0 && is_string(_fpr[0])) ? string_length(_fpr[0]) : 1;
        var _ds = data_get(_row, "doors", []);
        for (var _d = 0; _d < array_length(_ds); _d++) {
            var _tm = string(data_get(_ds[_d], "target_map", ""));
            if (_tm == "") continue;
            var _da = data_get(_ds[_d], "at", [0, 0]);
            var _dx = _structs[_s][3] ? (_w - 1 - _da[0]) : _da[0];
            array_push(_out, { id: _structs[_s][0] + ".door" + string(_d), kind: "door", x: _structs[_s][1] + _dx, y: _structs[_s][2] + _da[1], w: 1, h: 1,
                target_map: _tm, target_entrance: string(data_get(_ds[_d], "target_entrance", "")) });
        }
    }
    return _out;
}

/// @function world_maps_overworld_pos()
/// @description Step 36: where the hero is on the overworld, in px: the focus there, else the spot the current small map
///              was entered from. Allocates: call when a screen opens, not per frame.
/// @returns {Struct} {x, y}
function world_maps_overworld_pos() {
    var _W = global.__wmaps;
    if (_W.cur == WMAPS_OVERWORLD) return { x: _W.fx, y: _W.fy };
    var _r = (_W.ret != undefined) ? _W.ret : world_maps__start_pos();
    return { x: _r.x, y: _r.y };
}

/// @function world_maps_location_key()
/// @returns {String} Text key of where the focus is (region on the overworld, the map's name key elsewhere)
function world_maps_location_key() {
    var _W = global.__wmaps;
    if (_W.cur != WMAPS_OVERWORLD) return "world.map." + _W.cur;
    var _r = world_track_region();
    if (_r < 0 && _W.fx >= 0) _r = world_region_at(world_tile_of(_W.fx), world_tile_of(_W.fy));
    return world_region(max(0, _r)).name_key;
}

/// @function world_set_focus(px, py, [facing])
/// @description The point the world streams / tracks / triggers portals around (world px). Clamped to the map.
function world_set_focus(_px, _py, _facing = undefined) {
    var _W = global.__wmaps;
    var _M = _W.M;
    if (_M != undefined) {
        _px = clamp(_px, 0, _M.w * TILE - 1);
        _py = clamp(_py, 0, _M.h * TILE - 1);
    }
    _W.fx = _px;
    _W.fy = _py;
    if (_facing != undefined) _W.facing = _facing;
}

/// @function world_focus_x()
/// @returns {Real}
function world_focus_x() { return global.__wmaps.fx; }

/// @function world_focus_y()
/// @returns {Real}
function world_focus_y() { return global.__wmaps.fy; }

/// @function world_maps_focus_tile()
/// @returns {Array} [tx, ty] of the focus
function world_maps_focus_tile() {
    var _W = global.__wmaps;
    return [world_tile_of(_W.fx), world_tile_of(_W.fy)];
}

// =====================================================================================
// Per frame
// =====================================================================================

/// @function world_update()
/// @description obj_game Step (after the state logic, before the camera): fade, portals, streaming, tracking.
///              Nothing runs while the world is not loaded, suspended or a load job is active.
function world_update() {
    if (!world_loaded() || world_job_active()) return;
    var _W = global.__wmaps;
    if (!_W.active || _W.suspended || _W.M == undefined) return;
    dev_prof_begin("world");
    var _tx = world_tile_of(_W.fx), _ty = world_tile_of(_W.fy);
    world_maps__fade_step();
    if (_W.fade.phase == 0) world_maps__portal_step(_tx, _ty);
    if (_W.cur == WMAPS_OVERWORLD && _W.M != undefined) {
        _tx = world_tile_of(_W.fx);
        _ty = world_tile_of(_W.fy);
        world_stream_update(_tx, _ty);
        world_track_update(_tx, _ty);
    }
    _W.last_fx = _W.fx;
    _W.last_fy = _W.fy;
    dev_prof_end("world");
}

/// Edge-triggered: a portal fires when the focus tile enters its rect (standing in it after arriving does not).
function world_maps__portal_step(_tx, _ty) {
    var _W = global.__wmaps;
    var _pi = world_maps__portal_at(_tx, _ty);
    if (_pi == _W.in_portal) return;
    _W.in_portal = _pi;
    if (_pi < 0) return;
    var _P = _W.portals[_pi];
    if (!_P.auto) return;
    var _why = map_enter(_P.target_map, _P.target_entrance);
    if (_why != "") log_warn("world", "portal " + _P.id + " -> " + _P.target_map + ": " + _why);
}

function world_maps__portal_at(_tx, _ty) {
    var _L = global.__wmaps.portals;
    for (var _i = 0; _i < array_length(_L); _i++) {
        var _P = _L[_i];
        if (_tx >= _P.x && _ty >= _P.y && _tx < _P.x + _P.w && _ty < _P.y + _P.h) return _i;
    }
    return -1;
}

// =====================================================================================
// map_enter (fade state machine)
// =====================================================================================

/// @function map_enter(id, [entrance])
/// @description Moves the world to map `id` at `entrance` (small maps: an entrance id of their file, "" = the first;
///              overworld: a world_meta entrance id, or "@return" = the exact spot the last small map was entered
///              from). Fade out world.fade_s -> stash the current map -> load + place -> fade in; input is in the
///              CUTSCENE context meanwhile. Events `map_leaving` {from, to, entrance} at the start and `map_entered`
///              {map_id, from, entrance, indoor, kind} when the fade-in ends.
/// @returns {String} "" if started, else the reason
function map_enter(_id, _entrance = "") {
    var _W = global.__wmaps;
    var _why = world_maps__can_enter(_id, _entrance);
    if (_why != "") return _why;
    if (_W.cur == WMAPS_OVERWORLD) _W.ret = { x: _W.last_fx, y: _W.last_fy, facing: _W.facing };   // "@return" spot
    var _F = _W.fade;
    _F.phase = 1;
    _F.t = 0;
    _F.alpha = 0;
    _F.to = _id;
    _F.ent = _entrance;
    _F.from = _W.cur;
    input_ctx_push(InputCtx.CUTSCENE, WMAPS_FADE_CTX);
    var _p = evt_scratch();
    _p.from = _W.cur;
    _p.to = _id;
    _p.entrance = _entrance;
    evt_emit("map_leaving", _p);
    log_info("world", "map_enter " + _id + (_entrance != "" ? " @ " + _entrance : "") + " (from " + _W.cur + ")");
    return "";
}

function world_maps__can_enter(_id, _entrance) {
    var _W = global.__wmaps;
    if (!world_loaded()) return "the world is not loaded";
    if (!_W.active || _W.suspended) return "the world is not active (test scene)";
    if (_W.fade.phase != 0) return "a map transition is already running";
    if (world_job_active()) return "the world is loading";
    var _row = data_row("maps", _id);
    if (_row == undefined) return "unknown map '" + string(_id) + "' (data/maps.json)";
    if (_id == _W.cur) return "already on " + _id;
    if (_id == WMAPS_OVERWORLD) {
        if (_entrance != "" && _entrance != WMAPS_RETURN && world_entrance_overworld(_entrance) == undefined)
            return "overworld has no entrance '" + _entrance + "' (world_meta entrances)";
    } else {
        var _F = world_maps__file(_id);
        if (_F == undefined) return "map file of '" + _id + "' missing or invalid (see the log)";
        if (_entrance != "" && world_maps__file_entrance(_F, _entrance) == undefined) return _id + " has no entrance '" + _entrance + "'";
    }
    return "";
}

/// Fade: 1 = out (alpha 0 -> 1), then the switch runs, 3 = in (alpha 1 -> 0). Fixed DT.
function world_maps__fade_step() {
    var _W = global.__wmaps;
    var _F = _W.fade;
    if (_F.phase == 0) return;
    var _d = world_cfg().fade_s;
    _F.t += DT;
    if (_F.phase == 1) {
        _F.alpha = min(1, _F.t / _d);
        if (_F.t + 0.0001 < _d) return;
        _F.alpha = 1;
        world_maps__switch(_F.to, _F.ent);
        _F.phase = 3;
        _F.t = 0;
        return;
    }
    _F.alpha = max(0, 1 - _F.t / _d);
    if (_F.t + 0.0001 < _d) return;
    _F.alpha = 0;
    _F.phase = 0;
    input_ctx_remove(WMAPS_FADE_CTX);
    var _row = world_maps_current_row();
    var _p = evt_scratch();
    _p.map_id = _W.cur;
    _p.from = _F.from;
    _p.entrance = _F.ent;
    _p.indoor = data_get(_row, "indoor", false) == true;
    _p.kind = string(data_get(_row, "kind", ""));
    evt_emit("map_entered", _p);
}

/// GUI: black fade (drawn over everything while a transition runs).
function world_maps__draw_fade() {
    if (!variable_global_exists("__wmaps") || global.__wmaps == undefined) return;
    var _a = global.__wmaps.fade.alpha;
    if (_a <= 0) return;
    render_rect(0, 0, render_gui_w(), render_gui_h(), c_black, _a);
}

// =====================================================================================
// Switch (instant): leave the current map (stash), enter the target (load, place)
// =====================================================================================

/// @function world_maps_switch_now(id, [entrance])
/// @description Instant switch without a fade (tests, console). Same rules as map_enter.
/// @returns {String} "" or the reason
function world_maps_switch_now(_id, _entrance = "") {
    var _W = global.__wmaps;
    var _why = world_maps__can_enter(_id, _entrance);
    if (_why != "") return _why;
    if (_W.cur == WMAPS_OVERWORLD) _W.ret = { x: _W.last_fx, y: _W.last_fy, facing: _W.facing };
    world_maps__switch(_id, _entrance);
    return "";
}

function world_maps__switch(_id, _entrance) {
    var _W = global.__wmaps;
    var _t0 = get_timer();
    var _from = _W.cur;
    world_maps__leave_current();
    var _pos = undefined;
    if (_id == WMAPS_OVERWORLD) {
        if (_entrance == WMAPS_RETURN || _entrance == "") _pos = _W.ret;
        else {
            var _e = world_entrance_overworld(_entrance);
            if (_e != undefined) _pos = { x: world_tile_center_px(_e.x), y: world_tile_center_px(_e.y), facing: _e.facing };
        }
        if (_pos == undefined) _pos = world_maps__start_pos();
        _W.cur = WMAPS_OVERWORLD;
        world_maps__enter_overworld(_pos.x, _pos.y, _pos.facing);
    } else {
        if (!world_maps__enter_small(_id, _entrance, -1, -1, "")) {
            var _rp = (_W.ret != undefined) ? _W.ret : world_maps__start_pos();
            _W.cur = WMAPS_OVERWORLD;
            world_maps__enter_overworld(_rp.x, _rp.y, _rp.facing);
        }
    }
    _W.switches += 1;
    _W.last_switch_ms = (get_timer() - _t0) / 1000;
    log_info("world", "map switch " + _from + " -> " + _W.cur + " in " + string_format(_W.last_switch_ms, 1, 1) + " ms");
}

/// @function world_maps_set_return(px, py, facing)
/// @description Step 40: where the next switch back to the overworld arrives ("@return").
function world_maps_set_return(_px, _py, _facing) {
    global.__wmaps.ret = { x: _px, y: _py, facing: _facing };
}

/// @function world_maps_start_point()
/// @description The new-game spawn on the overworld {x, y (px), facing}: the Mournvale village centre. Used by the
///              respawn when no Grave Shrine is activated yet. TODO(step-42): the first story shrine replaces it.
/// @returns {Struct}
function world_maps_start_point() {
    return world_maps__start_pos();
}

/// Overworld start position: the Mournvale village centre (Greymoor, levels 1-10; owner decision, Step 21), else the
/// world_meta start. Tile centre; the hero spawn nudges off anything solid.
function world_maps__start_pos() {
    var _s = world_settlement("mournvale") ?? data_get(world_meta(), "start", { x: 1024, y: 1024 });
    return { x: world_tile_center_px(_s.x), y: world_tile_center_px(_s.y), facing: "down" };
}

/// Stashes / stores the current map and leaves nothing active. Overworld -> ow_jstash + ow_bstash (save sources set);
/// small map -> states[id] by name, map destroyed, journal cleared.
function world_maps__leave_current() {
    var _W = global.__wmaps;
    if (_W.M == undefined) return;
    if (_W.cur == WMAPS_OVERWORLD) {
        world_stream_detach();
        bld_detach();
        _W.ow_bstash = bld_take_pending();
        if (_W.ow_jstash != -1) map_journal_stash_free(_W.ow_jstash);
        _W.ow_jstash = map_journal_stash();
        map_journal_set_save_source(_W.ow_jstash);
        bld_set_save_source(world_maps__ow_bld_source);
        map_set_active(undefined);
    } else {
        _W.states[$ _W.cur] = world_maps__capture_small();
        bld_detach();
        bld_take_pending();
        map_set_active(undefined);
        map_destroy(_W.M);
        map_journal_clear();
    }
    _W.M = undefined;
    _W.portals = [];
    _W.in_portal = -1;
}

/// Drops the current map WITHOUT storing anything (a load replaced the data). Stashes are left alone.
function world_maps__drop_current() {
    var _W = global.__wmaps;
    if (_W.M == undefined) return;
    if (_W.cur == WMAPS_OVERWORLD) world_stream_detach();
    map_set_active(undefined);
    if (_W.M != _W.ow) map_destroy(_W.M);
    _W.M = undefined;
    _W.portals = [];
    _W.in_portal = -1;
}

/// bld save source while the overworld is stashed.
function world_maps__ow_bld_source() {
    var _W = global.__wmaps;
    if (_W.cur == WMAPS_OVERWORLD && _W.M != undefined) return undefined;
    return (_W.ow_bstash != undefined) ? _W.ow_bstash : { records: [], meta: {} };
}

/// Overworld becomes active at (px, py): its journal + structures come back from the stashes, chunks within the
/// warm-up radius load synchronously, portals = world_meta portals + doors with target_map.
function world_maps__enter_overworld(_px, _py, _facing) {
    var _W = global.__wmaps;
    if (_W.ow == undefined) _W.ow = map_create(WORLD_TILES, WORLD_TILES, WMAPS_OVERWORLD, false);
    if (_W.ow_jstash != -1) { map_journal_unstash(_W.ow_jstash); _W.ow_jstash = -1; }
    map_journal_set_save_source(-1);
    bld_set_save_source(undefined);
    bld_set_pending(_W.ow_bstash);
    _W.ow_bstash = undefined;
    _W.cur = WMAPS_OVERWORLD;
    _W.M = _W.ow;
    map_set_active(_W.ow);
    town_ensure_all();                                   // Step 43: towns are drawn over the world file
    _W.ow.overlay = town_overlay_chunk;
    bld_attach(_W.ow, town_gen_structures(world_gen_structures()));
    town_adopt_pinned();
    world_stream_attach(_W.ow);
    world_set_focus(_px, _py, _facing);
    world_maps__place_camera();
    var _ring = world_stream_ring(world_cfg().warm_r);
    var _cx = world_chunk_of(world_tile_of(_W.fx)), _cy = world_chunk_of(world_tile_of(_W.fy));
    for (var _i = 0; _i < array_length(_ring) div 2; _i++) world_stream_load_chunk(_cx + _ring[_i * 2], _cy + _ring[_i * 2 + 1]);
    world_stream_flush_events();
    world_maps__rebuild_portals();
    world_track_reset();
}

/// A small map becomes active: built from its file, its saved edits re-applied (or its file structures placed on the
/// first visit), focus at the entrance (or at px, py when >= 0). False if the file is broken (logged).
function world_maps__enter_small(_id, _entrance, _px, _py, _facing) {
    var _W = global.__wmaps;
    var _F = world_maps__file(_id);
    if (_F == undefined) { log_error("world", "map " + _id + ": file missing or invalid - staying on the overworld"); return false; }
    var _M = world_maps__build_small(_id, _F);
    if (_M == undefined) return false;
    _W.cur = _id;
    _W.M = _M;
    map_journal_clear();
    map_set_active(_M);
    var _st = _W.states[$ _id];
    if (is_struct(_st)) {
        map_journal_load_entries(world_maps__journal_from_names(data_get(_st, "journal", [])));
        map_journal_apply(_M);
        bld_set_pending(world_maps__bld_from_names(data_get(_st, "bld", undefined)));
        bld_attach(_M);
    } else {
        bld_set_pending(undefined);
        bld_attach(_M);
        var _ss = data_get(_F, "structures", []);
        for (var _s = 0; _s < array_length(_ss); _s++) {
            var _sr = _ss[_s];
            var _at = data_get(_sr, "at", [0, 0]);
            if (bld_place_unchecked(string(data_get(_sr, "id", "")), _at[0], _at[1], data_get(_sr, "mirror", false) == true) < 0)
                log_warn("world", "map " + _id + " :: structures[" + string(_s) + "] :: id :: '" + string(data_get(_sr, "id", "")) + "' could not be placed");
        }
        _W.states[$ _id] = { journal: [], bld: undefined };
    }
    if (_px < 0) {
        var _e = (_entrance != "") ? world_maps__file_entrance(_F, _entrance) : undefined;
        var _es = data_get(_F, "entrances", []);
        if (_e == undefined && array_length(_es) > 0) _e = _es[0];
        var _at2 = (_e != undefined) ? data_get(_e, "at", [1, 1]) : [1, 1];
        _px = world_tile_center_px(_at2[0]);
        _py = world_tile_center_px(_at2[1]);
        _facing = (_e != undefined) ? string(data_get(_e, "facing", "down")) : "down";
    }
    world_set_focus(_px, _py, (_facing == "") ? undefined : _facing);
    world_maps__place_camera();
    world_maps__rebuild_portals();
    return true;
}

/// Camera bounds = the map; snapped to the focus.
function world_maps__place_camera() {
    var _W = global.__wmaps;
    if (_W.M == undefined) return;
    cam_set_bounds(0, 0, _W.M.w * TILE, _W.M.h * TILE);
    cam_snap(_W.fx, _W.fy);
    _W.last_fx = _W.fx;
    _W.last_fy = _W.fy;
}

/// Portals of the current map; the one the focus stands in on arrival is armed only after leaving it.
function world_maps__rebuild_portals() {
    var _W = global.__wmaps;
    _W.portals = [];
    if (_W.cur == WMAPS_OVERWORLD) {
        var _mp = world_meta_portals();
        for (var _i = 0; _i < array_length(_mp); _i++) {
            var _r = _mp[_i];
            var _rc = data_get(_r, "rect", [0, 0, 1, 1]);
            array_push(_W.portals, { id: string(_r.id), kind: string(data_get(_r, "kind", "")), x: _rc[0], y: _rc[1], w: _rc[2], h: _rc[3],
                target_map: string(data_get(_r, "target_map", "")), target_entrance: string(data_get(_r, "target_entrance", "")),
                auto: data_get(_r, "auto", true) == true, src: "world_meta" });
        }
    } else {
        var _F = world_maps__file(_W.cur);
        var _fp = data_get(_F, "portals", []);
        for (var _j = 0; _j < array_length(_fp); _j++) {
            var _q = _fp[_j];
            var _qr = data_get(_q, "rect", [0, 0, 1, 1]);
            array_push(_W.portals, { id: string(data_get(_q, "id", "portal" + string(_j))), kind: string(data_get(_q, "kind", "")),
                x: _qr[0], y: _qr[1], w: _qr[2], h: _qr[3], target_map: string(data_get(_q, "target_map", WMAPS_OVERWORLD)),
                target_entrance: string(data_get(_q, "target_entrance", "")), auto: data_get(_q, "auto", true) == true, src: "file" });
        }
    }
    // structure doors with target_map (Step 09 door data) -> door portals on the door cell
    var _L = bld_list();
    for (var _k = 0; _k < array_length(_L); _k++) {
        var _I = _L[_k];
        var _D = _I.C.doors;
        for (var _d = 0; _d < array_length(_D); _d++) {
            if (_D[_d].target_map == "") continue;
            array_push(_W.portals, { id: _I.def_id + "#" + string(_I.uid) + ".door" + string(_d), kind: "door",
                x: _I.x + _D[_d].x, y: _I.y + _D[_d].y, w: 1, h: 1, target_map: _D[_d].target_map,
                target_entrance: _D[_d].target_entrance, auto: true, src: "structure" });
        }
    }
    _W.in_portal = world_maps__portal_at(world_tile_of(_W.fx), world_tile_of(_W.fy));
}

// =====================================================================================
// Small-map files
// =====================================================================================

/// Parsed + checked small-map file (cached). undefined when missing / invalid (errors logged as file :: field :: msg).
function world_maps__file(_id) {
    var _W = global.__wmaps;
    var _c = _W.files[$ _id];
    if (_c != undefined) return is_struct(_c) ? _c : undefined;
    var _row = data_row("maps", _id);
    if (_row == undefined || _id == WMAPS_OVERWORLD) return undefined;
    var _rel = string(data_get(_row, "source", ""));
    var _F = data_load_json(_rel);
    var _errs = [];
    if (!is_struct(_F)) array_push(_errs, "- :: unreadable");
    else world_maps__check_file(_F, _row, _errs);
    if (array_length(_errs) > 0) {
        for (var _i = 0; _i < array_length(_errs); _i++) log_error("world", _rel + " :: " + _errs[_i]);
        _W.files[$ _id] = false;
        return undefined;
    }
    _W.files[$ _id] = _F;
    return _F;
}

/// Errors "field :: message" of a small-map file (sizes, rows, legend names, props, entrances, portals).
function world_maps__check_file(_F, _row, _errs) {
    var _sz = data_get(_F, "size", undefined);
    var _rs = data_get(_row, "size", [0, 0]);
    if (!is_array(_sz) || array_length(_sz) != 2) { array_push(_errs, "size :: must be [w, h]"); return; }
    if (_sz[0] != _rs[0] || _sz[1] != _rs[1]) array_push(_errs, "size :: " + string(_sz[0]) + "x" + string(_sz[1]) + " differs from maps.json " + string(_rs[0]) + "x" + string(_rs[1]));
    var _rows = data_get(_F, "rows", undefined);
    if (!is_array(_rows) || array_length(_rows) != _sz[1]) { array_push(_errs, "rows :: must be " + string(_sz[1]) + " strings"); return; }
    for (var _y = 0; _y < array_length(_rows); _y++) if (!is_string(_rows[_y]) || string_length(_rows[_y]) != _sz[0])
        array_push(_errs, "rows[" + string(_y) + "] :: must be " + string(_sz[0]) + " characters");
    var _leg = data_get(_F, "legend", undefined);
    if (!is_struct(_leg)) { array_push(_errs, "legend :: must be an object"); return; }
    if (map_terrain_id(string(data_get(_F, "base", "void_abyss"))) < 0) array_push(_errs, "base :: unknown terrain '" + string(data_get(_F, "base", "")) + "'");
    var _keys = variable_struct_get_names(_leg);
    for (var _k = 0; _k < array_length(_keys); _k++) {
        var _e = _leg[$ _keys[_k]];
        if (string_length(_keys[_k]) != 1 || !is_struct(_e)) { array_push(_errs, "legend." + _keys[_k] + " :: keys are single characters with an object value"); continue; }
        var _t = _e[$ "terrain"];
        if (is_string(_t) && map_terrain_id(_t) < 0) array_push(_errs, "legend." + _keys[_k] + ".terrain :: unknown terrain '" + _t + "'");
        var _p = _e[$ "prop"];
        if (is_string(_p) && map_prop_id(_p) <= 0) array_push(_errs, "legend." + _keys[_k] + ".prop :: unknown prop '" + _p + "'");
        var _wl = _e[$ "wall"];
        if (is_string(_wl) && map_prop_id(_wl + "_wall_m0") <= 0) array_push(_errs, "legend." + _keys[_k] + ".wall :: no wall pieces for culture '" + _wl + "'");
    }
    for (var _y2 = 0; _y2 < array_length(_rows); _y2++) {
        if (!is_string(_rows[_y2])) continue;
        for (var _x = 1; _x <= string_length(_rows[_y2]); _x++) {
            var _ch = string_char_at(_rows[_y2], _x);
            if (_ch != " " && !variable_struct_exists(_leg, _ch)) { array_push(_errs, "rows[" + string(_y2) + "] :: character '" + _ch + "' is not in the legend"); break; }
        }
    }
    var _pr = data_get(_F, "props", []);
    for (var _i = 0; _i < array_length(_pr); _i++) {
        var _q = _pr[_i];
        var _at = data_get(_q, "at", undefined);
        if (map_prop_id(string(data_get(_q, "prop", ""))) <= 0) array_push(_errs, "props[" + string(_i) + "].prop :: unknown prop '" + string(data_get(_q, "prop", "")) + "'");
        if (!is_array(_at) || _at[0] < 0 || _at[1] < 0 || _at[0] >= _sz[0] || _at[1] >= _sz[1]) array_push(_errs, "props[" + string(_i) + "].at :: outside the map");
    }
    var _en = data_get(_F, "entrances", []);
    if (!is_array(_en) || array_length(_en) == 0) array_push(_errs, "entrances :: at least one entrance");
    else for (var _j = 0; _j < array_length(_en); _j++) {
        var _a = data_get(_en[_j], "at", undefined);
        if (!is_string(data_get(_en[_j], "id", undefined))) array_push(_errs, "entrances[" + string(_j) + "].id :: missing");
        if (!is_array(_a) || _a[0] < 0 || _a[1] < 0 || _a[0] >= _sz[0] || _a[1] >= _sz[1]) array_push(_errs, "entrances[" + string(_j) + "].at :: outside the map");
    }
    var _po = data_get(_F, "portals", []);
    for (var _k2 = 0; _k2 < array_length(_po); _k2++) {
        var _tm = string(data_get(_po[_k2], "target_map", ""));
        if (data_row("maps", _tm) == undefined) array_push(_errs, "portals[" + string(_k2) + "].target_map :: unknown map '" + _tm + "'");
        var _rc = data_get(_po[_k2], "rect", undefined);
        if (!is_array(_rc) || array_length(_rc) != 4 || _rc[2] < 1 || _rc[3] < 1) array_push(_errs, "portals[" + string(_k2) + "].rect :: must be [x, y, w, h]");
    }
}

function world_maps__file_entrance(_F, _id) {
    var _en = data_get(_F, "entrances", []);
    for (var _i = 0; _i < array_length(_en); _i++) if (string(data_get(_en[_i], "id", "")) == _id) return _en[_i];
    return undefined;
}

/// Map from a checked file: legend terrain / props, walls through the bld wall-piece rule (face / wall masks of
/// the culture, like structure walls), the props list; bulk-filled (no journal).
function world_maps__build_small(_id, _F) {
    var _w = _F.size[0], _h = _F.size[1];
    var _M = map_create(_w, _h, _id);
    var _base = map_terrain_id(string(data_get(_F, "base", "void_abyss")));
    var _leg = _F.legend;
    var _rows = _F.rows;
    var _C = { w: _w, h: _h, kind: array_create(_w * _h, 0), wcul: array_create(_w * _h, "") };
    for (var _y = 0; _y < _h; _y++) {
        for (var _x = 0; _x < _w; _x++) {
            var _ch = string_char_at(_rows[_y], _x + 1);
            var _t = _base;
            var _e = (_ch == " ") ? undefined : _leg[$ _ch];
            if (is_struct(_e)) {
                if (is_string(_e[$ "terrain"])) _t = map_terrain_id(_e.terrain);
                if (is_string(_e[$ "wall"])) { _C.kind[_y * _w + _x] = 1; _C.wcul[_y * _w + _x] = _e.wall; }
                if (is_string(_e[$ "prop"])) map_bulk_set(_M, MapLayer.OBJECT, _x, _y, map_prop_id(_e.prop));
            }
            map_bulk_set(_M, MapLayer.TERRAIN, _x, _y, max(0, _t));
        }
    }
    for (var _i = 0; _i < _w * _h; _i++) {
        if (_C.kind[_i] == 0) continue;
        var _pid = map_prop_id(bld__wall_piece(_C, _i mod _w, _i div _w));
        if (_pid > 0) map_bulk_set(_M, MapLayer.OBJECT, _i mod _w, _i div _w, _pid);
    }
    var _pr = data_get(_F, "props", []);
    for (var _p = 0; _p < array_length(_pr); _p++) map_bulk_set(_M, MapLayer.OBJECT, _pr[_p].at[0], _pr[_p].at[1], map_prop_id(_pr[_p].prop));
    map_bulk_finish(_M);
    return _M;
}

// =====================================================================================
// Small-map state by name (journal entries, structure records)
// =====================================================================================

/// Live state of the current small map, by name.
function world_maps__capture_small() {
    return { journal: world_maps__journal_to_names(map_journal_entries()), bld: world_maps__bld_to_names(bld_snapshot_now()) };
}

function world_maps__journal_to_names(_e) {
    var _out = array_create(array_length(_e));
    for (var _i = 0; _i < array_length(_e); _i++) {
        var _r = _e[_i];
        var _nm = (_r[0] == MapLayer.TERRAIN) ? map_terrain_name(_r[3]) : map_prop_name(_r[3]);
        _out[_i] = [_r[0], _r[1], _r[2], _nm];
    }
    return _out;
}

function world_maps__journal_from_names(_e) {
    var _out = [];
    var _drop = 0;
    if (!is_array(_e)) return _out;
    for (var _i = 0; _i < array_length(_e); _i++) {
        var _r = _e[_i];
        if (!is_array(_r) || array_length(_r) < 4) { _drop += 1; continue; }
        var _v = -1;
        if (_r[0] == MapLayer.TERRAIN) _v = map_terrain_id(string(_r[3]));
        else if (_r[0] == MapLayer.OBJECT || _r[0] == MapLayer.ABOVE) _v = (_r[3] == "") ? 0 : map_prop_id(string(_r[3]));
        if (_v < 0 || (_v == 0 && _r[3] != "" && _r[0] != MapLayer.TERRAIN)) { _drop += 1; continue; }
        array_push(_out, [_r[0], _r[1], _r[2], _v]);
    }
    if (_drop > 0) log_warn("world", "small map edits: " + string(_drop) + " dropped (names no longer in the art registry)");
    return _out;
}

function world_maps__bld_to_names(_P) {
    if (!is_struct(_P)) return undefined;
    var _recs = [];
    for (var _i = 0; _i < array_length(_P.records); _i++) {
        var _r = _P.records[_i];
        var _n = array_length(_r.ut);
        var _ut = array_create(_n, ""), _uo = array_create(_n, ""), _ua = array_create(_n, "");
        for (var _c = 0; _c < _n; _c++) {
            _ut[_c] = (_r.ut[_c] < 0) ? "" : map_terrain_name(_r.ut[_c]);
            _uo[_c] = map_prop_name(_r.uo[_c]);
            _ua[_c] = map_prop_name(_r.ua[_c]);
        }
        array_push(_recs, { def: _r.def, uid: _r.uid, x: _r.x, y: _r.y, mirror: _r.mirror, state: _r.state, w: _r.w, h: _r.h, ut: _ut, uo: _uo, ua: _ua });
    }
    return { records: _recs, meta: util_deep_copy(_P.meta) };
}

function world_maps__bld_from_names(_P) {
    if (!is_struct(_P)) return undefined;
    var _recs = [];
    var _rs = data_get(_P, "records", []);
    for (var _i = 0; _i < array_length(_rs); _i++) {
        var _r = _rs[_i];
        var _n = array_length(_r.ut);
        var _ut = array_create(_n, -1), _uo = array_create(_n, 0), _ua = array_create(_n, 0);
        for (var _c = 0; _c < _n; _c++) {
            _ut[_c] = (_r.ut[_c] == "") ? -1 : max(0, map_terrain_id(_r.ut[_c]));
            _uo[_c] = (_r.uo[_c] == "") ? 0 : max(0, map_prop_id(_r.uo[_c]));
            _ua[_c] = (_r.ua[_c] == "") ? 0 : max(0, map_prop_id(_r.ua[_c]));
        }
        array_push(_recs, { def: _r.def, uid: _r.uid, x: _r.x, y: _r.y, mirror: _r.mirror == true, state: _r.state, w: _r.w, h: _r.h, ut: _ut, uo: _uo, ua: _ua });
    }
    return { records: _recs, meta: util_deep_copy(data_get(_P, "meta", {})) };
}

// =====================================================================================
// Boot, suspend / resume, teleport
// =====================================================================================

/// @function world_maps_boot_enter()
/// @description Load job phase 2: the overworld's journal / structures (new game or loaded) go to the stashes, then
///              the saved location (or the world_meta start) becomes active.
function world_maps_boot_enter() {
    var _W = global.__wmaps;
    world_maps__adopt_loaded(_W.pending_load);
    _W.pending_load = undefined;
    _W.active = true;
    _W.suspended = false;
    world_maps__enter_current();
}

/// The journal / bld pending just restored (new game or load) belong to the overworld: stash them, then take the
/// location + small-map states of L (maps module data, or undefined = new game).
function world_maps__adopt_loaded(_L) {
    var _W = global.__wmaps;
    if (_W.ow_jstash != -1) map_journal_stash_free(_W.ow_jstash);
    _W.ow_jstash = map_journal_stash();
    _W.ow_bstash = bld_take_pending();
    map_journal_set_save_source(_W.ow_jstash);
    bld_set_save_source(world_maps__ow_bld_source);
    _W.states = is_struct(data_get(_L, "states", undefined)) ? _L.states : {};
    var _r = data_get(_L, "ret", undefined);
    _W.ret = is_struct(_r) ? { x: data_get(_r, "x", 0), y: data_get(_r, "y", 0), facing: string(data_get(_r, "facing", "down")) } : undefined;
    var _cur = string(data_get(_L, "cur", WMAPS_OVERWORLD));
    if (data_row("maps", _cur) == undefined) { if (_L != undefined) log_warn("world", "saved map '" + _cur + "' no longer exists - back to the overworld"); _cur = WMAPS_OVERWORLD; }
    _W.cur = _cur;
    var _sp = world_maps__start_pos();
    _W.fx = data_get(_L, "fx", (_cur == WMAPS_OVERWORLD) ? _sp.x : -1);
    _W.fy = data_get(_L, "fy", (_cur == WMAPS_OVERWORLD) ? _sp.y : -1);
    _W.facing = string(data_get(_L, "facing", "down"));
    if (_W.cur != WMAPS_OVERWORLD && (_W.ret == undefined)) _W.ret = _sp;
}

/// Enters _W.cur at the focus (stashed overworld data is restored by enter_overworld).
function world_maps__enter_current() {
    var _W = global.__wmaps;
    if (_W.cur == WMAPS_OVERWORLD) {
        world_maps__enter_overworld(_W.fx, _W.fy, _W.facing);
    } else if (!world_maps__enter_small(_W.cur, "", _W.fx, _W.fy, _W.facing)) {
        var _rp = (_W.ret != undefined) ? _W.ret : world_maps__start_pos();
        world_maps__enter_overworld(_rp.x, _rp.y, _rp.facing);
    }
}

/// @function world_suspend()
/// @description A test scene takes over the map system (RENDER_TEST, ART_TEST, MAP_DEMO): the current map is stashed
///              (overworld) or stored (small map) and nothing stays active; the overworld's journal / structures stay
///              savable through the save sources. world_resume restores the same place.
function world_suspend() {
    var _W = global.__wmaps;
    if (!_W.active || _W.suspended) return;
    if (_W.fade.phase != 0) { input_ctx_remove(WMAPS_FADE_CTX); _W.fade.phase = 0; _W.fade.alpha = 0; }
    world_maps__leave_current();
    if (_W.ow_jstash == -1) {               // left a small map: the overworld was already stashed
        _W.ow_jstash = map_journal_stash();
        map_journal_set_save_source(_W.ow_jstash);
    }
    bld_set_pending(_W.other_pending);      // structures of the demo map (Step 09 keeps them across demo runs)
    _W.other_pending = undefined;
    cam_clear_bounds();
    _W.suspended = true;
    log_info("world", "suspended on " + _W.cur + " (test scene)");
}

/// @function world_resume()
/// @description Back from a test scene: the stored place becomes active again.
function world_resume() {
    var _W = global.__wmaps;
    if (!_W.active || !_W.suspended) return;
    _W.other_pending = bld_take_pending();
    map_journal_clear();
    _W.suspended = false;
    world_maps__enter_current();
    log_info("world", "resumed on " + _W.cur);
}

/// @function world_teleport(tx, ty)
/// @description Moves the focus to a tile of the current map (clamped). On the overworld, a target whose chunk is not
///              resident starts the warm-up job (state LOADING with a progress readout, then back). Region tracking
///              restarts without hysteresis.
/// @returns {String} "" or the reason
function world_teleport(_tx, _ty) {
    var _W = global.__wmaps;
    if (!world_maps_active()) return "the world is not active";
    if (_W.fade.phase != 0) return "a map transition is running";
    if (world_job_active()) return "the world is loading";
    var _M = _W.M;
    _tx = clamp(floor(_tx), 0, _M.w - 1);
    _ty = clamp(floor(_ty), 0, _M.h - 1);
    world_set_focus(world_tile_center_px(_tx), world_tile_center_px(_ty));
    cam_snap(_W.fx, _W.fy);
    _W.last_fx = _W.fx;
    _W.last_fy = _W.fy;
    _W.in_portal = world_maps__portal_at(_tx, _ty);
    if (_W.cur == WMAPS_OVERWORLD) {
        world_track_reset();
        if (!map_chunk_resident(_M, world_chunk_of(_tx), world_chunk_of(_ty)) && instance_exists(obj_game)) {
            world_job_warm(_tx, _ty, obj_game.state);
            with (obj_game) state_change(GameState.LOADING);
        }
    }
    return "";
}

// =====================================================================================
// Save module `maps` (order 120) + fix-up
// =====================================================================================

/// {format, cur, fx, fy, facing, ret, states: {id: {journal, bld}}} (the current small map's live state included).
function world_maps__save() {
    var _W = global.__wmaps;
    var _states = {};
    var _ids = variable_struct_get_names(_W.states);
    for (var _i = 0; _i < array_length(_ids); _i++) _states[$ _ids[_i]] = _W.states[$ _ids[_i]];
    if (_W.cur != WMAPS_OVERWORLD && _W.M != undefined && !_W.suspended) _states[$ _W.cur] = world_maps__capture_small();
    return { format: 1, cur: _W.cur, fx: _W.fx, fy: _W.fy, facing: _W.facing, ret: _W.ret, states: _states };
}

function world_maps__on_new_game(_p) {
    world_maps__after_load();
}

function world_maps__load(_d, _bufs) {
    var _W = global.__wmaps;
    if (_d != undefined && (!is_struct(_d) || !is_string(_d[$ "cur"]))) throw ("maps: malformed data");
    _W.pending_load = _d;               // undefined = new game (start position, no small-map state)
    _W.files = {};                      // map files re-read (dev edits between loads)
}

/// Fix-up after every module loaded: the loaded journal / structures (world_delta, structures) belong to the overworld;
/// the current map is dropped (nothing stored: the load replaced it) and the saved place entered.
function world_maps__after_load() {
    var _W = global.__wmaps;
    if (!world_loaded() || !_W.active) return;           // the boot load job adopts pending_load
    if (_W.fade.phase != 0) { input_ctx_remove(WMAPS_FADE_CTX); _W.fade.phase = 0; _W.fade.alpha = 0; }
    if (!_W.suspended) world_maps__drop_current();
    world_maps__adopt_loaded(_W.pending_load);
    _W.pending_load = undefined;
    if (!_W.suspended) world_maps__enter_current();
    log_info("world", "after load: on " + _W.cur + " at " + string(floor(_W.fx / TILE)) + "," + string(floor(_W.fy / TILE))
        + (_W.suspended ? " (entered when the test scene ends)" : ""));
}
