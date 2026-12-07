/// scr_gear_budget (IDE folder Items) — Step 33 gear maths: stat budgets and costs (balance `gear`), item-level
/// scaling and the resolved stats of a stack. The Python twin is tools/items/budget.py. Docs: docs/systems/gear.md.

/// @function gear_cfg()
/// @returns {Struct} balance `gear`, cached until data is reloaded
function gear_cfg() {
    static _gen = -1;
    static _cfg = {};
    if (_gen != data_generation()) {
        _gen = data_generation();
        _cfg = data_bal("gear", {});
    }
    return _cfg;
}

/// @function gear_share(slot, [hands])
/// @returns {Real} The slot's share of a full set's budget (two-handed weapons use two_hand_share)
function gear_share(_slot, _hands = 1) {
    var _g = gear_cfg();
    if (_slot == "main_hand" && _hands == 2) return data_get(_g, "two_hand_share", 0.36);
    return data_get(data_get(_g, "shares", {}), _slot, 0);
}

/// @function gear_rarity_mult(rarity)
/// @returns {Real} The budget factor R
function gear_rarity_mult(_rarity) {
    return data_get(data_get(gear_cfg(), "rarity_mult", {}), _rarity, 1);
}

/// @function gear_budget(ilvl, rarity, slot, [hands])
/// @returns {Real} Points: budget_base x ilvl^budget_exp x R x slot share
function gear_budget(_ilvl, _rarity, _slot, _hands = 1) {
    var _g = gear_cfg();
    return data_get(_g, "budget_base", 10) * power(max(1, _ilvl), data_get(_g, "budget_exp", 1.1))
        * gear_rarity_mult(_rarity) * gear_share(_slot, _hands);
}

/// @function gear_stat_is_ratio(stat)
/// @returns {Bool} True for percentage-like stats, whose price rises with the item level
function gear_stat_is_ratio(_stat) {
    return data_get(data_get(gear_cfg(), "ratio_cost", {}), _stat, 0) > 0;
}

/// @function gear_stat_cost(stat, ilvl)
/// @returns {Real} Points for one unit of a stat (0 = not priced)
function gear_stat_cost(_stat, _ilvl) {
    var _g = gear_cfg();
    var _flat = data_get(data_get(_g, "stat_cost", {}), _stat, 0);
    if (_flat > 0) return _flat;
    var _ratio = data_get(data_get(_g, "ratio_cost", {}), _stat, 0);
    return _ratio * power(max(1, _ilvl) / data_get(_g, "ratio_ref_ilvl", 50), data_get(_g, "ratio_cost_exp", 0.9));
}

/// @function item_ref_ilvl(def)
/// @returns {Real} The item level the definition's numbers are written for
function item_ref_ilvl(_def) {
    return data_get(_def, "ref_ilvl", data_get(_def, "ilvl", 1));
}

/// @function item_scale(def, ilvl, [stat])
/// @description (ilvl / ref)^budget_exp. Percentage stats use the smaller exponent (budget_exp - ratio_cost_exp), so
///              they stay inside the budget at every level.
/// @returns {Real}
function item_scale(_def, _ilvl, _stat = "") {
    var _g = gear_cfg();
    var _exp = data_get(_g, "budget_exp", 1.1);
    if (_stat != "" && gear_stat_is_ratio(_stat)) _exp -= data_get(_g, "ratio_cost_exp", 0.9);
    return power(max(1, _ilvl) / max(1, item_ref_ilvl(_def)), _exp);
}

/// @function item_round_min(stat, value)
/// @returns {Real} item_round_stat, but a non-zero value never rounds away to nothing
function item_round_min(_stat, _v) {
    var _r = item_round_stat(_stat, _v);
    if (_r == 0 && _v != 0) _r = sign(_v) * item_stat_step(_stat);
    return _r;
}

/// @function item_affix_points(def, ilvl, rarity)
/// @description The budget one affix may spend: the rarity's extra budget (R - 1) split over its affixes.
/// @returns {Real}
function item_affix_points(_def, _ilvl, _rarity) {
    var _w = _def[$ "weapon"];
    var _hands = is_struct(_w) ? _w.hands : 1;
    var _n = max(1, item_rarity(_rarity).affix_count.min);
    return gear_budget(_ilvl, "common", data_get(_def, "slot", ""), _hands) * max(0, gear_rarity_mult(_rarity) - 1) / _n;
}

