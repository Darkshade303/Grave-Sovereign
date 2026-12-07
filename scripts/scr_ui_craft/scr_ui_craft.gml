/// scr_ui_craft (IDE folder UI) — Step 34 part B: the station screen and the recipe book (action `recipe_book`, N).
/// The recipe book pauses the game; at a station the game runs, so items finish while you watch (the screen closes
/// if you are hurt). Tabs: Recipes (filter, search, list | needs, ingredients with a choice per slot, quantity, Craft),
/// and at a station also Queue (jobs, Wait until done, tray) and, at a workbench or anvil, Repair / Salvage.
/// Layout fits 640 x 360 (BODY font). Docs: docs/systems/crafting.md.

#macro UI_CRAFT_LIST_W  196
#macro UI_CRAFT_LIST_H  214
#macro UI_CRAFT_DET_W   372
#macro UI_CRAFT_PANE_H  264
#macro UI_CRAFT_INPUTS  4
#macro UI_CRAFT_BUSY    24
#macro UI_CRAFT_TRAY    12

/// @function ui_craft_open(station)
/// @param {Struct} [_st] Station record, or undefined for the recipe book
function ui_craft_open(_st = undefined) {
    if (actor_player_hero() == undefined) return;
    var _old = ui_find_screen("craft");
    if (_old != undefined) ui_pop(_old);
    ui_push(ui_craft_screen((_st == undefined) ? "" : _st.key));
}

/// @function ui_craft_toggle()
/// @description N: opens the recipe book over PLAYING, or closes the crafting screen.
function ui_craft_toggle() {
    var _S = ui_find_screen("craft");
    if (_S != undefined) { ui_pop(_S); return; }
    if (ui_top() == undefined) ui_craft_open();
}

/// @function ui_craft_screen(station_key)
/// @returns {Struct} A new screen ("" = recipe book without a station)
function ui_craft_screen(_key) {
    var _S = new UiScreen("craft", { modal: true, pauses_game: (_key == ""), dim: true });
    _S.data = {
        key: _key, tab: 0, filter: 1, search: "", sel: "", qty: 1, choices: array_create(UI_CRAFT_INPUTS, ""),
        ids: [], filters: ui_craft_filters(), ui_ver: 0, ui_seen: -1, inv_seen: -1, time_seen: -1,
        repair_list: [], salvage_list: [], hp: -1
    };
    _S.on_push = ui_craft__build;
    _S.on_update = ui_craft__update;
    return _S;
}

/// @function ui_craft_filters()
/// @returns {Array<String>} "now", "all", then every recipe category
function ui_craft_filters() {
    var _out = ["now", "all"];
    var _ids = data_ids("recipes");
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _c = craft_recipe(_ids[_i]).category;
        if (!array_contains(_out, _c)) array_push(_out, _c);
    }
    return _out;
}

function ui_craft__station(_M) {
    return (_M.key == "") ? undefined : craft_station_find(_M.key);
}

/// @function ui_craft_visible(filter, search, station, out)
/// @description Recipe ids for the list: known first, then locked ones (not under "now"). A station shows its own.
function ui_craft_visible(_filter, _search, _st, _out) {
    array_resize(_out, 0);
    var _ids = data_ids("recipes");
    var _find = string_lower(_search);
    for (var _pass = 0; _pass < 2; _pass++) {
        for (var _i = 0; _i < array_length(_ids); _i++) {
            var _id = _ids[_i];
            var _r = craft_recipe(_id);
            var _known = craft_known(_id);
            if (_known != (_pass == 0)) continue;
            if (_st != undefined && _r.station.type != _st.type) continue;
            if (_filter == "now") { if (!_known || craft_max(_id) < 1 || !ui_craft__skill_ok(_r)) continue; }
            else if (_filter != "all" && _r.category != _filter) continue;
            if (_find != "" && (!_known || string_pos(_find, string_lower(craft_recipe_name(_id))) == 0)) continue;
            array_push(_out, _id);
        }
    }
}

