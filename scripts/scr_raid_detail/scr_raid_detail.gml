// scr_raid_detail (IDE folder Society) — Step 53 part B: the raid you can see. When the hero is within `raids.detail.near_tiles` of a town
// whose raid is at the walls, up to 30 raiders get bodies (the rest wait as reserves), march on the gate, breach, fight the guards, grab
// loot and retreat when morale breaks (half of them down or the leader dead). Evacuation (non-combat people to the shelter plots when the
// alarm rings, back 10 minutes after the all-clear), the hero's part (defend or side with the raiders) and the tallies that keep the
// abstract and the detailed raid in step. One tally per raid: R.n (alive, bodies + reserves) and R.comp[i].n per role; bodies are only
// pictures of it. Leaving demotes with the counts exact. Docs: docs/systems/threats.md. Public prefix `raid_`, helpers `raid__*`.
// Gates are openings with posts (Step 43), not doors: "closed gates" are the x1.1 of the defence and the breach time below, not a body.

/// Detailed phases: the raiders hold at the gate until it is breached, fight, grab loot, retreat.
enum RaidDState { BREACH, FIGHT, LOOT, RETREAT }

#macro RAID_HZ_FRAMES 15           // the detailed state machine runs at 4 Hz

/// @function raid_detail_init()
/// @description Called by raid_init: listeners and the detailed-raid state.
function raid_detail_init() {
    var _G = global.__threats;
    _G.frame = 0;
    _G.bodymap = {};                // aid -> {rid, ci}
    _G.bodydead = {};               // aid -> {rid, ci} (a few seconds: the order of actor_died / actor_killed is not fixed)
    _G.evac = {};                   // town -> {alarm, until, shel {npc id: true}, cap}
    _G.kick = [];                   // npc ids whose action is restarted, a few a frame
    _G.kick_i = 0;
    _G.d = {
        near: data_bal("raids.detail.near_tiles", 70), far: data_bal("raids.detail.far_tiles", 80), dwell: data_bal("raids.detail.dwell_s", 8),
        breach: data_bal("raids.detail.breach_s", { none: 2, palisade: 8, stone: 14 }), fight: data_bal("raids.detail.fight_s", 75),
        loot: data_bal("raids.detail.loot_s", 20), retreat: data_bal("raids.detail.retreat_s", 25), max_s: data_bal("raids.detail.max_s", 240),
        per_tick: max(1, data_bal("raids.detail.spawn_per_tick", 2)), cap: clamp(floor(data_bal("raids.detail_cap", 30)), 1, 60),
        morale: clamp(data_bal("raids.morale", 0.5), 0.1, 1), ranged: data_bal("raids.detail.ranged_wall", 1.3),
        ret_min: data_bal("raids.evac.return_min", 10), shel_share: data_bal("raids.evac.shelter_share", 0.25), kicks: max(1, data_bal("raids.evac.kicks_per_frame", 12)),
        h_kills: data_bal("raids.hero.defend_kills", 3), h_deed: data_bal("raids.hero.deed", 4), h_deed_kill: data_bal("raids.hero.deed_per_kill", 2),
        h_deed_cap: data_bal("raids.hero.deed_cap", 20), h_pros: data_bal("raids.hero.prosperity", 8), h_pros_days: data_bal("raids.hero.prosperity_days", 20),
        mview: data_bal("raids.march.view_tiles", 56), mcap: clamp(floor(data_bal("raids.march.cap", 12)), 1, 30), mgap: data_bal("raids.march.gap_px", 22),
        mlead: data_bal("raids.march.lead_px", 40), mside: data_bal("raids.march.side_px", 9),
        h_outlaw: data_bal("raids.hero.outlaw_standing", 10), h_share: data_bal("raids.hero.loot_share", 0.1)
    };
    evt_on("actor_died", THREAT_OWNER, raid__on_body_died);
    evt_on("actor_killed", THREAT_OWNER, raid__on_body_killed);
    evt_on("npc_died", THREAT_OWNER, raid__on_npc_died);
    evt_on("actor_damaged", THREAT_OWNER, raid__on_hit);
    sim_metric_register("raid detailed (seconds)", function() { return global.__threats.stats.detail_s; });
}

