// scr_npc_prog (IDE folder Society) — Step 48: experience, levels, class XP sources and gear within budget. One function
// (npc_prog_kill) credits a kill, from `actor_killed` on screen and from the trip result off screen, never both.
// Docs: docs/systems/npc_lifecycle.md. Death: scr_npc_death. Replacement: scr_town_life.

/// @function npc_prog_init()
/// @description After npc_goal_init. Balance `npcprog.*`, `npc.level_cap_by_tier`.
function npc_prog_init() {
    global.__npcprog = {
        cap: data_bal("npc.level_cap_by_tier", [12, 22, 35, 55, 75]), budget: data_bal("npcprog.gear_budget", 0.6),
        share_min: data_bal("npcprog.share_min", 0.2), ranger: data_bal("npcprog.ranger_hunt_mult", 1.2),
        cleric: data_bal("npcprog.cleric_undead_mult", 1.5), escort: data_bal("npcprog.xp_per_escort", 20),
        study: data_bal("npcprog.xp_per_study_hour", 10), heal: max(1, data_bal("npcprog.xp_per_heal_hp", 5)),
        prayer: data_bal("npcprog.xp_per_prayer", 5), scout: data_bal("npcprog.xp_per_scout", 15),
        profit: max(1, data_bal("npcprog.xp_per_profit", 4)), craft: data_bal("npcprog.xp_per_craft", 20),
        gather: data_bal("npcprog.xp_per_gather", 8), produce: data_bal("npcprog.xp_per_produce", 1),
        listener: data_bal("npcprog.xp_per_listener_minute", 1), workday: data_bal("npcprog.xp_per_workday", 10),
        unlock: data_bal("npcprog.unlock_level", {}), levels: 0, xp: 0
    };
}

/// @function npc_prog_cap(record)
/// @returns {Real} Highest level the home town's tier allows (XP beyond it is kept)
function npc_prog_cap(_n) {
    var _c = global.__npcprog.cap;
    var _T = town_get(_n.town);
    var _tier = (_T == undefined) ? 1 : _T.tier;
    return _c[clamp(_tier - 1, 0, array_length(_c) - 1)];
}

/// @function npc_prog_unlocked(ability_id, level)
/// @returns {Bool} Class-kit abilities open at balance npcprog.unlock_level
function npc_prog_unlocked(_ability, _level) {
    return _level >= data_get(global.__npcprog.unlock, _ability, 1);
}

/// @function npc_prog_gain(record, amount)
/// @description Adds experience and levels up as far as the cap allows (Step 18 curve). Selftest people (id <= 0)
///              change without events.
/// @returns {Real} Levels gained
function npc_prog_gain(_n, _amount) {
    var _P = global.__npcprog;
    _amount = floor(_amount);
    if (_n == undefined || _n.dead || _amount <= 0) return 0;
    _n.xp += _amount;
    _P.xp += _amount;
    var _cap = npc_prog_cap(_n);
    var _up = 0;
    while (_n.level < _cap) {
        var _need = stats_xp_next(_n.level);
        if (_need <= 0 || _n.xp < _need) break;
        _n.xp -= _need;
        _n.level += 1;
        _up += 1;
        npc_prog__level_up(_n);
    }
    return _up;
}

function npc_prog__level_up(_n) {
    global.__npcprog.levels += 1;
    npc_prog_gear(_n);
    if (_n.npc_id <= 0) return;
    var _g = sim_agent(_n.npc_id);
    if (_g != undefined) {
        _g.level = _n.level;
        var _a = _g.body ? actor_get(_g.aid) : undefined;
        if (_a != undefined && _a.alive) npc_prog_refresh(_a, _n);
    }
    var _p = evt_scratch();
    _p.npc_id = _n.npc_id; _p.level = _n.level;
    evt_emit("npc_level_up", _p);
    if (_n.tier != NpcTier.GENERIC && (_n.level mod 10) == 0) npc_death_chron(_n.town, "level", "chron.npc.level", [_n.name, _n.level], 2);
}

/// @function npc_prog_refresh(actor, record)
/// @description New level or gear on a body: attributes and fighting numbers, keeping the share of health.
function npc_prog_refresh(_a, _n) {
    var _hpf = actor_get_hp(_a) / max(1, actor_get_hp_max(_a));
    stats_set_npc(_a, _n.level, npc_attributes(_n));
    ai_npc_equip(_a, _n.cls, _n.level, npc_goal_gear(_n), ai_trip_retreat_hp(_n));
    actor_set_hp(_a, max(1, actor_get_hp_max(_a) * _hpf));
}

/// @function npc_prog_can_buy(record)
/// @returns {Bool} The next gear tier fits the budget (npcprog.gear_budget of the crowns) and the town sells it
function npc_prog_can_buy(_n) {
    var _T = town_get(_n.town);
    if (_T == undefined || npc_goal_gear(_n) >= _T.tier) return false;
    return npc_goal_gear_price(_n) <= _n.gold * global.__npcprog.budget;
}

