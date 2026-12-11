// scr_law (IDE folder Society) — Step 52: the law of the world. State and rules of standings (per faction), reputation,
// notoriety (per town), Infamy (global), the save module `law` and the daily hook. The crime pipeline is in scr_law_crime
// (witnesses, reports, bounty, couriers), guards / arrest / jail in scr_law_guard, console and selftests in scr_law_dev.
// Public prefixes: `rep_` (standings, town reputation, notoriety, Infamy) and `crime_` (crimes, bounty, heat, guards, jail).
// Internal helpers are `crime__*`. No random draws: every roll is a hash of (id, minute), so a saved game and a live one agree.
// Docs: docs/systems/law.md. Schemas: docs/schemas/crimes.md, law.md, factions.md.

#macro CRIME_OWNER "law"
#macro CRIME_SALT 5252
#macro CRIME_DAY 1440            // game minutes in a day (CLOCK_DAY)

/// Guard stage of a town (also the town alert level 0-3).
enum CrimeStage { NONE, WARN, ARREST, ATTACK }

/// @function crime_init()
/// @description Boot, after mem_init and town_pros_init (save module `law`, Sim hook order 500, listeners, relation hook).
function crime_init() {
    var _cr = data_load_json("data/crimes.json");
    var _lw = data_load_json("data/law.json");
    var _rd = data_bal("law.report_delay_min", [10, 60]);
    var _cd = data_bal("law.bounty.courier_days", [3, 6]);
    var _G = {
        crimes: {}, crime_list: [], cultures: {}, restricted: {}, jail_plots: [],
        bands: data_bal("law.bands", {}), start: data_bal("law.start", {}),
        matrix: {}, mons: data_bal("law.monsters", -100),
        rep_sev: data_bal("law.rep_per_severity", 1), deed_decay: data_bal("law.rep_deed_decay", 0.5), deed_cap: data_bal("law.rep_deed_cap", 60),
        nt_sev: data_bal("law.notoriety.per_severity", 2), nt_decay: data_bal("law.notoriety.decay_day", 0.5), nt_crack: data_bal("law.notoriety.crackdown", 70),
        inf_max: data_bal("law.infamy.max", 1000), inf_decay: data_bal("law.infamy.decay_day", 0.5), inf_tiers: data_bal("law.infamy.tiers", [100, 300, 600, 1000]),
        sight_day: data_bal("law.sight_day", 12), sight_night: data_bal("law.sight_night", 7),
        night_from: data_bal("law.night_from", 21), night_to: data_bal("law.night_to", 5), wit_cap: floor(data_bal("law.witness_cap", 32)),
        rd_min: _rd[0], rd_max: _rd[1],
        heat_sev: data_bal("law.heat.per_severity", 8), heat_max: data_bal("law.heat.max", 100), heat_decay: data_bal("law.heat.decay_day", 3),
        heat_out: data_bal("law.heat.decay_outside", 6), heat_act: data_bal("law.heat.act_at", 25),
        b_decay: data_bal("law.bounty.decay", 0.015), b_decay_heat: data_bal("law.bounty.decay_below_heat", 25),
        emp_at: data_bal("law.bounty.empire_at", 500), cour_lo: _cd[0], cour_hi: _cd[1],
        warn_s: data_bal("law.escalate.warn_s", 8), arrest_s: data_bal("law.escalate.arrest_s", 6), atk_bounty: data_bal("law.escalate.attack_bounty", 400),
        knock_limit: data_bal("law.escalate.knock_limit", 1000), arrest_px: data_bal("law.escalate.arrest_tiles", 10) * TILE,
        j_min: data_bal("law.jail.days_min", 1), j_max: data_bal("law.jail.days_max", 7), j_per: max(1, data_bal("law.jail.per_days", 100)),
        j_esc_heat: data_bal("law.jail.escape_heat", 30), j_esc_bounty: data_bal("law.jail.escape_bounty", 100), j_fine_rep: data_bal("law.jail.fine_commoners", -5),
        every: max(1, round(60 / max(1, data_bal("law.step_hz", 10)))),
        // saved state
        stand: {}, deeds: {}, notor: {}, infamy: 0, towns: {}, tlist: [], reports: [], couriers: [], filed: {}, next_cid: 1,
        jail: { active: false, town: "", ends: 0, bounty: 0, minutes: 0 }, evidence: {}, hunters: [],
        // transient
        frame: 0, hero_town: "", hit_at: {}, arrest_town: "", scratch: array_create(96, undefined), arrest_open: false, caution: undefined, caution_days: data_bal("law.caution.days", 7), stats: { committed: 0, witnessed: 0, filed: 0, dropped: 0, arrests: 0, jailed: 0, ms_max: 0 }
    };
    global.__crime = _G;
    var _rows = is_struct(_cr) ? data_get(_cr, "rows", []) : [];
    if (array_length(_rows) == 0) log_error("law", "data/crimes.json is missing or empty");
    for (var _i = 0; _i < array_length(_rows); _i++) { _G.crimes[$ _rows[_i].id] = _rows[_i]; array_push(_G.crime_list, _rows[_i]); }
    if (is_struct(_lw)) {
        _G.cultures = data_get(_lw, "cultures", {});
        var _rp = data_get(_lw, "restricted_plots", []);
        for (var _r = 0; _r < array_length(_rp); _r++) _G.restricted[$ _rp[_r]] = true;
        _G.jail_plots = data_get(_lw, "jail_plots", []);
    } else log_error("law", "data/law.json is missing");
    var _m = data_bal("law.matrix", []);
    for (var _k = 0; _k < array_length(_m); _k++) _G.matrix[$ _m[_k].a + "|" + _m[_k].b] = _m[_k].v;
    crime_reset();
    crime_seen_init();
    crime_hunter_init();
    save_register("law", 1, crime__save, crime__load, undefined, 165, ["towns", "npcs", "sim"]);
    sim_hook_register("law_day", "day", 500, crime__day_hook);
    evt_on("npc_died", CRIME_OWNER, crime__on_npc_died);
    evt_on("actor_damaged", CRIME_OWNER, crime__on_damaged);
    evt_on("sim_catchup_finished", CRIME_OWNER, crime__on_catchup_done);
    actor_death_add_intercept(CRIME_OWNER, crime__death_intercept);
    actor_set_relation_hook(crime__relation);
    sim_metric_register("crimes committed", function() { return global.__crime.stats.committed; });
    sim_metric_register("crime reports filed", function() { return global.__crime.stats.filed; });
    sim_metric_register("arrests", function() { return global.__crime.stats.arrests; });
    log_info("law", string(array_length(_rows)) + " crimes, " + string(variable_struct_names_count(_G.cultures)) + " cultures");
}

