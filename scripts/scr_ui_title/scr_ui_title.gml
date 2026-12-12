// scr_ui_title (IDE folder UI) — the main menu's title screen (prefix ui_title_). The owner's painted key art
// (datafiles/art/title/, cut by tools/art/gen_title.py) is drawn cover-fit; the 4 painted menu buttons (normal /
// hover / disabled frames + label masks) are drawn over it at the painting's own scale, with cosmetic ambient
// effects: pulsing glows (moon, staff flame, lanterns, logo gems, wisps), rising spirit motes, twinkling stars,
// drifting fog and a fade from black. scr_ui_menus owns the flows (what each button does); this module only lays
// out and draws. No manifest -> the menu keeps its plain Step 17 layout; manifest but missing pictures -> plain
// backdrop + stock buttons. Sprites are loaded on the first draw and freed when the main menu closes.
// Budget: <= 0.4 ms per frame (about 150 sprite draws, no allocation). Docs: docs/systems/ui.md "Title screen".

#macro UI_TITLE_MANIFEST "art/title/title_manifest.json"
#macro UI_TITLE_DOT      64          // fx_dot frame size (px)

/// @function ui_title_init()
/// @description Boot, after ui_menu_init. State + console commands (`title`, `title reload`).
function ui_title_init() {
    global.__uititle = {
        man_tried: false, man_ok: false, err: "",
        iw: 1, ih: 1, focus: { x0: 0, y0: 0, x1: 1, y1: 1 },
        bg_rel: "", ui_rel: "",
        spr_tried: false, spr_bg: -1, spr_ui: -1, bg_bytes: 0, ui_bytes: 0, loads: 0,
        fr: {},                      // frame name -> [x, y, w, h, ax, ay] (atlas px; anchor = button centre)
        buttons: [],                 // [{id, cx, cy, w, h, label}] from the manifest (image px)
        // colours + tuning (from the manifest's fx block)
        col_label: c_white, col_label_off: c_gray, col_hover_label: c_white, col_hover_glow: c_white,
        col_label_glow: c_white, hover_glow_a: 0.85, hover_hz: 0.6, fade_s: 0.9,
        // pulsing glows (struct of arrays)
        g_n: 0, g_x: [], g_y: [], g_r: [], g_col: [], g_a0: [], g_a1: [], g_hz: [], g_fl: [], g_ph: [],
        // fog layers
        f_n: 0, f_y: [], f_h: [], f_sp: [], f_a: [], f_col: [], f_xs: [],
        // rising motes
        w_n: 0, w_area: [0, 0, 1, 1], w_cols: [c_white], w_speed: [8, 16], w_life: [4, 8], w_size: [5, 12], w_sway: [6, 16], w_alpha: 0.5,
        w_x0: [], w_y: [], w_vy: [], w_age: [], w_lf: [], w_sz: [], w_c: [], w_sw: [], w_hz: [], w_ph: [],
        // twinkling stars
        s_n: 0, s_area: [0, 0, 1, 1], s_col: c_white, s_life: [1, 2], s_size: [3, 7], s_alpha: 0.8,
        s_x: [], s_y: [], s_age: [], s_lf: [], s_vl: [], s_sz: [],
        t: 0, frame_us: 0
    };
    con_register("title", "title: title screen art state (manifest, sprites, scale)", ui_title__cmd_info);
    con_register("title reload", "title reload: re-read the title art and rebuild the main menu", ui_title__cmd_reload);
}

/// @function ui_title_shutdown()
function ui_title_shutdown() {
    if (!variable_global_exists("__uititle") || global.__uititle == undefined) return;
    ui_title_release();
    global.__uititle = undefined;
}

// =====================================================================================
// Manifest + sprites
// =====================================================================================

/// @function ui_title_available()
/// @description True when the title manifest loaded and validated (read once; `title reload` re-reads it).
/// @returns {Bool}
function ui_title_available() {
    if (!variable_global_exists("__uititle") || global.__uititle == undefined) return false;
    var _T = global.__uititle;
    if (!_T.man_tried) ui_title__load_manifest();
    return _T.man_ok;
}

/// @function ui_title_manifest_check(doc)
/// @description Structural check of a title manifest (pure; selftested).
/// @returns {String} "" when usable, else the first problem
function ui_title_manifest_check(_doc) {
    if (!is_struct(_doc)) return "root is not an object";
    if (data_get(_doc, "schema", "") != "title_art") return "schema is not title_art";
    var _im = data_get(_doc, "image", undefined);
    if (!is_struct(_im) || !is_numeric(data_get(_im, "w", undefined)) || !is_numeric(data_get(_im, "h", undefined))
        || _im.w < 16 || _im.h < 16) return "image.w / image.h missing or too small";
    if (!is_string(data_get(_doc, "bg", undefined)) || !is_string(data_get(_doc, "atlas", undefined))) return "bg / atlas path missing";
    var _fr = data_get(_doc, "frames", undefined);
    if (!is_struct(_fr)) return "frames missing";
    var _need = ["btn_normal", "btn_hover", "btn_disabled", "btn_glow", "fx_dot", "fx_fog"];
    for (var _i = 0; _i < array_length(_need); _i++) {
        var _f = _fr[$ _need[_i]];
        if (!is_struct(_f)) return "frame " + _need[_i] + " missing";
        if (data_get(_f, "w", 0) <= 0 || data_get(_f, "h", 0) <= 0) return "frame " + _need[_i] + " has no size";
    }
    var _b = data_get(_doc, "buttons", undefined);
    if (!is_array(_b) || array_length(_b) < 1) return "buttons missing";
    for (var _j = 0; _j < array_length(_b); _j++) {
        var _r = _b[_j];
        if (!is_struct(_r) || !is_string(data_get(_r, "id", undefined))) return "button " + string(_j) + " has no id";
        if (!is_numeric(data_get(_r, "cx", undefined)) || !is_numeric(data_get(_r, "cy", undefined))) return "button " + _r.id + " has no centre";
        if (data_get(_r, "w", 0) <= 0 || data_get(_r, "h", 0) <= 0) return "button " + _r.id + " has no size";
    }
    return "";
}

