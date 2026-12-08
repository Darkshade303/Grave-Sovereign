/// scr_craft_world (IDE folder Items) — Step 34 part B: stations in the world (drawing, interaction, lights), stations
/// made by building furniture and data/station_places.json, the campfire kit and the carried torch.
/// The records themselves live in scr_craft_stations. Docs: docs/systems/crafting.md.

#macro CRAFTW_OWNER "craftw"
#macro CRAFT_TORCH_OWNER "torch"

/// @function craft_world_init()
/// @description Boot, after craft_init, actor_interact_init, asset_init, light_init.
function craft_world_init() {
    global.__craftw = {
        dirty: true, map: "", bld_n: -1, open_key: "",
        torch: undefined, torch_ver: -1, light: -1, blocked: [], block_t: 0,
        drawer: rq_drawer_register("craft_station", craft__draw), art: {}
    };
    data_register_type("station_places", "data/station_places.json", craft__validate_place);
    actor_interact_handler_register("craft_use", craft__do_use);
    inv_effect_register("place_station", craft__fx_place);
    inv_effect_register("toggle_light", craft__fx_torch);
    evt_on("equip_changed", CRAFT_TORCH_OWNER, craft__torch_on_equip);
    sched_register("craft.expire", craft__on_expire);
    render_register(RenderPass.ENTITIES, CRAFTW_OWNER, craft__submit, 24);
    evt_on("load_finished", CRAFTW_OWNER, craft__on_reset);
    evt_on("save_new_game_started", CRAFTW_OWNER, craft__on_reset);
}

function craft__validate_place(_row, _errs) {
    data_check(_row, "type", "string", true, _errs);
    data_check(_row, "map_id", "string", true, _errs);
    data_check(_row, "tile_x", "number", true, _errs);
    data_check(_row, "tile_y", "number", true, _errs);
}

function craft__on_reset(_p) { craft_world_dirty(); }

/// @function craft_world_dirty()
/// @description Rebuilds station interactables and lights next frame (after adding or removing a station).
function craft_world_dirty() {
    if (!variable_global_exists("__craftw")) return;
    global.__craftw.dirty = true;
    global.__craftw.torch_ver = -1;
}

/// @function craft_world_update()
/// @description obj_game Step: follows map changes, moves the torch light, opens a station screen on request.
function craft_world_update() {
    var _W = global.__craftw;
    var _h = actor_player_hero();
    if (_h == undefined) return;
    var _map = actor_current_map_id();
    if (_W.dirty || _map != _W.map || bld_count() != _W.bld_n) craft__world_rebuild(_map);
    _W.block_t += 1;
    if (_W.block_t >= 30) craft__block();           // chunks that stream in again have forgotten the blockers
    craft__torch_tick();
    craft__torch_light(_h);
    if (_W.open_key != "") {
        var _st = craft_station_find(_W.open_key);
        _W.open_key = "";
        var _inv = ui_find_screen("inventory");
        if (_inv != undefined) ui_pop(_inv);
        if (_st != undefined) ui_craft_open(_st);
    }
}

/// True when a furniture prop name ("stove", "imperial_altar") makes a station of this row.
function craft__furniture_matches(_row, _name) {
    var _list = data_get(_row, "furniture", []);
    for (var _i = 0; _i < array_length(_list); _i++) {
        var _f = _list[_i];
        if (_name == _f) return true;
        var _n = string_length(_name), _k = string_length(_f);
        if (_n > _k && string_copy(_name, _n - _k, _k + 1) == "_" + _f) return true;
    }
    return false;
}

