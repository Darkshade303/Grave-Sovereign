// scr_town (IDE folder Society) — Step 43: the 35 settlements. A town never designs anything at run time: it reads its
// offline plot plan (datafiles/world/town_plans/<id>.json, tools/worldgen/town_planner.py) and its plot STATES are the
// truth. Tiles are DERIVED from those states: town_overlay_chunk writes roads, walls and buildings into every overworld
// chunk as it streams in (before the journal), so nothing is stored in world_delta. A tier change recompiles one town
// (time-sliced), swaps its structure instances and refreshes the resident chunks. No per-town per-frame tick.
// Docs: docs/systems/towns.md. Console / selftests: scr_town_dev.

#macro TOWN_OWNER "town"
#macro TOWN_PLAN_DIR "world/town_plans/"

/// Plot states. Append only (saved).
enum PlotState { EMPTY, FOUNDATION, BUILDING, BUILT, DAMAGED, BURNT, RUINED }

/// @function town_init()
/// @description Boot (obj_game Create, after bld_init and save_init): data, plans, one Town per settlement, save module.
function town_init() {
    global.__town = {
        tiers: data_bal("town.tiers", []), progress: data_bal("town.start_progress", 0.4),
        budget_ms: data_bal("town.apply_budget_ms", 3), reload_n: data_bal("town.reload_per_frame", 2),
        log_cap: data_bal("town.event_log_cap", 32),
        types: {}, fallback: {}, towns: {}, ids: [], by_chunk: {}, pinned: {},
        queue: [], reload: [], boot_i: 0, us_last: 0, us_max: 0
    };
    var _G = global.__town;
    var _pt = data_load_json("data/plot_types.json");
    var _rows = is_struct(_pt) ? data_get(_pt, "rows", []) : [];
    for (var _i = 0; _i < array_length(_rows); _i++) _G.types[$ _rows[_i].id] = _rows[_i];
    _G.fallback = is_struct(_pt) ? data_get(_pt, "fallback", {}) : {};
    var _doc = data_load_json("data/towns.json");
    var _tr = is_struct(_doc) ? data_get(_doc, "rows", []) : [];
    for (var _t = 0; _t < array_length(_tr); _t++) {
        var _row = _tr[_t];
        var _id = string(data_get(_row, "id", ""));
        var _plan = data_load_json(TOWN_PLAN_DIR + _id + ".json");
        if (_id == "" || !is_struct(_plan)) { log_error("town", "town_plans/" + _id + ".json missing - town skipped (python tools\\worldgen\\town_planner.py)"); continue; }
        var _T = town_new_record(_row, _plan);
        _G.towns[$ _id] = _T;
        array_push(_G.ids, _id);
        town__index(_T);
    }
    save_register("towns", 1, town__save, town__load, undefined, 50, ["world_delta"]);
    evt_on("structure_ruined", TOWN_OWNER, town__on_ruined);
    log_info("town", string(array_length(_G.ids)) + " towns loaded");
}

/// @function town_shutdown()
function town_shutdown() {
    if (!variable_global_exists("__town")) return;
    evt_off_owner(TOWN_OWNER);
}

/// Chunk -> towns lookup (from the plan rect) and pinned structure uids.
function town__index(_T) {
    var _G = global.__town;
    var _r = _T.plan.rect;
    for (var _cy = _r[1] >> 5; _cy <= (_r[1] + _r[3] - 1) >> 5; _cy++) {
        for (var _cx = _r[0] >> 5; _cx <= (_r[0] + _r[2] - 1) >> 5; _cx++) {
            var _k = string(_cy * 64 + _cx);
            if (_G.by_chunk[$ _k] == undefined) _G.by_chunk[$ _k] = [];
            array_push(_G.by_chunk[$ _k], _T);
        }
    }
    var _plots = _T.plan.plots;
    for (var _i = 0; _i < array_length(_plots); _i++) {
        var _p = _plots[_i];
        if (!_p.pinned) continue;
        var _uid = BLD_GEN_UID + _p.pos[1] * WORLD_TILES + _p.pos[0];
        _G.pinned[$ string(_uid)] = [_T.id, _i];
    }
}

