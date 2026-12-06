// scr_spell_book (IDE folder Magic) — Step 27: the logic under the Skill Book screen. Favourites and the recent list,
// hotbar assignment (with the "changes made during a cast apply after it" rule), three saved loadouts, evolution choices
// and their price, cached spell numbers (damage, cost, ... from the Step 22 resolver), unlock hints, spell passives and
// school affinity (hero stats). The screen itself: scr_ui_book. Docs: docs/systems/spells.md "Step 27".
// No new spell maths: every number comes from spell_resolve / spell_book_resolve.

#macro SPELL_LOADOUTS   3
#macro SPELL_BOOK_OWNER "spellbook"
#macro SPELL_PASSIVE_SRC "passive:"
#macro SPELL_AFFINITY_SRC "book:affinity:"

/// @function spell_loadouts_new()
/// @returns {Array<Struct>} Three empty loadouts {name, slots[8]}; name "" = the default "Loadout A/B/C"
function spell_loadouts_new() {
    var _out = [];
    for (var _i = 0; _i < SPELL_LOADOUTS; _i++) array_push(_out, { name: "", slots: array_create(SPELL_SLOTS, "") });
    return _out;
}

/// @function spell_book_init()
/// @description From spell_init (after the cast pipeline): event listeners and the numbers cache.
function spell_book_init() {
    var _G = global.__spell;
    _G.num = { ver: -1, map: {} };
    evt_on("spell_cast_started", SPELL_BOOK_OWNER, spell__book_on_cast);
    evt_on("spell_level_up", SPELL_BOOK_OWNER, spell__book_on_level);
    evt_on("spell_mastery", SPELL_BOOK_OWNER, spell__book_on_mastery);
}

/// A level-up pulses the spell's hotbar slot and its row in the Skill Book for PULSE_S seconds (stronger at a milestone).
function spell__book_on_level(_p) {
    var _G = global.__spell;
    if (_G == undefined) return;
    _G.pulse[$ _p.spell_id] = (_p.level == 5 || _p.level == 10) ? 2.5 : 1.5;
    if (array_get_index(_G.pulse_ids, _p.spell_id) < 0) array_push(_G.pulse_ids, _p.spell_id);
}

/// A milestone with evolutions on offer and no choice yet: a stronger toast (the badge shows in the Skill Book).
function spell__book_on_mastery(_p) {
    var _G = global.__spell;
    if (_G == undefined || _G.book_aid >= 0) return;            // selftest books stay silent
    if (spell_evolution_pending(_p.spell_id) > 0) ui_toast(T("book.msg.milestone", [spell_name(_p.spell_id), input_action_label("skill_book", "kbm")]), "title", 6);
}

/// The recent list: the last casts of the hero's book, newest first, no duplicates.
function spell__book_on_cast(_p) {
    var _G = global.__spell;
    if (_G == undefined || _p.actor_id != spell__book_aid()) return;
    spell_recent_push(_p.spell_id);
}

/// @function spell__book_aid()
/// @returns {Real} The actor the book belongs to (selftests set book_aid)
function spell__book_aid() {
    var _G = global.__spell;
    return (_G.book_aid >= 0) ? _G.book_aid : actor_player_aid();
}

function spell__book_actor() {
    var _aid = spell__book_aid();
    return (_aid >= 0) ? actor_get(_aid) : undefined;
}

