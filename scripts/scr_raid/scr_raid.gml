// scr_raid (IDE folder Society) — Step 53 part A: threat sources, raid templates, a town's defence, targeting, the approach of a raid
// (one banner agent in the Step 45 Sim: `raid_march`, then `siege`), warnings, the daily growth and launch hook, the save module
// `threats`. The outcome table and every consequence live in scr_raid_resolve; console and selftests in scr_raid_dev.
// Public prefix: `raid_` (threat sources, raids, later the event director). Internal helpers are `raid__*`.
// No random draws and no RNG stream: every roll is a hash of (raid id or source, day, index), so a saved and a live game agree.
// Part A is abstract only (the banner never gets a body: `allowed` is false); Part B materialises raiders and adds the director.
// Docs: docs/systems/threats.md. Schemas: docs/schemas/threats.md, raid_templates.md. Data written by tools/raid/build_raid_data.py.

#macro THREAT_OWNER "raid"
#macro RAID_SALT  5353
#macro RAID_SRC   "raid"
#macro RAID_DAY   1440                 // game minutes in a day (CLOCK_DAY)

/// The phases of a raid: marching, at the walls, finished (finished raids are history only).
enum RaidPhase { APPROACH, SIEGE, DONE }

/// @function raid_init()
/// @description Boot, after crime_init (data, Sim action kinds `raid_march` / `siege`, Sim source `raid`, hooks at order 600,
///              listeners, save module `threats`).
function raid_init() {
    var _tp = data_load_json("data/raid_templates.json");
    var _th = data_load_json("data/threats.json");
    var _G = {
        bal: data_bal("raids", {}),
        table: data_bal("raids.outcome_table", []),
        ratio: data_bal("raids.ratio", [0.6, 1.6]), rpow: max(0.5, data_bal("raids.ratio_power", 1)), scout: data_bal("raids.scout_hours", [6, 12]), sight: data_bal("raids.sight_tiles", 24),
        march: max(1, data_bal("raids.march_tiles_per_hour", 80)), alarm_min: max(0, data_bal("raids.alarm_min", 60)), siege_min: max(1, data_bal("raids.siege_min", 30)),
        wall: data_bal("raids.defence.wall", { none: 1, palisade: 1.3, stone: 1.6 }), gate: data_bal("raids.defence.gate", 1.1),
        tower: data_bal("raids.defence.tower", 0.05), tower_cap: data_bal("raids.defence.tower_cap", 0.2),
        adv: data_bal("raids.defence.adventurer", 0.5), d_min: max(1, data_bal("raids.defence.min", 10)),
        w_wealth: data_bal("raids.target.wealth", 0.4), w_prox: data_bal("raids.target.proximity", 0.3), w_weak: data_bal("raids.target.weakness", 0.3),
        w_retal: data_bal("raids.target.retaliation", 0.5), retal_days: data_bal("raids.target.retaliation_days", 20),
        wealth_k: max(1, data_bal("raids.target.wealth_k", 6000)), road: data_bal("raids.target.road_factor", 1.25),
        c_active: data_bal("raids.caps.active", 3), c_region: data_bal("raids.caps.per_region", 1), c_days: data_bal("raids.caps.town_days", 20),
        c_town: data_bal("raids.caps.town_max", 1), c_town_h: data_bal("raids.caps.town_max_hostile", 2), c_first: data_bal("raids.caps.first_day", 5),
        c_near: data_bal("raids.caps.near_tiles", 10), c_gap: data_bal("raids.caps.launch_gap_days", 1),
        s_share: data_bal("raids.source.share", 0.9), s_min_def: data_bal("raids.source.min_defence_share", 0.35), s_cap: data_bal("raids.source.cap_mult", 1.5),
        s_loot: data_bal("raids.source.loot_power", 0.1), s_members: data_bal("raids.source.min_members", 2),
        p_rise: data_bal("raids.source.pressure.rise", 1.5), p_kill: data_bal("raids.source.pressure.kill", 0.4),
        p_min: data_bal("raids.source.pressure.min", 50), p_after: data_bal("raids.source.pressure.after", 25),
        log_cap: max(10, data_bal("raids.log_cap", 50)),
        tpl: {}, tpl_list: [], src: {}, src_ids: [], zone_pos: undefined,
        // saved state
        raids: [], next_id: 1, epoch: -1, last_launch: -999, town_days: {}, burnt: [], hist: [], log: [], under: {}, alarm: {},
        stats: raid__stats_new()
    };
    global.__threats = _G;
    var _rows = is_struct(_tp) ? data_get(_tp, "rows", []) : [];
    if (array_length(_rows) == 0) log_error("raid", "data/raid_templates.json is missing or empty");
    for (var _i = 0; _i < array_length(_rows); _i++) { _G.tpl[$ _rows[_i].id] = _rows[_i]; array_push(_G.tpl_list, _rows[_i]); }
    var _srows = is_struct(_th) ? data_get(_th, "rows", []) : [];
    if (array_length(_srows) == 0) log_error("raid", "data/threats.json is missing or empty");
    for (var _s = 0; _s < array_length(_srows); _s++) {
        var _row = _srows[_s];
        if (_G.tpl[$ _row.template] == undefined) { log_error("raid", "threats.json " + _row.id + ": unknown template '" + _row.template + "'"); continue; }
        _G.src[$ _row.id] = raid__source_new(_row);
        array_push(_G.src_ids, _row.id);
    }
    array_sort(_G.src_ids, true);
    sim_action_register("raid_march", { start: raid__march_start, position_at: sim_act__move_pos });
    sim_action_register("siege", { start: sim_act__stay_begin, position_at: sim_act__stay_pos, resolve: raid__siege_resolve });
    sim_source_register(RAID_SRC, { cap: 0, valid: raid__src_valid, allowed: raid__src_allowed, materialise: raid__src_mat, dematerialise: raid__src_demat });
    sim_hook_register("raid_coarse", "coarse", 600, raid__coarse_hook);
    sim_hook_register("raid_day", "day", 600, raid__day_hook);
    save_register("threats", 1, raid__save, raid__load, undefined, 166, ["towns", "npcs", "sim", "economy", "law"]);
    save_register_fixup("threats", raid_fixup);
    evt_on("zone_kill", THREAT_OWNER, raid__on_zone_kill);
    evt_on("econ_caravan_ambushed", THREAT_OWNER, raid__on_caravan);
    sim_metric_register("raids launched", function() { return global.__threats.stats.launched; });
    sim_metric_register("raids resolved", function() { return global.__threats.stats.resolved; });
    sim_metric_register("raids sacked", function() { return global.__threats.stats.by[$ "sacked"] ?? 0; });
    sim_metric_register("raid deaths (defenders + civilians)", function() { return global.__threats.stats.dead_def + global.__threats.stats.dead_civ; });
    sim_metric_register("raids active (max)", function() { return global.__threats.stats.active_max; });
    sim_metric_register("raids per town in 20 days (max)", function() { return global.__threats.stats.town_max; });
    sim_metric_register("raids before day 5", function() { return global.__threats.stats.early; });
    raid_detail_init();
    raid_director_init();
    log_info("raid", string(array_length(_G.src_ids)) + " threat sources, " + string(array_length(_rows)) + " templates");
}

