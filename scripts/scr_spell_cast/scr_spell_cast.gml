// scr_spell_cast (IDE folder Magic) — Step 22: the cast pipeline (validate -> pay -> target -> cast / channel ->
// effects -> XP -> events), interrupts, pooled CastInstances, effect handlers, aura zones, hero input, debug drawing.
// Data / book / XP: scr_spell. Docs: docs/systems/spells.md.

#macro SPELL_HIT_MAX 16

enum SpellPhase { FREE, CASTING, CHANNEL, RESOLVING }

/// @function spell_cast_init()
function spell_cast_init() {
    var _G = global.__spell;
    _G.pool = array_create(_G.cfg.pool, undefined);
    for (var _i = 0; _i < _G.cfg.pool; _i++) _G.pool[_i] = spell__cast_new();
    _G.zones = array_create(_G.cfg.zones, undefined);
    for (var _z = 0; _z < _G.cfg.zones; _z++) {
        var _zone = { on: false, cast: undefined, gen: 0, x: 0, y: 0, follow: true, radius: 0, t: 0, acc: 0, tick: 0.5, effects: undefined,
                      spikes: false, ang: 0, len: 0, width: 0, count: 0, step: 0, next: 0, delay: 0, hit: array_create(32, -1), hn: 0 };
        _G.zones[_z] = _zone;
    }
    _G.active = 0; _G.peak = 0; _G.refused_pool = 0;
    _G.q = array_create(64, undefined);
    var _A = { type: 0, base: 1, mult: 1, hero_weapon: false, scale: "spell", crit: true, kb: 6, poise: 6, hs: 0, soh: [],
               ff: false, shake: 0.1, impact: undefined };
    _A[$ "id"] = "";
    _G.A = _A;
    _G.aim = { x: 0, y: 0, angle: 0, aid: -1 };
    _G.hero = { aiming: -1, flash: 0 };
    _G.flash_x = 0; _G.flash_y = 0; _G.flash_r = 0; _G.flash_t = 0;
    _G.handlers = {
        damage: spell__fx_damage, heal: spell__fx_heal, status: spell__fx_status, projectile: spell__fx_projectile,
        area: spell__fx_area, chain: spell__fx_chain, drain: spell__fx_drain, aura: spell__fx_aura,
        teleport: spell__fx_teleport, summon: spell__fx_stub, raise: spell__fx_stub,    // TODO(step-25) summon, TODO(step-24) raise
        spikes: spell__fx_spikes, cone: spell__fx_cone, corpse_blast: spell__fx_corpse_blast, placeholder: spell__fx_stub,
        raise_dead: spell__fx_raise, harvest: spell__fx_harvest, possess: spell__fx_possess
    };
    evt_on("actor_damaged", SPELL_OWNER, spell__on_damaged);
    evt_on("actor_died", SPELL_OWNER, spell__on_died);
    evt_on("map_leaving", SPELL_OWNER, spell__on_map_leaving);
    render_register(RenderPass.WORLD_UI, SPELL_OWNER, spell__draw_world, 20);
    render_register(RenderPass.ABOVE, SPELL_OWNER, spell__draw_beams, 40);
    dev_overlay_add_section("spells", spell__overlay_lines);
}

/// @function spell_cast_shutdown()
function spell_cast_shutdown() {
    render_unregister_owner(SPELL_OWNER);
}

function spell__cast_new() {
    return {
        phase: SpellPhase.FREE, gen: 0, aid: -1, R: undefined, S: combat__snap_new(), dmg_mult: 1, cd_mult: 1, book: false,
        x: 0, y: 0, angle: 0, tid: -1, t: 0, acc: 0, ticks: 0, pending: 0, paid_mana: 0, map: "",
        hit: array_create(SPELL_HIT_MAX, -1), hits: 0, kill: false, tlv: 0, base_add: 0
    };
}

function spell__free(_c) {
    if (_c.phase == SpellPhase.FREE) return;
    _c.phase = SpellPhase.FREE;
    _c.gen += 1;
    _c.R = undefined;
    global.__spell.active -= 1;
}

/// @function spell_cancel_all()
/// @description Drops every cast and zone without XP (load, new game, map change, data reload).
function spell_cancel_all() {
    var _G = global.__spell;
    for (var _i = 0; _i < _G.cfg.pool; _i++) spell__free(_G.pool[_i]);
    for (var _z = 0; _z < _G.cfg.zones; _z++) _G.zones[_z].on = false;
    _G.hero.aiming = -1;
}

/// The caster's cast or channel in progress (undefined = none).
/// @function spell_current(aid)
/// @returns {Struct|Undefined} CastInstance (read only)
function spell_current(_aid) {
    var _G = global.__spell;
    for (var _i = 0; _i < _G.cfg.pool; _i++) {
        var _c = _G.pool[_i];
        if (_c.aid == _aid && (_c.phase == SpellPhase.CASTING || _c.phase == SpellPhase.CHANNEL)) return _c;
    }
    return undefined;
}

/// @function spell_is_casting(aid)
/// @returns {Bool}
function spell_is_casting(_aid) {
    return variable_global_exists("__spell") && global.__spell != undefined && spell_current(_aid) != undefined;
}

function spell__map_of(_a) {
    return (_a.map_id == actor_current_map_id()) ? world_maps_map() : undefined;
}

function spell__los(_a, _x, _y) {
    var _M = spell__map_of(_a);
    if (_M == undefined) return true;
    var _tx = floor(_x / TILE), _ty = floor(_y / TILE);
    return nav_los_tiles(_M, _a.pos_x, _a.pos_y - 4, _x, _y - 4, _tx, _ty, _tx, _ty);
}

function spell__hostile(_fac, _t) {
    return actor_faction_relation(_fac, actor_faction_of(_t)) == ActorRel.HOSTILE;
}

/// @function spell_pick_target(caster, x, y, angle, range)
/// @description Actor targeting: the hostile nearest the cursor point (pick radius), else the hostile closest to the
///              aim direction (within 30 degrees) in range.
/// @returns {Real} aid or -1
function spell_pick_target(_a, _x, _y, _ang, _range) {
    var _G = global.__spell;
    var _t = actor_query_nearest(_a.map_id, _x, _y, _G.cfg.pick_px, ACTOR_KIND_ALL, _a.aid, true);
    if (_t != undefined && spell__hostile(actor_faction_of(_a), _t)) return _t.aid;
    var _n = actor_query_radius(_a.map_id, _a.pos_x, _a.pos_y, _range, _G.q, ACTOR_KIND_ALL, _a.aid, true, _a.aid, 1 << ActorRel.HOSTILE);
    var _best = 30, _aid = -1;
    for (var _i = 0; _i < _n; _i++) {
        var _d = abs(angle_difference(point_direction(_a.pos_x, _a.pos_y, _G.q[_i].pos_x, _G.q[_i].pos_y), _ang));
        if (_d < _best) { _best = _d; _aid = _G.q[_i].aid; }
    }
    return _aid;
}

// =====================================================================================
// Validation
// =====================================================================================

function spell__has_stub(_effects) {
    for (var _i = 0; _i < array_length(_effects); _i++) {
        var _k = _effects[_i][$ "kind"] ?? "";
        if (_k == "summon" || _k == "raise" || global.__spell.handlers[$ _k] == undefined) return true;
    }
    return false;
}

function spell__pick_version(_a, _id, _level) {
    if (_level > 0) return spell_resolve(_id, _level);
    return spell__is_book(_a) ? spell_book_resolve(_id) : spell_resolve(_id, 1);
}

