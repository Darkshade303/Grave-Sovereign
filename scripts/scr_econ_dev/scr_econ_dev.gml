// scr_econ_dev (IDE folder Debug) — Step 50 console (`econ ...`, `caravan ...`) and the `econ.*` selftests (part A and B).
// Tests that need a town borrow a real town id and put the economy back afterwards.

/// @function econ_dev_init()
function econ_dev_init() {
    con_register("econ ensure", "econ ensure: create every stockpile now (warm-up) instead of at the first midnight", econ_dev__cmd_ensure);
    con_register("econ town", "econ town <id>: stock, limits, price and events of every good in one town", econ_dev__cmd_town, [{ name: "id", type: "string" }]);
    con_register("econ price", "econ price <good>: the good's price in every town (cheapest first)", econ_dev__cmd_price, [{ name: "good", type: "string" }]);
    con_register("econ stock", "econ stock <town> <good> <n>: set a stockpile", econ_dev__cmd_stock,
        [{ name: "town", type: "string" }, { name: "good", type: "string" }, { name: "n", type: "float" }]);
    con_register("econ event", "econ event <type> <town> <good>: start blight | drought | blockade | festival_demand | rebuild_demand", econ_dev__cmd_event,
        [{ name: "type", type: "string" }, { name: "town", type: "string" }, { name: "good", type: "string" }]);
    con_register("econ ledger", "econ ledger: money supply, faucets and sinks by account, CPI, inflation guard", econ_dev__cmd_ledger);
    con_register("econ report", "econ report: one line per town (pop, unfed, key jobs, plots, food stocks, shortages)", econ_dev__cmd_report);
    con_register("econ simulate", "econ simulate <days>: simrun alias (stockpiles, prices, CPI, shortages, caravans are in the metrics)", econ_dev__cmd_sim,
        [{ name: "days", type: "int", optional: true, def: 200 }]);
    // Step 50 B
    con_register("econ routes", "econ routes [town]: roads between towns (minutes, danger, zone level); one town or a summary", econ_dev__cmd_routes,
        [{ name: "town", type: "string", optional: true, def: "" }]);
    con_register("econ requests", "econ requests [town]: open requests (good, qty, reward per unit, deadline)", econ_dev__cmd_requests,
        [{ name: "town", type: "string", optional: true, def: "" }]);
    con_register("econ trades", "econ trades [n]: the last trades with their margins (spot check of the 15 % rule)", econ_dev__cmd_trades,
        [{ name: "n", type: "int", optional: true, def: 20 }]);
    con_register("econ caravans", "econ caravans <on|off>: caravans (on) or Part A's background trade (off)", econ_dev__cmd_caravans,
        [{ name: "mode", type: "string" }]);
    con_register("econ danger", "econ danger <from> <to> <mult> <days>: multiply a road's danger (Step 53's econ_route_danger_mod)", econ_dev__cmd_danger,
        [{ name: "from", type: "string" }, { name: "to", type: "string" }, { name: "mult", type: "float" }, { name: "days", type: "int" }]);
    con_register("caravan list", "caravan list: every caravan (state, road, ETA, cargo, crew)", econ_dev__cmd_cv_list);
    con_register("caravan spawn", "caravan spawn <from> <to>: send a caravan now (best cargo for that road, any margin)", econ_dev__cmd_cv_spawn,
        [{ name: "from", type: "string" }, { name: "to", type: "string" }]);
    econ_inspect_init();
}

function econ_dev__need_ready() {
    if (!econ_ready()) { econ_ensure(); con_print("economy started (warm-up done)"); }
}

function econ_dev__cmd_ensure(_a) {
    econ_ensure();
    con_ok("economy ready: " + string(array_length(global.__ecs.order)) + " towns, " + string(econ_good_count()) + " goods");
}

function econ_dev__cmd_town(_a) {
    econ_dev__need_ready();
    var _E = econ_town(_a.id);
    if (_E == undefined) { con_error("no economy for town '" + _a.id + "'"); return; }
    var _T = town_get(_a.id);
    con_print(_a.id + ": pop " + string(_E.pop) + ", treasury " + string((_T == undefined) ? 0 : _T.treasury) + ", region " + _E.region + ", unfed " + string(round(_E.starved * 10) / 10));
    for (var _g = 0; _g < econ_good_count(); _g++) {
        var _id = econ_good(_g).id;
        var _s = _id + ": " + string(round(_E.stock[_g] * 10) / 10) + " (min " + string(round(_E.mn[_g])) + ", target " + string(round(_E.tg[_g])) + ", max " + string(round(_E.mx[_g]))
            + ") x" + string(round(_E.pm[_g] * 100) / 100) + " = " + string(round(econ_price(_a.id, _id) * 100) / 100) + " cr" + ((_E.short[_g] > 0) ? "  SHORT " + string(_E.short[_g]) + "d" : "");
        con_print(_s, (_E.short[_g] > 0) ? ConLine.WARN : ConLine.INFO);
    }
    for (var _e = 0; _e < array_length(_E.ev); _e++) con_print("event: " + _E.ev[_e].type + " " + econ_good(_E.ev[_e].g).id + " x" + string(_E.ev[_e].factor) + ", " + string(_E.ev[_e].left) + " days left");
}

function econ_dev__cmd_price(_a) {
    econ_dev__need_ready();
    var _g = econ_good_index(_a.good);
    if (_g < 0) { con_error("unknown good '" + _a.good + "'"); return; }
    var _rows = [];
    for (var _i = 0; _i < array_length(global.__ecs.order); _i++) {
        var _id = global.__ecs.order[_i];
        if (econ_town(_id) == undefined) continue;
        array_push(_rows, [econ_price(_id, _a.good), _id]);
    }
    array_sort(_rows, function(_x, _y) { return sign(_x[0] - _y[0]); });
    con_print(_a.good + " (base " + string(econ_good(_g).base) + "):");
    for (var _r = 0; _r < array_length(_rows); _r++) {
        var _E = econ_town(_rows[_r][1]);
        con_print("  " + _rows[_r][1] + ": " + string(round(_rows[_r][0] * 100) / 100) + " cr, stock " + string(round(_E.stock[_g])) + "/" + string(round(_E.tg[_g])));
    }
}