/// @function crime_shutdown()
function crime_shutdown() {
    if (!variable_global_exists("__crime") || global.__crime == undefined) return;
    evt_off_owner(CRIME_OWNER);
    if (variable_global_exists("__actor") && global.__actor != undefined) actor_set_relation_hook(undefined);
    global.__crime = undefined;
}

/// @function crime_reset()
/// @description New game or load: the hero starts as a fugitive of the Empire, nothing is wanted anywhere.
function crime_reset() {
    var _G = global.__crime;
    _G.stand = {};
    var _keys = variable_struct_get_names(_G.start);
    for (var _i = 0; _i < array_length(_keys); _i++) _G.stand[$ _keys[_i]] = _G.start[$ _keys[_i]];
    _G.deeds = {};
    _G.notor = {};
    _G.infamy = 0;
    _G.towns = {};
    _G.tlist = [];
    _G.reports = [];
    _G.couriers = [];
    _G.filed = {};
    _G.next_cid = 1;
    _G.jail = { active: false, town: "", ends: 0, bounty: 0, minutes: 0 };
    _G.evidence = {};
    _G.hunters = [];
    _G.hero_town = "";
    _G.hit_at = {};
    _G.arrest_open = false;
    _G.caution = undefined;
    if (variable_struct_exists(_G, "sn")) {                      // part B state (after crime_seen_init)
        _G.susp = {}; _G.conceal = CrimeConceal.HIDDEN; _G.hold_t = 0; _G.burst = 0; _G.halved = []; _G.minatk_until = -1;
        _G.hid = 1; _G.lk = { tx: -1, ty: -1, day: -1 }; _G.hunter_ids = {};
    }
}

/// @function crime_row(type)
/// @returns {Struct|Undefined} The crime row of crimes.json (shared: read only)
function crime_row(_type) { return global.__crime.crimes[$ _type]; }

/// @function crime_types()
/// @returns {Array} Crime rows in file order (read only)
function crime_types() { return global.__crime.crime_list; }

