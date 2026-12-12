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

/// @function npc_life_yard_job(npc)
/// @returns {Bool} True for the jobs of the open work yards (Steps 51c, 51d): woodcutters chop and haul logs, miners dig and haul ore,
///          foresters plant in the grove.
function npc_life_yard_job(_n) { return _n.job == "woodcutter" || _n.job == "forester" || _n.job == "miner" || _n.job == "farmer" || _n.job == "miller"; }

/// @function npc_life_carry_layer(job)
/// @returns {String} The layer a hauling worker holds: logs for woodcutters, an ore basket for miners
function npc_life_carry_layer(_job) {
    switch (_job) {
        case "miner": return "off_hand_ore";
        case "farmer": return "off_hand_sheaf";
        case "miller": return "off_hand_sack";
    }
    return "off_hand_log";
}

/// @function npc_life_yard_next(state, beats, has_pile)
/// @description The woodcutter's cycle (Step 51c), one beat = 1.6 s: 0 chop 6 beats at the stump, 1 lift a log 1 beat, 2 walk to the
///              log pile (the yard store; ends on arrival), 3 set it down 1 beat, 4 walk back (ends on arrival). The states that end
///              by time are decided here; 2 and 4 end when the body arrives. Pure.
/// @returns {Real} The state after this check
function npc_life_yard_next(_st, _beats, _pile) {
    if (_st == 0 && _beats >= 6) return _pile ? 1 : 0;
    if (_st == 1 && _beats >= 1) return 2;
    if (_st == 3 && _beats >= 1) return 4;
    return _st;
}

/// @function npc_life_yard_pile(npc)
/// @description The key of the yard store (log pile `storage` anchor) beside the person's work tile, -1 when there is none
///              within 4 tiles. Cached per town and tier (town_slots allocates).
/// @returns {Real}
function npc_life_yard_pile(_n) {
    var _T = town_get(_n.town);
    if (_T == undefined || _n.work < 0) return -1;
    if (!variable_global_exists("__yard")) global.__yard = {};
    var _c = global.__yard[$ _T.id];
    if (_c == undefined || _c.tier != _T.tier) {
        _c = { tier: _T.tier, piles: [] };
        var _S = town_slots(_T.id);
        for (var _i = 0; _i < array_length(_S.poi); _i++) if (_S.poi[_i].kind == "storage") array_push(_c.piles, _S.poi[_i].y * NPC_TILES + _S.poi[_i].x);
        global.__yard[$ _T.id] = _c;
    }
    var _wx = _n.work mod NPC_TILES, _wy = _n.work div NPC_TILES;
    var _best = -1, _bd = 4.01;
    for (var _k = 0; _k < array_length(_c.piles); _k++) {
        var _d = point_distance(_wx, _wy, _c.piles[_k] mod NPC_TILES, _c.piles[_k] div NPC_TILES);
        if (_d < _bd) { _bd = _d; _best = _c.piles[_k]; }
    }
    return _best;
}

/// @function npc_life_grove_cell(npc, k)
/// @description A free cell of the town's grove for the k-th planting trip of a forester: even column, odd row of the plot (the
///              trees stand on odd columns of even rows). Fixed by a hash, never random.
/// @returns {Array|Undefined} [tile x, tile y], undefined without a standing grove
function npc_life_grove_cell(_n, _k) {
    var _T = town_get(_n.town);
    if (_T == undefined) return undefined;
    for (var _i = 0; _i < array_length(_T.plots); _i++) {
        var _P = _T.plots[_i];
        if (_P.def.type != "grove" || (_P.state != PlotState.BUILT && _P.state != PlotState.DAMAGED)) continue;
        var _c = _P.def.chain[clamp(_P.level, 0, array_length(_P.def.chain) - 1)];
        var _h = rng_hash(_n.npc_id, _k, 4417) mod 15;
        return [_P.def.pos[0] + _c.dx + (_h mod 5) * 2, _P.def.pos[1] + _c.dy + (_h div 5) * 2 + 1];
    }
    return undefined;
}

/// Switches the carried load (`off_hand_log` or `off_hand_ore`) of a body on or off. Only called when the state changes (it recompiles the look).
function npc_life__carry(_a, _on, _job) {
    var _L = _a.anim.look;
    if (_L == undefined) return;
    var _id = npc_life_carry_layer(_job);
    var _col = "#7a5a38";
    if (_job == "miner") _col = "#6a6e7c";
    else if (_job == "farmer") _col = "#d8b24a";
    else if (_job == "miller") _col = "#e6dfcb";
    if (_on) _L.tints[$ _id] = asset_tint_colour(_col);
    anim_look_set_layer(_L, _id, _on);
}

