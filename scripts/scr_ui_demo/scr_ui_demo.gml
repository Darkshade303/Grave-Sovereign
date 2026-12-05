// scr_ui_demo (IDE folder Debug) — Step 17 dev scene GameState.UI_DEMO: every widget kind on one screen (labels with
// colour tags, font specimen, buttons incl. disabled, icons, animated bars, tabs, text input, modal, toast, context
// menu), two 5x4 slot grids + a potions-only grid for drag-and-drop (mouse and pad), and a 200-row virtualised list.
// Console: `uidemo` / `uidemo off`, `uiscale <0-4>`, `fonttest`, `toast <text>`. Back on the demo's root returns to MENU.
// Docs: docs/systems/ui.md (section "UI_DEMO").

/// @function ui_demo_init()
/// @description Registers the UI console commands (DEBUG console). Called by obj_game after ui_init.
function ui_demo_init() {
    global.__uidemo = undefined;
    con_register("uidemo", "UI_DEMO screen: every widget, drag-and-drop, list | uidemo off", ui_demo__cmd,
        [{ name: "mode", type: "string", optional: true, def: "" }]);
    con_register("uiscale", "GUI scale: uiscale <0-4> (0 = auto)", ui_demo__cmd_scale,
        [{ name: "n", type: "int" }]);
    con_register("fonttest", "font specimen screen (every glyph of the three sizes)", ui_demo__cmd_fonttest);
    con_register("toast", "toast <text>: shows a toast message", ui_demo__cmd_toast,
        [{ name: "text", type: "string", rest: true }]);
    // Step 17 part B: HUD dev commands
    con_register("target", "HUD target frame: target <actor_id|off> (until Step 19 targeting)", ui_demo__cmd_target,
        [{ name: "who", type: "string" }]);
    con_register("hudtest", "HUD with animated fake values for every element: hudtest [on|off]", ui_demo__cmd_hudtest,
        [{ name: "mode", type: "string", optional: true, def: "" }]);
}

function ui_demo__cmd(_a) {
    if (!instance_exists(obj_game)) { con_error("uidemo: obj_game missing"); return; }
    var _in = (obj_game.state == GameState.UI_DEMO);
    if (string_lower(_a.mode) == "off") {
        if (!_in) { con_print("uidemo already off"); return; }
        with (obj_game) state_change(GameState.MENU);
        con_ok("uidemo off (state MENU)");
        return;
    }
    if (_in) { con_print("uidemo already on"); return; }
    with (obj_game) state_change(GameState.UI_DEMO);
    con_ok("uidemo on (close the console; Esc / B on the demo goes back to MENU)");
}

function ui_demo__cmd_scale(_a) {
    var _n = clamp(_a.n, 0, 4);
    var _ok = ui_settings_set("gui_scale", _n);       // Step 17 part B: saved in settings.json like the Settings menu
    con_ok("GUI scale " + ((_n == 0) ? "auto" : string(_n)) + " (applies next frame)" + (_ok ? "" : "; settings.json NOT saved"));
}

function ui_demo__cmd_target(_a) {
    var _w = string_lower(_a.who);
    if (_w == "off" || _w == "-1") { hud_target_set(-1); con_ok("target frame off"); return; }
    var _d = string_digits(_w);
    if (_d == "" || _d != _w) { con_error("target: an actor id (see `actors` / `inspect`) or off"); return; }
    var _aid = real(_d);
    var _act = actor_get(_aid);
    if (_act == undefined) { con_error("target: no actor " + _d); return; }
    hud_target_set(_aid);
    con_ok("target frame: actor " + _d + " (" + _act.def_id + "); fades " + string(global.__hud.cfg.t_after) + " s after the last `target`");
}