function econ_dev__cmd_stock(_a) {
    econ_dev__need_ready();
    if (!econ_stock_set(_a.town, _a.good, _a.n)) { con_error("unknown town or good"); return; }
    con_ok(_a.town + " " + _a.good + " = " + string(econ_stock(_a.town, _a.good)));
}

function econ_dev__cmd_event(_a) {
    econ_dev__need_ready();
    var _why = econ_event_start(_a.type, _a.town, _a.good);
    if (_why != "") con_error(_why); else con_ok(_a.type + " started in " + _a.town + " on " + _a.good);
}

function econ_dev__cmd_ledger(_a) {
    econ_dev__need_ready();
    var _G = global.__ecs;
    var _t = econ_ledger_totals();
    con_print("money supply " + string(econ_money_supply()) + "; faucets " + string(_t.faucets) + ", sinks " + string(_t.sinks) + ", net " + string(_t.net));
    var _ks = variable_struct_get_names(_t.f);
    for (var _i = 0; _i < array_length(_ks); _i++) con_print("  faucet " + _ks[_i] + ": " + string(_t.f[$ _ks[_i]]));
    var _ss = variable_struct_get_names(_t.s);
    for (var _j = 0; _j < array_length(_ss); _j++) con_print("  sink " + _ss[_j] + ": " + string(_t.s[$ _ss[_j]]));
    con_print("CPI now " + string(round(econ_cpi_now() * 1000) / 1000) + ", 30-day " + string(round(_G.cpi * 1000) / 1000) + ", guard " + (_G.adjusting ? "ADJUSTING" : "idle")
        + " (loot x" + string(round(_G.loot_mult * 100) / 100) + ", sinks x" + string(round(_G.sink_rate * 100) / 100) + ", " + string(_G.stats.adjusts) + " adjustments)");
    con_print("last daily update " + string(round(_G.last_ms * 100) / 100) + " ms in total (sliced), " + string(_G.stats.events) + " scarcity events so far");
}

function econ_dev__cmd_report(_a) {
    econ_dev__need_ready();
    var _G = global.__ecs;
    var _gf = econ_good_index("food"), _gg = econ_good_index("grain"), _gm = econ_good_index("meat"), _gs = econ_good_index("fish");
    for (var _i = 0; _i < array_length(_G.order); _i++) {
        var _id = _G.order[_i];
        var _E = econ_town(_id);
        if (_E == undefined) continue;
        var _c = econ_sim__ctx(_id);
        var _sh = 0;
        for (var _g = 0; _g < array_length(_E.short); _g++) if (_E.short[_g] > 0) _sh += 1;
        con_print(_id + " pop " + string(_c.pop) + " unfed " + string(round(_E.starved * 10) / 10)
            + " | farmer " + string(_c.jobs[$ "farmer"] ?? 0) + " laborer " + string(_c.jobs[$ "laborer"] ?? 0) + " hunter " + string(_c.jobs[$ "hunter"] ?? 0) + " miller " + string(_c.jobs[$ "miller"] ?? 0)
            + " | field " + string(_c.ptype[$ "field"] ?? 0) + " home " + string(_c.ptype[$ "home"] ?? 0) + " mill " + string(_c.ptype[$ "mill"] ?? 0)
            + " | food " + string(round(_E.stock[_gf])) + " grain " + string(round(_E.stock[_gg])) + " meat " + string(round(_E.stock[_gm])) + " fish " + string(round(_E.stock[_gs]))
            + " | short " + string(_sh) + " tier " + string(town_get(_id).tier));
    }
}

function econ_dev__cmd_sim(_a) {
    econ_dev__need_ready();
    var _why = sim_run_start(_a.days, -1, false);
    var _mode = global.__ecs.bal.trickle_on ? "caravans off: background trade stands in" : "caravans on";
    if (_why != "") con_error(_why); else con_ok("simulating " + string(_a.days) + " days (" + _mode + "). Metrics: econ cpi / cpi drift %, money supply / drift %, goods in shortage, unfed %, price extreme, max days at a clamp, caravans, ambush loss %, caravans past 2x ETA, trades under the margin, requests, trade score");
}

function econ_dev__cmd_routes(_a) {
    econ_dev__need_ready();
    if (!econ_trade_ensure_graph()) { con_error("no route graph: the world is not loaded"); return; }
    if (_a.town == "") {
        var _keys = econ_route_keys();
        var _lo = infinity, _hi = 0, _dl = 1, _dh = 0;
        for (var _i = 0; _i < array_length(_keys); _i++) {
            var _E = econ_route_by_key(_keys[_i]);
            _lo = min(_lo, _E.minutes); _hi = max(_hi, _E.minutes); _dl = min(_dl, _E.danger); _dh = max(_dh, _E.danger);
        }
        con_print(string(array_length(_keys)) + " roads; " + string(_lo) + ".." + string(_hi) + " min; danger " + string(round(_dl * 100) / 100) + ".." + string(round(_dh * 100) / 100) + " (econ routes <town> for one town)");
        return;
    }
    var _list = econ_routes_of(_a.town);
    if (array_length(_list) == 0) { con_error("no roads from '" + _a.town + "'"); return; }
    for (var _k = 0; _k < array_length(_list); _k++) {
        var _R = econ_route_by_key(_list[_k]);
        con_print(_R.b + ": " + string(_R.minutes) + " min (" + string(round(_R.len / TILE)) + " tiles), danger " + string(round(_R.danger * 100) / 100)
            + ", zone level " + string(round(_R.level)) + ", camps " + string(round(_R.camps * 100) / 100) + ", tariff " + string(round(econ_tariff(_a.town, _R.b, "food") * 100)) + "%");
    }
}

