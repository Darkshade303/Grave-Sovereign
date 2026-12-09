/// scr_shop_dev (IDE folder Debug) — Step 35 console commands and selftests. Docs: docs/systems/shops.md.

/// @function shop_dev_init()
/// @description Boot, after shop_init and con_init.
function shop_dev_init() {
    con_register("crowns", "crowns [show|add|set] [n]: the carried crowns", shop_dev__cmd_crowns,
        [{ name: "op", type: "string", optional: true, def: "show" }, { name: "n", type: "int", optional: true, def: 0 }]);
    con_register("shop", "shop <id>: open a shop (shop_test, shop_test_smith)", shop_dev__cmd_shop, [{ name: "id", type: "string" }]);
    con_register("shopbudget", "shopbudget <id> <n>: set a shopkeeper's crowns", shop_dev__cmd_budget,
        [{ name: "id", type: "string" }, { name: "n", type: "int" }]);
    con_register("restock", "restock <id>: one restock now", shop_dev__cmd_restock, [{ name: "id", type: "string" }]);
    con_register("tradelog", "tradelog [n]: the last n transactions", shop_dev__cmd_log,
        [{ name: "n", type: "int", optional: true, def: 10 }]);
    con_register("pricecheck", "pricecheck <def> [shop] [ilvl] [rarity] [quality]: every price factor", shop_dev__cmd_price,
        [{ name: "def", type: "string" }, { name: "shop", type: "string", optional: true, def: "shop_test" },
         { name: "ilvl", type: "int", optional: true, def: -1 }, { name: "rarity", type: "string", optional: true, def: "" },
         { name: "quality", type: "string", optional: true, def: "normal" }]);
}

function shop_dev__cmd_crowns(_a) {
    if (_a.op == "add") econ_set(econ_gold() + _a.n, "dev");
    else if (_a.op == "set") econ_set(_a.n, "dev");
    else if (_a.op != "show") { con_error("crowns [show|add|set] [n]"); return; }
    con_ok("carried crowns: " + string(econ_gold()));
}

/// True when the id is a shop; prints an error otherwise.
function shop_dev__known(_id) {
    if (shop_def(_id) != undefined) return true;
    con_error("no shop '" + _id + "'");
    return false;
}

function shop_dev__cmd_shop(_a) {
    if (!shop_dev__known(_a.id)) return;
    if (actor_player_hero() == undefined) { con_error("no hero"); return; }
    ui_shop_open(_a.id);
    con_ok("opened " + _a.id + " (close the console)");
}

function shop_dev__cmd_budget(_a) {
    if (!shop_dev__known(_a.id)) return;
    var _st = shop_state(_a.id);
    _st.budget = clamp(_a.n, 0, shop_budget_max(shop_def(_a.id)));
    con_ok(_a.id + " has " + string(_st.budget) + " / " + string(shop_budget_max(shop_def(_a.id))) + " crowns");
}

function shop_dev__cmd_restock(_a) {
    if (!shop_dev__known(_a.id)) return;
    shop_restock(_a.id);
    var _lines = shop_lines(_a.id);
    con_ok(_a.id + " restocked: " + string(array_length(_lines)) + " lines");
    for (var _i = 0; _i < array_length(_lines); _i++) {
        con_print("  " + _lines[_i].s.def_id + " " + _lines[_i].s.rarity + " x" + string(_lines[_i].n));
    }
}

function shop_dev__cmd_log(_a) {
    var _list = shop_log_recent(max(1, _a.n));
    if (array_length(_list) == 0) { con_print("no transactions yet"); return; }
    for (var _i = 0; _i < array_length(_list); _i++) {
        var _r = _list[_i];
        var _t = shop_log_totals(_r.town, _r.def);
        con_print("day " + string(_r.day) + " " + _r.shop + " " + _r.side + " " + _r.def + " x" + string(_r.qty) + " @ "
            + string_format(_r.unit_price, 1, 2) + "  (60 days: bought " + string(_t.bought) + ", sold " + string(_t.sold)
            + ", mean " + string_format(_t.mean_price, 1, 2) + ")");
    }
}

