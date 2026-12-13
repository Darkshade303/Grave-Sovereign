// scr_guild_dev (IDE folder Debug) — Step 56 console: `guild`, `guild register|points|rank|halls|board|refresh|suspicion|
// expose|roster|accept|abandon|turnin|trial|talk`, part B `guild open|hq|train|staff`, and the `guild.*` selftests (headless:
// every state they touch is put back).

/// @function guild_dev_init()
/// @description Boot, after guild_init.
function guild_dev_init() {
    con_register("guild", "guild: registration, rank, points, standing, suspicion, active quests", guild_dev__status);
    con_register("guild register", "guild register <knight|ranger|mage|cleric|rogue>: register at the nearest hall (pays the fee)", guild_dev__register,
        [{ name: "alias", type: "string", optional: true, def: "mage" }]);
    con_register("guild points", "guild points <n>: set guild points (never below the rank's threshold)", guild_dev__points, [{ name: "n", type: "int" }]);
    con_register("guild rank", "guild rank <F..S>: set the rank", guild_dev__rank, [{ name: "rank", type: "string" }]);
    con_register("guild halls", "guild halls: every hall (town, type, tile for `tp x y`)", guild_dev__halls);
    con_register("guild board", "guild board [hall]: postings of a hall (default: nearest)", guild_dev__board,
        [{ name: "hall", type: "string", optional: true, def: "" }]);
    con_register("guild refresh", "guild refresh: rebuild the halls and refresh every board for today", guild_dev__refresh);
    con_register("guild suspicion", "guild suspicion <n>: set the guild's suspicion (0..100)", guild_dev__suspicion, [{ name: "n", type: "int" }]);
    con_register("guild expose", "guild expose: the guild finds out", guild_dev__expose);
    con_register("guild roster", "guild roster [hall]: registered NPC adventurers", guild_dev__roster,
        [{ name: "hall", type: "string", optional: true, def: "" }]);
    con_register("guild accept", "guild accept <pid>: take a posting (ignores opening hours)", guild_dev__accept, [{ name: "pid", type: "int" }]);
    con_register("guild abandon", "guild abandon <pid>: abandon a guild quest", guild_dev__abandon, [{ name: "pid", type: "int" }]);
    con_register("guild turnin", "guild turnin [pid]: hand in at the nearest hall (no pid: every ready quest)", guild_dev__turnin,
        [{ name: "pid", type: "int", optional: true, def: -1 }]);
    con_register("guild trial", "guild trial: take the next rank's trial at the nearest hall", guild_dev__trial);
    con_register("guild talk", "guild talk: the guildmaster's private talk now", guild_dev__talk);
    // part B
    con_register("guild open", "guild open <board|desk|register|turnin|card|vault|roster|broker|training|shop|repair> [hall]: open a guild screen",
        guild_dev__open, [{ name: "screen", type: "string" }, { name: "hall", type: "string", optional: true, def: "" }]);
    con_register("guild hq", "guild hq: walk into the headquarters' Great Hall (map guild_hq; ignores opening hours)", guild_dev__hq);
    con_register("guild train", "guild train: start a training session at the hall you stand in", guild_dev__train);
    con_register("guild staff", "guild staff [hall]: the hall's staff, where they are, and the interactables", guild_dev__staff,
        [{ name: "hall", type: "string", optional: true, def: "" }]);
}

function guild_dev__open(_a) {
    var _H = (_a.hall != "") ? guild_hall(_a.hall) : guild_dev__near();
    if (_H == undefined) { con_error("no hall"); return; }
    if (guild_open_screen(_a.screen, _H.id)) con_ok(_a.screen + " @ " + _H.id + " (screens open when the console closes)");
}

function guild_dev__hq(_a) {
    var _why = map_enter(GUILD_HQ_MAP, data_get(global.__guild.HQ, "entrance", ""));
    if (_why == "") con_ok("entering the Great Hall"); else con_error(_why);
}

function guild_dev__train(_a) {
    var _H = guild_hall_of_hero();
    if (_H == undefined) { con_error("stand in a branch hall or the Great Hall"); return; }
    var _why = guild_training_start(_H.id);
    if (_why == "") con_ok("training: " + string(global.__guild.pres.train.left) + " s"); else con_error(guild_why_text(_why, 0));
}

