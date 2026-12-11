// scr_law_dev (IDE folder Debug) — Step 52 console and selftests. Commands: `crime <type> [victim]`, `bounty [town]`,
// `bounty set <town> <n>`, `heat`, `heat set <n>`, `rep add <faction|town> <delta>` (and `rep <faction|town>` through Step 49's
// command), `infamy [n]`, `jail <town>`, `jail escape`, `evidence [town]`, `hunters`, `law`. Selftests `law.*` run on pure
// rules and put the real law state back afterwards (crime_export / crime_import).

/// @function crime_dev_init()
/// @description Boot, after crime_init and mem_dev_init.
function crime_dev_init() {
    con_register("crime", "crime <type> [victim npc id]: the hero commits a crime where they stand (witnesses decide the rest)", crime_dev__cmd_crime,
        [{ name: "type", type: "string" }, { name: "victim", type: "int", optional: true, def: 0 }]);
    con_register("bounty", "bounty [town]: the hero's bounty, heat and stage (no town: every town with a record)", crime_dev__cmd_bounty,
        [{ name: "town", type: "string", optional: true, def: "" }]);
    con_register("bounty set", "bounty set <town> <crowns>: set a bounty (heat is raised to 25 when it was lower)", crime_dev__cmd_bounty_set,
        [{ name: "town", type: "string" }, { name: "crowns", type: "int" }]);
    con_register("heat", "heat: heat of the town the hero stands in", crime_dev__cmd_heat);
    con_register("heat set", "heat set <n>: set the heat of the town the hero stands in (0..100)", crime_dev__cmd_heat_set, [{ name: "n", type: "int" }]);
    con_register("rep add", "rep add <faction|town> <delta>: change a faction standing or a town's deeds", crime_dev__cmd_rep_add,
        [{ name: "target", type: "string" }, { name: "delta", type: "float" }]);
    con_register("infamy", "infamy [n]: show or set the global Infamy", crime_dev__cmd_infamy, [{ name: "n", type: "int", optional: true, def: -1 }]);
    con_register("jail", "jail <town>: arrest the hero in a town (needs a bounty there)", crime_dev__cmd_jail, [{ name: "town", type: "string" }]);
    con_register("jail escape", "jail escape: leave a running jail term (the lockpick / key is a Step 58 stub)", crime_dev__cmd_escape);
    con_register("evidence", "evidence [town]: items the guards confiscated", crime_dev__cmd_evidence, [{ name: "town", type: "string", optional: true, def: "" }]);
    con_register("hunters", "hunters: bounty hunters on the hero's trail", crime_dev__cmd_hunters);
    con_register("hunters spawn", "hunters spawn: send a party now (ignores the weekly roll and the 5-day rule)", crime_dev__cmd_hunters_spawn);
    con_register("law table", "law table [seconds]: odds a Cleric 3 tiles away exposes the hero", crime_dev__cmd_table,
        [{ name: "seconds", type: "int", optional: true, def: 20 }]);
    con_register("suspicion", "suspicion: who suspects the hero and how much; concealment state", crime_dev__cmd_susp);
    con_register("law", "law: standings, Infamy, pending reports, couriers and counters", crime_dev__cmd_law);
}

function crime_dev__hero() {
    var _h = actor_player_hero();
    if (_h == undefined) con_error("there is no hero");
    return _h;
}

function crime_dev__cmd_crime(_a) {
    var _h = crime_dev__hero();
    if (_h == undefined) return;
    if (crime_row(_a.type) == undefined) { con_error("no crime '" + _a.type + "'. Types: " + crime_dev__type_list()); return; }
    var _r = crime_commit(_a.type, 0, _a.victim, _h.pos_x, _h.pos_y, _h.map_id, {});
    if (_r.ignored != "") { con_print("nothing happens: " + _r.ignored + (_r.town != "" ? " (" + _r.town + ")" : "")); return; }
    con_ok("case " + string(_r.cid) + " in " + _r.town + ": " + string(_r.witnesses) + " witnesses, " + string(_r.guards) + " guards"
        + (_r.registered ? ", registered at once" : "") + (_r.cautioned ? ", first offence: a guard offers a fine" : "") + (_r.warned ? ", a warning runs (leave or it is registered)" : "")
        + ((_r.pending > 0) ? ", " + string(_r.pending) + " reports on the way (10-60 min)" : ""));
}

function crime_dev__type_list() {
    var _L = crime_types();
    var _s = "";
    for (var _i = 0; _i < array_length(_L); _i++) _s += ((_i > 0) ? ", " : "") + _L[_i].id;
    return _s;
}

