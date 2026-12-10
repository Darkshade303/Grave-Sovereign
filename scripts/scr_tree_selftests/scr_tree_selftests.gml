/// scr_tree_selftests (IDE folder Magic) — Step 26 selftests (`tree.*`, `ui.tree_flow`). Synthetic trees are swapped in
/// (tree__build with a document) and always swapped out; the hero is a test actor on the private selftest map; the spell
/// book is swapped; the registries are recomputed from the real ranks at the end.

/// @function selftest_register_tree()
function selftest_register_tree() {
    selftest_register("tree.data", selftest_tree_data);
    selftest_register("tree.prereqs", selftest_tree_prereqs);
    selftest_register("tree.gates", selftest_tree_gates);
    selftest_register("tree.exclusion", selftest_tree_exclusion);
    selftest_register("tree.refund_blocking", selftest_tree_refund);
    selftest_register("tree.stage_history", selftest_tree_stage);
    selftest_register("tree.points_invariant", selftest_tree_points);
    selftest_register("tree.respec_costs", selftest_tree_respec);
    selftest_register("tree.planned_live", selftest_tree_planned);
    selftest_register("tree.effects", selftest_tree_effects);
    selftest_register("tree.idempotent_walk", selftest_tree_walk);
    selftest_register("tree.save_roundtrip", selftest_tree_save);
    selftest_register("tree.validator", selftest_tree_validator);
    selftest_register("tree.text", selftest_tree_text);
    selftest_register("ui.tree_flow", selftest_ui_tree_flow);
}

/// One synthetic node row; o overrides fields.
function selftest__tn(_id, _x, _y, _o = {}) {
    var _n = { id: _id, branch: "reanimation", x: _x, y: _y, icon: "", name: "", desc: "", name_raw: _id, max_rank: 1, cost: 1, status: "live",
               requires_system: "", requires_all: [], requires_any: [], excl_group: "", gate_points: 0, fmt: "int", effects: [] };
    var _k = variable_struct_get_names(_o);
    for (var _i = 0; _i < array_length(_k); _i++) _n[$ _k[_i]] = _o[$ _k[_i]];
    return _n;
}

/// Saves everything a test may change and starts from empty ranks; doc undefined keeps the real data.
function selftest__tree_swap(_doc) {
    var _G = global.__tree;
    var _k = { nodes: _G.nodes, by_id: _G.by_id, excl: _G.excl, dep: _G.dep, br_nodes: _G.br_nodes, errors: _G.errors, warns: _G.warns, ranks: _G.ranks,
               granted: _G.granted, tmp_spent: _G.tmp_spent, systems: _G.systems, real_ranks: _G.real_ranks, stress: _G.stress, pending: _G.pending_refund,
               book: global.__spell.book, pc: global.__pc.aid, souls: soul_count(), respec: _G.respec_count };
    var _sys = {};
    var _sn = variable_struct_get_names(_G.systems);
    for (var _i = 0; _i < array_length(_sn); _i++) _sys[$ _sn[_i]] = true;
    _G.systems = _sys;
    _G.ranks = {}; _G.granted = 0; _G.real_ranks = undefined; _G.stress = false; _G.pending_refund = 0; _G.respec_count = 0;
    global.__spell.book = spell__book_new();
    if (_doc != undefined) { log_set_expected(true); tree__build(_doc); log_set_expected(false); }
    return _k;
}

function selftest__tree_restore(_k) {
    var _G = global.__tree;
    log_set_expected(false);
    _G.nodes = _k.nodes; _G.by_id = _k.by_id; _G.excl = _k.excl; _G.dep = _k.dep; _G.br_nodes = _k.br_nodes; _G.errors = _k.errors; _G.warns = _k.warns;
    _G.ranks = _k.ranks; _G.granted = _k.granted; _G.tmp_spent = _k.tmp_spent; _G.systems = _k.systems; _G.real_ranks = _k.real_ranks; _G.stress = _k.stress;
    _G.pending_refund = _k.pending; _G.respec_count = _k.respec;
    global.__spell.book = _k.book;
    global.__pc.aid = _k.pc;
    soul_set(_k.souls);
    selftest__stats_cleanup();
    tree_recompute(false);          // registries back to the real ranks
}

