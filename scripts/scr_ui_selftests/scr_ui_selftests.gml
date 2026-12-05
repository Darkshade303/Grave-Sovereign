// scr_ui_selftests (IDE folder UI) — Step 17 part A selftests: text wrap / measure / tags, anchors at four GUI sizes,
// focus navigation (5x4 grid with row wrap, strong connectivity of a mixed layout, disabled skipped), drag-and-drop
// (accept, reject, cancel, screen pop), list virtualisation, zero-allocation proxies (cache hits, number caches,
// widget counts). Screens built here are laid out at explicit sizes and never pushed unless the test needs the stack
// (then with input_ctx false), and every widget is freed. Docs: docs/systems/ui.md.

/// @function selftest_register_ui()
function selftest_register_ui() {
    selftest_register("ui.theme_hex", selftest_ui_theme_hex);
    selftest_register("ui.text_measure", selftest_ui_text_measure);
    selftest_register("ui.text_wrap", selftest_ui_text_wrap);
    selftest_register("ui.anchors", selftest_ui_anchors);
    selftest_register("ui.stacks", selftest_ui_stacks);
    selftest_register("ui.focus_grid", selftest_ui_focus_grid);
    selftest_register("ui.focus_connectivity", selftest_ui_focus_connectivity);
    selftest_register("ui.dnd", selftest_ui_dnd);
    selftest_register("ui.list_virtual", selftest_ui_list_virtual);
    selftest_register("ui.zero_alloc_proxy", selftest_ui_zero_alloc_proxy);
    selftest_register("ui.ctx_sync", selftest_ui_ctx_sync);
}

/// A test screen (no input context, never on the stack unless pushed by the test).
function selftest__ui_screen(_name) {
    return new UiScreen(_name, { input_ctx: false, transparent: true });
}

function selftest_ui_theme_hex() {
    assert_eq(ui__hex("#ff0000"), make_colour_rgb(255, 0, 0), "red");
    assert_eq(ui__hex("#538cb3"), make_colour_rgb(0x53, 0x8c, 0xb3), "mana");
    assert_eq(ui__hex("#zz0000"), c_black, "bad hex -> black");
    assert_eq(ui_theme_colour("mana"), make_colour_rgb(0x53, 0x8c, 0xb3), "theme token");
    return true;
}

function selftest_ui_text_measure() {
    assert_true(font_ready(), "font loaded (art set `font`)");
    var _sz = FontSize.BODY;
    var _sp = font_spacing(_sz);
    // width = sum of advances (+ spacing between glyphs); tags take no space; "[[" is one "[" glyph
    var _ab = ui_text_build("ab", _sz, 0);
    var _ga = font_glyph(_sz, ord("a")), _gb = font_glyph(_sz, ord("b"));
    assert_true(_ga >= 0 && _gb >= 0, "glyphs a, b");
    assert_eq(_ab.n, 2, "2 glyphs");
    assert_true(_ab.w >= font_glyph_w(_sz, _ga) + font_glyph_w(_sz, _gb), "width covers both glyphs");
    var _tag = ui_text_build("[c=bad]a[/c]b", _sz, 0);
    assert_eq(_tag.n, 2, "tags are not glyphs");
    assert_eq(_tag.w, _ab.w, "tags take no width");
    assert_eq(_tag.gcol[0], ui_theme_colour("bad"), "tag colour on a");
    assert_eq(_tag.gcol[1], UI_TEXT_DEFAULT, "default colour after [/c]");
    var _hex = ui_text_build("[c=#538cb3]x[/c]", _sz, 0);
    assert_eq(_hex.gcol[0], make_colour_rgb(0x53, 0x8c, 0xb3), "#rrggbb tag");
    var _br = ui_text_build("[[x", _sz, 0);
    assert_eq(_br.n, 2, "[[ = one glyph");
    var _e = ui_text_build("", _sz, 0);
    assert_eq(_e.n, 0, "empty: no glyphs");
    assert_eq(_e.lines, 1, "empty: one line");
    assert_eq(_e.w, 0, "empty: width 0");
    assert_eq(_e.h, font_line_h(_sz), "empty: one line high");
    var _sp1 = ui_text_build("a b", _sz, 0);
    assert_true(_sp1.w >= _ab.w + font_space(_sz) - _sp, "space advances");
    assert_eq(ui_text_measure_w("ab", _sz), _ab.w, "measure_w = run width");
    return true;
}

