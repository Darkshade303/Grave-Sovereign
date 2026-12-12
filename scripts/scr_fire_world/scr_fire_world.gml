// scr_fire_world (IDE folder Society) — Step 54: what fire does. Burnt shells and ruins, prosperity, timber, arson,
// residents (casualties, firefighting, homeless), scorched ground, items and bodies in the flames, the hero's torch,
// bucket and thrown items, flames and light. The simulation itself is scr_fire. Docs: docs/systems/fire.md.

/// @function fire_world_init()
/// @description Boot, after fire_init: the use effect of thrown fire items, the draw pass and its sprites.
function fire_world_init() {
    static _civic = ["chapel", "temple", "cathedral", "guild_hall", "manor", "barracks", "bank", "university", "arena", "mage_tower"];
    global.__firew = {
        civic: _civic, drawer: rq_drawer_register("fire", fire__draw), draw: [], lights: array_create(data_bal("fire.lights", 16), -1),
        light_t: 0, scratch: [], write_t: 0, warned: false
    };
    inv_effect_register("throw_fire", fire__fx_throw);
    render_register(RenderPass.ENTITIES, FIRE_OWNER, fire__submit, 25);
}

/// @function fire_world_reset()
function fire_world_reset() {
    if (!variable_global_exists("__firew")) return;
    var _W = global.__firew;
    for (var _i = 0; _i < array_length(_W.lights); _i++) _W.lights[_i] = -1;
    _W.draw = [];
}

// =====================================================================================
// Structures
// =====================================================================================

/// A building caught: the town is alarmed, people react, witnesses remember, the hero's arson is reported.
/// @function fire_world_structure_lit(entry)
function fire_world_structure_lit(_e) {
    var _px = (_e.tx + _e.w * 0.5) * TILE, _py = (_e.ty + _e.h * 0.5) * TILE;
    if (_e.igniter >= 0 && fire__is_hero_side(_e.igniter) && _e.src != "spread") crime_commit("arson", 0, -1, _px, _py, WMAPS_OVERWORLD);
    if (_e.town == "") return;
    var _T = town_get(_e.town);
    if (_T == undefined || (_T.flags[$ "fire_active"] ?? false)) return;
    _T.flags[$ "fire_active"] = true;
    global.__fire.fighters[$ _e.town] = fire__fighters(_T);
    npc_witness("fire", -1, _px, _py, WMAPS_OVERWORLD, 12 * TILE);
    evt_emit("town_fire_alarm", { town_id: _e.town, active: true });
    raid__kick_town(_e.town);
    raid_toast(T("fire.toast.alarm", [raid_dir__town_name(_e.town)]), "warn");
}

function fire__is_hero_side(_aid) {
    var _a = actor_get(_aid);
    return _a != undefined && (_a.kind == ActorKind.PLAYER || _a.kind == ActorKind.MINION);
}

/// Called when a town's fire count may have reached zero.
/// @function fire_world_town_check(town_id)
function fire_world_town_check(_town) {
    var _T = town_get(_town);
    if (_T == undefined || !(_T.flags[$ "fire_active"] ?? false) || fire_town_burning(_town) > 0) return;
    _T.flags[$ "fire_active"] = false;
    variable_struct_remove(global.__fire.fighters, _town);
    evt_emit("town_fire_alarm", { town_id: _town, active: false });
    raid__kick_town(_town);
}

/// Burnt out: the burnt shell, people caught inside, the town's loss and its need for timber.
/// @function fire_world_burnt(entry)
function fire_world_burnt(_e) {
    if (_e.uid >= 0) { array_push(global.__fire.restamp, { uid: _e.uid, st: BLD_BURNT, town: "", plot: -1 }); return; }
    var _T = town_get(_e.town);
    if (_T == undefined || _e.plot < 0) return;
    var _type = _T.plots[_e.plot].def.type;
    town_set_plot(_T, _e.plot, PlotState.BURNT, 0);             // the shell clock starts from the plot event
    // people inside
    var _L = npc_town_list(_T.id);
    var _day = clock_day_index();
    for (var _i = 0; _i < array_length(_L); _i++) {
        var _n = _L[_i];
        if (_n.dead || _n.home != _e.plot || !npc_life_indoors(_n)) continue;
        if (rng_hash01(rng_hash(_n.npc_id, _day, FIRE_SALT), _e.id, FIRE_SALT + 6) < data_bal("fire.casualty_chance", 0.05))
            npc_apply_casualty(_n.npc_id, "fire", _e.igniter, { abstract: true });
    }
    if (_e.src != "raid") {                                       // raid damage is inside Step 53's own modifier
        var _pen = (_type == "home") ? data_bal("fire.prosperity.home", 4)
            : (array_contains(global.__firew.civic, _type) ? data_bal("fire.prosperity.civic", 10) : data_bal("fire.prosperity.work", 6));
        town_mod_add(_T.id, "fire", -_pen, data_bal("fire.prosperity.days", 30), 1);
    }
    econ_event_start("rebuild_demand", _T.id, "timber", data_bal("fire.timber_factor", 1.5), data_bal("fire.timber_days", 30));
}

