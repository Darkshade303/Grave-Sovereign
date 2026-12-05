// scr_legion (IDE folder Magic) — Step 24: Soul Essence (prefix soul_), the Raise Dead / Soul Harvest rules, the
// minimal legion store (prefix legion_; Step 25 adds behaviour) and the follower brain `minion` (a profile of the
// Step 21 AI). Save modules `souls`, `legion`. Docs: docs/systems/corpses_souls.md.

#macro LEGION_OWNER "legion"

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
            fail_base: data_get(_r, "fail_base", 0.25), fail_step: data_get(_r, "fail_per_level", 0.03), fail_decay: data_get(_r, "fail_decay", 0.15),
            lv_base: data_get(_r, "level_pct", 60), lv_step: data_get(_r, "level_pct_per_spell_level", 4),
            q_floor: data_get(_r, "quality_floor", 0.6), protect: data_get(_r, "spawn_protect_s", 0.6),
            tier_cost: data_get(_l, "tier_cost", [1, 2, 3, 5, 8, 12, 18, 26, 38, 55]), soul_tier: data_get(_r, "souls_from_tier", 4),
            follow_min: data_get(_l, "follow_min_px", 48), follow_max: data_get(_l, "follow_max_px", 96),
            assist: data_get(_l, "assist_px", 160), teleport: data_get(_l, "teleport_px", 400), stuck_s: data_get(_l, "stuck_s", 3)
        },
        souls: 0, entries: [], next_id: 1, rng: undefined, t: 0, hero_target: -1, need: 0, free: 0,
        ev_soul: { total: 0, delta: 0 }, ev_raise: { caster: -1, map_id: "", pos_x: 0, pos_y: 0, def_id: "", humanoid: false, quality: 0 },
        run: undefined, nc: undefined
    };
    evt_on("actor_died", LEGION_OWNER, legion__on_died);
    evt_on("actor_damaged", LEGION_OWNER, legion__on_damaged);
    save_register("souls", 1, soul__save, soul__load, undefined, 142, ["stats"]);
    save_register("legion", 1, legion__save, legion__load, undefined, 143, ["actors", "stats", "souls"]);
    hud_provider_set("minions", legion__prov_minions);
    render_register(RenderPass.GUI, LEGION_OWNER, legion__draw_gui, 445);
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

