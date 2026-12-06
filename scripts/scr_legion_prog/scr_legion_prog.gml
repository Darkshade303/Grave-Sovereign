// scr_legion_prog (IDE folder Magic) — Step 25 part B: legion XP and levels, bond, traits, evolution lines, names,
// rename / release / dismantle, roster views for the Legion screen. Data: data/legion.json (schema docs/schemas/legion.md),
// balance `legion.*`. Docs: docs/systems/legion.md.

/// @function legion_data_load()
/// @description Reads data/legion.json (traits, evolution lines, name pools) into the legion state. A missing or broken
///              file is logged and leaves empty tables (no traits, no evolution, one fallback name pool).
function legion_data_load() {
    var _G = global.__legion;
    var _D = { traits: [], trait_ix: {}, lines: [], line_ix: {}, names: { any: ["Ash"] } };
    var _doc = undefined;
    try { _doc = data_load_json("data/legion.json"); } catch (_e) { _doc = undefined; log_error("legion", "data/legion.json unreadable"); }
    if (is_struct(_doc)) {
        var _t = _doc[$ "traits"] ?? [];
        for (var _i = 0; _i < array_length(_t); _i++) {
            var _r = _t[_i];
            if (!is_struct(_r) || !is_string(_r[$ "id"])) continue;
            var _tr = { id: _r.id, name_key: _r[$ "name_key"] ?? "", desc_key: _r[$ "desc_key"] ?? "", good: _r[$ "good"] ?? true,
                        weight: max(0.0001, _r[$ "weight"] ?? 1), hp_mult: _r[$ "hp_mult"] ?? 1, dmg_mult: _r[$ "dmg_mult"] ?? 1,
                        regen_pct: _r[$ "regen_pct"] ?? 0, bond_mult: _r[$ "bond_mult"] ?? 1, mods: _r[$ "mods"] ?? [] };
            _D.trait_ix[$ _tr.id] = array_length(_D.traits);
            array_push(_D.traits, _tr);
        }
        var _l = _doc[$ "lines"] ?? [];
        for (var _j = 0; _j < array_length(_l); _j++) {
            var _ln = _l[_j];
            if (!is_struct(_ln) || !is_string(_ln[$ "id"]) || !is_array(_ln[$ "stages"])) continue;
            _D.line_ix[$ _ln.id] = array_length(_D.lines);
            array_push(_D.lines, _ln);
        }
        var _n = _doc[$ "names"];
        if (is_struct(_n) && is_array(_n[$ "any"]) && array_length(_n.any) > 0) _D.names = _n;
    } else log_warn("legion", "data/legion.json missing: no traits, no evolution lines");
    _G.data = _D;
}

// =====================================================================================
// XP and levels
// =====================================================================================

/// @function legion_xp_next(level)
/// @description XP a minion needs from this level to the next: round(0.5 x the hero's xp_next); 0 at level 100.
/// @returns {Real}
function legion_xp_next(_lv) {
    var _n = stats_xp_next(_lv);
    return (_n <= 0) ? 0 : max(1, floor(global.__legion.cfg.xp_next_mult * _n + 0.5));
}

/// @function legion_level_cap(hero)
/// @returns {Real} Hero level + the level_cap bonus (1..100)
function legion_level_cap(_h) {
    return clamp(((_h != undefined) ? stats_level(_h) : 1) + floor(legion_bonus("level_cap")), 1, 100);
}

/// @function legion_xp_step(level, xp, amount, cap)
/// @description Pure: adds XP; returns [level, xp, levels_gained]. At the cap the XP stays below the next level.
/// @returns {Array}
function legion_xp_step(_lv, _xp, _amt, _cap) {
    var _gain = 0;
    _xp += max(0, _amt);
    while (_lv < _cap) {
        var _need = legion_xp_next(_lv);
        if (_need <= 0 || _xp < _need) break;
        _xp -= _need;
        _lv += 1;
        _gain += 1;
    }
    if (_lv >= _cap) _xp = min(_xp, max(0, legion_xp_next(_lv) - 1));
    return [_lv, _xp, _gain];
}

