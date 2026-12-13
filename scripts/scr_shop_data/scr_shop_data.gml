/// scr_shop_data (IDE folder Economy) — Step 35 shop definitions (data/shops.json), the price formula, stock rolls,
/// restock, shopkeeper budgets and the save module `shops`. Transactions: scr_shop_trade. Docs: docs/systems/shops.md,
/// docs/schemas/shops.md.

#macro SHOP_OWNER "shop"
#macro SHOP_EPS   0.000001        // so 20 x 1.15 rounds up to 23, not 24

/// @function shop_init()
/// @description Boot, after item_init, loot_tables_init, inv_init, actor_interact_init, econ_init, save_init.
function shop_init() {
    data_register_type("shops", "data/shops.json", shop__validate);
    // test_day / test_seed: selftests replace the clock day and the world seed (-1 = real)
    global.__shop = { st: {}, keepers: [], rep: {}, test_day: -1, test_seed: -1 };
    save_register("shops", 1, shop__save, shop__load, undefined, 160, ["inv"]);
    shop_log_init();
    actor_interact_handler_register("shop_trade", shop__do_trade);
    evt_on("actor_spawned", SHOP_OWNER, shop__on_spawned);
}

/// @function shop_shutdown()
function shop_shutdown() {
    if (!variable_global_exists("__shop") || global.__shop == undefined) return;
    evt_off_owner(SHOP_OWNER);
    global.__shop = undefined;
}

function shop__validate(_row, _errs) {
    data_check(_row, "name", "string", true, _errs);
    data_check(_row, "type", "string", true, _errs);
    data_check(_row, "town_tier", "number", true, _errs);
    data_check(_row, "stock", "array", true, _errs);
    data_check(_row, "buys", "struct", false, _errs);
    data_check(_row, "services", "array", false, _errs);
    data_check(_row, "rares", "struct", false, _errs);
    data_check(_row, "gold_budget", "struct", false, _errs);
}

/// @function shop_def(shop_id)
/// @returns {Struct|Undefined} The shops.json row (read only)
function shop_def(_id) {
    return data_row("shops", _id);
}

/// @function shop_name(shop_id)
/// @returns {String}
function shop_name(_id) {
    var _d = shop_def(_id);
    return (_d == undefined) ? "[" + string(_id) + "]" : T(_d.name);
}

/// @function shop_town(def)
/// @returns {String} Town id used by the trade log and the stash
function shop_town(_d) { return data_get(_d, "town", "test_town"); }

/// @function shop_region(def)
/// @returns {String} World region id
function shop_region(_d) { return data_get(_d, "region", "greymoor_marches"); }

function shop__day() {
    var _t = global.__shop.test_day;
    return (_t >= 0) ? _t : clock_day_index();
}

function shop__seed() {
    var _t = global.__shop.test_seed;
    return (_t >= 0) ? _t : save_session().world_seed;
}

/// @function shop_rep(shop_id)
/// @returns {Real} Reputation with this shop, -100..100: a set value (tests, dev) wins, else the hero's reputation in the shop's
///                  town (Step 49 memories + the deeds of the law, Step 52); 0 for a town that does not exist. A guild shop
///                  (type "guild", Step 56) adds the guild discount as reputation points (guild_shop_rep): the price formula
///                  is never forked.
function shop_rep(_id) {
    var _o = global.__shop.rep[$ _id];
    if (_o != undefined) return _o;
    var _d = shop_def(_id);
    var _r = 0;
    if (_d != undefined && variable_global_exists("__crime") && global.__crime != undefined && town_get(shop_town(_d)) != undefined) _r = rep_town_total(shop_town(_d));
    if (_d != undefined && _d.type == "guild" && guild_ready()) _r = guild_shop_rep(_r);
    return _r;
}

/// @function shop_refuses(shop_id)
/// @returns {Bool} True when the reputation is too low to trade at all
function shop_refuses(_id) {
    return shop_rep(_id) < data_bal("economy.reputation.refuse_below", -60);
}

// =====================================================================================
// Price formula (design section 8)
// =====================================================================================

