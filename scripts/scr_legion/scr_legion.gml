// scr_legion (IDE folder Magic) — Soul Essence (prefix soul_), the Raise Dead rules and the legion store (prefix
// legion_): entries, capacity, bonuses, upkeep, save modules `souls` / `legion`, HUD. Store / summon / death /
// commands: scr_legion_flow; the minion brain: scr_legion_ai. Docs: docs/systems/legion.md, corpses_souls.md.

#macro LEGION_OWNER "legion"
#macro LEGION_THREATS 16

/// @function legion_register_brains()
/// @description Before actor_init.
function legion_register_brains() {
    actor_brain_register("minion", legion_brain);
}

/// @function legion_init()
/// @description Boot, after corpse_init, ai_init, spell_init and hud_init.
function legion_init() {
    var _s = data_bal("souls", {}), _r = data_bal("raise", {}), _l = data_bal("legion", {});
    var _rm = data_get(_s, "rarity", {}), _sm = data_get(_s, "stage", {});
    global.__legion = {
        cfg: {
            cap: data_get(_s, "cap", 9999), per_level: data_get(_s, "per_level", 0.15), blocks: data_get(_s, "harvest_blocks_raise", true),
            rarity: { normal: data_get(_rm, "normal", 1), elite: data_get(_rm, "elite", 3), champion: data_get(_rm, "champion", 6), boss: data_get(_rm, "boss", 20) },
            stage: [data_get(_sm, "fresh", 1), data_get(_sm, "rotting", 0.5), data_get(_sm, "bones", 0)],
            fail_base: data_get(_r, "fail_base", 0.35), fail_step: data_get(_r, "fail_per_level", 0.039), fail_decay: data_get(_r, "fail_decay", 0.15),
            lv_base: data_get(_r, "level_pct", 60), lv_step: data_get(_r, "level_pct_per_spell_level", 4),
            q_floor: data_get(_r, "quality_floor", 0.6), protect: data_get(_r, "spawn_protect_s", 0.6),
            tier_cost: data_get(_l, "tier_cost", [1, 1, 1, 2, 2, 2, 2, 2, 2, 2]), soul_table: data_get(_l, "soul_cost", [1, 2, 3, 5, 8, 12, 18, 26, 38, 55]),
            limit_steps: data_get(_l, "limit_steps", [[10, 1], [25, 1], [50, 2], [75, 2], [100, 2]]), soul_tier: data_get(_r, "souls_from_tier", 4),
            limit_max: data_get(_l, "limit_max", 12), hall_cap: data_get(_l, "hall_cap", 500),
            summon_s: data_get(_l, "summon_s", 1), summon_px: data_get(_l, "summon_px", 28),
            stored_heal: data_get(_l, "stored_heal_pct", 0.02), regen: data_get(_l, "active_regen_pct", 0.005),
            regen_delay: data_get(_l, "regen_delay_s", 5), portal_px: data_get(_l, "portal_px", 400),
            aggr_px: data_get(_l, "aggressive_px", 220), aggr_leash: data_get(_l, "aggressive_leash_px", 360),
            def_px: data_get(_l, "defensive_px", 120), def_leash: data_get(_l, "defensive_leash_px", 240),
            sup_px: data_get(_l, "support_px", 96), avoid_px: data_get(_l, "passive_avoid_px", 80),
            protect_hp: data_get(_l, "protect_hero_hp", 0.3), threat_s: data_get(_l, "threat_s", 4),
            follow: data_get(_l, "follow_px", [48, 96, 160]), recall_px: data_get(_l, "recall_px", 600),
            recall_cd: data_get(_l, "recall_cooldown_s", 8), repath_move: data_get(_l, "repath_move_px", 32),
            stuck_s: data_get(_l, "stuck_s", 2), stuck_px: data_get(_l, "stuck_px", 4), nopath_s: data_get(_l, "nopath_s", 3),
            far_px: data_get(_l, "teleport_px", 480), tp_lock: data_get(_l, "teleport_lock_s", 5),
            // part B
            xp_hero_min: data_get(_l, "xp_hero_min", 0.3333),
            xp_next_mult: data_get(_l, "xp_next_mult", 0.5), bond_max: data_get(_l, "bond_max", 100), bond_s: data_get(_l, "bond_per_s", 0.02),
            bond_range: data_get(_l, "bond_range_px", 400), bond_kill: data_get(_l, "bond_per_kill", 0.5), bond_stat: data_get(_l, "bond_stat", 0.001),
            trait_first_base: data_get(_l, "trait_first_base", 0.15), trait_first_q: data_get(_l, "trait_first_q", 0.5),
            trait_second_q: data_get(_l, "trait_second_q", 0.1), trait_neg: data_get(_l, "trait_negative_below", 0.4), trait_max: data_get(_l, "trait_max", 3),
            name_max: data_get(_l, "name_max", 16), dismantle_pct: data_get(_l, "dismantle_pct", 0.5), dismantle_tier: data_get(_l, "dismantle_min_tier", 3),
            evolve_s: data_get(_l, "evolve_s", 1), hud_compact: data_get(_l, "hud_compact_above", 6)
        },
        souls: 0, entries: [], next_id: 1, t: 0, need: 0, free: 0,
        hall: [], set: legion__settings_default(), bonus: {}, cap_seen: -1, lim_seen: -1,
        cmd_steps: -1, cmd_aid: -1, hero_target: -1, focus: -1, recall_cd: 0, time: 0,
        summon_id: -1, summon_t: 0, summon_q: [],
        dead_q: [], hero_died: false, debug: false, last_min: -1,
        th_aid: array_create(LEGION_THREATS, -1), th_t: array_create(LEGION_THREATS, -999), th_i: 0,
        q: array_create(64, undefined),
        ev_soul: { total: 0, delta: 0 }, ev_raise: { caster: -1, map_id: "", pos_x: 0, pos_y: 0, def_id: "", humanoid: false, quality: 0 },
        nc: undefined,
        data: undefined, ver: 0, port: {}, sort_mode: "level", used_seen: -1
    };
    legion_data_load();
    evt_on("actor_died", LEGION_OWNER, legion__on_died);
    evt_on("actor_damaged", LEGION_OWNER, legion__on_damaged);
    evt_on("actor_killed", LEGION_OWNER, legion__on_killed);
    evt_on("map_leaving", LEGION_OWNER, legion__on_map_leaving);
    evt_on("map_entered", LEGION_OWNER, legion__on_map_entered);
    save_register("souls", 1, soul__save, soul__load, undefined, 142, ["stats"]);
    save_register("legion", 2, legion__save, legion__load, legion__migrate, 143, ["actors", "stats", "souls"]);
    hud_provider_set("minions", legion__prov_minions);
    render_register(RenderPass.WORLD_UI, LEGION_OWNER, legion__draw_world, 450);
    render_register(RenderPass.GUI, LEGION_OWNER, legion__draw_gui, 445);
}