function crime_dev__line(_id, _S) {
    return _id + ": bounty " + string(round(_S.bounty)) + ", heat " + string_format(_S.heat, 1, 1) + ", stage " + string(_S.stage)
        + ", notoriety " + string_format(rep_notoriety(_id), 1, 1) + ", reputation " + string_format(rep_town_total(_id), 1, 1);
}

function crime_dev__cmd_bounty(_a) {
    var _G = global.__crime;
    if (_a.town != "") {
        if (town_get(_a.town) == undefined) { con_error("no town '" + _a.town + "'"); return; }
        con_ok(crime_dev__line(_a.town, crime_town(_a.town)));
        return;
    }
    var _n = 0;
    for (var _i = 0; _i < array_length(_G.tlist); _i++) {
        var _S = _G.tlist[_i].s;
        if (_S.bounty >= 1 || _S.heat > 0) { con_print(crime_dev__line(_G.tlist[_i].id, _S)); _n += 1; }
    }
    con_ok(string(_n) + " towns with a record; the hero stands in '" + _G.hero_town + "'");
}

function crime_dev__cmd_bounty_set(_a) {
    if (town_get(_a.town) == undefined) { con_error("no town '" + _a.town + "'"); return; }
    var _G = global.__crime;
    crime_set(_a.town, max(0, _a.crowns), (_a.crowns >= 1 && crime_heat(_a.town) < _G.heat_act) ? _G.heat_act : -1);
    con_ok(crime_dev__line(_a.town, crime_town(_a.town)));
}

function crime_dev__cmd_heat(_a) {
    var _G = global.__crime;
    if (_G.hero_town == "") { con_print("the hero is not in a town"); return; }
    con_ok(crime_dev__line(_G.hero_town, crime_town(_G.hero_town)));
}

function crime_dev__cmd_heat_set(_a) {
    var _G = global.__crime;
    if (_G.hero_town == "") { con_error("the hero is not in a town (use `bounty set` and stand in one)"); return; }
    crime_set(_G.hero_town, -1, clamp(_a.n, 0, 100));
    con_ok(crime_dev__line(_G.hero_town, crime_town(_G.hero_town)));
}

function crime_dev__cmd_rep_add(_a) {
    var _G = global.__crime;
    if (variable_struct_exists(global.__actor.fac_index, _a.target)) {
        rep_standing_add(_a.target, _a.delta, "console");
        con_ok(_a.target + ": " + string(rep_standing(_a.target)) + " (" + rep_band(rep_standing(_a.target)) + ")");
    } else if (town_get(_a.target) != undefined) {
        rep_deed_add(_a.target, _a.delta);
        con_ok(_a.target + ": reputation " + string_format(rep_town_total(_a.target), 1, 1) + " (deeds " + string_format(rep_deed(_a.target), 1, 1) + ")");
    } else con_error("'" + _a.target + "' is neither a faction nor a town");
}

function crime_dev__cmd_infamy(_a) {
    var _G = global.__crime;
    if (_a.n >= 0) rep_infamy_add(clamp(_a.n, 0, _G.inf_max) - _G.infamy);
    con_ok("Infamy " + string_format(_G.infamy, 1, 1) + " (" + rep_infamy_tier_id(_G.infamy) + ")");
}

function crime_dev__cmd_jail(_a) {
    if (town_get(_a.town) == undefined) { con_error("no town '" + _a.town + "'"); return; }
    if (crime_bounty(_a.town) < 1) { con_error("no bounty in " + _a.town + " (try `bounty set " + _a.town + " 300`)"); return; }
    if (!crime_arrest(_a.town, "console")) con_error("already under arrest or in jail");
}

function crime_dev__cmd_escape(_a) {
    if (crime_jail_escape()) con_ok("escaped: +" + string(global.__crime.j_esc_heat) + " heat, +" + string(global.__crime.j_esc_bounty) + " bounty");
    else con_error("not in jail");
}

function crime_dev__cmd_evidence(_a) {
    var _G = global.__crime;
    var _keys = (_a.town != "") ? [_a.town] : variable_struct_get_names(_G.evidence);
    var _n = 0;
    for (var _i = 0; _i < array_length(_keys); _i++) {
        var _L = _G.evidence[$ _keys[_i]] ?? [];
        for (var _j = 0; _j < array_length(_L); _j++) { con_print(_keys[_i] + ": " + string(_L[_j].n) + " x " + _L[_j].def); _n += 1; }
    }
    con_ok(string(_n) + " evidence entries");
}

