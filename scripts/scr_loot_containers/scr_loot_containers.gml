/// scr_loot_containers (IDE folder Items) — Step 32 chests, breakables and door keys. Defs: data/chests.json;
/// placements: data/containers.json; state: save module `loot_containers` (keyed by container id).
/// Breakables are a small hit registry (not actors): swings and projectiles call loot_break_*.
/// Docs: docs/systems/loot.md.

#macro LOOTC_OWNER "lootbox"
#macro LOOTC_SALT 3217

/// @function loot_containers_init()
/// @description Boot, after loot_init.
function loot_containers_init() {
    data_register_type("chests", "data/chests.json", loot__validate_chest);
    data_register_type("containers", "data/containers.json", undefined);
    global.__lootc = {
        list: [], next_dev: 1,
        drawer: rq_drawer_register("loot_container", loot__box_draw)
    };
    actor_interact_handler_register("loot_chest", loot__do_chest);
    render_register(RenderPass.ENTITIES, LOOTC_OWNER, loot__box_submit, 23);
    save_register("loot_containers", 1, loot__box_save, loot__box_load, undefined, 157, ["loot"]);
    save_register_fixup("loot_containers", loot__box_fixup);
    loot_containers_reset();
}

function loot__validate_chest(_row, _errs) {
    data_check(_row, "table", "string", true, _errs);
    data_check(_row, "sprite", "string", true, _errs);
    data_check(_row, "lock", "struct", false, _errs);
}

/// New record for a container def at a world position.
function loot__box(_cid, _def_id, _map, _x, _y, _placed) {
    var _D = data_row("chests", _def_id);
    if (_D == undefined) return undefined;
    var _brk = (data_get(_D, "kind", "chest") == "breakable");
    var _lock = _D[$ "lock"];
    return {
        cid: _cid, def: _def_id, map_id: _map, px: _x, py: _y, placed: _placed, breakable: _brk,
        key: (is_struct(_lock) && data_get(_lock, "type", "none") == "key") ? data_get(_lock, "key", "") : "",
        table: _D.table, level: 1, opened: false, box: undefined, hp: data_get(_D, "hp", 1), broken: false, break_t: 0, iid: -1
    };
}

/// @function loot_containers_reset()
/// @description The placed containers in their untouched state (new game and before a load).
function loot_containers_reset() {
    var _G = global.__lootc;
    actor_interact_unregister_owner(LOOTC_OWNER);
    _G.list = [];
    _G.next_dev = 1;
    var _ids = data_ids("containers");
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _r = data_row("containers", _ids[_i]);
        var _b = loot__box(_r.id, _r.def, data_get(_r, "map_id", "overworld"),
            (data_get(_r, "tile_x", 0) + 0.5) * TILE, (data_get(_r, "tile_y", 0) + 1) * TILE, true);
        if (_b == undefined) continue;
        _b.level = data_get(_r, "level", 1);
        _b.table = data_get(_r, "table", _b.table);
        _b.key = data_get(_r, "key", _b.key);
        array_push(_G.list, _b);
        loot__box_register(_b);
    }
}

function loot__box_register(_b) {
    if (_b.breakable || _b.iid >= 0) return;
    var _v = actor_interact_verb("open", "loot.verb.open", "loot_chest");
    _b.iid = actor_interact_register(InteractKind.CHEST, _b.map_id, _b.px, _b.py, [_v], { owner: LOOTC_OWNER, data: _b.cid });
}

/// @function loot_container_get(cid)
/// @returns {Struct|Undefined}
function loot_container_get(_cid) {
    var _a = global.__lootc.list;
    for (var _i = 0; _i < array_length(_a); _i++) if (_a[_i].cid == _cid) return _a[_i];
    return undefined;
}

/// @function loot_container_spawn(def_id, map_id, x, y, [key])
/// @description A runtime container (console). Ids are dev_<n>, the counter is saved.
/// @returns {Struct|Undefined}
function loot_container_spawn(_def, _map, _x, _y, _key = "") {
    var _G = global.__lootc;
    var _b = loot__box("dev_" + string(_G.next_dev), _def, _map, _x, _y, false);
    if (_b == undefined) return undefined;
    _G.next_dev += 1;
    if (_key != "") _b.key = _key;
    var _h = actor_player_hero();
    if (_h != undefined) _b.level = stats_level(_h);
    array_push(_G.list, _b);
    loot__box_register(_b);
    return _b;
}

