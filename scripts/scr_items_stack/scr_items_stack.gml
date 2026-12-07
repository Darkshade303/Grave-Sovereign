/// scr_items_stack (IDE folder Items) — Step 30 ItemStack: create, clone, merge, split, requirements, value,
/// durability, name, tooltip lines and the save format. No save module here (Steps 31 / 32 reuse the format).
/// Docs: docs/systems/items.md.

/// @function ItemStack(def_id, count)
/// @description Plain data. Use item_create / item_deserialize, not `new` directly.
/// @param {String} _def_id Current def id
/// @param {Real} _count Units
function ItemStack(_def_id, _count) constructor {
    def_id = _def_id;
    count = _count;
    ilvl = 1;
    rarity = "common";
    quality = "normal";
    dur = 0;
    affixes = [];           // [{id, rolls[]}]
    uid = 0;                // 0 = none; rolled gear and uniques get one
    meta = {};              // free-form (Step 31: lock / favourite)
    missing = undefined;    // unknown def id: the raw saved struct, kept untouched
}

/// @function item_create(def_id, [count], [opts])
/// @description opts: {ilvl, rarity, quality ("roll" = weighted roll), stream}. Defaults come from the def; affixes are
///              rolled from the rarity. count is clamped to 1..stack_max.
/// @param {String} _def_id Current or old def id
/// @param {Real} _count Units
/// @param {Struct} _opts Options
/// @returns {Struct|Undefined} A new ItemStack, or undefined for an unknown id
function item_create(_def_id, _count = 1, _opts = {}) {
    var _def = item_def(_def_id);
    if (_def == undefined) {
        log_warn("item", "item_create: unknown item '" + string(_def_id) + "'");
        return undefined;
    }
    var _id = item_resolve_id(_def_id);
    var _s = new ItemStack(_id, clamp(floor(_count), 1, _def.stack_max));
    _s.ilvl = clamp(floor(data_get(_opts, "ilvl", _def.ilvl)), 1, data_bal("items.max_ilvl", 100));
    var _rar = data_get(_opts, "rarity", _def.rarity);
    _s.rarity = data_has("rarities", _rar) ? _rar : _def.rarity;
    var _q = data_get(_opts, "quality", "normal");
    if (_q == "roll") _q = item_is_gear(_def) ? item_roll_quality(data_get(_opts, "stream", undefined)) : "normal";
    _s.quality = array_contains(item_quality_ids(), _q) ? _q : "normal";
    _s.dur = _def.dur_max;
    _s.affixes = item_roll_affixes(_def, _s.ilvl, _s.rarity, data_get(_opts, "stream", undefined));
    if (item_is_gear(_def) || data_get(_def, "unique", false)) _s.uid = util_idgen_next(global.idgen);
    return _s;
}

/// @function item_clone(stack)
/// @description Independent copy (same uid: a clone is the same item, for previews and moves).
/// @param {Struct} _s ItemStack
/// @returns {Struct}
function item_clone(_s) {
    var _c = new ItemStack(_s.def_id, _s.count);
    _c.ilvl = _s.ilvl; _c.rarity = _s.rarity; _c.quality = _s.quality; _c.dur = _s.dur; _c.uid = _s.uid;
    _c.affixes = util_deep_copy(_s.affixes);
    _c.meta = util_deep_copy(_s.meta);
    _c.missing = (_s.missing == undefined) ? undefined : util_deep_copy(_s.missing);
    return _c;
}

/// @function item_stack_max(stack)
/// @param {Struct} _s ItemStack
/// @returns {Real} The def's stack_max (a missing item keeps its own count)
function item_stack_max(_s) {
    var _def = item_def(_s.def_id);
    return (_def == undefined) ? _s.count : _def.stack_max;
}

/// True when a stack may take part in a merge at all.
function item__plain(_s) {
    var _def = item_def(_s.def_id);
    if (_def == undefined || _s.missing != undefined) return false;
    return _def.stack_max > 1 && _s.uid == 0 && array_length(_s.affixes) == 0 && _s.quality == "normal" && _s.dur >= _def.dur_max;
}

/// @function item_can_merge(a, b)
/// @param {Struct} _a ItemStack
/// @param {Struct} _b ItemStack
/// @returns {Bool} Same def, rarity and item level, and neither has a uid, affixes, damage or a non-normal quality
function item_can_merge(_a, _b) {
    return _a != _b && _a.def_id == _b.def_id && _a.rarity == _b.rarity && _a.ilvl == _b.ilvl && item__plain(_a) && item__plain(_b);
}

