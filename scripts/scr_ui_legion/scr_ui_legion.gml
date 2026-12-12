/// scr_ui_legion (IDE folder UI) — Step 25 part B Legion screen (action `legion`, L; pauses the game).
/// Left: tabs Roster / Fallen; roster = sort + state filter + name search, a scrolling grid of portrait cells (click or
/// Accept = select, Shift / Ctrl + click or the Mark button = mark for Store / Summon), and the capacity bar (one
/// segment per minion, widths = tier cost, summoned first; the notch shows where the active limit ends; red when over
/// capacity). Middle: details of the selected minion. Right: Summon, Store, Mark, Rename, Evolve, Dismantle, Release,
/// own stance. Bottom: the legion commands (stance, hold, follow distance, formation, recall). From this screen
/// Summon is instant (the game is paused); the 1 s channel is for the hotbar / console. Layout fits 640 x 360 (BODY
/// font only). Docs: docs/systems/legion.md.

#macro UI_LEG_CELL_W    28
#macro UI_LEG_CELL_H    30
#macro UI_LEG_COLS      7
#macro UI_LEG_GRID_H    150
#macro UI_LEG_A_W       232
#macro UI_LEG_B_W       188
#macro UI_LEG_C_W       116
#macro UI_LEG_FALLEN_W  548

/// @function ui_legion_init()
/// @description Boot, after ui_init and legion_init. The screen is built on open.
function ui_legion_init() {
    global.__uileg = { opened: 0 };
}

/// @function ui_legion_toggle()
/// @description L: opens the Legion screen over PLAYING (no other screen open, a hero exists) or closes it.
function ui_legion_toggle() {
    var _S = ui_find_screen("legion");
    if (_S != undefined) { ui_pop(_S); return; }
    if (ui_top() != undefined) return;
    if (actor_player_hero() == undefined) return;
    ui_push(ui_legion_screen());
}

/// @function ui_legion_screen()
/// @returns {Struct} A new Legion screen (modal, pauses the game)
function ui_legion_screen() {
    var _S = new UiScreen("legion", { modal: true, pauses_game: true, dim: true });
    _S.data = ui_legion_model();
    _S.on_push = ui_legion__build;
    _S.on_update = ui_legion__update;
    global.__uileg.opened += 1;
    return _S;
}

/// @function ui_legion_model()
/// @description Screen state without widgets: selection, marks, sort / filter / search, the visible entries.
/// @returns {Struct}
function ui_legion_model() {
    return {
        sel: -1, marks: {}, mark_n: 0, sort: 0, filter: 0, search: "", tab: 0,
        view: [], cells: [], ver_seen: -1, ui_ver: 0, ui_seen: -1,
        grid: undefined, scroll: undefined, empty_l: undefined, pane_roster: undefined, pane_fallen: undefined,
        col_b: undefined, col_c: undefined, fallen_list: undefined, tabs: undefined,
        sort_b: undefined, filter_b: undefined, search_i: undefined,
        cap_l: undefined, act_l: undefined,
        name_l: undefined, kind_l: undefined, state_l: undefined, level_l: undefined, xp_bar: undefined, xp_l: undefined,
        hp_bar: undefined, hp_l: undefined, dmg_l: undefined, trait_l: array_create(3, undefined), bond_bar: undefined, bond_l: undefined,
        kills_l: undefined, tier_l: undefined, evo_l: undefined, origin_l: undefined, none_l: undefined, det_box: undefined,
        b_summon: undefined, b_store: undefined, b_mark: undefined, b_marks: undefined, b_rename: undefined, b_evolve: undefined,
        b_dismantle: undefined, b_release: undefined, b_stance: undefined, mark_l: undefined,
        c_stance: undefined, c_hold: undefined, c_follow: undefined, c_form: undefined, c_recall: undefined
    };
}