/// Fields every raid struct needs (older saves and Part A raids get the defaults).
function raid__detail_defaults(_R) {
    var _d = { detail: false, dstate: RaidDState.BREACH, dt: 0, dtot: 0, d_away: 0, bodies: [], pend: [], res: 0, dd: 0, cd: 0, hk: 0, sided: false, had_leader: false, retreat_at: [0, 0], push_t: 0, spawned: 0, mt: 0, mfar: 0, turned: false, tt: 0 };
    var _k = variable_struct_get_names(_d);
    for (var _i = 0; _i < array_length(_k); _i++) if (!variable_struct_exists(_R, _k[_i])) _R[$ _k[_i]] = _d[$ _k[_i]];
    if (array_length(_R.pend) != array_length(_R.comp)) { _R.pend = array_create(array_length(_R.comp), 0); }
}

// =====================================================================================
// Evacuation (non-combat people to the shelter plots, back after the all-clear)
// =====================================================================================

/// @function raid_evac_begin(town_id)
/// @description The alarm rings: every non-combat resident goes to a shelter plot (the first `capacity` of them, at least 25 % of the town; the rest
///              stay at home), guards walk to their gate and patrol posts. People are sent through a queue, a few each frame.
function raid_evac_begin(_town) {
    var _G = global.__threats;
    var _T = town_get(_town);
    if (_T == undefined || _G.evac[$ _town] != undefined) return;
    var _L = npc_town_list(_town);
    var _non = [];
    for (var _i = 0; _i < array_length(_L); _i++) if (!_L[_i].dead && !raid__is_combat(_L[_i])) array_push(_non, _L[_i].npc_id);
    array_sort(_non, true);
    var _sl = town_slots(_town);
    var _cap = max((_sl == undefined) ? 0 : _sl.shelter, ceil(npc_population(_town) * _G.d.shel_share));
    var _shel = {};
    for (var _k = 0; _k < min(_cap, array_length(_non)); _k++) _shel[$ string(_non[_k])] = true;
    _G.evac[$ _town] = { alarm: true, ends: -1, shel: _shel, cap: _cap, non: array_length(_non) };
    raid__kick_town(_town);
}

/// @function raid_evac_end(town_id, now)
/// @description All-clear: people return 10 game minutes later.
function raid_evac_end(_town, _now) {
    var _E = global.__threats.evac[$ _town];
    if (_E == undefined) return;
    _E.alarm = false;
    _E.ends = _now + global.__threats.d.ret_min;
}

/// Queues every resident of a town to restart their action (a few per frame, in raid_update).
function raid__kick_town(_town) {
    var _G = global.__threats;
    var _L = npc_town_list(_town);
    for (var _i = 0; _i < array_length(_L); _i++) if (!_L[_i].dead) array_push(_G.kick, _L[_i].npc_id);
}

function raid__kick_step() {
    var _G = global.__threats;
    if (_G.kick_i >= array_length(_G.kick)) { if (array_length(_G.kick) > 0) { _G.kick = []; _G.kick_i = 0; } return; }
    var _now = clock_total();
    for (var _c = 0; _c < _G.d.kicks && _G.kick_i < array_length(_G.kick); _c++) {
        var _g = sim_agent(_G.kick[_G.kick_i]);
        _G.kick_i += 1;
        if (_g == undefined || _g.dead || _g.removed || _g.source != "npc") continue;
        sim_action_abort(_g, _now);
        sim__think(_g, _now);
    }
}

/// @function raid__is_combat(npc_record)
/// @returns {Bool} A guard or an adventurer-class resident: they fight, they do not hide
function raid__is_combat(_n) {
    var _J = global.__npc.job_by[$ _n.job];
    var _C = global.__npc.class_by[$ _n.cls];
    return (_J != undefined && _J.guard) || (_C != undefined && _C.mode == "adventurer");
}

/// @function raid_evac_activity(npc_record)
/// @description Step 46 asks here for every decision: "" (no raid), "patrol" (a guard, alarm on), "evacuate" (a shelter plot) or "shelter" (at home).
/// @returns {String}
function raid_evac_activity(_n) {
    if (!variable_global_exists("__threats") || global.__threats == undefined) return "";
    var _E = global.__threats.evac[$ _n.town];
    if (_E == undefined) return "";
    var _J = global.__npc.job_by[$ _n.job];
    if (_J != undefined && _J.guard) return _E.alarm ? "patrol" : "";
    if (raid__is_combat(_n)) return "";
    return (_E.shel[$ string(_n.npc_id)] == true) ? "evacuate" : "shelter";
}

