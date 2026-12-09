// scr_ai_action (IDE folder AI) — Step 47: carrying out a plan. The same Sim action `npc_act` runs watched and
// unwatched (a body walks and poses, a record only counts time), and one resolver applies the outcome, so the two
// cannot drift apart. Progress is saved in minutes, so meals, sleep and tier changes never restart an action.
// Docs: docs/systems/npc_ai.md. Hunting trips: scr_ai_trip; parties: scr_npc_party.

#macro AIACT_KIND "npc_act"
#macro AIACT_LOST_TILES 6        // a walk that ends further than this from its goal could not get there
#macro AIACT_SALT_ROLL 7
#macro AIACT_WALK "walk_goal"        // activity while walking to a goal action

/// @function ai_action_init()
/// @description After npc_goal_init.
function ai_action_init() {
    sim_action_register(AIACT_KIND, { start: sim_act__stay_begin, position_at: sim_act__stay_pos, resolve: ai_action__resolve });
}

/// @function ai_action_think(agent, record, block, chosen_activity, now)
/// @description Called by npc_life_think: does a goal run this decision?
/// @returns {Bool} True when an action was started; false = the routine carries on
function ai_action_think(_g, _n, _b, _chosen, _now) {
    var _s = _n.goal;
    if (_s != undefined) ai_action__recover(_g, _n, _now);
    if (_s != undefined && _s.dest != "") return ai_escort_think(_g, _n, _now);      // named people too
    if (!npc_goal_plannable(_n)) return false;
    if (_s != undefined && _s.party > 0) {
        var _mine = npc_party_get(_s.party);
        if (_mine == undefined) _s.party = 0;
        else if (_mine.leader != _n.npc_id) return npc_party_follow(_g, _n, _mine, _b, _now);
        else if (_b[2] == "sleep") npc_party_disband(_mine, "night");
    }
    var _forced = _s != undefined && _s.forced;
    // sleep and meals stay unless a goal was forced from the console
    if (_forced ? (_b[2] == "sleep") : (_chosen != _b[2] || !npc_goal_owns(_n, _b[2]))) return false;
    npc_goal_eval(_n, _now, _g.body);
    _s = _n.goal;
    if (_s.g == NPCGOAL_REST || _now < _s.hold) return false;
    if (!_forced && npc_goal_needs_low(_n) != "") return false;
    var _G = global.__npcgoal.by[$ _s.g];
    if (_G == undefined) { npc_goal__set(_n, NPCGOAL_REST, "unknown goal", _now); return false; }
    if (array_length(_s.plan) == 0 && !ai_action_plan(_n, _G, _now, _g.body, _forced)) return false;
    var _A = npc_plan_action(_s.plan[_s.at]);
    if (_A == undefined) { npc_goal_forget(_n); return false; }
    var _facts = npc_goal_facts(_n);
    if (_s.done <= 0 && ((_facts & _A.pre) != _A.pre || (_facts & _A.no) != 0)) {      // stale: the world moved on
        global.__npcgoal.stale += 1;
        npc_goal_forget(_n);
        return false;
    }
    var _outdoor = _A.place == "gate" || _A.place == "post";
    if (!_forced && _outdoor && npc_life__foul(_n.town, _now)) return false;
    var _to = ai_action_place(_n, _A, _now);
    if (ai_trip_is(_A)) {
        if (_s.done <= 0 && _s.zone == "") npc_party_form(_n, _now);       // a new trip: ask others along
        var _party = npc_party_get(_s.party);
        if (_party != undefined && _party.state == NPCPARTY_GATHER && npc_party_gather(_g, _n, _party, _now)) return true;
        if (_s.zone == "") {                       // alone, or the party broke up: a zone for one
            var _pick = ai_trip_pick(ai_trip_zones(_n.town), npc_power(_n), ai_trip_ratio(_n), global.__aitrip.target);
            if (_pick != undefined) _s.zone = _pick.id;
        }
        var _Z = ai_trip_zone(_n.town, _s.zone);
        if (_Z != undefined) { _to = [_Z.tx, _Z.ty]; _s.out = true; }      // else: small game by the gate
    }
    var _px = _g.px, _py = _g.py;
    if (_to != undefined) { _px = floor((_to[0] + 0.5) * TILE); _py = floor((_to[1] + 0.5) * TILE); }
    var _dist = point_distance(_g.px, _g.py, _px, _py);
    var _was = _n.act;
    var _key = floor(_py / TILE) * NPC_TILES + floor(_px / TILE);
    var _walked = _g.last_kind == "travel" && _was == AIACT_WALK && _s.to == _key;     // arrived, or gave up
    if (_walked && _dist > TILE * AIACT_LOST_TILES && ai_npc_recent(_g.aid)) _walked = false;     // a fight cut the walk short
    if (!_walked && _dist > TILE * 1.5) {
        npc_poi_release(_n);
        _n.act = AIACT_WALK;
        _s.to = _key;
        npc_life__staffed(_n, _was);
        sim_action_set(_g, "travel", { x0: _g.px, y0: _g.py, x1: _px, y1: _py }, _now);
        return true;
    }
    if (_walked && _dist > TILE * AIACT_LOST_TILES) {
        npc_goal_fail(_n, "unreachable", _now);
        return false;
    }
    npc_poi_release(_n);
    _n.act = _A.activity;
    npc_life__staffed(_n, _was);
    var _dur = min(_A.minutes - _s.done, global.__npclife.max_stay);
    if (!_forced) _dur = min(_dur, _b[1] - (_now mod 1440));
    sim_action_set(_g, AIACT_KIND, { px: _g.px, py: _g.py, dur: max(1, _dur), act: _A.id }, _now);
    return true;
}

