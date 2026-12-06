/// scr_stats_prog (IDE folder Actors) — Step 18 progression (prefix stats_): the XP curve and kill XP tables, levels
/// and level-up grants, attribute investment (commit of pending points), milestones / perks (generated modifiers),
/// titles, spell-tier cap, respec stub, the temporary kill XP wiring, the `stats` save module (v1, after `actors`),
/// the header `level` provider. Events: xp_gained, level_up, attr_changed, attr_milestone (docs/systems/events.md).
/// Numbers: balance.json `progression` + `stats` (docs/schemas/balance.md). Docs: docs/systems/stats.md.

// =====================================================================================
// Build (from stats__build) + init
// =====================================================================================

/// Reads balance `progression` into the registry: XP table, kills-per-level anchors, difficulty, grants, titles.
function stats__prog_build(_G) {
    _G.level_cap = clamp(data_bal("progression.level_cap", 100), 2, 1000);
    _G.xp_base = max(1, data_bal("progression.xp_base", 60));
    _G.xp_exp = max(0.1, data_bal("progression.xp_exp", 1.85));
    // xp_tab[L] = XP needed to go from L to L + 1 (0 at the cap); index 0 unused
    _G.xp_tab = array_create(_G.level_cap + 1, 0);
    for (var _l = 1; _l < _G.level_cap; _l++) _G.xp_tab[_l] = floor(_G.xp_base * power(_l, _G.xp_exp) + 0.5);     // half up (Python mirror)
    // kills per level: anchors [[level, K], ...] sorted by level, linear between, flat outside
    var _kp = data_bal("progression.kills_per_level", []);
    _G.k_lv = []; _G.k_val = [];
    if (is_array(_kp)) {
        for (var _i = 0; _i < array_length(_kp); _i++) {
            var _p = _kp[_i];
            if (!is_array(_p) || array_length(_p) < 2 || !is_numeric(_p[0]) || !is_numeric(_p[1]) || _p[1] <= 0) {
                log_error("stats", "balance.json :: progression.kills_per_level[" + string(_i) + "] :: - :: needs [level, kills > 0]");
                continue;
            }
            array_push(_G.k_lv, _p[0]); array_push(_G.k_val, _p[1]);
        }
    }
    if (array_length(_G.k_lv) == 0) { _G.k_lv = [1]; _G.k_val = [8]; }
    _G.d_up_step = data_bal("progression.diff_up_step", 0.1);
    _G.d_up_cap = data_bal("progression.diff_up_cap", 1.5);
    _G.d_flat = data_bal("progression.diff_flat_below", 4);
    _G.d_down_step = data_bal("progression.diff_down_step", 0.15);
    _G.d_down_floor = data_bal("progression.diff_down_floor", 0.1);
    _G.lu_attr = data_bal("progression.attr_points", 5);
    _G.lu_skill = data_bal("progression.skill_points", 1);
    _G.lu_skill_from = data_bal("progression.skill_from_level", 2);
    _G.lu_tenth = max(1, data_bal("progression.tenth_every", 10));
    _G.lu_tenth_attr = data_bal("progression.tenth_attr_points", 3);
    _G.lu_tenth_skill = data_bal("progression.tenth_skill_points", 1);
    _G.tier_every = max(1, data_bal("progression.spell_tier_every", 10));
    _G.tier_max = max(1, data_bal("progression.spell_tier_max", 10));
    _G.respec_free = data_bal("progression.respec_free_until", 10);
    _G.respec_div = max(1, data_bal("progression.respec_souls_div", 5));
    var _kk = data_bal("progression.kill_xp_kinds", ["monster", "animal"]);
    _G.kill_kinds = 0;
    if (is_array(_kk)) for (var _j = 0; _j < array_length(_kk); _j++) {
        var _kind = actor_kind_from_name(string(_kk[_j]));
        if (_kind >= 0) _G.kill_kinds |= (1 << _kind);
        else log_error("stats", "balance.json :: progression.kill_xp_kinds :: - :: unknown kind '" + string(_kk[_j]) + "'");
    }
    // titles granted by level (titles.json rows with source "level"), sorted by level
    _G.titles = [];
    var _ids = data_ids("titles");
    for (var _t = 0; _t < array_length(_ids); _t++) {
        var _row = data_row("titles", _ids[_t]);
        if ((_row[$ "source"] ?? "level") != "level") continue;
        array_push(_G.titles, { id: _row.id, level: _row.level, name_key: _row.name_key });
    }
    array_sort(_G.titles, function(_x, _y) { return _x.level - _y.level; });
}