function ui_demo__cmd_hudtest(_a) {
    var _m = string_lower(_a.mode);
    var _on = (_m == "") ? !global.__hud.test : (_m == "on");
    if (_m != "" && _m != "on" && _m != "off") { con_error("hudtest [on|off]"); return; }
    hud_test(_on);
    con_ok("hudtest " + (_on ? "on (animated fake values; in PLAYING / PAUSED)" : "off"));
}

function ui_demo__cmd_fonttest(_a) {
    ui_push(ui_demo_font_screen());
    con_ok("fonttest pushed (close the console; Esc / B closes it)");
}

function ui_demo__cmd_toast(_a) {
    ui_toast(_a.text);
    con_ok("toast");
}

// =====================================================================================
// Scene lifecycle (obj_game state hooks)
// =====================================================================================

/// @function ui_demo_start()
function ui_demo_start() {
    var _D = {
        bag: array_create(20, undefined), stash: array_create(20, undefined), pots: array_create(4, undefined),
        hp: 0.8, screen: undefined, sel_label: undefined, tab_label: undefined, bars: [], tab_pages: []
    };
    var _mk = ui_demo__item;
    _D.bag[0] = _mk("potion", "potion", 3);
    _D.bag[1] = _mk("gem", "gem", 1);
    _D.bag[2] = _mk("weapon", "sword", 1);
    _D.bag[5] = _mk("bone", "bone", 12);
    _D.bag[7] = _mk("scroll", "scroll", 2);
    _D.stash[3] = _mk("coins", "coins", 250);
    _D.stash[4] = _mk("potion", "potion", 1);
    global.__uidemo = _D;
    var _S = new UiScreen("ui_demo", { transparent: false });
    _S.on_push = ui_demo__build;
    _S.on_back = ui_demo__on_back;
    _D.screen = _S;
    ui_push(_S);
    ui_flush();
}

/// Back on the demo's root: leave the scene (state exit pops the screen).
function ui_demo__on_back(_s) {
    with (obj_game) state_change(GameState.MENU);
    return true;
}

/// A demo item {type, id, count, icon}.
/// @returns {Struct}
function ui_demo__item(_type, _id, _count) {
    return { type: _type, id: _id, count: _count, icon: ui_demo_icon(_id) };
}

/// @function ui_demo_stop()
function ui_demo_stop() {
    var _D = global.__uidemo;
    if (_D == undefined) return;
    if (_D.screen != undefined && _D.screen.alive) { ui_pop(_D.screen); ui_flush(); }
    global.__uidemo = undefined;
}

/// @function ui_demo_update()
/// @description UI_DEMO Step (the UI itself runs in ui_update). Nothing per frame yet.
function ui_demo_update() {
}

// =====================================================================================
// Build
// =====================================================================================

