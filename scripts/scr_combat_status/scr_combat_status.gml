// scr_combat_status (IDE folder Combat) — Step 19: status effects. Instances live in the actor's combat component
// (fixed parallel arrays, COMBAT_ST_MAX = 16, no allocation per apply), ticked by DT accumulators from the actor's
// detailed tick. Stacking: refresh | extend | stack | independent; decay statuses (curse) lose one stack per decay_s;
// stun diminishing (repeats within combat.stun_dr_window_s are multiplied by stun_dr_factor per repeat); immunity by
// def tags; stat modifiers through the Step 18 stack (source status:<id>, expiring with the status); control flags
// (root / stun / fear) and damage taken / dealt modifiers cached on the component; shields absorb after mitigation.
// DoT kills credit the applier (credit kind / id / owner stored per instance). Docs: docs/systems/combat.md §4.

/// @function combat_status_apply(actor, status_id, [secs], [stacks], [src_aid], [credit_kind], [owner_aid])
/// @description Applies a status (secs < 0 = the def duration). Refused (false) when the actor is dead, immune by tag
///              or has no free slot. Emits `status_applied` {actor_id, status, stacks, duration, source_id}.
/// @returns {Bool}
function combat_status_apply(_a, _sid, _secs = -1, _stacks = 1, _src = -1, _ck = CombatCredit.NONE, _ow = -1) {
    var _C = global.__combat;
    if (_a == undefined || !_a.alive || _a.pending || _a.cb == undefined) return false;
    var _S = _C.statuses[$ _sid];
    if (_S == undefined) { log_once("combat.st." + string(_sid), LogLevel.WARN, "combat", "unknown status '" + string(_sid) + "'"); return false; }
    var _B = _a.cb;
    // immunity by tag (undead: bleed / poison; fearless: fear)
    var _tags = _B.I.tags;
    for (var _t = 0; _t < array_length(_S.immune_tags); _t++) if (array_get_index(_tags, _S.immune_tags[_t]) >= 0) return false;
    var _n = max(1, floor(_stacks));
    var _dur = (_secs > 0) ? _secs : _S.dur;
    if (_S.dr) {
        // diminishing returns: each repeat inside the window multiplies the duration by the factor
        if (_B.dr_t < _C.cfg.dr_window) _B.dr_n += 1; else _B.dr_n = 0;
        _B.dr_t = 0;
        _dur *= power(_C.cfg.dr_factor, _B.dr_n);
    }
    if ((_S.ctl & (ACTOR_F_STUNNED | ACTOR_F_FEARED)) != 0) {      // Step 40: the Unbroken trait
        var _cc = stats_index("cc_duration_mult");
        if (_cc >= 0 && _a.stats != undefined && stats__is_rec(_a.stats)) _dur *= stats_val(_a, _cc);
    }
    if (_S.decay > 0) _dur = _S.decay;                 // decay statuses: the timer is the per-stack decay
    var _i = -1;
    if (_S.mode != 3) {
        for (var _j = 0; _j < _B.n; _j++) if (_B.sd[_j] == _S) { _i = _j; break; }
    } else {
        var _cnt = 0, _low = -1;
        for (var _k = 0; _k < _B.n; _k++) if (_B.sd[_k] == _S) { _cnt += 1; if (_low < 0 || _B.rem[_k] < _B.rem[_low]) _low = _k; }
        if (_cnt >= _S.max) _i = _low;                 // independent at the cap: the oldest-ending instance is replaced
    }
    if (_i >= 0 && _S.mode != 3) {
        switch (_S.mode) {
            case 0: _B.rem[_i] = _dur; _B.dur[_i] = _dur; _B.stk[_i] = min(_S.max, max(_B.stk[_i], _n)); break;     // refresh
            case 1: _B.rem[_i] = min(_B.rem[_i] + _dur, _dur * _S.max); _B.dur[_i] = max(_B.dur[_i], _B.rem[_i]); break;  // extend
            case 2: _B.stk[_i] = min(_S.max, _B.stk[_i] + _n); _B.rem[_i] = _dur; _B.dur[_i] = _dur; break;          // stack
        }
        _B.src[_i] = _src; _B.ck[_i] = _ck; _B.ow[_i] = _ow;
        if (_S.absorb > 0) _B.pool[_i] = max(_B.pool[_i], _S.absorb * _B.stk[_i]);
    } else {
        if (_i < 0) {
            if (_B.n >= COMBAT_ST_MAX) { log_once("combat.st_full." + string(_a.aid), LogLevel.WARN, "combat", "actor " + string(_a.aid) + ": " + string(COMBAT_ST_MAX) + " statuses, '" + _sid + "' refused"); return false; }
            _i = _B.n;
            _B.n += 1;
        }
        _B.sd[_i] = _S; _B.rem[_i] = _dur; _B.dur[_i] = _dur; _B.acc[_i] = 0;
        _B.stk[_i] = (_S.mode == 3) ? 1 : min(_S.max, _n);
        _B.src[_i] = _src; _B.ck[_i] = _ck; _B.ow[_i] = _ow;
        _B.pool[_i] = _S.absorb * _B.stk[_i];
    }
    combat__status_derived(_a, _B, _S);
    _C.st_applied += 1;
    var _p = _C.sta_p;
    _p.actor_id = _a.aid; _p.status = _S.id; _p.stacks = _B.stk[_i]; _p.duration = _B.rem[_i]; _p.source_id = _src;
    evt_emit("status_applied", _p);
    return true;
}

