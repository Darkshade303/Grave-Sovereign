/// scr_craft_recipes (IDE folder Items) — Step 34 crafting rules (prefix craft_): recipes.json / stations.json, known
/// recipes, ingredient picking with tag substitution, quality, outputs, ingredient sources, repair and salvage maths.
/// Station records, the queue and the save module are in scr_craft_stations. Docs: docs/systems/crafting.md.

#macro CRAFT_OWNER "craft"

/// @function craft_init()
/// @description Boot, after item_init, inv_init, stats_skill_init, loot_tables_init, tree_init, save_init.
function craft_init() {
    global.__craft = { S: undefined, test_now: undefined, src: undefined, src_gen: -1 };
    global.__craft.S = craft__state_new();
    data_register_type("stations", "data/stations.json", craft__validate_station);
    data_register_type("recipes", "data/recipes.json", craft__validate_recipe);
    inv_effect_register("learn_recipe", craft__fx_learn);
    sched_register("craft.job_done", craft__on_timer);
    save_register("craft", 1, craft__save, craft__load, undefined, 159, ["inv", "skills"]);
    tree_system_register("crafting", true);
    evt_on("skill_level_up", CRAFT_OWNER, craft__on_skill);
}

function craft__validate_station(_row, _errs) {
    data_check(_row, "tiers", "array", true, _errs);
    data_check(_row, "queue", "number", true, _errs);
    data_check(_row, "tray", "number", true, _errs);
}

function craft__validate_recipe(_row, _errs) {
    data_check(_row, "category", "string", true, _errs);
    data_check(_row, "station", "struct", true, _errs);
    data_check(_row, "inputs", "array", true, _errs);
    data_check(_row, "outputs", "array", true, _errs);
    data_check(_row, "byproducts", "array", false, _errs);
    data_check(_row, "time_min", "number", true, _errs);
    data_check(_row, "xp", "number", true, _errs);
    data_check(_row, "unlock", "struct", true, _errs);
}

/// @function craft_recipe(id)
/// @returns {Struct|Undefined} The recipes.json row (read only)
function craft_recipe(_id) {
    return is_string(_id) ? data_row("recipes", _id) : undefined;
}

/// @function craft_recipe_name(id)
/// @returns {String} Name of the first output
function craft_recipe_name(_id) {
    var _r = craft_recipe(_id);
    return (_r == undefined) ? "[" + string(_id) + "]" : item_def_name(_r.outputs[0].item);
}

/// The recipe's skill block, or undefined (JSON null).
function craft__skill(_r) {
    var _s = _r[$ "skill"];
    return is_struct(_s) ? _s : undefined;
}

// ---- unlocking --------------------------------------------------------------------------------------------------

/// @function craft_known(id)
/// @returns {Bool} Start recipes, learned ones, and skill unlocks whose level is reached
function craft_known(_id) {
    var _r = craft_recipe(_id);
    if (_r == undefined) return false;
    var _u = _r.unlock;
    if (_u.type == "start" || (global.__craft.S.known[$ _id] ?? false)) return true;
    return _u.type == "skill" && stats_skill_level(_u.skill) >= _u.level;
}

/// @function craft_learn(id)
/// @returns {Bool} True when the recipe is new
function craft_learn(_id) {
    if (craft_recipe(_id) == undefined || craft_known(_id)) return false;
    global.__craft.S.known[$ _id] = true;
    evt_emit("recipe_learned", { recipe: _id });
    ui_toast(T("craft.msg.learned", { name: craft_recipe_name(_id) }), "good", 4);
    return true;
}

/// @function craft_flag_set(flag)
/// @description Hook for NPC teachers (Step 38): learns every recipe whose unlock is this flag.
/// @returns {Real} Recipes learned
function craft_flag_set(_flag) {
    var _ids = data_ids("recipes");
    var _n = 0;
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _u = craft_recipe(_ids[_i]).unlock;
        if (_u.type == "flag" && _u.flag == _flag && craft_learn(_ids[_i])) _n += 1;
    }
    return _n;
}

