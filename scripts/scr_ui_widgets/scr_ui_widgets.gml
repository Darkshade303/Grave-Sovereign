// scr_ui_widgets (IDE folder UI) — Step 17 widgets: one UiWidget constructor with kind dispatch, builder helpers,
// layout (anchors, HSTACK / VSTACK / GRID, fixed / fill / auto sizes), per-kind input behaviour, drawing, modal and
// context-menu prefabs. Core (screens, focus, drag-and-drop, theme, kit): scr_ui. Design: docs/systems/ui.md.
//
// Sizes: req_w / req_h > 0 fixed, -1 fill the parent's content box (stacks share the remaining space between
// fill children), 0 auto (measured from content). Rect fields after layout: wx, wy, ww, wh (GUI px) and clip
// [x0, y0, x1, y1]. Layout runs only when the screen is dirty (push, resize, GUI scale, text / content change, scroll
// of a SCROLL panel); text runs are cached, so a steady frame allocates nothing.

enum UiKind { PANEL, LABEL, BUTTON, ICON, SLOT, GRID, LIST, SCROLL, TABS, BAR, INPUT, SPACER, DIVIDER, COUNT }
enum UiLayout { NONE, HSTACK, VSTACK, GRID }

#macro UI_SB_W 7        // scrollbar column (6 px track + 1 px gap)

/// @function UiWidget(kind)
/// @description A widget. Shared by every kind; kind-specific fields default to neutral values. Build widgets with
///              the ui_* builder helpers below (they attach to a parent, which gives the widget its screen).
function UiWidget(_kind) constructor {
    kind = _kind;
    name = "";
    alive = true;
    shown = true;
    enabled = true;
    focusable = false;
    focused = false;
    pressed = false;
    dragging = false;
    selected = false;
    drop_hint = 0;              // 0 none, 1 valid drop target, 2 invalid
    editing = false;
    parent = undefined;
    children = [];
    screen = undefined;
    // layout
    layout = UiLayout.NONE;
    req_w = 0; req_h = 0;
    ax = 0; ay = 0; off_x = 0; off_y = 0;
    pad = [0, 0, 0, 0];         // left, top, right, bottom
    gap = 0;
    cols = 1;
    wrap_nav = false;
    mw = 0; mh = 0;
    mw_cell = 0; mh_cell = 0;
    wx = 0; wy = 0; ww = 0; wh = 0;
    clip = [0, 0, 0, 0];
    nav = [undefined, undefined, undefined, undefined];  // explicit focus overrides by UiDir
    // content
    style = "";                 // 9-slice name for PANEL backgrounds
    text = "";
    run = undefined;
    run_n = -1;                 // value the SLOT count run was built for
    font = FontSize.BODY;
    col = "text";               // colour token
    halign = 0;
    wrap = false;
    max_w = 0;
    icon = -1;
    isz = 12;
    count = 0;
    items = [];
    runs = [];
    tab_x = []; tab_w = [];
    sel = 0;
    scroll = 0;
    content_h = 0;
    row_h = 12;
    value = 0;
    disp = 0;
    fill = "hp";
    thin = false;
    max_len = 16;
    placeholder = "";
    ph_run = undefined;
    caret_t = 0;
    pad_pickup = true;
    tooltip = "";
    data = undefined;
    // callbacks (all optional)
    on_activate = undefined;    // (w)
    on_change = undefined;      // (w, value)
    on_context = undefined;     // (w, gui_x, gui_y)
    on_draw = undefined;        // (w, x, y) after the kind's own drawing
    on_draw_bg = undefined;     // (w, x, y) after the kind's own drawing, before the children (row backgrounds)
    drag_source = undefined;    // (w) -> payload {type, id, count, icon} or undefined
    drop_accepts = undefined;   // (w, payload) -> bool
    on_drop = undefined;        // (w, payload, source) -> bool (true = the drop happened)
    on_drag_end = undefined;    // (w, dropped)
    filter = undefined;         // (w, str) -> str  (INPUT)
    on_nav = undefined;         // (w, dir) -> bool: Step 17 part B, direction inside a widget (cyclers); true = handled
    global.__ui.widgets_alive += 1;
    global.__ui.widgets_made += 1;
}

/// @function ui_kind_name(kind)
/// @returns {String}
function ui_kind_name(_k) {
    switch (_k) {
        case UiKind.PANEL: return "panel"; case UiKind.LABEL: return "label"; case UiKind.BUTTON: return "button";
        case UiKind.ICON: return "icon"; case UiKind.SLOT: return "slot"; case UiKind.GRID: return "grid";
        case UiKind.LIST: return "list"; case UiKind.SCROLL: return "scroll"; case UiKind.TABS: return "tabs";
        case UiKind.BAR: return "bar"; case UiKind.INPUT: return "input"; case UiKind.SPACER: return "spacer";
        case UiKind.DIVIDER: return "divider";
    }
    return "?";
}

// =====================================================================================
// Builders
// =====================================================================================

/// @function ui_add(parent, widget)
/// @returns {Struct} The widget (attached; inherits the parent's screen; marks the screen dirty)
function ui_add(_parent, _w) {
    _w.parent = _parent;
    _w.screen = _parent.screen;
    array_push(_parent.children, _w);
    if (_w.screen != undefined) _w.screen.dirty = true;
    return _w;
}

/// @function ui_box(parent, layout, [style], [gap], [pad])
/// @description Container (PANEL kind). style = 9-slice name ("panel_stone", "panel_parchment", "panel_glass") or
///              "" for none; pad = inner padding on all sides (default: the 9-slice's pad, else 0).
/// @returns {Struct} The widget
function ui_box(_parent, _layout, _style = "", _gap = 0, _pad = -1) {
    var _w = new UiWidget(UiKind.PANEL);
    _w.layout = _layout;
    _w.style = _style;
    _w.gap = _gap;
    if (_pad >= 0) _w.pad = [_pad, _pad, _pad, _pad];
    else if (_style != "") {
        var _N = ui_nine(_style);
        if (_N != undefined) {
            var _p = _N.pad;
            _w.pad = is_array(_p) ? [_p[0], _p[1], _p[2], _p[3]] : [_p, _p, _p, _p];
        }
    }
    return ui_add(_parent, _w);
}

/// @function ui_grid(parent, cols, [gap], [wrap_nav])
/// @description Grid container: children in reading order, cols per row, equal cells. wrap_nav: left / right
///              continue on the previous / next row.
/// @returns {Struct} The widget
function ui_grid(_parent, _cols, _gap = 0, _wrap = true) {
    var _w = new UiWidget(UiKind.GRID);
    _w.layout = UiLayout.GRID;
    _w.cols = max(1, _cols);
    _w.gap = _gap;
    _w.wrap_nav = _wrap;
    return ui_add(_parent, _w);
}

