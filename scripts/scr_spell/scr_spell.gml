// scr_spell (IDE folder Magic) — Step 22: spell data (spells.json), level tables, evolution patches, the hero's spell
// book (known, level, XP, evolutions, hotbar, cooldowns), spell XP, the save module `spellbook`, HUD hotbar provider.
// Casting pipeline and effects: scr_spell_cast. Docs: docs/systems/spells.md.

#macro SPELL_OWNER   "spell"
#macro SPELL_FILE    "data/spells.json"
#macro SPELL_SLOTS   8
#macro SPELL_NPC_FILE "data/npc_abilities.json"      // Step 47: castable, never in the book or the tree

// =====================================================================================
// Init / data
// =====================================================================================

/// @function spell_init(cfg)
/// @description Boot, after combat_init, hud_init and save_init (module `spellbook`, after `stats`). cfg = balance `spells`.
function spell_init(_cfg) {
    var _c = is_struct(_cfg) ? _cfg : {};
    global.__spell = {
        cfg: {
            regen_pause: data_get(_c, "mana_regen_pause_s", 0.8), gcd: data_get(_c, "gcd_s", 0.5), cd_floor: data_get(_c, "cooldown_floor_s", 0.25),
            move_cast: data_get(_c, "move_mult_cast", 0.6), move_chan: data_get(_c, "move_mult_channel", 0.4),
            int_min_cast: data_get(_c, "interrupt_min_cast_s", 1.0), int_frac: data_get(_c, "interrupt_hit_frac", 0.08),
            int_cd_cap: data_get(_c, "interrupt_cd_cap_s", 1.0), refund: data_get(_c, "cancel_refund", 0.5),
            slack: data_get(_c, "channel_range_slack", 1.25), xp_rate: data_get(_c, "xp_rate", 0.42), xp_base: data_get(_c, "xp_base", 40),
            xp_growth: data_get(_c, "xp_growth", 1.45), cap: data_get(_c, "level_cap", 10), pick_px: data_get(_c, "pick_radius_px", 32),
            pool: max(1, data_get(_c, "pool_casts", 32)), zones: max(1, data_get(_c, "pool_zones", 16)),
            evo_mult: data_get(_c, "evo_price_mult", 2), evo_div: max(1, data_get(_c, "evo_price_div", 5)), evo_free: data_get(_c, "evo_free_until", 10),
            aff_levels: max(1, data_get(_c, "affinity_levels_per_pct", 5)), aff_pct: data_get(_c, "affinity_pct", 0.01), recent_max: max(1, data_get(_c, "recent_max", 6))
        },
        defs: {}, ids: [], schools: [], default_known: [], default_bar: [], res: {}, gen: -1,
        mods: [], mres: {}, mver: 0, pulse: {}, pulse_ids: [], book: undefined, book_aid: -1, fx_dirty: true, fx_aid: -1
    };
    // action names are built once (no per-frame string building)
    global.__spell.bar_item_key = array_create(SPELL_SLOTS, "");   // Step 31: parsed item entries (no per-frame strings)
    global.__spell.bar_item_def = array_create(SPELL_SLOTS, "");
    global.__spell.bar_item_icon = array_create(SPELL_SLOTS, -1);
    global.__spell_actions = ["hotbar_1", "hotbar_2", "hotbar_3", "hotbar_4", "hotbar_5", "hotbar_6", "hotbar_7", "hotbar_8"];
    spell__build();
    spell_book_reset();
    spell_cast_init();
    spell_book_init();                 // Step 27: favourites, recent, loadouts, passives, affinity (scr_spell_book)
    save_register("spellbook", 3, spell__save, spell__load, spell__migrate, 138, ["stats"]);
}

/// @function spell_shutdown()
function spell_shutdown() {
    if (!variable_global_exists("__spell") || global.__spell == undefined) return;
    spell_cast_shutdown();
    evt_off_owner(SPELL_OWNER);
    evt_off_owner(SPELL_BOOK_OWNER);
    global.__spell = undefined;
}