function craft__fx_learn(_h, _e, _q) { return craft_learn(_e.recipe); }

/// skill_level_up: announces the level and the recipes it opens.
function craft__on_skill(_p) {
    if (!_p.hero) return;
    ui_toast(T("craft.msg.skill_up", { skill: T("craft.skill." + _p.skill), n: _p.level }), "good", 3);
    var _ids = data_ids("recipes");
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _u = craft_recipe(_ids[_i]).unlock;
        if (_u.type != "skill" || _u.skill != _p.skill || _u.level != _p.level) continue;
        evt_emit("recipe_learned", { recipe: _ids[_i] });
        ui_toast(T("craft.msg.learned", { name: craft_recipe_name(_ids[_i]) }), "good", 4);
    }
}

// ---- ingredients ------------------------------------------------------------------------------------------------

/// @function craft_input_matches(input, def_id)
/// @returns {Bool} True when an item can fill the input ({item} or {tag})
function craft_input_matches(_in, _def_id) {
    var _tag = _in[$ "tag"];
    if (_tag == undefined) return _in.item == _def_id;
    var _d = item_def(_def_id);
    return _d != undefined && array_contains(data_get(_d, "tags", []), _tag);
}

/// Sort order of candidate slots: cheapest, then def id, then slot.
function craft__cand_cmp(_a, _b) {
    if (_a.val != _b.val) return _a.val - _b.val;
    if (_a.def_id != _b.def_id) return (_a.def_id < _b.def_id) ? -1 : 1;
    return _a.slot - _b.slot;
}

/// Slots that may fill an input, cheapest first. choice "" = automatic (never locked or favourite); a chosen def id
/// may use favourites but never locked stacks.
function craft__candidates(_c, _in, _choice) {
    var _list = [];
    for (var _i = 0; _i < _c.capacity; _i++) {
        var _s = _c.slots[_i];
        if (_s == undefined || _s.missing != undefined || inv_is_locked(_s)) continue;
        if (_choice == "") { if (inv_is_fav(_s)) continue; }
        else if (_s.def_id != _choice) continue;
        if (!craft_input_matches(_in, _s.def_id)) continue;
        array_push(_list, { slot: _i, val: item_unit_value(_s), def_id: _s.def_id });
    }
    array_sort(_list, craft__cand_cmp);
    return _list;
}

/// @function craft_plan(recipe_id, n, [choices])
/// @description Which backpack slots would pay for up to n units. choices[i] = def id for input i ("" = automatic).
///              Changes nothing.
/// @returns {Struct} {made, units: [[{slot, n}]]}
function craft_plan(_id, _n, _choices = []) {
    var _r = craft_recipe(_id);
    var _out = { made: 0, units: [] };
    if (_r == undefined) return _out;
    var _c = inv_backpack();
    var _left = array_create(_c.capacity, 0);
    for (var _i = 0; _i < _c.capacity; _i++) if (_c.slots[_i] != undefined) _left[_i] = _c.slots[_i].count;
    var _ni = array_length(_r.inputs);
    var _cand = array_create(_ni, undefined);
    for (var _k = 0; _k < _ni; _k++) _cand[_k] = craft__candidates(_c, _r.inputs[_k], (_k < array_length(_choices)) ? _choices[_k] : "");
    while (_out.made < _n) {
        var _unit = [];
        for (var _j = 0; _j < _ni; _j++) {
            var _need = _r.inputs[_j].count;
            var _list = _cand[_j];
            for (var _s = 0; _s < array_length(_list) && _need > 0; _s++) {
                var _slot = _list[_s].slot;
                var _take = min(_need, _left[_slot]);
                if (_take <= 0) continue;
                _left[_slot] -= _take;
                _need -= _take;
                array_push(_unit, { slot: _slot, n: _take });
            }
            if (_need > 0) return _out;
        }
        array_push(_out.units, _unit);
        _out.made += 1;
    }
    return _out;
}

/// @function craft_max(recipe_id, [choices])
/// @returns {Real} Units the backpack can pay for (0..bulk_max)
function craft_max(_id, _choices = []) {
    return craft_plan(_id, data_bal("craft.bulk_max", 99), _choices).made;
}