function raid__stats_new() {
    return { launched: 0, resolved: 0, by: {}, dead_def: 0, dead_civ: 0, lost_raiders: 0, loot: 0, plots: 0, burnt: 0, active_max: 0, town_max: 0, early: 0, refused: {}, ms_max: 0, detail_s: 0, detailed: 0, body_kills: 0, events: 0 };
}

/// @function raid_shutdown()
function raid_shutdown() {
    if (!variable_global_exists("__threats") || global.__threats == undefined) return;
    evt_off_owner(THREAT_OWNER);
    global.__threats = undefined;
}

// =====================================================================================
// Sources
// =====================================================================================

/// @function raid_roles(template_row, level)
/// @description Template role list for a level: roles whose min_level is reached (the first role always counts).
/// @returns {Array}
function raid_roles(_tpl, _level) {
    var _out = [];
    for (var _i = 0; _i < array_length(_tpl.roles); _i++) if (_tpl.roles[_i].min_level <= _level || _i == 0) array_push(_out, _tpl.roles[_i]);
    return _out;
}

/// @function raid_unit_power(def_id, level)
/// @description Fighting strength of one creature, the same formula as sim_power (sqrt(hp x damage)); 10 + 3 x level when the def is unknown.
/// @returns {Real}
function raid_unit_power(_def, _lv) {
    var _D = actor_def(_def);
    if (_D == undefined) return max(1, 10 + _lv * 3);
    var _hp = actor_creature_stat(_D.hp, _D.growth_hp, _lv, _D.level);
    var _dmg = actor_creature_stat(_D.damage, _D.growth_dmg, _lv, _D.level);
    return max(1, sqrt(max(1, _hp) * max(1, _dmg)));
}

/// @function raid_unit_avg(template_row, level)
/// @returns {Real} Weighted average strength of one raider of a template at a level
function raid_unit_avg(_tpl, _lv) {
    var _roles = raid_roles(_tpl, _lv);
    var _sum = 0, _w = 0;
    for (var _i = 0; _i < array_length(_roles); _i++) {
        _sum += _roles[_i].w * raid_unit_power(_roles[_i].species, max(1, _lv + _roles[_i].lvl_off));
        _w += _roles[_i].w;
    }
    return (_w <= 0) ? 1 : _sum / _w;
}

function raid__source_new(_row) {
    var _G = global.__threats;
    var _lv = (_row.level_lo + _row.level_hi) div 2;
    var _p0 = _row.members * raid_unit_avg(_G.tpl[$ _row.template], _lv);
    return { row: _row, id: _row.id, type: _row.type, level: _lv, power0: _p0, power: _p0, stash: 0, pressure: (_row.type == "monster_pressure") ? 50 : 0,
             cool_until: -1, last_day: -999, raids: 0, lost: 0, active: -1, x: _row.x, y: _row.y };
}

/// @function raid_source(id)
/// @returns {Struct|Undefined} The state of a threat source {row, id, type, level, power0, power, stash, pressure, cool_until, last_day, raids, lost, active, x, y}
function raid_source(_id) { return global.__threats.src[$ _id]; }

/// @function raid_source_ids()
/// @returns {Array} Source ids, sorted (shared: read only)
function raid_source_ids() { return global.__threats.src_ids; }

/// @function raid_template(id)
/// @returns {Struct|Undefined}
function raid_template(_id) { return global.__threats.tpl[$ _id]; }

/// @function raid_source_name(id)
/// @returns {String} Readable name of a source
function raid_source_name(_id) {
    var _S = raid_source(_id);
    return (_S == undefined) ? string(_id) : T(_S.row.name_key);
}

/// @function raid_source_ready(source, day)
/// @description Pure given the source state: not marching, past its cooldown, in season, enough pressure and members.
/// @returns {String} "" when it may launch, else the reason
function raid_source_ready(_S, _day) {
    var _G = global.__threats;
    if (_S.active >= 0) return "already raiding";
    if (_S.cool_until > _day) return "cooling down";
    var _se = _S.row.seasons;
    if (array_length(_se) > 0 && !array_contains(_se, clock_season_name())) return "out of season";
    if (_S.type == "monster_pressure" && _S.pressure < _G.p_min) return "pressure too low";
    if (_S.power < _G.s_members * raid_unit_avg(_G.tpl[$ _S.row.template], _S.level)) return "too few members";
    return "";
}

// =====================================================================================
// Defence
// =====================================================================================

/// @function raid_defence_calc(guard_power, adventurer_power, wall, gates_closed, towers)
/// @description Pure: D = (guards + 0.5 x adventurers) x wall x gate x tower factor. wall = none | palisade | stone; closed gates x1.1;
///              towers +5 % each, at most +20 %. Never below raids.defence.min.
/// @returns {Real}
function raid_defence_calc(_gp, _ap, _wall, _gates, _towers) {
    var _G = global.__threats;
    var _w = _G.wall[$ _wall] ?? 1;
    var _g = _gates ? _G.gate : 1;
    var _t = 1 + min(_G.tower_cap, _G.tower * max(0, _towers));
    return max(_G.d_min, (_gp + _G.adv * _ap) * _w * _g * _t);
}

