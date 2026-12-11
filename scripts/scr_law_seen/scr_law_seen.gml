// scr_law_seen (IDE folder Society) — Step 52 part B: being recognised. Taint shows (bands tainted / marked / defiled are
// noticed within 4 / 8 / 12 tiles by Clerics and Inquisitors / plus guards / anybody); every observer keeps a SUSPICION
// 0-100 that rises per second with the Taint band, falls with Disguise and notoriety, and is raised by visible minions (+10 / s)
// and by necromancy cast in view (+30). 40 = suspicious, 70 = alerted, 100 = exposed: the crime `heresy` (an arrest follows).
// The hero's concealment state is the highest suspicion (hidden / suspicious / alerted / exposed) and goes to the HUD.
// Disguise sources come from the Step 29 API (hooded hoods 30, illusion 70): a witnessed fight or necromancy removes
// clothing sources (`cloth:*`) and halves an illusion (`illusion*`) for 5 game minutes. Minions in town: see crime_update.
// Suspicion is transient. Every number is a hash of ids (no random draws). Docs: docs/systems/law.md.

#macro CRIME_SEEN_SALT 5301

enum CrimeConceal { HIDDEN, SUSPICIOUS, ALERTED, EXPOSED }

/// @function crime_seen_init()
/// @description Called by crime_init (after tree_init): balance `law.seen`, listeners, the `disguise` tree system.
function crime_seen_init() {
    var _s = data_bal("law.seen", {});
    var _G = global.__crime;
    _G.sn = {
        base: data_get(_s, "base", 3), bf: data_get(_s, "band_factor", [0, 0.5, 1, 2]), rad: data_get(_s, "radius", [0, 4, 8, 12]),
        dis_k: data_get(_s, "dis_k", 0.8), r_cl: data_get(_s, "role_cleric", 2), r_inq: data_get(_s, "role_inquisitor", 2.5),
        p_lo: data_get(_s, "per_lo", 0.6), p_hi: data_get(_s, "per_hi", 1.4), t_susp: data_get(_s, "t_susp", 40), t_alert: data_get(_s, "t_alert", 70),
        t_expose: data_get(_s, "t_expose", 100), decay: data_get(_s, "decay", 5), minion: data_get(_s, "minion", 10), cast: data_get(_s, "cast", 30),
        gap: data_get(_s, "expose_gap", 30), hold: data_get(_s, "hold_s", 10), brk: data_get(_s, "break_min", 5),
        dis_at: data_get(_s, "disguised_at", 30), max_obs: floor(data_get(_s, "max_obs", 24))
    };
    var _lw = data_load_json("data/law.json");
    _G.dis_items = is_struct(_lw) ? data_get(_lw, "disguise_items", {}) : {};
    _G.susp = {};
    _G.conceal = CrimeConceal.HIDDEN;
    _G.hold_t = 0;
    _G.burst = 0;
    _G.burst_at = -999;
    _G.halved = [];
    _G.minatk_until = -1;
    evt_on("spell_cast_completed", CRIME_OWNER, crime__on_cast);
    evt_on("raise_performed", CRIME_OWNER, crime__on_raise);
    evt_on("equip_changed", CRIME_OWNER, crime__on_equip);
    tree_system_register("disguise", true);                      // planned disguise-perk nodes go live
}

// =====================================================================================
// Pure rules
// =====================================================================================

/// @function crime_susp_kind(npc_record)
/// @returns {Real} 0 anybody, 1 guard, 2 cleric, 3 inquisitor
function crime_susp_kind(_n) {
    if (_n.job == "inquisitor") return 3;
    if (_n.cls == "cleric" || _n.job == "cleric") return 2;
    return crime_is_guard(_n) ? 1 : 0;
}

/// @function crime_susp_band_of(taint)
/// @description Pure: the Taint band index (0 clean, 1 tainted, 2 marked, 3 defiled) of a value, without hysteresis.
/// @returns {Real}
function crime_susp_band_of(_taint) {
    return stats_taint_band_next(_taint, 0, 0, global.__taint.mins);
}

/// @function crime_susp_radius(band, detection_mult)
/// @returns {Real} Tiles within which that Taint band is noticed (0 / 4 / 8 / 12, times the culture's detection)
function crime_susp_radius(_band, _det) {
    var _r = global.__crime.sn.rad;
    return _r[clamp(_band, 0, array_length(_r) - 1)] * _det;
}

