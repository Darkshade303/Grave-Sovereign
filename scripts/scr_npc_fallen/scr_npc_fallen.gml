// scr_npc_fallen (IDE folder Magic) — Step 55: raising a townsperson. The Step 24 pipeline is unchanged; this file
// only answers its questions for a body that carries an `npc` block: which row it rises from (fallen.json by class),
// whether the Dominion rite is known, what the minion looks like, which class abilities it keeps and what it costs
// beyond Mana and Souls. A LegionEntry keeps origin.kind "fallen" with a full copy of the person, because the record
// may be gone. Docs: docs/systems/grudges.md.

#macro FALLEN_OWNER "npc_fallen"

/// @function npc_fallen_init()
/// @description Boot, after legion_init and tree_init: data, the tree system and the moral cost listener.
function npc_fallen_init() {
    var _doc = data_load_json("data/fallen.json");
    global.__fallen = {
        by: {}, taint: data_bal("fallen.taint", 10), fear_days: data_bal("fallen.fresh_fear_days", 3), fear: data_bal("fallen.fear", 5),
        sig: data_bal("fallen.desecration_significance", 0.9), pallor: data_bal("fallen.pallor", 0.55), pending: undefined
    };
    var _rows = is_struct(_doc) ? data_get(_doc, "rows", []) : [];
    for (var _i = 0; _i < array_length(_rows); _i++) global.__fallen.by[$ _rows[_i].id] = _rows[_i];
    if (array_length(_rows) == 0) log_error("fallen", "data/fallen.json is missing or empty");
    tree_system_register("dominion_raise_fallen", true);
    evt_on("raise_succeeded", FALLEN_OWNER, npc_fallen__on_raised);
}

/// @function npc_fallen_shutdown()
function npc_fallen_shutdown() {
    if (variable_global_exists("__fallen")) evt_off_owner(FALLEN_OWNER);
}

/// @function npc_fallen_unlocked()
/// @returns {Bool} The Dominion rite is known (the tree node `raise_fallen_node` teaches the spell)
function npc_fallen_unlocked() { return spell_knows("raise_fallen"); }

/// @function npc_fallen_tier(level, class_bonus)
/// @returns {Real} Pure: clamp(2 + floor(level / 12) + bonus, 2, 9)
function npc_fallen_tier(_level, _bonus) { return clamp(2 + floor(_level / 12) + _bonus, 2, 9); }

/// @function npc_fallen_bio_key(record)
/// @returns {String} The person's life in one line (kept on the body)
function npc_fallen_bio_key(_n) { return npc_bio(_n); }

/// @function npc_fallen_block(corpse_id)
/// @returns {Struct|Undefined} The dead townsperson of a corpse
function npc_fallen_block(_uid) {
    var _i = combat_corpse_index(_uid);
    return (_i < 0) ? undefined : global.__combat.c_npc[_i];
}

/// @function npc_fallen_row(block)
/// @description A Step 20 style species row for this body, so the Step 24 code reads it like any monster's.
/// @returns {Struct|Undefined}
function npc_fallen_row(_b) {
    var _r = global.__fallen.by[$ _b.cls];
    if (_r == undefined) return undefined;
    var _R = _r.raise;
    return { id: "fallen_" + _b.cls, name_key: "actor.fallen_" + _b.cls, tags: ["humanoid"], family: "fallen",
             raise: { allowed: _R.allowed, requires: "perk_dominion", undead_def: _R.undead_def,
                      tier: npc_fallen_tier(_b.level, _R.tier_base), soul_cost: _R.soul_cost, evolution_line: [] } };
}

/// @function npc_fallen_check(corpse_id)
/// @returns {String} "" or requires | norise | harvested (the Step 24 refusal codes)
function npc_fallen_check(_uid) {
    var _b = npc_fallen_block(_uid);
    var _row = npc_fallen_row(_b);
    if (_row == undefined || !_row.raise.allowed || actor_def(_row.raise.undead_def) == undefined) return "norise";
    if ((global.__combat.c_flags[combat_corpse_index(_uid)] & CORPSE_F_HARVESTED) != 0 && global.__legion.cfg.blocks) return "harvested";
    if (!npc_fallen_unlocked()) return "requires";
    return "";
}

/// @function npc_fallen_origin(corpse_id, corpse_level, quality, map_id)
/// @returns {Struct} The LegionEntry origin of a raised townsperson (also remembers the body for the moral cost)
function npc_fallen_origin(_uid, _lv, _q, _map) {
    var _C = global.__combat;
    var _i = combat_corpse_index(_uid);
    var _b = _C.c_npc[_i];
    var _look = undefined;
    if (is_array(_C.c_layers[_i])) _look = { layers: util_deep_copy(_C.c_layers[_i]), tints: util_struct_copy(_C.c_tints[_i] ?? {}) };
    var _npc = {
        npc_id: _b.id, def_id: _b[$ "def"] ?? "", cls: _b.cls, job: _b[$ "job"] ?? "", level_at_death: _b.level,
        traits: util_deep_copy(_b[$ "traits"] ?? []), bio: _b[$ "bio"] ?? "", name: _b.name, town: _b.town,
        died: _C.c_time[_i], appearance: _look
    };
    global.__fallen.pending = _npc;
    var _o = { kind: "fallen", species: "fallen_" + _b.cls, corpse_level: _lv, quality: _q, time: clock_total(), map_id: _map, npc: _npc };
    return _o;
}