function guild_dev__staff(_a) {
    var _H = (_a.hall != "") ? guild_hall(_a.hall) : guild_dev__near();
    if (_H == undefined) { con_error("no hall"); return; }
    var _L = guild_staff_of(_H.town);
    for (var _i = 0; _i < array_length(_L); _i++) {
        var _n = _L[_i];
        var _a2 = actor_get(_n.npc_id);
        con_print("  " + _n.name + " (" + _n.job + ", " + _n.cls + " L" + string(_n.level) + ") set " + guild_staff_set(_n.job)
            + ((_a2 == undefined) ? "  [no body]" : "  body at " + string(floor(_a2.pos_x / TILE)) + " " + string(floor(_a2.pos_y / TILE))));
    }
    var _F = guild_hall_furniture(_H);
    var _S = guild_hall_structure(_H);
    con_print("  building " + ((_S == undefined) ? "none" : _S.sid) + ", " + string(array_length(_F)) + " furniture pieces");
    for (var _f = 0; _f < array_length(_F); _f++) {
        var _k = guild_furniture_kind(_F[_f].piece, _H.type, _H.hq && _S != undefined && string_pos("guild_hq", _S.sid) > 0);
        if (_k != "") con_print("    " + _k + ": " + _F[_f].piece + " at " + string(_F[_f].tx) + " " + string(_F[_f].ty));
    }
    con_ok(string(array_length(_L)) + " staff, " + string(guild_staff_present()) + " talk prompts, " + string(global.__guild.pres.iids) + " hall interactables");
}

function guild_dev__near() {
    var _h = actor_player_hero();
    if (_h == undefined) return undefined;
    return guild_hall_of_hero() ?? guild_hall_nearest(_h.pos_x / TILE, _h.pos_y / TILE);
}

function guild_dev__why(_why, _n = 0) { return T("guild.why." + _why, { n: _n, rank: _n }); }

function guild_dev__status(_a) {
    var _S = guild_state();
    con_print(guild_card_line());
    con_print("standing " + string(guild_standing()) + " (" + guild_standing_band() + "), suspicion " + string(_S.susp) + " ("
        + guild_suspicion_band(_S.susp) + ")" + (_S.talk_due ? ", talk due" : "") + (guild_trial_observed() ? ", observed trial" : ""));
    if (_S.expelled) con_print("expelled" + (_S.exposed ? " (exposed)" : "") + ", lock until day " + string(_S.cooldown_until) + ", fee " + string(guild_fee()));
    if (guild_on_probation()) con_print("probation until day " + string(_S.probation_until));
    var _tc = guild_trial_check();
    con_print("trial " + ((_tc.why == "") ? "open: rank " + _tc.rank : _tc.why + " " + string(_tc.n)));
    var _L = guild_active_postings();
    con_print(string(array_length(_L)) + " / " + string(guild_max_active(_S.rank)) + " active, vault " + string(guild_vault().capacity) + " slots, discount "
        + string(round(guild_discount() * 100)) + " %, open " + (guild_open_now() ? "yes" : "no"));
    for (var _i = 0; _i < array_length(_L); _i++)
        con_print("  #" + string(_L[_i].pid) + " " + quest_title(_L[_i].inst) + (quest_is_ready(_L[_i].inst) ? " (ready)" : "") + " @" + _L[_i].hall);
}

function guild_dev__register(_a) {
    var _H = guild_dev__near();
    var _hid = (_H == undefined) ? "" : _H.id;
    var _c = guild_register_check(string_lower(_a.alias), _hid);
    var _why = guild_register(_a.alias, _hid);
    if (_why == "") con_ok("registered as " + _a.alias + " at " + _hid);
    else con_error(guild_dev__why(_why, _c.n));
}

function guild_dev__points(_a) {
    var _S = guild_state();
    _S.points = guild_points_clamp(max(0, _a.n), _S.rank);
    guild_trial_offer_check();
    con_ok("points " + string(_S.points));
}

function guild_dev__rank(_a) {
    var _ix = guild_rank_index(_a.rank);
    if (_ix < 0) { con_error("rank F..S"); return; }
    guild_state().points = guild_rank_points(_ix);
    guild_set_rank(_ix);
    con_ok("rank " + guild_rank_id(_ix));
}

function guild_dev__halls(_a) {
    var _L = guild_halls();
    for (var _i = 0; _i < array_length(_L); _i++) {
        var _H = _L[_i];
        con_print(_H.id + ": " + ((_H.type == "") ? "planned" : _H.type) + (_H.built ? "" : " (" + _H.closed + ")") + ", tier "
            + string(town_get(_H.town).tier) + ", tile " + string(_H.tx) + " " + string(_H.ty) + (_H.hq ? "  HQ" : ""));
    }
    con_ok(string(array_length(_L)) + " halls, HQ " + global.__guild.hq);
}

function guild_dev__board(_a) {
    var _H = (_a.hall != "") ? guild_hall(_a.hall) : guild_dev__near();
    if (_H == undefined) { con_error("no hall '" + _a.hall + "'"); return; }
    var _L = guild_board_postings(_H.id);
    con_print(guild_hall_name(_H) + ": " + string(array_length(_L)) + " postings, " + string(guild_board_slots(_H)) + " slots");
    for (var _i = 0; _i < array_length(_L); _i++) {
        var _v = guild_posting_view(_L[_i]);
        con_print("  #" + string(_v.pid) + " " + T("guild.board.row", { rank: _v.rank, name: _v.name, kind: T("guild.type." + _v.kind), tiles: _v.tiles,
            min: _v.minutes, crowns: _v.crowns, days: _v.days, state: T("guild.state." + _v.state) }) + ((_v.why != "") ? "  - " + guild_dev__why(_v.why, _v.n) : ""));
    }
}

