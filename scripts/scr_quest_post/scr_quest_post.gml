// scr_quest_post (IDE folder Quests) — Step 57 part A: the life of a generated posting. Funding (escrow from the paying
// town, the 10 % fee into the guild fund, top-ups of urgent defend postings), the daily per-hall pass (sliced), expiry
// with failure effects and reposting, cancelling (target gone, hall closed, town destroyed), the hero's completion and
// payout, the world listeners (raid warnings, caravans, requests, raid results) and the simrun metrics.
// Docs: docs/systems/dynamic_quests.md.
//
// Money (Step 50 ledger, no parallel ledger): escrow and payouts are transfers (treasury -> escrow -> winner or back), so
// econ_money_supply counts the escrow (quest_post_escrow_total); the fee is a sink (account `guild_fee`) into the guild
// fund, top-ups from the fund are a faucet (account `guild_fund`). Wrapped Step 50 requests move no guild money.

#macro QPOST_OWNER "questgen"
#macro QPOST_SLICE_MS 0.3

/// @function quest_post_init()
/// @description From quest_gen_init: listeners and metrics.
function quest_post_init() {
    evt_on("raid_warned", QPOST_OWNER, quest_post__on_raid_warned);
    evt_on("raid_resolved", QPOST_OWNER, quest_post__on_raid_resolved);
    evt_on("econ_caravan_departed", QPOST_OWNER, quest_post__on_caravan_departed);
    evt_on("econ_caravan_ambushed", QPOST_OWNER, quest_post__on_dirty);
    evt_on("econ_request_posted", QPOST_OWNER, quest_post__on_dirty);
    evt_on("econ_request_fulfilled", QPOST_OWNER, quest_post__on_dirty);
    evt_on("econ_shortage_started", QPOST_OWNER, quest_post__on_dirty);
    evt_on("npc_died", QPOST_OWNER, quest_post__on_dirty);
    evt_on("town_collapsing", QPOST_OWNER, quest_post__on_town_collapsing);
    sim_metric_register("quest posted", function() { return quest_post__sum(global.__qgen.stats.posted); });
    sim_metric_register("quest completed", function() { return quest_post__sum(global.__qgen.stats.completed); });
    sim_metric_register("quest expired", function() { return quest_post__sum(global.__qgen.stats.expired); });
    sim_metric_register("quest failed", function() { return quest_post__sum(global.__qgen.stats.failed); });
    sim_metric_register("quest unfunded", function() { return global.__qgen.stats.unfunded; });
    sim_metric_register("quest board occupancy %", quest_post_occupancy);
    sim_metric_register("quest escrow", quest_post_escrow_total);
    sim_metric_register("quest guild fund", function() { return quest_gen_state().fund; });
}

/// @function quest_post_shutdown()
function quest_post_shutdown() { evt_off_owner(QPOST_OWNER); }

function quest_post__sum(_b) {
    var _n = 0;
    var _k = variable_struct_get_names(_b);
    for (var _i = 0; _i < array_length(_k); _i++) _n += _b[$ _k[_i]];
    return _n;
}

function quest_post__emit(_ev, _P, _extra = undefined) {
    var _p = { pid: _P.pid, quest: _P.q, hall: _P.hall, gen: _P[$ "gen"] ?? "", town: _P[$ "town"] ?? "" };
    if (is_struct(_extra)) { var _n = variable_struct_get_names(_extra); for (var _i = 0; _i < array_length(_n); _i++) _p[$ _n[_i]] = _extra[$ _n[_i]]; }
    evt_emit(_ev, _p);
}

// =====================================================================================
// Money
// =====================================================================================

/// @function quest_post_escrow(posting, town, reward, fee)
/// @description At posting: the treasury pays reward + fee; the reward is held in escrow, the fee goes to the guild fund.
function quest_post_escrow(_P, _T, _reward, _fee) {
    var _Q = global.__qgen, _QS = quest_gen_state();
    _T.treasury -= (_reward + _fee);
    _P.esc = _reward;
    _P.fee = _fee;
    _QS.fund += _fee;
    if (!_Q.test) econ_ledger_post("sink", "guild_fee", _fee);
    _Q.stats.escrowed += _reward;
    _Q.stats.fees += _fee;
    _Q.stats.sink += _fee;
}