/// A hero stand-in at a level (skill points per the Step 18 grants); returns the actor.
function selftest__tree_hero(_level) {
    var _a = selftest__stats_actor();
    stats_raise_level(_a, _level);
    global.__pc.aid = _a.aid;
    return _a;
}

function selftest_tree_data() {
    assert_eq(tree_count(), 225, "full tree node count (Step 28)");
    assert_eq(array_length(tree_errors()), 0, "no validation errors: " + ((array_length(tree_errors()) > 0) ? tree_errors()[0] : ""));
    assert_true(tree_ix("raise_dead") >= 0 && tree_ix("soul_harvest") >= 0, "both spells");
    var _rd = tree_node(tree_ix("raise_dead"));
    assert_true(array_length(_rd.req_all) == 0 && _rd.gate == 0, "Raise Dead is a root");
    assert_eq(_rd.cost[0], 1, "Raise Dead costs the very first point");
    var _gates = {};
    var _planned = 0, _live_spell = 0;
    for (var _i = 0; _i < tree_count(); _i++) {
        var _N = tree_node(_i);
        _gates[$ string(_N.gate)] = true;
        if (_N.planned) _planned += 1;
        for (var _j = _i + 1; _j < tree_count(); _j++) {
            var _O = tree_node(_j);
            if (_O.branch == _N.branch) assert_true(point_distance(_N.x, _N.y, _O.x, _O.y) >= 0.8, "no overlap " + _N.id + " / " + _O.id);
        }
    }
    assert_true(_gates[$ "0"] && _gates[$ "3"] && _gates[$ "7"] && _gates[$ "12"] && _gates[$ "18"] && _gates[$ "26"] && _gates[$ "34"], "gate tiers 0 / 3 / 7 / 12 / 18 / 26 / 34");
    assert_eq(_planned, 36, "36 planned nodes (they wait for systems)");
    for (var _b = 0; _b < array_length(tree_branches()); _b++) assert_true(array_length(tree_branch_nodes(_b)) >= 25, "every branch is filled: " + string(_b));
    assert_true(tree_node(tree_ix("swift_raising")).excl == tree_node(tree_ix("efficient_raising")).excl, "swift / efficient share an exclusion group");
    assert_eq(array_length(tree_gated_spells()), 45, "45 spells come from the tree (no spell is known at the start)");
    return true;
}

function selftest_tree_prereqs() {
    var _k = selftest__tree_swap({ nodes: [
        selftest__tn("a", 0, 0, { max_rank: 3 }),
        selftest__tn("b", 2, 0, { requires_all: ["a:2"] }),
        selftest__tn("c", 4, 0, { requires_any: ["a:3", "b"] }),
        selftest__tn("d", 6, 0, { requires_all: ["a", "b"] })] });
    try {
        var _R = {};
        assert_eq(tree_buy_check(_R, "a", 5), "", "root buys");
        assert_eq(tree_buy_check(_R, "b", 5), "req", "b needs a:2");
        assert_eq(tree_buy_check(_R, "zzz", 5), "unknown", "unknown id");
        _R[$ "a"] = 1;
        assert_eq(tree_buy_check(_R, "b", 5), "req", "a rank 1 is not enough");
        assert_eq(tree_node_name(tree_unmet_ref()), "a", "the unmet node is named");
        _R[$ "a"] = 2;
        assert_eq(tree_buy_check(_R, "b", 5), "", "a rank 2 is");
        assert_eq(tree_buy_check(_R, "c", 5), "any", "OR: neither alternative");
        _R[$ "b"] = 1;
        assert_eq(tree_buy_check(_R, "c", 5), "", "OR: b is enough");
        _R[$ "b"] = 0; _R[$ "a"] = 3;
        assert_eq(tree_buy_check(_R, "c", 5), "", "OR: a:3 is enough");
        assert_eq(tree_buy_check(_R, "d", 5), "req", "AND: b missing");
        _R[$ "b"] = 1;
        assert_eq(tree_buy_check(_R, "d", 5), "", "AND: both");
        _R[$ "d"] = 1;
        assert_eq(tree_buy_check(_R, "d", 5), "maxed", "max rank");
        _R[$ "d"] = 0;
        assert_eq(tree_buy_check(_R, "d", 0), "points", "no points");
    } finally { selftest__tree_restore(_k); }
    return true;
}

