/// scr_inv_equip (IDE folder Items) — Step 31 equipment (prefix equip_), item use with an effect-handler registry
/// (prefix inv_) and durability. Equipped gear is recomputed from state into the stat stack (source `equip:<slot>`);
/// the Soul Vessel feeds legion capacity through legion_bonus_set. Docs: docs/systems/inventory.md.

#macro EQUIP_N          13
#macro EQUIP_MAIN       0
#macro EQUIP_OFF        1
#macro EQUIP_RING1      9
#macro EQUIP_RING2      10
#macro EQUIP_VESSEL     11
#macro EQUIP_BAG        12

/// @function equip_slot_id(ix)
/// @returns {String}
function equip_slot_id(_ix) {
    static _ids = ["main_hand", "off_hand", "head", "chest", "legs", "boots", "gloves", "cloak", "amulet", "ring1", "ring2", "soul_vessel", "bag"];
    return _ids[_ix];
}

/// @function equip_slot_index(id)
/// @returns {Real} 0..12 or -1
function equip_slot_index(_id) {
    for (var _i = 0; _i < EQUIP_N; _i++) if (equip_slot_id(_i) == _id) return _i;
    return -1;
}

/// @function equip_init()
/// @description Called by inv_init: Soul Vessel tree system, effect handlers, durability + load listeners.
function equip_init() {
    tree_system_register("soul_vessel", true);
    inv_effect_register("restore_hp", inv__fx_hp);
    inv_effect_register("restore_mana", inv__fx_mana);
    inv_effect_register("restore_stamina", inv__fx_stamina);
    inv_effect_register("apply_status", inv__fx_status);
    inv_effect_register("add_souls", inv__fx_souls);
    inv_effect_register("learn_spell", inv__fx_learn);
    evt_on("actor_damaged", INV_OWNER, equip__on_damaged);
}

/// @function equip_hero()
/// @returns {Struct|Undefined} The hero actor (selftests set global.__inv.test_hero)
function equip_hero() {
    if (global.__inv.test_hero != undefined) return global.__inv.test_hero;
    return actor_player_hero();
}

/// @function equip_get(ix)
/// @returns {Struct|Undefined} ItemStack worn in a slot
function equip_get(_ix) { return global.__inv.S.equip[_ix]; }

/// @function equip_capacity_for(bag_stack)
/// @returns {Real} Backpack capacity with that bag (undefined = none), clamped base..max
function equip_capacity_for(_bag) {
    var _base = data_bal("inventory.base_slots", 20), _max = data_bal("inventory.max_slots", 60);
    var _n = 0;
    if (_bag != undefined) {
        var _d = item_def(_bag.def_id);
        _n = _bag.meta[$ "dev_slots"] ?? ((_d == undefined) ? 0 : data_get(_d, "bag_slots", 0));
    }
    return clamp(_base + _n, _base, _max);
}

/// True for a two-handed weapon stack.
function equip__two_handed(_s) {
    if (_s == undefined) return false;
    var _d = item_def(_s.def_id);
    if (_d == undefined) return false;
    var _w = _d[$ "weapon"];
    return is_struct(_w) && _w.hands == 2;
}

/// @function equip_target_slot(stack, [wanted])
/// @description Where an item goes: its slot, or for rings the wanted ring slot, else the first free one, else ring1.
/// @returns {Real} Slot index, or -1 (not wearable / wrong slot)
function equip_target_slot(_s, _wanted = -1) {
    var _d = item_def(_s.def_id);
    if (_d == undefined) return -1;
    var _slot = data_get(_d, "slot", "");
    if (_slot == "") return -1;
    if (_slot == "ring") {
        if (_wanted == EQUIP_RING1 || _wanted == EQUIP_RING2) return _wanted;
        if (_wanted >= 0) return -1;
        if (equip_get(EQUIP_RING1) == undefined) return EQUIP_RING1;
        return (equip_get(EQUIP_RING2) == undefined) ? EQUIP_RING2 : EQUIP_RING1;
    }
    var _ix = equip_slot_index(_slot);
    return (_wanted >= 0 && _wanted != _ix) ? -1 : _ix;
}