/// @function shop_rep_mult(rep)
/// @returns {Real} clamp(1 - 0.002 x rep, 0.8, 1.2)
function shop_rep_mult(_rep) {
    return clamp(1 - data_bal("economy.reputation.per_point", 0.002) * _rep,
        data_bal("economy.reputation.min", 0.8), data_bal("economy.reputation.max", 1.2));
}

/// @function shop_prosperity_mult(town_tier)
/// @returns {Real}
function shop_prosperity_mult(_tier) {
    static _def = [1.15, 1.05, 1.0, 0.95, 0.90];
    var _list = data_bal("economy.prosperity", _def);
    var _n = array_length(_list);
    return (_n == 0) ? 1 : _list[clamp(floor(_tier) - 1, 0, _n - 1)];
}

/// @function shop_price_factors(stack, def, [rep], [haggle])
/// @param {Struct} _s ItemStack
/// @param {Struct} _d Shop row
/// @param {Real} _rep Reputation
/// @param {Real} _haggle Multiplier (-1 = econ_haggle_mult)
/// @returns {Struct} {base, rarity, condition, region, prosperity, reputation, haggle, price}
function shop_price_factors(_s, _d, _rep = 0, _haggle = -1) {
    var _def = item_def(_s.def_id);
    var _f = { base: 0, rarity: 1, condition: 1, region: 1, prosperity: 1, reputation: 1, haggle: 1, price: 0 };
    if (_def == undefined) return _f;
    _f.base = _def.value * power(_s.ilvl / max(1, _def.ilvl), data_bal("economy.ilvl_exponent", 1.1));
    _f.rarity = item_rarity(_s.rarity).value_mult;
    _f.condition = item_quality_mult(_s.quality, "value");
    if (_def.dur_max > 0) _f.condition *= 0.25 + 0.75 * clamp(_s.dur / _def.dur_max, 0, 1);
    // Step 50: region index x the town's supply-and-demand multiplier for the good this item counts as (1 when none)
    _f.region = data_bal("economy.region_index." + shop_region(_d), 1) * econ_sdm(shop_town(_d), _s.def_id);
    _f.prosperity = shop_prosperity_mult(town_shop_tier(_d));
    _f.reputation = shop_rep_mult(_rep);
    _f.haggle = (_haggle < 0) ? econ_haggle_mult() : _haggle;
    _f.price = _f.base * _f.rarity * _f.condition * _f.region * _f.prosperity * _f.reputation * _f.haggle * npc_fear_price_mult(shop_town(_d));
    return _f;
}

/// @function shop_price(stack, def, [rep], [haggle])
/// @returns {Real} Crowns the hero pays the shop for ONE unit
function shop_price(_s, _d, _rep = 0, _haggle = -1) {
    var _p = shop_price_factors(_s, _d, _rep, _haggle).price;
    return (_p <= 0) ? 0 : max(data_bal("economy.min_price", 2), ceil(_p - SHOP_EPS));
}

/// @function shop_accept_mult(item_def, shop_def)
/// @returns {Real} buys.ratio for the shop's trade, buys.others_ratio for everything else (0 = refused)
function shop_accept_mult(_item, _d) {
    var _b = data_get(_d, "buys", {});
    var _types = data_get(_b, "types", []);
    var _tags = data_get(_b, "tags", []);
    var _hit = (array_length(_types) == 0 && array_length(_tags) == 0) || array_contains(_types, _item.type);
    var _own = data_get(_item, "tags", []);
    for (var _i = 0; _i < array_length(_own) && !_hit; _i++) _hit = array_contains(_tags, _own[_i]);
    return _hit ? data_get(_b, "ratio", 1) : data_get(_b, "others_ratio", 0.5);
}