/// Save fix-up path: puts back one saved instance exactly (no diminishing, no event).
/// @returns {Bool}
/// @function combat_status_restore(a, S, rem, stk, dur, acc, src, ck, ow, pool)
function combat_status_restore(_a, _S, _rem, _stk, _dur, _acc, _src, _ck, _ow, _pool) {
    var _B = _a.cb;
    if (_B == undefined || !_a.alive || _B.n >= COMBAT_ST_MAX || _rem <= 0) return false;
    var _i = _B.n;
    _B.n += 1;
    _B.sd[_i] = _S; _B.rem[_i] = _rem; _B.stk[_i] = clamp(floor(_stk), 1, _S.max); _B.dur[_i] = max(_dur, _rem); _B.acc[_i] = max(0, _acc);
    _B.src[_i] = _src; _B.ck[_i] = _ck; _B.ow[_i] = _ow; _B.pool[_i] = max(0, _pool);
    combat__status_derived(_a, _B, _S);
    return true;
}

/// Recomputes the component's cached control flags / damage taken / dealt and the status's stat modifiers.
function combat__status_derived(_a, _B, _S) {
    var _ctl = 0, _tk = 0, _dl = 0;
    var _stk_s = 0, _rem_s = 0;
    for (var _i = 0; _i < _B.n; _i++) {
        var _d = _B.sd[_i];
        _ctl |= _d.ctl;
        _tk += _d.taken * _B.stk[_i];
        _dl += _d.dealt * _B.stk[_i];
        if (_d == _S) { _stk_s = max(_stk_s, _B.stk[_i]); _rem_s = max(_rem_s, _B.rem[_i]); }
    }
    _B.ctl = _ctl; _B.taken = _tk; _B.dealt = _dl;
    if (_S.charm) {                                       // Step 47 Possess: the target takes the caster's side
        var _fac = "";
        for (var _c = 0; _c < _B.n; _c++) {
            if (_B.sd[_c] != _S) continue;
            var _by = actor_get(_B.src[_c]);
            _fac = (_by != undefined && _by != _a) ? actor_faction_of(_by) : "player";
        }
        actor_set_faction_override(_a, _fac);
    }
    var _m = array_length(_S.mods);
    if (_m == 0) return;
    if (_stk_s <= 0) { stats_mod_remove(_a, _S.src); return; }
    // the decay timer is not the whole life of a decay status: keep its modifiers until the status ends (removed then)
    var _secs = (_S.decay > 0) ? 0 : _rem_s + 0.05;
    for (var _j = 0; _j < _m; _j++) {
        var _md = _S.mods[_j];
        var _v = _md.value;
        if (_md.per_stack) _v = (_md.op == "mul") ? power(_v, _stk_s) : _v * _stk_s;
        stats_mod_add(_a, _md.stat, _md.op, _v, _S.src, _secs);
    }
}

