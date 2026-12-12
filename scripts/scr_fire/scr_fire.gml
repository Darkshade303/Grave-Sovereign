// scr_fire (IDE folder Society) — Step 54: the fire simulation. Entries (burning structures and tiles), ignition, spread,
// burning stages, extinguishing, the LOD tick and the save module `fire`. Effects on the world, people and player are in
// scr_fire_world; console and selftests in scr_fire_dev. Docs: docs/systems/fire.md.
//
// Entry: {id, key, kind "structure"|"tile", town, plot (index, -1), uid (-1), tx, ty, w, h, hp (1..0 share left), intensity 0..100,
// stage (1 smoke, 2 flames, 3 collapse; tiles are 2), flam, mat, dur [smoke, flames, collapse] minutes, life (tile minutes left),
// src, igniter (actor id, -1), age (burn minutes), last (clock minute of the last update), navon}.
//
// Every decision is a hash of (entry id, neighbour key, age): no random calls, so a replay gives the same fire.

#macro FIRE_OWNER "fire"
#macro FIRE_SALT 5454

/// @function fire_init()
/// @description Boot, after raid_init (balance `fire.*`, listeners, Sim hooks, save module `fire` order 168).
function fire_init() {
    var _b = data_bal("fire", {});
    var _G = {
        list: [], by_key: {}, next_id: 1, drops: 0, peak: 0, ms: 0, ms_max: 0, frame: 0,
        shells: [], scorched: [], writes: [], restamp: [], pools: [], wet: {}, homeless: {}, ruins: {}, cleared: {},
        migrated: false, fighters: {}, hero_hold: 0, bucket_cd: 0, items_t: 0,
        cap_total: data_bal("fire.cap.total", 256), cap_s: data_bal("fire.cap.structures", 64), cap_t: data_bal("fire.cap.tiles", 192),
        base: data_bal("fire.spread.base", 0.05), base_tile: data_bal("fire.spread.base_tile", 0.09),
        regrow: data_bal("fire.scorch_regrow_days", [12, 20]), rain_out: data_bal("fire.rain_extinguish", 6),
        regain: data_bal("fire.intensity_regain", 4), bucket: data_bal("fire.bucket", 15),
        th_flames: data_bal("fire.stage.flames", 0.7), th_collapse: data_bal("fire.stage.collapse", 0.3),
        season: data_get(_b, "season", { spring: 0.8, summer: 1.3, autumn: 1.1, winter: 0.5 }),
        weather: data_get(_b, "weather", { clear: 1, cloudy: 1, fog: 0.9, rain: 0.4, storm: 0.2, snow: 0.2, ash: 1 }),
        mats: data_get(_b, "materials", {}), tiles: data_get(_b, "tiles", {}),
        lightning: data_bal("fire.lightning_chance", 0.005), near: data_bal("fire.near_tiles", 96),
        ignite_start: data_bal("fire.ignite_intensity", 40), max_age: data_bal("fire.max_age_min", 2880),
        stats: { ignited: 0, out: 0, burnt: 0, tiles: 0 }
    };
    global.__fire = _G;
    evt_on("town_plot_changed", FIRE_OWNER, fire__on_plot);
    evt_on("weather_lightning", FIRE_OWNER, fire__on_lightning);
    evt_on("actor_damaged", FIRE_OWNER, fire__on_damaged);
    sim_hook_register("fire_coarse", "coarse", 610, fire__coarse_hook);
    sim_hook_register("fire_day", "day", 700, fire__day_hook);
    save_register("fire", 1, fire__save, fire__load, undefined, 168, ["world_delta", "towns"]);
    save_register_fixup("fire", fire__fixup);
}

/// @function fire_shutdown()
function fire_shutdown() {
    if (!variable_global_exists("__fire") || global.__fire == undefined) return;
    evt_off_owner(FIRE_OWNER);
    light_remove_owner(FIRE_OWNER);
    render_unregister_owner(FIRE_OWNER);
    global.__fire = undefined;
}

// =====================================================================================
// Pure rules
// =====================================================================================

/// @function fire_stage_of(hp_share)
/// @description Pure: 1 smoke (above 0.7), 2 flames (above 0.3), 3 collapse, 0 burnt out.
/// @returns {Real|Bool|Struct|Undefined}
function fire_stage_of(_hp) {
    var _G = global.__fire;
    if (_hp <= 0) return 0;
    if (_hp > _G.th_flames) return 1;
    return (_hp > _G.th_collapse) ? 2 : 3;
}

