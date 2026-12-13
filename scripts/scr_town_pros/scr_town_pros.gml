// scr_town_pros (IDE folder Society) — Step 51: the real prosperity model. Replaces Step 43's preview-only points: every town
// gathers points once a day (Sim day hook, order 400, after the economy) from trade, food, safety, buildings, quests and timed
// modifiers; tiers change with hysteresis; taxes are a transfer from residents' purses to the treasury. Construction, repair
// and decline are in scr_town_build, guards and population in scr_town_guards, console and selftests in scr_town_pros_dev,
// the notice-board page in scr_town_pros_ui. No random draws: everything is a formula of the saved state.
// Docs: docs/systems/prosperity.md.

#macro PROS_OWNER "town_pros"
#macro PROS_RING 30
#macro PROS_N 5

/// Inputs, in the order of the arrays `ema` / `raw` and balance prosperity.weights.
enum ProsIn { TRADE, FOOD, SAFETY, BUILD, QUESTS }

/// @function town_pros_init()
/// @description Boot, after town_init, npc_init, town_life_init, econ_sim_init and chron_init (save module `prosperity`).
function town_pros_init() {
    var _w = data_bal("prosperity.weights", {});
    global.__pros = {
        towns: {},
        weights: [data_get(_w, "trade", 3.0), data_get(_w, "food", 2.5), data_get(_w, "safety", 2.0), data_get(_w, "build", 1.5), data_get(_w, "quests", 1.0)],
        max_up: data_bal("prosperity.max_up", 6), max_down: data_bal("prosperity.max_down", 8),
        cap_up: data_bal("prosperity.mod_cap.up", 25), cap_down: data_bal("prosperity.mod_cap.down", 40),
        ema_days: max(1, data_bal("prosperity.ema_days", 7)),
        hys_min: data_bal("prosperity.hysteresis.min", 30), hys_frac: data_bal("prosperity.hysteresis.frac", 0.10),
        min_days: data_bal("prosperity.min_days_between_tiers", 7),
        deaths_w: data_bal("prosperity.deaths_weight", 0.15), trade_mid: data_bal("prosperity.trade_mid", 50),
        food_days: max(1, data_bal("prosperity.food_target_days", 8)),
        inc_days: data_bal("prosperity.incident_days", 14), inc_full: max(1, data_bal("prosperity.incident_full", 4)),
        q_days: data_bal("prosperity.quest_days", 7), q_full: max(1, data_bal("prosperity.quest_full", 3)),
        tax_rate: data_bal("prosperity.tax_rate", 0.08), levy_rate: data_bal("prosperity.levy.rate", 0.25),
        levy_days: data_bal("prosperity.levy.floor_days", 10),
        remit: data_bal("prosperity.empire_remit", 0.10), remit_days: max(1, data_bal("prosperity.remit_days", 30)),
        keep_days: data_bal("prosperity.remit_keep_days", 30),
        donate_pts: data_bal("prosperity.donate.pts_per_100", 2), donate_cap: data_bal("prosperity.donate.daily_cap", 20),
        donate_soft: data_bal("prosperity.donate.soft", 10), donate_mult: data_bal("prosperity.donate.soft_mult", 0.5),
        slice: max(1, data_bal("prosperity.slice_towns", 4)),
        // run totals for simrun and the overlay
        tier_changes: 0, ups: 0, downs: 0, town_days: 0, guard_ok: 0, last_ms: 0, max_ms: 0, treasury_neg: 0, taxed: 0
    };
    save_register("prosperity", 1, town_pros__save, town_pros__load, undefined, 150, ["towns", "npcs", "town_life"]);
    sim_hook_register("town_pros", "day", 400, town_pros__day_hook);
    evt_on("econ_day_summary", PROS_OWNER, town_pros__on_summary);
    evt_on("econ_request_fulfilled", PROS_OWNER, town_pros__on_filled);
    evt_on("npc_died", PROS_OWNER, town_pros__on_died);
    evt_on("quest_completed", PROS_OWNER, town_pros__on_quest);
    evt_on("town_collapsing", PROS_OWNER, town_pros__on_collapse);
    sim_metric_register("prosperity tier changes", function() { return global.__pros.tier_changes; });
    sim_metric_register("prosperity towns grown", function() { return global.__pros.ups; });
    sim_metric_register("prosperity towns declined", function() { return global.__pros.downs; });
    sim_metric_register("guards in range % of town-days", town_pros__metric_guards);
    sim_metric_register("towns in decline", town_pros__metric_decline);
    sim_metric_register("construction sites open", town_build_metric_sites);
    sim_metric_register("treasury below zero (town-days)", function() { return global.__pros.treasury_neg; });
    town_build_init();
    town_guard_init();
    town_forest_init();
    town_mine_init();
    town_farm_init();
}

