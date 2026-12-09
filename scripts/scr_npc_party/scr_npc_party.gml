// scr_npc_party (IDE folder Society) — Step 47 part B1: parties of 2-4 adventurers (save module `parties`).
// A party lives from "wait at the gate" to the end of the fight: GATHER -> OUT -> disbanded. The leader's plan drives it;
// followers only walk where it is. Looked at only when a member decides something (never per frame). No RNG.
// Docs: docs/systems/npc_ai.md.

#macro NPCPARTY_GATHER 0
#macro NPCPARTY_OUT 1
#macro NPCPARTY_NEAR 8          // tiles: "at the meeting place"
#macro NPCPARTY_FIGHT 16        // tiles: close enough to the leader to take part

/// @function npc_party_init()
/// @description After npc_init and ai_trip_init. Balance `party.*`.
function npc_party_init() {
    var _size = data_bal("party.size", [2, 4]);
    global.__npcparty = {
        by: {}, next: 1, size_min: max(2, _size[0]), size_max: clamp(_size[1], 2, 8),
        wait: data_bal("party.wait_min", 90), days: data_bal("party.max_days", 3), gap: data_bal("party.level_gap", 8),
        formed: 0, disbanded: 0
    };
    save_register("parties", 1, npc_party__save, npc_party__load, undefined, 129, ["npcs"]);
}

/// @function npc_party_get(party_id)
/// @returns {Struct|Undefined} {id, members [npc ids], leader, goal, zone, formed, state}
function npc_party_get(_id) {
    if (_id <= 0) return undefined;
    return global.__npcparty.by[$ string(_id)];
}

/// @function npc_party_ids()
/// @returns {Array<Real>} Living parties, lowest id first (new array)
function npc_party_ids() {
    var _names = variable_struct_get_names(global.__npcparty.by);
    var _out = array_create(array_length(_names), 0);
    for (var _i = 0; _i < array_length(_names); _i++) _out[_i] = real(_names[_i]);
    array_sort(_out, true);
    return _out;
}

/// @function npc_party_role(class_id)
/// @returns {String} "tank", "healer" or "damage"
function npc_party_role(_cls) {
    var _c = global.__npc.class_by[$ _cls];
    return (_c == undefined) ? "damage" : data_get(_c, "role", "damage");
}

/// @function npc_party_pick(leader_role, candidates, most)
/// @description candidates = [{id, role, level}]. First a tank and a healer if the group has none, then the highest
///              levels; ties go to the lower id. Pure (the input is not changed).
/// @returns {Array<Real>} Ids, at most `most`
function npc_party_pick(_leader_role, _cands, _most) {
    var _L = [];
    array_copy(_L, 0, _cands, 0, array_length(_cands));
    array_sort(_L, function(_a, _b) { return (_a.level != _b.level) ? sign(_b.level - _a.level) : sign(_a.id - _b.id); });
    var _out = [];
    var _wanted = ["tank", "healer"];
    for (var _r = 0; _r < 2 && array_length(_out) < _most; _r++) {
        if (_wanted[_r] == _leader_role) continue;
        for (var _i = 0; _i < array_length(_L); _i++) {
            if (_L[_i].role != _wanted[_r]) continue;
            array_push(_out, _L[_i].id);
            break;
        }
    }
    for (var _k = 0; _k < array_length(_L) && array_length(_out) < _most; _k++) {
        if (!array_contains(_out, _L[_k].id)) array_push(_out, _L[_k].id);
    }
    return _out;
}

/// Free to be asked along right now.
function npc_party__willing(_m, _leader, _now) {
    if (_m == _leader || !npc_goal_plannable(_m)) return false;
    var _c = global.__npc.class_by[$ _m.cls];
    if (_c == undefined || _c.mode != "adventurer") return false;
    if (_m.level > _leader.level || _m.level < _leader.level - global.__npcparty.gap) return false;
    var _s = _m.goal;
    if (_s != undefined && (_s.party > 0 || _s.dest != "" || _s.forced || _s.g == "improve_skill" || _now < _s.hold)) return false;
    var _b = npc_life_block(_m.job, _m.serial, _now mod 1440, (_now div 1440) mod 7);
    if (!npc_goal_owns(_m, _b[2]) || npc_goal_needs_low(_m) != "") return false;
    var _g = sim_agent(_m.npc_id);
    return _g != undefined && !_g.dead && sim_agent_hpf(_g, _now) >= ai_trip_retreat_hp(_m) + 0.15;
}

