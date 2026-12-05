// scr_core_rng (IDE folder Core) — deterministic 32-bit RNG streams (xoshiro128**), stateless hashes.
// Owner: Step 02. Dependency rule: may call util_, log_, assert_ only.
// NEVER call random(), irandom(), random_range(), choose(), randomise() etc. anywhere in project code.
// Bit-exact Python mirror: tools/core_ref.py. Algorithms documented in docs/systems/core.md ("RNG and hashes").
//
// GML numbers are doubles; bitwise operators work on 64-bit integers. Every result is masked with RNG_M32,
// and 32x32-bit products are built from 16-bit limbs (rng_mul32) so no intermediate exceeds 2^48.

#macro RNG_M32        4294967295   // 0xFFFFFFFF (decimal: avoids any signed-32-bit hex literal parsing)
#macro RNG_2POW32     4294967296
#macro RNG_GOLDEN     2654435769   // 0x9E3779B9
#macro RNG_HASH_YADD  2246822507   // 0x85EBCA6B
#macro RNG_FNV_OFFSET 2166136261   // 0x811C9DC5
#macro RNG_FNV_PRIME  16777619     // 0x01000193

/// @function rng_init(master_seed)
/// @description Creates the named streams (world, loot, combat, ai, sim, quest, cosmetic) and seeds them.
///              balance rng.master_seed is only the pre-game default: Step 06's new-game hook calls rng_seed_all(world_seed).
function rng_init(_master) {
    global.rng_stream_names = ["world", "loot", "combat", "ai", "sim", "quest", "cosmetic", "raise"];
    global.rng = {};
    var _n = array_length(global.rng_stream_names);
    for (var _i = 0; _i < _n; _i++) {
        var _name = global.rng_stream_names[_i];
        global.rng[$ _name] = rng_stream_create(_name, 0);
    }
    rng_seed_all(_master);
}

/// @function rng_seed_all(master)
/// @description Re-derives every stream from master + stream name and clears gaussian caches.
function rng_seed_all(_master) {
    global.rng_master_seed = floor(is_numeric(_master) ? _master : 0) & RNG_M32;
    var _n = array_length(global.rng_stream_names);
    for (var _i = 0; _i < _n; _i++) {
        rng_stream_seed(global.rng[$ global.rng_stream_names[_i]], global.rng_master_seed);
    }
}

/// @function rng_get(name)
/// @returns {Struct} The named global stream (asserts and returns the cosmetic stream if unknown)
function rng_get(_name) {
    var _r = global.rng[$ _name];
    if (_r == undefined) {
        assert_fail("rng_get: unknown stream '" + string(_name) + "'");
        return global.rng.cosmetic;
    }
    return _r;
}

/// @function rng_stream_create(name, master)
/// @description Creates an independent stream (used for the globals, and by tests/tools for private streams).
/// @returns {Struct} {name, s0, s1, s2, s3, gauss_has, gauss_val}
function rng_stream_create(_name, _master) {
    var _r = { name: _name, s0: 1, s1: 0, s2: 0, s3: 0, gauss_has: false, gauss_val: 0 };
    rng_stream_seed(_r, _master);
    return _r;
}

/// @function rng_stream_seed(stream, master)
/// @description Documented seeding: sm = (master & M32) ^ fnv1a(name); 4x { sm += 0x9E3779B9; s[i] = fmix32(sm) };
///              all-zero state -> s0 = 1. Clears the gaussian cache.
function rng_stream_seed(_r, _master) {
    var _sm = (floor(_master) & RNG_M32) ^ rng_string_hash(_r.name);
    _sm = (_sm + RNG_GOLDEN) & RNG_M32; _r.s0 = rng_fmix32(_sm);
    _sm = (_sm + RNG_GOLDEN) & RNG_M32; _r.s1 = rng_fmix32(_sm);
    _sm = (_sm + RNG_GOLDEN) & RNG_M32; _r.s2 = rng_fmix32(_sm);
    _sm = (_sm + RNG_GOLDEN) & RNG_M32; _r.s3 = rng_fmix32(_sm);
    if (_r.s0 == 0 && _r.s1 == 0 && _r.s2 == 0 && _r.s3 == 0) _r.s0 = 1;
    _r.gauss_has = false;
    _r.gauss_val = 0;
}