function crime_dev__cmd_hunters(_a) {
    var _G = global.__crime;
    var _st = crime_hunter_state();
    con_print("Empire bounty " + string(round(_st.bounty)) + ", heat " + string(round(_st.heat)) + ", eligible " + string(crime_hunter_eligible(_st.bounty, _st.heat, _st.last_min, clock_total()))
        + ", last known tile " + string(_G.lk.tx) + "," + string(_G.lk.ty));
    for (var _i = 0; _i < array_length(_G.hunters); _i++) {
        var _P = _G.hunters[_i];
        con_print("party " + string(_P.id) + " from " + _P.from + ": " + string(array_length(_P.ids)) + " people, " + _P.state + (_P.hostile ? " (hostile)" : "")
            + ", arrives in " + string(max(0, _P.eta - clock_total())) + " min, target tile " + string(_P.tx) + "," + string(_P.ty));
    }
    con_ok(string(array_length(_G.hunters)) + " parties");
}

function crime_dev__cmd_hunters_spawn(_a) {
    var _r = crime_hunter_spawn(clock_total());
    if (is_string(_r)) con_error(_r); else con_ok("party " + string(_r.id) + " of " + string(array_length(_r.ids)) + " sent from " + _r.from);
}

function crime_dev__cmd_table(_a) {
    var _tv = [0, 30, 60, 90];
    var _dv = [0, 50, 100];
    for (var _t = 0; _t < 4; _t++) {
        var _s = "Taint " + string(_tv[_t]) + ":";
        for (var _d = 0; _d < 3; _d++) {
            var _n = 0;
            for (var _i = 1; _i <= 1000; _i++) if (crime_susp_trial(_tv[_t], _dv[_d], _i, _a.seconds, 3, 2, 1.5)) _n += 1;
            _s += "  disguise " + string(_dv[_d]) + " = " + string(_n / 10) + "%";
        }
        con_print(_s);
    }
    con_ok("1000 observers each, " + string(_a.seconds) + " s, Cleric at 3 tiles, imperial town (detection x1.5)");
}

function crime_dev__cmd_susp(_a) {
    var _G = global.__crime;
    var _keys = variable_struct_get_names(_G.susp);
    for (var _i = 0; _i < array_length(_keys); _i++) {
        var _e = _G.susp[$ _keys[_i]];
        var _n = npc_get(_e.id);
        con_print("#" + string(_e.id) + " " + ((_n == undefined) ? "?" : _n.name + " (" + _n.job + ")") + ": " + string_format(_e.v, 1, 1));
    }
    con_ok("concealment " + string(_G.conceal) + " (0 hidden, 1 suspicious, 2 alerted, 3 exposed), taint " + stats_taint_band_id() + ", disguise " + string(stats_disguise_strength()));
}

function crime_dev__cmd_law(_a) {
    var _G = global.__crime;
    var _keys = variable_struct_get_names(_G.stand);
    array_sort(_keys, true);
    for (var _i = 0; _i < array_length(_keys); _i++) con_print("standing " + _keys[_i] + ": " + string(rep_standing(_keys[_i])) + " (" + rep_band(rep_standing(_keys[_i])) + ")");
    con_print("Infamy " + string_format(_G.infamy, 1, 1) + " (" + rep_infamy_tier_id(_G.infamy) + "), jail " + (_G.jail.active ? "in " + _G.jail.town : "no"));
    con_print("reports pending " + string(array_length(_G.reports)) + ", couriers " + string(array_length(_G.couriers)) + ", hunters " + string(array_length(_G.hunters)));
    con_print("committed " + string(_G.stats.committed) + ", witnessed " + string(_G.stats.witnessed) + ", filed " + string(_G.stats.filed)
        + ", dropped " + string(_G.stats.dropped) + ", arrests " + string(_G.stats.arrests) + ", jailed " + string(_G.stats.jailed)
        + ", daily hook max " + string_format(_G.stats.ms_max, 1, 2) + " ms");
    con_ok("hero in '" + _G.hero_town + "'");
}

// =====================================================================================
// Selftests
// =====================================================================================

