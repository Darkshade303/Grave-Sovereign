// scr_npc_life (IDE folder Society) — Step 46 part A: seven needs, daily schedules per job, where each activity is done,
// wages. Replaces the Step 45 dev brain for townspeople. Docs: docs/systems/npc_life.md.
// Needs change only when an action starts, so a watched and an unwatched world compute the same values. No RNG.
// TODO(step-46): points of interest with reservations, doors and beds indoors, shift cover, closed shops, lamps,
// weather and market-day variants, activity animations.

#macro NPCLIFE_OWNER "npc_life"
#macro NPCLIFE_NEEDS 7
#macro NPCLIFE_WALK  "walk"
#macro NPCLIFE_WALK_WORK "walk_work"   // on the way while on duty
#macro NPCLIFE_ROAM_MIN 20      // people on their rounds pick a new spot this often (game minutes)

/// Saved order of the needs. Append only.
enum NpcNeed { HUNGER, ENERGY, SOCIAL, SAFETY, COMFORT, WEALTH, PURPOSE }

/// @function npc_life_init()
/// @description After npc_init and sim_init.
function npc_life_init() {
    global.__npclife = {
        names: ["hunger", "energy", "social", "safety", "comfort", "wealth", "purpose"],
        acts: {}, scheds: {}, job_sched: {}, outdoor: [], absent: {}, cover: {}, poi: {}, roam: {}, locked: [], stuck: 0, lamp_town: "", festival: false,
        market_day: data_bal("schedule.market_day", 2), cover_after: data_bal("schedule.cover_after_min", 60), decay: array_create(NPCLIFE_NEEDS, 0),
        critical: data_bal("needs.critical", 15), gold_days: data_bal("needs.target_gold_days", 10),
        rest_day: data_bal("schedule.rest_day", 6), max_stay: max(1, data_bal("schedule.max_stay_min", 60)),
        tax: data_bal("schedule.stub_tax_per_npc_day", 4)
    };
    var _L = global.__npclife;
    for (var _i = 0; _i < NPCLIFE_NEEDS; _i++) _L.decay[_i] = data_bal("needs.decay." + _L.names[_i], 0);
    var _doc = data_load_json("data/activities.json");
    var _rows = is_struct(_doc) ? data_get(_doc, "rows", []) : [];
    for (var _a = 0; _a < array_length(_rows); _a++) {
        var _fx = array_create(NPCLIFE_NEEDS, 0);
        for (var _n = 0; _n < NPCLIFE_NEEDS; _n++) _fx[_n] = data_get(_rows[_a].effects, _L.names[_n], 0);
        _L.acts[$ _rows[_a].id] = { id: _rows[_a].id, place: _rows[_a].place, fx: _fx };
    }
    _doc = data_load_json("data/schedules.json");
    _rows = is_struct(_doc) ? data_get(_doc, "rows", []) : [];
    for (var _s = 0; _s < array_length(_rows); _s++) {
        var _row = _rows[_s];
        var _keys = variable_struct_get_names(_row);
        var _out = {};
        for (var _k = 0; _k < array_length(_keys); _k++) {
            if (_keys[_k] != "id") _out[$ _keys[_k]] = npc_life__blocks(_row[$ _keys[_k]]);
        }
        _L.scheds[$ _row.id] = _out;
    }
    _L.job_sched = is_struct(_doc) ? data_get(_doc, "jobs", {}) : {};
    _L.outdoor = is_struct(_doc) ? data_get(_doc, "outdoor_jobs", []) : [];
    sim_hook_register("npc_life_cover", "hour", 101, npc_life__cover_hour);
    if (!variable_struct_exists(_L.scheds, "day_worker")) log_error("npc", "data/schedules.json has no 'day_worker'");
    sim_hook_register("npc_life_tax", "day", 100, npc_life__tax);
    sim_metric_register("people with a critical need %", npc_life__metric_critical);
    sim_metric_register("critical hunger %", function() { return npc_life__metric_need(NpcNeed.HUNGER); });
    sim_metric_register("critical energy %", function() { return npc_life__metric_need(NpcNeed.ENERGY); });
    sim_metric_register("critical social %", function() { return npc_life__metric_need(NpcNeed.SOCIAL); });
    sim_metric_register("critical comfort %", function() { return npc_life__metric_need(NpcNeed.COMFORT); });
    sim_metric_register("critical purpose %", function() { return npc_life__metric_need(NpcNeed.PURPOSE); });
    sim_metric_register("crowns per person", npc_life__metric_crowns);
    evt_on("clock_dawn", NPCLIFE_OWNER, npc_life__on_dawn);
}

