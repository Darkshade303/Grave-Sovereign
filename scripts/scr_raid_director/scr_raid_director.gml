// scr_raid_director (IDE folder Society) — Step 53 part B: the event director. A weighted scheduler over `events.json` with cooldowns, eligibility
// (season, weather, tier), a target selector per event, a tension cost and an `effect` id resolved through a handler registry (later steps add rows
// and `raid_director_register` calls without editing this file; Step 58 registers `safehouse_raid`). Tension rises 6 a day and is spent by events;
// the director fires at 60 or more, at most one event a day, with pacing rules (>= 2 days between major events world-wide, >= 6 per region).
// Also here: the marker provider (raids and events on the minimap and the world map), HUD toasts and the active-event list.
// No random draws: every choice is a hash of (day, index). Docs: docs/systems/threats.md.

#macro DIR_SALT 5399

/// @function raid_director_init()
/// @description Called by raid_init: events.json, the handler registry (raid, bandit_ambush, plague, blood_moon, migration, festival, market_fair,
///              caravan_arrival) and the hooks (daily and hourly, Sim order 600).
function raid_director_init() {
    var _G = global.__threats;
    var _ev = data_load_json("data/events.json");
    var _D = {
        on: data_bal("director.enabled", true), rise: data_bal("director.tension_rise", 6), thr: data_bal("director.threshold", 60), cap: data_bal("director.tension_cap", 100),
        gap: data_bal("director.major_gap_days", 2), reg_gap: data_bal("director.region_gap_days", 6),
        rows: [], by: {}, handlers: {}, h_ids: [],
        // saved
        tension: 30, cd: {}, last_major: -999, region_major: {}, active: [], uid: 1, dlog: [], fired: 0, skipped: 0, by_event: {},
        markers_on: false, icons: undefined
    };
    _G.dir = _D;
    var _rows = is_struct(_ev) ? data_get(_ev, "rows", []) : [];
    if (array_length(_rows) == 0) log_error("director", "data/events.json is missing or empty");
    for (var _i = 0; _i < array_length(_rows); _i++) { array_push(_D.rows, _rows[_i]); _D.by[$ _rows[_i].id] = _rows[_i]; }
    raid_director_register("raid", raid_dir__pick_raid, raid_dir__apply_raid);
    raid_director_register("ambush", raid_dir__pick_ambush, raid_dir__apply_ambush);
    raid_director_register("plague", raid_dir__pick_plague, raid_dir__apply_plague);
    raid_director_register("blood_moon", raid_dir__pick_world, raid_dir__apply_blood_moon);
    raid_director_register("migration", raid_dir__pick_region, raid_dir__apply_migration);
    raid_director_register("festival", raid_dir__pick_town, raid_dir__apply_festival);
    raid_director_register("market_fair", raid_dir__pick_town, raid_dir__apply_market);
    raid_director_register("caravan", raid_dir__pick_caravan, raid_dir__apply_caravan);
    sim_hook_register("director_day", "day", 610, raid_dir__day_hook);
    sim_hook_register("director_hour", "hour", 610, raid_dir__hour_hook);
    sim_metric_register("director events", function() { return global.__threats.dir.fired; });
    sim_metric_register("director raids", function() { return global.__threats.dir.by_event[$ "raid"] ?? 0; });
    if (_D.on) _G.bal.auto = false;                    // the director launches raids now (raid_start); the Part A daily roll is off
}

/// @function raid_director_register(effect, pick_fn, apply_fn)
/// @description Handler of an `effect` id of events.json. pick(row, day) -> a target (any value, undefined = not possible now; must not change the world);
///              apply(row, target, day) -> {ok, text, x, y, days, flag, town} or undefined (failed: nothing is spent). x, y are tiles (a pin), days the
///              length of the event, flag "festival" / "market_day" (Step 46 schedule variants), town the town it concerns. Later steps call this.
function raid_director_register(_effect, _pick, _apply) {
    var _D = global.__threats.dir;
    if (!variable_struct_exists(_D.handlers, _effect)) array_push(_D.h_ids, _effect);
    _D.handlers[$ _effect] = { pick: _pick, apply: _apply };
}

