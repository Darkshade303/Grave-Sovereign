// scr_quest_gen (IDE folder Quests) — Step 57 part A: the dynamic quest generator. Templates (quest_templates.json), the
// pure maths (rank, risk, rewards, urgency, deadlines, funding, repeats) and the per-hall generator that turns the world's
// signals (scr_quest_signals) into guild postings. The posting lifecycle (escrow, expiry, failure effects, cancelling,
// paying out) is in scr_quest_post; console and selftests in scr_quest_gen_dev. Docs: docs/systems/dynamic_quests.md.
//
// A generated posting is a Step 56 posting record with extra fields (all saved, ids only):
//   gen (template id), tgt (target key, dedupe), town (paying town), rank (id), risk, urg, lv (target level), crowns,
//   esc (escrow held), fee, wrap (a wrapped Step 50 request), rk (repeat key), rp (reposts), prm (quest params), why {k, a}.
// Authored Step 56 postings have gen == "". Everything about a generated posting goes through quest_gen_pg(P).

#macro QGEN_SALT 0x5157A7

/// @function quest_gen_init()
/// @description Boot (from guild_init, after the halls). Loads quest_templates.json; the saved state lives in the guild
///              module (guild st.qg), so nothing registers a save module here.
function quest_gen_init() {
    var _D = data_load_json("data/quest_templates.json");
    if (!is_struct(_D)) { log_error("questgen", "data/quest_templates.json missing or broken: only authored quests are posted"); _D = {}; }
    global.__qgen = {
        D: _D, S: data_get(_D, "settings", {}), tpl: [], tpl_by: {},
        snap: undefined, snap_day: -1, snap_dirty: true,
        queue: [], queued: {}, npc_on: true, quiet: false, test: false, sim: undefined,
        stats: quest_gen__stats_new()
    };
    var _G = global.__qgen;
    var _T = data_get(_D, "templates", []);
    for (var _i = 0; _i < array_length(_T); _i++) {
        var _t = _T[_i];
        if (quest_def(data_get(_t, "quest", "")) == undefined) { log_error("questgen", "template " + string(_t[$ "id"]) + ": unknown quest '" + string(_t[$ "quest"]) + "'"); continue; }
        _G.tpl_by[$ _t.id] = _t;
        array_push(_G.tpl, _t);
    }
    quest_post_init();
    log_info("questgen", string(array_length(_G.tpl)) + " templates");
}

/// @function quest_gen_shutdown()
function quest_gen_shutdown() {
    if (!quest_gen_ready()) return;
    quest_post_shutdown();
    global.__qgen = undefined;
}

/// @function quest_gen_ready()
/// @returns {Bool}
function quest_gen_ready() { return variable_global_exists("__qgen") && global.__qgen != undefined; }

function quest_gen__stats_new() {
    return { posted: {}, taken: {}, completed: {}, failed: {}, expired: {}, cancelled: {}, unfunded: 0, faucet: 0, sink: 0,
             escrowed: 0, refunded: 0, paid: 0, fees: 0, topups: 0 };
}

/// The saved part (guild st.qg): fund, repeats, cooldowns, reposts, captives / criminals (dev-fed), warnings.
function quest_gen__state_new() {
    return { fund: 0, rep: {}, cool: {}, repost: {}, captives: [], criminals: [], purge: [], seq: 0 };
}

/// @function quest_gen_state()
/// @returns {Struct} guild st.qg (created when missing: old saves)
function quest_gen_state() {
    var _S = global.__guild.st;
    if (!is_struct(_S[$ "qg"])) _S.qg = quest_gen__state_new();
    return _S.qg;
}

/// @function quest_gen_settings()
/// @returns {Struct} quest_templates.json `settings` (read only)
function quest_gen_settings() { return global.__qgen.S; }

/// @function quest_gen_templates()
/// @returns {Array<Struct>} Templates in data order (read only)
function quest_gen_templates() { return global.__qgen.tpl; }

/// @function quest_gen_template(id)
/// @returns {Struct|Undefined}
function quest_gen_template(_id) { return global.__qgen.tpl_by[$ string(_id)]; }

function quest_gen__count(_bucket, _tid) { _bucket[$ _tid] = (_bucket[$ _tid] ?? 0) + 1; }

// =====================================================================================
// Pure maths (selftests call these with plain numbers)
// =====================================================================================