/// @function town_pros_shutdown()
function town_pros_shutdown() {
    if (!variable_global_exists("__pros")) return;
    evt_off_owner(PROS_OWNER);
    town_forest_shutdown();
    town_mine_shutdown();
}

/// @function town_pros_reset()
/// @description New game or load: every town starts from nothing (its saved state follows).
function town_pros_reset() {
    if (!variable_global_exists("__pros")) return;
    var _G = global.__pros;
    _G.towns = {};
    _G.tier_changes = 0; _G.ups = 0; _G.downs = 0; _G.town_days = 0; _G.guard_ok = 0; _G.treasury_neg = 0; _G.taxed = 0;
}

function town_pros__new() {
    return {
        init: false, ema: [0, 0, 0, 0, 0], raw: [0, 0, 0, 0, 0], org: 0, tot: 0, ring: array_create(PROS_RING, 0), rh: 0, rn: 0,
        mods: [], last_tier: -999, viol: [], quests: [], filled: [], trade_v: 0, wage_v: 0, income: 0, spend: 0, taxed_day: 0,
        chron_day: -1, queue: [], dmg: {}, declining: false, dmg_day: -999, unpaid: {}, don_day: -1, don_pts: 0, closed: [],
        guards: 0, g_lo: 0, g_hi: 0, g_tgt: 0, days: 0, famine: false, captain: "", remit_day: -999, stall: "", gear_tier: 0,
        col: 0, last_day: -1
    };
}

/// @function town_pros_state(town_id)
/// @returns {Struct} The saved prosperity state of a town (created on first use)
function town_pros_state(_id) {
    var _G = global.__pros;
    var _S = _G.towns[$ _id];
    if (_S == undefined) { _S = town_pros__new(); _G.towns[$ _id] = _S; }
    return _S;
}

// =====================================================================================
// Pure rules
// =====================================================================================

/// @function town_pros_next_tier(tier, points, days_since_change, max_tier)
/// @description The hysteresis rule: up at the next tier's minimum, down only below the current minimum minus
///              max(30, 10 %), never twice within `min_days_between_tiers`. One tier per change. Pure.
/// @returns {Real} The tier after this check
function town_pros_next_tier(_tier, _pts, _since, _max_tier) {
    var _G = global.__pros;
    if (_since < _G.min_days) return _tier;
    if (_tier < _max_tier) {
        var _up = town_tier_row(_tier + 1);
        if (_up != undefined && _pts >= _up.points) return _tier + 1;
    }
    if (_tier > 1) {
        var _r = town_tier_row(_tier);
        if (_r != undefined && _pts < _r.points - max(_G.hys_min, _G.hys_frac * _r.points)) return _tier - 1;
    }
    return _tier;
}

/// @function town_pros_points_cap(town)
/// @returns {Real} The most points a town can hold: the top of its highest tier
function town_pros_points_cap(_T) {
    var _r = town_tier_row(_T.max_tier);
    return (_r == undefined) ? 0 : _r.band_max;
}