function selftest_ui_text_wrap() {
    var _sz = FontSize.BODY;
    var _lh = font_line_h(_sz);
    // explicit newline
    var _nl = ui_text_build("ab\ncd", _sz, 0);
    assert_eq(_nl.lines, 2, "\\n breaks");
    assert_eq(_nl.h, _lh * 2, "two lines high");
    // word wrap: "hello world" at the width of its widest word -> 2 lines, the second word moves whole
    // ("world" is wider than "hello" in this font: narrower widths would also break inside "world")
    var _hw = max(ui_text_build("hello", _sz, 0).w, ui_text_build("world", _sz, 0).w);
    var _w2 = ui_text_build("hello world", _sz, _hw + 1);
    assert_eq(_w2.lines, 2, "wraps to 2 lines");
    assert_true(_w2.line_w[0] <= _hw + 1 && _w2.line_w[1] <= _hw + 1, "lines fit the width");
    assert_eq(_w2.w, max(_w2.line_w[0], _w2.line_w[1]), "run width = widest line");
    // wide enough -> 1 line
    var _w1 = ui_text_build("hello world", _sz, 1000);
    assert_eq(_w1.lines, 1, "fits on one line");
    // a word longer than the width breaks between characters, every line fits
    var _lw = ui_text_build("abcdefghijklmnopqrstuvwxyz", _sz, 30);
    assert_true(_lw.lines >= 3, "long word broken");
    for (var _i = 0; _i < _lw.lines; _i++) assert_true(_lw.line_w[_i] <= 30, "broken line " + string(_i) + " fits");
    assert_eq(_lw.n, 26, "no glyph lost");
    // tags do not count toward the wrap width
    var _t = ui_text_build("[c=bad]hello[/c] world", _sz, _hw + 1);
    assert_eq(_t.lines, 2, "tagged text wraps like plain text");
    return true;
}

function selftest_ui_anchors() {
    var _sizes = [[640, 360], [960, 540], [1280, 720], [1440, 810]];
    var _alive0 = global.__ui.widgets_alive;
    var _S = selftest__ui_screen("t_anchor");
    var _f = [0, 0.5, 1];
    var _boxes = [];
    for (var _j = 0; _j < 3; _j++) for (var _i = 0; _i < 3; _i++) {
        var _b = ui_spacer(_S.root, 20, 10);
        ui_set_anchor(_b, _f[_i], _f[_j], 0, 0);
        array_push(_boxes, _b);
    }
    var _off = ui_spacer(_S.root, 16, 16);
    ui_set_anchor(_off, 1, 1, -8, -8);
    var _fill = ui_spacer(_S.root, -1, 12);
    for (var _k = 0; _k < array_length(_sizes); _k++) {
        var _gw = _sizes[_k][0], _gh = _sizes[_k][1];
        ui__layout_screen(_S, _gw, _gh);
        for (var _n = 0; _n < 9; _n++) {
            var _b2 = _boxes[_n];
            assert_eq(_b2.wx, floor((_gw - 20) * _b2.ax), "x of anchor " + string(_n) + " at " + string(_gw));
            assert_eq(_b2.wy, floor((_gh - 10) * _b2.ay), "y of anchor " + string(_n) + " at " + string(_gh));
            assert_true(_b2.wx >= 0 && _b2.wx + _b2.ww <= _gw && _b2.wy + _b2.wh <= _gh, "inside the screen");
        }
        assert_eq(_off.wx, _gw - 16 - 8, "offset anchor x");
        assert_eq(_off.wy, _gh - 16 - 8, "offset anchor y");
        assert_eq(_fill.ww, _gw, "fill width");
    }
    ui__free_tree(_S.root);
    assert_eq(global.__ui.widgets_alive, _alive0, "widgets freed");
    return true;
}