/// @function quest_post_topup(posting)
/// @description The guild fund adds up to 20 % to an urgent defend posting (faucet `guild_fund`).
/// @returns {Real} Crowns added
function quest_post_topup(_P) {
    var _Q = global.__qgen, _QS = quest_gen_state();
    var _t = min(floor(_QS.fund), floor(_P.crowns * data_get(quest_gen_settings(), "defend_topup_max", 0.2)));
    if (_t <= 0) return 0;
    _QS.fund -= _t;
    _P.crowns += _t;
    _P.esc += _t;
    if (!_Q.test) econ_ledger_post("faucet", "guild_fund", _t);
    _Q.stats.topups += _t;
    _Q.stats.faucet += _t;
    return _t;
}

/// @function quest_post_refund(posting)
/// @description The escrow goes back to the paying town (the fee stays in the fund). A town that no longer exists: the
///              crowns leave the economy (sink `guild_escrow_lost`).
/// @returns {Real} Crowns returned
function quest_post_refund(_P) {
    var _Q = global.__qgen;
    var _a = _P[$ "esc"] ?? 0;
    if (_a <= 0) return 0;
    _P.esc = 0;
    var _T = town_get(_P[$ "town"] ?? "");
    if (_T != undefined) _T.treasury += _a;
    else { if (!_Q.test) econ_ledger_post("sink", "guild_escrow_lost", _a); _Q.stats.sink += _a; }
    _Q.stats.refunded += _a;
    return _a;
}

/// @function quest_post_payout(posting, mult)
/// @description Pays the winner floor(escrow x repeat mult) (transfer, currency reason `guild_escrow`); the rest goes back
///              to the town. Wrapped requests pay nothing here (Step 50 paid at the sale).
/// @returns {Real} Crowns paid to the hero
function quest_post_payout(_P, _mult) {
    var _Q = global.__qgen;
    if (_P.wrap) return 0;
    var _pay = floor(_P.esc * _mult);
    _P.esc -= _pay;
    quest_post_refund(_P);
    if (_pay > 0) econ_add(_pay, "guild_escrow");
    _Q.stats.paid += _pay;
    return _pay;
}

/// @function quest_post_escrow_total()
/// @returns {Real} Crowns held in escrow on every board (econ_money_supply counts them)
function quest_post_escrow_total() {
    if (!guild_ready()) return 0;
    var _sum = 0;
    var _B = global.__guild.st.boards;
    var _k = variable_struct_get_names(_B);
    for (var _h = 0; _h < array_length(_k); _h++) {
        var _L = _B[$ _k[_h]].list;
        for (var _i = 0; _i < array_length(_L); _i++) _sum += _L[_i][$ "esc"] ?? 0;
    }
    return _sum;
}

// =====================================================================================
// Targets
// =====================================================================================

/// @function quest_post_marker(inst, objective)
/// @description Where a generated posting's kill objective really is, for the map and minimap: a hunted monster's live
///              position with a small ring (it moves), else the circle of the spawn zone the kills count in, never the
///              centre of a large zone. Undefined: not a generated kill objective (the quest UI uses its usual place).
/// @returns {Struct|Undefined} {map, x, y, r (tiles; ring radius)}
function quest_post_marker(_inst, _o) {
    if (!quest_gen_ready() || _o.kind != "kill") return undefined;
    var _P = guild_posting_by_inst(_inst);
    if (_P == undefined || !quest_gen_is(_P)) return undefined;
    var _M = data_get(quest_gen_settings(), "marker", {});
    var _t = quest_gen_template(_P.gen);
    if (_t != undefined && _t.target == "elite") {
        var _aid = real(quest_post__tid(_P));
        var _a = actor_get(_aid);
        var _ring = data_get(_M, "hunt_ring_tiles", 4);
        if (_a != undefined && _a.alive) {
            return (_a.map_id == WMAPS_OVERWORLD) ? { map: WMAPS_OVERWORLD, x: _a.pos_x / TILE, y: _a.pos_y / TILE, r: _ring } : undefined;
        }
        var _g = sim_agent(_aid);
        if (_g != undefined && _g.map_id == WMAPS_OVERWORLD) return { map: WMAPS_OVERWORLD, x: _g.px / TILE, y: _g.py / TILE, r: _ring };
    }
    var _z = _P.zone;
    if (_z == "") return undefined;
    var _A = spawn_zone_area(_z);
    if (_A == undefined) return undefined;
    return { map: WMAPS_OVERWORLD, x: _A.x, y: _A.y, r: max(data_get(_M, "min_ring_tiles", 3), _A.r) };
}