/// @function spell_can_cast(caster, id, aim, [level])
/// @description Reason code ("" = castable); nothing is spent. Order: known, tier, control, busy, cooldown, cost,
///              target, range, line of sight. aim {x, y, angle, aid}. level > 0 overrides (console, no book check).
/// @returns {String}
function spell_can_cast(_a, _id, _aim, _level = 0) {
    var _G = global.__spell;
    var _D = spell_def(_id);
    if (_D == undefined) return "unknown";
    if (_D.planned) return "planned";
    if (_a == undefined || !_a.alive || _a.cb == undefined) return "dead";
    var _book = spell__is_book(_a);
    if (_book && _level <= 0) {
        if (!spell_knows(_id)) return "unknown";
        if (_D.tier > stats_spell_tier_cap(_a)) return "tier";
    }
    if (((_a.flags | _a.cb.ctl) & (ACTOR_F_STUNNED | ACTOR_F_FEARED)) != 0 || _a.cb.stagger_t > 0) return "control";
    if (spell_current(_a.aid) != undefined || _a.state == ActorState.DODGE || _a.state == ActorState.HURT
        || (_a.state == ActorState.ATTACK && _a.cb.sw != undefined && !_a.cb.sw_fired)) return "busy";
    var _R = spell__pick_version(_a, _id, _level);
    if (spell__has_stub(_R.effects)) return "not_implemented";
    if (_book) {
        if (spell_cooldown_left(_id) > 0) return "cooldown";
        if (_R.gcd && _G.book.gcd > 0) return "gcd";
    }
    // Step 24: raise / harvest refusals come before the cost ones (corpse, species, capacity, active, souls, mana)
    var _first = (array_length(_R.effects) > 0) ? _R.effects[0][$ "kind"] : "";
    var _uid = -1;                              // also read below for the raise cost
    if (_first == "raise_dead" || _first == "harvest") {
        _uid = spell__corpse_of(_a, _R, _aim);
        if (_uid < 0) return "corpse";
        var _no = (_first == "raise_dead") ? legion_raise_check(_a, _uid) : spell__harvest_check(_uid);
        if (_no != "") return _no;
    }
    var _scale = (_R.mode == "channel") ? _R.tick_s : 1;
    if (_first == "raise_dead") _scale = spell__raise_scale(_R, _uid);
    if (actor_get_mana(_a) < _R.cost.mana * _scale - 0.001) return "mana";
    if (actor_get_stamina(_a) < _R.cost.stamina * _scale - 0.001) return "stamina";
    if (_R.cost.hp > 0 && actor_get_hp(_a) <= 1) return "hp";
    if (_R.cost.souls > spell_souls(_a)) return "souls";
    if (_R.target == "corpse" && spell__corpse_of(_a, _R, _aim) < 0) return "corpse";
    if (_R.target == "actor") {
        var _t = actor_get(_aim.aid);
        if (_t == undefined || !_t.alive) return "target";
        if (point_distance(_a.pos_x, _a.pos_y, _t.pos_x, _t.pos_y) > _R.range + _t.hit_radius) return "range";
        if (!spell__los(_a, _t.pos_x, _t.pos_y)) return "los";
        if (_first == "possess" && !spell_possessable(_t)) return "immune";
    }
    return "";
}

/// The corpse a cast would use: the aimed one while it exists and is in range, else the in-range one nearest the aim.
function spell__corpse_of(_a, _R, _aim) {
    if (combat_corpse_index(_aim.aid) >= 0 && !spell_corpse_reserved(_aim.aid)
        && point_distance(_a.pos_x, _a.pos_y, combat_corpse_pos_x(_aim.aid), combat_corpse_pos_y(_aim.aid)) <= _R.range) return _aim.aid;
    var _uid = combat_corpse_find(_a.map_id, _a.pos_x, _a.pos_y, _R.range, _aim.x, _aim.y);
    return spell_corpse_reserved(_uid) ? -1 : _uid;
}

/// @function spell_corpse_reserved(corpse_id)
/// @returns {Bool} A cast is working on it: not culled, harvested, consumed or raised by another cast.
function spell_corpse_reserved(_uid) {
    if (_uid < 0 || !variable_global_exists("__spell") || global.__spell == undefined) return false;
    var _G = global.__spell;
    for (var _i = 0; _i < _G.cfg.pool; _i++) {
        var _c = _G.pool[_i];
        if (_c.phase == SpellPhase.CASTING && _c.R.target == "corpse" && _c.tid == _uid) return true;
    }
    return false;
}

function spell__harvest_check(_uid) {
    var _c = corpse_info(_uid);
    if (_c == undefined) return "corpse";
    if ((_c.flags & CORPSE_F_HARVESTED) != 0) return "harvested";
    return (_c.stage >= CorpseStage.BONES) ? "bones" : "";
}

/// @function spell_reason_text(code)
/// @returns {String} The refusal message (capacity and soul messages carry numbers)
function spell_reason_text(_why) {
    return (_why == "capacity" || _why == "need_souls") ? T("spell.msg." + _why, legion_reason_args()) : T("spell.msg." + _why);
}

/// @function spell_is_placeholder(resolved)
/// @returns {Bool} Soul Harvest / Raise Dead until Step 24: no cost, cooldown or XP.
function spell_is_placeholder(_R) {
    return array_length(_R.effects) > 0 && _R.effects[0][$ "kind"] == "placeholder";
}

/// The compiled vfx row a spell names under `key` (cast, travel, impact, status, end), or undefined.
function spell__vfx(_R, _key) {
    var _id = _R.vfx[$ _key];
    return (_id == undefined) ? undefined : combat_vfx_row(_id);
}

/// @function spell_vfx_scale(resolved)
/// @description Visible level scaling: actual area or range / level-1 value, clamped to 1..2.
/// @returns {Real}
function spell_vfx_scale(_R) {
    var _r0 = _R.def.shape[$ "radius"] ?? 0;
    if (_r0 > 0) return clamp(_R.radius / _r0, 1, 2);
    return (_R.def.range > 0) ? clamp(_R.range / _R.def.range, 1, 2) : 1;
}

/// @function spell_souls(caster)
/// @returns {Real} The hero's Soul Essence
function spell_souls(_a) { return soul_count(); }

// =====================================================================================
// Cast pipeline
// =====================================================================================

/// @function spell_raise_mana(resolved_spell, corpse_level)
/// @returns {Real} Mana to raise: the spell's cost plus raise.mana_per_level for every level of the corpse above 1
function spell_raise_mana(_R, _lv) {
    return _R.cost.mana + data_bal("raise.mana_per_level", 3) * max(0, _lv - 1);
}

/// The same as a multiple of the spell's cost (what spell__pay takes).
function spell__raise_scale(_R, _uid) {
    return spell_raise_mana(_R, combat_corpse_level(_uid)) / max(1, _R.cost.mana);
}

/// Spends one cost multiple; returns the mana spent. HP costs never kill.
function spell__pay(_a, _R, _scale) {
    var _spent = _R.cost.mana * _scale;
    if (_spent > 0) {
        actor_set_mana(_a, max(0, actor_get_mana(_a) - _spent));
        stats_mana_pause(_a, global.__spell.cfg.regen_pause);
    }
    if (_R.cost.stamina > 0) actor_set_stamina(_a, max(0, actor_get_stamina(_a) - _R.cost.stamina * _scale));
    if (_R.cost.hp > 0) actor_set_hp(_a, max(1, actor_get_hp(_a) - _R.cost.hp * _scale));
    return _spent;
}