/// Second half of stats_init: save module, header provider, kill XP listener.
function stats__prog_init() {
    save_register("stats", 1, stats__save_module, stats__load_module, stats__migrate_module, 135, ["actors"]);
    save_register_fixup("stats", stats__fixup_module);
    save_header_provider("level", stats__header_level);
    // Step 19: kill XP is awarded by combat to the killer / legion owner (scr_combat::combat__award_xp); the Step 18
    // temporary actor_died listener was removed.
}

// =====================================================================================
// Curve and kill XP (pure; Python mirror: tools/xp_curve.py)
// =====================================================================================

/// @function stats_xp_next(level)
/// @description XP to go from level to level + 1: xp_base × level^xp_exp rounded half up; 0 at (or above) the cap.
/// @returns {Real}
function stats_xp_next(_l) {
    var _G = global.__stats.G;
    _l = floor(_l);
    if (_l < 1) _l = 1;
    return (_l >= _G.level_cap) ? 0 : _G.xp_tab[_l];
}

/// @function stats_xp_total(level)
/// @description Total XP from level 1 to reach `level` (stats_xp_total(100) = 10,401,421 with the default curve).
/// @returns {Real}
function stats_xp_total(_l) {
    var _G = global.__stats.G;
    var _t = 0;
    var _to = min(floor(_l), _G.level_cap);
    for (var _i = 1; _i < _to; _i++) _t += _G.xp_tab[_i];
    return _t;
}

/// @function stats_kills_per_level(monster_level)
/// @description K(m): even-level kills per level; anchors from balance progression.kills_per_level (8 at ≤ 10,
///              25 at 30, 60 at 60, 120 at 90 and above), linear in between.
/// @returns {Real}
function stats_kills_per_level(_m) {
    var _G = global.__stats.G;
    var _lv = _G.k_lv, _kv = _G.k_val;
    var _n = array_length(_lv);
    if (_m <= _lv[0]) return _kv[0];
    for (var _i = 1; _i < _n; _i++) {
        if (_m <= _lv[_i]) {
            var _span = _lv[_i] - _lv[_i - 1];
            var _f = (_span > 0) ? (_m - _lv[_i - 1]) / _span : 1;
            return lerp(_kv[_i - 1], _kv[_i], _f);
        }
    }
    return _kv[_n - 1];
}

/// @function stats_diff_mult(d)
/// @description Level difference multiplier, d = monster level − player level: d ≥ 0 → min(1.5, 1 + 0.1·d);
///              −4..−1 → 1; d ≤ −5 → max(0.1, 1 − 0.15·(−d − 4)).
/// @returns {Real}
function stats_diff_mult(_d) {
    var _G = global.__stats.G;
    if (_d >= 0) return min(_G.d_up_cap, 1 + _G.d_up_step * _d);
    if (-_d <= _G.d_flat) return 1;
    return max(_G.d_down_floor, 1 - _G.d_down_step * (-_d - _G.d_flat));
}

/// @function stats_kill_xp(monster_level, player_level, [rarity_mult])
/// @description xp_next(m) / K(m) × diff(m − p) × rarity, rounded half up, at least 1. Rarity: 1 until monster ranks exist
///              (TODO(step-20): elite / champion / boss multipliers from data).
/// @returns {Real}
function stats_kill_xp(_m, _p, _rarity = 1) {
    var _G = global.__stats.G;
    _m = clamp(floor(_m), 1, _G.level_cap);
    var _base = (_m >= _G.level_cap) ? _G.xp_tab[_G.level_cap - 1] : _G.xp_tab[_m];
    var _k = stats_kills_per_level(_m);
    if (_k <= 0) return 0;
    return max(1, floor(_base / _k * stats_diff_mult(_m - _p) * _rarity + 0.5));
}