/// `simrun` report: share of living townspeople with any need below the critical line.
function npc_life__metric_critical() {
    var _ids = town_ids();
    var _all = 0, _bad = 0;
    for (var _t = 0; _t < array_length(_ids); _t++) {
        var _list = npc_town_list(_ids[_t]);
        for (var _i = 0; _i < array_length(_list); _i++) {
            var _n = _list[_i];
            if (_n.dead) continue;
            _all += 1;
            for (var _k = 0; _k < NPCLIFE_NEEDS; _k++) {
                if (_k != NpcNeed.WEALTH && _n.needs[_k] < global.__npclife.critical) { _bad += 1; break; }
            }
        }
    }
    return round(1000 * _bad / max(1, _all)) / 10;
}

/// `simrun` report: share of living townspeople with this need below the critical line.
function npc_life__metric_need(_need) {
    var _ids = town_ids();
    var _all = 0, _bad = 0;
    for (var _t = 0; _t < array_length(_ids); _t++) {
        var _list = npc_town_list(_ids[_t]);
        for (var _i = 0; _i < array_length(_list); _i++) {
            if (_list[_i].dead) continue;
            _all += 1;
            if (_list[_i].needs[_need] < global.__npclife.critical) _bad += 1;
        }
    }
    return round(1000 * _bad / max(1, _all)) / 10;
}

/// `simrun` report: wages in, nothing spent yet (a rising number is expected until Step 50).
function npc_life__metric_crowns() {
    var _ids = town_ids();
    var _all = 0, _sum = 0;
    for (var _t = 0; _t < array_length(_ids); _t++) {
        var _list = npc_town_list(_ids[_t]);
        for (var _i = 0; _i < array_length(_list); _i++) {
            if (_list[_i].dead) continue;
            _all += 1;
            _sum += _list[_i].gold;
        }
    }
    return round(_sum / max(1, _all));
}

/// [{from, to, activity}] as [[from minute, to minute, activity]].
function npc_life__blocks(_src) {
    var _out = [];
    for (var _i = 0; _i < array_length(_src); _i++) {
        array_push(_out, [npc_life__minute(_src[_i].from), npc_life__minute(_src[_i].to), _src[_i].activity]);
    }
    return _out;
}

/// "HH:MM" as minutes ("24:00" allowed).
function npc_life__minute(_s) {
    return real(string_copy(_s, 1, 2)) * 60 + real(string_copy(_s, 4, 2));
}

/// @function npc_life_block(job, serial, minute_of_day, weekday, [town_id])
/// @description The schedule block that applies. Pure apart from the loaded tables. A town id lets Step 53's festivals and market fairs
///              (director events) apply to that town only.
/// @returns {Array} [from, to, activity]
function npc_life_block(_job, _serial, _min, _weekday, _town = "") {
    var _L = global.__npclife;
    var _J = global.__npc.job_by[$ _job];
    var _id = _L.job_sched[$ _job] ?? ((_J == undefined) ? "day_worker" : _J.schedule_template);
    var _S = _L.scheds[$ _id] ?? _L.scheds[$ "day_worker"];
    var _b = _S.blocks;
    if ((_weekday == _L.market_day || raid_director_flag(_town, "market_day")) && _S[$ "market_day"] != undefined) _b = _S.market_day;
    if (_weekday == _L.rest_day && _S[$ "rest_day"] != undefined) _b = _S.rest_day;
    if ((_serial mod 2) == 1 && _S[$ "night_shift"] != undefined) _b = _S.night_shift;
    if ((_L.festival || raid_director_flag(_town, "festival")) && _S[$ "festival"] != undefined) _b = _S.festival;     // Step 53: director festivals
    for (var _i = 0; _i < array_length(_b); _i++) if (_min >= _b[_i][0] && _min < _b[_i][1]) return _b[_i];
    return [0, 1440, "sit_rest"];
}

/// @function npc_life_score(needs, activity_row, critical, scheduled, traits)
/// @description Utility of one activity: how badly it is needed times what it gives, plus 1 for the scheduled one,
///              plus a little for personality. A critical need counts three times. Pure.
/// @returns {Real}
function npc_life_score(_needs, _A, _critical, _sched, _traits) {
    var _s = (_A.id == _sched) ? 1 : 0;
    for (var _i = 0; _i < NPCLIFE_NEEDS; _i++) {
        if (_A.fx[_i] <= 0) continue;
        var _u = (100 - _needs[_i]) / 100 * min(1, _A.fx[_i] / 15);
        _s += (_needs[_i] < _critical) ? _u * 3 : _u;
    }
    static _likes = { lazy: "sit_rest", diligent: "work", pious: "pray", drunkard: "socialise" };
    for (var _t = 0; _t < array_length(_traits); _t++) if (_likes[$ _traits[_t]] == _A.id) _s += 0.2;
    return _s;
}

