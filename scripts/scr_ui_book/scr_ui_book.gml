/// scr_ui_book (IDE folder UI) — Step 27 Skill Book screen (action `skill_book`, B; pauses the game).
/// Tabs: one per school that has spells (empty schools hidden), then Favourites and Recent. Left: the spell rows (icon,
/// name, level n/10, XP bar, 10 mastery pips with the 5th and 10th gold, favourite star, pulsing evolution badge); unknown
/// spells are greyed with an unlock hint. Right: the detail pane (description, numbers from the Step 22 resolver with the
/// next-level deltas, a 10-level table, XP, passives, evolutions). Bottom: the 8 hotbar slots (drag-and-drop targets) and
/// the three saved loadouts. Drag a row onto a slot, slot onto slot to swap, off the bar to clear; keys 1-8 assign the
/// selected spell; right-click a row for a menu. Layout fits 640 x 360 (BODY font only). Docs: docs/systems/spells.md.

#macro UI_BOOK_LIST_W   262
#macro UI_BOOK_DET_W    344
#macro UI_BOOK_ROW_H    26
#macro UI_BOOK_LIST_H   214
#macro UI_BOOK_COL_W    28
#macro UI_BOOK_OWNER    "ui_book"

/// @function ui_book_init()
/// @description Boot, after ui_init and spell_init. The screen is built on open.
function ui_book_init() {
    global.__uibook = { opened: 0, open_us: 0, sort_mode: 0 };
}

/// @function ui_book_toggle()
/// @description B: opens the Skill Book over PLAYING (no other screen open, a hero exists) or closes it. It may open
///              during a cast: hotbar changes then wait for the cast to end (spell_hotbar_assign).
function ui_book_toggle() {
    var _S = ui_find_screen("skill_book");
    if (_S != undefined) { ui_pop(_S); return; }
    if (ui_top() != undefined) return;
    if (actor_player_hero() == undefined) return;
    ui_push(ui_book_screen());
}

/// @function ui_book_screen()
/// @returns {Struct} A new Skill Book screen (modal, pauses the game)
function ui_book_screen() {
    var _S = new UiScreen("skill_book", { modal: true, pauses_game: true, dim: true });
    _S.data = ui_book_model();
    _S.on_push = ui_book__build;
    _S.on_update = ui_book__update;
    _S.on_pop = ui_book__on_pop;
    global.__uibook.opened += 1;
    return _S;
}

/// @function ui_book_model()
/// @description Screen state without widgets.
/// @returns {Struct}
function ui_book_model() {
    return {
        tab: 0, tab_defs: [], sort: 0, locked: true, sel: "", ver: 0, seen: -1, ids: [], rows: [],
        dkey: "", dcache: {}, table: { runs: [], head: [], cur: 0, rows: 0 },
        tabs: undefined, head_l: undefined, emb_w: undefined, badge_l: undefined, scroll: undefined, list: undefined, empty_l: undefined,
        b_locked: undefined, b_sort: undefined, d_box: undefined, d_name: undefined, d_meta: undefined, d_desc: undefined, d_hint: undefined,
        d_nums: undefined, d_nums2: undefined, d_nums_box: undefined, d_table: undefined, d_bar: undefined, d_xp: undefined, d_pas: undefined, d_evo: undefined, d_none: undefined,
        b_evo: undefined, b_fav: undefined, b_assign: undefined, slots: array_create(SPELL_SLOTS, undefined),
        lo_load: array_create(SPELL_LOADOUTS, undefined), lo_save: array_create(SPELL_LOADOUTS, undefined), lo_name: array_create(SPELL_LOADOUTS, undefined),
        lo_ver: -1
    };
}

// =====================================================================================
// Build
// =====================================================================================

