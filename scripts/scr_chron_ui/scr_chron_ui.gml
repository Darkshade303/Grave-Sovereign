// scr_chron_ui (IDE folder UI) — Step 49: the Journal's "Rumours" and "Chronicle" tabs (the slots Step 39 reserved) and the
// town notice board. The Journal screen itself is in scr_quest_ui; it calls these functions for the two new tabs.
// Chronicle tab: filter by type, region, town, minimum weight, date range and text; 12 rows a page; a detail pane.
// Rumours tab: only what the hero has heard, per town the three best and worst, with how sure the teller was.

/// @function chron_ui_is_tab(tab_name)
/// @returns {Bool}
function chron_ui_is_tab(_t) { return _t == "rumours" || _t == "chronicle"; }

/// @function chron_ui_filter_new()
/// @returns {Struct} The Chronicle tab's filter state
function chron_ui_filter_new() {
    return { type: "", region: "", town: "", sig_i: 0, date_i: 0, text: "", page: 0, serial: 0, pages: 1 };
}

/// @function chron_ui_build_bar(parent, journal_data)
/// @description The filter bars of the Chronicle tab (hidden until it is chosen). Called by the Journal's build.
/// @returns {Struct} The widgets
function chron_ui_build_bar(_P, _M) {
    var _cb = {};
    _cb.bar1 = ui_box(_P, UiLayout.HSTACK, "", 4, 0);
    _cb.bt_type = ui_button(_cb.bar1, "", function(_w) { chron_ui__cycle(_w.screen.data, "type"); });
    _cb.bt_reg = ui_button(_cb.bar1, "", function(_w) { chron_ui__cycle(_w.screen.data, "region"); });
    _cb.bt_town = ui_button(_cb.bar1, "", function(_w) { chron_ui__cycle(_w.screen.data, "town"); });
    _cb.bt_sig = ui_button(_cb.bar1, "", function(_w) { var _m = _w.screen.data; _m.cf.sig_i = (_m.cf.sig_i + 1) mod 5; chron_ui__changed(_m); });
    _cb.bt_date = ui_button(_cb.bar1, "", function(_w) { var _m = _w.screen.data; _m.cf.date_i = (_m.cf.date_i + 1) mod 4; chron_ui__changed(_m); });
    _cb.bar2 = ui_box(_P, UiLayout.HSTACK, "", 4, 0);
    _cb.input = ui_input(_cb.bar2, "", 24, T("chron.ui.search"), 150);
    _cb.input.on_change = function(_w, _txt) { var _m = _w.screen.data; _m.cf.text = _txt; chron_ui__changed(_m); };
    _cb.bt_prev = ui_button(_cb.bar2, T("chron.ui.prev"), function(_w) { var _m = _w.screen.data; _m.cf.page = max(0, _m.cf.page - 1); _m.cf.serial += 1; });
    _cb.lbl_page = ui_label(_cb.bar2, "", FontSize.BODY, "muted");
    _cb.bt_next = ui_button(_cb.bar2, T("chron.ui.next"), function(_w) { var _m = _w.screen.data; _m.cf.page = min(_m.cf.pages - 1, _m.cf.page + 1); _m.cf.serial += 1; });
    chron_ui__bar_show(_cb, false);
    return _cb;
}

function chron_ui__bar_show(_cb, _on) {
    ui_widget_set_shown(_cb.bar1, _on);
    ui_widget_set_shown(_cb.bar2, _on);
}

function chron_ui__changed(_m) {
    _m.cf.page = 0;
    _m.cf.serial += 1;
}

/// Next value of a text filter: "" (any), then every value the chronicle holds.
function chron_ui__cycle(_m, _field) {
    var _vals = [""];
    var _d = chron_distinct(_field);
    for (var _i = 0; _i < array_length(_d); _i++) array_push(_vals, _d[_i]);
    var _at = array_get_index(_vals, _m.cf[$ _field]);
    _m.cf[$ _field] = _vals[(max(0, _at) + 1) mod array_length(_vals)];
    chron_ui__changed(_m);
}

