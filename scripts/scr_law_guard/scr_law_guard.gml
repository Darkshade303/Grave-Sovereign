// scr_law_guard (IDE folder Society) — Step 52: what guards do about it. Per town a stage (the alert level): WARN (a spoken
// warning and an 8 s countdown for trespass / summoning), ARREST (heat >= 25 and a bounty: a guard who sees the hero within
// 10 tiles starts a 6 s "surrender" countdown), ATTACK (resisting, bounty >= 400, a guard struck: every guard of the town is
// hostile to the hero through the actor relation hook, so Step 47's fighters do the rest). A knock-down by a guard while the
// bounty is under 1,000 is an arrest, not a death. Jail: pay the fine, serve the time through the Step 45 catch-up, or
// resist. The guard bodies do not walk to the hero for an arrest yet (the countdown runs while one sees the hero);
// TODO(step-52): approach and cuff animation.
// Docs: docs/systems/law.md.

// =====================================================================================
// Relation hook: every guard of a town in the ATTACK stage is hostile to the hero
// =====================================================================================

function crime__relation(_a, _b) {
    var _r = actor__relation_default(_a, _b);
    var _G = global.__crime;
    if (_G == undefined || _b.kind != ActorKind.PLAYER || _a.kind != ActorKind.NPC) return _r;
    var _n = npc_get(_a.aid);
    if (_n == undefined || _n.dead) return _r;
    if (npc_avenger_hostile(_n.npc_id)) return ActorRel.HOSTILE;              // Step 55
    if (_n.town == "" && _n.job != "bounty_hunter") return _r;
    var _S = (_n.town == "") ? undefined : _G.towns[$ _n.town];
    if (_S != undefined && _S.stage == CrimeStage.ATTACK && crime_is_guard(_n)) return ActorRel.HOSTILE;
    if (_n.job == "bounty_hunter") { var _P = crime_hunter_of(_n.npc_id); if (_P != undefined && _P.hostile && _P.state == "near") return ActorRel.HOSTILE; }
    return _r;
}

// =====================================================================================
// Warnings
// =====================================================================================

/// Starts the 8 s warning of a warn-first crime (trespass, summoning in town). No bounty yet.
/// @returns {Bool} True when a warning runs
function crime__warn_start(_T, _row, _ctx) {
    var _S = crime_town(_T.id);
    if (_S.warn != undefined) return true;
    _S.warn = { type: _row.id, left: global.__crime.warn_s, ctx: _ctx, row: _row };
    ui_toast(T((_row.id == "summoning_in_town") ? "law.warn_minions" : "law.warn"), "bad");
    return true;
}

/// Is the hero still doing what the warning was about?
function crime__offending(_T, _h, _type) {
    if (_type == "trespass") return crime__restricted_at(_T, _h) >= 0;
    if (_type == "summoning_in_town") return legion_active_count() > 0;
    return false;
}

/// @function crime__restricted_at(town, hero)
/// @returns {Real} Index of the restricted plot (guard post, barracks, manor, watchtower) the hero stands in, else -1
function crime__restricted_at(_T, _h) {
    var _G = global.__crime;
    var _tx = floor(_h.pos_x / TILE), _ty = floor(_h.pos_y / TILE);
    for (var _i = 0; _i < array_length(_T.plots); _i++) {
        var _P = _T.plots[_i];
        if (_P.state != PlotState.BUILT && _P.state != PlotState.DAMAGED) continue;
        var _d = _P.def;
        if (_G.restricted[$ _d.type] != true) continue;
        if (_tx >= _d.pos[0] && _ty >= _d.pos[1] && _tx < _d.pos[0] + _d.w && _ty < _d.pos[1] + _d.h) return _i;
    }
    return -1;
}

// =====================================================================================
// The 10 Hz driver
// =====================================================================================

function crime__refresh_stage(_id, _S, _now) {
    var _prev = _S.stage;
    _S.stage = crime_stage_calc(_S.bounty, _S.heat, _S.warn != undefined, _S.attack_until >= _now);
    if (_S.stage != _prev) {
        evt_emit("guard_alert", { town_id: _id, level: _S.stage });
        if (_S.stage < CrimeStage.ARREST) _S.arrest_left = -1;
    }
}

