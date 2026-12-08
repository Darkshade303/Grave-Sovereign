/// scr_stats (IDE folder Actors) — Step 18 stats core (prefix stats_): the stat registry (string ids from
/// balance.json stats.defs + the six attributes of attributes.json, mapped to integer indices at build), the per-actor
/// stats record (attributes, derived values in a preallocated array, current hp / mana / stamina, a modifier stack of
/// at most 64 entries in parallel arrays), the lazy recompute, expiry, regen, damage / heal helpers, the Character
/// screen preview and value formatting. It replaces the Step 15 stats hook (actor_set_stats_hook).
/// Progression (XP, levels, milestones, perks, titles, respec, kill XP, save module, events): scr_stats_prog.
/// Docs: docs/systems/stats.md. Budget: recompute ≤ 0.02 ms per actor (on change only), tick ≤ 1 µs per actor.

#macro STATS_OWNER      "stats"
#macro STATS_ATTR_N     6           // locked by Master Brief §3: Might, Vigor, Agility, Intellect, Willpower, Command
#macro STATS_MOD_CAP    128         // per-record capacity (balance stats.max_mods ≤ this)
#macro STATS_AUTO_CAP   128         // milestone + perk modifiers generated from invested points

enum StatsOp { ADD, MUL, OVR }
enum StatsProfile { ATTRIBUTE, FLAT }

/// @function stats_init()
/// @description Boot, after actor_init (replaces its stats hook; the actors save module) and save_init. Loads
///              attributes.json + titles.json, builds the registry from balance stats.* / progression.*, registers
///              the `stats` save module, the header `level` provider and the temporary kill XP listener.
function stats_init() {
    global.__stats = {
        G: undefined,                   // registry (stats__build)
        now: 0,                         // simulation seconds (advances only while actors tick: pause stops it)
        seq: 0,                         // modifier sequence (oldest = smallest)
        data_gen: -1,
        recomputes: 0, ticks: 0,
        // scratch (no allocation in recompute / preview)
        sc_add: [], sc_mul: [], sc_ovr: [], sc_ovp: [], sc_ovs: [], sc_base: [],
        au_n: 0, au_stat: array_create(STATS_AUTO_CAP, -1), au_op: array_create(STATS_AUTO_CAP, 0),
        au_val: array_create(STATS_AUTO_CAP, 0), au_src: array_create(STATS_AUTO_CAP, ""),
        // save / load hand-over
        pending: undefined, legacy: [],
        dev_seq: 0
    };
    data_register_type("attributes", "data/attributes.json", stats__validate_attr);
    data_register_type("titles", "data/titles.json", stats__validate_title);
    stats__build();
    actor_set_stats_hook(stats__hook_get, stats__hook_set, stats__hook_init, stats_tick);
    stats__prog_init();
}

/// @function stats_shutdown()
function stats_shutdown() {
    if (!variable_global_exists("__stats") || global.__stats == undefined) return;
    evt_off_owner(STATS_OWNER);
    if (variable_global_exists("__actor") && global.__actor != undefined) actor_set_stats_hook(undefined, undefined);
    global.__stats = undefined;
}

// =====================================================================================
// Registry (balance stats.*, progression.*, attributes.json, titles.json)
// =====================================================================================

/// @function stats_attr_ids()
/// @returns {Array<String>} The six attribute ids in index order (static; do not modify)
function stats_attr_ids() {
    static _ids = ["might", "vigor", "agility", "intellect", "willpower", "command"];
    return _ids;
}

function stats__validate_attr(_row, _errs) {
    if (array_get_index(stats_attr_ids(), _row.id) < 0) array_push(_errs, data_err("id", "must be one of might|vigor|agility|intellect|willpower|command"));
    if (!is_string(_row[$ "name_key"])) array_push(_errs, data_err("name_key", "missing string"));
    if (!is_string(_row[$ "primary"])) array_push(_errs, data_err("primary", "missing stat id"));
    if (!is_array(_row[$ "effects"])) array_push(_errs, data_err("effects", "missing array [{stat, mode}]"));
    if (!is_struct(_row[$ "milestone"]) || !is_array(_row.milestone[$ "stats"])) array_push(_errs, data_err("milestone.stats", "missing array of stat ids"));
    if (!is_array(_row[$ "perks"])) array_push(_errs, data_err("perks", "missing array"));
    return _errs;
}

function stats__validate_title(_row, _errs) {
    if (!is_string(_row[$ "name_key"])) array_push(_errs, data_err("name_key", "missing string"));
    var _src = _row[$ "source"] ?? "level";
    if (!is_string(_src)) array_push(_errs, data_err("source", "must be a string"));
    if (_src == "level") {
        var _lv = _row[$ "level"];
        if (!is_numeric(_lv) || _lv < 1 || _lv > 100) array_push(_errs, data_err("level", "must be 1..100"));
    }
    return _errs;
}

/// Engine-required stats: missing ones are added with these bases (logged).
function stats__required() {
    static _r = [["hp_max", 100, 1, 1000000, "resources", "int"], ["mana_max", 50, 0, 1000000, "resources", "int"],
                 ["stamina_max", 100, 1, 100000, "resources", "int"], ["hp_regen", 1, 0, 10000, "resources", "per_s"],
                 ["mana_regen", 2, 0, 10000, "resources", "per_s"], ["stamina_regen", 20, 0, 10000, "resources", "per_s"],
                 ["move_speed", 1, 0, 2, "offence", "mult_pct"]];
    return _r;
}

