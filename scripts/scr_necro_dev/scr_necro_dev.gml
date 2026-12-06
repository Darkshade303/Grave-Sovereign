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
    con_register("legion", "legion: entries, capacity, settings", necro_dev__cmd_legion);
    var _id = [{ name: "id", type: "string" }];
    con_register("legion store", "legion store <id|all>", necro_dev__cmd_store, _id);
    con_register("legion summon", "legion summon <id|all> (1 s each)", necro_dev__cmd_summon, _id);
    con_register("legion kill", "legion kill <id>: permanent death", necro_dev__cmd_kill, [{ name: "id", type: "int" }]);
    con_register("legion bonus", "legion bonus <key> <n> (source dev; 0 removes)", necro_dev__cmd_bonus,
        [{ name: "key", type: "string" }, { name: "n", type: "float" }]);
    con_register("legion stance", "legion stance <name> [id]", necro_dev__cmd_stance,
        [{ name: "name", type: "string" }, { name: "id", type: "int", optional: true, def: -1 }]);
    con_register("legion hall", "legion hall: the fallen", necro_dev__cmd_hall);
    con_register("legion debug", "legion debug: AI labels and leash", necro_dev__cmd_debug);
    // Step 25 part B
    con_register("legion xp", "legion xp <id> <n>: give XP (stops at hero level + level_cap)", necro_dev__cmd_xp,
        [{ name: "id", type: "int" }, { name: "n", type: "int" }]);
    con_register("legion evolve", "legion evolve <id>: evolve now (reasons when refused)", necro_dev__cmd_evolve, [{ name: "id", type: "int" }]);
    con_register("legion trait", "legion trait <id> <trait>: add a trait (max 3)", necro_dev__cmd_trait,
        [{ name: "id", type: "int" }, { name: "trait", type: "string" }]);
    con_register("legion bond", "legion bond <id> <n>: add bond (0..100)", necro_dev__cmd_bond,
        [{ name: "id", type: "int" }, { name: "n", type: "float" }]);
    con_register("legion rename", "legion rename <id> <name>", necro_dev__cmd_rename,
        [{ name: "id", type: "int" }, { name: "name", type: "string" }]);
    con_register("legion release", "legion release <id>: delete, no Souls", necro_dev__cmd_release, [{ name: "id", type: "int" }]);
    con_register("legion dismantle", "legion dismantle <id>: delete, Souls back", necro_dev__cmd_dismantle, [{ name: "id", type: "int" }]);
    con_register("legion_add", "legion_add <species> [level]", necro_dev__cmd_add,
        [{ name: "species", type: "string" }, { name: "level", type: "int", optional: true, def: 1 }]);
    con_register("raise", "raise: the nearest corpse, free (capacity applies)", necro_dev__cmd_raise);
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
        var _hp = (_act != undefined) ? actor_get_hp(_act) : _e.hp;
        con_print(string(_e[$ "id"]) + ": " + _e.name + " " + _e.state + (_e.broken ? " (broken)" : "") + ", tier " + string(_e.tier)
            + ", level " + string(_e.level) + " (xp " + string(_e.xp) + "/" + string(legion_xp_next(_e.level)) + ", bond " + string(floor(_e.bond))
            + ((array_length(_e.traits) > 0) ? (", " + util_str_join(_e.traits, "+")) : "") + "), hp " + ((_hp < 0) ? "full" : string(round(_hp))) + ", kills " + string(_e.kills)
            + ((_e.stance_override != "") ? (", " + _e.stance_override) : ""));
    }
    var _h = actor_player_hero();
    if (_h != undefined) con_print("capacity " + string(legion_used()) + " / " + string(legion_capacity_max(_h))
        + ", active " + string(legion_active_count()) + " / " + string(legion_active_limit(_h)));
    var _S = global.__legion.set;
    con_print("stance " + _S.stance + ", " + _S.formation + ", distance " + string(_S.follow) + (_S.hold ? ", holding" : ""));
}

/// Entry ids for "<id|all>" in the given state.
function necro_dev__ids(_arg, _state) {
    var _out = [];
    var _E = legion_entries();
    if (_arg == "all") {
        for (var _i = 0; _i < array_length(_E); _i++) if (_E[_i].state == _state) array_push(_out, _E[_i][$ "id"]);
    } else if (_arg != "" && string_digits(_arg) == _arg) array_push(_out, real(_arg));
    else con_error("expected an id or all");
    return _out;
}

function necro_dev__cmd_store(_a) {
    var _ids = necro_dev__ids(_a.id, "active");
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _why = legion_store(_ids[_i]);
        if (_why == "") con_ok("stored " + string(_ids[_i])); else con_warn(string(_ids[_i]) + ": " + _why);
    }
}

function necro_dev__cmd_summon(_a) {
    var _ids = necro_dev__ids(_a.id, "stored");
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _why = legion_summon(_ids[_i]);
        if (_why == "") con_ok("summoning " + string(_ids[_i])); else con_warn(string(_ids[_i]) + ": " + _why);
    }
}

