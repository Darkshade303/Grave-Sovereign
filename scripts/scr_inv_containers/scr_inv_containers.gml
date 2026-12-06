/// scr_inv_containers (IDE folder Items) — Step 31 containers (prefix inv_): backpack, stashes, container operations,
/// sorting, the temporary ground-drop stub and the save module `inv`. Equipment, item use and durability: scr_inv_equip.
/// Every operation that changes a container bumps `ver` and emits one `inv_changed` {container, slots} per container.
/// Docs: docs/systems/inventory.md.

#macro INV_OWNER "inv"

/// @function Container(id, kind, capacity)
/// @param {String} _id "backpack" or "stash:<place>" (Step 32: chests)
/// @param {String} _kind "backpack" | "stash" | "chest"
/// @param {Real} _cap Slot count
function Container(_id, _kind, _cap) constructor {
    cid = _id;
    kind = _kind;
    capacity = max(0, floor(_cap));
    slots = array_create(capacity, undefined);      // ItemStack | undefined
}

/// A new game's state (selftests swap a private one in).
function inv__state_new() {
    return {
        bag: new Container("backpack", "backpack", data_bal("inventory.base_slots", 20)),
        equip: array_create(EQUIP_N, undefined),
        stashes: {},
        ground: [],                 // [{map_id, px, py, stack, iid}]  TODO(step-32): real world items
        cd: {},                     // item cooldown group -> seconds left
        wear_dealt: 0, wear_taken: 0
    };
}

/// @function inv_init()
/// @description Boot, after item_init, spell_init, legion_init, tree_init, actor_interact_init, asset_init, save_init.
function inv_init() {
    global.__inv = {
        S: undefined, ver: 1, fx: {}, test_hero: undefined, synced_aid: -1, dirty: true,
        drawer: rq_drawer_register("inv_ground", inv__draw_ground)
    };
    global.__inv.S = inv__state_new();
    actor_interact_handler_register("inv_pickup", inv__do_pickup, inv__query_pickup);
    render_register(RenderPass.ENTITIES, INV_OWNER, inv__submit_ground, 24);
    save_register("inv", 1, inv__save, inv__load, inv__migrate, 155, ["stats", "spellbook"]);
    save_register_fixup("inv", inv__fixup);
    equip_init();
}

/// @function inv_version()
/// @returns {Real} Bumped by every change (screens refresh when it differs)
function inv_version() { return global.__inv.ver; }

/// @function inv_backpack()
/// @returns {Struct} Container
function inv_backpack() { return global.__inv.S.bag; }

/// @function inv_stash(id)
/// @description The stash of a place; created empty on first use.
/// @param {String} _place "dev", "stash:dev"...
/// @returns {Struct} Container
function inv_stash(_place) {
    var _id = (string_pos("stash:", _place) == 1) ? _place : "stash:" + _place;
    var _S = global.__inv.S;
    var _c = _S.stashes[$ _id];
    if (_c == undefined) {
        _c = new Container(_id, "stash", data_bal("inventory.stash_default_slots", 40));
        _S.stashes[$ _id] = _c;
    }
    return _c;
}

/// Bumps the version and emits inv_changed for one container. slots = changed indices.
function inv__changed(_c, _slots) {
    global.__inv.ver += 1;
    evt_emit("inv_changed", { container: _c.cid, slots: _slots });
}

/// @function inv_get(container, i)
/// @returns {Struct|Undefined} ItemStack
function inv_get(_c, _i) {
    return (_i >= 0 && _i < _c.capacity) ? _c.slots[_i] : undefined;
}

/// @function inv_first_free(container, [limit])
/// @returns {Real} Index of the first empty slot below limit, or -1
function inv_first_free(_c, _limit = -1) {
    var _n = (_limit < 0) ? _c.capacity : min(_limit, _c.capacity);
    for (var _i = 0; _i < _n; _i++) if (_c.slots[_i] == undefined) return _i;
    return -1;
}