/// @function fire_weather_mult(weather_name)
/// @returns {Real|Bool|Struct|Undefined}
function fire_weather_mult(_name) { return data_get(global.__fire.weather, _name, 1); }

/// @function fire_season_mult(season)
/// @param {Real} _season 0 spring .. 3 winter
/// @returns {Real|Bool|Struct|Undefined}
function fire_season_mult(_season) {
    static _names = ["spring", "summer", "autumn", "winter"];
    return data_get(global.__fire.season, _names[clamp(_season, 0, 3)], 1);
}

/// @function fire_wind_mult(wind, dx, dy)
/// @description Pure: 1 + 0.8 x wind x cos(angle); the wind blows along x.
/// @returns {Real|Bool|Struct|Undefined}
function fire_wind_mult(_wind, _dx, _dy) {
    var _d = sqrt(_dx * _dx + _dy * _dy);
    if (_d <= 0) return 1;
    return max(0, 1 + 0.8 * _wind * _dx / _d);
}

/// @function fire_spread_p(base, flammability, season_mult, weather_mult, wind_mult, intensity, minutes)
/// @description Pure: chance that one neighbour catches within `minutes` game minutes.
/// @returns {Real|Bool|Struct|Undefined}
function fire_spread_p(_base, _flam, _season, _weather, _wind, _int, _min) {
    var _p = clamp(_base * _flam * _season * _weather * _wind * _int / 100, 0, 1);
    return 1 - power(1 - _p, _min);
}

/// @function fire_rain_minutes(intensity)
/// @description Pure: game minutes of rain that put a fire of this intensity out.
/// @returns {Real|Bool|Struct|Undefined}
function fire_rain_minutes(_int) { return ceil(_int / max(0.001, global.__fire.rain_out)); }

/// @function fire_scorch_until(day, tx, ty)
/// @description Pure: the day a scorched tile grows back (12..20 days later, hashed by position).
/// @returns {Real|Bool|Struct|Undefined}
function fire_scorch_until(_day, _tx, _ty) {
    var _r = global.__fire.regrow;
    return _day + _r[0] + (rng_hash(_tx, _ty, FIRE_SALT + 3) mod max(1, _r[1] - _r[0] + 1));
}

// =====================================================================================
// Queries
// =====================================================================================

/// @function fire_count([kind])
/// @returns {Real|Bool|Struct|Undefined}
function fire_count(_kind = "") {
    var _L = global.__fire.list;
    if (_kind == "") return array_length(_L);
    var _n = 0;
    for (var _i = 0; _i < array_length(_L); _i++) if (_L[_i].kind == _kind) _n += 1;
    return _n;
}

/// @function fire_entry(id)
/// @returns {Real|Bool|Struct|Undefined}
function fire_entry(_id) {
    var _L = global.__fire.list;
    for (var _i = 0; _i < array_length(_L); _i++) if (_L[_i].id == _id) return _L[_i];
    return undefined;
}

/// @function fire_plot_entry(town_id, plot_index)
/// @returns {Real|Bool|Struct|Undefined}
function fire_plot_entry(_town, _plot) {
    return global.__fire.by_key[$ "p:" + _town + ":" + string(_plot)];
}

/// @function fire_danger_at(tx, ty)
/// @description Hazard query (Step 60 avoid_hazard): an active fire within 2 tiles.
/// @returns {Real|Bool|Struct|Undefined}
function fire_danger_at(_tx, _ty) {
    var _L = global.__fire.list;
    for (var _i = 0; _i < array_length(_L); _i++) {
        var _e = _L[_i];
        if (_tx >= _e.tx - 2 && _ty >= _e.ty - 2 && _tx < _e.tx + _e.w + 2 && _ty < _e.ty + _e.h + 2) return true;
    }
    return false;
}

/// @function fire_town_burning(town_id)
/// @returns {Real} Burning structures of a town
function fire_town_burning(_town) {
    var _L = global.__fire.list;
    var _n = 0;
    for (var _i = 0; _i < array_length(_L); _i++) if (_L[_i].kind == "structure" && _L[_i].town == _town) _n += 1;
    return _n;
}

/// The overworld map struct, or undefined when another map is active or none is loaded.
function fire__map() {
    if (!world_maps_active() || world_maps_current_id() != WMAPS_OVERWORLD) return undefined;
    return world_maps_map();
}

function fire__resident(_M, _tx, _ty) {
    return _M != undefined && _tx >= 0 && _ty >= 0 && _tx < _M.w && _ty < _M.h
        && map_chunk_resident(_M, floor(_tx * TILE / CHUNK_PX), floor(_ty * TILE / CHUNK_PX));
}