/// @function craft_have(input)
/// @returns {Real} Units in the backpack that may be used automatically for this input
function craft_have(_in) {
    var _c = inv_backpack();
    var _list = craft__candidates(_c, _in, "");
    var _n = 0;
    for (var _i = 0; _i < array_length(_list); _i++) _n += _c.slots[_list[_i].slot].count;
    return _n;
}

/// Removes a plan from the backpack. Returns [[saved item]] per unit, for refunds.
function craft__consume(_plan) {
    var _c = inv_backpack();
    var _total = array_create(_c.capacity, 0);
    for (var _u = 0; _u < _plan.made; _u++) {
        var _unit = _plan.units[_u];
        for (var _t = 0; _t < array_length(_unit); _t++) _total[_unit[_t].slot] += _unit[_t].n;
    }
    var _taken = array_create(_c.capacity, undefined);
    for (var _i = 0; _i < _c.capacity; _i++) if (_total[_i] > 0) _taken[_i] = inv_take_slot(_c, _i, _total[_i]);
    var _out = [];
    for (var _v = 0; _v < _plan.made; _v++) {
        var _row = _plan.units[_v];
        var _saved = [];
        for (var _k = 0; _k < array_length(_row); _k++) {
            var _o = item_serialize(_taken[_row[_k].slot]);
            _o.n = _row[_k].n;
            array_push(_saved, _o);
        }
        array_push(_out, _saved);
    }
    return _out;
}

// ---- quality and outputs ----------------------------------------------------------------------------------------

/// @function craft_quality_score(skill, recipe_level, tier, min_tier, tool_bonus, noise)
/// @returns {Real}
function craft_quality_score(_skill, _rl, _tier, _min_tier, _tool, _noise) {
    return data_bal("craft.quality.base", 40) + data_bal("craft.quality.per_skill", 0.5) * (_skill - _rl)
        + data_bal("craft.quality.per_tier", 5) * (_tier - _min_tier)
        + clamp(_tool, 0, data_bal("craft.quality.tool_max", 10)) + _noise;
}

/// @function craft_quality_id(score)
/// @returns {String} poor | normal | fine | superior | masterwork
function craft_quality_id(_score) {
    if (_score < data_bal("craft.quality.poor_below", 25)) return "poor";
    if (_score >= data_bal("craft.quality.masterwork", 95)) return "masterwork";
    if (_score >= data_bal("craft.quality.superior", 80)) return "superior";
    if (_score >= data_bal("craft.quality.fine", 60)) return "fine";
    return "normal";
}

/// @function craft_roll_quality(recipe, skill, tier, tool_bonus, stream)
/// @description A recipe `quality` block may override base and sd.
/// @param {Struct} _stream RNG stream: `loot` for the player, `sim` for NPC crafters
/// @returns {String} Quality id
function craft_roll_quality(_r, _skill, _tier, _tool, _stream) {
    var _sk = craft__skill(_r);
    var _rl = (_sk == undefined) ? 0 : _sk.min_level;
    var _own = _r[$ "quality"];
    var _sd = data_bal("craft.quality.sd", 12);
    var _shift = 0;
    if (is_struct(_own)) {
        _sd = _own[$ "sd"] ?? _sd;
        _shift = (_own[$ "base"] ?? data_bal("craft.quality.base", 40)) - data_bal("craft.quality.base", 40);
    }
    var _score = craft_quality_score((_sk == undefined) ? 0 : _skill, _rl, _tier, _r.station.min_tier, _tool,
        rng_gauss(_stream, 0, _sd));
    return craft_quality_id(_score + _shift);
}