// =====================================================================================
// Reads
// =====================================================================================

/// @function stats_kill_xp_kind(kind)
/// @description Step 19: true if killing an actor of this ActorKind gives kill XP (balance progression.kill_xp_kinds).
/// @returns {Bool}
function stats_kill_xp_kind(_k) {
    return (_k >= 0) && ((global.__stats.G.kill_kinds & (1 << _k)) != 0);
}

/// @function stats_level(actor)
/// @returns {Real} Level (1 for an actor without a record)
function stats_level(_a) {
    var _R = stats_record(_a);
    return (_R == undefined) ? 1 : _R.level;
}

/// @function stats_xp(actor)
/// @returns {Real} XP into the current level
function stats_xp(_a) {
    var _R = stats_record(_a);
    return (_R == undefined) ? 0 : _R.xp;
}

/// @function stats_attr_points(actor)
/// @returns {Real} Unspent attribute points
function stats_attr_points(_a) {
    var _R = stats_record(_a);
    return (_R == undefined) ? 0 : _R.ap;
}

/// @function stats_skill_points(actor)
/// @returns {Real} Unspent skill points (the skill tree, Step 26, spends and refunds them)
function stats_skill_points(_a) {
    var _R = stats_record(_a);
    return (_R == undefined) ? 0 : _R.sp;
}

/// @function stats_skill_points_add(actor, n)
/// @description Adds (or with a negative n takes) unspent skill points; never below 0. The skill tree calls it.
function stats_skill_points_add(_a, _n) {
    var _R = stats_record(_a);
    if (_R == undefined || !stats__finite(_n)) return;
    _R.sp = max(0, _R.sp + _n);
}

/// @function stats_invested(actor, attr_ix)
/// @returns {Real} Invested points in an attribute
function stats_invested(_a, _i) {
    var _R = stats_record(_a);
    return (_R == undefined || _i < 0 || _i >= STATS_ATTR_N) ? 0 : _R.inv[_i];
}

/// @function stats_spell_tier_cap(actor)
/// @description min(10, 1 + floor(level / 10)): highest spell tier the actor may learn (read by Step 24).
/// @returns {Real}
function stats_spell_tier_cap(_a) {
    var _G = global.__stats.G;
    return min(_G.tier_max, 1 + floor(stats_level(_a) / _G.tier_every));
}

/// @function stats_title(actor)
/// @returns {String} Id of the highest level title reached ("" none)
function stats_title(_a) {
    var _G = global.__stats.G;
    var _l = stats_level(_a);
    var _id = "";
    for (var _i = 0; _i < array_length(_G.titles); _i++) if (_G.titles[_i].level <= _l) _id = _G.titles[_i].id;
    return _id;
}

/// @function stats_title_name(title_id)
/// @returns {String} Player-visible title ("" for "")
function stats_title_name(_id) {
    if (_id == "") return "";
    var _row = data_row("titles", _id);
    return (_row == undefined) ? _id : T(_row.name_key);
}

/// @function stats_has_flag(actor, flag)
/// @description Perk flags reached (e.g. "cheat_death", "heavy_weapons"), read by the systems that own them.
/// @returns {Bool}
function stats_has_flag(_a, _flag) {
    var _R = stats_record(_a);
    return (_R != undefined) && (_R.flags[$ _flag] ?? false);
}