/// @function legion_xp_add(entry, amount)
/// @description Gives XP; level-ups heal fully and rescale the actor.
/// @returns {Real} Levels gained
function legion_xp_add(_e, _amt) {
    if (_amt <= 0 || _e.broken) return 0;
    var _h = actor_player_hero();
    var _r = legion_xp_step(_e.level, _e.xp, _amt, legion_level_cap(_h));
    _e.xp = _r[1];
    if (_r[2] <= 0) { legion__touch(); return 0; }
    _e.level = _r[0];
    legion__refresh(_e, true);
    hud_feed(T("legion.msg.level_up", [_e.name, _e.level]), "accent");
    evt_emit("legion_level_up", { entry_id: _e[$ "id"], level: _e.level, gained: _r[2] });
    legion__touch();
    return _r[2];
}

/// Kill credit: the killer's kill count and bond. (The XP goes through legion_kill_xp, called by the combat award.)
function legion__on_killed(_p) {
    var _G = global.__legion;
    var _ki = legion__index_of_actor(_p.credit.actor_id);
    if (_ki >= 0) {
        _G.entries[_ki].kills += 1;
        legion_bond_add(_G.entries[_ki], _G.cfg.bond_kill);
    }
}

/// @function legion_hero_xp_frac(summons)
/// @description Pure: the hero's part of a kill's XP when `summons` of them took part: 1 alone, 1 / (n + 1) with
///              summons, never below xp_hero_min (a third).
/// @returns {Real}
function legion_hero_xp_frac(_n) {
    return (_n <= 0) ? 1 : max(global.__legion.cfg.xp_hero_min, 1 / (_n + 1));
}

/// @function legion_xp_split(pool, weights, bonus)
/// @description Pure: the XP of each participating summon. The summons share pool x (1 - hero part) by their weights
///              (damage dealt); each gets at least 1; `bonus` (xp_share_pct) is a perk on top of the pool.
/// @returns {Array<Real>}
function legion_xp_split(_pool, _w, _bonus) {
    var _n = array_length(_w), _out = [];
    var _sum = 0;
    for (var _i = 0; _i < _n; _i++) _sum += _w[_i];
    var _part = _pool * (1 - legion_hero_xp_frac(_n));
    for (var _j = 0; _j < _n; _j++) array_push(_out, max(1, floor(_part * (_w[_j] / max(0.0001, _sum)) * (1 + _bonus) + 0.5)));
    return _out;
}

/// @function legion_kill_xp(hero, pool, cb)
/// @description One kill, one XP pool. The summons that took part (they dealt damage, or landed the last hit; `cb` =
///              the victim's combat record) are paid here; returns the hero's part. Monsters that did not fight get 0.
/// @returns {Real} The hero's XP
function legion_kill_xp(_hero, _pool, _B) {
    var _G = global.__legion;
    var _ids = [], _w = [];
    for (var _i = 0; _i < _B.con_n; _i++) {
        if (_B.con_kind[_i] != CombatCredit.MINION || _B.con_owner[_i] != _hero.aid) continue;
        var _ix = legion__index_of_actor(_B.con_aid[_i]);
        if (_ix >= 0 && array_get_index(_ids, _ix) < 0) { array_push(_ids, _ix); array_push(_w, max(0.0001, _B.con_dmg[_i])); }
    }
    if (_B.last_kind == CombatCredit.MINION && _B.last_owner == _hero.aid) {          // the last hit may not be in the top contributors
        var _kx = legion__index_of_actor(_B.last_aid);
        if (_kx >= 0 && array_get_index(_ids, _kx) < 0) {
            var _lo = (array_length(_w) > 0) ? _w[0] : 1;
            for (var _m = 1; _m < array_length(_w); _m++) _lo = min(_lo, _w[_m]);
            array_push(_ids, _kx); array_push(_w, _lo);
        }
    }
    var _n = array_length(_ids);
    var _xp = legion_xp_split(_pool, _w, legion_bonus("xp_share_pct"));
    for (var _k = 0; _k < _n; _k++) legion_xp_add(_G.entries[_ids[_k]], _xp[_k]);
    return max(1, floor(_pool * legion_hero_xp_frac(_n) + 0.5));
}