/// @function loot_key_try(key_def_id)
/// @description Door / chest lock: true when the key is carried (consumed only if its def has "consumed": true).
/// @returns {Bool}
function loot_key_try(_key) {
    if (_key == "" || inv_count_def(inv_backpack(), _key) <= 0) return false;
    var _d = item_def(_key);
    if (_d != undefined && data_get(_d, "consumed", false)) inv_remove_def(inv_backpack(), _key, 1);
    return true;
}

/// @function loot_locked_text(key_def_id)
/// @returns {String}
function loot_locked_text(_key) {
    return T("loot.msg.locked", { name: item_def_name(_key) });
}

/// @function loot_chest_contents(box, world_seed)
/// @description Deterministic: a private stream from (world seed, container id), so opening order does not matter.
/// @returns {Struct} {gold, stacks[]}
function loot_chest_contents(_b, _seed) {
    var _stream = rng_stream_create("chest", rng_hash(_seed, rng_string_hash(_b.cid), LOOTC_SALT));
    var _h = actor_player_hero();
    return loot_roll(_b.table, loot_ctx({ level: _b.level, stream: _stream, luck: (_h != undefined) ? actor_get_stat(_h, "luck") : 0 }));
}

/// @function loot_chest_open(box)
/// @returns {String} Message ("" = the panel opened)
function loot_chest_open(_b) {
    if (!_b.opened) {
        if (_b.key != "") {
            if (!loot_key_try(_b.key)) return loot_locked_text(_b.key);
            _b.key = "";
        }
        var _res = loot_chest_contents(_b, save_session().world_seed);
        _b.box = new Container("chest:" + _b.cid, "chest", max(8, array_length(_res.stacks)));
        for (var _i = 0; _i < array_length(_res.stacks); _i++) _b.box.slots[_i] = _res.stacks[_i];
        _b.opened = true;
        if (_res.gold > 0) loot__gold(_res.gold);
        evt_emit("container_opened", { cid: _b.cid });
    }
    ui_inv_open(_b.box);
    return "";
}

function loot__do_chest(_I, _V, _a) {
    var _b = loot_container_get(_I.data);
    return (_b == undefined) ? "" : loot_chest_open(_b);
}

// ---- breakables -------------------------------------------------------------------------------------------------

/// @function loot_break_damage(box, amount)
/// @returns {Bool} True when this hit broke it
function loot_break_damage(_b, _amount) {
    if (!_b.breakable || _b.broken) return false;
    _b.hp -= max(1, _amount);
    if (_b.hp > 0) return false;
    _b.broken = true;
    _b.break_t = 0.3;
    var _res = loot_roll(_b.table, loot_ctx({ level: _b.level }));
    loot_spill(_res, _b.map_id, _b.px, _b.py);
    evt_emit("breakable_destroyed", { cid: _b.cid });
    return true;
}

/// @function loot_break_swing(map_id, shape, ox, oy, angle, a, b, damage)
/// @description A hero or minion swing (combat_swing_fire).
function loot_break_swing(_map, _shape, _ox, _oy, _ang, _a, _bb, _dmg) {
    var _l = global.__lootc.list;
    for (var _i = 0; _i < array_length(_l); _i++) {
        var _b = _l[_i];
        if (!_b.breakable || _b.broken || _b.map_id != _map) continue;
        if (combat_shape_test(_shape, _ox, _oy, _ang, _a, _bb, _b.px, _b.py, 7)) loot_break_damage(_b, _dmg);
    }
}