function selftest_tree_gates() {
    var _k = selftest__tree_swap({ nodes: [
        selftest__tn("r", 0, 0, { max_rank: 3, cost: [1, 1, 2] }),
        selftest__tn("g", 3, 0, { gate_points: 3, requires_all: ["r"] })] });
    try {
        var _R = {};
        _R[$ "r"] = 1;
        assert_eq(tree_buy_check(_R, "g", 9), "gate", "1 of 3 branch points");
        _R[$ "r"] = 2;
        assert_eq(tree_buy_check(_R, "g", 9), "gate", "2 of 3");
        _R[$ "r"] = 3;      // 1 + 1 + 2 = 4 points in the branch
        assert_eq(tree_buy_check(_R, "g", 9), "", "4 >= 3 opens it");
        // the gate counts points spent in the branch EXCLUDING the node itself
        _R[$ "g"] = 1;
        assert_eq(tree_buy_check(_R, "g", 9), "maxed", "learned and maxed");
        // refunding the last rank of r leaves 2 other points: g (gate 3) would no longer qualify
        assert_eq(tree_refund_check(_R, "r"), "g", "the gate blocks the refund and names the node");
        _R[$ "g"] = 0;
        assert_eq(tree_refund_check(_R, "r"), "", "free once g is gone");
        assert_eq(_R[$ "r"], 3, "the check restores the ranks");
    } finally { selftest__tree_restore(_k); }
    return true;
}

function selftest_tree_exclusion() {
    var _k = selftest__tree_swap({ nodes: [
        selftest__tn("root", 0, 0),
        selftest__tn("e1", 2, 0, { max_rank: 2, excl_group: "x", requires_all: ["root"] }),
        selftest__tn("e2", 2, 1, { excl_group: "x", requires_all: ["root"] }),
        selftest__tn("child", 4, 0, { requires_all: ["e1:2"] })] });
    try {
        var _h = selftest__tree_hero(10);
        var _S = tree_stage_new();
        assert_eq(tree_stage_buy(_S, "root"), "", "root");
        assert_eq(tree_stage_buy(_S, "e1"), "", "e1");
        assert_eq(tree_stage_buy(_S, "e2"), "excl", "e2 excluded while e1 holds ranks");
        assert_eq(tree_node_name(tree_unmet_ref()), "e1", "names the holder");
        assert_eq(tree_excl_holder(_S.ranks, "e2"), "e1", "holder");
        // swap: refund e1, buy e2 as ONE staged change
        var _n0 = array_length(_S.hist);
        assert_eq(tree_stage_swap(_S, "e2"), "", "swap");
        assert_eq(array_length(_S.hist), _n0 + 1, "one history entry");
        assert_eq(_S.ranks[$ "e1"], 0, "e1 refunded");
        assert_eq(_S.ranks[$ "e2"], 1, "e2 bought");
        assert_true(tree_stage_undo(_S), "undo");
        assert_eq(_S.ranks[$ "e1"], 1, "undo restores e1");
        assert_eq(_S.ranks[$ "e2"], 0, "undo removes e2");
        // a dependant of the holder refuses the swap, and nothing changes
        assert_eq(tree_stage_buy(_S, "e1"), "", "e1 rank 2");
        assert_eq(tree_stage_buy(_S, "child"), "", "child");
        var _h0 = array_length(_S.hist);
        var _why = tree_stage_swap(_S, "e2");
        assert_true(_why != "", "swap refused: child needs e1:2 (" + _why + ")");
        assert_eq(_S.ranks[$ "e1"], 2, "ranks unchanged after a refused swap");
        assert_eq(array_length(_S.hist), _h0, "history unchanged");
    } finally { selftest__tree_restore(_k); }
    return true;
}

function selftest_tree_refund() {
    var _k = selftest__tree_swap({ nodes: [
        selftest__tn("a", 0, 0, { max_rank: 2 }),
        selftest__tn("b", 2, 0, { requires_all: ["a:2"] }),
        selftest__tn("c", 4, 0, { requires_all: ["b"], gate_points: 3 })] });
    try {
        var _R = {};
        _R[$ "a"] = 2; _R[$ "b"] = 1; _R[$ "c"] = 1;
        assert_eq(tree_refund_check(_R, "a"), "b", "a:2 is needed by b");
        assert_eq(tree_refund_check(_R, "c"), "", "c has no dependants");
        assert_eq(_R[$ "a"], 2, "the check restores the ranks");
        assert_eq(tree_refund_check(_R, "b"), "c", "c needs b");
        _R[$ "c"] = 0;
        assert_eq(tree_refund_check(_R, "b"), "", "b free once c is gone");
        assert_eq(tree_refund_check(_R, "c"), "none", "nothing to refund");
        // the gate blocks too: c (gate 3) holds while a + b give 3 points; dropping a rank of a drops below it AND breaks b
        _R[$ "c"] = 1;
        assert_eq(tree_refund_check(_R, "a"), "b", "first blocker in node order");
    } finally { selftest__tree_restore(_k); }
    return true;
}

