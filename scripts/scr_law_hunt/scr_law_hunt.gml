// scr_law_hunt (IDE folder Society) — Step 52 part B: bounty hunters. An Empire-wide bounty of 1,000 or more with heat >= 40 gives a
// 25 % chance each week (a hash of the week, no dice) of a party of 1-3 Rogue / Ranger people (job `bounty_hunter`, level = the hero's
// +-3) from the Empire town nearest to the hero's LAST KNOWN place (where a crime was last reported, or where the hero was last in a
// town with a bounty). Never within 5 game days of the crime. They travel as a record (150 tiles an hour), wait while the hero is in
// a town (safe zone), then step out of the Sim near the hero (`sim_agent_place`). Below 1,500 crowns they offer surrender first
// (the arrest choice); at 1,500 or more, or after a refusal, they attack through the relation hook.
// State in `global.__crime.hunters` (saved in module `law`): {id, ids, from, tx, ty, eta, born, state travel|near|done, hostile}.
// Docs: docs/systems/law.md. Console: `hunters`, `hunters spawn`.

/// @function crime_hunter_init()
/// @description Called by crime_init: balance `law.hunter`.
function crime_hunter_init() {
    var _s = data_bal("law.hunter", {});
    var _G = global.__crime;
    _G.hn = {
        at_bounty: data_get(_s, "at_bounty", 1000), at_heat: data_get(_s, "at_heat", 40), chance: data_get(_s, "chance", 0.25),
        safe_days: data_get(_s, "safe_days", 5), surrender: data_get(_s, "surrender_below", 1500), pmax: floor(data_get(_s, "party_max", 3)),
        lvar: floor(data_get(_s, "level_var", 3)), speed: max(1, data_get(_s, "speed_tiles_h", 150)), expire: data_get(_s, "expire_days", 10),
        contact: data_get(_s, "contact_tiles", 6) * TILE
    };
    _G.hid = 1;
    _G.lk = { tx: -1, ty: -1, day: -1 };
    _G.hunter_ids = {};
}

/// @function crime_hunter_roll(week)
/// @description Pure: the weekly 25 % roll, a hash of the week number.
/// @returns {Bool}
function crime_hunter_roll(_week) {
    return rng_hash01(rng_hash(_week, CRIME_SALT + 40, 7), 3, CRIME_SALT + 41) < global.__crime.hn.chance;
}

/// @function crime_hunter_state()
/// @description The Empire-wide picture: the highest bounty and heat in an Empire town and when the latest crime was.
/// @returns {Struct} {bounty, heat, last_min}
function crime_hunter_state() {
    var _G = global.__crime;
    var _o = { bounty: 0, heat: 0, last_min: -1 };
    for (var _i = 0; _i < array_length(_G.tlist); _i++) {
        var _T = town_get(_G.tlist[_i].id);
        if (_T == undefined || _T.faction != "holy_empire") continue;
        var _S = _G.tlist[_i].s;
        _o.bounty = max(_o.bounty, _S.bounty);
        _o.heat = max(_o.heat, _S.heat);
        _o.last_min = max(_o.last_min, _S.last_min);
    }
    return _o;
}

/// @function crime_hunter_eligible(bounty, heat, last_min, now)
/// @description Pure: bounty >= 1,000, heat >= 40 and the crime at least 5 game days old.
/// @returns {Bool}
function crime_hunter_eligible(_bounty, _heat, _last, _now) {
    var _H = global.__crime.hn;
    return _bounty >= _H.at_bounty && _heat >= _H.at_heat && (_last < 0 || _now - _last >= _H.safe_days * CRIME_DAY);
}

/// Where the hero was last known (a crime report, or a visit to a town where a bounty stands).
function crime__note_known(_px, _py) {
    var _G = global.__crime;
    _G.lk.tx = floor(_px / TILE);
    _G.lk.ty = floor(_py / TILE);
    _G.lk.day = clock_day_index();
}

/// @function crime_hunters_day(now)
/// @description Daily (Sim hook): the weekly roll and the end of old parties.
function crime_hunters_day(_now) {
    var _G = global.__crime;
    var _H = _G.hn;
    for (var _i = array_length(_G.hunters) - 1; _i >= 0; _i--) {
        var _P = _G.hunters[_i];
        var _alive = 0;
        for (var _m = 0; _m < array_length(_P.ids); _m++) { var _n = npc_get(_P.ids[_m]); if (_n != undefined && !_n.dead) _alive += 1; }
        if (_alive == 0 || _now - _P.born > _H.expire * CRIME_DAY) {
            for (var _x = 0; _x < array_length(_P.ids); _x++) variable_struct_remove(_G.hunter_ids, string(_P.ids[_x]));
            array_delete(_G.hunters, _i, 1);
        }
    }
    var _day = _now div CRIME_DAY;
    if ((_day mod 7) != 0) return;
    var _st = crime_hunter_state();
    if (!crime_hunter_eligible(_st.bounty, _st.heat, _st.last_min, _now)) return;
    if (crime_hunter_roll(_day div 7)) crime_hunter_spawn(_now);
}