/// @function selftest_register_law()
function selftest_register_law() {
    selftest_register("law.bands", law_test__bands);
    selftest_register("law.infamy_tiers", law_test__infamy);
    selftest_register("law.factions", law_test__factions);
    selftest_register("law.start", law_test__start);
    selftest_register("law.decay", law_test__decay);
    selftest_register("law.stage", law_test__stage);
    selftest_register("law.bounty_formula", law_test__bounty);
    selftest_register("law.delays", law_test__delays);
    selftest_register("law.jail_days", law_test__jail_days);
    selftest_register("law.apply", law_test__apply);
    selftest_register("law.reports", law_test__reports);
    selftest_register("law.courier", law_test__courier);
    selftest_register("law.culture", law_test__culture);
    selftest_register("law.save_roundtrip", law_test__save);
    selftest_register("law.disguise_table", law_test__table);
    selftest_register("law.suspicion", law_test__susp);
    selftest_register("law.disguise_break", law_test__break);
    selftest_register("law.hunters", law_test__hunters);
}

/// A town of the Empire (or any town) for tests.
function law_test__town(_faction) {
    var _ids = town_ids();
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _T = town_get(_ids[_i]);
        if (_T != undefined && _T.faction == _faction) return _T;
    }
    return undefined;
}

function law_test__bands() {
    assert_eq(rep_band(-100), "hated", "-100 is hated");
    assert_eq(rep_band(-60), "hated", "-60 is hated (<= -60)");
    assert_eq(rep_band(-59), "hostile", "-59 is hostile");
    assert_eq(rep_band(-30), "hostile", "-30 is hostile");
    assert_eq(rep_band(-29), "wary", "-29 is wary");
    assert_eq(rep_band(-10), "wary", "-10 is wary");
    assert_eq(rep_band(-9), "neutral", "-9 is neutral");
    assert_eq(rep_band(9), "neutral", "9 is neutral");
    assert_eq(rep_band(10), "friendly", "10 is friendly");
    assert_eq(rep_band(39), "friendly", "39 is friendly");
    assert_eq(rep_band(40), "trusted", "40 is trusted");
    assert_eq(rep_band(69), "trusted", "69 is trusted");
    assert_eq(rep_band(70), "revered", "70 is revered");
    return true;
}

function law_test__infamy() {
    assert_eq(rep_infamy_tier(0), 0, "0 is unknown");
    assert_eq(rep_infamy_tier(99), 0, "99 is unknown");
    assert_eq(rep_infamy_tier(100), 1, "100 is known");
    assert_eq(rep_infamy_tier(299), 1, "299 is known");
    assert_eq(rep_infamy_tier(300), 2, "300 is notorious");
    assert_eq(rep_infamy_tier(599), 2, "599 is notorious");
    assert_eq(rep_infamy_tier(600), 3, "600 is feared");
    assert_eq(rep_infamy_tier(999), 3, "999 is feared");
    assert_eq(rep_infamy_tier(1000), 4, "1000 is a calamity");
    assert_eq(rep_infamy_tier_id(450), "notorious", "tier ids");
    return true;
}

function law_test__factions() {
    assert_eq(actor_faction_relation("holy_empire", "outlaws"), ActorRel.HOSTILE, "Empire hates Outlaws");
    assert_eq(actor_faction_relation("holy_empire", "veiled_hand"), ActorRel.HOSTILE, "Empire hates the Veiled Hand");
    assert_eq(actor_faction_relation("commoners", "holy_empire"), ActorRel.FRIENDLY, "Commoners like the Empire");
    assert_eq(actor_faction_relation("commoners", "outlaws"), ActorRel.HOSTILE, "Commoners distrust Outlaws");
    assert_eq(actor_faction_relation("outlaws", "veiled_hand"), ActorRel.NEUTRAL, "Outlaws and the Veiled Hand are neutral");
    assert_eq(actor_faction_relation("monsters", "holy_empire"), ActorRel.HOSTILE, "monsters hate everybody");
    assert_eq(actor_faction_relation("player", "monsters"), ActorRel.HOSTILE, "Step 15 pairs are unchanged");
    assert_eq(actor_faction_relation("player", "commoners"), ActorRel.NEUTRAL, "the hero and commoners stay neutral");
    assert_eq(rep_faction_value("holy_empire", "veiled_hand"), -100, "matrix Empire / Veiled Hand");
    assert_eq(rep_faction_value("adventurers_guild", "outlaws"), -40, "matrix Guild / Outlaws");
    assert_eq(rep_faction_value("outlaws", "veiled_hand"), 10, "matrix Outlaws / Veiled Hand");
    assert_eq(rep_faction_value("commoners", "outlaws"), -30, "matrix Commoners / Outlaws");
    assert_eq(rep_faction_value("holy_empire", "monsters"), -100, "everything / monsters");
    return true;
}