/// @function npc_life_goto(actor, agent, px, py, [arrive])
/// @description Step 51c: walks a body to a pixel point on local nav paths (the same way `sim_walk_brain` walks a trip), one target at
///              a time. A path that ends short (a long way, or a blocked tile) is searched again from where the body stands. A body is
///              NEVER placed: if no path is found it waits a moment and tries again (and the first time it logs the person and the goal).
/// @returns {Bool} True on arrival
function npc_life_goto(_a, _g, _px, _py, _arrive = 5) {
    var _w = _g[$ "gw"];
    if (_w == undefined) { _w = { h: -1, pts: [], i: 0, wait: 0, tx: -1, ty: -1, fails: 0, best: 1000000 }; _g.gw = _w; }
    var _d0 = point_distance(_a.pos_x, _a.pos_y, _px, _py);
    if (_d0 <= _arrive) {
        _a.vel_x = 0; _a.vel_y = 0;
        if (_w.h >= 0) { nav_release(_w.h); _w.h = -1; }
        _w.tx = -1; _w.fails = 0; _w.best = 1000000; array_resize(_w.pts, 0); _w.i = 0;
        return true;
    }
    if (_w.tx != _px || _w.ty != _py) {
        if (_w.h >= 0) { nav_release(_w.h); _w.h = -1; }
        _w.tx = _px; _w.ty = _py; _w.fails = 0; _w.wait = 0; _w.best = 1000000; array_resize(_w.pts, 0); _w.i = 0; _w.abort = false; _w.holds = 0;
    }
    if (_w.h >= 0) {
        if (!nav_finished(_w.h)) { _a.vel_x = 0; _a.vel_y = 0; return false; }
        var _st = nav_status(_w.h);
        var _n = (_st == NavStatus.DONE || _st == NavStatus.PARTIAL) ? nav_result_count(_w.h) : 0;
        array_resize(_w.pts, 0);
        for (var _k = 0; _k < _n; _k++) array_push(_w.pts, nav_result_x(_w.h, _k), nav_result_y(_w.h, _k));
        _w.i = 0;
        nav_release(_w.h);
        _w.h = -1;
        if (_n == 0 || _d0 >= _w.best - 2) _w.fails += 1;               // no path, or the last leg brought us no closer
        else _w.fails = 0;
        _w.best = min(_w.best, _d0);
        if (_w.fails >= 3) {
            log_once("goto." + string(_a.aid), LogLevel.WARN, "npc", "worker " + npc__who_aid(_a.aid) + " finds no way to " + string(floor(_px / TILE)) + "," + string(floor(_py / TILE)) + " (from " + string(floor(_a.pos_x / TILE)) + "," + string(floor(_a.pos_y / TILE)) + "): waits and tries again");
            _w.wait = 120; _w.fails = 0; _w.best = 1000000; array_resize(_w.pts, 0); _w.i = 0;
        } else if (_n == 0) _w.wait = 20;
    }
    if (_w.wait > 0) { _w.wait -= 1; _a.vel_x = 0; _a.vel_y = 0; return false; }
    if (_w.i >= array_length(_w.pts) div 2) {
        _w.h = nav_submit_px(_a.pos_x, _a.pos_y, _px, _py, { map: world_maps_map(), owner: SIM_OWNER, priority: 3, radius: _a.radius, near: true });
        if (_w.h < 0) _w.wait = 20;
        _a.vel_x = 0; _a.vel_y = 0;
        return false;
    }
    var _tx = _w.pts[_w.i * 2], _ty = _w.pts[_w.i * 2 + 1];
    var _d = point_distance(_a.pos_x, _a.pos_y, _tx, _ty);
    if (_d <= 4) { _w.i += 1; return false; }
    // a body pressed against a fence or another worker (three people share the one-tile gate of a yard) does not move: after 1.5 s it
    // waits a moment and searches its path again. After 4 such holds it counts as arrived only when it is within 1.5 tiles of the
    // goal (nobody is placed, and nothing is done at a place he has not reached); otherwise the trip is given up (`abort`).
    if (_w[$ "lx"] == undefined) { _w.lx = _a.pos_x; _w.ly = _a.pos_y; _w.stall = 0; _w.holds = 0; _w.abort = false; }
    if (point_distance(_a.pos_x, _a.pos_y, _w.lx, _w.ly) < 0.15) _w.stall += 1; else _w.stall = 0;
    _w.lx = _a.pos_x; _w.ly = _a.pos_y;
    if (_w.stall >= 90) {
        _w.stall = 0; _w.holds += 1;
        _a.vel_x = 0; _a.vel_y = 0;
        if (_w.h >= 0) { nav_release(_w.h); _w.h = -1; }
        array_resize(_w.pts, 0); _w.i = 0; _w.best = 1000000; _w.fails = 0;
        if (_w.holds >= 4) {
            _w.holds = 0;
            log_once("stall." + string(_a.aid), LogLevel.WARN, "npc", "worker " + npc__who_aid(_a.aid) + " is held at " + string(floor(_a.pos_x / TILE)) + "," + string(floor(_a.pos_y / TILE)) + " on the way to " + string(floor(_px / TILE)) + "," + string(floor(_py / TILE)) + ((_d0 <= TILE * 1.5) ? ": close enough, carries on" : ": gives the trip up"));
            if (_d0 <= TILE * 1.5) { _w.tx = -1; return true; }
            _w.abort = true;
        }
        _w.wait = 30 + (_a.aid mod 30);                    // a short pause, different for each, lets the others through the gate
        return false;
    }
    _a.vel_x = (_tx - _a.pos_x) / _d * _a.move_speed * 0.6;                // a workman's pace
    _a.vel_y = (_ty - _a.pos_y) / _d * _a.move_speed * 0.6;
    var _f = (abs(_a.vel_x) > abs(_a.vel_y)) ? ((_a.vel_x > 0) ? ActorFacing.RIGHT : ActorFacing.LEFT) : ((_a.vel_y > 0) ? ActorFacing.DOWN : ActorFacing.UP);
    if (_f != _a.facing) actor_turn(_a, _f);
    return false;
}