function ui_legion__build(_S) {
    var _M = _S.data;
    var _P = ui_box(_S.root, UiLayout.VSTACK, "panel_stone", 6, 10);
    ui_set_anchor(_P, 0.5, 0.5);
    var _top = ui_box(_P, UiLayout.HSTACK, "", 8, 0);
    // ---------------- A: tabs, roster, capacity
    var _A = ui_box(_top, UiLayout.VSTACK, "", 3, 0);
    var _hd = ui_box(_A, UiLayout.HSTACK, "", 12, 0);
    ui_label(_hd, T("legion.ui.title"), FontSize.TITLE, "title");
    _M.tabs = ui_tabs(_hd, [T("legion.ui.roster"), T("legion.ui.fallen")], ui_legion__on_tab);
    _M.pane_roster = ui_box(_A, UiLayout.VSTACK, "", 3, 0);
    var _fr = ui_box(_M.pane_roster, UiLayout.HSTACK, "", 4, 0);
    _M.sort_b = ui_button(_fr, "", ui_legion__on_sort);
    _M.filter_b = ui_button(_fr, "", ui_legion__on_filter);
    _M.search_i = ui_input(_M.pane_roster, "", 16, T("legion.ui.search"), UI_LEG_A_W - 12);
    _M.search_i.on_change = function(_w, _t) {
        var _m = _w.screen.data;
        _m.search = string_lower(_t);
        _m.ui_ver += 1;
    };
    _M.scroll = ui_scroll(_M.pane_roster, 0, 1);
    ui_set_size(_M.scroll, UI_LEG_A_W, UI_LEG_GRID_H);
    _M.empty_l = ui_label(_M.pane_roster, "", FontSize.BODY, "muted", UI_LEG_A_W - 8);
    var _cap = ui_box(_M.pane_roster, UiLayout.NONE, "", 0, 0);
    ui_set_size(_cap, UI_LEG_A_W - 10, 12);
    _cap.on_draw = ui_legion__draw_capacity;
    _M.cap_l = ui_label(_M.pane_roster, "", FontSize.BODY, "text");
    _M.act_l = ui_label(_M.pane_roster, "", FontSize.BODY, "text");
    _M.pane_fallen = ui_box(_A, UiLayout.VSTACK, "", 3, 0);
    _M.fallen_list = ui_list(_M.pane_fallen, [], undefined);
    ui_set_size(_M.fallen_list, UI_LEG_FALLEN_W, UI_LEG_GRID_H + 60);
    ui_widget_set_shown(_M.pane_fallen, false);
    // ---------------- B: details
    var _B = ui_box(_top, UiLayout.VSTACK, "panel_glass", 2, 5);
    ui_set_size(_B, UI_LEG_B_W, 0);
    _M.col_b = _B;
    _M.name_l = ui_label(_B, "", FontSize.BODY, "accent");
    _M.none_l = ui_label(_B, T("legion.ui.none"), FontSize.BODY, "muted");
    _M.det_box = ui_box(_B, UiLayout.VSTACK, "", 2, 0);
    var _D = _M.det_box;
    _M.kind_l = ui_label(_D, "", FontSize.BODY, "text");
    _M.state_l = ui_label(_D, "", FontSize.BODY, "muted");
    _M.level_l = ui_label(_D, "", FontSize.BODY, "text");
    _M.xp_bar = ui_bar(_D, "xp", 0, true, UI_LEG_B_W - 14);
    _M.xp_l = ui_label(_D, "", FontSize.BODY, "muted");
    _M.hp_bar = ui_bar(_D, "hp", 1, true, UI_LEG_B_W - 14);
    _M.hp_l = ui_label(_D, "", FontSize.BODY, "text");
    _M.dmg_l = ui_label(_D, "", FontSize.BODY, "text");
    for (var _t = 0; _t < 3; _t++) {
        var _tl = ui_label(_D, "", FontSize.BODY, "good");
        _tl.focusable = true;
        _tl.on_draw = function(_w, _x, _y) { if (_w.focused) render_rect_outline(_x - 1, _y, _w.ww + 2, _w.wh, ui_theme_colour("focus"), 1); };
        _M.trait_l[_t] = _tl;
    }
    _M.bond_bar = ui_bar(_D, "soul", 0, true, UI_LEG_B_W - 14);
    _M.bond_l = ui_label(_D, "", FontSize.BODY, "text");
    _M.kills_l = ui_label(_D, "", FontSize.BODY, "text");
    _M.tier_l = ui_label(_D, "", FontSize.BODY, "muted");
    _M.evo_l = ui_label(_D, "", FontSize.BODY, "accent", UI_LEG_B_W - 14);
    _M.origin_l = ui_label(_D, "", FontSize.BODY, "muted", UI_LEG_B_W - 14);
    // ---------------- C: actions
    var _C = ui_box(_top, UiLayout.VSTACK, "", 2, 0);
    ui_set_size(_C, UI_LEG_C_W, 0);
    _M.col_c = _C;
    _M.b_summon = ui_legion__btn(_C, T("legion.ui.summon"), ui_legion__on_summon);
    _M.b_store = ui_legion__btn(_C, T("legion.ui.store"), ui_legion__on_store);
    _M.b_mark = ui_legion__btn(_C, T("legion.ui.mark"), ui_legion__on_mark);
    _M.b_marks = ui_legion__btn(_C, T("legion.ui.mark_all"), ui_legion__on_marks);
    _M.mark_l = ui_label(_C, "", FontSize.BODY, "muted");
    _M.b_rename = ui_legion__btn(_C, T("legion.ui.rename"), ui_legion__on_rename);
    _M.b_evolve = ui_legion__btn(_C, T("legion.ui.evolve"), ui_legion__on_evolve);
    _M.b_stance = ui_legion__btn(_C, "", ui_legion__on_stance);
    _M.b_dismantle = ui_legion__btn(_C, T("legion.ui.dismantle"), ui_legion__on_dismantle);
    _M.b_release = ui_legion__btn(_C, T("legion.ui.release"), ui_legion__on_release);
    // ---------------- bottom: commands
    var _cm = ui_box(_P, UiLayout.HSTACK, "", 4, 0);
    _M.c_stance = ui_button(_cm, "", ui_legion__on_cmd_stance);
    _M.c_hold = ui_button(_cm, "", ui_legion__on_cmd_hold, "hold");
    _M.c_follow = ui_button(_cm, "", ui_legion__on_cmd_follow);
    _M.c_form = ui_button(_cm, "", ui_legion__on_cmd_form);
    _M.c_recall = ui_button(_cm, T("legion.ui.cmd_recall"), ui_legion__on_cmd_recall, "recall");
    ui_button(_cm, T("legion.ui.close"), function(_w) { ui_pop(_w.screen); });
    ui_legion__refresh(_S, true);
}