// =====================================================================================
// Bond and traits
// =====================================================================================

/// @function legion_bond_add(entry, amount)
/// @description Bond 0..100; the gain is scaled by the bond_gain_pct bonus and the entry's traits.
function legion_bond_add(_e, _n) {
    var _C = global.__legion.cfg;
    var _g = _n * (1 + legion_bonus("bond_gain_pct")) * legion_trait_mult(_e, "bond_mult");
    _e.bond = clamp(_e.bond + _g, 0, _C.bond_max);
}

/// @function legion_bond_factor(bond)
/// @returns {Real} 1 + 0.001 x whole bond points (stat multiplier)
function legion_bond_factor(_b) { return 1 + global.__legion.cfg.bond_stat * floor(_b); }

/// @function legion_trait(id)
/// @returns {Struct|Undefined}
function legion_trait(_id) {
    var _D = global.__legion.data;
    var _i = _D.trait_ix[$ _id];
    return (_i == undefined) ? undefined : _D.traits[_i];
}

/// @function legion_trait_mult(entry, field)
/// @description Product of a trait field (hp_mult, dmg_mult, bond_mult) over the entry's traits.
/// @returns {Real}
function legion_trait_mult(_e, _f) {
    var _m = 1;
    for (var _i = 0; _i < array_length(_e.traits); _i++) {
        var _t = legion_trait(_e.traits[_i]);
        if (_t != undefined) _m *= _t[$ _f];
    }
    return _m;
}

/// @function legion_trait_sum(entry, field)
/// @returns {Real} Sum of a trait field (regen_pct) over the entry's traits
function legion_trait_sum(_e, _f) {
    var _s = 0;
    for (var _i = 0; _i < array_length(_e.traits); _i++) {
        var _t = legion_trait(_e.traits[_i]);
        if (_t != undefined) _s += _t[$ _f];
    }
    return _s;
}

/// @function legion_traits_roll(quality, rolls)
/// @description Pure (rolls = 4 reals in 0..1): the first trait needs rolls[0] < 0.15 + 0.5 x quality, the second (only
///              after a first) rolls[2] < 0.1 x quality; rolls[1] / rolls[3] pick by weight. Negative traits are in the
///              pool only below quality 0.4.
/// @returns {Array<String>} Trait ids (0..2)
function legion_traits_roll(_q, _r) {
    var _C = global.__legion.cfg;
    var _D = global.__legion.data;
    var _out = [];
    var _gate = [_C.trait_first_base + _C.trait_first_q * _q, _C.trait_second_q * _q];
    for (var _k = 0; _k < 2; _k++) {
        if (_r[_k * 2] >= _gate[_k]) break;
        var _tot = 0;
        for (var _i = 0; _i < array_length(_D.traits); _i++) {
            var _t = _D.traits[_i];
            if ((_t.good || _q < _C.trait_neg) && array_get_index(_out, _t.id) < 0) _tot += _t.weight;
        }
        if (_tot <= 0) break;
        var _x = _r[_k * 2 + 1] * _tot;
        for (var _j = 0; _j < array_length(_D.traits); _j++) {
            var _u = _D.traits[_j];
            if (!(_u.good || _q < _C.trait_neg) || array_get_index(_out, _u.id) >= 0) continue;
            _x -= _u.weight;
            if (_x < 0) { array_push(_out, _u.id); break; }
        }
    }
    return _out;
}

/// @function legion_traits_roll_stream(quality)
/// @returns {Array<String>} A roll from the `raise` stream
function legion_traits_roll_stream(_q) {
    var _s = global.rng.raise;
    return legion_traits_roll(_q, [rng_real01(_s), rng_real01(_s), rng_real01(_s), rng_real01(_s)]);
}