function guild_dev__refresh(_a) {
    global.__guild.halls_dirty = true;
    global.__guild.cand = {};
    var _L = guild_halls();
    var _n = 0;
    for (var _i = 0; _i < array_length(_L); _i++) _n += guild_board_refresh(_L[_i].id);
    con_ok(string(_n) + " new postings over " + string(array_length(_L)) + " halls");
}

function guild_dev__suspicion(_a) {
    guild_suspicion_set(_a.n, "dev");
    con_ok("suspicion " + string(guild_suspicion()));
}

function guild_dev__expose(_a) {
    if (!guild_registered()) { con_error("not registered"); return; }
    guild_expose("dev");
    con_ok("exposed");
}

function guild_dev__roster(_a) {
    var _hid = _a.hall;
    if (_hid == "") { var _H = guild_dev__near(); _hid = (_H == undefined) ? "" : _H.id; }
    var _L = guild_roster(_hid);
    for (var _i = 0; _i < min(40, array_length(_L)); _i++)
        con_print("  " + guild_rank_id(_L[_i].rank) + " " + _L[_i].name + " #" + string(_L[_i].npc_id) + " " + _L[_i].cls + " L" + string(_L[_i].level) + (_L[_i].dead ? " (dead)" : ""));
    con_ok(string(array_length(_L)) + " registered at " + _hid);
}

function guild_dev__accept(_a) {
    var _P = guild_posting(_a.pid);
    var _n = (_P == undefined) ? 0 : guild_accept_check(_P, true).n;
    var _why = guild_accept(_a.pid, true);
    if (_why == "") con_ok("accepted #" + string(_a.pid));
    else con_error(guild_dev__why(_why, _n));
}

function guild_dev__abandon(_a) {
    var _why = guild_abandon(_a.pid);
    if (_why == "") con_ok("abandoned"); else con_error(guild_dev__why(_why));
}

function guild_dev__turnin(_a) {
    var _H = guild_dev__near();
    if (_H == undefined) { con_error("no hall"); return; }
    var _ids = [];
    if (_a.pid >= 0) array_push(_ids, _a.pid);
    else { var _L = guild_active_postings(); for (var _i = 0; _i < array_length(_L); _i++) array_push(_ids, _L[_i].pid); }
    for (var _k = 0; _k < array_length(_ids); _k++) {
        var _why = guild_turn_in(_ids[_k], _H.id);
        if (_why == "") con_ok("#" + string(_ids[_k]) + " handed in");
        else con_print("#" + string(_ids[_k]) + ": " + guild_dev__why(_why));
    }
}

function guild_dev__trial(_a) {
    var _H = guild_dev__near();
    if (_H == undefined) { con_error("no hall"); return; }
    var _c = guild_trial_check();
    var _why = guild_trial_start(_H.id);
    if (_why == "") con_ok("trial for rank " + _c.rank + " started");
    else con_error(guild_dev__why(_why, _c.n));
}

function guild_dev__talk(_a) {
    if (!guild_registered()) { con_error("not registered"); return; }
    guild_talk_open();
}

// =====================================================================================
// Selftests
// =====================================================================================

/// @function selftest_register_guild()
function selftest_register_guild() {
    selftest_register("guild.ranks_points", guild_test__points);
    selftest_register("guild.trial_gating", guild_test__trial);
    selftest_register("guild.accept_limits", guild_test__accept);
    selftest_register("guild.board_filters", guild_test__filters);
    selftest_register("guild.board_determinism", guild_test__determinism);
    selftest_register("guild.registry_ranks", guild_test__registry);
    selftest_register("guild.exposure_deltas", guild_test__deltas);
    selftest_register("guild.expel_cooldown", guild_test__expel);
    selftest_register("guild.save_roundtrip", guild_test__save);
    selftest_register("guild.data", guild_test__data);
    selftest_register("guild.hall_layouts", guild_test__layouts);          // part B
    selftest_register("guild.discount_rep", guild_test__discount);
    selftest_register("guild.dialogue_sets", guild_test__dialogue);
    selftest_register("guild.hq_map", guild_test__hq_map);
    selftest_register("guild.signs", guild_test__signs);                 // follow-up: door banners, shop signs, map markers
}

