// scr_npc_death (IDE folder Society) — Step 48: one way to die. On screen `actor_killed` runs the pipeline; off screen
// the Step 45 resolver's casualties do (`sim_fight_resolved`). Essential people are downed instead. Corpse, loot,
// `npc_died`, mourning, vacancy. Docs: docs/systems/npc_lifecycle.md. State is saved by scr_town_life.

#macro NPCDEATH_OWNER "npc_death"
#macro NPCDEATH_SALT 4811

/// @function npc_death_init()
/// @description After npc_init, sim_init, chron_init and town_life_init.
function npc_death_init() {
    global.__npcdeath = {
        pend: {}, pend_n: 0, deaths: 0, adv_deaths: 0, trade_deaths: 0, downed: 0,
        down_min: data_bal("npcprog.essential_down_min", 60), wake: data_bal("npcprog.essential_wake_hp", 0.25),
        item_chance: data_bal("npcprog.corpse_item_chance", 0.5), mourn_min: data_bal("morale.mourn_days", 2) * 1440,
        skip: data_bal("morale.skip_work_chance", 0.3), mourn_max: data_bal("morale.mourners_max", 8)
    };
    evt_on("actor_died", NPCDEATH_OWNER, npc_death__on_died);
    evt_on("actor_killed", NPCDEATH_OWNER, npc_death__on_killed);
    evt_on("sim_fight_resolved", NPCDEATH_OWNER, npc_death__on_fight);
    sim_hook_register("npc_wake", "coarse", 106, npc_death__wake_hook);
}

/// @function npc_death_shutdown()
function npc_death_shutdown() {
    if (variable_global_exists("__npcdeath")) evt_off_owner(NPCDEATH_OWNER);
}

/// @function npc_essential_locked(record)
/// @returns {Bool} This person cannot die yet (their `essential_until` flag is not set)
function npc_essential_locked(_n) {
    if (_n == undefined || _n.tier != NpcTier.ESSENTIAL) return false;
    if (_n.def_id == "") return true;
    var _row = global.__npc.named_by[$ _n.def_id];
    var _flag = (_row == undefined) ? "" : string(data_get(_row, "essential_until", ""));
    if (_flag == "") return true;
    var _v = story_flag_get(_flag);
    return _v == undefined || _v == false || _v == 0;
}

/// @function npc_death_downed(record)
/// @returns {Bool}
function npc_death_downed(_n) { return global.__townlife.down[$ string(_n.npc_id)] != undefined; }

/// Takes an essential person out of the fight for a while.
function npc_death__down(_n) {
    var _D = global.__npcdeath;
    var _key = string(_n.npc_id);
    if (global.__townlife.down[$ _key] != undefined) return;
    global.__townlife.down[$ _key] = clock_total() + _D.down_min;
    _D.downed += 1;
    var _g = sim_agent(_n.npc_id);
    if (_g == undefined) return;
    var _a = _g.body ? actor_get(_g.aid) : undefined;
    if (_a != undefined) actor_set_hp(_a, 1);
    else sim_agent_set_hpf(_g, 0.05, clock_total());
}

/// @function npc_death_blow(target_actor, amount)
/// @description combat_deal: the damage an essential person may take (never the last point of health).
/// @returns {Real}
function npc_death_blow(_t, _amt) {
    var _n = npc_get(_t.aid) ?? npc_by_def(_t.def_id);
    if (!npc_essential_locked(_n)) return _amt;
    var _most = max(0, actor_get_hp(_t) - 1);
    if (_amt < _most) return _amt;
    npc_death__down(_n);
    return _most;
}

/// Wakes downed essential people.
function npc_death__wake_hook(_now, _state) {
    var _down = global.__townlife.down;
    var _keys = variable_struct_get_names(_down);
    array_sort(_keys, true);
    for (var _i = 0; _i < array_length(_keys); _i++) {
        if (_down[$ _keys[_i]] > _now) continue;
        variable_struct_remove(_down, _keys[_i]);
        var _g = sim_agent(real(_keys[_i]));
        if (_g == undefined) continue;
        var _a = _g.body ? actor_get(_g.aid) : undefined;
        if (_a != undefined) actor_set_hp(_a, max(1, actor_get_hp_max(_a) * global.__npcdeath.wake));
        else sim_agent_set_hpf(_g, global.__npcdeath.wake, _now);
    }
    return true;
}

// =====================================================================================
// The pipeline
// =====================================================================================