/// Output and byproduct stacks of one unit.
function craft__produce(_r, _skill, _tier, _tool, _stream) {
    var _out = [];
    for (var _o = 0; _o < array_length(_r.outputs); _o++) {
        var _e = _r.outputs[_o];
        if (item_def(_e.item) == undefined) continue;
        var _rolled = _e[$ "quality"] ?? false;
        repeat (_e.count) {
            var _q = _rolled ? craft_roll_quality(_r, _skill, _tier, _tool, _stream) : "normal";
            array_push(_out, item_create(_e.item, 1, { quality: _q, stream: _stream }));
        }
    }
    var _by = _r[$ "byproducts"];
    if (is_array(_by)) {
        for (var _b = 0; _b < array_length(_by); _b++) {
            if (!rng_chance(_stream, _by[_b].chance)) continue;
            var _s = item_create(_by[_b].item, _by[_b].count, { stream: _stream });
            if (_s != undefined) array_push(_out, _s);
        }
    }
    return _out;
}

/// XP and the item_crafted event for one finished unit.
function craft__finish_unit(_id, _r, _stacks) {
    var _sk = craft__skill(_r);
    if (_sk != undefined && _r.xp > 0) {
        var _mult = stats_skill_xp_mult(stats_skill_level(_sk.id), _sk.min_level);
        stats_skill_add_xp(_sk.id, max(1, floor(_r.xp * _mult + 0.5)));
    }
    var _ids = [];
    for (var _i = 0; _i < array_length(_stacks); _i++) array_push(_ids, _stacks[_i].def_id);
    var _h = equip_hero();
    evt_emit("item_crafted", { recipe: _id, outputs: _ids,
        quality: (array_length(_stacks) > 0) ? _stacks[0].quality : "normal", actor: (_h == undefined) ? 0 : _h.aid });
}

/// @function craft_check(recipe_id, station, n, [choices])
/// @param {Struct} _st Station record (undefined = none)
/// @returns {String} "" | unknown | station | skill | inputs
function craft_check(_id, _st, _n, _choices = []) {
    var _r = craft_recipe(_id);
    if (_r == undefined || !craft_known(_id)) return "unknown";
    if (_st == undefined || _st.type != _r.station.type || _st.tier < _r.station.min_tier) return "station";
    var _sk = craft__skill(_r);
    if (_sk != undefined && stats_skill_level(_sk.id) < _sk.min_level) return "skill";
    if (craft_plan(_id, _n, _choices).made < _n) return "inputs";
    return "";
}

/// @function craft_instant(recipe_id, n, station, force)
/// @description Crafts at once into the backpack (console). force ignores knowledge, station, skill and inputs.
/// @returns {String} "" or a craft_check code
function craft_instant(_id, _n, _st, _force) {
    var _r = craft_recipe(_id);
    if (_r == undefined) return "unknown";
    _n = clamp(floor(_n), 1, data_bal("craft.bulk_max", 99));
    if (!_force) {
        var _why = craft_check(_id, _st, _n);
        if (_why != "") return _why;
        craft__consume(craft_plan(_id, _n));
    }
    var _sk = craft__skill(_r);
    var _tier = (_st == undefined) ? _r.station.min_tier : _st.tier;
    repeat (_n) {
        var _level = (_sk == undefined) ? 0 : stats_skill_level(_sk.id);
        var _made = craft__produce(_r, _level, _tier, 0, rng_get("loot"));
        craft__finish_unit(_id, _r, _made);
        for (var _i = 0; _i < array_length(_made); _i++) inv_give(_made[_i]);
    }
    return "";
}

// ---- ingredient sources -----------------------------------------------------------------------------------------

function craft__source_add(_index, _item, _kind, _id) {
    var _list = _index[$ _item];
    if (_list == undefined) {
        _list = [];
        _index[$ _item] = _list;
    }
    array_push(_list, { kind: _kind, id: _id });
}