/// @function npc_life_goto_aborted(agent)
/// @description True once (and cleared) when the walk of this body gave up on a goal it could not reach.
/// @returns {Bool}
function npc_life_goto_aborted(_g) {
    var _w = _g[$ "gw"];
    if (_w == undefined || _w[$ "abort"] != true) return false;
    _w.abort = false; _w.tx = -1;
    return true;
}

/// Plays `name` once per beat on a body that stands still (restarts the clip at each new beat).
function npc_life__play(_a, _g, _name, _beat) {
    var _ci = anim_clip(_a.def.rig, _name);
    _a.clip_ovr = _ci;
    if (_ci < 0 || !_a.anim.layered) return;
    // a swing of axe, pick, scythe or hammer repeats every 0.7 s (a beat is 1.6 s: one blow per beat looked like standing still)
    var _b = (_name == "attack_melee") ? ((current_time + _a.aid * 137) div 700) : _beat;
    if (_a.anim.P.finished && _g.pose_beat != _b) { _g.pose_beat = _b; anim_player_play(_a.anim.P, _ci, true); }
}

/// @function npc_life_plot_at(npc, type)
/// @description The standing plot of `type` whose rectangle holds the person's work tile (a field: its door tile is the work tile).
/// @returns {Struct|Undefined} The plot
function npc_life_plot_at(_n, _type) {
    var _T = town_get(_n.town);
    if (_T == undefined || _n.work < 0) return undefined;
    var _wx = _n.work mod NPC_TILES, _wy = _n.work div NPC_TILES;
    for (var _i = 0; _i < array_length(_T.plots); _i++) {
        var _P = _T.plots[_i];
        if (_P.def.type != _type || (_P.state != PlotState.BUILT && _P.state != PlotState.DAMAGED)) continue;
        if (_wx >= _P.def.pos[0] - 1 && _wx <= _P.def.pos[0] + _P.def.w && _wy >= _P.def.pos[1] - 1 && _wy <= _P.def.pos[1] + _P.def.h) return _P;
    }
    return undefined;
}

/// @function npc_life_store_tile(npc, type)
/// @description The nearest `storage` anchor tile of the town's standing plots of `type` (the granary), from the person's work tile.
/// @returns {Array|Undefined} [tile x, tile y]
function npc_life_store_tile(_n, _type) {
    var _T = town_get(_n.town);
    if (_T == undefined || _n.work < 0) return undefined;
    var _wx = _n.work mod NPC_TILES, _wy = _n.work div NPC_TILES;
    var _best = undefined, _bd = 100000;
    for (var _i = 0; _i < array_length(_T.plots); _i++) {
        var _P = _T.plots[_i];
        if (_P.def.type != _type || (_P.state != PlotState.BUILT && _P.state != PlotState.DAMAGED)) continue;
        var _c = _P.def.chain[clamp(_P.level, 0, array_length(_P.def.chain) - 1)];
        var _row = data_row("structures", data_get(_c, "structure", ""));
        if (_row == undefined) continue;
        var _an = data_get(_row, "anchors", []);
        for (var _a = 0; _a < array_length(_an); _a++) {
            if (_an[_a].type != "storage") continue;
            var _tx = _P.def.pos[0] + _c.dx + _an[_a].at[0], _ty = _P.def.pos[1] + _c.dy + _an[_a].at[1];
            var _d = point_distance(_wx, _wy, _tx, _ty);
            if (_d < _bd) { _bd = _d; _best = [_tx, _ty]; }
        }
    }
    return _best;
}

/// @function npc_life_wood_next(state, beats)
/// @description The woodcutter's trip to a tree (Step 51c), one beat = 1.6 s: 0 rest and choose a tree (2 beats), 1 walk to it
///              (ends on arrival), 2 chop it down (6 beats), 3 lift a log (1 beat), 4 carry it to the log pile (ends on arrival),
///              5 set it down (1 beat), 6 walk back (ends on arrival). The states that end by time are decided here. Pure.
/// @returns {Real} The state after this check
function npc_life_wood_next(_st, _beats) {
    if (_st == 0 && _beats >= 2) return 1;
    if (_st == 2 && _beats >= 6) return 3;
    if (_st == 3 && _beats >= 1) return 4;
    if (_st == 5 && _beats >= 1) return 6;
    return _st;
}