/// @function legion_trait_add(entry_id, trait_id)
/// @description Dev / future sources: adds a trait (max 3).
/// @returns {String} "" or unknown | trait | full | has
function legion_trait_add(_id, _tid) {
    var _e = legion_entry(_id);
    if (_e == undefined) return "unknown";
    if (legion_trait(_tid) == undefined) return "trait";
    if (array_get_index(_e.traits, _tid) >= 0) return "has";
    if (array_length(_e.traits) >= global.__legion.cfg.trait_max) return "full";
    array_push(_e.traits, _tid);
    legion__refresh(_e, false);
    legion__touch();
    return "";
}

/// Stat modifiers of the entry's traits onto its actor (source "trait:<id>"; replaces the old set).
function legion__traits_apply(_a, _e) {
    stats_mod_remove_prefix(_a, "trait:");
    for (var _i = 0; _i < array_length(_e.traits); _i++) {
        var _t = legion_trait(_e.traits[_i]);
        if (_t == undefined) continue;
        for (var _m = 0; _m < array_length(_t.mods); _m++) {
            var _d = _t.mods[_m];
            stats_mod_add(_a, _d.stat, _d.op, _d.value, "trait:" + _t.id);
        }
    }
}

// =====================================================================================
// Stats of an entry
// =====================================================================================

/// @function legion_calc(entry)
/// @description What the entry's numbers are now (works without an actor): {hp_max, dmg}. HP uses the actor's maximum
///              while one exists, else the def's growth formula with the same multipliers the actor gets.
/// @returns {Struct}
function legion_calc(_e) {
    var _D = actor_def(_e.undead_def);
    var _h = actor_player_hero();
    var _out = { hp_max: max(1, _e.hp_max), dmg: 0 };
    if (_D == undefined || _h == undefined) return _out;
    var _hm = legion__mult(_e, _h, "minion_hp_mult", "minion_hp_pct", "hp_mult");
    var _dm = legion__mult(_e, _h, "minion_dmg_mult", "minion_dmg_pct", "dmg_mult");
    _out.dmg = actor_creature_stat(_D.damage, _D.growth_dmg, _e.level, _D.level) * _dm;
    var _a = (_e.state == "active") ? actor_get(_e.aid) : undefined;
    _out.hp_max = (_a != undefined && _a.alive) ? actor_get_hp_max(_a) : _D.hp * actor_creature_stat(1, _D.growth_hp, _e.level, _D.level) * _hm;
    return _out;
}

/// Re-applies level, trait modifiers and multipliers to the actor (if any); heal = full heal (level-up, evolution).
/// A stored entry keeps hp -1 (full) when healed, and refreshes its cached maximum.
function legion__refresh(_e, _heal) {
    var _h = actor_player_hero();
    var _a = (_e.state == "active") ? actor_get(_e.aid) : undefined;
    if (_a != undefined && _a.alive && _h != undefined) {
        var _frac = actor_get_hp(_a) / max(1, actor_get_hp_max(_a));
        stats_set_level_flat(_a, _e.level);
        legion__traits_apply(_a, _e);
        legion__scale(_a, _e, _h);
        if (_heal) stats_heal_full(_a);
        else actor_set_hp(_a, max(1, actor_get_hp_max(_a) * _frac));
        _e.hp = actor_get_hp(_a);
        _e.hp_max = actor_get_hp_max(_a);
        return;
    }
    if (_heal) _e.hp = -1;
    _e.hp_max = legion_calc(_e).hp_max;
}

// =====================================================================================
// Names, rename
// =====================================================================================

/// @function legion_name_default(species)
/// @returns {String} A name from the species' family pool (`names` in legion.json; `any` when none)
function legion_name_default(_species) {
    var _N = global.__legion.data.names;
    var _row = corpse_species_row(_species);
    var _pool = (_row != undefined) ? (_N[$ _row.family] ?? _N.any) : _N.any;
    if (!is_array(_pool) || array_length(_pool) == 0) return string(_species);
    return _pool[rng_int(global.rng.cosmetic, 0, array_length(_pool) - 1)];
}

