// scr_quest_signals (IDE folder Quests) — Step 57 part A: the signal adapters (one read-only adapter per world source) and
// the target resolvers that turn a signal into posting candidates for one hall. An adapter whose source is missing or
// broken gives "no signal" (an empty list, logged once), never an error. Docs: docs/systems/dynamic_quests.md.
//
// Snapshot (rebuilt once a game day, or when an event marks it dirty): {day, pressure, elite, caravan, request, missing,
// raid, captive, criminal, calendar, ok {signal: bool}}. Candidate (one per possible posting of a hall):
// {key, town, zone, dest, x, y, lv, group, value, why, why_args, prm, night, boss, eta_min, reward}.

/// @function quest_sig_snapshot()
/// @returns {Struct} Today's signals (shared: read only)
function quest_sig_snapshot() {
    var _Q = global.__qgen;
    var _day = guild_today();
    if (_Q.snap != undefined && _Q.snap_day == _day && !_Q.snap_dirty) return _Q.snap;
    var _s = { day: _day, pressure: [], elite: [], caravan: [], request: [], missing: [], raid: [], captive: [], criminal: [], calendar: [], ok: {} };
    _s.ok.pressure = quest_sig__try("pressure", quest_sig_pressure, _s.pressure);
    _s.ok.elite = quest_sig__try("elite", quest_sig_elite, _s.elite);
    _s.ok.caravan = quest_sig__try("caravan", quest_sig_caravan, _s.caravan);
    _s.ok.request = quest_sig__try("request", quest_sig_request, _s.request);
    _s.ok.missing = quest_sig__try("missing", quest_sig_missing, _s.missing);
    _s.ok.raid_warning = quest_sig__try("raid_warning", quest_sig_raid, _s.raid);
    _s.ok.captive = quest_sig__try("captive", quest_sig_captive, _s.captive);
    _s.ok.criminal = quest_sig__try("criminal", quest_sig_criminal, _s.criminal);
    _s.ok.calendar = quest_sig__try("calendar", quest_sig_calendar, _s.calendar);
    _Q.snap = _s;
    _Q.snap_day = _day;
    _Q.snap_dirty = false;
    return _s;
}

/// @function quest_sig_dirty()
/// @description An event changed the world: the next generation rebuilds the snapshot.
function quest_sig_dirty() { if (quest_gen_ready()) global.__qgen.snap_dirty = true; }

function quest_sig__try(_name, _fn, _out) {
    try { _fn(_out); return true; }
    catch (_e) {
        array_resize(_out, 0);
        log_once("questgen_sig_" + _name, LogLevel.WARN, "questgen", "signal " + _name + " unavailable (no signal): " + string(_e[$ "message"] ?? _e));
        return false;
    }
}

// =====================================================================================
// Adapters (read only)
// =====================================================================================

/// @function quest_sig_pressure(out)
/// @description Step 53's monster-pressure stub of each `monster_pressure` threat source (never a second formula).
///              TODO(step-59): Step 59's real monster pressure replaces this adapter.
function quest_sig_pressure(_out) {
    if (!variable_global_exists("__threats") || global.__threats == undefined) return;
    var _ids = raid_source_ids();
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _S = raid_source(_ids[_i]);
        if (_S == undefined || _S.type != "monster_pressure") continue;
        array_push(_out, { id: _S.id, x: _S.x, y: _S.y, value: _S.pressure, lv: _S.level });
    }
}

/// @function quest_sig_elite(out)
/// @description Living elite zone monsters (Step 21 elites, Sim source "spawn").
function quest_sig_elite(_out) {
    var _L = spawn_elite_list();
    for (var _i = 0; _i < array_length(_L); _i++) array_push(_out, _L[_i]);
}

/// @function quest_sig_caravan(out)
/// @description Travelling caravans (outbound legs) and the chance of an ambush on the rest of the leg (Step 50 formula).
function quest_sig_caravan(_out) {
    if (!variable_global_exists("__ectr") || global.__ectr == undefined) return;
    var _L = econ_caravans();
    for (var _i = 0; _i < array_length(_L); _i++) {
        var _cv = _L[_i];
        if (_cv.st != CaravanState.TRAVELLING) continue;
        var _E = econ_route(_cv.from, _cv.dst);
        if (_E == undefined) continue;
        array_push(_out, { id: _cv.id, from: _cv.from, to: _cv.dst, value: econ_caravan_ambush_chance(_cv.id), lv: max(1, _E.level), eta: _cv.eta });
    }
}