function ui_book__build(_S) {
    var _M = _S.data;
    var _t0 = get_timer();
    evt_on("spell_level_up", UI_BOOK_OWNER, function(_p) { var _s = ui_find_screen("skill_book"); if (_s != undefined) _s.data.ver += 1; });
    evt_on("spell_learned", UI_BOOK_OWNER, function(_p) { var _s = ui_find_screen("skill_book"); if (_s != undefined) _s.data.ver += 1; });
    evt_on("spell_evolved", UI_BOOK_OWNER, function(_p) { var _s = ui_find_screen("skill_book"); if (_s != undefined) _s.data.ver += 1; });
    evt_on("hotbar_changed", UI_BOOK_OWNER, function(_p) { var _s = ui_find_screen("skill_book"); if (_s != undefined) _s.data.ver += 1; });
    ui_book__tab_defs(_M);
    var _P = ui_box(_S.root, UiLayout.VSTACK, "panel_stone", 3, 6);
    ui_set_anchor(_P, 0.5, 0.5);
    // ---------------- header: title, badge, toggles, close
    var _hd = ui_box(_P, UiLayout.HSTACK, "", 8, 0);
    ui_label(_hd, T("book.title"), FontSize.TITLE, "title");
    _M.badge_l = ui_label(_hd, "", FontSize.BODY, "accent");
    _M.b_locked = ui_button(_hd, "", ui_book__on_locked);
    _M.b_sort = ui_button(_hd, "", ui_book__on_sort);
    ui_button(_hd, T("book.close"), function(_w) { ui_pop(_w.screen); });
    // ---------------- tabs and the school line
    var _labels = [];
    for (var _i = 0; _i < array_length(_M.tab_defs); _i++) array_push(_labels, _M.tab_defs[_i].label);
    _M.tabs = ui_tabs(_P, _labels, ui_book__on_tab);
    var _hl = ui_box(_P, UiLayout.HSTACK, "", 4, 0);
    _M.emb_w = ui_icon_w(_hl, -1, 16);
    _M.head_l = ui_label(_hl, "", FontSize.BODY, "text");
    // ---------------- body: list | detail
    var _body = ui_box(_P, UiLayout.HSTACK, "", 6, 0);
    var _L = ui_box(_body, UiLayout.VSTACK, "", 2, 0);
    _M.scroll = ui_scroll(_L, 0, 1);
    ui_set_size(_M.scroll, UI_BOOK_LIST_W, UI_BOOK_LIST_H);
    _M.empty_l = ui_label(_L, "", FontSize.BODY, "muted", UI_BOOK_LIST_W - 8);
    var _D = ui_box(_body, UiLayout.VSTACK, "panel_glass", 2, 5);
    ui_set_size(_D, UI_BOOK_DET_W, 0);
    _M.d_box = _D;
    _M.d_name = ui_label(_D, "", FontSize.BODY, "accent");
    _M.d_none = ui_label(_D, T("book.pick"), FontSize.BODY, "muted", UI_BOOK_DET_W - 14);
    _M.d_meta = ui_label(_D, "", FontSize.BODY, "muted", UI_BOOK_DET_W - 14);
    _M.d_desc = ui_label(_D, "", FontSize.BODY, "text", UI_BOOK_DET_W - 14);
    _M.d_hint = ui_label(_D, "", FontSize.BODY, "warn", UI_BOOK_DET_W - 14);
    var _nr = ui_box(_D, UiLayout.HSTACK, "", 10, 0);
    _M.d_nums_box = _nr;
    _M.d_nums = ui_label(_nr, "", FontSize.BODY, "text", 160);
    _M.d_nums2 = ui_label(_nr, "", FontSize.BODY, "text", 160);
    _M.d_table = ui_box(_D, UiLayout.NONE, "", 0, 0);
    ui_set_size(_M.d_table, UI_BOOK_DET_W - 14, 4 * 11 + 2);
    _M.d_table.on_draw = ui_book__draw_table;
    _M.d_bar = ui_bar(_D, "xp", 0, true, UI_BOOK_DET_W - 16);
    _M.d_xp = ui_label(_D, "", FontSize.BODY, "muted", UI_BOOK_DET_W - 14);
    _M.d_pas = ui_label(_D, "", FontSize.BODY, "text", UI_BOOK_DET_W - 14);
    _M.d_evo = ui_label(_D, "", FontSize.BODY, "text", UI_BOOK_DET_W - 14);
    var _br = ui_box(_D, UiLayout.HSTACK, "", 4, 0);
    _M.b_evo = ui_button(_br, T("book.btn.evo"), ui_book__on_evo);
    _M.b_fav = ui_button(_br, T("book.btn.fav"), ui_book__on_fav);
    _M.b_assign = ui_button(_br, T("book.btn.assign"), ui_book__on_assign);
    // ---------------- bottom: hotbar slots + loadouts
    var _bot = ui_box(_P, UiLayout.HSTACK, "", 10, 0);
    var _hb = ui_box(_bot, UiLayout.VSTACK, "", 1, 0);
    ui_label(_hb, T("book.hotbar"), FontSize.BODY, "muted");
    var _row = ui_box(_hb, UiLayout.HSTACK, "", 2, 0);
    for (var _s = 0; _s < SPELL_SLOTS; _s++) {
        var _sl = ui_slot(_row);
        _sl.data = { slot: _s };
        _sl.name = "slot";
        _sl.drag_source = ui_book__slot_drag;
        _sl.drop_accepts = ui_book__slot_accepts;
        _sl.on_drop = ui_book__slot_drop;
        _sl.on_drag_end = ui_book__slot_drag_end;
        _sl.on_context = ui_book__slot_context;
        _sl.on_draw = ui_book__draw_slot;
        _sl.on_activate = ui_book__slot_activate;
        _M.slots[_s] = _sl;
    }
    var _lo = ui_box(_bot, UiLayout.VSTACK, "", 2, 0);
    ui_label(_lo, T("book.loadouts"), FontSize.BODY, "muted");
    for (var _n = 0; _n < SPELL_LOADOUTS; _n++) {
        var _lr = ui_box(_lo, UiLayout.HSTACK, "", 3, 0);
        var _b1 = ui_button(_lr, "", ui_book__on_lo_load);
        _b1.data = _n; _b1.req_w = 96;
        _b1.on_context = ui_book__on_lo_context;
        var _b2 = ui_button(_lr, T("book.loadout.save"), ui_book__on_lo_save);
        _b2.data = _n;
        var _b3 = ui_button(_lr, T("book.loadout.rename"), ui_book__on_lo_rename);
        _b3.data = _n;
        _M.lo_load[_n] = _b1; _M.lo_save[_n] = _b2; _M.lo_name[_n] = _b3;
    }
    ui_book__tab_select(_S, 0);
    global.__uibook.open_us = get_timer() - _t0;
}

/// The tabs: schools with at least one spell the player may see (dev spells count only once known), then Favourites, Recent.
function ui_book__tab_defs(_M) {
    var _sc = spell_schools();
    _M.tab_defs = [];
    for (var _i = 0; _i < array_length(_sc); _i++) {
        var _any = false, _ids = spell_ids();
        for (var _j = 0; _j < array_length(_ids) && !_any; _j++) {
            var _D = spell_def(_ids[_j]);
            if (_D.school == _sc[_i].id && ui_book__listed(_ids[_j])) _any = true;
        }
        if (_any) array_push(_M.tab_defs, { kind: "school", id: _sc[_i].id, label: T("school." + _sc[_i].id) });
    }
    array_push(_M.tab_defs, { kind: "fav", id: "", label: T("book.tab.fav") });
    array_push(_M.tab_defs, { kind: "recent", id: "", label: T("book.tab.recent") });
}

/// Dev spells are listed only once learned.
function ui_book__listed(_id) {
    var _D = spell_def(_id);
    if (_D == undefined) return false;
    return (array_get_index(_D.tags, "dev") < 0) || spell_knows(_id);
}

// =====================================================================================
// List (tab contents)
// =====================================================================================

function ui_book__cmp(_a, _b) {
    var _Da = spell_def(_a), _Db = spell_def(_b);
    var _m = global.__uibook.sort_mode;
    var _d = 0;
    switch (_m) {
        case 0: _d = ui_book__school_ix(_Da.school) - ui_book__school_ix(_Db.school); if (_d == 0) _d = _Da.tier - _Db.tier; break;
        case 1: _d = _Da.tier - _Db.tier; break;
        case 3: _d = spell_level(_b) - spell_level(_a); break;
        case 4:
            var _ra = array_get_index(spell_recent_list(), _a), _rb = array_get_index(spell_recent_list(), _b);
            if (_ra < 0) _ra = 999;
            if (_rb < 0) _rb = 999;
            _d = _ra - _rb;
            break;
    }
    if (_d != 0) return _d;
    var _na = string_lower(spell_name(_a)), _nb = string_lower(spell_name(_b));
    return (_na < _nb) ? -1 : ((_na > _nb) ? 1 : 0);
}

