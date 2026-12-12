// scr_town_life (IDE folder Society) — Step 48: vacancies and replacement, morale, immigration surge. Save module
// `town_life` v1 (also holds who mourns and who lies downed). Delays and sources come from hashes, never from a shared
// stream, so a save changes nothing. Docs: docs/systems/npc_lifecycle.md.

#macro TOWNLIFE_SALT 4821
#macro TOWNLIFE_QUEUE_MAX 200

/// @function town_life_init()
/// @description After npc_init, sim_init and chron_init.
function town_life_init() {
    global.__townlife = {
        t0: 0, queue: [], towns: {}, mourn: {}, down: {}, start_total: 0, replaced: 0, settlers: 0, surged: 0, waits: [],
        generic: data_bal("respawn.delay_days.generic", [1, 3]), notable: data_bal("respawn.delay_days.notable", [5, 10]),
        factor: data_bal("respawn.tier_factor", [1.5, 1.25, 1.0, 0.8, 0.6]), per_week: data_bal("respawn.settlers_per_week", 3),
        floor_frac: data_bal("respawn.surge.floor", 0.5), surge_days: data_bal("respawn.surge.days", 10),
        surge_n: data_bal("respawn.surge.per_day", 2), target: data_bal("respawn.surge.target", 0.75),
        collapse: data_bal("respawn.surge.collapse", 0.25), total_floor: data_bal("respawn.surge.world_floor", 0.7),
        start_morale: data_bal("morale.start", 70), morale_day: data_bal("morale.per_day", 1),
        hit: data_bal("morale.death", 2), hit_notable: data_bal("morale.death_notable", 5),
        pros: data_bal("morale.prosperity", 3), pros_notable: data_bal("morale.prosperity_notable", 8),
        pros_days: max(1, data_bal("morale.prosperity_days", 14)),
        spread_days: data_bal("respawn.pace.spread_days", 12), spread_per: data_bal("respawn.pace.spread_per_open", 0.8),
        pace_morale: data_bal("respawn.pace.morale_weight", 0.75), pace_pros: data_bal("respawn.pace.prosperity_weight", 0.75),
        max_generic: data_bal("respawn.pace.max_days", 16), max_notable: data_bal("respawn.pace.max_days_notable", 24),
        imm_tiles: data_bal("respawn.immigrant.max_tiles", 700), imm_keep: data_bal("respawn.immigrant.donor_keep", 0.9), moved: 0
    };
    save_register("town_life", 1, town_life__save, town_life__load, undefined, 129, ["npcs"]);
    sim_hook_register("town_life_day", "day", 105, town_life__day);
    sim_metric_register("npc deaths (total)", function() { return global.__npcdeath.deaths; });
    sim_metric_register("adventurer deaths (total)", function() { return global.__npcdeath.adv_deaths; });
    sim_metric_register("population % of target", town_life__metric_pop);
    sim_metric_register("open vacancies", function() { return array_length(global.__townlife.queue); });
    sim_metric_register("median replacement days", town_life_median_wait);
    sim_metric_register("hunting trips (total)", function() { return global.__aitrip.trips; });
    sim_metric_register("autonomous adventurers", town_life_metric_hunters);
    sim_metric_register("adventurer deaths per 1000 person-days", town_life_metric_death_rate);
    sim_metric_register("npc levels gained", function() { return global.__npcprog.levels; });
}

/// @function town_life_reset()
/// @description New game or load.
function town_life_reset() {
    if (!variable_global_exists("__townlife")) return;
    var _L = global.__townlife;
    _L.queue = []; _L.towns = {}; _L.mourn = {}; _L.down = {}; _L.start_total = 0; _L.replaced = 0; _L.settlers = 0;
    _L.surged = 0; _L.waits = [];
}