/// @function ui_scroll(parent, [gap], [pad])
/// @description Vertical scroll panel: children stack vertically, wheel / scrollbar / focus scroll it. Size it
///              fixed or fill (auto height would never scroll).
/// @returns {Struct} The widget
function ui_scroll(_parent, _gap = 2, _pad = 2) {
    var _w = new UiWidget(UiKind.SCROLL);
    _w.layout = UiLayout.VSTACK;
    _w.gap = _gap;
    _w.pad = [_pad, _pad, _pad + UI_SB_W, _pad];
    return ui_add(_parent, _w);
}

/// @function ui_label(parent, text, [font], [colour_token], [wrap_w])
/// @description Text with tags ([c=token]..[/c]). wrap_w > 0 wraps at that width; -1 wraps at the width the
///              parent gives it.
/// @returns {Struct} The widget
function ui_label(_parent, _text, _font = FontSize.BODY, _col = "text", _wrap = 0) {
    var _w = new UiWidget(UiKind.LABEL);
    _w.text = _text;
    _w.font = _font;
    _w.col = _col;
    _w.wrap = (_wrap != 0);
    _w.max_w = max(0, _wrap);
    if (_wrap < 0) _w.req_w = -1;
    return ui_add(_parent, _w);
}

/// @function ui_button(parent, text, on_activate, [icon_name])
/// @returns {Struct} The widget
function ui_button(_parent, _text, _fn, _icon = "") {
    var _w = new UiWidget(UiKind.BUTTON);
    _w.text = _text;
    _w.focusable = true;
    _w.on_activate = _fn;
    if (_icon != "") _w.icon = ui_icon(_icon);
    return ui_add(_parent, _w);
}

/// @function ui_icon_w(parent, handle, [size], [colour_token])
/// @description Icon widget (12x12 kit icon or 24x24 item icon frame handle).
/// @returns {Struct} The widget
function ui_icon_w(_parent, _h, _size = 12, _col = "") {
    var _w = new UiWidget(UiKind.ICON);
    _w.icon = _h;
    _w.isz = _size;
    _w.col = _col;
    return ui_add(_parent, _w);
}

/// @function ui_slot(parent, [icon], [count])
/// @description 28x28 item slot (focusable). Drag-and-drop through drag_source / drop_accepts / on_drop.
/// @returns {Struct} The widget
function ui_slot(_parent, _icon = -1, _count = 0) {
    var _w = new UiWidget(UiKind.SLOT);
    _w.focusable = true;
    _w.icon = _icon;
    _w.count = _count;
    _w.req_w = global.__ui.kit.slot_size;
    _w.req_h = global.__ui.kit.slot_size;
    return ui_add(_parent, _w);
}

/// @function ui_list(parent, items, [on_activate])
/// @description Virtualised list of strings (only visible rows are built and drawn). sel = selected row.
/// @returns {Struct} The widget
function ui_list(_parent, _items, _fn = undefined) {
    var _w = new UiWidget(UiKind.LIST);
    _w.focusable = true;
    _w.on_activate = _fn;
    _w.font = font_size_from_name(ui_style_get("list", "font", "body"));
    _w.row_h = ui_style_get("list", "row_h", 12);
    _w.pad = [2, 2, 2 + UI_SB_W, 2];
    ui_list_set_items(_w, _items);
    return ui_add(_parent, _w);
}

/// @function ui_list_set_items(list, items)
function ui_list_set_items(_w, _items) {
    _w.items = _items;
    _w.runs = array_create(array_length(_items), undefined);
    _w.sel = clamp(_w.sel, 0, max(0, array_length(_items) - 1));
    _w.content_h = array_length(_items) * _w.row_h;
    _w.scroll = clamp(_w.scroll, 0, ui__max_scroll(_w));
}

/// @function ui_tabs(parent, labels, [on_change])
/// @description Tab strip; the first one created on a screen is driven by ui_tab_prev / ui_tab_next (Q / E, LB / RB).
/// @returns {Struct} The widget
function ui_tabs(_parent, _labels, _fn = undefined) {
    var _w = new UiWidget(UiKind.TABS);
    _w.focusable = true;
    _w.items = _labels;
    _w.on_change = _fn;
    _w.runs = array_create(array_length(_labels), undefined);
    _w.tab_x = array_create(array_length(_labels), 0);
    _w.tab_w = array_create(array_length(_labels), 0);
    ui_add(_parent, _w);
    if (_w.screen != undefined && _w.screen.tabs == undefined) _w.screen.tabs = _w;
    return _w;
}

/// @function ui_tabs_select(tabs, index, [wrap])
function ui_tabs_select(_w, _i, _wrap = false) {
    var _n = array_length(_w.items);
    if (_n == 0) return;
    _i = _wrap ? ((_i mod _n) + _n) mod _n : clamp(_i, 0, _n - 1);
    if (_i == _w.sel) return;
    _w.sel = _i;
    ui__feedback("focus");
    if (is_callable(_w.on_change)) _w.on_change(_w, _i);
}

/// @function ui_bar(parent, fill, value, [thin], [width])
/// @description Animated bar (value 0..1 eases at styles anim.bar_rate per second). fill = kit fill name.
/// @returns {Struct} The widget
function ui_bar(_parent, _fill, _value, _thin = false, _width = 80) {
    var _w = new UiWidget(UiKind.BAR);
    _w.fill = _fill;
    _w.value = clamp(_value, 0, 1);
    _w.disp = _w.value;
    _w.thin = _thin;
    _w.req_w = _width;
    _w.req_h = _thin ? 4 : 10;
    return ui_add(_parent, _w);
}

/// @function ui_bar_set(bar, value, [snap])
function ui_bar_set(_w, _v, _snap = false) {
    _w.value = clamp(_v, 0, 1);
    if (_snap) _w.disp = _w.value;
}

/// @function ui_input(parent, text, max_len, [placeholder], [width])
/// @description Single-line text field. Accept / click starts editing (all game actions blocked), Enter / Tab
///              commits (on_change(w, text)), Esc restores the old text.
/// @returns {Struct} The widget
function ui_input(_parent, _text, _max_len, _placeholder = "", _width = 120) {
    var _w = new UiWidget(UiKind.INPUT);
    _w.focusable = true;
    _w.max_len = _max_len;
    _w.placeholder = _placeholder;
    _w.req_w = _width;
    ui_add(_parent, _w);
    ui_widget_set_text(_w, _text);
    return _w;
}