function crime__new_town() {
    return { bounty: 0, heat: 0, stage: CrimeStage.NONE, alert: 0, sent: 0, last_min: -1,
             warn: undefined, arrest_left: -1, attack_until: -1, seen: false, tres_at: -999, caution_day: -999, expose_at: -999, sum_at: -999 };
}

/// @function crime_town(town_id)
/// @returns {Struct} The jurisdiction state of a town {bounty, heat, stage, ...} (created on first use; fields after `sent` are transient)
function crime_town(_id) {
    var _G = global.__crime;
    var _S = _G.towns[$ _id];
    if (_S == undefined) { _S = crime__new_town(); _G.towns[$ _id] = _S; array_push(_G.tlist, { id: _id, s: _S }); }
    return _S;
}

// =====================================================================================
// Standings, bands, notoriety, Infamy (the `rep_` extension)
// =====================================================================================

/// @function rep_band(value)
/// @description Pure. Hated <= -60, Hostile <= -30, Wary <= -10, Neutral < 10, Friendly >= 10, Trusted >= 40, Revered >= 70.
/// @returns {String} hated | hostile | wary | neutral | friendly | trusted | revered
function rep_band(_v) {
    var _b = global.__crime.bands;
    if (_v >= _b.revered) return "revered";
    if (_v >= _b.trusted) return "trusted";
    if (_v >= _b.friendly) return "friendly";
    if (_v <= _b.hated) return "hated";
    if (_v <= _b.hostile) return "hostile";
    if (_v <= _b.wary) return "wary";
    return "neutral";
}

/// @function rep_standing(faction)
/// @returns {Real} The hero's standing with a faction, -100..100 (whole number)
function rep_standing(_f) { return round(global.__crime.stand[$ _f] ?? 0); }

/// @function rep_standing_set(faction, value, [reason])
/// @description Emits `rep_changed {scope "faction", id, old, new}` when the whole number changes.
function rep_standing_set(_f, _v, _reason = "") {
    var _G = global.__crime;
    var _old = rep_standing(_f);
    _G.stand[$ _f] = clamp(_v, -100, 100);
    var _new = rep_standing(_f);
    if (_new != _old) crime__emit_rep("faction", _f, _old, _new);
}

/// @function rep_standing_add(faction, delta, [reason])
function rep_standing_add(_f, _d, _reason = "") {
    rep_standing_set(_f, (global.__crime.stand[$ _f] ?? 0) + _d, _reason);
}

function crime__emit_rep(_scope, _id, _old, _new) {
    evt_emit("rep_changed", { scope: _scope, id: _id, old: _old, value: _new });
}

/// @function crime_rep_value(id)
/// @description The dialogue `rep(id)` and quest `min_rep` read: a faction id gives the standing, a town id the town reputation.
/// @returns {Real} -100..100, 0 for an unknown id
function crime_rep_value(_id) {
    if (variable_struct_exists(global.__actor.fac_index, _id)) return rep_standing(_id);
    if (town_get(_id) != undefined) return round(rep_town_total(_id));
    return 0;
}

/// @function crime_rep_add(id, amount)
/// @description The dialogue / quest effect `rep`: adds to a faction standing or to a town's deeds.
/// @returns {Bool} False for an unknown id
function crime_rep_add(_id, _amount) {
    if (variable_struct_exists(global.__actor.fac_index, _id)) { rep_standing_add(_id, _amount, "effect"); return true; }
    if (town_get(_id) != undefined) { rep_deed_add(_id, _amount); return true; }
    log_warn("law", "rep effect: '" + _id + "' is neither a faction nor a town");
    return false;
}

/// @function rep_faction_value(a, b)
/// @returns {Real} The matrix value -100..100 of faction a towards b (itself +100, monsters -100, missing pair 0)
function rep_faction_value(_a, _b) {
    var _G = global.__crime;
    if (_a == _b) return 100;
    if (_a == "monsters" || _b == "monsters") return _G.mons;
    return _G.matrix[$ _a + "|" + _b] ?? 0;
}

/// @function rep_deed(town_id)
/// @returns {Real} What the hero's deeds added to (or took from) the town's opinion, -cap..cap
function rep_deed(_town) { return global.__crime.deeds[$ _town] ?? 0; }

