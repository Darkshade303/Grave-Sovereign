// scr_tree (IDE folder Magic) — Step 26: the skill tree engine. Data `data/skill_tree.json` (docs/schemas/skill_tree.md),
// pure rank rules (prerequisites, gates, exclusion groups, refund blocking), staged changes, the idempotent
// recompute that re-applies every effect from `ranks` alone, points, respec price, planned -> live systems,
// the save module `skill_tree`. UI: scr_tree_ui. Console + selftests: scr_tree_dev / scr_tree_selftests.
// Effects only reach other systems through their public hooks: stats_mod_* (stat stack), spell_mod_* /
// spell_source_set (scr_spell), legion_bonus_set (scr_legion), and the passive / perk tables read here.
// Docs: docs/systems/skill_tree.md.

#macro TREE_OWNER    "tree"
#macro TREE_FILE     "data/skill_tree.json"
#macro TREE_SRC      "tree:"

/// Node display states (order = art frame order `tree/frame/<state>`).
enum TreeState { LOCKED, AVAILABLE, LEARNED, MAXED, EXCLUDED, PLANNED }

// =====================================================================================
// Init / data
// =====================================================================================

/// @function tree_init(cfg)
/// @description Boot, after spell_init + legion_init (module `skill_tree`, after `stats`, `spellbook`, `player`).
///              cfg = balance `tree`.
function tree_init(_cfg) {
    var _c = is_struct(_cfg) ? _cfg : {};
    global.__tree = {
        cfg: {
            respec_free: data_get(_c, "respec_free_until", data_bal("progression.respec_free_until", 10)),
            respec_div: max(1, data_get(_c, "respec_souls_div", data_bal("progression.respec_souls_div", 5))),
            known_systems: data_get(_c, "known_systems", []),
            overlap: data_get(_c, "overlap_cells", 0.8),
            max_rank: data_get(_c, "max_rank", 5),
            tier_lv: data_get(_c, "skill_from_level", data_bal("progression.skill_from_level", 2)),
            per_level: data_get(_c, "skill_points", data_bal("progression.skill_points", 1)),
            tenth_every: data_get(_c, "tenth_every", data_bal("progression.tenth_every", 10)),
            tenth_pts: data_get(_c, "tenth_skill_points", data_bal("progression.tenth_skill_points", 1))
        },
        nodes: [], by_id: {}, branches: [], br_ix: {}, br_nodes: [], excl: {}, dep: [],
        systems: {}, ranks: {}, real_ranks: undefined, granted: 0, respec_count: 0, ver: 0,
        passives: {}, perks: {}, applied: undefined, applied_leg: [], hash: "", hero_seen: -1, pending_refund: 0,
        errors: [], warns: [], tmp_ref: -1, tmp_spent: [], recompute_n: 0, last_us: 0, stress: false,
        ev_changed: { id: "", rank: 0 }
    };
    tree__build(undefined);
    tree_system_register("spells", true);
    tree_system_register("legion", true);
    tree_system_register("corpses", true);
    tree_system_register("stats", true);
    tree_system_register("possess", true);      // Step 47
    evt_on("level_up", TREE_OWNER, tree__on_level_up);
    save_register("skill_tree", 1, tree__save, tree__load, tree__migrate, 145, ["stats", "spellbook", "player"]);
    save_register_fixup("skill_tree", tree__fixup);
}

/// @function tree_shutdown()
function tree_shutdown() {
    if (!variable_global_exists("__tree") || global.__tree == undefined) return;
    evt_off_owner(TREE_OWNER);
    global.__tree = undefined;
}

/// Compiles the document (the file, or a generated one for `tree stress`) into nodes + lookup tables and validates.
function tree__build(_doc_in) {
    var _G = global.__tree;
    _G.nodes = []; _G.by_id = {}; _G.excl = {}; _G.dep = []; _G.br_nodes = []; _G.errors = []; _G.warns = [];
    _G.branches = spell_schools();
    _G.br_ix = {};
    for (var _b = 0; _b < array_length(_G.branches); _b++) { _G.br_ix[$ _G.branches[_b].id] = _b; array_push(_G.br_nodes, []); }
    _G.tmp_spent = array_create(max(1, array_length(_G.branches)), 0);
    var _doc = _doc_in;
    if (_doc == undefined) _doc = data_load_json(TREE_FILE);
    if (!is_struct(_doc)) { log_error("tree", TREE_FILE + " :: - :: - :: not loaded"); return; }
    var _rows = data_get(_doc, "nodes", []);
    for (var _r = 0; _r < array_length(_rows); _r++) {
        var _row = _rows[_r];
        var _id = data_get(_row, "id", "");
        if (_id == "" || variable_struct_exists(_G.by_id, _id)) { array_push(_G.errors, "node " + string(_r) + ": missing or duplicate id '" + _id + "'"); continue; }
        var _mx = clamp(floor(data_get(_row, "max_rank", 1)), 1, _G.cfg.max_rank);
        var _cost = data_get(_row, "cost", 1);
        var _cl = array_create(_mx, 1);
        var _cum = array_create(_mx + 1, 0);
        for (var _k = 0; _k < _mx; _k++) {
            var _cv = is_array(_cost) ? ((_k < array_length(_cost)) ? _cost[_k] : _cost[array_length(_cost) - 1]) : _cost;
            _cl[_k] = max(0, floor(_cv));
            _cum[_k + 1] = _cum[_k] + _cl[_k];
        }
        var _br = data_get(_row, "branch", "");
        var _N = {
            id: _id, ix: array_length(_G.nodes), branch: _br, br: _G.br_ix[$ _br] ?? -1, x: data_get(_row, "x", 0), y: data_get(_row, "y", 0),
            icon_key: data_get(_row, "icon", ""), icon: -1, name_key: data_get(_row, "name", ""), desc_key: data_get(_row, "desc", ""),
            name_raw: data_get(_row, "name_raw", ""), max_rank: _mx, cost: _cl, cum: _cum, planned: data_get(_row, "status", "live") != "live",
            sys: data_get(_row, "requires_system", ""), req_all: [], req_any: [], excl: data_get(_row, "excl_group", ""),
            gate: data_get(_row, "gate_points", 0), fmt: data_get(_row, "fmt", "int"), effects: [],
            raw_all: data_get(_row, "requires_all", []), raw_any: data_get(_row, "requires_any", []), raw_cost: _cost,
            raw_raw_max: data_get(_row, "max_rank", 1), vfx: 0
        };
        _N.icon = (_N.icon_key == "") ? -1 : asset_frame(_N.icon_key);
        var _fx = data_get(_row, "effects", []);
        for (var _e = 0; _e < array_length(_fx); _e++) array_push(_N.effects, tree__compile_effect(_fx[_e], _mx));
        if (_N.br < 0) array_push(_G.errors, _id + ": branch '" + _br + "' is not a spell school");
        _G.by_id[$ _id] = _N.ix;
        array_push(_G.nodes, _N);
        if (_N.br >= 0) array_push(_G.br_nodes[_N.br], _N.ix);
    }
    // second pass: prerequisites to indices, exclusion groups, dependants
    for (var _i = 0; _i < array_length(_G.nodes); _i++) array_push(_G.dep, []);
    for (var _j = 0; _j < array_length(_G.nodes); _j++) {
        var _M = _G.nodes[_j];
        _M.req_all = tree__compile_reqs(_M, _M.raw_all);
        _M.req_any = tree__compile_reqs(_M, _M.raw_any);
        for (var _q = 0; _q < array_length(_M.req_all); _q++) array_push(_G.dep[_M.req_all[_q].ix], _j);
        for (var _q2 = 0; _q2 < array_length(_M.req_any); _q2++) array_push(_G.dep[_M.req_any[_q2].ix], _j);
        if (_M.excl != "") {
            if (_G.excl[$ _M.excl] == undefined) _G.excl[$ _M.excl] = [];
            array_push(_G.excl[$ _M.excl], _j);
        }
    }
    tree__validate();
    log_info("tree", string(array_length(_G.nodes)) + " nodes, " + string(array_length(_G.errors)) + " errors, " + string(array_length(_G.warns)) + " warnings");
}

