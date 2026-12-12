/// scr_ui_menus — Step 17 part B: main menu, pause menu, save / load slot screens, the value cycler widget helper
/// and the game flows behind them (new game, continue, load from the menu, back to the main menu).
/// Screens follow the state machine: obj_game.state_enter(MENU) pushes the main menu, state_enter(PAUSED) the pause
/// menu; state_exit pops them (and everything above). Every string goes through T(); every screen works with the
/// mouse, the keyboard and a gamepad alone (docs/systems/ui.md "Menus").

#macro UI_MENU_OWNER "ui_menu"

/// @function ui_menu_init()
/// @description Boot, after ui_init and ui_settings_init. Flow state + save / load listeners.
function ui_menu_init() {
    global.__menu = {
        pending_load: "",          // slot to load once the boot world load ends (menu Load / Continue)
        load_wait: false,          // a menu load was queued from LOADING: still LOADING after it ran = it failed
        main: undefined, pause: undefined,
        boot_choice_done: false
    };
    evt_on("load_finished", UI_MENU_OWNER, ui_menu__on_load_finished);
    evt_on("save_finished", UI_MENU_OWNER, ui_menu__on_save_finished);
}

/// @function ui_menu_shutdown()
function ui_menu_shutdown() {
    if (!variable_global_exists("__menu") || global.__menu == undefined) return;
    evt_off_owner(UI_MENU_OWNER);
    global.__menu = undefined;
}

// =====================================================================================
// Value cycler: a button whose value steps with accept / click (+1), left / right (∓1), right-click (−1)
// =====================================================================================

/// @function ui_menu_cycler(parent, text, on_step, [width])
/// @description A button that cycles a value: on_step(w, delta) with delta +1 (accept, click, right) or −1 (left,
///              right-click). The caller sets the text (ui_widget_set_text) from the new value.
/// @returns {Struct} The button widget
function ui_menu_cycler(_parent, _text, _on_step, _width = 200) {
    var _b = ui_button(_parent, _text, function(_w) { _w.data.step(_w, 1); });
    _b.data = { step: _on_step };
    _b.on_nav = function(_w, _dir) {
        if (_dir == UiDir.LEFT) { _w.data.step(_w, -1); ui__feedback("focus"); return true; }
        if (_dir == UiDir.RIGHT) { _w.data.step(_w, 1); ui__feedback("focus"); return true; }
        return false;
    };
    _b.on_context = function(_w, _x, _y) { _w.data.step(_w, -1); };
    ui_set_size(_b, _width, 0);
    return _b;
}

// =====================================================================================
// Main menu
// =====================================================================================

/// @function ui_menu_main_screen()
/// @returns {Struct} The main menu screen (opaque: hides the world; back = Quit confirm)
function ui_menu_main_screen() {
    var _S = new UiScreen("main_menu", { closable: false });
    _S.data = { cont: undefined, cont_slot: "" };
    _S.on_push = ui_menu__main_build;
    _S.on_focus = ui_menu__main_refresh;           // back from Load / Settings / creation: Continue re-checked
    _S.on_back = function(_s) { ui_menu_quit_confirm(); return true; };
    return _S;
}

// Main menu actions (shared by the painted title screen and the plain layout)
function ui_menu__act_new_game(_w) { ui_push(ui_charcreate_screen()); }
function ui_menu__act_continue(_w) {
    var _sl = ui_menu_continue_slot();
    if (_sl == "") { ui_toast(T("ui.menu.no_save"), "warn"); ui_menu__main_refresh(_w.screen); return; }
    ui_menu_load_slot(_sl);
}
function ui_menu__act_load(_w) { ui_push(ui_menu_slots_screen(false)); }
function ui_menu__act_settings(_w) { ui_push(ui_settings_screen()); }
function ui_menu__act_quit(_w) { ui_menu_quit_confirm(); }