/// @function town_life_state(town_id)
/// @returns {Struct} {morale, mods [[points, minute]], low_since, collapsing, deaths_day, deaths_n, settled [day]}
function town_life_state(_town) {
    var _S = global.__townlife.towns[$ _town];
    if (_S == undefined) {
        _S = { morale: global.__townlife.start_morale, mods: [], low_since: -1, collapsing: false, surging: false,
            deaths_day: -1, deaths_n: 0, settled: [] };
        global.__townlife.towns[$ _town] = _S;
    }
    return _S;
}

/// @function town_morale(town_id)
/// @returns {Real} 0 .. 100
function town_morale(_town) {
    var _S = global.__townlife.towns[$ _town];
    return (_S == undefined) ? global.__townlife.start_morale : _S.morale;
}

/// @function town_prosperity_penalty(town_id, [minute])
/// @description Prosperity points lost to recent deaths, fading to nothing (Step 51 subtracts deaths_weight x this each day).
/// @returns {Real}
function town_prosperity_penalty(_town, _now = undefined) {
    var _S = global.__townlife.towns[$ _town];
    if (_S == undefined) return 0;
    _now ??= clock_total();
    var _span = global.__townlife.pros_days * 1440;
    var _sum = 0;
    for (var _i = 0; _i < array_length(_S.mods); _i++) _sum += _S.mods[_i][0] * clamp(1 - (_now - _S.mods[_i][1]) / _span, 0, 1);
    return _sum;
}

/// @function town_life_delay(tier_of_npc, town_tier, roll)
/// @returns {Real} Game minutes until a replacement is due. Pure.
function town_life_delay(_npc_tier, _town_tier, _roll) {
    var _L = global.__townlife;
    if (_npc_tier == NpcTier.NOTABLE) return floor(lerp(_L.notable[0], _L.notable[1], _roll) * 1440);
    var _f = _L.factor[clamp(_town_tier - 1, 0, array_length(_L.factor) - 1)];
    return floor(lerp(_L.generic[0], _L.generic[1], _roll) * _f * 1440);
}

/// @function town_vacancy_open(record, cause)
/// @description A bed and a work place fall empty (death, or arrest / missing / abducted / emigrated). Essential people
///              are replaced only by the story.
/// @returns {Struct|Undefined} The queue entry
function town_vacancy_open(_n, _cause) {
    var _L = global.__townlife;
    var _T = town_get(_n.town);
    if (_T == undefined || _n.tier == NpcTier.ESSENTIAL || array_length(_L.queue) >= TOWNLIFE_QUEUE_MAX) return undefined;
    var _now = clock_total();
    var _roll = rng_hash01(rng_hash(rng_hash(sim_seed(), rng_string_hash(_n.town), _n.serial), _now, TOWNLIFE_SALT), 0, SIM_SALT);
    var _succ = "";
    if (_n.def_id != "") _succ = string(data_get(global.__npc.named_by[$ _n.def_id], "successor", ""));
    // many open places at once: the later ones wait longer, so a town refills over days, not in one night
    var _open = 0;
    for (var _q = 0; _q < array_length(_L.queue); _q++) if (_L.queue[_q].town == _n.town) _open += 1;
    var _more = min(_L.spread_days, _open * _L.spread_per) * rng_hash01(rng_hash(sim_seed(), _n.npc_id, TOWNLIFE_SALT), _now, SIM_SALT);
    var _v = { town: _n.town, dead: _n.npc_id, job: _n.job, cls: _n.cls, work: _n.work, tier: _n.tier, successor: _succ,
        opened: _now, due: _now + town_life_delay(_n.tier, _T.tier, _roll) + floor(_more * 1440), source: "", cause: _cause };
    if (_cause != "emigrated" && npc_fallout_is_shop_job(_n.job)) {                                   // Step 55
        var _heir = npc_fallout_heir(_n);
        if (_heir != undefined) _v.heir = _heir.npc_id;
    }
    array_push(_L.queue, _v);
    var _p = evt_scratch();
    _p.town_id = _n.town; _p.slot_id = _n.work; _p.due_min = _v.due; _p.cause = _cause;
    evt_emit("town_vacancy_opened", _p);
    return _v;
}

