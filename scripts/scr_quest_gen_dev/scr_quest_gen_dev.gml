// scr_quest_gen_dev (IDE folder Debug) — Step 57 part A console and selftests. Commands: `questgen [hall]`, `questgen stats`,
// `quest post <template> <town>`, `questsim <days>`, `raid warn <town>`, `quest npc on|off` (part B uses it).
// Selftests `questgen.*` run on pure rules or on an isolated guild state (everything they touch is put back).

/// @function quest_gen_dev_init()
/// @description Boot, after guild_dev_init.
function quest_gen_dev_init() {
    con_register("questgen", "questgen [hall]: generate a hall's postings now; per template: signal, value, threshold, result",
        quest_gen_dev__cmd_gen, [{ name: "hall", type: "string", optional: true, def: "" }]);
    con_register("questgen stats", "questgen stats: posted / completed / expired / failed / cancelled per template, fund, escrow, unfunded",
        quest_gen_dev__cmd_stats);
    con_register("quest post", "quest post <template> <town>: post a template there now (bypasses thresholds and cooldowns; rescue_npc / bounty make their captive / outlaw)",
        quest_gen_dev__cmd_post, [{ name: "template", type: "string" }, { name: "town", type: "string" }]);
    con_register("questsim", "questsim <days>: simrun alias; prints the quest report per template when it ends",
        quest_gen_dev__cmd_sim, [{ name: "days", type: "int", optional: true, def: 30 }]);
    con_register("raid warn", "raid warn <town>: scouts sight a raid on the town now (starts one from the nearest bandit source if none marches)",
        quest_gen_dev__cmd_warn, [{ name: "town", type: "string" }]);
    con_register("quest npc", "quest npc <on|off>: NPC adventurers may take postings (part B)", quest_gen_dev__cmd_npc,
        [{ name: "state", type: "string", optional: true, def: "" }]);
    evt_on("sim_catchup_finished", "questgen_dev", quest_gen_dev__on_sim_done);
}

function quest_gen_dev__need() {
    if (!quest_gen_ready() || !guild_ready()) { con_error("the guild / quest generator is not running"); return false; }
    return true;
}

function quest_gen_dev__hall(_id) {
    if (_id != "") return guild_hall(_id);
    var _h = actor_player_hero();
    return (_h == undefined) ? undefined : guild_hall_nearest(_h.pos_x / TILE, _h.pos_y / TILE);
}

function quest_gen_dev__cmd_gen(_a) {
    if (!quest_gen_dev__need()) return;
    var _H = quest_gen_dev__hall(_a.hall);
    if (_H == undefined) { con_error("no hall '" + _a.hall + "' (guild halls)"); return; }
    if (!_H.built) { con_error(_H.id + ": the hall is not open (" + _H.closed + ")"); return; }
    quest_sig_dirty();
    var _snap = quest_sig_snapshot();
    var _res = quest_gen_fill(_H, guild__board(_H.id), guild_today());
    var _tr = quest_sig_treasury(_H.town);
    con_print(guild_hall_name(_H) + " (" + _H.type + ", cap " + string(quest_gen_cap(_H)) + ", baseline level " + string(quest_gen_baseline(_H))
        + "), treasury " + string(_tr.treasury) + ", guild fund " + string(quest_gen_state().fund));
    for (var _i = 0; _i < array_length(_res.report); _i++) {
        var _r = _res.report[_i];
        var _ok = _snap.ok[$ _r.signal] ?? true;
        con_print("  " + _r.tpl + ": " + _r.signal + " " + (_ok ? string(round(_r.value * 100) / 100) : "unavailable") + " / " + string(_r.threshold) + " -> " + _r.result);
    }
    con_ok(string(_res.made) + " posted (`guild board " + _H.id + "`)");
}

function quest_gen_dev__cmd_stats(_a) {
    if (!quest_gen_dev__need()) return;
    var _st = global.__qgen.stats;
    var _Ts = quest_gen_templates();
    for (var _i = 0; _i < array_length(_Ts); _i++) {
        var _id = _Ts[_i].id;
        con_print("  " + _id + ": posted " + string(_st.posted[$ _id] ?? 0) + ", completed " + string(_st.completed[$ _id] ?? 0) + ", expired "
            + string(_st.expired[$ _id] ?? 0) + ", failed " + string(_st.failed[$ _id] ?? 0) + ", cancelled " + string(_st.cancelled[$ _id] ?? 0));
    }
    con_ok("fund " + string(quest_gen_state().fund) + ", escrow " + string(quest_post_escrow_total()) + ", unfunded " + string(_st.unfunded)
        + ", fees (sink) " + string(_st.fees) + ", top-ups (faucet) " + string(_st.topups) + ", paid " + string(_st.paid) + ", refunded " + string(_st.refunded)
        + ", occupancy " + string(quest_post_occupancy()) + " %");
}