function quest_post__tid(_P) {
    var _k = _P[$ "tgt"] ?? "";
    var _c = string_pos(":", _k);
    return (_c <= 0) ? "" : string_delete(_k, 1, _c);
}

/// @function quest_post_target_alive(posting)
/// @description Is the reason for the posting still there (the nest active, the elite alive, the request open...)?
/// @returns {Bool}
function quest_post_target_alive(_P) {
    var _t = quest_gen_template(_P.gen);
    if (_t == undefined) return false;
    var _id = quest_post__tid(_P);
    switch (_t.target) {
        case "nest":
            var _S = (variable_global_exists("__threats") && global.__threats != undefined) ? raid_source(_id) : undefined;
            return _S != undefined && _S.pressure >= _t.trigger.threshold * 0.5;          // TODO(step-59): real nests
        case "elite": return sim_agent(real(_id)) != undefined;
        case "caravan":
            var _cv = econ_caravan(real(_id));
            return _cv != undefined && _cv.st == CaravanState.TRAVELLING;
        case "request_surplus": case "request_raw":
            var _R = econ_requests(_P.prm.town);
            var _g = econ_good_index(_P.prm.good);
            for (var _i = 0; _i < array_length(_R); _i++) if (_R[_i].g == _g) return true;
            return false;
        case "missing_npc":
            var _n = npc_get(_P.prm.npc);
            if (_n == undefined || _n.dead) return false;
            var _A = npc_life_absences([]);
            for (var _i = 0; _i < array_length(_A); _i++) if (_A[_i].npc_id == _n.npc_id) return true;
            return false;
        case "raid":
            var _r = (variable_global_exists("__threats") && global.__threats != undefined) ? raid_get(real(_id)) : undefined;
            return _r != undefined && _r.phase != RaidPhase.DONE;
        case "captive":
            var _C = quest_gen_state().captives;
            for (var _i = 0; _i < array_length(_C); _i++) if (_C[_i].npc == _P.prm.npc) return true;
            return false;
        case "criminal":
            var _K = quest_gen_state().criminals;
            for (var _i = 0; _i < array_length(_K); _i++) if (string(_K[_i].id) == _id) return true;
            return false;
    }
    return true;                                                     // seasonal: until the season ends
}

/// @function quest_post_check_targets(hall_id)
/// @description Open postings whose target is gone are cancelled; taken ones follow the template's gone_taken
///              (cancel without penalty, fail, keep). A ready quest (waiting at the desk) is never touched.
/// @returns {Real} Postings changed
function quest_post_check_targets(_hid) {
    var _B = global.__guild.st.boards[$ _hid];
    if (_B == undefined) return 0;
    var _n = 0;
    for (var _i = array_length(_B.list) - 1; _i >= 0; _i--) {
        var _P = _B.list[_i];
        if (!quest_gen_is(_P) || (_P.st != "open" && _P.st != "taken")) continue;
        if (_P.st == "taken" && quest_is_ready(_P.inst)) continue;
        if (quest_post_target_alive(_P)) continue;
        var _t = quest_gen_template(_P.gen);
        var _why = quest_post__gone_reason(_t);
        if (_P.st == "open") { quest_post_cancel(_P, _why); _n += 1; continue; }
        switch (data_get(_t, "gone_taken", "keep")) {
            case "cancel": quest_post_cancel(_P, _why); _n += 1; break;
            case "fail": if (quest_fail(_P.inst, "target_gone")) _n += 1; break;
        }
    }
    return _n;
}

