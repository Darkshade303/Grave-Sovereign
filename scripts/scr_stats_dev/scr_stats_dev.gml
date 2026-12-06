/// scr_stats_dev (IDE folder Debug) — Step 18 console commands for stats and progression (prefix stats_):
///   xp <n> | xp kill <level> | level <n> | points [attr|skill] <n> | stat <attr> <n> | stat mod <stat> <add|mul|ovr>
///   <value> [secs] | stat reset | stat respec | stat clear | stats [stat_id] | curve [from] [to]
/// Every command acts on the hero (PLAYING). Docs: docs/systems/stats.md.

/// @function stats_dev_init()
function stats_dev_init() {
    con_register("xp", "xp <n>: give the hero n XP (level-ups, events)", stats_dev__cmd_xp,
        [{ name: "n", type: "int" }]);
    con_register("xp kill", "xp kill <level>: XP of an even-rarity kill of that level, given to the hero", stats_dev__cmd_xp_kill,
        [{ name: "level", type: "int" }]);
    con_register("level", "level <n>: raise the hero to level n (never lowers; points + events)", stats_dev__cmd_level,
        [{ name: "n", type: "int" }]);
    con_register("points", "points [attr|skill] <n>: add unspent attribute (default) or skill points", stats_dev__cmd_points,
        [{ name: "a", type: "string" }, { name: "b", type: "int", optional: true, def: -999999 }]);
    con_register("stat", "stat <attr> <n>: set invested points of an attribute (0..cap, free)", stats_dev__cmd_stat,
        [{ name: "attr", type: "string" }, { name: "n", type: "int" }]);
    con_register("stat mod", "stat mod <stat> <add|mul|ovr> <value> [secs]: dev modifier on the hero", stats_dev__cmd_mod,
        [{ name: "stat", type: "string" }, { name: "op", type: "string" }, { name: "value", type: "float" },
         { name: "secs", type: "float", optional: true, def: 0 }]);
    con_register("stat reset", "stat reset: hero back to level 1, no points, no dev modifiers", stats_dev__cmd_reset);
    con_register("stat respec", "stat respec: refund invested points (free up to level 10)", stats_dev__cmd_respec);
    con_register("stat clear", "stat clear: remove every dev modifier (stat mod) from the hero", stats_dev__cmd_clear);
    con_register("stats", "stats [stat_id]: hero summary, or one stat with its modifiers", stats_dev__cmd_stats,
        [{ name: "id", type: "string", optional: true, def: "" }]);
    con_register("curve", "curve [from] [to]: XP curve rows (xp_next, total, kills at even level)", stats_dev__cmd_curve,
        [{ name: "from", type: "int", optional: true, def: 1 }, { name: "to", type: "int", optional: true, def: 10 }]);
}

function stats_dev__hero() {
    var _h = actor_player_hero();
    if (_h == undefined) con_error("no hero (start or load a game: PLAYING)");
    return _h;
}

function stats_dev__attr_ix(_name) {
    var _i = array_get_index(stats_attr_ids(), string_lower(_name));
    if (_i < 0) con_error("unknown attribute '" + _name + "' (might vigor agility intellect willpower command)");
    return _i;
}

function stats_dev__cmd_xp(_a) {
    var _h = stats_dev__hero();
    if (_h == undefined) return;
    if (_a.n <= 0) { con_error("xp: n must be > 0"); return; }
    var _l = stats_add_xp(_h, _a.n, "dev");
    con_ok("xp +" + string(_a.n) + (_l > 0 ? (" (" + string(_l) + " level-ups)") : "") + ": level " + string(stats_level(_h))
        + ", " + string(stats_xp(_h)) + "/" + string(stats_xp_next(stats_level(_h))));
}

function stats_dev__cmd_xp_kill(_a) {
    var _h = stats_dev__hero();
    if (_h == undefined) return;
    var _xp = stats_kill_xp(_a.level, stats_level(_h));
    var _l = stats_add_xp(_h, _xp, "dev_kill");
    con_ok("kill of a level " + string(_a.level) + " monster: +" + string(_xp) + " XP (K " + string_format(stats_kills_per_level(_a.level), 1, 1)
        + ", diff x" + string_format(stats_diff_mult(_a.level - (stats_level(_h) - _l)), 1, 2) + ")" + (_l > 0 ? (", " + string(_l) + " level-ups") : ""));
}

function stats_dev__cmd_level(_a) {
    var _h = stats_dev__hero();
    if (_h == undefined) return;
    var _cur = stats_level(_h);
    if (_a.n <= _cur) { con_warn("level: hero is level " + string(_cur) + " (the command only raises; `stat reset` for level 1)"); return; }
    var _n = stats_raise_level(_h, _a.n);
    con_ok("level " + string(stats_level(_h)) + " (+" + string(_n) + "): " + string(stats_attr_points(_h)) + " attribute / "
        + string(stats_skill_points(_h)) + " skill points unspent");
}

function stats_dev__cmd_points(_a) {
    var _h = stats_dev__hero();
    if (_h == undefined) return;
    var _R = stats_record(_h);
    var _kind = "attr", _n = 0;
    if (_a.b == -999999) {
        // one argument: the count
        if (string_digits(_a.a) == "" ) { con_error("points: usage points [attr|skill] <n>"); return; }
        _n = real(_a.a);
    } else {
        _kind = string_lower(_a.a);
        _n = _a.b;
    }
    if (_kind == "skill") tree_grant(_n);               // Step 26: counted as a grant so the point invariant holds
    else if (_kind == "attr") _R.ap = max(0, _R.ap + _n);
    else { con_error("points: kind is attr or skill"); return; }
    con_ok("points: " + string(_R.ap) + " attribute / " + string(_R.sp) + " skill unspent");
}