/// @function item_merge(dst, src)
/// @description Moves as many units as fit from src into dst. Both counts change; dst keeps its meta.
/// @param {Struct} _dst Target stack
/// @param {Struct} _src Source stack
/// @returns {Real} Units left in src (0 = discard src). All of them when the stacks cannot merge.
function item_merge(_dst, _src) {
    if (!item_can_merge(_dst, _src)) return _src.count;
    var _n = clamp(item_stack_max(_dst) - _dst.count, 0, _src.count);
    _dst.count += _n;
    _src.count -= _n;
    return _src.count;
}

/// @function item_split(stack, n)
/// @param {Struct} _s ItemStack (loses n units)
/// @param {Real} _n Whole number, 1 .. count - 1
/// @returns {Struct|Undefined} The new stack of n units, or undefined when n is not valid
function item_split(_s, _n) {
    if (!is_numeric(_n) || _n != floor(_n) || _n < 1 || _n >= _s.count || _s.missing != undefined) return undefined;
    var _out = item_clone(_s);
    _out.count = _n;
    _s.count -= _n;
    return _out;
}

/// @function item_required_level(stack)
/// @param {Struct} _s ItemStack
/// @returns {Real} max(def.req.level, ilvl - items.level_req_offset), clamped to 1..100
function item_required_level(_s) {
    var _def = item_def(_s.def_id);
    var _req = (_def == undefined) ? 1 : data_get(data_get(_def, "req", {}), "level", 1);
    return clamp(max(_req, _s.ilvl - data_bal("items.level_req_offset", 5)), 1, 100);
}

/// @function item_unit_value(stack)
/// @param {Struct} _s ItemStack
/// @returns {Real} Crowns for one unit: def value x rarity x quality (condition and prices: Step 35)
function item_unit_value(_s) {
    var _def = item_def(_s.def_id);
    if (_def == undefined) return 0;
    return floor(_def.value * item_rarity(_s.rarity).value_mult * item_quality_mult(_s.quality, "value") + 0.5);
}

/// @function item_value(stack)
/// @param {Struct} _s ItemStack
/// @returns {Real} Crowns for the whole stack
function item_value(_s) {
    return item_unit_value(_s) * _s.count;
}

/// @function item_dur_set(stack, value)
/// @description Clamps to 0..dur_max (0 = broken; wear is Step 31). Indestructible items stay at 0 / dur_max 0.
/// @param {Struct} _s ItemStack
/// @param {Real} _v New durability
/// @returns {Real} The stored value
function item_dur_set(_s, _v) {
    var _def = item_def(_s.def_id);
    if (_def != undefined) _s.dur = clamp(_v, 0, _def.dur_max);
    return _s.dur;
}

/// @function item_is_broken(stack)
/// @param {Struct} _s ItemStack
/// @returns {Bool}
function item_is_broken(_s) {
    var _def = item_def(_s.def_id);
    return _def != undefined && _def.dur_max > 0 && _s.dur <= 0;
}

/// @function item_stat_effects(stack)
/// @description The stat modifiers of the item (def stats, then affixes), quality applied. Armour value and resists are
///              included as `armor` / `resist_<type>`. Base numbers scale with the item level (Step 33, item_scale).
/// @param {Struct} _s ItemStack
/// @returns {Array<Struct>} [{stat, op, value, source: "base"|"affix"}]
function item_stat_effects(_s) {
    var _out = [];
    var _def = item_def(_s.def_id);
    if (_def == undefined) return _out;
    var _q = item_quality_mult(_s.quality, "stat");
    var _ar = _def[$ "armor"];
    if (is_struct(_ar)) {
        array_push(_out, { stat: "armor", op: "add", value: item_round_min("armor", _ar.armor * item_scale(_def, _s.ilvl) * _q), source: "base" });
        var _res = data_get(_ar, "resists", {});
        var _names = variable_struct_get_names(_res);
        array_sort(_names, true);
        for (var _r = 0; _r < array_length(_names); _r++) {
            var _sid = "resist_" + _names[_r];
            array_push(_out, { stat: _sid, op: "add", value: item_round_min(_sid, _res[$ _names[_r]] * item_scale(_def, _s.ilvl) * _q), source: "base" });
        }
    }
    var _stats = data_get(_def, "stats", []);
    for (var _i = 0; _i < array_length(_stats); _i++) {
        var _st = _stats[_i];
        array_push(_out, { stat: _st.stat, op: _st.op, value: item_round_min(_st.stat, _st.value * item_scale(_def, _s.ilvl, _st.stat) * _q), source: "base" });
    }
    for (var _a = 0; _a < array_length(_s.affixes); _a++) {
        var _inst = _s.affixes[_a];
        var _row = data_row("affixes", _inst[$ "id"]);
        if (_row == undefined) continue;
        for (var _e = 0; _e < min(array_length(_row.effects), array_length(_inst.rolls)); _e++) {
            var _ef = _row.effects[_e];
            array_push(_out, { stat: _ef.stat, op: _ef.op, value: item_round_stat(_ef.stat, _inst.rolls[_e] * _q), source: "affix" });
        }
    }
    return _out;
}