/// @function crime_susp_can_notice(band, kind)
/// @description Tainted: only Clerics and Inquisitors; marked: also guards; defiled: anyone; clean: nobody.
/// @returns {Bool}
function crime_susp_can_notice(_band, _kind) {
    if (_band <= 0) return false;
    if (_band == 1) return _kind >= 2;
    if (_band == 2) return _kind >= 1;
    return true;
}

/// @function crime_susp_perception(npc_id)
/// @description Pure: 0.6 .. 1.4, spread evenly over ids (golden-ratio sequence): sharp and dull eyes.
/// @returns {Real}
function crime_susp_perception(_id) {
    var _N = global.__crime.sn;
    var _f = frac(_id * 0.6180339887498949);
    return _N.p_lo + (_N.p_hi - _N.p_lo) * _f;
}

/// @function crime_susp_rate(band, disguise, detection_mult, kind, perception)
/// @description Pure: suspicion per second = base x band factor (0.5 / 1 / 2) x (1 - 0.8 x disguise / 100) x strictness x perception
///              x role (Cleric 2, Inquisitor 2.5). `disguise` is already reduced by notoriety.
/// @returns {Real}
function crime_susp_rate(_band, _disguise, _det, _kind, _perc) {
    var _N = global.__crime.sn;
    var _role = (_kind == 3) ? _N.r_inq : ((_kind == 2) ? _N.r_cl : 1);
    var _bf = _N.bf[clamp(_band, 0, array_length(_N.bf) - 1)];
    return _N.base * _bf * (1 - _N.dis_k * clamp(_disguise, 0, 100) / 100) * _det * _perc * _role;
}

/// @function crime_susp_trial(taint, disguise, observer_id, seconds, distance_tiles, kind, detection_mult)
/// @description Pure: does this observer reach 100 within `seconds` of watching (no minions, no casting)?
/// @returns {Bool}
function crime_susp_trial(_taint, _disguise, _id, _secs, _dist, _kind, _det) {
    var _band = crime_susp_band_of(_taint);
    if (!crime_susp_can_notice(_band, _kind) || _dist > crime_susp_radius(_band, _det)) return false;
    return crime_susp_rate(_band, _disguise, _det, _kind, crime_susp_perception(_id)) * _secs >= global.__crime.sn.t_expose;
}

/// @function crime_susp_odds(taint, disguise, kind, detection_mult, seconds)
/// @description The analytic share of observers (perception uniform 0.6 .. 1.4) who expose the hero in `seconds`.
/// @returns {Real} 0..1
function crime_susp_odds(_taint, _disguise, _kind, _det, _secs) {
    var _N = global.__crime.sn;
    var _band = crime_susp_band_of(_taint);
    if (!crime_susp_can_notice(_band, _kind)) return 0;
    var _k = crime_susp_rate(_band, _disguise, _det, _kind, 1);
    if (_k <= 0) return 0;
    var _x = _N.t_expose / (_k * _secs);
    return clamp((_N.p_hi - _x) / (_N.p_hi - _N.p_lo), 0, 1);
}

/// @function crime_conceal_of(max_suspicion)
/// @description Pure: 0 hidden (< 40), 1 suspicious (>= 40), 2 alerted (>= 70), 3 exposed (>= 100).
/// @returns {Real} CrimeConceal
function crime_conceal_of(_v) {
    var _N = global.__crime.sn;
    if (_v >= _N.t_expose) return CrimeConceal.EXPOSED;
    if (_v >= _N.t_alert) return CrimeConceal.ALERTED;
    if (_v >= _N.t_susp) return CrimeConceal.SUSPICIOUS;
    return CrimeConceal.HIDDEN;
}

// =====================================================================================
// Disguise
// =====================================================================================

/// @function crime_disguise_eff(town_id)
/// @returns {Real} The Disguise strength where notoriety is high: strength x (1 - notoriety / 100)
function crime_disguise_eff(_town) {
    return stats_disguise_strength() * (1 - clamp(rep_notoriety(_town), 0, 100) / 100);
}

/// @function crime_disguised()
/// @returns {Bool} Disguise strength >= 30 (what `disguised()` in dialogue asks)
function crime_disguised() { return stats_disguise_strength() >= global.__crime.sn.dis_at; }