/// Builds (or rebuilds after `reload data`) the registry, then refits every live record. Allocates (boot / reload).
function stats__build() {
    var _S = global.__stats;
    var _old = _S.G;
    var _G = {
        gen: (_old == undefined) ? 1 : _old.gen + 1,
        n: 0, ids: [], index: {}, base: [], vmin: [], vmax: [], group: [], order: [], fmt: [], name_key: [],
        attr_name_key: array_create(STATS_ATTR_N, ""), attr_desc_key: array_create(STATS_ATTR_N, ""),
        attr_primary: array_create(STATS_ATTR_N, -1), attr_ok: array_create(STATS_ATTR_N, false),
        // per-point effects (flat arrays)
        e_n: 0, e_attr: [], e_stat: [], e_per: [], e_every: [], e_cap: [], e_pct: [],
        // milestones per attribute: stat indices + base per stat
        ms_stats: array_create(STATS_ATTR_N, undefined), ms_base: array_create(STATS_ATTR_N, undefined),
        perks: array_create(STATS_ATTR_N, undefined),
        attr_cap: 100, start_points: 0, max_mods: STATS_MOD_CAP, ms_every: 10, ms_mult: 2,
        ix_hp_max: -1, ix_mana_max: -1, ix_st_max: -1, ix_hp_regen: -1, ix_mana_regen: -1, ix_st_regen: -1, ix_move: -1,
        // progression (scr_stats_prog reads these)
        level_cap: 100, xp_base: 60, xp_exp: 1.85, xp_tab: [], k_lv: [], k_val: [],
        d_up_step: 0.1, d_up_cap: 1.5, d_flat: 4, d_down_step: 0.15, d_down_floor: 0.1,
        lu_attr: 5, lu_skill: 1, lu_skill_from: 2, lu_tenth: 10, lu_tenth_attr: 3, lu_tenth_skill: 1,
        tier_every: 10, tier_max: 10, respec_free: 10, respec_div: 5, kill_kinds: 0,
        titles: []
    };
    // --- attributes first (indices 0..5)
    var _attrs = stats_attr_ids();
    for (var _i = 0; _i < STATS_ATTR_N; _i++) {
        stats__reg_add(_G, _attrs[_i], 0, 0, 100000, "attributes", _i, "int", "stats.attr." + _attrs[_i]);
    }
    // --- derived stats from balance stats.defs (sorted ids: deterministic indices)
    var _defs = data_bal("stats.defs", {});
    var _names = variable_struct_get_names(_defs);
    array_sort(_names, true);
    for (var _j = 0; _j < array_length(_names); _j++) {
        var _id = _names[_j];
        var _d = _defs[$ _id];
        if (!is_struct(_d) || !is_numeric(_d[$ "base"])) { log_error("stats", "balance.json :: stats.defs." + _id + " :: base :: missing number - stat skipped"); continue; }
        var _lo = is_numeric(_d[$ "min"]) ? _d.min : -1000000000, _hi = is_numeric(_d[$ "max"]) ? _d.max : 1000000000;
        if (_lo > _hi) { log_error("stats", "balance.json :: stats.defs." + _id + " :: min :: above max - swapped"); var _t = _lo; _lo = _hi; _hi = _t; }
        stats__reg_add(_G, _id, _d.base, _lo, _hi, string(_d[$ "group"] ?? "other"), _d[$ "order"] ?? 99, string(_d[$ "fmt"] ?? "dec1"), "stats.stat." + _id);
    }
    var _req = stats__required();
    for (var _r = 0; _r < array_length(_req); _r++) {
        var _q = _req[_r];
        if (variable_struct_exists(_G.index, _q[0])) continue;
        log_error("stats", "balance.json :: stats.defs." + _q[0] + " :: - :: required stat missing - built-in base " + string(_q[1]));
        stats__reg_add(_G, _q[0], _q[1], _q[2], _q[3], _q[4], 99, _q[5], "stats.stat." + _q[0]);
    }
    _G.ix_hp_max = _G.index.hp_max; _G.ix_mana_max = _G.index.mana_max; _G.ix_st_max = _G.index.stamina_max;
    _G.ix_hp_regen = _G.index.hp_regen; _G.ix_mana_regen = _G.index.mana_regen; _G.ix_st_regen = _G.index.stamina_regen;
    _G.ix_move = _G.index.move_speed;
    // --- tunables
    _G.attr_cap = max(1, data_bal("stats.attr_cap", 100));
    _G.start_points = max(0, data_bal("stats.start_points", 0));
    _G.max_mods = clamp(data_bal("stats.max_mods", 128), 8, STATS_MOD_CAP);
    _G.ms_every = max(1, data_bal("stats.milestone_every", 10));
    _G.ms_mult = data_bal("stats.milestone_mult", 2);
    // --- attributes.json: effects (numbers from balance stats.per_point), milestones, perks
    var _pp = data_bal("stats.per_point", {});
    for (var _a = 0; _a < STATS_ATTR_N; _a++) {
        var _aid = _attrs[_a];
        _G.ms_stats[_a] = [];
        _G.ms_base[_a] = [];
        _G.perks[_a] = [];
        var _row = data_row("attributes", _aid);
        if (_row == undefined) { log_error("stats", "data/attributes.json :: " + _aid + " :: - :: attribute row missing (no effects)"); continue; }
        _G.attr_ok[_a] = true;
        _G.attr_name_key[_a] = _row.name_key;
        _G.attr_desc_key[_a] = _row[$ "desc_key"] ?? "";
        var _pix = _G.index[$ _row.primary];
        if (_pix == undefined) log_error("stats", "data/attributes.json :: " + _aid + " :: primary :: unknown stat '" + string(_row.primary) + "'");
        _G.attr_primary[_a] = _pix ?? -1;
        var _app = is_struct(_pp[$ _aid]) ? _pp[$ _aid] : {};
        var _eff = _row.effects;
        for (var _e = 0; _e < array_length(_eff); _e++) {
            var _ef = _eff[_e];
            var _sid = is_struct(_ef) ? string(_ef[$ "stat"] ?? "") : "";
            var _six = _G.index[$ _sid];
            if (_six == undefined) { log_error("stats", "data/attributes.json :: " + _aid + " :: effects." + _sid + " :: unknown stat"); continue; }
            var _num = _app[$ _sid];
            var _per = 0, _every = 1, _cap = 0;
            if (is_numeric(_num)) _per = _num;
            else if (is_struct(_num)) { _per = _num[$ "per"] ?? 0; _every = max(1, _num[$ "every"] ?? 1); _cap = _num[$ "cap"] ?? 0; }
            else { log_error("stats", "balance.json :: stats.per_point." + _aid + "." + _sid + " :: - :: missing (effect is 0)"); }
            array_push(_G.e_attr, _a); array_push(_G.e_stat, _six); array_push(_G.e_per, _per);
            array_push(_G.e_every, _every); array_push(_G.e_cap, _cap); array_push(_G.e_pct, (_ef[$ "mode"] ?? "add") == "pct");
            _G.e_n += 1;
        }
        // milestone stats: base given, else ms_mult × the stat's per-point number (pct mode: of the stat's base)
        var _ms = _row.milestone;
        var _msl = _ms.stats;
        for (var _m = 0; _m < array_length(_msl); _m++) {
            var _mix = _G.index[$ string(_msl[_m])];
            if (_mix == undefined) { log_error("stats", "data/attributes.json :: " + _aid + " :: milestone.stats :: unknown stat '" + string(_msl[_m]) + "'"); continue; }
            var _mb = _ms[$ "base"];
            if (!is_numeric(_mb)) {
                _mb = 0;
                for (var _k = 0; _k < _G.e_n; _k++) {
                    if (_G.e_attr[_k] != _a || _G.e_stat[_k] != _mix) continue;
                    _mb = _G.ms_mult * _G.e_per[_k] / _G.e_every[_k] * (_G.e_pct[_k] ? _G.base[_mix] : 1);
                }
            }
            array_push(_G.ms_stats[_a], _mix);
            array_push(_G.ms_base[_a], _mb);
        }
        // perks (sorted by `at`)
        var _pk = _row.perks;
        for (var _p = 0; _p < array_length(_pk); _p++) {
            var _pr = _pk[_p];
            if (!is_struct(_pr) || !is_string(_pr[$ "id"]) || !is_numeric(_pr[$ "at"])) { log_error("stats", "data/attributes.json :: " + _aid + " :: perks[" + string(_p) + "] :: needs id and at"); continue; }
            var _P = { id: _pr.id, at: _pr.at, name_key: _pr[$ "name_key"] ?? ("stats.perk." + _pr.id), src: "perk:" + _pr.id,
                       flag: _pr[$ "flag"] ?? "", requires: _pr[$ "requires_system"] ?? "", m_stat: [], m_op: [], m_val: [] };
            var _mods = _pr[$ "mods"] ?? [];
            for (var _q2 = 0; _q2 < array_length(_mods); _q2++) {
                var _md = _mods[_q2];
                var _mx = _G.index[$ string(_md[$ "stat"] ?? "")];
                var _op = stats_op_from_name(string(_md[$ "op"] ?? "add"));
                if (_mx == undefined || _op < 0 || !stats__finite(_md[$ "value"])) { log_error("stats", "data/attributes.json :: " + _aid + " :: perks." + _P.id + " :: bad modifier"); continue; }
                array_push(_P.m_stat, _mx); array_push(_P.m_op, _op); array_push(_P.m_val, _md.value);
            }
            array_push(_G.perks[_a], _P);
        }
        array_sort(_G.perks[_a], function(_x, _y) { return _x.at - _y.at; });
    }
    stats__prog_build(_G);
    _S.G = _G;
    // scratch arrays sized to the registry
    _S.sc_add = array_create(_G.n, 0); _S.sc_mul = array_create(_G.n, 1); _S.sc_ovr = array_create(_G.n, 0);
    _S.sc_ovp = array_create(_G.n, 0); _S.sc_ovs = array_create(_G.n, 0); _S.sc_base = array_create(_G.n, 0);
    _S.data_gen = data_generation();
    stats__refit_all();
    log_info("stats", "registry: " + string(_G.n) + " stats (" + string(STATS_ATTR_N) + " attributes), " + string(_G.e_n)
        + " per-point effects, " + string(array_length(_G.titles)) + " titles, gen " + string(_G.gen));
}