function ui_demo__build(_S) {
    var _D = global.__uidemo;
    var _root = _S.root;
    var _bg = ui_box(_root, UiLayout.VSTACK, "panel_stone", 6);
    ui_set_size(_bg, -1, -1);
    ui_label(_bg, "UI demo  [c=muted](Esc / B: back to the menu, Tab: next widget, Q / E: tabs, right-click a slot)[/c]", FontSize.BODY, "title");
    var _cols = ui_box(_bg, UiLayout.HSTACK, "", 8);
    ui_set_size(_cols, -1, -1);

    // ---- column 1: widgets in a scroll panel ----
    var _c1 = ui_scroll(_cols, 4, 4);
    _c1.style = "panel_parchment";
    _c1.pad = [8, 8, 8 + UI_SB_W, 8];
    ui_set_size(_c1, 220, -1);
    ui_label(_c1, "Widgets", FontSize.TITLE, "ink");
    ui_label(_c1, "Text wraps at the panel width. Tags: [c=bad]red[/c], [c=good]green[/c], [c=#538cb3]#538cb3[/c]; "
        + "[[brackets]] stay. Crème brûlée, señor, Zoë, über, Ångström.", FontSize.BODY, "ink", -1);
    ui_label(_c1, "Small 3x5: The quick brown fox 0123456789", FontSize.SMALL, "ink", -1);
    ui_divider(_c1);
    var _row = ui_box(_c1, UiLayout.HSTACK, "", 4);
    var _b1 = ui_button(_row, "Accept", function(_w) { ui_toast("Accepted", "good"); }, "check");
    _b1.tooltip = "A button with an icon. Tooltips wait 0.35 s.";
    var _b2 = ui_button(_row, "Disabled", function(_w) { ui_toast("never"); });
    ui_widget_set_enabled(_b2, false);
    _b2.tooltip = "Disabled: skipped by navigation, error feedback on click.";
    var _icons = ui_box(_c1, UiLayout.HSTACK, "", 2);
    var _names = ["close", "check", "gear", "coin", "heart", "mana", "stamina", "soul", "lock", "star", "skull", "hourglass", "eye", "sword", "shield", "bag"];
    for (var _i = 0; _i < array_length(_names); _i++) ui_icon_w(_icons, ui_icon(_names[_i]), 12, "");
    ui_divider(_c1);
    // one call per statement: GML may evaluate array-literal elements right to left (children would be added reversed)
    var _bar_hp = ui_bar(_c1, "hp", _D.hp, false, 160);
    ui_bar(_c1, "mana", 0.55, false, 160);
    ui_bar(_c1, "stamina", 1, false, 160);
    ui_bar(_c1, "xp", 0.3, true, 160);
    ui_bar(_c1, "soul", 0.65, true, 160);
    _D.bars = [_bar_hp];
    var _hrow = ui_box(_c1, UiLayout.HSTACK, "", 4);
    ui_button(_hrow, "Hit", function(_w) { ui_demo__hp(-0.15); }, "minus");
    ui_button(_hrow, "Heal", function(_w) { ui_demo__hp(0.25); }, "plus");
    ui_divider(_c1);
    var _tabs = ui_tabs(_c1, ["Stats", "Spells", "Notes"], function(_w, _i) {
        var _P = global.__uidemo.tab_pages;
        for (var _k = 0; _k < array_length(_P); _k++) ui_widget_set_shown(_P[_k], _k == _i);
    });
    _tabs.tooltip = "Q / E or LB / RB switch tabs from anywhere on this screen.";
    var _pg0 = ui_label(_c1, "Might 12  Vigor 10  Agility 9", FontSize.BODY, "ink", -1);
    var _pg1 = ui_label(_c1, "Raise Dead [c=muted]lv 3[/c]  Bone Spear [c=muted]lv 1[/c]", FontSize.BODY, "ink", -1);
    var _pg2 = ui_label(_c1, "Notes page: hidden pages take no space and cannot be focused.", FontSize.BODY, "ink", -1);
    _D.tab_pages = [_pg0, _pg1, _pg2];
    ui_widget_set_shown(_D.tab_pages[1], false);
    ui_widget_set_shown(_D.tab_pages[2], false);
    ui_divider(_c1);
    ui_label(_c1, "Name (Enter commits, Esc restores):", FontSize.SMALL, "ink");
    var _in = ui_input(_c1, "", 16, "type a name", 160);
    _in.on_change = function(_w, _t) { ui_toast("Name: " + ((_t == "") ? "(empty)" : _t)); };
    var _r2 = ui_box(_c1, UiLayout.HSTACK, "", 4);
    ui_button(_r2, "Modal", function(_w) {
        ui_modal_open("Burn the town?", "The guards will remember your face. This cannot be undone.", ["Burn", "Cancel"],
            function(_i) { ui_toast((_i == 0) ? "You chose Burn" : ((_i == 1) ? "Cancelled" : "Dismissed"), (_i == 0) ? "bad" : "text"); });
    });
    ui_button(_r2, "Toast", function(_w) { ui_toast("A toast at " + string(current_time div 1000) + " s"); });
    var _r3 = ui_box(_c1, UiLayout.HSTACK, "", 4);
    ui_button(_r3, "Scale", function(_w) {
        var _n = render_gui_scale() + 1;
        if (_n > 3) _n = 1;
        render_set_gui_scale_override(_n);
        ui_toast("GUI scale " + string(_n) + " (uiscale 0 = auto)");
    });
    var _menu = ui_button(_r3, "Menu", function(_w) { ui_context_open(_w.wx, _w.wy + _w.wh, ["First", "Second", "Third"], ui_demo__menu_pick); });
    _menu.on_context = function(_w, _x, _y) { ui_context_open(_x, _y, ["First", "Second", "Third"], ui_demo__menu_pick); };
    _menu.tooltip = "Click or right-click: context menu.";
    ui_button(_r3, "Font", function(_w) { ui_push(ui_demo_font_screen()); });

    // ---- column 2: slot grids ----
    var _c2 = ui_box(_cols, UiLayout.VSTACK, "panel_stone", 4);
    ui_label(_c2, "Bag", FontSize.BODY, "title");
    var _g1 = ui_grid(_c2, 5, 2, true);
    for (var _a = 0; _a < 20; _a++) ui_demo__slot(_g1, _D.bag, _a, "");
    ui_label(_c2, "Stash", FontSize.BODY, "title");
    var _g2 = ui_grid(_c2, 5, 2, true);
    for (var _b = 0; _b < 20; _b++) ui_demo__slot(_g2, _D.stash, _b, "");
    ui_label(_c2, "Potions only", FontSize.BODY, "title");
    var _g3 = ui_grid(_c2, 4, 2, true);
    for (var _c = 0; _c < 4; _c++) ui_demo__slot(_g3, _D.pots, _c, "potion");
    var _lk = ui_slot(_g3);
    ui_widget_set_enabled(_lk, false);
    _lk.tooltip = "Locked slot";

    // ---- column 3: list ----
    var _c3 = ui_box(_cols, UiLayout.VSTACK, "panel_stone", 4);
    ui_set_size(_c3, -1, -1);
    ui_label(_c3, "200 rows (virtualised)", FontSize.BODY, "title");
    var _rows = array_create(200, "");
    for (var _r = 0; _r < 200; _r++) _rows[_r] = "Row " + string(_r + 1) + ((_r mod 7 == 0) ? "  [c=accent]special[/c]" : "");
    var _L = ui_list(_c3, _rows, function(_w) { ui_toast("Activated row " + string(_w.sel + 1)); });
    ui_set_size(_L, -1, -1);
    _D.sel_label = ui_label(_c3, "Selected: row 1", FontSize.SMALL, "muted");
    _L.on_change = function(_w, _i) { ui_widget_set_text(global.__uidemo.sel_label, "Selected: row " + string(_i + 1)); };
}