function ui_legion__btn(_parent, _text, _fn) {
    var _b = ui_button(_parent, _text, _fn);
    _b.req_w = -1;
    return _b;
}

// ---------------------------------------------------------------------------------------------------------------
// Updates
// ---------------------------------------------------------------------------------------------------------------

/// The game is paused: nothing moves, so the screen refreshes only when the legion's change counter or the screen's
/// own state (selection, marks, sort, filter, search) changed.
function ui_legion__update(_S, _dt) {
    var _M = _S.data;
    if (actor_player_hero() == undefined) { ui_pop(_S); return; }
    ui_legion__refresh(_S, false);
}

function ui_legion__refresh(_S, _force) {
    var _M = _S.data;
    var _G = global.__legion;
    if (!_force && _G.ver == _M.ver_seen && _M.ui_ver == _M.ui_seen) return;
    var _rebuild = _force || _G.ver != _M.ver_seen || _M.ui_ver != _M.ui_seen;
    _M.ver_seen = _G.ver;
    _M.ui_seen = _M.ui_ver;
    if (_M.sel >= 0 && legion_entry(_M.sel) == undefined) _M.sel = -1;
    // marks of minions that no longer exist are dropped
    var _mk = variable_struct_get_names(_M.marks);
    for (var _k = 0; _k < array_length(_mk); _k++) if (legion_entry(real(_mk[_k])) == undefined) { variable_struct_remove(_M.marks, _mk[_k]); }
    _M.mark_n = array_length(variable_struct_get_names(_M.marks));
    if (_rebuild) ui_legion__rebuild_grid(_S);
    ui_legion__refresh_texts(_S);
    ui_legion__refresh_details(_S);
    ui_legion__refresh_fallen(_S);
}

/// Sort / filter / search texts, capacity labels, command buttons.
function ui_legion__refresh_texts(_S) {
    var _M = _S.data;
    var _G = global.__legion;
    var _h = actor_player_hero();
    ui_widget_set_text(_M.sort_b, T("legion.ui.sort", [T("legion.ui.sort_by." + legion_sort_modes()[_M.sort])]));
    ui_widget_set_text(_M.filter_b, T("legion.ui.filter", [T("legion.ui.filter_by." + legion_filter_modes()[_M.filter])]));
    var _cap = (_h != undefined) ? legion_capacity_max(_h) : 0, _used = legion_used();
    var _lim = (_h != undefined) ? legion_active_limit(_h) : 0;
    var _over = _used > _cap;
    ui_widget_set_text(_M.cap_l, (_over ? "[c=bad]" : "") + T("legion.ui.capacity", [_used, _cap]) + (_over ? ("  " + T("legion.ui.over") + "[/c]") : ""));
    ui_widget_set_text(_M.act_l, T("legion.ui.active", [legion_active_count(), _lim]));
    ui_widget_set_text(_M.c_stance, T("legion.ui.cmd_stance", [T("legion.stance." + _G.set.stance)]));
    _M.c_stance.icon = legion_stance_icon(_G.set.stance);
    ui_widget_set_text(_M.c_hold, T("legion.ui.cmd_hold", [T(_G.set.hold ? "legion.ui.on" : "legion.ui.off")]));
    ui_widget_set_text(_M.c_follow, T("legion.ui.cmd_follow", [T("legion.distance." + string(_G.set.follow))]));
    ui_widget_set_text(_M.c_form, T("legion.ui.cmd_formation", [T("legion.formation." + _G.set.formation)]));
    ui_widget_set_enabled(_M.c_recall, _G.recall_cd <= 0);
    ui_widget_set_text(_M.mark_l, (_M.mark_n > 0) ? T("legion.ui.marked", [_M.mark_n]) : "");
    ui_widget_set_text(_M.b_marks, (_M.mark_n > 0) ? T("legion.ui.clear_marks") : T("legion.ui.mark_all"));
}