/// @function raid_director_event(id)
/// @returns {Struct|Undefined} A row of events.json
function raid_director_event(_id) { return global.__threats.dir.by[$ _id]; }

/// @function raid_director_events()
/// @returns {Array} The rows of events.json (shared: read only)
function raid_director_events() { return global.__threats.dir.rows; }

/// @function raid_director_active()
/// @returns {Array} Events running now {uid, ev, target, t0, until, x, y, text, marker, flag, town} (shared: read only)
function raid_director_active() { return global.__threats.dir.active; }

/// @function raid_director_flag(town_id, kind)
/// @description Step 46 asks while choosing a schedule block: is there a festival / market fair in this town now?
/// @returns {Bool}
function raid_director_flag(_town, _kind) {
    if (_town == "" || !variable_global_exists("__threats") || global.__threats == undefined || !variable_struct_exists(global.__threats, "dir")) return false;
    var _L = global.__threats.dir.active;
    var _now = clock_total();
    for (var _i = 0; _i < array_length(_L); _i++) if (_L[_i].flag == _kind && _L[_i].town == _town && _now < _L[_i].ends) return true;
    return false;
}

/// @function raid_bloodmoon()
/// @returns {Bool} A blood moon is up (later steps read it for monster behaviour)
function raid_bloodmoon() {
    var _L = global.__threats.dir.active;
    for (var _i = 0; _i < array_length(_L); _i++) if (_L[_i].ev == "blood_moon" && clock_total() < _L[_i].ends) return true;
    return false;
}

// =====================================================================================
// Rules
// =====================================================================================

/// @function raid_director_tension()
/// @returns {Real} 0..100
function raid_director_tension() { return global.__threats.dir.tension; }

/// @function raid_dir_key(row, target)
/// @returns {String} Cooldown key: events with a town / road / region target cool down per target, the others as a whole
function raid_dir_key(_row, _target) {
    return (_row.scope == "target" && is_string(_target)) ? _row.id + "|" + raid_dir__town_of(_target) : _row.id;
}

/// A raid's target string is "town<source": the town part (cooldowns, pacing and eligibility are per town).
function raid_dir__town_of(_target) {
    var _cut = string_pos("<", _target);
    return (_cut > 1) ? string_copy(_target, 1, _cut - 1) : _target;
}

/// @function raid_dir_cool_ok(row, target, day)
/// @returns {Bool}
function raid_dir_cool_ok(_row, _target, _day) {
    var _c = global.__threats.dir.cd[$ raid_dir_key(_row, _target)];
    return _c == undefined || _day - _c >= _row.cooldown_days;
}

/// @function raid_dir_gap_ok(row, region, day)
/// @description Pure over the director state: major events keep 2 days apart world-wide and 6 days apart in a region.
/// @returns {Bool}
function raid_dir_gap_ok(_row, _region, _day) {
    var _D = global.__threats.dir;
    if (!_row.major) return true;
    if (_day - _D.last_major < _D.gap) return false;
    var _r = _D.region_major[$ _region];
    return _region == "" || _r == undefined || _day - _r >= _D.reg_gap;
}

/// Season, weather and tier rules of a row (`elig`). `target` is a town id where the event has one.
/// @function raid_dir_elig_ok(row, target)
/// @returns {Bool} Season, weather and tier rules of a row hold for the target
function raid_dir_elig_ok(_row, _target) {
    var _e = _row.elig;
    if (array_length(_e.seasons) > 0 && !array_contains(_e.seasons, clock_season_name())) return false;
    var _T = (is_string(_target) && _row.target == "town") ? town_get(raid_dir__town_of(_target)) : undefined;
    if (_T != undefined) {
        if (_T.tier < _e.min_tier || _T.tier > _e.max_tier) return false;
        if (array_length(_e.no_weather) > 0) {
            var _reg = world_region(world_region_at(_T.plan.centre[0], _T.plan.centre[1])).id;
            if (array_contains(_e.no_weather, weather_state_name(weather_state_id(_reg)))) return false;
        }
        if (raid_under(_T.id)) return false;
    }
    return true;
}

