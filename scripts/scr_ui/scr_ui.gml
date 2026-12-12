// scr_ui (IDE folder UI) — Step 17 UI framework core: theme (ui_theme.json) + UI kit (art set `ui`, manifest slot
// `ui`), 9-slice / bar / icon drawing, screen stack (push / pop / replace queued to the end of ui_update), input
// routing (mouse hover / click / wheel / right-click, keyboard + gamepad navigation through the Step 03 UI actions),
// spatial focus with explicit overrides, drag-and-drop manager, tooltips, toasts, custom cursor, `ui_feedback` events.
// Widgets, layout and per-kind drawing: scr_ui_widgets. Text: scr_ui_text / scr_font. Design + contracts:
// docs/systems/ui.md (lifecycle, focus model, drag-and-drop contract, failure modes).

#macro UI_OWNER          "ui"
#macro UI_GUI_ORDER      500        // screens (the HUD sits below at HUD_GUI_ORDER 450, Step 17 part B)
#macro UI_TOP_ORDER      800        // tooltip, toasts, drag ghost (above PC_GUI_ORDER 700, below the F3 overlay 900)
#macro UI_CURSOR_ORDER   1100       // custom cursor, above the console (1000)
#macro UI_THEME_FILE     "data/ui_theme.json"
#macro UI_KIT_SET        "ui"
#macro UI_TEXT_CTX_OWNER "ui_text_input"

enum UiDir { LEFT, RIGHT, UP, DOWN }
enum UiNavMode { POINTER, NAV }

/// @function ui_init()
/// @description Theme, kit, text engine, render passes, overlay section. Needs font_init, asset_init, input_init,
///              render_init and evt_init first. The GUI scale option is owned by settings.json (scr_ui_settings).
function ui_init() {
    ui_text_init();
    global.__ui = {
        theme: undefined, kit: undefined, kit_gen: -1, part: array_create(8, 0),
        stack: [], ops: [], serial: 0, frame: 0, dt: 0,
        nav_mode: UiNavMode.POINTER, mouse_x0: -1, mouse_y0: -1, mx: 0, my: 0,
        hover: undefined, hover_screen: undefined, press: undefined, press_x: 0, press_y: 0, press_right: false,
        ctx_owners: [], ctx_kinds: [],     // input contexts the UI has pushed, bottom to top (ui__ctx_sync)
        scroll_drag: undefined, scroll_grab: 0, sb: array_create(6, 0),
        drag: { active: false, pending: false, payload: undefined, source: undefined, screen: undefined, pad: false,
                target: undefined, target_ok: false, x: 0, y: 0 },
        text_active: undefined, text_old: "",
        tooltip: { w: undefined, t: 0, run: undefined, shown: false, text: "" },
        toasts: [], toast_bottom: 8, cursor_os: -2, cursor_kind: "arrow",
        widgets_alive: 0, widgets_made: 0, draws: 0, draws_last: 0, update_us: 0, draw_us: 0
    };
    ui_theme_load();
    ui_kit_load();
    render_register(RenderPass.GUI, UI_OWNER, ui_draw, UI_GUI_ORDER);
    render_register(RenderPass.GUI, UI_OWNER, ui_draw_top, UI_TOP_ORDER);
    render_register(RenderPass.GUI, UI_OWNER, ui_draw_cursor, UI_CURSOR_ORDER);
    evt_on("render_scale_changed", UI_OWNER, function(_p) { ui_mark_all_dirty(); });
    evt_on("asset_reloaded", UI_OWNER, function(_p) {     // fires once per set: only ours matter
        var _set = data_get(_p, "set", "");
        if (_set == UI_KIT_SET || _set == FONT_MANIFEST_SET) ui_on_art_reloaded();
    });
    dev_overlay_add_section("ui", ui__overlay_lines);
    // Part B: the GUI scale option lives in settings.json (ui_settings_init applies it), no longer in ui_theme.json
}

/// @function ui_shutdown()
function ui_shutdown() {
    if (!variable_global_exists("__ui") || global.__ui == undefined) return;
    ui_clear();
    ui_flush();
    if (global.__ui.text_active != undefined) ui__text_end(false);
    if (global.__ui.cursor_os != cr_default) window_set_cursor(cr_default);
    render_unregister_owner(UI_OWNER);
    evt_off_owner(UI_OWNER);
    global.__ui = undefined;
    ui_text_shutdown();
}

// =====================================================================================
// Theme (ui_theme.json)
// =====================================================================================

/// @function ui_theme_load()
/// @description Reads ui_theme.json: colour tokens ("#rrggbb"), spacing, fonts, styles, animation timings. Missing
///              file = built-in defaults (logged). Called by ui_init and `reload data`-style refreshes.
function ui_theme_load() {
    var _raw = data_load_json(UI_THEME_FILE);
    if (!is_struct(_raw)) {
        log_error("ui", UI_THEME_FILE + " missing or invalid: built-in UI defaults");
        _raw = {};
    }
    var _cols = {};
    var _src = data_get(_raw, "colours", {});
    var _names = variable_struct_get_names(_src);
    for (var _i = 0; _i < array_length(_names); _i++) {
        var _v = _src[$ _names[_i]];
        if (is_string(_v) && string_length(_v) == 7) _cols[$ _names[_i]] = ui__hex(_v);
    }
    var _need = [["text", "#e6dfcb"], ["muted", "#8c826b"], ["accent", "#dcb744"], ["good", "#37a457"], ["bad", "#c65a43"],
        ["warn", "#ee9530"], ["mana", "#538cb3"], ["ink", "#1e1a25"], ["shadow", "#0d0a11"], ["dim", "#0d0a11"],
        ["row_hover", "#36313f"], ["row_select", "#565061"], ["disabled", "#565061"], ["title", "#fbeea0"], ["backdrop", "#141118"]];
    for (var _k = 0; _k < array_length(_need); _k++) if (_cols[$ _need[_k][0]] == undefined) _cols[$ _need[_k][0]] = ui__hex(_need[_k][1]);
    var _sp = data_get(_raw, "spacing", {});
    var _anim = data_get(_raw, "anim", {});
    global.__ui.theme = {
        raw: _raw, cols: _cols, styles: data_get(_raw, "styles", {}),
        xs: data_get(_sp, "xs", 4), s: data_get(_sp, "s", 8), m: data_get(_sp, "m", 12),
        open_s: data_get(_anim, "open_s", 0.15), slide_px: data_get(_anim, "slide_px", 8), bar_rate: data_get(_anim, "bar_rate", 4),
        drag_px: data_get(data_get(_raw, "drag", {}), "threshold_px", 4)
    };
}

/// "#rrggbb" -> colour (black on error).
function ui__hex(_s) {
    var _v = 0;
    var _h = string_upper(_s);
    for (var _i = 2; _i <= 7; _i++) {
        var _d = string_pos(string_char_at(_h, _i), "0123456789ABCDEF") - 1;
        if (_d < 0) return c_black;
        _v = _v * 16 + _d;
    }
    return make_colour_rgb((_v >> 16) & 255, (_v >> 8) & 255, _v & 255);
}

/// @function ui_theme_colour(token)
/// @returns {Real} Theme colour (unknown token: the text colour, WARN once)
function ui_theme_colour(_token) {
    var _c = global.__ui.theme.cols[$ _token];
    if (_c == undefined) {
        log_once("ui_col_" + string(_token), LogLevel.WARN, "ui", "unknown colour token '" + string(_token) + "'");
        return global.__ui.theme.cols.text;
    }
    return _c;
}

/// @function ui_style(name)
/// @returns {Struct} Style struct from ui_theme.json `styles` ({} if missing)
function ui_style(_name) {
    var _s = global.__ui.theme.styles[$ _name];
    return is_struct(_s) ? _s : {};
}

/// @function ui_style_get(name, key, default)
/// @returns {Any}
function ui_style_get(_name, _key, _def) {
    return data_get(ui_style(_name), _key, _def);
}