function ui_demo__menu_pick(_i) {
    if (_i >= 0) ui_toast("Menu item " + string(_i + 1));
}

function ui_demo__hp(_d) {
    var _D = global.__uidemo;
    _D.hp = clamp(_D.hp + _d, 0, 1);
    ui_bar_set(_D.bars[0], _D.hp);
}

// =====================================================================================
// Slots: drag-and-drop between arrays of items (the Step 31 inventory will follow the same contract)
// =====================================================================================

function ui_demo__slot(_grid, _inv, _idx, _only) {
    var _s = ui_slot(_grid);
    _s.data = { inv: _inv, idx: _idx, only: _only };
    _s.drag_source = ui_demo__slot_drag;
    _s.drop_accepts = ui_demo__slot_accepts;
    _s.on_drop = ui_demo__slot_drop;
    _s.on_activate = function(_w) { _w.selected = !_w.selected; };
    _s.on_context = function(_w, _x, _y) {
        if (_w.data.inv[_w.data.idx] == undefined) return;
        ui_context_open(_x, _y, ["Use", "Split", "Drop"], ui_demo__slot_menu_pick);
    };
    ui_demo__slot_refresh(_s);
    return _s;
}

function ui_demo__slot_menu_pick(_i) {
    var _txt = ["Used", "Split", "Dropped"];
    if (_i >= 0 && _i < 3) ui_toast(_txt[_i]);
}

