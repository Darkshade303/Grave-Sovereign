// scr_law_crime (IDE folder Society) — Step 52: the crime pipeline. crime_commit(type, perpetrator, victim, position) finds the
// witnesses (line of sight within 12 tiles by day, 7 at night, or inside the crime's hearing radius), gives them Step 49
// memories, and either registers the crime at once (a guard saw it) or queues a REPORT per civilian witness (10-60 game
// minutes, dropped when the witness dies or the town has no guard). A registered crime adds bounty, heat, notoriety, Infamy
// and deeds; an Empire-wide bounty (>= 500) is carried to the other Empire towns by couriers in 3-6 days.
// Docs: docs/systems/law.md. Escalation, arrest and jail: scr_law_guard.

// =====================================================================================
// Small helpers
// =====================================================================================

/// @function crime_is_guard(npc_record)
/// @returns {Bool} The person's job is a guard job (guard, captain, paladin, battle mage ...)
function crime_is_guard(_n) {
    var _J = global.__npc.job_by[$ _n.job];
    return _J != undefined && data_get(_J, "guard", false) == true;
}

/// @function crime_town_at(px, py, map_id)
/// @returns {Struct|Undefined} The town whose plan covers the pixel position (overworld only)
function crime_town_at(_px, _py, _map_id) {
    if (_map_id != WMAPS_OVERWORLD) return undefined;
    return town_at(floor(_px / TILE), floor(_py / TILE));
}

/// @function crime_culture(town)
/// @returns {Struct} The law row of the town's culture {mode, detection, summoning, heresy}
function crime_culture(_T) {
    var _C = global.__crime.cultures;
    return _C[$ _T.culture] ?? _C[$ "default"] ?? { mode: "normal", detection: 1, summoning: 1, heresy: "enforced" };
}

/// @function crime_night()
/// @returns {Bool} True from law.night_from to law.night_to (sight shrinks to 7 tiles)
function crime_night() {
    var _G = global.__crime;
    var _h = clock_hour();
    return _h >= _G.night_from || _h < _G.night_to;
}

/// @function crime_bounty(town_id)
/// @returns {Real} The bounty on the hero in a town (whole crowns)
function crime_bounty(_id) {
    var _S = global.__crime.towns[$ _id];
    return (_S == undefined) ? 0 : round(_S.bounty);
}

/// @function crime_heat(town_id)
/// @returns {Real} 0..100 (guards act from 25)
function crime_heat(_id) {
    var _S = global.__crime.towns[$ _id];
    return (_S == undefined) ? 0 : _S.heat;
}

/// @function crime_alert(town_id)
/// @returns {Real} The town alert level 0..3 (CrimeStage)
function crime_alert(_id) {
    var _S = global.__crime.towns[$ _id];
    return (_S == undefined) ? 0 : _S.stage;
}

/// @function crime_set(town_id, bounty, heat)
/// @description Dev and tests: sets bounty and/or heat (a negative value keeps the old one). Emits bounty_changed.
function crime_set(_id, _bounty, _heat) {
    var _S = crime_town(_id);
    if (_bounty >= 0) _S.bounty = _bounty;
    if (_heat >= 0) _S.heat = min(global.__crime.heat_max, _heat);
    if (_bounty >= 0 && _S.bounty < 1) _S.sent = 0;
    crime__emit_bounty(_id, _S);
    var _T = town_get(_id);
    if (_T != undefined) crime__courier_check(_T, _S);
}

function crime__emit_bounty(_id, _S) {
    evt_emit("bounty_changed", { town_id: _id, bounty: round(_S.bounty), heat: round(_S.heat) });
}

/// @function crime_wanted()
/// @returns {Bool} Bounty and heat >= 25 in the jurisdiction the hero stands in (Step 36's fast travel asks this)
function crime_wanted() {
    var _G = global.__crime;
    if (_G == undefined || _G.hero_town == "") return false;
    var _S = _G.towns[$ _G.hero_town];
    return _S != undefined && _S.bounty >= 1 && _S.heat >= _G.heat_act;
}

// =====================================================================================
// Witnesses
// =====================================================================================

