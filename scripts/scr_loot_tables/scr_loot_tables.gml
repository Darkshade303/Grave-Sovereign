/// scr_loot_tables (IDE folder Items) — Step 32 loot tables (prefix loot_): data/loot_tables.json, conditions, rarity,
/// luck, pity and once-per-world. A roll returns {gold, stacks[]}; delivery is scr_loot_world / scr_loot_containers.
/// Docs: docs/systems/loot.md, docs/schemas/loot_tables.md.

#macro LOOT_DEPTH_MAX 4

/// @function loot_tables_init()
/// @description Boot, after item_init.
function loot_tables_init() {
    data_register_type("loot_tables", ["data/loot_tables.json", "data/loot_tables_gear.json"], loot__validate_table);
    global.__loot_roll = { pity: {}, once: {}, force: "" };
}

function loot__validate_table(_row, _errs) {
    data_check(_row, "rolls", "struct", true, _errs);
    data_check(_row, "entries", "array", true, _errs);
    data_check(_row, "guaranteed", "array", false, _errs);
    data_check(_row, "ilvl", "struct", false, _errs);
    data_check(_row, "conditions", "struct", false, _errs);
}

/// @function loot_ctx([fields])
/// @description Roll context with defaults. rank: normal | elite | champion | boss.
/// @returns {Struct}
function loot_ctx(_f = undefined) {
    var _c = { level: 1, zone: "", biome: "", time: "day", season: "spring", weather: "clear", tags: [], rank: "normal",
               credit: "player", damage_type: "", luck: 0, stream: undefined, no_pity: false,
               no_once: false };       // no_once: NPC rolls never take a once-per-world item
    if (is_struct(_f)) {
        var _n = variable_struct_get_names(_f);
        for (var _i = 0; _i < array_length(_n); _i++) _c[$ _n[_i]] = _f[$ _n[_i]];
    }
    return _c;
}

/// @function loot_conditions_ok(conditions, ctx)
/// @returns {Bool} True when every present condition matches
function loot_conditions_ok(_c, _ctx) {
    if (!is_struct(_c)) return true;
    var _lv = _c[$ "level"];
    if (is_struct(_lv) && (_ctx.level < data_get(_lv, "min", 1) || _ctx.level > data_get(_lv, "max", 100))) return false;
    static _lists = ["zones", "zone", "biomes", "biome", "time", "time", "seasons", "season", "weather", "weather",
                     "rank", "rank", "credit", "credit", "damage_types", "damage_type"];
    for (var _i = 0; _i < array_length(_lists); _i += 2) {
        var _list = _c[$ _lists[_i]];
        if (is_array(_list) && !array_contains(_list, _ctx[$ _lists[_i + 1]])) return false;
    }
    var _any = _c[$ "tags_any"];
    if (is_array(_any)) {
        var _hit = false;
        for (var _a = 0; _a < array_length(_any); _a++) if (array_contains(_ctx.tags, _any[_a])) _hit = true;
        if (!_hit) return false;
    }
    var _all = _c[$ "tags_all"];
    if (is_array(_all)) for (var _b = 0; _b < array_length(_all); _b++) if (!array_contains(_ctx.tags, _all[_b])) return false;
    return true;
}

/// @function loot_rarity_order(id)
/// @returns {Real} 0 common .. 5 relic
function loot_rarity_order(_id) {
    var _r = item_rarity(_id);
    return (_r == undefined) ? 0 : _r.order;
}

/// @function loot_rarity_ids()
/// @returns {Array<String>}
function loot_rarity_ids() {
    static _ids = ["common", "uncommon", "rare", "epic", "legendary", "relic"];
    return _ids;
}

/// @function loot_rarity_weights(table, ctx)
/// @description Per-rarity weights after the rank multiplier (non-Common), luck (Rare+) and the table's cap.
/// @returns {Array<Real>} Six weights in rarity order
function loot_rarity_weights(_t, _ctx) {
    static _base = [7000, 2200, 600, 170, 29, 1];
    var _ids = loot_rarity_ids();
    var _own = is_struct(_t) ? _t[$ "rarity_weights"] : undefined;
    var _rank = data_bal("loot.rank_mult." + _ctx.rank, 1);
    var _luck = 1 + max(0, _ctx.luck) * data_bal("loot.luck_rare_per_point", 0.005);
    var _cap = loot_rarity_order(is_struct(_t) ? data_get(_t, "rarity_cap", "relic") : "relic");
    var _out = array_create(6, 0);
    for (var _i = 0; _i <= _cap; _i++) {
        var _w = is_struct(_own) ? data_get(_own, _ids[_i], 0) : data_bal("loot.rarity_weights." + _ids[_i], _base[_i]);
        if (_i > 0) _w *= _rank;
        if (_i >= 2) _w *= _luck;
        _out[_i] = max(0, _w);
    }
    return _out;
}