/// @function rng_next(stream)
/// @description xoshiro128** 1.1 step. No allocation.
/// @returns {Real} Uniform integer in [0, 2^32)
function rng_next(_r) {
    var _s0 = _r.s0;
    var _s1 = _r.s1;
    var _s2 = _r.s2;
    var _s3 = _r.s3;
    var _m = (_s1 * 5) & RNG_M32;
    _m = ((_m << 7) | (_m >> 25)) & RNG_M32;
    var _result = (_m * 9) & RNG_M32;
    var _t = (_s1 << 9) & RNG_M32;
    _s2 = _s2 ^ _s0;
    _s3 = _s3 ^ _s1;
    _s1 = _s1 ^ _s2;
    _s0 = _s0 ^ _s3;
    _s2 = _s2 ^ _t;
    _s3 = ((_s3 << 11) | (_s3 >> 21)) & RNG_M32;
    _r.s0 = _s0;
    _r.s1 = _s1;
    _r.s2 = _s2;
    _r.s3 = _s3;
    return _result;
}

/// @function rng_real01(stream)
/// @returns {Real} Uniform real in [0, 1) (1 is never returned)
function rng_real01(_r) {
    return rng_next(_r) / RNG_2POW32;
}

/// @function rng_int(stream, lo, hi)
/// @description Uniform integer in [lo, hi], BOTH ends inclusive. Arguments are floored; if hi < lo they are swapped.
/// @returns {Real}
function rng_int(_r, _lo, _hi) {
    var _a = floor(_lo);
    var _b = floor(_hi);
    if (_b < _a) { var _tmp = _a; _a = _b; _b = _tmp; }
    return _a + floor((rng_next(_r) / RNG_2POW32) * (_b - _a + 1));
}

/// @function rng_range(stream, lo, hi)
/// @description Uniform real in [lo, hi): lo inclusive, hi exclusive.
/// @returns {Real}
function rng_range(_r, _lo, _hi) {
    return _lo + (rng_next(_r) / RNG_2POW32) * (_hi - _lo);
}

/// @function rng_chance(stream, p)
/// @description True with probability p. p <= 0 is never, p >= 1 is always. Always consumes one draw.
/// @returns {Bool}
function rng_chance(_r, _p) {
    return (rng_next(_r) / RNG_2POW32) < _p;
}

/// @function rng_pick(stream, arr)
/// @returns {Any} A uniformly chosen element, or undefined for an empty array (no draw consumed)
function rng_pick(_r, _arr) {
    var _n = array_length(_arr);
    if (_n == 0) return undefined;
    return _arr[floor((rng_next(_r) / RNG_2POW32) * _n)];
}

/// @function rng_pick_weighted(stream, weights)
/// @description Index chosen with probability weight/total. Negative weights count as 0. No allocation.
/// @param {Array<Real>} _weights
/// @returns {Real} Index, or -1 if the total weight is <= 0 (no draw consumed)
function rng_pick_weighted(_r, _weights) {
    var _n = array_length(_weights);
    var _total = 0;
    for (var _i = 0; _i < _n; _i++) _total += max(0, _weights[_i]);
    if (_total <= 0) return -1;
    var _roll = (rng_next(_r) / RNG_2POW32) * _total;
    var _last = -1;
    for (var _j = 0; _j < _n; _j++) {
        var _w = _weights[_j];
        if (_w <= 0) continue;
        _last = _j;
        if (_roll < _w) return _j;
        _roll -= _w;
    }
    return _last;   // float rounding fallback: last positive weight
}