function spell__build() {
    var _G = global.__spell;
    _G.defs = {}; _G.ids = []; _G.res = {}; _G.mres = {}; _G.mver += 1; _G.fx_dirty = true;
    var _doc = data_load_json(SPELL_FILE);
    _G.gen = data_generation();
    if (!is_struct(_doc)) { log_error("spell", SPELL_FILE + " :: - :: - :: not loaded"); return; }
    _G.schools = data_get(_doc, "schools", []);
    var _df = data_get(_doc, "defaults", {});
    _G.default_known = data_get(_df, "known", []);
    _G.default_bar = data_get(_df, "hotbar", []);
    var _rows = [];
    var _own = data_get(_doc, "rows", []);
    array_copy(_rows, 0, _own, 0, array_length(_own));
    var _people = data_load_json(SPELL_NPC_FILE);
    if (is_struct(_people)) {
        var _more = data_get(_people, "rows", []);
        for (var _q = 0; _q < array_length(_more); _q++) array_push(_rows, _more[_q]);
    }
    for (var _r = 0; _r < array_length(_rows); _r++) {
        var _row = _rows[_r];
        var _id = data_get(_row, "id", "");
        if (_id == "") { log_error("spell", SPELL_FILE + " :: row " + string(_r) + " :: id :: missing"); continue; }
        var _D = {
            school: data_get(_row, "school", ""), tier: data_get(_row, "tier", 1), tags: data_get(_row, "tags", []),
            planned: data_get(_row, "status", "live") != "live", cost: data_get(_row, "cost", {}), cooldown: data_get(_row, "cooldown_s", 1),
            cast: data_get(_row, "cast", {}), target: data_get(_row, "target", "self"), range: data_get(_row, "range_px", 0),
            shape: data_get(_row, "shape", {}), effects: data_get(_row, "effects", []), vfx: data_get(_row, "vfx", {}),
            taint: max(0, data_get(_row, "taint", 0)),          // Step 29: Taint gained per completed cast
            school_col: c_white, name_key: data_get(_row, "name_key", "spell." + _id + ".name"), icon_key: data_get(_row, "icon", "icon/spell/" + _id),
            evolutions: data_get(_row, "evolutions", {}), passives: data_get(_row, "passives", []), unlock: data_get(_row, "unlock", {}),
            desc_key: data_get(_row, "desc_key", "spell." + _id + ".desc"), aff_stat: "affinity_" + data_get(_row, "school", ""), levels: data_get(_row, "levels", []), ix: -1, icon: -1
        };
        _D[$ "id"] = _id;
        _D.npc = data_get(_row, "npc_only", false);
        if (_D.npc) _D.aff_stat = "";
        if (data_get(_row, "level_curve", false) != false || array_length(_D.levels) < _G.cfg.cap) _D.levels = spell_level_curve(_G.cfg.cap);
        else for (var _l = 0; _l < array_length(_D.levels); _l++) _D.levels[_l][$ "pw"] = _D.levels[_l][$ "power"] ?? 1;
        for (var _sc = 0; _sc < array_length(_G.schools); _sc++)
            if (_G.schools[_sc][$ "id"] == _D.school) _D.school_col = asset_tint_colour(_G.schools[_sc][$ "tint"] ?? "#ffffff");
        if (!_D.npc) _D.icon = asset_frame(_D.icon_key);          // missing art: magenta placeholder, one log line
        _G.defs[$ _id] = _D;
        if (!_D.npc) array_push(_G.ids, _id);
    }
    array_sort(_G.ids, true);
    for (var _j = 0; _j < array_length(_G.ids); _j++) _G.defs[$ _G.ids[_j]].ix = _j;
    log_info("spell", string(array_length(_G.ids)) + " spells");
}

/// @function spell_level_curve(cap)
/// @description The `level_curve` shortcut. Pure (allocates).
/// @returns {Array<Struct>}
function spell_level_curve(_cap) {
    var _out = [];
    for (var _n = 1; _n <= _cap; _n++) {
        var _row = { pw: 1 + 0.12 * (_n - 1), cost: 1 - 0.03 * (_n - 1), cooldown: 1 - 0.03 * (_n - 1),
                     range: 1 + 0.04 * (_n - 1), duration: 1 + 0.05 * (_n - 1) };
        array_push(_out, _row);
    }
    return _out;
}

/// @function spell_def(id)
/// @returns {Struct|Undefined} Compiled spell (read only)
function spell_def(_id) { return global.__spell.defs[$ _id]; }

/// @function spell_taint(id)
/// @description Step 29: Taint gained when the hero finishes a cast of this spell (spells.json `taint`, default 0).
/// @returns {Real}
function spell_taint(_id) {
    var _D = spell_def(_id);
    return (_D == undefined) ? 0 : _D.taint;
}

/// @function spell_exists(id)
/// @returns {Bool}
function spell_exists(_id) {
    return variable_global_exists("__spell") && global.__spell != undefined && global.__spell.defs[$ _id] != undefined;
}

/// @function spell_ids()
/// @returns {Array<String>} Sorted (read only)
function spell_ids() { return global.__spell.ids; }

/// @function spell_name(id)
/// @returns {String}
function spell_name(_id) {
    var _D = spell_def(_id);
    return (_D == undefined) ? _id : T(_D.name_key);
}

/// Applies one evolution patch to a resolved spell (the caller owns the copies it changes).
/// @function spell_apply_patch(resolved, patch)
function spell_apply_patch(_R, _p) {
    if (!is_struct(_p)) return;
    var _m = _p[$ "mult"];
    if (is_struct(_m)) {
        _R.pw *= _m[$ "power"] ?? 1;
        var _cm = _m[$ "cost"] ?? 1;
        _R.cost.mana *= _cm; _R.cost.stamina *= _cm; _R.cost.hp *= _cm; _R.cost.souls *= _cm;
        _R.cooldown *= _m[$ "cooldown"] ?? 1;
        _R.range *= _m[$ "range"] ?? 1;
        _R.duration *= _m[$ "duration"] ?? 1;
    }
    var _s = _p[$ "set"];
    if (is_struct(_s)) {
        var _n = variable_struct_get_names(_s);
        for (var _i = 0; _i < array_length(_n); _i++) spell__set_path(_R, _n[_i], _s[$ _n[_i]]);
    }
    var _re = _p[$ "replace_effects"];
    if (is_array(_re)) { var _copy = []; array_copy(_copy, 0, _re, 0, array_length(_re)); _R.effects = _copy; }
    var _ae = _p[$ "add_effects"];
    if (is_array(_ae)) for (var _a = 0; _a < array_length(_ae); _a++) array_push(_R.effects, _ae[_a]);
    var _v = _p[$ "vfx"];
    if (is_struct(_v)) _R.vfx = _v;
}