/// "id" or "id:min_rank" entries -> {id, ix, min}; unknown ids are errors (the node stays unlearnable).
function tree__compile_reqs(_N, _list) {
    var _G = global.__tree;
    var _out = [];
    for (var _i = 0; _i < array_length(_list); _i++) {
        var _s = string(_list[_i]);
        var _p = string_pos(":", _s);
        var _id = (_p > 0) ? string_copy(_s, 1, _p - 1) : _s;
        var _mn = (_p > 0) ? max(1, real(string_digits(string_copy(_s, _p + 1, 4)))) : 1;
        var _ix = _G.by_id[$ _id];
        if (_ix == undefined) { array_push(_G.errors, _N.id + ": prerequisite '" + _id + "' does not exist"); _ix = _N.ix; }
        array_push(_out, { id: _id, ix: _ix, min: _mn });
    }
    return _out;
}

function tree__compile_effect(_e, _mx) {
    var _kind = data_get(_e, "kind", "");
    var _vals = array_create(_mx, 0);
    var _src = data_get(_e, "values", []);
    var _n = array_length(_src);
    for (var _i = 0; _i < _mx; _i++) _vals[_i] = (_n == 0) ? 0 : ((_i < _n) ? _src[_i] : _src[_n - 1]);
    var _mode = data_get(_e, "mode", "add");
    if (_kind == "stat_mod") _mode = (_mode == "mult" || _mode == "mul") ? "mul" : ((_mode == "override" || _mode == "ovr") ? "ovr" : "add");
    return { kind: _kind, spell: data_get(_e, "spell", ""), stat: data_get(_e, "stat", ""), op: _mode, mode: _mode, field: data_get(_e, "field", ""),
             key: data_get(_e, "key", ""), flag: data_get(_e, "flag", ""), perk: data_get(_e, "perk", ""), values: _vals };
}

// ------------------------------------------------------------------ accessors

/// @function tree_count()
/// @returns {Real} Node count
function tree_count() { return array_length(global.__tree.nodes); }

/// @function tree_node(ix)
/// @returns {Struct} Compiled node (read only)
function tree_node(_ix) { return global.__tree.nodes[_ix]; }

/// @function tree_ix(id)
/// @returns {Real} Node index, -1 unknown
function tree_ix(_id) { return global.__tree.by_id[$ _id] ?? -1; }

/// @function tree_branches()
/// @returns {Array<Struct>} The spell schools {id, name_key, tint} (Step 22), in tab order
function tree_branches() { return global.__tree.branches; }

/// @function tree_branch_nodes(branch_index)
/// @returns {Array<Real>} Node indices of a branch (read only)
function tree_branch_nodes(_b) { return global.__tree.br_nodes[_b]; }

/// @function tree_dependants(ix)
/// @returns {Array<Real>} Nodes that list `ix` as a prerequisite (read only)
function tree_dependants(_ix) { return global.__tree.dep[_ix]; }

/// @function tree_rank(id)
/// @returns {Real} Live rank
function tree_rank(_id) { return global.__tree.ranks[$ _id] ?? 0; }

/// @function tree_ranks()
/// @returns {Struct} The live id -> rank struct (read only; stage copies it)
function tree_ranks() { return global.__tree.ranks; }

/// @function tree_node_name(ix)
/// @returns {String}
function tree_node_name(_ix) {
    var _N = global.__tree.nodes[_ix];
    return (_N.name_raw != "") ? _N.name_raw : T(_N.name_key);
}

/// @function tree_version()
/// @returns {Real} Bumped on every rank / system / data change (UI refresh key)
function tree_version() { return global.__tree.ver; }

/// @function tree_errors()
/// @returns {Array<String>} Validation errors of the loaded data
function tree_errors() { return global.__tree.errors; }

/// @function tree_warnings()
/// @returns {Array<String>}
function tree_warnings() { return global.__tree.warns; }

/// @function tree_live(node)
/// @returns {Bool} False for a planned node whose system is not registered
function tree_live(_N) { return !_N.planned || (_N.sys == "") || (global.__tree.systems[$ _N.sys] ?? false); }

// =====================================================================================
// Systems (planned -> live)
// =====================================================================================

/// @function tree_system_register(name, [quiet])
/// @description A later step calls this at startup (`crafting`, `soul_vessel`, `necropolis`...): planned nodes that
///              need the system become live and the tree recomputes. Not saved.
/// @returns {Bool} True if it was new
function tree_system_register(_name, _quiet = false) {
    var _G = global.__tree;
    if (_G.systems[$ _name] ?? false) return false;
    _G.systems[$ _name] = true;
    if (!_quiet) {
        if (array_get_index(_G.cfg.known_systems, _name) < 0) log_warn("tree", "system '" + _name + "' is not in balance tree.known_systems");
        _G.ver += 1;
        tree_recompute(false);
    }
    return true;
}

/// @function tree_system_registered(name)
/// @returns {Bool}
function tree_system_registered(_name) { return global.__tree.systems[$ _name] ?? false; }

/// @function tree_system_unregister(name)
/// @description Dev / tests only.
function tree_system_unregister(_name) {
    var _G = global.__tree;
    if (!(_G.systems[$ _name] ?? false)) return;
    variable_struct_remove(_G.systems, _name);
    _G.ver += 1;
    tree_recompute(false);
}

// =====================================================================================
// Rules (pure over a ranks struct: the live one or a staged copy)
// =====================================================================================

/// @function tree_spent_node(node, rank)
/// @returns {Real} Points paid for ranks 1..rank
function tree_spent_node(_N, _r) { return _N.cum[clamp(_r, 0, _N.max_rank)]; }

/// @function tree_spent(ranks)
/// @returns {Real} Total points spent
function tree_spent(_R) {
    var _G = global.__tree, _t = 0;
    for (var _i = 0; _i < array_length(_G.nodes); _i++) { var _N = _G.nodes[_i]; var _r = _R[$ _N.id] ?? 0; if (_r > 0) _t += _N.cum[min(_r, _N.max_rank)]; }
    return _t;
}

/// Fills out[branch] with the points spent in each branch.
function tree__spent_branches(_R, _out) {
    var _G = global.__tree;
    for (var _b = 0; _b < array_length(_out); _b++) _out[_b] = 0;
    for (var _i = 0; _i < array_length(_G.nodes); _i++) {
        var _N = _G.nodes[_i];
        if (_N.br < 0) continue;
        var _r = _R[$ _N.id] ?? 0;
        if (_r > 0) _out[_N.br] += _N.cum[min(_r, _N.max_rank)];
    }
}

/// @function tree_branch_spent(ranks, branch_index)
/// @returns {Real}
function tree_branch_spent(_R, _b) {
    var _G = global.__tree, _t = 0;
    var _L = _G.br_nodes[_b];
    for (var _i = 0; _i < array_length(_L); _i++) { var _N = _G.nodes[_L[_i]]; _t += tree_spent_node(_N, _R[$ _N.id] ?? 0); }
    return _t;
}