/// @function fire_world_shell(town_id, plot_id)
/// @description A burnt plot turns into a ruin after `fire.shell_hours` (24).
function fire_world_shell(_town, _plot) {
    var _L = global.__fire.shells;
    for (var _i = 0; _i < array_length(_L); _i++) if (_L[_i].town == _town && _L[_i].plot == _plot) return;
    array_push(_L, { town: _town, plot: _plot, at: clock_total() + data_bal("fire.shell_hours", 24) * 60 });
}

function fire__crumble(_now) {
    var _L = global.__fire.shells;
    for (var _i = array_length(_L) - 1; _i >= 0; _i--) {
        var _s = _L[_i];
        if (_now < _s.at) continue;
        array_delete(_L, _i, 1);
        var _T = town_get(_s.town);
        if (_T == undefined) continue;
        for (var _p = 0; _p < array_length(_T.plots); _p++) {
            var _P = _T.plots[_p];
            if (_P.def.id != _s.plot || _P.state != PlotState.BURNT) continue;
            town_set_plot(_T, _p, PlotState.RUINED, 0);
            evt_emit("structure_ruined", { uid: -1, def_id: _P.def.type, x0: _P.def.pos[0], y0: _P.def.pos[1],
                x1: _P.def.pos[0] + _P.def.w - 1, y1: _P.def.pos[1] + _P.def.h - 1, state: "ruin" });
            town_build_scan(_T);
            break;
        }
    }
}

/// @function fire_pinned_restamp(town_id, plot_index, state)
/// @description town_set_plot calls this for a pinned (scripted) building: its structure is re-stamped when its ground is loaded.
function fire_pinned_restamp(_town, _plot, _state) {
    if (global.__fire == undefined) return;
    var _P = global.__town.pinned;
    var _keys = variable_struct_get_names(_P);
    for (var _i = 0; _i < array_length(_keys); _i++) {
        var _e = _P[$ _keys[_i]];
        if (_e[0] != _town || _e[1] != _plot) continue;
        var _st = (_state == PlotState.BURNT) ? BLD_BURNT : ((_state == PlotState.RUINED) ? BLD_RUIN : BLD_INTACT);
        if (_state == PlotState.BUILT || _state == PlotState.BURNT || _state == PlotState.RUINED)
            array_push(global.__fire.restamp, { uid: real(_keys[_i]), st: _st, town: _town, plot: _plot });
        return;
    }
}

/// One waiting re-stamp a frame, once the whole footprint is loaded.
function fire__restamp_step() {
    var _L = global.__fire.restamp;
    var _M = fire__map();
    if (array_length(_L) == 0 || !bld_attached() || _M == undefined) return;
    for (var _i = 0; _i < array_length(_L); _i++) {
        var _r = _L[_i];
        var _I = bld_instance(_r.uid);
        if (_I == undefined || !fire__resident(_M, _I.x, _I.y) || !fire__resident(_M, _I.x + _I.w - 1, _I.y + _I.h - 1)) continue;
        array_delete(_L, _i, 1);
        if (_I.state != _r.st) bld_set_state(_r.uid, _r.st);
        if (_r.town != "") {
            var _T = town_get(_r.town);
            if (_T != undefined) _T.plots[_r.plot].state = (_r.st == BLD_BURNT) ? PlotState.BURNT : ((_r.st == BLD_RUIN) ? PlotState.RUINED : PlotState.BUILT);
        }
        return;
    }
}

/// @function fire_raid_torch(raid)
/// @description Step 53's hook (4 Hz while raiders fight): about every 8 s one of them puts a torch to what they stand beside.
function fire_raid_torch(_R) {
    var _n = array_length(_R.bodies);
    if (_n == 0 || global.__fire == undefined) return;
    var _beat = floor(_R.dt / 8);
    if (_beat == (_R[$ "torch_beat"] ?? -1)) return;
    _R.torch_beat = _beat;
    var _a = actor_get(_R.bodies[rng_hash(_R.id, _beat, FIRE_SALT + 9) mod _n]);
    if (_a == undefined) return;
    var _tx = floor(_a.pos_x / TILE), _ty = floor(_a.pos_y / TILE);
    for (var _y = -1; _y <= 1; _y++) for (var _x = -1; _x <= 1; _x++) if (fire_ignite_at(_tx + _x, _ty + _y, "raid", _a.aid) != undefined) return;
}

// =====================================================================================
// Ground
// =====================================================================================