function law_test__start() {
    var _keep = crime_export();
    crime_reset();
    assert_eq(rep_standing("holy_empire"), -40, "the hero starts as a fugitive of the Empire");
    assert_eq(rep_standing("outlaws"), 0, "everybody else starts at 0");
    assert_eq(rep_band(rep_standing("holy_empire")), "hostile", "-40 reads hostile");
    crime_import(_keep);
    return true;
}

function law_test__decay() {
    var _b = 400, _h = 20;
    for (var _d = 0; _d < 10; _d++) { var _r = crime_day_decay(_b, _h, false); _b = _r.bounty; _h = _r.heat; }
    assert_true(abs(_b - 343.9) < 1.0, "400 at heat 20 reads about 344 after 10 days, got " + string(_b));
    assert_eq(_h, 0, "heat 20 is gone after 10 days (3 a day)");
    var _r2 = crime_day_decay(400, 20, false);
    assert_eq(_r2.heat, 17, "heat falls 3 a day");
    assert_eq(crime_day_decay(400, 20, true).heat, 14, "heat falls 6 a day outside any jurisdiction");
    var _b2 = 400, _h2 = 40;
    for (var _k = 0; _k < 6; _k++) { var _q = crime_day_decay(_b2, _h2, false); _b2 = _q.bounty; _h2 = _q.heat; }
    assert_eq(_b2, 400, "the bounty does not decay while the heat is 25 or more (6 days: 40 -> 22)");
    assert_eq(_h2, 22, "heat 40 is 22 after 6 days");
    var _q7 = crime_day_decay(_b2, _h2, false);
    assert_true(_q7.bounty < 400, "the bounty decays once the heat is below 25");
    assert_eq(crime_day_decay(0.5, 0, false).bounty, 0, "a bounty that decays below half a crown is gone");
    return true;
}

function law_test__stage() {
    assert_eq(crime_stage_calc(0, 0, false, false), CrimeStage.NONE, "nothing wanted");
    assert_eq(crime_stage_calc(0, 8, true, false), CrimeStage.WARN, "a running warning");
    assert_eq(crime_stage_calc(10, 24, false, false), CrimeStage.NONE, "heat 24: guards do not act");
    assert_eq(crime_stage_calc(10, 25, false, false), CrimeStage.ARREST, "heat 25 with a bounty: arrest");
    assert_eq(crime_stage_calc(399, 99, false, false), CrimeStage.ARREST, "399 crowns is still an arrest");
    assert_eq(crime_stage_calc(400, 25, false, false), CrimeStage.ATTACK, "400 crowns: attack");
    assert_eq(crime_stage_calc(400, 20, false, false), CrimeStage.NONE, "400 crowns at heat 20: the guards have lost interest");
    assert_eq(crime_stage_calc(0, 0, false, true), CrimeStage.ATTACK, "resisting / a guard struck: attack");
    assert_eq(crime_stage_calc(50, 30, true, false), CrimeStage.ARREST, "a bounty outranks a warning");
    return true;
}

function law_test__bounty() {
    assert_eq(crime_bounty_for(crime_row("theft"), 0, 60), 100, "theft is 40 + item value");
    assert_eq(crime_bounty_for(crime_row("murder"), 5, 0), 550, "murder is 500 + 10 x victim level");
    assert_eq(crime_bounty_for(crime_row("assault"), 3, 0), 50, "assault is 50");
    assert_eq(crime_bounty_for(crime_row("trespass"), 0, 0), 10, "trespass is 10");
    assert_eq(crime_bounty_for(crime_row("arson"), 0, 0), 400, "arson is 400");
    assert_eq(crime_bounty_for(crime_row("grave_robbing"), 0, 0), 150, "grave-robbing is 150");
    assert_eq(crime_bounty_for(crime_row("heresy"), 0, 0), 250, "heresy is 250");
    assert_eq(crime_bounty_for(crime_row("summoning_in_town"), 0, 0), 200, "summoning in town is 200");
    assert_eq(array_length(crime_types()), 8, "the eight crimes of design section 12");
    return true;
}

function law_test__delays() {
    var _lo = 999, _hi = 0, _clo = 99999999, _chi = 0;
    for (var _i = 0; _i < 500; _i++) {
        var _d = crime_report_delay(1000 + _i, 5000 + _i * 7);
        _lo = min(_lo, _d); _hi = max(_hi, _d);
        var _c = crime_courier_delay("town_" + string(_i mod 9), 8000 + _i * 13);
        _clo = min(_clo, _c); _chi = max(_chi, _c);
    }
    assert_true(_lo >= 10 && _hi <= 60, "report delay stays in 10-60 minutes, got " + string(_lo) + "-" + string(_hi));
    assert_true(_hi - _lo > 30, "report delays spread over the range");
    assert_true(_clo >= 3 * CRIME_DAY && _chi <= 6 * CRIME_DAY, "courier delay stays in 3-6 days");
    assert_eq(crime_report_delay(77, 1234), crime_report_delay(77, 1234), "the delay is a pure function of (witness, minute)");
    return true;
}

