// scr_town_forest (Society): Step 51c. Managed forests of the lumberyard towns.
//
// Only a wooded town (towns.json `forestry`, >= 100 trees within 60 tiles) has a lumberyard and a grove. Its timber comes from
// trees: the wild forest (counted from the baked world, x `wild_factor`, regrows slowly, never felled below `wild_floor`) and the
// managed trees the foresters plant. A planted tree is a sapling, then young, then mature after `mature_days` (2 years); only
// mature trees are felled, managed ones first.
//
// Planting plan (once a day, `town_forest_plant_target`): the town fells `demand` trees a day (28-day average). To fell as many
// every season, as many trees as `demand x mature_days / survive` must be growing, so the foresters plant
// `demand / survive x ratio` a day, ratio = growing trees wanted / growing trees now, clamped to 0.5 .. 2. At most
// `plant_per_forester` a forester and a day; none above `pipeline_max`. The town never plans more than it can cut.
//
// Economy coupling: `econ_cap_set(town, "timber", mature+usable wild trees x timber_per_tree / sustain_days)` every day (the row
// cannot make more than the trees allow), and the day's `timber_made` of `econ_day_summary` fells that many trees' worth.
// The grove plot (a painted plot) shows the managed trees: `town_forest_grove_props` gives the props of its cells.
//
// Saved in module `forest` (v1). Nothing here is random: slots are ordered by a fixed permutation.

#macro FOREST_OWNER "town_forest"

/// @function town_forest_init()
function town_forest_init() {
    var _wood = data_bal("forestry.timber_per_tree", 6);
    global.__forest = {
        towns: {},
        tpt: max(0.1, _wood), mature: max(2, data_bal("forestry.mature_days", 224)), young: max(1, data_bal("forestry.young_days", 112)),
        survive: clamp(data_bal("forestry.survive", 0.85), 0.1, 1), wild_factor: data_bal("forestry.wild_factor", 2.0),
        regrow: data_bal("forestry.wild_regrow_year", 0.02), floor: clamp(data_bal("forestry.wild_floor", 0.25), 0, 0.9),
        sustain: max(1, data_bal("forestry.sustain_days", 14)), per_forester: data_bal("forestry.plant_per_forester", 6),
        ema_days: max(2, data_bal("forestry.ema_days", 28)), pipe_max: data_bal("forestry.pipeline_max", 900),
        r_min: data_bal("forestry.ratio_min", 0.5), r_max: data_bal("forestry.ratio_max", 2.0),
        vis_full: max(10, data_bal("forestry.visible_full", 300)), stump_days: data_bal("forestry.stump_days", 28),
        regraph: max(1, data_bal("forestry.regraph_days", 7)), seed_per_day: data_bal("economy.production.timber_seed", 6)
    };
    save_register("forest", 1, town_forest__save, town_forest__load, undefined, 160, ["towns", "economy", "prosperity"]);
    sim_hook_register("town_forest", "day", 405, town_forest__day_hook);
    evt_on("econ_day_summary", FOREST_OWNER, town_forest__on_summary);
}

/// @function town_forest_shutdown()
function town_forest_shutdown() {
    if (!variable_global_exists("__forest")) return;
    evt_off_owner(FOREST_OWNER);
}

/// @function town_forest_reset()
function town_forest_reset() {
    if (variable_global_exists("__forest")) global.__forest.towns = {};
}

/// @function town_forest_is(town_id)
/// @returns {Bool} True when the town is a forestry town with a standing lumberyard
function town_forest_is(_id) {
    var _T = town_get(_id);
    if (_T == undefined) return false;
    if (!array_contains(_T.specialisations, "forestry")) return false;
    for (var _i = 0; _i < array_length(_T.plots); _i++) {
        var _P = _T.plots[_i];
        if (_P.def.type == "lumberyard" && (_P.state == PlotState.BUILT || _P.state == PlotState.DAMAGED)) return true;
    }
    return false;
}