/// First unmet rule of a node, in the order planned, req, any, gate, excl. "" = every rule met. The node that fails
/// a req / any / excl is left in global.__tree.tmp_ref (-1 otherwise). own = points the node itself holds in the gate.
function tree__first_unmet(_N, _R, _spent_b, _own, _skip_planned) {
    var _G = global.__tree;
    _G.tmp_ref = -1;
    if (!_skip_planned && !tree_live(_N)) return "planned";
    for (var _a = 0; _a < array_length(_N.req_all); _a++) {
        var _q = _N.req_all[_a];
        if ((_R[$ _q.id] ?? 0) < _q.min) { _G.tmp_ref = _q.ix; return "req"; }
    }
    if (array_length(_N.req_any) > 0) {
        var _ok = false;
        for (var _o = 0; _o < array_length(_N.req_any); _o++) { var _p = _N.req_any[_o]; if ((_R[$ _p.id] ?? 0) >= _p.min) { _ok = true; break; } }
        if (!_ok) { _G.tmp_ref = _N.req_any[0].ix; return "any"; }
    }
    if (_N.gate > 0 && _N.br >= 0 && _spent_b[_N.br] - _own < _N.gate) return "gate";
    if (_N.excl != "") {
        var _grp = _G.excl[$ _N.excl];
        for (var _g = 0; _g < array_length(_grp); _g++) {
            if (_grp[_g] != _N.ix && (_R[$ _G.nodes[_grp[_g]].id] ?? 0) > 0) { _G.tmp_ref = _grp[_g]; return "excl"; }
        }
    }
    return "";
}

/// @function tree_unmet_ref()
/// @returns {Real} Node index behind the last "req" / "any" / "excl" reason (-1 none)
function tree_unmet_ref() { return global.__tree.tmp_ref; }

/// @function tree_buy_check(ranks, id, available)
/// @description Why one more rank cannot be bought: "" (can), unknown, planned, maxed, req, any, gate, excl, points.
///              tree_unmet_ref() names the node behind req / any / excl.
/// @returns {String}
function tree_buy_check(_R, _id, _avail) {
    var _G = global.__tree;
    var _ix = _G.by_id[$ _id];
    if (_ix == undefined) return "unknown";
    var _N = _G.nodes[_ix];
    var _r = _R[$ _id] ?? 0;
    tree__spent_branches(_R, _G.tmp_spent);
    var _why = tree__first_unmet(_N, _R, _G.tmp_spent, tree_spent_node(_N, _r), false);
    if (_why != "") return _why;
    if (_r >= _N.max_rank) return "maxed";
    if (_N.cost[_r] > _avail) return "points";
    return "";
}

/// @function tree_refund_check(ranks, id)
/// @description "" when one rank can be refunded, else "none" (rank 0) or the id of the learned node that would stop
///              qualifying (prerequisite, gate). The ranks struct is restored before returning.
/// @returns {String}
function tree_refund_check(_R, _id) {
    var _G = global.__tree;
    var _ix = _G.by_id[$ _id];
    if (_ix == undefined) return "unknown";
    var _r = _R[$ _id] ?? 0;
    if (_r <= 0) return "none";
    _R[$ _id] = _r - 1;
    tree__spent_branches(_R, _G.tmp_spent);
    var _blocker = "";
    for (var _i = 0; _i < array_length(_G.nodes) && _blocker == ""; _i++) {
        var _N = _G.nodes[_i];
        var _nr = _R[$ _N.id] ?? 0;
        if (_nr <= 0) continue;
        if (tree__first_unmet(_N, _R, _G.tmp_spent, tree_spent_node(_N, _nr), true) != "") _blocker = _N.id;
    }
    _R[$ _id] = _r;
    return _blocker;
}

/// @function tree_excl_holder(ranks, id)
/// @returns {String} Id of the node that holds ranks in this node's exclusion group ("" none)
function tree_excl_holder(_R, _id) {
    var _G = global.__tree;
    var _ix = _G.by_id[$ _id];
    if (_ix == undefined || _G.nodes[_ix].excl == "") return "";
    var _grp = _G.excl[$ _G.nodes[_ix].excl];
    for (var _g = 0; _g < array_length(_grp); _g++) if (_grp[_g] != _ix && (_R[$ _G.nodes[_grp[_g]].id] ?? 0) > 0) return _G.nodes[_grp[_g]].id;
    return "";
}

/// @function tree_eval_create()
/// @returns {Struct} Reusable evaluation buffers (resized by tree_eval)
function tree_eval_create() { return { n: 0, rank: [], state: [], reason: [], ref: [], br_spent: [], spent: 0 }; }

/// @function tree_eval(ranks, available, out)
/// @description Every node's rank, TreeState, first unmet reason and its ref node, per-branch spent. Run on change
///              only (O(nodes x prerequisites)); allocates only when the node count changed.
function tree_eval(_R, _avail, _out) {
    var _G = global.__tree;
    var _n = array_length(_G.nodes);
    if (_out.n != _n) {
        _out.n = _n;
        _out.rank = array_create(_n, 0); _out.state = array_create(_n, 0); _out.reason = array_create(_n, ""); _out.ref = array_create(_n, -1);
    }
    var _nb = array_length(_G.branches);
    if (array_length(_out.br_spent) != _nb) _out.br_spent = array_create(_nb, 0);
    tree__spent_branches(_R, _out.br_spent);
    _out.spent = 0;
    for (var _b = 0; _b < _nb; _b++) _out.spent += _out.br_spent[_b];
    for (var _i = 0; _i < _n; _i++) {
        var _N = _G.nodes[_i];
        var _r = _R[$ _N.id] ?? 0;
        _out.rank[_i] = _r;
        var _own = tree_spent_node(_N, _r);
        var _why = tree__first_unmet(_N, _R, _out.br_spent, _own, _r > 0);
        _out.reason[_i] = _why;
        _out.ref[_i] = _G.tmp_ref;
        var _st;
        if (_r >= _N.max_rank) _st = TreeState.MAXED;
        else if (_r > 0) _st = TreeState.LEARNED;
        else if (_why == "planned") _st = TreeState.PLANNED;
        else if (_why == "excl") _st = TreeState.EXCLUDED;
        else if (_why == "") _st = TreeState.AVAILABLE;
        else _st = TreeState.LOCKED;
        _out.state[_i] = _st;
    }
}

// =====================================================================================
// Points and price
// =====================================================================================

/// @function tree_points_earned(level)
/// @description Skill points the level formula gives in total (Step 18: 1 per level from L2, +1 per 10th level). Pure.
/// @returns {Real}
function tree_points_earned(_lv) {
    var _C = global.__tree.cfg;
    var _n = max(0, _lv - _C.tier_lv + 1) * _C.per_level;
    return _n + floor(_lv / _C.tenth_every) * _C.tenth_pts;
}

/// @function tree_points_available()
/// @returns {Real} Unspent skill points of the hero (the Step 18 record is the single truth)
function tree_points_available() {
    var _h = actor_player_hero();
    return (_h == undefined) ? 0 : stats_skill_points(_h);
}

/// @function tree_points_granted()
/// @returns {Real}
function tree_points_granted() { return global.__tree.granted; }

/// @function tree_grant(n)
/// @description Extra points (quests, rituals, tomes); counted in `granted` so the invariant holds.
/// @returns {Bool}
function tree_grant(_n) {
    var _h = actor_player_hero();
    if (_h == undefined || _n == 0) return false;
    var _G = global.__tree;
    var _d = (_n < 0) ? -min(-_n, stats_skill_points(_h)) : _n;
    stats_skill_points_add(_h, _d);
    _G.granted += _d;
    _G.ver += 1;
    return true;
}