/// @function ui_spacer(parent, w, h)
/// @returns {Struct} The widget
function ui_spacer(_parent, _ww, _hh) {
    var _w = new UiWidget(UiKind.SPACER);
    _w.req_w = _ww;
    _w.req_h = _hh;
    return ui_add(_parent, _w);
}

/// @function ui_divider(parent)
/// @returns {Struct} The widget
function ui_divider(_parent) {
    var _w = new UiWidget(UiKind.DIVIDER);
    _w.req_w = -1;
    _w.req_h = 2;
    return ui_add(_parent, _w);
}

/// @function ui_set_size(widget, req_w, req_h)
/// @returns {Struct} The widget
function ui_set_size(_w, _rw, _rh) {
    _w.req_w = _rw;
    _w.req_h = _rh;
    if (_w.screen != undefined) _w.screen.dirty = true;
    return _w;
}

/// @function ui_set_anchor(widget, ax, ay, [off_x], [off_y])
/// @description Anchor factors 0 / 0.5 / 1 (left / centre / right, top / middle / bottom) inside the parent's
///              content box (layout NONE), or cross-axis alignment in a stack. Offsets in GUI px.
/// @returns {Struct} The widget
function ui_set_anchor(_w, _ax, _ay, _ox = 0, _oy = 0) {
    _w.ax = _ax; _w.ay = _ay; _w.off_x = _ox; _w.off_y = _oy;
    if (_w.screen != undefined) _w.screen.dirty = true;
    return _w;
}

/// @function ui_nav_link(a, dir, b)
/// @description Explicit focus override: moving dir from a goes to b (overrides the spatial search).
function ui_nav_link(_a, _dir, _b) {
    _a.nav[_dir] = _b;
}

/// @function ui_widget_set_text(widget, text)
/// @description Label / button / input text. Labels and buttons relayout (size may change); inputs rebuild their run.
function ui_widget_set_text(_w, _text) {
    if (_w.text == _text && (_w.run != undefined || _w.kind != UiKind.INPUT)) return;
    _w.text = _text;
    if (_w.kind == UiKind.INPUT) {
        _w.run = ui_text_run(_text, _w.font);
        if (_w.placeholder != "" && _w.ph_run == undefined) _w.ph_run = ui_text_run(_w.placeholder, _w.font);
        return;
    }
    _w.run = undefined;
    if (_w.screen != undefined) _w.screen.dirty = true;
}

/// @function ui_widget_set_enabled(widget, enabled)
function ui_widget_set_enabled(_w, _on) {
    _w.enabled = _on;
}

/// @function ui_widget_set_shown(widget, shown)
/// @description Hidden widgets take no space, are not hit and not focusable.
function ui_widget_set_shown(_w, _on) {
    if (_w.shown == _on) return;
    _w.shown = _on;
    if (_w.screen != undefined) _w.screen.dirty = true;
}

// =====================================================================================
// Tree helpers
// =====================================================================================

/// Marks a subtree dead (screen popped / widget removed). Hover / press / drag refs are cleared by the core.
function ui__free_tree(_w) {
    if (!_w.alive) return;
    _w.alive = false;
    global.__ui.widgets_alive -= 1;
    var _ch = _w.children;
    for (var _i = 0; _i < array_length(_ch); _i++) ui__free_tree(_ch[_i]);
}

/// @function ui_remove(widget)
/// @description Detaches and frees a widget subtree.
function ui_remove(_w) {
    var _P = _w.parent;
    if (_P != undefined) {
        for (var _i = array_length(_P.children) - 1; _i >= 0; _i--) if (_P.children[_i] == _w) { array_delete(_P.children, _i, 1); break; }
    }
    var _S = _w.screen;
    ui__free_tree(_w);
    if (_S != undefined) {
        _S.dirty = true;
        if (_S.focus == _w || (_S.focus != undefined && !_S.focus.alive)) { _S.focus = undefined; }
    }
}

/// Drops cached label / button runs (font or art reload).
function ui__tree_text_dirty(_w) {
    if (_w.kind == UiKind.LABEL || _w.kind == UiKind.BUTTON) _w.run = undefined;
    if (_w.kind == UiKind.INPUT) { _w.run = ui_text_run(_w.text, _w.font); _w.ph_run = undefined; if (_w.placeholder != "") _w.ph_run = ui_text_run(_w.placeholder, _w.font); }
    if (_w.kind == UiKind.LIST || _w.kind == UiKind.TABS) for (var _k = 0; _k < array_length(_w.runs); _k++) _w.runs[_k] = undefined;
    var _ch = _w.children;
    for (var _i = 0; _i < array_length(_ch); _i++) ui__tree_text_dirty(_ch[_i]);
}

/// Per-frame tick: bar easing, list rows coming into view. No allocation once rows are built.
function ui__tick_tree(_w, _dt) {
    if (!_w.shown) return;
    switch (_w.kind) {
        case UiKind.BAR:
            if (_w.disp != _w.value) {
                var _step = global.__ui.theme.bar_rate * _dt;
                _w.disp = (_w.disp < _w.value) ? min(_w.value, _w.disp + _step) : max(_w.value, _w.disp - _step);
            }
            break;
        case UiKind.LIST:
            ui__list_build_visible(_w);
            break;
    }
    var _ch = _w.children;
    for (var _i = 0; _i < array_length(_ch); _i++) ui__tick_tree(_ch[_i], _dt);
}

function ui__list_build_visible(_w) {
    var _n = array_length(_w.items);
    if (_n == 0) return;
    var _view = _w.wh - _w.pad[1] - _w.pad[3];
    var _a = clamp(floor(_w.scroll / _w.row_h), 0, _n - 1);
    var _b = clamp(ceil((_w.scroll + _view) / _w.row_h), 0, _n - 1);
    for (var _i = _a; _i <= _b; _i++) if (_w.runs[_i] == undefined) _w.runs[_i] = ui_text_build(string(_w.items[_i]), _w.font, 0);
}

// =====================================================================================
// Layout
// =====================================================================================