/// @function inv_used(container)
/// @returns {Real} Occupied slots
function inv_used(_c) {
    var _n = 0;
    for (var _i = 0; _i < _c.capacity; _i++) if (_c.slots[_i] != undefined) _n += 1;
    return _n;
}

/// @function inv_count_def(container, def_id)
/// @returns {Real} Units of a def over all slots
function inv_count_def(_c, _def_id) {
    var _n = 0;
    for (var _i = 0; _i < _c.capacity; _i++) {
        var _s = _c.slots[_i];
        if (_s != undefined && _s.def_id == _def_id) _n += _s.count;
    }
    return _n;
}

/// @function inv_find_def(container, def_id)
/// @returns {Real} First slot holding the def, or -1
function inv_find_def(_c, _def_id) {
    for (var _i = 0; _i < _c.capacity; _i++) if (_c.slots[_i] != undefined && _c.slots[_i].def_id == _def_id) return _i;
    return -1;
}

/// Moves units of `stack` into the container (partial stacks first, then empty slots); appends changed indices.
function inv__insert(_c, _stack, _changed) {
    for (var _i = 0; _i < _c.capacity && _stack.count > 0; _i++) {
        var _t = _c.slots[_i];
        if (_t == undefined || !item_can_merge(_t, _stack)) continue;
        var _before = _stack.count;
        if (item_merge(_t, _stack) < _before) array_push(_changed, _i);
    }
    var _max = max(1, item_stack_max(_stack));
    while (_stack.count > 0) {
        var _f = inv_first_free(_c);
        if (_f < 0) break;
        var _put;
        if (_stack.count <= _max) {
            _put = item_clone(_stack);
            _stack.count = 0;
        } else _put = item_split(_stack, _max);
        _c.slots[_f] = _put;
        array_push(_changed, _f);
    }
    return _stack.count;
}

/// @function inv_add(container, stack)
/// @description Partial stacks first, then empty slots. `stack.count` shrinks by what was taken.
/// @returns {Real} Units that did not fit
function inv_add(_c, _stack) {
    var _ch = [];
    var _left = inv__insert(_c, _stack, _ch);
    if (array_length(_ch) > 0) inv__changed(_c, _ch);
    return _left;
}

/// @function inv_give(stack)
/// @description Into the backpack; what does not fit is parked at the hero's feet ("Inventory full").
/// @returns {Real} Units parked on the ground
function inv_give(_stack) {
    var _left = inv_add(global.__inv.S.bag, _stack);
    if (_left <= 0) return 0;
    ui_toast(T("inv.msg.full_ground", { name: item_name(_stack) }), "bad", 3);
    inv_ground_add(_stack);
    return _left;
}

/// @function inv_take_slot(container, i, [n])
/// @description Removes n units (default all) from a slot.
/// @returns {Struct|Undefined} The removed stack
function inv_take_slot(_c, _i, _n = -1) {
    var _s = inv_get(_c, _i);
    if (_s == undefined) return undefined;
    var _out;
    if (_n < 0 || _n >= _s.count) {
        _out = _s;
        _c.slots[_i] = undefined;
    } else {
        _out = item_split(_s, _n);
        if (_out == undefined) return undefined;
    }
    inv__changed(_c, [_i]);
    return _out;
}

/// Removes up to n units from slots that match; locked stacks are never consumed.
function inv__remove_where(_c, _def_id, _tag, _n) {
    var _done = 0, _ch = [];
    for (var _i = _c.capacity - 1; _i >= 0 && _done < _n; _i--) {
        var _s = _c.slots[_i];
        if (_s == undefined || inv_is_locked(_s)) continue;
        if (_def_id != "") { if (_s.def_id != _def_id) continue; }
        else {
            var _d = item_def(_s.def_id);
            if (_d == undefined || !array_contains(data_get(_d, "tags", []), _tag)) continue;
        }
        var _k = min(_s.count, _n - _done);
        _s.count -= _k;
        _done += _k;
        if (_s.count <= 0) _c.slots[_i] = undefined;
        array_push(_ch, _i);
    }
    if (_done > 0) inv__changed(_c, _ch);
    return _done;
}