/// @function town_new_record(row, plan)
/// @description A Town struct at its starting tier (also used by the selftests: it registers nothing).
/// @returns {Struct}
function town_new_record(_row, _plan) {
    var _start = data_get(_row, "start_tier", 1);
    var _T = {
        id: _row.id, name_key: "world.settlement." + _row.id, culture: data_get(_row, "culture", "peasant"),
        layout: data_get(_row, "layout", "organic"), faction: data_get(_row, "faction", "commoners"),
        specialisations: data_get(_row, "specialisations", []), wood: data_get(_row, "wood", 0), ore: data_get(_row, "ore", 0), start_tier: _start, max_tier: data_get(_row, "max_tier", _start),
        points: town_start_points(_start), tier: _start, pop_cap: 0, roster: [], guard_roster: [],
        treasury: data_get(_row, "treasury_seed", 0), stock: {},
        relations: [], event_log: [], flags: {}, plan: _plan, plots: [], cells: {}, structs: [], compiled: false, job: undefined
    };
    var _n = data_get(_plan, "neighbours", []);
    for (var _i = 0; _i < array_length(_n); _i++) array_push(_T.relations, { id: _n[_i].id, distance: _n[_i].dist, standing: 0 });
    var _plots = _plan.plots;
    for (var _p = 0; _p < array_length(_plots); _p++) {
        array_push(_T.plots, { def: _plots[_p], state: PlotState.EMPTY, level: 0, stage: 0, target: PlotState.EMPTY });
    }
    town_reconcile(_T, _start);
    return _T;
}

/// @function town_tier_row(tier)
/// @returns {Struct|Undefined} balance town.tiers row
function town_tier_row(_tier) {
    var _L = global.__town.tiers;
    if (array_length(_L) == 0) return undefined;
    return _L[clamp(_tier - 1, 0, array_length(_L) - 1)];
}

/// @function town_start_points(tier)
/// @returns {Real} tier minimum + start_progress x the tier's band
function town_start_points(_tier) {
    var _r = town_tier_row(_tier);
    if (_r == undefined) return 0;
    return floor(_r.points + global.__town.progress * (_r.band_max - _r.points));
}

/// @function town_tier_for(points)
/// @returns {Real} Tier 1..5 from the minimums only (the live tier uses town_pros_next_tier, with hysteresis)
function town_tier_for(_pts) {
    var _L = global.__town.tiers;
    var _t = 1;
    for (var _i = 0; _i < array_length(_L); _i++) if (_pts >= _L[_i].points) _t = _L[_i].tier;
    return _t;
}

/// @function town_get(id)
/// @returns {Struct|Undefined}
function town_get(_id) {
    if (!variable_global_exists("__town")) return undefined;
    return global.__town.towns[$ _id];
}

/// @function town_ids()
/// @returns {Array} Town ids (shared: read-only)
function town_ids() {
    return global.__town.ids;
}

/// @function town_at(tx, ty)
/// @returns {Struct|Undefined} The town whose plan rect covers this overworld tile
function town_at(_tx, _ty) {
    var _L = global.__town.by_chunk[$ string((floor(_ty) >> 5) * 64 + (floor(_tx) >> 5))];
    if (_L == undefined) return undefined;
    for (var _i = 0; _i < array_length(_L); _i++) {
        var _r = _L[_i].plan.rect;
        if (_tx >= _r[0] && _ty >= _r[1] && _tx < _r[0] + _r[2] && _ty < _r[1] + _r[3]) return _L[_i];
    }
    return undefined;
}

/// @function town_shop_tier(shop_row)
/// @returns {Real} The live tier of the shop's town, else the row's town_tier
function town_shop_tier(_d) {
    var _T = town_get(string(data_get(_d, "town", "")));
    return (_T == undefined) ? data_get(_d, "town_tier", 3) : _T.tier;
}

// =====================================================================================
// Plot states
// =====================================================================================

/// Index of the highest chain step for a tier.
function town__level(_def, _tier) {
    var _l = 0;
    for (var _i = 0; _i < array_length(_def.chain); _i++) if (_def.chain[_i].tier <= _tier) _l = _i;
    return _l;
}

/// @function town_reconcile(town, tier)
/// @description Sets every plot to what the tier wants. Burnt / ruined plots inside the tier stay as they are
///              (Steps 51 / 54 own repairs); out-of-tier plots are cleared. Pinned plots never change here.
/// @returns {Array} Changed plot indices
function town_reconcile(_T, _tier) {
    var _changed = [];
    _T.tier = _tier;
    var _r = town_tier_row(_tier);
    _T.pop_cap = (_r == undefined) ? 0 : _r.population[1];
    for (var _i = 0; _i < array_length(_T.plots); _i++) {
        var _P = _T.plots[_i];
        if (_P.def.pinned) {
            if (_P.state == PlotState.EMPTY) _P.state = PlotState.BUILT;
            _P.target = PlotState.BUILT;
            continue;
        }
        var _in = _P.def.min_tier <= _tier;
        var _lvl = _in ? town__level(_P.def, _tier) : 0;
        _P.target = _in ? PlotState.BUILT : PlotState.EMPTY;
        var _st = _P.target;
        if (_in && (_P.state == PlotState.BURNT || _P.state == PlotState.RUINED)) { _st = _P.state; _lvl = _P.level; }
        else if (_in && _P.state == PlotState.DAMAGED && _P.level == _lvl) _st = PlotState.DAMAGED;
        if (_st == _P.state && _lvl == _P.level) continue;
        _P.state = _st;
        _P.level = _lvl;
        _P.stage = 0;
        array_push(_changed, _i);
    }
    return _changed;
}