/// @function tree_audit()
/// @description earned + granted = spent + available.
/// @returns {Struct} {earned, granted, spent, available, ok}
function tree_audit() {
    var _G = global.__tree;
    var _h = actor_player_hero();
    var _lv = (_h == undefined) ? 1 : stats_level(_h);
    var _ranks = _G.real_ranks ?? _G.ranks;
    var _o = { earned: tree_points_earned(_lv), granted: _G.granted, spent: tree_spent(_ranks), available: tree_points_available() };
    _o.ok = (_o.earned + _o.granted == _o.spent + _o.available);
    return _o;
}

/// @function tree_respec_price()
/// @description Souls per refunded point at the hero's level: free up to the free level, then ceil(level / div)
///              (the Step 24 price). Gold: TODO(step-35).
/// @returns {Real}
function tree_respec_price() {
    var _C = global.__tree.cfg;
    var _h = actor_player_hero();
    var _lv = (_h == undefined) ? 1 : stats_level(_h);
    return (_lv <= _C.respec_free) ? 0 : ceil(_lv / _C.respec_div);
}

/// @function tree_price_of(points_refunded)
/// @returns {Real} Souls
function tree_price_of(_pts) { return max(0, _pts) * tree_respec_price(); }

/// @function tree_reset_cost()
/// @returns {Real} Souls to refund everything
function tree_reset_cost() { return tree_price_of(tree_spent(global.__tree.ranks)); }

// =====================================================================================
// Staged changes (UI): a copy of the ranks plus an undo / redo history
// =====================================================================================

/// @function tree_stage_new()
/// @returns {Struct} A stage over the live ranks
function tree_stage_new() {
    var _S = { ranks: {}, hist: [], redo: [], ver: 0 };
    var _live = global.__tree.ranks;
    var _n = variable_struct_get_names(_live);
    for (var _i = 0; _i < array_length(_n); _i++) _S.ranks[$ _n[_i]] = _live[$ _n[_i]];
    return _S;
}

/// @function tree_stage_points(stage)
/// @returns {Real} Points available if the stage were committed
function tree_stage_points(_S) {
    return tree_points_available() + tree_spent(global.__tree.ranks) - tree_spent(_S.ranks);
}

/// @function tree_stage_dirty(stage)
/// @returns {Bool}
function tree_stage_dirty(_S) { return array_length(_S.hist) > 0; }

/// @function tree_stage_buy(stage, id)
/// @returns {String} "" or the buy_check reason
function tree_stage_buy(_S, _id) {
    var _why = tree_buy_check(_S.ranks, _id, tree_stage_points(_S));
    if (_why != "") return _why;
    _S.ranks[$ _id] = (_S.ranks[$ _id] ?? 0) + 1;
    array_push(_S.hist, [{ id: _id, d: 1 }]);
    _S.redo = [];
    _S.ver += 1;
    return "";
}

/// @function tree_stage_refund(stage, id)
/// @returns {String} "" or the blocking node id / "none"
function tree_stage_refund(_S, _id) {
    var _why = tree_refund_check(_S.ranks, _id);
    if (_why != "") return _why;
    _S.ranks[$ _id] = (_S.ranks[$ _id] ?? 0) - 1;
    array_push(_S.hist, [{ id: _id, d: -1 }]);
    _S.redo = [];
    _S.ver += 1;
    return "";
}

/// @function tree_stage_swap(stage, id)
/// @description The node is blocked only by its exclusion group: refunds every rank of the holder and buys one rank, as
///              ONE staged change. Nothing changes when any step is refused.
/// @returns {String} "" or the reason
function tree_stage_swap(_S, _id) {
    var _hold = tree_excl_holder(_S.ranks, _id);
    if (_hold == "") return "noswap";
    var _before = {};
    var _nm = variable_struct_get_names(_S.ranks);
    for (var _i = 0; _i < array_length(_nm); _i++) _before[$ _nm[_i]] = _S.ranks[$ _nm[_i]];
    var _steps = [];
    var _why = "";
    while ((_S.ranks[$ _hold] ?? 0) > 0 && _why == "") {
        _why = tree_refund_check(_S.ranks, _hold);
        if (_why == "") { _S.ranks[$ _hold] -= 1; array_push(_steps, { id: _hold, d: -1 }); }
    }
    if (_why == "") {
        _why = tree_buy_check(_S.ranks, _id, tree_stage_points(_S));
        if (_why == "") { _S.ranks[$ _id] = (_S.ranks[$ _id] ?? 0) + 1; array_push(_steps, { id: _id, d: 1 }); }
    }
    if (_why != "") {
        _S.ranks = _before;
        return _why;
    }
    array_push(_S.hist, _steps);
    _S.redo = [];
    _S.ver += 1;
    return "";
}

/// @function tree_stage_undo(stage)
/// @returns {Bool}
function tree_stage_undo(_S) {
    if (array_length(_S.hist) == 0) return false;
    var _g = array_pop(_S.hist);
    for (var _i = array_length(_g) - 1; _i >= 0; _i--) _S.ranks[$ _g[_i].id] = (_S.ranks[$ _g[_i].id] ?? 0) - _g[_i].d;
    array_push(_S.redo, _g);
    _S.ver += 1;
    return true;
}

/// @function tree_stage_redo(stage)
/// @returns {Bool}
function tree_stage_redo(_S) {
    if (array_length(_S.redo) == 0) return false;
    var _g = array_pop(_S.redo);
    for (var _i = 0; _i < array_length(_g); _i++) _S.ranks[$ _g[_i].id] = (_S.ranks[$ _g[_i].id] ?? 0) + _g[_i].d;
    array_push(_S.hist, _g);
    _S.ver += 1;
    return true;
}

/// @function tree_stage_reset(stage)
/// @description Back to the live ranks (free).
function tree_stage_reset(_S) {
    var _fresh = tree_stage_new();
    _S.ranks = _fresh.ranks; _S.hist = []; _S.redo = []; _S.ver += 1;
}

/// @function tree_stage_clear_all(stage)
/// @description Stages "reset all": every rank refunded where the rules allow (all of them: a full refund is consistent).
function tree_stage_clear_all(_S) {
    var _nm = variable_struct_get_names(_S.ranks);
    var _steps = [];
    for (var _i = 0; _i < array_length(_nm); _i++) {
        var _r = _S.ranks[$ _nm[_i]];
        if (_r > 0) { array_push(_steps, { id: _nm[_i], d: -_r }); _S.ranks[$ _nm[_i]] = 0; }
    }
    if (array_length(_steps) > 0) { array_push(_S.hist, _steps); _S.redo = []; _S.ver += 1; }
}

/// @function tree_stage_refunded(stage)
/// @returns {Real} Points the stage refunds relative to the live ranks (what the Soul price counts)
function tree_stage_refunded(_S) {
    var _G = global.__tree, _t = 0;
    for (var _i = 0; _i < array_length(_G.nodes); _i++) {
        var _N = _G.nodes[_i];
        var _d = tree_spent_node(_N, _G.ranks[$ _N.id] ?? 0) - tree_spent_node(_N, _S.ranks[$ _N.id] ?? 0);
        if (_d > 0) _t += _d;
    }
    return _t;
}

/// Every learned node of a ranks struct still qualifies.
function tree__consistent(_R) {
    var _G = global.__tree;
    tree__spent_branches(_R, _G.tmp_spent);
    for (var _i = 0; _i < array_length(_G.nodes); _i++) {
        var _N = _G.nodes[_i];
        var _r = _R[$ _N.id] ?? 0;
        if (_r <= 0) continue;
        if (_r > _N.max_rank) return false;
        if (tree__first_unmet(_N, _R, _G.tmp_spent, tree_spent_node(_N, _r), true) != "") return false;
    }
    return true;
}