/// @function crime_conceal()
/// @returns {Real} CrimeConceal of the hero now
function crime_conceal() { return (global.__crime == undefined) ? 0 : global.__crime.conceal; }

/// @function crime_disguise_break()
/// @description A witnessed fight or necromancy: clothing sources (`cloth:*`) are removed, an illusion (`illusion*`) is halved for 5 game minutes.
function crime_disguise_break() {
    var _G = global.__crime;
    var _src = stats_disguise_sources();
    var _now = clock_total();
    var _dead = [], _half = [];
    for (var _i = 0; _i < array_length(_src); _i++) {
        var _id = _src[_i].id;
        if (string_pos("cloth:", _id) == 1) array_push(_dead, _id);
        else if (string_pos("illusion", _id) == 1 && _src[_i].strength > 0) array_push(_half, { id: _id, orig: _src[_i].strength, exp: _src[_i].expires_at });
    }
    for (var _d = 0; _d < array_length(_dead); _d++) stats_disguise_remove(_dead[_d]);
    for (var _h = 0; _h < array_length(_half); _h++) {
        var _x = _half[_h];
        var _have = false;
        for (var _r = 0; _r < array_length(_G.halved); _r++) if (_G.halved[_r].id == _x.id) _have = true;
        if (_have) continue;                                     // already halved: no second halving
        array_push(_G.halved, { id: _x.id, orig: _x.orig, exp: _x.exp, ends: _now + _G.sn.brk });
        stats_disguise_add(_x.id, _x.orig * 0.5, _G.sn.brk);
    }
}

/// The five minutes are over: an illusion that had longer to run is back at full strength.
function crime_seen__restore(_now) {
    var _G = global.__crime;
    for (var _i = array_length(_G.halved) - 1; _i >= 0; _i--) {
        var _x = _G.halved[_i];
        if (_now < _x.ends) continue;
        array_delete(_G.halved, _i, 1);
        if (_x.exp < 0) stats_disguise_add(_x.id, _x.orig, 0);
        else if (_x.exp > _now) stats_disguise_add(_x.id, _x.orig, _x.exp - _now);
    }
}

function crime__on_equip(_p) {
    var _G = global.__crime;
    if (_G == undefined) return;
    if (_p.old_def != "" && variable_struct_exists(_G.dis_items, _p.old_def)) stats_disguise_remove("cloth:" + _p.old_def);
    if (_p.new_def != "" && variable_struct_exists(_G.dis_items, _p.new_def)) stats_disguise_add("cloth:" + _p.new_def, _G.dis_items[$ _p.new_def], 0);
}

/// A necromantic cast: everyone who sees it gains suspicion (+30) in the next update.
function crime__on_cast(_p) {
    var _G = global.__crime;
    if (_G == undefined || _p.actor_id != actor_player_aid() || !spell_exists(_p.spell_id) || spell_taint(_p.spell_id) <= 0) return;
    _G.burst = _G.sn.cast;
    _G.burst_at = clock_total();
}

/// Raising the dead in view (Step 24 `raise_performed`) is the same: heresy for those who see it.
function crime__on_raise(_p) {
    var _G = global.__crime;
    if (_G == undefined || _p.caster != actor_player_aid()) return;
    _G.burst = _G.sn.cast;
    _G.burst_at = clock_total();
}

// =====================================================================================
// The 10 Hz suspicion update (called by crime_update inside a lawful town)
// =====================================================================================

function crime_seen__set(_state) {
    var _G = global.__crime;
    if (_state == _G.conceal) return;
    _G.conceal = _state;
    evt_emit("concealment_changed", { state: _state });
    if (_state > CrimeConceal.HIDDEN) ui_toast(T("law.conceal." + string(_state)), (_state >= CrimeConceal.ALERTED) ? "bad" : "warn");
}