/// @function ui_spacing(which)
/// @returns {Real} "xs" 4 / "s" 8 / "m" 12 (theme)
function ui_spacing(_which) {
    var _T = global.__ui.theme;
    switch (_which) { case "xs": return _T.xs; case "m": return _T.m; }
    return _T.s;
}

// =====================================================================================
// UI kit (manifest slot `ui`)
// =====================================================================================

/// @function ui_kit_load()
/// @description Reads the `ui` slot of the ui manifest: 9-slices (insets, states), slot / bar / cursor / icon keys,
///              and resolves frame handles. Missing = placeholders (rect fills), logged once.
function ui_kit_load() {
    var _slot = ui__read_kit_slot();
    var _K = { ok: is_struct(_slot), nine: {}, nine_names: [], slot: {}, fills: {}, fills_thin: {}, cursors: {}, icons: {}, demo: {},
        divider: -1, slot_size: 28, icon_off: 2, fill_h: 6, fill_h_thin: 2 };
    if (!_K.ok) {
        log_error("ui", "no `ui` slot in the art manifests (run tools/art/gen_ui.py): panels draw as flat rectangles");
        global.__ui.kit = _K;
        return;
    }
    var _nine = data_get(_slot, "nine", {});
    var _nn = variable_struct_get_names(_nine);
    for (var _i = 0; _i < array_length(_nn); _i++) {
        var _n = _nine[$ _nn[_i]];
        var _states = data_get(_n, "states", {});
        var _sn = variable_struct_get_names(_states);
        var _N = { l: data_get(_n, "l", 0), t: data_get(_n, "t", 0), r: data_get(_n, "r", 0), b: data_get(_n, "b", 0),
            pad: data_get(_n, "pad", [4, 4, 4, 4]), w: data_get(_n, "w", 8), h: data_get(_n, "h", 8), states: {}, first: undefined };
        for (var _j = 0; _j < array_length(_sn); _j++) {
            var _st = { h: asset_frame(_states[$ _sn[_j]]), spr: -1, sx: 0, sy: 0, sw: 0, sh: 0 };
            _N.states[$ _sn[_j]] = _st;
            if (_N.first == undefined || _sn[_j] == "normal" || _sn[_j] == "base") _N.first = _st;
        }
        _K.nine[$ _nn[_i]] = _N;
        array_push(_K.nine_names, _nn[_i]);
    }
    var _sl = data_get(_slot, "slot", {});
    _K.slot_size = data_get(_sl, "size", 28);
    _K.icon_off = data_get(_sl, "icon_off", 2);
    ui__handles_into(data_get(_sl, "states", {}), _K.slot);
    var _bar = data_get(_slot, "bar", {});
    _K.fill_h = data_get(_bar, "fill_h", 6);
    _K.fill_h_thin = data_get(_bar, "fill_h_thin", 2);
    ui__handles_into(data_get(_bar, "fills", {}), _K.fills);
    ui__handles_into(data_get(_bar, "fills_thin", {}), _K.fills_thin);
    ui__handles_into(data_get(_slot, "cursors", {}), _K.cursors);
    ui__handles_into(data_get(_slot, "icons", {}), _K.icons);
    ui__handles_into(data_get(_slot, "demo_icons", {}), _K.demo);
    _K.divider = asset_frame(data_get(_slot, "divider", "ui/divider/base"));
    global.__ui.kit = _K;
    global.__ui.kit_gen = -1;
}

/// {name: key} -> {name: handle}
function ui__handles_into(_src, _dst) {
    var _n = variable_struct_get_names(_src);
    for (var _i = 0; _i < array_length(_n); _i++) _dst[$ _n[_i]] = asset_frame(_src[$ _n[_i]]);
}

function ui__read_kit_slot() {
    var _index = data_load_json(ASSET_INDEX_FILE);
    if (!is_struct(_index)) return undefined;
    var _sets = data_get(_index, "sets", []);
    if (!is_array(_sets)) return undefined;
    for (var _i = 0; _i < array_length(_sets); _i++) {
        var _e = _sets[_i];
        if (!is_struct(_e) || _e[$ "set"] != UI_KIT_SET || !is_string(_e[$ "manifest"])) continue;
        var _doc = data_load_json(_e.manifest);
        return is_struct(_doc) ? _doc[$ "ui"] : undefined;
    }
    return undefined;
}

/// Re-reads atlas rects of every 9-slice state when the asset system moved pages.
function ui__kit_refresh() {
    var _U = global.__ui;
    var _gen = asset_draw_gen();
    if (_gen == _U.kit_gen) return;
    _U.kit_gen = _gen;
    var _K = _U.kit;
    var _p = _U.part;
    for (var _i = 0; _i < array_length(_K.nine_names); _i++) {
        var _N = _K.nine[$ _K.nine_names[_i]];
        var _sn = variable_struct_get_names(_N.states);
        for (var _j = 0; _j < array_length(_sn); _j++) {
            var _st = _N.states[$ _sn[_j]];
            var _r = asset_frame_part(_st.h, _p);
            if (_r != 0) { _st.spr = -1; if (_r == 1) _U.kit_gen = -1; continue; }   // pending: retry; missing: skip
            _st.spr = _p[0]; _st.sx = _p[1]; _st.sy = _p[2]; _st.sw = _p[3]; _st.sh = _p[4];
        }
    }
}

/// @function ui_on_art_reloaded()
/// @description `reload art`: re-read the kit and the font, drop cached text runs, relayout every screen.
function ui_on_art_reloaded() {
    ui_kit_load();
    font_reload();
    ui_text_cache_clear();
    ui_mark_all_dirty(true);
}

/// @function ui_nine(name)
/// @returns {Struct|Undefined} 9-slice definition {l, t, r, b, pad, w, h, states}
function ui_nine(_name) {
    return global.__ui.kit.nine[$ _name];
}

/// @function ui_nine_draw(name, state, x, y, w, h, [alpha], [colour])
/// @description 9-slice: corners 1:1, edges stretched along their axis, centre stretched. Unknown state = the
///              first state. Missing kit = a flat rectangle in the panel colour. Draw events only; no allocation.
function ui_nine_draw(_name, _state, _x, _y, _w, _h, _alpha = 1, _col = c_white) {
    var _U = global.__ui;
    var _N = _U.kit.nine[$ _name];
    _x = floor(_x); _y = floor(_y); _w = floor(_w); _h = floor(_h);
    if (_w <= 0 || _h <= 0) return;
    if (_N == undefined) {
        render_rect(_x, _y, _w, _h, ui_theme_colour("row_hover"), _alpha);
        render_rect_outline(_x, _y, _w, _h, ui_theme_colour("shadow"), _alpha);
        _U.draws += 2;
        return;
    }
    ui__kit_refresh();
    var _S = _N.states[$ _state];
    if (_S == undefined) _S = _N.first;
    var _spr = _S.spr;
    if (_spr < 0) return;
    var _sx = _S.sx, _sy = _S.sy, _sw = _S.sw, _sh = _S.sh;
    var _l = _N.l, _t = _N.t, _r = _N.r, _b = _N.b;
    if (_w < _l + _r || _h < _t + _b) {             // smaller than the corners: stretch the whole frame
        draw_sprite_part_ext(_spr, 0, _sx, _sy, _sw, _sh, _x, _y, _w / _sw, _h / _sh, _col, _alpha);
        _U.draws += 1;
        return;
    }
    var _mw = _sw - _l - _r, _mh = _sh - _t - _b;      // source middle
    var _cw = _w - _l - _r, _ch = _h - _t - _b;        // destination middle
    var _fx = (_mw > 0) ? _cw / _mw : 0;
    var _fy = (_mh > 0) ? _ch / _mh : 0;
    if (_t > 0) {
        if (_l > 0) draw_sprite_part_ext(_spr, 0, _sx, _sy, _l, _t, _x, _y, 1, 1, _col, _alpha);
        if (_mw > 0 && _cw > 0) draw_sprite_part_ext(_spr, 0, _sx + _l, _sy, _mw, _t, _x + _l, _y, _fx, 1, _col, _alpha);
        if (_r > 0) draw_sprite_part_ext(_spr, 0, _sx + _sw - _r, _sy, _r, _t, _x + _w - _r, _y, 1, 1, _col, _alpha);
    }
    if (_mh > 0 && _ch > 0) {
        if (_l > 0) draw_sprite_part_ext(_spr, 0, _sx, _sy + _t, _l, _mh, _x, _y + _t, 1, _fy, _col, _alpha);
        if (_mw > 0 && _cw > 0) draw_sprite_part_ext(_spr, 0, _sx + _l, _sy + _t, _mw, _mh, _x + _l, _y + _t, _fx, _fy, _col, _alpha);
        if (_r > 0) draw_sprite_part_ext(_spr, 0, _sx + _sw - _r, _sy + _t, _r, _mh, _x + _w - _r, _y + _t, 1, _fy, _col, _alpha);
    }
    if (_b > 0) {
        if (_l > 0) draw_sprite_part_ext(_spr, 0, _sx, _sy + _sh - _b, _l, _b, _x, _y + _h - _b, 1, 1, _col, _alpha);
        if (_mw > 0 && _cw > 0) draw_sprite_part_ext(_spr, 0, _sx + _l, _sy + _sh - _b, _mw, _b, _x + _l, _y + _h - _b, _fx, 1, _col, _alpha);
        if (_r > 0) draw_sprite_part_ext(_spr, 0, _sx + _sw - _r, _sy + _sh - _b, _r, _b, _x + _w - _r, _y + _h - _b, 1, 1, _col, _alpha);
    }
    _U.draws += 9;
}