/// A night's sleep heals; being back inside the town ends a trip.
function ai_action__recover(_g, _n, _now) {
    var _s = _n.goal;
    if (_n.act == "sleep" && !_g.body && _g.hpf < 1) sim_agent_set_hpf(_g, 1, _now);
    if (!_s.out) return;
    var _T = town_get(_n.town);
    if (_T == undefined) { _s.out = false; return; }
    var _r = _T.plan.rect;
    var _tx = _g.px div TILE, _ty = _g.py div TILE;
    if (_tx >= _r[0] && _ty >= _r[1] && _tx < _r[0] + _r[2] && _ty < _r[1] + _r[3]) _s.out = false;
}

/// @function ai_action_plan(record, goal_row, now, near, immediate)
/// @description A plan asked for in one decision is used in the next, so searching never waits on anybody. `immediate`
///              (console, tests) takes it at once.
/// @returns {Bool} True when the person now has a plan
function ai_action_plan(_n, _G, _now, _near, _immediate) {
    var _s = npc_goal_state(_n);
    var _facts = npc_goal_facts(_n);
    var _blk = npc_goal_blocked(_n, _now);
    if (!_immediate) {
        var _cached = npc_plan_cached(_n.cls, _G, _facts, _blk, _now);
        // somebody with a body never searches inside their own tick: they wait for the queue
        if (!_s.pend || (_near && !_cached)) {
            npc_plan_request(_n.cls, _G, _facts, _blk, _near);
            _s.pend = true;
            return false;
        }
    }
    var _plan = npc_plan_get(_n.cls, _G, _facts, _blk, _now);
    _s.hit = global.__npcplan.last_hit ? "hit" : "miss";
    _s.pend = false;
    if (_plan == undefined) { npc_goal_fail(_n, "no plan", _now); return false; }
    if (array_length(_plan) == 0) { npc_goal_complete(_n, _now); return false; }
    var _copy = array_create(array_length(_plan), "");
    array_copy(_copy, 0, _plan, 0, array_length(_plan));
    _s.plan = _copy;
    _s.at = 0;
    _s.done = 0;
    global.__npcgoal.plans += 1;
    return true;
}

/// A fixed gate or post of the person's own (no rotation, so the walk has one target).
function ai_action__post(_n, _kind) {
    var _T = town_get(_n.town);
    if (_T == undefined) return undefined;
    var _a = _T.plan.anchors;
    var _found = [];
    for (var _i = 0; _i < array_length(_a); _i++) {
        if (_a[_i].min_tier > _T.tier) continue;
        if (_a[_i].kind == "gate_post" || (_kind == "post" && _a[_i].kind == "patrol_post")) array_push(_found, _a[_i].pos);
    }
    if (array_length(_found) == 0) return npc_life__gather(_T, _n.serial);
    return npc_life__spread(_found[_n.serial mod array_length(_found)], _n.serial);
}

