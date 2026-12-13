// scr_quest_ui (IDE folder Quests) — Step 39: the Journal screen (action `journal`, J), the tracker under the minimap
// (action `quest_tracker`, H collapses it), the quest toasts, the `!` / `?` / diamond markers (Step 36 provider) and the
// icons over NPC heads. Text runs are rebuilt only when the quest state changes. Docs: docs/systems/quests.md.

#macro QUEST_UI_OWNER   "quest_ui"
#macro QUEST_TRACK_W    170
#macro QUEST_ICON_W     14
#macro QUEST_TOAST_W    220
#macro QUEST_TOAST_S    3.5
#macro QUEST_FLASH_S    1.5
#macro QUEST_ROWS       26          // detail rows of the Journal

/// @function quest_ui_init()
/// @description Boot, after quest_init, hud_init and hud_minimap_init.
function quest_ui_init() {
    global.__questui = {
        lines: [], seen_ver: -1, seen_collapsed: false, flash: {},
        toasts: [], toast: undefined, toast_t: 0,
        heads: [], head_t: 0, h: undefined
    };
    evt_on("quest_started", QUEST_UI_OWNER, function(_p) { quest_ui__toast("started", _p.id); });
    evt_on("quest_stage", QUEST_UI_OWNER, function(_p) {
        var _s = quest_get(_p.id);
        if (_s != undefined && array_length(_s.history) > 0) quest_ui__toast("updated", _p.id);
    });
    evt_on("quest_completed", QUEST_UI_OWNER, function(_p) { quest_ui__toast("completed", _p.id); });
    evt_on("quest_failed", QUEST_UI_OWNER, function(_p) { quest_ui__toast("failed", _p.id); });
    evt_on("quest_updated", QUEST_UI_OWNER, function(_p) { global.__questui.flash[$ _p.id + "." + _p.objective] = QUEST_FLASH_S; });
    evt_on("load_finished", QUEST_UI_OWNER, quest_ui_reset);
    evt_on("save_new_game_started", QUEST_UI_OWNER, quest_ui_reset);
    hud_marker_register("quest", quest_ui_markers);
    render_register(RenderPass.WORLD_UI, QUEST_UI_OWNER, quest_ui__draw_heads, 890);
    render_register(RenderPass.GUI, QUEST_UI_OWNER, quest_ui__draw_toast, 795);
}

/// @function quest_ui_shutdown()
function quest_ui_shutdown() {
    if (!variable_global_exists("__questui") || global.__questui == undefined) return;
    evt_off_owner(QUEST_UI_OWNER);
    render_unregister_owner(QUEST_UI_OWNER);
    hud_marker_unregister("quest");
    global.__questui = undefined;
}

/// @function quest_ui_reset([payload])
/// @description Drops toasts and flashes (load / new game).
function quest_ui_reset(_p = undefined) {
    var _U = global.__questui;
    _U.toasts = [];
    _U.toast = undefined;
    _U.flash = {};
    _U.heads = [];
    _U.seen_ver = -1;
}

function quest_ui__icons() {
    var _U = global.__questui;
    if (_U.h != undefined) return _U.h;
    _U.h = {
        excl: ui_icon("map_quest_new"), ask: ui_icon("map_quest_turnin"), diamond: ui_icon("quest_diamond"),
        box: ui_icon("quest_box"), check: ui_icon("quest_check"), failed: ui_icon("quest_failed"),
        main: ui_icon("quest_main"), side: ui_icon("quest_side"), guild: ui_icon("quest_guild"),
        dynamic: ui_icon("quest_dynamic"), contract: ui_icon("quest_contract")
    };
    return _U.h;
}

// =====================================================================================
// Toasts
// =====================================================================================

function quest_ui__toast(_kind, _id) {
    var _U = global.__questui;
    if (global.__quest.quiet) return;
    var _title = quest_title(_id);
    var _extra = "";
    if (_kind == "completed") _extra = util_str_join(quest_reward_lines(_id, quest_outcome(_id)), ", ");
    if (_kind == "failed") _extra = T("quest.reason." + quest_get(_id).reason);
    array_push(_U.toasts, { kind: _kind, title: _title, extra: _extra, runs: undefined });
    while (array_length(_U.toasts) > global.__quest.cfg.toast_queue) array_delete(_U.toasts, 0, 1);
}

