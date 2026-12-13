// scr_guild_expose (IDE folder Quests) — Step 56 rule 6/7/10: the alias and its risks. Guild-wide suspicion 0..100
// (< 40 unaware, 40..99 suspected, 100 exposed), table-driven deltas (guild.json `suspicion`), the disguise factor
// 1 - 0.8 x strength / 100 on (a)-(c), observed trials x2, the guildmaster's private talk, exposure and expulsion, and
// killing members or staff. Docs: docs/systems/guild.md.

/// @function guild_expose_init()
function guild_expose_init() {
    evt_on("spell_cast_completed", GUILD_OWNER, guild__on_cast);
    evt_on("raise_performed", GUILD_OWNER, guild__on_raise);
    evt_on("legion_summoned", GUILD_OWNER, guild__on_summon);
    evt_on("npc_died", GUILD_OWNER, guild__on_npc_died);
}

// =====================================================================================
// Pure rules
// =====================================================================================

/// @function guild_disguise_mult(strength)
/// @description Pure: 1 - 0.8 x strength / 100 (Step 52's formula).
/// @returns {Real}
function guild_disguise_mult(_str) { return 1 - data_get(global.__guild.SU, "disguise_k", 0.8) * clamp(_str, 0, 100) / 100; }

/// @function guild_scaled_delta(base, disguise_strength, observed)
/// @description Pure: a (a)-(c) delta after the disguise factor and the observed-trial doubling (rounded, >= 0).
/// @returns {Real}
function guild_scaled_delta(_base, _str, _obs) {
    var _v = _base * guild_disguise_mult(_str);
    if (_obs) _v *= data_get(global.__guild.SU, "observed_mult", 2);
    return round(_v);
}

/// @function guild_deny_chance(willpower, liar)
/// @description Pure: 30 % + 1 % x Willpower (+30 % Cunning Liar), clamped 5..95 %.
/// @returns {Real} 0..1
function guild_deny_chance(_wp, _liar) {
    var _T = data_get(global.__guild.SU, "talk", {});
    var _p = data_get(_T, "base", 0.3) + data_get(_T, "per_willpower", 0.01) * _wp + (_liar ? data_get(_T, "liar_bonus", 0.3) : 0);
    return clamp(_p, data_get(_T, "min", 0.05), data_get(_T, "max", 0.95));
}

/// @function guild_suspicion_band(value)
/// @description Pure: "unaware" < 40 <= "suspected" < 100 <= "exposed".
/// @returns {String}
function guild_suspicion_band(_v) {
    var _U = global.__guild.SU;
    if (_v >= data_get(_U, "exposed", 100)) return "exposed";
    return (_v >= data_get(_U, "suspected", 40)) ? "suspected" : "unaware";
}

// =====================================================================================
// Suspicion
// =====================================================================================

/// @function guild_suspicion()
/// @returns {Real}
function guild_suspicion() { return global.__guild.st.susp; }

/// @function guild_suspicion_set(value, reason)
/// @description Clamps 0..100, emits guild_suspicion_changed; reaching 40 queues the private talk, 100 exposes.
function guild_suspicion_set(_v, _reason) {
    var _G = global.__guild, _S = _G.st;
    var _old = _S.susp;
    _S.susp = clamp(round(_v), 0, 100);
    if (_S.susp == _old) return;
    guild__emit("guild_suspicion_changed", { old: _old, value: _S.susp, reason: _reason });
    if (!_S.reg) return;
    if (_S.susp >= data_get(_G.SU, "exposed", 100)) { guild_expose(_reason); return; }
    if (_old < data_get(_G.SU, "suspected", 40) && _S.susp >= data_get(_G.SU, "suspected", 40)) {
        _S.talk_due = true;
        ui_toast(T("guild.msg.suspected"), "warn", 6);
    }
}