/// @function quest_sig_request(out)
/// @description Open Step 50 requests of every town (<= 3 each) with the good, units and reward.
function quest_sig_request(_out) {
    if (!variable_global_exists("__ectr") || global.__ectr == undefined) return;
    var _ids = town_ids();
    for (var _t = 0; _t < array_length(_ids); _t++) {
        var _R = econ_requests(_ids[_t]);
        for (var _k = 0; _k < array_length(_R); _k++)
            array_push(_out, { town: _ids[_t], good: econ_good(_R[_k].g).id, qty: _R[_k].qty, reward: round(_R[_k].unit * _R[_k].qty), dl: _R[_k].dl });
    }
}

/// @function quest_sig_missing(out)
/// @description People absent from their routine (Step 46 absences) for more than the threshold (days in `value`).
function quest_sig_missing(_out) {
    var _A = npc_life_absences([]);
    var _now = clock_total();
    for (var _i = 0; _i < array_length(_A); _i++) {
        var _n = npc_get(_A[_i].npc_id);
        if (_n == undefined || _n.dead || _n.town == "") continue;
        array_push(_out, { npc: _n.npc_id, town: _n.town, name: _n.name, value: (_now - _A[_i].since) / CLOCK_DAY });
    }
}

/// @function quest_sig_raid(out)
/// @description Raids the scouts have sighted (Step 53) that have not reached the gate: ETA in hours, attack / defence ratio.
function quest_sig_raid(_out) {
    if (!variable_global_exists("__threats") || global.__threats == undefined) return;
    var _L = raid_list();
    var _now = clock_total();
    for (var _i = 0; _i < array_length(_L); _i++) {
        var _R = _L[_i];
        if (_R.phase != RaidPhase.APPROACH || !_R.warned || _R.turned) continue;
        var _S = raid_source(_R.src);
        array_push(_out, { id: _R.id, town: _R.town, eta_min: max(0, _R.eta - _now), value: max(0, _R.eta - _now) / 60, ratio: _R.r,
                           lv: (_S == undefined) ? 1 : _S.level, n: _R.n, dev: _R.manual, at: _R.eta });
    }
}

/// @function quest_sig_captive(out)
/// @description Captives. No system makes captives yet: the list is fed by `quest post rescue_npc <town>` (Debt).
function quest_sig_captive(_out) {
    var _L = quest_gen_state().captives;
    for (var _i = 0; _i < array_length(_L); _i++) {
        var _n = npc_get(_L[_i].npc);
        if (_n == undefined || _n.dead) continue;
        array_push(_out, { npc: _n.npc_id, town: _L[_i].town, zone: _L[_i].zone, name: _n.name, value: 1 });
    }
}

/// @function quest_sig_criminal(out)
/// @description Criminals with a bounty. Step 52's bounties are on the hero only; NPC outlaws are fed by `quest post bounty
///              <town>` until a later step gives NPCs bounties (Debt).
function quest_sig_criminal(_out) {
    var _L = quest_gen_state().criminals;
    for (var _i = 0; _i < array_length(_L); _i++) array_push(_out, util_struct_copy(_L[_i]));
}

/// @function quest_sig_calendar(out)
/// @description Seasonal rows (settings.seasonal) that are on today: season and day of the season, or a Blood Moon (Step 53).
function quest_sig_calendar(_out) {
    var _rows = data_get(quest_gen_settings(), "seasonal", []);
    var _day = guild_today();
    var _season = (_day div CLOCK_SEASON_DAYS) mod CLOCK_SEASONS;
    var _dos = (_day mod CLOCK_SEASON_DAYS) + 1;
    var _bm = variable_global_exists("__threats") && global.__threats != undefined && raid_bloodmoon();
    for (var _i = 0; _i < array_length(_rows); _i++) {
        var _r = _rows[_i];
        var _on = false;
        if (data_get(_r, "blood_moon", false)) _on = _bm;
        else {
            var _dd = data_get(_r, "days", [1, CLOCK_SEASON_DAYS]);
            _on = (data_get(_r, "season", -1) == _season) && _dos >= _dd[0] && _dos <= _dd[1];
        }
        if (_on) array_push(_out, { id: _r.id, count: data_get(_r, "count", 8), level_add: data_get(_r, "level_add", 0), night: data_get(_r, "blood_moon", false),
                                    key: _r.id + "#" + string(_day div CLOCK_SEASON_DAYS) + (data_get(_r, "blood_moon", false) ? ("." + string(_day)) : "") });
    }
}