function quest_ui__draw_toast() {
    var _U = global.__questui;
    var _t = _U.toast;
    if (_t == undefined || _t.runs == undefined || cut_hero_locked() || obj_game.state != GameState.PLAYING || ui_top() != undefined) return;
    var _a = clamp(min(_U.toast_t * 4, (QUEST_TOAST_S - _U.toast_t) * 2), 0, 1);
    var _x = floor((render_gui_w() - QUEST_TOAST_W) / 2), _y = 80;
    var _h = 8;
    for (var _i = 0; _i < array_length(_t.runs); _i++) _h += _t.runs[_i].h + 1;
    ui_nine_draw("panel_glass", "base", _x, _y, QUEST_TOAST_W, _h, _a);
    var _cols = [ui_theme_colour((_t.kind == "failed") ? "bad" : ((_t.kind == "completed") ? "good" : "accent")), ui_theme_colour("text"), ui_theme_colour("muted")];
    var _ry = _y + 4;
    for (var _k = 0; _k < array_length(_t.runs); _k++) {
        ui_text_draw_run(_t.runs[_k], _x + floor((QUEST_TOAST_W - _t.runs[_k].w) / 2), _ry, _cols[min(_k, 2)], _a, 0, 0, UiFx.SHADOW, ui_theme_colour("shadow"));
        _ry += _t.runs[_k].h + 1;
    }
}

// =====================================================================================
// Update
// =====================================================================================

/// @function quest_ui_update(state)
/// @description obj_game Step: collapse key, toast timer, tracker text, head icons.
function quest_ui_update(_state) {
    var _U = global.__questui;
    if (_state != GameState.PLAYING || actor_player_hero() == undefined) return;
    var _Q = global.__quest;
    if (!ui_text_input_active() && ui_top() == undefined && input_pressed("quest_tracker")) _Q.collapsed = !_Q.collapsed;
    if (ui_top() == undefined) {
        if (_U.toast != undefined) {
            _U.toast_t += DT;
            if (_U.toast_t >= QUEST_TOAST_S) _U.toast = undefined;
        }
        if (_U.toast == undefined && array_length(_U.toasts) > 0) {
            var _n = _U.toasts[0];
            array_delete(_U.toasts, 0, 1);
            _n.runs = [ui_text_build(T("quest.toast." + _n.kind), FontSize.BODY, 0), ui_text_build(_n.title, FontSize.BODY, QUEST_TOAST_W - 12)];
            if (_n.extra != "") array_push(_n.runs, ui_text_build(_n.extra, FontSize.BODY, QUEST_TOAST_W - 12));
            _U.toast = _n;
            _U.toast_t = 0;
        }
    }
    var _f = variable_struct_get_names(_U.flash);
    for (var _i = 0; _i < array_length(_f); _i++) {
        _U.flash[$ _f[_i]] -= DT;
        if (_U.flash[$ _f[_i]] <= 0) variable_struct_remove(_U.flash, _f[_i]);
    }
    if (_U.seen_ver != _Q.ver || _U.seen_collapsed != _Q.collapsed) quest_ui__build_tracker();
    _U.head_t -= DT;
    if (_U.head_t <= 0) { _U.head_t = 0.25; quest_ui__build_heads(); }
}

function quest_ui__line(_text, _tok, _icon, _indent, _key) {
    array_push(global.__questui.lines, { run: ui_text_build(_text, FontSize.BODY, QUEST_TRACK_W - _indent), tok: _tok, icon: _icon, indent: _indent, key: _key });
}

function quest_ui__build_tracker() {
    var _U = global.__questui;
    var _Q = global.__quest;
    _U.seen_ver = _Q.ver;
    _U.seen_collapsed = _Q.collapsed;
    _U.lines = [];
    var _ids = quest_tracked();
    if (array_length(_ids) == 0) return;
    var _h = quest_ui__icons();
    if (_Q.collapsed) {
        quest_ui__line(dlg_text("quest.ui.collapsed", { n: array_length(_ids), key: input_action_label("quest_tracker", input_device_active()) }), "muted", -1, 0, "");
        return;
    }
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _id = _ids[_i];
        var _d = quest_def(_id);
        quest_ui__line(quest_title(_id), "accent", _h[$ _d.qtype], QUEST_ICON_W, "");
        if (quest_is_ready(_id)) {
            quest_ui__line(dlg_text("quest.ui.turn_in", { name: quest_ui__npc_name(_d.turn_in) }), "text", _h.ask, QUEST_ICON_W, "");
            continue;
        }
        var _objs = quest_stage_objectives(_id);
        for (var _k = 0; _k < array_length(_objs); _k++) {
            var _o = _objs[_k];
            if (!quest_objective_visible(_id, _o)) continue;
            var _done = quest_objective_done(_id, _o);
            quest_ui__line(quest_objective_line(_id, _o), _done ? "good" : "text", _done ? _h.check : _h.box, QUEST_ICON_W, _id + "." + _o.oid);
        }
    }
}

