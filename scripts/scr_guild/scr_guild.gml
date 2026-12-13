// scr_guild (IDE folder Quests) — Step 56: the Adventurers' Guild core (prefix guild_). Data (guild.json), ranks and
// points, registration and the guild card, standing (Step 52's `adventurers_guild` faction standing, never a second
// number), penalties and probation, events, the daily hook and save module `guild`.
// Halls, the quest board, trials and the turn-in desk: scr_guild_board. Suspicion, exposure, expulsion: scr_guild_expose.
// NPC registry: scr_guild_registry. Console and selftests: scr_guild_dev. Docs: docs/systems/guild.md, docs/schemas/guild.md.
// Events emitted: guild_registered, guild_rank_up, guild_quest_posted, guild_quest_accepted, guild_quest_completed,
// guild_quest_failed, guild_quest_abandoned, guild_suspicion_changed, guild_exposed, guild_expelled, guild_reinstated.

#macro GUILD_OWNER     "guild"
#macro GUILD_DESK      "guild_desk"        // turn_in of every guild quest: the desk of a hall (scr_quest_core knows it)

/// @function guild_init()
/// @description Boot, after quest_init, crime_init, npc_init, town_init, inv_init and tree_init.
function guild_init() {
    var _D = data_load_json("data/guild.json");
    if (!is_struct(_D)) { log_error("guild", "data/guild.json missing or broken: the guild is off"); _D = {}; }
    global.__guild = {
        D: _D, ranks: [], rank_ix: {}, base: data_get(data_get(_D, "points", {}), "base", {}),
        P: data_get(_D, "points", {}), AC: data_get(_D, "accept", {}), SD: data_get(_D, "standing", {}),
        TR: data_get(_D, "trials", {}), HL: data_get(_D, "halls", {}), RG: data_get(_D, "registration", {}),
        SU: data_get(_D, "suspicion", {}), PN: data_get(_D, "penalties", {}), BN: data_get(_D, "benefits", {}),
        NP: data_get(_D, "npc", {}), staff: data_get(_D, "staff_jobs", []), types: data_get(_D, "quest_types", []),
        fac: data_get(data_get(_D, "standing", {}), "faction", "adventurers_guild"),
        st: undefined,
        halls: [], hall_by: {}, halls_dirty: true, hq: "",
        cand: {}, zfam: undefined, hidden_logged: {},
        t: 0, visit_hall: "", visit_scanned: {}, gear_t: 0, quiet: false, dry: false, talk_wait: false,
        stats: { posted: 0, accepted: 0, completed: 0, failed: 0, abandoned: 0, exposed: 0 }
    };
    var _G = global.__guild;
    var _R = data_get(_D, "ranks", []);
    for (var _i = 0; _i < array_length(_R); _i++) {
        array_push(_G.ranks, { id: _R[_i].id, points: _R[_i].points, level: _R[_i].level, colour: data_get(_R[_i], "colour", "#ffffff") });
        _G.rank_ix[$ _R[_i].id] = _i;
    }
    _G.st = guild__state_new();
    evt_on("quest_failed", GUILD_OWNER, guild__on_quest_failed);
    evt_on("quest_abandoned", GUILD_OWNER, guild__on_quest_abandoned);
    evt_on("rep_changed", GUILD_OWNER, guild__on_rep_changed);
    evt_on("town_tier_changed", GUILD_OWNER, guild__on_town_changed);
    evt_on("town_plot_changed", GUILD_OWNER, guild__on_town_changed);
    guild_expose_init();
    guild_registry_init();
    guild_halls_init();                                           // part B: halls in the world, staff, screens
    quest_gen_init();                                             // Step 57: the dynamic quest generator (state in st.qg)
    sim_hook_register("guild_day", "day", 800, guild__day_hook);
    if (variable_global_exists("__tree") && global.__tree != undefined) tree_system_register("guild", true);    // planned guild perks go live
    save_register("guild", 2, guild__save, guild__load, guild__migrate, 172, ["quest", "npcs"]);     // v2: Step 57 postings + st.qg
}

/// @function guild_shutdown()
function guild_shutdown() {
    if (!variable_global_exists("__guild") || global.__guild == undefined) return;
    quest_gen_shutdown();
    guild_halls_shutdown();
    evt_off_owner(GUILD_OWNER);
    sim_hook_unregister("guild_day");
    global.__guild = undefined;
}

