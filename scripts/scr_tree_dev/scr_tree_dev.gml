/// scr_tree_dev (IDE folder Debug) — Step 26 console: tree | tree learn <id> [rank] | tree reset | tree validate |
/// tree hash | tree grant <n> | tree stress <n> | tree system <name>. Docs: docs/systems/skill_tree.md.

/// @function tree_dev_init()
function tree_dev_init() {
    con_register("tree", "tree: points, ranks, systems, hash", tree_dev__cmd_summary);
    con_register("tree learn", "tree learn <id> [rank]: set a rank free (default max; the cost counts as granted)", tree_dev__cmd_learn,
        [{ name: "id", type: "string" }, { name: "rank", type: "int", optional: true, def: 99 }]);
    con_register("tree reset", "tree reset: refund every rank, free", tree_dev__cmd_reset);
    con_register("tree validate", "tree validate: re-run the validator on the loaded data", tree_dev__cmd_validate);
    con_register("tree hash", "tree hash: applied-state hash, fresh-recompute hash, registry readback", tree_dev__cmd_hash);
    con_register("tree grant", "tree grant <n>: extra skill points (counted as a grant)", tree_dev__cmd_grant, [{ name: "n", type: "int" }]);
    con_register("tree stress", "tree stress <n>: a synthetic tree of n nodes in one branch (0 = the real tree)", tree_dev__cmd_stress, [{ name: "n", type: "int" }]);
    con_register("tree system", "tree system <name>: register a system (planned nodes that need it go live)", tree_dev__cmd_system, [{ name: "name", type: "string" }]);
}

function tree_dev__cmd_summary(_a) {
    var _G = global.__tree;
    var _au = tree_audit();
    con_print("tree: " + string(tree_count()) + " nodes" + (_G.stress ? " (STRESS tree)" : "") + ", " + string(array_length(_G.errors)) + " errors, " + string(array_length(_G.warns)) + " warnings");
    con_print("points: earned " + string(_au.earned) + " + granted " + string(_au.granted) + " = spent " + string(_au.spent) + " + available " + string(_au.available) + (_au.ok ? " (ok)" : " (MISMATCH)"));
    var _br = tree_branches();
    for (var _b = 0; _b < array_length(_br); _b++)
        con_print("  " + _br[_b].id + ": " + string(array_length(tree_branch_nodes(_b))) + " nodes, spent " + string(tree_branch_spent(_G.ranks, _b)));
    var _nm = variable_struct_get_names(_G.ranks), _s = "";
    for (var _i = 0; _i < array_length(_nm); _i++) _s += ((_s == "") ? "" : ", ") + _nm[_i] + " " + string(_G.ranks[$ _nm[_i]]);
    con_print("ranks: " + ((_s == "") ? "none" : _s));
    var _sy = variable_struct_get_names(_G.systems);
    array_sort(_sy, true);
    var _t = "";
    for (var _k = 0; _k < array_length(_sy); _k++) _t += ((_t == "") ? "" : ", ") + _sy[_k];
    con_print("systems: " + _t);
    con_print("respec price " + string(tree_respec_price()) + " Souls per point, respecs " + string(_G.respec_count) + ", recomputes " + string(_G.recompute_n) + " (last " + string(_G.last_us) + " us)");
}

function tree_dev__cmd_learn(_a) {
    if (actor_player_hero() == undefined) { con_error("no hero"); return; }
    var _ix = tree_ix(_a.id);
    if (_ix < 0) { con_error("unknown node '" + _a.id + "' (tree)"); return; }
    tree_learn_free(_a.id, _a.rank);
    con_ok(_a.id + " rank " + string(tree_rank(_a.id)) + "/" + string(tree_node(_ix).max_rank));
    if (!tree__consistent(global.__tree.ranks)) con_warn("some learned node no longer meets its prerequisites (dev bypass)");
}

function tree_dev__cmd_reset(_a) {
    if (actor_player_hero() == undefined) { con_error("no hero"); return; }
    tree_reset_free();
    con_ok("tree reset, " + string(tree_points_available()) + " points available");
}

function tree_dev__cmd_validate(_a) {
    var _n = tree_validate();
    var _E = tree_errors(), _W = tree_warnings();
    for (var _i = 0; _i < array_length(_E); _i++) con_error(_E[_i]);
    for (var _j = 0; _j < array_length(_W); _j++) con_warn(_W[_j]);
    con_print("tree validate: " + string(_n) + " errors, " + string(array_length(_W)) + " warnings");
}

function tree_dev__cmd_hash(_a) {
    var _G = global.__tree;
    con_print("applied  " + tree_hash());
    con_print("fresh    " + tree_hash_of(_G.ranks));
    con_print("readback " + (tree_readback_ok() ? "ok" : "MISMATCH"));
}

function tree_dev__cmd_grant(_a) {
    if (!tree_grant(_a.n)) { con_error("no hero or 0 points"); return; }
    con_ok("granted " + string(_a.n) + ", available " + string(tree_points_available()));
}

function tree_dev__cmd_stress(_a) {
    tree_stress(max(0, _a.n));
    con_ok((_a.n > 0) ? ("stress tree: " + string(tree_count()) + " nodes in " + tree_branches()[0].id + " (open the tree with K)") : "real tree restored");
}

function tree_dev__cmd_system(_a) {
    if (tree_system_register(_a.name)) con_ok("system '" + _a.name + "' registered");
    else con_warn("already registered");
}
