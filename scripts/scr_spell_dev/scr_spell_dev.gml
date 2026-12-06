/// scr_spell_dev (IDE folder Debug) — Step 22 console commands:
///   cast <id> [level] | learn <id> | unlearn <id> | hotbar [slot] [id] | spells | spell info <id> [level] |
///   spellxp <id> <n> | spellxp pace | spelllvl <id> <n> | evolve <id> <5|10> <evo> | mana <n> | cd reset
/// Docs: docs/systems/spells.md.

/// @function spell_dev_init()
function spell_dev_init() {
    var _id = { name: "id", type: "string" };
    con_register("cast", "cast <id> [level]: the hero casts along the mouse aim", spell_dev__cmd_cast,
        [_id, { name: "level", type: "int", optional: true, def: 0 }]);
    con_register("learn", "learn <id>: add a spell to the book", spell_dev__cmd_learn, [_id]);
    con_register("unlearn", "unlearn <id>: forget a spell (XP kept)", spell_dev__cmd_unlearn, [_id]);
    con_register("hotbar", "hotbar [slot 1-8] [id|none]: show or assign", spell_dev__cmd_hotbar,
        [{ name: "slot", type: "int", optional: true, def: 0 }, { name: "id", type: "string", optional: true, def: "" }]);
    con_register("spells", "spells: every spell, known, level, XP", spell_dev__cmd_spells);
    con_register("spell info", "spell info <id> [level]: numbers of one spell level", spell_dev__cmd_info,
        [_id, { name: "level", type: "int", optional: true, def: 0 }]);
    con_register("spellxp", "spellxp <id> <n>: add spell XP", spell_dev__cmd_xp, [_id, { name: "n", type: "float" }]);
    con_register("spellxp pace", "spellxp pace: hours to L5 / L10 at the tuned rate", spell_dev__cmd_pace);
    con_register("spelllvl", "spelllvl <id> <n>: set a spell level", spell_dev__cmd_lvl, [_id, { name: "n", type: "int" }]);
    con_register("evolve", "evolve <id> <5|10> <evo|none>: choose an evolution", spell_dev__cmd_evolve,
        [_id, { name: "milestone", type: "int" }, { name: "evo", type: "string" }]);
    con_register("mana", "mana <n>: set the hero's mana", spell_dev__cmd_mana, [{ name: "n", type: "float" }]);
    con_register("vfx", "vfx <id>: spawn an effect at the cursor", spell_dev__cmd_vfx, [_id]);
    con_register("vfx list", "vfx list: every effect id", spell_dev__cmd_vfx_list);
    con_register("vfx stress", "vfx stress <n>: n particles + sprites around the hero", spell_dev__cmd_vfx_stress, [{ name: "n", type: "int" }]);
    con_register("cd reset", "cd reset: clear spell cooldowns and the GCD", spell_dev__cmd_cd);
}

function spell_dev__known_id(_id) {
    if (spell_def(_id) != undefined) return true;
    con_error("unknown spell '" + _id + "' (spells)");
    return false;
}

function spell_dev__cmd_cast(_a) {
    if (!spell_dev__known_id(_a.id)) return;
    var _h = actor_player_hero();
    if (_h == undefined) { con_error("no hero"); return; }
    var _why = spell_cast(_h, _a.id, spell_hero_aim(_h, actor_player_control(), _a.id), _a.level);
    if (_why == "") con_ok("cast " + _a.id); else con_warn("refused: " + spell_reason_text(_why) + " (" + _why + ")");
}

function spell_dev__cmd_learn(_a) {
    if (!spell_dev__known_id(_a.id)) return;
    if (spell_learn(_a.id)) con_ok("learned " + _a.id); else con_warn("already known or planned");
}

function spell_dev__cmd_unlearn(_a) {
    if (spell_unlearn(_a.id)) con_ok("unlearned " + _a.id); else con_warn("not known");
}