/// @function quest_gen_rank_for(level)
/// @description Pure: quest rank index from the target level (F <= 8, E <= 14, D <= 24, C <= 36, B <= 52, A <= 72, else S).
/// @returns {Real}
function quest_gen_rank_for(_lv) {
    var _L = data_get(quest_gen_settings(), "rank_levels", {});
    var _n = guild_rank_count();
    for (var _i = 0; _i < _n - 1; _i++) if (_lv <= (_L[$ guild_rank_id(_i)] ?? 0)) return _i;
    return _n - 1;
}

/// @function quest_gen_risk(target_level, baseline, group, hazards)
/// @description Pure: risk = target level - hall baseline + 2 log2(group) + hazards.
/// @returns {Real}
function quest_gen_risk(_lv, _base, _group, _hz) {
    return _lv - _base + 2 * log2(max(1, _group)) + _hz;
}

/// @function quest_gen_urgency(value, threshold, full, urgent)
/// @description Pure: 1.0 at the threshold rising to 1.5 at `full` (settings.urgency); urgent templates always 1.5.
/// @returns {Real}
function quest_gen_urgency(_v, _th, _full, _urgent) {
    var _u = data_get(quest_gen_settings(), "urgency", [1, 1.5]);
    if (_urgent) return _u[1];
    if (_full <= _th) return _u[0];
    return lerp(_u[0], _u[1], clamp((_v - _th) / (_full - _th), 0, 1));
}

/// @function quest_gen_crowns(rank_index, risk, urgency, reposts)
/// @description Pure: base(rank) x (1 + 0.1 x clamp(risk, 0, 10)) x urgency x (1 + min(0.5, 0.1 x reposts)), rounded.
/// @returns {Real}
function quest_gen_crowns(_rix, _risk, _urg, _reposts) {
    var _S = quest_gen_settings();
    var _base = data_get(data_get(_S, "base_crowns", {}), guild_rank_id(_rix), 40);
    var _r = 1 + data_get(_S, "risk_crowns_step", 0.1) * clamp(_risk, 0, data_get(_S, "risk_crowns_cap", 10));
    var _rp = 1 + min(data_get(_S, "repost_cap", 0.5), data_get(_S, "repost_step", 0.1) * max(0, _reposts));
    return round(_base * _r * _urg * _rp);
}

/// @function quest_gen_points_risk(risk)
/// @description Pure: the Step 56 points risk factor of a generated posting, clamp(1 + 0.05 x risk, 0.8, 1.5).
/// @returns {Real}
function quest_gen_points_risk(_risk) {
    var _P = data_get(quest_gen_settings(), "points_risk", {});
    return clamp(1 + data_get(_P, "per", 0.05) * _risk, data_get(_P, "min", 0.8), data_get(_P, "max", 1.5));
}

/// @function quest_gen_fund(treasury, reward)
/// @description Pure funding rule: the town must hold reward + 10 % fee. Underfunded: the reward is cut (down to 50 %) to what
///              the treasury holds; below that nothing is posted.
/// @returns {Struct} {ok, reward, fee, cut}
function quest_gen_fund(_tre, _reward) {
    var _S = quest_gen_settings();
    var _ff = data_get(_S, "fee_frac", 0.1);
    var _out = { ok: false, reward: 0, fee: 0, cut: false };
    if (_reward <= 0) return _out;
    var _need = _reward + ceil(_reward * _ff);
    if (_tre >= _need) { _out.ok = true; _out.reward = _reward; _out.fee = ceil(_reward * _ff); return _out; }
    var _can = floor(max(0, _tre) / (1 + _ff));
    while (_can > 0 && _can + ceil(_can * _ff) > _tre) _can -= 1;
    if (_can < ceil(_reward * data_get(_S, "underfund_min", 0.5))) return _out;
    _out.ok = true; _out.reward = _can; _out.fee = ceil(_can * _ff); _out.cut = true;
    return _out;
}

/// @function quest_gen_repeat_steps(entry, today)
/// @description Pure: consecutive-completion steps of a repeat key now (one step recovers per 7 days; nothing after 14).
/// @returns {Real}
function quest_gen_repeat_steps(_e, _today) {
    if (!is_struct(_e)) return 0;
    var _R = data_get(quest_gen_settings(), "repeat", {});
    var _gap = _today - _e.day;
    if (_gap > data_get(_R, "window_days", 14)) return 0;
    return max(0, _e.n - floor(_gap / max(1, data_get(_R, "recover_days", 7))));
}

/// @function quest_gen_repeat_mult(entry, today)
/// @description Pure: the pay multiplier of the next completion (x1.0, 0.7, 0.5, 0.35, floor 0.25).
/// @returns {Real}
function quest_gen_repeat_mult(_e, _today) {
    var _m = data_get(data_get(quest_gen_settings(), "repeat", {}), "mults", [1]);
    var _k = quest_gen_repeat_steps(_e, _today);
    return _m[min(_k, array_length(_m) - 1)];
}

