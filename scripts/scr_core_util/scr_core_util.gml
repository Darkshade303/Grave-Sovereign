// scr_core_util (IDE folder Core) — scalar maths, easing, grid, string, array, deep copy, id generator, object pool.
// Owner: Step 02. Dependency rule: util calls NOTHING else in the project (no log_, no rng_, no data_).
// Built-ins clamp(), lerp(), point_distance() and point_direction() are used directly; util adds what GML lacks.

/// Easing curves for util_ease(). Append only.
enum Ease {
    LINEAR,
    IN_QUAD, OUT_QUAD, IN_OUT_QUAD,
    IN_CUBIC, OUT_CUBIC, IN_OUT_CUBIC,
    IN_SINE, OUT_SINE, IN_OUT_SINE,
    IN_BACK, OUT_BACK, IN_OUT_BACK
}

/// @function util_init()
/// @description Creates util-owned globals (the project-wide id generator). Called first in obj_game Create.
function util_init() {
    global.idgen = util_idgen_create(1);   // TODO(step-06): register export/import with the save system
}

// =====================================================================================
// Scalar maths
// =====================================================================================

/// @function util_dist(x1, y1, x2, y2)
/// @param {Real} _x1 @param {Real} _y1 @param {Real} _x2 @param {Real} _y2
/// @returns {Real} Euclidean distance
function util_dist(_x1, _y1, _x2, _y2) {
    var _dx = _x2 - _x1;
    var _dy = _y2 - _y1;
    return sqrt(_dx * _dx + _dy * _dy);
}

/// @function util_dist_sq(x1, y1, x2, y2)
/// @returns {Real} Squared distance (no sqrt; use for range checks)
function util_dist_sq(_x1, _y1, _x2, _y2) {
    var _dx = _x2 - _x1;
    var _dy = _y2 - _y1;
    return _dx * _dx + _dy * _dy;
}

/// @function util_angle(x1, y1, x2, y2)
/// @returns {Real} Direction from point 1 to point 2 in degrees [0, 360), GameMaker convention (0 = right, 90 = up on screen)
function util_angle(_x1, _y1, _x2, _y2) {
    if (_x1 == _x2 && _y1 == _y2) return 0;
    return point_direction(_x1, _y1, _x2, _y2);
}

/// @function util_wrap(v, lo, hi)
/// @description Wraps v into [lo, hi) (hi exclusive). Works for negatives. Returns lo if the range is empty.
/// @returns {Real}
function util_wrap(_v, _lo, _hi) {
    var _range = _hi - _lo;
    if (_range <= 0) return _lo;
    var _r = (_v - _lo) - floor((_v - _lo) / _range) * _range;
    if (_r >= _range) _r -= _range;   // float edge
    return _lo + _r;
}

/// @function util_angle_diff(from, to)
/// @returns {Real} Shortest signed rotation from angle `from` to angle `to`, in degrees [-180, 180)
function util_angle_diff(_from, _to) {
    return util_wrap(_to - _from, -180, 180);
}

/// @function util_approach(v, target, step)
/// @description Moves v toward target by at most |step| without overshooting.
/// @returns {Real}
function util_approach(_v, _target, _step) {
    var _s = abs(_step);
    if (_v < _target) return min(_v + _s, _target);
    if (_v > _target) return max(_v - _s, _target);
    return _target;
}

/// @function util_inv_lerp(a, b, v)
/// @returns {Real} t such that lerp(a, b, t) == v; 0 if a == b
function util_inv_lerp(_a, _b, _v) {
    if (_a == _b) return 0;
    return (_v - _a) / (_b - _a);
}

/// @function util_remap(v, a1, b1, a2, b2)
/// @returns {Real} v mapped from range [a1, b1] to [a2, b2] (not clamped)
function util_remap(_v, _a1, _b1, _a2, _b2) {
    return lerp(_a2, _b2, util_inv_lerp(_a1, _b1, _v));
}

/// @function util_ease(type, t)
/// @param {Real} _type An Ease value
/// @param {Real} _t Progress; clamped to [0, 1]
/// @returns {Real} Eased value (BACK curves overshoot outside [0, 1] mid-way; endpoints are exactly 0 and 1)
function util_ease(_type, _t) {
    var _x = clamp(_t, 0, 1);
    var _c1 = 1.70158;
    var _c2 = _c1 * 1.525;
    var _c3 = _c1 + 1;
    var _u;
    switch (_type) {
        case Ease.IN_QUAD:      return _x * _x;
        case Ease.OUT_QUAD:     _u = 1 - _x; return 1 - _u * _u;
        case Ease.IN_OUT_QUAD:
            if (_x < 0.5) return 2 * _x * _x;
            _u = -2 * _x + 2; return 1 - _u * _u / 2;
        case Ease.IN_CUBIC:     return _x * _x * _x;
        case Ease.OUT_CUBIC:    _u = 1 - _x; return 1 - _u * _u * _u;
        case Ease.IN_OUT_CUBIC:
            if (_x < 0.5) return 4 * _x * _x * _x;
            _u = -2 * _x + 2; return 1 - _u * _u * _u / 2;
        case Ease.IN_SINE:      return 1 - cos(_x * pi / 2);
        case Ease.OUT_SINE:     return sin(_x * pi / 2);
        case Ease.IN_OUT_SINE:  return -(cos(pi * _x) - 1) / 2;
        case Ease.IN_BACK:      return _c3 * _x * _x * _x - _c1 * _x * _x;
        case Ease.OUT_BACK:
            _u = _x - 1; return 1 + _c3 * _u * _u * _u + _c1 * _u * _u;
        case Ease.IN_OUT_BACK:
            if (_x < 0.5) {
                _u = 2 * _x;
                return (_u * _u * ((_c2 + 1) * _u - _c2)) / 2;
            }
            _u = 2 * _x - 2;
            return (_u * _u * ((_c2 + 1) * _u + _c2) + 2) / 2;
    }
    return _x;   // Ease.LINEAR and unknown values
}