function econ_dev__cmd_requests(_a) {
    econ_dev__need_ready();
    var _order = global.__ecs.order;
    var _n = 0;
    for (var _i = 0; _i < array_length(_order); _i++) {
        if (_a.town != "" && _order[_i] != _a.town) continue;
        var _L = econ_requests(_order[_i]);
        for (var _k = 0; _k < array_length(_L); _k++) {
            con_print(_order[_i] + ": " + econ_good(_L[_k].g).id + " x" + string(_L[_k].qty) + " at " + string(_L[_k].unit) + " cr each (posted day " + string(_L[_k].day) + ", until day " + string(_L[_k].dl) + ")");
            _n += 1;
        }
    }
    con_ok(string(_n) + " open request(s)");
}

function econ_dev__cmd_trades(_a) {
    var _L = econ_trade_log();
    var _bad = 0;
    for (var _i = max(0, array_length(_L) - _a.n); _i < array_length(_L); _i++) {
        var _t = _L[_i];
        var _ok = _t.forced || _t.margin >= data_bal("econ.merchant.min_margin", 0.15) - 0.0005;
        if (!_ok) _bad += 1;
        con_print("day " + string(_t.day) + " " + _t.from + " -> " + _t.to + ": " + _t.good + " x" + string(_t.qty) + ", margin " + string(round(_t.margin * 1000) / 10) + "%" + (_t.forced ? " (console)" : ""), _ok ? ConLine.INFO : ConLine.WARN);
    }
    if (_bad == 0) con_ok("every listed trade keeps the margin rule (" + string(global.__ectr.stats.margin_bad) + " breaks in total)");
    else con_error(string(_bad) + " listed trade(s) under the margin");
}

function econ_dev__cmd_caravans(_a) {
    var _on = (_a.mode == "on");
    if (!_on && _a.mode != "off") { con_error("econ caravans on|off"); return; }
    global.__ectr.bal.on = _on;
    global.__ecs.bal.trickle_on = !_on && data_bal("econ.trickle.enabled", true);
    con_ok(_on ? "caravans on, background trade off" : "caravans off (running ones finish), background trade on (Part A check)");
}

function econ_dev__cmd_danger(_a) {
    econ_dev__need_ready();
    if (!econ_route_danger_mod([_a.from, _a.to], _a.mult, _a.days)) { con_error("no road between those towns"); return; }
    con_ok(_a.from + " <-> " + _a.to + ": danger now " + string(round(econ_route_danger(_a.from, _a.to) * 100) / 100) + " for " + string(_a.days) + " day(s)");
}

function econ_dev__cmd_cv_list(_a) {
    var _L = econ_caravans();
    var _now = clock_total();
    for (var _i = 0; _i < array_length(_L); _i++) {
        var _c = _L[_i];
        var _cargo = "";
        for (var _k = 0; _k < array_length(_c.cargo); _k++) _cargo += ((_k > 0) ? ", " : "") + econ_good(_c.cargo[_k][0]).id + " " + string(_c.cargo[_k][1]);
        var _at = econ_trade__pos(_c, _now);
        var _w = sim_agent(_c.wagon);
        con_print("#" + string(_c.id) + " " + econ_caravan_state_name(_c.st) + " " + _c.from + " -> " + _c.dst + " (trade " + _c.home + " <-> " + _c.to + ")"
            + ((_c.st == CaravanState.TRAVELLING || _c.st == CaravanState.RETURNING) ? ", ETA in " + string(max(0, _c.eta - _now)) + " min" : ", next in " + string(max(0, _c.due - _now)) + " min")
            + ", tile " + string(floor(_at[0] / TILE)) + "," + string(floor(_at[1] / TILE)) + ((_w != undefined && _w.body) ? " (visible)" : "")
            + " | " + ((_cargo == "") ? "empty" : _cargo) + " | master #" + string(_c.master) + ", " + string(array_length(_c.guards)) + " guards, " + string(_c.wagons) + " wagon(s)");
    }
    var _S = global.__ectr.stats;
    con_ok(string(array_length(_L)) + " caravan(s); trips " + string(_S.done) + " done, " + string(_S.ended) + " lost, ambushes " + string(_S.ambushes)
        + " (" + string(_S.partial) + " robbed, " + string(_S.destroyed) + " destroyed), loss " + string(econ_trade__metric_loss()) + "% of trips");
}

function econ_dev__cmd_cv_spawn(_a) {
    econ_dev__need_ready();
    var _why = econ_trade_spawn(_a.from, _a.to);
    if (_why != "") con_error(_why);
    else con_ok("caravan #" + string(global.__ectr.next_id - 1) + " loading in " + _a.from + " for " + _a.to + " (leaves in " + string(data_bal("econ.caravan.load_min", 60)) + " min; caravan list)");
}

// =====================================================================================
// Selftests
// =====================================================================================

/// @function selftest_register_econ()
function selftest_register_econ() {
    selftest_register("econ.data", econt__data);
    selftest_register("econ.curve", econt__curve);
    selftest_register("econ.spoilage", econt__spoilage);
    selftest_register("econ.ledger", econt__ledger);
    selftest_register("econ.feeds", econt__feeds);
    selftest_register("econ.blight", econt__blight);
    selftest_register("econ.shop_link", econt__shop_link);
    selftest_register("econ.save_roundtrip", econt__save);
    // Step 50 B
    selftest_register("econ.routes", econt__routes);
    selftest_register("econ.ambush", econt__ambush);
    selftest_register("econ.tariff", econt__tariff);
    selftest_register("econ.noise", econt__noise);
    selftest_register("econ.margin", econt__margin);
    selftest_register("econ.requests", econt__requests);
    selftest_register("econ.trade_score", econt__trade_score);
    selftest_register("econ.trade_save", econt__trade_save);
    selftest_register("econ.buy_trip", econt__buy_trip);
}

/// Part A tests run the stockpile model with the background trade on (as with caravans off).
function econt__trickle(_on) {
    var _B = global.__ecs.bal;
    var _was = _B.trickle_on;
    _B.trickle_on = _on;
    return _was;
}