/// @function fire_world_scorch(tx, ty)
/// @description A burnt tile: crops and grass gone, scorched ground that grows back after 12..20 days.
function fire_world_scorch(_tx, _ty) {
    var _M = fire__map();
    if (!fire__resident(_M, _tx, _ty)) return;
    var _was = map_terrain_name(map_get_terrain(_M, _tx, _ty));
    if (_was == "scorched") return;
    array_push(global.__fire.scorched, { tx: _tx, ty: _ty, was: _was, until_t: fire_scorch_until(clock_day_index(), _tx, _ty) });
    array_push(global.__fire.writes, { tx: _tx, ty: _ty, ter: "scorched", clear: true });
}

/// Tile edits are applied in one batch a second (one re-bake per chunk however many tiles burnt).
function fire__flush_writes() {
    var _L = global.__fire.writes;
    var _M = fire__map();
    if (_M == undefined) return;
    for (var _i = array_length(_L) - 1; _i >= 0; _i--) {
        var _w = _L[_i];
        if (!fire__resident(_M, _w.tx, _w.ty)) continue;
        map_set_terrain(_M, _w.tx, _w.ty, map_terrain_id(_w.ter));
        if (_w.clear) map_set_object(_M, _w.tx, _w.ty, 0);
        array_delete(_L, _i, 1);
    }
}

// =====================================================================================
// Near fires: nav, bodies, items
// =====================================================================================

/// Upkeep of a near fire after its tick (4 Hz): the path overlay and whoever stands in it.
/// @function fire_world_near(entry)
function fire_world_near(_e) {
    var _map = fire__map();
    if (_e.kind == "structure" && _e.stage >= 2 && !_e.navon && _map != undefined) {
        for (var _y = 0; _y < _e.h; _y++) for (var _x = 0; _x < _e.w; _x++) nav_obstacle_add("fire:" + string(_e.id), _e.tx + _x, _e.ty + _y);
        _e.navon = true;
    }
    var _W = global.__firew;
    var _x0 = _e.tx * TILE, _y0 = _e.ty * TILE, _x1 = (_e.tx + _e.w) * TILE, _y1 = (_e.ty + _e.h) * TILE;
    var _n = actor_query_radius(WMAPS_OVERWORLD, (_x0 + _x1) * 0.5, (_y0 + _y1) * 0.5, point_distance(_x0, _y0, _x1, _y1) * 0.5 + 8, _W.scratch);
    for (var _i = 0; _i < _n; _i++) {
        var _a = _W.scratch[_i];
        if (_a.pos_x >= _x0 && _a.pos_x < _x1 && _a.pos_y >= _y0 && _a.pos_y < _y1 && combat_status_find(_a, "burn") < 0)
            combat_status_apply(_a, "burn");
    }
}

/// Flammable things lying in a fire are lost (quest and unique items are safe; stash containers never burn).
function fire__burn_items() {
    var _items = loot_world_items();
    for (var _i = array_length(_items) - 1; _i >= 0; _i--) {
        var _w = _items[_i];
        if (_w.map_id != WMAPS_OVERWORLD || _w.stack == undefined || loot__protected(_w)) continue;
        var _def = item_def(_w.stack.def_id);
        if (_def == undefined || !array_contains(data_get(_def, "tags", []), "flammable")) continue;
        var _tx = floor(_w.px / TILE), _ty = floor(_w.py / TILE);
        var _L = global.__fire.list;
        for (var _f = 0; _f < array_length(_L); _f++) {
            var _e = _L[_f];
            if (_tx >= _e.tx && _ty >= _e.ty && _tx < _e.tx + _e.w && _ty < _e.ty + _e.h) { loot__remove(_i); break; }
        }
    }
}

// =====================================================================================
// Firefighting
// =====================================================================================

/// Guards first, then the diligent, protective and brave: at most 30 % of a town.
function fire__eligible(_n) {
    if (_n.dead) return false;
    var _J = global.__npc.job_by[$ _n.job];
    if (_J != undefined && _J.guard) return true;
    return array_contains(_n.traits, "diligent") || array_contains(_n.traits, "protective") || array_contains(_n.traits, "brave");
}

/// @returns {Array} npc ids that fight a fire in this town
function fire__fighters(_T) {
    var _L = npc_town_list(_T.id);
    var _ids = [];
    for (var _i = 0; _i < array_length(_L); _i++) if (fire__eligible(_L[_i])) array_push(_ids, _L[_i].npc_id);
    array_sort(_ids, true);
    var _cap = ceil(npc_population(_T.id) * data_bal("fire.fighter_share", 0.3));
    if (array_length(_ids) > _cap) array_resize(_ids, _cap);
    return _ids;
}