/// Shallow copy of a struct / array (other values returned as they are).
function spell__clone_shallow(_v) {
    if (is_array(_v)) {
        var _c = [];
        array_copy(_c, 0, _v, 0, array_length(_v));
        return _c;
    }
    if (is_struct(_v)) {
        var _o = {};
        var _n = variable_struct_get_names(_v);
        for (var _i = 0; _i < array_length(_n); _i++) _o[$ _n[_i]] = _v[$ _n[_i]];
        return _o;
    }
    return _v;
}

/// Step 27: `patch.set` keys are dotted paths into the resolved spell ("effects.0.pierce"; numbers index arrays). Every
/// container on the way is cloned first, so the shared definition rows are never changed. Pure apart from `_R`.
/// @function spell__set_path(resolved, path, value)
/// @returns {Bool} False when the path leaves the spell (nothing written)
function spell__set_path(_R, _path, _v) {
    var _parts = string_split(_path, ".");
    var _n = array_length(_parts);
    if (_n == 1) { _R[$ _path] = _v; return true; }
    var _cur = _R;
    for (var _i = 0; _i < _n - 1; _i++) {
        var _k = _parts[_i];
        var _child;
        if (is_array(_cur)) {
            var _ix = real(_k);
            if (_ix < 0 || _ix >= array_length(_cur)) return false;
            _child = _cur[_ix];
        } else _child = _cur[$ _k];
        if (!is_struct(_child) && !is_array(_child)) return false;
        _child = spell__clone_shallow(_child);
        if (is_array(_cur)) _cur[real(_k)] = _child; else _cur[$ _k] = _child;
        _cur = _child;
    }
    var _last = _parts[_n - 1];
    if (is_array(_cur)) {
        var _li = real(_last);
        if (_li < 0 || _li >= array_length(_cur)) return false;
        _cur[_li] = _v;
    } else _cur[$ _last] = _v;
    return true;
}

function spell__evo_find(_D, _ms, _eid) {
    var _list = _D.evolutions[$ _ms];
    if (!is_array(_list) || _eid == "") return undefined;
    for (var _i = 0; _i < array_length(_list); _i++) if (_list[_i][$ "id"] == _eid) return _list[_i];
    return undefined;
}

function spell__damaging(_effects) {
    for (var _i = 0; _i < array_length(_effects); _i++) {
        var _e = _effects[_i];
        var _k = _e[$ "kind"] ?? "";
        if (_k == "damage" || _k == "drain" || _k == "corpse_blast") return true;
        var _sub = _e[$ "effects"];
        if (is_array(_sub) && spell__damaging(_sub)) return true;
    }
    return false;
}

/// @function spell_resolve(id, level, [evo5], [evo10])
/// @description Level row + evolutions applied. Cached per combination (the cache is dropped on data reload); a cast
///              keeps its reference, which is the snapshot.
/// @returns {Struct|Undefined}
function spell_resolve(_id, _level, _e5 = "", _e10 = "") {
    var _G = global.__spell;
    var _D = _G.defs[$ _id];
    if (_D == undefined) return undefined;
    var _L = clamp(floor(_level), 1, _G.cfg.cap);
    var _key = _id + ":" + string(_L) + ":" + _e5 + ":" + _e10;
    var _R = _G.res[$ _key];
    if (_R != undefined) return _R;
    var _row = _D.levels[_L - 1];
    var _c = _D.cost, _cm = _row.cost, _ca = _D.cast;
    var _mode = _ca[$ "mode"] ?? "instant";
    var _fx = [];
    array_copy(_fx, 0, _D.effects, 0, array_length(_D.effects));
    _R = {
        def: _D, level: _L, pw: _row.pw,
        cost: { mana: (_c[$ "mana"] ?? 0) * _cm, stamina: (_c[$ "stamina"] ?? 0) * _cm, hp: (_c[$ "hp"] ?? 0) * _cm, souls: (_c[$ "souls"] ?? 0) * _cm },
        cooldown: _D.cooldown * _row.cooldown, range: _D.range * _row.range, duration: _row.duration,
        mode: _mode, time_s: _ca[$ "time_s"] ?? 0, tick_s: max(0.1, _ca[$ "tick_s"] ?? 0.5), max_s: _ca[$ "max_s"] ?? 5,
        move_mult: _ca[$ "move_mult"] ?? ((_mode == "channel") ? _G.cfg.move_chan : _G.cfg.move_cast),
        interruptible: _ca[$ "interruptible"] ?? true, gcd: _ca[$ "gcd"] ?? true,
        target: _D.target, radius: _D.shape[$ "radius"] ?? 0, effects: _fx, vfx: _D.vfx, damaging: false, extra: {}, ekey: _key
    };
    _R[$ "id"] = _id;
    if (_L >= 5) { var _a = spell__evo_find(_D, "5", _e5); if (_a != undefined) spell_apply_patch(_R, _a[$ "patch"]); }
    if (_L >= 10) { var _b = spell__evo_find(_D, "10", _e10); if (_b != undefined) spell_apply_patch(_R, _b[$ "patch"]); }
    if (array_length(_R.effects) > 0 && _R.effects[0][$ "kind"] == "raise_dead") _R.time_s *= max(0.5, 1 - 0.03 * (_L - 1));     // shorter with level
    _R.damaging = spell__damaging(_R.effects);
    _G.res[$ _key] = _R;
    return _R;
}

// =====================================================================================
// Spell book (hero)
// =====================================================================================