/// Runs fn with a private guild state, then puts everything back (state, standing).
function guild_test__isolated(_fn) {
    var _G = global.__guild;
    var _keep = _G.st, _stand = rep_standing(_G.fac), _quiet = _G.quiet;
    _G.st = guild__state_new();
    _G.quiet = true;
    _G.dry = true;                                  // no inventory, crime, Chronicle or quest side effects
    var _ok = true;
    try { _ok = _fn(); }
    catch (_e) { _G.dry = false; _G.st = _keep; rep_standing_set(_G.fac, _stand); _G.quiet = _quiet; throw _e; }
    _G.dry = false;
    _G.st = _keep;
    rep_standing_set(_G.fac, _stand);
    _G.quiet = _quiet;
    return _ok;
}

function guild_test__points() {
    var _F = guild_rank_index("F"), _E = guild_rank_index("E"), _D = guild_rank_index("D"), _C = guild_rank_index("C");
    assert_eq(guild_rank_points(_E), 100, "E needs 100");
    assert_eq(guild_rank_level(guild_rank_index("S")), 68, "S level 68");
    assert_eq(guild_points_for(_F, _F, 1, false, 3, 1), 10, "F base 10");
    assert_eq(guild_points_for(_D, _D, 1.5, false, 10, 10), 60, "risk 1.5");
    assert_eq(guild_points_for(_F, _F, 1, true, 3, 1), 11, "early x1.1");
    assert_eq(guild_points_for(_F, _D, 1, false, 12, 10), 5, "two ranks below x0.5");
    assert_eq(guild_points_for(_F, _C, 1.2, false, 22, 20), 3, "three below x0.25");
    assert_eq(guild_points_for(_E, _E, 1, false, 30, 5), 10, "over level halves");
    assert_eq(guild_points_for(_F, _C, 1.2, false, 40, 1), 3, "floor x0.25");
    assert_eq(guild_points_clamp(80, _E), 100, "never below the rank's threshold");
    assert_eq(guild_max_active(0), 3, "F carries 3");
    assert_eq(guild_max_active(guild_rank_index("S")), 6, "S carries 6");
    return true;
}

function guild_test__trial() {
    return guild_test__isolated(function() {
        var _S = guild_state();
        _S.reg = true;
        _S.points = 100;
        var _h = actor_player_hero();
        var _c = guild_trial_check();
        if (_h != undefined && stats_level(_h) < 5) assert_eq(_c.why, "needs_level", "level 5 gate");
        _S.points = 99;
        assert_eq(guild_trial_check().why, "needs_points", "points gate");
        _S.points = 9000;
        _c = guild_trial_check();
        assert_true(_c.why != "" || _c.rank == "E", "only the next rank, never a skip");
        _S.rank = guild_rank_count() - 1;
        assert_eq(guild_trial_check().why, "no_trial", "nothing above S");
        _S.rank = 0;
        _S.trial_retry = guild_today() + 3;
        if (_h != undefined && stats_level(_h) >= 5) assert_eq(guild_trial_check().why, "trial_wait", "retry after 3 days");
        return true;
    });
}

function guild_test__accept() {
    var _E = guild_rank_index("E"), _D = guild_rank_index("D"), _C = guild_rank_index("C");
    assert_eq(guild_rank_allows(_E, 0, false), "warn", "own + 1 warns");
    assert_eq(guild_rank_allows(_D, 0, false), "needs_rank", "own + 2 refused");
    assert_eq(guild_rank_allows(0, 0, true), "probation", "probation: nothing of own rank");
    assert_eq(guild_rank_allows(0, _E, true), "", "probation: lower is fine");
    assert_eq(guild_rank_allows(_C, _D, false), "warn", "D takes C with a warning");
    return guild_test__isolated(function() {
        var _S = guild_state();
        _S.reg = true;
        var _q = undefined;
        var _ids = quest_def_ids();
        for (var _i = 0; _i < array_length(_ids); _i++) { var _d = quest_def(_ids[_i]); if (_d.qtype == "guild" && _d.guild.rank == "F" && !_d.guild.trial) { _q = _d; break; } }
        assert_true(_q != undefined, "an F guild quest exists");
        var _P = { pid: 1, q: _q.qid, hall: "", zone: "", dest: "", day: 0, exp: 9, st: "open", inst: "" };
        assert_eq(guild_accept_check(_P, true).why, "no_hall", "a posting needs its hall");
        var _pts = guild_penalty_points(_q, "fail");
        assert_eq(_pts, round(guild_base_points("F", _q.guild.risk) * 0.5), "fail = half the base points");
        _S.points = 50;
        guild__penalise(_q, "abandon");
        assert_true(guild_quest_locked(_q.qid), "abandon locks it for a day");
        guild__penalise(_q, "fail");
        assert_true(!guild_on_probation(), "two marks: no probation");
        guild__penalise(_q, "fail");
        assert_true(guild_on_probation(), "three in 7 days: probation");
        assert_true(_S.points >= 0, "points never below F's 0");
        return true;
    });
}