/// @function crime_scan(px, py, map_id, sight_px, hear_px, exclude_npc)
/// @description Who sees or hears it: people with a body in the sight radius (Active ones need a tile line of sight, Near
///              ones only the radius) or inside the hearing radius. At most law.witness_cap (32).
/// @returns {Array} NPC records
function crime_scan(_px, _py, _map_id, _sight, _hear, _exclude) {
    var _G = global.__crime;
    var _out = [];
    var _r = max(_sight, _hear);
    if (_r <= 0) return _out;
    var _M = (_map_id == actor_current_map_id()) ? world_maps_map() : undefined;
    var _n = actor_query_radius(_map_id, _px, _py, _r, _G.scratch, 1 << ActorKind.NPC, -1, true);
    for (var _i = 0; _i < _n && array_length(_out) < _G.wit_cap; _i++) {
        var _a = _G.scratch[_i];
        var _nr = npc_get(_a.aid);
        if (_nr == undefined || _nr.dead || _nr.npc_id == _exclude) continue;
        var _d = point_distance(_a.pos_x, _a.pos_y, _px, _py);
        var _heard = (_d <= _hear);
        var _seen = (_d <= _sight) && (_a.tier != ActorTier.ACTIVE || _M == undefined || ai_los(_M, _a.pos_x, _a.pos_y, _px, _py));
        if (_heard || _seen) array_push(_out, _nr);
    }
    return _out;
}

/// Does this culture's law punish the act at all, given who saw it?
function crime__enforced(_row, _cult, _wits, _args) {
    if (_cult.mode == "lawless") return false;
    if (_row.id == "heresy") {
        var _h = data_get(_cult, "heresy", "enforced");
        if (_h == "ignored") return false;
        if (_h == "inquisitor") {
            for (var _i = 0; _i < array_length(_wits); _i++) if (_wits[_i].job == "inquisitor") return true;
            return false;
        }
    }
    if (_row.id == "summoning_in_town" && data_get(_cult, "summoning", 1) <= 0) return (_args[$ "minions_attack"] ?? false) == true;
    return true;
}

// =====================================================================================
// Commit
// =====================================================================================