/// @function town_pros_clamp_delta(organic, modifiers, max_up, max_down, cap_up, cap_down)
/// @description Organic part clamped to max_up / max_down, then the modifiers added and the total clamped. Pure.
/// @returns {Struct} {org, tot}
function town_pros_clamp_delta(_org, _mods, _mu, _md, _cu, _cd) {
    var _o = clamp(_org, -_md, _mu);
    return { org: _o, tot: clamp(_o + _mods, -_cd, _cu) };
}

/// @function town_pros_ema_step(ema, value, days)
/// @returns {Real} One step of an exponential average with a span of `days`
function town_pros_ema_step(_ema, _v, _days) {
    return _ema + (_v - _ema) * 2 / (max(1, _days) + 1);
}

// =====================================================================================
// Timed modifiers
// =====================================================================================

/// @function town_mod_add(town_id, tag, amount, days, [decay])
/// @description A timed modifier: `amount` points in total, spread over `days` game days. decay 0 = even; decay 1 = the daily
///              rate falls linearly to nothing by the last day (the sum is still `amount`). Steps 48 and 52-55 call this.
/// @param {String} _town Town id
/// @param {String} _tag Source tag ("raid", "fire", "donation", "boom"...)
/// @param {Real} _amt Total points (negative = a loss)
/// @param {Real} _days Length in game days (>= 1)
/// @param {Real} _decay 0..1
/// @returns {Struct|Undefined} The modifier, undefined for an unknown town
function town_mod_add(_town, _tag, _amt, _days, _decay = 0) {
    if (town_get(_town) == undefined) return undefined;
    var _S = town_pros_state(_town);
    var _d = max(1, floor(_days));
    var _k = clamp(_decay, 0, 1);
    var _w = _d - _k * (_d - 1) / 2;
    var _m = { tag: string(_tag), amt: _amt, days: _d, left: _d, k: _k, r0: _amt / max(0.0001, _w) };
    array_push(_S.mods, _m);
    return _m;
}

/// @function town_mod_rate(modifier)
/// @returns {Real} Points this modifier adds today
function town_mod_rate(_m) {
    var _i = _m.days - _m.left;
    return _m.r0 * (1 - _m.k * _i / max(1, _m.days));
}

/// @function town_mod_list(town_id)
/// @returns {Array} The live modifiers (shared: read only)
function town_mod_list(_town) {
    return town_pros_state(_town).mods;
}

/// Sum of today's rates; then every modifier moves one day on and finished ones go.
function town_pros__mods_day(_S) {
    var _sum = 0;
    for (var _i = array_length(_S.mods) - 1; _i >= 0; _i--) {
        var _m = _S.mods[_i];
        _sum += town_mod_rate(_m);
        _m.left -= 1;
        if (_m.left <= 0) array_delete(_S.mods, _i, 1);
    }
    return _sum;
}

// =====================================================================================
// Inputs (each -1 .. +1)
// =====================================================================================

/// @function town_pros_food_days(town)
/// @returns {Real} Days of food in the stockpile for the living residents (grain counts half), -1 when no economy yet
function town_pros_food_days(_T) {
    if (econ_town(_T.id) == undefined) return -1;
    var _s = econ_stock(_T.id, "food") + econ_stock(_T.id, "meat") + econ_stock(_T.id, "fish") + 0.5 * econ_stock(_T.id, "grain");
    return _s / max(1, npc_population(_T.id));
}

/// @function town_pros_input_food(food_days)
/// @description 0 days of food = -1, the target = +1; under one day is a famine (-1). Pure.
/// @returns {Real}
function town_pros_input_food(_days) {
    if (_days < 0) return 0;
    if (_days < 1) return -1;
    return clamp(2 * _days / global.__pros.food_days - 1, -1, 1);
}

/// @function town_pros_input_safety(coverage, incidents)
/// @description Half guard coverage (on-duty guards / posts), half violent incidents in the last 14 days. Pure.
/// @returns {Real}
function town_pros_input_safety(_cov, _inc) {
    var _G = global.__pros;
    var _a = 2 * min(1, max(0, _cov)) - 1;
    var _b = 1 - 2 * min(1, _inc / _G.inc_full);
    return 0.5 * _a + 0.5 * _b;
}