/// @function crime_seen_update(hero, town, jurisdiction_state, dt, now)
function crime_seen_update(_h, _T, _S, _dt, _now) {
    var _G = global.__crime;
    var _N = _G.sn;
    crime_seen__restore(_now);
    var _band = stats_taint_band();
    var _cult = crime_culture(_T);
    var _det = data_get(_cult, "detection", 1);
    var _minions = legion_active_count() > 0;
    var _burst = (_G.burst > 0 && _now - _G.burst_at <= 1);
    if (_G.hold_t > 0) _G.hold_t -= _dt;
    if (_band <= 0 && !_minions && !_burst && variable_struct_names_count(_G.susp) == 0) {
        if (_G.hold_t <= 0) crime_seen__set(CrimeConceal.HIDDEN);
        _G.burst = 0;
        return;
    }
    var _sight = (crime_night() ? _G.sight_night : _G.sight_day) * TILE * _det;
    var _rt = crime_susp_radius(_band, _det) * TILE;
    var _R = max(_rt, (_minions || _burst) ? _sight : 0);
    var _dis = crime_disguise_eff(_T.id);
    var _stamp = _G.frame;
    var _saw_cast = false;
    var _exposers = [];
    if (_R > 0) {
        var _M = (_h.map_id == actor_current_map_id()) ? world_maps_map() : undefined;
        var _n = actor_query_radius(_h.map_id, _h.pos_x, _h.pos_y, _R, _G.scratch, 1 << ActorKind.NPC, -1, true);
        var _cnt = 0;
        for (var _i = 0; _i < _n && _cnt < _N.max_obs; _i++) {
            var _a = _G.scratch[_i];
            var _nr = npc_get(_a.aid);
            if (_nr == undefined || _nr.dead) continue;
            var _d = point_distance(_a.pos_x, _a.pos_y, _h.pos_x, _h.pos_y);
            var _los = (_a.tier != ActorTier.ACTIVE || _M == undefined || ai_los(_M, _a.pos_x, _a.pos_y, _h.pos_x, _h.pos_y));
            if (!_los) continue;
            var _kind = crime_susp_kind(_nr);
            var _add = 0;
            if (_d <= _rt && crime_susp_can_notice(_band, _kind)) _add += crime_susp_rate(_band, _dis, _det, _kind, crime_susp_perception(_nr.npc_id)) * _dt;
            if (_d <= _sight) {
                if (_minions) _add += _N.minion * _dt;
                if (_burst) { _add += _G.burst; _saw_cast = true; }
            }
            if (_add <= 0) continue;
            _cnt += 1;
            var _k = string(_nr.npc_id);
            var _e = _G.susp[$ _k];
            if (_e == undefined) { _e = { v: 0, seen: 0, id: _nr.npc_id, kind: _kind }; _G.susp[$ _k] = _e; }
            _e.v = min(_N.t_expose, _e.v + _add);
            _e.seen = _stamp;
            if (_e.v >= _N.t_expose) array_push(_exposers, _nr);
        }
    }
    _G.burst = 0;
    if (_saw_cast) crime_disguise_break();
    var _max = 0;
    var _keys = variable_struct_get_names(_G.susp);
    for (var _j = 0; _j < array_length(_keys); _j++) {
        var _x = _G.susp[$ _keys[_j]];
        if (_x.seen != _stamp) {
            _x.v -= _N.decay * _dt;                              // out of sight: 5 a second
            if (_x.v <= 0) { variable_struct_remove(_G.susp, _keys[_j]); continue; }
        }
        _max = max(_max, _x.v);
    }
    if (array_length(_exposers) > 0 && _now - _S.expose_at >= _N.gap) {
        _S.expose_at = _now;
        _G.hold_t = _N.hold;
        for (var _q = 0; _q < array_length(_exposers); _q++) {
            var _eb = _G.susp[$ string(_exposers[_q].npc_id)];
            if (_eb != undefined) _eb.v = _N.t_alert - 10;
        }
        crime_seen__set(CrimeConceal.EXPOSED);
        crime_commit("heresy", 0, 0, _h.pos_x, _h.pos_y, _h.map_id, { no_warn: true, extra: _exposers });
        return;
    }
    var _st = crime_conceal_of(_max);
    if (_G.hold_t > 0) _st = max(_st, CrimeConceal.EXPOSED);
    crime_seen__set(_st);
}

/// @function crime_susp_of(npc_id)
/// @returns {Real} The suspicion this person holds of the hero now (0 when none)
function crime_susp_of(_id) {
    var _e = global.__crime.susp[$ string(_id)];
    return (_e == undefined) ? 0 : _e.v;
}