/// Rebuilds the grid of cells for the current sort / filter / search (the focused minion stays focused).
function ui_legion__rebuild_grid(_S) {
    var _M = _S.data;
    var _keep = -1;
    var _f = ui_focus_get(_S);
    if (_f != undefined && _f.name == "cell") _keep = _f.data[$ "id"];
    if (_M.grid != undefined) ui_remove(_M.grid);
    _M.grid = ui_grid(_M.scroll, UI_LEG_COLS, 2, true);
    _M.cells = [];
    legion_view(legion_sort_modes()[_M.sort], legion_filter_modes()[_M.filter], _M.search, _M.view);
    var _focus_w = undefined;
    for (var _i = 0; _i < array_length(_M.view); _i++) {
        var _e = _M.view[_i];
        var _c = ui_box(_M.grid, UiLayout.NONE, "", 0, 0);
        ui_set_size(_c, UI_LEG_CELL_W, UI_LEG_CELL_H);
        _c.name = "cell";
        _c.focusable = true;
        _c.data = _e;
        _c.text = string(_e.level);
        _c.run = ui_text_run(_c.text, FontSize.BODY, 0);
        _c.on_activate = ui_legion__on_cell;
        _c.on_draw = ui_legion__draw_cell;
        _c.tooltip = ui_legion__cell_tip(_e);
        array_push(_M.cells, _c);
        if (_e[$ "id"] == _keep) _focus_w = _c;
    }
    var _empty = (array_length(_M.view) == 0);
    ui_widget_set_shown(_M.scroll, !_empty);
    ui_widget_set_shown(_M.empty_l, _empty);
    if (_empty) ui_widget_set_text(_M.empty_l, (array_length(legion_entries()) == 0) ? T("legion.ui.empty") : T("legion.ui.no_match"));
    if (_focus_w != undefined) ui_focus_set(_focus_w, false);
}

function ui_legion__cell_tip(_e) {
    var _D = actor_def(_e.undead_def);
    return _e.name + "\n" + T("legion.hud.name", [(_D != undefined) ? T(_D.name_key) : _e.species, _e.level]);
}