function ui_title__load_manifest() {
    var _T = global.__uititle;
    _T.man_tried = true;
    _T.man_ok = false;
    var _doc = data_load_json(UI_TITLE_MANIFEST);
    if (_doc == undefined) {
        _T.err = UI_TITLE_MANIFEST + " missing or invalid (run python tools/art/gen_title.py)";
        log_warn("ui", "title: " + _T.err + "; the main menu uses the plain layout");
        return;
    }
    var _e = ui_title_manifest_check(_doc);
    if (_e != "") {
        _T.err = UI_TITLE_MANIFEST + ": " + _e;
        log_error("ui", "title: " + _T.err + "; the main menu uses the plain layout");
        return;
    }
    _T.err = "";
    _T.iw = _doc.image.w;
    _T.ih = _doc.image.h;
    var _F = data_get(_doc, "focus", {});
    _T.focus = {
        x0: clamp(data_get(_F, "x0", 0), 0, _T.iw), y0: clamp(data_get(_F, "y0", 0), 0, _T.ih),
        x1: clamp(data_get(_F, "x1", _T.iw), 0, _T.iw), y1: clamp(data_get(_F, "y1", _T.ih), 0, _T.ih)
    };
    _T.bg_rel = _doc.bg;
    _T.ui_rel = _doc.atlas;
    // frames -> arrays
    _T.fr = {};
    var _names = variable_struct_get_names(_doc.frames);
    for (var _i = 0; _i < array_length(_names); _i++) {
        var _f = _doc.frames[$ _names[_i]];
        if (!is_struct(_f)) continue;
        _T.fr[$ _names[_i]] = [data_get(_f, "x", 0), data_get(_f, "y", 0), data_get(_f, "w", 0), data_get(_f, "h", 0),
            data_get(_f, "ax", 0), data_get(_f, "ay", 0)];
    }
    // buttons
    _T.buttons = [];
    for (var _j = 0; _j < array_length(_doc.buttons); _j++) {
        var _r = _doc.buttons[_j];
        array_push(_T.buttons, { id: _r.id, cx: _r.cx, cy: _r.cy, w: _r.w, h: _r.h, label: data_get(_r, "label", "") });
    }
    ui_title__load_fx(data_get(_doc, "fx", {}));
    _T.man_ok = true;
    log_info("ui", "title: manifest " + string(_T.iw) + "x" + string(_T.ih) + ", " + string(array_length(_T.buttons))
        + " buttons, " + string(_T.g_n) + " glows, " + string(_T.w_n) + " motes, " + string(_T.s_n) + " stars, " + string(_T.f_n) + " fog layers");
}

/// Two-number array [lo, hi] from a JSON value (default when missing / malformed).
function ui_title__pair(_v, _lo, _hi) {
    if (is_array(_v) && array_length(_v) >= 2 && is_numeric(_v[0]) && is_numeric(_v[1])) return [_v[0], max(_v[0], _v[1])];
    return [_lo, _hi];
}