/// @function town_pros_input_build(built_fraction)
/// @description Share of the tier's plots standing (damaged and building plots count half): 75 % = 0, full = +1. Pure.
/// @returns {Real}
function town_pros_input_build(_f) {
    return clamp(4 * (_f - 0.75), -1, 1);
}

/// Counts the entries of a list of days that are within `span` days of `day`; older ones are dropped.
function town_pros__recent(_list, _day, _span) {
    for (var _i = array_length(_list) - 1; _i >= 0; _i--) if (_day - _list[_i] >= _span) array_delete(_list, _i, 1);
    return array_length(_list);
}

/// Raw inputs of today into S.raw.
function town_pros__inputs(_T, _S, _day) {
    var _G = global.__pros;
    var _row = town_tier_row(_T.tier);
    _S.raw[ProsIn.TRADE] = clamp((econ_trade_score(_T.id) - _G.trade_mid) / max(1, _G.trade_mid), -1, 1);
    _S.raw[ProsIn.FOOD] = town_pros_input_food(town_pros_food_days(_T));
    var _gl = town_guard_list(_T);
    var _posts = (_row == undefined) ? 1 : max(1, _row.guard_posts);
    _S.raw[ProsIn.SAFETY] = town_pros_input_safety(array_length(_gl) / _posts, town_pros__recent(_S.viol, _day, _G.inc_days));
    _S.raw[ProsIn.BUILD] = town_pros_input_build(town_build_fraction(_T));
    var _q = town_pros__recent(_S.quests, _day, _G.q_days) + town_pros__recent(_S.filled, _day, _G.q_days);
    _S.raw[ProsIn.QUESTS] = clamp(_q / _G.q_full, 0, 1);
}

// =====================================================================================
// The day
// =====================================================================================

/// One call per slice of towns (the Sim hook keeps `i` between calls).
function town_pros__day_hook(_now, _state) {
    var _G = global.__pros;
    if (!global.__npc.generated) return true;
    var _ids = town_ids();
    var _t0 = get_timer();
    var _i = _state[$ "i"] ?? 0;
    var _n = 0;
    while (_i < array_length(_ids) && _n < _G.slice) {
        var _T = town_get(_ids[_i]);
        if (_T != undefined) town_pros_update(_T, _now);
        _i += 1;
        _n += 1;
    }
    _state.i = _i;
    _G.last_ms += (get_timer() - _t0) / 1000;
    if (_i < array_length(_ids)) return false;
    _G.max_ms = max(_G.max_ms, _G.last_ms);
    _G.last_ms = 0;
    return true;
}

/// @function town_pros_update(town, now_minute)
/// @description One town's day (the hook calls it in id order; tests and `town tick` call it alone). Once per game day.
function town_pros_update(_T, _now) {
    var _G = global.__pros;
    var _S = town_pros_state(_T.id);
    var _day = _now div CLOCK_DAY;
    if (_S.last_day >= _day) return;
    _S.last_day = _day;
    town_pros__inputs(_T, _S, _day);
    var _a = 2 / (_G.ema_days + 1);
    for (var _k = 0; _k < PROS_N; _k++) _S.ema[_k] = _S.init ? _S.ema[_k] + (_S.raw[_k] - _S.ema[_k]) * _a : _S.raw[_k];
    _S.init = true;
    var _org = 0;
    for (var _j = 0; _j < PROS_N; _j++) _org += _G.weights[_j] * _S.ema[_j];
    var _mods = town_pros__mods_day(_S) - _G.deaths_w * town_prosperity_penalty(_T.id, _now);
    var _d = town_pros_clamp_delta(_org, _mods, _G.max_up, _G.max_down, _G.cap_up, _G.cap_down);
    _S.org = _d.org;
    _S.tot = _d.tot;
    _T.points = clamp(_T.points + _d.tot, 0, town_pros_points_cap(_T));
    _S.ring[_S.rh] = _d.tot;
    _S.rh = (_S.rh + 1) mod PROS_RING;
    _S.rn = min(PROS_RING, _S.rn + 1);
    _S.days += 1;
    town_pros__tax_day(_T, _S, _day);
    var _to = town_pros_next_tier(_T.tier, _T.points, _day - _S.last_tier, _T.max_tier);
    if (_to != _T.tier) town_pros__change_tier(_T, _S, _to, _day);
    town_build_day(_T, _S, _day);
    town_guard_day(_T, _S, _day, _now);
    town_pop_day(_T, _S, _day, _now);
    town_pros__chronicle(_T, _S, _day);
    _G.town_days += 1;
    var _gl = array_length(town_guard_list(_T));
    if (_gl >= _S.g_lo && _gl <= _S.g_hi + 2) _G.guard_ok += 1;
    if (_T.treasury < 0) _G.treasury_neg += 1;
    var _p = evt_scratch();
    _p.town_id = _T.id; _p.points = _T.points; _p.trend = town_pros_trend(_T.id);
    evt_emit("town_prosperity_changed", _p);
}