/// @function equip_requirement(stack)
/// @description Checked against level and invested attributes (gear bonuses never count).
/// @returns {Struct|Undefined} undefined = met, else {key: "level" | attribute id, need}
function equip_requirement(_s) {
    var _h = equip_hero();
    if (_h == undefined) return undefined;
    var _lv = item_required_level(_s);
    if (stats_level(_h) < _lv) return { key: "level", need: _lv };
    var _d = item_def(_s.def_id);
    if (_d == undefined) return undefined;
    var _req = data_get(_d, "req", {});
    var _ids = stats_attr_ids();
    var _R = stats_record(_h);
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _need = _req[$ _ids[_i]];
        if (_need != undefined && _R.inv[_i] < _need) return { key: _ids[_i], need: _need };
    }
    return undefined;
}

/// @function equip_reason_text(code, [stack])
/// @returns {String} Player message for a refusal code
function equip_reason_text(_why, _s = undefined) {
    if (_why == "req" && _s != undefined) {
        var _r = equip_requirement(_s);
        if (_r == undefined) return "";
        if (_r.key == "level") return T("inv.reason.level", { n: _r.need });
        return T("inv.reason.attr", { n: _r.need, attr: T("stats.attr." + _r.key) });
    }
    return T("inv.reason." + _why);
}

/// @function equip_check(stack, [wanted])
/// @description May this stack be worn now? Does not look at backpack space.
/// @returns {String} "" | "not_gear" | "req" | "two_handed"
function equip_check(_s, _wanted = -1) {
    var _ix = equip_target_slot(_s, _wanted);
    if (_ix < 0) return "not_gear";
    if (equip_requirement(_s) != undefined) return "req";
    if (_ix == EQUIP_OFF && equip__two_handed(equip_get(EQUIP_MAIN))) return "two_handed";
    return "";
}

/// @function equip_from(container, i, [wanted])
/// @description Wears the stack in a container slot. Displaced gear goes to the backpack.
/// @returns {String} "" | "compacted" (done, items moved) | refusal: not_gear, req, two_handed, full, bag_items, empty
function equip_from(_c, _i, _wanted = -1) {
    var _s = inv_get(_c, _i);
    if (_s == undefined) return "empty";
    var _why = equip_check(_s, _wanted);
    if (_why != "") return _why;
    var _S = global.__inv.S;
    var _bag = _S.bag;
    var _ix = equip_target_slot(_s, _wanted);
    var _old = _S.equip[_ix];
    var _off = (_ix == EQUIP_MAIN && equip__two_handed(_s)) ? _S.equip[EQUIP_OFF] : undefined;
    var _from_bag = (_c == _bag);
    var _cap = (_ix == EQUIP_BAG) ? equip_capacity_for(_s) : _bag.capacity;
    // room check before anything moves
    var _need = (_old != undefined ? 1 : 0) + (_off != undefined ? 1 : 0);
    var _freed = _from_bag ? 1 : 0;
    if (_from_bag) _c.slots[_i] = undefined;
    var _ok = (_ix == EQUIP_BAG) ? inv_capacity_check(_cap, _need) : true;
    if (_ok && _ix != EQUIP_BAG) _ok = (_bag.capacity - inv_used(_bag)) >= _need;
    if (!_ok) {
        if (_from_bag) _c.slots[_i] = _s;
        return (_ix == EQUIP_BAG && _cap < _bag.capacity) ? "bag_items" : "full";
    }
    if (!_from_bag) _c.slots[_i] = undefined;
    _S.equip[_ix] = _s;
    var _moved = (_ix == EQUIP_BAG) ? inv__resize(_cap) : 0;
    var _ch = _from_bag ? [_i] : [];
    if (_old != undefined) {
        var _t = (_from_bag && _i < _bag.capacity && _bag.slots[_i] == undefined) ? _i : inv_first_free(_bag);
        _bag.slots[_t] = _old;
        array_push(_ch, _t);
    }
    if (_off != undefined) {
        _S.equip[EQUIP_OFF] = undefined;
        var _t2 = inv_first_free(_bag);
        _bag.slots[_t2] = _off;
        array_push(_ch, _t2);
        equip__emit(EQUIP_OFF, _off, undefined);
    }
    if (!_from_bag) inv__changed(_c, [_i]);
    inv__changed(_bag, _ch);
    equip_recompute();
    equip__emit(_ix, _old, _s);
    return (_moved > 0) ? "compacted" : "";
}