function ui_title__load_fx(_fx) {
    var _T = global.__uititle;
    _T.col_label = asset_tint_colour(data_get(_fx, "label_normal", "#e4e0ec"));
    _T.col_label_off = asset_tint_colour(data_get(_fx, "label_disabled", "#86828f"));
    var _H = data_get(_fx, "hover", {});
    _T.col_hover_label = asset_tint_colour(data_get(_H, "label", "#ffffff"));
    _T.col_hover_glow = asset_tint_colour(data_get(_H, "glow_col", "#a86bff"));
    _T.col_label_glow = asset_tint_colour(data_get(_H, "label_glow", "#b98cff"));
    _T.hover_glow_a = clamp(data_get(_H, "glow_alpha", 0.85), 0, 1);
    _T.hover_hz = max(0, data_get(_H, "pulse_hz", 0.6));
    _T.fade_s = max(0, data_get(_fx, "fade_in_s", 0.9));
    // glows
    var _G = data_get(_fx, "glows", []);
    if (!is_array(_G)) _G = [];
    _T.g_n = array_length(_G);
    _T.g_x = array_create(_T.g_n, 0); _T.g_y = array_create(_T.g_n, 0); _T.g_r = array_create(_T.g_n, 1);
    _T.g_col = array_create(_T.g_n, c_white); _T.g_a0 = array_create(_T.g_n, 0); _T.g_a1 = array_create(_T.g_n, 0);
    _T.g_hz = array_create(_T.g_n, 0); _T.g_fl = array_create(_T.g_n, 0); _T.g_ph = array_create(_T.g_n, 0);
    for (var _i = 0; _i < _T.g_n; _i++) {
        var _g = _G[_i];
        _T.g_x[_i] = data_get(_g, "x", 0); _T.g_y[_i] = data_get(_g, "y", 0); _T.g_r[_i] = max(1, data_get(_g, "r", 16));
        _T.g_col[_i] = asset_tint_colour(data_get(_g, "col", "#ffffff"));
        _T.g_a0[_i] = clamp(data_get(_g, "a0", 0.1), 0, 1); _T.g_a1[_i] = clamp(data_get(_g, "a1", 0.2), 0, 1);
        _T.g_hz[_i] = max(0, data_get(_g, "hz", 0.5)); _T.g_fl[_i] = clamp(data_get(_g, "flicker", 0), 0, 1);
        _T.g_ph[_i] = _i * 1.7;
    }
    // fog
    var _Fg = data_get(_fx, "fog", []);
    if (!is_array(_Fg)) _Fg = [];
    _T.f_n = array_length(_Fg);
    _T.f_y = array_create(_T.f_n, 0); _T.f_h = array_create(_T.f_n, 1); _T.f_sp = array_create(_T.f_n, 0);
    _T.f_a = array_create(_T.f_n, 0); _T.f_col = array_create(_T.f_n, c_white); _T.f_xs = array_create(_T.f_n, 1);
    for (var _k = 0; _k < _T.f_n; _k++) {
        var _f = _Fg[_k];
        _T.f_y[_k] = data_get(_f, "y", 0); _T.f_h[_k] = max(1, data_get(_f, "h", 100)); _T.f_sp[_k] = data_get(_f, "speed", 0);
        _T.f_a[_k] = clamp(data_get(_f, "alpha", 0.15), 0, 1); _T.f_col[_k] = asset_tint_colour(data_get(_f, "col", "#ffffff"));
        _T.f_xs[_k] = max(0.25, data_get(_f, "xscale", 1));
    }
    // rising motes
    var _W = data_get(_fx, "wisps", {});
    _T.w_n = clamp(data_get(_W, "count", 0), 0, 128);
    var _wa = data_get(_W, "area", undefined);
    _T.w_area = (is_array(_wa) && array_length(_wa) >= 4) ? _wa : [0, 0, _T.iw, _T.ih];
    var _wc = data_get(_W, "cols", ["#ffffff"]);
    if (!is_array(_wc) || array_length(_wc) == 0) _wc = ["#ffffff"];
    _T.w_cols = array_create(array_length(_wc), c_white);
    for (var _c = 0; _c < array_length(_wc); _c++) _T.w_cols[_c] = asset_tint_colour(_wc[_c]);
    _T.w_speed = ui_title__pair(data_get(_W, "speed", undefined), 8, 16);
    _T.w_life = ui_title__pair(data_get(_W, "life", undefined), 4, 8);
    _T.w_size = ui_title__pair(data_get(_W, "size", undefined), 5, 12);
    _T.w_sway = ui_title__pair(data_get(_W, "sway", undefined), 6, 16);
    _T.w_alpha = clamp(data_get(_W, "alpha", 0.5), 0, 1);
    _T.w_x0 = array_create(_T.w_n, 0); _T.w_y = array_create(_T.w_n, 0); _T.w_vy = array_create(_T.w_n, 0);
    _T.w_age = array_create(_T.w_n, 0); _T.w_lf = array_create(_T.w_n, 1); _T.w_sz = array_create(_T.w_n, 1);
    _T.w_c = array_create(_T.w_n, 0); _T.w_sw = array_create(_T.w_n, 0); _T.w_hz = array_create(_T.w_n, 0);
    _T.w_ph = array_create(_T.w_n, 0);
    // stars
    var _S = data_get(_fx, "sparkles", {});
    _T.s_n = clamp(data_get(_S, "count", 0), 0, 64);
    var _sa = data_get(_S, "area", undefined);
    _T.s_area = (is_array(_sa) && array_length(_sa) >= 4) ? _sa : [0, 0, _T.iw, _T.ih];
    _T.s_col = asset_tint_colour(data_get(_S, "col", "#ffffff"));
    _T.s_life = ui_title__pair(data_get(_S, "life", undefined), 1.2, 2.6);
    _T.s_size = ui_title__pair(data_get(_S, "size", undefined), 3, 7);
    _T.s_alpha = clamp(data_get(_S, "alpha", 0.8), 0, 1);
    _T.s_x = array_create(_T.s_n, 0); _T.s_y = array_create(_T.s_n, 0); _T.s_age = array_create(_T.s_n, 0);
    _T.s_lf = array_create(_T.s_n, 1); _T.s_vl = array_create(_T.s_n, 1); _T.s_sz = array_create(_T.s_n, 1);
}