function ui_legion__refresh_details(_S) {
    var _M = _S.data;
    var _e = (_M.sel >= 0) ? legion_entry(_M.sel) : undefined;
    var _has = (_e != undefined);
    ui_widget_set_shown(_M.none_l, !_has);
    ui_widget_set_shown(_M.det_box, _has);
    ui_widget_set_text(_M.name_l, _has ? _e.name : "");
    var _targets = ui_legion__targets(_S);
    var _can_summon = false, _can_store = false;
    for (var _t = 0; _t < array_length(_targets); _t++) {
        if (legion_summon_check(_targets[_t]) == "") _can_summon = true;
        var _te = legion_entry(_targets[_t]);
        if (_te != undefined && _te.state == "active") _can_store = true;
    }
    ui_widget_set_enabled(_M.b_summon, _can_summon);
    ui_widget_set_enabled(_M.b_store, _can_store);
    ui_widget_set_enabled(_M.b_mark, _has);
    ui_widget_set_text(_M.b_mark, (_has && variable_struct_exists(_M.marks, string(_M.sel))) ? T("legion.ui.unmark") : T("legion.ui.mark"));
    ui_widget_set_enabled(_M.b_marks, array_length(_M.view) > 0 || _M.mark_n > 0);
    ui_widget_set_enabled(_M.b_rename, _has);
    ui_widget_set_enabled(_M.b_dismantle, _has);
    ui_widget_set_enabled(_M.b_release, _has);
    ui_widget_set_enabled(_M.b_stance, _has);
    if (!_has) {
        ui_widget_set_enabled(_M.b_evolve, false);
        _M.b_evolve.tooltip = "";
        ui_widget_set_text(_M.b_stance, T("legion.ui.stance_of", [T("legion.ui.stance_group")]));
        return;
    }
    var _D = actor_def(_e.undead_def);
    var _h = actor_player_hero();
    var _calc = legion_calc(_e);
    ui_widget_set_text(_M.kind_l, ((_D != undefined) ? T(_D.name_key) : _e.species) + "  " + T("legion.ui.tier", [_e.tier, legion_tier_cost(_e.tier)]));
    ui_widget_set_text(_M.state_l, _e.broken ? "[c=bad]" + T("legion.ui.state.broken") + "[/c]" : T("legion.ui.state." + _e.state));
    var _cap = legion_level_cap(_h);
    ui_widget_set_text(_M.level_l, T("legion.ui.level", [_e.level, _cap]));
    var _nx = legion_xp_next(_e.level);
    var _atcap = (_nx <= 0 || _e.level >= _cap);
    ui_bar_set(_M.xp_bar, _atcap ? 1 : _e.xp / _nx, true);
    ui_widget_set_text(_M.xp_l, _atcap ? T("legion.ui.xp_cap") : T("legion.ui.xp", [_e.xp, _nx]));
    var _hp = (_e.hp < 0) ? _calc.hp_max : min(_e.hp, _calc.hp_max);
    ui_bar_set(_M.hp_bar, _hp / max(1, _calc.hp_max), true);
    ui_widget_set_text(_M.hp_l, T("legion.ui.hp", [floor(_hp), floor(_calc.hp_max)]));
    ui_widget_set_text(_M.dmg_l, T("legion.ui.dmg", [floor(_calc.dmg + 0.5)]));
    for (var _k = 0; _k < 3; _k++) {
        var _tl = _M.trait_l[_k];
        var _tr = (_k < array_length(_e.traits)) ? legion_trait(_e.traits[_k]) : undefined;
        if (_k == 0 && array_length(_e.traits) == 0) {
            ui_widget_set_shown(_tl, true);
            _tl.focusable = false;
            _tl.tooltip = "";
            ui_widget_set_text(_tl, "[c=muted]" + T("legion.ui.no_traits") + "[/c]");
        } else if (_tr != undefined) {
            ui_widget_set_shown(_tl, true);
            _tl.focusable = true;
            _tl.tooltip = T(_tr.desc_key);
            ui_widget_set_text(_tl, "[c=" + (_tr.good ? "good" : "bad") + "]" + T(_tr.name_key) + "[/c]");
        } else ui_widget_set_shown(_tl, false);
    }
    ui_bar_set(_M.bond_bar, _e.bond / max(1, global.__legion.cfg.bond_max), true);
    ui_widget_set_text(_M.bond_l, T("legion.ui.bond", [floor(_e.bond)]));
    ui_widget_set_text(_M.kills_l, T("legion.ui.kills", [_e.kills]));
    ui_widget_set_text(_M.tier_l, "");
    var _st = legion_evolve_next(_e);
    if (_st != undefined) {
        var _nd = actor_def(_st.def);
        ui_widget_set_text(_M.evo_l, T("legion.ui.next_evo", [(_nd != undefined) ? T(_nd.name_key) : _st.def, _st.level_req, _st.soul_cost]));
    } else ui_widget_set_text(_M.evo_l, T("legion.ui.no_evo"));
    var _o = _e.origin;
    var _kind = is_struct(_o) ? (_o[$ "kind"] ?? "dev") : "dev";
    if (_kind == "corpse") {
        var _row = corpse_species_row(_o[$ "species"] ?? _e.species);
        ui_widget_set_text(_M.origin_l, T("legion.ui.origin.corpse", [(_row != undefined) ? T(_row.name_key) : _e.species, _o[$ "corpse_level"] ?? 1]));
    } else if (_kind == "fallen") {
        var _np = _o.npc;
        ui_widget_set_text(_M.origin_l, T("legion.ui.origin.fallen", [_np.name, T("npc.class." + _np.cls), _np.level_at_death, _np.bio]));
    } else ui_widget_set_text(_M.origin_l, T("legion.ui.origin.dev"));
    var _why = legion_evolve_reasons(_e);
    ui_widget_set_enabled(_M.b_evolve, array_length(_why) == 0);
    var _tip = "";
    for (var _w = 0; _w < array_length(_why); _w++) _tip += ((_w > 0) ? "\n" : "") + _why[_w];
    _M.b_evolve.tooltip = _tip;
    var _ov = _e.stance_override;
    ui_widget_set_text(_M.b_stance, T("legion.ui.stance_of", [(_ov == "") ? T("legion.ui.stance_group") : T("legion.stance." + _ov)]));
}