/// A new game's (unregistered) state. Everything saved lives here.
function guild__state_new() {
    return {
        reg: false, name: "", alias: "", card: 0, next_card: 1, rank: 0, points: 0, regs: 0,
        susp: 0, rumours: {}, talk_due: false, talks: 0,
        expelled: false, exposed: false, cooldown_until: -1, reinstated: 0,
        probation_until: -1, marks: [], locks: {},
        trial: undefined, trial_retry: -1, offered: -1,
        gear_day: -1, gear_added: 0,
        boards: {}, next_pid: 1, by_inst: {},
        npc: {}, npc_built: false,
        train_day: -1, train_n: 0,
        qg: quest_gen__state_new()                               // Step 57: guild fund, repeats, cooldowns, reposts, captives
    };
}

/// @function guild_ready()
/// @returns {Bool} The guild system exists (selftests and other systems ask first)
function guild_ready() { return variable_global_exists("__guild") && global.__guild != undefined; }

function guild__emit(_ev, _p) { evt_emit(_ev, _p); }

// =====================================================================================
// Ranks and points (pure where marked)
// =====================================================================================

/// @function guild_rank_count()
/// @returns {Real}
function guild_rank_count() { return array_length(global.__guild.ranks); }

/// @function guild_rank_id(index)
/// @returns {String} "F".."S" ("?" out of range)
function guild_rank_id(_ix) {
    var _R = global.__guild.ranks;
    return (_ix >= 0 && _ix < array_length(_R)) ? _R[_ix].id : "?";
}

/// @function guild_rank_index(id)
/// @returns {Real} -1 for an unknown rank
function guild_rank_index(_id) { return global.__guild.rank_ix[$ string_upper(string(_id))] ?? -1; }

/// @function guild_rank_points(index)
/// @returns {Real} Total points the rank needs
function guild_rank_points(_ix) {
    var _R = global.__guild.ranks;
    return (array_length(_R) == 0) ? 0 : _R[clamp(_ix, 0, array_length(_R) - 1)].points;
}

/// @function guild_rank_level(index)
/// @returns {Real} Minimum hero level of the rank
function guild_rank_level(_ix) {
    var _R = global.__guild.ranks;
    return (array_length(_R) == 0) ? 1 : _R[clamp(_ix, 0, array_length(_R) - 1)].level;
}

/// @function guild_base_points(rank_id, risk)
/// @description Pure: the quest's base points (table by quest rank x risk, risk clamped to 0.8..1.5).
/// @returns {Real}
function guild_base_points(_rank, _risk) {
    var _G = global.__guild;
    return (_G.base[$ _rank] ?? 0) * clamp(_risk, data_get(_G.P, "risk_min", 0.8), data_get(_G.P, "risk_max", 1.5));
}

/// @function guild_points_for(quest_rank_ix, own_rank_ix, risk, early, hero_level, quest_level)
/// @description Pure (Step 56 rule 1): base x risk x 1.1 if early; 2 ranks below x0.5, 3+ below x0.25; hero level above
///              quest level + 10 halves it again; the two reductions together never go below x0.25.
/// @returns {Real} Whole points
function guild_points_for(_qr, _own, _risk, _early, _hlv, _qlv) {
    var _P = global.__guild.P;
    var _pts = guild_base_points(guild_rank_id(_qr), _risk);
    if (_early) _pts *= data_get(_P, "early_mult", 1.1);
    var _m = 1;
    var _diff = _own - _qr;
    var _below = data_get(_P, "below", []);
    for (var _i = 0; _i < array_length(_below); _i++) if (_diff >= _below[_i].ranks) { _m = _below[_i].mult; break; }
    if (_hlv > _qlv + data_get(_P, "over_level", 10)) _m *= data_get(_P, "over_level_mult", 0.5);
    _m = max(_m, data_get(_P, "floor_mult", 0.25));
    return round(_pts * _m);
}

/// @function guild_points_clamp(points, rank_ix)
/// @description Pure: points never fall below the current rank's threshold.
/// @returns {Real}
function guild_points_clamp(_pts, _rank) { return max(_pts, guild_rank_points(_rank)); }