function ui_craft__skill_ok(_r) {
    var _sk = _r[$ "skill"];
    return !is_struct(_sk) || stats_skill_level(_sk.id) >= _sk.min_level;
}

/// @function ui_craft_hint(recipe_id)
/// @returns {String} How a locked recipe is unlocked
function ui_craft_hint(_id) {
    var _u = craft_recipe(_id).unlock;
    if (_u.type == "skill") return T("craft.hint.skill", { skill: T("craft.skill." + _u.skill), n: _u.level });
    return T("craft.hint." + _u.type);
}

/// @function ui_craft_quality_chance(recipe, skill, tier, quality)
/// @description Chance in percent of rolling at least `quality` (normal distribution around the score).
/// @returns {Real}
function ui_craft_quality_chance(_r, _skill, _tier, _at_least) {
    var _sk = _r[$ "skill"];
    var _rl = is_struct(_sk) ? _sk.min_level : 0;
    var _mean = craft_quality_score(is_struct(_sk) ? _skill : 0, _rl, _tier, _r.station.min_tier, 0, 0);
    var _cut = data_bal("craft.quality." + _at_least, 60);
    var _z = (_cut - _mean) / max(0.001, data_bal("craft.quality.sd", 12));
    // logistic approximation of the normal tail, good to about 1 point
    return 100 / (1 + exp(1.702 * _z));
}

/// Short name of a loot table or recipe a thing comes from.
function ui_craft__source_name(_src) {
    if (_src.kind == "recipe") return T("craft.source.craft");
    var _id = _src.id;
    if (string_pos("mon_", _id) == 1) {
        var _key = "craft.source.mon." + string_delete(_id, 1, 4);
        return data_text_has(_key) ? T(_key) : string_replace_all(string_delete(_id, 1, 4), "_", " ");
    }
    if (string_pos("chest_", _id) == 1) return T("craft.source.chest");
    if (string_pos("break_", _id) == 1) return T("craft.source.break");
    return T("craft.source.treasure");
}

/// "From: chests, zombie" for one input (up to 3 different names).
function ui_craft__source_text(_in) {
    var _list = craft_sources(_in, 12);
    var _names = [];
    for (var _i = 0; _i < array_length(_list) && array_length(_names) < 3; _i++) {
        var _n = ui_craft__source_name(_list[_i]);
        if (!array_contains(_names, _n)) array_push(_names, _n);
    }
    var _out = "";
    for (var _k = 0; _k < array_length(_names); _k++) _out += ((_k > 0) ? ", " : "") + _names[_k];
    return T("craft.ui.from", { list: _out });
}

// ---- building ---------------------------------------------------------------------------------------------------