function ui_legion__refresh_fallen(_S) {
    var _M = _S.data;
    var _H = legion_hall();
    var _items = [];
    for (var _i = array_length(_H) - 1; _i >= 0; _i--) {
        var _r = _H[_i];
        var _row = corpse_species_row(_r.species);
        var _cause = (_r.cause != "") ? T("legion.ui.fallen_cause", [_r.cause]) : T("legion.ui.fallen_unknown");
        array_push(_items, T("legion.ui.fallen_row", [_r.name, _r.level, (_row != undefined) ? T(_row.name_key) : ((actor_def(_r.species) != undefined) ? T(actor_def(_r.species).name_key) : _r.species), _r.kills, _cause, _r.date]));
    }
    if (array_length(_items) == 0) array_push(_items, T("legion.ui.fallen_empty"));
    ui_list_set_items(_M.fallen_list, _items);
}

// ---------------------------------------------------------------------------------------------------------------
// Drawing
// ---------------------------------------------------------------------------------------------------------------

function ui_legion__draw_cell(_w, _x, _y) {
    var _M = _w.screen.data;
    var _e = _w.data;
    var _marked = variable_struct_exists(_M.marks, string(_e[$ "id"]));
    var _col = _e.broken ? "bad" : ((_e.state == "active") ? "good" : "muted");
    render_rect(_x, _y, _w.ww, _w.wh, ui_theme_colour(_col), (_e.state == "active") ? 0.35 : 0.2);
    var _h = legion_portrait(_e.undead_def);
    if (_h >= 0) asset_draw(_h, _x + 14, _y + 25, false, c_white, (_e.state == "active") ? 1 : 0.7, 1);
    ui_text_draw_run(_w.run, _x, _y + _w.wh - 11, ui_theme_colour("text"), 1, 1, _w.ww - 1, UiFx.OUTLINE, ui_theme_colour("shadow"));
    if (_marked) asset_draw(ui_icon("check"), _x + 1, _y + 1, false, c_white, 1, 1);
    if (_e[$ "id"] == _M.sel) render_rect_outline(_x, _y, _w.ww, _w.wh, ui_theme_colour("accent"), 1);
    if (_w.focused) render_rect_outline(_x - 1, _y - 1, _w.ww + 2, _w.wh + 2, ui_theme_colour("focus"), 1);
}

/// Capacity bar: one segment per minion (width = tier cost; summoned first, then stored), free space dark, red when
/// the legion is over capacity; the notch marks where the active limit ends.
function ui_legion__draw_capacity(_w, _x, _y) {
    var _E = legion_entries();
    var _h = actor_player_hero();
    var _cap = (_h != undefined) ? legion_capacity_max(_h) : 0;
    var _lim = (_h != undefined) ? legion_active_limit(_h) : 0;
    var _used = legion_used();
    var _total = max(_cap, _used, 1);
    var _px = (_w.ww - 2) / _total;
    var _over = (_used > _cap);
    render_rect(_x, _y, _w.ww, _w.wh, ui_theme_colour("shadow"), 0.85);
    var _pos = 0, _n = 0, _notch = -1;
    for (var _pass = 0; _pass < 2; _pass++) {
        for (var _i = 0; _i < array_length(_E); _i++) {
            var _e = _E[_i];
            if ((_pass == 0) != (_e.state == "active")) continue;
            var _cw = legion_tier_cost(_e.tier);
            var _col = _over ? "bad" : ((_pass == 0) ? "good" : "mana");
            render_rect(_x + 1 + floor(_pos * _px), _y + 2, max(1, floor(_cw * _px) - 1), _w.wh - 4, ui_theme_colour(_col), (_pass == 0) ? 1 : 0.8);
            _pos += _cw;
            _n += 1;
            if (_n == _lim) _notch = _pos;
        }
    }
    if (_notch < 0 && _lim > 0) _notch = _pos;
    if (_notch >= 0) render_rect(_x + 1 + floor(_notch * _px) - 1, _y, 2, _w.wh, ui_theme_colour("title"), 1);
    if (_cap < _total) render_rect(_x + 1 + floor(_cap * _px), _y, 1, _w.wh, ui_theme_colour("bad"), 1);
    render_rect_outline(_x, _y, _w.ww, _w.wh, ui_theme_colour(_over ? "bad" : "muted"), 1);
}

// ---------------------------------------------------------------------------------------------------------------
// Actions
// ---------------------------------------------------------------------------------------------------------------

/// Marked minions, else the selected one.
function ui_legion__targets(_S) {
    var _M = _S.data;
    var _out = [];
    if (_M.mark_n > 0) {
        for (var _i = 0; _i < array_length(_M.view); _i++) {
            var _id = _M.view[_i][$ "id"];
            if (variable_struct_exists(_M.marks, string(_id))) array_push(_out, _id);
        }
        var _all = legion_entries();
        for (var _j = 0; _j < array_length(_all); _j++) {          // marks hidden by the filter still count
            var _id2 = _all[_j][$ "id"];
            if (variable_struct_exists(_M.marks, string(_id2)) && array_get_index(_out, _id2) < 0) array_push(_out, _id2);
        }
    } else if (_M.sel >= 0) array_push(_out, _M.sel);
    return _out;
}