function quest_post__gone_reason(_t) {
    switch (_t.target) {
        case "nest": return "nest_quiet";
        case "request_surplus": case "request_raw": return "filled";
        case "missing_npc": return "returned";
        case "raid": return "raid_over";
        case "caravan": return "caravan_gone";
        case "captive": return "freed";
    }
    return "target_gone";
}

// =====================================================================================
// Endings
// =====================================================================================

/// @function quest_post_cancel(posting, why)
/// @description Ends a posting without fault: escrow refunded, a taker's quest ends without penalty ("cancelled" + toast).
function quest_post_cancel(_P, _why) {
    var _Q = global.__qgen, _S = global.__guild.st;
    var _was = _P.st;
    _P.st = "cancelled";
    _P[$ "end"] = _why;
    quest_post_refund(_P);
    if (_was == "taken" && _P.inst != "") {
        var _name = quest_title(_P.inst);
        variable_struct_remove(_S.by_inst, _P.inst);                 // no Step 56 penalty: the listener no longer finds it
        if (quest_state(_P.inst) == "active") quest_fail(_P.inst, "cancelled");
        if (!_Q.quiet) ui_toast(T("questgen.msg.cancelled", { name: _name, why: T("questgen.cancel." + _why) }), "warn", 6);
    }
    quest_gen__count(_Q.stats.cancelled, _P.gen);
    quest_post__emit("guild_posting_cancelled", _P, { why: _why });
}

/// @function quest_post_expire(posting, day, [failed_by_taker], [needed])
/// @description The final expiry (deadline passed unanswered, or the taker failed at the deadline): escrow back minus the
///              fee; when the need is still there the failure effects apply (each with a Chronicle line) and the posting
///              may come back after the cooldown at +10 % (cap +50 %). needed: -1 = ask quest_post_target_alive, 0 / 1 = known
///              (a raid that just ended unaided was needed, though its record is gone).
function quest_post_expire(_P, _day, _failed = false, _needed = -1) {
    var _Q = global.__qgen, _QS = quest_gen_state();
    var _t = quest_gen_template(_P.gen);
    var _need = (_t != undefined) && ((_needed < 0) ? quest_post_target_alive(_P) : (_needed > 0));
    _P.st = _failed ? "failed" : "expired";
    quest_post_refund(_P);
    if (_t != undefined) {
        _QS.cool[$ _t.id + "|" + _P.town] = _day + _t.cooldown_days;
        if (_need) {
            var _rpk = _t.id + "|" + _P.tgt;
            var _cap = ceil(data_get(quest_gen_settings(), "repost_cap", 0.5) / max(0.01, data_get(quest_gen_settings(), "repost_step", 0.1)));
            _QS.repost[$ _rpk] = min(_cap, (_QS.repost[$ _rpk] ?? 0) + 1);
            quest_post_failure_effects(_P, _t);
        }
    }
    quest_gen__count(_failed ? _Q.stats.failed : _Q.stats.expired, _P.gen);
    quest_post__emit(_failed ? "guild_posting_failed" : "guild_posting_expired", _P, { needed: _need });
}