/// @function town_set_points(id, points)
/// @description Prosperity preview / (Step 51) model entry: tier from points, clamped to max_tier; plots reconciled
///              at once; the tiles follow within a few frames.
/// @returns {Struct|Undefined} {tier, wanted, ops}
function town_set_points(_id, _pts) {
    var _T = town_get(_id);
    if (_T == undefined) return undefined;
    var _G = global.__town;
    _T.points = max(0, floor(_pts));
    town_build_reset(_T);                                                   // Step 51: a preview drops the build queue
    var _wanted = town_tier_for(_T.points);
    var _tier = min(_wanted, _T.max_tier);
    var _old = _T.tier;
    var _before = [];
    for (var _i = 0; _i < array_length(_T.plots); _i++) array_push(_before, _T.plots[_i].state);
    var _ops = town_reconcile(_T, _tier);
    var _n = array_length(_ops) + ((_tier != _old) ? 1 : 0);
    if (_n == 0) return { tier: _tier, wanted: _wanted, ops: 0 };
    for (var _c = 0; _c < array_length(_ops); _c++) {
        var _p = evt_scratch();
        _p.town_id = _id; _p.plot_id = _T.plots[_ops[_c]].def.id;
        _p.old_state = _before[_ops[_c]]; _p.new_state = _T.plots[_ops[_c]].state;
        evt_emit("town_plot_changed", _p);
    }
    if (_tier != _old) {
        var _q = evt_scratch();
        _q.town_id = _id; _q.old_tier = _old; _q.new_tier = _tier; _q.points = _T.points;
        evt_emit("town_tier_changed", _q);
        town_log(_T, "tier " + string(_old) + " -> " + string(_tier));
    }
    town__queue(_T);
    return { tier: _tier, wanted: _wanted, ops: _n };
}

/// @function town_reconcile_staged(town, tier)
/// @description Step 51: a tier-up that builds over time. Targets follow the tier, plot states and levels stay as they are
///              (the build queue raises them); pinned plots as in town_reconcile.
function town_reconcile_staged(_T, _tier) {
    _T.tier = _tier;
    var _r = town_tier_row(_tier);
    _T.pop_cap = (_r == undefined) ? 0 : _r.population[1];
    for (var _i = 0; _i < array_length(_T.plots); _i++) {
        var _P = _T.plots[_i];
        if (_P.def.pinned) {
            if (_P.state == PlotState.EMPTY) _P.state = PlotState.BUILT;
            _P.target = PlotState.BUILT;
        } else _P.target = (_P.def.min_tier <= _tier) ? PlotState.BUILT : PlotState.EMPTY;
    }
}

/// @function town_apply_tier(town, tier, [staged])
/// @description Step 51: the live tier change. staged (a tier-up) only moves the targets and lets the builders raise the plots
///              (scr_town_build); otherwise every plot is reconciled at once. Emits `town_plot_changed` per change and
///              `town_tier_changed` once; the tiles follow through the compile queue.
/// @returns {Real} Plots changed at once
function town_apply_tier(_T, _tier, _staged = false) {
    var _old = _T.tier;
    var _before = [];
    for (var _i = 0; _i < array_length(_T.plots); _i++) array_push(_before, _T.plots[_i].state);
    var _ops = [];
    if (_staged && _tier > _old) town_reconcile_staged(_T, _tier);
    else _ops = town_reconcile(_T, _tier);
    for (var _c = 0; _c < array_length(_ops); _c++) {
        var _p = evt_scratch();
        _p.town_id = _T.id; _p.plot_id = _T.plots[_ops[_c]].def.id;
        _p.old_state = _before[_ops[_c]]; _p.new_state = _T.plots[_ops[_c]].state;
        evt_emit("town_plot_changed", _p);
    }
    if (_tier != _old) {
        var _q = evt_scratch();
        _q.town_id = _T.id; _q.old_tier = _old; _q.new_tier = _tier; _q.points = _T.points;
        evt_emit("town_tier_changed", _q);
        town_log(_T, "tier " + string(_old) + " -> " + string(_tier));
    }
    if (array_length(_ops) > 0) town__queue(_T);
    if (_tier > _old || _staged) town_build_scan(_T);
    return array_length(_ops);
}