/// @function fire_activity(npc_record)
/// @description Step 46 asks here for every decision: "" (no fire), "fight_fire", or "shelter" (their own home burns).
/// @returns {String}
function fire_activity(_n) {
    if (!variable_global_exists("__fire") || global.__fire == undefined) return "";
    var _F = global.__fire.fighters[$ _n.town];
    if (_F == undefined) {
        var _T = town_get(_n.town);
        if (_T == undefined || !(_T.flags[$ "fire_active"] ?? false)) return "";
        _F = fire__fighters(_T);                                   // after a load
        global.__fire.fighters[$ _n.town] = _F;
    }
    if (_n.home >= 0 && fire_plot_entry(_n.town, _n.home) != undefined) return "shelter";
    return array_contains(_F, _n.npc_id) ? "fight_fire" : "";
}

/// Intensity the bucket line takes from one building per game minute: the fighters are spread over the burning
/// buildings (at most 4 a building), one bucket each per `fire.trip_min`, after `fire.response_min`.
/// @function fire_world_water_rate(entry)
/// @returns {Real|Bool|Struct|Undefined}
function fire_world_water_rate(_e) {
    if (_e.kind != "structure" || _e.town == "" || _e.age < data_bal("fire.response_min", 6)) return 0;
    var _F = global.__fire.fighters[$ _e.town];
    if (_F == undefined) return 0;
    var _burning = max(1, fire_town_burning(_e.town));
    var _crew = min(4, array_length(_F) div _burning);
    return _crew * global.__fire.bucket / max(1, data_bal("fire.trip_min", 8));
}

/// @function fire_water_tile(town)
/// @returns {Array|Undefined} [tx, ty] a doorstep of the town's well, else its centre
function fire_water_tile(_T) {
    for (var _i = 0; _i < array_length(_T.plots); _i++) {
        var _P = _T.plots[_i];
        if (_P.def.type == "well") return [_P.def.pos[0] + _P.def.w div 2, _P.def.pos[1] + _P.def.h];
    }
    return [_T.plan.centre[0], _T.plan.centre[1]];
}

/// @function fire_walk(actor, record, agent, beat)
/// @description A firefighter's body: to the well, fill, to the nearest burning building, throw, again.
/// @returns {Bool} True while doing it
function fire_walk(_a, _n, _g, _beat) {
    var _T = town_get(_n.town);
    if (_T == undefined) return false;
    var _best = undefined, _bd = infinity;
    var _L = global.__fire.list;
    for (var _i = 0; _i < array_length(_L); _i++) {
        var _e = _L[_i];
        if (_e.town != _n.town || _e.kind != "structure") continue;
        var _d = point_distance(_a.pos_x, _a.pos_y, (_e.tx + _e.w * 0.5) * TILE, (_e.ty + _e.h) * TILE);
        if (_d < _bd) { _bd = _d; _best = _e; }
    }
    if (_best == undefined) return false;
    var _Y = _g[$ "fs"];
    if (_Y == undefined) { _Y = { st: 0, beats: 0, beat: _beat }; _g.fs = _Y; }
    if (_Y.beat != _beat) { _Y.beat = _beat; _Y.beats += 1; }
    var _wt = fire_water_tile(_T);
    // a place of their own at the well and along the front of the building, so they do not pile on one tile
    var _to_x = (_wt[0] + 0.5 + (_n.serial mod 7) - 3) * TILE, _to_y = (_wt[1] + 0.5 + ((_n.serial div 7) mod 3)) * TILE;
    if (_Y.st == 1) {
        _to_x = (_best.tx - 1 + 0.5 + (_n.serial mod (_best.w + 2))) * TILE;
        _to_y = (_best.ty + _best.h + 1 + ((_n.serial div 3) mod 2)) * TILE + 6;
    }
    if (!npc_life_goto(_a, _g, _to_x, _to_y, 8)) { _a.clip_ovr = -1; _Y.beats = 0; return true; }
    _a.vel_x = 0; _a.vel_y = 0;
    npc_life__play(_a, _g, (_Y.st == 1) ? "attack_melee" : "interact", _beat);
    if (_Y.beats >= 2) { _Y.st = 1 - _Y.st; _Y.beats = 0; }
    return true;
}

// =====================================================================================
// Workers rebuild their own workplace
// =====================================================================================

