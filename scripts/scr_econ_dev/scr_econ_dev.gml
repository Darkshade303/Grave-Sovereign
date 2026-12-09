// scr_econ_dev (IDE folder Debug) — Step 50 part A console (`econ ...`) and the `econ.*` selftests. Tests that need a town
// borrow a real town id and put the economy back afterwards.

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
    con_register("econ simulate", "econ simulate <days>: simrun alias (stockpiles, prices, CPI, shortages are in the metrics)", econ_dev__cmd_sim,
        [{ name: "days", type: "int", optional: true, def: 200 }]);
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
    if (_why != "") con_error(_why); else con_ok("simulating " + string(_a.days) + " days (no caravans yet: background trade stands in). Metrics: econ cpi, econ money supply, econ goods in shortage, econ unfed %, econ price extreme");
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