/// @function spell_book_load_extra(data)
/// @description From spell__load: favourites, recent, loadouts (absent in older saves = defaults). Unknown ids are dropped.
function spell_book_load_extra(_d) {
    var _B = global.__spell.book;
    var _fav = _d[$ "fav"] ?? [];
    for (var _i = 0; _i < array_length(_fav); _i++) if (spell_exists(_fav[_i])) _B.fav[$ _fav[_i]] = true;
    var _rec = _d[$ "recent"] ?? [];
    for (var _r = 0; _r < array_length(_rec) && array_length(_B.recent) < global.__spell.cfg.recent_max; _r++) {
        if (spell_exists(_rec[_r]) && array_get_index(_B.recent, _rec[_r]) < 0) array_push(_B.recent, _rec[_r]);
    }
    var _lo = _d[$ "loadouts"] ?? [];
    for (var _l = 0; _l < min(SPELL_LOADOUTS, array_length(_lo)); _l++) {
        var _L = _B.loadouts[_l], _S = _lo[_l];
        _L.name = string(_S[$ "name"] ?? "");
        var _sl = _S[$ "slots"] ?? [];
        for (var _s = 0; _s < min(SPELL_SLOTS, array_length(_sl)); _s++) _L.slots[_s] = string(_sl[_s]);   // unknown ids stay: they are skipped on load
    }
    global.__spell.fx_dirty = true;
}

/// @function spell_book_update()
/// @description Every simulated frame (spell_update): deferred hotbar changes once the hero is not casting, then passives
///              and affinity when something changed. No allocation unless something changed.
function spell_book_update() {
    var _G = global.__spell;
    var _B = _G.book;
    if (array_length(_B.pend) > 0 && !spell_is_casting(spell__book_aid())) spell_book_flush();
    for (var _p = array_length(_G.pulse_ids) - 1; _p >= 0; _p--) {          // pulses decay in game time (no allocation)
        var _pid = _G.pulse_ids[_p];
        _G.pulse[$ _pid] = max(0, _G.pulse[$ _pid] - DT);
        if (_G.pulse[$ _pid] <= 0) array_delete(_G.pulse_ids, _p, 1);
    }
    var _aid = spell__book_aid();
    if (_aid != _G.fx_aid) { _G.fx_aid = _aid; _G.fx_dirty = true; }
    if (_G.fx_dirty) spell_effects_recompute();
}

/// @function spell_effects_dirty()
/// @description Ask for a recompute of passives and affinity (levels, known set or hero changed).
function spell_effects_dirty() { global.__spell.fx_dirty = true; }

// =====================================================================================
// Favourites and recent
// =====================================================================================

/// @function spell_fav(id)
/// @returns {Bool}
function spell_fav(_id) { return global.__spell.book.fav[$ _id] ?? false; }

/// @function spell_fav_set(id, on)
/// @returns {Bool} False for an unknown spell
function spell_fav_set(_id, _on) {
    if (!spell_exists(_id)) return false;
    global.__spell.book.fav[$ _id] = _on;
    return true;
}

/// @function spell_fav_toggle(id)
/// @returns {Bool} The new state
function spell_fav_toggle(_id) {
    spell_fav_set(_id, !spell_fav(_id));
    return spell_fav(_id);
}

/// @function spell_recent_list()
/// @returns {Array<String>} The last cast spell ids, newest first (read only)
function spell_recent_list() { return global.__spell.book.recent; }

/// @function spell_recent_push(id)
function spell_recent_push(_id) {
    var _B = global.__spell.book;
    var _ix = array_get_index(_B.recent, _id);
    if (_ix == 0) return;
    if (_ix > 0) array_delete(_B.recent, _ix, 1);
    array_insert(_B.recent, 0, _id);
    while (array_length(_B.recent) > global.__spell.cfg.recent_max) array_pop(_B.recent);
}

// =====================================================================================
// Hotbar assignment
// =====================================================================================

function spell__bar_emit(_slot, _id) {
    var _p = evt_scratch();
    _p.slot = _slot;
    _p.spell_id = _id;
    evt_emit("hotbar_changed", _p);
}