/// @function legion_name_clean(text)
/// @description Pure: control characters removed, leading / trailing spaces trimmed.
/// @returns {String}
function legion_name_clean(_s) {
    var _o = "";
    for (var _i = 1; _i <= string_length(_s); _i++) {
        var _c = string_char_at(_s, _i);
        if (ord(_c) >= 32) _o += _c;
    }
    while (string_length(_o) > 0 && string_char_at(_o, 1) == " ") _o = string_delete(_o, 1, 1);
    while (string_length(_o) > 0 && string_char_at(_o, string_length(_o)) == " ") _o = string_delete(_o, string_length(_o), 1);
    return _o;
}

/// @function legion_rename(entry_id, name)
/// @returns {String} "" or unknown | empty | long
function legion_rename(_id, _name) {
    var _e = legion_entry(_id);
    if (_e == undefined) return "unknown";
    var _n = legion_name_clean(_name);
    if (_n == "") return "empty";
    if (string_length(_n) > global.__legion.cfg.name_max) return "long";
    _e.name = _n;
    legion__touch();
    return "";
}

// =====================================================================================
// Release, dismantle
// =====================================================================================

/// @function legion_dismantle_souls(souls_invested, tier)
/// @description Pure: floor(0.5 x invested); at least 1 from tier 3 up.
/// @returns {Real}
function legion_dismantle_souls(_inv, _tier) {
    var _C = global.__legion.cfg;
    var _n = floor(_C.dismantle_pct * _inv);
    return (_tier >= _C.dismantle_tier) ? max(1, _n) : _n;
}

/// Deletes an entry and its actor (no Hall record).
function legion__remove(_e) {
    var _G = global.__legion;
    var _id = _e[$ "id"];
    var _a = actor_get(_e.aid);
    if (_a != undefined) {
        combat_fx_spawn_named("death_puff", _a.pos_x, _a.pos_y, 0, _a.map_id);
        actor_destroy(_a);
    }
    if (_G.summon_id == _id) { _G.summon_id = -1; _G.summon_t = 0; }
    var _q = array_get_index(_G.summon_q, _id);
    if (_q >= 0) array_delete(_G.summon_q, _q, 1);
    var _i = legion__index(_id);
    if (_i >= 0) array_delete(_G.entries, _i, 1);
    legion__slots();
    legion__touch();
    legion__limits_check();
}

/// @function legion_release(entry_id)
/// @description Deletes the minion; no Souls, no Hall record.
/// @returns {String} "" or unknown
function legion_release(_id) {
    var _e = legion_entry(_id);
    if (_e == undefined) return "unknown";
    var _name = _e.name;
    legion__remove(_e);
    hud_feed(T("legion.msg.released", [_name]), "accent");
    evt_emit("legion_released", { entry_id: _id, souls: 0, dismantled: false });
    return "";
}

/// @function legion_dismantle(entry_id)
/// @description Deletes the minion and returns Souls (see legion_dismantle_souls).
/// @returns {String} "" or unknown
function legion_dismantle(_id) {
    var _e = legion_entry(_id);
    if (_e == undefined) return "unknown";
    var _name = _e.name;
    var _s = legion_dismantle_souls(_e.souls_invested, _e.tier);
    legion__remove(_e);
    if (_s > 0) soul_add(_s);
    hud_feed(T("legion.msg.dismantled", [_name, _s]), "accent");
    evt_emit("legion_released", { entry_id: _id, souls: _s, dismantled: true });
    return "";
}

// =====================================================================================
// Evolution
// =====================================================================================

/// @function legion_line(id)
/// @returns {Struct|Undefined} Evolution line {id, name_key, base, stages[{def, level_req, soul_cost, item_cost, tier}]}
function legion_line(_id) {
    var _D = global.__legion.data;
    var _i = _D.line_ix[$ _id];
    return (_i == undefined) ? undefined : _D.lines[_i];
}