/// @function quest_gen_repeat_after(entry, today)
/// @description Pure: the entry after one more completion today.
/// @returns {Struct} {n, day}
function quest_gen_repeat_after(_e, _today) {
    return { n: quest_gen_repeat_steps(_e, _today) + 1, day: _today };
}

/// @function quest_gen_deadline(template, day, urgency, ctx)
/// @description Pure: the last day of a posting. base: day + ceil(base_days x urgency); raid_eta: the day the raid arrives
///              + 1 (ctx.eta_min from now, ctx.now); season_end: the season's last day (ctx.season_end).
/// @returns {Real} Day index (the posting expires when this day begins)
function quest_gen_deadline(_t, _day, _urg, _ctx) {
    switch (data_get(_t, "deadline", "base")) {
        case "raid_eta": return ((_ctx.now + max(0, _ctx.eta_min)) div CLOCK_DAY) + 1 + 1;
        case "season_end": return max(_day + 1, _ctx.season_end + 1);
    }
    return _day + max(1, ceil(_t.base_days * _urg));
}

/// @function quest_gen_season_end(day)
/// @returns {Real} The last day index of the season `day` is in
function quest_gen_season_end(_day) { return (_day div CLOCK_SEASON_DAYS) * CLOCK_SEASON_DAYS + CLOCK_SEASON_DAYS - 1; }

/// @function quest_gen_baseline(hall)
/// @returns {Real} The midpoint of the hall's region level band
function quest_gen_baseline(_H) {
    if (!world_loaded()) return 1;
    var _r = world_region(world_region_at(_H.tx, _H.ty));
    return (_r == undefined) ? 1 : (data_get(_r, "lmin", 1) + data_get(_r, "lmax", 1)) / 2;
}

/// @function quest_gen_hazards(template, candidate, hall)
/// @description Night (a raid due at night, a Blood Moon target) +1, storm in the target's region +1, more than 150 tiles +1, boss +4.
/// @returns {Real}
function quest_gen_hazards(_t, _c, _H) {
    var _Z = data_get(quest_gen_settings(), "hazards", {});
    var _hz = 0;
    if (_c.night) _hz += data_get(_Z, "night", 1);
    if (world_loaded() && _c.x >= 0) {
        var _reg = world_region(world_region_at(_c.x, _c.y));
        if (_reg != undefined && weather_state_id(_reg.id) == WeatherState.STORM) _hz += data_get(_Z, "storm", 1);
    }
    if (_c.x >= 0 && point_distance(_H.tx, _H.ty, _c.x, _c.y) > data_get(_Z, "far_tiles", 150)) _hz += data_get(_Z, "far", 1);
    if (_c.boss || data_get(_t, "boss", false)) _hz += data_get(_Z, "boss", 4);
    return _hz;
}

// =====================================================================================
// Reading a posting
// =====================================================================================

/// @function quest_gen_is(posting)
/// @returns {Bool} A generated (Step 57) posting
function quest_gen_is(_P) { return (_P[$ "gen"] ?? "") != ""; }

/// @function quest_gen_pg(posting)
/// @description The posting's guild block: the quest def's for authored postings, else that block with the posting's rank,
///              risk factor, crowns, level and deadline (read only; built per call).
/// @returns {Struct}
function quest_gen_pg(_P) {
    var _d = quest_def(_P.q);
    if (_d == undefined) return undefined;
    if (!quest_gen_is(_P)) return _d.guild;
    var _g = util_struct_copy(_d.guild);
    _g.rank = _P.rank;
    _g.risk = quest_gen_points_risk(_P.risk);
    _g.crowns = _P.crowns;
    _g.level = max(1, floor(_P.lv));
    _g.level_max = max(1, floor(_P.lv));
    _g.deadline_days = max(1, _P.exp - _P.day);
    return _g;
}

/// @function quest_gen_repeat_key(template, posting_town, zone)
/// @returns {String}
function quest_gen_repeat_key(_t, _town, _zone) {
    return _t.id + "|" + ((_t.repeat_key == "zone" && _zone != "") ? _zone : _town);
}

/// @function quest_gen_posting_mult(posting)
/// @returns {Real} The repeat multiplier a completion would pay today (1 for authored postings)
function quest_gen_posting_mult(_P) {
    if (!quest_gen_is(_P)) return 1;
    return quest_gen_repeat_mult(quest_gen_state().rep[$ _P.rk], guild_today());
}