/// @function npc_apply_casualty(npc_id, cause, killer_id, ctx)
/// @description The one entry point of a death (once per person). ctx (optional) {abstract, px, py, map_id, corpse}
///              where corpse is a combat corpse id already made on screen.
///              Steps 53 (raids) and 54 (fire) call it directly.
/// @returns {Bool} True when the person died now
function npc_apply_casualty(_id, _cause, _killer, _ctx = undefined) {
    var _D = global.__npcdeath;
    var _n = npc_get(_id);
    if (_n == undefined || _n.dead) return false;
    if (npc_essential_locked(_n)) {
        npc_death__down(_n);
        if (npc_fallout_is_hero_kill(_id, _killer)) ui_toast(T("grudge.msg.spared", [_n.name]), "warn");       // Step 55: no crime
        return false;
    }
    var _abstract = (_ctx != undefined) ? data_get(_ctx, "abstract", false) : false;
    var _g = sim_agent(_id);
    var _a = actor_get(_id);
    var _px = 0, _py = 0, _map = WMAPS_OVERWORLD;
    if (_ctx != undefined && _ctx[$ "px"] != undefined) { _px = _ctx.px; _py = _ctx.py; _map = _ctx.map_id; }
    else if (_a != undefined) { _px = _a.pos_x; _py = _a.pos_y; _map = _a.map_id; }
    else if (_g != undefined) { sim_agent_sync_pos(_g, clock_total()); _px = _g.px; _py = _g.py; _map = _g.map_id; }
    else {
        var _T0 = town_get(_n.town);
        if (_T0 != undefined) { _px = _T0.plan.centre[0] * TILE; _py = _T0.plan.centre[1] * TILE; }
    }
    var _uid = (_ctx != undefined) ? data_get(_ctx, "corpse", -1) : -1;
    npc_fallout_inherit(_n);                                 // Step 55: a keeper's purse goes to the family first
    if (_a != undefined && _a.alive) actor_destroy(_a);      // killed by rule, not by a blow: the standing body goes
    npc_goal_forget(_n);                                    // leaves a party and drops the plan
    _n.dead = true;
    _D.deaths += 1;
    var _c = global.__npc.class_by[$ _n.cls];
    if (_c != undefined && _c.mode == "adventurer") _D.adv_deaths += 1;
    else _D.trade_deaths += 1;
    if (_uid < 0 && _map == WMAPS_OVERWORLD) _uid = npc_death__corpse(_n, _px, _py, _map, _killer);
    if (_uid >= 0) npc_death__remains(_n, _uid, _px, _py, _map);
    var _p = evt_scratch();
    _p.npc_id = _id; _p.reason = "killed";
    evt_emit("npc_removed", _p);                            // the Sim forgets the agent
    var _q = { npc_id: _id, town_id: _n.town, npc_tier: _n.tier, cause: _cause, killer_id: _killer,
        pos: [_px, _py], guild_member: guild_npc_is_member(_id) };   // Step 56: registered at a guild hall
    _q[$ "abstract"] = _abstract;
    evt_emit("npc_died", _q);
    npc_death__mourn(_n);
    town_life_on_death(_n, _cause);
    if (_n.tier != NpcTier.GENERIC) npc_death_chron(_n.town, "death", "chron.npc.death", [_n.name], 3);
    return true;
}

/// A corpse for somebody who fell without one (off screen, or the console).
function npc_death__corpse(_n, _px, _py, _map, _killer) {
    var _look = npc_look(_n);
    corpse__make_room(_map, _px, _py);
    var _uid = global.__combat.c_next_uid;
    var _kind = (npc_get(_killer) != undefined) ? CombatCredit.NPC : CombatCredit.NONE;
    combat__corpse_put(NPC_DEF, _n.level, _px, _py, _map, clock_total(), _kind, _killer, _n.npc_id,
        (_look == undefined) ? undefined : util_deep_copy(_look.layers), (_look == undefined) ? undefined : util_struct_copy(_look.tints), 0);
    evt_emit("corpse_created", { corpse_id: _uid });
    return _uid;
}

/// Marks the corpse as a person's and puts their crowns (all) and things (half) on it.
function npc_death__remains(_n, _uid, _px, _py, _map) {
    var _c = global.__npc.class_by[$ _n.cls];
    corpse_set_npc(_uid, { id: _n.npc_id, cls: _n.cls, level: _n.level, name: _n.name, town: _n.town, def: _n.def_id,
        job: _n.job, traits: util_deep_copy(_n.traits), bio: npc_fallen_bio_key(_n), tier: _n.tier });       // Step 55
    var _stacks = [];
    var _gear = npc_equipment(_n);
    var _seed = rng_hash(sim_seed(), _n.npc_id, NPCDEATH_SALT);
    for (var _i = 0; _i < array_length(_gear); _i++) {
        if (rng_hash01(_seed, _i, NPCDEATH_SALT) >= global.__npcdeath.item_chance || item_def(_gear[_i]) == undefined) continue;
        var _st = item_create(_gear[_i], 1);
        if (_st != undefined) array_push(_stacks, _st);
    }
    loot_corpse_put(_uid, _n.gold, _stacks, _map, _px, _py);
    _n.gold = 0;
}