/// A forced posting: the template's resolver with its threshold lifted, on today's snapshot plus the signal the command makes.
function quest_gen_dev__cmd_post(_a) {
    if (!quest_gen_dev__need()) return;
    var _T = quest_gen_template(_a.template);
    if (_T == undefined) { con_error("no template '" + _a.template + "' (clear_nest, hunt_rare, escort_caravan, deliver_goods, gather_materials, investigate_disappearance, defend, rescue_npc, bounty, seasonal_event)"); return; }
    var _Tw = town_get(_a.town);
    if (_Tw == undefined) { con_error("no town '" + _a.town + "'"); return; }
    if (_T.id == "defend") { quest_gen_dev__cmd_warn({ town: _a.town }); return; }
    var _H = quest_sig_hall_for_town(_a.town);
    if (_H == undefined) { con_error(_a.town + " has no open guild hall within reach"); return; }
    var _why = quest_gen_dev__make_signal(_T, _a.town, _H);
    if (_why != "") { con_error(_why); return; }
    quest_sig_dirty();
    var _t2 = util_deep_copy(_T);
    _t2.trigger.threshold = -1000000;
    _t2.trigger.ratio = 0;
    var _C = quest_sig_candidates(_t2, _H, quest_sig_snapshot());
    var _pick = undefined;
    for (var _i = 0; _i < array_length(_C); _i++) {
        if (quest_gen_open_like(_T.id, _C[_i].key) != undefined) continue;
        if (_pick == undefined || _C[_i].town == _a.town) _pick = _C[_i];
        if (_C[_i].town == _a.town) break;
    }
    if (_pick == undefined) { con_error("no target for " + _T.id + " near " + _a.town + " (or one is already posted: `guild board " + _H.id + "`)"); return; }
    _pick.value = max(_pick.value, _T.trigger.threshold);
    var _B = guild__board(_H.id);
    var _r = rng_stream_create("quest_gen", rng_hash(guild_board_seed(_H.id, guild_today()), 77, QGEN_SALT));
    var _P = quest_gen__make(_H, _B, _T, _pick, guild_today(), _r);
    if (_P == undefined) { con_error(_a.town + " cannot fund it (treasury " + string(_Tw.treasury) + ")"); return; }
    con_ok("#" + string(_P.pid) + " " + quest_post__title(_P) + " @ " + _H.id + ": rank " + _P.rank + ", risk " + string(_P.risk) + ", " + string(_P.crowns)
        + " crowns" + (_P.wrap ? " (the request's own reward)" : " (escrow " + string(_P.esc) + ", fee " + string(_P.fee) + ")") + ", deadline day " + string(_P.exp)
        + " (" + string(_P.exp - guild_today()) + " days). Treasury now " + string(_Tw.treasury));
}