/// @function spell_hotbar_check(slot, id)
/// @description Why an assignment would be refused: "" ok, "slot", "unknown" (no such spell), "planned", "locked" (not learned).
/// @returns {String}
function spell_hotbar_check(_slot, _id) {
    if (_slot < 0 || _slot >= SPELL_SLOTS) return "slot";
    if (_id == "") return "";
    var _it = spell_bar_item(_id);
    if (_it != "") {                                    // Step 31: consumables only
        var _idef = item_def(_it);
        return (_idef != undefined && is_struct(_idef[$ "use"])) ? "" : "unknown";
    }
    var _D = spell_def(_id);
    if (_D == undefined) return "unknown";
    if (_D.planned) return "planned";
    if (!spell_knows(_id)) return "locked";
    return "";
}

/// Queues an operation while the hero is casting (applied by spell_book_flush after the cast).
function spell__bar_defer(_op, _a, _b) {
    array_push(global.__spell.book.pend, { op: _op, a: _a, b: _b });
    return "deferred";
}

/// @function spell_hotbar_assign(slot, id)
/// @description Book spell -> slot. One slot per spell (it moves there); a spell already in the slot leaves the bar.
///              "" for id clears the slot. Unknown / planned / not learned are refused. During a cast the change waits.
/// @returns {String} "" done, "deferred" (applies after the cast) or the refusal reason of spell_hotbar_check
function spell_hotbar_assign(_slot, _id) {
    var _why = spell_hotbar_check(_slot, _id);
    if (_why != "") return _why;
    if (spell_is_casting(spell__book_aid())) return spell__bar_defer("set", _slot, _id);
    spell_hotbar_set(_slot, _id);
    spell__bar_emit(_slot, _id);
    return "";
}

/// @function spell_hotbar_clear(slot)
/// @returns {String} "", "deferred" or "slot"
function spell_hotbar_clear(_slot) { return spell_hotbar_assign(_slot, ""); }

/// @function spell_hotbar_swap(a, b)
/// @description Slot to slot: the two spells trade places (an empty slot just moves the spell).
/// @returns {String} "", "deferred" or "slot"
function spell_hotbar_swap(_a, _b) {
    if (_a < 0 || _a >= SPELL_SLOTS || _b < 0 || _b >= SPELL_SLOTS) return "slot";
    if (_a == _b) return "";
    if (spell_is_casting(spell__book_aid())) return spell__bar_defer("swap", _a, _b);
    var _B = global.__spell.book;
    var _t = _B.bar[_a];
    _B.bar[_a] = _B.bar[_b];
    _B.bar[_b] = _t;
    spell__bar_emit(_a, _B.bar[_a]);
    spell__bar_emit(_b, _B.bar[_b]);
    return "";
}

/// @function spell_hotbar_pending()
/// @returns {Real} Changes waiting for the cast to end
function spell_hotbar_pending() { return array_length(global.__spell.book.pend); }

/// @function spell_book_flush()
/// @description Applies the deferred changes in order (spell_book_update calls it when the cast has ended).
function spell_book_flush() {
    var _B = global.__spell.book;
    var _list = _B.pend;
    _B.pend = [];
    for (var _i = 0; _i < array_length(_list); _i++) {
        var _o = _list[_i];
        switch (_o.op) {
            case "set":
                if (spell_hotbar_check(_o.a, _o.b) == "") { spell_hotbar_set(_o.a, _o.b); spell__bar_emit(_o.a, _o.b); }
                break;
            case "swap": spell_hotbar_swap(_o.a, _o.b); break;
            case "loadout": spell_loadout_load(_o.a); break;
        }
    }
}

// =====================================================================================
// Loadouts (3 saved bars)
// =====================================================================================

/// @function spell_loadout_name(n)
/// @param {Real} _n 0..2
/// @returns {String} The given name, or "Loadout A" / "B" / "C"
function spell_loadout_name(_n) {
    var _L = global.__spell.book.loadouts[clamp(_n, 0, SPELL_LOADOUTS - 1)];
    return (_L.name != "") ? _L.name : T("book.loadout.default", [chr(ord("A") + clamp(_n, 0, SPELL_LOADOUTS - 1))]);
}