/// @function quest_sig_treasury(town_id)
/// @description Step 51's treasury and tier of the paying town (funding reads it; `questgen` prints it).
/// @returns {Struct} {treasury, tier}
function quest_sig_treasury(_town) {
    var _T = town_get(_town);
    return (_T == undefined) ? { treasury: 0, tier: 0 } : { treasury: _T.treasury, tier: _T.tier };
}

// =====================================================================================
// Places
// =====================================================================================

/// @function quest_sig_hall_for_town(town_id)
/// @description The hall that posts a town's needs: its own built hall, else the nearest built hall within reach.
/// @returns {Struct|Undefined}
function quest_sig_hall_for_town(_town) {
    var _H = guild_hall(_town);
    if (_H != undefined && _H.built) return _H;
    var _T = town_get(_town);
    if (_T == undefined) return undefined;
    var _N = guild_hall_nearest(_T.plan.centre[0], _T.plan.centre[1], true);
    if (_N == undefined || point_distance(_N.tx, _N.ty, _T.plan.centre[0], _T.plan.centre[1]) > data_get(quest_gen_settings(), "reach_tiles", 400)) return undefined;
    return _N;
}

/// @function quest_sig_zone_near(tx, ty, max_tiles)
/// @returns {Struct|Undefined} {id, lv (band midpoint), x, y (tiles)} of the nearest spawn zone
function quest_sig_zone_near(_tx, _ty, _max) {
    var _Z = spawn_zones();
    if (_Z == undefined) return undefined;
    var _best = -1, _bd = infinity;
    for (var _i = 0; _i < array_length(_Z); _i++) {
        var _d = point_distance(_tx, _ty, _Z[_i].x / TILE, _Z[_i].y / TILE);
        if (_d < _bd) { _bd = _d; _best = _i; }
    }
    if (_best < 0 || (_max > 0 && _bd > _max)) return undefined;
    var _z = _Z[_best];
    return { id: _z.id, lv: (_z.lo + _z.hi) / 2, x: floor(_z.x / TILE), y: floor(_z.y / TILE) };
}

function quest_sig__cand(_key, _town, _zone, _x, _y, _lv, _value, _why, _args, _prm) {
    return { key: _key, town: _town, zone: _zone, dest: "", x: _x, y: _y, lv: max(1, round(_lv)), group: 1, value: _value, why: _why,
             why_args: _args, prm: _prm, night: false, boss: false, eta_min: 0, reward: 0 };
}

function quest_sig__good_name(_g) { return T("questgen.good." + _g); }

function quest_sig__town_name(_id) { var _T = town_get(_id); return (_T == undefined) ? string(_id) : T(_T.name_key); }

// =====================================================================================
// Target resolvers: candidates of one template for one hall, strongest first
// =====================================================================================