/// @function guild_suspicion_add(base, reason, [scaled])
/// @description scaled (default): the (a)-(c) rules - disguise factor and observed x2. Only while registered.
/// @returns {Real} What was added
function guild_suspicion_add(_base, _reason, _scaled = true) {
    var _S = global.__guild.st;
    if (!_S.reg || _base <= 0) return 0;
    var _d = _scaled ? guild_scaled_delta(_base, stats_disguise_strength(), guild_trial_observed()) : round(_base);
    if (_d > 0) guild_suspicion_set(_S.susp + _d, _reason);
    return _d;
}

/// Staff of a hall town: people whose job is a guild job.
/// @function guild_staff_of(town)
/// @returns {Array}
function guild_staff_of(_town) {
    var _out = [];
    var _jobs = global.__guild.staff;
    var _L = npc_town_list(_town);
    for (var _i = 0; _i < array_length(_L); _i++) {
        var _n = _L[_i];                                                  // records, not ids
        if (_n != undefined && !_n.dead && array_contains(_jobs, _n.job)) array_push(_out, _n);
    }
    return _out;
}

/// @function guild_is_staff(npc_record)
/// @returns {Bool}
function guild_is_staff(_n) { return _n != undefined && array_contains(global.__guild.staff, _n.job); }

/// @function guild_scan(hall_id, why)
/// @description 6a Taint scan (registration, trial hand-in, a Cleric in view): Step 52's per-observer model for the clerk
///              (or a Cleric of the staff); reaching suspicion 40 within the scan time adds +30 (scaled), once per visit.
/// @returns {Real} Added
function guild_scan(_hid, _why) {
    var _G = global.__guild;
    if (!_G.st.reg || !variable_global_exists("__crime") || global.__crime == undefined) return 0;
    var _key = _hid + "|" + _why;
    if (_G.visit_scanned[$ _key] ?? false) return 0;
    _G.visit_scanned[$ _key] = true;
    var _H = guild_hall(_hid);
    var _C = data_get(_G.SU, "scan", {});
    var _kind = 0, _perc = 1;
    if (_H != undefined) {
        var _staff = guild_staff_of(_H.town);
        for (var _i = 0; _i < array_length(_staff); _i++) {
            var _k = crime_susp_kind(_staff[_i]);
            if (_why == "cleric" && _k < 2) continue;
            if (_k >= _kind) { _kind = _k; _perc = crime_susp_perception(_staff[_i].npc_id); }
        }
    }
    if (_why == "cleric" && _kind < 2) return 0;
    return guild_scan_result(stats_taint_get(), _kind, _perc) ? guild_suspicion_add(data_get(_C, "add", 30), "scan " + _why) : 0;
}

/// @function guild_scan_result(taint, kind, perception)
/// @description Pure: does this observer reach the scan threshold (40) in the scan time (20 s), disguise left to the delta?
/// @returns {Bool}
function guild_scan_result(_taint, _kind, _perc) {
    var _C = data_get(global.__guild.SU, "scan", {});
    var _band = crime_susp_band_of(_taint);
    if (!crime_susp_can_notice(_band, _kind)) return false;
    return crime_susp_rate(_band, 0, 1, _kind, _perc) * data_get(_C, "seconds", 20) >= data_get(_C, "at", 40);
}

/// Who of the guild (staff or registered adventurers) sees a spot: Step 52's witness scan.
function guild__guild_witnesses(_px, _py, _map) {
    var _U = data_get(global.__guild.SU, "witness", {});
    var _w = crime_scan(_px, _py, _map, data_get(_U, "sight_tiles", 12) * TILE, data_get(_U, "hear_tiles", 3) * TILE, -1);
    var _out = [];
    for (var _i = 0; _i < array_length(_w); _i++) if (guild_is_staff(_w[_i]) || guild_npc_is_member(_w[_i].npc_id)) array_push(_out, _w[_i]);
    return _out;
}