/// Removes instance i (order kept for the HUD), ends the status's modifiers when it was the last instance, emits
/// `status_ended` {actor_id, status, reason}.
function combat__status_remove_at(_a, _B, _i, _reason, _emit = true) {
    var _S = _B.sd[_i];
    for (var _j = _i; _j < _B.n - 1; _j++) {
        _B.sd[_j] = _B.sd[_j + 1]; _B.rem[_j] = _B.rem[_j + 1]; _B.stk[_j] = _B.stk[_j + 1]; _B.dur[_j] = _B.dur[_j + 1];
        _B.acc[_j] = _B.acc[_j + 1]; _B.src[_j] = _B.src[_j + 1]; _B.ck[_j] = _B.ck[_j + 1]; _B.ow[_j] = _B.ow[_j + 1]; _B.pool[_j] = _B.pool[_j + 1];
    }
    _B.n -= 1;
    _B.sd[_B.n] = undefined;
    combat__status_derived(_a, _B, _S);
    if (!_emit) return;
    var _p = global.__combat.ste_p;
    _p.actor_id = _a.aid; _p.status = _S.id; _p.reason = _reason;
    evt_emit("status_ended", _p);
}

/// @function combat_status_remove(actor, status_id)
/// @description Removes every instance of a status (reason "removed"). Returns the number removed.
/// @returns {Real}
function combat_status_remove(_a, _sid) {
    if (_a == undefined || _a.cb == undefined) return 0;
    var _B = _a.cb;
    var _k = 0;
    for (var _i = _B.n - 1; _i >= 0; _i--) if (_B.sd[_i].id == _sid) { combat__status_remove_at(_a, _B, _i, "removed"); _k += 1; }
    return _k;
}

/// @function combat_status_clear(actor, [emit])
/// @description Removes every status (death: no events).
function combat_status_clear(_a, _emit = true) {
    if (_a == undefined || _a.cb == undefined) return;
    var _B = _a.cb;
    for (var _i = _B.n - 1; _i >= 0; _i--) combat__status_remove_at(_a, _B, _i, "removed", _emit);
    _B.ctl = 0;
    _a.flags = _a.flags & ~(ACTOR_F_ROOTED | ACTOR_F_STUNNED | ACTOR_F_FEARED);
}

/// @function combat_status_clear_debuffs(actor)
/// @description Step 29 (rest at a shrine): removes every negative status (statuses.json `debuff`, default true), keeps
///              the beneficial ones (shield, regen); `status_ended` is emitted for each, the control flags are recomputed.
/// @returns {Real} Number removed
function combat_status_clear_debuffs(_a) {
    if (_a == undefined || _a.cb == undefined) return 0;
    var _B = _a.cb;
    var _k = 0;
    for (var _i = _B.n - 1; _i >= 0; _i--) {
        if (!_B.sd[_i].debuff) continue;
        combat__status_remove_at(_a, _B, _i, "removed");
        _k += 1;
    }
    return _k;
}

/// @function combat_status_count(actor)
/// @returns {Real}
function combat_status_count(_a) { return (_a == undefined || _a.cb == undefined) ? 0 : _a.cb.n; }

/// @function combat_status_find(actor, status_id)
/// @returns {Real} Instance index, -1 if absent
function combat_status_find(_a, _sid) {
    if (_a == undefined || _a.cb == undefined) return -1;
    var _B = _a.cb;
    for (var _i = 0; _i < _B.n; _i++) if (_B.sd[_i].id == _sid) return _i;
    return -1;
}

/// @function combat_status_stacks(actor, status_id)
/// @returns {Real} Stacks of the first instance (0 if absent; independent statuses: number of instances)
function combat_status_stacks(_a, _sid) {
    if (_a == undefined || _a.cb == undefined) return 0;
    var _B = _a.cb;
    var _n = 0;
    for (var _i = 0; _i < _B.n; _i++) if (_B.sd[_i].id == _sid) { if (_B.sd[_i].mode == 3) _n += 1; else return _B.stk[_i]; }
    return _n;
}

/// @function combat_status_remaining(actor, status_id)
/// @returns {Real} Seconds left on the first instance (0 if absent)
function combat_status_remaining(_a, _sid) {
    var _i = combat_status_find(_a, _sid);
    return (_i < 0) ? 0 : _a.cb.rem[_i];
}