/// @function ui_bar_draw(x, y, w, frac, fill, [thin], [alpha])
/// @description Bar frame (9-slice) + fill strip stretched to frac of the inner width. fill = a kit fill name
///              ("hp", "mana", "stamina", "xp", "soul", "taint", "white", "enemy"). Height: 10 (thin 4).
function ui_bar_draw(_x, _y, _w, _frac, _fill, _thin = false, _alpha = 1) {
    var _K = global.__ui.kit;
    var _h = _thin ? 4 : 10;
    var _in = _thin ? 1 : 2;
    ui_nine_draw(_thin ? "bar_frame_thin" : "bar_frame", "base", _x, _y, _w, _h, _alpha);
    var _fw = floor((_w - _in * 2) * clamp(_frac, 0, 1));
    if (_fw <= 0) return;
    var _hd = _thin ? _K.fills_thin[$ _fill] : _K.fills[$ _fill];
    if (_hd == undefined) return;
    var _p = global.__ui.part;          // the fill is a 1 px column: stretch it to the filled width
    if (asset_frame_part(_hd, _p) != 0) return;
    draw_sprite_part_ext(_p[0], 0, _p[1], _p[2], _p[3], _p[4], floor(_x) + _in, floor(_y) + _in, _fw / max(1, _p[3]), 1, c_white, _alpha);
    global.__ui.draws += 2;
}

/// @function ui_icon(name)
/// @returns {Real} Frame handle of a 12x12 kit icon (-1 if unknown)
function ui_icon(_name) {
    var _h = global.__ui.kit.icons[$ _name];
    return (_h == undefined) ? -1 : _h;
}

/// @function ui_demo_icon(name)
/// @returns {Real} Frame handle of a 24x24 demo item icon (-1 if unknown)
function ui_demo_icon(_name) {
    var _h = global.__ui.kit.demo[$ _name];
    return (_h == undefined) ? -1 : _h;
}

/// @function ui_slot_frame(state)
/// @returns {Real} Frame handle of a slot state ("empty", "hover", "selected", "locked", "drop_ok", "drop_bad")
function ui_slot_frame(_state) {
    var _h = global.__ui.kit.slot[$ _state];
    return (_h == undefined) ? -1 : _h;
}

// =====================================================================================
// Screens
// =====================================================================================

/// @function UiScreen(name, [flags])
/// @description A screen on the stack. flags: {modal, transparent, pauses_game, input_ctx (default true), closable,
///              focus_ring (default true: the keyboard / pad focus ring is drawn)}.
///              Callbacks (all optional, set after construction): on_push(S) build widgets into S.root,
///              on_focus(S), on_blur(S), on_update(S, dt), on_back(S) -> true if handled, on_pop(S),
///              on_layout(S, gui_w, gui_h) before every layout (title screen: sizes that follow the GUI size).
function UiScreen(_name, _flags = {}) constructor {
    name = _name;
    modal = data_get(_flags, "modal", false);
    transparent = data_get(_flags, "transparent", false);
    pauses_game = data_get(_flags, "pauses_game", false);
    input_ctx = data_get(_flags, "input_ctx", true);
    closable = data_get(_flags, "closable", true);
    close_outside = data_get(_flags, "close_outside", false);   // a click outside every widget = back (menus)
    dim = data_get(_flags, "dim", modal);
    focus_ring = data_get(_flags, "focus_ring", true);
    root = ui__make_root(self);
    focus = undefined;
    focus_mem = undefined;
    focusables = [];
    tabs = undefined;               // the TABS widget that ui_tab_prev / ui_tab_next drive
    dirty = true;
    alive = false;
    ctx_owner = "";
    t_open = 0;
    alpha = 1;
    slide = 0;
    data = undefined;
    on_push = undefined; on_focus = undefined; on_blur = undefined; on_update = undefined; on_back = undefined; on_pop = undefined;
    on_layout = undefined;
}

/// Root widget of a screen: fills the GUI, layout NONE (children anchor to the screen edges / centre).
function ui__make_root(_S) {
    var _r = new UiWidget(UiKind.PANEL);
    _r.req_w = -1;
    _r.req_h = -1;
    _r.screen = _S;
    return _r;
}

/// @function ui_push(screen)
/// @description Queues a push (applied at the end of ui_update or by ui_flush). Lifecycle: on_push (build) ->
///              layout -> previous top on_blur -> on_focus. A screen with input_ctx pushes InputCtx.UI.
function ui_push(_S) {
    array_push(global.__ui.ops, { op: 0, s: _S });
}

/// @function ui_pop([screen])
/// @description Queues popping the top screen (or the given screen and everything above it).
function ui_pop(_S = undefined) {
    array_push(global.__ui.ops, { op: 1, s: _S });
}

/// @function ui_replace(screen)
/// @description Queues pop of the top + push of screen (one frame, no flicker).
function ui_replace(_S) {
    array_push(global.__ui.ops, { op: 1, s: undefined });
    array_push(global.__ui.ops, { op: 0, s: _S });
}

/// @function ui_clear()
/// @description Queues popping every screen.
function ui_clear() {
    array_push(global.__ui.ops, { op: 2, s: undefined });
}

/// @function ui_flush()
/// @description Applies queued push / pop / replace now (state hooks, tests). Ops queued by callbacks run too.
function ui_flush() {
    var _U = global.__ui;
    var _guard = 0;
    while (array_length(_U.ops) > 0 && _guard < 64) {
        _guard += 1;
        var _ops = _U.ops;
        _U.ops = [];
        for (var _i = 0; _i < array_length(_ops); _i++) {
            var _o = _ops[_i];
            if (_o.op == 0) ui__do_push(_o.s);
            else if (_o.op == 1) ui__do_pop(_o.s);
            else while (array_length(_U.stack) > 0) ui__do_pop(undefined);
        }
    }
}