/// Lays out a screen: root = whole GUI, then the tree; rebuilds the focusable list (tree order = Tab order).
function ui__layout_screen(_S, _gw = -1, _gh = -1) {
    var _R = _S.root;
    if (_gw <= 0) { _gw = render_gui_w(); _gh = render_gui_h(); }
    if (is_callable(_S.on_layout)) _S.on_layout(_S, _gw, _gh);
    _R.clip[0] = 0; _R.clip[1] = 0; _R.clip[2] = _gw; _R.clip[3] = _gh;
    ui__measure(_R, _gw, _gh);
    ui__arrange(_R, 0, 0, _gw, _gh, _R.clip);
    array_resize(_S.focusables, 0);
    ui__collect_focus(_R, _S.focusables);
    _S.dirty = false;
    if (_S.focus != undefined && (!_S.focus.alive || !ui__visible_in_tree(_S.focus))) { _S.focus.focused = false; _S.focus = undefined; }
    if (_S.focus == undefined && _S.alive) ui__focus_default(_S);
}

function ui__visible_in_tree(_w) {
    while (_w != undefined) { if (!_w.shown || !_w.alive) return false; _w = _w.parent; }
    return true;
}

function ui__collect_focus(_w, _out) {
    if (!_w.shown) return;
    if (_w.focusable) array_push(_out, _w);
    var _ch = _w.children;
    for (var _i = 0; _i < array_length(_ch); _i++) ui__collect_focus(_ch[_i], _out);
}

/// Natural size (mw, mh) bottom-up. aw / ah = space the parent can give (used by fill sizes and wrapping labels).
function ui__measure(_w, _aw, _ah) {
    if (!_w.shown) { _w.mw = 0; _w.mh = 0; return; }
    var _pl = _w.pad[0], _pt = _w.pad[1], _pr = _w.pad[2], _pb = _w.pad[3];
    var _ow = (_w.req_w > 0) ? _w.req_w : _aw;          // width available to content
    var _iw = max(0, _ow - _pl - _pr);
    var _ih = max(0, ((_w.req_h > 0) ? _w.req_h : _ah) - _pt - _pb);
    var _nw = 0, _nh = 0;
    switch (_w.kind) {
        case UiKind.LABEL:
            var _ww = _w.wrap ? ((_w.max_w > 0) ? _w.max_w : _iw) : 0;
            if (_w.run == undefined || _w.run.max_w != _ww || _w.run.str != _w.text) _w.run = ui_text_run(_w.text, _w.font, _ww);
            _nw = _w.run.w; _nh = _w.run.h;
            break;
        case UiKind.BUTTON:
            if (_w.run == undefined) _w.run = ui_text_run(_w.text, _w.font);
            var _bp = ui__nine_pad("button");
            _nw = _w.run.w + _bp[0] + _bp[2] + ((_w.icon >= 0) ? 14 : 0);
            _nh = max(16, max(font_line_h(_w.font), _w.run.h) + _bp[1] + _bp[3]);   // multi-line text (save slots) grows the button
            _nw = max(_nw, ui_style_get("button", "min_w", 40));
            break;
        case UiKind.ICON: _nw = _w.isz; _nh = _w.isz; break;
        case UiKind.SLOT: _nw = global.__ui.kit.slot_size; _nh = _nw; break;
        case UiKind.BAR: _nw = 80; _nh = _w.thin ? 4 : 10; break;
        case UiKind.INPUT: _nw = 120; _nh = font_line_h(_w.font) + 6; break;
        case UiKind.LIST: _nw = 120; _nh = 100; break;
        case UiKind.TABS:
            var _tx = 0;
            for (var _t = 0; _t < array_length(_w.items); _t++) {
                if (_w.runs[_t] == undefined) _w.runs[_t] = ui_text_run(string(_w.items[_t]), _w.font);
                _w.tab_w[_t] = _w.runs[_t].w + 10;
                _w.tab_x[_t] = _tx;
                _tx += _w.tab_w[_t] + 1;
            }
            _nw = max(0, _tx - 1); _nh = 14;
            break;
        case UiKind.DIVIDER: _nw = 8; _nh = 2; break;
        case UiKind.SPACER: break;
        default:    // containers
            var _ch = _w.children;
            var _n = array_length(_ch);
            var _cnt = 0;
            var _cw = 0, _chh = 0;
            for (var _i = 0; _i < _n; _i++) {
                var _c = _ch[_i];
                ui__measure(_c, _iw, (_w.kind == UiKind.SCROLL) ? 100000 : _ih);
                if (!_c.shown) continue;
                _cnt += 1;
                switch (_w.layout) {
                    case UiLayout.HSTACK: _nw += _c.mw; _nh = max(_nh, _c.mh); break;
                    case UiLayout.VSTACK: _nh += _c.mh; _nw = max(_nw, _c.mw); break;
                    case UiLayout.GRID: _cw = max(_cw, _c.mw); _chh = max(_chh, _c.mh); break;
                    default: _nw = max(_nw, _c.mw + abs(_c.off_x)); _nh = max(_nh, _c.mh + abs(_c.off_y)); break;
                }
            }
            if (_cnt > 1) {
                if (_w.layout == UiLayout.HSTACK) _nw += _w.gap * (_cnt - 1);
                if (_w.layout == UiLayout.VSTACK) _nh += _w.gap * (_cnt - 1);
            }
            if (_w.layout == UiLayout.GRID && _cnt > 0) {
                var _cols = min(_w.cols, _cnt);
                var _rows = ceil(_cnt / _w.cols);
                _nw = _cols * _cw + (_cols - 1) * _w.gap;
                _nh = _rows * _chh + (_rows - 1) * _w.gap;
                _w.mw_cell = _cw;
                _w.mh_cell = _chh;
            }
            if (_w.kind == UiKind.SCROLL) _w.content_h = _nh;
            break;
    }
    // fill (-1) keeps the natural size here: parents use it for their own auto size; stacks hand fill children
    // the remaining space in ui__arrange
    _w.mw = (_w.req_w > 0) ? _w.req_w : _nw + _pl + _pr;
    _w.mh = (_w.req_h > 0) ? _w.req_h : _nh + _pt + _pb;
}

function ui__nine_pad(_name) {
    var _N = ui_nine(_name);
    if (_N == undefined || !is_array(_N.pad)) return [4, 2, 4, 2];
    return _N.pad;
}