function ui_craft__build(_S) {
    var _M = _S.data;
    var _st = ui_craft__station(_M);
    var _P = ui_box(_S.root, UiLayout.VSTACK, "panel_stone", 5, 8);
    ui_set_anchor(_P, 0.5, 0.5);
    var _hd = ui_box(_P, UiLayout.HSTACK, "", 12, 0);
    var _title = (_st == undefined) ? T("craft.ui.book") : T("craft.ui.station", { name: T("craft.station." + _st.type), n: _st.tier });
    ui_label(_hd, _title, FontSize.TITLE, "title");
    var _tabs = [T("craft.ui.tab_recipes")];
    var _service = false;
    if (_st != undefined) {
        array_push(_tabs, T("craft.ui.tab_queue"));
        var _row = data_row("stations", _st.type);
        _service = _row.repair || _row.salvage;
        if (_service) array_push(_tabs, T("craft.ui.tab_service"));
    }
    _M.tabs = ui_tabs(_hd, _tabs, ui_craft__on_tab);
    ui_button(_hd, T("craft.ui.close"), function(_w) { ui_pop(_w.screen); });

    // ---------------- recipes
    _M.pane_recipes = ui_box(_P, UiLayout.HSTACK, "", 6, 0);
    var _L = ui_box(_M.pane_recipes, UiLayout.VSTACK, "", 3, 0);
    _M.filter_b = ui_button(_L, "", ui_craft__on_filter);
    ui_set_size(_M.filter_b, UI_CRAFT_LIST_W, 0);
    _M.search_i = ui_input(_L, "", 16, T("craft.ui.search"), UI_CRAFT_LIST_W);
    _M.search_i.on_change = function(_w, _t) {
        var _m = _w.screen.data;
        _m.search = _t;
        _m.ui_ver += 1;
    };
    _M.list = ui_list(_L, [], undefined);
    ui_set_size(_M.list, UI_CRAFT_LIST_W, UI_CRAFT_LIST_H);
    _M.list.on_change = ui_craft__on_pick;

    var _D = ui_box(_M.pane_recipes, UiLayout.VSTACK, "panel_glass", 2, 6);
    ui_set_size(_D, UI_CRAFT_DET_W, UI_CRAFT_PANE_H);
    var _top = ui_box(_D, UiLayout.HSTACK, "", 6, 0);
    _M.out_icon = ui_icon_w(_top, -1, 24, "");
    var _names = ui_box(_top, UiLayout.VSTACK, "", 1, 0);
    _M.name_l = ui_label(_names, "", FontSize.BODY, "accent");
    var _catrow = ui_box(_names, UiLayout.HSTACK, "", 4, 0);
    _M.cat_icon = ui_icon_w(_catrow, -1, 12, "");
    _M.cat_l = ui_label(_catrow, "", FontSize.BODY, "muted");
    _M.need_l = ui_label(_D, "", FontSize.BODY, "text", UI_CRAFT_DET_W - 14);
    _M.time_l = ui_label(_D, "", FontSize.BODY, "text", UI_CRAFT_DET_W - 14);
    _M.qual_l = ui_label(_D, "", FontSize.BODY, "muted", UI_CRAFT_DET_W - 14);
    _M.in_b = array_create(UI_CRAFT_INPUTS, undefined);
    _M.in_l = array_create(UI_CRAFT_INPUTS, undefined);
    for (var _i = 0; _i < UI_CRAFT_INPUTS; _i++) {
        var _b = ui_button(_D, "", ui_craft__on_input);
        ui_set_size(_b, UI_CRAFT_DET_W - 14, 0);
        _b.data = _i;
        _M.in_b[_i] = _b;
        _M.in_l[_i] = ui_label(_D, "", FontSize.BODY, "muted");
    }
    var _q = ui_box(_D, UiLayout.HSTACK, "", 4, 0);
    _M.minus_b = ui_button(_q, "-", function(_w) { ui_craft__qty(_w.screen.data, _w.screen.data.qty - 1); });
    _M.qty_l = ui_label(_q, "", FontSize.BODY, "text");
    _M.plus_b = ui_button(_q, "+", function(_w) { ui_craft__qty(_w.screen.data, _w.screen.data.qty + 1); });
    _M.max_b = ui_button(_q, T("craft.ui.max"), function(_w) { ui_craft__qty(_w.screen.data, craft_max(_w.screen.data.sel, _w.screen.data.choices)); });
    _M.craft_b = ui_button(_q, T("craft.ui.craft"), ui_craft__on_craft);
    _M.why_l = ui_label(_D, "", FontSize.BODY, "bad", UI_CRAFT_DET_W - 14);

    // ---------------- queue + tray
    if (_st != undefined) {
        _M.pane_queue = ui_box(_P, UiLayout.VSTACK, "", 4, 0);
        ui_set_size(_M.pane_queue, UI_CRAFT_LIST_W + UI_CRAFT_DET_W + 6, UI_CRAFT_PANE_H);
        ui_label(_M.pane_queue, T("craft.ui.busy"), FontSize.BODY, "accent");
        var _busy = ui_grid(_M.pane_queue, 12, 2, true);
        _M.busy = array_create(UI_CRAFT_BUSY, undefined);
        for (var _j = 0; _j < UI_CRAFT_BUSY; _j++) {
            var _slot = ui_slot(_busy);
            _slot.data = { unit: undefined, first: false };
            _slot.on_activate = ui_craft__on_busy;
            _slot.on_draw = ui_craft__draw_busy;
            _M.busy[_j] = _slot;
        }
        _M.status_l = ui_label(_M.pane_queue, "", FontSize.BODY, "muted", UI_CRAFT_LIST_W + UI_CRAFT_DET_W - 8);
        _M.wait_b = ui_button(_M.pane_queue, T("craft.ui.wait"), ui_craft__on_wait);
        ui_divider(_M.pane_queue);
        ui_label(_M.pane_queue, T("craft.ui.tray"), FontSize.BODY, "accent");
        var _grid = ui_grid(_M.pane_queue, 12, 2, true);
        _M.tray = array_create(UI_CRAFT_TRAY, undefined);
        for (var _t = 0; _t < UI_CRAFT_TRAY; _t++) {
            var _out = ui_slot(_grid);
            _out.data = _t;
            _out.on_activate = ui_craft__on_take;
            _M.tray[_t] = _out;
        }
        _M.collect_b = ui_button(_M.pane_queue, T("craft.ui.collect"), ui_craft__on_collect);
    }

    // ---------------- repair / salvage
    if (_service) {
        _M.pane_service = ui_box(_P, UiLayout.HSTACK, "", 6, 0);
        var _rc = ui_box(_M.pane_service, UiLayout.VSTACK, "", 3, 0);
        ui_label(_rc, T("craft.ui.repair"), FontSize.BODY, "accent");
        _M.repair_w = ui_list(_rc, [], undefined);
        ui_set_size(_M.repair_w, 284, UI_CRAFT_PANE_H - 36);
        _M.repair_b = ui_button(_rc, T("craft.ui.repair"), ui_craft__on_repair);
        var _sc = ui_box(_M.pane_service, UiLayout.VSTACK, "", 3, 0);
        ui_label(_sc, T("craft.ui.salvage"), FontSize.BODY, "accent");
        _M.salvage_w = ui_list(_sc, [], undefined);
        ui_set_size(_M.salvage_w, 284, UI_CRAFT_PANE_H - 36);
        _M.salvage_b = ui_button(_sc, T("craft.ui.salvage"), ui_craft__on_salvage);
    }
    ui_craft__show_tab(_M);
    ui_craft__refresh(_S);
}