/// @function npc_party_form(leader_record, now)
/// @description Asks free adventurers of the town along. The one who asks leads (nobody higher is asked). A greedy
///              person goes alone when that is safe. Sets the party's zone from the group's strength.
/// @returns {Struct|Undefined} The new party
function npc_party_form(_n, _now) {
    var _G = global.__npcparty;
    var _T = global.__aitrip;
    var _zones = ai_trip_zones(_n.town);
    if (array_length(_zones) == 0) return undefined;
    if (array_contains(_n.traits, "greedy") && ai_trip_known(_n)) return undefined;
    var _L = npc_town_list(_n.town);
    var _cands = [];
    for (var _i = 0; _i < array_length(_L); _i++) {
        var _m = _L[_i];
        if (npc_party__willing(_m, _n, _now)) array_push(_cands, { id: _m.npc_id, role: npc_party_role(_m.cls), level: _m.level });
    }
    var _ids = npc_party_pick(npc_party_role(_n.cls), _cands, _G.size_max - 1);
    if (array_length(_ids) + 1 < _G.size_min) return undefined;
    var _power = npc_power(_n);
    for (var _k = 0; _k < array_length(_ids); _k++) _power += npc_power(npc_get(_ids[_k]));
    var _Z = ai_trip_pick(_zones, _power, ai_trip_ratio(_n), _T.target);
    if (_Z == undefined) return undefined;
    array_insert(_ids, 0, _n.npc_id);
    return npc_party_create(_ids, _n.goal.g, _Z.id, _now);
}

/// @function npc_party_create(member_ids, goal_id, zone_id, now)
/// @description The first id leads. Followers drop their own plans.
/// @returns {Struct}
function npc_party_create(_ids, _goal, _zone, _now) {
    var _G = global.__npcparty;
    var _P = { id: _G.next, members: _ids, leader: _ids[0], goal: _goal, zone: _zone, formed: _now, state: NPCPARTY_GATHER };
    _G.next += 1;
    _G.by[$ string(_P.id)] = _P;
    _G.formed += 1;
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _m = npc_get(_ids[_i]);
        if (_m == undefined) continue;
        var _s = npc_goal_state(_m);
        if (_i > 0) npc_goal_forget(_m);
        _s.party = _P.id;
        _s.zone = _zone;
    }
    var _p = evt_scratch();
    _p.party_id = _P.id;
    _p.members = util_deep_copy(_ids);
    evt_emit("party_formed", _p);
    return _P;
}

/// @function npc_party_disband(party, reason)
function npc_party_disband(_P, _reason) {
    var _G = global.__npcparty;
    if (!variable_struct_exists(_G.by, string(_P.id))) return;
    variable_struct_remove(_G.by, string(_P.id));
    _G.disbanded += 1;
    for (var _i = 0; _i < array_length(_P.members); _i++) {
        var _m = npc_get(_P.members[_i]);
        if (_m == undefined || _m.goal == undefined || _m.goal.party != _P.id) continue;
        _m.goal.party = 0;
        _m.goal.zone = "";                      // it was chosen for the group's strength
    }
    var _p = evt_scratch();
    _p.party_id = _P.id;
    _p.reason = _reason;
    evt_emit("party_disbanded", _p);
}

/// @function npc_party_leave(record, reason)
/// @description The leader leaving ends the party; so does falling below party.size[0].
function npc_party_leave(_n, _reason) {
    var _s = _n.goal;
    if (_s == undefined || _s.party <= 0) return;
    var _P = npc_party_get(_s.party);
    _s.party = 0;
    _s.zone = "";
    if (_P == undefined) return;
    if (_P.leader == _n.npc_id) { npc_party_disband(_P, _reason); return; }
    var _ix = array_get_index(_P.members, _n.npc_id);
    if (_ix >= 0) array_delete(_P.members, _ix, 1);
    if (array_length(_P.members) < global.__npcparty.size_min) npc_party_disband(_P, _reason);
}

/// Where somebody is now, in pixels, into out [x, y].
function npc_party__pos(_g, _now, _out) {
    var _a = _g.body ? actor_get(_g.aid) : undefined;
    if (_a != undefined) { _out[@ 0] = floor(_a.pos_x); _out[@ 1] = floor(_a.pos_y); return; }
    sim_agent_sync_pos(_g, _now);
    _out[@ 0] = _g.px;
    _out[@ 1] = _g.py;
}