function legion__settings_default() {
    return { stance: "defensive", follow: 1, formation: "loose", hold: false };
}

/// @function legion_shutdown()
function legion_shutdown() {
    if (!variable_global_exists("__legion") || global.__legion == undefined) return;
    evt_off_owner(LEGION_OWNER);
    render_unregister_owner(LEGION_OWNER);
    global.__legion = undefined;
}

// =====================================================================================
// Souls
// =====================================================================================

/// @function soul_count()
/// @returns {Real}
function soul_count() { return global.__legion.souls; }

/// @function soul_set(n)
function soul_set(_n) {
    var _G = global.__legion;
    var _v = clamp(floor(_n), 0, _G.cfg.cap);
    var _d = _v - _G.souls;
    if (_d == 0) return;
    _G.souls = _v;
    _G.ev_soul.total = _v;
    _G.ev_soul.delta = _d;
    evt_emit("soul_changed", _G.ev_soul);
}

/// @function soul_add(n)
function soul_add(_n) { soul_set(global.__legion.souls + _n); }

/// @function soul_spend(n)
/// @returns {Bool} False (nothing spent) when there are not enough
function soul_spend(_n) {
    if (_n > global.__legion.souls) return false;
    soul_set(global.__legion.souls - max(0, _n));
    return true;
}

/// @function soul_yield(level, rarity, stage, mult)
/// @returns {Real} max(1, round(per_level x level)) x rarity x stage x mult, floored; 0 from bones
function soul_yield(_lv, _rarity, _stage, _mult) {
    var _C = global.__legion.cfg;
    var _s = _C.stage[clamp(_stage, 0, 2)];
    if (_s <= 0) return 0;
    return max(1, floor(max(1, floor(_C.per_level * _lv + 0.500001)) * (_C.rarity[$ _rarity] ?? 1) * _s * _mult));
}

// =====================================================================================
// Raising rules (pure where possible)
// =====================================================================================

/// @function legion_raise_level(corpse_level, spell_level, hero_level)
/// @returns {Real} Integer maths: corpse x (60 + 4 L) div 100, 1..hero level
function legion_raise_level(_cl, _sl, _hl) {
    var _C = global.__legion.cfg;
    return clamp((floor(_cl) * (_C.lv_base + _C.lv_step * floor(_sl))) div 100, 1, max(1, _hl));
}

/// @function legion_fail_chance(spell_level, reduction, [level_gap])
/// @description Falls with the spell level; every level the corpse is above the hero adds raise.fail_per_gap.
/// @returns {Real}
function legion_fail_chance(_sl, _red, _gap = 0) {
    var _C = global.__legion.cfg;
    var _base = clamp(_C.fail_base - _C.fail_step * (_sl - 1) - _red, 0, 1);
    if (_gap <= 0) return _base;
    return min(data_bal("raise.fail_max", 0.99), _base + _gap * data_bal("raise.fail_per_gap", 0.15));
}

/// @function legion_success_pct(caster, corpse_level, spell_level)
/// @returns {Real} Chance (whole per cent) that raising this corpse works
function legion_success_pct(_a, _lv, _sl) {
    return round((1 - legion_fail_chance(_sl, actor_get_stat(_a, "raise_fail_reduction"), _lv - stats_level(_a))) * 100);
}

/// @function legion_tier_cost(tier)
/// @returns {Real}
function legion_tier_cost(_t) {
    var _T = global.__legion.cfg.tier_cost;
    return _T[clamp(_t, 1, array_length(_T)) - 1];
}