/// @function raid_shelter_door(town, serial)
/// @description A doorstep of a standing shelter plot (chapel, hall, barracks... plot types with room for more than one household).
/// @returns {Array|Undefined} [tile x, tile y]
function raid_shelter_door(_T, _serial) {
    var _doors = [];
    var _types = global.__town.types;
    for (var _i = 0; _i < array_length(_T.plots); _i++) {
        var _P = _T.plots[_i];
        var _ty = _types[$ _P.def.type];
        if (_ty == undefined || _ty.shelter <= 1 || !is_array(_P.def.door)) continue;
        if (_P.state != PlotState.BUILT && _P.state != PlotState.DAMAGED) continue;
        array_push(_doors, [_P.def.door[0], _P.def.door[1] + 1]);
    }
    if (array_length(_doors) == 0) return undefined;
    var _d = _doors[_serial mod array_length(_doors)];
    return [_d[0] - 2 + (_serial mod 5), _d[1] + ((_serial div 5) mod 3)];
}

/// @function raid_evac_stat(town_id)
/// @returns {Struct} {non (non-combat residents), safe (at a shelter or home), shelter (at a shelter plot), cap}
function raid_evac_stat(_town) {
    var _E = global.__threats.evac[$ _town];
    var _L = npc_town_list(_town);
    var _o = { non: 0, safe: 0, shelter: 0, cap: (_E == undefined) ? 0 : _E.cap };
    for (var _i = 0; _i < array_length(_L); _i++) {
        var _n = _L[_i];
        if (_n.dead || raid__is_combat(_n)) continue;
        _o.non += 1;
        if (_n.act == "evacuate") { _o.shelter += 1; _o.safe += 1; }
        else if (_n.act == "shelter") _o.safe += 1;
    }
    return _o;
}

/// Evacuations that finished their return window.
function raid__evac_expire(_now) {
    var _G = global.__threats;
    var _ks = variable_struct_get_names(_G.evac);
    for (var _i = 0; _i < array_length(_ks); _i++) {
        var _E = _G.evac[$ _ks[_i]];
        if (!_E.alarm && _E.ends >= 0 && _now >= _E.ends) {
            variable_struct_remove(_G.evac, _ks[_i]);
            raid__kick_town(_ks[_i]);
        }
    }
}

// =====================================================================================
// Frame update (4 Hz state machine)
// =====================================================================================

/// @function raid_update(play)
/// @description obj_game Step, after sim_update. The kick queue runs while playing; the detailed raids at 4 Hz.
function raid_update(_play) {
    var _G = global.__threats;
    if (_G == undefined) return;
    _G.frame += 1;
    if (!_G.dir.markers_on && (_G.frame mod 60) == 0) raid_markers_register();
    if (!_play) return;
    raid__kick_step();
    if (_G.frame mod RAID_HZ_FRAMES != 0 || array_length(_G.raids) == 0) return;
    var _t0 = get_timer();
    var _hero = actor_player_hero();
    for (var _i = array_length(_G.raids) - 1; _i >= 0; _i--) {
        if (_i >= array_length(_G.raids)) continue;
        raid__detail_tick(_G.raids[_i], _hero);
    }
    var _ms = (get_timer() - _t0) / 1000;
    if (_ms > _G.stats.ms_max) _G.stats.ms_max = _ms;
}

