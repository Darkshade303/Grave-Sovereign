/// scr_items_affix (IDE folder Items) — Step 30 affix rolling. Every roll takes an RNG stream (a name from global.rng
/// or a private stream struct from rng_stream_create), never random(). Docs: docs/systems/items.md.

/// @function item_stream(stream)
/// @param {String|Struct} _stream Stream name, a stream struct, or undefined (balance items.default_stream)
/// @returns {Struct} The stream struct
function item_stream(_stream = undefined) {
    if (is_struct(_stream)) return _stream;
    return rng_get(is_string(_stream) ? _stream : data_bal("items.default_stream", "loot"));
}

/// @function item_stat_step(stat)
/// @param {String} _stat Stat id
/// @returns {Real} Rounding step of the stat: 1 (whole numbers), 0.1 (rates) or 0.01 (fractions)
function item_stat_step(_stat) {
    var _ix = stats_index(_stat);
    if (_ix < 0) return 0.01;
    var _f = stats_registry().fmt[_ix];
    if (_f == "int") return 1;
    return (_f == "per_s" || _f == "dec1") ? 0.1 : 0.01;
}

/// @function item_round_stat(stat, value)
/// @param {String} _stat Stat id
/// @param {Real} _v Value
/// @returns {Real} The value rounded to the stat's precision
function item_round_stat(_stat, _v) {
    var _step = item_stat_step(_stat);
    return round(_v / _step) * _step;
}

/// @function item_affix_value(effect, u, ilvl, points)
/// @description Step 33: the magnitude comes from the budget, points x part x (1 +/- affix_spread) / stat cost.
/// @param {Struct} _e Affix effect {stat, op, part, sign}
/// @param {Real} _u Uniform draw 0..1
/// @param {Real} _ilvl Item level
/// @param {Real} _points Budget for the whole affix (item_affix_points)
/// @returns {Real} Rounded to the stat's precision, never zero (before quality)
function item_affix_value(_e, _u, _ilvl, _points) {
    var _cost = gear_stat_cost(_e.stat, _ilvl);
    if (_cost <= 0) return 0;
    var _spread = data_get(gear_cfg(), "affix_spread", 0.15);
    var _v = _points * _e.part * lerp(1 - _spread, 1 + _spread, _u) / _cost;
    return data_get(_e, "sign", 1) * item_round_min(_e.stat, _v);
}

/// @function item_affix_fits(affix, def, ilvl, rarity_order)
/// @param {Struct} _a Affix row
/// @param {Struct} _def Item row
/// @param {Real} _ilvl Item level
/// @param {Real} _order Rarity order of the item
/// @returns {Bool} True when the slot or type, the level and the minimum rarity allow it
function item_affix_fits(_a, _def, _ilvl, _order) {
    if (_ilvl < _a.ilvl_min || _ilvl > _a.ilvl_max) return false;
    if (_order < item_rarity(_a.rarity_min).order) return false;
    var _slots = _a[$ "slots"], _types = _a[$ "types"];
    if (is_array(_slots) && data_get(_def, "slot", "") != "" && array_contains(_slots, _def.slot)) return true;
    return is_array(_types) && array_contains(_types, _def.type);
}

/// Weighted pick of one fitting affix of a kind whose group is still free; undefined when there is none.
function item_affix__pick(_def, _ilvl, _order, _kind, _used, _r) {
    var _ids = data_ids("affixes");
    var _rows = [], _weights = [];
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _a = data_row("affixes", _ids[_i]);
        if (_a.kind != _kind || variable_struct_exists(_used, _a.group)) continue;
        if (!item_affix_fits(_a, _def, _ilvl, _order)) continue;
        array_push(_rows, _a);
        array_push(_weights, _a.weight);
    }
    var _k = rng_pick_weighted(_r, _weights);
    return (_k < 0) ? undefined : _rows[_k];
}

/// @function item_roll_affixes(def, ilvl, rarity, [stream])
/// @description Count from the rarity's affix_count, then alternating prefix / suffix (random start), never two of one
///              group. Fewer affixes only when the pool for this slot and level runs out. Non-gear and uniques: none.
/// @param {Struct} _def Item row
/// @param {Real} _ilvl Item level
/// @param {String} _rarity Rarity id
/// @param {String|Struct} _stream Stream name or struct (default items.default_stream)
/// @returns {Array<Struct>} [{id, rolls[]}] (rolls: one pre-quality value per effect)
function item_roll_affixes(_def, _ilvl, _rarity, _stream = undefined) {
    var _out = [];
    if (!item_is_gear(_def) || data_get(_def, "unique", false)) return _out;
    var _rar = item_rarity(_rarity);
    var _lo = _rar.affix_count.min, _hi = _rar.affix_count.max;
    if (_hi <= 0) return _out;
    var _r = item_stream(_stream);
    var _n = (_hi > _lo) ? rng_int(_r, _lo, _hi) : _lo;
    var _prefix = rng_chance(_r, 0.5);
    var _used = {};
    for (var _i = 0; _i < _n; _i++) {
        var _a = item_affix__pick(_def, _ilvl, _rar.order, _prefix ? "prefix" : "suffix", _used, _r);
        if (_a == undefined) _a = item_affix__pick(_def, _ilvl, _rar.order, _prefix ? "suffix" : "prefix", _used, _r);
        if (_a == undefined) break;
        _used[$ _a.group] = true;
        var _rolls = [];
        var _points = item_affix_points(_def, _ilvl, _rarity);
        for (var _e = 0; _e < array_length(_a.effects); _e++) array_push(_rolls, item_affix_value(_a.effects[_e], rng_real01(_r), _ilvl, _points));
        array_push(_out, { id: _a[$ "id"], rolls: _rolls });
        _prefix = !_prefix;
    }
    return _out;
}

/// @function item_roll_quality([stream])
/// @param {String|Struct} _stream Stream name or struct
/// @returns {String} A quality id weighted by balance items.quality.<q>.weight
function item_roll_quality(_stream = undefined) {
    var _q = item_quality_ids();
    var _w = [];
    for (var _i = 0; _i < array_length(_q); _i++) array_push(_w, data_bal("items.quality." + _q[_i] + ".weight", (_q[_i] == "normal") ? 1 : 0));
    var _k = rng_pick_weighted(item_stream(_stream), _w);
    return (_k < 0) ? "normal" : _q[_k];
}
