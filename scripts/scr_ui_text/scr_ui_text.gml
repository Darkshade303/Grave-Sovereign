// scr_ui_text (IDE folder UI) — Step 17 text engine on top of scr_font: parse once into a cached *text run*
// (colour tags, wrapping, line widths), draw many times with alignment and an optional shadow / outline.
//   Tags: [c=token]...[/c] or [c=#rrggbb]...[/c] (token = ui_theme.json colour), nested up to 8; "[[" = a literal "[".
//   Wrap: greedy at spaces, "\n" forces a break, a word longer than the width breaks between characters.
//   Width rules: tags are not measured; a line's width excludes trailing spaces and the last glyph's letter spacing.
//   Cache: LRU keyed by size + width + string (UI_TEXT_CACHE entries). Widgets keep the run they got (no key string
//   per frame); immediate helpers (ui_text_draw) build the key and so allocate a little.
//   Numbers: ui_text_num_* keep one run per value and rebuild only when the value changes (HUD).
// Docs: docs/systems/ui.md ("Text engine"), docs/schemas/font_manifest.md.

#macro UI_TEXT_CACHE     256
#macro UI_TEXT_TAGS      8
#macro UI_TEXT_DEFAULT   -1          // glyph colour index meaning "the colour passed to the draw call"

enum UiFx { NONE, SHADOW, OUTLINE }

/// @function ui_text_init()
/// @description Text cache + scratch arrays. Needs font_init first. Colour tokens are resolved through ui_theme_colour.
function ui_text_init() {
    global.__uitext = {
        cache: {}, count: 0, frame: 0, hits: 0, misses: 0, glyphs_frame: 0, glyphs_last: 0, runs_made: 0,
        codes: array_create(256, 0), tag_stack: array_create(UI_TEXT_TAGS, 0)
    };
}

/// @function ui_text_shutdown()
function ui_text_shutdown() {
    global.__uitext = undefined;
}

/// @function ui_text_frame()
/// @description Once per Step (ui_update): ages the LRU clock and latches last frame's glyph count for F3.
function ui_text_frame() {
    var _T = global.__uitext;
    _T.frame += 1;
    _T.glyphs_last = _T.glyphs_frame;
    _T.glyphs_frame = 0;
}

/// @function ui_text_cache_clear()
/// @description Drops every cached run (after a font reload). Runs held by widgets stay drawable until rebuilt.
function ui_text_cache_clear() {
    var _T = global.__uitext;
    _T.cache = {};
    _T.count = 0;
}

/// @function ui_text_stats()
/// @returns {Struct} {count, hits, misses, glyphs (last frame), runs_made}
function ui_text_stats() {
    var _T = global.__uitext;
    return { count: _T.count, hits: _T.hits, misses: _T.misses, glyphs: _T.glyphs_last, runs_made: _T.runs_made };
}

/// @function ui_text_run(str, size, [max_w])
/// @description Cached run for (size, max_w, str). max_w <= 0 = no wrapping (only "\n" breaks).
/// @param {String} _str
/// @param {Real} _size FontSize
/// @param {Real} _max_w Wrap width in GUI px
/// @returns {Struct} Run: {str, size, max_w, n, gl, gx, gline, gcol, lines, line_w, line_start, w, h}
function ui_text_run(_str, _size, _max_w = 0) {
    var _T = global.__uitext;
    var _key = string(_size) + "|" + string(_max_w) + "|" + _str;
    var _r = _T.cache[$ _key];
    if (_r != undefined) {
        _T.hits += 1;
        _r.last_used = _T.frame;
        return _r;
    }
    _T.misses += 1;
    _r = ui_text_build(_str, _size, _max_w);
    _r.last_used = _T.frame;
    if (_T.count >= UI_TEXT_CACHE) ui_text__evict(_T);
    _T.cache[$ _key] = _r;
    _r.key = _key;
    _T.count += 1;
    return _r;
}

/// Removes the least recently used run (only when the cache is full: O(n) over 256 entries).
function ui_text__evict(_T) {
    var _names = variable_struct_get_names(_T.cache);
    var _best = undefined;
    var _best_t = infinity;
    for (var _i = 0; _i < array_length(_names); _i++) {
        var _r = _T.cache[$ _names[_i]];
        if (_r.last_used < _best_t) { _best_t = _r.last_used; _best = _names[_i]; }
    }
    if (_best != undefined) {
        variable_struct_remove(_T.cache, _best);
        _T.count -= 1;
    }
}

