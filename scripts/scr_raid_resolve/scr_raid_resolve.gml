// scr_raid_resolve (IDE folder Society) — Step 53 part A: the abstract resolution of a raid. The outcome table (raids.outcome_table)
// is the `siege` action's resolver and the one documented exception to Step 45's fight resolver (walls, gates, civilians and plots are
// involved). r = attackers / defence, both from the Step 47 / 48 power ratings. Every value is drawn inside its band from hash(raid id).
// Consequences: casualties through Step 48's npc_apply_casualty (cause `raid`), plots (Step 43 states), loot to the source stash,
// prosperity modifier, blockade / rebuild demand (Step 50 events), Chronicle, survivors' memories (Step 49), "reinforce guards".
// Docs: docs/systems/threats.md.

#macro RAID_PLOT_SKIP ["well", "lamp", "banner", "field", "graveyard", "grove"]

function raid__u(_rid, _k) { return rng_hash01(rng_hash(_rid, 7, RAID_SALT), _k, RAID_SALT + 1); }

/// @function raid_outcome_row(r)
/// @description Pure: the row of the outcome table for a ratio (r < 0.5 repelled, < 0.9 narrow, < 1.3 contested, else sacked).
/// @returns {Real} Row index
function raid_outcome_row(_r) {
    var _t = global.__threats.table;
    for (var _i = 0; _i < array_length(_t) - 1; _i++) if (_r < _t[_i].max_r) return _i;
    return array_length(_t) - 1;
}

/// @function raid_outcome_draw(raid_id, r)
/// @description Pure: every value of the row drawn inside its band by a hash of the raid id (indices fixed: raiders 0, defenders 1,
///              plots 2, burnt 3, civilians 4, loot 5, severity 6).
/// @returns {Struct} {row, id, raiders_lost, defenders_lost, plots, burnt, civilians, loot, severity} (fractions 0..1, counts)
function raid_outcome_draw(_rid, _r) {
    var _i = raid_outcome_row(_r);
    var _w = global.__threats.table[_i];
    var _plots = _w.plots[0] + floor(raid__u(_rid, 2) * (_w.plots[1] - _w.plots[0] + 1));
    _plots = min(_plots, _w.plots[1]);
    var _burnt = _w.burnt[0] + floor(raid__u(_rid, 3) * (_w.burnt[1] - _w.burnt[0] + 1));
    _burnt = min(_burnt, _w.burnt[1], _plots);
    return { row: _i, id: _w.id,
             raiders_lost: lerp(_w.raiders_lost[0], _w.raiders_lost[1], raid__u(_rid, 0)),
             defenders_lost: lerp(_w.defenders_lost[0], _w.defenders_lost[1], raid__u(_rid, 1)),
             plots: _plots, burnt: _burnt,
             civilians: lerp(_w.civilians[0], _w.civilians[1], raid__u(_rid, 4)),
             loot: lerp(_w.loot[0], _w.loot[1], raid__u(_rid, 5)),
             severity: lerp(_w.severity[0], _w.severity[1], raid__u(_rid, 6)) };
}

/// A spot near the town centre for the corpse of someone who fell in the raid (deterministic, +-6 tiles).
function raid__spot(_T, _rid, _k) {
    var _cx = _T.plan.centre[0] * TILE + 8, _cy = _T.plan.centre[1] * TILE + 8;
    return [_cx + floor((rng_hash01(rng_hash(_rid, _k, RAID_SALT + 5), 0, RAID_SALT) - 0.5) * 12 * TILE),
            _cy + floor((rng_hash01(rng_hash(_rid, _k, RAID_SALT + 5), 1, RAID_SALT) - 0.5) * 12 * TILE)];
}