/// Loads the two pictures on first use (sprite_add, smoothing off; drawn with texture filtering on).
function ui_title__sprites() {
    var _T = global.__uititle;
    if (_T.spr_tried) return;
    _T.spr_tried = true;
    _T.loads += 1;
    _T.spr_bg = ui_title__add(_T.bg_rel);
    _T.bg_bytes = (_T.spr_bg >= 0) ? sprite_get_width(_T.spr_bg) * sprite_get_height(_T.spr_bg) * 4 : 0;
    if (_T.spr_bg >= 0) dev_count_create(DevRes.SPRITE, _T.bg_bytes);
    _T.spr_ui = ui_title__add(_T.ui_rel);
    _T.ui_bytes = (_T.spr_ui >= 0) ? sprite_get_width(_T.spr_ui) * sprite_get_height(_T.spr_ui) * 4 : 0;
    if (_T.spr_ui >= 0) dev_count_create(DevRes.SPRITE, _T.ui_bytes);
}

function ui_title__add(_rel) {
    var _path = data_path(_rel);
    var _spr = -1;
    if (file_exists(_path)) {
        try {
            _spr = sprite_add(_path, 1, false, false, 0, 0);
        } catch (_ex) {
            log_error("ui", "title: sprite_add threw for " + _path + ": " + log_exception_text(_ex));
            _spr = -1;
        }
    }
    if (_spr < 0 || !sprite_exists(_spr)) {
        log_error("ui", "title: " + _rel + " missing or unreadable (run python tools/art/gen_title.py)");
        return -1;
    }
    return _spr;
}

/// @function ui_title_release()
/// @description Frees the title pictures (main menu closed, `title reload`, shutdown). The next draw reloads them.
function ui_title_release() {
    var _T = global.__uititle;
    if (_T == undefined) return;
    if (_T.spr_bg >= 0 && sprite_exists(_T.spr_bg)) { sprite_delete(_T.spr_bg); dev_count_destroy(DevRes.SPRITE, _T.bg_bytes); }
    if (_T.spr_ui >= 0 && sprite_exists(_T.spr_ui)) { sprite_delete(_T.spr_ui); dev_count_destroy(DevRes.SPRITE, _T.ui_bytes); }
    _T.spr_bg = -1; _T.spr_ui = -1; _T.bg_bytes = 0; _T.ui_bytes = 0;
    _T.spr_tried = false;
}

// =====================================================================================
// Layout
// =====================================================================================

/// @function ui_title_xform(image_w, image_h, focus, gui_w, gui_h, out)
/// @description Painting -> GUI transform: cover-fit (no bars), centred on the focus rect; zooms out (bars) only
///              when the focus rect would not fit (very wide / tall windows). Pure; selftested.
/// @param {Real} _iw Painting width (px)
/// @param {Real} _ih Painting height (px)
/// @param {Struct} _F Focus rect {x0, y0, x1, y1} in painting px
/// @param {Real} _gw Logical GUI width
/// @param {Real} _gh Logical GUI height
/// @param {Struct} _out Filled with {s, ox, oy}: gui = o + painting * s
/// @returns {Struct} out
function ui_title_xform(_iw, _ih, _F, _gw, _gh, _out) {
    _iw = max(1, _iw); _ih = max(1, _ih);
    _gw = max(1, _gw); _gh = max(1, _gh);
    var _fx0 = _F.x0, _fy0 = _F.y0, _fx1 = max(_F.x0 + 1, _F.x1), _fy1 = max(_F.y0 + 1, _F.y1);
    var _s = max(_gw / _iw, _gh / _ih);                              // cover
    var _sf = min(_gw / (_fx1 - _fx0), _gh / (_fy1 - _fy0));         // largest scale that still shows the focus rect
    if (_s > _sf) _s = max(_sf, min(_gw / _iw, _gh / _ih));
    var _vw = _gw / _s, _vh = _gh / _s;                              // visible painting px
    var _ix = (_vw >= _iw) ? (_iw - _vw) * 0.5 : clamp((_fx0 + _fx1) * 0.5 - _vw * 0.5, 0, _iw - _vw);
    var _iy = (_vh >= _ih) ? (_ih - _vh) * 0.5 : clamp((_fy0 + _fy1) * 0.5 - _vh * 0.5, 0, _ih - _vh);
    _out.s = _s;
    _out.ox = -_ix * _s;
    _out.oy = -_iy * _s;
    return _out;
}