/// Final rects top-down. pclip = parent's clip rect (array, read only).
function ui__arrange(_w, _x, _y, _ww, _hh, _pclip) {
    _w.wx = floor(_x); _w.wy = floor(_y); _w.ww = max(0, floor(_ww)); _w.wh = max(0, floor(_hh));
    var _c = _w.clip;
    _c[0] = _pclip[0]; _c[1] = _pclip[1]; _c[2] = _pclip[2]; _c[3] = _pclip[3];
    if (_w.kind == UiKind.SCROLL || _w.kind == UiKind.LIST) {     // own content clips to the inner box
        _c[0] = max(_c[0], _w.wx); _c[1] = max(_c[1], _w.wy);
        _c[2] = min(_c[2], _w.wx + _w.ww); _c[3] = min(_c[3], _w.wy + _w.wh);
    }
    if (_w.kind == UiKind.LIST) { _w.scroll = clamp(_w.scroll, 0, ui__max_scroll(_w)); ui__list_build_visible(_w); return; }
    var _ch = _w.children;
    var _n = array_length(_ch);
    if (_n == 0) return;
    var _ix = _w.wx + _w.pad[0], _iy = _w.wy + _w.pad[1];
    var _iw = max(0, _w.ww - _w.pad[0] - _w.pad[2]);
    var _ih = max(0, _w.wh - _w.pad[1] - _w.pad[3]);
    if (_w.kind == UiKind.SCROLL) {
        _w.scroll = clamp(_w.scroll, 0, ui__max_scroll(_w));
        _iy -= _w.scroll;
        _ih = _w.content_h;
    }
    var _i, _k, _cw, _chh;
    switch (_w.layout) {
        case UiLayout.VSTACK:
        case UiLayout.HSTACK:
            var _vert = (_w.layout == UiLayout.VSTACK);
            var _fixed = 0, _fills = 0, _cnt = 0;
            for (_i = 0; _i < _n; _i++) {
                _k = _ch[_i];
                if (!_k.shown) continue;
                _cnt += 1;
                var _rq = _vert ? _k.req_h : _k.req_w;
                if (_rq < 0) _fills += 1; else _fixed += _vert ? _k.mh : _k.mw;
            }
            var _free = max(0, (_vert ? _ih : _iw) - _fixed - _w.gap * max(0, _cnt - 1));
            var _each = (_fills > 0) ? floor(_free / _fills) : 0;
            var _pos = _vert ? _iy : _ix;
            for (_i = 0; _i < _n; _i++) {
                _k = _ch[_i];
                if (!_k.shown) { ui__arrange_hidden(_k); continue; }
                if (_vert) {
                    _chh = (_k.req_h < 0) ? _each : _k.mh;
                    _cw = (_k.req_w < 0) ? _iw : min(_k.mw, _iw);
                    ui__arrange(_k, _ix + (_iw - _cw) * _k.ax + _k.off_x, _pos + _k.off_y, _cw, _chh, _c);
                    _pos += _chh + _w.gap;
                } else {
                    _cw = (_k.req_w < 0) ? _each : _k.mw;
                    _chh = (_k.req_h < 0) ? _ih : _k.mh;
                    ui__arrange(_k, _pos + _k.off_x, _iy + (_ih - _chh) * _k.ay + _k.off_y, _cw, _chh, _c);
                    _pos += _cw + _w.gap;
                }
            }
            break;
        case UiLayout.GRID:
            var _gcw = _w.mw_cell, _gch = _w.mh_cell;
            var _slot = 0;
            for (_i = 0; _i < _n; _i++) {
                _k = _ch[_i];
                if (!_k.shown) { ui__arrange_hidden(_k); continue; }
                var _col = _slot mod _w.cols, _row = _slot div _w.cols;
                ui__arrange(_k, _ix + _col * (_gcw + _w.gap), _iy + _row * (_gch + _w.gap), _gcw, _gch, _c);
                _slot += 1;
            }
            break;
        default:
            for (_i = 0; _i < _n; _i++) {
                _k = _ch[_i];
                if (!_k.shown) { ui__arrange_hidden(_k); continue; }
                _cw = (_k.req_w < 0) ? _iw : _k.mw;
                _chh = (_k.req_h < 0) ? _ih : _k.mh;
                ui__arrange(_k, _ix + (_iw - _cw) * _k.ax + _k.off_x, _iy + (_ih - _chh) * _k.ay + _k.off_y, _cw, _chh, _c);
            }
            break;
    }
}

function ui__arrange_hidden(_w) {
    _w.ww = 0; _w.wh = 0;
}

/// Max scroll of a LIST / SCROLL (px).
function ui__max_scroll(_w) {
    var _view = _w.wh - _w.pad[1] - _w.pad[3];
    return max(0, _w.content_h - _view);
}

// =====================================================================================
// Behaviour (called by the core)
// =====================================================================================

/// @function ui_widget_on_press(widget, gui_x, gui_y)
/// @description Mouse press on a widget (before release / activation): tabs and list rows select under the pointer.
function ui_widget_on_press(_w, _mx, _my) {
    switch (_w.kind) {
        case UiKind.TABS:
            for (var _t = 0; _t < array_length(_w.items); _t++) {
                var _x0 = _w.wx + _w.tab_x[_t];
                if (_mx >= _x0 && _mx < _x0 + _w.tab_w[_t]) { ui_tabs_select(_w, _t); break; }
            }
            break;
        case UiKind.LIST:
            var _row = floor((_my - _w.wy - _w.pad[1] + _w.scroll) / _w.row_h);
            if (_row >= 0 && _row < array_length(_w.items) && _row != _w.sel) {
                _w.sel = _row;
                if (is_callable(_w.on_change)) _w.on_change(_w, _row);
            }
            break;
    }
}

/// @function ui_widget_activate(widget)
/// @description Accept (keyboard / pad / click release) after the enabled check (call ui_activate instead).
function ui_widget_activate(_w) {
    if (_w.kind == UiKind.INPUT) { ui_text_begin(_w); return; }
    if (_w.kind == UiKind.TABS) return;                       // selection already happened (press / nav)
    if (is_callable(_w.on_activate)) _w.on_activate(_w);
}

/// @function ui_widget_nav(widget, dir)
/// @description Direction inside a widget: lists move their row, tabs switch, other kinds ask on_nav(w, dir).
/// @returns {Bool} False at the edge (the focus leaves the widget)
function ui_widget_nav(_w, _dir) {
    switch (_w.kind) {
        case UiKind.LIST:
            if (_dir != UiDir.UP && _dir != UiDir.DOWN) return false;
            var _n = array_length(_w.items);
            var _ns = _w.sel + ((_dir == UiDir.DOWN) ? 1 : -1);
            if (_ns < 0 || _ns >= _n) return false;
            _w.sel = _ns;
            ui__list_reveal(_w);
            ui__feedback("focus");
            if (is_callable(_w.on_change)) _w.on_change(_w, _ns);
            return true;
        case UiKind.TABS:
            if (_dir != UiDir.LEFT && _dir != UiDir.RIGHT) return false;
            var _ts = _w.sel + ((_dir == UiDir.RIGHT) ? 1 : -1);
            if (_ts < 0 || _ts >= array_length(_w.items)) return false;
            ui_tabs_select(_w, _ts);
            return true;
    }
    if (is_callable(_w.on_nav)) return _w.on_nav(_w, _dir);      // part B: value cyclers (settings, character creation)
    return false;
}