/// @function spell_loadout_rename(n, name)
/// @returns {String} "" or "name" (empty after trimming, or longer than 16 characters)
function spell_loadout_rename(_n, _name) {
    if (_n < 0 || _n >= SPELL_LOADOUTS) return "slot";
    var _s = string_trim(_name);
    if (string_length(_s) > 16) return "name";
    global.__spell.book.loadouts[_n].name = _s;
    return "";
}

/// @function spell_loadout_save(n)
/// @description Stores the current bar in loadout n (0..2).
/// @returns {Bool}
function spell_loadout_save(_n) {
    if (_n < 0 || _n >= SPELL_LOADOUTS) return false;
    var _B = global.__spell.book;
    for (var _s = 0; _s < SPELL_SLOTS; _s++) _B.loadouts[_n].slots[_s] = _B.bar[_s];
    return true;
}

/// @function spell_loadout_has(n)
/// @returns {Bool} True when the loadout holds at least one spell
function spell_loadout_has(_n) {
    if (_n < 0 || _n >= SPELL_LOADOUTS) return false;
    var _sl = global.__spell.book.loadouts[_n].slots;
    for (var _s = 0; _s < SPELL_SLOTS; _s++) if (_sl[_s] != "") return true;
    return false;
}

/// @function spell_loadout_load(n)
/// @description Sets the bar to loadout n. Only known, live spells are assigned; the others are skipped and their slots
///              stay empty. Blocked while the hero casts (nothing changes). Emits `loadout_loaded`.
/// @returns {Struct} {ok, reason ("" | "slot" | "casting" | "empty"), loaded, skipped} (a fresh struct)
function spell_loadout_load(_n) {
    var _r = { ok: false, reason: "", loaded: 0, skipped: 0 };
    if (_n < 0 || _n >= SPELL_LOADOUTS) { _r.reason = "slot"; return _r; }
    if (spell_is_casting(spell__book_aid())) { _r.reason = "casting"; return _r; }
    if (!spell_loadout_has(_n)) { _r.reason = "empty"; return _r; }
    var _B = global.__spell.book;
    var _sl = _B.loadouts[_n].slots;
    for (var _s = 0; _s < SPELL_SLOTS; _s++) _B.bar[_s] = "";
    for (var _i = 0; _i < SPELL_SLOTS; _i++) {
        if (_sl[_i] == "") continue;
        if (spell_hotbar_check(_i, _sl[_i]) == "") { _B.bar[_i] = _sl[_i]; _r.loaded += 1; }
        else _r.skipped += 1;
    }
    _r.ok = true;
    var _p = evt_scratch();
    _p.index = _n;
    _p.loaded = _r.loaded;
    _p.skipped = _r.skipped;
    evt_emit("loadout_loaded", _p);
    return _r;
}

// =====================================================================================
// Evolutions
// =====================================================================================

/// @function spell_evolution_options(id, milestone)
/// @returns {Array<Struct>} The evolutions offered at 5 or 10 (read only; empty when none)
function spell_evolution_options(_id, _ms) {
    var _D = spell_def(_id);
    if (_D == undefined) return [];
    var _l = _D.evolutions[$ string(_ms)];
    return is_array(_l) ? _l : [];
}

/// @function spell_evolution_choice(id, milestone)
/// @returns {String} The chosen evolution id, "" = none
function spell_evolution_choice(_id, _ms) {
    var _B = global.__spell.book;
    return ((_ms == 5) ? _B.e5[$ _id] : _B.e10[$ _id]) ?? "";
}

/// @function spell_evolution_pending(id)
/// @description The lowest reached milestone (5 / 10) that offers evolutions and has no choice yet. 0 = none.
/// @returns {Real}
function spell_evolution_pending(_id) {
    var _lv = spell_level(_id);
    var _ms = [5, 10];
    for (var _i = 0; _i < 2; _i++) {
        if (_lv >= _ms[_i] && array_length(spell_evolution_options(_id, _ms[_i])) > 0 && spell_evolution_choice(_id, _ms[_i]) == "") return _ms[_i];
    }
    return 0;
}