/// @function town_life_pace(town_id, [minute])
/// @description How much slower than normal people come to this town: 1 in a normal town, about 2.5 at worst. Morale below
///              its start value, a poor town and recent deaths slow it. Recomputed daily, so a recovering town speeds up.
/// @returns {Real}
function town_life_pace(_town, _now = undefined) {
    var _L = global.__townlife;
    var _T = town_get(_town);
    if (_T == undefined) return 1;
    _now ??= clock_total();
    var _r = town_tier_row(_T.tier);
    var _p = (_r == undefined) ? 1 : clamp((_T.points - _r.points) / max(1, _r.band_max - _r.points), 0, 1);
    // only trouble slows people: morale under its starting value, a town in the lower half of its band, recent deaths
    var _glum = clamp(1 - town_morale(_town) / max(1, _L.start_morale), 0, 1);
    var _poor = clamp((0.5 - _p) * 2 + town_prosperity_penalty(_town, _now) / 30, 0, 1);
    return 1 + _L.pace_morale * _glum + _L.pace_pros * _poor;
}

/// @function town_life_due(vacancy, [minute])
/// @returns {Real} The minute the place may fill: the drawn delay stretched by the town's pace, never later than
///          respawn.pace.max_days (generic) or max_days_notable after it opened
function town_life_due(_v, _now = undefined) {
    var _cap = ((_v.tier == NpcTier.NOTABLE) ? global.__townlife.max_notable : global.__townlife.max_generic) * 1440;
    return _v.opened + min((_v.due - _v.opened) * town_life_pace(_v.town, _now), _cap);
}

/// @function town_life_on_death(record, cause)
function town_life_on_death(_n, _cause) {
    var _L = global.__townlife;
    if (town_get(_n.town) == undefined) return;
    var _S = town_life_state(_n.town);
    var _notable = _n.tier != NpcTier.GENERIC;
    _S.morale = clamp(_S.morale - (_notable ? _L.hit_notable : _L.hit), 0, 100);
    array_push(_S.mods, [_notable ? _L.pros_notable : _L.pros, clock_total()]);
    var _day = clock_total() div 1440;
    if (_S.deaths_day != _day) { _S.deaths_day = _day; _S.deaths_n = 0; }
    _S.deaths_n += 1;
    if (_S.deaths_n == 3) npc_death_chron(_n.town, "deaths", "chron.town.deaths", [T(town_get(_n.town).name_key)], 3);
    town_vacancy_open(_n, _cause);
}

// =====================================================================================
// Filling a vacancy
// =====================================================================================

/// The builder npc__make needs, counted from the people who are there.
function town_life__builder(_T) {
    var _B = {
        tw: _T, slots: town_slots(_T.id), seed: save_session().world_seed, out: [], live: 0, serial: 1, names: {}, beds: {},
        works: {}, have_job: {}, cls_n: {}, guards: 0, notables: 0, target: global.__npc.max_town, bed_i: 0, short_beds: 0
    };
    var _L = npc_town_list(_T.id);
    for (var _i = 0; _i < array_length(_L); _i++) npc__count(_B, _L[_i]);
    _B.notables = 999;                  // a successor's tier is set here, never by quota
    return _B;
}

/// Settlers still allowed this week.
function town_life__settlers_left(_S, _day) {
    for (var _i = array_length(_S.settled) - 1; _i >= 0; _i--) if (_day - _S.settled[_i] >= 7) array_delete(_S.settled, _i, 1);
    return global.__townlife.per_week - array_length(_S.settled);
}