/// @function town_set_plot(town, index, state, [stage])
/// @description One plot to one state (Steps 51 / 54; console `town burn`).
/// @returns {Bool}
function town_set_plot(_T, _i, _state, _stage = 0) {
    if (_i < 0 || _i >= array_length(_T.plots)) return false;
    var _P = _T.plots[_i];
    if (_P.def.pinned) fire_pinned_restamp(_T.id, _i, _state);      // Step 54: a scripted building is re-stamped, not recompiled
    var _old = _P.state;
    if (_old == _state && _P.stage == _stage) return false;
    _P.state = _state;
    _P.stage = _stage;
    var _p = evt_scratch();
    _p.town_id = _T.id; _p.plot_id = _P.def.id; _p.old_state = _old; _p.new_state = _state;
    evt_emit("town_plot_changed", _p);
    town__queue(_T);
    return true;
}

/// @function town_log(town, text)
function town_log(_T, _text) {
    array_push(_T.event_log, _text);
    while (array_length(_T.event_log) > global.__town.log_cap) array_delete(_T.event_log, 0, 1);
}

/// Pinned buildings burn through bld (Step 41 raid): the plot state follows.
function town__on_ruined(_pl) {
    var _e = global.__town.pinned[$ string(_pl.uid)];
    if (_e == undefined) return;
    var _T = town_get(_e[0]);
    if (_T != undefined) _T.plots[_e[1]].state = (_pl.state == "burnt") ? PlotState.BURNT : PlotState.RUINED;
}

/// @function town_adopt_pinned()
/// @description After bld_attach on the overworld: pinned plots take the saved state of their structure.
function town_adopt_pinned() {
    var _G = global.__town;
    var _keys = variable_struct_get_names(_G.pinned);
    for (var _i = 0; _i < array_length(_keys); _i++) {
        var _I = bld_instance(real(_keys[_i]));
        if (_I == undefined) continue;
        var _e = _G.pinned[$ _keys[_i]];
        var _T = town_get(_e[0]);
        _T.plots[_e[1]].state = (_I.state == BLD_BURNT) ? PlotState.BURNT : ((_I.state == BLD_RUIN) ? PlotState.RUINED : PlotState.BUILT);
    }
}

/// @function town_hash(id)
/// @description Hash of the town's structure + road set (tier and every plot's state / level / stage).
/// @returns {String}
function town_hash(_id) {
    var _T = town_get(_id);
    if (_T == undefined) return "";
    var _s = string(_T.tier);
    for (var _i = 0; _i < array_length(_T.plots); _i++) {
        var _P = _T.plots[_i];
        _s += "," + string(_P.state * 100 + _P.level * 10 + _P.stage);
    }
    return string_copy(md5_string_utf8(_s), 1, 12);
}

// =====================================================================================
// Compile: plot states -> cell writes per chunk + structure list
// =====================================================================================

function town__job_new(_T) {
    var _units = [];
    var _roads = _T.plan.roads;
    for (var _r = 0; _r < array_length(_roads); _r++) {
        if (_roads[_r].min_tier > _T.tier) continue;
        var _surf = map_terrain_id(_roads[_r].surface_by_tier[_T.tier - 1]);
        for (var _i = 0; _i < array_length(_roads[_r].runs); _i++) array_push(_units, { kind: 0, run: _roads[_r].runs[_i], ter: _surf });
    }
    var _walls = _T.plan.walls;
    for (var _w = 0; _w < array_length(_walls); _w++) {
        var _wl = _walls[_w];
        if (_wl.min_tier > _T.tier) continue;
        var _style = _wl.style_by_tier[$ string(_T.tier)];
        var _set = {};
        for (var _a = 0; _a < array_length(_wl.runs); _a++) {
            var _run = _wl.runs[_a];
            for (var _x = 0; _x < _run[2]; _x++) _set[$ string(_run[1] * 2048 + _run[0] + _x)] = true;
        }
        for (var _b = 0; _b < array_length(_wl.runs); _b++) array_push(_units, { kind: 1, run: _wl.runs[_b], style: _style, set: _set });
    }
    for (var _p = 0; _p < array_length(_T.plots); _p++) {
        if (!_T.plots[_p].def.pinned && _T.plots[_p].state != PlotState.EMPTY) array_push(_units, { kind: 2, plot: _p });
    }
    return { units: _units, i: 0, cells: {}, structs: [] };
}