function spell__book_new() {
    return { known: {}, lv: {}, xp: {}, e5: {}, e10: {}, bar: array_create(SPELL_SLOTS, ""), cd: {}, cd_max: {}, cd_ids: [], gcd: 0, srcs: {}, src: {},
             fav: {}, recent: [], loadouts: spell_loadouts_new(), pend: [] };
}

/// @function spell_book_reset()
/// @description New game: defaults (Step 26: Raise Dead and Soul Harvest come from the skill tree through spell_source_set).
function spell_book_reset() {
    var _G = global.__spell;
    var _B = spell__book_new();
    _G.book = _B;
    for (var _i = 0; _i < array_length(_G.default_known); _i++) if (_G.defs[$ _G.default_known[_i]] != undefined) _B.known[$ _G.default_known[_i]] = true;
    for (var _s = 0; _s < min(SPELL_SLOTS, array_length(_G.default_bar)); _s++) _B.bar[_s] = _G.default_bar[_s];
}

/// The actor the book belongs to (the hero; selftests set book_aid).
function spell__is_book(_a) {
    var _G = global.__spell;
    var _aid = (_G.book_aid >= 0) ? _G.book_aid : actor_player_aid();
    return _a != undefined && _a.aid == _aid;
}

/// @function spell_knows(id)
/// @returns {Bool}
function spell_knows(_id) {
    var _B = global.__spell.book;
    return (_B.known[$ _id] ?? false) || (_B.src[$ _id] ?? false);
}

/// @function spell_level(id)
/// @returns {Real} 1..10
function spell_level(_id) { return global.__spell.book.lv[$ _id] ?? 1; }

/// @function spell_xp(id)
/// @returns {Real} XP into the current level
function spell_xp(_id) { return global.__spell.book.xp[$ _id] ?? 0; }

/// @function spell_learn(id)
/// @returns {Bool} False for an unknown / planned / already known spell. XP and level survive relearning.
function spell_learn(_id) {
    var _D = spell_def(_id);
    if (_D != undefined && _D.npc) return false;
    if (_D == undefined || _D.planned || spell_knows(_id)) return false;
    global.__spell.book.known[$ _id] = true;
    global.__spell.fx_dirty = true;
    spell_emit("spell_learned", _id, spell_level(_id));
    return true;
}

/// @function spell_unlearn(id)
/// @returns {Bool}
function spell_unlearn(_id) {
    if (!spell_knows(_id)) return false;
    global.__spell.book.known[$ _id] = false;
    global.__spell.fx_dirty = true;
    return true;
}

/// @function spell_bar_item(entry)
/// @description Step 31: a hotbar entry is "" (empty), a spell id, or "item:<def_id>".
/// @returns {String} The item def id, or "" when the entry is not an item
function spell_bar_item(_e) {
    return (string_pos("item:", _e) == 1) ? string_delete(_e, 1, 5) : "";
}

/// @function spell_bar_name(entry)
/// @returns {String} Name of whatever sits on a hotbar slot
function spell_bar_name(_e) {
    var _it = spell_bar_item(_e);
    return (_it != "") ? item_def_name(_it) : spell_name(_e);
}

/// @function spell_hotbar_set(slot, id)
/// @description slot 0..7; id "" clears; "item:<def_id>" puts a consumable there. An entry sits on one slot only.
///              Unknown / planned / not learned spells and unusable items are refused.
/// @returns {Bool}
function spell_hotbar_set(_slot, _id) {
    if (_slot < 0 || _slot >= SPELL_SLOTS) return false;
    var _B = global.__spell.book;
    if (_id != "") {
        if (spell_hotbar_check(_slot, _id) != "") return false;
        for (var _i = 0; _i < SPELL_SLOTS; _i++) if (_B.bar[_i] == _id) _B.bar[_i] = "";
    }
    _B.bar[_slot] = _id;
    return true;
}

/// @function spell_hotbar_get(slot)
/// @returns {String} Spell id or ""
function spell_hotbar_get(_slot) { return global.__spell.book.bar[_slot]; }

/// @function spell_cooldown_left(id)
/// @returns {Real} Seconds
function spell_cooldown_left(_id) { return global.__spell.book.cd[$ _id] ?? 0; }

/// @function spell_cooldown_set(id, secs)
function spell_cooldown_set(_id, _s) {
    var _B = global.__spell.book;
    if (array_get_index(_B.cd_ids, _id) < 0) array_push(_B.cd_ids, _id);
    _B.cd[$ _id] = max(0, _s);
    _B.cd_max[$ _id] = max(0.01, _s);
}

/// @function spell_cooldown_reset()
function spell_cooldown_reset() {
    var _B = global.__spell.book;
    for (var _i = 0; _i < array_length(_B.cd_ids); _i++) _B.cd[$ _B.cd_ids[_i]] = 0;
    _B.gcd = 0;
}

/// Counts the cooldowns down (no allocation).
/// @function spell_cooldowns_tick(dt)
function spell_cooldowns_tick(_dt) {
    var _B = global.__spell.book;
    if (_B.gcd > 0) _B.gcd = max(0, _B.gcd - _dt);
    var _n = array_length(_B.cd_ids);
    for (var _i = 0; _i < _n; _i++) {
        var _id = _B.cd_ids[_i];
        var _v = _B.cd[$ _id];
        if (_v > 0) _B.cd[$ _id] = max(0, _v - _dt);
    }
}