function necro_dev__cmd_kill(_a) {
    var _e = legion_entry(_a.id);
    if (_e == undefined) { con_error("no entry " + string(_a.id)); return; }
    var _act = (_e.state == "active") ? actor_get(_e.aid) : undefined;
    if (_act != undefined) actor_kill(_act);
    else legion__queue_death(_a.id, "console", "");
    legion_resolve();
    con_ok("killed " + string(_a.id));
}

function necro_dev__cmd_bonus(_a) {
    if (!legion_bonus_set("dev", _a.key, _a.n)) { con_error("keys: " + util_str_join(legion_bonus_keys(), ", ")); return; }
    con_ok(_a.key + " total " + string(legion_bonus(_a.key)));
}

function necro_dev__cmd_stance(_a) {
    var _v = (_a.name == "none") ? "" : _a.name;
    if (legion_command("stance", _v, _a.id)) con_ok("stance " + _a.name);
    else con_error("stances: " + util_str_join(legion_stances(), ", ") + " (none clears an override)");
}

function necro_dev__cmd_hall(_a) {
    var _H = legion_hall();
    for (var _i = 0; _i < array_length(_H); _i++) {
        var _r = _H[_i];
        con_print(_r.name + " level " + string(_r.level) + ", kills " + string(_r.kills) + ", " + _r.cause + ", " + _r.date + ", " + _r.map_id);
    }
    con_print(string(array_length(_H)) + " fallen");
}

function necro_dev__cmd_debug(_a) {
    global.__legion.debug = !global.__legion.debug;
    con_ok("legion debug " + (global.__legion.debug ? "on" : "off"));
}

function necro_dev__cmd_xp(_a) {
    var _e = legion_entry(_a.id);
    if (_e == undefined) { con_error("no entry " + string(_a.id)); return; }
    var _g = legion_xp_add(_e, _a.n);
    con_ok(_e.name + ": level " + string(_e.level) + " (+" + string(_g) + "), cap " + string(legion_level_cap(actor_player_hero())));
}

function necro_dev__cmd_evolve(_a) {
    var _e = legion_entry(_a.id);
    if (_e == undefined) { con_error("no entry " + string(_a.id)); return; }
    var _why = legion_evolve_reasons(_e);
    if (array_length(_why) > 0) {
        for (var _i = 0; _i < array_length(_why); _i++) con_warn(_why[_i]);
        return;
    }
    legion_evolve(_a.id);
    con_ok(_e.name + " is now " + _e.undead_def);
}

function necro_dev__cmd_trait(_a) {
    var _r = legion_trait_add(_a.id, _a.trait);
    if (_r == "") con_ok("trait added"); else con_warn("refused: " + _r);
}

function necro_dev__cmd_bond(_a) {
    var _e = legion_entry(_a.id);
    if (_e == undefined) { con_error("no entry " + string(_a.id)); return; }
    legion_bond_add(_e, _a.n);
    legion__touch();
    con_ok("bond " + string_format(_e.bond, 1, 2));
}

function necro_dev__cmd_rename(_a) {
    var _r = legion_rename(_a.id, _a.name);
    if (_r == "") con_ok("renamed"); else con_warn("refused: " + _r + " (1 to 16 characters)");
}

function necro_dev__cmd_release(_a) {
    if (legion_release(_a.id) == "") con_ok("released " + string(_a.id)); else con_error("no entry " + string(_a.id));
}

function necro_dev__cmd_dismantle(_a) {
    var _e = legion_entry(_a.id);
    if (_e == undefined) { con_error("no entry " + string(_a.id)); return; }
    var _before = soul_count();
    legion_dismantle(_a.id);
    con_ok("dismantled, souls " + string(_before) + " -> " + string(soul_count()));
}

function necro_dev__cmd_add(_a) {
    var _why = legion_add_species(_a.species, _a.level);
    if (_why == "") con_ok("added " + _a.species + " (capacity used " + string(legion_used()) + ")");
    else con_warn("refused: " + _why);
}

function necro_dev__cmd_raise(_a) {
    var _h = actor_player_hero();
    if (_h == undefined) { con_error("no hero"); return; }
    var _uid = combat_corpse_find(_h.map_id, _h.pos_x, _h.pos_y, 200, _h.pos_x, _h.pos_y);
    if (_uid < 0) { con_warn("no corpse nearby"); return; }
    var _why = legion_raise_free(_h, _uid);
    if (_why == "raised") con_ok("raised"); else con_warn("refused: " + _why);
}

function necro_dev__overlay(_lines, _cols) {
    if (!variable_global_exists("__corpse") || global.__corpse == undefined) return;
    array_push(_lines, "necro: corpses " + string(combat_corpse_count()) + ", decay pass " + string_format(global.__corpse.ms, 1, 3)
        + " ms, souls " + string(soul_count()) + ", minions " + string(legion_active_count()));
    array_push(_cols, c_white);
}
