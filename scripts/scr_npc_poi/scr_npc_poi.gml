// scr_npc_poi (IDE folder Society) — Step 46: places a person can claim (seats, benches, altars, stalls), the poses
// people hold there and at work, night door locks and street lamps. Docs: docs/systems/npc_life.md.
// One person per place. A claim is dropped at the person's next decision, so nobody ever waits on anybody.

#macro NPCPOI_LAMPS "npc_lamps"

/// @function npc_poi_town(town_id)
/// @description The claimable places of a town, built once per tier and plot state.
/// @returns {Struct|Undefined} {hash, kinds: {kind: [tile key]}, held: {tile key: npc id}}
function npc_poi_town(_town) {
    var _L = global.__npclife;
    var _T = town_get(_town);
    if (_T == undefined) return undefined;
    var _R = _L.poi[$ _town];
    var _day = clock_day_index();
    if (_R != undefined && _R.day == _day && _R.tier == _T.tier) return _R;
    var _slots = town_slots(_town);
    _R = { day: _day, tier: _T.tier, kinds: {}, held: {} };
    for (var _i = 0; _i < array_length(_slots.poi); _i++) {
        var _p = _slots.poi[_i];
        var _list = _R.kinds[$ _p.kind];
        if (_list == undefined) { _list = []; _R.kinds[$ _p.kind] = _list; }
        array_push(_list, _p.y * NPC_TILES + _p.x);
    }
    // claims come back from the people (load, new day)
    var _people = npc_town_list(_town);
    for (var _k = 0; _k < array_length(_people); _k++) {
        var _n = _people[_k];
        if (!_n.dead && _n.poi >= 0) _R.held[$ string(_n.poi)] = _n.npc_id;
    }
    _L.poi[$ _town] = _R;
    return _R;
}

/// @function npc_poi_release(record)
function npc_poi_release(_n) {
    if (_n.poi < 0) return;
    var _R = global.__npclife.poi[$ _n.town];
    if (_R != undefined && _R.held[$ string(_n.poi)] == _n.npc_id) variable_struct_remove(_R.held, string(_n.poi));
    _n.poi = -1;
}

/// @function npc_poi_claim(record, kinds, near_tile, max_tiles)
/// @description The free place of these kinds nearest `near_tile` (ties: list order).
/// @returns {Array|Undefined} [tile x, tile y]
function npc_poi_claim(_n, _kinds, _near, _max) {
    var _R = npc_poi_town(_n.town);
    if (_R == undefined || _near == undefined) return undefined;
    var _best = -1, _bd = _max;
    for (var _t = 0; _t < array_length(_kinds); _t++) {
        var _list = _R.kinds[$ _kinds[_t]];
        if (_list == undefined) continue;
        for (var _i = 0; _i < array_length(_list); _i++) {
            var _key = _list[_i];
            if (_R.held[$ string(_key)] != undefined) continue;
            var _d = point_distance(_near[0], _near[1], _key mod NPC_TILES, _key div NPC_TILES);
            if (_d < _bd) { _bd = _d; _best = _key; }
        }
    }
    if (_best < 0) return undefined;
    _R.held[$ string(_best)] = _n.npc_id;
    _n.poi = _best;
    return [_best mod NPC_TILES, _best div NPC_TILES];
}

// =====================================================================================
// Poses (existing rig clips: no new art, the preload budget is nearly full)
// =====================================================================================

/// @function npc_life_pose_clip(activity, job)
/// @returns {String} Rig clip for a person doing this, "" for none. Pure.
function npc_life_pose_clip(_act, _job) {
    switch (_act) {
        case "sleep": return "lying";
        case "pray": return "kneel";
        case "sit_rest": return "kneel";
        case "socialise":
        case "browse_market":
        case "errand": return "interact";
        case "study": return "kneel";
        case "work":
            if (_job == "smith" || _job == "armorer" || _job == "miner" || _job == "woodcutter" || _job == "builder") return "attack_melee";
            if (_job == "farmer" || _job == "herbalist" || _job == "cook" || _job == "fisher") return "pickup";
            return "interact";
    }
    return "";
}