/// @function spell_evolve(id, milestone, evo_id)
/// @description milestone 5 or 10; "" clears. Needs the spell at that level.
/// @returns {Bool}
function spell_evolve(_id, _ms, _eid) {
    var _D = spell_def(_id);
    if (_D == undefined || (_ms != 5 && _ms != 10) || spell_level(_id) < _ms) return false;
    if (_eid != "" && spell__evo_find(_D, string(_ms), _eid) == undefined) return false;
    var _B = global.__spell.book;
    if (_ms == 5) _B.e5[$ _id] = _eid; else _B.e10[$ _id] = _eid;
    return true;
}

/// @function spell_book_resolve(id)
/// @returns {Struct|Undefined} The hero's current version of a spell
function spell_book_resolve(_id) {
    var _G = global.__spell;
    var _B = _G.book;
    var _R = spell_resolve(_id, spell_level(_id), _B.e5[$ _id] ?? "", _B.e10[$ _id] ?? "");
    if (_R == undefined || array_length(_G.mods) == 0) return _R;
    return spell__modded(_R, _id);
}

// =====================================================================================
// Step 26: spell modifiers and known-spell sources (the skill tree writes both)
// =====================================================================================

/// @function spell_schools()
/// @returns {Array<Struct>} The schools {id, name_key, tint} in file order (the skill tree branches)
function spell_schools() { return global.__spell.schools; }

/// @function spell_mod_field_ok(field)
/// @returns {Bool} power, cost, cooldown, range, duration, cast_time, or extra.<key>
function spell_mod_field_ok(_f) {
    return _f == "power" || _f == "cost" || _f == "cooldown" || _f == "range" || _f == "duration" || _f == "cast_time"
        || (string_pos("extra.", _f) == 1 && string_length(_f) > 6);
}

/// @function spell_mod_set(source, spell, field, mode, value)
/// @description Source-keyed modifier of the hero's version of a spell; the same (source) replaces. mode "add" adds to the
///              field, "mult" is a FACTOR (0.9 = -10 %). Order per field: (base + sum of adds) x product of factors.
///              extra.<key> is read by the spell's handlers (e.g. extra.xp_bonus = +fraction of spell XP).
/// @returns {Bool} False for an unknown field / mode
function spell_mod_set(_src, _spell, _field, _mode, _v) {
    if (!spell_mod_field_ok(_field) || (_mode != "add" && _mode != "mult")) return false;
    var _G = global.__spell;
    for (var _i = 0; _i < array_length(_G.mods); _i++) {
        if (_G.mods[_i].src == _src) { _G.mods[_i] = { src: _src, spell: _spell, field: _field, mode: _mode, v: _v }; _G.mres = {}; _G.mver += 1; return true; }
    }
    array_push(_G.mods, { src: _src, spell: _spell, field: _field, mode: _mode, v: _v });
    _G.mres = {}; _G.mver += 1;
    return true;
}

/// @function spell_mod_clear_prefix(prefix)
/// @returns {Real} Modifiers removed
function spell_mod_clear_prefix(_pre) {
    var _G = global.__spell;
    var _len = string_length(_pre), _n = 0;
    for (var _i = array_length(_G.mods) - 1; _i >= 0; _i--) {
        if (string_copy(_G.mods[_i].src, 1, _len) == _pre) { array_delete(_G.mods, _i, 1); _n += 1; }
    }
    if (_n > 0) { _G.mres = {}; _G.mver += 1; }
    return _n;
}

/// @function spell_mod_count_prefix(prefix)
/// @returns {Real}
function spell_mod_count_prefix(_pre) {
    var _G = global.__spell;
    var _len = string_length(_pre), _n = 0;
    for (var _i = 0; _i < array_length(_G.mods); _i++) if (string_copy(_G.mods[_i].src, 1, _len) == _pre) _n += 1;
    return _n;
}

/// @function spell_mod_get(source)
/// @returns {Real} The modifier's value (0 when absent)
function spell_mod_get(_src) {
    var _G = global.__spell;
    for (var _i = 0; _i < array_length(_G.mods); _i++) if (_G.mods[_i].src == _src) return _G.mods[_i].v;
    return 0;
}