/// @function tree_stage_commit(stage)
/// @description Applies the stage: points, Souls for refunded points above the free level, ranks, one recompute,
///              events. Nothing changes when refused.
/// @returns {String} "" or: nohero, points, souls, invalid
function tree_stage_commit(_S) {
    var _G = global.__tree;
    var _h = actor_player_hero();
    if (_h == undefined) return "nohero";
    if (!tree_stage_dirty(_S)) return "";
    if (!tree__consistent(_S.ranks)) return "invalid";
    var _after = tree_stage_points(_S);
    if (_after < 0) return "points";
    var _refunded = tree_stage_refunded(_S);
    var _souls = tree_price_of(_refunded);
    if (_souls > soul_count()) return "souls";
    if (_souls > 0) soul_spend(_souls);
    // changed ids before the swap
    var _changed = [];
    var _nm = variable_struct_get_names(_S.ranks);
    for (var _i = 0; _i < array_length(_nm); _i++) if ((_S.ranks[$ _nm[_i]] ?? 0) != (_G.ranks[$ _nm[_i]] ?? 0)) array_push(_changed, _nm[_i]);
    var _ln = variable_struct_get_names(_G.ranks);
    for (var _j = 0; _j < array_length(_ln); _j++) if (!variable_struct_exists(_S.ranks, _ln[_j]) && array_get_index(_changed, _ln[_j]) < 0) array_push(_changed, _ln[_j]);
    var _new = {};
    for (var _k = 0; _k < array_length(_nm); _k++) if (_S.ranks[$ _nm[_k]] > 0) _new[$ _nm[_k]] = _S.ranks[$ _nm[_k]];
    var _delta = _after - tree_points_available();
    _G.ranks = _new;
    stats_skill_points_add(_h, _delta);
    if (_refunded > 0) _G.respec_count += 1;
    _G.ver += 1;
    tree_recompute(true);
    for (var _c = 0; _c < array_length(_changed); _c++) {
        _G.ev_changed[$ "id"] = _changed[_c];
        _G.ev_changed.rank = _G.ranks[$ _changed[_c]] ?? 0;
        evt_emit("skill_node_changed", _G.ev_changed);
    }
    if (_refunded > 0) {
        var _p = evt_scratch();
        _p.points = _refunded; _p.souls = _souls; _p.count = _G.respec_count;
        evt_emit("tree_respec", _p);
    }
    tree_stage_reset(_S);
    return "";
}

// ------------------------------------------------------------------ direct (console / tests)

/// @function tree_learn_free(id, rank)
/// @description Dev: sets a rank without paying; the cost is added to `granted` so the point invariant holds.
///              Prerequisites are not checked.
/// @returns {Bool} False for an unknown id
function tree_learn_free(_id, _rank) {
    var _G = global.__tree;
    var _ix = _G.by_id[$ _id];
    if (_ix == undefined) return false;
    var _N = _G.nodes[_ix];
    var _r = clamp(floor(_rank), 0, _N.max_rank);
    var _old = _G.ranks[$ _id] ?? 0;
    var _diff = tree_spent_node(_N, _r) - tree_spent_node(_N, _old);
    _G.granted += _diff;
    if (_r > 0) _G.ranks[$ _id] = _r; else if (variable_struct_exists(_G.ranks, _id)) variable_struct_remove(_G.ranks, _id);
    _G.ver += 1;
    tree_recompute(true);
    return true;
}

/// @function tree_reset_free()
/// @description Dev (`tree reset`): refunds everything for free.
function tree_reset_free() {
    var _G = global.__tree;
    var _h = actor_player_hero();
    var _pts = tree_spent(_G.ranks);
    _G.ranks = {};
    if (_h != undefined && _pts > 0) stats_skill_points_add(_h, _pts);
    _G.respec_count += (_pts > 0) ? 1 : 0;
    _G.ver += 1;
    tree_recompute(true);
}

/// @function tree_on_reset()
/// @description `stat reset` / new character: ranks, granted and counters back to zero (the stats record already cleared the points).
function tree_on_reset() {
    if (!variable_global_exists("__tree") || global.__tree == undefined) return;
    var _G = global.__tree;
    _G.ranks = {}; _G.granted = 0; _G.respec_count = 0; _G.ver += 1;
    tree_recompute(false);
}

// =====================================================================================
// Effects: the aggregate (pure) and the idempotent recompute
// =====================================================================================

function tree__add_key(_map, _keys, _key, _init) {
    if (!variable_struct_exists(_map, _key)) { _map[$ _key] = _init; array_push(_keys, _key); }
}

/// @function tree_expected(ranks)
/// @description What the ranks should apply: one aggregated modifier per (stat, op), one aggregated spell modifier per
///              (spell, field, mode), one legion value per (node, key), unlocked spells, passive / perk flags. Pure.
/// @returns {Struct} {stats[], spells[], legion[], unlock[], passives[], perks[], sig}
function tree_expected(_R) {
    var _G = global.__tree;
    var _sm = {}, _sk = [], _pm = {}, _pk = [], _lm = {}, _lk = [], _un = {}, _uk = [], _ps = {}, _pk2 = [], _pf = {}, _pfk = [];
    for (var _i = 0; _i < array_length(_G.nodes); _i++) {
        var _N = _G.nodes[_i];
        var _r = _R[$ _N.id] ?? 0;
        if (_r <= 0 || !tree_live(_N)) continue;
        _r = min(_r, _N.max_rank);
        for (var _e = 0; _e < array_length(_N.effects); _e++) {
            var _E = _N.effects[_e];
            var _v = _E.values[_r - 1];
            switch (_E.kind) {
                case "unlock_spell": tree__add_key(_un, _uk, _E.spell, true); break;
                case "stat_mod":
                    var _kk = _E.stat + "|" + _E.op;
                    tree__add_key(_sm, _sk, _kk, (_E.op == "mul") ? 1 : 0);
                    if (_E.op == "add") _sm[$ _kk] += _v; else if (_E.op == "mul") _sm[$ _kk] *= (1 + _v); else _sm[$ _kk] = _v;
                    break;
                case "spell_mod":
                    var _k2 = _E.spell + "|" + _E.field + "|" + _E.mode;
                    tree__add_key(_pm, _pk, _k2, (_E.mode == "mult") ? 1 : 0);
                    if (_E.mode == "add") _pm[$ _k2] += _v; else _pm[$ _k2] *= (1 + _v);
                    break;
                case "legion_mod":
                    var _k3 = _N.id + "|" + _E.key;
                    tree__add_key(_lm, _lk, _k3, 0);
                    _lm[$ _k3] += _v;
                    break;
                case "passive": tree__add_key(_ps, _pk2, _E.flag, true); break;
                case "system_perk": tree__add_key(_pf, _pfk, _E.perk, true); break;
            }
        }
    }
    array_sort(_sk, true); array_sort(_pk, true); array_sort(_lk, true); array_sort(_uk, true); array_sort(_pk2, true); array_sort(_pfk, true);
    var _out = { stats: [], spells: [], legion: [], unlock: _uk, passives: _pk2, perks: _pfk, sig: "" };
    var _sig = "";
    for (var _a = 0; _a < array_length(_sk); _a++) {
        var _p = string_pos("|", _sk[_a]);
        var _en = { stat: string_copy(_sk[_a], 1, _p - 1), op: string_delete(_sk[_a], 1, _p), v: _sm[$ _sk[_a]] };
        array_push(_out.stats, _en);
        _sig += "S:" + _sk[_a] + "=" + string(round(_en.v * 1000000) / 1000000) + ";";
    }
    for (var _b = 0; _b < array_length(_pk); _b++) {
        var _pp = string_split(_pk[_b], "|");
        var _en2 = { spell: _pp[0], field: _pp[1], mode: _pp[2], v: _pm[$ _pk[_b]] };
        array_push(_out.spells, _en2);
        _sig += "P:" + _pk[_b] + "=" + string(round(_en2.v * 1000000) / 1000000) + ";";
    }
    for (var _c = 0; _c < array_length(_lk); _c++) {
        var _lp = string_split(_lk[_c], "|");
        var _en3 = { src: TREE_SRC + _lp[0], key: _lp[1], v: _lm[$ _lk[_c]] };
        array_push(_out.legion, _en3);
        _sig += "L:" + _lk[_c] + "=" + string(round(_en3.v * 1000000) / 1000000) + ";";
    }
    for (var _d = 0; _d < array_length(_uk); _d++) _sig += "U:" + _uk[_d] + ";";
    for (var _f = 0; _f < array_length(_pk2); _f++) _sig += "F:" + _pk2[_f] + ";";
    for (var _g = 0; _g < array_length(_pfk); _g++) _sig += "K:" + _pfk[_g] + ";";
    _out.sig = _sig;
    return _out;
}