/// One cell write: terrain / object ids, -1 = keep.
function town__put(_cells, _x, _y, _ter, _obj) {
    var _k = string((_y >> 5) * 64 + (_x >> 5));
    var _L = _cells[$ _k];
    if (_L == undefined) { _L = []; _cells[$ _k] = _L; }
    array_push(_L, (((_y & 31) << 5) | (_x & 31)) | ((_ter + 1) << 10) | ((_obj + 1) << 20));
}

function town__unit(_T, _J, _u) {
    var _cells = _J.cells;
    if (_u.kind == 0) {
        for (var _i = 0; _i < _u.run[2]; _i++) town__put(_cells, _u.run[0] + _i, _u.run[1], _u.ter, 0);
        return;
    }
    if (_u.kind == 1) {
        var _y = _u.run[1];
        for (var _n = 0; _n < _u.run[2]; _n++) {
            var _x = _u.run[0] + _n;
            var _k = _y * 2048 + _x;
            var _no = _u.set[$ string(_k - 2048)] == true;
            var _ea = _u.set[$ string(_k + 1)] == true;
            var _so = _u.set[$ string(_k + 2048)] == true;
            var _we = _u.set[$ string(_k - 1)] == true;
            var _name = _so ? (_u.style + "_wall_m" + string((_no ? 1 : 0) | (_ea ? 2 : 0) | 4 | (_we ? 8 : 0)))
                            : (_u.style + "_face_m" + string((_no ? 1 : 0) | (_ea ? 2 : 0) | (_we ? 4 : 0)));
            town__put(_cells, _x, _y, -1, map_prop_id(_name));
        }
        return;
    }
    town__plot_cells(_T, _J, _T.plots[_u.plot]);
}

function town__plot_cells(_T, _J, _P) {
    var _def = _P.def;
    var _c = _def.chain[clamp(_P.level, 0, array_length(_def.chain) - 1)];
    var _x0 = _def.pos[0] + _c.dx, _y0 = _def.pos[1] + _c.dy;
    var _paint = data_get(_c, "paint", "");
    if (_paint != "") {
        if (_P.state == PlotState.FOUNDATION || _P.state == PlotState.BUILDING) return;
        var _burnt = (_P.state == PlotState.BURNT || _P.state == PlotState.RUINED);
        var _ter = map_terrain_id(_burnt ? "scorched" : _paint);
        var _props = data_get(_c, "props", []);
        var _np = array_length(_props);
        var _grove = (_def.type == "grove" && !_burnt) ? town_forest_grove_props(_T.id, _c.w, _c.h) : undefined;     // Step 51c: planted trees
        var _crops = (_def.type == "field" && !_burnt) ? town_farm_field_props(_T.id, string(_def.id), _c.w, _c.h) : undefined;     // Step 51d: crops
        for (var _py = 0; _py < _c.h; _py++) {
            for (var _px = 0; _px < _c.w; _px++) {
                var _obj = 0;
                if (_grove != undefined) { if (_grove[_py * _c.w + _px] != "") _obj = map_prop_id(_grove[_py * _c.w + _px]); }
                else if (_crops != undefined) { if (_crops[_py * _c.w + _px] != "") _obj = map_prop_id(_crops[_py * _c.w + _px]); }
                else if (_np > 0 && !_burnt && (_px & 1) == 1 && (_py & 1) == 0) _obj = map_prop_id(_props[(_px + _py) mod _np]);
                town__put(_J.cells, _x0 + _px, _y0 + _py, _ter, _obj);
            }
        }
        return;
    }
    var _state = BLD_INTACT;
    if (_P.state == PlotState.BURNT) _state = BLD_BURNT;
    else if (_P.state == PlotState.RUINED || (_P.state == PlotState.BUILDING && _P.stage == 2)) _state = BLD_RUIN;
    var _S = bld_compose(_c.structure, _x0, _y0, _state);
    if (_S == undefined) return;
    var _found = map_prop_id(_S.culture + "_foundation");
    var _scaffold = map_prop_id("scaffold");
    var _unbuilt = (_P.state == PlotState.FOUNDATION || (_P.state == PlotState.BUILDING && _P.stage <= 1));
    for (var _i = 0; _i < _S.w * _S.h; _i++) {
        if (!_S.occ[_i]) continue;
        var _cx = _i mod _S.w, _cy = _i div _S.w;
        var _t = _S.ter[_i], _o = _S.obj[_i];
        var _edge = (_cx == 0 || _cy == 0 || _cx == _S.w - 1 || _cy == _S.h - 1);
        if (_unbuilt) { _t = -1; _o = _edge ? _found : 0; }
        else if (_P.state == PlotState.BUILDING && _P.stage >= 3 && _cy == _S.h - 1 && (_cx == 0 || _cx == _S.w - 1)) _o = _scaffold;
        else if (_P.state == PlotState.DAMAGED && _edge && rng_hash(_x0 + _cx, _y0 + _cy, 4243) mod 4 == 0) {
            var _broken = map_prop_id(map_prop_name(_o) + "_ruin");
            if (_o > 0 && _broken > 0) _o = _broken;
        }
        town__put(_J.cells, _x0 + _cx, _y0 + _cy, _t, _o);
    }
    if (_P.state == PlotState.BUILT || _P.state == PlotState.DAMAGED || _P.state == PlotState.BURNT || _P.state == PlotState.RUINED) {
        array_push(_J.structs, { id: _c.structure, x: _x0, y: _y0, mirror: false, state: _state, town: true });
    }
}