function ui_craft__show_tab(_M) {
    ui_widget_set_shown(_M.pane_recipes, _M.tab == 0);
    if (_M[$ "pane_queue"] != undefined) ui_widget_set_shown(_M.pane_queue, _M.tab == 1);
    if (_M[$ "pane_service"] != undefined) ui_widget_set_shown(_M.pane_service, _M.tab == 2);
}

// ---- refresh ----------------------------------------------------------------------------------------------------

/// Refreshes when the inventory, the screen's own state or the game minute changed.
function ui_craft__update(_S, _dt) {
    var _M = _S.data;
    var _h = actor_player_hero();
    if (_h == undefined || (_M.key != "" && ui_craft__station(_M) == undefined)) { ui_pop(_S); return; }
    if (_M.key != "") {
        var _hp = actor_get_hp(_h);
        if (_hp < _M.hp - 0.5) { ui_pop(_S); return; }          // attacked: back to the fight
        _M.hp = _hp;
    }
    if (_M.inv_seen != inv_version() || _M.ui_seen != _M.ui_ver) { ui_craft__refresh(_S); return; }
    if (_M.key != "" && _M.time_seen != clock_total()) {
        ui_craft__refresh_queue(_M);
        if (_M.inv_seen != inv_version()) ui_craft__refresh(_S);    // something finished
    }
}