/// @function shop_payout(stack, def, n, [rep], [haggle])
/// @description Crowns the shop pays for n units, before its budget. Per unit: floor(base x rarity x condition x
///              sell_ratio x region x accept), never above max_buy_share (60%) of what it would charge, and at least
///              1 crown for anything it accepts (economy.min_price 2 keeps that 1 below the 60%).
/// @returns {Real} 0 only for worthless or refused items
function shop_payout(_s, _d, _n, _rep = 0, _haggle = -1) {
    var _def = item_def(_s.def_id);
    if (_def == undefined || _def.value <= 0 || _n <= 0) return 0;
    var _accept = shop_accept_mult(_def, _d);
    if (_accept <= 0) return 0;
    var _f = shop_price_factors(_s, _d, _rep, _haggle);
    var _raw = _f.base * _f.rarity * _f.condition * data_bal("economy.sell_ratio", 0.30) * _f.region * _accept;
    var _cap = data_bal("economy.max_buy_share", 0.6) * shop_price(_s, _d, _rep, _haggle);
    return max(1, floor(min(_raw, _cap) + SHOP_EPS)) * _n;
}

/// @function shop_repair_cost(stack, def, [rep])
/// @returns {Real} ceil(base x rarity x condition lost x repair_ratio x reputation); 0 when nothing to repair
function shop_repair_cost(_s, _d, _rep = 0) {
    var _def = item_def(_s.def_id);
    if (_def == undefined || _def.dur_max <= 0 || _s.dur >= _def.dur_max) return 0;
    var _f = shop_price_factors(_s, _d, _rep, 1);
    var _loss = 1 - clamp(_s.dur / _def.dur_max, 0, 1);
    return max(1, ceil(_f.base * _f.rarity * _loss * data_bal("economy.repair_ratio", 0.30) * _f.reputation * econ_sink_rate() - SHOP_EPS));
}

// =====================================================================================
// Stock
// =====================================================================================

/// @function shop_rarity_cap(town_tier)
/// @returns {Real} Highest rarity order a shop stocks: uncommon (tiers 1-2), rare (3), epic (4-5). Never legendary.
function shop_rarity_cap(_tier) {
    return (_tier <= 2) ? 1 : ((_tier == 3) ? 2 : 3);
}

/// A private stream: opening a shop never disturbs the shared `loot` stream.
function shop__stream(_id, _index) {
    return rng_stream_create("loot", rng_hash(shop__seed(), rng_string_hash(_id), _index));
}

/// One fresh shop item (full durability, rarity no higher than the cap).
function shop__make(_item, _ilvl, _rarity, _stream) {
    var _def = item_def(_item);
    if (_def == undefined) { log_once("shop_item_" + string(_item), LogLevel.WARN, "shop", "unknown item '" + string(_item) + "'"); return undefined; }
    var _s = item_create(_item, 1, { ilvl: (_ilvl < 0) ? _def.ilvl : _ilvl, rarity: _rarity, quality: "normal", stream: _stream });
    if (_s != undefined && _def.dur_max > 0) item_dur_set(_s, _def.dur_max);
    return _s;
}

function shop__line(_out, _key, _s, _n) {
    if (_s != undefined && _n > 0) array_push(_out, { key: _key, s: _s, n: _n, target: _n });
}

