/// scr_combat_dev (IDE folder Debug) — Step 19 console commands (prefix combat_):
///   dmg <amount> [type] [id|self] | god [on|off] | status <id> [secs] [stacks] [id|self] | status list | shoot |
///   revive | dps [on|off] | dps reset | debug combat [on|off] | aim_assist <0-100> | combat
/// Targets default to the actor nearest the mouse (the hero excluded). Docs: docs/systems/combat.md §11.

/// @function combat_dev_init()
function combat_dev_init() {
    con_register("dmg", "dmg <amount> [type] [id|self]: full pipeline, hero attacker, nearest to mouse", combat_dev__cmd_dmg,
        [{ name: "amount", type: "float" }, { name: "type", type: "string", optional: true, def: "physical" },
         { name: "target", type: "string", optional: true, def: "" }]);
    con_register("god", "god [on|off]: the hero ignores all damage", combat_dev__cmd_god,
        [{ name: "on", type: "bool", optional: true }]);
    con_register("status", "status <id> [secs] [stacks] [id|self]: apply to nearest-to-mouse or self", combat_dev__cmd_status,
        [{ name: "id", type: "string" }, { name: "a", type: "string", optional: true, def: "" },
         { name: "b", type: "string", optional: true, def: "" }, { name: "c", type: "string", optional: true, def: "" }]);
    con_register("status list", "status list: status ids; the target's active statuses", combat_dev__cmd_status_list);
    con_register("shoot", "shoot: the hero fires a test bolt along its aim (pad: aim assist)", combat_dev__cmd_shoot);
    con_register("revive", "revive: the dead hero lives again at full vitals (Step 29: real respawn)", combat_dev__cmd_revive);
    con_register("dps", "dps [on|off]: DPS meter (5 s rolling, total, max hit, crit rate)", combat_dev__cmd_dps,
        [{ name: "on", type: "bool", optional: true }]);
    con_register("dps reset", "dps reset: clear the DPS meter", combat_dev__cmd_dps_reset);
    con_register("debug combat", "debug combat [on|off]: draw hit shapes, hit radii, projectiles", combat_dev__cmd_debug,
        [{ name: "on", type: "bool", optional: true }]);
    con_register("aim_assist", "aim_assist <0-100>: gamepad aim assist strength in %", combat_dev__cmd_aim,
        [{ name: "pct", type: "int" }]);
    con_register("combat", "combat: counters (hits, kills, pools, corpses, XP awarded)", combat_dev__cmd_info);
    evt_on("actor_killed", "combat_dev", combat_dev__on_killed);      // acceptance: kill credit shows in the log
}

function combat_dev__on_killed(_p) {
    var _s = "actor_killed " + string(_p.victim_id) + " " + _p.def_id + " (Lv " + string(_p.level) + ") credit " + _p.credit.kind
        + " actor " + string(_p.credit.actor_id) + ((_p.credit.owner_id >= 0) ? " owner " + string(_p.credit.owner_id) : "")
        + " via " + _p.credit.source_id + ", contributors " + string(_p.contributor_n);
    log_info("combat", _s);
}

/// Target resolution: "self" -> hero, a number -> actor id, "" -> nearest to the mouse (hero excluded, 48 px).
function combat_dev__target(_s) {
    var _h = actor_player_hero();
    if (_s == "self") { if (_h == undefined) con_error("no hero"); return _h; }
    if (_s != "") {
        var _id = real(string_digits(_s));
        var _a = actor_get(_id);
        if (_a == undefined) con_error("no actor " + _s);
        return _a;
    }
    var _t = actor_query_nearest(actor_current_map_id(), render_mouse_world_x(), render_mouse_world_y(), 48, ACTOR_KIND_ALL, (_h != undefined) ? _h.aid : -1, true);
    if (_t == undefined) con_error("no actor within 48 px of the mouse (or give an id / self)");
    return _t;
}

function combat_dev__cmd_dmg(_a) {
    var _t = combat_dev__target(_a.target);
    if (_t == undefined) return;
    var _ty = combat_type_index(string_lower(_a.type));
    if (_ty < 0) { con_error("unknown type '" + _a.type + "' (physical fire frost shock poison necrotic holy)"); return; }
    if (_a.amount <= 0) { con_error("amount must be > 0"); return; }
    var _A = combat_attack("dev_dmg");
    if (_A == undefined) { con_error("attack dev_dmg missing in data/attacks.json"); return; }
    var _C = global.__combat;
    var _hero = actor_player_hero();
    var _S = combat_snapshot(_C.S, _hero, _A, _a.amount, _ty);
    var _hp0 = actor_get_hp(_t);
    var _R = combat_deal(_S, _t);
    if (_R.ignored) { con_warn("dmg ignored (" + (actor_is_invuln(_t) ? "i-frames" : (combat_god() ? "god mode" : "dead / gone")) + ")"); return; }
    con_ok("dmg " + string(_a.amount) + " " + combat_type_name(_ty) + " -> " + string(_t.aid) + " " + _t.def_id + ": "
        + (_R.immune ? "Immune" : string(_R.amount) + (_R.crit ? " crit" : "") + " (hp " + string(round(_hp0)) + " -> " + string(round(actor_get_hp(_t)))
        + ((_R.absorbed > 0) ? ", absorbed " + string(_R.absorbed) : "") + ")") + (_R.killed ? " KILLED" : ""));
}

function combat_dev__cmd_god(_a) {
    var _on = (_a.on == undefined) ? !combat_god() : _a.on;
    combat_set_god(_on);
    con_ok("god " + (_on ? "on" : "off"));
}