function town_forest__new(_id) {
    var _G = global.__forest;
    var _w = max(0, floor(town_get(_id).wood * _G.wild_factor));
    return { wild: _w, wild0: _w, coh: [], ema: _G.seed_per_day / _G.tpt * 0.5, plan_acc: 0, planted: 0, felled: 0, stumps: [], last_day: -1,
             vis_day: -999, vis: "", cleared: [], real: [] };
}

/// @function town_forest_state(town_id)
/// @returns {Struct|Undefined} The forest of the town (created on first use), undefined for a town without forestry
function town_forest_state(_id) {
    var _G = global.__forest;
    var _S = _G.towns[$ _id];
    if (_S != undefined) return _S;
    var _tw = town_get(_id);
    if (_tw == undefined || !array_contains(_tw.specialisations, "forestry")) return undefined;
    _S = town_forest__new(_id);
    _G.towns[$ _id] = _S;
    return _S;
}

// =====================================================================================
// Pure rules
// =====================================================================================

/// @function town_forest_stage(age_days)
/// @returns {Real} 0 sapling, 1 young, 2 mature. Pure.
function town_forest_stage(_age) {
    var _G = global.__forest;
    return (_age >= _G.mature) ? 2 : ((_age >= _G.young) ? 1 : 0);
}

/// @function town_forest_counts(state, day)
/// @returns {Struct} {sap, young, mature, pipeline} managed trees by stage and all growing ones. Pure.
function town_forest_counts(_S, _day) {
    var _c = { sap: 0, young: 0, mature: 0, pipeline: 0 };
    for (var _i = 0; _i < array_length(_S.coh); _i++) {
        var _st = town_forest_stage(_day - _S.coh[_i][0]);
        if (_st == 2) _c.mature += _S.coh[_i][1];
        else { if (_st == 1) _c.young += _S.coh[_i][1]; else _c.sap += _S.coh[_i][1]; }
    }
    _c.pipeline = _c.sap + _c.young;
    return _c;
}

/// @function town_forest_plant_target(demand, growing)
/// @description Trees to plant a day so the town can fell `demand` trees a day every season: it needs demand x mature_days /
///              survive trees growing; ratio = wanted / growing now (0.5 .. 2); nothing above `pipeline_max`. Pure.
/// @returns {Real}
function town_forest_plant_target(_demand, _growing) {
    var _G = global.__forest;
    if (_growing >= _G.pipe_max) return 0;
    var _rate = _demand / _G.survive;
    var _want = _rate * _G.mature;
    var _ratio = clamp(_want / max(1, _growing), _G.r_min, _G.r_max);
    return _rate * _ratio;
}

/// @function town_forest_cap(state, day)
/// @description Timber a day the trees allow: mature trees plus the wild ones above the floor, x timber_per_tree, spread over
///              `sustain_days`. Pure on the state.
/// @returns {Real}
function town_forest_cap(_S, _day) {
    var _G = global.__forest;
    var _m = town_forest_counts(_S, _day).mature;
    var _w = max(0, _S.wild - _G.floor * _S.wild0);
    return (_m + _w) * _G.tpt / _G.sustain;
}

/// @function town_forest_fell(state, trees, day)
/// @description Fells `trees`: the oldest mature managed ones first, then wild trees down to the floor. Returns the trees
///              actually felled.
/// @returns {Real}
function town_forest_fell(_S, _trees, _day) {
    var _G = global.__forest;
    var _left = _trees;
    for (var _i = 0; _i < array_length(_S.coh) && _left > 0.0001; _i++) {
        if (town_forest_stage(_day - _S.coh[_i][0]) < 2) continue;
        var _t = min(_left, _S.coh[_i][1]);
        _S.coh[_i][1] -= _t;
        _left -= _t;
    }
    for (var _k = array_length(_S.coh) - 1; _k >= 0; _k--) if (_S.coh[_k][1] <= 0.0001) array_delete(_S.coh, _k, 1);
    var _wild = max(0, _S.wild - _G.floor * _S.wild0);
    var _w = min(_left, _wild);
    _S.wild -= _w;
    _left -= _w;
    var _done = _trees - _left;
    _S.felled += _done;
    if (_done >= 1) array_push(_S.stumps, [_day, floor(_done)]);
    return _done;
}