/// A village like village_thornwood_1 at the Python check's 0.85 staffing.
function econt__village() {
    return { pop: 22, jobs: { farmer: 3, laborer: 4, hunter: 1, miller: 1, guard: 2, smith: 1 }, ptype: { home: 8, field: 3, mill: 1, smithy: 1, graveyard: 1 },
             nplots: 14, shops: 1, treasury: 0, specs: ["farming"] };
}

function econt__data() {
    assert_eq(econ_good_count(), 18, "18 goods");
    var _ids = ["food", "grain", "meat", "fish", "timber", "ore", "coal", "ingots", "tools", "weapons", "armour", "herbs", "potions", "leather", "cloth", "luxuries", "relics", "bones"];
    for (var _i = 0; _i < array_length(_ids); _i++) assert_eq(econ_good_index(_ids[_i]), _i, "good order " + _ids[_i]);
    assert_eq(array_length(global.__ecs.basket), 8, "8 basket goods");
    assert_eq(array_length(global.__ecs.ev_defs), 5, "5 event types");
    assert_true(array_length(global.__ecs.rows) >= 14, "production rows load");
    assert_eq(econ_tag("iron_ore"), "ore", "iron ore is ore");
    assert_eq(econ_tag("raw_fish"), "fish", "raw fish is fish");
    assert_eq(econ_tag("herbal_salve"), "potions", "salve is a potion");
    assert_eq(econ_tag("iron_sword"), "weapons", "every weapon counts as weapons (item type)");
    assert_eq(econ_tag("barrow_key"), "", "a key is no good");
    assert_true(!econ_good(econ_good_index("bones")).legal && !econ_good(econ_good_index("relics")).legal, "bones and relics are illegal goods");
    return true;
}

function econt__curve() {
    assert_near(econ_scarcity(1), 1, 0.0001, "target = 1.0");
    assert_near(econ_scarcity(2.5), 0.5774, 0.001, "max stock 0.577");
    assert_near(econ_scarcity(0.4), 1.7329, 0.001, "min stock 1.733");
    assert_eq(econ_scarcity(0), 3, "zero stock is guarded and clamped to 3.0");
    assert_eq(econ_scarcity(1000), 0.5, "huge stock clamps to 0.5");
    assert_near(econ_price_step(1, 3), 1.2, 0.0001, "10 % of the gap");
    assert_near(econ_price_step(1, 0.5), 0.95, 0.0001, "10 % down");
    assert_near(econ_price_step(1, 1000), 1.3, 0.0001, "never more than +30 % a day");
    assert_near(econ_price_step(1, -1000), 0.7, 0.0001, "never more than -30 % a day");
    assert_near(econ_price_step(2.95, 3), 2.955, 0.0001, "small gaps move by 10 %");
    assert_true(econ_price_step(2.95, 100) <= 3, "the hard clamp holds");
    return true;
}

function econt__spoilage() {
    var _E = econ_sim__new_state("t");
    var _c = { pop: 9, jobs: {}, ptype: {}, nplots: 0, shops: 1, treasury: 0, specs: [] };
    econ_sim__limits(_E, _c);
    _E.init = true;
    var _fish = econ_good_index("fish");
    _E.stock[_fish] = 100;
    econ_sim_step(_E, _c, 0, false);
    assert_near(_E.stock[_fish], 90, 0.0001, "fish loses 10 % a day");
    assert_near(_E.spoil_val, 10 * 3 * 0.25, 0.0001, "the value of the loss");
    var _wood = econ_good_index("timber");
    _E.stock[_wood] = 100;
    econ_sim_step(_E, _c, 0, false);
    assert_true(_E.stock[_wood] > 99.9 && _E.stock[_wood] < 100, "timber keeps (" + string(_E.stock[_wood]) + ")");
    return true;
}

function econt__ledger() {
    var _G = global.__ecs;
    var _keep = _G.ledger;
    _G.ledger = { f: {}, s: {}, nf: 0, ns: 0, day_f: 0, day_s: 0 };
    econ_ledger_post("faucet", "loot", 100);
    econ_ledger_post("faucet", "loot", 20);
    econ_ledger_post("sink", "repair_fee", 45);
    econ_ledger_post("sink", "spoilage", -5);
    econ_ledger_post("faucet", "quest", 0);
    var _t = econ_ledger_totals();
    assert_eq(_t.faucets, 120, "faucets");
    assert_eq(_t.sinks, 45, "sinks (negative amounts ignored)");
    assert_eq(_t.net, 75, "net");
    assert_eq(_t.f[$ "loot"], 120, "by account");
    var _s = 0;
    var _ks = variable_struct_get_names(_t.f);
    for (var _i = 0; _i < array_length(_ks); _i++) _s += _t.f[$ _ks[_i]];
    var _ss = variable_struct_get_names(_t.s);
    for (var _j = 0; _j < array_length(_ss); _j++) _s -= _t.s[$ _ss[_j]];
    assert_eq(_s, _t.net, "every crown is a faucet or sink entry");
    econ_sim__on_currency({ delta: 30, total: 30, reason: "shop_sell" });
    assert_eq(econ_ledger_totals().faucets, 120, "shop trades are transfers");
    econ_sim__on_currency({ delta: -12, total: 0, reason: "shop_repair" });
    assert_eq(econ_ledger_totals().s[$ "repair_fee"], 45 + 12, "repairs are a sink");
    _G.ledger = _keep;
    return true;
}

function econt__feeds() {
    var _tr = econt__trickle(true);
    var _ok = econt__feeds_run();
    econt__trickle(_tr);
    return _ok;
}