/// @function stats_next_perk(actor, attr_ix, [invested])
/// @returns {Struct|Undefined} The next perk of an attribute above `invested` (default: committed points)
function stats_next_perk(_a, _i, _inv = undefined) {
    var _G = global.__stats.G;
    if (_i < 0 || _i >= STATS_ATTR_N) return undefined;
    var _pts = (_inv == undefined) ? stats_invested(_a, _i) : _inv;
    var _pk = _G.perks[_i];
    for (var _p = 0; _p < array_length(_pk); _p++) if (_pk[_p].at > _pts) return _pk[_p];
    return undefined;
}

// =====================================================================================
// XP and levels
// =====================================================================================

/// @function stats_add_xp(actor, amount, [source])
/// @description Adds XP to an attribute-profile actor (the hero); level-ups happen in a loop (one level_up event
///              each). At the cap XP stays 0. Emits xp_gained {actor_id, amount, source, level, xp}.
/// @returns {Real} Levels gained
function stats_add_xp(_a, _amt, _src = "") {
    var _R = stats_record(_a);
    if (_R == undefined || _R.profile != StatsProfile.ATTRIBUTE) return 0;
    if (!stats__finite(_amt) || _amt <= 0) return 0;
    var _G = global.__stats.G;
    _amt = floor(_amt + 0.5);
    var _gained = 0;
    if (_R.level < _G.level_cap) {
        _R.xp += _amt;
        while (_R.level < _G.level_cap && _R.xp >= _G.xp_tab[_R.level]) {
            _R.xp -= _G.xp_tab[_R.level];
            stats__level_up(_a, _R);
            _gained += 1;
        }
        if (_R.level >= _G.level_cap) _R.xp = 0;
    }
    var _p = evt_scratch();
    _p.actor_id = _R.aid; _p.amount = _amt; _p.source = _src; _p.level = _R.level; _p.xp = _R.xp;
    evt_emit("xp_gained", _p);
    return _gained;
}

/// One level: +attr / +skill points (+bonus every 10th level), full heal, level_up event (title, spell tier).
function stats__level_up(_a, _R) {
    var _G = global.__stats.G;
    _R.level += 1;
    var _l = _R.level;
    var _ap = _G.lu_attr, _sp = (_l >= _G.lu_skill_from) ? _G.lu_skill : 0;
    var _title = "";
    if (_l mod _G.lu_tenth == 0) {
        _ap += _G.lu_tenth_attr;
        _sp += _G.lu_tenth_skill;
        for (var _i = 0; _i < array_length(_G.titles); _i++) if (_G.titles[_i].level == _l) _title = _G.titles[_i].id;
    }
    _R.ap += _ap;
    _R.sp += _sp;
    _R.dirty = true;
    stats_heal_full(_a);
    var _p = evt_scratch();
    _p.actor_id = _R.aid; _p.level = _l; _p.attr_points = _ap; _p.skill_points = _sp; _p.title_id = _title;
    _p.spell_tier = min(_G.tier_max, 1 + floor(_l / _G.tier_every));
    evt_emit("level_up", _p);
}

/// @function stats_raise_level(actor, level)
/// @description Dev: level-ups (with grants and events) until `level`; never lowers. XP into the level = 0.
/// @returns {Real} Levels gained
function stats_raise_level(_a, _to) {
    var _R = stats_record(_a);
    if (_R == undefined || _R.profile != StatsProfile.ATTRIBUTE) return 0;
    var _G = global.__stats.G;
    _to = clamp(floor(_to), 1, _G.level_cap);
    var _n = 0;
    while (_R.level < _to) { stats__level_up(_a, _R); _n += 1; }
    if (_n > 0) _R.xp = 0;
    return _n;
}

// =====================================================================================
// Attribute investment, milestones, perks
// =====================================================================================