/// @function legion_line_of(species)
/// @returns {String} The first of the species' raise.evolution_line ids that has data, else ""
function legion_line_of(_species) {
    var _row = corpse_species_row(_species);
    if (_row == undefined) return "";
    var _l = _row.raise[$ "evolution_line"] ?? [];
    for (var _i = 0; _i < array_length(_l); _i++) if (legion_line(_l[_i]) != undefined) return _l[_i];
    return "";
}

/// @function legion_evolve_next(entry)
/// @returns {Struct|Undefined} The next stage of the entry's line (undefined: no line, last stage, or the def is off the line)
function legion_evolve_next(_e) {
    var _ln = legion_line(_e.line);
    if (_ln == undefined) return undefined;
    var _cur = (_e.evo_stage <= 0) ? _ln.base : _ln.stages[min(_e.evo_stage, array_length(_ln.stages)) - 1].def;
    if (_cur != _e.undead_def || _e.evo_stage >= array_length(_ln.stages)) return undefined;
    return _ln.stages[_e.evo_stage];
}

/// @function legion_evolve_codes(level, level_req, souls, soul_cost, free, tier_diff)
/// @description Pure: why an evolution is refused: level | souls | capacity (empty = allowed).
/// @returns {Array<String>}
function legion_evolve_codes(_lv, _lreq, _souls, _scost, _free, _diff) {
    var _o = [];
    if (_lv < _lreq) array_push(_o, "level");
    if (_souls < _scost) array_push(_o, "souls");
    if (_free < _diff) array_push(_o, "capacity");
    return _o;
}

/// @function legion_evolve_reasons(entry)
/// @returns {Array<String>} Player text, one line per reason; empty = the entry may evolve now
function legion_evolve_reasons(_e) {
    var _out = [];
    var _h = actor_player_hero();
    if (_e.broken) { array_push(_out, T("legion.evo.broken")); return _out; }
    var _st = legion_evolve_next(_e);
    if (_st == undefined) { array_push(_out, T((legion_line(_e.line) == undefined) ? "legion.evo.no_line" : "legion.evo.last")); return _out; }
    var _diff = legion_tier_cost(_st.tier) - legion_tier_cost(_e.tier);
    var _free = (_h != undefined) ? (legion_capacity_max(_h) - legion_used()) : 99999;      // no hero (selftests): no capacity limit
    var _codes = legion_evolve_codes(_e.level, _st.level_req, soul_count(), _st.soul_cost, _free, _diff);
    for (var _i = 0; _i < array_length(_codes); _i++) {
        switch (_codes[_i]) {
            case "level": array_push(_out, T("legion.evo.need_level", [_st.level_req, _e.level])); break;
            case "souls": array_push(_out, T("legion.evo.need_souls", [_st.soul_cost, soul_count()])); break;
            default: array_push(_out, T("legion.evo.need_capacity", [_diff, max(0, _free)])); break;
        }
    }
    return _out;
}

/// @function legion_evolve(entry_id)
/// @description Spends the Souls, changes def and tier; identity, name, XP, traits, kills and bond stay. Full heal. An
///              active minion is recreated on the spot with a 1 s rise.
/// @returns {String} "" or unknown | refused (see legion_evolve_reasons)
function legion_evolve(_id) {
    var _e = legion_entry(_id);
    if (_e == undefined) return "unknown";
    if (array_length(legion_evolve_reasons(_e)) > 0) return "refused";
    var _st = legion_evolve_next(_e);
    var _from = _e.undead_def;
    soul_spend(_st.soul_cost);
    _e.souls_invested += _st.soul_cost;
    _e.undead_def = _st.def;
    _e.tier = _st.tier;
    _e.evo_stage += 1;
    _e.hp = -1;
    var _a = (_e.state == "active") ? actor_get(_e.aid) : undefined;
    if (_a != undefined) {
        var _x = _a.pos_x, _y = _a.pos_y;
        combat_fx_spawn_named("death_puff", _x, _y, 0, _a.map_id);
        actor_destroy(_a);
        _e.aid = -1;
        legion__spawn(_e, _x, _y, true, global.__legion.cfg.evolve_s);
    } else legion__refresh(_e, true);
    hud_feed(T("legion.msg.evolved", [_e.name, T(actor_def(_e.undead_def).name_key)]), "accent");
    evt_emit("legion_evolved", { entry_id: _id, from_def: _from, to_def: _e.undead_def, stage: _e.evo_stage });
    legion__touch();
    legion__limits_check();
    return "";
}