function shop_dev__cmd_price(_a) {
    if (!shop_dev__known(_a.shop)) return;
    var _def = item_def(_a.def);
    if (_def == undefined) { con_error("no item '" + _a.def + "'"); return; }
    var _opts = { quality: _a.quality };
    if (_a.ilvl > 0) _opts.ilvl = _a.ilvl;
    if (_a.rarity != "") _opts.rarity = _a.rarity;
    var _next = global.idgen.next_id;
    var _s = item_create(_a.def, 1, _opts);
    global.idgen.next_id = _next;
    var _d = shop_def(_a.shop);
    var _rep = shop_rep(_a.shop);
    var _f = shop_price_factors(_s, _d, _rep);
    static _keys = ["base", "rarity", "condition", "region", "prosperity", "reputation", "haggle", "price"];
    for (var _i = 0; _i < array_length(_keys); _i++) con_print("  " + _keys[_i] + " " + string_format(_f[$ _keys[_i]], 1, 3));
    con_ok(_a.def + " at " + _a.shop + ": buy " + string(shop_price(_s, _d, _rep)) + ", sells for "
        + string(shop_payout(_s, _d, 1, _rep)) + " each");
}

// =====================================================================================
// Selftests: a private inventory, purse, shop state and trade log, a fixed day and seed.
// =====================================================================================

/// @function selftest_register_shop()
function selftest_register_shop() {
    selftest_register("shop.price_table", selftest_shop_prices);
    selftest_register("shop.no_arbitrage", selftest_shop_arbitrage);
    selftest_register("shop.stock_determinism", selftest_shop_stock);
    selftest_register("shop.restock", selftest_shop_restock);
    selftest_register("shop.budget", selftest_shop_budget);
    selftest_register("shop.trade", selftest_shop_trade);
    selftest_register("shop.junk", selftest_shop_junk);
    selftest_register("shop.repair", selftest_shop_repair);
    selftest_register("shop.save_roundtrip", selftest_shop_save);
    selftest_register("shop.purse_migration", selftest_shop_migration);
}

function selftest__shop_begin() {
    var _k = { inv: selftest__inv_begin(), gold: global.__econ.gold, haggle: global.__econ.haggle, st: global.__shop.st,
               rep: global.__shop.rep, tlog: global.__tradelog };
    global.__econ.gold = 0;
    global.__econ.haggle = {};
    global.__shop.st = {};
    global.__shop.rep = {};
    global.__shop.test_day = 10;
    global.__shop.test_seed = 4242;
    global.__tradelog = { seq: 0, rings: {}, agg: {} };
    return _k;
}

function selftest__shop_end(_k) {
    global.__econ.gold = _k.gold;
    global.__econ.haggle = _k.haggle;
    global.__shop.st = _k.st;
    global.__shop.rep = _k.rep;
    global.__shop.test_day = -1;
    global.__shop.test_seed = -1;
    global.__tradelog = _k.tlog;
    selftest__inv_end(_k.inv);
}

/// The first stock line holding a def.
function selftest__shop_line(_id, _def_id) {
    var _l = shop_lines(_id);
    for (var _i = 0; _i < array_length(_l); _i++) if (_l[_i].s.def_id == _def_id) return _l[_i];
    return undefined;
}

/// A shop row with only the fields the price formula reads.
function selftest__shop_row(_tier, _ratio = 1) {
    return { town_tier: _tier, region: "greymoor_marches", buys: { ratio: _ratio, others_ratio: _ratio } };
}

/// The price table of the step: expected buy prices for an item of value 20.
function selftest__shop_prices_rows() {
    // rarity, tier, durability share, rep, haggle, expected buy price for a value of 20
    return [["common", 3, 1.0, 0, 1, 20], ["rare", 3, 1.0, 0, 1, 60], ["rare", 3, 0.5, 0, 1, 38],
            ["common", 1, 1.0, 0, 1, 23], ["common", 2, 1.0, 0, 1, 21], ["common", 4, 1.0, 0, 1, 19],
            ["common", 5, 1.0, 0, 1, 18], ["common", 3, 0.0, 0, 1, 5], ["common", 3, 1.0, 50, 1, 18],
            ["common", 3, 1.0, -50, 1, 22], ["common", 3, 1.0, 500, 1, 16], ["common", 3, 1.0, 0, 0.8, 16],
            ["common", 3, 1.0, 0, 1.2, 24]];
}