/// Builds the main menu: the painted title screen (scr_ui_title) when its art manifest is there, else the plain
/// Step 17 layout. The painting has 4 buttons (Start Game, Continue, Options, Exit); Load stays in the pause menu.
function ui_menu__main_build(_S) {
    if (ui_title_available()) {
        var _rows = [
            { id: "start", text: T("ui.menu.start_game"), fn: ui_menu__act_new_game },
            { id: "continue", text: T("ui.menu.continue"), fn: ui_menu__act_continue },
            { id: "options", text: T("ui.menu.options"), fn: ui_menu__act_settings },
            { id: "exit", text: T("ui.menu.exit"), fn: ui_menu__act_quit }
        ];
        var _made = ui_title_build(_S, _rows);
        _S.data.cont = _made[$ "continue"];
        ui_menu__main_labels(_S, 1);
        return;
    }
    var _bg = ui_box(_S.root, UiLayout.NONE, "", 0, 0);       // backdrop (the world may still be drawn below)
    ui_set_size(_bg, -1, -1);
    _bg.on_draw = function(_w, _x, _y) { render_rect(_w.wx, _w.wy, _w.ww, _w.wh, ui_theme_colour("backdrop"), 1); };
    var _col = ui_box(_S.root, UiLayout.VSTACK, "", 4, 0);
    ui_set_anchor(_col, 0.5, 0.4);
    var _t = ui_label(_col, T("ui.menu.title"), FontSize.TITLE, "title");
    _t.ax = 0.5;
    var _st = ui_label(_col, T("ui.menu.subtitle"), FontSize.BODY, "text");
    _st.ax = 0.5;
    ui_spacer(_col, 1, 10);
    var _P = ui_box(_col, UiLayout.VSTACK, "panel_stone", 4);
    _P.ax = 0.5;
    var _bw = 150;
    var _b;
    _b = ui_button(_P, T("ui.menu.new_game"), ui_menu__act_new_game);
    ui_set_size(_b, _bw, 0);
    _S.data.cont = ui_button(_P, T("ui.menu.continue"), ui_menu__act_continue);
    ui_set_size(_S.data.cont, _bw, 0);
    _b = ui_button(_P, T("ui.menu.load"), ui_menu__act_load);
    ui_set_size(_b, _bw, 0);
    _b = ui_button(_P, T("ui.menu.settings"), ui_menu__act_settings);
    ui_set_size(_b, _bw, 0);
    _b = ui_button(_P, T("ui.menu.quit"), ui_menu__act_quit);
    ui_set_size(_b, _bw, 0);
    ui_menu__main_labels(_S, 0);
}

/// Version (bottom right) and, in DEBUG, the boot hint (bottom left; top left on the title screen, whose painting
/// has its own text at the bottom left).
function ui_menu__main_labels(_S, _hint_top) {
    var _v = ui_label(_S.root, T("ui.menu.version", [GM_version, GM_build_type + (DEBUG ? " (DEBUG)" : "")]), FontSize.SMALL, "muted");
    ui_set_anchor(_v, 1, 1, -6, -4);
    if (DEBUG) {
        var _h = ui_label(_S.root, T("ui.menu.dev_hint"), FontSize.SMALL, "muted");
        if (_hint_top) ui_set_anchor(_h, 0, 0, 6, 4); else ui_set_anchor(_h, 0, 1, 6, -4);
    }
}

/// Continue: enabled only with a valid slot (full check, on focus only: reads the slot files).
function ui_menu__main_refresh(_S) {
    var _D = _S.data;
    if (_D.cont == undefined) return;
    _D.cont_slot = ui_menu_continue_slot();
    ui_widget_set_enabled(_D.cont, _D.cont_slot != "");
}

/// @function ui_menu_continue_slot()
/// @description The newest valid slot by header timestamp (autosave included; corrupt / newer slots skipped), the
///              same rule as save_continue but without queuing the load.
/// @returns {String} Slot id or ""
function ui_menu_continue_slot() {
    var _best = "", _best_ts = -1, _best_dt = -1;
    var _ids = save_slot_ids();
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _c = save_slot_check(_ids[_i]);
        if (!_c.ok || _c.header == undefined) continue;
        var _h = _c.header;
        var _ts = is_numeric(_h[$ "timestamp_s"]) ? _h.timestamp_s : 0;
        var _dt = is_numeric(_h[$ "timestamp"]) ? _h.timestamp : 0;
        if (_ts > _best_ts || (_ts == _best_ts && _dt > _best_dt)) { _best = _ids[_i]; _best_ts = _ts; _best_dt = _dt; }
    }
    return _best;
}

/// @function ui_menu_quit_confirm()
function ui_menu_quit_confirm() {
    ui_push(ui_modal_open(T("ui.menu.quit_title"), T("ui.menu.quit_body"), [T("ui.menu.yes"), T("ui.menu.no")],
        function(_i) { if (_i == 0) { log_info("ui", "quit from the menu"); game_end(); } }));
}

// =====================================================================================
// Pause menu (PAUSED; Esc / B resumes)
// =====================================================================================