function ui__do_push(_S) {
    var _U = global.__ui;
    if (_S.alive) { log_warn("ui", "push: screen '" + _S.name + "' is already on the stack"); return; }
    var _prev = ui_top();
    _U.serial += 1;
    if (!_S.root.alive) {               // pushed again after a pop: fresh widget tree, built again by on_push
        _S.root = ui__make_root(_S);
        _S.focus = undefined;
        _S.focus_mem = undefined;
        _S.tabs = undefined;
    }
    _S.alive = true;
    _S.t_open = 0;
    _S.alpha = 0;
    _S.dirty = true;
    array_push(_U.stack, _S);
    if (_S.input_ctx) {
        _S.ctx_owner = "ui_" + _S.name + "_" + string(_U.serial);
        ui__ctx_sync();
    }
    if (is_callable(_S.on_push)) _S.on_push(_S);
    ui__layout_screen(_S);
    if (_prev != undefined && is_callable(_prev.on_blur)) _prev.on_blur(_prev);
    if (_S.focus == undefined) ui__focus_default(_S);
    if (is_callable(_S.on_focus)) _S.on_focus(_S);
    var _ps = evt_scratch();                       // Step 39: tutorial objectives
    _ps.screen = _S.name;
    evt_emit("ui_screen_opened", _ps);
    log_debug("ui", "push " + _S.name + " (stack " + string(array_length(_U.stack)) + ")");
}

function ui__do_pop(_S) {
    var _U = global.__ui;
    var _n = array_length(_U.stack);
    if (_n == 0) return;
    var _idx = _n - 1;
    if (_S != undefined) {
        _idx = -1;
        for (var _i = _n - 1; _i >= 0; _i--) if (_U.stack[_i] == _S) { _idx = _i; break; }
        if (_idx < 0) return;
        while (array_length(_U.stack) - 1 > _idx) ui__do_pop(undefined);   // pop everything above it first
    }
    var _top = _U.stack[array_length(_U.stack) - 1];
    // failure modes: a drag whose source lives here is cancelled; text editing ends; hover / press refs dropped
    if (_U.drag.active || _U.drag.pending) { if (_U.drag.screen == _top) ui_drag_cancel(); }
    if (_U.text_active != undefined && _U.text_active.screen == _top) ui__text_end(false);
    if (_U.hover != undefined && _U.hover.screen == _top) _U.hover = undefined;
    if (_U.press != undefined && _U.press.screen == _top) _U.press = undefined;
    if (_U.scroll_drag != undefined && _U.scroll_drag.screen == _top) _U.scroll_drag = undefined;
    if (_U.tooltip.w != undefined && _U.tooltip.w.screen == _top) { _U.tooltip.w = undefined; _U.tooltip.shown = false; }
    if (is_callable(_top.on_blur)) _top.on_blur(_top);
    if (is_callable(_top.on_pop)) _top.on_pop(_top);
    array_pop(_U.stack);
    _top.alive = false;
    ui__ctx_sync();
    ui__free_tree(_top.root);
    _top.focusables = [];
    var _nt = ui_top();
    if (_nt != undefined) {
        if (_nt.focus == undefined || !_nt.focus.alive) ui__focus_default(_nt);
        if (is_callable(_nt.on_focus)) _nt.on_focus(_nt);
    }
    var _pc = evt_scratch();
    _pc.screen = _top.name;
    evt_emit("ui_screen_closed", _pc);
    log_debug("ui", "pop " + _top.name + " (stack " + string(array_length(_U.stack)) + ")");
}

/// @function ui_top()
/// @returns {Struct|Undefined} Top screen
function ui_top() {
    var _s = global.__ui.stack;
    var _n = array_length(_s);
    return (_n > 0) ? _s[_n - 1] : undefined;
}

/// @function ui_stack_depth()
/// @returns {Real}
function ui_stack_depth() {
    return array_length(global.__ui.stack);
}

/// @function ui_find_screen(name)
/// @returns {Struct|Undefined}
function ui_find_screen(_name) {
    var _s = global.__ui.stack;
    for (var _i = array_length(_s) - 1; _i >= 0; _i--) if (_s[_i].name == _name) return _s[_i];
    return undefined;
}

/// @function ui_pauses_game()
/// @returns {Bool} True while any screen with pauses_game is on the stack (Part B pause / menus read it)
function ui_pauses_game() {
    var _s = global.__ui.stack;
    for (var _i = 0; _i < array_length(_s); _i++) if (_s[_i].pauses_game) return true;
    return false;
}

/// @function ui_wants_input()
/// @returns {Bool} True when a screen that takes input is open (gameplay code may skip its own pointer handling)
function ui_wants_input() {
    return ui__input_screen() != undefined;
}

/// @function ui_mark_all_dirty([rebuild_text])
/// @description Relayout every screen (GUI size / scale change, art reload). rebuild_text drops label runs.
function ui_mark_all_dirty(_rebuild = false) {
    var _s = global.__ui.stack;
    for (var _i = 0; _i < array_length(_s); _i++) {
        _s[_i].dirty = true;
        if (_rebuild) ui__tree_text_dirty(_s[_i].root);
    }
}

// =====================================================================================
// Input contexts (owner-checked stack, Step 03)
// =====================================================================================

/// Owner wanted at position i of the UI's context block: one UI context per input screen (stack order), then the
/// text-input CONSOLE context while a field is edited. Returns "" past the end; kind via ui__ctx_want_kind.
function ui__ctx_want(_i) {
    var _s = global.__ui.stack;
    var _k = 0;
    for (var _j = 0; _j < array_length(_s); _j++) {
        if (!_s[_j].input_ctx) continue;
        if (_k == _i) return _s[_j].ctx_owner;
        _k += 1;
    }
    if (_k == _i && global.__ui.text_active != undefined) return UI_TEXT_CTX_OWNER;
    return "";
}

/// Brings the UI's input contexts in line with the screen stack. The stack is owner-checked (a pop must be the
/// top), and the console pushes its own context: so the UI never pushes while the console is open (a screen opened
/// by a console command gets its context once the console closes) and pops only its own top entry (a pop under the
/// console waits until it closes). Called on push / pop / text begin / end and every ui_update; no allocation when
/// nothing changes.
function ui__ctx_sync() {
    var _U = global.__ui;
    var _have = _U.ctx_owners;
    var _k = 0;
    while (_k < array_length(_have) && _have[_k] == ui__ctx_want(_k)) _k += 1;
    while (array_length(_have) > _k) {
        var _top = _have[array_length(_have) - 1];
        if (input_ctx_top_owner() != _top) return;           // something else (console) is above: retry later
        input_ctx_pop(_top);
        array_pop(_have);
        array_pop(_U.ctx_kinds);
    }
    if (con_is_open()) return;
    var _want = ui__ctx_want(_k);
    while (_want != "") {
        var _kind = (_want == UI_TEXT_CTX_OWNER) ? InputCtx.CONSOLE : InputCtx.UI;
        if (!input_ctx_push(_kind, _want)) return;
        array_push(_have, _want);
        array_push(_U.ctx_kinds, _kind);
        _k += 1;
        _want = ui__ctx_want(_k);
    }
}

/// Topmost screen that takes input (input_ctx), or undefined.
function ui__input_screen() {
    var _s = global.__ui.stack;
    for (var _i = array_length(_s) - 1; _i >= 0; _i--) if (_s[_i].input_ctx) return _s[_i];
    return undefined;
}

// =====================================================================================
// Update (obj_game Step, after the console, before the state logic)
// =====================================================================================