/// @function stats_can_commit(actor, pending)
/// @description pending = array of 6 point counts (≥ 0). Valid when the sum ≤ unspent points and every attribute
///              stays ≤ the cap (balance stats.attr_cap).
/// @returns {Bool}
function stats_can_commit(_a, _pend) {
    var _R = stats_record(_a);
    if (_R == undefined || !is_array(_pend) || array_length(_pend) < STATS_ATTR_N) return false;
    var _G = global.__stats.G;
    var _sum = 0;
    for (var _i = 0; _i < STATS_ATTR_N; _i++) {
        var _v = _pend[_i];
        if (!is_numeric(_v) || _v < 0 || _v != floor(_v)) return false;
        if (_R.inv[_i] + _v > _G.attr_cap) return false;
        _sum += _v;
    }
    return _sum <= _R.ap;
}

/// @function stats_commit(actor, pending)
/// @description Spends unspent points (pending = array of 6): invested += pending, milestones / perks regenerated,
///              events attr_changed {actor_id, attr, value, delta} per attribute and attr_milestone for each new
///              milestone / perk. Refused (false) when stats_can_commit fails.
/// @returns {Bool}
function stats_commit(_a, _pend) {
    if (!stats_can_commit(_a, _pend)) return false;
    var _R = _a.stats;
    var _ids = stats_attr_ids();
    var _any = false;
    for (var _i = 0; _i < STATS_ATTR_N; _i++) {
        var _v = _pend[_i];
        if (_v <= 0) continue;
        _R.inv[_i] += _v;
        _R.ap -= _v;
        _any = true;
    }
    if (!_any) return true;
    _R.dirty = true;
    for (var _j = 0; _j < STATS_ATTR_N; _j++) {
        if (_pend[_j] <= 0) continue;
        var _p = evt_scratch();
        _p.actor_id = _R.aid; _p.attr = _ids[_j]; _p.value = _R.inv[_j]; _p.delta = _pend[_j];
        evt_emit("attr_changed", _p);
    }
    stats__sync_auto(_a, _R, true);
    return true;
}

/// @function stats_set_invested(actor, attr_ix, points)
/// @description Dev / tests: sets invested points directly (0..cap; no point cost). Events as for a commit when
///              the value rises.
function stats_set_invested(_a, _i, _pts) {
    var _R = stats_record(_a);
    if (_R == undefined || _i < 0 || _i >= STATS_ATTR_N) return;
    var _G = global.__stats.G;
    var _old = _R.inv[_i];
    _R.inv[_i] = clamp(floor(_pts), 0, _G.attr_cap);
    _R.dirty = true;
    if (_R.inv[_i] != _old) {
        var _p = evt_scratch();
        _p.actor_id = _R.aid; _p.attr = stats_attr_ids()[_i]; _p.value = _R.inv[_i]; _p.delta = _R.inv[_i] - _old;
        evt_emit("attr_changed", _p);
    }
    stats__sync_auto(_a, _R, true);
}

/// Fills the scratch auto list (S.au_*) with the milestone and perk modifiers of `inv`: per attribute one modifier per
/// milestone stat with value base × k(k+1)/2 (milestones 1..k at base × k each: source milestone:<attr>:<k>), plus
/// every perk at ≤ inv (perk:<id>).
function stats__auto_build(_inv) {
    var _S = global.__stats;
    var _G = _S.G;
    var _ids = stats_attr_ids();
    _S.au_n = 0;
    for (var _a = 0; _a < STATS_ATTR_N; _a++) {
        var _pts = min(_inv[_a], _G.attr_cap);
        var _k = floor(_pts / _G.ms_every);
        if (_k > 0) {
            var _ms = _G.ms_stats[_a], _mb = _G.ms_base[_a];
            for (var _m = 0; _m < array_length(_ms); _m++) {
                if (_S.au_n >= STATS_AUTO_CAP) break;
                _S.au_stat[_S.au_n] = _ms[_m]; _S.au_op[_S.au_n] = StatsOp.ADD;
                _S.au_val[_S.au_n] = _mb[_m] * _k * (_k + 1) / 2;
                _S.au_src[_S.au_n] = "milestone:" + _ids[_a] + ":" + string(_k);
                _S.au_n += 1;
            }
        }
        var _pk = _G.perks[_a];
        for (var _p = 0; _p < array_length(_pk); _p++) {
            var _P = _pk[_p];
            if (_P.at > _pts) break;
            for (var _q = 0; _q < array_length(_P.m_stat); _q++) {
                if (_S.au_n >= STATS_AUTO_CAP) break;
                _S.au_stat[_S.au_n] = _P.m_stat[_q]; _S.au_op[_S.au_n] = _P.m_op[_q];
                _S.au_val[_S.au_n] = _P.m_val[_q]; _S.au_src[_S.au_n] = _P.src;
                _S.au_n += 1;
            }
        }
    }
}