/// @function guild_max_active(rank_ix)
/// @description Pure: 3 + floor(rank_index / 2) guild quests at once.
/// @returns {Real}
function guild_max_active(_rank) {
    var _A = global.__guild.AC;
    return data_get(_A, "max_base", 3) + data_get(_A, "per_two_ranks", 1) * (_rank div 2);
}

/// @function guild_rank_allows(quest_rank_ix, own_rank_ix, probation)
/// @description Pure: "" when the rank rules allow taking it, "warn" at own + 1, else the why key.
/// @returns {String}
function guild_rank_allows(_qr, _own, _prob) {
    if (_qr > _own + data_get(global.__guild.AC, "above_own", 1)) return "needs_rank";
    if (_prob && _qr >= _own) return "probation";
    return (_qr == _own + 1) ? "warn" : "";
}

/// @function guild_discount_calc(rank_ix, standing)
/// @description Pure: min(20 %, 2 % x rank + 0.1 % x max(0, standing)) (benefit 9; fed to Step 35 in Part B).
/// @returns {Real} 0..0.2
function guild_discount_calc(_rank, _stand) {
    var _B = global.__guild.BN;
    return min(data_get(_B, "discount_cap", 0.2), data_get(_B, "discount_per_rank", 0.02) * _rank + data_get(_B, "discount_per_standing", 0.001) * max(0, _stand));
}

// =====================================================================================
// State queries
// =====================================================================================

/// @function guild_registered()
/// @returns {Real}
function guild_registered() { return guild_ready() && global.__guild.st.reg; }
/// @function guild_rank()
/// @returns {Real} Rank index (0 = F)
function guild_rank() { return global.__guild.st.rank; }
/// @function guild_points()
/// @returns {Real}
function guild_points() { return global.__guild.st.points; }
/// @function guild_alias()
/// @returns {String} The alias class id ("" when not registered)
function guild_alias() { return global.__guild.st.reg ? global.__guild.st.alias : ""; }
/// @function guild_state()
/// @returns {Struct} The saved state (read only)
function guild_state() { return global.__guild.st; }
/// @function guild_faction()
/// @returns {Real}
function guild_faction() { return global.__guild.fac; }
/// @function guild_standing()
/// @returns {Real} Step 52 standing with the guild faction
function guild_standing() { return rep_standing(global.__guild.fac); }
/// @function guild_standing_band()
/// @returns {String} Step 52 band id (hated .. revered)
function guild_standing_band() { return rep_band(guild_standing()); }
/// @function guild_today()
/// @returns {Real}
function guild_today() { return clock_day_index(); }
/// @function guild_on_probation()
/// @returns {Real}
function guild_on_probation() { return global.__guild.st.probation_until > guild_today(); }
/// @function guild_discount()
/// @returns {Real}
function guild_discount() { return guild_registered() ? guild_discount_calc(guild_rank(), guild_standing()) : 0; }

/// @function guild_standing_add(delta, reason)
function guild_standing_add(_d, _reason) {
    if (_d != 0) rep_standing_add(global.__guild.fac, _d, "guild " + _reason);
}

/// @function guild_points_add(n, reason)
/// @description Adds (or with n < 0 takes) points, never below the current rank's threshold.
/// @returns {Real} The new total
function guild_points_add(_n, _reason) {
    var _S = global.__guild.st;
    _S.points = guild_points_clamp(round(_S.points + _n), _S.rank);
    if (!global.__guild.quiet) log_info("guild", "points " + ((_n >= 0) ? "+" : "") + string(round(_n)) + " (" + _reason + ") -> " + string(_S.points));
    return _S.points;
}

/// @function guild_set_rank(index)
/// @description Dev / trials: sets the rank (points raised to its threshold), resizes the vault, emits guild_rank_up when it rose.
function guild_set_rank(_ix) {
    var _G = global.__guild, _S = _G.st;
    _ix = clamp(_ix, 0, guild_rank_count() - 1);
    var _old = _S.rank;
    _S.rank = _ix;
    _S.points = guild_points_clamp(_S.points, _ix);
    guild_vault_resize();
    if (_ix > _old) guild__emit("guild_rank_up", { rank: guild_rank_id(_ix), old_rank: guild_rank_id(_old), points: _S.points });
}