/// Makes the world signal a forced posting needs (captive, outlaw, absence, request); "" or why not.
function quest_gen_dev__make_signal(_T, _town, _H) {
    var _QS = quest_gen_state();
    var _Tw = town_get(_town);
    switch (_T.target) {
        case "captive": case "missing_npc":
            var _L = npc_town_list(_town);
            var _n = undefined;
            for (var _i = 0; _i < array_length(_L); _i++) {
                var _c = _L[_i];
                if (_c.dead || _c.tier == NpcTier.ESSENTIAL || crime_is_guard(_c)) continue;
                var _busy = false;
                for (var _k = 0; _k < array_length(_QS.captives); _k++) if (_QS.captives[_k].npc == _c.npc_id) _busy = true;
                if (!_busy) { _n = _c; break; }
            }
            if (_n == undefined) return _town + " has nobody to lose";
            if (_T.target == "missing_npc") { npc_life_absent(_n.npc_id, 4 * CLOCK_DAY); return ""; }
            var _z = quest_sig_zone_near(_Tw.plan.centre[0], _Tw.plan.centre[1], 200);
            if (_z == undefined) return "no spawn zone near " + _town;
            array_push(_QS.captives, { npc: _n.npc_id, town: _town, zone: _z.id, since: clock_total() });
            return "";
        case "criminal":
            var _zc = quest_sig_zone_near(_Tw.plan.centre[0], _Tw.plan.centre[1], 200);
            if (_zc == undefined) return "no spawn zone near " + _town;
            var _fam = quest_gen_dev__zone_family(_zc.id);
            if (_fam == "") return "zone " + _zc.id + " holds no monster family";
            _QS.seq += 1;
            array_push(_QS.criminals, { id: _QS.seq, town: _town, zone: _zc.id, x: _zc.x, y: _zc.y, lv: _zc.lv, bounty: 300, family: _fam,
                                        name: T("questgen.outlaw", { n: _QS.seq }) });
            return "";
        case "request_surplus": case "request_raw":
            var _R = econ_requests(_town);
            for (var _r = 0; _r < array_length(_R); _r++) {
                var _g = econ_good(_R[_r].g).id;
                var _sur = quest_sig_surplus_town(_town, _g) != "";
                if ((_T.target == "request_surplus") == _sur && (_sur || array_contains(data_get(_T, "raw_goods", []), _g))) return "";
            }
            var _goods = (_T.target == "request_raw") ? data_get(_T, "raw_goods", []) : [];
            if (_T.target == "request_surplus") for (var _g2 = 0; _g2 < econ_good_count(); _g2++) array_push(_goods, econ_good(_g2).id);
            for (var _k = 0; _k < array_length(_goods); _k++) {
                var _sur2 = quest_sig_surplus_town(_town, _goods[_k]) != "";
                if ((_T.target == "request_surplus") != _sur2) continue;
                if (econ_request_post(_town, _goods[_k], 20)) return "";
            }
            return (_T.target == "request_surplus") ? "no town within 150 tiles has a surplus to deliver from" : _town + " cannot post another request (3 open)";
        case "caravan":
            var _cv = econ_caravans();
            for (var _i = 0; _i < array_length(_cv); _i++) if (_cv[_i].from == _town && _cv[_i].st == CaravanState.TRAVELLING) return "";
            return "no caravan on the road from " + _town + " (`econ caravan` / wait for one to leave)";
        case "elite":
            if (array_length(spawn_elite_list()) == 0) return "no elite monster alive anywhere";
            return "";
    }
    return "";
}

function quest_gen_dev__zone_family(_zid) {
    var _Z = spawn_zones();
    if (_Z == undefined) return "";
    for (var _i = 0; _i < array_length(_Z); _i++) {
        if (_Z[_i].id != _zid) continue;
        for (var _c = 0; _c < array_length(_Z[_i].cand); _c++) {
            var _row = data_row("monsters", _Z[_i].cand[_c].id);
            if (_row != undefined && data_get(_row, "family", "") != "") return _row.family;
        }
    }
    return "";
}

function quest_gen_dev__cmd_warn(_a) {
    if (!variable_global_exists("__threats") || global.__threats == undefined) { con_error("raids are not running"); return; }
    var _T = town_get(_a.town);
    if (_T == undefined) { con_error("no town '" + _a.town + "'"); return; }
    var _L = raid_list();
    for (var _i = 0; _i < array_length(_L); _i++) {
        if (_L[_i].town == _a.town && _L[_i].phase == RaidPhase.APPROACH) {
            raid_warn_now(_L[_i].id);
            con_ok("raid #" + string(_L[_i].id) + " on " + _a.town + " sighted: ETA " + string(max(0, _L[_i].eta - clock_total())) + " min");
            return;
        }
    }
    var _best = "", _bd = infinity;
    var _ids = raid_source_ids();
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _S = raid_source(_ids[_i]);
        if (_S.type != "bandits" || _S.active >= 0) continue;
        var _d = point_distance(_S.x, _S.y, _T.plan.centre[0], _T.plan.centre[1]);
        if (_d < _bd) { _bd = _d; _best = _S.id; }
    }
    if (_best == "") { con_error("no free bandit source to send"); return; }
    var _r = raid_start(_best, _a.town, { force: true, reason: "raid warn" });
    if (!_r.ok) { con_error(_r.why); return; }
    raid_warn_now(_r.raid.id);
    con_ok("raid #" + string(_r.raid.id) + " " + raid_source_name(_best) + " -> " + _a.town + " sighted: ETA " + string(_r.raid.eta - clock_total())
        + " min (`guild board`: a defend posting, deadline ETA + 1 day)");
}