/// @function npc_life_tree_name(name)
/// @returns {Bool} True for the trees a woodcutter fells: oak, pine, birch. Pure.
function npc_life_tree_name(_name) {
    return string_pos("oak_", _name) == 1 || string_pos("pine_", _name) == 1 || string_pos("birch_", _name) == 1;
}

/// @function npc_life_find_tree(npc, k)
/// @description A standing tree of the world near the person's work tile for their k-th trip: the trees within 45-60 tiles are listed
///              once a day (nearest first, a hash picks among the nearest 8), and nobody else's tree is taken. A tree is never
///              chosen twice: a felled one is removed from the list.
/// @returns {Array|Undefined} [tile x, tile y]
function npc_life_find_tree(_n, _k) {
    if (!variable_global_exists("__yard")) global.__yard = {};
    var _G = global.__yard;
    var _day = clock_day_index();
    var _e = _G[$ "trees_" + _n.town];
    var _M = world_maps_map();
    if (_M == undefined) return undefined;
    // the list is made again when the day changes, and also when every listed tree has been claimed (a list made while the chunks
    // around the yard were still loading is short, and a claim is lost when a body is dropped mid-trip), at most every 15 minutes
    var _stale = (_e == undefined) ? true : (_e.day != _day || (_e.used >= array_length(_e.list) && clock_total() - _e.built >= 15));
    if (_stale) {
        _e = { day: _day, list: [], taken: {}, used: 0, built: clock_total() };
        var _wx = _n.work mod NPC_TILES, _wy = _n.work div NPC_TILES;
        var _all = [];
        // a town clears the land round its yard (6 trees within 18 tiles at Mossbrook), so the search reaches further: 45 tiles,
        // then 60, then 90 when the nearer ring holds fewer than 8 standing trees (a woodcutter walks further out before he gives up)
        var _rs = [45, 60, 90];
        for (var _ri = 0; _ri < array_length(_rs) && array_length(_all) < 8; _ri++) {
            var _r = _rs[_ri];
            array_resize(_all, 0);
            for (var _y = _wy - _r; _y <= _wy + _r; _y++) {
                for (var _x = _wx - _r; _x <= _wx + _r; _x++) {
                    var _id = map_get_object(_M, _x, _y);
                    if (_id == 0 || !npc_life_tree_name(map_prop_name(_id))) continue;
                    var _d = point_distance(_wx, _wy, _x, _y);
                    if (_d <= _r) array_push(_all, [_d, _x, _y]);
                }
            }
        }
        array_sort(_all, function(_p, _q) { return (_p[0] != _q[0]) ? (_p[0] - _q[0]) : ((_p[2] != _q[2]) ? (_p[2] - _q[2]) : (_p[1] - _q[1])); });
        _e.list = _all;
        _G[$ "trees_" + _n.town] = _e;
    }
    var _cnt = array_length(_e.list);
    if (_cnt == 0) return undefined;
    var _first = rng_hash(_n.npc_id, _k, 5207) mod min(8, _cnt);
    for (var _i = 0; _i < _cnt; _i++) {
        var _t = _e.list[(_first + _i) mod _cnt];
        var _key = string(_t[2] * NPC_TILES + _t[1]);
        if (_e.taken[$ _key] == true) continue;
        _e.taken[$ _key] = true;
        _e.used += 1;
        return [_t[1], _t[2]];
    }
    return undefined;
}

/// @function npc_life__who(record)
/// @returns {String} "Name (#id, job)" for the log
function npc_life__who(_n) {
    return _n.name + " (#" + string(_n.npc_id) + ", " + _n.job + ")";
}

/// @function npc__who_aid(aid)
/// @returns {String} "Name (#id, job)" of the person a body belongs to (the id alone when unknown)
function npc__who_aid(_aid) {
    var _n = npc_get(_aid);
    return (_n == undefined) ? ("#" + string(_aid)) : npc_life__who(_n);
}

/// @function npc_life_fell_tree(npc, tree)
/// @description The tree comes down: its tile becomes a stump (a journaled world change, like every edit of the world) and it
///              leaves the day's list. Returns false when the tile no longer holds a tree.
/// @returns {Bool}
function npc_life_fell_tree(_n, _tree) {
    var _M = world_maps_map();
    if (_M == undefined) return false;
    var _old = map_get_object(_M, _tree[0], _tree[1]);
    var _e = global.__yard[$ "trees_" + _n.town];
    if (_e != undefined) for (var _i = array_length(_e.list) - 1; _i >= 0; _i--) if (_e.list[_i][1] == _tree[0] && _e.list[_i][2] == _tree[1]) array_delete(_e.list, _i, 1);
    if (_old == 0 || !npc_life_tree_name(map_prop_name(_old))) return false;
    var _ok = map_set_object(_M, _tree[0], _tree[1], map_prop_id("stump_1"));
    log_info("npc", npc_life__who(_n) + " fells " + map_prop_name(_old) + " at " + string(_tree[0]) + "," + string(_tree[1]) + ": " + (_ok ? "stump" : "REFUSED"));
    return _ok;
}