/// @function guild_open_now()
/// @returns {Bool} Opening hours (08:00-20:00) at the current clock
function guild_open_now() {
    var _H = global.__guild.HL;
    var _h = clock_hour();
    return _h >= data_get(_H, "open_hour", 8) && _h < data_get(_H, "close_hour", 20);
}

// =====================================================================================
// Registration and the card
// =====================================================================================

/// @function guild_aliases()
/// @returns {Array<String>} Alias class ids (knight, ranger, mage, cleric, rogue)
function guild_aliases() { return data_get(global.__guild.RG, "aliases", []); }

/// @function guild_fee()
/// @returns {Real} 50 crowns, or the reinstatement fee after an expulsion
function guild_fee() {
    var _S = global.__guild.st, _R = global.__guild.RG;
    return _S.expelled ? data_get(_R, "reinstate_fee", 500) : data_get(_R, "fee", 50);
}

/// @function guild_register_check(alias, hall_id)
/// @returns {Struct} {why (text key suffix, "" = allowed), n (number for the text)}
function guild_register_check(_alias, _hall) {
    var _G = global.__guild, _S = _G.st, _R = _G.RG;
    if (_S.reg) return { why: "registered", n: 0 };
    if (!array_contains(guild_aliases(), _alias)) return { why: "alias", n: 0 };
    var _today = guild_today();
    if (_S.cooldown_until > _today) return { why: "cooldown", n: _S.cooldown_until - _today };
    var _st = guild_standing();
    if (_S.expelled && _st < data_get(_R, "reinstate_standing", -40)) return { why: "standing", n: 0 };
    if (!_S.expelled && _st <= data_get(_G.SD, "refuse_at", -60)) return { why: "standing", n: 0 };
    var _H = guild_hall(_hall);
    if (_H != undefined && crime_bounty(_H.town) >= data_get(_R, "refuse_bounty", 100)) return { why: "bounty", n: 0 };
    var _fee = guild_fee();
    if (!econ_can_afford(_fee)) return { why: _S.expelled ? "reinstate" : "fee", n: _fee };
    return { why: "", n: _fee };
}

/// @function guild_register(alias, [hall_id], [name])
/// @description The clerk's form: pays the fee, issues the card, runs the Taint scan (6a). Registering while disguised is
///              allowed. After an expulsion this is the reinstatement (500 crowns; rank and points are kept).
/// @returns {String} "" or the why key (guild.why.<key>)
function guild_register(_alias, _hall = "", _name = "") {
    var _G = global.__guild, _S = _G.st;
    _alias = string_lower(_alias);
    var _c = guild_register_check(_alias, _hall);
    if (_c.why != "") return _c.why;
    econ_spend(_c.n, "guild_fee");
    var _back = _S.expelled;
    _S.reg = true;
    _S.alias = _alias;
    _S.name = (_name != "") ? _name : guild__hero_name();
    _S.regs += 1;
    _S.expelled = false;
    _S.exposed = false;
    _S.talk_due = false;
    guild_card_issue();
    guild_vault_resize();
    var _H = guild_hall(_hall);
    var _town = (_H == undefined) ? "" : _H.town;
    if (_back) {
        _S.reinstated += 1;
        ui_toast(T("guild.msg.reinstated"), "good", 6);
        guild__emit("guild_reinstated", { hall: _hall, fee: _c.n });
    } else {
        ui_toast(T("guild.msg.registered", { alias: T("guild.alias." + _alias) }), "good", 6);
    }
    if (_town != "") chron_add("guild", chron_region_of(town_get(_town)), _town, "guild.chron.registered", [_S.name, T(town_get(_town).name_key)], 0.3);
    guild__emit("guild_registered", { alias: _alias, hall: _hall, fee: _c.n, reinstated: _back });
    guild_scan(_hall, "registration");                         // 6a: the clerk looks the newcomer over
    return "";
}

function guild__hero_name() {
    var _n = (variable_global_exists("__pc") && global.__pc != undefined) ? (global.__pc[$ "name"] ?? "") : "";
    return (_n != "") ? _n : "Adventurer";
}