/// @function npc_life_choose(needs, scheduled_activity, critical, [traits])
/// @description The scheduled activity unless another scores at least 15 % higher (ties: list order). No RNG.
/// @returns {String} Activity id
function npc_life_choose(_needs, _sched, _critical, _traits = []) {
    static _cand = ["eat_home", "sleep", "socialise", "sit_rest", "work", "pray"];
    var _L = global.__npclife;
    var _S = _L.acts[$ _sched];
    if (_S == undefined) return _sched;
    var _best = _sched;
    var _score = npc_life_score(_needs, _S, _critical, _sched, _traits) * 1.15;
    for (var _i = 0; _i < array_length(_cand); _i++) {
        var _A = _L.acts[$ _cand[_i]];
        if (_A == undefined || _cand[_i] == _sched) continue;
        var _v = npc_life_score(_needs, _A, _critical, _sched, _traits);
        if (_v > _score) { _score = _v; _best = _cand[_i]; }
    }
    return _best;
}

/// @function npc_life_settle(needs, effects, decay, minutes)
/// @description Closed form over any length of time, kept to 0.01 so a save changes nothing. Changes `needs`.
function npc_life_settle(_needs, _fx, _decay, _minutes) {
    for (var _i = 0; _i < NPCLIFE_NEEDS; _i++) {
        var _rate = _decay[_i] + ((_fx == undefined) ? 0 : _fx[_i]);
        _needs[@ _i] = round(clamp(_needs[_i] + _rate * _minutes / 60, 0, 100) * 100) / 100;
    }
}

/// Brings one person's needs up to `now` and announces needs that became critical.
function npc_life__catch(_n, _now) {
    var _L = global.__npclife;
    var _before = array_create(NPCLIFE_NEEDS, 0);
    array_copy(_before, 0, _n.needs, 0, NPCLIFE_NEEDS);
    var _A = _L.acts[$ _n.act];
    // Step 48: a glum town wears safety and purpose down up to 10 % faster, a cheerful one slower
    static _decay = array_create(NPCLIFE_NEEDS, 0);
    array_copy(_decay, 0, _L.decay, 0, NPCLIFE_NEEDS);
    var _mood = 1 - clamp((town_morale(_n.town) - 70) / 30, -1, 1) * 0.1;
    _decay[NpcNeed.SAFETY] *= _mood;
    _decay[NpcNeed.PURPOSE] *= _mood;
    if (_n.act_min >= 0 && _now > _n.act_min) npc_life_settle(_n.needs, (_A == undefined) ? undefined : _A.fx, _decay, _now - _n.act_min);
    var _J = global.__npc.job_by[$ _n.job];
    var _want = max(1, ((_J == undefined) ? 3 : _J.wage_per_day) * _L.gold_days);
    _n.needs[NpcNeed.WEALTH] = round(100 * clamp(_n.gold / _want, 0, 1));
    _n.act_min = _now;
    for (var _i = 0; _i < NPCLIFE_NEEDS; _i++) {
        if (_n.needs[_i] >= _L.critical || _before[_i] < _L.critical) continue;
        var _p = evt_scratch();
        _p.npc_id = _n.npc_id; _p.need = _L.names[_i];
        evt_emit("npc_need_critical", _p);
    }
}

/// One day's wage, once a day, from the town's treasury.
function npc_life__pay(_n, _now) {
    var _day = _now div 1440;
    if (_n.wage_day == _day) return;
    var _T = town_get(_n.town);
    var _J = global.__npc.job_by[$ _n.job];
    if (_T == undefined || _J == undefined) return;
    _n.wage_day = _day;
    var _w = min(_J.wage_per_day, max(0, _T.treasury));
    _T.treasury -= _w;
    _n.gold += _w;
    town_pros_note_wage(_n, _w, _J.wage_per_day);                    // Step 51: the tax base and a guard's unpaid days
    npc_prog_workday(_n);
}