/// @function raid_defenders(town)
/// @description The people who stand against a raid, weakest first (ties by id): guards and adventurer-class residents.
/// @returns {Struct} {list [{npc, pw, guard}], guards, adv (raw power sums), gn, an}
function raid_defenders(_T) {
    var _out = { list: [], guards: 0, adv: 0, gn: 0, an: 0 };
    var _now = clock_total();
    var _L = npc_town_list(_T.id);
    var _walled = raid_walls_of(_T) != "none";
    var _ranged = global.__threats.d.ranged;                 // archers and mages on the walls count x1.3
    for (var _i = 0; _i < array_length(_L); _i++) {
        var _n = _L[_i];
        if (_n.dead) continue;
        var _J = global.__npc.job_by[$ _n.job];
        var _C = global.__npc.class_by[$ _n.cls];
        var _guard = (_J != undefined && _J.guard);
        var _adv = (_C != undefined && _C.mode == "adventurer");
        if (!_guard && !_adv) continue;
        var _ag = sim_agent(_n.npc_id);
        var _pw = npc_power_at(_n, (_ag == undefined) ? 1 : sim_agent_hpf(_ag, _now));
        if (_walled && (_n.cls == "ranger" || _n.cls == "mage" || _n.job == "battle_mage")) _pw *= _ranged;
        array_push(_out.list, { npc: _n, pw: _pw, guard: _guard });
        if (_guard) { _out.guards += _pw; _out.gn += 1; } else { _out.adv += _pw; _out.an += 1; }
    }
    array_sort(_out.list, function(_a, _b) { return (_a.pw != _b.pw) ? sign(_a.pw - _b.pw) : sign(_a.npc.npc_id - _b.npc.npc_id); });
    return _out;
}

/// @function raid_walls_of(town)
/// @returns {String} none | palisade | stone (world_meta settlement row)
function raid_walls_of(_T) {
    var _ws = world_settlement(_T.id);
    return (_ws == undefined) ? "none" : data_get(_ws, "walls", "none");
}

/// @function raid_towers_of(town)
/// @returns {Real} Standing watchtower plots
function raid_towers_of(_T) {
    var _n = 0;
    for (var _i = 0; _i < array_length(_T.plots); _i++) if (_T.plots[_i].def.type == "watchtower" && _T.plots[_i].state == PlotState.BUILT) _n += 1;
    return _n;
}

/// @function raid_defence(town)
/// @description The town's defence now (Steps 47 / 48 power ratings): guards + 0.5 x adventurer-class residents, x walls x gates x towers.
/// @returns {Struct} {total, guards, adv, gn, an, wall, towers, list}
function raid_defence(_T) {
    var _d = raid_defenders(_T);
    var _walls = raid_walls_of(_T);
    var _tw = raid_towers_of(_T);
    return { total: raid_defence_calc(_d.guards, _d.adv, _walls, _walls != "none", _tw), guards: _d.guards, adv: _d.adv, gn: _d.gn, an: _d.an,
             wall: _walls, towers: _tw, list: _d.list };
}

// =====================================================================================
// Targeting
// =====================================================================================

/// @function raid_wealth(town)
/// @returns {Real} Treasury plus the value of the stockpile at today's prices
function raid_wealth(_T) {
    var _v = max(0, _T.treasury);
    if (econ_town(_T.id) == undefined) return _v;
    for (var _g = 0; _g < econ_good_count(); _g++) {
        var _id = econ_good(_g).id;
        _v += econ_stock(_T.id, _id) * econ_price(_T.id, _id);
    }
    return _v;
}

/// @function raid_target_score(wealth_n, proximity, weakness, retaliation)
/// @description Pure: 0.4 x wealth + 0.3 x proximity + 0.3 x weakness - retaliation (all inputs 0..1).
/// @returns {Real}
function raid_target_score(_wealth, _prox, _weak, _retal) {
    var _G = global.__threats;
    return _G.w_wealth * _wealth + _G.w_prox * _prox + _G.w_weak * _weak - _retal;
}

/// @function raid_recent_count(town, day)
/// @returns {Real} Raids launched against the town in the last `town_days` days
function raid_recent_count(_town, _day) {
    var _G = global.__threats;
    var _L = _G.town_days[$ _town];
    if (_L == undefined) return 0;
    var _n = 0;
    for (var _i = 0; _i < array_length(_L); _i++) if (_day - _L[_i] < _G.c_days) _n += 1;
    return _n;
}

/// @function raid_pick_target(source, [day])
/// @description The best town within the source's radius (straight distance x 1.25 stands in for the road): highest score, ties keep the first town in file order.
///              Towns that are under raid, the source's own faction and empty towns are skipped.
/// @returns {Struct|Undefined} {town, score, defence, attack, dist}
function raid_pick_target(_S, _day = undefined) {
    var _G = global.__threats;
    var _d = (_day == undefined) ? clock_day_index() : _day;
    var _ids = town_ids();
    var _best = undefined;
    var _a_pot = _S.power * _G.s_share;
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _T = town_get(_ids[_i]);
        if (_T == undefined || _T.faction == "outlaws" || raid_under(_T.id)) continue;
        var _dist = point_distance(_S.x, _S.y, _T.plan.centre[0], _T.plan.centre[1]) * _G.road;
        if (_dist > _S.row.radius || npc_population(_T.id) <= 0) continue;
        var _def = raid_defence(_T);
        var _wn = raid_wealth(_T);
        _wn = _wn / (_wn + _G.wealth_k);
        var _weak = 1 - _def.total / (_def.total + _a_pot);
        var _retal = (raid_recent_count(_T.id, _d) > 0) ? _G.w_retal : 0;
        var _sc = raid_target_score(_wn, 1 - _dist / max(1, _S.row.radius), _weak, _retal);
        if (_best == undefined || _sc > _best.score + 0.000001) {                       // ties keep the first town (town_ids is in file order)
            _best = { town: _T.id, score: _sc, defence: _def.total, attack: _a_pot, dist: _dist };
        }
    }
    return _best;
}