function raid__detail_tick(_R, _hero) {
    var _G = global.__threats;
    var _near = _hero != undefined && _hero.alive && _hero.map_id == WMAPS_OVERWORLD
        && point_distance(_hero.pos_x, _hero.pos_y, _R.gate[0], _R.gate[1]) <= (_R.detail ? _G.d.far : _G.d.near) * TILE;
    if (!_R.detail) {
        if (_R.phase == RaidPhase.SIEGE && _near && _R.n > 0) raid__detail_begin(_R);
        else if (_R.phase == RaidPhase.APPROACH) raid__march_tick(_R, _hero);
        else if (array_length(_R.bodies) > 0) raid__march_clear(_R);
        return;
    }
    _G.stats.detail_s += 0.25;
    _R.dtot += 0.25;
    if (_near) _R.d_away = 0;
    else {
        _R.d_away += 0.25;
        if (_R.d_away >= _G.d.dwell) { raid_detail_end(_R, "hero left"); return; }
    }
    raid__purge(_R);
    var _alive = array_length(_R.bodies);
    // reserves fill the wave up to the cap
    for (var _s = 0; _s < _G.d.per_tick && _R.res > 0 && _alive < _G.d.cap; _s++) if (raid__spawn_body(_R)) _alive += 1; else break;
    _R.dt += 0.25;
    var _lost = (_R.n0 - _R.n) / max(1, _R.n0);
    var _broken = (_lost >= _G.d.morale);                       // half of them down: they run (a dead leader alone does not break them)
    if (_R.dstate != RaidDState.RETREAT) raid__retarget(_R);
    switch (_R.dstate) {
        case RaidDState.BREACH:
            if (_R.dt >= raid__breach_s(_R)) { _R.dstate = RaidDState.FIGHT; _R.dt = 0; raid__push(_R); }
            if (_broken) raid__retreat(_R);
            break;
        case RaidDState.FIGHT:
            if (_broken) { raid__retreat(_R); break; }
            fire_raid_torch(_R);
            _R.push_t += 0.25;
            if (_R.push_t >= 2) { _R.push_t = 0; raid__push(_R); }
            if (_R.dt >= _G.d.fight && _alive > 0) { _R.dstate = RaidDState.LOOT; _R.dt = 0; raid__push(_R); }
            break;
        case RaidDState.LOOT:
            if (_broken || _R.dt >= _G.d.loot) raid__retreat(_R);
            break;
        case RaidDState.RETREAT:
            // they run where the hero can see them and are removed only once out of sight (or after a long time)
            if (_alive == 0 || (_R.dt >= _G.d.retreat && raid__out_of_sight(_R, _hero)) || _R.dt >= _G.d.retreat * 3) { raid_detail_end(_R, "retreat done"); return; }
            break;
    }
    if (_R.dstate != RaidDState.RETREAT && _R.dtot >= _G.d.max_s) raid__retreat(_R);
    if (_R.dstate != RaidDState.RETREAT && _R.n <= 0) raid_detail_end(_R, "no raiders left");
}

function raid__breach_s(_R) {
    var _T = town_get(_R.town);
    return (_T == undefined) ? 2 : (global.__threats.d.breach[$ raid_walls_of(_T)] ?? 2);
}

/// Bodies that died or vanished leave the list.
function raid__purge(_R) {
    for (var _i = array_length(_R.bodies) - 1; _i >= 0; _i--) {
        var _a = actor_get(_R.bodies[_i]);
        if (_a == undefined || !_a.alive) array_delete(_R.bodies, _i, 1);
    }
}

/// The plots the raiders go for: the first three of the hash order (the same order the abstract resolution hits).
function raid__target_points(_R) {
    var _T = town_get(_R.town);
    var _out = [];
    if (_T == undefined) return _out;
    var _o = raid__plot_order(_T, _R.id);
    for (var _i = 0; _i < min(3, array_length(_o)); _i++) {
        var _d = _T.plots[_o[_i].i].def.door;
        if (is_array(_d)) array_push(_out, [_d[0] * TILE + 8, (_d[1] + 1) * TILE + 8]);
    }
    if (array_length(_out) == 0) array_push(_out, [_T.plan.centre[0] * TILE + 8, _T.plan.centre[1] * TILE + 8]);
    return _out;
}

/// Sends every body that is not fighting to a target point (investigate: they engage whatever they meet).
function raid__push(_R) {
    var _pts = raid__target_points(_R);
    for (var _i = 0; _i < array_length(_R.bodies); _i++) {
        var _a = actor_get(_R.bodies[_i]);
        if (_a == undefined) continue;
        var _m = ai_component(_a);
        if (_m == undefined || ai_is_engaged(_m)) continue;
        var _p = _pts[_i mod array_length(_pts)];
        ai_investigate(_a, _p[0], _p[1]);
    }
}

/// Morale broke or the time is up: the raiders walk away (the AI's own RETURN to a point far from the gate).
function raid__retreat(_R) {
    if (_R.dstate == RaidDState.RETREAT) return;
    _R.dstate = RaidDState.RETREAT;
    _R.dt = 0;
    var _ang = point_direction(_R.gate[0], _R.gate[1], _R.from[0], _R.from[1]);
    _R.retreat_at = [_R.gate[0] + lengthdir_x(70 * TILE, _ang), _R.gate[1] + lengthdir_y(70 * TILE, _ang)];
    for (var _i = 0; _i < array_length(_R.bodies); _i++) {
        var _a = actor_get(_R.bodies[_i]);
        if (_a == undefined) continue;
        var _m = ai_component(_a);
        if (_m == undefined) continue;
        _m.home_x = _R.retreat_at[0]; _m.home_y = _R.retreat_at[1]; _m.leash = 99999; _m.initiates = false;
        ai__return(_a, _m);
    }
    raid__log("raid #" + string(_R.id) + " retreats (" + string(_R.n) + " of " + string(_R.n0) + " left)");
}