function ui__list_reveal(_w) {
    var _view = _w.wh - _w.pad[1] - _w.pad[3];
    var _top = _w.sel * _w.row_h;
    if (_top < _w.scroll) _w.scroll = _top;
    else if (_top + _w.row_h > _w.scroll + _view) _w.scroll = _top + _w.row_h - _view;
    _w.scroll = clamp(_w.scroll, 0, ui__max_scroll(_w));
}

/// @function ui_widget_scroll(widget, steps)
/// @description Mouse wheel on a LIST (3 rows per step) or SCROLL (24 px per step).
function ui_widget_scroll(_w, _steps) {
    var _old = _w.scroll;
    if (_w.kind == UiKind.LIST) _w.scroll = clamp(_w.scroll + _steps * _w.row_h * 3, 0, ui__max_scroll(_w));
    else {
        _w.scroll = clamp(_w.scroll + _steps * 24, 0, ui__max_scroll(_w));
        if (_w.scroll != _old && _w.screen != undefined) _w.screen.dirty = true;
    }
}

/// @function ui_widget_scroll_into_view(widget)
/// @description Scrolls every SCROLL ancestor so the widget is fully visible (focus moves); lists reveal their row.
function ui_widget_scroll_into_view(_w) {
    if (_w.kind == UiKind.LIST) ui__list_reveal(_w);
    var _P = _w.parent;
    while (_P != undefined) {
        if (_P.kind == UiKind.SCROLL) {
            var _vy0 = _P.wy + _P.pad[1], _vy1 = _P.wy + _P.wh - _P.pad[3];
            var _d = 0;
            if (_w.wy < _vy0) _d = _w.wy - _vy0;
            else if (_w.wy + _w.wh > _vy1) _d = min(_w.wy - _vy0, _w.wy + _w.wh - _vy1);
            if (_d != 0) {
                _P.scroll = clamp(_P.scroll + _d, 0, ui__max_scroll(_P));
                if (_P.screen != undefined) ui__layout_screen_keep_focus(_P.screen);
            }
        }
        _P = _P.parent;
    }
}

/// Relayout without touching the focus (used while the focus itself is moving).
function ui__layout_screen_keep_focus(_S) {
    var _R = _S.root;
    var _gw = render_gui_w(), _gh = render_gui_h();
    ui__measure(_R, _gw, _gh);
    ui__arrange(_R, 0, 0, _gw, _gh, _R.clip);
}

/// Scrollbar geometry into global.__ui.sb: [track_x, track_y, track_h, thumb_y, thumb_h, max_scroll]; false = none.
function ui__sb_geom(_w) {
    var _max = ui__max_scroll(_w);
    if (_max <= 0) return false;
    var _sb = global.__ui.sb;
    var _th = _w.wh - 4;
    var _view = _w.wh - _w.pad[1] - _w.pad[3];
    var _hh = clamp(floor(_th * _view / max(1, _w.content_h)), 8, _th);
    _sb[0] = _w.wx + _w.ww - 8;
    _sb[1] = _w.wy + 2;
    _sb[2] = _th;
    _sb[4] = _hh;
    _sb[3] = _sb[1] + floor((_th - _hh) * (_w.scroll / _max));
    _sb[5] = _max;
    return true;
}

/// Left press on a scrollbar of the scrollable under the pointer: starts a thumb drag (or pages). True = consumed.
function ui__scrollbar_hit(_hit, _mx, _my) {
    var _w = ui__scrollable_of(_hit);
    if (_w == undefined || !ui__sb_geom(_w)) return false;
    var _sb = global.__ui.sb;
    if (_mx < _sb[0] || _mx >= _sb[0] + 6 || _my < _sb[1] || _my >= _sb[1] + _sb[2]) return false;
    var _U = global.__ui;
    if (_my >= _sb[3] && _my < _sb[3] + _sb[4]) {
        _U.scroll_drag = _w;
        _U.scroll_grab = _my - _sb[3];
    } else {
        var _view = _w.wh - _w.pad[1] - _w.pad[3];
        _w.scroll = clamp(_w.scroll + ((_my < _sb[3]) ? -_view : _view), 0, _sb[5]);
        if (_w.kind == UiKind.SCROLL && _w.screen != undefined) _w.screen.dirty = true;
    }
    return true;
}

/// Thumb follows the pointer.
function ui__scrollbar_drag(_w, _my) {
    if (!_w.alive || !ui__sb_geom(_w)) { global.__ui.scroll_drag = undefined; return; }
    var _sb = global.__ui.sb;
    var _range = max(1, _sb[2] - _sb[4]);
    var _k = clamp((_my - global.__ui.scroll_grab - _sb[1]) / _range, 0, 1);
    var _ns = round(_k * _sb[5]);
    if (_ns != _w.scroll) {
        _w.scroll = _ns;
        if (_w.kind == UiKind.SCROLL && _w.screen != undefined) _w.screen.dirty = true;
    }
}

// =====================================================================================
// Draw
// =====================================================================================

/// @function ui_widget_draw_tree(widget, alpha, oy)
/// @description Draws a subtree (oy = screen slide offset). SCROLL / LIST clip with the GPU scissor, restored to
///              the parent clip afterwards and to the full window at the end of the subtree.
function ui_widget_draw_tree(_w, _alpha, _oy) {
    ui__draw_w(_w, _alpha, _oy);
    ui__scissor_reset();
}

function ui__draw_w(_w, _alpha, _oy) {
    if (!_w.shown || _w.ww <= 0 || _w.wh <= 0) return;
    var _c = _w.clip;
    if (_w.wx >= _c[2] || _w.wy >= _c[3] || _w.wx + _w.ww <= _c[0] || _w.wy + _w.wh <= _c[1]) {
        if (_w.kind != UiKind.SCROLL && _w.kind != UiKind.LIST) return;       // fully clipped
    }
    var _clips = (_w.kind == UiKind.SCROLL || _w.kind == UiKind.LIST);
    ui__draw_kind(_w, _alpha, _oy);
    if (is_callable(_w.on_draw_bg)) _w.on_draw_bg(_w, _w.wx, _w.wy + _oy);
    if (_clips) ui__scissor_set(_c, _oy);
    if (_w.kind == UiKind.LIST) ui__draw_list_rows(_w, _alpha, _oy);
    var _ch = _w.children;
    for (var _i = 0; _i < array_length(_ch); _i++) ui__draw_w(_ch[_i], _alpha, _oy);
    if (_clips) {
        var _P = _w.parent;
        if (_P != undefined) ui__scissor_set(_P.clip, _oy); else ui__scissor_reset();
        ui__draw_scrollbar(_w, _alpha, _oy);
    }
    if (is_callable(_w.on_draw)) _w.on_draw(_w, _w.wx, _w.wy + _oy);
}