/// @function fire_ruined_work(npc_record)
/// @returns {Real} Index of the plot the person works in while it is burnt, a ruin or being rebuilt, else -1
function fire_ruined_work(_n) {
    if (_n.work < 0 || _n.job == "builder") return -1;
    var _J = global.__npc.job_by[$ _n.job];
    if (_J != undefined && _J.guard) return -1;
    var _T = town_get(_n.town);
    if (_T == undefined) return -1;
    var _wx = _n.work mod NPC_TILES, _wy = _n.work div NPC_TILES;
    for (var _i = 0; _i < array_length(_T.plots); _i++) {
        var _P = _T.plots[_i];
        var _d = _P.def;
        if (_wx < _d.pos[0] || _wy < _d.pos[1] || _wx >= _d.pos[0] + _d.w || _wy >= _d.pos[1] + _d.h) continue;
        if (_P.state == PlotState.BURNT || _P.state == PlotState.RUINED) return _i;
        if (_P.state != PlotState.FOUNDATION && _P.state != PlotState.BUILDING) return -1;
        var _e = town_build_entry_of(_T, _i);
        return (_e != undefined && _e.kind == "rebuild") ? _i : -1;
    }
    return -1;
}

/// @function fire_haulers(town, plot_index)
/// @returns {Real} Living residents who carry materials to this site: the people who work there
function fire_haulers(_T, _p) {
    var _L = npc_town_list(_T.id);
    var _d = _T.plots[_p].def;
    var _n = 0;
    for (var _i = 0; _i < array_length(_L); _i++) {
        var _r = _L[_i];
        if (_r.dead || _r.work < 0 || _r.job == "builder") continue;
        var _wx = _r.work mod NPC_TILES, _wy = _r.work div NPC_TILES;
        if (_wx < _d.pos[0] || _wy < _d.pos[1] || _wx >= _d.pos[0] + _d.w || _wy >= _d.pos[1] + _d.h) continue;
        var _J = global.__npc.job_by[$ _r.job];
        if (_J == undefined || !_J.guard) _n += 1;
    }
    return _n;
}

/// @function fire_supply_tile(town)
/// @returns {Array} [tx, ty] where materials are fetched: the lumber yard, else the granary, a store, the centre
function fire_supply_tile(_T) {
    static _types = ["lumberyard", "granary", "general_store", "market_square", "stall"];
    for (var _t = 0; _t < array_length(_types); _t++) {
        for (var _i = 0; _i < array_length(_T.plots); _i++) {
            var _P = _T.plots[_i];
            if (_P.def.type == _types[_t] && (_P.state == PlotState.BUILT || _P.state == PlotState.DAMAGED))
                return [_P.def.pos[0] + _P.def.w div 2, _P.def.pos[1] + _P.def.h];
        }
    }
    return [_T.plan.centre[0], _T.plan.centre[1]];
}

/// @function fire_haul_walk(actor, record, agent, beat)
/// @description A worker's body: to the yard, pick up a load, carry it to their burnt workplace, set it down, again.
/// @returns {Bool} True while doing it
function fire_haul_walk(_a, _n, _g, _beat) {
    var _T = town_get(_n.town);
    var _p = (_T == undefined) ? -1 : fire_ruined_work(_n);
    if (_p < 0) return false;
    var _Y = _g[$ "hs"];
    if (_Y == undefined) { _Y = { st: 0, beats: 0, beat: _beat, carry: false }; _g.hs = _Y; }
    if (_Y.beat != _beat) { _Y.beat = _beat; _Y.beats += 1; }
    var _d = _T.plots[_p].def;
    var _sup = fire_supply_tile(_T);
    var _to_x = (_sup[0] + 0.5 + (_n.serial mod 5) - 2) * TILE, _to_y = (_sup[1] + 0.5 + ((_n.serial div 5) mod 2)) * TILE;
    if (_Y.st == 1) {
        _to_x = (_d.pos[0] + 0.5 + (_n.serial mod max(1, _d.w))) * TILE;
        _to_y = (_d.pos[1] + _d.h + 0.5) * TILE;
    }
    if (!npc_life_goto(_a, _g, _to_x, _to_y, 8)) { _a.clip_ovr = -1; _Y.beats = 0; return true; }
    _a.vel_x = 0; _a.vel_y = 0;
    npc_life__play(_a, _g, "interact", _beat);
    if (_Y.beats >= 2) {
        _Y.st = 1 - _Y.st; _Y.beats = 0;
        _Y.carry = (_Y.st == 1);
        npc_life__carry(_a, _Y.carry, "woodcutter");
    }
    return true;
}

// =====================================================================================
// The hero: torch, bucket, thrown items
// =====================================================================================

function fire__front(_h, _dist) {
    var _tx = floor(_h.pos_x / TILE), _ty = floor(_h.pos_y / TILE);
    switch (_h.facing) {
        case ActorFacing.UP: return [_tx, _ty - _dist];
        case ActorFacing.DOWN: return [_tx, _ty + _dist];
        case ActorFacing.LEFT: return [_tx - _dist, _ty];
    }
    return [_tx + _dist, _ty];
}