/// @function inv_remove_def(container, def_id, n)
/// @returns {Real} Units removed
function inv_remove_def(_c, _def_id, _n) { return inv__remove_where(_c, item_resolve_id(_def_id), "", _n); }

/// @function inv_remove_tag(container, tag, n)
/// @returns {Real} Units removed
function inv_remove_tag(_c, _tag, _n) { return inv__remove_where(_c, "", _tag, _n); }

/// @function inv_move(src, si, dst, di)
/// @description Move, merge or swap between two slots (same or different containers).
/// @returns {String} "" done, "empty" (nothing to move) or "invalid"
function inv_move(_src, _si, _dst, _di) {
    if (_si < 0 || _si >= _src.capacity || _di < 0 || _di >= _dst.capacity) return "invalid";
    var _a = _src.slots[_si];
    if (_a == undefined) return "empty";
    if (_src == _dst && _si == _di) return "";
    var _b = _dst.slots[_di];
    if (_b != undefined && item_can_merge(_b, _a) && _b.count < item_stack_max(_b)) {
        if (item_merge(_b, _a) <= 0) _src.slots[_si] = undefined;
    } else {
        _dst.slots[_di] = _a;
        _src.slots[_si] = _b;
    }
    if (_src == _dst) inv__changed(_src, [_si, _di]);
    else { inv__changed(_src, [_si]); inv__changed(_dst, [_di]); }
    return "";
}

/// @function inv_split(container, i, n)
/// @description Splits n units into the first empty slot.
/// @returns {String} "", "invalid" or "full"
function inv_split(_c, _i, _n) {
    var _s = inv_get(_c, _i);
    if (_s == undefined) return "invalid";
    var _f = inv_first_free(_c);
    if (_f < 0) return "full";
    var _new = item_split(_s, _n);
    if (_new == undefined) return "invalid";
    _new.meta = {};
    _c.slots[_f] = _new;
    inv__changed(_c, [_i, _f]);
    return "";
}

/// @function inv_quick_move(src, i, dst)
/// @description Shift+click: as much as fits goes to the other container.
/// @returns {String} "", "empty" or "full" (nothing moved)
function inv_quick_move(_src, _i, _dst) {
    var _s = inv_get(_src, _i);
    if (_s == undefined) return "empty";
    var _before = _s.count;
    var _left = inv_add(_dst, _s);
    if (_left >= _before) return "full";
    if (_left <= 0) _src.slots[_i] = undefined;
    inv__changed(_src, [_i]);
    return "";
}

/// @function inv_auto_stack(container)
/// @description Merges partial stacks into earlier ones (locked stacks stay untouched).
function inv_auto_stack(_c) {
    var _ch = [];
    for (var _i = 0; _i < _c.capacity; _i++) {
        var _a = _c.slots[_i];
        if (_a == undefined || inv_is_locked(_a)) continue;
        for (var _j = _c.capacity - 1; _j > _i && _a.count < item_stack_max(_a); _j--) {
            var _b = _c.slots[_j];
            if (_b == undefined || inv_is_locked(_b) || !item_can_merge(_a, _b)) continue;
            if (item_merge(_a, _b) <= 0) _c.slots[_j] = undefined;
            array_push(_ch, _i, _j);
        }
    }
    if (array_length(_ch) > 0) inv__changed(_c, _ch);
}

// ---- flags (kept in meta, so they are saved with the item) ------------------------------------------------------

/// @function inv_is_locked(stack)
/// @returns {Bool}
function inv_is_locked(_s) { return _s.meta[$ "lock"] ?? false; }