/// @function legion_used()
/// @returns {Real} Capacity used by entries that are not dead
function legion_used() {
    var _E = global.__legion.entries, _n = 0;
    for (var _i = 0; _i < array_length(_E); _i++) if (_E[_i].state != "dead") _n += legion_tier_cost(_E[_i].tier);
    return _n;
}

/// @function legion_active_count()
/// @returns {Real}
function legion_active_count() {
    var _E = global.__legion.entries, _n = 0;
    for (var _i = 0; _i < array_length(_E); _i++) if (_E[_i].state == "active") _n += 1;
    return _n;
}

/// @function legion_entries()
/// @returns {Array<Struct>} Read only
function legion_entries() { return global.__legion.entries; }

/// @function legion_entry(entry_id)
/// @returns {Struct|Undefined}
function legion_entry(_id) {
    var _i = legion__index(_id);
    return (_i < 0) ? undefined : global.__legion.entries[_i];
}

function legion__index(_id) {
    var _E = global.__legion.entries;
    for (var _i = 0; _i < array_length(_E); _i++) if (_E[_i][$ "id"] == _id) return _i;
    return -1;
}

function legion__index_of_actor(_aid) {
    var _E = global.__legion.entries;
    for (var _i = 0; _i < array_length(_E); _i++) if (_E[_i].state == "active" && _E[_i].aid == _aid) return _i;
    return -1;
}

// =====================================================================================
// Bonus registry and limits
// =====================================================================================

/// @function legion_bonus_keys()
/// @returns {Array<String>}
function legion_bonus_keys() {
    static _k = ["capacity", "active_limit", "level_cap", "minion_hp_pct", "minion_dmg_pct", "xp_share_pct", "bond_gain_pct"];
    return _k;
}

/// @function legion_bonus_set(source_id, key, value)
/// @description Sets what one source (skill node, gear slot...) gives; calling again replaces it, 0 removes it.
///              *_pct values are fractions (0.1 = +10 %). Not saved: owners set their bonuses again after a load.
/// @returns {Bool} False for an unknown key
function legion_bonus_set(_src, _key, _v) {
    if (array_get_index(legion_bonus_keys(), _key) < 0) return false;
    var _B = global.__legion.bonus;
    var _k = _B[$ _key];
    if (_k == undefined) { _k = {}; _B[$ _key] = _k; }
    if (_v == 0) { if (variable_struct_exists(_k, _src)) variable_struct_remove(_k, _src); }
    else _k[$ _src] = _v;
    legion__limits_check();
    return true;
}

/// @function legion_bonus(key)
/// @returns {Real} Sum over all sources
function legion_bonus(_key) {
    var _k = global.__legion.bonus[$ _key];
    if (_k == undefined) return 0;
    var _n = variable_struct_get_names(_k), _sum = 0;
    for (var _i = 0; _i < array_length(_n); _i++) _sum += _k[$ _n[_i]];
    return _sum;
}

/// @function legion_bonus_from(source_id, key)
/// @returns {Real} What one source gives for a key (0 when none)
function legion_bonus_from(_src, _key) {
    var _k = global.__legion.bonus[$ _key];
    return (_k == undefined) ? 0 : (_k[$ _src] ?? 0);
}

/// @function legion_limit_calc(stat_value, bonus, max)
/// @returns {Real} Pure: the active limit
function legion_limit_calc(_stat, _bonus, _max) { return clamp(floor(_stat) + floor(_bonus), 1, _max); }

/// @function legion_capacity_max(hero)
/// @returns {Real} The Step 18 stat (6 + Command / 2 + perks) plus bonuses
function legion_capacity_max(_h) {
    return max(0, floor(actor_get_stat(_h, "legion_capacity")) + floor(legion_bonus("capacity")));
}

/// @function legion_command_steps(command, steps)
/// @description Pure: extra active minions from the Command attribute; steps = [[command level, +n], ...] (10, 25, 50, 75, 100).
/// @returns {Real}
function legion_command_steps(_cmd, _steps) {
    var _n = 0;
    for (var _i = 0; _i < array_length(_steps); _i++) if (_cmd >= _steps[_i][0]) _n += _steps[_i][1];
    return _n;
}

/// Keeps the hero's `active_minions` stat in step with Command: one modifier (source legion:command_steps), set only
/// when the number changes, so the Character screen shows the same limit.
function legion__command_sync(_h) {
    var _G = global.__legion;
    var _n = legion_command_steps(stats_attr_value(_h, 5), _G.cfg.limit_steps);
    if (_n == _G.cmd_steps && _h.aid == _G.cmd_aid) return;
    _G.cmd_steps = _n;
    _G.cmd_aid = _h.aid;
    stats_mod_add(_h, "active_minions", "add", _n, "legion:command_steps");
}

/// @function legion_active_limit(hero)
/// @returns {Real}
function legion_active_limit(_h) {
    legion__command_sync(_h);
    return legion_limit_calc(actor_get_stat(_h, "active_minions"), legion_bonus("active_limit"), global.__legion.cfg.limit_max);
}