function selftest_tree_stage() {
    var _k = selftest__tree_swap({ nodes: [selftest__tn("a", 0, 0, { max_rank: 3 }), selftest__tn("b", 2, 0, { requires_all: ["a"] })] });
    try {
        var _h = selftest__tree_hero(6);
        var _S = tree_stage_new();
        var _p0 = tree_stage_points(_S);
        assert_eq(_p0, tree_points_earned(6), "all points free at the start");
        tree_stage_buy(_S, "a"); tree_stage_buy(_S, "a"); tree_stage_buy(_S, "b");
        assert_eq(tree_stage_points(_S), _p0 - 3, "three points staged");
        assert_true(tree_stage_dirty(_S), "dirty");
        assert_eq(tree_stage_refund(_S, "a"), "", "a: 2 -> 1 is fine, b only needs a:1");
        assert_eq(tree_stage_refund(_S, "a"), "b", "a: 1 -> 0 would orphan b");
        tree_stage_reset(_S);
        assert_true(!tree_stage_dirty(_S), "reset is clean");
        assert_eq(tree_stage_points(_S), _p0, "reset gives the points back");
        tree_stage_buy(_S, "a"); tree_stage_buy(_S, "a"); tree_stage_buy(_S, "b");
        assert_true(tree_stage_undo(_S), "undo b");
        assert_eq(_S.ranks[$ "b"], 0, "b gone");
        assert_true(tree_stage_redo(_S), "redo b");
        assert_eq(_S.ranks[$ "b"], 1, "b back");
        assert_true(!tree_stage_redo(_S), "nothing more to redo");
        tree_stage_undo(_S);
        tree_stage_buy(_S, "a");
        assert_true(!tree_stage_redo(_S), "a new change clears redo");
        tree_stage_reset(_S);
        // commit: points and ranks change once
        tree_stage_buy(_S, "a"); tree_stage_buy(_S, "a");
        assert_eq(tree_stage_commit(_S), "", "commit");
        assert_eq(tree_rank("a"), 2, "live rank");
        assert_eq(tree_points_available(), _p0 - 2, "points spent");
        assert_true(!tree_stage_dirty(_S), "the stage is clean after the commit");
        assert_true(tree_audit().ok, "invariant after commit");
    } finally { selftest__tree_restore(_k); }
    return true;
}

function selftest_tree_points() {
    assert_eq(tree_points_earned(1), 0, "level 1");
    assert_eq(tree_points_earned(2), 1, "level 2");
    assert_eq(tree_points_earned(5), 4, "level 5: 4 points");
    assert_eq(tree_points_earned(10), 10, "level 10: 9 + the 10th bonus");
    assert_eq(tree_points_earned(100), 109, "level 100: 109 (Step 18)");
    var _k = selftest__tree_swap(undefined);
    try {
        for (var _lv = 1; _lv <= 40; _lv += 13) {
            selftest__stats_cleanup();
            var _h = selftest__tree_hero(_lv);
            assert_eq(tree_points_available(), tree_points_earned(_lv), "Step 18 grants == formula at level " + string(_lv));
        }
        selftest__stats_cleanup();
        var _h2 = selftest__tree_hero(30);
        tree_learn_free("raise_dead", 1);
        tree_learn_free("command_training", 3);
        assert_true(tree_audit().ok, "dev learning keeps the invariant (cost counted as granted)");
        assert_true(tree_grant(5), "grant");
        assert_true(tree_audit().ok, "grant keeps the invariant");
        var _S = tree_stage_new();
        assert_eq(tree_stage_buy(_S, "bone_servants_1"), "", "buy");
        assert_eq(tree_stage_commit(_S), "", "commit");
        assert_true(tree_audit().ok, "invariant after a commit");
    } finally { selftest__tree_restore(_k); }
    return true;
}