/// @function spell_evolution_pending_total()
/// @returns {Real} Known spells with a choice waiting (the badge count)
function spell_evolution_pending_total() {
    var _ids = spell_ids(), _n = 0;
    for (var _i = 0; _i < array_length(_ids); _i++) if (spell_knows(_ids[_i]) && spell_evolution_pending(_ids[_i]) > 0) _n += 1;
    return _n;
}

/// @function spell_evolve_price(id, milestone)
/// @description Souls to CHANGE an existing choice: 2 x ceil(hero level / 5), free while the hero is level <= 10 (balance
///              spells.evo_*). The first choice is free.
/// @returns {Real}
function spell_evolve_price(_id, _ms) {
    if (spell_evolution_choice(_id, _ms) == "") return 0;
    var _C = global.__spell.cfg;
    var _h = spell__book_actor();
    var _lv = (_h != undefined) ? stats_level(_h) : 1;
    return (_lv <= _C.evo_free) ? 0 : _C.evo_mult * ceil(_lv / _C.evo_div);
}

/// @function spell_evolve_choose(id, milestone, evo)
/// @description The one code path of the UI and the console: checks, pays the Souls, stores the choice (spell id and hotbar
///              slot never change), emits `spell_evolved`. evo "" clears the choice (dev).
/// @returns {String} "" or "spell" | "milestone" | "level" | "evo" | "same" | "souls"
function spell_evolve_choose(_id, _ms, _evo) {
    if (spell_def(_id) == undefined) return "spell";
    if (_ms != 5 && _ms != 10) return "milestone";
    if (spell_level(_id) < _ms) return "level";
    if (_evo != "" && spell__evo_find(spell_def(_id), string(_ms), _evo) == undefined) return "evo";
    if (_evo == spell_evolution_choice(_id, _ms)) return "same";
    var _price = (_evo == "") ? 0 : spell_evolve_price(_id, _ms);
    if (_price > 0 && soul_count() < _price) return "souls";
    if (_price > 0) soul_spend(_price);
    spell_evolve(_id, _ms, _evo);
    var _p = evt_scratch();
    _p.spell_id = _id;
    _p.milestone = _ms;
    _p.evo_id = _evo;
    evt_emit("spell_evolved", _p);
    return "";
}

// =====================================================================================
// Numbers (cached) and hints
// =====================================================================================

/// The hero's version of a spell at any level / evolution (tree modifiers applied), cached by the Step 22 resolver.
/// @function spell_resolve_modded(id, level, [evo5], [evo10])
/// @returns {Struct|Undefined}
function spell_resolve_modded(_id, _lv, _e5 = "", _e10 = "") {
    var _G = global.__spell;
    var _R = spell_resolve(_id, _lv, _e5, _e10);
    if (_R == undefined || array_length(_G.mods) == 0) return _R;
    return spell__modded(_R, _id);
}

function spell__num_walk(_N, _list, _pw) {
    for (var _i = 0; _i < array_length(_list); _i++) {
        var _e = _list[_i];
        var _k = _e[$ "kind"] ?? "";
        if (_k == "damage" || _k == "drain") _N.dmg += (_e[$ "base"] ?? 0) * _pw;
        if (_k == "drain") { _N.share = _e[$ "share"] ?? 0.5; _N.chain = _e[$ "chain"] ?? 0; }
        if (_k == "heal") _N.heal += (_e[$ "base"] ?? 0) * _pw;
        if (_k == "projectile") { _N.count = max(1, floor(_e[$ "count"] ?? 1)); _N.pierce = floor(_e[$ "pierce"] ?? 0); _N.speed = _e[$ "speed_mult"] ?? 1; }
        if (_k == "corpse_blast") _N.per_corpse += (_e[$ "per_level"] ?? 0) * _pw;
        if (_k == "status" && (_e[$ "absorb"] ?? 0) > 0) _N.absorb += _e.absorb * _pw;
        if (is_array(_e[$ "effects"])) spell__num_walk(_N, _e.effects, _pw);
    }
}