/// @function rep_deed_add(town_id, delta)
function rep_deed_add(_town, _d) {
    var _G = global.__crime;
    var _old = rep_town_total(_town);
    _G.deeds[$ _town] = clamp((_G.deeds[$ _town] ?? 0) + _d, -_G.deed_cap, _G.deed_cap);
    var _new = rep_town_total(_town);
    if (round(_new) != round(_old)) crime__emit_rep("town", _town, round(_old), round(_new));
}

/// @function rep_town_total(town_id)
/// @description Step 49's town reputation of the hero (what the residents remember) plus the deeds of the law, -100..100.
/// @returns {Real}
function rep_town_total(_town) { return clamp(rep_town(_town, MEM_HERO) + rep_deed(_town), -100, 100); }

/// @function rep_notoriety(town_id)
/// @returns {Real} 0..100: how widely the hero is recognised in the town
function rep_notoriety(_town) { return global.__crime.notor[$ _town] ?? 0; }

/// @function rep_notoriety_add(town_id, delta)
function rep_notoriety_add(_town, _d) {
    var _G = global.__crime;
    _G.notor[$ _town] = clamp((_G.notor[$ _town] ?? 0) + _d, 0, 100);
}

/// @function rep_crackdown(town_id)
/// @returns {Bool} Notoriety at or above law.notoriety.crackdown (Step 58 reads it)
function rep_crackdown(_town) { return rep_notoriety(_town) >= global.__crime.nt_crack; }

/// @function rep_infamy()
/// @returns {Real} Global Infamy 0..law.infamy.max
function rep_infamy() { return global.__crime.infamy; }

/// @function rep_infamy_add(delta)
function rep_infamy_add(_d) {
    var _G = global.__crime;
    var _old = _G.infamy;
    var _tier_old = rep_infamy_tier(_old);
    _G.infamy = clamp(_old + _d, 0, _G.inf_max);
    if (round(_G.infamy) != round(_old)) evt_emit("infamy_changed", { old: round(_old), value: round(_G.infamy), tier: rep_infamy_tier(_G.infamy), tier_old: _tier_old });
}

/// @function rep_infamy_tier(value)
/// @description Pure. 0 unknown (< 100), 1 known (100-299), 2 notorious (300-599), 3 feared (600-999), 4 calamity (1,000).
/// @returns {Real}
function rep_infamy_tier(_v) {
    var _t = global.__crime.inf_tiers;
    var _n = 0;
    for (var _i = 0; _i < array_length(_t); _i++) if (_v >= _t[_i]) _n = _i + 1;
    return _n;
}

/// @function rep_infamy_tier_id(value)
/// @returns {String} unknown | known | notorious | feared | calamity
function rep_infamy_tier_id(_v) {
    var _ids = ["unknown", "known", "notorious", "feared", "calamity"];
    return _ids[min(rep_infamy_tier(_v), 4)];
}

// =====================================================================================
// Pure rules (selftests hold them)
// =====================================================================================

/// @function crime_day_decay(bounty, heat, outside)
/// @description Pure: one day of decay. Heat falls 3 a day (6 outside any jurisdiction); the bounty falls 1.5 % a day only
///              while the heat at the start of the day is below 25.
/// @returns {Struct} {bounty, heat}
function crime_day_decay(_bounty, _heat, _outside) {
    var _G = global.__crime;
    var _b = _bounty;
    if (_heat < _G.b_decay_heat) _b = _b * (1 - _G.b_decay);
    if (_b < 0.5) _b = 0;
    return { bounty: _b, heat: max(0, _heat - (_outside ? _G.heat_out : _G.heat_decay)) };
}

/// @function crime_stage_calc(bounty, heat, warn_on, attack_on)
/// @description Pure: the guard stage. Guards act on heat >= 25: with a bounty they arrest, from a bounty of 400 they attack;
///              a resisted arrest or an attacked guard (`attack_on`) means attack; a running warning (no bounty yet) is a warn.
/// @returns {Real} CrimeStage
function crime_stage_calc(_bounty, _heat, _warn_on, _attack_on) {
    var _G = global.__crime;
    if (_attack_on) return CrimeStage.ATTACK;
    if (_bounty >= 1 && _heat >= _G.heat_act) return (_bounty >= _G.atk_bounty) ? CrimeStage.ATTACK : CrimeStage.ARREST;
    if (_warn_on) return CrimeStage.WARN;
    return CrimeStage.NONE;
}