/// @function spell_cast(caster, id, aim, [level])
/// @description The whole pipeline. aim {x, y, angle, aid}. Refusals spend nothing.
/// @returns {String} "" or the refusal reason code
function spell_cast(_a, _id, _aim, _level = 0) {
    var _G = global.__spell;
    var _why = spell_can_cast(_a, _id, _aim, _level);
    if (_why != "") return _why;
    var _c = undefined;
    for (var _i = 0; _i < _G.cfg.pool; _i++) if (_G.pool[_i].phase == SpellPhase.FREE) { _c = _G.pool[_i]; break; }
    if (_c == undefined) { _G.refused_pool += 1; return "busy"; }
    var _book = spell__is_book(_a);
    var _R = spell__pick_version(_a, _id, _level);
    if (_a.state == ActorState.ATTACK) { combat_swing_cancel(_a); actor_set_state(_a, ActorState.IDLE); }
    _G.active += 1;
    _G.peak = max(_G.peak, _G.active);
    // snapshot: level / evolution (R), spell damage and cooldown multipliers, crit, credit
    _c.R = _R; _c.aid = _a.aid; _c.book = _book; _c.map = _a.map_id;
    _c.dmg_mult = actor_get_stat(_a, "spell_dmg_mult") * (1 + ((_R.def.aff_stat == "") ? 0 : actor_get_stat(_a, _R.def.aff_stat)));    // Step 27: school affinity
    _c.cd_mult = actor_get_stat(_a, "cooldown_mult");
    _G.A[$ "id"] = _id;
    _a.aim_angle = _aim.angle;
    combat_snapshot(_c.S, _a, _G.A);
    _c.x = _aim.x; _c.y = _aim.y; _c.angle = _aim.angle; _c.tid = _aim.aid;
    _c.t = 0; _c.acc = 0; _c.ticks = 0; _c.pending = 0; _c.hits = 0; _c.kill = false; _c.tlv = 0; _c.paid_mana = 0;
    _a.facing = combat_face_of(_aim.angle);
    if (_book && _R.gcd) _G.book.gcd = _G.cfg.gcd;
    if (_R.target == "corpse") _c.tid = spell__corpse_of(_a, _R, _aim);
    _c.base_add = 0;
    var _raise = array_length(_R.effects) > 0 && _R.effects[0][$ "kind"] == "raise_dead";
    if (_R.mode != "channel") _c.paid_mana = spell__pay(_a, _R, _raise ? spell__raise_scale(_R, _c.tid) : 1);
    var _circle = spell__vfx(_R, "cast");
    if (_circle != undefined) {
        var _life = (_R.mode == "channel") ? _R.max_s * _R.duration : max(0.35, _R.time_s);
        combat_vfx_tag(combat_vfx_spawn(_circle, 0, 0, 0, 1, _a.aid, _life, _R.def.school_col), _a.aid);
    }
    _c.phase = (_R.mode == "channel") ? SpellPhase.CHANNEL : ((_R.time_s > 0) ? SpellPhase.CASTING : SpellPhase.RESOLVING);
    actor_set_state(_a, ActorState.CAST);
    spell_emit("spell_cast_started", _id, _R.level, _a.aid);
    if (_book) log_info("spell", "cast " + _id + " level " + string(_R.level) + " power x" + string_format(_R.pw, 1, 2) + " by " + string(_a.aid));
    if (_c.phase == SpellPhase.RESOLVING) spell__resolve_cast(_c, _a);
    return "";
}

/// Starts the cooldown of a book cast.
function spell__start_cooldown(_c, _cap) {
    if (!_c.book) return;
    var _G = global.__spell;
    var _s = max(_G.cfg.cd_floor, _c.R.cooldown * _c.cd_mult);
    if (_cap > 0) _s = min(_s, _cap);
    spell_cooldown_set(_c.R[$ "id"], _s);
}

/// Cast time over (or instant): effects, cooldown. The instance stays while projectiles / zones are alive.
function spell__resolve_cast(_c, _a) {
    var _R = _c.R;
    var _id = _R[$ "id"];
    _c.phase = SpellPhase.RESOLVING;
    var _t = (_R.target == "actor") ? actor_get(_c.tid) : undefined;
    if (_R.target == "actor" && (_t == undefined || !_t.alive)) {
        // the target died mid-cast: full refund, no cooldown, no XP
        if (_c.paid_mana > 0) actor_set_mana(_a, min(actor_get_mana_max(_a), actor_get_mana(_a) + _c.paid_mana));
        spell_emit("spell_cast_interrupted", _id, _R.level, _c.aid, "target");
        spell__free(_c);
        return;
    }
    if (_R.target == "corpse" && combat_corpse_index(_c.tid) < 0) {
        // the corpse vanished mid-cast: fizzle at no cost
        if (_c.paid_mana > 0) actor_set_mana(_a, min(actor_get_mana_max(_a), actor_get_mana(_a) + _c.paid_mana));
        combat_vfx_stop_tag(_c.aid);
        spell_emit("spell_cast_interrupted", _id, _R.level, _c.aid, "corpse");
        spell__free(_c);
        return;
    }
    if (spell_is_placeholder(_R)) {
        // TODO(step-24): souls and raising. Wisps and a toast; no cost, cooldown or XP.
        var _wisp = spell__vfx(_R, "end");
        var _cx = combat_corpse_pos_x(_c.tid), _cy = combat_corpse_pos_y(_c.tid);
        for (var _w = -1; _w <= 1; _w++) combat_vfx_spawn(_wisp, _cx + _w * 9, _cy - abs(_w) * 3, 0, 1, -1, 1.2);
        if (_c.book && global.__spell.book_aid < 0) ui_toast(T("spell.msg.placeholder"), "info");
        spell__free(_c);
        return;
    }
    if (_R.target == "self") _t = _a;
    var _x = _c.x, _y = _c.y;
    if (_R.target == "corpse") { _x = combat_corpse_pos_x(_c.tid); _y = combat_corpse_pos_y(_c.tid); }
    if (_t != undefined) { _x = _t.pos_x; _y = _t.pos_y; }
    spell__start_cooldown(_c, 0);
    var _gen = _c.gen;
    spell__run(_c, _R.effects, _a, _t, _x, _y);
    if (_c.gen != _gen) return;
    spell_emit("spell_cast_completed", _id, _R.level, _c.aid);
    spell__try_finish(_c);
}

/// Awards XP once everything the cast started is over.
function spell__try_finish(_c) {
    if (_c.phase != SpellPhase.RESOLVING || _c.pending > 0) return;
    if (_c.book) {
        var _a = actor_get(_c.aid);
        if (_a != undefined) {
            var _R = _c.R;
            var _id = _R[$ "id"];
            var _mult = actor_get_stat(_a, "spell_xp_mult") * (1 + (_R.extra[$ "xp_bonus"] ?? 0)), _hlv = stats_level(_a);   // Step 26: tree modifier extra.xp_bonus
            var _pts = spell_xp_points(_R.damaging, _c.hits, _c.kill, _c.tlv, _hlv, _R.def.tier, _mult, global.__spell.cfg.xp_rate);
            log_info("spell", "xp " + _id + " +" + string_format(_pts, 1, 2) + " (hits " + string(_c.hits) + (_c.kill ? ", kill +2" : "")
                + ", target level " + string(_c.tlv) + ", mult " + string_format(_mult, 1, 2) + ")");
            spell_add_xp(_id, _pts);
        }
    }
    spell__free(_c);
}

/// @function spell_interrupt(caster_aid, kind)
/// @description kind "forced" (no refund, cooldown <= 1 s), "cancel" (50 % mana back, no cooldown), "end" (a channel
///              ends normally: XP if a tick landed). No XP for forced / cancel.
/// @returns {Bool}
function spell_interrupt(_aid, _kind) {
    var _c = spell_current(_aid);
    if (_c == undefined) return false;
    var _G = global.__spell;
    var _a = actor_get(_aid);
    var _R = _c.R;
    var _id = _R[$ "id"];
    combat_vfx_stop_tag(_aid);
    if (_a != undefined && _a.state == ActorState.CAST) actor_set_state(_a, ActorState.IDLE);
    if (_kind == "end" && _c.phase == SpellPhase.CHANNEL) {
        spell__start_cooldown(_c, 0);
        spell_emit("spell_cast_completed", _id, _R.level, _aid);
        _c.phase = SpellPhase.RESOLVING;
        if (_c.ticks > 0 && _c.hits > 0) spell__try_finish(_c); else spell__free(_c);
        return true;
    }
    if (_kind == "forced") {
        if (!spell_is_placeholder(_R)) spell__start_cooldown(_c, _G.cfg.int_cd_cap);
        if (_c.book) _G.hero.flash = 0.4;
    } else if (_a != undefined && _c.paid_mana > 0) {
        actor_set_mana(_a, min(actor_get_mana_max(_a), actor_get_mana(_a) + _c.paid_mana * _G.cfg.refund));
    }
    spell_emit("spell_cast_interrupted", _id, _R.level, _aid, _kind);
    log_info("spell", "interrupted " + _id + " (" + _kind + ")");
    spell__free(_c);
    return true;
}