/// @function equip_unequip(ix, [dst], [di])
/// @description Takes gear off into the backpack (or the given container / slot).
/// @returns {String} "" | "compacted" | "empty" | "full" | "bag_items"
function equip_unequip(_ix, _dst = undefined, _di = -1) {
    var _S = global.__inv.S;
    var _s = _S.equip[_ix];
    if (_s == undefined) return "empty";
    var _c = (_dst == undefined) ? _S.bag : _dst;
    var _cap = (_ix == EQUIP_BAG) ? equip_capacity_for(undefined) : _S.bag.capacity;
    var _into_bag = (_c == _S.bag);
    if (_ix == EQUIP_BAG && !inv_capacity_check(_cap, _into_bag ? 1 : 0)) return "bag_items";
    if (_di < 0 || _di >= _c.capacity || _c.slots[_di] != undefined || (_into_bag && _di >= _cap)) _di = inv_first_free(_c, _into_bag ? _cap : -1);
    if (_di < 0 && !_into_bag) return "full";
    if (_di < 0 && _ix != EQUIP_BAG) return "full";
    _S.equip[_ix] = undefined;
    var _moved = (_ix == EQUIP_BAG) ? inv__resize(_cap) : 0;
    if (_di < 0 || _di >= _c.capacity || _c.slots[_di] != undefined) _di = inv_first_free(_c);
    _c.slots[_di] = _s;
    inv__changed(_c, [_di]);
    equip_recompute();
    equip__emit(_ix, _s, undefined);
    return (_moved > 0) ? "compacted" : "";
}

/// @function equip_dev_bag(total)
/// @description Dev: a bag so that the total capacity is `total` (clamped base..max). Replaces the worn bag (a real
///              bag goes to the backpack, an old dev bag is thrown away).
/// @returns {String} "" | "compacted" | "bag_items"
function equip_dev_bag(_total) {
    var _S = global.__inv.S;
    var _base = data_bal("inventory.base_slots", 20);
    var _cap = clamp(_total, _base, data_bal("inventory.max_slots", 60));
    var _old = _S.equip[EQUIP_BAG];
    var _keep = (_old != undefined && _old.meta[$ "dev_slots"] == undefined) ? 1 : 0;
    if (!inv_capacity_check(_cap, _keep)) return "bag_items";
    var _new = item_create("cloth_pouch");
    _new.meta.dev_slots = _cap - _base;
    _S.equip[EQUIP_BAG] = _new;
    var _moved = inv__resize(_cap);
    if (_keep > 0) inv_add(_S.bag, _old);
    equip_recompute();
    equip__emit(EQUIP_BAG, _old, _new);
    return (_moved > 0) ? "compacted" : "";
}

/// @function equip_destroy(ix)
/// @description Removes a worn item for good (Step 34: a burnt-out torch).
function equip_destroy(_ix) {
    var _s = equip_get(_ix);
    if (_s == undefined) return;
    global.__inv.S.equip[_ix] = undefined;
    equip_recompute();
    equip__emit(_ix, _s, undefined);
}

function equip__emit(_ix, _old, _new) {
    global.__inv.ver += 1;
    evt_emit("equip_changed", { slot: equip_slot_id(_ix), old_def: (_old == undefined) ? "" : _old.def_id, new_def: (_new == undefined) ? "" : _new.def_id });
}

// ---- modifiers (recomputed from state, never patched) -----------------------------------------------------------

/// The modifiers one worn stack gives, one entry per (stat, op): [{stat, op, value}]. Broken gear gives nothing.
function equip__slot_mods(_s) {
    var _out = [];
    if (_s == undefined || item_is_broken(_s)) return _out;
    var _fx = item_stat_effects(_s);
    for (var _i = 0; _i < array_length(_fx); _i++) {
        var _e = _fx[_i];
        var _found = false;
        for (var _j = 0; _j < array_length(_out); _j++) {
            var _o = _out[_j];
            if (_o.stat != _e.stat || _o.op != _e.op) continue;
            if (_e.op == "mul") _o.value *= _e.value; else _o.value += _e.value;
            _found = true;
            break;
        }
        if (!_found) array_push(_out, { stat: _e.stat, op: _e.op, value: _e.value });
    }
    return _out;
}

/// Adds one modifier into a merged list (one entry per stat and op).
function equip__merge(_list, _e) {
    for (var _j = 0; _j < array_length(_list); _j++) {
        var _o = _list[_j];
        if (_o.stat != _e.stat || _o.op != _e.op) continue;
        if (_e.op == "mul") _o.value *= _e.value; else _o.value += _e.value;
        return;
    }
    array_push(_list, { stat: _e.stat, op: _e.op, value: _e.value });
}