/// Region of a target (for the 6-day gap).
function raid_dir__region_of(_row, _target) {
    if (_row.target == "town" && is_string(_target)) { var _T = town_get(raid_dir__town_of(_target)); return (_T == undefined) ? "" : chron_region_of(_T); }
    if (_row.target == "region") return string(_target);
    if (_row.target == "road" && is_string(_target)) { var _E = econ_route_by_key(_target); var _T2 = (_E == undefined) ? undefined : town_get(_E.a); return (_T2 == undefined) ? "" : chron_region_of(_T2); }
    return "";
}

// =====================================================================================
// Daily and hourly hooks
// =====================================================================================

function raid_dir__day_hook(_now, _state) {
    var _t0 = get_timer();
    raid_director_day(_now);
    var _ms = (get_timer() - _t0) / 1000;
    if (_ms > global.__threats.stats.ms_max) global.__threats.stats.ms_max = _ms;
    return true;
}

function raid_dir__hour_hook(_now, _state) {
    raid_director_hour(_now);
    return true;
}

/// @function raid_director_day(now_minute)
/// @description Tension +6; at 60 or more, one event may fire: the candidates are the rows off cooldown whose handler finds a target and whose rules
///              hold, drawn by weight (hash of the day). The decision, with its reasons, goes to the log.
function raid_director_day(_now) {
    var _G = global.__threats;
    var _D = _G.dir;
    var _day = _now div RAID_DAY;
    if (!_D.on || _G.epoch < 0) return;
    _D.tension = min(_D.cap, _D.tension + _D.rise);
    if (_D.tension < _D.thr) return;
    if (data_rules_aggression_mult() <= 0) { raid_dir__log(_day, "Peaceful world: nothing fires"); return; }
    var _cand = [], _wsum = 0, _why = [];
    for (var _i = 0; _i < array_length(_D.rows); _i++) {
        var _row = _D.rows[_i];
        if (_row.cost > _D.tension) { array_push(_why, _row.id + ": costs " + string(_row.cost)); continue; }
        var _h = _D.handlers[$ _row.effect];
        if (_h == undefined) continue;
        if (_row.id == "raid" && (_day - _G.epoch + 1 < _G.c_first)) { array_push(_why, "raid: before day " + string(_G.c_first)); continue; }
        var _tg = _h.pick(_row, _day);
        if (_tg == undefined) { array_push(_why, _row.id + ": no target"); continue; }
        if (!raid_dir_cool_ok(_row, _tg, _day)) { array_push(_why, _row.id + ": cooling down"); continue; }
        if (!raid_dir_elig_ok(_row, _tg)) { array_push(_why, _row.id + ": not eligible (season / weather / tier)"); continue; }
        if (!raid_dir_gap_ok(_row, raid_dir__region_of(_row, _tg), _day)) { array_push(_why, _row.id + ": too soon after another major event"); continue; }
        var _w = _row.weight * ((_row.effect == "raid") ? data_rules_aggression_mult() : 1);          // Hostile x1.5 raids
        array_push(_cand, { row: _row, target: _tg, w: _w });
        _wsum += _w;
    }
    if (array_length(_cand) == 0) { _D.skipped += 1; raid_dir__log(_day, "tension " + string(round(_D.tension)) + ", nothing possible (" + raid_dir__join(_why) + ")"); return; }
    var _pick = rng_hash01(rng_hash(_day, 17, DIR_SALT), 1, DIR_SALT) * _wsum;
    var _c = _cand[array_length(_cand) - 1];
    for (var _k = 0; _k < array_length(_cand); _k++) { _pick -= _cand[_k].w; if (_pick < 0) { _c = _cand[_k]; break; } }
    raid_dir__fire(_c.row, _c.target, _day, true);
}