function ui_book__school_ix(_school) {
    var _sc = spell_schools();
    for (var _i = 0; _i < array_length(_sc); _i++) if (_sc[_i].id == _school) return _i;
    return 99;
}

/// The ids of the current tab, filtered ("Show locked") and sorted.
function ui_book__collect(_M) {
    var _def = _M.tab_defs[clamp(_M.tab, 0, array_length(_M.tab_defs) - 1)];
    var _out = [];
    var _ids = spell_ids();
    if (_def.kind == "recent") {
        var _r = spell_recent_list();
        for (var _i = 0; _i < array_length(_r); _i++) if (spell_exists(_r[_i])) array_push(_out, _r[_i]);
        return _out;                                               // always newest first
    }
    for (var _j = 0; _j < array_length(_ids); _j++) {
        var _id = _ids[_j];
        var _D = spell_def(_id);
        if (_def.kind == "school" && _D.school != _def.id) continue;
        if (_def.kind == "fav" && !spell_fav(_id)) continue;
        if (!ui_book__listed(_id)) continue;
        if (!_M.locked && !spell_knows(_id)) continue;
        array_push(_out, _id);
    }
    global.__uibook.sort_mode = _M.sort;
    array_sort(_out, ui_book__cmp);
    return _out;
}

function ui_book__rebuild_rows(_S) {
    var _M = _S.data;
    var _keep = "";
    var _f = ui_focus_get(_S);
    if (_f != undefined && _f.name == "row") _keep = _f.data;
    if (_M.list != undefined) ui_remove(_M.list);
    _M.list = ui_box(_M.scroll, UiLayout.VSTACK, "", 1, 0);
    _M.rows = [];
    _M.ids = ui_book__collect(_M);
    var _focus_w = undefined;
    for (var _i = 0; _i < array_length(_M.ids); _i++) {
        var _id = _M.ids[_i];
        var _D = spell_def(_id);
        var _w = ui_box(_M.list, UiLayout.NONE, "", 0, 0);
        ui_set_size(_w, UI_BOOK_LIST_W - 10, UI_BOOK_ROW_H);
        _w.name = "row";
        _w.focusable = true;
        _w.data = _id;
        _w.run = ui_text_run(spell_name(_id), FontSize.BODY, 0);
        _w.runs = [ui_text_run(string(spell_level(_id)) + "/10", FontSize.BODY, 0)];
        _w.on_activate = ui_book__on_row;
        _w.on_context = ui_book__on_row_context;
        _w.on_draw_bg = ui_book__draw_row;
        _w.drag_source = ui_book__row_drag;
        _w.tooltip = spell_knows(_id) ? "" : spell_unlock_hint(_id);
        array_push(_M.rows, _w);
        if (_id == _keep) _focus_w = _w;
    }
    var _empty = (array_length(_M.ids) == 0);
    ui_widget_set_shown(_M.scroll, !_empty);
    ui_widget_set_shown(_M.empty_l, _empty);
    if (_empty) {
        var _k = _M.tab_defs[_M.tab].kind;
        ui_widget_set_text(_M.empty_l, T((_k == "fav") ? "book.empty_fav" : ((_k == "recent") ? "book.empty_recent" : "book.empty_tab")));
    }
    if (_M.sel == "" || array_get_index(_M.ids, _M.sel) < 0) _M.sel = (array_length(_M.ids) > 0) ? _M.ids[0] : "";
    if (_focus_w != undefined) ui_focus_set(_focus_w, false);
}

// =====================================================================================
// Update / refresh
// =====================================================================================

function ui_book__update(_S, _dt) {
    var _M = _S.data;
    if (actor_player_hero() == undefined) { ui_pop(_S); return; }
    // selection follows focus (hover in pointer mode): the detail pane shows the spell under the cursor
    var _f = ui_focus_get(_S);
    if (_f != undefined && _f.name == "row" && _f.data != _M.sel) { _M.sel = _f.data; _M.ver += 1; }
    if (!ui_drag_active() && ui_top() == _S && !ui_text_input_active()) {
        // keys 1-8 assign the selected spell to that slot
        for (var _i = 0; _i < SPELL_SLOTS; _i++) {
            if (keyboard_check_pressed(ord("1") + _i) && _M.sel != "") ui_book__assign(_M, _i, _M.sel);
        }
        if (input_pressed("book_fav") && _M.sel != "") ui_book__on_fav(_M.b_fav);
        if (input_pressed("book_evolve") && _M.sel != "") ui_book__on_evo(_M.b_evo);
    }
    if (_M.seen != _M.ver) { _M.seen = _M.ver; ui_book__refresh(_S); }
}

function ui_book__refresh(_S) {
    var _M = _S.data;
    ui_widget_set_text(_M.b_locked, T(_M.locked ? "book.locked_on" : "book.locked_off"));
    ui_widget_set_text(_M.b_sort, T("book.sort", [T("book.sort_by." + string(_M.sort))]));
    ui_book__rebuild_rows(_S);
    var _pend = spell_evolution_pending_total();
    ui_widget_set_text(_M.badge_l, (_pend > 0) ? T("book.badge", [_pend]) : "");
    ui_book__refresh_head(_M);
    ui_book__refresh_detail(_M);
    ui_book__refresh_bottom(_M);
}

function ui_book__refresh_head(_M) {
    var _def = _M.tab_defs[_M.tab];
    if (_def.kind == "school") {
        var _lv = spell_school_levels(_def.id);
        var _a = round(spell_affinity_of(_lv) * 1000) / 10;
        ui_widget_set_text(_M.head_l, T("book.head", [_lv, _a, T("school." + _def.id)]));
        _M.emb_w.icon = asset_frame("ui/tree_emblem/" + _def.id);
    } else {
        ui_widget_set_text(_M.head_l, T((_def.kind == "fav") ? "book.head_fav" : "book.head_recent"));
        _M.emb_w.icon = -1;
    }
}

// ---- detail pane ----------------------------------------------------------------------------------------------

/// Number text: whole numbers plain, otherwise one decimal (6 -> 5.8).
function ui_book__n(_v) {
    return (abs(_v - round(_v)) < 0.05) ? string(round(_v)) : string_format(_v, 1, 1);
}

