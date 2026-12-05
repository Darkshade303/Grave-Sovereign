// scr_font (IDE folder UI) — Step 17 font backend: the generated bitmap font (art set `font`, metrics in the
// manifest's `font` slot) or, as the only permitted hand-import, IDE font assets behind the same API (backend "ttf").
// Sizes: FontSize.SMALL / BODY / TITLE. Glyph lookup by Unicode code point (array for < 256, struct above), glyph
// tables as parallel arrays, draw parts cached from asset_frame_part and refreshed when asset_draw_gen() moves.
// Text layout, colour tags and the run cache live in scr_ui_text. Contract: docs/schemas/font_manifest.md.

#macro FONT_MANIFEST_SET  "font"
#macro FONT_LUT           256          // direct lookup table for code points < 256
#macro FONT_TTF_PREFIX    "fnt_ui_"    // IDE font assets for the ttf backend: fnt_ui_small, fnt_ui_body, fnt_ui_title

enum FontSize { SMALL, BODY, TITLE, COUNT }

/// @function font_init([backend])
/// @description Reads the `font` slot of the font manifest (via art/index.json), builds the glyph tables per size and
///              creates the UTF-8 scratch buffer. backend "bitmap" (default) or "ttf" (IDE fonts fnt_ui_<size>; falls
///              back to bitmap with a WARN when they are missing). Never fails hard: missing font = every glyph draws
///              as a magenta placeholder box and widths come from a 4 px fallback advance.
/// @param {String} _backend "bitmap" | "ttf"
function font_init(_backend = "bitmap") {
    var _buf = buffer_create(1024, buffer_grow, 1);
    dev_count_create(DevRes.BUFFER, 1024);
    global.__font = {
        ok: false, backend: "bitmap", buf: _buf, gen: -1, names: ["small", "body", "title"],
        sizes: array_create(FontSize.COUNT, undefined), ttf: array_create(FontSize.COUNT, -1), part: array_create(8, 0)
    };
    font__load();
    if (_backend == "ttf") font_set_backend("ttf");
}

/// @function font_shutdown()
function font_shutdown() {
    if (!variable_global_exists("__font") || global.__font == undefined) return;
    buffer_delete(global.__font.buf);
    dev_count_destroy(DevRes.BUFFER, 1024);
    global.__font = undefined;
}

/// Builds the per-size tables from the manifest slot (also used by `reload art` through font_reload).
function font__load() {
    var _F = global.__font;
    var _slot = font__read_slot();
    _F.ok = is_struct(_slot);
    if (!_F.ok) log_error("font", "no `font` slot found in the art manifests (run tools/art/gen_font.py): text draws as placeholders");
    for (var _s = 0; _s < FontSize.COUNT; _s++) {
        var _nm = _F.names[_s];
        var _spec = _F.ok ? data_get(data_get(_slot, "sizes", {}), _nm, undefined) : undefined;
        _F.sizes[_s] = font__build_size(_nm, _spec);
    }
    _F.gen = -1;                                      // parts are refreshed at the next draw
}

/// Finds the manifest of set "font" through art/index.json and returns its `font` slot (or undefined).
function font__read_slot() {
    var _index = data_load_json(ASSET_INDEX_FILE);
    if (!is_struct(_index)) return undefined;
    var _sets = data_get(_index, "sets", []);
    if (!is_array(_sets)) return undefined;
    for (var _i = 0; _i < array_length(_sets); _i++) {
        var _e = _sets[_i];
        if (!is_struct(_e) || _e[$ "set"] != FONT_MANIFEST_SET || !is_string(_e[$ "manifest"])) continue;
        var _doc = data_load_json(_e.manifest);
        if (!is_struct(_doc)) return undefined;
        var _slot = _doc[$ "font"];
        return is_struct(_slot) ? _slot : undefined;
    }
    return undefined;
}

/// One size's tables. spec undefined -> an empty size (everything falls back).
function font__build_size(_name, _spec) {
    var _S = {
        name: _name, line_h: 10, ascent: 8, space: 3, spacing: 1, oy: 9, cell_h: 11, cap_h: 7,
        lut: array_create(FONT_LUT, -1), ext: {}, count: 0, fallback: -1,
        g_code: [], g_adv: [], g_w: [], g_h: [], g_spr: [], g_sx: [], g_sy: [], g_sw: [], g_sh: []
    };
    if (!is_struct(_spec)) return _S;
    _S.line_h = data_get(_spec, "line_h", 10);
    _S.ascent = data_get(_spec, "ascent", 8);
    _S.space = data_get(_spec, "space", 3);
    _S.spacing = data_get(_spec, "spacing", 1);
    _S.oy = data_get(_spec, "oy", 9);
    _S.cell_h = data_get(_spec, "cell_h", 11);
    _S.cap_h = data_get(_spec, "cap_h", 7);
    var _gl = data_get(_spec, "glyphs", {});
    var _keys = variable_struct_get_names(_gl);
    array_sort(_keys, function(_a, _b) { return real(_a) - real(_b); });
    var _n = array_length(_keys);
    for (var _i = 0; _i < _n; _i++) {
        var _code = real(_keys[_i]);
        var _m = _gl[$ _keys[_i]];
        var _g = _S.count;
        array_push(_S.g_code, _code);
        array_push(_S.g_adv, data_get(_m, "adv", 4));
        array_push(_S.g_w, data_get(_m, "w", 3));
        array_push(_S.g_h, asset_frame("font/" + _name + "/c" + string_replace_all(string_format(_code, 5, 0), " ", "0")));
        array_push(_S.g_spr, -1);
        array_push(_S.g_sx, 0);
        array_push(_S.g_sy, 0);
        array_push(_S.g_sw, 0);
        array_push(_S.g_sh, 0);
        if (_code < FONT_LUT) _S.lut[_code] = _g; else _S.ext[$ string(_code)] = _g;
        _S.count += 1;
    }
    var _fb = data_get(_spec, "fallback", 63);
    _S.fallback = (_fb < FONT_LUT) ? _S.lut[_fb] : -1;
    return _S;
}