function legion__limits_check() {
    var _G = global.__legion;
    var _h = actor_player_hero();
    if (_h == undefined) return;
    var _c = legion_capacity_max(_h), _l = legion_active_limit(_h), _u = legion_used();
    if (_c == _G.cap_seen && _l == _G.lim_seen && _u == _G.used_seen) return;
    _G.cap_seen = _c;
    _G.lim_seen = _l;
    _G.used_seen = _u;
    evt_emit("legion_capacity_changed", { capacity: _c, used: _u, active_limit: _l });
}


function legion__tier_of(_c, _row) {
    return (_c.tier > 0) ? _c.tier : _row.raise.tier;
}

/// @function legion_species_check(caster, corpse_id)
/// @returns {String} "" or corpse | norise | harvested | requires
function legion_species_check(_a, _uid) {
    var _c = corpse_info(_uid);
    if (_c == undefined) return "corpse";
    if (npc_fallen_block(_uid) != undefined) return npc_fallen_check(_uid);       // Step 55: a townsperson's body
    var _row = corpse_species_row(_c.def);
    if (_row == undefined) return "norise";
    var _R = _row.raise;
    if (!_R.allowed && (_c.flags & CORPSE_F_UNLOCKED) == 0) return (_R.requires != "" && !legion_has_requirement(_a, _R.requires)) ? "requires" : "norise";
    if ((_c.flags & CORPSE_F_HARVESTED) != 0 && global.__legion.cfg.blocks) return "harvested";
    if (_R.requires != "" && !legion_has_requirement(_a, _R.requires)) return "requires";
    if (_R.undead_def == undefined || actor_def(_R.undead_def) == undefined) return "norise";
    return "";
}

/// @function legion_raise_check(caster, corpse_id)
/// @description Refusals in order after "known / corpse in range": species, requires, capacity, souls. A full active
///              limit is not a refusal: the new minion is stored. Remembers the numbers for spell_reason_text.
/// @returns {String}
function legion_raise_check(_a, _uid) {
    var _why = legion__room_check(_a, _uid);
    if (_why != "") return _why;
    var _G = global.__legion;
    var _c = corpse_info(_uid);
    var _row = legion__row(_uid);
    var _souls = legion__soul_cost(legion__tier_of(_c, _row), _row);
    if (_souls > _G.souls) { _G.need = _souls; return "need_souls"; }
    return "";
}

/// Species + capacity (also the free dev raise).
function legion__room_check(_a, _uid) {
    var _why = legion_species_check(_a, _uid);
    if (_why != "") return _why;
    var _G = global.__legion;
    var _c = corpse_info(_uid);
    var _cost = legion_tier_cost(legion__tier_of(_c, legion__row(_uid)));
    var _free = legion_capacity_max(_a) - legion_used();
    if (_cost > _free) { _G.need = _cost; _G.free = max(0, _free); return "capacity"; }
    return "";
}

function legion__soul_cost(_tier, _row) {
    if (_tier < global.__legion.cfg.soul_tier) return 0;
    var _own = _row.raise.soul_cost;
    var _T = global.__legion.cfg.soul_table;
    return (_own > 0) ? _own : _T[clamp(_tier, 1, array_length(_T)) - 1];
}

/// @function legion_last_pct()
/// @returns {Real} Success chance of the last raising
function legion_last_pct() { return global.__legion[$ "last_pct"] ?? 0; }

/// @function legion_tries_left()
/// @returns {Real} Raisings left on the corpse of the last failure (0: the body is gone)
function legion_tries_left() { return global.__legion[$ "tries_left"] ?? 0; }

/// @function legion_reason_args()
/// @returns {Array} Arguments of the capacity / souls messages
function legion_reason_args() { return [global.__legion.need, global.__legion.free]; }

/// @function legion_raise(caster, corpse_id, spell_level)
/// @description The end of the Raise Dead channel: failure roll (stream `raise`), or an entry; the corpse goes. The
///              minion is active if under the limit, else stored.
/// @returns {String} "raised", "failed" or a refusal code (nothing spent)
function legion_raise(_a, _uid, _sl) {
    var _G = global.__legion;
    var _why = legion_raise_check(_a, _uid);
    if (_why != "") return _why;
    var _c = corpse_info(_uid);
    evt_emit("raise_started", _G.ev_raise);
    _G.last_pct = legion_success_pct(_a, _c.level, _sl);
    if (rng_real01(global.rng.raise) < legion_fail_chance(_sl, actor_get_stat(_a, "raise_fail_reduction"), _c.level - stats_level(_a))) {
        var _max = clamp(data_bal("raise.max_tries", 3), 1, 3);
        _G.tries_left = max(0, _max - corpse_fail_add(_uid));
        if (_G.tries_left == 0) combat_corpse_remove(_uid, "failed");       // the third failure: the body is lost
        else corpse_add_decay(_uid, _G.cfg.fail_decay);
        evt_emit("raise_failed", _G.ev_raise);
        return "failed";
    }
    var _row = legion__row(_uid);
    var _souls = legion__soul_cost(legion__tier_of(_c, _row), _row);
    soul_spend(_souls);
    legion__create_from_corpse(_a, _uid, _sl, _souls);
    return "raised";
}