/// Damage interrupts a long cast: one hit >= 8 % max hp on a cast of >= 1 s, unless interrupt_resist saves it.
function spell__on_damaged(_p) {
    spell__break_charm(_p);
    var _c = spell_current(_p.target_id);
    if (_c == undefined || _p.dot || _p.killed) return;
    var _G = global.__spell;
    if (!_c.R.interruptible || _c.R.mode != "cast" || _c.R.time_s < _G.cfg.int_min_cast) return;
    var _a = actor_get(_p.target_id);
    if (_a == undefined || _p.amount < _G.cfg.int_frac * actor_get_hp_max(_a)) return;
    if (rng_real01(global.rng.combat) < actor_get_stat(_a, "interrupt_resist")) return;
    spell_interrupt(_p.target_id, "forced");
}

function spell__on_died(_p) {
    var _G = global.__spell;
    for (var _i = 0; _i < _G.cfg.pool; _i++) {
        var _c = _G.pool[_i];
        if (_c.aid == _p.aid && (_c.phase == SpellPhase.CASTING || _c.phase == SpellPhase.CHANNEL)) spell__free(_c);
    }
}

function spell__on_map_leaving(_p) {
    spell_cancel_all();
}

/// One frame of one cast / channel.
function spell__tick_cast(_c, _dt) {
    var _a = actor_get(_c.aid);
    if (_a == undefined || !_a.alive || _a.map_id != _c.map) { spell__free(_c); return; }
    var _R = _c.R;
    // stun / fear / stagger (knockdown, poise break)
    if (_R.interruptible && (((_a.flags | _a.cb.ctl) & (ACTOR_F_STUNNED | ACTOR_F_FEARED)) != 0 || _a.cb.stagger_t > 0)) {
        spell_interrupt(_c.aid, "forced");
        return;
    }
    if (_a.hitstop > 0) return;
    if (_a.state == ActorState.IDLE || _a.state == ActorState.WALK) actor_set_state(_a, ActorState.CAST);
    _c.t += _dt;
    if (_c.phase == SpellPhase.CASTING) {
        // Step 24: raise / harvest break when the corpse goes or is left behind (mana stays spent)
        var _k = (array_length(_R.effects) > 0) ? _R.effects[0][$ "kind"] : "";
        if ((_k == "raise_dead" || _k == "harvest") && (combat_corpse_index(_c.tid) < 0
            || point_distance(_a.pos_x, _a.pos_y, combat_corpse_pos_x(_c.tid), combat_corpse_pos_y(_c.tid)) > _R.range * global.__spell.cfg.slack)) {
            spell_interrupt(_c.aid, "forced");
            return;
        }
        if (_c.t >= _R.time_s - 0.0001) {
            actor_set_state(_a, ActorState.IDLE);
            spell__resolve_cast(_c, _a);
        }
        return;
    }
    var _t = undefined;
    if (_R.target == "actor") {
        _t = actor_get(_c.tid);
        if (_t == undefined || !_t.alive || point_distance(_a.pos_x, _a.pos_y, _t.pos_x, _t.pos_y) > _R.range * global.__spell.cfg.slack + _t.hit_radius
            || !spell__los(_a, _t.pos_x, _t.pos_y)) { spell_interrupt(_c.aid, "end"); return; }
        _a.facing = combat_face_of(point_direction(_a.pos_x, _a.pos_y, _t.pos_x, _t.pos_y));
    }
    _c.acc += _dt;
    if (_c.acc >= _R.tick_s - 0.0001) {
        _c.acc -= _R.tick_s;
        if (actor_get_mana(_a) < _R.cost.mana * _R.tick_s - 0.001 || actor_get_stamina(_a) < _R.cost.stamina * _R.tick_s - 0.001) {
            spell_interrupt(_c.aid, "end");
            return;
        }
        spell__pay(_a, _R, _R.tick_s);
        _c.ticks += 1;
        spell__run(_c, _R.effects, _a, _t, (_t != undefined) ? _t.pos_x : _c.x, (_t != undefined) ? _t.pos_y : _c.y);
        if (_c.phase != SpellPhase.CHANNEL) return;
    }
    if (_c.t >= _R.max_s * _R.duration - 0.0001) spell_interrupt(_c.aid, "end");
}

/// Casts, channels and zones of one frame (selftests call this too).
/// @function spell_tick_all(dt, [only_map])
/// @description only_map: just that map's casts, no zones (the parity arena).
function spell_tick_all(_dt, _only = "") {
    var _G = global.__spell;
    if (_G.active <= 0) return;
    for (var _i = 0; _i < _G.cfg.pool; _i++) {
        var _c = _G.pool[_i];
        if ((_only == "" || _c.map == _only) && (_c.phase == SpellPhase.CASTING || _c.phase == SpellPhase.CHANNEL)) spell__tick_cast(_c, _dt);
    }
    if (_only == "") spell__zones_tick(_dt);
}

/// @function spell_update(tick)
/// @description obj_game Step after actor_update. tick = false while the simulation holds.
function spell_update(_tick) {
    var _G = global.__spell;
    if (_G == undefined) return;
    if (_G.gen != data_generation()) {                     // `reload data`: drop casts, rebuild, keep the book
        spell_cancel_all();
        spell__build();
    }
    if (!_tick) return;
    dev_prof_begin("spells");
    spell_book_update();                                   // Step 27: deferred hotbar changes, passives, affinity
    spell_cooldowns_tick(DT);
    if (_G.hero.flash > 0) _G.hero.flash = max(0, _G.hero.flash - DT);
    if (_G.flash_t > 0) _G.flash_t -= DT;
    spell_tick_all(DT);
    dev_prof_end("spells");
}

// =====================================================================================
// Effects: fn(cast, effect, caster, target, x, y); target may be undefined (point effects)
// =====================================================================================

function spell__run(_c, _effects, _a, _t, _x, _y) {
    var _G = global.__spell;
    for (var _i = 0; _i < array_length(_effects); _i++) {
        var _e = _effects[_i];
        var _h = _G.handlers[$ _e[$ "kind"] ?? ""];
        if (_h != undefined) _h(_c, _e, _a, _t, _x, _y);
    }
}

/// Remembers a distinct affected target (hits, highest level).
function spell__mark(_c, _t) {
    if (_t.aid == _c.aid) return;
    for (var _i = 0; _i < _c.hits; _i++) if (_c.hit[_i] == _t.aid) return;
    if (_c.hits >= SPELL_HIT_MAX) return;
    _c.hit[_c.hits] = _t.aid;
    _c.hits += 1;
    _c.tlv = max(_c.tlv, stats_level(_t));
}

/// One hit through the Step 19 pipeline with the cast's snapshot. Returns hp removed.
function spell__hit(_c, _e, _t, _m = 1) {
    if (_t == undefined || !_t.alive || _t.aid == _c.aid) return 0;
    var _S = _c.S;
    _S.src = _c.R[$ "id"];
    _S.type = max(0, combat_type_index(_e[$ "type"] ?? "necrotic"));
    _S.base = ((_e[$ "base"] ?? 0) + _c.base_add) * _c.R.pw * _m;
    _S.poise = _e[$ "poise"] ?? global.__spell.A.poise;
    _S.impact = spell__vfx(_c.R, "impact");
    _S.scale = _c.dmg_mult;
    var _a = actor_get(_c.aid);
    if (_a != undefined) { _S.ox = _a.pos_x; _S.oy = _a.pos_y; _S.ang = point_direction(_a.pos_x, _a.pos_y, _t.pos_x, _t.pos_y); }
    var _res = combat_deal(_S, _t);
    if (_res.ignored) return 0;
    var _hp = _res.hp, _killed = _res.killed;       // shared result: read at once
    spell__mark(_c, _t);
    if (_killed) _c.kill = true;
    return _hp;
}