// =====================================================================================
// Daily
// =====================================================================================

function town_forest__on_summary(_pl) {
    var _S = (variable_global_exists("__forest")) ? town_forest_state(_pl.town_id) : undefined;
    if (_S == undefined || !town_forest_is(_pl.town_id)) return;
    var _G = global.__forest;
    var _trees = data_get(_pl, "timber_made", 0) / _G.tpt;
    _S.ema += (_trees - _S.ema) * 2 / (_G.ema_days + 1);
    if (_trees > 0) town_forest_fell(_S, _trees, clock_day_index());
}

/// @function town_forest_foresters(town_id)
/// @returns {Real} Living foresters of the town
function town_forest_foresters(_id) {
    var _L = npc_town_list(_id);
    var _n = 0;
    for (var _i = 0; _i < array_length(_L); _i++) if (!_L[_i].dead && _L[_i].job == "forester") _n += 1;
    return _n;
}

/// @function town_forest_update(town_id, day)
/// @description One town's day: the wild forest regrows, stumps age, the foresters plant, the timber limit for the economy is
///              set, and the grove is re-drawn when its picture changed. Once per game day.
function town_forest_update(_id, _day) {
    var _G = global.__forest;
    var _S = town_forest_state(_id);
    if (_S == undefined || _S.last_day >= _day) return;
    _S.last_day = _day;
    if (!town_forest_is(_id)) { econ_cap_set(_id, "timber", -1); return; }
    _S.wild = min(_S.wild0, _S.wild + _S.wild0 * _G.regrow / CLOCK_YEAR_DAYS);
    while (array_length(_S.stumps) > 0 && _day - _S.stumps[0][0] > _G.stump_days) array_delete(_S.stumps, 0, 1);
    // planting
    var _c = town_forest_counts(_S, _day);
    var _cap = town_forest_foresters(_id) * _G.per_forester;
    _S.plan_acc += min(_cap, town_forest_plant_target(_S.ema, _c.pipeline));
    var _n = floor(_S.plan_acc);
    if (_n > 0) {
        _S.plan_acc -= _n;
        var _last = array_length(_S.coh) - 1;
        if (_last >= 0 && _S.coh[_last][0] == _day) _S.coh[_last][1] += _n;
        else array_push(_S.coh, [_day, _n]);
        _S.planted += _n;
    }
    econ_cap_set(_id, "timber", town_forest_cap(_S, _day));
    town_forest_grow_real(_S, _day);
    // the grove picture
    if (_day - _S.vis_day >= _G.regraph) {
        var _sig = town_forest__signature(_S, _day);
        if (_sig != _S.vis) {
            _S.vis = _sig;
            _S.vis_day = _day;
            town_recompile(_id);
        }
    }
}

function town_forest__day_hook(_now, _state) {
    if (!global.__npc.generated) return true;
    var _day = _now div CLOCK_DAY;
    var _ids = town_ids();
    for (var _i = 0; _i < array_length(_ids); _i++) {
        if (town_forest_state(_ids[_i]) != undefined) town_forest_update(_ids[_i], _day);
    }
    return true;
}

// =====================================================================================
// Real trees of the world: cleared stumps, saplings the foresters plant, growth
// =====================================================================================

/// @function town_forest_note_cleared(town_id, tx, ty)
/// @description A woodcutter dug a stump out: the tile is free for a forester to plant (at most 80 wait).
function town_forest_note_cleared(_id, _tx, _ty) {
    var _S = variable_global_exists("__forest") ? town_forest_state(_id) : undefined;
    if (_S == undefined) return;
    if (array_length(_S.cleared) >= 80) array_delete(_S.cleared, 0, 1);
    array_push(_S.cleared, [_tx, _ty]);
}