/// The displayed fields: key, lower is better, format.
function ui_book__fields() {
    static _F = [
        { k: "dmg", low: false, f: "n" }, { k: "count", low: false, f: "i" }, { k: "pierce", low: false, f: "i" }, { k: "speed", low: false, f: "x" },
        { k: "heal", low: false, f: "n" }, { k: "absorb", low: false, f: "n" }, { k: "share", low: false, f: "p" }, { k: "chain", low: false, f: "i" },
        { k: "per_corpse", low: false, f: "n" }, { k: "cost", low: true, f: "n" }, { k: "souls", low: true, f: "n" }, { k: "cd", low: true, f: "s" },
        { k: "cast", low: true, f: "s" }, { k: "range", low: false, f: "n" }, { k: "radius", low: false, f: "n" }, { k: "dur", low: false, f: "s" }
    ];
    return _F;
}

function ui_book__fmt(_v, _f) {
    switch (_f) {
        case "i": return string(round(_v));
        case "p": return string(round(_v * 100)) + "%";
        case "x": return "x" + string_format(_v, 1, 2);
        case "s": return ui_book__n(_v) + "s";
    }
    return ui_book__n(_v);
}

/// Which fields exist for a spell: shown when non-trivial in either numbers set.
function ui_book__shown(_k, _a, _b) {
    var _va = _a[$ _k] ?? 0;
    var _vb = (_b != undefined) ? (_b[$ _k] ?? 0) : _va;
    switch (_k) {
        case "count": return max(_va, _vb) > 1;
        case "speed": return abs(_va - 1) > 0.001 || abs(_vb - 1) > 0.001;
    }
    return abs(_va) > 0.0001 || abs(_vb) > 0.0001;
}

/// Lines "Label  a" or "Label  a -> b" (green better, red worse). changed_only = only fields that differ (evolution modal).
/// @function ui_book_delta_text(A, B, changed_only)
/// @returns {String}
function ui_book_delta_text(_A, _B, _only) {
    var _F = ui_book__fields();
    var _s = "";
    for (var _i = 0; _i < array_length(_F); _i++) {
        var _k = _F[_i].k;
        var _va = _A[$ _k] ?? 0, _vb = (_B != undefined) ? (_B[$ _k] ?? 0) : _va;
        if (!ui_book__shown(_k, _A, _B)) continue;
        var _diff = abs(_va - _vb) > 0.0001;
        if (_only && !_diff) continue;
        var _line = T("book.stat." + _k) + "  " + ui_book__fmt(_va, _F[_i].f);
        if (_diff) {
            var _better = _F[_i].low ? (_vb < _va) : (_vb > _va);
            _line += "  [c=" + (_better ? "good" : "bad") + "]-> " + ui_book__fmt(_vb, _F[_i].f) + "[/c]";
        }
        _s += ((_s == "") ? "" : "\n") + _line;
    }
    return _s;
}