/// @function shop_roll_stock(shop_id, index)
/// @description The regular stock of one restock: every `always` entry plus `picks` weighted draws from the rest.
///              Depends only on the world seed, the shop id and the index.
/// @returns {Array<Struct>} [{key, s (ItemStack, count 1), n, target}]
function shop_roll_stock(_id, _index) {
    var _d = shop_def(_id);
    var _out = [];
    if (_d == undefined) return _out;
    var _stream = shop__stream(_id, _index);
    var _cap = shop_rarity_cap(town_shop_tier(_d));
    var _chosen = [], _pool = [], _w = [];
    for (var _i = 0; _i < array_length(_d.stock); _i++) {
        if (data_get(_d.stock[_i], "always", false)) array_push(_chosen, _i);
        else {
            array_push(_pool, _i);
            array_push(_w, data_get(_d.stock[_i], "weight", 1));
        }
    }
    repeat (min(data_get(_d, "picks", 0), array_length(_pool))) {
        var _p = rng_pick_weighted(_stream, _w);
        if (_p < 0) break;
        array_push(_chosen, _pool[_p]);
        array_delete(_pool, _p, 1);
        array_delete(_w, _p, 1);
    }
    array_sort(_chosen, true);
    for (var _c = 0; _c < array_length(_chosen); _c++) {
        var _ix = _chosen[_c];
        var _e = _d.stock[_ix];
        var _n = rng_int(_stream, data_get(_e, "min", 1), data_get(_e, "max", 1));
        var _item = _e[$ "item"];
        if (is_string(_item)) {
            var _def = item_def(_item);
            if (_def == undefined) continue;
            var _rar = loot_rarity_ids()[min(_cap, loot_rarity_order(_def.rarity))];
            shop__line(_out, "i" + string(_ix), shop__make(_item, -1, _rar, _stream), _n);
            continue;
        }
        var _k = 0;
        repeat (_n) {
            var _res = loot_roll(data_get(_e, "table", ""), loot_ctx({ stream: _stream, no_pity: true, level: data_get(_d, "level", 5) }));
            for (var _r = 0; _r < array_length(_res.stacks); _r++) {
                var _s = _res.stacks[_r];
                var _sd = item_def(_s.def_id);
                if (_sd == undefined || data_get(_sd, "unique", false)) continue;
                var _count = _s.count;
                if (loot_rarity_order(_s.rarity) > _cap) _s = shop__make(_s.def_id, _s.ilvl, loot_rarity_ids()[_cap], _stream);
                if (_s == undefined) continue;
                _s.count = 1;
                if (_sd.dur_max > 0) item_dur_set(_s, _sd.dur_max);
                shop__line(_out, "t" + string(_ix) + ":" + string(_k), _s, _count);
                _k += 1;
            }
        }
    }
    return _out;
}

/// @function shop_roll_rares(shop_id, index)
/// @description rares.slots gear pieces from the rares.pool loot table, at the best rarity the town tier allows.
/// @returns {Array<Struct>}
function shop_roll_rares(_id, _index) {
    var _d = shop_def(_id);
    var _out = [];
    var _r = (_d == undefined) ? undefined : _d[$ "rares"];
    if (!is_struct(_r)) return _out;
    var _stream = shop__stream(_id + ":rare", _index);
    var _rar = loot_rarity_ids()[shop_rarity_cap(town_shop_tier(_d))];
    var _slots = clamp(data_get(_r, "slots", 0), 0, 2);
    for (var _k = 0; _k < _slots; _k++) {
        repeat (8) {
            var _res = loot_roll(data_get(_r, "pool", ""), loot_ctx({ stream: _stream, no_pity: true, level: data_get(_d, "level", 5) }));
            var _found = undefined;
            for (var _i = 0; _i < array_length(_res.stacks) && _found == undefined; _i++) {
                var _sd = item_def(_res.stacks[_i].def_id);
                if (_sd != undefined && item_is_gear(_sd) && !data_get(_sd, "unique", false)) _found = _res.stacks[_i];
            }
            if (_found == undefined) continue;
            shop__line(_out, "r" + string(_k), shop__make(_found.def_id, _found.ilvl, _rar, _stream), 1);
            break;
        }
    }
    return _out;
}

/// @function shop_budget_base(def)
/// @returns {Real} The base crowns (regeneration is a share of this)
function shop_budget_base(_d) {
    return data_get(data_get(_d, "gold_budget", {}), "base", data_bal("economy.budget.base", 400));
}

/// @function shop_budget_max(def)
/// @returns {Real} base + per_tier x town_tier
function shop_budget_max(_d) {
    var _per = data_get(data_get(_d, "gold_budget", {}), "per_tier", data_bal("economy.budget.per_tier", 200));
    return floor(shop_budget_base(_d) + _per * town_shop_tier(_d));
}