function law_test__jail_days() {
    assert_eq(crime_jail_days(0), 1, "at least one day");
    assert_eq(crime_jail_days(50), 1, "50 crowns: one day");
    assert_eq(crime_jail_days(350), 3.5, "350 crowns: 3.5 days");
    assert_eq(crime_jail_days(600), 6, "600 crowns: 6 days");
    assert_eq(crime_jail_days(5000), 7, "at most seven days");
    return true;
}

function law_test__apply() {
    var _S = { bounty: 0, heat: 0, last_min: -1 };
    crime_apply(_S, crime_row("theft"), 100);
    assert_eq(_S.bounty, 100, "bounty added");
    assert_eq(_S.heat, 24, "theft adds severity 3 x 8 = 24 heat");
    crime_apply(_S, crime_row("murder"), 550);
    assert_eq(_S.heat, 96, "murder adds 72 heat");
    crime_apply(_S, crime_row("murder"), 550);
    assert_eq(_S.heat, 100, "heat is capped at 100");
    assert_eq(_S.bounty, 1200, "bounties add up");
    return true;
}

function law_test__reports() {
    var _keep = crime_export();
    var _G = global.__crime;
    crime_reset();
    var _T = law_test__town("commoners");
    if (_T == undefined) _T = law_test__town("holy_empire");
    assert_true(_T != undefined, "a town to test with");
    var _now = clock_total();
    // the witness does not exist (dead before reporting): no bounty
    array_push(_G.reports, { cid: "t1", w: 900000099, due: _now - 1, town: _T.id, type: "theft", amount: 100, notable: false });
    var _dropped = _G.stats.dropped;
    assert_eq(crime_reports_resolve(_now), 0, "a report of a witness who is gone files nothing");
    assert_eq(array_length(_G.reports), 0, "the report is removed");
    assert_eq(_G.stats.dropped, _dropped + 1, "it is counted as dropped");
    assert_eq(crime_bounty(_T.id), 0, "no bounty");
    // a not yet due report stays
    array_push(_G.reports, { cid: "t2", w: 900000098, due: _now + 30, town: _T.id, type: "theft", amount: 100, notable: false });
    assert_eq(crime_reports_resolve(_now), 0, "a report that is not due is kept");
    assert_eq(array_length(_G.reports), 1, "still waiting");
    // the witness dies: the report dies with them
    crime__on_npc_died({ npc_id: 900000098 });
    assert_eq(array_length(_G.reports), 0, "a dead witness takes the report along");
    crime_import(_keep);
    return true;
}

function law_test__courier() {
    var _keep = crime_export();
    var _G = global.__crime;
    crime_reset();
    var _T = law_test__town("holy_empire");
    if (_T == undefined) { crime_import(_keep); return true; }
    var _empire = 0;
    var _ids = town_ids();
    for (var _i = 0; _i < array_length(_ids); _i++) if (town_get(_ids[_i]).faction == "holy_empire") _empire += 1;
    var _now = clock_total();
    crime_set(_T.id, 400, 30);
    assert_eq(array_length(_G.couriers), 0, "400 crowns stays local");
    crime_set(_T.id, 600, 30);
    assert_eq(array_length(_G.couriers), _empire - 1, "600 crowns goes to every other Empire town");
    for (var _c = 0; _c < array_length(_G.couriers); _c++) {
        var _dt = _G.couriers[_c].at - _now;
        assert_true(_dt >= 3 * CRIME_DAY && _dt <= 6 * CRIME_DAY, "a courier needs 3-6 days");
    }
    if (_empire > 1) {
        var _to = _G.couriers[0].t;
        assert_eq(crime_bounty(_to), 0, "nothing arrived yet");
        crime__couriers_arrive(_now + 6 * CRIME_DAY + 1);
        assert_eq(crime_bounty(_to), 600, "the bounty arrived");
        assert_eq(array_length(_G.couriers), 0, "every courier arrived");
        assert_true(crime_heat(_to) >= 25, "the guards of that town act");
    }
    crime_import(_keep);
    return true;
}