/// @function selftest_shop_prices()
/// @returns {Bool}
function selftest_shop_prices() {
    var _def = item_def("rusty_dagger");
    var _scale = 20 / _def.value;                   // the table is written for a value of 20
    var _s = new ItemStack("rusty_dagger", 1);
    _s.ilvl = _def.ilvl;
    var _rows = selftest__shop_prices_rows();
    for (var _i = 0; _i < array_length(_rows); _i++) {
        var _r = _rows[_i];
        _s.rarity = _r[0];
        _s.dur = _def.dur_max * _r[2];
        var _f = shop_price_factors(_s, selftest__shop_row(_r[1]), _r[3], _r[4]);
        assert_eq(ceil(_f.price * _scale - SHOP_EPS), _r[5], "price row " + string(_i));
    }
    _s.rarity = "common";
    _s.dur = _def.dur_max;
    _s.ilvl = _def.ilvl * 2;
    assert_true(abs(shop_price_factors(_s, selftest__shop_row(3), 0, 1).base - _def.value * power(2, 1.1)) < 0.001, "item level scales the base");
    var _k = new ItemStack("iron_ingot", 1);
    _k.ilvl = item_def("iron_ingot").ilvl;
    assert_eq(shop_price(_k, selftest__shop_row(3), 0, 1), item_def("iron_ingot").value, "no durability: condition 1");
    var _t = new ItemStack("rat_tail", 1);
    _t.ilvl = item_def("rat_tail").ilvl;
    assert_eq(shop_payout(_t, selftest__shop_row(3), 1, 0, 1), 1, "a cheap item still sells for 1");
    assert_eq(shop_payout(_t, selftest__shop_row(3), 10, 0, 1), 10, "each");
    assert_eq(shop_price(_t, selftest__shop_row(3), 0, 1), 2, "nothing costs less than 2");
    assert_eq(shop_rarity_cap(1), 1, "tier 1 stocks up to uncommon");
    assert_eq(shop_rarity_cap(3), 2, "tier 3 up to rare");
    assert_eq(shop_rarity_cap(5), 3, "tier 5 up to epic");
    return true;
}

/// Whatever the factors, the shop never pays more than 60% of what it charges.
/// @function selftest_shop_arbitrage()
/// @returns {Bool}
function selftest_shop_arbitrage() {
    static _items = ["rat_tail", "bandage", "iron_ingot", "rusty_dagger", "iron_sword"];
    static _tiers = [1, 3, 5];
    static _reps = [-60, 0, 500];
    static _haggles = [0.8, 1, 1.2];
    static _counts = [1, 7, 99];
    for (var _i = 0; _i < array_length(_items); _i++) {
        var _s = new ItemStack(_items[_i], 1);
        _s.ilvl = item_def(_items[_i]).ilvl;
        _s.dur = item_def(_items[_i]).dur_max;
        for (var _t = 0; _t < 3; _t++) for (var _r = 0; _r < 3; _r++) for (var _h = 0; _h < 3; _h++) for (var _n = 0; _n < 3; _n++) {
            var _d = selftest__shop_row(_tiers[_t], 10);           // an absurdly generous buyer
            var _pay = shop_payout(_s, _d, _counts[_n], _reps[_r], _haggles[_h]);
            var _cost = shop_price(_s, _d, _reps[_r], _haggles[_h]) * _counts[_n];
            assert_true(_pay <= _cost * 0.6 + 0.001, _items[_i] + ": pays " + string(_pay) + " of " + string(_cost));
        }
    }
    return true;
}