/// @function shop_state(shop_id)
/// @description The live record of a shop, created full on first use; the budget catches up with the days passed.
/// @returns {Struct|Undefined} {restock_day, restock_n, rare_day, rare_n, budget, budget_day, lines, rares, buyback}
function shop_state(_id) {
    var _d = shop_def(_id);
    if (_d == undefined) return undefined;
    var _day = shop__day();
    var _st = global.__shop.st[$ _id];
    if (_st == undefined) {
        _st = { restock_day: _day, restock_n: 0, rare_day: _day, rare_n: 0, budget: shop_budget_max(_d), budget_day: _day,
                lines: shop_roll_stock(_id, 0), rares: shop_roll_rares(_id, 0), buyback: [] };
        global.__shop.st[$ _id] = _st;
    }
    if (_day != _st.budget_day) {
        var _days = max(0, _day - _st.budget_day);
        var _regen = econ_shop_regen(_d);                       // Step 50: trade income, at most 10 % of the maximum per day
        _st.budget = min(shop_budget_max(_d), _st.budget + _days * _regen);
        _st.budget_day = _day;
    }
    return _st;
}

/// @function shop_restock(shop_id)
/// @description One refresh now: each entry moves restock_fraction of the way to its new target, the buyback list is
///              cleared. Emits shop_restocked.
function shop_restock(_id) {
    var _st = shop_state(_id);
    if (_st == undefined) return;
    var _d = shop_def(_id);
    var _frac = data_get(_d, "restock_fraction", 0.5);
    _st.restock_n += 1;
    _st.restock_day = shop__day();
    var _new = shop_roll_stock(_id, _st.restock_n);
    for (var _i = 0; _i < array_length(_new); _i++) {
        var _line = _new[_i];
        var _have = 0;
        for (var _k = 0; _k < array_length(_st.lines); _k++) {
            var _old = _st.lines[_k];
            if (_old.key == _line.key && _old.s.def_id == _line.s.def_id && _old.s.rarity == _line.s.rarity) { _have = _old.n; break; }
        }
        // Step 50 B: what is added comes out of the town stockpile (econ_shop_restock_take; items of no good as before)
        _line.n = _have + econ_shop_restock_take(_d, _st, _line.s.def_id, ceil(max(0, _line.target - _have) * _frac - SHOP_EPS));
    }
    _st.lines = _new;
    _st.buyback = [];
    evt_emit("shop_restocked", { shop: _id, index: _st.restock_n });
}

/// @function shop_open(shop_id)
/// @description Lazy restock: at most one refresh however long the shop was away; rares reroll every reroll_days.
///              Emits shop_opened.
/// @returns {Struct|Undefined} The shop state
function shop_open(_id) {
    var _t0 = get_timer();
    var _st = shop_state(_id);
    if (_st == undefined) return undefined;
    var _d = shop_def(_id);
    var _day = shop__day();
    if (_day - _st.restock_day >= data_get(_d, "restock_days", 3)) shop_restock(_id);
    var _r = _d[$ "rares"];
    if (is_struct(_r) && _day - _st.rare_day >= data_get(_r, "reroll_days", 7)) {
        _st.rare_n += 1;
        _st.rare_day = _day;
        _st.rares = shop_roll_rares(_id, _st.rare_n);
    }
    evt_emit("shop_opened", { shop: _id });
    log_info("shop", "open " + _id + " " + string_format((get_timer() - _t0) / 1000, 1, 2) + " ms");
    return _st;
}

/// @function shop_lines(shop_id)
/// @returns {Array<Struct>} Lines with stock left (rares first); the structs are the live ones
function shop_lines(_id) {
    var _out = [];
    var _st = shop_state(_id);
    if (_st == undefined) return _out;
    for (var _i = 0; _i < array_length(_st.rares); _i++) if (_st.rares[_i].n > 0) array_push(_out, _st.rares[_i]);
    for (var _k = 0; _k < array_length(_st.lines); _k++) if (_st.lines[_k].n > 0) array_push(_out, _st.lines[_k]);
    return _out;
}

// =====================================================================================
// Test shopkeeper (actor defs with a `shop` field get a Trade prompt)
// =====================================================================================