/// @function legion_raise_free(caster, corpse_id)
/// @description Console `raise`: no cost and no failure roll; species and capacity rules still apply.
/// @returns {String} "raised" or a refusal code
function legion_raise_free(_a, _uid) {
    var _why = legion__room_check(_a, _uid);
    if (_why != "") return _why;
    legion__create_from_corpse(_a, _uid, 10, 0);
    return "raised";
}

function legion__create_from_corpse(_a, _uid, _sl, _souls) {
    var _G = global.__legion;
    var _c = corpse_info(_uid);
    var _row = legion__row(_uid);
    var _tier = legion__tier_of(_c, _row);
    var _q = clamp(1 - _c.decay + actor_get_stat(_a, "raise_quality_bonus"), 0, 1);
    var _lv = legion_raise_level(_c.level, _sl, stats_level(_a));
    var _origin = (npc_fallen_block(_uid) != undefined)
        ? npc_fallen_origin(_uid, _c.level, _q, _c.map)
        : { kind: "corpse", species: _row.id, corpse_level: _c.level, quality: _q, time: clock_total(), map_id: _c.map };
    var _e = legion__place_new(_a, _row.id, _row.raise.undead_def, _tier, _lv, _q, _origin, _c.x, _c.y);
    _e.souls_invested = _souls;
    var _p = _G.ev_raise;
    _p.caster = _a.aid; _p.map_id = _c.map; _p.pos_x = _c.x; _p.pos_y = _c.y; _p.def_id = _c.def;
    _p.humanoid = (_c.flags & CORPSE_F_HUMANOID) != 0; _p.quality = _q;
    _p.tier = _tier;                                              // Step 39: raise objectives
    corpse_set_flag(_uid, CORPSE_F_RAISED);
    combat_corpse_remove(_uid, "raised");
    evt_emit("raise_succeeded", _p);
    evt_emit("raise_performed", _p);           // Step 52: scr_law_seen (crime__on_raise) adds suspicion to those who see it
}

/// A new minion: active (rising at x, y) while the limit has room, else straight into storage.
function legion__place_new(_h, _species, _undead, _tier, _lv, _q, _origin, _x, _y) {
    var _room = (legion_active_count() < legion_active_limit(_h));
    var _e = legion_add_entry(_species, _undead, _tier, _lv, _q, _origin, _room ? "active" : "stored");
    _e.name = (_origin.kind == "fallen") ? _origin.npc.name : legion_name_default(_species);
    _e.traits = legion_traits_roll_stream(_q);
    if (_room) {
        legion__slots();
        legion__spawn(_e, _x, _y, true);
    } else {
        combat_fx_spawn_named("death_puff", _x, _y, 0, _h.map_id);
        hud_feed(T("legion.msg.raised_stored", [_e.name]), "accent");
    }
    return _e;
}

/// @function legion_add_species(species, [level])
/// @description Console `legion_add`: the species' undead_def through the normal flow, without a corpse.
/// @returns {String} "" or dead | norise | capacity
function legion_add_species(_species, _lv = 1) {
    var _h = actor_player_hero();
    if (_h == undefined) return "dead";
    var _row = corpse_species_row(_species);
    if (_row == undefined || _row.raise.undead_def == undefined || actor_def(_row.raise.undead_def) == undefined) return "norise";
    var _cost = legion_tier_cost(_row.raise.tier);
    var _free = legion_capacity_max(_h) - legion_used();
    if (_cost > _free) { global.__legion.need = _cost; global.__legion.free = max(0, _free); return "capacity"; }
    legion__place_new(_h, _row.id, _row.raise.undead_def, _row.raise.tier, clamp(floor(_lv), 1, 100), 1,
        { kind: "dev", species: _row.id, time: clock_total(), map_id: _h.map_id },
        _h.pos_x + ((global.__legion.next_id mod 3) - 1) * 18, _h.pos_y + 22);
    return "";
}

/// @function legion_add_entry(species, undead_def, tier, level, quality, origin, [state])
/// @returns {Struct} LegionEntry
function legion_add_entry(_species, _undead, _tier, _lv, _q, _origin, _state = "active") {
    var _G = global.__legion;
    var _D = actor_def(_undead);
    var _e = { species: _species, undead_def: _undead, name: (_D != undefined) ? T(_D.name_key) : _species, level: _lv, xp: 0,
               hp: -1, hp_max: 0, traits: [], kills: 0, bond: 0, evo_stage: 0, state: _state, origin: _origin, tier: _tier,
               quality: _q, aid: -1, stance_override: "", souls_invested: 0, broken: false, slot: 0, calm: 0, mult: 0,
               line: legion_line_of(_species) };
    _e[$ "id"] = _G.next_id;
    _G.next_id += 1;
    array_push(_G.entries, _e);
    legion__touch();
    evt_emit("legion_entry_created", { entry_id: _e[$ "id"] });
    return _e;
}