/// @function raid_caps_check(town, [day])
/// @description The pacing rules of Part A: at most 3 raids at once and 1 per region, at most 1 raid per town in 20 days (Hostile 2), none
///              before day 5, none while the hero stands within 10 tiles of the town unless the world is Hostile.
/// @returns {String} "" when a raid may start now, else the reason
function raid_caps_check(_town, _day = undefined) {
    var _G = global.__threats;
    var _d = (_day == undefined) ? clock_day_index() : _day;
    var _T = town_get(_town);
    if (_T == undefined) return "no such town";
    if (_G.epoch < 0 || _d - _G.epoch + 1 < _G.c_first) return "too early (day " + string(_G.c_first) + ")";
    if (array_length(_G.raids) >= _G.c_active) return "too many raids at once";
    var _reg = chron_region_of(_T);
    for (var _i = 0; _i < array_length(_G.raids); _i++) {
        var _o = town_get(_G.raids[_i].town);
        if (_o != undefined && chron_region_of(_o) == _reg && _G.c_region <= 1) return "a raid is already under way in that region";
    }
    var _hostile = (data_rules_aggression_mult() >= 1.5);
    if (raid_recent_count(_town, _d) >= (_hostile ? _G.c_town_h : _G.c_town)) return "raided in the last " + string(_G.c_days) + " days";
    var _h = actor_player_hero();
    if (_h != undefined && !_hostile && _h.map_id == WMAPS_OVERWORLD
        && point_distance(_h.pos_x, _h.pos_y, _T.plan.centre[0] * TILE, _T.plan.centre[1] * TILE) <= _G.c_near * TILE) return "the hero is within " + string(_G.c_near) + " tiles";
    return "";
}

// =====================================================================================
// Composition
// =====================================================================================

/// @function raid_comp_counts(weights, n, seed)
/// @description Pure: n split over weights by largest remainder (ties broken by a hash of the seed and the index).
/// @returns {Array} Counts, one per weight
function raid_comp_counts(_w, _n, _seed) {
    var _k = array_length(_w);
    var _out = array_create(_k, 0);
    var _sum = 0;
    for (var _i = 0; _i < _k; _i++) _sum += _w[_i];
    if (_sum <= 0 || _n <= 0) return _out;
    var _rem = [];
    var _used = 0;
    for (var _j = 0; _j < _k; _j++) {
        var _exact = _n * _w[_j] / _sum;
        _out[_j] = floor(_exact);
        _used += _out[_j];
        array_push(_rem, { i: _j, f: _exact - _out[_j], t: rng_hash01(_seed, _j, RAID_SALT + 9) });
    }
    array_sort(_rem, function(_a, _b) { return (_a.f != _b.f) ? sign(_b.f - _a.f) : sign(_b.t - _a.t); });
    for (var _m = 0; _m < _n - _used && _m < _k; _m++) _out[_rem[_m].i] += 1;
    return _out;
}

/// @function raid_comp(template_row, level, target_power, seed)
/// @description The raiders of a raid whose strength is about `target_power`: n = round(target / average unit), at least 2, split
///              over the template roles by weight; a raid of 5 or more always has its leader role.
/// @returns {Struct} {comp [{role, def, lv, n, pw, leader}], n, power}
function raid_comp(_tpl, _lv, _target, _seed) {
    var _roles = raid_roles(_tpl, _lv);
    var _unit = raid_unit_avg(_tpl, _lv);
    var _n = clamp(round(_target / max(1, _unit)), 2, 400);
    var _w = [];
    for (var _i = 0; _i < array_length(_roles); _i++) array_push(_w, _roles[_i].w);
    var _cnt = raid_comp_counts(_w, _n, _seed);
    if (_n >= 5) {
        for (var _l = 0; _l < array_length(_roles); _l++) {
            if (data_get(_roles[_l], "leader", false) && _cnt[_l] == 0) {
                var _big = 0;
                for (var _b = 1; _b < array_length(_cnt); _b++) if (_cnt[_b] > _cnt[_big]) _big = _b;
                if (_cnt[_big] > 1) { _cnt[_big] -= 1; _cnt[_l] += 1; }
            }
        }
    }
    var _out = { comp: [], n: 0, power: 0 };
    for (var _r = 0; _r < array_length(_roles); _r++) {
        if (_cnt[_r] <= 0) continue;
        var _lvl = max(1, _lv + _roles[_r].lvl_off);
        var _pw = raid_unit_power(_roles[_r].species, _lvl);
        array_push(_out.comp, { role: _roles[_r].id, def: _roles[_r].species, lv: _lvl, n: _cnt[_r], pw: _pw, leader: data_get(_roles[_r], "leader", false) });
        _out.n += _cnt[_r];
        _out.power += _cnt[_r] * _pw;
    }
    return _out;
}

/// @function raid_ratio_for(aggression, roll)
/// @description Pure: the raid's strength ratio r = lerp(0.6, 1.6, (aggression +- 0.1 by the roll) ^ ratio_power), kept inside [0.6, 1.6].
/// @returns {Real}
function raid_ratio_for(_aggr, _roll) {
    var _G = global.__threats;
    return clamp(lerp(_G.ratio[0], _G.ratio[1], power(clamp(_aggr + (_roll - 0.5) * 0.2, 0, 1), _G.rpow)), _G.ratio[0], _G.ratio[1]);
}

// =====================================================================================
// Launching a raid
// =====================================================================================

/// @function raid_get(id)
/// @returns {Struct|Undefined} An active raid {id, src, town, phase, t0, eta, warn_at, alarm_at, siege_end, banner, power, defence, r, comp, n0, n, dn, gate, from, warned, alarmed, manual}
function raid_get(_id) {
    var _L = global.__threats.raids;
    for (var _i = 0; _i < array_length(_L); _i++) if (_L[_i].id == _id) return _L[_i];
    return undefined;
}

/// @function raid_list()
/// @returns {Array} Active raids (shared: read only)
function raid_list() { return global.__threats.raids; }

/// @function raid_count()
/// @returns {Real} Active raids
function raid_count() { return array_length(global.__threats.raids); }

/// @function raid_under(town_id)
/// @returns {Bool} A raid has been sighted and not yet resolved (Step 48 sends no settlers; the town flag `under_raid`)
function raid_under(_town) {
    if (!variable_global_exists("__threats") || global.__threats == undefined) return false;
    return global.__threats.under[$ _town] != undefined;
}

/// @function raid_alarm(town_id)
/// @returns {Bool} The alarm bell rings (raiders are inside the watchtowers' sight)
function raid_alarm(_town) {
    if (!variable_global_exists("__threats") || global.__threats == undefined) return false;
    return global.__threats.alarm[$ _town] == true;
}