function ui__scissor_set(_c, _oy) {
    var _s = render_gui_scale();
    var _x0 = max(0, floor(_c[0] * _s)), _y0 = max(0, floor((_c[1] + _oy) * _s));
    var _x1 = floor(_c[2] * _s), _y1 = floor((_c[3] + _oy) * _s);
    gpu_set_scissor(_x0, _y0, max(0, _x1 - _x0), max(0, _y1 - _y0));
}

function ui__scissor_reset() {
    gpu_set_scissor(0, 0, window_get_width(), window_get_height());
}

function ui__draw_kind(_w, _a, _oy) {
    var _U = global.__ui;
    var _x = _w.wx, _y = _w.wy + _oy, _ww = _w.ww, _hh = _w.wh;
    var _hov = (_U.hover == _w);
    var _navf = _w.focused && _U.nav_mode == UiNavMode.NAV;
    switch (_w.kind) {
        case UiKind.PANEL:
        case UiKind.GRID:
            if (_w.style != "") ui_nine_draw(_w.style, "base", _x, _y, _ww, _hh, _a);
            break;
        case UiKind.LABEL:
            if (_w.run != undefined) {
                ui_text_draw_run(_w.run, _x + _w.pad[0], _y + _w.pad[1], ui_theme_colour(_w.col), _a, _w.halign, _ww - _w.pad[0] - _w.pad[2], UiFx.SHADOW, ui_theme_colour("shadow"));
                _U.draws += 1;
            }
            break;
        case UiKind.BUTTON:
            var _st = "normal";
            if (!_w.enabled) _st = "disabled";
            else if (_w.pressed && _hov) _st = "pressed";
            else if (_navf) _st = "focused";
            else if (_hov) _st = "hover";
            ui_nine_draw("button", _st, _x, _y, _ww, _hh, _a);
            var _dy = (_st == "pressed") ? 1 : 0;
            var _tx = _x;
            var _tw = _ww;
            if (_w.icon >= 0) {
                asset_draw(_w.icon, _x + 4, _y + floor((_hh - 12) / 2) + _dy, false, _w.enabled ? c_white : c_gray, _a, 1);
                _tx += 14; _tw -= 14;
            }
            if (_w.run != undefined) {
                ui_text_draw_run(_w.run, _tx, _y + floor((_hh - _w.run.h) / 2) + _dy, ui_theme_colour(_w.enabled ? "text" : "muted"), _a, 0.5, _tw, UiFx.SHADOW, ui_theme_colour("shadow"));
            }
            _U.draws += 2;
            break;
        case UiKind.ICON:
            if (_w.icon >= 0) asset_draw(_w.icon, _x, _y, false, (_w.col != "") ? ui_theme_colour(_w.col) : c_white, _a, 1);
            _U.draws += 1;
            break;
        case UiKind.SLOT:
            var _ss = "empty";
            if (_w.drop_hint == 1) _ss = "drop_ok";
            else if (_w.drop_hint == 2) _ss = "drop_bad";
            else if (!_w.enabled) _ss = "locked";
            else if (_w.selected) _ss = "selected";
            else if (_hov || _navf) _ss = "hover";
            var _sh = ui_slot_frame(_ss);
            if (_sh >= 0) asset_draw(_sh, _x, _y, false, c_white, _a, 1);
            if (_w.icon >= 0) {
                var _off = _U.kit.icon_off;
                asset_draw(_w.icon, _x + _off, _y + _off, false, c_white, _w.dragging ? _a * 0.35 : _a, 1);
                if (_w.count > 1 && !_w.dragging) {
                    if (_w.run == undefined || _w.run_n != _w.count) { _w.run = ui_text_run(string(_w.count), FontSize.SMALL); _w.run_n = _w.count; }
                    ui_text_draw_run(_w.run, _x + _ww - 2 - _w.run.w, _y + _hh - 2 - font_line_h(FontSize.SMALL) + 1, ui_theme_colour("text"), _a, 0, 0, UiFx.OUTLINE, ui_theme_colour("shadow"));
                }
            }
            _U.draws += 2;
            break;
        case UiKind.BAR:
            ui_bar_draw(_x, _y, _ww, _w.disp, _w.fill, _w.thin, _a);
            if (_w.value < _w.disp - 0.002) {     // damage chip: the part that is draining shows white
                var _in = _w.thin ? 1 : 2;
                var _iw = _ww - _in * 2;
                var _x0 = _x + _in + floor(_iw * _w.value), _x1 = _x + _in + floor(_iw * _w.disp);
                if (_x1 > _x0) render_rect(_x0, _y + _in, _x1 - _x0, _hh - _in * 2, c_white, _a * 0.6);
            }
            break;
        case UiKind.INPUT:
            ui_nine_draw("input", (_w.editing || _navf) ? "focused" : "normal", _x, _y, _ww, _hh, _a);
            var _ty = _y + floor((_hh - font_line_h(_w.font)) / 2);
            if (_w.text == "" && _w.ph_run != undefined && !_w.editing) ui_text_draw_run(_w.ph_run, _x + 4, _ty, ui_theme_colour("muted"), _a);
            else if (_w.run != undefined) ui_text_draw_run(_w.run, _x + 4, _ty, ui_theme_colour("text"), _a);
            if (_w.editing && (floor(_w.caret_t * 2) mod 2) == 0) {
                var _cx = _x + 4 + ((_w.run != undefined) ? _w.run.w : 0) + 1;
                render_rect(_cx, _ty, 1, font_line_h(_w.font) - 1, ui_theme_colour("accent"), _a);
            }
            _U.draws += 3;
            break;
        case UiKind.TABS:
            var _hi = -1;
            if (_hov) for (var _h = 0; _h < array_length(_w.items); _h++) if (_U.mx >= _x + _w.tab_x[_h] && _U.mx < _x + _w.tab_x[_h] + _w.tab_w[_h]) _hi = _h;
            for (var _t = 0; _t < array_length(_w.items); _t++) {
                var _ts = (_t == _w.sel) ? "active" : ((_t == _hi) ? "hover" : "normal");
                ui_nine_draw("tab", _ts, _x + _w.tab_x[_t], _y, _w.tab_w[_t], _hh, _a);
                var _r = _w.runs[_t];
                if (_r != undefined) ui_text_draw_run(_r, _x + _w.tab_x[_t], _y + 3, ui_theme_colour((_t == _w.sel) ? "title" : "muted"), _a, 0.5, _w.tab_w[_t]);
            }
            break;
        case UiKind.LIST:
            ui_nine_draw("panel_glass", "base", _x, _y, _ww, _hh, _a);
            break;
        case UiKind.SCROLL:
            if (_w.style != "") ui_nine_draw(_w.style, "base", _x, _y, _ww, _hh, _a);
            break;
        case UiKind.DIVIDER:
            var _p = _U.part;
            if (_U.kit.divider >= 0 && asset_frame_part(_U.kit.divider, _p) == 0) {
                draw_sprite_part_ext(_p[0], 0, _p[1], _p[2], _p[3], _p[4], _x, _y, _ww / max(1, _p[3]), 1, c_white, _a);
            } else render_rect(_x, _y, _ww, 1, ui_theme_colour("muted"), _a);
            _U.draws += 1;
            break;
    }
}