function quest_ui__npc_name(_def_id) {
    if (_def_id == GUILD_DESK) return T("guild.desk");             // Step 56: guild quests go back to a hall's desk
    var _D = actor_def(_def_id);
    return (_D == undefined || _D.name_key == "") ? _def_id : T(_D.name_key);
}

/// @function quest_ui_draw_tracker(rect)
/// @description From hud_draw: rect = [x, y, w, h] under the crowns row. Hidden during cutscenes.
function quest_ui_draw_tracker(_r) {
    var _U = global.__questui;
    if (_U == undefined || cut_hero_locked()) return;
    var _x = _r[0] + _r[2] - QUEST_TRACK_W, _y = _r[1], _bottom = _r[1] + _r[3];
    var _sh = ui_theme_colour("shadow"), _good = ui_theme_colour("good"), _white = ui_theme_colour("title");
    for (var _i = 0; _i < array_length(_U.lines); _i++) {
        var _l = _U.lines[_i];
        if (_y + _l.run.h > _bottom) break;
        var _col = ui_theme_colour(_l.tok);
        var _t = (_l.key == "") ? undefined : _U.flash[$ _l.key];
        if (_t != undefined && _l.tok == "good") _col = (floor(_t * 8) mod 2 == 0) ? _good : _white;
        if (_l.icon >= 0) asset_draw(_l.icon, _x, _y, false, c_white, 1, 1);
        ui_text_draw_run(_l.run, _x + _l.indent, _y, _col, 1, 0, 0, UiFx.SHADOW, _sh);
        _y += _l.run.h + 1;
    }
}

// =====================================================================================
// Markers
// =====================================================================================

/// First living actor of a def on a map, or undefined.
function quest_ui__actor_of(_map, _def_id) {
    var _list = actor_list_map(_map);
    for (var _i = 0; _i < array_length(_list); _i++) if (_list[_i].alive && _list[_i].def_id == _def_id) return _list[_i];
    return undefined;
}

/// @function quest_ui_objective_place(obj, map_id)
/// @returns {Struct|Undefined} {map, x, y (tiles)} where an objective is, for the pin and "Show on map"
function quest_ui_objective_place(_o, _map) {
    if (is_struct(_o.marker)) return quest_place_of(_o.marker);
    if (is_struct(_o.at)) return quest_place_of(_o.at);
    if (_o.poi != "") {
        var _p = quest__poi(_o.poi);
        return (_p == undefined) ? undefined : { map: "overworld", x: _p.tx, y: _p.ty };
    }
    if (_o.npc != "") {
        var _a = quest_ui__actor_of(_map, _o.npc);
        return (_a == undefined) ? undefined : { map: _map, x: _a.pos_x / TILE, y: _a.pos_y / TILE };
    }
    if (_o.zone != "" && world_loaded()) {                                  // a "reach" of a zone (a town, a hunting ground)
        var _c = [0, 0];
        if (world_zone_centre(world_zone_index(_o.zone), _c)) return { map: "overworld", x: _c[0], y: _c[1] };
    }
    return undefined;
}