function econt__feeds_run() {
    var _E = econ_sim__new_state("t");
    var _c = econt__village();
    var _lo = 9, _hi = 0, _bad = 0, _where = "", _trace = "";
    var _meat = econ_good_index("meat");
    for (var _d = 0; _d < 150; _d++) {
        econ_sim_step(_E, _c, (_d div CLOCK_SEASON_DAYS) mod CLOCK_SEASONS, false);
        if (_d < 21 && (_d mod 4) == 0) _trace += " d" + string(_d) + ":" + string(round(_E.stock[_meat] * 10) / 10) + "/made " + string(round(_E.made[_meat] * 10) / 10);
        if (_d >= 20) {
            if (_E.starved > 0.05 * _c.pop) _bad += 1;
            for (var _g = 0; _g < econ_good_count(); _g++) {
                if (_E.mult[_g] > 1.8 && _where == "") _where = econ_good(_g).id + " day " + string(_d) + " stock " + string(_E.stock[_g]) + " target " + string(_E.tg[_g]) + " dem " + string(_E.dem[_g]) + " use " + string(_E.use[_g]) + " made " + string(_E.made[_g]) + " drawn " + string(_E.drawn[_g]) + " fw " + string(_E.fw[_g]) + " season " + string((_d div CLOCK_SEASON_DAYS) mod CLOCK_SEASONS) ;
                _lo = min(_lo, _E.mult[_g]); _hi = max(_hi, _E.mult[_g]);
            }
        }
    }
    assert_eq(_bad, 0, "the village feeds itself (no day with more than 5 % unfed after day 20)");
    assert_true(_lo >= 0.55 && _hi <= 1.8, "prices stay inside 0.55..1.8 without events (" + string(_lo) + " .. " + string(_hi) + ") first high: " + _where + " | meat trace" + _trace);
    return true;
}

function econt__blight() {
    var _tr = econt__trickle(true);
    var _ok = econt__blight_run();
    econt__trickle(_tr);
    return _ok;
}

function econt__blight_run() {
    var _E = econ_sim__new_state("t");
    var _c = econt__village();
    var _grain = econ_good_index("grain");
    for (var _d = 0; _d < 60; _d++) econ_sim_step(_E, _c, 2, false);
    var _before = _E.mult[_grain];
    array_push(_E.ev, { type: "blight", kind: "prod", g: _grain, factor: 0.05, left: 25, blocked: false });
    var _peak = 0;
    for (var _k = 0; _k < 40; _k++) { econ_sim_step(_E, _c, 2, true); _peak = max(_peak, _E.mult[_grain]); }
    assert_true(_peak > _before + 0.1, "grain gets dearer during a blight (" + string(_before) + " -> " + string(_peak) + ")");
    for (var _m = 0; _m < 80; _m++) econ_sim_step(_E, _c, 2, true);
    assert_true(array_length(_E.ev) == 0, "the event ended");
    assert_true(_E.mult[_grain] < _peak - 0.1, "and the price recovers");
    return true;
}

/// Puts a throwaway record in place of a real town's economy and returns what to restore.
function econt__borrow() {
    var _ids = town_ids();
    if (array_length(_ids) == 0) return undefined;
    var _id = _ids[0];
    var _G = global.__ecs;
    var _keep = { id: _id, E: _G.towns[$ _id] };
    var _E = econ_sim__new_state(_id);
    _E.init = true;
    econ_sim__limits(_E, econt__village());
    for (var _g = 0; _g < econ_good_count(); _g++) _E.stock[_g] = _E.tg[_g];
    _G.towns[$ _id] = _E;
    return _keep;
}

function econt__return(_k) {
    if (_k == undefined) return;
    if (_k.E == undefined) variable_struct_remove(global.__ecs.towns, _k.id);
    else global.__ecs.towns[$ _k.id] = _k.E;
}

function econt__shop_link() {
    var _k = econt__borrow();
    if (_k == undefined) return true;
    var _E = global.__ecs.towns[$ _k.id];
    var _ore = econ_good_index("ore");
    _E.pm[_ore] = 1.5;
    assert_near(econ_sdm(_k.id, "iron_ore"), 1.5, 0.0001, "the shop's price term follows the town multiplier");
    assert_eq(econ_sdm(_k.id, "barrow_key"), 1, "no good, no change");
    assert_eq(econ_sdm("no_such_town", "iron_ore"), 1, "unknown town");
    var _s0 = _E.stock[_ore];
    econ_sim__on_tx({ town: _k.id, def: "iron_ore", qty: 10, side: "sell" });
    assert_near(_E.stock[_ore], _s0 + 10, 0.0001, "the hero's sale adds stock");
    econ_sim__on_tx({ town: _k.id, def: "iron_ore", qty: 4, side: "buy" });
    assert_near(_E.stock[_ore], _s0 + 6, 0.0001, "a purchase takes it out");
    econ_sim__on_tx({ town: _k.id, def: "iron_ore", qty: 1000, side: "buy" });
    assert_eq(_E.stock[_ore], 0, "never below zero");
    assert_near(econ_price(_k.id, "ore"), 4 * econ_region_index(_k.id) * 1.5, 0.0001, "price = base x region index x multiplier");
    econt__return(_k);
    return true;
}

function econt__save() {
    var _snap = json_parse(json_stringify(econ_sim__save()));          // the real economy, put back at the end
    var _k = econt__borrow();
    if (_k == undefined) return true;
    var _E = global.__ecs.towns[$ _k.id];
    var _c = econt__village();
    for (var _d = 0; _d < 12; _d++) econ_sim_step(_E, _c, 1, true);
    array_push(_E.ev, { type: "drought", kind: "prod", g: econ_good_index("grain"), factor: 0.5, left: 9, blocked: false });
    var _a = json_stringify(econ_sim__save());
    econ_sim__load(json_parse(_a), undefined);
    var _b = json_stringify(econ_sim__save());
    econ_sim__load(_snap, undefined);
    assert_true(_a == _b, "save -> load -> save is identical");
    return true;
}

// ----- Part B -----

