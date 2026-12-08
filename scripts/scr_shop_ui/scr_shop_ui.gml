/// scr_shop_ui (IDE folder Economy) — Step 35 shop screen (pauses the game): shop stock or buyback on the left, the
/// backpack on the right, a quantity selector below, then crowns, the shopkeeper's budget and the services. Tooltips
/// reuse the inventory comparison and add prices; Alt shows every price factor. Layout fits 640 x 360 (BODY font).
/// Docs: docs/systems/shops.md.

#macro UI_SHOP_LEFT_COLS 7
#macro UI_SHOP_LEFT_N    42
#macro UI_SHOP_BAG_COLS  10
#macro UI_SHOP_BAG_N     60
#macro UI_SHOP_W         514

/// @function ui_shop_open(shop_id)
function ui_shop_open(_id) {
    if (shop_def(_id) == undefined || actor_player_hero() == undefined) return;
    if (shop_refuses(_id)) { ui_toast(T("shop.reason.rep"), "bad", 3); return; }
    if (!shop_is_open(_id)) { ui_toast(T("shop.reason.closed"), "bad", 3); return; }
    var _old = ui_find_screen("shop");
    if (_old != undefined) ui_pop(_old);
    shop_open(_id);
    ui_push(ui_shop_screen(_id));
}

/// @function ui_shop_screen(shop_id)
/// @returns {Struct} A new screen
function ui_shop_screen(_id) {
    var _S = new UiScreen("shop", { modal: true, pauses_game: true, dim: true });
    _S.data = {
        shop: _id, mode: 0, cat: 0, side: "", pick: undefined, slot: -1, qty: 1, most: 0, dirty: true, inv_seen: -1,
        gold_seen: -1, alt: false, left_w: [], bag_w: []
    };
    _S.on_push = ui_shop__build;
    _S.on_update = ui_shop__update;
    return _S;
}

// ---- building ---------------------------------------------------------------------------------------------------

function ui_shop__slot(_parent, _side) {
    var _w = ui_slot(_parent);
    _w.data = { kind: _side, ix: -1, icon: -1, frame: -1, run: undefined, lock: false, fav: false, dur: -1, broken: false,
                red: false, ghost: -1, has: false, equip_ix: -1, pick: undefined, sel: false };
    _w.on_draw = ui_shop__draw_slot;
    _w.on_activate = ui_shop__on_slot;
    return _w;
}

function ui_shop__draw_slot(_w, _x, _y) {
    ui_inv__draw_slot(_w, _x, _y);
    if (_w.data.sel) render_rect_outline(_x, _y, _w.ww, _w.wh, ui_theme_colour("accent"), 1);
}