/// @function crime_commit(type, perpetrator, victim_npc, px, py, map_id, [args])
/// @description The one entry point for crimes (console `crime`, Steps 54 / 55 / 58 / 66 call it). Only the hero (perpetrator 0)
///              commits crimes today. args {victim_level, item_value, minions_attack, no_warn}.
/// @returns {Struct} {cid, town, witnesses, guards, pending, warned, registered, ignored ("" or why nothing happened)}
function crime_commit(_type, _perp, _victim, _px, _py, _map_id, _args = undefined) {
    var _G = global.__crime;
    var _row = _G.crimes[$ _type];
    var _res = { cid: 0, town: "", witnesses: 0, guards: 0, pending: 0, warned: false, registered: false, cautioned: false, ignored: "" };
    if (_row == undefined) { log_warn("law", "crime_commit: unknown crime '" + string(_type) + "'"); _res.ignored = "unknown crime"; return _res; }
    if (_perp != 0) { _res.ignored = "only the hero commits crimes (NPC-vs-NPC crimes: TODO(step-55))"; return _res; }
    var _A = _args ?? {};
    var _T = crime_town_at(_px, _py, _map_id);
    if (_T == undefined) { _res.ignored = "no jurisdiction here"; return _res; }
    _res.town = _T.id;
    var _cult = crime_culture(_T);
    var _hear = _row.hearing_tiles * TILE;
    var _sight = (crime_night() ? _G.sight_night : _G.sight_day) * TILE * data_get(_cult, "detection", 1) * npc_fear_sight_mult(_T.id);
    var _wits = crime_scan(_px, _py, _map_id, _sight, _hear, _victim);
    if (!crime__enforced(_row, _cult, _wits, _A)) { _res.ignored = "not punished here"; return _res; }
    var _vn = (_victim > 0) ? npc_get(_victim) : undefined;
    var _notable = (_vn != undefined && _vn.tier != NpcTier.GENERIC);
    var _lvl = _A[$ "victim_level"] ?? ((_vn == undefined) ? 0 : _vn.level);
    var _cid = _G.next_cid;
    _G.next_cid += 1;
    _res.cid = _cid;
    _G.stats.committed += 1;
    evt_emit("crime_committed", { type: _type, perp: _perp, victim: _victim, town_id: _T.id, pos_x: _px, pos_y: _py });
    npc_witness(_row.memory, MEM_HERO, _px, _py, _map_id, max(_sight, _hear), { chron: false });          // Step 49: memories
    var _extra = _A[$ "extra"];
    if (is_array(_extra)) for (var _x = 0; _x < array_length(_extra); _x++) {
        var _dup = false;
        for (var _y = 0; _y < array_length(_wits); _y++) if (_wits[_y].npc_id == _extra[_x].npc_id) _dup = true;
        if (!_dup && array_length(_wits) < _G.wit_cap) array_push(_wits, _extra[_x]);
    }
    _res.witnesses = array_length(_wits);
    if (_res.witnesses == 0) { _res.ignored = "no witness"; return _res; }
    _G.stats.witnessed += 1;
    if (_type == "assault" || _type == "murder") crime_disguise_break();                 // a witnessed fight strips the disguise
    var _ctx = { cid: string(_cid), type: _type, amount: crime_bounty_for(_row, _lvl, _A[$ "item_value"] ?? 0), notable: _notable, town: _T.id };
    var _guard = false;
    for (var _i = 0; _i < array_length(_wits); _i++) if (crime_is_guard(_wits[_i])) { _guard = true; _res.guards += 1; }
    evt_emit("crime_witnessed", { type: _type, town_id: _T.id, count: _res.witnesses, guard: _guard });
    if (_guard) {
        if (_row.warn_first && !(_A[$ "no_warn"] ?? false)) { _res.warned = crime__warn_start(_T, _row, _ctx); return _res; }
        if (_row.caution && crime__caution_ok(_T)) { _res.cautioned = crime__caution_open(_T, _row, _ctx, _notable); if (_res.cautioned) return _res; }
        crime__witnessed_effects(_T, _row, _notable);
        crime__register(_T, _row, _ctx);
        _res.registered = true;
        return _res;
    }
    crime__witnessed_effects(_T, _row, _notable);
    var _now = clock_total();
    for (var _w = 0; _w < array_length(_wits); _w++) {
        array_push(_G.reports, { cid: _ctx.cid, w: _wits[_w].npc_id, due: _now + crime_report_delay(_wits[_w].npc_id, _now), town: _T.id,
                                 type: _type, amount: _ctx.amount, notable: _notable });
    }
    _res.pending = array_length(_wits);
    return _res;
}

/// Notoriety (severity x 2) and Infamy of a witnessed act.
function crime__witnessed_effects(_T, _row, _notable) {
    var _G = global.__crime;
    rep_notoriety_add(_T.id, _row.severity * _G.nt_sev);
    rep_infamy_add(_row.infamy * (_notable ? _row.infamy_notable_mult : 1));
}

/// A first offence: no bounty, no recent caution in this town and no other prompt open.
function crime__caution_ok(_T) {
    var _G = global.__crime;
    var _S = crime_town(_T.id);
    return _S.bounty < 1 && !_G.arrest_open && _G.caution == undefined && clock_day_index() - _S.caution_day >= _G.caution_days;
}

/// A guard saw a first theft: hand the loot back and pay the fine (= the bounty) to the town treasury, or face the law.
/// @returns {Bool} True when the question is open
function crime__caution_open(_T, _row, _ctx, _notable) {
    var _G = global.__crime;
    _G.caution = { town: _T.id, type: _row.id, ctx: _ctx, notable: _notable };
    ui_modal_open(T("law.caution_title"), T("law.caution_text", [round(_ctx.amount), T(_T.name_key)]),
        [T("law.caution_pay"), T("law.caution_refuse")], crime__caution_choice);
    return true;
}