/// @function guild_card_issue()
/// @description One card in the backpack (a lost one can be re-issued for 25 crowns: guild_card_reissue).
function guild_card_issue() {
    var _G = global.__guild, _S = _G.st;
    var _def = data_get(_G.RG, "card_item", "guild_card");
    if (item_def(_def) == undefined) { log_warn("guild", "card item '" + _def + "' missing"); return; }
    if (guild_card_has()) return;
    _S.card = _S.next_card;
    _S.next_card += 1;
    var _s = item_create(_def, 1);
    _s.meta[$ "card"] = _S.card;
    inv_give(_s);
}

/// @function guild_card_has()
/// @returns {Bool} The hero carries a guild card (backpack or vault)
function guild_card_has() {
    var _def = data_get(global.__guild.RG, "card_item", "guild_card");
    return inv_count_def(inv_backpack(), _def) > 0 || inv_count_def(guild_vault(), _def) > 0;
}

/// @function guild_card_reissue()
/// @returns {String} "" or a why key
function guild_card_reissue() {
    var _G = global.__guild;
    if (!_G.st.reg) return "not_registered";
    if (guild_card_has()) return "registered";
    var _fee = data_get(_G.RG, "reissue_fee", 25);
    if (!econ_spend(_fee, "guild_card")) return "fee";
    guild_card_issue();
    ui_toast(T("guild.msg.card_reissued"), "good", 5);
    return "";
}

/// Takes every card away (exposure / expulsion).
/// @function guild_card_revoke()
function guild_card_revoke() {
    var _def = data_get(global.__guild.RG, "card_item", "guild_card");
    inv_remove_def(inv_backpack(), _def, 99);
    inv_remove_def(guild_vault(), _def, 99);
    global.__guild.st.card = 0;
}

/// @function guild_card_line()
/// @returns {String} name - alias - rank - points / next - standing band (the card's text)
function guild_card_line() {
    var _S = global.__guild.st;
    if (!_S.reg) return T("guild.why.not_registered");
    var _next = (_S.rank + 1 < guild_rank_count()) ? guild_rank_points(_S.rank + 1) : guild_rank_points(_S.rank);
    return T("guild.card.line", { name: _S.name, alias: T("guild.alias." + _S.alias), rank: guild_rank_id(_S.rank),
        points: _S.points, next: _next, standing: T("law.band." + guild_standing_band()) });
}

// =====================================================================================
// Vault (benefit 9; the screen is Part B)
// =====================================================================================

/// @function guild_vault()
/// @returns {Struct} The shared vault container (Step 31 stash)
function guild_vault() { return inv_stash(data_get(global.__guild.BN, "vault_id", "guild_vault")); }

/// @function guild_vault_slots(rank_ix)
/// @description Pure: 10 + 10 x rank index.
/// @returns {Real}
function guild_vault_slots(_rank) {
    var _B = global.__guild.BN;
    return data_get(_B, "vault_base", 10) + data_get(_B, "vault_per_rank", 10) * _rank;
}

/// @function guild_vault_resize()
/// @description Keeps the vault at its rank size (never below the slots in use).
function guild_vault_resize() {
    var _c = guild_vault();
    var _want = guild_vault_slots(global.__guild.st.rank);
    var _last = 0;
    for (var _i = 0; _i < _c.capacity; _i++) if (_c.slots[_i] != undefined) _last = _i + 1;
    _want = max(_want, _last);
    if (_want == _c.capacity) return;
    array_resize(_c.slots, _want);
    _c.capacity = _want;
    inv_touch(_c);
}

/// @function guild_vault_return()
/// @description Every vault item goes back to the hero (what does not fit drops at their feet).
/// @returns {Real} Stacks returned
function guild_vault_return() {
    var _c = guild_vault();
    var _n = 0;
    for (var _i = 0; _i < _c.capacity; _i++) {
        var _s = inv_take_slot(_c, _i);
        if (_s == undefined) continue;
        inv_give(_s);
        _n += 1;
    }
    return _n;
}

// =====================================================================================
// Penalties (rule 10)
// =====================================================================================