function stats__reg_add(_G, _id, _base, _lo, _hi, _group, _order, _fmt, _name_key) {
    _G.index[$ _id] = _G.n;
    array_push(_G.ids, _id); array_push(_G.base, _base); array_push(_G.vmin, _lo); array_push(_G.vmax, _hi);
    array_push(_G.group, _group); array_push(_G.order, _order); array_push(_G.fmt, _fmt); array_push(_G.name_key, _name_key);
    _G.n += 1;
}

/// After a registry (re)build: every live record is refitted (arrays, modifier indices by id, milestones / perks
/// re-derived from invested points without events) and recomputed lazily. Vitals keep their absolute values.
function stats__refit_all() {
    if (!variable_global_exists("__actor") || global.__actor == undefined) return;
    for (var _k = 0; _k < ActorKind.COUNT; _k++) {
        var _l = actor_list_kind(_k);
        for (var _i = 0; _i < array_length(_l); _i++) {
            var _a = _l[_i];
            if (!stats__is_rec(_a.stats)) continue;
            stats__record_fit(_a.stats);
            stats__sync_auto(_a, _a.stats, false);
        }
    }
}

/// @function stats_index(id)
/// @returns {Real} Stat index for a string id, or -1 (cache it; indices change only on `reload data`)
function stats_index(_id) {
    return global.__stats.G.index[$ _id] ?? -1;
}

/// @function stats_id(ix)
/// @returns {String}
function stats_id(_ix) {
    var _G = global.__stats.G;
    return (_ix >= 0 && _ix < _G.n) ? _G.ids[_ix] : "";
}

/// @function stats_count()
/// @returns {Real} Number of stats (attributes included)
function stats_count() { return global.__stats.G.n; }

/// @function stats_registry()
/// @returns {Struct} The registry (read only; UI and dev tools)
function stats_registry() { return global.__stats.G; }

/// @function stats_op_from_name(name)
/// @returns {Real} StatsOp, or -1 (add | mul | ovr | override)
function stats_op_from_name(_n) {
    switch (_n) {
        case "add": return StatsOp.ADD;
        case "mul": return StatsOp.MUL;
        case "ovr": case "override": return StatsOp.OVR;
    }
    return -1;
}