/// Applies casualties to the first `count` people of a list; returns {dead, downed}.
function raid__kill(_list, _count, _T, _rid, _salt) {
    var _out = { dead: 0, downed: 0 };
    for (var _i = 0; _i < min(_count, array_length(_list)); _i++) {
        var _n = _list[_i];
        var _at = raid__spot(_T, _rid, _salt + _i);
        if (npc_apply_casualty(_n.npc_id, "raid", -1, { abstract: true, px: _at[0], py: _at[1], map_id: WMAPS_OVERWORLD })) _out.dead += 1;
        else _out.downed += 1;
    }
    return _out;
}

/// Residents who are not defenders (generic people first, then by a hash of the raid and the person).
function raid__civilians(_T, _rid) {
    var _out = [];
    var _L = npc_town_list(_T.id);
    for (var _i = 0; _i < array_length(_L); _i++) {
        var _n = _L[_i];
        if (_n.dead) continue;
        var _J = global.__npc.job_by[$ _n.job];
        var _C = global.__npc.class_by[$ _n.cls];
        if ((_J != undefined && _J.guard) || (_C != undefined && _C.mode == "adventurer")) continue;
        array_push(_out, { npc: _n, k: _n.tier * 2 + rng_hash01(rng_hash(_rid, _n.npc_id, RAID_SALT + 6), 0, RAID_SALT) });
    }
    array_sort(_out, function(_a, _b) { return sign(_a.k - _b.k); });
    var _res = [];
    for (var _j = 0; _j < array_length(_out); _j++) array_push(_res, _out[_j].npc);
    return _res;
}

/// Plots a raid may hit: standing, not pinned, not scenery; in hash order.
function raid__plot_order(_T, _rid) {
    var _keys = [];
    for (var _i = 0; _i < array_length(_T.plots); _i++) {
        var _P = _T.plots[_i];
        if (_P.def.pinned || _P.state != PlotState.BUILT || array_contains(RAID_PLOT_SKIP, _P.def.type)) continue;
        array_push(_keys, { i: _i, k: rng_hash01(rng_hash(_rid, _i, RAID_SALT + 7), 0, RAID_SALT) });
    }
    array_sort(_keys, function(_a, _b) { return (_a.k != _b.k) ? sign(_a.k - _b.k) : sign(_a.i - _b.i); });
    return _keys;
}

/// Plots to damaged / burnt / ruined; returns {damaged, burnt, ruined}.
function raid__hit_plots(_T, _rid, _row) {
    var _out = { damaged: 0, burnt: 0, ruined: 0 };
    var _order = raid__plot_order(_T, _rid);
    var _n = min(_row.plots, array_length(_order));
    var _burn = min(_row.burnt, _n);
    var _ruin = (_row.id == "sacked") ? floor((_n - _burn) * data_bal("raids.consequence.ruin_share", 0.34)) : 0;
    var _day = clock_day_index();
    for (var _k = 0; _k < _n; _k++) {
        var _ix = _order[_k].i;
        var _st = (_k < _burn) ? PlotState.BURNT : ((_k < _burn + _ruin) ? PlotState.RUINED : PlotState.DAMAGED);
        if (!town_set_plot(_T, _ix, _st, 0)) continue;
        if (_st == PlotState.BURNT) { _out.burnt += 1; array_push(global.__threats.burnt, { town: _T.id, plot: _T.plots[_ix].def.id, day: _day }); }
        else if (_st == PlotState.RUINED) _out.ruined += 1;
        else _out.damaged += 1;
    }
    return _out;
}

/// Loot: a share of the treasury (leaves circulation: a ledger sink) and of every good in the stockpile. Returns the value in crowns.
function raid__loot(_T, _frac) {
    var _value = 0;
    if (_frac <= 0) return 0;
    var _tre = floor(max(0, _T.treasury) * _frac);
    _T.treasury -= _tre;
    econ_ledger_post("sink", "raid_loot", _tre);
    _value += _tre;
    if (econ_town(_T.id) != undefined) {
        for (var _g = 0; _g < econ_good_count(); _g++) {
            var _id = econ_good(_g).id;
            var _have = econ_stock(_T.id, _id);
            var _take = floor(_have * _frac);
            if (_take <= 0) continue;
            _value += _take * econ_price(_T.id, _id);
            econ_stock_set(_T.id, _id, _have - _take);
        }
    }
    return floor(_value);
}