function ui_shop__build(_S) {
    var _M = _S.data;
    var _P = ui_box(_S.root, UiLayout.VSTACK, "panel_stone", 4, 8);
    ui_set_anchor(_P, 0.5, 0.5);
    var _hd = ui_box(_P, UiLayout.HSTACK, "", 12, 0);
    ui_label(_hd, shop_name(_M.shop), FontSize.TITLE, "title");
    ui_tabs(_hd, [T("shop.mode.buy"), T("shop.mode.sell"), T("shop.mode.buyback")], ui_shop__on_mode);
    ui_button(_hd, T("shop.ui.close"), function(_w) { ui_pop(_w.screen); });
    ui_tabs(_P, [T("inv.tab.0"), T("inv.tab.1"), T("inv.tab.2"), T("inv.tab.3"), T("inv.tab.4")], ui_shop__on_cat);

    var _body = ui_box(_P, UiLayout.HSTACK, "", 8, 0);
    var _L = ui_box(_body, UiLayout.VSTACK, "", 2, 0);
    _M.left_l = ui_label(_L, T("shop.head.stock"), FontSize.BODY, "accent");
    var _lg = ui_grid(_L, UI_SHOP_LEFT_COLS, 2, true);
    for (var _i = 0; _i < UI_SHOP_LEFT_N; _i++) array_push(_M.left_w, ui_shop__slot(_lg, "stock"));
    var _R = ui_box(_body, UiLayout.VSTACK, "", 2, 0);
    ui_label(_R, T("shop.head.bag"), FontSize.BODY, "accent");
    var _rg = ui_grid(_R, UI_SHOP_BAG_COLS, 2, true);
    for (var _k = 0; _k < UI_SHOP_BAG_N; _k++) array_push(_M.bag_w, ui_shop__slot(_rg, "bag"));

    var _D = ui_box(_P, UiLayout.VSTACK, "panel_glass", 2, 4);
    ui_set_size(_D, UI_SHOP_W, 0);
    _M.name_l = ui_label(_D, "", FontSize.BODY, "accent");
    _M.price_l = ui_label(_D, "", FontSize.BODY, "text");
    var _q = ui_box(_D, UiLayout.HSTACK, "", 4, 0);
    _M.minus_b = ui_button(_q, "-", function(_w) { ui_shop__step(_w.screen.data, -1); });
    _M.qty_l = ui_label(_q, "", FontSize.BODY, "text");
    _M.plus_b = ui_button(_q, "+", function(_w) { ui_shop__step(_w.screen.data, 1); });
    _M.max_b = ui_button(_q, T("shop.ui.max"), function(_w) { ui_shop__qty(_w.screen.data, _w.screen.data.most); });
    _M.do_b = ui_button(_q, T("shop.ui.buy"), ui_shop__on_do);
    _M.why_l = ui_label(_q, "", FontSize.BODY, "bad");

    var _f = ui_box(_P, UiLayout.HSTACK, "", 8, 0);
    _M.gold_l = ui_label(_f, "", FontSize.BODY, "text");
    _M.budget_l = ui_label(_f, "", FontSize.BODY, "muted");
    _M.budget_bar = ui_bar(_f, "xp", 0, false, 60);
    ui_button(_f, T("shop.ui.junk"), ui_shop__on_junk);
    if (shop_has_service(_M.shop, "repair")) ui_button(_f, T("shop.ui.repair"), function(_w) { ui_shop_repair_open(_w.screen.data.shop); });
    if (shop_has_service(_M.shop, "storage")) ui_button(_f, T("shop.ui.storage"), function(_w) { ui_inv_open(shop_stash(_w.screen.data.shop)); });
    ui_shop__refresh(_S);
}

// ---- refresh ----------------------------------------------------------------------------------------------------

/// Rebuilds only after a change (inventory, crowns, selection, Alt).
function ui_shop__update(_S, _dt) {
    var _M = _S.data;
    if (actor_player_hero() == undefined) { ui_pop(_S); return; }
    if (ui_top() != _S) return;
    var _alt = keyboard_check(vk_alt);
    if (_alt != _M.alt) {
        _M.alt = _alt;
        _M.dirty = true;
        global.__ui.tooltip.shown = false;      // rebuild the visible tooltip with / without the breakdown
    }
    if (_M.dirty || _M.inv_seen != inv_version() || _M.gold_seen != econ_gold()) ui_shop__refresh(_S);
}

/// Price lines under the inventory tooltip.
function ui_shop__tooltip(_M, _s, _side, _price) {
    var _out = ui_inv_tooltip(_s, !_M.alt);
    if (_side == "bag") {
        var _why = shop_sell_reason(_M.shop, _s);
        _out += "\n" + ((_why == "") ? ui_inv__tag("title", T("shop.tip.sell", { n: shop_payout(_s, shop_def(_M.shop), _s.count, shop_rep(_M.shop)) }))
                                      : ui_inv__tag("bad", T("shop.reason." + _why)));
    } else _out += "\n" + ui_inv__tag("title", T("shop.tip.buy", { n: _price }));
    if (!_M.alt) return _out + "\n" + ui_inv__tag("muted", T("shop.tip.hint"));
    var _f = shop_price_factors(_s, shop_def(_M.shop), shop_rep(_M.shop));
    static _keys = ["base", "rarity", "condition", "region", "prosperity", "reputation", "haggle"];
    for (var _i = 0; _i < array_length(_keys); _i++) {
        _out += "\n" + ui_inv__tag("muted", T("shop.tip." + _keys[_i], { n: string_format(_f[$ _keys[_i]], 1, 2) }));
    }
    return _out;
}