/// Daily stub tax (Step 51 sets schedule.stub_tax_per_npc_day to 0: real taxes are a transfer, see scr_town_pros).
function npc_life__tax(_now, _state) {
    var _ids = town_ids();
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _T = town_get(_ids[_i]);
        var _in = global.__npclife.tax * npc_population(_ids[_i]);
        _T.treasury += _in;
        econ_ledger_post("faucet", "stub_tax", _in);                  // Step 50: counted in the money ledger
    }
    return true;
}

/// @function npc_life_has_home(record)
/// @returns {Bool} True when the home still stands
function npc_life_has_home(_n) {
    var _T = town_get(_n.town);
    if (_T == undefined || _n.home < 0 || _n.home >= array_length(_T.plots)) return false;
    var _s = _T.plots[_n.home].state;
    return _s == PlotState.BUILT || _s == PlotState.DAMAGED;
}

/// @function npc_life_entry_tile(record)
/// @returns {Array|Undefined} [tx, ty] the doorstep of the building an indoor activity happens in
function npc_life_entry_tile(_n) {
    var _T = town_get(_n.town);
    if (_T == undefined) return undefined;
    switch (_n.act) {
        case "pray": return npc_life__door_of(_T, ["chapel", "temple", "cathedral"]);
        case "socialise": return npc_life__door_of(_T, ["inn"]);
        case "evacuate":
            var _s = raid_shelter_door(_T, _n.serial);                  // spread around a door: take the spread off again
            return (_s == undefined) ? undefined : [_s[0] + 2 - (_n.serial mod 5), _s[1] - ((_n.serial div 5) mod 3)];
    }
    if (_n.home < 0 || _n.home >= array_length(_T.plots)) return undefined;
    var _door = _T.plots[_n.home].def.door;
    return is_array(_door) ? [_door[0], _door[1] + 1] : undefined;
}

/// @function npc_life_entering(agent, record)
/// @description Nobody vanishes in the street: a body whose person is now indoors stays until it stands at the door
///              (or after 30 real seconds, if it cannot get there).
/// @returns {Bool} True while the body should stay
function npc_life_entering(_g, _n) {
    var _a = actor_get(_g.aid);
    if (_a == undefined) return false;                          // no body to begin with
    var _t = npc_life_entry_tile(_n);
    if (_t == undefined || point_distance(_a.pos_x, _a.pos_y, (_t[0] + 0.5) * TILE, (_t[1] + 0.5) * TILE) <= 12) return false;
    if (_g[$ "enter_t"] == undefined) _g.enter_t = current_time;
    return current_time - _g.enter_t < 30000;
}

/// @function npc_life_walk_in(actor)
/// @description Brain step: walks a body that is going indoors to its door.
/// @returns {Bool} True while doing so
function npc_life_walk_in(_a) {
    var _n = npc_get(_a.aid);
    var _g = sim_agent(_a.aid);
    if (_n == undefined || _g == undefined || !npc_life_indoors(_n)) return false;
    var _t = npc_life_entry_tile(_n);
    if (_t == undefined) return false;
    _a.clip_ovr = -1;
    npc_life_goto(_a, _g, (_t[0] + 0.5) * TILE, (_t[1] + 0.5) * TILE, 10);
    return true;
}

/// @function npc_life_indoors(record)
/// @returns {Bool} Indoors: sheltering, eating or resting in a house that stands, at prayer in a church, at the inn: no body on the street
function npc_life_indoors(_n) {
    var _T = town_get(_n.town);
    if (_T == undefined) return false;
    switch (_n.act) {
        case "pray":                                                 // the rest-day service: inside the church, not on the street
            return npc__life_has_door(_T, ["chapel", "temple", "cathedral"]);
        case "socialise":                                            // an evening at the inn
            return npc__life_has_door(_T, ["inn"]);
        case "evacuate":                                              // Step 53: inside a shelter plot
            return raid_shelter_door(_T, _n.serial) != undefined;
        case "shelter": case "eat_home": case "sit_rest": case "study":
            return npc_life_has_home(_n);                            // a meal or a rest at home: indoors, not on the doorstep
    }
    return false;
}

/// True when the town has a standing plot of one of these types with a door.
function npc__life_has_door(_T, _types) {
    return npc_life__door_of(_T, _types) != undefined;
}

/// The doorstep of the first standing plot of one of these types, as a tile.
function npc_life__door_of(_T, _types) {
    for (var _t = 0; _t < array_length(_types); _t++) {
        for (var _i = 0; _i < array_length(_T.plots); _i++) {
            var _P = _T.plots[_i];
            if (_P.def.type != _types[_t] || !is_array(_P.def.door)) continue;
            if (_P.state != PlotState.BUILT && _P.state != PlotState.DAMAGED) continue;
            return [_P.def.door[0], _P.def.door[1] + 1];
        }
    }
    return undefined;
}