/// Reverse index item id -> [{kind: "loot" | "recipe", id}], rebuilt after a data reload. (Shop stock: Step 35.)
function craft__source_index() {
    var _C = global.__craft;
    if (_C.src != undefined && _C.src_gen == data_generation()) return _C.src;
    _C.src = {};
    _C.src_gen = data_generation();
    var _rec = data_ids("recipes");
    for (var _i = 0; _i < array_length(_rec); _i++) {
        var _out = craft_recipe(_rec[_i]).outputs;
        for (var _o = 0; _o < array_length(_out); _o++) craft__source_add(_C.src, _out[_o].item, "recipe", _rec[_i]);
    }
    var _tabs = data_ids("loot_tables");
    for (var _t = 0; _t < array_length(_tabs); _t++) {
        var _en = data_get(data_row("loot_tables", _tabs[_t]), "entries", []);
        for (var _e = 0; _e < array_length(_en); _e++) {
            if (_en[_e][$ "item"] != undefined) craft__source_add(_C.src, _en[_e].item, "loot", _tabs[_t]);
        }
    }
    return _C.src;
}

/// @function craft_sources(input, [limit])
/// @param {Struct} _in Recipe input ({item} or {tag})
/// @returns {Array<Struct>} Up to `limit` places it comes from [{kind, id}]
function craft_sources(_in, _limit = 3) {
    var _index = craft__source_index();
    var _out = [];
    var _names = variable_struct_get_names(_index);
    array_sort(_names, true);
    for (var _i = 0; _i < array_length(_names) && array_length(_out) < _limit; _i++) {
        if (!craft_input_matches(_in, _names[_i])) continue;
        var _list = _index[$ _names[_i]];
        for (var _k = 0; _k < array_length(_list) && array_length(_out) < _limit; _k++) array_push(_out, _list[_k]);
    }
    return _out;
}

// ---- repair -----------------------------------------------------------------------------------------------------

/// @function craft_material_of(def)
/// @returns {String} metal | leather | cloth | bone | wood | "" (nothing to repair or salvage with)
function craft_material_of(_def) {
    static _order = ["metal", "leather", "cloth", "bone", "wood"];
    var _tags = data_get(_def, "tags", []);
    for (var _i = 0; _i < array_length(_order); _i++) if (array_contains(_tags, _order[_i])) return _order[_i];
    return (array_contains(_tags, "flammable") && data_get(_def, "type", "") == "weapon") ? "wood" : "";
}

/// @function craft_repair_units(stack)
/// @returns {Real} ceil(missing fraction x 4); 0 when undamaged or unbreakable
function craft_repair_units(_s) {
    var _def = item_def(_s.def_id);
    if (_def == undefined || _def.dur_max <= 0) return 0;
    var _miss = clamp((_def.dur_max - _s.dur) / _def.dur_max, 0, 1);
    return ceil(_miss * data_bal("craft.repair.units_per_full", 4) - 0.000001);
}

/// @function craft_repair_gain(dur_max, units, skill)
/// @returns {Real} Durability restored by `units` of material
function craft_repair_gain(_max, _units, _skill) {
    return _units * data_bal("craft.repair.unit_frac", 0.25) * (1 + _skill / data_bal("craft.repair.skill_div", 200)) * _max;
}

/// @function craft_repair(stack, station)
/// @description Repairs with the cheapest fitting materials in the backpack (as many units as needed and available).
///              Crown repair is a Step 35 service.
/// @returns {String} "" | station | no_repair | not_damaged | no_material
function craft_repair(_s, _st) {
    var _row = (_st == undefined) ? undefined : data_row("stations", _st.type);
    if (_row == undefined || !(_row[$ "repair"] ?? false)) return "station";
    var _def = item_def(_s.def_id);
    var _mat = (_def == undefined || _def.dur_max <= 0) ? "" : craft_material_of(_def);
    if (_mat == "") return "no_repair";
    var _need = craft_repair_units(_s);
    if (_need <= 0) return "not_damaged";
    var _c = inv_backpack();
    var _list = craft__candidates(_c, { tag: _mat, count: 1 }, "");
    var _used = 0;
    for (var _i = 0; _i < array_length(_list) && _used < _need; _i++) {
        var _have = _c.slots[_list[_i].slot];
        if (item_def(_have.def_id).type != "material") continue;
        var _take = min(_need - _used, _have.count);
        inv_take_slot(_c, _list[_i].slot, _take);
        _used += _take;
    }
    if (_used == 0) return "no_material";
    var _skill_id = data_bal("craft.repair.skill." + _mat, "smithing");
    item_dur_set(_s, min(_def.dur_max, round(_s.dur + craft_repair_gain(_def.dur_max, _used, stats_skill_level(_skill_id)))));
    inv_touch(_c);
    equip_recompute();
    evt_emit("item_repaired", { def_id: _s.def_id, units: _used, dur: _s.dur });
    return "";
}