function spell__fx_damage(_c, _e, _a, _t, _x, _y) {
    spell__hit(_c, _e, _t);
}

/// Heals a share of the hp actually removed (no overkill).
function spell__fx_drain(_c, _e, _a, _t, _x, _y) {
    var _hp = spell__hit(_c, _e, _t);
    var _heal = _hp;
    // Step 27 evolution `chain` (Siphon): the same drain jumps to the nearest other hostile at chain_mult damage; it heals too
    var _jumps = _e[$ "chain"] ?? 0;
    if (_jumps > 0 && _t != undefined && _a != undefined) {
        var _G = global.__spell;
        var _seen = [_t.aid];
        var _cur = _t;
        var _cm = _e[$ "chain_mult"] ?? 0.5;
        for (var _j = 0; _j < _jumps; _j++) {
            var _n = actor_query_radius(_c.map, _cur.pos_x, _cur.pos_y, _e[$ "chain_px"] ?? 64, _G.q, ACTOR_KIND_ALL, _c.aid, true);
            var _next = undefined, _bd = infinity;
            for (var _i = 0; _i < _n; _i++) {
                var _o = _G.q[_i];
                if (array_get_index(_seen, _o.aid) >= 0 || !spell__hostile(_c.S.fac, _o)) continue;
                var _d = point_distance(_cur.pos_x, _cur.pos_y, _o.pos_x, _o.pos_y);
                if (_d < _bd) { _bd = _d; _next = _o; }
            }
            if (_next == undefined) break;
            _cur = _next;
            array_push(_seen, _cur.aid);
            _heal += spell__hit(_c, _e, _cur, _cm);
        }
    }
    if (_heal > 0 && _a != undefined) {
        combat_heal(_a, _heal * (_e[$ "share"] ?? 0.5));
        if (_a.map_id == actor_current_map_id()) combat_vfx_spawn(spell__vfx(_c.R, "end"), 0, 0, 0, 1, _a.aid);   // heal pulse
    }
}

function spell__fx_heal(_c, _e, _a, _t, _x, _y) {
    var _to = ((_e[$ "to"] ?? "target") == "self" || _t == undefined) ? _a : _t;
    if (_to == undefined) return;
    var _hp0 = actor_get_hp(_to);
    combat_heal(_to, (_e[$ "base"] ?? 0) * _c.R.pw * _c.dmg_mult);
    if (_a != undefined && _a.kind == ActorKind.NPC) npc_prog_healed(_a.aid, actor_get_hp(_to) - _hp0);     // Step 48
    spell__mark(_c, _to);
}

function spell__fx_status(_c, _e, _a, _t, _x, _y) {
    var _to = ((_e[$ "to"] ?? "target") == "self") ? _a : _t;
    if (_to == undefined || !_to.alive) return;
    if (rng_real01(global.rng.combat) >= (_e[$ "chance"] ?? 1)) return;
    var _secs = _e[$ "duration"] ?? -1;
    if (_secs > 0) _secs *= _c.R.duration;
    if (combat_status_apply(_to, _e.status, _secs, _e[$ "stacks"] ?? 1, _c.aid, _c.S.kind, _c.S.owner)) {
        // a spell shield sets its own pool (refreshed, never stacked)
        var _ab = _e[$ "absorb"] ?? 0;
        var _i = combat_status_find(_to, _e.status);
        if (_ab > 0 && _i >= 0) _to.cb.pool[_i] = _ab * _c.R.pw;
        spell__mark(_c, _to);
    }
}

function spell__fx_projectile(_c, _e, _a, _t, _x, _y) {
    if (_a == undefined) return;
    var _P = global.__combat.projs[$ _e[$ "projectile"] ?? "bolt"];
    if (_P == undefined) return;
    // Step 27 evolution parameters: count (shards), spread (total fan angle, degrees), pierce, speed_mult
    var _sp = max(0.05, _e[$ "speed_mult"] ?? 1);
    var _life = (_c.R.range > 0) ? _c.R.range / (_P.speed * _sp) : -1;
    var _count = max(1, floor(_e[$ "count"] ?? 1));
    var _spread = _e[$ "spread"] ?? 0;
    for (var _k = 0; _k < _count; _k++) {
        var _ang = _c.angle + ((_count > 1) ? (-_spread * 0.5 + _spread * _k / (_count - 1)) : 0);
        if (combat_fire_projectile_cast(_a, _P, _ang, _life, _c, _e)) _c.pending += 1;
    }
}

/// @function spell_projectile_hit(cast, gen, effect, target)
/// @description Called by scr_combat_hit for a spell projectile's hit.
function spell_projectile_hit(_c, _gen, _e, _t) {
    if (_c.gen != _gen) return;
    spell__run(_c, _e.effects, actor_get(_c.aid), _t, _t.pos_x, _t.pos_y);
}

/// @function spell_projectile_end(cast, gen)
function spell_projectile_end(_c, _gen) {
    if (_c.gen != _gen) return;
    _c.pending -= 1;
    spell__try_finish(_c);
}

/// Every hostile in a circle gets the nested effects (copied first: nested effects reuse the query buffer).
function spell__burst(_c, _effects, _a, _x, _y, _r) {
    var _G = global.__spell;
    var _n = actor_query_radius(_c.map, _x, _y, _r, _G.q, ACTOR_KIND_ALL, _c.aid, true);
    var _list = array_create(_n, undefined);
    array_copy(_list, 0, _G.q, 0, _n);
    for (var _i = 0; _i < _n; _i++) {
        if (spell__hostile(_c.S.fac, _list[_i])) spell__run(_c, _effects, _a, _list[_i], _list[_i].pos_x, _list[_i].pos_y);
    }
}

function spell__fx_area(_c, _e, _a, _t, _x, _y) {
    var _r = _e[$ "radius"] ?? _c.R.radius;
    var _cx = _x, _cy = _y;
    if ((_e[$ "at"] ?? "point") == "self" && _a != undefined) { _cx = _a.pos_x; _cy = _a.pos_y; }
    var _G = global.__spell;
    if (array_length(variable_struct_get_names(_c.R.vfx)) == 0) { _G.flash_x = _cx; _G.flash_y = _cy; _G.flash_r = _r; _G.flash_t = 0.3; }
    spell__burst(_c, _e.effects, _a, _cx, _cy, _r);
}

/// Jumps to the nearest hostile not hit yet (never twice).
function spell__fx_chain(_c, _e, _a, _t, _x, _y) {
    if (_t == undefined) return;
    var _G = global.__spell;
    var _seen = [_t.aid];
    var _cur = _t;
    var _jumps = _e[$ "jumps"] ?? 2;
    spell__run(_c, _e.effects, _a, _cur, _cur.pos_x, _cur.pos_y);
    for (var _j = 0; _j < _jumps; _j++) {
        var _n = actor_query_radius(_c.map, _cur.pos_x, _cur.pos_y, _e[$ "jump_px"] ?? 64, _G.q, ACTOR_KIND_ALL, _c.aid, true);
        var _next = undefined, _bd = infinity;
        for (var _i = 0; _i < _n; _i++) {
            var _o = _G.q[_i];
            if (array_get_index(_seen, _o.aid) >= 0 || !spell__hostile(_c.S.fac, _o)) continue;
            var _d = point_distance(_cur.pos_x, _cur.pos_y, _o.pos_x, _o.pos_y);
            if (_d < _bd) { _bd = _d; _next = _o; }
        }
        if (_next == undefined) break;
        _cur = _next;
        array_push(_seen, _cur.aid);
        spell__run(_c, _e.effects, _a, _cur, _cur.pos_x, _cur.pos_y);
    }
}