/// @function quest_sig_candidates(template, hall, snapshot)
/// @returns {Array<Struct>} Candidates at or above the trigger threshold (new array)
function quest_sig_candidates(_t, _H, _s) {
    var _out = [];
    var _S = quest_gen_settings();
    var _th = _t.trigger.threshold;
    var _reach = data_get(_S, "reach_tiles", 400);
    var _cnt = data_get(_t, "count", {});
    switch (_t.target) {
        case "nest":
            for (var _i = 0; _i < array_length(_s.pressure); _i++) {
                var _p = _s.pressure[_i];
                if (_p.value < _th || point_distance(_H.tx, _H.ty, _p.x, _p.y) > _reach) continue;
                var _z = quest_sig_zone_near(_p.x, _p.y, 60);
                if (_z == undefined) continue;
                var _n = clamp(round(_p.value * data_get(_cnt, "per_value", 0.1)), data_get(_cnt, "min", 4), data_get(_cnt, "max", 12));
                var _c = quest_sig__cand("src:" + _p.id, _H.town, _z.id, _p.x, _p.y, _p.lv, _p.value, "pressure", { v: round(_p.value), t: _th }, { count: _n, source: _p.id });
                _c.group = _n;
                array_push(_out, _c);
            }
            break;
        case "elite":
            for (var _i = 0; _i < array_length(_s.elite); _i++) {
                var _e = _s.elite[_i];
                if (point_distance(_H.tx, _H.ty, _e.tx, _e.ty) > _reach || _e.zone == "") continue;
                var _D = actor_def(_e.def);
                var _nm = (_D == undefined) ? _e.def : T(_D.name_key);
                var _c = quest_sig__cand("elite:" + string(_e.aid), _H.town, _e.zone, _e.tx, _e.ty, _e.lv, 1, "elite", { place: _nm }, { def: _e.def, target_name: _nm });
                _c.why_args.place = _nm;
                array_push(_out, _c);
            }
            break;
        case "caravan":
            for (var _i = 0; _i < array_length(_s.caravan); _i++) {
                var _v = _s.caravan[_i];
                if (_v.value < _th) continue;
                var _hf = quest_sig_hall_for_town(_v.from);
                if (_hf == undefined || _hf.id != _H.id) continue;
                var _Tf = town_get(_v.from);
                if (_Tf == undefined) continue;
                var _c = quest_sig__cand("cv:" + string(_v.id), _v.from, "", _Tf.plan.centre[0], _Tf.plan.centre[1], _v.lv, _v.value, "caravan",
                    { v: round(_v.value * 100), t: round(_th * 100) }, { caravan: _v.id, dest_name: quest_sig__town_name(_v.to), from: _v.from, to: _v.to });
                var _hd = guild_hall(_v.to);
                if (_hd != undefined) _c.dest = _hd.id;
                _c.group = 2;
                array_push(_out, _c);
            }
            break;
        case "request_surplus": case "request_raw":
            var _raw = (_t.target == "request_raw");
            var _rg = data_get(_t, "raw_goods", []);
            for (var _i = 0; _i < array_length(_s.request); _i++) {
                var _q = _s.request[_i];
                var _hq = quest_sig_hall_for_town(_q.town);
                if (_hq == undefined || _hq.id != _H.id) continue;
                var _sur = quest_sig_surplus_town(_q.town, _q.good);
                // deliver when a town nearby has plenty; gather for raw materials otherwise (one posting per request)
                if (!_raw && _sur == "") continue;
                if (_raw && (_sur != "" || !array_contains(_rg, _q.good))) continue;
                var _Tq = town_get(_q.town);
                if (_Tq == undefined) continue;
                var _gn = quest_sig__good_name(_q.good);
                var _c = quest_sig__cand("req:" + _q.town + ":" + _q.good, _q.town, "", _Tq.plan.centre[0], _Tq.plan.centre[1], quest_gen_baseline(_H) * 0.5, 1, "request",
                    { town: quest_sig__town_name(_q.town), qty: _q.qty, good: _gn }, { town: _q.town, good: _q.good, good_name: _gn, qty: _q.qty });
                _c.reward = _q.reward;
                if (_sur != "") _c.prm.from_name = quest_sig__town_name(_sur);
                array_push(_out, _c);
            }
            break;
        case "missing_npc":
            for (var _i = 0; _i < array_length(_s.missing); _i++) {
                var _m = _s.missing[_i];
                if (_m.value < _th) continue;
                var _hm = quest_sig_hall_for_town(_m.town);
                var _Tm = town_get(_m.town);
                if (_hm == undefined || _hm.id != _H.id || _Tm == undefined) continue;
                var _z = quest_sig_zone_near(_Tm.plan.centre[0], _Tm.plan.centre[1], 120);
                if (_z == undefined) continue;
                array_push(_out, quest_sig__cand("npc:" + string(_m.npc), _m.town, _z.id, _z.x, _z.y, _z.lv, _m.value, "missing",
                    { name: _m.name, v: floor(_m.value) }, { npc: _m.npc, npc_name: _m.name }));
            }
            break;
        case "raid":
            for (var _i = 0; _i < array_length(_s.raid); _i++) {
                var _r = _s.raid[_i];
                var _hr = quest_sig_hall_for_town(_r.town);
                var _Tr = town_get(_r.town);
                if (_hr == undefined || _hr.id != _H.id || _Tr == undefined) continue;
                if (!_r.dev && (_r.value < _th || _r.ratio < data_get(_t.trigger, "ratio", 0.9))) continue;
                var _c = quest_sig__cand("raid:" + string(_r.id), _r.town, "", _Tr.plan.centre[0], _Tr.plan.centre[1], _r.lv, _r.value, "raid_warning",
                    { town: quest_sig__town_name(_r.town), v: floor(_r.value), r: string_format(_r.ratio, 1, 2) }, { raid: _r.id });
                _c.group = max(1, _r.n);
                _c.eta_min = _r.eta_min;
                var _hh = (_r.at mod CLOCK_DAY) div 60;
                _c.night = (_hh >= 21 || _hh < 5);
                array_push(_out, _c);
            }
            break;
        case "captive":
            for (var _i = 0; _i < array_length(_s.captive); _i++) {
                var _k = _s.captive[_i];
                var _hk = quest_sig_hall_for_town(_k.town);
                if (_hk == undefined || _hk.id != _H.id) continue;
                var _z = undefined;
                var _Z = spawn_zones();
                if (_Z != undefined) for (var _j = 0; _j < array_length(_Z); _j++) if (_Z[_j].id == _k.zone) { _z = { id: _Z[_j].id, lv: (_Z[_j].lo + _Z[_j].hi) / 2, x: floor(_Z[_j].x / TILE), y: floor(_Z[_j].y / TILE) }; break; }
                if (_z == undefined) continue;
                array_push(_out, quest_sig__cand("cap:" + string(_k.npc), _k.town, _z.id, _z.x, _z.y, _z.lv, 1, "captive",
                    { name: _k.name }, { npc: _k.npc, npc_name: _k.name, count: data_get(_cnt, "min", 6) }));
            }
            break;
        case "criminal":
            for (var _i = 0; _i < array_length(_s.criminal); _i++) {
                var _b = _s.criminal[_i];
                if (_b.bounty < _th) continue;
                var _hb = quest_sig_hall_for_town(_b.town);
                if (_hb == undefined || _hb.id != _H.id) continue;
                var _c = quest_sig__cand("crim:" + string(_b.id), _b.town, _b.zone, _b.x, _b.y, _b.lv, _b.bounty, "criminal",
                    { v: _b.bounty }, { family: _b.family, target_name: _b.name, count: 1 });
                array_push(_out, _c);
            }
            break;
        case "seasonal":
            for (var _i = 0; _i < array_length(_s.calendar); _i++) {
                var _e = _s.calendar[_i];
                var _z = quest_sig_zone_near(_H.tx, _H.ty, _reach);
                if (_z == undefined) continue;
                var _en = T("questgen.seasonal." + _e.id);
                var _c = quest_sig__cand(_e.key + "@" + _H.town, _H.town, _z.id, _z.x, _z.y, _z.lv + _e.level_add, 1, "calendar",
                    { event: _en }, { event_name: _en, count: _e.count });
                _c.night = _e.night;
                _c.group = max(1, round(_e.count / 4));
                array_push(_out, _c);
            }
            break;
    }
    array_sort(_out, function(_a, _b) { return (_a.value != _b.value) ? sign(_b.value - _a.value) : ((_a.key < _b.key) ? -1 : 1); });
    return _out;
}

/// @function quest_sig_surplus_town(town_id, good)
/// @description A town within deliver reach (150 tiles) holding more than target x 1.25 of the good, nearest first.
/// @returns {String} Town id or ""
function quest_sig_surplus_town(_town, _good) {
    var _S = quest_gen_settings();
    var _T = town_get(_town);
    if (_T == undefined) return "";
    var _reach = data_get(_S, "deliver_reach_tiles", 150);
    var _fr = data_get(_S, "surplus_frac", 1.25);
    var _ids = town_ids();
    var _best = "", _bd = infinity;
    for (var _i = 0; _i < array_length(_ids); _i++) {
        if (_ids[_i] == _town) continue;
        var _O = town_get(_ids[_i]);
        var _d = point_distance(_T.plan.centre[0], _T.plan.centre[1], _O.plan.centre[0], _O.plan.centre[1]);
        if (_d > _reach || _d >= _bd) continue;
        var _lm = econ_limits(_ids[_i], _good);
        if (_lm == undefined || _lm.stock <= _lm.target * _fr) continue;
        _best = _ids[_i];
        _bd = _d;
    }
    return _best;
}