// =====================================================================================
// Bodies
// =====================================================================================

/// Gives a monster the raid's errand: home at the gate, no leash, no fear of its own.
function raid__arm(_a, _R, _march = false) {
    var _m = ai_component(_a);
    if (_m == undefined) return;
    _m.home_x = _march ? _a.pos_x : _R.gate[0]; _m.home_y = _march ? _a.pos_y : _R.gate[1];
    _m.leash = 99999; _m.initiates = true; _m.never = false; _m.ignore_t = 0;     // fearless / flee_hp stay as the species has them: bandits break, undead do not
    if (!_march) ai_investigate(_a, _R.gate[0], _R.gate[1]);
}

/// @function raid__spawn_body(raid)
/// @description One reserve raider gets a body outside the gate (the leader role first, then the biggest group). False when nothing could be made now.
function raid__spawn_body(_R, _px = undefined, _py = undefined) {
    var _G = global.__threats;
    var _T = town_get(_R.town);
    if (_T == undefined) return false;
    var _ci = -1;
    for (var _i = 0; _i < array_length(_R.comp); _i++) if (_R.pend[_i] > 0 && _R.comp[_i].leader) { _ci = _i; break; }
    if (_ci < 0) for (var _j = 0; _j < array_length(_R.comp); _j++) if (_R.pend[_j] > 0 && (_ci < 0 || _R.pend[_j] > _R.pend[_ci])) _ci = _j;
    if (_ci < 0) { _R.res = 0; return false; }
    var _c = _R.comp[_ci];
    var _out = point_direction(_T.plan.centre[0] * TILE, _T.plan.centre[1] * TILE, _R.gate[0], _R.gate[1]);
    var _k = _R.spawned;
    var _ang = _out + (rng_hash01(rng_hash(_R.id, _k, RAID_SALT + 11), 0, RAID_SALT) - 0.5) * 90;
    var _d = (5 + (_k mod 6)) * TILE;
    var _marching = (_px != undefined);
    var _a = actor_create(_c.def, WMAPS_OVERWORLD, _marching ? _px : _R.gate[0] + lengthdir_x(_d, _ang), _marching ? _py : _R.gate[1] + lengthdir_y(_d, _ang), { transient: true });
    if (_a == undefined) return false;
    spawn_apply_level(_a, _c.lv);
    raid__arm(_a, _R, _marching);
    _G.bodymap[$ string(_a.aid)] = { rid: _R.id, ci: _ci };
    array_push(_R.bodies, _a.aid);
    _R.pend[_ci] -= 1;
    _R.res = max(0, _R.res - 1);
    _R.spawned += 1;
    return true;
}

// =====================================================================================
// The visible march: while the hero is within `raids.march.view_tiles` of the banner, up to `raids.march.cap` raiders walk the road
// behind it as real bodies (two abreast). They are the same raiders as the tally (one tally): kills count, the rest stay abstract. When the
// hero is away they vanish (the counts stay); at the gate the ones on the road take up the siege.
// =====================================================================================

/// Where the banner is on its route, `behind` px back along the road. False unless the banner is marching.
function raid__banner_at(_R, _behind, _out) {
    var _g = sim_agent(_R.banner);
    if (_g == undefined || _g.act == undefined || _g.act.kind != "raid_march") return false;
    var _rt = sim__route_of(_g);
    var _t = clamp((clock_total() - _g.act.start_min) / max(1, _g.act.eta_min - _g.act.start_min), 0, 1);
    sim_path_point(_rt.pts, max(0, _rt.len * _t - _behind), _rt.len, _out);
    return true;
}

/// Raiders still without a body per role = the role's living count minus the bodies in the field.
function raid__pend_sync(_R) {
    var _G = global.__threats;
    for (var _i = 0; _i < array_length(_R.comp); _i++) _R.pend[_i] = max(0, _R.comp[_i].n);
    for (var _b = 0; _b < array_length(_R.bodies); _b++) {
        var _e = _G.bodymap[$ string(_R.bodies[_b])];
        if (_e != undefined && _e.rid == _R.id) _R.pend[_e.ci] = max(0, _R.pend[_e.ci] - 1);
    }
}