/// @function legion_fail_chance(spell_level, reduction)
/// @returns {Real}
function legion_fail_chance(_sl, _red) {
    var _C = global.__legion.cfg;
    return clamp(_C.fail_base - _C.fail_step * (_sl - 1) - _red, 0, 1);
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

function legion__tier_of(_c, _row) {
    return (_c.tier > 0) ? _c.tier : _row.raise.tier;
}

/// @function legion_species_check(caster, corpse_id)
/// @returns {String} "" or corpse | norise | harvested | requires
function legion_species_check(_a, _uid) {
    var _c = corpse_info(_uid);
    if (_c == undefined) return "corpse";
    var _row = corpse_species_row(_c.def);
    if (_row == undefined) return "norise";
    var _R = _row.raise;
    if (!_R.allowed && (_c.flags & CORPSE_F_UNLOCKED) == 0) return (_R.requires != "" && !stats_has_flag(_a, _R.requires)) ? "requires" : "norise";
    if ((_c.flags & CORPSE_F_HARVESTED) != 0 && global.__legion.cfg.blocks) return "harvested";
    if (_R.requires != "" && !stats_has_flag(_a, _R.requires)) return "requires";      // TODO(step-55): Dominion perk
    if (_R.undead_def == undefined || actor_def(_R.undead_def) == undefined) return "norise";
    return "";
}

/// @function legion_raise_check(caster, corpse_id)
/// @description Refusals in order after "known / corpse in range": species, requires, capacity, active limit, souls.
///              Remembers the numbers for spell_reason_text. Mana is checked by the caller.
/// @returns {String}
function legion_raise_check(_a, _uid) {
    var _why = legion_species_check(_a, _uid);
    if (_why != "") return _why;
    var _G = global.__legion;
    var _c = corpse_info(_uid);
    var _row = corpse_species_row(_c.def);
    var _tier = legion__tier_of(_c, _row);
    var _free = floor(actor_get_stat(_a, "legion_capacity")) - legion_used();
    if (legion_tier_cost(_tier) > _free) { _G.need = legion_tier_cost(_tier); _G.free = max(0, _free); return "capacity"; }
    if (legion_active_count() >= floor(actor_get_stat(_a, "active_minions"))) return "active";     // TODO(step-25): store instead
    var _souls = legion__soul_cost(_tier, _row);
    if (_souls > _G.souls) { _G.need = _souls; return "need_souls"; }
    return "";
}

function legion__soul_cost(_tier, _row) {
    if (_tier < global.__legion.cfg.soul_tier) return 0;
    var _own = _row.raise.soul_cost;
    return (_own > 0) ? _own : legion_tier_cost(_tier);
}

/// @function legion_reason_args()
/// @returns {Array} Arguments of the capacity / souls messages
function legion_reason_args() { return [global.__legion.need, global.__legion.free]; }

/// @function legion_raise(caster, corpse_id, spell_level)
/// @description The end of the Raise Dead channel: failure roll (stream `raise`), or entry + minion; the corpse goes.
/// @returns {String} "raised", "failed" or a refusal code (nothing spent)
function legion_raise(_a, _uid, _sl) {
    var _G = global.__legion;
    var _why = legion_raise_check(_a, _uid);
    if (_why != "") return _why;
    var _c = corpse_info(_uid);
    var _row = corpse_species_row(_c.def);
    evt_emit("raise_started", _G.ev_raise);
    if (rng_real01(global.rng.raise) < legion_fail_chance(_sl, actor_get_stat(_a, "raise_fail_reduction"))) {
        corpse_add_decay(_uid, _G.cfg.fail_decay);
        evt_emit("raise_failed", _G.ev_raise);
        return "failed";
    }
    var _tier = legion__tier_of(_c, _row);
    soul_spend(legion__soul_cost(_tier, _row));
    var _q = clamp(1 - _c.decay + actor_get_stat(_a, "raise_quality_bonus"), 0, 1);
    var _lv = legion_raise_level(_c.level, _sl, stats_level(_a));
    var _e = legion_add_entry(_row.id, _row.raise.undead_def, _tier, _lv, _q,
        { kind: "corpse", species: _row.id, corpse_level: _c.level, quality: _q, time: clock_total(), map_id: _c.map });
    corpse_set_flag(_uid, CORPSE_F_RAISED);
    combat_corpse_remove(_uid, "raised");
    var _m = legion__spawn(_e, _c.x, _c.y, true);
    var _p = _G.ev_raise;
    _p.caster = _a.aid; _p.map_id = _c.map; _p.pos_x = _c.x; _p.pos_y = _c.y; _p.def_id = _c.def;
    _p.humanoid = (_c.flags & CORPSE_F_HUMANOID) != 0; _p.quality = _q;
    evt_emit("raise_succeeded", _p);
    evt_emit("raise_performed", _p);           // TODO(step-52): witness check
    return "raised";
}

/// @function legion_add_entry(species, undead_def, tier, level, quality, origin)
/// @returns {Struct} LegionEntry (final field set; Step 25 adds behaviour)
function legion_add_entry(_species, _undead, _tier, _lv, _q, _origin) {
    var _G = global.__legion;
    var _D = actor_def(_undead);
    var _e = { species: _species, undead_def: _undead, name: (_D != undefined) ? T(_D.name_key) : _species, level: _lv, xp: 0, hp: -1,
               traits: [], kills: 0, bond: 0, evo_stage: 0, state: "active", origin: _origin, tier: _tier, quality: _q, aid: -1 };
    _e[$ "id"] = _G.next_id;
    _G.next_id += 1;
    array_push(_G.entries, _e);
    evt_emit("legion_entry_created", { entry_id: _e[$ "id"] });
    return _e;
}

/// Creates the actor of an active entry. rise = play the rise clip with spawn protection.
function legion__spawn(_e, _x, _y, _rise) {
    var _hero = actor_player_hero();
    if (_hero == undefined) return undefined;
    var _a = actor_create(_e.undead_def, _hero.map_id, _x, _y, { transient: true, kind: ActorKind.MINION });
    if (_a == undefined) return undefined;
    legion__apply(_a, _e, _hero);
    _e.aid = _a.aid;
    if (_rise) {
        actor_set_invuln(_a, global.__legion.cfg.protect);
        var _m = ai_component(_a);
        ai__clip(_a, "rise");
        _m.rise_t = global.__legion.cfg.protect;
    }
    return _a;
}

/// Faction, brain, level, quality multipliers, saved hp.
function legion__apply(_a, _e, _hero) {
    var _G = global.__legion;
    var _D = _a.def;
    _a.faction = _hero.faction;
    if (_a.ai != undefined) _a.ai.brain = legion_brain;
    if (_a.cb != undefined) _a.cb.owner_id = _hero.aid;
    stats_set_level_flat(_a, _e.level);
    var _qm = _G.cfg.q_floor + (1 - _G.cfg.q_floor) * _e.quality;
    var _hp = actor_creature_stat(1, _D.growth_hp, _e.level, _D.level) * _qm * actor_get_stat(_hero, "minion_hp_mult");
    stats_mod_add(_a, "hp_max", "mul", _hp, "legion");
    stats_heal_full(_a);
    if (_e.hp > 0) actor_set_hp(_a, min(_e.hp, actor_get_hp_max(_a)));
    var _m = ai_component(_a);
    _m.never = false;
    _m.dmg = actor_creature_stat(_D.damage, _D.growth_dmg, _e.level, _D.level) * _qm * actor_get_stat(_hero, "minion_dmg_mult");
    _m.rise_t = 0;
    _m.stuck_t = 0;
    if (_a.cb != undefined) _a.cb.base_ovr = _m.dmg;
}

// =====================================================================================
// Follower brain (profile of the Step 21 AI). TODO(step-25): commands.
// =====================================================================================

/// The hero's current fight: the last thing the hero hit, else a hostile near the hero or this minion that fights us.
function legion__pick_target(_a, _m, _h) {
    var _G = global.__legion;
    var _t = actor_get(_G.hero_target);
    if (ai__valid_target(_a, _t) && point_distance(_h.pos_x, _h.pos_y, _t.pos_x, _t.pos_y) <= _G.cfg.assist) return _t;
    var _q = global.__ai.q;
    var _n = actor_query_radius(_a.map_id, _h.pos_x, _h.pos_y, _G.cfg.assist, _q, ACTOR_KIND_ALL, _a.aid, true);
    var _best = undefined, _bd = infinity;
    for (var _i = 0; _i < _n; _i++) {
        var _o = _q[_i];
        if (!ai__valid_target(_a, _o)) continue;
        var _om = ai_component(_o);
        if (_om == undefined || !ai_is_engaged(_om)) continue;
        var _foe = actor_get(_om.target);
        if (_foe == undefined || (_foe != _h && _foe.kind != ActorKind.MINION)) continue;
        var _d = point_distance(_a.pos_x, _a.pos_y, _o.pos_x, _o.pos_y);
        if (_d < _bd) { _bd = _d; _best = _o; }
    }
    return _best;
}

/// @function legion_brain(actor, steps)
function legion_brain(_a, _steps) {
    var _G = global.__legion;
    var _m = ai_component(_a);
    var _h = actor_player_hero();
    if (_G == undefined || _m == undefined || _h == undefined || _a.map_id != _h.map_id) return;
    var _dt = _steps * DT;
    _a.vel_x = 0; _a.vel_y = 0;
    if (_m.rise_t > 0) {
        _m.rise_t -= _dt;
        if (_m.rise_t <= 0) ai__clip_off(_a);
        return;
    }
    _m.t += _dt; _m.repath_t += _dt; _m.travel_t -= _dt;
    for (var _i = 0; _i < AI_ATK_CAP; _i++) if (_m.cd[_i] > 0) _m.cd[_i] -= _dt;
    if (_a.cb.stagger_t > 0 || (_a.flags & ACTOR_F_STUNNED) != 0) return;
    var _sp = _a.move_speed * actor_get_move_mult(_a);
    var _dh = point_distance(_a.pos_x, _a.pos_y, _h.pos_x, _h.pos_y);
    _m.stuck_t = (_a.ai.stall > 0.1) ? _m.stuck_t + _dt : 0;
    if (_dh > _G.cfg.teleport || _m.stuck_t >= _G.cfg.stuck_s) {
        actor_set_pos(_a, _h.pos_x - 12, _h.pos_y + 8);
        ai__set(_a, _m, AiState.IDLE);
        ai__path_drop(_m);
        _m.stuck_t = 0; _a.ai.stall = 0;
        return;
    }
    if (_m.state == AiState.ATTACK) { ai__steer(_a, _m, _dt); return; }
    _m.think_acc += _steps;
    var _think = (_m.think_acc >= global.__ai.cfg.think_frames);
    if (_think) {
        _m.think_acc = 0;
        var _p = legion__pick_target(_a, _m, _h);
        _m.target = (_p == undefined) ? -1 : _p.aid;
    }
    var _t = actor_get(_m.target);
    if (ai__valid_target(_a, _t)) {
        var _d = point_distance(_a.pos_x, _a.pos_y, _t.pos_x, _t.pos_y);
        if (_think) { ai__ray(_a, _m, _t); ai__try_attack(_a, _m, _t, _d, 1); }
        if (_m.state == AiState.ATTACK) return;
        if (_d > _a.radius + _t.radius + 4) ai__travel(_a, _m, _t.pos_x, _t.pos_y, _sp);
        else _a.facing = combat_face_of(point_direction(_a.pos_x, _a.pos_y, _t.pos_x, _t.pos_y));
        return;
    }
    if (_dh > _G.cfg.follow_max) _m.chasing_hero = true;
    else if (_dh <= _G.cfg.follow_min) _m.chasing_hero = false;
    if (_m[$ "chasing_hero"] ?? false) ai__travel(_a, _m, _h.pos_x, _h.pos_y, max(_sp, _h.move_speed));
}

// =====================================================================================
// Upkeep, events, save, HUD
// =====================================================================================

/// @function legion_update(tick)
/// @description obj_game Step: once a second, saves minion hp and brings active entries to the hero's map (also
///              after a load).
function legion_update(_tick) {
    var _G = global.__legion;
    if (_G == undefined || !_tick) return;
    _G.t += 1;
    if (_G.t < 60) return;
    _G.t = 0;
    var _h = actor_player_hero();
    if (_h == undefined || !_h.alive) return;
    for (var _i = 0; _i < array_length(_G.entries); _i++) {
        var _e = _G.entries[_i];
        if (_e.state != "active") continue;
        var _a = actor_get(_e.aid);
        if (_a != undefined && _a.def_id == _e.undead_def && _a.map_id == _h.map_id) { if (_a.alive) _e.hp = actor_get_hp(_a); continue; }
        if (_a != undefined && _a.def_id == _e.undead_def) actor_destroy(_a);
        legion__spawn(_e, _h.pos_x + ((_i mod 3) - 1) * 14, _h.pos_y + 14, false);
    }
}

/// A minion that dies: the entry is dead and its capacity free. TODO(step-25): Hall of the Fallen.
function legion__on_died(_p) {
    var _E = global.__legion.entries;
    for (var _i = 0; _i < array_length(_E); _i++) {
        if (_E[_i].state == "active" && _E[_i].aid == _p.aid) { _E[_i].state = "dead"; _E[_i].hp = 0; _E[_i].aid = -1; }
    }
}

function legion__on_damaged(_p) {
    if (_p.attacker_id == actor_player_aid()) global.__legion.hero_target = _p.target_id;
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
        if (_a != undefined && _a.alive && _e.state == "active") _e.hp = actor_get_hp(_a);
        _e.aid = -1;
        array_push(_out, _e);
    }
    return { format: 1, next: _G.next_id, entries: _out };
}