function selftest_tree_respec() {
    var _k = selftest__tree_swap(undefined);
    try {
        var _h = selftest__tree_hero(12);
        assert_eq(tree_points_available(), 12, "12 points at level 12");
        tree_learn_free("raise_dead", 1);
        tree_learn_free("command_training", 2);                 // 3 points spent
        // price table
        global.__tree.cfg.respec_free = 10;
        assert_eq(tree_price_of(3), 3 * ceil(12 / 5), "level 12: ceil(12 / 5) = 3 Souls per point");
        var _S = tree_stage_new();
        assert_eq(tree_stage_refund(_S, "command_training"), "", "stage a refund of 1 point");
        assert_eq(tree_stage_refunded(_S), 1, "one refunded point");
        soul_set(0);
        assert_eq(tree_stage_commit(_S), "souls", "no Souls: refused");
        assert_eq(tree_rank("command_training"), 2, "nothing changed");
        soul_set(100);
        var _pts = tree_points_available();
        assert_eq(tree_stage_commit(_S), "", "with Souls");
        assert_eq(soul_count(), 100 - 3, "3 Souls paid for one point");
        assert_eq(tree_points_available(), _pts + 1, "the point came back");
        // reset all = the sum
        assert_eq(tree_reset_cost(), tree_spent(global.__tree.ranks) * 3, "reset all price");
        // free up to level 10
        selftest__stats_cleanup();
        var _h2 = selftest__tree_hero(10);
        tree_learn_free("raise_dead", 1);
        var _S2 = tree_stage_new();
        tree_stage_clear_all(_S2);
        soul_set(0);
        assert_eq(tree_respec_price(), 0, "free at level 10");
        assert_eq(tree_stage_commit(_S2), "", "free respec");
        assert_eq(tree_rank("raise_dead"), 0, "refunded");
        assert_true(!spell_knows("raise_dead"), "the spell is forgotten");
    } finally { selftest__tree_restore(_k); }
    return true;
}

function selftest_tree_planned() {
    var _k = selftest__tree_swap({ nodes: [
        selftest__tn("root", 0, 0),
        selftest__tn("pl", 2, 0, { status: "planned", requires_system: "zz_test_sys", requires_all: ["root"],
            effects: [{ kind: "system_perk", perk: "zz_perk", values: [1] }] })] });
    try {
        var _R = {};
        _R[$ "root"] = 1;
        assert_eq(tree_buy_check(_R, "pl", 5), "planned", "grey until the system exists");
        var _ev = tree_eval_create();
        tree_eval(_R, 5, _ev);
        assert_eq(_ev.state[1], TreeState.PLANNED, "state planned");
        assert_true(string_pos("Requires", tree_reason_text("planned", -1, 1)) > 0 || data_text_has("tree.reason.planned"), "reason text");
        assert_true(tree_system_register("zz_test_sys"), "register");
        assert_eq(tree_buy_check(_R, "pl", 5), "", "live without a restart");
        tree_eval(_R, 5, _ev);
        assert_eq(_ev.state[1], TreeState.AVAILABLE, "state available");
        global.__tree.ranks[$ "root"] = 1; global.__tree.ranks[$ "pl"] = 1;
        tree_recompute(false);
        assert_true(tree_has_perk("zz_perk"), "perk applied once live");
        tree_system_unregister("zz_test_sys");
        assert_true(!tree_has_perk("zz_perk"), "perk gone when the system is not there");
    } finally { selftest__tree_restore(_k); }
    return true;
}