function quest_gen_dev__cmd_npc(_a) {
    if (!quest_gen_dev__need()) return;
    if (_a.state == "on") global.__qgen.npc_on = true; else if (_a.state == "off") global.__qgen.npc_on = false;
    con_ok("NPC acceptance " + (global.__qgen.npc_on ? "on" : "off") + " (NPC adventurers take postings from Step 57 part B)");
}

function quest_gen_dev__cmd_sim(_a) {
    if (!quest_gen_dev__need()) return;
    var _Q = global.__qgen;
    _Q.sim = { days: _a.days, stats: util_deep_copy(_Q.stats), tre_neg: 0, occ: [] };
    var _why = sim_run_start(_a.days, -1, false);
    if (_why != "") { _Q.sim = undefined; con_error(_why); return; }
    con_ok("simulating " + string(_a.days) + " days; the quest report prints when it ends (metrics: quest posted / completed / expired / failed / unfunded / board occupancy % / escrow / guild fund)");
}

/// simrun finished: the per-template report of a questsim, with the invariants.
function quest_gen_dev__on_sim_done(_p) {
    if (!quest_gen_ready() || global.__qgen.sim == undefined) return;
    var _Q = global.__qgen;
    var _s0 = _Q.sim.stats, _s1 = _Q.stats;
    _Q.sim = undefined;
    var _Ts = quest_gen_templates();
    con_print("questsim: per template (posted, completed, expired, failed, cancelled)");
    var _sum = { p: 0, c: 0, e: 0, f: 0 };
    for (var _i = 0; _i < array_length(_Ts); _i++) {
        var _id = _Ts[_i].id;
        var _p0 = (_s1.posted[$ _id] ?? 0) - (_s0.posted[$ _id] ?? 0);
        var _c0 = (_s1.completed[$ _id] ?? 0) - (_s0.completed[$ _id] ?? 0);
        var _e0 = (_s1.expired[$ _id] ?? 0) - (_s0.expired[$ _id] ?? 0);
        var _f0 = (_s1.failed[$ _id] ?? 0) - (_s0.failed[$ _id] ?? 0);
        var _x0 = (_s1.cancelled[$ _id] ?? 0) - (_s0.cancelled[$ _id] ?? 0);
        _sum.p += _p0; _sum.c += _c0; _sum.e += _e0; _sum.f += _f0;
        con_print("  " + _id + ": " + string(_p0) + ", " + string(_c0) + ", " + string(_e0) + ", " + string(_f0) + ", " + string(_x0) + "  (player-taken / NPC-taken: part B)");
    }
    var _neg = 0;
    var _ids = town_ids();
    for (var _t = 0; _t < array_length(_ids); _t++) if (town_get(_ids[_t]).treasury < 0) _neg += 1;
    var _occ = quest_post_occupancy();
    con_print("  faucet " + string(_s1.faucet - _s0.faucet) + " vs sink " + string(_s1.sink - _s0.sink) + " crowns; unfunded " + string(_s1.unfunded - _s0.unfunded)
        + "; board occupancy " + string(_occ) + " %; escrow " + string(quest_post_escrow_total()) + "; fund " + string(quest_gen_state().fund));
    con_print("  invariant no negative treasury: " + ((_neg == 0) ? "PASS" : "FAIL (" + string(_neg) + " towns)"));
    con_print("  target occupancy 30-85 %: " + ((_occ >= 30 && _occ <= 85) ? "PASS" : "OUT (tuning, Step 80)") + "; NPC share of completions: part B");
    con_ok("quest hash " + quest_gen_dev_hash());
}

/// @function quest_gen_dev_hash()
/// @returns {String} md5 of every board's postings (pid, template, state, deadline, crowns) and the generator state
function quest_gen_dev_hash() {
    var _B = global.__guild.st.boards;
    var _k = variable_struct_get_names(_B);
    array_sort(_k, true);
    var _rows = [];
    for (var _h = 0; _h < array_length(_k); _h++) {
        var _L = _B[$ _k[_h]].list;
        for (var _i = 0; _i < array_length(_L); _i++) { var _P = _L[_i]; array_push(_rows, [_k[_h], _P.pid, _P.q, _P.st, _P.exp, _P[$ "crowns"] ?? 0, _P[$ "esc"] ?? 0]); }
    }
    var _QS = quest_gen_state();
    return md5_string_utf8(json_stringify([_rows, _QS.fund, array_length(_QS.captives), array_length(_QS.criminals)]));
}

// =====================================================================================
// Selftests
// =====================================================================================