/// @function raid_reinforce(town_id)
/// @returns {Bool} The town asked for more guards after a raid ("reinforce guards"): Step 51 aims high for `reinforce_days` days
function raid_reinforce(_town) {
    if (!variable_global_exists("__threats") || global.__threats == undefined) return false;
    var _T = town_get(_town);
    return _T != undefined && (_T.flags[$ "reinforce_until"] ?? -1) >= clock_day_index();
}

/// The gate or wall point the raiders walk to (px): the settlement gate nearest to where they come from, else the centre.
function raid__gate_point(_T, _fx, _fy) {
    var _ws = world_settlement(_T.id);
    var _best = undefined, _bd = infinity;
    var _g = (_ws == undefined) ? [] : data_get(_ws, "gates", []);
    for (var _i = 0; _i < array_length(_g); _i++) {
        var _d = point_distance(_g[_i][0] * TILE + 8, _g[_i][1] * TILE + 8, _fx, _fy);
        if (_d < _bd) { _bd = _d; _best = [_g[_i][0] * TILE + 8, _g[_i][1] * TILE + 8]; }
    }
    return (_best == undefined) ? [_T.plan.centre[0] * TILE + 8, _T.plan.centre[1] * TILE + 8] : _best;
}

/// @function raid_start(source_id, town_id, [opts])
/// @description Launches a raid: composition from the target's defence, a banner agent that marches (`raid_march`), a warning when
///              scouts see it (6-12 h before), the alarm inside the towers' sight, then the siege and the resolution.
///              opts {force: skip pacing rules and readiness (dev), ratio: fix r (dev), reason: text for the log}.
/// @returns {Struct} {ok, why, raid}
function raid_start(_src, _town, _opts = undefined) {
    var _G = global.__threats;
    var _o = is_struct(_opts) ? _opts : {};
    var _force = _o[$ "force"] ?? false;
    var _S = raid_source(_src);
    var _T = town_get(_town);
    if (_S == undefined) return { ok: false, why: "no threat source '" + string(_src) + "'", raid: undefined };
    if (_T == undefined) return { ok: false, why: "no town '" + string(_town) + "'", raid: undefined };
    var _day = clock_day_index();
    var _now = clock_total();
    if (_S.active >= 0) return { ok: false, why: "that source is already raiding", raid: undefined };
    if (raid_under(_town)) return { ok: false, why: "that town is already under raid", raid: undefined };
    if (!_force) {
        var _why = raid_source_ready(_S, _day);
        if (_why == "") _why = raid_caps_check(_town, _day);
        if (_why != "") { _G.stats.refused[$ _why] = (_G.stats.refused[$ _why] ?? 0) + 1; return { ok: false, why: _why, raid: undefined }; }
    }
    var _rid = _G.next_id;
    var _def = raid_defence(_T);
    var _hsh = rng_hash(_rid, rng_string_hash(_src), RAID_SALT);
    var _r = (_o[$ "ratio"] != undefined) ? _o.ratio : raid_ratio_for(_S.row.aggression, rng_hash01(_hsh, 0, RAID_SALT + 1));
    var _want = _def.total * _r;
    if (_o[$ "ratio"] == undefined) {
        _want = min(_want, _S.power * _G.s_share);
        if (!_force && _S.power < _G.s_min_def * _def.total) { _G.stats.refused[$ "too weak"] = (_G.stats.refused[$ "too weak"] ?? 0) + 1; return { ok: false, why: "the source is too weak for that town", raid: undefined }; }
    }
    var _tpl = _G.tpl[$ _S.row.template];
    var _lv = clamp(_S.level, 1, 100);
    var _c = raid_comp(_tpl, _lv, _want, _hsh);
    if (_c.n <= 0) return { ok: false, why: "no raiders", raid: undefined };
    var _from = [_S.x * TILE + 8, _S.y * TILE + 8];
    var _to = raid__gate_point(_T, _from[0], _from[1]);
    var _route = sim_route(_from[0], _from[1], _to[0], _to[1], true);
    var _min = raid_march_minutes(_route.len);
    var _banner_def = _c.comp[0].def;
    var _most = 0;
    for (var _k = 0; _k < array_length(_c.comp); _k++) if (_c.comp[_k].n > _most) { _most = _c.comp[_k].n; _banner_def = _c.comp[_k].def; }
    var _g = sim_agent_add(RAID_SRC, 0, ActorKind.MONSTER, _banner_def, WMAPS_OVERWORLD, _from[0], _from[1], _lv, 1, { meta: { rid: _rid } });
    var _R = {
        id: _rid, src: _src, town: _town, phase: RaidPhase.APPROACH, t0: _now, eta: _now + _min, warn_at: _now, alarm_at: _now, siege_end: -1,
        banner: _g.aid, power: _c.power, defence: _def.total, r: _c.power / max(0.0001, _def.total), comp: _c.comp, n0: _c.n, n: _c.n, dn: _def.gn + _def.an,
        from: _from, gate: _to, warned: false, alarmed: false, manual: _force, reason: _o[$ "reason"] ?? "", lost_power: 0
    };
    raid__detail_defaults(_R);
    sim_action_set(_g, "raid_march", { x0: _from[0], y0: _from[1], x1: _to[0], y1: _to[1], rid: _rid }, _now);
    if (_g.act != undefined) _R.eta = _g.act.eta_min;
    var _tm = raid_times(_now, _R.eta, _hsh);
    _R.warn_at = _tm.warn_at;
    _R.alarm_at = _tm.alarm_at;
    _G.next_id += 1;
    array_push(_G.raids, _R);
    _S.active = _rid;
    _S.raids += 1;
    _S.last_day = _day;
    var _TD = _G.town_days[$ _town] ?? [];
    _G.town_days[$ _town] = _TD;
    array_push(_TD, _day);
    while (array_length(_TD) > 8) array_delete(_TD, 0, 1);
    _G.stats.launched += 1;
    _G.stats.active_max = max(_G.stats.active_max, array_length(_G.raids));
    _G.stats.town_max = max(_G.stats.town_max, raid_recent_count(_town, _day));
    if (_G.epoch < 0 || _day - _G.epoch + 1 < _G.c_first) _G.stats.early += (_force ? 0 : 1);
    raid__log("launch #" + string(_rid) + " " + _src + " -> " + _town + ": " + string(_c.n) + " raiders, power " + string(round(_c.power)) + " vs defence "
        + string(round(_def.total)) + " (r " + string_format(_R.r, 1, 2) + "), eta " + string(_R.eta - _now) + " min");
    return { ok: true, why: "", raid: _R };
}