function chron_ui__sig_levels() { return [0, 0.2, 0.4, 0.6, 0.8]; }

function chron_ui__date_days() { return [0, 7, 28, 112]; }

/// Label of a filter value for a button.
function chron_ui__label(_field, _v) {
    if (_v == "") return T("chron.ui.any");
    if (_field == "type") return chron_type_label(_v);
    if (_field == "region") return T(world_region_by_id(_v).name_key);
    var _T = town_get(_v);
    return (_T == undefined) ? _v : T(_T.name_key);
}

/// @function chron_ui_journal_hide(journal_data)
/// @description The Journal is on a quest tab: the filter bars go away.
function chron_ui_journal_hide(_M) {
    if (_M.cb != undefined && _M.cshown) { chron_ui__bar_show(_M.cb, false); _M.cshown = false; }
}

/// @function chron_ui_journal_update(screen, journal_data, tab)
/// @description Called every frame by the Journal while the Rumours or Chronicle tab is open.
function chron_ui_journal_update(_S, _M, _tab) {
    if (_M.cb != undefined && _M.cshown != (_tab == "chronicle")) { chron_ui__bar_show(_M.cb, _tab == "chronicle"); _M.cshown = (_tab == "chronicle"); }
    var _stamp = chron_version() * 1000 + _M.cf.serial;
    if (_M.ver != -3 || _M.cstamp != _stamp) {
        _M.ver = -3;
        _M.cstamp = _stamp;
        if (_tab == "chronicle") chron_ui__fill_chronicle(_M);
        else chron_ui__fill_rumours(_M);
        _M.sel_seen = -1;
    }
    if (_M.list.sel != _M.sel_seen) {
        _M.sel_seen = _M.list.sel;
        var _id = (_M.list.sel >= 0 && _M.list.sel < array_length(_M.ids)) ? _M.ids[_M.list.sel] : "";
        if (_id != "") _M.sel = _id;
        var _lines = (_tab == "chronicle") ? chron_ui__detail_entry(_M.sel) : chron_ui__detail_rumour(_M.sel);
        chron_ui__show_lines(_M, _lines);
    }
}

function chron_ui__show_lines(_M, _lines) {
    for (var _n = 0; _n < QUEST_ROWS; _n++) {
        var _w = _M.rows[_n];
        var _on = _n < array_length(_lines);
        if (_on) { _w.col = _lines[_n][1]; ui_widget_set_text(_w, _lines[_n][0]); }
        ui_widget_set_shown(_w, _on);
    }
    ui_widget_set_enabled(_M.b_track, false);
    ui_widget_set_enabled(_M.b_map, false);
    ui_widget_set_enabled(_M.b_abandon, false);
}

// ---- Chronicle tab ---------------------------------------------------------------------------------------------------

/// @function chron_ui_filter(cf)
/// @returns {Struct} The chron_query filter for a filter state
function chron_ui_filter(_cf) {
    var _days = chron_ui__date_days()[_cf.date_i];
    return { type: _cf.type, region: _cf.region, town: _cf.town, min_sig: chron_ui__sig_levels()[_cf.sig_i], text: _cf.text,
             from_min: (_days > 0) ? max(0, clock_total() - _days * 1440) : -1 };
}