/// @function ui_title_build(screen, rows)
/// @description Builds the title screen into a main menu screen. rows = [{id, text, fn}] in any order; a row is
///              shown only if the manifest has a button with that id (painting order wins). Sets the screen's
///              layout / update / draw / pop hooks.
/// @param {Struct} _S The main menu screen (data struct already created)
/// @param {Array<Struct>} _rows Button rows from scr_ui_menus
/// @returns {Struct} id -> widget for the buttons that were made
function ui_title_build(_S, _rows) {
    var _T = global.__uititle;
    var _D = _S.data;
    _D.xf = { s: 1, ox: 0, oy: 0 };
    _D.btns = [];
    _D.t_fade = 0;
    _D.title = true;
    var _made = {};
    for (var _i = 0; _i < array_length(_T.buttons); _i++) {
        var _B = _T.buttons[_i];
        var _row = undefined;
        for (var _r = 0; _r < array_length(_rows); _r++) if (_rows[_r].id == _B.id) { _row = _rows[_r]; break; }
        if (_row == undefined) { log_once("title_btn_" + _B.id, LogLevel.WARN, "ui", "title: painted button '" + _B.id + "' has no action (skipped)"); continue; }
        var _w = ui_box(_S.root, UiLayout.NONE, "", 0, 0);
        _w.focusable = true;
        _w.text = _row.text;
        _w.on_activate = _row.fn;
        _w.on_draw = ui_title__draw_button;
        _w.data = { id: _B.id, cx: _B.cx, cy: _B.cy, bw: _B.w, bh: _B.h, label: _T.fr[$ _B.label], sel: 0, run: undefined };
        array_push(_D.btns, _w);
        _made[$ _B.id] = _w;
    }
    for (var _q = 0; _q < array_length(_rows); _q++) {
        if (_made[$ _rows[_q].id] == undefined) log_once("title_row_" + _rows[_q].id, LogLevel.WARN, "ui", "title: menu action '" + _rows[_q].id + "' has no painted button");
    }
    ui_title__fx_reset();
    _S.focus_ring = false;
    _S.on_layout = ui_title__layout;
    _S.on_update = ui_title__update;
    _S.on_pop = function(_s) { ui_title_release(); };
    _S.root.on_draw_bg = ui_title__draw_bg;
    _S.root.on_draw = ui_title__draw_fade;
    return _made;
}

/// Screen on_layout: places the buttons on the painting for this GUI size.
function ui_title__layout(_S, _gw, _gh) {
    var _T = global.__uititle;
    var _D = _S.data;
    var _X = ui_title_xform(_T.iw, _T.ih, _T.focus, _gw, _gh, _D.xf);
    for (var _i = 0; _i < array_length(_D.btns); _i++) {
        var _w = _D.btns[_i];
        var _B = _w.data;
        var _ww = max(8, round(_B.bw * _X.s)), _hh = max(8, round(_B.bh * _X.s));
        _w.req_w = _ww;
        _w.req_h = _hh;
        _w.ax = 0; _w.ay = 0;
        _w.off_x = round(_X.ox + _B.cx * _X.s - _ww * 0.5);
        _w.off_y = round(_X.oy + _B.cy * _X.s - _hh * 0.5);
    }
}

// =====================================================================================
// Update (cosmetic: the cosmetic RNG stream only)
// =====================================================================================

function ui_title__fx_reset() {
    var _T = global.__uititle;
    _T.t = 0;
    for (var _i = 0; _i < _T.w_n; _i++) { ui_title__mote_spawn(_i); _T.w_age[_i] = _T.w_lf[_i] * rng_real01(rng_get("cosmetic")); }
    for (var _k = 0; _k < _T.s_n; _k++) { ui_title__star_spawn(_k); _T.s_age[_k] = _T.s_lf[_k] * rng_real01(rng_get("cosmetic")); }
}

function ui_title__mote_spawn(_i) {
    var _T = global.__uititle;
    var _r = rng_get("cosmetic");
    var _A = _T.w_area;
    _T.w_x0[_i] = rng_range(_r, _A[0], _A[2]);
    _T.w_y[_i] = rng_range(_r, _A[1], _A[3]);
    _T.w_vy[_i] = rng_range(_r, _T.w_speed[0], _T.w_speed[1]);
    _T.w_lf[_i] = rng_range(_r, _T.w_life[0], _T.w_life[1]);
    _T.w_sz[_i] = rng_range(_r, _T.w_size[0], _T.w_size[1]);
    _T.w_sw[_i] = rng_range(_r, _T.w_sway[0], _T.w_sway[1]);
    _T.w_hz[_i] = rng_range(_r, 0.15, 0.4);
    _T.w_ph[_i] = rng_range(_r, 0, 2 * pi);
    _T.w_c[_i] = rng_int(_r, 0, array_length(_T.w_cols) - 1);
    _T.w_age[_i] = 0;
}

function ui_title__star_spawn(_k) {
    var _T = global.__uititle;
    var _r = rng_get("cosmetic");
    var _A = _T.s_area;
    _T.s_x[_k] = rng_range(_r, _A[0], _A[2]);
    _T.s_y[_k] = rng_range(_r, _A[1], _A[3]);
    _T.s_vl[_k] = rng_range(_r, _T.s_life[0], _T.s_life[1]);                  // visible time
    _T.s_lf[_k] = _T.s_vl[_k] + rng_range(_r, 0, 2.5);                         // + a quiet gap
    _T.s_sz[_k] = rng_range(_r, _T.s_size[0], _T.s_size[1]);
    _T.s_age[_k] = 0;
}

/// Screen on_update: button highlight easing, fade, motes, stars.
function ui_title__update(_S, _dt) {
    var _T = global.__uititle;
    var _D = _S.data;
    _D.t_fade += _dt;
    _T.t += _dt;
    var _U = global.__ui;
    for (var _i = 0; _i < array_length(_D.btns); _i++) {
        var _w = _D.btns[_i];
        var _on = _w.enabled && (_w.focused || _U.hover == _w);
        var _tg = _on ? 1 : 0;
        _w.data.sel += clamp(_tg - _w.data.sel, -_dt * 7, _dt * 7);
    }
    for (var _m = 0; _m < _T.w_n; _m++) {
        _T.w_age[_m] += _dt;
        _T.w_y[_m] -= _T.w_vy[_m] * _dt;
        if (_T.w_age[_m] >= _T.w_lf[_m]) ui_title__mote_spawn(_m);
    }
    for (var _k = 0; _k < _T.s_n; _k++) {
        _T.s_age[_k] += _dt;
        if (_T.s_age[_k] >= _T.s_lf[_k]) ui_title__star_spawn(_k);
    }
}