function legion__load(_d, _bufs) {
    var _G = global.__legion;
    _G.entries = [];
    _G.next_id = 1;
    _G.hero_target = -1;
    _G.t = 0;
    if (!is_struct(_d)) return;
    _G.entries = _d[$ "entries"] ?? [];
    _G.next_id = _d[$ "next"] ?? (array_length(_G.entries) + 1);
}

function legion__prov_minions(_V) {
    var _E = global.__legion.entries;
    var _n = 0;
    for (var _i = 0; _i < array_length(_E) && _n < 12; _i++) {
        if (_E[_i].state != "active") continue;
        var _a = actor_get(_E[_i].aid);
        _V.minion_frac[_n] = (_a == undefined) ? 0 : actor_get_hp(_a) / max(1, actor_get_hp_max(_a));
        _V.minion_icon[_n] = ui_icon("skull");
        _n += 1;
    }
    _V.minion_n = _n;
}

/// The soul counter (left edge), shown once the hero owns any.
function legion__draw_gui() {
    var _G = global.__legion;
    if (_G == undefined || _G.souls <= 0 || actor_player_hero() == undefined) return;
    if (_G.nc == undefined) _G.nc = ui_text_num_create(FontSize.TITLE);
    var _x = 8, _y = floor(render_gui_h() * 0.62);
    asset_draw(ui_icon("soul"), _x, _y, false, c_white, 1, 1);
    ui_text_draw_run(ui_text_num_set(_G.nc, _G.souls), _x + 18, _y - 2, ui_theme_colour("text"), 1, 0, 0, UiFx.OUTLINE, ui_theme_colour("shadow"));
}