function shop__on_spawned(_p) {
    var _def = actor_def(_p.def_id);
    if (_def == undefined || (_def[$ "shop"] ?? "") == "") return;
    var _a = actor_get(_p.aid);
    if (_a == undefined) return;
    var _list = global.__shop.keepers;
    for (var _i = array_length(_list) - 1; _i >= 0; _i--) {
        if (_list[_i].aid != _a.aid) continue;
        actor_interact_unregister(_list[_i].iid);
        array_delete(_list, _i, 1);
    }
    var _v = actor_interact_verb("trade", "shop.verb.trade", "shop_trade");
    var _iid = actor_interact_register(InteractKind.NPC, _a.map_id, _a.pos_x, _a.pos_y, [_v],
        { owner: SHOP_OWNER, data: _def.shop, follow_aid: _a.aid, range_px: 28 });
    array_push(_list, { aid: _a.aid, iid: _iid });
}

/// @function shop_update()
/// @description Per frame: drops the prompt of a shopkeeper that died or left (a handful at most, no allocation).
function shop_update() {
    var _list = global.__shop.keepers;
    for (var _i = array_length(_list) - 1; _i >= 0; _i--) {
        var _a = actor_get(_list[_i].aid);
        if (_a != undefined && _a.alive) continue;
        actor_interact_unregister(_list[_i].iid);
        array_delete(_list, _i, 1);
    }
}

function shop__do_trade(_I, _V, _a) {
    ui_shop_open(_I.data);
    return "";
}

// =====================================================================================
// Save module `shops`
// =====================================================================================

function shop__pack_lines(_lines) {
    var _out = [];
    for (var _i = 0; _i < array_length(_lines); _i++) {
        var _l = _lines[_i];
        array_push(_out, { k: _l.key, n: _l.n, t: _l.target, s: item_serialize(_l.s) });
    }
    return _out;
}

function shop__unpack_lines(_list) {
    var _out = [];
    if (!is_array(_list)) return _out;
    for (var _i = 0; _i < array_length(_list); _i++) {
        var _r = _list[_i];
        var _s = item_deserialize(_r[$ "s"]);
        if (_s != undefined) array_push(_out, { key: _r[$ "k"] ?? "", s: _s, n: _r[$ "n"] ?? 0, target: _r[$ "t"] ?? 0 });
    }
    return _out;
}

function shop__save() {
    var _out = {};
    var _ids = variable_struct_get_names(global.__shop.st);
    array_sort(_ids, true);
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _st = global.__shop.st[$ _ids[_i]];
        var _bb = [];
        for (var _k = 0; _k < array_length(_st.buyback); _k++) {
            array_push(_bb, { s: item_serialize(_st.buyback[_k].s), p: _st.buyback[_k].price });
        }
        _out[$ _ids[_i]] = { restock_day: _st.restock_day, restock_n: _st.restock_n, rare_day: _st.rare_day, rare_n: _st.rare_n,
            budget: _st.budget, budget_day: _st.budget_day, lines: shop__pack_lines(_st.lines), rares: shop__pack_lines(_st.rares),
            buyback: _bb };
    }
    return { shops: _out };
}

function shop__load(_d, _bufs) {
    global.__shop.st = {};
    if (!is_struct(_d) || !is_struct(_d[$ "shops"])) return;
    var _ids = variable_struct_get_names(_d.shops);
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _r = _d.shops[$ _ids[_i]];
        var _bb = [];
        var _src = _r[$ "buyback"] ?? [];
        for (var _k = 0; _k < array_length(_src); _k++) {
            var _s = item_deserialize(_src[_k][$ "s"]);
            if (_s != undefined) array_push(_bb, { s: _s, price: _src[_k][$ "p"] ?? 0 });
        }
        global.__shop.st[$ _ids[_i]] = {
            restock_day: _r[$ "restock_day"] ?? 0, restock_n: _r[$ "restock_n"] ?? 0,
            rare_day: _r[$ "rare_day"] ?? 0, rare_n: _r[$ "rare_n"] ?? 0,
            budget: _r[$ "budget"] ?? 0, budget_day: _r[$ "budget_day"] ?? 0,
            lines: shop__unpack_lines(_r[$ "lines"]), rares: shop__unpack_lines(_r[$ "rares"]), buyback: _bb };
    }
}