/// Joins reasons for the log (a short list).
function raid_dir__join(_a) {
    var _s = "";
    for (var _i = 0; _i < min(6, array_length(_a)); _i++) _s += ((_i > 0) ? "; " : "") + _a[_i];
    return _s;
}

/// Applies an event: on success the cost is spent, cooldowns and the pacing clock start, the event is listed and announced.
function raid_dir__fire(_row, _target, _day, _spend) {
    var _D = global.__threats.dir;
    var _h = _D.handlers[$ _row.effect];
    if (_h == undefined) return false;
    var _r = _h.apply(_row, _target, _day);
    if (_r == undefined || !_r.ok) {
        _D.cd[$ raid_dir_key(_row, _target)] = _day - _row.cooldown_days + 1;            // try something else tomorrow
        raid_dir__log(_day, _row.id + " could not start (" + string(is_struct(_r) ? _r.text : "no result") + ")");
        return false;
    }
    if (_spend) _D.tension = max(0, _D.tension - _row.cost);
    _D.cd[$ raid_dir_key(_row, _target)] = _day;
    if (_row.major) {
        _D.last_major = _day;
        var _reg = raid_dir__region_of(_row, _target);
        if (_reg != "") _D.region_major[$ _reg] = _day;
    }
    _D.fired += 1;
    _D.by_event[$ _row.id] = (_D.by_event[$ _row.id] ?? 0) + 1;
    global.__threats.stats.events += 1;
    var _now = clock_total();
    var _days = data_get(_r, "days", _row.days);
    if (_days > 0) {
        array_push(_D.active, { uid: _D.uid, ev: _row.id, target: is_string(_target) ? _target : "", t0: _now, ends: (_now div RAID_DAY) * RAID_DAY + max(1, _days) * RAID_DAY + data_get(_r, "until_hour", 0) * 60,
            x: data_get(_r, "x", -1), y: data_get(_r, "y", -1), text: data_get(_r, "text", ""), marker: _row.marker, flag: data_get(_r, "flag", ""), town: data_get(_r, "town", "") });
        _D.uid += 1;
    }
    evt_emit("director_event_started", { event_id: _row.id, type: _row.effect });
    var _txt = data_get(_r, "text", "");
    if (_txt != "" && _row.alert) raid_toast(_txt, (_row.id == "festival" || _row.id == "market_fair" || _row.id == "caravan_arrival") ? "good" : "warn");
    raid_dir__log(_day, "fired " + _row.id + " -> " + string(_target) + " (cost " + string(_row.cost) + ", tension now " + string(round(_D.tension)) + "): " + _txt);
    return true;
}

/// @function raid_director_fire(event_id, [target])
/// @description Console `director fire`: starts an event now (ignores tension, cooldowns and pacing; the handler still needs a possible target).
/// @returns {String} "" or why not
function raid_director_fire(_id, _target = undefined) {
    var _D = global.__threats.dir;
    var _row = _D.by[$ _id];
    if (_row == undefined) return "no event '" + string(_id) + "'";
    var _h = _D.handlers[$ _row.effect];
    if (_h == undefined) return "no handler for effect '" + _row.effect + "'";
    var _day = clock_day_index();
    var _tg = (_target != undefined && _target != "") ? _target : _h.pick(_row, _day);
    if (_tg == undefined) return "no possible target right now";
    return raid_dir__fire(_row, _tg, _day, false) ? "" : "the event could not start (see `director log`)";
}

/// @function raid_director_hour(now)
/// @description Hourly: events whose time is up end (`director_event_ended`).
function raid_director_hour(_now) {
    var _D = global.__threats.dir;
    for (var _i = array_length(_D.active) - 1; _i >= 0; _i--) {
        var _e = _D.active[_i];
        if (_now < _e.ends) continue;
        array_delete(_D.active, _i, 1);
        evt_emit("director_event_ended", { event_id: _e.ev, type: _D.by[$ _e.ev].effect });
    }
}