/// @function town_pros_trend(town_id, [days])
/// @returns {Real} Mean daily change over the last `days` (7) days
function town_pros_trend(_id, _days = 7) {
    var _S = town_pros_state(_id);
    var _n = min(_days, _S.rn);
    if (_n <= 0) return 0;
    var _s = 0;
    for (var _i = 1; _i <= _n; _i++) _s += _S.ring[((_S.rh - _i) mod PROS_RING + PROS_RING) mod PROS_RING];
    return _s / _n;
}

function town_pros__change_tier(_T, _S, _to, _day) {
    var _G = global.__pros;
    var _from = _T.tier;
    _S.last_tier = _day;
    _G.tier_changes += 1;
    if (_to > _from) _G.ups += 1; else _G.downs += 1;
    town_apply_tier(_T, _to, _to > _from);
    if (_to > _from) town_guard_issue_gear(_T, _S);
    var _row = town_tier_row(_to);
    town_pros__chron(_T, _S, _day, (_to > _from) ? "chron.town.tier_up" : "chron.town.tier_down", [T(_T.name_key), (_row == undefined) ? "" : T("pros.tier." + _row.name)], 0.7);
}

/// One Chronicle line per town per day at most.
function town_pros__chron(_T, _S, _day, _key, _args, _sig) {
    if (_S.chron_day == _day) return;
    _S.chron_day = _day;
    npc_death_chron(_T.id, "town", _key, _args, _sig);
}

function town_pros__chronicle(_T, _S, _day) {
    var _f = _S.raw[ProsIn.FOOD] <= -1 && _S.ema[ProsIn.FOOD] < -0.6;
    if (_f && !_S.famine) town_pros__chron(_T, _S, _day, "chron.town.famine", [T(_T.name_key)], 0.6);
    _S.famine = _f;
}

// =====================================================================================
// Taxes (a transfer: residents' purses -> treasury)
// =====================================================================================

/// @function town_pros_note_wage(npc_record, paid, due)
/// @description Step 46's daily wage reports here: the wage bill (the tax base) and a guard's unpaid days.
function town_pros_note_wage(_n, _paid, _due) {
    if (!variable_global_exists("__pros")) return;
    var _S = town_pros_state(_n.town);
    _S.wage_v += _paid;
    var _J = global.__npc.job_by[$ _n.job];
    if (_J == undefined || !_J.guard) return;
    var _k = string(_n.npc_id);
    if (_paid < _due) _S.unpaid[$ _k] = (_S.unpaid[$ _k] ?? 0) + 1;
    else variable_struct_remove(_S.unpaid, _k);
}

/// @function town_pros_tax_due(wages, trade_value, rate)
/// @returns {Real} Income tax of a day. Pure.
function town_pros_tax_due(_wages, _trade, _rate) {
    return floor(max(0, _rate) * (max(0, _wages) + max(0, _trade)));
}