/// @function inv_is_fav(stack)
/// @returns {Bool}
function inv_is_fav(_s) { return _s.meta[$ "fav"] ?? false; }

/// @function inv_flag_toggle(container, i, flag)
/// @param {String} _flag "lock" or "fav"
/// @returns {Bool} The new value
function inv_flag_toggle(_c, _i, _flag) {
    var _s = inv_get(_c, _i);
    if (_s == undefined) return false;
    var _on = !(_s.meta[$ _flag] ?? false);
    if (_on) _s.meta[$ _flag] = true;
    else variable_struct_remove(_s.meta, _flag);
    inv__changed(_c, [_i]);
    return _on;
}

// ---- sorting ----------------------------------------------------------------------------------------------------

/// Order of the item types in a sorted container.
function inv__type_rank(_type) {
    static _o = ["weapon", "armor", "accessory", "soul_vessel", "bag", "tool", "consumable", "food", "tome", "ingredient", "material", "trophy", "key", "quest"];
    var _i = array_get_index(_o, _type);
    return (_i < 0) ? array_length(_o) : _i;
}

/// Favourites first, then type, rarity desc, ilvl desc, name; bigger stacks first as the last tie-break.
function inv__sort_cmp(_a, _b) {
    var _fa = inv_is_fav(_a), _fb = inv_is_fav(_b);
    if (_fa != _fb) return _fa ? -1 : 1;
    var _da = item_def(_a.def_id), _db = item_def(_b.def_id);
    var _ta = inv__type_rank((_da == undefined) ? "" : _da.type), _tb = inv__type_rank((_db == undefined) ? "" : _db.type);
    if (_ta != _tb) return _ta - _tb;
    var _ra = item_rarity(_a.rarity).order, _rb = item_rarity(_b.rarity).order;
    if (_ra != _rb) return _rb - _ra;
    if (_a.ilvl != _b.ilvl) return _b.ilvl - _a.ilvl;
    var _na = item_name(_a), _nb = item_name(_b);
    if (_na != _nb) return (_na < _nb) ? -1 : 1;
    if (_a.def_id != _b.def_id) return (_a.def_id < _b.def_id) ? -1 : 1;
    return _b.count - _a.count;
}

/// @function inv_sort(container)
/// @description Auto-stacks, then sorts. Locked stacks keep their slot.
function inv_sort(_c) {
    inv_auto_stack(_c);
    var _list = [], _ch = [];
    for (var _i = 0; _i < _c.capacity; _i++) {
        var _s = _c.slots[_i];
        if (_s != undefined && !inv_is_locked(_s)) { array_push(_list, _s); _c.slots[_i] = undefined; }
        array_push(_ch, _i);
    }
    array_sort(_list, inv__sort_cmp);
    var _k = 0;
    for (var _j = 0; _j < _c.capacity && _k < array_length(_list); _j++) {
        if (_c.slots[_j] == undefined) { _c.slots[_j] = _list[_k]; _k += 1; }
    }
    inv__changed(_c, _ch);
}

// ---- capacity ---------------------------------------------------------------------------------------------------

/// @function inv_capacity_check(new_cap, [extra])
/// @description May the backpack shrink to new_cap and still take `extra` more stacks?
/// @returns {Bool}
function inv_capacity_check(_cap, _extra = 0) {
    var _c = global.__inv.S.bag;
    var _free = 0, _high = 0;
    for (var _i = 0; _i < _cap; _i++) if (_i >= _c.capacity || _c.slots[_i] == undefined) _free += 1;
    for (var _j = _cap; _j < _c.capacity; _j++) if (_c.slots[_j] != undefined) _high += 1;
    return _free >= _high + _extra;
}

