/// scr_inv_dev (IDE folder Debug) — Step 31 console commands: take, clear_inv, bag, stash, wear, invcheck, inv.
/// `give` (scr_items_dev) now feeds the backpack. Docs: docs/systems/inventory.md.

/// @function inv_dev_init()
/// @description Boot, after inv_init and con_init.
function inv_dev_init() {
    con_register("take", "take <def_id> [n]: remove items from the backpack (locked stacks stay)", inv_dev__cmd_take,
        [{ name: "def_id", type: "string" }, { name: "n", type: "int", optional: true, def: 1 }]);
    con_register("clear_inv", "clear_inv: empty the backpack, equipment and ground drops (stashes stay)", inv_dev__cmd_clear);
    con_register("bag", "bag <def_id> | bag slots <n>: wear a bag, or a dev bag giving n slots in total", inv_dev__cmd_bag,
        [{ name: "def_id", type: "string" }, { name: "n", type: "int", optional: true, def: 0 }]);
    con_register("stash", "stash [place]: open a stash beside the backpack (default dev)", inv_dev__cmd_stash,
        [{ name: "place", type: "string", optional: true, def: "dev" }]);
    con_register("wear", "wear <def_id|slot> <percent>: set durability of the first matching item", inv_dev__cmd_wear,
        [{ name: "what", type: "string" }, { name: "percent", type: "int" }]);
    con_register("invcheck", "invcheck: counts, uids, capacity and equipment modifiers", inv_dev__cmd_check);
    con_register("inv", "inv: list the backpack and equipment", inv_dev__cmd_list);
}

function inv_dev__cmd_take(_a) {
    var _n = inv_remove_def(inv_backpack(), _a.def_id, max(1, _a.n));
    if (_n > 0) con_ok("removed " + string(_n) + " x " + item_resolve_id(_a.def_id));
    else con_error("none in the backpack (or locked)");
}

function inv_dev__cmd_clear(_a) {
    var _S = global.__inv.S;
    for (var _i = 0; _i < _S.bag.capacity; _i++) _S.bag.slots[_i] = undefined;
    for (var _e = 0; _e < EQUIP_N; _e++) _S.equip[_e] = undefined;
    actor_interact_unregister_owner(INV_OWNER);
    _S.ground = [];
    inv__resize(equip_capacity_for(undefined));
    inv__changed(_S.bag, []);
    equip_recompute();
    con_ok("backpack, equipment and ground drops emptied");
}

function inv_dev__cmd_bag(_a) {
    var _why;
    if (_a.def_id == "slots") {
        _why = equip_dev_bag(_a.n);
    } else {
        var _def = item_def(_a.def_id);
        if (_def == undefined || _def.type != "bag") { con_error("not a bag: " + _a.def_id + " (itemlist bag)"); return; }
        // goes through a one-slot holder so a full backpack can still take a bigger bag
        var _tmp = new Container("dev_bag", "chest", 1);
        _tmp.slots[0] = item_create(_a.def_id);
        _why = equip_from(_tmp, 0);
    }
    if (_why == "" || _why == "compacted") con_ok("backpack " + string(inv_backpack().capacity) + " slots" + ((_why == "compacted") ? " (compacted)" : ""));
    else con_error(equip_reason_text(_why));
    ui_inv__report(_why);
}

function inv_dev__cmd_stash(_a) {
    if (actor_player_hero() == undefined) { con_error("no hero (start a game first)"); return; }
    var _c = inv_stash(_a.place);
    ui_inv_open(_c);
    con_ok(_c.cid + ": " + string(inv_used(_c)) + " / " + string(_c.capacity) + " (close the console to use it)");
}

function inv_dev__cmd_wear(_a) {
    var _id = item_resolve_id(_a.what);
    var _slot = equip_slot_index(_a.what);
    var _s = (_slot >= 0) ? equip_get(_slot) : undefined;
    if (_s == undefined) {
        var _i = inv_find_def(inv_backpack(), _id);
        if (_i >= 0) _s = inv_get(inv_backpack(), _i);
    }
    for (var _e = 0; _e < EQUIP_N && _s == undefined; _e++) {
        var _q = equip_get(_e);
        if (_q != undefined && _q.def_id == _id) _s = _q;
    }
    if (_s == undefined) { con_error("nothing matches '" + _a.what + "'"); return; }
    var _def = item_def(_s.def_id);
    if (_def == undefined || _def.dur_max <= 0) { con_error(_s.def_id + " cannot wear out"); return; }
    item_dur_set(_s, round(_def.dur_max * clamp(_a.percent, 0, 100) / 100));
    inv__changed(inv_backpack(), []);
    equip_recompute();
    con_ok(item_name(_s) + ": durability " + string(_s.dur) + " / " + string(_def.dur_max));
}

function inv_dev__cmd_check(_a) {
    var _e = inv_check();
    if (array_length(_e) == 0) { con_ok("invcheck OK"); return; }
    for (var _i = 0; _i < array_length(_e); _i++) con_error(_e[_i]);
}

function inv_dev__cmd_list(_a) {
    var _bag = inv_backpack();
    con_print("backpack " + string(inv_used(_bag)) + " / " + string(_bag.capacity) + ", ground " + string(inv_ground_count()));
    for (var _i = 0; _i < _bag.capacity; _i++) {
        var _s = _bag.slots[_i];
        if (_s != undefined) con_print("  " + string(_i + 1) + ": " + _s.def_id + " x" + string(_s.count));
    }
    for (var _e = 0; _e < EQUIP_N; _e++) {
        var _q = equip_get(_e);
        if (_q != undefined) con_print("  " + equip_slot_id(_e) + ": " + _q.def_id);
    }
}