/// A private, cached copy of a resolved spell with the modifiers of its id applied (the cache drops on any change).
function spell__modded(_R, _id) {
    var _G = global.__spell;
    var _key = _R.ekey;                                    // id:level:evo5:evo10 (the resolve key)
    var _c = _G.mres[$ _key];
    if (_c != undefined) return _c;
    var _list = [];
    for (var _i = 0; _i < array_length(_G.mods); _i++) if (_G.mods[_i].spell == _id) array_push(_list, _G.mods[_i]);
    if (array_length(_list) == 0) { _G.mres[$ _key] = _R; return _R; }
    var _M = {};
    var _nm = variable_struct_get_names(_R);
    for (var _j = 0; _j < array_length(_nm); _j++) _M[$ _nm[_j]] = _R[$ _nm[_j]];
    _M.cost = { mana: _R.cost.mana, stamina: _R.cost.stamina, hp: _R.cost.hp, souls: _R.cost.souls };
    _M.extra = {};
    var _ex = variable_struct_get_names(_R.extra);
    for (var _x = 0; _x < array_length(_ex); _x++) _M.extra[$ _ex[_x]] = _R.extra[$ _ex[_x]];
    var _f = {}, _fk = [];
    for (var _k = 0; _k < array_length(_list); _k++) {
        var _m = _list[_k];
        if (!variable_struct_exists(_f, _m.field)) { _f[$ _m.field] = { a: 0, m: 1, has_a: false }; array_push(_fk, _m.field); }
        if (_m.mode == "add") { _f[$ _m.field].a += _m.v; _f[$ _m.field].has_a = true; } else _f[$ _m.field].m *= _m.v;
    }
    for (var _q = 0; _q < array_length(_fk); _q++) {
        var _name = _fk[_q], _t = _f[$ _name];
        switch (_name) {
            case "power": _M.pw = max(0, (_M.pw + _t.a) * _t.m); break;
            case "cost":
                _M.cost.mana = max(0, (_M.cost.mana + _t.a) * _t.m); _M.cost.stamina = max(0, _M.cost.stamina * _t.m);
                _M.cost.hp = max(0, _M.cost.hp * _t.m); _M.cost.souls = max(0, _M.cost.souls * _t.m);
                break;
            case "cooldown": _M.cooldown = max(0, (_M.cooldown + _t.a) * _t.m); break;
            case "range": _M.range = max(0, (_M.range + _t.a) * _t.m); break;
            case "duration": _M.duration = max(0, (_M.duration + _t.a) * _t.m); break;
            case "cast_time": _M.time_s = max(0, (_M.time_s + _t.a) * _t.m); break;
            default:
                var _ek = string_delete(_name, 1, 6);
                var _base = _M.extra[$ _ek] ?? ((!_t.has_a && _t.m != 1) ? 1 : 0);
                _M.extra[$ _ek] = (_base + _t.a) * _t.m;
        }
    }
    _G.mres[$ _key] = _M;
    return _M;
}

/// Cache identity of a resolved spell: its evolution ids (they change the resolved struct, the level is in the key).
function spell__ptr_key(_R) {
    var _B = global.__spell.book;
    var _id = _R[$ "id"];
    return (_B.e5[$ _id] ?? "") + "/" + (_B.e10[$ _id] ?? "");
}

/// @function spell_source_set(owner, ids, [notify])
/// @description The spells an owner (the skill tree) makes known, replacing its previous set. A spell nobody makes known
///              any more leaves its hotbar slot (toast when notify); level and XP are kept. Emits spell_learned for new ones. When notify,
///              a spell learned for the first time also takes the first free hotbar slot.
function spell_source_set(_owner, _ids, _notify = false) {
    var _B = global.__spell.book;
    var _was = {};
    var _all = spell_ids();
    for (var _i = 0; _i < array_length(_all); _i++) if (spell_knows(_all[_i])) _was[$ _all[_i]] = true;
    var _copy = [];
    array_copy(_copy, 0, _ids, 0, array_length(_ids));
    _B.srcs[$ _owner] = _copy;
    global.__spell.fx_dirty = true;
    _B.src = {};
    var _own = variable_struct_get_names(_B.srcs);
    for (var _o = 0; _o < array_length(_own); _o++) {
        var _l = _B.srcs[$ _own[_o]];
        for (var _j = 0; _j < array_length(_l); _j++) _B.src[$ _l[_j]] = true;
    }
    for (var _s = 0; _s < SPELL_SLOTS; _s++) {
        var _id = _B.bar[_s];
        if (_id == "" || spell_bar_item(_id) != "" || spell_knows(_id)) continue;
        _B.bar[_s] = "";
        if (_notify) ui_toast(T("tree.msg.hotbar_cleared", [spell_name(_id)]), "warn", 4);
    }
    for (var _n = 0; _n < array_length(_copy); _n++) {
        if ((_was[$ _copy[_n]] ?? false) || !spell_exists(_copy[_n])) continue;
        var _new = _copy[_n];
        // A spell the player picks for the first time (never cast, so no level or XP yet) goes on the first free hotbar slot.
        if (_notify && _B.lv[$ _new] == undefined && _B.xp[$ _new] == undefined && array_get_index(_B.bar, _new) < 0) {
            for (var _f = 0; _f < SPELL_SLOTS; _f++) {
                if (_B.bar[_f] != "") continue;
                if (spell_hotbar_set(_f, _new)) ui_toast(T("tree.msg.hotbar_added", [spell_name(_new), _f + 1]), "good", 4);
                break;
            }
        }
        spell_emit("spell_learned", _new, spell_level(_new));
    }
}

/// @function spell_has_source(owner, id)
/// @returns {Bool}
function spell_has_source(_owner, _id) {
    var _l = global.__spell.book.srcs[$ _owner];
    return _l != undefined && array_get_index(_l, _id) >= 0;
}

/// @function spell_source_count(owner)
/// @returns {Real}
function spell_source_count(_owner) {
    var _l = global.__spell.book.srcs[$ _owner];
    return (_l == undefined) ? 0 : array_length(_l);
}

// =====================================================================================
// Spell XP
// =====================================================================================

/// @function spell_xp_next(n)
/// @description XP from level n to n + 1: round(40 x 1.45^(n-1)). Pure.
/// @returns {Real}
function spell_xp_next(_n) {
    var _c = global.__spell.cfg;
    return round(_c.xp_base * power(_c.xp_growth, _n - 1));
}