/// @function raid_march_minutes(route_length_px)
/// @description Pure: game minutes a raid needs for a route at `raids.march_tiles_per_hour` (at least 30).
/// @returns {Real}
function raid_march_minutes(_len) { return max(30, ceil(_len / TILE / global.__threats.march * 60)); }

/// @function raid_times(now, eta, hash)
/// @description Pure: when scouts sight the raid (6-12 h before the ETA, drawn from the hash) and when the alarm rings (the raiders
///              are within the towers' 24 tiles), never before `now`.
/// @returns {Struct} {warn_at, alarm_at}
function raid_times(_now, _eta, _hsh) {
    var _G = global.__threats;
    var _sh = lerp(_G.scout[0], _G.scout[1], rng_hash01(_hsh, 2, RAID_SALT + 1));
    return { warn_at: max(_now, _eta - round(_sh * 60)), alarm_at: max(_now, _eta - max(round(_G.sight / _G.march * 60), _G.alarm_min)) };
}

/// Sim action `raid_march`: the minutes come from the route length.
function raid__march_start(_g, _p, _now) {
    return raid_march_minutes(sim__route_of(_g).len);
}

function raid__src_valid(_g) { return raid_get(data_get(_g.meta, "rid", -1)) != undefined; }

function raid__src_allowed(_g) { return false; }          // the banner stays a record: raiders' bodies are made by scr_raid_detail

function raid__src_mat(_g) { return undefined; }

function raid__src_demat(_g, _a) { }

/// The siege action ended: the table decides (scr_raid_resolve).
function raid__siege_resolve(_g, _act, _now) {
    var _R = raid_get(data_get(_act.params, "rid", -1));
    if (_R == undefined || _R.detail) return;                 // a detailed siege ends when the fight does
    raid_resolve(_R.id);
}

// =====================================================================================
// The march: scouts, alarm, arrival (Sim coarse hook, every 10 game minutes)
// =====================================================================================

function raid__coarse_hook(_now, _state) {
    var _G = global.__threats;
    raid__evac_expire(_now);
    if (array_length(_G.raids) == 0) return true;
    var _t0 = get_timer();
    for (var _i = array_length(_G.raids) - 1; _i >= 0; _i--) {
        var _R = _G.raids[_i];
        if (_R.phase == RaidPhase.APPROACH) {
            if (_R.turned) continue;                                // turning back: raid_call_off ends it
            if (!_R.warned && _now >= _R.warn_at) raid__warn(_R, _now);
            if (!_R.alarmed && _now >= _R.alarm_at) raid__alarm(_R, _now);
            if (_now >= _R.eta) raid__siege_begin(_R, _now);
        } else if (_R.phase == RaidPhase.SIEGE && !_R.detail && _now >= _R.siege_end + 15) {
            raid_resolve(_R.id);                    // the Sim agent did not finish the siege (lost banner): never a soft lock
        }
    }
    var _ms = (get_timer() - _t0) / 1000;
    if (_ms > _G.stats.ms_max) _G.stats.ms_max = _ms;
    return true;
}

/// Scouts sight the raid: the town is under raid from now until the all-clear.
function raid__warn(_R, _now) {
    var _G = global.__threats;
    _R.warned = true;
    _G.under[$ _R.town] = _R.id;
    var _T = town_get(_R.town);
    if (_T != undefined) _T.flags[$ "under_raid"] = true;
    npc_goal_threat_set(_R.town, 0.6);
    var _p = { raid_id: _R.id, town_id: _R.town, eta_min: max(0, _R.eta - _now) };
    evt_emit("raid_warned", _p);
    raid_toast(T("raid.toast.sighted", [raid_dir__town_name(_R.town), raid_eta_text(_p.eta_min)]), "warn");
}

/// The raiders are inside the towers' sight: the alarm bell rings.
function raid__alarm(_R, _now) {
    var _G = global.__threats;
    if (!_R.warned) raid__warn(_R, _now);
    _R.alarmed = true;
    if (_G.alarm[$ _R.town] != true) {
        _G.alarm[$ _R.town] = true;
        evt_emit("town_alarm_changed", { town_id: _R.town, active: true });
        raid_evac_begin(_R.town);
        raid_toast(T("raid.toast.alarm", [raid_dir__town_name(_R.town)]), "warn");        // TODO(step-78): the alarm bell sound
    }
    npc_goal_threat_set(_R.town, 1);
}

/// They reached the gate: the siege starts and runs for `raids.siege_min` minutes.
function raid__siege_begin(_R, _now) {
    var _G = global.__threats;
    if (!_R.warned) raid__warn(_R, _now);
    if (!_R.alarmed) raid__alarm(_R, _now);
    _R.phase = RaidPhase.SIEGE;
    _R.siege_end = _now + _G.siege_min;
    var _g = sim_agent(_R.banner);
    if (_g != undefined) sim_action_set(_g, "siege", { px: _R.gate[0], py: _R.gate[1], dur: _G.siege_min, rid: _R.id }, _now);
    evt_emit("raid_started", { raid_id: _R.id, town_id: _R.town });
}

// =====================================================================================
// Daily hook (Sim order 600): growth, pressure, burnt plots, launches
// =====================================================================================

function raid__day_hook(_now, _state) {
    var _t0 = get_timer();
    raid_day(_now);
    var _ms = (get_timer() - _t0) / 1000;
    if (_ms > global.__threats.stats.ms_max) global.__threats.stats.ms_max = _ms;
    return true;
}