/// Climate region id of a tile ("" = the current one).
function fire__region(_tx, _ty) {
    if (world_meta() == undefined) return "";
    var _r = world_region(world_region_at(_tx, _ty));
    return (_r == undefined) ? "" : _r.id;
}

/// Weather over a tile: {name, rain (Bool), wind}.
function fire__sky(_tx, _ty) {
    var _reg = fire__region(_tx, _ty);
    var _name = weather_state_name(weather_state_id(_reg));
    var _rain = (_name == "rain" || _name == "storm");
    if (_rain) global.__fire.wet[$ _reg] = clock_total() + 60;
    return { name: _name, rain: _rain, wind: weather_wind(_reg), region: _reg };
}

/// @function fire_is_wet(tx, ty)
/// @description Wet ground (rain now or within the last game hour) never catches.
/// @returns {Real|Bool|Struct|Undefined}
function fire_is_wet(_tx, _ty) {
    var _S = fire__sky(_tx, _ty);
    return _S.rain || (global.__fire.wet[$ _S.region] ?? -1) > clock_total();
}

/// @function fire_material(structure_row)
/// @returns {Struct} {flam, mat, dur [smoke, flames, collapse]}
function fire_material(_row) {
    var _G = global.__fire;
    var _mat = data_get(_row, "material", "wood");
    var _M = data_get(_G.mats, _mat, undefined);
    var _def_f = (_M == undefined) ? 0.8 : data_get(_M, "flammability", 0.8);
    var _flam = data_get(_row, "flammability", _def_f);
    var _d = (_M == undefined) ? [8, 25, 10] : data_get(_M, "minutes", [8, 25, 10]);
    var _k = clamp(data_get(_row, "hp", 300) / max(1, data_bal("fire.ref_hp", 300)), 0.5, 2);
    var _f = clamp(_flam / max(0.05, _def_f), 0.5, 1.5);
    return { flam: _flam, mat: _mat, dur: [_d[0] * _k / _f, _d[1] * _k / _f, _d[2] * _k / _f] };
}

/// Footprint and structure of a town plot as it stands, or undefined (painted plots, unbuilt, ruined).
function fire__plot_rect(_T, _i) {
    var _P = _T.plots[_i];
    if (_P.state != PlotState.BUILT && _P.state != PlotState.DAMAGED) return undefined;
    if (!_P.def.pinned && _P.def.min_tier > _T.tier) return undefined;
    var _c = _P.def.chain[clamp(_P.level, 0, array_length(_P.def.chain) - 1)];
    var _sid = data_get(_c, "structure", "");
    var _row = (_sid == "") ? undefined : data_row("structures", _sid);
    var _C = (_row == undefined) ? undefined : bld__compiled(_sid, false);       // a town plan stores no building size
    if (_C == undefined) return undefined;
    return { tx: _P.def.pos[0] + data_get(_c, "dx", 0), ty: _P.def.pos[1] + data_get(_c, "dy", 0), w: _C.w, h: _C.h, row: _row };
}

/// Flammability of a ground tile (0 = cannot burn or not loaded).
function fire__tile_flam(_tx, _ty) {
    var _M = fire__map();
    if (!fire__resident(_M, _tx, _ty)) return 0;
    var _ter = map_terrain_name(map_get_terrain(_M, _tx, _ty));
    if (_ter == "farmland") return (map_get_object(_M, _tx, _ty) != 0) ? data_get(global.__fire.tiles, "crops", 0.9) : 0;
    return data_get(global.__fire.tiles, _ter, 0);
}

/// What would burn at a tile: {kind, key, town, plot, uid, tx, ty, w, h, flam, mat, dur, hp} or undefined.
function fire__target(_tx, _ty) {
    _tx = floor(_tx); _ty = floor(_ty);
    var _T = town_at(_tx, _ty);
    if (_T != undefined) {
        for (var _i = 0; _i < array_length(_T.plots); _i++) {
            var _R = fire__plot_rect(_T, _i);
            if (_R == undefined || _tx < _R.tx || _ty < _R.ty || _tx >= _R.tx + _R.w || _ty >= _R.ty + _R.h) continue;
            return fire__target_plot(_T, _i, _R);
        }
    }
    if (bld_attached()) {
        var _uid = bld_at(_tx, _ty);
        var _I = (_uid < 0) ? undefined : bld_instance(_uid);
        if (_I != undefined && _I.state == BLD_INTACT && global.__town.pinned[$ string(_uid)] == undefined) {
            var _row = data_row("structures", _I.def_id);
            if (_row != undefined) {
                var _m = fire_material(_row);
                return { kind: "structure", key: "u:" + string(_uid), town: "", plot: -1, uid: _uid, tx: _I.x, ty: _I.y, w: _I.w, h: _I.h,
                    flam: _m.flam, mat: _m.mat, dur: _m.dur, hp: 1 };
            }
        }
    }
    var _f = fire__tile_flam(_tx, _ty);
    if (_f <= 0) return undefined;
    return { kind: "tile", key: "t:" + string(_tx) + ":" + string(_ty), town: (_T == undefined) ? "" : _T.id, plot: -1, uid: -1,
        tx: _tx, ty: _ty, w: 1, h: 1, flam: _f, mat: "tile", dur: [0, 0, 0], hp: 1 };
}