/// @function spell_numbers_of(resolved)
/// @description The displayable numbers of a resolved spell (damage per hit, heal, cost, cooldown, cast time, range,
///              radius, duration, shards, pierce ...). Pure; allocates one struct.
/// @returns {Struct}
function spell_numbers_of(_R) {
    var _N = { dmg: 0, heal: 0, share: 0, chain: 0, count: 1, pierce: 0, speed: 1, per_corpse: 0, absorb: 0, cost: _R.cost.mana, stamina: _R.cost.stamina,
               hp: _R.cost.hp, souls: _R.cost.souls, cd: _R.cooldown, cast: _R.time_s, range: _R.range, radius: _R.radius,
               dur: (_R.mode == "channel") ? _R.max_s * _R.duration : 0, mode: _R.mode, level: _R.level };
    spell__num_walk(_N, _R.effects, _R.pw);
    return _N;
}

/// @function spell_numbers(id, level, [evo5], [evo10])
/// @description Cached per (spell, level, evolutions); the cache drops when a spell modifier changes (tree, data reload).
///              The UI compares two calls (level and level + 1) for its "18 -> 20" deltas.
/// @returns {Struct|Undefined} Read only
function spell_numbers(_id, _lv, _e5 = "", _e10 = "") {
    var _G = global.__spell;
    if (_G.num.ver != _G.mver) { _G.num.map = {}; _G.num.ver = _G.mver; }
    var _R = spell_resolve_modded(_id, _lv, _e5, _e10);
    if (_R == undefined) return undefined;
    var _N = _G.num.map[$ _R.ekey];
    if (_N == undefined) { _N = spell_numbers_of(_R); _G.num.map[$ _R.ekey] = _N; }
    return _N;
}

/// @function spell_numbers_now(id)
/// @returns {Struct|Undefined} The hero's current numbers of a spell (its level and evolutions)
function spell_numbers_now(_id) {
    var _B = global.__spell.book;
    return spell_numbers(_id, spell_level(_id), _B.e5[$ _id] ?? "", _B.e10[$ _id] ?? "");
}

/// @function spell_unlock_hint(id)
/// @description Why a spell is not usable and where to get it (text). Not cached: the screen calls it on rebuild only.
/// @returns {String}
function spell_unlock_hint(_id) {
    var _D = spell_def(_id);
    if (_D == undefined) return "";
    if (_D.planned) return T("book.hint.planned");
    if (variable_global_exists("__tree") && global.__tree != undefined) {
        for (var _i = 0; _i < tree_count(); _i++) {
            var _N = tree_node(_i);
            for (var _e = 0; _e < array_length(_N.effects); _e++) {
                if (_N.effects[_e].kind == "unlock_spell" && _N.effects[_e].spell == _id) {
                    return T("book.hint.node", [tree_node_name(_i), T("school." + _N.branch), input_action_label("skill_tree", "kbm")]);
                }
            }
        }
    }
    var _lv = _D.unlock[$ "level"] ?? 0;
    if (_lv > 0) return T("book.hint.level", [_lv]);
    return T("book.hint.unknown");
}

// =====================================================================================
// Passives and school affinity
// =====================================================================================

/// @function spell_school_levels(school)
/// @returns {Real} Total levels of the known, live spells of a school
function spell_school_levels(_school) {
    var _ids = spell_ids(), _sum = 0;
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _D = spell_def(_ids[_i]);
        if (_D.school == _school && !_D.planned && spell_knows(_ids[_i])) _sum += spell_level(_ids[_i]);
    }
    return _sum;
}