function spell__fx_aura(_c, _e, _a, _t, _x, _y) {
    var _G = global.__spell;
    for (var _i = 0; _i < _G.cfg.zones; _i++) {
        var _z = _G.zones[_i];
        if (_z.on) continue;
        _z.on = true; _z.cast = _c; _z.gen = _c.gen; _z.spikes = false;
        _z.follow = (_e[$ "at"] ?? "self") == "self";
        _z.x = _x; _z.y = _y;
        _z.radius = _e[$ "radius"] ?? 48;
        _z.t = (_e[$ "duration"] ?? 4) * _c.R.duration;
        _z.tick = max(0.1, _e[$ "tick_s"] ?? 0.5);
        _z.acc = 0;
        _z.effects = _e.effects;
        _c.pending += 1;
        return;
    }
}

function spell__zones_tick(_dt) {
    var _G = global.__spell;
    for (var _i = 0; _i < _G.cfg.zones; _i++) {
        var _z = _G.zones[_i];
        if (!_z.on) continue;
        var _c = _z.cast;
        if (_c.gen != _z.gen) { _z.on = false; continue; }
        var _a = actor_get(_c.aid);
        if (_z.spikes) { spell__spikes_tick(_z, _c, _a, _dt); continue; }
        if (_z.follow && _a != undefined) { _z.x = _a.pos_x; _z.y = _a.pos_y; }
        _z.t -= _dt;
        _z.acc += _dt;
        if (_z.acc >= _z.tick) { _z.acc -= _z.tick; spell__burst(_c, _z.effects, _a, _z.x, _z.y, _z.radius); }
        if (_z.t <= 0 && _c.gen == _z.gen) {
            _z.on = false;
            _c.pending -= 1;
            spell__try_finish(_c);
        }
    }
}

/// A line of ground spikes centred on the aimed point, pointing away from the caster: telegraphs first, then one
/// spike every interval; each enemy is hit once.
function spell__fx_spikes(_c, _e, _a, _t, _x, _y) {
    var _G = global.__spell;
    if (_a == undefined) return;
    for (var _i = 0; _i < _G.cfg.zones; _i++) {
        var _z = _G.zones[_i];
        if (_z.on) continue;
        _z.on = true; _z.cast = _c; _z.gen = _c.gen; _z.spikes = true; _z.follow = false;
        _z.ang = (point_distance(_a.pos_x, _a.pos_y, _x, _y) > 1) ? point_direction(_a.pos_x, _a.pos_y, _x, _y) : _c.angle;
        _z.len = (_e[$ "length"] ?? 96) * spell_vfx_scale(_c.R);
        _z.width = _e[$ "width"] ?? 20;
        _z.count = max(1, _e[$ "count"] ?? 5);
        _z.step = _e[$ "interval_s"] ?? 0.06;
        _z.delay = _e[$ "telegraph_s"] ?? 0.35;
        _z.x = _x - lengthdir_x(_z.len * 0.5, _z.ang);
        _z.y = _y - lengthdir_y(_z.len * 0.5, _z.ang);
        _z.t = 0; _z.next = 0; _z.hn = 0; _z.radius = 0;
        _z.effects = _e.effects;
        _c.pending += 1;
        if (_c.map == actor_current_map_id()) {
            var _tel = spell__vfx(_c.R, "travel");
            var _seg = _z.len / _z.count;
            for (var _k = 0; _k < _z.count; _k++) {
                var _d = (_k + 0.5) * _seg;
                combat_vfx_spawn(_tel, _z.x + lengthdir_x(_d, _z.ang), _z.y + lengthdir_y(_d, _z.ang), 0, 1, -1, _z.delay + _k * _z.step);
            }
        }
        return;
    }
}

function spell__spikes_tick(_z, _c, _a, _dt) {
    var _G = global.__spell;
    _z.t += _dt;
    var _seg = _z.len / _z.count;
    while (_z.next < _z.count && _z.t >= _z.delay + _z.next * _z.step - 0.0001) {
        var _d = _z.next * _seg;
        var _sx = _z.x + lengthdir_x(_d, _z.ang), _sy = _z.y + lengthdir_y(_d, _z.ang);
        var _mx = _z.x + lengthdir_x(_d + _seg * 0.5, _z.ang), _my = _z.y + lengthdir_y(_d + _seg * 0.5, _z.ang);
        if (_c.map == actor_current_map_id()) combat_vfx_spawn(spell__vfx(_c.R, "end"), _mx, _my, 0, spell_vfx_scale(_c.R));
        var _n = actor_query_radius(_c.map, _mx, _my, _seg + _z.width + global.__combat.max_hit_r, _G.q, ACTOR_KIND_ALL, _c.aid, true);
        var _list = array_create(_n, undefined);
        array_copy(_list, 0, _G.q, 0, _n);
        for (var _i = 0; _i < _n; _i++) {
            var _o = _list[_i];
            if (!spell__hostile(_c.S.fac, _o) || !combat_shape_test(CombatShape.RECT, _sx, _sy, _z.ang, _seg, _z.width, _o.pos_x, _o.pos_y, _o.hit_radius)) continue;
            var _seen = false;
            for (var _h = 0; _h < _z.hn; _h++) if (_z.hit[_h] == _o.aid) { _seen = true; break; }
            if (_seen || _z.hn >= array_length(_z.hit)) continue;
            _z.hit[_z.hn] = _o.aid;
            _z.hn += 1;
            spell__run(_c, _z.effects, _a, _o, _o.pos_x, _o.pos_y);
        }
        _z.next += 1;
    }
    if (_z.next >= _z.count && _c.gen == _z.gen) {
        _z.on = false;
        _c.pending -= 1;
        spell__try_finish(_c);
    }
}

/// A cone from the caster toward the aim: range px long, `angle` degrees wide, never through walls.
function spell__fx_cone(_c, _e, _a, _t, _x, _y) {
    var _G = global.__spell;
    if (_a == undefined) return;
    var _range = _c.R.range, _arc = _e[$ "angle"] ?? 70, _ang = _c.angle;
    if (_c.map == actor_current_map_id()) {
        var _mist = spell__vfx(_c.R, "end");
        var _s = spell_vfx_scale(_c.R);
        for (var _k = 0; _k < 6; _k++) {
            var _d = _range * ((_k == 0) ? 0.25 : ((_k < 3) ? 0.5 : 0.8));
            var _o = (_k == 0) ? 0 : ((_k < 3) ? (_k * 2 - 3) * _arc * 0.22 : (_k - 4) * _arc * 0.32);
            combat_vfx_spawn(_mist, _a.pos_x + lengthdir_x(_d, _ang + _o), _a.pos_y - 4 + lengthdir_y(_d, _ang + _o), 0, _s);
        }
    }
    var _n = actor_query_radius(_c.map, _a.pos_x, _a.pos_y, _range + global.__combat.max_hit_r, _G.q, ACTOR_KIND_ALL, _c.aid, true);
    var _list = array_create(_n, undefined);
    array_copy(_list, 0, _G.q, 0, _n);
    for (var _i = 0; _i < _n; _i++) {
        var _v = _list[_i];
        if (!spell__hostile(_c.S.fac, _v) || !combat_shape_test(CombatShape.ARC, _a.pos_x, _a.pos_y, _ang, _range, _arc, _v.pos_x, _v.pos_y, _v.hit_radius)) continue;
        if (!spell__los(_a, _v.pos_x, _v.pos_y)) continue;
        spell__run(_c, _e.effects, _a, _v, _v.pos_x, _v.pos_y);
    }
}