/// @function ui_menu_pause_screen()
/// @returns {Struct} The pause menu (transparent, dimmed, pauses the game)
function ui_menu_pause_screen() {
    var _S = new UiScreen("pause_menu", { transparent: true, dim: true, pauses_game: true, closable: false });
    _S.data = { hint: undefined };
    _S.on_push = ui_menu__pause_build;
    _S.on_back = function(_s) { ui_menu_resume(); return true; };
    return _S;
}

function ui_menu__pause_build(_S) {
    var _P = ui_box(_S.root, UiLayout.VSTACK, "panel_stone", 4);
    ui_set_anchor(_P, 0.5, 0.45);
    var _t = ui_label(_P, T("ui.pause.title"), FontSize.TITLE, "title");
    _t.ax = 0.5;
    var _bw = 150;
    var _b;
    _b = ui_button(_P, T("ui.pause.resume"), function(_w) { ui_menu_resume(); });
    ui_set_size(_b, _bw, 0);
    if (!data_rules_ironman()) {                          // Step 29: Ironman = autosave only (full enforcement TODO(step-82))
        _b = ui_button(_P, T("ui.pause.save"), function(_w) { ui_push(ui_menu_slots_screen(true)); });
        ui_set_size(_b, _bw, 0);
        _b = ui_button(_P, T("ui.pause.load"), function(_w) { ui_push(ui_menu_slots_screen(false)); });
        ui_set_size(_b, _bw, 0);
    }
    _b = ui_button(_P, T("ui.pause.settings"), function(_w) { ui_push(ui_settings_screen()); });
    ui_set_size(_b, _bw, 0);
    _b = ui_button(_P, T("ui.pause.main_menu"), function(_w) {
        ui_push(ui_modal_open(T("ui.pause.main_menu_title"), T("ui.pause.main_menu_body"), [T("ui.menu.yes"), T("ui.menu.no")],
            function(_i) { if (_i == 0) ui_menu_to_main(); }));
    });
    ui_set_size(_b, _bw, 0);
    _b = ui_button(_P, T("ui.pause.quit"), function(_w) { ui_menu_quit_confirm(); });
    ui_set_size(_b, _bw, 0);
    var _h = ui_label(_P, T("ui.pause.help_hint", [input_action_label("help", "kbm")]), FontSize.BODY, "muted");
    _h.ax = 0.5;
}

/// @function ui_menu_resume()
function ui_menu_resume() {
    if (instance_exists(obj_game) && obj_game.state == GameState.PAUSED) obj_game.state_change(GameState.PLAYING);
}

/// @function ui_menu_to_main()
/// @description Pause → Main Menu (confirmed): the session ends (unsaved progress is lost), the world stays loaded
///              for the next New Game / Load.
function ui_menu_to_main() {
    if (!instance_exists(obj_game)) return;
    log_info("ui", "back to the main menu (session ended)");
    var _sess = save_session();
    _sess.active = false;
    obj_game.state_change(GameState.MENU);
}

// =====================================================================================
// Save / load slots
// =====================================================================================

/// @function ui_menu_slots_screen(save_mode)
/// @description Slot list: 3 manual slots (+ autosave when loading). Save mode asks before overwriting.
/// @returns {Struct}
function ui_menu_slots_screen(_save) {
    var _S = new UiScreen(_save ? "save_slots" : "load_slots", { modal: true, transparent: true, dim: true });
    _S.data = { save: _save, btns: [], ids: [] };
    _S.on_push = ui_menu__slots_build;
    return _S;
}

function ui_menu__slots_build(_S) {
    var _D = _S.data;
    var _P = ui_box(_S.root, UiLayout.VSTACK, "panel_stone", 4);
    ui_set_anchor(_P, 0.5, 0.5);
    var _w = min(360, render_gui_w() - 24);
    ui_label(_P, T(_D.save ? "ui.slots.title_save" : "ui.slots.title_load"), FontSize.TITLE, "title");
    var _ids = save_slot_ids();
    _D.btns = [];
    _D.ids = [];
    for (var _i = 0; _i < array_length(_ids); _i++) {
        if (_D.save && _ids[_i] == "auto") continue;
        var _b = ui_button(_P, "", ui_menu__slot_pressed);
        ui_set_size(_b, _w, 0);
        _b.data = { slot: _ids[_i], code: "empty" };
        _b.halign = 0;
        array_push(_D.btns, _b);
        array_push(_D.ids, _ids[_i]);
    }
    var _back = ui_button(_P, T("ui.menu.back"), function(_w) { ui_pop(_w.screen); });
    _back.ax = 1;
    ui_menu__slots_refresh(_S);
}