/// Runs a compile job until done or the timer passes t_end (us; -1 = no limit).
function town__job_step(_T, _J, _t_end) {
    var _n = array_length(_J.units);
    while (_J.i < _n) {
        town__unit(_T, _J, _J.units[_J.i]);
        _J.i += 1;
        if (_t_end >= 0 && get_timer() >= _t_end) break;
    }
    return _J.i >= _n;
}

/// @function town_compile_now(town)
/// @description Synchronous compile (boot, load, selftests). Does not touch the map.
function town_compile_now(_T) {
    var _J = town__job_new(_T);
    town__job_step(_T, _J, -1);
    _T.cells = _J.cells;
    _T.structs = _J.structs;
    _T.compiled = true;
    _T.job = undefined;
}

/// @function town_boot_step(budget_ms)
/// @description World load job: compiles towns that need it, a slice per frame.
/// @returns {Bool} True when every town is compiled
function town_boot_step(_budget_ms) {
    var _G = global.__town;
    var _t0 = get_timer();
    var _n = array_length(_G.ids);
    for (var _i = 0; _i < _n; _i++) {
        var _T = _G.towns[$ _G.ids[_i]];
        if (_T.compiled) continue;
        town_compile_now(_T);
        if (get_timer() - _t0 >= _budget_ms * 1000) return false;
    }
    return true;
}

/// @function town_ensure_all()
/// @description Before the overworld is entered: any town not compiled yet is compiled now.
function town_ensure_all() {
    var _G = global.__town;
    _G.queue = [];
    _G.reload = [];
    for (var _i = 0; _i < array_length(_G.ids); _i++) {
        var _T = _G.towns[$ _G.ids[_i]];
        if (!_T.compiled || _T.job != undefined) town_compile_now(_T);
    }
}

/// @function town_gen_structures(base)
/// @returns {Array} The world file's generated structures plus every town's buildings (for bld_attach)
function town_gen_structures(_base) {
    var _G = global.__town;
    var _out = [];
    array_copy(_out, 0, _base, 0, array_length(_base));
    for (var _i = 0; _i < array_length(_G.ids); _i++) {
        var _L = _G.towns[$ _G.ids[_i]].structs;
        for (var _j = 0; _j < array_length(_L); _j++) array_push(_out, _L[_j]);
    }
    return _out;
}

/// @function town_overlay_chunk(cx, cy, buffer)
/// @description Writes the towns' cells into a freshly decoded overworld chunk (map_chunk_install, before the journal).
function town_overlay_chunk(_cx, _cy, _b) {
    var _k = string(_cy * 64 + _cx);
    var _towns = global.__town.by_chunk[$ _k];
    if (_towns == undefined) return;
    for (var _t = 0; _t < array_length(_towns); _t++) {
        var _L = _towns[_t].cells[$ _k];
        if (_L == undefined) continue;
        var _n = array_length(_L);
        for (var _i = 0; _i < _n; _i++) {
            var _v = _L[_i];
            var _o = _v & 1023;
            var _ter = ((_v >> 10) & 1023) - 1;
            var _obj = (_v >> 20) - 1;
            if (_ter >= 0) buffer_poke(_b, MAP_OFF_TERRAIN + _o, buffer_u8, _ter);
            if (_obj >= 0) buffer_poke(_b, MAP_OFF_OBJECT + (_o << 1), buffer_u16, _obj);
        }
    }
}

// =====================================================================================
// Apply queue
// =====================================================================================

/// @function town_recompile(id)
/// @description Re-derives the town's tiles (a painted plot's picture changed, e.g. the grove). Cheap to call: it only queues.
function town_recompile(_id) {
    var _T = town_get(_id);
    if (_T != undefined && _T.compiled) town__queue(_T);
}

function town__queue(_T) {
    var _G = global.__town;
    _T.job = town__job_new(_T);
    for (var _i = 0; _i < array_length(_G.queue); _i++) if (_G.queue[_i] == _T.id) return;
    array_push(_G.queue, _T.id);
}