// =====================================================================================
// Roster views (Legion screen)
// =====================================================================================

/// @function legion_sort_modes()
/// @returns {Array<String>} level, tier, name, species, state, kills
function legion_sort_modes() {
    static _s = ["level", "tier", "name", "species", "state", "kills"];
    return _s;
}

/// @function legion_filter_modes()
/// @returns {Array<String>} all, active, stored
function legion_filter_modes() {
    static _f = ["all", "active", "stored"];
    return _f;
}

function legion__cmp(_a, _b) {
    var _m = global.__legion.sort_mode;
    var _r = 0;
    switch (_m) {
        case "level": _r = _b.level - _a.level; break;
        case "tier": _r = _b.tier - _a.tier; break;
        case "kills": _r = _b.kills - _a.kills; break;
        case "name": _r = (string_lower(_a.name) < string_lower(_b.name)) ? -1 : ((string_lower(_a.name) > string_lower(_b.name)) ? 1 : 0); break;
        case "species": _r = (_a.species < _b.species) ? -1 : ((_a.species > _b.species) ? 1 : 0); break;
        case "state":
            var _sa = _a.broken ? 2 : ((_a.state == "active") ? 0 : 1), _sb = _b.broken ? 2 : ((_b.state == "active") ? 0 : 1);
            _r = _sa - _sb;
            break;
    }
    return (_r != 0) ? _r : (_a[$ "id"] - _b[$ "id"]);
}

/// @function legion_view(sort, filter, search, out)
/// @description Fills `out` (cleared first) with the entries that pass the state filter and the search text (name or
///              species), sorted. Pure with respect to the legion (reads only).
/// @returns {Array} out
function legion_view(_sort, _filter, _search, _out) {
    var _E = global.__legion.entries;
    var _s = string_lower(_search);
    array_resize(_out, 0);
    for (var _i = 0; _i < array_length(_E); _i++) {
        var _e = _E[_i];
        if (_filter == "active" && _e.state != "active") continue;
        if (_filter == "stored" && _e.state != "stored") continue;
        if (_s != "" && string_pos(_s, string_lower(_e.name)) == 0 && string_pos(_s, _e.species) == 0) continue;
        array_push(_out, _e);
    }
    global.__legion.sort_mode = _sort;
    array_sort(_out, legion__cmp);
    return _out;
}

/// @function legion__touch()
/// @description Bumps the change counter the Legion screen watches.
function legion__touch() { global.__legion.ver += 1; }

/// @function legion_portrait(def_id)
/// @returns {Real} Frame handle of the def's idle_down frame 0 (cached); -1 when the def has no art
function legion_portrait(_def) {
    var _G = global.__legion;
    var _h = _G.port[$ _def];
    if (_h != undefined) return _h;
    var _D = actor_def(_def);
    _h = -1;
    if (_D != undefined) {
        var _an = asset_anim("creature/" + (_D[$ "art_id"] ?? _D.id) + "/idle_down");
        _h = asset_anim_frame_at(_an, 0);
    }
    _G.port[$ _def] = _h;
    return _h;
}

/// @function legion_hud_text(entry)
/// @description "Name L12", rebuilt only when the name or level changed (no per-frame string work in the HUD).
/// @returns {String}
function legion_hud_text(_e) {
    if (_e[$ "hud_nm"] != _e.name || _e[$ "hud_lv"] != _e.level) {
        _e.hud_nm = _e.name;
        _e.hud_lv = _e.level;
        _e.hud_txt = T("legion.hud.name", [string_copy(_e.name, 1, 12), _e.level]);
    }
    return _e.hud_txt;
}