/// A new person arrives at the gate. job "" = a resident of any trade.
function town_life__settler(_T, _job, _cls, _work, _now) {
    var _B = town_life__builder(_T);
    var _key = (_work >= 0 && _B.works[$ string(_work)] != true) ? _work : -1;
    npc__make(_B, _job, (_job == "") ? "" : _cls, _key);
    if (array_length(_B.out) == 0) return undefined;
    npc__adopt(_T.id, _B.out);
    var _n = _B.out[0];
    var _gate = npc_life__gather(_T, _n.serial);
    var _a = _T.plan.anchors;
    for (var _i = 0; _i < array_length(_a); _i++) if (_a[_i].kind == "gate_post" && _a[_i].min_tier <= _T.tier) { _gate = _a[_i].pos; break; }
    sim_agent_place(_n.npc_id, (_gate[0] + 0.5) * TILE, (_gate[1] + 0.5) * TILE);
    global.__townlife.settlers += 1;
    return _n;
}

/// @function town_life_donor(town_id)
/// @description The nearest town (within respawn.immigrant.max_tiles) that holds more than donor_keep of its target and has
///              somebody to spare: a resident without a work place. Pure reads.
/// @returns {Struct|Undefined} {town, person}
function town_life_donor(_town) {
    var _L = global.__townlife;
    var _T = town_get(_town);
    var _ids = town_ids();
    var _best = undefined, _bd = infinity;
    for (var _i = 0; _i < array_length(_ids); _i++) {
        if (_ids[_i] == _town) continue;
        var _D = town_get(_ids[_i]);
        var _d = point_distance(_T.plan.centre[0], _T.plan.centre[1], _D.plan.centre[0], _D.plan.centre[1]);
        if (_d > _L.imm_tiles || _d >= _bd) continue;
        if (npc_population(_ids[_i]) <= floor(npc_pop_target(_D) * _L.imm_keep)) continue;
        var _list = npc_town_list(_ids[_i]);
        var _who = undefined;
        for (var _k = 0; _k < array_length(_list); _k++) {
            var _n = _list[_k];
            if (_n.dead || _n.tier != NpcTier.GENERIC || _n.def_id != "" || _n.work >= 0 || global.__npc.job_by[$ _n.job].guard) continue;
            if (_who == undefined || _n.npc_id < _who.npc_id) _who = _n;
        }
        if (_who != undefined) { _best = { town: _ids[_i], person: _who }; _bd = _d; }
    }
    return _best;
}

/// A resident of a town with people to spare moves in and takes the place. Their old town opens a vacancy of its own
/// (cause "emigrated"), which only a settler can fill.
function town_life__immigrant(_T, _v, _now) {
    var _L = global.__townlife;
    var _dn = town_life_donor(_T.id);
    if (_dn == undefined) return undefined;
    var _n = _dn.person;
    var _old = _dn.town;
    var _row = town_vacancy_open(_n, "emigrated");
    if (_row != undefined) _row.source = "settler";
    var _G = global.__npc;
    var _src = npc_town_list(_old);
    array_delete(_src, array_get_index(_src, _n), 1);
    if (_G.towns[$ npc__key(_T.id)] == undefined) _G.towns[$ npc__key(_T.id)] = [];
    array_push(_G.towns[$ npc__key(_T.id)], _n);
    npc_goal_forget(_n);
    _n.goal = undefined;
    _n.town = _T.id;
    _n.job = _v.job;
    _n.work = _v.work;
    _n.bed = -1; _n.home = -1; _n.hh = -1; _n.poi = -1;
    var _B = town_life__builder(_T);
    npc__bed(_B, _n);
    var _p = evt_scratch();
    _p.npc_id = _n.npc_id; _p.reason = "moved";
    actor_destroy(_n.npc_id);
    evt_emit("npc_removed", _p);
    var _q = evt_scratch();
    _q.npc_id = _n.npc_id; _q.town_id = _T.id; _q.tier = _n.tier;
    evt_emit("npc_created", _q);
    var _gate = npc_life__gather(_T, _n.serial);
    var _a = _T.plan.anchors;
    for (var _i = 0; _i < array_length(_a); _i++) if (_a[_i].kind == "gate_post" && _a[_i].min_tier <= _T.tier) { _gate = _a[_i].pos; break; }
    sim_agent_place(_n.npc_id, (_gate[0] + 0.5) * TILE, (_gate[1] + 0.5) * TILE);
    _L.moved += 1;
    return _n;
}