// =====================================================================================
// Draw (GUI px; texture filtering on for the painting, restored after)
// =====================================================================================

/// Draws atlas frame `_f` ([x, y, w, h, ax, ay]) with its anchor at GUI (_px, _py).
function ui_title__part(_f, _px, _py, _s, _col, _a) {
    draw_sprite_part_ext(global.__uititle.spr_ui, 0, _f[0], _f[1], _f[2], _f[3], _px - _f[4] * _s, _py - _f[5] * _s, _s, _s, _col, _a);
}

/// Same, with separate x / y scales (glows, motes, stars).
function ui_title__part_xy(_f, _px, _py, _sx, _sy, _col, _a) {
    draw_sprite_part_ext(global.__uititle.spr_ui, 0, _f[0], _f[1], _f[2], _f[3], _px - _f[4] * _sx, _py - _f[5] * _sy, _sx, _sy, _col, _a);
}

/// Root on_draw_bg: painting, glows, fog, motes, stars (below the buttons).
function ui_title__draw_bg(_w, _x, _y) {
    var _t0 = get_timer();
    var _T = global.__uititle;
    var _S = _w.screen;
    var _X = _S.data.xf;
    var _gw = _w.ww, _gh = _w.wh;
    ui_title__sprites();
    render_rect(0, 0, _gw, _gh, c_black, 1);
    if (_T.spr_bg < 0) { render_rect(0, 0, _gw, _gh, ui_theme_colour("backdrop"), 1); }
    var _tf = gpu_get_texfilter();
    gpu_set_texfilter(true);
    var _s = _X.s, _ox = _X.ox, _oy = _X.oy;
    if (_T.spr_bg >= 0) draw_sprite_ext(_T.spr_bg, 0, _ox, _oy, _s * _T.iw / max(1, sprite_get_width(_T.spr_bg)), _s * _T.ih / max(1, sprite_get_height(_T.spr_bg)), 0, c_white, 1);
    if (_T.spr_ui >= 0) {
        var _dot = _T.fr[$ "fx_dot"];
        var _fog = _T.fr[$ "fx_fog"];
        var _tt = _T.t;
        // fog bands (normal blend), tiled horizontally
        for (var _k = 0; _k < _T.f_n; _k++) {
            var _tw = _fog[2] * _T.f_xs[_k];                          // tile width, painting px
            var _off = ((_tt * _T.f_sp[_k]) mod _tw + _tw) mod _tw;
            var _sx = _T.f_xs[_k] * _s, _sy = _T.f_h[_k] / max(1, _fog[3]) * _s;
            for (var _fx = _off - _tw; _fx < _T.iw; _fx += _tw) {
                draw_sprite_part_ext(_T.spr_ui, 0, _fog[0], _fog[1], _fog[2], _fog[3], _ox + _fx * _s, _oy + _T.f_y[_k] * _s, _sx + 0.01, _sy, _T.f_col[_k], _T.f_a[_k]);
            }
        }
        gpu_set_blendmode(bm_add);
        // pulsing / flickering glows
        for (var _i = 0; _i < _T.g_n; _i++) {
            var _ph = _T.g_ph[_i];
            var _wave = 0.5 + 0.5 * sin(_tt * _T.g_hz[_i] * 2 * pi + _ph);
            var _fl = _T.g_fl[_i];
            if (_fl > 0) _wave = _wave * (1 - _fl) + _fl * (0.5 + 0.3 * sin(_tt * 7.3 + _ph * 3) + 0.2 * sin(_tt * 13.1 + _ph * 5));
            var _a = lerp(_T.g_a0[_i], _T.g_a1[_i], clamp(_wave, 0, 1));
            var _gs = _T.g_r[_i] * 2 / UI_TITLE_DOT * _s;
            ui_title__part(_dot, _ox + _T.g_x[_i] * _s, _oy + _T.g_y[_i] * _s, _gs, _T.g_col[_i], _a);
        }
        // rising motes: a soft coloured halo + a small bright core, slightly taller than wide
        for (var _m = 0; _m < _T.w_n; _m++) {
            var _lf = max(0.001, _T.w_lf[_m]);
            var _fade = sin(pi * clamp(_T.w_age[_m] / _lf, 0, 1));
            if (_fade <= 0.01) continue;
            var _mx = _ox + (_T.w_x0[_m] + sin(_T.w_age[_m] * _T.w_hz[_m] * 2 * pi + _T.w_ph[_m]) * _T.w_sw[_m]) * _s;
            var _my = _oy + _T.w_y[_m] * _s;
            var _hs = _T.w_sz[_m] * 2.6 / UI_TITLE_DOT * _s;
            ui_title__part_xy(_dot, _mx, _my, _hs, _hs * 1.35, _T.w_cols[_T.w_c[_m]], _T.w_alpha * _fade * 0.7);
            var _cs = _T.w_sz[_m] * 0.8 / UI_TITLE_DOT * _s;
            ui_title__part_xy(_dot, _mx, _my, _cs, _cs * 1.3, c_white, _T.w_alpha * _fade);
        }
        // twinkling stars: two thin crossed streaks + a dot
        for (var _q = 0; _q < _T.s_n; _q++) {
            var _p = _T.s_age[_q] / max(0.001, _T.s_vl[_q]);
            if (_p >= 1) continue;                                       // quiet gap before the next one
            var _ta = sin(pi * _p);
            _ta = _ta * _ta * _T.s_alpha;
            var _qx = _ox + _T.s_x[_q] * _s, _qy = _oy + _T.s_y[_q] * _s;
            var _ls = _T.s_sz[_q] * 2.4 / UI_TITLE_DOT * _s, _ns = _T.s_sz[_q] * 0.35 / UI_TITLE_DOT * _s;
            ui_title__part_xy(_dot, _qx, _qy, _ls, _ns, _T.s_col, _ta);
            ui_title__part_xy(_dot, _qx, _qy, _ns, _ls, _T.s_col, _ta);
            ui_title__part_xy(_dot, _qx, _qy, _ls * 0.4, _ls * 0.4, _T.s_col, _ta * 0.6);
        }
        gpu_set_blendmode(bm_normal);
    }
    gpu_set_texfilter(_tf);
    _T.frame_us = get_timer() - _t0;
}