/// People gathering at one door stand around it, not on one tile.
function npc_life__spread(_tile, _serial) {
    if (_tile == undefined) return undefined;
    return [_tile[0] - 2 + (_serial mod 5), _tile[1] + ((_serial div 5) mod 3)];
}

/// Beside the town centre, spread by serial (people with nowhere better to be).
function npc_life__gather(_T, _serial) {
    var _c = _T.plan.centre;
    return [_c[0] - 3 + (_serial mod 7), _c[1] - 2 + ((_serial div 7) mod 5)];
}

/// A doorstep or street spot of the town; another one every NPCLIFE_ROAM_MIN minutes. [tile x, tile y]
function npc_life__roam(_T, _serial, _now) {
    var _C = global.__npclife.roam[$ _T.id];
    var _day = clock_day_index();
    if (_C == undefined || _C.day != _day || _C.tier != _T.tier) {
        _C = { day: _day, tier: _T.tier, spots: npc_life__street_spots(_T) };
        global.__npclife.roam[$ _T.id] = _C;
    }
    var _count = array_length(_C.spots);
    if (_count == 0) return npc_life__gather(_T, _serial);
    return _C.spots[(_serial * 7 + (_now div NPCLIFE_ROAM_MIN) * 13) mod _count];
}

/// Every doorstep and open spot of a town.
function npc_life__street_spots(_T) {
    var _spots = [];
    for (var _i = 0; _i < array_length(_T.plots); _i++) {
        var _P = _T.plots[_i];
        if (!is_array(_P.def.door) || (_P.state != PlotState.BUILT && _P.state != PlotState.DAMAGED)) continue;
        array_push(_spots, [_P.def.door[0], _P.def.door[1] + 1]);
    }
    var _a = _T.plan.anchors;
    for (var _k = 0; _k < array_length(_a); _k++) if (_a[_k].min_tier <= _T.tier) array_push(_spots, _a[_k].pos);
    return _spots;
}

/// @function npc_life_place(record, place, minute)
/// @returns {Array|Undefined} [tile x, tile y] where this kind of activity is done
function npc_life_place(_n, _place, _now) {
    var _T = town_get(_n.town);
    if (_T == undefined) return undefined;
    var _tile = undefined;
    switch (_place) {
        case "work":
            if (_n.work >= 0) return npc__spot(_n);
            _tile = npc_life__roam(_T, _n.serial, _now);
            break;
        case "bed":
            if (npc_life_has_home(_n) && _n.bed >= 0) return [_n.bed mod NPC_TILES, _n.bed div NPC_TILES];
            break;
        case "home":
            if (npc_life_has_home(_n)) {
                var _door = _T.plots[_n.home].def.door;
                if (is_array(_door)) _tile = [_door[0] + ((_n.serial mod 3) - 1), _door[1] + 1];
            }
            break;
        case "shelter": _tile = raid_shelter_door(_T, _n.serial); break;                        // Step 53: a shelter plot during a raid alarm
        case "supply": _tile = npc_life__spread(fire_supply_tile(_T), _n.serial); break;       // Step 54: materials for a rebuild
        case "fire_water": _tile = npc_life__spread(fire_water_tile(_T), _n.serial); break;      // Step 54
        case "social": _tile = npc_life__spread(npc_life__door_of(_T, ["inn"]), _n.serial); break;
        case "altar":  _tile = npc_life__spread(npc_life__door_of(_T, ["chapel", "temple", "cathedral"]), _n.serial); break;
        case "market": _tile = npc_life__spread(npc_life__door_of(_T, ["market_square", "stall", "general_store"]), _n.serial + (_now div 12) * 3); break;   // browsers drift from spot to spot
        case "post":
            var _a = _T.plan.anchors;
            var _posts = [];
            for (var _i = 0; _i < array_length(_a); _i++) {
                if (_a[_i].min_tier <= _T.tier && (_a[_i].kind == "gate_post" || _a[_i].kind == "patrol_post")) array_push(_posts, _a[_i].pos);
            }
            _tile = (array_length(_posts) > 0) ? _posts[(_n.serial + _now div NPCLIFE_ROAM_MIN) mod array_length(_posts)]
                : npc_life__roam(_T, _n.serial, _now);
            break;
    }
    // Step 54: the homeless sleep at the inn, chapel or another shelter
    if (_tile == undefined && (_place == "bed" || _place == "home") && _n.home >= 0 && !npc_life_has_home(_n)) _tile = raid_shelter_door(_T, _n.serial);
    return _tile ?? npc_life__gather(_T, _n.serial);
}