/// A well or water tile within 10 tiles.
function fire__water_near(_tx, _ty) {
    var _T = town_at(_tx, _ty);
    if (_T != undefined) {
        var _w = fire_water_tile(_T);
        if (point_distance(_tx, _ty, _w[0], _w[1]) <= 10) return true;
    }
    var _M = fire__map();
    if (_M == undefined) return false;
    for (var _y = -10; _y <= 10; _y += 2) {
        for (var _x = -10; _x <= 10; _x += 2) {
            if (!fire__resident(_M, _tx + _x, _ty + _y)) continue;
            var _n = map_terrain_name(map_get_terrain(_M, _tx + _x, _ty + _y));
            if (_n == "shallow_water" || _n == "deep_water") return true;
        }
    }
    return false;
}

/// Hold `interact` (with nothing else to interact with): a lit torch sets fire to what is in front after 2 s;
/// otherwise a bucket goes on the nearest fire (water within 10 tiles, every 4 s).
function fire__hero_update() {
    var _G = global.__fire;
    if (_G.bucket_cd > 0) _G.bucket_cd = max(0, _G.bucket_cd - DT);
    var _h = actor_player_hero();
    if (_h == undefined || !_h.alive || _h.map_id != WMAPS_OVERWORLD || !input_held("interact") || actor_interact_selected() >= 0) { _G.hero_hold = 0; return; }
    var _f = fire__front(_h, 1);
    if (array_length(_G.list) > 0 && _G.bucket_cd <= 0) {
        for (var _i = 0; _i < array_length(_G.list); _i++) {
            var _e = _G.list[_i];
            if (fire__gap(_e, _f[0], _f[1], 1, 1) > 1) continue;
            _G.bucket_cd = data_bal("fire.bucket_cooldown_s", 4);
            if (!fire__water_near(_f[0], _f[1])) ui_toast(T("fire.msg.no_water"), "warn", 3);
            else { ui_toast(T("fire.msg.bucket"), "text", 2); fire_bucket(_e); }
            _G.hero_hold = 0;
            return;
        }
    }
    if (craft__torch_find() == undefined) { _G.hero_hold = 0; return; }
    var _t = fire__target(_f[0], _f[1]);
    if (_t == undefined || _G.by_key[$ _t.key] != undefined) { _G.hero_hold = 0; return; }
    if (_G.hero_hold == 0) ui_toast(T("fire.msg.lighting"), "text", 2);
    _G.hero_hold += DT;
    if (_G.hero_hold < data_bal("fire.torch_hold_s", 2)) return;
    _G.hero_hold = -1.5;                                            // let go before the next one
    if (fire__add(_t, "torch", _h.aid, false) == undefined) ui_toast(T("fire.msg.wont_burn"), "warn", 3);
}

/// Use effect `throw_fire` (oil flask, fire bomb): lands 4 tiles ahead.
function fire__fx_throw(_h, _e, _q, _s) {
    if (_h.map_id != WMAPS_OVERWORLD) { ui_toast(T("fire.msg.not_here"), "warn", 3); return false; }
    var _to = fire__front(_h, data_bal("fire.throw_tiles", 4));
    var _r = data_get(_e, "radius", 2);
    var _bomb = data_get(_e, "kind", "oil") == "bomb";
    fire_ignite_radius(_to[0], _to[1], _r, _bomb ? "bomb" : "oil", _h.aid, _bomb);
    var _W = global.__firew;
    var _px = (_to[0] + 0.5) * TILE, _py = (_to[1] + 0.5) * TILE;
    var _n = actor_query_radius(WMAPS_OVERWORLD, _px, _py, _r * TILE, _W.scratch);
    for (var _i = 0; _i < _n; _i++) if (_W.scratch[_i] != _h) combat_status_apply(_W.scratch[_i], "burn", _bomb ? 6 : 4, 1, _h.aid);
    if (!_bomb) array_push(global.__fire.pools, { tx: _to[0], ty: _to[1], r: _r, until_t: clock_total() + data_get(_e, "pool_min", 20), igniter: _h.aid });
    return true;
}

// =====================================================================================
// Per frame, coarse and daily
// =====================================================================================

/// @function fire_world_update(hero_tx, hero_ty)
function fire_world_update(_hx, _hy) {
    var _G = global.__fire, _W = global.__firew;
    fire__hero_update();
    fire__restamp_step();
    _W.write_t += 1;
    if (_W.write_t >= 60) {
        _W.write_t = 0;
        fire__flush_writes();
        fire__burn_items();
        for (var _p = array_length(_G.pools) - 1; _p >= 0; _p--) {
            var _o = _G.pools[_p];
            if (clock_total() >= _o.until_t) array_delete(_G.pools, _p, 1);
            else fire_ignite_radius(_o.tx, _o.ty, _o.r, "oil", _o.igniter);
        }
    }
    _W.light_t += 1;
    if (_W.light_t >= 30) { _W.light_t = 0; fire__lights(_hx, _hy); }
}