/// Button on_draw: frame (normal / hover cross-fade / disabled), hover glow, label with shadow.
function ui_title__draw_button(_w, _x, _y) {
    var _T = global.__uititle;
    var _B = _w.data;
    var _X = _w.screen.data.xf;
    var _s = _X.s;
    var _hov = (global.__ui.hover == _w);
    var _dy = (_w.pressed && _hov) ? _s : 0;
    var _cx = _X.ox + _B.cx * _s, _cy = _X.oy + _B.cy * _s + _dy;
    if (_T.spr_ui < 0) { ui_title__draw_button_plain(_w); return; }
    var _tf = gpu_get_texfilter();
    gpu_set_texfilter(true);
    var _sel = _B.sel;
    var _lbl_col;
    if (!_w.enabled) {
        ui_title__part(_T.fr.btn_disabled, _cx, _cy, _s, c_white, 1);
        _lbl_col = _T.col_label_off;
    } else {
        if (_sel > 0.01) {
            var _pulse = 0.85 + 0.15 * sin(_T.t * _T.hover_hz * 2 * pi);
            gpu_set_blendmode(bm_add);
            ui_title__part(_T.fr.btn_glow, _cx, _cy, _s, _T.col_hover_glow, _T.hover_glow_a * _sel * _pulse);
            gpu_set_blendmode(bm_normal);
        }
        ui_title__part(_T.fr.btn_normal, _cx, _cy, _s, c_white, 1);
        if (_sel > 0.01) ui_title__part(_T.fr.btn_hover, _cx, _cy, _s, c_white, _sel);
        _lbl_col = merge_colour(_T.col_label, _T.col_hover_label, _sel);
    }
    var _L = _B.label;
    if (_L != undefined) {
        ui_title__part(_L, _cx + _s, _cy + 2 * _s, _s, c_black, 0.55);
        if (_w.enabled && _sel > 0.01) {
            gpu_set_blendmode(bm_add);
            var _o = 1.5 * _s;
            var _ga = 0.22 * _sel;
            ui_title__part(_L, _cx - _o, _cy, _s, _T.col_label_glow, _ga);
            ui_title__part(_L, _cx + _o, _cy, _s, _T.col_label_glow, _ga);
            ui_title__part(_L, _cx, _cy - _o, _s, _T.col_label_glow, _ga);
            ui_title__part(_L, _cx, _cy + _o, _s, _T.col_label_glow, _ga);
            gpu_set_blendmode(bm_normal);
        }
        ui_title__part(_L, _cx, _cy, _s, _lbl_col, 1);
    } else {
        ui_title__label_text(_w, _cx, _cy, _lbl_col);
    }
    gpu_set_texfilter(_tf);
}

/// Label fallback (no label mask in the atlas): the T() text in the TITLE font, centred.
function ui_title__label_text(_w, _cx, _cy, _col) {
    var _B = _w.data;
    if (_B.run == undefined) _B.run = ui_text_run(_w.text, FontSize.TITLE);      // cached once (fallback only)
    ui_text_draw_run(_B.run, _cx - _B.run.w * 0.5, _cy - _B.run.h * 0.5, _col, 1, 0, 0, UiFx.SHADOW, ui_theme_colour("shadow"));
}

/// Picture missing: stock 9-slice button over the widget box + the T() text.
function ui_title__draw_button_plain(_w) {
    var _U = global.__ui;
    var _hov = (_U.hover == _w);
    var _st = !_w.enabled ? "disabled" : ((_w.pressed && _hov) ? "pressed" : ((_w.focused || _hov) ? "hover" : "normal"));
    ui_nine_draw("button", _st, _w.wx, _w.wy, _w.ww, _w.wh, 1);
    ui_title__label_text(_w, _w.wx + _w.ww * 0.5, _w.wy + _w.wh * 0.5, ui_theme_colour(_w.enabled ? "text" : "muted"));
}