/// @function ui_update()
/// @description Real-time UI frame: device / nav mode, text input, drag, mouse, navigation, widget ticks, layout,
///              tooltips, toasts, then the queued screen ops. Runs while the game is paused.
function ui_update() {
    var _U = global.__ui;
    var _t0 = get_timer();
    _U.frame += 1;
    _U.dt = clamp(delta_time / 1000000, 0, 0.1);
    _U.draws_last = _U.draws;
    _U.draws = 0;
    ui_text_frame();
    ui__ctx_sync();                     // contexts deferred while the console was open (see ui__ctx_sync)
    var _S = ui__input_screen();
    _U.mx = render_win_to_gui_x(window_mouse_get_x());
    _U.my = render_win_to_gui_y(window_mouse_get_y());
    if (_S != undefined && !con_is_open()) {
        // device decides hover vs focus ring
        if (input_device_active() == InputDevice.PAD) _U.nav_mode = UiNavMode.NAV;
        if (abs(_U.mx - _U.mouse_x0) >= 1 || abs(_U.my - _U.mouse_y0) >= 1) {
            if (_U.mouse_x0 >= 0) _U.nav_mode = UiNavMode.POINTER;
            _U.mouse_x0 = _U.mx; _U.mouse_y0 = _U.my;
        }
        if (_U.text_active != undefined) ui__text_update();
        else {
            ui__mouse_update(_S);
            ui__nav_update(_S);
        }
    }
    // screens: open tweens, per-screen update, widget ticks, layout
    var _st = _U.stack;
    for (var _i = 0; _i < array_length(_st); _i++) {
        var _sc = _st[_i];
        _sc.t_open += _U.dt;
        var _k = (_U.theme.open_s > 0) ? clamp(_sc.t_open / _U.theme.open_s, 0, 1) : 1;
        _sc.alpha = util_ease(Ease.OUT_QUAD, _k);
        _sc.slide = (1 - _sc.alpha) * _U.theme.slide_px;
        if (is_callable(_sc.on_update)) _sc.on_update(_sc, _U.dt);
        ui__tick_tree(_sc.root, _U.dt);
        if (_sc.dirty) ui__layout_screen(_sc);
    }
    ui__tooltip_update(_S);
    ui__toasts_update();
    ui__cursor_update(_S);
    ui_flush();
    _U.update_us = get_timer() - _t0;
}

/// Mouse: hover (hover -> focus in pointer mode), press / click, right-click context, wheel, scrollbar drag, drag start.
function ui__mouse_update(_S) {
    var _U = global.__ui;
    var _mx = _U.mx, _my = _U.my;
    var _hit = ui__hit_stack(_mx, _my);
    var _hov = ui__interactive_of(_hit);
    if (_hov != _U.hover) {
        _U.hover = _hov;
        if (_hov != undefined && _U.nav_mode == UiNavMode.POINTER && _hov.focusable && _hov.enabled && _hov.screen == _S) ui_focus_set(_hov, false);
    }
    // drag in progress (mouse)
    if (_U.drag.active && !_U.drag.pad) {
        _U.drag.x = _mx; _U.drag.y = _my;
        ui__drag_set_target(_hov);
        if (mouse_check_button_pressed(mb_right)) { ui_drag_cancel(); return; }
        if (mouse_check_button_released(mb_left)) { ui__drag_drop(_hov); return; }
        return;
    }
    // scrollbar dragging
    if (_U.scroll_drag != undefined) {
        if (mouse_check_button(mb_left)) ui__scrollbar_drag(_U.scroll_drag, _my);
        else _U.scroll_drag = undefined;
        return;
    }
    if (mouse_check_button_pressed(mb_left)) {
        _U.nav_mode = UiNavMode.POINTER;
        if (_hit != undefined && ui__scrollbar_hit(_hit, _mx, _my)) return;
        _U.press = _hov;
        _U.press_x = _mx; _U.press_y = _my;
        if (_hov != undefined) {
            _hov.pressed = true;
            if (_hov.focusable && _hov.enabled) ui_focus_set(_hov, false);
            ui_widget_on_press(_hov, _mx, _my);
        } else if (_S.close_outside) {
            ui__feedback("back");                             // click outside a context menu closes it
            if (!(is_callable(_S.on_back) && _S.on_back(_S))) ui_pop(_S);
        }
    }
    var _P = _U.press;
    if (_P != undefined && mouse_check_button(mb_left)) {
        if (!_U.drag.active && is_callable(_P.drag_source) && _P.enabled
            && point_distance(_U.press_x, _U.press_y, _mx, _my) >= _U.theme.drag_px) {
            _P.pressed = false;
            _U.press = undefined;
            ui_drag_begin(_P, false);
        }
    }
    if (mouse_check_button_released(mb_left)) {
        if (_P != undefined) {
            _P.pressed = false;
            if (_P == _hov) ui_activate(_P);
        }
        _U.press = undefined;
    }
    if (mouse_check_button_pressed(mb_right) && _hov != undefined && is_callable(_hov.on_context)) {
        ui__feedback("accept");
        _hov.on_context(_hov, _mx, _my);
    }
    var _wheel = mouse_wheel_down() - mouse_wheel_up();
    if (_wheel != 0 && _hit != undefined) {
        var _sc = ui__scrollable_of(_hit);
        if (_sc != undefined) ui_widget_scroll(_sc, _wheel);
    }
}

/// Keyboard / gamepad: nav, Tab, accept, back, tab switching.
function ui__nav_update(_S) {
    var _U = global.__ui;
    var _nx = input_nav_x("ui_nav");
    var _ny = input_nav_y("ui_nav");
    var _acc = input_pressed("ui_accept");
    var _back = input_pressed("ui_back");
    var _tab = input_pressed("ui_focus_next");
    var _tp = input_repeat("ui_tab_prev");
    var _tn = input_repeat("ui_tab_next");
    if (_nx != 0 || _ny != 0 || _acc || _tab) _U.nav_mode = UiNavMode.NAV;
    if (_U.drag.active && _U.drag.pad) { _U.drag.x = -1; }
    if (_back) {
        if (_U.drag.active || _U.drag.pending) { ui_drag_cancel(); return; }
        ui__feedback("back");
        if (is_callable(_S.on_back) && _S.on_back(_S)) return;
        if (_S.closable) ui_pop(_S);
        return;
    }
    if (_tab) {
        ui__focus_cycle(_S, keyboard_check(vk_shift) ? -1 : 1);
        return;
    }
    if ((_tp || _tn) && _S.tabs != undefined && _S.tabs.alive) {
        ui_tabs_select(_S.tabs, _S.tabs.sel + (_tn ? 1 : -1), true);
        return;
    }
    var _F = _S.focus;
    if (_nx != 0 || _ny != 0) {
        var _dir = (_nx < 0) ? UiDir.LEFT : ((_nx > 0) ? UiDir.RIGHT : ((_ny < 0) ? UiDir.UP : UiDir.DOWN));
        if (_F != undefined && ui_widget_nav(_F, _dir)) return;      // list / tabs / grid-internal navigation
        ui_focus_move(_S, _dir);
        if (_U.drag.active && _U.drag.pad) ui__drag_set_target(_S.focus);
        return;
    }
    if (_acc && _F != undefined) {
        if (_U.drag.active && _U.drag.pad) { ui__drag_drop(_F); return; }
        if (is_callable(_F.drag_source) && _F.enabled && _F.pad_pickup) {
            if (ui_drag_begin(_F, true)) return;
        }
        ui_activate(_F);
    }
}

// =====================================================================================
// Hit testing
// =====================================================================================

/// Deepest widget under (x, y) on the topmost screen that is hit; modal screens stop the search.
function ui__hit_stack(_x, _y) {
    var _s = global.__ui.stack;
    for (var _i = array_length(_s) - 1; _i >= 0; _i--) {
        var _S = _s[_i];
        if (!_S.input_ctx) continue;
        var _w = ui__hit(_S.root, _x, _y);
        if (_w != undefined && _w != _S.root) return _w;
        if (_S.modal || !_S.transparent) return _w;      // opaque / modal screens block what is below
    }
    return undefined;
}

/// Recursive hit test (children last-drawn first), respecting visibility and clip rects.
function ui__hit(_w, _x, _y) {
    if (!_w.shown) return undefined;
    if (_x < _w.wx || _y < _w.wy || _x >= _w.wx + _w.ww || _y >= _w.wy + _w.wh) return undefined;
    var _c = _w.clip;
    if (_x < _c[0] || _y < _c[1] || _x >= _c[2] || _y >= _c[3]) return undefined;
    var _ch = _w.children;
    for (var _i = array_length(_ch) - 1; _i >= 0; _i--) {
        var _r = ui__hit(_ch[_i], _x, _y);
        if (_r != undefined) return _r;
    }
    return _w;
}

/// Nearest ancestor-or-self that reacts to the pointer.
function ui__interactive_of(_w) {
    while (_w != undefined) {
        if (_w.focusable || is_callable(_w.drop_accepts) || is_callable(_w.drag_source) || is_callable(_w.on_context)) return _w;
        _w = _w.parent;
    }
    return undefined;
}