function fire__target_plot(_T, _i, _R) {
    var _m = fire_material(_R.row);
    return { kind: "structure", key: "p:" + _T.id + ":" + string(_i), town: _T.id, plot: _i, uid: -1, tx: _R.tx, ty: _R.ty, w: _R.w, h: _R.h,
        flam: _m.flam, mat: _m.mat, dur: _m.dur, hp: (_T.plots[_i].state == PlotState.DAMAGED) ? 0.75 : 1 };
}

// =====================================================================================
// Ignition (public)
// =====================================================================================

/// @function fire_ignite_at(tx, ty, [source], [igniter], [force])
/// @description Sets whatever stands at a tile alight. Sources: "torch", "oil", "bomb", "spell", "raid", "lightning",
///              "monster", "spread", "console". Stone and wet ground refuse unless forced (explosions, console).
/// @returns {Struct|Undefined} The new (or existing) entry
function fire_ignite_at(_tx, _ty, _src = "console", _igniter = -1, _force = false) {
    var _t = fire__target(_tx, _ty);
    return (_t == undefined) ? undefined : fire__add(_t, _src, _igniter, _force);
}

/// @function fire_ignite_plot(town, plot_index, [source], [igniter], [force])
/// @returns {Real|Bool|Struct|Undefined}
function fire_ignite_plot(_T, _i, _src = "console", _igniter = -1, _force = false) {
    if (_T == undefined || _i < 0 || _i >= array_length(_T.plots)) return undefined;
    var _R = fire__plot_rect(_T, _i);
    return (_R == undefined) ? undefined : fire__add(fire__target_plot(_T, _i, _R), _src, _igniter, _force);
}

/// @function fire_ignite_radius(tx, ty, radius_tiles, [source], [igniter], [force])
/// @returns {Real} New fires
function fire_ignite_radius(_tx, _ty, _r, _src = "console", _igniter = -1, _force = false) {
    var _n = 0;
    for (var _y = -_r; _y <= _r; _y++) {
        for (var _x = -_r; _x <= _r; _x++) {
            if (_x * _x + _y * _y > _r * _r) continue;
            var _before = global.__fire.stats.ignited;
            fire_ignite_at(_tx + _x, _ty + _y, _src, _igniter, _force);
            _n += global.__fire.stats.ignited - _before;
        }
    }
    return _n;
}

/// Adds an entry under the caps: at a cap the new fire replaces the weakest of its kind, or is dropped (counted).
function fire__add(_t, _src, _igniter, _force) {
    var _G = global.__fire;
    var _old = _G.by_key[$ _t.key];
    if (_old != undefined) return _old;
    if (!_force && (_t.flam < 0.1 || (_src != "torch" && _src != "oil" && fire_is_wet(_t.tx, _t.ty)))) return undefined;
    var _start = (_src == "lightning" || _force) ? 60 : _G.ignite_start;
    var _tile = (_t.kind == "tile");
    if (fire_count(_t.kind) >= (_tile ? _G.cap_t : _G.cap_s) || array_length(_G.list) >= _G.cap_total) {
        var _w = -1;
        for (var _i = 0; _i < array_length(_G.list); _i++) {
            if (_G.list[_i].kind == _t.kind && (_w < 0 || _G.list[_i].intensity < _G.list[_w].intensity)) _w = _i;
        }
        _G.drops += 1;
        if (_w < 0 || _G.list[_w].intensity >= _start) return undefined;
        fire__remove(_G.list[_w]);
    }
    var _e = { id: _G.next_id, key: _t.key, kind: _t.kind, town: _t.town, plot: _t.plot, uid: _t.uid, tx: _t.tx, ty: _t.ty, w: _t.w, h: _t.h,
        hp: _t.hp, intensity: _tile ? 100 : _start, stage: _tile ? 2 : fire_stage_of(_t.hp), flam: _t.flam, mat: _t.mat, dur: _t.dur,
        life: 0, src: _src, igniter: _igniter, age: 0, last: clock_total(), navon: false };
    if (_tile) _e.life = 2 + (rng_hash(_e.tx, _e.ty, FIRE_SALT + 1) mod 5);
    _G.next_id += 1;
    array_push(_G.list, _e);
    _G.by_key[$ _e.key] = _e;
    _G.peak = max(_G.peak, array_length(_G.list));
    _G.stats.ignited += 1;
    var _p = { kind: _e.kind, id: _e.id, pos: [_e.tx, _e.ty], source: _src, igniter_id: _igniter };
    evt_emit("fire_ignited", _p);
    if (!_tile) fire_world_structure_lit(_e);
    return _e;
}