function econt__routes() {
    if (!econ_trade_ensure_graph()) return true;                  // no world loaded (boot selftest): nothing to check
    var _keys = econ_route_keys();
    assert_true(array_length(_keys) > 0, "the road graph has routes");
    var _B = global.__ectr.bal;
    for (var _i = 0; _i < array_length(_keys); _i++) {
        var _E = econ_route_by_key(_keys[_i]);
        assert_true(town_get(_E.a) != undefined && town_get(_E.b) != undefined, "route " + _E.key + " joins two towns");
        assert_true(econ_route(_E.b, _E.a) != undefined, "route " + _E.key + " has its way back");
        var _want = _E.len / (_B.speed * _B.road) * clock_scale_default();
        assert_true(abs(_E.minutes - _want) <= max(1, _want * 0.1), "route " + _E.key + ": ETA " + string(_E.minutes) + " = length / speed (" + string(_want) + ") +-10 %");
        assert_true(_E.minutes <= _B.max_days * 1440, "route " + _E.key + " is at most 4 days");
        assert_true(_E.danger >= 0 && _E.danger <= 1, "danger inside 0..1");
        assert_true(array_length(_E.pts) >= 4 && (array_length(_E.pts) mod 2) == 0, "route " + _E.key + " has a polyline");
    }
    return true;
}

function econt__ambush() {
    assert_near(econ_ambush_p(0.3, 0, 0), 0.3, 0.0001, "P = danger when g + t = 0");
    assert_near(econ_ambush_p(0.4, 100, 100), 0.2, 0.0001, "half the danger when guards match the threat");
    assert_near(econ_ambush_p(0.4, 0, 50), 0.4, 0.0001, "no guards: the full danger");
    assert_true(econ_ambush_p(1, 0, 10) <= 0.5, "never above 0.5");
    assert_eq(econ_ambush_p(0.5, 10, 0), 0, "no threat, no ambush");
    assert_near(econ_threat_power(0.25, 10), 0.25 * 40 * 10, 0.0001, "threat = danger x 40 x zone level");
    assert_near(econ_threat_power(0.25, 0), 10, 0.0001, "zone level is at least 1");
    return true;
}

function econt__tariff() {
    var _emp = "", _com = "";
    var _ids = town_ids();
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _T = town_get(_ids[_i]);
        if (_T.faction == "holy_empire" && _emp == "") _emp = _ids[_i];
        if (_T.faction != "holy_empire" && _com == "") _com = _ids[_i];
    }
    if (_emp == "" || _com == "") return true;
    assert_near(econ_tariff(_com, _emp, "food"), 0.05, 0.0001, "Empire towns tax imports 5 %");
    assert_near(econ_tariff(_com, _emp, "luxuries"), 0.15, 0.0001, "luxuries 15 %");
    assert_eq(econ_tariff(_emp, _com, "food"), 0, "other towns charge nothing");
    var _emp2 = "";
    for (var _k = 0; _k < array_length(_ids); _k++) if (_ids[_k] != _emp && town_get(_ids[_k]).faction == "holy_empire") { _emp2 = _ids[_k]; break; }
    if (_emp2 != "") assert_eq(econ_tariff(_emp2, _emp, "food"), 0, "no tariff inside the Empire");
    assert_true(!econ_trade_allowed(_com, _emp, econ_good_index("bones")), "no bones into an Empire town");
    assert_true(!econ_trade_allowed(_emp, _com, econ_good_index("relics")), "no relics out of an Empire town");
    return true;
}

function econt__noise() {
    assert_near(econ_trade_noise(0, 1), 0.05, 0.0001, "fresh news: +-5 %");
    assert_near(econ_trade_noise(0, 0), -0.05, 0.0001, "fresh news: -5 %");
    assert_near(econ_trade_noise(5, 1), 0.15, 0.0001, "5 days old: +-15 %");
    assert_eq(econ_trade_noise(3, 0.5), 0, "the middle draw is exact");
    assert_true(econ_trade_noise(100, 1) <= 0.9, "never beyond 90 %");
    return true;
}

/// Two borrowed towns joined by a road: the plan keeps every line above the margin, the minimum stock and the capacity.
function econt__margin() {
    if (!econ_trade_ensure_graph()) return true;
    var _keys = econ_route_keys();
    if (array_length(_keys) == 0) return true;
    var _edge = econ_route_by_key(_keys[0]);
    var _G = global.__ecs;
    var _R = global.__ectr;
    var _keepA = _G.towns[$ _edge.a], _keepB = _G.towns[$ _edge.b];
    var _memA = _R.mem[$ _edge.a];
    var _reqB = _R.req[$ _edge.b];
    var _A = econ_sim__new_state(_edge.a), _Bt = econ_sim__new_state(_edge.b);
    _A.init = true; _Bt.init = true;
    econ_sim__limits(_A, econt__village());
    econ_sim__limits(_Bt, econt__village());
    for (var _g = 0; _g < econ_good_count(); _g++) { _A.stock[_g] = _A.tg[_g]; _Bt.stock[_g] = _Bt.tg[_g]; }
    var _ore = econ_good_index("ore"), _food = econ_good_index("food");
    _A.stock[_ore] = 100; _A.mn[_ore] = 4; _A.pm[_ore] = 0.6;    // plenty of cheap ore at A
    _Bt.tg[_ore] = 60; _Bt.stock[_ore] = 0; _Bt.pm[_ore] = 1.7;   // B wants 60 and pays dearly (20 fit: 48 cr >= 40 minimum)
    _A.stock[_food] = _A.mx[_food]; _A.pm[_food] = 0.95;          // food: the same price, no margin
    _Bt.stock[_food] = _Bt.tg[_food] * 0.5; _Bt.pm[_food] = 1.0;
    _G.towns[$ _edge.a] = _A;
    _G.towns[$ _edge.b] = _Bt;
    _R.mem[$ _edge.a] = {};
    _R.req[$ _edge.b] = [];
    var _day = clock_day_index();
    econ_trade__remember(_edge.a, _edge.b, econ_trade_snapshot(_edge.b, _day));
    var _plan = econ_trade_plan(_edge.a, _edge.b, 100000, 40, _day, false);
    var _ok = _plan != undefined;
    var _why = "no plan";
    if (_ok) {
        var _units = 0;
        _why = "";
        for (var _i = 0; _i < array_length(_plan.lines); _i++) {
            var _l = _plan.lines[_i];
            if (_l[3] < 0.15) _why += econ_good(_l[0]).id + " margin " + string(_l[3]) + "; ";
            if (_A.stock[_l[0]] - _l[1] < _A.mn[_l[0]] - 0.001) _why += econ_good(_l[0]).id + " goes below the minimum; ";
            if (_l[0] == _food) _why += "food has no margin but was sent; ";
            _units += _l[1] * econ_good(_l[0]).bulk;
        }
        if (_units > 40.001) _why += "over the wagon capacity; ";
        var _has_ore = false;
        for (var _j = 0; _j < array_length(_plan.lines); _j++) if (_plan.lines[_j][0] == _ore) _has_ore = true;
        if (!_has_ore) _why += "the profitable ore was left behind; ";
        _ok = (_why == "");
    }
    _G.towns[$ _edge.a] = _keepA;
    _G.towns[$ _edge.b] = _keepB;
    if (_memA == undefined) variable_struct_remove(_R.mem, _edge.a); else _R.mem[$ _edge.a] = _memA;
    if (_reqB == undefined) variable_struct_remove(_R.req, _edge.b); else _R.req[$ _edge.b] = _reqB;
    assert_true(_ok, "the merchants' plan keeps the 15 % margin, the minimum stock and the wagon capacity: " + _why);
    return true;
}