/// @function guild_penalty_points(posting, kind)
/// @description Pure: fail = -50 % of the quest's base points, abandon = -25 %.
/// @returns {Real} Points taken (positive)
function guild_penalty_points(_qdef, _kind) {
    var _P = global.__guild.PN;
    var _g = _qdef.guild;
    var _base = guild_base_points(_g.rank, _g.risk);
    return round(_base * ((_kind == "abandon") ? data_get(_P, "abandon_points", 0.25) : data_get(_P, "fail_points", 0.5)));
}

/// Points, standing, lock and the probation count of a failed / expired / abandoned guild quest.
function guild__penalise(_qdef, _kind) {
    var _G = global.__guild, _S = _G.st, _P = _G.PN;
    var _pts = guild_penalty_points(_qdef, _kind);
    guild_points_add(-_pts, _kind + " " + _qdef.qid);
    var _qr = guild_rank_index(_qdef.guild.rank);
    var _today = guild_today();
    if (_kind == "abandon") {
        guild_standing_add(data_get(_P, "abandon_standing", -1), "abandon");
        _S.locks[$ _qdef.qid] = _today + data_get(_P, "abandon_lock_days", 1);
    } else {
        guild_standing_add((_qr >= _S.rank) ? data_get(_P, "fail_standing_at_rank", -4) : data_get(_P, "fail_standing", -2), "fail");
    }
    array_push(_S.marks, _today);
    var _win = data_get(_P, "probation_window_days", 7);
    for (var _i = array_length(_S.marks) - 1; _i >= 0; _i--) if (_S.marks[_i] <= _today - _win) array_delete(_S.marks, _i, 1);
    if (array_length(_S.marks) >= data_get(_P, "probation_count", 3)) {
        var _days = data_get(_P, "probation_days", 3);
        _S.probation_until = _today + _days;
        _S.marks = [];
        ui_toast(T("guild.msg.probation", { n: _days }), "bad", 8);
    }
    return _pts;
}

/// @function guild_quest_locked(quest_id)
/// @returns {Bool} Abandoned in the last day
function guild_quest_locked(_qid) { return (global.__guild.st.locks[$ _qid] ?? -1) > guild_today(); }

// =====================================================================================
// Event listeners (quests, standing, towns)
// =====================================================================================

function guild__on_quest_failed(_p) {
    var _G = global.__guild;
    var _pid = _G.st.by_inst[$ _p.id];
    if (_pid == undefined) return;
    var _P = guild_posting(_pid);
    if (_P == undefined) return;
    guild__posting_closed(_P, "failed", _p.reason);
}

function guild__on_quest_abandoned(_p) {
    var _G = global.__guild;
    var _pid = _G.st.by_inst[$ _p.id];
    if (_pid == undefined) return;
    var _P = guild_posting(_pid);
    if (_P == undefined) return;
    guild__posting_closed(_P, "abandoned", "abandon");
}

/// Standing reaching Hated (<= -60) while registered = expelled (Step 52 bands; no guild-only tier).
function guild__on_rep_changed(_p) {
    var _G = global.__guild;
    if (_p.scope != "faction" || _p.id != _G.fac) return;
    if (_G.st.reg && _p.value <= data_get(_G.SD, "expelled_at", -60)) guild_expel("standing", false);
}

function guild__on_town_changed(_p) { global.__guild.halls_dirty = true; global.__guild.cand = {}; }

// =====================================================================================
// Daily hook (Sim order 800): decay, recovery, rumours, locks
// =====================================================================================

function guild__day_hook(_now, _state) {
    if (!guild_ready()) return true;
    guild_day(_now div CLOCK_DAY);
    return true;
}

/// @function guild_day(day)
/// @description Suspicion -2, standing +1 a day up to -40 while expelled, staff rumours (6e), stale locks.
function guild_day(_day) {
    var _G = global.__guild, _S = _G.st;
    if (_S.susp > 0) guild_suspicion_set(max(0, _S.susp - data_get(_G.SU, "decay_day", 2)), "decay");
    if (_S.expelled) {
        var _floor = data_get(_G.RG, "reinstate_standing", -40);
        var _st = guild_standing();
        if (_st < _floor) guild_standing_add(min(data_get(_G.RG, "recover_per_day", 1), _floor - _st), "recovery");
    }
    var _keys = variable_struct_get_names(_S.locks);
    for (var _i = 0; _i < array_length(_keys); _i++) if (_S.locks[$ _keys[_i]] <= _day) variable_struct_remove(_S.locks, _keys[_i]);
    if (_S.reg) guild_rumour_check(_day);
    if (quest_gen_ready()) quest_post_day(_day);                 // Step 57: every board refreshes (sliced), postings expire
}