function selftest_ui_stacks() {
    var _S = selftest__ui_screen("t_stack");
    var _v = ui_box(_S.root, UiLayout.VSTACK, "", 4, 2);
    ui_set_size(_v, 100, 200);
    var _a = ui_spacer(_v, 50, 20);
    var _f1 = ui_spacer(_v, -1, -1);
    var _c = ui_spacer(_v, 30, 10);
    _c.ax = 1;
    var _f2 = ui_spacer(_v, -1, -1);
    ui__layout_screen(_S, 960, 540);
    // inner 96 x 196; fixed 20 + 10, gaps 3 x 4 -> free 154 shared by two fills = 77 each
    assert_eq(_a.wy, 2, "first at the top pad");
    assert_eq(_f1.wh, 77, "fill share 1");
    assert_eq(_f2.wh, 77, "fill share 2");
    assert_eq(_f1.ww, 96, "fill width = inner width");
    assert_eq(_c.wx, 2 + 96 - 30, "right aligned (ax 1)");
    assert_eq(_c.wy, 2 + 20 + 4 + 77 + 4, "stacked below the fill");
    var _h = ui_box(_S.root, UiLayout.HSTACK, "", 2, 0);
    ui_set_anchor(_h, 0.5, 1, 0, 0);
    ui_spacer(_h, 10, 5);
    ui_spacer(_h, 20, 9);
    ui__layout_screen(_S, 960, 540);
    assert_eq(_h.ww, 32, "hstack natural width");
    assert_eq(_h.wh, 9, "hstack natural height");
    assert_eq(_h.wx, floor((960 - 32) / 2), "hstack centred");
    assert_eq(_h.wy, 540 - 9, "hstack bottom");
    ui__free_tree(_S.root);
    return true;
}

/// 5x4 slot grid: reading-order wrap left / right, stops at the edges up / down.
function selftest_ui_focus_grid() {
    var _S = selftest__ui_screen("t_grid");
    var _g = ui_grid(_S.root, 5, 2, true);
    ui_set_anchor(_g, 0.5, 0.5);
    var _c = [];
    for (var _i = 0; _i < 20; _i++) array_push(_c, ui_slot(_g));
    ui__layout_screen(_S, 960, 540);
    assert_eq(array_length(_S.focusables), 20, "20 focusables");
    assert_eq(ui_focus_target(_S, _c[0], UiDir.RIGHT), _c[1], "0 right -> 1");
    assert_eq(ui_focus_target(_S, _c[4], UiDir.RIGHT), _c[5], "row end wraps to the next row");
    assert_eq(ui_focus_target(_S, _c[5], UiDir.LEFT), _c[4], "row start wraps to the previous row");
    assert_eq(ui_focus_target(_S, _c[0], UiDir.DOWN), _c[5], "0 down -> 5");
    assert_eq(ui_focus_target(_S, _c[7], UiDir.UP), _c[2], "7 up -> 2");
    assert_eq(ui_focus_target(_S, _c[0], UiDir.UP), undefined, "top edge stops");
    assert_eq(ui_focus_target(_S, _c[17], UiDir.DOWN), undefined, "bottom edge stops");
    assert_eq(ui_focus_target(_S, _c[19], UiDir.RIGHT), undefined, "last cell stops");
    assert_eq(ui_focus_target(_S, _c[0], UiDir.LEFT), undefined, "first cell stops");
    ui_widget_set_enabled(_c[1], false);
    assert_eq(ui_focus_target(_S, _c[0], UiDir.RIGHT), _c[2], "disabled cell skipped");
    ui_nav_link(_c[0], UiDir.UP, _c[19]);
    assert_eq(ui_focus_target(_S, _c[0], UiDir.UP), _c[19], "explicit override wins");
    ui__free_tree(_S.root);
    return true;
}