function raid_dir__log(_day, _text) {
    var _D = global.__threats.dir;
    array_push(_D.dlog, { at: clock_total(), day: _day, text: _text });
    while (array_length(_D.dlog) > 50) array_delete(_D.dlog, 0, 1);
}

// =====================================================================================
// Handlers
// =====================================================================================

function raid_dir__town_name(_id) { var _T = town_get(_id); return (_T == undefined) ? string(_id) : T(_T.name_key); }

/// raid: a ready source (drawn by aggression, hash order) with a target town the pacing rules allow.
function raid_dir__pick_raid(_row, _day) {
    var _G = global.__threats;
    var _order = [];
    for (var _i = 0; _i < array_length(_G.src_ids); _i++) {
        var _S = _G.src[$ _G.src_ids[_i]];
        if (raid_source_ready(_S, _day) != "") continue;
        array_push(_order, { s: _S, k: rng_hash01(rng_hash(rng_string_hash(_S.id), _day, DIR_SALT + 2), 0, DIR_SALT) / max(0.05, _S.row.aggression) });
    }
    array_sort(_order, function(_a, _b) { return sign(_a.k - _b.k); });
    for (var _k = 0; _k < array_length(_order); _k++) {
        var _t = raid_pick_target(_order[_k].s, _day);
        if (_t == undefined || _order[_k].s.power < _G.s_min_def * _t.defence) continue;
        if (raid_caps_check(_t.town, _day) != "") continue;
        return _t.town + "<" + _order[_k].s.id;            // "town<source": the target string doubles as the cooldown key (per town)
    }
    return undefined;
}

function raid_dir__apply_raid(_row, _target, _day) {
    var _cut = string_pos("<", _target);
    var _town = string_copy(_target, 1, _cut - 1), _src = string_delete(_target, 1, _cut);
    var _r = raid_start(_src, _town, { reason: "director" });
    if (!_r.ok) return { ok: false, text: _r.why };
    return { ok: true, text: "", days: 0 };
}

/// bandit_ambush: a road with an outlaw camp near it (else any road), by hash.
function raid_dir__pick_ambush(_row, _day) {
    var _keys = econ_route_keys();
    if (array_length(_keys) == 0) return undefined;
    var _best = undefined, _bk = -1;
    for (var _i = 0; _i < array_length(_keys); _i++) {
        var _E = econ_route_by_key(_keys[_i]);
        if (_E == undefined) continue;
        var _k = rng_hash01(rng_hash(_i, _day, DIR_SALT + 3), 1, DIR_SALT) * (1 + 2 * ((_E.camps > 0) ? 1 : 0));
        if (_k > _bk) { _bk = _k; _best = _keys[_i]; }
    }
    return _best;
}

function raid_dir__apply_ambush(_row, _target, _day) {
    var _E = econ_route_by_key(_target);
    if (_E == undefined || !econ_route_danger_mod(_target, 3, _row.days)) return { ok: false, text: "no such road" };
    var _mid = [0, 0];
    sim_path_point(_E.pts, _E.len * 0.5, _E.len, _mid);
    return { ok: true, days: _row.days, x: floor(_mid[0] / TILE), y: floor(_mid[1] / TILE),
             text: T("raid.event.ambush", [raid_dir__town_name(_E.a), raid_dir__town_name(_E.b)]) };
}

/// plague: a town of tier 2 or more with people, by hash.
function raid_dir__pick_town(_row, _day) {
    var _ids = town_ids();
    var _best = undefined, _bk = -1;
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _T = town_get(_ids[_i]);
        if (_T == undefined || npc_population(_ids[_i]) < 20 || raid_under(_ids[_i])) continue;
        var _k = rng_hash01(rng_hash(_i, _day, DIR_SALT + 4 + string_length(_row.id)), 2, DIR_SALT);
        if (_k > _bk) { _bk = _k; _best = _ids[_i]; }
    }
    return _best;
}