/// Fills one slot widget (undefined stack = empty).
function ui_shop__fill(_M, _w, _s, _ref, _ix, _count, _price) {
    ui_inv__fill(_M, _w, _s);
    var _d = _w.data;
    _d.pick = _ref;
    _d.ix = _ix;
    _d.sel = false;
    if (_s == undefined) { _w.tooltip = ""; return; }
    _d.run = (_count > 1) ? ui_text_run(string(_count), FontSize.BODY) : undefined;
    _d.sel = (_M.side == _d.kind) && ((_d.kind == "bag") ? (_M.slot == _ix) : (_M.pick == _ref));
    _w.tooltip = ui_shop__tooltip(_M, _s, _d.kind, _price);
}

function ui_shop__refresh(_S) {
    var _M = _S.data;
    _M.dirty = false;
    _M.inv_seen = inv_version();
    _M.gold_seen = econ_gold();
    var _st = shop_state(_M.shop);
    var _def = shop_def(_M.shop);
    var _rep = shop_rep(_M.shop);
    var _bag = inv_backpack();
    // drop a selection that no longer exists
    if (_M.side == "bag" && inv_get(_bag, _M.slot) != _M.pick) _M.side = "";
    if (_M.side == "buyback" && !array_contains(_st.buyback, _M.pick)) _M.side = "";
    if (_M.side == "stock" && (_M.pick.n <= 0 || !array_contains(shop_lines(_M.shop), _M.pick))) _M.side = "";

    // left pane: stock, or what was sold (newest first)
    var _bb = (_M.mode == 2);
    ui_widget_set_text(_M.left_l, T(_bb ? "shop.head.buyback" : "shop.head.stock"));
    var _list = [];
    var _src = _bb ? _st.buyback : shop_lines(_M.shop);
    for (var _i = 0; _i < array_length(_src); _i++) {
        var _e = _bb ? _src[array_length(_src) - 1 - _i] : _src[_i];
        if (_M.cat == 0 || ui_inv_tab_of(_e.s) == _M.cat) array_push(_list, _e);
    }
    for (var _k = 0; _k < UI_SHOP_LEFT_N; _k++) {
        var _w = _M.left_w[_k];
        _w.data.kind = _bb ? "buyback" : "stock";
        if (_k >= array_length(_list)) { ui_shop__fill(_M, _w, undefined, undefined, -1, 0, 0); continue; }
        var _entry = _list[_k];
        var _count = _bb ? _entry.s.count : _entry.n;
        var _price = _bb ? _entry.price : shop_price(_entry.s, _def, _rep);
        ui_shop__fill(_M, _w, _entry.s, _entry, _k, _count, _price);
    }

    // right pane: the backpack (a category compacts the matching items to the front)
    var _shown = 0;
    for (var _b = 0; _b < _bag.capacity && _shown < UI_SHOP_BAG_N; _b++) {
        var _s = _bag.slots[_b];
        if (_M.cat != 0 && (_s == undefined || ui_inv_tab_of(_s) != _M.cat)) continue;
        ui_shop__fill(_M, _M.bag_w[_shown], _s, _s, _b, (_s == undefined) ? 0 : _s.count, 0);
        _shown += 1;
    }
    for (var _r = 0; _r < UI_SHOP_BAG_N; _r++) {
        if (_r >= _shown) ui_shop__fill(_M, _M.bag_w[_r], undefined, undefined, -1, 0, 0);
        ui_widget_set_shown(_M.bag_w[_r], _r < _bag.capacity);
    }

    ui_widget_set_text(_M.gold_l, T("shop.ui.crowns", { n: econ_gold() }));
    ui_widget_set_text(_M.budget_l, T("shop.ui.budget", { n: _st.budget, max: shop_budget_max(_def) }));
    ui_bar_set(_M.budget_bar, _st.budget / max(1, shop_budget_max(_def)));
    ui_shop__refresh_detail(_M);
}