/// One line of text per stock entry, to compare two rolls.
function selftest__shop_sig(_lines) {
    var _out = "";
    for (var _i = 0; _i < array_length(_lines); _i++) {
        _out += _lines[_i].s.def_id + "/" + _lines[_i].s.rarity + "/" + string(_lines[_i].n) + ";";
    }
    return _out;
}

/// @function selftest_shop_stock()
/// @returns {Bool}
function selftest_shop_stock() {
    var _k = selftest__shop_begin();
    var _before = rng_state_get(rng_get("loot"));
    var _a = selftest__shop_sig(shop_roll_stock("shop_test", 0)) + selftest__shop_sig(shop_roll_rares("shop_test", 0));
    var _b = selftest__shop_sig(shop_roll_stock("shop_test", 0)) + selftest__shop_sig(shop_roll_rares("shop_test", 0));
    assert_eq(_a, _b, "same seed, shop and index: same stock");
    assert_eq(json_stringify(rng_state_get(rng_get("loot"))), json_stringify(_before), "the shared loot stream is untouched");
    shop_open("shop_test");
    var _first = selftest__shop_sig(shop_lines("shop_test"));
    shop_open("shop_test");
    assert_eq(selftest__shop_sig(shop_lines("shop_test")), _first, "reopening changes nothing");
    assert_eq(selftest__shop_line("shop_test", "bandage").n, 10, "bandages stocked");
    var _rares = shop_state("shop_test").rares;
    assert_eq(array_length(_rares), 1, "one rare slot");
    assert_eq(_rares[0].s.rarity, "rare", "at the tier's best rarity");
    selftest__shop_end(_k);
    return true;
}

/// @function selftest_shop_restock()
/// @returns {Bool}
function selftest_shop_restock() {
    var _k = selftest__shop_begin();
    shop_open("shop_test");
    selftest__shop_line("shop_test", "bandage").n = 0;
    global.__shop.test_day = 12;
    shop_open("shop_test");
    assert_eq(shop_state("shop_test").restock_n, 0, "two days: no restock");
    global.__shop.test_day = 13;
    shop_open("shop_test");
    assert_eq(shop_state("shop_test").restock_n, 1, "three days: restock");
    assert_eq(selftest__shop_line("shop_test", "bandage").n, 5, "refilled to half of the target");
    assert_eq(shop_state("shop_test").rare_n, 0, "rares wait seven days");
    global.__shop.test_day = 100;
    shop_open("shop_test");
    assert_eq(shop_state("shop_test").restock_n, 2, "a long absence is one refresh");
    assert_eq(shop_state("shop_test").rare_n, 1, "rares rerolled once");
    assert_eq(selftest__shop_line("shop_test", "bandage").n, 8, "5 + half of the 5 missing, rounded up");
    selftest__shop_end(_k);
    return true;
}

/// @function selftest_shop_budget()
/// @returns {Bool}
function selftest_shop_budget() {
    var _k = selftest__shop_begin();
    var _st = shop_open("shop_test");
    var _max = shop_budget_max(shop_def("shop_test"));
    assert_eq(_max, 1000, "400 + 200 x 3");
    _st.budget = 100;
    selftest__inv_put(0, "iron_ingot", 99);                 // worth far more than 100
    var _q = shop_sell_max("shop_test", 0);
    assert_true(_q.most > 0 && _q.most < 99, "the quantity clamps to the budget");
    var _quote = shop_sell_quote("shop_test", 0, 99);
    assert_true(_quote.short, "short of crowns");
    selftest__inv_put(1, "iron_sword", 1, { rarity: "epic", ilvl: 60 });
    assert_true(shop_sell_quote("shop_test", 1, 1).full > 100, "the sword is worth more than the budget");
    assert_eq(shop_sell("shop_test", 1, 1), "", "sold anyway");
    assert_eq(econ_gold(), 100, "paid what was left");
    assert_eq(_st.budget, 0, "budget empty");
    assert_eq(shop_sell("shop_test", 0, 1), "budget", "nothing left to pay with");
    global.__shop.test_day = 11;
    assert_eq(shop_state("shop_test").budget, 100, "10% of the maximum per day (Step 50: econ_shop_regen)");
    global.__shop.test_day = 99;
    assert_eq(shop_state("shop_test").budget, _max, "capped at the maximum");
    selftest__shop_end(_k);
    return true;
}