/// @function town_update()
/// @description obj_game Step (overworld active): one compile slice (town.apply_budget_ms), then up to
///              town.reload_per_frame chunk refreshes (re-bakes obey the renderer's own limit). Idle cost ~0.
function town_update() {
    var _G = global.__town;
    if (array_length(_G.queue) == 0 && array_length(_G.reload) == 0) return;
    if (!world_maps_active() || world_maps_current_id() != WMAPS_OVERWORLD) return;
    var _t0 = get_timer();
    if (array_length(_G.queue) > 0) {
        var _T = _G.towns[$ _G.queue[0]];
        if (_T.job == undefined || town__job_step(_T, _T.job, _t0 + _G.budget_ms * 1000)) {
            if (_T.job != undefined) town__commit(_T);
            array_delete(_G.queue, 0, 1);
        }
    } else {
        var _M = world_maps_map();
        var _done = 0;
        while (array_length(_G.reload) > 0 && _done < _G.reload_n) {
            var _ci = array_pop(_G.reload);
            if (world_stream_refresh_chunk(_ci mod _M.cw, _ci div _M.cw)) _done += 1;
        }
        if (array_length(_G.reload) == 0) world_stream_flush_events();
    }
    _G.us_last = get_timer() - _t0;
    _G.us_max = max(_G.us_max, _G.us_last);
}

function town__struct_key(_s) {
    return _s.id + "@" + string(_s.x) + "," + string(_s.y) + ":" + string(_s.state);
}

/// A finished compile becomes the truth: structures swapped, stale door edits dropped, resident chunks queued.
function town__commit(_T) {
    var _G = global.__town;
    var _J = _T.job;
    var _old = _T.structs;
    _T.cells = _J.cells;
    _T.structs = _J.structs;
    _T.compiled = true;
    _T.job = undefined;
    var _keep = {};
    for (var _i = 0; _i < array_length(_T.structs); _i++) _keep[$ town__struct_key(_T.structs[_i])] = true;
    var _had = {};
    var _M = world_maps_map();
    for (var _o = 0; _o < array_length(_old); _o++) {
        var _s = _old[_o];
        var _k = town__struct_key(_s);
        if (_keep[$ _k] == true) { _had[$ _k] = true; continue; }
        var _I = bld_instance(BLD_GEN_UID + _s.y * WORLD_TILES + _s.x);
        if (_I != undefined) {
            map_journal_erase_rect(_M, _I.x, _I.y, _I.x + _I.w - 1, _I.y + _I.h - 1);
            bld_gen_remove(_I.uid);
        }
    }
    for (var _n = 0; _n < array_length(_T.structs); _n++) {
        if (_had[$ town__struct_key(_T.structs[_n])] != true) bld_gen_add(_T.structs[_n]);
    }
    var _r = _T.plan.rect;
    for (var _cy = _r[1] >> 5; _cy <= (_r[1] + _r[3] - 1) >> 5; _cy++) {
        for (var _cx = _r[0] >> 5; _cx <= (_r[0] + _r[2] - 1) >> 5; _cx++) {
            if (map_chunk_resident(_M, _cx, _cy)) array_push(_G.reload, _cy * _M.cw + _cx);
        }
    }
}

// =====================================================================================
// Slots for Steps 44 / 46
// =====================================================================================