/// Creates the records of fixed stations on this map, then one interactable and light per station.
function craft__world_rebuild(_map) {
    var _W = global.__craftw;
    _W.dirty = false;
    if (_map == _W.map) craft__unblock();
    else _W.blocked = [];
    _W.map = _map;
    _W.bld_n = bld_count();
    actor_interact_unregister_owner(CRAFTW_OWNER);
    light_remove_owner(CRAFTW_OWNER);
    light_remove_owner(CRAFT_TORCH_OWNER);
    _W.light = -1;
    var _ids = data_ids("station_places");
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _p = data_row("station_places", _ids[_i]);
        if (_p.map_id != _map) continue;
        craft_station_ensure("d:" + _ids[_i], _p.type, data_get(_p, "tier", 1), _map,
            (_p.tile_x + craft_station_width(_p.type) * 0.5) * TILE, (_p.tile_y + 1) * TILE - 2);
    }
    var _furn = [];
    bld_furniture(_furn);
    var _types = data_ids("stations");
    for (var _f = 0; _f < array_length(_furn); _f++) {
        var _e = _furn[_f];
        for (var _t = 0; _t < array_length(_types); _t++) {
            if (!craft__furniture_matches(data_row("stations", _types[_t]), _e.name)) continue;
            craft_station_ensure("b:" + string(_e.uid) + ":" + string(_e.cell), _types[_t], 1, _map,
                (_e.tx + 0.5) * TILE, _e.ty * TILE + 10);
            break;
        }
    }
    var _list = craft_stations();
    for (var _s = array_length(_list) - 1; _s >= 0; _s--) {
        var _st = _list[_s];
        if (_st.expires > 0 && _st.expires <= craft__now()) { craft__burn_out(_st); continue; }
        if (_st.map_id != _map) continue;
        var _v = actor_interact_verb("use", "craft.verb.use", "craft_use");
        var _opts = { owner: CRAFTW_OWNER, data: _st.key, range_px: 30 };
        if (!craft_station_is_fixture(_st)) {
            var _x0 = craft__left_tile(_st), _ty = craft__row_tile(_st);
            _opts.foot = [_x0, _ty, _x0 + craft_station_width(_st.type) - 1, _ty];      // the line of sight ignores its own tiles
        }
        actor_interact_register(InteractKind.NODE, _map, _st.px, _st.py, [_v], _opts);
        if (_st.type == "cooking_fire" && !craft_station_is_fixture(_st)) {
            light_add(CRAFTW_OWNER, _st.px, _st.py - 8, data_bal("craft.fire_light_px", 64), make_colour_rgb(255, 160, 70), 1, 0.3);
        }
    }
    craft__block();
}

/// @function craft_station_width(type)
/// @returns {Real} Tiles a station of this type covers sideways
function craft_station_width(_type) {
    var _row = data_row("stations", _type);
    return (_row == undefined) ? 1 : max(1, data_get(_row, "width", 1));
}

function craft__left_tile(_st) {
    return floor((_st.px - craft_station_width(_st.type) * TILE * 0.5) / TILE + 0.5);
}

function craft__row_tile(_st) {
    return floor((_st.py - 4) / TILE);
}

/// Makes the tiles under every free-standing station of the current map solid (building furniture already is).
function craft__block() {
    var _W = global.__craftw;
    _W.block_t = 0;
    if (!world_maps_active() || world_maps_current_id() != _W.map) return;
    var _M = world_maps_map();
    if (_M == undefined) return;
    var _list = craft_stations();
    for (var _i = 0; _i < array_length(_list); _i++) {
        var _st = _list[_i];
        if (_st.map_id != _W.map || craft_station_is_fixture(_st)) continue;
        var _x0 = craft__left_tile(_st), _ty = craft__row_tile(_st);
        for (var _x = _x0; _x < _x0 + craft_station_width(_st.type); _x++) {
            if (map_block_cell(_M, _x, _ty)) array_push(_W.blocked, { tx: _x, ty: _ty });
        }
    }
}

/// Gives the blocked tiles back their own collision (before a rebuild, so removed stations leave nothing behind).
function craft__unblock() {
    var _W = global.__craftw;
    if (world_maps_active() && world_maps_current_id() == _W.map && world_maps_map() != undefined) {
        var _M = world_maps_map();
        for (var _i = 0; _i < array_length(_W.blocked); _i++) map_unblock_cell(_M, _W.blocked[_i].tx, _W.blocked[_i].ty);
    }
    _W.blocked = [];
}