/// @function selftest_register_questgen()
function selftest_register_questgen() {
    selftest_register("questgen.data", quest_gen_test__data);
    selftest_register("questgen.rank_risk_reward", quest_gen_test__maths);
    selftest_register("questgen.funding", quest_gen_test__funding);
    selftest_register("questgen.deadlines", quest_gen_test__deadlines);
    selftest_register("questgen.repeat_math", quest_gen_test__repeat);
    selftest_register("questgen.world_states", quest_gen_test__states);
    selftest_register("questgen.wrap_request", quest_gen_test__wrap);
    selftest_register("questgen.save_roundtrip", quest_gen_test__save);
}

/// Runs fn on an isolated guild state with the generator's stats and ledger switched off; puts everything back.
function quest_gen_test__isolated(_fn) {
    var _Q = global.__qgen;
    var _stats = _Q.stats, _test = _Q.test, _quiet = _Q.quiet, _snap = _Q.snap, _sd = _Q.snap_day;
    _Q.stats = quest_gen__stats_new();
    _Q.test = true;
    _Q.quiet = true;
    var _ok = true;
    try { _ok = guild_test__isolated(_fn); }
    catch (_e) { _Q.stats = _stats; _Q.test = _test; _Q.quiet = _quiet; _Q.snap = _snap; _Q.snap_day = _sd; _Q.snap_dirty = true; throw _e; }
    _Q.stats = _stats; _Q.test = _test; _Q.quiet = _quiet; _Q.snap = _snap; _Q.snap_day = _sd; _Q.snap_dirty = true;
    return _ok;
}

function quest_gen_test__data() {
    var _Ts = quest_gen_templates();
    assert_eq(array_length(_Ts), 10, "10 template types");
    for (var _i = 0; _i < array_length(_Ts); _i++) {
        var _d = quest_def(_Ts[_i].quest);
        assert_true(_d != undefined && _d.template && _d.qtype == "dynamic", _Ts[_i].id + ": a dynamic template quest");
        assert_true(is_struct(_d.guild) && _d.guild.turn_in_hall == "origin", _Ts[_i].id + ": a guild block");
        assert_true(array_length(_Ts[_i].npc_actions) > 0, _Ts[_i].id + ": npc_actions");
    }
    var _need = ["clear_nest", "hunt_rare", "escort_caravan", "deliver_goods", "gather_materials", "investigate_disappearance", "defend", "rescue_npc", "bounty", "seasonal_event"];
    for (var _k = 0; _k < array_length(_need); _k++) assert_true(quest_gen_template(_need[_k]) != undefined, _need[_k] + " exists");
    assert_true(data_row("loot_tables", "quest_reward") != undefined, "quest_reward loot table");
    return true;
}

function quest_gen_test__maths() {
    var _F = guild_rank_index("F"), _E = guild_rank_index("E"), _D = guild_rank_index("D"), _A = guild_rank_index("A"), _S = guild_rank_index("S");
    assert_eq(quest_gen_rank_for(1), _F, "level 1 = F");
    assert_eq(quest_gen_rank_for(8), _F, "level 8 = F");
    assert_eq(quest_gen_rank_for(9), _E, "level 9 = E");
    assert_eq(quest_gen_rank_for(24), _D, "level 24 = D");
    assert_eq(quest_gen_rank_for(72), _A, "level 72 = A");
    assert_eq(quest_gen_rank_for(73), _S, "level 73 = S");
    assert_near(quest_gen_risk(20, 10, 4, 1), 15, 0.001, "risk = 10 + 2 log2(4) + 1");
    assert_near(quest_gen_risk(5, 10, 1, 0), -5, 0.001, "an easy target has negative risk");
    assert_eq(quest_gen_crowns(_F, 0, 1, 0), 40, "F base 40");
    assert_eq(quest_gen_crowns(_D, 5, 1.2, 0), 360, "D 200 x 1.5 x 1.2");
    assert_eq(quest_gen_crowns(_F, -3, 1, 0), 40, "negative risk adds nothing");
    assert_eq(quest_gen_crowns(_F, 0, 1, 2), 48, "two reposts +20 %");
    assert_eq(quest_gen_crowns(_F, 0, 1, 9), 60, "reposts cap +50 %");
    assert_eq(quest_gen_crowns(_S, 30, 1, 0), 10000, "risk caps at 10");
    assert_near(quest_gen_urgency(50, 50, 100, false), 1.0, 0.001, "urgency 1.0 at the threshold");
    assert_near(quest_gen_urgency(75, 50, 100, false), 1.25, 0.001, "urgency halfway");
    assert_near(quest_gen_urgency(150, 50, 100, false), 1.5, 0.001, "urgency caps at 1.5");
    assert_near(quest_gen_urgency(1, 1, 1, true), 1.5, 0.001, "urgent templates 1.5");
    assert_near(quest_gen_points_risk(-10), 0.8, 0.001, "points risk floor 0.8");
    assert_near(quest_gen_points_risk(4), 1.2, 0.001, "points risk 1 + 0.05 x 4");
    assert_near(quest_gen_points_risk(30), 1.5, 0.001, "points risk cap 1.5");
    return true;
}