/// @function quest_post_failure_effects(posting, template)
/// @description Data-driven consequences of an unanswered posting (template failure_effects), each with a Chronicle line.
function quest_post_failure_effects(_P, _t) {
    var _G = global.__guild;
    if (_G.dry) return;
    var _T = town_get(_P.town);
    var _tn = quest_sig__town_name(_P.town);
    var _reg = (_T == undefined) ? "" : chron_region_of(_T);
    chron_add("guild", _reg, _P.town, "questgen.chron.failed", [_tn, quest_post__title(_P)], 0.3);
    var _fx = data_get(_t, "failure_effects", []);
    for (var _i = 0; _i < array_length(_fx); _i++) {
        var _e = _fx[_i];
        var _args = [_tn, ""];
        var _line = true;                                            // every effect leaves a Chronicle line (when it happened)
        switch (_e.kind) {
            case "prosperity":
                if (_T != undefined) town_mod_add(_P.town, "guild_" + _t.id, data_get(_e, "amount", -10), data_get(_e, "days", 7), 0.5);
                break;
            case "safety":
                if (_T != undefined) town_pros_incident_add(_P.town, data_get(_e, "n", 1));
                break;
            case "stock_shock":
                var _good = _P.prm[$ "good"] ?? "";
                if (_good != "") { econ_stock_set(_P.town, _good, econ_stock(_P.town, _good) * data_get(_e, "frac", 0.7)); _args[1] = quest_sig__good_name(_good); }
                else _line = false;
                break;
            case "ambush_risk":                                      // the road of the caravan (kept in the params: it may be gone)
                if ((_P.prm[$ "from"] ?? "") != "") econ_route_danger_mod([_P.prm.from, _P.prm.to], data_get(_e, "mult", 1.5), data_get(_e, "days", 7));
                else _line = false;
                break;
            case "npc_missing": case "captive_lost":
                var _n = npc_get(_P.prm[$ "npc"] ?? -1);
                if (_n != undefined && !_n.dead) { _args[1] = _n.name; quest_post_npc_lost(_n, (_e.kind == "captive_lost") ? "abducted" : "missing"); }
                else _line = false;
                if (_e.kind == "captive_lost") quest_post__captive_clear(_P.prm[$ "npc"] ?? -1);
                break;
            case "pressure": break;                                  // the pressure simply continues. TODO(step-59): nest growth
            case "raid_unaided": break;                              // the raid proceeds unaided (Step 53 resolves it as it is)
        }
        if (_line && (_T != undefined || _e.kind == "ambush_risk")) chron_add("guild", _reg, _P.town, "questgen.chron." + _e.kind, _args, 0.2);
    }
}

/// @function quest_post_npc_lost(record, cause)
/// @description A person is gone for good without dying (abducted / missing): Step 48's vacancy opens with the cause, the
///              body leaves the world, no npc_died. The record is kept as dead so nothing plans with it.
function quest_post_npc_lost(_n, _cause) {
    town_vacancy_open(_n, _cause);
    _n.dead = true;
    _n[$ "lost"] = _cause;
    var _p = evt_scratch();
    _p.npc_id = _n.npc_id; _p.reason = _cause;
    actor_destroy(_n.npc_id);
    evt_emit("npc_removed", _p);
}

function quest_post__captive_clear(_npc) {
    var _C = quest_gen_state().captives;
    for (var _i = array_length(_C) - 1; _i >= 0; _i--) if (_C[_i].npc == _npc) array_delete(_C, _i, 1);
}

function quest_post__title(_P) {
    var _d = quest_def(_P.q);
    if (_d == undefined) return _P.q;
    return dlg_text(_d.name, guild__params(_P));
}

/// @function quest_post_complete(posting, by)
/// @description A completion (the hero at the desk; NPCs in part B): repeat counter, cooldown, the target's own result.
function quest_post_complete(_P, _by) {
    var _Q = global.__qgen, _QS = quest_gen_state();
    var _t = quest_gen_template(_P.gen);
    var _today = guild_today();
    _QS.rep[$ _P.rk] = quest_gen_repeat_after(_QS.rep[$ _P.rk], _today);
    if (_t != undefined) {
        _QS.cool[$ _t.id + "|" + _P.town] = _today + _t.cooldown_days;
        variable_struct_remove(_QS.repost, _t.id + "|" + _P.tgt);
        switch (_t.target) {
            case "captive": quest_post__captive_clear(_P.prm.npc); break;
            case "criminal":
                var _K = _QS.criminals, _id = quest_post__tid(_P);
                for (var _i = array_length(_K) - 1; _i >= 0; _i--) if (string(_K[_i].id) == _id) array_delete(_K, _i, 1);
                break;
        }
    }
    quest_gen__count(_Q.stats.completed, _P.gen);
    var _T = town_get(_P.town);
    if (_T != undefined && !global.__guild.dry && guild_rank_index(_P.rank) >= guild_rank_index("B"))
        chron_add("guild", chron_region_of(_T), _P.town, "questgen.chron.completed", [_by, quest_post__title(_P)], 0.4);
}