/// @function raid_day(now_minute)
/// @description One day of the threats: sources grow (monster pressure rises), burnt plots crumble (until Step 54), then
///              ready sources may launch (raids.auto). At most one launch a day.
function raid_day(_now) {
    var _G = global.__threats;
    var _today = _now div RAID_DAY;
    if (_G.epoch < 0 && !story_prologue_active()) _G.epoch = _today;
    for (var _i = 0; _i < array_length(_G.src_ids); _i++) {
        var _S = _G.src[$ _G.src_ids[_i]];
        if (_S.type == "monster_pressure") {
            _S.pressure = min(100, _S.pressure + _G.p_rise);
            _S.power = _S.power0 * _S.pressure / 100;
        } else if (_S.row.growth > 0) {
            _S.power = min(_S.power0 * _G.s_cap, _S.power + _S.row.growth * _S.power0);
        }
    }
    raid_crumble(_today);
    if (!(_G.bal[$ "auto"] ?? true) || _G.epoch < 0 || _today - _G.last_launch < _G.c_gap) return;
    var _mult = data_rules_aggression_mult();
    if (_mult <= 0) return;
    var _p0 = data_bal("raids.source_day_p", 0.012);
    for (var _s = 0; _s < array_length(_G.src_ids); _s++) {
        var _S2 = _G.src[$ _G.src_ids[_s]];
        if (raid_source_ready(_S2, _today) != "") continue;
        var _roll = rng_hash01(rng_hash(rng_string_hash(_S2.id), _today, RAID_SALT), 3, RAID_SALT + 2);
        if (_roll >= _p0 * _S2.row.aggression * _mult) continue;
        var _t = raid_pick_target(_S2, _today);
        if (_t == undefined) continue;
        var _res = raid_start(_S2.id, _t.town, { reason: "auto" });
        if (_res.ok) { _G.last_launch = _today; break; }
    }
}

/// @function raid_crumble(day)
/// @description TODO(step-54): until the fire simulation exists, a plot burnt by a raid becomes a ruin after `burnt_crumble_days` days
///              (Step 54 owns "burnt -> ruin after 24 h"; remove this then) so that the builders can rebuild it.
function raid_crumble(_today) {
    var _G = global.__threats;
    var _days = data_bal("raids.consequence.burnt_crumble_days", 1);
    for (var _i = array_length(_G.burnt) - 1; _i >= 0; _i--) {
        var _b = _G.burnt[_i];
        if (_today - _b.day < _days) continue;
        var _T = town_get(_b.town);
        if (_T != undefined) {
            for (var _p = 0; _p < array_length(_T.plots); _p++) {
                if (_T.plots[_p].def.id == _b.plot && _T.plots[_p].state == PlotState.BURNT) { town_set_plot(_T, _p, PlotState.RUINED, 0); break; }
            }
            town_build_scan(_T);
        }
        array_delete(_G.burnt, _i, 1);
    }
}

// =====================================================================================
// Listeners
// =====================================================================================

/// World zone id -> position (tiles), built once from world_meta.
function raid__zone_pos(_id) {
    var _G = global.__threats;
    if (_G.zone_pos == undefined) {
        var _m = world_meta();
        if (!is_struct(_m)) return undefined;
        _G.zone_pos = {};
        var _z = data_get(_m, "spawn_zones", []);
        for (var _i = 0; _i < array_length(_z); _i++) _G.zone_pos[$ _z[_i].id] = [_z[_i].x, _z[_i].y];
    }
    return _G.zone_pos[$ _id];
}

/// Step 21 `zone_kill`: killing monsters lowers the pressure of the nearest monster-pressure source (within its radius).
function raid__on_zone_kill(_p) {
    var _G = global.__threats;
    var _pos = raid__zone_pos(_p.zone_id);
    if (_pos == undefined) return;
    var _best = undefined, _bd = infinity;
    for (var _i = 0; _i < array_length(_G.src_ids); _i++) {
        var _S = _G.src[$ _G.src_ids[_i]];
        if (_S.type != "monster_pressure") continue;
        var _d = point_distance(_S.x, _S.y, _pos[0], _pos[1]);
        if (_d <= _S.row.radius && _d < _bd) { _bd = _d; _best = _S; }
    }
    if (_best != undefined) {
        _best.pressure = max(0, _best.pressure - _G.p_kill);
        _best.power = _best.power0 * _best.pressure / 100;
    }
}

/// Step 50 `econ_caravan_ambushed`: lost cargo goes to the nearest bandit source (within 150 tiles), +10 % of its value to its power.
function raid__on_caravan(_p) {
    var _G = global.__threats;
    if (_p.outcome == "delivered" || _p.cargo_lost <= 0 || !is_array(_p.pos)) return;
    var _best = undefined, _bd = 150;
    for (var _i = 0; _i < array_length(_G.src_ids); _i++) {
        var _S = _G.src[$ _G.src_ids[_i]];
        if (_S.type != "bandits") continue;
        var _d = point_distance(_S.x, _S.y, _p.pos[0] / TILE, _p.pos[1] / TILE);
        if (_d < _bd) { _bd = _d; _best = _S; }
    }
    if (_best == undefined) return;
    _best.stash += _p.cargo_lost;
    _best.power = min(_best.power0 * _G.s_cap, _best.power + _G.s_loot * _p.cargo_lost);
}

// =====================================================================================
// Save module `threats` v1 (order 166, after towns, npcs, sim, economy, law)
// =====================================================================================

/// @function raid_export()
/// @returns {Struct} The saved state (plain data)
function raid_export() {
    var _G = global.__threats;
    var _s = {};
    for (var _i = 0; _i < array_length(_G.src_ids); _i++) {
        var _S = _G.src[$ _G.src_ids[_i]];
        _s[$ _S.id] = { p: _S.power, st: _S.stash, pr: _S.pressure, cu: _S.cool_until, ld: _S.last_day, rd: _S.raids, ls: _S.lost, ac: _S.active };
    }
    return { format: 1, next_id: _G.next_id, epoch: _G.epoch, last_launch: _G.last_launch, src: _s, raids: util_deep_copy(_G.raids),
             town_days: util_deep_copy(_G.town_days), burnt: util_deep_copy(_G.burnt), hist: util_deep_copy(_G.hist), log: util_deep_copy(_G.log),
             stats: util_deep_copy(_G.stats), under: util_deep_copy(_G.under), alarm: util_deep_copy(_G.alarm), dir: raid_director_export() };
}

function raid__save() { return raid_export(); }

/// @function raid_reset()
/// @description New game: every source at full strength, no raids, no history.
function raid_reset() {
    var _G = global.__threats;
    _G.evac = {}; _G.kick = []; _G.kick_i = 0; _G.bodymap = {}; _G.bodydead = {};
    _G.raids = []; _G.next_id = 1; _G.epoch = -1; _G.last_launch = -999; _G.town_days = {}; _G.burnt = []; _G.hist = []; _G.log = []; _G.under = {}; _G.alarm = {};
    _G.stats = raid__stats_new();
    for (var _i = 0; _i < array_length(_G.src_ids); _i++) {
        var _S = _G.src[$ _G.src_ids[_i]];
        _S.power = _S.power0; _S.stash = 0; _S.pressure = (_S.type == "monster_pressure") ? 50 : 0;
        _S.cool_until = -1; _S.last_day = -999; _S.raids = 0; _S.lost = 0; _S.active = -1;
    }
    raid_director_reset();
    raid__flags_sync();
}