function quest_gen_test__funding() {
    var _f = quest_gen_fund(1000, 100);
    assert_true(_f.ok && _f.reward == 100 && _f.fee == 10 && !_f.cut, "funded: reward + 10 % fee");
    _f = quest_gen_fund(80, 100);
    assert_true(_f.ok && _f.cut && _f.reward + _f.fee <= 80 && _f.reward >= 50, "underfunded: the reward is cut to what the treasury holds");
    _f = quest_gen_fund(40, 100);
    assert_true(!_f.ok, "below half: not posted");
    var _ids = town_ids();
    if (array_length(_ids) == 0) return true;
    return quest_gen_test__isolated(method({ tid: _ids[0] }, function() {
        var _T = town_get(tid);
        var _keep = _T.treasury;
        var _QS = quest_gen_state();
        _T.treasury = 1000;
        var _P = { pid: 1, q: "dyn_clear_nest", town: tid, esc: 0, fee: 0, wrap: false, crowns: 100 };
        var _total0 = _T.treasury + _QS.fund;
        quest_post_escrow(_P, _T, 100, 10);
        assert_eq(_T.treasury, 890, "escrow + fee leave the treasury");
        assert_eq(_P.esc + _T.treasury + _QS.fund, _total0, "treasury + escrow + fund conserved");
        quest_post_refund(_P);
        assert_eq(_T.treasury, 990, "expiry returns the escrow, not the fee");
        assert_eq(_P.esc, 0, "escrow emptied");
        quest_post_escrow(_P, _T, 100, 10);
        var _before = _T.treasury;
        _P.esc -= 70;                       // what a x0.7 repeat payout hands the winner
        quest_post_refund(_P);
        assert_eq(_T.treasury, _before + 30, "a reduced payout returns the rest to the town");
        _T.treasury = _keep;
        return true;
    }));
}

function quest_gen_test__deadlines() {
    var _base = { base_days: 10 };
    assert_eq(quest_gen_deadline(_base, 100, 1, { now: 0, eta_min: 0, season_end: 0 }), 110, "clear 10 days at urgency 1");
    assert_eq(quest_gen_deadline(_base, 100, 1.5, { now: 0, eta_min: 0, season_end: 0 }), 115, "urgency stretches the deadline");
    var _raid = { base_days: 1, deadline: "raid_eta" };
    assert_eq(quest_gen_deadline(_raid, 100, 1.5, { now: 100 * CLOCK_DAY + 600, eta_min: 900, season_end: 0 }), 103, "defend = raid ETA + 1 day");
    var _sea = { base_days: 28, deadline: "season_end" };
    assert_eq(quest_gen_season_end(100), 111, "season of day 100 ends on day 111");
    assert_eq(quest_gen_deadline(_sea, 100, 1, { now: 0, eta_min: 0, season_end: quest_gen_season_end(100) }), 112, "seasonal = season end");
    var _ids = [["clear_nest", 10], ["hunt_rare", 12], ["escort_caravan", 4], ["deliver_goods", 5], ["gather_materials", 12],
                ["investigate_disappearance", 8], ["rescue_npc", 3], ["bounty", 14]];
    for (var _i = 0; _i < array_length(_ids); _i++) assert_eq(quest_gen_template(_ids[_i][0]).base_days, _ids[_i][1], _ids[_i][0] + " base days");
    return true;
}