/// @function item_resolved_weapon(stack)
/// @description The weapon block at the stack's item level and quality. damage_min / damage_max are the BONUS a hit adds
///              to the hero's own base (see combat_hero_base).
/// @returns {Struct|Undefined} {kind, hands, damage_min, damage_max, damage_type, speed, reach, attack_ref}
function item_resolved_weapon(_s) {
    var _def = item_def(_s.def_id);
    var _w = (_def == undefined) ? undefined : _def[$ "weapon"];
    if (!is_struct(_w)) return undefined;
    var _k = item_scale(_def, _s.ilvl) * item_quality_mult(_s.quality, "stat");
    return { kind: _w.kind, hands: _w.hands, damage_min: _w.damage_min * _k, damage_max: _w.damage_max * _k,
             damage_type: _w.damage_type, speed: max(0.1, _w.speed), reach: _w.reach, attack_ref: _w.attack_ref };
}

/// @function item_legion_capacity(stack)
/// @returns {Real} Soul Vessel capacity: round((base + per_ilvl x ilvl) x R); 0 for anything else
function item_legion_capacity(_s) {
    var _def = item_def(_s.def_id);
    if (_def == undefined || _def[$ "legion_capacity"] == undefined) return 0;
    var _g = gear_cfg();
    return floor((data_get(_g, "vessel_capacity_base", 1) + data_get(_g, "vessel_capacity_per_ilvl", 0.15) * _s.ilvl)
        * gear_rarity_mult(_s.rarity) + 0.5);
}

/// @function item_resolved_stats(stack)
/// @description Everything the item itself gives at its item level, quality and rarity.
/// @returns {Struct} {effects: [{stat, op, value, source}], weapon, legion_capacity, bag_slots}
function item_resolved_stats(_s) {
    var _def = item_def(_s.def_id);
    return { effects: item_stat_effects(_s), weapon: item_resolved_weapon(_s), legion_capacity: item_legion_capacity(_s),
             bag_slots: (_def == undefined) ? 0 : data_get(_def, "bag_slots", 0) };
}

/// @function gear_spent(def)
/// @description Budget points a definition uses at its reference item level, per stat (procs not included).
/// @returns {Array<Struct>} [{stat, points}]
function gear_spent(_def) {
    var _out = [];
    var _il = item_ref_ilvl(_def);
    var _w = _def[$ "weapon"];
    if (is_struct(_w) && data_get(_def, "slot", "") == "main_hand") {
        array_push(_out, { stat: "weapon_dps", points: (_w.damage_min + _w.damage_max) * 0.5 * _w.speed * gear_stat_cost("weapon_dps", _il) });
    }
    var _ar = _def[$ "armor"];
    if (is_struct(_ar)) {
        array_push(_out, { stat: "armor", points: _ar.armor * gear_stat_cost("armor", _il) });
        var _res = data_get(_ar, "resists", {});
        var _names = variable_struct_get_names(_res);
        for (var _r = 0; _r < array_length(_names); _r++) {
            array_push(_out, { stat: "resist_" + _names[_r], points: _res[$ _names[_r]] * gear_stat_cost("resist_" + _names[_r], _il) });
        }
    }
    var _st = data_get(_def, "stats", []);
    for (var _i = 0; _i < array_length(_st); _i++) {
        array_push(_out, { stat: _st[_i].stat, points: abs(_st[_i].value) * gear_stat_cost(_st[_i].stat, _il) });
    }
    var _fx = data_get(_def, "effects", []);
    for (var _e = 0; _e < array_length(_fx); _e++) {
        if (_fx[_e].type == "stat") array_push(_out, { stat: _fx[_e].stat, points: abs(_fx[_e].value) * gear_stat_cost(_fx[_e].stat, _il) });
    }
    return _out;
}

/// @function gear_proc_share(effect)
/// @returns {Real} Fraction of the item budget a proc costs
function gear_proc_share(_e) {
    var _p = data_get(data_get(gear_cfg(), "proc_price", {}), _e.action, 0);
    return _p * (0.5 + _e.chance) / (1 + 0.1 * data_get(_e, "icd_s", 0));
}