/// Weighted pick of an index; -1 when every weight is 0.
function loot__pick(_weights, _stream) {
    var _total = 0, _n = array_length(_weights);
    for (var _i = 0; _i < _n; _i++) _total += _weights[_i];
    if (_total <= 0) return -1;
    var _x = (rng_next(_stream) / RNG_2POW32) * _total;
    for (var _j = 0; _j < _n; _j++) {
        _x -= _weights[_j];
        if (_x < 0) return _j;
    }
    return _n - 1;
}

/// @function loot_pity_limit(rarity)
/// @returns {Real} Dry rolls allowed before that rarity is forced
function loot_pity_limit(_rarity) {
    return data_bal("loot.pity." + _rarity, (_rarity == "rare") ? 25 : 120);
}

/// The pity record of a key: counts of gear rolls since the last drop >= rare / >= epic.
function loot__pity(_key) {
    var _p = global.__loot_roll.pity[$ _key];
    if (_p == undefined) {
        _p = { rare: 0, epic: 0 };
        global.__loot_roll.pity[$ _key] = _p;
    }
    return _p;
}

/// Rolls the rarity of one gear drop, applying and updating pity and the dev force.
function loot__roll_rarity(_t, _entry, _ctx) {
    var _w = loot_rarity_weights(_t, _ctx);
    var _o = loot__pick(_w, _ctx.stream);
    if (_o < 0) _o = 0;
    var _cap = loot_rarity_order(data_get(_t, "rarity_cap", "relic"));
    var _er = (_entry == undefined) ? undefined : _entry[$ "rarity"];
    if (is_struct(_er)) {
        if (is_string(_er[$ "force"])) _o = loot_rarity_order(_er.force);
        else _o = clamp(_o, loot_rarity_order(data_get(_er, "min", "common")), loot_rarity_order(data_get(_er, "max", "relic")));
    }
    var _pk = _t[$ "pity"];
    if (is_struct(_pk) && !_ctx.no_pity) {
        var _p = loot__pity(_pk.key);
        // epic first: it also satisfies rare. Tables capped below a tier do not count towards it.
        if (_cap >= 3) { _p.epic += 1; if (_p.epic >= loot_pity_limit("epic")) _o = max(_o, 3); }
        if (_cap >= 2) { _p.rare += 1; if (_p.rare >= loot_pity_limit("rare")) _o = max(_o, 2); }
        if (_o >= 3) _p.epic = 0;
        if (_o >= 2) _p.rare = 0;
    }
    if (global.__loot_roll.force != "") _o = max(_o, loot_rarity_order(global.__loot_roll.force));
    return loot_rarity_ids()[_o];
}

/// Adds one resolved entry to the result. Item level comes from the outermost table (_ilvl).
function loot__entry(_out, _t, _e, _ctx, _ilvl, _depth) {
    if (_e[$ "nothing"] != undefined) return;
    var _gold = _e[$ "gold"];
    if (is_struct(_gold)) {
        _out.gold += rng_int(_ctx.stream, data_get(_gold, "min", 0), data_get(_gold, "max", 0));
        return;
    }
    var _sub = _e[$ "table"];
    if (is_string(_sub)) {
        loot__table(_out, _sub, _ctx, _t, _ilvl, _depth + 1);
        return;
    }
    var _id = _e[$ "item"];
    var _def = is_string(_id) ? item_def(_id) : undefined;
    if (_def == undefined) return;
    var _once = data_get(_e, "once_per_world", false);
    if (_once) {
        if (_ctx.no_once || global.__loot_roll.once[$ _id] != undefined) return;
        global.__loot_roll.once[$ _id] = true;
    }
    var _c = _e[$ "count"];
    var _n = is_struct(_c) ? rng_int(_ctx.stream, data_get(_c, "min", 1), data_get(_c, "max", 1)) : 1;
    if (_n <= 0) return;
    var _opts = { ilvl: data_get(_def, "unique", false) ? _def.ilvl : _ilvl, stream: _ctx.stream };     // uniques keep their level
    var _gear = item_is_gear(_def);
    if (_gear) {
        _opts.rarity = loot__roll_rarity(_t, _e, _ctx);
        _opts.quality = "roll";
    }
    while (_n > 0) {
        var _k = min(_n, max(1, _def.stack_max));
        var _s = item_create(_id, _k, _opts);
        if (_s == undefined) return;
        if (_gear && _def.dur_max > 0) {
            var _lo = data_bal("loot.durability_min", 0.7);
            item_dur_set(_s, ceil(_def.dur_max * (_lo + (1 - _lo) * (rng_next(_ctx.stream) / RNG_2POW32))));
        }
        array_push(_out.stacks, _s);
        _n -= _k;
    }
}