/// @function craft_free_spot(hero, type)
/// @description Where a new station goes: free tiles one or two steps from the hero, the facing side first. On a map
///              without tiles to check (selftests) it is just below the hero.
/// @returns {Struct|Undefined} {px, py}, or undefined when there is no room
function craft_free_spot(_h, _type) {
    var _w = craft_station_width(_type);
    var _M = (world_maps_active() && _h.map_id == world_maps_current_id()) ? world_maps_map() : undefined;
    if (_M == undefined) return { px: _h.pos_x, py: _h.pos_y + TILE };
    static _dirs = [[0, 1], [0, -1], [1, 0], [-1, 0]];      // ActorFacing order
    var _hx = floor(_h.pos_x / TILE), _hy = floor(_h.pos_y / TILE);
    for (var _dist = 1; _dist <= 2; _dist++) {
        for (var _k = 0; _k < 4; _k++) {
            var _d = _dirs[(_h.facing + _k) mod 4];
            var _tx = _hx + _d[0] * _dist, _ty = _hy + _d[1] * _dist;
            if (_d[0] < 0) _tx -= _w - 1;
            var _x0 = _tx * TILE, _y0 = _ty * TILE;
            // the hero must not end up inside the new blocker
            var _near_x = clamp(_h.pos_x, _x0, _x0 + _w * TILE), _near_y = clamp(_h.pos_y, _y0, _y0 + TILE);
            if (point_distance(_h.pos_x, _h.pos_y, _near_x, _near_y) <= _h.radius) continue;
            var _free = true;
            for (var _x = _tx; _x < _tx + _w; _x++) if (map_is_solid_in(_M, _x, _ty)) _free = false;
            if (_free) return { px: (_tx + _w * 0.5) * TILE, py: (_ty + 1) * TILE - 2 };
        }
    }
    return undefined;
}

function craft__do_use(_I, _V, _a) {
    var _st = craft_station_find(_I.data);
    if (_st != undefined) ui_craft_open(_st);
    return "";
}

// ---- drawing ----------------------------------------------------------------------------------------------------

function craft__submit() {
    var _list = craft_stations();
    var _map = actor_current_map_id();
    var _vx = cam_view_x() - 32, _vy = cam_view_y() - 48, _vw = VIEW_W + 64, _vh = VIEW_H + 96;
    var _q = render_rq();
    for (var _i = 0; _i < array_length(_list); _i++) {
        var _st = _list[_i];
        if (_st.map_id != _map || _st.px < _vx || _st.py < _vy || _st.px > _vx + _vw || _st.py > _vy + _vh) continue;
        rq_submit(_q, _st.py + (craft_station_is_fixture(_st) ? 6 : 0), 0, global.__craftw.drawer, _i);
    }
}

function craft__draw(_i) {
    var _W = global.__craftw;
    var _st = craft_stations()[_i];
    var _art = _W.art[$ _st.type];
    if (_art == undefined) {
        var _row = data_row("stations", _st.type);
        _art = { base: asset_frame(_row.sprite), work: asset_anim("fx/craft_work/" + _st.type) };
        _W.art[$ _st.type] = _art;
    }
    var _fixture = craft_station_is_fixture(_st);
    var _y = _st.py + (_fixture ? 6 : 0);
    if (!_fixture) asset_draw(_art.base, _st.px, _y);
    var _n = array_length(_st.queue);
    var _busy = _n > 0 && craft_job_finish(_st.queue[_n - 1]) > clock_total();
    if (_busy || (_st.type == "cooking_fire" && !_fixture)) {
        var _f = asset_anim_frame_at(_art.work, current_time / 1000 + _i * 0.31);
        if (_f >= 0) asset_draw(_f, _st.px, _y);
    }
}

// ---- campfire ---------------------------------------------------------------------------------------------------

/// Use effect `place_station`: a temporary tier-1 station next to the hero.
function craft__fx_place(_h, _e, _q, _s) {
    var _burn = data_bal("craft.campfire_min", 480);
    var _spot = craft_free_spot(_h, _e.station);
    if (_spot == undefined) { ui_toast(T("craft.msg.no_room"), "warn", 3); return false; }
    var _st = craft_station_add(_e.station, 1, _h.map_id, _spot.px, _spot.py, craft__now() + _burn);
    if (_st == undefined) return false;
    if (global.__craft.test_now == undefined) {
        sched_after(SchedClock.GAME, _burn, "craft.expire", [_st.key], CRAFT_OWNER);
        global.__craftw.open_key = _st.key;
    }
    craft_world_dirty();
    return true;
}

/// Removes a burnt-out station; unfinished inputs and the tray drop on the ground.
function craft__burn_out(_st) {
    craft_sync(_st);
    for (var _j = 0; _j < array_length(_st.queue); _j++) {
        var _units = _st.queue[_j].units;
        for (var _u = 0; _u < array_length(_units); _u++) {
            for (var _k = 0; _k < array_length(_units[_u]); _k++) {
                var _s = item_deserialize(_units[_u][_k]);
                if (_s != undefined) loot_world_add(_s, _st.map_id, _st.px, _st.py, true);
            }
        }
    }
    _st.queue = [];
    for (var _t = 0; _t < _st.tray.capacity; _t++) {
        var _out = inv_take_slot(_st.tray, _t);
        if (_out != undefined) loot_world_add(_out, _st.map_id, _st.px, _st.py, true);
    }
    craft_station_remove(_st.key);
    craft_world_dirty();
}

