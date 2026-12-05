/// scr_necro_dev (IDE folder Debug) — Step 24 console: corpses | corpse age <id> <days> | corpse spawn <def> [level]
/// [n] [tier=<t>] | souls <n> | legion. Plus the F3 line. Docs: docs/systems/corpses_souls.md.

/// @function necro_dev_init()
function necro_dev_init() {
    con_register("corpses", "corpses: nearby corpses (id, def, level, stage)", necro_dev__cmd_list);
    con_register("corpse age", "corpse age <id> <days>: decay a corpse", necro_dev__cmd_age,
        [{ name: "id", type: "int" }, { name: "days", type: "float" }]);
    con_register("corpse spawn", "corpse spawn <def> [level] [n] [tier=<t>]", necro_dev__cmd_spawn,
        [{ name: "def", type: "string" }, { name: "level", type: "int", optional: true, def: 1 }, { name: "n", type: "int", optional: true, def: 1 },
         { name: "tier", type: "string", optional: true, def: "" }]);
    con_register("souls", "souls <n>: set Soul Essence", necro_dev__cmd_souls, [{ name: "n", type: "int" }]);
    con_register("legion", "legion: entries and capacity (read only)", necro_dev__cmd_legion);
    dev_overlay_add_section("necro", necro_dev__overlay);
}

function necro_dev__cmd_list(_a) {
    var _h = actor_player_hero();
    var _C = global.__combat;
    var _n = 0;
    for (var _k = 0; _k < _C.c_n; _k++) {
        var _i = (_C.c_head + _k) mod _C.cfg.corpse_cap;
        if (_h == undefined || _C.c_map[_i] != _h.map_id || point_distance(_h.pos_x, _h.pos_y, _C.c_x[_i], _C.c_y[_i]) > 320) continue;
        var _uid = _C.c_uid[_i];
        con_print(string(_uid) + ": " + _C.c_def[_i] + " level " + string(_C.c_lv[_i]) + ", " + corpse_stage_name(corpse_stage_of(_C.c_decay[_i]))
            + " (" + string_format(_C.c_decay[_i], 1, 2) + ")" + (spell_corpse_reserved(_uid) ? ", reserved" : ""));
        _n += 1;
    }
    con_print(string(_n) + " nearby, " + string(_C.c_n) + " total");
}

function necro_dev__cmd_age(_a) {
    var _c = corpse_info(_a.id);
    if (_c == undefined) { con_error("no corpse " + string(_a.id) + " (corpses)"); return; }
    corpse_add_decay(_a.id, _a.days * 1440 / corpse_life_minutes(_c.size));
    con_ok("aged");
}

function necro_dev__cmd_spawn(_a) {
    var _h = actor_player_hero();
    if (_h == undefined) { con_error("no hero"); return; }
    if (actor_def(_a.def) == undefined) { con_error("unknown def '" + _a.def + "'"); return; }
    var _tier = (string_pos("tier=", _a.tier) == 1) ? real(string_delete(_a.tier, 1, 5)) : -1;
    var _n = clamp(_a.n, 1, 1000);
    var _first = -1;
    for (var _i = 0; _i < _n; _i++) {
        var _ang = _i * 47, _d = 24 + (_i mod 12) * 5;
        var _uid = combat_corpse_add_at(_a.def, clamp(_a.level, 1, 100), _h.pos_x + lengthdir_x(_d, _ang), _h.pos_y + lengthdir_y(_d, _ang), _h.map_id);
        if (_tier > 0) corpse_set_tier(_uid, _tier);
        if (_first < 0) _first = _uid;
    }
    con_ok("spawned " + string(_n) + " from id " + string(_first) + ", total " + string(combat_corpse_count()));
}

function necro_dev__cmd_souls(_a) {
    soul_set(_a.n);
    con_ok("souls " + string(soul_count()));
}

function necro_dev__cmd_legion(_a) {
    var _E = legion_entries();
    for (var _i = 0; _i < array_length(_E); _i++) {
        var _e = _E[_i];
        var _act = actor_get(_e.aid);
        con_print(string(_e[$ "id"]) + ": " + _e.name + " " + _e.state + ", tier " + string(_e.tier) + ", level " + string(_e.level)
            + ", hp " + string(round((_act != undefined) ? actor_get_hp(_act) : max(0, _e.hp))));
    }
    var _h = actor_player_hero();
    if (_h != undefined) con_print("capacity " + string(legion_used()) + " / " + string(floor(actor_get_stat(_h, "legion_capacity")))
        + ", active " + string(legion_active_count()) + " / " + string(floor(actor_get_stat(_h, "active_minions"))));
}

function necro_dev__overlay(_lines, _cols) {
    if (!variable_global_exists("__corpse") || global.__corpse == undefined) return;
    array_push(_lines, "necro: corpses " + string(combat_corpse_count()) + ", decay pass " + string_format(global.__corpse.ms, 1, 3)
        + " ms, souls " + string(soul_count()) + ", minions " + string(legion_active_count()));
    array_push(_cols, c_white);
}