/// @function spell_xp_points(damaging, hits, kill, target_level, hero_level, tier, xp_mult, rate)
/// @description Design §6 / Step 22 §10. Pure.
/// @returns {Real}
function spell_xp_points(_damaging, _hits, _kill, _tlv, _hlv, _tier, _mult, _rate) {
    var _need = 10 * max(1, _tier);
    if (!_damaging) return clamp(_hlv / _need, 0.25, 1);
    var _f = clamp(_tlv / _need, 0.25, 1.5);
    return (1 + min(_hits, 3) + (_kill ? 2 : 0)) * _f * _mult * _rate;
}

/// @function spell_add_xp(id, points)
/// @description Adds XP to the book, levelling up (events, toast).
/// @returns {Real} Levels gained
function spell_add_xp(_id, _pts) {
    var _G = global.__spell;
    var _B = _G.book;
    if (spell_def(_id) == undefined || _pts <= 0) return 0;
    var _lv = spell_level(_id), _xp = spell_xp(_id) + _pts, _gained = 0;
    while (_lv < _G.cfg.cap && _xp >= spell_xp_next(_lv)) {
        _xp -= spell_xp_next(_lv);
        _lv += 1;
        _gained += 1;
        _B.lv[$ _id] = _lv;
        _G.fx_dirty = true;
        spell_emit("spell_level_up", _id, _lv);
        var _mastery = (_lv == 5 || _lv == 10);
        if (_mastery) spell_emit("spell_mastery", _id, _lv);
        if (_G.book_aid < 0) ui_toast(T(_mastery ? "spell.msg.mastery" : "spell.msg.level_up", [spell_name(_id), _lv]), "good");
    }
    _B.lv[$ _id] = _lv;
    _B.xp[$ _id] = (_lv >= _G.cfg.cap) ? 0 : _xp;
    return _gained;
}

/// @function spell_set_level(id, level)
function spell_set_level(_id, _lv) {
    var _B = global.__spell.book;
    _B.lv[$ _id] = clamp(floor(_lv), 1, global.__spell.cfg.cap);
    _B.xp[$ _id] = 0;
    global.__spell.fx_dirty = true;
}

/// @function spell_pace_hours(rate)
/// @description Hours to L5 and L10 at 120 casts/h, 1.5 hits, 15 % kills, level factor 1, xp mult 1. Pure.
/// @returns {Array<Real>}
function spell_pace_hours(_rate) {
    var _per_hour = 120 * (1 + 1.5 + 2 * 0.15) * _rate;
    var _t5 = 0, _t10 = 0;
    for (var _n = 1; _n <= 9; _n++) {
        var _x = spell_xp_next(_n);
        if (_n <= 4) _t5 += _x;
        _t10 += _x;
    }
    return [_t5 / _per_hour, _t10 / _per_hour];
}

/// Events carry ids only: {actor_id, spell_id, level, reason}.
/// @function spell_emit(name, spell_id, level, [aid], [reason])
function spell_emit(_name, _id, _lv, _aid = -1, _reason = "") {
    var _p = evt_scratch();
    _p.actor_id = _aid;
    _p.spell_id = _id;
    _p.level = _lv;
    _p.reason = _reason;
    evt_emit(_name, _p);
}

// =====================================================================================
// Save module `spellbook`
// =====================================================================================

function spell__save() {
    var _B = global.__spell.book;
    var _known = [], _sp = {}, _bar = [], _cd = {};
    var _ids = global.__spell.ids;
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _id = _ids[_i];
        if (_B.known[$ _id] ?? false) array_push(_known, _id);
        if (_B.lv[$ _id] != undefined || _B.xp[$ _id] != undefined)
            _sp[$ _id] = { lv: spell_level(_id), xp: spell_xp(_id), e5: _B.e5[$ _id] ?? "", e10: _B.e10[$ _id] ?? "" };
        if (spell_cooldown_left(_id) > 0) _cd[$ _id] = { left: _B.cd[$ _id], total: _B.cd_max[$ _id] };
    }
    for (var _s = 0; _s < SPELL_SLOTS; _s++) array_push(_bar, _B.bar[_s]);
    // Step 27 (module version 2, format 3): favourites, the last cast spells, three hotbar loadouts
    var _fav = [], _fk = variable_struct_get_names(_B.fav);
    array_sort(_fk, true);
    for (var _f = 0; _f < array_length(_fk); _f++) if (_B.fav[$ _fk[_f]]) array_push(_fav, _fk[_f]);
    var _recent = [];
    array_copy(_recent, 0, _B.recent, 0, array_length(_B.recent));
    var _lo = [];
    for (var _l = 0; _l < SPELL_LOADOUTS; _l++) {
        var _L = _B.loadouts[_l], _sl = [];
        array_copy(_sl, 0, _L.slots, 0, SPELL_SLOTS);
        array_push(_lo, { name: _L.name, slots: _sl });
    }
    return { format: 4, known: _known, spells: _sp, hotbar: _bar, cd: _cd, fav: _fav, recent: _recent, loadouts: _lo };
}