function selftest_tree_effects() {
    var _k = selftest__tree_swap(undefined);
    try {
        var _h = selftest__tree_hero(40);
        var _cmd0 = actor_get_stat(_h, "command");
        // capacity, limit, strength, level cap through the legion registry
        tree_learn_free("raise_dead", 1);
        tree_learn_free("bone_servants_1", 2);
        tree_learn_free("greater_binding_1", 1);
        tree_learn_free("sturdy_bones_1", 3);
        tree_learn_free("growing_dead", 2);
        assert_eq(legion_bonus("capacity"), 2, "Bone Servants x2: capacity +2");
        assert_eq(legion_bonus("active_limit"), 1, "active limit +1");
        assert_near(legion_bonus("minion_hp_pct"), 0.15, 0.000001, "+15 % minion health");
        assert_eq(legion_bonus("level_cap"), 4, "level cap +4");
        // stat stack: Command +3, one aggregated modifier
        tree_learn_free("command_training", 3);
        assert_near(actor_get_stat(_h, "command"), _cmd0 + 3, 0.0001, "Command +3");
        assert_eq(stats_mod_count_prefix(_h, "tree:"), 1, "one aggregated modifier for the stat");
        // spell unlock + spell modifiers
        assert_true(spell_knows("raise_dead"), "Raise Dead known through the tree");
        assert_true(!spell_knows("soul_harvest"), "Soul Harvest not yet");
        var _base = spell_resolve("raise_dead", 1);
        tree_learn_free("swift_raising", 2);
        tree_learn_free("reanimators_study", 2);
        var _R = spell_book_resolve("raise_dead");
        assert_near(_R.time_s, _base.time_s * 0.8, 0.0001, "cast time -20 %");
        assert_near(_R.extra[$ "xp_bonus"], 0.4, 0.0001, "extra.xp_bonus +40 %");
        assert_near(_R.cost.mana, _base.cost.mana, 0.0001, "mana cost untouched");
        // hotbar slot cleared with the spell, level and XP kept
        spell_set_level("raise_dead", 3);
        assert_true(spell_hotbar_set(7, "raise_dead"), "on the hotbar");
        tree_reset_free();
        assert_eq(legion_bonus("capacity"), 0, "capacity gone");
        assert_near(actor_get_stat(_h, "command"), _cmd0, 0.0001, "Command back");
        assert_eq(stats_mod_count_prefix(_h, "tree:"), 0, "no tree modifiers left");
        assert_true(!spell_knows("raise_dead"), "spell unknown again");
        assert_eq(spell_hotbar_get(7), "", "hotbar slot cleared");
        assert_eq(spell_level("raise_dead"), 3, "spell level kept");
        assert_eq(spell_mod_count_prefix("tree:"), 0, "no spell modifiers left");
        assert_true(tree_readback_ok(), "registries match the ranks");
    } finally { selftest__tree_restore(_k); }
    return true;
}

function selftest_tree_walk() {
    var _k = selftest__tree_swap(undefined);
    try {
        var _h = selftest__tree_hero(100);
        soul_set(100000);
        tree_recompute(false);          // the applied hash is still the real game's tree until something is recomputed
        var _r = rng_stream_create("st_tree_walk", 4242);
        var _n = tree_count();
        for (var _step = 0; _step < 200; _step++) {
            var _S = tree_stage_new();
            var _i = rng_int(_r, 0, _n - 1);
            var _buy = rng_chance(_r, 0.65);
            var _id = tree_node(_i).id;
            if (_buy) tree_stage_buy(_S, _id); else tree_stage_refund(_S, _id);
            tree_stage_commit(_S);
            assert_eq(tree_hash(), tree_hash_of(global.__tree.ranks), "hash after step " + string(_step));
            if (_step mod 20 == 0) assert_true(tree_readback_ok(), "registries at step " + string(_step));
            assert_true(tree_audit().ok, "invariant at step " + string(_step));
        }
        var _before = tree_hash();
        var _copy = {};
        var _nm = variable_struct_get_names(global.__tree.ranks);
        for (var _j = 0; _j < array_length(_nm); _j++) _copy[$ _nm[_j]] = global.__tree.ranks[$ _nm[_j]];
        tree_recompute(false);
        assert_eq(tree_hash(), _before, "a second recompute changes nothing");
        // a fresh recompute from a copy of the ranks gives the same state
        global.__tree.ranks = _copy;
        tree_recompute(false);
        assert_eq(tree_hash(), _before, "fresh recompute equals the walked state");
        assert_true(tree_readback_ok(), "registries after the fresh recompute");
        assert_true(stats_mod_count_prefix(_h, "tree:") <= 64, "within the 64-modifier cap");
        // timing: 250 nodes must recompute in a couple of ms (reported, asserted loosely)
        tree_stress(250);
        for (var _sn = 0; _sn < tree_count(); _sn++) global.__tree.ranks[$ tree_node(_sn).id] = 3;
        var _t0 = get_timer();
        for (var _q = 0; _q < 20; _q++) tree_recompute(false);
        var _us = (get_timer() - _t0) / 20;
        tree_stress(0);
        assert_true(_us < 6000, "recompute of 250 nodes took " + string(_us) + " us (budget 2000, VM tolerance 6000)");
    } finally { tree_stress(0); selftest__tree_restore(_k); }
    return true;
}