/// @function quest_ui_places(id, map_id)
/// @returns {Array<Struct>} Markers of one quest: {x, y, kind: "quest", icon, tint, label}
function quest_ui_places(_id, _map) {
    var _out = [];
    var _d = quest_def(_id);
    var _state = quest_state(_id);
    if (_d == undefined) return _out;
    var _h = quest_ui__icons();
    var _npc = "", _icon = -1;
    if (_state == "available" && _d.giver != "auto") { _npc = quest_giver(_id); _icon = _h.excl; }
    if (quest_is_ready(_id)) { _npc = quest_turn_in(_id); _icon = _h.ask; }
    if (_npc == GUILD_DESK) {                                               // Step 56: back to a hall's desk
        var _h0 = actor_player_hero();
        var _pl0 = (_h0 == undefined) ? undefined : guild_turn_in_place(_id, _h0.pos_x / TILE, _h0.pos_y / TILE);
        if (_pl0 != undefined && _pl0.map == _map) array_push(_out, { x: _pl0.x, y: _pl0.y, kind: "quest", icon: _icon, tint: c_white, label: quest_title(_id), aid: -1 });
        return _out;
    }
    if (_npc != "") {
        var _list = actor_list_map(_map);
        for (var _i = 0; _i < array_length(_list); _i++) {
            var _a = _list[_i];
            if (_a.alive && _a.def_id == _npc) array_push(_out, { x: _a.pos_x / TILE, y: _a.pos_y / TILE, kind: "quest", icon: _icon, tint: c_white, label: quest_title(_id), aid: _a.aid });
        }
        return _out;
    }
    if (_state != "active") return _out;
    var _objs = quest_stage_objectives(_id);
    for (var _k = 0; _k < array_length(_objs); _k++) {
        var _o = _objs[_k];
        if (!quest_objective_visible(_id, _o) || quest_objective_done(_id, _o)) continue;
        var _pl = quest_post_marker(_id, _o);                                // Step 57: the hunted monster / its spawn-zone circle
        if (_pl == undefined) _pl = quest_ui_objective_place(_o, _map);
        if (_pl != undefined && _pl.map == _map) array_push(_out, { x: _pl.x, y: _pl.y, kind: "quest", icon: _h.diamond, tint: c_white, label: quest_title(_id), aid: -1, r: _pl[$ "r"] ?? 0 });
    }
    return _out;
}

/// @function quest_ui_markers(map_id)
/// @description The Step 36 marker provider: every available giver and ready turn-in, objectives of tracked quests.
/// @returns {Array<Struct>}
function quest_ui_markers(_map) {
    var _out = [];
    var _Q = global.__quest;
    var _ids = variable_struct_get_names(_Q.S);
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _s = _Q.S[$ _ids[_i]];
        if (_s.state != "available" && !(_s.state == "active" && (_s.tracked || _s.ready))) continue;
        var _l = quest_ui_places(_ids[_i], _map);
        for (var _k = 0; _k < array_length(_l); _k++) array_push(_out, _l[_k]);
    }
    return _out;
}

function quest_ui__build_heads() {
    var _U = global.__questui;
    var _list = quest_ui_markers(actor_current_map_id());
    _U.heads = [];
    for (var _i = 0; _i < array_length(_list); _i++) if (_list[_i].aid >= 0) array_push(_U.heads, _list[_i]);
}

function quest_ui__draw_heads() {
    var _U = global.__questui;
    if (cut_hero_locked()) return;
    for (var _i = 0; _i < array_length(_U.heads); _i++) {
        var _a = actor_get(_U.heads[_i].aid);
        if (_a != undefined && _a.alive) asset_draw(_U.heads[_i].icon, floor(_a.pos_x) - 6, floor(_a.pos_y) - 36, false, c_white, 1, 1);
    }
}

// =====================================================================================
// Journal screen
// =====================================================================================

/// @function quest_ui_journal_toggle()
/// @description J: opens the Journal over PLAYING (nothing else open, a hero exists) or closes it.
function quest_ui_journal_toggle() {
    var _S = ui_find_screen("journal");
    if (_S != undefined) { ui_pop(_S); return; }
    if (ui_top() != undefined || actor_player_hero() == undefined) return;
    ui_push(quest_ui_journal_screen());
}

/// @function quest_ui_journal_screen()
/// @returns {Struct} A new Journal screen (modal, pauses the game)
function quest_ui_journal_screen() {
    var _S = new UiScreen("journal", { modal: true, pauses_game: true, dim: true });
    // Step 49: Rumours and Chronicle (scr_chron_ui). Step 55: Grudges (scr_story_grudge_ui)
    _S.data = { tab: 0, tabs: ["active", "completed", "failed", "rumours", "chronicle", "grudges"], gfilter: 0, gstamp: -1, b_filter: undefined, ids: [], sel: "", sel_seen: -1, ver: -1,
                list: undefined, rows: [], b_track: undefined, b_map: undefined, b_abandon: undefined,
                cf: chron_ui_filter_new(), cb: undefined, cshown: false, cstamp: -1 };
    _S.on_push = quest_ui__journal_build;
    _S.on_update = quest_ui__journal_update;
    return _S;
}