function guild_test__filters() {
    var _rows = [
        { pid: 1, name: "Rat Catcher", rank_ix: 0, kind: "slay", tiles: 80, crowns: 20, days: 5 },
        { pid: 2, name: "Wolf Moon", rank_ix: 1, kind: "hunt", tiles: 200, crowns: 45, days: 9 },
        { pid: 3, name: "Den Clearing", rank_ix: 2, kind: "clear_nest", tiles: 300, crowns: 95, days: 3 },
        { pid: 4, name: "Grey Horde", rank_ix: 3, kind: "slay", tiles: 90, crowns: 200, days: 7 }
    ];
    var _f = { rank_lo: 0, rank_hi: 1, kind: "", max_tiles: -1, min_reward: 0, text: "", sort: "rank" };
    assert_eq(array_length(guild_board_filter(_rows, _f)), 2, "F-E only");
    _f.rank_hi = 6;
    _f.kind = "slay";
    assert_eq(array_length(guild_board_filter(_rows, _f)), 2, "type");
    _f.kind = ""; _f.max_tiles = 100;
    assert_eq(array_length(guild_board_filter(_rows, _f)), 2, "distance 100");
    _f.max_tiles = 250;
    assert_eq(array_length(guild_board_filter(_rows, _f)), 3, "distance 250");
    _f.max_tiles = -1; _f.min_reward = 90;
    assert_eq(array_length(guild_board_filter(_rows, _f)), 2, "minimum reward");
    _f.min_reward = 0; _f.text = "wolf";
    assert_eq(guild_board_filter(_rows, _f)[0].pid, 2, "text search");
    _f.text = ""; _f.sort = "reward";
    assert_eq(guild_board_filter(_rows, _f)[0].pid, 4, "sort by reward");
    _f.sort = "distance";
    assert_eq(guild_board_filter(_rows, _f)[0].pid, 1, "sort by distance");
    return true;
}

/// The same (hall, day) gives the same postings whatever was refreshed before.
function guild_test__determinism() {
    if (!variable_global_exists("__town") || array_length(guild_halls()) == 0 || spawn_zones() == undefined) return true;  // no world yet
    return guild_test__isolated(function() {
        var _L = guild_halls(), _H = undefined, _O = undefined;
        for (var _i = 0; _i < array_length(_L); _i++) if (_L[_i].built && array_length(guild_source_candidates(_L[_i].id)) > 0) { if (_H == undefined) _H = _L[_i]; else if (_O == undefined) _O = _L[_i]; }
        if (_H == undefined) return true;
        var _day = 7;
        guild_board_refresh(_H.id, _day);
        var _a = guild_test__sig(guild__board(_H.id).list);
        global.__guild.st = guild__state_new();
        if (_O != undefined) guild_board_refresh(_O.id, _day);            // another hall first: visit order must not matter
        guild_board_refresh(_H.id, _day);
        assert_eq(guild_test__sig(guild__board(_H.id).list), _a, "same board");
        assert_true(array_length(guild__board(_H.id).list) <= guild_board_slots(_H), "slots respected");
        var _n = array_length(guild__board(_H.id).list);
        guild_board_refresh(_H.id, _day);
        assert_eq(array_length(guild__board(_H.id).list), _n, "a second refresh the same day adds nothing");
        return true;
    });
}

function guild_test__sig(_list) {
    var _s = "";
    for (var _i = 0; _i < array_length(_list); _i++) _s += _list[_i].q + "@" + _list[_i].zone + _list[_i].dest + ":" + string(_list[_i].exp) + ";";
    return _s;
}

function guild_test__registry() {
    assert_eq(guild_npc_rank_for(1, -1), 0, "F from 1");
    assert_eq(guild_npc_rank_for(6, -1), 1, "E from 6");
    assert_eq(guild_npc_rank_for(22, -1), 3, "C from 22");
    assert_eq(guild_npc_rank_for(70, -1), 6, "S from 70");
    assert_eq(guild_npc_rank_for(11, 2), 2, "D kept at 11 (hysteresis)");
    assert_eq(guild_npc_rank_for(9, 2), 1, "D lost at 9");
    assert_eq(guild_npc_rank_for(12, 1), 2, "rises at the threshold");
    return true;
}