/// Creates the actor of an active entry. rise = play the rise clip with spawn protection.
function legion__spawn(_e, _x, _y, _rise, _rise_s = -1) {
    var _hero = actor_player_hero();
    if (_hero == undefined) return undefined;
    var _opts = { transient: true, kind: ActorKind.MINION };
    if (is_struct(_e.origin) && _e.origin[$ "kind"] == "fallen") {               // Step 55: their own look, undead
        var _look = npc_fallen_look(_e.origin.npc);
        if (_look != undefined) _opts.look = _look;
    }
    var _a = actor_create(_e.undead_def, _hero.map_id, _x, _y, _opts);
    if (_a == undefined) return undefined;
    legion__apply(_a, _e, _hero);
    _e.aid = _a.aid;
    if (_rise) {
        var _rs = (_rise_s > 0) ? _rise_s : global.__legion.cfg.protect;
        actor_set_invuln(_a, _rs);
        var _m = ai_component(_a);
        ai__clip(_a, "rise");
        _m.rise_t = _rs;
    }
    return _a;
}

/// Faction, brain, level, multipliers, saved hp.
function legion__apply(_a, _e, _hero) {
    _a.faction = _hero.faction;
    if (_a.ai != undefined) _a.ai.brain = legion_brain;
    if (_a.cb != undefined) _a.cb.owner_id = _hero.aid;
    stats_set_level_flat(_a, _e.level);
    stats_mod_add(_a, "hp_regen", "mul", 0, "legion:regen");        // regeneration is the legion's own rule
    var _m = ai_component(_a);
    _m.never = false;
    legion__mind_reset(_a, _m);
    legion__traits_apply(_a, _e);
    legion__scale(_a, _e, _hero);
    stats_heal_full(_a);
    if (_e.hp > 0) actor_set_hp(_a, min(_e.hp, actor_get_hp_max(_a)));
    _e.hp = actor_get_hp(_a);
    _e.hp_max = actor_get_hp_max(_a);
}

/// Quality x the hero's Command multiplier x bonuses.
function legion__mult(_e, _hero, _stat, _bonus, _trait) {
    var _qf = global.__legion.cfg.q_floor;
    return (_qf + (1 - _qf) * _e.quality) * actor_get_stat(_hero, _stat) * (1 + legion_bonus(_bonus))
        * legion_bond_factor(_e.bond) * legion_trait_mult(_e, _trait);
}

/// One number that changes when either multiplier does.
function legion__mark(_e, _hero) {
    return legion__mult(_e, _hero, "minion_hp_mult", "minion_hp_pct", "hp_mult") * 1000
        + legion__mult(_e, _hero, "minion_dmg_mult", "minion_dmg_pct", "dmg_mult");
}

function legion__scale(_a, _e, _hero) {
    var _D = _a.def;
    var _hm = legion__mult(_e, _hero, "minion_hp_mult", "minion_hp_pct", "hp_mult");
    var _dm = legion__mult(_e, _hero, "minion_dmg_mult", "minion_dmg_pct", "dmg_mult");
    stats_mod_add(_a, "hp_max", "mul", actor_creature_stat(1, _D.growth_hp, _e.level, _D.level) * _hm, "legion");
    var _m = ai_component(_a);
    _m.dmg = actor_creature_stat(_D.damage, _D.growth_dmg, _e.level, _D.level) * _dm;
    if (_a.cb != undefined) _a.cb.base_ovr = _m.dmg;
    _e.mult = legion__mark(_e, _hero);
}

// =====================================================================================
// Upkeep
// =====================================================================================

/// @function legion_update(tick)
/// @description obj_game Step: command input, the summon channel, and once a second the upkeep.
function legion_update(_tick) {
    var _G = global.__legion;
    if (_G == undefined || !_tick) return;
    _G.time += DT;
    if (_G.recall_cd > 0) _G.recall_cd -= DT;
    var _h = actor_player_hero();
    if (_h == undefined) return;
    legion__command_sync(_h);
    if (_h.alive) {
        legion__input(_h);
        legion__summon_step(_h, DT);
    }
    _G.t += 1;
    if (_G.t < 60) return;
    _G.t = 0;
    legion__upkeep(_h);
}

/// Once a second: healing, hp sync, multiplier changes, and the actors of active entries (also after a load).
function legion__upkeep(_h) {
    var _G = global.__legion;
    var _C = _G.cfg;
    var _now = clock_total();
    var _mins = (_G.last_min < 0) ? 0 : max(0, _now - _G.last_min);
    _G.last_min = _now;
    legion__limits_check();
    legion__slots();
    for (var _i = 0; _i < array_length(_G.entries); _i++) {
        var _e = _G.entries[_i];
        if (_e.state == "stored") {
            if (!_e.broken && _e.hp >= 0 && _e.hp_max > 0) _e.hp = legion_stored_heal(_e.hp, _e.hp_max, _mins, _C.stored_heal);
            continue;
        }
        if (_e.state != "active" || !_h.alive) continue;
        var _a = actor_get(_e.aid);
        if (_a != undefined && _a.def_id == _e.undead_def && _a.map_id == _h.map_id) {
            if (!_a.alive) continue;
            // a minion left far behind drops out of the detailed tick, so the brain cannot bring itself back
            if (!_G.set.hold && point_distance(_a.pos_x, _a.pos_y, _h.pos_x, _h.pos_y) > _C.far_px) {
                var _m = ai_component(_a);
                if (_m != undefined && _m.tp_lock <= 0) legion__teleport(_a, _m, _h);
            }
            if (abs(legion__mark(_e, _h) - _e.mult) > 0.0001) {
                var _frac = actor_get_hp(_a) / max(1, actor_get_hp_max(_a));
                legion__scale(_a, _e, _h);
                actor_set_hp(_a, max(1, actor_get_hp_max(_a) * _frac));
            }
            _e.calm += 1;
            if (_e.calm > _C.regen_delay) stats_heal(_a, actor_get_hp_max(_a) * (_C.regen + legion_trait_sum(_e, "regen_pct")));
            if (point_distance(_a.pos_x, _a.pos_y, _h.pos_x, _h.pos_y) <= _C.bond_range) legion_bond_add(_e, _C.bond_s);
            _e.hp = actor_get_hp(_a);
            _e.hp_max = actor_get_hp_max(_a);
            continue;
        }
        if (_a != undefined && _a.def_id == _e.undead_def) actor_destroy(_a);
        legion__spawn(_e, _h.pos_x + ((_i mod 3) - 1) * 14, _h.pos_y + 14, false);
    }
}