/// @function town_life_apprentice(town_id, job)
/// @description A young resident without a work place whose class wants the job: lowest level, then lowest id.
/// @returns {Struct|Undefined}
function town_life_apprentice(_town, _job) {
    var _L = npc_town_list(_town);
    var _best = undefined;
    for (var _i = 0; _i < array_length(_L); _i++) {
        var _n = _L[_i];
        if (_n.dead || _n.tier != NpcTier.GENERIC || _n.def_id != "" || _n.level > 5 || _n.work >= 0 || _n.job == _job) continue;
        var _c = global.__npc.class_by[$ _n.cls];
        if (_c == undefined || !array_contains(_c.preferred_jobs, _job)) continue;
        if (_best == undefined || _n.level < _best.level || (_n.level == _best.level && _n.npc_id < _best.npc_id)) _best = _n;
    }
    return _best;
}

/// Fills one due vacancy. False = it has to wait.
function town_life__fill(_v, _now) {
    var _L = global.__townlife;
    var _T = town_get(_v.town);
    if (_T == undefined) return true;
    var _S = town_life_state(_v.town);
    var _who = undefined;
    var _source = "";
    // Step 55: a family heir without work of their own takes over the dead keeper's place
    var _heir = (_v[$ "heir"] == undefined) ? undefined : npc_get(_v.heir);
    if (_heir != undefined && !_heir.dead && _heir.work < 0 && _heir.town == _v.town) {
        _heir.job = _v.job;
        _heir.work = _v.work;
        return true;
    }
    if (_v.tier == NpcTier.NOTABLE) {
        // a named successor, else a new person for the role
        if (_v.successor != "" && variable_struct_exists(global.__npc.named_by, _v.successor) && npc_by_def(_v.successor) == undefined) {
            var _rec = npc__named_record(global.__npc.named_by[$ _v.successor]);
            _rec.town = _v.town;
            _rec.work = _v.work;
            npc__adopt(_v.town, [_rec]);
            _who = _rec;
        } else {
            var _job = (_v.successor != "" && variable_struct_exists(global.__npc.job_by, _v.successor)) ? _v.successor : _v.job;
            _who = town_life__settler(_T, _job, _v.cls, _v.work, _now);
            if (_who != undefined) {
                _who.tier = NpcTier.NOTABLE;
                _who.level = min(npc_prog_cap(_who), _who.level + 3);
            }
        }
        _source = "successor";
    } else {
        var _app = (_v.source == "settler") ? undefined : town_life_apprentice(_v.town, _v.job);
        if (_app != undefined) {
            var _old_job = _app.job;
            _app.job = _v.job;
            _app.work = _v.work;
            npc_goal_forget(_app);
            _who = _app;
            _source = "apprentice";
            // the chain ends in a newcomer: the apprentice's old trade falls empty
            array_push(_L.queue, { town: _v.town, dead: 0, job: _old_job, cls: _app.cls, work: -1, tier: NpcTier.GENERIC,
                successor: "", opened: _now, due: _now + 1440, source: "settler", cause: "apprentice" });
        } else {
            if (raid_under(_v.town)) return false;                    // Step 53: no immigrants or settlers into a town under raid
            var _imm = town_life__immigrant(_T, _v, _now);
            if (_imm != undefined) {
                _who = _imm;
                _source = "immigrant";
            }
        }
        if (_who == undefined) {
            if (town_life__settlers_left(_S, _now div 1440) <= 0) return false;
            _who = town_life__settler(_T, _v.job, _v.cls, _v.work, _now);
            if (_who != undefined) array_push(_S.settled, _now div 1440);
            _source = "settler";
        }
    }
    if (_who == undefined) return false;
    _L.replaced += 1;
    if (_v.dead > 0 && _v.tier == NpcTier.GENERIC) {
        array_push(_L.waits, _now - _v.opened);
        if (array_length(_L.waits) > 200) array_delete(_L.waits, 0, 1);
    }
    var _p = evt_scratch();
    _p.town_id = _v.town; _p.slot_id = _v.work; _p.npc_id = _who.npc_id; _p.source = _source;
    evt_emit("npc_replaced", _p);
    if (_v.tier == NpcTier.NOTABLE) npc_death_chron(_v.town, "replaced", "chron.npc.replaced", [_who.name], 2);
    return true;
}