/// @function font_reload()
/// @description Re-reads the font slot (after `reload art` / gen_font.py). Cached text runs keep glyph indices, so
///              scr_ui_text clears its cache afterwards (ui_text_cache_clear).
function font_reload() {
    font__load();
}

/// @function font_ready()
/// @returns {Bool} True when the generated font was found (else placeholders)
function font_ready() {
    return global.__font.ok;
}

/// @function font_set_backend(name)
/// @description "bitmap" or "ttf". The ttf backend needs IDE font assets fnt_ui_small / fnt_ui_body / fnt_ui_title
///              (docs/systems/ui.md, "TTF fallback"); if any is missing it stays on bitmap and logs a WARN. Measuring
///              keeps the bitmap glyph set (availability) but uses the TTF advances.
/// @returns {Bool} True if the requested backend is active
function font_set_backend(_name) {
    var _F = global.__font;
    if (_name != "ttf") { _F.backend = "bitmap"; return true; }
    for (var _s = 0; _s < FontSize.COUNT; _s++) {
        var _id = asset_get_index(FONT_TTF_PREFIX + _F.names[_s]);
        if (_id < 0 || asset_get_type(FONT_TTF_PREFIX + _F.names[_s]) != asset_font) {
            log_warn("font", "ttf backend: IDE font asset '" + FONT_TTF_PREFIX + _F.names[_s] + "' not found; staying on bitmap");
            _F.backend = "bitmap";
            return false;
        }
        _F.ttf[_s] = _id;
    }
    _F.backend = "ttf";
    var _old = draw_get_font();
    for (var _s2 = 0; _s2 < FontSize.COUNT; _s2++) {       // advances from the TTF (availability stays the bitmap set)
        var _S = _F.sizes[_s2];
        draw_set_font(_F.ttf[_s2]);
        for (var _g = 0; _g < _S.count; _g++) _S.g_adv[_g] = string_width(chr(_S.g_code[_g]));
        _S.space = string_width(" ");
        _S.line_h = string_height("Ag");
    }
    draw_set_font(_old);
    return true;
}

/// @function font_backend()
/// @returns {String}
function font_backend() {
    return global.__font.backend;
}

/// @function font_size_from_name(name)
/// @returns {Real} FontSize value (BODY for unknown names)
function font_size_from_name(_name) {
    switch (_name) {
        case "small": return FontSize.SMALL;
        case "title": return FontSize.TITLE;
    }
    return FontSize.BODY;
}

/// @function font_size_name(size)
/// @returns {String}
function font_size_name(_size) {
    return global.__font.names[clamp(_size, 0, FontSize.COUNT - 1)];
}

/// @function font_line_h(size)
/// @returns {Real} Line advance in GUI px
function font_line_h(_size) {
    return global.__font.sizes[_size].line_h;
}

/// @function font_ascent(size)
/// @returns {Real} Line top -> baseline in GUI px
function font_ascent(_size) {
    return global.__font.sizes[_size].ascent;
}

/// @function font_cap_h(size)
/// @returns {Real} Capital height in GUI px
function font_cap_h(_size) {
    return global.__font.sizes[_size].cap_h;
}

/// @function font_space(size)
/// @returns {Real} Advance of a space
function font_space(_size) {
    return global.__font.sizes[_size].space;
}

/// @function font_spacing(size)
/// @returns {Real} Letter spacing included in every advance (trailing spacing is not part of a line's width)
function font_spacing(_size) {
    return global.__font.sizes[_size].spacing;
}

/// @function font_glyph(size, code)
/// @returns {Real} Glyph index, or -1 if the font has no glyph for this code point
function font_glyph(_size, _code) {
    var _S = global.__font.sizes[_size];
    if (_code < FONT_LUT) return (_code >= 0) ? _S.lut[_code] : -1;
    var _g = _S.ext[$ string(_code)];
    return (_g == undefined) ? -1 : _g;
}

/// @function font_glyph_or_fallback(size, code)
/// @returns {Real} Glyph index, the fallback glyph ('?') for unknown code points, or -1 when even that is missing
function font_glyph_or_fallback(_size, _code) {
    var _g = font_glyph(_size, _code);
    return (_g >= 0) ? _g : global.__font.sizes[_size].fallback;
}

