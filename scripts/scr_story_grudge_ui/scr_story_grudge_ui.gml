// scr_story_grudge_ui (IDE folder Story) — Step 55: the Grudge tab of the Journal (scr_quest_ui). Left: entries with a
// status filter. Right: who, why, where last heard, the reward and the footer (statistics and titles). "Show on map"
// centres the last known town; "Track" tracks the revenge quest.

/// @function story_grudge_ui_is_tab(tab_name)
/// @returns {Bool}
function story_grudge_ui_is_tab(_t) { return _t == "grudges"; }

/// @function story_grudge_ui_filters()
/// @returns {Array<String>}
function story_grudge_ui_filters() {
    static _f = ["all", "alive", "dead", "exiled"];
    return _f;
}

/// @function story_grudge_ui_build(bar, journal_data)
/// @description The filter button (shown only on this tab).
function story_grudge_ui_build(_bar, _M) {
    _M.gfilter = 0;
    _M.b_filter = ui_button(_bar, "", function(_w) {
        var _m = _w.screen.data;
        _m.gfilter = (_m.gfilter + 1) mod array_length(story_grudge_ui_filters());
        _m.ver = -1;
        _m.sel = "";
    });
    ui_widget_set_shown(_M.b_filter, false);
}

/// @function story_grudge_ui_update(screen, journal_data)
/// @description Every frame while the Grudge tab is open.
function story_grudge_ui_update(_S, _M) {
    if (_M.ver != -4 || _M.gstamp != story_grudge_version()) {
        _M.ver = -4;
        _M.gstamp = story_grudge_version();
        story_grudge_ui__fill(_M);
        _M.sel_seen = -1;
    }
    if (_M.list.sel != _M.sel_seen) {
        _M.sel_seen = _M.list.sel;
        var _id = (_M.list.sel >= 0 && _M.list.sel < array_length(_M.ids)) ? _M.ids[_M.list.sel] : "";
        if (_id != "") _M.sel = _id;
        story_grudge_ui__detail(_M);
    }
}

function story_grudge_ui__fill(_M) {
    var _f = story_grudge_ui_filters()[_M.gfilter];
    var _L = story_grudge_list();
    var _items = [], _ids = [];
    for (var _i = 0; _i < array_length(_L); _i++) {
        var _e = _L[_i];
        if (_f != "all" && _e.status != _f) continue;
        var _col = (_e.status == "dead") ? "muted" : ((_e.status == "exiled") ? "accent" : "bad");
        array_push(_items, "[c=" + _col + "]" + T(_e.name) + "[/c]");
        array_push(_ids, _e[$ "id"]);
    }
    if (array_length(_items) == 0) { _items = [T("grudge.ui.empty")]; _ids = [""]; }
    _M.ids = _ids;
    ui_list_set_items(_M.list, _items);
    var _at = array_get_index(_ids, _M.sel);
    if (_at < 0) { _at = 0; _M.sel = _ids[0]; }
    _M.list.sel = _at;
    ui_widget_set_text(_M.b_filter, T("grudge.ui." + _f));
}

/// The place line of an entry: town, region only (exiled) or cold.
function story_grudge_ui__where(_e) {
    var _L = _e.last_known;
    if (_L.day < 0 || _L.confidence <= 0) return T("grudge.ui.cold");
    var _ago = max(0, clock_day_index() - _L.day);
    var _T = (_L.town == "") ? undefined : town_get(_L.town);
    if (_T == undefined) {
        var _R = (_L.region == "") ? undefined : world_region_by_id(_L.region);
        return (_R == undefined) ? T("grudge.ui.cold") : T("grudge.ui.region", [T(_R.name_key), _ago]);
    }
    return (_ago == 0) ? T("grudge.ui.heard_today", [T(_T.name_key)]) : T("grudge.ui.heard", [T(_T.name_key), _ago]);
}