/// @function tree_recompute([notify])
/// @description Rebuilds every tree effect from `ranks` alone: removes everything tagged `tree:` (stat stack, spell
///              modifiers, the spell source, legion bonuses, passive / perk tables) and applies the aggregate again.
///              Idempotent. Runs on spend, refund, respec, load, level-up, hero spawn and system registration.
///              notify = toast when a refunded spell leaves the hotbar.
function tree_recompute(_notify = false) {
    var _t0 = get_timer();
    var _G = global.__tree;
    var _E = tree_expected(_G.ranks);
    var _h = actor_player_hero();
    if (_h != undefined && _h.stats != undefined) {
        stats_mod_remove_prefix(_h, TREE_SRC);
        for (var _a = 0; _a < array_length(_E.stats); _a++) {
            var _s = _E.stats[_a];
            stats_mod_add(_h, _s.stat, _s.op, _s.v, TREE_SRC + _s.stat + ":" + _s.op);
        }
    }
    spell_mod_clear_prefix(TREE_SRC);
    for (var _b = 0; _b < array_length(_E.spells); _b++) {
        var _p = _E.spells[_b];
        spell_mod_set(TREE_SRC + _p.spell + ":" + _p.field + ":" + _p.mode, _p.spell, _p.field, _p.mode, _p.v);
    }
    spell_source_set(TREE_OWNER, _E.unlock, _notify);
    for (var _o = 0; _o < array_length(_G.applied_leg); _o++) legion_bonus_set(_G.applied_leg[_o].src, _G.applied_leg[_o].key, 0);
    _G.applied_leg = [];
    for (var _c = 0; _c < array_length(_E.legion); _c++) {
        var _l = _E.legion[_c];
        legion_bonus_set(_l.src, _l.key, _l.v);
        array_push(_G.applied_leg, { src: _l.src, key: _l.key });
    }
    _G.passives = {}; _G.perks = {};
    for (var _d = 0; _d < array_length(_E.passives); _d++) _G.passives[$ _E.passives[_d]] = true;
    for (var _f = 0; _f < array_length(_E.perks); _f++) _G.perks[$ _E.perks[_f]] = true;
    _G.applied = _E;
    _G.hash = string(rng_string_hash(_E.sig));
    _G.hero_seen = actor_player_aid();
    _G.recompute_n += 1;
    _G.last_us = get_timer() - _t0;
    var _ev = evt_scratch();
    _ev.n = _G.recompute_n;
    evt_emit("tree_recomputed", _ev);
}

/// @function tree_hash()
/// @returns {String} Hash of what the last recompute applied (compare with tree_hash_of(ranks))
function tree_hash() { return global.__tree.hash; }

/// @function tree_hash_of(ranks)
/// @returns {String} The hash a fresh recompute of these ranks would give. Pure.
function tree_hash_of(_R) { return string(rng_string_hash(tree_expected(_R).sig)); }

/// @function tree_readback_ok()
/// @description Compares the live registries with the aggregate: modifier count on the hero, every legion value, every
///              spell modifier, the passive / perk tables. For the selftests and `tree hash`.
/// @returns {Bool}
function tree_readback_ok() {
    var _G = global.__tree;
    var _E = tree_expected(_G.ranks);
    var _h = actor_player_hero();
    if (_h != undefined && _h.stats != undefined) {
        if (stats_mod_count_prefix(_h, TREE_SRC) != array_length(_E.stats)) return false;
        for (var _a = 0; _a < array_length(_E.stats); _a++) {
            var _v = stats_mod_get(_h, _E.stats[_a].stat, _E.stats[_a].op, TREE_SRC + _E.stats[_a].stat + ":" + _E.stats[_a].op);
            if (_v == undefined || abs(_v - _E.stats[_a].v) > 0.000001) return false;
        }
    }
    for (var _l = 0; _l < array_length(_E.legion); _l++) {
        var _k = _E.legion[_l];
        if (abs(legion_bonus_from(_k.src, _k.key) - _k.v) > 0.000001) return false;
    }
    if (spell_mod_count_prefix(TREE_SRC) != array_length(_E.spells)) return false;
    for (var _p = 0; _p < array_length(_E.spells); _p++) {
        var _m = _E.spells[_p];
        if (abs(spell_mod_get(TREE_SRC + _m.spell + ":" + _m.field + ":" + _m.mode) - _m.v) > 0.000001) return false;
    }
    if (variable_struct_names_count(_G.passives) != array_length(_E.passives)) return false;
    if (variable_struct_names_count(_G.perks) != array_length(_E.perks)) return false;
    for (var _u = 0; _u < array_length(_E.unlock); _u++) if (!spell_has_source(TREE_OWNER, _E.unlock[_u])) return false;
    return spell_source_count(TREE_OWNER) == array_length(_E.unlock);
}

/// @function tree_gated_spells()
/// @returns {Array<String>} Spells some node unlocks (known through the tree only)
function tree_gated_spells() {
    var _G = global.__tree, _out = [];
    for (var _i = 0; _i < array_length(_G.nodes); _i++) {
        var _fx = _G.nodes[_i].effects;
        for (var _e = 0; _e < array_length(_fx); _e++) if (_fx[_e].kind == "unlock_spell" && array_get_index(_out, _fx[_e].spell) < 0) array_push(_out, _fx[_e].spell);
    }
    return _out;
}

/// @function tree_has_passive(flag)
/// @returns {Bool} A learned passive node sets it (read by the system that owns the behaviour)
function tree_has_passive(_flag) { return global.__tree.passives[$ _flag] ?? false; }

/// @function tree_has_perk(perk)
/// @returns {Bool} A learned `system_perk` node of a live system sets it
function tree_has_perk(_perk) { return global.__tree.perks[$ _perk] ?? false; }

/// @function tree_update()
/// @description obj_game Step: recompute once when the hero (re)appears so its stat modifiers exist.
function tree_update() {
    var _G = global.__tree;
    if (_G == undefined) return;
    var _aid = actor_player_aid();
    if (_aid >= 0 && _aid != _G.hero_seen && actor_player_hero() != undefined) {
        if (_G.pending_refund > 0) { stats_skill_points_add(actor_player_hero(), _G.pending_refund); _G.pending_refund = 0; }
        tree_recompute(false);
    }
}