function chron_ui__fill_chronicle(_M) {
    var _cf = _M.cf;
    var _cb = _M.cb;
    var _q = chron_query(chron_ui_filter(_cf));
    var _page = max(1, floor(data_bal("chronicle.page", 12)));
    _cf.pages = max(1, ceil(array_length(_q) / _page));
    _cf.page = clamp(_cf.page, 0, _cf.pages - 1);
    var _items = [], _ids = [];
    for (var _i = _cf.page * _page; _i < min(array_length(_q), (_cf.page + 1) * _page); _i++) {
        var _e = _q[_i];
        var _txt = chron_text(_e);
        if (string_length(_txt) > 26) _txt = string_copy(_txt, 1, 25) + "~";
        array_push(_items, "[c=muted]" + string(_e.at_min div 1440 + 1) + "[/c] " + _txt);
        array_push(_ids, string(_e.entry_id));
    }
    if (array_length(_items) == 0) { _items = [T("chron.ui.empty")]; _ids = [""]; }
    _M.ids = _ids;
    ui_list_set_items(_M.list, _items);
    _M.sel = (array_length(_ids) > 0) ? _ids[0] : "";
    _M.list.sel = 0;
    ui_widget_set_text(_cb.bt_type, T("chron.ui.type") + ": " + chron_ui__label("type", _cf.type));
    ui_widget_set_text(_cb.bt_reg, T("chron.ui.region") + ": " + chron_ui__label("region", _cf.region));
    ui_widget_set_text(_cb.bt_town, T("chron.ui.town") + ": " + chron_ui__label("town", _cf.town));
    ui_widget_set_text(_cb.bt_sig, T("chron.ui.sig") + ": " + string(round(chron_ui__sig_levels()[_cf.sig_i] * 100)) + "%");
    ui_widget_set_text(_cb.bt_date, T("chron.ui.date") + ": " + T("chron.ui.d_" + ((chron_ui__date_days()[_cf.date_i] == 0) ? "all" : string(chron_ui__date_days()[_cf.date_i]))));
    ui_widget_set_text(_cb.lbl_page, T("chron.ui.page", { a: _cf.page + 1, b: _cf.pages }));
}

/// A subject id as a name.
function chron_ui__name(_id) {
    if (_id == MEM_HERO) return hero_display_name();
    var _n = npc_get(_id);
    return (_n == undefined) ? "?" : _n.name;
}

function chron_ui__detail_entry(_id) {
    var _lines = [];
    var _e = (_id == "") ? undefined : chron_find(real(_id));
    if (_e == undefined) return _lines;
    var _m = _e.at_min mod 1440;
    array_push(_lines, [chron_text(_e), "title"]);
    array_push(_lines, [T("chron.ui.when", { d: _e.at_min div 1440 + 1, h: _m div 60, m: ((_m mod 60) < 10 ? "0" : "") + string(_m mod 60) }), "muted"]);
    array_push(_lines, [chron_type_label(_e.type), "accent"]);
    var _place = (_e.town == "") ? "" : chron_ui__label("town", _e.town);
    if (_e.region != "") _place += ((_place == "") ? "" : ", ") + chron_ui__label("region", _e.region);
    if (_place != "") array_push(_lines, [T("chron.ui.where", { place: _place }), "text"]);
    array_push(_lines, [T("chron.ui.weight", { n: round(_e.sig * 100) }), "muted"]);
    if (array_length(_e.subj) > 0) {
        var _names = "";
        for (var _i = 0; _i < array_length(_e.subj); _i++) _names += ((_i > 0) ? ", " : "") + chron_ui__name(_e.subj[_i]);
        array_push(_lines, [T("chron.ui.who", { list: _names }), "text"]);
    }
    return _lines;
}

// ---- Rumours tab ---------------------------------------------------------------------------------------------------------