/// @function quest_gen_open_like(template_id, target_key)
/// @returns {Struct|Undefined} A live (open or taken) generated posting of this template and target, on any board
function quest_gen_open_like(_tid, _tgt) {
    var _B = global.__guild.st.boards;
    var _keys = variable_struct_get_names(_B);
    for (var _h = 0; _h < array_length(_keys); _h++) {
        var _L = _B[$ _keys[_h]].list;
        for (var _i = 0; _i < array_length(_L); _i++) {
            var _P = _L[_i];
            if ((_P.st == "open" || _P.st == "taken" || _P.st == "taken_by_npc") && (_P[$ "gen"] ?? "") == _tid && (_P[$ "tgt"] ?? "") == _tgt) return _P;
        }
    }
    return undefined;
}

// =====================================================================================
// The generator
// =====================================================================================

/// @function quest_gen_cap(hall)
/// @returns {Real} Generated postings this hall may hold (outpost 4, branch 8, HQ 14)
function quest_gen_cap(_H) { return data_get(data_get(quest_gen_settings(), "generated_cap", {}), _H.type, 0); }

function quest_gen__live_count(_B, _tid) {
    var _n = 0;
    for (var _i = 0; _i < array_length(_B.list); _i++) {
        var _P = _B.list[_i];
        if (_P.st != "open" && _P.st != "taken" && _P.st != "taken_by_npc") continue;
        if (_tid == "") { if (quest_gen_is(_P)) _n += 1; }
        else if ((_P[$ "gen"] ?? "") == _tid) _n += 1;
    }
    return _n;
}

/// @function quest_gen_fill(hall, board, day, [only_template])
/// @description Generates the day's postings for one hall from the signal snapshot: every template in data order, its
///              candidates strongest first, within the hall's cap, the template's max_open and cooldown, never two live
///              postings of one (template, target). Seeded by the Step 56 (hall, day) hash, never a shared stream.
///              Returns {made, report[]} (report rows feed `questgen`).
/// @returns {Struct}
function quest_gen_fill(_H, _B, _day, _only = "") {
    var _out = { made: 0, report: [] };
    if (!quest_gen_ready() || _H.type == "" || !_H.built) return _out;
    var _snap = quest_sig_snapshot();
    var _cap = quest_gen_cap(_H);
    var _r = rng_stream_create("quest_gen", rng_hash(guild_board_seed(_H.id, _day), (_only == "") ? 0 : rng_string_hash(_only), QGEN_SALT));
    var _Ts = quest_gen_templates();
    var _QS = quest_gen_state();
    for (var _t = 0; _t < array_length(_Ts); _t++) {
        var _T = _Ts[_t];
        if (_only != "" && _T.id != _only) continue;
        var _row = { tpl: _T.id, signal: _T.trigger.signal, value: 0, threshold: _T.trigger.threshold, result: "no signal" };
        array_push(_out.report, _row);
        var _cands = quest_sig_candidates(_T, _H, _snap);
        if (array_length(_cands) == 0) continue;
        _row.value = _cands[0].value;
        _row.result = "";
        for (var _c = 0; _c < array_length(_cands); _c++) {
            var _C = _cands[_c];
            if (quest_gen__live_count(_B, "") >= _cap) { _row.result = (_row.result == "") ? "hall full" : _row.result; break; }
            if (quest_gen__live_count(_B, _T.id) >= _T.max_open) { _row.result = (_row.result == "") ? "max open" : _row.result; break; }
            if (quest_gen_open_like(_T.id, _C.key) != undefined) { if (_row.result == "") _row.result = "already posted"; continue; }
            var _ck = _T.id + "|" + _C.town;
            if ((_QS.cool[$ _ck] ?? -1) > _day) { if (_row.result == "") _row.result = "cooldown"; continue; }
            var _P = quest_gen__make(_H, _B, _T, _C, _day, _r);
            if (_P == undefined) { if (_row.result == "") _row.result = "unfunded"; continue; }
            _out.made += 1;
            _row.result = "posted #" + string(_P.pid) + " (" + quest_gen_why_text(_P) + ")";
        }
        if (_row.result == "") _row.result = "no target";
    }
    return _out;
}