// =====================================================================================
// Daily
// =====================================================================================

/// Morale, due vacancies, then the anti-extinction net.
function town_life__day(_now, _state) {
    var _L = global.__townlife;
    if (!global.__npc.generated) return true;
    var _ids = town_ids();
    var _live = array_create(array_length(_ids), 0);
    var _total = 0;
    for (var _i = 0; _i < array_length(_ids); _i++) {
        _live[_i] = npc_population(_ids[_i]);
        _total += _live[_i];
        var _S = town_life_state(_ids[_i]);
        _S.morale = min(100, _S.morale + _L.morale_day);
        for (var _m = array_length(_S.mods) - 1; _m >= 0; _m--) if (_now - _S.mods[_m][1] >= _L.pros_days * 1440) array_delete(_S.mods, _m, 1);
    }
    if (_L.start_total <= 0) _L.start_total = _total;
    if (_L.t0 <= 0) _L.t0 = _now;
    var _keys = variable_struct_get_names(_L.mourn);
    for (var _k = 0; _k < array_length(_keys); _k++) if (_L.mourn[$ _keys[_k]] <= _now) variable_struct_remove(_L.mourn, _keys[_k]);
    // due vacancies, in the order they opened (backwards removal, new entries wait for tomorrow)
    var _count = array_length(_L.queue);
    for (var _q = 0; _q < _count; _q++) {
        var _v = _L.queue[_q];
        if (_v.due < 0 || town_life_due(_v, _now) > _now) continue;
        if (town_life__fill(_v, _now)) _v.due = -1;
    }
    for (var _r = array_length(_L.queue) - 1; _r >= 0; _r--) if (_L.queue[_r].due < 0) array_delete(_L.queue, _r, 1);
    var _world_low = _total < _L.start_total * _L.total_floor;
    for (var _t = 0; _t < array_length(_ids); _t++) town_life__surge(_ids[_t], npc_population(_ids[_t]), _world_low, _now);
    return true;
}

/// A town far below its tier's minimum gets settlers on top of the normal replacements.
function town_life__surge(_town, _pop, _world_low, _now) {
    var _L = global.__townlife;
    var _T = town_get(_town);
    var _row = town_tier_row(_T.tier);
    if (_row == undefined) return;
    var _min = _row.population[0];
    var _S = town_life_state(_town);
    var _day = _now div 1440;
    if (_pop < _min * _L.collapse && !_S.collapsing) {
        _S.collapsing = true;
        var _c = evt_scratch();
        _c.town_id = _town;
        evt_emit("town_collapsing", _c);
    }
    if (_pop >= _min * _L.floor_frac) _S.collapsing = false;
    if (_pop >= _min * _L.floor_frac) _S.low_since = -1;
    else if (_S.low_since < 0) _S.low_since = _day;
    if (!_S.surging) {
        var _long = _S.low_since >= 0 && _day - _S.low_since > _L.surge_days;
        if (_long || (_world_low && _pop < _min * _L.target)) {
            _S.surging = true;
            var _p = evt_scratch();
            _p.town_id = _town;
            evt_emit("npc_immigration_surge", _p);
        }
    }
    if (!_S.surging) return;
    if (raid_under(_town)) return;                                    // Step 53: no settlers into a town under raid
    if (_T.flags[$ "fire_active"] ?? false) return;                   // Step 54: nor into a burning one
    if (_pop >= _min * _L.target) { _S.surging = false; return; }
    for (var _i = 0; _i < _L.surge_n; _i++) {
        var _v = undefined;
        for (var _q = 0; _q < array_length(_L.queue); _q++) if (_L.queue[_q].town == _town && _L.queue[_q].tier == NpcTier.GENERIC) { _v = _q; break; }
        if (_v == undefined) {
            if (town_life__settler(_T, "", "", -1, _now) != undefined) _L.surged += 1;
            continue;
        }
        var _e = _L.queue[_v];
        if (town_life__settler(_T, _e.job, _e.cls, _e.work, _now) != undefined) { _L.surged += 1; array_delete(_L.queue, _v, 1); }
    }
}