function tree__on_level_up(_p) {
    var _G = global.__tree;
    if (_G == undefined || _p.actor_id != actor_player_aid()) return;
    tree_recompute(false);
    _G.ver += 1;
    var _sp = tree_points_available();
    if (_sp > 0) ui_toast(T("tree.msg.unspent", [_sp, input_action_label("skill_tree", "kbm")]), "accent", 4);
}

// =====================================================================================
// Text helpers (tooltips, descriptions)
// =====================================================================================

/// @function tree_format_value(v, fmt)
/// @description fmt "pct" -> "+8%" / "-10%"; otherwise a signed number. Pure.
/// @returns {String}
function tree_format_value(_v, _fmt) {
    if (_fmt == "pct") {
        var _p = round(_v * 1000) / 10;
        return ((_p >= 0) ? "+" : "-") + string(abs(_p)) + "%";
    }
    var _n = round(_v * 100) / 100;
    return ((_n >= 0) ? "+" : "-") + string(abs(_n));
}

/// The first effect that carries a number (stat / spell / legion modifiers); undefined for pure unlock / passive nodes.
function tree__value_effect(_N) {
    for (var _e = 0; _e < array_length(_N.effects); _e++) {
        var _k = _N.effects[_e].kind;
        if (_k == "stat_mod" || _k == "spell_mod" || _k == "legion_mod") return _N.effects[_e];
    }
    return undefined;
}

/// @function tree_value_text(ix, rank)
/// @returns {String} The first numeric effect at a rank ("+4%"); "" for nodes without one. rank 0 = zero value.
function tree_value_text(_ix, _r) {
    var _N = global.__tree.nodes[_ix];
    var _E = tree__value_effect(_N);
    if (_E == undefined) return "";
    return tree_format_value((_r <= 0) ? 0 : _E.values[min(_r, _N.max_rank) - 1], _N.fmt);
}

/// @function tree_desc(ix, rank)
/// @description Description text with {v} (value at the rank) and {n} (next rank, or the current when maxed) filled in.
/// @returns {String}
function tree_desc(_ix, _r) {
    var _N = global.__tree.nodes[_ix];
    var _s = (_N.desc_key == "") ? "" : T(_N.desc_key);
    if (string_pos("{", _s) > 0) {
        _s = string_replace_all(_s, "{v}", tree_value_text(_ix, _r));
        _s = string_replace_all(_s, "{n}", tree_value_text(_ix, min(_r + 1, _N.max_rank)));
    }
    return _s;
}

/// @function tree_system_name(system)
/// @returns {String} Player-visible name of a system ("Soul Vessel"); the id when no text exists
function tree_system_name(_sys) { return data_text_has("tree.system." + _sys) ? T("tree.system." + _sys) : _sys; }

/// @function tree_reason_text(reason, ref_ix, [node_ix])
/// @returns {String} Player-visible reason for a buy check code ("Requires Raise Dead"); planned names the node's system
function tree_reason_text(_why, _ref, _ix = -1) {
    var _G = global.__tree;
    var _nm = (_ref >= 0 && _ref < array_length(_G.nodes)) ? tree_node_name(_ref) : "";
    if (_why == "planned" && _ix >= 0) _nm = tree_system_name(_G.nodes[_ix].sys);
    return T("tree.reason." + _why, [_nm]);
}

// =====================================================================================
// Validation (mirrors tools/validate_data.py schema skill_tree)
// =====================================================================================

function tree__validate() {
    var _G = global.__tree;
    var _n = array_length(_G.nodes);
    var _E = _G.errors, _W = _G.warns;
    var _hasroot = array_create(max(1, array_length(_G.branches)), false);
    for (var _i = 0; _i < _n; _i++) {
        var _N = _G.nodes[_i];
        if (_N.raw_raw_max < 1 || _N.raw_raw_max > _G.cfg.max_rank) array_push(_E, _N.id + ": max_rank must be 1.." + string(_G.cfg.max_rank));
        if (is_array(_N.raw_cost) && array_length(_N.raw_cost) != _N.max_rank) array_push(_E, _N.id + ": cost array has " + string(array_length(_N.raw_cost)) + " entries for max_rank " + string(_N.max_rank));
        if (_N.excl != "" && array_length(_G.excl[$ _N.excl] ?? []) < 2) array_push(_E, _N.id + ": exclusion group '" + _N.excl + "' has a single node");
        if (_N.sys != "" && array_get_index(_G.cfg.known_systems, _N.sys) < 0) array_push(_W, _N.id + ": unknown requires_system '" + _N.sys + "'");
        if (_N.planned && _N.sys == "") array_push(_E, _N.id + ": planned without requires_system");
        if (_N.icon_key != "" && !asset_frame_exists(_N.icon_key)) array_push(_E, _N.id + ": icon '" + _N.icon_key + "' is not an art frame");
        if (_N.br >= 0 && array_length(_N.req_all) == 0 && array_length(_N.req_any) == 0 && _N.gate == 0) _hasroot[_N.br] = true;
        if (_N.name_raw == "" && !data_text_has(_N.name_key)) array_push(_E, _N.id + ": text key '" + _N.name_key + "' missing");
        for (var _e = 0; _e < array_length(_N.effects); _e++) {
            var _F = _N.effects[_e];
            switch (_F.kind) {
                case "unlock_spell": if (!spell_exists(_F.spell)) array_push(_E, _N.id + ": spell '" + _F.spell + "' does not exist"); break;
                case "stat_mod": if (stats_index(_F.stat) < 0) array_push(_E, _N.id + ": stat '" + _F.stat + "' does not exist"); break;
                case "spell_mod":
                    if (!spell_exists(_F.spell)) array_push(_E, _N.id + ": spell '" + _F.spell + "' does not exist");
                    if (!spell_mod_field_ok(_F.field)) array_push(_E, _N.id + ": spell_mod field '" + _F.field + "' is unknown");
                    if (_F.mode != "add" && _F.mode != "mult") array_push(_E, _N.id + ": spell_mod mode must be add or mult");
                    break;
                case "legion_mod": if (array_get_index(legion_bonus_keys(), _F.key) < 0) array_push(_E, _N.id + ": legion key '" + _F.key + "' is unknown"); break;
                case "passive": if (_F.flag == "") array_push(_E, _N.id + ": passive without flag"); break;
                case "system_perk": if (_F.perk == "") array_push(_E, _N.id + ": system_perk without perk"); break;
                default: array_push(_E, _N.id + ": unknown effect kind '" + _F.kind + "'");
            }
        }
        for (var _j = _i + 1; _j < _n; _j++) {
            var _M = _G.nodes[_j];
            if (_M.br == _N.br && point_distance(_N.x, _N.y, _M.x, _M.y) < _G.cfg.overlap) array_push(_E, _N.id + " and " + _M.id + " overlap on the layout");
        }
    }
    for (var _b = 0; _b < array_length(_G.branches); _b++) if (array_length(_G.br_nodes[_b]) > 0 && !_hasroot[_b]) array_push(_E, "branch '" + _G.branches[_b].id + "' has no root node");
    // cycles (depth-first over req_all + req_any)
    var _col = array_create(_n, 0);
    for (var _s = 0; _s < _n; _s++) if (_col[_s] == 0 && tree__cycle_from(_s, _col)) { array_push(_E, "prerequisite cycle through '" + _G.nodes[_s].id + "'"); break; }
    // unreachable: fixpoint of what could ever be learned (all nodes at max rank, exclusion ignored)
    var _reach = array_create(_n, false);
    var _changed = true;
    while (_changed) {
        _changed = false;
        var _pts = array_create(max(1, array_length(_G.branches)), 0);
        for (var _x = 0; _x < _n; _x++) if (_reach[_x] && _G.nodes[_x].br >= 0) _pts[_G.nodes[_x].br] += _G.nodes[_x].cum[_G.nodes[_x].max_rank];
        for (var _y = 0; _y < _n; _y++) {
            if (_reach[_y]) continue;
            var _Y = _G.nodes[_y];
            var _ok = true;
            for (var _a = 0; _a < array_length(_Y.req_all) && _ok; _a++) {
                var _q = _Y.req_all[_a];
                if (!_reach[_q.ix] || _q.min > _G.nodes[_q.ix].max_rank) _ok = false;
            }
            if (_ok && array_length(_Y.req_any) > 0) {
                var _any = false;
                for (var _o = 0; _o < array_length(_Y.req_any); _o++) { var _p = _Y.req_any[_o]; if (_reach[_p.ix] && _p.min <= _G.nodes[_p.ix].max_rank) _any = true; }
                _ok = _any;
            }
            if (_ok && _Y.gate > 0 && _Y.br >= 0 && _pts[_Y.br] < _Y.gate) _ok = false;
            if (_ok) { _reach[_y] = true; _changed = true; }
        }
    }
    for (var _z = 0; _z < _n; _z++) if (!_reach[_z]) array_push(_E, _G.nodes[_z].id + " is unreachable (prerequisites or gate can never be met)");
    for (var _w = 0; _w < array_length(_E); _w++) log_error("tree", TREE_FILE + " :: " + _E[_w]);
    for (var _w2 = 0; _w2 < array_length(_W); _w2++) log_warn("tree", TREE_FILE + " :: " + _W[_w2]);
}