function econt__requests() {
    var _k = econt__borrow();
    if (_k == undefined) return true;
    var _R = global.__ectr;
    var _keepReq = _R.req[$ _k.id];
    var _keepStats = util_deep_copy(_R.stats);
    _R.req[$ _k.id] = [];
    var _E = global.__ecs.towns[$ _k.id];
    var _grain = econ_good_index("grain");
    _E.stock[_grain] = 0;
    _E.short[_grain] = 1;
    econ_trade_requests_town(_k.id, clock_day_index());
    var _rq = econ_trade__request(_k.id, _grain);
    assert_true(_rq != undefined, "a good below its minimum for a day posts a request");
    assert_eq(_rq.qty, ceil(_E.tg[_grain]), "it asks for the gap to the target");
    var _Bq = _R.bal;
    assert_near(_rq.unit, round(econ_price(_k.id, "grain") * (_Bq.r_mult + _Bq.r_urg_food) * 100) / 100, 0.011, "an empty granary offers price x (1.25 + 1.5)");
    _E.stock[_grain] = _E.mn[_grain];
    assert_near(econ_trade__req_unit(_k.id, _E, _grain), round(econ_price(_k.id, "grain") * _Bq.r_mult * 100) / 100, 0.011, "at the minimum: price x 1.25");
    _E.stock[_grain] = _E.mn[_grain] * 0.5;
    var _half_unit = econ_trade__req_unit(_k.id, _E, _grain);
    assert_true(_half_unit > econ_price(_k.id, "grain") * _Bq.r_mult && _half_unit < _rq.unit, "half empty: between the two");
    _E.stock[_grain] = 0;
    assert_eq(_rq.dl, clock_day_index() + 10, "deadline + 10 days");
    econ_trade_requests_town(_k.id, clock_day_index());
    assert_eq(array_length(econ_requests(_k.id)), 1, "one request per good");
    var _half = floor(_rq.qty / 2);
    var _f = econ_trade__fill(_k.id, _grain, _half, "test");
    assert_eq(_f[0], _half, "a delivery counts its units");
    assert_true(econ_trade__request(_k.id, _grain) != undefined, "and the rest stays open");
    econ_trade__fill(_k.id, _grain, 100000, "test");
    assert_true(econ_trade__request(_k.id, _grain) == undefined, "a full delivery closes it");
    _R.req[$ _k.id] = [];
    for (var _g = 0; _g < econ_good_count(); _g++) { _E.short[_g] = 1; _E.stock[_g] = 0; }
    econ_trade_requests_town(_k.id, clock_day_index());
    assert_eq(array_length(econ_requests(_k.id)), 3, "at most 3 open per town");
    if (_keepReq == undefined) variable_struct_remove(_R.req, _k.id); else _R.req[$ _k.id] = _keepReq;
    _R.stats = _keepStats;
    econt__return(_k);
    return true;
}

function econt__trade_score() {
    assert_eq(econ_trade_score_of(0, 50, 0.6), 0, "no trade, no score");
    assert_near(econ_trade_score_of(15, 50, 0.6), 50, 0.0001, "half the target value = 50");
    assert_eq(econ_trade_score_of(1000, 50, 0.6), 100, "capped at 100");
    var _E = econ_sim__new_state("t");
    _E.pop = 50;
    for (var _d = 0; _d < 7; _d++) { _E.tv = (_d < 3) ? 30 : 0; econ_trade_close_day(_E); }
    assert_near(_E.trade, round(10 * 300 / 7) / 10, 0.05, "7-day average of the daily scores");
    _E.tv = 30;
    econ_trade_close_day(_E);
    assert_near(_E.trade, round(10 * 300 / 7) / 10, 0.05, "the oldest day leaves the ring");
    return true;
}