function stats_dev__cmd_stat(_a) {
    var _h = stats_dev__hero();
    if (_h == undefined) return;
    var _i = stats_dev__attr_ix(_a.attr);
    if (_i < 0) return;
    stats_set_invested(_h, _i, _a.n);
    con_ok(_a.attr + " = " + string(stats_invested(_h, _i)) + " invested (effective " + string(stats_attr_value(_h, _i)) + ")");
}

function stats_dev__cmd_mod(_a) {
    var _h = stats_dev__hero();
    if (_h == undefined) return;
    var _ix = stats_index(_a.stat);
    if (_ix < 0) { con_error("stat mod: unknown stat '" + _a.stat + "' (`stats` lists them)"); return; }
    var _op = stats_op_from_name(string_lower(_a.op));
    if (_op < 0) { con_error("stat mod: op is add, mul or ovr"); return; }
    var _S = global.__stats;
    _S.dev_seq += 1;
    var _src = "dev:" + string(_S.dev_seq);          // a new source each time: dev modifiers stack
    var _ok = stats_mod_add(_h, _ix, _op, _a.value, _src, max(0, _a.secs));
    if (!_ok) { con_error("stat mod: refused (see the log)"); return; }
    con_ok(_a.stat + " " + stats_op_name(_op) + " " + string(_a.value) + (_a.secs > 0 ? (" for " + string(_a.secs) + " s") : " (permanent)")
        + " [" + _src + "] -> " + stats_format_value(_ix, stats_val(_h, _ix)) + " (" + string(stats_mod_count(_h)) + " modifiers)");
}

function stats_dev__cmd_reset(_a) {
    var _h = stats_dev__hero();
    if (_h == undefined) return;
    stats_reset_progress(_h);
    con_ok("hero reset: level 1, no points, no dev modifiers");
}

function stats_dev__cmd_respec(_a) {
    var _h = stats_dev__hero();
    if (_h == undefined) return;
    if (stats_respec(_h)) con_ok(T("stats.msg.respec_free") + " (" + string(stats_attr_points(_h)) + " points)");
    else con_warn(T("stats.msg.respec_refused", [stats_registry().respec_free]));
}

function stats_dev__cmd_clear(_a) {
    var _h = stats_dev__hero();
    if (_h == undefined) return;
    con_ok("removed " + string(stats_mod_remove_prefix(_h, "dev:")) + " dev modifiers");
}

function stats_dev__cmd_stats(_a) {
    var _h = stats_dev__hero();
    if (_h == undefined) return;
    var _R = stats_record(_h);
    var _G = stats_registry();
    if (_a.id != "") {
        var _ix = stats_index(_a.id);
        if (_ix < 0) { con_error("stats: unknown stat '" + _a.id + "'"); return; }
        con_print(_a.id + " = " + string(stats_val(_h, _ix)) + " (" + stats_format_value(_ix, stats_val(_h, _ix)) + "), base "
            + string(_G.base[_ix]) + ", range " + string(_G.vmin[_ix]) + ".." + string(_G.vmax[_ix]));
        for (var _j = 0; _j < _R.m_n; _j++) {
            if (_R.m_stat[_j] != _ix) continue;
            con_print("  " + _R.m_src[_j] + ": " + stats_op_name(_R.m_op[_j]) + " " + string(_R.m_val[_j])
                + ((_R.m_exp[_j] > 0) ? ("  " + string_format(_R.m_exp[_j] - stats_now(), 1, 1) + " s left") : "")
                + ((_R.m_op[_j] == StatsOp.OVR) ? ("  prio " + string(_R.m_prio[_j])) : ""));
        }
        return;
    }
    con_print("level " + string(_R.level) + "  xp " + string(_R.xp) + "/" + string(stats_xp_next(_R.level)) + "  points "
        + string(_R.ap) + " attr / " + string(_R.sp) + " skill  title '" + stats_title(_h) + "'  spell tier " + string(stats_spell_tier_cap(_h)));
    var _ids = stats_attr_ids();
    var _line = "";
    for (var _i = 0; _i < STATS_ATTR_N; _i++) _line += _ids[_i] + " " + string(_R.inv[_i]) + "  ";
    con_print(_line);
    _line = "";
    var _c = 0;
    for (var _s = STATS_ATTR_N; _s < _G.n; _s++) {
        _line += _G.ids[_s] + " " + stats_format_value(_s, stats_val(_h, _s)) + "  ";
        _c += 1;
        if (_c == 4) { con_print(_line); _line = ""; _c = 0; }
    }
    if (_line != "") con_print(_line);
    con_print(string(_R.m_n) + " modifiers, " + string(_R.recomputes) + " recomputes");
}

function stats_dev__cmd_curve(_a) {
    var _G = stats_registry();
    var _f = clamp(_a.from, 1, _G.level_cap), _t = clamp(_a.to, _f, _G.level_cap);
    if (_t - _f > 40) { _t = _f + 40; con_warn("curve: at most 41 rows (tools/xp_curve.py writes the full table)"); }
    for (var _l = _f; _l <= _t; _l++) {
        con_print("L" + string(_l) + "  next " + string(stats_xp_next(_l)) + "  total " + string(stats_xp_total(_l))
            + "  K " + string_format(stats_kills_per_level(_l), 1, 1) + "  kill " + string(stats_kill_xp(_l, _l)));
    }
    con_print("total to L" + string(_G.level_cap) + ": " + string(stats_xp_total(_G.level_cap)));
}