/// @function spell_affinity_of(levels)
/// @description floor(levels / 5) x 1 % (balance spells.affinity_*). Pure.
/// @returns {Real} 0.04 = +4 %
function spell_affinity_of(_levels) {
    var _C = global.__spell.cfg;
    return floor(max(0, _levels) / _C.aff_levels) * _C.aff_pct;
}

/// @function spell_affinity(school)
/// @returns {Real} The school's damage bonus as a fraction
function spell_affinity(_school) { return spell_affinity_of(spell_school_levels(_school)); }

/// @function spell_passives_expected()
/// @description The passive modifiers the known spells grant at their levels, aggregated per (stat, op): add = sum,
///              mul = product of the factors. Pure over the book.
/// @returns {Array<Struct>} [{stat, op, v}] sorted by stat|op
function spell_passives_expected() {
    var _ids = spell_ids();
    var _m = {}, _k = [];
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _id = _ids[_i];
        var _D = spell_def(_id);
        if (_D.planned || !spell_knows(_id) || array_length(_D.passives) == 0) continue;
        var _lv = spell_level(_id);
        for (var _p = 0; _p < array_length(_D.passives); _p++) {
            var _P = _D.passives[_p];
            if (_P[$ "at_level"] == undefined || _lv < _P.at_level) continue;
            var _E = _P[$ "effect"] ?? {};
            var _key = (_E[$ "stat"] ?? "") + "|" + (_E[$ "op"] ?? "add");
            if (!variable_struct_exists(_m, _key)) { _m[$ _key] = ((_E[$ "op"] ?? "add") == "mul") ? 1 : 0; array_push(_k, _key); }
            if ((_E[$ "op"] ?? "add") == "mul") _m[$ _key] *= (_E[$ "value"] ?? 1); else _m[$ _key] += (_E[$ "value"] ?? 0);
        }
    }
    array_sort(_k, true);
    var _out = [];
    for (var _j = 0; _j < array_length(_k); _j++) {
        var _pp = string_split(_k[_j], "|");
        array_push(_out, { stat: _pp[0], op: _pp[1], v: _m[$ _k[_j]] });
    }
    return _out;
}

/// @function spell_effects_recompute()
/// @description Rebuilds every modifier of this step on the hero (`passive:<stat>:<op>`, `book:affinity:<school>`):
///              removed by prefix, applied from the book alone. Idempotent; stays dirty until a hero exists.
/// @returns {Bool} True when applied
function spell_effects_recompute() {
    var _G = global.__spell;
    var _h = spell__book_actor();
    if (_h == undefined || _h.stats == undefined) return false;
    _G.fx_dirty = false;
    stats_mod_remove_prefix(_h, SPELL_PASSIVE_SRC);
    stats_mod_remove_prefix(_h, SPELL_AFFINITY_SRC);
    var _E = spell_passives_expected();
    for (var _i = 0; _i < array_length(_E); _i++) stats_mod_add(_h, _E[_i].stat, _E[_i].op, _E[_i].v, SPELL_PASSIVE_SRC + _E[_i].stat + ":" + _E[_i].op);
    for (var _s = 0; _s < array_length(_G.schools); _s++) {
        var _id = _G.schools[_s].id;
        var _a = spell_affinity(_id);
        if (_a > 0) stats_mod_add(_h, "affinity_" + _id, "add", _a, SPELL_AFFINITY_SRC + _id);
    }
    return true;
}

/// @function spell_passive_lines(id)
/// @returns {Array<Struct>} [{at_level, text, active}] of a spell's passives for the detail pane (allocates; call on change)
function spell_passive_lines(_id) {
    var _D = spell_def(_id);
    var _out = [];
    if (_D == undefined) return _out;
    for (var _p = 0; _p < array_length(_D.passives); _p++) {
        var _P = _D.passives[_p];
        array_push(_out, { at_level: _P[$ "at_level"] ?? 1, text: T(_P[$ "text_key"] ?? "book.passive_none"), active: spell_level(_id) >= (_P[$ "at_level"] ?? 1) });
    }
    return _out;
}