/// The `fire.lights` (16) nearest fires carry a light (one per building).
function fire__lights(_hx, _hy) {
    var _W = global.__firew;
    var _L = global.__fire.list;
    var _used = 0;
    var _max = array_length(_W.lights);
    for (var _i = 0; _i < _max; _i++) if (_W.lights[_i] >= 0) { light_remove(_W.lights[_i]); _W.lights[_i] = -1; }
    for (var _pass = 0; _pass < 2 && _used < _max; _pass++) {
        for (var _j = 0; _j < array_length(_L) && _used < _max; _j++) {
            var _e = _L[_j];
            if ((_e.kind == "structure") != (_pass == 0)) continue;
            if (point_distance(_hx, _hy, _e.tx, _e.ty) > 40) continue;
            _W.lights[_used] = light_add(FIRE_OWNER, (_e.tx + _e.w * 0.5) * TILE, (_e.ty + _e.h * 0.5) * TILE,
                (_e.kind == "structure") ? 40 + _e.w * 6 : 28, make_colour_rgb(238, 149, 48), 1, 0.45);
            _used += 1;
        }
    }
}

/// @function fire_world_coarse(now)
/// @description Every 10 game minutes: shells crumble, a finished catch-up leaves no stale alarms.
function fire_world_coarse(_now) {
    fire__crumble(_now);
}

/// @function fire_world_day(now)
/// @description Sim day hook (order 700): ground grows back, the homeless leave, old ruins of declining towns are
///              cleared, Mournvale's prologue burn becomes plot states.
function fire_world_day(_now) {
    var _G = global.__fire;
    var _day = clock_day_index();
    for (var _i = array_length(_G.scorched) - 1; _i >= 0; _i--) {
        var _s = _G.scorched[_i];
        if (_day < _s.until_t) continue;
        array_push(_G.writes, { tx: _s.tx, ty: _s.ty, ter: _s.was, clear: false });
        array_delete(_G.scorched, _i, 1);
    }
    var _ids = town_ids();
    var _keep = {};
    for (var _t = 0; _t < array_length(_ids); _t++) {
        var _T = town_get(_ids[_t]);
        fire__homeless(_T, _keep);
        fire__old_ruins(_T, _day);
    }
    _G.homeless = _keep;
    fire_mournvale_migrate();
}

/// Days without a bed; after `fire.homeless_days` (10) a nameless resident moves away.
function fire__homeless(_T, _keep) {
    var _list = npc_town_list(_T.id);
    var _L = [];                                                       // a copy: moving someone changes the town list
    array_copy(_L, 0, _list, 0, array_length(_list));
    for (var _i = 0; _i < array_length(_L); _i++) {
        var _n = _L[_i];
        if (_n.dead || _n.home < 0 || _n.home >= array_length(_T.plots)) continue;
        var _st = _T.plots[_n.home].state;
        if (_st != PlotState.BURNT && _st != PlotState.RUINED) continue;
        var _key = string(_n.npc_id);
        var _d = (global.__fire.homeless[$ _key] ?? 0) + 1;
        if (_d > data_bal("fire.homeless_days", 10) && _n.tier == NpcTier.GENERIC && _n.def_id == "" && !global.__npc.job_by[$ _n.job].guard) {
            town_pros__move(_n, town_pros__destination(_T), "laborer");
            continue;
        }
        _keep[$ _key] = _d;
    }
}

function fire__old_ruins(_T, _day) {
    var _G = global.__fire;
    var _dec = town_pros_state(_T.id).declining;
    for (var _p = 0; _p < array_length(_T.plots); _p++) {
        var _P = _T.plots[_p];
        var _key = _T.id + ":" + string(_p);
        if (_P.state != PlotState.RUINED || _P.def.pinned) {
            if (_P.state == PlotState.BUILT) variable_struct_remove(_G.cleared, _key);
            variable_struct_remove(_G.ruins, _key);
            continue;
        }
        var _since = _G.ruins[$ _key];
        if (_since == undefined) { _G.ruins[$ _key] = _day; continue; }
        if (_dec && _day - _since >= data_bal("fire.ruin_clear_days", 60)) {
            town_set_plot(_T, _p, PlotState.EMPTY, 0);
            _G.cleared[$ _key] = true;
            variable_struct_remove(_G.ruins, _key);
        }
    }
}

/// @function fire_cleared(town_id, plot_index)
/// @returns {Bool} A cleared lot (not built on again while the town declines)
function fire_cleared(_town, _plot) {
    return variable_global_exists("__fire") && global.__fire != undefined && global.__fire.cleared[$ _town + ":" + string(_plot)] == true;
}

/// @function fire_migrated()
/// @returns {Bool} Mournvale's scripted burn now lives in its plot states (builders may rebuild it)
function fire_migrated() {
    return variable_global_exists("__fire") && global.__fire != undefined && global.__fire.migrated;
}