/// @function town_forest_take_cleared(town_id)
/// @description The oldest cleared tile, taken off the list (the forester who takes it plants there).
/// @returns {Array|Undefined} [tile x, tile y]
function town_forest_take_cleared(_id) {
    var _S = variable_global_exists("__forest") ? town_forest_state(_id) : undefined;
    if (_S == undefined || array_length(_S.cleared) == 0) return undefined;
    var _t = _S.cleared[0];
    array_delete(_S.cleared, 0, 1);
    return _t;
}

/// @function town_forest_tree_prop(stage, tx, ty)
/// @description The prop of a planted tree: 0 sapling, 1 young, 2 mature (the species by a hash of the tile). Pure.
/// @returns {String}
function town_forest_tree_prop(_stage, _tx, _ty) {
    static _species = ["oak_1", "birch_1", "pine_1", "oak_2"];
    if (_stage == 0) return "bush_1";
    if (_stage == 1) return "bush_2";
    return _species[rng_hash(_tx, _ty, 8821) mod array_length(_species)];
}

/// @function town_forest_plant_real(town_id, tx, ty)
/// @description A forester plants a sapling on a free tile: the world gets a young bush there (a journaled edit) and the tree is
///              followed until it is mature. Returns false when the tile is not free or not loaded.
/// @returns {Boolean}
function town_forest_plant_real(_id, _tx, _ty) {
    var _S = variable_global_exists("__forest") ? town_forest_state(_id) : undefined;
    var _M = world_maps_map();
    if (_S == undefined || _M == undefined || map_get_object(_M, _tx, _ty) != 0) return false;
    if (array_length(_S.real) >= data_bal("forestry.plant_cap", 150)) return false;
    if (!map_set_object(_M, _tx, _ty, map_prop_id(town_forest_tree_prop(0, _tx, _ty)))) return false;
    array_push(_S.real, [_tx, _ty, clock_day_index(), 0]);
    log_info("forest", _id + ": sapling planted at " + string(_tx) + "," + string(_ty) + " (" + string(array_length(_S.real)) + " growing)");
    return true;
}

/// @function town_forest_grow_real(state, day)
/// @description Planted trees grow: sapling -> young after `young_days`, young -> mature after `mature_days`. An edit needs the
///              chunk loaded and the old prop still on the tile; otherwise it waits for the next day. A tree felled meanwhile is forgotten.
function town_forest_grow_real(_S, _day) {
    var _G = global.__forest;
    var _M = world_maps_map();
    if (_M == undefined) return;
    for (var _i = array_length(_S.real) - 1; _i >= 0; _i--) {
        var _r = _S.real[_i];
        var _age = _day - _r[2];
        var _want = (_age >= _G.mature) ? 2 : ((_age >= _G.young) ? 1 : 0);
        if (_want == _r[3]) continue;
        var _cur = map_get_object(_M, _r[0], _r[1]);
        var _have = map_prop_id(town_forest_tree_prop(_r[3], _r[0], _r[1]));
        if (_cur != _have) {
            // not what we planted: felled, burnt or replaced -> forget it (a mature one becomes an ordinary tree)
            if (_cur == 0 || _r[3] < 2) { array_delete(_S.real, _i, 1); continue; }
        }
        if (map_set_object(_M, _r[0], _r[1], map_prop_id(town_forest_tree_prop(_want, _r[0], _r[1])))) {
            _r[3] = _want;
            if (_want == 2) array_delete(_S.real, _i, 1);                // a grown tree is an ordinary tree of the forest
        }
    }
}

// =====================================================================================
// The grove (a painted plot): which prop stands in which cell
// =====================================================================================