/// @function selftest_shop_trade()
/// @returns {Bool}
function selftest_shop_trade() {
    var _k = selftest__shop_begin();
    var _st = shop_open("shop_test");
    var _line = selftest__shop_line("shop_test", "bandage");
    var _price = shop_price(_line.s, shop_def("shop_test"));
    assert_eq(shop_buy("shop_test", _line, 3), "crowns", "no money");
    econ_set(500);
    assert_eq(shop_buy_max("shop_test", _line).most, 10, "limited by stock");
    assert_eq(shop_buy("shop_test", _line, 11), "stock", "more than the stock");
    assert_eq(shop_buy("shop_test", _line, 3), "", "bought");
    assert_eq(econ_gold(), 500 - 3 * _price, "paid 3 x the price");
    assert_eq(_line.n, 7, "stock fell");
    assert_eq(inv_count_def(inv_backpack(), "bandage"), 3, "items arrived");
    var _bag = inv_backpack();
    for (var _i = 0; _i < _bag.capacity; _i++) if (_bag.slots[_i] == undefined) selftest__inv_put(_i, "rusty_dagger");
    assert_eq(shop_buy("shop_test", selftest__shop_line("shop_test", "iron_ingot"), 1), "space", "full backpack");
    // sell a rare, buy it back
    _bag.slots[5] = undefined;
    var _rare = selftest__inv_put(5, "iron_sword", 1, { rarity: "rare" });
    var _uid = _rare.uid;
    var _buy = shop_price(_rare, shop_def("shop_test"));
    var _gold = econ_gold();
    assert_eq(shop_sell("shop_test", 5, 1), "", "sold");
    var _got = econ_gold() - _gold;
    assert_true(_got > 0 && _got <= _buy * 0.6, "at most 60% of its price");
    assert_eq(shop_buyback("shop_test", 0), "", "bought back");
    assert_eq(econ_gold(), _gold, "for exactly what was received");
    assert_eq(_bag.slots[5].uid, _uid, "the same item");
    // locked and worthless things stay
    inv_flag_toggle(_bag, 5, "lock");
    assert_eq(shop_sell("shop_test", 5, 1), "locked", "locked");
    _bag.slots[5] = undefined;
    global.__shop.rep[$ "shop_test"] = -61;
    assert_eq(shop_sell_reason("shop_test", _bag.slots[0]), "rep", "refuses below -60");
    global.__shop.rep = {};
    // the buyback list keeps 12 and empties on restock
    _st.budget = 1000;
    for (var _s = 0; _s < 13; _s++) { selftest__inv_put(5, "iron_ingot", 1); shop_sell("shop_test", 5, 1); }
    assert_eq(array_length(_st.buyback), 12, "twelve");
    var _recent = shop_log_recent(5);
    assert_eq(array_length(_recent), 5, "log holds the last five");
    assert_eq(_recent[4].side, "sell", "newest last");
    assert_eq(shop_log_totals("test_town", "bandage").bought, 3, "aggregate");
    shop_restock("shop_test");
    assert_eq(array_length(_st.buyback), 0, "restock clears buyback");
    selftest__shop_end(_k);
    return true;
}

/// @function selftest_shop_junk()
/// @returns {Bool}
function selftest_shop_junk() {
    var _k = selftest__shop_begin();
    shop_open("shop_test");
    var _bag = inv_backpack();
    selftest__inv_put(0, "rat_tail", 10);
    selftest__inv_put(1, "rusty_dagger");
    selftest__inv_put(2, "rusty_dagger");
    inv_flag_toggle(_bag, 2, "lock");
    selftest__inv_put(3, "rusty_dagger");
    inv_flag_toggle(_bag, 3, "fav");
    selftest__inv_put(4, "iron_sword", 1, { rarity: "rare" });
    selftest__inv_put(5, "bandage", 20);
    selftest__inv_put(6, "torch");
    selftest__inv_put(7, "cloth_pouch");
    var _plan = shop_junk_plan("shop_test");
    assert_eq(array_length(_plan.rows), 2, "the tails and one dagger");
    assert_eq(_plan.rows[0].slot, 0, "junk tag");
    assert_eq(_plan.rows[1].slot, 1, "common weapon");
    assert_eq(shop_junk_sell("shop_test"), _plan.total, "the total matches the crowns gained");
    assert_eq(econ_gold(), _plan.total, "crowns");
    assert_eq(inv_used(_bag), 6, "everything else kept");
    selftest__shop_end(_k);
    return true;
}