/// The modifiers of a whole 13-slot loadout: item stats plus unique and set effects (Step 33), one per (stat, op) so
/// full relic gear stays far below stats.max_mods.
function equip__loadout_mods(_loadout, _collected) {
    var _out = [];
    for (var _ix = 0; _ix < EQUIP_N; _ix++) {
        var _m = equip__slot_mods(_loadout[_ix]);
        for (var _k = 0; _k < array_length(_m); _k++) equip__merge(_out, _m[_k]);
    }
    for (var _s = 0; _s < array_length(_collected.stats); _s++) equip__merge(_out, _collected.stats[_s]);
    return _out;
}

/// Replaces every equip: modifier on the actor with those of a 13-slot loadout. Returns gear_collect of the loadout.
function equip__apply(_h, _loadout) {
    stats_mod_remove_prefix(_h, "equip:");
    var _c = gear_collect(_loadout);
    var _m = equip__loadout_mods(_loadout, _c);
    for (var _k = 0; _k < array_length(_m); _k++) stats_mod_add(_h, _m[_k].stat, _m[_k].op, _m[_k].value, "equip:gear");
    return _c;
}

/// @function equip_mod_count()
/// @returns {Real} Modifiers the worn gear should have on the hero
function equip_mod_count() {
    var _load = global.__inv.S.equip;
    return array_length(equip__loadout_mods(_load, gear_collect(_load)));
}

/// @function equip_weapon_for(actor)
/// @description The hero's resolved main-hand weapon (cached until the inventory changes); undefined for everyone else,
///              an empty hand or a broken weapon.
/// @returns {Struct|Undefined}
function equip_weapon_for(_a) {
    static _ver = -1;
    static _stack = undefined;
    static _w = undefined;
    if (!variable_global_exists("__inv") || global.__inv.S == undefined || _a == undefined || _a != equip_hero()) return undefined;
    var _s = global.__inv.S.equip[EQUIP_MAIN];
    if (_s == undefined || item_is_broken(_s)) return undefined;
    if (_s != _stack || _ver != global.__inv.ver) {
        _stack = _s;
        _ver = global.__inv.ver;
        _w = item_resolved_weapon(_s);
    }
    return _w;
}

/// Soul Vessel capacity of a stack (0 for none / broken).
function equip__vessel_capacity(_s) {
    if (_s == undefined || item_is_broken(_s)) return 0;
    return item_legion_capacity(_s);
}

/// @function equip_recompute()
/// @description Modifiers and legion capacity from the worn gear. Safe without a hero (done again when one appears).
function equip_recompute() {
    var _I = global.__inv;
    if (_I.test_hero == undefined) legion_bonus_set("equip:soul_vessel", "capacity", equip__vessel_capacity(equip_get(EQUIP_VESSEL)));
    var _h = equip_hero();
    if (_h == undefined) { _I.dirty = true; return; }
    var _c = equip__apply(_h, _I.S.equip);
    if (_I.test_hero == undefined) gear_procs_set(_c.procs);
    gear_visual_apply(_h, _I.S.equip);          // Step 33 B: every gear change passes through here
    _I.dirty = false;
    _I.synced_aid = _h.aid;
}

/// @function inv_update(simulating)
/// @description Per frame (obj_game): follows a new / respawned hero and runs item cooldowns.
function inv_update(_sim) {
    var _I = global.__inv;
    var _h = actor_player_hero();
    if (_h != undefined && (_I.dirty || _h.aid != _I.synced_aid)) equip_recompute();
    // a rebuilt hero (load, respawn into the same record) starts in its base look
    if (_h != undefined && _h.anim != undefined && !_h.anim.dressed) gear_visual_apply(_h, _I.S.equip);
    if (!_sim) return;
    gear_update();
    var _cd = _I.S.cd;
    static _names = [];
    static _seen = undefined;
    static _count = -1;
    if (_seen != _cd || _count != variable_struct_names_count(_cd)) {
        _seen = _cd;
        _count = variable_struct_names_count(_cd);
        _names = variable_struct_get_names(_cd);
    }
    for (var _i = 0; _i < _count; _i++) {
        var _v = _cd[$ _names[_i]];
        if (_v > 0) _cd[$ _names[_i]] = max(0, _v - DT);
    }
}