function guild_test__deltas() {
    assert_eq(guild_scaled_delta(10, 0, false), 10, "plain");
    assert_eq(guild_scaled_delta(10, 75, false), 4, "disguise 75: 10 -> 4");
    assert_eq(guild_scaled_delta(30, 0, true), 60, "observed trial doubles");
    assert_eq(guild_scaled_delta(25, 100, false), 5, "full disguise keeps 20 %");
    assert_near(guild_deny_chance(0, false), 0.30, 0.001, "base 30 %");
    assert_near(guild_deny_chance(20, true), 0.80, 0.001, "willpower + liar");
    assert_near(guild_deny_chance(200, true), 0.95, 0.001, "clamp 95 %");
    assert_eq(guild_suspicion_band(39), "unaware", "below 40");
    assert_eq(guild_suspicion_band(40), "suspected", "40");
    assert_eq(guild_suspicion_band(100), "exposed", "100");
    assert_true(guild_scan_result(90, 2, 1), "a Cleric sees high Taint");
    assert_true(!guild_scan_result(0, 2, 1), "no Taint, no scan");
    return guild_test__isolated(function() {
        var _S = guild_state();
        _S.reg = true;
        guild_suspicion_set(30, "test");
        assert_true(!_S.talk_due, "no talk below 40");
        guild_suspicion_set(45, "test");
        assert_true(_S.talk_due, "talk due at 40");
        global.__guild.quiet = true;
        guild_day(guild_today());
        assert_eq(_S.susp, 43, "decay -2 a day");
        return true;
    });
}

function guild_test__expel() {
    return guild_test__isolated(function() {
        var _S = guild_state();
        var _G = global.__guild;
        _S.reg = true;
        _S.alias = "mage";
        _S.rank = 2;
        guild_expel("test", false);
        assert_true(!_S.reg && _S.expelled, "expelled");
        assert_true(guild_standing() <= -60, "standing at most -60");
        assert_eq(guild_register_check("mage", "").why, "cooldown", "30-day lock");
        _S.cooldown_until = guild_today();
        assert_eq(guild_register_check("mage", "").why, "standing", "standing below -40 still refused");
        rep_standing_set(_G.fac, -45);
        guild_day(guild_today());
        assert_eq(guild_standing(), -44, "standing recovers +1 a day");
        rep_standing_set(_G.fac, -40);
        assert_eq(guild_fee(), 500, "reinstatement costs 500");
        var _w = guild_register_check("mage", "").why;
        assert_true(_w == "" || _w == "reinstate", "allowed once the lock ran out and standing >= -40");
        assert_eq(guild_rank(), 2, "rank kept");
        return true;
    });
}

function guild_test__save() {
    return guild_test__isolated(function() {
        var _S = guild_state();
        _S.reg = true; _S.alias = "rogue"; _S.rank = 1; _S.points = 140; _S.susp = 55;
        _S.boards[$ "halvern"] = { last: 3, list: [{ pid: 7, q: "guild_f_slime", hall: "halvern", zone: "z", dest: "", day: 3, exp: 10, st: "open", inst: "" },
                                                  { pid: 8, q: "no_such_quest", hall: "halvern", zone: "z", dest: "", day: 3, exp: 10, st: "open", inst: "" }] };
        _S.npc[$ "12"] = ["halvern", 3, 0];
        var _text = json_stringify(guild__save());
        guild__load(undefined, {});
        assert_true(!guild_registered(), "no module = unregistered");
        guild__load(json_parse(_text), {});
        _S = guild_state();
        assert_eq(_S.alias, "rogue", "alias");
        assert_eq(guild_rank(), 1, "rank by id");
        assert_eq(_S.points, 140, "points");
        assert_eq(_S.susp, 55, "suspicion");
        assert_eq(array_length(_S.boards[$ "halvern"].list), 1, "unknown quest dropped");
        assert_true(guild_npc_is_member(12), "registry");
        var _bad = json_parse(_text);
        _bad.rank = "Z";
        guild__load(_bad, {});
        assert_eq(guild_rank(), 0, "unknown rank -> F");
        return true;
    });
}

/// Data: rank table, every guild quest's block and its trial map.
function guild_test__data() {
    assert_eq(guild_rank_count(), 7, "F..S");
    var _ids = quest_def_ids();
    var _per = {}, _trials = 0;
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _d = quest_def(_ids[_i]);
        if (_d.qtype != "guild") continue;
        assert_true(is_struct(_d[$ "guild"]), _d.qid + " has a guild block");
        if (!is_struct(_d[$ "guild"])) continue;
        assert_true(guild_rank_index(_d.guild.rank) >= 0, _d.qid + " rank");
        assert_eq(_d.turn_in, GUILD_DESK, _d.qid + " turns in at the desk");
        if (_d.guild.trial) _trials += 1; else _per[$ _d.guild.rank] = (_per[$ _d.guild.rank] ?? 0) + 1;
    }
    assert_eq(_trials, 6, "six trials");
    assert_true((_per[$ "F"] ?? 0) >= 5 && (_per[$ "D"] ?? 0) >= 5 && (_per[$ "S"] ?? 0) >= 3, "board quests per rank");
    var _tq = data_get(global.__guild.TR, "quests", {});
    var _keys = variable_struct_get_names(_tq);
    for (var _k = 0; _k < array_length(_keys); _k++) assert_true(quest_def(_tq[$ _keys[_k]]) != undefined, "trial " + _keys[_k]);
    assert_true(item_def("guild_card") != undefined, "card item");
    return true;
}