function ui_legion__on_cell(_w) {
    var _M = _w.screen.data;
    var _id = _w.data[$ "id"];
    _M.sel = _id;
    if (keyboard_check(vk_shift) || keyboard_check(vk_control)) ui_legion__toggle_mark(_M, _id);
    _M.ui_ver += 1;
}

function ui_legion__toggle_mark(_M, _id) {
    var _k = string(_id);
    if (variable_struct_exists(_M.marks, _k)) variable_struct_remove(_M.marks, _k);
    else _M.marks[$ _k] = true;
}

function ui_legion__on_mark(_w) {
    var _M = _w.screen.data;
    if (_M.sel < 0) return;
    ui_legion__toggle_mark(_M, _M.sel);
    _M.ui_ver += 1;
}

function ui_legion__on_marks(_w) {
    var _M = _w.screen.data;
    if (_M.mark_n > 0) _M.marks = {};
    else for (var _i = 0; _i < array_length(_M.view); _i++) _M.marks[$ string(_M.view[_i][$ "id"])] = true;
    _M.ui_ver += 1;
}

function ui_legion__on_summon(_w) {
    var _S = _w.screen;
    var _t = ui_legion__targets(_S);
    var _done = 0, _why = "";
    for (var _i = 0; _i < array_length(_t); _i++) {
        var _r = legion_summon_instant(_t[_i]);
        if (_r == "") _done += 1;
        else if (_why == "" && _r != "not_stored") _why = _r;
    }
    if (_why != "" && _done < array_length(_t)) ui_toast(T("legion.msg.refused", [T("legion.reason." + _why)]), "warn");
    _S.data.ui_ver += 1;
}

function ui_legion__on_store(_w) {
    var _S = _w.screen;
    var _t = ui_legion__targets(_S);
    for (var _i = 0; _i < array_length(_t); _i++) legion_store(_t[_i]);
    _S.data.ui_ver += 1;
}

function ui_legion__on_sort(_w) {
    var _M = _w.screen.data;
    _M.sort = (_M.sort + 1) mod array_length(legion_sort_modes());
    _M.ui_ver += 1;
}

function ui_legion__on_filter(_w) {
    var _M = _w.screen.data;
    _M.filter = (_M.filter + 1) mod array_length(legion_filter_modes());
    _M.ui_ver += 1;
}

function ui_legion__on_tab(_w, _ix) {
    var _M = _w.screen.data;
    _M.tab = _ix;
    var _roster = (_ix == 0);
    ui_widget_set_shown(_M.pane_roster, _roster);
    ui_widget_set_shown(_M.pane_fallen, !_roster);
    ui_widget_set_shown(_M.col_b, _roster);
    ui_widget_set_shown(_M.col_c, _roster);
    _M.ui_ver += 1;
}

function ui_legion__on_stance(_w) {
    var _M = _w.screen.data;
    var _e = legion_entry(_M.sel);
    if (_e == undefined) return;
    var _s = ["", "defensive", "aggressive", "support", "passive"];
    legion_command("stance", _s[(array_get_index(_s, _e.stance_override) + 1) mod array_length(_s)], _M.sel);
    legion__touch();
}

function ui_legion__on_evolve(_w) {
    var _M = _w.screen.data;
    if (legion_evolve(_M.sel) != "") ui_toast(T("legion.msg.refused", [T("legion.evo.last")]), "warn");
}

function ui_legion__on_cmd_stance(_w) {
    var _G = global.__legion;
    var _s = legion_stances();
    legion_command("stance", _s[(array_get_index(_s, _G.set.stance) + 1) mod array_length(_s)]);
    legion__touch();
}

function ui_legion__on_cmd_hold(_w) {
    legion_command("hold", !global.__legion.set.hold);
    legion__touch();
}

function ui_legion__on_cmd_follow(_w) {
    legion_command("follow", (global.__legion.set.follow + 1) mod 3);
    legion__touch();
}

function ui_legion__on_cmd_form(_w) {
    var _f = legion_formations();
    legion_command("formation", _f[(array_get_index(_f, global.__legion.set.formation) + 1) mod array_length(_f)]);
    legion__touch();
}

function ui_legion__on_cmd_recall(_w) {
    legion_command("recall");
    legion__touch();
}