/// Town flags follow the module: `under_raid` is true exactly while a sighted raid is unresolved.
function raid__flags_sync() {
    var _G = global.__threats;
    var _ids = town_ids();
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _T = town_get(_ids[_i]);
        if (_T != undefined) _T.flags[$ "under_raid"] = (_G.under[$ _ids[_i]] != undefined);
    }
}

/// @function raid_import(data)
/// @description undefined = new game. Unknown sources or towns are dropped; missing fields take their defaults.
function raid_import(_d) {
    var _G = global.__threats;
    raid_reset();
    if (!is_struct(_d)) return;
    _G.next_id = max(1, data_get(_d, "next_id", 1));
    _G.epoch = data_get(_d, "epoch", -1);
    _G.last_launch = data_get(_d, "last_launch", -999);
    var _s = data_get(_d, "src", {});
    var _ids = variable_struct_get_names(_s);
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _S = raid_source(_ids[_i]);
        if (_S == undefined) continue;
        var _x = _s[$ _ids[_i]];
        _S.power = data_get(_x, "p", _S.power0); _S.stash = data_get(_x, "st", 0); _S.pressure = data_get(_x, "pr", _S.pressure);
        _S.cool_until = data_get(_x, "cu", -1); _S.last_day = data_get(_x, "ld", -999); _S.raids = data_get(_x, "rd", 0);
        _S.lost = data_get(_x, "ls", 0); _S.active = -1;
    }
    var _rs = data_get(_d, "raids", []);
    for (var _r = 0; _r < array_length(_rs); _r++) {
        var _R = util_deep_copy(_rs[_r]);
        var _S2 = raid_source(_R.src);
        if (_S2 == undefined || town_get(_R.town) == undefined) { log_warn("raid", "saved raid #" + string(_R.id) + " dropped (source or town is gone)"); continue; }
        raid__detail_defaults(_R);
        _R.detail = false; _R.bodies = [];
        _S2.active = _R.id;
        array_push(_G.raids, _R);
    }
    _G.town_days = util_deep_copy(data_get(_d, "town_days", {}));
    _G.burnt = util_deep_copy(data_get(_d, "burnt", []));
    _G.hist = util_deep_copy(data_get(_d, "hist", []));
    _G.log = util_deep_copy(data_get(_d, "log", []));
    var _st = data_get(_d, "stats", undefined);
    if (is_struct(_st)) { var _def = raid__stats_new(); var _k = variable_struct_get_names(_def); for (var _j = 0; _j < array_length(_k); _j++) _def[$ _k[_j]] = _st[$ _k[_j]] ?? _def[$ _k[_j]]; _G.stats = _def; }
    _G.under = util_deep_copy(data_get(_d, "under", {}));
    _G.alarm = util_deep_copy(data_get(_d, "alarm", {}));
    raid_director_import(data_get(_d, "dir", undefined));
    for (var _u = 0; _u < array_length(_G.raids); _u++) {
        var _rr = _G.raids[_u];
        if (_rr.warned) _G.under[$ _rr.town] = _rr.id;
    }
    raid__flags_sync();
}

function raid__load(_d, _bufs) { raid_import(_d); }

/// @function raid_fixup()
/// @description After every module loaded: the banners are Sim agents again (module `sim` gives back their actions; one whose action was
///              lost starts it again from the raid's own clock), threat levels and alarms are rebuilt.
function raid_fixup() {
    var _G = global.__threats;
    var _now = clock_total();
    for (var _i = 0; _i < array_length(_G.raids); _i++) {
        var _R = _G.raids[_i];
        var _g = sim_agent_add(RAID_SRC, _R.banner, ActorKind.MONSTER, _R.comp[0].def, WMAPS_OVERWORLD, _R.from[0], _R.from[1], _R.comp[0].lv, 1, { meta: { rid: _R.id } });
        if (_g.act == undefined) {
            if (_R.phase == RaidPhase.APPROACH) {
                sim_action_set(_g, "raid_march", { x0: _R.from[0], y0: _R.from[1], x1: _R.gate[0], y1: _R.gate[1], rid: _R.id }, _now);
                _R.eta = max(_now + 1, _R.eta);
            } else {
                sim_action_set(_g, "siege", { px: _R.gate[0], py: _R.gate[1], dur: max(1, _R.siege_end - _now), rid: _R.id }, _now);
            }
        }
        if (_R.warned) npc_goal_threat_set(_R.town, _R.alarmed ? 1 : 0.6);
        if (_R.alarmed) raid_evac_begin(_R.town);
    }
    raid_director_fixup();
}

/// @function raid_hash()
/// @returns {String} Fingerprint of the saved state (save round trip, split-run hash)
function raid_hash() {
    var _G = global.__threats;
    var _h = RNG_FNV_OFFSET;
    for (var _i = 0; _i < array_length(_G.src_ids); _i++) {
        var _S = _G.src[$ _G.src_ids[_i]];
        _h = rng_hash(_h, string_length(_S.id) * 31 + round(_S.power * 10), round(_S.stash) + _S.raids * 7 + _S.cool_until);
    }
    for (var _r = 0; _r < array_length(_G.raids); _r++) {
        var _R = _G.raids[_r];
        _h = rng_hash(_h, _R.id * 16 + _R.phase, _R.eta + _R.n * 1000);
    }
    _h = rng_hash(_h, round(_G.dir.tension * 10), _G.dir.fired * 100 + array_length(_G.dir.active));
    return string(_h) + ":" + string(_G.next_id) + ":" + string(array_length(_G.raids)) + ":" + string(array_length(_G.hist)) + ":" + string(_G.stats.resolved);
}

// =====================================================================================
// Decision log (dev, ring of raids.log_cap)
// =====================================================================================

function raid__log(_text) {
    var _G = global.__threats;
    array_push(_G.log, { at: clock_total(), text: _text });
    while (array_length(_G.log) > _G.log_cap) array_delete(_G.log, 0, 1);
    log_info("raid", _text);
}