/// Nearest ancestor-or-self that scrolls (LIST, SCROLL).
function ui__scrollable_of(_w) {
    while (_w != undefined) {
        if (_w.kind == UiKind.LIST || _w.kind == UiKind.SCROLL) return _w;
        _w = _w.parent;
    }
    return undefined;
}

// =====================================================================================
// Focus
// =====================================================================================

/// @function ui_focus_set(widget, [feedback])
/// @description Moves the screen's focus (blur old / focus new, scroll into view). feedback emits ui_feedback focus.
function ui_focus_set(_w, _fb = true) {
    if (_w == undefined || !_w.alive) return;
    var _S = _w.screen;
    if (_S == undefined || _S.focus == _w) return;
    if (_S.focus != undefined) _S.focus.focused = false;
    _S.focus = _w;
    _S.focus_mem = _w;
    _w.focused = true;
    ui_widget_scroll_into_view(_w);
    if (_fb) ui__feedback("focus");
}

/// @function ui_focus_get([screen])
/// @returns {Struct|Undefined} Focused widget of the screen (default: the input screen)
function ui_focus_get(_S = undefined) {
    if (_S == undefined) _S = ui__input_screen();
    return (_S == undefined) ? undefined : _S.focus;
}

/// First focusable of a screen (or the remembered one).
function ui__focus_default(_S) {
    if (_S.focus_mem != undefined && _S.focus_mem.alive && _S.focus_mem.shown && _S.focus_mem.enabled) { ui_focus_set(_S.focus_mem, false); return; }
    var _f = _S.focusables;
    for (var _i = 0; _i < array_length(_f); _i++) if (_f[_i].enabled) { ui_focus_set(_f[_i], false); return; }
    _S.focus = undefined;
}

/// Tab order = tree order of the focusables (built at layout).
function ui__focus_cycle(_S, _d) {
    var _f = _S.focusables;
    var _n = array_length(_f);
    if (_n == 0) return;
    var _cur = -1;
    for (var _i = 0; _i < _n; _i++) if (_f[_i] == _S.focus) { _cur = _i; break; }
    for (var _k = 1; _k <= _n; _k++) {
        var _j = ((_cur + _d * _k) mod _n + _n) mod _n;
        if (_f[_j].enabled) { ui_focus_set(_f[_j]); return; }
    }
}

/// @function ui_focus_move(screen, dir)
/// @description Explicit override (widget.nav[dir]) first; then a wrapping grid in reading order (horizontal);
///              then the spatial search (nearest in the direction, overlap bias). No candidate = stay (stop).
/// @returns {Bool} True if the focus moved
function ui_focus_move(_S, _dir) {
    var _t = ui_focus_target(_S, _S.focus, _dir);
    if (_t == undefined) return false;
    ui_focus_set(_t);
    return true;
}

/// @function ui_focus_target(screen, from, dir)
/// @description Pure search used by navigation and the selftests.
/// @returns {Struct|Undefined}
function ui_focus_target(_S, _F, _dir) {
    if (_F == undefined) {
        var _f0 = _S.focusables;
        for (var _q = 0; _q < array_length(_f0); _q++) if (_f0[_q].enabled) return _f0[_q];
        return undefined;
    }
    var _ov = _F.nav[_dir];
    if (_ov != undefined && _ov.alive && _ov.shown && _ov.enabled) return _ov;
    var _P = _F.parent;
    if (_P != undefined && _P.kind == UiKind.GRID && _P.wrap_nav && (_dir == UiDir.LEFT || _dir == UiDir.RIGHT)) {
        // reading order inside the grid: right at the row end -> next row's first cell; left -> previous row's last
        var _own = ui__spatial(_S.focusables, _F, _dir, _P);
        if (_own != undefined) return _own;
        var _ch = _P.children;
        var _idx = -1;
        for (var _i = 0; _i < array_length(_ch); _i++) if (_ch[_i] == _F) { _idx = _i; break; }
        var _step = (_dir == UiDir.RIGHT) ? 1 : -1;
        for (var _j = _idx + _step; _j >= 0 && _j < array_length(_ch); _j += _step) {
            if (_ch[_j].focusable && _ch[_j].enabled && _ch[_j].shown) return _ch[_j];
        }
    }
    return ui__spatial(_S.focusables, _F, _dir, undefined);
}

/// Nearest focusable in a direction. within = only children of that widget. Score = gap along the direction +
/// 2 x gap across it, + 1000 when the ranges across the direction do not overlap (overlap bias).
function ui__spatial(_list, _F, _dir, _within) {
    var _best = undefined;
    var _bs = infinity;
    var _fx0 = _F.wx, _fy0 = _F.wy, _fx1 = _F.wx + _F.ww, _fy1 = _F.wy + _F.wh;
    var _fcx = (_fx0 + _fx1) * 0.5, _fcy = (_fy0 + _fy1) * 0.5;
    for (var _i = 0; _i < array_length(_list); _i++) {
        var _c = _list[_i];
        if (_c == _F || !_c.enabled || !_c.shown) continue;
        if (_within != undefined && _c.parent != _within) continue;
        var _x0 = _c.wx, _y0 = _c.wy, _x1 = _c.wx + _c.ww, _y1 = _c.wy + _c.wh;
        var _ccx = (_x0 + _x1) * 0.5, _ccy = (_y0 + _y1) * 0.5;
        var _along, _across, _ov;
        switch (_dir) {
            case UiDir.RIGHT: if (_ccx <= _fcx + 0.5 || _x1 <= _fx1) continue; _along = max(0, _x0 - _fx1); _ov = (_y0 < _fy1 && _y1 > _fy0); _across = _ov ? abs(_ccy - _fcy) * 0.25 : max(_y0 - _fy1, _fy0 - _y1); break;
            case UiDir.LEFT:  if (_ccx >= _fcx - 0.5 || _x0 >= _fx0) continue; _along = max(0, _fx0 - _x1); _ov = (_y0 < _fy1 && _y1 > _fy0); _across = _ov ? abs(_ccy - _fcy) * 0.25 : max(_y0 - _fy1, _fy0 - _y1); break;
            case UiDir.DOWN:  if (_ccy <= _fcy + 0.5 || _y1 <= _fy1) continue; _along = max(0, _y0 - _fy1); _ov = (_x0 < _fx1 && _x1 > _fx0); _across = _ov ? abs(_ccx - _fcx) * 0.25 : max(_x0 - _fx1, _fx0 - _x1); break;
            default:          if (_ccy >= _fcy - 0.5 || _y0 >= _fy0) continue; _along = max(0, _fy0 - _y1); _ov = (_x0 < _fx1 && _x1 > _fx0); _across = _ov ? abs(_ccx - _fcx) * 0.25 : max(_x0 - _fx1, _fx0 - _x1); break;
        }
        var _score = _along + _across * 2 + (_ov ? 0 : 1000);
        if (_score < _bs) { _bs = _score; _best = _c; }
    }
    return _best;
}

/// @function ui_activate(widget)
/// @description Accept on a widget: disabled -> `error` feedback; else its kind behaviour (button click, input
///              editing, tab select, list row) and on_activate(w).
function ui_activate(_w) {
    if (_w == undefined) return;
    if (!_w.enabled) { ui__feedback("error"); return; }
    ui__feedback("accept");
    ui_widget_activate(_w);
}

// =====================================================================================
// Drag and drop (contract: docs/systems/ui.md; Step 31 builds inventories on it)
// =====================================================================================

/// @function ui_drag_begin(source, pad)
/// @description source.drag_source(source) -> payload {type, id, count, icon} or undefined (nothing to drag).
///              Mouse: called after the 4 px threshold; pad / keyboard: accept on the source picks up.
/// @returns {Bool} True if a drag started
function ui_drag_begin(_src, _pad) {
    var _U = global.__ui;
    var _p = _src.drag_source(_src);
    if (!is_struct(_p)) return false;
    var _D = _U.drag;
    _D.active = true;
    _D.pending = false;
    _D.payload = _p;
    _D.source = _src;
    _D.screen = _src.screen;
    _D.pad = _pad;
    _D.target = undefined;
    _D.target_ok = false;
    _D.x = _U.mx; _D.y = _U.my;
    _src.dragging = true;
    ui__feedback("accept");
    return true;
}