// =====================================================================================
// Reports
// =====================================================================================

/// Living adventurer-class people whose goals can send them hunting (no station).
function town_life_metric_hunters() {
    var _ids = town_ids();
    var _n = 0;
    for (var _t = 0; _t < array_length(_ids); _t++) {
        var _list = npc_town_list(_ids[_t]);
        for (var _i = 0; _i < array_length(_list); _i++) {
            var _p = _list[_i];
            if (_p.dead || !npc_goal_plannable(_p) || !npc_goal_owns(_p, "work")) continue;
            var _c = global.__npc.class_by[$ _p.cls];
            if (_c != undefined && _c.mode == "adventurer") _n += 1;
        }
    }
    return _n;
}

/// Deaths of adventurers since the first day of this session, per 1000 hunting people-days (target 2-4).
function town_life_metric_death_rate() {
    var _L = global.__townlife;
    var _days = max(1, (clock_total() - _L.t0) / 1440);
    return round(10000 * global.__npcdeath.adv_deaths / max(1, town_life_metric_hunters() * _days)) / 10;
}

function town_life__metric_pop() {
    var _ids = town_ids();
    var _live = 0, _want = 0;
    for (var _i = 0; _i < array_length(_ids); _i++) {
        _live += npc_population(_ids[_i]);
        _want += npc_pop_target(town_get(_ids[_i]));
    }
    return round(1000 * _live / max(1, _want)) / 10;
}

/// @function town_life_median_wait()
/// @returns {Real} Median days from death to replacement of generic people (last 200)
function town_life_median_wait() {
    var _w = global.__townlife.waits;
    var _n = array_length(_w);
    if (_n == 0) return 0;
    var _c = array_create(_n, 0);
    array_copy(_c, 0, _w, 0, _n);
    array_sort(_c, true);
    return round(_c[_n div 2] / 144) / 10;
}

// =====================================================================================
// Save module `town_life`
// =====================================================================================

/// @function town_life_export()
/// @returns {Struct} A copy of the saved state
function town_life_export() {
    var _L = global.__townlife;
    return util_deep_copy({ format: 1, queue: _L.queue, towns: _L.towns, mourn: _L.mourn, down: _L.down,
        start_total: _L.start_total, replaced: _L.replaced, settlers: _L.settlers, surged: _L.surged, waits: _L.waits });
}

function town_life__save() { return town_life_export(); }

function town_life__load(_d, _bufs) {
    town_life_reset();
    if (!is_struct(_d)) return;
    var _L = global.__townlife;
    _L.queue = util_deep_copy(data_get(_d, "queue", []));
    _L.towns = util_deep_copy(data_get(_d, "towns", {}));
    _L.mourn = util_deep_copy(data_get(_d, "mourn", {}));
    _L.down = util_deep_copy(data_get(_d, "down", {}));
    _L.start_total = data_get(_d, "start_total", 0);
    _L.replaced = data_get(_d, "replaced", 0);
    _L.settlers = data_get(_d, "settlers", 0);
    _L.surged = data_get(_d, "surged", 0);
    _L.waits = util_deep_copy(data_get(_d, "waits", []));
}