/// @function ui_text_build(str, size, max_w)
/// @description Parses and wraps a string into a new (uncached) run. Pure apart from the font tables.
/// @returns {Struct}
function ui_text_build(_str, _size, _max_w) {
    var _T = global.__uitext;
    _T.runs_made += 1;
    var _codes = _T.codes;
    var _nc = font_utf8_codes(_str, _codes);
    var _run = { str: _str, size: _size, max_w: _max_w, n: 0, gl: [], gx: [], gline: [], gcol: [], lines: 1,
        line_w: [0], line_start: [0], w: 0, h: font_line_h(_size), last_used: 0, key: "" };
    var _space = font_space(_size);
    var _sp = font_spacing(_size);
    var _tags = _T.tag_stack;
    var _depth = 0;
    var _col = UI_TEXT_DEFAULT;
    var _pen = 0;              // x of the next glyph on the current line
    var _ink = 0;              // line width so far (no trailing spaces / spacing)
    var _line = 0;
    var _word_start = -1;      // first glyph index of the current word on this line (-1 = none since the last space)
    var _brk_ink = 0;          // line width before the last space (where a wrap would cut)
    var _brk_ok = false;       // a space exists on this line before the current word
    var _i = 0;
    while (_i < _nc) {
        var _c = _codes[_i];
        // ---- tags ([[ escape, [c=...], [/c]) ----
        if (_c == 91) {
            if (_i + 1 < _nc && _codes[_i + 1] == 91) { _i += 1; }          // "[[" -> literal "["
            else {
                var _close = -1;
                for (var _j = _i + 1; _j < _nc && _j < _i + 24; _j++) if (_codes[_j] == 93) { _close = _j; break; }
                if (_close > 0) {
                    var _tag = ui_text__slice(_codes, _i + 1, _close);
                    if (_tag == "/c") {
                        if (_depth > 0) { _depth -= 1; _col = (_depth > 0) ? _tags[_depth - 1] : UI_TEXT_DEFAULT; }
                        _i = _close + 1;
                        continue;
                    }
                    if (string_copy(_tag, 1, 2) == "c=") {
                        var _cv = ui_text_colour_of(string_delete(_tag, 1, 2));
                        if (_depth < UI_TEXT_TAGS) { _tags[@ _depth] = _cv; _depth += 1; }
                        _col = _cv;
                        _i = _close + 1;
                        continue;
                    }
                }
            }
        }
        // ---- line breaks ----
        if (_c == 10) {
            _run.line_w[_line] = _ink;
            _line += 1;
            _run.line_w[_line] = 0;
            _run.line_start[_line] = _run.n;
            _pen = 0; _ink = 0; _word_start = -1; _brk_ok = false;
            _i += 1;
            continue;
        }
        if (_c == 13) { _i += 1; continue; }
        if (_c == 32 || _c == 9) {
            if (_pen > 0) { _brk_ink = _ink; _brk_ok = true; }
            _pen += _space;
            _word_start = -1;
            _i += 1;
            continue;
        }
        // ---- a glyph ----
        var _g = font_glyph_or_fallback(_size, _c);
        var _adv = font_glyph_adv(_size, _g);
        var _gw = _adv - _sp;
        if (_word_start < 0) _word_start = _run.n;
        if (_max_w > 0 && _pen > 0 && _pen + _gw > _max_w) {
            if (_brk_ok && _word_start > _run.line_start[_line]) {
                // move the current word to a new line
                // the word's first glyph may be the one being placed now (not stored yet): then the shift is the pen
                var _shift = (_word_start < _run.n) ? _run.gx[_word_start] : _pen;
                _run.line_w[_line] = _brk_ink;
                _line += 1;
                _run.line_start[_line] = _word_start;
                for (var _k = _word_start; _k < _run.n; _k++) {
                    _run.gx[_k] -= _shift;
                    _run.gline[_k] = _line;
                }
                _pen -= _shift;
                _ink = (_run.n > _word_start) ? _pen - _sp : 0;
            } else {
                // a word longer than the line (or no space yet): break between characters
                _run.line_w[_line] = _ink;
                _line += 1;
                _run.line_start[_line] = _run.n;
                _pen = 0; _ink = 0;
                _word_start = _run.n;
            }
            _brk_ok = false;
        }
        var _n = _run.n;
        _run.gl[_n] = _g;
        _run.gx[_n] = _pen;
        _run.gline[_n] = _line;
        _run.gcol[_n] = _col;
        _run.n = _n + 1;
        _pen += _adv;
        _ink = _pen - _sp;
        _i += 1;
    }
    _run.line_w[_line] = _ink;
    _run.lines = _line + 1;
    var _w = 0;
    for (var _l = 0; _l < _run.lines; _l++) {
        if (_l >= array_length(_run.line_start)) _run.line_start[_l] = _run.n;
        _w = max(_w, _run.line_w[_l]);
    }
    _run.w = _w;
    _run.h = _run.lines * font_line_h(_size);
    return _run;
}