/// Resizes the backpack; items in vanishing slots move to free lower slots (check first with inv_capacity_check).
/// Returns the number of stacks that moved.
function inv__resize(_cap) {
    var _c = global.__inv.S.bag;
    if (_cap == _c.capacity) return 0;
    var _moved = 0;
    for (var _j = _cap; _j < _c.capacity; _j++) {
        if (_c.slots[_j] == undefined) continue;
        var _f = inv_first_free(_c, _cap);
        if (_f < 0) { log_error("inv", "resize to " + string(_cap) + " would lose items - kept the old size"); return 0; }
        _c.slots[_f] = _c.slots[_j];
        _c.slots[_j] = undefined;
        _moved += 1;
    }
    var _old = _c.capacity;
    array_resize(_c.slots, _cap);
    for (var _k = _old; _k < _cap; _k++) _c.slots[_k] = undefined;
    _c.capacity = _cap;
    inv__changed(_c, []);
    return _moved;
}

// ---- ground-drop stub (TODO(step-32): real world items) ---------------------------------------------------------

function inv__ground_register(_g) {
    var _v = actor_interact_verb("pickup", "inv.verb.pickup", "inv_pickup", 0, 0, "");
    _g.iid = actor_interact_register(InteractKind.GENERIC, _g.map_id, _g.px, _g.py, [_v], { owner: INV_OWNER, data: _g });
}

/// @function inv_ground_add(stack)
/// @description Parks a stack at the hero's feet. Without a hero (selftests) it is stored at 0,0 and not interactable.
/// @returns {Struct} The ground record
function inv_ground_add(_stack) {
    var _h = equip_hero();
    var _g = { map_id: (_h != undefined) ? _h.map_id : "", px: (_h != undefined) ? _h.pos_x : 0, py: (_h != undefined) ? _h.pos_y : 0,
               stack: item_clone(_stack), iid: -1 };
    _stack.count = 0;
    array_push(global.__inv.S.ground, _g);
    if (_h != undefined && global.__inv.test_hero == undefined) inv__ground_register(_g);
    global.__inv.ver += 1;
    return _g;
}

/// @function inv_ground_count()
/// @returns {Real}
function inv_ground_count() { return array_length(global.__inv.S.ground); }

/// @function inv_drop(container, i, [n])
/// @returns {String} "", "empty" or "locked"
function inv_drop(_c, _i, _n = -1) {
    var _s = inv_get(_c, _i);
    if (_s == undefined) return "empty";
    if (inv_is_locked(_s)) return "locked";
    var _out = inv_take_slot(_c, _i, _n);
    if (_out == undefined) return "empty";
    inv__emit_dropped(_out);
    inv_ground_add(_out);
    return "";
}

function inv__emit_dropped(_s) {
    var _h = equip_hero();
    evt_emit("item_dropped", { def_id: _s.def_id, count: _s.count, map_id: (_h != undefined) ? _h.map_id : "",
        pos_x: (_h != undefined) ? _h.pos_x : 0, pos_y: (_h != undefined) ? _h.pos_y : 0 });
}

function inv__query_pickup(_I, _V, _out) {
    // nothing to veto: a full backpack answers when used
}

function inv__do_pickup(_I, _V, _a) {
    var _g = _I.data;
    var _name = item_name(_g.stack);
    var _before = _g.stack.count;
    var _left = inv_add(global.__inv.S.bag, _g.stack);
    if (_left >= _before) return T("inv.msg.full");
    var _took = _before - _left;
    if (_left <= 0) {
        var _ix = array_get_index(global.__inv.S.ground, _g);
        if (_ix >= 0) array_delete(global.__inv.S.ground, _ix, 1);
        actor_interact_unregister(_I.iid);
        global.__inv.ver += 1;
    }
    return T("inv.msg.picked", { name: _name, n: _took });
}

function inv__submit_ground() {
    var _g = global.__inv.S.ground;
    var _n = array_length(_g);
    if (_n == 0) return;
    var _map = actor_current_map_id();
    for (var _i = 0; _i < _n; _i++) {
        var _r = _g[_i];
        if (_r.map_id != _map) continue;
        if (_r.px < cam_view_x() - 32 || _r.px > cam_view_x() + VIEW_W + 32 || _r.py < cam_view_y() - 32 || _r.py > cam_view_y() + VIEW_H + 32) continue;
        rq_submit(render_rq(), _r.py, 0, global.__inv.drawer, _i);
    }
}