/// Rain, storm or snow over the town at that minute.
function npc_life__foul(_town, _now) {
    var _T = town_get(_town);
    if (_T == undefined) return false;
    var _region = world_region(world_region_at(_T.plan.centre[0], _T.plan.centre[1])).id;
    var _block = _now div weather_block_minutes();
    var _st = (_block == weather_block()) ? weather_state_id(_region) : weather_state_at(_region, _block);
    return _st == WeatherState.RAIN || _st == WeatherState.STORM || _st == WeatherState.SNOW;
}

/// @function npc_life_absent(npc_id, minutes)
/// @description The person stays away from work (console now, illness later). Not saved.
function npc_life_absent(_id, _minutes) {
    global.__npclife.absent[$ string(_id)] = { npc_id: _id, since: clock_total(), end_min: clock_total() + _minutes };
}

/// @function npc_life_absences(out)
/// @description Step 57 (investigate signal): the open absences, oldest first, pushed as {npc_id, since, end_min} copies.
/// @returns {Array} out
function npc_life_absences(_out) {
    if (!variable_global_exists("__npclife") || global.__npclife == undefined) return _out;
    var _A = global.__npclife.absent;
    var _k = variable_struct_get_names(_A);
    array_sort(_k, true);
    for (var _i = 0; _i < array_length(_k); _i++) { var _e = _A[$ _k[_i]]; array_push(_out, { npc_id: _e.npc_id, since: _e.since, end_min: _e.end_min }); }
    array_sort(_out, function(_a, _b) { return (_a.since != _b.since) ? sign(_a.since - _b.since) : sign(_a.npc_id - _b.npc_id); });
    return _out;
}

/// @function npc_life_reset()
/// @description Load / new game: forgets absences and substitutes.
function npc_life_reset() {
    if (!variable_global_exists("__npclife")) return;
    global.__npclife.absent = {};
    global.__npclife.cover = {};
    global.__npclife.poi = {};
    global.__npclife.roam = {};
    global.__npclife.locked = [];
    global.__npclife.lamp_town = "";
    npc_goal_reset();                   // Step 47
    light_remove_owner(NPCPOI_LAMPS);
}

/// Hourly: a work place empty for long enough gets a substitute; returning owners take it back.
function npc_life__cover_hour(_now, _state) {
    var _L = global.__npclife;
    var _subs = variable_struct_get_names(_L.cover);
    for (var _i = 0; _i < array_length(_subs); _i++) {
        var _a = _L.absent[$ string(_L.cover[$ _subs[_i]])];
        if (_a == undefined || _a.end_min <= _now) variable_struct_remove(_L.cover, _subs[_i]);
    }
    var _gone = variable_struct_get_names(_L.absent);
    array_sort(_gone, true);
    for (var _k = 0; _k < array_length(_gone); _k++) {
        var _e = _L.absent[$ _gone[_k]];
        if (_e.end_min <= _now) { variable_struct_remove(_L.absent, _gone[_k]); continue; }
        var _o = npc_get(_e.npc_id);
        if (_o == undefined || _o.work < 0 || _now - _e.since < _L.cover_after || npc_life__covered(_e.npc_id)) continue;
        var _sub = npc_life_substitute(_o);
        if (_sub != undefined) _L.cover[$ string(_sub.npc_id)] = _o.npc_id;
    }
    return true;
}

function npc_life__covered(_owner_id) {
    var _L = global.__npclife;
    var _subs = variable_struct_get_names(_L.cover);
    for (var _i = 0; _i < array_length(_subs); _i++) if (_L.cover[$ _subs[_i]] == _owner_id) return true;
    return false;
}