/// @function ai_action_place(record, action, now)
/// @returns {Array|Undefined} [tile x, tile y] where the action is done
function ai_action_place(_n, _A, _now) {
    if (_A.place == "gate" || _A.place == "post") return ai_action__post(_n, _A.place);
    if (_A.place == "work" && _n.work < 0) return npc_life_place(_n, "home", _now);
    return npc_life_place(_n, _A.place, _now);
}

/// The action's time slice ended (watched or not): add the minutes; a full action gives its outcome.
function ai_action__resolve(_g, _act, _now) {
    var _n = npc_get(_g.aid);
    if (_n == undefined || _n.goal == undefined) return;
    ai_action_advance(_g, _n, data_get(_act.params, "act", ""), _now - _act.start_min, _now);
}

/// @function ai_action_advance(agent, record, action_id, minutes, now)
/// @description Adds progress to the current step; ignored if the plan changed meanwhile.
/// @returns {Bool} True when the action finished
function ai_action_advance(_g, _n, _id, _minutes, _now) {
    var _s = _n.goal;
    if (_s.at >= array_length(_s.plan) || _s.plan[_s.at] != _id) return false;
    var _A = npc_plan_action(_id);
    _s.done += _minutes;
    if (_s.done < _A.minutes) return false;
    ai_action_apply(_g, _n, _A, _now);
    if (_n.dead) return true;                          // fell on the way
    _s.done = 0;
    _s.at += 1;
    if (_s.at >= array_length(_s.plan)) npc_goal_complete(_n, _now);
    return true;
}

/// Crowns paid by the town, never more than its treasury holds.
function ai_action__paid(_n, _want) {
    var _T = town_get(_n.town);
    var _v = (_T == undefined) ? _want : min(_want, max(0, floor(_T.treasury)));
    if (_T != undefined) _T.treasury -= _v;
    _n.gold += _v;
    return _v;
}

function ai_action__spend(_n, _v) {
    var _T = town_get(_n.town);
    _n.gold -= _v;
    if (_T != undefined) _T.treasury += _v;
}

/// @function ai_action_apply(agent, record, action, now)
/// @description The one resolver: gold, goods, loot and HP. Rolls come from the agent's current action (sim_roll).
///              TODO(step-50): real prices.
function ai_action_apply(_g, _n, _A, _now) {
    var _G = global.__npcgoal;
    var _s = npc_goal_state(_n);
    var _r = rng_hash01(rng_hash(sim_seed(), _g.aid, _g.serial), AIACT_SALT_ROLL, SIM_SALT);
    var _gold0 = _n.gold, _goods0 = _s.goods;
    switch (_A.resolver) {
        case "hunt":
        case "fight":  ai_trip_resolve(_g, _n, _A, _now); break;
        case "gather": _s.loot += 4 + floor(_r * 8); _s.mats += 1; break;
        case "forage": _s.loot += 3 + floor(_r * 6); _s.mats += 1; break;
        case "sell_loot":
            _s.loot -= ai_action__paid(_n, _s.loot);
            var _C = global.__npc.class_by[$ _n.cls];       // adventurers keep a potion from spare money
            var _pot = global.__aitrip.potion_price;
            if (_C != undefined && _C.mode == "adventurer" && !_s.potion && _n.gold >= _pot + _G.gold_floor) {
                ai_action__spend(_n, _pot);
                _s.potion = true;
            }
            break;
        case "buy_gear": npc_prog_gear(_n); break;
        case "buy_goods":
            if (_n.gold >= _G.capital) { ai_action__spend(_n, _G.capital); _s.goods += _G.capital; }
            break;
        case "trade":      _n.gold += floor(_s.goods * _G.margin); _s.goods = 0; break;
        case "sell_goods": _n.gold += floor(_s.goods * _G.sell_margin); _s.goods = 0; break;
        case "craft": if (_s.mats > 0) { _s.mats -= 1; _s.goods += 12 + _n.level; } break;
        case "farm":    _s.goods += 6 + floor(_r * 4); break;
        case "perform": ai_action__paid(_n, 2 + floor(_r * 6)); break;
        case "deliver": ai_action__paid(_n, 4 + floor(_r * 6)); break;
        case "heal":    sim_agent_set_hpf(_g, 1, _now); break;
    }
    npc_prog_action(_n, _A, _gold0, _goods0, _r);
}

// =====================================================================================
// Escort (Step 39's `escort` objective). TODO(step-47): the escort is a party and walks together.
// =====================================================================================