/// Name, unit price, total, balance after and the reason when the button is off.
function ui_shop__refresh_detail(_M) {
    var _has = (_M.side != "");
    var _name = T("shop.ui.pick"), _price = "", _why = "", _verb = "shop.ui.buy";
    var _can = false;
    _M.most = 0;
    if (_has) {
        var _def = shop_def(_M.shop);
        var _total = 0, _after = 0;
        var _stack = (_M.side == "bag") ? _M.pick : _M.pick.s;
        _name = ui_inv__esc(item_name(_stack));
        if (_M.side == "stock") {
            var _q = shop_buy_max(_M.shop, _M.pick);
            _M.most = _q.most;
            _M.qty = clamp(_M.qty, 1, max(1, _M.most));
            var _unit = shop_price(_stack, _def, shop_rep(_M.shop));
            _total = _unit * _M.qty;
            _after = econ_gold() - _total;
            _can = (_q.most > 0);
            if (!_can) _why = T("shop.reason." + _q.reason);
            _price = T("shop.ui.unit", { price: _unit });
        } else if (_M.side == "bag") {
            _verb = "shop.ui.sell";
            var _qs = shop_sell_max(_M.shop, _M.slot);
            _M.most = _qs.most;
            _M.qty = clamp(_M.qty, 1, max(1, _M.most));
            var _quote = shop_sell_quote(_M.shop, _M.slot, _M.qty);
            _total = _quote.pay;
            _after = econ_gold() + _total;
            _can = (_qs.most > 0);
            if (_qs.reason != "") _why = T("shop.reason." + _qs.reason);
            else if (_quote.short) _why = T("shop.ui.short", { n: _quote.pay, full: _quote.full });
            _price = T("shop.ui.unit", { price: _quote.full div max(1, _M.qty) });
        } else {
            _verb = "shop.ui.buyback";
            _M.qty = _stack.count;
            _M.most = _stack.count;
            _total = _M.pick.price;
            _after = econ_gold() - _total;
            if (!econ_can_afford(_total)) _why = T("shop.reason.crowns");
            else if (shop_space_for(inv_backpack(), _stack) < _stack.count) _why = T("shop.reason.space");
            _can = (_why == "");
        }
        _price += ((_price == "") ? "" : "    ") + T("shop.ui.total", { total: _total });
        if (_can) _price += "    " + T("shop.ui.after", { n: _after });
    }
    ui_widget_set_text(_M.name_l, _name);
    ui_widget_set_text(_M.price_l, _price);
    ui_widget_set_text(_M.qty_l, _has ? T("shop.ui.qty", { n: _M.qty }) : "");
    ui_widget_set_text(_M.why_l, _why);
    ui_widget_set_text(_M.do_b, T(_verb));
    ui_widget_set_enabled(_M.do_b, _can);
    var _step = _can && _M.side != "buyback";
    ui_widget_set_enabled(_M.minus_b, _step && _M.qty > 1);
    ui_widget_set_enabled(_M.plus_b, _step && _M.qty < _M.most);
    ui_widget_set_enabled(_M.max_b, _step && _M.qty < _M.most);
}

// ---- actions ----------------------------------------------------------------------------------------------------

function ui_shop__qty(_M, _n) {
    _M.qty = clamp(_n, 1, max(1, _M.most));
    _M.dirty = true;
}

/// - / + (Shift moves ten at a time).
function ui_shop__step(_M, _dir) {
    ui_shop__qty(_M, _M.qty + _dir * (keyboard_check(vk_shift) ? 10 : 1));
}

function ui_shop__on_slot(_w) {
    var _M = _w.screen.data;
    var _d = _w.data;
    if (!_d.has) return;
    _M.side = _d.kind;
    _M.pick = _d.pick;
    _M.slot = _d.ix;
    _M.qty = 1;
    _M.dirty = true;
}

function ui_shop__on_mode(_w, _ix) {
    var _M = _w.screen.data;
    _M.mode = _ix;
    _M.side = "";
    _M.dirty = true;
}

function ui_shop__on_cat(_w, _ix) {
    var _M = _w.screen.data;
    _M.cat = _ix;
    _M.side = "";
    _M.dirty = true;
}

function ui_shop__on_do(_w) {
    var _M = _w.screen.data;
    var _why = "";
    if (_M.side == "stock") _why = shop_buy(_M.shop, _M.pick, _M.qty);
    else if (_M.side == "bag") {
        var _quote = shop_sell_quote(_M.shop, _M.slot, _M.qty);
        _why = shop_sell(_M.shop, _M.slot, _M.qty);
        if (_why == "") ui_toast(T(_quote.short ? "shop.ui.short_paid" : "shop.ui.sold", { n: _quote.pay }), _quote.short ? "warn" : "good", 3);
    } else if (_M.side == "buyback") _why = shop_buyback(_M.shop, array_get_index(shop_state(_M.shop).buyback, _M.pick));
    if (_why != "") ui_toast(T("shop.reason." + _why), "warn", 3);
    _M.qty = 1;
    _M.dirty = true;
}

