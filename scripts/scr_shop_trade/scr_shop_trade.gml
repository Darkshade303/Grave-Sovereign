/// scr_shop_trade (IDE folder Economy) — Step 35 transactions (buy, sell, buyback, sell junk, repair) and the trade
/// log that Step 50 will read (save module `trade_log`). Operations return result codes ("" = done); player text is
/// `shop.reason.<code>`. Docs: docs/systems/shops.md, docs/schemas/trade_log.md.

// =====================================================================================
// Buying (hero <- shop)
// =====================================================================================

/// @function shop_space_for(container, stack)
/// @returns {Real} Units of this item the container can still take
function shop_space_for(_c, _s) {
    var _max = max(1, item_stack_max(_s));
    var _n = 0;
    for (var _i = 0; _i < _c.capacity; _i++) {
        var _t = _c.slots[_i];
        if (_t == undefined) _n += _max;
        else if (item_can_merge(_t, _s)) _n += max(0, _max - _t.count);
    }
    return _n;
}

/// @function shop_buy_max(shop_id, line)
/// @returns {Struct} {most, reason} (reason says why most is 0)
function shop_buy_max(_id, _line) {
    if (shop_refuses(_id)) return { most: 0, reason: "rep" };
    if (_line == undefined || _line.n <= 0) return { most: 0, reason: "stock" };
    var _price = shop_price(_line.s, shop_def(_id), shop_rep(_id));
    var _afford = (_price <= 0) ? _line.n : (econ_gold() div _price);
    if (_afford < 1) return { most: 0, reason: "crowns" };
    var _space = shop_space_for(inv_backpack(), _line.s);
    if (_space < 1) return { most: 0, reason: "space" };
    return { most: min(_line.n, _afford, _space), reason: "" };
}

/// @function shop_buy(shop_id, line, n)
/// @returns {String} "" | rep | stock | crowns | space
function shop_buy(_id, _line, _n) {
    var _q = shop_buy_max(_id, _line);
    if (_q.most < 1) return _q.reason;
    if (_n > _line.n) return "stock";
    var _d = shop_def(_id);
    var _price = shop_price(_line.s, _d, shop_rep(_id));
    if (!econ_can_afford(_price * _n)) return "crowns";
    if (_n > _q.most || _n < 1) return "space";
    var _st = shop_state(_id);
    econ_spend(_price * _n, "shop_buy");
    var _max = max(1, item_stack_max(_line.s));
    var _left = _n;
    while (_left > 0) {
        var _out = item_clone(_line.s);
        _out.count = min(_left, _max);
        if (_out.uid > 0) _out.uid = util_idgen_next(global.idgen);      // every bought piece is its own item
        _left -= _out.count;
        inv_add(inv_backpack(), _out);
    }
    _line.n -= _n;
    _st.budget = min(shop_budget_max(_d), _st.budget + _price * _n);
    shop_log_add(_id, _line.s.def_id, _n, _price, "buy");
    return "";
}

// =====================================================================================
// Selling (hero -> shop)
// =====================================================================================

/// @function shop_sell_reason(shop_id, stack)
/// @returns {String} "" or why this stack can never be sold here: rep | gone | locked | worthless | refused
function shop_sell_reason(_id, _s) {
    if (shop_refuses(_id)) return "rep";
    if (_s == undefined) return "gone";
    if (inv_is_locked(_s)) return "locked";
    var _def = item_def(_s.def_id);
    if (_def == undefined || _def.value <= 0 || _def.type == "quest" || _def.type == "key") return "worthless";
    if (shop_accept_mult(_def, shop_def(_id)) <= 0) return "refused";
    return "";
}

/// @function shop_sell_max(shop_id, slot)
/// @description The quantity selector's limit: never more units than the shopkeeper's crowns can (partly) cover.
/// @returns {Struct} {most, reason}
function shop_sell_max(_id, _slot) {
    var _s = inv_get(inv_backpack(), _slot);
    var _why = shop_sell_reason(_id, _s);
    if (_why != "") return { most: 0, reason: _why };
    var _budget = shop_state(_id).budget;
    if (_budget <= 0) return { most: 0, reason: "budget" };
    var _unit = max(1, shop_payout(_s, shop_def(_id), 1, shop_rep(_id)));
    return { most: min(_s.count, ceil(_budget / _unit)), reason: "" };
}

/// @function shop_sell_quote(shop_id, slot, n)
/// @returns {Struct} {pay, full, short}: short = the shop cannot cover the full amount and pays what it has
function shop_sell_quote(_id, _slot, _n) {
    var _s = inv_get(inv_backpack(), _slot);
    if (shop_sell_reason(_id, _s) != "") return { pay: 0, full: 0, short: false };
    var _full = shop_payout(_s, shop_def(_id), min(_n, _s.count), shop_rep(_id));
    var _budget = shop_state(_id).budget;
    return { pay: min(_full, _budget), full: _full, short: _full > _budget };
}