/// Visible rows of a list (scissor already set by the caller). No allocation: rows built in update / layout.
function ui__draw_list_rows(_w, _a, _oy) {
    var _U = global.__ui;
    var _n = array_length(_w.items);
    if (_n == 0) return;
    var _rh = _w.row_h;
    var _x = _w.wx + _w.pad[0], _y0 = _w.wy + _w.pad[1] + _oy;
    var _rw = _w.ww - _w.pad[0] - _w.pad[2];
    var _view = _w.wh - _w.pad[1] - _w.pad[3];
    var _first = clamp(floor(_w.scroll / _rh), 0, _n - 1);
    var _last = clamp(ceil((_w.scroll + _view) / _rh), 0, _n - 1);
    var _hrow = -1;
    if (_U.hover == _w && _U.mx >= _x && _U.mx < _x + _rw) _hrow = floor((_U.my - _w.wy - _w.pad[1] + _w.scroll) / _rh);
    var _lh = font_line_h(_w.font);
    for (var _i = _first; _i <= _last; _i++) {
        var _ry = _y0 + _i * _rh - _w.scroll;
        if (_i == _w.sel) render_rect(_x, _ry, _rw, _rh, ui_theme_colour("row_select"), _a * ((_w.focused) ? 1 : 0.6));
        else if (_i == _hrow) render_rect(_x, _ry, _rw, _rh, ui_theme_colour("row_hover"), _a);
        var _r = _w.runs[_i];
        if (_r != undefined) ui_text_draw_run(_r, _x + 3, _ry + floor((_rh - _lh) / 2) + 1, ui_theme_colour((_i == _w.sel) ? "title" : "text"), _a);
    }
    _U.draws += (_last - _first + 1) * 2;
}

function ui__draw_scrollbar(_w, _a, _oy) {
    if (!ui__sb_geom(_w)) return;
    var _sb = global.__ui.sb;
    ui_nine_draw("scroll_track", "base", _sb[0], _sb[1] + _oy, 6, _sb[2], _a);
    var _hot = (global.__ui.scroll_drag == _w);
    ui_nine_draw("scroll_thumb", _hot ? "hover" : "normal", _sb[0], _sb[3] + _oy, 6, _sb[4], _a);
}

// =====================================================================================
// Prefabs: modal dialog, context menu
// =====================================================================================

/// @function ui_modal_open(title, body, buttons, [callback])
/// @description Modal dialog (dims and blocks everything below). buttons = array of labels; callback(index) gets the
///              pressed button's index, or -1 on back / Esc / B. Returns the screen.
/// @returns {Struct}
function ui_modal_open(_title, _body, _buttons, _cb = undefined) {
    var _S = new UiScreen("modal", { modal: true, transparent: true, dim: true, closable: false });
    _S.data = { title: _title, body: _body, buttons: _buttons, cb: _cb };
    _S.on_push = function(_s) {
        // light text on the dark stone panel, TITLE font (the parchment/BODY dialog was unreadable at small scales)
        var _P = ui_box(_s.root, UiLayout.VSTACK, "panel_stone", 8, 12);
        ui_set_anchor(_P, 0.5, 0.5);
        ui_label(_P, _s.data.title, FontSize.TITLE, "title", 280);
        ui_label(_P, _s.data.body, FontSize.TITLE, "text", 280);
        var _row = ui_box(_P, UiLayout.HSTACK, "", 8);
        _row.ax = 1;
        var _bs = _s.data.buttons;
        for (var _i = 0; _i < array_length(_bs); _i++) {
            var _b = ui_button(_row, _bs[_i], function(_w) {
                var _sc = _w.screen;
                ui_pop(_sc);
                if (is_callable(_sc.data.cb)) _sc.data.cb(_w.data);
            });
            _b.data = _i;
            _b.req_w = 70;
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

/// @function ui_context_open(x, y, items, [callback])
/// @description Context menu at a GUI position (clamped on screen). items = array of labels; callback(index), -1 when
///              dismissed (click outside, Esc / B). Returns the screen.
/// @returns {Struct}
function ui_context_open(_x, _y, _items, _cb = undefined) {
    var _S = new UiScreen("context", { modal: true, transparent: true, dim: false, closable: false });
    _S.close_outside = true;
    var _wmax = 40;
    for (var _i = 0; _i < array_length(_items); _i++) _wmax = max(_wmax, ui_text_measure_w(_items[_i], FontSize.BODY) + 16);
    var _pw = _wmax + 8, _ph = array_length(_items) * 18 + 8;
    _S.data = { items: _items, cb: _cb, x: clamp(_x, 2, max(2, render_gui_w() - _pw - 2)), y: clamp(_y, 2, max(2, render_gui_h() - _ph - 2)) };
    _S.on_push = function(_s) {
        var _P = ui_box(_s.root, UiLayout.VSTACK, "panel_glass", 2, 4);
        ui_set_anchor(_P, 0, 0, _s.data.x, _s.data.y);
        var _it = _s.data.items;
        for (var _i = 0; _i < array_length(_it); _i++) {
            var _b = ui_button(_P, _it[_i], function(_w) {
                var _sc = _w.screen;
                ui_pop(_sc);
                if (is_callable(_sc.data.cb)) _sc.data.cb(_w.data);
            });
            _b.data = _i;
            _b.req_w = -1;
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