function ui_craft__refresh(_S) {
    var _M = _S.data;
    if (_M.key != "") ui_craft__refresh_queue(_M);
    _M.inv_seen = inv_version();
    _M.ui_seen = _M.ui_ver;
    var _st = ui_craft__station(_M);
    var _filter = _M.filters[_M.filter];
    ui_widget_set_text(_M.filter_b, T("craft.ui.filter", { name: T("craft.cat." + _filter) }));
    ui_craft_visible(_filter, _M.search, _st, _M.ids);
    var _items = [];
    for (var _i = 0; _i < array_length(_M.ids); _i++) {
        var _id = _M.ids[_i];
        if (craft_known(_id)) array_push(_items, craft_recipe_name(_id) + "  (" + string(craft_max(_id)) + ")");
        else array_push(_items, "[c=muted]??? " + ui_craft_hint(_id) + "[/c]");
    }
    if (!array_contains(_M.ids, _M.sel)) {
        _M.sel = (array_length(_M.ids) > 0) ? _M.ids[0] : "";
        _M.qty = 1;
        _M.choices = array_create(UI_CRAFT_INPUTS, "");
    }
    _M.list.sel = max(0, array_get_index(_M.ids, _M.sel));
    ui_list_set_items(_M.list, _items);
    ui_craft__refresh_detail(_M, _st);
    if (_M[$ "pane_service"] != undefined) ui_craft__refresh_service(_M);
}

/// Text in red when a need is not met.
function ui_craft__need(_ok, _text) {
    return _ok ? _text : "[c=bad]" + _text + "[/c]";
}

function ui_craft__refresh_detail(_M, _st) {
    var _has = (_M.sel != "");
    var _known = _has && craft_known(_M.sel);
    var _r = _has ? craft_recipe(_M.sel) : undefined;
    for (var _i = 0; _i < UI_CRAFT_INPUTS; _i++) {
        var _show = _known && _i < array_length(_r.inputs);
        ui_widget_set_shown(_M.in_b[_i], _show);
        ui_widget_set_shown(_M.in_l[_i], _show);
        if (!_show) continue;
        var _in = _r.inputs[_i];
        var _choice = _M.choices[_i];
        var _tag = _in[$ "tag"];
        var _what = (_tag == undefined) ? item_def_name(_in.item)
            : T("craft.ui.any", { tag: T("craft.tag." + _tag), pick: (_choice == "") ? T("craft.ui.auto") : item_def_name(_choice) });
        var _have = (_choice == "") ? craft_have(_in) : inv_count_def(inv_backpack(), _choice);
        var _need = _in.count * _M.qty;
        ui_widget_set_text(_M.in_b[_i], ui_craft__need(_have >= _need, _what + "   " + string(_have) + " / " + string(_need)));
        ui_widget_set_enabled(_M.in_b[_i], _tag != undefined);
        ui_widget_set_text(_M.in_l[_i], ui_craft__source_text(_in));
    }
    if (!_has) {
        _M.out_icon.icon = -1;
        _M.cat_icon.icon = -1;
        ui_widget_set_text(_M.name_l, T("craft.ui.none"));
        ui_widget_set_text(_M.cat_l, "");
        ui_widget_set_text(_M.need_l, "");
        ui_widget_set_text(_M.time_l, "");
        ui_widget_set_text(_M.qual_l, "");
        ui_widget_set_text(_M.qty_l, "");
        ui_widget_set_text(_M.why_l, "");
        ui_widget_set_enabled(_M.craft_b, false);
        return;
    }
    var _def = item_def(_r.outputs[0].item);
    _M.out_icon.icon = asset_frame("icons/item/" + _def.icon);
    _M.out_icon.col = _known ? "" : "shadow";                    // locked recipes are silhouettes
    _M.cat_icon.icon = asset_frame("status/craft_cat/" + _r.category);
    ui_widget_set_text(_M.name_l, _known ? craft_recipe_name(_M.sel) : T("craft.ui.locked"));
    ui_widget_set_text(_M.cat_l, T("craft.cat." + _r.category));
    var _station_ok = _st != undefined && _st.type == _r.station.type && _st.tier >= _r.station.min_tier;
    var _needs = ui_craft__need(_station_ok, T("craft.ui.need_station", { name: T("craft.station." + _r.station.type), n: _r.station.min_tier }));
    var _sk = _r[$ "skill"];
    var _level = 0;
    if (is_struct(_sk)) {
        _level = stats_skill_level(_sk.id);
        _needs += "\n" + ui_craft__need(_level >= _sk.min_level,
            T("craft.ui.need_skill", { skill: T("craft.skill." + _sk.id), n: _sk.min_level, have: _level }));
    }
    ui_widget_set_text(_M.need_l, _known ? _needs : ui_craft_hint(_M.sel));
    var _tier = _station_ok ? _st.tier : _r.station.min_tier;
    var _minutes = _r.time_min * _M.qty / (_station_ok ? craft_station_speed(_st) : 1);
    ui_widget_set_text(_M.time_l, _known ? T("craft.ui.time", { n: ceil(_minutes) }) : "");
    var _quality = _known && (_r.outputs[0][$ "quality"] ?? false);
    ui_widget_set_text(_M.qual_l, _quality ? T("craft.ui.quality", {
        fine: round(ui_craft_quality_chance(_r, _level, _tier, "fine")),
        superior: round(ui_craft_quality_chance(_r, _level, _tier, "superior")) }) : "");
    ui_widget_set_text(_M.qty_l, _known ? T("craft.ui.qty", { n: _M.qty }) : "");
    var _why = craft_check(_M.sel, _st, _M.qty, _M.choices);
    ui_widget_set_enabled(_M.craft_b, _why == "");
    ui_widget_set_enabled(_M.minus_b, _known && _M.qty > 1);
    ui_widget_set_enabled(_M.plus_b, _known && _M.qty < data_bal("craft.bulk_max", 99));
    ui_widget_set_enabled(_M.max_b, _known);
    ui_widget_set_text(_M.why_l, (_why == "" || !_known) ? "" : ((_why == "station" && _st == undefined) ? T("craft.ui.visit") : T("craft.reason." + _why)));
}