function inv__draw_ground(_i) {
    var _g = global.__inv.S.ground;
    if (_i >= array_length(_g)) return;
    var _r = _g[_i];
    var _h = inv_icon(_r.stack);
    asset_draw(_h, _r.px - 6, _r.py - 10, false, c_white, 1, 0.5);
}

/// @function inv_icon(stack)
/// @returns {Real} Frame handle of the item's 24x24 icon (cached per def)
function inv_icon(_s) {
    static _cache = {};
    var _h = _cache[$ _s.def_id];
    if (_h == undefined) {
        var _d = item_def(_s.def_id);
        _h = asset_frame("icons/item/" + ((_d == undefined) ? "missing" : _d.icon));
        _cache[$ _s.def_id] = _h;
    }
    return _h;
}

// ---- invariants -------------------------------------------------------------------------------------------------

/// @function inv_check()
/// @returns {Array<String>} Problems found (empty = OK)
function inv_check() {
    var _S = global.__inv.S;
    var _errs = [], _uids = {};
    var _all = [];
    for (var _i = 0; _i < _S.bag.capacity; _i++) if (_S.bag.slots[_i] != undefined) array_push(_all, { w: "backpack " + string(_i + 1), s: _S.bag.slots[_i] });
    var _sn = variable_struct_get_names(_S.stashes);
    for (var _k = 0; _k < array_length(_sn); _k++) {
        var _c = _S.stashes[$ _sn[_k]];
        if (array_length(_c.slots) != _c.capacity) array_push(_errs, _c.cid + ": slot count differs from capacity");
        for (var _j = 0; _j < array_length(_c.slots); _j++) if (_c.slots[_j] != undefined) array_push(_all, { w: _c.cid + " " + string(_j + 1), s: _c.slots[_j] });
    }
    for (var _e = 0; _e < EQUIP_N; _e++) if (_S.equip[_e] != undefined) array_push(_all, { w: equip_slot_id(_e), s: _S.equip[_e] });
    for (var _g = 0; _g < array_length(_S.ground); _g++) array_push(_all, { w: "ground " + string(_g + 1), s: _S.ground[_g].stack });
    for (var _a = 0; _a < array_length(_all); _a++) {
        var _s = _all[_a].s;
        if (_s.count < 1) array_push(_errs, _all[_a].w + ": count " + string(_s.count));
        else if (_s.missing == undefined && _s.count > item_stack_max(_s)) array_push(_errs, _all[_a].w + ": " + string(_s.count) + " over stack_max");
        if (_s.uid > 0) {
            var _u = string(_s.uid);
            if (_uids[$ _u] != undefined) array_push(_errs, _all[_a].w + ": uid " + _u + " also in " + _uids[$ _u]);
            else _uids[$ _u] = _all[_a].w;
        }
    }
    if (_S.bag.capacity != equip_capacity_for(_S.equip[EQUIP_BAG])) array_push(_errs, "backpack capacity does not match the bag");
    var _h = equip_hero();
    if (_h != undefined) {
        var _have = stats_mod_count_prefix(_h, "equip:"), _want = equip_mod_count();
        if (_have != _want) array_push(_errs, "equipment modifiers: " + string(_have) + " on the hero, expected " + string(_want));
    }
    return _errs;
}

// ---- save module `inv` ------------------------------------------------------------------------------------------

function inv__pack(_slots) {
    var _out = [];
    for (var _i = 0; _i < array_length(_slots); _i++) if (_slots[_i] != undefined) array_push(_out, { i: _i, s: item_serialize(_slots[_i]) });
    return _out;
}