/// @function npc_life_clear_stump(npc, tree)
/// @description The stump is dug out and carried away: the tile is empty again and listed for the foresters to plant.
function npc_life_clear_stump(_n, _tree) {
    var _M = world_maps_map();
    if (_M == undefined) return;
    var _was = (map_get_object(_M, _tree[0], _tree[1]) == map_prop_id("stump_1"));
    var _ok = _was && map_set_object(_M, _tree[0], _tree[1], 0);
    log_info("npc", npc_life__who(_n) + " clears the stump at " + string(_tree[0]) + "," + string(_tree[1]) + ": " + (_ok ? "gone" : (_was ? "REFUSED" : "no stump there")));
    town_forest_note_cleared(_n.town, _tree[0], _tree[1]);
}

/// @function npc_life_wood_walk(actor, record, agent, beat, state, home_px, home_py)
/// @description Step 51c: a woodcutter walks to a tree of the forest, chops it down, lifts a log, carries it to the yard's log pile,
///              sets it down and walks back. Nobody is placed. With no tree in reach the old yard-stump work is used.
/// @returns {Bool} True when the body is doing it, false to fall back to the stump work
function npc_life_wood_walk(_a, _n, _g, _beat, _Y, _hx, _hy) {
    var _pile = npc_life_yard_pile(_n);
    if (_Y[$ "tree"] == undefined) _Y.tree = undefined;
    if (_Y[$ "stump"] == undefined) _Y.stump = undefined;
    if (_Y.st > 6) { _Y.st = 0; _Y.beats = 0; }
    if (_Y[$ "plant"] == true) {                                 // helping the foresters until a tree can be had again
        var _P = _Y.pl;
        if (_P.beat != _beat) { _P.beat = _beat; _P.beats += 1; }
        npc_life_plant_walk(_a, _n, _g, _beat, _P, _hx, _hy);
        if (_P.done) { _Y.plant = false; _Y.trips = _P.trips; _Y.st = 0; _Y.beats = 0; }
        return true;
    }
    var _next = npc_life_wood_next(_Y.st, _Y.beats);
    if (_next != _Y.st) {
        if (_Y.st == 3 && _next == 4 && _Y[$ "stump"] != undefined) { npc_life_clear_stump(_n, _Y.stump); _Y.stump = undefined; }    // the stump is dug out as the log is lifted
        _Y.st = _next; _Y.beats = 0;
    }
    var _carry = (_Y.st == 3 || _Y.st == 4 || _Y.st == 5);
    if (_carry != _Y.carry) { _Y.carry = _carry; npc_life__carry(_a, _carry, _n.job); }
    switch (_Y.st) {
        case 0:                                                  // a breath at the yard, then a tree is chosen
            if (!npc_life_goto(_a, _g, _hx, _hy)) { _a.clip_ovr = -1; return true; }
            _a.vel_x = 0; _a.vel_y = 0;
            npc_life__play(_a, _g, "interact", _beat);
            if (_Y.beats >= 2 - 1 && _Y.tree == undefined) {
                _Y.tree = npc_life_find_tree(_n, _Y.trips);
                if (_Y.tree == undefined) {                      // no tree within 90 tiles: he helps to plant (the foresters' work)
                    _Y.plant = true; _Y.pl = { st: 0, beats: 0, beat: _beat, spot: undefined, trips: _Y.trips, done: false };
                    _Y.st = 0; _Y.beats = 0;
                    return true;
                }
            }
            break;
        case 1:                                                  // out to the tree (the tile south of its trunk)
            _a.clip_ovr = -1;
            if (_Y.tree == undefined) { _Y.st = 0; _Y.beats = 0; break; }
            if (npc_life_goto(_a, _g, (_Y.tree[0] + 0.5) * TILE, (_Y.tree[1] + 1.5) * TILE)) { _Y.st = 2; _Y.beats = 0; }
            else if (npc_life_goto_aborted(_g)) { _Y.tree = undefined; _Y.st = 6; _Y.beats = 0; }      // could not get out: back to the yard, another tree next time
            break;
        case 2:                                                  // chop
            _a.vel_x = 0; _a.vel_y = 0;
            if (_a.facing != ActorFacing.UP) actor_turn(_a, ActorFacing.UP);
            npc_life__play(_a, _g, "attack_melee", _beat);
            if (_Y.beats >= 5 && _Y.tree != undefined) { npc_life_fell_tree(_n, _Y.tree); _Y.stump = _Y.tree; _Y.tree = undefined; }
            break;
        case 3:                                                  // dig out the stump and shoulder it with the log
            _a.vel_x = 0; _a.vel_y = 0;
            npc_life__play(_a, _g, "pickup", _beat);
            break;
        case 4:                                                  // the log to the yard store
            _a.clip_ovr = -1;
            if (npc_life_goto(_a, _g, (_pile >= 0) ? (_pile mod NPC_TILES + 0.5) * TILE : _hx, (_pile >= 0) ? (_pile div NPC_TILES + 1.5) * TILE : _hy, 8)) { _Y.st = 5; _Y.beats = 0; }
            break;
        case 5:
            _a.vel_x = 0; _a.vel_y = 0;
            npc_life__play(_a, _g, "interact", _beat);
            break;
        default:                                                 // back to the yard
            _a.clip_ovr = -1;
            if (npc_life_goto(_a, _g, _hx, _hy)) { _Y.st = 0; _Y.beats = 0; _Y.trips += 1; }
    }
    if (_Y.st == 0 && _Y.beats >= 1 && _Y.tree != undefined) { _Y.st = 1; _Y.beats = 0; }
    return true;
}