/// Slot texts from save_slot_check (file reads: on open and after a save only).
function ui_menu__slots_refresh(_S) {
    var _D = _S.data;
    for (var _i = 0; _i < array_length(_D.btns); _i++) {
        var _b = _D.btns[_i];
        var _c = save_slot_check(_b.data.slot);
        _b.data.code = _c.code;
        ui_widget_set_text(_b, ui_menu_slot_text(_c));
        // loading needs a valid slot; saving may overwrite anything (a corrupt slot too)
        ui_widget_set_enabled(_b, _D.save || _c.ok);
    }
}

/// @function ui_menu_slot_text(check)
/// @description Two-line slot description from a save_slot_check result (pure; selftest ui.slot_text).
/// @returns {String}
function ui_menu_slot_text(_c) {
    var _name = (_c.slot == "auto") ? T("ui.slots.autosave") : T("ui.slots.slot", [_c.slot]);
    if (_c.code == "empty") return T("ui.slots.empty", [_name]);
    if (_c.code == "newer") return T("ui.slots.newer", [_name]);
    var _h = _c.header;
    if (_c.code != "ok" || !is_struct(_h)) return T("ui.slots.corrupt", [_name]);
    var _hero = is_string(_h[$ "hero_name"]) ? _h.hero_name : "";
    if (_hero == "") _hero = T("ui.slots.nameless");
    var _loc = is_string(_h[$ "location"]) ? _h.location : "";
    if (data_text_has(_loc)) _loc = T(_loc);
    var _ts = is_string(_h[$ "timestamp_iso"]) ? _h.timestamp_iso : "";
    if (string_length(_ts) >= 16) _ts = string_copy(_ts, 1, 10) + " " + string_copy(_ts, 12, 5);
    var _mode = is_string(_h[$ "mode"]) ? _h.mode : "normal";
    if (data_text_has("save.mode." + _mode)) _mode = T("save.mode." + _mode);
    var _l1 = T("ui.slots.line1", { slot: _name, name: _hero, level: string(_h[$ "level"] ?? 1), location: _loc });
    var _l2 = T("ui.slots.line2", { time: _ts, playtime: save_format_playtime(_h[$ "playtime_s"] ?? 0), mode: _mode,
        seed: string(_h[$ "world_seed"] ?? 0) });
    if (_c.which != "" && _c.which != ".sav") _l2 += " (" + _c.which + ")";
    return _l1 + "\n" + _l2;
}

function ui_menu__slot_pressed(_w) {
    var _S = _w.screen;
    var _slot = _w.data.slot;
    if (!_S.data.save) {
        ui_menu_load_slot(_slot);
        return;
    }
    var _why = save_can_save();
    if (_why != "") { ui_toast(T("ui.slots.save_refused", [_why]), "bad"); return; }
    if (_w.data.code == "empty") { save_request(_slot, "manual"); return; }
    var _name = T("ui.slots.slot", [_slot]);
    var _M = ui_modal_open(T("ui.slots.overwrite_title", [_name]), T("ui.slots.overwrite_body"), [T("ui.menu.yes"), T("ui.menu.no")],
        method({ slot: _slot }, function(_i) { if (_i == 0) save_request(slot, "manual"); }));
    ui_push(_M);
}

/// save_finished: refresh any open save slot list (the indicator itself is the HUD's).
function ui_menu__on_save_finished(_p) {
    var _S = ui_find_screen("save_slots");
    if (_S != undefined && _S.alive) ui_menu__slots_refresh(_S);
}

// =====================================================================================
// Flows: new game, load from the menu, the LOADING hand-off
// =====================================================================================