/// Two borrowed towns on a road: A has an empty granary (a food request), B is full of grain. A's merchants plan a buying
/// trip to B, and at B the return plan loads grain for A, within A's request.
function econt__buy_trip() {
    if (!econ_trade_ensure_graph()) return true;
    var _keys = econ_route_keys();
    if (array_length(_keys) == 0) return true;
    var _edge = econ_route_by_key(_keys[0]);
    var _G = global.__ecs;
    var _R = global.__ectr;
    var _keepA = _G.towns[$ _edge.a], _keepB = _G.towns[$ _edge.b];
    var _memA = _R.mem[$ _edge.a], _memB = _R.mem[$ _edge.b];
    var _reqA = _R.req[$ _edge.a], _reqB = _R.req[$ _edge.b];
    var _A = econ_sim__new_state(_edge.a), _Bt = econ_sim__new_state(_edge.b);
    _A.init = true; _Bt.init = true;
    econ_sim__limits(_A, econt__village());
    econ_sim__limits(_Bt, econt__village());
    for (var _g = 0; _g < econ_good_count(); _g++) { _A.stock[_g] = _A.tg[_g]; _Bt.stock[_g] = _Bt.tg[_g]; }
    var _grain = econ_good_index("grain");
    _A.stock[_grain] = 0; _A.pm[_grain] = 3;                      // A: empty and dear
    _Bt.stock[_grain] = _Bt.mx[_grain]; _Bt.pm[_grain] = 0.6;     // B: full and cheap
    _G.towns[$ _edge.a] = _A;
    _G.towns[$ _edge.b] = _Bt;
    _R.mem[$ _edge.a] = {};
    _R.mem[$ _edge.b] = {};
    _R.req[$ _edge.b] = [];
    var _day = clock_day_index();
    var _qty = max(30, ceil(_A.tg[_grain]));
    _R.req[$ _edge.a] = [{ g: _grain, qty: _qty, unit: econ_trade__req_unit(_edge.a, _A, _grain), dl: _day + 10, day: _day }];
    econ_trade__remember(_edge.a, _edge.b, econ_trade_snapshot(_edge.b, _day));
    econ_trade__remember(_edge.b, _edge.a, econ_trade_snapshot(_edge.a, _day));
    var _why = "";
    var _plan = econ_trade_buy_plan(_edge.a, 100000, 40, _day);
    if (_plan == undefined) _why += "no buying trip; ";
    else {
        if (_plan.to != _edge.b) _why += "went to " + _plan.to + " not " + _edge.b + "; ";
        if (array_length(_plan.lines) == 0 || _plan.lines[0][0] != _grain) _why += "does not mean to buy grain; ";
    }
    _A.stock[_grain] = _A.mx[_grain];                             // nothing lacking: no trip
    _R.req[$ _edge.a] = [];
    if (econ_trade_buy_plan(_edge.a, 100000, 40, _day) != undefined) _why += "a buying trip without a request; ";
    _A.stock[_grain] = 0;
    _R.req[$ _edge.a] = [{ g: _grain, qty: _qty, unit: econ_trade__req_unit(_edge.a, _A, _grain), dl: _day + 10, day: _day }];
    var _back = econ_trade_plan(_edge.b, _edge.a, 100000, 40, _day, false, 0);   // as econ_trade__return plans it
    var _got = 0;
    if (_back != undefined) for (var _i = 0; _i < array_length(_back.lines); _i++) if (_back.lines[_i][0] == _grain) _got += _back.lines[_i][1];
    if (_got < 1) _why += "the return load has no grain; ";
    if (_got > _qty) _why += "more grain than the request asks; ";
    _G.towns[$ _edge.a] = _keepA;
    _G.towns[$ _edge.b] = _keepB;
    if (_memA == undefined) variable_struct_remove(_R.mem, _edge.a); else _R.mem[$ _edge.a] = _memA;
    if (_memB == undefined) variable_struct_remove(_R.mem, _edge.b); else _R.mem[$ _edge.b] = _memB;
    if (_reqA == undefined) variable_struct_remove(_R.req, _edge.a); else _R.req[$ _edge.a] = _reqA;
    if (_reqB == undefined) variable_struct_remove(_R.req, _edge.b); else _R.req[$ _edge.b] = _reqB;
    assert_true(_why == "", "a town that lacks grain sends a caravan to buy it, and brings back what it asked for: " + _why);
    return true;
}

/// "" when the texts match, else " (first difference at N: '...a...' vs '...b...')" for the selftest report.
function econt__first_diff(_a, _b) {
    if (_a == _b) return "";
    var _la = string_length(_a), _lb = string_length(_b);
    var _at = 1;
    while (_at <= min(_la, _lb) && string_copy(_a, _at, 256) == string_copy(_b, _at, 256)) _at += 256;
    while (_at <= min(_la, _lb) && string_char_at(_a, _at) == string_char_at(_b, _at)) _at += 1;
    var _from = max(1, _at - 60);
    return " (first difference at " + string(_at) + ": '" + string_copy(_a, _from, 120) + "' vs '" + string_copy(_b, _from, 120) + "')";
}

/// A caravan, a request and a memory survive save -> load -> save unchanged (no Sim agent is made).
function econt__trade_save() {
    var _snap = json_parse(json_stringify(econ_sim__save()));
    var _k = econt__borrow();
    if (_k == undefined) return true;
    var _R = global.__ectr;
    var _ids = town_ids();
    var _other = (array_length(_ids) > 1) ? _ids[1] : _k.id;
    array_push(_R.cvs, { id: 900001, home: _k.id, from: _k.id, dst: _other, to: _other, st: CaravanState.TRAVELLING, cargo: [[econ_good_index("ore"), 12, 3.5]],
        master: 77, guards: [78, 79], wagons: 1, wagon: -1, t0: 100, eta: 250, due: 0, leg: 1, chk: 0, nchk: 1, next_chk: 175,
        news: econ_trade_snapshot(_k.id, 0), value: 42, forced: false, hit: false, dead: false, iid: -1 });
    _R.req[$ _k.id] = [{ g: econ_good_index("grain"), qty: 30, unit: 1.5, dl: 12, day: 2 }];
    econ_trade__remember(_k.id, _other, econ_trade_snapshot(_other, 1));
    var _a = json_stringify(econ_sim__save());
    econ_sim__load(json_parse(_a), undefined);
    var _b = json_stringify(econ_sim__save());
    var _crew = econ_caravan_of(78);
    econ_sim__load(_snap, undefined);
    assert_true(_a == _b, "save -> load -> save is identical with a caravan, a request and a memory" + econt__first_diff(_a, _b));
    assert_eq(_crew, 900001, "the crew is known again after a load");
    assert_true(econ_caravan(900001) == undefined, "the real economy is back");
    return true;
}