/// Mixed layout: from every focusable, every other enabled focusable is reachable (no dead ends / islands).
function selftest_ui_focus_connectivity() {
    var _S = selftest__ui_screen("t_conn");
    var _col = ui_box(_S.root, UiLayout.VSTACK, "", 6, 4);
    ui_set_anchor(_col, 0.5, 0.5);
    var _r1 = ui_box(_col, UiLayout.HSTACK, "", 4);
    ui_button(_r1, "One", undefined);
    ui_button(_r1, "Two", undefined);
    var _dis = ui_button(_r1, "Off", undefined);
    ui_widget_set_enabled(_dis, false);
    ui_button(_r1, "Three", undefined);
    var _r2 = ui_box(_col, UiLayout.HSTACK, "", 8);
    var _g = ui_grid(_r2, 3, 2, true);
    for (var _i = 0; _i < 6; _i++) ui_slot(_g);
    var _side = ui_box(_r2, UiLayout.VSTACK, "", 4);
    ui_set_size(ui_list(_side, ["a", "b", "c"]), 80, 40);
    ui_input(_side, "", 8, "", 80);
    ui_tabs(_col, ["x", "y", "z"]);
    ui_button(_col, "Bottom", undefined);
    ui__layout_screen(_S, 960, 540);
    var _F = _S.focusables;
    var _n = array_length(_F);
    var _en = 0;
    for (var _k = 0; _k < _n; _k++) if (_F[_k].enabled) _en += 1;
    assert_true(_en >= 13, "focusables collected (" + string(_en) + ")");
    var _seen = array_create(_n, false);
    var _queue = array_create(_n, 0);
    for (var _s = 0; _s < _n; _s++) {
        if (!_F[_s].enabled) continue;
        for (var _z = 0; _z < _n; _z++) _seen[_z] = false;
        var _qh = 0, _qt = 0;
        _queue[_qt] = _s; _qt += 1;
        _seen[_s] = true;
        var _cnt = 1;
        while (_qh < _qt) {
            var _cur = _F[_queue[_qh]]; _qh += 1;
            for (var _d = 0; _d < 4; _d++) {
                var _t = ui_focus_target(_S, _cur, _d);
                if (_t == undefined) continue;
                assert_true(_t.enabled, "never lands on a disabled widget");
                var _ti = -1;
                for (var _q = 0; _q < _n; _q++) if (_F[_q] == _t) { _ti = _q; break; }
                assert_true(_ti >= 0, "target is a focusable");
                if (!_seen[_ti]) { _seen[_ti] = true; _queue[_qt] = _ti; _qt += 1; _cnt += 1; }
            }
        }
        assert_eq(_cnt, _en, "all reachable from focusable " + string(_s) + " (" + ui_kind_name(_F[_s].kind) + ")");
    }
    ui__free_tree(_S.root);
    return true;
}