/// Absent module (old save) and new game: d undefined -> defaults. Casts in flight are dropped.
function spell__load(_d, _bufs) {
    spell_cancel_all();
    spell_book_reset();
    if (!is_struct(_d)) return;
    var _B = global.__spell.book;
    var _old = (_d[$ "format"] ?? 1) < 2;         // Step 22 saves: keep levels, take the new known set and hotbar
    if (!_old) _B.known = {};
    var _known = _d[$ "known"] ?? [];
    for (var _i = 0; _i < array_length(_known); _i++) _B.known[$ _known[_i]] = true;
    // Step 26: spells the skill tree unlocks are known through the tree only (an older save listed them as known)
    if (variable_global_exists("__tree") && global.__tree != undefined) {
        var _gated = tree_gated_spells();
        for (var _g = 0; _g < array_length(_gated); _g++) _B.known[$ _gated[_g]] = false;
    }
    var _sp = _d[$ "spells"] ?? {};
    var _n = variable_struct_get_names(_sp);
    for (var _j = 0; _j < array_length(_n); _j++) {
        var _k = _n[_j];
        var _r = _sp[$ _k];
        _B.lv[$ _k] = _r.lv; _B.xp[$ _k] = _r.xp; _B.e5[$ _k] = _r.e5; _B.e10[$ _k] = _r.e10;
        // Step 27: an evolution id that vanished from the data is dropped (the badge shows again), never kept dangling
        var _D = spell_def(_k);
        if (_D != undefined) {
            if (_B.e5[$ _k] != "" && spell__evo_find(_D, "5", _B.e5[$ _k]) == undefined) {
                log_warn("spell", "save: evolution '" + string(_B.e5[$ _k]) + "' of " + _k + " no longer exists, choice dropped");
                _B.e5[$ _k] = "";
            }
            if (_B.e10[$ _k] != "" && spell__evo_find(_D, "10", _B.e10[$ _k]) == undefined) {
                log_warn("spell", "save: evolution '" + string(_B.e10[$ _k]) + "' of " + _k + " no longer exists, choice dropped");
                _B.e10[$ _k] = "";
            }
        }
    }
    spell_book_load_extra(_d);
    var _bar = _d[$ "hotbar"] ?? [];
    if (!_old) for (var _s = 0; _s < SPELL_SLOTS; _s++) _B.bar[_s] = (_s < array_length(_bar)) ? _bar[_s] : "";
    var _cd = _d[$ "cd"] ?? {};
    var _cn = variable_struct_get_names(_cd);
    for (var _c = 0; _c < array_length(_cn); _c++) {
        var _q = _cd[$ _cn[_c]];
        spell_cooldown_set(_cn[_c], _q.total);
        _B.cd[$ _cn[_c]] = _q.left;
    }
}

function spell__migrate(_d, _from, _bufs) {
    // 2 -> 3 (Step 31): hotbar and loadout entries may be "item:<def_id>"; older bars hold spell ids only: unchanged
    return _d;
}

// =====================================================================================
// HUD providers. No allocation.
// =====================================================================================

/// @function spell_ui_init()
/// @description After hud_init and spell_init: hotbar and cast bar.
function spell_ui_init() {
    hud_provider_set("hotbar", spell__prov_hotbar);
    hud_provider_set("cast", spell_prov_cast);
}

function spell__prov_hotbar(_V) {
    var _G = global.__spell;
    var _B = _G.book;
    var _a = actor_player_hero();
    var _mana = (_a != undefined) ? actor_get_mana(_a) : 0;
    _V.hot_gcd = (_G.cfg.gcd > 0) ? _B.gcd / _G.cfg.gcd : 0;
    for (var _i = 0; _i < SPELL_SLOTS; _i++) {
        var _id = _B.bar[_i];
        _V.hot_icon[_i] = -1; _V.hot_cd[_i] = 0; _V.hot_level[_i] = 0; _V.hot_nomana[_i] = false; _V.hot_pulse[_i] = 0; _V.hot_count[_i] = -1;
        if (_id == "") continue;
        if (_G.bar_item_key[_i] != _id) {
            _G.bar_item_key[_i] = _id;
            _G.bar_item_def[_i] = spell_bar_item(_id);
            var _nd = (_G.bar_item_def[_i] == "") ? undefined : item_def(_G.bar_item_def[_i]);
            if (_nd != undefined) _G.bar_item_icon[_i] = asset_frame("icons/item/" + _nd.icon);
            else _G.bar_item_icon[_i] = (_G.bar_item_def[_i] == "") ? -1 : asset_frame("icon/spell/missing");     // spells: unused
        }
        var _it = _G.bar_item_def[_i];
        if (_it != "") {                        // Step 31: summed backpack count, greyed at 0, the item's group cooldown
            var _idef = item_def(_it);
            _V.hot_icon[_i] = _G.bar_item_icon[_i];
            if (_idef == undefined) continue;
            _V.hot_count[_i] = inv_count_def(inv_backpack(), _it);
            _V.hot_cd[_i] = inv_cooldown_left(_idef);
            if (_V.hot_cd[_i] > 0) _V.hot_cd_max[_i] = inv_cooldown_length(_idef);
            continue;
        }
        var _D = _G.defs[$ _id];
        if (_D == undefined) { _V.hot_icon[_i] = asset_frame("icon/spell/missing"); continue; }
        _V.hot_icon[_i] = _D.icon;
        _V.hot_level[_i] = _B.lv[$ _id] ?? 1;
        _V.hot_pulse[_i] = _G.pulse[$ _id] ?? 0;
        var _cd = _B.cd[$ _id] ?? 0;
        _V.hot_cd[_i] = _cd;
        if (_cd > 0) _V.hot_cd_max[_i] = _B.cd_max[$ _id];
        // base cost x level cost (evolution cost changes are not shown in the tint)
        _V.hot_nomana[_i] = _mana < (_D.cost[$ "mana"] ?? 0) * _D.levels[_V.hot_level[_i] - 1].cost;
    }
}