function quest_gen_test__repeat() {
    var _d = 200;
    assert_near(quest_gen_repeat_mult(undefined, _d), 1.0, 0.001, "first completion x1.0");
    var _e = quest_gen_repeat_after(undefined, _d);
    assert_near(quest_gen_repeat_mult(_e, _d), 0.7, 0.001, "second x0.7");
    _e = quest_gen_repeat_after(_e, _d + 1);
    assert_near(quest_gen_repeat_mult(_e, _d + 1), 0.5, 0.001, "third x0.5");
    _e = quest_gen_repeat_after(_e, _d + 2);
    assert_near(quest_gen_repeat_mult(_e, _d + 2), 0.35, 0.001, "fourth x0.35");
    _e = quest_gen_repeat_after(_e, _d + 3);
    assert_near(quest_gen_repeat_mult(_e, _d + 3), 0.25, 0.001, "fifth x0.25");
    _e = quest_gen_repeat_after(_e, _d + 3);
    assert_near(quest_gen_repeat_mult(_e, _d + 3), 0.25, 0.001, "floor x0.25");
    var _two = { n: 2, day: _d };
    assert_near(quest_gen_repeat_mult(_two, _d + 7), 0.7, 0.001, "one step recovers per 7 days");
    assert_near(quest_gen_repeat_mult(_two, _d + 15), 1.0, 0.001, "nothing after the 14-day window");
    return true;
}

/// Scripted world states on a real hall (skipped without a world): shortage -> deliver / gather, pressure 60 -> clear_nest,
/// a raid warning -> defend, a missing person -> investigate, a quiet world -> nothing.
function quest_gen_test__states() {
    if (!world_loaded() || spawn_zones() == undefined) return true;
    var _L = guild_halls();
    var _H = undefined;
    for (var _i = 0; _i < array_length(_L); _i++) if (_L[_i].built && guild_hall(_L[_i].town) == _L[_i]) { _H = _L[_i]; break; }
    if (_H == undefined) return true;
    var _empty = function() { return { day: 0, pressure: [], elite: [], caravan: [], request: [], missing: [], raid: [], captive: [], criminal: [], calendar: [], ok: {} }; };
    var _all = function(_H, _s) {
        var _n = 0;
        var _Ts = quest_gen_templates();
        for (var _k = 0; _k < array_length(_Ts); _k++) _n += array_length(quest_sig_candidates(_Ts[_k], _H, _s));
        return _n;
    };
    var _s = _empty();
    assert_eq(_all(_H, _s), 0, "a quiet world posts nothing");
    _s.request = [{ town: _H.town, good: "grain", qty: 20, reward: 120, dl: 0 }];
    var _nd = array_length(quest_sig_candidates(quest_gen_template("deliver_goods"), _H, _s));
    var _ng = array_length(quest_sig_candidates(quest_gen_template("gather_materials"), _H, _s));
    assert_eq(_nd + _ng, 1, "a grain shortage request becomes one deliver or gather posting");
    var _c = (_nd > 0) ? quest_sig_candidates(quest_gen_template("deliver_goods"), _H, _s)[0] : quest_sig_candidates(quest_gen_template("gather_materials"), _H, _s)[0];
    assert_eq(_c.reward, 120, "it keeps the request's reward");
    _s = _empty();
    var _z = quest_sig_zone_near(_H.tx, _H.ty, 300);
    if (_z != undefined) {
        _s.pressure = [{ id: "test_src", x: _z.x, y: _z.y, value: 60, lv: 5 }];
        assert_eq(array_length(quest_sig_candidates(quest_gen_template("clear_nest"), _H, _s)), 1, "pressure 60 -> clear_nest");
        _s.pressure[0].value = 40;
        assert_eq(array_length(quest_sig_candidates(quest_gen_template("clear_nest"), _H, _s)), 0, "pressure 40: no posting");
    }
    _s = _empty();
    _s.raid = [{ id: 9999, town: _H.town, eta_min: 600, value: 10, ratio: 1.2, lv: 5, n: 8, dev: false, at: clock_total() + 600 }];
    assert_eq(array_length(quest_sig_candidates(quest_gen_template("defend"), _H, _s)), 1, "warning 10 h, short defenders -> defend");
    _s.raid[0].value = 3;
    assert_eq(array_length(quest_sig_candidates(quest_gen_template("defend"), _H, _s)), 0, "ETA under 6 h: no posting");
    _s.raid[0].value = 10; _s.raid[0].ratio = 0.5;
    assert_eq(array_length(quest_sig_candidates(quest_gen_template("defend"), _H, _s)), 0, "enough defenders: no posting");
    var _P = npc_town_list(_H.town);
    var _who = undefined;
    for (var _i = 0; _i < array_length(_P); _i++) if (!_P[_i].dead) { _who = _P[_i]; break; }
    if (_who != undefined) {
        _s = _empty();
        _s.missing = [{ npc: _who.npc_id, town: _H.town, name: _who.name, value: 3 }];
        var _ni = array_length(quest_sig_candidates(quest_gen_template("investigate_disappearance"), _H, _s));
        if (quest_sig_zone_near(town_get(_H.town).plan.centre[0], town_get(_H.town).plan.centre[1], 120) != undefined) assert_eq(_ni, 1, "missing 3 days -> investigate");
        _s.missing[0].value = 1;
        assert_eq(array_length(quest_sig_candidates(quest_gen_template("investigate_disappearance"), _H, _s)), 0, "missing 1 day: no posting");
    }
    return true;
}