function ui_craft__refresh_queue(_M) {
    var _st = ui_craft__station(_M);
    if (_st == undefined) return;
    _M.time_seen = clock_total();
    craft_sync(_st);
    // in progress: one slot per item, in the order they will be made
    var _used = 0, _more = 0, _next_min = 0, _all_min = 0;
    for (var _q = 0; _q < array_length(_st.queue); _q++) {
        var _job = _st.queue[_q];
        var _icon = ui_craft__job_icon(_job);
        var _name = (_job.kind == "salvage") ? T("craft.ui.salvage") : craft_recipe_name(_job.recipe);
        _all_min = max(0, ceil(craft_job_finish(_job) - clock_total()));
        for (var _u = 0; _u < array_length(_job.units); _u++) {
            if (_used >= UI_CRAFT_BUSY) { _more += 1; continue; }
            var _min = max(0, ceil(_job.start + (_job.done + _u + 1) * _job.unit_min - clock_total()));
            if (_used == 0) _next_min = _min;
            var _w = _M.busy[_used];
            _w.icon = _icon;
            _w.data.unit = _job.units[_u];
            _w.data.first = (_used == 0);
            _w.tooltip = T("craft.ui.busy_tip", { name: _name, min: _min });
            _used += 1;
        }
    }
    for (var _e = _used; _e < UI_CRAFT_BUSY; _e++) {
        var _free = _M.busy[_e];
        _free.icon = -1;
        _free.data.unit = undefined;
        _free.data.first = false;
        _free.tooltip = "";
    }
    var _status = T("craft.ui.queue_empty");
    if (_used > 0) {
        _status = T("craft.ui.status", { next: _next_min, all: _all_min });
        if (_more > 0) _status += "  " + T("craft.ui.more", { n: _more });
    }
    ui_widget_set_text(_M.status_l, _status);
    ui_widget_set_enabled(_M.wait_b, _used > 0 && !clock_warp_active());
    var _any = false;
    for (var _t = 0; _t < UI_CRAFT_TRAY; _t++) {
        var _s = inv_get(_st.tray, _t);
        var _cell = _M.tray[_t];
        _cell.icon = (_s == undefined) ? -1 : inv_icon(_s);
        _cell.count = (_s == undefined) ? 0 : _s.count;
        _cell.tooltip = (_s == undefined) ? "" : item_name(_s) + "\n" + T("quality." + _s.quality);
        if (_s != undefined) _any = true;
    }
    ui_widget_set_enabled(_M.collect_b, _any);
}