/// Characters [a, b) of a code array as a string (tags only: short, parse time).
function ui_text__slice(_codes, _a, _b) {
    var _s = "";
    for (var _i = _a; _i < _b; _i++) _s += chr(_codes[_i]);
    return _s;
}

/// @function ui_text_colour_of(spec)
/// @description "#rrggbb" or a theme colour token -> GameMaker colour (unknown token: theme text colour + WARN once).
/// @returns {Real}
function ui_text_colour_of(_spec) {
    if (string_length(_spec) == 7 && string_char_at(_spec, 1) == "#") {
        var _v = 0;
        var _hex = string_upper(string_delete(_spec, 1, 1));
        for (var _i = 1; _i <= 6; _i++) {
            var _d = string_pos(string_char_at(_hex, _i), "0123456789ABCDEF") - 1;
            if (_d < 0) { log_once("uitext_hex_" + _spec, LogLevel.WARN, "ui", "bad colour '" + _spec + "'"); return ui_theme_colour("text"); }
            _v = _v * 16 + _d;
        }
        return make_colour_rgb((_v >> 16) & 255, (_v >> 8) & 255, _v & 255);
    }
    return ui_theme_colour(_spec);
}

/// @function ui_text_measure_w(str, size, [max_w])
/// @returns {Real} Width of the widest line (cached run)
function ui_text_measure_w(_str, _size, _max_w = 0) {
    return ui_text_run(_str, _size, _max_w).w;
}

/// @function ui_text_measure_h(str, size, [max_w])
/// @returns {Real} lines × line height (an empty string is one line)
function ui_text_measure_h(_str, _size, _max_w = 0) {
    return ui_text_run(_str, _size, _max_w).h;
}

/// @function ui_text_draw_run(run, x, y, colour, [alpha], [halign], [box_w], [fx], [fx_colour])
/// @description Draws a run with its first line's top at y. halign 0 left / 0.5 centre / 1 right inside box_w
///              (box_w <= 0: the run's own width). fx UiFx.SHADOW (+1,+1) or OUTLINE (4 neighbours) in fx_colour.
///              Restores nothing because it changes no draw state (bitmap backend); the ttf backend restores the font,
///              colour and alpha it sets. No allocation.
function ui_text_draw_run(_run, _x, _y, _col, _alpha = 1, _ha = 0, _box_w = 0, _fx = UiFx.NONE, _fxcol = c_black) {
    if (_run == undefined || _run.n == 0) return;
    font_refresh_parts();
    var _ttf = (font_backend() == "ttf");
    var _f0, _c0, _a0;
    if (_ttf) { _f0 = draw_get_font(); _c0 = draw_get_colour(); _a0 = draw_get_alpha(); }
    var _bw = (_box_w > 0) ? _box_w : _run.w;
    _x = floor(_x);
    _y = floor(_y);
    if (_fx == UiFx.SHADOW) ui_text__pass(_run, _x + 1, _y + 1, _fxcol, _alpha, _ha, _bw, true);
    else if (_fx == UiFx.OUTLINE) {
        ui_text__pass(_run, _x - 1, _y, _fxcol, _alpha, _ha, _bw, true);
        ui_text__pass(_run, _x + 1, _y, _fxcol, _alpha, _ha, _bw, true);
        ui_text__pass(_run, _x, _y - 1, _fxcol, _alpha, _ha, _bw, true);
        ui_text__pass(_run, _x, _y + 1, _fxcol, _alpha, _ha, _bw, true);
    }
    ui_text__pass(_run, _x, _y, _col, _alpha, _ha, _bw, false);
    if (_ttf) { draw_set_font(_f0); draw_set_colour(_c0); draw_set_alpha(_a0); }
}