/// @function npc_life_pose(actor)
/// @description Idle brain: a sleeper or sitter is put on its bed or seat, and the activity's clip is played.
function npc_life_pose(_a) {
    var _n = npc_get(_a.aid);
    var _g = sim_agent(_a.aid);
    if (_n == undefined || _g == undefined || _g.act == undefined || (_g.act.kind != "idle_at" && _g.act.kind != AIACT_KIND)) { _a.clip_ovr = -1; return; }
    var _key = (_n.act == "sleep") ? (npc_life_has_home(_n) ? _n.bed : -1) : _n.poi;
    if (_key >= 0) {
        var _px = (_key mod NPC_TILES) * TILE + 8, _py = (_key div NPC_TILES) * TILE + 8;
        var _d = point_distance(_a.pos_x, _a.pos_y, _px, _py);
        if (_d > 1) {
            if (_d > TILE * 2.5) global.__npclife.stuck += 1;          // could not walk there: moved
            actor_set_pos(_a, _px, _py);
        }
    }
    var _name = npc_life_pose_clip(_n.act, _n.job);
    if (_n.act == "work" && !npc_life__at_work(_a, _n)) _name = "";    // no hammering in the open street
    var _ci = (_name == "") ? -1 : anim_clip(_a.def.rig, _name);
    _a.clip_ovr = _ci;
    if (_ci < 0 || _n.act == "sleep" || !_a.anim.layered) return;     // lying holds its last frame
    var _beat = (current_time + _a.aid * 137) div 1600;               // cosmetic: not everyone in step
    if (_a.anim.P.finished && _g.pose_beat != _beat) { _g.pose_beat = _beat; anim_player_play(_a.anim.P, _ci, true); }
}

/// True when the body is at the work place it is working (its own, or the one it covers).
function npc_life__at_work(_a, _n) {
    var _owner = global.__npclife.cover[$ string(_n.npc_id)];
    var _p = (_owner == undefined) ? _n : npc_get(_owner);
    if (_p == undefined || _p.work < 0) return false;
    var _s = npc__spot(_p);
    return _s != undefined && point_distance(_a.pos_x, _a.pos_y, (_s[0] + 0.5) * TILE, (_s[1] + 0.5) * TILE) <= TILE * 2;
}

// =====================================================================================
// Night locks and street lamps
// =====================================================================================

/// True when the structure is the person's home or work place.
function npc_life__own_door(_n, _uid) {
    if (_n.bed >= 0 && bld_at(_n.bed mod NPC_TILES, _n.bed div NPC_TILES) == _uid) return true;
    return _n.work >= 0 && bld_at(_n.work mod NPC_TILES, _n.work div NPC_TILES) == _uid;
}

/// Between 22:00 and 05:00 a home is locked once its people have shut the door (never with the hero inside).
function npc_life__night_lock(_n, _uid) {
    var _h = clock_hour();
    if (_h >= 5 && _h < 22) return;
    if (_n.bed < 0 || bld_at(_n.bed mod NPC_TILES, _n.bed div NPC_TILES) != _uid) return;
    var _T = town_get(_n.town);
    if (_T == undefined || _n.home < 0 || _T.plots[_n.home].def.type != "home") return;
    var _hero = actor_player();
    if (_hero != undefined && bld_at(floor(_hero.pos_x / TILE), floor(_hero.pos_y / TILE)) == _uid) return;
    if (bld_door_action(_uid, 0, "lock") == "") array_push(global.__npclife.locked, _uid);
}

/// Dawn: every door locked for the night opens again.
function npc_life__on_dawn(_pl) {
    var _L = global.__npclife;
    for (var _i = 0; _i < array_length(_L.locked); _i++) bld_door_action(_L.locked[_i], 0, "unlock");
    array_resize(_L.locked, 0);
}

/// Called every step on the overworld: the lamps of the town the hero is in burn at night.
function npc_life_lamps() {
    var _L = global.__npclife;
    var _h = actor_player();
    if (_h == undefined) return;
    var _T = town_at(floor(_h.pos_x / TILE), floor(_h.pos_y / TILE));
    var _id = (_T == undefined) ? "" : _T.id;
    if (_id == _L.lamp_town) return;
    _L.lamp_town = _id;
    light_remove_owner(NPCPOI_LAMPS);
    if (_T == undefined) return;
    var _a = _T.plan.anchors;
    for (var _i = 0; _i < array_length(_a); _i++) {
        if (_a[_i].kind != "lamp" || _a[_i].min_tier > _T.tier) continue;
        light_add(NPCPOI_LAMPS, _a[_i].pos[0] * TILE + 8, _a[_i].pos[1] * TILE + 4, 56, make_colour_rgb(242, 212, 138), 1, 0.2, LightCond.NIGHT, 1);
    }
}