/// @function npc_prog_gear(record)
/// @description Buys the next gear tier within the budget. Gear is still a tier number, not items. TODO(step-50).
/// @returns {Bool}
function npc_prog_gear(_n) {
    if (!npc_prog_can_buy(_n)) return false;
    var _price = npc_goal_gear_price(_n);
    var _tier = npc_goal_gear(_n);
    _n.gold -= _price;
    town_get(_n.town).treasury += _price;
    npc_goal_state(_n).gear = _tier + 1;
    return true;
}

// =====================================================================================
// Kills
// =====================================================================================

/// @function npc_prog_kill_xp(record, def_id, level, share, away)
/// @description Experience for a share of one kill: the player's level-difference rule, then the class bonus. Pure
///              apart from the loaded tables.
/// @returns {Real}
function npc_prog_kill_xp(_n, _def, _level, _share, _away) {
    var _P = global.__npcprog;
    var _D = actor_def(_def);
    var _mult = (_D == undefined) ? 1 : _D.xp_mult;
    var _row = corpse_species_row(_def);
    var _tags = (_row == undefined) ? [] : data_get(_row, "tags", []);
    if (_n.cls == "ranger" && _away) _mult *= _P.ranger;
    if (_n.cls == "cleric" && array_contains(_tags, "undead")) _mult *= _P.cleric;
    if (_row != undefined && data_has("animals", data_get(_row, "id", ""))) _mult *= data_bal("progression.animal_xp_mult", 0.2);
    return max(1, floor(stats_kill_xp(_level, _n.level, _mult) * clamp(_share, 0, 1) + 0.5));
}

/// @function npc_prog_kill(record, def_id, level, share, away)
/// @description The one place a kill becomes experience.
function npc_prog_kill(_n, _def, _level, _share, _away) {
    npc_prog_gain(_n, npc_prog_kill_xp(_n, _def, _level, _share, _away));
}

/// @function npc_prog_on_killed(payload)
/// @description `actor_killed` on screen: every townsperson who dealt at least npcprog.share_min of the damage shares
///              the experience by damage share. Off-screen events are ignored (the trip credits those).
function npc_prog_on_killed(_pl) {
    if (_pl[$ "abstract"] == true || _pl.map_id == ACTOR_SELFTEST_MAP) return;
    var _P = global.__npcprog;
    for (var _i = 0; _i < _pl.contributor_n; _i++) {
        var _c = _pl.contributors[_i];
        if (_c.kind != "npc" || _c.share < _P.share_min || _c.actor_id == _pl.victim_id) continue;
        var _n = npc_get(_c.actor_id);
        if (_n == undefined) continue;
        npc_prog_kill(_n, _pl.def_id, _pl.level, _c.share, _n.goal != undefined && _n.goal.out);
    }
}

// =====================================================================================
// Other work
// =====================================================================================

/// @function npc_prog_action(record, action, gold_before, goods_before, minutes_roll)
/// @description After ai_action_apply: the experience of everything that is not a kill.
function npc_prog_action(_n, _A, _gold0, _goods0, _roll) {
    var _P = global.__npcprog;
    if (_n.dead) return;
    var _xp = 0;
    switch (_A.resolver) {
        case "trade":
        case "sell_goods": if (_n.cls == "merchant") _xp = max(0, _n.gold - _gold0 - _goods0) / _P.profit; break;
        case "craft":      if (_n.cls == "blacksmith" || _n.cls == "alchemist") _xp = _P.craft; break;
        case "gather":
        case "forage":     if (_n.cls == "alchemist") _xp = _P.gather; break;
        case "farm":       if (_n.cls == "farmer") _xp = max(0, npc_goal_state(_n).goods - _goods0) * _P.produce; break;
        case "perform":    if (_n.cls == "bard") _xp = (1 + floor(_roll * 3)) * _A.minutes * _P.listener; break;
    }
    if (_A.id == "study" && _n.cls == "mage") _xp = _P.study * _A.minutes / 60;
    if (_A.id == "scout" && _n.cls == "rogue") _xp = _P.scout;
    npc_prog_gain(_n, _xp);
}

/// @function npc_prog_workday(record)
/// @description Once a paid day: tradespeople learn at their station too.
function npc_prog_workday(_n) {
    var _c = global.__npc.class_by[$ _n.cls];
    if (_c != undefined && _c.mode != "adventurer") npc_prog_gain(_n, global.__npcprog.workday);
}

/// @function npc_prog_healed(caster_aid, hp)
/// @description A townsperson's healing spell restored `hp` points.
function npc_prog_healed(_aid, _hp) {
    var _n = npc_get(_aid);
    if (_n != undefined && _n.cls == "cleric") npc_prog_gain(_n, floor(_hp / global.__npcprog.heal));
}