/// True when a member stands within `tiles` of a pixel position.
function npc_party__near(_id, _px, _py, _tiles, _now) {
    static _at = [0, 0];
    var _g = sim_agent(_id);
    if (_g == undefined || _g.dead) return false;
    npc_party__pos(_g, _now, _at);
    return point_distance(_at[0], _at[1], _px, _py) <= TILE * _tiles;
}

/// @function npc_party_present(party|undefined, leader_record)
/// @returns {Array} The leader's record and the followers close enough to fight beside them
function npc_party_present(_P, _n) {
    var _out = [_n];
    if (_P == undefined) return _out;
    static _at = [0, 0];
    var _g = sim_agent(_n.npc_id);
    if (_g == undefined) return _out;
    var _now = clock_total();
    npc_party__pos(_g, _now, _at);
    var _x = _at[0], _y = _at[1];
    for (var _i = 0; _i < array_length(_P.members); _i++) {
        var _m = npc_get(_P.members[_i]);
        if (_m == undefined || _m == _n || _m.dead) continue;
        if (npc_party__near(_m.npc_id, _x, _y, NPCPARTY_FIGHT, _now)) array_push(_out, _m);
    }
    return _out;
}

/// The meeting place [tile x, tile y]: the leader's gate.
function npc_party__rally(_P) {
    var _l = npc_get(_P.leader);
    return (_l == undefined) ? undefined : ai_action__post(_l, "gate");
}

/// Walk towards a tile, or stand there for `wait` minutes.
function npc_party__go(_g, _n, _tile, _wait, _now) {
    var _s = _n.goal;
    var _px = floor((_tile[0] + 0.5) * TILE), _py = floor((_tile[1] + 0.5) * TILE);
    var _key = _tile[1] * NPC_TILES + _tile[0];
    var _walked = _g.last_kind == "travel" && _s.to == _key;
    var _was = _n.act;
    npc_poi_release(_n);
    if (!_walked && point_distance(_g.px, _g.py, _px, _py) > TILE * 3) {
        _n.act = NPCLIFE_WALK;
        _s.to = _key;
        npc_life__staffed(_n, _was);
        sim_action_set(_g, "travel", { x0: _g.px, y0: _g.py, x1: _px, y1: _py }, _now);
        return;
    }
    _n.act = "outing";
    npc_life__staffed(_n, _was);
    sim_action_set(_g, "idle_at", { px: _g.px, py: _g.py, dur: _wait, home: 0 }, _now);
}

/// @function npc_party_gather(agent, leader_record, party, now)
/// @description The leader waits at the gate until everybody is there or party.wait_min has passed; late people are
///              left behind.
/// @returns {Bool} True while waiting (the leader's decision is taken); false = go
function npc_party_gather(_g, _n, _P, _now) {
    var _tile = npc_party__rally(_P);
    var _px = floor((_tile[0] + 0.5) * TILE), _py = floor((_tile[1] + 0.5) * TILE);
    var _late = _now - _P.formed >= global.__npcparty.wait;
    var _all = true;
    for (var _i = array_length(_P.members) - 1; _i >= 0; _i--) {
        var _id = _P.members[_i];
        if (npc_party__near(_id, _px, _py, NPCPARTY_NEAR, _now)) continue;
        _all = false;
        if (_late && _id != _P.leader) {
            var _m = npc_get(_id);
            if (_m != undefined) npc_party_leave(_m, "not enough people came");
            else array_delete(_P.members, _i, 1);
        }
    }
    if (npc_party_get(_P.id) == undefined) return false;                  // too few came
    if (_all || _late) { _P.state = NPCPARTY_OUT; return false; }
    npc_party__go(_g, _n, _tile, 5, _now);
    return true;
}

/// @function npc_party_follow(agent, record, party, block, now)
/// @description A follower's decision. Only a loyal person stays through a bedtime or a critical need.
/// @returns {Bool} True when the party took the decision
function npc_party_follow(_g, _n, _P, _b, _now) {
    var _l = npc_get(_P.leader);
    if (_l == undefined || _l.dead) { npc_party_disband(_P, "the leader died"); return false; }
    if (_now - _P.formed >= global.__npcparty.days * 1440) { npc_party_disband(_P, "too long"); return false; }
    if (!array_contains(_n.traits, "loyal") && (_b[2] == "sleep" || npc_goal__critical(_n))) {
        npc_party_leave(_n, "had to go home");
        return false;
    }
    var _tile = undefined;
    if (_P.state == NPCPARTY_GATHER) _tile = npc_party__rally(_P);
    else {
        var _Z = ai_trip_zone(_l.town, _P.zone);
        if (_Z != undefined) { _tile = [_Z.tx - 2 + (_n.serial mod 5), _Z.ty]; _n.goal.out = true; }
    }
    if (_tile == undefined) { npc_party_leave(_n, "nowhere to go"); return false; }
    var _px = floor((_tile[0] + 0.5) * TILE), _py = floor((_tile[1] + 0.5) * TILE);
    if (ai_npc_recent(_g.aid)) _n.goal.to = -1;                     // a fight cut the walk short: walk again
    if (_g.last_kind == "travel" && _n.goal.to == _tile[1] * NPC_TILES + _tile[0]
        && point_distance(_g.px, _g.py, _px, _py) > TILE * AIACT_LOST_TILES) {
        npc_party_leave(_n, "unreachable");
        return false;
    }
    npc_party__go(_g, _n, _tile, 10, _now);
    return true;
}