/// @function crime__guard_sees(hero, town)
/// @returns {Bool} A living guard with a body is within the arrest radius (7 tiles at night) with a tile line of sight
function crime__guard_sees(_h, _T) {
    var _G = global.__crime;
    var _r = min(_G.arrest_px, (crime_night() ? _G.sight_night : _G.sight_day) * TILE);
    var _M = (_h.map_id == actor_current_map_id()) ? world_maps_map() : undefined;
    var _n = actor_query_radius(_h.map_id, _h.pos_x, _h.pos_y, _r, _G.scratch, 1 << ActorKind.NPC, -1, true);
    for (var _i = 0; _i < _n; _i++) {
        var _a = _G.scratch[_i];
        var _nr = npc_get(_a.aid);
        if (_nr == undefined || _nr.dead || !crime_is_guard(_nr)) continue;
        if (_M == undefined || _a.tier != ActorTier.ACTIVE || ai_los(_M, _a.pos_x, _a.pos_y, _h.pos_x, _h.pos_y)) return true;
    }
    return false;
}

/// @function crime_update(play)
/// @description obj_game Step (after dlg_bark_update). Runs at law.step_hz (10 Hz) while the game plays: files due reports,
///              couriers, trespass checks, the warning and arrest countdowns, the stage of every town with a record.
function crime_update(_play) {
    var _G = global.__crime;
    if (_G == undefined || !_play) return;
    _G.frame += 1;
    if (_G.frame mod _G.every != 0) return;
    var _dt = _G.every * DT;
    var _now = clock_total();
    crime_reports_resolve(_now);
    crime__couriers_arrive(_now);
    for (var _i = 0; _i < array_length(_G.tlist); _i++) crime__refresh_stage(_G.tlist[_i].id, _G.tlist[_i].s, _now);
    var _h = actor_player_hero();
    if (_h == undefined || !_h.alive || _G.jail.active || _G.arrest_open) return;
    var _T = crime_town_at(_h.pos_x, _h.pos_y, _h.map_id);
    _G.hero_town = (_T == undefined) ? "" : _T.id;
    crime_hunters_update(_h, _now);
    if (_T == undefined) { crime_seen__set(CrimeConceal.HIDDEN); return; }
    var _S = crime_town(_T.id);
    var _cult = crime_culture(_T);
    if (_cult.mode == "lawless") return;
    // trespass: the hero inside a restricted plot
    var _in = crime__restricted_at(_T, _h) >= 0;
    if (_in && _S.warn == undefined && _now - _S.tres_at >= 5) {
        _S.tres_at = _now;
        crime_commit("trespass", 0, 0, _h.pos_x, _h.pos_y, _h.map_id, {});
    }
    // minions in town: an active minion is a crime after a warning (stored minions are hidden; lawless camps have no law)
    if (legion_active_count() > 0 && _S.warn == undefined && _now - _S.sum_at >= 5) {
        _S.sum_at = _now;
        crime_commit("summoning_in_town", 0, 0, _h.pos_x, _h.pos_y, _h.map_id, { minions_attack: _G.minatk_until >= _now });
    }
    crime_seen_update(_h, _T, _S, _dt, _now);
    if (_S.warn != undefined) {
        if (!crime__offending(_T, _h, _S.warn.type)) {
            _S.warn = undefined;                                  // they left: no bounty
            evt_emit("guard_warn_cleared", { town_id: _T.id });
        } else {
            _S.warn.left -= _dt;
            if (_S.warn.left <= 0) {                              // ignored: the crime is registered and the guards act
                var _w = _S.warn;
                _S.warn = undefined;
                crime__witnessed_effects(_T, _w.row, false);
                crime__register(_T, _w.row, _w.ctx);
                _S.heat = max(_S.heat, _G.heat_act);
            }
        }
    }
    crime__refresh_stage(_T.id, _S, _now);
    if (_S.stage == CrimeStage.ARREST) {
        if (crime__guard_sees(_h, _T)) {
            if (_S.arrest_left < 0) { _S.arrest_left = _G.arrest_s; ui_toast(T("law.arrest"), "bad"); }
            else {
                _S.arrest_left -= _dt;
                if (_S.arrest_left <= 0) crime_arrest(_T.id, "surrender");
            }
        } else _S.arrest_left = -1;
    } else if (_S.stage == CrimeStage.ATTACK && !_S.seen) {
        _S.seen = true;
        ui_toast(T("law.attack"), "bad");
    } else if (_S.stage != CrimeStage.ATTACK) _S.seen = false;
}

// =====================================================================================
// Arrest and jail
// =====================================================================================