function selftest_ui_dnd() {
    var _S = selftest__ui_screen("t_dnd");
    var _row = ui_box(_S.root, UiLayout.HSTACK, "", 2);
    var _src = ui_slot(_row);
    var _ok = ui_slot(_row);
    var _bad = ui_slot(_row);
    var _log = { drops: 0, ends_ok: 0, ends_cancel: 0, type: "a" };
    _src.data = _log;
    _ok.data = _log;
    _bad.data = _log;
    _src.drag_source = function(_w) { return { type: _w.data.type, id: "x", count: 1, icon: -1 }; };
    _src.on_drag_end = function(_w, _dropped) { if (_dropped) _w.data.ends_ok += 1; else _w.data.ends_cancel += 1; };
    _ok.drop_accepts = function(_w, _p) { return _p.type == "a"; };
    _ok.on_drop = function(_w, _p, _s) { _w.data.drops += 1; return true; };
    _bad.drop_accepts = function(_w, _p) { return false; };
    _bad.on_drop = function(_w, _p, _s) { _w.data.drops += 100; return true; };
    ui__layout_screen(_S, 960, 540);
    // accept
    assert_true(ui_drag_begin(_src, false), "drag starts");
    assert_true(ui_drag_active() && _src.dragging, "active, source marked");
    ui__drag_set_target(_ok);
    assert_eq(_ok.drop_hint, 1, "valid hint");
    assert_true(ui__drag_drop(_ok), "drop accepted");
    assert_true(!ui_drag_active() && !_src.dragging, "drag over");
    assert_eq(_log.drops, 1, "on_drop called once");
    assert_eq(_log.ends_ok, 1, "on_drag_end(true)");
    assert_eq(_ok.drop_hint, 0, "hint cleared");
    // reject (target refuses): nothing dropped, drag cancelled
    ui_drag_begin(_src, false);
    ui__drag_set_target(_bad);
    assert_eq(_bad.drop_hint, 2, "invalid hint");
    assert_true(!ui__drag_drop(_bad), "drop refused");
    assert_eq(_log.drops, 1, "on_drop not called");
    assert_eq(_log.ends_cancel, 1, "cancelled");
    assert_true(!ui_drag_active(), "inactive after refusal");
    // wrong payload type on a picky target
    _log.type = "b";
    ui_drag_begin(_src, true);
    assert_true(!ui__drag_drop(_ok), "type b refused");
    assert_eq(_log.ends_cancel, 2, "cancelled again");
    // cancel (Esc / B)
    ui_drag_begin(_src, false);
    ui_drag_cancel();
    assert_true(!ui_drag_active() && !_src.dragging, "cancel ends the drag");
    assert_eq(_log.ends_cancel, 3, "cancel reported");
    // nothing to drag
    _src.drag_source = function(_w) { return undefined; };
    assert_true(!ui_drag_begin(_src, false), "empty source does not start");
    ui__free_tree(_S.root);
    // popping the source's screen cancels the drag
    var _P = selftest__ui_screen("t_dnd_pop");
    var _s2 = ui_slot(_P.root);
    _s2.data = _log;
    _s2.drag_source = function(_w) { return { type: "a", id: "x", count: 1, icon: -1 }; };
    _s2.on_drag_end = function(_w, _dropped) { _w.data.ends_cancel += 1; };
    var _depth0 = ui_stack_depth();
    ui_push(_P);
    ui_flush();
    assert_eq(ui_stack_depth(), _depth0 + 1, "pushed");
    assert_true(ui_drag_begin(_s2, false), "drag on the pushed screen");
    ui_pop(_P);
    ui_flush();
    assert_true(!ui_drag_active(), "pop cancelled the drag");
    assert_eq(_log.ends_cancel, 4, "source told");
    assert_eq(ui_stack_depth(), _depth0, "popped");
    assert_true(!_s2.alive, "widgets freed by the pop");
    return true;
}

function selftest_ui_list_virtual() {
    var _S = selftest__ui_screen("t_list");
    var _rows = array_create(200, "");
    for (var _i = 0; _i < 200; _i++) _rows[_i] = "row " + string(_i);
    var _L = ui_list(_S.root, _rows);
    ui_set_size(_L, 120, 100);
    ui__layout_screen(_S, 960, 540);
    var _built = 0;
    for (var _k = 0; _k < 200; _k++) if (_L.runs[_k] != undefined) _built += 1;
    assert_true(_built > 0 && _built <= 12, "only visible rows built (" + string(_built) + ")");
    for (var _m = 0; _m < 60; _m++) ui_widget_nav(_L, UiDir.DOWN);
    assert_eq(_L.sel, 60, "selection moved");
    var _view = _L.wh - _L.pad[1] - _L.pad[3];
    assert_true(_L.sel * _L.row_h >= _L.scroll && (_L.sel + 1) * _L.row_h <= _L.scroll + _view, "selection revealed");
    ui__tick_tree(_S.root, 1 / 60);
    var _b2 = 0;
    for (var _k2 = 0; _k2 < 200; _k2++) if (_L.runs[_k2] != undefined) _b2 += 1;
    assert_true(_b2 <= 24, "still a few rows built (" + string(_b2) + ")");
    assert_true(!ui_widget_nav(_L, UiDir.LEFT), "left leaves the list");
    _L.sel = 199;
    assert_true(!ui_widget_nav(_L, UiDir.DOWN), "last row: focus leaves the list");
    ui_widget_scroll(_L, 1000);
    assert_eq(_L.scroll, ui__max_scroll(_L), "wheel clamps");
    ui__free_tree(_S.root);
    return true;
}