/// @function crime_bounty_for(row, victim_level, item_value)
/// @description Pure: base + per victim level + per unit of item value (theft: 40 + value, murder: 500 + 10 x level).
/// @returns {Real}
function crime_bounty_for(_row, _victim_level, _item_value) {
    return _row.bounty_base + _row.bounty_per_level * max(0, _victim_level) + _row.bounty_per_item_value * max(0, _item_value);
}

/// @function crime_jail_days(bounty)
/// @description Pure: clamp(bounty / 100, 1, 7) game days.
/// @returns {Real}
function crime_jail_days(_bounty) {
    var _G = global.__crime;
    return clamp(_bounty / _G.j_per, _G.j_min, _G.j_max);
}

/// @function crime_report_delay(npc_id, minute)
/// @description Pure: the game minutes a civilian witness needs to reach a guard (10-60), seeded from (npc id, minute).
/// @returns {Real}
function crime_report_delay(_npc, _minute) {
    var _G = global.__crime;
    var _h = rng_hash01(rng_hash(_npc, _minute, CRIME_SALT), 1, CRIME_SALT + 1);
    return _G.rd_min + floor(_h * (_G.rd_max - _G.rd_min + 1));
}

/// @function crime_courier_delay(town_id, bounty_minute)
/// @description Pure: game minutes a courier needs to carry an Empire-wide bounty to a town: 3 to 6 days.
/// @returns {Real}
function crime_courier_delay(_town, _minute) {
    var _G = global.__crime;
    var _h = rng_hash01(rng_hash(string_length(_town) * 7919 + ord(string_char_at(_town, 1)), _minute, CRIME_SALT + 2), string_length(_town), CRIME_SALT + 3);
    return floor(_G.cour_lo * CRIME_DAY + _h * (_G.cour_hi - _G.cour_lo) * CRIME_DAY);
}

// =====================================================================================
// Daily hook (Sim order 500): decay, couriers, notoriety, Infamy
// =====================================================================================

function crime__day_hook(_now, _state) {
    var _t0 = get_timer();
    crime_day(_now);
    var _ms = (get_timer() - _t0) / 1000;
    if (_ms > global.__crime.stats.ms_max) global.__crime.stats.ms_max = _ms;
}

/// @function crime_day(now_minute)
/// @description One day of the law: heat and bounty decay, notoriety, deeds and Infamy fade, couriers arrive, old report keys go.
function crime_day(_now) {
    var _G = global.__crime;
    var _outside = (_G.hero_town == "");
    var _today = _now div CRIME_DAY;
    for (var _i = 0; _i < array_length(_G.tlist); _i++) {
        var _S = _G.tlist[_i].s;
        if (_S.bounty <= 0 && _S.heat <= 0) continue;
        var _before = round(_S.bounty);
        var _r = crime_day_decay(_S.bounty, _S.heat, _outside);
        _S.bounty = _r.bounty;
        _S.heat = _r.heat;
        if (round(_S.bounty) != _before) crime__emit_bounty(_G.tlist[_i].id, _S);
        if (_S.bounty < 1) _S.sent = 0;
    }
    var _nk = variable_struct_get_names(_G.notor);
    for (var _n = 0; _n < array_length(_nk); _n++) _G.notor[$ _nk[_n]] = max(0, _G.notor[$ _nk[_n]] - _G.nt_decay);
    var _dk = variable_struct_get_names(_G.deeds);
    for (var _d = 0; _d < array_length(_dk); _d++) {
        var _v = _G.deeds[$ _dk[_d]];
        _G.deeds[$ _dk[_d]] = (_v < 0) ? min(0, _v + _G.deed_decay) : max(0, _v - _G.deed_decay);
    }
    rep_infamy_add(-_G.inf_decay);
    crime__couriers_arrive(_now);
    crime_hunters_day(_now);
    var _fk = variable_struct_get_names(_G.filed);
    for (var _f = 0; _f < array_length(_fk); _f++) if (_today - _G.filed[$ _fk[_f]] > 3) variable_struct_remove(_G.filed, _fk[_f]);
}

// =====================================================================================
// Save module `law` v1 (order 165). Suspicion and guard timers are transient.
// =====================================================================================