/// @function quest_post_hero_closed(posting, state)
/// @description The hero's quest of a generated posting ended without the desk (Step 56 already applied its penalty).
///              Before the deadline the posting returns to the board; at the deadline it is the final expiry.
function quest_post_hero_closed(_P, _st) {
    var _today = guild_today();
    if (_today < _P.exp && quest_post_target_alive(_P)) {
        if (_P.inst != "") array_push(quest_gen_state().purge, _P.inst);       // the ended instance goes on the next daily pass
        _P.st = "open"; _P.inst = "";
        return;
    }
    var _t = quest_gen_template(_P.gen);
    // a raid fought without help, or a target the taker lost (escort: the caravan fell), was needed
    var _nd = (_t != undefined && (_t.target == "raid" || (_st == "failed" && data_get(_t, "gone_taken", "keep") == "fail"))) ? 1 : -1;
    quest_post_expire(_P, _today, _st == "failed", _nd);
}

/// @function quest_post_hero_reward(posting, mult)
/// @description The desk's extras for a generated posting: XP and the item roll by rank (quest_reward loot table).
/// @returns {Real} Items given
function quest_post_hero_reward(_P, _mult) {
    var _S = quest_gen_settings();
    var _h = actor_player_hero();
    if (_h == undefined || global.__guild.dry) return 0;
    var _xp = round(data_get(data_get(_S, "xp_by_rank", {}), _P.rank, 0) * _mult);
    if (_xp > 0) stats_add_xp(_h, _xp, "guild");
    var _seed = rng_hash(sim_seed(), _P.pid, QGEN_SALT);
    if (rng_hash01(_seed, 1, QGEN_SALT) >= data_get(data_get(_S, "item_reward_chance", {}), _P.rank, 0)) return 0;
    var _tid = data_get(_S, "item_reward_table", "quest_reward");
    if (data_row("loot_tables", _tid) == undefined) return 0;
    var _res = loot_roll(_tid, loot_ctx({ level: max(1, floor(_P.lv)), stream: rng_stream_create("quest_reward", _seed), credit: "player" }));
    for (var _i = 0; _i < array_length(_res.stacks); _i++) inv_give(_res.stacks[_i]);
    return array_length(_res.stacks);
}

// =====================================================================================
// The daily pass (sliced) and the world listeners
// =====================================================================================

/// @function quest_post_day(day)
/// @description Guild day hook: every hall is queued for its refresh (expiry, generation, target checks). During a catch-up
///              or simrun the queue is drained at once; otherwise one hall per frame (quest_post_update).
function quest_post_day(_day) {
    var _Q = global.__qgen, _QS = quest_gen_state();
    quest_sig_dirty();
    for (var _p = array_length(_QS.purge) - 1; _p >= 0; _p--) { quest_purge(_QS.purge[_p]); array_delete(_QS.purge, _p, 1); }
    var _L = guild_halls();
    for (var _i = 0; _i < array_length(_L); _i++) {
        var _id = _L[_i].id;
        if (_Q.queued[$ _id] ?? false) continue;
        _Q.queued[$ _id] = true;
        array_push(_Q.queue, _id);
    }
    if (global.__simcu.active) quest_post_drain(-1);
}

/// @function quest_post_update()
/// @description Per frame (guild_update): drains the hall queue within 0.3 ms.
function quest_post_update() {
    if (!quest_gen_ready() || array_length(global.__qgen.queue) == 0) return;
    quest_post_drain(QPOST_SLICE_MS);
}