/// @function fire_mournvale_migrate()
/// @description Step 41 stored the burn as the flag `prologue.mournvale_burned`: after the opening, the village's
///              buildings become burnt plots, which crumble and are rebuilt like any other.
function fire_mournvale_migrate() {
    var _G = global.__fire;
    if (_G.migrated || story_prologue_active() || story_flag_get("prologue.mournvale_burned") != true) return;
    var _T = town_get("mournvale");
    if (_T == undefined) return;
    static _defs = ["peasant_hut", "peasant_house", "butcher_shop", "bakery", "barn", "chapel"];
    for (var _i = 0; _i < array_length(_T.plots); _i++) {
        var _P = _T.plots[_i];
        var _c = _P.def.chain[clamp(_P.level, 0, array_length(_P.def.chain) - 1)];
        if (!array_contains(_defs, data_get(_c, "structure", ""))) continue;
        if (_P.state == PlotState.BURNT) { fire_world_shell(_T.id, _P.def.id); continue; }
        if (_P.state != PlotState.BUILT && _P.state != PlotState.DAMAGED) continue;
        town_set_plot(_T, _i, PlotState.BURNT, 0);
    }
    _G.migrated = true;
}

/// @function fire_rebuild_mult(town)
/// @returns {Real} Rebuild time factor: clamp(2 - progress through the tier, 1, 2)
function fire_rebuild_mult(_T) {
    var _r = town_tier_row(_T.tier);
    var _pr = (_r == undefined || _r.band_max <= _r.points) ? 1 : clamp((_T.points - _r.points) / (_r.band_max - _r.points), 0, 1);
    return clamp(2 - _pr, 1, 2);
}

// =====================================================================================
// Drawing
// =====================================================================================

/// ENTITIES pass: flames and smoke over every visible fire (sprites; no particles, at most ~6 per building).
function fire__submit() {
    var _G = global.__fire;
    if (_G == undefined || array_length(_G.list) == 0 || actor_current_map_id() != WMAPS_OVERWORLD) return;
    var _W = global.__firew;
    var _q = render_rq();
    var _vx = cam_view_x() - 64, _vy = cam_view_y() - 64;
    var _n = 0;
    for (var _i = 0; _i < array_length(_G.list); _i++) {
        var _e = _G.list[_i];
        var _x0 = _e.tx * TILE, _y0 = _e.ty * TILE, _pw = _e.w * TILE, _ph = _e.h * TILE;
        if (_x0 + _pw < _vx || _y0 + _ph < _vy || _x0 > _vx + VIEW_W + 128 || _y0 > _vy + VIEW_H + 160) continue;
        if (_e.kind == "tile") { _n = fire__push(_W, _q, _n, "fx/flame_s/loop", _x0 + 8, _y0 + 14, _e.id); continue; }
        var _flame = (_e.w >= 9) ? "fx/flame_l/loop" : "fx/flame_m/loop";
        var _fc = (_e.stage == 1) ? 0 : ((_e.stage == 2) ? min(5, 1 + _e.w div 2) : min(6, 2 + _e.w div 2));
        for (var _k = 0; _k < _fc; _k++) {
            var _hx = rng_hash(_e.id, _k, FIRE_SALT + 7), _hy = rng_hash(_e.id, _k, FIRE_SALT + 8);
            _n = fire__push(_W, _q, _n, _flame, _x0 + 6 + (_hx mod max(1, _pw - 12)), _y0 + 10 + (_hy mod max(1, _ph - 8)), _e.id + _k);
        }
        var _sc = (_e.stage == 1) ? 2 : 3;
        for (var _s = 0; _s < _sc; _s++)
            _n = fire__push(_W, _q, _n, "fx/smoke/loop", _x0 + (_s + 1) * _pw / (_sc + 1), _y0 + _ph * 0.35, _e.id + _s * 2);
    }
}

function fire__push(_W, _q, _n, _key, _x, _y, _phase) {
    if (_n >= 200) return _n;                                       // draw budget
    if (_n >= array_length(_W.draw)) array_push(_W.draw, { key: "", a: -1, px: 0, py: 0, ph: 0 });
    var _d = _W.draw[_n];
    if (_d.key != _key) { _d.key = _key; _d.a = asset_anim(_key); }
    _d.px = floor(_x); _d.py = floor(_y); _d.ph = _phase;
    rq_submit(_q, _y + 2, _n, _W.drawer, _n);
    return _n + 1;
}

function fire__draw(_i) {
    var _d = global.__firew.draw[_i];
    asset_draw(asset_anim_frame_at(_d.a, current_time / 1000 + _d.ph * 0.137), _d.px, _d.py);
}