function law_test__culture() {
    var _frontier = { mode: "tolerant", detection: 0.8, summoning: 0, heresy: "inquisitor" };
    var _imperial = { mode: "strict", detection: 1.5, summoning: 1.5, heresy: "enforced" };
    var _outlaw = { mode: "lawless", detection: 0, summoning: 0, heresy: "ignored" };
    var _heresy = crime_row("heresy");
    var _summon = crime_row("summoning_in_town");
    var _plain = [{ job: "guard" }];
    var _inq = [{ job: "guard" }, { job: "inquisitor" }];
    assert_true(crime__enforced(_heresy, _imperial, _plain, {}), "heresy is enforced in an imperial town");
    assert_true(!crime__enforced(_heresy, _frontier, _plain, {}), "frontier ignores heresy without an Inquisitor");
    assert_true(crime__enforced(_heresy, _frontier, _inq, {}), "frontier punishes heresy when an Inquisitor sees it");
    assert_true(!crime__enforced(_heresy, _outlaw, _inq, {}), "outlaw camps have no law");
    assert_true(crime__enforced(_summon, _imperial, _plain, {}), "summoning is a crime in imperial towns");
    assert_true(!crime__enforced(_summon, _frontier, _plain, {}), "frontier does not mind minions");
    assert_true(crime__enforced(_summon, _frontier, _plain, { minions_attack: true }), "frontier minds minions that attack");
    return true;
}

function law_test__save() {
    var _keep = crime_export();
    var _G = global.__crime;
    crime_reset();
    var _T = law_test__town("holy_empire");
    if (_T == undefined) { var _ids = town_ids(); _T = town_get(_ids[0]); }
    rep_standing_set("outlaws", 33);
    rep_standing_set("adventurers_guild", -12);
    rep_infamy_add(250);
    rep_notoriety_add(_T.id, 42);
    rep_deed_add(_T.id, -7);
    var _S = crime_town(_T.id);
    _S.bounty = 321; _S.heat = 41;
    array_push(_G.reports, { cid: "9", w: 900000097, due: clock_total() + 20, town: _T.id, type: "theft", amount: 80, notable: false });
    array_push(_G.couriers, { f: _T.id, t: _T.id, b: 321, at: clock_total() + 4 * CRIME_DAY });
    _G.evidence[$ _T.id] = [{ def: "test_item", n: 2 }];
    _G.jail = { active: false, town: "", ends: 0, bounty: 0, minutes: 0 };
    var _h1 = crime_hash();
    var _x = crime_export();
    var _json = json_stringify(_x);
    var _back = json_parse(_json);
    crime_reset();
    assert_true(crime_hash() != _h1, "a reset changes the state");
    crime_import(_back);
    assert_eq(crime_hash(), _h1, "the state survives a JSON round trip");
    assert_eq(crime_bounty(_T.id), 321, "bounty restored");
    assert_eq(rep_standing("outlaws"), 33, "standing restored");
    assert_eq(round(rep_infamy()), 250, "Infamy restored");
    assert_eq(round(rep_notoriety(_T.id)), 42, "notoriety restored");
    assert_eq(array_length(global.__crime.evidence[$ _T.id]), 1, "evidence restored");
    crime_import(_keep);
    return true;
}

function law_test__table() {
    var _tv = [0, 30, 60, 90];
    var _dv = [0, 50, 100];
    for (var _t = 0; _t < 4; _t++) {
        for (var _d = 0; _d < 3; _d++) {
            var _n = 0;
            for (var _i = 1; _i <= 1000; _i++) if (crime_susp_trial(_tv[_t], _dv[_d], _i, 20, 3, 2, 1.5)) _n += 1;
            var _want = crime_susp_odds(_tv[_t], _dv[_d], 2, 1.5, 20);
            assert_true(abs(_n / 1000 - _want) <= 0.03, "Taint " + string(_tv[_t]) + " disguise " + string(_dv[_d]) + ": " + string(_n / 10) + "% vs " + string(round(_want * 1000) / 10) + "%");
            if (_t == 0) assert_eq(_n, 0, "Taint 0 is never detected");
            if (_t == 2 && _d == 0) assert_true(_n >= 900, "Taint 60 without a disguise is seen 90 % of the time or more");
            if (_t == 2 && _d == 2) assert_true(_n <= 300, "Taint 60 with disguise 100 is seen 30 % of the time or less");
        }
    }
    assert_true(!crime_susp_trial(30, 0, 5, 20, 3, 0, 1.5), "a tainted hero is noticed only by Clerics and Inquisitors");
    assert_true(!crime_susp_trial(60, 0, 5, 20, 3, 0, 1.5), "a marked hero is not noticed by a plain townsperson");
    assert_true(crime_susp_trial(60, 0, 5, 60, 3, 1, 1.5), "a marked hero is noticed by a guard (given a minute)");
    assert_true(crime_susp_trial(90, 0, 5, 20, 3, 0, 1.5), "a defiled hero is noticed by anybody");
    assert_true(!crime_susp_trial(60, 0, 5, 20, 13, 2, 1.0), "marked is noticed within 8 tiles only");
    assert_true(crime_susp_rate(2, 0, 1, 3, 1) > crime_susp_rate(2, 0, 1, 2, 1), "an Inquisitor is sharper than a Cleric");
    return true;
}