/// @function crime_arrest(town_id, [how])
/// @description Takes the hero in: the three-way choice (pay the fine, serve the time, resist). Refused without a bounty.
/// @returns {Bool}
function crime_arrest(_town, _how = "surrender") {
    var _G = global.__crime;
    if (_G.arrest_open || _G.jail.active) return false;
    var _S = crime_town(_town);
    if (_S.bounty < 1) return false;
    _G.arrest_open = true;
    _G.arrest_town = _town;
    _G.stats.arrests += 1;
    _S.arrest_left = -1;
    _S.attack_until = -1;
    _S.warn = undefined;
    var _h = actor_player_hero();
    if (_h != undefined) { actor_set_invuln(_h, 3600); ai_release_target(_h.aid); }
    evt_emit("arrested", { town_id: _town, bounty: crime_bounty(_town), how: _how });
    var _b = crime_bounty(_town);
    ui_modal_open(T("law.jail_title"), T("law.jail_text", [_b, string_format(crime_jail_days(_b), 1, 1)]),
        [T("law.jail_pay"), T("law.jail_serve"), T("law.jail_resist")], crime__arrest_choice);
    return true;
}

function crime__arrest_choice(_i) {
    var _G = global.__crime;
    var _town = _G.arrest_town;
    _G.arrest_open = false;
    var _h = actor_player_hero();
    if (_h != undefined) actor_set_invuln(_h, 2);
    var _ok = true;
    if (_i == 0) _ok = crime_jail_pay(_town);
    else if (_i == 1) _ok = crime_jail_serve(_town);
    else { crime_resist(_town); return; }
    if (!_ok) {
        ui_toast(T("law.jail_poor", [crime_bounty(_town)]), "bad");
        crime_arrest(_town, "retry");
    }
}

/// @function crime_resist(town_id)
/// @description The hero refuses (or a guard was struck): every guard of the town attacks on sight for 30 game minutes.
function crime_resist(_town) {
    var _S = crime_town(_town);
    _S.attack_until = clock_total() + 30;
    _S.arrest_left = -1;
    crime_hunters_resisted();
    crime__refresh_stage(_town, _S, clock_total());
    ui_toast(T("law.attack"), "bad");
}

/// Bounty and heat to zero, no pending report of this town survives.
function crime__clear(_town) {
    var _G = global.__crime;
    var _S = crime_town(_town);
    _S.bounty = 0; _S.heat = 0; _S.sent = 0;
    _S.warn = undefined; _S.arrest_left = -1; _S.attack_until = -1;
    for (var _i = array_length(_G.reports) - 1; _i >= 0; _i--) if (_G.reports[_i].town == _town) array_delete(_G.reports, _i, 1);
    crime__refresh_stage(_town, _S, clock_total());
    crime__emit_bounty(_town, _S);
}

/// @function crime_jail_pay(town_id)
/// @description Pays the fine (= the bounty); Commoners standing -5. No evidence is taken.
/// @returns {Bool} False when the hero cannot pay (nothing happens)
function crime_jail_pay(_town) {
    var _G = global.__crime;
    var _b = crime_bounty(_town);
    if (!econ_spend(_b, "fine")) return false;
    crime__clear(_town);
    rep_standing_add("commoners", _G.j_fine_rep);
    var _T = town_get(_town);
    evt_emit("released", { town_id: _town, how: "fine" });
    if (_T != undefined) ui_toast(T("law.cleared", [T(_T.name_key)]), "good");
    return true;
}

/// @function crime_jail_spot(town)
/// @description The tile the hero is held at: the door of the town's barracks / guard post / watchtower, else the town centre.
/// @returns {Struct} {x, y} in tiles
function crime_jail_spot(_T) {
    var _G = global.__crime;
    for (var _k = 0; _k < array_length(_G.jail_plots); _k++) {
        for (var _i = 0; _i < array_length(_T.plots); _i++) {
            var _P = _T.plots[_i];
            if (_P.def.type != _G.jail_plots[_k] || _P.state != PlotState.BUILT) continue;
            if (is_array(_P.def.door)) return { x: _P.def.door[0], y: _P.def.door[1] };
            return { x: _P.def.pos[0] + (_P.def.w div 2), y: _P.def.pos[1] + _P.def.h };
        }
    }
    return { x: _T.plan.centre[0], y: _T.plan.centre[1] };
}