/// @function raid_observed_ratio(r0, n0, n, defenders_dead, defenders_at_start)
/// @description Pure: the ratio a fought raid is judged by: r0 x (share of raiders left) / (share of defenders left), kept in 0.2..2.5
///              (wiped out: repelled; every defender down and the raiders intact: sacked).
/// @returns {Real}
function raid_observed_ratio(_r0, _n0, _n, _dd, _dn) {
    var _lr = (_n0 - _n) / max(1, _n0);
    var _ld = _dd / max(1, _dn);
    return clamp(_r0 * (1 - _lr) / max(0.05, 1 - _ld), 0.2, 2.5);
}

/// @function raid_resolve(raid_id, [observed])
/// @description The siege ends: the table decides. Idempotent (a second call does nothing). A raid whose town is gone is called off.
///              observed (a detailed raid that was fought): r comes from what happened (raiders lost against defenders lost); the
///              raiders and defenders who fell already died for real, so only plots, civilians, loot and the rest follow the table.
///              An abstract resolution after a detailed stretch counts the defenders who already died (R.dd).
/// @returns {Struct|Undefined} The result {id, src, town, outcome, r, raiders_lost, def_dead, def_downed, civ_dead, plots, burnt, ruined, damaged, loot, severity}
function raid_resolve(_rid, _observed = false) {
    var _G = global.__threats;
    var _R = raid_get(_rid);
    if (_R == undefined || _R.phase == RaidPhase.DONE) return undefined;
    if (_R.detail) raid_detail_end(_R, "resolved");
    else if (array_length(_R.bodies) > 0) raid__march_clear(_R);
    _R.phase = RaidPhase.DONE;
    var _now = clock_total();
    var _day = clock_day_index();
    var _T = town_get(_R.town);
    var _S = raid_source(_R.src);
    var _res = { id: _rid, src: _R.src, town: _R.town, day: _day, outcome: "called_off", r: 0, a: 0, d: 0, raiders_lost: 0, def_dead: 0, def_downed: 0, civ_dead: 0,
                 plots: 0, burnt: 0, ruined: 0, damaged: 0, loot: 0, severity: 0 };
    if (_T != undefined && _S != undefined) {
        var _share = _R.n / max(1, _R.n0);
        var _A = _R.power * _share;
        var _def = raid_defence(_T);
        var _r = _A / max(0.0001, _def.total);
        if (_observed) {
            _r = raid_observed_ratio(_R.r, _R.n0, _R.n, _R.dd, _R.dn);
        }
        var _row = raid_outcome_draw(_rid, _r);
        _res.outcome = _row.id; _res.r = _r; _res.a = _A; _res.d = _def.total; _res.severity = _row.severity;
        // raiders
        var _lost = _observed ? 0 : min(_R.n, round(_row.raiders_lost * _R.n));
        _res.raiders_lost = _lost + (_observed ? (_R.n0 - _R.n) : 0);
        _R.n -= _lost;
        _S.power = max(0, _S.power - _R.power * (_R.n0 - _R.n) / max(1, _R.n0));
        _S.lost += _res.raiders_lost;
        // defenders: the weakest fall first; the rest are wounded after a hard fight
        var _dn = [];
        for (var _q = 0; _q < array_length(_def.list); _q++) array_push(_dn, _def.list[_q].npc);
        var _want_dead = _observed ? 0 : max(0, round(_row.defenders_lost * (array_length(_dn) + _R.dd)) - _R.dd);
        var _kd = raid__kill(_dn, _want_dead, _T, _rid, 0);
        _res.def_dead = _kd.dead + _R.dd; _res.def_downed = _kd.downed;
        if (_row.row >= 1) {
            var _wound = data_bal("raids.consequence.wound_defenders", 0.2);
            for (var _w = 0; _w < array_length(_def.list); _w++) {
                var _n = _def.list[_w].npc;
                if (_n.dead) continue;
                var _ag = sim_agent(_n.npc_id);
                if (_ag != undefined && !_ag.body) sim_agent_set_hpf(_ag, max(0.05, sim_agent_hpf(_ag, _now) * (1 - _wound)), _now);
            }
        }
        // civilians
        if (_row.civilians > 0) {
            var _civ = raid__civilians(_T, _rid);
            _res.civ_dead = raid__kill(_civ, max(0, round(_row.civilians * (array_length(_civ) + _R.cd)) - _R.cd), _T, _rid, 100).dead + _R.cd;
        }
        // plots, loot
        if (_row.plots > 0) {
            var _hp = raid__hit_plots(_T, _rid, _row);
            _res.damaged = _hp.damaged; _res.burnt = _hp.burnt; _res.ruined = _hp.ruined; _res.plots = _hp.damaged + _hp.burnt + _hp.ruined;
            town_build_scan(_T);
        }
        _res.loot = raid__loot(_T, _row.loot);
        _S.stash += _res.loot;
        _S.power = min(_S.power0 * _G.s_cap, _S.power + _G.s_loot * _res.loot);
        raid__consequences(_T, _S, _R, _res, _row);
    } else if (_S != undefined) {
        raid__log("raid #" + string(_rid) + " called off: the town is gone");
    }
    raid__finish(_R, _S, _T, _res);
    return _res;
}