/// Regenerates the record's milestone / perk modifiers and flags from its invested points (idempotent). With
/// events, emits attr_milestone {actor_id, attr, k, perk_id} for each milestone / perk newly reached.
function stats__sync_auto(_a, _R, _events) {
    var _S = global.__stats;
    var _G = _S.G;
    for (var _j = _R.m_n - 1; _j >= 0; _j--) if (_R.m_auto[_j]) stats__mod_remove_at(_R, _j);
    stats__auto_build(_R.inv);
    for (var _k = 0; _k < _S.au_n; _k++) stats__mod_push(_R, _S.au_stat[_k], _S.au_op[_k], _S.au_val[_k], _S.au_src[_k], 0, 0, true);
    if (variable_struct_names_count(_R.flags) > 0) _R.flags = {};
    var _ids = stats_attr_ids();
    for (var _a2 = 0; _a2 < STATS_ATTR_N; _a2++) {
        var _pts = min(_R.inv[_a2], _G.attr_cap);
        var _ms = floor(_pts / _G.ms_every);
        var _pk = _G.perks[_a2];
        var _pn = 0;
        for (var _p = 0; _p < array_length(_pk); _p++) {
            if (_pk[_p].at > _pts) break;
            _pn += 1;
            if (_pk[_p].flag != "") _R.flags[$ _pk[_p].flag] = true;
        }
        if (_events) {
            for (var _m = _R.ms_reached[_a2] + 1; _m <= _ms; _m++) {
                var _e = evt_scratch();
                _e.actor_id = _R.aid; _e.attr = _ids[_a2]; _e.k = _m; _e.perk_id = "";
                for (var _q = 0; _q < array_length(_pk); _q++) if (_pk[_q].at == _m * _G.ms_every) _e.perk_id = _pk[_q].id;
                evt_emit("attr_milestone", _e);
            }
            // perks off the milestone grid (at not a multiple of milestone_every)
            for (var _q2 = _R.perk_n[_a2]; _q2 < _pn; _q2++) {
                if (_pk[_q2].at mod _G.ms_every == 0) continue;
                var _e2 = evt_scratch();
                _e2.actor_id = _R.aid; _e2.attr = _ids[_a2]; _e2.k = floor(_pk[_q2].at / _G.ms_every); _e2.perk_id = _pk[_q2].id;
                evt_emit("attr_milestone", _e2);
            }
        }
        _R.ms_reached[_a2] = _ms;
        _R.perk_n[_a2] = _pn;
    }
    _R.dirty = true;
}

/// @function stats_respec(actor)
/// @description Refunds every invested point. Free up to level balance progression.respec_free_until (10); above,
///              refused until the soul currency and the shrine exist (TODO(step-35): costs level × invested / 5 souls;
///              TODO(step-24): skill points too).
/// @returns {Bool}
function stats_respec(_a) {
    var _R = stats_record(_a);
    if (_R == undefined || _R.profile != StatsProfile.ATTRIBUTE) return false;
    var _G = global.__stats.G;
    var _ids = stats_attr_ids();
    if (_R.level > _G.respec_free) {
        // Step 24: ceil(level / 5) Souls per refunded point (Step 26 reuses this price)
        var _pts = 0;
        for (var _j = 0; _j < STATS_ATTR_N; _j++) _pts += max(0, _R.inv[_j]);
        if (!soul_spend(_pts * ceil(_R.level / _G.respec_div))) return false;
    }
    for (var _i = 0; _i < STATS_ATTR_N; _i++) {
        if (_R.inv[_i] <= 0) continue;
        var _d = _R.inv[_i];
        _R.ap += _d;
        _R.inv[_i] = 0;
        var _p = evt_scratch();
        _p.actor_id = _R.aid; _p.attr = _ids[_i]; _p.value = 0; _p.delta = -_d;
        evt_emit("attr_changed", _p);
    }
    stats__sync_auto(_a, _R, false);
    return true;
}