// ---- part B ------------------------------------------------------------------------------------------------------

/// The three hall buildings exist for both cultures with what the runtime looks for: a board and a counter (desk); the
/// branch and HQ add vault, dummies and roster; only the HQ front has the Great Hall rug; staff work anchors per layout.
function guild_test__layouts() {
    var _want = { guild_outpost: [1, 0, 0], guild_hall: [1, 1, 2], guild_hq: [2, 1, 3] };      // clerks, guild master, instructors
    var _kinds = ["guild_outpost", "guild_hall", "guild_hq"];
    var _cul = ["imperial", "peasant"];
    for (var _c = 0; _c < array_length(_cul); _c++) for (var _k = 0; _k < array_length(_kinds); _k++) {
        var _sid = "tw_" + _cul[_c] + "_" + _kinds[_k];
        var _row = data_row("structures", _sid);
        assert_true(_row != undefined, _sid + " exists");
        if (_row == undefined) continue;
        var _type = (_k == 0) ? "outpost" : ((_k == 1) ? "branch" : "hq");
        var _found = {};
        var _lg = _row.legend;
        for (var _y = 0; _y < array_length(_row.footprint); _y++) for (var _x = 1; _x <= string_length(_row.footprint[_y]); _x++) {
            var _e = _lg[$ string_char_at(_row.footprint[_y], _x)];
            var _f = is_struct(_e) ? (_e[$ "furniture"] ?? "") : "";
            var _ik = guild_furniture_kind(_f, _type, _k == 2);
            if (_ik != "") _found[$ _ik] = (_found[$ _ik] ?? 0) + 1;
        }
        assert_true((_found[$ "board"] ?? 0) >= 1 && (_found[$ "desk"] ?? 0) >= 1, _sid + ": board and desk");
        assert_eq((_found[$ "vault"] ?? 0) > 0, _k > 0, _sid + ": vault only at branch / HQ");
        assert_eq((_found[$ "hq"] ?? 0) > 0, _k == 2, _sid + ": Great Hall door only on the HQ front");
        var _jobs = { guild_clerk: 0, guild_master: 0, guild_instructor: 0 };
        for (var _a = 0; _a < array_length(_row.anchors); _a++) {
            var _j = data_get(_row.anchors[_a], "job", "");
            if (_j != "" && variable_struct_exists(_jobs, _j)) _jobs[$ _j] += 1;
        }
        var _w = _want[$ _kinds[_k]];
        assert_eq(_jobs.guild_clerk, _w[0], _sid + " clerks");
        assert_eq(_jobs.guild_master, _w[1], _sid + " guild master");
        assert_eq(_jobs.guild_instructor, _w[2], _sid + " instructors");
    }
    var _pt = (variable_global_exists("__town") && global.__town != undefined) ? global.__town.types[$ "guild_hall"] : undefined;
    assert_true(_pt != undefined && data_get(_pt, "min_tier", 0) == 2, "guild hall plot from tier 2 (outpost -> branch)");
    assert_eq(guild_furniture_kind("training_dummy", "outpost", false), "", "no training at outposts");
    return true;
}

/// Door banners on both sides of every guild door, a sign on the shop types, the map icon of each sign kind, and the
/// building marker provider answering only for the overworld.
function guild_test__signs() {
    var _cul = ["imperial", "peasant"], _kinds = ["guild_outpost", "guild_hall", "guild_hq"];
    for (var _c = 0; _c < 2; _c++) for (var _k = 0; _k < 3; _k++) {
        var _row = data_row("structures", "tw_" + _cul[_c] + "_" + _kinds[_k]);
        if (_row == undefined) { assert_true(false, _kinds[_k] + " row"); continue; }
        var _sg = data_get(_row, "signs", []);
        assert_eq(array_length(_sg), 2, _row.id + ": two banners");
        var _dx = _row.doors[0].at[0];
        for (var _i = 0; _i < array_length(_sg); _i++) {
            assert_eq(abs(_sg[_i].at[0] - _dx), 1, _row.id + ": banner next to the door");
            assert_eq(string_char_at(_row.footprint[_sg[_i].at[1]], _sg[_i].at[0] + 1), "W", _row.id + ": banner on a plain wall");
            assert_true(asset_frame_exists(_sg[_i].frame), _row.id + ": banner art");
        }
    }
    var _smith = data_row("structures", "tw_peasant_smithy");
    assert_true(_smith != undefined && array_length(data_get(_smith, "signs", [])) == 1, "the smithy hangs a sign");
    var _types = global.__town.types;
    assert_eq(data_get(_types[$ "guild_hall"], "sign", ""), "guild", "guild hall plots carry the guild sign");
    assert_eq(data_get(_types[$ "smithy"], "sign", ""), "smithy", "smithy plots carry the smithy sign");
    assert_eq(data_get(_types[$ "home"], "sign", ""), "", "homes have no sign");
    var _ks = ["guild", "smithy", "store", "inn", "alchemist", "bank", "temple", "mage", "library", "guard", "arena"];
    for (var _j = 0; _j < array_length(_ks); _j++) {
        assert_true(asset_frame_exists("status/map_bld/" + _ks[_j]), "map icon " + _ks[_j]);
        assert_true(data_text_has("town.sign." + _ks[_j]), "name of " + _ks[_j]);
    }
    assert_eq(array_length(town_ui_markers("guild_hq")), 0, "no building markers off the overworld");
    return true;
}