function raid_dir__pick_plague(_row, _day) { return raid_dir__pick_town(_row, _day); }

function raid_dir__apply_plague(_row, _town, _day) {
    var _T = town_get(_town);
    if (_T == undefined) return { ok: false, text: "no town" };
    var _civ = raid__civilians(_T, 500 + _day);
    var _n = max(1, round(raid_dir__civ_share(_row, _day) * array_length(_civ)));
    var _dead = 0;
    for (var _i = 0; _i < min(_n, array_length(_civ)); _i++) {
        var _at = raid__spot(_T, 500 + _day, _i);
        if (npc_apply_casualty(_civ[_i].npc_id, "plague", -1, { abstract: true, px: _at[0], py: _at[1], map_id: WMAPS_OVERWORLD })) _dead += 1;
    }
    town_mod_add(_town, "plague", -(6 + 2 * _dead), 14, 1);
    var _name = raid_dir__town_name(_town);
    chron_add("plague", chron_region_of(_T), _town, "chron.raid.plague", [_name, _dead], 0.6, []);
    return { ok: true, days: _row.days, town: _town, x: _T.plan.centre[0], y: _T.plan.centre[1], text: T("raid.event.plague", [_name]) };
}

/// Plague kills 2-4 % of the residents (hash of the day).
function raid_dir__civ_share(_row, _day) { return 0.02 + 0.02 * rng_hash01(rng_hash(_day, 5, DIR_SALT), 3, DIR_SALT); }

function raid_dir__pick_world(_row, _day) { return "world"; }

function raid_dir__apply_blood_moon(_row, _t, _day) {
    var _G = global.__threats;
    for (var _i = 0; _i < array_length(_G.src_ids); _i++) {
        var _S = _G.src[$ _G.src_ids[_i]];
        if (_S.type == "monster_pressure") { _S.pressure = min(100, _S.pressure + 15); _S.power = _S.power0 * _S.pressure / 100; }
    }
    chron_add("blood_moon", "", "", "chron.raid.blood_moon", [], 0.5, []);
    return { ok: true, days: 1, until_hour: 6, text: T("raid.event.blood_moon") };
}

/// migration: a region that has monster-pressure sources, by hash.
function raid_dir__pick_region(_row, _day) {
    var _G = global.__threats;
    var _regs = [];
    for (var _i = 0; _i < array_length(_G.src_ids); _i++) {
        var _S = _G.src[$ _G.src_ids[_i]];
        if (_S.type == "monster_pressure" && !array_contains(_regs, _S.row.region)) array_push(_regs, _S.row.region);
    }
    if (array_length(_regs) == 0) return undefined;
    array_sort(_regs, true);
    return _regs[floor(rng_hash01(rng_hash(_day, 9, DIR_SALT), 4, DIR_SALT) * array_length(_regs)) mod array_length(_regs)];
}

function raid_dir__apply_migration(_row, _region, _day) {
    var _G = global.__threats;
    var _sx = 0, _sy = 0, _n = 0;
    for (var _i = 0; _i < array_length(_G.src_ids); _i++) {
        var _S = _G.src[$ _G.src_ids[_i]];
        if (_S.type != "monster_pressure" || _S.row.region != _region) continue;
        _S.pressure = min(100, _S.pressure + 15);
        _S.power = _S.power0 * _S.pressure / 100;
        _sx += _S.x; _sy += _S.y; _n += 1;
    }
    if (_n == 0) return { ok: false, text: "no sources in that region" };
    var _name = _region;
    var _ri = world_region_by_id(_region);
    if (_ri != undefined) _name = data_get(_ri, "name", _region);
    chron_add("migration", _region, "", "chron.raid.migration", [_name], 0.35, []);
    return { ok: true, days: _row.days, x: floor(_sx / _n), y: floor(_sy / _n), text: T("raid.event.migration", [_name]) };
}