/// @function shop_sell(shop_id, slot, n)
/// @returns {String} "" | rep | gone | locked | worthless | refused | budget
function shop_sell(_id, _slot, _n) {
    var _q = shop_sell_max(_id, _slot);
    if (_q.most < 1) return _q.reason;
    var _take = clamp(_n, 1, _q.most);
    var _quote = shop_sell_quote(_id, _slot, _take);
    var _st = shop_state(_id);
    var _out = inv_take_slot(inv_backpack(), _slot, _take);
    if (_out == undefined) return "gone";
    econ_add(_quote.pay, "shop_sell");
    _st.budget -= _quote.pay;
    array_push(_st.buyback, { s: _out, price: _quote.pay });
    while (array_length(_st.buyback) > data_bal("economy.buyback_slots", 12)) array_delete(_st.buyback, 0, 1);
    shop_log_add(_id, _out.def_id, _take, _quote.pay / _take, "sell");
    return "";
}

/// @function shop_buyback(shop_id, index)
/// @description Buys a sold stack back for exactly the crowns received for it.
/// @returns {String} "" | rep | gone | crowns | space
function shop_buyback(_id, _i) {
    if (shop_refuses(_id)) return "rep";
    var _st = shop_state(_id);
    if (_st == undefined || _i < 0 || _i >= array_length(_st.buyback)) return "gone";
    var _e = _st.buyback[_i];
    if (!econ_can_afford(_e.price)) return "crowns";
    if (shop_space_for(inv_backpack(), _e.s) < _e.s.count) return "space";
    econ_spend(_e.price, "shop_buyback");
    var _count = _e.s.count;
    inv_add(inv_backpack(), item_clone(_e.s));
    array_delete(_st.buyback, _i, 1);
    _st.budget = min(shop_budget_max(shop_def(_id)), _st.budget + _e.price);
    shop_log_add(_id, _e.s.def_id, _count, _e.price / max(1, _count), "buyback");
    return "";
}

// ---- sell all junk ----------------------------------------------------------------------------------------------

/// @function shop_is_junk(stack)
/// @description Items tagged `junk`, plus Common weapons and armour; never locked or favourite, never consumables,
///              tools, quest items, keys, tomes or bags. Equipped items are not in the backpack.
/// @returns {Bool}
function shop_is_junk(_s) {
    var _def = (_s == undefined) ? undefined : item_def(_s.def_id);
    if (_def == undefined || inv_is_locked(_s) || inv_is_fav(_s)) return false;
    switch (_def.type) {
        case "consumable": case "tool": case "quest": case "key": case "tome": case "bag": return false;
    }
    if (array_contains(data_get(_def, "tags", []), "junk")) return true;
    return (_def.type == "weapon" || _def.type == "armor") && _s.rarity == "common";
}

/// @function shop_junk_plan(shop_id)
/// @description What "Sell all junk" would do with the shop's present crowns (whole units only: nothing is given away).
/// @returns {Struct} {rows: [{slot, n, pay}], total, units, left_out}
function shop_junk_plan(_id) {
    var _plan = { rows: [], total: 0, units: 0, left_out: 0 };
    var _st = shop_state(_id);
    if (_st == undefined) return _plan;
    var _d = shop_def(_id);
    var _rep = shop_rep(_id);
    var _budget = _st.budget;
    var _c = inv_backpack();
    for (var _i = 0; _i < _c.capacity; _i++) {
        var _s = _c.slots[_i];
        if (!shop_is_junk(_s) || shop_sell_reason(_id, _s) != "") continue;
        var _unit = max(1, shop_payout(_s, _d, 1, _rep));
        var _n = min(_s.count, _budget div _unit);
        var _pay = _unit * _n;
        _plan.left_out += _s.count - _n;
        if (_n <= 0) continue;
        array_push(_plan.rows, { slot: _i, n: _n, pay: _pay });
        _plan.total += _pay;
        _plan.units += _n;
        _budget -= _pay;
    }
    return _plan;
}

/// @function shop_junk_sell(shop_id)
/// @returns {Real} Crowns gained
function shop_junk_sell(_id) {
    var _plan = shop_junk_plan(_id);
    var _before = econ_gold();
    for (var _i = 0; _i < array_length(_plan.rows); _i++) shop_sell(_id, _plan.rows[_i].slot, _plan.rows[_i].n);
    return econ_gold() - _before;
}

// =====================================================================================
// Services
// =====================================================================================

/// @function shop_has_service(shop_id, service)
/// @returns {Bool} "repair" and "storage" work; "identify" and "black_market" are hooks (Step 58)
function shop_has_service(_id, _service) {
    var _d = shop_def(_id);
    return _d != undefined && array_contains(data_get(_d, "services", []), _service);
}

/// @function shop_repair(shop_id, stack)
/// @param {Struct} _s A worn or carried ItemStack
/// @returns {String} "" | rep | service | not_damaged | crowns
function shop_repair(_id, _s) {
    if (shop_refuses(_id)) return "rep";
    if (!shop_has_service(_id, "repair")) return "service";
    var _cost = shop_repair_cost(_s, shop_def(_id), shop_rep(_id));
    if (_cost <= 0) return "not_damaged";
    if (!econ_spend(_cost, "shop_repair")) return "crowns";
    item_dur_set(_s, item_def(_s.def_id).dur_max);
    inv_touch(inv_backpack());
    equip_recompute();
    return "";
}