function craft__on_expire(_args, _now, _tid) {
    var _st = craft_station_find(_args[0]);
    if (_st != undefined && _st.expires > 0 && _now >= _st.expires - 0.5) craft__burn_out(_st);
}

// ---- torch ------------------------------------------------------------------------------------------------------

/// @function craft_torch_left(stack)
/// @returns {Real} Game minutes of burning left (balance craft.torch_min when new)
function craft_torch_left(_s) {
    var _left = _s.meta[$ "burn"] ?? data_bal("craft.torch_min", 720);
    if (_s.meta[$ "lit"] ?? false) _left -= craft__now() - _s.meta.since;
    return max(0, _left);
}

/// The lit torch in the backpack or worn: {stack, equip (slot or -1), slot}, or undefined.
function craft__torch_find() {
    var _c = inv_backpack();
    for (var _i = 0; _i < _c.capacity; _i++) {
        var _s = _c.slots[_i];
        if (_s != undefined && (_s.meta[$ "lit"] ?? false)) return { stack: _s, equip: -1, slot: _i };
    }
    for (var _e = 0; _e < EQUIP_N; _e++) {
        var _q = equip_get(_e);
        if (_q != undefined && (_q.meta[$ "lit"] ?? false)) return { stack: _q, equip: _e, slot: -1 };
    }
    return undefined;
}

/// Keeps the burn time and puts the flame out.
function craft__torch_off(_s) {
    _s.meta.burn = craft_torch_left(_s);
    variable_struct_remove(_s.meta, "lit");
    variable_struct_remove(_s.meta, "since");
}

/// Use effect `toggle_light`: lights this torch (any other goes out) or puts it out.
function craft__fx_torch(_h, _e, _q, _s) {
    if (_s == undefined) return false;
    if (_s.meta[$ "lit"] ?? false) craft__torch_off(_s);
    else {
        var _other = craft__torch_find();
        if (_other != undefined) craft__torch_off(_other.stack);
        if (craft_torch_left(_s) <= 0) return false;
        _s.meta.lit = true;
        _s.meta.since = craft__now();
    }
    inv_touch(inv_backpack());
    return true;
}

/// Holding a torch lights it; taking it off puts it out (using it still toggles the flame).
function craft__torch_on_equip(_p) {
    for (var _e = 0; _e < EQUIP_N; _e++) {
        var _q = equip_get(_e);
        if (_q == undefined || _q.def_id != _p.new_def || (_q.meta[$ "lit"] ?? false)) continue;
        var _D = item_def(_q.def_id);
        if (_D != undefined && (_D[$ "subtype"] ?? "") == "torch") craft__fx_torch(undefined, undefined, undefined, _q);
    }
    var _t = craft__torch_find();
    if (_t != undefined && _t.equip < 0 && _t.stack.def_id == _p.old_def) {
        craft__torch_off(_t.stack);
        inv_touch(inv_backpack());
    }
}

/// Destroys a torch that has burnt down. The lookup only runs again after the inventory changed.
function craft__torch_tick() {
    var _W = global.__craftw;
    if (_W.torch_ver != inv_version()) {
        _W.torch = craft__torch_find();
        _W.torch_ver = inv_version();
    }
    var _t = _W.torch;
    if (_t == undefined || craft_torch_left(_t.stack) > 0) return;
    if (_t.equip >= 0) equip_destroy(_t.equip);
    else inv_take_slot(inv_backpack(), _t.slot);
    _W.torch = undefined;
    ui_toast(T("craft.msg.torch_out"), "warn", 3);
}

function craft__torch_light(_h) {
    var _W = global.__craftw;
    if (_W.torch == undefined) {
        if (_W.light >= 0) { light_remove(_W.light); _W.light = -1; }
        return;
    }
    if (_W.light < 0) {
        _W.light = light_add(CRAFT_TORCH_OWNER, _h.pos_x, _h.pos_y - 8, data_bal("craft.torch_light_px", 80),
            make_colour_rgb(255, 180, 100), 1, 0.25, LightCond.ALWAYS, 10);
    } else light_move(_W.light, _h.pos_x, _h.pos_y - 8);
}