function law_test__susp() {
    assert_eq(crime_conceal_of(0), CrimeConceal.HIDDEN, "0 is hidden");
    assert_eq(crime_conceal_of(39), CrimeConceal.HIDDEN, "39 is hidden");
    assert_eq(crime_conceal_of(40), CrimeConceal.SUSPICIOUS, "40 is suspicious");
    assert_eq(crime_conceal_of(70), CrimeConceal.ALERTED, "70 is alerted");
    assert_eq(crime_conceal_of(100), CrimeConceal.EXPOSED, "100 is exposed");
    assert_eq(crime_susp_kind({ job: "inquisitor", cls: "knight" }), 3, "inquisitor");
    assert_eq(crime_susp_kind({ job: "laborer", cls: "cleric" }), 2, "cleric class");
    assert_eq(crime_susp_kind({ job: "farmer", cls: "farmer" }), 0, "farmer");
    var _lo = 9, _hi = 0;
    for (var _i = 1; _i <= 300; _i++) { var _p = crime_susp_perception(_i); _lo = min(_lo, _p); _hi = max(_hi, _p); }
    assert_true(_lo >= 0.6 && _hi <= 1.4 && _hi - _lo > 0.7, "perception spreads over 0.6 .. 1.4");
    var _full = crime_susp_rate(2, 0, 1, 0, 1);
    assert_true(abs(crime_susp_rate(2, 100, 1, 0, 1) - _full * 0.2) < 0.0001, "disguise 100 cuts the rate to a fifth");
    assert_eq(crime_susp_radius(1, 1.5), 6, "tainted: 4 tiles x 1.5");
    return true;
}

function law_test__find(_id) {
    var _s = stats_disguise_sources();
    for (var _i = 0; _i < array_length(_s); _i++) if (_s[_i].id == _id) return _s[_i];
    return undefined;
}

function law_test__break() {
    var _G = global.__crime;
    stats_disguise_add("cloth:test_hood", 30, 0);
    stats_disguise_add("illusion_test", 70, 0);
    crime_disguise_break();
    assert_true(law_test__find("cloth:test_hood") == undefined, "clothing is gone after a witnessed fight or necromancy");
    var _ill = law_test__find("illusion_test");
    assert_true(_ill != undefined && _ill.strength == 35, "an illusion is halved");
    crime_disguise_break();
    assert_eq(law_test__find("illusion_test").strength, 35, "a second break does not halve again");
    crime_seen__restore(clock_total() + 5);
    var _back = law_test__find("illusion_test");
    assert_true(_back != undefined && _back.strength == 70, "after 5 game minutes the illusion is whole again");
    stats_disguise_remove("illusion_test");
    _G.halved = [];
    return true;
}

function law_test__hunters() {
    var _hit = 0;
    for (var _w = 0; _w < 1000; _w++) if (crime_hunter_roll(_w + 17)) _hit += 1;
    assert_true(abs(_hit / 1000 - 0.25) <= 0.03, "the weekly roll hits 25 % +- 3 %, got " + string(_hit / 10) + " %");
    var _now = 100 * CRIME_DAY;
    assert_true(crime_hunter_eligible(1200, 40, _now - 6 * CRIME_DAY, _now), "1,200 crowns, heat 40, a crime 6 days old");
    assert_true(!crime_hunter_eligible(1200, 40, _now - 4 * CRIME_DAY, _now), "not within 5 days of the crime");
    assert_true(!crime_hunter_eligible(999, 40, _now - 9 * CRIME_DAY, _now), "999 crowns is too little");
    assert_true(!crime_hunter_eligible(1200, 39, _now - 9 * CRIME_DAY, _now), "heat 39 is too cool");
    assert_true(crime_hunter_roll(5) == crime_hunter_roll(5), "the roll is a pure function of the week");
    return true;
}