function crime__caution_choice(_i) {
    var _G = global.__crime;
    var _C = _G.caution;
    _G.caution = undefined;
    if (_C == undefined) return;
    var _T = town_get(_C.town);
    var _row = _G.crimes[$ _C.type];
    if (_T == undefined || _row == undefined) return;
    var _S = crime_town(_T.id);
    _S.caution_day = clock_day_index();
    var _fine = round(_C.ctx.amount);
    if (_i == 0 && econ_spend(_fine, "fine")) {
        var _back = crime_return_stolen();
        _T.treasury += _fine;
        town_log(_T, "fine " + string(_fine));
        _G.filed[$ _C.ctx.cid] = clock_day_index();
        if (_back > 0) ui_toast(T("law.returned", [_back]), "good");
        ui_toast(T("law.caution_done", [_fine, T(_T.name_key)]), "good");
        evt_emit("caution_paid", { town_id: _T.id, type: _C.type, fine: _fine });
        return;
    }
    if (_i == 0) ui_toast(T("law.jail_poor", [_fine]), "bad");
    crime__witnessed_effects(_T, _row, _C.notable);
    crime__register(_T, _row, _C.ctx);
}

/// @function crime_return_stolen()
/// @description Takes every stack flagged `stolen` out of the backpack (the owner gets it back).
/// @returns {Real} Units returned
function crime_return_stolen() {
    var _c = inv_backpack();
    var _n = 0;
    for (var _i = 0; _i < _c.capacity; _i++) {
        var _s = _c.slots[_i];
        if (_s == undefined || (_s.meta[$ "stolen"] ?? false) != true) continue;
        _n += _s.count;
        inv_take_slot(_c, _i);
    }
    return _n;
}

/// @function crime_apply(state, row, amount)
/// @description Pure on a jurisdiction state: the bounty grows by `amount`, the heat by severity x 8 (capped at 100).
function crime_apply(_S, _row, _amount) {
    var _G = global.__crime;
    _S.bounty += _amount;
    _S.heat = min(_G.heat_max, _S.heat + _row.severity * _G.heat_sev);
    _S.last_min = clock_total();
}

/// The law learns of the crime: bounty, heat, deeds, standing, prosperity. Reports of the same case count once.
function crime__register(_T, _row, _ctx) {
    var _G = global.__crime;
    if (_G.filed[$ _ctx.cid] != undefined) return false;
    _G.filed[$ _ctx.cid] = clock_day_index();
    var _S = crime_town(_T.id);
    crime_apply(_S, _row, _ctx.amount);
    var _hh = actor_player_hero();
    if (_hh != undefined) crime__note_known(_hh.pos_x, _hh.pos_y);
    rep_deed_add(_T.id, -_row.severity * _G.rep_sev);
    rep_standing_add(_T.faction, -_row.severity * _G.rep_sev);
    town_mod_add(_T.id, "crime", -_row.severity * 1.5, 5, 1);
    _G.stats.filed += 1;
    evt_emit("crime_reported", { type: _row.id, town_id: _T.id, cid: _ctx.cid, amount: _ctx.amount });
    crime__emit_bounty(_T.id, _S);
    crime__courier_check(_T, _S);
    return true;
}

// =====================================================================================
// Reports (civilians walk to a guard: an abstract delay, dropped when the witness dies first)
// =====================================================================================

function crime__town_has_guard(_town) {
    var _L = npc_town_list(_town);
    for (var _i = 0; _i < array_length(_L); _i++) if (!_L[_i].dead && crime_is_guard(_L[_i])) return true;
    return false;
}

/// @function crime_reports_resolve(now_minute)
/// @description Files every report that is due. A dead witness, a repeated case or a town without guards files nothing.
/// @returns {Real} Reports filed
function crime_reports_resolve(_now) {
    var _G = global.__crime;
    var _filed = 0;
    for (var _i = array_length(_G.reports) - 1; _i >= 0; _i--) {
        var _R = _G.reports[_i];
        if (_R.due > _now) continue;
        array_delete(_G.reports, _i, 1);
        var _w = npc_get(_R.w);
        var _T = town_get(_R.town);
        var _row = _G.crimes[$ _R.type];
        if (_w == undefined || _w.dead || _T == undefined || _row == undefined || !crime__town_has_guard(_R.town)) { _G.stats.dropped += 1; continue; }
        var _hh = actor_player_hero();
        if (_row.warn_first && (_hh == undefined || !crime__offending(_T, _hh, _R.type))) { _G.stats.dropped += 1; continue; }     // stopped in time: nothing to report
        if (crime__register(_T, _row, _R)) {
            _filed += 1;
            evt_emit("npc_reported", { npc_id: _R.w, town_id: _R.town, type: _R.type });
        }
    }
    return _filed;
}