// =====================================================================================
// Loot
// =====================================================================================

/// @function npc_party_split(members, gold, gear_values)
/// @description members = [{level, gear, id}], leader first. Gold in equal parts, the remainder to the leader. Each
///              piece of gear goes to the member with the lowest gear tier below the best one (ties: higher level, lower
///              id), else to the highest level. Nothing is lost. Pure.
///              TODO(step-48): real items in NPC inventories; until then a piece counts as crowns.
/// @returns {Array<Real>} Value per member, same order
function npc_party_split(_M, _gold, _gear) {
    var _count = array_length(_M);
    var _out = array_create(_count, 0);
    if (_count == 0) return _out;
    for (var _i = 0; _i < _count; _i++) _out[_i] = _gold div _count;
    _out[0] += _gold mod _count;
    var _tier = array_create(_count, 0);
    var _best = 0;
    for (var _t = 0; _t < _count; _t++) { _tier[_t] = _M[_t].gear; _best = max(_best, _M[_t].gear); }
    for (var _g = 0; _g < array_length(_gear); _g++) {
        var _pick = -1;
        for (var _k = 0; _k < _count; _k++) {
            if (_tier[_k] >= _best) continue;
            if (_pick < 0 || _tier[_k] < _tier[_pick] || (_tier[_k] == _tier[_pick]
                && (_M[_k].level > _M[_pick].level || (_M[_k].level == _M[_pick].level && _M[_k].id < _M[_pick].id)))) _pick = _k;
        }
        if (_pick >= 0) _tier[_pick] += 1;                 // one upgrade each before the next piece
        else {
            _pick = 0;
            for (var _h = 1; _h < _count; _h++) {
                if (_M[_h].level > _M[_pick].level || (_M[_h].level == _M[_pick].level && _M[_h].id < _M[_pick].id)) _pick = _h;
            }
        }
        _out[_pick] += _gear[_g];
    }
    return _out;
}

/// @function npc_party_share(records, loot)
/// @description loot = {gold, gear [values], goods}: each person's share is added to the loot they carry home.
function npc_party_share(_records, _loot) {
    var _count = array_length(_records);
    var _M = array_create(_count, undefined);
    for (var _i = 0; _i < _count; _i++) {
        var _n = _records[_i];
        _M[_i] = { id: _n.npc_id, level: _n.level, gear: npc_goal_gear(_n) };
    }
    var _share = npc_party_split(_M, _loot.gold + _loot.goods, _loot.gear);
    for (var _k = 0; _k < _count; _k++) npc_goal_state(_records[_k]).loot += _share[_k];
}

// =====================================================================================
// Save module `parties` (v1): rows [id, members, leader, goal, zone, formed, state]
// =====================================================================================

function npc_party__save() {
    var _G = global.__npcparty;
    var _ids = npc_party_ids();
    var _rows = array_create(array_length(_ids), 0);
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _P = npc_party_get(_ids[_i]);
        _rows[_i] = [_P.id, _P.members, _P.leader, _P.goal, _P.zone, _P.formed, _P.state];
    }
    return { format: 1, next: _G.next, rows: _rows };
}

/// undefined data = new game or a save from before part B.
function npc_party__load(_d, _bufs) {
    var _G = global.__npcparty;
    _G.by = {};
    _G.next = 1;
    if (!is_struct(_d)) return;
    _G.next = data_get(_d, "next", 1);
    var _rows = data_get(_d, "rows", []);
    for (var _i = 0; _i < array_length(_rows); _i++) {
        var _r = _rows[_i];
        _G.by[$ string(_r[0])] = { id: _r[0], members: util_deep_copy(_r[1]), leader: _r[2], goal: _r[3], zone: _r[4],
            formed: _r[5], state: _r[6] };
    }
}