/// The picture of the grove: visible trees by stage ({s, y, m}) and stumps ({st}).
function town_forest__picture(_S, _day) {
    var _G = global.__forest;
    var _c = town_forest_counts(_S, _day);
    var _tot = _c.sap + _c.young + _c.mature;
    var _slots = town_forest_slots();
    var _vis = (_tot <= 0) ? 0 : clamp(ceil(_tot / _G.vis_full * _slots), 1, _slots);
    var _m = (_tot > 0) ? round(_vis * _c.mature / _tot) : 0;
    var _y = (_tot > 0) ? round(_vis * _c.young / _tot) : 0;
    var _st = 0;
    for (var _i = 0; _i < array_length(_S.stumps); _i++) _st += _S.stumps[_i][1];
    return { m: _m, y: _y, s: _vis - _m - _y, st: min(_st, _slots - _vis, 4) };
}

/// The picture as text: changes only when the picture does.
function town_forest__signature(_S, _day) {
    var _p = town_forest__picture(_S, _day);
    return string(_p.s) + "/" + string(_p.y) + "/" + string(_p.m) + "/" + string(_p.st);
}

/// @function town_forest_slots()
/// @returns {Real} Tree places of a grove: every second cell of every second row of its 10 x 7 plot
function town_forest_slots() { return 5 * 4; }

/// @function town_forest_grove_props(town_id, w, h)
/// @description The props of the grove's cells (row by row, "" for none), from the signature. Slot order is a fixed permutation,
///              so the same picture always puts the same tree in the same place.
/// @returns {Array<String>}
function town_forest_grove_props(_id, _w, _h) {
    var _out = array_create(_w * _h, "");
    var _S = variable_global_exists("__forest") ? town_forest_state(_id) : undefined;
    if (_S == undefined) return _out;
    var _p = town_forest__picture(_S, clock_day_index());
    var _ns = _p.s, _ny = _p.y, _nm = _p.m, _nt = _p.st;
    var _slots = town_forest_slots();
    var _mature = ["oak_1", "birch_1", "pine_1", "oak_2"];
    for (var _k = 0; _k < _slots; _k++) {
        var _slot = (_k * 7) mod _slots;                 // 7 and 20 share no factor: a fixed permutation
        var _px = 1 + (_slot mod 5) * 2, _py = (_slot div 5) * 2;
        if (_px >= _w || _py >= _h) continue;
        var _name = "";
        if (_k < _nm) _name = _mature[(_px + _py * 3) mod array_length(_mature)];
        else if (_k < _nm + _ny) _name = "bush_1";
        else if (_k < _nm + _ny + _ns) _name = "tall_grass_1";
        else if (_k < _nm + _ny + _ns + _nt) _name = "stump_1";
        _out[_py * _w + _px] = _name;
    }
    return _out;
}

// =====================================================================================
// Save
// =====================================================================================

/// @function town_forest_export()
/// @returns {Struct}
function town_forest_export() {
    var _G = global.__forest;
    var _out = {};
    var _ids = variable_struct_get_names(_G.towns);
    array_sort(_ids, true);
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _S = _G.towns[$ _ids[_i]];
        _out[$ _ids[_i]] = util_deep_copy({ wild: _S.wild, wild0: _S.wild0, coh: _S.coh, ema: _S.ema, plan_acc: _S.plan_acc, planted: _S.planted,
                                            felled: _S.felled, stumps: _S.stumps, last_day: _S.last_day, vis_day: _S.vis_day, vis: _S.vis, cleared: _S.cleared, real: _S.real });
    }
    return { format: 1, towns: _out };
}

function town_forest__save() { return town_forest_export(); }

/// @function town_forest_import(data)
function town_forest_import(_d) {
    town_forest_reset();
    if (!is_struct(_d)) return;
    var _tw = data_get(_d, "towns", {});
    var _ids = variable_struct_get_names(_tw);
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _S = town_forest_state(_ids[_i]);
        if (_S == undefined) continue;
        var _s = _tw[$ _ids[_i]];
        var _k = variable_struct_get_names(_s);
        for (var _j = 0; _j < array_length(_k); _j++) if (variable_struct_exists(_S, _k[_j])) _S[$ _k[_j]] = util_deep_copy(_s[$ _k[_j]]);
    }
}