// ---- compare preview --------------------------------------------------------------------------------------------

/// @function equip_compare_slot(stack)
/// @description The slot a tooltip compares against: rings compare with the weaker ring (empty first).
/// @returns {Real} Slot index or -1
function equip_compare_slot(_s) {
    var _ix = equip_target_slot(_s);
    if (_ix != EQUIP_RING1 && _ix != EQUIP_RING2) return _ix;
    var _a = equip_get(EQUIP_RING1), _b = equip_get(EQUIP_RING2);
    if (_a == undefined) return EQUIP_RING1;
    if (_b == undefined) return EQUIP_RING2;
    return (item_value(_b) < item_value(_a)) ? EQUIP_RING2 : EQUIP_RING1;
}

/// @function equip_preview(stack)
/// @description Stat changes if `stack` were worn (two-handers replace both hands). Current vitals are untouched.
/// @returns {Array<Struct>} [{ix, delta}] of the stats that change
function equip_preview(_s) {
    var _out = [];
    var _h = equip_hero();
    var _slot = equip_compare_slot(_s);
    if (_h == undefined || _slot < 0) return _out;
    var _R = stats_record(_h);
    var _hp = _R.hp, _mana = _R.mana, _st = _R.stamina;
    var _n = stats_count();
    var _cur = array_create(_n, 0);
    for (var _i = 0; _i < _n; _i++) _cur[_i] = stats_val(_h, _i);
    var _load = array_create(EQUIP_N, undefined);
    array_copy(_load, 0, global.__inv.S.equip, 0, EQUIP_N);
    _load[_slot] = _s;
    if (_slot == EQUIP_MAIN && equip__two_handed(_s)) _load[EQUIP_OFF] = undefined;
    if (_slot == EQUIP_OFF && equip__two_handed(_load[EQUIP_MAIN])) _load[EQUIP_MAIN] = undefined;
    equip__apply(_h, _load);
    for (var _j = 0; _j < _n; _j++) {
        var _d = stats_val(_h, _j) - _cur[_j];
        if (abs(_d) > 0.00001) array_push(_out, { ix: _j, delta: _d });
    }
    equip__apply(_h, global.__inv.S.equip);
    stats_val(_h, 0);       // recompute with the real gear before the vitals go back
    _R.hp = _hp; _R.mana = _mana; _R.stamina = _st;
    return _out;
}

// ---- use --------------------------------------------------------------------------------------------------------

/// @function inv_effect_register(type, fn)
/// @description fn(hero, effect, potency, [stack]) -> true when it did something (the item is consumed only then).
function inv_effect_register(_type, _fn) { global.__inv.fx[$ _type] = _fn; }

function inv__fx_hp(_h, _e, _q) {
    if (actor_get_hp(_h) >= actor_get_hp_max(_h)) return false;
    return stats_heal(_h, round(_e.amount * _q)) > 0;
}

function inv__fx_mana(_h, _e, _q) {
    if (actor_get_mana(_h) >= actor_get_mana_max(_h)) return false;
    stats_set_mana(_h, actor_get_mana(_h) + round(_e.amount * _q));
    return true;
}

function inv__fx_stamina(_h, _e, _q) {
    if (actor_get_stamina(_h) >= actor_get_stamina_max(_h)) return false;
    stats_set_stamina(_h, actor_get_stamina(_h) + round(_e.amount * _q));
    return true;
}

function inv__fx_status(_h, _e, _q) { return combat_status_apply(_h, _e.status, data_get(_e, "duration", -1)); }

function inv__fx_souls(_h, _e, _q) {
    soul_add(round(_e.amount * _q));
    return true;
}

function inv__fx_learn(_h, _e, _q) { return spell_learn(_e.spell); }

/// @function inv_cooldown_left(def)
/// @returns {Real} Seconds left in the item's cooldown group
function inv_cooldown_left(_def) {
    var _u = (_def == undefined) ? undefined : _def[$ "use"];
    if (!is_struct(_u)) return 0;
    var _g = data_get(_u, "cooldown_group", "");
    return (_g == "") ? 0 : (global.__inv.S.cd[$ _g] ?? 0);
}