/// @function npc_fallen_look(npc_copy)
/// @description Their own layers under the undead tint: every colour washed toward a cold grey-green.
/// @returns {Struct|Undefined} {layers, tints}
function npc_fallen_look(_npc) {
    var _ap = _npc[$ "appearance"];
    if (!is_struct(_ap)) return undefined;
    var _k = global.__fallen.pallor;
    var _cold = make_colour_rgb(112, 132, 148);
    var _tints = {};
    var _names = variable_struct_get_names(_ap.tints);
    for (var _i = 0; _i < array_length(_names); _i++) _tints[$ _names[_i]] = merge_colour(_ap.tints[$ _names[_i]], _cold, _k);
    _tints[$ "skin"] = merge_colour(_ap.tints[$ "skin"] ?? c_white, make_colour_rgb(128, 160, 140), 0.8);
    return { layers: _ap.layers, tints: _tints };
}

/// @function npc_fallen_abilities(class_id, level)
/// @returns {Array<String>} Class abilities the minion keeps (npc_abilities.json ids)
function npc_fallen_abilities(_cls, _level) {
    var _c = global.__npc.class_by[$ _cls];
    return (_c == undefined) ? [] : ai_npc__abilities(data_get(_c, "abilities", []), _level);
}

/// @function npc_fallen_cast(minion_actor, mind, entry, target)
/// @description From the minion brain: one class ability when one fits (cooldowns in kit_cd, kept on the mind).
/// @returns {Bool}
function npc_fallen_cast(_a, _m, _e, _t) {
    var _o = _e.origin;
    if (!is_struct(_o) || _o[$ "kind"] != "fallen" || _a.state == ActorState.ATTACK || _a.state == ActorState.CAST || spell_is_casting(_a.aid)) return false;
    var _kit = npc_fallen_abilities(_o.npc.cls, _e.level);
    if (_m[$ "kit_cd"] == undefined) _m.kit_cd = {};
    var _now = global.__legion.time;
    var _d = point_distance(_a.pos_x, _a.pos_y, _t.pos_x, _t.pos_y);
    for (var _i = 0; _i < array_length(_kit); _i++) {
        var _S = spell_def(_kit[_i]);
        if (_S == undefined || (_m.kit_cd[$ _kit[_i]] ?? 0) > _now) continue;
        var _heal = array_length(_S.effects) > 0 && _S.effects[0][$ "kind"] == "heal";
        var _who = _heal ? _a : _t;
        if (_heal && actor_get_hp(_a) > actor_get_hp_max(_a) * 0.6) continue;
        if (!_heal && (_d - _t.hit_radius > _S.range || !_m.los)) continue;
        if (array_get_index(_S.tags, "vs_undead") >= 0 && array_get_index(combat_cdef(_t.def_id).tags, "undead") < 0) continue;
        var _aim = { x: _who.pos_x, y: _who.pos_y, aid: _who.aid, angle: point_direction(_a.pos_x, _a.pos_y, _who.pos_x, _who.pos_y) };
        if (spell_cast(_a, _kit[_i], _aim) != "") continue;
        _m.kit_cd[$ _kit[_i]] = _now + _S.cooldown;
        return true;
    }
    return false;
}

/// Raising a person: Taint, the family's memory (which doubles their thirst for revenge) and fear in a fresh wound.
function npc_fallen__on_raised(_p) {
    var _F = global.__fallen;
    var _npc = _F.pending;
    _F.pending = undefined;
    if (_npc == undefined || _p.caster != actor_player_aid()) return;
    var _E = legion_entries();
    var _e = undefined;
    for (var _i = array_length(_E) - 1; _i >= 0; _i--) {
        var _o = _E[_i].origin;
        if (is_struct(_o) && _o[$ "kind"] == "fallen" && _o.npc.npc_id == _npc.npc_id) { _e = _E[_i]; break; }
    }
    var _h = actor_player_hero();
    if (_h != undefined) stats_taint_add(_F.taint, "raise_fallen");
    mem_family(_npc.npc_id, "desecration", _F.sig);
    npc_avenger_desecrated(_npc.npc_id);
    if (town_get(_npc.town) != undefined && clock_total() - _npc.died <= _F.fear_days * 1440) npc_fear_add(_npc.town, _F.fear);
    global.__fallout.st.raised += 1;
    story_titles_check();
    if (_e != undefined) evt_emit("fallen_raised", { entry_id: _e[$ "id"], npc_id: _npc.npc_id, tier: _e.tier });
}