/// @function npc_life_substitute(owner)
/// @description The best free person of the town without a work place: class fit, then level, then lowest id.
/// @returns {Struct|Undefined}
function npc_life_substitute(_o) {
    if (npc_fallout_closed(_o.town, _o.job)) return undefined;      // Step 55: shut after a killing
    var _L = global.__npclife;
    var _J = global.__npc.job_by[$ _o.job];
    var _list = npc_town_list(_o.town);
    var _best = undefined, _score = -1;
    for (var _i = 0; _i < array_length(_list); _i++) {
        var _n = _list[_i];
        var _key = string(_n.npc_id);
        if (_n.dead || _n.work >= 0 || _n.def_id != "" || _n.npc_id == _o.npc_id) continue;
        if (_L.cover[$ _key] != undefined || _L.absent[$ _key] != undefined) continue;
        var _s = _n.level + ((_J != undefined && array_get_index(_J.classes, _n.cls) >= 0) ? 1000 : 0);
        if (_s > _score || (_s == _score && _n.npc_id < _best.npc_id)) { _best = _n; _score = _s; }
    }
    return _best;
}

/// @function shop_is_open(shop_id)
/// @description A shop of a real town is open while somebody of its trade is at work there; other shops always are.
/// @returns {Bool}
function shop_is_open(_id) {
    var _d = shop_def(_id);
    if (_d == undefined) return false;
    var _town = string(data_get(_d, "town", ""));
    if (town_get(_town) == undefined) return true;
    var _job = (data_get(_d, "type", "") == "blacksmith") ? "smith" : "shopkeeper";
    if (npc_fallout_closed(_town, _job) || npc_fear_shops_shut(_town)) return false;       // Step 55
    var _list = npc_town_list(_town);
    for (var _i = 0; _i < array_length(_list); _i++) {
        var _n = _list[_i];
        var _owner = global.__npclife.cover[$ string(_n.npc_id)];
        var _job_now = (_owner == undefined) ? _n.job : npc_get(_owner).job;
        if (!_n.dead && _n.act == "work" && _job_now == _job) return true;
    }
    return false;
}

/// @function npc_door_step(actor, walk, goal_px, goal_py)
/// @description A walker whose goal is on the other side of a shut door goes to the door, opens it and shuts it once
///              through. Town doors are in the lower wall. Locked doors are left alone.
/// @returns {Array|Undefined} [px, py] to walk to first, or undefined to walk on
function npc_door_step(_a, _w, _gx, _gy) {
    static _tile = [0, 0];
    var _at = bld_at(floor(_a.pos_x / TILE), floor(_a.pos_y / TILE));
    if (_w.shut != undefined) {
        var _s = _w.shut;                                            // [uid, opened from inside, px, py]
        if ((_at == _s[0]) != _s[1] && point_distance(_a.pos_x, _a.pos_y, _s[2], _s[3]) > TILE * 1.5) {
            bld_door_action(_s[0], 0, "close");
            var _who = npc_get(_a.aid);
            if (_who != undefined) npc_life__night_lock(_who, _s[0]);
            _w.shut = undefined;
        }
    }
    var _to = bld_at(floor(_gx / TILE), floor(_gy / TILE));
    if (_to == _at) return undefined;
    var _uid = (_at >= 0) ? _at : _to;
    var _n = npc_get(_a.aid);
    if (_n != undefined && bld_door_state(_uid, 0) == BLD_DOOR_LOCKED && npc_life__own_door(_n, _uid)) bld_door_action(_uid, 0, "unlock");
    if (bld_door_state(_uid, 0) != BLD_DOOR_CLOSED || !bld_door_tile(_uid, 0, _tile)) return undefined;
    var _cx = _tile[0] * TILE + 8, _cy = _tile[1] * TILE + 8;
    var _d = point_distance(_a.pos_x, _a.pos_y, _cx, _cy);
    if (_d <= TILE * 1.75) {
        bld_door_action(_uid, 0, "open");
        _w.shut = [_uid, _at == _uid, _cx, _cy];
        return undefined;
    }
    if (_d > TILE * 24) return undefined;                            // still far off: follow the route
    return [_cx, _cy + ((_at == _uid) ? -TILE : TILE)];
}

/// Announces a work place being taken or left (shops, economy and towns listen later).
function npc_life__staffed(_n, _was) {
    if (_n.work < 0 || (_was == "work") == (_n.act == "work")) return;
    var _p = evt_scratch();
    _p.town_id = _n.town; _p.plot_id = _n.work; _p.npc_id = _n.npc_id; _p.staffed = (_n.act == "work");
    evt_emit("workplace_staffed", _p);
}