/// @function item_name(stack)
/// @description Pattern T("item.name_pattern") with the first rolled prefix and suffix; uniques and unrolled items use
///              the base name; unknown items "[def_id]".
/// @param {Struct} _s ItemStack
/// @returns {String}
function item_name(_s) {
    var _def = item_def(_s.def_id);
    if (_def == undefined) return "[" + _s.def_id + "]";
    var _base = item_def_name(_s.def_id);
    if (data_get(_def, "unique", false) || array_length(_s.affixes) == 0) return _base;
    var _pre = "", _suf = "";
    for (var _i = 0; _i < array_length(_s.affixes); _i++) {
        var _aid = _s.affixes[_i][$ "id"];
        var _row = data_row("affixes", _aid);
        if (_row == undefined) continue;
        if (_row.kind == "prefix") { if (_pre == "") _pre = T("affix." + _aid); }
        else if (_suf == "") _suf = T("affix." + _aid);
    }
    var _name = T("item.name_pattern", { prefix: _pre, base: _base, suffix: _suf });
    while (string_pos("  ", _name) > 0) _name = string_replace_all(_name, "  ", " ");
    return string_trim(_name);
}

/// One tooltip line.
function item__line(_out, _kind, _text) {
    array_push(_out, { kind: _kind, text: _text });
}

/// Readable text of one stat modifier ("+4% Fire damage").
function item__stat_text(_e) {
    var _ix = stats_index(_e.stat);
    if (_ix < 0) return string(_e.value) + " " + _e.stat;
    var _value = (_e.op == "mul") ? ("x" + string_format(_e.value, 1, 2)) : stats_format_delta(_ix, _e.value);
    return T("itemtip.stat", { value: _value, stat: T(stats_registry().name_key[_ix]) });
}

/// @function item_describe(stack)
/// @description Tooltip content as data (no drawing). kind: name, kind, quality, damage, stat, affix, use, capacity,
///              durability, req, flavor, value, missing.
/// @param {Struct} _s ItemStack
/// @returns {Array<Struct>} [{kind, text}]
function item_describe(_s) {
    var _out = [];
    item__line(_out, "name", item_name(_s));
    var _def = item_def(_s.def_id);
    if (_def == undefined) {
        item__line(_out, "missing", T("itemtip.missing"));
        return _out;
    }
    item__line(_out, "kind", T("itemtip.kind", { rarity: T("rarity." + _s.rarity), type: T("itemtype." + _def.type) }));
    if (_s.quality != "normal") item__line(_out, "quality", T("quality." + _s.quality));
    var _q = item_quality_mult(_s.quality, "stat");
    var _w = item_resolved_weapon(_s);
    if (_w != undefined && _w.damage_max > 0) {
        item__line(_out, "damage", T("gearfx.weapon", { min: max(1, round(_w.damage_min)), max: max(1, round(_w.damage_max)),
            type: T("dmgtype." + _w.damage_type), speed: string_format(_w.speed, 1, 1) }));
    }
    var _fx = item_stat_effects(_s);
    for (var _i = 0; _i < array_length(_fx); _i++) item__line(_out, (_fx[_i].source == "affix") ? "affix" : "stat", item__stat_text(_fx[_i]));
    var _use = _def[$ "use"];
    if (is_struct(_use)) {
        for (var _u = 0; _u < array_length(_use.effects); _u++) {
            var _e = _use.effects[_u];
            var _args = {};
            if (_e.type == "apply_status") {
                _args.status = T("status." + _e.status);
                _args.n = data_get(_e, "duration", 0);
            } else if (_e.type == "learn_spell") {
                _args.spell = T("spell." + _e.spell + ".name");
            } else _args.n = round(data_get(_e, "amount", 0) * _q);
            item__line(_out, "use", T("itemtip." + _e.type, _args));
        }
    }
    if (_def[$ "legion_capacity"] != undefined) item__line(_out, "capacity", T("itemtip.capacity", { n: item_legion_capacity(_s) }));
    gear_describe(_s, _def, _out);
    if (_def[$ "bag_slots"] != undefined) item__line(_out, "capacity", T("itemtip.bag", { n: _def.bag_slots }));
    if (_def.dur_max > 0) {
        item__line(_out, "durability", item_is_broken(_s) ? T("itemtip.broken") : T("itemtip.durability", { n: round(_s.dur), max: _def.dur_max }));
    }
    var _lv = item_required_level(_s);
    if (_lv > 1) item__line(_out, "req", T("itemtip.req_level", { n: _lv }));
    var _req = data_get(_def, "req", {});
    var _rn = variable_struct_get_names(_req);
    array_sort(_rn, true);
    for (var _k = 0; _k < array_length(_rn); _k++) {
        if (_rn[_k] != "level") item__line(_out, "req", T("itemtip.req_attr", { n: _req[$ _rn[_k]], attr: T("stats.attr." + _rn[_k]) }));
    }
    item__line(_out, "flavor", T("item." + _s.def_id + ".flavor"));
    if (_def.value > 0) item__line(_out, "value", T("itemtip.value", { n: item_value(_s) }));
    return _out;
}