/// A wrapped request keeps its payer: no escrow, the request's reward, points only at the desk.
function quest_gen_test__wrap() {
    if (!world_loaded()) return true;
    var _L = guild_halls();
    var _H = undefined;
    for (var _i = 0; _i < array_length(_L); _i++) if (_L[_i].built) { _H = _L[_i]; break; }
    if (_H == undefined) return true;
    return quest_gen_test__isolated(method({ H: _H }, function() {
        var _B = { last: -1, list: [] };
        var _T = town_get(H.town);
        var _tre = _T.treasury;
        var _C = { key: "req:test:grain", town: H.town, zone: "", dest: "", x: H.tx, y: H.ty, lv: 3, group: 1, value: 1, why: "request",
                   why_args: { town: "x", qty: 5, good: "grain" }, prm: { town: H.town, good: "grain", good_name: "grain", qty: 5 }, night: false, boss: false, eta_min: 0, reward: 77 };
        var _P = quest_gen__make(H, _B, quest_gen_template("gather_materials"), _C, guild_today(), rng_stream_create("t", 1));
        assert_true(_P != undefined && _P.wrap && _P.crowns == 77 && _P.esc == 0, "wrapped: the request's reward, no escrow");
        assert_eq(_T.treasury, _tre, "a wrapped request takes nothing from the treasury");
        _C.key = "src:test"; _C.reward = 0; _C.prm = { count: 6, source: "test" };
        _T.treasury = 100000;
        var _P2 = quest_gen__make(H, _B, quest_gen_template("clear_nest"), _C, guild_today(), rng_stream_create("t", 2));
        assert_true(_P2 != undefined && !_P2.wrap && _P2.esc == _P2.crowns && _P2.fee == ceil(_P2.crowns * 0.1), "town-funded: escrow = reward, fee 10 %");
        assert_eq(_T.treasury, 100000 - _P2.esc - _P2.fee, "the town paid reward + fee");
        assert_true(_P2.prm.count >= 4 && _P2.prm.count <= 12, "kill count within the template's range");
        _T.treasury = _tre;
        return true;
    }));
}

/// Generated postings survive save -> JSON -> load with escrow, params and repeat counters; v1 saves migrate.
function quest_gen_test__save() {
    return quest_gen_test__isolated(function() {
        var _S = guild_state();
        _S.boards[$ "test_hall"] = { last: 5, list: [{ pid: 7, q: "dyn_clear_nest", hall: "test_hall", zone: "z1", dest: "", day: 5, exp: 15, st: "open", inst: "",
            gen: "clear_nest", tgt: "src:a", town: "t1", rank: "E", risk: 3.5, urg: 1.2, lv: 12, crowns: 150, esc: 150, fee: 15, wrap: false,
            rk: "clear_nest|z1", rp: 1, prm: { count: 6, source: "a" }, why: { k: "pressure", a: { v: 60, t: 50 } } }] };
        _S.qg.fund = 42;
        _S.qg.rep[$ "clear_nest|z1"] = { n: 2, day: 4 };
        var _txt = json_stringify(guild__save());
        _S.boards = {};
        _S.qg = quest_gen__state_new();
        guild__load(json_parse(_txt), undefined);
        var _P = guild_state().boards[$ "test_hall"].list[0];
        assert_true(_P.gen == "clear_nest" && _P.esc == 150 && _P.prm.count == 6 && _P.why.a.v == 60 && _P.exp == 15, "posting fields round-trip");
        assert_eq(guild_state().qg.fund, 42, "guild fund");
        assert_eq(guild_state().qg.rep[$ "clear_nest|z1"].n, 2, "repeat counter");
        var _v1 = json_parse(_txt);
        variable_struct_remove(_v1, "qg");
        variable_struct_remove(_v1.boards.test_hall.list[0], "gen");
        var _m = guild__migrate(_v1, 1, undefined);
        assert_true(is_struct(_m.qg) && _m.boards.test_hall.list[0].gen == "", "v1 -> v2 migration");
        return true;
    });
}