function ui_book__refresh_detail(_M) {
    var _id = _M.sel;
    var _has = (_id != "" && spell_exists(_id));
    ui_widget_set_shown(_M.d_none, !_has);
    ui_widget_set_text(_M.d_name, "");
    var _els = [_M.d_meta, _M.d_desc, _M.d_hint, _M.d_nums_box, _M.d_table, _M.d_bar, _M.d_xp, _M.d_pas, _M.d_evo, _M.b_evo.parent];
    for (var _i = 0; _i < array_length(_els); _i++) ui_widget_set_shown(_els[_i], _has);
    if (!_has) return;
    var _D = spell_def(_id);
    var _known = spell_knows(_id) && !_D.planned;
    var _lv = spell_level(_id);
    var _B = global.__spell.book;
    var _e5 = _B.e5[$ _id] ?? "", _e10 = _B.e10[$ _id] ?? "";
    var _key = _id + "|" + string(_lv) + "|" + _e5 + "|" + _e10 + "|" + string(global.__spell.mver) + "|" + string(_known);
    var _C = _M.dcache[$ _key];
    if (_C == undefined) {                                        // cached per (spell, level, evolutions)
        var _now = spell_numbers(_id, _lv, _e5, _e10);
        var _nx = (_lv < 10) ? spell_numbers(_id, _lv + 1, _e5, _e10) : undefined;
        var _lines = string_split(ui_book_delta_text(_now, _nx, false), "\n");      // two columns keep the pane short
        var _half = ceil(array_length(_lines) / 2), _n1 = "", _n2 = "";
        for (var _z = 0; _z < array_length(_lines); _z++) {
            if (_z < _half) _n1 += ((_n1 == "") ? "" : "\n") + _lines[_z]; else _n2 += ((_n2 == "") ? "" : "\n") + _lines[_z];
        }
        _C = { nums: _n1, nums2: _n2, tab: [], evo: "", pas: "", meta: "" };
        // the 10-level table: damage-like value, cost, cooldown
        var _main = (_now.dmg > 0) ? "dmg" : ((_now.heal > 0) ? "heal" : ((_now.absorb > 0) ? "absorb" : "cost"));
        var _rows = [["lv", ""], [_main, ""], ["cost", ""], ["cd", ""]];
        var _Ns = [];
        for (var _q = 1; _q <= 10; _q++) array_push(_Ns, spell_numbers(_id, _q, _e5, _e10));
        for (var _r = 0; _r < 4; _r++) {
            var _cells = [];
            for (var _c = 1; _c <= 10; _c++) {
                var _N = _Ns[_c - 1];
                var _v = (_r == 0) ? _c : (_N[$ _rows[_r][0]] ?? 0);
                array_push(_cells, (_r == 0) ? string(_c) : ui_book__n(_v));
            }
            array_push(_C.tab, { key: _rows[_r][0], cells: _cells });
        }
        _C.meta = T("school." + _D.school) + "  -  " + T("book.tier", [_D.tier]);
        for (var _t = 0; _t < array_length(_D.tags); _t++) if (_D.tags[_t] != "dev") _C.meta += "  " + _D.tags[_t];
        var _pl = spell_passive_lines(_id), _ps = "";
        for (var _p = 0; _p < array_length(_pl); _p++) {
            _ps += ((_ps == "") ? "" : "\n") + "[c=" + (_pl[_p].active ? "good" : "muted") + "]" + T("book.passive", [_pl[_p].at_level, _pl[_p].text]) + "[/c]";
        }
        _C.pas = _ps;
        var _es = "", _msl = [5, 10];
        for (var _m = 0; _m < 2; _m++) {
            var _ms = _msl[_m];
            if (array_length(spell_evolution_options(_id, _ms)) == 0) continue;
            var _ch = spell_evolution_choice(_id, _ms);
            var _ln;
            if (_ch != "") _ln = "[c=accent]" + T("book.evo.line", [_ms, T(spell__evo_find(_D, string(_ms), _ch).name_key)]) + "[/c]";
            else if (_lv >= _ms) _ln = "[c=title]" + T("book.evo.none", [_ms]) + "[/c]";
            else _ln = "[c=muted]" + T("book.evo.locked", [_ms]) + "[/c]";
            _es += ((_es == "") ? "" : "\n") + _ln;
        }
        _C.evo = _es;
        _M.dcache[$ _key] = _C;
    }
    ui_widget_set_text(_M.d_name, spell_name(_id) + (_known ? "   " + T("book.level", [_lv, 10]) : ""));
    ui_widget_set_text(_M.d_meta, _C.meta);
    ui_widget_set_text(_M.d_desc, T(_D.desc_key));
    ui_widget_set_text(_M.d_hint, _known ? "" : T("book.locked_hint", [spell_unlock_hint(_id)]));
    ui_widget_set_shown(_M.d_hint, !_known);
    ui_widget_set_text(_M.d_nums, _C.nums);
    ui_widget_set_text(_M.d_nums2, _C.nums2);
    ui_widget_set_text(_M.d_pas, _C.pas);
    ui_widget_set_shown(_M.d_pas, _C.pas != "");
    ui_widget_set_text(_M.d_evo, _C.evo);
    ui_widget_set_shown(_M.d_evo, _C.evo != "");
    // table runs (the text-run cache makes the rebuild cheap)
    var _T = _M.table;
    _T.runs = [];
    for (var _r2 = 0; _r2 < array_length(_C.tab); _r2++) {
        var _rr = [];
        for (var _c2 = 0; _c2 < 10; _c2++) array_push(_rr, ui_text_run(_C.tab[_r2].cells[_c2], FontSize.BODY, 0));
        array_push(_T.runs, _rr);
    }
    _T.cur = _lv;
    _T.rows = array_length(_C.tab);
    _T.labels = [T("book.tbl.level"), T((_C.tab[1].key == "dmg") ? "book.stat.dmg" : ((_C.tab[1].key == "heal") ? "book.stat.heal" : ((_C.tab[1].key == "absorb") ? "book.stat.absorb" : "book.stat.cost"))),
                 T("book.stat.cost"), T("book.stat.cd")];
    _T.lruns = [];
    for (var _l = 0; _l < 4; _l++) array_push(_T.lruns, ui_text_run(_T.labels[_l], FontSize.BODY, 0));
    _T.dim = !_known;
    // XP
    var _next = (_lv >= 10) ? 0 : spell_xp_next(_lv);
    ui_bar_set(_M.d_bar, (_lv >= 10) ? 1 : spell_xp(_id) / max(1, _next), true);
    ui_widget_set_text(_M.d_xp, !_known ? "" : ((_lv >= 10) ? "[c=title]" + T("book.mastered") + "[/c]"
        : T("book.xp", [floor(spell_xp(_id)), _next]) + "   " + T("book.xp_hint")));
    ui_widget_set_shown(_M.d_bar, _known);
    ui_widget_set_shown(_M.d_xp, _known);
    // buttons
    var _pend = _known ? spell_evolution_pending(_id) : 0;
    var _any_evo = array_length(spell_evolution_options(_id, 5)) + array_length(spell_evolution_options(_id, 10)) > 0;
    var _can_evo = _known && _any_evo && (_lv >= 5);
    ui_widget_set_enabled(_M.b_evo, _can_evo);
    ui_widget_set_text(_M.b_evo, T((_pend > 0) ? "book.btn.evo" : "book.btn.evo_change"));
    _M.b_evo.tooltip = _can_evo ? "" : T(_any_evo ? "book.evo.need_level" : "book.evo.none_defined");
    ui_widget_set_text(_M.b_fav, T(spell_fav(_id) ? "book.btn.unfav" : "book.btn.fav"));
    ui_widget_set_enabled(_M.b_assign, _known);
}

function ui_book__refresh_bottom(_M) {
    var _B = global.__spell.book;
    for (var _s = 0; _s < SPELL_SLOTS; _s++) {
        var _sl = _M.slots[_s];
        var _id = _B.bar[_s];
        var _D = (_id != "") ? spell_def(_id) : undefined;
        _sl.icon = (_D != undefined) ? _D.icon : -1;
        _sl.tooltip = (_D != undefined) ? (spell_name(_id) + "  " + T("book.level", [spell_level(_id), 10])) : T("book.slot_empty", [_s + 1]);
        var _it = spell_bar_item(_id);
        if (_it != "" && item_def(_it) != undefined) { _sl.icon = asset_frame("icons/item/" + item_def(_it).icon); _sl.tooltip = spell_bar_name(_id); }
    }
    for (var _n = 0; _n < SPELL_LOADOUTS; _n++) {
        ui_widget_set_text(_M.lo_load[_n], T("book.loadout.load", [spell_loadout_name(_n)]));
        ui_widget_set_enabled(_M.lo_load[_n], spell_loadout_has(_n));
        _M.lo_load[_n].tooltip = T("book.loadout.tip", [input_action_label("hotbar_loadout_" + string(_n + 1), "kbm")]);
    }
}

// =====================================================================================
// Drawing
// =====================================================================================