/// @function npc_life_farm_walk(actor, record, agent, beat, state, home_px, home_py)
/// @description Step 51d: farmers work their field by the crop calendar (sow, weed, inspect, cut, turn the stubble), carry the
///              sheaves of the harvest to the granary and set them down; the miller fetches a sack from the granary to the mill.
/// @returns {Bool} True when the body is doing it
function npc_life_farm_walk(_a, _n, _g, _beat, _Y, _hx, _hy) {
    var _store = npc_life_store_tile(_n, "granary");
    if (_n.job == "miller") {
        var _mill = npc_life_plot_at(_n, "mill");
        if (_mill == undefined || _store == undefined || !is_array(_mill.def.door)) return false;
        var _dx = (_mill.def.door[0] + 0.5) * TILE, _dy = (_mill.def.door[1] + 0.5) * TILE;
        var _sx = (_store[0] + 0.5) * TILE, _sy = (_store[1] + 0.5) * TILE;
        switch (_Y.st) {
            case 0:                                              // at the mill door: milling (the stones are inside; nobody is placed there)
                if (!npc_life_goto(_a, _g, _dx, _dy)) { _a.clip_ovr = -1; break; }
                _a.vel_x = 0; _a.vel_y = 0;
                npc_life__play(_a, _g, "interact", _beat);
                if (_Y.beats >= 6) { _Y.st = 1; _Y.beats = 0; }
                break;
            case 1:
                _a.clip_ovr = -1;
                if (npc_life_goto(_a, _g, _sx, _sy)) { _Y.st = 2; _Y.beats = 0; }
                break;
            case 2:                                              // lift a sack
                _a.vel_x = 0; _a.vel_y = 0;
                npc_life__play(_a, _g, "pickup", _beat);
                if (!_Y.carry) { _Y.carry = true; npc_life__carry(_a, true, _n.job); }
                if (_Y.beats >= 1) { _Y.st = 3; _Y.beats = 0; }
                break;
            default:
                _a.clip_ovr = -1;
                if (npc_life_goto(_a, _g, _dx, _dy)) {
                    _Y.st = 0; _Y.beats = 0;
                    if (_Y.carry) { _Y.carry = false; npc_life__carry(_a, false, _n.job); }
                }
        }
        return true;
    }
    var _F = npc_life_plot_at(_n, "field");
    if (_F == undefined) return false;
    var _c = _F.def.chain[clamp(_F.level, 0, array_length(_F.def.chain) - 1)];
    var _stage = town_farm_stage(town_farm_phase(clock_day_index(), _n.town + ":" + string(_F.def.id)));
    // a lane cell (even column) of the field for this trip; harvest walks the rows from the left
    var _k = rng_hash(_n.npc_id, _Y.trips, 6121);
    var _lx = (_k mod max(1, _c.w div 2)) * 2, _ly = (_k div 8) mod max(1, _c.h);
    var _cx = (_F.def.pos[0] + _c.dx + _lx + 0.5) * TILE, _cy = (_F.def.pos[1] + _c.dy + _ly + 0.5) * TILE;
    var _work = (_stage == 3) ? "attack_melee" : ((_stage == 2) ? "interact" : "pickup");
    var _beats = (_stage == 2) ? 2 : 3;
    var _haul = (_stage == 3 && _store != undefined);
    switch (_Y.st) {
        case 0:                                                  // a short rest at the door, then out to the rows
            _a.vel_x = 0; _a.vel_y = 0;
            npc_life__play(_a, _g, "interact", _beat);
            if (_Y.beats >= 2) { _Y.st = 1; _Y.beats = 0; }
            break;
        case 1:
            _a.clip_ovr = -1;
            if (npc_life_goto(_a, _g, _cx, _cy)) { _Y.st = 2; _Y.beats = 0; }
            break;
        case 2:                                                  // the stage's work: sow, weed, look, cut, turn the soil
            _a.vel_x = 0; _a.vel_y = 0;
            npc_life__play(_a, _g, _work, _beat);
            if (_Y.beats >= _beats) { _Y.st = _haul ? 3 : 6; _Y.beats = 0; if (_haul && !_Y.carry) { _Y.carry = true; npc_life__carry(_a, true, _n.job); } }
            break;
        case 3:                                                  // a sheaf in the arms, on to the granary
            _a.clip_ovr = -1;
            if (npc_life_goto(_a, _g, (_store[0] + 0.5) * TILE, (_store[1] + 0.5) * TILE)) { _Y.st = 4; _Y.beats = 0; }
            break;
        case 4:                                                  // set it down
            _a.vel_x = 0; _a.vel_y = 0;
            npc_life__play(_a, _g, "interact", _beat);
            if (_Y.beats >= 1) { _Y.st = 6; _Y.beats = 0; if (_Y.carry) { _Y.carry = false; npc_life__carry(_a, false, _n.job); } }
            break;
        default:                                                 // back to the door
            _a.clip_ovr = -1;
            if (npc_life_goto(_a, _g, _hx, _hy)) { _Y.st = 0; _Y.beats = 0; _Y.trips += 1; }
    }
    return true;
}