/// Necromancy seen by the guild (6b), or done inside a hall (6c: summoning / raising = 100).
function guild__necro_act(_kind, _px, _py, _map) {
    var _G = global.__guild;
    if (!_G.st.reg) return;
    var _H = guild_hall_at(_px, _py, _map);
    if (_H != undefined && _kind != "spell") {
        guild_suspicion_set(data_get(data_get(_G.SU, "hall", {}), _kind, 100), _kind + " in hall");
        return;
    }
    if (array_length(guild__guild_witnesses(_px, _py, _map)) == 0) return;
    guild_suspicion_add(data_get(data_get(_G.SU, "witness", {}), _kind, 0), _kind + " witnessed");
}

function guild__on_cast(_p) {
    if (!guild_registered() || _p.actor_id != actor_player_aid() || !spell_exists(_p.spell_id) || spell_taint(_p.spell_id) <= 0) return;
    var _h = actor_player_hero();
    if (_h != undefined) guild__necro_act("spell", _h.pos_x, _h.pos_y, _h.map_id);
}

function guild__on_raise(_p) {
    if (!guild_registered() || _p.caster != actor_player_aid()) return;
    guild__necro_act("raise", _p.pos_x, _p.pos_y, _p.map_id);
}

function guild__on_summon(_p) {
    if (!guild_registered()) return;
    var _h = actor_player_hero();
    if (_h == undefined) return;
    guild__necro_act("summon", _h.pos_x, _h.pos_y, _h.map_id);
}

/// @function guild_hero_necro_gear()
/// @returns {Bool} An equipped item carries a necro tag (bone staff, Soul Vessel)
function guild_hero_necro_gear() {
    var _tags = data_get(data_get(global.__guild.SU, "gear", {}), "tags", ["necro"]);
    for (var _i = 0; _i < EQUIP_N; _i++) {
        var _s = equip_get(_i);
        if (_s == undefined) continue;
        var _d = item_def(_s.def_id);
        if (_d == undefined) continue;
        var _t = data_get(_d, "tags", []);
        for (var _k = 0; _k < array_length(_tags); _k++) if (array_contains(_t, _tags[_k])) return true;
    }
    return false;
}

/// 1 Hz: the visit (scans reset on leaving), necro gear in a staff member's sight (6c), Cleric staff (6a), the talk.
/// @function guild_expose_tick()
function guild_expose_tick() {
    var _G = global.__guild, _S = _G.st;
    var _H = guild_hall_of_hero();
    var _hid = (_H == undefined) ? "" : _H.id;
    if (_hid != _G.visit_hall) { _G.visit_hall = _hid; _G.visit_scanned = {}; _G.gear_t = 0; _G.talk_wait = false; }
    if (_H == undefined || !_S.reg) return;
    if (_S.talk_due && !_G.talk_wait && guild_open_now() && ui_stack_depth() == 0) { guild_talk_open(); return; }
    var _h = actor_player_hero();
    var _U = data_get(_G.SU, "gear", {});
    var _seen = false, _cleric = false;
    var _staff = guild_staff_of(_H.town);
    for (var _i = 0; _i < array_length(_staff); _i++) {
        var _a = actor_get(_staff[_i].npc_id);
        if (_a == undefined || _a.map_id != _h.map_id) continue;
        if (point_distance(_a.pos_x, _a.pos_y, _h.pos_x, _h.pos_y) > data_get(_U, "sight_tiles", 8) * TILE) continue;
        _seen = true;
        if (crime_susp_kind(_staff[_i]) >= 2) _cleric = true;
    }
    if (_cleric) guild_scan(_hid, "cleric");
    if (!_seen || !guild_hero_necro_gear()) { _G.gear_t = 0; return; }
    _G.gear_t += 1;
    if (_G.gear_t < data_get(_U, "seconds", 5)) return;
    _G.gear_t = 0;
    var _today = guild_today();
    if (_S.gear_day != _today) { _S.gear_day = _today; _S.gear_added = 0; }
    var _room = data_get(_U, "day_cap", 15) - _S.gear_added;
    if (_room <= 0) return;
    _S.gear_added += guild_suspicion_add(min(data_get(_U, "add", 5), _room), "necro gear");
}