function ui_shop__on_junk(_w) {
    var _S = _w.screen;
    var _M = _S.data;
    var _plan = shop_junk_plan(_M.shop);
    if (array_length(_plan.rows) == 0) { ui_toast(T("shop.ui.junk_none"), "text", 3); return; }
    var _body = T("shop.ui.junk_ask", { n: _plan.units, total: _plan.total });
    if (_plan.left_out > 0) _body += "\n" + T("shop.ui.junk_left", { n: _plan.left_out });
    ui_legion_confirm(T("shop.ui.junk"), _body, [T("shop.ui.yes"), T("shop.ui.no")], method({ S: _S }, function(_choice) {
        if (_choice != 0) return;
        ui_toast(T("shop.ui.sold", { n: shop_junk_sell(S.data.shop) }), "good", 3);
        S.data.dirty = true;
    }));
}

// =====================================================================================
// Repair service
// =====================================================================================

/// @function ui_shop_repair_open(shop_id)
/// @description Damaged items, worn and carried, with the price of a full repair.
function ui_shop_repair_open(_id) {
    var _S = new UiScreen("shop_repair", { modal: true, transparent: true, dim: true });
    _S.data = { shop: _id, items: [], list: undefined, repair_b: undefined, gold_l: undefined, seen: -1 };
    _S.on_push = function(_s) {
        var _P = ui_box(_s.root, UiLayout.VSTACK, "panel_stone", 6, 10);
        ui_set_anchor(_P, 0.5, 0.5);
        ui_label(_P, T("shop.ui.repair_title"), FontSize.TITLE, "title");
        _s.data.list = ui_list(_P, [], undefined);
        ui_set_size(_s.data.list, 340, 150);
        _s.data.gold_l = ui_label(_P, "", FontSize.BODY, "text");
        var _row = ui_box(_P, UiLayout.HSTACK, "", 8, 0);
        _s.data.repair_b = ui_button(_row, T("shop.ui.repair"), ui_shop__on_repair);
        ui_button(_row, T("shop.ui.close"), function(_w) { ui_pop(_w.screen); });
        ui_shop__repair_refresh(_s.data);
    };
    _S.on_update = function(_s, _dt) {
        if (_s.data.seen != inv_version()) ui_shop__repair_refresh(_s.data);
    };
    ui_push(_S);
}

function ui_shop__repair_add(_M, _rows, _s) {
    if (_s == undefined) return;
    var _cost = shop_repair_cost(_s, shop_def(_M.shop), shop_rep(_M.shop));
    if (_cost <= 0) return;
    array_push(_M.items, _s);
    array_push(_rows, T("shop.ui.repair_row", { name: ui_inv__esc(item_name(_s)), dur: round(_s.dur),
        max: item_def(_s.def_id).dur_max, cost: _cost }));
}

function ui_shop__repair_refresh(_M) {
    _M.seen = inv_version();
    _M.items = [];
    var _rows = [];
    for (var _e = 0; _e < EQUIP_N; _e++) ui_shop__repair_add(_M, _rows, equip_get(_e));
    var _c = inv_backpack();
    for (var _i = 0; _i < _c.capacity; _i++) ui_shop__repair_add(_M, _rows, _c.slots[_i]);
    ui_widget_set_enabled(_M.repair_b, array_length(_rows) > 0);
    if (array_length(_rows) == 0) array_push(_rows, T("shop.ui.repair_none"));
    ui_list_set_items(_M.list, _rows);
    ui_widget_set_text(_M.gold_l, T("shop.ui.crowns", { n: econ_gold() }));
}

function ui_shop__on_repair(_w) {
    var _M = _w.screen.data;
    var _i = _M.list.sel;
    if (_i < 0 || _i >= array_length(_M.items)) return;
    var _s = _M.items[_i];
    var _why = shop_repair(_M.shop, _s);
    if (_why == "") ui_toast(T("shop.ui.repaired", { name: item_name(_s) }), "good", 3);
    else ui_toast(T("shop.reason." + _why), "warn", 3);
}