/// @function selftest_shop_repair()
/// @returns {Bool}
function selftest_shop_repair() {
    var _k = selftest__shop_begin();
    var _s = selftest__inv_put(0, "iron_sword");
    var _def = item_def("iron_sword");
    assert_eq(shop_repair("shop_test", _s), "service", "the trader does not repair");
    assert_eq(shop_repair("shop_test_smith", _s), "not_damaged", "whole");
    item_dur_set(_s, _def.dur_max * 0.5);
    var _cost = shop_repair_cost(_s, shop_def("shop_test_smith"));
    assert_eq(_cost, max(1, ceil(_def.value * (1 - _s.dur / _def.dur_max) * 0.3 - SHOP_EPS)), "base x loss x 0.3");
    assert_eq(shop_repair("shop_test_smith", _s), "crowns", "no money");
    econ_set(1000);
    assert_eq(shop_repair("shop_test_smith", _s), "", "repaired");
    assert_eq(_s.dur, _def.dur_max, "full");
    assert_eq(econ_gold(), 1000 - _cost, "paid");
    assert_true(shop_stash("shop_test_smith") != undefined, "storage");
    assert_true(shop_stash("shop_test") == undefined, "no storage at the trader");
    selftest__shop_end(_k);
    return true;
}

/// @function selftest_shop_save()
/// @returns {Bool}
function selftest_shop_save() {
    var _k = selftest__shop_begin();
    shop_open("shop_test");
    econ_set(321);
    econ_haggle_set("test", 0.9);
    selftest__inv_put(0, "iron_ingot", 5);
    shop_sell("shop_test", 0, 2);
    var _gold = econ_gold();
    var _stock = selftest__shop_sig(shop_lines("shop_test"));
    var _budget = shop_state("shop_test").budget;
    var _e = json_parse(json_stringify(econ__save()));
    var _s = json_parse(json_stringify(shop__save()));
    var _l = json_parse(json_stringify(shop_log__save()));
    econ__load(undefined, undefined);
    shop__load(undefined, undefined);
    shop_log__load(undefined, undefined);
    econ__load(_e, undefined);
    shop__load(_s, undefined);
    shop_log__load(_l, undefined);
    assert_eq(econ_gold(), _gold, "crowns");
    assert_eq(econ_haggle_mult(), 0.9, "haggle");
    assert_eq(selftest__shop_sig(shop_lines("shop_test")), _stock, "stock");
    assert_eq(shop_state("shop_test").budget, _budget, "budget");
    assert_eq(array_length(shop_state("shop_test").buyback), 1, "buyback");
    assert_eq(shop_log_totals("test_town", "iron_ingot").sold, 2, "aggregates");
    selftest__shop_end(_k);
    return true;
}

/// A save from before Step 35: the purse in `spawn` becomes the `econ` module.
/// @function selftest_shop_migration()
/// @returns {Bool}
function selftest_shop_migration() {
    var _file = { header: {}, mods: { spawn: { version: 1, data: { format: 1, gold: 777, items: {} }, bufs: {} } } };
    econ__migrate_v1(_file);
    assert_eq(_file.mods.econ.data.gold, 777, "crowns moved");
    assert_true(!variable_struct_exists(_file.mods.spawn.data, "gold"), "gone from spawn");
    var _none = { header: {}, mods: {} };
    econ__migrate_v1(_none);
    assert_true(!variable_struct_exists(_none.mods, "econ"), "nothing to move");
    return true;
}