/// @function stats_op_name(op)
/// @returns {String}
function stats_op_name(_op) {
    return (_op == StatsOp.MUL) ? "mul" : ((_op == StatsOp.OVR) ? "ovr" : "add");
}

function stats__finite(_v) {
    return is_numeric(_v) && !is_nan(_v) && !is_infinity(_v);
}

// =====================================================================================
// Records (one per actor, kept across pooling)
// =====================================================================================

function stats__is_rec(_R) {
    return is_struct(_R) && (_R[$ "is_rec"] ?? false);
}

function stats__record_new() {
    var _R = {
        is_rec: true, aid: 0, kind: ActorKind.NPC, profile: StatsProfile.ATTRIBUTE, gen: -1,
        level: 1, xp: 0, inv: array_create(STATS_ATTR_N, 0), ap: 0, sp: 0,
        hp: 0, mana: 0, stamina: 0, b_hp: 100, b_mana: 50, b_st: 100,
        val: [], dirty: true, regen: true, recomputes: 0,
        m_n: 0, m_sid: array_create(STATS_MOD_CAP, ""), m_stat: array_create(STATS_MOD_CAP, -1), m_op: array_create(STATS_MOD_CAP, 0),
        m_val: array_create(STATS_MOD_CAP, 0), m_src: array_create(STATS_MOD_CAP, ""), m_exp: array_create(STATS_MOD_CAP, 0),
        m_prio: array_create(STATS_MOD_CAP, 0), m_seq: array_create(STATS_MOD_CAP, 0), m_auto: array_create(STATS_MOD_CAP, false),
        next_exp: infinity, mana_pause: 0,
        ms_reached: array_create(STATS_ATTR_N, 0), perk_n: array_create(STATS_ATTR_N, 0), flags: {}
    };
    return _R;
}

/// Sizes the record to the registry and re-resolves modifier stat indices from their ids (unknown -> inactive).
function stats__record_fit(_R) {
    var _G = global.__stats.G;
    if (array_length(_R.val) != _G.n) _R.val = array_create(_G.n, 0);
    for (var _j = 0; _j < _R.m_n; _j++) _R.m_stat[_j] = _G.index[$ _R.m_sid[_j]] ?? -1;
    _R.gen = _G.gen;
    _R.dirty = true;
}

/// Actor hook (actor_set_stats_hook init_fn): (re)initialises the record of a (pooled) actor from its def.
function stats__hook_init(_a, _D) {
    var _G = global.__stats.G;
    var _R = _a.stats;
    if (!stats__is_rec(_R)) { _R = stats__record_new(); _a.stats = _R; }
    if (_R.gen != _G.gen) stats__record_fit(_R);
    _R.aid = _a.aid;
    _R.kind = _D.kind;
    _R.profile = (_D.kind == ActorKind.MONSTER || _D.kind == ActorKind.ANIMAL) ? StatsProfile.FLAT : StatsProfile.ATTRIBUTE;
    _R.level = (_D.kind == ActorKind.PLAYER) ? 1 : clamp(_D.level, 1, _G.level_cap);
    _R.xp = 0;
    for (var _i = 0; _i < STATS_ATTR_N; _i++) { _R.inv[_i] = 0; _R.ms_reached[_i] = 0; _R.perk_n[_i] = 0; }
    _R.ap = (_D.kind == ActorKind.PLAYER) ? _G.start_points : 0;
    _R.sp = 0;
    // bases: the hero uses the balance bases (Step 18 tunables); every other actor its def's base_stats
    // TODO(step-20): flat profile growth by level (monster growth tables)
    if (_D.kind == ActorKind.PLAYER) { _R.b_hp = _G.base[_G.ix_hp_max]; _R.b_mana = _G.base[_G.ix_mana_max]; _R.b_st = _G.base[_G.ix_st_max]; }
    else { _R.b_hp = _D.hp; _R.b_mana = _D.mana; _R.b_st = _D.stamina; }
    _R.m_n = 0;
    _R.next_exp = infinity;
    if (variable_struct_names_count(_R.flags) > 0) _R.flags = {};
    _R.dirty = true;
    stats__recompute(_R);
    _R.hp = _R.val[_G.ix_hp_max];
    _R.mana = _R.val[_G.ix_mana_max];
    _R.stamina = _R.val[_G.ix_st_max];
    _R.regen = false;
}

// =====================================================================================
// Recompute (lazy: any change marks dirty; the next read recomputes once)
// =====================================================================================

/// Full recompute of a record from its invested points, def bases and modifier stack. Vitals keep their absolute
/// amount, clamped to the new maxima.
function stats__recompute(_R) {
    var _S = global.__stats;
    var _G = _S.G;
    if (_R.gen != _G.gen) stats__record_fit(_R);
    stats__scratch_reset(_S, _G.n);
    stats__scratch_mods(_S, _R, false);
    stats__compute_into(_R, _R.inv, _R.val);
    _R.dirty = false;
    _R.recomputes += 1;
    _S.recomputes += 1;
    var _v = _R.val;
    if (_R.hp > _v[_G.ix_hp_max]) _R.hp = _v[_G.ix_hp_max];
    if (_R.mana > _v[_G.ix_mana_max]) _R.mana = _v[_G.ix_mana_max];
    if (_R.stamina > _v[_G.ix_st_max]) _R.stamina = _v[_G.ix_st_max];
    _R.regen = (_R.hp < _v[_G.ix_hp_max]) || (_R.mana < _v[_G.ix_mana_max]);
}

function stats__scratch_reset(_S, _n) {
    var _add = _S.sc_add, _mul = _S.sc_mul, _ovp = _S.sc_ovp, _ovs = _S.sc_ovs;
    for (var _i = 0; _i < _n; _i++) { _add[_i] = 0; _mul[_i] = 1; _ovp[_i] = -infinity; _ovs[_i] = -1; }
}