/// @function ui_drag_cancel()
/// @description Ends the drag without a drop: nothing moved, the source shows its item again (source.on_drag_end
///              (source, false) if defined). Called by Esc / B / right-click / a drop outside / popping its screen.
function ui_drag_cancel() {
    var _D = global.__ui.drag;
    if (!_D.active && !_D.pending) return;
    var _src = _D.source;
    ui__drag_reset();
    if (_src != undefined) {
        _src.dragging = false;
        if (is_callable(_src.on_drag_end)) _src.on_drag_end(_src, false);
    }
    ui__feedback("back");
}

function ui__drag_reset() {
    var _D = global.__ui.drag;
    if (_D.target != undefined) _D.target.drop_hint = 0;
    _D.active = false; _D.pending = false; _D.payload = undefined; _D.source = undefined; _D.screen = undefined;
    _D.target = undefined; _D.target_ok = false;
}

/// Hover target during a drag: valid (green) / invalid (red) hint on the widget.
function ui__drag_set_target(_w) {
    var _D = global.__ui.drag;
    if (_w != undefined && !is_callable(_w.drop_accepts)) _w = undefined;
    if (_w == _D.target) return;
    if (_D.target != undefined) _D.target.drop_hint = 0;
    _D.target = _w;
    _D.target_ok = (_w != undefined) && (_w != _D.source) && _w.drop_accepts(_w, _D.payload);
    if (_w != undefined) _w.drop_hint = (_w == _D.source) ? 0 : (_D.target_ok ? 1 : 2);
}

/// @function ui__drag_drop(target)
/// @description Drop: target accepts -> target.on_drop(target, payload, source) decides (true = done); otherwise the
///              drag is cancelled. The UI never moves anything itself.
function ui__drag_drop(_w) {
    var _D = global.__ui.drag;
    if (!_D.active) return false;
    if (_w != undefined && is_callable(_w.drop_accepts) && _w != _D.source && _w.drop_accepts(_w, _D.payload)) {
        var _src = _D.source;
        var _pay = _D.payload;
        var _ok = is_callable(_w.on_drop) ? _w.on_drop(_w, _pay, _src) : false;
        if (_ok) {
            ui__drag_reset();
            _src.dragging = false;
            if (is_callable(_src.on_drag_end)) _src.on_drag_end(_src, true);
            ui__feedback("accept");
            return true;
        }
    }
    if (_w != undefined && _w != _D.source) ui__feedback("error");
    ui_drag_cancel();
    return false;
}

/// @function ui_drag_active()
/// @returns {Bool}
function ui_drag_active() {
    return global.__ui.drag.active;
}

/// @function ui_drag_payload()
/// @returns {Struct|Undefined}
function ui_drag_payload() {
    return global.__ui.drag.payload;
}

// =====================================================================================
// Text input (one active field; blocks every action through a CONSOLE context while editing)
// =====================================================================================

/// @function ui_text_begin(widget)
function ui_text_begin(_w) {
    var _U = global.__ui;
    if (_U.text_active == _w) return;
    if (_U.text_active != undefined) ui__text_end(true);
    _U.text_active = _w;
    _U.text_old = _w.text;
    _w.editing = true;
    _w.caret_t = 0;
    keyboard_string = _w.text;
    ui__ctx_sync();
}

/// @function ui_text_input_active()
/// @returns {Bool} True while a text field is being edited (hotkeys, quicksave and the console key are blocked)
function ui_text_input_active() {
    return variable_global_exists("__ui") && global.__ui != undefined && global.__ui.text_active != undefined;
}

/// Ends editing. commit false = restore the old text.
function ui__text_end(_commit) {
    var _U = global.__ui;
    var _w = _U.text_active;
    if (_w == undefined) return;
    _U.text_active = undefined;
    _w.editing = false;
    if (!_commit) ui_widget_set_text(_w, _U.text_old);
    ui__ctx_sync();
    keyboard_string = "";
    if (_commit && is_callable(_w.on_change)) _w.on_change(_w, _w.text);
    ui__feedback(_commit ? "accept" : "back");
}

function ui__text_update() {
    var _U = global.__ui;
    var _w = _U.text_active;
    if (!_w.alive) { _U.text_active = undefined; ui__ctx_sync(); return; }
    _w.caret_t += _U.dt;
    var _ks = keyboard_string;
    var _clean = ui_text_filter(_ks, _w.font, _w.max_len);
    if (is_callable(_w.filter)) _clean = _w.filter(_w, _clean);
    if (_clean != _ks) keyboard_string = _clean;
    if (_clean != _w.text) { ui_widget_set_text(_w, _clean); _w.caret_t = 0; }
    if (keyboard_check_pressed(vk_enter) || keyboard_check_pressed(vk_tab)) { ui__text_end(true); return; }
    if (keyboard_check_pressed(vk_escape)) { ui__text_end(false); return; }
    if (mouse_check_button_pressed(mb_left)) {
        var _x = _U.mx, _y = _U.my;
        if (_x < _w.wx || _y < _w.wy || _x >= _w.wx + _w.ww || _y >= _w.wy + _w.wh) ui__text_end(true);
    }
}

// =====================================================================================
// Tooltips, toasts, cursor
// =====================================================================================

function ui__tooltip_update(_S) {
    var _U = global.__ui;
    var _T = _U.tooltip;
    var _w = undefined;
    if (_S != undefined && !_U.drag.active) _w = (_U.nav_mode == UiNavMode.POINTER) ? _U.hover : _S.focus;
    if (_w != undefined && (_w.tooltip == "" || _w.screen != _S)) _w = undefined;
    if (_w != _T.w) { _T.w = _w; _T.t = 0; _T.shown = false; return; }
    if (_w == undefined) return;
    _T.t += _U.dt;
    // a widget may change its own tooltip while hovered (cycling a choice): rebuild at once
    if (_T.shown ? (_T.text != _w.tooltip) : (_T.t >= ui_style_get("tooltip", "delay_s", 0.35))) {
        _T.shown = true;
        _T.text = _w.tooltip;
        _T.run = ui_text_run(_w.tooltip, font_size_from_name(ui_style_get("tooltip", "font", "small")), ui_style_get("tooltip", "max_w", 180));
    }
}

/// @function ui_toast(text, [colour_token], [life_s])
/// @description Short message at the bottom right; at most styles.toast.max, oldest dropped. Real time.
function ui_toast(_text, _token = "text", _life = -1) {
    var _U = global.__ui;
    var _max = ui_style_get("toast", "max", 4);
    while (array_length(_U.toasts) >= _max) array_delete(_U.toasts, 0, 1);
    var _sz = font_size_from_name(ui_style_get("toast", "font", "body"));
    array_push(_U.toasts, { run: ui_text_build(_text, _sz, 220), t: 0, life: (_life > 0) ? _life : ui_style_get("toast", "life_s", 3), col: ui_theme_colour(_token) });
}

/// @function ui_toast_clear()
/// @description Removes every toast (the selftest runner calls it).
function ui_toast_clear() {
    global.__ui.toasts = [];
}

/// @function ui_toast_set_bottom(px)
/// @description Part B: distance of the lowest toast from the GUI bottom (the HUD lifts toasts above the hotbar).
function ui_toast_set_bottom(_px) {
    global.__ui.toast_bottom = max(0, _px);
}

function ui__toasts_update() {
    var _U = global.__ui;
    var _q = _U.toasts;
    for (var _i = array_length(_q) - 1; _i >= 0; _i--) {
        _q[_i].t += _U.dt;
        if (_q[_i].t >= _q[_i].life) array_delete(_q, _i, 1);
    }
}