/// Icon of what a job makes (a salvage shows the item being taken apart).
function ui_craft__job_icon(_job) {
    var _id = "";
    if (_job.kind == "salvage") _id = (array_length(_job.units) > 0) ? _job.units[0][0].d : "";
    else {
        var _r = craft_recipe(_job.recipe);
        if (_r != undefined) _id = _r.outputs[0].item;
    }
    var _def = item_def(_id);
    return (_def == undefined) ? -1 : asset_frame("icons/item/" + _def.icon);
}

/// The item being made now fills up from the bottom of its slot.
function ui_craft__draw_busy(_w, _x, _y) {
    if (!_w.data.first) return;
    var _st = ui_craft__station(_w.screen.data);
    if (_st == undefined || array_length(_st.queue) == 0) return;
    var _job = _st.queue[0];
    var _done = clock_total() + clock_frac() - (_job.start + _job.done * _job.unit_min);
    var _f = clamp(_done / max(0.001, _job.unit_min), 0, 1);
    render_rect(_x + 2, _y + _w.wh - 4, floor((_w.ww - 4) * _f), 2, ui_theme_colour("accent"), 1);
}

/// Damaged items (worn and carried) and salvageable backpack items.
function ui_craft__refresh_service(_M) {
    var _c = inv_backpack();
    _M.repair_list = [];
    _M.salvage_list = [];
    var _rt = [], _st = [];
    for (var _e = 0; _e < EQUIP_N; _e++) {
        var _w = equip_get(_e);
        if (_w == undefined || craft_repair_units(_w) <= 0) continue;
        array_push(_M.repair_list, _w);
        array_push(_rt, ui_craft__repair_text(_w));
    }
    for (var _i = 0; _i < _c.capacity; _i++) {
        var _s = _c.slots[_i];
        if (_s == undefined) continue;
        if (craft_repair_units(_s) > 0) {
            array_push(_M.repair_list, _s);
            array_push(_rt, ui_craft__repair_text(_s));
        }
        var _info = inv_is_locked(_s) || inv_is_fav(_s) ? undefined : craft_salvage_info(_s);
        if (_info != undefined) {
            array_push(_M.salvage_list, _i);
            array_push(_st, T("craft.ui.salvage_row", { name: item_name(_s), n: _info.units, mat: item_def_name(_info.mat_id) }));
        }
    }
    ui_widget_set_enabled(_M.repair_b, array_length(_rt) > 0);
    ui_widget_set_enabled(_M.salvage_b, array_length(_st) > 0);
    if (array_length(_rt) == 0) array_push(_rt, T("craft.ui.nothing"));
    if (array_length(_st) == 0) array_push(_st, T("craft.ui.nothing"));
    ui_list_set_items(_M.repair_w, _rt);
    ui_list_set_items(_M.salvage_w, _st);
}

function ui_craft__repair_text(_s) {
    var _def = item_def(_s.def_id);
    var _mat = craft_material_of(_def);
    return T("craft.ui.repair_row", { name: item_name(_s), dur: round(_s.dur), max: _def.dur_max,
        n: craft_repair_units(_s), mat: (_mat == "") ? "-" : T("craft.tag." + _mat) });
}

// ---- actions ----------------------------------------------------------------------------------------------------

function ui_craft__on_tab(_w, _ix) {
    var _M = _w.screen.data;
    _M.tab = _ix;
    ui_craft__show_tab(_M);
    _M.ui_ver += 1;
}

function ui_craft__on_filter(_w) {
    var _M = _w.screen.data;
    _M.filter = (_M.filter + 1) mod array_length(_M.filters);
    _M.ui_ver += 1;
}