/// The row background pass (children are none; everything is drawn here).
function ui_book__draw_row(_w, _x, _y) {
    var _M = _w.screen.data;
    var _id = _w.data;
    var _D = spell_def(_id);
    if (_D == undefined) return;
    var _known = spell_knows(_id) && !_D.planned;
    var _a = _known ? 1 : 0.45;
    var _lv = spell_level(_id);
    var _pulse = global.__spell.pulse[$ _id] ?? 0;
    render_rect(_x, _y, _w.ww, _w.wh, ui_theme_colour("shadow"), (_id == _M.sel) ? 0.55 : 0.3);
    if (_id == _M.sel) render_rect_outline(_x, _y, _w.ww, _w.wh, ui_theme_colour("accent"), 1);
    if (_pulse > 0) render_rect_outline(_x + 1, _y + 1, _w.ww - 2, _w.wh - 2, ui_theme_colour("title"), clamp(_pulse, 0, 1) * (0.55 + 0.45 * sin(current_time * 0.015)));
    if (_D.icon >= 0) asset_draw(_D.icon, _x + 1, _y + 1, false, c_white, _a, 1);
    if (!_known) asset_draw(ui_icon("lock"), _x + 13, _y + 13, false, c_white, 1, 1);
    ui_text_draw_run(_w.run, _x + 28, _y + 2, ui_theme_colour(_known ? "text" : "muted"), 1, 0, 0, UiFx.NONE);
    if (_known) {
        // 10 mastery pips: the 5th and 10th are gold
        for (var _p = 0; _p < 10; _p++) {
            var _gold = (_p == 4 || _p == 9);
            var _col = (_p < _lv) ? ui_theme_colour(_gold ? "title" : "good") : ui_theme_colour("shadow");
            render_rect(_x + 28 + _p * 6, _y + 15, 5, 5, _col, (_p < _lv) ? 1 : 0.8);
            if (_gold) render_rect_outline(_x + 28 + _p * 6 - 1, _y + 14, 7, 7, ui_theme_colour("title"), (_p < _lv) ? 0.9 : 0.5);
        }
        var _need = (_lv >= 10) ? 1 : spell_xp(_id) / max(1, spell_xp_next(_lv));
        ui_bar_draw(_x + 92, _y + 16, 80, clamp(_need, 0, 1), "xp", true, 1);
        ui_text_draw_run(_w.runs[0], _x + _w.ww - 40, _y + 2, ui_theme_colour((_lv >= 10) ? "title" : "text"), 1, 0, 0, UiFx.NONE);
        if (spell_evolution_pending(_id) > 0) {
            var _bp = 0.55 + 0.45 * sin(current_time * 0.012);
            asset_draw(ui_icon("evolve"), _x + _w.ww - 16, _y + 14, false, c_white, _bp, 1);
        }
    }
    if (spell_fav(_id)) asset_draw(ui_icon("star"), _x + _w.ww - 15, _y + 2, false, c_white, 1, 1);
    if (_w.focused) render_rect_outline(_x - 1, _y - 1, _w.ww + 2, _w.wh + 2, ui_theme_colour("focus"), 1);
}

/// The 10-level table: header row of levels, damage-like value, cost, cooldown; the current level's column highlighted.
function ui_book__draw_table(_w, _x, _y) {
    var _M = _w.screen.data;
    var _T = _M.table;
    if (array_length(_T.runs) == 0) return;
    var _lab = 44;
    var _a = _T.dim ? 0.55 : 1;
    if (_T.cur >= 1 && _T.cur <= 10) render_rect(_x + _lab + (_T.cur - 1) * UI_BOOK_COL_W - 2, _y, UI_BOOK_COL_W - 1, _w.wh, ui_theme_colour("accent"), 0.25);
    for (var _r = 0; _r < array_length(_T.runs); _r++) {
        ui_text_draw_run(_T.lruns[_r], _x, _y + _r * 11, ui_theme_colour("muted"), 1, 0, 0, UiFx.NONE);
        for (var _c = 0; _c < 10; _c++) {
            var _gold = (_c == 4 || _c == 9) && _r == 0;
            var _cur = (_c + 1 == _T.cur);
            ui_text_draw_run(_T.runs[_r][_c], _x + _lab + _c * UI_BOOK_COL_W, _y + _r * 11, ui_theme_colour(_gold ? "title" : (_cur ? "accent" : "text")), _a, 0, 0, UiFx.NONE);
        }
    }
}

/// Hotbar slot overlay: key label top-left, spell level bottom-right, the level-up pulse.
function ui_book__draw_slot(_w, _x, _y) {
    var _id = global.__spell.book.bar[_w.data.slot];
    if (_id == "") return;
    var _pulse = global.__spell.pulse[$ _id] ?? 0;
    if (_pulse > 0) render_rect_outline(_x - 1, _y - 1, _w.ww + 2, _w.wh + 2, ui_theme_colour("title"), clamp(_pulse, 0, 1) * (0.55 + 0.45 * sin(current_time * 0.015)));
    if (global.__spell.book.pend != undefined && array_length(global.__spell.book.pend) > 0) render_rect_outline(_x, _y, _w.ww, _w.wh, ui_theme_colour("warn"), 0.6);
}

// =====================================================================================
// Actions
// =====================================================================================

function ui_book__on_locked(_w) {
    var _M = _w.screen.data;
    _M.locked = !_M.locked;
    _M.ver += 1;
}

function ui_book__on_sort(_w) {
    var _M = _w.screen.data;
    _M.sort = (_M.sort + 1) mod 5;
    _M.ver += 1;
}

function ui_book__on_tab(_w, _ix) {
    ui_book__tab_select(_w.screen, _ix);
}

function ui_book__tab_select(_S, _ix) {
    var _M = _S.data;
    _M.tab = clamp(_ix, 0, array_length(_M.tab_defs) - 1);
    _M.sel = "";
    _M.ver += 1;
    _M.seen = -1;
}

function ui_book__on_row(_w) {
    var _M = _w.screen.data;
    _M.sel = _w.data;
    _M.ver += 1;
}

function ui_book__on_fav(_w) {
    var _M = _w.screen.data;
    if (_M.sel == "") return;
    var _on = spell_fav_toggle(_M.sel);
    ui_toast(T(_on ? "book.msg.fav_on" : "book.msg.fav_off", [spell_name(_M.sel)]), "text", 2);
    _M.ver += 1;
}

/// Right-click menu on a row: slots 1-8, favourite, evolution.
function ui_book__on_row_context(_w, _x, _y) {
    var _M = _w.screen.data;
    _M.sel = _w.data;
    _M.ver += 1;
    ui_book__open_assign_menu(_M, _x, _y, true);
}

function ui_book__on_assign(_w) {
    ui_book__open_assign_menu(_w.screen.data, _w.wx, _w.wy + _w.wh, false);
}