/// @function quest_post_drain(ms)
/// @description Refreshes queued halls until the budget is spent (ms < 0: all of them).
/// @returns {Real} Halls done
function quest_post_drain(_ms) {
    var _Q = global.__qgen;
    var _t0 = get_timer();
    var _n = 0;
    while (array_length(_Q.queue) > 0) {
        var _id = _Q.queue[0];
        array_delete(_Q.queue, 0, 1);
        variable_struct_remove(_Q.queued, _id);
        guild_board_refresh(_id);
        quest_post_check_targets(_id);
        _n += 1;
        if (_ms >= 0 && (get_timer() - _t0) / 1000 >= _ms) break;
    }
    return _n;
}

function quest_post__on_dirty(_p) { quest_sig_dirty(); }

function quest_post__on_raid_warned(_p) {
    quest_sig_dirty();
    quest_gen_run_now("defend", _p.town_id);
}

function quest_post__on_caravan_departed(_p) {
    quest_sig_dirty();
    quest_gen_run_now("escort_caravan", _p.from);
}

/// A raid ended: a defend posting the hero held and helped with completes (guild_target_done); an open one ended
/// unanswered (the raid proceeded unaided: the final expiry).
function quest_post__on_raid_resolved(_p) {
    quest_sig_dirty();
    if (!guild_ready()) return;
    var _ok = (_p.outcome == "repelled" || _p.outcome == "narrow");
    var _B = global.__guild.st.boards;
    var _k = variable_struct_get_names(_B);
    array_sort(_k, true);
    for (var _h = 0; _h < array_length(_k); _h++) {
        var _L = _B[$ _k[_h]].list;
        for (var _i = 0; _i < array_length(_L); _i++) {
            var _P = _L[_i];
            if ((_P[$ "gen"] ?? "") != "defend" || (_P.prm[$ "raid"] ?? -1) != _p.raid_id) continue;
            if (_P.st == "open") quest_post_expire(_P, guild_today(), false, 1);
            else if (_P.st == "taken" && _ok && quest_post_hero_near(_P.town)) evt_emit("guild_target_done", { pid: _P.pid });
        }
    }
}

/// @function quest_post_hero_near(town_id)
/// @returns {Bool} The hero is in or near the town (defend credit)
function quest_post_hero_near(_town) {
    var _h = actor_player_hero();
    var _T = town_get(_town);
    if (_h == undefined || _T == undefined || _h.map_id != WMAPS_OVERWORLD) return false;
    return point_distance(_h.pos_x / TILE, _h.pos_y / TILE, _T.plan.centre[0], _T.plan.centre[1]) <= 70;
}

/// A town in collapse (Step 51): its generated postings are cancelled and refunded.
function quest_post__on_town_collapsing(_p) {
    if (!guild_ready()) return;
    var _B = global.__guild.st.boards;
    var _k = variable_struct_get_names(_B);
    for (var _h = 0; _h < array_length(_k); _h++) {
        var _L = _B[$ _k[_h]].list;
        for (var _i = 0; _i < array_length(_L); _i++) {
            var _P = _L[_i];
            if (quest_gen_is(_P) && _P.town == _p.town_id && (_P.st == "open" || _P.st == "taken")) quest_post_cancel(_P, "town_destroyed");
        }
    }
}

/// @function quest_post_occupancy()
/// @returns {Real} Live postings / board slots over the built halls, percent
function quest_post_occupancy() {
    if (!guild_ready()) return 0;
    var _L = guild_halls();
    var _slots = 0, _live = 0;
    for (var _i = 0; _i < array_length(_L); _i++) {
        if (!_L[_i].built) continue;
        _slots += guild_board_slots(_L[_i]);
        var _B = global.__guild.st.boards[$ _L[_i].id];
        if (_B == undefined) continue;
        for (var _k = 0; _k < array_length(_B.list); _k++) { var _s = _B.list[_k].st; if (_s == "open" || _s == "taken" || _s == "taken_by_npc") _live += 1; }
    }
    return (_slots <= 0) ? 0 : round(1000 * _live / _slots) / 10;
}