/// Daily: income tax (8 % of wages + trade value) and the purse levy, both taken from living residents' purses in list order,
/// each paying at most what they hold; Empire towns remit to the capital every `remit_days`.
function town_pros__tax_day(_T, _S, _day) {
    var _G = global.__pros;
    var _L = npc_town_list(_T.id);
    var _res = [];
    for (var _i = 0; _i < array_length(_L); _i++) if (!_L[_i].dead) array_push(_res, _L[_i]);
    var _due = town_pros_tax_due(_S.wage_v, _S.trade_v, _G.tax_rate);
    var _head = (array_length(_res) > 0) ? _due / array_length(_res) : 0;
    var _got = 0;
    for (var _r = 0; _r < array_length(_res); _r++) {
        var _n = _res[_r];
        var _J = global.__npc.job_by[$ _n.job];
        var _floor = ((_J == undefined) ? 3 : _J.wage_per_day) * _G.levy_days;
        var _pay = min(_n.gold, floor(_head + _G.levy_rate * max(0, _n.gold - _floor)));
        if (_pay <= 0) continue;
        _n.gold -= _pay;
        _got += _pay;
    }
    _T.treasury += _got;
    _G.taxed += _got;
    _S.taxed_day = _got;
    _S.income = town_pros_ema_step(_S.income, _got, _G.ema_days);
    _S.spend = town_pros_ema_step(_S.spend, _S.wage_v, _G.ema_days);
    _S.wage_v = 0;
    _S.trade_v = 0;
    if (_T.faction == "holy_empire" && _day - _S.remit_day >= _G.remit_days) {
        _S.remit_day = _day;
        var _keep = _G.keep_days * _S.spend;
        var _out = min(max(0, _T.treasury), floor(_G.remit * max(0, _T.treasury - _keep)));
        if (_out > 0) { _T.treasury -= _out; econ_ledger_post("sink", "remit", _out); }
    }
}

// =====================================================================================
// Donations
// =====================================================================================

/// @function town_pros_donate_points(already_today, crowns)
/// @description Points a donation earns: pts_per_100 per 100 crowns, half rate once the day's points pass `soft`, stopping at
///              the daily cap. Pure.
/// @returns {Real}
function town_pros_donate_points(_today, _crowns) {
    var _G = global.__pros;
    var _pts = 0;
    var _blocks = floor(_crowns / 100);
    for (var _i = 0; _i < _blocks; _i++) {
        var _p = _G.donate_pts * ((_today + _pts >= _G.donate_soft) ? _G.donate_mult : 1);
        if (_today + _pts + _p > _G.donate_cap) _p = max(0, _G.donate_cap - _today - _pts);
        _pts += _p;
    }
    return _pts;
}

/// @function town_pros_donate(town_id, crowns)
/// @description The hero gives crowns to the town: they go to the treasury, the points to the town (one modifier day).
/// @returns {Real} Points earned, -1 when the hero cannot pay, 0 when the day's cap is reached
function town_pros_donate(_town, _crowns) {
    var _T = town_get(_town);
    if (_T == undefined || _crowns < 100 || !econ_can_afford(_crowns)) return -1;
    var _S = town_pros_state(_town);
    var _day = clock_day_index();
    if (_S.don_day != _day) { _S.don_day = _day; _S.don_pts = 0; }
    var _p = town_pros_donate_points(_S.don_pts, _crowns);
    if (_p <= 0) return 0;
    var _n = floor(_crowns / 100) * 100;
    econ_spend(_n, "donation");
    _T.treasury += _n;
    _S.don_pts += _p;
    _T.points = clamp(_T.points + _p, 0, town_pros_points_cap(_T));
    town_log(_T, "donation " + string(_n));
    return _p;
}

// =====================================================================================
// Events
// =====================================================================================

function town_pros__on_summary(_pl) {
    var _S = town_pros_state(_pl.town_id);
    _S.trade_v += data_get(_pl, "trade_value", 0);
}

function town_pros__on_filled(_pl) {
    if (!_pl.done) return;
    array_push(town_pros_state(_pl.town_id).filled, clock_day_index());
}