/// @function legion_rest_heal()
/// @description Step 29 (rest at a shrine): every minion is restored to full health: stored ones in the Hall of the Dead
///              list (unless broken), active ones in the field.
function legion_rest_heal() {
    var _G = global.__legion;
    if (_G == undefined) return;
    for (var _i = 0; _i < array_length(_G.entries); _i++) {
        var _e = _G.entries[_i];
        if (_e.state == "stored") {
            if (!_e.broken && _e.hp_max > 0) _e.hp = _e.hp_max;
            continue;
        }
        var _a = actor_get(_e.aid);
        if (_e.state == "active" && _a != undefined && _a.alive) {
            stats_heal_full(_a);
            combat_status_clear_debuffs(_a);
            _e.hp = actor_get_hp(_a);
            _e.hp_max = actor_get_hp_max(_a);
        }
    }
    legion__touch();
}

/// @function legion_stored_heal(hp, hp_max, game_minutes, pct_per_minute)
/// @returns {Real} Pure
function legion_stored_heal(_hp, _max, _mins, _pct) { return min(_max, _hp + _max * _pct * _mins); }

/// Formation slot of every active minion: its rank by id (entries are kept in id order).
function legion__slots() {
    var _E = global.__legion.entries, _n = 0;
    for (var _i = 0; _i < array_length(_E); _i++) if (_E[_i].state == "active") { _E[_i].slot = _n; _n += 1; }
}

// =====================================================================================
// Events, save, HUD
// =====================================================================================

function legion__on_damaged(_p) {
    var _G = global.__legion;
    var _hero = actor_player_aid();
    if (_p.attacker_id == _hero) { _G.hero_target = _p.target_id; return; }
    var _i = legion__index_of_actor(_p.target_id);
    if (_i >= 0) _G.entries[_i].calm = 0;
    if ((_i >= 0 || _p.target_id == _hero) && _p.attacker_id >= 0) legion__threat_add(_p.attacker_id);
}

/// Small ring of "who hurt us lately".
function legion__threat_add(_aid) {
    var _G = global.__legion;
    for (var _i = 0; _i < LEGION_THREATS; _i++) if (_G.th_aid[_i] == _aid) { _G.th_t[_i] = _G.time; return; }
    _G.th_aid[_G.th_i] = _aid;
    _G.th_t[_G.th_i] = _G.time;
    _G.th_i = (_G.th_i + 1) mod LEGION_THREATS;
}

function soul__save() { return { format: 1, souls: global.__legion.souls }; }

function soul__load(_d, _bufs) {
    global.__legion.souls = is_struct(_d) ? clamp(_d[$ "souls"] ?? 0, 0, global.__legion.cfg.cap) : 0;
}

function legion__save() {
    var _G = global.__legion;
    var _out = [];
    for (var _i = 0; _i < array_length(_G.entries); _i++) {
        var _e = util_deep_copy(_G.entries[_i]);
        var _a = actor_get(_G.entries[_i].aid);
        if (_a != undefined && _a.alive && _e.state == "active") { _e.hp = actor_get_hp(_a); _e.hp_max = actor_get_hp_max(_a); }
        _e.aid = -1;
        variable_struct_remove(_e, "hud_nm");           // HUD text cache, rebuilt on demand
        variable_struct_remove(_e, "hud_lv");
        variable_struct_remove(_e, "hud_txt");
        array_push(_out, _e);
    }
    return { format: 2, next: _G.next_id, entries: _out, hall: util_deep_copy(_G.hall), settings: util_struct_copy(_G.set) };
}

/// v1 (Step 24) -> v2: legion__load fills the new fields with defaults and drops dead entries.
function legion__migrate(_d, _from, _bufs) {
    if (is_struct(_d) && _from < 2) _d.format = 2;
    return _d;
}