// =====================================================================================
// Grid helpers (floor-based: correct for negative coordinates; `div` would truncate toward zero)
// =====================================================================================

/// @function util_idx(gx, gy, w)
/// @returns {Real} Row-major index gy * w + gx
function util_idx(_gx, _gy, _w) {
    return _gy * _w + _gx;
}

/// @function util_idx_x(i, w)
/// @returns {Real} Column of row-major index i (i >= 0); 0 if w <= 0
function util_idx_x(_i, _w) {
    if (_w <= 0) return 0;
    return _i - floor(_i / _w) * _w;
}

/// @function util_idx_y(i, w)
/// @returns {Real} Row of row-major index i; 0 if w <= 0
function util_idx_y(_i, _w) {
    if (_w <= 0) return 0;
    return floor(_i / _w);
}

/// @function util_px_to_tile(px)
/// @returns {Real} Tile coordinate containing world pixel px (floor; -1 px -> tile -1)
function util_px_to_tile(_px) {
    return floor(_px / TILE);
}

/// @function util_tile_to_chunk(t)
/// @returns {Real} Chunk coordinate containing tile t (floor; tile -1 -> chunk -1)
function util_tile_to_chunk(_t) {
    return floor(_t / CHUNK_TILES);
}

/// @function util_tile_in_chunk(t)
/// @returns {Real} Tile position inside its chunk, always 0..CHUNK_TILES-1 (tile -1 -> 31)
function util_tile_in_chunk(_t) {
    return _t - floor(_t / CHUNK_TILES) * CHUNK_TILES;
}

// =====================================================================================
// Strings
// =====================================================================================

/// @function util_str_is_id(s)
/// @description True if s matches ^[a-z][a-z0-9_]*$ (the content id rule).
/// @returns {Bool}
function util_str_is_id(_s) {
    if (!is_string(_s)) return false;
    var _n = string_length(_s);
    if (_n == 0) return false;
    for (var _i = 1; _i <= _n; _i++) {
        var _c = ord(string_char_at(_s, _i));
        var _lower = (_c >= 97 && _c <= 122);
        if (_i == 1) {
            if (!_lower) return false;
        } else if (!(_lower || (_c >= 48 && _c <= 57) || _c == 95)) {
            return false;
        }
    }
    return true;
}

/// @function util_str_starts(s, prefix)
/// @returns {Bool}
function util_str_starts(_s, _prefix) {
    var _n = string_length(_prefix);
    if (_n == 0) return true;
    return string_copy(_s, 1, _n) == _prefix;
}

/// @function util_str_ends(s, suffix)
/// @returns {Bool}
function util_str_ends(_s, _suffix) {
    var _n = string_length(_suffix);
    var _len = string_length(_s);
    if (_n == 0) return true;
    if (_n > _len) return false;
    return string_copy(_s, _len - _n + 1, _n) == _suffix;
}

/// @function util_str_pad_left(s, width, ch)
/// @param {String} _s @param {Real} _width @param {String} _ch Single pad character
/// @returns {String} s left-padded with ch to at least width characters
function util_str_pad_left(_s, _width, _ch) {
    var _str = string(_s);
    var _missing = _width - string_length(_str);
    if (_missing <= 0) return _str;
    return string_repeat(_ch, _missing) + _str;
}

/// @function util_str_join(arr, sep)
/// @returns {String} Elements converted with string() and joined by sep ("" for an empty array)
function util_str_join(_arr, _sep) {
    var _n = array_length(_arr);
    if (_n == 0) return "";
    var _out = string(_arr[0]);
    for (var _i = 1; _i < _n; _i++) _out += _sep + string(_arr[_i]);
    return _out;
}

// =====================================================================================
// Arrays
// =====================================================================================