function quest_ui__journal_build(_S) {
    var _M = _S.data;
    var _P = ui_box(_S.root, UiLayout.VSTACK, "panel_stone", 6, 10);
    ui_set_anchor(_P, 0.5, 0.5);
    var _hd = ui_box(_P, UiLayout.HSTACK, "", 16, 0);
    ui_label(_hd, T("quest.ui.journal"), FontSize.TITLE, "title");
    var _labels = [];
    for (var _t = 0; _t < array_length(_M.tabs); _t++) array_push(_labels, T("quest.ui.tab_" + _M.tabs[_t]));
    ui_tabs(_hd, _labels, function(_w, _i) { var _m = _w.screen.data; _m.tab = _i; _m.sel = ""; _m.ver = -1; });
    _M.cb = chron_ui_build_bar(_P, _M);                                     // Step 49: the Chronicle's filters (hidden on quest tabs)
    var _body = ui_box(_P, UiLayout.HSTACK, "", 6, 0);
    _M.list = ui_list(_body, [], undefined);
    ui_set_size(_M.list, 200, 236);
    var _det = ui_scroll(_body, 2, 5);
    ui_set_size(_det, 372, 236);
    _M.rows = array_create(QUEST_ROWS, undefined);
    for (var _r = 0; _r < QUEST_ROWS; _r++) _M.rows[_r] = ui_label(_det, "", FontSize.BODY, "text", 350);
    var _bar = ui_box(_P, UiLayout.HSTACK, "", 6, 0);
    _M.b_track = ui_button(_bar, T("quest.ui.track"), function(_w) {
        var _m = _w.screen.data;
        if (story_grudge_ui_is_tab(_m.tabs[_m.tab])) { story_grudge_ui_track(_m); return; }
        var _id = _m.sel;
        var _s = quest_get(_id);
        if (_s != undefined && !quest_track(_id, !_s.tracked)) ui_toast(T("quest.ui.track_full"), "warn", 3);
    });
    _M.b_map = ui_button(_bar, T("quest.ui.show_map"), quest_ui__journal_show_map);
    _M.b_abandon = ui_button(_bar, T("quest.ui.abandon"), function(_w) {
        var _id = _w.screen.data.sel;
        ui_modal_open(T("quest.ui.abandon"), dlg_text("quest.ui.abandon_ask", { name: quest_title(_id) }), [T("quest.ui.yes"), T("quest.ui.no")],
            method({ qid: _id }, function(_i) { if (_i == 0) quest_abandon(qid); }));
    });
    story_grudge_ui_build(_bar, _M);                                        // Step 55
    ui_button(_bar, T("quest.ui.close"), function(_w) { ui_pop(_w.screen); });
    quest_ui__journal_update(_S, 0);
}

function quest_ui__journal_show_map(_w) {
    var _m = _w.screen.data;
    if (story_grudge_ui_is_tab(_m.tabs[_m.tab])) { story_grudge_ui_map(_w.screen); return; }
    var _id = _w.screen.data.sel;
    var _places = world_loaded() ? quest_ui_places(_id, WMAPS_OVERWORLD) : [];
    if (array_length(_places) == 0) { ui_toast(T("quest.ui.no_place"), "warn", 3); return; }
    var _map = ui_worldmap_screen("");
    _map.data.focus = [_places[0].x, _places[0].y];
    ui_pop(_w.screen);
    ui_push(_map);
}

function quest_ui__journal_update(_S, _dt) {
    var _M = _S.data;
    var _tab = _M.tabs[_M.tab];
    if (_M.b_filter != undefined) ui_widget_set_shown(_M.b_filter, story_grudge_ui_is_tab(_tab));
    if (story_grudge_ui_is_tab(_tab)) { chron_ui_journal_hide(_M); story_grudge_ui_update(_S, _M); return; }      // Step 55
    if (chron_ui_is_tab(_tab)) { chron_ui_journal_update(_S, _M, _tab); return; }      // Step 49
    chron_ui_journal_hide(_M);
    if (_M.ver != global.__quest.ver) {
        _M.ver = global.__quest.ver;
        quest_ui__journal_list(_M);
        _M.sel_seen = -1;
    }
    if (_M.list.sel != _M.sel_seen) {
        _M.sel_seen = _M.list.sel;
        var _id = (_M.list.sel >= 0 && _M.list.sel < array_length(_M.ids)) ? _M.ids[_M.list.sel] : "";
        if (_id != "") _M.sel = _id;
        quest_ui__journal_detail(_M);
    }
}