/// Folds the record's stack into the scratch sums. skip_auto = leave out milestone / perk modifiers (preview).
function stats__scratch_mods(_S, _R, _skip_auto) {
    var _add = _S.sc_add, _mul = _S.sc_mul, _ovr = _S.sc_ovr, _ovp = _S.sc_ovp, _ovs = _S.sc_ovs;
    for (var _j = 0; _j < _R.m_n; _j++) {
        var _s = _R.m_stat[_j];
        if (_s < 0) continue;
        if (_skip_auto && _R.m_auto[_j]) continue;
        var _v = _R.m_val[_j];
        switch (_R.m_op[_j]) {
            case StatsOp.ADD: _add[_s] += _v; break;
            case StatsOp.MUL: _mul[_s] *= _v; break;
            case StatsOp.OVR:
                var _p = _R.m_prio[_j];
                if (_p > _ovp[_s] || (_p == _ovp[_s] && _R.m_seq[_j] > _ovs[_s])) { _ovp[_s] = _p; _ovs[_s] = _R.m_seq[_j]; _ovr[_s] = _v; }
                break;
        }
    }
}

/// Folds an auto list (stats__auto_build) into the scratch sums (preview of pending points).
function stats__scratch_auto(_S) {
    var _add = _S.sc_add, _mul = _S.sc_mul, _ovr = _S.sc_ovr, _ovp = _S.sc_ovp;
    for (var _j = 0; _j < _S.au_n; _j++) {
        var _s = _S.au_stat[_j];
        switch (_S.au_op[_j]) {
            case StatsOp.ADD: _add[_s] += _S.au_val[_j]; break;
            case StatsOp.MUL: _mul[_s] *= _S.au_val[_j]; break;
            case StatsOp.OVR: if (0 > _ovp[_s]) { _ovp[_s] = 0; _ovr[_s] = _S.au_val[_j]; } break;
        }
    }
}

/// final = highest-priority override, else (base + Σ add) × Π mul, clamped to the stat's min / max. Attributes first
/// (base = invested points for the attribute profile), then derived bases + attribute effects (Agility's move-speed
/// cap applies to its own contribution, before other sources).
function stats__compute_into(_R, _inv, _out) {
    var _S = global.__stats;
    var _G = _S.G;
    var _add = _S.sc_add, _mul = _S.sc_mul, _ovr = _S.sc_ovr, _ovp = _S.sc_ovp, _base = _S.sc_base;
    var _n = _G.n;
    var _attr = (_R.profile == StatsProfile.ATTRIBUTE);
    for (var _i = 0; _i < STATS_ATTR_N; _i++) {
        var _b = _attr ? _inv[_i] : 0;
        var _v = (_ovp[_i] > -infinity) ? _ovr[_i] : (_b + _add[_i]) * _mul[_i];
        _out[@ _i] = clamp(_v, _G.vmin[_i], _G.vmax[_i]);
    }
    for (var _s = STATS_ATTR_N; _s < _n; _s++) _base[_s] = _G.base[_s];
    _base[_G.ix_hp_max] = _R.b_hp;
    _base[_G.ix_mana_max] = _R.b_mana;
    _base[_G.ix_st_max] = _R.b_st;
    if (_attr) {
        for (var _e = 0; _e < _G.e_n; _e++) {
            var _pts = _out[_G.e_attr[_e]];
            if (_pts <= 0) continue;
            var _ev = _G.e_every[_e];
            var _amt = _G.e_per[_e] * ((_ev > 1) ? floor(_pts / _ev) : _pts);
            var _st = _G.e_stat[_e];
            if (_G.e_pct[_e]) _amt *= _G.base[_st];
            var _cap = _G.e_cap[_e];
            if (_cap > 0 && _amt > _cap) _amt = _cap;
            _base[_st] += _amt;
        }
    }
    for (var _s2 = STATS_ATTR_N; _s2 < _n; _s2++) {
        var _v2 = (_ovp[_s2] > -infinity) ? _ovr[_s2] : (_base[_s2] + _add[_s2]) * _mul[_s2];
        _out[@ _s2] = clamp(_v2, _G.vmin[_s2], _G.vmax[_s2]);
    }
}

/// @function stats_preview(actor, invested, out)
/// @description Derived values the actor would have with `invested` (array of 6) instead of its committed points:
///              the stack without milestone / perk modifiers, plus the milestones / perks of `invested`. Writes out
///              (array, stats_count() long). No allocation (Character screen deltas).
function stats_preview(_a, _inv, _out) {
    var _R = _a.stats;
    if (!stats__is_rec(_R)) return;
    var _S = global.__stats;
    if (_R.gen != _S.G.gen) stats__record_fit(_R);
    stats__scratch_reset(_S, _S.G.n);
    stats__scratch_mods(_S, _R, true);
    stats__auto_build(_inv);
    stats__scratch_auto(_S);
    stats__compute_into(_R, _inv, _out);
}

// =====================================================================================
// Reads
// =====================================================================================

/// @function stats_val(actor, ix)
/// @description Derived value by index (expiry checked, recomputed if dirty). 0 for an actor without a record.
/// @returns {Real}
function stats_val(_a, _ix) {
    var _R = _a.stats;
    if (!stats__is_rec(_R)) return 0;
    var _S = global.__stats;
    if (_S.now >= _R.next_exp) stats__expire(_R);
    if (_R.dirty || _R.gen != _S.G.gen) stats__recompute(_R);
    return (_ix >= 0 && _ix < array_length(_R.val)) ? _R.val[_ix] : 0;
}

/// @function stats_get(actor, stat_id)
/// @description Derived value by string id (struct lookup; hot paths cache stats_index and use stats_val).
/// @returns {Real}
function stats_get(_a, _id) {
    return stats_val(_a, global.__stats.G.index[$ _id] ?? -1);
}

/// @function stats_attr_value(actor, attr_ix)
/// @returns {Real} Effective attribute (invested + modifiers)
function stats_attr_value(_a, _i) { return stats_val(_a, _i); }