/// @function shop_stash(shop_id)
/// @returns {Struct|Undefined} The town stash (fee 0), or undefined without the service
function shop_stash(_id) {
    return shop_has_service(_id, "storage") ? inv_stash(shop_town(shop_def(_id))) : undefined;
}

// =====================================================================================
// Trade log (supply / demand data for Step 50; nothing reads it yet)
// =====================================================================================

/// @function shop_log_init()
function shop_log_init() {
    global.__tradelog = { seq: 0, rings: {}, agg: {} };     // rings[shop] = records; agg[town][def] = day buckets
    save_register("trade_log", 1, shop_log__save, shop_log__load, undefined, 161, ["shops"]);
}

/// @function shop_log_add(shop_id, def_id, qty, unit_price, side)
/// @param {String} _side "buy" (the hero bought) | "sell" (the hero sold) | "buyback" (ring only, not aggregated)
function shop_log_add(_id, _def_id, _qty, _unit, _side) {
    var _L = global.__tradelog;
    var _d = shop_def(_id);
    _L.seq += 1;
    var _rec = { seq: _L.seq, day: shop__day(), shop: _id, town: shop_town(_d), region: shop_region(_d), def: _def_id,
                 qty: _qty, unit_price: _unit, side: _side };
    var _ring = _L.rings[$ _id];
    if (_ring == undefined) { _ring = []; _L.rings[$ _id] = _ring; }
    array_push(_ring, _rec);
    while (array_length(_ring) > data_bal("economy.log_ring", 500)) array_delete(_ring, 0, 1);
    if (_side != "buyback") {
        var _town = _L.agg[$ _rec.town];
        if (_town == undefined) { _town = {}; _L.agg[$ _rec.town] = _town; }
        var _days = _town[$ _def_id];
        if (_days == undefined) { _days = []; _town[$ _def_id] = _days; }
        while (array_length(_days) > 0 && _days[0].d <= _rec.day - data_bal("economy.log_days", 60)) array_delete(_days, 0, 1);
        var _n = array_length(_days);
        var _b = (_n > 0 && _days[_n - 1].d == _rec.day) ? _days[_n - 1] : undefined;
        if (_b == undefined) { _b = { d: _rec.day, bq: 0, bv: 0, sq: 0, sv: 0 }; array_push(_days, _b); }
        if (_side == "buy") { _b.bq += _qty; _b.bv += _qty * _unit; }
        else { _b.sq += _qty; _b.sv += _qty * _unit; }
    }
    evt_emit("shop_transaction", _rec);
}

/// @function shop_log_totals(town, def_id)
/// @returns {Struct} Last 60 days: {bought, sold, mean_price} (units from the hero's side)
function shop_log_totals(_town, _def_id) {
    var _out = { bought: 0, sold: 0, mean_price: 0 };
    var _t = global.__tradelog.agg[$ _town];
    var _days = (_t == undefined) ? undefined : _t[$ _def_id];
    if (_days == undefined) return _out;
    var _from = shop__day() - data_bal("economy.log_days", 60);
    var _value = 0;
    for (var _i = 0; _i < array_length(_days); _i++) {
        var _b = _days[_i];
        if (_b.d <= _from) continue;
        _out.bought += _b.bq;
        _out.sold += _b.sq;
        _value += _b.bv + _b.sv;
    }
    if (_out.bought + _out.sold > 0) _out.mean_price = _value / (_out.bought + _out.sold);
    return _out;
}

/// @function shop_log_recent(n)
/// @returns {Array<Struct>} The last n records over all shops, oldest first
function shop_log_recent(_n) {
    var _all = [];
    var _ids = variable_struct_get_names(global.__tradelog.rings);
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _ring = global.__tradelog.rings[$ _ids[_i]];
        for (var _k = max(0, array_length(_ring) - _n); _k < array_length(_ring); _k++) array_push(_all, _ring[_k]);
    }
    array_sort(_all, function(_a, _b) { return _a.seq - _b.seq; });
    if (array_length(_all) > _n) array_delete(_all, 0, array_length(_all) - _n);
    return _all;
}

function shop_log__save() {
    var _L = global.__tradelog;
    return { seq: _L.seq, rings: util_deep_copy(_L.rings), agg: util_deep_copy(_L.agg) };
}

function shop_log__load(_d, _bufs) {
    var _L = global.__tradelog;
    _L.seq = 0;
    _L.rings = {};
    _L.agg = {};
    if (!is_struct(_d)) return;
    _L.seq = _d[$ "seq"] ?? 0;
    if (is_struct(_d[$ "rings"])) _L.rings = util_deep_copy(_d.rings);
    if (is_struct(_d[$ "agg"])) _L.agg = util_deep_copy(_d.agg);
}