/// @function npc_life_think(agent, record, now)
/// @description The next sim action of a townsperson: walk to where the activity is done, then stay there.
function npc_life_think(_g, _n, _now) {
    var _L = global.__npclife;
    var _was = _n.act;
    npc_life__catch(_n, _now);
    if (econ_crew_think(_g, _n, _now)) return;                     // Step 50 B: on a caravan, the caravan leads
    var _day = _now div 1440;
    var _min = _now mod 1440;
    var _b = npc_life_block(_n.job, _n.serial, _min, _day mod 7, _n.town);
    var _id = npc_life_choose(_n.needs, _b[2], _L.critical, _n.traits);
    var _chosen = _id;
    var _key = string(_n.npc_id);
    var _post = _n;                                                  // whose work place this is
    var _owner_id = _L.cover[$ _key];
    if (_owner_id != undefined) {
        var _o = npc_get(_owner_id);
        if (_o != undefined) {
            var _ob = npc_life_block(_o.job, _o.serial, _min, _day mod 7, _o.town);
            if (_ob[2] == "work") { _id = "work"; _post = _o; _b = _ob; }
        }
    }
    if (_id == "work" && array_get_index(_L.outdoor, _n.job) >= 0 && npc_life__foul(_n.town, _now)) _id = "shelter";
    var _away = (_L.absent[$ _key] ?? undefined) != undefined && _L.absent[$ _key].end_min > _now;
    if (_away) _id = "shelter";
    if (_id == "work" && npc_mourning_skips(_n, _now)) { _id = "sit_rest"; _away = true; }     // Step 48
    var _evac = raid_evac_activity(_n);                              // Step 53: a raid alarm: guards patrol, the others take shelter
    if (_evac != "") { _id = _evac; _chosen = _evac; _away = true; _post = _n; }
    else {
        var _fire = fire_activity(_n);                              // Step 54: buckets, or out of a burning home
        if (_fire != "") { _id = _fire; _chosen = _fire; _away = true; _post = _n; }
        else if (_id == "work" && fire_ruined_work(_n) >= 0) { _id = "haul"; _chosen = "haul"; _away = true; _post = _n; }
    }
    // Step 47: in free time, and in the work hours of people without a station, a goal may take this decision
    if (!_away && _post == _n && ai_action_think(_g, _n, _b, _chosen, _now)) {
        if (_b[2] == "work") npc_life__pay(_n, _now);
        return;
    }
    var _A = _L.acts[$ _id] ?? _L.acts[$ "sit_rest"];
    if (_id == "work" || _id == "patrol" || _id == "haul") npc_life__pay(_n, _now);
    var _to = npc_life_place((_A.place == "work") ? _post : _n, _A.place, _now);
    // a seat, bench or stall of their own, near where the activity happens (kept while walking to it)
    static _seats = { social: ["seat", "bench"], altar: ["altar", "seat"], market: ["stall"] };
    var _kinds = (_A.id == "sit_rest") ? ["bench", "seat"] : _seats[$ _A.place];
    var _kept = (_g.last_kind == "travel" && _kinds != undefined) ? _n.poi : -1;
    if (_kept >= 0) _to = [_kept mod NPC_TILES, _kept div NPC_TILES];
    else {
        npc_poi_release(_n);
        if (_kinds != undefined) _to = npc_poi_claim(_n, _kinds, _to, 24) ?? _to;
    }
    var _px = _g.px, _py = _g.py;
    if (_to != undefined) { _px = floor((_to[0] + 0.5) * TILE); _py = floor((_to[1] + 0.5) * TILE); }
    // one walk per decision: arriving, or giving up at a shut door, both lead to staying
    if ((_g.last_kind != "travel" || _was == AIACT_WALK) && point_distance(_g.px, _g.py, _px, _py) > TILE * 1.5) {
        _n.act = (_A.id == "work" || _A.id == "patrol") ? NPCLIFE_WALK_WORK : NPCLIFE_WALK;
        npc_life__staffed(_n, _was);
        sim_action_set(_g, "travel", { x0: _g.px, y0: _g.py, x1: _px, y1: _py }, _now);
        return;
    }
    _n.act = _A.id;
    npc_life__staffed(_n, _was);
    if (_A.id == "pray" && _was != "pray" && _n.cls == "cleric") npc_prog_gain(_n, global.__npcprog.prayer);
    var _dur = clamp(_b[1] - _min, 1, _L.max_stay);
    var _rounds = _A.place == "post" || _A.place == "market" || (_A.place == "work" && _n.work < 0);
    if (_rounds) _dur = min(_dur, 8 + (_n.serial mod 9));          // a short stop, not all the same length
    sim_action_set(_g, "idle_at", { px: _g.px, py: _g.py, dur: _dur, home: (_A.place == "work" && !_rounds && _post == _n) ? 1 : 0 }, _now);
}