/// @function crime_confiscate(town_id)
/// @description Stolen items (stack meta `stolen`) and items tagged `illegal` go to the town's evidence chest.
/// @returns {Real} Units taken
function crime_confiscate(_town) {
    var _G = global.__crime;
    var _c = inv_backpack();
    var _ev = _G.evidence[$ _town] ?? [];
    var _taken = 0;
    for (var _i = 0; _i < _c.capacity; _i++) {
        var _s = _c.slots[_i];
        if (_s == undefined) continue;
        var _d = item_def(_s.def_id);
        var _illegal = ((_s.meta[$ "stolen"] ?? false) == true) || (_d != undefined && array_contains(data_get(_d, "tags", []), "illegal"));
        if (!_illegal) continue;
        array_push(_ev, { def: _s.def_id, n: _s.count });
        _taken += _s.count;
        inv_take_slot(_c, _i);
    }
    if (_taken > 0) { _G.evidence[$ _town] = _ev; ui_toast(T("law.evidence", [_taken]), "warn"); }
    return _taken;
}

/// @function crime_jail_serve(town_id)
/// @description Serves clamp(bounty / 100, 1, 7) game days: evidence is confiscated, the hero is held at the jail door while the
///              Step 45 catch-up passes the time, then the bounty is cleared (`crime__on_catchup_done`).
/// @returns {Bool} False when time is already passing
function crime_jail_serve(_town) {
    var _G = global.__crime;
    var _T = town_get(_town);
    var _b = crime_bounty(_town);
    var _minutes = floor(crime_jail_days(_b) * CRIME_DAY);
    if (_T == undefined || !sim_catch_up(_minutes, "jail")) return false;
    crime_confiscate(_town);
    var _spot = crime_jail_spot(_T);
    world_teleport(_spot.x, _spot.y);
    _G.jail = { active: true, town: _town, ends: clock_total() + _minutes, bounty: _b, minutes: _minutes };
    _G.stats.jailed += 1;
    evt_emit("jailed", { town_id: _town, days: _minutes / CRIME_DAY, bounty: _b });
    return true;
}

function crime__on_catchup_done(_pl) {
    var _G = global.__crime;
    if (_G != undefined && _G.jail.active) crime__release(true);
}

/// The term is over: bounty cleared, the hero stands free at the door.
function crime__release(_announce) {
    var _G = global.__crime;
    var _town = _G.jail.town;
    _G.jail.active = false;
    if (_town != "" && town_get(_town) != undefined) crime__clear(_town);
    evt_emit("released", { town_id: _town, how: "served" });
    var _h = actor_player_hero();
    if (_h != undefined) actor_set_invuln(_h, 3);
    if (_announce && _town != "") ui_toast(T("law.released", [T(town_get(_town).name_key)]), "good");
}

/// @function crime_jail_escape()
/// @description The jailer's key is a lockpick stub (TODO(step-58)): the console `jail escape` calls it. Ends the term early:
///              +30 heat and +100 bounty, the guards act.
/// @returns {Bool}
function crime_jail_escape() {
    var _G = global.__crime;
    if (!_G.jail.active) return false;
    var _town = _G.jail.town;
    _G.jail.active = false;
    sim_catch_up_cancel();
    var _S = crime_town(_town);
    _S.bounty += _G.j_esc_bounty;
    _S.heat = min(_G.heat_max, _S.heat + _G.j_esc_heat);
    crime__refresh_stage(_town, _S, clock_total());
    crime__emit_bounty(_town, _S);
    evt_emit("released", { town_id: _town, how: "escaped" });
    var _T = town_get(_town);
    if (_T != undefined) ui_toast(T("law.escaped", [T(_T.name_key)]), "warn");
    return true;
}

/// A guard struck the hero down while the bounty is under 1,000: arrest, not death (the Step 37 death intercept hook).
function crime__death_intercept() {
    var _G = global.__crime;
    var _h = actor_player_hero();
    if (_G == undefined || _h == undefined || _G.jail.active || _h.cb == undefined) return false;
    var _src = npc_get(_h.cb.last_aid);
    if (_src == undefined || _src.town == "" || !crime_is_guard(_src)) return false;
    var _S = _G.towns[$ _src.town];
    if (_S == undefined || _S.stage != CrimeStage.ATTACK || _S.bounty < 1 || _S.bounty >= _G.knock_limit) return false;
    if (!combat_revive()) return false;
    stats_damage(_h, actor_get_hp_max(_h) * 0.9);
    return crime_arrest(_src.town, "knocked down") || true;
}