function spell_dev__cmd_hotbar(_a) {
    if (_a.slot <= 0) {
        var _s = "hotbar:";
        for (var _i = 0; _i < SPELL_SLOTS; _i++) _s += " " + string(_i + 1) + "=" + ((spell_hotbar_get(_i) == "") ? "-" : spell_hotbar_get(_i));
        con_print(_s);
        return;
    }
    var _id = (_a.id == "none") ? "" : _a.id;
    if (spell_hotbar_set(_a.slot - 1, _id)) con_ok("slot " + string(_a.slot) + " = " + ((_id == "") ? "-" : _id));
    else con_warn("refused: slot 1-8, and the spell must be known and live");
}

function spell_dev__cmd_spells(_a) {
    var _ids = spell_ids();
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _id = _ids[_i];
        var _lv = spell_level(_id);
        con_print(_id + ": " + (spell_knows(_id) ? "known" : "-") + ", level " + string(_lv) + ", xp " + string_format(spell_xp(_id), 1, 2)
            + " / " + ((_lv >= 10) ? "max" : string(spell_xp_next(_lv))) + ", cooldown " + string_format(spell_cooldown_left(_id), 1, 1));
    }
}

function spell_dev__cmd_info(_a) {
    if (!spell_dev__known_id(_a.id)) return;
    // Step 27: level 0 (default) = the hero's level with the hero's evolutions and modifiers (spell_book_resolve)
    var _B = global.__spell.book;
    var _R = (_a.level <= 0) ? spell_book_resolve(_a.id) : spell_resolve_modded(_a.id, _a.level, _B.e5[$ _a.id] ?? "", _B.e10[$ _a.id] ?? "");
    con_print(_a.id + " level " + string(_R.level) + " (tier " + string(_R.def.tier) + ", " + _R.def.school + ", " + _R.mode + ", " + _R.target + ")");
    con_print("power x" + string_format(_R.pw, 1, 2) + ", mana " + string_format(_R.cost.mana, 1, 2) + ", cooldown " + string_format(_R.cooldown, 1, 2)
        + " s, range " + string_format(_R.range, 1, 1) + " px, duration x" + string_format(_R.duration, 1, 2));
    var _h = actor_player_hero();
    var _mult = (_h == undefined) ? 1 : actor_get_stat(_h, "spell_dmg_mult");
    spell_dev__print_effects(_R, _R.effects, _mult);
    var _taint = data_bal("spells.taint." + _a.id, 0);
    if (_taint > 0) con_print("taint " + string(_taint) + " per cast (counted from Step 29)");
}

/// Damage as it leaves the hero (before the target's armor / resist; the hit rolls +-10 %, crits on top).
function spell_dev__print_effects(_R, _list, _mult) {
    for (var _i = 0; _i < array_length(_list); _i++) {
        var _e = _list[_i];
        var _k = _e[$ "kind"] ?? "";
        if (_k == "damage" || _k == "drain") {
            var _d = (_e[$ "base"] ?? 0) * _R.pw * _mult;
            con_print("  " + _k + " " + string_format(_d, 1, 1) + " " + (_e[$ "type"] ?? "necrotic") + " (" + string_format(_d * 0.9, 1, 1) + " - " + string_format(_d * 1.1, 1, 1) + ")");
        }
        if (_k == "projectile") con_print("  shards x" + string(floor(_e[$ "count"] ?? 1)) + ", fan " + string(_e[$ "spread"] ?? 0) + " deg, pierce " + string(floor(_e[$ "pierce"] ?? 0)) + ", speed x" + string_format(_e[$ "speed_mult"] ?? 1, 1, 2));
        if (_k == "drain" && (_e[$ "chain"] ?? 0) > 0) con_print("  chains to " + string(_e.chain) + " more at " + string(round((_e[$ "chain_mult"] ?? 0.5) * 100)) + " %, heals " + string(round((_e[$ "share"] ?? 0.5) * 100)) + " %");
        if (_k == "status") con_print("  status " + _e.status + " " + string_format((_e[$ "duration"] ?? 0) * _R.duration, 1, 1) + " s"
            + (((_e[$ "absorb"] ?? 0) > 0) ? ", absorbs " + string_format(_e.absorb * _R.pw, 1, 1) : ""));
        if (_k == "corpse_blast") con_print("  +" + string_format((_e[$ "per_level"] ?? 0) * _R.pw * _mult, 1, 1) + " per corpse level, radius " + string(_R.radius));
        if (_k == "spikes") con_print("  line " + string_format((_e[$ "length"] ?? 96) * spell_vfx_scale(_R), 1, 1) + " px");
        if (is_array(_e[$ "effects"])) spell_dev__print_effects(_R, _e.effects, _mult);
    }
}