/// @function town_slots(id)
/// @description Homes, jobs, points of interest and guard posts of the town as it stands. Allocates: not per frame.
/// @returns {Struct|Undefined} {beds: [{x, y, plot}], work: [{x, y, plot, job, shift}], poi: [{x, y, kind}], posts: [...], shelter}
function town_slots(_id) {
    var _T = town_get(_id);
    if (_T == undefined) return undefined;
    var _G = global.__town;
    var _out = { beds: [], work: [], poi: [], posts: [], shelter: 0 };
    for (var _i = 0; _i < array_length(_T.plots); _i++) {
        var _P = _T.plots[_i];
        if (_P.state != PlotState.BUILT && _P.state != PlotState.DAMAGED) continue;
        var _def = _P.def;
        var _c = _def.chain[clamp(_P.level, 0, array_length(_def.chain) - 1)];
        var _x0 = _def.pos[0] + _c.dx, _y0 = _def.pos[1] + _c.dy;
        var _type = _G.types[$ _def.type];
        if (_type != undefined) _out.shelter += _type.shelter;
        var _sid = data_get(_c, "structure", "");
        if (_sid == "") {
            if (_type == undefined || !is_array(_def.door)) continue;
            var _art = _G.fallback[$ _T.culture] ?? ((_T.culture == "imperial") ? "imperial" : "peasant");
            var _ws = _type.chain[$ _art][0].work_slots;
            for (var _w = 0; _w < array_length(_ws); _w++) array_push(_out.work, { x: _def.door[0], y: _def.door[1], plot: _def.id, job: _ws[_w].job, shift: _ws[_w].shift });
            continue;
        }
        var _row = data_row("structures", _sid);
        if (_row == undefined) continue;
        var _an = data_get(_row, "anchors", []);
        for (var _a = 0; _a < array_length(_an); _a++) {
            var _A = _an[_a];
            var _ax = _x0 + _A.at[0], _ay = _y0 + _A.at[1];
            if (_A.type == "bed") array_push(_out.beds, { x: _ax, y: _ay, plot: _def.id });
            else if (_A.type == "work" || _A.type == "counter") array_push(_out.work, { x: _ax, y: _ay, plot: _def.id, job: data_get(_A, "job", ""), shift: "day" });
            else if (_A.type == "seat" || _A.type == "altar" || _A.type == "storage") array_push(_out.poi, { x: _ax, y: _ay, kind: _A.type });
        }
    }
    var _anchors = _T.plan.anchors;
    for (var _n = 0; _n < array_length(_anchors); _n++) {
        var _q = _anchors[_n];
        if (_q.min_tier > _T.tier) continue;
        var _e = { x: _q.pos[0], y: _q.pos[1], kind: _q.kind };
        if (_q.kind == "gate_post" || _q.kind == "patrol_post") array_push(_out.posts, _e);
        else array_push(_out.poi, _e);
    }
    return _out;
}

// =====================================================================================
// Save module `towns` (order 50)
// =====================================================================================

/// @function town_export(town)
/// @description One town's saved form (ids and numbers only).
/// @returns {Struct}
function town_export(_T) {
    var _p = array_create(array_length(_T.plots), 0);
    for (var _i = 0; _i < array_length(_T.plots); _i++) _p[_i] = _T.plots[_i].state * 100 + _T.plots[_i].level * 10 + _T.plots[_i].stage;
    return { points: _T.points, tier: _T.tier, treasury: _T.treasury, plots: _p, log: util_deep_copy(_T.event_log), flags: util_deep_copy(_T.flags) };
}

/// @function town_import(town, data)
/// @description undefined data = new game (start tier). A plan that changed size is rebuilt from the saved points.
function town_import(_T, _d) {
    for (var _i = 0; _i < array_length(_T.plots); _i++) {
        _T.plots[_i].state = PlotState.EMPTY;
        _T.plots[_i].level = 0;
        _T.plots[_i].stage = 0;
    }
    var _is = is_struct(_d);
    _T.points = _is ? data_get(_d, "points", town_start_points(_T.start_tier)) : town_start_points(_T.start_tier);
    var _tier = clamp(_is ? data_get(_d, "tier", _T.start_tier) : _T.start_tier, 1, _T.max_tier);
    town_reconcile(_T, _tier);
    _T.event_log = _is ? util_deep_copy(data_get(_d, "log", [])) : [];
    _T.flags = _is ? util_deep_copy(data_get(_d, "flags", {})) : {};
    var _row_tr = _is ? data_get(_d, "treasury", _T.treasury) : _T.treasury;
    _T.treasury = _row_tr;
    var _p = _is ? data_get(_d, "plots", []) : [];
    if (array_length(_p) == array_length(_T.plots)) {
        for (var _n = 0; _n < array_length(_p); _n++) {
            _T.plots[_n].state = clamp(_p[_n] div 100, PlotState.EMPTY, PlotState.RUINED);
            _T.plots[_n].level = (_p[_n] div 10) mod 10;
            _T.plots[_n].stage = _p[_n] mod 10;
        }
    } else if (_is) log_warn("town", _T.id + ": the plan changed since this save - plots rebuilt from the tier");
    _T.compiled = false;
    _T.job = undefined;
}

function town__save() {
    var _G = global.__town;
    var _out = {};
    for (var _i = 0; _i < array_length(_G.ids); _i++) _out[$ _G.ids[_i]] = town_export(_G.towns[$ _G.ids[_i]]);
    return { format: 1, towns: _out };
}

function town__load(_data, _bufs) {
    var _G = global.__town;
    if (_data != undefined && (!is_struct(_data) || !is_struct(_data[$ "towns"]))) throw ("towns: malformed data");
    _G.queue = [];
    _G.reload = [];
    for (var _i = 0; _i < array_length(_G.ids); _i++) {
        town_import(_G.towns[$ _G.ids[_i]], (_data == undefined) ? undefined : _data.towns[$ _G.ids[_i]]);
    }
}