/// One table. _outer = the calling table (nested pools keep the caller's rarity rules and pity).
function loot__table(_out, _id, _ctx, _outer, _ilvl, _depth) {
    if (_depth >= LOOT_DEPTH_MAX) { log_once("loot_depth_" + _id, LogLevel.WARN, "loot", "table nesting too deep at " + _id); return; }
    var _t = data_row("loot_tables", _id);
    if (_t == undefined) { log_once("loot_no_" + _id, LogLevel.WARN, "loot", "no loot table '" + _id + "'"); return; }
    if (!loot_conditions_ok(_t[$ "conditions"], _ctx)) return;
    var _rules = (_outer == undefined) ? _t : _outer;
    var _g = _t[$ "guaranteed"];
    if (is_array(_g)) for (var _i = 0; _i < array_length(_g); _i++)
        if (loot_conditions_ok(_g[_i][$ "conditions"], _ctx)) loot__entry(_out, _rules, _g[_i], _ctx, _ilvl, _depth);
    var _entries = _t.entries;
    var _list = [], _w = [];
    for (var _j = 0; _j < array_length(_entries); _j++) {
        var _e = _entries[_j];
        if (!loot_conditions_ok(_e[$ "conditions"], _ctx)) continue;
        array_push(_list, _e);
        array_push(_w, data_get(_e, "weight", 1));
    }
    var _rolls = rng_int(_ctx.stream, data_get(_t.rolls, "min", 1), data_get(_t.rolls, "max", 1));
    if (_depth == 0 && _ctx.luck > 0 && rng_chance(_ctx.stream, min(1, _ctx.luck * data_bal("loot.luck_bonus_per_point", 0.01)))) _rolls += 1;
    for (var _r = 0; _r < _rolls; _r++) {
        var _p = loot__pick(_w, _ctx.stream);
        if (_p >= 0) loot__entry(_out, _rules, _list[_p], _ctx, _ilvl, _depth);
    }
}

/// @function loot_ilvl(table, source_level)
/// @returns {Real}
function loot_ilvl(_t, _level) {
    var _il = is_struct(_t) ? _t[$ "ilvl"] : undefined;
    if (!is_struct(_il)) return clamp(floor(_level), 1, 100);
    var _base = (data_get(_il, "source", "monster") == "fixed") ? 0 : _level;
    return clamp(floor(_base + data_get(_il, "offset", 0)), data_get(_il, "min", 1), data_get(_il, "max", 100));
}

/// @function loot_roll(table_id, ctx)
/// @description Rolls a table. ctx from loot_ctx(); without a stream the `loot` stream is used.
/// @returns {Struct} {gold, stacks[]}
function loot_roll(_id, _ctx) {
    if (_ctx.stream == undefined) _ctx.stream = rng_get("loot");
    var _out = { gold: 0, stacks: [] };
    var _t = data_row("loot_tables", _id);
    loot__table(_out, _id, _ctx, undefined, loot_ilvl(_t, _ctx.level), 0);
    return _out;
}

/// @function loot_force(rarity)
/// @description Dev: every rolled gear stack is at least this rarity ("" = off).
function loot_force(_rarity) {
    global.__loot_roll.force = _rarity;
}

/// @function loot_state_get()
/// @returns {Struct} {pity, once} for the save module
function loot_state_get() {
    return { pity: util_deep_copy(global.__loot_roll.pity), once: variable_struct_get_names(global.__loot_roll.once) };
}

/// @function loot_state_set(data)
function loot_state_set(_d) {
    global.__loot_roll.pity = {};
    global.__loot_roll.once = {};
    if (!is_struct(_d)) return;
    var _p = _d[$ "pity"];
    if (is_struct(_p)) global.__loot_roll.pity = util_deep_copy(_p);
    var _o = _d[$ "once"];
    if (is_array(_o)) for (var _i = 0; _i < array_length(_o); _i++) global.__loot_roll.once[$ _o[_i]] = true;
}