function selftest_tree_save() {
    var _k = selftest__tree_swap(undefined);
    try {
        var _h = selftest__tree_hero(30);
        tree_learn_free("raise_dead", 1);
        tree_learn_free("bone_servants_1", 3);
        tree_learn_free("command_training", 2);
        var _hash = tree_hash();
        var _d = json_parse(json_stringify(tree__save()));         // through JSON like a real save
        assert_eq(_d.spent, 6, "spent saved");
        // load into a clean tree
        global.__tree.ranks = {}; tree_recompute(false);
        tree__load(_d, undefined);
        tree__fixup();
        assert_eq(tree_rank("bone_servants_1"), 3, "rank restored");
        assert_eq(tree_hash(), _hash, "same hash after the round trip");
        assert_true(spell_knows("raise_dead"), "spell known from the tree after load");
        // a removed node id: its points come back, the rest stays
        var _avail = tree_points_available();
        var _d2 = json_parse(json_stringify(_d));
        _d2.ranks[$ "ghost_node"] = 2;
        _d2.spent += 5;
        log_set_expected(true);
        tree__load(_d2, undefined);
        tree__fixup();
        log_set_expected(false);
        assert_eq(tree_rank("ghost_node"), 0, "unknown id dropped");
        assert_eq(tree_points_available(), _avail + 5, "its points were refunded");
        assert_eq(tree_hash(), _hash, "the rest is intact");
        // absent module = empty tree
        tree__load(undefined, undefined);
        tree__fixup();
        assert_eq(tree_spent(global.__tree.ranks), 0, "new game: no ranks");
        assert_true(!spell_knows("raise_dead"), "and no spell");
        // an older save listed Raise Dead as known: the spell book drops it, the tree decides
        var _sb = spell__save();
        array_push(_sb.known, "raise_dead");
        spell__load(json_parse(json_stringify(_sb)), undefined);
        assert_true(!spell_knows("raise_dead"), "old save: tree-gated spell not known by itself");
    } finally { selftest__tree_restore(_k); }
    return true;
}

function selftest_tree_validator() {
    var _errs = function(_doc) {
        var _k = selftest__tree_swap(_doc);
        var _e = [];
        for (var _i = 0; _i < array_length(global.__tree.errors); _i++) array_push(_e, global.__tree.errors[_i]);
        var _w = [];
        for (var _j = 0; _j < array_length(global.__tree.warns); _j++) array_push(_w, global.__tree.warns[_j]);
        selftest__tree_restore(_k);
        return { e: _e, w: _w };
    };
    var _has = function(_list, _txt) { for (var _i = 0; _i < array_length(_list); _i++) if (string_pos(_txt, _list[_i]) > 0) return true; return false; };
    var _r = _errs({ nodes: [selftest__tn("a", 0, 0, { requires_all: ["b"] }), selftest__tn("b", 2, 0, { requires_all: ["a"] })] });
    assert_true(_has(_r.e, "cycle"), "cycle reported");
    _r = _errs({ nodes: [selftest__tn("a", 0, 0), selftest__tn("b", 2, 0, { gate_points: 50 })] });
    assert_true(_has(_r.e, "unreachable"), "gate that can never be met");
    _r = _errs({ nodes: [selftest__tn("a", 0, 0), selftest__tn("b", 2, 0, { requires_all: ["a:3"] })] });
    assert_true(_has(_r.e, "unreachable"), "min rank above the prerequisite's max rank");
    _r = _errs({ nodes: [selftest__tn("a", 0, 0), selftest__tn("a", 2, 0)] });
    assert_true(_has(_r.e, "duplicate"), "duplicate id");
    _r = _errs({ nodes: [selftest__tn("a", 0, 0), selftest__tn("b", 0.3, 0.2)] });
    assert_true(_has(_r.e, "overlap"), "layout overlap");
    _r = _errs({ nodes: [selftest__tn("a", 0, 0, { excl_group: "g" }), selftest__tn("b", 2, 0)] });
    assert_true(_has(_r.e, "single node"), "single-node exclusion group");
    _r = _errs({ nodes: [selftest__tn("a", 0, 0, { gate_points: 1 }), selftest__tn("b", 2, 0, { gate_points: 1 })] });
    assert_true(_has(_r.e, "no root"), "no root");
    _r = _errs({ nodes: [selftest__tn("a", 0, 0, { max_rank: 3, cost: [1, 2] })] });
    assert_true(_has(_r.e, "cost array"), "max_rank / cost mismatch");
    _r = _errs({ nodes: [selftest__tn("a", 0, 0, { status: "planned", requires_system: "no_such_system" })] });
    assert_true(_has(_r.w, "unknown requires_system"), "unknown system is a warning");
    _r = _errs({ nodes: [selftest__tn("a", 0, 0, { effects: [{ kind: "stat_mod", stat: "no_such_stat", mode: "add", values: [1] }, { kind: "unlock_spell", spell: "no_spell", values: [1] }] })] });
    assert_true(_has(_r.e, "no_such_stat") && _has(_r.e, "no_spell"), "missing stat and spell");
    _r = _errs({ nodes: [selftest__tn("a", 0, 0, { icon: "icons/none/missing" })] });
    assert_true(_has(_r.e, "not an art frame"), "missing icon");
    _r = _errs(undefined);
    assert_eq(array_length(_r.e), 0, "the real data is clean");
    return true;
}