/// Prosperity, economy, defence request, Chronicle, memories.
function raid__consequences(_T, _S, _R, _res, _row) {
    var _day = clock_day_index();
    var _mod = data_bal("raids.consequence.prosperity_base", 5) + data_bal("raids.consequence.prosperity_severity", 25) * _res.severity;
    town_mod_add(_T.id, "raid", -_mod, data_bal("raids.consequence.mod_days", 30), 1);
    if (_res.plots > 0) {
        econ_event_start("rebuild_demand", _T.id, "timber");
        if (_row.id == "sacked") econ_event_start("rebuild_demand", _T.id, "tools");
    }
    if (_row.id == "sacked") econ_event_start("blockade", _T.id, "food");
    if (_res.def_dead > 0 || _row.row >= 1) {
        _T.flags[$ "reinforce_until"] = _day + data_bal("raids.consequence.reinforce_days", 20);
        town_log(_T, "raid: reinforce the guards");
    }
    town_log(_T, "raid " + _row.id + ": " + string(_res.def_dead + _res.civ_dead) + " dead, " + string(_res.plots) + " buildings hit, " + string(_res.loot) + " crowns taken");
    raid__hero_part(_T, _R, _res);
    var _args = (_row.row == 0) ? [T(_T.name_key), T(_S.row.name_key)] : [T(_T.name_key), T(_S.row.name_key), _res.def_dead + _res.civ_dead, _res.plots, _res.loot];
    var _sig = [0.25, 0.3, 0.55, 0.85];
    chron_add("raid", chron_region_of(_T), _T.id, "chron.raid." + _row.id, _args, _sig[min(_row.row, 3)], []);
    if (_row.row >= 1 || _res.def_dead > 0) {
        var _rad = data_bal("raids.consequence.survivor_radius_tiles", 20) * TILE;
        npc_witness("raid_survived", -_R.id, _T.plan.centre[0] * TILE + 8, _T.plan.centre[1] * TILE + 8, WMAPS_OVERWORLD, _rad, { chron: false, sig: 0.4 + 0.5 * _res.severity });
    }
}