function legion__load(_d, _bufs) {
    var _G = global.__legion;
    _G.entries = [];
    _G.next_id = 1;
    _G.hall = [];
    _G.set = legion__settings_default();
    _G.hero_target = -1; _G.focus = -1; _G.recall_cd = 0; _G.t = 0; _G.last_min = -1;
    _G.summon_id = -1; _G.summon_t = 0; _G.summon_q = []; _G.dead_q = []; _G.hero_died = false;
    _G.cap_seen = -1; _G.lim_seen = -1; _G.used_seen = -1; _G.ver += 1;
    if (!is_struct(_d)) return;
    var _in = _d[$ "entries"] ?? [];
    var _max = 0;
    for (var _i = 0; _i < array_length(_in); _i++) {
        var _e = _in[_i];
        if (!is_struct(_e) || (_e[$ "state"] ?? "dead") == "dead") continue;
        _e.hp_max = _e[$ "hp_max"] ?? 0;
        _e.stance_override = _e[$ "stance_override"] ?? "";
        _e.souls_invested = _e[$ "souls_invested"] ?? 0;
        _e.quality = _e[$ "quality"] ?? 1;
        _e.slot = 0; _e.calm = 0; _e.mult = 0; _e.aid = -1;
        _e.broken = (actor_def(_e.undead_def) == undefined);
        _e.xp = _e[$ "xp"] ?? 0;
        _e.bond = clamp(_e[$ "bond"] ?? 0, 0, _G.cfg.bond_max);
        _e.evo_stage = _e[$ "evo_stage"] ?? 0;
        _e.line = _e[$ "line"] ?? legion_line_of(_e[$ "species"] ?? "");
        var _tl = [];
        for (var _t = 0; _t < array_length(_e[$ "traits"] ?? []); _t++) {
            if (legion_trait(_e.traits[_t]) != undefined && array_length(_tl) < _G.cfg.trait_max) array_push(_tl, _e.traits[_t]);
            else log_warn("legion", "entry " + string(_e[$ "id"]) + ": unknown trait '" + string(_e.traits[_t]) + "' dropped");
        }
        _e.traits = _tl;
        if (_e.broken) {
            _e.state = "stored";
            log_warn("legion", "entry " + string(_e[$ "id"]) + ": unknown undead_def '" + string(_e.undead_def) + "' - stored as broken");
        }
        _max = max(_max, _e[$ "id"]);
        array_push(_G.entries, _e);
    }
    _G.next_id = max(_d[$ "next"] ?? 1, _max + 1);
    _G.hall = _d[$ "hall"] ?? [];
    var _s = _d[$ "settings"];
    if (is_struct(_s)) {
        _G.set.stance = _s[$ "stance"] ?? _G.set.stance;
        _G.set.follow = clamp(_s[$ "follow"] ?? 1, 0, 2);
        _G.set.formation = _s[$ "formation"] ?? _G.set.formation;
        _G.set.hold = _s[$ "hold"] ?? false;
    }
    legion__slots();
}

function legion__prov_minions(_V) {
    var _E = global.__legion.entries;
    var _n = 0;
    for (var _i = 0; _i < array_length(_E) && _n < 12; _i++) {
        var _e = _E[_i];
        if (_e.state != "active") continue;
        var _a = actor_get(_e.aid);
        _V.minion_frac[_n] = (_a == undefined) ? 0 : actor_get_hp(_a) / max(1, actor_get_hp_max(_a));
        _V.minion_icon[_n] = legion_portrait(_e.undead_def);
        _V.minion_txt[_n] = legion_hud_text(_e);
        _V.minion_stance[_n] = legion_stance_icon(legion_stance_of(_e));
        _n += 1;
    }
    _V.minion_n = _n;
}

/// @function legion_stance_icon(stance)
/// @returns {Real} The 12x12 kit icon of a stance
function legion_stance_icon(_s) { return ui_icon("stance_" + _s); }

/// The soul counter (left edge), shown once the hero owns any.
function legion__draw_gui() {
    var _G = global.__legion;
    if (_G == undefined || _G.souls <= 0 || actor_player_hero() == undefined) return;
    if (_G.nc == undefined) _G.nc = ui_text_num_create(FontSize.TITLE);
    var _x = 8, _y = floor(render_gui_h() * 0.62);
    asset_draw(ui_icon("soul"), _x, _y, false, c_white, 1, 1);
    ui_text_draw_run(ui_text_num_set(_G.nc, _G.souls), _x + 18, _y - 2, ui_theme_colour("text"), 1, 0, 0, UiFx.OUTLINE, ui_theme_colour("shadow"));
}

/// @function legion_is_minion(actor_id)
/// @returns {Bool} The actor is an active minion of the hero
function legion_is_minion(_aid) { return legion__index_of_actor(_aid) >= 0; }

/// @function legion_focus()
/// @returns {Real} The actor id the hero marked for the legion, -1 none
function legion_focus() { return global.__legion.focus; }

/// @function legion_has_requirement(actor, requires)
/// @description A species' raise.requires: the Dominion perk is the Raise Fallen rite (Step 55), others are stat flags.
/// @returns {Bool}
function legion_has_requirement(_a, _req) {
    return (_req == "perk_dominion") ? npc_fallen_unlocked() : stats_has_flag(_a, _req);
}

/// The species row of a corpse: fallen.json for a townsperson, monsters / animals otherwise.
function legion__row(_uid) {
    var _b = npc_fallen_block(_uid);
    return (_b != undefined) ? npc_fallen_row(_b) : corpse_species_row(global.__combat.c_def[combat_corpse_index(_uid)]);
}