/// @function rng_pick_weighted_by(stream, rows, key)
/// @description Like rng_pick_weighted, reading each weight from rows[i][$ key] (missing/non-numeric = 0). No allocation.
/// @returns {Real} Index, or -1
function rng_pick_weighted_by(_r, _rows, _key) {
    var _n = array_length(_rows);
    var _total = 0;
    for (var _i = 0; _i < _n; _i++) {
        var _v = _rows[_i][$ _key];
        if (is_numeric(_v) && _v > 0) _total += _v;
    }
    if (_total <= 0) return -1;
    var _roll = (rng_next(_r) / RNG_2POW32) * _total;
    var _last = -1;
    for (var _j = 0; _j < _n; _j++) {
        var _w = _rows[_j][$ _key];
        if (!is_numeric(_w) || _w <= 0) continue;
        _last = _j;
        if (_roll < _w) return _j;
        _roll -= _w;
    }
    return _last;
}

/// @function rng_shuffle(stream, arr)
/// @description In-place Fisher-Yates shuffle. Returns the same array.
/// @returns {Array}
function rng_shuffle(_r, _arr) {
    for (var _i = array_length(_arr) - 1; _i > 0; _i--) {
        var _j = floor((rng_next(_r) / RNG_2POW32) * (_i + 1));
        var _tmp = _arr[_i];
        _arr[@ _i] = _arr[_j];
        _arr[@ _j] = _tmp;
    }
    return _arr;
}

/// @function rng_gauss(stream, mean, sd)
/// @description Normal distribution (Box-Muller; the second value is cached in the stream state).
/// @returns {Real}
function rng_gauss(_r, _mean = 0, _sd = 1) {
    if (_r.gauss_has) {
        _r.gauss_has = false;
        return _mean + _sd * _r.gauss_val;
    }
    var _u1 = 1 - rng_next(_r) / RNG_2POW32;   // (0, 1]
    var _u2 = rng_next(_r) / RNG_2POW32;       // [0, 1)
    var _mag = sqrt(-2 * ln(_u1));
    var _ang = 2 * pi * _u2;
    _r.gauss_val = _mag * sin(_ang);
    _r.gauss_has = true;
    return _mean + _sd * _mag * cos(_ang);
}

/// @function rng_state_get(stream)
/// @returns {Array<Real>} JSON-safe state [s0, s1, s2, s3, gauss_has (0/1), gauss_val]
function rng_state_get(_r) {
    return [real(_r.s0), real(_r.s1), real(_r.s2), real(_r.s3), _r.gauss_has ? 1 : 0, _r.gauss_val];
}

/// @function rng_state_set(stream, state)
/// @description Restores a state from rng_state_get. Malformed input leaves the stream unchanged.
/// @returns {Bool}
function rng_state_set(_r, _st) {
    if (!is_array(_st) || array_length(_st) < 6) {
        log_warn("rng", "rng_state_set: malformed state for stream " + string(_r.name));
        return false;
    }
    for (var _i = 0; _i < 6; _i++) {
        if (!is_numeric(_st[_i])) {
            log_warn("rng", "rng_state_set: non-numeric state for stream " + string(_r.name));
            return false;
        }
    }
    var _a = floor(_st[0]) & RNG_M32;
    var _b = floor(_st[1]) & RNG_M32;
    var _c = floor(_st[2]) & RNG_M32;
    var _d = floor(_st[3]) & RNG_M32;
    if (_a == 0 && _b == 0 && _c == 0 && _d == 0) _a = 1;
    _r.s0 = _a; _r.s1 = _b; _r.s2 = _c; _r.s3 = _d;
    _r.gauss_has = (_st[4] != 0);
    _r.gauss_val = _st[5];
    return true;
}

/// @function rng_export_all()
/// @returns {Struct} JSON-safe {master_seed, streams: {name: state}} (saved by save module core_rng, Step 06)
function rng_export_all() {
    var _streams = {};
    var _n = array_length(global.rng_stream_names);
    for (var _i = 0; _i < _n; _i++) {
        var _name = global.rng_stream_names[_i];
        _streams[$ _name] = rng_state_get(global.rng[$ _name]);
    }
    return { master_seed: real(global.rng_master_seed), streams: _streams };
}