function story_grudge_ui__detail(_M) {
    var _lines = [];
    var _e = (_M.sel == "") ? undefined : story_grudge_get(_M.sel);
    if (_e != undefined) {
        array_push(_lines, [T(_e.name), "title"]);
        array_push(_lines, [T(_e.role), "muted"]);
        array_push(_lines, [T("grudge.ui.reason", [T(_e.reason)]), "text"]);
        if (_e.damage_dealt > 0) array_push(_lines, [T("grudge.ui.damage", [round(_e.damage_dealt)]), "muted"]);
        array_push(_lines, [T("grudge.ui.status", [T("grudge.ui." + _e.status)]), "accent"]);
        if (_e.status == "dead") {
            if (_e.killed_by != "") array_push(_lines, [T("grudge.ui.by_" + _e.killed_by), "muted"]);
        } else {
            array_push(_lines, [story_grudge_ui__where(_e), "text"]);
            if (_e.last_known.confidence > 0) array_push(_lines, [T("grudge.ui.sure", [round(_e.last_known.confidence * 100)]), "muted"]);
            array_push(_lines, [T("grudge.ui.reward"), "muted"]);
            if (_e.reward.xp > 0) array_push(_lines, ["  " + T("grudge.ui.reward_xp", [_e.reward.xp]), "text"]);
            if (_e.reward.title_id != "" && data_has("titles", _e.reward.title_id))
                array_push(_lines, ["  " + T("grudge.ui.reward_title", [T(data_row("titles", _e.reward.title_id).name_key)]), "text"]);
            var _it = (_e.reward.item_id == "") ? undefined : item_def(_e.reward.item_id);
            if (_it != undefined) array_push(_lines, ["  " + T("grudge.ui.reward_item", [T(_it.name_key)]), "text"]);
        }
    }
    // footer
    var _St = npc_fallout_stats();
    array_push(_lines, ["", "text"]);
    array_push(_lines, [T("grudge.ui.footer", [_St.murders, array_length(_St.massacres), _St.raised, _St.avengers_down]), "muted"]);
    var _titles = story_title_list();
    var _names = "";
    for (var _i = max(0, array_length(_titles) - 3); _i < array_length(_titles); _i++)
        _names += ((_names == "") ? "" : ", ") + T(data_row("titles", _titles[_i]).name_key);
    array_push(_lines, [(_names == "") ? T("grudge.ui.no_titles") : T("grudge.ui.titles", [_names]), "muted"]);
    chron_ui__show_lines(_M, _lines);
    var _town = (_e != undefined && _e.status != "dead") ? _e.last_known.town : "";
    ui_widget_set_enabled(_M.b_map, _town != "" && town_get(_town) != undefined);
    var _q = (_e != undefined && _e.quest_id != "") ? quest_get(_e.quest_id) : undefined;
    var _active = (_q != undefined && _q.state == "active");
    ui_widget_set_enabled(_M.b_track, _active);
    ui_widget_set_text(_M.b_track, T((_active && _q.tracked) ? "quest.ui.untrack" : "quest.ui.track"));
}

/// @function story_grudge_ui_track(journal_data)
function story_grudge_ui_track(_M) {
    var _e = story_grudge_get(_M.sel);
    var _q = (_e == undefined || _e.quest_id == "") ? undefined : quest_get(_e.quest_id);
    if (_q == undefined) return;
    if (!quest_track(_e.quest_id, !_q.tracked)) ui_toast(T("quest.ui.track_full"), "warn", 3);
    _M.sel_seen = -1;
}

/// @function story_grudge_ui_map(screen)
function story_grudge_ui_map(_S) {
    var _e = story_grudge_get(_S.data.sel);
    var _T = (_e == undefined || _e.last_known.town == "") ? undefined : town_get(_e.last_known.town);
    if (_T == undefined) return;
    var _map = ui_worldmap_screen("");
    _map.data.focus = [_T.plan.centre[0], _T.plan.centre[1]];
    ui_pop(_S);
    ui_push(_map);
}