/// Turns one candidate into a posting: rank, risk, urgency, deadline, reward and funding. Undefined when unfunded.
function quest_gen__make(_H, _B, _T, _C, _day, _r) {
    var _G = global.__guild, _S = _G.st, _QS = quest_gen_state(), _Q = global.__qgen;
    var _now = clock_total();
    var _base = quest_gen_baseline(_H);
    var _hz = quest_gen_hazards(_T, _C, _H);
    var _risk = quest_gen_risk(_C.lv, _base, _C.group, _hz);
    var _rix = quest_gen_rank_for(_C.lv);
    var _urg = quest_gen_urgency(_C.value, _T.trigger.threshold, _T.trigger.full, data_get(_T, "urgent", false));
    var _exp = quest_gen_deadline(_T, _day, _urg, { now: _now, eta_min: _C.eta_min, season_end: quest_gen_season_end(_day) });
    var _rk = quest_gen_repeat_key(_T, _C.town, _C.zone);
    var _rpk = _T.id + "|" + _C.key;
    var _reposts = _QS.repost[$ _rpk] ?? 0;
    var _P = { pid: _S.next_pid, q: _T.quest, hall: _H.id, zone: _C.zone, dest: _C.dest, day: _day, exp: _exp, st: "open", inst: "",
               gen: _T.id, tgt: _C.key, town: _C.town, rank: guild_rank_id(_rix), risk: round(_risk * 10) / 10, urg: round(_urg * 100) / 100,
               lv: _C.lv, crowns: 0, esc: 0, fee: 0, wrap: false, rk: _rk, rp: _reposts, prm: util_struct_copy(_C.prm), why: { k: _C.why, a: util_struct_copy(_C.why_args) } };
    if (is_numeric(_P.prm[$ "count"])) {                          // the only draw: a little spread in kill counts, from the (hall, day) seed
        var _cn = data_get(_T, "count", {});
        _P.prm.count = clamp(_P.prm.count + rng_int(_r, -1, 1), data_get(_cn, "min", 1), max(data_get(_cn, "min", 1), data_get(_cn, "max", 1)));
    }
    if (data_get(_T, "funding", "town") == "request") {
        _P.wrap = true;
        _P.crowns = _C.reward;                                    // a wrapped Step 50 request keeps its own payer and reward
    } else {
        var _want = quest_gen_crowns(_rix, _risk, _urg, _reposts);
        var _Tw = town_get(_C.town);
        var _f = quest_gen_fund((_Tw == undefined) ? 0 : _Tw.treasury, _want);
        if (!_f.ok) {
            _Q.stats.unfunded += 1;
            if (!_Q.quiet) log_info("questgen", _T.id + " @ " + _H.id + ": " + _C.town + " cannot fund " + string(_want) + " crowns");
            return undefined;
        }
        _P.crowns = _f.reward;
        _P.fee = _f.fee;
        quest_post_escrow(_P, _Tw, _f.reward, _f.fee);
        if (data_get(_T, "urgent", false) && _T.id == "defend") quest_post_topup(_P);
    }
    _S.next_pid += 1;
    array_push(_B.list, _P);
    quest_gen__count(_Q.stats.posted, _T.id);
    _G.stats.posted += 1;
    guild__emit("guild_quest_posted", { pid: _P.pid, quest: _P.q, hall: _H.id, gen: _T.id, town: _C.town });
    return _P;
}

/// @function quest_gen_run_now(template_id, town_id)
/// @description Immediate generation (defend, escort): the hall that serves the town makes its postings of this template now.
/// @returns {Real} Postings made
function quest_gen_run_now(_tid, _town) {
    if (!quest_gen_ready() || !guild_ready()) return 0;
    var _H = quest_sig_hall_for_town(_town);
    if (_H == undefined) return 0;
    global.__qgen.snap_dirty = true;
    var _B = guild__board(_H.id);
    return quest_gen_fill(_H, _B, guild_today(), _tid).made;
}

/// @function quest_gen_why_text(posting)
/// @returns {String} Why the posting exists ("monster pressure 62 (needs 50)")
function quest_gen_why_text(_P) {
    var _w = _P[$ "why"];
    if (!is_struct(_w)) return "";
    return T("questgen.why." + _w.k, _w.a);
}

/// @function quest_gen_params(posting, out)
/// @description Adds a generated posting's quest params (pid, town_name, its own prm) to a Step 56 params struct.
/// @returns {Struct}
function quest_gen_params(_P, _out) {
    if (!quest_gen_is(_P)) return _out;
    _out.pid = _P.pid;
    var _T = town_get(_P.town);
    _out.town_name = (_T == undefined) ? _P.town : T(_T.name_key);
    var _p = _P.prm;
    var _n = variable_struct_get_names(_p);
    for (var _i = 0; _i < array_length(_n); _i++) _out[$ _n[_i]] = _p[$ _n[_i]];
    return _out;
}