/// @function crime_hunter_spawn(now)
/// @description Makes a party of 1-3 hunters in the Empire town nearest to the last known place.
/// @returns {Struct|String} The party, or why not
function crime_hunter_spawn(_now) {
    var _G = global.__crime;
    var _H = _G.hn;
    var _h = actor_player_hero();
    var _lvl = (_h == undefined) ? 10 : stats_level(_h);
    var _fx = _G.lk.tx, _fy = _G.lk.ty;
    if (_fx < 0 && _h != undefined) { _fx = floor(_h.pos_x / TILE); _fy = floor(_h.pos_y / TILE); }
    var _best = undefined, _bd = infinity;
    var _ids = town_ids();
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _T = town_get(_ids[_i]);
        if (_T == undefined || _T.faction != "holy_empire") continue;
        var _d = point_distance(_T.plan.centre[0], _T.plan.centre[1], _fx, _fy);
        if (_d < _bd) { _bd = _d; _best = _T; }
    }
    if (_best == undefined) return "no Empire town";
    var _n = 1 + floor(rng_hash01(rng_hash(_now, _G.hid, CRIME_SALT + 50), 2, CRIME_SALT + 51) * _H.pmax);
    var _members = [];
    for (var _k = 0; _k < _n; _k++) {
        var _r = npc_spawn((_k mod 2 == 0) ? "rogue" : "ranger", _best.id);
        if (!is_struct(_r)) continue;
        _r.job = "bounty_hunter";
        var _off = floor(rng_hash01(rng_hash(_r.npc_id, _now, CRIME_SALT + 52), 3, CRIME_SALT + 53) * (2 * _H.lvar + 1)) - _H.lvar;
        _r.level = clamp(_lvl + _off, 1, 100);
        array_push(_members, _r.npc_id);
    }
    if (array_length(_members) == 0) return "nobody could be made in " + _best.id;
    var _P = { id: _G.hid, ids: _members, from: _best.id, tx: _fx, ty: _fy, eta: _now + ceil(_bd / _H.speed * 60), born: _now, state: "travel", hostile: false };
    _G.hid += 1;
    array_push(_G.hunters, _P);
    for (var _m = 0; _m < array_length(_members); _m++) _G.hunter_ids[$ string(_members[_m])] = _P.id;
    evt_emit("hunters_sent", { party_id: _P.id, town_id: _best.id, members: array_length(_members) });
    return _P;
}

/// @function crime_hunter_of(npc_id)
/// @returns {Struct|Undefined} The hunter party the person belongs to
function crime_hunter_of(_npc_id) {
    var _pid = global.__crime.hunter_ids[$ string(_npc_id)];
    if (_pid == undefined) return undefined;
    var _L = global.__crime.hunters;
    for (var _i = 0; _i < array_length(_L); _i++) if (_L[_i].id == _pid) return _L[_i];
    return undefined;
}

/// @function crime_hunters_update(hero, now)
/// @description 10 Hz (inside crime_update): arrival, contact, surrender offer or attack. Hunters wait while the hero is in a town.
function crime_hunters_update(_h, _now) {
    var _G = global.__crime;
    if (array_length(_G.hunters) == 0) return;
    var _H = _G.hn;
    var _in_town = (_G.hero_town != "");
    var _st = crime_hunter_state();
    for (var _i = 0; _i < array_length(_G.hunters); _i++) {
        var _P = _G.hunters[_i];
        if (_P.state == "travel" && _now >= _P.eta && !_in_town && _h.map_id == WMAPS_OVERWORLD) {
            _P.state = "near";
            var _ang = rng_hash01(rng_hash(_P.id, _now, CRIME_SALT + 60), 1, CRIME_SALT + 61) * 360;
            for (var _m = 0; _m < array_length(_P.ids); _m++) {
                var _px = _h.pos_x + lengthdir_x(14 * TILE + _m * 12, _ang), _py = _h.pos_y + lengthdir_y(14 * TILE + _m * 12, _ang);
                sim_agent_place(_P.ids[_m], _px, _py);
            }
            _P.hostile = (_st.bounty >= _H.surrender);
            evt_emit("hunters_arrived", { party_id: _P.id, hostile: _P.hostile });
        }
        if (_P.state != "near" || _G.arrest_open || _G.jail.active) continue;
        for (var _k = 0; _k < array_length(_P.ids); _k++) {
            var _a = actor_get(_P.ids[_k]);
            if (_a == undefined || !_a.alive || _a.map_id != _h.map_id) continue;
            if (point_distance(_a.pos_x, _a.pos_y, _h.pos_x, _h.pos_y) > _H.contact) continue;
            if (_P.hostile || _st.bounty < 1) { _P.hostile = true; break; }
            var _town = crime__hunter_town();
            if (_town != "") { crime_arrest(_town, "hunter"); _P.state = "done"; }
            break;
        }
    }
}

/// The Empire town with the highest bounty: where a surrendering hero is judged.
function crime__hunter_town() {
    var _G = global.__crime;
    var _best = "", _b = 0;
    for (var _i = 0; _i < array_length(_G.tlist); _i++) {
        var _T = town_get(_G.tlist[_i].id);
        if (_T != undefined && _T.faction == "holy_empire" && _G.tlist[_i].s.bounty > _b) { _b = _G.tlist[_i].s.bounty; _best = _G.tlist[_i].id; }
    }
    return _best;
}

/// @function crime_hunters_resisted()
/// @description The hero refused the surrender: every hunter near turns hostile.
function crime_hunters_resisted() {
    var _L = global.__crime.hunters;
    for (var _i = 0; _i < array_length(_L); _i++) if (_L[_i].state == "near" || _L[_i].state == "done") { _L[_i].hostile = true; _L[_i].state = "near"; }
}