/// @function npc_life_plant_walk(actor, record, agent, beat, state, home_px, home_py)
/// @description Step 51e: planting. Rest a moment at the yard, choose a place (a tile a woodcutter cleared first; every third trip a bed
///              of the grove; else open ground 14-44 tiles out and at least 10 tiles from any building), walk there, kneel, plant,
///              walk back. `state` is the worker's walk state (st, beats, spot, trips); `state.done` is set on each return to the yard.
///              A woodcutter who finds no tree to fell does this too, with a state of his own. Nobody is placed.
/// @returns {Bool} True
function npc_life_plant_walk(_a, _n, _g, _beat, _Y, _hx, _hy) {
    if (_Y[$ "spot"] == undefined) _Y.spot = undefined;
    switch (_Y.st) {
        case 0:                                              // a short rest at the work place, then a place to plant is chosen
            _a.vel_x = 0; _a.vel_y = 0;
            npc_life__play(_a, _g, "interact", _beat);
            if (_Y.beats >= 2) {
                var _t = town_forest_take_cleared(_n.town);                // where a woodcutter dug out a stump: a real sapling
                if (_t != undefined) _Y.spot = [_t[0], _t[1], true];
                else {
                    var _k = rng_hash(_n.npc_id, _Y.trips, clock_day_index());
                    var _gc = ((_Y.trips mod 3) == 0) ? npc_life_grove_cell(_n, _Y.trips) : undefined;       // now and then a bed of the grove
                    if (_gc != undefined) _Y.spot = [_gc[0], _gc[1], false];
                    else {
                        var _fs = town_forest_plant_spot(_n.town, _n.work mod NPC_TILES, _n.work div NPC_TILES, _k);      // open ground away from the buildings
                        if (_fs != undefined) _Y.spot = [_fs[0], _fs[1], true];
                        else {
                            _gc = npc_life_grove_cell(_n, _Y.trips);
                            if (_gc != undefined) _Y.spot = [_gc[0], _gc[1], false];
                        }
                    }
                }
                if (_Y.spot != undefined) log_info("npc", npc_life__who(_n) + " sets out to plant at " + string(_Y.spot[0]) + "," + string(_Y.spot[1]) + " (" + ((_t != undefined) ? "a cleared stump" : (_Y.spot[2] ? "open ground" : "the grove")) + ")");
                if (_Y.spot == undefined) {                                  // nowhere to plant: back to the caller
                    log_once("plant." + string(_n.npc_id), LogLevel.WARN, "npc", npc_life__who(_n) + " finds no place to plant near " + _n.town + " (no loaded open ground 14-44 tiles out, 10 from the buildings)");
                    _Y.beats = 0; _Y.done = true; break;
                }
                _Y.st = 1; _Y.beats = 0;
            }
            break;
        case 1:
            _a.clip_ovr = -1;
            if (_Y.spot == undefined) { _Y.st = 0; _Y.beats = 0; break; }
            if (npc_life_goto(_a, _g, (_Y.spot[0] + 0.5) * TILE, (_Y.spot[1] + (_Y.spot[2] ? 1.5 : 0.5)) * TILE)) { _Y.st = 2; _Y.beats = 0; }
            else if (npc_life_goto_aborted(_g)) { _Y.spot = undefined; _Y.st = 3; _Y.beats = 0; }       // held up: back to the yard, another place next time
            break;
        case 2:                                              // kneel and plant
            npc_life__play(_a, _g, "pickup", _beat);
            if (_Y.beats >= 3) {
                if (_Y.spot != undefined) {
                    var _planted = _Y.spot[2] ? town_forest_plant_real(_n.town, _Y.spot[0], _Y.spot[1]) : true;
                    log_info("npc", npc_life__who(_n) + " plants at " + string(_Y.spot[0]) + "," + string(_Y.spot[1]) + " (" + (_Y.spot[2] ? "open ground" : "the grove") + "): " + (_planted ? "done" : "REFUSED, the tile is taken or not loaded"));
                }
                _Y.spot = undefined; _Y.st = 3; _Y.beats = 0; _Y.trips += 1;
            }
            break;
        default:
            _a.clip_ovr = -1;
            if (npc_life_goto(_a, _g, _hx, _hy)) { _Y.st = 0; _Y.beats = 0; _Y.done = true; }
    }
    return true;
}