/// Consumes the aimed corpse and bursts around it; damage base grows by per_level x the corpse's level.
function spell__fx_corpse_blast(_c, _e, _a, _t, _x, _y) {
    var _lv = combat_corpse_level(_c.tid);
    if (!combat_corpse_remove(_c.tid, "consumed")) return;
    if (_c.map == actor_current_map_id()) {
        var _s = spell_vfx_scale(_c.R);
        combat_vfx_spawn(spell__vfx(_c.R, "end"), _x, _y - 4, 0, _s);
        combat_vfx_spawn(combat_vfx_row("shrapnel"), _x, _y - 4, 0, _s);
    }
    _c.base_add = (_e[$ "per_level"] ?? 0) * _lv;
    spell__burst(_c, _e.effects, _a, _x, _y, _c.R.radius);
    _c.base_add = 0;
}

/// Step 24: Raise Dead. XP 3 on success, 1 on failure (instead of the usual formula).
function spell__fx_raise(_c, _e, _a, _t, _x, _y) {
    if (_a == undefined) return;
    var _end = spell__vfx(_c.R, "end");
    var _out = legion_raise(_a, _c.tid, _c.R.level);
    if (_out != "raised" && _out != "failed") { if (_c.book) hud_feed(spell_reason_text(_out), "warn"); _c.book = false; return; }
    if (_c.map == actor_current_map_id()) for (var _w = -1; _w <= 1; _w++) combat_vfx_spawn(_end, _x + _w * 9, _y - abs(_w) * 3, 0, 1, -1, 1.2);
    if (_c.book) {
        spell_add_xp(_c.R[$ "id"], (_out == "raised") ? 3 : 1);
        if (global.__spell.book_aid < 0) {
            if (_out == "raised") hud_feed(T("corpse.msg.raised"), "good");
            else ui_toast((legion_tries_left() > 0) ? T("corpse.msg.failed", [legion_tries_left(), legion_last_pct()]) : T("corpse.msg.lost"), "warn");
        }
    }
    _c.book = false;
}

/// Step 24: Soul Harvest.
function spell__fx_harvest(_c, _e, _a, _t, _x, _y) {
    var _q = corpse_info(_c.tid);
    if (_a == undefined || _q == undefined) return;
    var _n = soul_yield(_q.level, _q.rarity, _q.stage, actor_get_stat(_a, "soul_yield_mult"));
    corpse_set_flag(_c.tid, CORPSE_F_HARVESTED);
    soul_add(_n);
    if (_c.map == actor_current_map_id()) combat_vfx_spawn(spell__vfx(_c.R, "end"), _x, _y, 0, 1, -1, 1.2);
    if (_c.book && global.__spell.book_aid < 0) ui_toast(T("corpse.msg.souls", [_n]), "good");
}

/// Moves toward the aim point, stopping before the first blocked spot.
function spell__fx_teleport(_c, _e, _a, _t, _x, _y) {
    if (_a == undefined) return;
    var _M = spell__map_of(_a);
    var _ax = _a.pos_x, _ay = _a.pos_y;
    var _dist = min(_c.R.range, point_distance(_ax, _ay, _x, _y));
    var _ang = point_direction(_ax, _ay, _x, _y);
    var _px = _ax, _py = _ay;
    var _steps = ceil(_dist / 4);
    for (var _k = 1; _k <= _steps; _k++) {
        var _s = min(_k * 4, _dist);
        var _nx = _ax + lengthdir_x(_s, _ang), _ny = _ay + lengthdir_y(_s, _ang);
        if (_M != undefined && !nav_circle_free(_M, _nx, _ny, _a.radius)) break;
        _px = _nx; _py = _ny;
    }
    actor_set_pos(_a, _px, _py);
}

/// Refused in spell_can_cast; never reached.
/// @function spell_possessable(target)
/// @returns {Bool} Living creatures and generic or notable townspeople; never undead, bosses, essential or story people
function spell_possessable(_t) {
    if (_t == undefined || !_t.alive) return false;
    var _tags = combat_cdef(_t.def_id).tags;
    if (array_get_index(_tags, "undead") >= 0 || array_get_index(_tags, "boss") >= 0) return false;
    if (global.__gm != undefined && story_gm__boss_of(_t.aid) != undefined) return false;
    if (_t.kind == ActorKind.MONSTER || _t.kind == ActorKind.ANIMAL) return true;
    if (_t.kind != ActorKind.NPC) return false;
    var _n = npc_get(_t.aid);
    return _n != undefined && _n.tier != NpcTier.ESSENTIAL;
}

/// Step 47: the charmed status gives the caster's side; whatever the target was doing stops.
function spell__fx_possess(_c, _e, _a, _t, _x, _y) {
    if (!spell_possessable(_t)) return;
    if (!combat_status_apply(_t, _e.status, (_e[$ "duration"] ?? 12) * _c.R.duration, 1, _c.aid, _c.S.kind, _c.S.owner)) return;
    spell__mark(_c, _t);
    combat_swing_cancel(_t);
    var _m = ai_component(_t);
    if (_m != undefined) { ai__set(_t, _m, AiState.IDLE); _m.target = -1; _m.wait = 0.3; _m.ignore_t = 0; }
}

/// A hard enough hit ends a charm (statuses.json `break_hit`, share of max HP).
function spell__break_charm(_p) {
    if (_p.dot || _p.killed) return;
    var _v = actor_get(_p.target_id);
    var _i = combat_status_find(_v, "charmed");
    if (_i >= 0 && _p.amount >= _v.cb.sd[_i].break_hit * actor_get_hp_max(_v)) combat_status_remove(_v, "charmed");
}

function spell__fx_stub(_c, _e, _a, _t, _x, _y) {
}

// =====================================================================================
// Hero input (called by the player controller)
// =====================================================================================

/// @function spell_hero_aim(hero, control, id)
/// @returns {Struct} Shared aim {x, y, angle, aid} from the mouse / stick
function spell_hero_aim(_a, _Ctl, _id) {
    var _G = global.__spell;
    var _m = _G.aim;
    var _R = spell_book_resolve(_id);
    var _range = (_R == undefined) ? 0 : _R.range;
    var _mouse = _Ctl.aim_src == PcAim.MOUSE;
    _m.angle = _Ctl.aim;
    if (_R != undefined && _R.target == "direction" && _Ctl.aim_src == PcAim.STICK) _m.angle = combat_aim_assist(_a, _m.angle, _range);
    if (_mouse) {
        _m.x = render_mouse_world_x();
        _m.y = render_mouse_world_y();
        _m.angle = point_direction(_a.pos_x, _a.pos_y - 6, _m.x, _m.y);
        if (_range > 0 && point_distance(_a.pos_x, _a.pos_y, _m.x, _m.y) > _range) {
            var _pa = point_direction(_a.pos_x, _a.pos_y, _m.x, _m.y);
            _m.x = _a.pos_x + lengthdir_x(_range, _pa);
            _m.y = _a.pos_y + lengthdir_y(_range, _pa);
        }
    } else {
        _m.x = _a.pos_x + lengthdir_x(_range, _m.angle);
        _m.y = _a.pos_y + lengthdir_y(_range, _m.angle);
    }
    _m.aid = -1;
    if (_R != undefined && _R.target == "corpse") _m.aid = combat_corpse_find(_a.map_id, _a.pos_x, _a.pos_y, _range, _m.x, _m.y);
    if (_R != undefined && _R.target == "actor") {
        var _px = _mouse ? render_mouse_world_x() : _m.x, _py = _mouse ? render_mouse_world_y() : _m.y;
        _m.aid = spell_pick_target(_a, _px, _py, _m.angle, _range);
        // Step 47: Possess may point at a townsperson, who is not hostile
        if (array_length(_R.effects) > 0 && _R.effects[0][$ "kind"] == "possess") {
            var _u = actor_query_nearest(_a.map_id, _px, _py, _G.cfg.pick_px, ACTOR_KIND_ALL, _a.aid, true);
            if (spell_possessable(_u)) _m.aid = _u.aid;
        }
    }
    return _m;
}