function ui_demo__slot_refresh(_s) {
    var _it = _s.data.inv[_s.data.idx];
    _s.icon = (_it == undefined) ? -1 : _it.icon;
    _s.count = (_it == undefined) ? 0 : _it.count;
    _s.tooltip = (_it == undefined) ? "" : (_it.id + " x" + string(_it.count) + ((_s.data.only != "") ? "" : "  [c=muted](" + _it.type + ")[/c]"));
}

/// drag_source: payload {type, id, count, icon} or undefined for an empty slot.
function ui_demo__slot_drag(_w) {
    var _it = _w.data.inv[_w.data.idx];
    if (_it == undefined) return undefined;
    return { type: _it.type, id: _it.id, count: _it.count, icon: _it.icon };
}

/// drop_accepts: a restricted slot takes only its type; a swap must also fit the source slot.
function ui_demo__slot_accepts(_w, _p) {
    if (_w.data.only != "" && _p.type != _w.data.only) return false;
    var _D = global.__ui.drag;
    var _src = _D.source;
    if (_src == undefined || !is_struct(_src.data)) return true;
    var _there = _w.data.inv[_w.data.idx];
    if (_there != undefined && _src.data.only != "" && _there.type != _src.data.only) return false;
    return true;
}

/// on_drop: swap (or merge the same id) between the two arrays, refresh both slots.
function ui_demo__slot_drop(_w, _p, _src) {
    if (!is_struct(_src.data)) return false;
    var _a = _src.data.inv, _ai = _src.data.idx;
    var _b = _w.data.inv, _bi = _w.data.idx;
    var _from = _a[_ai], _to = _b[_bi];
    if (_from == undefined) return false;
    if (_to != undefined && _to.id == _from.id) { _to.count += _from.count; _a[_ai] = undefined; }
    else { _b[_bi] = _from; _a[_ai] = _to; }
    ui_demo__slot_refresh(_src);
    ui_demo__slot_refresh(_w);
    return true;
}

// =====================================================================================
// Font specimen (fonttest)
// =====================================================================================

/// @function ui_demo_font_screen()
/// @returns {Struct} A screen showing every glyph of the three sizes
function ui_demo_font_screen() {
    var _S = new UiScreen("fonttest", { transparent: true, modal: true, dim: true });
    _S.on_push = function(_s) {
        var _P = ui_box(_s.root, UiLayout.VSTACK, "panel_stone", 4);
        ui_set_anchor(_P, 0.5, 0.5);
        var _w = min(560, render_gui_w() - 40);
        var _all = "";
        var _n = 0;
        var _sizes = [FontSize.SMALL, FontSize.BODY, FontSize.TITLE];
        for (var _k = 0; _k < 3; _k++) {
            var _sz = _sizes[_k];
            _all = "";
            _n = font_glyph_count(_sz);
            for (var _g = 0; _g < _n; _g++) {
                var _code = font_glyph_code(_sz, _g);
                _all += (_code == 91) ? "[[" : chr(_code);
            }
            ui_label(_P, font_size_name(_sz) + " (" + string(_n) + " glyphs, line " + string(font_line_h(_sz)) + " px)", FontSize.SMALL, "muted");
            ui_label(_P, _all, _sz, "text", _w);
        }
        ui_label(_P, "Crème brûlée, señor, Zoë, über, Ångström, «œuvre», ¿qué? ¡sí! 12°", FontSize.BODY, "accent", _w);
        var _close = ui_button(_P, "Close", function(_b) { ui_pop(_b.screen); });
        _close.ax = 1;
    };
    return _S;
}