/// Root on_draw (after every child): fade from black when the menu opens.
function ui_title__draw_fade(_w, _x, _y) {
    var _D = _w.screen.data;
    var _fs = global.__uititle.fade_s;
    var _a = (_fs > 0) ? 1 - clamp(_D.t_fade / _fs, 0, 1) : 0;
    if (_a > 0.003) render_rect(0, 0, _w.ww, _w.wh, c_black, _a * _a);
}

// =====================================================================================
// Console + selftests
// =====================================================================================

function ui_title__cmd_info(_a) {
    var _T = global.__uititle;
    if (!ui_title_available()) { con_warn("title art not available: " + _T.err); return; }
    var _X = ui_title_xform(_T.iw, _T.ih, _T.focus, render_gui_w(), render_gui_h(), { s: 1, ox: 0, oy: 0 });
    con_print("title: painting " + string(_T.iw) + "x" + string(_T.ih) + ", " + string(array_length(_T.buttons)) + " buttons, scale "
        + string_format(_X.s, 1, 3) + " at GUI " + string(render_gui_w()) + "x" + string(render_gui_h()) + ", offset " + string(round(_X.ox)) + "," + string(round(_X.oy)));
    con_print("sprites: bg " + ((_T.spr_bg >= 0) ? "loaded" : "not loaded") + ", atlas " + ((_T.spr_ui >= 0) ? "loaded" : "not loaded")
        + " (" + string(round((_T.bg_bytes + _T.ui_bytes) / 1048576)) + " MiB, " + string(_T.loads) + " loads); draw " + string_format(_T.frame_us / 1000, 1, 3) + " ms");
    con_print("fx: " + string(_T.g_n) + " glows, " + string(_T.w_n) + " motes, " + string(_T.s_n) + " stars, " + string(_T.f_n) + " fog layers");
}

function ui_title__cmd_reload(_a) {
    var _T = global.__uititle;
    ui_title_release();
    _T.man_tried = false;
    var _ok = ui_title_available();
    con_print(_ok ? "title art reloaded" : "title art not available: " + _T.err);
    if (variable_global_exists("__menu") && global.__menu != undefined && global.__menu.main != undefined && global.__menu.main.alive) {
        var _M = global.__menu;
        var _old = _M.main;
        _M.main = ui_menu_main_screen();
        ui_pop(_old);
        ui_push(_M.main);
        con_print("main menu rebuilt");
    }
}

/// @function selftest_ui_title_xform()
/// @description Transform at the reference sizes, focus rect kept on screen at other aspect ratios, manifest check.
/// @returns {Bool}
function selftest_ui_title_xform() {
    var _F = { x0: 70, y0: 24, x1: 1120, y1: 744 };
    var _o = { s: 0, ox: 0, oy: 0 };
    var _sizes = [[640, 360], [960, 540], [1440, 810], [1024, 768], [1280, 800], [1920, 800], [2560, 1080], [800, 1200]];
    for (var _i = 0; _i < array_length(_sizes); _i++) {
        var _gw = _sizes[_i][0], _gh = _sizes[_i][1];
        ui_title_xform(1344, 756, _F, _gw, _gh, _o);
        var _at = string(_gw) + "x" + string(_gh);
        assert_true(_o.s > 0, "scale > 0 at " + _at);
        // the focus rect is fully visible
        assert_true(_o.ox + _F.x0 * _o.s >= -0.5 && _o.ox + _F.x1 * _o.s <= _gw + 0.5, "focus x visible at " + _at);
        assert_true(_o.oy + _F.y0 * _o.s >= -0.5 && _o.oy + _F.y1 * _o.s <= _gh + 0.5, "focus y visible at " + _at);
        // no bars when the painting can cover the screen with the focus visible
        if (_i < 3) {
            assert_near(_o.s, _gw / 1344, 0.0001, "16:9 cover scale at " + _at);
            assert_near(_o.ox, 0, 0.01, "16:9 no x offset at " + _at);
            assert_near(_o.oy, 0, 0.01, "16:9 no y offset at " + _at);
        }
    }
    ui_title_xform(1344, 756, _F, 1280, 800, _o);
    assert_true(_o.ox <= 0.01 && _o.ox + 1344 * _o.s >= 1280 - 0.01 && _o.oy <= 0.01 && _o.oy + 756 * _o.s >= 800 - 0.01, "16:10 covers the screen");
    var _good = {
        schema: "title_art", image: { w: 1344, h: 756 }, bg: "a.png", atlas: "b.png",
        frames: { btn_normal: { w: 1, h: 1 }, btn_hover: { w: 1, h: 1 }, btn_disabled: { w: 1, h: 1 }, btn_glow: { w: 1, h: 1 }, fx_dot: { w: 1, h: 1 }, fx_fog: { w: 1, h: 1 } },
        buttons: [{ id: "start", cx: 10, cy: 10, w: 5, h: 5 }]
    };
    assert_eq(ui_title_manifest_check(_good), "", "good manifest");
    assert_true(ui_title_manifest_check(undefined) != "", "no manifest");
    _good.frames.btn_hover = undefined;
    assert_true(ui_title_manifest_check(_good) != "", "missing frame");
    _good.frames.btn_hover = { w: 1, h: 1 };
    _good.buttons = [];
    assert_true(ui_title_manifest_check(_good) != "", "no buttons");
    return true;
}