function ui_book__open_assign_menu(_M, _x, _y, _extra) {
    var _id = _M.sel;
    if (_id == "") return;
    var _items = [];
    for (var _i = 0; _i < SPELL_SLOTS; _i++) {
        var _cur = spell_hotbar_get(_i);
        array_push(_items, T("book.menu.slot", [_i + 1]) + ((_cur != "") ? "  (" + spell_bar_name(_cur) + ")" : ""));
    }
    if (_extra) {
        array_push(_items, T(spell_fav(_id) ? "book.btn.unfav" : "book.btn.fav"));
        if (spell_knows(_id) && spell_level(_id) >= 5) array_push(_items, T("book.btn.evo"));
    }
    ui_context_open(_x, _y, _items, method({ M: _M }, function(_ix) {
        if (_ix < 0) return;
        if (_ix < SPELL_SLOTS) ui_book__assign(M, _ix, M.sel);
        else if (_ix == SPELL_SLOTS) ui_book__on_fav(M.b_fav);
        else ui_book__on_evo(M.b_evo);
    }));
}

/// The one assignment path of keys, the menu and drops. Toasts the result.
function ui_book__assign(_M, _slot, _id) {
    var _why = spell_hotbar_assign(_slot, _id);
    ui_book__report(_why, _slot, _id);
    _M.ver += 1;
    return _why;
}

function ui_book__report(_why, _slot, _id) {
    if (_why == "") ui_toast(T("book.msg.assigned", [spell_name(_id), _slot + 1]), "good", 2);
    else if (_why == "deferred") ui_toast(T("book.msg.deferred"), "warn", 3);
    else if (_why != "slot") ui_toast(T("book.reason." + _why, [spell_name(_id)]), "warn", 3);
}

// ---- drag and drop --------------------------------------------------------------------------------------------

function ui_book__row_drag(_w) {
    var _id = _w.data;
    if (spell_hotbar_check(0, _id) != "") return undefined;       // unknown / planned / not learned: nothing to drag
    return { type: "spell", id: _id, count: 1, icon: spell_def(_id).icon, from: -1 };
}

function ui_book__slot_drag(_w) {
    var _id = global.__spell.book.bar[_w.data.slot];
    if (_id == "") return undefined;
    return { type: "spell", id: _id, count: 1, icon: _w.icon, from: _w.data.slot };
}

function ui_book__slot_accepts(_w, _p) {
    return _p.type == "spell" && spell_hotbar_check(_w.data.slot, _p.id) == "";
}

function ui_book__slot_drop(_w, _p, _src) {
    var _M = _w.screen.data;
    var _why;
    if (_p.from >= 0) _why = spell_hotbar_swap(_p.from, _w.data.slot);       // slot -> slot swaps
    else _why = spell_hotbar_assign(_w.data.slot, _p.id);                    // book -> slot replaces the occupant
    ui_book__report(_why, _w.data.slot, _p.id);
    _M.ver += 1;
    return true;
}

/// A drag from a slot released over nothing (left button let go this frame) clears the slot.
function ui_book__slot_drag_end(_w, _ok) {
    if (_ok) return;
    var _M = _w.screen.data;
    if (mouse_check_button_released(mb_left) && ui_book__over_nothing(_w.screen)) {
        var _id = global.__spell.book.bar[_w.data.slot];
        var _why = spell_hotbar_clear(_w.data.slot);
        if (_why == "" && _id != "") ui_toast(T("book.msg.cleared", [_w.data.slot + 1]), "text", 2);
        else if (_why == "deferred") ui_toast(T("book.msg.deferred"), "warn", 3);
        _M.ver += 1;
    }
}

/// True when the pointer is not over any slot or row (so the drop was "off the bar").
function ui_book__over_nothing(_S) {
    var _M = _S.data;
    var _mx = render_mouse_gui_x(), _my = render_mouse_gui_y();
    for (var _i = 0; _i < SPELL_SLOTS; _i++) {
        var _s = _M.slots[_i];
        if (_mx >= _s.wx && _mx < _s.wx + _s.ww && _my >= _s.wy && _my < _s.wy + _s.wh) return false;
    }
    return true;
}

function ui_book__slot_context(_w, _x, _y) {
    var _id = global.__spell.book.bar[_w.data.slot];
    if (_id == "") return;
    ui_context_open(_x, _y, [T("book.menu.clear")], method({ M: _w.screen.data, s: _w.data.slot }, function(_ix) {
        if (_ix != 0) return;
        var _why = spell_hotbar_clear(s);
        if (_why == "deferred") ui_toast(T("book.msg.deferred"), "warn", 3);
        M.ver += 1;
    }));
}

/// Accept on a slot with no drag in progress: select its spell in the detail pane (switches to its school tab).
function ui_book__slot_activate(_w) {
    var _M = _w.screen.data;
    var _id = global.__spell.book.bar[_w.data.slot];
    if (_id == "" || spell_def(_id) == undefined) return;     // empty or an item (Step 31)
    var _def = spell_def(_id);
    for (var _t = 0; _t < array_length(_M.tab_defs); _t++) {
        if (_M.tab_defs[_t].kind == "school" && _M.tab_defs[_t].id == _def.school) { ui_tabs_select(_M.tabs, _t); break; }
    }
    _M.sel = _id;
    _M.ver += 1;
}

// ---- loadouts -------------------------------------------------------------------------------------------------

function ui_book__on_lo_load(_w) {
    var _M = _w.screen.data;
    ui_book_loadout_load(_w.data);
    _M.ver += 1;
}

/// Loads loadout n with the toasts (used by the screen buttons and the F6-F8 keys).
/// @function ui_book_loadout_load(n)
function ui_book_loadout_load(_n) {
    var _r = spell_loadout_load(_n);
    var _nm = spell_loadout_name(_n);
    if (_r.ok) ui_toast(T("book.loadout.loaded", [_nm]) + ((_r.skipped > 0) ? T("book.loadout.skipped", [_r.skipped]) : ""), (_r.skipped > 0) ? "warn" : "good", 3);
    else if (_r.reason == "casting") ui_toast(T("book.loadout.casting"), "warn", 3);
    else if (_r.reason == "empty") ui_toast(T("book.loadout.empty", [_nm]), "warn", 3);
}

function ui_book__on_lo_context(_w, _x, _y) {
    ui_book__on_lo_rename(_w);
}

function ui_book__on_lo_save(_w) {
    var _M = _w.screen.data;
    spell_loadout_save(_w.data);
    ui_toast(T("book.loadout.saved", [spell_loadout_name(_w.data)]), "good", 2);
    _M.ver += 1;
}