/// The banner leaves, the all-clear: flags, alarm, threat level, source cooldown, history, events.
function raid__finish(_R, _S, _T, _res) {
    var _G = global.__threats;
    var _day = clock_day_index();
    sim_agent_remove(_R.banner, false);
    var _ix = array_get_index(_G.raids, _R);
    if (_ix >= 0) array_delete(_G.raids, _ix, 1);
    if (_S != undefined) {
        _S.active = -1;
        _S.cool_until = _day + _S.row.raid_cooldown_days;
        if (_S.type == "monster_pressure") { _S.pressure = _G.p_after; _S.power = _S.power0 * _S.pressure / 100; }
    }
    var _was_alarm = (_G.alarm[$ _R.town] == true);
    if (variable_struct_exists(_G.under, _R.town) && _G.under[$ _R.town] == _R.id) variable_struct_remove(_G.under, _R.town);
    if (variable_struct_exists(_G.alarm, _R.town)) variable_struct_remove(_G.alarm, _R.town);
    if (_T != undefined) _T.flags[$ "under_raid"] = false;
    if (_R.warned) npc_goal_threat_set(_R.town, 0);
    if (_was_alarm) { evt_emit("town_alarm_changed", { town_id: _R.town, active: false }); raid_evac_end(_R.town, clock_total()); }
    raid_toast(T("raid.toast." + _res.outcome, [(_T == undefined) ? _R.town : T(_T.name_key)]), (_res.outcome == "repelled" || _res.outcome == "narrow") ? "good" : "bad");
    _G.stats.resolved += 1;
    _G.stats.by[$ _res.outcome] = (_G.stats.by[$ _res.outcome] ?? 0) + 1;
    _G.stats.dead_def += _res.def_dead; _G.stats.dead_civ += _res.civ_dead; _G.stats.lost_raiders += _res.raiders_lost;
    _G.stats.loot += _res.loot; _G.stats.plots += _res.plots; _G.stats.burnt += _res.burnt;
    array_push(_G.hist, _res);
    while (array_length(_G.hist) > 20) array_delete(_G.hist, 0, 1);
    raid__log("resolve #" + string(_R.id) + " " + _R.town + ": " + _res.outcome + " (r " + string_format(_res.r, 1, 2) + "), raiders -" + string(_res.raiders_lost) + ", defenders -"
        + string(_res.def_dead) + ", civilians -" + string(_res.civ_dead) + ", plots " + string(_res.plots) + " (burnt " + string(_res.burnt) + "), loot " + string(_res.loot));
    evt_emit("raid_resolved", { raid_id: _R.id, town_id: _R.town, outcome: _res.outcome,
        casualties: { raiders: _res.raiders_lost, defenders: _res.def_dead, civilians: _res.civ_dead },
        damage: { plots: _res.plots, burnt: _res.burnt, ruined: _res.ruined, loot: _res.loot } });
}

/// @function raid_call_off(raid_id)
/// @description The raiders turned back before the town (half of them fell on the road): no siege, no damage to the town. Idempotent.
/// @returns {Struct|Undefined} The result (outcome "called_off")
function raid_call_off(_rid) {
    var _R = raid_get(_rid);
    if (_R == undefined || _R.phase == RaidPhase.DONE) return undefined;
    if (_R.detail) raid_detail_end(_R, "resolved");
    else if (array_length(_R.bodies) > 0) raid__march_clear(_R);
    _R.phase = RaidPhase.DONE;
    var _S = raid_source(_R.src);
    var _lost = max(0, _R.n0 - _R.n);
    var _res = { id: _rid, src: _R.src, town: _R.town, day: clock_day_index(), outcome: "called_off", r: 0, a: 0, d: 0, raiders_lost: _lost, def_dead: 0, def_downed: 0,
                 civ_dead: 0, plots: 0, burnt: 0, ruined: 0, damaged: 0, loot: 0, severity: 0 };
    if (_S != undefined) { _S.power = max(0, _S.power - _R.power * _lost / max(1, _R.n0)); _S.lost += _lost; }
    raid__finish(_R, _S, town_get(_R.town), _res);
    return _res;
}