/// @function loot_break_point(map_id, x, y, radius, damage)
/// @returns {Bool} True when a projectile at this point hit a breakable
function loot_break_point(_map, _x, _y, _r, _dmg) {
    var _l = global.__lootc.list;
    for (var _i = 0; _i < array_length(_l); _i++) {
        var _b = _l[_i];
        if (!_b.breakable || _b.broken || _b.map_id != _map) continue;
        if (point_distance(_x, _y, _b.px, _b.py - 6) > _r + 7) continue;
        loot_break_damage(_b, _dmg);
        return true;
    }
    return false;
}

// ---- drawing ----------------------------------------------------------------------------------------------------

function loot__box_submit() {
    var _l = global.__lootc.list;
    var _map = actor_current_map_id();
    for (var _i = 0; _i < array_length(_l); _i++) {
        var _b = _l[_i];
        if (_b.map_id != _map || (_b.broken && _b.break_t <= 0)) continue;
        if (_b.px < cam_view_x() - 32 || _b.px > cam_view_x() + VIEW_W + 32 || _b.py < cam_view_y() - 32 || _b.py > cam_view_y() + VIEW_H + 32) continue;
        rq_submit(render_rq(), _b.py, 0, global.__lootc.drawer, _i);
    }
}

function loot__box_draw(_i) {
    static _cache = {};
    var _l = global.__lootc.list;
    if (_i >= array_length(_l)) return;
    var _b = _l[_i];
    var _frame = _b.breakable ? (_b.broken ? "break" : "closed") : (_b.opened ? "open" : "closed");
    var _key = data_row("chests", _b.def).sprite + "/" + _frame;
    var _h = _cache[$ _key];
    if (_h == undefined) { _h = asset_frame(_key); _cache[$ _key] = _h; }
    asset_draw(_h, _b.px - 8, _b.py - 16);
}

/// @function loot_containers_update(tick)
/// @description Debris timers (no other per-frame work).
function loot_containers_update(_tick) {
    if (!_tick) return;
    var _l = global.__lootc.list;
    for (var _i = 0; _i < array_length(_l); _i++) if (_l[_i].break_t > 0) _l[_i].break_t -= DT;
}

// ---- save module `loot_containers` ------------------------------------------------------------------------------

/// Only containers that differ from their placed state, plus the runtime ones.
function loot__box_save() {
    var _G = global.__lootc;
    var _out = [];
    for (var _i = 0; _i < array_length(_G.list); _i++) {
        var _b = _G.list[_i];
        if (_b.placed && !_b.opened && !_b.broken) continue;
        var _o = { cid: _b.cid, def: _b.def, map: _b.map_id, x: _b.px, y: _b.py, placed: _b.placed, level: _b.level,
                   key: _b.key, opened: _b.opened, broken: _b.broken };
        if (_b.box != undefined) { _o.cap = _b.box.capacity; _o.items = inv__pack(_b.box.slots); }
        array_push(_out, _o);
    }
    return { next_dev: _G.next_dev, list: _out };
}

function loot__box_load(_d, _bufs) {
    loot_containers_reset();
    if (!is_struct(_d)) return;
    var _G = global.__lootc;
    _G.next_dev = _d[$ "next_dev"] ?? 1;
    var _list = _d[$ "list"] ?? [];
    for (var _i = 0; _i < array_length(_list); _i++) {
        var _o = _list[_i];
        var _b = loot_container_get(_o.cid);
        if (_b == undefined) {
            if (_o[$ "placed"] ?? false) continue;              // a placement that no longer exists in the data
            _b = loot__box(_o.cid, _o.def, _o.map, _o.x, _o.y, false);
            if (_b == undefined) continue;
            array_push(_G.list, _b);
        }
        _b.level = _o[$ "level"] ?? _b.level;
        _b.key = _o[$ "key"] ?? _b.key;
        _b.opened = _o[$ "opened"] ?? false;
        _b.broken = _o[$ "broken"] ?? false;
        if (_o[$ "cap"] != undefined) {
            _b.box = new Container("chest:" + _b.cid, "chest", _o.cap);
            inv__unpack(_b.box, _o.items);
        }
    }
}

function loot__box_fixup() {
    var _l = global.__lootc.list;
    for (var _i = 0; _i < array_length(_l); _i++) loot__box_register(_l[_i]);
}