/// @function item_serialize(stack)
/// @description Plain JSON-safe struct with short keys: v, d, n, l, r, q, dur, u (when set), a ([{i, r[]}]), m (meta).
///              A missing item returns its raw data unchanged.
/// @param {Struct} _s ItemStack
/// @returns {Struct}
function item_serialize(_s) {
    if (_s.missing != undefined) return util_deep_copy(_s.missing);
    var _o = { v: ITEM_FORMAT_VERSION, d: _s.def_id, n: _s.count, l: _s.ilvl, r: _s.rarity, q: _s.quality, dur: _s.dur };
    if (_s.uid > 0) _o.u = _s.uid;
    if (array_length(_s.affixes) > 0) {
        var _a = [];
        for (var _i = 0; _i < array_length(_s.affixes); _i++) array_push(_a, { i: _s.affixes[_i][$ "id"], r: util_deep_copy(_s.affixes[_i].rolls) });
        _o.a = _a;
    }
    if (variable_struct_names_count(_s.meta) > 0) _o.m = util_deep_copy(_s.meta);
    return _o;
}

/// A number from saved data, or the default.
function item__num(_o, _key, _default) {
    var _v = _o[$ _key];
    return is_numeric(_v) ? _v : _default;
}

/// @function item_deserialize(data)
/// @description Tolerant reader. An unknown def id keeps the raw data as a "missing" stack (never deleted, logged once);
///              aliases remap renamed ids; count / ilvl / durability are clamped; unknown affixes are dropped.
/// @param {Struct} _o Saved struct
/// @returns {Struct|Undefined} undefined only when the data is not an item at all
function item_deserialize(_o) {
    if (!is_struct(_o) || !is_string(_o[$ "d"])) {
        log_warn("item", "item_deserialize: not an item record - ignored");
        return undefined;
    }
    var _def = item_def(_o.d);
    if (_def == undefined) {
        log_once("item_missing:" + _o.d, LogLevel.WARN, "item", "unknown item '" + _o.d + "' kept as a missing item");
        var _m = new ItemStack(_o.d, max(1, floor(item__num(_o, "n", 1))));
        _m.missing = util_deep_copy(_o);
        return _m;
    }
    var _s = new ItemStack(item_resolve_id(_o.d), clamp(floor(item__num(_o, "n", 1)), 1, _def.stack_max));
    _s.ilvl = clamp(floor(item__num(_o, "l", _def.ilvl)), 1, data_bal("items.max_ilvl", 100));
    var _r = _o[$ "r"];
    _s.rarity = (is_string(_r) && data_has("rarities", _r)) ? _r : _def.rarity;
    var _q = _o[$ "q"];
    _s.quality = (is_string(_q) && array_contains(item_quality_ids(), _q)) ? _q : "normal";
    _s.dur = clamp(item__num(_o, "dur", _def.dur_max), 0, _def.dur_max);
    _s.uid = max(0, floor(item__num(_o, "u", 0)));
    if (_s.uid > 0) util_idgen_import(global.idgen, { next_id: _s.uid + 1 });   // never hand the same uid out again
    var _a = _o[$ "a"];
    if (is_array(_a)) {
        for (var _i = 0; _i < array_length(_a); _i++) {
            var _in = _a[_i];
            var _aid = is_struct(_in) ? _in[$ "i"] : undefined;
            var _row = is_string(_aid) ? data_row("affixes", _aid) : undefined;
            if (_row == undefined) {
                log_warn("item", "item_deserialize: unknown affix '" + string(_aid) + "' on " + _s.def_id + " dropped");
                continue;
            }
            var _src = is_array(_in[$ "r"]) ? _in.r : [];
            var _rolls = [];
            for (var _e = 0; _e < array_length(_row.effects); _e++) {
                var _v = (_e < array_length(_src) && is_numeric(_src[_e])) ? _src[_e] : item_affix_value(_row.effects[_e], 0.5, _s.ilvl, item_affix_points(_def, _s.ilvl, _s.rarity));
                array_push(_rolls, _v);
            }
            array_push(_s.affixes, { id: _aid, rolls: _rolls });
        }
    }
    if (is_struct(_o[$ "m"])) _s.meta = util_deep_copy(_o.m);
    return _s;
}