function ui_legion__on_release(_w) {
    var _e = legion_entry(_w.screen.data.sel);
    if (_e == undefined) return;
    var _S = _w.screen;
    ui_legion_confirm(T("legion.ui.release_title", [_e.name]), T("legion.ui.release_body", [_e.name]),
        [T("legion.ui.yes"), T("legion.ui.no")], method({ S: _S, eid: _e[$ "id"] }, function(_i) {
            if (_i == 0) { legion_release(eid); S.data.sel = -1; S.data.ui_ver += 1; }
        }));
}

function ui_legion__on_dismantle(_w) {
    var _e = legion_entry(_w.screen.data.sel);
    if (_e == undefined) return;
    var _S = _w.screen;
    var _souls = legion_dismantle_souls(_e.souls_invested, _e.tier);
    ui_legion_confirm(T("legion.ui.dismantle_title", [_e.name]), T("legion.ui.dismantle_body", [_e.name, _souls]),
        [T("legion.ui.yes"), T("legion.ui.no")], method({ S: _S, eid: _e[$ "id"] }, function(_i) {
            if (_i == 0) { legion_dismantle(eid); S.data.sel = -1; S.data.ui_ver += 1; }
        }));
}

function ui_legion__on_rename(_w) {
    var _e = legion_entry(_w.screen.data.sel);
    if (_e == undefined) return;
    ui_push(ui_legion_rename_screen(_w.screen, _e[$ "id"], _e.name));
}

/// @function ui_legion_rename_screen(parent_screen, entry_id, current_name)
/// @description Small modal: a text field (1 to 16 characters) with OK / Cancel.
/// @returns {Struct}
function ui_legion_rename_screen(_parent, _id, _name) {
    var _S = new UiScreen("legion_rename", { modal: true, transparent: true, dim: true });
    _S.data = { parent: _parent, id: _id, name: _name, input: undefined, err: undefined };
    _S.on_push = function(_s) {
        var _P = ui_box(_s.root, UiLayout.VSTACK, "panel_parchment", 6);
        ui_set_anchor(_P, 0.5, 0.5);
        ui_label(_P, T("legion.ui.rename_title"), FontSize.BODY, "ink");
        ui_label(_P, T("legion.ui.rename_hint"), FontSize.BODY, "ink");
        _s.data.input = ui_input(_P, _s.data.name, global.__legion.cfg.name_max, "", 150);
        _s.data.err = ui_label(_P, "", FontSize.BODY, "bad");
        var _row = ui_box(_P, UiLayout.HSTACK, "", 4);
        _row.ax = 1;
        ui_button(_row, T("legion.ui.ok"), function(_b) {
            var _sc = _b.screen;
            var _r = legion_rename(_sc.data.id, _sc.data.input.text);
            if (_r == "") { _sc.data.parent.data.ui_ver += 1; ui_pop(_sc); }
            else ui_widget_set_text(_sc.data.err, T("legion.ui.rename_hint"));
        });
        ui_button(_row, T("legion.ui.cancel"), function(_b) { ui_pop(_b.screen); });
    };
    return _S;
}

/// @function ui_legion_confirm(title, body, buttons, callback)
/// @description Like ui_modal_open, but light text on the dark stone panel with the TITLE font for the question (the
///              parchment dialog was too small and low-contrast to read). callback(index), -1 on back.
/// @returns {Struct}
function ui_legion_confirm(_title, _body, _buttons, _cb) {
    var _S = new UiScreen("legion_confirm", { modal: true, transparent: true, dim: true, closable: false });
    _S.data = { title: _title, body: _body, buttons: _buttons, cb: _cb };
    _S.on_push = function(_s) {
        var _P = ui_box(_s.root, UiLayout.VSTACK, "panel_stone", 8, 12);
        ui_set_anchor(_P, 0.5, 0.5);
        ui_label(_P, _s.data.title, FontSize.TITLE, "title", 280);
        ui_label(_P, _s.data.body, FontSize.TITLE, "text", 280);
        // three or more buttons would not fit side by side in TITLE font: stack them
        var _many = array_length(_s.data.buttons) > 2;
        var _row = ui_box(_P, _many ? UiLayout.VSTACK : UiLayout.HSTACK, "", _many ? 4 : 8);
        _row.ax = _many ? 0.5 : 1;
        for (var _i = 0; _i < array_length(_s.data.buttons); _i++) {
            var _b = ui_button(_row, _s.data.buttons[_i], function(_w) {
                var _sc = _w.screen;
                ui_pop(_sc);
                if (is_callable(_sc.data.cb)) _sc.data.cb(_w.data);
            });
            _b.data = _i;
            _b.req_w = _many ? 160 : 70;
            _b.font = FontSize.TITLE;
        }
    };
    _S.on_back = function(_s) {
        ui_pop(_s);
        if (is_callable(_s.data.cb)) _s.data.cb(-1);
        return true;
    };
    ui_push(_S);
    return _S;
}