function fire__remove(_e) {
    var _G = global.__fire;
    for (var _i = array_length(_G.list) - 1; _i >= 0; _i--) if (_G.list[_i] == _e) array_delete(_G.list, _i, 1);
    variable_struct_remove(_G.by_key, _e.key);
    if (_e.navon) { nav_obstacle_remove("fire:" + string(_e.id)); _e.navon = false; }
    if (_e.kind == "structure" && _e.town != "") fire_world_town_check(_e.town);
}

// =====================================================================================
// Extinguishing
// =====================================================================================

/// @function fire_extinguish(id)
/// @description The fire goes out; a structure keeps what is left of it (plot `damaged` below 90 %).
/// @returns {Bool}
function fire_extinguish(_id) {
    var _e = fire_entry(_id);
    if (_e == undefined) return false;
    fire__remove(_e);
    global.__fire.stats.out += 1;
    evt_emit("fire_extinguished", { id: _id });
    if (_e.kind == "structure" && _e.plot >= 0 && _e.hp < 0.9) {
        var _T = town_get(_e.town);
        if (_T != undefined && _T.plots[_e.plot].state == PlotState.BUILT) {
            town_set_plot(_T, _e.plot, PlotState.DAMAGED, 0);
            town_build_scan(_T);
        }
    }
    return true;
}

/// @function fire_extinguish_all()
/// @returns {Real}
function fire_extinguish_all() {
    var _G = global.__fire;
    var _n = 0;
    while (array_length(_G.list) > 0) { fire_extinguish(_G.list[array_length(_G.list) - 1].id); _n += 1; }
    _G.pools = [];
    return _n;
}

/// @function fire_bucket(entry)
/// @description One bucket of water: -15 intensity.
function fire_bucket(_e) {
    _e.intensity -= global.__fire.bucket;
    if (_e.intensity <= 0) fire_extinguish(_e.id);
}

// =====================================================================================
// The tick
// =====================================================================================

/// @function fire_update(play)
/// @description obj_game Step, after raid_update. Near fires tick here at 4 Hz (staggered by id); far ones in the Sim hook.
///              Budget `fire.budget_ms` (0.8).
function fire_update(_play) {
    var _G = global.__fire;
    if (_G == undefined || !_play) return;
    _G.frame += 1;
    var _t0 = get_timer();
    var _now = clock_total();
    var _h = actor_player_hero();
    var _hx = -100000, _hy = -100000;
    if (_h != undefined && _h.map_id == WMAPS_OVERWORLD) { _hx = _h.pos_x / TILE; _hy = _h.pos_y / TILE; }
    var _slot = _G.frame mod 15;
    for (var _i = array_length(_G.list) - 1; _i >= 0; _i--) {
        if (_i >= array_length(_G.list)) continue;
        var _e = _G.list[_i];
        if ((_e.id mod 15) != _slot) continue;
        if (point_distance(_hx, _hy, _e.tx, _e.ty) > _G.near) continue;
        fire__advance(_e, _now, 1);
        if (_G.by_key[$ _e.key] == _e) fire_world_near(_e);
    }
    fire_world_update(_hx, _hy);
    _G.ms = (get_timer() - _t0) / 1000;
    if (_G.ms > _G.ms_max) _G.ms_max = _G.ms;
    if (array_length(_G.list) > 0 && (_G.frame mod 600) == 0) fire__log_perf();
}