/// @function inv_cooldown_length(def)
/// @returns {Real} Full cooldown: the item's own, else inventory.potion_cooldown_s for the potion group, else 0
function inv_cooldown_length(_def) {
    var _u = _def[$ "use"];
    if (!is_struct(_u)) return 0;
    var _len = data_get(_u, "cooldown", -1);
    if (_len >= 0) return _len;
    return (data_get(_u, "cooldown_group", "") == "potion") ? data_bal("inventory.potion_cooldown_s", 1.0) : 0;
}

/// @function inv_use(container, i)
/// @description Runs use.effects of the stack. One unit is consumed only when an effect did something.
/// @returns {String} "" used | "not_usable" | "cooldown" | "no_effect" | "dead"
function inv_use(_c, _i) {
    var _s = inv_get(_c, _i);
    if (_s == undefined) return "not_usable";
    var _def = item_def(_s.def_id);
    var _u = (_def == undefined) ? undefined : _def[$ "use"];
    if (!is_struct(_u)) return "not_usable";
    var _h = equip_hero();
    if (_h == undefined || actor_get_hp(_h) <= 0) return "dead";
    if (inv_cooldown_left(_def) > 0) return "cooldown";
    var _q = item_quality_mult(_s.quality, "stat");
    var _ok = false;
    var _fx = _u.effects;
    for (var _k = 0; _k < array_length(_fx); _k++) {
        var _fn = global.__inv.fx[$ _fx[_k].type];
        if (_fn == undefined) {
            log_once("inv.fx." + _fx[_k].type, LogLevel.WARN, "inv", "no handler for use effect '" + _fx[_k].type + "' (" + _s.def_id + ")");
            continue;
        }
        if (_fn(_h, _fx[_k], _q, _s)) _ok = true;
    }
    var _def_id = _s.def_id;
    if (_ok) {
        var _g = data_get(_u, "cooldown_group", "");
        if (_g != "") global.__inv.S.cd[$ _g] = inv_cooldown_length(_def);
        if (data_get(_u, "consume", true)) {
            _s.count -= 1;
            if (_s.count <= 0) _c.slots[_i] = undefined;
            inv__changed(_c, [_i]);
        }
    }
    evt_emit("item_used", { def_id: _def_id, ok: _ok });
    return _ok ? "" : "no_effect";
}

/// @function inv_use_def(def_id)
/// @description Hotbar use: the first matching stack of the backpack. Toasts the refusal.
/// @returns {String} inv_use code, or "none" when the backpack holds none
function inv_use_def(_def_id) {
    var _bag = global.__inv.S.bag;
    var _i = inv_find_def(_bag, _def_id);
    var _why = (_i < 0) ? "none" : inv_use(_bag, _i);
    if (_why != "") ui_toast(T("inv.reason." + _why), "warn", 2);
    return _why;
}

// ---- durability -------------------------------------------------------------------------------------------------

/// Lowers the durability of one worn stack by 1; a break removes its modifiers and says so.
function equip__wear(_ix) {
    var _s = equip_get(_ix);
    if (_s == undefined) return;
    var _d = item_def(_s.def_id);
    if (_d == undefined || _d.dur_max <= 0 || _s.dur <= 0) return;
    item_dur_set(_s, _s.dur - 1);
    global.__inv.ver += 1;
    if (item_is_broken(_s)) {
        equip_recompute();
        ui_toast(T("inv.msg.broke", { name: item_name(_s) }), "bad", 4);
    }
}

/// actor_damaged: weapons wear every N hits dealt, armour every N hits taken (damage over time never wears).
function equip__on_damaged(_p) {
    if (_p.dot || _p.immune) return;
    var _h = equip_hero();
    if (_h == undefined) return;
    var _S = global.__inv.S;
    if (_p.attacker_id == _h.aid && _p.target_id != _h.aid) {
        _S.wear_dealt += 1;
        if (_S.wear_dealt >= data_bal("inventory.weapon_hits_per_wear", 5)) {
            _S.wear_dealt = 0;
            equip__wear(EQUIP_MAIN);
        }
    } else if (_p.target_id == _h.aid) {
        _S.wear_taken += 1;
        if (_S.wear_taken >= data_bal("inventory.armor_hits_per_wear", 3)) {
            _S.wear_taken = 0;
            for (var _ix = EQUIP_OFF; _ix < EQUIP_RING1; _ix++) {
                var _s = equip_get(_ix);
                var _d = (_s == undefined) ? undefined : item_def(_s.def_id);
                if (_d != undefined && is_struct(_d[$ "armor"])) equip__wear(_ix);
            }
        }
    }
}