/// @function town_pros_incident_add(town_id, n)
/// @description Step 57: n incidents today (an unanswered guild posting) count against the town's safety input.
function town_pros_incident_add(_town, _n) {
    if (town_get(_town) == undefined) return;
    var _S = town_pros_state(_town);
    var _d = clock_total() div CLOCK_DAY;
    repeat (max(0, floor(_n))) array_push(_S.viol, _d);
}

function town_pros__on_died(_pl) {
    if (town_get(_pl.town_id) == undefined) return;
    array_push(town_pros_state(_pl.town_id).viol, clock_total() div CLOCK_DAY);
}

function town_pros__on_quest(_pl) {
    var _a = actor_player();
    if (_a == undefined) return;
    var _T = town_at(floor(_a.pos_x / TILE), floor(_a.pos_y / TILE));
    if (_T == undefined) return;
    array_push(town_pros_state(_T.id).quests, clock_total() div CLOCK_DAY);
}

function town_pros__on_collapse(_pl) {
    var _T = town_get(_pl.town_id);
    if (_T != undefined) town_mod_add(_pl.town_id, "collapse", -60, 10, 0.5);
}

// =====================================================================================
// Reading a town (console `town info`, the notice-board page and the tests share this)
// =====================================================================================

/// @function town_pros_info(town_id)
/// @returns {Struct|Undefined} {tier, tier_name, points, next, prev, progress, trend, arrow, inputs [{id, value, weight, part}],
///          strengths [ids], weaknesses [ids], pop, pop_target, guards, g_lo, g_hi, posts, treasury, requests, income, mods,
///          sites, declining, stall}
function town_pros_info(_id) {
    var _T = town_get(_id);
    if (_T == undefined) return undefined;
    var _G = global.__pros;
    var _S = town_pros_state(_id);
    var _row = town_tier_row(_T.tier);
    var _next = (_T.tier < _T.max_tier) ? town_tier_row(_T.tier + 1) : undefined;
    var _lo = (_row == undefined) ? 0 : _row.points;
    var _hi = (_next == undefined) ? ((_row == undefined) ? 1 : _row.band_max) : _next.points;
    var _ids = ["trade", "food", "safety", "build", "quests"];
    var _inp = [];
    for (var _i = 0; _i < PROS_N; _i++) array_push(_inp, { id: _ids[_i], value: _S.ema[_i], weight: _G.weights[_i], part: _G.weights[_i] * _S.ema[_i] });
    var _ord = [0, 1, 2, 3, 4];
    for (var _a = 0; _a < 5; _a++) {
        for (var _b = _a + 1; _b < 5; _b++) if (_inp[_ord[_b]].part > _inp[_ord[_a]].part) { var _x = _ord[_a]; _ord[_a] = _ord[_b]; _ord[_b] = _x; }
    }
    var _str = [], _weak = [];
    for (var _s = 0; _s < 3; _s++) {
        array_push(_str, _inp[_ord[_s]].id);
        array_push(_weak, _inp[_ord[4 - _s]].id);
    }
    var _tr = town_pros_trend(_id);
    return { tier: _T.tier, tier_name: (_row == undefined) ? "" : _row.name, points: _T.points, next: _hi, prev: _lo,
        progress: clamp((_T.points - _lo) / max(1, _hi - _lo), 0, 1), trend: _tr, arrow: (_tr > 0.5) ? "up" : ((_tr < -0.5) ? "down" : "flat"),
        inputs: _inp, strengths: _str, weaknesses: _weak, pop: npc_population(_id), pop_target: npc_pop_target(_T),
        guards: array_length(town_guard_list(_T)), g_lo: _S.g_lo, g_hi: _S.g_hi, posts: (_row == undefined) ? 0 : _row.guard_posts,
        treasury: _T.treasury, requests: array_length(econ_requests(_id)), income: _S.income, mods: array_length(_S.mods),
        sites: array_length(_S.queue), declining: _S.declining, stall: _S.stall };
}