/// @function ai_escort_start(escort_id, escortee_id, town_id)
/// @description Both walk to the town's centre; the escort reports `escort_arrived` or `escort_failed`.
/// @returns {String} "" or why not
function ai_escort_start(_id, _escortee, _town) {
    var _n = npc_get(_id), _e = npc_get(_escortee);
    if (_n == undefined || _e == undefined || _id == _escortee) return "two different people are needed";
    if (_n.dead || _e.dead) return "both must be alive";
    if (town_get(_town) == undefined) return "no town '" + _town + "'";
    var _s = npc_goal_state(_n);
    _s.esc = _escortee;
    _s.dest = _town;
    _s.hold = clock_total() + 2 * 1440;       // given up after two days
    var _f = npc_goal_state(_e);
    _f.lead = _id;
    _f.dest = _town;
    ai_action_kick(_n);
    ai_action_kick(_e);
    return "";
}

function ai_escort__end(_n, _alive, _cause) {
    var _s = _n.goal;
    var _p = evt_scratch();
    _p.escortee_id = _s.esc;
    if (_cause == "") {
        _p.destination = _s.dest; _p.alive = _alive;
        if (_alive && _n.cls == "knight") npc_prog_gain(_n, global.__npcprog.escort);
        evt_emit("escort_arrived", _p);
    } else {
        _p.cause = _cause;
        evt_emit("escort_failed", _p);
    }
    var _e = npc_get(_s.esc);
    if (_e != undefined && _e.goal != undefined) { _e.goal.lead = 0; _e.goal.dest = ""; }
    _s.esc = 0;
    _s.dest = "";
}

/// @function ai_escort_think(agent, record, now)
/// @description An escort or the escorted: walk to the destination, whatever the hour.
/// @returns {Bool} True when a walk or a wait was started
function ai_escort_think(_g, _n, _now) {
    var _s = _n.goal;
    var _T = town_get(_s.dest);
    var _leads = _s.lead == 0;
    if (_leads) {
        var _e = npc_get(_s.esc);
        if (_e == undefined || _e.dead) { ai_escort__end(_n, false, "escortee died"); return false; }
        if (_now > _s.hold) { ai_escort__end(_n, true, "took too long"); return false; }
    } else {
        var _l = npc_get(_s.lead);
        if (_l == undefined || _l.dead) {
            if (_l != undefined && _l.goal != undefined) ai_escort__end(_l, true, "escort died");
            _s.lead = 0;
            _s.dest = "";
            return false;
        }
    }
    if (_T == undefined) { _s.dest = ""; return false; }
    var _to = npc_life__gather(_T, _n.serial);
    var _px = floor((_to[0] + 0.5) * TILE), _py = floor((_to[1] + 0.5) * TILE);
    var _far = point_distance(_g.px, _g.py, _px, _py) > TILE * AIACT_LOST_TILES;
    if (_far && _g.last_kind == "travel" && _leads) { ai_escort__end(_n, true, "unreachable"); return false; }
    var _was = _n.act;
    if (_far) {
        _n.act = NPCLIFE_WALK;
        npc_life__staffed(_n, _was);
        sim_action_set(_g, "travel", { x0: _g.px, y0: _g.py, x1: _px, y1: _py }, _now);
        return true;
    }
    if (_leads) {
        var _a = sim_agent(_s.esc);
        // the escort waits at the destination until the other one is there too
        if (_a != undefined && point_distance(_a.px, _a.py, _g.px, _g.py) <= TILE * 12) { ai_escort__end(_n, true, ""); return false; }
    }
    _n.act = "outing";
    npc_life__staffed(_n, _was);
    sim_action_set(_g, "idle_at", { px: _g.px, py: _g.py, dur: 10, home: 0 }, _now);
    return true;
}

/// @function ai_action_kick(record)
/// @description Console and escort orders: stop what the person is doing and decide again now.
function ai_action_kick(_n) {
    var _g = sim_agent(_n.npc_id);
    if (_g == undefined) return;
    var _now = clock_total();
    var _a = _g.body ? actor_get(_g.aid) : undefined;
    if (_a != undefined) { _g.px = floor(_a.pos_x); _g.py = floor(_a.pos_y); }
    else sim_agent_sync_pos(_g, _now);
    sim_action_abort(_g, _now);
    _g.last_kind = "";
    _g.walk = undefined;
    sim__think(_g, _now);
}