// ---- salvage ----------------------------------------------------------------------------------------------------

/// Cheapest value of one unit of a recipe input.
function craft__unit_price(_in) {
    if (_in[$ "item"] != undefined) return item_def(_in.item).value;
    var _best = -1;
    var _items = data_ids("items");
    for (var _j = 0; _j < array_length(_items); _j++) {
        var _d = data_row("items", _items[_j]);
        if (array_contains(data_get(_d, "tags", []), _in.tag)) _best = (_best < 0) ? _d.value : min(_best, _d.value);
    }
    return max(0, _best);
}

/// Crowns of the cheapest recipe inputs that make a def, or -1 when nothing makes it.
function craft__input_value(_def_id) {
    var _best = -1;
    var _ids = data_ids("recipes");
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _r = craft_recipe(_ids[_i]);
        if (_r.outputs[0].item != _def_id) continue;
        var _sum = 0;
        for (var _k = 0; _k < array_length(_r.inputs); _k++) _sum += craft__unit_price(_r.inputs[_k]) * _r.inputs[_k].count;
        _best = (_best < 0) ? _sum : min(_best, _sum);
    }
    return _best;
}

/// @function craft_salvage_info(stack)
/// @description What salvaging would give, before the essence roll. The value never exceeds the crafting inputs
///              (or value_cap_frac of the item for things nobody can craft).
/// @returns {Struct|Undefined} {mat_id, units, essence_chance}
function craft_salvage_info(_s) {
    var _def = item_def(_s.def_id);
    if (_def == undefined || data_get(_def, "stack_max", 1) > 1) return undefined;
    var _mat = craft_material_of(_def);
    var _list = (_mat == "") ? undefined : data_bal("craft.salvage.materials." + _mat, undefined);
    if (!is_array(_list) || array_length(_list) == 0) return undefined;
    var _tiers = data_bal("craft.salvage.tier_ilvl", [1]);
    var _tier = 0;
    for (var _t = 1; _t < array_length(_tiers); _t++) if (_s.ilvl >= _tiers[_t]) _tier = _t;
    _tier = min(_tier, array_length(_list) - 1);
    var _inputs = craft__input_value(_s.def_id);
    var _cap = (_inputs >= 0) ? _inputs : item_unit_value(_s) * data_bal("craft.salvage.value_cap_frac", 0.5);
    while (_tier > 0 && item_def(_list[_tier]).value > _cap) _tier -= 1;
    var _mat_value = max(1, item_def(_list[_tier]).value);
    var _units = max(1, round(data_bal("craft.salvage.units." + _s.rarity, 2) * item_quality_mult(_s.quality, "stat")));
    _units = min(_units, floor(_cap / _mat_value));
    var _chance = data_bal("craft.salvage.essence_chance." + _s.rarity, 0);
    var _ess = item_def(data_bal("craft.salvage.essence", "death_essence"));
    var _room = (_inputs >= 0) ? (_cap - _units * _mat_value) : item_unit_value(_s);
    if (_ess == undefined || _ess.value > _room) _chance = 0;
    if (_units <= 0 && _chance <= 0) return undefined;
    return { mat_id: _list[_tier], units: _units, essence_chance: _chance };
}

/// Stacks a salvage gives (rolls the essence).
function craft__salvage_roll(_s, _stream) {
    var _out = [];
    var _i = craft_salvage_info(_s);
    if (_i == undefined) return _out;
    if (_i.units > 0) array_push(_out, item_create(_i.mat_id, _i.units, { stream: _stream }));
    if (_i.essence_chance > 0 && rng_chance(_stream, _i.essence_chance)) {
        array_push(_out, item_create(data_bal("craft.salvage.essence", "death_essence"), 1, { stream: _stream }));
    }
    return _out;
}