// =====================================================================================
// Metrics
// =====================================================================================

function town_pros__metric_guards() {
    var _G = global.__pros;
    return round(1000 * _G.guard_ok / max(1, _G.town_days)) / 10;
}

function town_pros__metric_decline() {
    var _n = 0;
    var _ids = town_ids();
    for (var _i = 0; _i < array_length(_ids); _i++) if (town_pros_state(_ids[_i]).declining) _n += 1;
    return _n;
}

// =====================================================================================
// Save module `prosperity` v1
// =====================================================================================

/// @function town_pros_export()
/// @returns {Struct} A copy of the saved state
function town_pros_export() {
    var _G = global.__pros;
    var _out = {};
    var _ids = variable_struct_get_names(_G.towns);
    array_sort(_ids, true);
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _S = _G.towns[$ _ids[_i]];
        _out[$ _ids[_i]] = util_deep_copy({ init: _S.init, ema: _S.ema, org: _S.org, tot: _S.tot, ring: _S.ring, rh: _S.rh, rn: _S.rn, mods: _S.mods,
            last_tier: _S.last_tier, viol: _S.viol, quests: _S.quests, filled: _S.filled, income: _S.income, spend: _S.spend,
            trade_v: _S.trade_v, wage_v: _S.wage_v, chron_day: _S.chron_day, queue: _S.queue, dmg: _S.dmg, declining: _S.declining,
            dmg_day: _S.dmg_day, unpaid: _S.unpaid, don_day: _S.don_day, don_pts: _S.don_pts, famine: _S.famine, remit_day: _S.remit_day,
            gear_tier: _S.gear_tier, last_day: _S.last_day, days: _S.days, captain: _S.captain, closed: _S.closed, stall: _S.stall,
            g_lo: _S.g_lo, g_hi: _S.g_hi, g_tgt: _S.g_tgt, guards: _S.guards, raw: _S.raw, taxed_day: _S.taxed_day,
            np: array_length(town_get(_ids[_i]).plots) });      // np: plot count of the plan the queue and damage indices belong to
    }
    return { format: 1, towns: _out, tier_changes: _G.tier_changes, ups: _G.ups, downs: _G.downs };
}

function town_pros__save() { return town_pros_export(); }

/// @function town_pros_import(data)
/// @description undefined = new game. Unknown towns are ignored, missing fields take their defaults.
function town_pros_import(_d) {
    town_pros_reset();
    if (!is_struct(_d)) return;
    var _G = global.__pros;
    _G.tier_changes = data_get(_d, "tier_changes", 0);
    _G.ups = data_get(_d, "ups", 0);
    _G.downs = data_get(_d, "downs", 0);
    var _tw = data_get(_d, "towns", {});
    var _ids = variable_struct_get_names(_tw);
    for (var _i = 0; _i < array_length(_ids); _i++) {
        if (town_get(_ids[_i]) == undefined) continue;
        var _S = town_pros_state(_ids[_i]);
        var _s = _tw[$ _ids[_i]];
        var _keys = variable_struct_get_names(_s);
        for (var _k = 0; _k < array_length(_keys); _k++) {
            if (!variable_struct_exists(_S, _keys[_k])) continue;
            _S[$ _keys[_k]] = util_deep_copy(_s[$ _keys[_k]]);
        }
        if (array_length(_S.ring) != PROS_RING) { _S.ring = array_create(PROS_RING, 0); _S.rh = 0; _S.rn = 0; }
        // the plan changed since the save (plots added or moved: Step 51b lumberyards): plot indices no longer mean the same plot
        if (data_get(_s, "np", -1) != array_length(town_get(_ids[_i]).plots)) {
            _S.queue = [];
            _S.dmg = {};
            _S.declining = false;
            log_once("pros.plan." + _ids[_i], LogLevel.WARN, "town", "prosperity: the plan of '" + _ids[_i] + "' changed since the save, construction queue and damage dropped");
        }
    }
}

function town_pros__load(_d, _bufs) {
    town_pros_import(_d);
}