/// @function guild_rumour_check(day)
/// @description 6e (daily): a staff member holding a necromancy_seen memory of the hero with confidence >= 0.6: +40 once per memory.
function guild_rumour_check(_day) {
    var _G = global.__guild, _S = _G.st;
    if (!variable_global_exists("__mem") || global.__mem == undefined) return;
    var _R = data_get(_G.SU, "rumour", {});
    var _t = mem_type_index_of(data_get(_R, "memory", "necromancy_seen"));
    if (_t < 0) return;
    var _min = data_get(_R, "confidence", 0.6) * 100;
    var _L = guild_halls();
    for (var _h = 0; _h < array_length(_L); _h++) {
        if (!_L[_h].built) continue;
        var _staff = guild_staff_of(_L[_h].town);
        for (var _i = 0; _i < array_length(_staff); _i++) {
            var _C = mem_container(_staff[_i].npc_id);
            if (_C == undefined) continue;
            for (var _e = 0; _e < array_length(_C.e); _e++) {
                var _m = _C.e[_e];
                if (_m.t != _t || _m.s != MEM_HERO || _m.c < _min) continue;
                var _key = string(_staff[_i].npc_id) + "|" + string(_m.d);
                if (_S.rumours[$ _key] ?? false) continue;
                _S.rumours[$ _key] = true;
                guild_suspicion_add(data_get(_R, "add", 40), "rumour", false);
                if (!_S.reg) return;
            }
        }
    }
}

// =====================================================================================
// The private talk (suspected)
// =====================================================================================

/// @function guild_talk_open()
/// @description The guildmaster's talk: Deny / Confess (a modal; Part B replaces it with a Step 38 dialogue set).
function guild_talk_open() {
    var _S = global.__guild.st;
    _S.talk_due = false;
    ui_modal_open(T("guild.talk.title"), T("guild.talk.body"), [T("guild.talk.deny"), T("guild.talk.confess")], function(_i) {
        if (_i < 0) { global.__guild.st.talk_due = true; global.__guild.talk_wait = true; return; }   // Esc: next visit
        guild_talk_resolve(_i == 1);
    });
}

/// @function guild_talk_resolve(confess)
/// @description Deny: chance 30 % + Willpower % (+30 % Cunning Liar), success -20, failure +20. Confess: exposed.
///              The roll is a hash of (world seed, talk number, day): no dice.
/// @returns {Bool} The denial held (false for a confession)
function guild_talk_resolve(_confess) {
    var _G = global.__guild, _S = _G.st;
    var _T = data_get(_G.SU, "talk", {});
    _S.talks += 1;
    if (_confess) { guild_expose("confession"); return false; }
    var _h = actor_player_hero();
    var _wp = (_h == undefined) ? 0 : stats_attr_value(_h, stats_index("willpower"));
    var _liar = story_flag_get(data_get(_T, "liar_flag", "bg.cunning_liar")) == true;
    var _ok = rng_hash01(sim_seed(), _S.talks, guild_today()) < guild_deny_chance(_wp, _liar);
    if (_ok) { guild_suspicion_set(_S.susp + data_get(_T, "deny", -20), "denied"); ui_toast(T("guild.msg.denied"), "good", 5); }
    else { ui_toast(T("guild.msg.deny_failed"), "bad", 5); guild_suspicion_set(_S.susp + data_get(_T, "fail", 20), "deny failed"); }
    return _ok;
}

// =====================================================================================
// Exposure and expulsion (rule 7)
// =====================================================================================

/// @function guild_expose(reason)
/// @description Exposed: expelled with a heresy report through Step 52 (hall = location, staff = witnesses).
function guild_expose(_reason) {
    var _G = global.__guild;
    if (!_G.st.reg) return;
    _G.stats.exposed += 1;
    guild_expel(_reason, true);
}