/// Rows: a heading per type (id ""), then its quests; the Failed tab also lists abandoned ones.
function quest_ui__journal_list(_M) {
    var _tab = _M.tabs[_M.tab];
    var _list = quest_list(_tab);
    if (_tab == "failed") _list = array_concat(_list, quest_list("abandoned"));
    var _items = [], _ids = [];
    var _types = quest_types();
    for (var _t = 0; _t < array_length(_types); _t++) {
        var _head = false;
        for (var _i = 0; _i < array_length(_list); _i++) {
            if (quest_def(_list[_i]).qtype != _types[_t]) continue;
            if (!_head) {
                array_push(_items, "[c=muted]" + T("quest.type." + _types[_t]) + "[/c]");
                array_push(_ids, "");
                _head = true;
            }
            var _s = quest_get(_list[_i]);
            array_push(_items, "  " + (_s.tracked ? "[c=accent]* [/c]" : "") + quest_title(_list[_i]));
            array_push(_ids, _list[_i]);
        }
    }
    if (array_length(_items) == 0) { _items = [T("quest.ui.empty")]; _ids = [""]; }
    _M.ids = _ids;
    ui_list_set_items(_M.list, _items);
    var _at = array_get_index(_ids, _M.sel);
    if (_at < 0) {
        _M.sel = "";
        for (var _k = 0; _k < array_length(_ids); _k++) if (_ids[_k] != "") { _at = _k; _M.sel = _ids[_k]; break; }
    }
    if (_at >= 0) _M.list.sel = _at;
}

function quest_ui__journal_detail(_M) {
    var _id = _M.sel;
    var _lines = [];
    var _s = quest_get(_id), _d = (_id == "") ? undefined : quest_def(_id);
    if (_s != undefined && _d != undefined) {
        var _args = quest_args(_id);
        array_push(_lines, [quest_title(_id), "title"]);
        if (_d.level_hint > 0) array_push(_lines, [dlg_text("quest.ui.level", { n: _d.level_hint }), "muted"]);
        array_push(_lines, [dlg_text(_d.summary, _args), "text"]);
        if (_s[$ "dead_giver"] != undefined) array_push(_lines, [T("grudge.quest.dead_giver", [quest_ui__npc_name(_s.dead_giver)]), "bad"]);
        for (var _h = 0; _h < array_length(_s.history); _h++) {
            var _past = _d.stage_by[$ _s.history[_h]];
            if (_past != undefined && _past.title != "") array_push(_lines, [dlg_text("quest.ui.done_stage", { name: dlg_text(_past.title, _args) }), "muted"]);
        }
        if (_s.state == "active") {
            var _stage = _d.stage_by[$ _s.stage];
            if (_s.ready) array_push(_lines, [dlg_text("quest.ui.turn_in", { name: quest_ui__npc_name(_d.turn_in) }), "accent"]);
            else {
                if (_stage.title != "") array_push(_lines, [dlg_text(_stage.title, _args), "accent"]);
                if (_stage.text != "") array_push(_lines, [dlg_text(_stage.text, _args), "text"]);
                var _objs = quest_stage_objectives(_id);
                for (var _i = 0; _i < array_length(_objs); _i++) {
                    if (!quest_objective_visible(_id, _objs[_i])) continue;
                    var _done = quest_objective_done(_id, _objs[_i]);
                    array_push(_lines, [(_done ? "[[x] " : "[[ ] ") + quest_objective_line(_id, _objs[_i]), _done ? "good" : "text"]);
                }
            }
        } else if (_s.state == "failed") array_push(_lines, [T("quest.reason." + _s.reason), "bad"]);
        else if (_s.state == "abandoned") array_push(_lines, [T("quest.reason.abandoned"), "bad"]);
        var _rw = quest_reward_lines(_id, _s.outcome);
        if (array_length(_rw) > 0) {
            array_push(_lines, [T((_s.state == "completed") ? "quest.ui.rewards_got" : "quest.ui.rewards"), "muted"]);
            for (var _r = 0; _r < array_length(_rw); _r++) array_push(_lines, ["  " + _rw[_r], "text"]);
        }
    }
    for (var _n = 0; _n < QUEST_ROWS; _n++) {
        var _w = _M.rows[_n];
        var _on = _n < array_length(_lines);
        if (_on) { _w.col = _lines[_n][1]; ui_widget_set_text(_w, _lines[_n][0]); }
        ui_widget_set_shown(_w, _on);
    }
    var _active = _s != undefined && _s.state == "active";
    ui_widget_set_text(_M.b_track, T((_active && _s.tracked) ? "quest.ui.untrack" : "quest.ui.track"));
    ui_widget_set_enabled(_M.b_track, _active);
    ui_widget_set_enabled(_M.b_map, _active);
    ui_widget_set_enabled(_M.b_abandon, _active && _d.abandonable);
}