/// A line in the log every 10 s of burning, so a playtest can be measured without the overlay open (the console and
/// F3 cost frame time themselves).
function fire__log_perf() {
    var _G = global.__fire;
    log_info("fire", "perf: " + string(fire_count("structure")) + " buildings, " + string(fire_count("tile")) + " tiles, dropped " + string(_G.drops)
        + " | fire avg " + string_format(dev_prof_avg_ms("fire"), 1, 3) + " ms, max " + string_format(dev_prof_max_ms("fire"), 1, 3)
        + " ms | fps " + string(fps) + " (real " + string(round(fps_real)) + ")" + (dev_overlay_visible() ? " | F3 open" : ""));
}

/// Catches an entry up to `now` in steps of `step` minutes (at most 12 steps per call: the rest next time).
function fire__advance(_e, _now, _step) {
    var _G = global.__fire;
    var _n = 0;
    while (_e.last < _now && _n < 12) {
        var _k = min(_step, _now - _e.last);
        _e.last += _k;
        fire__minutes(_e, _k);
        if (_G.by_key[$ _e.key] != _e) return;
        _n += 1;
    }
}

/// `k` game minutes of one fire: rain and buckets, burning down, then the neighbours.
function fire__minutes(_e, _k) {
    var _G = global.__fire;
    _e.age += _k;
    var _S = fire__sky(_e.tx, _e.ty);
    if (_e.age > _G.max_age) { fire_extinguish(_e.id); return; }
    if (_S.rain) _e.intensity -= _G.rain_out * _k;
    else _e.intensity = min(100, _e.intensity + _G.regain * _k);
    _e.intensity -= fire_world_water_rate(_e) * _k;
    if (_e.intensity <= 0) { fire_extinguish(_e.id); return; }
    var _season = fire_season_mult(clock_season());
    var _wm = fire_weather_mult(_S.name);
    if (_e.kind == "tile") {
        _e.life -= _k;
        fire__spread_tile(_e, _S.wind, _season, _wm, _k);
        if (_e.life <= 0 && _G.by_key[$ _e.key] == _e) { fire__remove(_e); fire_world_scorch(_e.tx, _e.ty); _G.stats.tiles += 1; }
        return;
    }
    var _crowd = 0;
    for (var _i = 0; _i < array_length(_G.list); _i++) {
        var _o = _G.list[_i];
        if (_o != _e && _o.kind == "structure" && fire__gap(_e, _o.tx, _o.ty, _o.w, _o.h) <= 2) _crowd += 1;
    }
    var _span = (_e.stage == 1) ? (1 - _G.th_flames) : ((_e.stage == 2) ? (_G.th_flames - _G.th_collapse) : _G.th_collapse);
    var _rate = _span / max(1, _e.dur[clamp(_e.stage - 1, 0, 2)]) * (1 + 0.1 * _crowd) * (0.5 + _e.intensity / 200);
    _e.hp = max(0, _e.hp - _rate * _k);
    var _st = fire_stage_of(_e.hp);
    if (_st == 0) {
        _G.stats.burnt += 1;
        fire__remove(_e);
        fire_world_burnt(_e);
        return;
    }
    _e.stage = _st;
    if (_st >= 2) fire__spread_structure(_e, _S.wind, _season, _wm, _k);
}

/// Tiles between an entry's footprint and a rect (0 = touching or overlapping).
function fire__gap(_e, _tx, _ty, _w, _h) {
    var _dx = max(0, _tx - (_e.tx + _e.w), _e.tx - (_tx + _w));
    var _dy = max(0, _ty - (_e.ty + _e.h), _e.ty - (_ty + _h));
    return max(_dx, _dy);
}

function fire__roll(_e, _nkey, _p) {
    return rng_hash01(rng_hash(_e.id, _nkey, FIRE_SALT), _e.age, FIRE_SALT + 2) < _p;
}