function spell__hero_try(_a, _Ctl, _id) {
    var _why = (spell_def(_id) == undefined) ? "unknown" : spell_cast(_a, _id, spell_hero_aim(_a, _Ctl, _id));
    if (_why != "") hud_feed(spell_reason_text(_why), "warn");
}

/// @function spell_hero_move_mult(hero)
/// @returns {Real} Move factor while casting / channelling
function spell_hero_move_mult(_a) {
    var _c = spell_current(_a.aid);
    return (_c == undefined) ? 1 : _c.R.move_mult;
}

/// @function spell_hero_input(hero, control)
/// @description After the controller step: a roll or `spell_cancel` cancels; hotbar keys cast. Direction / point /
///              area spells aim while held and cast on release.
function spell_hero_input(_a, _Ctl) {
    var _G = global.__spell;
    var _H = _G.hero;
    if (_Ctl.dodge_started || input_pressed("spell_cancel")) { _H.aiming = -1; spell_interrupt(_a.aid, "cancel"); }
    for (var _i = 0; _i < SPELL_SLOTS; _i++) {
        if (!input_pressed(global.__spell_actions[_i])) continue;
        var _id = _G.book.bar[_i];
        if (_id == "") continue;
        var _it = spell_bar_item(_id);
        if (_it != "") { inv_use_def(_it); continue; }      // Step 31: consumable on the hotbar
        var _cur = spell_current(_a.aid);
        if (_cur != undefined && _cur.phase == SpellPhase.CHANNEL && _cur.R[$ "id"] == _id) { spell_interrupt(_a.aid, "end"); continue; }
        var _D = spell_def(_id);
        if (_D != undefined && (_D.target == "direction" || _D.target == "point" || _D.target == "area" || _D.target == "corpse")) _H.aiming = _i;
        else spell__hero_try(_a, _Ctl, _id);
    }
    if (_H.aiming >= 0 && !input_held(global.__spell_actions[_H.aiming])) {
        var _sid = _G.book.bar[_H.aiming];
        _H.aiming = -1;
        if (_sid != "") spell__hero_try(_a, _Ctl, _sid);
    }
}

// =====================================================================================
// HUD cast bar, debug drawing, overlay
// =====================================================================================

/// @function spell_prov_cast(V)
/// @description HUD provider "cast": id, progress, red flash. No allocation.
function spell_prov_cast(_V) {
    var _a = actor_player_hero();
    var _c = (_a == undefined) ? undefined : spell_current(_a.aid);
    _V.cast_flash = global.__spell.hero.flash;
    if (_c == undefined) { _V.cast_id = ""; _V.cast_frac = 0; return; }
    _V.cast_id = _c.R[$ "id"];
    _V.cast_frac = (_c.phase == SpellPhase.CASTING) ? clamp(_c.t / max(0.01, _c.R.time_s), 0, 1)
        : 1 - clamp(_c.t / max(0.01, _c.R.max_s * _c.R.duration), 0, 1);
}

/// ABOVE pass: channel beams from the caster's cast origin to the target's centre.
function spell__draw_beams() {
    var _G = global.__spell;
    if (_G == undefined || _G.active <= 0) return;
    for (var _i = 0; _i < _G.cfg.pool; _i++) {
        var _c = _G.pool[_i];
        if (_c.phase != SpellPhase.CHANNEL || _c.map != actor_current_map_id()) continue;
        var _V = spell__vfx(_c.R, "travel");
        var _a = actor_get(_c.aid), _t = actor_get(_c.tid);
        if (_V == undefined || _V.kind != "beam" || _a == undefined || _t == undefined) continue;
        var _x0 = _a.pos_x, _y0 = _a.pos_y - 10, _x1 = _t.pos_x, _y1 = _t.pos_y - 6;
        var _len = point_distance(_x0, _y0, _x1, _y1), _ang = point_direction(_x0, _y0, _x1, _y1);
        var _fr = asset_anim_frame_at(_V.anim[0], _c.t);
        if (_V.add) gpu_set_blendmode(bm_add);
        for (var _d = 0; _d < _len; _d += 16) {
            // tiles are drawn from their centre; the last one is squashed to end on the target
            var _w = min(16, _len - _d);
            asset_draw_ext(_fr, _x0 + lengthdir_x(_d + _w * 0.5, _ang), _y0 + lengthdir_y(_d + _w * 0.5, _ang), _ang, _w / 16, 1, c_white, 1);
        }
        var _cap = combat_vfx_row("drain_cap");
        if (_cap != undefined) {
            var _cf = asset_anim_frame_at(_cap.anim[0], _c.t);
            asset_draw_ext(_cf, _x0, _y0, 0, 1, 1, c_white, 1);
            asset_draw_ext(_cf, _x1, _y1, 0, 1, 1, c_white, 1);
        }
        if (_V.add) gpu_set_blendmode(bm_normal);
    }
}

/// WORLD_UI pass: the ground reticle of point (Bone Spike line) and corpse spells (blast circle) while the key is
/// held (green = castable, red = not), plus the circle of dev area spells without effects art.
function spell__draw_world() {
    var _G = global.__spell;
    if (_G == undefined) return;
    var _col = draw_get_colour(), _al = draw_get_alpha();
    draw_set_alpha(0.7);
    if (_G.flash_t > 0) { draw_set_colour(c_fuchsia); draw_circle(_G.flash_x, _G.flash_y, _G.flash_r, true); }
    var _a = actor_player_hero();
    if (_G.hero.aiming >= 0 && _a != undefined) {
        var _id = _G.book.bar[_G.hero.aiming];
        var _R = (_id == "") ? undefined : spell_book_resolve(_id);
        if (_R != undefined && (_R.target == "point" || _R.target == "corpse")) {
            var _m = spell_hero_aim(_a, actor_player_control(), _id);
            draw_set_colour((spell_can_cast(_a, _id, _m) == "") ? c_lime : c_red);
            var _x = _m.x, _y = _m.y;
            if (_R.target == "corpse") {
                if (_m.aid >= 0) { _x = combat_corpse_pos_x(_m.aid); _y = combat_corpse_pos_y(_m.aid); }
                draw_circle(_x, _y, max(8, _R.radius), true);
            } else if (array_length(_R.effects) > 0 && _R.effects[0][$ "kind"] == "spikes") {
                var _len = (_R.effects[0][$ "length"] ?? 96) * spell_vfx_scale(_R), _hw = (_R.effects[0][$ "width"] ?? 20) * 0.5;
                var _ang = point_direction(_a.pos_x, _a.pos_y, _x, _y);
                var _ux = lengthdir_x(_len * 0.5, _ang), _uy = lengthdir_y(_len * 0.5, _ang);
                var _px = lengthdir_x(_hw, _ang + 90), _py = lengthdir_y(_hw, _ang + 90);
                draw_line(_x - _ux + _px, _y - _uy + _py, _x + _ux + _px, _y + _uy + _py);
                draw_line(_x - _ux - _px, _y - _uy - _py, _x + _ux - _px, _y + _uy - _py);
                draw_line(_x - _ux + _px, _y - _uy + _py, _x - _ux - _px, _y - _uy - _py);
                draw_line(_x + _ux + _px, _y + _uy + _py, _x + _ux - _px, _y + _uy - _py);
            } else draw_circle(_x, _y, 6, true);
        }
    }
    draw_set_colour(_col);
    draw_set_alpha(_al);
}

function spell__overlay_lines(_lines, _cols) {
    var _G = global.__spell;
    if (_G == undefined) return;
    array_push(_lines, "spells: casts " + string(_G.active) + "/" + string(_G.cfg.pool) + " (peak " + string(_G.peak) + ", refused "
        + string(_G.refused_pool) + "), gcd " + string_format(_G.book.gcd, 1, 2) + ", " + string_format(dev_prof_avg_ms("spells"), 1, 3) + " ms (budget 0.3)");
    array_push(_cols, c_white);
}