function tree__cycle_from(_s, _col) {
    var _G = global.__tree;
    _col[_s] = 1;
    var _N = _G.nodes[_s];
    for (var _k = 0; _k < 2; _k++) {
        var _L = (_k == 0) ? _N.req_all : _N.req_any;
        for (var _i = 0; _i < array_length(_L); _i++) {
            var _t = _L[_i].ix;
            if (_col[_t] == 1) return true;
            if (_col[_t] == 0 && tree__cycle_from(_t, _col)) return true;
        }
    }
    _col[_s] = 2;
    return false;
}

/// @function tree_validate()
/// @description Re-runs the validator on the compiled data.
/// @returns {Real} Error count
function tree_validate() {
    var _G = global.__tree;
    _G.errors = []; _G.warns = [];
    tree__validate();
    return array_length(_G.errors);
}

// =====================================================================================
// Stress tree (dev: `tree stress <n>`)
// =====================================================================================

/// @function tree_stress(n)
/// @description Replaces the tree by a synthetic one of n nodes over the seven branches (live ranks are kept aside and
///              restored by tree_stress(0)). Dev only; saving while it runs keeps the real ranks.
function tree_stress(_n) {
    var _G = global.__tree;
    if (_n <= 0) {
        if (_G.stress) { _G.ranks = _G.real_ranks ?? {}; _G.real_ranks = undefined; _G.stress = false; }
        tree__build(undefined);
        _G.ver += 1;
        tree_recompute(false);
        return;
    }
    if (!_G.stress) { _G.real_ranks = _G.ranks; }
    _G.ranks = {};
    _G.stress = true;
    var _rows = [];
    for (var _i = 0; _i < _n; _i++) {
        var _col = _i mod 25, _row = _i div 25;
        var _req = (_col > 0) ? ["s" + string(_i - 1)] : ((_row > 0) ? ["s" + string(_i - 25)] : []);
        array_push(_rows, { id: "s" + string(_i), branch: _G.branches[0].id, x: _col * 1.5, y: _row * 1.5, icon: "icons/spell/raise_dead", name: "", desc: "",
                            name_raw: "Stress " + string(_i), max_rank: 3, cost: 1, status: "live", requires_system: "", requires_all: _req, requires_any: [],
                            excl_group: "", gate_points: 0, fmt: "int", effects: [] });
    }
    tree__build({ nodes: _rows });
    _G.ver += 1;
    tree_recompute(false);
    log_info("tree", "stress tree: " + string(_n) + " nodes");
}

// =====================================================================================
// Save module `skill_tree` (v1)
// =====================================================================================

function tree__save() {
    var _G = global.__tree;
    var _r = _G.real_ranks ?? _G.ranks;
    var _out = {};
    var _nm = variable_struct_get_names(_r);
    for (var _i = 0; _i < array_length(_nm); _i++) if (_r[$ _nm[_i]] > 0) _out[$ _nm[_i]] = _r[$ _nm[_i]];
    var _spent = 0;
    if (_G.real_ranks == undefined) _spent = tree_spent(_r);
    return { format: 1, ranks: _out, spent: _spent, granted: _G.granted, respec_count: _G.respec_count };
}

/// Absent module (old save) and new game: no ranks. Unknown ids are dropped; the points they held are refunded by the
/// fix-up (the saved `spent` minus what the kept ranks cost).
function tree__load(_d, _bufs) {
    var _G = global.__tree;
    if (_G.stress) tree_stress(0);
    _G.ranks = {}; _G.granted = 0; _G.respec_count = 0; _G.pending_refund = 0;
    if (!is_struct(_d)) { _G.ver += 1; return; }
    _G.granted = _d[$ "granted"] ?? 0;
    _G.respec_count = _d[$ "respec_count"] ?? 0;
    var _r = _d[$ "ranks"] ?? {};
    var _nm = variable_struct_get_names(_r);
    var _dropped = 0;
    for (var _i = 0; _i < array_length(_nm); _i++) {
        var _ix = _G.by_id[$ _nm[_i]];
        if (_ix == undefined) { _dropped += 1; log_warn("tree", "save: node '" + _nm[_i] + "' no longer exists; its points are refunded"); continue; }
        var _N = _G.nodes[_ix];
        _G.ranks[$ _nm[_i]] = clamp(floor(_r[$ _nm[_i]]), 1, _N.max_rank);
    }
    // ranks that no longer qualify (data changed) are refunded, one pass per dependency level
    var _guard = 0;
    while (!tree__consistent(_G.ranks) && _guard < 64) {
        _guard += 1;
        tree__spent_branches(_G.ranks, _G.tmp_spent);
        var _bad = [];
        for (var _j = 0; _j < array_length(_G.nodes); _j++) {
            var _M = _G.nodes[_j];
            var _mr = _G.ranks[$ _M.id] ?? 0;
            if (_mr > 0 && tree__first_unmet(_M, _G.ranks, _G.tmp_spent, tree_spent_node(_M, _mr), true) != "") array_push(_bad, _M.id);
        }
        for (var _k = 0; _k < array_length(_bad); _k++) { log_warn("tree", "save: node '" + _bad[_k] + "' no longer qualifies; refunded"); variable_struct_remove(_G.ranks, _bad[_k]); }
        if (array_length(_bad) == 0) break;
    }
    var _saved = _d[$ "spent"] ?? 0;
    var _kept = tree_spent(_G.ranks);
    _G.pending_refund = max(0, _saved - _kept);
    if (_G.pending_refund > 0) log_info("tree", "save: " + string(_G.pending_refund) + " points refunded");
    _G.ver += 1;
}

function tree__migrate(_d, _from, _bufs) { return _d; }

/// After every module loaded (hero, stats and the spell book exist): apply the refund and the effects.
function tree__fixup() {
    var _G = global.__tree;
    var _h = actor_player_hero();
    if (_h != undefined && _G.pending_refund > 0) { stats_skill_points_add(_h, _G.pending_refund); _G.pending_refund = 0; }
    tree_recompute(false);
}