/// @function stats_set_level_flat(actor, level)
/// @description Step 21: level of a spawned flat-profile creature (no grants, no events).
function stats_set_level_flat(_a, _lv) {
    var _R = stats_record(_a);
    if (_R == undefined || _R.profile != StatsProfile.FLAT) return;
    _R.level = clamp(floor(_lv), 1, 100);
    _R.dirty = true;
}

/// @function stats_set_npc(actor, level, attributes)
/// @description Step 44: level and the six attributes of an NPC actor (from its class), full health.
function stats_set_npc(_a, _lv, _attrs) {
    var _R = stats_record(_a);
    if (_R == undefined || _R.profile != StatsProfile.ATTRIBUTE) return;
    _R.level = clamp(floor(_lv), 1, 100);
    for (var _i = 0; _i < STATS_ATTR_N; _i++) _R.inv[_i] = _attrs[_i];
    _R.dirty = true;
    stats__recompute(_R);
    var _G = global.__stats.G;
    _R.hp = _R.val[_G.ix_hp_max];
    _R.mana = _R.val[_G.ix_mana_max];
    _R.regen = false;
}

/// @function stats_record(actor)
/// @returns {Struct|Undefined} The record (read only outside scr_stats*)
function stats_record(_a) {
    return (_a != undefined && stats__is_rec(_a.stats)) ? _a.stats : undefined;
}

/// Actor hook get: hp / mana / stamina current values, *_max and move_mult derived, any other stat id by name.
/// A pending max change (dirty / expired modifier) is applied first, so current values are always clamped.
function stats__hook_get(_a, _name) {
    var _R = _a.stats;
    if (!stats__is_rec(_R)) return 0;
    var _S = global.__stats;
    var _G = _S.G;
    if (_S.now >= _R.next_exp) stats__expire(_R);
    if (_R.dirty || _R.gen != _G.gen) stats__recompute(_R);
    switch (_name) {
        case "hp": return _R.hp;
        case "mana": return _R.mana;
        case "stamina": return _R.stamina;
        case "hp_max": return stats_val(_a, _G.ix_hp_max);
        case "mana_max": return stats_val(_a, _G.ix_mana_max);
        case "stamina_max": return stats_val(_a, _G.ix_st_max);
        case "move_mult": return stats_val(_a, _G.ix_move);
    }
    return stats_val(_a, _G.index[$ _name] ?? -1);
}

/// Actor hook set: hp / mana / stamina with clamping (other names ignored).
function stats__hook_set(_a, _name, _v) {
    switch (_name) {
        case "hp": stats_set_hp(_a, _v); break;
        case "mana": stats_set_mana(_a, _v); break;
        case "stamina": stats_set_stamina(_a, _v); break;
    }
}

// =====================================================================================
// Vitals (current values; clamped 0..max)
// =====================================================================================

/// @function stats_set_hp(actor, v)
function stats_set_hp(_a, _v) {
    var _R = _a.stats;
    if (!stats__is_rec(_R) || !stats__finite(_v)) return;
    _R.hp = clamp(_v, 0, stats_val(_a, global.__stats.G.ix_hp_max));
    _R.regen = true;
}

/// @function stats_set_mana(actor, v)
function stats_set_mana(_a, _v) {
    var _R = _a.stats;
    if (!stats__is_rec(_R) || !stats__finite(_v)) return;
    _R.mana = clamp(_v, 0, stats_val(_a, global.__stats.G.ix_mana_max));
    _R.regen = true;
}

/// @function stats_set_stamina(actor, v)
function stats_set_stamina(_a, _v) {
    var _R = _a.stats;
    if (!stats__is_rec(_R) || !stats__finite(_v)) return;
    _R.stamina = clamp(_v, 0, stats_val(_a, global.__stats.G.ix_st_max));
}

/// @function stats_damage(actor, amount)
/// @description Lowers hp by amount (≥ 0), never below 0. Does not kill: the caller (Step 19) decides.
/// @returns {Real} The hp actually removed
function stats_damage(_a, _amt) {
    var _R = _a.stats;
    if (!stats__is_rec(_R) || !stats__finite(_amt) || _amt <= 0) return 0;
    stats_val(_a, global.__stats.G.ix_hp_max);       // applies a pending max change (clamps hp) first
    var _old = _R.hp;
    _R.hp = max(0, _R.hp - _amt);
    _R.regen = true;
    return _old - _R.hp;
}

/// @function stats_mana_pause(actor, secs)
/// @description Step 22: mana regen holds for secs after a spend.
function stats_mana_pause(_a, _secs) {
    var _R = _a.stats;
    if (!stats__is_rec(_R)) return;
    _R.mana_pause = _secs;
    _R.regen = true;
}

/// @function stats_heal(actor, amount)
/// @returns {Real} The hp actually restored
function stats_heal(_a, _amt) {
    var _R = _a.stats;
    if (!stats__is_rec(_R) || !stats__finite(_amt) || _amt <= 0) return 0;
    var _old = _R.hp;
    _R.hp = min(stats_val(_a, global.__stats.G.ix_hp_max), _R.hp + _amt);
    _R.regen = true;
    return _R.hp - _old;
}

/// @function stats_heal_full(actor)
/// @description hp, mana and stamina to their maxima (level-up, respawn).
function stats_heal_full(_a) {
    var _R = _a.stats;
    if (!stats__is_rec(_R)) return;
    var _G = global.__stats.G;
    _R.hp = stats_val(_a, _G.ix_hp_max);
    _R.mana = stats_val(_a, _G.ix_mana_max);
    _R.stamina = stats_val(_a, _G.ix_st_max);
    _R.regen = false;
}

// =====================================================================================
// Modifier stack
// =====================================================================================