/// Allocation proxies: a steady frame builds no runs (cache hits only), number caches rebuild only on change, and
/// create / free cycles return the widget count to where it was.
function selftest_ui_zero_alloc_proxy() {
    var _alive0 = global.__ui.widgets_alive;
    var _S = selftest__ui_screen("t_alloc");
    var _v = ui_box(_S.root, UiLayout.VSTACK, "", 2);
    ui_label(_v, "Steady [c=good]label[/c]", FontSize.BODY);
    ui_label(_v, "Wrapped label text that is long enough to wrap twice", FontSize.SMALL, "text", 60);
    ui_button(_v, "Button", undefined);
    var _bar = ui_bar(_v, "hp", 0.5);
    var _L = ui_list(_v, ["a", "b", "c", "d"]);
    ui_set_size(_L, 80, 40);
    ui__layout_screen(_S, 960, 540);              // warm-up
    var _st0 = ui_text_stats();
    for (var _f = 0; _f < 10; _f++) {
        ui__tick_tree(_S.root, 1 / 60);
        _S.dirty = true;
        ui__layout_screen(_S, 960, 540);            // even a relayout of unchanged text is cache-only
    }
    var _st1 = ui_text_stats();
    assert_eq(_st1.runs_made, _st0.runs_made, "no runs built in steady frames");
    assert_eq(_st1.misses, _st0.misses, "no cache misses in steady frames");
    var _nc = ui_text_num_create(FontSize.SMALL, "%");
    ui_text_num_set(_nc, 42);
    ui_text_num_set(_nc, 42.7);
    ui_text_num_set(_nc, 42);
    assert_eq(_nc.builds, 1, "number cache: same value, one build");
    ui_text_num_set(_nc, 43);
    assert_eq(_nc.builds, 2, "number cache: rebuild on change");
    ui_text_num_set2(_nc, 5, 9);
    ui_text_num_set2(_nc, 5, 9);
    assert_eq(_nc.builds, 3, "pair cache: one build");
    ui_bar_set(_bar, 0.25);
    for (var _t = 0; _t < 60; _t++) ui__tick_tree(_S.root, 1 / 60);
    assert_near(_bar.disp, 0.25, 0.0001, "bar eased to its value");
    ui__free_tree(_S.root);
    assert_eq(global.__ui.widgets_alive, _alive0, "widget count back to the start");
    return true;
}

/// Input contexts: a screen popped while another owner's context is on top (the console in the 2026-12-05 crash)
/// keeps its context until that owner pops, then the UI pops its own; nothing ever pops a context it does not own.
function selftest_ui_ctx_sync() {
    var _top0 = input_ctx_top_owner();
    var _n0 = array_length(global.__ui.ctx_owners);
    var _S = new UiScreen("t_ctx", { transparent: true });          // input_ctx true
    ui_push(_S);
    ui_flush();
    if (con_is_open()) {                                            // `selftest` typed in the console: pushes wait
        assert_eq(array_length(global.__ui.ctx_owners), _n0, "no push while the console is open");
        ui_pop(_S);
        ui_flush();
        assert_eq(input_ctx_top_owner(), _top0, "stack unchanged");
        return true;
    }
    assert_eq(input_ctx_top_owner(), _S.ctx_owner, "screen context pushed");
    assert_true(input_ctx_push(InputCtx.CUTSCENE, "t_foreign"), "foreign context on top");
    ui_pop(_S);
    ui_flush();
    assert_eq(input_ctx_top_owner(), "t_foreign", "the UI did not pop someone else's context");
    assert_eq(array_length(global.__ui.ctx_owners), _n0 + 1, "UI context waits");
    assert_true(input_ctx_pop("t_foreign"), "foreign owner pops its own");
    ui__ctx_sync();
    assert_eq(array_length(global.__ui.ctx_owners), _n0, "UI context popped once uncovered");
    assert_eq(input_ctx_top_owner(), _top0, "context stack back to the start");
    return true;
}