function chron_ui__fill_rumours(_M) {
    var _items = [], _ids = [];
    var _L = rumour_list();
    for (var _t = 0; _t < array_length(_L); _t++) {
        var _T = town_get(_L[_t].town);
        array_push(_items, "[c=muted]" + ((_T == undefined) ? _L[_t].town : T(_T.name_key)) + "[/c]");
        array_push(_ids, "");
        for (var _i = 0; _i < array_length(_L[_t].items); _i++) {
            var _r = _L[_t].items[_i];
            array_push(_items, "  [c=" + ((_r.v >= 0) ? "good" : "bad") + "]" + ((_r.v >= 0) ? "+" : "-") + "[/c] " + T(mem_type(_r.t).name_key) + " (" + string(_r.c) + "%)");
            array_push(_ids, _r.rid);
        }
    }
    if (array_length(_items) == 0) { _items = [T("mem.none")]; _ids = [""]; }
    _M.ids = _ids;
    ui_list_set_items(_M.list, _items);
    var _at = -1;
    for (var _k = 0; _k < array_length(_ids); _k++) if (_ids[_k] != "") { _at = _k; break; }
    _M.sel = (_at >= 0) ? _ids[_at] : "";
    _M.list.sel = max(0, _at);
}

function chron_ui__detail_rumour(_rid) {
    var _lines = [];
    var _K = global.__chron;
    var _r = undefined;
    for (var _i = 0; _i < array_length(_K.known); _i++) if (_K.known[_i].rid == _rid) { _r = _K.known[_i]; break; }
    if (_r == undefined) return _lines;
    var _T = town_get(_r.town);
    array_push(_lines, [rumour_text(_r), (_r.v >= 0) ? "good" : "bad"]);
    array_push(_lines, [T("mem.conf", { n: _r.c }), "accent"]);
    array_push(_lines, [(_r.h <= 0) ? T("mem.firsthand") : T("mem.hops", { n: _r.h }), "muted"]);
    array_push(_lines, [T("mem.heard_here", { town: (_T == undefined) ? _r.town : T(_T.name_key) }) + " (" + T("chron.ui.when", { d: _r.day + 1, h: 0, m: "00" }) + ")", "muted"]);
    if (_r.who != "") array_push(_lines, [_r.who, "text"]);
    return _lines;
}

// ---- Notice board ----------------------------------------------------------------------------------------------------------

/// @function chron_ui_news_screen(town_id)
/// @returns {Struct} A notice-board screen for the town (modal, pauses the game)
function chron_ui_news_screen(_town) {
    var _S = new UiScreen("newsboard", { modal: true, pauses_game: true, dim: true });
    _S.data = { town: _town };
    _S.on_push = chron_ui__news_build;
    return _S;
}

function chron_ui__news_build(_S) {
    var _town = _S.data.town;
    var _T = town_get(_town);
    var _P = ui_box(_S.root, UiLayout.VSTACK, "panel_stone", 6, 10);
    ui_set_anchor(_P, 0.5, 0.5);
    ui_label(_P, T("chron.ui.news", { town: (_T == undefined) ? _town : T(_T.name_key) }), FontSize.TITLE, "title");
    ui_tabs(_P, [T("pros.ui.tab_news"), T("pros.ui.tab_info")], chron_ui__news_tab);       // Step 51: second tab
    var _news = ui_box(_P, UiLayout.VSTACK, "", 6, 0);
    var _list = chron_news(_town);
    if (array_length(_list) == 0) ui_label(_news, T("chron.ui.news_empty"), FontSize.BODY, "muted", 380);
    for (var _i = 0; _i < array_length(_list); _i++) {
        var _e = _list[_i];
        ui_label(_news, "[c=muted]" + string(_e.at_min div 1440 + 1) + "[/c]  " + chron_text(_e), FontSize.BODY, "text", 380);
    }
    var _info = ui_box(_P, UiLayout.VSTACK, "", 4, 0);
    _S.data.status = town_pros_ui_fill(_info, _town);
    _S.data.news = _news;
    _S.data.info = _info;
    ui_widget_set_shown(_info, false);
    ui_button(_P, T("chron.ui.close"), function(_w) { ui_pop(_w.screen); });
}

function chron_ui__news_tab(_w, _ix) {
    var _d = _w.screen.data;
    ui_widget_set_shown(_d.news, _ix == 0);
    ui_widget_set_shown(_d.info, _ix == 1);
}