/// @function font_has_glyph(size, code)
/// @returns {Bool} True for the space and every code point with a glyph (used by text input filters)
function font_has_glyph(_size, _code) {
    return (_code == 32) || (font_glyph(_size, _code) >= 0);
}

/// @function font_glyph_adv(size, g)
/// @returns {Real} Advance of glyph index g (4 for -1)
function font_glyph_adv(_size, _g) {
    return (_g < 0) ? 4 : global.__font.sizes[_size].g_adv[_g];
}

/// @function font_glyph_w(size, g)
/// @returns {Real} Ink width of glyph index g (3 for -1)
function font_glyph_w(_size, _g) {
    return (_g < 0) ? 3 : global.__font.sizes[_size].g_w[_g];
}

/// @function font_glyph_count(size)
/// @returns {Real}
function font_glyph_count(_size) {
    return global.__font.sizes[_size].count;
}

/// @function font_glyph_code(size, g)
/// @returns {Real} Code point of glyph index g
function font_glyph_code(_size, _g) {
    return global.__font.sizes[_size].g_code[_g];
}

/// @function font_utf8_codes(str, out)
/// @description Decodes a string into Unicode code points (written into out from index 0; out grows as needed).
///              One buffer write + byte loop, no per-character strings. Invalid bytes become U+FFFD.
/// @param {String} _str
/// @param {Array<Real>} _out
/// @returns {Real} Number of code points
function font_utf8_codes(_str, _out) {
    var _b = global.__font.buf;
    buffer_seek(_b, buffer_seek_start, 0);
    buffer_write(_b, buffer_text, _str);
    var _len = buffer_tell(_b);
    var _n = 0;
    var _i = 0;
    while (_i < _len) {
        var _c = buffer_peek(_b, _i, buffer_u8);
        var _cp = 65533;
        var _k = 1;
        if (_c < 128) { _cp = _c; }
        else if ((_c & 224) == 192 && _i + 1 < _len) {
            _cp = ((_c & 31) << 6) | (buffer_peek(_b, _i + 1, buffer_u8) & 63);
            _k = 2;
        } else if ((_c & 240) == 224 && _i + 2 < _len) {
            _cp = ((_c & 15) << 12) | ((buffer_peek(_b, _i + 1, buffer_u8) & 63) << 6) | (buffer_peek(_b, _i + 2, buffer_u8) & 63);
            _k = 3;
        } else if ((_c & 248) == 240 && _i + 3 < _len) {
            _cp = ((_c & 7) << 18) | ((buffer_peek(_b, _i + 1, buffer_u8) & 63) << 12)
                | ((buffer_peek(_b, _i + 2, buffer_u8) & 63) << 6) | (buffer_peek(_b, _i + 3, buffer_u8) & 63);
            _k = 4;
        }
        _out[@ _n] = _cp;
        _n += 1;
        _i += _k;
    }
    return _n;
}

/// @function font_refresh_parts()
/// @description Re-reads every glyph's atlas rect when the asset system changed pages (asset_draw_gen). Called once
///              per GUI frame by the text drawer; free while nothing changed.
function font_refresh_parts() {
    var _F = global.__font;
    var _gen = asset_draw_gen();
    if (_gen == _F.gen) return;
    _F.gen = _gen;
    var _p = _F.part;
    for (var _s = 0; _s < FontSize.COUNT; _s++) {
        var _S = _F.sizes[_s];
        for (var _g = 0; _g < _S.count; _g++) {
            var _st = asset_frame_part(_S.g_h[_g], _p);
            if (_st == 1) { _S.g_spr[_g] = -1; _F.gen = -1; continue; }   // pending: retry next frame
            _S.g_spr[_g] = _p[0];
            _S.g_sx[_g] = _p[1];
            _S.g_sy[_g] = _p[2];
            _S.g_sw[_g] = _p[3];
            _S.g_sh[_g] = _p[4];
        }
    }
}

/// @function font_draw_glyph(size, g, x, baseline_y, colour, alpha)
/// @description Draws one glyph with its origin on the baseline (pen position). Draw events only; no allocation.
///              Bitmap: one draw_sprite_part_ext; ttf: draw_text of the character (slow path, fallback only).
function font_draw_glyph(_size, _g, _x, _by, _col, _alpha) {
    var _F = global.__font;
    var _S = _F.sizes[_size];
    if (_g < 0) {
        draw_sprite_ext(render_px_sprite(), 0, _x, _by - _S.cap_h, 3, _S.cap_h, 0, c_fuchsia, _alpha);
        return;
    }
    if (_F.backend == "ttf") {
        draw_set_font(_F.ttf[_size]);
        draw_set_colour(_col);
        draw_set_alpha(_alpha);
        draw_text(_x, _by - _S.ascent, chr(_S.g_code[_g]));
        return;
    }
    var _spr = _S.g_spr[_g];
    if (_spr < 0) return;
    draw_sprite_part_ext(_spr, 0, _S.g_sx[_g], _S.g_sy[_g], _S.g_sw[_g], _S.g_sh[_g], _x, _by - _S.oy, 1, 1, _col, _alpha);
}