/// Per-tick: tick effects (DT accumulators, several ticks per call when a Near actor ticks at 10 Hz), expiry and
/// decay. Iterates forward with in-place removal; a tick that kills stops the loop.
/// @function combat_status_tick(a, B, dt)
function combat_status_tick(_a, _B, _dt) {
    var _C = global.__combat;
    var _i = 0;
    while (_i < _B.n) {
        var _S = _B.sd[_i];
        if (_S.tick_s > 0) {
            _B.acc[_i] += _dt;
            while (_B.acc[_i] >= _S.tick_s - 0.000001) {
                _B.acc[_i] -= _S.tick_s;
                var _amt = _S.tick_amt * (_S.tick_per ? _B.stk[_i] : 1);
                if (_S.tick_kind == 2) combat_heal(_a, _amt);
                else {
                    var _D = _C.S_dot;
                    _D.att = _B.src[_i]; _D.kind = _B.ck[_i]; _D.owner = _B.ow[_i]; _D.src = _S.src; _D.type = _S.tick_type;
                    _D.base = _amt; _D.scale = 1; _D.crit_ok = false; _D.crit_ch = 0; _D.dealt = 0; _D.kb = 0; _D.poise = 0; _D.hs = 0;
                    _D.ff = true; _D.shake = 0; _D.impact = undefined; _D.dot = true; _D.hero = false;
                    _D.ox = _a.pos_x; _D.oy = _a.pos_y; _D.ang = 0; _D.map = _a.map_id;
                    combat_deal(_D, _a);
                    if (!_a.alive || _B.n == 0) return;          // died: statuses were cleared
                    if (_i >= _B.n || _B.sd[_i] != _S) {         // an emptied shield shifted the instances
                        var _f = -1;
                        for (var _k = 0; _k < _B.n; _k++) if (_B.sd[_k] == _S) { _f = _k; break; }
                        if (_f < 0) return;                       // (cannot happen: a DoT is not a shield) stop this tick
                        _i = _f;
                    }
                }
            }
        }
        _B.rem[_i] -= _dt;
        if (_B.rem[_i] <= 0.000001) {
            if (_S.decay > 0 && _B.stk[_i] > 1) {
                _B.stk[_i] -= 1;
                _B.rem[_i] += _S.decay;
                combat__status_derived(_a, _B, _S);
            } else {
                combat__status_remove_at(_a, _B, _i, "expired");
                continue;
            }
        }
        _i += 1;
    }
}

/// Shields: absorbs up to each shield instance's pool (in order); an emptied shield ends ("absorbed").
/// Returns the damage left for hp; adds the absorbed part to R.absorbed.
/// @returns {Real}
/// @function combat_status_absorb(a, B, amt, R)
function combat_status_absorb(_a, _B, _amt, _R) {
    var _i = 0;
    while (_i < _B.n && _amt > 0) {
        if (_B.sd[_i].absorb > 0 && _B.pool[_i] > 0) {
            var _take = min(_amt, _B.pool[_i]);
            _B.pool[_i] -= _take;
            _amt -= _take;
            _R.absorbed += _take;
            if (_B.pool[_i] <= 0.000001) { combat__status_remove_at(_a, _B, _i, "absorbed"); continue; }
        }
        _i += 1;
    }
    return _amt;
}

// =====================================================================================
// HUD providers (replace the Step 17 dummies): hero buff row, target frame (last-hit actor + its statuses)
// =====================================================================================

function combat__prov_buffs(_V) {
    var _a = actor_player_hero();
    _V.buff_n = 0;
    if (_a == undefined || _a.cb == undefined) return;
    var _B = _a.cb;
    var _n = min(_B.n, HUD_BUFF_MAX);
    for (var _i = 0; _i < _n; _i++) {
        var _S = _B.sd[_i];
        _V.buff_icon[_i] = _S.icon;
        _V.buff_stacks[_i] = (_S.mode == 3) ? 1 : _B.stk[_i];
        _V.buff_frac[_i] = clamp(_B.rem[_i] / max(0.001, _B.dur[_i]), 0, 1);
        _V.buff_bad[_i] = _S.debuff;
    }
    _V.buff_n = _n;
}

function combat__prov_target(_V) {
    hud__prov_target(_V);                    // Step 17 / 18: name, level, hp fraction of the last-hit actor
    if (_V.tg_aid < 0) return;
    var _a = actor_get(_V.tg_aid);
    if (_a == undefined || _a.cb == undefined) { _V.tg_status_n = 0; return; }
    var _B = _a.cb;
    var _n = min(_B.n, HUD_STATUS_MAX);
    for (var _i = 0; _i < _n; _i++) _V.tg_status[_i] = _B.sd[_i].icon;
    _V.tg_status_n = _n;
}