/// Custom cursor while a screen takes input with the mouse (OS cursor hidden), OS cursor otherwise.
function ui__cursor_update(_S) {
    var _U = global.__ui;
    var _want = (_S != undefined && !con_is_open() && input_device_active() == InputDevice.KBM && _U.kit.ok) ? cr_none : cr_default;
    if (_want != _U.cursor_os) { window_set_cursor(_want); _U.cursor_os = _want; }
    var _k = "arrow";
    if (_U.drag.active) _k = "hand";
    else if (_U.hover != undefined) _k = (_U.hover.kind == UiKind.INPUT) ? "text" : "hand";
    _U.cursor_kind = _k;
}

/// @function ui_cursor_visible()
/// @returns {Bool} True while the custom cursor replaces the OS cursor
function ui_cursor_visible() {
    return global.__ui.cursor_os == cr_none;
}

// =====================================================================================
// Draw (GUI pass)
// =====================================================================================

/// @function ui_draw()
/// @description Screens bottom to top, skipping screens under the topmost opaque one; modal dimmer; focus ring on
///              the input screen in nav mode. Restores the GPU scissor it changes.
function ui_draw() {
    var _U = global.__ui;
    var _t0 = get_timer();
    var _s = _U.stack;
    var _n = array_length(_s);
    if (_n == 0) { _U.draw_us = 0; return; }
    var _first = 0;
    for (var _i = _n - 1; _i >= 0; _i--) if (!_s[_i].transparent) { _first = _i; break; }
    var _IS = ui__input_screen();
    for (var _j = _first; _j < _n; _j++) {
        var _S = _s[_j];
        if (_S.dim) { render_rect(0, 0, render_gui_w(), render_gui_h(), ui_theme_colour("dim"), ui_style_get("modal", "dim_alpha", 0.55) * _S.alpha); _U.draws += 1; }
        ui_widget_draw_tree(_S.root, _S.alpha, _S.slide);
        if (_S == _IS && _S.focus_ring && _U.nav_mode == UiNavMode.NAV && _S.focus != undefined && _S.focus.shown && _U.text_active == undefined) {
            var _F = _S.focus;
            var _c = _F.clip;
            if (_F.wy + _F.wh > _c[1] && _F.wy < _c[3]) ui_nine_draw("focus_ring", "base", _F.wx - 2, _F.wy - 2 + _S.slide, _F.ww + 4, _F.wh + 4, _S.alpha);
        }
    }
    _U.draw_us = get_timer() - _t0;
}

/// @function ui_draw_top()
/// @description Tooltip, toasts, drag ghost (above every screen).
function ui_draw_top() {
    var _U = global.__ui;
    var _gw = render_gui_w(), _gh = render_gui_h();
    // toasts: bottom right, newest at the bottom
    var _q = _U.toasts;
    var _y = _gh - _U.toast_bottom;
    var _fade = ui_style_get("toast", "fade_s", 0.25);
    for (var _i = array_length(_q) - 1; _i >= 0; _i--) {
        var _t = _q[_i];
        var _a = clamp(min(_t.t, _t.life - _t.t) / max(0.01, _fade), 0, 1);
        var _w = _t.run.w + 12, _h = _t.run.h + 8;
        _y -= _h;
        ui_nine_draw("panel_glass", "base", _gw - 8 - _w, _y, _w, _h, _a * ui_style_get("toast", "alpha", 0.92));
        ui_text_draw_run(_t.run, _gw - 8 - _w + 6, _y + 4, _t.col, _a, 0, 0, UiFx.SHADOW, ui_theme_colour("shadow"));
        _y -= 4;
    }
    // tooltip
    var _T = _U.tooltip;
    if (_T.shown && _T.w != undefined && _T.run != undefined) {
        var _tw = _T.run.w + 10, _th = _T.run.h + 6;
        var _tx, _ty;
        if (_U.nav_mode == UiNavMode.POINTER) { _tx = _U.mx + 10; _ty = _U.my + 14; }
        else { _tx = _T.w.wx; _ty = _T.w.wy + _T.w.wh + 4; }
        _tx = clamp(_tx, 2, max(2, _gw - _tw - 2));
        if (_ty + _th > _gh - 2) _ty = (_U.nav_mode == UiNavMode.POINTER) ? _U.my - _th - 4 : _T.w.wy - _th - 4;
        ui_nine_draw("panel_glass", "base", _tx, _ty, _tw, _th, ui_style_get("tooltip", "alpha", 0.95));
        ui_text_draw_run(_T.run, _tx + 5, _ty + 3, ui_theme_colour("text"), 1);
    }
    // drag ghost
    var _D = _U.drag;
    if (_D.active && is_struct(_D.payload)) {
        var _gx, _gy;
        if (_D.pad) {
            var _F = ui_focus_get();
            if (_F != undefined) { _gx = _F.wx + _F.ww - 10; _gy = _F.wy - 10; } else { _gx = _U.mx; _gy = _U.my; }
        } else { _gx = _U.mx - 12; _gy = _U.my - 12; }
        var _ic = data_get(_D.payload, "icon", -1);
        if (_ic >= 0) asset_draw(_ic, _gx, _gy, false, c_white, 0.85, 1);
        var _cnt = data_get(_D.payload, "count", 1);
        if (_cnt > 1) ui_text_draw(_gx + 24, _gy + 16, string(_cnt), FontSize.SMALL, ui_theme_colour("text"), 1, 0, UiFx.OUTLINE);
        _U.draws += 1;
    }
}

/// @function ui_draw_cursor()
function ui_draw_cursor() {
    var _U = global.__ui;
    if (_U.cursor_os != cr_none) return;
    var _h = _U.kit.cursors[$ _U.cursor_kind];
    if (_h != undefined) asset_draw(_h, _U.mx, _U.my);
}

// =====================================================================================
// Feedback events, overlay
// =====================================================================================

/// Emits ui_feedback {kind: "focus"|"accept"|"back"|"error"} (Step 78 attaches sounds).
function ui__feedback(_kind) {
    var _p = evt_scratch();
    _p.kind = _kind;
    evt_emit("ui_feedback", _p);
}

/// F3 overlay section (4 Hz; may allocate).
function ui__overlay_lines(_lines, _cols) {
    var _U = global.__ui;
    var _ts = ui_text_stats();
    var _names = "";
    for (var _i = 0; _i < array_length(_U.stack); _i++) _names += (_i > 0 ? " > " : "") + _U.stack[_i].name;
    var _F = ui_focus_get();
    array_push(_lines, "ui: widgets " + string(_U.widgets_alive) + " (made " + string(_U.widgets_made) + "), draws " + string(_U.draws_last)
        + ", glyphs " + string(_ts.glyphs) + ", upd " + string_format(_U.update_us / 1000, 1, 3) + " ms, draw " + string_format(_U.draw_us / 1000, 1, 3) + " ms");
    array_push(_cols, c_white);
    array_push(_lines, "ui text: runs " + string(_ts.count) + "/" + string(UI_TEXT_CACHE) + ", hits " + string(_ts.hits) + ", misses " + string(_ts.misses)
        + ", built " + string(_ts.runs_made) + ", font " + font_backend() + (font_ready() ? "" : " (MISSING)"));
    array_push(_cols, font_ready() ? c_white : c_red);
    array_push(_lines, "ui focus: " + ((_F == undefined) ? "-" : (_F.name != "" ? _F.name : ui_kind_name(_F.kind))) + " | mode " + ((_U.nav_mode == UiNavMode.NAV) ? "nav" : "pointer")
        + " | stack [" + _names + "]" + (_U.drag.active ? " | drag" : "") + (_U.text_active != undefined ? " | typing" : ""));
    array_push(_cols, c_white);
}

/// @function ui_stats()
/// @returns {Struct} {widgets, made, draws, update_us, draw_us, stack}
function ui_stats() {
    var _U = global.__ui;
    return { widgets: _U.widgets_alive, made: _U.widgets_made, draws: _U.draws_last, update_us: _U.update_us, draw_us: _U.draw_us, stack: array_length(_U.stack) };
}