/// One coloured pass over every glyph (flat = ignore tag colours: shadow / outline passes).
function ui_text__pass(_run, _x, _y, _col, _alpha, _ha, _bw, _flat) {
    var _size = _run.size;
    var _lh = font_line_h(_size);
    var _asc = font_ascent(_size);
    var _gl = _run.gl, _gx = _run.gx, _gc = _run.gcol;
    var _T = global.__uitext;
    for (var _l = 0; _l < _run.lines; _l++) {
        var _s = _run.line_start[_l];
        var _e = (_l + 1 < _run.lines) ? _run.line_start[_l + 1] : _run.n;
        if (_e <= _s) continue;
        var _ox = _x + floor((_bw - _run.line_w[_l]) * _ha);
        var _by = _y + _l * _lh + _asc;
        for (var _i = _s; _i < _e; _i++) {
            var _c = (_flat || _gc[_i] == UI_TEXT_DEFAULT) ? _col : _gc[_i];
            font_draw_glyph(_size, _gl[_i], _ox + _gx[_i], _by, _c, _alpha);
        }
        _T.glyphs_frame += _e - _s;
    }
}

/// @function ui_text_draw(x, y, str, size, colour, [halign], [max_w], [fx])
/// @description Immediate helper (cached run; builds the cache key string, so not for hot per-frame loops).
function ui_text_draw(_x, _y, _str, _size, _col, _ha = 0, _max_w = 0, _fx = UiFx.NONE) {
    var _r = ui_text_run(_str, _size, _max_w);
    ui_text_draw_run(_r, _x - _r.w * _ha, _y, _col, 1, _ha, _r.w, _fx, ui_theme_colour("shadow"));
}

// =====================================================================================
// Number caches (HUD): one run per value, rebuilt only when the value changes
// =====================================================================================

/// @function ui_text_num_create(size, [suffix])
/// @returns {Struct} {a, b, run, size, suffix}
function ui_text_num_create(_size, _suffix = "") {
    return { a: undefined, b: undefined, run: undefined, size: _size, suffix: _suffix, builds: 0 };
}

/// @function ui_text_num_set(nc, value)
/// @description "value<suffix>"; rebuilds only when floor(value) changed. Returns the run.
/// @returns {Struct} The run
function ui_text_num_set(_nc, _v) {
    _v = floor(_v);
    if (_nc.a != _v || _nc.b != undefined || _nc.run == undefined) {
        _nc.a = _v;
        _nc.b = undefined;
        _nc.run = ui_text_build(string(_v) + _nc.suffix, _nc.size, 0);
        _nc.builds += 1;
    }
    return _nc.run;
}

/// @function ui_text_num_set2(nc, a, b)
/// @description "a/b"; rebuilds only when either value changed. Returns the run.
/// @returns {Struct} The run
function ui_text_num_set2(_nc, _a, _b) {
    _a = floor(_a);
    _b = floor(_b);
    if (_nc.a != _a || _nc.b != _b || _nc.run == undefined) {
        _nc.a = _a;
        _nc.b = _b;
        _nc.run = ui_text_build(string(_a) + "/" + string(_b), _nc.size, 0);
        _nc.builds += 1;
    }
    return _nc.run;
}

/// @function ui_text_filter(str, size, max_chars)
/// @description Keeps only characters the font can draw (no tags: "[" is escaped by the caller if needed) and cuts
///              to max_chars code points. Used by text inputs (character-creation name).
/// @returns {String}
function ui_text_filter(_str, _size, _max) {
    var _codes = global.__uitext.codes;
    var _n = font_utf8_codes(_str, _codes);
    var _out = "";
    var _k = 0;
    for (var _i = 0; _i < _n && _k < _max; _i++) {
        var _c = _codes[_i];
        if (_c < 32 || !font_has_glyph(_size, _c)) continue;
        _out += chr(_c);
        _k += 1;
    }
    return _out;
}

/// @function ui_text_length(str)
/// @returns {Real} Code points in a string
function ui_text_length(_str) {
    return font_utf8_codes(_str, global.__uitext.codes);
}