/// @function crime_export()
/// @returns {Struct} A copy of the saved state
function crime_export() {
    var _G = global.__crime;
    var _t = {};
    var _ids = variable_struct_get_names(_G.towns);
    array_sort(_ids, true);
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _S = _G.towns[$ _ids[_i]];
        if (_S.bounty <= 0 && _S.heat <= 0 && _S.caution_day < 0) continue;
        _t[$ _ids[_i]] = { b: _S.bounty, h: _S.heat, s: _S.sent, l: _S.last_min, c: _S.caution_day };
    }
    return { format: 1, stand: util_deep_copy(_G.stand), deeds: util_deep_copy(_G.deeds), notor: util_deep_copy(_G.notor), infamy: _G.infamy,
             towns: _t, reports: util_deep_copy(_G.reports), couriers: util_deep_copy(_G.couriers), filed: util_deep_copy(_G.filed),
             next_cid: _G.next_cid, jail: util_deep_copy(_G.jail), evidence: util_deep_copy(_G.evidence), hunters: util_deep_copy(_G.hunters), hid: _G.hid, lk: util_deep_copy(_G.lk) };
}

function crime__save() { return crime_export(); }

/// @function crime_import(data)
/// @description undefined = new game. Unknown towns are ignored, missing fields take their defaults.
function crime_import(_d) {
    crime_reset();
    if (!is_struct(_d)) return;
    var _G = global.__crime;
    var _st = data_get(_d, "stand", undefined);
    if (is_struct(_st)) _G.stand = util_deep_copy(_st);
    _G.deeds = util_deep_copy(data_get(_d, "deeds", {}));
    _G.notor = util_deep_copy(data_get(_d, "notor", {}));
    _G.infamy = clamp(data_get(_d, "infamy", 0), 0, _G.inf_max);
    var _tw = data_get(_d, "towns", {});
    var _ids = variable_struct_get_names(_tw);
    for (var _i = 0; _i < array_length(_ids); _i++) {
        if (town_get(_ids[_i]) == undefined) continue;
        var _S = crime_town(_ids[_i]);
        var _x = _tw[$ _ids[_i]];
        _S.bounty = data_get(_x, "b", 0);
        _S.heat = data_get(_x, "h", 0);
        _S.sent = data_get(_x, "s", 0);
        _S.last_min = data_get(_x, "l", -1);
        _S.caution_day = data_get(_x, "c", -999);
    }
    _G.reports = util_deep_copy(data_get(_d, "reports", []));
    _G.couriers = util_deep_copy(data_get(_d, "couriers", []));
    _G.filed = util_deep_copy(data_get(_d, "filed", {}));
    _G.next_cid = max(1, data_get(_d, "next_cid", 1));
    var _j = data_get(_d, "jail", undefined);
    if (is_struct(_j)) _G.jail = util_deep_copy(_j);
    _G.evidence = util_deep_copy(data_get(_d, "evidence", {}));
    _G.hunters = util_deep_copy(data_get(_d, "hunters", []));
    _G.hid = max(1, data_get(_d, "hid", 1));
    var _lk = data_get(_d, "lk", undefined);
    if (is_struct(_lk)) _G.lk = util_deep_copy(_lk);
    _G.hunter_ids = {};
    for (var _hh = 0; _hh < array_length(_G.hunters); _hh++) for (var _hm = 0; _hm < array_length(_G.hunters[_hh].ids); _hm++) _G.hunter_ids[$ string(_G.hunters[_hh].ids[_hm])] = _G.hunters[_hh].id;
    if (_G.jail.active) crime__release(false);       // a term cannot run across a load (saving is refused while time passes): it is over
}

function crime__load(_d, _bufs) { crime_import(_d); }

/// @function crime_hash()
/// @returns {String} Fingerprint of the saved state (save round trip)
function crime_hash() {
    var _G = global.__crime;
    var _h = RNG_FNV_OFFSET;
    var _ids = variable_struct_get_names(_G.towns);
    array_sort(_ids, true);
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _S = _G.towns[$ _ids[_i]];
        _h = rng_hash(_h, string_length(_ids[_i]) * 31 + round(_S.bounty), round(_S.heat * 10));
    }
    var _sk = variable_struct_get_names(_G.stand);
    array_sort(_sk, true);
    for (var _s = 0; _s < array_length(_sk); _s++) _h = rng_hash(_h, string_length(_sk[_s]), round(_G.stand[$ _sk[_s]] * 10));
    return string(_h) + ":" + string(round(_G.infamy * 10)) + ":" + string(array_length(_G.reports)) + ":" + string(array_length(_G.couriers));
}