/// @function stats_mod_add(actor, stat_id, op, value, source, [secs], [priority])
/// @description Adds a modifier {stat, op add|mul|ovr (name or StatsOp), value, source, expires_at = now + secs
///              (0 = permanent), priority (overrides: highest wins, ties = newest)}. The same (source, stat, op)
///              replaces the old entry (re-adding is idempotent). Non-finite values and unknown stats are refused
///              (logged). Over the cap (balance stats.max_mods, ≤ 128) the oldest non-permanent modifier is dropped
///              (logged); with none, the new one is refused.
/// @returns {Bool}
function stats_mod_add(_a, _stat, _op, _value, _src, _secs = 0, _prio = 0) {
    var _R = (_a != undefined) ? _a.stats : undefined;
    if (!stats__is_rec(_R)) return false;
    var _G = global.__stats.G;
    var _ix = is_string(_stat) ? (_G.index[$ _stat] ?? -1) : _stat;
    if (_ix < 0 || _ix >= _G.n) { log_warn("stats", "stats_mod_add: unknown stat '" + string(_stat) + "' (source " + string(_src) + ") refused"); return false; }
    var _o = is_string(_op) ? stats_op_from_name(_op) : _op;
    if (_o < 0 || _o > StatsOp.OVR) { log_warn("stats", "stats_mod_add: bad op '" + string(_op) + "' refused"); return false; }
    if (!stats__finite(_value)) { log_warn("stats", "stats_mod_add: non-finite value for " + _G.ids[_ix] + " (source " + string(_src) + ") refused"); return false; }
    if (!stats__finite(_secs) || _secs < 0) _secs = 0;
    if (!is_string(_src) || _src == "") { log_warn("stats", "stats_mod_add: empty source refused"); return false; }
    var _exp = (_secs > 0) ? global.__stats.now + _secs : 0;
    return stats__mod_push(_R, _ix, _o, _value, _src, _exp, _prio, false);
}

/// Internal push (replace same (source, stat, op); overflow rule). auto = milestone / perk entry.
function stats__mod_push(_R, _ix, _o, _value, _src, _exp, _prio, _auto) {
    var _S = global.__stats;
    var _G = _S.G;
    var _slot = -1;
    for (var _j = 0; _j < _R.m_n; _j++) {
        if (_R.m_stat[_j] == _ix && _R.m_op[_j] == _o && _R.m_src[_j] == _src) { _slot = _j; break; }
    }
    if (_slot < 0) {
        if (_R.m_n >= _G.max_mods) {
            var _old = -1, _os = infinity;
            for (var _k = 0; _k < _R.m_n; _k++) {
                if (_R.m_exp[_k] > 0 && !_R.m_auto[_k] && _R.m_seq[_k] < _os) { _os = _R.m_seq[_k]; _old = _k; }
            }
            if (_old < 0) {
                log_warn("stats", "actor " + string(_R.aid) + ": " + string(_G.max_mods) + " modifiers, none temporary - '" + _src + "' on " + _G.ids[_ix] + " refused");
                return false;
            }
            log_warn("stats", "actor " + string(_R.aid) + ": " + string(_G.max_mods) + " modifiers - dropped the oldest temporary one ('" + _R.m_src[_old] + "')");
            stats__mod_remove_at(_R, _old);
        }
        _slot = _R.m_n;
        _R.m_n += 1;
    }
    _S.seq += 1;
    _R.m_sid[_slot] = _G.ids[_ix];
    _R.m_stat[_slot] = _ix;
    _R.m_op[_slot] = _o;
    _R.m_val[_slot] = _value;
    _R.m_src[_slot] = _src;
    _R.m_exp[_slot] = _exp;
    _R.m_prio[_slot] = _prio;
    _R.m_seq[_slot] = _S.seq;
    _R.m_auto[_slot] = _auto;
    stats__next_exp(_R);
    _R.dirty = true;
    return true;
}

/// Swap-remove of entry j (order is irrelevant: "oldest" uses m_seq).
function stats__mod_remove_at(_R, _j) {
    var _l = _R.m_n - 1;
    if (_j < 0 || _j > _l) return;
    if (_j != _l) {
        _R.m_sid[_j] = _R.m_sid[_l]; _R.m_stat[_j] = _R.m_stat[_l]; _R.m_op[_j] = _R.m_op[_l]; _R.m_val[_j] = _R.m_val[_l];
        _R.m_src[_j] = _R.m_src[_l]; _R.m_exp[_j] = _R.m_exp[_l]; _R.m_prio[_j] = _R.m_prio[_l]; _R.m_seq[_j] = _R.m_seq[_l];
        _R.m_auto[_j] = _R.m_auto[_l];
    }
    _R.m_src[_l] = "";
    _R.m_sid[_l] = "";
    _R.m_n = _l;
    _R.dirty = true;
}

/// @function stats_mod_remove(actor, source, [stat_id])
/// @description Removes every modifier of a source, or only those of (source, stat).
/// @returns {Real} Modifiers removed
function stats_mod_remove(_a, _src, _stat = undefined) {
    var _R = (_a != undefined) ? _a.stats : undefined;
    if (!stats__is_rec(_R)) return 0;
    var _ix = (_stat == undefined) ? -2 : (is_string(_stat) ? stats_index(_stat) : _stat);
    var _n = 0;
    for (var _j = _R.m_n - 1; _j >= 0; _j--) {
        if (_R.m_src[_j] != _src) continue;
        if (_ix != -2 && _R.m_stat[_j] != _ix) continue;
        stats__mod_remove_at(_R, _j);
        _n += 1;
    }
    if (_n > 0) stats__next_exp(_R);
    return _n;
}

/// @function stats_mod_remove_prefix(actor, prefix)
/// @description Removes every modifier whose source starts with prefix ("dev:", "tree:", "equip:").
/// @returns {Real} Modifiers removed
function stats_mod_remove_prefix(_a, _pre) {
    var _R = (_a != undefined) ? _a.stats : undefined;
    if (!stats__is_rec(_R)) return 0;
    var _len = string_length(_pre);
    var _n = 0;
    for (var _j = _R.m_n - 1; _j >= 0; _j--) {
        if (string_copy(_R.m_src[_j], 1, _len) != _pre) continue;
        stats__mod_remove_at(_R, _j);
        _n += 1;
    }
    if (_n > 0) stats__next_exp(_R);
    return _n;
}