/// Removes the raid's bodies without touching its counts.
function raid__march_clear(_R) {
    var _G = global.__threats;
    for (var _i = 0; _i < array_length(_R.bodies); _i++) {
        if (variable_struct_exists(_G.bodymap, string(_R.bodies[_i]))) variable_struct_remove(_G.bodymap, string(_R.bodies[_i]));
        actor_destroy(_R.bodies[_i]);
    }
    _R.bodies = [];
    _R.mfar = 0;
}

/// The road point for column slot `k` (two abreast), `lead` px ahead of its place.
function raid__slot_at(_R, _k, _lead, _out) {
    var _G = global.__threats;
    var _behind = (_k div 2) * _G.d.mgap - _lead;
    var _q = [0, 0], _q2 = [0, 0];
    if (!raid__banner_at(_R, _behind, _q)) return false;
    raid__banner_at(_R, _behind - 24, _q2);
    var _ang = point_direction(_q[0], _q[1], _q2[0], _q2[1]) + 90;
    var _side = ((_k mod 2) == 0 ? -1 : 1) * _G.d.mside;
    _out[@ 0] = _q[0] + lengthdir_x(_side, _ang);
    _out[@ 1] = _q[1] + lengthdir_y(_side, _ang);
    return true;
}

function raid__march_tick(_R, _hero) {
    var _G = global.__threats;
    raid__purge(_R);
    if (_R.turned) { raid__turn_tick(_R, _hero); return; }
    if (_R.n0 >= 2 && (_R.n0 - _R.n) >= _G.d.morale * _R.n0) { raid__turn_back(_R); return; }
    var _p = [0, 0];
    var _on = _hero != undefined && _hero.alive && _hero.map_id == WMAPS_OVERWORLD && raid__banner_at(_R, 0, _p);
    var _near = _on && point_distance(_hero.pos_x, _hero.pos_y, _p[0], _p[1]) <= _G.d.mview * TILE;
    if (!_near) {
        if (array_length(_R.bodies) > 0) {
            _R.mfar += 0.25;
            if (_R.mfar >= _G.d.dwell) raid__march_clear(_R);
        }
        return;
    }
    _R.mfar = 0;
    raid__pend_sync(_R);
    var _want = min(_G.d.mcap, _R.n);
    var _s = [0, 0];
    for (var _i = 0; _i < _G.d.per_tick && array_length(_R.bodies) < _want; _i++) {
        if (!raid__slot_at(_R, array_length(_R.bodies), 0, _s)) break;
        if (!raid__spawn_body(_R, _s[0], _s[1])) break;
    }
    raid__retarget(_R);
    _R.mt += 0.25;
    if (_R.mt < 1) return;
    _R.mt = 0;
    for (var _k = 0; _k < array_length(_R.bodies); _k++) {
        var _a = actor_get(_R.bodies[_k]);
        if (_a == undefined || !raid__slot_at(_R, _k, _G.d.mlead, _s)) continue;
        ai_investigate(_a, _s[0], _s[1]);
    }
}

/// True when no body of the raid is within 80 % of the view distance of the hero.
function raid__out_of_sight(_R, _hero) {
    if (_hero == undefined) return true;
    var _r = global.__threats.d.mview * TILE * 0.8;
    for (var _i = 0; _i < array_length(_R.bodies); _i++) {
        var _a = actor_get(_R.bodies[_i]);
        if (_a != undefined && point_distance(_hero.pos_x, _hero.pos_y, _a.pos_x, _a.pos_y) < _r) return false;
    }
    return true;
}

/// Half of a marching raid is dead: the rest run back along the road (seen), and the raid is called off once they are gone.
function raid__turn_back(_R) {
    _R.turned = true;
    _R.tt = 0;
    var _p = [_R.from[0], _R.from[1]];
    raid__banner_at(_R, 70 * TILE, _p);
    _R.retreat_at = [_p[0], _p[1]];
    for (var _i = 0; _i < array_length(_R.bodies); _i++) {
        var _a = actor_get(_R.bodies[_i]);
        var _m = (_a == undefined) ? undefined : ai_component(_a);
        if (_m == undefined) continue;
        _m.home_x = _p[0]; _m.home_y = _p[1]; _m.leash = 99999; _m.initiates = false;
        ai__return(_a, _m);
    }
    raid__log("raid #" + string(_R.id) + " turns back on the road (" + string(_R.n) + " of " + string(_R.n0) + " left)");
}