/// A flaming building tests the buildings within 2 tiles and the ground tiles around it.
function fire__spread_structure(_e, _wind, _season, _wm, _k) {
    var _G = global.__fire;
    var _cx = _e.tx + _e.w * 0.5, _cy = _e.ty + _e.h * 0.5;
    if (_e.plot >= 0) {
        var _T = town_get(_e.town);
        if (_T != undefined) {
            for (var _i = 0; _i < array_length(_T.plots); _i++) {
                var _def = _T.plots[_i].def;                              // cheap test first: most plots are far away
                if (_i == _e.plot || fire__gap(_e, _def.pos[0], _def.pos[1], _def.w, _def.h) > 2) continue;
                if (_G.by_key[$ "p:" + _T.id + ":" + string(_i)] != undefined) continue;
                var _R = fire__plot_rect(_T, _i);
                if (_R == undefined || fire__gap(_e, _R.tx, _R.ty, _R.w, _R.h) > 2) continue;
                var _m = fire_material(_R.row);
                var _wind_m = fire_wind_mult(_wind, _R.tx + _R.w * 0.5 - _cx, _R.ty + _R.h * 0.5 - _cy);
                var _p = fire_spread_p(_G.base, _m.flam, _season, _wm, _wind_m, _e.intensity, _k);
                if (fire__roll(_e, _i + 1, _p)) fire__add(fire__target_plot(_T, _i, _R), "spread", -1, false);
            }
        }
    }
    // one ground tile of the ring a minute (the ring is walked in order)
    var _ring = 2 * (_e.w + _e.h) + 4;
    var _j = (_e.age + _e.id) mod _ring;
    var _tx = 0, _ty = 0;
    if (_j < _e.w + 2) { _tx = _e.tx - 1 + _j; _ty = _e.ty - 1; }
    else if (_j < 2 * (_e.w + 2)) { _tx = _e.tx - 1 + _j - (_e.w + 2); _ty = _e.ty + _e.h; }
    else if (_j < 2 * (_e.w + 2) + _e.h) { _tx = _e.tx - 1; _ty = _e.ty + _j - 2 * (_e.w + 2); }
    else { _tx = _e.tx + _e.w; _ty = _e.ty + _j - 2 * (_e.w + 2) - _e.h; }
    fire__try_tile(_e, _tx, _ty, _wind, _season, _wm, _k, _cx, _cy);
}

function fire__spread_tile(_e, _wind, _season, _wm, _k) {
    static _dx = [1, -1, 0, 0];
    static _dy = [0, 0, 1, -1];
    for (var _d = 0; _d < 4; _d++) fire__try_tile(_e, _e.tx + _dx[_d], _e.ty + _dy[_d], _wind, _season, _wm, _k, _e.tx + 0.5, _e.ty + 0.5);
}

function fire__try_tile(_e, _tx, _ty, _wind, _season, _wm, _k, _cx, _cy) {
    var _G = global.__fire;
    if (_G.by_key[$ "t:" + string(_tx) + ":" + string(_ty)] != undefined) return;
    var _t = fire__target(_tx, _ty);
    if (_t == undefined || _G.by_key[$ _t.key] != undefined) return;
    var _base = (_t.kind == "tile") ? _G.base_tile : _G.base;
    var _p = fire_spread_p(_base, _t.flam, _season, _wm, fire_wind_mult(_wind, _tx + 0.5 - _cx, _ty + 0.5 - _cy), _e.intensity, _k);
    if (fire__roll(_e, _ty * 4096 + _tx, _p)) fire__add(_t, "spread", -1, false);
}

/// Far fires (and everything during a catch-up): coarse 10-minute steps with the same rules.
function fire__coarse_hook(_now, _state) {
    var _L = global.__fire.list;
    for (var _i = array_length(_L) - 1; _i >= 0; _i--) {
        if (_i >= array_length(_L)) continue;
        var _e = _L[_i];
        if (_now - _e.last >= 10) fire__advance(_e, _now, 10);
    }
    fire_world_coarse(_now);
    return true;
}

function fire__day_hook(_now, _state) {
    fire_world_day(_now);
    return true;
}

// =====================================================================================
// Listeners
// =====================================================================================

/// Somebody else changed a plot: a burnt shell starts its 24 h clock, a burning plot that is gone stops burning.
function fire__on_plot(_p) {
    var _G = global.__fire;
    var _T = town_get(_p.town_id);
    if (_T == undefined) return;
    for (var _i = 0; _i < array_length(_T.plots); _i++) {
        if (_T.plots[_i].def.id != _p.plot_id) continue;
        if (_p.new_state == PlotState.BURNT) fire_world_shell(_p.town_id, _p.plot_id);
        if (_p.new_state != PlotState.BUILT && _p.new_state != PlotState.DAMAGED) {
            var _e = _G.by_key[$ "p:" + _T.id + ":" + string(_i)];
            if (_e != undefined) fire__remove(_e);
        }
        return;
    }
}

function fire__on_lightning(_p) {
    var _G = global.__fire;
    var _tx = floor(_p.x / TILE), _ty = floor(_p.y / TILE);
    var _t = fire__target(_tx, _ty);
    if (_t == undefined || _t.kind != "structure" || _t.h < 5) return;
    if (rng_hash01(rng_hash(_tx, _ty, FIRE_SALT), clock_total(), FIRE_SALT + 4) < _G.lightning) fire__add(_t, "lightning", -1, true);
}