/// @function npc_life_work_walk(actor, record, agent, beat)
/// @description Step 51c: the work of people who move about. Woodcutters: chop at the stump, lift a log, carry it to the log pile,
///              set it down, walk back. Foresters: walk to a free cell of the grove, plant, walk back. Builders: walk to the
///              open site and hammer. Everyone walks on nav paths.
/// @returns {Bool} True when the body is doing one of these (the caller does not pose it)
function npc_life_work_walk(_a, _n, _g, _beat) {
    if (_n.act == "fight_fire") return fire_walk(_a, _n, _g, _beat);        // Step 54
    if (_n.act == "haul") return fire_haul_walk(_a, _n, _g, _beat);         // Step 54: hauling for their burnt workplace
    var _hs = _g[$ "hs"];
    if (_hs != undefined && _hs.carry) { _hs.carry = false; npc_life__carry(_a, false, "woodcutter"); }
    var _builder = (_n.job == "builder");
    if (_n.act != "work" || !(_builder || npc_life_yard_job(_n))) return false;
    var _Y = _g[$ "ys"];
    if (_Y == undefined) { _Y = { st: 0, beats: 0, beat: _beat, carry: false, trips: 0, site: -1 }; _g.ys = _Y; }
    if (_Y.beat != _beat) { _Y.beat = _beat; _Y.beats += 1; }
    var _home = npc__spot(_n);
    if (_home == undefined) return false;
    var _hx = (_home[0] + 0.5) * TILE, _hy = (_home[1] + 0.5) * TILE;
    // builders: the open site, else the usual place
    if (_builder) {
        var _S = town_build_site_of(_n.npc_id);
        if (_S == undefined) { if (_Y.site >= 0) { _Y.site = -1; npc_life__carry(_a, false, _n.job); } return false; }
        var _sx = (_S.x + 0.5) * TILE, _sy = (_S.y + 0.5) * TILE;
        if (_Y.site < 0) _Y.site = 1;
        if (!npc_life_goto(_a, _g, _sx, _sy)) { _a.clip_ovr = -1; return true; }
        npc_life__play(_a, _g, "attack_melee", _beat);
        return true;
    }
    if (_n.job == "farmer" || _n.job == "miller") return npc_life_farm_walk(_a, _n, _g, _beat, _Y, _hx, _hy);
    if (_n.job == "woodcutter" && npc_life_wood_walk(_a, _n, _g, _beat, _Y, _hx, _hy)) return true;
    if (_n.job == "forester") return npc_life_plant_walk(_a, _n, _g, _beat, _Y, _hx, _hy);
    var _pile = npc_life_yard_pile(_n);
    var _px = (_pile >= 0) ? (_pile mod NPC_TILES + 0.5) * TILE : _hx, _py = (_pile >= 0) ? (_pile div NPC_TILES + 1.5) * TILE : _hy;   // one tile south: the pile is solid
    var _next = npc_life_yard_next(_Y.st, _Y.beats, _pile >= 0);
    if (_next != _Y.st) { _Y.st = _next; _Y.beats = 0; }
    var _carry = (_Y.st == 1 || _Y.st == 2 || _Y.st == 3);
    if (_carry != _Y.carry) { _Y.carry = _carry; npc_life__carry(_a, _carry, _n.job); }
    switch (_Y.st) {
        case 0:
            _a.vel_x = 0; _a.vel_y = 0;
            if (_a.facing != ActorFacing.UP) actor_turn(_a, ActorFacing.UP);                 // the stump is north of the work tile
            npc_life__play(_a, _g, "attack_melee", _beat);
            break;
        case 1:
            _a.vel_x = 0; _a.vel_y = 0;
            npc_life__play(_a, _g, "pickup", _beat);
            break;
        case 2:
            _a.clip_ovr = -1;
            if (npc_life_goto(_a, _g, _px, _py, 8)) { _Y.st = 3; _Y.beats = 0; }
            break;
        case 3:
            _a.vel_x = 0; _a.vel_y = 0;
            npc_life__play(_a, _g, "interact", _beat);
            break;
        default:
            _a.clip_ovr = -1;
            if (npc_life_goto(_a, _g, _hx, _hy)) { _Y.st = 0; _Y.beats = 0; }
    }
    return true;
}

/// @function npc_life_pose(actor)
/// @description Idle brain: a sleeper or sitter is put on its bed or seat, and the activity's clip is played. Woodcutters,
///              foresters and builders at work walk about (npc_life_work_walk, Step 51c); everyone else is placed.
function npc_life_pose(_a) {
    var _n = npc_get(_a.aid);
    var _g = sim_agent(_a.aid);
    if (_n == undefined || _g == undefined || _g.act == undefined || (_g.act.kind != "idle_at" && _g.act.kind != AIACT_KIND)) { _a.clip_ovr = -1; return; }
    var _beat = (current_time + _a.aid * 137) div 1600;               // cosmetic: not everyone in step
    if (npc_life_work_walk(_a, _n, _g, _beat)) return;
    if (npc_life_yard_job(_n)) {                                     // a load in the hands never outlives the work
        var _L = _a.anim.layered ? _a.anim.look : undefined;
        if (_L != undefined && anim_look_has_layer(_L, npc_life_carry_layer(_n.job))) npc_life__carry(_a, false, _n.job);
    }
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