// =====================================================================================
// Per-frame (only cheap counters; the 1 Hz part runs in a hall)
// =====================================================================================

/// @function guild_update(playing)
/// @description 1 Hz: the hall the hero is in (scan, gear, the private talk), the NPC registry's first build.
function guild_update(_play) {
    if (!guild_ready() || !_play) return;
    var _G = global.__guild;
    quest_post_update();                                          // Step 57: the daily board pass, <= 0.3 ms a frame
    _G.t += 1;
    if (_G.t < 60) return;
    _G.t = 0;
    if (!_G.st.npc_built) guild_registry_build();
    guild_expose_tick();
    guild_halls_update();
}

// =====================================================================================
// Save module `guild` v2 (order 172, after quest and npcs): ids only. v2 (Step 57): generated postings carry gen, tgt,
// town, rank, risk, urg, lv, crowns, esc, fee, wrap, rk, rp, prm, why; st.qg holds the guild fund, repeat counters,
// cooldowns, repost counts, captives and criminals.
// =====================================================================================

function guild__save() {
    var _S = global.__guild.st;
    var _out = util_deep_copy(_S);
    _out.rank = guild_rank_id(_S.rank);                     // by id: a removed rank falls back on load
    _out.format = 2;
    return _out;
}

/// v1 -> v2: every posting is an authored one (gen ""), no escrow; the generator state starts empty.
function guild__migrate(_data, _from, _bufs) {
    if (!is_struct(_data) || _from >= 2) return _data;
    var _B = data_get(_data, "boards", {});
    var _k = variable_struct_get_names(_B);
    for (var _h = 0; _h < array_length(_k); _h++) {
        var _L = data_get(_B[$ _k[_h]], "list", []);
        for (var _i = 0; _i < array_length(_L); _i++) { _L[_i].gen = ""; _L[_i].esc = 0; }
    }
    _data.qg = quest_gen__state_new();
    _data.format = 2;
    return _data;
}

/// A save without the module loads as unregistered; unknown ranks / quests are dropped with one log line.
function guild__load(_data, _bufs) {
    var _G = global.__guild;
    _G.st = guild__state_new();
    _G.halls_dirty = true;
    _G.cand = {};
    _G.visit_hall = "";
    _G.visit_scanned = {};
    if (variable_struct_exists(_G, "pres")) { guild_training_end(false); _G.pres.pending = undefined; _G.pres.dirty = true; }   // part B
    if (!is_struct(_data)) return;
    var _S = _G.st;
    var _names = variable_struct_get_names(_S);
    for (var _i = 0; _i < array_length(_names); _i++) {
        var _k = _names[_i];
        if (_data[$ _k] != undefined) _S[$ _k] = util_deep_copy(_data[$ _k]);
    }
    var _rk = guild_rank_index(_S.rank);
    if (_rk < 0) { log_warn("guild", "save: unknown rank '" + string(_S.rank) + "' -> F"); _rk = 0; }
    _S.rank = _rk;
    var _dropped = guild__drop_unknown_postings();
    if (_dropped > 0) log_warn("guild", "save: " + string(_dropped) + " postings of unknown quests dropped");
    if (!is_struct(_S.trial)) _S.trial = undefined;                       // JSON null
    if (!is_struct(_S.qg)) _S.qg = quest_gen__state_new();
    var _qn = quest_gen__state_new();                                      // fields added later keep their fresh value
    var _qk = variable_struct_get_names(_qn);
    for (var _q = 0; _q < array_length(_qk); _q++) if (_S.qg[$ _qk[_q]] == undefined) _S.qg[$ _qk[_q]] = _qn[$ _qk[_q]];
    if (quest_gen_ready()) { global.__qgen.queue = []; global.__qgen.queued = {}; global.__qgen.snap_dirty = true; }
    if (_S.trial != undefined && quest_def(_S.trial.q) == undefined) { log_warn("guild", "save: unknown trial dropped"); _S.trial = undefined; }
}