/// The discount reaches the shop price only through the reputation term (Step 35's formula is not forked).
function guild_test__discount() {
    return guild_test__isolated(function() {
        var _G = global.__guild;
        var _pp = data_bal("economy.reputation.per_point", 0.002);
        assert_near(guild_shop_rep(0), 0, 0.0001, "unregistered: no bonus");
        _G.st.reg = true;
        _G.st.rank = guild_rank_index("D");                       // 2 x 2 % = 4 %
        rep_standing_set(_G.fac, 0);
        assert_near(guild_discount(), 0.04, 0.0001, "rank D, standing 0");
        assert_near(guild_shop_rep(0), 0.04 / _pp, 0.01, "4 % as reputation points");
        var _m0 = shop_rep_mult(0), _m1 = shop_rep_mult(guild_shop_rep(0));
        assert_near(_m1, _m0 - 0.04, 0.0001, "price factor 4 % lower");
        _G.st.rank = guild_rank_index("S");
        rep_standing_set(_G.fac, 100);
        assert_near(guild_discount(), data_get(_G.BN, "discount_cap", 0.2), 0.0001, "cap 20 %");
        assert_true(guild_shop_rep(90) <= 100, "clamped to 100");
        var _d = shop_def(data_get(_G.D, "shop", "shop_guild"));
        assert_true(_d != undefined && _d.type == "guild", "guild supply table");
        return true;
    });
}

/// Every staff job has a set that compiles without errors and whose conditions parse; open_guild screens are known.
function guild_test__dialogue() {
    var _sets = global.__guild.sets;
    var _jobs = variable_struct_get_names(_sets);
    assert_eq(array_length(_jobs), 3, "clerk, guild master, instructor");
    for (var _i = 0; _i < array_length(_jobs); _i++) {
        var _id = _sets[$ _jobs[_i]];
        dlg_reload();
        var _set = dlg_set(_id);
        assert_true(_set != undefined, _id + " loads");
        if (_set == undefined) continue;
        assert_eq(_set.faction, "adventurers_guild", _id + " greets by guild standing");
        assert_true(variable_struct_exists(_set.nodes, "go") && variable_struct_exists(_set.nodes, "bye"), _id + " exits");
    }
    var _fns = ["guild_registered()", "guild_open()", "guild_rank() == ''", "guild_trial_ready()", "guild_talk_due()", "guild_expelled()",
                "guild_can_register()", "guild_ready_n() >= 0", "guild_hall_type() == ''"];
    for (var _f = 0; _f < array_length(_fns); _f++) assert_true(story_expr_compile(_fns[_f]).ok, _fns[_f] + " compiles");
    return true;
}

/// The Great Hall: a 40 x 30 map whose spots lie inside it, an entrance, a portal back to the overworld.
function guild_test__hq_map() {
    var _row = data_row("maps", GUILD_HQ_MAP);
    assert_true(_row != undefined, "maps.json row");
    if (_row == undefined) return true;
    assert_true(_row.size[0] <= 40 && _row.size[1] <= 30, "<= 40 x 30");
    var _HQ = global.__guild.HQ;
    var _sp = data_get(_HQ, "spots", {});
    var _st = data_get(_HQ, "staff", {});
    var _all = [];
    var _ks = variable_struct_get_names(_sp);
    for (var _i = 0; _i < array_length(_ks); _i++) { var _v = _sp[$ _ks[_i]]; if (is_array(_v) && array_length(_v) > 0 && is_array(_v[0])) for (var _j = 0; _j < array_length(_v); _j++) array_push(_all, _v[_j]); else array_push(_all, _v); }
    var _js = variable_struct_get_names(_st);
    for (var _k = 0; _k < array_length(_js); _k++) for (var _m = 0; _m < array_length(_st[$ _js[_k]]); _m++) array_push(_all, _st[$ _js[_k]][_m]);
    for (var _p = 0; _p < array_length(_all); _p++)
        assert_true(_all[_p][0] > 0 && _all[_p][1] > 0 && _all[_p][0] < _row.size[0] - 1 && _all[_p][1] < _row.size[1] - 1, "spot inside the walls");
    assert_eq(array_length(_st.guild_instructor), 3, "three HQ instructors");
    assert_eq(array_length(_st.guild_clerk), 2, "two HQ clerks");
    return true;
}