/// @function rng_import_all(data)
/// @description Restores the master seed and every stream present in data; missing streams are re-seeded and warned.
/// @returns {Bool}
function rng_import_all(_data) {
    if (!is_struct(_data) || !is_numeric(_data[$ "master_seed"]) || !is_struct(_data[$ "streams"])) {
        log_warn("rng", "rng_import_all: malformed data");
        return false;
    }
    rng_seed_all(_data.master_seed);
    var _ok = true;
    var _n = array_length(global.rng_stream_names);
    for (var _i = 0; _i < _n; _i++) {
        var _name = global.rng_stream_names[_i];
        var _st = _data.streams[$ _name];
        if (_st == undefined) {
            log_warn("rng", "rng_import_all: stream '" + _name + "' missing, re-seeded from master");
            _ok = false;
        } else if (!rng_state_set(global.rng[$ _name], _st)) {
            _ok = false;
        }
    }
    return _ok;
}

// =====================================================================================
// Stateless hashes (documented exactly in docs/systems/core.md; mirrored in tools/core_ref.py)
// =====================================================================================

/// @function rng_mul32(a, b)
/// @description (a * b) mod 2^32 for 32-bit unsigned a, b, via 16-bit limbs (each partial product < 2^48).
/// @returns {Real}
function rng_mul32(_a, _b) {
    var _lo = _a * (_b & 0xFFFF);
    var _hi = ((_a * ((_b >> 16) & 0xFFFF)) & 0xFFFF) << 16;
    return (_lo + _hi) & RNG_M32;
}

/// @function rng_fmix32(h)
/// @description MurmurHash3 finaliser: h ^= h>>16; h *= 0x85EBCA6B; h ^= h>>13; h *= 0xC2B2AE35; h ^= h>>16 (all mod 2^32).
/// @returns {Real}
function rng_fmix32(_h) {
    var _x = _h & RNG_M32;
    _x = _x ^ (_x >> 16);
    _x = rng_mul32(_x, 2246822507);   // 0x85EBCA6B
    _x = _x ^ (_x >> 13);
    _x = rng_mul32(_x, 3266489909);   // 0xC2B2AE35
    _x = _x ^ (_x >> 16);
    return _x;
}

/// @function rng_hash(x, y, salt)
/// @description Stateless 32-bit hash of integers (arguments are floored; negatives use their low 32 bits):
///   h = fmix32((salt & M) ^ 0x9E3779B9); h = fmix32(h ^ (x & M)); h = fmix32(((h + 0x85EBCA6B) & M) ^ (y & M))
/// @returns {Real} Integer in [0, 2^32)
function rng_hash(_x, _y, _salt) {
    var _h = rng_fmix32((floor(_salt) & RNG_M32) ^ RNG_GOLDEN);
    _h = rng_fmix32(_h ^ (floor(_x) & RNG_M32));
    _h = rng_fmix32(((_h + RNG_HASH_YADD) & RNG_M32) ^ (floor(_y) & RNG_M32));
    return _h;
}

/// @function rng_hash01(x, y, salt)
/// @returns {Real} rng_hash(x, y, salt) / 2^32, in [0, 1)
function rng_hash01(_x, _y, _salt) {
    return rng_hash(_x, _y, _salt) / RNG_2POW32;
}

/// @function rng_string_hash(str)
/// @description FNV-1a 32-bit over the UTF-8 bytes: h = 0x811C9DC5; for each byte b: h = ((h ^ b) * 0x01000193) mod 2^32.
/// @returns {Real} Integer in [0, 2^32)
function rng_string_hash(_str) {
    var _s = string(_str);
    var _h = RNG_FNV_OFFSET;
    var _n = string_byte_length(_s);
    for (var _i = 1; _i <= _n; _i++) {
        _h = rng_mul32(_h ^ string_byte_at(_s, _i), RNG_FNV_PRIME);
    }
    return _h;
}