/// @function guild_expel(reason, heresy)
/// @description Card revoked, standing <= -60, vault items back to the hero, registered adventurers remember (-30), 30-day
///              lock (then 500 crowns while standing >= -40). heresy: also the Step 52 crime and guild_exposed.
function guild_expel(_reason, _heresy) {
    var _G = global.__guild, _S = _G.st;
    if (!_S.reg) return;
    _S.reg = false;
    _S.expelled = true;
    _S.exposed = _heresy;
    _S.talk_due = false;
    _S.cooldown_until = guild_today() + data_get(_G.RG, "cooldown_days", 30);
    var _cap = data_get(_G.SD, "expelled_at", -60);
    if (guild_standing() > _cap) rep_standing_set(_G.fac, _cap, "guild expelled");
    if (_G.dry) return;                                                   // selftests: state only
    guild_card_revoke();
    var _back = guild_vault_return();
    var _keep = guild_active_postings();
    for (var _i = 0; _i < array_length(_keep); _i++) {                    // the guild's work is taken back, no further penalty
        variable_struct_remove(_S.by_inst, _keep[_i].inst);
        quest_fail(_keep[_i].inst, "script");
        _keep[_i].st = "failed";
    }
    _S.trial = undefined;
    guild_registry_betrayal();
    var _h = actor_player_hero();
    var _H = (_h == undefined) ? undefined : (guild_hall_of_hero() ?? guild_hall_nearest(_h.pos_x / TILE, _h.pos_y / TILE));
    if (_heresy && _H != undefined) {
        var _wit = guild_staff_of(_H.town);
        crime_commit("heresy", 0, 0, _H.tx * TILE + 8, _H.ty * TILE + 8, WMAPS_OVERWORLD, { extra: _wit, no_warn: true });
        var _T = town_get(_H.town);
        if (_T != undefined) chron_add("guild", chron_region_of(_T), _T.id, "guild.chron.exposed", [T(_T.name_key), _S.name], 0.7);
    } else if (_H != undefined) {
        var _T2 = town_get(_H.town);
        if (_T2 != undefined) chron_add("guild", chron_region_of(_T2), _T2.id, "guild.chron.expelled", [_S.name], 0.5);
    }
    ui_toast(T(_heresy ? "guild.msg.exposed" : "guild.msg.expelled"), "bad", 8);
    if (_heresy) guild__emit("guild_exposed", { reason: _reason, hall: (_H == undefined) ? "" : _H.id });
    guild__emit("guild_expelled", { reason: _reason, heresy: _heresy, vault_returned: _back });
    log_info("guild", "expelled (" + _reason + (_heresy ? ", exposed" : "") + "), " + string(_back) + " vault stacks returned");
}

/// Rule 10: killing a registered member (-40, witnessed), killing staff or anyone inside a hall (expulsion).
function guild__on_npc_died(_p) {
    var _G = global.__guild;
    guild_registry_on_died(_p);
    if (!_G.st.reg || (_p[$ "abstract"] ?? false)) return;
    if (!npc_fallout_is_hero_kill(_p.npc_id, _p.killer_id)) return;
    var _n = npc_get(_p.npc_id);
    var _px = _p.pos[0], _py = _p.pos[1];
    var _in = guild_hall_at(_px, _py, WMAPS_OVERWORLD) != undefined;
    var _member = _p[$ "guild_member"] ?? false;
    if (_member && (_in || array_length(crime_scan(_px, _py, WMAPS_OVERWORLD, 12 * TILE, 3 * TILE, _p.npc_id)) > 0))
        guild_standing_add(data_get(_G.PN, "kill_member", -40), "killed a member");
    if (_in || guild_is_staff(_n)) guild_expel(_in ? "killing in a hall" : "killed guild staff", false);
}