/// Household and co-workers grieve: needs drop now, and for two days work is sometimes skipped.
function npc_death__mourn(_dead) {
    var _D = global.__npcdeath;
    var _L = npc_town_list(_dead.town);
    var _until = clock_total() + _D.mourn_min;
    var _count = 0;
    var _J = global.__npc.job_by[$ _dead.job];
    for (var _i = 0; _i < array_length(_L) && _count < _D.mourn_max; _i++) {
        var _n = _L[_i];
        if (_n.dead || _n == _dead) continue;
        var _home = _dead.hh >= 0 && _n.hh == _dead.hh;
        var _work = _dead.work >= 0 && _n.work >= 0 && _n.job == _dead.job && _J != undefined && !_J.guard;
        if (!_home && !_work) continue;
        _count += 1;
        global.__townlife.mourn[$ string(_n.npc_id)] = _until;
        _n.needs[NpcNeed.SOCIAL] = max(0, _n.needs[NpcNeed.SOCIAL] - 30);
        _n.needs[NpcNeed.SAFETY] = max(0, _n.needs[NpcNeed.SAFETY] - 10);
        _n.needs[NpcNeed.PURPOSE] = max(0, _n.needs[NpcNeed.PURPOSE] - 20);
    }
    // Step 49: relatives and friends (strength >= relations.friend_mourn) grieve too; rivals feel nothing
    var _extra = [];
    npc_rel_mourners(_dead, _extra);
    for (var _x = 0; _x < array_length(_extra) && _count < _D.mourn_max; _x++) {
        var _m = _extra[_x];
        var _was = global.__townlife.mourn[$ string(_m.npc_id)];
        if (_was != undefined && _was >= _until) continue;
        _count += 1;
        global.__townlife.mourn[$ string(_m.npc_id)] = _until;
        _m.needs[NpcNeed.SOCIAL] = max(0, _m.needs[NpcNeed.SOCIAL] - 30);
        _m.needs[NpcNeed.SAFETY] = max(0, _m.needs[NpcNeed.SAFETY] - 10);
        _m.needs[NpcNeed.PURPOSE] = max(0, _m.needs[NpcNeed.PURPOSE] - 20);
    }
}

/// @function npc_mourning(record, now)
/// @returns {Bool}
function npc_mourning(_n, _now) {
    var _u = global.__townlife.mourn[$ string(_n.npc_id)];
    return _u != undefined && _u > _now;
}

/// @function npc_mourning_skips(record, now)
/// @returns {Bool} A mourner stays home from work today
function npc_mourning_skips(_n, _now) {
    return npc_mourning(_n, _now) && rng_hash01(rng_hash(sim_seed(), _n.npc_id, NPCDEATH_SALT), _now div 1440, SIM_SALT) < global.__npcdeath.skip;
}

/// @function npc_death_chron(town_id, type, key, args, significance)
function npc_death_chron(_town, _type, _key, _args, _sig) {
    var _T = town_get(_town);
    var _region = "";
    if (_T != undefined && world_maps_active()) _region = world_region(world_region_at(_T.plan.centre[0], _T.plan.centre[1])).id;
    chron_add(_type, _region, _town, _key, _args, _sig);
}

// =====================================================================================
// Events
// =====================================================================================

/// A body died. actor_killed follows at once in normal play; the console `kill` path is flushed at the end of the frame.
function npc_death__on_died(_pl) {
    if (_pl[$ "abstract"] == true || npc_get(_pl.aid) == undefined) return;
    global.__npcdeath.pend[$ string(_pl.aid)] = { px: _pl.pos_x, py: _pl.pos_y, map_id: _pl.map_id };
    global.__npcdeath.pend_n += 1;
}

function npc_death__on_killed(_pl) {
    if (_pl[$ "abstract"] == true) return;
    npc_prog_on_killed(_pl);
    var _key = string(_pl.victim_id);
    var _ctx = global.__npcdeath.pend[$ _key];
    if (_ctx == undefined) return;
    variable_struct_remove(global.__npcdeath.pend, _key);
    global.__npcdeath.pend_n -= 1;
    var _uid = combat_corpse_of(_pl.victim_id);
    if (_uid >= 0) _ctx.corpse = _uid;
    npc_apply_casualty(_pl.victim_id, "killed", _pl.credit.actor_id, _ctx);
}

/// @function npc_death_update()
/// @description obj_game Step: deaths that had no actor_killed (dev `kill`).
function npc_death_update() {
    var _D = global.__npcdeath;
    if (_D.pend_n <= 0) return;
    var _keys = variable_struct_get_names(_D.pend);
    array_sort(_keys, true);
    for (var _i = 0; _i < array_length(_keys); _i++) {
        var _ctx = _D.pend[$ _keys[_i]];
        var _uid = combat_corpse_of(real(_keys[_i]));
        if (_uid >= 0) _ctx.corpse = _uid;
        npc_apply_casualty(real(_keys[_i]), "dev", -1, _ctx);
    }
    _D.pend = {};
    _D.pend_n = 0;
}

/// Off-screen casualties of the Step 45 resolver. People with a body are left to the fight on screen.
function npc_death__on_fight(_pl) {
    for (var _i = 0; _i < array_length(_pl.casualties); _i++) {
        var _c = _pl.casualties[_i];
        if (npc_get(_c.id) == undefined) continue;
        var _g = sim_agent(_c.id);
        if (_g != undefined && _g.body) continue;
        npc_apply_casualty(_c.id, _pl[$ "cause"] ?? "fight", _c.killer_id, { abstract: true });      // Step 50: "ambush"
    }
}