/// @function stats_reset_progress(actor)
/// @description Dev: level 1, XP 0, no invested / unspent points (start points restored), no milestone / perk or
///              dev modifiers, full vitals.
function stats_reset_progress(_a) {
    var _R = stats_record(_a);
    if (_R == undefined) return;
    var _G = global.__stats.G;
    _R.level = 1; _R.xp = 0; _R.sp = 0;
    _R.ap = (_R.kind == ActorKind.PLAYER) ? _G.start_points : 0;
    for (var _i = 0; _i < STATS_ATTR_N; _i++) { _R.inv[_i] = 0; _R.ms_reached[_i] = 0; _R.perk_n[_i] = 0; }
    stats_mod_remove_prefix(_a, "dev:");
    stats__sync_auto(_a, _R, false);
    stats_heal_full(_a);
    if (_R.kind == ActorKind.PLAYER) tree_on_reset();       // Step 26: the tree forgets its ranks too
}

// =====================================================================================
// Save module `stats` (v1, after actors): per actor level, xp, invested, unspent points, vitals, persistent mods
// =====================================================================================

function stats__header_level() {
    var _h = actor_player();
    return (_h == undefined) ? 1 : stats_level(_h);
}

/// @function stats__export()
/// @description Records of every saveable actor (same filter as the actors module), ordered by id.
/// @returns {Array}
function stats__export() {
    var _out = [];
    var _now = global.__stats.now;
    for (var _k = 0; _k < ActorKind.COUNT; _k++) {
        var _l = actor_list_kind(_k);
        for (var _i = 0; _i < array_length(_l); _i++) {
            var _a = _l[_i];
            if (_a.pending || _a.transient || !_a.alive) continue;
            var _R = _a.stats;
            if (!stats__is_rec(_R)) continue;
            stats_val(_a, 0);                            // pending recompute / expiry first: vitals clamped
            var _rec = { aid: _R.aid, hp: _R.hp, mana: _R.mana, st: _R.stamina };
            if (_R.profile == StatsProfile.ATTRIBUTE) {
                _rec.lv = _R.level; _rec.xp = _R.xp; _rec.ap = _R.ap; _rec.sp = _R.sp;
                _rec.inv = array_create(STATS_ATTR_N, 0);
                array_copy(_rec.inv, 0, _R.inv, 0, STATS_ATTR_N);
            }
            var _mods = [];
            for (var _j = 0; _j < _R.m_n; _j++) {
                if (_R.m_auto[_j]) continue;
                var _rem = (_R.m_exp[_j] > 0) ? max(0.001, _R.m_exp[_j] - _now) : 0;
                array_push(_mods, { s: _R.m_sid[_j], op: stats_op_name(_R.m_op[_j]), v: _R.m_val[_j], src: _R.m_src[_j], rem: _rem, p: _R.m_prio[_j] });
            }
            if (array_length(_mods) > 0) _rec.mods = _mods;
            array_push(_out, _rec);
        }
    }
    array_sort(_out, function(_p, _q) { return _p.aid - _q.aid; });
    return _out;
}