function ui_craft__on_pick(_w, _ix) {
    var _M = _w.screen.data;
    if (_ix < 0 || _ix >= array_length(_M.ids)) return;
    _M.sel = _M.ids[_ix];
    _M.qty = 1;
    _M.choices = array_create(UI_CRAFT_INPUTS, "");
    _M.ui_ver += 1;
}

/// A tag ingredient button cycles: automatic, then every fitting item in the backpack.
function ui_craft__on_input(_w) {
    var _M = _w.screen.data;
    var _i = _w.data;
    var _in = craft_recipe(_M.sel).inputs[_i];
    var _options = [""];
    var _c = inv_backpack();
    for (var _k = 0; _k < _c.capacity; _k++) {
        var _s = _c.slots[_k];
        if (_s != undefined && craft_input_matches(_in, _s.def_id) && !array_contains(_options, _s.def_id)) array_push(_options, _s.def_id);
    }
    _M.choices[_i] = _options[(array_get_index(_options, _M.choices[_i]) + 1) mod array_length(_options)];
    _M.ui_ver += 1;
}

function ui_craft__qty(_M, _n) {
    _M.qty = clamp(_n, 1, data_bal("craft.bulk_max", 99));
    _M.ui_ver += 1;
}

/// Toast for a refusal code ("" = none).
function ui_craft__report(_why) {
    if (_why != "") ui_toast(T("craft.reason." + _why), "warn", 3);
}

function ui_craft__on_craft(_w) {
    var _M = _w.screen.data;
    var _why = craft_queue(ui_craft__station(_M), _M.sel, _M.qty, _M.choices);
    ui_craft__report(_why);
    if (_why == "") { _M.qty = 1; _M.tabs.sel = 1; _M.tab = 1; ui_craft__show_tab(_M); }
    _M.ui_ver += 1;
}

function ui_craft__on_busy(_w) {
    var _M = _w.screen.data;
    if (_w.data.unit == undefined) return;
    ui_craft__report(craft_cancel_unit(ui_craft__station(_M), _w.data.unit));
    _M.ui_ver += 1;
}

function ui_craft__on_take(_w) {
    var _M = _w.screen.data;
    var _st = ui_craft__station(_M);
    if (inv_get(_st.tray, _w.data) == undefined) return;
    if (inv_quick_move(_st.tray, _w.data, inv_backpack()) == "full") ui_craft__report("full");
    craft_sync(_st);
    _M.ui_ver += 1;
}

function ui_craft__on_wait(_w) {
    var _M = _w.screen.data;
    ui_craft__report(craft_wait(ui_craft__station(_M)));
    _M.ui_ver += 1;
}

function ui_craft__on_collect(_w) {
    var _M = _w.screen.data;
    ui_craft__report(craft_collect(ui_craft__station(_M)));
    _M.ui_ver += 1;
}

function ui_craft__on_repair(_w) {
    var _M = _w.screen.data;
    var _i = _M.repair_w.sel;
    if (_i < 0 || _i >= array_length(_M.repair_list)) return;
    ui_craft__report(craft_repair(_M.repair_list[_i], ui_craft__station(_M)));
    _M.ui_ver += 1;
}

function ui_craft__on_salvage(_w) {
    var _S = _w.screen;
    var _M = _S.data;
    var _i = _M.salvage_w.sel;
    if (_i < 0 || _i >= array_length(_M.salvage_list)) return;
    var _slot = _M.salvage_list[_i];
    var _why = craft_salvage(inv_backpack(), _slot, ui_craft__station(_M), false);
    if (_why == "confirm") {
        var _name = item_name(inv_get(inv_backpack(), _slot));
        ui_legion_confirm(T("craft.ui.salvage"), T("craft.ui.salvage_confirm", { name: _name }),
            [T("craft.ui.yes"), T("craft.ui.no")], method({ S: _S, slot: _slot }, function(_choice) {
                if (_choice != 0) return;
                ui_craft__report(craft_salvage(inv_backpack(), slot, ui_craft__station(S.data), true));
                S.data.ui_ver += 1;
            }));
        return;
    }
    ui_craft__report(_why);
    _M.ui_ver += 1;
}