/// @function ui_menu_new_game(seed, name, look, [rules], [background])
/// @description Character creation → Begin: Step 06 new-game hook (seed >= 1 typed, else random), the Step 16 hero
///              gets the name and look when PLAYING spawns it; the world loads first if needed (LOADING → PLAYING,
///              MENU + toast if it fails). Step 29: `rules` = the New Game panel's rules model (default: Normal); the
///              save header carries its difficulty and mode (ironman).
function ui_menu_new_game(_seed, _name, _look, _rules = undefined, _background = "scholar") {
    if (!instance_exists(obj_game)) return;
    actor_player_set_pending(_name, _look);
    data_rules_set_pending(_rules);
    var _rm = (_rules != undefined) ? _rules : data_rules_default_model();
    var _ws = save_new_game(_seed, _rm.difficulty, _rm.ironman ? "ironman" : "normal", (_seed >= 1) ? "typed (character creation)" : "random (character creation)");
    log_info("ui", "new game '" + _name + "', world seed " + string(_ws));
    global.__menu.pending_load = "";
    story_prologue_request(_background);         // Step 40: after save_new_game (which clears any older request)
    ui_menu__enter_world(GameState.PLAYING);
}

/// @function ui_menu_load_slot(slot)
/// @description Menu / pause Load and Continue. With the world loaded the load is queued now; otherwise the world
///              loads first (LOADING) and the slot is queued when that ends.
function ui_menu_load_slot(_slot) {
    if (!instance_exists(obj_game)) return;
    var _c = save_slot_check(_slot);
    if (!_c.ok) { ui_toast(T("ui.slots.load_refused", [_slot, _c.reason]), "bad"); return; }
    if (world_loaded()) {
        if (!save_load_request(_slot)) ui_toast(T("ui.slots.load_refused", [_slot, T("ui.slots.busy")]), "bad");
        return;
    }
    global.__menu.pending_load = _slot;
    ui_menu__enter_world(GameState.PLAYING);
}

/// World needed: start the boot load (LOADING) or go straight to the state.
function ui_menu__enter_world(_ret) {
    if (world_loaded()) {
        if (global.__menu.pending_load != "") { ui_menu__queue_pending(); return; }
        obj_game.state_change(_ret);
        return;
    }
    world_job_boot(_ret, GameState.MENU);
    obj_game.state_change(GameState.LOADING);
}

function ui_menu__queue_pending() {
    var _M = global.__menu;
    var _sl = _M.pending_load;
    _M.pending_load = "";
    if (save_load_request(_sl)) _M.load_wait = true;
    else ui_toast(T("ui.slots.load_refused", [_sl, T("ui.slots.busy")]), "bad");
}

/// @function ui_menu_world_job_done(result_state)
/// @description obj_game LOADING: the world job ended. Returns true when the menu took over (a pending load was
///              queued; the save system leaves LOADING itself), false = enter result_state as usual.
/// @returns {Bool}
function ui_menu_world_job_done(_rs) {
    var _M = global.__menu;
    if (_M == undefined) return false;
    if (_rs == GameState.MENU && world_error() != "") ui_toast(T("ui.menu.world_failed", [world_error()]), "bad");
    if (_M.pending_load == "") return false;
    if (!world_loaded()) { _M.pending_load = ""; return false; }
    ui_menu__queue_pending();
    return true;
}

/// @function ui_menu_loading_check()
/// @description obj_game LOADING (no world job): a queued menu load that ran and left us in LOADING failed before
///              anything changed (corrupt / refused): back to the main menu. True when it handled the frame.
/// @returns {Bool}
function ui_menu_loading_check() {
    var _M = global.__menu;
    if (_M == undefined || !_M.load_wait) return false;
    if (save_load_pending()) return true;       // still queued (runs at the end of this Step)
    _M.load_wait = false;
    ui_toast(T("ui.slots.load_failed"), "bad");
    obj_game.state_change(GameState.MENU);
    return true;
}

function ui_menu__on_load_finished(_p) {
    global.__menu.load_wait = false;
}

/// @function ui_menu_state_enter(state)
/// @description obj_game.state_enter: MENU pushes the main menu, PAUSED the pause menu.
function ui_menu_state_enter(_s) {
    var _M = global.__menu;
    if (_M == undefined) return;
    if (_s == GameState.MENU) {
        _M.main = ui_menu_main_screen();
        ui_push(_M.main);
    } else if (_s == GameState.PAUSED) {
        _M.pause = ui_menu_pause_screen();
        ui_push(_M.pause);
    }
}

/// @function ui_menu_state_exit(state)
/// @description obj_game.state_exit: leaving MENU / PAUSED pops that screen and everything above it (queued).
function ui_menu_state_exit(_s) {
    var _M = global.__menu;
    if (_M == undefined) return;
    if (_s == GameState.MENU && _M.main != undefined) { ui_pop(_M.main); _M.main = undefined; }
    if (_s == GameState.PAUSED && _M.pause != undefined) { ui_pop(_M.pause); _M.pause = undefined; }
}