function selftest_tree_text() {
    assert_eq(tree_format_value(0.08, "pct"), "+8%", "pct");
    assert_eq(tree_format_value(-0.1, "pct"), "-10%", "negative pct");
    assert_eq(tree_format_value(2, "int"), "+2", "int");
    var _ix = tree_ix("command_training");
    assert_eq(tree_value_text(_ix, 0), "+0", "rank 0");
    assert_eq(tree_value_text(_ix, 2), "+2", "rank 2");
    var _d = tree_desc(_ix, 2);
    assert_true(string_pos("{", _d) == 0 && string_pos("+2", _d) > 0 && string_pos("+3", _d) > 0, "tokens filled: " + _d);
    var _sv = tree_ix("sturdy_bones_1");
    assert_eq(tree_value_text(_sv, 1), "+5%", "+5 %");
    assert_eq(tree_value_text(_sv, 2), "+10%", "+10 %");
    return true;
}

function selftest_ui_tree_flow() {
    var _k = selftest__tree_swap(undefined);
    var _S = undefined;
    try {
        var _h = selftest__tree_hero(6);
        _S = ui_tree_screen();
        var _M = _S.data;
        ui_tree__build(_S);
        ui__layout_screen(_S, 960, 540);
        assert_true(_M.canvas.ww > 100 && _M.canvas.wh > 60, "canvas has room");
        ui_tree__update(_S, DT);
        assert_true(_M.focus_ix >= 0 && tree_node(_M.focus_ix).id == "raise_dead", "starts on the root");
        // click Raise Dead, Confirm
        ui_tree__click_node(_S, _M, tree_ix("raise_dead"), 1);
        ui_tree__update(_S, DT);
        assert_true(tree_stage_dirty(_M.stage), "staged");
        assert_eq(_M.ev.state[tree_ix("raise_dead")], TreeState.MAXED, "shown as maxed");
        assert_eq(_M.ev.state[tree_ix("soul_harvest")], TreeState.AVAILABLE, "its dependant opens");
        assert_true(!spell_knows("raise_dead"), "not applied before Confirm");
        assert_true(ui_tree__commit(_S), "confirm");
        assert_true(spell_knows("raise_dead"), "castable after Confirm");
        // every tab exists; empty ones show the note, no errors
        for (var _b = 0; _b < array_length(tree_branches()); _b++) {
            ui_tree__select_branch(_M, _b);
            ui_tree__update(_S, DT);
        }
        // hit test: a node under its own centre
        ui_tree__select_branch(_M, 0);
        ui_tree__update(_S, 1);
        var _cv = _M.canvas;
        var _N = tree_node(tree_ix("raise_dead"));
        var _gx = _cv.wx + _cv.ww * 0.5 + (_N.x * UI_TREE_CELL + 24 - _M.cx) * _M.zoom, _gy = _cv.wy + _cv.wh * 0.5 + (_N.y * UI_TREE_CELL + 24 - _M.cy) * _M.zoom;
        assert_eq(ui_tree__hit(_M, _cv, _gx, _gy), tree_ix("raise_dead"), "hit test");
    } finally {
        if (_S != undefined) ui_tree__on_pop(_S);
        selftest__tree_restore(_k);
    }
    return true;
}