function raid_dir__apply_festival(_row, _town, _day) {
    var _T = town_get(_town);
    if (_T == undefined) return { ok: false, text: "no town" };
    econ_event_start("festival_demand", _town, "food");
    econ_event_start("festival_demand", _town, "luxuries");
    var _name = raid_dir__town_name(_town);
    chron_add("festival", chron_region_of(_T), _town, "chron.raid.festival", [_name], 0.3, []);
    return { ok: true, days: _row.days, flag: "festival", town: _town, x: _T.plan.centre[0], y: _T.plan.centre[1], text: T("raid.event.festival", [_name]) };
}

function raid_dir__apply_market(_row, _town, _day) {
    var _T = town_get(_town);
    if (_T == undefined) return { ok: false, text: "no town" };
    econ_event_start("festival_demand", _town, "potions");
    var _name = raid_dir__town_name(_town);
    chron_add("market_fair", chron_region_of(_T), _town, "chron.raid.market_fair", [_name], 0.25, []);
    return { ok: true, days: _row.days, flag: "market_day", town: _town, x: _T.plan.centre[0], y: _T.plan.centre[1], text: T("raid.event.market_fair", [_name]) };
}

/// caravan_arrival: a road whose destination town is the target; the caravan leaves from the other end.
function raid_dir__pick_caravan(_row, _day) {
    var _keys = econ_route_keys();
    if (array_length(_keys) == 0) return undefined;
    var _best = undefined, _bk = -1;
    for (var _i = 0; _i < array_length(_keys); _i++) {
        var _E = econ_route_by_key(_keys[_i]);
        if (_E == undefined || raid_under(_E.b)) continue;
        var _k = rng_hash01(rng_hash(_i, _day, DIR_SALT + 6), 5, DIR_SALT);
        if (_k > _bk) { _bk = _k; _best = _keys[_i]; }
    }
    return _best;
}

function raid_dir__apply_caravan(_row, _key, _day) {
    var _E = econ_route_by_key(_key);
    if (_E == undefined) return { ok: false, text: "no such road" };
    var _why = econ_trade_spawn(_E.a, _E.b);
    if (_why != "") return { ok: false, text: _why };
    var _T = town_get(_E.b);
    return { ok: true, days: _row.days, town: _E.b, x: (_T == undefined) ? -1 : _T.plan.centre[0], y: (_T == undefined) ? -1 : _T.plan.centre[1],
             text: T("raid.event.caravan", [raid_dir__town_name(_E.a), raid_dir__town_name(_E.b)]) };
}

// =====================================================================================
// Save (part of module `threats`), toasts, markers
// =====================================================================================

/// @function raid_director_export()
/// @returns {Struct} The director's saved state
function raid_director_export() {
    var _D = global.__threats.dir;
    return { tension: _D.tension, cd: util_deep_copy(_D.cd), last_major: _D.last_major, region_major: util_deep_copy(_D.region_major),
             active: util_deep_copy(_D.active), uid: _D.uid, dlog: util_deep_copy(_D.dlog), fired: _D.fired, skipped: _D.skipped, by_event: util_deep_copy(_D.by_event) };
}

/// @function raid_director_reset()
/// @description New game: tension 30, no cooldowns, no events.
function raid_director_reset() {
    var _D = global.__threats.dir;
    _D.tension = 30; _D.cd = {}; _D.last_major = -999; _D.region_major = {}; _D.active = []; _D.uid = 1; _D.dlog = []; _D.fired = 0; _D.skipped = 0; _D.by_event = {};
}