function town_forest__load(_d, _bufs) { town_forest_import(_d); }


/// @function town_forest__plantable(map, town, state, tx, ty, gap)
/// @description A free patch of open ground for a sapling: grass, meadow, heath, forest floor or bare earth, nothing standing on it or
///              beside it, walkable on the south side (the planter kneels there), no sapling of this forest next to it, and at least
///              `gap` tiles from every plot of the town (no trees in front of the houses). Needs the chunk loaded.
/// @returns {Bool}
function town_forest__plantable(_M, _T, _S, _tx, _ty, _gap) {
    static _ok = undefined;
    if (_ok == undefined) {
        _ok = {};
        var _nm = ["forest_floor", "grass_dry", "grass_lush", "meadow", "moor_heather", "dirt"];
        for (var _i = 0; _i < array_length(_nm); _i++) _ok[$ string(map_terrain_id(_nm[_i]))] = true;
    }
    if (_ok[$ string(map_get_terrain(_M, _tx, _ty))] != true) return false;
    if (map_cost_in(_M, _tx, _ty) >= MAP_COST_BLOCKED || map_cost_in(_M, _tx, _ty + 1) >= MAP_COST_BLOCKED) return false;
    for (var _dy = -1; _dy <= 1; _dy++) for (var _dx = -1; _dx <= 1; _dx++) {
        if (map_get_object(_M, _tx + _dx, _ty + _dy) != 0 || map_get_above(_M, _tx + _dx, _ty + _dy) != 0) return false;
    }
    for (var _r = 0; _r < array_length(_S.real); _r++) if (abs(_S.real[_r][0] - _tx) <= 1 && abs(_S.real[_r][1] - _ty) <= 1) return false;
    for (var _p = 0; _p < array_length(_T.plots); _p++) {
        var _P = _T.plots[_p];
        var _c = _P.def.chain[clamp(_P.level, 0, array_length(_P.def.chain) - 1)];
        var _x0 = _P.def.pos[0] + _c.dx, _y0 = _P.def.pos[1] + _c.dy;
        var _ex = max(_x0 - _tx, 0, _tx - (_x0 + _c.w - 1));
        var _ey = max(_y0 - _ty, 0, _ty - (_y0 + _c.h - 1));
        if (sqrt(_ex * _ex + _ey * _ey) < _gap) return false;
    }
    return true;
}

/// @function town_forest_plant_spot(town_id, centre_tx, centre_ty, k)
/// @description A place for a forester or a helping woodcutter to plant: 14-44 tiles from the yard (balance forestry.plant_min/max), a
///              hash of `k` picks the direction and distance, up to 30 tries; at least `plant_gap` (10) tiles from any building.
///              Never random. Only tiles of loaded chunks qualify.
/// @returns {Array|Undefined} [tile x, tile y]
function town_forest_plant_spot(_id, _cx, _cy, _k) {
    var _S = variable_global_exists("__forest") ? town_forest_state(_id) : undefined;
    var _T = town_get(_id);
    var _M = world_maps_map();
    if (_S == undefined || _T == undefined || _M == undefined || array_length(_S.real) >= data_bal("forestry.plant_cap", 150)) return undefined;
    var _gap = data_bal("forestry.plant_gap", 10), _lo = data_bal("forestry.plant_min", 14), _hi = max(_lo + 1, data_bal("forestry.plant_max", 44));
    for (var _i = 0; _i < 30; _i++) {
        var _h = rng_hash(_k, _i, 7753);
        var _r = _lo + (_h mod (_hi - _lo + 1));
        var _a = (_h div 64) mod 360;
        var _tx = round(_cx + lengthdir_x(_r, _a)), _ty = round(_cy + lengthdir_y(_r, _a));
        if (town_forest__plantable(_M, _T, _S, _tx, _ty, _gap)) return [_tx, _ty];
    }
    return undefined;
}