/// Places saved {i, s} records; a record whose slot does not exist goes to the first free one, else the ground.
function inv__unpack(_c, _list) {
    if (!is_array(_list)) return;
    for (var _k = 0; _k < array_length(_list); _k++) {
        var _r = _list[_k];
        if (!is_struct(_r)) continue;
        var _s = item_deserialize(_r[$ "s"]);
        if (_s == undefined) continue;
        var _i = _r[$ "i"] ?? -1;
        if (_i < 0 || _i >= _c.capacity || _c.slots[_i] != undefined) _i = inv_first_free(_c);
        if (_i >= 0) _c.slots[_i] = _s;
        else array_push(global.__inv.S.ground, { map_id: "", px: 0, py: 0, stack: _s, iid: -1 });
    }
}

function inv__save() {
    var _S = global.__inv.S;
    var _eq = {};
    for (var _e = 0; _e < EQUIP_N; _e++) if (_S.equip[_e] != undefined) _eq[$ equip_slot_id(_e)] = item_serialize(_S.equip[_e]);
    var _st = {};
    var _n = variable_struct_get_names(_S.stashes);
    array_sort(_n, true);
    for (var _k = 0; _k < array_length(_n); _k++) {
        var _c = _S.stashes[$ _n[_k]];
        _st[$ _n[_k]] = { cap: _c.capacity, items: inv__pack(_c.slots) };
    }
    var _gr = [];
    for (var _g = 0; _g < array_length(_S.ground); _g++) {
        var _r = _S.ground[_g];
        array_push(_gr, { map: _r.map_id, x: _r.px, y: _r.py, s: item_serialize(_r.stack) });
    }
    return { equip: _eq, bag: inv__pack(_S.bag.slots), stashes: _st, ground: _gr };
}

function inv__load(_d, _bufs) {
    actor_interact_unregister_owner(INV_OWNER);
    global.__inv.S = inv__state_new();
    global.__inv.dirty = true;
    global.__inv.ver += 1;
    if (!is_struct(_d)) return;
    var _S = global.__inv.S;
    var _eq = _d[$ "equip"];
    if (is_struct(_eq)) {
        for (var _e = 0; _e < EQUIP_N; _e++) {
            var _o = _eq[$ equip_slot_id(_e)];
            if (_o != undefined) _S.equip[_e] = item_deserialize(_o);
        }
    }
    inv__resize(equip_capacity_for(_S.equip[EQUIP_BAG]));
    inv__unpack(_S.bag, _d[$ "bag"]);
    var _st = _d[$ "stashes"];
    if (is_struct(_st)) {
        var _n = variable_struct_get_names(_st);
        for (var _k = 0; _k < array_length(_n); _k++) {
            var _r = _st[$ _n[_k]];
            var _c = new Container(_n[_k], "stash", _r[$ "cap"] ?? data_bal("inventory.stash_default_slots", 40));
            _S.stashes[$ _n[_k]] = _c;
            inv__unpack(_c, _r[$ "items"]);
        }
    }
    var _gr = _d[$ "ground"];
    if (is_array(_gr)) {
        for (var _g = 0; _g < array_length(_gr); _g++) {
            var _q = _gr[_g];
            var _s = item_deserialize(_q[$ "s"]);
            if (_s != undefined) array_push(_S.ground, { map_id: _q[$ "map"] ?? "", px: _q[$ "x"] ?? 0, py: _q[$ "y"] ?? 0, stack: _s, iid: -1 });
        }
    }
}

function inv__migrate(_d, _from, _bufs) {
    return _d;
}

/// After every module loaded: ground prompts again, equipment modifiers recomputed from state.
function inv__fixup() {
    var _gr = global.__inv.S.ground;
    for (var _i = 0; _i < array_length(_gr); _i++) if (_gr[_i].iid < 0 && _gr[_i].map_id != "") inv__ground_register(_gr[_i]);
    global.__inv.dirty = true;
    equip_recompute();
}