function raid__turn_tick(_R, _hero) {
    _R.tt += 0.25;
    if (array_length(_R.bodies) == 0 || (_R.tt >= 20 && raid__out_of_sight(_R, _hero)) || _R.tt >= 75) raid_call_off(_R.id);
}

/// Raiders in a fight look for the better target: the nearest enemy, or the one who just hurt them (not more than once in 1.5 s each).
function raid__retarget(_R) {
    var _G = global.__threats;
    for (var _i = 0; _i < array_length(_R.bodies); _i++) {
        var _a = actor_get(_R.bodies[_i]);
        var _m = (_a == undefined) ? undefined : ai_component(_a);
        if (_m == undefined || _m.state != AiState.CHASE) continue;
        var _e = _G.bodymap[$ string(_a.aid)];
        if (_e == undefined) continue;
        var _dmg = _a.cb.dmg_total;
        var _hit = _dmg > (_e[$ "dmg"] ?? 0);
        _e.dmg = _dmg;
        if (_G.frame - (_e[$ "sw"] ?? -9999) < 90) continue;
        var _cur = actor_get(_m.target);
        var _cd = ai__valid_target(_a, _cur) ? point_distance(_a.pos_x, _a.pos_y, _cur.pos_x, _cur.pos_y) : infinity;
        var _att = _hit ? actor_get(_a.cb.last_aid) : undefined;
        var _t = (_att != undefined && ai__valid_target(_a, _att) && ai__sees(_a, _m, _att)) ? _att : ai__scan(_a, _m);
        if (_t == undefined || _t.aid == _m.target) continue;
        var _td = point_distance(_a.pos_x, _a.pos_y, _t.pos_x, _t.pos_y);
        if (_cd == infinity || _td < _cd * 0.7 || (_t == _att && _td < _cd * 1.5)) { ai_engage(_a, _t); _e.sw = _G.frame; }
    }
}

/// @function raid__detail_begin(raid)
function raid__detail_begin(_R) {
    var _G = global.__threats;
    raid__detail_defaults(_R);
    _R.detail = true;
    _R.dstate = RaidDState.BREACH;
    _R.dt = 0; _R.dtot = 0; _R.d_away = 0; _R.push_t = 0; _R.spawned = 0;
    raid__purge(_R);                            // raiders already walking the road (the visible march) stay and take up the siege
    _R.res = 0;
    _R.had_leader = false;
    raid__pend_sync(_R);
    for (var _i = 0; _i < array_length(_R.comp); _i++) {
        _R.res += _R.pend[_i];
        if (_R.comp[_i].leader && _R.comp[_i].n > 0) _R.had_leader = true;
    }
    _R.spawned = array_length(_R.bodies);
    for (var _b = 0; _b < array_length(_R.bodies); _b++) { var _ba = actor_get(_R.bodies[_b]); if (_ba != undefined) raid__arm(_ba, _R); }
    _G.stats.detailed += 1;
    for (var _s = 0; _s < _G.d.cap; _s++) if (_R.res > 0 && array_length(_R.bodies) < _G.d.cap) { if (!raid__spawn_body(_R)) break; }
    raid__log("raid #" + string(_R.id) + " is detailed: " + string(array_length(_R.bodies)) + " raiders at the gate, " + string(_R.res) + " in reserve");
}

/// @function raid_detail_end(raid, why)
/// @description The bodies go (the tallies stay exact). If the fight was played out (retreat done, wiped out) the raid is resolved from what happened;
///              if the hero merely left, the siege goes on abstractly and ends in 10 minutes.
function raid_detail_end(_R, _why) {
    var _G = global.__threats;
    if (!_R.detail) return;
    var _played = (_why == "retreat done" || _why == "no raiders left" || _why == "resolved");
    for (var _i = 0; _i < array_length(_R.bodies); _i++) {
        if (variable_struct_exists(_G.bodymap, string(_R.bodies[_i]))) variable_struct_remove(_G.bodymap, string(_R.bodies[_i]));
        actor_destroy(_R.bodies[_i]);
    }
    _R.bodies = [];
    _R.res = 0;
    _R.detail = false;
    var _ks = variable_struct_get_names(_G.bodydead);
    for (var _k = 0; _k < array_length(_ks); _k++) if (_G.bodydead[$ _ks[_k]].rid == _R.id) variable_struct_remove(_G.bodydead, _ks[_k]);
    if (_why == "resolved") return;
    if (_played) { raid_resolve(_R.id, true); return; }
    var _now = clock_total();
    _R.siege_end = _now + 10;
    var _g = sim_agent(_R.banner);
    if (_g != undefined) sim_action_set(_g, "siege", { px: _R.gate[0], py: _R.gate[1], dur: 10, rid: _R.id }, _now);
    raid__log("raid #" + string(_R.id) + " goes abstract again (" + _why + "): " + string(_R.n) + " of " + string(_R.n0) + " raiders");
}