function ui_book__on_lo_rename(_w) {
    var _S = _w.screen;
    ui_push(ui_book_rename_screen(_S, _w.data));
}

/// @function ui_book_rename_screen(parent_screen, loadout_index)
/// @description Small modal: a text field (1 to 16 characters) with OK / Cancel.
/// @returns {Struct}
function ui_book_rename_screen(_parent, _n) {
    var _S = new UiScreen("book_rename", { modal: true, transparent: true, dim: true });
    _S.data = { parent: _parent, n: _n, input: undefined, err: undefined };
    _S.on_push = function(_s) {
        var _P = ui_box(_s.root, UiLayout.VSTACK, "panel_stone", 6, 10);
        ui_set_anchor(_P, 0.5, 0.5);
        ui_label(_P, T("book.rename.title"), FontSize.BODY, "title");
        _s.data.input = ui_input(_P, spell_loadout_name(_s.data.n), 16, "", 150);
        _s.data.err = ui_label(_P, "", FontSize.BODY, "bad");
        var _row = ui_box(_P, UiLayout.HSTACK, "", 4);
        _row.ax = 1;
        ui_button(_row, T("book.rename.ok"), function(_b) {
            var _sc = _b.screen;
            var _r = spell_loadout_rename(_sc.data.n, _sc.data.input.text);
            if (_r == "") { _sc.data.parent.data.ver += 1; ui_pop(_sc); }
            else ui_widget_set_text(_sc.data.err, T("book.rename.bad"));
        });
        ui_button(_row, T("book.rename.cancel"), function(_b) { ui_pop(_b.screen); });
    };
    return _S;
}

// ---- evolution modal ------------------------------------------------------------------------------------------

function ui_book__on_evo(_w) {
    var _M = _w.screen.data;
    var _id = _M.sel;
    if (_id == "" || !spell_knows(_id)) return;
    var _ms = spell_evolution_pending(_id);
    if (_ms == 0) {                                              // none waiting: offer the highest reached milestone with options
        var _lv = spell_level(_id);
        if (_lv >= 10 && array_length(spell_evolution_options(_id, 10)) > 0) _ms = 10;
        else if (_lv >= 5 && array_length(spell_evolution_options(_id, 5)) > 0) _ms = 5;
    }
    if (_ms == 0) { ui_toast(T("book.evo.need_level"), "warn", 3); return; }
    ui_push(ui_book_evo_screen(_w.screen, _id, _ms));
}

/// @function ui_book_evo_screen(parent_screen, spell_id, milestone)
/// @description Modal comparing the evolutions of one milestone (name, description, numeric deltas from resolving each
///              patch). Choosing pays the Souls when it replaces an earlier choice; cancelling changes nothing.
/// @returns {Struct}
function ui_book_evo_screen(_parent, _id, _ms) {
    var _S = new UiScreen("book_evo", { modal: true, transparent: true, dim: true });
    _S.data = { parent: _parent, id: _id, ms: _ms };
    _S.on_push = ui_book__evo_build;
    return _S;
}

function ui_book__evo_build(_s) {
    var _id = _s.data.id, _ms = _s.data.ms;
    var _D = spell_def(_id);
    var _opts = spell_evolution_options(_id, _ms);
    var _B = global.__spell.book;
    var _lv = spell_level(_id);
    var _cur = spell_evolution_choice(_id, _ms);
    var _e5 = _B.e5[$ _id] ?? "", _e10 = _B.e10[$ _id] ?? "";
    var _price = spell_evolve_price(_id, _ms);
    var _P = ui_box(_s.root, UiLayout.VSTACK, "panel_stone", 6, 10);
    ui_set_anchor(_P, 0.5, 0.5);
    ui_label(_P, T("book.evo.title", [spell_name(_id), _ms]), FontSize.TITLE, "title");
    var _info = (_cur == "") ? T("book.evo.first") : T("book.evo.price", [_price, soul_count()]);
    ui_label(_P, _info, FontSize.BODY, (_price > soul_count()) ? "bad" : "muted");
    var _row = ui_box(_P, UiLayout.HSTACK, "", 8, 0);
    var _base = spell_numbers(_id, _lv, _e5, _e10);
    for (var _i = 0; _i < array_length(_opts); _i++) {
        var _o = _opts[_i];
        var _col = ui_box(_row, UiLayout.VSTACK, "panel_glass", 3, 6);
        ui_set_size(_col, 150, 0);
        ui_label(_col, T(_o.name_key) + ((_o.id == _cur) ? "  " + T("book.evo.chosen") : ""), FontSize.BODY, "accent");
        ui_label(_col, T(_o.desc_key), FontSize.BODY, "text", 140);
        var _N = (_ms == 5) ? spell_numbers(_id, _lv, _o.id, _e10) : spell_numbers(_id, _lv, _e5, _o.id);
        ui_label(_col, ui_book_delta_text(_base, _N, true), FontSize.BODY, "text", 140);
        var _b = ui_button(_col, (_o.id == _cur) ? T("book.evo.chosen") : ((_cur != "" && _price > 0) ? T("book.evo.choose_cost", [_price]) : T("book.evo.choose")), ui_book__evo_pick);
        _b.data = _o.id;
        ui_widget_set_enabled(_b, _o.id != _cur && (_price <= soul_count() || _cur == ""));
        if (_o.id != _cur && _price > soul_count() && _cur != "") _b.tooltip = T("book.evo.reason_souls", [_price]);
    }
    var _cb = ui_button(_P, T("book.evo.cancel"), function(_w) { ui_pop(_w.screen); });
    _cb.req_w = 80;
}

function ui_book__evo_pick(_w) {
    var _sc = _w.screen;
    var _id = _sc.data.id, _ms = _sc.data.ms;
    var _r = spell_evolve_choose(_id, _ms, _w.data);
    if (_r == "") {
        var _o = spell__evo_find(spell_def(_id), string(_ms), _w.data);
        ui_toast(T("book.evo.done", [spell_name(_id), T(_o.name_key)]), "title", 4);
        _sc.data.parent.data.ver += 1;
        _sc.data.parent.data.dcache = {};
        ui_pop(_sc);
    } else ui_toast(T("book.evo.reason_" + _r, [spell_evolve_price(_id, _ms)]), "warn", 3);
}

function ui_book__on_pop(_S) {
    evt_off_owner(UI_BOOK_OWNER);
}