/// A witness died: their report dies with them.
function crime__on_npc_died(_pl) {
    var _G = global.__crime;
    if (_G == undefined) return;
    for (var _i = array_length(_G.reports) - 1; _i >= 0; _i--) {
        if (_G.reports[_i].w != _pl.npc_id) continue;
        array_delete(_G.reports, _i, 1);
        _G.stats.dropped += 1;
    }
}

// =====================================================================================
// Couriers: a bounty of 500 or more in an Empire town reaches the other Empire towns in 3-6 days
// =====================================================================================

function crime__courier_check(_T, _S) {
    var _G = global.__crime;
    if (_T.faction != "holy_empire" || _S.bounty < _G.emp_at) return;
    if (_S.sent > 0 && _S.bounty < _S.sent + 100) return;
    _S.sent = _S.bounty;
    var _now = clock_total();
    var _ids = town_ids();
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _X = town_get(_ids[_i]);
        if (_X == undefined || _X.faction != "holy_empire" || _X.id == _T.id) continue;
        var _have = false;
        for (var _c = 0; _c < array_length(_G.couriers); _c++) {
            var _cr = _G.couriers[_c];
            if (_cr.f == _T.id && _cr.t == _X.id) { _cr.b = max(_cr.b, round(_S.bounty)); _have = true; break; }
        }
        if (!_have) array_push(_G.couriers, { f: _T.id, t: _X.id, b: round(_S.bounty), at: _now + crime_courier_delay(_X.id, _now) });
    }
}

/// @function crime__couriers_arrive(now_minute)
function crime__couriers_arrive(_now) {
    var _G = global.__crime;
    for (var _c = array_length(_G.couriers) - 1; _c >= 0; _c--) {
        var _cr = _G.couriers[_c];
        if (_cr.at > _now) continue;
        array_delete(_G.couriers, _c, 1);
        if (town_get(_cr.t) == undefined) continue;
        var _S = crime_town(_cr.t);
        _S.bounty = max(_S.bounty, _cr.b);
        _S.heat = max(_S.heat, _G.heat_act);
        crime__emit_bounty(_cr.t, _S);
    }
}

// =====================================================================================
// The hero hits somebody
// =====================================================================================

/// A blow by the hero (or a minion) on a townsperson is an assault; on a guard it is also resisting (attack stage).
/// A killing blow is not judged here: murder belongs to Step 55 (`crime_commit("murder", ...)`).
function crime__on_damaged(_p) {
    var _G = global.__crime;
    if (_G == undefined || _p.amount <= 0 || _p.killed) return;
    var _hid = actor_player_aid();
    if (_hid < 0 || (_p.attacker_id != _hid && _p.owner_id != _hid)) return;
    var _vn = npc_get(_p.target_id);
    if (_vn == undefined || _vn.dead) return;
    var _a = actor_get(_p.target_id);
    if (_a == undefined) return;
    var _T = crime_town_at(_a.pos_x, _a.pos_y, _a.map_id);
    if (_T == undefined) return;
    var _S = crime_town(_T.id);
    var _now = clock_total();
    if (crime_is_guard(_vn)) _S.attack_until = _now + 30;
    if (_p.owner_id == _hid && _p.attacker_id != _hid) _G.minatk_until = _now + 10;      // a minion attacked: frontier law minds it
    if (_S.stage == CrimeStage.ATTACK) return;                    // already at war with the guards: no new case per blow
    var _k = string(_p.target_id);
    var _last = _G.hit_at[$ _k];
    if (_last != undefined && _now - _last < 10) return;
    _G.hit_at[$ _k] = _now;
    crime_commit("assault", 0, _p.target_id, _a.pos_x, _a.pos_y, _a.map_id, {});
}