// =====================================================================================
// Listeners: tallies, the hero's part
// =====================================================================================

function raid__body_entry(_aid) {
    var _G = global.__threats;
    return _G.bodymap[$ string(_aid)] ?? _G.bodydead[$ string(_aid)];
}

/// A raider's body died: one off the role's tally and the raid's (the one tally), no matter who or what killed it.
function raid__on_body_died(_p) {
    var _G = global.__threats;
    var _e = _G.bodymap[$ string(_p.aid)];
    if (_e == undefined) return;
    variable_struct_remove(_G.bodymap, string(_p.aid));
    _G.bodydead[$ string(_p.aid)] = _e;
    var _R = raid_get(_e.rid);
    if (_R == undefined) return;
    _R.comp[_e.ci].n = max(0, _R.comp[_e.ci].n - 1);
    _R.n = max(0, _R.n - 1);
    _G.stats.body_kills += 1;
}

/// Kill credit: the hero (or a minion) killing a raider is defending the town.
function raid__on_body_killed(_p) {
    var _e = raid__body_entry(_p.victim_id);
    if (_e == undefined) return;
    var _R = raid_get(_e.rid);
    if (_R == undefined) return;
    var _k = _p.credit.kind;
    if (_k == "player" || _k == "minion") _R.hk += 1;
}

/// A defender or a resident died during a detailed siege: it counts against the abstract table afterwards.
function raid__on_npc_died(_p) {
    var _G = global.__threats;
    for (var _i = 0; _i < array_length(_G.raids); _i++) {
        var _R = _G.raids[_i];
        if (_R.town != _p.town_id || _R.phase != RaidPhase.SIEGE || !_R.detail) continue;
        var _n = npc_get(_p.npc_id);
        if (_n != undefined && raid__is_combat(_n)) _R.dd += 1; else _R.cd += 1;
        return;
    }
}

/// The hero hitting a resident of a town under siege sides with the raiders (the law's crimes come from Step 52 on their own).
function raid__on_hit(_p) {
    var _G = global.__threats;
    if (array_length(_G.raids) == 0) return;
    var _h = actor_player_hero();
    if (_h == undefined || _p.attacker_id != _h.aid) return;
    var _n = npc_get(_p.target_id);
    if (_n == undefined) return;
    for (var _i = 0; _i < array_length(_G.raids); _i++) {
        var _R = _G.raids[_i];
        if (_R.town == _n.town && _R.phase == RaidPhase.SIEGE && _R.detail && raid__is_combat(_n)) { _R.sided = true; return; }
    }
}

/// Hero rewards and costs once a raid is over (called by raid__consequences).
function raid__hero_part(_T, _R, _res) {
    var _D = global.__threats.d;
    if (_R.sided && _R.hk < _D.h_kills) {
        rep_standing_add("outlaws", _D.h_outlaw, "raid");
        var _share = floor(_res.loot * _D.h_share);
        if (_share > 0) { econ_add(_share, "raid_share"); hud_feed(T("raid.hero.share", [_share]), "text"); }
        _res.hero = "sided";
    } else if (_R.hk >= 1) {
        var _deed = min(_D.h_deed_cap, _D.h_deed + _D.h_deed_kill * _R.hk);
        rep_deed_add(_T.id, _deed);
        if (_R.hk >= _D.h_kills && (_res.outcome == "repelled" || _res.outcome == "narrow")) town_mod_add(_T.id, "raid_defended", _D.h_pros, _D.h_pros_days, 0);
        hud_feed(T("raid.hero.defended", [T(_T.name_key)]), "text");
        _res.hero = "defended";
    }
}