function combat_dev__cmd_status(_a) {
    var _sd = combat_status_def(string_lower(_a.id));
    if (_sd == undefined) { con_error("unknown status '" + _a.id + "' (status list)"); return; }
    var _secs = -1, _stacks = 1, _tgt = "";
    var _nums = 0;
    var _tok = [_a.a, _a.b, _a.c];
    for (var _i = 0; _i < 3; _i++) {
        var _s = string_lower(_tok[_i]);
        if (_s == "") continue;
        if (_s == "self") { _tgt = "self"; continue; }
        if (string_digits(_s) == "" && string_pos(".", _s) == 0) { con_error("bad argument '" + _s + "'"); return; }
        var _v = real(_s);
        if (_nums == 0) _secs = _v; else if (_nums == 1) _stacks = _v; else _tgt = _s;
        _nums += 1;
    }
    var _t = combat_dev__target(_tgt);
    if (_t == undefined) return;
    var _h = actor_player_hero();
    var _ok = combat_status_apply(_t, _sd.id, _secs, _stacks, (_h != undefined) ? _h.aid : -1, (_h != undefined) ? CombatCredit.PLAYER : CombatCredit.ENVIRONMENT, -1);
    if (!_ok) { con_warn("status " + _sd.id + " refused on " + string(_t.aid) + " " + _t.def_id + " (immune, dead or full)"); return; }
    if (_t.kind != ActorKind.PLAYER) hud_target_set(_t.aid);     // its icons show in the target frame
    con_ok("status " + _sd.id + " on " + string(_t.aid) + " " + _t.def_id + ": " + string_format(combat_status_remaining(_t, _sd.id), 1, 2)
        + " s, stacks " + string(combat_status_stacks(_t, _sd.id)));
}

function combat_dev__cmd_status_list(_a) {
    var _C = global.__combat;
    con_print("statuses: " + util_str_join(_C.st_ids, " "));
    var _h = actor_player_hero();
    var _t = actor_query_nearest(actor_current_map_id(), render_mouse_world_x(), render_mouse_world_y(), 48, ACTOR_KIND_ALL, (_h != undefined) ? _h.aid : -1, true);
    var _who = [_h, _t];
    for (var _w = 0; _w < 2; _w++) {
        var _x = _who[_w];
        if (_x == undefined || _x.cb == undefined) continue;
        var _B = _x.cb;
        var _s = string(_x.aid) + " " + _x.def_id + ":";
        for (var _i = 0; _i < _B.n; _i++) _s += " " + _B.sd[_i].id + " x" + string(_B.stk[_i]) + " " + string_format(_B.rem[_i], 1, 1) + "s";
        if (_B.n == 0) _s += " none";
        con_print(_s);
    }
}

function combat_dev__cmd_shoot(_a) {
    var _h = actor_player_hero();
    if (_h == undefined || !_h.alive) { con_error("no living hero"); return; }
    var _Ctl = actor_player_control();
    var _ang = _Ctl.aim;
    var _A = combat_attack("test_bolt");
    if (_A == undefined) { con_error("attack test_bolt missing"); return; }
    if (_Ctl.aim_src == PcAim.STICK) _ang = combat_aim_assist(_h, _ang, _A.proj.speed * _A.proj.life / global.__combat.cfg.aa_reach);
    if (!combat_fire_projectile(_h, "test_bolt", _ang)) { con_warn("projectile pool full"); return; }
    con_ok("shoot: angle " + string(round(_ang)) + (_Ctl.aim_src == PcAim.STICK ? " (stick + assist)" : "") + ", live " + string(combat_projectile_count()));
}

function combat_dev__cmd_revive(_a) {
    actor_death_reset("revive");                          // Step 29: ends a death sequence in progress (screen, fade)
    if (combat_revive()) con_ok("revived"); else con_warn("the hero is not dead");
}

function combat_dev__cmd_dps(_a) {
    var _C = global.__combat;
    _C.dps_on = (_a.on == undefined) ? !_C.dps_on : _a.on;
    _C.dps_refresh = 0;
    con_ok("dps meter " + (_C.dps_on ? "on" : "off"));
}

function combat_dev__cmd_dps_reset(_a) {
    combat_dps_reset();
    con_ok("dps reset");
}

function combat_dev__cmd_debug(_a) {
    var _C = global.__combat;
    _C.debug = (_a.on == undefined) ? !_C.debug : _a.on;
    con_ok("debug combat " + (_C.debug ? "on" : "off"));
}

function combat_dev__cmd_aim(_a) {
    combat_set_aim_assist(clamp(_a.pct, 0, 100) / 100);
    con_ok("aim assist " + string(clamp(_a.pct, 0, 100)) + " %");
}

function combat_dev__cmd_info(_a) {
    var _C = global.__combat;
    con_print("combat: hits " + string(_C.hits) + ", dot ticks " + string(_C.dots) + ", kills " + string(_C.kills) + ", statuses applied " + string(_C.st_applied)
        + ", XP awarded " + string(_C.xp_awarded));
    con_print("pools: projectiles " + string(_C.p_live_n) + " live / " + string(_C.p_free_n) + " free (cap " + string(_C.cfg.proj_cap) + ", fired " + string(_C.p_fired)
        + ", peak " + string(_C.p_peak) + ", refused " + string(_C.p_dropped) + "), effects " + string(_C.e_n) + "/" + string(_C.cfg.fx_cap)
        + ", numbers " + string(_C.n_count) + "/" + string(_C.cfg.num_cap) + ", corpses " + string(_C.c_n) + "/" + string(_C.cfg.corpse_cap));
    con_print("update " + string_format(dev_prof_avg_ms("combat"), 1, 3) + " ms (budget " + string(_C.cfg.budget_ms) + "), queries " + string(_C.queries)
        + ", god " + (_C.god ? "on" : "off") + ", combo next " + string(combat_hero_chain() + 1));
}