/// @function util_array_swap_remove(arr, i)
/// @description O(1) removal: moves the last element into slot i. Order is NOT preserved.
/// @returns {Any} The removed value, or undefined if i is out of range
function util_array_swap_remove(_arr, _i) {
    var _n = array_length(_arr);
    if (_i < 0 || _i >= _n) return undefined;
    var _val = _arr[_i];
    var _last = array_pop(_arr);
    if (_i < _n - 1) _arr[@ _i] = _last;
    return _val;
}

/// @function util_array_lower_bound(arr, value)
/// @description Binary search in an ascending numeric array.
/// @returns {Real} First index whose element is >= value (array_length if none; 0 for an empty array)
function util_array_lower_bound(_arr, _value) {
    var _lo = 0;
    var _hi = array_length(_arr);
    while (_lo < _hi) {
        var _mid = (_lo + _hi) div 2;
        if (_arr[_mid] < _value) _lo = _mid + 1; else _hi = _mid;
    }
    return _lo;
}

/// @function util_deep_copy(v)
/// @description Independent copy of nested arrays/structs. Methods, numbers, strings, bools are returned as-is.
/// @returns {Any}
function util_deep_copy(_v) {
    if (is_method(_v)) return _v;
    if (is_array(_v)) {
        var _n = array_length(_v);
        var _out = array_create(_n);
        for (var _i = 0; _i < _n; _i++) _out[_i] = util_deep_copy(_v[_i]);
        return _out;
    }
    if (is_struct(_v)) {
        var _names = variable_struct_get_names(_v);
        var _res = {};
        var _k = array_length(_names);
        for (var _j = 0; _j < _k; _j++) {
            var _key = _names[_j];
            _res[$ _key] = util_deep_copy(_v[$ _key]);
        }
        return _res;
    }
    return _v;
}

/// @function util_struct_copy(s)
/// @description Shallow copy of a struct (top-level fields only). Non-structs are returned as-is.
/// @returns {Any}
function util_struct_copy(_s) {
    if (!is_struct(_s)) return _s;
    var _names = variable_struct_get_names(_s);
    var _res = {};
    var _k = array_length(_names);
    for (var _j = 0; _j < _k; _j++) {
        var _key = _names[_j];
        _res[$ _key] = _s[$ _key];
    }
    return _res;
}

// =====================================================================================
// Monotonic id generator (never reuses an id, including across export/import)
// =====================================================================================

/// @function util_idgen_create(first)
/// @param {Real} _first First id handed out (>= 1)
/// @returns {Struct} Generator {next_id}
function util_idgen_create(_first = 1) {
    return { next_id: max(1, floor(_first)) };
}

/// @function util_idgen_next(gen)
/// @returns {Real} A new id, strictly greater than every id this generator has handed out
function util_idgen_next(_gen) {
    var _out = _gen.next_id;
    _gen.next_id = _out + 1;
    return _out;
}

/// @function util_idgen_export(gen)
/// @returns {Struct} JSON-safe state {next_id}
function util_idgen_export(_gen) {
    return { next_id: _gen.next_id };
}

/// @function util_idgen_import(gen, data)
/// @description Restores state. Never moves backwards: next_id = max(current, saved), so ids are never reused.
/// @returns {Bool} False if data is malformed (generator unchanged)
function util_idgen_import(_gen, _data) {
    if (!is_struct(_data)) return false;
    var _n = _data[$ "next_id"];
    if (!is_numeric(_n)) return false;
    _gen.next_id = max(_gen.next_id, floor(_n), 1);
    return true;
}

// =====================================================================================
// Object pool (structs). Counters: created, in_use, free (array length), peak.
// =====================================================================================

/// @function util_pool_create(factory, [reset])
/// @param {Function} _factory Returns a new struct
/// @param {Function} _reset Optional; called with the item on release
/// @returns {Struct} Pool
function util_pool_create(_factory, _reset = undefined) {
    return {
        factory: _factory,
        reset: _reset,
        free_items: [],
        created: 0,
        in_use: 0,
        peak: 0
    };
}

/// @function util_pool_acquire(pool)
/// @returns {Struct} A free item (reused when possible, else created)
function util_pool_acquire(_pool) {
    var _item;
    if (array_length(_pool.free_items) > 0) {
        _item = array_pop(_pool.free_items);
    } else {
        _item = _pool.factory();
        _pool.created += 1;
    }
    _item.__pool_live = true;
    _pool.in_use += 1;
    if (_pool.in_use > _pool.peak) _pool.peak = _pool.in_use;
    return _item;
}

/// @function util_pool_release(pool, item)
/// @returns {Bool} False if item is not a live item of a pool (double release is ignored)
function util_pool_release(_pool, _item) {
    if (!is_struct(_item) || !(_item[$ "__pool_live"] ?? false)) return false;
    _item.__pool_live = false;
    if (_pool.reset != undefined) _pool.reset(_item);
    array_push(_pool.free_items, _item);
    _pool.in_use -= 1;
    return true;
}

/// @function util_pool_free_count(pool)
/// @returns {Real} Items waiting in the free list (= created - in_use)
function util_pool_free_count(_pool) {
    return array_length(_pool.free_items);
}