function spell_dev__cmd_vfx(_a) {
    var _V = combat_vfx_row(_a.id);
    if (_V == undefined) { con_error("unknown vfx '" + _a.id + "' (vfx list)"); return; }
    if (_V.status != "" || _V.kind == "beam") { con_warn("'" + _a.id + "' is bound to a status / channel: cast the spell"); return; }
    combat_vfx_spawn(_V, render_mouse_world_x(), render_mouse_world_y(), 0, 1, -1, _V.loop ? 2 : -1);
    con_ok("spawned " + _a.id);
}

function spell_dev__cmd_vfx_list(_a) {
    var _ids = data_ids("vfx");
    var _s = "";
    for (var _i = 0; _i < array_length(_ids); _i++) _s += _ids[_i] + " ";
    con_print(_s);
}

function spell_dev__cmd_vfx_stress(_a) {
    var _h = actor_player_hero();
    if (_h == undefined) { con_error("no hero"); return; }
    combat_vfx_stress(clamp(_a.n, 0, 100000), _h.pos_x, _h.pos_y);
    con_ok("particles " + string(combat_vfx_particle_count()) + ", sprites " + string(combat_fx_count()));
}

function spell_dev__cmd_xp(_a) {
    if (!spell_dev__known_id(_a.id)) return;
    spell_add_xp(_a.id, _a.n);
    con_ok(_a.id + " level " + string(spell_level(_a.id)) + ", xp " + string_format(spell_xp(_a.id), 1, 2));
}

function spell_dev__cmd_pace(_a) {
    var _rate = global.__spell.cfg.xp_rate;
    var _h = spell_pace_hours(_rate);
    con_print("spell_xp_rate " + string_format(_rate, 1, 2) + ": L5 " + string_format(_h[0], 1, 2) + " h (target 2-3), L10 "
        + string_format(_h[1], 1, 2) + " h (target 15-20)");
}

function spell_dev__cmd_lvl(_a) {
    if (!spell_dev__known_id(_a.id)) return;
    var _old = spell_level(_a.id);
    spell_set_level(_a.id, _a.n);
    var _lv = spell_level(_a.id);
    if (_lv > _old) {                              // Step 27: the same events and toasts as earning the level
        spell_emit("spell_level_up", _a.id, _lv);
        ui_toast(T("spell.msg.level_up", [spell_name(_a.id), _lv]), "good");
        if (_lv == 5 || _lv == 10) spell_emit("spell_mastery", _a.id, _lv);
    }
    con_ok(_a.id + " level " + string(spell_level(_a.id)));
}

function spell_dev__cmd_evolve(_a) {
    if (!spell_dev__known_id(_a.id)) return;
    if (spell_evolve(_a.id, _a.milestone, (_a.evo == "none") ? "" : _a.evo)) con_ok("evolution set");
    else con_warn("refused: milestone 5 or 10, spell at that level, evolution id from spells.json");
}

function spell_dev__cmd_mana(_a) {
    var _h = actor_player_hero();
    if (_h == undefined) { con_error("no hero"); return; }
    actor_set_mana(_h, clamp(_a.n, 0, actor_get_mana_max(_h)));
    stats_mana_pause(_h, global.__spell.cfg.regen_pause);
    con_ok("mana " + string(round(actor_get_mana(_h))));
}

function spell_dev__cmd_cd(_a) {
    spell_cooldown_reset();
    con_ok("cooldowns cleared");
}