/// @function raid_director_import(data)
/// @description Restores the saved state (undefined = new game); unknown events are dropped.
function raid_director_import(_d) {
    raid_director_reset();
    if (!is_struct(_d)) return;
    var _D = global.__threats.dir;
    _D.tension = clamp(data_get(_d, "tension", 30), 0, _D.cap);
    _D.cd = util_deep_copy(data_get(_d, "cd", {}));
    _D.last_major = data_get(_d, "last_major", -999);
    _D.region_major = util_deep_copy(data_get(_d, "region_major", {}));
    var _a = data_get(_d, "active", []);
    for (var _i = 0; _i < array_length(_a); _i++) if (_D.by[$ _a[_i].ev] != undefined) array_push(_D.active, util_deep_copy(_a[_i]));
    _D.uid = max(1, data_get(_d, "uid", 1));
    _D.dlog = util_deep_copy(data_get(_d, "dlog", []));
    _D.fired = data_get(_d, "fired", 0);
    _D.skipped = data_get(_d, "skipped", 0);
    _D.by_event = util_deep_copy(data_get(_d, "by_event", {}));
}

/// After a load: nothing to rebuild (flags are read from the active list).
/// @function raid_director_fixup()
function raid_director_fixup() { }

/// @function raid_eta_text(minutes)
/// @returns {String} "6 h", "45 min"
function raid_eta_text(_min) {
    return (_min >= 90) ? string(round(_min / 60)) + " h" : string(max(1, round(_min))) + " min";
}

/// @function raid_toast(text, kind)
/// @description A HUD toast (kind warn red, good green, bad red). Silent before the UI exists. The alarm sound is `TODO(step-78)`.
function raid_toast(_text, _kind) {
    if (!variable_global_exists("__ui") || global.__ui == undefined || !variable_global_exists("__save") || !save_game_active()) return;
    ui_toast(_text, _kind, 6);
}

/// Registers the marker provider once the minimap exists (called from raid_update).
/// @function raid_markers_register()
function raid_markers_register() {
    var _D = global.__threats.dir;
    if (_D.markers_on || !variable_global_exists("__minimap") || global.__minimap == undefined) return;
    _D.markers_on = true;
    hud_marker_register("threats", raid_markers);
}

/// @function raid_markers(map_id)
/// @description Step 36 marker provider: raids (where the raiders are now, red), director events with their pins (plague green, festival gold,
///              caravan blue, ambush red) until they expire.
/// @returns {Array<Struct>} {x, y (tiles), kind "event", icon, tint, label}
function raid_markers(_map) {
    var _out = [];
    if (_map != WMAPS_OVERWORLD) return _out;
    var _G = global.__threats;
    var _D = _G.dir;
    if (_D.icons == undefined) {
        _D.icons = { raid: ui_icon("map_raid"), plague: ui_icon("map_plague"), festival: ui_icon("map_festival"), caravan: ui_icon("map_caravan"),
                     bloodmoon: ui_icon("map_bloodmoon"), alarm: ui_icon("map_alarm") };
    }
    var _now = clock_total();
    for (var _i = 0; _i < array_length(_G.raids); _i++) {
        var _R = _G.raids[_i];
        if (!_R.warned) continue;
        var _g = sim_agent(_R.banner);
        var _px = _R.gate[0], _py = _R.gate[1];
        if (_R.phase == RaidPhase.APPROACH && _g != undefined) { sim_agent_sync_pos(_g, _now); _px = _g.px; _py = _g.py; }
        array_push(_out, { x: floor(_px / TILE), y: floor(_py / TILE), kind: "event", icon: _R.alarmed ? _D.icons.alarm : _D.icons.raid, tint: c_white,
                           label: T("raid.marker.raid", [raid_dir__town_name(_R.town), raid_eta_text(max(0, _R.eta - _now))]) });
    }
    for (var _e = 0; _e < array_length(_D.active); _e++) {
        var _A = _D.active[_e];
        if (_A.x < 0 || _now >= _A.ends) continue;
        array_push(_out, { x: _A.x, y: _A.y, kind: "event", icon: _D.icons[$ _A.marker] ?? _D.icons.raid, tint: c_white, label: _A.text });
    }
    return _out;
}