/// Fire damage that lands (spells, fire monsters) sometimes catches what the target stands on or beside.
function fire__on_damaged(_p) {
    if (_p.type != "fire" || _p.dot || _p.attacker_id < 0) return;
    var _tx = floor(_p.pos_x / TILE), _ty = floor(_p.pos_y / TILE);
    if (rng_hash01(rng_hash(_tx, _ty, FIRE_SALT), clock_total() + _p.target_id, FIRE_SALT + 5) >= data_bal("fire.hit_ignite_chance", 0.25)) return;
    fire_ignite_at(_tx, _ty, "spell", _p.attacker_id);
}

// =====================================================================================
// Save module `fire` v1 (order 168)
// =====================================================================================

/// @function fire_export()
/// @returns {Struct}
function fire_export() {
    var _G = global.__fire;
    return { format: 1, next_id: _G.next_id, list: util_deep_copy(_G.list), shells: util_deep_copy(_G.shells), scorched: util_deep_copy(_G.scorched),
        writes: util_deep_copy(_G.writes), restamp: util_deep_copy(_G.restamp), pools: util_deep_copy(_G.pools), homeless: util_deep_copy(_G.homeless),
        ruins: util_deep_copy(_G.ruins), cleared: util_deep_copy(_G.cleared), migrated: _G.migrated, drops: _G.drops };
}

/// @function fire_import(data)
/// @description undefined = new game.
function fire_import(_d) {
    var _G = global.__fire;
    for (var _i = 0; _i < array_length(_G.list); _i++) if (_G.list[_i].navon) nav_obstacle_remove("fire:" + string(_G.list[_i].id));
    light_remove_owner(FIRE_OWNER);
    _G.list = []; _G.by_key = {}; _G.next_id = 1; _G.drops = 0; _G.peak = 0; _G.shells = []; _G.scorched = []; _G.writes = [];
    _G.restamp = []; _G.pools = []; _G.wet = {}; _G.homeless = {}; _G.ruins = {}; _G.cleared = {}; _G.migrated = false; _G.fighters = {};
    fire_world_reset();
    if (!is_struct(_d)) return;
    _G.next_id = max(1, data_get(_d, "next_id", 1));
    _G.shells = util_deep_copy(data_get(_d, "shells", []));
    _G.scorched = util_deep_copy(data_get(_d, "scorched", []));
    _G.writes = util_deep_copy(data_get(_d, "writes", []));
    _G.restamp = util_deep_copy(data_get(_d, "restamp", []));
    _G.pools = util_deep_copy(data_get(_d, "pools", []));
    _G.homeless = util_deep_copy(data_get(_d, "homeless", {}));
    _G.ruins = util_deep_copy(data_get(_d, "ruins", {}));
    _G.cleared = util_deep_copy(data_get(_d, "cleared", {}));
    _G.migrated = data_get(_d, "migrated", false);
    _G.drops = data_get(_d, "drops", 0);
    var _L = data_get(_d, "list", []);
    for (var _j = 0; _j < array_length(_L); _j++) {
        var _e = util_deep_copy(_L[_j]);
        _e.navon = false;
        array_push(_G.list, _e);
        _G.by_key[$ _e.key] = _e;
    }
}

function fire__save() { return fire_export(); }
function fire__load(_d, _bufs) { fire_import(_d); }

/// After every module: town flags, and burnt plots from older saves get a shell clock.
function fire__fixup() {
    var _ids = town_ids();
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _T = town_get(_ids[_i]);
        for (var _p = 0; _p < array_length(_T.plots); _p++) if (_T.plots[_p].state == PlotState.BURNT) fire_world_shell(_T.id, _T.plots[_p].def.id);
        _T.flags[$ "fire_active"] = (fire_town_burning(_T.id) > 0);
    }
}

/// @function fire_hash()
/// @returns {Real} Fingerprint of the burning state and the shells (tests)
function fire_hash() {
    var _G = global.__fire;
    var _s = "";
    for (var _i = 0; _i < array_length(_G.list); _i++) {
        var _e = _G.list[_i];
        _s += _e.key + "," + string(_e.stage) + "," + string(round(_e.hp * 1000)) + "," + string(round(_e.intensity * 10)) + ";";
    }
    for (var _j = 0; _j < array_length(_G.shells); _j++) _s += _G.shells[_j].town + _G.shells[_j].plot + string(_G.shells[_j].at);
    return rng_string_hash(_s);
}