/// @function stats_mod_count_prefix(actor, prefix)
/// @returns {Real} Modifiers whose source starts with prefix
function stats_mod_count_prefix(_a, _pre) {
    var _R = (_a != undefined) ? _a.stats : undefined;
    if (!stats__is_rec(_R)) return 0;
    var _len = string_length(_pre), _n = 0;
    for (var _j = 0; _j < _R.m_n; _j++) if (string_copy(_R.m_src[_j], 1, _len) == _pre) _n += 1;
    return _n;
}

/// @function stats_mod_get(actor, stat_id, op, source)
/// @returns {Real|Undefined} The value of one modifier (undefined when absent)
function stats_mod_get(_a, _stat, _op, _src) {
    var _R = (_a != undefined) ? _a.stats : undefined;
    if (!stats__is_rec(_R)) return undefined;
    var _ix = is_string(_stat) ? stats_index(_stat) : _stat;
    var _o = is_string(_op) ? stats_op_from_name(_op) : _op;
    for (var _j = 0; _j < _R.m_n; _j++) if (_R.m_stat[_j] == _ix && _R.m_op[_j] == _o && _R.m_src[_j] == _src) return _R.m_val[_j];
    return undefined;
}

/// @function stats_mod_count(actor)
/// @returns {Real}
function stats_mod_count(_a) {
    var _R = (_a != undefined) ? _a.stats : undefined;
    return stats__is_rec(_R) ? _R.m_n : 0;
}

function stats__next_exp(_R) {
    var _t = infinity;
    for (var _j = 0; _j < _R.m_n; _j++) if (_R.m_exp[_j] > 0 && _R.m_exp[_j] < _t) _t = _R.m_exp[_j];
    _R.next_exp = _t;
}

/// Prunes expired modifiers (only called when now ≥ next_exp: O(1) check per tick / read otherwise).
function stats__expire(_R) {
    var _now = global.__stats.now;
    for (var _j = _R.m_n - 1; _j >= 0; _j--) {
        if (_R.m_exp[_j] > 0 && _R.m_exp[_j] <= _now) stats__mod_remove_at(_R, _j);
    }
    stats__next_exp(_R);
}

// =====================================================================================
// Clock, tick, reload
// =====================================================================================

/// @function stats_update(dt)
/// @description obj_game Step, every frame: dt = DT while actors tick (0 otherwise: paused / menus). Advances the
///              stats clock and rebuilds the registry after `reload data` (data generation changed).
function stats_update(_dt) {
    var _S = global.__stats;
    if (_S == undefined) return;
    _S.now += _dt;
    if (data_generation() != _S.data_gen) stats__build();
}

/// @function stats_now()
/// @returns {Real} Stats clock (simulation seconds; modifier expiry)
function stats_now() { return global.__stats.now; }

/// @function stats_tick(actor, steps)
/// @description Called from Actor.tick_detailed: expiry check (O(1) unless due) and hp / mana regen while below
///              max and alive. Stamina regen is the player controller's (it reads stamina_regen).
function stats_tick(_a, _steps) {
    var _R = _a.stats;
    if (!stats__is_rec(_R)) return;
    var _S = global.__stats;
    if (_S.now >= _R.next_exp) stats__expire(_R);
    var _dt = _steps * DT;
    var _paused = _R.mana_pause > 0;                // Step 22: no mana regen right after a spend
    if (_paused) _R.mana_pause -= _dt;
    if (!_R.regen || !_a.alive) return;
    var _G = _S.G;
    var _hm = stats_val(_a, _G.ix_hp_max), _mm = stats_val(_a, _G.ix_mana_max);
    var _v = _R.val;
    if (_R.hp < _hm) _R.hp = min(_hm, _R.hp + _v[_G.ix_hp_regen] * _dt);
    if (!_paused && _R.mana < _mm) _R.mana = min(_mm, _R.mana + _v[_G.ix_mana_regen] * _dt);
    _R.regen = (_R.hp < _hm) || (_R.mana < _mm);
    _S.ticks += 1;
}

// =====================================================================================
// Formatting (Character screen, HUD messages, console)
// =====================================================================================

/// @function stats_format_value(ix, v)
/// @description Display text of a stat value by its fmt: int "120", per_s "2.10/s", mult_pct "+39.0%" (relative to
///              ×1), pct "5.0%", times "x1.50", dec1 "3.5". Allocates (on change only).
/// @returns {String}
function stats_format_value(_ix, _v) {
    var _G = global.__stats.G;
    var _f = (_ix >= 0 && _ix < _G.n) ? _G.fmt[_ix] : "dec1";
    switch (_f) {
        case "int": return string(round(_v));
        case "per_s": return string_format(_v, 1, 2) + "/s";
        case "mult_pct": return stats__signed(( _v - 1) * 100, 1) + "%";
        case "pct": return string_format(_v * 100, 1, 1) + "%";
        case "times": return "x" + string_format(_v, 1, 2);
    }
    return string_format(_v, 1, 1);
}

/// @function stats_format_delta(ix, dv)
/// @description Signed change text by the stat's fmt ("+4.5%", "+8", "+0.15/s").
/// @returns {String}
function stats_format_delta(_ix, _dv) {
    var _G = global.__stats.G;
    var _f = (_ix >= 0 && _ix < _G.n) ? _G.fmt[_ix] : "dec1";
    switch (_f) {
        case "int": return ((_dv >= 0) ? "+" : "-") + string(round(abs(_dv)));
        case "per_s": return stats__signed(_dv, 2) + "/s";
        case "mult_pct": case "pct": return stats__signed(_dv * 100, 1) + "%";
        case "times": return stats__signed(_dv, 2);
    }
    return stats__signed(_dv, 1);
}

function stats__signed(_v, _dec) {
    var _t = string_format(abs(_v), 1, _dec);
    return ((_v >= 0) ? "+" : "-") + _t;
}

/// @function stats_name(ix)
/// @returns {String} Player-visible stat name (T())
function stats_name(_ix) {
    var _G = global.__stats.G;
    return (_ix >= 0 && _ix < _G.n) ? T(_G.name_key[_ix]) : "?";
}