/// @function stats__import(records)
/// @description Applies saved records to existing actors (by id). Unknown ids are skipped (counted).
/// @returns {Real} Records applied
function stats__import(_recs) {
    if (!is_array(_recs)) return 0;
    var _G = global.__stats.G;
    var _n = 0, _skip = 0;
    for (var _i = 0; _i < array_length(_recs); _i++) {
        var _r = _recs[_i];
        if (!is_struct(_r)) { _skip += 1; continue; }
        var _a = actor_get(_r[$ "aid"] ?? -1);
        var _R = (_a != undefined) ? stats_record(_a) : undefined;
        if (_R == undefined) { _skip += 1; continue; }
        if (_R.profile == StatsProfile.ATTRIBUTE && is_numeric(_r[$ "lv"])) {
            _R.level = clamp(floor(_r.lv), 1, _G.level_cap);
            _R.xp = max(0, _r[$ "xp"] ?? 0);
            _R.ap = max(0, _r[$ "ap"] ?? 0);
            _R.sp = max(0, _r[$ "sp"] ?? 0);
            var _inv = _r[$ "inv"];
            for (var _k = 0; _k < STATS_ATTR_N; _k++) {
                _R.inv[_k] = (is_array(_inv) && _k < array_length(_inv) && is_numeric(_inv[_k])) ? clamp(floor(_inv[_k]), 0, _G.attr_cap) : 0;
            }
        }
        _R.m_n = 0;
        var _mods = _r[$ "mods"];
        if (is_array(_mods)) {
            for (var _m = 0; _m < array_length(_mods); _m++) {
                var _md = _mods[_m];
                if (!is_struct(_md)) continue;
                stats_mod_add(_a, string(_md[$ "s"] ?? ""), string(_md[$ "op"] ?? "add"), _md[$ "v"], string(_md[$ "src"] ?? ""), _md[$ "rem"] ?? 0, _md[$ "p"] ?? 0);
            }
        }
        stats__sync_auto(_a, _R, false);
        stats__recompute(_R);
        if (is_numeric(_r[$ "hp"])) stats_set_hp(_a, _r.hp);
        if (is_numeric(_r[$ "mana"])) stats_set_mana(_a, _r.mana);
        if (is_numeric(_r[$ "st"])) stats_set_stamina(_a, _r.st);
        _n += 1;
    }
    if (_skip > 0) log_warn("stats", "load: " + string(_skip) + " stats record(s) without an actor - skipped");
    return _n;
}

function stats__save_module() {
    return { format: 1, records: stats__export() };
}

/// load_fn: keeps the records for the fix-up (actors exist only after the actors fix-up). undefined = new game or a
/// save without the module (pre Step 18: vitals come from the actors v1 migration).
function stats__load_module(_d, _bufs) {
    global.__stats.pending = (is_struct(_d) && is_array(_d[$ "records"])) ? _d.records : undefined;
}

function stats__migrate_module(_d, _from, _bufs) {
    return _d;
}

/// @function stats_legacy_vitals(list)
/// @description Called by the actors load_fn: [{aid, hp, mana}] from an actors v1 save (migrated), applied by the
///              stats fix-up after the records ([] clears).
function stats_legacy_vitals(_list) {
    if (!variable_global_exists("__stats") || global.__stats == undefined) return;
    global.__stats.legacy = is_array(_list) ? _list : [];
}

/// Fix-up (after the actors fix-up recreated everyone): records, then v1 legacy vitals.
function stats__fixup_module() {
    var _S = global.__stats;
    var _recs = _S.pending;
    _S.pending = undefined;
    var _n = stats__import(_recs);
    var _leg = _S.legacy;
    _S.legacy = [];
    var _ln = 0;
    for (var _i = 0; _i < array_length(_leg); _i++) {
        var _v = _leg[_i];
        if (!is_struct(_v)) continue;
        var _a = actor_get(_v[$ "aid"] ?? -1);
        if (_a == undefined) continue;
        if (is_numeric(_v[$ "hp"]) && _v.hp >= 0) stats_set_hp(_a, _v.hp);
        if (is_numeric(_v[$ "mana"]) && _v.mana >= 0) stats_set_mana(_a, _v.mana);
        _ln += 1;
    }
    log_info("stats", "load: " + string(_n) + " stats records" + ((_ln > 0) ? (", " + string(_ln) + " v1 vitals") : ""));
}
